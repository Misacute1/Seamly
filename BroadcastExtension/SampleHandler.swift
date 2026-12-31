import CoreImage
import Foundation
import ImageIO
import ReplayKit
import UniformTypeIdentifiers

/// Broadcast upload extension: samples the screen while the user scrolls,
/// saves still frames into the shared App Group container, and leaves a
/// manifest behind. The main app stitches the frames with SeamEngine when
/// it next comes to the foreground. The extension itself never stitches:
/// its memory budget (~50 MB) cannot hold a batch of full-size frames
/// plus the stitched output.
final class SampleHandler: RPBroadcastSampleHandler {
    /// Discovered at runtime from the signer's provisioning profile;
    /// must resolve to the same group as the main app or frames land
    /// in a container the app never reads.
    static var appGroup: String { SeamlyAppGroup.identifier }
    /// Keep at most this many frames per recording.
    private static let maxFrames = 80
    /// Minimum seconds between saved frames. Scrolling slowly, this lands
    /// each frame a few hundred pixels past the previous one, which is
    /// the overlap range SeamEngine matches reliably.
    private static let minInterval: TimeInterval = 0.6
    /// Hard stop so a forgotten recording does not fill the container.
    private static let maxDuration: TimeInterval = 300

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private var sessionDir: URL?
    private var startedAt = Date()
    private var lastSavedAt = Date.distantPast
    private var frameCount = 0
    private var lastSignature: [UInt8] = []
    private var finished = false
    private var writeFailures = 0
    private var container: URL?

    override init() {
        super.init()
        // Heartbeat as early as possible: if the main app never sees this
        // file, the extension was never launched (not embedded / stripped
        // by the signer / bundle id rewritten), which is a signing
        // problem, not a stitching problem.
        container = SeamlyAppGroup.container
        writeHeartbeat(stage: "launched")
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        startedAt = Date()
        lastSavedAt = .distantPast
        frameCount = 0
        lastSignature = []
        finished = false
        container = SeamlyAppGroup.container
        guard let container else {
            finishBroadcastWithError(NSError(
                domain: "com.seamly.yeye.broadcast", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "共享容器不可用，请用证书签名安装 Seamly 后再录屏。"]))
            return
        }
        let dir = container
            .appendingPathComponent("Recordings", isDirectory: true)
            .appendingPathComponent("session-\(Int(startedAt.timeIntervalSince1970))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sessionDir = dir
        writeManifest(finished: false)
        writeHeartbeat(stage: "started")
    }

    override func broadcastPaused() {}

    override func broadcastResumed() {
        // Do not let the pause gap look like one giant scroll jump with a
        // stale comparison frame; the next frame is always saved.
        lastSignature = []
    }

    override func broadcastFinished() {
        finished = true
        writeManifest(finished: true)
        writeHeartbeat(stage: "finished")
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .video, !finished,
              frameCount < Self.maxFrames,
              let dir = sessionDir else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSavedAt) >= Self.minInterval else { return }
        if now.timeIntervalSince(startedAt) > Self.maxDuration {
            finished = true
            writeManifest(finished: true)
            finishBroadcastWithError(NSError(
                domain: "com.seamly.yeye.broadcast", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "录屏已达 5 分钟上限，打开 Seamly 即可拼接已录画面。"]))
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        autoreleasepool {
            // Downscale before rendering: full-size frames (1320x2868)
            // blow the extension's ~50 MB budget and get it jetsammed
            // mid-recording, leaving manifest finished=false forever
            // and the main app with nothing to stitch (no return).
            let raw = CIImage(cvPixelBuffer: pixelBuffer)
            let scale = min(1.0, 1080.0 / max(raw.extent.width, 1))
            let ciImage = scale < 1
                ? raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : raw
            guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }
            // Skip frames where nothing scrolled (static screen, reading
            // pause): compare a tiny grayscale signature with the last
            // saved frame.
            let signature = Self.signature(cgImage)
            if !lastSignature.isEmpty, signature.count == lastSignature.count {
                var total = 0
                for i in signature.indices {
                    total += abs(Int(signature[i]) - Int(lastSignature[i]))
                }
                if Double(total) / Double(signature.count) < 1.2 { return }
            }
            frameCount += 1
            lastSavedAt = now
            lastSignature = signature
            let url = dir.appendingPathComponent(
                String(format: "frame-%04d.jpg", frameCount))
            guard let dest = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
                writeFailures += 1
                writeHeartbeat(stage: "frame-write-failed")
                return
            }
            CGImageDestinationAddImage(dest, cgImage, [
                kCGImageDestinationLossyCompressionQuality: 0.85,
            ] as CFDictionary)
            if !CGImageDestinationFinalize(dest) { writeFailures += 1 }
            writeManifest(finished: false)
            writeHeartbeat(stage: "recording")
        }
    }

    private func writeManifest(finished: Bool) {
        guard let dir = sessionDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "finished": finished,
            "frames": frameCount,
            "startedAt": startedAt.timeIntervalSince1970,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: manifest) {
            try? data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        }
    }

    /// Liveness proof for the main app's status line. Written at launch,
    /// start, every saved frame and finish, at the container root so it
    /// survives session cleanup.
    private func writeHeartbeat(stage: String) {
        guard let container else { return }
        let info: [String: Any] = [
            "stage": stage,
            "frames": frameCount,
            "writeFailures": writeFailures,
            "at": Date().timeIntervalSince1970,
            "extensionBundleID": Bundle.main.bundleIdentifier ?? "",
            "appGroup": SeamlyAppGroup.identifier,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: info) {
            try? data.write(to: container.appendingPathComponent("broadcast-heartbeat.json"),
                            options: .atomic)
        }
    }

    /// 48-wide grayscale thumbnail, cheap enough for the extension budget.
    private static func signature(_ image: CGImage) -> [UInt8] {
        let width = 48
        let height = max(1, width * image.height / max(1, image.width))
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        context.interpolationQuality = .low
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }
}

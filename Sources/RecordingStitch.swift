#if !SEAMLY_PLUGIN
import Foundation
import ImageIO
import ReplayKit
import SwiftUI
import UIKit

/// Recording-to-long-image: the broadcast extension drops frames into the
/// shared App Group container; this side picks the finished session up
/// when Seamly comes to the foreground and stitches it with SeamEngine.
enum RecordingStitch {
    static let appGroup = "group.com.seamly.yeye"
    static let extensionBundleID = "com.seamly.yeye.broadcast"

    struct PendingSession {
        let directory: URL
        let frameURLs: [URL]
    }

    /// Newest finished recording that has not been stitched yet.
    static func pendingSession() -> PendingSession? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        let root = container.appendingPathComponent("Recordings", isDirectory: true)
        let sessions = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let sorted = sessions.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return a > b
        }
        for dir in sorted {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  manifest["finished"] as? Bool == true else { continue }
            let frames = ((try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "jpg" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if frames.count >= 2 {
                return PendingSession(directory: dir, frameURLs: frames)
            }
            // Finished but unusable (stopped immediately): clean it up so
            // it does not shadow older usable sessions forever.
            try? FileManager.default.removeItem(at: dir)
        }
        return nil
    }

    static func discard(_ session: PendingSession) {
        try? FileManager.default.removeItem(at: session.directory)
    }

    /// Load frames, drop static duplicates and dimension outliers, and cap
    /// the batch so the stitch stays inside the engine's output limit.
    static func loadFrames(_ session: PendingSession) throws -> [CGImage] {
        var images: [CGImage] = []
        var lastSignature: [UInt8] = []
        for url in session.frameURLs {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            if let first = images.first,
               image.width != first.width || image.height != first.height { continue }
            let signature = signature(image)
            if !lastSignature.isEmpty, signature.count == lastSignature.count {
                var total = 0
                for i in signature.indices {
                    total += abs(Int(signature[i]) - Int(lastSignature[i]))
                }
                if Double(total) / Double(signature.count) < 1.2 { continue }
            }
            lastSignature = signature
            images.append(image)
        }
        guard images.count >= 2 else { throw SeamInputError.notEnoughImages }
        if images.count > 40 {
            // Thin evenly, keeping first and last, so overlap stays usable.
            let stride = Double(images.count - 1) / 39.0
            images = (0..<40).map { images[Int((Double($0) * stride).rounded())] }
        }
        return images
    }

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

/// System broadcast picker pre-pointed at Seamly's extension, so starting
/// a recording is one tap instead of digging through Control Center.
struct BroadcastPickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let view = RPSystemBroadcastPickerView(
            frame: CGRect(x: 0, y: 0, width: 52, height: 52))
        view.preferredExtension = RecordingStitch.extensionBundleID
        view.showsMicrophoneButton = false
        return view
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
#endif

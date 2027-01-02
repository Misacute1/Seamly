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
///
/// Performance notes (build58): recording felt laggy because frame work
/// ran synchronously on ReplayKit's sample queue, and a static screen
/// re-ran the signature render on every incoming buffer (the interval
/// timer only advanced when a frame was saved). Now the check timer
/// advances on every check, static frames are rejected from a 48-wide
/// render before any full frame is produced, and JPEG encode + disk
/// writes happen on a serial background queue with drop-on-backlog.
final class SampleHandler: RPBroadcastSampleHandler {
    /// Discovered at runtime from the signer's provisioning profile;
    /// must resolve to the same group as the main app or frames land
    /// in a container the app never reads.
    static var appGroup: String { SeamlyAppGroup.identifier }
    /// Keep at most this many frames per recording.
    private static let maxFrames = 80
    /// Minimum seconds between frame checks. 0.3s keeps each frame
    /// well under half a screen past the previous one even on a
    /// fast scroll, which is the overlap range SeamEngine matches
    /// reliably; static frames are rejected by signature first.
    private static let minInterval: TimeInterval = 0.3
    /// Checks run this often for the first `earlyWindow` seconds. The
    /// very first buffer is often the broadcast picker still dismissing
    /// (or the previous app), so stitching breaks after it and drops it;
    /// with only the 0.9s cadence the next saved frame is already
    /// scrolled past the top of the page and the top content is lost.
    /// Dense early checks land a clean frame at the top before the
    /// user has scrolled far.
    private static let earlyInterval: TimeInterval = 0.3
    private static let earlyWindow: TimeInterval = 2.0
    /// Saved-frame width cap. replayd already caps broadcast frames
    /// at 1920 on the long edge (884 wide on a 1320x2868 phone), so
    /// this never downscales a phone frame; it only guards larger
    /// sources (iPad) against the extension memory budget.
    private static let frameWidth: CGFloat = 1320
    /// Hard stop so a forgotten recording does not fill the container.
    private static let maxDuration: TimeInterval = 300
    /// Heartbeat is diagnostics only; writing it atomically on every
    /// frame was pure disk churn during recording.
    private static let heartbeatInterval: TimeInterval = 5

    private let ciContext = CIContext(options: [
        .useSoftwareRenderer: false, .cacheIntermediates: false,
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        .outputColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
    ])
    /// Serial queue for JPEG encode + file writes, off the sample queue
    /// so ReplayKit delivery (and the UI being recorded) never waits on
    /// disk. Serial keeps frame files and manifest updates ordered.
    private let writeQueue = DispatchQueue(label: "com.seamly.yeye.broadcast.write", qos: .utility)
    private let pendingLock = NSLock()
    private var pendingWrites = 0

    private var sessionDir: URL?
    private var startedAt = Date()
    private var lastCheckedAt = Date.distantPast
    private var lastHeartbeatAt = Date.distantPast
    private var frameCount = 0
    /// Monotonic file index, separate from frameCount: a failed
    /// write frees its cap slot (frameCount decrements) but its
    /// index must never be reused, or the replacement frame
    /// would overwrite a later frame file.
    private var nextFrameIndex = 0
    private var lastSignature: [UInt8] = []
    private var finished = false
    /// Guarded by pendingLock. A frame encode enqueued just before
    /// broadcastFinished could run its manifest write after the
    /// finished=true manifest landed (writeQueue.sync only drains
    /// work enqueued before it), flipping the session back to
    /// unfinished: the app then waited out the 20s stale window
    /// instead of stitching on foreground return.
    private var manifestFinished = false
    private var writeFailures = 0
    private var rawFrameSize = ""
    /// Bumped per broadcastStarted, guarded by pendingLock. A
    /// queued encode from the previous session could land its
    /// failure handling after a new session started: the
    /// frameCount decrement then ate the new session's cap slot
    /// (and could clear its static-check signature), so the new
    /// recording's first frames miscounted toward the cap.
    private var sessionGeneration = 0
    private var container: URL?
    /// Timer-driven heartbeat while recording. Frame-save heartbeats
    /// stop on a static screen (nothing to save), so the manifest
    /// and heartbeat both went stale mid-recording and the app
    /// treated the live session as a dead one: it stitched and
    /// deleted it on foreground return, and every later frame
    /// wrote into a deleted directory. The timer keeps the
    /// heartbeat fresh whether or not buffers/frames are flowing.
    private var heartbeatTimer: DispatchSourceTimer?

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
        lastCheckedAt = .distantPast
        lastHeartbeatAt = .distantPast
        frameCount = 0
        nextFrameIndex = 0
        lastSignature = []
        pendingLock.lock()
        sessionGeneration += 1
        startedAt = Date()
        finished = false
        manifestFinished = false
        pausedAt = nil
        // Per-session diagnostics: writeFailures/rawFrameSize
        // carried over, so a clean recording's status line
        // still reported the previous session's failures.
        writeFailures = 0
        rawFrameSize = ""
        pendingLock.unlock()
        container = SeamlyAppGroup.container
        // Clear any previous session first: with the container
        // unavailable, finished was already reset to false above
        // and sessionDir still pointed at the last recording, so
        // incoming buffers would have written frames into that
        // old session directory.
        sessionDir = nil
        stopHeartbeatTimer()
        guard let container else {
            finishBroadcastWithError(NSError(
                domain: "com.seamly.yeye.broadcast", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "共享容器不可用，请用证书签名安装 Seamly 后再录屏。"]))
            return
        }
        let dir = container
            .appendingPathComponent("Recordings", isDirectory: true)
            .appendingPathComponent("session-\(Int(startedAt.timeIntervalSince1970))-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        sessionDir = dir
        writeManifest(finished: false)
        writeHeartbeat(stage: "started")
        startHeartbeatTimer()
    }

    private func startHeartbeatTimer() {
        heartbeatTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: writeQueue)
        timer.schedule(deadline: .now() + Self.heartbeatInterval,
                       repeating: Self.heartbeatInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            // Snapshot under the lock: startedAt/pausedAt/finished
            // are written from the sample and lifecycle queues.
            self.pendingLock.lock()
            let start = self.startedAt
            let paused = self.pausedAt
            let done = self.finished
            let frames = self.frameCount
            self.pendingLock.unlock()
            guard !done else { return }
            // Frame cap here too, not only on buffer arrival: a
            // screen that goes static right at 80 frames may stop
            // delivering buffers, so the cap error never fired and
            // the recording sat "进行中" until the 5-minute cap
            // instead of finishing stitchable at the frame cap.
            if frames >= Self.maxFrames {
                self.finishWithCapError(
                    code: 3,
                    message: "录屏已达帧数上限，打开 Seamly 即可拼接已录画面。")
                return
            }
            // Enforce the duration cap here too, not only when a
            // buffer arrives: on a static screen ReplayKit may
            // stop delivering buffers entirely, so a forgotten
            // recording ran forever — heartbeat stayed fresh, the
            // app reported 录屏进行中 indefinitely, and the
            // session never became stitchable until the user
            // remembered to stop it. Paused time does not count
            // (startedAt is shifted on resume; subtract the
            // in-progress pause here).
            let now = Date()
            let active = now.timeIntervalSince(start)
                - (paused.map { now.timeIntervalSince($0) } ?? 0)
            if active > Self.maxDuration {
                self.finishWithCapError(
                    code: 2,
                    message: "录屏已达 5 分钟上限，打开 Seamly 即可拼接已录画面。")
                return
            }
            self.writeHeartbeat(stage: paused == nil ? "recording" : "paused")
        }
        timer.resume()
        heartbeatTimer = timer
    }

    private func stopHeartbeatTimer() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
    }

    private var pausedAt: Date?

    override func broadcastPaused() {
        // Keep the earliest pause instant: a repeated pause
        // callback overwrote it, so the resumed duration shift
        // under-counted the paused span and the 5-minute cap
        // could still fire right after a long pause.
        pendingLock.lock()
        let alreadyPaused = pausedAt != nil
        if !alreadyPaused { pausedAt = Date() }
        pendingLock.unlock()
        guard !alreadyPaused else { return }
        writeHeartbeat(stage: "paused")
    }

    override func broadcastResumed() {
        // A resume with no matching pause (spurious callback)
        // cleared the signature and forced a duplicate static
        // frame into the session; only a real pause needs the
        // reset below.
        pendingLock.lock()
        let paused = pausedAt
        if let paused {
            // Paused time is not recording time: it counted toward the
            // 5-minute cap (and the early dense-check window), so a
            // long pause made the next frame finish the broadcast with
            // the duration error even though little was recorded.
            startedAt = startedAt.addingTimeInterval(
                Date().timeIntervalSince(paused))
            pausedAt = nil
        }
        pendingLock.unlock()
        guard paused != nil else { return }
        // Do not let the pause gap look like one giant scroll jump with a
        // stale comparison frame; the next frame is always saved.
        pendingLock.lock()
        lastSignature = []
        pendingLock.unlock()
        lastCheckedAt = .distantPast
        writeHeartbeat(stage: "recording")
    }

    /// First caller wins: the heartbeat timer (duration cap on a
    /// static screen), the sample queue (frame/duration caps) and
    /// broadcastFinished can now race to end the same broadcast,
    /// and finishBroadcastWithError must only fire once.
    private func claimFinished() -> Bool {
        pendingLock.lock()
        defer { pendingLock.unlock() }
        if finished { return false }
        finished = true
        return true
    }

    /// End the broadcast for a cap (frames/duration) from any
    /// queue. The drain hops off writeQueue first: the heartbeat
    /// timer runs on writeQueue, and writeQueue.sync from inside
    /// it would deadlock.
    private func finishWithCapError(code: Int, message: String) {
        guard claimFinished() else { return }
        stopHeartbeatTimer()
        markManifestFinished()
        // Capture the owning session: the drain below is async, and
        // a new recording can start before it lands. Writing then
        // marked the *new* session finished, overwrote its live
        // heartbeat with "finished" (so the app could stitch and
        // delete the live session), and finishBroadcastWithError
        // killed the new broadcast outright.
        pendingLock.lock()
        let generation = sessionGeneration
        let dir = sessionDir
        pendingLock.unlock()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            // Flush queued encodes before marking finished, or the
            // main app can read finished=true while the last
            // frames are still in flight and stitch a short batch.
            self.writeQueue.sync {}
            self.pendingLock.lock()
            let stillCurrent = self.sessionGeneration == generation
            self.pendingLock.unlock()
            guard stillCurrent else { return }
            self.writeManifest(finished: true, dir: dir)
            self.writeHeartbeat(stage: "finished", generation: generation)
            self.finishBroadcastWithError(NSError(
                domain: "com.seamly.yeye.broadcast", code: code,
                userInfo: [NSLocalizedDescriptionKey: message]))
        }
    }

    private func markManifestFinished() {
        pendingLock.lock()
        manifestFinished = true
        pendingLock.unlock()
    }

    override func broadcastFinished() {
        // A cap may have claimed the finish already; still drain
        // and re-write the finished manifest/heartbeat (idempotent)
        // so the session is stitchable either way.
        _ = claimFinished()
        stopHeartbeatTimer()
        markManifestFinished()
        pendingLock.lock()
        let generation = sessionGeneration
        let dir = sessionDir
        pendingLock.unlock()
        // Flush queued encodes before marking finished, or the main app
        // can read finished=true while the last frames are still in
        // flight and stitch a short batch.
        writeQueue.sync {}
        // Same stale-session guard as the cap finisher: if a new
        // recording already started, its manifest/heartbeat are
        // not this finish's to overwrite.
        pendingLock.lock()
        let stillCurrent = sessionGeneration == generation
        pendingLock.unlock()
        guard stillCurrent else { return }
        writeManifest(finished: true, dir: dir)
        writeHeartbeat(stage: "finished", generation: generation)
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer,
                                      with sampleBufferType: RPSampleBufferType) {
        // Paused broadcasts must not save frames: if buffers keep
        // arriving during a pause (user switched apps / locked the
        // screen), those frames are unrelated content that breaks
        // the seam chain on resume.
        pendingLock.lock()
        let done = finished
        let paused = pausedAt != nil
        let start = startedAt
        // Snapshot under the lock: writeQueue decrements
        // frameCount on a failed write, so the unlocked reads
        // below raced it (cap check / first-frame bypass could
        // read a torn count mid-decrement).
        let countSnapshot = frameCount
        let generation = sessionGeneration
        pendingLock.unlock()
        guard sampleBufferType == .video, !done, !paused,
              let dir = sessionDir else { return }
        if countSnapshot >= Self.maxFrames {
            // Going silent here left manifest finished=false; after
            // 20s the app treated the session as stale, stitched and
            // deleted it while recording was still running. Finish
            // cleanly so the app stitches the full batch.
            finishWithCapError(
                code: 3,
                message: "录屏已达帧数上限，打开 Seamly 即可拼接已录画面。")
            return
        }
        let now = Date()
        // The first frame never waits: no interval, no static check
        // (lastSignature is empty), no backlog drop below.
        let isFirstFrame = countSnapshot == 0
        let interval = now.timeIntervalSince(start) < Self.earlyWindow
            ? Self.earlyInterval : Self.minInterval
        guard isFirstFrame
                || now.timeIntervalSince(lastCheckedAt) >= interval else { return }
        // Advance the timer on every check, saved or not. Previously it
        // only advanced on save, so a static/slow screen re-rendered the
        // signature on every incoming buffer (~60/s) and recording lagged.
        lastCheckedAt = now
        if now.timeIntervalSince(start) > Self.maxDuration {
            finishWithCapError(
                code: 2,
                message: "录屏已达 5 分钟上限，打开 Seamly 即可拼接已录画面。")
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        pendingLock.lock()
        rawFrameSize = "\(CVPixelBufferGetWidth(pixelBuffer))x\(CVPixelBufferGetHeight(pixelBuffer))"
        pendingLock.unlock()

        autoreleasepool {
            let raw = CIImage(cvPixelBuffer: pixelBuffer)
            // Reject static frames from a tiny render first: no full-size
            // render, no encode, no disk writes while nothing scrolls.
            let signature = Self.signature(raw, context: ciContext)
            pendingLock.lock()
            let previousSignature = lastSignature
            pendingLock.unlock()
            if !previousSignature.isEmpty, signature.count == previousSignature.count {
                var total = 0
                // RGB only (see RecordingStitch): constant alpha
                // diluted the static mean to 3/4, so the 1.2 bar
                // really sat at RGB 1.6 and slow-scroll frames
                // were never saved in the first place.
                for i in stride(from: 0, to: signature.count, by: 4) {
                    total += abs(Int(signature[i]) - Int(previousSignature[i]))
                        + abs(Int(signature[i + 1]) - Int(previousSignature[i + 1]))
                        + abs(Int(signature[i + 2]) - Int(previousSignature[i + 2]))
                }
                if Double(total) / Double(signature.count / 4 * 3) < 1.2 { return }
            }
            // Drop rather than queue unboundedly if encodes fall behind;
            // a skipped frame still leaves plenty of overlap, a memory
            // blow-up gets the extension jetsammed and loses everything.
            pendingLock.lock()
            let backlog = pendingWrites
            pendingLock.unlock()
            guard isFirstFrame || backlog < 2 else { return }

            // Downscale before rendering: full-size frames (1320x2868)
            // blow the extension's ~50 MB budget and get it jetsammed
            // mid-recording, leaving manifest finished=false forever
            // and the main app with nothing to stitch (no return).
            let scale = min(1.0, Self.frameWidth / max(raw.extent.width, 1))
            let scaled = scale < 1
                ? raw.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : raw
            // replayd caps broadcast frames at 1920 on the long edge
            // (884 wide on a 1320x2868 phone; verified on device, the
            // mode plist fix did not lift it). The detail is gone
            // before we see the frame, so recover text legibility with
            // a mild luminance sharpen + contrast in the same render
            // pass instead of upscaling and pretending it is original.
            let ciImage = scaled
                .applyingFilter("CISharpenLuminance", parameters: [
                    kCIInputSharpnessKey: 0.55,
                    kCIInputRadiusKey: 1.4,
                ])
                .applyingFilter("CIColorControls", parameters: [
                    kCIInputContrastKey: 1.04,
                    kCIInputSaturationKey: 1.03,
                ])
                .cropped(to: scaled.extent)
            guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return }

            // Re-check ownership at commit time: rendering above
            // takes real time, and a finish + new broadcast can
            // land meanwhile. Committing then incremented the
            // *new* session's frame count/index and wrote this
            // frame into the old session's directory under the
            // new session's index. Same for a pause or the cap
            // arriving mid-render.
            pendingLock.lock()
            guard sessionGeneration == generation, !finished,
                  pausedAt == nil, frameCount < Self.maxFrames else {
                pendingLock.unlock()
                return
            }
            frameCount += 1
            nextFrameIndex += 1
            let index = nextFrameIndex
            // Keep the last good signature if this render failed
            // (empty): clearing it disabled the static check and
            // every following buffer saved a duplicate frame.
            if !signature.isEmpty { lastSignature = signature }
            pendingLock.unlock()
            let url = dir.appendingPathComponent(
                String(format: "frame-%04d.jpg", index))
            let heartbeatDue = now.timeIntervalSince(lastHeartbeatAt) >= Self.heartbeatInterval
            if heartbeatDue { lastHeartbeatAt = now }

            pendingLock.lock()
            pendingWrites += 1
            pendingLock.unlock()
            writeQueue.async { [weak self] in
                guard let self else { return }
                defer {
                    self.pendingLock.lock()
                    self.pendingWrites -= 1
                    self.pendingLock.unlock()
                }
                var ok = false
                // Recreate the session directory before writing: if
                // it was removed under a still-running recording,
                // every later frame failed to write and the rest
                // of the recording was silently lost.
                try? FileManager.default.createDirectory(
                    at: dir, withIntermediateDirectories: true)
                if let dest = CGImageDestinationCreateWithURL(
                    url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, cgImage, [
                        kCGImageDestinationLossyCompressionQuality: 1.0,
                    ] as CFDictionary)
                    ok = CGImageDestinationFinalize(dest)
                }
                if !ok {
                    self.pendingLock.lock()
                    let sameSession = self.sessionGeneration == generation
                    // A previous session's late encode must not
                    // adjust this session's counters (see
                    // sessionGeneration): only the owning
                    // session frees its cap slot / clears its
                    // static reference / counts the failure.
                    if sameSession {
                        self.writeFailures += 1
                        // Free the cap slot: counting failed writes
                        // toward maxFrames ended the recording early
                        // with fewer saved frames than the cap
                        // (simulated: a failure every 10th frame
                        // saved 72 of 80). The index is not reused.
                        self.frameCount = max(0, self.frameCount - 1)
                        // The failed frame never landed, so it must
                        // not stay the static-check reference: the
                        // next similar frame was rejected as static
                        // and that scroll step was lost. Only clear
                        // if no newer frame has committed since.
                        if self.lastSignature == signature {
                            self.lastSignature = []
                        }
                    }
                    self.pendingLock.unlock()
                    // Nor overwrite the new session's heartbeat
                    // with the old session's failure stage.
                    if sameSession {
                        self.writeHeartbeat(stage: "frame-write-failed")
                    }
                    return
                }
                // A late encode must not flip a finished session
                // back to unfinished (or overwrite the finished
                // heartbeat with a recording one). Nor may a
                // previous session's encode touch the new
                // session: manifestFinished is reset on start, so
                // that check alone let it write the new session's
                // manifest/heartbeat with stale intent.
                self.pendingLock.lock()
                let alreadyFinished = self.manifestFinished
                let sameSession = self.sessionGeneration == generation
                self.pendingLock.unlock()
                if sameSession, !alreadyFinished {
                    // Snapshot counts, not the file index: with
                    // failed writes freed above, index runs
                    // ahead of the frames actually on disk.
                    self.writeManifest(finished: false, dir: dir)
                    if heartbeatDue {
                        self.writeHeartbeat(stage: "recording",
                                            generation: generation)
                    }
                }
            }
        }
    }

    private func writeManifest(finished: Bool, frames: Int? = nil,
                               dir capturedDir: URL? = nil) {
        guard let dir = capturedDir ?? sessionDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Snapshot under the lock (see writeHeartbeat): this now
        // runs from the sample queue, writeQueue and the cap
        // finisher's global queue, while startedAt shifts on
        // resume and frameCount increments on the sample queue.
        pendingLock.lock()
        let count = frameCount
        let start = startedAt
        pendingLock.unlock()
        let manifest: [String: Any] = [
            "finished": finished,
            "frames": frames ?? count,
            "startedAt": start.timeIntervalSince1970,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: manifest) {
            try? data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        }
    }

    /// Liveness proof for the main app's status line. Written at launch,
    /// start, periodically while recording, and finish, at the container
    /// root so it survives session cleanup.
    private func writeHeartbeat(stage: String, frames: Int? = nil,
                                generation: Int? = nil) {
        guard let container else { return }
        // A stale session's heartbeat must not overwrite the
        // current session's: "finished" over a live recording
        // makes the app treat it as dead (see finishWithCapError).
        if let generation {
            pendingLock.lock()
            let stillCurrent = sessionGeneration == generation
            pendingLock.unlock()
            guard stillCurrent else { return }
        }
        // Snapshot under the lock: writeFailures is incremented on
        // writeQueue, frameCount/rawFrameSize change on the sample
        // queue, and the heartbeat timer now also calls this from
        // writeQueue — unlocked reads raced all of them.
        pendingLock.lock()
        let failures = writeFailures
        let count = frameCount
        let rawSize = rawFrameSize
        pendingLock.unlock()
        let info: [String: Any] = [
            "stage": stage,
            "frames": frames ?? count,
            "writeFailures": failures,
            "rawFrameSize": rawSize,
            "at": Date().timeIntervalSince1970,
            "extensionBundleID": Bundle.main.bundleIdentifier ?? "",
            "appGroup": SeamlyAppGroup.identifier,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: info) {
            try? data.write(to: container.appendingPathComponent("broadcast-heartbeat.json"),
                            options: .atomic)
        }
    }

    /// 48-wide RGB signature rendered straight from the source
    /// image, cheap enough to run on every check in the extension budget.
    private static func signature(_ image: CIImage, context: CIContext) -> [UInt8] {
        let width = 48
        let scale = CGFloat(width) / max(image.extent.width, 1)
        // Cap the signature height at 192 like the main app:
        // a tall narrow source scaled to 48 wide kept its full
        // aspect height (100x100000 -> 48x48000), and rendering
        // that in the extension budget just to reject static
        // frames risked a jetsam. Phone frames (48x104) are
        // under the cap and unchanged.
        let scaleY = min(scale, 192 / max(image.extent.height, 1))
        let tiny = image.transformed(by: CGAffineTransform(scaleX: scale, y: scaleY))
        guard let cgImage = context.createCGImage(tiny, from: tiny.extent) else { return [] }
        let height = max(1, cgImage.height)
        // RGB, not gray (see RecordingStitch.signature): hue-only
        // scroll content must not read as a static frame here,
        // or it is never saved in the first place.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }
}

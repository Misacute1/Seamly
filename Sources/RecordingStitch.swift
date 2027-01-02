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
    /// Discovered at runtime from the signer's provisioning profile;
    /// resigning tools substitute their own group for the hardcoded id.
    static var appGroup: String { SeamlyAppGroup.identifier }
    static var appGroupCandidates: [String] { SeamlyAppGroup.candidates }
    static let extensionBundleID = "com.seamly.yeye.broadcast"

    struct PendingSession {
        let directory: URL
        let frameURLs: [URL]
    }

    struct SessionInfo {
        let frameCount: Int
        let finished: Bool
        let age: TimeInterval
    }

    struct Heartbeat {
        let stage: String
        let frames: Int
        let writeFailures: Int
        let age: TimeInterval
        let extensionBundleID: String
    }

    /// Last heartbeat the broadcast extension wrote into the shared
    /// container. Nil means the extension has never run on this install:
    /// it was stripped by the signer, its bundle id no longer matches,
    /// or recording was never actually started from the picker.
    static func heartbeat() -> Heartbeat? {
        guard let container = SeamlyAppGroup.container,
              let data = try? Data(contentsOf: container
                .appendingPathComponent("broadcast-heartbeat.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = json["at"] as? Double else { return nil }
        return Heartbeat(
            stage: json["stage"] as? String ?? "?",
            frames: json["frames"] as? Int ?? 0,
            writeFailures: json["writeFailures"] as? Int ?? 0,
            age: Date().timeIntervalSince1970 - at,
            extensionBundleID: json["extensionBundleID"] as? String ?? "")
    }

    /// Bundle ids of app extensions actually embedded in this install.
    /// Signers that rewrite the main bundle id (explicit-ID certificates)
    /// often drop the broadcast extension or leave it with a mismatched
    /// id; either way the picker can never launch it.
    static var embeddedExtensionIDs: [String] {
        guard let plugIns = Bundle.main.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(
                at: plugIns, includingPropertiesForKeys: nil) else { return [] }
        return items.filter { $0.pathExtension == "appex" }.map { appex in
            let plist = appex.appendingPathComponent("Info.plist")
            let dict = (try? Data(contentsOf: plist)).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            return dict?["CFBundleIdentifier"] as? String ?? appex.lastPathComponent
        }
    }

    static var containerAvailable: Bool {
        SeamlyAppGroup.container != nil
    }

    private static func sessions() -> [(dir: URL, frames: [URL], finished: Bool, modified: Date)] {
        guard let container = SeamlyAppGroup.container else { return [] }
        let root = container.appendingPathComponent("Recordings", isDirectory: true)
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey,
                                                   .isDirectoryKey])) ?? []
        // Directories only: a stray file in Recordings counted
        // as a session (latestSessionInfo showed it as the
        // newest recording) and pendingSession eventually
        // deleted it as a stale <2-frame session.
        let dirs = entries.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        return dirs.map { dir in
            let manifestURL = dir.appendingPathComponent("manifest.json")
            let manifest = (try? Data(contentsOf: manifestURL))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let frames = ((try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension.lowercased() == "jpg" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            let modified = (try? manifestURL.resourceValues(
                forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? (try? dir.resourceValues(
                    forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            return (dir, frames, manifest?["finished"] as? Bool == true, modified)
        }.sorted { $0.modified > $1.modified }
    }

    /// A recording is still running: the extension heartbeats every
    /// few seconds (timer-driven, even on a static screen), so a
    /// fresh non-finished heartbeat next to an unfinished session
    /// means live, not dead. Manifest age alone cannot tell: a
    /// static screen saves no frames, the manifest goes stale
    /// mid-recording, and foregrounding Seamly then stitched and
    /// deleted the live session — every later frame wrote into a
    /// deleted directory and the rest of the recording was lost.
    static var isRecordingLive: Bool {
        isLive(heartbeat: heartbeat(), sessions: sessions())
    }

    private static func isLive(
        heartbeat beat: Heartbeat?,
        sessions all: [(dir: URL, frames: [URL], finished: Bool, modified: Date)]
    ) -> Bool {
        // Only stages a running broadcast actually reports count
        // as live. "launched" is written in init, before the user
        // even confirms the picker: cancelling the picker left a
        // fresh launched heartbeat next to an older unfinished
        // session, and pendingSession() then refused to stitch
        // that recording for the whole foreground visit.
        // Age window both ways: a heartbeat timestamped in the
        // future (clock set back after it was written) has a
        // large negative age, which a plain age <= 15 read as
        // fresh forever — pendingSession() then refused to
        // stitch an unfinished session on every foreground
        // until the clock caught up. Small negative ages are
        // ordinary clock jitter and still count as fresh.
        guard let beat, beat.age >= -15, beat.age <= 15,
              ["started", "recording", "paused", "frame-write-failed"]
                .contains(beat.stage) else { return false }
        return all.contains { !$0.finished }
    }

    /// Heartbeat + newest session + liveness from one directory
    /// scan. The status line used to call heartbeat(),
    /// latestSessionInfo() and isRecordingLive separately: two
    /// full Recordings scans (every session dir listed, every
    /// manifest read) and two heartbeat reads per status refresh,
    /// on the main actor, every foreground and every 2s poll tick
    /// while a recording settles.
    static func statusSnapshot()
        -> (heartbeat: Heartbeat?, latest: SessionInfo?, live: Bool) {
        let beat = heartbeat()
        let all = sessions()
        let latest = all.first.map {
            SessionInfo(frameCount: $0.frames.count, finished: $0.finished,
                        age: Date().timeIntervalSince($0.modified))
        }
        return (beat, latest, isLive(heartbeat: beat, sessions: all))
    }

    /// Oldest recording ready to stitch. Accepts finished sessions, and
    /// also unfinished ones whose manifest has been stale for 20+ seconds
    /// (extension killed/stopped without broadcastFinished ever landing);
    /// requiring finished==true alone meant those recordings silently
    /// never came back. Oldest first: two recordings made without
    /// opening the app stitch in chronological order (the caller
    /// chains to the next pending session), instead of the newest
    /// stitching first and the older one overwriting its result.
    static func pendingSession() -> PendingSession? {
        // One scan: isRecordingLive + sessions() listed every
        // session directory twice per call, and the foreground
        // poll calls this every 2 seconds while settling.
        let all = sessions()
        if isLive(heartbeat: heartbeat(), sessions: all) { return nil }
        // Newest session still fresh/unfinished: it is the recording
        // the user just stopped (finished flag may land a beat
        // later) or one still running. Falling through to an older
        // finished session stitched that instead and ended the
        // foreground poll before the new recording was ready.
        // Future-dated manifests (clock set back) are stale,
        // not fresh: age <= 20 alone blocked stitching until
        // real time caught up with the file's mtime.
        func isStale(_ modified: Date) -> Bool {
            let age = Date().timeIntervalSince(modified)
            return age > 20 || age < -20
        }
        if let newest = all.first, !newest.finished,
           !isStale(newest.modified) {
            return nil
        }
        for session in all.reversed() {
            let stale = isStale(session.modified)
            // An older session still settling (unfinished, not
            // yet stale) blocks newer ones: skipping it stitched
            // the newer recording first, then the older one
            // overwrote its result once it went stale — the
            // exact reversal oldest-first was meant to prevent.
            // The foreground poll waits on hasFreshUnfinishedSession,
            // so this resolves within the stale window.
            guard session.finished || stale else { return nil }
            if session.frames.count >= 2 {
                return PendingSession(directory: session.dir, frameURLs: session.frames)
            }
            if session.finished || stale {
                try? FileManager.default.removeItem(at: session.dir)
            }
        }
        return nil
    }

    /// A recording that may still be finishing (fresh unfinished session).
    static var hasFreshUnfinishedSession: Bool {
        sessions().contains {
            let age = Date().timeIntervalSince($0.modified)
            return !$0.finished && age >= -20 && age <= 20
        }
    }

    static func latestSessionInfo() -> SessionInfo? {
        guard let session = sessions().first else { return nil }
        return SessionInfo(frameCount: session.frames.count,
                           finished: session.finished,
                           age: Date().timeIntervalSince(session.modified))
    }

    static func discard(_ session: PendingSession) {
        try? FileManager.default.removeItem(at: session.directory)
    }

    /// Load frames, drop static duplicates and dimension outliers, and cap
    /// the batch so the stitch stays inside the engine's output limit.
    static func loadFrames(_ session: PendingSession) throws -> [CGImage] {
        // Pick the dominant frame size first: comparing against the
        // first frame meant a landscape picker/transition frame (or
        // rotating mid-recording) discarded every real portrait
        // frame after it and stitched only the head.
        var decoded: [CGImage] = []
        for url in session.frameURLs {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { continue }
            decoded.append(image)
        }
        var sizeCounts: [String: Int] = [:]
        for image in decoded { sizeCounts["\(image.width)x\(image.height)", default: 0] += 1 }
        // Tie-break toward portrait, then larger area: dictionary
        // order is arbitrary, and a 50/50 portrait/landscape split
        // could pick landscape and discard every real frame.
        let dominant = sizeCounts.max(by: { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value < rhs.value }
            func rank(_ key: String) -> (Int, Int) {
                let parts = key.split(separator: "x").compactMap { Int($0) }
                guard parts.count == 2 else { return (0, 0) }
                return (parts[1] > parts[0] ? 1 : 0, parts[0] * parts[1])
            }
            return rank(lhs.key) < rank(rhs.key)
        })?.key
        var images: [CGImage] = []
        var lastSignature: [UInt8] = []
        for image in decoded {
            if "\(image.width)x\(image.height)" != dominant { continue }
            let signature = signature(image)
            if !lastSignature.isEmpty, signature.count == lastSignature.count {
                var total = 0
                // RGB only: the signature is RGBA and alpha is a
                // constant 255, so averaging over all four channels
                // diluted the mean to 3/4 and the 1.2 static bar
                // really sat at RGB 1.6 — slow-scroll frames were
                // dropped as duplicates, stretching every step.
                for i in stride(from: 0, to: signature.count, by: 4) {
                    total += abs(Int(signature[i]) - Int(lastSignature[i]))
                        + abs(Int(signature[i + 1]) - Int(lastSignature[i + 1]))
                        + abs(Int(signature[i + 2]) - Int(lastSignature[i + 2]))
                }
                if Double(total) / Double(signature.count / 4 * 3) < 1.2 { continue }
            }
            // An empty signature (render failure) must not replace
            // the last good one, or every following frame skips the
            // duplicate check and static frames pile up.
            if !signature.isEmpty { lastSignature = signature }
            images.append(image)
        }
        guard images.count >= 2 else { throw SeamInputError.notEnoughImages }
        if images.count > 80 {
            // Thin evenly, keeping first and last. The extension
            // caps a recording at 80 frames, so a cap below that
            // (64) thinned every long recording and stretched each
            // scroll step ~25%, eating matcher overlap for no
            // reason; 80 keeps steps native. Only a hand-assembled
            // session can exceed it now.
            let stride = Double(images.count - 1) / 79.0
            images = (0..<80).map { images[Int((Double($0) * stride).rounded())] }
        }
        return images
    }

    private static func signature(_ image: CGImage) -> [UInt8] {
        let width = 48
        // Cap the signature height: it scaled with aspect, so a
        // tall narrow frame (100x100000) allocated a 48x48000
        // signature (2.3M pixels) just to answer "did it move".
        // Phone frames are 48x104, far under the cap, so their
        // static check is unchanged; extreme frames squash
        // vertically, which the mean-diff check tolerates.
        let height = min(192, max(1, width * image.height / max(1, image.width)))
        // RGB, not gray: hue-only changes (red/green avatars at
        // equal luminance, gray diff ~0) read as static in gray
        // and real scroll frames were dropped as duplicates.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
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

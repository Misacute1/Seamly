import Photos
import ImageIO
import SwiftUI
import UIKit

@MainActor
final class ScreenshotBatchStore: ObservableObject {
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var thumbnails: [String: UIImage] = [:]
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var isLoading = false

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    var dateRange: String {
        // Min/max, not first/last: the batch can be reordered
        // with move(), after which first/last are whatever the
        // user dragged to the ends and the label read backwards
        // ("今天 00:01–23:59") or named the wrong day entirely.
        let dates = assets.compactMap(\.creationDate)
        guard let first = dates.min(), let last = dates.max() else { return "" }
        // DateFormatter creation is expensive and dateRange is read
        // on every HomeView render; reuse one instance.
        let formatter = Self.timeFormatter
        // A burst crossing midnight labelled both ends with the
        // last shot's day ("今天 23:59–00:01" reads backwards).
        if !Calendar.current.isDate(first, inSameDayAs: last) {
            // Static like timeFormatter: allocating a
            // DateFormatter here ran on every HomeView render
            // for a cross-midnight batch.
            let dayFormatter = Self.dayTimeFormatter
            return "\(dayFormatter.string(from: first))–\(dayFormatter.string(from: last)) · 尺寸一致"
        }
        let day = Calendar.current.isDateInToday(last) ? "今天" : Calendar.current.isDateInYesterday(last) ? "昨天" : "近期"
        return "\(day) \(formatter.string(from: first))–\(formatter.string(from: last)) · 尺寸一致"
    }

    private var refreshGeneration = 0

    /// Persistent exclusion list: screenshots erased with the eraser must
    /// not come back on auto-refresh / foreground rescan. Stored by
    /// PHAsset localIdentifier in UserDefaults (capped, oldest dropped).
    /// Manual selection via PhotosPicker is unaffected.
    private static let excludedKey = "seamly.excludedScreenshotIDs"
    private var excludedIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? [])
    }

    private func exclude(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        // Keep insertion order so the cap drops the oldest
        // exclusions. Round-tripping through a Set made the order
        // arbitrary and could resurrect just-erased screenshots
        // while keeping ancient ones excluded forever. The cap is
        // 5000, not 500: batches only scan the last 7 days, but a
        // heavy screenshotter erasing >500 shots inside that window
        // saw the oldest erased ones come back into 最近一批.
        var list = UserDefaults.standard.stringArray(forKey: Self.excludedKey) ?? []
        let known = Set(list)
        list.append(contentsOf: ids.filter { !known.contains($0) }.sorted())
        if list.count > 5000 { list = Array(list.suffix(5000)) }
        UserDefaults.standard.set(list, forKey: Self.excludedKey)
    }

    private var refreshPending = false

    func refresh() async {
        // A refresh requested mid-load (e.g. returning to foreground
        // with new screenshots) used to be dropped silently, leaving
        // the stale batch on screen. Queue one rerun instead.
        if isLoading { refreshPending = true; return }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        defer {
            isLoading = false
            if refreshPending {
                refreshPending = false
                Task { await refresh() }
            }
        }
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authorization == .notDetermined {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard authorization == .authorized || authorization == .limited else {
            assets = []
            thumbnails = [:]
            cancelThumbnailRequests()
            return
        }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0 AND mediaType == %d AND creationDate > %@",
                                        PHAssetMediaSubtype.photoScreenshot.rawValue,
                                        PHAssetMediaType.image.rawValue,
                                        Date().addingTimeInterval(-7 * 24 * 60 * 60) as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // Excluded (erased) shots are filtered after the fetch, so
        // they consume the fetch limit: erasing six 20-shot batches
        // filled a 120 limit with excluded shots and 最近一批 came
        // back empty even though un-erased shots from the last 7
        // days sat just past the limit. 600 leaves room for ~29
        // erased batches; enumerating 600 assets is cheap.
        options.fetchLimit = 600
        let fetched = PHAsset.fetchAssets(with: options)
        var newestFirst: [PHAsset] = []
        let excluded = excludedIDs
        fetched.enumerateObjects { asset, _, _ in
            if !excluded.contains(asset.localIdentifier) { newestFirst.append(asset) }
        }
        guard generation == refreshGeneration else { return }
        // Re-read exclusions at assign time: erasing a shot while
        // this refresh was fetching excluded it, but the fetch
        // snapshot predates the erase and assigning it verbatim
        // resurrected the erased screenshot on screen.
        let excludedNow = excludedIDs
        assets = Self.newestBatch(from: newestFirst)
            .filter { !excludedNow.contains($0.localIdentifier) }
        thumbnails = [:]
        loadThumbnails(generation: generation)
    }

    private static func newestBatch(from assets: [PHAsset]) -> [PHAsset] {
        for start in assets.indices {
            var group = [assets[start]]
            var index = start + 1
            // Gap is between consecutive screenshots, not between
            // same-size ones: measuring from group.last made a
            // skipped cropped shot stretch the gap past 60s and
            // split the burst (simulated: shots at 0/-50(crop)/
            // -100/-150 grouped as the oldest two, losing the top
            // shot; consecutive-gap grouping keeps all three).
            var previousDate = assets[start].creationDate
            while index < assets.count && group.count < 20 {
                guard let previous = previousDate, let current = assets[index].creationDate,
                      previous.timeIntervalSince(current) <= 60 else { break }
                previousDate = current
                // A different-size shot interleaved in the burst (a
                // cropped screenshot, a landscape grab) used to break
                // the group here, silently dropping every same-size
                // shot after it from 最近一批 (synthetic: 4-shot
                // burst with one cropped shot in the middle grouped
                // as 2). Skip it instead; the 60s gap check above
                // still bounds the burst in time.
                if assets[index].pixelWidth == group[0].pixelWidth,
                   assets[index].pixelHeight == group[0].pixelHeight {
                    group.append(assets[index])
                }
                index += 1
            }
            if group.count >= 2 { return Array(group.reversed()) }
        }
        return []
    }

    /// In-flight thumbnail requests. Every foreground refresh
    /// issued a fresh set without cancelling the previous one, so
    /// requests for batches no longer on screen piled up in
    /// PHImageManager and competed with the visible batch.
    private var thumbnailRequestIDs: [PHImageRequestID] = []

    private func cancelThumbnailRequests() {
        for id in thumbnailRequestIDs {
            PHImageManager.default().cancelImageRequest(id)
        }
        thumbnailRequestIDs = []
    }

    private func loadThumbnails(generation: Int) {
        cancelThumbnailRequests()
        let manager = PHImageManager.default()
        for asset in assets {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            let requestID = manager.requestImage(for: asset, targetSize: CGSize(width: 360, height: 600),
                                 contentMode: .aspectFit, options: options) { [weak self] image, _ in
                guard let image else { return }
                Task { @MainActor in
                    guard let self, generation == self.refreshGeneration,
                          self.assets.contains(where: { $0.localIdentifier == asset.localIdentifier }) else { return }
                    self.thumbnails[asset.localIdentifier] = image
                }
            }
            thumbnailRequestIDs.append(requestID)
        }
    }

    func clear() {
        // A refresh queued before the erase must not rerun after it
        // and repopulate the panel with the next older batch.
        refreshPending = false
        exclude(Set(assets.map(\.localIdentifier)))
        refreshGeneration += 1
        cancelThumbnailRequests()
        assets = []
        thumbnails = [:]
    }

    func remove(at index: Int) {
        guard assets.indices.contains(index) else { return }
        let removed = assets.remove(at: index)
        exclude([removed.localIdentifier])
        thumbnails[removed.localIdentifier] = nil
    }

    func remove(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        exclude(ids)
        assets.removeAll { ids.contains($0.localIdentifier) }
        for id in ids { thumbnails[id] = nil }
    }

    func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard assets.indices.contains(index), assets.indices.contains(target) else { return }
        assets.swapAt(index, target)
    }

    func originalImages(from snapshot: [PHAsset]? = nil, progress: ((Int, Int) -> Void)? = nil) async throws -> [CGImage] {
        let source = snapshot ?? assets
        guard source.count >= 2 else { throw SeamInputError.unreadableImage }
        var images: [CGImage] = []
        for (index, asset) in source.enumerated() {
            let image = try await Self.originalImage(for: asset)
            images.append(image)
            progress?(index + 1, source.count)
        }
        return images
    }

    /// CGImageSource / UIImage.cgImage ignore EXIF orientation, so a
    /// rotated manual pick stitched sideways (or failed the size
    /// check against upright shots). Redraw only when rotated;
    /// upright screenshots keep their exact original pixels.
    static func uprightImage(from data: Data) -> CGImage? {
        guard let image = UIImage(data: data) else { return nil }
        return uprightImage(image)
    }

    static func uprightImage(_ image: UIImage) -> CGImage? {
        guard image.imageOrientation != .up else { return image.cgImage }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }

    static func originalImage(for asset: PHAsset) async throws -> CGImage {
        do {
            return try await originalDataImage(for: asset)
        } catch {
            // LiveContainer/Photos can leave the data request hanging or
            // fail it while thumbnails/manual picking still work. Fall back
            // to a full-size image request instead of silently doing nothing.
            return try await fallbackImage(for: asset)
        }
    }

    private final class ResumeBox {
        private let lock = NSLock()
        private var resumed = false
        func claim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if resumed { return false }
            resumed = true; return true
        }
    }

    private static func originalDataImage(for asset: PHAsset) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            let box = ResumeBox()
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false
            var requestID: PHImageRequestID = PHInvalidImageRequestID
            let timeout = DispatchWorkItem {
                if requestID != PHInvalidImageRequestID {
                    PHImageManager.default().cancelImageRequest(requestID)
                }
                if box.claim() { continuation.resume(throwing: SeamInputError.unreadableImage) }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 15, execute: timeout)
            requestID = PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                guard box.claim() else { return }
                timeout.cancel()
                if let error = info?[PHImageErrorKey] as? Error { continuation.resume(throwing: error); return }
                if (info?[PHImageCancelledKey] as? Bool) == true {
                    continuation.resume(throwing: CancellationError()); return
                }
                guard let data, let image = uprightImage(from: data) else {
                    continuation.resume(throwing: SeamInputError.unreadableImage); return
                }
                continuation.resume(returning: image)
            }
        }
    }

    private static func fallbackImage(for asset: PHAsset) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            let box = ResumeBox()
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
            options.isNetworkAccessAllowed = true
            var requestID: PHImageRequestID = PHInvalidImageRequestID
            let timeout = DispatchWorkItem {
                if requestID != PHInvalidImageRequestID {
                    PHImageManager.default().cancelImageRequest(requestID)
                }
                if box.claim() { continuation.resume(throwing: SeamInputError.unreadableImage) }
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 15, execute: timeout)
            let target = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
            requestID = PHImageManager.default().requestImage(for: asset, targetSize: target,
                                                              contentMode: .aspectFit, options: options) { image, info in
                // Ignore degraded previews; wait for the final image/timeout.
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                guard box.claim() else { return }
                timeout.cancel()
                if let error = info?[PHImageErrorKey] as? Error { continuation.resume(throwing: error); return }
                guard let image, let cgImage = uprightImage(image) else {
                    continuation.resume(throwing: SeamInputError.unreadableImage); return
                }
                continuation.resume(returning: cgImage)
            }
        }
    }
}

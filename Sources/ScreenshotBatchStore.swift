import Photos
import ImageIO
import SwiftUI

@MainActor
final class ScreenshotBatchStore: ObservableObject {
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var thumbnails: [String: UIImage] = [:]
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var isLoading = false

    var dateRange: String {
        guard let first = assets.first?.creationDate, let last = assets.last?.creationDate else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.dateFormat = "HH:mm"
        let day = Calendar.current.isDateInToday(last) ? "今天" : Calendar.current.isDateInYesterday(last) ? "昨天" : "近期"
        return "\(day) \(formatter.string(from: first))–\(formatter.string(from: last)) · 尺寸一致"
    }

    private var refreshGeneration = 0

    func refresh() async {
        guard !isLoading else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        defer { isLoading = false }
        authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if authorization == .notDetermined {
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard authorization == .authorized || authorization == .limited else { assets = []; return }

        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0 AND mediaType == %d AND creationDate > %@",
                                        PHAssetMediaSubtype.photoScreenshot.rawValue,
                                        PHAssetMediaType.image.rawValue,
                                        Date().addingTimeInterval(-7 * 24 * 60 * 60) as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 120
        let fetched = PHAsset.fetchAssets(with: options)
        var newestFirst: [PHAsset] = []
        fetched.enumerateObjects { asset, _, _ in newestFirst.append(asset) }
        guard generation == refreshGeneration else { return }
        assets = Self.newestBatch(from: newestFirst)
        thumbnails = [:]
        loadThumbnails(generation: generation)
    }

    private static func newestBatch(from assets: [PHAsset]) -> [PHAsset] {
        for start in assets.indices {
            var group = [assets[start]]
            var index = start + 1
            while index < assets.count && group.count < 20 {
                guard let previous = group.last?.creationDate, let current = assets[index].creationDate,
                      previous.timeIntervalSince(current) <= 180,
                      assets[index].pixelWidth == group[0].pixelWidth,
                      assets[index].pixelHeight == group[0].pixelHeight else { break }
                group.append(assets[index])
                index += 1
            }
            if group.count >= 2 { return Array(group.reversed()) }
        }
        return []
    }

    private func loadThumbnails(generation: Int) {
        let manager = PHImageManager.default()
        for asset in assets {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            manager.requestImage(for: asset, targetSize: CGSize(width: 360, height: 600),
                                 contentMode: .aspectFit, options: options) { [weak self] image, _ in
                guard let image else { return }
                Task { @MainActor in
                    guard let self, generation == self.refreshGeneration,
                          self.assets.contains(where: { $0.localIdentifier == asset.localIdentifier }) else { return }
                    self.thumbnails[asset.localIdentifier] = image
                }
            }
        }
    }

    func remove(at index: Int) {
        guard assets.indices.contains(index) else { return }
        let removed = assets.remove(at: index)
        thumbnails[removed.localIdentifier] = nil
    }

    func move(from index: Int, by offset: Int) {
        let target = index + offset
        guard assets.indices.contains(index), assets.indices.contains(target) else { return }
        assets.swapAt(index, target)
    }

    func originalImages(progress: ((Int, Int) -> Void)? = nil) async throws -> [CGImage] {
        var images: [CGImage] = []
        for (index, asset) in assets.enumerated() {
            let image = try await Self.originalImage(for: asset)
            images.append(image)
            progress?(index + 1, assets.count)
        }
        return images
    }

    static func originalImage(for asset: PHAsset) async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let error = info?[PHImageErrorKey] as? Error { continuation.resume(throwing: error); return }
                if (info?[PHImageCancelledKey] as? Bool) == true {
                    continuation.resume(throwing: CancellationError()); return
                }
                guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    continuation.resume(throwing: StitchInputError.unreadableImage); return
                }
                continuation.resume(returning: image)
            }
        }
    }
}

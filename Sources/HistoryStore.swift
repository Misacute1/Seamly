import Foundation
import ImageIO

struct StitchedRecord: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int
    let width: Int
    let height: Int
    var id: String { url.lastPathComponent }
}

enum StitchHistory {
    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // Keep the original app's folder so an in-place upgrade preserves history.
        return base.appendingPathComponent("Stitched", isDirectory: true)
    }

    static func save(_ data: Data, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Stitch-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func load() -> [StitchedRecord] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.compactMap { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return StitchedRecord(url: url, date: values?.contentModificationDate ?? .distantPast,
                                  bytes: values?.fileSize ?? 0,
                                  width: props[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                  height: props[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }.sorted { $0.date > $1.date }
    }

    static func delete(_ record: StitchedRecord) throws {
        try FileManager.default.removeItem(at: record.url)
    }
}

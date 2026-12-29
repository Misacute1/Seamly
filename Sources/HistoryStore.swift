import Foundation
import ImageIO

struct SeamRecord: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int
    let width: Int
    let height: Int
    var id: String { url.lastPathComponent }
}

enum SeamHistory {
    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SeamlyHistory", isDirectory: true)
        migrateLegacyHistory(into: dir, base: base)
        return dir
    }

    /// One-time move of records saved by earlier builds into the
    /// Seamly history folder, so upgrades keep their history.
    private static func migrateLegacyHistory(into dir: URL, base: URL) {
        let fm = FileManager.default
        let legacy = base.appendingPathComponent("Stitched", isDirectory: true)
        guard fm.fileExists(atPath: legacy.path) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: legacy.path)) ?? [] {
            let dst = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: dst.path) {
                try? fm.moveItem(at: legacy.appendingPathComponent(name), to: dst)
            }
        }
        try? fm.removeItem(at: legacy)
    }

    static func save(_ data: Data, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("Seamly-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func load() -> [SeamRecord] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
        return urls.compactMap { url in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return SeamRecord(url: url, date: values?.contentModificationDate ?? .distantPast,
                                  bytes: values?.fileSize ?? 0,
                                  width: props[kCGImagePropertyPixelWidth] as? Int ?? 0,
                                  height: props[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }.sorted { $0.date > $1.date }
    }

    static func delete(_ record: SeamRecord) throws {
        try FileManager.default.removeItem(at: record.url)
    }
}

import Foundation
import ImageIO

struct SeamRecord: Identifiable, Equatable {
    let url: URL
    let date: Date
    let bytes: Int
    let width: Int
    let height: Int
    var id: String { url.lastPathComponent }
    /// Precomputed once at load; formatting the date inside the
    /// search filter re-ran DateFormatter work for every record on
    /// every keystroke / re-render. (Was a computed property, so
    /// the formatting still ran on every filter pass.)
    let searchText: String

    init(url: URL, date: Date, bytes: Int, width: Int, height: Int) {
        self.url = url
        self.date = date
        self.bytes = bytes
        self.width = width
        self.height = height
        // Lowercased once here so the search filter is a plain
        // contains; localizedStandardContains re-ran locale
        // folding over every record on every keystroke. The ISO
        // date is included because the abbreviated form never
        // matches a typed "2027-01-02"; tall records also answer
        // to 长图, matching the badge in the list.
        let tall = width > 0 && height > width * 2 ? " 长图" : ""
        // Chinese/slash date forms too: the abbreviated form is
        // locale-dependent ("Jan 2, 2027" on an English system),
        // so typing "1月2日" or "2027/1/2" never matched anything.
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: date)
        // Local ISO date, built from local components:
        // Date.ISO8601FormatStyle defaults to GMT, so a record
        // saved at 00:30 local (UTC+8) carried yesterday's ISO
        // date and searching "2027-01-02" missed it while
        // "2027-01-01" wrongly matched.
        let iso = String(format: "%04d-%02d-%02d",
                         parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        // Zero-padded forms and the 24h clock time too: typing
        // "01月02日" / "2027/01/02" never matched the unpadded
        // forms, and the abbreviated date's time is locale-shaped
        // (00:30 renders as 上午12:30), so "00:30" found nothing.
        let chineseDate = "\(parts.year ?? 0)年\(parts.month ?? 0)月\(parts.day ?? 0)日 \(parts.month ?? 0)月\(parts.day ?? 0)日 \(parts.year ?? 0)/\(parts.month ?? 0)/\(parts.day ?? 0) "
            + String(format: "%04d年%02d月%02d日 %02d月%02d日 %04d/%02d/%02d %02d:%02d",
                     parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                     parts.month ?? 0, parts.day ?? 0,
                     parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                     parts.hour ?? 0, parts.minute ?? 0)
        // Compact WxH form too: typing "1320x2868" / "1320×2868"
        // never matched the spaced "1320 × 2868" display form.
        // Full-width digits/letters fold to half-width on both
        // sides (query does the same): a Chinese keyboard easily
        // produces "２０２７" or "１３２０ｘ２８６８", which never
        // substring-matched the half-width search text.
        // File size too, in the same form the list displays
        // ("3.2 MB") plus the compact "3.2mb": the size is right
        // there in every row, but searching it found nothing.
        // Format extension too ("jpg" / "png" found nothing).
        let sizeText = ByteCountFormatter.string(
            fromByteCount: Int64(bytes), countStyle: .file)
        let compactSize = sizeText.replacingOccurrences(of: " ", with: "")
        // Decimal separator both ways: the formatter follows the
        // system locale ("3.2 MB" vs "3,2 MB"), so typing the
        // other separator found nothing. Carry dot and comma
        // forms of the compact size either way.
        let sizeVariants = compactSize + " "
            + compactSize.replacingOccurrences(of: ".", with: ",") + " "
            + compactSize.replacingOccurrences(of: ",", with: ".")
        // jpg/jpeg are the same format under two names: the
        // list badge shows the file's own extension, but
        // searching the other spelling found nothing.
        let ext = url.pathExtension.lowercased()
        let formatText = (ext == "jpg" || ext == "jpeg") ? "jpg jpeg" : ext
        // Relative day + weekday too: "今天" / "昨天" / "星期六"
        // are how a record gets remembered, but searchText only
        // carried absolute dates, so those queries found
        // nothing. Computed at load; history reloads on appear,
        // so the label cannot go stale across midnight in use.
        let calendar = Calendar.current
        let relativeDay = calendar.isDateInToday(date) ? "今天"
            : calendar.isDateInYesterday(date) ? "昨天"
            : calendar.date(byAdding: .day, value: -2, to: Date()).map { calendar.isDate(date, inSameDayAs: $0) } == true ? "前天" : ""
        let weekdayNames = ["星期日", "星期一", "星期二", "星期三",
                            "星期四", "星期五", "星期六"]
        let weekday = calendar.component(.weekday, from: date)
        let weekdayText = (1...7).contains(weekday)
            ? "\(weekdayNames[weekday - 1]) 周\(weekdayNames[weekday - 1].dropFirst(2))" : ""
        let rawSearchText = "\(date.formatted(date: .abbreviated, time: .shortened)) \(iso) \(chineseDate) \(relativeDay) \(weekdayText) \(width) × \(height) \(width)x\(height) \(sizeText) \(sizeVariants) \(formatText)\(tall)"
        self.searchText = (rawSearchText.applyingTransform(
            .fullwidthToHalfwidth, reverse: false) ?? rawSearchText).lowercased()
    }
}

enum SeamHistory {
    /// Migration runs once per process: `directory` is read on
    /// every load/save, and re-checking (and potentially
    /// re-moving) the legacy folder each time let a concurrent
    /// load + save race the same file moves.
    private static let migrationLock = NSLock()
    private static var migrationChecked = false

    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SeamlyHistory", isDirectory: true)
        migrationLock.lock()
        if !migrationChecked {
            migrationChecked = true
            migrateLegacyHistory(into: dir, base: base)
        }
        migrationLock.unlock()
        return dir
    }

    /// One-time move of records saved by earlier builds into the
    /// Seamly history folder, so upgrades keep their history.
    private static func migrateLegacyHistory(into dir: URL, base: URL) {
        let fm = FileManager.default
        let legacy = base.appendingPathComponent("Stitched", isDirectory: true)
        // Directory only: a stray regular file named Stitched
        // listed as empty (contentsOfDirectory fails), so the
        // empty-folder cleanup below deleted it outright.
        guard (try? legacy.resourceValues(forKeys: [.isDirectoryKey]))?
            .isDirectory == true else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in (try? fm.contentsOfDirectory(atPath: legacy.path)) ?? [] {
            let dst = dir.appendingPathComponent(name)
            if !fm.fileExists(atPath: dst.path) {
                try? fm.moveItem(at: legacy.appendingPathComponent(name), to: dst)
            }
        }
        // Only remove the legacy folder once it is empty: a name
        // collision or failed move leaves files behind, and removing
        // the folder would delete those records for good.
        if ((try? fm.contentsOfDirectory(atPath: legacy.path)) ?? []).isEmpty {
            try? fm.removeItem(at: legacy)
        }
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
            // Only our own outputs: stray files in the folder (a
            // renamed image, a partial download) otherwise showed
            // up as history records the detail view could not open.
            guard ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            var width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
            var height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
            // EXIF orientations 5-8 transpose the image: pixel
            // dims are stored unrotated, so a rotated legacy record
            // displayed swapped dimensions and lost its 长图 badge.
            if let orientation = props[kCGImagePropertyOrientation] as? Int,
               (5...8).contains(orientation) {
                swap(&width, &height)
            }
            // A truncated/corrupt file can yield a source with
            // no pixel dimensions: it showed as a 0 × 0 record
            // whose detail view could never open.
            guard width > 0, height > 0 else { return nil }
            return SeamRecord(url: url, date: values?.contentModificationDate ?? .distantPast,
                                  bytes: values?.fileSize ?? 0,
                                  width: width, height: height)
        }.sorted { $0.date > $1.date }
    }

    static func delete(_ record: SeamRecord) throws {
        try FileManager.default.removeItem(at: record.url)
    }

    /// Clear-all must remove every image file in the folder, not
    /// just the records load() could read: a corrupt/truncated
    /// file is filtered out of the list (0-dimension guard), so
    /// deleting only loaded records left it behind forever —
    /// invisible, uncounted in the size capsule, and "清空"
    /// never actually emptied the folder. Returns failure count.
    static func deleteAll() -> Int {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        var failed = 0
        for url in urls
        // Regular files only: a folder named e.g. "backup.png"
        // in the history directory matched the extension test,
        // and removeItem on it deletes recursively — clear-all
        // wiped everything inside it, not just history images.
        where ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
            && (try? url.resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true {
            do { try FileManager.default.removeItem(at: url) }
            catch { failed += 1 }
        }
        return failed
    }
}

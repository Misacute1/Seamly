import Foundation

/// Runtime App Group discovery, shared verbatim by the main app and the
/// broadcast extension (each target compiles its own copy).
///
/// The group id must NOT be hardcoded: resigning tools such as Seal
/// replace `group.com.seamly.yeye` with a substitute group from the
/// certificate's provisioning profile (seen on device:
/// `group.111f1df2ddf3f85b.4`). With the hardcoded id,
/// `containerURL(forSecurityApplicationGroupIdentifier:)` returns nil,
/// the extension can never drop frames, and recording silently never
/// returns. So read the groups the signer actually granted from
/// embedded.mobileprovision, probe each container for real writability,
/// and only fall back to the hardcoded id when discovery finds nothing.
enum SeamlyAppGroup {
    static let fallback = "group.com.seamly.yeye"

    /// First granted group whose container exists and is writable.
    static let resolved: (identifier: String, container: URL)? = discover()

    static var identifier: String { resolved?.identifier ?? fallback }
    static var container: URL? { resolved?.container }

    /// Granted groups from the provisioning profile first, hardcoded
    /// fallback last, duplicates removed, order preserved.
    static var candidates: [String] {
        var seen = Set<String>()
        return (provisionedGroups + [fallback]).filter { seen.insert($0).inserted }
    }

    private static func discover() -> (identifier: String, container: URL)? {
        for identifier in candidates {
            guard let url = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: identifier) else { continue }
            if isWritable(url) { return (identifier, url) }
        }
        return nil
    }

    /// containerURL alone is not proof: a group we are not entitled to
    /// can still hand back a path the sandbox then refuses. Write and
    /// remove a probe file so only a genuinely shared, writable
    /// container is picked -- identically on both sides, so the main
    /// app and the extension always land on the same group.
    private static func isWritable(_ container: URL) -> Bool {
        // Per-process probe name: the app and the extension probe
        // the same container, and a shared name let one side remove
        // the file mid-write on the other and misjudge the group.
        let probe = container.appendingPathComponent(
            ".seamly-group-probe-\(ProcessInfo.processInfo.processIdentifier)")
        do {
            try FileManager.default.createDirectory(
                at: container, withIntermediateDirectories: true)
            try Data("seamly".utf8).write(to: probe, options: .atomic)
            try? FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    /// `com.apple.security.application-groups` from the Entitlements of
    /// embedded.mobileprovision. The profile is a CMS blob wrapping an
    /// XML plist; slice the plist out and parse it. For the extension,
    /// Bundle.main is the .appex, so also look in the enclosing .app.
    /// Cached: candidates/identifier are read on every status
    /// refresh, and re-reading + re-parsing the provisioning
    /// profile each time was pure waste. The profile cannot
    /// change while the process runs.
    static let provisionedGroups: [String] = loadProvisionedGroups()

    private static func loadProvisionedGroups() -> [String] {
        var urls: [URL] = []
        if let url = Bundle.main.url(
            forResource: "embedded", withExtension: "mobileprovision") {
            urls.append(url)
        }
        let bundleURL = Bundle.main.bundleURL
        urls.append(bundleURL.appendingPathComponent("embedded.mobileprovision"))
        urls.append(bundleURL.deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("embedded.mobileprovision"))

        for url in urls {
            guard let data = try? Data(contentsOf: url),
                  let groups = groups(inProvisionData: data),
                  !groups.isEmpty else { continue }
            return groups
        }
        return []
    }

    private static func groups(inProvisionData data: Data) -> [String]? {
        guard let start = data.range(of: Data("<?xml".utf8))?.lowerBound,
              let end = data.range(
                of: Data("</plist>".utf8),
                options: .backwards)?.upperBound,
              start < end else { return nil }
        let plistData = data.subdata(in: start..<end)
        guard let plist = try? PropertyListSerialization.propertyList(
                from: plistData, format: nil) as? [String: Any] else { return nil }
        let entitlements = plist["Entitlements"] as? [String: Any] ?? plist
        return entitlements["com.apple.security.application-groups"] as? [String]
    }
}

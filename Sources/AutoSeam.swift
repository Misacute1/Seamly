import AppIntents
import Photos
import UIKit
import UserNotifications

/// Shared auto-stitch pipeline used by the AppIntent (native install),
/// the seamly://auto-stitch URL (container launch passthrough),
/// and the minimal auto screen. Takes the newest screenshot batch,
/// stitches it, saves to history + Photos, and posts a notification.
enum AutoSeamService {
    /// URL launch + AppIntent (or a double URL open) can race two
    /// runs of the same batch: duplicate history files, duplicate
    /// Photos saves, duplicate banners. One run at a time; a
    /// concurrent caller gets a plain message, not a failure banner.
    @MainActor private static var isRunning = false

    @MainActor
    static func run() async throws -> String {
        guard !isRunning else { return "正在拼接，请稍等。" }
        isRunning = true
        defer { isRunning = false }
        let store = ScreenshotBatchStore()
        await store.refresh()
        guard store.assets.count >= 2 else {
            throw SeamInputError.notEnoughImages
        }
        let count = store.assets.count
        let images = try await store.originalImages()
        // Respect the 拼图设置 alignment toggle here too; the
        // shortcut path silently ignoring it made the setting look
        // broken. Absent key = default on, matching @AppStorage.
        let align = UserDefaults.standard.object(forKey: "autoAlign") == nil
            || UserDefaults.standard.bool(forKey: "autoAlign")
        let seamed = try await Task.detached(priority: .userInitiated) {
            try SeamEngine.combine(images, align: align)
        }.value
        let uiImage = UIImage(cgImage: seamed.image)
        // Normalize: any non-JPG stored value must save PNG data
        // under a .png name, not PNG bytes under a stray extension
        // the history loader then cannot read back.
        let format = UserDefaults.standard.string(forKey: "outputFormatV2") == "JPG" ? "JPG" : "PNG"
        // Encode + save off the main actor (see HomeView.createSeam).
        let url = try await Task.detached(priority: .userInitiated) {
            guard let data = format == "JPG"
                    ? uiImage.jpegData(compressionQuality: 1.0) : uiImage.pngData()
            else { throw SeamInputError.renderFailed }
            return try SeamHistory.save(data, fileExtension: format.lowercased())
        }.value
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        // Distinguish no permission from a failed write: both
        // used to read "相册未授权", sending the user to Settings
        // to fix a permission that was already granted when the
        // real failure was the Photos write itself.
        var savedNote = "已存入拼接历史（相册未授权）"
        if status == .authorized || status == .limited {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
                savedNote = "已存入相册"
            } catch {
                savedNote = "已存入拼接历史（存相册失败）"
            }
        }
        let message = seamed.usedCount < count
            ? "已自动折断不连续截图，拼接连续段 \(seamed.usedCount) / \(count) 张，长图 \(seamed.image.width)×\(seamed.image.height)，\(savedNote)。"
            : "已拼接 \(count) 张截图，长图 \(seamed.image.width)×\(seamed.image.height)，\(savedNote)。"
        await notify(title: "Seamly 拼接完成", body: message)
        return message
    }

    static func notify(title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString,
                                            content: content, trigger: nil)
        try? await center.add(request)
    }
}

/// Native-install path: Shortcuts / Control Center shortcut control /
/// Siri can run this without opening the app (openAppWhenRun = false).
/// Note: LiveContainer does not forward guest-app AppIntents to the
/// system; inside LC use the livecontainer-launch URL path instead.
struct SeamLatestIntent: AppIntent {
    static var title: LocalizedStringResource = "拼接最近截图"
    static var description = IntentDescription("自动找出最近一批截图，拼接成长图并存入相册，不打开 Seamly。")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        do {
            _ = try await AutoSeamService.run()
        } catch {
            await AutoSeamService.notify(title: "拼接失败", body: error.localizedDescription)
        }
        return .result()
    }
}

struct SeamlyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SeamLatestIntent(),
            phrases: [
                "用\(.applicationName)拼接截图",
                "\(.applicationName)自动拼接"
            ],
            shortTitle: "拼接最近截图",
            systemImageName: "rectangle.stack.badge.plus"
        )
    }
}

/// Foreground banner presenter: even when the app was opened by the
/// seamly://auto-stitch URL, completion/failure shows only as a banner
/// notification — never a result page.
final class SeamNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SeamNotificationPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

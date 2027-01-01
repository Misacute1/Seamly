import AppIntents
import Photos
import UIKit
import UserNotifications

/// Shared auto-stitch pipeline used by the AppIntent (native install),
/// the seamly://auto-stitch URL (container launch passthrough),
/// and the minimal auto screen. Takes the newest screenshot batch,
/// stitches it, saves to history, attempts a Photos write when authorized,
/// and posts a notification that reflects the actual save result.
enum AutoSeamService {
    @MainActor
    static func run() async throws -> String {
        let store = ScreenshotBatchStore()
        await store.refresh()
        guard store.assets.count >= 2 else {
            throw SeamInputError.notEnoughImages
        }
        let count = store.assets.count
        let images = try await store.originalImages()
        let seamed = try await Task.detached(priority: .userInitiated) {
            try SeamEngine.combine(images, align: true)
        }.value
        let uiImage = UIImage(cgImage: seamed.image)
        guard let data = uiImage.pngData() else { throw SeamInputError.renderFailed }
        let url = try SeamHistory.save(data, fileExtension: "png")
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        var photoSaveNote: String
        if status == .authorized || status == .limited {
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
                photoSaveNote = "已存入相册。"
            } catch {
                photoSaveNote = "已保存在 Seamly 历史，但未能写入相册。"
            }
        } else {
            photoSaveNote = "已保存在 Seamly 历史；未获相册写入授权。"
        }
        let message = seamed.usedCount < count
            ? "已自动折断不连续截图，拼接连续段 \(seamed.usedCount) / \(count) 张，长图 \(seamed.image.width)×\(seamed.image.height)。\(photoSaveNote)"
            : "已拼接 \(count) 张截图，长图 \(seamed.image.width)×\(seamed.image.height)。\(photoSaveNote)"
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
    static var description = IntentDescription("自动找出最近一批截图，拼接成长图并保存结果，不打开 Seamly。")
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

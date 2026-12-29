import AppIntents
import Photos
import SwiftUI
import UserNotifications

/// Shared auto-stitch pipeline used by the AppIntent (native install),
/// the seamly://auto-stitch URL (container launch passthrough),
/// and the minimal auto screen. Takes the newest screenshot batch,
/// stitches it, saves to history + Photos, and posts a notification.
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
        if status == .authorized || status == .limited {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
        }
        let message = seamed.usedCount < count
            ? "已自动折断不连续截图，拼接连续段 \(seamed.usedCount) / \(count) 张，长图 \(seamed.image.width)×\(seamed.image.height)，已存入相册。"
            : "已拼接 \(count) 张截图，长图 \(seamed.image.width)×\(seamed.image.height)，已存入相册。"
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

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let message = try await AutoSeamService.run()
            return .result(dialog: IntentDialog(stringLiteral: message))
        } catch {
            await AutoSeamService.notify(title: "拼接失败", body: error.localizedDescription)
            return .result(dialog: IntentDialog(stringLiteral: "拼接失败：\(error.localizedDescription)"))
        }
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

/// Minimal screen shown when launched via seamly://auto-stitch
/// (e.g. through LiveContainer's livecontainer-launch open-url
/// passthrough from a Control Center shortcut). Runs immediately,
/// shows only progress/result, no home UI interaction needed.
struct AutoSeamView: View {
    @State private var status = "正在自动拼接最近一批截图…"
    @State private var finished = false
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            if finished {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.green)
            } else {
                ProgressView().controlSize(.large)
            }
            Text(status)
                .font(.headline)
                .multilineTextAlignment(.center)
            if finished {
                Button("打开 Seamly") { onDone() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SeamBackdrop())
        .task {
            do {
                status = try await AutoSeamService.run()
            } catch {
                status = "拼接失败：\(error.localizedDescription)"
                await AutoSeamService.notify(title: "拼接失败", body: error.localizedDescription)
            }
            finished = true
        }
    }
}

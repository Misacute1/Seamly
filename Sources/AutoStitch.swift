import AppIntents
import Photos
import SwiftUI
import UserNotifications

/// Shared auto-stitch pipeline used by the AppIntent (native install),
/// the stitchcap://auto-stitch URL (LiveContainer launch passthrough),
/// and the minimal auto screen. Takes the newest screenshot batch,
/// stitches it, saves to history + Photos, and posts a notification.
enum AutoStitchService {
    @MainActor
    static func run() async throws -> String {
        let store = ScreenshotBatchStore()
        await store.refresh()
        guard store.assets.count >= 2 else {
            throw StitchInputError.notEnoughImages
        }
        let count = store.assets.count
        let images = try await store.originalImages()
        let stitched = try await Task.detached(priority: .userInitiated) {
            try StitchEngine.combine(images, align: true)
        }.value
        let uiImage = UIImage(cgImage: stitched.image)
        guard let data = uiImage.pngData() else { throw StitchInputError.renderFailed }
        let url = try StitchHistory.save(data, fileExtension: "png")
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        if status == .authorized || status == .limited {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
        }
        let message = "已拼接 \(count) 张截图，长图 \(stitched.image.width)×\(stitched.image.height)，已存入相册。"
        await notify(title: "拼图完成", body: message)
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
struct StitchLatestIntent: AppIntent {
    static var title: LocalizedStringResource = "拼接最近截图"
    static var description = IntentDescription("自动找出最近一批截图，拼接成长图并存入相册，不打开拼图。")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            let message = try await AutoStitchService.run()
            return .result(dialog: IntentDialog(stringLiteral: message))
        } catch {
            await AutoStitchService.notify(title: "拼接失败", body: error.localizedDescription)
            return .result(dialog: IntentDialog(stringLiteral: "拼接失败：\(error.localizedDescription)"))
        }
    }
}

struct StitchCapShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StitchLatestIntent(),
            phrases: [
                "用\(.applicationName)拼接截图",
                "\(.applicationName)自动拼接"
            ],
            shortTitle: "拼接最近截图",
            systemImageName: "rectangle.stack.badge.plus"
        )
    }
}

/// Minimal screen shown when launched via stitchcap://auto-stitch
/// (e.g. through LiveContainer's livecontainer-launch open-url
/// passthrough from a Control Center shortcut). Runs immediately,
/// shows only progress/result, no home UI interaction needed.
struct AutoStitchView: View {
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
                Button("打开拼图") { onDone() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StitchBackdrop())
        .task {
            do {
                status = try await AutoStitchService.run()
            } catch {
                status = "拼接失败：\(error.localizedDescription)"
                await AutoStitchService.notify(title: "拼接失败", body: error.localizedDescription)
            }
            finished = true
        }
    }
}

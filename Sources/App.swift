import SwiftUI
import UserNotifications

@main
struct SeamlyApp: App {
    init() {
        UNUserNotificationCenter.current().delegate = SeamNotificationPresenter.shared
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(.light)
                .onOpenURL { url in
                    // seamly://auto-stitch — container launch passthrough.
                    // No result page: stitch silently, banner only.
                    // Native/certificate installs should use the
                    // 拼接最近截图 AppIntent action instead, which never
                    // opens the app at all.
                    guard url.scheme == "seamly", url.host == "auto-stitch" else { return }
                    Task {
                        do {
                            _ = try await AutoSeamService.run()
                        } catch {
                            await AutoSeamService.notify(title: "拼接失败", body: error.localizedDescription)
                        }
                    }
                }
        }
    }
}

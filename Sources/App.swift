import SwiftUI

@main
struct SeamlyApp: App {
    @State private var autoMode = false

    var body: some Scene {
        WindowGroup {
            Group {
                if autoMode {
                    AutoSeamView { autoMode = false }
                } else {
                    HomeView()
                }
            }
            .preferredColorScheme(.light)
            .onOpenURL { url in
                // seamly://auto-stitch — also reached inside
                // LiveContainer via livecontainer-launch open-url passthrough.
                if url.scheme == "seamly", url.host == "auto-stitch" {
                    autoMode = true
                }
            }
        }
    }
}

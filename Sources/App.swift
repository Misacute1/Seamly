import SwiftUI

@main
struct StitchCapApp: App {
    @State private var autoMode = false

    var body: some Scene {
        WindowGroup {
            Group {
                if autoMode {
                    AutoStitchView { autoMode = false }
                } else {
                    HomeView()
                }
            }
            .preferredColorScheme(.light)
            .onOpenURL { url in
                // seamly://auto-stitch (legacy stitchcap:// also accepted) — also reached inside
                // LiveContainer via livecontainer-launch open-url passthrough.
                if (url.scheme == "seamly" || url.scheme == "stitchcap"), url.host == "auto-stitch" {
                    autoMode = true
                }
            }
        }
    }
}

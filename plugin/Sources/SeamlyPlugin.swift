import Foundation
import SwiftUI
import GnoixPluginKit

/// Gnoix plugin entry point. The host finds this class by the @objc name in
/// manifest.json (entryClass) and calls register() after dlopen.
@objc(SeamlyPluginEntry)
@MainActor
public final class SeamlyPluginEntry: NSObject, GnoixPluginEntryPoint {
    public static func register() {
        ModuleRegistry.shared.register(
            RegisteredModule(
                descriptor: SeamlyModule.descriptor,
                capabilities: SeamlyModule.capabilities,
                makeModule: { SeamlyModule() }
            )
        )
    }
}

@MainActor
final class SeamlyModule: GnoixModule {
    static var descriptor: GnoixModuleDescriptor {
        GnoixModuleDescriptor(
            id: "com.seamly.yeye",
            title: "拼图",
            iconSystemName: "rectangle.stack",
            order: 90,
            version: "2.1.0"
        )
    }

    func makeRootView(context: GnoixModuleContext) -> AnyView {
        AnyView(
            HomeView()
                .preferredColorScheme(.light)
        )
    }
}

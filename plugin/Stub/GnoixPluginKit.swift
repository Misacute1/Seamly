// Minimal link-time declarations for the Gnoix plugin contract (apiVersion 1).
// Only the types Seamly uses are declared, with signatures matching the host
// SDK. This stub is compiled solely so the plugin can link; it is NOT shipped
// in the .gnoixplugin package. At runtime dyld resolves
// @rpath/GnoixPluginKit.framework/GnoixPluginKit to the host's embedded copy,
// so ModuleRegistry.shared is the host's registry.

import Foundation
import SwiftUI

public struct GnoixModuleDescriptor: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let iconSystemName: String
    public let order: Int
    public let version: String

    public init(id: String, title: String, iconSystemName: String, order: Int, version: String = "1.0.0") {
        self.id = id
        self.title = title
        self.iconSystemName = iconSystemName
        self.order = order
        self.version = version
    }
}

public enum GnoixCapability: String, Hashable, CaseIterable {
    case jit
    case backgroundAudio
    case localNetwork
    case largeCache
}

public protocol GnoixPreferencesProviding: AnyObject {
    func bool(forKey key: String) -> Bool
    func integer(forKey key: String) -> Int
    func string(forKey key: String) -> String?
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

@MainActor
public protocol GnoixThemeProviding: AnyObject {
    var accentColor: Color { get }
    var cardCornerRadius: CGFloat { get }
    var isDarkMode: Bool { get }
}

public protocol GnoixStorageProviding: AnyObject {
    var dataDirectory: URL { get }
    var cacheDirectory: URL { get }
    func currentUsageBytes() -> Int64
    func clearCache() throws
}

@MainActor
public protocol GnoixNetworkMonitoring: AnyObject {
    var isConnected: Bool { get }
    var isWiFi: Bool { get }
}

public enum GnoixLogLevel: Int {
    case info = 0
    case warn = 1
    case error = 2
}

public protocol GnoixLogging: AnyObject {
    func log(_ message: String, level: GnoixLogLevel, tag: String)
}

public struct GnoixModuleContext {
    public let moduleID: String
    public let preferences: GnoixPreferencesProviding
    public let theme: GnoixThemeProviding
    public let storage: GnoixStorageProviding
    public let network: GnoixNetworkMonitoring
    public let logger: GnoixLogging

    public init(moduleID: String,
                preferences: GnoixPreferencesProviding,
                theme: GnoixThemeProviding,
                storage: GnoixStorageProviding,
                network: GnoixNetworkMonitoring,
                logger: GnoixLogging) {
        self.moduleID = moduleID
        self.preferences = preferences
        self.theme = theme
        self.storage = storage
        self.network = network
        self.logger = logger
    }
}

@MainActor
public protocol GnoixModule: AnyObject {
    static var descriptor: GnoixModuleDescriptor { get }
    static var capabilities: Set<GnoixCapability> { get }
    func makeRootView(context: GnoixModuleContext) -> AnyView
    func makeSettingsView(context: GnoixModuleContext) -> AnyView?
    func moduleDidActivate()
    func moduleDidDeactivate()
    func moduleWillUnload()
}

public extension GnoixModule {
    static var capabilities: Set<GnoixCapability> { [] }
    func makeSettingsView(context: GnoixModuleContext) -> AnyView? { nil }
    func moduleDidActivate() {}
    func moduleDidDeactivate() {}
    func moduleWillUnload() {}
}

public struct RegisteredModule: Identifiable {
    public var id: String { descriptor.id }
    public let descriptor: GnoixModuleDescriptor
    public let capabilities: Set<GnoixCapability>
    public let makeModule: () -> GnoixModule
    public let onInstanceCreated: ((GnoixModule) -> Void)?

    public init(descriptor: GnoixModuleDescriptor,
                capabilities: Set<GnoixCapability>,
                makeModule: @escaping () -> GnoixModule) {
        self.init(descriptor: descriptor, capabilities: capabilities,
                  makeModule: makeModule, onInstanceCreated: nil)
    }

    public init(descriptor: GnoixModuleDescriptor,
                capabilities: Set<GnoixCapability>,
                makeModule: @escaping () -> GnoixModule,
                onInstanceCreated: ((GnoixModule) -> Void)?) {
        self.descriptor = descriptor
        self.capabilities = capabilities
        self.makeModule = makeModule
        self.onInstanceCreated = onInstanceCreated
    }
}

@MainActor
public final class ModuleRegistry {
    public static let shared = ModuleRegistry()
    private init() {}
    public func register(_ module: RegisteredModule) {}
}

@objc(GnoixPluginEntryPoint)
@MainActor
public protocol GnoixPluginEntryPoint: AnyObject {
    static func register()
}

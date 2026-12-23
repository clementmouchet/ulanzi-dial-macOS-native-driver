import AppKit
import Carbon.HIToolbox
import ServiceManagement

enum MenuBarVisibility: String, CaseIterable, Codable {
    case whenConnected, always, never

    var title: String {
        switch self {
        case .whenConnected: String(localized: "When Connected")
        case .always: String(localized: "Always")
        case .never: String(localized: "Never")
        }
    }

    func isVisible(connected: Bool) -> Bool {
        switch self {
        case .whenConnected: connected
        case .always: true
        case .never: false
        }
    }
}

enum SharedDriverSettings {
    static let driverName = "Dial OSS Driver.app"
    static let driverSuffix = ".driver"
    static let appIdentifier = {
        let id = Bundle.main.bundleIdentifier ?? "io.github.clementmouchet.dial-oss"
        return id.hasSuffix(driverSuffix) ? String(id.dropLast(driverSuffix.count)) : id
    }()
    static let driverIdentifier = appIdentifier + driverSuffix

    static let mappingsKey = "controlMappings"
    static let shortcutKey = "settingsShortcut"
    static let menuBarVisibilityKey = "menuBarVisibility"
    static let menuBarIconKey = "menuBarIconChoice"
    static let hapticsModeKey = "hapticsMode"
    static let profileSwitchOverlayKey = "showProfileSwitchOverlay"
    static let virtualShuttleOverlayAppearanceKey = "virtualShuttleOverlayAppearance"
    static var defaults: UserDefaults { UserDefaults(suiteName: appIdentifier) ?? .standard }
    static var loginItem: SMAppService { .loginItem(identifier: driverIdentifier) }

    static func menuBarVisibility(in defaults: UserDefaults) -> MenuBarVisibility {
        if let value = defaults.object(forKey: menuBarVisibilityKey) {
            return (value as? String).flatMap(MenuBarVisibility.init(rawValue:)) ?? .whenConnected
        }
        if let always = defaults.object(forKey: "alwaysShowsMenuBar") {
            return (always as? Bool) == true ? .always : .whenConnected
        }
        return (defaults.object(forKey: "showsMenuBar") as? Bool) == false ? .never : .whenConnected
    }

    static let defaultShortcut = Shortcut(
        keyCode: UInt16(kVK_ANSI_D),
        modifiers: KeyboardModifiers([.control, .option, .command]).rawValue,
        keyName: "D"
    )

    static func driverURL(in app: URL) -> URL {
        app.appendingPathComponent("Contents/Library/LoginItems", isDirectory: true)
            .appendingPathComponent(driverName, isDirectory: true)
    }

    static func containingApp(for driver: URL) -> URL {
        var url = driver
        for _ in 0..<4 { url.deleteLastPathComponent() }
        return url
    }

    static func owns(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == appIdentifier || app.bundleIdentifier == driverIdentifier
    }

    static func ownsBundleID(_ id: String) -> Bool {
        id.caseInsensitiveCompare(appIdentifier) == .orderedSame ||
            id.caseInsensitiveCompare(driverIdentifier) == .orderedSame
    }
}

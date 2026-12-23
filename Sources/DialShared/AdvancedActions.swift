import CoreGraphics
import Foundation

struct KeyboardModifiers: OptionSet, Codable, Hashable {
    let rawValue: UInt64

    static let control = Self(rawValue: CGEventFlags.maskControl.rawValue)
    static let option = Self(rawValue: CGEventFlags.maskAlternate.rawValue)
    static let shift = Self(rawValue: CGEventFlags.maskShift.rawValue)
    static let command = Self(rawValue: CGEventFlags.maskCommand.rawValue)

    static let choices: [(flag: Self, symbol: String, title: String)] = [
        (.control, "⌃", String(localized: "keyboard.control", defaultValue: "Control", comment: "Control modifier key.")),
        (.option, "⌥", String(localized: "Option", comment: "Option modifier key.")),
        (.shift, "⇧", String(localized: "Shift", comment: "Shift modifier key.")),
        (.command, "⌘", String(localized: "Command", comment: "Command modifier key."))
    ]

    var flags: CGEventFlags {
        CGEventFlags(rawValue: intersection([.control, .option, .shift, .command]).rawValue)
    }

    var label: String {
        Self.choices.filter { contains($0.flag) }.map(\.symbol).joined()
    }

    var actionValue: Self? {
        flags.isEmpty ? nil : Self(rawValue: flags.rawValue)
    }
}

enum ProfileSwitchTarget: Codable, Equatable, Hashable {
    case next, previous, automatic, profile(String)
    case nextForApp, previousForApp

    func title(in profiles: [DialProfile]) -> String {
        switch self {
        case .next: String(localized: "Next Profile Including Manual")
        case .previous: String(localized: "Previous Profile Including Manual")
        case .nextForApp: String(localized: "Next Profile for Current App")
        case .previousForApp: String(localized: "Previous Profile for Current App")
        case .automatic: String(localized: "Automatic Selection")
        case .profile(let id): profiles.first(where: { $0.id == id })?.name ?? String(localized: "Missing Profile")
        }
    }
}

enum SystemCommand: String, Codable, CaseIterable {
    case brightnessUp, brightnessDown, eject
    case appExpose, showDesktop, missionControl, notificationCenter, stageManager
    case spaceLeft, spaceRight, switchApp, nextWindow, previousWindow, toggleFullScreen
    case minimizeWindow, minimizeAllWindows, hideApplication, hideOtherApplications, toggleDock
    case fillWindow, centerWindow, tileWindowLeft, tileWindowRight, tileWindowTop, tileWindowBottom, restoreWindowSize
    case arrangeWindowsLeftRight, arrangeWindowsRightLeft, arrangeWindowsTopBottom, arrangeWindowsBottomTop
    case spotlight, finderSearch, controlCenter, showApps, characterViewer
    case screenshotOptions, captureScreen, captureSelection, forceQuitDialog, quickNote
    case accessibilityShortcuts, focusMenuBar, focusDock, focusStatusMenu, previousInputSource, nextInputSource
    case lockComputer, logOut, switchUser, sleep, restart, shutDown, energyMode

    enum Category: CaseIterable, Hashable {
        case audio, media, display, desktop, windowTiling, tools, accessibility, session, power

        var title: String {
            switch self {
            case .audio: String(localized: "Audio")
            case .media: String(localized: "Media")
            case .display: String(localized: "Display")
            case .desktop: String(localized: "Windows and Desktop")
            case .windowTiling: String(localized: "Window Tiling")
            case .tools: String(localized: "System Tools")
            case .accessibility: String(localized: "Accessibility")
            case .session: String(localized: "Session")
            case .power: String(localized: "Power")
            }
        }
    }

    var category: Category {
        switch self {
        case .brightnessUp, .brightnessDown: .display
        case .eject: .media
        case .appExpose, .showDesktop, .missionControl, .notificationCenter, .stageManager,
             .spaceLeft, .spaceRight, .switchApp, .nextWindow, .previousWindow, .toggleFullScreen,
             .minimizeWindow, .minimizeAllWindows, .hideApplication, .hideOtherApplications, .toggleDock: .desktop
        case .fillWindow, .centerWindow, .tileWindowLeft, .tileWindowRight, .tileWindowTop, .tileWindowBottom,
             .restoreWindowSize, .arrangeWindowsLeftRight, .arrangeWindowsRightLeft,
             .arrangeWindowsTopBottom, .arrangeWindowsBottomTop: .windowTiling
        case .spotlight, .finderSearch, .controlCenter, .showApps, .characterViewer, .screenshotOptions,
             .captureScreen, .captureSelection, .forceQuitDialog, .quickNote: .tools
        case .accessibilityShortcuts, .focusMenuBar, .focusDock, .focusStatusMenu,
             .previousInputSource, .nextInputSource: .accessibility
        case .lockComputer, .logOut, .switchUser: .session
        case .sleep, .restart, .shutDown, .energyMode: .power
        }
    }

    var title: String {
        switch self {
        case .brightnessUp: String(localized: "Brightness Up")
        case .brightnessDown: String(localized: "Brightness Down")
        case .eject: String(localized: "Eject")
        case .appExpose: String(localized: "App Exposé")
        case .showDesktop: String(localized: "Show Desktop")
        case .missionControl: String(localized: "Mission Control")
        case .notificationCenter: String(localized: "Notification Center")
        case .stageManager: String(localized: "Toggle Stage Manager")
        case .spaceLeft: String(localized: "Switch Space Left")
        case .spaceRight: String(localized: "Switch Space Right")
        case .switchApp: String(localized: "Switch App")
        case .nextWindow: String(localized: "Next Window")
        case .previousWindow: String(localized: "Previous Window")
        case .toggleFullScreen: String(localized: "Toggle Full Screen")
        case .minimizeWindow: String(localized: "Minimize Window")
        case .minimizeAllWindows: String(localized: "Minimize All Windows")
        case .hideApplication: String(localized: "Hide App")
        case .hideOtherApplications: String(localized: "Hide Other Apps")
        case .toggleDock: String(localized: "Toggle Dock")
        case .fillWindow: String(localized: "Fill Desktop with Window")
        case .centerWindow: String(localized: "Center Window")
        case .tileWindowLeft: String(localized: "Tile Window Left")
        case .tileWindowRight: String(localized: "Tile Window Right")
        case .tileWindowTop: String(localized: "Tile Window Top")
        case .tileWindowBottom: String(localized: "Tile Window Bottom")
        case .restoreWindowSize: String(localized: "Restore Previous Window Size")
        case .arrangeWindowsLeftRight: String(localized: "Arrange Windows Left and Right")
        case .arrangeWindowsRightLeft: String(localized: "Arrange Windows Right and Left")
        case .arrangeWindowsTopBottom: String(localized: "Arrange Windows Top and Bottom")
        case .arrangeWindowsBottomTop: String(localized: "Arrange Windows Bottom and Top")
        case .spotlight: String(localized: "Spotlight")
        case .finderSearch: String(localized: "Search in Finder")
        case .controlCenter: String(localized: "Control Center")
        case .showApps: String(localized: "Show Apps")
        case .characterViewer: String(localized: "Emoji and Symbols")
        case .screenshotOptions: String(localized: "Screenshot and Recording Controls")
        case .captureScreen: String(localized: "Capture Entire Screen")
        case .captureSelection: String(localized: "Capture Selected Area")
        case .forceQuitDialog: String(localized: "Force Quit Applications…")
        case .quickNote: String(localized: "Quick Note")
        case .accessibilityShortcuts: String(localized: "Accessibility Shortcuts")
        case .focusMenuBar: String(localized: "Focus Menu Bar")
        case .focusDock: String(localized: "Focus Dock")
        case .focusStatusMenu: String(localized: "Focus Menu Bar Status Items")
        case .previousInputSource: String(localized: "Previous Input Source")
        case .nextInputSource: String(localized: "Next Input Source")
        case .lockComputer: String(localized: "Lock Screen")
        case .logOut: String(localized: "Log Out…")
        case .switchUser: String(localized: "Switch User")
        case .sleep: String(localized: "Sleep")
        case .restart: String(localized: "Restart…")
        case .shutDown: String(localized: "Shut Down…")
        case .energyMode: String(localized: "Energy Mode Settings…")
        }
    }
}

extension MediaKey {
    var category: SystemCommand.Category {
        switch self {
        case .playPause, .previous, .next: .media
        case .volumeDown, .volumeUp, .mute: .audio
        }
    }
}

struct MappingOptions: Codable, Equatable {
    var note = ""
    var repeatMode: ButtonRepeatMode = .once
}

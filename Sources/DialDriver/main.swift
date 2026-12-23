import AppKit

@MainActor
private final class DriverDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum ProfileChoice {
        case automatic
        case manual(String)
        case application(String, ProfileApplication)
    }

    private lazy var runtime = DialDriverRuntime()
    private let hotKey = SettingsHotKey()
    private var server: DriverIPCServer?
    private var menuServer: DriverIPCServer?
    private var statusItem: NSStatusItem?
    private var deviceItem: NSMenuItem?
    private var menuBarIconChoice = MenuBarIconChoice.dial
    private var menuBarVisibility = MenuBarVisibility.whenConnected {
        didSet { updateStatusItemVisibility() }
    }
    private var shortcutError: String?
    private var relaunching = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let server = DriverIPCServer(handler: { [weak self] command in
            self?.handle(command) ?? DriverResponse(error: String(localized: "Dial OSS Driver is quitting."))
        }) else {
            NSApp.terminate(nil)
            return
        }
        self.server = server
        menuServer = DriverIPCServer.menuShortcuts(handler: AppMenuShortcuts.read)

        let defaults = SharedDriverSettings.defaults
        let shortcut = defaults.data(forKey: SharedDriverSettings.shortcutKey)
            .flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? SharedDriverSettings.defaultShortcut
        hotKey.onPress = { [weak self] in self?.openSettings() }
        do {
            try hotKey.register(shortcut)
        } catch {
            shortcutError = error.localizedDescription
        }

        menuBarVisibility = SharedDriverSettings.menuBarVisibility(in: defaults)
        menuBarIconChoice = defaults.string(forKey: SharedDriverSettings.menuBarIconKey)
            .flatMap(MenuBarIconChoice.init(rawValue:)) ?? .dial
        installStatusMenu()
        runtime.onConnectionChange = { [weak self] in self?.updateStatusItemVisibility() }
        runtime.onVirtualShuttlePositionChange = { [weak self] position in
            self?.updateStatusIcon(virtualShuttlePosition: position)
        }
        runtime.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard server != nil else { return }
        hotKey.unregister()
        runtime.onVirtualShuttlePositionChange = nil
        runtime.onConnectionChange = nil
        runtime.stop()
        menuServer = nil
        server = nil
    }

    private func statusResponse(error commandError: String? = nil) -> DriverResponse {
        let nextCheck = runtime.prepareSnapshot()
        let error = [runtime.mappingError, shortcutError].compactMap { $0 }.joined(separator: "\n")
        let shuttle = runtime.virtualShuttleSnapshot
        let snapshot = DriverSnapshot(
            status: runtime.status,
            activeControls: runtime.activeControls,
            lastInput: runtime.lastInput,
            dialSteps: runtime.dialSteps,
            activeProfile: runtime.activeProfile,
            accessibility: runtime.accessibility,
            showsMenuBar: statusItem?.isVisible ?? false,
            error: error.isEmpty ? nil : error,
            virtualShuttlePosition: shuttle.position,
            recordedCombination: runtime.recordedCombination,
            virtualShuttleTransitions: shuttle.transitions.isEmpty ? nil : shuttle.transitions,
            virtualShuttleMovement: shuttle.movement,
            previewCombination: runtime.previewCombination,
            virtualShuttlePreview: shuttle.preview,
            activeDialTurn: runtime.activeDialTurn,
            alwaysShowsMenuBar: menuBarVisibility == .always,
            menuBarVisibility: menuBarVisibility
        )
        return DriverResponse(snapshot: snapshot, error: commandError, nextStatusCheck: nextCheck)
    }

    private func handle(_ command: DriverCommand) -> DriverResponse {
        switch command {
        case .status(let shuttlePreview):
            runtime.setVirtualShuttlePreview(shuttlePreview)
        case .updateMappings(let settings):
            runtime.replaceMappings(settings)
        case .reconnect:
            runtime.reconnect()
        case .setHaptics(let enabled):
            return handle(.setHapticsMode(enabled ? .on : .off))
        case .setHapticsMode(let mode):
            guard runtime.setHapticsMode(mode) else {
                return statusResponse(error: String(localized: "The dial isn’t ready to change haptic feedback."))
            }
        case .setTimer(let timer, let seconds):
            guard runtime.setTimer(timer, seconds: seconds) else {
                return statusResponse(error: String(localized: "The dial isn’t ready to change this timer."))
            }
        case .requestAccessibility:
            DispatchQueue.main.async { [weak self] in self?.runtime.requestAccessibility() }
        case .restartForAccessibility:
            guard !relaunching else { return DriverResponse() }
            runtime.refreshAccessibility()
            if runtime.accessibility { break }
            do {
                try DriverRelaunch.schedule()
                relaunching = true
                DispatchQueue.main.async { NSApp.terminate(nil) }
                return DriverResponse()
            } catch {
                return DriverResponse(error: error.localizedDescription)
            }
        case .setShortcut(let shortcut):
            do {
                try hotKey.register(shortcut)
                shortcutError = nil
            } catch {
                return DriverResponse(error: error.localizedDescription)
            }
        case .setMenuBarVisibility(let visibility):
            menuBarVisibility = visibility
        case .setMenuBarAlwaysVisible(let always):
            menuBarVisibility = always ? .always : .whenConnected
        case .setMenuBarVisible(let visible):
            menuBarVisibility = visible ? .always : .never
        case .setMenuBarIcon(let name):
            guard let choice = MenuBarIconChoice(rawValue: name) else {
                return DriverResponse(error: String(localized: "This menu bar icon is unavailable."))
            }
            menuBarIconChoice = choice
            updateStatusIcon(virtualShuttlePosition: runtime.virtualShuttlePosition)
        case .setProfileSwitchOverlay(let enabled):
            runtime.setProfileSwitchOverlay(enabled)
        case .activateProfile(let selection):
            runtime.activateProfile(selection)
        case .setCombinationCapture(let token):
            runtime.setCombinationCapture(token)
        case .appMenuShortcuts:
            return DriverResponse(error: String(localized: "App menus use a separate driver connection."))
        }
        return statusResponse()
    }

    @objc private func openSettings() {
        let url = SharedDriverSettings.containingApp(for: Bundle.main.bundleURL)
        guard Bundle(url: url)?.bundleIdentifier == SharedDriverSettings.appIdentifier else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func selectProfile(_ item: NSMenuItem) {
        guard runtime.status.connection == .connected, let choice = item.representedObject as? ProfileChoice else { return }
        switch choice {
        case .automatic:
            runtime.activateProfile(.automatic, showOverlay: true)
        case .manual(let id):
            runtime.activateManualProfile(id)
        case .application(let id, let target):
            runtime.activateApplicationProfile(id, for: target)
        }
    }

    @objc private func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    private func updateStatusIcon(virtualShuttlePosition: Int?) {
        guard let button = statusItem?.button else { return }
        button.image = menuBarIconChoice.image(virtualShuttlePosition: virtualShuttlePosition)
        let title = if let virtualShuttlePosition {
            String(localized: "Dial OSS, Virtual Shuttle, \(VirtualShuttleControl.positionTitle(virtualShuttlePosition))")
        } else {
            "Dial OSS"
        }
        button.setAccessibilityLabel(title)
        button.toolTip = title
    }

    private func updateStatusItemVisibility() {
        statusItem?.isVisible = menuBarVisibility.isVisible(connected: runtime.status.connection == .connected)
    }

    private func installStatusMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.isVisible = false
        item.button?.imagePosition = .imageOnly

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(.sectionHeader(title: String(localized: "Connected Devices")))
        let device = NSMenuItem(title: "Ulanzi D100H", action: nil, keyEquivalent: "")
        device.isEnabled = false
        menu.addItem(device)
        deviceItem = device
        menu.addItem(.separator())

        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: String(localized: "Bluetooth Settings…"), action: #selector(openBluetoothSettings), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Driver"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp

        item.menu = menu
        statusItem = item
        updateStatusIcon(virtualShuttlePosition: runtime.virtualShuttlePosition)
        updateStatusItemVisibility()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusItem?.menu, let deviceItem else { return }
        runtime.refreshActiveProfile()
        let status = runtime.status

        guard status.connection == .connected else {
            deviceItem.view = nil
            deviceItem.toolTip = nil
            deviceItem.title = String(localized: "No D100H Connected")
            deviceItem.subtitle = status.connectionTitle
            deviceItem.submenu = nil
            deviceItem.isEnabled = false
            return
        }

        deviceItem.title = status.transport == .usb ? "Ulanzi D100H · USB" : "Ulanzi D100H"
        let active = runtime.activeProfile
        let name = active.displayName
        let profileName = runtime.manualProfileID != nil
            ? String(localized: "\(name) (Manual)", comment: "Profile name when selected manually.")
            : name
        let profile = String(localized: "Profile · \(profileName)", comment: "Active profile in the menu bar device row.")
        deviceItem.subtitle = profile
        deviceItem.submenu = profileMenu()
        deviceItem.isEnabled = deviceItem.hasSubmenu
        let battery = MenuBarBattery(status: status)
        deviceItem.view = battery.map {
            MenuBarDeviceRow(title: deviceItem.title, subtitle: profile, battery: $0, hasSubmenu: deviceItem.hasSubmenu)
        }
        deviceItem.toolTip = battery?.summary
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard menu === statusItem?.menu, let row = deviceItem?.view as? MenuBarDeviceRow else { return }
        row.isHighlighted = item === deviceItem
    }

    private func profileMenu() -> NSMenu? {
        let manualProfiles = runtime.manualProfilesForMenu.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        let target = runtime.profileMenuApplication
        let appProfiles = target.map { runtime.applicationProfilesForMenu(for: $0) } ?? []
        let active = runtime.activeProfile
        guard !manualProfiles.isEmpty || appProfiles.count > 1 || active.isManual else { return nil }

        let menu = NSMenu()
        menu.addItem(profileItem(String(localized: "Resume Automatic Selection"), choice: .automatic, selected: !active.isManual))
        if !manualProfiles.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: String(localized: "Manual Profiles")))
            for profile in manualProfiles {
                menu.addItem(profileItem(profile.name, choice: .manual(profile.id), selected: runtime.manualProfileID == profile.id))
            }
        }
        if let target, appProfiles.count > 1 {
            menu.addItem(.separator())
            if let name = target.name { menu.addItem(.sectionHeader(title: name)) }
            for profile in appProfiles {
                menu.addItem(profileItem(profile.name, choice: .application(profile.id, target), selected: active.id == profile.id))
            }
        }
        return menu
    }

    private func profileItem(_ title: String, choice: ProfileChoice, selected: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(selectProfile(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = choice
        item.state = selected ? .on : .off
        return item
    }
}

DriverRelaunch.runHelperIfRequested()

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = DriverDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

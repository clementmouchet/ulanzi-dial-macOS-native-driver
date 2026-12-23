import AppKit
import Carbon.HIToolbox
import Combine
import ServiceManagement

@MainActor
final class DialModel: ObservableObject {
    let preview: Bool
    let history = SettingsHistory()
    static let defaultSettingsShortcut = SharedDriverSettings.defaultShortcut

    @Published private(set) var mappings: DialMappings
    @Published private(set) var status = D100HStatus(connection: .stopped)
    @Published private(set) var accessibility = false
    @Published private(set) var driverReachable = false
    @Published private(set) var loginEnabled = false
    @Published private(set) var loginNeedsApproval = false
    @Published private(set) var activeControls: Set<D100HControl> = []
    @Published private(set) var lastInput: D100HControl?
    @Published private(set) var activeDialTurn: D100HControl?
    @Published private(set) var virtualShuttlePosition: Int?
    @Published private(set) var virtualShuttleTransitions: Set<VirtualShuttleControl> = []
    @Published private(set) var virtualShuttleMovement: VirtualShuttleControl?
    @Published private(set) var virtualShuttlePreview: VirtualShuttlePreviewTarget?
    @Published private(set) var capturedCombination: ButtonCombination?
    @Published private(set) var previewCombination: ButtonCombination?
    @Published private(set) var activeProfile = ActiveDialProfile()
    @Published var driverError: String?
    @Published private(set) var menuBarVisibility = MenuBarVisibility.whenConnected
    @Published private(set) var appIconChoice = AppIconChoice.dial
    @Published private(set) var menuBarIconChoice = MenuBarIconChoice.dial
    @Published private(set) var showsProfileSwitchOverlay = false
    @Published private(set) var virtualShuttleOverlayAppearance = VirtualShuttleOverlayAppearance(storedValue: nil)
    @Published private(set) var mappingViewMode = DialMappingViewMode.diagram
    @Published private(set) var hidesMissingProfiles = false
    @Published private(set) var sidebarWidth = 215.0
    @Published private(set) var settingsShortcut = DialModel.defaultSettingsShortcut
    @Published var showsDriverSettings = false
    @Published var showsAccessibilitySetup = false
    @Published private var hasOfferedAccessibilitySetup = false

    private let defaults = SharedDriverSettings.defaults
    private let ipc = DriverIPCClient()
    private let ipcQueue = DispatchQueue(label: "Dial OSS settings connection", qos: .userInitiated)
    private let statusMonitor = SettingsStatusMonitor()
    private var refreshQueued = false
    private var launchInProgress = false
    private var refreshInProgress = false
    private var commandRevision = 0
    private var restartingDriverAfterLoginChange = false
    private var replyToTermination: (() -> Void)?
    private var lastReportedDriverError: String?
    private var pendingMappings: DialMappings?
    private var pendingProfileSwitchOverlay: Bool?
    private var combinationCaptureToken: UUID?
    private var settingsWindowIsKey = false
    private var requestedShuttlePreview: VirtualShuttlePreviewTarget?
    private var previewPulses: [D100HControl: Task<Void, Never>] = [:]
    private var previewProfileSession = ProfileSession()
    private var maySave = true
    private var preparedPresetEdits: [UUID: PreparedPresetEdit] = [:]
    private var presetEditJournal = PresetEditJournal()

    var activeProfileID: String? { activeProfile.id }

    init(preview: Bool) {
        self.preview = preview
        mappings = DialMappings()
        if !preview {
            menuBarVisibility = SharedDriverSettings.menuBarVisibility(in: defaults)
            appIconChoice = defaults.string(forKey: "appIconChoice").flatMap(AppIconChoice.init(rawValue:)) ?? .dial
            menuBarIconChoice = defaults.string(forKey: SharedDriverSettings.menuBarIconKey)
                .flatMap(MenuBarIconChoice.init(rawValue:)) ?? .dial
            showsProfileSwitchOverlay = defaults.bool(forKey: SharedDriverSettings.profileSwitchOverlayKey)
            virtualShuttleOverlayAppearance = VirtualShuttleOverlayAppearance(
                storedValue: defaults.string(forKey: SharedDriverSettings.virtualShuttleOverlayAppearanceKey)
            )
            mappingViewMode = DialMappingViewMode(savedValue: defaults.string(forKey: "mappingViewMode"),
                                                  legacyList: defaults.bool(forKey: "showsMappingList"))
            hidesMissingProfiles = defaults.bool(forKey: "hidesMissingProfiles")
            if let width = defaults.object(forKey: "profileSidebarWidth") as? Double, width.isFinite {
                sidebarWidth = width
            }
            if let data = defaults.data(forKey: SharedDriverSettings.shortcutKey),
               let shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) {
                settingsShortcut = shortcut
            }
        }
        if preview {
            status = D100HStatus(connection: .connected, deviceName: "UlanziDial", batteryLevel: 84, haptics: true,
                                 standbySeconds: 180, sleepSeconds: 3600, firmwareVersion: "1.4.4")
            status.hapticsMode = .on
            accessibility = true
            mappings.fallback[.clockwise] = .smoothScroll(.down, pixels: 48)
            let sample = DialMacro(name: String(localized: "Jump Through a Page"), groups: [
                [MacroStep(action: .shortcut(Shortcut(keyCode: UInt16(kVK_Home), modifiers: 0, keyName: "↖"))),
                 MacroStep(action: .scroll(.down, lines: 3), delayMilliseconds: 150)],
                [MacroStep(action: .shortcut(Shortcut(keyCode: UInt16(kVK_End), modifiers: 0, keyName: "↘")))]
            ])
            mappings.macros = [sample]
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari"),
               let safari = ApplicationTarget(url: url) {
                mappings.profiles = [
                    DialProfile(application: safari, name: "Safari", overrides: [
                        .topLeft: .shortcut(Shortcut(keyCode: 33, modifiers: UInt64(NSEvent.ModifierFlags.command.rawValue), keyName: "[")),
                        .topMiddle: .macro(sample.id),
                        .topRight: .switchProfile(.nextForApp)
                    ]),
                    DialProfile(application: safari, name: String(localized: "Safari Review"), overrides: [
                        .topMiddle: .media(.playPause),
                        .topRight: .switchProfile(.previousForApp)
                    ], identifier: "preview-safari-review")
                ]
                previewProfileSession.observe(ProfileApplication(pid: 0, bundleID: safari.id, name: safari.name))
            }
            activeProfile = previewProfileSession.active(in: mappings)
        } else if let saved = defaults.object(forKey: SharedDriverSettings.mappingsKey) {
            if let data = saved as? Data, let settings = try? JSONDecoder().decode(PresetEditStorage.self, from: data) {
                mappings = settings.mappings
                presetEditJournal = settings.journal
            } else {
                maySave = false
                driverError = String(localized: "Saved mappings could not be read. This session uses the defaults and preserves the saved data.")
            }
        }
    }

    #if DOCUMENTATION_SCREENSHOTS
    convenience init(documentationMappings: DialMappings, profileID: String? = nil,
                     viewMode: DialMappingViewMode = .diagram, shuttlePosition: Int? = nil) {
        self.init(preview: true)
        mappings = documentationMappings
        mappingViewMode = viewMode
        virtualShuttlePosition = shuttlePosition
        previewProfileSession = ProfileSession()
        if let application = mappings.profile(withID: profileID)?.application {
            previewProfileSession.observe(ProfileApplication(pid: 0, bundleID: application.id, name: application.name))
        }
        activeProfile = previewProfileSession.active(in: mappings)
    }
    #endif

    func start(inBackground: Bool = false, completion: (() -> Void)? = nil) {
        guard !preview else { return }
        migrateLegacyLoginItem()
        refreshLoginState()
        if !inBackground {
            statusMonitor.start(visible: NSApp.occlusionState.contains(.visible), pendingChanges: { [weak self] in
                self?.pendingMappings != nil || self?.pendingProfileSwitchOverlay != nil
            }) { [weak self] in
                self?.refreshDriver()
            }
        }
        launchDriver(completion: completion)
    }

    func setSettingsVisible(_ visible: Bool) {
        statusMonitor.setVisible(visible)
    }

    func stop() {
        statusMonitor.stop()
        endCombinationCapture()
        if let pendingMappings {
            _ = try? ipcQueue.sync { try ipc.send(.updateMappings(pendingMappings)) }
        }
        if let pendingProfileSwitchOverlay {
            _ = try? ipcQueue.sync { try ipc.send(.setProfileSwitchOverlay(pendingProfileSwitchOverlay)) }
        }
    }

    func reconnect() {
        guard !preview else { return }
        if driverReachable {
            perform(.reconnect)
        } else {
            launchDriver()
        }
    }

    var shouldOfferAccessibilitySetup: Bool {
        !preview && driverReachable && !accessibility && !hasOfferedAccessibilitySetup
    }

    var accessibilityDriverURL: URL {
        SharedDriverSettings.driverURL(in: Bundle.main.bundleURL).resolvingSymlinksInPath()
    }

    func presentAccessibilitySetup() {
        showsAccessibilitySetup = true
    }

    func recordAccessibilitySetupOffer() {
        hasOfferedAccessibilitySetup = true
    }

    func requestAccessibilityAccess(completion: @escaping (Error?) -> Void) {
        sendAccessibilityCommand(.requestAccessibility) { [weak self] error in
            if error != nil { self?.openAccessibilitySettings() }
            completion(error)
        }
    }

    func openAccessibilitySettings() {
        guard !preview else { return }
        openSystemSettings("Privacy_Accessibility")
    }

    func restartForAccessibility(completion: @escaping (Error?) -> Void) {
        sendAccessibilityCommand(.restartForAccessibility, completion: completion)
    }

    private func sendAccessibilityCommand(_ command: DriverCommand, completion: @escaping (Error?) -> Void) {
        guard !preview else { completion(nil); return }
        ipcQueue.async { [weak self, ipc] in
            let result = Result {
                if let error = try ipc.send(command).error { throw CommandFailure(message: error) }
            }
            DispatchQueue.main.async {
                self?.refreshDriver()
                switch result {
                case .success: completion(nil)
                case .failure(let error): completion(error)
                }
            }
        }
    }

    func openBluetoothSettings() {
        openSystemSettings("Bluetooth")
    }

    private func openSystemSettings(_ pane: String) {
        let suffix = pane == "Bluetooth" ? "com.apple.BluetoothSettings" : "com.apple.preference.security?\(pane)"
        if let url = URL(string: "x-apple.systempreferences:\(suffix)") { NSWorkspace.shared.open(url) }
    }

    func showLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func setLoginEnabled(_ enabled: Bool) {
        guard !preview, loginEnabled != enabled else { return }
        let previous = loginEnabled
        do {
            try applyLoginEnabled(enabled)
            history.record(String(localized: "Change Launch at Login"), from: previous, to: loginEnabled) { [weak self] in
                try self?.applyLoginEnabled($0)
            }
        } catch {
            driverError = error.localizedDescription
        }
    }

    private func applyLoginEnabled(_ enabled: Bool) throws {
        defer { refreshLoginState() }
        let login = SharedDriverSettings.loginItem
        let registered = login.status == .enabled || login.status == .requiresApproval
        guard registered != enabled else { return }
        if enabled {
            try login.register()
        } else {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: SharedDriverSettings.driverIdentifier)
            try login.unregister()
            if !running.isEmpty {
                restartingDriverAfterLoginChange = true
                restartAfterUnregistering(running)
            }
        }
    }

    private func restartAfterUnregistering(_ running: [NSRunningApplication], attempts: Int = 15) {
        if running.allSatisfy(\.isTerminated) {
            launchDriver { [weak self] in self?.finishDriverRestart() }
        } else if attempts > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.restartAfterUnregistering(running, attempts: attempts - 1)
            }
        } else {
            finishDriverRestart()
        }
    }

    private func finishDriverRestart() {
        restartingDriverAfterLoginChange = false
        let reply = replyToTermination
        replyToTermination = nil
        reply?()
    }

    func deferTerminationForDriverRestart(_ reply: @escaping () -> Void) -> Bool {
        guard restartingDriverAfterLoginChange else { return false }
        replyToTermination = reply
        return true
    }

    private func migrateLegacyLoginItem() {
        let legacy = SMAppService.mainApp
        guard legacy.status == .enabled || legacy.status == .requiresApproval else { return }
        let login = SharedDriverSettings.loginItem
        do {
            if login.status == .notRegistered { try login.register() }
            if login.status == .enabled || login.status == .requiresApproval { try legacy.unregister() }
        } catch {
            driverError = error.localizedDescription
        }
    }

    private func refreshLoginState() {
        let login = SharedDriverSettings.loginItem.status
        if loginEnabled != (login == .enabled || login == .requiresApproval) {
            loginEnabled = login == .enabled || login == .requiresApproval
        }
        if loginNeedsApproval != (login == .requiresApproval) { loginNeedsApproval = login == .requiresApproval }
    }

    func refreshAfterSettingsChange() {
        guard !preview else { return }
        refreshLoginState()
        refreshDriver()
    }

    func setSettingsWindowIsKey(_ isKey: Bool) {
        guard settingsWindowIsKey != isKey else { return }
        settingsWindowIsKey = isKey
        if !preview { refreshDriver() }
    }

    func setVirtualShuttlePreview(_ target: VirtualShuttlePreviewTarget?) {
        guard requestedShuttlePreview != target else { return }
        requestedShuttlePreview = target
        if !preview { refreshDriver() }
    }

    func showsVirtualShuttleActivity(for profileID: String?) -> Bool {
        if let virtualShuttlePreview {
            return virtualShuttlePreview == requestedShuttlePreview && virtualShuttlePreview.profileID == profileID
        }
        return activeProfileID == profileID
    }

    private func launchDriver(completion: (() -> Void)? = nil) {
        guard !launchInProgress else {
            completion?()
            return
        }
        launchInProgress = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(
            at: SharedDriverSettings.driverURL(in: Bundle.main.bundleURL), configuration: configuration
        ) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.launchInProgress = false
                if let error { self.driverError = error.localizedDescription }
                if self.statusMonitor.isRunning { self.refreshDriver() }
                completion?()
            }
        }
    }

    private func refreshDriver() {
        guard !refreshInProgress else {
            refreshQueued = true
            return
        }
        statusMonitor.requesting()
        refreshInProgress = true
        let revision = commandRevision
        let sentMappings = pendingMappings
        let sentOverlay = sentMappings == nil ? pendingProfileSwitchOverlay : nil
        let shuttlePreview = settingsWindowIsKey && NSApp.isActive ? requestedShuttlePreview : nil
        let command = sentMappings.map(DriverCommand.updateMappings)
            ?? sentOverlay.map(DriverCommand.setProfileSwitchOverlay) ?? .status(shuttlePreview: shuttlePreview)
        ipcQueue.async { [weak self, ipc] in
            let result = Result { try ipc.send(command) }
            DispatchQueue.main.async {
                guard let self else { return }
                defer {
                    self.refreshInProgress = false
                    if self.refreshQueued {
                        self.refreshQueued = false
                        self.refreshDriver()
                    }
                }
                self.statusMonitor.received(try? result.get())
                switch result {
                case .success(let response):
                    if let snapshot = response.snapshot {
                        if response.error == nil {
                            if self.pendingMappings == sentMappings { self.pendingMappings = nil }
                            if self.pendingProfileSwitchOverlay == sentOverlay { self.pendingProfileSwitchOverlay = nil }
                            if sentMappings != nil || sentOverlay != nil {
                                // Flush any subsequent edit and restore the current preview target.
                                self.refreshQueued = true
                            }
                        }
                        if self.commandRevision == revision { self.applySnapshot(snapshot) }
                    }
                    if let error = response.error { self.reportDriverError(error) }
                case .failure:
                    guard self.commandRevision == revision else { return }
                    if self.driverReachable {
                        self.driverReachable = false
                        self.status = D100HStatus(connection: .stopped)
                        self.accessibility = false
                        self.activeControls = []
                        self.lastInput = nil
                        self.activeDialTurn = nil
                        self.virtualShuttlePosition = nil
                        self.virtualShuttleTransitions = []
                        self.virtualShuttleMovement = nil
                        self.virtualShuttlePreview = nil
                        self.capturedCombination = nil
                        self.previewCombination = nil
                        self.activeProfile = ActiveDialProfile()
                        self.lastReportedDriverError = nil
                    }
                }
            }
        }
    }

    private func applySnapshot(_ snapshot: DriverSnapshot) {
        if status != snapshot.status { status = snapshot.status }
        if accessibility != snapshot.accessibility { accessibility = snapshot.accessibility }
        if !driverReachable { driverReachable = true }
        if activeControls != snapshot.activeControls { activeControls = snapshot.activeControls }
        if virtualShuttlePreview != snapshot.virtualShuttlePreview { virtualShuttlePreview = snapshot.virtualShuttlePreview }
        if virtualShuttlePosition != snapshot.virtualShuttlePosition { virtualShuttlePosition = snapshot.virtualShuttlePosition }
        let transitions = snapshot.virtualShuttleTransitions ?? []
        if virtualShuttleTransitions != transitions { virtualShuttleTransitions = transitions }
        if virtualShuttleMovement != snapshot.virtualShuttleMovement { virtualShuttleMovement = snapshot.virtualShuttleMovement }
        let capture = snapshot.recordedCombination.flatMap { $0.token == combinationCaptureToken ? $0.combination : nil }
        if capturedCombination != capture { capturedCombination = capture }
        if previewCombination != snapshot.previewCombination { previewCombination = snapshot.previewCombination }
        if lastInput != snapshot.lastInput { lastInput = snapshot.lastInput }
        let turn = snapshot.resolvedActiveDialTurn
        if activeDialTurn != turn { activeDialTurn = turn }
        if activeProfile != snapshot.activeProfile { activeProfile = snapshot.activeProfile }
        if let visibility = snapshot.menuBarVisibility, menuBarVisibility != visibility { menuBarVisibility = visibility }
        reportDriverError(snapshot.error)
    }

    private func reportDriverError(_ error: String?) {
        if let error, error != lastReportedDriverError { driverError = error }
        lastReportedDriverError = error
    }

    private struct CommandFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func send(_ command: DriverCommand) throws {
        commandRevision &+= 1
        if let pendingMappings {
            let update = try ipcQueue.sync { try ipc.send(.updateMappings(pendingMappings)) }
            if let error = update.error { throw CommandFailure(message: error) }
            self.pendingMappings = nil
        }
        let response = try ipcQueue.sync { try ipc.send(command) }
        statusMonitor.received(response)
        if let error = response.error { throw CommandFailure(message: error) }
        if let snapshot = response.snapshot { applySnapshot(snapshot) }
    }

    private func perform(_ command: DriverCommand) {
        do {
            try send(command)
        } catch {
            driverError = error.localizedDescription
        }
        refreshDriver()
    }

    func setHapticsMode(_ mode: D100HHapticsMode) {
        guard status.connection == .connected, status.haptics != nil else { return }
        if preview {
            status.hapticsMode = mode
            status.haptics = mode.isEnabled(virtualShuttleActive: virtualShuttlePosition != nil)
        } else if status.hapticsMode != nil {
            perform(.setHapticsMode(mode))
        } else if mode != .virtualShuttleOnly, status.pendingHaptics == nil {
            // Older drivers only accept a fixed setting, one request at a time.
            perform(.setHaptics(mode == .on))
        }
    }

    func setTimer(_ timer: D100HTimer, seconds: UInt32) {
        guard status.connection == .connected, let current = status.seconds(for: timer),
              current != seconds, timer.presets.contains(seconds) else { return }
        if case .pending = status.update(for: timer) { return }
        if preview {
            status.setTimer(timer, seconds: seconds)
        } else {
            perform(.setTimer(timer, seconds: seconds))
        }
    }

    @discardableResult
    func beginCombinationCapture() -> Bool {
        guard !preview, status.connection == .connected else { return false }
        capturedCombination = nil
        let token = UUID()
        combinationCaptureToken = token
        do {
            try send(.setCombinationCapture(token))
            return true
        } catch {
            combinationCaptureToken = nil
            driverError = error.localizedDescription
            return false
        }
    }

    func endCombinationCapture() {
        guard combinationCaptureToken != nil else { return }
        combinationCaptureToken = nil
        capturedCombination = nil
        try? send(.setCombinationCapture(nil))
    }

    func setSettingsShortcut(_ shortcut: Shortcut) {
        guard !preview, shortcut != settingsShortcut else { return }
        let previous = settingsShortcut
        do {
            try applySettingsShortcut(shortcut)
            history.record(String(localized: "Change Settings Shortcut"), from: previous, to: shortcut) { [weak self] in
                try self?.applySettingsShortcut($0)
            }
        } catch {
            driverError = error.localizedDescription
        }
    }

    private func applySettingsShortcut(_ shortcut: Shortcut) throws {
        let encoded = try JSONEncoder().encode(shortcut)
        try send(.setShortcut(shortcut))
        settingsShortcut = shortcut
        defaults.set(encoded, forKey: SharedDriverSettings.shortcutKey)
    }

    func setMenuBarVisibility(_ visibility: MenuBarVisibility) {
        guard !preview, visibility != menuBarVisibility else { return }
        let previous = menuBarVisibility
        do {
            try applyMenuBarVisibility(visibility)
            history.record(String(localized: "Change Menu Bar Visibility"), from: previous, to: visibility) { [weak self] in
                try self?.applyMenuBarVisibility($0)
            }
        } catch {
            driverError = error.localizedDescription
        }
    }

    private func applyMenuBarVisibility(_ visibility: MenuBarVisibility) throws {
        try send(.setMenuBarVisibility(visibility))
        menuBarVisibility = visibility
        defaults.set(visibility.rawValue, forKey: SharedDriverSettings.menuBarVisibilityKey)
    }

    func setAppIconChoice(_ choice: AppIconChoice) {
        changePreference(choice, at: \.appIconChoice, key: "appIconChoice", name: String(localized: "Change Dock Icon"),
                         storedValue: { $0.rawValue })
    }

    func setMenuBarIconChoice(_ choice: MenuBarIconChoice) {
        let previous = menuBarIconChoice
        guard previous != choice else { return }
        do {
            try applyMenuBarIconChoice(choice)
            history.record(String(localized: "Change Menu Bar Icon"), from: previous, to: choice) { [weak self] in
                try self?.applyMenuBarIconChoice($0)
            }
        } catch {
            driverError = error.localizedDescription
        }
    }

    private func applyMenuBarIconChoice(_ choice: MenuBarIconChoice) throws {
        if !preview {
            try send(.setMenuBarIcon(choice.rawValue))
            defaults.set(choice.rawValue, forKey: SharedDriverSettings.menuBarIconKey)
        }
        menuBarIconChoice = choice
    }

    func setMappingViewMode(_ mode: DialMappingViewMode) {
        changePreference(mode, at: \.mappingViewMode, key: "mappingViewMode", name: String(localized: "Change Mapping View"),
                         storedValue: \.rawValue)
    }

    func setShowsProfileSwitchOverlay(_ show: Bool) {
        let previous = showsProfileSwitchOverlay
        guard previous != show else { return }
        applyProfileSwitchOverlay(show)
        history.record(String(localized: "Change Profile Switch Overlay"), from: previous, to: show) { [weak self] in
            self?.applyProfileSwitchOverlay($0)
        }
    }

    private func applyProfileSwitchOverlay(_ show: Bool) {
        showsProfileSwitchOverlay = show
        guard !preview else { return }
        defaults.set(show, forKey: SharedDriverSettings.profileSwitchOverlayKey)
        pendingProfileSwitchOverlay = show
        refreshDriver()
    }

    func setVirtualShuttleOverlayAppearance(_ appearance: VirtualShuttleOverlayAppearance) {
        changePreference(appearance, at: \.virtualShuttleOverlayAppearance,
                         key: SharedDriverSettings.virtualShuttleOverlayAppearanceKey,
                         name: String(localized: "Change Virtual Shuttle Overlay Appearance"), storedValue: \.rawValue)
    }

    func setHidesMissingProfiles(_ hide: Bool) {
        changePreference(hide, at: \.hidesMissingProfiles, key: "hidesMissingProfiles", name: String(localized: "Change Profile Filter"))
    }

    func setSidebarWidth(_ width: CGFloat) {
        guard width.isFinite else { return }
        changePreference(Double(width), at: \.sidebarWidth, key: "profileSidebarWidth", name: String(localized: "Resize Sidebar"))
    }

    private func changePreference<Value: Equatable>(
        _ value: Value, at property: ReferenceWritableKeyPath<DialModel, Value>, key: String, name: String,
        storedValue: @escaping (Value) -> Any = { $0 }
    ) {
        let previous = self[keyPath: property]
        guard previous != value else { return }
        let apply: (Value) -> Void = { [weak self] value in
            guard let self else { return }
            self[keyPath: property] = value
            if !self.preview { self.defaults.set(storedValue(value), forKey: key) }
        }
        apply(value)
        history.record(name, from: previous, to: value, apply: apply)
    }

    private struct MappingTextEdit: Hashable {
        enum Field: Hashable { case text, website, description, gesture(ButtonGesture) }
        let profileID: String?
        let control: D100HControl
        let field: Field
    }

    func setAction(_ action: DialAction, control: D100HControl, profileID: String?) {
        let previous = mappings.action(for: control, profileID: profileID)
        guard action != previous else { return }
        var settings = mappings
        settings.setAction(action, for: control, profileID: profileID)
        if case .text = previous, case .text = action {
            let key = MappingTextEdit(profileID: profileID, control: control, field: .text)
            replaceMappings(settings, name: String(localized: "Edit Typed Text"), coalescingKey: key)
        } else if case .openWebsite = previous, case .openWebsite = action {
            let key = MappingTextEdit(profileID: profileID, control: control, field: .website)
            replaceMappings(settings, name: String(localized: "Edit Website URL"), coalescingKey: key)
        } else {
            replaceMappings(settings, name: String(localized: "Change Mapping"))
        }
    }

    func setOptions(_ options: MappingOptions, control: D100HControl, profileID: String?) {
        let previous = mappings.options(for: control, profileID: profileID)
        guard options != previous else { return }
        var settings = mappings
        settings.setOptions(options, for: control, profileID: profileID)
        var baseline = previous
        baseline.note = options.note
        if baseline == options {
            let key = MappingTextEdit(profileID: profileID, control: control, field: .description)
            replaceMappings(settings, name: String(localized: "Edit Description"), coalescingKey: key)
        } else {
            replaceMappings(settings, name: String(localized: "Change Mapping Options"))
        }
    }

    func setGestureAction(_ action: DialAction?, for gesture: ButtonGesture, control: D100HControl,
                          profileID: String?) {
        let previous = mappings.gestureAction(for: gesture, control: control, profileID: profileID)
        guard action == nil || action != previous else { return }
        var settings = mappings
        settings.setGestureAction(action, for: gesture, control: control, profileID: profileID)
        let key = MappingTextEdit(profileID: profileID, control: control, field: .gesture(gesture))
        switch (previous, action) {
        case (.text, .some(.text)):
            replaceMappings(settings, name: String(localized: "Edit Typed Text"), coalescingKey: key)
        case (.openWebsite, .some(.openWebsite)):
            replaceMappings(settings, name: String(localized: "Edit Website URL"), coalescingKey: key)
        case (_, nil):
            replaceMappings(settings, name: String(localized: "Reset Button Trigger"))
        default:
            replaceMappings(settings, name: String(localized: "Change Button Trigger"))
        }
    }

    func setVirtualShuttleDefaults(_ defaults: VirtualShuttleSettings) {
        var settings = mappings
        settings.virtualShuttle = defaults == VirtualShuttleSettings() ? nil : defaults
        replaceMappings(settings, name: String(localized: "Change Virtual Shuttle Defaults"))
    }

    private struct CombinationTextEdit: Hashable {
        let profileID: String?
        let combination: ButtonCombination
    }

    func setCombinationAction(_ action: DialAction?, for combination: ButtonCombination, profileID: String?) {
        var settings = mappings
        let previous = settings.effectiveCombinations(profileID: profileID)[combination]
        settings.setCombinationAction(action, for: combination, profileID: profileID)
        let coalescing = CombinationTextEdit(profileID: profileID, combination: combination)
        switch (previous, action) {
        case (.some(.text), .some(.text)):
            replaceMappings(settings, name: String(localized: "Edit Typed Text"), coalescingKey: coalescing)
        case (.some(.openWebsite), .some(.openWebsite)):
            replaceMappings(settings, name: String(localized: "Edit Website URL"), coalescingKey: coalescing)
        default:
            replaceMappings(settings, name: action == nil ? String(localized: "Reset Combination") : String(localized: "Change Combination"))
        }
    }

    func setVirtualShuttleTrigger(_ trigger: VirtualShuttleTrigger?, profileID: String?) {
        var settings = mappings
        if let profileID {
            guard let index = settings.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            var configuration = settings.profiles[index].virtualShuttle ?? VirtualShuttleProfile()
            configuration.trigger = trigger
            settings.profiles[index].virtualShuttle = configuration == VirtualShuttleProfile() ? nil : configuration
        } else {
            var configuration = settings.virtualShuttle ?? VirtualShuttleSettings()
            configuration.trigger = trigger ?? .off
            settings.virtualShuttle = configuration == VirtualShuttleSettings() ? nil : configuration
        }
        replaceMappings(settings, name: String(localized: "Change Virtual Shuttle Trigger"))
    }

    private struct VirtualShuttleTextEdit: Hashable {
        let profileID: String?
        let control: VirtualShuttleControl
    }

    func setVirtualShuttleBinding(_ binding: VirtualShuttleBinding?, for control: VirtualShuttleControl, profileID: String?) {
        guard control.isValid else { return }
        var settings = mappings
        if let profileID {
            guard let index = settings.profiles.firstIndex(where: { $0.id == profileID }) else { return }
            var configuration = settings.profiles[index].virtualShuttle ?? VirtualShuttleProfile()
            configuration.bindings[control] = binding
            settings.profiles[index].virtualShuttle = configuration == VirtualShuttleProfile() ? nil : configuration
        } else {
            var configuration = settings.virtualShuttle ?? VirtualShuttleSettings()
            configuration.bindings[control] = binding == VirtualShuttleBinding() ? nil : binding
            settings.virtualShuttle = configuration == VirtualShuttleSettings() ? nil : configuration
        }
        let previous = mappings.effectiveVirtualShuttle(profileID: profileID).bindings[control]
        let coalescing = VirtualShuttleTextEdit(profileID: profileID, control: control)
        switch (previous?.action, binding?.action) {
        case (.some(.text), .some(.text)):
            replaceMappings(settings, name: String(localized: "Edit Typed Text"), coalescingKey: coalescing)
        case (.some(.openWebsite), .some(.openWebsite)):
            replaceMappings(settings, name: String(localized: "Edit Website URL"), coalescingKey: coalescing)
        default:
            replaceMappings(settings, name: binding == nil ? String(localized: "Reset Virtual Shuttle Mapping") : String(localized: "Change Virtual Shuttle Mapping"))
        }
    }

    func reset(control: D100HControl, profileID: String?) {
        var settings = mappings
        settings.reset(control, profileID: profileID)
        replaceMappings(settings, name: String(localized: "Reset Mapping"))
    }

    @discardableResult
    func addProfile(_ application: ApplicationTarget?) -> String {
        let profile = DialProfile(application: application, name: unusedProfileName(application?.name ?? String(localized: "New Profile")),
                                  identifier: UUID().uuidString)
        var settings = mappings
        settings.profiles.append(profile)
        replaceMappings(settings, name: String(localized: "Add Profile"))
        return profile.id
    }

    func duplicateProfile(_ id: String?) -> String {
        let originalName = mappings.profile(withID: id)?.name ?? DialMappings.defaultProfileDisplayName
        let name = unusedProfileName(String(localized: "\(originalName) Copy", comment: "Default name of a duplicated profile."))
        let profile = mappings.detachedProfile(copying: id, name: name, id: UUID().uuidString)
        var settings = mappings
        settings.profiles.append(profile)
        replaceMappings(settings, name: String(localized: "Duplicate Profile"))
        return profile.id
    }

    func rebindProfile(_ id: String, to application: ApplicationTarget?) {
        guard let index = mappings.profiles.firstIndex(where: { $0.id == id }),
              mappings.profiles[index].application != application else { return }
        let previousDefault = mappings.automaticProfile(for: application?.id)
        var settings = mappings
        settings.profiles[index].identifier = id
        settings.profiles[index].application = application
        settings.pruneInvalidDefaultProfiles()
        if let previousDefault { _ = settings.preferProfile(previousDefault) }
        replaceMappings(settings, name: String(localized: "Rebind Profile"))
    }

    func preferProfile(_ id: String) {
        var settings = mappings
        guard settings.preferProfile(id) else { return }
        replaceMappings(settings, name: String(localized: "Change Default Profile"))
    }

    private func unusedProfileName(_ base: String, avoiding names: Set<String>? = nil) -> String {
        let used = names ?? Set(mappings.profiles.map { $0.name.lowercased() })
        guard used.contains(base.lowercased()) else { return base }
        var suffix = 2
        while used.contains("\(base.lowercased()) \(suffix)") { suffix += 1 }
        return "\(base) \(suffix)"
    }

    func renameProfile(_ id: String, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = mappings.profiles.firstIndex(where: { $0.id == id }) else { return }
        var settings = mappings
        settings.profiles[index].name = name
        replaceMappings(settings, name: String(localized: "Rename Profile"))
    }

    func removeProfiles(_ ids: Set<String>) -> Bool {
        var settings = mappings
        settings.profiles.removeAll { ids.contains($0.id) }
        let removed = mappings.profiles.count - settings.profiles.count
        guard removed > 0 else { return false }
        settings.pruneInvalidDefaultProfiles()
        return commitMappings(settings, name: removed == 1 ? String(localized: "Delete Profile") : String(localized: "Delete Profiles"))
    }

    func setMacros(_ macros: [DialMacro]) {
        var settings = mappings
        settings.macros = macros.isEmpty ? nil : macros
        replaceMappings(settings, name: String(localized: "Edit Macros"))
    }

    func importStudioProfile(_ profile: DialProfile, macros: [DialMacro]) -> String? {
        var profile = profile
        profile.name = unusedProfileName(profile.name)
        let incoming = DialMappings(fallback: [:], profiles: [profile], macros: macros.isEmpty ? nil : macros)
        let plan = DialSettingsArchive.allSettings(incoming).merge(into: mappings, includeFallback: false)
        return importMappings(plan.mappings, name: String(localized: "Import Ulanzi Studio Preset")) ? profile.name : nil
    }

    func importShuttleProfiles(_ source: DialMappings, includeFallback: Bool) -> Bool {
        var incoming = source
        var names = Set(mappings.profiles.map { $0.name.lowercased() })
        for index in incoming.profiles.indices {
            let name = unusedProfileName(incoming.profiles[index].name, avoiding: names)
            incoming.profiles[index].name = name
            names.insert(name.lowercased())
        }
        let plan = ShuttleSettingsImport.merge(incoming, into: mappings, includeFallback: includeFallback)
        return importMappings(plan.mappings, name: String(localized: "Import Shuttle Settings"))
    }

    @discardableResult
    func importMappings(_ settings: DialMappings, name: String) -> Bool {
        let wasWritable = maySave
        maySave = true
        if commitMappings(settings, name: name, forceWrite: !wasWritable) {
            if !wasWritable { driverError = nil }
            return true
        }
        maySave = wasWritable
        return false
    }

    func replaceMappings(_ settings: DialMappings, name: String, coalescingKey: AnyHashable? = nil) {
        _ = commitMappings(settings, name: name, coalescingKey: coalescingKey)
    }

    private func commitMappings(_ settings: DialMappings, name: String, coalescingKey: AnyHashable? = nil,
                                forceWrite: Bool = false) -> Bool {
        let previous = mappings
        guard previous != settings || forceWrite else { return true }
        do {
            try applyMappings(settings)
            history.record(name, from: previous, to: settings, coalescingKey: coalescingKey) { [weak self] in
                try self?.applyMappings($0)
            }
            return true
        } catch {
            driverError = error.localizedDescription
            return false
        }
    }

    private func applyMappings(_ settings: DialMappings, journal: PresetEditJournal? = nil) throws {
        let journal = journal ?? presetEditJournal
        if !preview && maySave {
            let data = try JSONEncoder().encode(PresetEditStorage(mappings: settings, journal: journal))
            defaults.set(data, forKey: SharedDriverSettings.mappingsKey)
        }
        presetEditJournal = journal
        if mappings != settings { mappings = settings }
        if preview {
            previewProfileSession.reconcile(in: mappings)
            activeProfile = previewProfileSession.active(in: mappings)
        } else {
            pendingMappings = settings
            refreshDriver()
        }
    }

    func preparePresetEdit(_ proposal: PresetEditProposal, verifiedShortcuts: Bool = false,
                           revising previous: PreparedPresetEdit? = nil,
                           physicalTransfers: [PhysicalBindingTransfer] = []) throws -> PresetEditReview {
        guard maySave else { throw PresetEditTransactionError.unableToSave }
        if preparedPresetEdits.count >= 32 {
            preparedPresetEdits = preparedPresetEdits.filter { $0.value.before == mappings }
        }
        guard preparedPresetEdits.count < 32 else { throw PresetEditTransactionError.unavailableProposal }
        let edit = try PreparedPresetEdit(proposal, current: mappings, verifiedShortcuts: verifiedShortcuts,
                                          revising: previous, physicalTransfers: physicalTransfers)
        preparedPresetEdits[edit.review.id] = edit
        return edit.review
    }

    func discardPresetEdit(_ id: UUID) {
        preparedPresetEdits.removeValue(forKey: id)
    }

    func preparedPresetEdit(_ id: UUID) throws -> PreparedPresetEdit {
        guard let edit = preparedPresetEdits[id] else { throw PresetEditTransactionError.unavailableProposal }
        guard edit.before == mappings else { throw PresetEditTransactionError.changedMappings }
        return edit
    }

    func applyPresetEdit(_ id: UUID, name: String? = nil) throws -> PresetEditReceipt {
        if let entry = presetEditJournal.entries.first(where: { $0.receipt.id == id }) {
            guard entry.applied else { throw PresetEditTransactionError.changedMappings }
            return entry.receipt
        }
        guard maySave else { throw PresetEditTransactionError.unableToSave }
        guard let edit = preparedPresetEdits[id] else { throw PresetEditTransactionError.unavailableProposal }
        guard mappings == edit.before else {
            discardPresetEdit(id)
            throw PresetEditTransactionError.changedMappings
        }
        let receipt = PresetEditReceipt(id: id, changedRows: edit.review.rows.count, driverRefreshPending: !preview)
        let entry = PresetEditJournal.Entry(receipt: receipt, before: edit.before, after: edit.after)
        var journal = presetEditJournal
        journal.append(entry)
        try applyMappings(edit.after, journal: journal)
        discardPresetEdit(id)
        history.record(name ?? Self.presetEditUndoName, from: false, to: true) { [weak self] applied in
            try self?.setPresetEdit(entry, applied: applied)
        }
        return receipt
    }

    private static var presetEditUndoName: String { String(localized: "Approved Preset Edits") }

    private var latestUndoablePresetEdit: PresetEditJournal.Entry? {
        guard let entry = presetEditJournal.entries.last(where: \.applied), entry.after == mappings else { return nil }
        return entry
    }

    var undoName: String? { history.undoName ?? (latestUndoablePresetEdit == nil ? nil : Self.presetEditUndoName) }

    func undo() throws {
        if history.undoName != nil {
            try history.undo()
        } else if let entry = latestUndoablePresetEdit {
            try setPresetEdit(entry, applied: false)
        }
    }

    private func setPresetEdit(_ entry: PresetEditJournal.Entry, applied: Bool) throws {
        guard maySave else { throw PresetEditTransactionError.unableToSave }
        guard mappings == (applied ? entry.before : entry.after) else { throw PresetEditTransactionError.changedMappings }
        var journal = presetEditJournal
        if let index = journal.entries.firstIndex(where: { $0.receipt.id == entry.receipt.id }) {
            journal.entries[index].applied = applied
        } else {
            var restored = entry
            restored.applied = applied
            journal.append(restored)
        }
        try applyMappings(applied ? entry.after : entry.before, journal: journal)
    }

    func activateProfile(_ selection: ProfileSwitchTarget) {
        if preview {
            guard previewProfileSession.select(selection, in: mappings) else { return }
            activeProfile = previewProfileSession.active(in: mappings)
        } else {
            perform(.activateProfile(selection))
        }
    }

    func flash(_ control: D100HControl) {
        guard preview else { return }
        if control.isRotation, activeDialTurn != control { activeDialTurn = control }
        previewPulses[control]?.cancel()
        activeControls.insert(control)
        previewPulses[control] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled, let self else { return }
            activeControls.remove(control)
            if activeDialTurn == control { activeDialTurn = nil }
            previewPulses.removeValue(forKey: control)
        }
    }
}

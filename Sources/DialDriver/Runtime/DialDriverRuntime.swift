import AppKit

@MainActor
final class DialDriverRuntime {
    private let bluetooth = D100HBluetooth()
    private let defaults: UserDefaults
    private lazy var device = D100HDriver(
        bluetooth: bluetooth, usb: D100HUSB(interface: D100HUSBHID()),
        hapticsMode: defaults.string(forKey: SharedDriverSettings.hapticsModeKey).flatMap(D100HHapticsMode.init(rawValue:))
    )
    private let updates = DriverStatusPublisher()
    private let output = ActionOutput()
    private let smoothScroller = SmoothScroller()
    private let buttonHold = ButtonHold()
    private let macroRunner = MacroRunner()
    private let profileSwitchOverlay = ProfileSwitchOverlay()
    private let virtualShuttleOverlay = VirtualShuttleOverlay()
    private let virtualShuttleScroller = SmoothScroller()
    private let virtualShuttleTransitionScroller = SmoothScroller()
    private let gestureClock = ContinuousClock()
    private var workspaceObservers: [NSObjectProtocol] = []
    private enum Pulse: Hashable {
        case control(D100HControl), combination, transition
    }
    private var pulses = ActivityPulses<Pulse>()
    private var lastDialTurn: D100HControl?
    private var gestureRecognizer = ButtonGestureRecognizer()
    private var gestureTimer: Task<Void, Never>?
    private var gestureDeadline: ContinuousClock.Instant?
    private var combinationRecognizer = ButtonCombinationRecognizer()
    private var combinationTimer: Task<Void, Never>?
    private var combinationDeadline: ContinuousClock.Instant?
    private var combinationCaptureToken: UUID?
    private var combinationCapture = ButtonCombinationCapture()
    private var previewInput = ButtonCombinationCapture()
    private var accessibilityTimer: Timer?
    private var virtualShuttle = VirtualShuttleSession() {
        didSet {
            let position = virtualShuttle.position
            if oldValue.position != position {
                // Center is still part of the session. Only entry and exit change the detents.
                if oldValue.position == nil || position == nil {
                    device.setVirtualShuttleActive(position != nil)
                }
                onVirtualShuttlePositionChange?(position)
                updates.changed()
            }
        }
    }
    private var virtualShuttleTimer: Task<Void, Never>?
    private var virtualShuttleDeadline: ContinuousClock.Instant?
    private var virtualShuttleZoneTask: Task<Void, Never>?
    private var virtualShuttleEventTasks: [VirtualShuttleControl: Task<Void, Never>] = [:]
    private var virtualShuttleScroll: VirtualShuttleScrollRun?
    private var virtualShuttleGeneration = 0
    private var virtualShuttlePreviewing = false
    private var requestedShuttlePreview: VirtualShuttlePreviewTarget? { resolved.requestedPreview }
    private var virtualShuttleTransitionDirection: Int?
    private var profileSession = ProfileSession()
    private var resolved: RuntimeMappings
    private var mappings: DialMappings { resolved.settings }
    private var showsProfileSwitchOverlay: Bool

    private(set) var status = D100HStatus(connection: .stopped) {
        didSet {
            updates.changed()
            if oldValue.connection != status.connection { onConnectionChange?() }
        }
    }
    private(set) var activeControls: Set<D100HControl> = []
    private(set) var lastInput: D100HControl?
    var activeDialTurn: D100HControl? {
        lastDialTurn.flatMap { activeControls.contains($0) ? $0 : nil }
    }
    private(set) var previewCombination: ButtonCombination?
    private(set) var dialSteps = 0
    private(set) var activeProfile = ActiveDialProfile()
    private(set) var accessibility = false
    private(set) var mappingError: String?
    private(set) var virtualShuttleTransitions: Set<VirtualShuttleControl> = []
    private(set) var virtualShuttleMovement: VirtualShuttleControl?
    var virtualShuttlePosition: Int? { virtualShuttle.position }
    var manualProfileID: String? { profileSession.manualProfileID }
    var onVirtualShuttlePositionChange: ((Int?) -> Void)?
    var onConnectionChange: (() -> Void)?

    var virtualShuttleSnapshot: (position: Int?, transitions: Set<VirtualShuttleControl>,
                                 movement: VirtualShuttleControl?, preview: VirtualShuttlePreviewTarget?) {
        let application = frontmostSettingsApplication
        let preview = requestedShuttlePreview.flatMap { target in
            application.flatMap { isValidShuttlePreview(target, for: $0) ? target : nil }
        }
        let showsActivity = if application == nil {
            !virtualShuttlePreviewing
        } else {
            virtualShuttlePreviewing && (requestedShuttlePreview == nil || preview != nil)
        }
        guard showsActivity else { return (nil, [], nil, preview) }
        return (virtualShuttlePosition, virtualShuttleTransitions, virtualShuttleMovement, preview)
    }

    var manualProfilesForMenu: [(id: String, name: String)] {
        mappings.profiles.filter { $0.application == nil && !$0.id.isEmpty }.map { ($0.id, $0.name) }
    }

    var profileMenuApplication: ProfileApplication? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication, !frontmost.isTerminated,
              let application = profileSession.application else { return nil }
        let target = SharedDriverSettings.owns(frontmost) ? NSRunningApplication(processIdentifier: application.pid) : frontmost
        guard let target, !target.isTerminated, target.processIdentifier == application.pid,
              target.bundleIdentifier == application.bundleID else { return nil }
        return application
    }

    func applicationProfilesForMenu(for application: ProfileApplication) -> [DialProfile] {
        mappings.applicationProfiles(for: application.bundleID)
    }

    var recordedCombination: RecordedButtonCombination? {
        guard let token = combinationCaptureToken, let combination = combinationCapture.combination else { return nil }
        return RecordedButtonCombination(token: token, combination: combination)
    }

    private struct VirtualShuttleScrollRun {
        let direction: ScrollDirection
        let modifiers: KeyboardModifiers
        var motion: VirtualShuttleScrollMotion
    }

    init(defaults: UserDefaults = SharedDriverSettings.defaults) {
        self.defaults = defaults
        showsProfileSwitchOverlay = defaults.bool(forKey: SharedDriverSettings.profileSwitchOverlayKey)
        var initial = DialMappings()
        if let saved = defaults.object(forKey: SharedDriverSettings.mappingsKey) {
            if let data = saved as? Data, let settings = try? JSONDecoder().decode(DialMappings.self, from: data) {
                initial = settings
            } else {
                mappingError = String(localized: "Saved mappings could not be read. The driver uses the defaults and preserves the saved data.")
            }
        }
        resolved = RuntimeMappings(initial)
    }

    func start() {
        guard workspaceObservers.isEmpty else { return }
        output.onHoldChange = { [weak self] in self?.monitorHeldOutput() }
        device.onEvent = { [weak self] event in self?.receive(event) }
        device.onStatus = { [weak self] status in
            guard let self else { return }
            if status.connection == .connected, self.status.connection != .connected { refreshAccessibility() }
            self.status = status
            if status.connection != .connected {
                setCombinationCapture(nil)
                cancelOutput(resetGroups: true)
                clearActivity()
                profileSession.resumeAutomatic()
                refreshActiveProfile()
            }
        }
        refreshActiveProfile()
        refreshAccessibility()

        let notifications = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            notifications.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    self?.cancelOutput()
                    self?.profileSwitchOverlay.hide()
                    if let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                        if application.bundleIdentifier == SharedDriverSettings.appIdentifier {
                            self?.bluetooth.resumeDiscovery()
                        }
                        self?.observeProfileApplication(application)
                    } else {
                        self?.refreshActiveProfile()
                    }
                    self?.refreshAccessibility()
                }
            },
            notifications.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                    self?.profileSession.forget(app.processIdentifier)
                    self?.refreshActiveProfile()
                }
            },
            notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.cancelOutput()
                    self?.bluetooth.setSleeping(true)
                }
            },
            notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.bluetooth.setSleeping(false) }
            },
            notifications.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancelOutput() }
            }
        ]
        device.start()
    }

    // Repeats and macros check permission at dispatch. A locked click or held key
    // may have no further events until release, so keep the safety check for those.
    private func monitorHeldOutput() {
        guard output.hasHeldOutput else {
            accessibilityTimer?.invalidate()
            accessibilityTimer = nil
            return
        }
        guard accessibilityTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated { self.refreshAccessibility() }
        }
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }

    func stop() {
        profileSwitchOverlay.hide()
        output.onHoldChange = nil
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        cancelOutput(resetGroups: true)
        device.stop()
        device.onEvent = nil
        device.onStatus = nil
        clearActivity()
    }

    func reconnect() {
        setCombinationCapture(nil)
        cancelOutput()
        device.retry()
    }

    func setHapticsMode(_ mode: D100HHapticsMode) -> Bool {
        guard device.setHapticsMode(mode) else { return false }
        defaults.set(mode.rawValue, forKey: SharedDriverSettings.hapticsModeKey)
        return true
    }

    func setTimer(_ timer: D100HTimer, seconds: UInt32) -> Bool {
        device.setTimer(timer, seconds: seconds)
    }

    func setCombinationCapture(_ token: UUID?) {
        guard token != combinationCaptureToken else { return }
        combinationCaptureToken = token
        combinationCapture = ButtonCombinationCapture()
        if token != nil, virtualShuttlePreviewing { cancelVirtualShuttle() }
    }

    func setVirtualShuttlePreview(_ target: VirtualShuttlePreviewTarget?) {
        guard target != requestedShuttlePreview else { return }
        if virtualShuttlePreviewing { cancelVirtualShuttle() }
        resolved.setPreview(target)
    }

    func setProfileSwitchOverlay(_ enabled: Bool) {
        showsProfileSwitchOverlay = enabled
        if !enabled { profileSwitchOverlay.hide() }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshAccessibility()
    }

    func refreshAccessibility() {
        let trusted = AXIsProcessTrusted()
        if !trusted, accessibility || output.hasHeldOutput { cancelOutput() }
        if accessibility != trusted { updates.changed() }
        accessibility = trusted
    }

    func replaceMappings(_ settings: DialMappings) {
        mappingError = nil
        guard mappings != settings else { return }
        cancelOutput(resetGroups: mappings.macros != settings.macros)
        resolved = RuntimeMappings(settings, activeID: activeProfile.id, preview: requestedShuttlePreview)
        profileSession.reconcile(in: mappings)
        refreshActiveProfile()
    }

    func refreshActiveProfile() {
        if let application = NSWorkspace.shared.frontmostApplication {
            observeProfileApplication(application)
        } else {
            publishActiveProfile()
        }
    }

    private func observeProfileApplication(_ application: NSRunningApplication) {
        if !SharedDriverSettings.owns(application), !application.isTerminated {
            profileSession.observe(ProfileApplication(pid: application.processIdentifier,
                                                      bundleID: application.bundleIdentifier,
                                                      name: application.localizedName ?? application.bundleIdentifier))
        }
        publishActiveProfile()
    }

    private func publishActiveProfile() {
        let profile = profileSession.active(in: mappings)
        let changed = profile.id != activeProfile.id
        if changed {
            if virtualShuttlePosition != nil || !virtualShuttleTransitions.isEmpty { cancelVirtualShuttle() }
            cancelCombinationInput()
        }
        if activeProfile != profile { updates.changed() }
        activeProfile = profile
        resolved.activate(profile.id)
    }

    func activateProfile(_ selection: ProfileSwitchTarget, showOverlay: Bool = false) {
        refreshActiveProfile()
        let previous = activeProfile.id
        guard profileSession.select(selection, in: mappings) else { return }
        cancelOutput()
        publishActiveProfile()
        if showOverlay { showProfileSwitch(from: previous) }
    }

    func activateManualProfile(_ id: String) {
        guard status.connection == .connected else { return }
        refreshActiveProfile()
        guard profileSession.selectManualProfile(id, in: mappings) else { return }
        cancelOutput()
        publishActiveProfile()
    }

    func activateApplicationProfile(_ id: String, for target: ProfileApplication) {
        guard status.connection == .connected else { return }
        refreshActiveProfile()
        let previous = activeProfile.id
        guard profileMenuApplication != nil,
              profileSession.selectApplicationProfile(id, for: target, in: mappings) else { return }
        cancelOutput(cancelMacro: false)
        publishActiveProfile()
        showProfileSwitch(from: previous)
    }

    private func outputTarget() -> NSRunningApplication? {
        guard !NSApp.isActive, let app = NSWorkspace.shared.frontmostApplication,
              !SharedDriverSettings.owns(app) else { return nil }
        return app
    }

    private var frontmostSettingsApplication: NSRunningApplication? {
        guard let application = NSWorkspace.shared.frontmostApplication, !application.isTerminated,
              application.bundleIdentifier == SharedDriverSettings.appIdentifier else { return nil }
        return application
    }

    private var settingsIsFrontmost: Bool { frontmostSettingsApplication != nil }

    private func isValidShuttlePreview(_ target: VirtualShuttlePreviewTarget, for application: NSRunningApplication) -> Bool {
        target.ownerPID == application.processIdentifier && resolved.previewShuttle != nil
    }

    private func canContinue(in pid: pid_t) -> Bool {
        status.connection == .connected && AXIsProcessTrusted() && outputTarget()?.processIdentifier == pid
    }

    private func cancelOutput(resetGroups: Bool = false, cancelMacro: Bool = true) {
        cancelVirtualShuttle()
        cancelCombinationInput()
        combinationCapture.clearPressedButtons()
        gestureTimer?.cancel()
        gestureTimer = nil
        gestureDeadline = nil
        gestureRecognizer = ButtonGestureRecognizer()
        smoothScroller.cancel()
        buttonHold.cancel()
        output.cancelHeldOutput()
        if cancelMacro { macroRunner.cancel(resetGroups: resetGroups) }
    }

    private func switchProfile(_ selection: ProfileSwitchTarget, in target: NSRunningApplication) {
        observeProfileApplication(target)
        let previous = activeProfile.id
        guard profileSession.select(selection, in: mappings) else { return }
        cancelOutput(cancelMacro: false)
        publishActiveProfile()
        showProfileSwitch(from: previous)
    }

    private func showProfileSwitch(from previous: String?) {
        guard showsProfileSwitchOverlay, activeProfile.id != previous,
              let application = activeProfile.application, let bundleID = application.bundleID,
              mappings.profile(withID: previous)?.application?.id.caseInsensitiveCompare(bundleID) == .orderedSame,
              mappings.profile(withID: activeProfile.id)?.application?.id.caseInsensitiveCompare(bundleID) == .orderedSame
        else { return }
        profileSwitchOverlay.show(profile: activeProfile.displayName, application: application.name ?? bundleID)
    }

    private func receive(_ event: D100HEvent) {
        updates.changed()
        if event.phase != .up {
            lastInput = event.control
            flash(event.control)
        }
        previewInput.receive(event)
        if let combination = previewInput.takeCombination() {
            flashCombination(combination)
        }
        if combinationCaptureToken != nil, settingsIsFrontmost {
            combinationCapture.receive(event)
            return
        }
        guard let target = outputTarget() else {
            if event.phase == .up { buttonHold.end(event.control) }
            if let application = frontmostSettingsApplication {
                receiveVirtualShuttlePreview(event, in: application)
            } else if virtualShuttlePosition != nil || !virtualShuttleTransitions.isEmpty {
                cancelVirtualShuttle()
            }
            return
        }
        if profileSession.application?.pid != target.processIdentifier {
            cancelOutput()
            observeProfileApplication(target)
        }

        let profile = activeProfile.id
        guard !receiveVirtualShuttle(event, target: target, profileID: profile), activeProfile.id == profile else { return }

        let now = gestureClock.now
        let combinationTriggers = resolved.active.combinationTriggers
        if combinationTriggers.isEmpty {
            receiveMappedInput(event, at: now, target: target, profileID: profile)
            scheduleGestureDeadline(target: target, profileID: profile)
            return
        }
        let legacyTurnButtons = event.phase == .step ? resolved.active.legacyTurnButtons[event.control] ?? [] : []
        let outputs = combinationRecognizer.receive(event, configured: combinationTriggers, legacyTurnButtons: legacyTurnButtons, at: now)
        processCombinationOutputs(outputs, target: target, profileID: profile)
        scheduleCombinationDeadline(target: target, profileID: profile)
    }

    private func receiveMappedInput(_ event: D100HEvent, at time: ContinuousClock.Instant,
                                    target: NSRunningApplication, profileID: String?) {
        let control = event.control
        if event.phase == .up { buttonHold.end(control) }

        let enabled = event.phase == .down ? resolved.active.enabledGestures[control] ?? [] : []
        let gestures = gestureRecognizer.receive(event, enabled: enabled, at: time, excluding: combinationRecognizer.bufferedButtons)
        dispatchGestures(gestures.triggers, target: target, profileID: profileID)
        guard !gestures.handled, event.phase != .up, activeProfile.id == profileID else { return }

        let action = resolved.active.actions[control] ?? .none
        if control.isRotation && action.kind != .smoothScroll { smoothScroller.cancel() }
        let mode = resolved.active.repeatModes[control] ?? .once
        let pid = target.processIdentifier
        let canContinue = { [weak self] in self?.canContinue(in: pid) == true }
        if control.supportsHold, case .modifierHold(let modifiers) = action {
            buttonHold.begin(control, mode: .hold, canContinue: canContinue, perform: { [weak self] in
                self?.output.setModifiers(modifiers, on: control)
            }, release: { [weak self] in self?.output.setModifiers([], on: control) })
        } else if control.supportsHold, mode == .hold, case .shortcut(let shortcut) = action {
            buttonHold.begin(control, mode: .hold, canContinue: canContinue, perform: { [weak self] in
                self?.output.beginShortcut(shortcut, on: control, pid: pid)
            }, release: { [weak self] in self?.output.endShortcut(on: control) })
        } else if control.supportsHold, case .interval = mode, action.supportsInterval {
            buttonHold.begin(control, mode: mode, canContinue: canContinue, perform: { [weak self] in
                self?.output.perform(action)
            })
        } else {
            dispatch(action, target: target)
        }
    }

    private func cancelCombinationInput() {
        combinationTimer?.cancel()
        combinationTimer = nil
        combinationDeadline = nil
        combinationRecognizer = ButtonCombinationRecognizer()
    }

    private func processCombinationOutputs(_ outputs: [ButtonCombinationRecognizer.Output],
                                           target: NSRunningApplication, profileID: String?) {
        for output in outputs {
            guard gestureTargetIsCurrent(target, profileID: profileID) else { return }
            switch output {
            case .input(let event, let time):
                receiveMappedInput(event, at: time, target: target, profileID: profileID)
            case .combination(let combination):
                guard let action = resolved.active.combinations[combination] else { continue }
                if combination.dial?.isRotation == true && action.kind != .smoothScroll { smoothScroller.cancel() }
                dispatch(action, target: target)
            }
        }
        scheduleGestureDeadline(target: target, profileID: profileID)
    }

    private func scheduleCombinationDeadline(target: NSRunningApplication, profileID: String?) {
        let deadline = combinationRecognizer.nextDeadline
        guard deadline != combinationDeadline else { return }
        combinationTimer?.cancel()
        combinationTimer = nil
        combinationDeadline = deadline
        guard let deadline else { return }
        combinationTimer = Task { @MainActor [weak self, gestureClock] in
            try? await gestureClock.sleep(until: deadline, tolerance: .milliseconds(5))
            guard !Task.isCancelled, let self else { return }
            combinationTimer = nil
            combinationDeadline = nil
            guard gestureTargetIsCurrent(target, profileID: profileID) else {
                cancelCombinationInput()
                return
            }
            let outputs = combinationRecognizer.advance(to: gestureClock.now)
            processCombinationOutputs(outputs, target: target, profileID: profileID)
            scheduleCombinationDeadline(target: target, profileID: profileID)
        }
    }

    private func scheduleGestureDeadline(target: NSRunningApplication, profileID: String?) {
        let deadline = gestureRecognizer.nextDeadline(excluding: combinationRecognizer.bufferedButtons)
        guard deadline != gestureDeadline else { return }
        gestureTimer?.cancel()
        gestureTimer = nil
        gestureDeadline = deadline
        guard let deadline else { return }

        gestureTimer = Task { @MainActor [weak self, gestureClock] in
            try? await gestureClock.sleep(until: deadline, tolerance: .milliseconds(5))
            guard !Task.isCancelled, let self else { return }
            gestureTimer = nil
            gestureDeadline = nil
            guard gestureTargetIsCurrent(target, profileID: profileID) else {
                gestureRecognizer = ButtonGestureRecognizer()
                return
            }
            let triggers = gestureRecognizer.advance(to: gestureClock.now, excluding: combinationRecognizer.bufferedButtons)
            scheduleGestureDeadline(target: target, profileID: profileID)
            dispatchGestures(triggers, target: target, profileID: profileID)
        }
    }

    private func gestureTargetIsCurrent(_ target: NSRunningApplication, profileID: String?) -> Bool {
        status.connection == .connected && activeProfile.id == profileID
            && outputTarget()?.processIdentifier == target.processIdentifier
    }

    private func dispatchGestures(_ triggers: [ButtonGestureRecognizer.Trigger], target: NSRunningApplication,
                                  profileID: String?) {
        for trigger in triggers {
            guard gestureTargetIsCurrent(target, profileID: profileID) else { return }
            if let gesture = trigger.gesture {
                let action = resolved.active.gestures[trigger.control]?[gesture] ?? .none
                if gesture.dialControl != nil, action.kind != .smoothScroll { smoothScroller.cancel() }
                dispatch(action, target: target)
            } else {
                dispatch(resolved.active.actions[trigger.control] ?? .none, target: target)
            }
        }
    }

    private func dispatch(_ action: DialAction, target: NSRunningApplication, inMacro: Bool = false,
                          scrollWith scroller: SmoothScroller? = nil) {
        let pid = target.processIdentifier
        switch action {
        case .smoothScroll(let direction, let pixels, let modifiers):
            (scroller ?? smoothScroller).trigger(direction: direction, pixels: pixels, modifiers: modifiers ?? [], canContinue: { [weak self] in
                self?.canContinue(in: pid) == true
            }, post: { [weak self] direction, pixels, modifiers in
                self?.output.sendSmoothScroll(direction, pixels: pixels, modifiers: modifiers)
            })
        case .switchProfile(let selection):
            switchProfile(selection, in: target)
        case .macro(let id):
            guard !inMacro, canContinue(in: pid),
                  let id, let macro = mappings.macros?.first(where: { $0.id == id }) else { return }
            macroRunner.run(macro, canContinue: { [weak self] in self?.canContinue(in: pid) == true }) { [weak self] step in
                self?.dispatch(step, target: target, inMacro: true)
            }
        default:
            output.perform(action, targetPID: inMacro ? pid : nil)
        }
    }

    private func flash(_ control: D100HControl) {
        if control.isRotation { lastDialTurn = control }
        switch control {
        case .clockwise, .heldClockwise: dialSteps &+= 1
        case .counterclockwise, .heldCounterclockwise: dialSteps &-= 1
        default: break
        }
        pulses.flash(.control(control))
        activeControls.insert(control)
    }

    private func clearActivity() {
        pulses = ActivityPulses()
        activeControls.removeAll()
        lastInput = nil
        lastDialTurn = nil
        previewInput = ButtonCombinationCapture()
        previewCombination = nil
    }

    private func flashCombination(_ combination: ButtonCombination) {
        pulses.flash(.combination)
        previewCombination = combination
    }

    func prepareSnapshot() -> TimeInterval {
        let now = ProcessInfo.processInfo.systemUptime
        updates.acknowledge(now: now, checkAccess: refreshAccessibility)
        expireHighlights(at: now)
        return pulses.nextCheck(at: now)
    }

    private func expireHighlights(at now: TimeInterval) {
        for pulse in pulses.expire(at: now) {
            switch pulse {
            case .control(let control): activeControls.remove(control)
            case .combination: previewCombination = nil
            case .transition: clearVirtualShuttleTransitions()
            }
        }
    }
}

private extension DialDriverRuntime {
    func receiveVirtualShuttlePreview(_ event: D100HEvent, in application: NSRunningApplication) {
        let profileID: String?
        if let target = requestedShuttlePreview {
            guard isValidShuttlePreview(target, for: application) else {
                if virtualShuttlePreviewing { cancelVirtualShuttle() }
                return
            }
            profileID = target.profileID
        } else {
            profileID = activeProfile.id
        }
        _ = receiveVirtualShuttle(event, target: nil, profileID: profileID)
    }

    func virtualShuttleContextIsCurrent(_ target: NSRunningApplication?, profileID: String?) -> Bool {
        if let target { return gestureTargetIsCurrent(target, profileID: profileID) }
        guard status.connection == .connected, combinationCaptureToken == nil,
              let application = frontmostSettingsApplication else { return false }
        if let preview = requestedShuttlePreview {
            return preview.profileID == profileID && isValidShuttlePreview(preview, for: application)
        }
        return activeProfile.id == profileID
    }

    func receiveVirtualShuttle(_ event: D100HEvent, target: NSRunningApplication?, profileID: String?) -> Bool {
        let settings = target == nil ? resolved.previewShuttle ?? resolved.active.shuttle : resolved.active.shuttle
        guard settings.trigger != .off else {
            if virtualShuttlePreviewing { cancelVirtualShuttle() }
            return false
        }
        guard virtualShuttleContextIsCurrent(target, profileID: profileID) else { return true }
        let previewing = target == nil
        if previewing != virtualShuttlePreviewing {
            cancelVirtualShuttle()
            virtualShuttlePreviewing = previewing
        }
        let now = gestureClock.now
        expireVirtualShuttle(at: now, settings: settings, target: target, profileID: profileID)
        guard virtualShuttleContextIsCurrent(target, profileID: profileID) else { return true }

        let previousPosition = virtualShuttle.position
        let result = virtualShuttle.receive(event, trigger: settings.trigger,
                                            idleMilliseconds: settings.idleMilliseconds, at: now)
        if target != nil, previousPosition != virtualShuttle.position {
            if previousPosition == nil { smoothScroller.cancel() }
            updateVirtualShuttleOverlay(settings)
        }
        if let movement = result.movement {
            performVirtualShuttleMovement(movement, settings: settings, target: target, profileID: profileID)
        }
        scheduleVirtualShuttleDeadline(settings: settings, target: target, profileID: profileID)
        return result.consumed || !virtualShuttleContextIsCurrent(target, profileID: profileID)
    }

    func scheduleVirtualShuttleDeadline(settings: VirtualShuttleSettings, target: NSRunningApplication?, profileID: String?) {
        let deadline = virtualShuttle.deadline
        guard deadline != virtualShuttleDeadline else { return }
        virtualShuttleTimer?.cancel()
        virtualShuttleTimer = nil
        virtualShuttleDeadline = deadline
        guard let deadline else { return }
        virtualShuttleTimer = Task { @MainActor [weak self, gestureClock] in
            try? await gestureClock.sleep(until: deadline, tolerance: .milliseconds(2))
            guard !Task.isCancelled, let self else { return }
            virtualShuttleTimer = nil
            virtualShuttleDeadline = nil
            guard virtualShuttleContextIsCurrent(target, profileID: profileID) else {
                cancelVirtualShuttle()
                return
            }
            expireVirtualShuttle(at: gestureClock.now, settings: settings, target: target, profileID: profileID)
            scheduleVirtualShuttleDeadline(settings: settings, target: target, profileID: profileID)
        }
    }

    func expireVirtualShuttle(at time: ContinuousClock.Instant, settings: VirtualShuttleSettings,
                              target: NSRunningApplication?, profileID: String?) {
        let previousPosition = virtualShuttle.position
        let movement = virtualShuttle.expire(at: time)
        if target != nil, previousPosition != virtualShuttle.position { updateVirtualShuttleOverlay(settings) }
        if let movement {
            performVirtualShuttleMovement(movement, settings: settings, target: target, profileID: profileID)
        }
    }

    func updateVirtualShuttleOverlay(_ settings: VirtualShuttleSettings) {
        if settings.showsOverlay, let position = virtualShuttle.position {
            virtualShuttleOverlay.show(position: position)
        } else {
            virtualShuttleOverlay.hide()
        }
    }

    func cancelVirtualShuttle() {
        virtualShuttleGeneration &+= 1
        virtualShuttle.cancel()
        virtualShuttlePreviewing = false
        clearVirtualShuttleTransitions()
        virtualShuttleTimer?.cancel()
        virtualShuttleTimer = nil
        virtualShuttleDeadline = nil
        stopVirtualShuttleZone()
        for task in virtualShuttleEventTasks.values { task.cancel() }
        virtualShuttleEventTasks.removeAll()
        virtualShuttleTransitionScroller.cancel()
        virtualShuttleOverlay.hide()
    }

    func clearVirtualShuttleTransitions() {
        pulses.cancel(.transition)
        virtualShuttleTransitionDirection = nil
        virtualShuttleMovement = nil
        virtualShuttleTransitions.removeAll()
    }

    func recordVirtualShuttleTransitions(_ movement: VirtualShuttleSession.Movement,
                                         assigned: [VirtualShuttleControl]) {
        let now = ProcessInfo.processInfo.systemUptime
        expireHighlights(at: now)
        if virtualShuttleTransitionDirection != movement.direction { virtualShuttleTransitions.removeAll() }
        virtualShuttleTransitionDirection = movement.direction
        virtualShuttleMovement = movement.directTransition
        virtualShuttleTransitions.insert(movement.directTransition)
        virtualShuttleTransitions.formUnion(movement.crossedTransitions)
        virtualShuttleTransitions.formUnion(assigned)
        pulses.flash(.transition, now: now)
        updates.changed()
    }

    func stopVirtualShuttleZone() {
        virtualShuttleZoneTask?.cancel()
        virtualShuttleZoneTask = nil
        virtualShuttleScroll = nil
        virtualShuttleScroller.cancel()
        output.endVirtualShuttleShortcut()
        output.setVirtualShuttleModifiers([])
    }

    func performVirtualShuttleMovement(_ movement: VirtualShuttleSession.Movement, settings: VirtualShuttleSettings,
                                       target: NSRunningApplication?, profileID: String?) {
        let transitions = movement.transitions { control in
            settings.bindings[control].map { mappings.isActionAssigned($0.action) } == true
        }
        recordVirtualShuttleTransitions(movement, assigned: transitions)
        guard let target else { return }
        let previousScroll = virtualShuttleScroll
        stopVirtualShuttleZone()
        let generation = virtualShuttleGeneration
        for control in transitions {
            guard generation == virtualShuttleGeneration, gestureTargetIsCurrent(target, profileID: profileID) else { return }
            if let binding = settings.bindings[control] {
                performVirtualShuttleEvent(binding, control: control, target: target, profileID: profileID)
            }
        }
        guard generation == virtualShuttleGeneration, gestureTargetIsCurrent(target, profileID: profileID),
              let zone = settings.bindings[.zone(movement.to)], mappings.isActionAssigned(zone.action) else { return }
        if movement.to == 0 {
            performVirtualShuttleEvent(zone, control: .zone(0), target: target, profileID: profileID)
        } else {
            performVirtualShuttleZone(zone, position: movement.to, previousScroll: previousScroll,
                                      target: target, profileID: profileID)
        }
    }

    private func performVirtualShuttleEvent(_ binding: VirtualShuttleBinding, control: VirtualShuttleControl,
                                            target: NSRunningApplication, profileID: String?) {
        virtualShuttleEventTasks.removeValue(forKey: control)?.cancel()
        guard let timing = binding.finiteRepetition(for: control) else {
            dispatch(binding.action, target: target, scrollWith: virtualShuttleTransitionScroller)
            return
        }

        let generation = virtualShuttleGeneration
        let start = timing.startDelay == 0 ? 1 : 0
        if start == 1 {
            dispatch(binding.action, target: target, scrollWith: virtualShuttleTransitionScroller)
        }
        guard generation == virtualShuttleGeneration, gestureTargetIsCurrent(target, profileID: profileID) else { return }
        virtualShuttleEventTasks[control] = Task { @MainActor [weak self] in
            defer {
                if !Task.isCancelled { self?.virtualShuttleEventTasks.removeValue(forKey: control) }
            }
            for repetition in start..<timing.repetitions {
                let delay = repetition == 0 ? timing.startDelay : timing.interval
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                else { await Task.yield() }
                guard !Task.isCancelled, let self, generation == virtualShuttleGeneration,
                      gestureTargetIsCurrent(target, profileID: profileID) else { return }
                dispatch(binding.action, target: target, scrollWith: virtualShuttleTransitionScroller)
            }
        }
    }

    private func performVirtualShuttleZone(_ binding: VirtualShuttleBinding, position: Int,
                                           previousScroll: VirtualShuttleScrollRun?, target: NSRunningApplication,
                                           profileID: String?) {
        if case .modifierHold(let modifiers) = binding.action {
            if AXIsProcessTrusted() { output.setVirtualShuttleModifiers(modifiers) }
            return
        }
        if let shortcut = binding.heldShortcut(for: .zone(position)) {
            output.beginVirtualShuttleShortcut(shortcut, pid: target.processIdentifier)
            return
        }
        let interval = binding.repeatInterval(for: .zone(position))
        if case .smoothScroll(let direction, let pixels, let modifiers) = binding.action,
           interval != nil, binding.repeatIntervalMilliseconds == nil {
            let modifiers = modifiers?.actionValue ?? []
            let speed = VirtualShuttleScrollMotion.targetSpeed(for: position, pixels: pixels)
            var motion = VirtualShuttleScrollMotion(targetSpeed: speed, now: ProcessInfo.processInfo.systemUptime)
            if var previousScroll, previousScroll.direction == direction, previousScroll.modifiers == modifiers {
                previousScroll.motion.targetSpeed = speed
                motion = previousScroll.motion
            }
            virtualShuttleScroll = VirtualShuttleScrollRun(direction: direction, modifiers: modifiers, motion: motion)
            scheduleVirtualShuttleZone(position: position, target: target, profileID: profileID,
                                       delay: .seconds(VirtualShuttleScrollMotion.tickInterval)) { runtime in
                guard var scroll = runtime.virtualShuttleScroll else { return }
                let pixels = scroll.motion.advance(to: ProcessInfo.processInfo.systemUptime)
                runtime.virtualShuttleScroll = scroll
                runtime.output.sendSmoothScroll(scroll.direction, pixels: pixels, modifiers: scroll.modifiers)
            }
            return
        }

        let generation = virtualShuttleGeneration
        dispatch(binding.action, target: target, scrollWith: virtualShuttleScroller)
        guard let interval, generation == virtualShuttleGeneration,
              virtualShuttle.position == position, gestureTargetIsCurrent(target, profileID: profileID) else { return }
        scheduleVirtualShuttleZone(position: position, target: target, profileID: profileID,
                                   delay: .milliseconds(interval)) { runtime in
            runtime.dispatch(binding.action, target: target, scrollWith: runtime.virtualShuttleScroller)
        }
    }

    func scheduleVirtualShuttleZone(position: Int, target: NSRunningApplication, profileID: String?, delay: Duration,
                                    tick: @escaping (DialDriverRuntime) -> Void) {
        virtualShuttleZoneTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: delay, tolerance: .milliseconds(1))
                guard !Task.isCancelled, let self else { return }
                guard self.virtualShuttle.position == position, self.gestureTargetIsCurrent(target, profileID: profileID) else {
                    self.cancelVirtualShuttle()
                    return
                }
                guard AXIsProcessTrusted() else {
                    self.stopVirtualShuttleZone()
                    return
                }
                tick(self)
            }
        }
    }
}

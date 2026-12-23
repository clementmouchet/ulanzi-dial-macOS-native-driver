import Foundation

/// A link announces a connection only after the dial acknowledges its heartbeat or sends input.
@MainActor
protocol D100HLink: AnyObject {
    var onConnection: ((D100HConnection, String?) -> Void)? { get set }
    var onMessage: ((D100HProtocol.Message) -> Void)? { get set }
    var onWritable: (() -> Void)? { get set }

    func start()
    func stop()
    func send(_ command: D100HProtocol.Command) -> Bool
}

/// One active device session, shared by both transports. A USB probe can run alongside Bluetooth.
@MainActor
final class D100HDriver {
    private let bluetooth: any D100HLink
    private let usb: any D100HLink
    private let now: () -> ContinuousClock.Instant
    private var running = false
    private var bluetoothStarted = false
    private var heartbeatActivity: NSObjectProtocol?
    private var infoRequests: [D100HProtocol.Command] = []
    private var deviceTimers: [D100HTimer: D100HTimerSync] = [:]
    private var hapticsMode: D100HHapticsMode?
    private var virtualShuttleActive = false
    private var expectsHapticsRead = false
    private var retryHapticsReadAt: ContinuousClock.Instant?
    private var hapticsWrite: HapticsWrite?
    private var hapticsWriteTimedOut = false

    private struct HapticsWrite {
        let enabled: Bool
        let deadline: ContinuousClock.Instant
        var sent = false
    }

    private(set) var status = D100HStatus(connection: .stopped) {
        didSet {
            if oldValue != status { onStatus?(status) }
        }
    }

    var onStatus: ((D100HStatus) -> Void)?
    var onEvent: ((D100HEvent) -> Void)?

    init(bluetooth: any D100HLink, usb: any D100HLink, hapticsMode: D100HHapticsMode? = nil,
         now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.bluetooth = bluetooth
        self.usb = usb
        self.hapticsMode = hapticsMode
        self.now = now
        observe(bluetooth, transport: .bluetooth)
        observe(usb, transport: .usb)
    }

    private func observe(_ link: any D100HLink, transport: D100HTransport) {
        link.onConnection = { [weak self] state, name in
            self?.connectionChanged(transport, state: state, name: name)
        }
        link.onMessage = { [weak self] message in
            guard let self, running, status.transport == transport else { return }
            receive(message)
        }
        link.onWritable = { [weak self] in
            guard let self, running, status.transport == transport, status.connection == .connected else { return }
            flushPendingWrites()
        }
    }

    func start() {
        guard !running else { return }
        running = true
        // An already attached wired dial can work without asking for Bluetooth access.
        usb.start()
        if status.transport != .usb { startBluetooth() }
    }

    private func startBluetooth() {
        guard !bluetoothStarted else { return }
        bluetoothStarted = true
        status = D100HStatus(connection: .waitingForBluetooth)
        bluetooth.start()
    }

    func stop() {
        if hapticsMode == .virtualShuttleOnly {
            setVirtualShuttleActive(false)
            // After shutdown there won't be an acknowledgement to release a queued exit.
            if let write = hapticsWrite, write.sent, write.enabled {
                _ = send(.setHaptics(false))
            }
        }
        running = false
        usb.stop()
        if bluetoothStarted { bluetooth.stop() }
        bluetoothStarted = false
        clearSession()
        status = D100HStatus(connection: .stopped)
    }

    func retry() {
        stop()
        start()
    }

    private func clearSession() {
        if let heartbeatActivity { ProcessInfo.processInfo.endActivity(heartbeatActivity) }
        heartbeatActivity = nil
        infoRequests.removeAll()
        deviceTimers.removeAll()
        virtualShuttleActive = false
        expectsHapticsRead = false
        retryHapticsReadAt = nil
        hapticsWrite = nil
        hapticsWriteTimedOut = false
    }

    private func connectionChanged(_ transport: D100HTransport, state: D100HConnection, name: String?) {
        guard running else { return }
        switch transport {
        case .bluetooth:
            guard bluetoothStarted else { return }
        case .usb:
            if state == .connecting {
                // Keep a working Bluetooth connection while checking the USB vendor interface.
                guard !bluetoothStarted else { return }
            } else if state == .connected {
                if bluetoothStarted {
                    bluetoothStarted = false
                    bluetooth.stop()
                }
            } else {
                guard status.transport == .usb else { return }
                clearSession()
                startBluetooth()
                return
            }
        }

        guard state == .connected else {
            guard state != status.connection || name != status.deviceName else { return }
            clearSession()
            status = D100HStatus(connection: state, deviceName: name, transport: state == .connecting ? transport : nil)
            return
        }
        if status.transport != transport || status.connection != .connecting {
            clearSession()
            // Release held inputs and stop any active output before handing over to the new link.
            status = D100HStatus(connection: .connecting, deviceName: name, transport: transport)
        }

        let options = ProcessInfo.ActivityOptions.userInitiatedAllowingIdleSystemSleep
            .subtracting([.suddenTerminationDisabled, .automaticTerminationDisabled])
        heartbeatActivity = ProcessInfo.processInfo.beginActivity(options: options, reason: "Maintain the connected Ulanzi D100H session")
        infoRequests = [.readFirmwareVersion, .readHaptics]
        if transport == .usb { infoRequests.append(.readBattery) }
        for timer in D100HTimer.allCases {
            deviceTimers[timer] = D100HTimerSync(timer, now: now())
        }
        status.connection = .connected
        flushPendingWrites()
    }

    private func send(_ command: D100HProtocol.Command) -> Bool {
        guard status.connection == .connected, let transport = status.transport else { return false }
        return (transport == .usb ? usb : bluetooth).send(command)
    }

    func setHapticsMode(_ mode: D100HHapticsMode) -> Bool {
        guard status.connection == .connected, let enabled = status.haptics else { return false }
        hapticsMode = mode
        updateHaptics(confirmed: enabled)
        return true
    }

    func setVirtualShuttleActive(_ active: Bool) {
        guard status.connection == .connected, active != virtualShuttleActive else { return }
        virtualShuttleActive = active
        if hapticsMode == .virtualShuttleOnly, let enabled = status.haptics {
            updateHaptics(confirmed: enabled)
        }
    }

    private func updateHaptics(confirmed enabled: Bool) {
        // Respect the dial's own setting until the user explicitly chooses a mode.
        let mode = hapticsMode ?? (enabled ? .on : .off)
        let target = mode.isEnabled(virtualShuttleActive: virtualShuttleActive)
        // An unsent request can be replaced or cancelled. Once sent, keep the latest
        // target pending and reconcile it as soon as the dial replies.
        if hapticsWrite?.sent != true {
            if target == enabled, !hapticsWriteTimedOut {
                hapticsWrite = nil
            } else if hapticsWrite?.enabled != target {
                hapticsWrite = HapticsWrite(enabled: target, deadline: now() + .seconds(3))
            }
        }
        var updated = status
        updated.hapticsMode = mode
        updated.haptics = enabled
        updated.pendingHaptics = hapticsWrite == nil ? nil : target
        updated.hapticsUpdateFailed = nil
        status = updated
        if hapticsWrite != nil { flushPendingWrites() }
    }

    func setTimer(_ timer: D100HTimer, seconds: UInt32) -> Bool {
        guard status.connection == .connected,
              deviceTimers[timer]?.set(seconds, now: now()) == true else { return false }
        flushTimers()
        return true
    }

    private func flushPendingWrites() {
        if let write = hapticsWrite, now() >= write.deadline {
            if write.sent { hapticsWriteTimedOut = true }
            if let target = status.pendingHaptics, target != write.enabled {
                // The old command may have taken effect even if its acknowledgement was lost.
                hapticsWrite = HapticsWrite(enabled: target, deadline: now() + .seconds(3))
            } else {
                hapticsWrite = nil
                if hapticsWriteTimedOut { infoRequests.append(.readHaptics) }
                var updated = status
                updated.pendingHaptics = nil
                updated.hapticsUpdateFailed = true
                status = updated
            }
        }
        if let write = hapticsWrite, !write.sent, send(.setHaptics(write.enabled)) {
            hapticsWrite?.sent = true
            // A read issued before this write can describe the previous setting.
            expectsHapticsRead = false
            retryHapticsReadAt = nil
            infoRequests.removeAll { request in
                if case .readHaptics = request { return true }
                return false
            }
        }
        // A missing initial reading would otherwise disable automatic switching until reconnect.
        if let retryHapticsReadAt, now() >= retryHapticsReadAt, send(.readHaptics) {
            self.retryHapticsReadAt = nil
        }
        while let request = infoRequests.first, send(request) {
            infoRequests.removeFirst()
            if case .readHaptics = request {
                expectsHapticsRead = true
                retryHapticsReadAt = now() + .seconds(3)
            }
        }
        if deviceTimers.values.contains(where: \.needsService) { flushTimers() }
    }

    private func flushTimers() {
        var updated = status
        for timer in D100HTimer.allCases {
            guard var sync = deviceTimers[timer] else { continue }
            sync.flush(now: now()) { send($0) }
            deviceTimers[timer] = sync
            updated.setTimer(timer, seconds: sync.seconds, update: sync.update)
        }
        if updated != status { status = updated }
    }

    private func receive(_ message: D100HProtocol.Message) {
        switch message {
        case .heartbeat: break
        case .event(let event):
            if status.connection == .connected { onEvent?(event) }
        case .battery(let level, let charging):
            var updated = status
            updated.batteryLevel = level
            if let charging { updated.charging = charging }
            status = updated
        case .firmwareVersion(let version): status.firmwareVersion = version
        case .haptics(let enabled):
            guard expectsHapticsRead else { return }
            expectsHapticsRead = false
            retryHapticsReadAt = nil
            let recovering = hapticsWriteTimedOut
            hapticsWriteTimedOut = false
            if recovering, hapticsWrite == nil {
                // Report a failed change without repeatedly writing a rejected setting.
                var updated = status
                updated.haptics = enabled
                let target = hapticsMode?.isEnabled(virtualShuttleActive: virtualShuttleActive)
                updated.hapticsUpdateFailed = target == enabled ? nil : true
                status = updated
            } else {
                updateHaptics(confirmed: enabled)
            }
        case .hapticsAcknowledged(let enabled):
            guard let write = hapticsWrite, write.sent, write.enabled == enabled else { return }
            hapticsWrite = nil
            hapticsWriteTimedOut = false
            updateHaptics(confirmed: enabled)
        case .timer(let timer, _), .timerAcknowledged(let timer, _):
            deviceTimers[timer]?.receive(message, now: now())
            flushTimers()
        }
    }
}

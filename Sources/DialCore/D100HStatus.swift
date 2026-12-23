enum D100HConnection: String, Codable, Sendable {
    case stopped
    case waitingForBluetooth
    case unauthorized
    case bluetoothOff
    case unsupported
    case searching
    case connecting
    case connected
}

enum D100HHapticsMode: String, CaseIterable, Codable, Sendable {
    case on, off, virtualShuttleOnly

    func isEnabled(virtualShuttleActive: Bool) -> Bool {
        switch self {
        case .on: true
        case .off: false
        case .virtualShuttleOnly: virtualShuttleActive
        }
    }
}

extension D100HTimer {
    var presets: [UInt32] {
        switch self {
        case .standby: [60, 180, 300, 600, 900, 1800, 3600, 0]
        case .sleep: [3600, 7200, 10800, 14400, 0]
        }
    }
}

enum D100HTimerUpdate: Equatable, Codable, Sendable {
    case pending(UInt32)
    case failed

    var pendingSeconds: UInt32? {
        if case .pending(let seconds) = self { return seconds }
        return nil
    }
}

struct D100HStatus: Equatable, Codable, Sendable {
    var connection: D100HConnection
    var deviceName: String? = nil
    var transport: D100HTransport? = nil
    var batteryLevel: Int? = nil
    var charging: Bool? = nil
    var haptics: Bool? = nil
    var hapticsMode: D100HHapticsMode? = nil
    var standbySeconds: UInt32? = nil
    var sleepSeconds: UInt32? = nil
    var firmwareVersion: String? = nil
    var pendingHaptics: Bool? = nil
    var hapticsUpdateFailed: Bool? = nil
    var standbyUpdate: D100HTimerUpdate? = nil
    var sleepUpdate: D100HTimerUpdate? = nil

    func seconds(for timer: D100HTimer) -> UInt32? {
        timer == .standby ? standbySeconds : sleepSeconds
    }

    func update(for timer: D100HTimer) -> D100HTimerUpdate? {
        timer == .standby ? standbyUpdate : sleepUpdate
    }

    mutating func setTimer(_ timer: D100HTimer, seconds: UInt32?, update: D100HTimerUpdate? = nil) {
        switch timer {
        case .standby:
            standbySeconds = seconds
            standbyUpdate = update
        case .sleep:
            sleepSeconds = seconds
            sleepUpdate = update
        }
    }
}

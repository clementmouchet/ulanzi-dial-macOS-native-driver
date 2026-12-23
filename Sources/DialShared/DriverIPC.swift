import CoreFoundation
import Darwin
import Foundation

enum DriverCommand: Codable {
    case status(shuttlePreview: VirtualShuttlePreviewTarget? = nil)
    case updateMappings(DialMappings)
    case reconnect
    case setHaptics(Bool)
    case setHapticsMode(D100HHapticsMode)
    case setTimer(D100HTimer, seconds: UInt32)
    case requestAccessibility
    case restartForAccessibility
    case setShortcut(Shortcut)
    case setMenuBarVisible(Bool)
    case setMenuBarAlwaysVisible(Bool)
    case setMenuBarVisibility(MenuBarVisibility)
    case setMenuBarIcon(String)
    case setProfileSwitchOverlay(Bool)
    case activateProfile(ProfileSwitchTarget)
    case setCombinationCapture(UUID?)
    case appMenuShortcuts(bundleID: String)
}

struct VirtualShuttlePreviewTarget: Codable, Equatable, Sendable {
    let ownerPID: Int32
    let profileID: String?
}

struct RecordedButtonCombination: Codable, Equatable {
    let token: UUID
    let combination: ButtonCombination
}

struct DriverSnapshot: Codable, Equatable {
    let status: D100HStatus
    let activeControls: Set<D100HControl>
    let lastInput: D100HControl?
    let dialSteps: Int
    let activeProfile: ActiveDialProfile
    let accessibility: Bool
    let showsMenuBar: Bool
    let error: String?
    var virtualShuttlePosition: Int? = nil
    var recordedCombination: RecordedButtonCombination? = nil
    var virtualShuttleTransitions: Set<VirtualShuttleControl>? = nil
    var virtualShuttleMovement: VirtualShuttleControl? = nil
    var previewCombination: ButtonCombination? = nil
    var virtualShuttlePreview: VirtualShuttlePreviewTarget? = nil
    var activeDialTurn: D100HControl? = nil
    var alwaysShowsMenuBar: Bool? = nil
    var menuBarVisibility: MenuBarVisibility? = nil

    var resolvedActiveDialTurn: D100HControl? {
        guard status.connection == .connected else { return nil }
        if let activeDialTurn, activeDialTurn.isRotation, activeControls.contains(activeDialTurn) {
            return activeDialTurn
        }
        if let lastInput, lastInput.isRotation, activeControls.contains(lastInput) {
            return lastInput
        }

        // Older drivers report the last input and individual pulses without ordering turns.
        let clockwise = [D100HControl.clockwise, .heldClockwise].first(where: activeControls.contains)
        let counterclockwise = [D100HControl.counterclockwise, .heldCounterclockwise].first(where: activeControls.contains)
        if clockwise == nil { return counterclockwise }
        return counterclockwise == nil ? clockwise : nil
    }
}

struct DriverResponse: Codable {
    var snapshot: DriverSnapshot? = nil
    var error: String? = nil
    var appMenuShortcuts: [AppShortcutMatch]? = nil
    // Absent on older drivers that require continuous polling.
    var nextStatusCheck: TimeInterval? = nil
}

private enum DriverIPC {
    static let portName = "\(SharedDriverSettings.appIdentifier).ipc.v1.\(getuid())"
    static let menuPortName = "\(SharedDriverSettings.appIdentifier).menus.v1.\(getuid())"
    static let messageID: Int32 = 1
}

final class DriverIPCServer {
    private let registration: Registration

    @MainActor
    convenience init?(name: String? = nil, handler: @escaping @MainActor (DriverCommand) -> DriverResponse) {
        self.init(name: name ?? DriverIPC.portName, queue: nil) { command in
            MainActor.assumeIsolated { handler(command) }
        }
    }

    static func menuShortcuts(handler: @escaping (String) -> DriverResponse) -> DriverIPCServer? {
        let name = DriverIPC.menuPortName
        return DriverIPCServer(name: name, queue: DispatchQueue(label: name, qos: .userInitiated)) { command in
            guard case .appMenuShortcuts(let bundleID) = command else {
                return DriverResponse(error: String(localized: "This connection only reads app menu shortcuts."))
            }
            return handler(bundleID)
        }
    }

    private init?(name: String, queue: DispatchQueue?, handler: @escaping (DriverCommand) -> DriverResponse) {
        let receiver = Receiver(handler: handler)
        var context = CFMessagePortContext(
            version: 0, info: Unmanaged.passUnretained(receiver).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                let receiver = Unmanaged<Receiver>.fromOpaque(info).retain()
                return UnsafeRawPointer(receiver.toOpaque())
            },
            release: { info in
                if let info { Unmanaged<Receiver>.fromOpaque(info).release() }
            },
            copyDescription: nil
        )
        var existing = DarwinBoolean(false)
        let portName = name as CFString
        let local = withExtendedLifetime(receiver) {
            CFMessagePortCreateLocal(kCFAllocatorDefault, portName, Self.receive, &context, &existing)
        }
        guard let port = local, !existing.boolValue else { return nil }
        if let queue {
            registration = Registration(port: port, source: nil)
            CFMessagePortSetDispatchQueue(port, queue)
            return
        }
        guard let source = CFMessagePortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else {
            CFMessagePortInvalidate(port)
            return nil
        }
        registration = Registration(port: port, source: source)
    }

    private static let receive: CFMessagePortCallBack = { _, messageID, data, info in
        guard messageID == DriverIPC.messageID, let data, let info else { return nil }
        let receiver = Unmanaged<Receiver>.fromOpaque(info).takeUnretainedValue()
        let request = data as Data
        let reply = receiver.reply(to: request)
        return reply.map { Unmanaged.passRetained($0 as CFData) }
    }

    private final class Receiver {
        private let handler: (DriverCommand) -> DriverResponse
        private let decoder = JSONDecoder()
        private let encoder = JSONEncoder()

        init(handler: @escaping (DriverCommand) -> DriverResponse) {
            self.handler = handler
        }

        func reply(to data: Data) -> Data? {
            let response: DriverResponse
            do {
                response = handler(try decoder.decode(DriverCommand.self, from: data))
            } catch {
                response = DriverResponse(error: String(localized: "The driver couldn’t read the request."))
            }
            return try? encoder.encode(response)
        }
    }

    private final class Registration {
        private let port: CFMessagePort
        private let source: CFRunLoopSource?

        init(port: CFMessagePort, source: CFRunLoopSource?) {
            self.port = port
            self.source = source
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        }

        deinit {
            CFMessagePortInvalidate(port)
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        }
    }
}

/// Send requests from a background queue. The lock serializes access to the port and codecs.
final class DriverIPCClient: @unchecked Sendable {
    private let name: String
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var port: CFMessagePort?

    init(name: String? = nil) {
        self.name = name ?? DriverIPC.portName
    }

    func send(_ command: DriverCommand) throws -> DriverResponse {
        try lock.withLock {
            if case .appMenuShortcuts = command {
                let menuPort = CFMessagePortCreateRemote(kCFAllocatorDefault, DriverIPC.menuPortName as CFString)
                return try send(command, through: menuPort, timeout: 3)
            }
            if port == nil || !CFMessagePortIsValid(port) {
                port = CFMessagePortCreateRemote(kCFAllocatorDefault, name as CFString)
            }
            do {
                return try send(command, through: port, timeout: 0.4)
            } catch Failure.noReply {
                port = nil
                throw Failure.noReply
            }
        }
    }

    private func send(_ command: DriverCommand, through port: CFMessagePort?, timeout: TimeInterval) throws -> DriverResponse {
        guard let port else { throw Failure.unavailable }
        let data = try encoder.encode(command)
        var result: Unmanaged<CFData>?
        let status = CFMessagePortSendRequest(
            port, DriverIPC.messageID, data as CFData, 0.2, timeout,
            "DialOSSDriverReply" as CFString, &result
        )
        let reply = result?.takeRetainedValue()
        guard status == kCFMessagePortSuccess, let reply else { throw Failure.noReply }
        return try decoder.decode(DriverResponse.self, from: reply as Data)
    }

    enum Failure: LocalizedError {
        case unavailable
        case noReply

        var errorDescription: String? {
            switch self {
            case .unavailable: String(localized: "Dial OSS Driver isn’t running.")
            case .noReply: String(localized: "Dial OSS Driver didn’t respond.")
            }
        }
    }
}

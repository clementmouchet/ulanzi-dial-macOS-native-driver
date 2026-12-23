import Foundation

func testDriverCommandsRoundTrip() throws {
    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let shortcut = Shortcut(keyCode: 36, modifiers: KeyboardModifiers.command.rawValue, keyName: "Return")
    let captureToken = UUID()
    let profilePreview = VirtualShuttlePreviewTarget(ownerPID: 42, profileID: "editing")
    let defaultPreview = VirtualShuttlePreviewTarget(ownerPID: 42, profileID: nil)
    let profile = DialProfile(application: nil, name: "Editing", overrides: [.topLeft: .shortcut(shortcut)], identifier: "editing")
    let mappings = DialMappings(fallback: [.clockwise: .smoothScroll(.down, pixels: 48)], profiles: [profile],
                                fallbackGestures: [.topLeft: [.doublePress: .text("double")]])
    let requests: [(String, DriverCommand, (DriverCommand) -> Bool)] = [
        ("status", .status(), { if case .status(nil) = $0 { true } else { false } }),
        ("status", .status(shuttlePreview: profilePreview), {
            if case .status(let target) = $0 { target == profilePreview } else { false }
        }),
        ("status", .status(shuttlePreview: defaultPreview), {
            if case .status(let target) = $0 { target == defaultPreview } else { false }
        }),
        ("updateMappings", .updateMappings(mappings), {
            if case .updateMappings(let value) = $0 { value == mappings } else { false }
        }),
        ("reconnect", .reconnect, { if case .reconnect = $0 { true } else { false } }),
        ("setHaptics", .setHaptics(true), { if case .setHaptics(true) = $0 { true } else { false } }),
        ("setHaptics", .setHaptics(false), { if case .setHaptics(false) = $0 { true } else { false } }),
        ("setHapticsMode", .setHapticsMode(.virtualShuttleOnly), {
            if case .setHapticsMode(.virtualShuttleOnly) = $0 { true } else { false }
        }),
        ("setTimer", .setTimer(.standby, seconds: 180), {
            if case .setTimer(.standby, seconds: 180) = $0 { true } else { false }
        }),
        ("setTimer", .setTimer(.sleep, seconds: 0), {
            if case .setTimer(.sleep, seconds: 0) = $0 { true } else { false }
        }),
        ("requestAccessibility", .requestAccessibility, {
            if case .requestAccessibility = $0 { true } else { false }
        }),
        ("restartForAccessibility", .restartForAccessibility, {
            if case .restartForAccessibility = $0 { true } else { false }
        }),
        ("setShortcut", .setShortcut(shortcut), {
            if case .setShortcut(let value) = $0 { value == shortcut } else { false }
        }),
        ("setMenuBarVisible", .setMenuBarVisible(false), { if case .setMenuBarVisible(false) = $0 { true } else { false } }),
        ("setMenuBarAlwaysVisible", .setMenuBarAlwaysVisible(true), {
            if case .setMenuBarAlwaysVisible(true) = $0 { true } else { false }
        }),
        ("setMenuBarAlwaysVisible", .setMenuBarAlwaysVisible(false), {
            if case .setMenuBarAlwaysVisible(false) = $0 { true } else { false }
        }),
        ("setMenuBarVisibility", .setMenuBarVisibility(.whenConnected), {
            if case .setMenuBarVisibility(.whenConnected) = $0 { true } else { false }
        }),
        ("setMenuBarVisibility", .setMenuBarVisibility(.always), {
            if case .setMenuBarVisibility(.always) = $0 { true } else { false }
        }),
        ("setMenuBarVisibility", .setMenuBarVisibility(.never), {
            if case .setMenuBarVisibility(.never) = $0 { true } else { false }
        }),
        ("setMenuBarIcon", .setMenuBarIcon("device"), { if case .setMenuBarIcon("device") = $0 { true } else { false } }),
        ("setProfileSwitchOverlay", .setProfileSwitchOverlay(true), {
            if case .setProfileSwitchOverlay(true) = $0 { true } else { false }
        }),
        ("activateProfile", .activateProfile(.profile("editing")), {
            if case .activateProfile(.profile("editing")) = $0 { true } else { false }
        }),
        ("setCombinationCapture", .setCombinationCapture(captureToken), {
            if case .setCombinationCapture(let token) = $0 { token == captureToken } else { false }
        }),
        ("setCombinationCapture", .setCombinationCapture(nil), {
            if case .setCombinationCapture(nil) = $0 { true } else { false }
        }),
    ]
    for (name, command, matches) in requests {
        let encoded = try encoder.encode(command)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        try expect(object?.keys.sorted() == [name], "Keep \(name) as the top-level command key")
        let decoded = try decoder.decode(DriverCommand.self, from: encoded)
        try expect(matches(decoded), "Keep the command and payload for \(name)")
    }
}

func testExistingDriverRequests() throws {
    enum LegacyCommand: Codable {
        case status
    }

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()
    let status = Data(#"{"status":{}}"#.utf8)
    guard case .status(nil) = try decoder.decode(DriverCommand.self, from: status) else {
        try fail("Read a pre-existing status request with no preview profile")
    }
    try expectEqual(try encoder.encode(DriverCommand.status()), status, "Keep the original unscoped status payload")
    let scopedStatus = DriverCommand.status(shuttlePreview: .init(ownerPID: 42, profileID: "editing"))
    _ = try decoder.decode(LegacyCommand.self, from: encoder.encode(scopedStatus))

    let icon = Data(#"{"setMenuBarIcon":{"_0":"dial"}}"#.utf8)
    guard case .setMenuBarIcon("dial") = try decoder.decode(DriverCommand.self, from: icon) else {
        try fail("Read a pre-existing menu bar icon request")
    }
    let profile = Data(#"{"activateProfile":{"_0":{"automatic":{}}}}"#.utf8)
    guard case .activateProfile(.automatic) = try decoder.decode(DriverCommand.self, from: profile) else {
        try fail("Read a pre-existing automatic profile request")
    }
    for malformed in [#"{"status":{},"reconnect":{}}"#, #"{"setMenuBarVisible":{"_0":"on"}}"#, #"{"unknownCommand":{}}"#,
                      #"{"setTimer":{"_0":67,"seconds":180}}"#, #"{"setTimer":{"_0":44,"seconds":-1}}"#] {
        do {
            _ = try decoder.decode(DriverCommand.self, from: Data(malformed.utf8))
            try fail("Reject an invalid request: \(malformed)")
        } catch is DecodingError {}
    }
}

func testDriverSnapshotRoundTrip() throws {
    let status = D100HStatus(connection: .connected, deviceName: "Test Dial", transport: .usb, batteryLevel: 82, charging: true,
                             haptics: false, hapticsMode: .virtualShuttleOnly, standbySeconds: 0, sleepSeconds: 7200, firmwareVersion: "1.4.4",
                             pendingHaptics: true, standbyUpdate: .pending(180), sleepUpdate: .failed)
    let active = ActiveDialProfile(id: "editor", name: "Editing", application: .init(pid: 42, bundleID: "example.editor", name: "Editor"),
                                   isManual: true)
    let preview = VirtualShuttlePreviewTarget(ownerPID: 37, profileID: "review")
    let capture = RecordedButtonCombination(token: UUID(), combination: ButtonCombination(buttons: [.topLeft], dial: .clockwise))
    let snapshot = DriverSnapshot(status: status, activeControls: [.topLeft, .clockwise, .heldCounterclockwise],
                                  lastInput: .topLeft, dialSteps: -24, activeProfile: active,
                                  accessibility: true, showsMenuBar: false, error: "Previous transport error",
                                  virtualShuttlePosition: -3, recordedCombination: capture,
                                  virtualShuttleTransitions: [.transition(from: 0, to: -3), .transition(from: -2, to: -3)],
                                  virtualShuttleMovement: .transition(from: -2, to: -3),
                                  virtualShuttlePreview: preview, activeDialTurn: .heldCounterclockwise,
                                  alwaysShowsMenuBar: false, menuBarVisibility: .never)
    let encoded = try JSONEncoder().encode(DriverResponse(snapshot: snapshot))
    let decoded = try JSONDecoder().decode(DriverResponse.self, from: encoded)
    try expect(decoded.snapshot == snapshot && decoded.error == nil, "Keep hardware state, input and profile details together")
    try expectEqual(decoded.snapshot?.resolvedActiveDialTurn, .heldCounterclockwise,
                    "Keep the latest turn when both directions are active and a button is the last input")
}

func testTimerStatus() throws {
    let oldStatus = Data(#"{"connection":"connected","sleepSeconds":7200}"#.utf8)
    var status = try JSONDecoder().decode(D100HStatus.self, from: oldStatus)
    try expectEqual(status.seconds(for: .sleep), 7200, "Keep sleep information from older drivers")
    try expectEqual(status.seconds(for: .standby), nil, "Do not invent standby settings for older drivers")
    status.setTimer(.standby, seconds: 3600, update: .pending(0))
    status.setTimer(.sleep, seconds: 7200, update: .pending(10800))
    try expectEqual(status.update(for: .standby)?.pendingSeconds, 0, "Distinguish pending Off from no change")
    try expectEqual(status.update(for: .sleep)?.pendingSeconds, 10800, "Track simultaneous changes separately")
    status.setTimer(.sleep, seconds: 7200, update: .failed)
    try expectEqual(status.update(for: .sleep)?.pendingSeconds, nil, "Release the failed timer")
    try expectEqual(status.update(for: .standby), .pending(0), "Leave the other timer's request intact")
}

func testSparseDriverSnapshot() throws {
    let wire = Data(#"""
    {"snapshot":{"status":{"connection":"searching"},"activeControls":[],"dialSteps":0,
        "activeProfile":{"name":"All Applications","isManual":false},"accessibility":false,"showsMenuBar":true}}
    """#.utf8)
    let response = try JSONDecoder().decode(DriverResponse.self, from: wire)
    let snapshot = try unwrap(response.snapshot, "Decode the snapshot")
    try expect(snapshot.status == D100HStatus(connection: .searching), "Read snapshots missing optional device information")
    try expect(snapshot.lastInput == nil && snapshot.activeProfile == ActiveDialProfile() && snapshot.error == nil
               && snapshot.virtualShuttlePosition == nil && snapshot.recordedCombination == nil
               && snapshot.virtualShuttleTransitions == nil && snapshot.virtualShuttleMovement == nil
               && snapshot.virtualShuttlePreview == nil && snapshot.activeDialTurn == nil
               && snapshot.alwaysShowsMenuBar == nil && snapshot.menuBarVisibility == nil,
               "Read snapshots missing optional activity, application, error, and virtual shuttle position fields")
}

func testMenuBarIconVisibility() throws {
    try expect(MenuBarVisibility.whenConnected.isVisible(connected: true), "Show the icon when the device connects")
    try expect(!MenuBarVisibility.whenConnected.isVisible(connected: false), "Hide the icon when the device disconnects")
    try expect(MenuBarVisibility.always.isVisible(connected: false), "Show the icon while disconnected in Always mode")
    try expect(MenuBarVisibility.always.isVisible(connected: true), "Show the icon while connected in Always mode")
    try expect(!MenuBarVisibility.never.isVisible(connected: true), "Hide the icon while connected in Never mode")
    try expect(!MenuBarVisibility.never.isVisible(connected: false), "Hide the icon while disconnected in Never mode")
}

func testMenuBarVisibilityPreferenceMigration() throws {
    let suite = "io.github.clementmouchet.dial-oss.test.\(UUID().uuidString)"
    let defaults = try unwrap(UserDefaults(suiteName: suite), "Create isolated preferences")
    defer { defaults.removePersistentDomain(forName: suite) }

    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .whenConnected, "Default to When Connected")
    defaults.set(true, forKey: "showsMenuBar")
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .whenConnected, "Retain the default for an older enabled switch")
    defaults.set(false, forKey: "showsMenuBar")
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .never, "Preserve an older explicit choice to hide")
    defaults.set(false, forKey: "alwaysShowsMenuBar")
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .whenConnected, "Prefer the newer connection-based setting")
    defaults.set(true, forKey: "alwaysShowsMenuBar")
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .always, "Preserve an explicit always-visible choice")
    defaults.set(MenuBarVisibility.never.rawValue, forKey: SharedDriverSettings.menuBarVisibilityKey)
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .never, "Prefer the current visibility mode")
    defaults.set("unrecognized", forKey: SharedDriverSettings.menuBarVisibilityKey)
    try expectEqual(SharedDriverSettings.menuBarVisibility(in: defaults), .whenConnected, "Use the default for an unknown current value")
}

func testLegacyDialTurnIndication() throws {
    func snapshot(_ controls: Set<D100HControl>, lastInput: D100HControl?,
                  connection: D100HConnection = .connected) -> DriverSnapshot {
        DriverSnapshot(status: D100HStatus(connection: connection), activeControls: controls, lastInput: lastInput,
                       dialSteps: 0, activeProfile: ActiveDialProfile(), accessibility: false, showsMenuBar: true, error: nil)
    }
    let reversal: Set<D100HControl> = [.topLeft, .clockwise, .heldCounterclockwise]
    try expectEqual(snapshot(reversal, lastInput: .heldCounterclockwise).resolvedActiveDialTurn, .heldCounterclockwise,
                    "Use a last input that is still an active turn")
    try expectEqual(snapshot(reversal, lastInput: .topLeft).resolvedActiveDialTurn, nil,
                    "Do not guess between active turns in opposite directions")
    try expectEqual(snapshot([.clockwise, .heldClockwise], lastInput: .counterclockwise).resolvedActiveDialTurn, .clockwise,
                    "Use the only active direction when the last input is no longer active")
    try expectEqual(snapshot([.heldClockwise], lastInput: .topLeft).resolvedActiveDialTurn, .heldClockwise,
                    "Resolve an active press and turn after a button event")
    try expectEqual(snapshot(reversal, lastInput: .heldCounterclockwise, connection: .searching).resolvedActiveDialTurn, nil,
                    "Clear turn indication when the device disconnects")
}

func testDriverErrorReply() throws {
    let wire = Data(#"{"error":"The request could not be completed."}"#.utf8)
    let response = try JSONDecoder().decode(DriverResponse.self, from: wire)
    try expect(response.snapshot == nil && response.error == "The request could not be completed.",
               "An error-only reply remains readable")
}

func testUnavailableDriver() throws {
    let client = DriverIPCClient(name: "io.github.clementmouchet.dial-oss.test.\(UUID().uuidString)")
    do {
        _ = try client.send(.status())
        try fail("An unused message-port name should be unavailable")
    } catch DriverIPCClient.Failure.unavailable {}
}

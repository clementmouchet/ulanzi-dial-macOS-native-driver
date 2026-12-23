import Foundation

@MainActor
enum DialAssistantSpecialists {
    typealias Planner = DialIntelligencePlanner
    typealias Model = @MainActor (Request) async throws -> Output

    enum Role: String { case intent, followUp, shortcut, binding, revision, profile, layout, review, repair }
    enum Effect: String, Codable, CaseIterable {
        case bind, clear, revise, transfer, renameProfile, duplicateProfile, layout, lookup, overview, mappings, clarify, unchanged
    }
    enum Origin: String, Codable, CaseIterable { case explicit, focus, staged }

    struct Intent: Codable {
        var effect: Effect
        var profile: String?
        var profileText: String?
        var preservedProfiles: [String]?
        var control: String?
        var controlText: String?
        var origin: Origin?
        var preservedControls: [String]?
        var commandText: String?
        var standardCommand: String?
        var applicationText: String?
        var option: Int?
        var priorText: String?
        var name: String?
        var transfer: PhysicalBindingTransfer.Kind?
        var missing: Planner.ClarificationReason?
        var language: String?
    }

    struct Draft: Decodable {
        var bindings: [Binding]?
        var transfers: [Transfer]?
        var identity: Identity?
        var missing: Planner.ClarificationReason?
    }

    struct Binding: Decodable {
        let control: String
        var targetText: String?
        var origin: Origin?
        let action: String
        var value: String?
        var actionText: String?
        var record: String?
        var note: String?
        var noteText: String?
        var repeats: Bool?
        var repeatText: String?
    }

    struct Transfer: Decodable {
        let kind: PhysicalBindingTransfer.Kind
        let source: String
        let destination: String
        var sourceText: String?
        var destinationText: String?
        var restoreSource: Bool?
    }

    struct Identity: Decodable {
        let profile: String
        let name: String
    }

    struct Selection: Decodable { let records: [String] }
    struct FollowUp: Decodable {
        enum Effect: String, Decodable, CaseIterable { case modifierOnly, priorShortcut, none }
        let effect: Effect
        var reference: String? = nil
        var fromModifier: String? = nil
        var toModifier: String? = nil
        var option: Int? = nil
    }
    struct Review: Decodable {
        enum Decision: String, CaseIterable, Decodable { case accept, repair, clarify }
        let decision: Decision
        var issue: Planner.ClarificationReason?
    }

    enum Output {
        case intent(Intent)
        case followUp(FollowUp)
        case draft(Draft)
        case shortcut(Selection)
        case review(Review)
    }

    struct Request {
        var role: Role
        let latest: String
        var context: String = ""
        var history: String = ""
        var intent: Intent? = nil
        var profile: String? = nil
        var records: [String] = []
        var followUpEffects: [FollowUp.Effect] = []
        var scopeResolved = false
        var delta: [PreparedPresetEdit.TurnDelta] = []
        var issue: Planner.ClarificationReason? = nil
    }

    private struct Rejection: Error {
        let reason: Planner.ClarificationReason
        var delta: [PreparedPresetEdit.TurnDelta] = []
        init(_ reason: Planner.ClarificationReason, delta: [PreparedPresetEdit.TurnDelta] = []) {
            self.reason = reason
            self.delta = delta
        }
    }

    private struct Record {
        let id: String
        let match: AppShortcutMatch

        var row: String {
            let path = match.menuPath?.joined(separator: " › ") ?? match.source.title
            return "\(id): \(match.command.prefix(120)) · \(path.prefix(120)) · \(match.shortcut.label) [\(match.source.kind.rawValue)]"
        }
    }

    static func plan(
        messages: [PresetEditMessage], settings: DialMappings, destination: Planner.Destination,
        focus: PresetEditTarget?, pendingEdits: [PresetEditOperation], pending: PreparedPresetEdit?,
        sources: Planner.ShortcutSources, model: Model?, progress: ((PresetEditStage) async -> Void)?,
        activity: AppleIntelligenceDraftActivity.Reporter?, trace: ((Planner.Trace) -> Void)?,
        stages: ((AssistantSpecialistStage) -> Void)?
    ) async throws -> DialIntelligencePlan {
        let savedScope = try Planner.scope(for: destination, settings: settings)
        let turn = Turn(messages: messages, settings: settings, profiles: savedScope.profiles, creation: savedScope.creation,
                        focus: focus, pendingEdits: pendingEdits, pending: pending, sources: sources, model: model,
                        progress: progress, activity: activity, trace: trace, stages: stages)
        do { return try await turn.run() }
        catch is CancellationError {
            turn.emit("publish", "cancelled")
            throw CancellationError()
        } catch let failure as Rejection {
            return turn.clarify(failure.reason)
        } catch let unresolved as UnresolvedReview {
            return turn.clarify(unresolved.reason)
        } catch {
            turn.emit("publish", "failed")
            throw error
        }
    }

    @MainActor
    private final class Turn {
        let latest: String
        let history: String
        let settings: DialMappings
        let profiles: [Planner.Scope]
        let creation: PresetEditOperation?
        let focus: PresetEditTarget?
        let pendingEdits: [PresetEditOperation]
        let pending: PreparedPresetEdit?
        let previous: [AppShortcutMatch]
        let sources: Planner.ShortcutSources
        let model: Model?
        let progress: ((PresetEditStage) async -> Void)?
        let activity: AppleIntelligenceDraftActivity.Reporter?
        let trace: ((Planner.Trace) -> Void)?
        let stages: ((AssistantSpecialistStage) -> Void)?
        let layout: AppShortcutKeyboardLayout?
        let inputSourceID: String?
        let keyboard: DocumentedShortcutKeyboard
        let facts: DialRequestGrounding
        let namedInputs: DialRequestGrounding

        var intent: Intent?
        var groundedFollowUp: Binding?
        var calls = 0
        var menus: [String: DriverResponse] = [:]
        var catalogs: [String: [AppShortcutMatch]] = [:]
        var documents: [String: [String: [AppShortcutMatch]]] = [:]

        init(
            messages: [PresetEditMessage], settings: DialMappings, profiles: [Planner.Scope], creation: PresetEditOperation?,
            focus: PresetEditTarget?, pendingEdits: [PresetEditOperation], pending: PreparedPresetEdit?,
            sources: Planner.ShortcutSources, model: Model?, progress: ((PresetEditStage) async -> Void)?,
            activity: AppleIntelligenceDraftActivity.Reporter?, trace: ((Planner.Trace) -> Void)?,
            stages: ((AssistantSpecialistStage) -> Void)?
        ) {
            latest = messages.last(where: { $0.role == .user })?.text ?? ""
            history = messages.dropLast().suffix(4).map { "\($0.role.rawValue): \($0.text.prefix(200))" }.joined(separator: "\n")
            let preceding = messages.dropLast().last
            let previous = preceding?.role == .assistant ? Array((preceding?.shortcuts ?? []).prefix(6)) : []
            self.previous = previous
            self.settings = settings
            self.profiles = profiles
            self.creation = creation
            self.focus = focus
            self.pendingEdits = pendingEdits
            self.pending = pending
            self.sources = sources
            self.model = model
            self.progress = progress
            self.activity = activity
            self.trace = trace
            self.stages = stages
            let layout = AppShortcutKeyboardLayout.current()
            self.layout = layout
            self.inputSourceID = AppShortcutKeyboardLayout.currentInputSourceID()
            let keyboard = DocumentedShortcutKeyboard(layout: layout)
            self.keyboard = keyboard
            let priorOption = (AssistantRequestSyntax.shortcutChoice(latest)?.option).flatMap {
                previous.indices.contains($0 - 1) ? $0 : nil
            }
            facts = DialRequestGrounding(request: latest, focus: focus, keyboard: keyboard,
                                         priorOption: priorOption, localizedKeyNames: true)
            namedInputs = DialRequestGrounding(request: latest, focus: nil, keyboard: keyboard, localizedKeyNames: true)
        }

        func emit(_ stage: String, _ outcome: String, _ references: [String] = []) {
            stages?(.init(stage: stage, outcome: outcome, references: references))
        }

        func clarify(_ reason: Planner.ClarificationReason, records: [AppShortcutMatch] = [], route: Planner.Route = .reply) -> DialIntelligencePlan {
            trace?(.route(route))
            trace?(.clarification(reason))
            emit("publish", "clarified", [reason.rawValue])
            return .reply(clarificationText(reason, language: intent?.language), records)
        }

        func run() async throws -> DialIntelligencePlan {
            try Task.checkCancellation()
            emit("context", "started")
            await progress?(.readingPresets)
            await activity?(.init(.readingPreset))
            if Planner.asksToSkipShortcutLookup(latest) || Self.explicitlySkipsShortcutLookup(latest) {
                trace?(.route(.reply))
                emit("publish", "completed")
                return .reply(String(localized: "I’ll skip the shortcut lookup."), [])
            }
            let savedProfiles = try Planner.scope(for: .any, settings: settings).profiles
            if let scope = profiles.only, scope.id == nil {
                let request = Planner.requestWithoutProfileQualifier(latest, scope: scope, settings: settings)
                let grounding = DialRequestGrounding(request: request, focus: nil, keyboard: keyboard, localizedKeyNames: true)
                if let edit = Planner.standardShortcutEdit(request, grounding: grounding) {
                    let plan = try prepare([edit], transfers: [])
                    trace?(.route(.literalEdit))
                    emit("publish", "completed")
                    return .proposal(plan.proposal)
                }
            }
            if let scope = profiles.only, !facts.negatesRequestedEdit, !namesForeignScope(scope, among: savedProfiles),
               modifierReplacementCandidate(in: scope) == nil {
                let explicit = DialRequestGrounding(request: latest, focus: nil, keyboard: keyboard, localizedKeyNames: true)
                let combination = Planner.explicitHeldTurn(latest, profileID: scope.id,
                                                           shuttle: settings.effectiveVirtualShuttle(profileID: scope.id).trigger)
                let direct = explicit.explicitEdits(profileID: scope.id) ?? combination?.proposedChanges?.proposal.operations
                if let direct, !direct.isEmpty {
                    let plan = try prepare((creation.map { [$0] } ?? []) + direct, transfers: [])
                    trace?(.route(.literalEdit))
                    emit("publish", "completed")
                    return .proposal(plan.proposal)
                }
            }

            if model == nil, let unavailable = Planner.unavailableReason {
                throw IntelligenceDraftError.unavailable(unavailable)
            }
            let named = Planner.profilesMentioned(in: latest, from: profiles, settings: settings)
            let proposedProfiles = named.profiles.isEmpty ? profiles : named.profiles
            let explicitLookup = savedProfiles.filter { expresslyNames($0, includeApp: true) }
            let lookupProfiles = explicitLookup.isEmpty ? proposedProfiles : explicitLookup
            let bundle = uniqueBundle(lookupProfiles)
            let prefetch = if let bundle { try await menu(bundle) } else { Optional<DriverResponse>.none }
            emit("context", "completed", proposedProfiles.map(\.token))

            await progress?(.planning)
            await activity?(.init(.interpreting))
            let menuRows = menuIndex(prefetch?.appMenuShortcuts ?? [])
            let request = Request(role: .intent, latest: latest, context: context(proposedProfiles, records: menuRows),
                                  history: history, profile: proposedProfiles.only?.token)
            guard case .intent(var interpreted) = try await ask(request) else { throw IntelligenceDraftError.invalidResponse }
            let fixedScope = try? authoriseScope(interpreted, named: named)
            if let fixedScope, profiles.only != nil { interpreted.profile = fixedScope.token }
            intent = interpreted
            if let fixedScope, let followUp = try await resolveFollowUp(interpreted, scope: fixedScope, savedProfiles: savedProfiles) {
                return followUp
            }
            let groundedBinding = interpreted.effect == .bind
                || interpreted.effect == .clarify && interpreted.missing == .missingProfile && profiles.only != nil
            if groundedBinding, let fixedScope, let proof = focusedLiteralProof {
                interpreted.effect = .bind
                interpreted.missing = nil
                interpreted.control = Planner.identifier(for: proof.target)
                interpreted.controlText = proof.reference
                interpreted.origin = .focus
                interpreted.commandText = nil
                interpreted.applicationText = nil
                interpreted.option = nil
                interpreted.priorText = nil
                intent = interpreted
                let binding = Binding(control: Planner.identifier(for: proof.target), targetText: proof.reference,
                                      origin: .focus, action: "shortcut", value: proof.chord, note: facts.requestedNote)
                return try await draft(interpreted, scope: fixedScope, grounded: binding)
            }
            switch interpreted.effect {
            case .clarify:
                return clarify(interpreted.missing ?? .missingAction)
            case .unchanged:
                trace?(.route(.reply))
                emit("publish", "completed")
                return .reply(String(localized: "I’ll leave those mappings as they are."), [])
            case .lookup, .overview:
                return try await lookup(interpreted, scopes: lookupProfiles)
            case .mappings:
                let scope = try authoriseScope(interpreted, named: named)
                let bindings = Planner.mappingDetails(settings: settings, profileID: scope.id, focus: focus,
                                                     changed: stagedTargets(scope), request: latest)
                trace?(.route(.reply))
                emit("publish", "completed")
                return .reply(bindings.isEmpty ? String(localized: "There are no matching mappings.") : bindings.joined(), [])
            default:
                if facts.negatesRequestedEdit {
                    trace?(.route(.reply))
                    emit("publish", "completed")
                    return .reply(String(localized: "I’ll leave those mappings as they are."), [])
                }
                let scope = try authoriseScope(interpreted, named: named)
                return try await draft(interpreted, scope: scope)
            }
        }

        private func ask(_ request: Request) async throws -> Output {
            try Task.checkCancellation()
            guard calls < 5 else { throw Rejection(.missingAction) }
            calls += 1
            emit(request.role.rawValue, "started", request.records)
            trace?(.modelCall)
            do {
                let output = if let model {
                    try await model(request)
                } else {
                    try await DialAssistantSpecialistModel.respond(request)
                }
                try Task.checkCancellation()
                emit(request.role.rawValue, "completed")
                return output
            } catch {
                emit(request.role.rawValue, Task.isCancelled ? "cancelled" : "failed")
                throw error
            }
        }

        private func authoriseScope(
            _ intent: Intent, named: (profiles: [Planner.Scope], ambiguous: Bool)
        ) throws -> Planner.Scope {
            if let fixed = profiles.only {
                let catalog = try Planner.scope(for: .any, settings: settings).profiles
                guard !namesForeignScope(fixed, among: catalog) else { throw Rejection(.missingProfile) }
                return fixed
            }
            guard !named.ambiguous, let profileID = intent.profile,
                  let scope = named.profiles.first(where: { $0.token == profileID }),
                  expresslyNames(scope, includeApp: named.profiles.count == 1),
                  named.profiles.filter({ $0.token != profileID }).allSatisfy({ intent.preservedProfiles?.contains($0.token) == true }),
                  intent.preservedProfiles?.contains(profileID) != true
            else { throw Rejection(.missingProfile) }
            return scope
        }

        private func namesForeignScope(_ fixed: Planner.Scope, among scopes: [Planner.Scope]) -> Bool {
            scopes.contains { scope in
                scope.id != fixed.id && expresslyNames(scope, includeApp: scope.bundleID != nil && scope.bundleID != fixed.bundleID)
            }
        }

        private func expresslyNames(_ scope: Planner.Scope, includeApp: Bool) -> Bool {
            let instruction = AssistantRequestSyntax.instructionAndNote(latest).instruction
            let unquoted = AssistantRequestSyntax.unquotedText(instruction)
            if let id = scope.id, id != scope.bundleID, Self.contains(id, in: unquoted) { return true }
            let name = scope.name
            if name.split(whereSeparator: \.isWhitespace).count > 1, Self.contains(name, in: unquoted) { return true }
            if !Self.phraseRanges(name, in: unquoted, matchCase: true).isEmpty { return true }
            if AssistantRequestSyntax.quotedRanges(in: instruction).contains(where: { range in
                let literal = Self.title(String(instruction[range].dropFirst().dropLast()))
                guard literal == Self.title(name) else { return false }
                let prefix = AssistantRequestSyntax.unquotedText(String(instruction[..<range.lowerBound]))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return prefix.contains(#/(?i)\b(?:profile|preset|profil|perfil|vorgabe)(?:\s+(?:named|called|nommé|llamado))?$/#)
            }) { return true }
            guard includeApp else { return false }
            let known = [scope.bundleID, settings.profile(withID: scope.id)?.application?.name].compactMap { $0 }
            return known.contains { Self.contains($0, in: unquoted) }
        }

        private struct FocusedLiteral {
            let target: PresetEditTarget
            let chord: String
            let reference: String
        }

        private var focusedLiteralProof: FocusedLiteral? {
            let unquoted = AssistantRequestSyntax.unquotedText(latest)
            guard let focus, case .control = focus, let chord = facts.literalKeys.only,
                  namedInputs.mentionedControls.isEmpty, !facts.negatesRequestedEdit,
                  let range = AssistantRequestSyntax.focusRanges(in: unquoted).only,
                  let reference = Self.phraseRanges(String(unquoted[range]), in: latest).only
            else { return nil }
            return .init(target: focus, chord: chord, reference: String(latest[reference]))
        }

        private func explicitBinding(_ intent: Intent, scope: Planner.Scope, records: [Record]) -> Binding? {
            guard intent.effect == .bind, let target = namedInputs.mentionedControls.only,
                  case .control(let input) = target, !isProtected(target, intent: intent),
                  namedInputs.control(.gesture(input, .doublePress)) == nil,
                  namedInputs.control(.gesture(input, .longPress)) == nil,
                  intent.control == nil || intent.control == Planner.identifier(for: target)
            else { return nil }
            let control = Planner.identifier(for: target)
            if let chord = facts.literalKeys.only {
                // A quoted payload may be a label. Let the specialist account for it rather than silently dropping it.
                guard quotedMenuTitles.allSatisfy({ $0 == facts.requestedNote || Self.title($0) == Self.title(scope.name)
                    || facts.shortcut($0) != nil }) else { return nil }
                return .init(control: control, origin: .explicit, action: "shortcut", value: chord,
                             note: facts.requestedNote)
            }
            guard let record = records.only, let title = quotedMenuTitles.only,
                  let command = intent.commandText, Self.title(command) == Self.title(title),
                  Self.menuTitle(record.match, matches: title)
            else { return nil }
            return .init(control: control, origin: .explicit, action: "appCommand", record: record.id,
                         note: facts.requestedNote)
        }

        private func context(_ scopes: [Planner.Scope], records: [Record]) -> String {
            var lines = [
                "Hardware: Ulanzi D100H.",
                "Inputs: " + D100HControl.allCases.map { "\($0)=\($0.displayName)" }.joined(separator: ", "),
                "Profiles: " + scopes.prefix(16).map {
                    "\($0.token)=\($0.name.prefix(100))" + ($0.bundleID.map { " [\($0)]" } ?? "")
                }.joined(separator: ", "),
                "Exact chords in request: " + facts.literalKeys.joined(separator: ", "),
            ]
            if let only = scopes.only { lines.append("Selected scope: \(only.token).") }
            if scopes.only?.token == "all" {
                lines.append("Standard macOS command titles: " + StandardMacOSShortcuts.titles.joined(separator: ", ") + ".")
            }
            let named = namedInputs.mentionedControls
            if !named.isEmpty {
                lines.append("Named inputs: " + named.map { "\(Planner.identifier(for: $0))=\($0.title)" }.joined(separator: ", "))
                if named.count > 1 {
                    let id = named.map(Planner.identifier).joined(separator: "+")
                    if case .combination? = PresetEditTarget(id) {
                        lines.append("If used together, the combined input ID is \(id).")
                    }
                }
            }
            if let focus { lines.append("Preview selection: \(Planner.identifier(for: focus)) · \(focus.title)") }
            for scope in scopes.prefix(2) {
                let recent = stagedTargets(scope)
                if !recent.isEmpty {
                    lines.append("Latest staged controls in \(scope.token): " + recent.map(Planner.identifier).joined(separator: ", "))
                    for target in recent {
                        guard case .control(let control) = target,
                              case .shortcut(let key) = settings.action(for: control, profileID: scope.id) else { continue }
                        lines.append("Staged shortcut \(Planner.identifier(for: target)): \(key.label); key: \(key.keyName).")
                    }
                }
                let mappings = Planner.mappingDetails(settings: settings, profileID: scope.id, focus: focus, changed: recent,
                                                      request: latest, referenced: namedInputs.mentionedControls)
                if !mappings.isEmpty { lines.append("Bindings for \(scope.token):" + mappings.prefix(12).joined()) }
            }
            if !previous.isEmpty {
                lines.append("Options shown in the immediately preceding reply (historical, recheck before binding):\n" + previous.enumerated().map {
                    let path = $0.element.menuPath?.joined(separator: " › ") ?? $0.element.source.title
                    return "\($0.offset + 1). \($0.element.command.prefix(100)) · \(path.prefix(100)) · \($0.element.shortcut.label)"
                }.joined(separator: "\n"))
            }
            if !records.isEmpty {
                let heading = scopes.only?.token == "all" ? "Verified standard shortcuts:" : "Verified menu entries:"
                lines.append(heading + "\n" + records.map(\.row).joined(separator: "\n"))
            }
            return lines.joined(separator: "\n")
        }

        private func stagedTargets(_ scope: Planner.Scope) -> [PresetEditTarget] {
            let changed: [PresetEditTarget]
            if let pending {
                changed = pending.turnDelta.filter { $0.profileID == scope.id }.compactMap { PresetEditTarget($0.target) }
            } else {
                changed = pendingEdits.filter { $0.profileID == scope.id && $0.kind == .binding }
                    .compactMap { $0.trigger.flatMap(PresetEditTarget.init) }
            }
            var seen: Set<PresetEditTarget> = []
            return changed.filter { seen.insert($0).inserted }
        }

        private func modifierReplacementCandidate(in scope: Planner.Scope) -> (target: PresetEditTarget, shortcut: Shortcut)? {
            let staged = stagedTargets(scope)
            let named = namedInputs.mentionedControls
            let target = named.isEmpty ? staged.only : named.only
            guard let target, staged.contains(target), case .control(let control) = target,
                  case .shortcut(let shortcut) = settings.action(for: control, profileID: scope.id) else { return nil }
            let references = Self.mentionedModifiers(AssistantRequestSyntax.unquotedText(latest), using: keyboard)
            guard references.nonzeroBitCount >= 2, (references & shortcut.modifiers) != 0,
                  facts.literalKeys.allSatisfy({ value in
                    guard let key = keyboard.parse(DialRequestGrounding.localizedChord(value)) else { return false }
                    return key.keyCode == shortcut.keyCode && key.modifiers == 0
                  }) else { return nil }
            return (target, shortcut)
        }

        private func resolveFollowUp(_ interpreted: Intent, scope: Planner.Scope,
                                     savedProfiles: [Planner.Scope]) async throws -> DialIntelligencePlan? {
            guard !facts.negatesRequestedEdit, creation == nil, !namesForeignScope(scope, among: savedProfiles) else { return nil }
            let staged = modifierReplacementCandidate(in: scope)
            let target = namedInputs.mentionedControls.only ?? (interpreted.origin == .focus ? focus : nil)
            let numberedOption = AssistantRequestSyntax.shortcutChoice(latest)?.option
            let interpretedReference = interpreted.priorText.map { Self.contains($0, in: latest) } == true
            let mayUsePrior = !previous.isEmpty && scope.bundleID != nil && target != nil
                && (!facts.hasLiteralKey || numberedOption != nil) && (quotedMenuTitles.isEmpty || interpretedReference)
                && [.bind, .revise, .clarify, .lookup, .overview, .unchanged].contains(interpreted.effect)
            guard staged != nil || mayUsePrior else { return nil }

            var effects: [FollowUp.Effect] = [.none]
            if staged != nil { effects.append(.modifierOnly) }
            if mayUsePrior { effects.append(.priorShortcut) }
            let request = Request(role: .followUp, latest: latest, context: context([scope], records: []), history: history,
                                  profile: scope.token, followUpEffects: effects)
            guard case .followUp(let selection) = try await ask(request) else { throw IntelligenceDraftError.invalidResponse }
            guard selection.effect != .none else { return nil }
            guard let reference = selection.reference, Self.contains(reference, in: latest) else {
                throw Rejection(selection.effect == .modifierOnly ? .missingAction : .unverifiedShortcut)
            }

            let binding: Binding
            let groundedIntent: Intent
            let records: [Record]
            switch selection.effect {
            case .modifierOnly:
                guard let staged, let from = selection.fromModifier, let to = selection.toModifier,
                      let chord = replacementChord(staged.shortcut, from: from, to: to, in: reference)
                else { throw Rejection(.missingAction) }
                let control = Planner.identifier(for: staged.target)
                let origin: Origin = namedInputs.mentionedControls.isEmpty ? .staged : .explicit
                binding = .init(control: control, targetText: reference, origin: origin,
                                action: "stagedShortcut", value: chord, actionText: reference)
                groundedIntent = .init(effect: .revise, profile: scope.token, control: control, origin: origin,
                                       language: interpreted.language)
                records = []
            case .priorShortcut:
                guard mayUsePrior, let target, let bundle = scope.bundleID,
                      let index = selection.option ?? (previous.count == 1 ? 1 : nil),
                      numberedOption == nil || numberedOption == index else { throw Rejection(.unverifiedShortcut) }
                let advertised = reference.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
                guard advertised.isEmpty || advertised == [index] else { throw Rejection(.ambiguousShortcut) }
                let record = try await verifyPriorShortcut(index: index, bundle: bundle)
                let control = Planner.identifier(for: target)
                let origin: Origin = namedInputs.mentionedControls.isEmpty ? .focus : .explicit
                binding = .init(control: control, targetText: interpreted.controlText, origin: origin,
                                action: "priorShortcut", actionText: reference, record: record.id)
                groundedIntent = .init(effect: .bind, profile: scope.token, control: control, origin: origin,
                                       option: index, priorText: reference, language: interpreted.language)
                records = [record]
            case .none:
                return nil
            }

            intent = groundedIntent
            groundedFollowUp = binding
            return try await draft(groundedIntent, scope: scope, grounded: binding, verifiedRecords: records)
        }

        private func replacementChord(_ shortcut: Shortcut, from: String, to: String, in evidence: String) -> String? {
            guard Self.contains(from, in: evidence), Self.contains(to, in: evidence),
                  let old = keyboard.parse(DialRequestGrounding.localizedChord(from + "+F1")),
                  let new = keyboard.parse(DialRequestGrounding.localizedChord(to + "+F1")),
                  old.modifiers.nonzeroBitCount == 1, new.modifiers.nonzeroBitCount == 1,
                  old.modifiers != new.modifiers, shortcut.modifiers & old.modifiers != 0,
                  shortcut.modifiers & new.modifiers == 0 else { return nil }
            let modifiers = (shortcut.modifiers & ~old.modifiers) | new.modifiers
            let chord = KeyboardModifiers(rawValue: modifiers).label + shortcut.keyName
            guard let parsed = keyboard.parse(chord), parsed.keyCode == shortcut.keyCode, parsed.modifiers == modifiers else { return nil }
            return chord
        }

        private func draft(_ intent: Intent, scope: Planner.Scope, grounded: Binding? = nil,
                           verifiedRecords: [Record]? = nil) async throws -> DialIntelligencePlan {
            let role: Role = switch intent.effect {
            case .transfer, .revise: .revision
            case .renameProfile, .duplicateProfile: .profile
            case .layout: .layout
            default: .binding
            }
            if role == .layout && (facts.hasLiteralKey || !namedInputs.mentionedControls.isEmpty) {
                throw Rejection(.missingAction)
            }
            let records = if let verifiedRecords { verifiedRecords } else { try await bindingRecords(intent, scope: scope) }
            if [.bind, .revise].contains(intent.effect),
               Set(records.map { Self.title($0.match.command) }).count == 1, Self.distinctKeys(records).count > 1 {
                return clarify(.ambiguousShortcut, records: Array(records.prefix(6).map(\.match)), route: .lookup)
            }
            var input = Request(role: role, latest: latest, context: context([scope], records: records), history: history,
                                intent: intent, profile: scope.token, records: records.map(\.id))
            await activity?(.init(role == .revision ? .revising : .planning))
            let proposed: Draft
            if let binding = grounded ?? explicitBinding(intent, scope: scope, records: records) {
                proposed = .init(bindings: [binding])
                emit(role.rawValue, "completed", [binding.control] + [binding.record].compactMap { $0 })
            } else {
                guard case .draft(let generated) = try await ask(input) else { throw IntelligenceDraftError.invalidResponse }
                proposed = generated
            }
            do {
                let result = try await verify(proposed, intent: intent, scope: scope, records: records)
                return publish(result)
            } catch let failure as Rejection {
                guard groundedFollowUp == nil else { throw failure }
                input.role = .repair
                input.issue = failure.reason
                input.delta = failure.delta
                await activity?(.init(.revising))
                guard case .draft(let repaired) = try await ask(input) else { throw IntelligenceDraftError.invalidResponse }
                let result = try await verify(repaired, intent: intent, scope: scope, records: records)
                return publish(result)
            }
        }

        private struct Prepared {
            let proposal: PresetEditProposal
            let transfers: [PhysicalBindingTransfer]
            let delta: [PreparedPresetEdit.TurnDelta]
        }

        private func prepare(_ operations: [PresetEditOperation], transfers: [PhysicalBindingTransfer]) throws -> Prepared {
            try Task.checkCancellation()
            emit("validation", "started")
            try checkKeyboard()
            guard Planner.reservedBindingReply(operations, settings: settings, trace: nil) == nil else {
                emit("validation", "rejected", [Planner.ClarificationReason.incompatibleControl.rawValue])
                throw Rejection(.incompatibleControl)
            }
            let proposal = PresetEditProposal(operations: operations)
            do {
                let edit = try PreparedPresetEdit(proposal, current: pending?.before ?? settings, verifiedShortcuts: true,
                                                  revising: pending, physicalTransfers: transfers, allowReversion: true)
                emit("validation", "completed", edit.turnDelta.map(\.target))
                return .init(proposal: proposal, transfers: transfers, delta: edit.turnDelta)
            } catch PresetEditTransactionError.changedMappings {
                throw PresetEditTransactionError.changedMappings
            } catch {
                emit("validation", "rejected", [Planner.ClarificationReason.incompatibleControl.rawValue])
                throw Rejection(.incompatibleControl)
            }
        }

        private func verify(_ draft: Draft, intent: Intent, scope: Planner.Scope, records: [Record]) async throws -> Prepared {
            let operations: [PresetEditOperation]
            let transfers: [PhysicalBindingTransfer]
            do {
                (operations, transfers) = try compile(draft, intent: intent, scope: scope, records: records)
            } catch let failure as Rejection {
                emit("validation", "rejected", [failure.reason.rawValue])
                throw failure
            }
            let prepared = try prepare(operations, transfers: transfers)
            for row in prepared.delta where row.optionsChanged && transfers.isEmpty {
                guard operations.contains(where: {
                    $0.profileID == row.profileID && $0.trigger == row.target && ($0.repeats != nil || $0.note != nil)
                }) else {
                    emit("validation", "rejected", [Planner.ClarificationReason.missingAction.rawValue])
                    throw Rejection(.missingAction)
                }
            }
            await progress?(.reviewing)
            await activity?(.init(.checkingBindings))
            await activity?(.init(.reviewing))
            let input = Request(role: .review, latest: latest, context: context([scope], records: records), history: history,
                                profile: scope.token, records: records.map(\.id), scopeResolved: profiles.only != nil,
                                delta: prepared.delta)
            guard case .review(let review) = try await ask(input) else { throw IntelligenceDraftError.invalidResponse }
            guard review.decision == .accept, review.issue == nil else {
                emit("review", "rejected", [review.issue?.rawValue ?? Planner.ClarificationReason.missingAction.rawValue])
                if review.decision == .clarify { throw UnresolvedReview(reason: review.issue ?? .missingAction) }
                throw Rejection(review.issue ?? .missingAction, delta: prepared.delta)
            }
            try checkKeyboard()
            return prepared
        }

        private func publish(_ plan: Prepared) -> DialIntelligencePlan {
            trace?(.route(plan.transfers.isEmpty ? .draft : .transfer))
            emit("publish", "completed", plan.delta.map(\.target))
            return plan.transfers.isEmpty ? .proposal(plan.proposal) : .transfer(plan.proposal, plan.transfers)
        }

        private func compile(_ draft: Draft, intent: Intent, scope: Planner.Scope, records: [Record]) throws
            -> ([PresetEditOperation], [PhysicalBindingTransfer]) {
            let bindings = draft.bindings ?? []
            let proposedTransfers = draft.transfers ?? []
            let prior = stagedTargets(scope)
            var operations = creation.map { [$0] } ?? []
            if let missing = draft.missing { throw Rejection(missing) }
            guard bindings.count <= 18, proposedTransfers.count <= 8 else { throw Rejection(.missingAction) }
            if intent.effect == .renameProfile || intent.effect == .duplicateProfile {
                guard creation == nil, bindings.isEmpty, proposedTransfers.isEmpty,
                      let identity = draft.identity, identity.profile == scope.token,
                      intent.name == identity.name, exactProfileName(identity.name),
                      namedInputs.mentionedControls.allSatisfy({ isProtected($0, intent: intent) }),
                      !facts.hasLiteralKey else { throw Rejection(.missingAction) }
                let duplicate = intent.effect == .duplicateProfile
                operations.append(.init(kind: duplicate ? .duplicateProfile : .renameProfile, profileID: scope.id,
                                        name: identity.name, newProfileID: duplicate ? UUID() : nil))
                return (operations, [])
            }
            guard draft.identity == nil else { throw Rejection(.missingAction) }
            if intent.effect == .transfer {
                guard !facts.hasLiteralKey, bindings.isEmpty, !proposedTransfers.isEmpty, let kind = intent.transfer
                else { throw Rejection(.missingAction) }
                let transfers: [PhysicalBindingTransfer] = try proposedTransfers.map { transfer in
                    guard transfer.kind == kind, (facts.transferIntent == nil || facts.transferIntent == kind),
                          case .control(let source) = try transferControl(transfer.source, evidence: transfer.sourceText, scope: scope),
                          case .control(let destination) = try transferControl(transfer.destination, evidence: transfer.destinationText, scope: scope),
                          source != destination, !isProtected(.control(destination), intent: intent),
                          kind == .copy || !isProtected(.control(source), intent: intent),
                          transfer.restoreSource != true || (kind == .move && prior.contains(.control(source)))
                    else { throw Rejection(.missingControl) }
                    return .init(kind: kind, profileID: scope.id, source: source, destination: destination,
                                 restoresSource: transfer.restoreSource == true)
                }
                return (operations, transfers)
            }
            guard proposedTransfers.isEmpty, !bindings.isEmpty,
                  bindings.count == 1 || intent.effect == .layout || explicitMultipleTargets(intent)
            else { throw Rejection(.missingControl) }
            let known = Set(namedInputs.mentionedControls.filter { !isProtected($0, intent: intent) })
            for binding in bindings {
                let target = try resolveControl(binding, intent: intent, staged: prior)
                guard !isProtected(target, intent: intent), target != .activation || binding.action == "trigger" else {
                    throw Rejection(.incompatibleControl)
                }
                if intent.effect != .layout, bindings.count == 1, let selected = intent.control,
                   !agreesWithIntent(target, selected: selected) {
                    throw Rejection(.missingControl)
                }
                if bindings.count == 1, known.count > 1, !known.isSubset(of: components(of: target)), !facts.literalKeys.isEmpty {
                    throw Rejection(.missingControl)
                }
                operations.append(try operation(binding, target: target, intent: intent, scope: scope, records: records, staged: prior))
            }
            return (operations, [])
        }

        private func exactProfileName(_ name: String) -> Bool {
            guard !name.isEmpty, name.count <= 160, name != latest.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
            if quotedPayload(name) { return true }
            // An unquoted name can occupy a short, separate span of the request.
            // Request sentences are never profile names unless explicitly quoted as such.
            return name.split(whereSeparator: \.isWhitespace).count < latest.split(whereSeparator: \.isWhitespace).count
                && !name.contains(where: { ".?!\n".contains($0) }) && Self.contains(name, in: latest)
                && DialRequestGrounding(request: name, focus: nil, keyboard: keyboard).mentionedControls.isEmpty
        }

        private func agreesWithIntent(_ target: PresetEditTarget, selected: String) -> Bool {
            guard let selected = PresetEditTarget(selected) else { return false }
            if target == selected { return true }
            // A specialist can complete a compound input from its explicitly named components.
            let members = components(of: target)
            return members.count > 1 && members.contains(selected) && members == Set(namedInputs.mentionedControls)
        }

        private func explicitMultipleTargets(_ intent: Intent) -> Bool {
            Set(namedInputs.mentionedControls.filter { !isProtected($0, intent: intent) }).count > 1
                && Set(facts.literalKeys).count > 1
        }

        private func operation(
            _ proposed: Binding, target: PresetEditTarget, intent: Intent, scope: Planner.Scope, records: [Record],
            staged: [PresetEditTarget]
        ) throws -> PresetEditOperation {
            var operation = PresetEditOperation(kind: .binding, profileID: scope.id, trigger: Planner.identifier(for: target),
                                                action: proposed.action)
            let actionEvidence = proposed.actionText.flatMap { Self.contains($0, in: latest) ? $0 : nil }
            guard proposed.actionText == nil || actionEvidence != nil else { throw Rejection(.missingAction) }
            if let groundedFollowUp {
                guard proposed.control == groundedFollowUp.control, proposed.action == groundedFollowUp.action,
                      proposed.value == groundedFollowUp.value, proposed.record == groundedFollowUp.record,
                      proposed.origin == groundedFollowUp.origin, proposed.actionText == groundedFollowUp.actionText,
                      proposed.note == nil, proposed.repeats == nil else { throw Rejection(.missingAction) }
            }
            if intent.effect == .clear {
                guard proposed.action == "none", proposed.value == nil, proposed.note == nil,
                      proposed.repeats == nil, proposed.record == nil, !facts.hasLiteralKey, actionEvidence != nil else {
                    throw Rejection(.missingAction)
                }
            } else if proposed.action == "none" {
                throw Rejection(.missingAction)
            }

            if facts.hasLiteralKey && groundedFollowUp == nil && !["shortcut", "keep"].contains(proposed.action) {
                throw Rejection(.missingAction)
            }

            switch proposed.action {
            case "none":
                break
            case "keep":
                guard intent.effect == .revise, proposed.value == nil, proposed.record == nil,
                      proposed.note != nil || proposed.repeats != nil else { throw Rejection(.missingAction) }
                if facts.hasLiteralKey {
                    guard case .control(let control) = target,
                          case .shortcut(let prior) = settings.action(for: control, profileID: scope.id),
                          facts.literalKeys.allSatisfy({ keyboard.parse($0).map {
                              $0.keyCode == prior.keyCode && ($0.modifiers == 0 || $0.modifiers == prior.modifiers)
                          } == true }) else { throw Rejection(.missingAction) }
                }
            case "shortcut":
                if let chord = facts.shortcut(proposed.value.map(DialRequestGrounding.localizedChord), evidence: actionEvidence) {
                    operation.value = chord
                } else if !facts.hasLiteralKey, let value = proposed.value, let actionEvidence,
                          !DialRequestGrounding.isUnmarkedLetterChord(actionEvidence)
                            || quotedPayload(actionEvidence) || actionEvidence.last?.isUppercase == true,
                          Self.containsWholeChord(actionEvidence, in: latest),
                          let key = keyboard.parse(DialRequestGrounding.localizedChord(actionEvidence)),
                          let normalized = keyboard.parse(DialRequestGrounding.localizedChord(value)), Self.sameKey(key, normalized) {
                    operation.value = DialRequestGrounding.localizedChord(actionEvidence)
                } else {
                    throw Rejection(.missingAction)
                }
            case "stagedShortcut":
                guard groundedFollowUp?.action == "stagedShortcut", intent.effect == .revise, staged.contains(target),
                      case .control(let control) = target,
                      case .shortcut(let previousKey) = settings.action(for: control, profileID: scope.id),
                      let value = proposed.value,
                      let key = keyboard.parse(DialRequestGrounding.localizedChord(value)), key.keyCode == previousKey.keyCode,
                      facts.literalKeys.allSatisfy({ keyboard.parse($0).map { $0.keyCode == previousKey.keyCode && $0.modifiers == 0 } == true }) else {
                    throw Rejection(.missingAction)
                }
                operation.action = "shortcut"
                operation.value = DialRequestGrounding.localizedChord(value)
            case "appCommand", "priorShortcut":
                guard let id = proposed.record, let entry = records.first(where: { $0.id == id }),
                      (proposed.action == "priorShortcut") == id.hasPrefix("prior"),
                      proposed.value == nil || proposed.value == id else { throw Rejection(.unverifiedShortcut) }
                let choices = records.filter { row in
                    if id.hasPrefix("prior") { return row.id.hasPrefix("prior") }
                    return Self.title(row.match.command) == Self.title(entry.match.command)
                }
                if intent.effect != .layout, Self.distinctKeys(choices).count > 1 {
                    throw Rejection(.ambiguousShortcut)
                }
                operation.action = "shortcut"
                operation.matchedShortcut = entry.match
            case "text":
                guard let text = proposed.value, !text.isEmpty, latest.contains(text), actionEvidence != nil,
                      quotedPayload(text) || (actionEvidence?.contains(text) ?? false) else {
                    throw Rejection(.missingAction)
                }
                operation.value = text
            case "trigger":
                guard target == .activation, let value = proposed.value, let actionEvidence,
                      let trigger = VirtualShuttleTrigger(rawValue: value),
                      Self.contains(trigger.title, in: latest) || Self.contains(value, in: actionEvidence)
                else { throw Rejection(.missingAction) }
                operation.value = value
            case "openApp", "openWebsite", "macro", "switchProfile":
                guard let value = proposed.value, let actionEvidence,
                      Self.contains(value, in: actionEvidence) || effectfulReference(value, action: proposed.action, evidence: actionEvidence)
                else { throw Rejection(.missingAction) }
                operation.value = value
            case "scroll", "smoothScroll", "mouse", "media", "system", "modifierHold":
                guard let value = proposed.value, !value.isEmpty, actionEvidence != nil else { throw Rejection(.missingAction) }
                operation.value = value
            default:
                throw Rejection(.missingAction)
            }

            if let note = proposed.note {
                guard facts.note(note) == note || (
                    !note.isEmpty && quotedPayload(note) && proposed.noteText.map {
                        latest.contains($0) && $0.contains(note) && $0 != note && $0 != actionEvidence
                    } == true
                ) else { throw Rejection(.missingAction) }
                operation.note = note
            }
            if let repeats = proposed.repeats {
                guard let evidence = proposed.repeatText, Self.contains(evidence, in: latest),
                      evidence != proposed.actionText else { throw Rejection(.missingAction) }
                operation.repeats = repeats
            }
            return operation
        }

        private func effectfulReference(_ value: String, action: String, evidence: String) -> Bool {
            if action == "openApp" {
                return profiles.contains { scope in
                    scope.bundleID == value && settings.profile(withID: scope.id)?.application.map {
                        Self.contains($0.name, in: evidence)
                    } == true
                }
            }
            if action == "macro" {
                return settings.macros?.contains { $0.id == value && Self.contains($0.name, in: evidence) } == true
            }
            if action == "switchProfile" {
                return settings.profile(withID: value).map { Self.contains($0.name, in: evidence) } == true
            }
            return false
        }

        private func quotedPayload(_ value: String?) -> Bool {
            guard let value else { return false }
            return AssistantRequestSyntax.quotedRanges(in: latest).contains { range in
                String(latest[range].dropFirst().dropLast()) == value
            }
        }

        private func components(of target: PresetEditTarget) -> Set<PresetEditTarget> {
            switch target {
            case .gesture(let control, let gesture):
                let jog: D100HControl? = switch gesture {
                case .clockwise: .clockwise
                case .counterclockwise: .counterclockwise
                default: nil
                }
                return Set(([control] + [jog].compactMap { $0 }).map(PresetEditTarget.control))
            case .combination(let combination):
                return Set((Array(combination.buttons) + [combination.dial].compactMap { $0 }).map(PresetEditTarget.control))
            default:
                return [target]
            }
        }

        private func isProtected(_ target: PresetEditTarget, intent: Intent) -> Bool {
            facts.protectedTargets.contains(target) || intent.preservedControls?.contains(Planner.identifier(for: target)) == true
        }

        private func resolveControl(_ binding: Binding, intent: Intent, staged: [PresetEditTarget]) throws -> PresetEditTarget {
            guard let target = PresetEditTarget(binding.control) else { throw Rejection(.missingControl) }
            switch binding.origin ?? intent.origin ?? .explicit {
            case .focus:
                guard target == focus, namedInputs.mentionedControls.isEmpty,
                      Self.contains(binding.targetText ?? intent.controlText ?? "", in: latest)
                else { throw Rejection(.missingControl) }
            case .staged:
                guard staged.only == target && intent.effect == .revise, namedInputs.mentionedControls.isEmpty,
                      Self.contains(binding.targetText ?? intent.controlText ?? "", in: latest)
                else { throw Rejection(.missingControl) }
            case .explicit:
                if intent.effect == .layout {
                    guard case .control(let button) = target, button.supportsHold else { throw Rejection(.incompatibleControl) }
                    return target
                }
                let evidence = binding.targetText ?? intent.controlText
                if let evidence, !Self.contains(evidence, in: latest) { throw Rejection(.missingControl) }
                let expected = components(of: target)
                if expected.count > 1 {
                    guard expected.isSubset(of: Set(namedInputs.mentionedControls)) else { throw Rejection(.missingControl) }
                    return target
                }
                if namedInputs.control(target) != nil { return target }
                guard let evidence else { throw Rejection(.missingControl) }
                let fromSpan = DialRequestGrounding(request: evidence, focus: nil, keyboard: keyboard).mentionedControls
                if !fromSpan.isEmpty && !Set(fromSpan).isSubset(of: expected) { throw Rejection(.missingControl) }
                let literal = Set(namedInputs.mentionedControls.filter { !isProtected($0, intent: intent) })
                guard literal.isEmpty || !literal.isDisjoint(with: expected) else { throw Rejection(.missingControl) }
            }
            return target
        }

        private func transferControl(_ identifier: String, evidence: String?, scope: Planner.Scope) throws -> PresetEditTarget {
            guard let target = PresetEditTarget(identifier), case .control = target else { throw Rejection(.missingControl) }
            guard let evidence, Self.contains(evidence, in: latest) else { throw Rejection(.missingControl) }
            let span = DialRequestGrounding(request: evidence, focus: nil, keyboard: keyboard)
            if let exact = span.explicitPhysicalControl {
                guard exact == target else { throw Rejection(.missingControl) }
                return target
            }
            let matches = D100HControl.allCases.filter { control in
                let action = settings.action(for: control, profileID: scope.id)
                let note = settings.options(for: control, profileID: scope.id).note
                let caption = note.isEmpty ? settings.actionTitle(for: action) : note
                return settings.isActionAssigned(action) && Self.title(caption) == Self.title(evidence)
            }
            if !matches.isEmpty {
                guard let only = matches.only, .control(only) == target else { throw Rejection(.missingControl) }
            } else {
                // A longer verbatim reference can still contain exactly one identifiable input.
                guard span.mentionedControls.only == target else { throw Rejection(.missingControl) }
            }
            return target
        }

        // The read-only sources are scoped by Swift. Models see IDs for records from these tools, never raw access.
        private func menu(_ bundleID: String) async throws -> DriverResponse {
            guard AppShortcutLookup.isValidBundleID(bundleID) else { throw Rejection(.missingApp) }
            if let response = menus[bundleID] { return response }
            try Task.checkCancellation()
            await progress?(.lookingUpShortcuts)
            await activity?(.init(.readingMenus))
            var response = await sources.menu(bundleID)
            try Task.checkCancellation()
            try checkKeyboard()
            response.appMenuShortcuts = response.appMenuShortcuts?.map { stamp($0, bundleID) }
            menus[bundleID] = response
            emit("shortcut", "completed", [bundleID, "liveMenu"])
            return response
        }

        private func help(_ bundleID: String, title: String?) async throws -> [AppShortcutMatch] {
            try Task.checkCancellation()
            if let title {
                guard AppShortcutLookup.isValidQuery(title) else { return [] }
                if let cached = documents[bundleID]?[title] { return cached }
                await activity?(.init(.readingHelp))
                let matches = await sources.documentation(bundleID, title)
                try Task.checkCancellation()
                try checkKeyboard()
                let verified = matches.filter { Self.title($0.command) == Self.title(title) }.map { stamp($0, bundleID) }
                documents[bundleID, default: [:]][title] = verified
                emit("shortcut", "completed", [bundleID, "bundledHelp"])
                return verified
            }
            if let cached = catalogs[bundleID] { return cached }
            await activity?(.init(.readingHelp))
            let matches = await sources.catalog(bundleID).map { stamp($0, bundleID) }
            try Task.checkCancellation()
            try checkKeyboard()
            catalogs[bundleID] = matches
            emit("shortcut", "completed", [bundleID, "bundledHelp"])
            return matches
        }

        private func sourceRecords(_ bundle: String, named evidence: String?, broad: Bool) async throws -> [Record] {
            let live = try await menu(bundle).appMenuShortcuts ?? []
            let quoted = quotedMenuTitles
            if !broad, !quoted.isEmpty {
                guard quoted.count <= 4 else { throw Rejection(.unverifiedShortcut) }
                var matches: [AppShortcutMatch] = []
                for title in quoted {
                    let actual = live.filter { Self.menuTitle($0, matches: title) }
                    if !actual.isEmpty {
                        matches += actual
                    } else {
                        let documented = try await help(bundle, title: title)
                        if !documented.isEmpty {
                            matches += documented
                        } else {
                            matches += try await help(bundle, title: nil).filter { Self.menuTitle($0, matches: title) }
                        }
                    }
                }
                return numbered(menuPathMatches(matches))
            }
            let menuExact = menuPathMatches(exactTitles(live))
            if !broad, !menuExact.isEmpty { return numbered(menuExact) }
            let documented: [AppShortcutMatch] = if let evidence, !broad { try await help(bundle, title: evidence) } else { [] }
            let catalog = documented.isEmpty ? try await help(bundle, title: nil) : documented
            let exact = menuPathMatches(exactTitles(catalog))
            if !broad, !exact.isEmpty { return numbered(exact) }
            let available = live + catalog
            let suggestions = AppShortcutLookup.suggestions(from: available, terms: [evidence ?? latest]).prefix(16)
            return numbered(suggestions.flatMap { item in available.filter { Self.title($0.command) == Self.title(item.command) } })
        }

        private var quotedMenuTitles: [String] {
            AssistantRequestSyntax.quotedRanges(in: latest).map { range in
                String(latest[range].dropFirst().dropLast())
            }
        }

        private static func menuTitle(_ match: AppShortcutMatch, matches title: String) -> Bool {
            Self.title(match.command) == Self.title(title)
                || Self.title(((match.menuPath ?? []) + [match.command]).joined(separator: " ")) == Self.title(title)
        }

        private func menuPathMatches(_ records: [AppShortcutMatch]) -> [AppShortcutMatch] {
            // Menu names come from the verified app data, in the app's display language.
            // A path mentioned independently of the command narrows its same-title alternatives.
            let unquoted = Self.title(AssistantRequestSyntax.unquotedText(latest))
            return records.filter { record in
                let command = Self.title(record.command)
                let alternatives = records.filter { Self.title($0.command) == command }
                guard alternatives.count > 1 else { return true }
                let commandSpans = Self.phraseRanges(command, in: unquoted)
                let otherQuotes = quotedMenuTitles.map { Self.title($0) }.filter { $0 != command }
                @MainActor func depth(_ match: AppShortcutMatch) -> Int {
                    let path = (match.menuPath ?? []).map { Self.title($0) }
                    return path.filter { component in
                        otherQuotes.contains(component) || Self.phraseRanges(component, in: unquoted).contains { hit in
                            !commandSpans.contains { $0.overlaps(hit) }
                        }
                    }.count
                }
                return depth(record) == alternatives.map(depth).max()
            }
        }

        private func exactTitles(_ records: [AppShortcutMatch]) -> [AppShortcutMatch] {
            let requested = quotedMenuTitles.filter { quotedTitle in records.contains { Self.menuTitle($0, matches: quotedTitle) } }
            if !requested.isEmpty {
                return records.filter { record in requested.contains { Self.menuTitle(record, matches: $0) } }
            }
            let instruction = Self.title(latest)
            let spans = records.flatMap { record in
                let name = Self.title(record.command)
                return Self.phraseRanges(name, in: instruction).map { (record, $0) }
            }
            return records.filter { record in
                spans.contains { active in
                    active.0 == record && !spans.contains { other in
                        other.1 != active.1 && other.1.lowerBound <= active.1.lowerBound && other.1.upperBound >= active.1.upperBound
                    }
                }
            }
        }

        private func numbered(_ matches: [AppShortcutMatch]) -> [Record] {
            var unique: [AppShortcutMatch] = []
            for match in matches where !unique.contains(match) { unique.append(match) }
            return unique.prefix(20).enumerated().map { Record(id: "s\($0.offset + 1)", match: $0.element) }
        }

        private func menuIndex(_ records: [AppShortcutMatch]) -> [Record] {
            let matches = exactTitles(records) + AppShortcutLookup.suggestions(from: records, terms: [latest])
            return Array(numbered(matches).prefix(14))
        }

        private func bindingRecords(_ intent: Intent, scope: Planner.Scope) async throws -> [Record] {
            guard [.bind, .revise, .layout].contains(intent.effect), !facts.hasLiteralKey else { return [] }
            if scope.id == nil, let evidence = quotedMenuTitles.only ?? intent.commandText,
               Self.contains(evidence, in: latest), intent.applicationText == nil {
                let matches = StandardMacOSShortcuts.matches(layout: layout)
                let exact = matches.filter { StandardMacOSShortcuts.isTitle(evidence, of: $0) }
                if !exact.isEmpty { return numbered(exact) }
                if quotedMenuTitles.only == nil, let title = intent.standardCommand {
                    return numbered(matches.filter { StandardMacOSShortcuts.isTitle(title, of: $0) })
                }
            }
            guard let bundle = scope.bundleID else { return [] }
            if let evidence = quotedMenuTitles.only ?? intent.commandText?.trimmingCharacters(in: .whitespacesAndNewlines),
               !evidence.isEmpty {
                guard Self.contains(evidence, in: latest) else { throw Rejection(.unverifiedShortcut) }
                let available = try await sourceRecords(bundle, named: evidence, broad: intent.effect == .layout)
                let exact = exactTitles(available.map(\.match))
                if exact.isEmpty { return available }
                return available.filter { exact.contains($0.match) }
            }
            if intent.effect == .layout { return try await sourceRecords(bundle, named: nil, broad: true) }
            if intent.option != nil || intent.priorText.map({ Self.contains($0, in: latest) }) == true {
                throw Rejection(previous.count > 1 && intent.option == nil ? .ambiguousShortcut : .unverifiedShortcut)
            }
            let live = try await menu(bundle).appMenuShortcuts ?? []
            let titles = exactTitles(live)
            return titles.isEmpty ? [] : numbered(titles)
        }

        private func verifyPriorShortcut(index: Int, bundle: String) async throws -> Record {
            guard index > 0, index <= previous.count else { throw Rejection(.unverifiedShortcut) }
            let historic = previous[index - 1]
            guard historic.bundleIdentifier.map({ $0.caseInsensitiveCompare(bundle) == .orderedSame }) != false,
                  historic.keyboardInputSourceID.map({ $0 == inputSourceID }) != false
            else { throw Rejection(.unverifiedShortcut) }
            let current = if historic.source.kind == .liveMenu {
                try await menu(bundle).appMenuShortcuts ?? []
            } else {
                try await help(bundle, title: historic.command)
            }
            guard let verified = current.first(where: { Self.sameSourceRecord(historic, $0) }) else {
                throw Rejection(.unverifiedShortcut)
            }
            return .init(id: "prior\(index)", match: verified)
        }

        private func lookup(_ intent: Intent, scopes: [Planner.Scope]) async throws -> DialIntelligencePlan {
            guard let bundle = uniqueBundle(scopes) else {
                return clarify(scopes.contains(where: { $0.bundleID != nil }) ? .missingProfile : .missingApp, route: .lookup)
            }
            let evidence = quotedMenuTitles.only ?? intent.commandText.flatMap { Self.contains($0, in: latest) ? $0 : nil }
            if let name = intent.applicationText, Self.contains(name, in: latest),
               !quotedMenuTitles.contains(where: { Self.title($0) == Self.title(name) }) {
                let knownApps = [bundle] + scopes.compactMap { settings.profile(withID: $0.id)?.application?.name }
                guard knownApps.contains(where: { Self.contains($0, in: name) }) else {
                    return clarify(.missingApp, route: .lookup)
                }
            }
            if intent.effect == .lookup && evidence == nil { return clarify(.missingAction, route: .lookup) }
            let available = try await sourceRecords(bundle, named: evidence, broad: intent.effect == .overview)
            guard !available.isEmpty else { return clarify(.unverifiedShortcut, route: .lookup) }
            let exact = exactTitles(available.map(\.match))
            let results: [Record]
            if intent.effect == .lookup, quotedMenuTitles.count == 1, Set(exact.map { Self.title($0.command) }).count == 1 {
                results = available.filter { exact.contains($0.match) }
            } else {
                let input = Request(role: .shortcut, latest: latest, context: context(scopes, records: available),
                                    history: history, intent: intent, records: available.map(\.id))
                guard case .shortcut(let selection) = try await ask(input), !selection.records.isEmpty,
                      Set(selection.records).isSubset(of: Set(input.records)) else {
                    return clarify(.unverifiedShortcut, route: .lookup)
                }
                var selected = Set(selection.records)
                if intent.effect == .lookup, let first = available.first(where: { selected.contains($0.id) }) {
                    // Keep alternatives with the same title, so a model cannot silently choose among different keys.
                    selected.formUnion(available.filter { Self.title($0.match.command) == Self.title(first.match.command) }.map(\.id))
                }
                results = available.filter { selected.contains($0.id) }
                let audit = Request(role: .review, latest: latest, context: context(scopes, records: results),
                                    history: history, intent: intent, records: results.map(\.id))
                guard case .review(let decision) = try await ask(audit), decision.decision == .accept, decision.issue == nil else {
                    return clarify(.unverifiedShortcut, route: .lookup)
                }
            }
            let matches = Array(results.prefix(6).map(\.match))
            if intent.effect == .lookup && Self.distinctKeys(results).count > 1 {
                return clarify(.ambiguousShortcut, records: matches, route: .lookup)
            }
            trace?(.route(.lookup))
            emit("publish", "completed", results.map(\.id))
            return .reply("", matches)
        }

        private func uniqueBundle(_ scopes: [Planner.Scope]) -> String? { Set(scopes.compactMap(\.bundleID)).only }

        private func checkKeyboard() throws {
            guard inputSourceID == AppShortcutKeyboardLayout.currentInputSourceID(),
                  layout == AppShortcutKeyboardLayout.current() else {
                throw PresetEditTransactionError.changedMappings
            }
        }

        private func stamp(_ match: AppShortcutMatch, _ bundle: String) -> AppShortcutMatch {
            var record = match
            record.bundleIdentifier = bundle
            record.keyboardInputSourceID = inputSourceID
            return record
        }

        private static func explicitlySkipsShortcutLookup(_ request: String) -> Bool {
            let text = AssistantRequestSyntax.unquotedText(request).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.contains(#/(?i)^(?:bitte\s+)?(?:(?:suche|prüfe|prüfen)\s+(?:bitte\s+)?(?:nicht|keine)|(?:nicht|keine)\s+[\p{L}\s]+(?:suchen|prüfen))\b/#)
                && text.contains(#/(?i)\b(?:tastenkürzel|tastenkombination(?:en)?)\b/#)
                || text.contains(#/(?i)^(?:por favor,?\s+)?no\s+(?:busques|buscar|consultes|consultar|verifiques|verificar)\b/#)
                    && text.contains(#/(?i)\batajos?\b/#)
        }

        private static func sameSourceRecord(_ lhs: AppShortcutMatch, _ rhs: AppShortcutMatch) -> Bool {
            lhs.command == rhs.command && lhs.menuPath == rhs.menuPath && lhs.source == rhs.source && sameKey(lhs.shortcut, rhs.shortcut)
        }

        private static func sameKey(_ lhs: Shortcut, _ rhs: Shortcut) -> Bool {
            lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
        }

        private static func distinctKeys(_ values: [Record]) -> Set<String> {
            Set(values.map { "\($0.match.shortcut.keyCode):\($0.match.shortcut.modifiers)" })
        }

        private static func mentionedModifiers(_ evidence: String, using keyboard: DocumentedShortcutKeyboard) -> UInt64 {
            let canonical = DialRequestGrounding.localizedModifierNames(evidence)
            let words = canonical.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "⌘⌥⌃⇧")).inverted)
            return words.reduce(0) { modifiers, word in
                modifiers | (keyboard.parse(DialRequestGrounding.localizedChord(word + "+F1"))?.modifiers ?? 0)
            }
        }

        private static func title(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        }

        private static func contains(_ excerpt: String, in text: String) -> Bool {
            !phraseRanges(excerpt, in: text).isEmpty
        }

        private static func containsWholeChord(_ chord: String, in text: String) -> Bool {
            phraseRanges(chord, in: text).contains { range in
                let prior = text[..<range.lowerBound].last(where: { !$0.isWhitespace })
                let next = text[range.upperBound...].first(where: { !$0.isWhitespace })
                return prior.map { !"+–-⌘⌃⌥⇧".contains($0) } != false && next.map { !"+–-".contains($0) } != false
            }
        }

        private static func phraseRanges(_ excerpt: String, in text: String, matchCase: Bool = false) -> [Range<String.Index>] {
            let value = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return [] }
            var start = text.startIndex
            var references: [Range<String.Index>] = []
            let options: String.CompareOptions = matchCase ? [.widthInsensitive] : [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
            while let range = text.range(of: value, options: options,
                                         range: start..<text.endIndex) {
                let prior = text[..<range.lowerBound].last
                let next = text[range.upperBound...].first
                let leading = value.first.map { !$0.isLetter && !$0.isNumber } == true
                    || prior.map { !$0.isLetter && !$0.isNumber } != false
                let trailing = value.last.map { !$0.isLetter && !$0.isNumber } == true
                    || next.map { !$0.isLetter && !$0.isNumber } != false
                if leading && trailing { references.append(range) }
                start = range.upperBound
            }
            return references
        }
    }

    private struct UnresolvedReview: Error { let reason: Planner.ClarificationReason }

    private static func clarificationText(_ reason: Planner.ClarificationReason, language: String?) -> String {
        let language = language?.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return switch (reason, language) {
        case (.missingControl, "fr"): "Quelle commande dois-je modifier ?"
        case (.missingAction, "fr"): "Quelle action la commande doit-elle exécuter ?"
        case (.missingProfile, "fr"): "Quel profil dois-je utiliser ?"
        case (.missingApp, "fr"): "À quelle app dois-je associer le profil ?"
        case (.ambiguousShortcut, "fr"): "Lequel de ces raccourcis dois-je utiliser ?"
        case (.incompatibleControl, "fr"): "Cette commande n’accepte pas l’affectation demandée. Quelle commande dois-je utiliser ?"
        case (.unverifiedShortcut, "fr"): "Je n’ai pas pu vérifier ce raccourci. Quelles touches la commande doit-elle envoyer ?"
        case (.missingControl, "es"): "¿Qué control debo cambiar?"
        case (.missingAction, "es"): "¿Qué debe hacer el control?"
        case (.missingProfile, "es"): "¿Qué perfil debo usar?"
        case (.missingApp, "es"): "¿A qué aplicación debe estar vinculado el perfil?"
        case (.ambiguousShortcut, "es"): "¿Cuál de estos atajos debo usar?"
        case (.incompatibleControl, "es"): "Este control no admite esa asignación. ¿Qué control debo usar?"
        case (.unverifiedShortcut, "es"): "No he podido verificar el atajo. ¿Qué teclas debo usar?"
        case (.missingControl, "de"): "Welches Bedienelement soll ich ändern?"
        case (.missingAction, "de"): "Was soll das Bedienelement tun?"
        case (.missingProfile, "de"): "Welches Profil soll ich verwenden?"
        case (.missingApp, "de"): "Mit welcher App soll das Profil verknüpft sein?"
        case (.ambiguousShortcut, "de"): "Welches dieser Tastenkürzel soll ich verwenden?"
        case (.incompatibleControl, "de"): "Diese Belegung ist für das Bedienelement nicht möglich. Welches soll ich verwenden?"
        case (.unverifiedShortcut, "de"): "Das Tastenkürzel konnte nicht bestätigt werden. Welche Tasten soll ich verwenden?"
        case (.missingControl, _): String(localized: "Which control should I change?")
        case (.missingAction, _): String(localized: "What should the control do?")
        case (.missingProfile, _): String(localized: "Which profile should I use?")
        case (.missingApp, _): String(localized: "Select a profile linked to an application to look up its shortcuts.")
        case (.ambiguousShortcut, _): String(localized: "I found several shortcuts for that command. Which option should I use?")
        case (.incompatibleControl, _): String(localized: "This control can’t use the requested binding. Which control should I use?")
        case (.unverifiedShortcut, _): String(localized: "I couldn’t verify that shortcut. Which keys should the control send?")
        }
    }
}

private extension Collection {
    var only: Element? { count == 1 ? first : nil }
}

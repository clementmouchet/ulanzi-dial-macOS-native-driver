import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    static let windowIdentifier = NSUserInterfaceItemIdentifier("DialOSSSettings")
    private static let draftSidebarWidth: CGFloat = 290
    private static let sidebarDividerWidth: CGFloat = 8
    private static let sidebarRowPadding: CGFloat = 8
    private static let sidebarRowHeight: CGFloat = 30

    @ObservedObject var model: DialModel
    @Environment(\.layoutDirection) private var layoutDirection
    @ViewState private var sidebarDragOffset: CGFloat = 0
    @FocusState private var profileSidebarFocused: Bool
    @ViewState private var showMacros = false
    @ViewState private var settingsFileEntry: SettingsFilesView.EntryPoint?
    @ViewState private var showsDraftSidebar = true
    @ViewState private var draftSessions: [String?: AppleIntelligenceDraftView.Session] = [:]
    @ViewState private var pendingDrafts: [String?: PresetEditReview] = [:]
    @ViewState private var draftFocus: [String?: DiagramPreview.Entry.ID] = [:]
    @ViewState private var draftError: String?
    @ViewState private var showCombinations = false
    @ViewState private var profileSelection = ProfileSidebarSelection()
    @ViewState private var showsProfileSearch = false
    @ViewState private var profileSearch = ""
    @ViewState private var deleteProfileMonitor: Any?
    @ViewState private var control: D100HControl = .clockwise
    @ViewState private var virtualControl: VirtualShuttleControl?
    @ViewState private var transitionsExpanded = false
    @ViewState private var selectingProfileApp = false
    @ViewState private var rebindingProfile: String?
    @ViewState private var profileAppError = false
    @ViewState private var renameID: String?
    @ViewState private var renameText = ""

    init(model: DialModel) {
        self.model = model
    }

    #if DOCUMENTATION_SCREENSHOTS
    init(documentationModel: DialModel, profileID: String, selection: MappingSelection,
         session: AppleIntelligenceDraftView.Session? = nil, draft: PresetEditReview? = nil) {
        model = documentationModel
        _profileSelection = ViewState(wrappedValue: ProfileSidebarSelection(primaryID: profileID))
        switch selection {
        case .physical(let control): _control = ViewState(wrappedValue: control)
        case .shuttle(let control): _virtualControl = ViewState(wrappedValue: control)
        }
        _showsDraftSidebar = ViewState(wrappedValue: session != nil)
        if let session { _draftSessions = ViewState(wrappedValue: [profileID: session]) }
        if let draft { _pendingDrafts = ViewState(wrappedValue: [profileID: draft]) }
    }
    #endif

    private var profileID: String? { profileSelection.primaryID }
    private var profile: DialProfile? { model.mappings.profile(withID: profileID) }
    private var shuttleSettings: VirtualShuttleSettings { model.mappings.effectiveVirtualShuttle(profileID: profileID) }
    private var shuttleTrigger: VirtualShuttleTrigger { shuttleSettings.trigger }
    private var showsShuttleTrack: Bool { shuttleTrigger != .off }
    private var shuttlePreviewTarget: VirtualShuttlePreviewTarget? {
        guard model.mappingViewMode != .list else { return nil }
        return VirtualShuttlePreviewTarget(ownerPID: ProcessInfo.processInfo.processIdentifier, profileID: profileID)
    }
    private var liveShuttlePosition: Int? {
        model.showsVirtualShuttleActivity(for: profileID) ? model.virtualShuttlePosition : nil
    }
    private var liveShuttleMovement: VirtualShuttleControl? {
        model.showsVirtualShuttleActivity(for: profileID) ? model.virtualShuttleMovement : nil
    }
    private var liveShuttleTransitions: Set<VirtualShuttleControl> {
        model.showsVirtualShuttleActivity(for: profileID) ? model.virtualShuttleTransitions : []
    }
    private var mappedShuttleControls: Set<VirtualShuttleControl> {
        Set(shuttleSettings.bindings.compactMap { model.mappings.isActionAssigned($0.value.action) ? $0.key : nil })
    }
    private var mappingSelection: MappingSelection {
        if showsShuttleTrack, let virtualControl { return .shuttle(virtualControl) }
        return .physical(control)
    }

    private var controlSelection: Binding<MappingSelection> { Binding(get: { mappingSelection }, set: selectControl) }

    private func selectControl(_ item: MappingSelection) {
        switch item {
        case .physical(let item):
            control = item
            virtualControl = nil
        case .shuttle(let item):
            virtualControl = item
        }
    }

    private var visibleProfiles: [DialProfile] {
        let activeProfileID = model.activeProfileID
        return model.mappings.profiles
            .filter {
                !model.hidesMissingProfiles || $0.id == activeProfileID || $0.application == nil || $0.application?.location != nil
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private struct ProfileGroup: Identifiable {
        let id: String
        let profiles: [DialProfile]
    }

    private var profileGroups: [ProfileGroup] {
        let locale = Locale(identifier: "en_US_POSIX")
        let groups = Dictionary(grouping: visibleProfiles) { profile in
            let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
            guard let initial = name.uppercased().first, initial.isASCII, initial.isLetter else { return "#" }
            return String(initial)
        }
        let initials = groups.keys.filter { $0 != "#" }.sorted() + ["#"]
        return initials.compactMap { initial in
            groups[initial].map { ProfileGroup(id: initial, profiles: $0) }
        }
    }

    private var orderedProfileIDs: [String] { profileGroups.flatMap { $0.profiles.map(\.id) } }

    private var profileSearchQuery: String { profileSearch.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filteredProfileGroups: [ProfileGroup] {
        let query = profileSearchQuery
        guard !query.isEmpty else { return profileGroups }
        return profileGroups.compactMap { group in
            let matches = group.profiles.filter {
                $0.name.localizedStandardContains(query) || $0.application?.name.localizedStandardContains(query) == true
                    || $0.application?.id.localizedStandardContains(query) == true
            }
            return matches.isEmpty ? nil : ProfileGroup(id: group.id, profiles: matches)
        }
    }

    private var filteredProfileIDs: [String] { filteredProfileGroups.flatMap { $0.profiles.map(\.id) } }

    private var options: Binding<MappingOptions> {
        let profileID = profileID
        let control = control
        return Binding(
            get: { model.mappings.options(for: control, profileID: profileID) },
            set: { model.setOptions($0, control: control, profileID: profileID) }
        )
    }

    private var action: Binding<DialAction> {
        let profileID = profileID
        let control = control
        return Binding(
            get: { model.mappings.action(for: control, profileID: profileID) },
            set: { model.setAction($0, control: control, profileID: profileID) }
        )
    }

    private func gestureAction(_ gesture: ButtonGesture) -> Binding<DialAction> {
        let profileID = profileID
        let control = control
        return Binding(
            get: { model.mappings.gestureAction(for: gesture, control: control, profileID: profileID) },
            set: { model.setGestureAction($0, for: gesture, control: control, profileID: profileID) }
        )
    }

    private func hasGestureOverride(_ gesture: ButtonGesture) -> Bool {
        if profile?.inheritsGestures == false { return true }
        let gestures = profileID == nil ? model.mappings.fallbackGestures : profile?.gestures
        return gestures?[control]?[gesture] != nil
    }

    private var connected: Bool { model.status.connection == .connected }

    private var canOfferAccessibilitySetup: Bool {
        model.shouldOfferAccessibilitySetup && !model.showsAccessibilitySetup && !model.showsDriverSettings
            && !showMacros && settingsFileEntry == nil && !showCombinations
            && !selectingProfileApp && !profileAppError && draftError == nil && renameID == nil
    }

    private func offerAccessibilitySetupIfNeeded() {
        guard canOfferAccessibilitySetup else { return }
        DispatchQueue.main.async {
            guard canOfferAccessibilitySetup, NSApp.windows.contains(where: {
                $0.identifier == Self.windowIdentifier && $0.isVisible && $0.attachedSheet == nil
            }) else { return }
            model.presentAccessibilitySetup()
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let minimum: CGFloat = 185
            let mainWidth: CGFloat = model.mappingViewMode == .preview && showsDraftSidebar
                ? 470 + Self.draftSidebarWidth : 600
            let maximum = max(minimum, min(460, geometry.size.width - Self.sidebarDividerWidth - mainWidth))
            let limits = minimum...maximum
            let initial = clamp(CGFloat(model.sidebarWidth), to: limits)
            let width = clamp(initial + sidebarDragOffset, to: limits)
            HStack(spacing: 0) {
                sidebar.frame(width: width)
                sidebarDivider(initial: initial, width: width, limits: limits)
                mappingsPane
                    .simultaneousGesture(TapGesture().onEnded { profileSidebarFocused = false })
            }
        }
        .nativeSettingsButton(fallback: .automatic)
        .frame(minWidth: 880, maxWidth: .infinity, minHeight: 610, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: mappingSelection) { model.history.finishCoalescing() }
        .onChange(of: profileID) { model.history.finishCoalescing() }
        .onChange(of: shuttlePreviewTarget, initial: true) { _, target in model.setVirtualShuttlePreview(target) }
        .onChange(of: showsShuttleTrack) { _, visible in
            if !visible { virtualControl = nil }
        }
        .onChange(of: orderedProfileIDs) { _, ids in
            profileSelection.retainVisible(ids)
        }
        .onChange(of: model.mappings.profiles.map(\.id)) { _, ids in
            let existing = Set(ids)
            for id in draftSessions.keys.compactMap({ $0 }) where !existing.contains(id) {
                draftSessions[id] = nil
                discardDraft(for: id)
                draftFocus[id] = nil
            }
        }
        .onAppear(perform: monitorProfileDeletion)
        .onDisappear {
            model.setVirtualShuttlePreview(nil)
            sidebarDragOffset = 0
            if let deleteProfileMonitor { NSEvent.removeMonitor(deleteProfileMonitor) }
            deleteProfileMonitor = nil
            for review in pendingDrafts.values { model.discardPresetEdit(review.id) }
            pendingDrafts.removeAll()
        }
        .onChange(of: canOfferAccessibilitySetup, initial: true) { _, _ in offerAccessibilitySetupIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
            offerAccessibilitySetupIfNeeded()
        }
        .sheet(isPresented: $model.showsAccessibilitySetup) { AccessibilitySetupView(model: model) }
        .sheet(isPresented: $model.showsDriverSettings) { DriverSettingsView(model: model) }
        .sheet(isPresented: $showMacros) {
            MacroEditor(macros: model.mappings.macros ?? [], profiles: model.mappings.profiles, onSave: model.setMacros)
        }
        .sheet(item: $settingsFileEntry) { entry in
            SettingsFilesView(model: model, profileID: profileID, entryPoint: entry)
        }
        .sheet(isPresented: $showCombinations) { ButtonCombinationEditor(model: model, profileID: profileID) }
        .fileImporter(isPresented: $selectingProfileApp, allowedContentTypes: [.applicationBundle]) { result in
            let bindingID = rebindingProfile
            rebindingProfile = nil
            guard case .success(let url) = result, let target = ApplicationTarget(url: url) else {
                if case .failure(let error) = result, (error as NSError).code == NSUserCancelledError { return }
                profileAppError = true
                return
            }
            chooseApplication(target, rebinding: bindingID)
        }
        .alert("Choose a macOS application with a bundle identifier.", isPresented: $profileAppError) {
            Button("OK", role: .cancel) {}
        }
        .alert("Apple Intelligence", isPresented: Binding(
            get: { draftError != nil }, set: { if !$0 { draftError = nil } }
        )) {
            Button("OK", role: .cancel) { draftError = nil }
        } message: {
            Text(verbatim: draftError ?? "")
        }
        .alert("Rename Profile", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Profile name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                if let renameID { model.renameProfile(renameID, name: renameText) }
            }
        }
    }

    private var mappingsPane: some View {
        let scope = profileID
        let showsDraft = model.mappingViewMode == .preview && showsDraftSidebar
        let newProfile = showsDraft ? draftSessions[scope]?.newProfilePreview : nil
        let draft = pendingDrafts[scope]
        let visibleDraft = showsDraft ? draft.flatMap { try? model.preparedPresetEdit($0.id) } : nil
        let startsBlank = newProfile.map { $0.startsBlank ?? true } ?? false
        let previewMappings = visibleDraft?.after ?? (startsBlank ? DialMappings(fallback: [:]) : model.mappings)
        let previewProfileID = visibleDraft?.createdProfileID ?? (newProfile == nil ? scope : nil)
        return VStack(spacing: 0) {
            header(draft: visibleDraft, newProfile: newProfile)
            if let error = model.driverError {
                notice(error, icon: "exclamationmark.triangle", button: "Dismiss") { model.driverError = nil }
            }
            if !model.accessibility {
                notice(String(localized: "Allow Accessibility to send shortcuts, scroll, and other system events."),
                       icon: "accessibility", button: "Set Up…") { model.presentAccessibilitySetup() }
            }
            Divider()
            if model.mappingViewMode == .preview {
                previewPane(scope: scope, draft: draft, diagramSettings: previewMappings, diagramProfileID: previewProfileID)
            } else {
                HStack(spacing: 0) {
                    if model.mappingViewMode == .list { mappingList } else { diagram }
                    Divider()
                    MappingInspector(
                        selection: controlSelection,
                        showsShuttleControls: showsShuttleTrack,
                        mappedShuttleControls: mappedShuttleControls,
                        shuttleActivation: VirtualShuttleActivationPicker(model: model, profileID: profileID, title: "Virtual Shuttle"),
                        onShowCombinations: { showCombinations = true }
                    ) {
                        if case .shuttle(let item) = mappingSelection {
                            VirtualShuttleMappingFields(model: model, profileID: profileID, selection: item,
                                                        onSelect: { selectControl(.shuttle($0)) },
                                                        onShowMacros: { showMacros = true })
                        } else {
                            ActionEditor(
                                control: control,
                                inherited: profile != nil && profile?.overrides[control] == nil && profile?.options?[control] == nil,
                                applicationProfile: profile != nil,
                                resetTitle: profile == nil ? "Restore Default" : "Use All Applications",
                                reset: { model.reset(control: control, profileID: profileID) },
                                hasExtraTriggers: !model.mappings.enabledGestures(for: control, profileID: profileID).isEmpty,
                                gestureAction: gestureAction,
                                hasGestureOverride: hasGestureOverride,
                                resetGesture: { model.setGestureAction(nil, for: $0, control: control, profileID: profileID) },
                                profiles: model.mappings.profiles,
                                macros: model.mappings.macros ?? [],
                                onShowMacros: { showMacros = true },
                                onFinishTextEdit: model.history.finishCoalescing,
                                action: action,
                                options: options,
                                virtualShuttleTrigger: shuttleTrigger
                            )
                        }
                    }
                    .id(profileID)
                    .frame(width: 292)
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func clamp(_ value: CGFloat, to limits: ClosedRange<CGFloat>) -> CGFloat {
        min(max(value, limits.lowerBound), limits.upperBound)
    }

    private func sidebarDivider(initial: CGFloat, width: CGFloat, limits: ClosedRange<CGFloat>) -> some View {
        func setWidth(_ requested: CGFloat) {
            let target = clamp(requested, to: limits)
            if target != initial { model.setSidebarWidth(target) }
        }
        let direction: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
        return Color.clear
            .overlay { Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1) }
            .frame(width: Self.sidebarDividerWidth)
            .overlay {
                SidebarResizeHandle(
                    onDrag: { sidebarDragOffset = $0 * direction },
                    onRelease: { offset in
                        sidebarDragOffset = 0
                        setWidth(initial + offset * direction)
                    }
                )
                .accessibilityHidden(true)
            }
            .accessibilityElement()
            .accessibilityLabel("Profile Sidebar Width")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: setWidth(width + 24)
                case .decrement: setWidth(width - 24)
                @unknown default: break
                }
            }
    }

    private var sidebar: some View {
        let groups = filteredProfileGroups
        let selectedResults = profileSelection.ids.intersection(groups.flatMap { $0.profiles.map(\.id) })
        let defaultName = DialMappings.defaultProfileDisplayName
        let searchTitle: LocalizedStringKey = showsProfileSearch ? "Hide Profile Search" : "Search Profiles"
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    sidebarLabel(String(localized: "Devices"))
                        .frame(height: 24)
                        .padding(.top, 8)
                    sidebarRow(String(localized: "Ulanzi D100H"), icon: "dial.medium", selected: true, status: connected) {
                        model.showsDriverSettings = true
                    }
                    .help("Show device settings")
                    HStack(spacing: 4) {
                        sidebarLabel(String(localized: "Profiles"))
                        Spacer()
                        Menu {
                            Button("Add Manual Profile") { profileSelection.select(model.addProfile(nil)) }
                            Divider()
                            applicationChoices()
                        } label: {
                            Image(systemName: "plus")
                                .imageScale(.small)
                                .frame(width: 22, height: 22)
                        }
                        .nativeSettingsMenu(compact: true)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("Add profile")
                        .help("Add profile")
                        Menu {
                            Toggle("Hide Profiles for Missing Apps",
                                   isOn: Binding(get: { model.hidesMissingProfiles }, set: model.setHidesMissingProfiles))
                        } label: {
                            Image(systemName: model.hidesMissingProfiles ? "line.3.horizontal.decrease.circle.fill"
                                                                       : "line.3.horizontal.decrease.circle")
                                .frame(width: 22, height: 22)
                        }
                        .nativeSettingsMenu(compact: true)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("Profile Filters")
                        .help("Profile Filters")
                        Button {
                            if showsProfileSearch { closeProfileSearch() }
                            else { showsProfileSearch = true }
                        } label: {
                            Label(searchTitle, systemImage: "magnifyingglass")
                                .labelStyle(.iconOnly)
                                .foregroundStyle(showsProfileSearch ? Color.accentColor : .secondary)
                                .frame(width: 21, height: 24)
                                .nativeSettingsGlass(in: Circle(), tint: showsProfileSearch ? .accentColor.opacity(0.12) : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(showsProfileSearch ? .isSelected : [])
                        .help(Text(searchTitle))
                    }
                    .padding(.top, 18)
                    sidebarRow(defaultName, icon: "square.grid.2x2", selected: profileID == nil, active: model.activeProfileID == nil) {
                        profileSidebarFocused = true
                        profileSelection.select(nil)
                    }
                    .contextMenu {
                        Button("Duplicate as Manual Profile") { profileSelection.select(model.duplicateProfile(nil)) }
                    }
                    if showsProfileSearch {
                        ProfileSearchField(text: $profileSearch, onDismiss: closeProfileSearch)
                            .frame(height: 22)
                            .padding(.horizontal, Self.sidebarRowPadding)
                            .frame(height: Self.sidebarRowHeight)
                    }
                    if !profileSearchQuery.isEmpty && groups.isEmpty && !defaultName.localizedStandardContains(profileSearchQuery) {
                        Text("No profiles match your filter.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 8)
                            .padding(.vertical, 4)
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            sidebarLabel(group.id).padding(.top, 6)
                            ForEach(group.profiles) { profile in
                                profileRow(profile, selectedResults: selectedResults)
                            }
                        }
                    }
                }
                .padding(12)
            }
            .focusable()
            .focused($profileSidebarFocused)
            .focusEffectDisabled()
            Divider().padding(.horizontal, 13)
            VStack(alignment: .leading, spacing: 9) {
                settingsFilesMenu
                Button("Macros…", systemImage: "list.bullet.rectangle") { showMacros = true }
                    .nativeSettingsButton()
                Button("Driver Settings…", systemImage: "gearshape") { model.showsDriverSettings = true }
                    .nativeSettingsButton()
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .background(.regularMaterial)
    }

    private func closeProfileSearch() {
        profileSearch = ""
        showsProfileSearch = false
        profileSidebarFocused = true
    }

    private var settingsFilesMenu: some View {
        Menu {
            Button("Agents and Apple Intelligence…", systemImage: "sparkles", action: openDraftSidebar)
            Divider()
            Menu("Import Settings") {
                Button("Dial OSS Settings…") { settingsFileEntry = .dial }
                Button("Ulanzi Studio Preset…") { settingsFileEntry = .studio }
                Button("Shuttle OSS Backup…") { settingsFileEntry = .shuttle }
            }
            Divider()
            Button("Export All Settings…") { settingsFileEntry = .exportAll }
            Button("Export Current Profile…") { settingsFileEntry = .exportProfile }
        } label: {
            Label("Settings Files", systemImage: "folder")
        }
        .nativeSettingsMenu()
        .fixedSize()
    }

    @ViewBuilder
    private func applicationChoices(rebinding profile: DialProfile? = nil) -> some View {
        Button("Choose Application…") {
            rebindingProfile = profile?.id
            selectingProfileApp = true
        }
        let running = availableApplications(rebinding: profile)
        if !running.isEmpty {
            Divider()
            ForEach(running) { target in
                Button(target.name) { chooseApplication(target, rebinding: profile?.id) }
            }
        }
    }

    private func availableApplications(rebinding profile: DialProfile?) -> [ApplicationTarget] {
        var seen = Set(profile?.application.map { [$0.id.lowercased()] } ?? [])
        return NSWorkspace.shared.runningApplications.compactMap { application in
            guard application.activationPolicy == .regular,
                  !SharedDriverSettings.owns(application),
                  let url = application.bundleURL, let target = ApplicationTarget(url: url),
                  seen.insert(target.id.lowercased()).inserted else { return nil }
            return target
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func chooseApplication(_ target: ApplicationTarget, rebinding id: String?) {
        if let id {
            guard model.mappings.profile(withID: id) != nil else { return }
            model.rebindProfile(id, to: target)
            profileSelection.select(id)
        } else {
            profileSelection.select(model.addProfile(target))
        }
    }

    private func sidebarLabel(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func profileRow(_ profile: DialProfile, selectedResults: Set<String>) -> some View {
        let application = profile.application
        let siblings = model.mappings.applicationProfiles(for: application?.id)
        let isDefault = siblings.count > 1 && model.mappings.automaticProfile(for: application?.id) == profile.id
        return sidebarRow(profile.name, icon: "app", selected: profileSelection.ids.contains(profile.id),
                          app: application, active: model.activeProfileID == profile.id, isDefault: isDefault) {
            clickProfile(profile.id)
        }
        .contextMenu {
            if selectedResults.contains(profile.id), selectedResults.count > 1 {
                Button("Delete Selected Profiles", role: .destructive) {
                    deleteProfiles(selectedResults)
                }
            } else {
                profileActions(profile, application: application, hasAlternates: siblings.count > 1, isDefault: isDefault)
            }
        }
    }

    @ViewBuilder
    private func profileActions(_ profile: DialProfile, application: ApplicationTarget?, hasAlternates: Bool,
                                isDefault: Bool) -> some View {
        if let app = model.activeProfile.applicationName {
            if model.activeProfileID == profile.id && model.activeProfile.isManual {
                Button("Resume Automatic Selection") { model.activateProfile(.automatic) }
            } else {
                Button("Use for \(app)") { model.activateProfile(.profile(profile.id)) }
            }
        }
        if let application, hasAlternates, !isDefault {
            Button("Set as Default for \(application.name)") { model.preferProfile(profile.id) }
        }
        Button("Rename…") {
            renameText = profile.name
            renameID = profile.id
        }
        Button("Duplicate") { profileSelection.select(model.duplicateProfile(profile.id)) }
        if let application {
            Button("Add Another Profile for \(application.name)") { profileSelection.select(model.addProfile(application)) }
        }
        Menu("Rebind to Application") {
            applicationChoices(rebinding: profile)
        }
        if application != nil {
            Button("Make Manual Profile") { model.rebindProfile(profile.id, to: nil) }
        }
        Divider()
        Button("Remove Profile", role: .destructive) {
            deleteProfiles([profile.id])
        }
    }

    private func clickProfile(_ id: String) {
        let modifiers: NSEvent.ModifierFlags
        if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp {
            modifiers = event.modifierFlags
        } else {
            modifiers = []
        }
        profileSidebarFocused = true
        profileSelection.click(id, extending: modifiers.contains(.shift), toggling: modifiers.contains(.command),
                               order: filteredProfileIDs)
    }

    private func deleteProfiles(_ ids: Set<String>) {
        let order = orderedProfileIDs
        let visible = ids.intersection(filteredProfileIDs)
        guard !visible.isEmpty, model.removeProfiles(visible) else { return }
        profileSelection.retainVisible(order.filter { !visible.contains($0) })
    }

    private func monitorProfileDeletion() {
        guard deleteProfileMonitor == nil else { return }
        deleteProfileMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard profileSidebarFocused, !profileSelection.ids.isEmpty,
                  let window = event.window, window.identifier == Self.windowIdentifier,
                  window.attachedSheet == nil, !(window.firstResponder is NSText), renameID == nil,
                  event.modifierFlags.intersection(Shortcut.supportedModifiers) == .command,
                  event.keyCode == kVK_Delete || event.keyCode == kVK_ForwardDelete,
                  !profileSelection.ids.isDisjoint(with: filteredProfileIDs) else { return event }
            if !event.isARepeat { deleteProfiles(profileSelection.ids) }
            return nil
        }
    }

    private func sidebarRow(_ title: String, icon: String, selected: Bool, app: ApplicationTarget? = nil,
                            status: Bool? = nil, active: Bool = false, isDefault: Bool = false,
                            click: @escaping () -> Void) -> some View {
        Button(action: click) {
            HStack(spacing: 8) {
                Group {
                    if let app {
                        let image = app.location.map { NSWorkspace.shared.icon(forFile: $0.path) }
                        applicationIcon(image, fallback: icon)
                    } else if icon == "dial.medium" {
                        DeviceSidebarIcon()
                    } else {
                        Image(systemName: icon)
                    }
                }
                .frame(width: 22, height: 22)
                .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .accessibilityHidden(true)
                Text(verbatim: title).lineLimit(1)
                Spacer(minLength: 2)
                if let status {
                    Circle().fill(status ? Color.green : Color.secondary.opacity(0.3))
                        .frame(width: 6, height: 6)
                        .accessibilityLabel(status ? String(localized: "Connected") : String(localized: "Disconnected"))
                }
                if isDefault {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Automatic Default")
                        .help("Automatic Default")
                }
                if active {
                    Circle().fill(Color.green)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Self.sidebarRowPadding)
            .frame(height: Self.sidebarRowHeight)
            .nativeSettingsGlass(in: RoundedRectangle(cornerRadius: 6), tint: .accentColor.opacity(0.13),
                                 fallback: .tint.opacity(selected ? 0.13 : 0), visible: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(active ? String(localized: "Active Profile") : "")
        .help(title)
    }

    private typealias NewDraftProfile = (name: String, application: ApplicationTarget?, startsBlank: Bool?)

    private func header(draft: PreparedPresetEdit?, newProfile: NewDraftProfile?) -> some View {
        let displayedProfile = draft?.after.profile(withID: draft?.createdProfileID ?? profileID)
            ?? (newProfile == nil ? profile : nil)
        let application = displayedProfile?.application ?? newProfile?.application
        let icon = application?.location.map { NSWorkspace.shared.icon(forFile: $0.path) }
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ulanzi D100H")
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                Label {
                    if draft != nil {
                        Text("Draft for \(displayedProfile?.name ?? DialMappings.defaultProfileDisplayName)")
                    } else if let newProfile {
                        Text(verbatim: newProfile.name)
                    } else {
                        Text(verbatim: displayedProfile?.name ?? DialMappings.defaultProfileDisplayName)
                    }
                } icon: {
                    applicationIcon(icon, fallback: displayedProfile == nil && newProfile == nil ? "square.grid.2x2" : "app")
                        .frame(width: 16, height: 16)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            MappingViewPicker(selection: Binding(get: { model.mappingViewMode }, set: model.setMappingViewMode))
            ZStack {
                if model.mappingViewMode == .preview {
                    Button {
                        showsDraftSidebar.toggle()
                    } label: {
                        let tint = showsDraftSidebar ? Color.accentColor.opacity(0.12) : nil
                        Image(systemName: "sparkles")
                            .foregroundStyle(showsDraftSidebar ? Color.accentColor : Color.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .nativeSettingsGlass(in: RoundedRectangle(cornerRadius: 6),
                                                 tint: tint, fallback: tint ?? Color.clear)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Agents and Apple Intelligence Sidebar")
                    .accessibilityAddTraits(showsDraftSidebar ? .isSelected : [])
                    .help("Agents and Apple Intelligence Sidebar")
                }
            }
            .frame(width: 30, height: MappingViewPicker.segmentHeight)
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                connectionStatus
                activeApplicationLabel
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 15)
    }

    private func applicationIcon(_ icon: NSImage?, fallback: String) -> some View {
        Group {
            if let icon {
                Image(nsImage: icon)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallback)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var activeApplicationLabel: some View {
        if let app = model.activeProfile.application {
            let name = app.name ?? app.bundleID ?? String(localized: "Application")
            let runningIcon = app.pid > 0 ? NSRunningApplication(processIdentifier: app.pid)?.icon : nil
            let icon = runningIcon ?? app.bundleID.flatMap {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
            }.map { NSWorkspace.shared.icon(forFile: $0.path) }

            Label {
                Text("Active App: \(name)")
            } icon: {
                applicationIcon(icon, fallback: "macwindow")
                    .frame(width: 15, height: 15)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(maxWidth: 190, alignment: .trailing)
            .help(name)
        }
    }

    private var connectionStatus: some View {
        HStack {
            connectionBadge
            if let battery = MenuBarBattery(status: model.status) {
                let fill = 25 * ((battery.level + 12) / 25)
                Label(battery.percentage, systemImage: battery.charging ? "battery.100.bolt" : "battery.\(fill)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .fixedSize()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(battery.summary)
            }
            reconnectButton
        }
    }

    private var connectionBadge: some View {
        Label(model.preview ? String(localized: "Preview") : model.status.connectionTitle,
              systemImage: connected ? "circle.fill" : "circle.dashed")
            .font(.caption.weight(.medium))
            .foregroundStyle(connected ? Color.green : Color.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .nativeSettingsBadge()
    }

    private var reconnectButton: some View {
        Button { model.reconnect() } label: {
            Image(systemName: "arrow.clockwise")
        }
        .accessibilityLabel("Reconnect devices")
        .help("Reconnect devices")
        .disabled(model.preview)
        .nativeSettingsButton()
    }

    private func previewPane(scope: String?, draft: PresetEditReview?, diagramSettings: DialMappings,
                             diagramProfileID: String?) -> some View {
        HStack(spacing: 0) {
            devicePreview(mappings: diagramSettings, profileID: diagramProfileID, scope: scope)
                .id(scope)
                .onAppear { draftFocus[scope] = nil }
            if showsDraftSidebar {
                Divider()
                AppleIntelligenceDraftView(
                    profileName: profile?.name ?? DialMappings.defaultProfileDisplayName,
                    profileID: scope, profileBundleID: profile?.application?.id,
                    showsHeldTurnExample: !diagramSettings.effectiveVirtualShuttle(profileID: diagramProfileID).trigger.reserves(.upperLeft),
                    session: Binding(get: { draftSessions[scope] ?? AppleIntelligenceDraftView.Session() },
                                     set: { draftSessions[scope] = $0 }),
                    draft: draft,
                    unavailableReason: { DialIntelligencePlanner.unavailableReason },
                    onGenerate: { messages, target, activity in
                        try await generateDraft(messages, target: target, scope: scope, activity: activity)
                    },
                    onDraft: { review in
                        discardDraft(for: scope)
                        pendingDrafts[scope] = review
                    },
                    onApplyDraft: { applySidebarDraft(for: scope, session: $0) },
                    onDiscardDraft: { discardDraft(for: scope) },
                    onClose: { showsDraftSidebar = false }
                )
                .frame(width: Self.draftSidebarWidth)
                .id(scope)
            }
        }
    }

    private func devicePreview(mappings: DialMappings, profileID: String?, scope: String?) -> some View {
        let initial: DiagramPreview.Entry.ID = switch mappingSelection {
        case .physical(let control): .physical(control)
        case .shuttle(let control): .shuttle(control)
        }
        let previewTrigger = mappings.effectiveVirtualShuttle(profileID: profileID).trigger
        let showsLiveShuttle = profileID == scope && previewTrigger == shuttleTrigger && previewTrigger != .off
        return DevicePreviewView(
            preview: DiagramPreview(mappings: mappings, profileID: profileID),
            activity: DiagramPreview.Activity(
                physical: model.activeControls, lastInput: model.lastInput, combination: model.previewCombination,
                shuttlePosition: showsLiveShuttle ? liveShuttlePosition : nil,
                shuttleMovement: showsLiveShuttle ? liveShuttleMovement : nil,
                shuttleTransitions: showsLiveShuttle ? liveShuttleTransitions : []
            ),
            activeDialTurn: model.activeDialTurn, initialSelection: initial
        ) { id in
            draftFocus[scope] = id
            switch id {
            case .physical(let control):
                selectControl(.physical(control))
                if model.preview { model.flash(control) }
            case .gesture(let control, _):
                selectControl(.physical(control))
            case .shuttle(let control):
                selectControl(.shuttle(control))
            case .combination:
                break
            }
        }
    }

    private func draftTarget(_ entry: DiagramPreview.Entry.ID) -> PresetEditTarget {
        switch entry {
        case .physical(let control): .control(control)
        case .gesture(let control, let gesture): .gesture(control, gesture)
        case .shuttle(let control): .shuttle(control)
        case .combination(let combination): .combination(combination)
        }
    }

    private func openDraftSidebar() {
        model.setMappingViewMode(.preview)
        showsDraftSidebar = true
    }

    private func generateDraft(
        _ messages: [PresetEditMessage], target: DialIntelligencePlanner.Destination, scope: String?,
        activity: @escaping AppleIntelligenceDraftActivity.Reporter
    ) async throws -> AppleIntelligenceDraftView.Response {
        let saved = model.mappings
        let review = pendingDrafts[scope]
        let pending = try review.map { try model.preparedPresetEdit($0.id) }
        let workingTarget = pending?.createdProfileID.map(DialIntelligencePlanner.Destination.existing) ?? target
        let startingFocus = draftFocus[scope]
        let strategy = DialIntelligencePlanner.Strategy.configured
        let result = try await DialIntelligencePlanner.plan(
            messages: messages, settings: pending?.after ?? saved, profile: workingTarget,
            focusedTrigger: startingFocus.map(draftTarget), pendingEdits: pending?.operations ?? [],
            activity: activity, pending: pending, strategy: strategy
        )
        let changes = result.proposedChanges
        if changes != nil {
            await activity(.init(.preparingPreview))
        }
        try Task.checkCancellation()
        guard model.mappings == saved, pendingDrafts[scope]?.id == review?.id,
              changes == nil || strategy == .current || draftFocus[scope] == startingFocus else {
            throw PresetEditTransactionError.changedMappings
        }
        if case .reply(let text, let shortcuts) = result {
            return .reply(text, shortcuts)
        }
        guard let changes else { throw PresetEditTransactionError.malformedOperation }
        do {
            return .draft(try model.preparePresetEdit(changes.proposal, verifiedShortcuts: true, revising: pending,
                                                      physicalTransfers: changes.transfers))
        } catch PresetEditTransactionError.emptyProposal where pending != nil {
            return .reverted
        }
    }

    private func discardDraft(for scope: String?) {
        if let review = pendingDrafts.removeValue(forKey: scope) {
            model.discardPresetEdit(review.id)
        }
    }

    private func applySidebarDraft(for scope: String?, session: AppleIntelligenceDraftView.Session) -> Bool {
        guard let review = pendingDrafts[scope] else { return false }
        do {
            let prepared = try model.preparedPresetEdit(review.id)
            _ = try model.applyPresetEdit(review.id, name: String(localized: "Apply Apple Intelligence Draft"))
            pendingDrafts[scope] = nil
            let destination = prepared.createdProfileID ?? scope
            draftSessions[scope] = nil
            draftSessions[destination] = session
            profileSelection.select(destination)
            return true
        } catch {
            draftError = error.localizedDescription
            return false
        }
    }

    private var diagram: some View {
        Group {
            if showsShuttleTrack {
                VStack(spacing: 12) {
                    GeometryReader { geometry in
                        let drawingWidth = min(282, geometry.size.width, geometry.size.height * DeviceDiagram.drawingAspectRatio)
                        deviceDiagram(showsRotationControls: false, drawingMaxWidth: drawingWidth)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 18)

                    if !connected { diagramStatus }

                    Divider()
                    VStack(alignment: .leading, spacing: 9) {
                        deviceDiagram().rotationControls
                        VirtualShuttleTrack(selection: mappingSelection.shuttle, position: liveShuttlePosition,
                                            movement: liveShuttleMovement, activeTransitions: liveShuttleTransitions,
                                            mappedControls: mappedShuttleControls) { selectControl(.shuttle($0)) }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            } else {
                ScrollView {
                    VStack(spacing: 19) {
                        deviceDiagram()
                        diagramStatus
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 27)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func deviceDiagram(showsRotationControls: Bool = true, drawingMaxWidth: CGFloat? = nil) -> DeviceDiagram {
        let shuttlePositions = showsShuttleTrack ? DeviceDiagram.ShuttlePositions(
            selection: mappingSelection.shuttle,
            livePosition: liveShuttlePosition ?? liveShuttleMovement?.destinationPosition,
            mapped: mappedShuttleControls,
            select: { selectControl(.shuttle($0)) }
        ) : nil
        return DeviceDiagram(selection: mappingSelection.physical, active: model.activeControls, activeDialTurn: model.activeDialTurn,
                             showsRotationControls: showsRotationControls, shuttlePositions: shuttlePositions,
                             drawingMaxWidth: drawingMaxWidth) { selection in
            selectControl(.physical(selection))
            if model.preview { model.flash(selection) }
        }
    }

    private var diagramStatus: some View {
        Group {
            if let recent = model.lastInput {
                Label(recent.displayName, systemImage: "waveform")
                    .accessibilityLabel("Last input: \(recent.displayName)")
            } else {
                Text(connected ? String(localized: "Select any control to edit its mapping.")
                               : String(localized: "Pair your D100H over Bluetooth or connect a Dual-Mode dial by USB to see live input."))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }

    private var mappingList: some View {
        Table(of: MappingTableRow.self, selection: Binding<MappingSelection?>(
            get: { mappingSelection }, set: { if let item = $0 { selectControl(item) } }
        )) {
            TableColumn("Control") { row in
                HStack(spacing: 5) {
                    Circle().fill(.tint).frame(width: 5, height: 5)
                        .opacity(row.isActive ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(verbatim: row.name).lineLimit(1)
                        .foregroundStyle(row.isActive ? Color.accentColor : .primary)
                }
            }
            .width(min: 100, ideal: 135)
            TableColumn("Assignment") { row in
                Text(verbatim: row.assignment ?? String(localized: "Unassigned"))
                    .foregroundStyle(row.assignment == nil ? .secondary : .primary)
                    .lineLimit(1)
            }
            .width(min: 90, ideal: 135)
            TableColumn("Description") { row in
                if let note = row.note, !note.isEmpty {
                    Text(verbatim: note).lineLimit(1).help(note)
                }
            }
            .width(min: 75, ideal: 155)
        } rows: {
            ForEach(ControlGroup.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(group.controls.map(mappingRow)) { TableRow($0) }
                }
            }
            if showsShuttleTrack {
                Section("Shuttle Positions") {
                    ForEach(VirtualShuttleControl.zoneRange.map { virtualMappingRow(for: .zone($0)) }) { TableRow($0) }
                }
                Section("Shuttle Transitions", isExpanded: $transitionsExpanded) {
                    let groups = VirtualShuttleMappingGroup.groups(mapped: mappedShuttleControls, selection: mappingSelection.shuttle)
                    let transitions = groups.flatMap(\.controls).filter { if case .transition = $0 { true } else { false } }
                    ForEach(transitions.map(virtualMappingRow)) { TableRow($0) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Control mappings")
        .onChange(of: mappingSelection, initial: true) { _, selection in
            if case .shuttle(.transition) = selection { transitionsExpanded = true }
        }
    }

    private struct MappingTableRow: Identifiable {
        let id: MappingSelection
        let name: String
        let assignment: String?
        let note: String?
        let isActive: Bool
    }

    private func mappingRow(for item: D100HControl) -> MappingTableRow {
        let isActive = model.activeControls.contains(item)
        if shuttleTrigger.reserves(item) {
            let assignment = shuttleTrigger == .dialToggle
                ? String(localized: "Virtual Shuttle toggle")
                : String(localized: "Virtual Shuttle activation")
            return .init(id: .physical(item), name: item.displayName, assignment: assignment, note: nil, isActive: isActive)
        }
        let mappings = model.mappings
        let action = mappings.action(for: item, profileID: profileID)
        return .init(id: .physical(item), name: item.displayName,
                     assignment: mappings.isActionAssigned(action) ? mappings.actionTitle(for: action) : nil,
                     note: mappings.options(for: item, profileID: profileID).note, isActive: isActive)
    }

    private func virtualMappingRow(for item: VirtualShuttleControl) -> MappingTableRow {
        let livePosition = liveShuttlePosition ?? liveShuttleMovement?.destinationPosition
        let isActive = liveShuttleTransitions.contains(item) || livePosition.map { item == .zone($0) } == true
        let binding = shuttleSettings.bindings[item]
        let action = binding?.action ?? .none
        let mappings = model.mappings
        let name = switch item {
        case .zone(let position): VirtualShuttleControl.positionTitle(position)
        case .transition(let from, let to):
            String(localized: "\(VirtualShuttleControl.detentLabel(from)) → \(VirtualShuttleControl.detentLabel(to))",
                   comment: "Virtual Shuttle transition, from its starting position to its destination.")
        }
        return .init(id: .shuttle(item), name: name,
                     assignment: mappings.isActionAssigned(action) ? mappings.actionTitle(for: action) : nil,
                     note: binding?.note, isActive: isActive)
    }

    private func notice(_ text: String, icon: String, button: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).foregroundStyle(.secondary)
            Text(text).font(.callout)
            Spacer(minLength: 8)
            Button(button, action: action).controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.07))
    }
}

private struct ProfileSearchField: NSViewRepresentable {
    @Binding var text: String
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, onDismiss: onDismiss) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = SearchField()
        let title = String(localized: "Search Profiles")
        field.placeholderString = title
        field.setAccessibilityLabel(title)
        field.controlSize = .small
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.updateText(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onDismiss = onDismiss
        if field.stringValue != text { field.stringValue = text }
    }

    private final class SearchField: NSSearchField {
        private var requestedFocus = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, !requestedFocus else { return }
            requestedFocus = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                window.makeFirstResponder(self)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var onDismiss: () -> Void

        init(text: Binding<String>, onDismiss: @escaping () -> Void) {
            self.text = text
            self.onDismiss = onDismiss
        }

        @objc func updateText(_ field: NSSearchField) {
            if text.wrappedValue != field.stringValue { text.wrappedValue = field.stringValue }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { updateText(field) }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            onDismiss()
            return true
        }
    }
}

private struct SidebarResizeHandle: NSViewRepresentable {
    let onDrag: (CGFloat) -> Void
    let onRelease: (CGFloat) -> Void

    func makeNSView(context: Context) -> ResizeView { ResizeView(frame: .zero) }

    func updateNSView(_ view: ResizeView, context: Context) {
        view.onDrag = onDrag
        view.onRelease = onRelease
    }

    static func dismantleNSView(_ view: ResizeView, coordinator: ()) {
        view.endTracking()
    }

    final class ResizeView: NSView {
        var onDrag: (CGFloat) -> Void = { _ in }
        var onRelease: (CGFloat) -> Void = { _ in }
        private var origin: CGFloat?
        private var escapeMonitor: Any?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .columnResize)
        }

        override func mouseDown(with event: NSEvent) {
            endTracking()
            origin = event.locationInWindow.x
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == UInt16(kVK_Escape), let self else { return event }
                self.endTracking()
                self.onDrag(0)
                return nil
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let origin else { return }
            onDrag(event.locationInWindow.x - origin)
        }

        override func mouseUp(with event: NSEvent) {
            guard let origin else { return }
            endTracking()
            onRelease(event.locationInWindow.x - origin)
        }

        func endTracking() {
            origin = nil
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
        }
    }
}

enum ControlGroup: CaseIterable {
    case leftSide, top, rightSide, dial

    var title: String {
        switch self {
        case .leftSide: String(localized: "Left Side", comment: "Group of buttons on the left edge of the device.")
        case .top: String(localized: "Top", comment: "Group of buttons at the top of the device.")
        case .rightSide: String(localized: "Right Side", comment: "Group of buttons on the right edge of the device.")
        case .dial: String(localized: "Dial", comment: "Group of controls for the device's rotary dial.")
        }
    }

    var controls: [D100HControl] {
        switch self {
        case .leftSide: [.upperLeft, .lowerLeft]
        case .top: [.topLeft, .topMiddle, .topRight]
        case .rightSide: [.upperRight, .lowerRight]
        case .dial: [.dialPress, .counterclockwise, .clockwise, .heldCounterclockwise, .heldClockwise]
        }
    }
}

struct DriverSettingsView: View {
    @ObservedObject var model: DialModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var shortcutRecorder = ShortcutRecorder()
    @ViewState private var showAccessibilitySetup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Driver Settings")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Form {
                Section("Ulanzi D100H") {
                    LabeledContent("Connection", value: model.preview ? String(localized: "Preview") : model.status.connectionDetail)
                    if let level = model.status.batteryLevel {
                        let percentage = (Double(level) / 100).formatted(.percent)
                        let value = model.status.charging == true ? String(localized: "\(percentage) · Charging") : percentage
                        LabeledContent("Battery", value: value)
                    }
                    if let version = model.status.firmwareVersion {
                        LabeledContent("Firmware", value: version)
                    }
                    if let haptics = model.status.haptics {
                        let mode = model.status.hapticsMode
                        NativeSettingsPicker("Haptic feedback", selection: Binding(
                            get: { mode ?? (haptics ? .on : .off) }, set: model.setHapticsMode
                        ), fallback: .menu) {
                            Text("On").tag(D100HHapticsMode.on)
                            Text("Off").tag(D100HHapticsMode.off)
                            if mode != nil {
                                Text("Virtual Shuttle Only").tag(D100HHapticsMode.virtualShuttleOnly)
                            }
                        }
                        .disabled(model.status.connection != .connected || (mode == nil && model.status.pendingHaptics != nil))
                        if model.status.pendingHaptics != nil {
                            Text("Waiting for the dial…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else if model.status.hapticsUpdateFailed == true {
                            Text("The haptic feedback request timed out.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    timerPicker(.standby, title: "Standby timer")
                        .help("How long the dial can sit idle before entering standby. A longer interval can help if the dial misses the first turn after a pause.")
                    timerPicker(.sleep, title: "Sleep timer")
                        .help("How long the dial can sit idle before entering deep sleep.")
                    if model.status.connection != .connected {
                        Text("Quit Ulanzi Studio and power on your D100H. For Bluetooth, unplug USB, hold the device-switch button for about three seconds, then pair UlanziDial in Bluetooth settings. For a wired connection, use a Dual-Mode D100H and a USB data cable.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button("Bluetooth Settings…") { model.openBluetoothSettings() }
                        Button("Reconnect") { model.reconnect() }
                    }
                    .disabled(model.preview)
                }
                Section("Virtual Shuttle") {
                    VirtualShuttleActivationPicker(model: model, profileID: nil)
                    Toggle("Show Virtual Shuttle overlay", isOn: virtualShuttleDefault(\.showsOverlay))
                    if VirtualShuttleOverlayAppearance.supportsLiquidGlass {
                        NativeSettingsPicker("Overlay appearance", selection: Binding(
                            get: { model.virtualShuttleOverlayAppearance }, set: model.setVirtualShuttleOverlayAppearance
                        )) {
                            ForEach(VirtualShuttleOverlayAppearance.allCases, id: \.self) { appearance in
                                Text(appearance.title).tag(appearance)
                            }
                        }
                    }
                    let timeout = virtualShuttleDefault(\.idleMilliseconds)
                    Stepper(value: timeout, in: VirtualShuttleSettings.idleRange, step: 50) {
                        LabeledContent("Press-and-turn timeout", value: String(localized: "\(timeout.wrappedValue) ms"))
                    }
                }
                Section("macOS") {
                    LabeledContent("Accessibility", value: model.accessibility
                                   ? String(localized: "Allowed") : String(localized: "Required for system events"))
                    if !model.accessibility {
                        Button("Set Up Accessibility…") { showAccessibilitySetup = true }
                    }
                    Toggle("Launch at login", isOn: Binding(get: { model.loginEnabled }, set: model.setLoginEnabled))
                        .disabled(model.preview)
                    if model.loginNeedsApproval {
                        Button("Open Login Items Settings…") { model.showLoginItems() }
                    }
                }
                Section("Appearance") {
                    iconPicker("Dock icon", choices: AppIconChoice.allCases,
                               selection: Binding(get: { model.appIconChoice }, set: model.setAppIconChoice),
                               name: { $0.title }, artwork: { $0.image })
                    iconPicker("Menu bar icon", choices: MenuBarIconChoice.allCases,
                               selection: Binding(get: { model.menuBarIconChoice }, set: model.setMenuBarIconChoice),
                               name: { $0.title }, artwork: { $0.image })
                }
                Section("Profile Switching") {
                    Toggle("Show profile switch overlay", isOn: Binding(
                        get: { model.showsProfileSwitchOverlay }, set: model.setShowsProfileSwitchOverlay
                    ))
                }
                Section("Settings Access") {
                    NativeSettingsPicker("Show menu bar icon", selection: Binding(
                        get: { model.menuBarVisibility }, set: model.setMenuBarVisibility
                    ), fallback: .menu) {
                        ForEach(MenuBarVisibility.allCases, id: \.self) { visibility in
                            Text(visibility.title).tag(visibility)
                        }
                    }
                        .disabled(model.preview)
                    LabeledContent("Open Settings shortcut") {
                        Button(shortcutRecorder.recording ? String(localized: "Press keys…") : model.settingsShortcut.label) {
                            if shortcutRecorder.recording {
                                shortcutRecorder.stop()
                            } else {
                                shortcutRecorder.start(model.setSettingsShortcut)
                            }
                        }
                        .disabled(model.preview)
                        .help("Include Control, Option, or Command")
                    }
                    if model.settingsShortcut != DialModel.defaultSettingsShortcut {
                        Button("Reset Settings Shortcut") {
                            shortcutRecorder.stop()
                            model.setSettingsShortcut(DialModel.defaultSettingsShortcut)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .padding(.horizontal, -16)
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .nativeSettingsButton(prominent: true, fallback: .automatic)
            }
        }
        .padding(18)
        .frame(width: 475, height: 560)
        .nativeSettingsButton(fallback: .automatic)
        .onDisappear { shortcutRecorder.stop() }
        .sheet(isPresented: $showAccessibilitySetup) { AccessibilitySetupView(model: model) }
    }

    @ViewBuilder
    private func timerPicker(_ timer: D100HTimer, title: LocalizedStringKey) -> some View {
        let update = model.status.update(for: timer)
        if let current = model.status.seconds(for: timer) {
            let pending = update?.pendingSeconds
            let choices = timer.presets.contains(current) ? timer.presets : [current] + timer.presets
            NativeSettingsPicker(title, selection: Binding(
                get: { pending ?? current }, set: { model.setTimer(timer, seconds: $0) }
            ), fallback: .menu) {
                ForEach(choices, id: \.self) { seconds in
                    Text(seconds == 0 ? String(localized: "Off") :
                        Duration.seconds(Int64(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))
                        .tag(seconds)
                }
            }
            .disabled(model.status.connection != .connected || pending != nil)
            if pending != nil {
                Text("Waiting for the dial…").font(.callout).foregroundStyle(.secondary)
            } else if update == .failed {
                Text("The dial didn’t confirm the change. Try again or reconnect to check the timer.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if update == .failed {
            LabeledContent(title) { Text("Unavailable") }
        }
    }

    private func virtualShuttleDefault<Value>(_ key: WritableKeyPath<VirtualShuttleSettings, Value>) -> Binding<Value> {
        Binding(get: {
            model.mappings.effectiveVirtualShuttle(profileID: nil)[keyPath: key]
        }, set: { value in
            var configuration = model.mappings.effectiveVirtualShuttle(profileID: nil)
            configuration[keyPath: key] = value
            model.setVirtualShuttleDefaults(configuration)
        })
    }

    private func iconPicker<Choice: Hashable>(
        _ title: LocalizedStringKey, choices: [Choice], selection: Binding<Choice>,
        name: @escaping (Choice) -> String, artwork: @escaping (Choice) -> NSImage?
    ) -> some View {
        HStack(spacing: 10) {
            if let image = artwork(selection.wrappedValue) {
                iconImage(image, width: image.isTemplate ? 18 : 36)
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
            }
            NativeSettingsPicker(title, selection: selection, fallback: .menu) {
                ForEach(choices, id: \.self) { choice in
                    if let image = artwork(choice) {
                        Label {
                            Text(name(choice))
                        } icon: {
                            iconImage(image, width: 18)
                        }
                        .tag(choice)
                    } else {
                        Text(name(choice)).tag(choice)
                    }
                }
            }
            .accessibilityLabel(title)
        }
    }

    private func iconImage(_ image: NSImage, width: CGFloat) -> some View {
        let size = NSSize(width: width, height: width)
        let thumbnail: NSImage
        if image.size == size {
            thumbnail = image
        } else {
            // Native menu items use the NSImage's size when they bridge the label.
            thumbnail = NSImage(size: size, flipped: false) { bounds in
                image.draw(in: bounds)
                return true
            }
            thumbnail.isTemplate = image.isTemplate
        }
        return Image(nsImage: thumbnail)
            .renderingMode(thumbnail.isTemplate ? .template : .original)
            .resizable()
            .scaledToFit()
            .frame(width: width, height: width)
    }
}

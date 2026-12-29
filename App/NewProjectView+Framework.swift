import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension NewProjectView {
    var enabledFrameworkPlugins: [FrameworkPlugin] {
        FrameworkPluginStore.enabledPlugins()
    }

    /// Framework used for this creation/adaptation. Easy mode never creates
    /// framework projects; loaded framework projects preserve their framework.
    var effectiveFrameworkID: String? {
        if adaptMode {
            // Edit with AI keeps an existing project's framework; converting a
            // native SwiftUI project into a web shell is done by creating a
            // new framework project instead.
            return adaptedProject?.frameworkPluginID
        }
        return experiencePolicy.isAdvanced ? frameworkPluginID : nil
    }

    var currentFramework: FrameworkPlugin? {
        FrameworkCatalog.plugin(id: effectiveFrameworkID)
    }

    /// Framework-aware wording, file tree and preview facts for New Project / Edit with AI.
    var previewSummary: FrameworkPreviewSummary {
        FrameworkPreviewSummary(frameworkID: effectiveFrameworkID, appName: previewName, usingAI: usingAI || adaptMode)
    }

    var currentDevicePlugins: [FrameworkDevicePlugin] {
        currentFramework?.devicePlugins ?? []
    }

    var frameworkRequirementCheckID: String {
        "\(effectiveFrameworkID ?? "native")|\(previewMinimum)|\(frameworkCheckRevision)"
    }

    /// True while a framework plugin is selected (web and Godot projects hide
    /// SwiftUI-only options such as capabilities, SPM packages and Swift tests).
    var selectedFrameworkIsWeb: Bool {
        effectiveFrameworkID.map(FrameworkSupport.isFrameworkProject) ?? false
    }

    var frameworkReportIsCurrent: Bool {
        frameworkRequirementReport.frameworkID == effectiveFrameworkID && !frameworkRequirementLoading
    }

    var frameworkReportReady: Bool {
        frameworkReportIsCurrent && frameworkRequirementReport.ready
    }

    var frameworkNeedsSelectionFromSettings: Bool {
        effectiveFrameworkID != nil && !enabledFrameworkPlugins.contains(where: { $0.id == effectiveFrameworkID })
    }

    var selectedAppCategoryList: [String] {
        AppCategory.normalized(Array(selectedAppCategories))
    }

    var appCategorySummary: String {
        let selected = selectedAppCategoryList
        return selected.isEmpty ? "No categories selected" : selected.joined(separator: ", ")
    }

    func toggleAppCategory(_ category: AppCategory) {
        if selectedAppCategories.contains(category.rawValue) {
            selectedAppCategories.remove(category.rawValue)
        } else {
            selectedAppCategories.insert(category.rawValue)
        }
        persistAppCategories()
    }

    func clearAppCategories() {
        selectedAppCategories.removeAll()
        persistAppCategories()
    }

    /// Saves category selection to the existing project row/file (Edit with AI)
    /// or the stored project at the destination, in addition to the autosaved draft.
    func persistAppCategories() {
        let categories = selectedAppCategoryList
        if adaptMode, let project = adaptedProject {
            if var draft = try? ProjectDraft.decode(contentsOf: project.projectFileURL) {
                draft.appCategories = categories
                try? draft.encoded().write(to: project.projectFileURL, options: .atomic)
                adaptBaseDraft = draft
            } else if var draft = adaptBaseDraft {
                draft.appCategories = categories
                adaptBaseDraft = draft
            }
            if let stored = ProjectFileStore.project(folder: project.folder) {
                SettingsDatabase.updateProjectCategories(projectID: stored.id, categories: categories)
            }
        } else if let stored = ProjectFileStore.project(folder: request.folder) {
            SettingsDatabase.updateProjectCategories(projectID: stored.id, categories: categories)
        }
    }

    /// Selected capabilities that need extra Apple Developer signing
    /// (entitlement-backed capabilities such as iCloud, Push Notifications, …).
    var extraSigningCapabilities: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    var effectiveExtraSigningEnabled: Bool {
        extraSigningEnabled && !extraSigningCapabilities.isEmpty
    }

    /// Capabilities that would need extra signing if selected, even when the
    /// switch is currently off (used for the Review step explanation).
    var extraSigningCapabilitiesForReview: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    var autoDetectedPermissions: [AppPermission] { AppPermission.detect(in: trimmedPrompt) }

    var effectivePermissions: [AppPermission] {
        // Web framework projects (Vanilla WebView, Capacitor 9, Tauri v2) get
        // their native permissions only from the per-project device plugin
        // checklist. SwiftUI prompt keyword detection and the hidden SwiftUI
        // permission picker must never add a capability the user did not pick.
        if FrameworkSupport.isFrameworkProject(effectiveFrameworkID) {
            return FrameworkSupport.requiredPermissions(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
        }
        let base = AppPermission.combined(selected: selectedPermissions, prompt: trimmedPrompt)
        return AppPermission.allCases.filter { base.contains($0) }
    }

    var effectiveCapabilities: [AppleCapability] {
        // Framework projects use the device plugin checklist instead of Apple
        // capabilities; nothing from the hidden SwiftUI picker applies.
        if FrameworkSupport.isFrameworkProject(effectiveFrameworkID) { return [] }
        return AppleCapability.effective(selected: selectedCapabilities, permissions: effectivePermissions)
    }

    var capabilitySummary: String {
        let names = effectiveCapabilities.map(\.shortName)
        return names.isEmpty ? "None — standard app only" : names.joined(separator: ", ")
    }

    var pendingPermissionKeys: [AppPermission] {
        effectivePermissions.filter { permission in
            permission.infoPlistKeys.contains { !projectDeclaredPermissionKeys.contains($0) }
        }
    }

    var pendingCapabilities: [AppleCapability] {
        effectiveCapabilities.filter { !adaptDeclaredCapabilities.contains($0) }
    }

    var hasPendingCapabilityChanges: Bool { adaptMode && adaptedProject != nil && !pendingCapabilities.isEmpty }

    var hasPendingPermissionChanges: Bool { adaptMode && adaptedProject != nil && !pendingPermissionKeys.isEmpty }

    var deviceSupportExplanation: String {
        switch devices {
        case .phone: return "Runs on every iPhone, including the foldable iPhone Duo screen — one adaptive layout."
        case .pad: return "Designed for iPad, including Split View and Stage Manager windows."
        default: return "One universal app that looks native on both iPhone (including iPhone Duo) and iPad."
        }
    }

    var targetPanel: some View {
        panel("Target", icon: "iphone.and.ipad") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Device support")
                Picker("Device support", selection: $devices) {
                    Text("iPhone & iPhone Duo").tag(ProjectDeviceSupport.phone)
                    Text("iPad").tag(ProjectDeviceSupport.pad)
                    Text("iPhone & iPad").tag(ProjectDeviceSupport.universal)
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .help("Device families the generated app supports: iPhone, iPad or both (universal). Sets TARGETED_DEVICE_FAMILY in the project.")
                Text(deviceSupportExplanation)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if experiencePolicy.showsNewProjectMinimumAndVersion {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Minimum iOS")
                        TextField("18.0", text: $minimum)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 108)
                            .accessibilityLabel("Minimum iOS version")
                            .focused($focusedField, equals: .minimum)
                            .help("Lowest iOS version the app supports — passed to Xcode as IPHONEOS_DEPLOYMENT_TARGET (default 18.0).")
                    }
                    Text("The oldest iOS version the app runs on. Keep 18.0 unless you need older devices — a lower number works on more iPhones and iPads.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 5)
                    Spacer(minLength: 0)
                }

                HStack(alignment: .bottom, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Initial version")
                        TextField("0.1.0", text: $initialVersion)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 108)
                            .accessibilityLabel("Initial app version")
                            .focused($focusedField, equals: .version)
                            .help("Initial version written to project.yml as MARKETING_VERSION (e.g. 0.1.0, 0.5.0 or 1.0.0). The build number starts at 1.")
                    }
                    Menu("Presets") {
                        Button("0.1.0") { initialVersion = "0.1.0" }
                        Button("0.5.0") { initialVersion = "0.5.0" }
                        Button("1.0.0") { initialVersion = "1.0.0" }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .controlSize(.small)
                    .padding(.bottom, 5)
                    .help("Quick version presets — 0.1.0, 0.5.0 or 1.0.0")
                    Text("The app version number people see. The build number starts at 1; you can bump it in Build & Install just before archiving or uploading to TestFlight.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 5)
                    Spacer(minLength: 0)
                }
                }

                if experiencePolicy.showsAppCategories {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel("App categories")
                    Menu {
                        ForEach(AppCategory.allCases) { category in
                            Button {
                                toggleAppCategory(category)
                            } label: {
                                Label(category.displayName, systemImage: selectedAppCategories.contains(category.rawValue) ? "checkmark" : "")
                            }
                        }
                        Divider()
                        Button("Clear Categories") { clearAppCategories() }
                            .disabled(selectedAppCategories.isEmpty)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "tag")
                                .foregroundStyle(.secondary)
                            Text(appCategorySummary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: 360, alignment: .leading)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Optional App Store categories for this app. Click to select or deselect categories; the selection (including none) is saved in settings.sqlite3 and the .iosproject draft.")
                    Text("Optional App Store categories. Select any that fit — or leave none; your selection is saved with the project in the database and the .iosproject draft.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
            }
        }
    }

    func refreshFrameworkRequirements() async {
        let frameworkID = effectiveFrameworkID
        let minimum = previewMinimum
        frameworkRequirementLoading = true
        let report = await Task.detached(priority: .userInitiated) {
            FrameworkRequirements.check(frameworkID: frameworkID, minimumIOS: minimum)
        }.value
        guard !Task.isCancelled, effectiveFrameworkID == frameworkID, previewMinimum == minimum else { return }
        frameworkRequirementReport = report
        frameworkRequirementLoading = false
    }

    func syncFrameworkPermissions() {
        let required = Set(FrameworkSupport.requiredPermissions(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs)))
        let removed = frameworkAutoPermissions.subtracting(required)
        if !removed.isEmpty { selectedPermissions.subtract(removed) }
        if !required.isEmpty { selectedPermissions.formUnion(required) }
        frameworkAutoPermissions = required
        if adaptMode, let adapted = adaptedProject, let stored = ProjectFileStore.project(folder: adapted.folder) {
            _ = SettingsDatabase.updateProjectFramework(projectID: stored.id, frameworkPluginID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs).sorted(), iphoneDuo: effectiveIPhoneDuo)
        }
    }

    func writeFoldableWebFilesIfMissing(folder: URL, appName: String) {
        let fm = FileManager.default
        let wwwCandidates = [
            folder.appendingPathComponent("\(appName)/www", isDirectory: true),
            folder.appendingPathComponent("www", isDirectory: true)
        ]
        guard let www = wwwCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return }
        let files = FrameworkScaffold.starterWebFiles(appName: appName, frameworkID: FrameworkSupport.capacitorID, iphoneDuo: true)
            .filter { $0.path.hasSuffix("foldable.css") || $0.path.hasSuffix("foldable.js") }
        for file in files {
            let target = www.appendingPathComponent((file.path as NSString).lastPathComponent)
            if !fm.fileExists(atPath: target.path) {
                try? file.contents.write(to: target, atomically: true, encoding: .utf8)
            }
        }
    }

    func frameworkInstallRemedy(_ remedy: FrameworkRequirement.Remedy) {
        frameworkInstalling = true
        frameworkInstallLog = []
        FrameworkRequirements.runInstall(remedy, onOutput: { line in
            frameworkInstallLog.append(line)
        }, completion: { success in
            frameworkInstalling = false
            if success { frameworkCheckRevision += 1 }
        })
    }

    @ViewBuilder
    var frameworksPanel: some View {
        if experiencePolicy.isAdvanced && (!enabledFrameworkPlugins.isEmpty || effectiveFrameworkID != nil) {
            panel("Framework", icon: "square.stack.3d.up.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    if adaptMode, adaptedProject != nil {
                        if let plugin = currentFramework {
                            Label("Existing project uses \(plugin.name) — the framework cannot be changed for an existing project. Device plugins can be updated below.", systemImage: plugin.iconName)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label("Existing project uses SwiftUI (Native). Framework plugins can be chosen for new projects only; native projects stay SwiftUI.", systemImage: "swift")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Picker("Framework", selection: Binding(
                            get: { frameworkPluginID ?? "__native__" },
                            set: { newValue in
                                let picked = newValue == "__native__" ? nil : newValue
                                frameworkPluginID = picked
                                selectedDevicePluginIDs = []
                                frameworkAutoPermissions = []
                                frameworkInstallLog = []
                                if let picked, FrameworkSupport.isFrameworkProject(picked) {
                                    // SwiftUI-only options do not apply to framework apps.
                                    selectedCapabilities = []
                                    selectedPackages = []
                                    includeTests = false
                                    lottieFiles = []
                                    lottieError = nil
                                }
                                syncFrameworkPermissions()
                            }
                        )) {
                            Text("SwiftUI (Native)").tag("__native__")
                            ForEach(enabledFrameworkPlugins) { plugin in
                                Text(plugin.name).tag(plugin.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 360, alignment: .leading)
                        .help("Choose SwiftUI (Native) or an enabled framework plugin from Settings → Frameworks (Advanced). Framework plugins are off by default.")
                    }

                    if let plugin = currentFramework {
                        Text(plugin.summary)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        // Requirement check for the chosen framework
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if frameworkRequirementLoading || frameworkRequirementReport.frameworkID != effectiveFrameworkID {
                                    ProgressView().controlSize(.mini)
                                    Text("Checking requirements…")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: frameworkReportReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(frameworkReportReady ? Color.green : Color.orange)
                                        .appFont(.caption)
                                    Text(frameworkReportReady ? "Requirements OK" : "Requirements not met")
                                        .appFont(.caption, weight: .semibold)
                                        .foregroundStyle(frameworkReportReady ? Color.green : Color.orange)
                                }
                                Spacer(minLength: 4)
                                Button("Recheck") { frameworkCheckRevision += 1 }
                                    .controlSize(.small)
                                    .help("Re-run the requirement checks for \(plugin.name).")
                                Button("Doctor…") { AppWindows.showSettings(tab: .tools) }
                                    .controlSize(.small)
                                    .help("Open Settings → Tools → Doctor & diagnostics")
                            }
                            if frameworkRequirementLoading || frameworkRequirementReport.frameworkID != effectiveFrameworkID {
                                Text("Running Node.js, npm and Xcode checks in the background — the window stays responsive.")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(frameworkRequirementReport.frameworkID == effectiveFrameworkID ? frameworkRequirementReport.items : []) { item in
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: item.satisfied ? "checkmark.circle" : "exclamationmark.circle")
                                        .foregroundStyle(item.satisfied ? Color.green : Color.orange)
                                        .appFont(.caption2)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("\(item.title): \(item.detail)")
                                            .appFont(.caption2)
                                        if let remedy = item.remedy, !item.satisfied {
                                            Text(remedyDetailText(remedy))
                                                .appFont(.caption2)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if let remedy = item.remedy, !item.satisfied {
                                        Button(remedy.buttonTitle) { frameworkInstallRemedy(remedy) }
                                            .controlSize(.small)
                                            .disabled(frameworkInstalling)
                                    }
                                }
                            }
                            if frameworkInstalling || !frameworkInstallLog.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text("Install output").appFont(.caption2, weight: .semibold)
                                        Spacer()
                                        if frameworkInstalling { ProgressView().controlSize(.mini) }
                                        Button("Clear") { frameworkInstallLog = []; frameworkInstalling = false }
                                            .controlSize(.mini)
                                    }
                                    ForEach(Array(frameworkInstallLog.suffix(10).enumerated()), id: \.offset) { _, line in
                                        Text(line.isEmpty ? " " : line)
                                            .appFont(.caption2, design: .monospaced)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                .padding(7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((frameworkReportReady ? Color.green : Color.orange).opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder((frameworkReportReady ? Color.green : Color.orange).opacity(0.20)))

                        if frameworkNeedsSelectionFromSettings && !adaptMode {
                            Label("This framework is not enabled in Settings → Frameworks. Enable it in Advanced settings or pick SwiftUI.", systemImage: "exclamationmark.triangle")
                                .appFont(.caption2)
                                .foregroundStyle(.orange)
                        }

                        if plugin.id == FrameworkSupport.capacitorID {
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(isOn: Binding(get: { iphoneDuoEnabled }, set: { iphoneDuoEnabled = $0 })) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("iPhone Duo foldable support").appFont(.caption, weight: .semibold)
                                        Text("@erkamyaman/capacitor-foldable 9 · FoldableBridgeViewController · foldable.css + foldable.js")
                                            .appFont(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                .help("Adds the @erkamyaman/capacitor-foldable npm plugin, fold-aware native bridge and www/foldable.css + www/foldable.js. Build with Xcode 27.1+ for the full iPhone Duo display.")
                                Text("Adds the open-source @erkamyaman/capacitor-foldable plugin to package.json, replaces the thin native bridge with FoldableBridgeViewController, and ships www/foldable.css + www/foldable.js. The coding agent is told to use --fold-* variables and fold-state APIs for iPhone Duo (both orientations) while keeping a responsive flat layout for every iPhone. Requires iOS 27.1 for fold state; build with Xcode 27.1+ for the full display.")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.07)))
                        } else if plugin.isWebFramework {
                            Label("iPhone Duo foldable support uses @erkamyaman/capacitor-foldable — choose Capacitor 9 to enable it.", systemImage: "rectangle.split.2x1")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if FrameworkSupport.isGodot(plugin.id) {
                            Label("The coding agent builds the app as a Godot 4 project in godot/ (GDScript 2.0, scenes, resources, project.godot). Godot projects are always iOS-only: only the iOS export preset is generated, and builds export it to ios-export/<AppName>.xcodeproj with the Godot iOS templates before xcodebuild runs. Requires Godot 4.3+ and iOS export templates. Tip: on the AI step, press the Godot game quick-start chip for a complete example.", systemImage: "gamecontroller.fill")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // Native Device Plugins picker (styled like PermissionPickerView)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Image(systemName: "puzzlepiece.extension.fill")
                                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Text("Native Device Plugins").appFont(.caption, weight: .semibold)
                                Text(devicePluginSummary).appFont(.caption2).foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                if !selectedDevicePluginIDs.isEmpty {
                                    Button("Clear") {
                                        selectedDevicePluginIDs = []
                                        syncFrameworkPermissions()
                                    }
                                    .controlSize(.small)
                                    .help("Clear the checked native device plugins")
                                }
                            }
                            Text(devicePluginHelpText)
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 5) {
                                ForEach(currentDevicePlugins) { device in
                                    Toggle(isOn: Binding(
                                        get: { selectedDevicePluginIDs.contains(device.id) },
                                        set: { on in
                                            if on { selectedDevicePluginIDs.insert(device.id) } else { selectedDevicePluginIDs.remove(device.id) }
                                            syncFrameworkPermissions()
                                        }
                                    )) {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(device.name).appFont(.caption2, weight: .semibold)
                                            Text(devicePackageLabel(device))
                                                .appFont(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                    .help(device.summary + (device.requiredPermissions.isEmpty ? "" : " Adds Info.plist keys automatically: " + device.requiredPermissions.flatMap(\.infoPlistKeys).joined(separator: ", ")))
                                }
                            }
                            .padding(8)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            if !selectedDevicePluginIDs.isEmpty {
                                let keys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
                                Text(keys.isEmpty ? "Info.plist: no usage-description keys are required for the selected plugins (notifications ask permission at runtime)." : "Info.plist keys added automatically: \(keys.joined(separator: ", ")).")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text(plugin.isWebFramework ? "The coding agent builds all UI in \(FrameworkSupport.webRoot(for: plugin.id))/ (index.html, styles.css, app.js) and uses only these native plugins. Checked plugins are saved per app in the project database and .iosproject draft." : (FrameworkSupport.isGodot(plugin.id) ? "Checked Godot plugins sync their privacy keys and export flags into godot/export_presets.cfg and are saved per app in the project database and .iosproject draft." : ""))
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    var devicePluginSummary: String {
        selectedDevicePluginIDs.isEmpty ? "None selected" : "\(selectedDevicePluginIDs.count) selected"
    }

    var devicePluginHelpText: String {
        if FrameworkSupport.isGodot(currentFramework?.id) {
            return "Check the Godot iOS plugins this app needs. Each checked plugin syncs its export flag and required Info.plist privacy keys into godot/export_presets.cfg automatically."
        }
        if currentFramework?.id == FrameworkSupport.webviewID {
            return "Check the lightweight Swift bridge handlers this app needs. WebViewBridge.swift implements only the checked handlers via window.webkit.messageHandlers.nativeBridge.postMessage({...})."
        }
        if currentFramework?.id == FrameworkSupport.tauriID {
            return "Check the official Tauri v2 plugins this app needs. Each checked plugin adds its Rust crate to src-tauri/Cargo.toml, its permissions to src-tauri/capabilities/default.json, and the required Info.plist privacy keys to the project — automatically."
        }
        if currentFramework?.id == FrameworkSupport.capacitorID {
            return "Check the official @capacitor/* plugins this app needs. Their npm packages and SPM products are added to package.json/project.yml, synced by npx cap sync ios, and required Info.plist privacy keys are added automatically."
        }
        return "Choose a framework plugin to pick native device plugins."
    }

    /// Short label under each device plugin: the npm package for Capacitor,
    /// the Rust crate for Tauri, the Godot iOS plugin/export flag, or the
    /// built-in Swift handler for WebView.
    func devicePackageLabel(_ device: FrameworkDevicePlugin) -> String {
        switch currentFramework?.id {
        case FrameworkSupport.tauriID:
            return device.rustCrate.map { "Rust · \($0)" } ?? "Built-in Rust handler"
        case FrameworkSupport.capacitorID:
            return device.npmPackage.map { "@capacitor · \($0)" } ?? "Built-in Swift handler"
        case FrameworkSupport.webviewID:
            return device.npmPackage.map { $0 } ?? "Built-in Swift handler"
        case FrameworkSupport.godotID:
            return "Godot iOS plugin / export flag"
        default:
            return device.npmPackage.map { $0 } ?? "Built-in Swift handler"
        }
    }

    func remedyDetailText(_ remedy: FrameworkRequirement.Remedy) -> String {
        switch remedy {
        case .installManagedNode:
            return "Install a private Node.js 24+ runtime in ~/Library/Application Support/iOS Build Assistant/Frameworks/node (no admin, easy to remove)."
        case .installManagedRust:
            return "Install a private Rust toolchain (Rust, Cargo, the iOS targets and tauri-cli) in ~/Library/Application Support/iOS Build Assistant/Frameworks/rust (no admin, easy to remove)."
        case .openURL(let url):
            return url.hasPrefix("itmsapps") ? "Update or install Xcode from the App Store." : "Open \(url) for the official installer."
        }
    }

    var spmPackagesPanel: some View {
        panel("Swift Packages (SPM)", icon: "shippingbox") {
            Text(selectedPackages.isEmpty ? "0 packages selected — add third-party Swift libraries only if you need them. SPM = Swift Package Manager." : "\(selectedPackages.count) package\(selectedPackages.count == 1 ? "" : "s") selected — added to project.yml and compiled into the app.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup(isExpanded: $packagesExpanded) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Add Swift Package Manager dependencies to project.yml (packages: and the app target dependencies:) before XcodeGen runs. Curated presets cover common Swift/iOS libraries; the AI agent can also request validated packages with ===PACKAGE: <https-github-url> | <version> | <product>=== declarations, logged in Agent output.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(SwiftPackageDependency.curated) { pkg in
                        Toggle(isOn: packageBinding(pkg)) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(pkg.name) · \(pkg.productName) · from \(pkg.fromVersion)")
                                    .appFont(.caption, weight: .semibold)
                                Text(pkg.summary)
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        .help("\(pkg.url) — written as package \(pkg.name) with product \(pkg.productName) from \(pkg.fromVersion)")
                    }
                    if lottiePackageSelected {
                        Divider().opacity(0.5)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles.rectangle.stack.fill")
                                    .foregroundStyle(appAccent)
                                Text("Lottie animations")
                                    .appFont(.caption, weight: .semibold)
                                Spacer(minLength: 4)
                                Text(lottieFiles.isEmpty ? "None uploaded" : "\(lottieFiles.count) uploaded")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text("Upload .json Lottie animations or .lottie dotLottie archives. Files are bundled in Resources/Lottie, added to the AI prompt and displayed with the Lottie SPM package.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button { chooseLottieFiles() } label: {
                                    Label("Upload Lottie File…", systemImage: "square.and.arrow.up")
                                }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(busy || lottieFiles.count >= LottieAnimationUpload.maxFiles)
                                .help("Choose a Lottie .json or .lottie animation to bundle in Resources/Lottie and use with the Lottie SPM package")
                                Text("Max \(LottieAnimationUpload.maxFiles) files · up to \(ByteCountFormatter.string(fromByteCount: Int64(LottieAnimationUpload.maxFileBytes), countStyle: .file)) each")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ForEach(lottieFiles) { file in
                                HStack(alignment: .center, spacing: 6) {
                                    Image(systemName: file.isDotLottie ? "shippingbox.fill" : "curlybraces.square.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(appAccent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.originalFileName)
                                            .appFont(.caption2, weight: .semibold)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Text("\(file.resourcePath) · \(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file))")
                                            .appFont(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer(minLength: 4)
                                    Button {
                                        lottiePreviewFile = file
                                    } label: {
                                        Image(systemName: "eye")
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                    .help("Preview this Lottie animation before building")
                                    .accessibilityLabel("Preview Lottie animation \(file.originalFileName)")
                                    Button {
                                        removeLottieFile(file)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                    .controlSize(.small)
                                    .disabled(busy)
                                    .help("Remove this uploaded Lottie animation from the project")
                                    .accessibilityLabel("Remove Lottie animation \(file.originalFileName)")
                                }
                                .padding(5)
                                .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            if let lottieError {
                                Label(lottieError, systemImage: "exclamationmark.triangle.fill")
                                    .appFont(.caption2)
                                    .foregroundStyle(.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if !customPackages.isEmpty {
                        Divider().opacity(0.5)
                        ForEach(customPackages) { pkg in
                            HStack(alignment: .top, spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(pkg.name) · \(pkg.productName) · from \(pkg.fromVersion)")
                                        .appFont(.caption, weight: .semibold)
                                    Text(pkg.url)
                                        .appFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                Button("Remove") { removePackage(pkg) }
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Remove this custom Swift package from the selected list")
                            }
                        }
                    }
                    Divider().opacity(0.5)
                    Text("Add a custom Swift package (HTTPS github.com URL, semantic version, Swift product name)")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("https://github.com/owner/repo.git", text: $customPackageURL)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Swift package URL")
                    HStack(spacing: 6) {
                        TextField("From version (e.g. 1.2.3)", text: $customPackageVersion)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityLabel("Swift package from version")
                        TextField("Product (e.g. Lottie)", text: $customPackageProduct)
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .accessibilityLabel("Swift package product name")
                    }
                    HStack(spacing: 8) {
                        Button("Add Package") { addCustomPackage() }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(customPackageURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || customPackageVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || customPackageProduct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Text("AI can request packages too; each one is validated (HTTPS GitHub URL + semantic version) and logged.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let packageError {
                        Text(packageError)
                            .appFont(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !selectedPackages.isEmpty {
                        Text("Selected: \(selectedPackages.map { "\($0.name) (\($0.productName))" }.joined(separator: ", "))")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(.secondary)
                    Text("Choose Swift packages")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Text(selectedPackages.isEmpty ? "None selected" : "\(selectedPackages.count) selected")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .help("Select curated SPM packages or add a custom GitHub package. Packages are written to project.yml and made available to the AI prompt; the AI can also request packages with validated ===PACKAGE:=== declarations.")
        }
    }

    var customPackages: [SwiftPackageDependency] {
        let curatedNames = Set(SwiftPackageDependency.curated.map { $0.name.lowercased() })
        return selectedPackages.filter { !curatedNames.contains($0.name.lowercased()) }
    }

    var lottiePackageSelected: Bool {
        selectedPackages.contains { $0.name.lowercased() == "lottie" || $0.productName.caseInsensitiveCompare("Lottie") == .orderedSame }
    }

    var activeLottieFiles: [LottieAnimationUpload] {
        lottiePackageSelected ? lottieFiles : []
    }

    func persistSelectedPackages() {
        SwiftPackageSelectionStore.save(selectedPackages)
        if autosaveReady && !adaptMode { scheduleAutosave(currentDraft) }
    }

    func packageBinding(_ pkg: SwiftPackageDependency) -> Binding<Bool> {
        Binding(
            get: { selectedPackages.contains { $0.name.lowercased() == pkg.name.lowercased() } },
            set: { isOn in
                if isOn {
                    selectedPackages = SwiftPackageDependency.merged(selectedPackages + [pkg])
                } else {
                    selectedPackages.removeAll { $0.name.lowercased() == pkg.name.lowercased() }
                }
                packageError = nil
                persistSelectedPackages()
            }
        )
    }

    func addCustomPackage() {
        let candidate = SwiftPackageDependency(
            name: SwiftPackageDependency.sanitizedPackageName(from: customPackageProduct),
            url: customPackageURL.trimmingCharacters(in: .whitespacesAndNewlines),
            fromVersion: customPackageVersion.trimmingCharacters(in: .whitespacesAndNewlines),
            productName: customPackageProduct.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if let issue = candidate.validationError {
            packageError = issue
            return
        }
        selectedPackages = SwiftPackageDependency.merged(selectedPackages + [candidate])
        customPackageURL = ""
        customPackageVersion = ""
        customPackageProduct = ""
        packageError = nil
        persistSelectedPackages()
    }

    func removePackage(_ pkg: SwiftPackageDependency) {
        selectedPackages.removeAll { $0.name.lowercased() == pkg.name.lowercased() }
        if pkg.name.lowercased() == "lottie" && !lottieFiles.isEmpty {
            lottieError = "Uploaded Lottie animations stay in this draft and are included again when the Lottie package is re-selected."
        }
        packageError = nil
        persistSelectedPackages()
    }

    func chooseLottieFiles() {
        let panel = NSOpenPanel()
        panel.title = "Upload Lottie Animation"
        panel.message = "Choose a Lottie .json or .lottie file to bundle in Resources/Lottie"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        var types: [UTType] = [.json]
        if let lottieType = UTType(filenameExtension: "lottie") { types.append(lottieType) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK else { return }
        var imported = 0
        for url in panel.urls {
            do {
                let item = try LottieAnimationUpload.make(from: url, existing: lottieFiles)
                lottieFiles.removeAll { $0.originalFileName.caseInsensitiveCompare(item.originalFileName) == .orderedSame }
                if adaptMode, let project = adaptedProject {
                    let resources = project.sourceRoot.appendingPathComponent("Resources", isDirectory: true)
                    let written = try item.write(to: resources)
                    appendAgentOutput("Lottie animation updated and copied into the project folder for the iOS app: \(written.path) (resource name \"\(item.resourceName)\").")
                }
                lottieFiles.append(item)
                imported += 1
                lottieError = nil
            } catch {
                lottieError = error.localizedDescription
                break
            }
        }
        if imported > 0 {
            lottieError = nil
            if adaptMode {
                persistPermissionsToAdaptProject()
                if let project = adaptedProject { syncAdaptedProjectToDatabase(folder: project.folder) }
            } else if autosaveReady {
                scheduleAutosave(currentDraft)
            }
        }
    }

    func removeLottieFile(_ file: LottieAnimationUpload) {
        lottieFiles.removeAll { $0.id == file.id }
        lottieError = nil
        if adaptMode, let project = adaptedProject {
            let target = project.sourceRoot.appendingPathComponent("Resources/Lottie", isDirectory: true).appendingPathComponent(file.fileName)
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.removeItem(at: target)
                appendAgentOutput("Lottie animation removed from the project folder: \(target.path)")
                syncAdaptedProjectToDatabase(folder: project.folder)
            }
            persistPermissionsToAdaptProject()
        } else if autosaveReady && !adaptMode {
            scheduleAutosave(currentDraft)
        }
    }

    /// Loads existing Lottie animations from an opened project's
    /// Resources/Lottie folder, falling back to files saved in its `.iosproject`
    /// draft when the folder is not materialized yet.
    func loadLottieFilesFromProject(_ project: AdaptableProject, fallback: [LottieAnimationUpload]?) -> [LottieAnimationUpload] {
        let folder = project.sourceRoot.appendingPathComponent("Resources/Lottie", isDirectory: true)
        let fm = FileManager.default
        let entries = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { ["json", "lottie"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var loaded: [LottieAnimationUpload] = []
        for url in entries {
            if let item = try? LottieAnimationUpload.make(from: url, existing: loaded) {
                loaded.append(item)
            }
        }
        if loaded.isEmpty, let fallback, !fallback.isEmpty {
            return fallback
        }
        return loaded
    }

    /// Copies uploaded/updated Lottie animations into the opened project's
    /// `<sourceRoot>/Resources/Lottie/` folder so the iOS app bundles the latest
    /// file immediately. The coding-agent prompt lists these resources and the
    /// Lottie usage instructions; the file is also linked on the next XcodeGen
    /// run when the project is regenerated.
    @discardableResult
    func syncLottieFilesToProject(_ project: AdaptableProject, files: [LottieAnimationUpload], announce: Bool = true) -> [String] {
        guard !files.isEmpty else { return [] }
        let resources = project.sourceRoot.appendingPathComponent("Resources", isDirectory: true)
        var written: [String] = []
        for file in files {
            do {
                let url = try file.write(to: resources)
                written.append(file.resourcePath)
                if announce {
                    appendAgentOutput("Lottie animation copied into the project folder for the iOS app: \(url.path) (resource name \"\(file.resourceName)\").")
                }
            } catch {
                lottieError = error.localizedDescription
                appendAgentOutput("Warning: could not copy Lottie animation \(file.fileName) into the project: \(error.localizedDescription)")
            }
        }
        return written
    }

    var capabilitiesPanel: some View {
        panel("Capabilities & Permissions", icon: "square.stack.3d.up") {
            DisclosureGroup(isExpanded: $capabilitiesExpanded) {
                capabilitiesDetailContent
            } label: {
                capabilitiesDisclosureLabel
            }
            .help("Toggle Apple entitlements, WidgetKit/Live Activities extensions and privacy permissions. Selected capabilities are saved in the project draft and passed to the coding agent.")
        }
    }

    var capabilitiesDisclosureLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.secondary)
            Text("Capabilities, services & privacy permissions")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(effectiveCapabilities.isEmpty ? "0 selected" : "\(effectiveCapabilities.count) selected")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    var capabilitiesDetailContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Enable optional Apple services. Entitlements are written to <AppName>.entitlements and referenced from project.yml; required Info.plist keys, a WidgetKit extension target and starter files are generated automatically.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if adaptMode {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "wand.and.stars")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Text(adaptBaseDraft == nil && adaptedProject == nil
                         ? "Open an existing project to see its current capabilities. Tick additional capabilities to add them when you apply changes."
                         : "Existing capabilities are detected from the project and shown ticked. Tick additional capabilities to add them to entitlements, project.yml, extensions and Capabilities/ code when you apply changes; existing capabilities and code are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(columns: capabilityGridColumns, alignment: .leading, spacing: 5) {
                ForEach(AppleCapability.serviceCases) { capability in
                    capabilityToggle(capability, isOn: capabilityBinding(capability))
                }
            }

            Divider().opacity(0.6)

            Text("Privacy permissions (Info.plist usage descriptions)")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: capabilityGridColumns, alignment: .leading, spacing: 5) {
                ForEach(AppleCapability.privacyCases) { capability in
                    capabilityToggle(capability, isOn: privacyCapabilityBinding(capability))
                }
            }

            if !adaptMode && !effectiveExtraSigningCapabilitiesForPanel.isEmpty {
                extraSigningPanel
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "checkmark.shield")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("Device-signed capabilities such as iCloud, Push Notifications, HealthKit, Associated Domains and Widgets require a matching Apple Developer Team ID and provisioning profile when signing for a real device. Simulator builds work without a team.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }

    var effectiveExtraSigningCapabilitiesForPanel: [AppleCapability] {
        AppleCapability.expanded(selected: selectedCapabilities).filter(\.requiresExtraSigning)
    }

    var extraSigningPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "signature")
                    .foregroundStyle(.secondary)
                Text("Extra signing needed")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Toggle("Add extra signing", isOn: $extraSigningEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Add extra signing for iCloud and other device capabilities")
            }
            Text(extraSigningCapabilities.map(\.shortName).joined(separator: ", "))
                .appFont(.caption2)
                .foregroundStyle(.secondary)
            Text("Extra signing covers iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets and Live Activities. In-App Purchase / StoreKit and privacy permissions need no extra signing.")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if extraSigningEnabled {
                Text("These capabilities are written to the entitlements file (or add a signed WidgetKit extension) and kept for real-device builds. Choose the Apple Developer Team used for signing. Xcode's command line cannot create an iCloud container or App ID capability, so enable the capability (and iCloud container) once for the App ID in Xcode › Signing & Capabilities or the Apple Developer portal; then device builds sign with it instead of removing it.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if xcodeTeams.isEmpty {
                    TextField("Team ID (optional, Xcode default if blank)", text: $extraSigningTeam)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Extra signing Team ID")
                } else {
                    Picker("Team", selection: $extraSigningTeam) {
                        Text("Xcode default team").tag("")
                        ForEach(xcodeTeams) { team in
                            Text(team.menuTitle).tag(team.id)
                        }
                    }
                    .accessibilityLabel("Extra signing Team")
                }
            } else {
                Text("Standard signing only — iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets and Live Activities are skipped and the app builds on a device without extra signing or extensions.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    func refreshSigningTeams() {
        DispatchQueue.global(qos: .userInitiated).async {
            let info = XcodeSigningReader.scan()
            DispatchQueue.main.async {
                xcodeTeams = info.teams
                if extraSigningTeam.isEmpty, let defaultTeam = info.defaultTeamID {
                    extraSigningTeam = defaultTeam
                }
            }
        }
    }

    var capabilityGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 188), spacing: 6, alignment: .leading)]
    }

    func capabilityToggle(_ capability: AppleCapability, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label(capability.shortName, systemImage: capability.symbolName)
                .appFont(.caption)
                .lineLimit(1)
        }
        .toggleStyle(.checkbox)
        .controlSize(.small)
        .help(capability.subtitle + capabilityHelpSuffix(capability))
    }

    func capabilityHelpSuffix(_ capability: AppleCapability) -> String {
        var parts: [String] = []
        if !capability.entitlementKeys.isEmpty {
            parts.append("Entitlements: " + capability.entitlementKeys.joined(separator: ", "))
        }
        if !capability.infoPlistKeys.isEmpty {
            parts.append("Info.plist: " + capability.infoPlistKeys.joined(separator: ", "))
        }
        if capability.requiresWidgetExtension {
            parts.append("Adds a WidgetKit app-extension target")
        }
        if capability.requiresTeamSigning {
            parts.append("Requires extra signing for real-device builds (Apple Developer Team / App ID entitlement or signed extension)")
        }
        return parts.isEmpty ? "" : "\n" + parts.joined(separator: " · ")
    }

    func normalizedCapabilities(_ value: Set<AppleCapability>) -> Set<AppleCapability> {
        var result = value
        if result.contains(.liveActivities) { result.insert(.widgets) }
        if !result.contains(.widgets) { result.remove(.liveActivities) }
        return result
    }

    func capabilityBinding(_ capability: AppleCapability) -> Binding<Bool> {
        Binding(get: {
            if capability == .healthKit {
                return selectedCapabilities.contains(.healthKit) || selectedPermissions.contains(.health)
            }
            return selectedCapabilities.contains(capability)
        }, set: { isOn in
            var updated = selectedCapabilities
            if isOn {
                updated.insert(capability)
                if capability == .liveActivities { updated.insert(.widgets) }
                if capability == .healthKit { selectedPermissions.insert(.health) }
                if capability.requiresExtraSigning { extraSigningEnabled = true }
            } else {
                updated.remove(capability)
                if capability == .widgets { updated.remove(.liveActivities) }
                if capability == .healthKit { selectedPermissions.remove(.health) }
            }
            let normalized = normalizedCapabilities(updated)
            selectedCapabilities = normalized
            handleCapabilitiesChanged(normalized)
        })
    }

    func privacyCapabilityBinding(_ capability: AppleCapability) -> Binding<Bool> {
        Binding(get: {
            guard let permission = capability.associatedPermission else { return false }
            if permission == .locationWhenInUse {
                return selectedPermissions.contains(.locationWhenInUse) || selectedPermissions.contains(.locationAlways)
            }
            return selectedPermissions.contains(permission)
        }, set: { isOn in
            guard let permission = capability.associatedPermission else { return }
            if isOn {
                selectedPermissions.insert(permission)
            } else {
                selectedPermissions.remove(permission)
            }
        })
    }

    var locationPanel: some View {
        panel("Save Location", icon: "folder") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Where should the new app folder live? Pick a parent folder; the app name is added automatically.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.secondary)
                    Text(displayPath(destination))
                        .appFont(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(destination.path)
                    Spacer(minLength: 6)
                    Button("Choose…") { chooseDestination() }
                        .controlSize(.small)
                        .help("Choose the folder where the new app folder and Xcode project will be created")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Folder that will be created").appFont(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(folderExists ? "Already exists" : "New folder")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(folderExists ? Color.red : Color.green)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((folderExists ? Color.red : Color.green).opacity(0.12), in: Capsule())
                    }
                    Text(displayPath(previewFolder))
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(folderExists ? Color.red : Color.primary.opacity(0.82))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(previewFolder.path)
                    Text(folderExists ? (folderHasOtherFiles ? "That folder already exists with other files. Choose another parent folder, or use Clean Folder… below to remove the leftover files first." : "That folder already exists but holds only a saved draft or app bookkeeping — it will be reused safely.") : "This folder does not exist yet. It will contain \(previewName).xcodeproj and the \(previewSummary.shortName) source files.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }
}

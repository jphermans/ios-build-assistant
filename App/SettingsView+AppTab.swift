import SwiftUI
import AppKit

// Moved from SettingsView.swift — same type, split for maintainability.
extension SettingsView {
    var appSettingsGuide: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16 * appFontScale, weight: .semibold))
                .foregroundStyle(appAccent)
                .frame(width: 28, height: 28)
                .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Make the app feel like yours").appFont(.callout, weight: .semibold)
                Text("Appearance and preferences save immediately. Set your organization identifier once for future Bundle IDs and choose whether your developer name and logo are included in new apps’ About screens. Text, font sizes and reset options live under the collapsed drawer below in Advanced.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    var aiSettingsGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(appAccent)
                Text("Set up AI in four short steps").appFont(.callout, weight: .semibold)
                Spacer(minLength: 4)
            }
            HStack(alignment: .top, spacing: 10) {
                aiGuideStep("1", "Pick a provider", "OpenAI, OpenRouter, DeepSeek, Codex and more.")
                aiGuideStep("2", "Paste your API key", "Stored only in the protected SQLite tokens table.")
                aiGuideStep("3", "Pick a model", "Fetch the live list or type a model ID.")
                aiGuideStep("4", "Press Save", "Then choose the saved choice for each prompt. No automatic routing.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    func aiGuideStep(_ number: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(number)
                    .font(.system(size: 9 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Color.accentColor, in: Circle())
                Text(title).appFont(.caption, weight: .semibold)
            }
            Text(detail)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var appearanceBinding: Binding<AppAppearance> {
        Binding(get: { appearanceMode }, set: { mode in
            appearanceMode = mode
            AppearanceStore.save(mode)
            status = SettingsStatus(message: "Appearance set to \(mode.rawValue).", isError: false)
        })
    }

    var fontSizeBinding: Binding<AppFontSize> {
        Binding(get: { preferences.prefs.fontSize }, set: { value in
            preferences.update { $0.fontSize = value }
            status = SettingsStatus(message: "Font size set to \(value.rawValue).", isError: false)
        })
    }

    var logFontSizeBinding: Binding<LogFontSize> {
        Binding(get: { preferences.prefs.logFontSize }, set: { value in
            preferences.update { $0.logFontSize = value }
            status = SettingsStatus(message: "Log font size set to \(value.rawValue).", isError: false)
        })
    }

    var confirmBeforeBuildBinding: Binding<Bool> {
        Binding(get: { preferences.prefs.confirmBeforeBuild }, set: { value in
            preferences.update { $0.confirmBeforeBuild = value }
            status = SettingsStatus(message: "Confirm before build turned \(value ? "on" : "off").", isError: false)
        })
    }

    var autoOpenOutputBinding: Binding<Bool> {
        Binding(get: { preferences.prefs.autoOpenOutput }, set: { value in
            preferences.update { $0.autoOpenOutput = value }
            status = SettingsStatus(message: "Reveal output after build turned \(value ? "on" : "off").", isError: false)
        })
    }

    var textPanel: some View {
        panel("Text & display", icon: "textformat.size") {
            VStack(alignment: .leading, spacing: 12) {
                fieldLabel("Font size")
                Picker("Font size", selection: fontSizeBinding) {
                    ForEach(AppFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 430)
                .help("Scales the interface text across every window immediately. Default follows the system text size.")

                fieldLabel("Build log & Agent output")
                Picker("Build log and Agent output font size", selection: logFontSizeBinding) {
                    ForEach(LogFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 330)
                .help("Changes the monospaced text in Build Log and the New Project Agent output panel.")
            }
        }
    }

    var behaviorPanel: some View {
        panel("Build behavior", icon: "hammer") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Confirm before starting a build", isOn: confirmBeforeBuildBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Show a summary of your build choices before the build starts when pressing Build. When off, Build starts immediately.")
                Toggle("Reveal output folder after a successful build", isOn: autoOpenOutputBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Open the timestamped run folder in Finder automatically when a build completes.")
            }
        }
    }

    var moreOptionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { showMoreOptions.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Label("Text, display & reset", systemImage: "slider.horizontal.3").appFont(.headline)
                    Spacer()
                    Text(showMoreOptions ? "Hide" : "Show").appFont(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10 * appFontScale, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showMoreOptions ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Text, display and reset options")
            .accessibilityHint(showMoreOptions ? "Collapse" : "Expand")
            if showMoreOptions {
                Divider().opacity(0.6)
                textPanel
                resetPanel
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    var resetPanel: some View {
        panel("Reset", icon: "arrow.counterclockwise") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button("Reset App Settings") { resetAppSettings() }
                    Text("Appearance, fonts and build behavior only. Developer identity and AI settings are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 12) {
                    Button("Clean Project Data…") { confirmCleanProjectData = true }
                        .help("Clear the New Project autosave, saved app icons and AI edit/fix backups so you can start completely fresh.")
                    Text("Clears the New Project autosave, saved app icons and AI edit/fix backups only. App Settings, AI Settings, tokens, saved provider/model choices, developer identity, Skills and MCP settings are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    func resetAppSettings() {
        appearanceMode = .system
        AppearanceStore.save(.system)
        AppearanceStore.apply(.system)
        themeModel.theme = .midnight
        preferences.update { $0 = AppPreferences() }
        status = SettingsStatus(message: "App settings and theme reset to defaults.", isError: false)
    }

    var developerPanel: some View {
        panel("Developer identity", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Developer")
                TextField("Developer or studio name", text: $developerName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 420)
                    .accessibilityLabel("Developer")
                    .onChange(of: developerName) { _, newValue in
                        let store = DeveloperIdentityStore()
                        guard newValue != store.loadName() else { return }
                        store.saveName(newValue)
                        status = SettingsStatus(
                            message: newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Developer name cleared." : "Developer name saved.",
                            isError: false
                        )
                    }
                Text("Saved immediately · included in .iosproject drafts and auto-save.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Include developer name and logo in new apps’ About screen", isOn: $includeDeveloperIdentityInAbout)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("When on, New Project adds the saved developer name and logo to generated SwiftUI starter apps and instructs the AI to include an About screen with this identity. Turn off to create apps without a developer credit or logo.")
                    .onChange(of: includeDeveloperIdentityInAbout) { _, newValue in
                        DeveloperIdentityStore().saveIncludeInAbout(newValue)
                        status = SettingsStatus(message: newValue ? "Developer name and logo will be included in new apps’ About screen." : "Developer name and logo will not be included in new apps.", isError: false)
                        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
                    }
                Text(includeDeveloperIdentityInAbout
                     ? "New apps include your developer name\(developerLogoPNG == nil ? "" : " and logo") in their About screen. Toggle off if you want apps without developer branding."
                     : "New apps will not include a developer credit or logo. Your saved name and logo stay here for later.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                fieldLabel("Developer logo")
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                        if let data = developerLogoPNG, let image = NSImage(data: data) {
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .padding(8)
                        } else {
                            Image(systemName: "photo")
                                .font(.system(size: 24 * appFontScale, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 70, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                    .accessibilityLabel(developerLogoPNG == nil ? "No developer logo selected" : "Developer logo preview")

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Button(developerLogoPNG == nil ? "Choose Logo…" : "Replace…") { chooseDeveloperLogo() }
                            Button("Remove") { removeDeveloperLogo() }
                                .disabled(developerLogoPNG == nil)
                        }
                        Text(developerLogoPNG == nil
                             ? "PNG or JPG · saved in the settings SQLite database, never in logs."
                             : "Saved in the settings SQLite database · never in logs.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    var appIdentityPanel: some View {
        panel("App identity", icon: "number.circle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Set your organization identifier once and every new app uses it for the Bundle ID (organization identifier + app name). Saved in settings.sqlite3 for later use. Example: com.yourname → com.yourname.MyApp.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                fieldLabel("Organization identifier (Bundle ID prefix)")
                HStack(spacing: 8) {
                    TextField(AppIdentityStore.defaultOrganization, text: $organizationIdentifier)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                        .accessibilityLabel("Organization identifier")
                        .help("Reverse-DNS prefix such as com.yourname or io.studio. Lowercase letters, digits, dots and hyphens; at least one dot.")
                        .onChange(of: organizationIdentifier) { _, newValue in
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard AppIdentityStore.isValidOrganization(trimmed) else { return }
                            if AppIdentityStore.saveOrganizationIdentifier(trimmed) {
                                status = SettingsStatus(message: "Organization identifier saved: \(trimmed). New apps use \(trimmed).YourApp.", isError: false)
                            }
                        }
                    Button("Use com.example") {
                        organizationIdentifier = AppIdentityStore.defaultOrganization
                        AppIdentityStore.resetOrganizationIdentifier()
                        status = SettingsStatus(message: "Organization identifier reset to com.example.", isError: false)
                    }
                    .controlSize(.small)
                    .disabled(organizationIdentifier == AppIdentityStore.defaultOrganization)
                }
                HStack(spacing: 6) {
                    Image(systemName: AppIdentityStore.isValidOrganization(organizationIdentifier) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(AppIdentityStore.isValidOrganization(organizationIdentifier) ? Color.green : Color.orange)
                        .appFont(.caption)
                    Text(AppIdentityStore.isValidOrganization(organizationIdentifier)
                         ? "Bundle ID preview: \(organizationIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)).YourApp"
                         : "Use a valid reverse-DNS prefix such as com.yourname or io.studio (letters, digits, dots and hyphens, at least one dot).")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    func chooseDeveloperLogo() {
        let panel = NSOpenPanel()
        panel.title = "Choose Developer Logo"
        panel.message = "Choose a PNG or JPG logo. It is stored in Application Support, not in generated project files or logs."
        panel.prompt = "Use Logo"
        panel.allowedContentTypes = DeveloperIdentityStore.allowedLogoTypes()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let png = try DeveloperIdentityStore().setLogo(from: url)
            developerLogoPNG = png
            status = SettingsStatus(message: "Developer logo saved to Application Support.", isError: false)
        } catch {
            status = SettingsStatus(message: "Could not use developer logo: \(error.localizedDescription)", isError: true)
        }
    }

    func removeDeveloperLogo() {
        DeveloperIdentityStore().removeLogo()
        developerLogoPNG = nil
        status = SettingsStatus(message: "Developer logo removed.", isError: false)
    }

    var experienceSetupPanel: some View {
        panel("Setup mode", icon: "person.2.wave.2") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose how much of the app you want to see. Both modes share the same projects, AI keys and saved settings; nothing is deleted when you switch. Easy hides technical tabs and build tweaks; Advanced shows everything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 10) {
                    ForEach(AppExperienceMode.allCases) { mode in
                        let selected = experience.mode == mode
                        Button {
                            experience.setMode(mode)
                            selectedTab = .app
                            showMoreOptions = false
                            status = SettingsStatus(message: "Setup mode set to \(mode.shortTitle).", isError: false)
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: mode.icon)
                                    .foregroundStyle(selected ? appAccent : .secondary)
                                    .font(.system(size: 16 * appFontScale, weight: .semibold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.title).appFont(.callout, weight: .semibold)
                                    Text(mode == .easy ? "Beginner — essentials only" : "Experienced — every setting and tool")
                                        .appFont(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(appAccent)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? appAccent.opacity(0.12) : .primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? appAccent.opacity(0.55) : .primary.opacity(0.08), lineWidth: selected ? 1.4 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(mode.summary)
                        .accessibilityLabel("\(mode.title) setup mode\(selected ? ", selected" : "")")
                    }
                }
                if experiencePolicy.isEasy {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(appAccent).appFont(.caption)
                        Text("Easy keeps App, AI and Publish settings. MCP, Terminal, Skills, External Agents, Automation, Build overrides and Tools are hidden. Switch to Advanced whenever you need them — your saved advanced settings are kept.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Switch to Advanced") {
                            experience.setMode(.advanced)
                            status = SettingsStatus(message: "Setup mode set to Advanced.", isError: false)
                        }
                        .controlSize(.small)
                        .help("Show every settings tab, build tweak and agent tool")
                    }
                    .padding(9)
                    .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
                }
            }
        }
    }

    var easyTextSizePanel: some View {
        panel("Text size", icon: "textformat.size") {
            VStack(alignment: .leading, spacing: 9) {
                fieldLabel("Font size")
                Picker("Font size", selection: fontSizeBinding) {
                    ForEach(AppFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 430)
                .help("Scales the interface text across every window immediately. Default follows the system text size.")
                Text("Build log font size, reset options and developer cleanup controls are available in Advanced mode.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var easyAIAdvancedNote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lock.shield").foregroundStyle(appAccent).appFont(.callout)
            VStack(alignment: .leading, spacing: 2) {
                Text("Advanced AI options are hidden in Easy mode")
                    .appFont(.caption, weight: .semibold)
                Text("Compatible provider endpoints, fallback chain, Codex CLI login/usage and multiple saved profiles are available in Advanced. The provider, key and model above are all you need to create and edit apps.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Switch to Advanced") {
                experience.setMode(.advanced)
                status = SettingsStatus(message: "Setup mode set to Advanced.", isError: false)
            }
            .controlSize(.small)
        }
        .padding(11)
        .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.14)))
    }

    var appearancePanel: some View {
        panel("Appearance", icon: "circle.lefthalf.filled") {
            VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Picker("Appearance", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 300)
                Text(appearanceMode == .system ? "Follows macOS. Changes apply to every window immediately." : "\(appearanceMode.rawValue) mode applies to every window immediately.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Toggle(isOn: $reduceMotion) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reduce motion").appFont(.caption, weight: .semibold)
                    Text("Turn off card, palette and sheet animations across the app (saved in settings.sqlite3).").appFont(.caption2).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .onChange(of: reduceMotion) { _, value in
                AppMotion.isReduced = value
                status = SettingsStatus(message: value ? "Reduce motion is on." : "Reduce motion is off.", isError: false)
            }
            .accessibilityLabel("Reduce motion")
            }
        }
    }

    var themePanel: some View {
        panel("Theme", icon: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Pick a colour theme for the whole app. Your choice is saved in settings.sqlite3 and restored the next time you open the app. Appearance above still decides whether the light or dark palette is shown.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 9)], alignment: .leading, spacing: 9) {
                    ForEach(AppTheme.allCases) { theme in
                        let selected = themeModel.theme == theme
                        Button {
                            themeModel.theme = theme
                            status = SettingsStatus(message: "Theme set to \(theme.title) and saved.", isError: false)
                        } label: {
                            HStack(spacing: 9) {
                                ZStack(alignment: .bottom) {
                                    HStack(spacing: 0) {
                                        Rectangle().fill(theme.darkCanvas)
                                        Rectangle().fill(theme.lightCanvas)
                                    }
                                    HStack(spacing: 0) {
                                        Rectangle().fill(theme.accentColor)
                                        Rectangle().fill(theme.accentForeground(for: .dark))
                                        Rectangle().fill(theme.accentForeground(for: .light))
                                    }
                                    .frame(height: 9)
                                }
                                .frame(width: 58, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.18)))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(theme.title).appFont(.callout, weight: .semibold)
                                    Text(theme.subtitle)
                                        .appFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(appAccent)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? appAccent.opacity(0.12) : .primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? appAccent.opacity(0.55) : .primary.opacity(0.08), lineWidth: selected ? 1.4 : 1))
                        }
                        .buttonStyle(.plain)
                        .help("\(theme.title) — \(theme.subtitle). Saved to settings.sqlite3 and restored on restart.")
                        .accessibilityLabel("\(theme.title) theme\(selected ? ", selected" : "")")
                    }
                }
            }
        }
    }
}

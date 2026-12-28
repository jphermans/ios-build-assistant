import SwiftUI

extension Notification.Name {
    static let toggleCommandPalette = Notification.Name("io.jphsystems.IOSBuildAssistant.toggleCommandPalette")
    /// Single palette action channel; object is "build", "stop", "kanban" or "doctor".
    static let paletteAction = Notification.Name("io.jphsystems.IOSBuildAssistant.paletteAction")
    static let settingsFoldAll = Notification.Name("io.jphsystems.IOSBuildAssistant.settingsFoldAll")
    static let helpOpenTopic = Notification.Name("io.jphsystems.IOSBuildAssistant.helpOpenTopic")
    static let openUpdateAvailable = Notification.Name("io.jphsystems.IOSBuildAssistant.updateAvailable")
}

struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let keywords: String
    let perform: @MainActor () -> Void

    var searchText: String {
        (title + " " + subtitle + " " + keywords).lowercased()
    }
}

/// ⌘K command palette: jump to any settings tab, page or common action.
@MainActor struct CommandPaletteView: View {
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var searchFocused: Bool
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent

    private var commands: [PaletteCommand] {
        var items: [PaletteCommand] = []
        items.append(PaletteCommand(id: "new", title: "New Project…", subtitle: "Start a new app", icon: "plus.square.on.square", keywords: "create wizard") {
            dismiss()
            AppWindows.showNewProject()
        })
        items.append(PaletteCommand(id: "start", title: "Go to Start Here", subtitle: "Back to the home screen", icon: "house", keywords: "home hub main") {
            dismiss()
            AppWindows.showStartScreen()
        })
        items.append(PaletteCommand(id: "build", title: "Build / Run", subtitle: "Start the build for the current project", icon: "hammer", keywords: "compile run install") {
            dismiss()
            NotificationCenter.default.post(name: .paletteAction, object: "build")
        })
        items.append(PaletteCommand(id: "stop", title: "Stop Build", subtitle: "Stop the running build", icon: "stop.circle", keywords: "cancel halt") {
            dismiss()
            NotificationCenter.default.post(name: .paletteAction, object: "stop")
        })
        items.append(PaletteCommand(id: "kanban", title: "Kanban", subtitle: "Open this project's Kanban board", icon: "rectangle.3.group", keywords: "queue tasks board ai queue") {
            dismiss()
            NotificationCenter.default.post(name: .paletteAction, object: "kanban")
        })
        items.append(PaletteCommand(id: "doctor", title: "Doctor", subtitle: "Check the project for problems", icon: "stethoscope", keywords: "diagnose health fix") {
            dismiss()
            NotificationCenter.default.post(name: .paletteAction, object: "doctor")
        })
        items.append(PaletteCommand(id: "devices", title: "Devices & Simulators", subtitle: "Manage simulators and devices", icon: "iphone.gen3", keywords: "simulator device boot") {
            dismiss()
            AppWindows.showDevicesSimulators()
        })
        items.append(PaletteCommand(id: "help", title: "Help Center", subtitle: "Guides and documentation", icon: "questionmark.circle", keywords: "docs guide manual") {
            dismiss()
            AppWindows.showHelp()
        })
        items.append(PaletteCommand(id: "about", title: "About iOS Build Assistant", subtitle: "Version and credits", icon: "info.circle", keywords: "version credits") {
            dismiss()
            AppWindows.showAbout()
        })
        items.append(PaletteCommand(id: "update", title: "Check for Updates…", subtitle: "Look for a newer release on GitHub", icon: "arrow.down.circle", keywords: "upgrade release version") {
            dismiss()
            Task { await UpdateChecker.interactiveCheck() }
        })
        for tab in SettingsTab.allCases {
            items.append(PaletteCommand(
                id: "settings-\(tab.rawValue)",
                title: "Settings → \(tab.paletteTitle)",
                subtitle: tab.paletteSubtitle,
                icon: tab.paletteIcon,
                keywords: "preferences \(tab.rawValue) settings",
                perform: {
                    dismiss()
                    AppWindows.showSettings(tab: tab)
                }
            ))
        }
        return items
    }

    private var filtered: [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return commands }
        let words = trimmed.split(separator: " ").map(String.init)
        return commands.filter { command in
            let text = command.searchText
            return words.allSatisfy { text.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Type a command or page…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15 * appFontScale))
                    .focused($searchFocused)
                    .onSubmit { run(filtered[safe: selection] ?? filtered.first) }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
                Text("esc").appFont(.caption2).foregroundStyle(.tertiary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Divider()
            if filtered.isEmpty {
                VStack(spacing: 6) {
                    Text("No matching command").appFont(.callout, weight: .semibold)
                    Text("Try “settings”, “kanban”, “build” or “update”.").appFont(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(26)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, command in
                            Button { run(command) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: command.icon)
                                        .foregroundStyle(index == selection ? appAccent : .secondary)
                                        .frame(width: 20)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(command.title).appFont(.callout, weight: .semibold)
                                        Text(command.subtitle).appFont(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(index == selection ? appAccent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(command.id)
                        }
                    }
                    .padding(6)
                }
                .frame(height: 340)
            }
            Divider()
            HStack(spacing: 12) {
                Text("↑↓ move").appFont(.caption2).foregroundStyle(.secondary)
                Text("↵ run").appFont(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("⌘K toggles").appFont(.caption2).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .shadow(color: .black.opacity(0.28), radius: 26, y: 10)
        .onAppear { searchFocused = true; selection = 0 }
        .onChange(of: query) { _, _ in selection = 0 }
        .onKeyPress(.downArrow) { selection = min(max(0, selection + 1), max(0, filtered.count - 1)); return .handled }
        .onKeyPress(.upArrow) { selection = max(0, selection - 1); return .handled }
        .onKeyPress(.escape) { isPresented = false; return .handled }
    }

    private func run(_ command: PaletteCommand?) {
        guard let command else { return }
        command.perform()
    }

    private func dismiss() {
        isPresented = false
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}


extension SettingsTab {
    var paletteTitle: String {
        switch self {
        case .app: return "App Settings"
        case .ai: return "AI Settings"
        case .mcp: return "MCP Servers"
        case .terminal: return "Agent Terminal"
        case .skills: return "Agent Skills"
        case .externalAgents: return "External Agents"
        case .automation: return "Automation"
        case .build: return "Build"
        case .frameworks: return "Frameworks"
        case .tools: return "Tools"
        case .publish: return "Publish"
        case .sync: return "Backup & Sync"
        }
    }

    var paletteSubtitle: String {
        switch self {
        case .app: return "Appearance, theme, language and developer identity"
        case .ai: return "AI provider, models, keys and saved profiles"
        case .mcp: return "MCP servers and tools for the agent"
        case .terminal: return "Agent terminal, trusted folders and allowed commands"
        case .skills: return "Reusable agent skills"
        case .externalAgents: return "CLI, ACP and HTTP agents"
        case .automation: return "Hooks, slash commands, automations, budgets and usage"
        case .build: return "Clean builds, quiet output and .xcresult bundles"
        case .frameworks: return "Vanilla WebView, Capacitor and Tauri plugins"
        case .tools: return "Doctor diagnostics, preset bundles and shared commands"
        case .publish: return "App Store Connect API key and TestFlight upload"
        case .sync: return "Backups, settings copies, snapshots and diagnostics"
        }
    }

    var paletteIcon: String {
        switch self {
        case .app: return "app.badge.fill"
        case .ai: return "sparkles"
        case .mcp: return "puzzlepiece.fill"
        case .terminal: return "terminal.fill"
        case .skills: return "wand.and.stars"
        case .externalAgents: return "person.crop.circle.badge.checkmark"
        case .automation: return "gearshape.2.fill"
        case .build: return "hammer.circle.fill"
        case .frameworks: return "square.stack.3d.up.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .publish: return "paperplane.fill"
        case .sync: return "arrow.triangle.2.circlepath.icloud.fill"
        }
    }
}

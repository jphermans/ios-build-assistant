import SwiftUI

/// Per-project MCP and Agent Skills activation sheet. Global Settings → MCP
/// and Settings → Skills provide the defaults; this sheet only stores overrides
/// for one project folder (or the new project being created), leaving the
/// global configuration untouched.
@MainActor struct ProjectAgentAccessSheet: View {
    let projectName: String
    /// Existing project folder. When nil the overrides belong to a New Project
    /// draft and are persisted when that project is created.
    let folder: URL?
    @Binding var overrides: ProjectAgentOverrides
    var onChange: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    @State private var servers: [MCPServerConfig] = []
    @State private var skills: [AgentSkill] = []
    @State private var statusMessage: String?

    private var canvas: Color { appTheme.canvas(for: appearance) }
    private var globalUseMCP: Bool { MCPStore.useDuringGeneration }
    private var effectiveUseMCP: Bool { overrides.effectiveMCPEnabled(global: globalUseMCP) }
    private var effectiveServers: [MCPServerConfig] { overrides.applying(to: servers) }
    private var effectiveSkills: [AgentSkill] { overrides.applying(toSkills: skills) }
    private var activeServerCount: Int { effectiveServers.filter { $0.enabled && $0.hasEndpoint }.count }
    private var activeSkillCount: Int { effectiveSkills.filter(\.enabled).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    mcpSection
                    skillsSection
                }
                .padding(18)
            }
            .frame(maxHeight: 520)
            Divider()
            footer
        }
        .frame(width: 740)
        .background(canvas)
        .task { reload() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "puzzlepiece.extension.fill")
                .foregroundStyle(appAccent)
                .font(.system(size: 18 * appFontScale, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("MCP & Skills for \(projectName)")
                    .appFont(.title3, weight: .bold)
                Text(folder == nil
                     ? "Choose which globally configured MCP servers and skills apply to this new project. Global Settings stay untouched."
                     : "Choose which globally configured MCP servers and skills apply to this project. Global Settings stay untouched.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(18)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button { resetToGlobal() } label: {
                Label("Reset to Global Settings", systemImage: "arrow.counterclockwise")
            }
            .controlSize(.small)
            .disabled(overrides.isEmpty)
            .help("Remove every per-project MCP and skill override and follow Settings → MCP and Skills again")
            if let statusMessage {
                Text(statusMessage)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Text(overrides.isEmpty ? "Following global settings" : "\(overrides.mcpOverrideCount + overrides.skillOverrideCount) project override\(overrides.mcpOverrideCount + overrides.skillOverrideCount == 1 ? "" : "s")")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(overrides.isEmpty ? Color.secondary : appAccent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.primary.opacity(0.05), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var mcpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(icon: "network", title: "MCP servers", detail: "\(activeServerCount) of \(servers.count) active for this project")
            HStack(spacing: 8) {
                Toggle("Use MCP servers in this project", isOn: masterBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("Use MCP servers in this project")
                Text("Global default: \(globalUseMCP ? "On" : "Off")")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                if overrides.mcpEnabled != nil {
                    overrideBadge("Project: \(effectiveUseMCP ? "On" : "Off")")
                    Button("Use global") { setMCPEnabledOverride(nil) }
                        .controlSize(.mini)
                        .buttonStyle(.borderless)
                        .help("Follow the global MCP master switch again")
                }
                Spacer(minLength: 4)
            }
            .padding(9)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            if servers.isEmpty {
                Text("No MCP servers configured yet. Add servers in Settings → MCP; they will appear here for per-project activation.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if !effectiveUseMCP {
                    Label("MCP is off for this project — server switches are saved and apply when you turn it on.", systemImage: "info.circle")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(servers) { server in
                    mcpRow(server)
                    if server.id != servers.last?.id { Divider().opacity(0.45) }
                }
            }
        }
    }

    private func mcpRow(_ server: MCPServerConfig) -> some View {
        let overrideValue = overrides.mcpServers[server.id]
        let effective = overrides.effectiveServerEnabled(id: server.id, globalEnabled: server.enabled)
        return HStack(alignment: .top, spacing: 9) {
            Toggle("Enable \(server.name) for this project", isOn: serverBinding(server))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.top, 2)
                .accessibilityLabel("Enable \(server.name) for this project")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(server.name).appFont(.callout, weight: .semibold)
                    Text(server.transport.badge)
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.primary.opacity(0.07), in: Capsule())
                    if server.builtIn { builtInBadge() }
                }
                Text(server.endpointSummary)
                    .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text("Global: \(server.enabled ? "Enabled" : "Disabled")")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                    if overrideValue != nil {
                        overrideBadge("Project: \(effective ? "On" : "Off")")
                        Button("Use global") { setServerOverride(nil, for: server) }
                            .controlSize(.mini)
                            .buttonStyle(.borderless)
                            .help("Follow the global setting for \(server.name) again")
                    }
                }
            }
            Spacer(minLength: 4)
            if server.allowAgentTools {
                Label("Agent tools", systemImage: "wrench.and.screwdriver")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.primary.opacity(0.05), in: Capsule())
                    .help("Global setting allows the built-in agent to call this server's tools; this project switch still controls whether the server is active.")
            }
        }
        .padding(.vertical, 3)
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(icon: "book.closed", title: "Agent Skills", detail: "\(activeSkillCount) of \(skills.count) active for this project")
            if skills.isEmpty {
                Text("No skills available yet. Create skills in Settings → Skills; they will appear here for per-project activation.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(skills) { skill in
                    skillRow(skill)
                    if skill.id != skills.last?.id { Divider().opacity(0.45) }
                }
            }
        }
    }

    private func skillRow(_ skill: AgentSkill) -> some View {
        let overrideValue = overrides.skills[skill.id]
        let effective = overrides.effectiveSkillEnabled(id: skill.id, globalEnabled: skill.enabled)
        return HStack(alignment: .top, spacing: 9) {
            Toggle("Enable \(skill.name) for this project", isOn: skillBinding(skill))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.top, 2)
                .accessibilityLabel("Enable \(skill.name) for this project")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(skill.name).appFont(.callout, weight: .semibold)
                    if skill.builtIn { builtInBadge() }
                    if SkillsStore.isDeepSeekOnlySkill(id: skill.id) {
                        Text("DeepSeek only")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.12), in: Capsule())
                    }
                }
                Text("/\(skill.id)")
                    .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                    .foregroundStyle(.secondary)
                if !skill.description.isEmpty {
                    Text(skill.description)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 6) {
                    Text("Global: \(skill.enabled ? "Enabled" : "Disabled")")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                    if overrideValue != nil {
                        overrideBadge("Project: \(effective ? "On" : "Off")")
                        Button("Use global") { setSkillOverride(nil, for: skill) }
                            .controlSize(.mini)
                            .buttonStyle(.borderless)
                            .help("Follow the global setting for \(skill.name) again")
                    }
                }
            }
            Spacer(minLength: 4)
        }
        .padding(.vertical, 3)
    }

    private func sectionTitle(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .foregroundStyle(appAccent)
                .font(.system(size: 12 * appFontScale, weight: .semibold))
            Text(title).appFont(.headline, weight: .semibold)
            Text(detail)
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.05), in: Capsule())
        }
    }

    private func overrideBadge(_ text: String) -> some View {
        Text(text)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(appAccent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(appAccent.opacity(0.12), in: Capsule())
    }

    private func builtInBadge() -> some View {
        Text("Built-in")
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(appAccent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(appAccent.opacity(0.12), in: Capsule())
    }

    private var masterBinding: Binding<Bool> {
        Binding(get: { effectiveUseMCP }, set: { newValue in setMCPEnabledOverride(newValue) })
    }

    private func serverBinding(_ server: MCPServerConfig) -> Binding<Bool> {
        Binding(
            get: { overrides.effectiveServerEnabled(id: server.id, globalEnabled: server.enabled) },
            set: { newValue in setServerOverride(newValue, for: server) }
        )
    }

    private func skillBinding(_ skill: AgentSkill) -> Binding<Bool> {
        Binding(
            get: { overrides.effectiveSkillEnabled(id: skill.id, globalEnabled: skill.enabled) },
            set: { newValue in setSkillOverride(newValue, for: skill) }
        )
    }

    private func setMCPEnabledOverride(_ value: Bool?) {
        overrides.mcpEnabled = value
        statusMessage = "Saved for \(projectName)."
        persist()
    }

    private func setServerOverride(_ value: Bool?, for server: MCPServerConfig) {
        if let value {
            if value == server.enabled {
                overrides.mcpServers.removeValue(forKey: server.id)
            } else {
                overrides.mcpServers[server.id] = value
            }
        } else {
            overrides.mcpServers.removeValue(forKey: server.id)
        }
        statusMessage = "Saved \(server.name) for \(projectName)."
        persist()
    }

    private func setSkillOverride(_ value: Bool?, for skill: AgentSkill) {
        if let value {
            if value == skill.enabled {
                overrides.skills.removeValue(forKey: skill.id)
            } else {
                overrides.skills[skill.id] = value
            }
        } else {
            overrides.skills.removeValue(forKey: skill.id)
        }
        statusMessage = "Saved \(skill.name) for \(projectName)."
        persist()
    }

    private func resetToGlobal() {
        overrides = ProjectAgentOverrides()
        if let folder { ProjectAgentOverridesStore.clear(folder: folder) }
        statusMessage = "Following global MCP and Skills settings again."
        onChange?()
    }

    private func persist() {
        if let folder { ProjectAgentOverridesStore.save(overrides, folder: folder) }
        onChange?()
    }

    private func reload() {
        servers = MCPStore.load()
        skills = SkillsStore().load()
    }
}

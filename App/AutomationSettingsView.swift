import SwiftUI

/// Settings → Automation: plan approval gate, project instruction files, agent
/// hooks, custom slash commands and the token/usage dashboard.
@MainActor struct AutomationSettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appFontScale) private var appFontScale
    @State private var planApproval = SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true)
    @State private var projectInstructions = ProjectInstructionStore.isEnabled
    @State private var hooks: [AgentHook] = AgentHooksStore.load()
    @State private var commands: [AgentSlashCommand] = AgentSlashCommandStore.load()
    @State private var usage: [AgentUsageRecord] = AgentUsageStore.load()
    @State private var notice: String?

    private var totals: AgentUsageTotals { AgentUsageStore.totals(usage) }
    private var recentUsage: [AgentUsageRecord] { Array(usage.suffix(12).reversed()) }
    private var latestUsage: AgentUsageRecord? { usage.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Plan approval & project instructions", icon: "checklist", tint: appTheme.accentColor) {
                Toggle(isOn: $planApproval) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Review AI plan before writing files").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("After the coding agent returns its <plan> and file list in New Project or Edit with AI, show an Approve / Cancel dialog before writing anything. Also available as a toggle below the prompt.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: planApproval) { _, value in
                    SettingsDatabase.set(value, forKey: "agent.planApproval.v1")
                    notice = value ? "Plan approval is on — the next AI run asks before writing files." : "Plan approval is off — AI files are written directly."
                }
                Divider().opacity(0.4)
                Toggle(isOn: $projectInstructions) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Load project instruction files").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Reads AGENTS.md, CLAUDE.md, .cursorrules, .claude/CLAUDE.md and .github/copilot-instructions.md (plus nested AGENTS.md / CLAUDE.md up to two levels) from the project folder for Edit with AI and Fix with AI. Limits: 12,000 chars per file, 24,000 total, 8 files.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: projectInstructions) { _, value in
                    SettingsDatabase.set(value, forKey: ProjectInstructionStore.enabledKey)
                    notice = value ? "Project instruction files will be loaded on the next Edit/Fix with AI run." : "Project instruction files are ignored."
                }
            }

            card("Agent hooks", icon: "bolt.badge.clock", tint: .orange) {
                Text("Hooks are shell commands (/bin/zsh -lc) that run around agent tools. Opt-in: only enabled hooks run. PreToolUse exit code 2 blocks the tool and returns stderr to the agent; other exits and PostToolUse/Stop output are logged and appended as warnings. Input JSON is on stdin and in IOSBA_TOOL_ARGUMENTS; environment also provides IOSBA_HOOK_EVENT, IOSBA_HOOK_NAME, IOSBA_TOOL_NAME, IOSBA_TOOL_PATH, IOSBA_TOOL_RESULT, IOSBA_PROJECT_FOLDER and IOSBA_PROJECT_NAME.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { addHook() } label: { Label("Add Hook", systemImage: "plus") }.controlSize(.small)
                    Menu {
                        ForEach(AgentHooksStore.presets) { preset in
                            Button { addPreset(preset) } label: { Label(preset.name, systemImage: "wand.and.stars") }
                        }
                    } label: { Label("Add Preset…", systemImage: "wand.and.stars") }.controlSize(.small)
                    Button("Reset Presets") { AgentHooksStore.resetToPresets(); hooks = AgentHooksStore.load(); notice = "Hooks reset to the built-in presets." }.controlSize(.small)
                    Spacer()
                }
                if hooks.isEmpty {
                    Text("No hooks configured.").font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                }
                ForEach($hooks) { $hook in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $hook.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            TextField("Hook name", text: $hook.name).textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                let id = hook.id
                                hooks.removeAll { $0.id == id }
                                AgentHooksStore.save(hooks)
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Delete this hook")
                        }
                        HStack(spacing: 8) {
                            Picker("Event", selection: $hook.event) {
                                ForEach(AgentHookEvent.allCases) { event in Text(event.displayName).tag(event) }
                            }
                            .frame(maxWidth: 250)
                            TextField("Tools (empty/any, write*, terminal)", text: $hook.toolMatch)
                                .textFieldStyle(.roundedBorder)
                            Stepper(value: $hook.timeoutSeconds, in: 2...120, step: 2) {
                                Text("\(Int(hook.timeoutSeconds))s").monospacedDigit().font(.system(size: 13 * appFontScale))
                            }
                            .frame(width: 110)
                        }
                        Text("Command (/bin/zsh -lc)").font(.system(size: 12 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
                        TextEditor(text: $hook.command)
                            .font(.system(size: 12 * appFontScale, design: .monospaced))
                            .frame(minHeight: 54, maxHeight: 90)
                            .padding(3)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                }
                .onChange(of: hooks) { _, newValue in AgentHooksStore.save(newValue) }
            }

            card("Custom slash commands", icon: "terminal", tint: .purple) {
                Text("A command expands when it is the first token of the prompt in New Project or Edit with AI: /name arguments. $ARGUMENTS in the template is replaced with arguments; without $ARGUMENTS any arguments are appended as Additional instructions. Mid-prompt /skill-id mentions keep working. Names: lowercase letters, digits and hyphens.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        commands.append(AgentSlashCommand(name: "my-command", description: "Custom prompt template", template: "Instructions for the agent.\n\nFocus: $ARGUMENTS"))
                        AgentSlashCommandStore.save(commands)
                        notice = "Added custom slash command /my-command — rename it and edit the template."
                    } label: { Label("Add Command", systemImage: "plus") }.controlSize(.small)
                    Button("Reset Built-ins") { AgentSlashCommandStore.resetToDefaults(); commands = AgentSlashCommandStore.load(); notice = "Slash commands reset to the built-in defaults." }.controlSize(.small)
                    Spacer()
                }
                ForEach($commands) { $command in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $command.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            Text("/").font(.system(size: 15, weight: .bold, design: .monospaced)).foregroundStyle(.secondary)
                            TextField("command-name", text: $command.name).textFieldStyle(.roundedBorder).font(.system(size: 13, design: .monospaced))
                            if command.builtIn {
                                Text("built-in").font(.system(size: 11 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Color.primary.opacity(0.08), in: Capsule())
                            }
                            Button(role: .destructive) {
                                let id = command.id
                                commands.removeAll { $0.id == id }
                                AgentSlashCommandStore.save(commands)
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Delete this slash command")
                        }
                        TextField("Short description shown in the Commands menu", text: $command.description).textFieldStyle(.roundedBorder)
                        Text("Template — supports $ARGUMENTS").font(.system(size: 12 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
                        TextEditor(text: $command.template)
                            .font(.system(size: 12 * appFontScale, design: .monospaced))
                            .frame(minHeight: 64, maxHeight: 120)
                            .padding(3)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                }
                .onChange(of: commands) { _, newValue in AgentSlashCommandStore.save(newValue) }
            }

            card("Token usage & context", icon: "chart.bar.fill", tint: .green) {
                if usage.isEmpty {
                    Text("No AI usage recorded yet. Token counts appear after a provider/model call; OpenAI, Anthropic and Google usage fields are read from responses, and providers without usage are estimated from request/response size (marked est.). Free/local models cost $0; unknown models show no cost.")
                        .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 18) {
                        usageStat("Requests", "\(totals.requests)")
                        usageStat("Input tokens", totals.inputTokens.formatted())
                        usageStat("Output tokens", totals.outputTokens.formatted())
                        usageStat("Total tokens", totals.totalTokens.formatted())
                        usageStat("Est. cost", String(format: "$%.4f", totals.estimatedCostUSD))
                    }
                    if let latest = latestUsage {
                        let window = AgentUsageStore.contextWindow(provider: latest.provider, model: latest.model)
                        let fraction = window > 0 ? min(1.0, Double(latest.inputTokens) / Double(window)) : 0
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("Context window estimate").font(.system(size: 14 * appFontScale, weight: .semibold))
                                Spacer()
                                Text("\(latest.inputTokens.formatted()) / \(window.formatted()) tokens (\(Int(fraction * 100))%) · \(latest.provider) · \(latest.model)\(latest.estimated ? " · est." : "")")
                                    .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                            }
                            ProgressView(value: fraction).tint(fraction > 0.85 ? .orange : appTheme.accentColor)
                            Text("Estimate from the latest request input tokens and the model family's context window; a full conversation can use more than one request.")
                                .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                        }
                        .padding(9)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    let projectTotals = SettingsDatabase.allProjectUsage()
                    if !projectTotals.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Total tokens per project (saved in SQLite)").font(.system(size: 14 * appFontScale, weight: .semibold))
                            ForEach(projectTotals.prefix(10), id: \.project) { item in
                                HStack {
                                    Text(item.project).font(.system(size: 12 * appFontScale, weight: .medium)).lineLimit(1)
                                    Spacer()
                                    Text("\(item.requests) req · in \(item.inputTokens.formatted()) · out \(item.outputTokens.formatted()) · total \(item.totalTokens.formatted()) tokens · \(String(format: "$%.4f", item.costUSD))")
                                        .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(9)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    let byModel = AgentUsageStore.totalsByModel(usage)
                    if !byModel.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("By provider · model").font(.system(size: 14 * appFontScale, weight: .semibold))
                            ForEach(byModel.prefix(8), id: \.key) { item in
                                HStack {
                                    Text(item.key).font(.system(size: 12 * appFontScale, design: .monospaced)).lineLimit(1)
                                    Spacer()
                                    Text("\(item.totals.requests) req · in \(item.totals.inputTokens.formatted()) · out \(item.totals.outputTokens.formatted()) · \(String(format: "$%.4f", item.totals.estimatedCostUSD))")
                                        .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Recent requests").font(.system(size: 14 * appFontScale, weight: .semibold))
                        ForEach(recentUsage) { record in
                            HStack(spacing: 8) {
                                Text(record.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                                Text(record.project.isEmpty ? "—" : record.project).font(.system(size: 12 * appFontScale, weight: .medium)).lineLimit(1)
                                Text("\(record.provider) · \(record.model)").font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Text("in \(record.inputTokens.formatted()) · out \(record.outputTokens.formatted())" + (record.estimated ? " est." : "") + (record.priceAvailable ? " · " + String(format: "$%.4f", record.estimatedCostUSD) : " · cost —"))
                                    .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button(role: .destructive) {
                        AgentUsageStore.reset()
                        usage = []
                        notice = "Usage history cleared."
                    } label: { Label("Reset Usage History", systemImage: "trash") }
                    .controlSize(.small)
                }
            }

            if let notice {
                Label(notice, systemImage: "info.circle")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            hooks = AgentHooksStore.load()
            commands = AgentSlashCommandStore.load()
            usage = AgentUsageStore.load()
        }
    }

    private func card<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 19 * appFontScale, weight: .semibold))
                Text(title).font(.system(size: 18 * appFontScale, weight: .bold))
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
    }

    private func usageStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16 * appFontScale, weight: .bold)).monospacedDigit()
        }
    }

    private func addHook() {
        hooks.append(AgentHook(name: "New hook", event: .preToolUse, toolMatch: "terminal", command: "", enabled: true))
        AgentHooksStore.save(hooks)
    }

    private func addPreset(_ preset: AgentHook) {
        guard !hooks.contains(where: { $0.name == preset.name }) else {
            notice = "Preset “\(preset.name)” is already in the list."
            return
        }
        var copy = preset
        copy.id = UUID().uuidString.lowercased()
        copy.builtIn = true
        hooks.append(copy)
        AgentHooksStore.save(hooks)
        notice = "Added preset “\(preset.name)”."
    }
}

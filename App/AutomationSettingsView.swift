import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings → Automation: plan approval gate, project instruction files, agent
/// hooks, custom slash commands and the token/usage dashboard.
@MainActor struct AutomationSettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appFontScale) private var appFontScale
    @State private var planApproval = SettingsDatabase.bool(forKey: "agent.planApproval.v1", default: true)
    @State private var planOnly = AgentPlanPolicy.planOnly
    @State private var workspaceToolMaxRounds = AgentWorkspaceToolSettings.maxRounds
    @State private var projectInstructions = ProjectInstructionStore.isEnabled
    @State private var hooks: [AgentHook] = AgentHooksStore.load()
    @State private var commands: [AgentSlashCommand] = AgentSlashCommandStore.load()
    @State private var usage: [AgentUsageRecord] = AgentUsageStore.load()
    @State private var permissionRules: [AgentPermissionRule] = AgentPermissionRules.load()
    @State private var autoMode: Bool = AgentPermissionRules.autoMode
    @ObservedObject private var backgroundCenter = BackgroundSessionCenter.shared
    @State private var backgroundNotifications: Bool = BackgroundSessionCenter.notificationsEnabled
    @State private var notice: String?
    @State private var historyQuery = ""
    @State private var historyHits: [SessionHistorySearch.Hit] = []
    @State private var webSearchEnabled = AgentWebSearchSettings.isEnabled
    @State private var retryAttempts = AgentRequestRetry.maxAttempts
    @State private var automations: [AgentAutomation] = []
    @State private var autoName = ""
    @State private var autoCron = "0 8 * * 1-5"
    @State private var autoCardTitle = ""
    @State private var autoPrompt = ""
    @State private var autoAction: AgentAutomation.Action = .backlogCard
    @State private var autoFolder = ""
    @State private var autoProjectName = ""
    @State private var budgetUSD = AgentUsageStore.budgetUSD
    @State private var budgetStops = AgentUsageStore.budgetStopsRun
    @State private var automationsPaused = AgentAutomationStore.isPaused
    @State private var runHistory = AgentAutomationStore.history()
    @State private var reviewChanges = AgentChangeReview.isEnabled
    @State private var autoVerifyAfterEdit = ProjectQuickVerify.isEnabled
    @State private var appNotifications = AppNotifications.isEnabled
    @State private var usageMessage: String?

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
                Divider().opacity(0.4)
                Toggle(isOn: $planOnly) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Plan only — never write files until this is turned off").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Create/Edit with AI still asks the agent for its plan and prepared files, but nothing is written; the full plan and file list are shown in the live output so you can review or copy it first.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: planOnly) { _, value in
                    AgentPlanPolicy.planOnly = value
                    notice = value ? "Plan only is on — AI runs will not write files until you turn it off." : "Plan only is off — AI runs can write files normally."
                }
            }

            card("Workspace tool rounds", icon: "wrench.and.screwdriver.fill", tint: .orange) {
                Text("Maximum number of workspace tool turns the coding agent may execute before the app asks for a final answer. Default \(AgentWorkspaceToolSettings.defaultMaxRounds) rounds (range \(AgentWorkspaceToolSettings.minimumMaxRounds)–\(AgentWorkspaceToolSettings.maximumMaxRounds)). Increase it for very large reviews or multi-file edits; decrease it to stop earlier. Applies to API providers with native/text tool calling and Codex OAuth on the next AI run; the value is saved in SQLite under \(AgentWorkspaceToolSettings.maxRoundsKey).")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Stepper(value: $workspaceToolMaxRounds, in: AgentWorkspaceToolSettings.minimumMaxRounds...AgentWorkspaceToolSettings.maximumMaxRounds, step: 4) {
                        Text("Maximum workspace tool rounds: \(workspaceToolMaxRounds)")
                            .font(.system(size: 15 * appFontScale, weight: .semibold))
                    }
                    .onChange(of: workspaceToolMaxRounds) { _, value in
                        let clamped = AgentWorkspaceToolSettings.clamped(value)
                        if clamped != value { workspaceToolMaxRounds = clamped; return }
                        AgentWorkspaceToolSettings.maxRounds = clamped
                        notice = "Workspace tool limit set to \(clamped) rounds for the next AI run."
                    }
                    Button("Reset to \(AgentWorkspaceToolSettings.defaultMaxRounds)") {
                        workspaceToolMaxRounds = AgentWorkspaceToolSettings.defaultMaxRounds
                        AgentWorkspaceToolSettings.maxRounds = AgentWorkspaceToolSettings.defaultMaxRounds
                        notice = "Workspace tool limit reset to \(AgentWorkspaceToolSettings.defaultMaxRounds) rounds."
                    }
                    .controlSize(.small)
                    .disabled(workspaceToolMaxRounds == AgentWorkspaceToolSettings.defaultMaxRounds)
                }
            }

            card("Permission rules & auto mode", icon: "hand.raised.fill", tint: .red) {
                Text("Rules are checked in order before workspace file tools, terminal commands, MCP tools and web tools. First matching enabled rule wins: Allow runs without asking, Ask always prompts, Deny blocks the operation. Patterns support * and ? wildcards; without a wildcard a pattern matches by case-insensitive text. Auto mode lets unlisted safe/read operations and ordinary in-project writes run automatically while still asking for risky operations: deletes, move_path, non-read-only shell commands, web/MCP calls and secret or credential paths. Folder trust is still required for the Agent Terminal.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $autoMode) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto mode — run allowed/safe operations, ask only for risky ones").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Unlisted operations run without a prompt when they are read-only or ordinary workspace writes; deletes, non-read-only shell commands, web/MCP calls and secret paths still ask. Explicit Deny rules always block.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: autoMode) { _, value in
                    AgentPermissionRules.autoMode = value
                    notice = value ? "Auto mode is on — safe operations run automatically; risky ones still ask." : "Auto mode is off — normal approval prompts and project trust rules apply."
                }
                HStack(spacing: 8) {
                    Button {
                        permissionRules.append(AgentPermissionRule(name: "New rule", effect: .ask, scope: .shell, pattern: "git *"))
                    } label: { Label("Add Rule", systemImage: "plus") }.controlSize(.small)
                    Menu {
                        ForEach(Array(AgentPermissionRules.presets.enumerated()), id: \.offset) { _, preset in
                            Button(preset.name) {
                                var rule = preset
                                rule.id = UUID()
                                permissionRules.append(rule)
                            }
                        }
                    } label: { Label("Add Preset…", systemImage: "wand.and.stars") }.controlSize(.small)
                    Button("Clear Rules") {
                        permissionRules = []
                        notice = "Cleared all permission rules."
                    }.controlSize(.small)
                    Spacer()
                }
                if permissionRules.isEmpty {
                    Text("No permission rules yet. Auto mode is \(autoMode ? "on" : "off"); add a rule or preset to allow, ask or deny specific operations.")
                        .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                }
                ForEach($permissionRules) { $rule in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Toggle("", isOn: $rule.enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                            TextField("Rule name", text: $rule.name).textFieldStyle(.roundedBorder)
                            Button(role: .destructive) {
                                let id = rule.id
                                permissionRules.removeAll { $0.id == id }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help("Delete this permission rule")
                        }
                        HStack(spacing: 8) {
                            Picker("Effect", selection: $rule.effect) {
                                ForEach(AgentPermissionEffect.allCases) { effect in Text(effect.displayName).tag(effect) }
                            }
                            .frame(maxWidth: 130)
                            Picker("Scope", selection: $rule.scope) {
                                ForEach(AgentPermissionScope.allCases) { scope in Text(scope.displayName).tag(scope) }
                            }
                            .frame(maxWidth: 210)
                            TextField("Pattern (e.g. rm -rf*, *.env, git push*)", text: $rule.pattern)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 13 * appFontScale, design: .monospaced))
                        }
                        Text("\(rule.effect.explanation) · \(rule.scope.caption)")
                            .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                }
                .onChange(of: permissionRules) { _, newValue in AgentPermissionRules.save(newValue) }
            }

            card("Agent hooks", icon: "bolt.badge.clock", tint: .orange, defaultExpanded: false) {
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

            card("Custom slash commands", icon: "terminal", tint: .purple, defaultExpanded: false) {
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
                    Button { saveCommandsToProject() } label: { Label("Save to Project Folder…", systemImage: "folder") }.controlSize(.small)
                        .help("Write custom commands as .iosbuildassistant/commands/<name>.md so the project can keep them in git")
                    Button { importCommandsFromProject() } label: { Label("Load from Project Folder…", systemImage: "square.and.arrow.down") }.controlSize(.small)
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

            card("Background sessions & notifications", icon: "bell.badge.fill", tint: .blue) {
                Text("Builds, Create/Edit/Fix with AI and verification runs are tracked as background sessions. Each session records its project, status, summary and output tail in SQLite; you can keep working or close the main window while the task continues, then reopen its result from a notification or from the list below. A macOS notification is sent when a tracked task finishes or fails (permission is requested on first use). Tasks interrupted by quitting the app are marked interrupted on the next launch.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $backgroundNotifications) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notify when background tasks finish or fail").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Clicking a notification brings iOS Build Assistant forward and opens the session result sheet with its output.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: backgroundNotifications) { _, value in
                    BackgroundSessionCenter.notificationsEnabled = value
                    notice = value ? "Background task notifications are on." : "Background task notifications are off."
                }
                HStack(spacing: 8) {
                    Button { backgroundCenter.reopen(id: backgroundCenter.sessions.first?.id ?? UUID()) } label: { Label("Open Latest Result", systemImage: "doc.text.magnifyingglass") }
                        .controlSize(.small)
                        .disabled(backgroundCenter.sessions.isEmpty)
                    Button("Clear Finished") { backgroundCenter.clearFinished() }
                        .controlSize(.small)
                        .disabled(backgroundCenter.sessions.allSatisfy { $0.status == .running })
                    Spacer()
                }
                if backgroundCenter.sessions.isEmpty {
                    Text("No background sessions recorded yet. Start a build or an AI task to see it here.")
                        .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                } else {
                    ForEach(backgroundCenter.sessions.prefix(10)) { session in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: session.status == .running ? "arrow.triangle.2.circlepath" : session.status.icon)
                                .foregroundStyle(session.status == .running ? appTheme.accentColor : (session.status == .completed ? .green : .orange))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.title).font(.system(size: 13.5 * appFontScale, weight: .semibold)).lineLimit(1)
                                Text("\(session.kind.displayName) · \(session.status.displayName)" + (session.projectName.isEmpty ? "" : " · \(session.projectName)") + " · \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.system(size: 11.5 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
                                if !session.summary.isEmpty {
                                    Text(session.summary).font(.system(size: 11.5 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 4)
                            Button("View Result") { backgroundCenter.presentedSession = session }
                                .controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                    }
                }
            }

            AgentMemoryCenterView()

            card("Token usage & context", icon: "chart.bar.fill", tint: .green, defaultExpanded: false) {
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
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Session budget").font(.system(size: 14 * appFontScale, weight: .semibold))
                        HStack(spacing: 8) {
                            TextField("USD per AI run (0 = off)", value: $budgetUSD, format: .number.precision(.fractionLength(2)))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)
                                .onSubmit { saveBudget() }
                            Button("Save Budget") { saveBudget() }.controlSize(.small)
                            Toggle("Stop the run when the budget is reached", isOn: $budgetStops)
                                .toggleStyle(.switch).controlSize(.small)
                                .onChange(of: budgetStops) { _, value in
                                    AgentUsageStore.budgetStopsRun = value
                                    notice = value ? "Runs will stop when the session budget is reached." : "Runs only warn when the session budget is reached."
                                }
                        }
                        if budgetUSD > 0 {
                            let status = AgentUsageStore.budgetStatus(records: usage)
                            Text(String(format: "Spent this run: $%.4f of $%.2f budget", status.spent, budgetUSD)
                                 + (budgetStops ? " · stop mode" : " · warn only"))
                                .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                        }
                        Text("The budget applies to each AI run (Create, Edit, Fix, Kanban). A warning is logged at 80%; in stop mode the next provider call is refused until the run restarts or the budget is raised.")
                            .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    HStack(spacing: 8) {
                        Button { exportUsageCSV() } label: { Label("Export Usage CSV…", systemImage: "tablecells") }
                            .controlSize(.small)
                        Text("Per-project totals are also shown above (\(AgentUsageStore.totalsByProject(usage).count) project\(AgentUsageStore.totalsByProject(usage).count == 1 ? "" : "s")).")
                            .font(.system(size: 11.5 * appFontScale)).foregroundStyle(.secondary)
                        Spacer()
                    }
                    if let usageMessage {
                        Text(usageMessage).font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) {
                        AgentUsageStore.reset()
                        usage = []
                        notice = "Usage history cleared."
                    } label: { Label("Reset Usage History", systemImage: "trash") }
                    .controlSize(.small)
                }
            }

            card("Scheduled automations", icon: "calendar.badge.clock", tint: appTheme.accentColor, defaultExpanded: false) {
                Text("Add Kanban cards on a schedule while the app is open (5-field cron: minute hour day-of-month month day-of-week, e.g. 0 8 * * 1-5). Automations never call an AI provider by themselves — a Ready for AI card waits for your Run Queue.")
                    .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $automationsPaused) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pause all scheduled automations").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("While paused the 30-second scheduler does nothing; Run Now still works. Individual switches keep their state.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: automationsPaused) { _, value in
                    AgentAutomationStore.isPaused = value
                    notice = value ? "All scheduled automations paused." : "Scheduled automations resumed."
                }
                if automations.isEmpty {
                    Text("No automations yet.").font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(automations) { automation in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Toggle("", isOn: Binding(get: { automation.enabled }, set: { value in
                                        updateAutomation(automation.id) { $0.enabled = value }
                                    }))
                                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                                    Text(automation.name.isEmpty ? automation.cardTitle : automation.name)
                                        .font(.system(size: 13 * appFontScale, weight: .semibold)).lineLimit(1)
                                    Spacer()
                                    if let next = automation.nextRun() {
                                        Text("next: \(next.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                                    }
                                    Button("Run Now") { runAutomation(automation.id) }.controlSize(.mini)
                                    Button(role: .destructive) { deleteAutomation(automation.id) } label: { Image(systemName: "trash") }
                                        .controlSize(.mini).accessibilityLabel("Delete automation")
                                }
                                Text(automation.summary).font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                                let upcoming = AgentAutomationStore.nextRuns(for: automation, count: 3)
                                if !upcoming.isEmpty {
                                    Text("Next runs: " + upcoming.map { $0.formatted(date: .abbreviated, time: .shortened) }.joined(separator: ", "))
                                        .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                                }
                                if let outcome = automation.lastOutcome {
                                    Text("Last run: \(outcome)").font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                if !runHistory.isEmpty {
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Run history (newest \(AgentAutomationStore.maxHistory))").font(.system(size: 14 * appFontScale, weight: .semibold))
                        ForEach(runHistory.suffix(8).reversed()) { record in
                            HStack(alignment: .top, spacing: 6) {
                                Text(record.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary)
                                    .frame(width: 120, alignment: .leading)
                                Text(record.name + " — " + record.outcome)
                                    .font(.system(size: 11.5 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                    .onAppear { runHistory = AgentAutomationStore.history() }
                }
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("New automation").font(.system(size: 14 * appFontScale, weight: .semibold))
                    HStack(spacing: 8) {
                        TextField("Name (e.g. Daily test run)", text: $autoName).textFieldStyle(.roundedBorder)
                        TextField("0 8 * * 1-5", text: $autoCron).textFieldStyle(.roundedBorder).frame(width: 130)
                    }
                    HStack(spacing: 8) {
                        TextField("Card title (e.g. Run unit tests and fix failures)", text: $autoCardTitle).textFieldStyle(.roundedBorder)
                        Picker("", selection: $autoAction) {
                            ForEach(AgentAutomation.Action.allCases) { action in Text(action.title).tag(action) }
                        }
                        .labelsHidden().frame(width: 250)
                    }
                    TextField("Card prompt (optional — details for the AI when the card runs)", text: $autoPrompt).textFieldStyle(.roundedBorder)
                    HStack(spacing: 8) {
                        Text(autoFolder.isEmpty ? "No project folder selected" : "\(autoProjectName.isEmpty ? URL(fileURLWithPath: autoFolder).lastPathComponent : autoProjectName) — \(autoFolder)")
                            .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("Choose Project Folder…") { chooseAutomationFolder() }.controlSize(.small)
                        Button("Add Automation") { addAutomation() }
                            .controlSize(.small)
                            .disabled(autoCron.trimmingCharacters(in: .whitespaces).isEmpty || autoCardTitle.trimmingCharacters(in: .whitespaces).isEmpty || autoFolder.isEmpty || AgentCronExpression(autoCron) == nil)
                    }
                }
            }

            card("Change review, auto-verify & notifications", icon: "checkmark.shield.fill", tint: .teal, defaultExpanded: false) {
                Toggle(isOn: $reviewChanges) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Review changes before applying AI edits").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Before Edit with AI or Fix with AI writes files, show a diff sheet with per-file checkboxes: Apply Selected or Cancel. Kanban queue runs and automation cards apply directly.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: reviewChanges) { _, value in
                    SettingsDatabase.set(value, forKey: AgentChangeReview.settingKey)
                    notice = value ? "Changes will be reviewed before applying." : "AI edits apply directly again."
                }
                Divider().opacity(0.4)
                Toggle(isOn: $autoVerifyAfterEdit) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-verify Swift syntax after each AI edit").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Right after files are written, run swiftc -parse on the changed Swift files and log one result line (with up to three errors) in the live output; failures point to Fix with AI.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: autoVerifyAfterEdit) { _, value in
                    SettingsDatabase.set(value, forKey: ProjectQuickVerify.settingKey)
                    notice = value ? "Auto-verify runs after every AI edit." : "Auto-verify skipped after AI edits."
                }
                Divider().opacity(0.4)
                Toggle(isOn: $appNotifications) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Build, automation and update notifications").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Send a macOS notification when a build finishes or fails, when an automation runs and when a newer release is found (checked at most once a day).")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .onChange(of: appNotifications) { _, value in
                    SettingsDatabase.set(value, forKey: AppNotifications.enabledKey)
                    notice = value ? "macOS notifications are on." : "macOS notifications are off."
                }
            }

            card("History search & provider resilience", icon: "clock.arrow.circlepath", tint: appTheme.accentColor, defaultExpanded: false) {
                Toggle(isOn: Binding(get: { webSearchEnabled }, set: { value in
                    webSearchEnabled = value
                    AgentWebSearchSettings.isEnabled = value
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Web search tool (websearch)").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Let the coding agent search the web with DuckDuckGo (no API key) for current documentation. Returns up to 5 title/URL/snippet results; off by default; still gated by the .web permission rules.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch).controlSize(.small)
                Stepper(value: Binding(get: { retryAttempts }, set: { value in
                    retryAttempts = AgentRequestRetry.clamped(value)
                    AgentRequestRetry.maxAttempts = retryAttempts
                }), in: AgentRequestRetry.minimumAttempts...AgentRequestRetry.maximumAttempts) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Provider request attempts: \(retryAttempts)").font(.system(size: 15 * appFontScale, weight: .semibold))
                        Text("Retries rate limits (429), 5xx errors, timeouts and unreachable-network errors with exponential backoff (2s → 10s, jitter) and honours Retry-After up to 15 minutes. Auth, bad-request and certificate failures are never retried; cancellation stops immediately.")
                            .font(.system(size: 13 * appFontScale)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .controlSize(.small)
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Search past sessions and transcripts").font(.system(size: 14 * appFontScale, weight: .semibold))
                    HStack(spacing: 8) {
                        TextField("Words to search for…", text: $historyQuery)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { runHistorySearch() }
                        Button("Search") { runHistorySearch() }.controlSize(.small)
                        if !historyHits.isEmpty {
                            Button("Clear") { historyQuery = ""; historyHits = [] }.controlSize(.small)
                        }
                    }
                    Text("Full-text search (SQLite FTS5) across saved Agent Terminal transcripts, finished background sessions and lessons. The same index powers the agent's search_past_sessions tool.")
                        .font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !historyHits.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(historyHits) { hit in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("[\(hit.kind)] \(hit.title)").font(.system(size: 12 * appFontScale, weight: .semibold)).lineLimit(1)
                                    Text(hit.snippet.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 11 * appFontScale)).foregroundStyle(.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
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
            webSearchEnabled = AgentWebSearchSettings.isEnabled
            retryAttempts = AgentRequestRetry.maxAttempts
            automations = AgentAutomationStore.load()
        }
    }

    private func card<Content: View>(_ title: String, icon: String, tint: Color, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        SettingsFoldPanel(
            foldID: "automation.\(SettingsFold.slug(title))",
            title: title,
            icon: icon,
            tint: tint,
            headerStyle: .boldTitle,
            defaultExpanded: defaultExpanded,
            padding: 16,
            radius: 14,
            surfaceOpacity: 0.065,
            strokeOpacity: 0.15,
            content: content
        )
    }

    private func usageStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 11 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16 * appFontScale, weight: .bold)).monospacedDigit()
        }
    }

    private func chooseAutomationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the project folder the automation should add Kanban cards to"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        autoFolder = folder.path
        let xcode = ProjectFileStore.findXcodeProject(in: folder)
        autoProjectName = xcode?.deletingPathExtension().lastPathComponent ?? folder.lastPathComponent
    }

    private func addAutomation() {
        let trimmedCron = autoCron.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AgentCronExpression(trimmedCron) != nil else {
            notice = "Invalid cron expression “\(trimmedCron)”. Use 5 fields, for example 0 8 * * 1-5."
            return
        }
        let title = autoCardTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !autoFolder.isEmpty else { return }
        let automation = AgentAutomation(
            name: autoName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? title : autoName.trimmingCharacters(in: .whitespacesAndNewlines),
            cron: trimmedCron,
            timeZoneID: TimeZone.current.identifier,
            projectFolder: autoFolder,
            projectName: autoProjectName,
            cardTitle: title,
            prompt: autoPrompt.trimmingCharacters(in: .whitespacesAndNewlines),
            action: autoAction
        )
        automations.append(automation)
        AgentAutomationStore.save(automations)
        notice = "Added automation “\(automation.name)” — next run \(automation.nextRun()?.formatted(date: .abbreviated, time: .shortened) ?? "never")."
        autoName = ""
        autoCardTitle = ""
        autoPrompt = ""
    }

    private func updateAutomation(_ id: String, _ change: (inout AgentAutomation) -> Void) {
        guard let index = automations.firstIndex(where: { $0.id == id }) else { return }
        change(&automations[index])
        AgentAutomationStore.save(automations)
    }

    private func deleteAutomation(_ id: String) {
        automations.removeAll { $0.id == id }
        AgentAutomationStore.save(automations)
    }

    private func runAutomation(_ id: String) {
        if let outcome = AgentAutomationScheduler.shared.runNow(id: id) {
            notice = outcome
            automations = AgentAutomationStore.load()
        }
    }

    private func runHistorySearch() {
        let query = historyQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { historyHits = []; return }
        historyHits = SessionHistorySearch.search(query: query, limit: 10)
        if historyHits.isEmpty { notice = "No history matches “\(query)” yet." }
    }

    private func saveCommandsToProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose the project folder that should contain .iosbuildassistant/commands/*.md"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        AgentSlashCommandStore.save(commands)
        ProjectSlashCommandStore.syncSQLiteCommands(to: folder)
        notice = "Saved custom commands to \(ProjectSlashCommandStore.folderName) in \(folder.lastPathComponent)."
    }

    private func importCommandsFromProject() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a project folder to load .iosbuildassistant/commands/*.md commands from"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        let disk = ProjectSlashCommandStore.load(projectFolder: folder)
        guard !disk.isEmpty else {
            notice = "No Markdown commands found in \(ProjectSlashCommandStore.folderName) inside \(folder.lastPathComponent)."
            return
        }
        var merged = AgentSlashCommandStore.load()
        for item in disk {
            let imported = AgentSlashCommand(name: item.name, description: item.description, template: item.template, enabled: true, builtIn: false)
            if let index = merged.firstIndex(where: { $0.name == imported.name }) {
                merged[index] = imported
            } else {
                merged.append(imported)
            }
        }
        AgentSlashCommandStore.save(merged)
        commands = AgentSlashCommandStore.load()
        notice = "Loaded \(disk.count) project command\(disk.count == 1 ? "" : "s") from \(folder.lastPathComponent)."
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

    private func saveBudget() {
        AgentUsageStore.budgetUSD = max(0, budgetUSD)
        budgetUSD = AgentUsageStore.budgetUSD
        notice = budgetUSD > 0
            ? String(format: "Session budget set to $%.2f per AI run.", budgetUSD)
            : "Session budget cleared (no limit)."
    }

    private func exportUsageCSV() {
        let panel = NSSavePanel()
        panel.title = "Export Usage CSV"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "ios-build-assistant-usage.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try AgentUsageStore.csv(records: usage).write(to: url, atomically: true, encoding: .utf8)
            usageMessage = "Exported \(usage.count) usage record\(usage.count == 1 ? "" : "s") to \(url.path)."
        } catch {
            usageMessage = "Could not export CSV: \(error.localizedDescription)"
        }
    }

}

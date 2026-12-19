import SwiftUI

/// Complete Free Router view: free-first automatic pool across every provider
/// with a saved key, live ranked free models with smart health scores, monthly
/// free usage estimates, and the ordered paid-tier fallback chain.
struct FreeRouterView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance

    @State private var freeFirstEnabled = FreeModelRouterStore.freeFirstEnabled
    @State private var crossProviderEnabled = FreeModelRouterStore.crossProviderEnabled

    @State private var loading = false
    @State private var progressText = ""
    @State private var poolModels: [PoolModel] = []
    @State private var providerSummaries: [ProviderSummary] = []
    @State private var lastChecked: Date?
    @State private var loadError: String?
    @State private var refreshToken = UUID()
    @State private var quotaRevision = 0
    @State private var usageRevision = 0
    @State private var catalogRevision = 0
    @State private var catalogError: String?
    @State private var showingProviderKeys = false

    @State private var paidTiers: [PaidTierConfig] = PaidTierStore.load()
    @State private var newPaidProvider: AIProviderKind = .openRouter
    @State private var newPaidModel = ""
    @State private var paidModels: [ProviderModel] = []
    @State private var paidLoading = false
    @State private var paidError: String?
    @State private var paidLoadToken = UUID()

    // Task/prompt-aware selection + "speak with the selected model"
    @State private var taskPrompt = ""
    @State private var taskOverrideRaw = "Auto"
    @State private var speaking = false
    @State private var speakReply = ""
    @State private var speakError: String?
    @State private var spokeLabel = ""
    @State private var spokeTask: AgentTaskKind = .createApp
    @State private var speakLog: [String] = []
    @State private var lastTaskSelection: FreeRouterTaskSelection? = FreeRouterTaskStore.last

    private struct PoolModel: Identifiable, Equatable {
        let provider: AIProviderKind
        let model: String
        let priority: Int
        let isFree: Bool
        let usedTokens: Int
        let quota: QuotaExhaustion?
        let score: FreePoolScore
        var id: String { "\(provider.rawValue)|\(model.lowercased())" }
        var label: String { "\(provider.rawValue) · \(model)" }
    }

    private struct ProviderSummary: Identifiable, Equatable {
        let provider: AIProviderKind
        let hasKey: Bool
        let modelCount: Int
        let usedTokens: Int
        let budgetTokens: Int?
        let quota: QuotaExhaustion?
        let isCurrent: Bool
        let error: String?
        var id: String { provider.rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    routingControls
                    taskPromptSection
                    usageDashboardSection
                    providerPoolSection
                    rankedModelsSection
                    paidTiersSection
                    footnote
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .background(canvas)
        .frame(width: 1040, height: 760)
        .sheet(isPresented: $showingProviderKeys, onDismiss: { refreshPool(forceCatalog: true) }) {
            ProviderKeysView()
        }
        .onAppear {
            refreshPool()
            paidTiers = PaidTierStore.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .freeCatalogChanged)) { _ in
            catalogRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .freeQuotaChanged)) { _ in
            quotaRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .freeUsageChanged)) { _ in
            usageRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .freeRouterTaskChanged)) { _ in
            lastTaskSelection = FreeRouterTaskStore.last
        }
    }

    private var currentAISettings: AISettings { AISettingsStore.load() }

    /// Same macOS appearance canvas as AI Settings so the dark mode background
    /// (#11171F slate) and light mode background match every other view.
    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.horizontal.circle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Free-first Router")
                    .appFont(.title3, weight: .bold)
                Text("Use free tokens from every connected provider as long as possible, then fall back to your paid tiers.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if loading {
                ProgressView().controlSize(.small)
                Text(progressText)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if let lastChecked {
                Text("Checked \(lastChecked.formatted(date: .omitted, time: .shortened))")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Button { refreshPool(forceCatalog: true) } label: {
                Label(loading ? "Refreshing…" : "Refresh", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(loading)
            .help("Re-check every free-tier provider with a saved API key and rerank the free pool")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Reset health & usage") {
                FreeModelHealthStore.resetAll()
                FreeUsageStore.resetAll()
                refreshPool()
            }
            .controlSize(.small)
            .help("Clear learned model health scores, estimated monthly usage and retry all free models with a fresh ranking")
            Button("Reset quota marks") {
                FreeQuotaStore.resetAll()
                quotaRevision += 1
            }
            .controlSize(.small)
            .help("Clear all no-free-tokens icons and cooldown marks so marked models are tried again")
            Spacer()
            Text("Tokens stay in the protected token file · never shown here")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private var routingControls: some View {
        card("How the router works", icon: "slider.horizontal.3") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Use free models first across all connected providers", isOn: $freeFirstEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: freeFirstEnabled) { _, value in
                        FreeModelRouterStore.setFreeFirstEnabled(value)
                        if value { FreeModelRouterStore.setEnabled(true) }
                        refreshPool()
                    }
                    .help("Before using a paid primary model, try the best-ranked free model from every provider that has a saved API key. When the selected model is already free it is still tried first.")
                caption("Keeps token use free for as long as possible. The pool is ranked by reliability, speed, recent failures/rate limits and estimated monthly headroom; each run stops trying a model after a quota, rate-limit, timeout or 404 error and moves to the next free candidate.")

                Toggle("Switch to another free provider when one runs out", isOn: $crossProviderEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: crossProviderEnabled) { _, value in
                        FreeModelRouterStore.setCrossProviderEnabled(value)
                    }
                    .help("Sweep free models from other free-tier providers that have a saved API key when the current provider has no free tokens left.")
                caption(crossProviderCaption)

                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "lock.shield.fill").foregroundStyle(.orange).appFont(.caption2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Paid models always require approval").appFont(.caption, weight: .semibold)
                        caption("App creation uses only free providers and free models automatically. When every free model/provider is exhausted, the app asks permission and shows your configured paid tiers in order. A paid selected primary model also requires approval — no paid model is ever called silently.")
                    }
                }
                .padding(8)
                .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.18)))

                Toggle("Auto-switch through free models on failure", isOn: Binding(
                    get: { FreeModelRouterStore.isEnabled },
                    set: { FreeModelRouterStore.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("Retry the next free model on quota exhaustion, rate limit, timeout, unavailable model or unusable output. Turning this off disables all automatic switching.")
                caption("Recommended on. Manual free-model lists from AI Settings are still honoured first; automatic discovery adds the rest of each provider's free catalog.")
            }
        }
    }

    private var crossProviderCaption: String {
        let providers = AIProviderKind.allCases.filter { kind in
            kind.supportsFreeTierFallback && kind != currentAISettings.provider && savedKeyExists(for: kind)
        }
        if !crossProviderEnabled {
            return "Cross-provider fallback is off — only \(currentAISettings.provider.rawValue)'s free models are tried."
        }
        if providers.isEmpty {
            return "No other free-tier provider has a saved API key yet. Add keys for providers such as Google Gemini, Groq, Cerebras, Mistral, NVIDIA NIM, Qwen, Zhipu, Cloudflare, Cohere, Hugging Face or SiliconFlow to stack free tiers."
        }
        return "Free providers with saved keys: \(providers.map(\.rawValue).joined(separator: ", "))."
    }

    // MARK: - Task/prompt-aware selection

    private var routedTaskKind: AgentTaskKind {
        if taskOverrideRaw != "Auto", let kind = AgentTaskKind(rawValue: taskOverrideRaw), kind != .general {
            return kind
        }
        let prompt = taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty { return .createApp }
        return AgentTaskClassifier.classifyPrompt(prompt)
    }

    private var taskDetectionExplain: String {
        let task = routedTaskKind
        if taskOverrideRaw != "Auto" {
            return "Task set manually to \(task.rawValue). \(task.explanation)"
        }
        if taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "No prompt entered yet — ranking for Create app. Type a prompt and the task is detected automatically. \(task.explanation)"
        }
        return "Detected from the prompt: \(task.rawValue). \(task.explanation)"
    }

    private func taskScore(for item: PoolModel) -> FreePoolScore {
        FreeModelHealthStore.score(provider: item.provider, model: item.model, task: routedTaskKind)
    }

    private func taskFit(for item: PoolModel) -> (fit: Double, reason: String) {
        FreeModelHealthStore.taskFit(provider: item.provider, model: item.model, task: routedTaskKind)
    }

    private var selectedForTask: PoolModel? {
        let sorted = rankedPoolModels
        return sorted.first(where: { quotaEntry($0) == nil }) ?? sorted.first
    }

    private var taskPromptSection: some View {
        let task = routedTaskKind
        let selected = selectedForTask
        let selectedFit = selected.map { taskFit(for: $0) }
        let selectedScore = selected.map { taskScore(for: $0) }
        return card("Task & prompt — select and speak with a model", icon: "text.bubble.fill") {
            VStack(alignment: .leading, spacing: 9) {
                caption("Type or paste a task/prompt. The router detects the task and selects free models for it using model type (Code/Image/Other), coding/reasoning or fast/lightweight signals, FreeLLMAPI catalog intelligence/speed ranks and learned health. App creation, editing and build fixes always stay on free providers/models automatically.")
                TextField("Describe the task or prompt — e.g. “Build a SwiftUI habit tracker” or “Fix the compiler error in ContentView.swift”…", text: $taskPrompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)
                    .appFont(.callout)
                    .accessibilityLabel("Task prompt for router model selection")
                HStack(alignment: .center, spacing: 8) {
                    Picker("Task", selection: $taskOverrideRaw) {
                        Text("Auto-detect").tag("Auto")
                        ForEach(AgentTaskKind.allCases.filter { $0 != .general }) { kind in
                            Text(kind.rawValue).tag(kind.rawValue)
                        }
                    }
                    .frame(width: 190)
                    .controlSize(.small)
                    Label(task.rawValue, systemImage: task.symbolName)
                        .appFont(.caption, weight: .semibold)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                    Spacer(minLength: 6)
                    Button { speakWithSelectedModel() } label: {
                        Label(speaking ? "Speaking…" : "Select & Speak", systemImage: speaking ? "waveform" : "play.circle.fill")
                    }
                    .controlSize(.regular)
                    .disabled(speaking || selected == nil || taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Select the best free model for this task/prompt, send the prompt to it, and show its reply")
                }
                Text(taskDetectionExplain)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let selected, let selectedFit, let selectedScore {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "scope").foregroundStyle(Color.accentColor)
                            Text("Selected for \(task.rawValue): \(selected.label)")
                                .appFont(.callout, weight: .semibold)
                                .lineLimit(1)
                            modelCategoryBadge(ModelCatalog.classifyCategory(id: selected.model, name: nil, description: nil))
                            Spacer(minLength: 6)
                            Text(String(format: "fit %.2f · score %.2f", selectedFit.fit, selectedScore.score))
                                .appFont(.caption, weight: .semibold, monospacedDigit: true)
                                .foregroundStyle(.secondary)
                        }
                        Text("Why this model: \(selectedFit.reason).")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.accentColor.opacity(0.28)))
                } else {
                    caption(loading ? "Loading free models from providers with saved keys…" : "No free model in the pool yet. Save a free-tier provider key in All Providers & API Keys and press Refresh.")
                }
                if let lastTaskSelection {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Last agent run: \(lastTaskSelection.task.rawValue) → \(lastTaskSelection.label) (fit \(String(format: "%.2f", lastTaskSelection.fit)) — \(lastTaskSelection.fitReason))", systemImage: "waveform.path.ecg")
                            .appFont(.caption, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        if !lastTaskSelection.promptSummary.isEmpty {
                            Text("Prompt: “\(lastTaskSelection.promptSummary)” · \(lastTaskSelection.timestamp.formatted(date: .omitted, time: .shortened))")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                if let latestLog = speakLog.first {
                    Label(latestLog, systemImage: "speaker.wave.2.fill")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let speakError {
                    Label(speakError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !speakReply.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "quote.bubble.fill").foregroundStyle(Color.accentColor)
                            Text("Reply from \(spokeLabel) for \(spokeTask.rawValue)")
                                .appFont(.caption, weight: .semibold)
                                .lineLimit(1)
                            Spacer()
                            Button("Clear") { speakReply = ""; speakError = nil }
                                .controlSize(.small)
                        }
                        ScrollView {
                            Text(speakReply)
                                .appFont(.callout)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                        }
                        .frame(maxHeight: 170)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .padding(9)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                }
                caption("“Select & Speak” sends your prompt to the selected free model and shows its reply; the same task-aware ranking is used by the coding agent for Create app, Edit with AI and Fix with AI. Fast Helper turn selection also prefers fast/lightweight free models for plans and small edits.")
            }
        }
    }

    private func speakWithSelectedModel() {
        guard !speaking else { return }
        let prompt = taskPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { speakError = "Type a task or prompt first."; return }
        guard let chosen = selectedForTask else { speakError = "No free pool model is ready. Add a free-tier provider key and press Refresh."; return }
        let task = routedTaskKind
        let provider = chosen.provider
        let token = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if provider.requiresKey && token.isEmpty {
            speakError = "No saved API key for \(provider.rawValue). Add it in All Providers & API Keys."
            return
        }
        let fit = taskFit(for: chosen)
        let score = taskScore(for: chosen)
        let settings = AISettings(provider: provider, baseURL: provider.defaultBaseURL, model: chosen.model)
        let line = "Selected \(chosen.label) for \(task.rawValue) (fit \(String(format: "%.2f", fit.fit)) — \(fit.reason)). Sending prompt…"
        speaking = true
        speakError = nil
        speakReply = ""
        spokeLabel = chosen.label
        spokeTask = task
        speakLog.insert(line, at: 0)
        let started = Date()
        Task {
            do {
                let reply = try await AgentClient().complete(
                    messages: [
                        AgentMessage(role: .system, content: "You are a free coding/text model chosen by iOS Build Assistant's free-first router for the task: \(task.rawValue). Reply concisely and helpfully to the user's prompt."),
                        AgentMessage(role: .user, content: prompt),
                    ],
                    settings: settings,
                    token: token,
                    maxOutputTokens: 700
                )
                let latency = Date().timeIntervalSince(started)
                await MainActor.run {
                    FreeModelHealthStore.recordSuccess(provider: provider, model: chosen.model, latencySeconds: latency)
                    FreeQuotaStore.recordSuccess(provider: provider, model: chosen.model, isFreeModel: true)
                    _ = FreeUsageStore.recordUsage(provider: provider, model: chosen.model, promptChars: prompt.count, responseChars: reply.count)
                    speakReply = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                    speakLog.insert(String(format: "Selected %@ for %@ — reply received in %.1fs.", chosen.label, task.rawValue, latency), at: 0)
                    speaking = false
                    quotaRevision += 1
                    usageRevision += 1
                }
            } catch {
                await MainActor.run {
                    FreeModelHealthStore.recordFailure(provider: provider, model: chosen.model, error: error)
                    _ = FreeQuotaStore.recordFailure(error, provider: provider, model: chosen.model, isFreeModel: true)
                    speakError = "Free request to \(chosen.label) failed: \(error.localizedDescription)"
                    speakLog.insert("Selected \(chosen.label) for \(task.rawValue) — request failed: \(error.localizedDescription)", at: 0)
                    speaking = false
                    quotaRevision += 1
                }
            }
        }
    }

    private var usageDashboardSection: some View {
        let connected = providerSummaries.filter { $0.hasKey }
        let freeUsed = connected.reduce(0) { $0 + liveUsed(provider: $1.provider) }
        let budget = connected.compactMap(\.budgetTokens).reduce(0, +)
        let fraction = budget > 0 ? min(1, Double(freeUsed) / Double(budget)) : 0
        let totalUsed = FreeUsageStore.totalUsedTokens()
        let totalRequests = FreeUsageStore.totalRequests()
        let promptTotal = providerSummaries.reduce(0) { $0 + FreeUsageStore.promptTokens(provider: $1.provider) }
        let completionTotal = providerSummaries.reduce(0) { $0 + FreeUsageStore.completionTokens(provider: $1.provider) }
        let poolStats = poolHealthStats()
        let daily = FreeUsageStore.dailyTotals(days: 7)
        let maxDaily = max(1, daily.map(\.tokens).max() ?? 0)
        let readyCount = rankedPoolModels.filter { quotaEntry($0) == nil }.count
        let lifetimeTotal = FreeUsageStore.lifetimeTotalTokens()
        let lifetimeRequests = FreeUsageStore.lifetimeRequests()
        let monthlyHistory = FreeUsageStore.monthlyTotals(months: 6)
        let firstUsed = FreeUsageStore.firstUsedAt()
        let lastUpdated = FreeUsageStore.lastUpdatedAt()
        return card("Token usage dashboard", icon: "chart.bar.xaxis") {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Estimated free tokens used this month")
                            .appFont(.caption, weight: .semibold)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(formatTokens(freeUsed)).appFont(.title2, weight: .bold)
                            if budget > 0 {
                                Text("of ~\(formatTokens(budget)) free capacity").appFont(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("tokens · add a free-tier provider key for a capacity estimate").appFont(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(budget > 0 ? "\(Int((fraction * 100).rounded()))% used" : "\(formatTokens(totalUsed)) total this month")
                            .appFont(.headline, weight: .semibold)
                            .foregroundStyle(fraction >= 0.75 ? Color.orange : Color.primary)
                        Text(budget > 0 ? "~\(formatTokens(max(0, budget - freeUsed))) remaining this month" : "Free budget resets monthly")
                            .appFont(.caption2).foregroundStyle(.secondary)
                    }
                }
                if budget > 0 {
                    UsageBar(fraction: fraction).frame(height: 8)
                }
                HStack(spacing: 8) {
                    dashboardMetric("All-time tokens", formatTokens(lifetimeTotal), "persisted across restarts", "internaldrive.fill")
                    dashboardMetric("All-time requests", "\(lifetimeRequests)", "lifetime completed AI calls", "clock.arrow.circlepath")
                    dashboardMetric("Usage ledger", "Saved", firstUsed.map { "tracked since \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "loaded on launch & app creation", "lock.doc.fill")
                    dashboardMetric("Last saved", lastUpdated.map { $0.formatted(date: .omitted, time: .shortened) } ?? "—", "usage-ledger.json · mode 0600", "checkmark.seal.fill")
                }
                HStack(spacing: 8) {
                    dashboardMetric("Requests", "\(totalRequests)", "successful AI completions this month", "arrow.up.right.circle")
                    dashboardMetric("Input tokens", formatTokens(promptTotal), "estimated from prompt length", "arrow.down.left.circle")
                    dashboardMetric("Output tokens", formatTokens(completionTotal), "estimated from model response", "arrow.up.left.circle")
                    dashboardMetric("Success rate", poolStats.successRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", "\(poolStats.total) attempts in pool", "checkmark.seal")
                    dashboardMetric("Avg reply", poolStats.averageLatency.map { String(format: "%.1fs", $0) } ?? "—", "observed successful models", "timer")
                    dashboardMetric("Free ready", "\(readyCount)/\(poolModels.count)", "models not in cooldown", "bolt.fill")
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Last 7 days · estimated tokens").appFont(.caption, weight: .semibold)
                        Spacer()
                        Text(formatTokens(daily.reduce(0) { $0 + $1.tokens })).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .bottom, spacing: 10) {
                        ForEach(Array(daily.enumerated()), id: \.offset) { _, day in
                            VStack(spacing: 3) {
                                Text(day.tokens > 0 ? formatTokens(day.tokens) : "0").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(day.tokens > 0 ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.09))
                                    .frame(width: 34, height: max(4, CGFloat(Double(day.tokens) / Double(maxDaily)) * 48))
                                Text(String(day.key.suffix(5))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .padding(10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                if monthlyHistory.count > 1 || monthlyHistory.contains(where: { $0.tokens > 0 }) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Monthly history · saved in usage-ledger.json").appFont(.caption, weight: .semibold)
                        ForEach(Array(monthlyHistory.reversed()), id: \.key) { month in
                            HStack(spacing: 8) {
                                Text(month.key).font(.system(size: 11, design: .monospaced)).frame(width: 70, alignment: .leading)
                                UsageBar(fraction: lifetimeTotal > 0 ? min(1, Double(month.tokens) / Double(max(1, lifetimeTotal))) : 0).frame(width: 130)
                                Text("\(formatTokens(month.tokens)) tokens").font(.system(size: 11, design: .monospaced)).frame(width: 110, alignment: .leading)
                                Spacer()
                                Text("\(month.requests) request\(month.requests == 1 ? "" : "s")").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                }
                if connected.isEmpty {
                    caption("No free-tier provider has a saved key yet. Add a key in AI Settings to start building the free pool; the dashboard updates live after every completed request.")
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Per-provider usage this month").appFont(.caption, weight: .semibold)
                        ForEach(connected.sorted { liveUsed(provider: $0.provider) > liveUsed(provider: $1.provider) }) { item in
                            let used = liveUsed(provider: item.provider)
                            let pstat = providerHealthStats(item.provider)
                            HStack(spacing: 8) {
                                Text(item.provider.rawValue).appFont(.caption, weight: .semibold).frame(width: 170, alignment: .leading).lineLimit(1)
                                if let b = item.budgetTokens, b > 0 {
                                    UsageBar(fraction: min(1, Double(used) / Double(b))).frame(width: 120)
                                    Text("\(formatTokens(used)) / ~\(formatTokens(b))").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 125, alignment: .leading)
                                } else {
                                    Text(formatTokens(used)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 125, alignment: .leading)
                                }
                                Text("\(FreeUsageStore.requests(provider: item.provider)) req").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                                if let rate = pstat.successRate {
                                    Text("\(Int((rate * 100).rounded()))% ok").font(.system(size: 11, design: .monospaced)).foregroundStyle(rate < 0.6 ? Color.orange : Color.secondary).frame(width: 58, alignment: .trailing)
                                } else {
                                    Text("—").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
                                }
                                if let lat = pstat.averageLatency {
                                    Text(String(format: "%.1fs", lat)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                                } else {
                                    Text("—").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                                }
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
                caption("Updates live when each request completes and is saved immediately to the durable owner-only usage ledger ~/Library/Application Support/iOS Build Assistant/usage-ledger.json (mode 0600). The ledger is loaded when the app restarts and before every AI app creation, keeps all-time totals and monthly history across month changes, and migrates any old preferences-based usage once. Tokens are estimated locally as (prompt + response characters) ÷ 4; monthly figures reset at the start of each UTC month while all-time totals continue. Free capacity uses conservative soft budgets for connected providers — estimates, not provider guarantees.")
            }
        }
    }

    private func dashboardMetric(_ title: String, _ value: String, _ detail: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).appFont(.callout, weight: .bold).lineLimit(1).minimumScaleFactor(0.75)
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    private func liveUsed(provider: AIProviderKind) -> Int {
        _ = usageRevision
        return FreeUsageStore.usedTokens(provider: provider)
    }

    private func liveUsed(provider: AIProviderKind, model: String) -> Int {
        _ = usageRevision
        return FreeUsageStore.usedTokens(provider: provider, model: model)
    }

    private func providerHealthStats(_ provider: AIProviderKind) -> (successRate: Double?, averageLatency: Double?, total: Int) {
        let all = FreeModelHealthStore.snapshot()
        let poolKeys = Set(poolModels.filter { $0.provider == provider }.map { "\($0.provider.rawValue)|\($0.model.lowercased())" })
        let entries = all.filter { poolKeys.contains($0.key) }.map(\.value)
        let successes = entries.reduce(0) { $0 + $1.successes }
        let failures = entries.reduce(0) { $0 + $1.failures }
        let total = successes + failures
        let rate = total > 0 ? Double(successes) / Double(total) : nil
        let latencies = entries.compactMap { $0.successes > 0 ? $0.totalLatency / Double($0.successes) : nil }
        let avg = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        return (rate, avg, total)
    }

    private func poolHealthStats() -> (successRate: Double?, averageLatency: Double?, total: Int) {
        let all = FreeModelHealthStore.snapshot()
        let poolKeys = Set(poolModels.map { "\($0.provider.rawValue)|\($0.model.lowercased())" })
        let entries = all.filter { poolKeys.contains($0.key) }.map(\.value)
        let successes = entries.reduce(0) { $0 + $1.successes }
        let failures = entries.reduce(0) { $0 + $1.failures }
        let total = successes + failures
        let rate = total > 0 ? Double(successes) / Double(total) : nil
        let latencies = entries.compactMap { $0.successes > 0 ? $0.totalLatency / Double($0.successes) : nil }
        let avg = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        return (rate, avg, total)
    }

    private var summaryCards: some View {
        let connected = providerSummaries.filter { $0.hasKey }
        let totalModels = poolModels.count
        let used = providerSummaries.reduce(0) { $0 + $1.usedTokens }
        let budget = connected.compactMap(\.budgetTokens).reduce(0, +)
        return HStack(spacing: 10) {
            statCard(title: "Connected free providers", value: "\(connected.count)", detail: "of \(providerSummaries.filter { $0.provider.supportsFreeTierFallback }.count) free-tier providers", icon: "key.fill")
            statCard(title: "Free models in pool", value: "\(totalModels)", detail: "auto-discovered + configured, ranked live", icon: "square.stack.3d.up.fill")
            statCard(title: "Estimated free capacity", value: budget > 0 ? formatTokens(budget) + "/mo" : "—", detail: "conservative soft estimate for connected keys", icon: "gauge.with.dots.needle.67percent")
            statCard(title: "Used this month", value: formatTokens(used), detail: "estimated tokens across all providers", icon: "chart.bar.fill")
        }
    }

    private func statCard(title: String, value: String, detail: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).appFont(.caption2, weight: .semibold)
                Text(title).appFont(.caption2, weight: .semibold).foregroundStyle(.secondary)
            }
            Text(value).appFont(.title3, weight: .bold).lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).appFont(.caption2).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }

    private var providerPoolSection: some View {
        let connected = providerSummaries.filter { $0.hasKey || $0.isCurrent }
        let missing = providerSummaries.filter { !$0.hasKey && !$0.isCurrent }.count
        let version = FreeLLMCatalogStore.currentVersion
        let totalCatalog = FreeLLMCatalogStore.totalEstimatedMonthlyTokensForSupportedProviders()
        return card("Free provider pool", icon: "building.2.crop.circle") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: version == nil ? "tray.and.arrow.down" : "checkmark.seal.fill")
                        .foregroundStyle(version == nil ? Color.orange : Color.green)
                        .appFont(.caption2)
                    Text(version.map { "FreeLLMAPI free catalog v\($0): \(FreeLLMCatalogStore.freeChatModelCount) free chat models across \(FreeLLMCatalogStore.catalogPlatformCount) platforms" + (totalCatalog.tokens > 0 ? " · ~\(formatTokens(totalCatalog.tokens))/mo listed soft capacity" : "") } ?? "Free catalog has not been synced yet")
                        .appFont(.caption2).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button { showingProviderKeys = true } label: {
                        Label("All providers & API keys…", systemImage: "key.horizontal")
                    }
                    .controlSize(.small)
                    .help("Open the complete All Providers & API Keys page to enter or replace tokens for any provider")
                }
                if let catalogError {
                    Label("Free catalog update failed: \(catalogError)", systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if connected.isEmpty {
                    caption(loading ? "Checking providers with saved keys…" : "No provider with a saved key yet. Press All providers & API keys… to add a key for any free-tier provider.")
                } else {
                    VStack(spacing: 5) {
                        ForEach(connected) { item in
                            providerRow(item)
                        }
                    }
                }
                if missing > 0 {
                    caption("\(missing) more provider\(missing == 1 ? "" : "s") available — press All providers & API keys… to add tokens for more free tiers.")
                }
            }
        }
    }

    private func providerRow(_ item: ProviderSummary) -> some View {
        let quota = quotaEntry(item)
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: item.hasKey ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(item.hasKey ? Color.green : Color.secondary)
                .help(item.hasKey ? "API key saved" : "No API key saved")
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(item.provider.rawValue).appFont(.caption, weight: .semibold)
                    if item.isCurrent {
                        Text("CURRENT").font(.system(size: 9, weight: .bold)).padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                if !item.hasKey {
                    Text("No key saved — add one in AI Settings to include this provider's free tier.")
                        .appFont(.caption2).foregroundStyle(.secondary)
                } else if let error = item.error {
                    Text("Could not list models: \(error)").appFont(.caption2).foregroundStyle(.orange).lineLimit(1)
                } else {
                    Text("\(item.modelCount) free model\(item.modelCount == 1 ? "" : "s") in pool · used \(formatTokens(liveUsed(provider: item.provider))) this month\(item.budgetTokens.map { " of ~\(formatTokens($0))" } ?? "")")
                        .appFont(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if let quota {
                HStack(spacing: 3) {
                    Image(systemName: quota.symbolName).foregroundStyle(quota.kind == .modelUnavailable ? Color.red : Color.orange)
                    Text(quota.statusText()).appFont(.caption2).foregroundStyle(.orange).lineLimit(1)
                }
                .help(quota.detailText())
            } else if item.hasKey, let budget = item.budgetTokens, budget > 0 {
                UsageBar(fraction: min(1, Double(liveUsed(provider: item.provider)) / Double(budget)))
                    .frame(width: 78)
                    .help("Estimated monthly free usage on \(item.provider.rawValue): \(formatTokens(liveUsed(provider: item.provider))) of ~\(formatTokens(budget)). Soft estimate.")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var rankedModelsSection: some View {
        let sorted = rankedPoolModels
        return card("Ranked free models for \(routedTaskKind.rawValue)", icon: "list.number") {
            if sorted.isEmpty {
                caption(loading ? "Loading free models from providers with saved keys…" : "No free models discovered yet. Add a saved API key for a free-tier provider (Google Gemini, Groq, Cerebras, Mistral, NVIDIA NIM, OpenRouter, Qwen, Zhipu, Cloudflare, Cohere, Hugging Face or SiliconFlow) and press Refresh.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    caption("Highest task-aware score first for \(routedTaskKind.rawValue). Score combines reliability/speed, recent failures/rate limits, estimated monthly headroom and task fit (type + coding/reasoning or fast/lightweight signals + catalog ranks). The #1 ready model is selected for this task/prompt.")
                    ForEach(Array(sorted.enumerated()), id: \.element.id) { index, item in
                        modelRow(index: index, item: item)
                    }
                }
            }
        }
    }

    private var rankedPoolModels: [PoolModel] {
        _ = quotaRevision
        _ = taskPrompt
        _ = taskOverrideRaw
        return poolModels.sorted { lhs, rhs in
            let l = taskScore(for: lhs).score
            let r = taskScore(for: rhs).score
            if abs(l - r) > 0.0001 { return l > r }
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    private func modelRow(index: Int, item: PoolModel) -> some View {
        let quota = quotaEntry(item)
        let score = taskScore(for: item)
        let fit = taskFit(for: item)
        let isSelected = index == 0 && quota == nil
        return HStack(spacing: 8) {
            Text("#\(index + 1)")
                .appFont(.caption, weight: .bold, monospacedDigit: true)
                .foregroundStyle(index == 0 ? Color.accentColor : Color.secondary)
                .frame(width: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(item.label).appFont(.callout, weight: .semibold).lineLimit(1)
                    modelCategoryBadge(ModelCatalog.classifyCategory(id: item.model, name: nil, description: nil))
                    if isSelected {
                        Text("SELECTED")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
                HStack(spacing: 10) {
                    metric("task fit", String(format: "%.2f", fit.fit))
                    metric("score", String(format: "%.2f", score.score))
                    metric("reliability", String(format: "%.2f", score.reliability))
                    metric("speed", String(format: "%.2f", score.speed))
                    if let latency = score.averageLatency {
                        metric("avg", String(format: "%.1fs", latency))
                    }
                    metric("samples", "\(score.samples)")
                    metric("month", formatTokens(liveUsed(provider: item.provider, model: item.model)))
                }
                Text(fit.reason)
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
            if let quota {
                HStack(spacing: 3) {
                    Image(systemName: quota.symbolName).foregroundStyle(quota.kind == .modelUnavailable ? Color.red : Color.orange)
                    Text(quota.statusText()).appFont(.caption2).foregroundStyle(.orange).lineLimit(1)
                }
                .help(quota.detailText())
            } else {
                Text("ready").appFont(.caption, weight: .semibold).foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isSelected ? Color.accentColor.opacity(0.32) : Color.primary.opacity(0.10)))
    }

    private func modelCategoryBadge(_ category: ModelCategory) -> some View {
        let color: Color = category == .code ? Color.accentColor : (category == .image ? Color.purple : Color.secondary)
        return Text(category.rawValue.uppercased())
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .help("Model type: \(category.rawValue). Code = coding/text model; Image = image-generation model; Other = general text model.")
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label).appFont(.caption2).foregroundStyle(.secondary)
            Text(value).appFont(.caption2, weight: .semibold, monospacedDigit: true).foregroundStyle(.primary)
        }
    }

    private var paidTiersSection: some View {
        card("Paid tiers after free tokens", icon: "creditcard.fill") {
            VStack(alignment: .leading, spacing: 8) {
                caption("Free models and other providers with free tiers are always tried first. Only when every free model/provider is exhausted does the router ask permission and show this ordered list. Paid models are never used automatically. AI Settings only configures free providers/models; this paid list lives separately.")
                if paidTiers.isEmpty {
                    Text("No paid tiers configured yet. Without them, after free tokens are used up the agent offers paid models detected from providers with saved keys.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 3) {
                        ForEach(Array(paidTiers.enumerated()), id: \.element.id) { index, tier in
                            paidTierRow(index: index, tier: tier)
                        }
                    }
                }
                Divider().opacity(0.6)
                HStack(alignment: .center, spacing: 6) {
                    Picker("Provider", selection: $newPaidProvider) {
                        ForEach(AIProviderKind.allCases.filter { $0 != .custom }) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .onChange(of: newPaidProvider) { _, _ in
                        newPaidModel = ""
                        paidModels = []
                        paidError = nil
                    }
                    TextField("Paid model ID", text: $newPaidModel)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                    Button { loadPaidModels() } label: {
                        Label(paidLoading ? "Loading…" : "Load models", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(paidLoading)
                    Button("Add paid tier") { addPaidTier() }
                        .controlSize(.small)
                        .disabled(newPaidModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer(minLength: 4)
                }
                if !paidModels.isEmpty {
                    Picker("Loaded paid model", selection: $newPaidModel) {
                        Text("Choose a loaded model").tag("")
                        ForEach(paidModels) { item in
                            Text(item.id).tag(item.id)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 460)
                }
                if let paidError {
                    Label(paidError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if !savedKeyExists(for: newPaidProvider) && newPaidProvider.requiresKey {
                    Text("No saved API key for \(newPaidProvider.rawValue) yet. Save one in AI Settings before this tier can be used.")
                        .appFont(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }

    private func paidTierRow(index: Int, tier: PaidTierConfig) -> some View {
        HStack(spacing: 6) {
            Text("\(index + 1).").appFont(.caption2, weight: .semibold).foregroundStyle(.secondary).frame(width: 18, alignment: .trailing)
            Image(systemName: savedKeyExists(for: tier.provider) || !tier.provider.requiresKey ? "key.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(savedKeyExists(for: tier.provider) || !tier.provider.requiresKey ? Color.secondary : Color.orange)
                .appFont(.caption2)
            Text(tier.label).appFont(.caption, weight: .medium)
            if !savedKeyExists(for: tier.provider) && tier.provider.requiresKey {
                Text("no saved key").appFont(.caption2).foregroundStyle(.orange)
            }
            Spacer(minLength: 4)
            Button { movePaidTier(index: index, delta: -1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless).controlSize(.small).disabled(index == 0)
                .help("Move paid tier up")
            Button { movePaidTier(index: index, delta: 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless).controlSize(.small).disabled(index == paidTiers.count - 1)
                .help("Move paid tier down")
            Button { removePaidTier(tier) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).controlSize(.small).foregroundStyle(.orange)
                .help("Remove paid tier")
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var footnote: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Inspired by FreeLLMAPI's free-first routing: ranked free pool, per-model health, cooldowns and failover, monthly token headroom guardrail, task/prompt-aware selection (Create app, Edit app, Fix build errors, Plan/small edit), and paid fallback with mandatory approval only after the free tiers are spent.")
                .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("FreeLLMAPI's 10.1 billion tokens/month figure is the sum of roughly 87 providers and 1,313 free endpoints. iOS Build Assistant includes all of FreeLLMAPI's OpenAI-compatible chat providers (91 providers total) and syncs FreeLLMAPI's signed monthly free catalog — only catalog-listed free models are used, with their conservative token budgets and limits. Media, search, speech and vision-only providers and non-OpenAI-protocol adapters are outside this coding agent. Monthly capacity figures here are conservative soft estimates, not provider guarantees.")
                .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(Color.accentColor).appFont(.caption, weight: .semibold)
                Text(title).appFont(.headline, weight: .semibold)
            }
            content()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .appFont(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func savedKeyExists(for provider: AIProviderKind) -> Bool {
        if !provider.requiresKey { return true }
        let key = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty
    }

    private func quotaEntry(_ item: PoolModel) -> QuotaExhaustion? {
        _ = quotaRevision
        return FreeQuotaStore.exhaustion(provider: item.provider, model: item.model, isFree: item.isFree)
    }

    private func quotaEntry(_ item: ProviderSummary) -> QuotaExhaustion? {
        _ = quotaRevision
        if let model = poolModels.first(where: { $0.provider == item.provider }) {
            return FreeQuotaStore.exhaustion(provider: item.provider, model: model.model, isFree: model.isFree)
        }
        return FreeQuotaStore.providerExhaustion(provider: item.provider)
    }

    private func formatTokens(_ count: Int) -> String {
        if count <= 0 { return "0" }
        if count >= 1_000_000_000 {
            return String(format: "%.2fB", Double(count) / 1_000_000_000)
        }
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000)
        }
        return "\(count)"
    }

    // MARK: - Data loading

    private func refreshPool(forceCatalog: Bool = false) {
        guard !loading else { return }
        loading = true
        loadError = nil
        catalogError = nil
        progressText = "Syncing FreeLLMAPI free catalog…"
        let token = UUID()
        refreshToken = token
        Task {
            var syncIssue: String?
            do {
                _ = try await FreeLLMCatalogStore.refreshIfNeeded(force: forceCatalog)
            } catch {
                syncIssue = error.localizedDescription
            }
            let current = AISettingsStore.load()
            let freeProviders = AIProviderKind.allCases.filter { $0.supportsFreeTierFallback }
            var summaries: [ProviderSummary] = []
            var collected: [PoolModel] = []
            for provider in freeProviders {
                if Task.isCancelled { return }
                let key = provider.requiresKey ? (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
                let hasKey = !provider.requiresKey || !key.isEmpty
                var summaryModels: [String] = []
                var summaryError: String?
                if hasKey {
                    await MainActor.run { if refreshToken == token { progressText = "Checking \(provider.rawValue)…" } }
                    let configured = FreeModelRouterStore.routes(for: provider)
                    let catalogOrdered = FreeLLMCatalogStore.freeModelIDs(for: provider, orderedByCatalog: true)
                    let probe = AISettings(provider: provider, baseURL: provider.defaultBaseURL, model: "")
                    do {
                        let live = try await ModelCatalog.fetchModels(settings: probe, token: key)
                        let publishesFree = live.contains { $0.isFree != nil }
                        let freePool = publishesFree ? live.filter { $0.isFree == true } : live
                        let liveIDs = Set(live.map(\.id))
                        var ids: [String] = []
                        if let catalogOrdered, !catalogOrdered.isEmpty {
                            // FreeLLMAPI catalog is authoritative for free models: only catalog-listed free IDs are used.
                            ids = catalogOrdered.filter { liveIDs.contains($0) }
                            if ids.isEmpty { ids = catalogOrdered }
                        } else {
                            let publishedIDs = Set(freePool.map(\.id))
                            for id in configured where publishedIDs.isEmpty || publishedIDs.contains(id) {
                                if !ids.contains(id) { ids.append(id) }
                            }
                            let remaining = freePool.filter { !ids.contains($0.id) }
                            for id in ModelCatalog.rankedModelIDs(for: provider, from: remaining, limit: 8) where !ids.contains(id) {
                                ids.append(id)
                            }
                        }
                        ids = Array(ids.prefix(12))
                        for (index, id) in ids.enumerated() {
                            let isFree = freePool.first(where: { $0.id == id })?.isFree ?? true
                            let score = FreeModelHealthStore.score(provider: provider, model: id)
                            let used = FreeUsageStore.usedTokens(provider: provider, model: id)
                            collected.append(PoolModel(provider: provider, model: id, priority: index, isFree: isFree, usedTokens: used, quota: FreeQuotaStore.exhaustion(provider: provider, model: id, isFree: isFree), score: score))
                        }
                        summaryModels = ids
                    } catch {
                        summaryError = error.localizedDescription
                        if let catalogOrdered, !catalogOrdered.isEmpty {
                            let ids = Array(catalogOrdered.prefix(12))
                            for (index, id) in ids.enumerated() {
                                let score = FreeModelHealthStore.score(provider: provider, model: id)
                                let used = FreeUsageStore.usedTokens(provider: provider, model: id)
                                collected.append(PoolModel(provider: provider, model: id, priority: index, isFree: true, usedTokens: used, quota: FreeQuotaStore.exhaustion(provider: provider, model: id, isFree: true), score: score))
                            }
                            summaryModels = ids
                            summaryError = "Live list unavailable — showing FreeLLMAPI catalog free models"
                        } else {
                            for (index, id) in configured.enumerated() {
                                let score = FreeModelHealthStore.score(provider: provider, model: id)
                                let used = FreeUsageStore.usedTokens(provider: provider, model: id)
                                collected.append(PoolModel(provider: provider, model: id, priority: index, isFree: true, usedTokens: used, quota: FreeQuotaStore.exhaustion(provider: provider, model: id, isFree: true), score: score))
                            }
                            summaryModels = configured
                        }
                    }
                }
                let summary = ProviderSummary(
                    provider: provider,
                    hasKey: hasKey,
                    modelCount: summaryModels.count,
                    usedTokens: FreeUsageStore.usedTokens(provider: provider),
                    budgetTokens: FreeTierBudget.estimatedMonthlyTokens(for: provider),
                    quota: nil,
                    isCurrent: provider == current.provider,
                    error: summaryError
                )
                summaries.append(summary)
            }
            if !current.provider.supportsFreeTierFallback {
                summaries.append(ProviderSummary(
                    provider: current.provider,
                    hasKey: savedKeyExists(for: current.provider),
                    modelCount: 0,
                    usedTokens: FreeUsageStore.usedTokens(provider: current.provider),
                    budgetTokens: FreeTierBudget.estimatedMonthlyTokens(for: current.provider),
                    quota: nil,
                    isCurrent: true,
                    error: nil
                ))
            }
            summaries.sort { lhs, rhs in
                if lhs.hasKey != rhs.hasKey { return lhs.hasKey && !rhs.hasKey }
                if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent && !rhs.isCurrent }
                return lhs.provider.rawValue.localizedCaseInsensitiveCompare(rhs.provider.rawValue) == .orderedAscending
            }
            let collectedSnapshot = collected
            let summariesSnapshot = summaries
            await MainActor.run {
                guard refreshToken == token else { return }
                poolModels = collectedSnapshot
                providerSummaries = summariesSnapshot
                catalogError = syncIssue
                loading = false
                progressText = ""
                lastChecked = Date()
            }
        }
    }

    private func loadPaidModels() {
        guard !paidLoading else { return }
        paidLoading = true
        paidError = nil
        paidModels = []
        let provider = newPaidProvider
        let token = UUID()
        paidLoadToken = token
        let key = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !provider.requiresKey || !key.isEmpty else {
            paidLoading = false
            paidError = "Save an API key for \(provider.rawValue) in AI Settings first."
            return
        }
        Task {
            let probe = AISettings(provider: provider, baseURL: provider.defaultBaseURL, model: "")
            do {
                let fetched = try await ModelCatalog.fetchModels(settings: probe, token: key)
                let paid = fetched.filter { $0.isFree != true }
                await MainActor.run {
                    guard paidLoadToken == token else { return }
                    paidModels = paid
                    paidLoading = false
                    if paid.isEmpty {
                        paidError = "\(provider.rawValue) did not list paid models here. You can still type a model ID."
                    }
                }
            } catch {
                await MainActor.run {
                    guard paidLoadToken == token else { return }
                    paidLoading = false
                    paidError = "Could not load models from \(provider.rawValue): \(error.localizedDescription)"
                }
            }
        }
    }

    private func addPaidTier() {
        let id = newPaidModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        guard PaidTierStore.add(provider: newPaidProvider, model: id) != nil else {
            paidError = "This paid tier is already in the list."
            return
        }
        paidTiers = PaidTierStore.load()
        newPaidModel = ""
        paidModels = []
        paidError = nil
    }

    private func movePaidTier(index: Int, delta: Int) {
        let target = index + delta
        PaidTierStore.move(from: index, to: target)
        paidTiers = PaidTierStore.load()
    }

    private func removePaidTier(_ tier: PaidTierConfig) {
        PaidTierStore.remove(id: tier.id)
        paidTiers = PaidTierStore.load()
    }
}

private struct UsageBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(fraction >= 0.75 ? Color.orange : Color.accentColor)
                    .frame(width: max(4, proxy.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: 6)
    }
}

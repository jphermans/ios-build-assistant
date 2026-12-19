import SwiftUI

/// Extra complete page listing every AI provider with a secure text field to
/// enter/replace its API key when needed. Keys are written only to the
/// owner-only protected token file (ai-tokens.json, 0600); existing keys are
/// never read into the UI — only a short fingerprint is shown.
struct ProviderKeysView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance

    @State private var searchText = ""
    @State private var drafts: [String: String] = [:]
    @State private var statusByProvider: [String: (message: String, isError: Bool)] = [:]
    @State private var revision = 0
    @State private var showSavedAlert = false
    @State private var savedAlertTitle = "Provider & key saved"
    @State private var savedAlertMessage = ""

    private var allProviders: [AIProviderKind] {
        AIProviderKind.allCases
    }

    private var filteredProviders: [AIProviderKind] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = query.isEmpty ? allProviders : allProviders.filter { kind in
            kind.rawValue.lowercased().contains(query)
                || kind.defaultBaseURL.lowercased().contains(query)
                || (kind.freeLLMCatalogPlatformID ?? "").contains(query)
        }
        return base.sorted { lhs, rhs in
            let lHas = AITokenStore.hasToken(account: lhs.rawValue)
            let rHas = AITokenStore.hasToken(account: rhs.rawValue)
            if lHas != rHas { return lHas && !rHas }
            if lhs.supportsFreeTierFallback != rhs.supportsFreeTierFallback {
                return lhs.supportsFreeTierFallback && !rhs.supportsFreeTierFallback
            }
            return lhs.rawValue.localizedCaseInsensitiveCompare(rhs.rawValue) == .orderedAscending
        }
    }

    private var savedCount: Int {
        _ = revision
        return allProviders.filter { AITokenStore.hasToken(account: $0.rawValue) }.count
    }

    private var freeProviders: [AIProviderKind] {
        filteredProviders.filter { $0.supportsFreeTierFallback }
    }

    private var otherProviders: [AIProviderKind] {
        filteredProviders.filter { !$0.supportsFreeTierFallback }
    }

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if freeProviders.isEmpty && otherProviders.isEmpty {
                        ContentUnavailableView("No providers match", systemImage: "magnifyingglass", description: Text("Try a different search term."))
                    }
                    if !freeProviders.isEmpty {
                        providerSection(title: "Free-tier & FreeLLMAPI providers", subtitle: "Reads the key in the protected file. Add keys for as many of these as you have to stack free tokens; the free-first router discovers each provider's free models from the FreeLLMAPI catalog.", providers: freeProviders)
                    }
                    if !otherProviders.isEmpty {
                        providerSection(title: "Other providers (paid or custom)", subtitle: "Used when you select them as primary model or add them to your Paid tiers after free tokens run out.", providers: otherProviders)
                    }
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .background(canvas)
        .frame(width: 1040, height: 760)
        .alert(savedAlertTitle, isPresented: $showSavedAlert) {
            Button("OK") {}
        } message: {
            Text(savedAlertMessage)
        }
        .onAppear { revision += 1 }
        .task {
            _ = try? await FreeLLMCatalogStore.refreshIfNeeded()
            revision += 1
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.horizontal.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("All Providers & API Keys")
                    .appFont(.title3, weight: .bold)
                Text("\(allProviders.count) providers · \(savedCount) key\(savedCount == 1 ? "" : "s") saved · type a key only for providers you want to connect")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            TextField("Search providers…", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
                .accessibilityLabel("Search providers")
            Button { dismiss() } label: {
                Label("Done", systemImage: "checkmark")
            }
            .controlSize(.small)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.secondary)
            Text("Keys are stored only in the protected owner-only file ~/Library/Application Support/iOS Build Assistant/ai-tokens.json (mode 0600). They never appear in logs, project files, prompts or UserDefaults and are not shown after saving — only the last 4 characters.")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(FreeLLMCatalogStore.currentVersion.map { "Free catalog \($0)" } ?? "Free catalog not synced yet")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func providerSection(title: String, subtitle: String, providers: [AIProviderKind]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).appFont(.headline, weight: .semibold)
                Text(subtitle).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 4) {
                ForEach(providers, id: \.self) { provider in
                    providerRow(provider)
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func providerRow(_ provider: AIProviderKind) -> some View {
        let raw = provider.rawValue
        let hasStored = AITokenStore.hasToken(account: raw)
        let draft = Binding<String>(
            get: { drafts[raw] ?? "" },
            set: { drafts[raw] = $0 }
        )
        let fingerprint = storedFingerprint(for: provider)
        let freeModelCount = FreeLLMCatalogStore.models(for: provider).count
        let catalogBudget = FreeTierBudget.estimatedMonthlyTokens(for: provider)
        let status = statusByProvider[raw]
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: hasStored ? "checkmark.circle.fill" : (provider.isKeylessProvider ? "bolt.circle" : "circle.dashed"))
                    .foregroundStyle(hasStored ? Color.green : (provider.isKeylessProvider ? Color.accentColor : Color.secondary))
                    .help(hasStored ? "API key saved in protected file" : (provider.isKeylessProvider ? "Keyless free tier — no key required" : "No API key saved yet"))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(raw).appFont(.caption, weight: .semibold).lineLimit(1)
                        if provider.supportsFreeTierFallback {
                            Text("FREE-TIER").font(.system(size: 7.5, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.green.opacity(0.14), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        if provider.isKeylessProvider {
                            Text("NO KEY").font(.system(size: 7.5, weight: .bold))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Text(rowSubtitle(provider: provider, hasStored: hasStored, fingerprint: fingerprint, freeModelCount: freeModelCount, catalogBudget: catalogBudget))
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                if let keyURL = provider.apiKeyURL {
                    Link(destination: keyURL) {
                        Label("Get key ↗", systemImage: "arrow.up.right.square")
                            .font(.system(size: 11.5))
                    }
                    .help("Open the official \(raw) page to create or copy an API key: \(keyURL.absoluteString)")
                }
                SecureField(hasStored ? "Replace key (saved · ends in \(fingerprint ?? "••••"))" : provider.keyPlaceholder, text: draft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 250)
                    .accessibilityLabel("\(raw) API key")
                    .onSubmit { save(provider) }
                Button("Save") { save(provider) }
                    .controlSize(.small)
                    .disabled(draft.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Save this key to the protected token file for \(raw)")
                Button("Clear") { clear(provider) }
                    .controlSize(.small)
                    .disabled(!hasStored)
                    .help("Remove the saved key for \(raw)")
            }
            if let status {
                Label(status.message, systemImage: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .appFont(.caption2)
                    .foregroundStyle(status.isError ? Color.orange : Color.green)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 22)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func rowSubtitle(provider: AIProviderKind, hasStored: Bool, fingerprint: String?, freeModelCount: Int, catalogBudget: Int?) -> String {
        var parts: [String] = [provider.defaultBaseURL]
        if hasStored {
            parts.append("saved · ends in \(fingerprint ?? "••••")")
        } else if provider.isKeylessProvider {
            parts.append("keyless — works without a key")
        } else {
            parts.append(provider.requiresKey ? "no key saved" : "key optional")
        }
        if freeModelCount > 0 {
            parts.append("\(freeModelCount) free model\(freeModelCount == 1 ? "" : "s") in FreeLLMAPI catalog")
        }
        if let catalogBudget, catalogBudget > 0 {
            parts.append("~\(formatTokens(catalogBudget))/mo soft free budget")
        }
        return parts.joined(separator: " · ")
    }

    private func storedFingerprint(for provider: AIProviderKind) -> String? {
        _ = revision
        guard let key = AITokenStore.read(account: provider.rawValue), !key.isEmpty else { return nil }
        return AITokenStore.fingerprint(key)
    }

    private func save(_ provider: AIProviderKind) {
        let raw = provider.rawValue
        let key = (drafts[raw] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if AITokenStore.save(key, account: raw) {
            drafts[raw] = ""
            statusByProvider[raw] = ("Saved to the protected token file for \(raw).", false)
            let suffix = AITokenStore.fingerprint(key) ?? ""
            savedAlertTitle = "Provider & key saved"
            savedAlertMessage = "Provider: \(raw)\nAPI key: saved in protected file (ends in \(suffix))"
            showSavedAlert = true
        } else {
            statusByProvider[raw] = ("Could not save the key for \(raw) — check permissions on the protected token file.", true)
        }
        revision += 1
    }

    private func clear(_ provider: AIProviderKind) {
        let raw = provider.rawValue
        AITokenStore.delete(account: raw)
        drafts[raw] = ""
        statusByProvider[raw] = ("Removed the saved key for \(raw).", false)
        revision += 1
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000_000 { return String(format: "%.2fB", Double(count) / 1_000_000_000) }
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return "\(count)"
    }
}

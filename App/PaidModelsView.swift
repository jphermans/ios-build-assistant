import SwiftUI

/// Separate view for paid providers and models. AI Settings only configures
/// free providers/models; paid models live here and are never used without an
/// explicit approval prompt during an AI run.
struct PaidModelsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var appearance

    @State private var paidTiers: [PaidTierConfig] = PaidTierStore.load()
    @State private var newPaidProvider: AIProviderKind = .openRouter
    @State private var newPaidModel = ""
    @State private var paidModels: [ProviderModel] = []
    @State private var paidLoading = false
    @State private var paidError: String?
    @State private var paidLoadToken = UUID()
    @State private var status: String?
    @State private var revision = 0

    private var paidProviderChoices: [AIProviderKind] {
        AIProviderKind.allCases.filter { $0 != .custom }
    }

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    approvalNotice
                    tiersSection
                    addSection
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .background(canvas)
        .frame(width: 1040, height: 700)
        .onAppear {
            paidTiers = PaidTierStore.load()
            revision += 1
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "creditcard.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Paid Providers & Models")
                    .appFont(.title3, weight: .bold)
                Text("Separate from AI Settings — free providers and models are configured there and used first.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var approvalNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("Paid models always require approval")
                    .appFont(.caption, weight: .semibold)
                Text("Creating, editing or fixing an app uses only free providers and free models automatically. If every free model and free provider is out of tokens, the app asks permission and shows your paid tiers in this order. It never calls a paid provider or model silently — even the selected paid model or the first tier below is only used after you approve it. Tokens for paid providers are managed in All Providers & API Keys.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
    }

    private var tiersSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Paid tier order").appFont(.headline, weight: .semibold)
                Spacer()
                Text("\(paidTiers.count) configured").appFont(.caption).foregroundStyle(.secondary)
            }
            if paidTiers.isEmpty {
                Text("No paid tiers configured yet. Without configured tiers, after free tokens are exhausted the approval prompt can still offer paid models detected from providers with saved API keys.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 4) {
                    ForEach(Array(paidTiers.enumerated()), id: \.element.id) { index, tier in
                        paidTierRow(index: index, tier: tier)
                    }
                }
            }
            Text("The paid approval prompt offers these tiers in order; tiers whose provider has no saved API key are skipped and logged. Provider API keys are never stored in this list.")
                .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func paidTierRow(index: Int, tier: PaidTierConfig) -> some View {
        HStack(spacing: 6) {
            Text("\(index + 1).").appFont(.caption2, weight: .semibold).foregroundStyle(.secondary).frame(width: 20, alignment: .trailing)
            Image(systemName: hasKey(for: tier.provider) || !tier.provider.requiresKey ? "key.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(hasKey(for: tier.provider) || !tier.provider.requiresKey ? Color.secondary : Color.orange)
                .appFont(.caption2)
            Text(tier.label).appFont(.caption, weight: .medium)
            if !hasKey(for: tier.provider) && tier.provider.requiresKey {
                Text("no saved key").appFont(.caption2).foregroundStyle(.orange)
            }
            Spacer(minLength: 4)
            Button { move(from: index, to: index - 1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless).controlSize(.small).disabled(index == 0)
                .help("Move paid tier up")
            Button { move(from: index, to: index + 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless).controlSize(.small).disabled(index == paidTiers.count - 1)
                .help("Move paid tier down")
            Button { remove(tier) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).controlSize(.small).foregroundStyle(.orange)
                .help("Remove paid tier")
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var addSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add a paid provider/model").appFont(.headline, weight: .semibold)
            VStack(alignment: .leading, spacing: 4) {
                Text("Provider").appFont(.caption2, weight: .semibold).foregroundStyle(.secondary)
                Picker("Provider", selection: $newPaidProvider) {
                    ForEach(paidProviderChoices) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 300, alignment: .leading)
                .onChange(of: newPaidProvider) { _, _ in
                    newPaidModel = ""
                    paidModels = []
                    paidError = nil
                }
                if let keyURL = newPaidProvider.apiKeyURL {
                    Link(destination: keyURL) {
                        Label("Get a \(newPaidProvider.rawValue) API key here ↗", systemImage: "arrow.up.right.square")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .help("Open the official \(newPaidProvider.rawValue) key page: \(keyURL.absoluteString)")
                }
            }
            HStack(spacing: 6) {
                TextField("Paid model ID", text: $newPaidModel)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                Button { loadPaidModels() } label: {
                    Label(paidLoading ? "Loading…" : "Load models", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(paidLoading)
                Button("Add paid tier") { addPaidTier() }
                    .controlSize(.small)
                    .disabled(newPaidModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                .frame(maxWidth: 480)
            }
            if let paidError {
                Label(paidError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if !hasKey(for: newPaidProvider) && newPaidProvider.requiresKey {
                Text("No saved API key for \(newPaidProvider.rawValue) yet. Add it in All Providers & API Keys (or AI Settings for a free provider) before this tier can be used.")
                    .appFont(.caption2).foregroundStyle(.orange)
            }
            if let status {
                Label(status, systemImage: "checkmark.circle")
                    .appFont(.caption2).foregroundStyle(.green)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("Saved as a non-secret list in UserDefaults · provider keys stay in the protected token file.")
                .appFont(.caption2).foregroundStyle(.secondary)
            Spacer()
            Button("Done") { dismiss() }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
    }

    private func hasKey(for provider: AIProviderKind) -> Bool {
        if !provider.requiresKey { return true }
        let key = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !key.isEmpty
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
            paidError = "Save an API key for \(provider.rawValue) in All Providers & API Keys first."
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
        status = "Added \(newPaidProvider.rawValue) · \(id) to paid tiers."
    }

    private func move(from index: Int, to target: Int) {
        guard target >= 0, target < paidTiers.count else { return }
        PaidTierStore.move(from: index, to: target)
        paidTiers = PaidTierStore.load()
    }

    private func remove(_ tier: PaidTierConfig) {
        PaidTierStore.remove(id: tier.id)
        paidTiers = PaidTierStore.load()
        status = "Removed \(tier.label)."
    }
}

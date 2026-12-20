import SwiftUI

/// Dropdown sheet shown when the selected free tier runs out of tokens during
/// an AI app creation/edit/fix. Lists only valid saved tiers that still have an
/// API token (or are keyless) plus valid paid tiers; paid tiers are listed first.
struct TierSwitchSheet: View {
    let prompt: TierSwitchPrompt
    @Binding var selection: UUID?
    let onCancel: () -> Void
    let onConfirm: (AIProfile) -> Void
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appFontScale) private var appFontScale

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    private var selectedProfile: AIProfile? {
        guard let selection else { return nil }
        return prompt.options.first(where: { $0.id == selection })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Free tier ran out of tokens").appFont(.title3, weight: .bold)
                    Text(prompt.failedLabel).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                }
            }
            Text("This model could not continue because its free tokens are exhausted. Choose another valid tier to finish the iOS app. The dropdown lists only saved tiers that have a saved API token (or are keyless) and valid paid tiers.")
                .appFont(.callout)
                .foregroundStyle(.primary.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
            if !prompt.reason.isEmpty {
                Text(prompt.reason)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Switch to tier").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                Picker("Switch to tier", selection: $selection) {
                    ForEach(prompt.options) { profile in
                        Text(TierSwitchPolicy.tierLabel(for: profile) + (profile.hasKey ? " · token ready" : "")).tag(Optional(profile.id))
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let selectedProfile {
                HStack(spacing: 7) {
                    Image(systemName: selectedProfile.isFreeTierModel ? "leaf.fill" : "creditcard.fill")
                        .foregroundStyle(selectedProfile.isFreeTierModel ? Color.green : Color.orange)
                    Text("\(selectedProfile.provider.rawValue) · \(selectedProfile.model) · \(selectedProfile.keySource)")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button("Switch tier") {
                    if let selectedProfile { onConfirm(selectedProfile) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedProfile == nil)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(canvas)
    }
}

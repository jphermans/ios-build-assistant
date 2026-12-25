import SwiftUI

/// Settings → AI card for the ordered fallback provider/model chain. When the
/// chosen primary model fails with a timeout, rate limit, context overflow or
/// API error, AI requests try these saved profiles in order and log the switch.
struct AIFallbackChainView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var profiles: [AIProfile] = []
    @State private var chain: [AIProfile] = []

    private var available: [AIProfile] {
        let chainKeys = Set(chain.map(\.key))
        return profiles.filter { !chainKeys.contains($0.key) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(.orange)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                Text("Fallback model & provider chain")
                    .font(.system(size: 19 * appFontScale, weight: .bold))
            }
            Text("If the selected primary model fails with a timeout, rate limit, context overflow, network error or provider API error, AI requests retry with these saved choices in order. Each switch is written to the AI output log as “Fallback model: switching from … to …”. Cancellation and invalid prompts never switch. The fallback applies until the run finishes; your explicit prompt choice is not overwritten.")
                .font(.system(size: 15 * appFontScale))
                .foregroundStyle(Color.primary.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
            HStack(spacing: 8) {
                Menu {
                    if available.isEmpty {
                        Text("No other saved profiles")
                    } else {
                        ForEach(available) { profile in
                            Button(profile.displayName) { add(profile) }
                        }
                    }
                } label: { Label("Add Fallback…", systemImage: "plus") }
                    .controlSize(.small)
                    .disabled(available.isEmpty)
                Button("Clear Chain") {
                    AIFallbackChainStore.reset()
                    reload()
                }
                .controlSize(.small)
                .disabled(chain.isEmpty)
                Spacer()
            }
            if chain.isEmpty {
                Text("Fallback chain is empty — the selected model is used with no automatic fallback.")
                    .font(.system(size: 13 * appFontScale))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(chain.enumerated()), id: \.element.id) { index, profile in
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(.system(size: 11 * appFontScale, weight: .bold, design: .monospaced))
                            .frame(width: 18)
                            .foregroundStyle(.secondary)
                        Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(profile.hasKey ? .green : .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.displayName)
                                .font(.system(size: 13.5 * appFontScale, weight: .semibold))
                                .lineLimit(1)
                            Text(profile.baseURLDisplay + " · " + profile.keySource)
                                .font(.system(size: 11.5 * appFontScale))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button { move(index, -1) } label: { Image(systemName: "arrow.up") }
                            .buttonStyle(.borderless).disabled(index == 0).help("Move earlier")
                        Button { move(index, 1) } label: { Image(systemName: "arrow.down") }
                            .buttonStyle(.borderless).disabled(index == chain.count - 1).help("Move later")
                        Button(role: .destructive) {
                            AIFallbackChainStore.remove(id: profile.id)
                            reload()
                        } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless).help("Remove from fallback chain")
                    }
                    .padding(8)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
                }
            }
            if let lastMessage = AIFallbackChainStore.lastSwitchMessage {
                Text("Last switch: \(lastMessage)")
                    .font(.system(size: 12 * appFontScale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .aiProfilesChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .aiFallbackChainChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .aiFallbackSwitched)) { _ in reload() }
    }

    private func reload() {
        profiles = AIProfileStore.load()
        chain = AIFallbackChainStore.profiles(from: profiles)
    }

    private func add(_ profile: AIProfile) {
        AIFallbackChainStore.add(profile)
        reload()
    }

    private func move(_ index: Int, _ delta: Int) {
        let target = index + delta
        guard target >= 0, target < chain.count else { return }
        AIFallbackChainStore.move(from: index, to: target)
        reload()
    }
}

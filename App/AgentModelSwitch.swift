import Foundation
import SwiftUI

/// A model switch chosen while an AI run is paused: the generation loop
/// re-reads these before its next model request.
struct AgentModelSwitchSelection: Equatable {
    let settings: AISettings
    let token: String
    let label: String
}

/// Cooperative pause gate for a running AI generation (Create with AI, Edit
/// with AI, Fix with AI). The user pauses the task — for example to switch to
/// another model after a quota, speed or quality problem — picks a different
/// saved provider/model and resumes. The generation loop waits at the next
/// safe checkpoint between model requests (an in-flight request is never torn
/// down mid-stream; Stop still cancels immediately) and applies the selection
/// before it continues. The wait polls so task cancellation is always honoured.
final class AgentModelSwitchGate: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false
    private var pendingSelection: AgentModelSwitchSelection?

    var isPaused: Bool {
        lock.lock()
        defer { lock.unlock() }
        return paused
    }

    func pause() {
        lock.lock()
        paused = true
        lock.unlock()
    }

    /// Resumes the run; a selection (optional) is applied before the next
    /// model request. Passing nil keeps the current provider/model.
    func resume(with selection: AgentModelSwitchSelection? = nil) {
        lock.lock()
        paused = false
        if let selection { pendingSelection = selection }
        lock.unlock()
    }

    /// Checkpoint used by the generation loop between model requests:
    /// suspends while the task is paused and returns when resumed. Polls so
    /// Stop (task cancellation) is always honoured immediately.
    func waitWhilePaused() async throws {
        while isPaused {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    /// Drains and returns the model switch chosen while paused
    /// (nil = keep the current model).
    func takeSelection() -> AgentModelSwitchSelection? {
        lock.lock()
        defer { lock.unlock() }
        let selection = pendingSelection
        pendingSelection = nil
        return selection
    }
}

/// Sheet shown while an AI task is paused: choose another saved
/// provider/model to continue with, resume with the current one, or stop the
/// task. Mirrors the tier-switch sheet so pausing feels like the familiar
/// mid-run switch flow.
struct AgentModelSwitchSheet: View {
    let currentLabel: String
    let profiles: [AIProfile]
    @Binding var selection: UUID?
    let onResume: (AIProfile?) -> Void
    let onStop: () -> Void
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appFontScale) private var appFontScale

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var selectedProfile: AIProfile? {
        guard let selection else { return nil }
        return profiles.first(where: { $0.id == selection })
    }

    private var confirmTitle: String {
        if let selectedProfile {
            return "Continue with \(selectedProfile.provider.rawValue) · \(selectedProfile.model)"
        }
        return "Resume with Current Model"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Task paused — choose a model").appFont(.title3, weight: .bold)
                    Text("Running with \(currentLabel)").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                }
            }
            Text("The task waits between model steps; nothing is cancelled and an in-flight request finishes first. Pick another saved provider/model to continue with it, or resume without changing. Stop cancels the task immediately.")
                .appFont(.callout)
                .foregroundStyle(.primary.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
            if profiles.isEmpty {
                Text("No saved provider/model choices — open AI Settings, save one, then resume with the current model.")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Continue with").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    Picker("Continue with", selection: $selection) {
                        Text("Keep the current model").tag(Optional<UUID>.none)
                        ForEach(profiles) { profile in
                            Text("\(profile.provider.rawValue) · \(profile.model)\(profile.hasKey ? " · token ready" : "")").tag(Optional(profile.id))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.regular)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("The chosen provider/model is used for the next model request of this task; the conversation so far is kept.")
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
            }
            HStack(spacing: 10) {
                Button("Stop the Task", role: .destructive) { onStop() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(confirmTitle) { onResume(selectedProfile) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(canvas)
    }
}

import SwiftUI

/// App-wide experience level. One app binary and one SQLite database serve both
/// modes: Easy hides technical controls behind safe defaults, Advanced exposes
/// every existing control plus extra build tweaks. Switching never deletes data.
enum AppExperienceMode: String, Codable, CaseIterable, Identifiable {
    case easy = "Easy"
    case advanced = "Advanced"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .easy: return "Easy — Beginner"
        case .advanced: return "Advanced — Experienced"
        }
    }

    var shortTitle: String { rawValue }

    var icon: String {
        switch self {
        case .easy: return "sparkles"
        case .advanced: return "slider.horizontal.3"
        }
    }

    var summary: String {
        switch self {
        case .easy:
            return "Only the essentials. Good defaults for schemes, signing, version numbers, tests and build options — nothing to configure."
        case .advanced:
            return "Every setting, manual scheme and signing control, agent tools, MCP servers, terminal, automation and extra build overrides."
        }
    }

    var detail: String {
        switch self {
        case .easy:
            return "Create an app, run it on Simulator or iPhone, edit with AI, fix errors, save the build log and publish. Advanced drawers and tabs stay hidden."
        case .advanced:
            return "The complete iOS Build Assistant toolset. You can switch back to Easy at any time; advanced choices are kept."
        }
    }
}

enum AppExperienceStore {
    static let storageKey = "app.experience.mode.v1"

    static func load() -> AppExperienceMode? {
        guard let raw = SettingsDatabase.string(forKey: storageKey),
              let mode = AppExperienceMode(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return nil
        }
        return mode
    }

    static func save(_ mode: AppExperienceMode) {
        SettingsDatabase.set(mode.rawValue, forKey: storageKey)
    }
}

@MainActor final class AppExperienceModel: ObservableObject {
    static let shared = AppExperienceModel()

    /// Until the user chooses, all existing controls stay visible (Advanced).
    @Published private(set) var mode: AppExperienceMode
    @Published private(set) var hasChosenMode: Bool

    private init() {
        if let stored = AppExperienceStore.load() {
            mode = stored
            hasChosenMode = true
        } else {
            mode = .advanced
            hasChosenMode = false
        }
    }

    func setMode(_ newMode: AppExperienceMode) {
        if newMode != mode {
            mode = newMode
        }
        if !hasChosenMode {
            hasChosenMode = true
        }
        AppExperienceStore.save(newMode)
    }
}

/// Pure visibility policy used by Settings, New Project and Build & Install so
/// Easy mode hides advanced controls consistently and is easy to unit test.
struct AppExperiencePolicy: Equatable {
    let mode: AppExperienceMode

    init(_ mode: AppExperienceMode) {
        self.mode = mode
    }

    var isAdvanced: Bool { mode == .advanced }
    var isEasy: Bool { mode == .easy }

    /// Easy keeps App, AI and Publish so a beginner can set up a key, brand the
    /// app and upload to TestFlight. All technical tabs are hidden until
    /// Advanced is selected.
    var visibleSettingsTabs: [SettingsTab] {
        switch mode {
        case .easy: return [.app, .ai, .publish, .sync]
        case .advanced: return SettingsTab.allCases
        }
    }

    func showsSettingsTab(_ tab: SettingsTab) -> Bool {
        visibleSettingsTabs.contains(tab)
    }

    var showsOrganizationIdentifier: Bool { isAdvanced }
    var showsNewProjectAdvancedOptions: Bool { isAdvanced }
    var showsAIPlanOptions: Bool { isAdvanced }
    var showsAISteering: Bool { isAdvanced }
    var showsAITestsToggle: Bool { isAdvanced }
    var showsAISlashAndMentionMenus: Bool { isAdvanced }
    var showsActiveInstructions: Bool { isAdvanced }
    var showsNewProjectMinimumAndVersion: Bool { isAdvanced }
    var showsAppCategories: Bool { isAdvanced }
    var showsAIFallbackAndProfiles: Bool { isAdvanced }
    var showsPublishListingUpload: Bool { isAdvanced }
    var showsSettingsMoreOptions: Bool { isAdvanced }

    var showsSchemePicker: Bool { isAdvanced }
    var showsSigningStep: Bool { isAdvanced }
    var showsBuilderConfigurationField: Bool { isAdvanced }
    var showsBuilderVersionControls: Bool { isAdvanced }
    var showsBuilderFastDebugToggle: Bool { isAdvanced }
    var showsBuilderMinimumField: Bool { isAdvanced }
    var showsBuilderDestinationDetails: Bool { isAdvanced }
    var showsBuilderHistory: Bool { isAdvanced }
    var showsBuilderVerifyUI: Bool { isAdvanced }
    var showsBuilderTimeline: Bool { isAdvanced }
    var showsBuilderInitializeGit: Bool { isAdvanced }
    var showsBuilderVerifyWithTerminal: Bool { isAdvanced }
    var showsBuilderEditWithScreenshot: Bool { isAdvanced }
    var showsBuilderAppData: Bool { isAdvanced }
    var showsBuilderRunTestsHelpers: Bool { isAdvanced }
    var showsBuilderRunTestsAfterBuild: Bool { isAdvanced }
    var showsBuilderOutputCustomization: Bool { isAdvanced }
    var showsBuilderSigningSummary: Bool { isAdvanced }

    /// Per-project Kanban board and Autonomous AI Queue are Advanced-only.
    var showsKanban: Bool { isAdvanced }

    /// Easy uses safe defaults regardless of previously saved advanced choices.
    var effectiveIncludeTests: Bool { isAdvanced }
    var effectiveConfigurationForSimulator: String { isAdvanced ? "" : "Debug" }
    var effectiveConfigurationForDevice: String { isAdvanced ? "" : "Release" }
}

private struct AppExperienceModeKey: EnvironmentKey {
    static let defaultValue: AppExperienceMode = .advanced
}

extension EnvironmentValues {
    var appExperienceMode: AppExperienceMode {
        get { self[AppExperienceModeKey.self] }
        set { self[AppExperienceModeKey.self] = newValue }
    }

    var isAdvancedExperience: Bool {
        appExperienceMode == .advanced
    }
}

/// First-run chooser shown once when no mode is stored yet. Existing users keep
/// the complete Advanced UI until they pick; new users are guided to Easy.
@MainActor struct ExperienceModeChooserView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @ObservedObject private var experience = AppExperienceModel.shared
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Label("How do you want to use iOS Build Assistant?", systemImage: "person.2.wave.2.fill")
                    .appFont(.title3, weight: .bold)
                    .foregroundStyle(appAccent)
                Text("Pick Easy for a guided, clutter-free setup or Advanced for every setting and tool. You can switch anytime in Settings → App → Setup mode. Nothing is deleted when you switch.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 12) {
                modeCard(.easy, recommended: true)
                modeCard(.advanced, recommended: false)
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield")
                    .foregroundStyle(.green)
                    .appFont(.caption)
                Text("Easy hides advanced tabs and build tweaks; Advanced shows everything. Your projects, AI keys, MCP settings and saved values are shared and kept.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .frame(width: 720)
        .background(appTheme.canvas(for: appearance))
    }

    private func modeCard(_ mode: AppExperienceMode, recommended: Bool) -> some View {
        Button {
            experience.setMode(mode)
            onDone()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: mode.icon)
                        .font(.system(size: 18 * appFontScale, weight: .semibold))
                        .foregroundStyle(mode == .easy ? Color.green : appAccent)
                    Text(mode.title)
                        .appFont(.headline, weight: .bold)
                    Spacer(minLength: 4)
                    if recommended {
                        Text("RECOMMENDED")
                            .font(.system(size: 9 * appFontScale, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green, in: Capsule())
                    }
                }
                Text(mode.summary)
                    .appFont(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(mode.detail)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Text(mode == .easy ? "Use Easy Setup" : "Use Advanced Setup")
                    .appFont(.callout, weight: .semibold)
                    .foregroundStyle(mode == .easy ? Color.green : appAccent)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 178, alignment: .topLeading)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(mode == .easy ? Color.green.opacity(0.45) : appAccent.opacity(0.32), lineWidth: 1.4))
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(mode.title). \(mode.summary)")
        .accessibilityHint("Selects \(mode.title) mode. You can change this anytime in Settings.")
    }
}

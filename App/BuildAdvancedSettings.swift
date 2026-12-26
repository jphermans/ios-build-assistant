import SwiftUI

/// Extra build tweaks shown in the Advanced-only Settings → Build tab. Stored
/// in settings.sqlite3 and applied as safe argv additions to xcodebuild; never
/// written into the project's files unless the project is built by the app.
struct BuildAdvancedSettings: Codable, Equatable {
    var cleanBeforeBuild: Bool = false
    var quietXcodebuild: Bool = false
    /// 0 means Xcode's automatic job count. Values above 32 are clamped.
    var jobs: Int = 0
    var keepResultBundle: Bool = false

    init(cleanBeforeBuild: Bool = false, quietXcodebuild: Bool = false, jobs: Int = 0, keepResultBundle: Bool = false) {
        self.cleanBeforeBuild = cleanBeforeBuild
        self.quietXcodebuild = quietXcodebuild
        self.jobs = Self.normalizedJobs(jobs)
        self.keepResultBundle = keepResultBundle
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cleanBeforeBuild = try container.decodeIfPresent(Bool.self, forKey: .cleanBeforeBuild) ?? false
        quietXcodebuild = try container.decodeIfPresent(Bool.self, forKey: .quietXcodebuild) ?? false
        jobs = Self.normalizedJobs(try container.decodeIfPresent(Int.self, forKey: .jobs) ?? 0)
        keepResultBundle = try container.decodeIfPresent(Bool.self, forKey: .keepResultBundle) ?? false
    }

    static func normalizedJobs(_ value: Int) -> Int {
        guard value > 1 else { return 0 }
        return min(value, 32)
    }

    /// Extra safe xcodebuild arguments appended before the action.
    var extraArguments: [String] {
        var args: [String] = []
        if quietXcodebuild { args.append("-quiet") }
        let count = Self.normalizedJobs(jobs)
        if count > 0 { args += ["-jobs", String(count)] }
        return args
    }

    /// Adds the result bundle path when enabled and returns whether the bundle
    /// should be created. `-resultBundlePath` is only added for archive/build.
    func withResultBundle(_ args: inout [String], outputFolder: URL) -> URL? {
        guard keepResultBundle else { return nil }
        let url = outputFolder.appendingPathComponent("Build.xcresult", isDirectory: true)
        try? FileManager.default.removeItem(at: url)
        args += ["-resultBundlePath", url.path]
        return url
    }
}

enum BuildAdvancedSettingsStore {
    static let storageKey = "build.advanced.v1"

    static func load() -> BuildAdvancedSettings {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(BuildAdvancedSettings.self, from: data) else {
            return BuildAdvancedSettings()
        }
        return decoded
    }

    static func save(_ settings: BuildAdvancedSettings) {
        var normalized = settings
        normalized.jobs = BuildAdvancedSettings.normalizedJobs(normalized.jobs)
        guard let data = try? JSONEncoder().encode(normalized) else { return }
        SettingsDatabase.set(data, forKey: storageKey)
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
    }
}

/// Advanced-only Settings → Build tab. The controls are hidden in Easy mode.
@MainActor struct BuildSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appTheme) private var appTheme
    @State private var settings = BuildAdvancedSettingsStore.load()
    @State private var status: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Advanced build options", systemImage: "hammer.circle.fill")
                    .appFont(.headline, weight: .semibold)
                    .foregroundStyle(appAccent)
                Text("These options apply to new builds started from Build & Install. Defaults preserve the normal build behavior; Easy mode ignores these tweaks and uses safe defaults.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))

            panel("Build actions") {
                VStack(alignment: .leading, spacing: 9) {
                    Toggle("Clean before building", isOn: binding(\.cleanBeforeBuild))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Runs xcodebuild clean before build/archive to avoid stale objects. Slower but useful after changing dependencies or build settings.")
                    Text("Runs the clean action before build or archive. Leave off for faster incremental builds.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Quiet xcodebuild output", isOn: binding(\.quietXcodebuild))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Adds -quiet so the Build Log is shorter; errors and warnings are still shown.")
                    Text("Adds -quiet. The Build Log keeps the important results while build steps stay compact.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Keep .xcresult bundle", isOn: binding(\.keepResultBundle))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .help("Adds -resultBundlePath so the run output folder contains Build.xcresult for Xcode's result viewer.")
                    Text("Writes Build.xcresult into the run's output folder (open it with Xcode).")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            panel("Parallel jobs") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 12) {
                        Stepper(value: Binding(get: { settings.jobs }, set: { value in
                            var copy = settings
                            copy.jobs = BuildAdvancedSettings.normalizedJobs(value)
                            update(copy)
                        }), in: 0...32) {
                            Text(settings.jobs == 0 ? "Automatic (Xcode default)" : "\(settings.jobs) jobs")
                                .appFont(.callout, weight: .semibold)
                                .frame(minWidth: 150, alignment: .leading)
                        }
                        .help("0 = automatic. 2–32 limits how many compile tasks run in parallel with xcodebuild -jobs.")
                        Spacer(minLength: 0)
                    }
                    Text("0 lets xcodebuild choose (usually based on CPU cores). Lower values reduce CPU/memory pressure on busy Macs; higher values can speed up large projects.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button("Reset Build Options") {
                    BuildAdvancedSettingsStore.reset()
                    settings = BuildAdvancedSettings()
                    status = "Advanced build options reset to defaults."
                }
                .controlSize(.small)
                if let status {
                    Text(status).appFont(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(_ keyPath: WritableKeyPath<BuildAdvancedSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { value in
            var copy = settings
            copy[keyPath: keyPath] = value
            update(copy)
        })
    }

    private func update(_ copy: BuildAdvancedSettings) {
        settings = copy
        BuildAdvancedSettingsStore.save(copy)
        status = "Saved. Applies to the next build."
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "slider.horizontal.3").appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }
}

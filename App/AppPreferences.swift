import SwiftUI

enum AppFontSize: String, CaseIterable, Identifiable, Codable {
    case small = "Small"
    case standard = "Default"
    case large = "Large"
    case extraLarge = "Extra Large"

    var id: String { rawValue }

    var dynamicTypeSize: DynamicTypeSize {
        switch self {
        case .small: return .medium
        case .standard: return .large
        case .large: return .xLarge
        case .extraLarge: return .xxLarge
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: return 0.9
        case .standard: return 1.0
        case .large: return 1.15
        case .extraLarge: return 1.3
        }
    }
}

enum LogFontSize: String, CaseIterable, Identifiable, Codable {
    case small = "Small"
    case standard = "Default"
    case large = "Large"

    var id: String { rawValue }

    var scale: CGFloat {
        switch self {
        case .small: return 0.85
        case .standard: return 1.0
        case .large: return 1.25
        }
    }
}

struct AppPreferences: Codable, Equatable {
    var fontSize: AppFontSize = .standard
    var logFontSize: LogFontSize = .standard
    var confirmBeforeBuild: Bool = true
    var autoOpenOutput: Bool = false
}

enum AppPreferencesStore {
    private static let storageKey = "app.preferences.v1"

    static func load() -> AppPreferences {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) else {
            return AppPreferences()
        }
        return decoded
    }

    static func save(_ preferences: AppPreferences) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        SettingsDatabase.set(data, forKey: storageKey)
    }
}

@MainActor final class AppPreferencesModel: ObservableObject {
    static let shared = AppPreferencesModel()

    @Published var prefs: AppPreferences {
        didSet { AppPreferencesStore.save(prefs) }
    }

    private init() {
        prefs = AppPreferencesStore.load()
    }

    func update(_ transform: (inout AppPreferences) -> Void) {
        var copy = prefs
        transform(&copy)
        if copy != prefs { prefs = copy }
    }
}

private struct LogFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

private struct AppFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1.0
}

private struct ConfirmBeforeBuildKey: EnvironmentKey {
    static let defaultValue: Bool = true
}

private struct AutoOpenOutputKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

extension EnvironmentValues {
    var appFontScale: CGFloat {
        get { self[AppFontScaleKey.self] }
        set { self[AppFontScaleKey.self] = newValue }
    }

    var logFontScale: CGFloat {
        get { self[LogFontScaleKey.self] }
        set { self[LogFontScaleKey.self] = newValue }
    }

    var confirmBeforeBuild: Bool {
        get { self[ConfirmBeforeBuildKey.self] }
        set { self[ConfirmBeforeBuildKey.self] = newValue }
    }

    var autoOpenOutput: Bool {
        get { self[AutoOpenOutputKey.self] }
        set { self[AutoOpenOutputKey.self] = newValue }
    }
}

/// Wraps every SwiftUI window so app preferences (text size, log size and build
/// behaviour) apply immediately and consistently across the whole app.
@MainActor struct AppPreferencesHost<Content: View>: View {
    @ObservedObject private var model = AppPreferencesModel.shared
    @ObservedObject private var themeModel = AppThemeModel.shared
    @ObservedObject private var experienceModel = AppExperienceModel.shared
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.appFontScale, model.prefs.fontSize.scale)
            .environment(\.dynamicTypeSize, model.prefs.fontSize.dynamicTypeSize)
            .environment(\.logFontScale, model.prefs.logFontSize.scale)
            .environment(\.confirmBeforeBuild, model.prefs.confirmBeforeBuild)
            .environment(\.autoOpenOutput, model.prefs.autoOpenOutput)
            .environment(\.appTheme, themeModel.theme)
            .environment(\.appAccent, themeModel.theme.accentForeground)
            .environment(\.appExperienceMode, experienceModel.mode)
            .tint(themeModel.theme.accentForeground)
            .accentColor(themeModel.theme.accentColor)
            .font(.system(size: 13 * model.prefs.fontSize.scale))
    }
}

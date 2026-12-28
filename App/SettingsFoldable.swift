import SwiftUI

/// Shared filter/expand state for settings pages: a search string that hides
/// cards whose title does not match, plus Expand All / Collapse All broadcast
/// through `.settingsFoldAll`.
@MainActor final class SettingsFilterState: ObservableObject {
    static let shared = SettingsFilterState()
    @Published var query = ""
    private init() {}
}

/// Persisted expand/collapse state for settings cards so a folded card stays
/// folded across sessions (stored as "1"/"0" in settings.sqlite3).
/// User preference for reduced animation (Settings → App → Reduce motion).
enum AppMotion {
    static let reduceKey = "ui.reduceMotion.v1"
    static var isReduced: Bool {
        get { SettingsDatabase.bool(forKey: reduceKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: reduceKey) }
    }
}

enum SettingsFold {
    static let keyPrefix = "settings.fold.v1."

    static func key(_ id: String) -> String { keyPrefix + id }

    static func slug(_ text: String) -> String {
        var result = ""
        var lastDash = false
        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                lastDash = false
            } else if !lastDash, !result.isEmpty {
                result.append("-")
                lastDash = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func isExpanded(_ id: String, default defaultValue: Bool = true) -> Bool {
        guard let raw = SettingsDatabase.string(forKey: key(id)) else { return defaultValue }
        return raw == "1"
    }

    static func setExpanded(_ id: String, _ expanded: Bool) {
        SettingsDatabase.set(expanded ? "1" : "0", forKey: key(id))
    }
}

/// Standard settings card/panel that can fold: a clickable header row with a
/// chevron toggles the content and remembers the state. Used by Settings,
/// MCP, Automation and Terminal settings so long cards stay compact.
struct SettingsFoldPanel<Content: View>: View {
    let foldID: String
    let title: String
    let icon: String
    let tint: Color?
    let defaultExpanded: Bool
    let headerStyle: HeaderStyle
    let padding: CGFloat
    let radius: CGFloat
    let surfaceOpacity: Double
    let strokeOpacity: Double
    let content: Content
    @State private var expanded: Bool

    enum HeaderStyle {
        case headline
        case accentLabel
        case boldTitle
    }

    init(
        foldID: String,
        title: String,
        icon: String,
        tint: Color? = nil,
        headerStyle: HeaderStyle = .headline,
        defaultExpanded: Bool = true,
        padding: CGFloat = 14,
        radius: CGFloat = 12,
        surfaceOpacity: Double = 0.042,
        strokeOpacity: Double = 0.09,
        @ViewBuilder content: () -> Content
    ) {
        self.foldID = foldID
        self.title = title
        self.icon = icon
        self.tint = tint
        self.headerStyle = headerStyle
        self.defaultExpanded = defaultExpanded
        self.padding = padding
        self.radius = radius
        self.surfaceOpacity = surfaceOpacity
        self.strokeOpacity = strokeOpacity
        self.content = content()
        _expanded = State(initialValue: SettingsFold.isExpanded(foldID, default: defaultExpanded))
    }

    @ViewBuilder
    var body: some View {
        if matchesFilter {
            cardBody
        }
    }

    private var cardBody: some View {
        VStack(alignment: .leading, spacing: headerSpacing) {
            Button {
                let apply = {
                    expanded.toggle()
                    SettingsFold.setExpanded(foldID, expanded)
                }
                if AppMotion.isReduced { apply() } else { withAnimation(.easeInOut(duration: 0.15), apply) }
            } label: {
                HStack(spacing: 8) {
                    headerLabel
                    Spacer(minLength: 8)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(expanded ? "Collapse \(title)" : "Expand \(title)")
            .accessibilityLabel("\(title), \(expanded ? "expanded" : "collapsed")")
            .accessibilityHint(expanded ? "Collapses this card" : "Expands this card")
            if expanded {
                content
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(surfaceOpacity), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(strokeOpacity)))
        .onReceive(NotificationCenter.default.publisher(for: .settingsFoldAll)) { notification in
            guard let expand = notification.object as? Bool else { return }
            let apply = {
                expanded = expand
                SettingsFold.setExpanded(foldID, expand)
            }
            if AppMotion.isReduced { apply() } else { withAnimation(.easeInOut(duration: 0.15), apply) }
        }
        .onChange(of: filter.query) { _, newQuery in
            if !newQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, matchesFilter, !expanded {
                expanded = true
            }
        }
    }

    @ViewBuilder private var headerLabel: some View {
        switch headerStyle {
        case .headline:
            Label(title, systemImage: icon).appFont(.headline)
        case .accentLabel:
            Label(title, systemImage: icon)
                .appFont(.callout, weight: .semibold)
                .foregroundStyle(tint ?? .accentColor)
        case .boldTitle:
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint ?? .accentColor).font(.system(size: 19 * appFontScale, weight: .semibold))
                Text(title).font(.system(size: 18 * appFontScale, weight: .bold))
            }
        }
    }

    private var headerSpacing: CGFloat {
        switch headerStyle {
        case .boldTitle: return 11
        case .accentLabel: return 10
        case .headline: return 11
        }
    }

    @Environment(\.appFontScale) private var appFontScale
    @ObservedObject private var filter = SettingsFilterState.shared

    private var matchesFilter: Bool {
        let trimmed = filter.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }
        let haystack = (title + " " + icon).lowercased()
        return trimmed.split(separator: " ").map(String.init).allSatisfy { haystack.contains($0) }
    }
}

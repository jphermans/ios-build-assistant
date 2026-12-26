import SwiftUI

/// Compact framework badge shown in the project library and Recent Projects.
/// Native SwiftUI projects show the Swift bird; framework plugin projects show
/// the `iconName` and `badgeTitle` declared by their FrameworkPlugin, so future
/// plugins are labelled automatically without touching the project lists.
struct ProjectFrameworkBadge: View {
    let frameworkPluginID: String?
    var compact: Bool = false

    @Environment(\.appFontScale) private var appFontScale

    private var info: FrameworkSupport.ProjectFrameworkBadgeInfo {
        FrameworkSupport.projectBadge(for: frameworkPluginID)
    }

    private var tint: Color {
        if info.isNative { return Color.orange }
        switch info.id {
        case FrameworkSupport.webviewID: return Color.teal
        default: return Color.accentColor
        }
    }

    var body: some View {
        HStack(spacing: compact ? 3 : 4) {
            Image(systemName: info.iconName)
                .font(.system(size: (compact ? 9 : 10) * appFontScale, weight: .semibold))
            Text(info.title)
                .appFont(compact ? .caption2 : .caption, weight: .semibold)
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 2 : 2.5)
        .background(tint.opacity(0.13), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.28)))
        .fixedSize(horizontal: true, vertical: false)
        .help("Framework: \(info.title)")
        .accessibilityLabel("Framework: \(info.title)")
    }
}

import SwiftUI

/// Shared state for an in-flight framework install (the private Node.js runtime
/// for Capacitor 9 or the private Rust toolchain for Tauri v2). `runInstall`
/// feeds it no matter which page started the install, so one floating progress
/// bar can hover over the whole window instead of being pinned inside a page.
@MainActor final class FrameworkInstallCenter: ObservableObject {
    static let shared = FrameworkInstallCenter()

    /// Progress of the running install, nil when nothing is installing.
    @Published private(set) var progress: FrameworkInstallProgress?
    /// True while an install runs (also before the first progress report).
    @Published private(set) var isInstalling = false
    /// Short tail of the installer output for the floating bar's detail line.
    @Published private(set) var recentLines: [String] = []
    /// The framework that is installing (`capacitor` or `tauri`).
    @Published private(set) var frameworkID = ""

    private init() {}

    func begin(frameworkID: String) {
        self.frameworkID = frameworkID
        recentLines = []
        isInstalling = true
        progress = FrameworkInstallProgress(fraction: 0, phase: "Starting the install…", frameworkID: frameworkID)
    }

    func update(_ value: FrameworkInstallProgress) {
        if !isInstalling {
            isInstalling = true
        }
        frameworkID = value.frameworkID
        progress = value
    }

    func appendLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentLines.append(trimmed)
        if recentLines.count > 3 {
            recentLines.removeFirst(recentLines.count - 3)
        }
    }

    func finish(success: Bool) {
        if success, let progress {
            self.progress = FrameworkInstallProgress(fraction: 1, phase: progress.phase, frameworkID: progress.frameworkID)
        }
        isInstalling = false
    }
}

/// Floating progress bar shown above every page while a framework installs, so
/// the user always sees what is happening — even after scrolling or switching
/// to another page in the window.
struct FrameworkInstallFloatingBar: View {
    @ObservedObject private var center = FrameworkInstallCenter.shared
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    private var isTauri: Bool {
        let id = center.progress?.frameworkID ?? center.frameworkID
        return id == FrameworkSupport.tauriID
    }

    private var title: String {
        isTauri
            ? "Installing the private Rust toolchain (Tauri v2)"
            : "Installing the private Node.js runtime (Capacitor 9)"
    }

    var body: some View {
        if center.isInstalling {
            let progress = center.progress
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(title)
                        .appFont(.caption, weight: .semibold)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Text(progress?.percentText ?? "…")
                        .appFont(.caption, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: progress?.clampedFraction ?? 0, total: 1)
                    .progressViewStyle(.linear)
                Text(progress?.phase ?? "Starting the install…")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(width: 460, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(appAccent.opacity(0.30)))
            .shadow(color: .black.opacity(appearance == .dark ? 0.45 : 0.18), radius: 16, x: 0, y: 8)
            .padding(.bottom, 44)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue("\(progress?.percentText ?? "") \(progress?.phase ?? "")")
        }
    }
}

extension View {
    /// Adds the floating framework-install progress bar above this view.
    func frameworkInstallFloatingBar() -> some View {
        overlay(alignment: .bottom) {
            FrameworkInstallFloatingBar()
                .animation(.easeInOut(duration: 0.2), value: FrameworkInstallCenter.shared.isInstalling)
        }
    }
}

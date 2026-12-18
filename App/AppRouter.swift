import SwiftUI
import AppKit

enum AppPage: Equatable {
    case newProject
    case settings
    case help
    case about
}

/// Single-window router: every helper page (New Project, App/AI Settings, Help and
/// About) appears over the main window instead of opening extra windows, so
/// Command-Tab always shows one iOS Build Assistant window and the Builder state
/// stays alive behind the page.
@MainActor final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var page: AppPage?
    /// When AI/App Settings is opened from New Project, closing Settings returns
    /// to the still-mounted New Project draft.
    @Published var settingsReturnPage: AppPage?
    @Published var settingsTab: SettingsTab = .app

    private init() {}

    var showsNewProject: Bool {
        page == .newProject || (page == .settings && settingsReturnPage == .newProject)
    }

    func showNewProject() {
        page = .newProject
        settingsReturnPage = nil
    }

    func showSettings(tab: SettingsTab) {
        settingsTab = tab
        if page == .settings {
            NotificationCenter.default.post(name: .settingsTabRequested, object: tab.rawValue)
            return
        }
        settingsReturnPage = page == .newProject ? .newProject : nil
        page = .settings
        NotificationCenter.default.post(name: .settingsTabRequested, object: tab.rawValue)
    }

    func showHelp() {
        page = .help
        settingsReturnPage = nil
    }

    func showAbout() {
        page = .about
        settingsReturnPage = nil
    }

    func closeCurrentPage() {
        switch page {
        case .settings: close("settings")
        case .newProject: close("newProject")
        case .help: close("help")
        case .about: close("about")
        case nil: break
        }
    }

    func close(_ id: String) {
        switch id {
        case "settings":
            if let returnPage = settingsReturnPage {
                settingsReturnPage = nil
                page = returnPage
            } else {
                page = nil
            }
        case "newProject":
            settingsReturnPage = nil
            if page == .newProject { page = nil }
        case "help":
            if page == .help { page = nil }
        case "about":
            if page == .about { page = nil }
        default:
            page = nil
        }
    }
}

@MainActor struct AppRootView: View {
    @ObservedObject private var router = AppRouter.shared
    @Environment(\.colorScheme) private var appearance

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    var body: some View {
        ZStack {
            BuilderView()
                .opacity(router.page == nil ? 1 : 0)
                .allowsHitTesting(router.page == nil)
                .accessibilityHidden(router.page != nil)

            if router.showsNewProject {
                NewProjectView()
                    .opacity(router.page == .newProject ? 1 : 0)
                    .allowsHitTesting(router.page == .newProject)
                    .accessibilityHidden(router.page != .newProject)
            }

            if router.page == .settings {
                SettingsView(initialTab: router.settingsTab)
            }

            if router.page == .help {
                HelpView()
            }

            if router.page == .about {
                ZStack {
                    canvas.ignoresSafeArea()
                    AboutView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvas)
            }
        }
        .frame(minWidth: 870, minHeight: 610)
        .background(canvas)
    }
}

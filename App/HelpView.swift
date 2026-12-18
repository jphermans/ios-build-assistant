import SwiftUI

private struct HelpTopic: Identifiable {
    let id: String
    let icon: String
    let title: String
    let sections: [(String, [String])]
}

private let topics: [HelpTopic] = [
    .init(id: "quick", icon: "play.circle", title: "Quick start", sections: [
        ("Build a project", [
            "New Project… in the header (or File › New iOS Project, ⌘N) creates a new SwiftUI iOS project in a separate window. Add an app idea to let the AI builder write a multi-file SwiftUI app, or leave the prompt empty for the plain starter.",
            "Settings › Appearance switches the whole app between System, Light and Dark. The choice is saved and applied to every window immediately.",
            "Check the Environment panel at the top first. It lists what is required to build and what is optional, and enables Review Build only when Xcode and the iOS SDK are ready.",
            "Open Project… selects a .xcodeproj or .xcworkspace. Scan Folder… looks inside the folder you pick; if it finds several projects, a picker lets you choose one.",
            "Choose one of the project’s shared schemes. Configuration defaults to Release, and the minimum iOS version is passed to the build as IPHONEOS_DEPLOYMENT_TARGET.",
            "Choose iPhone, iPad or Simulator. iPhone and iPad use the generic iOS device destination; Simulator uses the simulator SDK.",
            "Set signing if you are building for a device. Simulator builds need no signing.",
            "Review Build… shows a summary before starting. The build log and status bar report progress; Build runs one operation at a time."
        ]),
        ("What is produced", [
            "Each run creates a timestamped and short-ID-named folder inside your selected build folder (default: build next to the project).",
            "App.xcarchive contains the archived app. Device runs also get an Export folder with the exported .ipa.",
            "The generated ExportOptions.plist is kept with the run so you can inspect the export settings. Show Output opens the run folder in Finder."
        ])
    ]),
    .init(id: "newproject", icon: "plus.circle", title: "New project", sections: [
        ("Create without Xcode", [
            "New Project… in the header (or File › New iOS Project, ⌘N) opens a separate window that asks for an app name, organization identifier, minimum iOS version, device support and a parent folder.",
            "The app name must use letters and numbers and start with a letter; the bundle ID is built as organization.appname. The project is created in a new folder named after the app; an existing folder is refused so nothing is overwritten.",
            "Create Project writes a scaffold: App/<AppName>App.swift and App/ContentView.swift, plus Models/, Views/, Components/, Store/ and Resources/Assets.xcassets, project.yml and .gitignore. It runs xcodegen generate, creates a shared scheme, closes the window and loads the .xcodeproj into Build & Install.",
            "XcodeGen is required only to create or regenerate projects; it is not needed to build existing apps. The preview panel shows whether it is installed and can run brew install xcodegen when Homebrew is available. Full Xcode and the iOS SDK are still required to compile and install the generated app.",
            "The new project starts at marketing version 0.1.0 and build 1, with iPhone/iPad orientations and a generated Info.plist. Add your own app icon and signing team in the project afterwards if you need them."
        ])
    ]),
    .init(id: "ai", icon: "sparkles", title: "AI builder (BYOK)", sections: [
        ("Configure a provider", [
            "Settings… in the header (or the app menu › Settings…, ⌘,) opens the settings page. At the top, Appearance lets you choose System, Light or Dark; it applies to every window immediately and is remembered. Below that, choose a provider, edit its base URL if needed, type or pick a model, paste your API key and press Save.",
            "Tokens are stored per provider in a protected file (owner-only 0600) at ~/Library/Application Support/iOS Build Assistant/ai-tokens.json. They are never written to UserDefaults, project files or logs. Use Clear to remove a stored token.",
            "A Test Token button appears beside the key status as soon as a token is entered (keyless custom endpoints show Test Endpoint). It sends a tiny request to verify the provider, model and key; the result appears in the footer. Custom (OpenAI-compatible) endpoints work without a key for local servers such as Ollama or LM Studio."
        ]),
        ("Generate an app", [
            "Open New Project…, enter the app name and organization, then add an app idea in the AI builder panel. Create with AI asks the selected model for a complete multi-file SwiftUI app.",
            "TipSplit example fills the app name and a short tip-calculator prompt — a small demo that keeps token use low and works well with inexpensive models.",
            "While the agent works, the sparkle icon animates and the Agent output panel on the right logs each step (provider/model, endpoint, request, response size and time, validation, file list, writes and XcodeGen) with a running timer.",
            "The agent returns its files as plain-text `===FILE: path===` blocks rather than JSON, and the app also understands fenced Markdown sections and repaired JSON. If a response is incomplete or malformed, Agent output shows the detailed reason and a short preview, and the app retries once with a correction prompt.",
            "The agent returns a root ContentView plus separate Models, Views, Components and Store files using modern iOS 18 SwiftUI patterns such as @Observable, @State and @Bindable, NavigationStack, ContentUnavailableView and LazyVStack. It never writes the @main entry point; the app supplies that.",
            "Returned files are validated (Swift files only, safe relative paths, at least four files, App/ContentView.swift required and at least one file in Models/, Views/, Components/ or Store/), written into the scaffold, then XcodeGen generates the .xcodeproj and shared scheme.",
            "Leave the prompt empty to keep the plain SwiftUI starter. If the first model response is unusable, the app retries once with a correction request and shows the error if it still fails."
        ]),
        ("What is sent", [
            "Only when you create with AI or press Test Token: your prompt, app name, bundle ID, minimum iOS version, device support and selected model are sent directly to the base URL you configured, using your token. No account or analytics service is involved.",
            "The generated app is written locally and still has to be built by you in Build & Install with full Xcode and the iOS SDK."
        ])
    ]),
    .init(id: "setup", icon: "wrench.and.screwdriver", title: "Environment & tools", sections: [
        ("Required vs optional", [
            "The Environment panel checks your toolchain on launch and whenever you press Recheck. Required to build: full Xcode 16 or newer, selected as the active developer directory, and its iOS SDK.",
            "Optional rows are grouped under OPTIONAL · NOT NEEDED TO BUILD. XcodeGen is not needed to build existing apps; it is used to create new projects and to regenerate this app's own Xcode project from project.yml. Homebrew is only used for source tools such as XcodeGen. Neither is needed to build or install existing iOS apps.",
            "Use the chevron beside Recheck to expand or collapse the full tool list. When everything required is installed, the panel collapses to a short summary."
        ]),
        ("Installing what is missing", [
            "Open App Store opens the App Store page for Xcode. After installing it, open Xcode once so it finishes its first-launch component setup, then press Recheck.",
            "If Xcode is installed but the command-line tools are selected, Use Xcode asks for administrator approval and switches the active developer directory with xcode-select. macOS handles the password prompt; the app never sees your password.",
            "If XcodeGen is missing and Homebrew is available, Install runs brew install xcodegen in the background and writes its output to the Build Log. The New Project window has the same Install action. Get Homebrew opens brew.sh; Homebrew is never installed automatically.",
            "Review Build stays disabled and the status bar shows Setup needed until Xcode and the iOS SDK are ready. Fix the required row, press Recheck, and the build controls unlock."
        ])
    ]),
    .init(id: "destination", icon: "iphone.and.arrow.forward", title: "Destinations & installing", sections: [
        ("iPhone and iPad", [
            "Both device destinations use the generic iOS destination. The real device model you choose only determines which devices appear for installation.",
            "Install after build lists paired physical devices that devicectl reports for that model. Refresh rescans. Only one device is installed at a time.",
            "The exported IPA is unpacked into a temporary folder and its .app is handed to devicectl. The original IPA is untouched. App Store Connect exports do not offer installation."
        ]),
        ("Simulator", [
            "The simulator list includes available iOS runtimes, with the runtime version and a Booted marker.",
            "Install after build boots the chosen simulator, waits until it is ready, opens Simulator and installs the archived .app with simctl.",
            "Installation is optional: leave Install after build off to archive without launching Simulator.",
        ])
    ]),
    .init(id: "signing", icon: "checkmark.seal", title: "Signing", sections: [
        ("Automatic", [
            "Automatic uses the project’s signing configuration, sets CODE_SIGN_STYLE=Automatic and passes -allowProvisioningUpdates to both archive and export. When available, the Team ID is filled from the teams saved in Xcode Settings › Accounts so Xcode does not have to be open to find the team.",
            "Team ID is optional. Enter exactly 10 uppercase letters or digits; leave it blank when the project already has a valid team. Use the Xcode menu beside the field to choose a team read from Xcode Settings › Accounts or installed provisioning profiles, or click the refresh button to read them again.",
            "Xcode must be signed in to the right Apple account in Settings › Accounts. This app only reads the saved team IDs and installed provisioning profiles; it never reads or stores your Apple password."
        ]),
        ("Manual", [
            "Manual sets CODE_SIGN_STYLE=Manual. The Archive profile is used for the archive with PROVISIONING_PROFILE_SPECIFIER; leave it blank to use the target’s existing profile.",
            "The Export profile is optional and is for the main app when exporting. The Archive and Export menus list the provisioning profiles installed in Xcode’s Provisioning Profiles folders (name and app identifier, expired profiles disabled) and also offer Choose File… for a .mobileprovision file. Choosing a profile fills the Team ID from that profile when known.",
            "Profiles are checked for a UUID, expiry and team. A copy is stored in Xcode’s user Provisioning Profiles folder if it is not already there. No certificate or profile is modified.",
            "The export profile map covers the main app and any embedded app or app extension that has an embedded.mobileprovision. Teams must match when both are known."
        ]),
        ("Export methods", [
            "Development is suitable for testing on registered devices. Ad Hoc is for registered distribution devices. App Store Connect prepares a submission.",
            "On Xcode versions that support the new method names, the app maps these to debugging, release-testing and app-store-connect; older versions use development, ad-hoc and app-store."
        ])
    ]),
    .init(id: "log", icon: "exclamationmark.triangle", title: "Errors & recovery", sections: [
        ("Reading the log", [
            "The log shows each command with its arguments, followed by xcodebuild, simctl or devicectl output. Save Log… writes the text to a file for sharing.",
            "A stage failure stops the run and leaves earlier artifacts in place. Fix the reported issue and run again; timestamps keep runs separate.",
            "“Scheme listing requires an existing .xcodeproj or .xcworkspace” means the project path no longer exists or is the wrong file type.",
            "“No schemes found” usually means the scheme is not shared. Open the project in Xcode, manage schemes and enable Shared before retrying."
        ]),
        ("Common blockers", [
            "A missing iOS SDK or “requires Xcode” message means xcode-select points at Command Line Tools. Select a full Xcode installation in Xcode › Settings › Locations or with sudo xcode-select -s /Applications/Xcode.app/Contents/Developer.",
            "A team error means the Team ID is malformed, blank where a team is required, or does not match the chosen profile. Team IDs have 10 alphanumeric characters.",
            "An expired or invalid profile is rejected before the build uses it. Export a fresh profile from the Apple Developer portal.",
            "“Expected one .ipa” or “Expected one .app” means the scheme produced another artifact shape. Check that the scheme builds one iOS app."
        ])
    ]),
    .init(id: "privacy", icon: "lock.shield", title: "Privacy & shortcuts", sections: [
        ("Local tools and files", [
            "The app runs local Xcode command-line tools (xcodebuild, simctl, devicectl and security). It has no account or analytics. When you use the AI builder or Test Token, it contacts only the provider and base URL configured in Settings, using your token from the protected token file.",
            "Project paths, team IDs and log text stay on this Mac. Profiles are copied into your local Xcode profiles folder only when you choose manual signing.",
            "The app does not change your Xcode project, scheme definitions, source files or certificates."
        ]),
        ("Keyboard", [
            "Command-? opens this Help page from the Help menu. Command-Q quits the app. Standard macOS text editing shortcuts work in the editable fields.",
            "Close this window with Escape or the Close button. Opening Help or About again brings the existing window forward."
        ])
    ])
]

struct HelpView: View {
    @State private var topic = topics[0].id
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        NavigationSplitView {
            List(topics, selection: $topic) { item in
                Label(item.title, systemImage: item.icon).tag(item.id)
            }
            .navigationSplitViewColumnWidth(min: 225, ideal: 240)
        } detail: {
            ScrollView {
                let selected = topics.first { $0.id == topic } ?? topics[0]
                VStack(alignment: .leading, spacing: 20) {
                    Label(selected.title, systemImage: selected.icon).font(.title2.bold())
                    ForEach(Array(selected.sections.enumerated()), id: \.offset) { _, section in
                        VStack(alignment: .leading, spacing: 9) {
                            Text(section.0).font(.headline)
                            ForEach(section.1, id: \.self) { paragraph in
                                HStack(alignment: .firstTextBaseline, spacing: 9) {
                                    Text("•").foregroundStyle(.secondary)
                                    Text(paragraph).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Text("Version \(AppWindows.marketingVersion) (\(AppWindows.buildNumber)) · © 2026 JPHsystems")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Close") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut(.cancelAction)
                    }
                }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 660, minHeight: 500)
        .background(appearance == .dark ? Color(red: 17/255, green: 23/255, blue: 31/255) : Color(red: 235/255, green: 240/255, blue: 247/255))
    }
}

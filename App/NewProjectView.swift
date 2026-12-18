import SwiftUI
import AppKit

extension Notification.Name {
    static let openCreatedProject = Notification.Name("io.jphsystems.IOSBuildAssistant.openCreatedProject")
}

@MainActor struct NewProjectView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.logFontScale) private var logFontScale
    @Environment(\.appFontScale) private var appFontScale
    @FocusState private var focusedField: Field?
    @State private var name = ""
    @State private var organization = "com.example"
    @State private var minimum = "18.0"
    @State private var devices = ProjectDeviceSupport.universal
    @State private var destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Developer", isDirectory: true)
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var checkingTools = true
    @State private var xcodegenVersion: String?
    @State private var xcodegenBusy = false
    @State private var brewPath: String?
    @State private var prompt = ""
    @State private var aiSettings = AISettingsStore.load()
    @State private var aiKey = ""
    @State private var activity: String?
    @State private var agentOutput: [String] = []
    @State private var agentStartedAt: Date?

    private static let examplePrompt = "A modern tip calculator with bill amount, tip percentage chips, number of people and a summary card."

    private enum Field: Hashable {
        case name, organization, minimum, prompt
    }

    private var request: NewProjectRequest {
        NewProjectRequest(name: name, organization: organization, minimum: minimum, devices: devices, destination: destination)
    }

    private var trimmedPrompt: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var usingAI: Bool { !trimmedPrompt.isEmpty }
    private var aiReady: Bool { aiSettings.validationError(token: aiKey) == nil }
    private var issue: String? { request.validationError() }
    private var xcodegenReady: Bool { xcodegenVersion != nil }
    private var canCreate: Bool {
        !busy && !xcodegenBusy && !checkingTools && xcodegenReady && issue == nil &&
        (!usingAI || (aiReady && trimmedPrompt.count >= 6))
    }

    private var canvas: Color {
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    private var previewName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "MyApp" : trimmed
    }

    private var previewOrganization: String {
        let trimmed = organization.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "com.example" : trimmed
    }

    private var previewMinimum: String {
        let trimmed = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "18.0" : trimmed
    }

    private var previewBundleID: String { "\(previewOrganization).\(previewName)" }
    private var previewFolder: URL { destination.appendingPathComponent(previewName, isDirectory: true) }
    private var folderExists: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && FileManager.default.fileExists(atPath: previewFolder.path)
    }

    private var fileTree: String {
        """
        \(previewName)/
        ├── project.yml
        ├── .gitignore
        └── \(previewName)/
            ├── App/
            │   ├── \(previewName)App.swift
            │   └── ContentView.swift
            ├── Models/
            ├── Views/
            ├── Components/
            ├── Store/
            └── Resources/
                └── Assets.xcassets/
        """
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        projectPanel
                        aiPanel
                        targetPanel
                        locationPanel
                    }.padding(16)
                }.frame(width: 430).disabled(busy || xcodegenBusy)
                Divider()
                ScrollView {
                    previewPanel.padding(16)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 860, minHeight: 620)
        .background(canvas)
        .task {
            refreshTools()
            refreshAI()
            focusedField = .name
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiSettingsChanged)) { _ in
            refreshAI()
            errorMessage = nil
        }
        .onChange(of: name) { errorMessage = nil }
        .onChange(of: organization) { errorMessage = nil }
        .onChange(of: minimum) { errorMessage = nil }
        .onChange(of: devices) { errorMessage = nil }
        .onChange(of: destination) { errorMessage = nil }
        .onChange(of: prompt) { errorMessage = nil }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 74/255.0, green: 150/255.0, blue: 244/255.0), Color(red: 38/255.0, green: 104/255.0, blue: 204/255.0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "plus")
                    .font(.system(size: 23 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("New iOS Project").appFont(.title2, weight: .bold)
                Text("Create a SwiftUI app and an Xcode project without opening Xcode.").foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                if usingAI {
                    AgentIcon(active: busy, size: 12)
                } else {
                    Image(systemName: "swift")
                }
                Text(usingAI ? (busy ? "AI agent working" : "AI agent") : "SwiftUI starter")
            }
                .appFont(.caption, weight: .medium)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(busy && usingAI ? 0.18 : 0.12), in: Capsule())
                .animation(.easeInOut(duration: 0.25), value: busy)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var projectPanel: some View {
        panel("App", icon: "app.dashed") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("App name")
                TextField("MyApp", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("App name")
                    .focused($focusedField, equals: .name)
                Text("Letters and numbers, starting with a letter.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

                fieldLabel("Organization identifier")
                TextField("com.example", text: $organization)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Organization identifier")
                    .focused($focusedField, equals: .organization)

                HStack(spacing: 6) {
                    Image(systemName: "number")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.tertiary)
                    Text("Bundle ID").appFont(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(previewBundleID)
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(.primary.opacity(0.82))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    private var aiPanel: some View {
        panel("AI builder", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("Low-token demo").appFont(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button { loadTipSplitExample() } label: {
                        Label("TipSplit example", systemImage: "wand.and.stars")
                    }
                    .controlSize(.small)
                    .disabled(busy)
                    .help("Fill a short tip-calculator prompt — a small example that works well with low-cost models")
                }
                ZStack(alignment: .topLeading) {
                    if prompt.isEmpty {
                        Text("Describe the app you want, e.g. a tip calculator with bill total, tip %, split and a card summary.")
                            .appFont(.callout)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 9)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $prompt)
                        .appFont(.callout)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .accessibilityLabel("App idea prompt")
                        .focused($focusedField, equals: .prompt)
                }
                .frame(height: 88)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.10)))

                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: aiReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(aiReady ? Color.green : Color.orange)
                        .font(.system(size: 12 * appFontScale, weight: .semibold))
                        .frame(width: 15, height: 16)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(aiTitle).appFont(.caption, weight: .semibold)
                        Text(aiDetail).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button("AI Settings…") { AppWindows.showSettings(tab: .ai) }
                        .controlSize(.small)
                }
            }
        }
    }

    private var aiTitle: String {
        if aiReady { return "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" }
        return "AI provider not ready"
    }

    private var aiDetail: String {
        if let issue = aiSettings.validationError(token: aiKey) {
            return issue + " Open AI Settings to choose a provider, model and key."
        }
        if usingAI {
            return "The agent will write App/ContentView plus separate Models, Views, Components and Store files using modern iOS 18 SwiftUI."
        }
        return "Enter an idea to generate a multi-file app, or leave empty for the starter. Tokens stay in a protected file."
    }


    private var targetPanel: some View {
        panel("Target", icon: "iphone.and.ipad") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Device support")
                Picker("Device support", selection: $devices) {
                    Text("iPhone").tag(ProjectDeviceSupport.phone)
                    Text("iPad").tag(ProjectDeviceSupport.pad)
                    Text("iPhone + iPad").tag(ProjectDeviceSupport.universal)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        fieldLabel("Minimum iOS")
                        TextField("18.0", text: $minimum)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 108)
                            .accessibilityLabel("Minimum iOS version")
                            .focused($focusedField, equals: .minimum)
                    }
                    Text("Deployment target for the generated app.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 5)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var locationPanel: some View {
        panel("Location", icon: "folder") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(.secondary)
                    Text(displayPath(destination))
                        .appFont(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(destination.path)
                    Spacer(minLength: 6)
                    Button("Choose…") { chooseDestination() }
                        .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(spacing: 6) {
                    Text("Project folder").appFont(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(displayPath(previewFolder))
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(folderExists ? Color.red : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(previewFolder.path)
                }
            }
        }
    }

    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Project preview", systemImage: "doc.text")
                .appFont(.headline)

            HStack(alignment: .top, spacing: 18) {
                miniPhone
                VStack(alignment: .leading, spacing: 9) {
                    Text(previewName)
                        .appFont(.title3, weight: .bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                    Text(previewBundleID)
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Divider().padding(.vertical, 2)
                    previewFact(icon: "iphone", text: "iOS \(previewMinimum)+")
                    previewFact(icon: "square.grid.2x2", text: devices.rawValue)
                    previewFact(icon: "paintbrush", text: usingAI ? "AI multi-file app" : "SwiftUI starter")
                    previewFact(icon: "shippingbox", text: "Version 0.1.0 (1)")
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !agentOutput.isEmpty {
                agentOutputPanel
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Files to create").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                Text(fileTree)
                    .font(.system(size: 11 * logFontScale, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.82))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                if usingAI {
                    Label("The agent will replace App/ContentView.swift and write more Swift files into Models/, Views/, Components/ and Store/.", systemImage: "sparkles")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            generatorStatus

            Text("The shared scheme opens in Build & Install automatically. Full Xcode is still required to compile the app.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var agentOutputPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    AgentIcon(active: busy, size: 12)
                    Text("Agent output").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                }
                if busy, let started = agentStartedAt {
                    TimelineView(.periodic(from: Date(), by: 1)) { context in
                        Text("· working \(Int(max(0, context.date.timeIntervalSince(started))))s")
                            .appFont(.caption, design: .monospaced)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 6)
                if !busy {
                    Button { agentOutput = [] } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help("Clear agent output")
                        .accessibilityLabel("Clear agent output")
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(agentOutput.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 10.5 * logFontScale, design: .monospaced))
                                .foregroundStyle(isProblemLogLine(line) ? Color.orange : Color.primary.opacity(0.86))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                    .padding(9)
                }
                .frame(height: 140)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.09)))
                .onChange(of: agentOutput.count) { _, _ in
                    guard !agentOutput.isEmpty else { return }
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo(agentOutput.count - 1, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func isProblemLogLine(_ line: String) -> Bool {
        line.contains("rejected") || line.contains("Stopped:") || line.contains("Error")
    }

    private func loadTipSplitExample() {
        name = "TipSplit"
        prompt = Self.examplePrompt
        errorMessage = nil
    }

    private func appendAgentOutput(_ raw: String) {
        let start = agentStartedAt ?? Date()
        let elapsed = String(format: "%5.1fs", max(0, Date().timeIntervalSince(start)))
        for part in raw.components(separatedBy: .newlines) {
            let line = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            agentOutput.append("\(elapsed)  \(line)")
        }
        if agentOutput.count > 240 {
            agentOutput.removeFirst(agentOutput.count - 240)
        }
    }

    private var miniPhone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(appearance == .dark ? Color.black.opacity(0.35) : Color.white)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.primary.opacity(0.14), lineWidth: 1.5))
                .shadow(color: .black.opacity(appearance == .dark ? 0 : 0.10), radius: 9, x: 0, y: 4)
            VStack(spacing: 0) {
                Capsule()
                    .fill(.primary.opacity(0.22))
                    .frame(width: 32, height: 5)
                    .padding(.top, 10)
                Spacer(minLength: 0)
                VStack(spacing: 7) {
                    Image(systemName: "swift")
                        .font(.system(size: 32 * appFontScale, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(previewName)
                        .font(.system(size: 15 * appFontScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 8)
                    Text("Built with SwiftUI")
                        .font(.system(size: 10 * appFontScale))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 130, height: 220)
            .padding(.horizontal, 10)
        }
        .frame(width: 130, height: 220)
        .accessibilityHidden(true)
    }

    private var generatorStatus: some View {
        HStack(alignment: .top, spacing: 8) {
            if checkingTools || xcodegenBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: xcodegenReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(xcodegenReady ? Color.green : Color.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(xcodegenTitle).appFont(.callout, weight: .medium)
                Text(xcodegenDetail).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let brewPath, !xcodegenReady, !xcodegenBusy, !checkingTools {
                Button("Install") { installXcodeGen(brewPath) }
                    .controlSize(.small)
            }
            Button { refreshTools() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(checkingTools || xcodegenBusy || busy)
                .help("Recheck XcodeGen")
                .accessibilityLabel("Recheck XcodeGen")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var xcodegenTitle: String {
        if checkingTools { return "Checking XcodeGen…" }
        if xcodegenBusy { return "Installing XcodeGen…" }
        if let version = xcodegenVersion { return "XcodeGen \(version) ready" }
        return "XcodeGen is required"
    }

    private var xcodegenDetail: String {
        if checkingTools { return "The new project needs XcodeGen to create its .xcodeproj." }
        if xcodegenBusy { return "Running brew install xcodegen with Homebrew." }
        if xcodegenReady { return "Creates \(previewName).xcodeproj with a shared scheme." }
        if brewPath != nil { return "Install it with Homebrew to generate the Xcode project. It is not needed to build existing projects." }
        return "Install Homebrew and XcodeGen from the Environment panel, then recheck."
    }

    private var footer: some View {
        HStack(spacing: 12) {
            footerStatus
            Spacer(minLength: 12)
            Button("Cancel") { AppWindows.closeWindow("newProject") }
                .keyboardShortcut(.cancelAction)
                .disabled(busy)
            Button(busy ? "Creating…" : (usingAI ? "Create with AI" : "Create Project")) { createProject() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footerStatus: some View {
        let state = footerState
        return HStack(spacing: 9) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: state.icon)
                    .foregroundStyle(state.color)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(state.title)
                    .appFont(.callout, weight: .medium)
                    .lineLimit(2)
                    .help(state.title)
                if let detail = state.detail {
                    Text(detail)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footerState: (icon: String, color: Color, title: String, detail: String?) {
        if busy {
            let detail = usingAI ? "Writing multiple Swift files — follow progress in Agent output on the right." : "Writing files and generating \(previewName).xcodeproj."
            return ("circle", .secondary, activity ?? "Creating project…", detail)
        }
        if let errorMessage {
            return ("exclamationmark.triangle.fill", .orange, errorMessage, nil)
        }
        if checkingTools {
            return ("circle", .secondary, "Checking tools…", "Looking for XcodeGen.")
        }
        if xcodegenBusy {
            return ("circle", .secondary, "Installing XcodeGen…", "Running brew install xcodegen.")
        }
        if !xcodegenReady {
            return ("exclamationmark.triangle.fill", .orange, "XcodeGen is required", "Install it from the panel on the right, then try again.")
        }
        if let issue {
            return ("circle", .secondary, issue, nil)
        }
        if usingAI && trimmedPrompt.count < 6 {
            return ("circle", .secondary, "Describe the app a bit more", "Use at least a short sentence so the agent knows what to build.")
        }
        if usingAI && !aiReady {
            return ("exclamationmark.triangle.fill", .orange, "AI provider not ready", aiSettings.validationError(token: aiKey) ?? "Open AI Settings to configure it.")
        }
        if usingAI {
            return ("checkmark.circle.fill", .green, "Ready to create \(previewName) with AI", "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel) writes the Swift files, then XcodeGen creates the project.")
        }
        return ("checkmark.circle.fill", .green, "Ready to create \(previewName).xcodeproj", "The new project opens in Build & Install when it is ready.")
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func previewFact(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11 * appFontScale, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 15)
            Text(text).appFont(.callout).foregroundStyle(.primary.opacity(0.82)).lineLimit(1)
        }
    }

    private func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.standardizedFileURL.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.message = "Choose where to create the project folder"
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if FileManager.default.fileExists(atPath: destination.path) { panel.directoryURL = destination }
        if panel.runModal() == .OK, let url = panel.url {
            destination = url.standardizedFileURL
        }
    }

    private func refreshTools() {
        checkingTools = true
        DispatchQueue.global(qos: .userInitiated).async {
            let current = SetupChecker.xcodegenVersion()
            let brew = SetupChecker.homebrewExecutable()
            DispatchQueue.main.async {
                xcodegenVersion = current
                brewPath = brew
                checkingTools = false
            }
        }
    }

    private func installXcodeGen(_ brew: String) {
        xcodegenBusy = true
        errorMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = SetupChecker.runCommand(brew, ["install", "xcodegen"])
            DispatchQueue.main.async {
                xcodegenBusy = false
                if result.succeeded {
                    refreshTools()
                } else {
                    let reason = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "see Homebrew output"
                    errorMessage = "XcodeGen install failed: \(reason)"
                }
            }
        }
    }

    private func refreshAI() {
        let settings = AISettingsStore.load()
        let key = AITokenStore.read(account: settings.provider.rawValue) ?? ""
        aiSettings = settings
        aiKey = key
    }

    private func createProject() {
        errorMessage = nil
        let request = request
        if let issue = request.validationError() {
            errorMessage = issue
            return
        }
        let idea = trimmedPrompt
        if idea.isEmpty {
            busy = true
            activity = "Creating project…"
            focusedField = nil
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome = Result { try ProjectCreator().create(request) }
                DispatchQueue.main.async { finish(outcome) }
            }
            return
        }
        guard idea.count >= 6 else {
            errorMessage = "Describe the app a bit more so the agent knows what to build."
            return
        }
        guard aiReady else {
            errorMessage = aiSettings.validationError(token: aiKey) ?? "Configure an AI provider in Settings."
            return
        }
        let settings = aiSettings
        let key = aiKey
        busy = true
        agentOutput = []
        agentStartedAt = Date()
        appendAgentOutput("Starting coding agent for \(previewName)…")
        appendAgentOutput("Target folder: \(request.folder.path)")
        activity = "Asking \(settings.provider.rawValue) to design your app…"
        focusedField = nil
        Task {
            do {
                let files = try await CodingAgent.generate(request: request, prompt: idea, settings: settings, token: key) { line in
                    appendAgentOutput(line)
                }
                appendAgentOutput("Writing \(files.count) Swift files into the scaffold folders…")
                activity = "Writing \(files.count) Swift files and generating \(previewName).xcodeproj…"
                let created = try await Task.detached(priority: .userInitiated) {
                    try ProjectCreator().create(request, generatedFiles: files)
                }.value
                appendAgentOutput("XcodeGen created \(created.project.lastPathComponent) · scheme \(created.scheme).")
                finish(.success(created))
            } catch {
                appendAgentOutput("Stopped: \(error.localizedDescription)")
                finish(.failure(error))
            }
        }
    }

    private func finish(_ outcome: Result<CreatedProject, Error>) {
        busy = false
        activity = nil
        agentStartedAt = nil
        switch outcome {
        case .success(let created):
            NotificationCenter.default.post(name: .openCreatedProject, object: created.project)
            AppWindows.closeWindow("newProject")
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

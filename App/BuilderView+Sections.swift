import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension BuilderView {
    var wizardView: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 14) {
                    if project != nil { setupPanel }
                    if project != nil { frameworkPreflightPanel }
                    if project == nil {
                        startHub
                    } else {
                        wizardProgress
                        if let recent = recentlyCreatedProject, recent == project, result == nil, wizardStep != .review {
                            nextStepCard
                        }
                        wizardCard
                    }
                }
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(minHeight: geometry.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var startHub: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("START HERE")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(appAccent)
                Text("What would you like to do?")
                    .appFont(.title2, weight: .bold)
                    .foregroundStyle(appAccent)
                Text("Start with an idea and let AI build the app, continue a project, pull one from GitHub, or manage your simulators. Everything stays in this one window.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button { AppWindows.showNewProject() } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20 * appFontScale, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Create a New iOS App with AI")
                                .appFont(.headline, weight: .bold)
                            Text("RECOMMENDED")
                                .font(.system(size: 9 * appFontScale, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.white.opacity(0.20), in: Capsule())
                        }
                        Text("Describe your app idea and let AI build a complete SwiftUI project.")
                            .appFont(.callout)
                            .opacity(0.92)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("You can also start from a plain SwiftUI starter with no AI prompt.")
                            .appFont(.caption)
                            .opacity(0.78)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 18 * appFontScale, weight: .semibold))
                        .padding(.top, 6)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.large)
            .fixedSize(horizontal: false, vertical: true)
            .help("Open the New Project wizard in Create mode. Enter an app name and prompt; the selected AI provider writes the SwiftUI files and Xcode project.")
            .accessibilityLabel("Create a New iOS App with AI. Describe your app idea and let AI build a complete SwiftUI project.")

            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    startHubSecondaryCard(
                        icon: "folder",
                        title: "Open an Existing Project",
                        detail: "Resume a project from your SQLite library, or open an .xcodeproj / folder from disk.",
                        primaryTitle: "Open Project Library…",
                        primaryHelp: "Show projects saved in settings.sqlite3 and import a folder or Xcode project from disk.",
                        action: {
                            refreshRecentProjects()
                            showingProjectPicker = true
                        },
                        extraActions: {
                            AnyView(
                                HStack(spacing: 6) {
                                    Button("Open File…") { openFilePanelForBuilder() }
                                        .controlSize(.small)
                                        .help("Open an .iosproject, .xcodeproj or .xcworkspace from disk")
                                    Button("Import Folder…") { importProjectFromDisk() }
                                        .controlSize(.small)
                                        .help("Copy an existing project folder or Xcode project into the SQLite library and open it")
                                }
                            )
                        }
                    )
                    startHubSecondaryCard(
                        icon: "arrow.down.to.line.circle",
                        title: "Pull from GitHub",
                        detail: "Clone a public repository, or pull updates for a private repository you can access.",
                        primaryTitle: "Pull from GitHub…",
                        primaryHelp: "Clone or pull a repository with your saved GitHub token (or without a token for public repos).",
                        action: { showingPullSheet = true },
                        extraActions: { AnyView(EmptyView()) }
                    )
                    startHubSecondaryCard(
                        icon: "iphone.gen3",
                        title: "Devices & Simulators",
                        detail: "Boot, shut down or erase Simulators, manage installed apps and follow live console logs.",
                        primaryTitle: "Devices & Simulators…",
                        primaryHelp: "Inspect iOS Simulators and paired devices, uninstall apps to clear stale icon caches, and stream live simulator logs.",
                        action: {
                            AppWindows.showDevicesSimulators(preferredBundleID: devicesManagerPreferredBundleID)
                        },
                        extraActions: { AnyView(EmptyView()) }
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("RECENT PROJECTS")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 4)
                    if !recentProjects.isEmpty {
                        Text("Click to resume")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if recentProjects.isEmpty {
                    Text("No projects yet. Apps you create, import or pull will appear here for one-click resume.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(recentProjects) { stored in
                        Button { openStoredProject(id: stored.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(appAccent)
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(stored.name).appFont(.callout, weight: .semibold)
                                        ProjectFrameworkBadge(frameworkPluginID: stored.frameworkPluginID, compact: true)
                                    }
                                    Text("\(stored.bundleID) · Updated \(stored.updatedLabel)")
                                        .appFont(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text("Resume")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(appAccent)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plain)
                        .disabled(busy || materializingProjectFile)
                        .help("Load \(stored.name) from settings.sqlite3 and open it in Build & Install")
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.07)))

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lightbulb")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("New here? Create an app with AI, then in Build & Install leave Destination on Simulator — no Apple Developer account or signing is needed to test on your Mac.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    func startHubSecondaryCard<Extra: View>(icon: String, title: String, detail: String, primaryTitle: String, primaryHelp: String, action: @escaping () -> Void, @ViewBuilder extraActions: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                    .frame(width: 28, height: 28)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).appFont(.headline, weight: .semibold)
            }
            Text(detail)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(primaryTitle, action: action)
                .controlSize(.regular)
                .disabled(busy || materializingProjectFile)
                .help(primaryHelp)
            extraActions()
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    var nextStepCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Your project is ready — what's next?", systemImage: "checkmark.seal.fill")
                .appFont(.headline, weight: .semibold)
                .foregroundStyle(.green)
            Text("1. Build and run it. Choose Simulator to test on this Mac without an Apple Developer account, or a real iPhone/iPad. 2. Change the app later with Edit with AI. 3. Share it on GitHub when you are happy.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if let next = wizardSteps.firstIndex(where: { $0 == wizardStep }).map({ $0 + 1 }), next < wizardSteps.count {
                            wizardStep = wizardSteps[next]
                        } else {
                            wizardStep = .review
                        }
                    }
                } label: {
                    Label("1. Build & Run on Simulator / iPhone", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.small)
                .disabled(busy)
                .help("Continue through Build & Install to build and run this new app")
                if let project {
                    Button { AppWindows.showAdaptProject(url: project) } label: {
                        Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                    }
                    .controlSize(.small)
                    .disabled(busy || materializingProjectFile)
                    .help("Refine or extend the new app with a prompt")
                    if experiencePolicy.showsBuilderVerifyWithTerminal {
                        Button { verifyProjectWithTerminal() } label: {
                            Label("Verify with Terminal", systemImage: "checkmark.shield")
                        }
                        .controlSize(.small)
                        .disabled(busy || materializingProjectFile || fixingWithAI || !AgentTerminalSettings.isEnabled)
                        .help(AgentTerminalSettings.isEnabled
                              ? "Check this new project with swiftc -parse and an iOS Simulator xcodebuild verification, with one AI correction turn for errors."
                              : "Agent Terminal is off — enable it in Settings → Terminal to verify this project.")
                    }
                    Button { openPublishSheet(for: project) } label: {
                        Label("Push to GitHub…", systemImage: "arrow.up.to.line.circle")
                    }
                    .controlSize(.small)
                    .disabled(busy || materializingProjectFile)
                    .help("Publish the new app to a new or existing GitHub repository")
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
    }

    var wizardProgress: some View {
        HStack(spacing: 6) {
            ForEach(Array(wizardSteps.enumerated()), id: \.element) { index, step in
                let done = index < wizardIndex
                let current = index == wizardIndex
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(done ? Color.accentColor : (current ? appAccent.opacity(0.22) : Color.primary.opacity(0.08)))
                            .frame(width: 22, height: 22)
                        if done {
                            Image(systemName: "checkmark").font(.system(size: 9 * appFontScale, weight: .bold)).foregroundStyle(.white)
                        } else {
                            Text("\(index + 1)")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(current ? appAccent : Color.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(wizardProgressLabel(step))
                            .appFont(.caption, weight: current ? .semibold : .regular)
                            .foregroundStyle(current ? Color.primary : Color.secondary)
                            .lineLimit(1)
                        Text(wizardProgressHint(step))
                            .font(.system(size: 9.5 * appFontScale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                if index < wizardSteps.count - 1 {
                    Rectangle()
                        .fill(done ? appAccent.opacity(0.6) : Color.primary.opacity(0.12))
                        .frame(height: 1)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(wizardIndex + 1) of \(wizardSteps.count): \(stepTitle(wizardStep))")
    }

    var wizardCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("STEP \(wizardIndex + 1) OF \(wizardSteps.count)")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                    Text(stepTitle(wizardStep))
                        .appFont(.title3, weight: .bold)
                        .foregroundStyle(appAccent)
                    Text(stepQuestion(wizardStep))
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "lightbulb")
                            .font(.system(size: 10 * appFontScale, weight: .semibold))
                            .foregroundStyle(appAccent)
                            .padding(.top, 1)
                        Text(stepHelper(wizardStep))
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: stepIcon(wizardStep))
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                    .frame(width: 42, height: 42)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            Divider().opacity(0.6)
            switch wizardStep {
            case .project:
                projectContent
            case .settings:
                buildSettingsContent
            case .signing:
                signingExportContent
            case .review:
                reviewStepContent
            }
            Divider().opacity(0.6)
            HStack(spacing: 10) {
                if wizardIndex > 0 {
                    Button("Back") { goBack() }
                        .disabled(busy)
                }
                Spacer()
                if wizardStep == .review {
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .disabled(busy || runningTests || materializingProjectFile)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    }
                    if install && allowsInstall && device.isEmpty && !loadingDevices {
                        Text("Choose a device to install on, or turn Install after build off.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                    }
                    Button { requestBuild() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "hammer.fill")
                            Text("Build")
                                .fontWeight(.heavy)
                        }
                        .font(.system(size: 15 * appFontScale, weight: .bold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(canStart ? Color.accentColor : Color.secondary)
                    .shadow(color: canStart ? appAccent.opacity(0.55) : Color.clear, radius: 10, x: 0, y: 2)
                    .disabled(!canStart)
                    .keyboardShortcut(.defaultAction)
                    .help(confirmBeforeBuild ? "Show a summary of your choices, then start the build" : "Start the build now")
                } else {
                    Button("Continue") { goNext() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canContinue)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    var reviewStepContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if canStart {
                HStack(spacing: 12) {
                    Image(systemName: "hammer.circle.fill")
                        .font(.system(size: 30 * appFontScale))
                        .foregroundStyle(appAccent)
                        .symbolEffect(.pulse, options: .repeating, isActive: canStart)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to build")
                            .appFont(.headline, weight: .bold)
                        Text("Your project and options are set — start the build whenever you are ready.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .controlSize(.large)
                        .disabled(busy || runningTests || materializingProjectFile)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    }
                    Button { requestBuild() } label: {
                        Label("Build Now", systemImage: "hammer.fill")
                            .font(.system(size: 14 * appFontScale, weight: .bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Color.accentColor)
                    .shadow(color: appAccent.opacity(0.45), radius: 8, y: 2)
                    .help(confirmBeforeBuild ? "Show a summary of your choices, then start the build" : "Start the build now")
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(appAccent.opacity(0.32), lineWidth: 1.2))
            }
            outputInstallContent
            VStack(alignment: .leading, spacing: 7) {
                Text("YOUR CHOICES")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(.tertiary)
                summaryFact("Project", projectSummary)
                if experiencePolicy.isAdvanced {
                    summaryFact("Build", buildSummary)
                    if target != .simulator {
                        summaryFact("Signing", signingSummary)
                    }
                }
                summaryFact("Output", outputSummary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    func summaryFact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Text(value)
                .appFont(.caption)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    var logView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Label("Build Log", systemImage: "terminal").appFont(.headline)
                Text(logSummary)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                simulatorQuickActionButtons
                if let project, experiencePolicy.showsBuilderHistory {
                    Button {
                        openBuildHistory(for: project)
                    } label: {
                        Label("History", systemImage: "clock.arrow.circlepath")
                    }
                    .controlSize(.small)
                    .help("Show recent builds for this project from settings.sqlite3, compare with the previous build, reuse settings or rerun.")
                    .accessibilityLabel("Build History")
                }
                if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                    Button { runTestsOnSimulator() } label: {
                        Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                    }
                    .controlSize(.small)
                    .disabled(busy || runningTests || materializingProjectFile)
                    .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator with xcodebuild test and stream the output to the Build Log.")
                    .accessibilityLabel("Run Unit Tests")
                }
                if !busy {
                    if hasFixableBuildFailure, !fixingWithAI, fixAppliedSummary == nil {
                        if !fixAgentChoices.isEmpty {
                            Picker("Model for this fix prompt", selection: fixChoiceBinding) {
                                ForEach(fixAgentChoices.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) { choice in
                                    Text(choice.displayName).tag(choice.id)
                                }
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: 300)
                            .help("Choose which saved provider/model or enabled External Agent Fix with AI uses for this prompt. No automatic routing or fallback.")
                        }
                        Button { fixWithAI() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "wrench.and.screwdriver.fill")
                                Text("Fix with AI")
                                Text(fixWithAIBadge)
                                    .font(.system(size: 10 * appFontScale, weight: .heavy, design: .rounded))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.white.opacity(0.22), in: Capsule())
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(red: 0.90, green: 0.47, blue: 0.16))
                        .controlSize(.small)
                        .keyboardShortcut("f", modifiers: [.command, .option])
                        .help(buildErrors.isEmpty ? "Send the build failure and log excerpt plus the project's Swift files to the AI agent to diagnose and repair the failure (backed up and revertible)." : "Send the exact compiler errors and the affected Swift files to the AI agent, validate the corrected files and apply them (backed up and revertible).")
                        .accessibilityLabel(buildErrors.isEmpty ? "Fix with AI, build failed — inspect the build log" : "Fix with AI, \(buildErrors.count) compiler error\(buildErrors.count == 1 ? "" : "s")")
                        Toggle("Rebuild after fix", isOn: Binding(get: { autoRebuildAfterFix }, set: { value in
                                autoRebuildAfterFix = value
                                SettingsDatabase.set(value, forKey: "build.autoRebuildAfterFix")
                            }))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .help("Automatically start a new build right after the AI fix has been applied.")
                    }
                    if experiencePolicy.showsKanban, failure {
                        Button { addBuildFailureToKanban() } label: {
                            Label("Add to Kanban", systemImage: "rectangle.3.group")
                        }
                        .controlSize(.small)
                        .disabled(fixingWithAI)
                        .help("Create a high-priority bug card in Ready for AI on this project's Kanban board, pre-filled with the parsed Swift compiler errors.")
                        .accessibilityLabel("Add build failure to Kanban board")
                    }
                    if fixingWithAI {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("Fixing with AI…")
                                .appFont(.caption, weight: .semibold)
                                .foregroundStyle(.orange)
                            if !activeFixModelLabel.isEmpty {
                                Text(activeFixModelLabel)
                                    .font(.system(size: 9.5 * appFontScale, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .help("The provider/model this fix is calling with right now\(fixModelSwitchGate != nil ? ". Pause → Choose Model… switches it for the rest of the fix" : "").")
                            }
                            if let gate = fixModelSwitchGate {
                                if gate.isPaused {
                                    Button("Choose Model…") { showingFixModelPause = true }
                                        .controlSize(.small)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .help("Open the model picker to continue the paused fix with another saved provider/model")
                                    Button("Resume Current") { resumeFixModelSwitch(with: nil) }
                                        .controlSize(.small)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .help("Continue the paused fix with the current model")
                                } else {
                                    Button("Pause") { pauseFixModelSwitch() }
                                        .controlSize(.small)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .help("Pause the fix at its next model step so you can choose another model, then continue the same fix with it. In-flight requests finish first; Stop cancels immediately.")
                                        .accessibilityLabel("Pause Fix with AI")
                                }
                            }
                            Button("Stop") { stopFixWithAI() }
                                .controlSize(.small)
                                .tint(.red)
                                .help("Cancel the running AI fix request")
                                .accessibilityLabel("Stop Fix with AI")
                        }
                        .help("The AI agent is repairing the compiler errors and streaming its progress in the console below.")
                        HStack(spacing: 6) {
                            Image(systemName: "arrowshape.turn.up.right.fill").foregroundStyle(.orange).font(.system(size: 11))
                            TextField("Steer Fix with AI while it works…", text: $fixSteeringDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12 * appFontScale))
                                .onSubmit { enqueueFixSteering() }
                            Button("Queue") { enqueueFixSteering() }
                                .controlSize(.small)
                                .disabled(fixSteeringDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            if fixSteeringQueue.pendingCount > 0 {
                                Text("\(fixSteeringQueue.pendingCount) queued").appFont(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .help("Follow-up steering is injected at the next agent tool/model step in workspace-tool runs.")
                    }
                    Button("Change setup") {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            wizardStep = .review
                            showingWizard = true
                        }
                    }
                    .controlSize(.small)
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                    .disabled(fixingWithAI)
                    .help("Go back to the last setup step to change choices and build again")
                }
                Button { saveLog() } label: { Label("Save Build Log…", systemImage: "square.and.arrow.down") }
                    .controlSize(.small)
                    .disabled(!canSaveLog)
                    .help("Save the current build log as a redacted .log file (includes project, scheme, status and failure details).")
            }
            if buildWasStopped, !busy {
                HStack(spacing: 10) {
                    Image(systemName: "stop.circle.fill").foregroundStyle(.orange)
                        .font(.system(size: 18 * appFontScale))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Build stopped")
                            .appFont(.headline, weight: .semibold)
                        Text("The build was stopped by the user and xcodebuild, cargo, npm and the other build tools were terminated. Nothing was installed.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button { returnFromStoppedBuild() } label: {
                        Label("Back to Setup", systemImage: "chevron.backward.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appAccent)
                    .controlSize(.small)
                    .keyboardShortcut("b", modifiers: [.command])
                    .help("Go back to the build setup to change choices and start a new build")
                    .accessibilityLabel("Back to Setup after stopping the build")
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.orange.opacity(0.28)))
            }
            if let outputFolder = result, !failure, !busy {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Build complete — your app is ready")
                                .appFont(.headline, weight: .semibold)
                            Text(status)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                    }
                    Text(completionNextText)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if let project {
                            if lastBuild?.appStoreIPA != nil {
                                Button { AppWindows.showAdaptProject(url: project) } label: {
                                    Label("Test Changes with Edit with AI…", systemImage: "pencil.and.sparkles")
                                }
                                .buttonStyle(.bordered)
                                .tint(appAccent)
                                .controlSize(.small)
                                .disabled(materializingProjectFile)
                                .help("Open this app in Edit with AI to change features or the icon, then build again")
                            } else {
                                Button { AppWindows.showAdaptProject(url: project) } label: {
                                    Label("Test Changes with Edit with AI…", systemImage: "pencil.and.sparkles")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.accentColor)
                                .controlSize(.small)
                                .disabled(materializingProjectFile)
                                .help("Open this app in Edit with AI to change features or the icon, then build again")
                            }
                            if lastBuild?.hasSimulatorApp == true {
                                Button { sendSimulatorScreenshotToEditWithAI() } label: {
                                    Label("Edit with AI from Screenshot…", systemImage: "pencil.and.sparkles")
                                }
                                .controlSize(.small)
                                .disabled(materializingProjectFile || simulatorActionBusy)
                                .help("Capture a fresh Simulator screenshot and open it as the Reference Image in Edit with AI, focused on the AI change request. Reuses the last captured screenshot if the simulator was just shut down.")
                            }
                            if projectHasTests {
                                Button { runTestsOnSimulator() } label: {
                                    Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                                }
                                .controlSize(.small)
                                .disabled(materializingProjectFile || runningTests || busy)
                                .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator and stream the output to the Build Log.")
                            }
                            Button { openPublishSheet(for: project) } label: {
                                pushButtonLabel(badgeFontSize: 9)
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(materializingProjectFile)
                            .help(pushButtonHelp)
                        }
                        Button { NSWorkspace.shared.open(outputFolder) } label: {
                            Label("Reveal App / IPA in Finder", systemImage: "folder")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Open the timestamped output folder containing the app, archive or IPA in Finder")
                        Button { withAnimation(.easeInOut(duration: 0.16)) { showingWizard = false } } label: {
                            Label("View Build Log", systemImage: "terminal")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Keep the build log open for this build")
                    }
                    if runDerivedDataBytes > 0 {
                        Divider().opacity(0.4)
                        HStack(spacing: 8) {
                            Image(systemName: "internaldrive")
                                .foregroundStyle(.secondary)
                            Text("Run DerivedData: \(AgentVerificationCache.format(bytes: runDerivedDataBytes))")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Button("Clear Run DerivedData") {
                                let derived = outputFolder.appendingPathComponent("DerivedData", isDirectory: true)
                                let freed = AgentVerificationCache.clearEntry(at: derived)
                                runDerivedDataBytes = AgentVerificationCache.directorySizeBytes(at: derived)
                                if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                                log += "Cleared run DerivedData (\(AgentVerificationCache.format(bytes: freed)) freed).\n"
                                status = "Cleared run DerivedData (\(AgentVerificationCache.format(bytes: freed)) freed)"
                            }
                            .controlSize(.small)
                            .help("Delete this run's DerivedData folder (the installed app and archive/IPA stay in the run folder)")
                        }
                    }
                    if let info = lastBuild, info.appStoreIPA != nil {
                        Divider().opacity(0.4)
                        HStack(spacing: 8) {
                            if uploadingToTestFlight {
                                ProgressView().controlSize(.small)
                                Text("Uploading to App Store Connect for TestFlight…")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(appAccent)
                            } else if let message = testFlightUploadMessage {
                                Label(message, systemImage: "checkmark.seal.fill")
                                    .appFont(.caption, weight: .semibold)
                                    .foregroundStyle(.green)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if let error = testFlightUploadError {
                                Label("TestFlight upload failed: \(error)", systemImage: "exclamationmark.triangle.fill")
                                    .appFont(.caption)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            if !uploadingToTestFlight, testFlightUploadMessage == nil {
                                if ascConfigured {
                                    Button { uploadLastBuildToTestFlight() } label: {
                                        Label("Upload to TestFlight…", systemImage: "arrow.up.circle.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.accentColor)
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Upload this exported IPA to App Store Connect with your saved API key, then check TestFlight after Apple processes it")
                                } else {
                                    Button { AppWindows.showSettings(tab: .publish) } label: {
                                        Label("Set Up App Store Connect Key…", systemImage: "key.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color.accentColor)
                                    .controlSize(.small)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .help("Save your App Store Connect API key once in Settings › Publish, then upload this IPA to TestFlight")
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
            }
            if projectHasTests && !runningTests,
               let summary = testSummary {
                let passed = summary.total > 0 && summary.allPassed
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                            .foregroundStyle(passed ? Color.green : Color.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.summaryText)
                                .appFont(.headline, weight: .semibold)
                                .foregroundStyle(passed ? Color.green : Color.red)
                            if summary.total == 0 {
                                Text("No Swift Testing / XCTest results were parsed from the xcodebuild transcript. Open the Build Log for compiler or destination errors.")
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if !passed, !summary.failures.isEmpty {
                                Text(summary.failures.prefix(4).map { $0.name }.joined(separator: ", "))
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 8)
                        if !passed, project != nil {
                            Button { fixFailingTestsWithAI() } label: {
                                Label("Fix Failing Tests with AI…", systemImage: "wrench.and.screwdriver.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                            .help("Open Edit with AI prefilled with the failing test diagnostics and the project's source and test files so the agent can fix the tests or app code while preserving behaviour.")
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((passed ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder((passed ? Color.green : Color.red).opacity(0.25)))
            }
            if let report = uiVerificationReport {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: report.passed ? "checkmark.seal.fill" : "xmark.octagon.fill")
                            .foregroundStyle(report.passed ? Color.green : Color.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(report.passed ? "AI Simulator UI verification passed" : "AI Simulator UI verification found issues")
                                .appFont(.headline, weight: .semibold)
                                .foregroundStyle(report.passed ? Color.green : Color.red)
                            Text(report.summary)
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 8)
                        Button("Copy Report") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(SecretRedactor.redactAppText(report.logText), forType: .string)
                        }
                        .controlSize(.small)
                        .help("Copy the UI verification summary, issues and numbered snapshot.")
                        Button("Dismiss") { uiVerificationReport = nil }
                            .controlSize(.small)
                    }
                    if !report.issues.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(report.issues.prefix(8).enumerated()), id: \.offset) { _, issue in
                                Text("• \(issue)")
                                    .appFont(.caption)
                                    .foregroundStyle(.primary.opacity(0.86))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if let comparison = uiBaselineComparison {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                "Visual comparison with baseline: \(String(format: "%.1f%%", comparison.differenceRatio * 100)) changed (threshold \(String(format: "%.0f%%", comparison.threshold * 100)))",
                                systemImage: comparison.isRegression ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                            )
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(comparison.isRegression ? Color.orange : Color.green)
                            Text("Baseline saved \(comparison.savedAt.formatted(date: .abbreviated, time: .shortened)). \(comparison.isRegression ? "Review the screenshot for an unintended visual regression." : "The rendered screen is within the expected visual change range.")")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 6) {
                                Button("Update Baseline") { saveUIBaseline() }
                                    .controlSize(.small)
                                    .disabled(currentUISnapshotSignature == nil)
                                Button("Clear Baseline") { clearUIBaseline() }
                                    .controlSize(.small)
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    } else if currentUISnapshotSignature != nil {
                        HStack(spacing: 6) {
                            Text("No UI baseline saved for this project yet.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                            Button("Save as Baseline") { saveUIBaseline() }
                                .controlSize(.small)
                                .help("Store this screenshot's 64x64 layout signature so future Verify UI runs can flag visual regressions")
                        }
                    }
                    DisclosureGroup("Compact UI snapshot sent to the AI (\(report.snapshotText.components(separatedBy: .newlines).count) lines)") {
                        Text(report.snapshotText)
                            .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .appFont(.caption)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((report.passed ? Color.green : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder((report.passed ? Color.green : Color.red).opacity(0.25)))
            }
            if let error = uiVerificationError {
                Label("AI Simulator UI verification failed: \(error)", systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let summary = fixAppliedSummary, !busy {
                HStack(spacing: 10) {
                    Label("AI fix applied — \(summary)", systemImage: "checkmark.seal.fill")
                        .appFont(.callout, weight: .semibold)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if !fixDiffs.isEmpty {
                        Button("View Diff") { showFixDiff = true }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Show the line-by-line code diff made by Fix with AI")
                    }
                    Button("Rebuild Now") { startBuild() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(!canStart)
                        .help("Build the project again with the AI-corrected files")
                    Button { verifyFixWithTerminal() } label: {
                        Label("Verify with Terminal", systemImage: "checkmark.shield")
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(busy || fixingWithAI || !AgentTerminalSettings.isEnabled || fixChangedSwiftPaths.isEmpty)
                    .help(AgentTerminalSettings.isEnabled
                          ? "Run swiftc -parse on the changed Swift files, then an approved xcodebuild iOS Simulator build check through the Agent Terminal. Syntax or compiler errors are sent back to the AI for one correction turn."
                          : "Agent Terminal is off — enable it in Settings → Terminal to verify changed Swift files with swiftc -parse.")
                    Button("Revert AI Fix") { revertAIFix() }
                        .controlSize(.small)
                        .help("Restore the Swift files from the backup taken before the AI fix and remove any files it created")
                }
                .padding(10)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            }
            if let fixError {
                Label(fixError, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.callout, weight: .medium)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            let fixConsoleProminent = fixingWithAI || verifyingUI || !fixOutput.isEmpty
            if fixConsoleProminent {
                AgentLiveConsoleView(
                    lines: fixOutput,
                    busy: fixingWithAI || verifyingUI,
                    activity: fixActivity,
                    startedAt: fixStartedAt,
                    busyTitle: "Live agent output",
                    idleTitle: "AI fix output",
                    expanded: true,
                    context: fixContext
                )
            }
            if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: fixingWithAI)
            }
            if log.isEmpty {
                ContentUnavailableView("No build output yet", systemImage: "text.alignleft", description: Text("Commands, progress and errors appear here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if fixConsoleProminent {
                    HStack(spacing: 6) {
                        Label("Build log — compact while Fix with AI is shown", systemImage: "terminal")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    LogView(text: SecretRedactor.redactAppText(log), fontScale: logFontScale, followTail: busy)
                        .frame(maxWidth: .infinity)
                        .frame(height: 66)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .opacity(0.82)
                } else {
                    LogView(text: SecretRedactor.redactAppText(log), fontScale: logFontScale, followTail: busy)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            refreshFixAgentChoices(preferProjectPrompt: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiProfilesChanged)) { _ in
            refreshFixAgentChoices()
        }
        .onReceive(NotificationCenter.default.publisher(for: ExternalAgentStore.changedNotification)) { _ in
            refreshFixAgentChoices()
        }
    }

    var projectContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let folder = result, !failure, !busy {
                VStack(alignment: .leading, spacing: 8) {
                    Label(status, systemImage: "checkmark.seal.fill")
                        .appFont(.callout, weight: .semibold)
                        .foregroundStyle(.green)
                        .help("The build finished successfully. Start another app or adapt this one, view the log, or open the output folder.")
                    HStack(spacing: 8) {
                        Button { AppWindows.showNewProject() } label: {
                            Label("New iOS App", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .help("Open New Project in Create mode to start a new iOS app")
                        if let project {
                            Button { AppWindows.showAdaptProject(url: project) } label: {
                                Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                            }
                            .controlSize(.small)
                            .help("Open this app in Edit with AI to add features or change its icon without starting over")
                            Button { openPublishSheet(for: project) } label: {
                                pushButtonLabel(badgeFontSize: 9)
                            }
                            .controlSize(.small)
                            .help(pushButtonHelp)
                        }
                        Button("Show Output") { NSWorkspace.shared.open(folder) }
                            .controlSize(.small)
                            .help("Open the timestamped build output folder in Finder")
                        Button("View Build Log") {
                            withAnimation(.easeInOut(duration: 0.16)) { showingWizard = false }
                        }
                        .controlSize(.small)
                        .help("Show the full Build Log for this build")
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            }
            HStack {
                Button("Open Project…") { openProject() }
                    .help("Open an .iosproject project file, an .xcodeproj or an .xcworkspace. A project file without an Xcode project creates one so you can continue building.")
                    .disabled(materializingProjectFile)
                Button("Import Folder…") { scanFolder() }
                    .disabled(materializingProjectFile)
            }
            if materializingProjectFile {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Opening project file…") }
            }
            if let project {
                Text(project.path)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(project.path)
                HStack(spacing: 8) {
                    Button { AppWindows.showAdaptProject(url: project) } label: {
                        Label("Edit with AI…", systemImage: "pencil.and.sparkles")
                    }
                    .controlSize(.small)
                    .disabled(materializingProjectFile || busy)
                    .help("Edit this project with AI — add features like a Leaderboard, fix or change code, or replace the app icon without recreating the app. Files are backed up first.")
                    if projectHasTests && experiencePolicy.showsBuilderRunTestsHelpers {
                        Button { runTestsOnSimulator() } label: {
                            Label(runningTests ? "Running Tests…" : "Run Tests", systemImage: "checkmark.diamond")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy || runningTests)
                        .help("Run the project's Swift Testing / XCTest unit tests on an iOS Simulator and stream the output to the Build Log.")
                    }
                    Button { openPublishSheet(for: project) } label: {
                        pushButtonLabel(badgeFontSize: 9)
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(materializingProjectFile || busy)
                    .help(pushButtonHelp)
                    if experiencePolicy.showsBuilderInitializeGit && !localGitAvailable && !initializingGit {
                        Button { initializeLocalGitRepository() } label: {
                            Label("Initialize Git Repository", systemImage: "arrow.triangle.branch")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .disabled(materializingProjectFile || busy)
                        .help("This project is not a local Git repository yet. Create one (git init -b main), add the standard .gitignore entries and commit the current project files locally — no remote or credentials are added.")
                    }
                    if initializingGit {
                        HStack(spacing: 5) { ProgressView().controlSize(.small); Text("Initializing Git…").appFont(.caption2).foregroundStyle(.secondary) }
                    }
                    if revertibleBackup != nil {
                        Button { revertLastAIEdit() } label: {
                            Label("Revert Last AI Edit", systemImage: "arrow.uturn.backward.circle")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy)
                        .help("Restore the files changed by the last Edit with AI from its backup and remove files created by that edit, then refresh the Xcode project.")
                    }
                    if experiencePolicy.showsBuilderTimeline {
                        Button {
                            timelinePresentation = AgentTimelinePresentation(folder: projectFolderURL(project))
                        } label: {
                            Label("Timeline…", systemImage: "clock.arrow.circlepath")
                        }
                        .controlSize(.small)
                        .disabled(materializingProjectFile || busy)
                        .help("Open the checkpoint timeline: preview diffs, restore to an earlier checkpoint (code, .iosproject and transcript) or fork a prompt")
                    }
                }
                if loadingSchemes {
                    HStack { ProgressView().controlSize(.small); Text("Reading schemes…") }
                } else if experiencePolicy.showsSchemePicker {
                    HStack {
                        Picker("Scheme", selection: $scheme) {
                            if schemes.isEmpty { Text("No schemes").tag("") }
                            ForEach(schemes, id: \.self) { Text($0).tag($0) }
                        }
                        Button { loadSchemes(project) } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Reload schemes").help("Reload schemes")
                    }
                } else {
                    Text("Using the app scheme automatically: \(scheme.isEmpty ? "detecting…" : scheme)")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Open an .xcodeproj, .xcworkspace or .iosproject file.")
                    .appFont(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var buildSettingsContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            if experiencePolicy.showsBuilderConfigurationField {
                row("Configuration") {
                    HStack {
                        TextField("Release", text: $configuration).accessibilityLabel("Configuration")
                        Menu { Button("Release") { configuration = "Release" }; Button("Debug") { configuration = "Debug" } } label: { Image(systemName: "chevron.down") }
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Common configurations")
                    }
                }
                Text("Use Release for a finished app; Debug only when you need extra compiler diagnostics.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Easy setup chooses the right configuration automatically: Debug for Simulator and Release for iPhone/iPad.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderFastDebugToggle && target == .simulator && configuration.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "debug" {
                Toggle("Fast Simulator Debug build (skip archive)", isOn: Binding(
                    get: { fastSimulatorDebugBuild },
                    set: { value in
                        fastSimulatorDebugBuild = value
                        SettingsDatabase.set(value, forKey: "build.fastSimulatorDebug")
                    }
                ))
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .help("Run xcodebuild build directly into a per-run DerivedData folder and install the .app with simctl, skipping .xcarchive/export packaging. Faster for Simulator Debug iteration; turn off to produce a normal .xcarchive.")
                Text("Fast Debug runs xcodebuild build directly into this run's DerivedData folder and installs the .app with simctl — no archive/export packaging. Turn it off when you need an .xcarchive for inspection.")
                    .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderVersionControls {
            Divider().opacity(0.4)
            Text("VERSION & BUILD NUMBER — FOR TESTFLIGHT / APP STORE")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            row("Version") {
                HStack(spacing: 8) {
                    if let projectVersion {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(projectVersion.marketingVersion) (build \(projectVersion.buildNumber))")
                                .fontWeight(.semibold)
                                .accessibilityLabel("App version \(projectVersion.marketingVersion), build \(projectVersion.buildNumber)")
                            Text("MARKETING_VERSION · CURRENT_PROJECT_VERSION")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    } else if loadingSchemes {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Reading version…").appFont(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text("Version not detected").appFont(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button { bumpBuildNumber() } label: {
                        Label("Bump Build (+1)", systemImage: "plus")
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(project == nil || projectVersion == nil || bumpingVersion || busy)
                    .help("Increment CURRENT_PROJECT_VERSION (for example 1 → 2), update project.yml and regenerate the Xcode project before archiving or uploading to TestFlight.")
                    .accessibilityLabel("Bump Build (+1)")
                    Menu {
                        Button("Bump Patch Version (+0.0.1)") { bumpProjectVersion(.patch) }
                        Button("Bump Minor Version (+0.1.0)") { bumpProjectVersion(.minor) }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(project == nil || projectVersion == nil || bumpingVersion || busy)
                    .help("More version bumps: patch (0.1.0 → 0.1.1) or minor (0.1.0 → 0.2.0).")
                    .accessibilityLabel("More version options")
                }
            }
            if bumpingVersion {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Updating version and Xcode project…").appFont(.caption).foregroundStyle(.secondary) }
            } else if let versionError {
                Text(versionError)
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let versionMessage {
                Text(versionMessage)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Increment the build number before each TestFlight or App Store upload, or bump the patch/minor version for a release. The change is written to project.yml and the Xcode project is regenerated before archiving.")
                .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider().opacity(0.4)
            Text("DESTINATION — WHERE WILL THE APP RUN?")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            Picker("Destination", selection: $target) {
                Text("iPhone & iPhone Duo").tag(Destination.phone)
                Text("iPad").tag(Destination.pad)
                Text("iPhone & iPad").tag(Destination.universal)
                Text("Simulator").tag(Destination.simulator)
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            .help("iPhone & iPhone Duo builds for all iPhones including iPhone Duo; iPhone & iPad uses the generic iOS destination and lists paired iPhones and iPads for installation; Simulator builds for the Simulator SDK and skips signing.")
            if experiencePolicy.showsBuilderDestinationDetails {
                destinationExplanation
            } else {
                Text("Simulator runs on this Mac without signing. iPhone/iPad installs on a connected device.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if experiencePolicy.showsBuilderMinimumField {
                Divider().opacity(0.4)
                row("Minimum iOS") { TextField("18.0", text: $minimum).accessibilityLabel("Minimum iOS version") }
                Text("The oldest iOS version the app runs on. Keep 18.0 unless you need to support older iPhones or iPads.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder var destinationExplanation: some View {
        if target == .simulator {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).appFont(.caption)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Simulator — no signing or Apple Developer account needed")
                        .appFont(.caption, weight: .semibold)
                    Text("Runs on this Mac so you can test the app right away. The Signing step is skipped automatically.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.green.opacity(0.24)))
            .help("Simulator builds for the Simulator SDK, skip code signing entirely and need no Apple Developer account.")
        } else {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "info.circle").foregroundStyle(appAccent).appFont(.caption)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(target.rawValue) — installs on a real device")
                        .appFont(.caption, weight: .semibold)
                    Text("You will pick your Apple team or profiles in the next step. Choose Simulator instead to test immediately on this Mac without an Apple Developer account.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Switch to Simulator") { target = .simulator }
                        .controlSize(.small)
                        .help("Build for the Simulator SDK — no signing or Apple Developer account needed")
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
        }
    }

    var signingExportContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Signing", selection: $signing) {
                Text("Automatic").tag(Signing.automatic)
                Text("Manual").tag(Signing.manual)
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            if team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).appFont(.caption)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Choose an Apple team to sign on a real device")
                            .appFont(.caption, weight: .semibold)
                        Text(xcodeTeams.isEmpty ? "No Xcode team was found yet. Open Xcode › Settings › Accounts and sign in, then reload. You can also type a Team ID below." : "Pick the team that owns this app's bundle ID. Simulator builds do not need a team.")
                            .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button("Choose Xcode Team…") {
                        if let chosen = xcodeTeams.first(where: { $0.isLastSelected }) ?? xcodeTeams.first {
                            team = chosen.id
                        } else {
                            loadXcodeSigning()
                        }
                    }
                    .controlSize(.small)
                    .fixedSize(horizontal: true, vertical: false)
                    .disabled(loadingXcodeSigning)
                    .help(xcodeTeams.isEmpty ? "Reload teams from Xcode settings. If none appear, sign in under Xcode › Settings › Accounts." : "Use the Xcode default or last-selected team for signing")
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
            }
            row("Team ID") {
                HStack(spacing: 6) {
                    TextField("Use project team if blank", text: $team).accessibilityLabel("Team ID")
                    if !xcodeTeams.isEmpty { teamMenu }
                }
            }
            xcodeSigningNote
            if target != .simulator {
                Divider().opacity(0.5)
                Toggle("Extra signing — keep iCloud & other entitlements", isOn: $extraSigning)
                Text(extraSigning
                     ? "Extra signing is on: entitlement-backed capabilities (iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains) stay in the entitlements. If the provisioning profile lacks one (for example an iCloud container), the build stops with guidance instead of silently removing it. Enable the capability for the App ID in Xcode › Signing & Capabilities or the Apple Developer portal once, then rebuild."
                     : "Extra signing is off: if the provisioning profile lacks an entitlement such as an iCloud container, the builder removes the conflicting key (with a backup under SigningBackups/), retries the archive and the app builds without that capability.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if extraSigning, let project {
                    Button("Open in Xcode to set up capabilities…") { NSWorkspace.shared.open(project) }
                        .controlSize(.small)
                        .help("Opens this Xcode project so iCloud container / App ID capabilities can be enabled with Xcode’s Signing & Capabilities UI.")
                }
            }
            if signing == .manual {
                profileRow("Archive", url: $profile)
                profileRow("Export", url: $exportProfile)
                Text("Choose an installed or external .mobileprovision file; expired profiles are marked.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker("Export method", selection: $export) { ForEach(Export.allCases) { Text($0.rawValue).tag($0) } }
            Text(exportSummary)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .help(exportExplanation)
        }
    }

    var outputInstallContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(output?.path ?? defaultOutput?.path ?? "build/ next to your project")
                    .appFont(.caption).lineLimit(1).truncationMode(.middle).help(output?.path ?? defaultOutput?.path ?? "Default output folder")
                Spacer(minLength: 4)
                if experiencePolicy.showsBuilderOutputCustomization {
                    Button("Change…") { output = folderPanel(message: "Choose where to save build runs") ?? output }
                        .controlSize(.small)
                    if output != nil { Button("Reset") { output = nil }.controlSize(.small) }
                }
            }
            if target == .simulator && projectHasTests && experiencePolicy.showsBuilderRunTestsAfterBuild {
                Toggle("Run unit tests after building", isOn: Binding(get: { runTestsAfterBuild }, set: { value in
                    runTestsAfterBuild = value
                    SettingsDatabase.set(value, forKey: "build.runTestsAfterBuild")
                }))
                .toggleStyle(.checkbox)
                .disabled(busy || runningTests)
                .help("After a successful Simulator build, run the project's Swift Testing / XCTest unit tests with xcodebuild test on a Simulator and stream the output into the Build Log.")
            }
            if allowsInstall {
                Toggle("Install after build", isOn: $install)
                if install {
                    HStack {
                        Picker("Device", selection: $device) {
                            Text(loadingDevices ? "Looking for devices…" : devices.isEmpty ? "No available devices" : "Choose a device").tag("")
                            ForEach(devices) { Text($0.label).tag($0.id) }
                        }
                        Button { loadDevices() } label: { Image(systemName: "arrow.clockwise") }
                            .disabled(loadingDevices).accessibilityLabel("Refresh devices")
                    }
                }
            } else if target != .simulator && export == .appStore {
                VStack(alignment: .leading, spacing: 7) {
                    Text("App Store Connect exports produce an .ipa for TestFlight / the App Store and cannot be installed directly.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if ascConfigured {
                        Toggle("Upload to TestFlight after export", isOn: $uploadAfterExport)
                            .disabled(busy)
                            .help("After the App Store Connect IPA is exported, upload it to App Store Connect with your saved API key. The Build Log shows live altool progress.")
                        if uploadAfterExport {
                            Text("After the IPA is exported it is uploaded straight to App Store Connect. Processing usually takes a few minutes before the build appears in TestFlight.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "paperplane.circle.fill").foregroundStyle(appAccent).appFont(.callout)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Publish to TestFlight without leaving the app")
                                    .appFont(.caption, weight: .semibold)
                                Text("Add your App Store Connect API key once, then come back here to turn on Upload to TestFlight after export or upload a finished IPA from the Build Log.")
                                    .appFont(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 4)
                            Button("Set Up App Store Connect Key…") { AppWindows.showSettings(tab: .publish) }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("Open Settings › Publish to save your App Store Connect API key in the protected SQLite tokens table")
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
                    }
                }
            }
        }
    }
}

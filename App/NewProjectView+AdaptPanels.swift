import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Moved from NewProjectView+Panels.swift — same type, split for maintainability.
extension NewProjectView {
    var adaptReviewPanel: some View {
        panel("Review & apply", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                if let adapted = adaptedProject {
                    reviewRow("Project", "\(adapted.name) · \(adapted.folder.path)", help: adapted.folder.path)
                    let settingsSummary: String = {
                        var parts: [String] = []
                        if hasPendingPermissionChanges { parts.append("permissions: \(pendingPermissionKeys.map(\.displayName).joined(separator: ", "))") }
                        if hasPendingCapabilityChanges { parts.append("capabilities: \(pendingCapabilities.map(\.displayName).joined(separator: ", "))") }
                        return parts.joined(separator: "; ")
                    }()
                    reviewRow("Change",
                              trimmedPrompt.isEmpty
                                ? (referenceImage != nil
                                    ? ReferenceImageAttachment.adaptFallbackPrompt
                                    : (includeTests
                                        ? adaptUnitTestDefaultPrompt
                                        : (approvedIconPNG != nil ? "Icon-only update (no source changes)" : (hasPendingPermissionChanges || hasPendingCapabilityChanges ? "Settings update: \(settingsSummary)" : "No change selected"))))
                                : trimmedPrompt,
                              help: trimmedPrompt.isEmpty && referenceImage == nil && !includeTests ? "Only the app icon, capabilities and/or missing Info.plist permissions will be updated." : trimmedPrompt)
                    if referenceImage != nil {
                        reviewRow("Reference", referenceImageSummaryText, help: "The attached screenshot is sent to the AI as multimodal image input together with the change request so it can inspect the current app and apply visual or layout changes while preserving existing features.")
                    }
                    if includeTests {
                        reviewRow("Unit tests", "Swift Testing — 1–3 focused files in \(UnitTestSupport.testTargetName(for: adapted.name))/; bundle.unit-test target + scheme Test action ensured", help: "The agent writes @Suite/@Test/#expect tests for models and @Observable stores. project.yml gets a <AppName>Tests unit-test target so xcodebuild test (Run Tests in Build & Install) works without opening Xcode.")
                    }
                    reviewRow("AI", trimmedPrompt.isEmpty && referenceImage == nil && !includeTests ? (approvedIconPNG != nil ? "Not needed for an icon-only update" : (hasPendingPermissionChanges || hasPendingCapabilityChanges ? "Not needed for a settings update" : "Not needed")) : "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)", help: "The provider and model that will apply the change")
                    reviewRow("New icon", approvedIconPNG != nil ? "Replace the app icon with iOS 26 Light, Dark and Tinted variants (AppIcon-1024*.png + Contents.json)" : "Keep the current app icon", help: "The icon that will be used after applying")
                    reviewRow("Project file", "Overwritten automatically: \(displayPath(adapted.projectFileURL))", help: "After Apply Changes this .iosproject file is overwritten automatically. The original prompt, all earlier adaptation prompts and the new settings are kept.")
                    reviewRow("Safety", previewSummary.adaptSafetyNote, help: "Backup and rollback behaviour")
                    if let adaptSuccess {
                        Label(adaptSuccess, systemImage: "checkmark.seal.fill")
                            .appFont(.callout, weight: .semibold)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Press Apply Changes to update the app and overwrite its project file. Use Back to edit the change or the icon first.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Load a project first on the Project step.")
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    var adaptProjectPanel: some View {
        panel("Existing project", icon: "folder.badge.gearshape") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if !adaptHasGit && !initializingAdaptGit, let adapted = adaptedProject {
                        Button { initializeAdaptGit(adapted) } label: {
                            Label("Initialize Git Repository", systemImage: "arrow.triangle.branch")
                        }
                        .controlSize(.small)
                        .fixedSize(horizontal: true, vertical: false)
                        .help("This project is not a local Git repository yet. Initialize one locally (no remote or credentials) and commit the current files.")
                    }
                    Button("Open Project…") { chooseAdaptProject() }
                        .controlSize(.small)
                        .disabled(busy || adaptLoading)
                        .help("Open a project from the SQLite database (or import an existing project from disk once)")
                    if adaptedProject != nil {
                        Button {
                            adaptStep = .icon
                            focusedField = nil
                            errorMessage = nil
                            adaptError = nil
                        } label: {
                            Label("Change App Icon…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || adaptLoading)
                        .help("Open the App icon step directly to upload an image, generate a replacement icon or reuse a saved icon — no change prompt needed. Press Apply Changes on the icon step to write iOS 26 Light, Dark and Tinted variants.")
                    }
                    if adaptLoading {
                        ProgressView().controlSize(.small)
                        Text("Reading project…").appFont(.caption).foregroundStyle(.secondary)
                    }
                }
                if let adaptError {
                    Label(adaptError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let adapted = adaptedProject {
                    HStack(alignment: .center, spacing: 10) {
                        adaptCurrentIconView(size: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(adapted.name).appFont(.callout, weight: .semibold)
                            Text(adapted.bundleID)
                                .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text("\(adapted.swiftFiles.count) Swift files · iOS \(adapted.minimum)+ · \(adapted.devices.rawValue)")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Loaded project: \(adapted.folder.path). Existing Swift files are sent to the agent so it can adapt them in place.")
                    Text(adapted.folder.path)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .help(adapted.folder.path)
                    HStack(spacing: 5) {
                        Image(systemName: "doc.text.fill").appFont(.caption2).foregroundStyle(.secondary)
                        Text("Project file: \(displayPath(adapted.projectFileURL))")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help("After Apply Changes this .iosproject file is overwritten automatically and the project files are updated in settings.sqlite3 — the original prompt, all earlier adaptation prompts and the new settings are kept.")
                    Text("The existing app concept, screens and features are kept. The agent returns only new or changed complete files; repeat edits reuse a compact .iosbuildassistant/project-context.md digest; overwritten files are backed up in Application Support/iOS Build Assistant/Backups first. The project file is updated automatically with the new prompts and settings.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        if revertibleBackup != nil {
                            Button { revertAdaptLastEdit() } label: {
                                Label("Revert Last AI Edit", systemImage: "arrow.uturn.backward.circle")
                            }
                            .controlSize(.small)
                            .disabled(busy)
                            .help("Restore the files changed by the last Edit with AI from its backup, remove files created by that edit and refresh the Xcode project.")
                            if let backup = revertibleBackup {
                                Text("Last backup: \(backup.id)")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button { timelinePresentation = AgentTimelinePresentation(folder: adapted.folder) } label: {
                            Label("Timeline…", systemImage: "clock.arrow.circlepath")
                        }
                        .controlSize(.small)
                        .disabled(busy)
                        .help("Open the checkpoint timeline: preview diffs, restore to an earlier checkpoint (code, .iosproject and transcript) or fork a prompt")
                    }
                } else if !adaptLoading && adaptError == nil {
                    Text("Load an existing project, then describe what to add or change — for example “Add a Leaderboard screen” — or use Change App Icon… to generate or upload a replacement icon. Apps created here and Xcode projects with App/ContentView.swift are supported.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    
        .sheet(isPresented: $showingAdaptPicker) {
            ProjectPickerSheet(
                title: "Open Project from Database",
                subtitle: "Existing projects are loaded from settings.sqlite3, not from project files on disk",
                onOpen: { stored in
                    showingAdaptPicker = false
                    loadAdaptProjectFromDatabase(id: stored.id)
                },
                onImport: {
                    showingAdaptPicker = false
                    importAdaptProjectFromDisk()
                },
                onClose: { showingAdaptPicker = false }
            )
        }
}

    @ViewBuilder func adaptCurrentIconView(size: CGFloat) -> some View {
        if let data = adaptedProject?.currentIconData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                .help("Current app icon of the loaded project — generate and accept a replacement below to change it")
        } else {
            RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                .fill(.primary.opacity(0.08))
                .frame(width: size, height: size)
                .overlay(Image(systemName: "app.dashed").foregroundStyle(.secondary))
                .help("No AppIcon-1024.png found yet — you can generate a replacement icon below")
        }
    }

    var adaptIconPanel: some View {
        panel("App icon", icon: "photo.on.rectangle.angled") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    adaptCurrentIconView(size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Current icon").appFont(.callout, weight: .semibold)
                        Text("Stays unchanged unless you generate or upload and accept a replacement. You can also change only the icon without a change prompt: open this Icon step directly with Change App Icon… on the Project step or by clicking Icon in the step bar.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider().opacity(0.6)
                Toggle("Generate a replacement icon with the free image generator", isOn: $generateIcon)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Use a free image generator to create a new 1024×1024 app icon for this existing project. Auto uses Nano Banana (Google's Gemini image model) when a free Google AI Studio key is saved in Settings → AI, otherwise keyless Pollinations. Nothing changes until you accept the preview and press Apply Changes.")
                if generateIcon && iconSource == .upload {
                    Label("Using an uploaded replacement icon", systemImage: "photo.badge.plus")
                        .appFont(.callout, weight: .semibold)
                    Text("\(iconPreviewDescription.isEmpty ? "Uploaded image" : iconPreviewDescription) — converted to a 1024×1024 opaque sRGB PNG (center-cropped, transparent pixels flattened to white) and accepted. Preview it on the right, then press Apply Changes to replace the project's icon with iOS 26 Light, Dark and Tinted appearance variants (AppIcon-1024*.png) and an updated Contents.json.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload another image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading)
                        .help("Replace the uploaded icon with another PNG, JPEG, HEIC, WebP or TIFF image — it is converted to the iOS 26+ icon specification automatically")
                        if iconUploading { ProgressView().controlSize(.mini) }
                        Button("Keep current icon") { generateIcon = false }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading)
                    }
                } else {
                    if generateIcon {
                        fieldLabel("New app icon description")
                        TextField("e.g. a bold golden trophy on a deep purple background, minimal, no text", text: $iconDescription, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(3...5)
                            .frame(minHeight: 60)
                            .accessibilityLabel("New app icon description")
                            .focused($focusedField, equals: .iconDescription)
                            .help("Describe the replacement icon — symbol, colours and mood, without text. The free generator produces a 1024×1024 opaque PNG.")
                        Text("Free image generators. Nano Banana (Google's Gemini image model) follows icon descriptions much more closely and uses your free Google AI Studio key saved in Settings → AI (provider Google Gemini). Pollinations works without any key (free Sana model; a saved Pollinations API key uses Flux). Preview it on the right, choose Use icon, then press Apply Changes to replace the project's AppIcon-1024.png.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Picker("Icon generator", selection: $iconGeneratorChoice) {
                                ForEach(IconGeneratorChoice.allCases) { choice in
                                    Text(choice.displayName).tag(choice)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                            .frame(maxWidth: 190)
                            .help("Auto uses Nano Banana when a free Google AI Studio key is saved, else keyless Pollinations. Nano Banana requires the Google Gemini key from Settings → AI. Pollinations needs no key. If Nano Banana fails or its free quota is exhausted, the app automatically falls back to Pollinations.")
                            Button { generateIconPreview() } label: {
                                Label(iconGenerating ? "Generating preview…" : (iconPreviewImage == nil ? "Preview icon" : "Generate another preview"), systemImage: iconPreviewImage == nil ? "eye" : "arrow.triangle.2.circlepath")
                            }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading || trimmedIconDescription.count < 3)
                            .help("Generate a replacement icon preview without changing the project; accept it with Use icon on the right.")
                            if iconGenerating { ProgressView().controlSize(.small) }
                        }
                        Divider().opacity(0.6).padding(.vertical, 2)
                    }
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload Icon Image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading)
                        .help("Choose a PNG, JPEG, HEIC, WebP or TIFF image as a replacement icon. It is center-cropped to 1024×1024, converted to an opaque sRGB iOS 26+ PNG, previewed on the right and accepted automatically; press Apply Changes to write Light, Dark and Tinted appearance variants.")
                    }
                    Text("Or upload your own replacement image (PNG, JPEG, HEIC, WebP, TIFF). It is converted to the iOS 26+ 1024×1024 opaque icon spec and Dark and Tinted variants are derived when applied. Nothing changes until you press Apply Changes.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    var adaptPreviewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Project preview", systemImage: "doc.text")
                .appFont(.headline)
            if let adapted = adaptedProject {
                if let adaptSuccess {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(adaptSuccess, systemImage: "checkmark.seal.fill")
                            .appFont(.callout, weight: .semibold)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                        if !adaptResultChanged.isEmpty {
                            Text("Changed: " + adaptResultChanged.joined(separator: ", "))
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Next: open the app in Build & Install and run it on Simulator (no Apple account needed) or a real device.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button { openAdaptedInBuilder(adapted) } label: {
                                Label("1. Build & Test in Build & Install", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(adapted.xcodeProject == nil)
                            .help("Close this page and load the adapted project in Build & Install so you can build it")
                            Button { verifyAdaptWithTerminal() } label: {
                                Label("Verify with Terminal", systemImage: "checkmark.shield")
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .disabled(busy || !AgentTerminalSettings.isEnabled || adaptChangedSwiftPaths.isEmpty)
                            .help(AgentTerminalSettings.isEnabled
                                  ? "Run swiftc -parse on the changed Swift files, then an approved xcodebuild iOS Simulator build check through the Agent Terminal. Syntax or compiler errors are sent back to the AI for one correction turn."
                                  : "Agent Terminal is off — enable it in Settings → Terminal to verify changed Swift files with swiftc -parse.")
                            if !lastDiffs.isEmpty {
                                Button { showDiffSheet = true } label: {
                                    Label("View Diff", systemImage: "plus.forwardslash.minus")
                                }
                                .controlSize(.small)
                                .fixedSize(horizontal: true, vertical: false)
                                .help("Show the line-by-line code diff for this AI edit")
                            }
                            Button { openPublishSheet(for: adapted) } label: {
                                Label("Push to GitHub…", systemImage: "arrow.up.to.line.circle")
                            }
                            .controlSize(.small)
                            .fixedSize(horizontal: true, vertical: false)
                            .help("Publish this adapted project folder to a new or existing GitHub repository")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
                }
                if generateIcon && iconPreviewImage != nil {
                    iconPreviewPanel
                }
                HStack(alignment: .top, spacing: 16) {
                    adaptCurrentIconView(size: 88)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(adapted.name).appFont(.title3, weight: .bold).lineLimit(1).minimumScaleFactor(0.7)
                        Text(adapted.bundleID)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Divider().padding(.vertical, 2)
                        previewFact(icon: "iphone", text: "iOS \(adapted.minimum)+")
                        previewFact(icon: "square.grid.2x2", text: adapted.devices.rawValue)
                        previewFact(icon: "shippingbox", text: "Version \(adapted.version)")
                        previewFact(icon: previewSummary.iconName, text: previewSummary.adaptedFileCountLabel(adapted.swiftFiles.count))
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                if !agentOutput.isEmpty { agentOutputPanel }
                if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                    AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: busy)
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("Source files in this project").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(adapted.swiftFiles.prefix(22), id: \.path) { file in
                            HStack(spacing: 6) {
                                Image(systemName: FrameworkPreviewSummary.fileIconName(forPath: file.path))
                                    .appFont(.caption2)
                                    .foregroundStyle((file.path as NSString).pathExtension.lowercased() == "swift" ? Color.orange : appAccent)
                                Text(file.path)
                                    .font(.system(size: 11 * logFontScale, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.82))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        if adapted.swiftFiles.count > 22 {
                            Text("+ \(adapted.swiftFiles.count - 22) more files")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("These files are sent as context to the AI agent. It returns only new or changed files; every overwritten file is backed up first and XcodeGen refreshes the project.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nothing loaded yet").appFont(.title3, weight: .semibold)
                    Text("Open an existing project on the left to see its icon, settings and source files here. Then ask the agent for a change — for example “Add a Leaderboard screen with local high scores” — or generate a replacement icon.")
                        .appFont(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }
}

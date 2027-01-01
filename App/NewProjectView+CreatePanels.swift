import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Moved from NewProjectView+Panels.swift — same type, split for maintainability.
extension NewProjectView {
    var easyAdvancedNotice: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle.fill").foregroundStyle(appAccent).appFont(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text("Easy setup uses smart defaults")
                    .appFont(.caption, weight: .semibold)
                Text("Skills, MCP servers, capabilities, Swift Packages and unit-test generation are hidden. Your app still gets the standard icon, permissions based on your prompt and a working Xcode project. Switch to Advanced to customize everything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Switch to Advanced") {
                AppExperienceModel.shared.setMode(.advanced)
            }
            .controlSize(.small)
            .help("Show advanced New Project options: Skills, MCP, capabilities, Swift Packages, plan controls and unit tests")
        }
        .padding(10)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
    }

    var advancedOptionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ADVANCED OPTIONS — OPTIONAL")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.tertiary)
            Text("Everything works with the defaults. Open a drawer only when you need it.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], alignment: .leading, spacing: 6) {
                advancedSummaryPill(icon: "book.closed", title: "Skills", value: "\(activeSkillCount) active")
                advancedSummaryPill(icon: "network", title: "MCP Servers", value: "\(enabledMCPServerCount) enabled")
                if !selectedFrameworkIsWeb {
                    advancedSummaryPill(icon: "square.stack.3d.up", title: "Capabilities", value: "\(effectiveCapabilities.count) selected")
                    advancedSummaryPill(icon: "shippingbox", title: "Swift Packages", value: "\(selectedPackages.count) selected")
                }
                if !enabledFrameworkPlugins.isEmpty || effectiveFrameworkID != nil {
                    advancedSummaryPill(icon: "square.stack.3d.up.fill", title: "Framework", value: currentFramework?.tagline ?? "SwiftUI native")
                }
            }
            if !selectedFrameworkIsWeb { capabilitiesPanel }
            if !selectedFrameworkIsWeb { spmPackagesPanel }
            frameworksPanel
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.07)))
    }

    func advancedSummaryPill(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10 * appFontScale, weight: .semibold))
                .foregroundStyle(appAccent)
            Text(title)
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Text(value)
                .appFont(.caption2)
                .foregroundStyle(.primary.opacity(0.75))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help("\(title): \(value). Open the matching drawer below to change it.")
    }

    var projectPanel: some View {
        panel("App", icon: "app.dashed") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("App name")
                TextField("MyApp", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("App name")
                    .focused($focusedField, equals: .name)
                    .help("The app name — also the folder name and Xcode project name. Letters and numbers only, starting with a letter (e.g. HelloWorld).")
                Text("Letters and numbers, starting with a letter.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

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
                .help("Bundle ID used by Xcode and Signing: organization identifier + app name. It is generated automatically from the organization identifier.")

                if experiencePolicy.showsOrganizationIdentifier {
                    DisclosureGroup(isExpanded: $identityDetailsExpanded) {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("Organization identifier")
                            TextField("com.example", text: $organization)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Organization identifier")
                                .focused($focusedField, equals: .organization)
                                .help("Reverse-DNS organization identifier (e.g. com.example). Combined with the app name it becomes the bundle ID.")
                            Text("Use your own reverse-DNS prefix, for example com.yourname. The Bundle ID above updates as you type.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 6)
                    } label: {
                        Label("Bundle ID & Identifier details", systemImage: "number.circle")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .help("Change the organization identifier used to build the Bundle ID. The default com.example works for Simulator testing.")
                    .onAppear { if !organizationLooksValid || experiencePolicy.isAdvanced { identityDetailsExpanded = true } }
                }

                if developerIdentityAvailable && !adaptMode {
                    developerIdentityCallout
                }

                Divider().opacity(0.6).padding(.vertical, 1)
                Toggle("Generate app icon with the image generator", isOn: $generateIcon)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Use a free image generator to create an iOS 26+ app icon from your description. Auto uses Nano Banana (Google's Gemini image model) when a free Google AI Studio key is saved in Settings → AI, otherwise keyless Pollinations; you can also pick the generator explicitly.")
                if generateIcon && iconSource == .upload {
                    Label("Using an uploaded app icon", systemImage: "photo.badge.plus")
                        .appFont(.callout, weight: .semibold)
                    Text("\(iconPreviewDescription.isEmpty ? "Uploaded image" : iconPreviewDescription) — automatically converted to a 1024×1024 opaque sRGB PNG (center-cropped, alpha removed with transparent pixels flattened to white) and accepted. iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png, derived) and Tinted (AppIcon-1024-tinted.png, grayscale mask) appearance variants plus Contents.json are written when the project is created.")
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
                        Button("Use standard icon") { generateIcon = false }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading)
                            .help("Remove the uploaded icon and use the bundled standard app icon instead")
                    }
                } else {
                    if generateIcon {
                        fieldLabel("App icon description")
                        TextField("e.g. a warm orange calculator with a white percent sign, minimal, no text", text: $iconDescription, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                            .lineLimit(3...5)
                            .frame(minHeight: 60)
                            .accessibilityLabel("App icon description")
                            .focused($focusedField, equals: .iconDescription)
                            .help("Describe the app icon — a bold centered symbol, colours and mood, no text. The free generator turns this into a 1024×1024 icon; you can preview and approve it before anything is saved.")
                        Text("Free image generators. Nano Banana (Google's Gemini image model) follows icon descriptions much more closely and can use your free Google AI Studio key saved in Settings → AI (provider Google Gemini, no credit card). Pollinations works without any key (free Sana model, 1 image per 45 s; a saved Pollinations API key uses Flux). Both produce a 1024×1024 opaque PNG. Preview first; nothing is saved until you choose Use icon. Without a custom icon the bundled default app icon is used.")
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
                            .help("Generate an icon preview without saving it. Review it on light and dark backgrounds, then choose Use icon, Regenerate or Keep current.")
                            if iconGenerating { ProgressView().controlSize(.small) }
                        }
                        Divider().opacity(0.6).padding(.vertical, 2)
                    }
                    HStack(spacing: 8) {
                        Button { uploadIconImage() } label: {
                            Label(iconUploading ? "Converting image…" : "Upload Icon Image…", systemImage: "photo.badge.plus")
                        }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating)
                        .help("Choose a PNG, JPEG, HEIC, WebP or TIFF image for the app icon. It is center-cropped to 1024×1024, converted to an opaque sRGB PNG for iOS 26+ (transparent pixels become white), previewed on the right and accepted automatically; Dark and Tinted appearance variants are derived when the icon is written.")
                    }
                    Text("Or upload your own icon image (PNG, JPEG, HEIC, WebP, TIFF). It is resized and center-cropped to 1024×1024, converted to the iOS 26+ opaque sRGB spec and previewed on the right. The standard icon is used only when no custom AI or uploaded icon is selected.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    func reviewRow(_ label: String, _ value: String, help: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 118, alignment: .leading)
            Text(value)
                .appFont(.callout)
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .help(help ?? value)
    }

    func reviewNextStep(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.system(size: 10 * appFontScale, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).appFont(.caption, weight: .semibold)
                Text(detail)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var createReviewPanel: some View {
        panel("Review & create", icon: "checkmark.seal") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHAT WILL HAPPEN NEXT")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(appAccent)
                    reviewNextStep("1", usingAI ? "AI writes your app" : "Your starter app is written", previewSummary.reviewNextStepDetail(providerName: aiSettings.provider.rawValue, modelName: aiSettings.trimmedModel))
                    reviewNextStep("2", "Xcode project is generated", "XcodeGen creates \(previewName).xcodeproj with a shared scheme in \(displayPath(previewFolder)).")
                    reviewNextStep("3", "Build & Install opens", "Choose Simulator to test on this Mac with no Apple account or signing, or a real iPhone/iPad to install on your device.")
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.20)))
                Divider().opacity(0.5)
                reviewRow("App", "\(previewName) · \(previewBundleID)", help: "App name and bundle ID that will be written into project.yml")
                reviewRow("Framework", currentFramework.map { "\($0.name) (\($0.badgeTitle))" } ?? "SwiftUI (Native)", help: currentFramework?.summary ?? "Native SwiftUI iOS app")
                reviewRow("Version", "Version \(previewVersion) (build 1) · iOS \(previewMinimum)+ · \(devices.rawValue)", help: "Initial version, minimum iOS deployment target and supported device families")
                if let plugin = currentFramework {
                    let selectedNames = plugin.devicePlugins.filter { selectedDevicePluginIDs.contains($0.id) }.map(\.name)
                    reviewRow("Device plugins", selectedNames.isEmpty ? "None selected" : selectedNames.joined(separator: ", "), help: "Native device plugins checked for this framework app; their Info.plist keys and export flags are written automatically")
                    let keys = FrameworkSupport.requiredInfoPlistKeys(frameworkID: effectiveFrameworkID, devicePluginIDs: Array(selectedDevicePluginIDs))
                    if !keys.isEmpty {
                        reviewRow("Info.plist keys", keys.joined(separator: ", "), help: "Privacy usage descriptions added automatically for the checked device plugins")
                    }
                } else {
                    reviewRow("Capabilities", capabilitySummary, help: "Apple capabilities, services and privacy permissions written to the entitlements file, Info.plist and extension targets: \(capabilitySummary)")
                }
                if effectiveExtraSigningEnabled {
                    reviewRow("Extra signing", "On — \(extraSigningCapabilities.map(\.shortName).sorted().joined(separator: ", ")) · Team \(extraSigningTeam.isEmpty ? "Xcode default" : extraSigningTeam)", help: "Entitlement-backed capabilities are written to the App ID / provisioning profile side of signing and kept for real-device builds. Enable each capability (and an iCloud container when using iCloud) for the App ID in Xcode Signing & Capabilities or the Apple Developer portal before building for a device.")
                } else if !extraSigningCapabilitiesForReview.isEmpty {
                    reviewRow("Extra signing", "Off — standard signing; extra capabilities skipped: \(extraSigningCapabilitiesForReview.map(\.shortName).sorted().joined(separator: ", "))", help: "Extra signing is off, so capabilities that need an Apple Developer entitlement are skipped and the app builds on a device without them.")
                }
                if referenceImage != nil {
                    reviewRow("Reference", referenceImageSummaryText, help: "The attached reference image is sent to the AI as multimodal image input together with the prompt. It can be combined with the Inspect Reference App binary analysis.")
                }
                reviewRow("Location", previewFolder.path, help: previewFolder.path)
                reviewRow("App icon", approvedIconPNG != nil ? "Custom AI or uploaded icon accepted — Light, Dark & Tinted iOS 26 appearance variants written as AppIcon-1024*.png" : (generateIcon ? "Icon generator on — choose Use icon or Keep current on the previous step" : "Standard app icon — bundled DefaultAppIcon.png (Light, Dark & Tinted iOS 26 appearances written as AppIcon-1024*.png)"), help: "The app icon that will be written into the project, including iOS 26 Light, Dark and Tinted (color) appearance variants")
                reviewRow("AI", usingAI ? "\(aiSettings.provider.rawValue) · \(aiSettings.trimmedModel)" : previewSummary.reviewAIValue, help: "How the app code will be created")
                if usingAI {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("App idea prompt").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                        Text(generationPrompt)
                            .appFont(.caption)
                            .foregroundStyle(.primary.opacity(0.80))
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                Text(previewSummary.creationFooter)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var miniPhone: some View {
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
                    Image(systemName: previewSummary.iconName)
                        .font(.system(size: 32 * appFontScale, weight: .semibold))
                        .foregroundStyle(effectiveFrameworkID == nil ? Color.orange : appAccent)
                    Text(previewName)
                        .font(.system(size: 15 * appFontScale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                        .padding(.horizontal, 8)
                    Text(previewSummary.builtWith)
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

    var generatorStatus: some View {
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

    var xcodegenTitle: String {
        if checkingTools { return "Checking XcodeGen…" }
        if xcodegenBusy { return "Installing XcodeGen…" }
        if let version = xcodegenVersion { return "XcodeGen \(version) ready" }
        return "XcodeGen is required"
    }

    var xcodegenDetail: String {
        if checkingTools { return "The new project needs XcodeGen to create its .xcodeproj." }
        if xcodegenBusy { return "Running brew install xcodegen with Homebrew." }
        if xcodegenReady { return "Creates \(previewName).xcodeproj with a shared scheme." }
        if brewPath != nil { return "Install it with Homebrew to generate the Xcode project. It is not needed to build existing projects." }
        return "Install Homebrew and XcodeGen from the Environment panel, then recheck."
    }

    var developerIdentityCallout: some View {
        let displayName = developerIdentityName.isEmpty ? "your studio" : "\"\(developerIdentityName)\""
        let logoNote = developerIdentityHasLogo ? " and logo" : ""
        let included = useDeveloperIdentityInAbout
        let nameText = included
            ? "New apps include \(displayName)\(logoNote) on their About screen."
            : "New apps will not include a developer credit or logo."
        let hintText = developerIdentityHasLogo ? " Manage the name and logo in Settings → App." : " Add a logo in Settings → App if you want one."
        return VStack(alignment: .leading, spacing: 9) {
            Divider().opacity(0.6).padding(.vertical, 1)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: included ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.xmark")
                        .appFont(.caption)
                        .foregroundStyle(included ? appAccent : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        if experiencePolicy.isAdvanced {
                            Toggle("Include developer name and logo in the About screen", isOn: Binding(
                                get: { useDeveloperIdentityInAbout },
                                set: { newValue in
                                    useDeveloperIdentityInAbout = newValue
                                    DeveloperIdentityStore().saveIncludeInAbout(newValue)
                                }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Turn on to credit your saved developer name and logo in this new app's About screen. Turn off to build an app without developer branding.")
                        } else {
                            Text(included ? "Developer identity included automatically" : "Developer identity is turned off in Settings")
                                .appFont(.caption, weight: .semibold)
                        }
                        Text(nameText + hintText)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(appAccent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
            .help("The saved developer name and logo from Settings → App can be included or omitted in new apps' About screen.")
        }
    }
}

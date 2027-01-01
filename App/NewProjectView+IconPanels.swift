import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Moved from NewProjectView+Panels.swift — same type, split for maintainability.
extension NewProjectView {
    var standardAppIconImage: NSImage? {
        guard let data = AppIconGenerator.defaultAppIconPNG(bundle: Bundle.main), let image = NSImage(data: data) else { return nil }
        return image
    }

    var previewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Project preview", systemImage: "doc.text")
                .appFont(.headline)

            iconPreviewPanel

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
                    previewFact(icon: previewSummary.iconName, text: previewSummary.previewFactText)
                    previewFact(icon: "shippingbox", text: "Version \(previewVersion) (1)")
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !agentOutput.isEmpty {
                agentOutputPanel
            }
            if !terminalTranscript.events.isEmpty || terminalTranscript.hasSavedHistory {
                AgentTerminalTranscriptPanel(transcript: terminalTranscript, busy: busy)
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
                if usingAI || effectiveFrameworkID != nil {
                    Label(usingAI ? previewSummary.agentOutputNote : previewSummary.starterSummary, systemImage: usingAI ? "sparkles" : previewSummary.iconName)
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

    var iconPreviewPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("App icon preview", systemImage: "app.badge")
                    .appFont(.callout, weight: .semibold)
                Spacer(minLength: 6)
                if iconGenerating {
                    ProgressView().controlSize(.small)
                    Text(iconUploading ? "Processing image…" : "Generating…").appFont(.caption).foregroundStyle(.secondary)
                } else if !generateIcon {
                    Text("Standard")
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12), in: Capsule())
                } else if iconPreviewImage != nil {
                    Text(iconPreviewBadge)
                        .appFont(.caption2, weight: .semibold)
                        .foregroundStyle(iconChoice == .accepted ? Color.green : (iconChoice == .keepCurrent ? Color.secondary : Color.orange))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background((iconChoice == .accepted ? Color.green : (iconChoice == .keepCurrent ? Color.secondary : Color.orange)).opacity(0.12), in: Capsule())
                }
                Button { showingSavedIcons = true } label: {
                    Label("Saved icons", systemImage: "photo.stack")
                }
                .controlSize(.small)
                .disabled(busy || iconGenerating || iconUploading)
                .help("Choose an app icon you saved earlier with Use icon — no need to regenerate it")
            }
            if !generateIcon, let standardImage = standardAppIconImage {
                standardIconPreview(standardImage)
            } else if let image = iconPreviewImage {
                HStack(alignment: .center, spacing: 12) {
                    iconPreviewTile(image: image, dark: true)
                    iconPreviewTile(image: image, dark: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(iconPreviewStatusTitle)
                            .appFont(.callout, weight: .semibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(iconPreviewStatusDetail)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    Button("Use icon") { acceptIconPreview() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading || iconChoice == .accepted)
                        .help("Accept this icon and write AppIcon-1024.png into AppIcon.appiconset when the project is created")
                    if iconSource == .upload {
                        Button("Upload another…") { uploadIconImage() }
                            .controlSize(.small)
                    } else {
                        Button("Regenerate") { generateIconPreview(variation: iconPreviewVariation + 1) }
                            .controlSize(.small)
                            .disabled(busy || iconGenerating || iconUploading || trimmedIconDescription.count < 3)
                            .help("Generate a new variation of the icon preview — nothing is saved until you accept")
                    }
                    Button("Keep current") { keepCurrentIcon() }
                        .controlSize(.small)
                        .disabled(busy || iconGenerating || iconUploading || iconChoice == .keepCurrent)
                        .help("Do not use a custom icon; the bundled default app icon is written as AppIcon-1024.png")
                    Spacer(minLength: 0)
                }
                if let iconPreviewError {
                    Label(iconPreviewError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    if iconGenerating {
                        ProgressView().controlSize(.small).padding(.top, 2)
                    } else {
                        Image(systemName: iconPreviewError == nil ? "photo.on.rectangle.angled" : "exclamationmark.triangle.fill")
                            .foregroundStyle(iconPreviewError == nil ? Color.secondary : Color.orange)
                            .padding(.top, 2)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(iconGenerating ? "Generating a preview with the image generator…" : (iconPreviewError == nil ? "Preview before you apply" : "Preview failed"))
                            .appFont(.callout, weight: .medium)
                        Text(iconPreviewError ?? "Type an icon description and press Preview icon. The generated 1024×1024 opaque PNG is shown with the iOS squircle mask on dark and light backgrounds; it is not written to the project until you choose Use icon.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    func standardIconPreview(_ image: NSImage) -> some View {
        HStack(alignment: .center, spacing: 12) {
            iconPreviewTile(image: image, dark: true)
            iconPreviewTile(image: image, dark: false)
            VStack(alignment: .leading, spacing: 4) {
                Text("Standard app icon")
                    .appFont(.callout, weight: .semibold)
                Text("No custom icon is generated or uploaded, so this bundled 1024×1024 standard icon is used — nothing is left blank. When the project is created it becomes AppIcon.appiconset with iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png, transparent background) and Tinted/color (AppIcon-1024-tinted.png, grayscale mask) appearances plus a Contents.json declaring all three, and project.yml sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. Turn on “Generate app icon with the image generator” above to create an AI icon, or press “Upload Icon Image…” to use your own image converted to the iOS 26+ icon specification.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    func iconPreviewTile(image: NSImage, dark: Bool) -> some View {
        VStack(spacing: 4) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 82, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            Text(dark ? "Dark" : "Light")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .background(
            dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 242/255.0, green: 245/255.0, blue: 250/255.0),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.10)))
        .accessibilityLabel(dark ? "App icon preview on a dark background with rounded corners" : "App icon preview on a light background with rounded corners")
    }

    var iconPreviewBadge: String {
        switch iconChoice {
        case .pending: return "Not saved yet"
        case .accepted: return "Accepted · saved"
        case .keepCurrent: return "No custom icon"
        }
    }

    var iconPreviewStatusTitle: String {
        switch iconChoice {
        case .pending: return "Preview — not saved yet"
        case .accepted: return "Accepted & saved for later use"
        case .keepCurrent: return "Keeping current — no custom icon will be saved"
        }
    }

    var iconPreviewStatusDetail: String {
        switch iconChoice {
        case .pending:
            return "Choose Use icon to apply this squircle-masked 1024×1024 opaque icon and save it to your icon library, Regenerate for a new variation, or Keep current to use the bundled default app icon."
        case .accepted:
            if iconSource == .upload {
                return "Uploaded image converted to a 1024×1024 opaque sRGB PNG and saved in your icon library. Written as iOS 26 Light (AppIcon-1024.png) plus derived Dark (AppIcon-1024-dark.png) and Tinted (AppIcon-1024-tinted.png) appearance variants with Contents.json when the project is created or applied."
            }
            return "Saved in your icon library and kept through other changes. Written as iOS 26 Light, Dark and Tinted appearance variants (AppIcon-1024.png, AppIcon-1024-dark.png, AppIcon-1024-tinted.png) when the project is created."
        case .keepCurrent:
            return "No custom icon: the bundled default app icon is written when the project is created. Preview or regenerate any time."
        }
    }

    var savedIconsSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Saved app icons", systemImage: "photo.stack")
                    .appFont(.title3, weight: .bold)
                Spacer()
                Button("Close") { showingSavedIcons = false }
                    .controlSize(.small)
            }
            Text("Every icon you confirm with Use icon is stored here for later use. Pick one to apply it without regenerating; it is written as AppIcon-1024.png when the project is created.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if savedIcons.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 34))
                        .foregroundStyle(.secondary)
                    Text("No saved icons yet").appFont(.callout, weight: .semibold)
                    Text("Generate an icon, press Preview icon and choose Use icon. It will appear here so you can reuse it later without creating a new one.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 162), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(savedIcons) { saved in
                            savedIconCard(saved)
                        }
                    }
                    .padding(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(18)
        .frame(width: 580, height: 430)
        .background(canvas)
    }

    func savedIconCard(_ saved: SavedIcon) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image = savedIconImage(for: saved) {
                HStack {
                    Spacer(minLength: 0)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 86, height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    Spacer(minLength: 0)
                }
            } else {
                HStack {
                    Spacer(minLength: 0)
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 26))
                        .foregroundStyle(.orange)
                        .frame(width: 86, height: 86)
                    Spacer(minLength: 0)
                }
            }
            Text(saved.appName).appFont(.callout, weight: .semibold).lineLimit(1)
            Text(saved.description)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(saved.savedAt.formatted(date: .abbreviated, time: .shortened))
                .appFont(.caption2)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Button("Use") { useSavedIcon(saved) }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .controlSize(.small)
                    .disabled(busy || iconGenerating)
                    .help("Apply this saved icon — no regeneration needed")
                Spacer(minLength: 0)
                Button { deleteSavedIcon(saved) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(busy || iconGenerating)
                .help("Delete this saved icon")
                .accessibilityLabel("Delete saved icon for \(saved.appName)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    func savedIconImage(for saved: SavedIcon) -> NSImage? {
        guard let data = SavedIconStore().iconData(for: saved.id) else { return nil }
        return NSImage(data: data)
    }
}

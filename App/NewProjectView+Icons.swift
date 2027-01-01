import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Moved from NewProjectView+Lifecycle.swift — same type, split for maintainability.
extension NewProjectView {
    func clearIconPreview(invalidated: Bool = false) {
        iconPreviewPNG = nil
        iconPreviewImage = nil
        iconPreviewAppName = ""
        iconPreviewDescription = ""
        iconPreviewVariation = 0
        iconChoice = .pending
        iconSource = .generator
        iconPreviewError = nil
        iconPreviewInvalidated = invalidated
    }

    func uploadIconImage() {
        guard !busy, !iconGenerating, !iconUploading else { return }
        let panel = NSOpenPanel()
        panel.title = "Upload App Icon Image"
        panel.message = "Choose a PNG, JPEG, HEIC, WebP or TIFF image. It will be converted to a 1024×1024 opaque sRGB PNG for iOS 26+ (Light), with Dark and Tinted appearance variants derived automatically when the icon is written."
        panel.prompt = "Use Image"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        processUploadedIcon(from: url)
    }

    func processUploadedIcon(from url: URL) {
        guard !busy, !iconGenerating, !iconUploading else { return }
        let appName = previewName
        let fileName = url.lastPathComponent
        iconUploading = true
        iconGenerating = true
        iconPreviewError = nil
        errorMessage = nil
        appendAgentOutput("App icon upload: processing \(fileName) to the iOS 26+ 1024×1024 opaque icon specification…")
        Task { @MainActor in
            defer {
                iconUploading = false
                iconGenerating = false
            }
            do {
                let png = try await Task.detached(priority: .userInitiated) {
                    let raw: Data
                    do {
                        raw = try Data(contentsOf: url)
                    } catch {
                        throw AppIconGeneratorError.invalidImage("the file could not be read")
                    }
                    return try AppIconGenerator.normalizeUploadedIcon(raw)
                }.value
                guard AppIconGenerator.isUsableIconPNG(png), let image = NSImage(data: png) else {
                    throw AppIconGeneratorError.processingFailed("the converted image could not be displayed")
                }
                let description = "Uploaded image: \(fileName)"
                generateIcon = true
                iconSource = .upload
                iconPreviewPNG = png
                iconPreviewImage = image
                iconPreviewAppName = appName
                iconPreviewDescription = description
                iconPreviewVariation = 0
                iconChoice = .accepted
                iconPreviewInvalidated = false
                iconPreviewError = nil
                var savedNote = ""
                if let saved = try? SavedIconStore().save(pngData: png, appName: appName, description: description, variation: 0) {
                    refreshSavedIcons()
                    savedNote = " Saved in your icon library (icon \(saved.id.prefix(8)))."
                }
                appendAgentOutput("App icon uploaded from \(fileName): center-cropped/resized to 1024×1024, alpha removed, sRGB opaque PNG — accepted automatically.\(savedNote) iOS 26 Light (AppIcon-1024.png), Dark (AppIcon-1024-dark.png) and Tinted (AppIcon-1024-tinted.png) appearance variants plus Contents.json will be written within AppIcon.appiconset.")
            } catch {
                iconPreviewError = "Could not use \(fileName): \(error.localizedDescription)"
                appendAgentOutput("App icon upload failed for \(fileName): \(error.localizedDescription)")
            }
        }
    }

    func generateIconPreview(variation: Int? = nil) {
        guard !busy, !iconGenerating, !iconUploading, trimmedIconDescription.count >= 3 else { return }
        let description = trimmedIconDescription
        let appName = previewName
        let nextVariation = variation ?? (iconPreviewImage == nil ? 0 : iconPreviewVariation + 1)
        let seed = AppIconGenerator.seed(for: appName + "|" + description) &+ UInt64(nextVariation)
        iconSource = .generator
        iconGenerating = true
        iconPreviewError = nil
        iconPreviewInvalidated = false
        errorMessage = nil
        Task { @MainActor in
            defer { iconGenerating = false }
            do {
                let generated = try await AppIconGenerator.generate(description: description, appName: appName, seedOverride: seed, generator: iconGeneratorChoice, onProgress: { line in
                    Task { @MainActor in appendAgentOutput(line) }
                })
                guard let image = NSImage(data: generated.pngData) else {
                    throw AppIconGeneratorError.processingFailed("the preview image could not be displayed")
                }
                guard previewName == appName, trimmedIconDescription == description else { return }
                iconPreviewPNG = generated.pngData
                iconPreviewImage = image
                iconPreviewAppName = appName
                iconPreviewDescription = description
                iconPreviewVariation = nextVariation
                iconChoice = .pending
                iconPreviewInvalidated = false
                appendAgentOutput("App icon preview generated via \(generated.provider) — 1024×1024 opaque PNG (variation \(nextVariation + 1), not saved until you choose Use icon).")
                if generated.provider == AppIconGenerator.aiHordeProviderName {
                    appendAgentOutput("Free icon fallback: Pollinations was unavailable or rate-limited, so \(generated.provider) created the preview — still no AI tokens or provider keys used.")
                } else if generated.provider == AppIconGenerator.pollinationsFluxProviderName {
                    appendAgentOutput("App icon preview generated with \(generated.provider) — your saved Pollinations key is used for better prompt adherence.")
                }
            } catch {
                iconPreviewPNG = nil
                iconPreviewImage = nil
                iconChoice = .pending
                iconPreviewInvalidated = false
                iconPreviewError = error.localizedDescription
                appendAgentOutput("App icon preview stopped: \(error.localizedDescription)")
            }
        }
    }

    func acceptIconPreview() {
        guard let png = iconPreviewPNG else { return }
        iconChoice = .accepted
        iconPreviewInvalidated = false
        iconPreviewError = nil
        errorMessage = nil
        do {
            let saved = try SavedIconStore().save(
                pngData: png,
                appName: iconPreviewAppName.isEmpty ? previewName : iconPreviewAppName,
                description: iconPreviewDescription.isEmpty ? trimmedIconDescription : iconPreviewDescription,
                variation: iconPreviewVariation
            )
            refreshSavedIcons()
            appendAgentOutput("App icon: accepted and saved for later use (icon \(saved.id.prefix(8))) — it stays selected when settings change; use Saved icons to reuse it, and AppIcon-1024.png will be written to AppIcon.appiconset when the project is created.")
        } catch {
            iconPreviewError = "This icon is accepted, but it could not be saved for later use: \(error.localizedDescription)"
            appendAgentOutput("App icon: accepted, but it could not be saved for later use: \(error.localizedDescription)")
        }
    }

    func useSavedIcon(_ saved: SavedIcon) {
        guard let data = SavedIconStore().iconData(for: saved.id), let image = NSImage(data: data) else {
            errorMessage = "Could not read the saved app icon “\(saved.appName)” — it may have been deleted or damaged."
            return
        }
        iconPreviewPNG = data
        iconPreviewImage = image
        iconPreviewAppName = saved.appName
        iconPreviewDescription = saved.description
        iconPreviewVariation = max(0, saved.variation)
        iconChoice = .accepted
        iconSource = saved.description.hasPrefix("Uploaded image:") ? .upload : .generator
        iconPreviewInvalidated = false
        iconPreviewError = nil
        errorMessage = nil
        generateIcon = true
        showingSavedIcons = false
        appendAgentOutput("App icon: reused saved icon for \(saved.appName) — no regeneration needed; it will be written as AppIcon-1024.png when the project is created.")
    }

    func deleteSavedIcon(_ saved: SavedIcon) {
        do {
            try SavedIconStore().delete(id: saved.id)
            refreshSavedIcons()
            appendAgentOutput("Saved app icon for \(saved.appName) deleted.")
        } catch {
            errorMessage = "Could not delete the saved app icon: \(error.localizedDescription)"
        }
    }

    func keepCurrentIcon() {
        iconChoice = .keepCurrent
        iconPreviewInvalidated = false
        errorMessage = nil
        appendAgentOutput("App icon: kept current (no custom icon) — the bundled default app icon will be used (AppIcon-1024.png).")
    }

    var projectFileType: UTType {
        UTType(filenameExtension: ProjectDraft.fileExtension) ?? .json
    }
}

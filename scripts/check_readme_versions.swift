#!/usr/bin/env swift
import AppKit
import Foundation
import Vision

// Pre-push guard: verifies that version-bearing README images and docs match
// project.yml. Run from the repository root:
//     swift scripts/check_readme_versions.swift

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

func fail(_ message: String) -> Never {
    print("✗ \(message)")
    exit(1)
}

func read(_ path: String) -> String {
    guard let text = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else {
        fail("Missing \(path)")
    }
    return text
}

func match(_ pattern: String, in text: String) -> String? {
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    guard let result = regex.firstMatch(in: text, range: range), result.numberOfRanges > 1,
          let swiftRange = Range(result.range(at: 1), in: text) else { return nil }
    return String(text[swiftRange])
}

func containsVersion(_ text: String, _ version: String) -> Bool {
    let pattern = version
        .split(separator: ".")
        .enumerated()
        .map { index, part in
            index == 0 ? "[0Oo]" : NSRegularExpression.escapedPattern(for: String(part))
        }
        .joined(separator: "\\s*\\.\\s*")
    return text.range(of: pattern, options: .regularExpression) != nil
}

func ocrText(_ path: String) -> String {
    let url = root.appendingPathComponent(path)
    guard let image = NSImage(contentsOf: url),
          let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let cgImage = bitmap.cgImage else {
        fail("Could not load image \(path)")
    }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    do {
        try handler.perform([request])
    } catch {
        fail("OCR failed for \(path): \(error.localizedDescription)")
    }
    return (request.results ?? [])
        .compactMap { $0.topCandidates(1).first?.string }
        .joined(separator: "\n")
}

let projectYML = read("project.yml")
guard let version = match(#"MARKETING_VERSION:\s*([0-9]+\.[0-9]+\.[0-9]+)"#, in: projectYML),
      let build = match(#"CURRENT_PROJECT_VERSION:\s*([0-9]+)"#, in: projectYML) else {
    fail("Could not read MARKETING_VERSION / CURRENT_PROJECT_VERSION from project.yml")
}
print("Expected version: \(version) (build \(build))")

let appWindows = read("App/AppWindows.swift")
guard appWindows.contains("\"\(version)\"") && appWindows.contains("\"\(build)\"") else {
    fail("App/AppWindows.swift version fallback does not match \(version) (build \(build))")
}

let readme = read("README.md")
guard readme.contains("dist/iOS-Build-Assistant-\(version).dmg") else {
    fail("README.md does not reference dist/iOS-Build-Assistant-\(version).dmg")
}

let banner = ocrText("docs/banner.png")
guard containsVersion(banner, version) else {
    fail("docs/banner.png does not show version \(version) — regenerate with Tools/make_banner.py")
}
print("✓ docs/banner.png shows \(version)")

let about = ocrText("docs/screenshots/about.png")
guard containsVersion(about, version), about.range(of: "build\\s*\(build)", options: .regularExpression) != nil else {
    fail("docs/screenshots/about.png does not show Version \(version) (build \(build)) — recapture About")
}
print("✓ docs/screenshots/about.png shows Version \(version) (build \(build))")

let help = ocrText("docs/screenshots/help.png")
guard containsVersion(help, version), help.contains("(\(build))") else {
    fail("docs/screenshots/help.png footer does not show Version \(version) (\(build)) — recapture Help")
}
print("✓ docs/screenshots/help.png shows Version \(version) (\(build))")

print("All README version checks passed.")

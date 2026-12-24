import Foundation
import CoreGraphics
import ImageIO

struct SimulatorUIBaseline: Codable, Equatable {
    let savedAt: Date
    let signature: Data
    let snapshotText: String
    let pixelWidth: Int
    let pixelHeight: Int

    init(savedAt: Date = Date(), signature: Data, snapshotText: String, pixelWidth: Int = 64, pixelHeight: Int = 64) {
        self.savedAt = savedAt
        self.signature = signature
        self.snapshotText = snapshotText
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }
}

struct SimulatorUIBaselineComparison: Equatable {
    let savedAt: Date
    let differenceRatio: Double
    let isRegression: Bool
    let threshold: Double
}

/// Per-project baseline layout signature for optional Verify UI screenshot
/// comparison. Stores a tiny 64x64 RGB fingerprint (not the full screenshot)
/// in settings.sqlite3 so visual changes can be flagged without cloud uploads.
enum SimulatorUIBaselineStore {
    static let keyPrefix = "verify.ui.baseline."
    static let visualRegressionThreshold = 0.08
    private static let queue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.ui-baseline", qos: .utility)

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func load(folder: URL) -> SimulatorUIBaseline? {
        queue.sync {
            guard let data = SettingsDatabase.data(forKey: key(for: folder)),
                  let baseline = try? JSONDecoder().decode(SimulatorUIBaseline.self, from: data) else {
                return nil
            }
            return baseline
        }
    }

    @discardableResult
    static func save(_ baseline: SimulatorUIBaseline, folder: URL) -> Bool {
        queue.sync {
            guard let data = try? JSONEncoder().encode(baseline) else { return false }
            return SettingsDatabase.set(data, forKey: key(for: folder))
        }
    }

    static func clear(folder: URL) {
        queue.sync { SettingsDatabase.remove(forKey: key(for: folder)) }
    }

    static func compare(signature: Data, baseline: SimulatorUIBaseline, threshold: Double = visualRegressionThreshold) -> SimulatorUIBaselineComparison {
        let ratio = SimulatorUIVisualComparison.differenceRatio(signature, baseline.signature)
        return SimulatorUIBaselineComparison(
            savedAt: baseline.savedAt,
            differenceRatio: ratio,
            isRegression: ratio > threshold,
            threshold: threshold
        )
    }
}

/// Local screenshot fingerprint and difference calculation for Verify UI
/// baselines. Screenshots stay on this Mac; only a small pixel signature is
/// compared/stored.
enum SimulatorUIVisualComparison {
    static let signatureWidth = 64
    static let signatureHeight = 64

    /// Downsamples an image to a 64x64 RGBA fingerprint for stable local diffing.
    static func signature(for imageURL: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = signatureWidth
        let height = signatureHeight
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let ok: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? Data(pixels) : nil
    }

    /// Mean absolute per-channel difference normalised to 0...1. Identical
    /// signatures return 0; completely different images approach 1.
    static func differenceRatio(_ lhs: Data, _ rhs: Data) -> Double {
        let count = min(lhs.count, rhs.count)
        guard count > 0, lhs.count == rhs.count else { return 1.0 }
        let a = [UInt8](lhs)
        let b = [UInt8](rhs)
        var total: Int64 = 0
        for index in 0..<count {
            total += Int64(abs(Int(a[index]) - Int(b[index])))
        }
        return Double(total) / (Double(count) * 255.0)
    }
}

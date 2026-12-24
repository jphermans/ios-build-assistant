import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Optional on-device Apple Foundation Models provider. Availability depends
/// on Apple Intelligence being enabled on a supported Mac; when unavailable it
/// returns a clear configuration error so cloud providers keep working.
enum AppleFoundationModelsProvider {
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) {
            #if canImport(FoundationModels)
            return SystemLanguageModel.default.isAvailable
            #else
            return false
            #endif
        }
        return false
    }

    static var statusDescription: String {
        if #available(macOS 26.0, *) {
            #if canImport(FoundationModels)
            return SystemLanguageModel.default.isAvailable
                ? "Available on this Mac (on-device, no network request)."
                : "Unavailable — enable Apple Intelligence in System Settings and use a supported Mac, or choose another provider."
            #else
            return "Unavailable in this Xcode/SDK build (FoundationModels framework not present)."
            #endif
        }
        return "Requires macOS 26 or later with Apple Intelligence enabled."
    }

    static func complete(messages: [AgentMessage], maxOutputTokens: Int?) async throws -> String {
        guard #available(macOS 26.0, *) else {
            throw AgentError.configuration("Apple Foundation Models require macOS 26 or later with Apple Intelligence enabled. Choose another provider or update macOS.")
        }
        #if canImport(FoundationModels)
        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            throw AgentError.configuration("Apple Intelligence is not available on this Mac. Enable Apple Intelligence in System Settings on a supported Apple Silicon Mac, or choose another AI provider. \(statusDescription)")
        }
        let instructions = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        let conversation = messages.filter { $0.role != .system }.map { message -> String in
            switch message.role {
            case .user: return "USER:\n\(message.content)"
            case .assistant: return "ASSISTANT:\n\(message.content)"
            case .tool: return "TOOL RESULT:\n\(message.content)"
            case .system: return message.content
            }
        }.joined(separator: "\n\n")
        let session = LanguageModelSession(
            model: model,
            instructions: instructions.isEmpty ? "You are an expert SwiftUI iOS engineer working inside iOS Build Assistant. Follow the user's format instructions exactly." : instructions
        )
        let options = GenerationOptions(maximumResponseTokens: maxOutputTokens)
        let response = try await session.respond(to: conversation.isEmpty ? "Hello" : conversation, options: options)
        return response.content
        #else
        throw AgentError.configuration("This Xcode/SDK build does not include the FoundationModels framework. Choose another AI provider.")
        #endif
    }
}

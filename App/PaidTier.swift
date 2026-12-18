import Foundation

/// A paid model the user may choose when every free model/provider is out of
/// tokens. The token is already-resolved for the chosen provider and is never
/// shown in the confirmation UI.
struct PaidTierOption: Identifiable {
    let id: String
    let provider: AIProviderKind
    let model: String
    let baseURL: String
    let token: String
    let note: String

    var label: String { "\(provider.rawValue) · \(model)" }
}

struct PaidTierPrompt: Identifiable {
    let id = UUID()
    let reason: String
    let options: [PaidTierOption]
}

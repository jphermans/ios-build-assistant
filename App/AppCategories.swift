import Foundation

/// App Store categories offered in the New Project / Edit with AI dropdown.
/// Only the selected category names are stored (sorted, unique) in the
/// `.iosproject` draft and in the `projects.app_categories` SQLite column.
enum AppCategory: String, CaseIterable, Codable, Identifiable, Hashable {
    case books = "Books"
    case business = "Business"
    case developerTools = "Developer Tools"
    case education = "Education"
    case entertainment = "Entertainment"
    case finance = "Finance"
    case foodDrink = "Food & Drink"
    case games = "Games"
    case graphicsDesign = "Graphics & Design"
    case healthFitness = "Health & Fitness"
    case lifestyle = "Lifestyle"
    case magazinesNewspapers = "Magazines & Newspapers"
    case medical = "Medical"
    case music = "Music"
    case navigation = "Navigation"
    case news = "News"
    case photoVideo = "Photo & Video"
    case productivity = "Productivity"
    case reference = "Reference"
    case shopping = "Shopping"
    case socialNetworking = "Social Networking"
    case sports = "Sports"
    case travel = "Travel"
    case utilities = "Utilities"
    case weather = "Weather"

    var id: String { rawValue }
    var displayName: String { rawValue }

    /// Keeps only known categories, removes duplicates and sorts alphabetically.
    static func normalized(_ values: [String]) -> [String] {
        let known = Set(allCases.map(\.rawValue))
        return Array(Set(values.filter { known.contains($0) })).sorted()
    }
}

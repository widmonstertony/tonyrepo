import Foundation

struct WorkshopSearchTranslation: Hashable, Sendable {
    let original: String
    let english: String
}

struct WorkshopQuery: Hashable, Sendable {
    let text: String
    let kind: WorkshopKind
    let sort: WorkshopSort
    var tags: [String] = []
    var excludedTags: [String] = []
    var source: WorkshopSource = .browse
    var favoritesOrder: WorkshopFavoritesOrder = .dateFavorited
    var translation: WorkshopSearchTranslation? = nil

    var itemID: String? { source == .browse ? WorkshopLink.itemID(in: text) : nil }
}

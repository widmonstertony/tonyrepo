import Foundation

enum SteamItemCommand: String, CaseIterable, Identifiable {
    case subscription, favorite
    var id: Self { self }
    var list: String { self == .favorite ? "myfavorites" : "mysubscriptions" }
    func route(_ enabled: Bool) -> String {
        (enabled ? "" : "un") + (self == .favorite ? "favorite" : "subscribe")
    }
    static func validID(_ text: String) -> UInt64? {
        guard let value = UInt64(text), value > 0, String(value) == text else { return nil }
        return value
    }
}

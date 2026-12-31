import Foundation
@main enum SteamCommandTests {
    static func main() throws {
        for invalid in ["", "0","001","-1","+5","5&appid=3","５","18446744073709551616"] {
            precondition(SteamItemCommand.validID(invalid) == nil)
        }
        precondition(SteamItemCommand.validID("5555555555") == 5555555555)
        precondition(SteamItemCommand.subscription.list == "mysubscriptions")
        precondition(SteamItemCommand.favorite.list == "myfavorites")
        for active in [true, false] {
            precondition(SteamItemCommand.subscription.route(active) == (active ? "subscribe" : "unsubscribe"))
            precondition(SteamItemCommand.favorite.route(active) == (active ? "favorite" : "unfavorite"))
        }
        print("PASS Steam add/remove, both lists, 64-bit IDs, invalid input")
    }
}

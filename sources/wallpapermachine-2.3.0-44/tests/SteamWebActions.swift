import Foundation

enum AppLog { static func warn(_ message: String) {} }

// The ephemeral session has no network fallback, real cookies or credentials.
private final class WorkshopStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "steamcommunity.com" && url.scheme == "https")
        precondition(request.httpMethod == "POST" && !request.httpShouldHandleCookies)
        let cookie = request.value(forHTTPHeaderField: "Cookie")!
        let csrf = cookie.components(separatedBy: "sessionid=").last!
        precondition(csrf.count == 24)
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 512)
            let n = stream.read(&bytes, maxLength: bytes.count)
            precondition(n > 0)
            data = Data(bytes.prefix(n))
        }
        let body = String(decoding: data, as: UTF8.self)
        precondition(body.hasSuffix("&appid=431960&sessionid=" + csrf))
        let expected = ["1":"subscribe", "2":"unsubscribe", "3":"favorite", "4":"unfavorite", "5":"favorite", "6":"favorite"]
        let key = String(body.prefix(4).suffix(1))
        precondition(url.path == "/sharedfiles/" + expected[key]!)
        let response = HTTPURLResponse(url: url, statusCode: key == "5" ? 403 : 200, httpVersion: nil, headerFields: nil)!
        client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let result = key == "6" ? "{\"success\":2}" : key == "3" ? "" : "{\"success\":1}"
        client!.urlProtocol(self, didLoad: Data(result.utf8))
        client!.urlProtocolDidFinishLoading(self)
    }
}

@main enum WebActionsTest {
    static func main() async throws {
        let owner: UInt64 = 76_561_197_960_265_728 + 1  // synthetic test account
        let payload = try JSONSerialization.data(withJSONObject: ["sub": String(owner), "exp": 2000000000])
        let fixture = "fixture." + payload.base64EncodedString().replacingOccurrences(of: "=", with: "") + ".sample"
        let date = Date(timeIntervalSince1970: 1900000000)
        let auth = try SteamWebSession.clientSession(access: fixture, owner: owner, now: date)
        precondition(auth.steamID == String(owner) && auth.refreshToken == nil)
        for (id, when) in [(owner + 1, date), (owner, Date(timeIntervalSince1970: 2000000000))] {
            do {
                _ = try SteamWebSession.clientSession(access: fixture, owner: id, now: when)
                preconditionFailure("rejected session accepted")
            } catch is SteamSignInRequired {}
        }
        print("PASS native account match, account switch and expiration")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WorkshopStub.self]
        let service = WorkshopService(session: URLSession(configuration: config))
        let account = SteamWebSession(cookie: "\(owner)%7C%7Cfixture0000000000000000")!
        for n in 1...6 {
            do {
                try await service.changeItem(n <= 2 ? .subscription : .favorite, enabled: n % 2 == 1 || n == 6,
                                             itemID: String(n), account: account)
                precondition(n <= 4)
            } catch is SteamSignInRequired { precondition(n == 5) }
              catch is WorkshopFailure { precondition(n == 6) }
        }
        print("PASS Steam Community POST for both lists, empty response, expired session and rejection")
    }
}

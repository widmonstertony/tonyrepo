//
//  VersionLine.swift  (version-line, Discord ask #1, Nov 26 2026)
//
//  Settings > About: "Madeira 0.2.<build> (build 181)" and, when the public source has a newer
//  build, a short "Update available" note with the steps and a link to the source.
//  Off switches (madeira.cfg): env.MADEIRA_VERSION_LINE = 0 hides the whole section;
//  env.MADEIRA_UPDATE_CHECK = 0 keeps the version line but never touches the network.
//  The check is one plain GET of apps.json: nothing about the player or device is sent.
//
import SwiftUI

enum AppVersionInfo {
    static var enabled: Bool { MadeiraConfig.flag("MADEIRA_VERSION_LINE") }
    static var checkEnabled: Bool { MadeiraConfig.flag("MADEIRA_UPDATE_CHECK") }
    /// env.MADEIRA_VERSION_IN_SETTINGS = 0: the update check sits on the Credits page again (with its own
    /// Version row), as in 0.2.181. On: it is an "Updates" section under the Version row on Settings' first page.
    static var inSettings: Bool { MadeiraConfig.flag("MADEIRA_VERSION_IN_SETTINGS") }
    static let sourceJSON = URL(string: "https://raw.githubusercontent.com/widmonstertony/tonyrepo/main/apps/madeira/apps.json")!
    static let sourcePage = URL(string: "https://github.com/widmonstertony/tonyrepo/tree/main/apps/madeira")!

    static var version: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?" }
    static var build: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "?" }
    static var line: String { "Madeira \(version) (build \(build))" }

    /// The newest entry of an AltStore-style source: the first of `versions`, else the app's own fields.
    static func latest(from data: Data) -> (version: String, build: String)? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let app = (root["apps"] as? [[String: Any]])?.first(where: { $0["bundleIdentifier"] as? String == "com.tonytan.Madeira0331" }) else { return nil }
        let top = (app["versions"] as? [[String: Any]])?.first ?? app
        guard let v = top["version"] as? String, let b = top["buildVersion"] as? String else { return nil }
        return (v, b)
    }

    /// Newer only when both builds are numbers and the source's is larger (dates are not used, as in AltStore).
    static func isNewer(sourceBuild: String, installed: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let items = text.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...3).contains(items.count) else { return nil }
            var values = [Int]()
            for item in items {
                guard item.utf8.allSatisfy({ (48...57).contains($0) }), let n = Int(item) else { return nil }
                values.append(n)
            }
            return values + Array(repeating: 0, count: 3 - values.count)
        }
        guard let source = parts(sourceBuild), let local = parts(installed) else { return false }
        return local.lexicographicallyPrecedes(source)
    }
}

struct AppVersionSection: View {
    /// On Settings' first page, where the Version row is already above: no second Version row or title.
    var embedded = false
    private enum Phase { case idle, checking, upToDate, newer(String, String), failed }
    @State private var state: Phase = .idle

    var body: some View {
        if AppVersionInfo.enabled {
            Section {
                if !embedded { LabeledContent("Version", value: AppVersionInfo.line) }
                if AppVersionInfo.checkEnabled {
                    switch state {
                    case .idle, .checking:
                        HStack { Text("Checking for updates"); Spacer(); ProgressView() }.foregroundStyle(.secondary)
                    case .upToDate:
                        Label("You have the latest build", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    case .failed:
                        Button("Check for updates") { check() }
                    case .newer(let v, let b):
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Update available: \(v) (build \(b))", systemImage: "arrow.down.circle").font(.headline)
                            Text("下载 Tony 版 IPA，在 TrollStore 中覆盖安装。请先备份游戏和存档，保留现有应用。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }

                    }
                }
                Link("Tony 版下载与源码", destination: AppVersionInfo.sourcePage)
            } header: { Text(embedded ? "Updates" : "Version") } footer: {
                if AppVersionInfo.checkEnabled { Text("Madeira reads the public source list on GitHub to see the newest build. Nothing about you or your device is sent.") }
            }
            .task { if AppVersionInfo.checkEnabled, case .idle = state { check() } }
        }
    }

    private func check() {
        state = .checking
        var req = URLRequest(url: AppVersionInfo.sourceJSON)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 15
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            var next: Phase = .failed
            if let data, (resp as? HTTPURLResponse)?.statusCode == 200, let l = AppVersionInfo.latest(from: data) {
                next = AppVersionInfo.isNewer(sourceBuild: l.build, installed: AppVersionInfo.build) ? .newer(l.version, l.build) : .upToDate
            }
            DispatchQueue.main.async { state = next }
        }.resume()
    }
}

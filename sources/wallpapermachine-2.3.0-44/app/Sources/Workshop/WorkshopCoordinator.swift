import Foundation
import Combine
import SwiftUI

@MainActor
final class WorkshopCoordinator: ObservableObject {
    static let wallpaperEngineAppID: UInt32 = 431_960
    static let sceneAssetsDepotID: UInt32 = 431_961

    struct DownloadTaskState: Identifiable, Equatable {
        let id: String // Workshop ID or "_scene_assets"
        let title: String
        var stage: String
        var progress: Double
        var bytesReceived: Int64
        var bytesTotal: Int64
        var bytesPerSecond: Double
        var isFinished: Bool = false
        var errorMessage: String?
    }

    // Steam sessions
    let steamSession = SteamNativeSession()
    private var clientCommunity: SteamWebSession?
    private let webSessionStore = KeychainSteamWebSessionStore()
    private let workshopService = WorkshopService()

    @Published var webSession: SteamWebSession?
    @Published var isSyncingWebSession: Bool = false
    @Published var webSyncError: String?
    @Published var nativeSubscriptionsCount: Int?
    @Published var nativeFavoritesCount: Int?
    @Published var source: WorkshopSource = .browse
    @Published var searchText: String = ""
    @Published var filters = WallpaperFilters(local: false)
    private var browseGeneration = 0
    @Published var kindFilter: WorkshopKind = .all
    @Published var sortOrder: WorkshopSort = .popular
    @Published var currentPage: Int = 1
    @Published var hasMorePages: Bool = false
    @Published var items: [WorkshopItem] = []
    @Published var isLoadingBrowse: Bool = false
    @Published var browseError: String?

    @Published var activeDownloads: [String: DownloadTaskState] = [:]
    @Published var isDownloadingAssets: Bool = false
    @Published var assetsDownloadState: DownloadTaskState?

    private var downloadTasks: [String: Task<Void, Never>] = [:]
    private var cancellables: Set<AnyCancellable> = []

    init() {
        webSession = webSessionStore.load()
        steamSession.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        steamSession.onChange = { [weak self] in
            guard let self else { return }
            self.clientCommunity = nil
            if self.steamSession.isSignedIn {
                Task { await self.syncNativeSubscriptionsCount() }
            } else {
                self.nativeSubscriptionsCount = nil
                self.nativeFavoritesCount = nil
                self.signOutWebSession()
            }
        }
        Task {
            await steamSession.restore()
            if steamSession.isSignedIn {
                await syncNativeSubscriptionsCount()
            }
            if let ws = webSession, ws.personaName == nil {
                if let name = try? await workshopService.fetchPersonaName(account: ws), ws.hasSameCredentials(as: webSession) {
                    let updated = ws.withPersonaName(name)
                    try? webSessionStore.save(updated)
                    webSession = updated
                }
            }
        }
    }

    // MARK: - Native Steam CM Subscriptions & Favorites Sync (Zero Web Login!)

    /// Syncs Subscriptions & Favorites counts directly over the already-signed-in Steam CM
    /// connection (`PublishedFile.GetUserFiles#1`) using the QR refresh token — no separate web
    /// login or cookie exchange required!
    func syncNativeSubscriptionsCount() async {
        guard let token = steamSession.token else { return }
        isSyncingWebSession = true
        webSyncError = nil
        defer { isSyncingWebSession = false }

        do {
            let client = try await steamSession.contentClient()
            defer { steamSession.release() }
            let subs = try await client.userFiles(
                steamID: token.steamID,
                appID: Self.wallpaperEngineAppID,
                type: "mysubscriptions",
                page: 1,
                perPage: 1
            )
            nativeSubscriptionsCount = subs.totalCount
            if let favs = try? await client.userFiles(
                steamID: token.steamID,
                appID: Self.wallpaperEngineAppID,
                type: "myfavorites",
                page: 1,
                perPage: 1
            ) {
                nativeFavoritesCount = favs.totalCount
            }
            AppLog.info("Synced Steam Workshop via native CM: \(subs.totalCount) subscriptions, \(nativeFavoritesCount ?? 0) favorites")
        } catch {
            webSyncError = "同步 Steam 订阅失败：\(error.localizedDescription)"
            AppLog.warn("Native CM subscriptions sync failed: \(error.localizedDescription)")
        }
    }

    @discardableResult func adoptWebSession(cookie: String, refresh: String?) -> Bool {
        guard let session = SteamWebSession(cookie: cookie, refresh: refresh), steamSession.token.map({ String($0.steamID) == session.steamID }) ?? true else { return false }
        do {
            try webSessionStore.save(session)
            webSession = session
            Task {
                if let name = try? await workshopService.fetchPersonaName(account: session), session.hasSameCredentials(as: webSession) {
                    let updated = session.withPersonaName(name)
                    try? webSessionStore.save(updated)
                    webSession = updated
                }
            }
            return true
        } catch {
            AppLog.warn("Failed to persist Steam Community web session: \(error.localizedDescription)")
            return false
        }
    }

    func signOutWebSession() {
        try? webSessionStore.remove()
        webSession = nil
        if source.isPersonal {
            source = .browse
        }
    }

    // MARK: - Workshop Browse / Search / Subscriptions

    func loadWorkshop(resetPage: Bool = true) {
        if resetPage { currentPage = 1; items = [] }
        browseGeneration += 1
        let ticket = browseGeneration
        let filters = filters
        isLoadingBrowse = true
        browseError = nil
        let targetPage = currentPage
        let currentSource = source
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let kind = kindFilter
        let sort = sortOrder
        let account = webSession

        Task {
            do {
                // Primary path for "我的订阅" & "我的收藏": Direct native Steam CM `PublishedFile.GetUserFiles#1`
                // using the user's QR sign-in token — zero web cookies or second sign-in required!
                if currentSource.isPersonal, let token = steamSession.token {
                    let client = try await steamSession.contentClient()
                    defer { steamSession.release() }
                    let listType = (currentSource == .favorites) ? "myfavorites" : "mysubscriptions"
                    var page = try await client.userFiles(
                        steamID: token.steamID,
                        appID: Self.wallpaperEngineAppID,
                        type: listType,
                        page: targetPage,
                        perPage: 30
                    )
                    guard ticket == self.browseGeneration else { return }
                    page = WorkshopService.matching(page, tags: filters.required.sorted(), excludedTags: filters.excluded.sorted())
                    if currentSource == .subscriptions {
                        nativeSubscriptionsCount = page.totalCount
                    } else if currentSource == .favorites {
                        nativeFavoritesCount = page.totalCount
                    }
                    // Apply optional local kind/search filter on the returned page
                    if kind != .all {
                        page.items = page.items.filter { $0.kind == kind || $0.tags.contains(where: { $0.caseInsensitiveCompare(kind.rawValue) == .orderedSame }) }
                    }
                    if !query.isEmpty {
                        let qLower = query.lowercased()
                        page.items = page.items.filter {
                            $0.title.lowercased().contains(qLower) || $0.id.contains(qLower) || $0.summary.lowercased().contains(qLower)
                        }
                    }
                    if resetPage { items = page.items } else { appendUnique(page.items) }
                    hasMorePages = page.page < page.totalPages
                    isLoadingBrowse = false
                    return
                }

                if currentSource.isPersonal && account == nil {
                    browseError = "请先在「Steam 账号」页扫码登录 Steam，即可直接同步你的创意工坊订阅与收藏列表。"
                    items = []
                    hasMorePages = false
                    isLoadingBrowse = false
                    return
                }
                let q = WorkshopQuery(
                    text: query,
                    kind: kind,
                    sort: sort,
                    tags: filters.required.sorted(),
                    excludedTags: filters.excluded.sorted(),
                    source: currentSource
                )
                let svc = workshopService
                let page = try await svc.page(for: q, page: targetPage, account: account) { collectionID in
                    try await svc.collectionItemIDs(id: collectionID)
                }
                guard ticket == self.browseGeneration else { return }
                if let accName = page.accountName, let acc = webSession, acc.personaName != accName {
                    let updated = acc.withPersonaName(accName)
                    try? webSessionStore.save(updated)
                    webSession = updated
                }
                if resetPage { items = page.items } else { appendUnique(page.items) }
                hasMorePages = page.page < page.totalPages
            } catch {
                guard ticket == self.browseGeneration else { return }
                browseError = error.localizedDescription
                AppLog.warn("Workshop load failed: \(error.localizedDescription)")
            }
            isLoadingBrowse = false
        }
    }

    func loadNextPage() {
        guard !isLoadingBrowse, hasMorePages else { return }
        currentPage += 1
        loadWorkshop(resetPage: false)
    }

    private func appendUnique(_ newItems: [WorkshopItem]) {
        let existing = Set(items.map(\.id))
        for item in newItems where !existing.contains(item.id) {
            items.append(item)
        }
    }

    // MARK: - Native Steam CDN Downloads (Direct via SteamNativeSession + SteamContentClient!)

    func downloadWorkshopItem(id rawID: String, title: String? = nil, library: WallpaperLibraryStore) {
        let cleaned = extractWorkshopID(from: rawID)
        guard let numericID = UInt64(cleaned), numericID > 0 else {
            activeDownloads[rawID] = DownloadTaskState(
                id: rawID, title: title ?? rawID, stage: "无效的创意工坊 ID",
                progress: 0, bytesReceived: 0, bytesTotal: 0, bytesPerSecond: 0,
                isFinished: false, errorMessage: "请输入纯数字 Workshop ID 或 Steam 创意工坊链接"
            )
            return
        }
        guard downloadTasks[cleaned] == nil else { return }

        let displayTitle = title ?? "Workshop #\(cleaned)"
        activeDownloads[cleaned] = DownloadTaskState(
            id: cleaned, title: displayTitle, stage: "正在连接 Steam CM...",
            progress: 0, bytesReceived: 0, bytesTotal: 0, bytesPerSecond: 0
        )

        let task = Task { [weak self] in
            guard let self else { return }
            let startDate = Date()
            var holdsClient = false
            let staging = WMPaths.libraryDir.appendingPathComponent("._staging_\(cleaned)_\(UUID().uuidString.prefix(8))", isDirectory: true)
            let dest = WMPaths.libraryDir.appendingPathComponent(cleaned, isDirectory: true)
            do {
                WMPaths.ensureDirectories()
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

                let client = try await self.steamSession.contentClient()
                holdsClient = true
                self.updateDownload(cleaned) { st in st.stage = "正在获取清单与密钥..." }

                let info = try await client.downloadWorkshopItem(
                    numericID,
                    of: Self.wallpaperEngineAppID,
                    into: staging
                ) { done, total in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let elapsed = max(Date().timeIntervalSince(startDate), 0.1)
                        self.updateDownload(cleaned) { st in
                            st.stage = "正在从 Steam CDN 下载..."
                            st.bytesReceived = Int64(clamping: done)
                            st.bytesTotal = Int64(clamping: total)
                            st.progress = total > 0 ? min(Double(done) / Double(total), 1.0) : 0
                            st.bytesPerSecond = Double(done) / elapsed
                        }
                    }
                }

                self.updateDownload(cleaned) { st in st.stage = "正在安装到壁纸库..." }
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.moveItem(at: staging, to: dest)

                // Ensure project.json has workshopid and title if missing
                self.stampProjectMetadata(in: dest, workshopID: cleaned, fallbackTitle: info.title.isEmpty ? displayTitle : info.title)

                self.updateDownload(cleaned) { st in
                    st.stage = "下载完成"
                    st.progress = 1.0
                    st.isFinished = true
                    st.errorMessage = nil
                }
                library.refreshLibrary()
                AppLog.info("Downloaded Workshop item \(cleaned) (\(info.title)) to \(dest.path)")
            } catch is CancellationError {
                self.activeDownloads.removeValue(forKey: cleaned)
            } catch {
                self.updateDownload(cleaned) { st in
                    st.stage = "下载失败"
                    st.errorMessage = error.localizedDescription
                }
                AppLog.error("Workshop download \(cleaned) failed: \(error.localizedDescription)")
            }
            if holdsClient { self.steamSession.release() }
            try? FileManager.default.removeItem(at: staging)
            self.downloadTasks.removeValue(forKey: cleaned)
        }
        downloadTasks[cleaned] = task
    }

    func cancelDownload(id: String) {
        downloadTasks[id]?.cancel()
        downloadTasks.removeValue(forKey: id)
        activeDownloads.removeValue(forKey: id)
    }

    func downloadSharedSceneAssets(library: WallpaperLibraryStore) {
        guard !isDownloadingAssets else { return }
        isDownloadingAssets = true
        let startDate = Date()
        assetsDownloadState = DownloadTaskState(
            id: "_scene_assets", title: "Wallpaper Engine 共享 Scene 资源包 (Depot 431961)",
            stage: "正在连接 Steam CM...", progress: 0, bytesReceived: 0, bytesTotal: 0, bytesPerSecond: 0
        )

        let task = Task { [weak self] in
            guard let self else { return }
            var holdsClient = false
            let staging = WMPaths.libraryDir.appendingPathComponent("._staging_assets_\(UUID().uuidString.prefix(8))", isDirectory: true)
            do {
                WMPaths.ensureDirectories()
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

                let client = try await self.steamSession.contentClient()
                holdsClient = true
                self.assetsDownloadState?.stage = "正在下载 Depot 431961..."

                _ = try await client.downloadDepot(
                    app: Self.wallpaperEngineAppID,
                    depot: Self.sceneAssetsDepotID,
                    into: staging
                ) { done, total in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        let elapsed = max(Date().timeIntervalSince(startDate), 0.1)
                        self.assetsDownloadState?.stage = "正在下载共享着色器与纹理资源..."
                        self.assetsDownloadState?.bytesReceived = Int64(clamping: done)
                        self.assetsDownloadState?.bytesTotal = Int64(clamping: total)
                        self.assetsDownloadState?.progress = total > 0 ? min(Double(done) / Double(total), 1.0) : 0
                        self.assetsDownloadState?.bytesPerSecond = Double(done) / elapsed
                    }
                }

                self.assetsDownloadState?.stage = "正在安装共享资源包..."
                let fm = FileManager.default
                let srcAssets = staging.appendingPathComponent("assets", isDirectory: true)
                let sourceToMove = fm.fileExists(atPath: srcAssets.path) ? srcAssets : staging
                if fm.fileExists(atPath: WMPaths.sharedAssetsDir.path) {
                    try fm.removeItem(at: WMPaths.sharedAssetsDir)
                }
                try fm.createDirectory(at: WMPaths.sharedAssetsRoot, withIntermediateDirectories: true)
                try fm.moveItem(at: sourceToMove, to: WMPaths.sharedAssetsDir)

                self.assetsDownloadState?.stage = "安装完成"
                self.assetsDownloadState?.progress = 1.0
                self.assetsDownloadState?.isFinished = true
                library.refreshLibrary()
                library.saveSettings(notifyReload: true)
                AppLog.info("Installed Wallpaper Engine shared scene assets (431961) to \(WMPaths.sharedAssetsDir.path)")
            } catch is CancellationError {
                self.assetsDownloadState = nil
            } catch {
                self.assetsDownloadState?.stage = "下载失败"
                self.assetsDownloadState?.errorMessage = error.localizedDescription
                AppLog.error("Shared scene assets download failed: \(error.localizedDescription)")
            }
            if holdsClient { self.steamSession.release() }
            try? FileManager.default.removeItem(at: staging)
            self.isDownloadingAssets = false
            self.downloadTasks.removeValue(forKey: "_scene_assets")
        }
        downloadTasks["_scene_assets"] = task
    }

    func cancelAssetsDownload() {
        downloadTasks["_scene_assets"]?.cancel()
        downloadTasks.removeValue(forKey: "_scene_assets")
        isDownloadingAssets = false
        assetsDownloadState = nil
    }

    private func updateDownload(_ id: String, _ mutate: (inout DownloadTaskState) -> Void) {
        if var st = activeDownloads[id] {
            mutate(&st)
            activeDownloads[id] = st
        }
    }

    private func extractWorkshopID(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.allSatisfy(\.isNumber) && !trimmed.isEmpty { return trimmed }
        if let url = URL(string: trimmed),
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let id = comps.queryItems?.first(where: { $0.name == "id" })?.value,
           id.allSatisfy(\.isNumber) {
            return id
        }
        let digits = trimmed.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { $0.count >= 6 }
        return digits.first ?? trimmed
    }

    private func stampProjectMetadata(in folder: URL, workshopID: String, fallbackTitle: String) {
        let projectURL = folder.appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: projectURL),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        var changed = false
        if json["workshopid"] == nil { json["workshopid"] = workshopID; changed = true }
        if (json["title"] as? String)?.isEmpty ?? true { json["title"] = fallbackTitle; changed = true }
        if changed, let out = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) {
            try? out.write(to: projectURL, options: [.atomic])
        }
    }
}

extension WorkshopCoordinator {
    var actionAccount: String? {
        steamSession.token.map { String($0.steamID) } ?? webSession?.steamID
    }

    func communityForClient(owner: String, refresh: Bool = false) async throws -> SteamWebSession {
        guard let token = steamSession.token, String(token.steamID) == owner else { throw SteamSignInRequired() }
        if !refresh, let cached = clientCommunity, cached.steamID == owner,
           let expiry = cached.expiresAt, expiry.timeIntervalSinceNow > 120 { return cached }
        let client = try await steamSession.contentClient()
        defer { steamSession.release() }
        guard steamSession.token == token else { throw SteamSignInRequired() }
        let session = try await client.communitySession(for: token)
        guard steamSession.token == token, session.steamID == owner else { throw SteamSignInRequired() }
        clientCommunity = session
        return session
    }

    func itemMembership(_ kind: SteamItemCommand, id: String, owner: String) async throws -> Bool {
        guard actionAccount == owner, SteamItemCommand.validID(id) != nil else { throw SteamSignInRequired() }
        if let token = steamSession.token {
            let client = try await steamSession.contentClient()
            defer { steamSession.release() }
            for index in 1...WorkshopService.maxPages {
                try Task.checkCancellation()
                guard actionAccount == owner else { throw SteamSignInRequired() }
                let page = try await client.userFiles(steamID: token.steamID, type: kind.list, page: index, perPage: 50)
                guard actionAccount == owner else { throw SteamSignInRequired() }
                if kind == .subscription { nativeSubscriptionsCount = page.totalCount }
                else { nativeFavoritesCount = page.totalCount }
                if page.items.contains(where: { $0.id == id }) { return true }
                if index >= page.totalPages { return false }
                if page.items.isEmpty { break }
            }
            throw WorkshopFailure(message: "未能读取完整的 Steam 列表")
        }
        guard let session = webSession, session.steamID == owner else { throw SteamSignInRequired() }
        if kind == .favorite { return try await workshopService.favoriteIDs(account: session).contains(id) }
        return try await workshopService.subscribedIDs(account: session).contains(id)
    }

    func changeMembership(_ kind: SteamItemCommand, enabled: Bool, id: String, owner: String) async throws {
        guard SteamItemCommand.validID(id) != nil, actionAccount == owner else { throw SteamSignInRequired() }
        // Use the same Community writes as the Mac app for both actions.
        // The native Subscribe RPC can acknowledge without the list changing.
        if let token = steamSession.token {
            let account = try await communityForClient(owner: owner)
            guard token == steamSession.token else { throw SteamSignInRequired() }
            do {
                try await workshopService.changeItem(kind, enabled: enabled, itemID: id, account: account)
            } catch is SteamSignInRequired {
                guard token == steamSession.token else { throw SteamSignInRequired() }
                let fresh = try await communityForClient(owner: owner, refresh: true)
                guard token == steamSession.token else { throw SteamSignInRequired() }
                try await workshopService.changeItem(kind, enabled: enabled, itemID: id, account: fresh)
            }
        } else {
            guard var account = webSession, account.steamID == owner else { throw SteamSignInRequired() }
            do {
                try await workshopService.changeItem(kind, enabled: enabled, itemID: id, account: account)
            } catch is SteamSignInRequired {
                guard account.refreshToken != nil else { throw SteamSignInRequired() }
                let fresh = try await workshopService.renew(account)
                guard actionAccount == owner, account.hasSameCredentials(as: webSession),
                      fresh.steamID == owner else { throw SteamSignInRequired() }
                try webSessionStore.save(fresh)
                webSession = fresh
                account = fresh
                try await workshopService.changeItem(kind, enabled: enabled, itemID: id, account: account)
            }
        }
        // Steam can acknowledge a write before its list endpoint catches up.
        // Retry the read only. Never retry an ambiguous network write.
        for delay in [250, 900, 1800] {
            try await Task.sleep(for: .milliseconds(delay))
            guard actionAccount == owner else { throw SteamSignInRequired() }
            if try await itemMembership(kind, id: id, owner: owner) == enabled {
                guard actionAccount == owner else { throw SteamSignInRequired() }
                if source.isPersonal { loadWorkshop(resetPage: true) }
                return
            }
        }
        throw WorkshopFailure(message: "Steam 列表暂未同步，请稍后刷新确认。")
    }
}

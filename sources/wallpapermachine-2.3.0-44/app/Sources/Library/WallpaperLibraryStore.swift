import Foundation
import Combine
import SwiftUI

@MainActor
final class WallpaperLibraryStore: ObservableObject {
    @Published var entries: [WallpaperEntry] = []
    @Published var favorites: Set<String> = []
    @Published var playlists: [WallpaperPlaylist] = []
    @Published var settings: WallpaperGlobalSettings = WallpaperGlobalSettings()
    @Published var hasSharedSceneAssets: Bool = false
    @Published var lastStatusBanner: String?

    init() {
        WMPaths.ensureDirectories()
        loadAll()
    }

    func loadAll() {
        loadSettings()
        loadFavorites()
        loadPlaylists()
        refreshLibrary()
    }

    func refreshLibrary() {
        WMPaths.ensureDirectories()
        hasSharedSceneAssets = WMPaths.hasSharedSceneAssets

        let fm = FileManager.default
        var found: [WallpaperEntry] = []

        if let items = try? fm.contentsOfDirectory(at: WMPaths.libraryDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in items {
                let name = url.lastPathComponent
                if name.hasPrefix("_") || name.hasPrefix(".") { continue }
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                if let entry = WallpaperProjectParser.loadEntry(at: url, isBuiltInDemo: false) {
                    found.append(entry)
                }
            }
        }

        // Also include built-in demo if present
        if let demoItems = try? fm.contentsOfDirectory(at: WMPaths.demoDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for url in demoItems {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { continue }
                if let entry = WallpaperProjectParser.loadEntry(at: url, isBuiltInDemo: true) {
                    found.append(entry)
                }
            }
        }

        found.sort { lhs, rhs in
            if lhs.isBuiltInDemo != rhs.isBuiltInDemo { return !lhs.isBuiltInDemo }
            return lhs.modifiedAt > rhs.modifiedAt
        }
        entries = found
    }

    func isInstalled(workshopID: String) -> Bool {
        entries.contains { $0.workshopID == workshopID || $0.id == workshopID }
    }

    func entry(forWorkshopID workshopID: String) -> WallpaperEntry? {
        entries.first { $0.workshopID == workshopID || $0.id == workshopID }
    }

    func isActive(_ entry: WallpaperEntry) -> Bool {
        !settings.activeWallpaperPath.isEmpty && settings.activeWallpaperPath == entry.folderURL.path
    }

    // MARK: - Favorites & Playlists

    func toggleFavorite(_ entry: WallpaperEntry) {
        if favorites.contains(entry.id) {
            favorites.remove(entry.id)
        } else {
            favorites.insert(entry.id)
        }
        saveFavorites()
    }

    func addPlaylist(name: String, wallpaperIDs: [String], shuffle: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlists.append(WallpaperPlaylist(name: trimmed, wallpaperIDs: wallpaperIDs, shuffle: shuffle))
        savePlaylists()
    }

    func updatePlaylist(_ playlist: WallpaperPlaylist) {
        if let idx = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists[idx] = playlist
            savePlaylists()
        }
    }

    func deletePlaylist(_ playlist: WallpaperPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        if settings.activePlaylistID == playlist.id.uuidString {
            settings.activePlaylistID = ""
            settings.playlistAutoRotate = false
            saveSettings()
        }
        savePlaylists()
    }

    func advancePlaylist(_ playlist: WallpaperPlaylist) {
        let valid = playlist.wallpaperIDs.compactMap { id in entries.first { $0.id == id } }
        guard !valid.isEmpty else { return }
        let next: WallpaperEntry
        if playlist.shuffle {
            let candidates = valid.filter { !isActive($0) }
            next = (candidates.isEmpty ? valid : candidates).randomElement() ?? valid[0]
        } else {
            if let curIdx = valid.firstIndex(where: { isActive($0) }) {
                next = valid[(curIdx + 1) % valid.count]
            } else {
                next = valid[0]
            }
        }
        apply(entry: next)
    }

    // MARK: - Per-Wallpaper User Properties

    func propertiesURL(for entry: WallpaperEntry) -> URL {
        let safe = entry.id.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_")
        return WMPaths.propertiesDir.appendingPathComponent("\(safe).json")
    }

    func loadPropertyOverrides(for entry: WallpaperEntry) -> [String: Any] {
        let url = propertiesURL(for: entry)
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    func savePropertyOverrides(_ overrides: [String: Any], for entry: WallpaperEntry, notifyActive: Bool = true) {
        WMPaths.ensureDirectories()
        let url = propertiesURL(for: entry)
        if overrides.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONSerialization.data(withJSONObject: overrides, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: [.atomic])
        }
        if notifyActive && isActive(entry) {
            settings.activePropertyOverridesPath = overrides.isEmpty ? "" : url.path
            saveSettings(notifyReload: true)
        }
    }

    func propertyOverridesJSONString(for entry: WallpaperEntry, overrides: [String: Any]) -> String? {
        guard !overrides.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: overrides, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return nil
        }
        return str
    }

    // MARK: - Apply & Delete & Import

    @Published private(set) var applyMessage: String?
    private(set) var applyEntryID: String?
    @Published private(set) var isApplying = false
    private var applyCheck: Task<Void, Never>?

    func clearApplyMessage() {
        applyCheck?.cancel()
        isApplying = false
        applyEntryID = nil
        applyMessage = nil
    }

    func apply(entry: WallpaperEntry, home: Bool? = nil, lock: Bool? = nil) {
        clearApplyMessage()
        applyEntryID = entry.id
        let previous = settings
        let request = UUID().uuidString
        guard FileManager.default.fileExists(atPath: entry.folderURL.path),
              entry.kind != .unknown,
              entry.kind == .scene || (!entry.entryFile.isEmpty && FileManager.default.fileExists(atPath: entry.entryFileURL.path)) else {
            applyMessage = "壁纸文件缺失或不支持此格式，请检查下载。"
            lastStatusBanner = applyMessage
            return
        }
        settings.enabled = true
        if let home { settings.showOnHomeScreen = home }
        if let lock { settings.showOnLockScreen = lock }
        settings.activeWallpaperPath = entry.folderURL.path
        settings.activeWallpaperName = entry.title
        settings.activeWallpaperType = entry.kind.rawValue
        settings.activeWallpaperFile = entry.entryFile
        let propURL = propertiesURL(for: entry)
        settings.activePropertyOverridesPath = FileManager.default.fileExists(atPath: propURL.path) ? propURL.path : ""
        if !settings.showOnHomeScreen && !settings.showOnLockScreen { settings.showOnHomeScreen = true }
        let target = settings.showOnHomeScreen ? (settings.showOnLockScreen ? "主屏幕和锁屏" : "主屏幕") : "锁屏"
        // Reapplying a healthy scene to another screen should keep its Retina
        // frame. A stale, failed or absent renderer still needs a full reload.
        let keepFrame = entry.kind == .scene && previous.activeWallpaperPath == settings.activeWallpaperPath
            && previous.activeWallpaperFile == settings.activeWallpaperFile && hasLiveScene(entry)
        guard saveSettings(notifyReload: !keepFrame, request: request) else {
            settings = previous
            applyMessage = "无法保存壁纸设置，请检查存储空间和偏好文件权限。"
            lastStatusBanner = applyMessage
            return
        }
        applyMessage = "正在应用到\(target)…"
        lastStatusBanner = applyMessage
        let expectedHome = settings.showOnHomeScreen
        let expectedLock = settings.showOnLockScreen
        isApplying = true
        applyCheck = Task { [weak self] in
            defer { if !Task.isCancelled { self?.isApplying = false } }
            for attempt in 0..<10 {
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled, let self, self.isActive(entry) else { return }
                let ack = NSDictionary(contentsOf: WMPaths.applyResultURL)
                if ack?["request"] as? String == request {
                    let homeReady = ack?["home"] as? Bool == true
                    let lockReady = ack?["lock"] as? Bool == true
                    if expectedHome && ack?["webLoading"] as? Bool == true {
                        if attempt < 9 { continue }
                        self.applyMessage = "系统已接收设置，网页仍在加载。请返回主屏幕查看。"
                    } else if (!expectedHome || homeReady) && (!expectedLock || lockReady) {
                        self.applyMessage = "已应用到\(target)。"
                    } else if attempt < 9 {
                        continue
                    } else {
                        let missing = [expectedHome && !homeReady ? "主屏幕" : nil, expectedLock && !lockReady ? "锁屏" : nil]
                            .compactMap { $0 }.joined(separator: "和")
                        self.applyMessage = "设置已保存，\(missing)显示层尚未就绪。请切到对应界面查看。"
                    }
                    self.lastStatusBanner = self.applyMessage
                    return
                }
            }
            guard !Task.isCancelled, let self else { return }
            self.applyMessage = "设置已保存，桌面未响应。请到设置中刷新壁纸。"
            self.lastStatusBanner = self.applyMessage
        }
    }

    private func hasLiveScene(_ entry: WallpaperEntry) -> Bool {
        guard let status = NSDictionary(contentsOfFile: "/tmp/wallpapermachined.state.plist"),
              let stamp = status["updatedAt"] as? Double,
              abs(Date().timeIntervalSince1970 - stamp) < 8,
              status["wallpaperPath"] as? String == entry.folderURL.path,
              status["stopReason"] as? Int == 0,
              (status["contextId"] as? UInt32 ?? 0) != 0,
              (status["framesPresented"] as? Int ?? 0) > 0 else { return false }
        return true
    }

    func delete(entry: WallpaperEntry) {
        guard !entry.isBuiltInDemo else { return }
        try? FileManager.default.removeItem(at: entry.folderURL)
        try? FileManager.default.removeItem(at: propertiesURL(for: entry))
        favorites.remove(entry.id)
        saveFavorites()
        if isActive(entry) {
            settings.activeWallpaperPath = ""
            settings.activeWallpaperName = ""
            settings.activeWallpaperType = ""
            settings.activeWallpaperFile = ""
            saveSettings(notifyReload: true)
        }
        refreshLibrary()
    }

    func importLocalVideo(from sourceURL: URL) throws -> WallpaperEntry {
        WMPaths.ensureDirectories()
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension.lowercased()
        let folderName = "local_\(Int(Date().timeIntervalSince1970))_\(baseName.prefix(24).replacingOccurrences(of: " ", with: "_"))"
        let destFolder = WMPaths.libraryDir.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: destFolder, withIntermediateDirectories: true)

        let videoFileName = "video.\(ext)"
        let destVideo = destFolder.appendingPathComponent(videoFileName)
        try FileManager.default.copyItem(at: sourceURL, to: destVideo)

        let project: [String: Any] = [
            "title": baseName,
            "type": "video",
            "file": videoFileName,
            "description": "Imported from local file on iPad"
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: project, options: [.prettyPrinted])
        try jsonData.write(to: destFolder.appendingPathComponent("project.json"), options: [.atomic])

        refreshLibrary()
        guard let entry = WallpaperProjectParser.loadEntry(at: destFolder) else {
            throw NSError(domain: "WMImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取导入的视频壁纸"])
        }
        return entry
    }

    // MARK: - Persistence & Darwin IPC

    func armSaverPreview() {
        // One lock cycle only. Never alter the user's persistent power policy.
        var dict = (NSDictionary(contentsOf: WMPaths.prefsURL) as? [String: Any]) ?? [:]
        dict["saverPreviewUntil"] = Date().addingTimeInterval(300).timeIntervalSince1970
        guard (dict as NSDictionary).write(to: WMPaths.prefsURL, atomically: true) else {
            lastStatusBanner = "未能保存试用设置"
            return
        }
        postDarwinNotification(WMPaths.prefsChangedNotification)
        lastStatusBanner = "请在 5 分钟内锁屏并点亮屏幕"
    }

    func loadSettings() {
        guard let dict = NSDictionary(contentsOf: WMPaths.prefsURL) as? [String: Any] else { return }
        var s = WallpaperGlobalSettings()
        if let v = dict["saverMode"] as? Int { s.saverMode = v }
        if let v = dict["saverChargingOnly"] as? Bool { s.saverChargingOnly = v }
        if let v = dict["saverDelay"] as? Int { s.saverDelay = v }
        if let v = dict["saverMinutes"] as? Int { s.saverMinutes = v }
        if let v = dict["saverNight"] as? Bool { s.saverNight = v }
        if let v = dict["enabled"] as? Bool { s.enabled = v }
        if let v = dict["showOnHomeScreen"] as? Bool { s.showOnHomeScreen = v }
        if let v = dict["showOnLockScreen"] as? Bool { s.showOnLockScreen = v }
        if let v = dict["activeWallpaperPath"] as? String { s.activeWallpaperPath = v }
        if let v = dict["activeWallpaperName"] as? String { s.activeWallpaperName = v }
        if let v = dict["activeWallpaperType"] as? String { s.activeWallpaperType = v }
        if let v = dict["activeWallpaperFile"] as? String { s.activeWallpaperFile = v }
        if let v = dict["activePropertyOverridesPath"] as? String { s.activePropertyOverridesPath = v }
        if let v = dict["fillMode"] as? String, let mode = WallpaperFillMode(rawValue: v) { s.fillMode = mode }
        if let v = dict["targetFPS"] as? Int { s.targetFPS = v }
        if let v = dict["effectQuality"] as? Int, (0...2).contains(v) { s.effectQuality = v }
        if let v = dict["renderScale"] as? Double { s.renderScale = v }
        if let v = (dict["muted"] ?? dict["muteAudio"] ?? dict["Muted"]) as? Bool { s.muted = v }
        if let v = dict["volume"] as? Double { s.volume = v.isFinite ? min(1, max(0, v)) : 0 }
        if let v = dict["pauseWhenAppOpen"] as? Bool { s.pauseWhenAppOpen = v }
        if let v = dict["pauseDuringVirtualMac"] as? Bool { s.pauseDuringVirtualMac = v }
        if let v = dict["pauseDuringGameMode"] as? Bool { s.pauseDuringGameMode = v }
        if let v = dict["pauseInLowPowerMode"] as? Bool { s.pauseInLowPowerMode = v }
        if let v = dict["activePlaylistID"] as? String { s.activePlaylistID = v }
        if let v = dict["playlistAutoRotate"] as? Bool { s.playlistAutoRotate = v }
        if let v = dict["playlistIntervalMinutes"] as? Int { s.playlistIntervalMinutes = v }
        if settings != s { settings = s }
    }

    @discardableResult
    func saveSettings(notifyReload: Bool = false, request: String? = nil, cancelSaverPreview: Bool = false) -> Bool {
        var dict = (NSDictionary(contentsOf: WMPaths.prefsURL) as? [String: Any]) ?? [:]
        if cancelSaverPreview { dict.removeValue(forKey: "saverPreviewUntil") }
        dict["saverMode"] = settings.saverMode
        dict["saverChargingOnly"] = settings.saverChargingOnly
        dict["saverDelay"] = settings.saverDelay
        dict["saverMinutes"] = settings.saverMinutes
        dict["saverNight"] = settings.saverNight
        dict["enabled"] = settings.enabled
        dict["showOnHomeScreen"] = settings.showOnHomeScreen
        dict["showOnLockScreen"] = settings.showOnLockScreen
        dict["activeWallpaperPath"] = settings.activeWallpaperPath
        dict["activeWallpaperName"] = settings.activeWallpaperName
        dict["activeWallpaperType"] = settings.activeWallpaperType
        dict["activeWallpaperFile"] = settings.activeWallpaperFile
        dict["activePropertyOverridesPath"] = settings.activePropertyOverridesPath
        dict["sharedAssetsPath"] = WMPaths.hasSharedSceneAssets ? WMPaths.sharedAssetsDir.path : ""
        dict["shaderCachePath"] = WMPaths.shaderCacheDir.path
        dict["fillMode"] = settings.fillMode.rawValue
        dict["targetFPS"] = settings.targetFPS
        dict["renderScale"] = settings.renderScale
        dict["effectQuality"] = settings.effectQuality
        dict["muted"] = settings.muted
        dict["volume"] = settings.volume
        dict["pauseWhenAppOpen"] = settings.pauseWhenAppOpen
        dict["pauseDuringVirtualMac"] = settings.pauseDuringVirtualMac
        dict["pauseDuringGameMode"] = settings.pauseDuringGameMode
        dict["pauseInLowPowerMode"] = settings.pauseInLowPowerMode
        dict["activePlaylistID"] = settings.activePlaylistID
        dict["playlistAutoRotate"] = settings.playlistAutoRotate
        dict["playlistIntervalMinutes"] = settings.playlistIntervalMinutes
        // Back-compat keys for WallpaperMachineSettings.bundle
        dict["activeWallpaper"] = (settings.activeWallpaperPath as NSString).lastPathComponent
        dict["muteAudio"] = settings.muted

        if let request { dict["applyRequest"] = request }
        guard (dict as NSDictionary).write(to: WMPaths.prefsURL, atomically: true) else { return false }
        // Both listeners handle scene.reload. Sending both events used to start
        // the new scene twice and tear down its first rendering context.
        postDarwinNotification(notifyReload ? WMPaths.sceneReloadNotification : WMPaths.prefsChangedNotification)
        return true
    }

    func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }

    private func loadFavorites() {
        if let data = try? Data(contentsOf: WMPaths.favoritesURL),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            favorites = Set(list)
        }
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(Array(favorites).sorted()) {
            try? data.write(to: WMPaths.favoritesURL, options: [.atomic])
        }
    }

    private func loadPlaylists() {
        if let data = try? Data(contentsOf: WMPaths.playlistsURL),
           let list = try? JSONDecoder().decode([WallpaperPlaylist].self, from: data) {
            playlists = list
        }
    }

    private func savePlaylists() {
        if let data = try? JSONEncoder().encode(playlists) {
            try? data.write(to: WMPaths.playlistsURL, options: [.atomic])
        }
    }
}

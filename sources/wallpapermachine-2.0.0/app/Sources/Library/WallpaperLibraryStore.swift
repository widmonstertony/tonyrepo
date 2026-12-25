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

    func addPlaylist(name: String, wallpaperIDs: [String]) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlists.append(WallpaperPlaylist(name: trimmed, wallpaperIDs: wallpaperIDs))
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

    func savePropertyOverrides(_ overrides: [String: Any], for entry: WallpaperEntry) {
        WMPaths.ensureDirectories()
        let url = propertiesURL(for: entry)
        if overrides.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONSerialization.data(withJSONObject: overrides, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: [.atomic])
        }
        if isActive(entry) {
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

    func apply(entry: WallpaperEntry, home: Bool? = nil, lock: Bool? = nil) {
        settings.enabled = true
        if let home { settings.showOnHomeScreen = home }
        if let lock { settings.showOnLockScreen = lock }
        settings.activeWallpaperPath = entry.folderURL.path
        settings.activeWallpaperName = entry.title
        settings.activeWallpaperType = entry.kind.rawValue
        settings.activeWallpaperFile = entry.entryFile
        let propURL = propertiesURL(for: entry)
        settings.activePropertyOverridesPath = FileManager.default.fileExists(atPath: propURL.path) ? propURL.path : ""
        saveSettings(notifyReload: true)
        lastStatusBanner = "已应用「\(entry.title)」到桌面"
        AppLog.info("Applied wallpaper: \(entry.title) (\(entry.kind.rawValue)) at \(entry.folderURL.path)")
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

    func loadSettings() {
        guard let dict = NSDictionary(contentsOf: WMPaths.prefsURL) as? [String: Any] else { return }
        var s = WallpaperGlobalSettings()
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
        if let v = dict["renderScale"] as? Double { s.renderScale = v }
        if let v = dict["muted"] as? Bool { s.muted = v }
        if let v = dict["volume"] as? Double { s.volume = v }
        if let v = dict["pauseWhenAppOpen"] as? Bool { s.pauseWhenAppOpen = v }
        if let v = dict["pauseDuringVirtualMac"] as? Bool { s.pauseDuringVirtualMac = v }
        if let v = dict["pauseDuringGameMode"] as? Bool { s.pauseDuringGameMode = v }
        if let v = dict["pauseInLowPowerMode"] as? Bool { s.pauseInLowPowerMode = v }
        if let v = dict["activePlaylistID"] as? String { s.activePlaylistID = v }
        if let v = dict["playlistAutoRotate"] as? Bool { s.playlistAutoRotate = v }
        if let v = dict["playlistIntervalMinutes"] as? Int { s.playlistIntervalMinutes = v }
        settings = s
    }

    func saveSettings(notifyReload: Bool = false) {
        var dict = (NSDictionary(contentsOf: WMPaths.prefsURL) as? [String: Any]) ?? [:]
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

        (dict as NSDictionary).write(to: WMPaths.prefsURL, atomically: true)
        postDarwinNotification(WMPaths.prefsChangedNotification)
        if notifyReload {
            postDarwinNotification(WMPaths.sceneReloadNotification)
        }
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

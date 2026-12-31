import Foundation
import SwiftUI

enum WMPaths {
    static let libraryDir = URL(fileURLWithPath: "/var/mobile/Media/WallpaperMachine", isDirectory: true)
    static let sharedAssetsRoot = libraryDir.appendingPathComponent("_shared_assets", isDirectory: true)
    static let sharedAssetsDir = sharedAssetsRoot.appendingPathComponent("assets", isDirectory: true)
    static let propertiesDir = libraryDir.appendingPathComponent("_properties", isDirectory: true)
    static let shaderCacheDir = libraryDir.appendingPathComponent("_shader_cache", isDirectory: true)
    static let demoDir = URL(fileURLWithPath: "/var/jb/Library/Application Support/WallpaperMachine/Demo", isDirectory: true)
    static let prefsURL = URL(fileURLWithPath: "/var/mobile/Library/Preferences/com.tony.wallpapermachine.plist")
    static let applyResultURL = libraryDir.appendingPathComponent("_apply_result.plist")
    static let playlistsURL = libraryDir.appendingPathComponent("_playlists.json")
    static let favoritesURL = libraryDir.appendingPathComponent("_favorites.json")
    static let prefsChangedNotification = "com.tony.wallpapermachine/preferences.changed"
    static let sceneReloadNotification = "com.tony.wallpapermachine/scene.reload"

    static func ensureDirectories() {
        let fm = FileManager.default
        for d in [libraryDir, sharedAssetsRoot, propertiesDir, shaderCacheDir] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
    }

    static var hasSharedSceneAssets: Bool {
        let fm = FileManager.default
        let candidates = [
            sharedAssetsDir.appendingPathComponent("shaders"),
            sharedAssetsDir.appendingPathComponent("effects"),
            sharedAssetsDir.appendingPathComponent("materials")
        ]
        return candidates.contains { fm.fileExists(atPath: $0.path) }
    }
}

enum WallpaperKind: String, Codable, CaseIterable, Identifiable {
    case scene
    case video
    case web
    case unknown

    var id: String { rawValue }

    var label: String {
        switch self {
        case .scene: return "场景"
        case .video: return "视频"
        case .web: return "网页"
        case .unknown: return "未知"
        }
    }

    var systemImage: String {
        switch self {
        case .scene: return "sparkles"
        case .video: return "film"
        case .web: return "globe"
        case .unknown: return "photo"
        }
    }

    var badgeColor: Color {
        switch self {
        case .scene: return .purple
        case .video: return .blue
        case .web: return .teal
        case .unknown: return .gray
        }
    }
}

struct WallpaperPropertyOption: Identifiable, Hashable {
    var id: String { value }
    let label: String
    let value: String
}

enum WallpaperPropertyKind: Equatable {
    case slider(min: Double, max: Double, step: Double, defaultValue: Double)
    case bool(defaultValue: Bool)
    case color(defaultValue: String)
    case combo(options: [WallpaperPropertyOption], defaultValue: String)
    case textInput(defaultValue: String)
    case header
}

struct WallpaperPropertyDef: Identifiable, Equatable {
    let key: String
    let text: String
    let order: Int
    let kind: WallpaperPropertyKind

    var id: String { key }
}

struct WallpaperEntry: Identifiable, Equatable {
    let id: String
    let folderURL: URL
    let title: String
    let kind: WallpaperKind
    let entryFile: String
    let previewURL: URL?
    let descriptionText: String
    let tags: [String]
    let filterTags: Set<String>
    let workshopID: String?
    let isBuiltInDemo: Bool
    let modifiedAt: Date
    let properties: [WallpaperPropertyDef]

    var entryFileURL: URL {
        folderURL.appendingPathComponent(entryFile)
    }

    var folderName: String {
        folderURL.lastPathComponent
    }
}

struct WallpaperPlaylist: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var wallpaperIDs: [String]
    var shuffle: Bool = false
    var intervalMinutes: Int = 30
}

enum WallpaperFillMode: String, CaseIterable, Identifiable {
    case cover
    case contain
    case stretch

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cover: return "铺满屏幕"
        case .contain: return "完整显示"
        case .stretch: return "拉伸填满"
        }
    }
}

struct WallpaperGlobalSettings: Equatable {
    var saverMode = 0
    var saverChargingOnly = true
    var saverDelay = 15
    var saverMinutes = 30
    var saverNight = true
    var enabled: Bool = true
    var showOnHomeScreen: Bool = true
    var showOnLockScreen: Bool = true
    var activeWallpaperPath: String = ""
    var activeWallpaperName: String = ""
    var activeWallpaperType: String = ""
    var activeWallpaperFile: String = ""
    var activePropertyOverridesPath: String = ""
    var fillMode: WallpaperFillMode = .cover
    var targetFPS: Int = 60
    var renderScale: Double = 1.0
    var effectQuality: Int = 0
    var muted: Bool = true
    var volume: Double = 0.20
    var pauseWhenAppOpen: Bool = true
    var pauseDuringVirtualMac: Bool = true
    var pauseDuringGameMode: Bool = true
    var pauseInLowPowerMode: Bool = true
    var activePlaylistID: String = ""
    var playlistAutoRotate: Bool = false
    var playlistIntervalMinutes: Int = 30
}

// MARK: - project.json Parser

enum WallpaperProjectParser {
    static func loadEntry(at folder: URL, isBuiltInDemo: Bool = false) -> WallpaperEntry? {
        let fm = FileManager.default
        let projectURL = folder.appendingPathComponent("project.json")
        let attrs = try? fm.attributesOfItem(atPath: folder.path)
        let modifiedAt = (attrs?[.modificationDate] as? Date) ?? Date.distantPast

        var title = folder.lastPathComponent
        var kind: WallpaperKind = .unknown
        var entryFile = ""
        var previewFile = ""
        var descriptionText = ""
        var tags: [String] = []
        var filterTags = Set<String>()
        var workshopID: String?
        var properties: [WallpaperPropertyDef] = []

        if let data = try? Data(contentsOf: projectURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let t = root["title"] as? String, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = t.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let typeStr = root["type"] as? String {
                switch typeStr.lowercased() {
                case "scene": kind = .scene
                case "video": kind = .video
                case "web": kind = .web
                default: kind = .unknown
                }
            }
            entryFile = (root["file"] as? String) ?? ""
            previewFile = (root["preview"] as? String) ?? ""
            descriptionText = (root["description"] as? String) ?? ""
            filterTags.insert(root["contentrating"] as? String ?? "Everyone")
            if root["approved"] as? Bool == true { filterTags.insert("Approved") }
            if root["audiosponsive"] as? Bool == true || root["audioresponsive"] as? Bool == true { filterTags.insert("Audio responsive") }
            if let rawTags = root["tags"] as? [String] {
                tags = rawTags
            }
            if let wid = root["workshopid"] as? String, !wid.isEmpty {
                workshopID = wid
            } else if let widNum = root["workshopid"] as? NSNumber {
                workshopID = widNum.stringValue
            }

            if let general = root["general"] as? [String: Any],
               let rawProps = general["properties"] as? [String: Any] {
                properties = parseProperties(rawProps)
            }
        }

        // Auto-detect entry file if project.json omitted it
        if entryFile.isEmpty {
            if let items = try? fm.contentsOfDirectory(atPath: folder.path) {
                for cand in items.sorted() {
                    let lower = cand.lowercased()
                    if lower == "scene.pkg" || lower == "scene.json" {
                        entryFile = cand; if kind == .unknown { kind = .scene }; break
                    } else if lower == "index.html" {
                        entryFile = cand; if kind == .unknown { kind = .web }; break
                    } else if lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".webm") || lower.hasSuffix(".m4v") {
                        entryFile = cand; if kind == .unknown { kind = .video }; break
                    }
                }
            }
        }

        if kind == .unknown && !entryFile.isEmpty {
            let ext = (entryFile as NSString).pathExtension.lowercased()
            if ext == "pkg" || ext == "json" { kind = .scene }
            else if ext == "html" || ext == "htm" { kind = .web }
            else if ["mp4", "mov", "m4v", "webm", "mkv"].contains(ext) { kind = .video }
        }

        guard !entryFile.isEmpty || kind != .unknown else { return nil }

        // Find preview image
        var previewURL: URL?
        if !previewFile.isEmpty {
            let candidate = folder.appendingPathComponent(previewFile)
            if fm.fileExists(atPath: candidate.path) { previewURL = candidate }
        }
        if previewURL == nil {
            for fallback in ["preview.jpg", "preview.png", "preview.gif", "preview.jpeg", "preview.webp"] {
                let candidate = folder.appendingPathComponent(fallback)
                if fm.fileExists(atPath: candidate.path) { previewURL = candidate; break }
            }
        }

        let id = isBuiltInDemo ? "demo:\(folder.lastPathComponent)" : folder.lastPathComponent
        if workshopID == nil && folder.lastPathComponent.allSatisfy(\.isNumber) && folder.lastPathComponent.count >= 6 {
            workshopID = folder.lastPathComponent
        }

        return WallpaperEntry(
            id: id,
            folderURL: folder,
            title: title,
            kind: kind,
            entryFile: entryFile,
            previewURL: previewURL,
            descriptionText: descriptionText,
            tags: tags,
            filterTags: filterTags,
            workshopID: workshopID,
            isBuiltInDemo: isBuiltInDemo,
            modifiedAt: modifiedAt,
            properties: properties
        )
    }

    private static func parseProperties(_ dict: [String: Any]) -> [WallpaperPropertyDef] {
        var defs: [WallpaperPropertyDef] = []
        for (key, rawVal) in dict {
            guard let info = rawVal as? [String: Any] else { continue }
            let type = ((info["type"] as? String) ?? "").lowercased()
            let rawText = (info["text"] as? String) ?? key
            let text = stripHTML(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
            let order = (info["order"] as? Int) ?? (info["index"] as? Int) ?? 1000

            switch type {
            case "slider":
                let minV = (info["min"] as? NSNumber)?.doubleValue ?? 0
                let maxV = (info["max"] as? NSNumber)?.doubleValue ?? 100
                let stepV = (info["step"] as? NSNumber)?.doubleValue ?? ((maxV - minV) <= 5 ? 0.05 : 1.0)
                let defV = (info["value"] as? NSNumber)?.doubleValue ?? minV
                defs.append(WallpaperPropertyDef(key: key, text: text.isEmpty ? key : text, order: order,
                                                 kind: .slider(min: minV, max: maxV, step: max(stepV, 0.001), defaultValue: defV)))
            case "bool":
                let defV = (info["value"] as? Bool) ?? ((info["value"] as? NSNumber)?.boolValue ?? false)
                defs.append(WallpaperPropertyDef(key: key, text: text.isEmpty ? key : text, order: order,
                                                 kind: .bool(defaultValue: defV)))
            case "color":
                let defV = (info["value"] as? String) ?? "1 1 1"
                defs.append(WallpaperPropertyDef(key: key, text: text.isEmpty ? key : text, order: order,
                                                 kind: .color(defaultValue: defV)))
            case "combo":
                var options: [WallpaperPropertyOption] = []
                if let rawOpts = info["options"] as? [[String: Any]] {
                    for opt in rawOpts {
                        let lbl = (opt["label"] as? String) ?? ""
                        let val: String
                        if let s = opt["value"] as? String { val = s }
                        else if let n = opt["value"] as? NSNumber { val = n.stringValue }
                        else { continue }
                        options.append(WallpaperPropertyOption(label: lbl.isEmpty ? val : lbl, value: val))
                    }
                }
                let defV: String
                if let s = info["value"] as? String { defV = s }
                else if let n = info["value"] as? NSNumber { defV = n.stringValue }
                else { defV = options.first?.value ?? "" }
                defs.append(WallpaperPropertyDef(key: key, text: text.isEmpty ? key : text, order: order,
                                                 kind: .combo(options: options, defaultValue: defV)))
            case "textinput":
                let defV = (info["value"] as? String) ?? ""
                defs.append(WallpaperPropertyDef(key: key, text: text.isEmpty ? key : text, order: order,
                                                 kind: .textInput(defaultValue: defV)))
            case "text":
                defs.append(WallpaperPropertyDef(key: key, text: text, order: order, kind: .header))
            default:
                continue
            }
        }
        return defs.sorted { ($0.order, $0.key) < ($1.order, $1.key) }
    }

    private static func stripHTML(_ input: String) -> String {
        input.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }
}

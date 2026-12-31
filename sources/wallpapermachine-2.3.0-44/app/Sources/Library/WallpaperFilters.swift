import Foundation

// Keep the exact Steam tags used by the Mac WorkshopFilterCatalog. Only labels are translated.
struct WallpaperFilters: Equatable {
    struct Group: Identifiable {
        let id: String
        let tags: [String]
        init(_ name: String, _ entries: [String]) { id = name; tags = entries }
    }
    static let features = ["Approved", "Audio responsive", "Customizable"]
    static let libraryFeatures = ["Favorite", "Active", "Update"] + features
    static let genres = ["Abstract","Animal","Anime","Cartoon","CGI","Cyberpunk","Fantasy","Game","Girls",
                         "Guys","Landscape","Medieval","Memes","MMD","Music","Nature","Pixel art","Relaxing",
                         "Retro","Sci-Fi","Sports","Technology","Television","Vehicle","Unspecified"]
    static let types = ["Scene", "Video", "Web"]
    static let ratings = ["Everyone", "Questionable", "Mature"]
    static let resolutions = [
        Group("宽屏", ["Standard Definition","1280 x 720","1366 x 768","1920 x 1080","2560 x 1440","3840 x 2160"]),
        Group("超宽屏", ["Ultrawide Standard Definition","Ultrawide 2560 x 1080","Ultrawide 3440 x 1440"]),
        Group("双屏", ["Dual Standard Definition","Dual 3840 x 1080","Dual 5120 x 1440","Dual 7680 x 2160"]),
        Group("三屏", ["Triple Standard Definition","Triple 4096 x 768","Triple 5760 x 1080","Triple 7680 x 1440","Triple 11520 x 2160"]),
        Group("竖屏与手机", ["Portrait Standard Definition","Portrait 720 x 1280","Portrait 1080 x 1920","Portrait 1440 x 2560","Portrait 2160 x 3840"]),
        Group("其他分辨率", ["Other resolution","Dynamic resolution"])
    ]
    static let labels = [
        "Favorite":"收藏","Active":"正在使用","Update":"有可用更新","Approved":"官方精选",
        "Audio responsive":"音频响应","Customizable":"可自定义","Scene":"场景","Video":"视频","Web":"网页",
        "Application":"应用程序（iPad 不支持）","Wallpaper":"壁纸","Preset":"预设","Asset":"素材",
        "Everyone":"全年龄 (G)","Questionable":"青少年 (PG-13)","Mature":"成人 (R-18)",
        "Other resolution":"其他分辨率","Dynamic resolution":"动态分辨率",
        "Abstract":"抽象","Animal":"动物","Anime":"动漫","Cartoon":"卡通","CGI":"CGI","Cyberpunk":"赛博朋克",
        "Fantasy":"奇幻","Game":"游戏","Girls":"女性","Guys":"男性","Landscape":"风景","Medieval":"中世纪",
        "Memes":"梗图","MMD":"MMD","Music":"音乐","Nature":"自然","Pixel art":"像素艺术","Relaxing":"放松",
        "Retro":"复古","Sci-Fi":"科幻","Sports":"体育","Technology":"科技","Television":"电视","Vehicle":"载具","Unspecified":"未分类"
    ]
    static func label(_ tag: String) -> String {
        if let label = labels[tag] { return label }
        if tag.hasSuffix("Standard Definition") { return "标清" }
        return String(tag.drop(while: { !$0.isNumber }))
    }
    static let workshopDefaults: Set<String> = ["Application","Asset","Questionable","Mature","Unspecified"]
    let local: Bool
    var required = Set<String>()
    var excluded: Set<String>
    var hideInstalled = false
    init(local: Bool) {
        self.local = local
        // Keep all already installed files visible on first launch.
        excluded = local ? [] : Self.workshopDefaults
    }
    var count: Int {
        let defaults = Self(local: local).excluded
        return required.union(excluded.symmetricDifference(defaults)).count + (hideInstalled ? 1 : 0)
    }
    var groups: [Group] {
        var groups = [Group("类型", Self.types + (local ? [] : ["Application"]))]
        if !local { groups.append(Group("分类", ["Wallpaper","Preset","Asset"])) }
        groups.append(Group("年龄分级",Self.ratings))
        if !local { groups += Self.resolutions }
        return groups
    }
    mutating func set(_ tag: String, _ mode: Int) {
        excluded.remove(tag)
        required.remove(tag)
        if mode == 1 { required.insert(tag) }
        if mode == -1 { excluded.insert(tag) }
    }
    func matches(_ tags: Set<String>) -> Bool {
        let normalized = Set(tags.map { $0.lowercased() })
        return required.allSatisfy { normalized.contains($0.lowercased()) } &&
            excluded.allSatisfy { !normalized.contains($0.lowercased()) }
    }
}

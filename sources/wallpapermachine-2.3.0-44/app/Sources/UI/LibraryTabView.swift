import SwiftUI
import UniformTypeIdentifiers

struct LibraryTabView: View {
    @ObservedObject var library: WallpaperLibraryStore
    let openWorkshop: () -> Void
    @State private var searchText = ""
    @State private var filters = WallpaperFilters(local: true)
    @State private var showFilters = false
    @State private var updates = Set<String>()
    @State private var checkingUpdates = false
    @State private var updateError = false
    @State private var filterMode: FilterMode = .all
    @State private var viewStyle: ViewStyle = .grid
    @State private var selectedEntry: WallpaperEntry?
    @State private var showImporter = false
    @State private var importError: String?

    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部"
        case scene = "场景"
        case video = "视频"
        case web = "网页"
        case favorites = "收藏"
        var id: String { rawValue }
    }

    enum ViewStyle: String, CaseIterable {
        case grid = "网格"
        case carousel = "大图浏览"
    }

    private var filteredEntries: [WallpaperEntry] {
        library.entries.filter { entry in
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let match = entry.title.lowercased().contains(q)
                    || entry.id.lowercased().contains(q)
                    || entry.tags.contains { $0.lowercased().contains(q) }
                if !match { return false }
            }
            if filters.count > 0 {
                var tags = entry.filterTags.union(entry.tags)
                tags.insert(entry.kind.rawValue)
                if entry.filterTags.isEmpty { tags.insert("Everyone") }
                if !entry.properties.isEmpty { tags.insert("Customizable") }
                if library.favorites.contains(entry.id) { tags.insert("Favorite") }
                if library.isActive(entry) { tags.insert("Active") }
                if updates.contains(entry.id) { tags.insert("Update") }
                if !WallpaperFilters.genres.contains(where: { genre in entry.tags.contains { $0.caseInsensitiveCompare(genre) == .orderedSame } }) {
                    tags.insert("Unspecified")
                }
                if !filters.matches(tags) { return false }
            }
            switch filterMode {
            case .all: return true
            case .scene: return entry.kind == .scene
            case .video: return entry.kind == .video
            case .web: return entry.kind == .web
            case .favorites: return library.favorites.contains(entry.id)
            }
        }
    }

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize
    private var columns: [GridItem] {
        let minimum: CGFloat = typeSize.isAccessibilitySize ? 300 : (sizeClass == .compact ? 138 : 218)
        return [GridItem(.adaptive(minimum: minimum), spacing: 14, alignment: .top)]
    }

    private var filtered: Bool { !searchText.isEmpty || filters.count > 0 || filterMode != .all }

    private func resetFilters() {
        searchText = ""
        filterMode = .all
        filters = WallpaperFilters(local: true)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(FilterMode.allCases) { mode in
                    Button {
                        filterMode = mode
                    } label: {
                        Text(mode.rawValue)
                            .font(.subheadline.weight(filterMode == mode ? .bold : .medium))
                            .foregroundStyle(filterMode == mode ? Color.primary : Color.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .overlay(alignment: .bottom) {
                                if filterMode == mode {
                                    Capsule().fill(Color.wallpaperAccent).frame(width: 22, height: 3)
                                }
                            }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(filterMode == mode ? .isSelected : [])
                    .accessibilityIdentifier("library.filter." + mode.rawValue)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var emptyLibrary: some View {
        VStack(spacing: 12) {
            Image(systemName: filtered ? "magnifyingglass" : "photo.stack")
                .font(.system(size: 38)).foregroundStyle(.secondary)
            Text(filtered ? "没有找到壁纸" : "添加第一张壁纸").font(.headline)
            if filtered {
                Text("试试其他关键词，或清除当前筛选。").foregroundStyle(.secondary)
                Button("清除搜索和筛选", action: resetFilters).buttonStyle(.borderedProminent)
            } else {
                Button("浏览创意工坊", action: openWorkshop).buttonStyle(WallpaperActionStyle())
                Button("导入本地视频") { showImporter = true }.buttonStyle(WallpaperActionStyle(prominent: false))
            }
        }.multilineTextAlignment(.center).frame(maxWidth: 360).padding(.vertical, 38)
    }

    private func libraryGrid(_ entries: [WallpaperEntry]) -> some View {
        ScrollView {
            VStack(spacing: 14) {
                if !filtered && vertical != .compact,
                   let current = library.entries.first(where: library.isActive) {
                    CurrentWallpaper(entry: current, settings: library.settings) {
                        selectedEntry = current
                    } toggle: {
                        library.settings.enabled.toggle()
                        if !library.saveSettings(notifyReload: true) {
                            library.settings.enabled.toggle()
                            library.lastStatusBanner = "无法保存播放设置"
                        }
                    }
                }
                if !library.entries.isEmpty {
                    VStack(spacing: 0) {
                        HStack {
                            Text(filtered ? "筛选结果" : "我的壁纸").font(.title3.bold())
                            Text("\(entries.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            Spacer()
                            if filtered {
                                Button("清除", action: resetFilters).frame(minWidth: 44, minHeight: 44)
                            } else {
                                Button(action: openWorkshop) {
                                    Label("找壁纸", systemImage: "sparkles").font(.subheadline.weight(.medium))
                                        .frame(minHeight: 44)
                                }
                            }
                        }
                        categoryBar
                    }
                }
                if entries.isEmpty { emptyLibrary }
                else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(entries) { entry in
                            LibraryCardView(entry: entry, library: library) { selectedEntry = entry }
                        }
                    }
                }
            }
            .padding(.horizontal, sizeClass == .compact ? 16 : 24)
            .padding(.top, 10).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { library.refreshLibrary() }
    }

    var body: some View {
        let entries = filteredEntries
        NavigationStack {
            Group {
                if viewStyle == .carousel && !entries.isEmpty {
                    VStack(spacing: 8) {
                        categoryBar.padding(.horizontal)
                        TabView {
                            ForEach(entries) { entry in
                                CarouselCardView(entry: entry, library: library) { selectedEntry = entry }
                                    .padding(.horizontal).padding(.bottom, 36)
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .automatic))
                        .indexViewStyle(.page(backgroundDisplayMode: .always))
                    }
                } else {
                    libraryGrid(entries)
                }
            }
            .navigationTitle("壁纸库")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索名称、标签或工坊编号")
            .sheet(isPresented: $showFilters) {
                WallpaperFilterSheet(draft: filters) { value in
                    filterMode = .all
                    filters = value
                }
            }
            .task(id: filters.required.contains("Update")) {
                guard filters.required.contains("Update") else { checkingUpdates = false; return }
                checkingUpdates = true
                defer { checkingUpdates = false }
                do {
                    let service = WorkshopService()
                    var found = Set<String>()
                    let items = library.entries.filter { $0.workshopID != nil }
                    for offset in stride(from: 0, to: items.count, by: 50) {
                        let batch = items.dropFirst(offset).prefix(50)
                        let details = try await service.details(ids: batch.compactMap(\.workshopID))
                        for entry in batch {
                            if let date = details.first(where: { $0.id == entry.workshopID })?.timeUpdated,
                               date > entry.modifiedAt { found.insert(entry.id) }
                        }
                    }
                    if !Task.isCancelled { updates = found }
                } catch { if !Task.isCancelled { updateError = true } }
            }
            .alert("无法检查创意工坊更新", isPresented: $updateError) { Button("好") { filters.set("Update",0) } }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showFilters = true } label: {
                        if checkingUpdates { ProgressView() }
                        else { Label(filters.count == 0 ? "筛选" : "筛选 \(filters.count)", systemImage: "line.3.horizontal.decrease.circle").labelStyle(.titleAndIcon) }
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showImporter = true } label: { Label("导入本地视频", systemImage: "film") }
                        Button(action: openWorkshop) { Label("浏览创意工坊", systemImage: "sparkles") }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("添加壁纸")
                    Menu {
                        Picker("浏览方式", selection: $viewStyle) {
                            Label("网格", systemImage: "square.grid.2x2").tag(ViewStyle.grid)
                            Label("大图浏览", systemImage: "rectangle.stack").tag(ViewStyle.carousel)
                        }
                        Button { library.refreshLibrary() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("浏览方式与刷新")
                }
            }
            .sheet(item: $selectedEntry) { entry in
                WallpaperInspectorSheet(entry: entry, library: library)
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie, .video],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        do {
                            let imported = try library.importLocalVideo(from: url)
                            selectedEntry = imported
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                case .failure(let err):
                    importError = err.localizedDescription
                }
            }
            .alert("导入失败", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
        }
    }
}

private struct LibraryCardView: View {
    let entry: WallpaperEntry
    @ObservedObject var library: WallpaperLibraryStore
    let onTap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onTap) {
                WallpaperPoster { WallpaperArtwork(entry: entry) }
                    .overlay(alignment: .bottomLeading) {
                        if library.isActive(entry) {
                            Label(library.settings.enabled && (library.settings.showOnHomeScreen || library.settings.showOnLockScreen) ? "当前壁纸" : "已停用", systemImage: "checkmark.circle.fill")
                                .font(.caption2.bold()).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.68), in: Capsule()).foregroundStyle(.white)
                                .padding(7)
                        }
                    }
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("预览" + entry.title)
                .accessibilityIdentifier("library.open." + entry.id)
                .overlay(alignment: .topTrailing) {
                    Button { library.toggleFavorite(entry) } label: {
                        let saved = library.favorites.contains(entry.id)
                        Image(systemName: saved ? "star.fill" : "star")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(saved ? Color.yellow : .white)
                            .frame(width: 30, height: 30).background(.black.opacity(0.52), in: Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(library.favorites.contains(entry.id) ? "取消本地收藏" : "本地收藏")
                    .accessibilityIdentifier("library.favorite." + entry.id)
                }
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Label(entry.isBuiltInDemo ? "内置壁纸" : entry.kind.label, systemImage: entry.kind.systemImage)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
        }
    }
}

private struct CarouselCardView: View {
    let entry: WallpaperEntry
    @ObservedObject var library: WallpaperLibraryStore
    let onInspect: () -> Void

    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let landscape = vertical == .compact
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            ZStack(alignment: .bottomLeading) {
                Color.black.overlay { WallpaperArtwork(entry: entry) }
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(entry.kind.label)
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(entry.kind.badgeColor))
                            .foregroundStyle(.white)
                        if library.isActive(entry) {
                            Text(library.settings.enabled ? "当前壁纸" : "已停用")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(.green))
                                .foregroundStyle(.white)
                        }
                    }
                    Text(entry.title)
                        .font(.headline)
                        .lineLimit(2)
                        .foregroundStyle(.white)
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: 420)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .allowsHitTesting(false)

            let stack = landscape || typeSize.isAccessibilitySize
            let hasDestination = library.settings.showOnHomeScreen || library.settings.showOnLockScreen
            let actions = stack ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            actions {
                Button {
                    if hasDestination { library.apply(entry: entry) } else { onInspect() }
                } label: {
                    Label(hasDestination ? "应用到" + library.settings.destinationName : "选择位置",
                          systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(WallpaperActionStyle())
                Button(action: onInspect) {
                    Label("预览与设置", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(WallpaperActionStyle(prominent: false))
            }
            .frame(maxWidth: landscape ? 190 : .infinity)
        }
    }
}

// MARK: - Live Preview + Properties Editor + Apply Sheet

struct WallpaperInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: WallpaperEntry
    @ObservedObject var library: WallpaperLibraryStore

    @State private var overrides: [String: Any] = [:]
    @State private var previewMuted: Bool = true
    @State private var previewExpanded = false
    @State private var weather = SceneWeather()
    @State private var inspectorLoaded = false
    @State private var showDeleteConfirm = false

    private var overridesJSON: String? {
        library.propertyOverridesJSONString(for: entry, overrides: overrides)
    }

    private var livePreview: some View {
        LiveWallpaperPreviewView(
            entry: entry,
            propertyOverridesJSON: overridesJSON,
            targetFPS: library.settings.targetFPS,
            muted: previewMuted,
            volume: previewMuted ? 0 : (library.settings.volume > 0 ? library.settings.volume : 0.20),
            fillMode: library.settings.fillMode
        ).equatable()
    }

    private var soundButton: some View {
        Button { previewMuted.toggle() } label: {
            Image(systemName: previewMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.6), in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel(previewMuted ? "打开预览声音" : "静音")
    }

    private var fullscreenPreview: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            livePreview.ignoresSafeArea()
            VStack {
                HStack {
                    Button { previewExpanded = false } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.6), in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("退出全屏预览")
                    .accessibilityIdentifier("wallpaper.exitFullscreen")
                    .keyboardShortcut(.cancelAction)
                    Spacer()
                    soundButton
                }
                Spacer()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(18)
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    private enum Destination: String, CaseIterable {
        case both = "主屏与锁屏"
        case home = "仅主屏"
        case lock = "仅锁屏"

        var includesHome: Bool { self != .lock }
        var includesLock: Bool { self != .home }
        var symbol: String {
            switch self {
            case .both: return "rectangle.on.rectangle"
            case .home: return "house"
            case .lock: return "lock"
            }
        }
        var id: String {
            switch self {
            case .both: return "both"
            case .home: return "home"
            case .lock: return "lock"
            }
        }
    }
    @State private var destination: Destination = .both
    @State private var pendingSave: Task<Void, Never>?
    @State private var resetOptions = false

    // Preview changes on every edit. Persist only the last value in a burst,
    // and always flush before applying, leaving, or resetting the wallpaper.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            flushSave()
        }
    }

    private func flushSave(applying: Bool = false) {
        guard pendingSave != nil else { return }
        pendingSave?.cancel()
        pendingSave = nil
        library.savePropertyOverrides(overrides, for: entry, notifyActive: !applying)
    }

    private var destinationPicker: some View {
        Menu {
            ForEach(Destination.allCases, id: \.self) { choice in
                Button {
                    destination = choice
                } label: {
                    Label(choice.rawValue, systemImage: destination == choice ? "checkmark" : choice.symbol)
                }
                .accessibilityIdentifier("wallpaper." + choice.id)
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: destination.symbol)
                Text(destination.rawValue).font(.subheadline.weight(.medium))
                Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
            }.frame(minHeight: 48).contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("显示位置，" + destination.rawValue)
        .accessibilityHint("选择主屏幕、锁屏或两者")
        .accessibilityIdentifier("wallpaper.destination")
    }

    private var applyActions: some View {
        let pending = library.isApplying && library.applyEntryID == entry.id
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 8) {
            if let message = library.applyMessage, library.applyEntryID == entry.id {
                Text(message).font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("wallpaper.result")
            }
            layout {
                destinationPicker.disabled(pending)
                Button {
                    flushSave(applying: true)
                    library.apply(entry: entry, home: destination.includesHome, lock: destination.includesLock)
                } label: {
                    if pending {
                        HStack { ProgressView().tint(.white); Text("应用中") }
                    } else {
                        Text("应用壁纸")
                    }
                }
                .buttonStyle(WallpaperActionStyle())
                .disabled(pending || entry.kind == .unknown)
                .accessibilityIdentifier("wallpaper.apply")
            }
        }
        .frame(maxWidth: 650)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(entry.title).font(.title3.bold()).lineLimit(2)
                        HStack(spacing: 8) {
                            Label(entry.kind.label, systemImage: entry.kind.systemImage)
                            if library.isActive(entry) {
                                Text("·")
                                Text(library.settings.enabled ? library.settings.destinationName : "已停用")
                            }
                        }.font(.subheadline).foregroundStyle(.secondary)

                        Color.black
                            .frame(height: vertical == .compact ? 178 : (sizeClass == .compact ? 230 : 360))
                            .overlay { if !previewExpanded { livePreview } }
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        HStack(spacing: 12) {
                            Button { previewExpanded = true } label: {
                                Label("全屏预览", systemImage: "arrow.up.left.and.arrow.down.right")
                            }
                            .buttonStyle(WallpaperActionStyle(prominent: false))
                            .accessibilityIdentifier("wallpaper.fullscreen")
                            Button { previewMuted.toggle() } label: {
                                Label(previewMuted ? "开启声音" : "预览静音",
                                      systemImage: previewMuted ? "speaker.slash" : "speaker.wave.2")
                            }
                            .buttonStyle(WallpaperActionStyle(prominent: false))
                            .accessibilityLabel(previewMuted ? "开启预览声音" : "关闭预览声音")
                        }
                    }
                    if entry.kind == .scene && !library.hasSharedSceneAssets {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("部分特效需要共享资源。请前往「Steam」下载。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
                    }

                    if weather.available {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("场景天气", systemImage: "cloud.sun.rain").font(.headline)
                            Picker("天气", selection: Binding(
                                get: { overrides["_wmWeather"] as? String ?? "original" },
                                set: { mode in
                                    if mode == "original" {
                                        overrides.removeValue(forKey: "_wmWeather")
                                        overrides.removeValue(forKey: "_wmWeatherLayers")
                                    } else {
                                        overrides["_wmWeather"] = mode
                                        let layers = ["rain":weather.rain, "fog":weather.fog]
                                        if let data = try? JSONEncoder().encode(layers) {
                                            overrides["_wmWeatherLayers"] = String(decoding: data, as: UTF8.self)
                                        }
                                    }
                                    scheduleSave()
                                })) {
                                Text("原作").tag("original")
                                Text("晴").tag("clear")
                                if !weather.fog.isEmpty { Text("雾").tag("fog") }
                                if !weather.rain.isEmpty { Text("雨").tag("rain") }
                                Text("轮换").tag("cycle")
                            }.pickerStyle(.segmented)
                            Text("轮换每 30 秒切换一次场景自带的天气特效，保留原声。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    // Wallpaper Engine User Properties Editor (Sliders / Colors / Checkboxes / Combos / Text)
                    if !entry.properties.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("自定义", systemImage: "slider.horizontal.3")
                                    .font(.headline)
                                Spacer()
                                Button("恢复默认") {
                                    resetOptions = true
                                }
                                .font(.caption)
                            }

                            LazyVStack(alignment: .leading, spacing: 12) {
                                ForEach(entry.properties) { prop in
                                    propertyRow(prop)
                                    Divider()
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.secondarySystemBackground)))
                    }

                    if let id = entry.workshopID {
                        SteamItemActions(itemID: id, title: entry.title)
                    }
                    DisclosureGroup("壁纸信息") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(entry.title).font(.headline)
                            if !entry.descriptionText.isEmpty { Text(entry.descriptionText) }
                            if let id = entry.workshopID { LabeledContent("工坊编号", value: id) }
                            Text(entry.folderURL.path).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .font(.subheadline).textSelection(.enabled).padding(.top, 8)
                    }.padding(14).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    if !entry.isBuiltInDemo {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("从本地壁纸库删除", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { applyActions }
            .scrollDismissesKeyboard(.interactively)
            .onDisappear { flushSave() }
            .alert("恢复这张壁纸的默认设置？", isPresented: $resetOptions) {
                Button("取消", role: .cancel) {}
                Button("恢复默认", role: .destructive) {
                    pendingSave?.cancel()
                    pendingSave = nil
                    overrides = [:]
                    library.savePropertyOverrides([:], for: entry)
                }
            }
            .fullScreenCover(isPresented: $previewExpanded) { fullscreenPreview }
            .navigationTitle("预览与设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        library.toggleFavorite(entry)
                    } label: {
                        Image(systemName: library.favorites.contains(entry.id) ? "star.fill" : "star")
                    }
                    .accessibilityLabel(library.favorites.contains(entry.id) ? "取消本地收藏" : "本地收藏")
                }
            }
            .task(id: entry.folderURL) {
                guard entry.kind == .scene else { return }
                let url = entry.folderURL
                let result = await Task.detached(priority: .utility) { SceneWeather.read(url) }.value
                if !Task.isCancelled { weather = result }
            }
            .onAppear {
                guard !inspectorLoaded else { return }
                library.clearApplyMessage()
                inspectorLoaded = true
                let settings = library.settings
                if settings.showOnHomeScreen != settings.showOnLockScreen {
                    destination = settings.showOnHomeScreen ? .home : .lock
                }
                overrides = library.loadPropertyOverrides(for: entry)
                previewMuted = library.settings.muted || library.settings.volume <= 0
            }
            .confirmationDialog("删除壁纸「\(entry.title)」？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    pendingSave?.cancel()
                    pendingSave = nil
                    library.delete(entry: entry)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func propertyRow(_ prop: WallpaperPropertyDef) -> some View {
        switch prop.kind {
        case .header:
            Text(prop.text)
                .font(.subheadline.bold())
                .foregroundStyle(.secondary)
                .padding(.top, 4)

        case .bool(let defVal):
            let cur = (overrides[prop.key] as? Bool) ?? defVal
            Toggle(prop.text, isOn: Binding(
                get: { cur },
                set: { newVal in
                    overrides[prop.key] = newVal
                    scheduleSave()
                }
            ))

        case .slider(let minV, let maxV, let stepV, let defVal):
            let cur = (overrides[prop.key] as? NSNumber)?.doubleValue ?? defVal
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(prop.text).font(.subheadline)
                    Spacer()
                    Text(String(format: "%.2f", cur)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { min(max(cur, minV), maxV) },
                    set: { newVal in
                        overrides[prop.key] = newVal
                        scheduleSave()
                    }
                ), in: minV...max(maxV, minV + stepV), step: stepV)
            }

        case .color(let defStr):
            let curStr = (overrides[prop.key] as? String) ?? defStr
            ColorPicker(prop.text, selection: Binding(
                get: { colorFromWE(curStr) },
                set: { newColor in
                    overrides[prop.key] = weStringFromColor(newColor)
                    scheduleSave()
                }
            ), supportsOpacity: false)

        case .combo(let options, let defVal):
            let cur = (overrides[prop.key] as? String) ?? defVal
            HStack {
                Text(prop.text).font(.subheadline)
                Spacer()
                Picker(prop.text, selection: Binding(
                    get: { cur },
                    set: { newVal in
                        overrides[prop.key] = newVal
                        scheduleSave()
                    }
                )) {
                    ForEach(options) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

        case .textInput(let defVal):
            let cur = (overrides[prop.key] as? String) ?? defVal
            VStack(alignment: .leading, spacing: 4) {
                Text(prop.text).font(.subheadline)
                TextField(prop.text, text: Binding(
                    get: { cur },
                    set: { newVal in
                        overrides[prop.key] = newVal
                        scheduleSave()
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }
        }
    }

    private func colorFromWE(_ str: String) -> Color {
        let parts = str.split(separator: " ").compactMap { Double($0) }
        guard parts.count >= 3 else { return .white }
        return Color(red: parts[0], green: parts[1], blue: parts[2])
    }

    private func weStringFromColor(_ color: Color) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%.4f %.4f %.4f", r, g, b)
    }
}

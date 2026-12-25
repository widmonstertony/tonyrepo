import SwiftUI
import UniformTypeIdentifiers

struct LibraryTabView: View {
    @ObservedObject var library: WallpaperLibraryStore
    @State private var searchText = ""
    @State private var filterMode: FilterMode = .all
    @State private var viewStyle: ViewStyle = .grid
    @State private var selectedEntry: WallpaperEntry?
    @State private var showImporter = false
    @State private var importError: String?

    enum FilterMode: String, CaseIterable, Identifiable {
        case all = "全部"
        case scene = "Scene"
        case video = "Video"
        case web = "Web"
        case favorites = "收藏"
        var id: String { rawValue }
    }

    enum ViewStyle: String, CaseIterable {
        case grid = "网格"
        case carousel = "轮播"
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
            switch filterMode {
            case .all: return true
            case .scene: return entry.kind == .scene
            case .video: return entry.kind == .video
            case .web: return entry.kind == .web
            case .favorites: return library.favorites.contains(entry.id)
            }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 16)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Active status + filter bar
                VStack(spacing: 10) {
                    if !library.settings.activeWallpaperName.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: library.settings.enabled ? "play.circle.fill" : "pause.circle.fill")
                                .font(.title2)
                                .foregroundStyle(library.settings.enabled ? .green : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("当前桌面壁纸：\(library.settings.activeWallpaperName)")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(library.settings.activeWallpaperType.uppercased()) · \(library.settings.targetFPS) FPS · \(library.settings.showOnHomeScreen ? "主屏幕" : "")\(library.settings.showOnHomeScreen && library.settings.showOnLockScreen ? " + " : "")\(library.settings.showOnLockScreen ? "锁屏" : "")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { library.settings.enabled },
                                set: { v in library.settings.enabled = v; library.saveSettings(notifyReload: true) }
                            ))
                            .labelsHidden()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(UIColor.secondarySystemBackground)))
                        .padding(.horizontal)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(FilterMode.allCases) { mode in
                                Button {
                                    filterMode = mode
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(Capsule().fill(filterMode == mode ? Color.accentColor : Color(UIColor.secondarySystemBackground)))
                                        .foregroundStyle(filterMode == mode ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 12)
                            Picker("", selection: $viewStyle) {
                                Image(systemName: "square.grid.2x2").tag(ViewStyle.grid)
                                Image(systemName: "rectangle.stack").tag(ViewStyle.carousel)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 96)
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical, 8)

                if filteredEntries.isEmpty {
                    VStack(spacing: 14) {
                        Spacer()
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 52))
                            .foregroundStyle(.secondary)
                        Text("暂无匹配的动态壁纸")
                            .font(.headline)
                        Text("前往「创意工坊」登录 Steam 直接下载，或点击右上角「+」导入本地视频。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Spacer()
                    }
                } else if viewStyle == .carousel {
                    TabView {
                        ForEach(filteredEntries) { entry in
                            CarouselCardView(entry: entry, library: library) {
                                selectedEntry = entry
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .automatic))
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(filteredEntries) { entry in
                                LibraryCardView(entry: entry, library: library) {
                                    selectedEntry = entry
                                }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("壁纸库 (\(library.entries.count))")
            .searchable(text: $searchText, prompt: "搜索本地壁纸标题或标签")
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Label("导入视频", systemImage: "plus.circle")
                    }
                    Button {
                        library.refreshLibrary()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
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
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    thumbnailView
                        .frame(height: 150)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        .cornerRadius(12)

                    HStack(spacing: 6) {
                        if library.isActive(entry) {
                            Text("使用中")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(.green))
                                .foregroundStyle(.white)
                        }
                        Text(entry.kind.label)
                            .font(.caption2.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(entry.kind.badgeColor.opacity(0.9)))
                            .foregroundStyle(.white)
                    }
                    .padding(8)
                }

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(entry.isBuiltInDemo ? "内置演示" : (entry.workshopID.map { "Workshop #\($0)" } ?? entry.folderName))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        library.toggleFavorite(entry)
                    } label: {
                        Image(systemName: library.favorites.contains(entry.id) ? "star.fill" : "star")
                            .foregroundStyle(library.favorites.contains(entry.id) ? .yellow : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.secondarySystemBackground)))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(library.isActive(entry) ? Color.green : Color.clear, lineWidth: 2)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let url = entry.previewURL, let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [entry.kind.badgeColor.opacity(0.6), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: entry.kind.systemImage)
                    .font(.largeTitle)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }
}

private struct CarouselCardView: View {
    let entry: WallpaperEntry
    @ObservedObject var library: WallpaperLibraryStore
    let onInspect: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomLeading) {
                if let url = entry.previewURL, let uiImage = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: 420)
                        .clipped()
                } else {
                    LinearGradient(colors: [entry.kind.badgeColor, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .frame(maxWidth: .infinity, maxHeight: 420)
                }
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
                            Text("当前桌面")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(.green))
                                .foregroundStyle(.white)
                        }
                    }
                    Text(entry.title)
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                }
                .padding(20)
            }
            .cornerRadius(20)
            .shadow(radius: 10)

            HStack(spacing: 14) {
                Button {
                    library.apply(entry: entry)
                } label: {
                    Label("应用到桌面", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button(action: onInspect) {
                    Label("实时预览与参数", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }
}

// MARK: - Live Preview + Properties Editor + Apply Sheet

struct WallpaperInspectorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let entry: WallpaperEntry
    @ObservedObject var library: WallpaperLibraryStore

    @State private var overrides: [String: Any] = [:]
    @State private var previewMuted: Bool = true
    @State private var showDeleteConfirm = false

    private var overridesJSON: String? {
        library.propertyOverridesJSONString(for: entry, overrides: overrides)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Live interactive preview (real Metal Scene / AVPlayer Video / WKWebView Web!)
                    ZStack(alignment: .bottomTrailing) {
                        LiveWallpaperPreviewView(
                            entry: entry,
                            propertyOverridesJSON: overridesJSON,
                            targetFPS: library.settings.targetFPS,
                            muted: previewMuted,
                            volume: previewMuted ? 0 : max(library.settings.volume, 0.7),
                            fillMode: library.settings.fillMode
                        )
                        .frame(height: 360)
                        .cornerRadius(16)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.15), lineWidth: 1))

                        Button {
                            previewMuted.toggle()
                        } label: {
                            Image(systemName: previewMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .padding(10)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .padding(12)
                    }

                    if entry.kind == .scene && !library.hasSharedSceneAssets {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("尚未安装共享 Scene 资源包 (Depot 431961)，部分工坊 Scene 着色器可能需要该资源包才能完整显示。请前往「Steam 账号」页一键下载。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
                    }

                    // Apply buttons
                    HStack(spacing: 12) {
                        Button {
                            library.apply(entry: entry, home: true, lock: true)
                        } label: {
                            Label("主屏幕 + 锁屏", systemImage: "ipad.landscape")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)

                        Button {
                            library.apply(entry: entry, home: true, lock: false)
                        } label: {
                            Text("仅主屏幕")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)

                        Button {
                            library.apply(entry: entry, home: false, lock: true)
                        } label: {
                            Text("仅锁屏")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    // Metadata
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(entry.title).font(.title3.bold())
                            Spacer()
                            Text(entry.kind.label)
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(entry.kind.badgeColor))
                                .foregroundStyle(.white)
                        }
                        if !entry.descriptionText.isEmpty {
                            Text(entry.descriptionText)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(5)
                        }
                        Text("路径：\(entry.folderURL.path)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    // Wallpaper Engine User Properties Editor (Sliders / Colors / Checkboxes / Combos / Text)
                    if !entry.properties.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("壁纸自定义属性 (\(entry.properties.count))", systemImage: "slider.horizontal.3")
                                    .font(.headline)
                                Spacer()
                                Button("恢复默认") {
                                    overrides = [:]
                                    library.savePropertyOverrides([:], for: entry)
                                }
                                .font(.caption)
                            }

                            ForEach(entry.properties) { prop in
                                propertyRow(prop)
                                Divider()
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.secondarySystemBackground)))
                    }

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
            .navigationTitle("壁纸详情")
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
                }
            }
            .onAppear {
                overrides = library.loadPropertyOverrides(for: entry)
                previewMuted = library.settings.muted
            }
            .confirmationDialog("删除壁纸「\(entry.title)」？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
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
                    library.savePropertyOverrides(overrides, for: entry)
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
                        library.savePropertyOverrides(overrides, for: entry)
                    }
                ), in: minV...max(maxV, minV + stepV), step: stepV)
            }

        case .color(let defStr):
            let curStr = (overrides[prop.key] as? String) ?? defStr
            ColorPicker(prop.text, selection: Binding(
                get: { colorFromWE(curStr) },
                set: { newColor in
                    overrides[prop.key] = weStringFromColor(newColor)
                    library.savePropertyOverrides(overrides, for: entry)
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
                        library.savePropertyOverrides(overrides, for: entry)
                    }
                )) {
                    ForEach(options) { opt in
                        Text(opt.label).tag(opt.value)
                    }
                }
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
                        library.savePropertyOverrides(overrides, for: entry)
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

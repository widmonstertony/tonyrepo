import SwiftUI

// MARK: - Playlists Tab

struct PlaylistsTabView: View {
    @ObservedObject var library: WallpaperLibraryStore
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showCreateSheet = false
    @State private var editingPlaylist: WallpaperPlaylist?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("自动切换壁纸", isOn: Binding(
                        get: { library.settings.playlistAutoRotate },
                        set: { v in library.settings.playlistAutoRotate = v; library.saveSettings() }
                    ))
                    Picker("切换间隔", selection: Binding(
                        get: { library.settings.playlistIntervalMinutes },
                        set: { v in library.settings.playlistIntervalMinutes = v; library.saveSettings() }
                    )) {
                        Text("每 5 分钟").tag(5)
                        Text("每 15 分钟").tag(15)
                        Text("每 30 分钟").tag(30)
                        Text("每 1 小时").tag(60)
                        Text("每 3 小时").tag(180)
                    }
                } header: {
                    Text("自动轮播")
                }

                Section {
                    if library.playlists.isEmpty {
                        Text("暂无播放列表，点击右上角「+」新建。")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(library.playlists) { pl in
                            let narrow = sizeClass == .compact || typeSize.isAccessibilitySize
                            let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                : AnyLayout(HStackLayout(spacing: 16))
                            layout {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(pl.name).font(.headline).lineLimit(2)
                                    HStack(spacing: 6) {
                                        if library.settings.activePlaylistID == pl.id.uuidString {
                                            Text("使用中").font(.caption.bold()).foregroundStyle(.green)
                                        }
                                        Text("\(pl.wallpaperIDs.count) 张壁纸 · \(pl.shuffle ? "随机顺序" : "顺序播放")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 10) {
                                    Button {
                                        library.settings.activePlaylistID = pl.id.uuidString
                                        library.advancePlaylist(pl)
                                    } label: {
                                        Label("下一张", systemImage: "forward.end.fill")
                                    }
                                    .buttonStyle(WallpaperActionStyle())
                                    .disabled(!pl.wallpaperIDs.contains { id in library.entries.contains { $0.id == id } })
                                    Button("编辑") { editingPlaylist = pl }
                                        .buttonStyle(WallpaperActionStyle(prominent: false))
                                }
                                .frame(maxWidth: narrow ? .infinity : 260)
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                library.deletePlaylist(library.playlists[idx])
                            }
                        }
                    }
                } header: {
                    Text("我的播放列表")
                }
            }
            .navigationTitle("播放列表")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showCreateSheet = true
                    } label: {
                        Label("新建列表", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showCreateSheet) {
                PlaylistEditorSheet(library: library, existing: nil)
            }
            .sheet(item: $editingPlaylist) { pl in
                PlaylistEditorSheet(library: library, existing: pl)
            }
        }
    }
}

private struct PlaylistEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var library: WallpaperLibraryStore
    let existing: WallpaperPlaylist?

    @State private var name: String = ""
    @State private var selectedIDs: Set<String> = []
    @State private var shuffle: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                Section("列表名称") {
                    TextField("例如：赛博朋克 / 夜晚护眼", text: $name)
                    Toggle("随机播放", isOn: $shuffle)
                }
                Section("选择壁纸 (\(selectedIDs.count))") {
                    ForEach(library.entries) { entry in
                        Button {
                            if selectedIDs.contains(entry.id) { selectedIDs.remove(entry.id) }
                            else { selectedIDs.insert(entry.id) }
                        } label: {
                            HStack {
                                Image(systemName: selectedIDs.contains(entry.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedIDs.contains(entry.id) ? .blue : .secondary)
                                Text(entry.title).foregroundStyle(.primary).lineLimit(2)
                                Spacer()
                                Text(entry.kind.label).font(.caption).foregroundStyle(.secondary).fixedSize()
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "新建播放列表" : "编辑播放列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let ordered = library.entries.map(\.id).filter { selectedIDs.contains($0) }
                        if var pl = existing {
                            pl.name = name
                            pl.wallpaperIDs = ordered
                            pl.shuffle = shuffle
                            library.updatePlaylist(pl)
                        } else {
                            library.addPlaylist(name: name, wallpaperIDs: ordered, shuffle: shuffle)
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if let existing {
                    name = existing.name
                    selectedIDs = Set(existing.wallpaperIDs)
                    shuffle = existing.shuffle
                }
            }
        }
    }
}

// MARK: - Settings Tab

struct SettingsTabView: View {
    @ObservedObject var library: WallpaperLibraryStore

    var body: some View {
        NavigationStack {
            Form {
                Section("显示位置") {
                    Toggle("启用动态壁纸", isOn: binding(\.enabled, reload: true))
                    Toggle("主屏幕", isOn: binding(\.showOnHomeScreen, reload: true))
                    Toggle("锁屏", isOn: binding(\.showOnLockScreen, reload: true))
                    if library.settings.enabled && !library.settings.showOnHomeScreen && !library.settings.showOnLockScreen {
                        Label("打开主屏幕或锁屏开关，壁纸才会显示。", systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("画面适配", selection: binding(\.fillMode, reload: true)) {
                        ForEach(WallpaperFillMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                }

                Section {
                    NavigationLink {
                        ScreenSaverSettings(library: library)
                    } label: {
                        HStack {
                            Label("屏幕保护程序", systemImage: "moon.stars")
                            Spacer()
                            Text(library.settings.saverMode == 2 ? "沉浸式" :
                                 library.settings.saverMode == 1 ? "常亮锁屏" : "关闭")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("wallpaper.saver")
                } footer: {
                    Text("锁屏亮起时播放动态壁纸，保留系统解锁保护。")
                }
                Section("画质与流畅度") {
                    Picker("特效质量", selection: binding(\.effectQuality, reload: true)) {
                        Text("自动").tag(0)
                        Text("优先画质").tag(1)
                        Text("优先流畅").tag(2)
                    }
                    Text("自动模式根据触摸和发热情况调节帧率，保留下方设置的渲染倍率和原始纹理。只有选择「优先流畅」才会降低部分特效的分辨率。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("帧率上限 (FPS)", selection: binding(\.targetFPS, reload: true)) {
                        Text("30 FPS（省电）").tag(30)
                        Text("60 FPS（推荐）").tag(60)
                        Text("120 FPS（高刷新率）").tag(120)
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("场景渲染比例")
                            Spacer()
                            Text("\(Int((library.settings.renderScale * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: binding(\.renderScale, reload: true), in: 0.5...1.0, step: 0.1)
                    }
                }

                Section("音频") {
                    Toggle("静音播放", isOn: Binding(
                        get: { library.settings.muted },
                        set: { newMuted in
                            library.settings.muted = newMuted
                            if !newMuted && library.settings.volume <= 0 {
                                library.settings.volume = 0.20
                            }
                            library.saveSettings()
                        }
                    ))
                    if !library.settings.muted {
                        VStack(alignment: .leading) {
                            HStack {
                                Text("音量")
                                Spacer()
                                Text("\(Int((library.settings.volume * 100).rounded()))%")
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: binding(\.volume), in: 0...1, step: 0.05)
                        }
                    }
                    Text("主屏、锁屏和屏保共用壁纸音量。仅带音轨的壁纸会出声，系统媒体音量也会影响响度。")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                Section("自动暂停") {
                    Toggle("打开全屏应用时自动暂停", isOn: binding(\.pauseWhenAppOpen))
                    Toggle("运行 VirtualMac 时暂停", isOn: binding(\.pauseDuringVirtualMac))
                    Toggle("游戏模式下暂停", isOn: binding(\.pauseDuringGameMode))
                    Toggle("低电量模式下自动暂停", isOn: binding(\.pauseInLowPowerMode))
                }

                Section("诊断与维护") {
                    DisclosureGroup("技术信息") {
                        LabeledContent("壁纸目录", value: WMPaths.libraryDir.path)
                        LabeledContent("共享场景资源", value: library.hasSharedSceneAssets ? "已就绪" : "未安装")
                        LabeledContent("渲染引擎", value: "Metal")
                    }
                    Button("刷新壁纸") {
                        library.saveSettings(notifyReload: true)
                        library.lastStatusBanner = "已请求刷新壁纸"
                    }
                    Button("清理着色器缓存") {
                        try? FileManager.default.removeItem(at: WMPaths.shaderCacheDir)
                        WMPaths.ensureDirectories()
                        library.lastStatusBanner = "已清理 Metal 着色器缓存"
                    }
                }
            }
            .navigationTitle("设置")
        }
    }

    private func binding<T>(_ keyPath: WritableKeyPath<WallpaperGlobalSettings, T>, reload: Bool = false) -> Binding<T> {
        Binding(
            get: { library.settings[keyPath: keyPath] },
            set: { newVal in
                library.settings[keyPath: keyPath] = newVal
                library.saveSettings(notifyReload: reload)
            }
        )
    }
}

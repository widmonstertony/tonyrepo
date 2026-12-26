import SwiftUI

// MARK: - Playlists Tab

struct PlaylistsTabView: View {
    @ObservedObject var library: WallpaperLibraryStore
    @State private var showCreateSheet = false
    @State private var editingPlaylist: WallpaperPlaylist?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("自动定时切换当前播放列表", isOn: Binding(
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
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(pl.name).font(.headline)
                                        if library.settings.activePlaylistID == pl.id.uuidString {
                                            Text("激活中")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(.green))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    Text("\(pl.wallpaperIDs.count) 张壁纸 · \(pl.shuffle ? "随机顺序" : "顺序播放")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("下一张") {
                                    library.settings.activePlaylistID = pl.id.uuidString
                                    library.advancePlaylist(pl)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("编辑") {
                                    editingPlaylist = pl
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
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
                                Text(entry.title).foregroundStyle(.primary)
                                Spacer()
                                Text(entry.kind.label).font(.caption).foregroundStyle(.secondary)
                            }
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
                            let newPL = WallpaperPlaylist(name: name.isEmpty ? "未命名列表" : name, wallpaperIDs: ordered, shuffle: shuffle)
                            library.playlists.append(newPL)
                            library.addPlaylist(name: "", wallpaperIDs: [])
                            library.updatePlaylist(newPL)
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
                Section("桌面与锁屏总控") {
                    Toggle("启用 WallpaperMachine 动态壁纸", isOn: binding(\.enabled, reload: true))
                    Toggle("在主屏幕显示（兼容 Stella 下雪层）", isOn: binding(\.showOnHomeScreen, reload: true))
                    Toggle("在锁屏界面显示", isOn: binding(\.showOnLockScreen, reload: true))
                    Picker("画面填充方式", selection: binding(\.fillMode, reload: true)) {
                        ForEach(WallpaperFillMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                }

                Section("性能与 Metal 渲染画质") {
                    Picker("帧率上限 (FPS)", selection: binding(\.targetFPS, reload: true)) {
                        Text("30 FPS（省电）").tag(30)
                        Text("60 FPS（推荐）").tag(60)
                        Text("120 FPS（ProMotion 满血）").tag(120)
                    }
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Scene 渲染倍率")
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
                            if !newMuted && library.settings.volume < 0.05 {
                                library.settings.volume = 0.65
                            }
                            library.saveSettings(notifyReload: true)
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
                            Slider(value: binding(\.volume, reload: true), in: 0...1, step: 0.05)
                        }
                    }
                }

                Section("智能自动暂停（省电与防冲突）") {
                    Toggle("打开全屏应用时自动暂停", isOn: binding(\.pauseWhenAppOpen))
                    Toggle("运行 VirtualMac 时自动暂停", isOn: binding(\.pauseDuringVirtualMac))
                    Toggle("开启游戏模式时自动暂停", isOn: binding(\.pauseDuringGameMode))
                    Toggle("低电量模式下自动暂停", isOn: binding(\.pauseInLowPowerMode))
                }

                Section("诊断与维护") {
                    LabeledContent("壁纸目录", value: WMPaths.libraryDir.path)
                    LabeledContent("共享 Scene 资源", value: library.hasSharedSceneAssets ? "已就绪 (431961)" : "未安装")
                    LabeledContent("Metal 引擎", value: "wescene-renderer + Naga GLSL→MSL")
                    Button("立即通知 SpringBoard 刷新动态壁纸") {
                        library.saveSettings(notifyReload: true)
                        library.lastStatusBanner = "已发送刷新信号到桌面渲染层"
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

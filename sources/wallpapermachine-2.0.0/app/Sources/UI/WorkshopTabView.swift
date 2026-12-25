import SwiftUI

struct WorkshopTabView: View {
    @ObservedObject var workshop: WorkshopCoordinator
    @ObservedObject var library: WallpaperLibraryStore
    let onSwitchToSteamTab: () -> Void

    @State private var directIDInput = ""
    @State private var showDirectDownloadSheet = false
    @State private var selectedInstalledEntry: WallpaperEntry?
    @State private var hasLoadedOnce = false

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 290), spacing: 16)]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Steam login reminder banner when not QR-signed-in
                if !workshop.steamSession.isSignedIn {
                    HStack(spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title3)
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("尚未扫码登录 Steam 客户端")
                                .font(.subheadline.bold())
                            Text("可先自由浏览创意工坊；下载壁纸需先在「Steam 账号」页扫码登录（拥有 Wallpaper Engine）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("去登录", action: onSwitchToSteamTab)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    .padding(12)
                    .background(Color.blue.opacity(0.1))
                }

                // Controls strip: Source + Kind + Sort
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        sourceButton("热门浏览", target: .browse)
                        sourceButton("合集", target: .collections)
                        sourceButton("我的订阅", target: .subscriptions)
                        sourceButton("我的收藏", target: .favorites)

                        if workshop.source == .browse {
                            Divider().frame(height: 22)
                            Picker("类型", selection: $workshop.kindFilter) {
                                Text("全部类型").tag(WorkshopKind.all)
                                Text("Scene").tag(WorkshopKind.scene)
                                Text("Video").tag(WorkshopKind.video)
                                Text("Web").tag(WorkshopKind.web)
                            }
                            .pickerStyle(.menu)
                            .onChange(of: workshop.kindFilter) { _ in workshop.loadWorkshop(resetPage: true) }

                            Picker("排序", selection: $workshop.sortOrder) {
                                Text("最多订阅").tag(WorkshopSort.popular)
                                Text("本周热门").tag(WorkshopSort.trending)
                                Text("最新发布").tag(WorkshopSort.newest)
                                Text("最高评分").tag(WorkshopSort.topRated)
                                Text("最近更新").tag(WorkshopSort.updated)
                            }
                            .pickerStyle(.menu)
                            .onChange(of: workshop.sortOrder) { _ in workshop.loadWorkshop(resetPage: true) }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }

                // Active downloads strip
                if !workshop.activeDownloads.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(workshop.activeDownloads.values).sorted(by: { $0.id < $1.id })) { dl in
                                DownloadProgressPill(state: dl) {
                                    workshop.cancelDownload(id: dl.id)
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                    }
                }

                // Main Workshop Grid
                if workshop.isLoadingBrowse && workshop.items.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        ProgressView("正在加载 Steam 创意工坊…")
                        Spacer()
                    }
                } else if let err = workshop.browseError, workshop.items.isEmpty {
                    VStack(spacing: 14) {
                        Spacer()
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 44))
                            .foregroundStyle(.orange)
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        HStack(spacing: 12) {
                            Button("重试") { workshop.loadWorkshop(resetPage: true) }
                                .buttonStyle(.borderedProminent)
                            if workshop.source.isPersonal && workshop.webSession == nil {
                                Button("登录 Steam 社区", action: onSwitchToSteamTab)
                                    .buttonStyle(.bordered)
                            }
                        }
                        Spacer()
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(workshop.items) { item in
                                WorkshopItemCard(
                                    item: item,
                                    downloadState: workshop.activeDownloads[item.id],
                                    installedEntry: library.entry(forWorkshopID: item.id),
                                    isSignedIn: workshop.steamSession.isSignedIn,
                                    onDownload: {
                                        if workshop.steamSession.isSignedIn {
                                            workshop.downloadWorkshopItem(id: item.id, title: item.title, library: library)
                                        } else {
                                            onSwitchToSteamTab()
                                        }
                                    },
                                    onCancel: { workshop.cancelDownload(id: item.id) },
                                    onOpenInstalled: { entry in selectedInstalledEntry = entry },
                                    onOpenCollection: {
                                        workshop.source = .collection(id: item.id, title: item.title)
                                        workshop.loadWorkshop(resetPage: true)
                                    }
                                )
                            }
                        }
                        .padding()

                        if workshop.hasMorePages {
                            Button {
                                workshop.loadNextPage()
                            } label: {
                                if workshop.isLoadingBrowse {
                                    ProgressView()
                                } else {
                                    Text("加载更多壁纸 (第 \(workshop.currentPage + 1) 页)")
                                }
                            }
                            .buttonStyle(.bordered)
                            .padding(.bottom, 24)
                        }
                    }
                }
            }
            .navigationTitle("Steam 创意工坊")
            .searchable(text: $workshop.searchText, prompt: "搜索 Wallpaper Engine 创意工坊")
            .onSubmit(of: .search) {
                workshop.loadWorkshop(resetPage: true)
            }
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showDirectDownloadSheet = true
                    } label: {
                        Label("ID 下载", systemImage: "arrow.down.doc")
                    }
                    Button {
                        workshop.loadWorkshop(resetPage: true)
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
            }
            .onAppear {
                if !hasLoadedOnce {
                    hasLoadedOnce = true
                    workshop.loadWorkshop(resetPage: true)
                }
            }
            .sheet(item: $selectedInstalledEntry) { entry in
                WallpaperInspectorSheet(entry: entry, library: library)
            }
            .alert("通过 Workshop ID 或链接下载", isPresented: $showDirectDownloadSheet) {
                TextField("输入数字 ID 或 steamcommunity.com 链接", text: $directIDInput)
                Button("下载") {
                    let raw = directIDInput
                    directIDInput = ""
                    if workshop.steamSession.isSignedIn {
                        workshop.downloadWorkshopItem(id: raw, library: library)
                    } else {
                        onSwitchToSteamTab()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("粘贴任意 Wallpaper Engine 创意工坊物品 ID 或 URL，直接通过 Steam CDN 下载到本地壁纸库。")
            }
        }
    }

    private func sourceButton(_ label: String, target: WorkshopSource) -> some View {
        Button {
            workshop.source = target
            workshop.loadWorkshop(resetPage: true)
        } label: {
            Text(label)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(workshop.source == target ? Color.accentColor : Color(UIColor.secondarySystemBackground)))
                .foregroundStyle(workshop.source == target ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

private struct WorkshopItemCard: View {
    let item: WorkshopItem
    let downloadState: WorkshopCoordinator.DownloadTaskState?
    let installedEntry: WallpaperEntry?
    let isSignedIn: Bool
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onOpenInstalled: (WallpaperEntry) -> Void
    let onOpenCollection: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                if let url = item.previewURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().scaledToFill()
                        case .failure:
                            Color.gray.opacity(0.25)
                                .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                        default:
                            Color.gray.opacity(0.18).overlay(ProgressView())
                        }
                    }
                } else {
                    Color.gray.opacity(0.2)
                }
            }
            .frame(height: 145)
            .frame(maxWidth: .infinity)
            .clipped()
            .cornerRadius(12)
            .overlay(alignment: .topTrailing) {
                Text(item.kind.rawValue.capitalized)
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .foregroundStyle(.white)
                    .padding(8)
            }

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            HStack(spacing: 6) {
                if !item.creator.isEmpty {
                    Text(item.creator)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if item.size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if item.collectionSize != nil {
                Button(action: onOpenCollection) {
                    Label("查看合集内容", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if let dl = downloadState, !dl.isFinished {
                VStack(alignment: .leading, spacing: 4) {
                    if let err = dl.errorMessage {
                        Text(err).font(.caption2).foregroundStyle(.red).lineLimit(2)
                        HStack {
                            Button("重试", action: onDownload).buttonStyle(.borderedProminent).controlSize(.mini)
                            Button("清除", action: onCancel).buttonStyle(.bordered).controlSize(.mini)
                        }
                    } else {
                        ProgressView(value: dl.progress)
                        HStack {
                            Text(dl.bytesPerSecond > 0
                                 ? "\(Int(dl.progress * 100))% · \(ByteCountFormatter.string(fromByteCount: Int64(dl.bytesPerSecond), countStyle: .file))/s"
                                 : dl.stage)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("取消", action: onCancel).font(.caption2)
                        }
                    }
                }
            } else if let entry = installedEntry {
                Button {
                    onOpenInstalled(entry)
                } label: {
                    Label("已安装 · 预览/应用", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)
            } else if item.kind == .application {
                Text("Windows 应用类壁纸暂不支持 iPadOS")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Button(action: onDownload) {
                    Label(isSignedIn ? "下载到壁纸库" : "登录 Steam 后下载", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.secondarySystemBackground)))
    }
}

private struct DownloadProgressPill: View {
    let state: WorkshopCoordinator.DownloadTaskState
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if state.isFinished {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if state.errorMessage != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else {
                ProgressView().scaleEffect(0.8)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title).font(.caption.bold()).lineLimit(1)
                Text(state.errorMessage ?? "\(state.stage) \(Int(state.progress * 100))%")
                    .font(.caption2)
                    .foregroundStyle(state.errorMessage != nil ? .red : .secondary)
                    .lineLimit(1)
            }
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(UIColor.secondarySystemBackground)))
        .frame(maxWidth: 280)
    }
}

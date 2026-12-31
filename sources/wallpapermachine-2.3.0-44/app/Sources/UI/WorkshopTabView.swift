import SwiftUI

struct WorkshopTabView: View {
    @ObservedObject var workshop: WorkshopCoordinator
    @ObservedObject var library: WallpaperLibraryStore
    let onSwitchToSteamTab: () -> Void

    @State private var directIDInput = ""
    @State private var showDirectDownloadSheet = false
    @State private var selectedInstalledEntry: WallpaperEntry?
    @State private var showFilters = false
    private var visibleItems: [WorkshopItem] {
        guard workshop.filters.hideInstalled else { return workshop.items }
        let ids = Set(library.entries.flatMap { [$0.id, $0.workshopID ?? $0.id] })
        return workshop.items.filter { !ids.contains($0.id) }
    }
    @State private var hasLoadedOnce = false

    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 300 : 244), spacing: 16, alignment: .top)]
    }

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
                            Text("登录 Steam 后即可下载")
                                .font(.subheadline.bold())
                            Text("请选择已购买 Wallpaper Engine 的账号。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(action: onSwitchToSteamTab) { Text("去登录").frame(minHeight: 32) }
                            .buttonStyle(.borderedProminent)
                            .fixedSize()
                    }
                    .padding(12)
                    .background(Color.blue.opacity(0.1))
                }

                // Controls strip: Source + Kind + Sort
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        sourceButton("发现", target: .browse)
                        sourceButton("合集", target: .collections)
                        sourceButton("订阅", target: .subscriptions)
                        sourceButton("收藏", target: .favorites)

                    }
                    .padding(.horizontal)
                    .padding(.vertical, 2)
                }
                .fixedSize(horizontal: false, vertical: true)

                if case let .collection(_, title) = workshop.source {
                    HStack {
                        Button {
                            workshop.source = .collections
                            workshop.loadWorkshop(resetPage: true)
                        } label: { Label("合集", systemImage: "chevron.left") }
                        Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer()
                    }.padding(.horizontal).frame(minHeight: 44)
                }
                // Active downloads strip
                if !workshop.activeDownloads.isEmpty && vertical != .compact {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(workshop.activeDownloads.values).sorted(by: { $0.id < $1.id })) { dl in
                                DownloadProgressPill(state: dl) {
                                    workshop.cancelDownload(id: dl.id)
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 6)
                    }
                    .fixedSize(horizontal: false, vertical: true)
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
                            ForEach(visibleItems) { item in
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

                        if visibleItems.isEmpty && !workshop.isLoadingBrowse {
                            Text("本页没有符合筛选条件的项目").foregroundStyle(.secondary)
                        }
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
            .navigationTitle("创意工坊")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $workshop.searchText, prompt: "搜索创意工坊")
            .onSubmit(of: .search) {
                workshop.loadWorkshop(resetPage: true)
            }
            .sheet(isPresented: $showFilters) {
                WallpaperFilterSheet(draft: workshop.filters) { filters in
                    workshop.filters = filters
                    workshop.loadWorkshop(resetPage: true)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showFilters = true } label: {
                        Label(workshop.filters.count == 0 ? "筛选" : "筛选 \(workshop.filters.count)", systemImage: "line.3.horizontal.decrease.circle")
                            .labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showDirectDownloadSheet = true } label: {
                        Label("通过链接下载", systemImage: "link")
                    }
                    Menu {
                        if workshop.source == .browse {
                            Picker("排序", selection: $workshop.sortOrder) {
                                Text("最多订阅").tag(WorkshopSort.popular)
                                Text("本周热门").tag(WorkshopSort.trending)
                                Text("最新发布").tag(WorkshopSort.newest)
                                Text("最高评分").tag(WorkshopSort.topRated)
                                Text("最近更新").tag(WorkshopSort.updated)
                            }
                        }
                        Button { workshop.loadWorkshop(resetPage: true) } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                    .accessibilityLabel("排序与刷新")
                }
            }
            .onChange(of: workshop.sortOrder) { _ in workshop.loadWorkshop(resetPage: true) }
            .onAppear {
                if !hasLoadedOnce {
                    hasLoadedOnce = true
                    workshop.loadWorkshop(resetPage: true)
                }
            }
            .sheet(item: $selectedInstalledEntry) { entry in
                WallpaperInspectorSheet(entry: entry, library: library)
            }
            .alert("用链接或编号下载", isPresented: $showDirectDownloadSheet) {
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
                Text("粘贴工坊分享链接或物品编号。完成后可在壁纸库中预览和应用。")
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
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Capsule().fill(workshop.source == target ? Color.wallpaperAccent.opacity(0.15) : Color.clear))
                .foregroundStyle(workshop.source == target ? Color.wallpaperAccent : Color.secondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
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
            WallpaperPoster {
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
            .overlay(alignment: .topTrailing) {
                Text(item.collectionSize != nil ? "合集" : (["Video":"视频","Web":"网页","Scene":"场景","Application":"应用"][item.kind.rawValue] ?? "壁纸"))
                    .font(.caption2.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .foregroundStyle(.white)
                    .padding(8)
            }

            .overlay(alignment: .topLeading) {
                if installedEntry != nil {
                    Label("已下载", systemImage: "checkmark")
                        .font(.caption2.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.72), in: Capsule()).padding(8)
                }
            }
            .allowsHitTesting(false)

            HStack(spacing: 8) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if item.collectionSize == nil {
                    SteamItemActions(itemID: item.id, title: item.title, compact: true)
                }
            }.frame(minHeight: 44)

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
                }
                .buttonStyle(WallpaperActionStyle(prominent: false))
            } else if let dl = downloadState, !dl.isFinished {
                if let error = dl.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(3)
                    HStack(spacing: 10) {
                        Button("重试", action: onDownload).buttonStyle(WallpaperActionStyle())
                        Button("清除", action: onCancel).buttonStyle(WallpaperActionStyle(prominent: false))
                    }
                } else {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(dl.bytesPerSecond > 0 && dl.progress < 1
                                 ? "\(Int(dl.progress * 100))% · \(ByteCountFormatter.string(fromByteCount: Int64(dl.bytesPerSecond), countStyle: .file))/s"
                                 : dl.stage)
                                .font(.caption.monospacedDigit()).lineLimit(2)
                            ProgressView(value: dl.progress)
                        }
                        Button(action: onCancel) {
                            Text("取消").font(.subheadline.weight(.medium))
                                .frame(minWidth: 56, minHeight: 48).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } else if let entry = installedEntry {
                Button { onOpenInstalled(entry) } label: {
                    Label("预览与应用", systemImage: "checkmark.circle")
                }
                .buttonStyle(WallpaperActionStyle(prominent: false))
                .accessibilityHint("已下载，打开壁纸详情")
                .accessibilityIdentifier("workshop.installed." + item.id)
            } else if item.kind == .application {
                Text("iOS 不支持 Windows 应用类壁纸")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button(action: onDownload) {
                    Label(isSignedIn ? "下载到壁纸库" : "登录 Steam 后下载", systemImage: "arrow.down.to.line")
                }
                .buttonStyle(WallpaperActionStyle())
                .accessibilityIdentifier("workshop.download." + item.id)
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
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isFinished || state.errorMessage != nil ? "清除记录" : "取消下载")
        }
        .padding(.leading, 12)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(UIColor.secondarySystemBackground)))
        .frame(maxWidth: 280)
    }
}

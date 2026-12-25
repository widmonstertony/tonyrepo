import SwiftUI

@main
struct WallpaperMachineApp: App {
    @StateObject private var library = WallpaperLibraryStore()
    @StateObject private var workshop = WorkshopCoordinator()
    @State private var selectedTab: AppTab = .library

    enum AppTab: Hashable {
        case library
        case workshop
        case playlists
        case steam
        case settings
    }

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .top) {
                TabView(selection: $selectedTab) {
                    LibraryTabView(library: library)
                        .tabItem { Label("壁纸库", systemImage: "photo.stack") }
                        .tag(AppTab.library)

                    WorkshopTabView(workshop: workshop, library: library) {
                        selectedTab = .steam
                    }
                    .tabItem { Label("创意工坊", systemImage: "sparkles.rectangle.stack") }
                    .tag(AppTab.workshop)

                    PlaylistsTabView(library: library)
                        .tabItem { Label("播放列表", systemImage: "list.bullet.rectangle") }
                        .tag(AppTab.playlists)

                    SteamAccountTabView(workshop: workshop, library: library)
                        .tabItem { Label("Steam 账号", systemImage: "person.crop.circle.badge.checkmark") }
                        .tag(AppTab.steam)

                    SettingsTabView(library: library)
                        .tabItem { Label("设置", systemImage: "gearshape") }
                        .tag(AppTab.settings)
                }

                if let banner = library.lastStatusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(banner).font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            withAnimation {
                                if library.lastStatusBanner == banner {
                                    library.lastStatusBanner = nil
                                }
                            }
                        }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: library.lastStatusBanner)
        }
    }
}

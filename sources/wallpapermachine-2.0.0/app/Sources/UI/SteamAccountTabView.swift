import SwiftUI
import UIKit

struct SteamAccountTabView: View {
    @ObservedObject var workshop: WorkshopCoordinator
    @ObservedObject var library: WallpaperLibraryStore

    @State private var showWebSignIn = false
    @State private var copiedLink = false
    @State private var signOutError: String?

    var body: some View {
        NavigationStack {
            List {
                // Section 1: Native Steam Client QR Sign-in (for direct CDN Workshop & Depot 431961 downloads)
                Section {
                    if workshop.steamSession.isSignedIn {
                        HStack(spacing: 14) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.largeTitle)
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("已通过 Steam 客户端登录")
                                    .font(.headline)
                                Text("账号：\(workshop.steamSession.accountName ?? "Steam 用户")")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                if let tok = workshop.steamSession.token {
                                    Text("SteamID：\(tok.steamID) · 凭证有效期至 \(tok.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("退出登录", role: .destructive) {
                                do { try workshop.steamSession.signOut() }
                                catch { signOutError = error.localizedDescription }
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 6)
                    } else {
                        qrSignInCard
                    }
                } header: {
                    Text("Steam 客户端直连登录（扫码 · 无密码）")
                } footer: {
                    Text("使用与 Mac 版 WallpaperMachine 相同的原生 Steam CM 协议，直接通过 Steam CDN 高速下载创意工坊壁纸与共享 Scene 资源包（无需 SteamCMD，不接触密码）。")
                }

                // Section 2: Shared Scene Assets (Depot 431961)
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: library.hasSharedSceneAssets ? "cube.fill" : "cube")
                                .font(.title2)
                                .foregroundStyle(library.hasSharedSceneAssets ? .purple : .orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wallpaper Engine 共享 Scene 资源包")
                                    .font(.headline)
                                Text(library.hasSharedSceneAssets
                                     ? "已安装于 /var/mobile/Media/WallpaperMachine/_shared_assets/assets"
                                     : "未安装 · 渲染创意工坊 Scene 动态壁纸的内置着色器与粒子材质所需")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if let st = workshop.assetsDownloadState {
                            if let err = st.errorMessage {
                                Text(err).font(.caption).foregroundStyle(.red)
                            } else {
                                ProgressView(value: st.progress)
                                HStack {
                                    Text("\(st.stage) · \(Int(st.progress * 100))%")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if st.bytesTotal > 0 {
                                        Text("\(ByteCountFormatter.string(fromByteCount: st.bytesReceived, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: st.bytesTotal, countStyle: .file))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }

                        HStack(spacing: 12) {
                            if workshop.isDownloadingAssets {
                                Button("取消下载", role: .destructive) {
                                    workshop.cancelAssetsDownload()
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Button {
                                    workshop.downloadSharedSceneAssets(library: library)
                                } label: {
                                    Label(library.hasSharedSceneAssets ? "重新校验 / 更新共享资源包" : "一键下载共享 Scene 资源包 (Depot 431961)",
                                          systemImage: "arrow.down.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(!workshop.steamSession.isSignedIn)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                } header: {
                    Text("Scene 渲染引擎资源")
                } footer: {
                    Text("需要上方 Steam 客户端已登录且账号已购买 Wallpaper Engine（AppID 431960）。")
                }

                // Section 3: Native Steam Workshop Subscriptions & Favorites Sync (via QR CM connection!)
                Section {
                    if workshop.steamSession.isSignedIn {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 14) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("已通过 Steam 客户端原生同步")
                                        .font(.headline)
                                    if let subs = workshop.nativeSubscriptionsCount {
                                        let favText = workshop.nativeFavoritesCount.map { " · 收藏 \($0) 个" } ?? ""
                                        Text("已同步订阅 \(subs) 个\(favText) · 直接在「创意工坊」查看")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("使用上方已扫码登录的 Steam 账号直接读取「我的订阅」与「我的收藏」，无需网页二次登录")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    Task { await workshop.syncNativeSubscriptionsCount() }
                                } label: {
                                    if workshop.isSyncingWebSession {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text("立即同步")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.teal)
                                .disabled(workshop.isSyncingWebSession)
                            }
                            if let err = workshop.webSyncError {
                                Text(err).font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 4)
                    } else if let ws = workshop.webSession {
                        HStack(spacing: 14) {
                            Image(systemName: "globe.badge.chevron.backward")
                                .font(.title2)
                                .foregroundStyle(.teal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("已登录 Steam 社区网页")
                                    .font(.headline)
                                Text("\(ws.personaName ?? "SteamID \(ws.steamID)") · 可在「创意工坊」查看我的订阅与收藏")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("退出", role: .destructive) {
                                workshop.signOutWebSession()
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("在上方使用 Steam App 扫码登录后，即可直接同步你的创意工坊订阅与收藏；无需额外登录网页。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button {
                                showWebSignIn = true
                            } label: {
                                Label("仅登录 Steam 社区网页（备用）", systemImage: "safari")
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 6)
                    }
                } header: {
                    Text("Steam 社区订阅与收藏同步")
                }
            }
            .navigationTitle("Steam 账号")
            .sheet(isPresented: $showWebSignIn) {
                SteamWebSignInSheet { cookie, refresh in
                    workshop.adoptWebSession(cookie: cookie, refresh: refresh)
                }
            }
            .alert("操作失败", isPresented: Binding(get: { signOutError != nil }, set: { if !$0 { signOutError = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(signOutError ?? "")
            }
        }
    }

    @ViewBuilder
    private var qrSignInCard: some View {
        VStack(spacing: 16) {
            switch workshop.steamSession.qr {
            case .idle:
                VStack(spacing: 12) {
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 54))
                        .foregroundStyle(.blue)
                    Text("使用手机 Steam App 扫码登录")
                        .font(.headline)
                    Text("点击下方按钮生成 Steam 官方登录二维码，用 Steam Mobile 扫码确认即可永久保持登录状态。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        workshop.steamSession.beginQRSignIn()
                    } label: {
                        Label("生成 Steam 登录二维码", systemImage: "qrcode")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)

            case .starting:
                VStack(spacing: 10) {
                    ProgressView("正在向 Steam 请求登录二维码…")
                    Button("取消") { workshop.steamSession.cancelQRSignIn() }
                        .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)

            case .waiting(let url, let scanned):
                VStack(spacing: 14) {
                    if let qrImg = generateQRCode(from: url) {
                        Image(uiImage: qrImg)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 220, height: 220)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 16).fill(.white))
                            .shadow(radius: 4)
                    }

                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.85)
                        Text(scanned ? "手机已扫描！请在 Steam App 中点击确认登录…" : "请使用手机 Steam App 扫描此二维码")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(scanned ? .green : .primary)
                    }

                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = url
                            copiedLink = true
                        } label: {
                            Label(copiedLink ? "已复制链接" : "复制确认链接", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)

                        if let deepURL = URL(string: url) {
                            Link(destination: deepURL) {
                                Label("在本机 Steam App 打开", systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.bordered)
                        }

                        Button("取消", role: .destructive) {
                            workshop.steamSession.cancelQRSignIn()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)

            case .failed(let reason):
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(reason == .expired ? "二维码已过期或被取消" : (reason == .unreachable ? "无法连接 Steam 服务器，请检查网络或代理" : "扫码登录失败"))
                        .font(.subheadline)
                    Button("重新生成二维码") {
                        workshop.steamSession.beginQRSignIn()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
        }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        PureSwiftQRCode.renderImage(from: string, moduleSize: 8, quietZone: 4)
    }
}

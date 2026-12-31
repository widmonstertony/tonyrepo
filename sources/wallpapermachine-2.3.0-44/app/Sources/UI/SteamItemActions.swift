import SwiftUI

struct SteamItemActions: View {
    @EnvironmentObject private var workshop: WorkshopCoordinator
    let itemID: String
    let title: String
    var compact = false
    @State private var showing = false

    var body: some View {
        if SteamItemCommand.validID(itemID) != nil {
            Button { showing = true } label: {
                if compact {
                    Image(systemName: "bookmark").font(.body.weight(.medium))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                } else {
                    Label("Steam 订阅与收藏", systemImage: "bookmark")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Steam 订阅与收藏")
            .accessibilityIdentifier("steam.actions." + itemID)
            .sheet(isPresented: $showing) {
                SteamMembershipSheet(workshop: workshop, id: itemID, title: title)
            }
        }
    }
}

private struct SteamMembershipSheet: View {
    @ObservedObject var workshop: WorkshopCoordinator
    let id: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var states: [SteamItemCommand: Bool] = [:]
    @State private var owner: String?
    @State private var busy: SteamItemCommand?
    @State private var loading = false
    @State private var communityReady = false
    @State private var refreshID = UUID()
    @State private var message: String?

    private func label(_ kind: SteamItemCommand) -> String {
        switch (kind, states[kind]) {
        case (.favorite, true): return "取消 Steam 收藏"
        case (.favorite, false): return "加入 Steam 收藏"
        case (.subscription, true): return "取消订阅"
        case (.subscription, false): return "订阅此壁纸"
        case (.favorite, nil): return "Steam 收藏"
        default: return "Steam 订阅"
        }
    }

    private func refresh() async {
        states = [:]
        communityReady = false
        owner = workshop.actionAccount
        guard let account = owner else { loading = false; return }
        loading = true
        message = nil
        defer { if !Task.isCancelled { loading = false } }
        for kind in SteamItemCommand.allCases {
            do {
                let found = try await workshop.itemMembership(kind, id: id, owner: account)
                guard !Task.isCancelled, account == workshop.actionAccount else { return }
                states[kind] = found
            } catch {
                if Task.isCancelled { return }
                if error is SteamSignInRequired { message = "登录已过期，请在 Steam 账号页重新扫码。"; return }
                message = error.localizedDescription
            }
        }
        if workshop.steamSession.isSignedIn && !Task.isCancelled {
            do {
                _ = try await workshop.communityForClient(owner: account)
                communityReady = workshop.actionAccount == account
            } catch {
                if !Task.isCancelled { message = "Steam 收藏暂时无法连接，请刷新。 " + error.localizedDescription }
            }
        }
    }

    private func toggle(_ kind: SteamItemCommand) {
        guard busy == nil, !loading, let old = states[kind], let owner, owner == workshop.actionAccount else { return }
        busy = kind
        message = nil
        Task {
            defer { busy = nil }
            do {
                try await workshop.changeMembership(kind, enabled: !old, id: id, owner: owner)
                guard owner == workshop.actionAccount else { return }
                states[kind] = !old
                message = kind == .favorite ? (old ? "已从 Steam 收藏移除" : "已加入 Steam 收藏") :
                                            (old ? "已取消订阅，本地文件已保留" : "已在 Steam 订阅")
            } catch is SteamSignInRequired {
                message = "Steam 登录状态已过期，请刷新或在账号页重新登录。"
            } catch {
                states[kind] = nil
                message = error.localizedDescription
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(title).font(.headline)
                    Text("Workshop #" + id).font(.caption).foregroundStyle(.secondary)
                }
                if let owner {
                    Section {
                        ForEach(SteamItemCommand.allCases) { kind in
                            Button { toggle(kind) } label: {
                                HStack {
                                    Label(label(kind), systemImage: kind == .favorite ? "heart" : "plus.circle")
                                    Spacer()
                                    if busy == kind || (loading && states[kind] == nil) { ProgressView() }
                                    else if states[kind] == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                }
                                .frame(minHeight: 44)
                            }
                            .disabled(loading || busy != nil || states[kind] == nil || workshop.actionAccount != owner)
                            .accessibilityIdentifier("steam." + kind.rawValue)
                        }
                    } header: {
                        Text("Steam 账号 · 尾号 " + owner.suffix(6))
                    } footer: {
                        Text("操作会同步到 Steam。壁纸库的星标仅保存在本机，取消订阅会保留下载文件。")
                    }
                }
                if owner == nil {
                    Text("请在「Steam 账号」页扫码登录，即可管理订阅与收藏。")
                } else if communityReady {
                    Label("正在使用当前 Steam 账号", systemImage: "checkmark.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message { Text(message).font(.callout) }
            }
            .navigationTitle("Steam 订阅与收藏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(busy != nil)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("刷新") { refreshID = UUID() }.disabled(loading || busy != nil)
                }
            }
            .task(id: refreshID) { await refresh() }
            .onChange(of: workshop.actionAccount) { _ in refreshID = UUID() }
        }
        .interactiveDismissDisabled(busy != nil)
    }
}

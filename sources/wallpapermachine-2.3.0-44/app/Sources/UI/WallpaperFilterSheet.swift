import SwiftUI

struct WallpaperFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: WallpaperFilters
    let apply: (WallpaperFilters) -> Void
    private func toggle(_ tag: String, required: Bool) -> some View {
        Toggle(WallpaperFilters.label(tag), isOn: Binding(
            get: { required ? draft.required.contains(tag) : !draft.excluded.contains(tag) },
            set: { draft.set(tag, required ? ($0 ? 1 : 0) : ($0 ? 0 : -1)) }))
    }
    private func header(_ name: String, _ tags: [String]) -> some View {
        HStack {
            Text(name)
            Spacer()
            Button("全选") { for tag in tags { draft.set(tag,0) } }
            Button("全不选") { for tag in tags { draft.set(tag,-1) } }
        }.buttonStyle(.borderless)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("仅显示") {
                    ForEach(draft.local ? WallpaperFilters.libraryFeatures : WallpaperFilters.features, id: \.self) {
                        toggle($0, required: true)
                    }
                    if !draft.local { Toggle("隐藏已安装", isOn: $draft.hideInstalled) }
                }
                ForEach(draft.groups) { group in
                    Section {
                        ForEach(group.tags, id: \.self) { toggle($0, required: false) }
                    } header: { header(group.id, group.tags) }
                }
                Section {
                    ForEach(WallpaperFilters.genres, id: \.self) { tag in
                        HStack {
                            Text(WallpaperFilters.label(tag))
                            Spacer()
                            Picker(tag, selection: Binding(
                                get: { draft.required.contains(tag) ? 1 : (draft.excluded.contains(tag) ? -1 : 0) },
                                set: { draft.set(tag,$0) })) {
                                Text("不限").tag(0)
                                Text("包含").tag(1)
                                Text("排除").tag(-1)
                            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 220)
                        }
                    }
                } header: { header("标签", WallpaperFilters.genres) }
            }
            .navigationTitle(draft.local ? "筛选壁纸库" : "筛选创意工坊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .bottomBar) { Button("恢复默认") { draft = .init(local: draft.local) } }
                ToolbarItem(placement: .confirmationAction) { Button("应用 (\(draft.count))") { apply(draft); dismiss() } }
            }
        }
    }
}

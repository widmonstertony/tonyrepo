import SwiftUI

struct ScreenSaverSettings: View {
    @ObservedObject var library: WallpaperLibraryStore
    @State private var previewMessage = ""
    private var ready: Bool {
        library.settings.enabled && library.settings.showOnLockScreen &&
        !library.settings.activeWallpaperPath.isEmpty
    }
    private func bind<T>(_ key: WritableKeyPath<WallpaperGlobalSettings,T>) -> Binding<T> {
        Binding(get: { library.settings[keyPath:key] }, set: {
            library.settings[keyPath:key] = $0
            library.saveSettings()
        })
    }
    var body: some View {
        Form {
            Section {
                mode(0,"关闭","按系统设置自动熄屏","power")
                mode(1,"常亮锁屏","保留时钟、通知和壁纸互动","clock")
                mode(2,"沉浸式屏保","全屏显示壁纸，轻点互动，双击退出","rectangle.expand.vertical")
            } header: { Text("锁屏亮起时") }
            if !ready {
                Section { Label("请先在壁纸库将动态壁纸应用到锁屏。",systemImage:"info.circle") }
            }
            if library.settings.saverMode != 0 {
                Section {
                    Toggle("仅接通电源时启用",isOn:bind(\.saverChargingOnly))
                    if library.settings.saverMode == 2 {
                        Picker("锁屏闲置后进入",selection:bind(\.saverDelay)) {
                            Text("立即").tag(0)
                            Text("15 秒").tag(15)
                            ForEach([1,3,5,10],id:\.self) { Text("\($0) 分钟").tag($0*60) }
                        }
                    }
                    Picker("最长常亮时间",selection:bind(\.saverMinutes)) {
                        ForEach([5,15,30,60,120],id:\.self) { Text("\($0) 分钟").tag($0) }
                        Text("不限时").tag(0)
                    }
                    Toggle("夜间调暗画面",isOn:bind(\.saverNight))
                } footer: {
                    Text("等待进入沉浸模式时显示常亮锁屏。夜间 22:00 至次日 07:00 降低画面亮度，场景帧率上限降至 15 FPS。声音和轮播沿用现有设置。")
                }
            }
            Section {
                Button { library.armSaverPreview(); previewMessage = library.lastStatusBanner ?? "" } label: {
                    Label("试用两种模式 1 分钟",systemImage:"play.circle")
                }
                .disabled(!ready)
                .accessibilityIdentifier("wallpaper.saver.preview")
                if !previewMessage.isEmpty {
                    Text(previewMessage).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("点试用后，5 分钟内锁屏并点亮一次。先显示常亮锁屏，20 秒后进入沉浸模式。试用无需接电，不改变上方设置。")
            }
            Section {
                Label("按电源键可随时熄屏。双击壁纸可结束本次屏保，恢复普通锁屏。",systemImage:"hand.tap")
                Label("温度较高时调暗画面，场景降到每秒 6 帧，视频和网页暂停。温度达到临界值、开启低电量模式或电量过低时停止常亮。",systemImage:"battery.50")
            }.font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("屏幕保护程序")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func mode(_ id:Int,_ title:String,_ subtitle:String,_ icon:String) -> some View {
        Button { library.settings.saverMode = id; library.saveSettings(cancelSaverPreview:true); previewMessage = "" } label: {
            HStack(spacing:12) {
                Image(systemName:icon).frame(width:25)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).foregroundStyle(.primary)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                if library.settings.saverMode==id { Image(systemName:"checkmark").foregroundStyle(Color.accentColor) }
            }.padding(.vertical,4).frame(minHeight:46).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("wallpaper.saver.mode.\(id)")
        .accessibilityAddTraits(library.settings.saverMode==id ? .isSelected : [])
    }
}

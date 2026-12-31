# Tony Repo — TrollStore Apps & Rootless APT Source

[中文插件目录](#中文插件目录) · [English catalog](#packages) · [Package IDs and dependencies / 包名与依赖](#package-metadata)

Tony Repo offers 19 packages for rootless iPhones and iPads. Check the device and OS listed for each package before installing.

## 插件源码快照

以下目录记录开发时的源码版本
安装包以 [Tony Repo](https://widmonstertony.github.io/tonyrepo/) 的索引为准

| 项目 | 源码版本 | 说明 |
| --- | --- | --- |
| iOS MCP SafeCapture | [1.0.0](sources/iosmcp-safecapture-1.0.0/) | 包含本机测试和第三方授权声明 |
| Tony Native Network Speed | [1.1.5](sources/native-network-speed-1.1.5/) | 复用上一版设置组件 |
| Tony GameMode | [1.0.0-4](sources/gamemode-1.0.0-4/) | 图标更新前的源码 |
| Tony WallpaperMachine | [2.3.0-44](sources/wallpapermachine-2.3.0-44/) | [渲染器构建依赖](sources/wallpapermachine-2.3.0-44/engine/README.md) 需另行准备 |
| Tony WindowBoost | [3.6.1~beta7](sources/windowboost-3.6.1-beta7/) | 测试版源码 |
| ChargeLimitControl | [1.1.0-7](sources/chargelimit-1.1.0-7/) | 尚未发布的开发版源码 |

Build these snapshots in a disposable checkout
Some packaging scripts also write the local package index
See the [catalog workflow](tools/CATALOG.md) for the separate publication checks

## 独立应用 · TrollStore Apps

<img src="apps/madeira/icon.png" width="64" alt="Madeira">

**[Tony WinPad 0.3.31 · iPadOS 16 / 17 · r79](apps/madeira/)**

在 iPad 上运行 Windows 程序。r79 测试版使用 Wine 12.0-rc3，支持 Steam 后台与锁屏续传，更新网易和《光·遇》封面，提供实验性 iOS 16 插帧。《剑星》部分场景仍缺地面。请先备份，再用 TrollStore 覆盖安装。

[下载 IPA · 363 MiB](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.79/Tony-WinPad-0.3.31-Wine12-rc3-r79.ipa) · [Release & installation](https://github.com/widmonstertony/tonyrepo/releases/tag/madeira-ios16-v0.3.31-tony.79) · [Port source](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.79/Tony-WinPad-0.3.31-Wine12-rc3-r79-source.tar.gz) · [SHA-256](apps/madeira/SHA256SUMS)

<img src="apps/madeira/local-sky.jpg" width="17%" alt="sky"> <img src="apps/madeira/local-fever.jpg" width="17%" alt="fever"> <img src="apps/madeira/local-setup.jpg" width="17%" alt="setup"> <img src="apps/madeira/local-dx11.jpg" width="17%" alt="dx11"> <img src="apps/madeira/local-dx12.jpg" width="17%" alt="dx12">

## Rootless APT

**Repository URL**

```text
https://widmonstertony.github.io/tonyrepo/
```

Add the URL to Sileo or Zebra and refresh sources.

[Add to Sileo](sileo://source/https://widmonstertony.github.io/tonyrepo/) ·
[Add to Zebra](zbra://sources/add/https://widmonstertony.github.io/tonyrepo/) ·
[Open repository page](https://widmonstertony.github.io/tonyrepo/)

## Packages

[MCP](#mcp-tools) · [Desktop](#desktop-and-multitasking) · [Battery and display](#battery-display-and-buttons) · [Network](#network-and-web) · [Games](#games) · [Virtual machines](#virtual-machines-and-compatibility)

Use Sileo or Zebra to install dependencies and receive updates. Each GitHub download links to the listed version. Source snapshots are labeled separately and may be older.

### MCP tools

- **WeChat MCP** `0.8.3-2` · iOS / iPadOS 16–17<br>
  Connect an MCP client to WeChat without installing iOS MCP. The 25 tools cover paginated chat history, the share inbox, drafts that require confirmation, delivery checks, text and photo posts to Moments, and background tasks. Live events use SSE. Open **Settings → WeChat MCP** to check the service, copy the configuration or scan the QR code. Source is private. Update in place and reopen WeChat. If prompted in Settings, confirm that the original account is signed in.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wechatmcp_0.8.3-2_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/wechatmcp.html) · [Screenshot (0.8.2-1)](assets/screenshots/wechatmcp.jpg)

- **iOS MCP SafeCapture** `1.0.0` · iOS / iPadOS 16–17 · iOS MCP 1.2.7<br>
  Encodes iOS MCP screenshots as JPEG in software with a bounded workload to reduce stalls during capture. Requires the exact iOS MCP version listed above.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.iosmcp-safecapture_1.0.0_iphoneos-arm64.deb)

- **iOS MCP SafeVision** `1.0.1` · iOS MCP · iPadOS 16 (arm64e)<br>
  Moves Vision text recognition into a separate worker. An OCR failure is less likely to freeze or restart SpringBoard. The package declares firmware 16–17, but its documented target is iPadOS 16 on arm64e.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.iosmcp-safevision_1.0.1_iphoneos-arm64.deb) · [Packaging script 1.0.1](sources/iosmcp-safevision-1.0.1/)

### Desktop and multitasking

- **Tony WallpaperMachine** `2.3.0-44+icons2` · iOS / iPadOS 16–17<br>
  Sign in to Steam by QR code, browse the Workshop, subscribe, save favorites and download wallpapers. Preview video, web and scene wallpapers full screen, edit properties and build playlists. Both the Home Screen and Lock Screen support sound and touch. You can keep the Lock Screen awake or switch to a screensaver. Playback can pause automatically when you open a full-screen app or game. For local imports, use `/var/mobile/Media/WallpaperMachine/`.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wallpapermachine_2.3.0-44+icons2_iphoneos-arm64.deb) · [Source snapshot 1.0.0](sources/wallpapermachine-1.0.0/) · [Scene preview](assets/screenshots/wm-preview.jpg) · [Library](assets/screenshots/wm-library.jpg) · [Video](assets/screenshots/wm-video.jpg) · [Settings](assets/screenshots/wallpapermachine.jpg)

- **Tony WindowBoost** `3.6.1` · iOS / iPadOS 16–17<br>
  Choose Enter Slide Over on iPad to keep a window on top. Its controls stay interactive when you switch apps. Slide Over moves the window out of its group. In Stage Manager, drag an icon from the Dock or App Library to an edge arrow to create a Slide Over window. Drag the corner to resize live. Fit a wide layout into a narrow window or link two windows and drag their divider to resize both. Tap the divider to exit. In supported older iPad apps, lists use the available height and fixed-width columns scale proportionally as you widen the window. Narrow windows prioritize the main list. Both sidebars appear when space permits. To switch apps, drag an icon from the Dock onto the top of the Slide Over window or onto its edge arrow when hidden. Drag the inner bottom corner to adjust width and height independently. Drag the top to switch sides or release in the middle to exit. Swipe off screen to hide the window and pull it back from the arrow. Regular windows can still resize from any corner and restore from full screen. On iPhone, resize and reposition supported apps. WindowBoost also offers Pin in This Group. It preserves the group, but the first tap may only activate the window.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.windowboost_3.6.1_iphoneos-arm64.deb) · [6 screenshots and guide](https://widmonstertony.github.io/tonyrepo/depictions/windowboost.html) · [Earlier source 3.2.1-1](sources/windowboost-1.1.0/)<br>
  <a href="https://widmonstertony.github.io/tonyrepo/depictions/windowboost.html"><img src="assets/screenshots/wb-menu.jpg" width="360" alt="Menu"></a>

- **Tony MacPointer** `1.0.7-1+icons2` · iPadOS 16–17 · mouse or trackpad<br>
  Choose a black or white arrow and adjust its size and rotation. This release fixes the extra arrow at screen center, sharpens the moving pointer and removes the circle that followed a click.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.macpointer_1.0.7-1+icons2_iphoneos-arm64.deb) · [Source snapshot 1.0.7](sources/macpointer-1.0.7/) · [Screenshot](assets/screenshots/macpointer.jpg)

- **Tony ProTools** `1.0.0-1+icons2` · iPadOS 16–17<br>
  Keep selected downloaders, file managers and terminals active in the background. Set 60 or 120 Hz per app on supported displays, lock the microphone input and shorten UI transitions. Transition changes skip games, video playback and VirtualMac.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.protools_1.0.0-1+icons2_iphoneos-arm64.deb) · [Source snapshot 1.0.0](sources/protools-1.0.0/) · [Screenshot](assets/screenshots/protools.jpg)

### Battery, display and buttons

- **ChargeLimitControl** `1.1.0-5+icons2` · iOS / iPadOS 16–17<br>
  In Settings → Charge Limit, set the stop and recharge thresholds. Charging stops at 80% and resumes at 75% by default. Check battery health, cycles, current, power and bypass status, or allow one charge to 100%. The displayed percentage can vary. If an accessory warning appears in manual current-blocking mode, select bypass and check the connection.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.chargelimit_1.1.0-5+icons2_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/chargelimit.html) · [Source snapshot 1.1.0](sources/chargelimit-1.1.0/) · [Screenshot](assets/screenshots/chargelimit.jpg)

- **ThermalLightControl** `3.9.6-2+icons2` · iOS / iPadOS 16–17 · Dopamine<br>
  One package for iPhone and iPad. On iPhone, check battery temperature, thermal state, actual brightness and panel limit, and optionally restore brightness after cooling. On iPad, view and adjust brightness limits. The panel limit and actual brightness appear separately. Save your work and shut down VirtualMac before restarting userspace.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.thermalcontrol_3.9.6-2+icons2_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/thermallight.html) · [Source snapshot 3.9.4](sources/thermallight-3.9.4/) · [Screenshot](assets/screenshots/thermalcontrol.jpg)

- **Tony Reverse Volume Keys** `1.0.1+settings3` · iPad7,2 · iPadOS 17.7.11<br>
  Swap the hardware volume buttons in landscape and keep their normal behavior in portrait. Follows the orientation of the display even when an app stays in portrait. Install separately from the network speed indicator.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.reversevolume_1.0.1+settings3_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/reverse-volume.html) · [Source snapshot 1.0.1](sources/reverse-volume-1.0.1/README.md) · [Screenshot](assets/screenshots/reversevolume.jpg)

### Network and web

- **Tony Native Network Speed** `1.1.5` · iPad14,6 · 16.1 / iPad7,2 · 17.7.11<br>
  Shows one live download and upload indicator in the status bar. On iPadOS 16.1 it follows the visible bar into full-screen apps even when Stage Manager is off. Other model and OS combinations stay inactive. Follow the manual SpringBoard restart prompt after installation.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.netstatus_1.1.5_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/native-network-speed.html) · [Source snapshot 1.1.4](sources/native-network-speed-1.1.4/README.md) · [Screenshot](assets/screenshots/netstatus.jpg)

- **TonTon P2PGuard** `0.6.2-24.1` · iOS / iPadOS 16.1–16.x or 17.7.11<br>
  Select apps to filter plaintext BitTorrent over TCP and uTP locally. Review blocked uploads, downloads and estimated connection regions. No apps are selected initially. Encrypted traffic may pass. Back up your data and remove the old IPA before switching to the package.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.p2pguard_0.6.2-24.1_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/p2pguard.html) · [Release notes](https://github.com/widmonstertony/thunder-guard/releases/tag/mobile-v0.6.2-b24.1) · [Screenshot](assets/screenshots/p2pguard.jpg)

- **Tony Web & Login Compat** `1.2.0-1` · iOS / iPadOS 16–17<br>
  Adds missing web APIs used by some sites and sign-in pages in Safari and WKWebView, including popovers, stylesheets, URL parsing and newer JavaScript methods. The included loader needs no additional source or separate Polyfills installation. You can keep an existing copy of Polyfills. Reopen the affected app after installation. Some APIs have partial support.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.webcompat_1.2.0-1_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/webcompat.html) · [Source snapshot 1.1.0](sources/webcompat-1.1.0/)

### Games

- **Tony GameMode** `1.0.0-4+icons2` · iPadOS 16–17<br>
  Prioritize the foreground game and reduce scheduling priority for background work such as indexing and photo analysis. Supports automatic detection, including supported mainland China releases, and manual activation via Settings or `gamemodectl`.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.gamemode_1.0.0-4+icons2_iphoneos-arm64.deb) · [Source snapshot 1.0.0](sources/gamemode-1.0.0/) · [Screenshot](assets/screenshots/gamemode.jpg)

- **GO Info (GO 信息显示)** `0.6.34+icons2` · iOS / iPadOS 15+ · preview<br>
  Shows Pokémon GO IVs and stats on catch, storage and detail screens, with shiny and size indicators. Includes a Discord panel, route editing, round trips, Android route import, GPX exchange and joystick speed controls. Open **Settings → GO 信息显示**. Source is private.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/local.pogo.go-info_0.6.34+icons2_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/go-info.html) · [Screenshot](assets/screenshots/go-info.jpg)

- **Clash Stability** `1.2.8` · Clash of Clans · selected Dopamine devices<br>
  Addresses startup stability for Clash of Clans. The installer checks the device, OS and jailbreak build. Supported profiles include iPad14,6 on 16.1, iPad7,2 on 17.7.11 and iPhone10,6 on 16.7.16. Dopamine 3.0.13 is supported on verified builds, with legacy profiles for 3.0.11 on iPad14,6 and 3.0.10 on iPad7,2. Reopen the game after installation.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.clashstability_1.2.8_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/clash-stability.html)

### Virtual machines and compatibility

- **Virtual Mac** `2:1.2.3+609.pause2` · M1 / M2 iPad · iPadOS 14.5–16.3.1<br>
  This modified MIT-licensed Virtual Mac build pauses a running virtual machine in memory and resumes it from the same state. The menu refreshes after startup when pausing becomes available. Requires an upstream-compatible iPad. Incompatible with iPadOS 16.4 and later.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.mac.virtual_1.2.3+609.pause2_all.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/virtualmac-pause.html) · [Source patch](patches/virtualmac-pause-resume-fdc20fd.patch)

- **VirtualMac Audio Stability Fix** `1.0.2` · VirtualMac · iPadOS 16<br>
  Restores microphone and speaker audio after media-service interruptions and addresses an iPadOS 16.1 crash when media controls close. Requires an existing compatible VirtualMac installation. Close VirtualMac before installing or upgrading.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.virtualmac.mediaexperiencefix_1.0.2_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/virtualmac-mediaexperiencefix.html)

- **Shadow 3 Compatibility Pin** `2.0.1` · Rootless iOS / iPadOS · Shadow 3.7.6<br>
  Sets an APT version preference for HookKit 3.0.5-1 to keep Shadow 3.7.6 compatible. This affects future HookKit upgrades. Shadow and HookKit are separate packages.<br>
  [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.shadowcompatpin_2.0.1_iphoneos-arm64.deb) · [Source snapshot 2.0.1](sources/shadow-compat-pin-2.0.1/)

## Grass Mac Browser

The native Universal 2 macOS client is maintained in the separate
[`widmonstertony/newt66y-mac-universal`](https://github.com/widmonstertony/newt66y-mac-universal)
repository. One package runs natively on both Intel (`x86_64`) and Apple
silicon (`arm64`) Macs.

[Download v1.4.0](https://github.com/widmonstertony/newt66y-mac-universal/releases/tag/v1.4.0) ·
[Bilingual installation guide](https://github.com/widmonstertony/newt66y-mac-universal#readme)

## NewT66y 2.3.7 local universal builder

This repository does **not** redistribute NewT66y, its IPA, app bundle, icon, or a
package containing the app. The public builder only repackages a copy that the
user has lawfully obtained into either a universal iPad/PlayCover IPA or a
rootless jailbreak package on the user's Mac. The generated app includes the
original NewTWebFix navigation, input, Touch Bar, and VidCatch download bridge.

1. Download or clone this repository on a Mac.
2. Put your own `1024app_ios_2.3.7.ipa` beside
   `tools/newt66y-local-builder/Build-NewT66y.command`, or drag the IPA onto that
   command file in Terminal.
3. Run `Build-Universal-IPA.command` for one IPA that can be installed on iPad
   and imported by PlayCover 3.1.0, or run `Build-NewT66y.command` for a
   rootless `.deb`.
4. Install the locally generated result only on your own device. On iPad,
   downloaded videos appear under `Files > On My iPad > 小草补丁V8 > VidCatch`.

Full instructions and the legal/provenance notice are in
[`tools/newt66y-local-builder/README.md`](tools/newt66y-local-builder/README.md).
The generated package is intentionally ignored by Git and must not be committed
to this public repository.

> Sustained high brightness at elevated temperatures increases power consumption,
> display wear, and overheating risk. Monitor device temperature and disable
> ThermalLightControl if the device becomes unusually hot.

---

## 中文插件目录

[MCP 工具](#mcp-工具) · [桌面](#桌面与多任务) · [电池与屏幕](#电池与屏幕) · [网络](#网络与网页) · [游戏](#游戏) · [虚拟机](#虚拟机与兼容性) · [包名与依赖](#package-metadata)

Tony Repo 收录了 19 个适用于 Rootless 越狱设备的软件包。请先核对每项标注的机型和系统版本。使用 Sileo 或 Zebra 安装可一并处理依赖和后续更新。GitHub 直链下载的是标注版本的安装包，源码快照可能早于安装包。

软件源地址 `https://widmonstertony.github.io/tonyrepo/`

[一键添加到 Sileo](sileo://source/https://widmonstertony.github.io/tonyrepo/) ·
[一键添加到 Zebra](zbra://sources/add/https://widmonstertony.github.io/tonyrepo/) ·
[打开软件源页面](https://widmonstertony.github.io/tonyrepo/)

### MCP 工具

- **WeChat MCP** `0.8.3-2` · iOS / iPadOS 16–17<br>
  独立运行，无需安装 iOS MCP。提供 25 个工具和实时消息事件流，可分页查看聊天记录、处理分享收件箱、确认发送草稿、核对投递状态、发布图文朋友圈和查询后台任务。在「设置 → WeChat MCP」查看连接状态、复制配置或扫码接入。源码保持私有。 直接升级后重新打开微信。若设置页提示「确认旧数据归属」，请先确认已登录原账号。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wechatmcp_0.8.3-2_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/wechatmcp.html) · [实机截图 (0.8.2-1)](assets/screenshots/wechatmcp.jpg)

- **iOS MCP SafeCapture** `1.0.0` · iOS / iPadOS 16–17 · 仅配合 iOS MCP 1.2.7<br>
  负责 iOS MCP 截图。通过软件编码 JPEG 并限制单次处理量，降低截图卡住的风险。需要指定版本的 iOS MCP。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.iosmcp-safecapture_1.0.0_iphoneos-arm64.deb)

- **iOS MCP SafeVision** `1.0.1` · iOS MCP · iPadOS 16（arm64e）<br>
  负责 iOS MCP 截图后的文字识别。把 Vision OCR 放到独立进程，降低识别卡住或崩溃时影响主屏幕的风险。安装依赖允许 16–17，说明中明确适配的是 iPadOS 16 的 arm64e 设备。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.iosmcp-safevision_1.0.1_iphoneos-arm64.deb) · [打包脚本 1.0.1](sources/iosmcp-safevision-1.0.1/)

### 桌面与多任务

- **Tony WallpaperMachine** `2.3.0-44+icons2` · iOS / iPadOS 16–17<br>
  扫码登录 Steam，浏览创意工坊，订阅、收藏和下载壁纸。支持视频、网页和场景壁纸，可全屏预览、编辑属性、创建播放列表。主屏和锁屏支持声音与触摸，锁屏还可常亮或进入屏保。全屏应用和游戏可自动暂停播放。本地导入目录为 `/var/mobile/Media/WallpaperMachine/`。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wallpapermachine_2.3.0-44+icons2_iphoneos-arm64.deb) · [源码快照 1.0.0](sources/wallpapermachine-1.0.0/) · [场景预览](assets/screenshots/wm-preview.jpg) · [壁纸库](assets/screenshots/wm-library.jpg) · [视频预览](assets/screenshots/wm-video.jpg) · [系统设置](assets/screenshots/wallpapermachine.jpg)

- **Tony WindowBoost** `3.6.1` · iOS / iPadOS 16–17<br>
  在 iPad 上选「进入侧拉」，让窗口保持在其他 App 上方。切换 App 后，仍能直接点按侧拉窗口里的按钮。 进入侧拉时，所选窗口会离开原分组。在台前调度中，从程序坞或 App 资源库把图标拖到屏幕边缘箭头，即可创建侧拉窗口。拖动窗口边角可实时调整大小。选「适配窄窗」等比显示宽布局，选「与当前应用并排」后拖动中间的分隔条可同时调整两侧宽度，轻点分隔条退出。在支持的旧版 iPad App 里，列表高度随窗口调整。窄窗优先显示主列表，拉宽后中栏等比放大，空间足够时显示两侧栏。要换 App，从程序坞把图标拖到侧拉窗口顶部，或拖到收起后的屏幕边缘箭头。拖动侧拉窗口的内侧底角，分别调节宽和高。拖顶部换边，向外滑动收起，从箭头拉回。拖到屏幕中间松手可退出。普通窗口仍可从四角缩放、全屏还原。iPhone 支持在兼容 App 中调整窗口大小和位置。插件另提供「在当前组置顶」，保留原分组。切回时，第一次轻点可能只会激活窗口。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.windowboost_3.6.1_iphoneos-arm64.deb) · [6 张实机截图与说明](https://widmonstertony.github.io/tonyrepo/depictions/windowboost.html) · [历史源码 3.2.1-1](sources/windowboost-1.1.0/)<br>
  <a href="https://widmonstertony.github.io/tonyrepo/depictions/windowboost.html"><img src="assets/screenshots/wb-menu.jpg" width="360" alt="窗口菜单"></a>

- **Tony MacPointer** `1.0.7-1+icons2` · iPadOS 16–17 · 鼠标或触控板<br>
  支持黑白箭头、大小和方向校准。修复了屏幕中央多出的箭头、移动时的模糊和单击后跟随鼠标的圆圈。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.macpointer_1.0.7-1+icons2_iphoneos-arm64.deb) · [源码快照 1.0.7](sources/macpointer-1.0.7/) · [实机截图](assets/screenshots/macpointer.jpg)

- **Tony ProTools** `1.0.0-1+icons2` · iPadOS 16–17<br>
  为下载器、文件管理器和终端等应用保持后台任务。在支持的屏幕上按应用选择 60 或 120 Hz，锁定麦克风输入源，并加快界面切换。动画调整会避开游戏、视频播放和 VirtualMac。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.protools_1.0.0-1+icons2_iphoneos-arm64.deb) · [源码快照 1.0.0](sources/protools-1.0.0/) · [实机截图](assets/screenshots/protools.jpg)

### 电池与屏幕

- **ChargeLimitControl** `1.1.0-5+icons2` · iOS / iPadOS 16–17<br>
  在「设置 → 充电上限」调整停充和回充阈值，默认分别为 80% 和 75%。查看电池健康度、循环次数、电流、功率和旁路状态，或允许本次充到 100%。系统显示的电量可能有偏差。手动禁流时如出现配件提示，可改用旁路并检查连接。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.chargelimit_1.1.0-5+icons2_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/chargelimit.html) · [源码快照 1.1.0](sources/chargelimit-1.1.0/) · [实机截图](assets/screenshots/chargelimit.jpg)

- **ThermalLightControl** `3.9.6-2+icons2` · iOS / iPadOS 16–17 · Dopamine<br>
  iPhone 和 iPad 共用一个安装包。手机可查看电池温度、热状态、实际亮度和面板上限，并选择降温后恢复亮度。iPad 可查看和调整亮度限制。面板上限与当前亮度分开显示。重启用户空间前请先保存工作并关闭 VirtualMac。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.thermalcontrol_3.9.6-2+icons2_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/thermallight.html) · [源码快照 3.9.4](sources/thermallight-3.9.4/) · [实机截图](assets/screenshots/thermalcontrol.jpg)

- **Tony Reverse Volume Keys** `1.0.1+settings3` · 仅 iPad7,2 · iPadOS 17.7.11<br>
  横屏时对调实体音量键，竖屏时保持原方向。按整个屏幕的朝向判断，即使窗口内的应用保持竖屏也能区分。与网速显示插件分开安装。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.reversevolume_1.0.1+settings3_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/reverse-volume.html) · [源码快照 1.0.1](sources/reverse-volume-1.0.1/README.md) · [实机截图](assets/screenshots/reversevolume.jpg)

### 网络与网页

- **Tony Native Network Speed** `1.1.5` · iPad14,6 · 16.1 或 iPad7,2 · 17.7.11<br>
  在系统状态栏显示一组实时下载和上传速度。iPadOS 16.1 关闭台前调度后，全屏 App 也能跟随可见的状态栏显示网速。只对上述机型和系统组合生效。安装后按提示手动重载 SpringBoard。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.netstatus_1.1.5_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/native-network-speed.html) · [源码快照 1.1.4](sources/native-network-speed-1.1.4/README.md) · [实机截图](assets/screenshots/netstatus.jpg)

- **TonTon P2PGuard** `0.6.2-24.1` · iOS / iPadOS 16.1–16.x 或 17.7.11<br>
  按应用过滤明文 BitTorrent 流量，支持 TCP 与 uTP，可查看上传和下载拦截次数及连接地区估算。首次安装需自行选择应用，加密流量可能无法识别。从旧 IPA 迁移时先保留数据并卸载旧版。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.p2pguard_0.6.2-24.1_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/p2pguard.html) · [版本说明](https://github.com/widmonstertony/thunder-guard/releases/tag/mobile-v0.6.2-b24.1) · [实机截图](assets/screenshots/p2pguard.jpg)

- **Tony Web & Login Compat** `1.2.0-1` · iOS / iPadOS 16–17<br>
  为 Safari 和应用内网页补充部分登录页所需的弹出层、样式表、网址解析及新版 JavaScript 接口。自带加载器，无需添加其他源或另装 Polyfills，已有 Polyfills 可保留。安装后重新打开相关应用。部分接口仅提供基础兼容。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.webcompat_1.2.0-1_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/webcompat.html) · [源码快照 1.1.0](sources/webcompat-1.1.0/)

### 游戏

- **Tony GameMode** `1.0.0-4+icons2` · iPadOS 16–17<br>
  优先调度前台游戏，降低后台索引、照片分析等任务的优先级。可自动识别游戏，包括已支持的国服版本，也可通过系统设置或 `gamemodectl` 手动开启。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.gamemode_1.0.0-4+icons2_iphoneos-arm64.deb) · [源码快照 1.0.0](sources/gamemode-1.0.0/) · [实机截图](assets/screenshots/gamemode.jpg)

- **GO 信息显示** `0.6.34+icons2` · iOS / iPadOS 15+ · 预览版<br>
  在 Pokémon GO 捕捉画面、背包和详情页显示 IV 百分比、攻防体及闪光和体型提示。提供 Discord 面板、路线编辑、往返循环、Android 路线导入、GPX 导入导出和摇杆调速。入口在「设置 → GO 信息显示」。源码保持私有。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/local.pogo.go-info_0.6.34+icons2_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/go-info.html) · [实机截图](assets/screenshots/go-info.jpg)

- **Clash Stability** `1.2.8` · 部落冲突 · 限指定 Dopamine 设备<br>
  改善《部落冲突》启动稳定性。安装器会检查机型、系统和越狱版本，支持的组合包括 iPad14,6 搭配 16.1、iPad7,2 搭配 17.7.11、iPhone10,6 搭配 16.7.16。三种机型均限已验证的 Dopamine 3.0.13 构建，另保留 iPad14,6 的 3.0.11 和 iPad7,2 的 3.0.10 适配。具体限制见安装说明，安装后重新打开游戏即可。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.clashstability_1.2.8_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/clash-stability.html)

### 虚拟机与兼容性

- **Virtual Mac** `2:1.2.3+609.pause2` · M1 / M2 iPad · iPadOS 14.5–16.3.1<br>
  基于 MIT 许可的 Virtual Mac 修改版。可将运行中的虚拟机暂停在内存中，随后从原状态继续。虚拟机启动后菜单会自动刷新可用操作。仅限上游支持的 iPad，系统须低于 iPadOS 16.4。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.mac.virtual_1.2.3+609.pause2_all.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/virtualmac-pause.html) · [源码补丁](patches/virtualmac-pause-resume-fdc20fd.patch)

- **VirtualMac Audio Stability Fix** `1.0.2` · VirtualMac · iPadOS 16<br>
  在媒体服务中断后恢复麦克风与扬声器，并处理 iPadOS 16.1 关闭媒体控制时可能导致虚拟机退出的问题。需要已安装兼容的 VirtualMac，安装或升级补丁前先关闭虚拟机。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.virtualmac.mediaexperiencefix_1.0.2_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/virtualmac-mediaexperiencefix.html)

- **Shadow 3 Compatibility Pin** `2.0.1` · Rootless iOS / iPadOS · Shadow 3.7.6<br>
  通过 APT 版本偏好将 HookKit 固定在 3.0.5-1，维持与 Shadow 3.7.6 的兼容性。该设置会影响后续 HookKit 更新，Shadow 和 HookKit 需单独安装。<br>
  [从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.shadowcompatpin_2.0.1_iphoneos-arm64.deb) · [源码快照 2.0.1](sources/shadow-compat-pin-2.0.1/)

> 高温下持续使用高亮度会增加耗电、屏幕损耗和过热风险。设备异常发热时，请停用 ThermalLightControl。

## 小草 Mac 浏览器

原生 Universal 2 macOS 客户端已放在独立的
[`widmonstertony/newt66y-mac-universal`](https://github.com/widmonstertony/newt66y-mac-universal)
仓库。同一个安装包同时原生支持 Intel (`x86_64`) 与 Apple silicon
(`arm64`) Mac。

[下载 v1.4.0](https://github.com/widmonstertony/newt66y-mac-universal/releases/tag/v1.4.0) ·
[中英文安装说明](https://github.com/widmonstertony/newt66y-mac-universal#readme)

## NewT66y 2.3.7 本地通用构建工具

本仓库**不提供或再分发**小草/NewT66y 的 IPA、App、图标或包含 App 的安装包。
公开内容只有原创打包脚本；用户必须在自己的 Mac 上提供自己合法取得的
`1024app_ios_2.3.7.ipa`。脚本可以在本地生成一份同时供 iPad 与 PlayCover 3.1.0
使用的通用 IPA，或者生成 rootless `.deb`。生成的 App 包含 NewTWebFix 的导航、
输入、Touch Bar 与 VidCatch 下载桥接；iPad 下载文件保存在“文件 > 在我的 iPad 上
> 小草补丁V8 > VidCatch”。

请阅读
[`tools/newt66y-local-builder/README.md`](tools/newt66y-local-builder/README.md)
中的完整操作步骤。生成的 `.deb` 已被 Git 忽略，只能传到自己的设备本地安装，
不得提交到本公开仓库。

## Package metadata

<details>
<summary>Package IDs, architectures and dependencies · 查看包名、架构与依赖</summary>

[APT index · 软件包索引](Packages)

| Package · 安装包 | ID · 包名 | CPU · 架构 | Depends · 声明的依赖 |
| --- | --- | --- | --- |
| WeChat MCP | `com.tony.wechatmcp` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit, libssl3, preferenceloader` |
| iOS MCP SafeCapture | `com.tony.iosmcp-safecapture` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit, com.witchan.ios-mcp (= 1.2.7)` |
| iOS MCP SafeVision | `com.tony.iosmcp-safevision` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate` |
| Tony WallpaperMachine | `com.tony.wallpapermachine` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader` |
| Tony WindowBoost | `com.tony.windowboost` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader` |
| Tony MacPointer | `com.tony.macpointer` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader` |
| Tony ProTools | `com.tony.protools` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader` |
| ChargeLimitControl | `com.tony.chargelimit` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), preferenceloader` |
| ThermalLightControl | `com.tony.thermalcontrol` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), ellekit (>= 1.2), preferenceloader, dopamine-basebin-link` |
| Tony Reverse Volume Keys | `com.tony.reversevolume` | `iphoneos-arm64` | `firmware (>= 17.7.11), firmware (<< 17.7.12), mobilesubstrate, preferenceloader` |
| Tony Native Network Speed | `com.tony.netstatus` | `iphoneos-arm64` | `firmware (>= 16.1), firmware (<< 18.0), mobilesubstrate, preferenceloader` |
| TonTon P2PGuard | `com.tony.p2pguard` | `iphoneos-arm64` | `firmware (>= 16.1), firmware (<< 17.0) \| firmware (= 17.7.11), uikittools, launchctl` |
| Tony Web & Login Compat | `com.tony.webcompat` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate (>= 0.9.5000)` |
| Tony GameMode | `com.tony.gamemode` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), preferenceloader` |
| GO 信息显示 | `local.pogo.go-info` | `iphoneos-arm64` | `ellekit (>= 1.2), preferenceloader (>= 2.2.8), firmware (>= 15.0), launchctl` |
| Clash Stability | `com.tony.clashstability` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 18.0), mobilesubstrate, coreutils` |
| Virtual Mac | `com.mac.virtual` | `all` | `firmware (>= 14.5), firmware (<< 16.4), ellekit \| org.coolstar.libhooker` |
| VirtualMac Audio Stability Fix | `com.tony.virtualmac.mediaexperiencefix` | `iphoneos-arm64` | `firmware (>= 16.0), firmware (<< 17.0), ellekit` |
| Shadow 3 Compatibility Pin | `com.tony.shadowcompatpin` | `iphoneos-arm64` | — |

</details>


## Software license

Original repository tooling and documentation by widmonstertony may be used, modified and distributed commercially under the [MIT License](LICENSE). Keep the copyright and permission notice in all copies or substantial portions of the software.

Distributed packages, apps, third-party sources, derivative patches and artwork are excluded. Consult their individual licenses and notices before reuse.

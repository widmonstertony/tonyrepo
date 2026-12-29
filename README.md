# Tony Repo — iOS/iPadOS 16–17 Rootless APT Source

Personal APT repository for original jailbreak hacks, fixes, tools, and
experiments by tony. ThermalLightControl supports iOS/iPadOS 16–17 rootless
jailbreaks and can be installed through Sileo or Zebra.

Repository URL:

```text
https://widmonstertony.github.io/tonyrepo/
```

Add the URL to Sileo or Zebra and refresh sources.

[Add to Sileo](sileo://source/https://widmonstertony.github.io/tonyrepo/) ·
[Add to Zebra](zbra://sources/add/https://widmonstertony.github.io/tonyrepo/) ·
[Open repository page](https://widmonstertony.github.io/tonyrepo/)

## Packages

- **WeChat MCP 0.7.13-1** (`com.tony.wechatmcp`) — standalone rootless WeChat MCP daemon, in-process plugin (background keep-alive, share inbox, native contact drafts with two-step confirmation, full paginated chat history, strict delivery state separation, direct text & photo Moments publishing, official WeCom/Official Account channels, persistent background task queue), and native **Settings → WeChat MCP** panel with one-tap copy and live QR code for any LAN computer. The source stays private. [Download .deb from GitHub](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wechatmcp_0.7.13-1_iphoneos-arm64.deb) · [Installation guide](https://widmonstertony.github.io/tonyrepo/depictions/wechatmcp.html)
- **TonTon P2PGuard 0.6.2-24.1** — [Per-app plaintext BitTorrent filtering for iPhone and iPad](https://github.com/widmonstertony/thunder-guard/releases/tag/mobile-v0.6.2-b24.1). [Compatibility and limitations](https://widmonstertony.github.io/tonyrepo/depictions/p2pguard.html).

- **Tony Native Network Speed 1.1.4** — packaging-only manual restart reminders in installation details and Settings, without a restart command or GUI restart finish action. Runtime/filter/existing switch are byte-identical to accepted 1.1.3, including the verified YouTube full-app fix, one live outer label and unchanged CoC. The qualified iPadOS16.1 profile remains; the VM host was not touched. [Source and exact acceptance](sources/native-network-speed-1.1.4/README.md) · [Installation](depictions/native-network-speed.html).
- **Tony Reverse Volume Keys 1.0.1** — separate, optional package for the qualified iPad7,2 / 17.7.11 only. Reverses landscape hardware keys, leaves portrait normal, preserves existing audio/game settings. Not bundled with network speed and not installed on the VM-hosting iPad. [Source and acceptance](sources/reverse-volume-1.0.1/README.md) · [Installation](depictions/reverse-volume.html).
- **Clash Stability 1.2.8** (`com.tony.clashstability`) — one installer automatically selects the verified payload/signature for qualified iPad14,6 / 16.1 (Dopamine 3.0.13 fingerprint-gated CoC, or Dopamine 3.0.11), iPad7,2 / 17.7.11 (Dopamine 3.0.13 fingerprint-gated CoC, or Dopamine 3.0.10), or iPhone10,6 / 16.7.16 (Dopamine 3.0.13 fingerprint-gated CoC) profiles. One injected dylib, device-verified on all three Dopamine 3.0.13 devices with CoC 19.32.24. No respring or changes to the game/other tweaks. One active CoC APT entry; historical accepted rollback files retained. [Download 1.2.8](debs/com.tony.clashstability_1.2.8_iphoneos-arm64.deb) · [Installation](depictions/clash-stability.html).
- **GO 信息显示 / GO Info (preview)** — IV labels, Discord, route editing, Android route import, GPX exchange and a movable joystick with a speed slider and numeric input. Configure under **Settings → GO 信息显示**. Sileo lists the current version. The source stays private. [Compatibility and installation](depictions/go-info.html).
- **ChargeLimitControl 1.1.0-5** (`com.tony.chargelimit`) — universal `arm64 + arm64e` battery charge limiter for iPadOS/iOS 16–17 rootless. Backports iPadOS 18/26 Battery Health (maximum capacity %, cycle count, live mA/W bypass telemetry) and one-tap **Charge to 100% Once** directly into native Settings (`ChargeLimitSettings.bundle`), verified on both `iPad7,2` (`AppleARMPMUCharger`) and `iPad14,6` (`AppleSmartBattery`), zero reboot required. [Installation](depictions/chargelimit.html) · [Source](sources/chargelimit-1.1.0/).
- **ThermalLightControl 3.9.4** (`com.tony.thermalcontrol`) — unified `arm64 + arm64e` update for all iPadOS 16–17 iPads on Dopamine rootless. Adds a native Settings panel (`ThermalLightSettings.bundle`, pure two-level dyld4-safe Mach-O) showing live **Max Full-Blood Nit**, current actual nit, CoreBrightness caps, hook status, and Refresh/Reset buttons; fixes legacy 3.7.x autoload circuit-breaker lockout on `iPad7,2 / 17.7.11`. Save and shut down VirtualMac if running before manually rebooting userspace. [Installation](depictions/thermallight.html) · [Source](sources/thermallight-3.9.4/).
- **iOS MCP SafeVision 1.0.1** (`com.tony.iosmcp-safevision`) — out-of-process Vision OCR worker (`mcp-vision-ocr-worker`) + `IOSMCPSafeVision.dylib` preventing Jetsam/Vision hangs inside `ios-mcp` on iPadOS 16–17 rootless. [Source](sources/iosmcp-safevision-1.0.1/).
- **Tony Web & Login Compat 1.1.0** (`com.tony.webcompat`) — unified lightweight WebKit compatibility polyfills for iPadOS 16–17 Safari (`CSSStyleSheet` constructable stylesheets, `adoptedStyleSheets`, `attachInternals`, `SharedWorker`, Popover, `checkVisibility`, `URL.parse/canParse`, `AbortSignal.any/timeout`, `requestIdleCallback`, `Promise.withResolvers/try`, `Object/Map.groupBy`, ES2025 Set methods, `RegExp.escape`, and ES2023 Array shims) via Polyfills. [Source](sources/webcompat-1.1.0/).
- **Tony GameMode 1.0.0** (`com.tony.gamemode`) — backports iPadOS 18/26 Game Mode to iPadOS 16–17 rootless (`arm64 + arm64e`). Automatically deprioritizes noisy background daemons (`suggestd`, `duetexpertd`, `spotlightknowledged`, `photoanalysisd`, `cloudd`, etc.) while gaming and boosts foreground game CPU scheduling without injecting into SpringBoard or touching VirtualMac; includes native Settings panel and `gamemodectl` CLI. [Source](sources/gamemode-1.0.0/).
- **Tony MacPointer 1.0.0** (`com.tony.macpointer`) — backports iPadOS 26 macOS-style crisp arrow mouse pointer to iPadOS 16–17 rootless (`arm64 + arm64e`). Injects only into `pointeruid` (never SpringBoard or VirtualMac), preserves native I-beam, magnetic button hover morphing, app-icon lift, and auto-hide, with Settings toggle, black/white color style, and size scale. [Source](sources/macpointer-1.0.0/).
- **Tony WindowBoost 1.0.0** (`com.tony.windowboost`) — backports iPadOS 26/27 desktop windowing (>4 simultaneous windows, finer half-screen/free resize grid, Always-On Top Menu Bar with active app name & quick controls) and integrates non-M iPad Stage Manager unlock (replacing `EnableStageManager` on A10X) with automatic VirtualMac protection. [Source](sources/windowboost-1.0.0/).
- **Tony ProTools 1.0.0** (`com.tony.protools`) — backports iPadOS 26/27 Background Tasks keep-alive (for downloaders/Filza/Sileo/terminals), per-app ProMotion 60/120Hz refresh rate control (auto-60Hz for video apps), Audio Input Picker mic lock, and iPadOS 27 snappy UI transitions (skipping VirtualMac, games, and video playback). [Source](sources/protools-1.0.0/).
- **Tony WallpaperMachine iOS 1.0.0** (`com.tony.wallpapermachine`) — Wallpaper Engine for iPadOS/iOS 16–17 rootless (`arm64 + arm64e`), built for compatibility with `widmonstertony/WallpaperMachine` Steam Workshop folders (`/var/mobile/Media/WallpaperMachine/`). Plays Video (`.mp4`/`.mov` hardware VideoToolbox), interactive Web (`.html` with `wallpaperPropertyListener` bridge), and Scene (`.pkg` PKGV container) wallpapers behind Home Screen & Lock Screen icons, coexisting with Stella snowflakes and auto-pausing for apps, VirtualMac, and GameMode; includes built-in live aurora demo wallpaper and native Settings library picker. [Source](sources/wallpapermachine-1.0.0/).
- **Shadow 3 Compatibility Pin 2.0.1** (`com.tony.shadowcompatpin`) — pins `me.jjolano.fmwk.hookkit` at `3.0.5-1` via `/var/jb/etc/apt/preferences.d/tony-hookkit-pin` so Shadow 3.7.6 stays compatible on rootless iOS/iPadOS. [Source](sources/shadow-compat-pin-2.0.1/).
- **VirtualMac Audio Stability Fix 1.0.2** — preserves VirtualMac microphone and speaker support, reactivates audio after media-service interruptions, and prevents the iPadOS 16.1 MediaExperience/Now Playing teardown race.
- **Virtual Mac 1.2.3+609.pause2** — a modified build of the upstream MIT-licensed project with native in-memory Pause/Resume controls and a startup menu-refresh fix. Supported only on the upstream-compatible M1/M2 iPads running iPadOS 14.5–16.3.1.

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

ThermalLightControl supports iOS/iPadOS 16–17 rootless jailbreaks. Other packages
retain the narrower compatibility ranges stated in their descriptions.

> Sustained high brightness at elevated temperatures increases power consumption,
> display wear, and overheating risk. Monitor device temperature and disable
> ThermalLightControl if the device becomes unusually hot.

---

# Tony Repo 中文说明 — iOS/iPadOS 16–17 Rootless 越狱源

这是 tony 发布个人原创 hack、修复、工具与实验项目的长期越狱源。
ThermalLightControl 现支持 iOS/iPadOS 16–17 rootless 越狱环境。将上面的地址添加到
Sileo 或 Zebra 后刷新软件源即可；其他软件包仍以各自说明的兼容范围为准。

[一键添加到 Sileo](sileo://source/https://widmonstertony.github.io/tonyrepo/) ·
[一键添加到 Zebra](zbra://sources/add/https://widmonstertony.github.io/tonyrepo/) ·
[打开软件源页面](https://widmonstertony.github.io/tonyrepo/)

- **WeChat MCP 0.7.13-1**（`com.tony.wechatmcp`）适用于 iOS / iPadOS 16–17 Rootless 越狱设备，可独立运行，无需安装 iOS MCP。提供 25 个 MCP 工具和实时消息事件流，支持查看聊天记录、确认发送消息、发布图文朋友圈及查询任务状态。安装后可在「设置 → WeChat MCP」查看连接状态并复制配置。[从 GitHub 下载 .deb](https://github.com/widmonstertony/tonyrepo/raw/refs/heads/main/debs/com.tony.wechatmcp_0.7.13-1_iphoneos-arm64.deb) · [安装说明](https://widmonstertony.github.io/tonyrepo/depictions/wechatmcp.html)
- **Tony Native Network Speed 1.1.4**：仅新增安装详情日志和设置中的手动重启提醒，不执行重启、不发送包管理器重启完成动作。运行二进制、原开关与已验收 1.1.3 逐字节相同，保留 YouTube 修复、最外层单份实时网速和原样 CoC。仍共用同一包，保留 iPad14,6 /16.1 配置，本轮未操作虚拟 Mac 宿主。[说明](depictions/native-network-speed.html) · [完整源码与准确验收范围](sources/native-network-speed-1.1.4/README.md)。
- **Tony Reverse Volume Keys 1.0.1**：横屏音量反转为独立可选插件，只适配那台 iPad7,2 / 17.7.11，竖屏不变。不合入网速包、不改音频会话、不注入 CoC，也未安装到虚拟 Mac 宿主 iPad。[说明](depictions/reverse-volume.html) · [源码与验收](sources/reverse-volume-1.0.1/README.md)。
- **Clash Stability 1.2.8**（`com.tony.clashstability`）：一个安装包按型号、构建与越狱文件 SHA-256 自动选择 iPad14,6 / 16.1（Dopamine 3.0.13 / 3.0.11）、iPad7,2 / 17.7.11（Dopamine 3.0.13 / 3.0.10）或 iPhone10,6 / 16.7.16（Dopamine 3.0.13）的已验收程序，三台 Dopamine 3.0.13 均已移除版本号字符串限制（仅校验 magicx 指纹）并实测 CoC 19.32.24 稳定运行。只注入一份，无需重启 SpringBoard，不改游戏或其他插件。APT 只保留一个 CoC 入口，旧正式包保留供回退。[安装说明](depictions/clash-stability.html) · [下载 1.2.8](debs/com.tony.clashstability_1.2.8_iphoneos-arm64.deb)。
- **GO 信息显示（预览版）** 支持 IV 显示、Discord、路线编辑、Android 路线导入和 GPX 导入导出。长按可移动摇杆，拖动速度条或点击数字输入速度。入口在「设置 → GO 信息显示」。本源只发布安装包，版本以 Sileo 为准，源码保持私有。[查看兼容性与安装说明](depictions/go-info.html)。
- **ChargeLimitControl 1.1.0-5**（`com.tony.chargelimit`）：iPadOS/iOS 16–17 通用 `arm64 + arm64e` 充电上限插件。移植 iPadOS 18/26 **电池健康度（最大容量 % / mAh）、循环次数、实时电流/功率、旁路直供电状态**与**「本次临时充到 100%」**按钮到原生设置页（`ChargeLimitSettings.bundle`），双机实测通过，无需重启。[安装说明](depictions/chargelimit.html) · [源码](sources/chargelimit-1.1.0/)。
- **ThermalLightControl 3.9.4**（`com.tony.thermalcontrol`）：iPadOS 16–17 通用 `arm64 + arm64e` 更新包。新增原生设置页面（**设置 → ThermalLight / 满血亮度**，纯 two-level dyld4 兼容，已在 iPadOS 17.7.11 实机打开验收）实时查看**当前最高满血亮度（nit）**、面板上限、实测亮度与拦截次数并支持一键刷新/重置；修复 `iPad7,2 / 17.7.11` 被旧版 `3.7.1` 熔断记录锁死无法加载的问题。安装后先保存并关闭虚拟机（如有），再手动重启用户空间。[安装说明](depictions/thermallight.html) · [源码](sources/thermallight-3.9.4/)。
- **iOS MCP SafeVision 1.0.1**（`com.tony.iosmcp-safevision`）：将 Vision OCR 拆到独立子进程（`mcp-vision-ocr-worker` + `IOSMCPSafeVision.dylib`），防止 `ios-mcp` 识屏时触发内存或 Vision 卡死，已统一归入 `com.tony.*` 命名空间。[源码](sources/iosmcp-safevision-1.0.1/)。
- **Tony Web & Login Compat 1.1.0**（`com.tony.webcompat`）：统一轻量级 Safari/WebKit 现代引擎兼容补丁，补齐 Safari 16.4/17/18/26 高频 Web 与 ES2023–2025 API（`CSSStyleSheet`、`adoptedStyleSheets`、`attachInternals`、`SharedWorker`、`Popover`、`checkVisibility`、`URL.parse/canParse`、`AbortSignal.any/timeout`、`requestIdleCallback`、`Promise.withResolvers/try`、`Object/Map.groupBy`、`Set` 集合运算、`RegExp.escape` 等），不再硬编码过期的 CDN 资源哈希。[源码](sources/webcompat-1.1.0/)。
- **Tony GameMode 1.0.0**（`com.tony.gamemode`）：移植 iPadOS 18/26 **游戏模式**到 iPadOS 16–17 rootless（`arm64 + arm64e`）。游玩白名单游戏（或手动常开）时自动降级 `suggestd` / `duetexpertd` / `spotlightknowledged` / `photoanalysisd` / `cloudd` 等后台高占用进程并优先调度前台游戏，绝不注入 SpringBoard 或干扰 VirtualMac，内置原生设置页与 `gamemodectl`。[源码](sources/gamemode-1.0.0/)。
- **Tony MacPointer 1.0.0**（`com.tony.macpointer`）：移植 iPadOS 26 **macOS 风格箭头鼠标指针**到 iPadOS 16–17 rootless（`arm64 + arm64e`）。仅注入 `pointeruid`（绝不碰 SpringBoard/VirtualMac），将空白处圆点替换为箭尖精准对齐的经典黑底白边/白底黑边箭头，同时 100% 保留原生文本 I-Beam、按钮磁吸形变、图标放大与自动隐藏，支持设置页即时开关与缩放。[源码](sources/macpointer-1.0.0/)。
- **Tony WindowBoost 1.0.0**（`com.tony.windowboost`）：移植 iPadOS 26/27 **桌面级多窗口与常驻顶部菜单栏**（突破 4 窗口限制、半屏/自由缩放网格、顶部常驻当前焦点 App 与快捷菜单），并整合非 M 芯片台前调度解锁（替代 A10X 上的 `EnableStageManager`），内置 VirtualMac 自动避让保护。[源码](sources/windowboost-1.0.0/)。
- **Tony ProTools 1.0.0**（`com.tony.protools`）：移植 iPadOS 26/27 **后台任务保活**（网盘/Filza/Sileo/终端切后台不断线）、**ProMotion 60/120Hz 分应用刷新率控制**（视频 App 自动锁 60Hz 省电）、**音频输入源锁定**（防扩展坞/蓝牙抢麦）与 **iPadOS 27 界面过渡加速**（自动跳过游戏、视频与 VirtualMac）。[源码](sources/protools-1.0.0/)。
- **Tony WallpaperMachine iOS 1.0.0**（`com.tony.wallpapermachine`）：基于 Mac 版 `widmonstertony/WallpaperMachine` 打造的 iPadOS/iOS 16–17 原生 Wallpaper Engine 动态壁纸引擎，直接兼容 Mac 创意工坊文件夹（放入 `/var/mobile/Media/WallpaperMachine/`）。支持硬件解码视频（`.mp4`/`.mov`）、交互网页壁纸（内置完整 `wallpaperPropertyListener` 协议桥）与 `.pkg` 场景包解析，渲染在主屏幕与锁屏图标后方并与 Stella 下雪共存；打开 App / VirtualMac / 游戏模式或熄屏自动暂停省电，自带开箱即用的极光动态演示壁纸与原生设置页壁纸库切换器。[源码](sources/wallpapermachine-1.0.0/)。
- **Shadow 3 Compatibility Pin 2.0.1**（`com.tony.shadowcompatpin`）：通过 `/var/jb/etc/apt/preferences.d/tony-hookkit-pin` 将 `me.jjolano.fmwk.hookkit` 锁定在 `3.0.5-1`，避免更新 HookKit 导致 Shadow 3.7.6 越狱屏蔽失效或崩溃。[源码](sources/shadow-compat-pin-2.0.1/)。
- **VirtualMac Audio Stability Fix 1.0.2**：保留 VirtualMac 的麦克风与扬声器功能，在媒体服务中断后自动恢复音频，并修复 iPadOS 16.1 上 MediaExperience/正在播放模块销毁时的竞态崩溃。
- **Virtual Mac 1.2.3+609.pause2**：基于上游 MIT 开源项目的修改版，加入原生内存暂停/恢复以及虚拟机启动后自动刷新菜单的修复。仅支持上游兼容的 M1/M2 iPad 与 iPadOS 14.5–16.3.1。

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

ThermalLightControl 支持 iOS/iPadOS 16–17 rootless 越狱环境；其他软件包仍以各自说明为准。

## Tony WinPad 0.3.31 · iPadOS 16 / 17 实验版

这个独立 App 基于 [willfaust/Madeira v0.3.31](https://github.com/willfaust/Madeira/tree/v0.3.31) 修改，使用 Wine、FEX 和 Metal 运行 Windows 程序。感谢上游作者和各组件贡献者。

**[下载完整 TrollStore IPA](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.84/Tony-WinPad-0.3.31-Wine12-rc3-r84.ipa)** · [移植源码和构建脚本](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.84/Tony-WinPad-0.3.31-Wine12-rc3-r84-source.tar.gz) · [SHA-256](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.84/SHA256SUMS)

### r84 · Wine 12.0-rc3 测试版

**安装前请备份游戏、存档和下载目录。用 TrollStore 覆盖安装，保留原数据容器。** 版本 0.3.31，构建 331.84，Bundle ID `com.tonytan.Madeira0331`。这是独立应用。Tony MacPointer、WindowBoost 等系统插件单独分发。请自行提供游戏、启动器和有效账号。

- M2 和 A10X 共用 [Tony 更新源](https://raw.githubusercontent.com/widmonstertony/tonyrepo/main/apps/madeira/apps.json) 与 IPA。设置中检查更新，点「Tony 版下载与源码」，再通过 TrollStore 安装。账号、游戏与下载进度分别保存在各自设备上。
- r84 在 M2 iPad Pro、iPadOS 16.1、Dopamine rootless、TrollStore 上验证了覆盖安装、台前调度缩放、全屏恢复与《剑星》战斗。A10X 和 iPadOS 17 未完成本版回归。
- 保留 Debug、FEX、ARM64EC、Wine、DXMT、D3D12 与 Metal 3.0。远程配对和 Xbox/Xodus 停用。切换 Windows 游戏前完全退出应用再打开。
- 早期 D3D12 缓存清理曾误删游戏。自 r18 起移除对应递归清理，限制 Wine 对 Steam 和网易安装目录的删除、覆盖与截断。游戏自更新可能受限。已经丢失的内容需校验补缺。Steam Cloud 支持只补本地缺失的映射存档，遇到版本冲突请先核对内容。
- 游戏库与下载页保留下载进度、断点、后台与锁屏下载。新增网易启动器和《光·遇》的独立竖版封面与横幅。离线按程序路径识别，保留用户自选图和 Steam 匹配优先级。画面不会改变游戏所属平台或登录入口。

### r84 的变化

- 在游戏详情的分辨率下方打开「分辨率跟随 iPad 窗口」，下次启动生效。拖动结束约 0.6 秒后，Wine 调整虚拟显示器和游戏客户区。只有响应窗口变化的游戏才会重建画面。默认关闭。
- 《剑星》在 M2 上从全屏缩小到两档浮窗，再恢复全屏。DX12 交换链依次为 1920×1440、1470×1124、1144×574 和 1920×1440。全屏时 MetalFX 输出 2732×2048。超宽窗口可能因游戏保留 4∶3 视口而出现左右黑边。
- 通过单游戏选项 `d3d12-r32-linear = 1` 适配部分 R32 原子操作与双通道浮点纹理访问，修复两段 FSR 3 计算着色器在单层数组上的绑定。仍存在其他计算着色器转换错误。
- iOS 16 光流插帧优化静止区域和搜索采样。M2 上一次约 21 秒的全屏 Boss 战，1920×1440 直送 MetalFX，约 10.4 原帧/秒、15.8 显示帧/秒。首次进入仍可能缺地板，保留缓存再启动曾恢复。详见 [测试记录](src/tony-extras/r84/r84.md) 和 [单游戏配置](src/tony-extras/r84/StellarBlade-r84.cfg)。

### 游戏兼容性

下表综合 r29 以后各测试版的实测情况。能进游戏不代表所有场景或设备均能稳定运行。

| 项目 | 已完成 | 限制 |
| --- | --- | --- |
| 网易平台和国服《光·遇》 | 从网易登录后进入游戏详情并选择扫码。加入 CEF 网页适配、版本选择、窗口缩放、中文对话框、键盘和触屏坐标修正。M2 曾扫码进游戏，触屏修正已获实测确认 | 会话可能过期，可能需要重新扫码。独立窗口与台前调度仍属实验功能 |
| 《剑星》 | M2 可进入菜单、读档和战斗。保留并行管线。修复一处 iOS 16 上启用 FSR 3 后退出设置或重启触发的 Metal 描述符断言和后续 0xC0000005 | 部分 Boss 场地地面缺块、远景偏色、读档长停顿、高内存压力与低原始帧率仍在排查 |
| 《极品飞车：热度》 | Steam 安装、EA 窗口和 CEF 兼容参数、子进程地址分配调整 | EA 网页进程仍可能分配失败，未验证进入赛车 |
| 《命运石之门 0》 | A10X 测试过中文启动器、窗口适配与 16:9 游戏区域。可用单游戏参数 `env.MADEIRA_SG_CLASSIC = 1` 恢复原启动器外观 | 不保证完整流程或长时间稳定 |
| 《寒蝉鸣泣之时》第一章 | 低内存设备的线程与 Metal 管线兼容调整，提供独立配置 | A10X 仍需复测，不保证无闪退 |

### 图形与插帧

- iOS 16 的 WineMetal 会移除系统不识别的 ShaderAtomic 纹理用途标志。r84 对符合条件的二维纹理另有可选的缓冲区兼容路径。D3D12 增加资源绑定范围判断、遮挡结果按序交付、BC 纹理和着色器兼容改动。按游戏启用的实验项请勿写入全局配置。
- `cube-depth-instances` 只适配可识别的六面深度和深度复制几何着色器。r77 的 M2 测试已看到实际六层绘制，未再记录 MainForGS 管线创建失败。r78 增加 GPU 间接绘制参数展开。仍有未覆盖的着色器。
- M2 的 [单游戏配置示例](https://github.com/widmonstertony/tonyrepo/blob/main/apps/madeira/src/tony-extras/StellarBlade-3489700-r77.cfg) 搭配 1440×1080 等比适配和 MetalFX 空间放大，输出 2732×2048。另开游戏内 FSR 3 质量档时，游戏内部渲染分辨率更低。配置不会自动写入其他设备。
- 游戏详情的显示选项中可以开启实验性帧生成。iOS 16 使用 Metal 双向光流估算中间帧。iOS 26 保留系统插帧路径。使用 WinPad 插帧时请关闭游戏内帧生成。快速运动和遮挡可能出现重影，操作延迟可能上升，优先响应时建议关闭。
- r77 在同一 M2 的一段约 19.9 秒 Boss 战中，显示回调记录了 286 张原帧和 268 张生成帧，平均 14.4 原帧/秒、27.9 显示帧/秒。该结果只描述当次场景。它不能代表输入响应、其他设备或 r84 的稳定帧率。

### 源码和资源

[主要代码](https://github.com/widmonstertony/tonyrepo/tree/main/apps/madeira/src) · [构建说明](https://github.com/widmonstertony/tonyrepo/blob/main/apps/madeira/src/TONY.md) · [各版实验记录](https://github.com/widmonstertony/tonyrepo/blob/main/apps/madeira/src/tony-extras/HISTORY.md) · [旧版 r29](https://github.com/widmonstertony/tonyrepo/releases/tag/madeira-ios16-v0.3.31-tony.29)

完整移植源码使用本次 Release 的 `-source.tar.gz` 附件。Debug 重建需要同版 IPA 中的运行时资源和源码包里的静态库。仓库自动生成的压缩包仅含选取的代码和目录。光·遇图片来自 [Sky 的 Steam 商店](https://store.steampowered.com/app/2325290/)，网易启动器使用为本移植制作的非官方主题图。第三方组件、图片和商标保留各自权利。


### Steam 后台与锁屏下载

- 游戏库顶部、Steam 分类和下载页会显示正在下载的游戏封面、数据量和进度。点进度条进入下载页，暂停后仍能看见任务。
- iPadOS 16 上，Steam 下载可以在切换应用和锁屏后继续。下载页可选「直到完成」、60 分钟、180 分钟或「离开时暂停」。默认直到完成，已有后台时长配置的设备沿用原值，可在下载页更改。
- 保留底部导航，下载图标显示任务数量。下载页按状态分组，移除操作收进「更多」。
- 本版沿用 Madeira 的后台音频会话和 CPU 限制机制，下载时可能增加耗电。强退、系统回收、音频中断或断网会影响后台运行。返回前台或重新启动后，原来运行中的任务自动恢复。手动暂停会保留，点「继续」即可续传。检查已有文件时可能暂时没有网速。
- 内置库保存在 `Documents/MadeiraSteam/steamapps`。首次启动会将旧内置库移动到这里，原 Windows 路径改用相对链接。遇到两份独立游戏库时停止迁移，保留双方文件。不要手动合并或删除。
- 更新前备份应用数据。禁用存储清理里的 Steam 断点清除项，仍可在下载页明确移除任务。卸载 App、清空数据容器或删除真实目录仍可能丢失文件。旧版已经删除的内容无法凭进度记录恢复。
- 续传按本地数据块核对。版本变化、文件缺失或损坏时可能重新获取相应内容。Steam 登录、许可及网络连接仍需有效。

### 安装与兼容性
1. 在 iPad 上下载上方 IPA。更新同一 Bundle ID 的旧版前，请先备份游戏与存档。
2. 退出 Tony WinPad，通过「分享」用 TrollStore 打开 IPA 并安装。无需添加 APT 源。请保留旧版数据容器。
3. 打开 Tony WinPad，从自己的游戏文件添加程序。切换 Wine 会话前，请完全退出并重新打开 App。

- 实测环境为 M2 iPad Pro（iPad14,6，16 GB）、iPadOS 16.1、Dopamine 3.0.13 rootless 和 TrollStore。最低部署目标 16.0，其他设备及系统版本待测。
- 版本 0.3.31，构建 331.84，Bundle ID 为 `com.tonytan.Madeira0331`。保留 Debug 配置和本地 JIT，适配 SwiftUI、FEX、Wine、DXMT 与 Metal 3.0。远程配对及 Xbox/Xodus 已停用。
- 内置 5 张离线封面，覆盖光·遇 PC、FeverGames 启动器和安装包、DX11 与 DX12 Cube。根据路径匹配，手选封面和 Steam 图片优先。包内不含这些游戏或启动器。
- 在 M2 iPad Pro 上验证了覆盖安装、Steam 登录状态保留、断点识别、暂停状态恢复、后台下载与锁屏期间的持续写入。后台运行受系统资源和电量影响。

### Source and rebuild
This independent Tony port targets a jailbroken M2 iPad Pro on iPadOS 16.1. Install the IPA with TrollStore. Use the **r84-source.tar.gz** asset and the matching IPA for a Debug rebuild. Start with `TONY.md` inside the archive. GitHub’s automatic archives include the catalog and selected sources. The full port archive includes the build scripts. The Debug app rebuild reuses runtime assets from the matching IPA and bundled static libraries.

[Upstream commit](https://github.com/willfaust/Madeira/commit/230497ba900a6f5ca8d2588a76607235aa898e12) · [GPL-3.0-or-later](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE) · [Madeira Converter Exception](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE-EXCEPTION.md). Third-party components retain their respective terms.

## Tony WinPad 0.3.31 · iPadOS 16 / 17 实验版

这个独立 App 基于 [willfaust/Madeira v0.3.31](https://github.com/willfaust/Madeira/tree/v0.3.31) 修改，使用 Wine、FEX 和 Metal 运行 Windows 程序。感谢上游作者和各组件贡献者。

**[下载完整 TrollStore IPA](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.29/Tony-WinPad-0.3.31-Wine12-rc3-r29.ipa)** · [移植源码和构建脚本](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.29/Tony-WinPad-0.3.31-Wine12-rc3-r29-source.tar.gz) · [SHA-256](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.29/SHA256SUMS)

### r29 · Wine 12.0-rc3 实验版

- M2 / iPadOS 16.1 真机已验证 Windows 标准警告框的中文标题、多行正文、确认及取消按钮显示。确认后 Windows 测试程序收到了返回值。自绘窗口仍由原程序绘制。
- 国服《光·遇》从网易平台进入。下次启动会选择已安装的新版客户端。加入登录输入框唤起键盘的处理，调整主窗口缩放与点击坐标。
- M2 上网易平台已从 1.18.47.6 切到 1.18.47.13，沿用原登录。商店和《光·遇》详情页尚未正常加载，可能报网络错误、卡在加载中或退出。扫码进入游戏未通过。自动键盘仍待重新登录测试。
- 在 M2 上点《光·遇》已验证会打开网易启动器。单进程模式下，网页的就绪检查超时。切换为多进程时，网页子进程无法再预留所需的 8 GiB 连续虚拟地址。请勿为此删除或重装游戏。
- 《剑星》保留并行管线编译，修正跨批次任务计数。主机压力测试已通过，黑屏仍在排查。

Tony WinPad 延续原有的 Madeira 应用标识，两台 iPad 可以共用同一份 IPA 和更新源。Steam 账号、游戏和进度各自保存在设备上。安装前请备份存档，覆盖安装时请勿卸载旧版。

- 同步更新 Wine 的 Vulkan DLL 与原生组件。在 M2 的 r17 测试中，《光·遇》已能显示海面并持续出帧。r18 另加入网易弹窗重绘与鼠标输入、中文字体回退和偏好文件写入修复。尚未确认扫码登录通过。
- A10X 的游戏兼容性仍在测试。《剑星》仍有渲染超时问题。需要稳定运行这些游戏的用户建议暂缓更新。

**请先备份游戏、存档和下载目录。** 早期版本的 D3D12 缓存清理曾波及游戏目录，建议停止使用这些旧版本。r18 移除了递归清理，并在 Wine 服务器限制对已安装文件的删除、覆盖与截断。游戏自更新可能受限。已丢失的游戏请通过 Steam 校验补缺。

- iPadOS 16 和 17 共用一个完整 IPA。保留 FEX、DXMT 和 D3D12。iPadOS 17 会先检测本地 JIT 能力。安装成功不代表每款游戏都能启动。
- 设置里可以检查 [Tony 更新源](https://raw.githubusercontent.com/widmonstertony/tonyrepo/main/apps/madeira/apps.json)，点「Tony 版下载与源码」获取新版本，用 TrollStore 覆盖安装。请勿先卸载。
- Steam Cloud 可以只补缺失的本地存档。修复同步成功后旧冲突提示仍会出现的问题。《剑星》实测能提交首帧，仍可能黑屏，暂不推荐游玩。《光·遇》的多点触控仍待实测。
- [在线查看主要源码](https://github.com/widmonstertony/tonyrepo/tree/main/apps/madeira/src) · 完整移植源码请使用上方带版本号的压缩包。请自行提供合法的游戏和账号。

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
2. 退出 Madeira，通过「分享」用 TrollStore 打开 IPA 并安装。无需添加 APT 源。请保留旧版数据容器。
3. 打开 Madeira，从自己的游戏文件添加程序。切换 Wine 会话前，请完全退出并重新打开 App。

- 实测环境为 M2 iPad Pro（iPad14,6，16 GB）、iPadOS 16.1、Dopamine 3.0.13 rootless 和 TrollStore。最低部署目标 16.0，其他设备及系统版本待测。
- 版本 0.3.31，构建 331.29，Bundle ID 为 `com.tonytan.Madeira0331`。保留 Debug 配置和本地 JIT，适配 SwiftUI、FEX、Wine、DXMT 与 Metal 3.0。远程配对及 Xbox/Xodus 已停用。
- 新增 5 张离线封面，覆盖光·遇 PC、FeverGames 启动器和安装包、DX11 与 DX12 Cube。根据路径匹配，手选封面和 Steam 图片优先。包内不含这些游戏或启动器。
- 在 M2 iPad Pro 上验证了覆盖安装、Steam 登录状态保留、断点识别、暂停状态恢复、后台下载与锁屏期间的持续写入。后台运行受系统资源和电量影响。

### Source and rebuild
This independent Tony port targets a jailbroken M2 iPad Pro on iPadOS 16.1. Install the IPA with TrollStore. Use the **r29-source.tar.gz** asset and the matching IPA for a Debug rebuild. Start with `TONY.md` inside the archive. GitHub’s automatic archives include the catalog and selected sources. The full port archive includes the build scripts. The Debug app rebuild reuses runtime assets from the matching IPA and bundled static libraries.

[Upstream commit](https://github.com/willfaust/Madeira/commit/230497ba900a6f5ca8d2588a76607235aa898e12) · [GPL-3.0-or-later](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE) · [Madeira Converter Exception](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE-EXCEPTION.md). Third-party components retain their respective terms.

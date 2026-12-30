## Madeira 0.3.31 · Tony iOS 16 移植版

这个独立 App 基于 [willfaust/Madeira v0.3.31](https://github.com/willfaust/Madeira/tree/v0.3.31) 修改，使用 Wine、FEX 和 Metal 运行 Windows 程序。感谢上游作者和各组件贡献者。

**[下载完整 TrollStore IPA](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.3/Madeira-iOS16-Tony-0.3.31-r3.ipa)** · [移植源码和构建脚本](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.3/Madeira-iOS16-Tony-0.3.31-r3-source.tar.gz) · [SHA-256](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.3/SHA256SUMS)

### r3 · Steam 后台与锁屏下载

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
- 版本 0.3.31，构建 331.3，Bundle ID 为 `com.tonytan.Madeira0331`。保留 Debug 配置和本地 JIT，适配 SwiftUI、FEX、Wine、DXMT 与 Metal 3.0。远程配对及 Xbox/Xodus 已停用。
- 新增 5 张离线封面，覆盖光·遇 PC、FeverGames 启动器和安装包、DX11 与 DX12 Cube。根据路径匹配，手选封面和 Steam 图片优先。包内不含这些游戏或启动器。
- 在 M2 iPad Pro 上验证了覆盖安装、Steam 登录状态保留、断点识别、暂停状态恢复、后台下载与锁屏期间的持续写入。未验证完整大型游戏下载安装及运行。

### Source and rebuild
This independent Tony port targets a jailbroken M2 iPad Pro on iPadOS 16.1. Install the IPA with TrollStore. Use the **r3-source.tar.gz** asset and the matching IPA for a Debug rebuild. Start with `TONY.md` inside the archive. GitHub's automatic source links contain the Tony Repo catalog.

[Upstream commit](https://github.com/willfaust/Madeira/commit/230497ba900a6f5ca8d2588a76607235aa898e12) · [GPL-3.0-or-later](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE) · [Madeira Converter Exception](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE-EXCEPTION.md). Third-party components retain their respective terms.

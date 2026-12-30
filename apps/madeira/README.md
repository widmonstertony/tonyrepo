## Madeira 0.3.31 · Tony iOS 16 移植版

这个独立 App 基于 [willfaust/Madeira v0.3.31](https://github.com/willfaust/Madeira/tree/v0.3.31) 修改，使用 Wine、FEX 和 Metal 运行 Windows 程序。感谢上游作者和各组件贡献者。

**[下载完整 TrollStore IPA](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.1/Madeira-iOS16-Tony-0.3.31-r1.ipa)** · [移植源码和构建脚本](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.1/Madeira-iOS16-Tony-0.3.31-r1-source.tar.gz) · [SHA-256](https://github.com/widmonstertony/tonyrepo/releases/download/madeira-ios16-v0.3.31-tony.1/SHA256SUMS)

### 安装与兼容性
1. 在 iPad 上下载上方 IPA。更新同一 Bundle ID 的旧版前，请先备份游戏与存档。
2. 退出 Madeira，通过「分享」用 TrollStore 打开 IPA 并安装。无需添加 APT 源。请保留旧版数据容器。
3. 打开 Madeira，从自己的游戏文件添加程序。切换 Wine 会话前，请完全退出并重新打开 App。

- 实测环境为 M2 iPad Pro（iPad14,6，16 GB）、iPadOS 16.1、Dopamine 3.0.13 rootless 和 TrollStore。最低部署目标 16.0，其他设备及系统版本待测。
- 版本 0.3.31，构建 331.1，Bundle ID 为 `com.tonytan.Madeira0331`。保留 Debug 配置和本地 JIT，适配 SwiftUI、FEX、Wine、DXMT 与 Metal 3.0。远程配对及 Xbox/Xodus 已停用。
- 新增 5 张离线封面，覆盖光·遇 PC、FeverGames 启动器和安装包、DX11 与 DX12 Cube。根据路径匹配，手选封面和 Steam 图片优先。包内不含这些游戏或启动器。
- 本次真机验证覆盖更新、启动、游戏库保留和 5 张封面显示。各游戏实际兼容性需单独确认。

### Source and rebuild
This independent Tony port targets a jailbroken M2 iPad Pro on iPadOS 16.1. Install the IPA with TrollStore. Use the **r1-source.tar.gz** asset and the matching IPA for a Debug rebuild. Start with `TONY.md` inside the archive. GitHub's automatic source links contain the Tony Repo catalog.

[Upstream commit](https://github.com/willfaust/Madeira/commit/230497ba900a6f5ca8d2588a76607235aa898e12) · [GPL-3.0-or-later](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE) · [Madeira Converter Exception](https://github.com/willfaust/Madeira/blob/v0.3.31/LICENSE-EXCEPTION.md). Third-party components retain their respective terms.

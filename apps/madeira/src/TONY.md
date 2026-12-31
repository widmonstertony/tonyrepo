# Tony WinPad r84 · iPadOS 16 / 17

基于 willfaust/Madeira v0.3.31、Wine 12.0-rc3 和 FEX。与 r29 使用相同 Bundle ID。运行时资源随匹配的 IPA 分发。保留 Madeira、Wine、FEX、DXMT、CEF、CefViewCore 及其他上游的许可证，图像和品牌权利归原权利人。光·遇的封面与横幅来自 Steam 应用 2325290，FeverGames 采用为本版制作的非官方主题插画。

## 重建

下载本次 Release 的 IPA 与同名 -source.tar.gz，核对 SHA256SUMS。将源码包解压到空目录。使用 macOS、Xcode、iPhoneOS SDK 和 ldid，在源码根目录执行以下命令。

```sh
bash rebuild-tony.sh /path/to/Tony-WinPad-0.3.31-Wine12-rc3-r84.ipa
```

脚本校验版本，复用匹配 IPA 的运行时和源码包内的静态库，编译 iOS Debug 外壳、签名并打包。没有提供从空系统重建所有第三方依赖的一键脚本。更改 Wine、DXMT 或 D3D12 后请先重编对应模块并更新产物，不要用原 IPA 覆盖修改后的 DLL。FEX 和 Wine 的构建脚本位于 build 目录。CEF 适配层的依赖版本和校验值见 tony-extras/cefcompat/rebuild.sh。独立构建该适配层时，将 cefcompat 复制到 Madeira 源码根目录的同级，并将源码目录命名为 Madeira。保留 WinPadNotices 中的许可文件。

## 验证

在源码根目录可运行 python3 tony-extras/test73.py 测试遮挡结果交付，使用 python3 tony-extras/test77.py 在支持 Metal 的 Mac 上编译 iOS 16 插帧内核并测量中间帧位置。间接绘制测试见 tony-extras/HISTORY.md 的 r78 部分，测试文件在 tony-extras 中。历史记录按实验版本排列，旧的测试结论仅适用相应版本。游戏配置仅作参考，不写入全局。游戏数据、存档、账号和专有游戏程序不在包内。

## r84 窗口与图形测试

详见 [实测记录](tony-extras/r84/r84.md)。在完整源码根目录执行 python3 tony-extras/r84/check-window84.py。iOS 16 插帧使用新版测试 tony-extras/r84/test82.py。

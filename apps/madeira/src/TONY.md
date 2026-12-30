# Tony WinPad · iPadOS 16 和 17 · Wine 12.0-rc3 实验版

基于 v0.3.31。Wine 上游 c8cb72863a2413b76c292ed9f2bd79cfcd1ecb32，与本地 willfaust/wine 分支及 iOS 补丁合并。继续使用 FEX、ARM64EC、DXMT 与 Madeira D3D12。Wine 客户端和服务器使用协议 993。Mac 的 mac-game-toolkit 触控逻辑已适配 UIKit 和 Wine 指针消息，目标进程为 Sky.exe，需游戏内复验。

在 macOS 上将本包解压到空目录，运行 bash rebuild-tony.sh /path/to/Tony-WinPad-0.3.31-Wine12-rc3-r29.ipa。依赖 Xcode、iPhoneOS SDK、ldid。脚本从匹配的 IPA 提取运行时资源并复用随附的静态库，以 Debug 构建。不要混入 r5 或更早的 D3D12 和 Wine 二进制。修改底层源码后须先重编相应组件并更新运行时资源。详见 build 下各组件的脚本。

D3D12 已移除启动时的递归缓存清理。Wine 服务器对 steamapps、MadeiraSteam、MadeiraRecovery 和 FeverApps 路径限制删除、截断和替换。此限制可能影响游戏在安装目录内自行更新。原生 Steam 的校验和下载在 Wine 之外运行。该保护不能代替备份。macOS 下可运行 clang tests/host/install_guard.c -o /tmp/guardtest && /tmp/guardtest 进行路径测试。

331.14 将 iOS 16 的详情页放入单独的 NavigationStack，避免在侧栏的导航路径里叠加目的页面。仅缺少本地文件时提供单独的恢复选项，下载前检查冲突类型，落盘前复核文件是否已经存在。启动流程保留正常的 Steam Cloud 检查。云端存在而未映射到本地的文件不参与补缺。

331.15 从 widmonstertony/tonyrepo 的 apps/madeira/apps.json 检查同一 Bundle ID 的构建号。通过设置中的「Tony 版下载与源码」访问发布页，备份后用 TrollStore 覆盖安装。支持 iPadOS 16 与 17 的统一包。修复存档恢复成功后仍弹出先前冲突警告的问题。保留删除保护并允许清理 Steam 自己生成的编号临时文件。

331.16 允许 iPadOS 17 在本机映射支持读取和执行时使用已有的本地 JIT 准备流程。探测失败时保留原有调试器路径。

331.18 桌面名称改为 Tony WinPad，Bundle ID 保持不变。重新编译 ARM64EC 和 ARM64 两套 Wine Vulkan 模块，使其与原生接口版本一致。增加中文字体回退。光·遇的 MPay 弹窗请求重绘，弹窗内单指模拟鼠标。仅允许游戏改写自己目录下原有的 preferences.sav，保留删除与重命名保护。网易启动器单进程启动参数可通过 env.MADEIRA_FEVER_SINGLE_PROCESS = 0 关闭。

331.29 修复网易平台版本选择和登录输入框自动键盘。网易平台按 Qt 窗口内容缩放，单独保留主窗口和弹窗图层。在 iOS 顶层窗口显示简单 Windows 对话框的 UTF-16 标题、正文和原始按钮。保留自绘界面及输入框，由 Wine 处理。修正 Wine 服务端桌面初始化，避免将点击区域镜像到屏幕外。仅为网易启动器在小地址空间设备预留两个对齐的 V8 虚拟地址段。保持 D3D12 并行管线编译，按完成的工作项计数。

测试程序 tests/host/alert-zh.c 用 Windows 编译器链接 user32。tests/host/pso-workers.py 使用 pthread 测试生产代码中的任务领取和完成计数，未模拟 GPU 驱动。网易扫码进入《光·遇》和《剑星》黑屏仍在验证。

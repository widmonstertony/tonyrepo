# Tony WinPad 实验源码差异

基线为 [r29 的源码压缩包](https://github.com/widmonstertony/tonyrepo/releases/tag/madeira-ios16-v0.3.31-tony.29)，并非 willfaust 上游的原始版本。补丁对应 Wine 12.0-rc3 工作副本，保留现有许可声明。M2 测试使用 r39、r43、r44、r45 和 r46。A10X 的 r41 另加了针对线程局部存储读取中断的重试和向量读取处理。此文件是开发快照，不能直接安装。

在 r29 源码副本根目录检查差异，再应用并运行离线测试。脚本只在临时目录模拟游戏库，不接触现有下载、注册表或登录信息。

```sh
git apply --check /path/to/tony-local.diff
git apply /path/to/tony-local.diff
python3 /path/to/check-contained-steam.py
```

15 项检查覆盖库链接和边界、目录遍历、清单解析与拒绝不允许的命令。测试不执行任何 Windows 安装程序。补丁另对 Sony 3.50.00.11 的官方批处理做长度及 SHA-256 校验。其他版本无法直接通过这项检查。

## r43 图形实验

保留并行管线。正式版《剑星》的内置配置加上共享时钟页优化。单游戏文件 StellarBlade-3489700-r43.cfg 另开启 d3d12-use-bound = 1，使用可解析的有限 DXIL 描述符表声明资源。直接索引、无界表、未知资源或容量不足时仍可用完整路径。改回 0 可独立对照。应用本身默认关闭该实验开关。BC6H 上传复用 r29 源码树已有的 MIT 许可解码器，使用 RGBA16F 中间缓冲区。保留原许可。

testbc43.c 对照 Wine 的 bcdec.h 测试两类 BC6H、非四倍数边界和填充，需完整 Wine、DXMT 源码和宿主编译器。

```sh
clang -O2 -Iwine/dlls/d3dx9_36 -c testbc43.c -o testbc43.o
clang -O2 -c build/win32u-unix/vk_bc6h.c -o vkbc43.o
clang++ -std=c++17 -O2 -Idxmt/src/dxmt testbc43.o vkbc43.o madeira-d3d12/src/pe/mad_bcn.cpp dxmt/src/dxmt/dxmt_bcn.cpp -o testbc43
./testbc43
```

## r44
在 r43 上添加 Metal 连续同类资源批量提交、每个编码器的哈希表去重、提交中断后的回滚。保留单游戏 r43 配置。限定网易的网页窗口调度调整，保留登录与扫码流程。网页 V8 参数现在可用单游戏 env.MADEIRA_JITLESS = 0 做对照。默认使用原 jitless 参数。没有给《光·遇》添加绕过平台的入口。

将 test44.py 放在含 Madeira 工作树的上一级目录运行，测试实际生产代码中的资源哈希表和 Fever 参数拼接。DXMT 的 winemetal_unix.c 也要重建，使用 MADEIRA_ONLY=winemetal_unix bash build/dxmt-ios/build.sh，或完整构建。

## r45
Play 在启动时遇到同一游戏正在上传或下载存档时等待，默认最长两分钟，超时后再提示。保留冲突选择。iPadOS 16 使用库内等待提示，较新系统的启动画面也显示等待状态。设备端既有的 Steam 自动同步、自动备份和冲突策略没有改动。运行 python3 tests/host/check-hunt2-held-start.py 覆盖连点与启动时已在传输的情况。
Wine iOS 端提前保证 GDI 句柄表和系统图形对象按顺序完成初始化。重新构建 build/win32u-unix/build.sh，并保留已有 Vulkan 配置。MacPointer 单独打包，在未装该插件的设备上也可以使用 Tony WinPad。
## r46

在 iOS 上通过单游戏设置或启动器限制处理器数时，Wine 的 SystemInterruptInformation 现在按 Windows 可见的处理器数量返回结果。这让按 PEB 分配缓冲区的调用方能正确查询。未限制数量时保留原流程。保留 env.MADEIRA_CPU_COUNT_RANDOM = 0 供对照，随机数据仍由原系统接口生成。使用 python3 test46.py 验证 7 组配置和缓冲区长度。test46.py、test44.py 和 cloud-real45.py 放在 Madeira 源码树上一级，分别运行。
## r47
将 r46 的系统查询修复和新的资源编码路径一起打包。只在每次绘制或计算调度的 256 项资源数组已满、编码批处理已启用时直接在现有的批处理缓冲区中构建单条资源声明。之前的查找失败回退、阶段、读写权限和提交时序都保留。未禁用并行管线。不能由主机测试推断实际帧率。

在 Madeira 源码根目录上一级运行 python3 test47.py，对照原有 mad_eb_push 和快速路径，使用 DXMT 的实际命令定义检查 100 万条声明、编码器切换、批处理空间不足和禁用批处理的返回路径。D3D12 需要重新编译 PE。

## r48
为网易的 QCefView 客户端适配同进程渲染。依赖公开的 [CefViewCore](https://github.com/CefView/CefViewCore/tree/d80e17723f1e59f633fd8f52d8d6ac5fdf59d59b) 和 [CEF 102 SDK](https://cef-builds.spotifycdn.com/index.html)。本包包含增量代码及上游许可。应用保留原平台自己的 CEF 实现、登录、更新和扫码。未包含网易文件或凭据。该版本只允许三个指定 HTTPS 主域页面使用网页回调。单游戏设置 env.MADEIRA_QCEF_102 = 0 可关闭此适配。

先把补丁应用到 r29 源码。将 cefcompat 放到 Madeira 目录旁，使用空构建目录 macOS 和系统 bsdtar，运行 bash cefcompat/rebuild.sh。脚本下载固定版本的 SDK 和开源渲染端并对照 SHA-256，构建 x64 Windows 模块。还需在 Madeira 中执行 bash build/wine-pe/build-ntdll.sh 和下述相关模块重建。iOS 打包时在应用 WinPadNotices 目录保留 cefcompat/core/LICENSE 和 cefcompat/sdk/LICENSE.txt。原版 SDK 的 libcef.dll 不随应用分发。上游项目和版本配置见 rebuild.sh。

## 完整构建需要的环境

在已有的完整 iOS 构建树里使用配套的 Wine、FEX、LLVM 15、LLVM-MinGW、DXMT 工具链、Metal 转换器与 Xcode。单独使用 r29 的快捷重打包脚本会继续复用旧二进制。应重建以下模块并将生成文件放入应用资源目录。

- 通过 build/windows-tools/build.sh 构建权限工具，build/ntdll-unix/build.sh 构建 Unix 端。
- 通过 build/madeira-d3d12/build-pe.sh 构建 PE，更新 arm64ec-windows 下的 madeira_d3d12.dll 和 d3d12.dll。
- 通过 build/dxmt-ios/build.sh 重建 DXMT 静态库，包含 madeira_atomic32、madeira_geometry_passthrough、madeira_ir_unix。
- Xcode 使用 iphoneos 和 Debug，最低系统设为 16.0，同一 bundle ID。签名与本地分发沿用已有开发环境。

本包没有 IPA、SDK 安装包、游戏素材、账号或原始设备日志。当前验证范围见配套实测记录。实验构建不作为公开稳定发行版。

## r49
网易启动器和国服光遇使用新版推荐配置。即使旧配置未更新，客户端也默认将 FEX 已省略的调用返回栈预留限制在每线程 128 KiB，用户显式配置优先。r48 使用附带的 FeverGames 配置在 M2 上验证了商店、“我的游戏”和更新入口。

实验开关 `d3d12-psv-prune = 1` 依赖 `d3d12-use-bound = 1`，仅在随附的剑星实验配置启用。通过 DXIL PSV0 合并顶点与像素阶段或获取计算阶段的声明范围。未识别的元数据、无限范围和其他寄存器空间保留完整资源检查。修改只影响 Metal 资源驻留声明，保留并行管线。
在源码根目录运行 `python3 /path/to/test49.py` 验证解析器。此测试不会推算帧率。关闭实验开关可恢复 r47 的遍历策略。

## r50

将 M2 在 r49 实测到网易官方扫码页的配置设为两个入口共同的第 4 版推荐值，保持用户已编辑的配置。两份附带的 .cfg 供对照。不要把这组设置全局应用到其他游戏。此次采用了网易客户端的“我的游戏 → 光·遇 → 扫码登录游戏”。不包含游戏本体、平台账号或授权码。

资源绑定回归可在源码根目录运行 python3 /path/to/test-bindings50.py 。覆盖根描述符、自动追加偏移、UAV 计数器、计算与图形管线以及回退路径。

## r51

光遇在网易平台和游戏之间切换时，两种窗口的显示范围不同。UIKit 记录 Metal 画面中的归一化位置和桌面坐标。Wine 输入驱动根据按下时的目标窗口选择坐标，用当前游戏客户区换算触点，保留 MPay 与启动器的桌面点击。游戏接管 Metal 层时重新计算显示位置。未改登录、凭据或存档。

使用原有动态 Vulkan 后端，运行 bash build/win32u-unix/build.sh 重新编译驱动，再执行 Debug 构建。可在源码根目录运行 python3 /path/to/test51.py 检查坐标换算。

## r52

《光·遇》的游戏窗口 TgcMainWindow 使用独立触点。网易 SDK 的 NtUniSdkCWebViewWindow 和启动器仍走普通鼠标路径。游戏接管画面时，桌面指针和登录窗口使用游戏显示范围，退出游戏后恢复启动器裁剪。带有 Mac 版 Vulkan 代理库的副本默认设置 SKY_NATIVE_RES=0，避免代理额外放大分辨率。可在对应启动配置中用 env.SKY_NATIVE_RES 覆盖。

在 Wine 消息进入应用前，从当前指针参数同步 MSG.pt 并按目标 DPI 换算。首指按下前先派发一次移动，次指不改变鼠标位置。诊断日志 [sky-contact] 只记录前 16 次游戏按下的窗口、触点编号和坐标。未修改游戏文件、登录凭据、存档或认证流程。服务器返回的登录失效仍可能要求重新授权。

构建时先将 llvm-objcopy 加到 PATH，运行 bash build/wineserver/build.sh 和 bash build/win32u-unix/build.sh，再编译 Debug 331.52。使用默认动态 Vulkan 后端。在源码根目录运行 python3 /path/to/test51.py 和 python3 /path/to/test52.py。后者以模拟桌面和事件队列执行实际消息处理片段，覆盖鼠标停在右下后点击右上、第二指、移动和抬起。仍需真机确认游戏命中。

## r53 台前调度实验

首次试用范围为 iPad 上通过网易启动器打开的《光·遇》。在原有的 Wine 会话里给 TgcMainWindow 分配独立的 Metal 渲染层，通过单独的 UIWindowScene 展示。原窗口保留启动器，登录弹窗在游戏窗口内按虚拟屏幕坐标显示。缩放时，游戏和弹窗使用相同的显示比例。游戏窗口断开时，游戏视图回到主窗口，可通过“打开光·遇窗口”重新申请窗口。若设备没有启用多窗口支持、正在使用外接显示器或设置 env.TONY_STAGE_SKY = 0，则沿用单窗口路径。

构建需包含 Info.plist 和 Swift、ObjC、Wine 驱动的修改。使用 r52 的 Wine 构建步骤后做 Debug 331.53 编译。在源码根目录运行 python3 /path/to/test53.py 检查配置和窗口路由。离线测试不能证明台前调度已成功分配第二个窗口。M2 上仍要验证首帧、授权、两个窗口的独立缩放、焦点和关闭后的行为。

## r56 设备测试版

与 r53 共用 Wine 12 RC3 和 Debug 构建。r54 和 r55 用于中间诊断。
* Steam 版《极品飞车：热度》按 App ID 1222680 或 NeedForSpeedHeat.exe 启用已有的 EA CEF 兼容路径，保留 x64 映像分配规则。Heat-1222680-r58.cfg 可用于相同的手动配置。EA 账号和 Steam 许可仍由各自平台验证。可用单游戏 env.MADEIRA_EA_CEF = 0 关闭。没有把 EA 的本地库支持视为 Steam 版游戏已可启动。
* 在 ARM64EC Wine 的 RtlEnter、RtlTryEnter、RtlLeaveCriticalSection 中，对未按 4 字节对齐的计数使用分组互斥更新。对齐分支保留直接原子操作。用 build/wine-pe/build-ntdll.sh 重建，并查看实际生成的 ARM 指令，检查 TryEnter 在独占读取之前测试低两位。
* DXMT 在 Metal 拒绝预编译内部命令库后检查 MTLB 文件头和三项函数名，符合时才重试 iOS 原生库。覆盖 iPadOS 16 和 17。运行 MADEIRA_ONLY=winemetal_unix bash build/dxmt-ios/build.sh 重建已配好的工作树。在完整构建树运行 python3 /path/to/test-metal56.py 验证 PE 库识别。
* 《寒蝉鸣泣之时》310360 默认采用 32 位 Unity Mono 兼容设置。第二台设备还单独试用 D3D9。STEINS;GATE 0 的启动器与 Game.exe 都再次向 Steam 请求启动，r56 恢复原版启动器，没有保留 r55 的批处理试验。
* D3D12 使用有明确边界的 PSV0 信息排除没有使用的根描述符。对超出堆尾的保留范围只检查活跃描述符，实际越界、无界或无法解析时保留完整路径。并行管线设置未改。通过 bash build/madeira-d3d12/build-pe.sh 构建后将 out-pe 中的 d3d12.dll 和 madeira_d3d12.dll 复制到 app/Madeira/arm64ec-windows。
* 在源码根目录执行 python3 /path/to/test54.py 和 python3 /path/to/test-bindings54.py。两项测试要求本机 C 编译器支持 AddressSanitizer 和 UBSan。主机测试不能代替真机游戏验证。

## r57 测试版

* Steam 版《极品飞车：热度》推荐设置加入 EA Chromium 的内存布局和 DXMT 窗口切换设置。首次启动前，仅在 Wine 与 wineserver 均未运行时，向 user.reg 补齐 EA 五个程序缺失的 DLL 选项。四个程序禁用 winegstreamer，两个浏览器程序使用 iPad 内置的 d3d11 和 dxgi。EADesktop 同时属于两组。共享同一 Wine 容器的其他游戏如果也调用这些 EA 程序，会使用相同设置。未更改系统全局 DLL 选择。已有条目保留。全局 env.MADEIRA_HEAT_EA_DEFAULTS = 0 可停止自动补写，已写入的选项会保留。仅在登录和运行实测后才能判断效果。
* A10X 上 Metal 对没有附件格式的两个内部顶点管线报错。对不支持 Apple4 的设备，在无附件、无片元函数、禁用光栅化且顶点函数为 DXMT 内部的 gs_draw_arguments_marshal 或 ts_draw_arguments_marshal 时，设置 BGRA8 且禁止颜色写入。其他管线保持原样。
* 用 r56 的 winemetal_unix 重编命令，再使用 Debug 配置构建 Tony WinPad。验证命令为 python3 tests/host/check-game-recommendations.py --require-swift 和 python3 /path/to/test57.py。后者只向临时前缀写入合成样例。

## r58 测试版

* 《热度》推荐设置 v2 仅为这个游戏加入 env.MADEIRA_WOW_SMALL_VA_SLOTS = 4。M2 iPadOS 16.1 上 EA 安装器的第三个 32 位进程被默认的两个窗口上限挡住，Wine 报 guest-window-reserve 0xc0000017，外层 EA 安装日志报 0x80070006。提高上限不会预先分配对应大小的物理内存。遇到上轮失败后跳过安装的情况，在游戏的一次性安装选项中选“下次启动时运行”。不要选择“标记为完成”或“重置”。
* A10X 上 DX9 普通单层画面提交了 renderTargetArrayLength=1，Metal 把它当成不支持的分层渲染。只对不支持 Apple4 的 iOS 设备将单层还原为非分层，保留指定的 slice，不改变多层请求。编译和主机验证同 r57。A10X 的《寒蝉》测试额外使用了单游戏启动参数，不保证已经可玩。

## r59 可选诊断版本

* 在 M2 上，EA 离线安装辅助进程复用了 control.exe 退出后归还的内存。运行到 ntdll 入口时发生了非法指令，辅助进程退出。目前不能断定两者有因果关系。本版可选 env.MADEIRA_CHILD_NTDLL_FRESH = 1，仅在子进程加载 ntdll 时优先使用还未分配的连续空间。原有地址范围检查、可执行权限检查和空间不足时的复用策略保持不变。默认关闭。已安装的 r57、r58 不含这个开关。
* 在已准备依赖的 iOS 16 构建树根目录运行 bash /path/to/nt59.sh 增量重编 virtual_ios.c，再构建 Debug IPA。运行 python3 /path/to/test59.py 核对分配策略。本版本在主机通过构建，尚待真机验证。

## r60 《寒蝉鸣泣之时》第一章

* 仅匹配 Steam 310360、对应安装目录或 Steam 内的 HigurashiEp01.exe。Unity 5 的单游戏设置保留可写可执行页的跨页检查，启用线程挂起并避开持有 FEX 锁的线程。仅在 iPad7,1 至 iPad7,4 上额外请求 960×720 窗口、D3D9、WineD3D 和 Zink。A10X iPad7,2 通过 r58 加同等手动配置验证了可读的标题画面。标题栏仍有缺字，尚未验证完整流程。
* Higurashi-310360-A10X.cfg 是该机型的参考配置，请勿写入全局配置。已有手动设置时先检查重复项。重新构建和推荐配置测试同 r57，ntdll 增量编译同 r59。r60 IPA 尚未在设备安装。

## r61 修复界面读取 JIT 统计时的卡死

* A10X 上 WinPad 主线程在 LibraryModel.poll 读取 JITPoolMeter.current 时卡在互斥锁，后台线程持有同一把锁并在 JITPoolSmall.save 的系统通知里等待。此时游戏仍在提交画面。现在只在锁内更新状态，释放锁后保存历史。并发更新合并为最近的快照，并保留周期写入标志。
* 在源码根目录运行 python3 /path/to/test61.py。测试使用独立的临时偏好设置，阻塞统计写入后读取 UI 快照，提交 200 个并发更新，恢复写入并验证峰值。再跑 python3 tests/host/check-jit-pool-meter.py 和 python3 tests/host/check-pool-fit.py。保留 Debug 配置并设置 CURRENT_PROJECT_VERSION=331.61。

## r62 Wine ARM64 线程读取

* r61 在《寒蝉》打开设置后发生访问异常。A10X 日志显示指令 b87c6a4c 读取 0x2000，x18 为 0，线程的 TEB 槽有值。对基址为 x18、目标与索引不重叠的普通 32 位和 64 位整数寄存器偏移加载，改为用目标寄存器暂存线程指针，避免把中间值放在可能被清空的 x18 上。保留别名、写回、存储、浮点和 SIMD 原处理路径。该修改适用于两台设备的同一套 Wine 代码。
* 运行 python3 /path/to/test62.py 检查出错指令、32,768 种组合和五类反例。重编命令同 r59，Debug 版本号为 331.62。版本试验包只包含源码差异和验证材料，需 r29 源码基线。

## r63 Wine ARM64 零寄存器写入

* A10X 上 r62 从《寒蝉》设置界面返回时，处理 WOW 线程数据的指令 f90a4e5f 以空的 x18 为基址，在 0x1498 发生写入异常。对 iOS 17 以上设备，只有 Wine 代码池内、基址 x18 已清零、当前线程 TEB 有效、写异常、指令为整数 STR 零寄存器且偏移与故障地址一致、访问完整落在 TEB 前 8 KiB 内时，才在当前线程的真实 TEB 完成目标字段清零。未改变全局内存保护。
* 在已编译的 r29 Wine 12.0-rc3 树上，依次应用本压缩包内单一累计补丁及上文的组件重编步骤。r62 的 virtual_ios.c 使用 bash /path/to/nt59.sh，r63 的 signal_arm64_ios.c 使用 bash /path/to/nt63.sh。保留 Debug，版本号 331.63。运行 python3 /path/to/test63.py 检查该指令及宽度、地址范围、无效指令。此测试没有覆盖完整的游戏剧情。

## r64 Wine 取指故障

* 在 M2 iPadOS 16.1 中，EA 安装器辅助进程的 wow64.dll 入口位于重用的代码页。取指故障时，Mach 处理器把入口的 str x30,[sp,#-16]! 当成对故障地址的写操作，两个指令字变成 LR 的低位和高位。现在只有数据地址不同于 PC 的内存访问异常可以进入 Mach 写入模拟路径，SIGBUS 也排除取指故障。未改变页保护或映射权限。
* 在已准备的基线编译树按 r63 的 nt63.sh 重编 signal_arm64_ios.c，Debug 版本号 331.64。可使用 python3 /path/to/test64.py 检查异常分类。此包为实验差异，不包含 EA 或 Steam 安装文件。

## r65 《极品飞车：热度》推荐配置 v3

* Steam 1222680 首次运行需要 Wine Mono。通过设置中的 .NET Framework 安装，M2 测试用 WineMono.swift 固定的 11.0.0。使用 Wine Gecko 2.47.4 显示协议内容。按 EA 官方向导安装并登录。若曾失败，选择下次启动时运行安装器。
* 开启内置的 64 位 msiexec、优先给子 ntdll 分配新空间，32 位进程窗口上限从 4 调至 7。均为本游戏选项，保留用户已有的手动值。Heat-1222680-r65.cfg 为示例。r64 在 M2 使用同等设置测试，r65 将设置编入推荐列表。主机检查用 python3 tests/host/check-game-recommendations.py --require-swift。按 r64 构建，版本号 331.65。

## r66 第七个 32 位进程的地址范围

当小地址空间设备请求至少七个 32 位进程，CoreAnimation 测得的上界落在 40 至 44 GiB 之间，且 FEX 原来需要重新选址时，先在 44 GiB 处尝试完整的非覆盖预留。若空间不足或预留失败，继续原搜索。M2 安装 EA 时发现原来的 8 GiB FEX 区间占用了第七个窗口的最后 128 MiB。此改动只消除一个冲突来源，不能保证所有安装程序都能启动。

在源码树内使用 python3 /path/to/test66.py 验证边界，再依次执行与 r63 相同的 nt59.sh、nt63.sh，Debug 构建号 331.66。

## r67 与 r68 真机实验

M2 上《热度》的 Steam 安装器已完成，启动游戏时 EA app 的 chrome_elf 和 libcef 仍会先后申请 32 GiB 对齐的独立地址段。r67 的 MADEIRA_CEF_SMALL_PA 只用于地址分配诊断，默认关闭。它只将 FEX 移到 52 GiB 并试验第一组池，不能满足第二组，不是登录修复。实测后已恢复原游戏配置，不要用它覆盖 EA 文件或重置安装记录。

r68 针对 DXIL 描述符表分别解析顶点与像素阶段的 PSV0。根参数按可见性选取对应的有效掩码，所有阶段可见时使用并集，未识别的着色器保留完整路径。先运行 python3 ../test-bindings54.py 和 python3 ../test49.py，然后重编 build/madeira-d3d12/build-pe.sh 并复制 out-pe/{d3d12.dll,madeira_d3d12.dll} 到 app/Madeira/arm64ec-windows。Wine 步骤同 r66。保持 Debug，构建号 331.68。保留并行管线。
StellarBlade-3489700-r68.cfg 是独立测试配置，试用 4096 MB 显存预算、提前调整预算和共享参数缓冲区。未更改用户的画质或存档。
STEINS-GATE-0-825630-zh.cfg 适用于简体中文启动器。仅启用 Wine 简体中文与 Steam 游戏进程跟踪，不修改启动脚本、程序或 Steam 登录。此配置未验证进入游戏。

## r69 启动器窗口

r69 的 STEINS-GATE-0-825630-fit.cfg 另开 MADEIRA_SG_LAUNCHER_FIT，作用于 Wine 桌面模式的 STEINS;GATE 0 主对话框，保留原始纵横比。原版按钮位置和图像不变。缩放使用触屏逆变换所用的同一个原点和比例。窗口销毁或隐藏时还原。测试时发现 Steam 偶发 Application load error S:0000065432，仍未进入游戏。此配置为诊断用。
在 PATH 中加入 toolchains/llvm-mingw-20260421-ucrt-macos-universal/bin，重编 bash build/win32u-unix/build.sh。运行 python3 ../test69.py。其余步骤同 r68，Debug 构建号 331.69。

M2 的 r67 和 r68 均曾进入同一存档，取进入后各十个连续采样窗，视角不同。r67 为 298 帧 / 50.9 秒，r68 为 540 帧 / 50.6 秒。两次最后进程余量都低于 25 MB，退出原因仍需进一步验证，不能视作稳定版本。r69 包含 r68 的图形修改，未在 M2 复测。

## r70 至 r72 · 双机测试

* r70 为 STEINS;GATE 0 中文启动器的 570×389 主对话框增加 iPad 绘制的外观，保留游戏自己的画面和输入。画面设置等子窗口仍由 Wine 绘制。若要保留原界面，可在 STEINS-GATE-0-825630-fit.cfg 中另加 env.MADEIRA_SG_CLASSIC = 1。A10X 曾遇到 Steam 的 S:0000065432，另一次正常启动并到达标题画面，不能保证每次启动成功。
* r71 改进 D3D12 对几何、外壳、域着色器资源访问范围的判断。仅对启用了 d3d12-use-bound 和 d3d12-psv-prune 的配置有效。未能识别的资源范围仍采取保守路径。M2 使用 StellarBlade-3489700-r68.cfg。
* r72 在 r71 的基础上仅调整 Winios 的游戏窗口和标题字距。启用上述 STEINS;GATE 0 配置后让 16:9 游戏区域适配 iPad 窗口，遮住底下的 GDI 桌面。触摸仍使用游戏客户区的坐标变换。
* 构建沿用 r69 的流程，包含 r71 重编的两个 D3D12 DLL，Debug，构建号 331.72。另运行 python3 ../test72.py 测试游戏画面映射及 python3 ../test-bindings54.py 测试绑定范围。

### M2 画质实测配置

IPA 不会自动改画质。sb-low.py 用于离线生成同款低画质配置。先退出游戏，单独复制 SB/Saved/Config/WindowsNoEditor 下的 GameUserSettings.ini 与 Engine.ini 到一个新的备份文件夹，保留原件。在 Mac 运行 python3 sb-low.py 备份文件夹 新文件夹。脚本针对本次高画质输入，要求 Engine.ini 没有 SystemSettings 节，输出不覆盖旧文件。请先核对两份差异，确认适用后仅替换同名配置。要还原就换回这两份原件。无需更改存档。画面分辨率档位设为 75，低画质，纹理池 512 MiB，关闭部分光影和后处理。没有打包用户数据。

## r73 · 遮挡查询交付与 M2 远景实验

D3D12 的 mad_vis_retire_ex 按提交顺序发布到目标批次。旧路径单次只发布最前面的 64 个，可能在目标到达前返回。修订后遍历完整前缀，不影响后续新提交。查询写入使用无溢出的范围判断。日志 [winpad-vis] 统计每台图形设备的完成数、查询请求数、交付数、拒绝数和待处理队列峰值。没有改用强制所有物体可见。主机测试通过不意味着游戏命中这个边界条件。用 r72 相同流程重编两个 D3D12 DLL，并用 Debug 331.73 构建。运行 python3 ../test73.py 做边界与次序测试。

M2 第二套画质试验用 sb-landscape.py 从最初高画质配置生成。使用方式同 sb-low.py，选择其中一个脚本，分别从原始备份运行。这个脚本保留上轮地面实验参数，将环境物体、环境贴图和植被设为中等，视距档位为 2，贴图池为 896 MiB。高低画质复测的帧率不代表此版本的表现。诊断时的 skip-ps 和 skip-ps-cycle 不在配置里。现有游戏进程和存档不由脚本操作。

## r74–77 · iPadOS 16 下的图像设置、六面深度和插帧

- WineMetal 在 iOS 17 之前从传给 Metal 的纹理描述中移除 0x20。保留着色器读写标志及 Metal 调试校验。此改动解决创建纹理阶段的断言，不提供新系统独有的 GPU 原子能力。
- 开启 cube-depth-instances 后，针对可识别的六面点光源深度及深度复制几何着色器，将六面展开到实例，按行重写 DXIL 输入输出。仅用于已验证配置。该路径并未实现任意几何着色器。更新后重编 madeira_geometry_passthrough、madeira_ir_unix、winemetal_unix 和 D3D12 PE。把生成的 DLL 放入 app/Madeira/arm64ec-windows 再构建 iOS Debug。检查游戏日志中实际创建及绘制计数。
- 附件 StellarBlade-3489700-r77.cfg 是单游戏覆盖项，合并前保留自己的设置。游戏库另选 1440×1080、等比适配、实验性帧生成。MetalFX spatial 将交换链图像放大到 2732×2048。游戏内部另选 FSR 3 质量档时，内部渲染分辨率会低于 1440×1080。关闭游戏内 AMD 帧生成，避免重复插帧。
- iOS 16 实现用 Metal 双向亮度块匹配，上一帧和当前帧投影到中间时刻，低置信度区域回落到当前帧。无引擎深度与运动矢量，快速运动、遮挡与 UI 可能有重影，会增加延迟。间隔过大、显示队列不足和超出刷新预算时跳过。iOS 26 仍走系统插帧。设备日志 winpad-fg16 中的 shown 和 mid 为实际显示回调中 presentedTime 大于零的原帧和插帧数，除以 s 得对应帧率。submitted 表示提交数。
- 在源代码根目录运行 python3 /path/to/test77.py 可编译 iOS 16 Metal 内核并在 Mac Metal 上验证静止及四种水平平移。仅为合成图回归测试。包中没有游戏着色器、游戏资源、存档或账户数据。

## r78 · 间接绘制

为六面深度路径补齐 DrawIndirect 和 DrawIndexedIndirect。GPU 上将剔除后的计数和起始实例扩展六倍，原始缓冲区保持不变，输出跟随命令列表的分配生命周期。着色器参数与绘制参数使用同一个展开后的实例基址。重新构建 PE 时检查 helper kernels 成功嵌入 iOS 16 metallib。可在 Mac 运行以下合成测试。

```sh
clang -fobjc-arc -framework Foundation -framework Metal /path/to/test78.m -o /tmp/check-indirect78
/tmp/check-indirect78 madeira-d3d12/src/pe/mad_kernels.metal
```

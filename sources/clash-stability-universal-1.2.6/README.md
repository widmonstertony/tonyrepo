# Clash Stability 1.2.6 — 通用安装包 / Universal Installer

一个 `com.codex.clashstability` 包包含四份已验收、签名逐字节保留的运行程序，安装时按型号、系统构建以及 `systemhook.dylib` / `gen/dyld` 的完整 SHA-256 精确选择其一：

| 安装时精确选择 | 对应配置 | 越狱环境 |
|---|---|---|
| `ios16_3013` | iPad14,6 / 16.1 (20B82) | Dopamine 3.0.13 · CoC 任意版本号（仅校验 magicx 指纹，已实测 19.32.24，含 `sandyd` / `idownloadd` / `startup` 服务适配） |
| `ios16_3011` | iPad14,6 / 16.1 (20B82) | Dopamine 3.0.11 (原 1.0.58) |
| `ios17_3013` | iPad7,2 / 17.7.11 (21H461) | Dopamine 3.0.13 · CoC 任意版本号（仅校验 magicx 指纹，已实测 19.32.24，含 `sandyd` / `idownloadd` / `startup` 服务适配） |
| `ios17_3010` | iPad7,2 / 17.7.11 (21H461) | Dopamine 3.0.10 (原 1.1.0) |

未知设备、系统构建或越狱文件组合在解包前拒绝安装。

## 安装与回退

1. 退出 Clash of Clans。
2. 在 Sileo 中升级/安装 **Clash Stability 1.2.6**，Choicy 允许列表保留放行 **ClashTraceDiagnostic**。
3. 重新打开 CoC。无需重启 SpringBoard 或设备。

历史正式包（`1.2.5`、`1.2.0`、`1.0.58`、`1.1.0`）保留在 `debs/` 目录供回退；完整底层 C 源码保留在私有仓库。

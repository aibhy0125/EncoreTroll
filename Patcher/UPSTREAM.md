# Patcher 来源与改动说明

本目录是 [Encore-Lite](https://github.com/px86-dev/Encore-Lite)（作者 px86，
GPL-3.0）`tweak/patcher/` 的 fork，基于 commit `45d16b3`（v0.5.5）。
许可证见仓库根目录 `LICENSE`，第三方声明见 `THIRD_PARTY_NOTICES.md`。

复制的文件：`main.mm`、`rewrite.cpp/.h`、`fixups.cpp`、`exports.cpp`、
`metallib.cpp/.h`、`ipa.cpp/.h`、`bytes.h`，以及 `tweak/System.h`、
`tweak/Localization.h`、`tweak/AppleApps.h`、`tweak/ios16/system.h`、
`tweak/ios17/system.h`、`shims/common/SystemVersion.h`（仅调整了 include 路径）。

相对上游的改动（都标有 `EncoreTroll` 注释）：

1. **TrollStore 模式路径**（`main.mm`，`-DENCORE_TROLLSTORE=1 -DENCORE_JAILBREAK=1`）：
   `kData`、`kLibraries`、`kCompat`、`kUIKit`、`kSigner`、`kWork`、`kState`
   等原本指向越狱目录的路径，改为从 App 包内 `EncoreResources/` 与 App 容器
   tmp（环境变量 `ENCORE_TROLL_WORK`）解析。helper 与 `ldid` 就放在 App 包根目录，
   用 `_NSGetExecutablePath` 定位，不依赖 `NSBundle`。
2. **新增 `convert <input.ipa> <output.ipa>` 命令**：解包 IPA → 找
   `Payload/*.app` → 通用二进制瘦身到 arm64 → 拒绝仍有 FairPlay 加密的输入
   （不解密）→ 移除当前系统不认识的扩展 → 以子进程运行上游的 `probe` →
   调用上游的 `makeStandalone`（最低版本降到当前系统，如 16.0）→ 打包输出。
   本质是上游 `exportApp` 的后半段，去掉解密、换成解密版 IPA 输入。
3. **新增 `unzip.cpp/.h`**（上游没有）：zlib 流式解压 IPA，保留执行位与包内
   符号链接，拒绝路径穿越。
4. usage 提示改为 convert/probe。

上游的越狱命令（`patch`/`auto`/`restore` 等）代码保留未删，但 EncoreTroll
不会调用它们；它们引用的路径在 TrollStore 模式下也已重定向到容器内。

兼容库与数据文件**不在本仓库里**：构建时由 `scripts/fetch-resources.sh`
从官方 rootless 包（repo.px86.dev，SHA256 固定）提取。

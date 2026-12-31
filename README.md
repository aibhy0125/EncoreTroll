# EncoreTroll（巨魔版转换 App）

[![构建](https://github.com/aibhy0125/EncoreTroll/actions/workflows/build.yml/badge.svg)](https://github.com/aibhy0125/EncoreTroll/actions/workflows/build.yml)

> 本项目 fork 自原作者 [kuma-zen/EncoreTroll](https://github.com/kuma-zen/EncoreTroll)，兼容库来自 [px86-dev/Encore-Lite](https://github.com/px86-dev/Encore-Lite)，感谢原作者。

把**已解密、要求 iOS 17/18 的 IPA** 转换成本机 iOS 16 能运行的版本，
**全程在手机上完成，不需要越狱**。转换器本身用巨魔（TrollStore）安装，
转换结果也用巨魔安装。

原理：复用 [Encore-Lite](https://github.com/px86-dev/Encore-Lite)（px86，
GPL-3.0）的改写 machinery——扫描 App 缺失的系统符号、改写导入表、把兼容库
`EncoreApps16` 等嵌入 App 自己的 `Frameworks/e`、把最低系统版本降到当前
系统、重新签名。越狱版 Encore-Lite 是在越狱环境里对 App Store 安装的 App
做这件事；EncoreTroll 把同套代码装进一个带巨魔权限的 App 里，对你喂给它的
解密版 IPA 做这件事。

目标设备示例：iPhone 14 / iOS 16.0.3 / 已装巨魔。iOS 17.0–17.3 的巨魔
设备理论上也能用（包内带了对应版本的兼容库），但未经测试。

## 限制（先看这个）

- **输入必须是已解密的 IPA**。本工具不解密、不越狱，也不能骗 App Store
  下载高版本 App。加密包会被明确拒绝并说明原因。
- **要求 iOS 26 的 App 无法转换**（iOS 16 打不开它的加密，Encore-Lite
  本身也不支持）。
- 转换后的 App **没有越狱 Hook 修复**：个别 App 可能闪退或功能残缺
  （例如部分反射字段名、SVG 符号、隐藏越狱检测相关的修复缺失）。
- 需要新版 SwiftUI 的 App，Lite 兼容库覆盖不了。
- 小组件内存上限、蜂窝网络等系统级修复带不过去；当前系统不认识的扩展
  类型会被移除；Apple Watch App 会被去掉。
- 推送、iCloud、App Groups 等权限在巨魔重签后可能失效。
- 大型 App 转换吃存储（约需输入文件 3 倍空间）和内存，转换时请保持
  App 在前台、手机电量充足。
- 只转换你有权使用的 App 包；解密 IPA 来源请自行甄别安全性。

## 构建：GitHub 云构建（推荐，不需要 Mac）

本仓库的 GitHub Actions 会在 macOS 云端机器上自动编译出
`EncoreTroll.tipa`。你只需要一个 GitHub 账号：

1. 登录 [github.com](https://github.com)，点右上角 **+ → New repository**，
   仓库名随意（例如 `EncoreTroll`），选 **Private** 或 Public 都行，
   不要勾选自动生成 README，点 **Create repository**。
2. 把本项目的所有文件推上去。两种方式任选：
   - **网页上传**：在新建的空仓库页面点 **uploading an existing file**，
     把项目文件夹里的全部文件拖进去（注意 `.github` 文件夹也要传，它是
     云构建的配置；如果拖拽时漏了隐藏文件夹，可以在仓库里手动
     **Add file → Create new file**，文件名填
     `.github/workflows/build.yml`，把本项目同名文件内容粘贴进去）。
     然后点 **Commit changes**。
   - **git 命令**（电脑上装了 git 的话）：
     ```bash
     cd EncoreTroll
     git init -b main
     git add -A
     git commit -m "EncoreTroll"
     git remote add origin https://github.com/<你的用户名>/EncoreTroll.git
     git push -u origin main
     ```
3. 打开仓库的 **Actions** 标签页。推送后会自动开始一次构建
   （名字叫「构建 EncoreTroll.tipa」）；也可以点 **Run workflow**
   手动触发。等它变绿（一般几分钟）。
4. 点进这次构建记录，页面底部 **Artifacts** 里下载
   **EncoreTroll-tipa**，解压得到 `EncoreTroll.tipa`。
   （如果下载的是 zip，里面的 `.tipa` 才是安装包，别把外层 zip 改名。）
5. 把 `EncoreTroll.tipa` 传到 iPhone（隔空投送、文件 App、网盘都行），
   用**巨魔**打开安装。

想发一个正式版本时，打一个 `v` 开头的标签（例如 `v0.1.0`）推送，
Actions 会自动把 `.tipa` 附到 GitHub Release 上，下载更方便。

## 构建：本地 Mac（可选）

装有 Xcode / Command Line Tools 的 Mac 上：

```bash
brew install ldid   # 宿主机签名工具，只需一次
./build.sh
# 产物：dist/EncoreTroll.tipa
```

`build.sh` 会自动：从官方源下载 Encore-Lite rootless 包并提取兼容库/数据
文件（SHA256 固定校验）、从源码编译 arm64 iOS 版 `ldid`
（ProcursusTeam/ldid v2.1.0 固定 commit，adhoc 签名专用配置）、编译
App 与 helper、签名、打包。

## 使用

1. 用巨魔安装 `EncoreTroll.tipa`，打开「Encore 转换」。
2. 点「选择 IPA 文件」选一个**已解密**的 iOS 17/18 IPA；
   也可以从文件 App / 其他应用把 IPA 分享到「Encore 转换」。
3. 点「开始转换」，看日志跑完。转换在本机进行，大 App 可能需要几分钟。
4. 点「用巨魔安装」，在弹出的列表里选 TrollStore；或先「分享 / 保存」
   把转换结果存下来再手动安装。
5. 转换结果保存在 App 的 `Documents/Converted/`，也可以在文件 App 里
   （「我的 iPhone → Encore 转换」）找到。

## 第一个测试 App 候选

先拿开源小 App 验证整条链路，别一上来就转大 App：

- **[MiniWatts](https://github.com/ResistanceTo/MiniWatts)**（Apache-2.0）：
  要求 iOS 17，Releases 里有未签名 IPA。注意它用了私有 API，
  转换后个别功能可能异常，但适合验证「解包→改写→安装→启动」全流程。
- **[Signet](https://github.com/and101/Signet)**（MIT，要求 iOS 17+）：
  备选测试对象。

本仓库不附带任何第三方 IPA，请自行到上述仓库的 Releases 下载。

## 项目结构

```
App/            UIKit 界面（中文）、Info.plist、权限
Helper/         encore-helper 与 ldid 的权限
Patcher/        Encore-Lite patcher 的 fork（见 Patcher/UPSTREAM.md）
scripts/        fetch-resources.sh：下载官方包提取兼容库/数据/许可证
tests/          unzip 模块的独立测试
build.sh        macOS 构建脚本（本地与 CI 共用）
.github/        GitHub Actions 云构建
```

## 致谢与许可证

- 转换核心来自 [Encore-Lite](https://github.com/px86-dev/Encore-Lite)
  by px86，GPL-3.0；本项目同为 GPL-3.0（见 `LICENSE`）。
- 兼容库与数据文件在构建时从 Encore-Lite 官方包提取，含其第三方声明
  （见 `THIRD_PARTY_NOTICES.md`，包内 `EncoreResources/licenses/` 也有副本）。
- `ldid` 来自 [ProcursusTeam/ldid](https://github.com/ProcursusTeam/ldid)，
  构建时从源码编译。
- root helper 的启动方式参考 TrollStore 的 TSUtil（persona spawn）。
- 与 Apple 及各 App 开发者无关。

> 构建说明：GitHub Actions 使用 `macos-latest` 机器；若排队超时被取消，重新运行工作流即可。

<div align="center">

<img src="assets/images/icon.png" alt="XGENT.ai HTTP Proxy" width="88">

# XGENT.ai HTTP Proxy

基于 mihomo（Clash.Meta）的多平台代理客户端，fork 自
[FlClash](https://github.com/chen08209/FlClash)。简单易用、开源、无广告。

[English](README.md) · **简体中文**

[源码仓库](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy) · [下载](#下载) · [从源码构建](#从源码构建)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="MacBook 与手机上的 XGENT.ai HTTP Proxy 界面" src="snapshots/preview.png" width="92%">
  </picture>
</p>

## 特性

- **Windows、macOS、Linux 三端一个应用**，桌面端提供 x64 与 ARM64 构建。
- **mihomo 内核**：规则路由、代理组、延迟测试、系统代理与 TUN 模式。
- **订阅配置**：支持链接或文件导入，内置编辑器、覆写脚本与自定义规则、代理和代理组。
- **实时视图**：连接、请求、DNS 查询与日志。
- **Material You 设计与 Apple 风格交互**：动态取色、明暗主题、连续圆角、多档高度贴片，布局随手机到桌面自适应。
- **签名的自托管更新**：应用只安装清单带有效 Ed25519 签名、文件哈希与清单 SHA-256 一致的更新；下载拒绝跳转与非 HTTPS 端点。
- **备份与恢复**：WebDAV 或本地文件。
- **平台细节**：桌面端托盘菜单、全局快捷键与按应用代理。
- **开源无广告**，采用 GPL-3.0 许可证。

## 下载

安装包发布在自托管更新源 [download.xgent.ai/http-proxy](https://download.xgent.ai/http-proxy/)。应用从该源检查更新；
每个发布是一份签名清单与它点名的安装包。

| 平台 | 安装包 | 说明 |
| --- | --- | --- |
| Windows 10 及以上 | 安装器（`.exe`）或便携 `.zip`，x64 与 ARM64 | ARM 笔记本选 ARM64。 |
| macOS 12 及以上 | Apple Silicon 与 Intel 的 DMG，已签名并公证 | 更新在应用内安装。 |
| Linux | `.deb`、`.rpm` 与 AppImage，x64 与 ARM64 | 托盘图标见下方说明。 |
| Android | 可从源码构建；安装包计划后续发布 | |

**macOS 首次启动**

应用已签名并公证，Gatekeeper 可正常打开。后续更新在应用内安装。

**Linux 托盘图标**

托盘图标是 StatusNotifierItem。KDE Plasma、XFCE 与多数面板直接显示；GNOME 需要
AppIndicator and KStatusNotifierItem Support 扩展。

**无人值守桌面**

应用在免责声明被接受后才会启动内核。在无人点击的场景（如容器）里，在应用环境中设置
`FLCLASH_ACCEPT_DISCLAIMER=1` 即视为首次启动时接受。

## 使用

**从链接导入订阅。** 打开如下形式的链接即可把订阅导入应用；`clashmeta://` 与 `xgent://` 同样有效。

```text
clash://install-config?url=<URL 编码后的订阅链接>
```

**Android 自动化。** Tasker、MacroDroid 等应用可以通过启动导出的确认入口 start/stop/toggle 代理；每次自动化
触发都会先弹系统确认框，确认后才执行：

```text
ai.xgent.httpproxy.action.START
ai.xgent.httpproxy.action.STOP
ai.xgent.httpproxy.action.TOGGLE
```

在电脑上同样可以通过 adb：

```bash
adb shell am start -a ai.xgent.httpproxy.action.TOGGLE
```

## 从源码构建

需要 [Flutter](https://docs.flutter.dev/get-started/install) 3.50（发布构建要求 3.50.1）、
[Go](https://go.dev/dl/) 1.27 与经 rustup 安装的 [Rust](https://rustup.rs/)。各平台在自己的主机上构建，Android
除外（任何主机都可构建）。

```bash
git clone --recursive https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy.git
cd xgent-ai-http-proxy
flutter pub get
dart run tool/package.dart macos   # 或 windows、linux、android
```

产物在 `dist/`。Go 内核与 Rust 库在 Flutter 构建过程中一并编译。

| 平台 | 额外需要 |
| --- | --- |
| Android | 带 NDK 的 Android SDK。`--arch arm64` 可只构建单 ABI。 |
| Windows | 内核需要 GCC（MinGW-w64）。本期不产出安装器。 |
| macOS | Xcode 与 Node.js。脚本会用 npm 安装 `appdmg`。发布构建会对 DMG 签名并公证。 |
| Linux | Debian 或 Ubuntu。脚本用 apt 安装构建依赖并下载 `appimagetool`。 |

其余选项（如 `--targets` 只构建部分格式、`--dry-run` 列出将写入的文件）见
`dart run tool/package.dart --help`。

## 来源与许可

本项目是 chen08209 的 [FlClash](https://github.com/chen08209/FlClash) 的 fork，遵循
[GPL-3.0 许可证](LICENSE)；内核以 [chen08209/Clash.Meta](https://github.com/chen08209/Clash.Meta)
（MetaCubeX/mihomo 的 fork）交付，同为 GPL-3.0。本 fork 延续 GPL-3.0 并在
[git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy) 公开源码。打包的
第三方素材清单见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

缺陷与功能请求请到[源码仓库](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy)提出。

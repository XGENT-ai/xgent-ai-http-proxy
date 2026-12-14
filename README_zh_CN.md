<div align="center">

<img src="assets/images/xgent-app-icon.png" alt="XGENT.ai HTTP Proxy" width="88">

# XGENT.ai HTTP Proxy

基于 mihomo（Clash.Meta）的多平台代理客户端，fork 自
[FlClash](https://github.com/chen08209/FlClash)。简单易用、开源、无广告。

[English](README.md) · **简体中文**

[源码仓库](https://github.com/XGENT-ai/xgent-ai-http-proxy) · [下载](#下载) · [从源码构建](#从源码构建)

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

本期发布面向 macOS。自托管更新源为 [download.xgent.ai/http-proxy](https://download.xgent.ai/http-proxy/)；
每个发布包含一份签名清单与其中列出的安装包。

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

在电脑上同样可以通过 adb。显式指定组件最稳妥：Debug 包（`applicationId` 带 `.dev` 后缀）的 action 跟随实际
包名，与正式包（`ai.xgent.httpproxy`）不同：

```bash
adb shell am start -n ai.xgent.httpproxy.dev/com.follow.clash.QuickActionConfirmActivity \
  -a ai.xgent.httpproxy.dev.action.TOGGLE
adb shell am start -n ai.xgent.httpproxy/com.follow.clash.QuickActionConfirmActivity \
  -a ai.xgent.httpproxy.action.TOGGLE
```

## 从源码构建

需要 [Flutter](https://docs.flutter.dev/get-started/install) 3.50（发布构建要求 3.50.1）、
[Go](https://go.dev/dl/) 1.27 与经 rustup 安装的 [Rust](https://rustup.rs/)。各平台在自己的主机上构建，Android
除外（任何主机都可构建）。

```bash
git clone --recursive https://github.com/XGENT-ai/xgent-ai-http-proxy.git
cd xgent-ai-http-proxy
flutter pub get
dart tool/package.dart macos --out build/dev-packages   # 也可在支持的主机上构建 windows、linux、android
```

开发包写入 `--out` 明确指定的目录，不放在 `dist/`。Go 内核与 Rust 库在 Flutter 构建过程中一并编译。

| 平台 | 额外需要 |
| --- | --- |
| Android | 带 NDK 的 Android SDK。`--arch arm64` 可只构建单 ABI。 |
| Windows | 内核需要 GCC（MinGW-w64）。本期不产出安装器。 |
| macOS | Xcode 与 Node.js。脚本会用 npm 安装 `appdmg`。发布构建会对 DMG 签名并公证。 |
| Linux | Debian 或 Ubuntu。脚本用 apt 安装构建依赖并下载 `appimagetool`。 |

其余选项（如 `--targets` 或 `--dry-run`）见 `dart tool/package.dart --help`。

## 准备 macOS 发布包

在装有 Developer ID Application 证书并配置了 `notarytool` 钥匙串 profile 的 Mac 上操作。首次发布前，
用 `dart tool/release.dart keygen --out "$SIGNING_DIR"` 在仓库外的受控目录生成更新签名密钥对；私钥文件
带类型标记且已存在时拒绝覆盖，公钥经 `--update-pub-key` 注入正式包。后续更新沿用同一密钥对；私钥不入库，
也不放进发布树。

设置 `SIGNING_DIR`，选用与包版本匹配的标签，然后运行：

```bash
TAG=v1.0.0
NOTARY_PROFILE=xgent-notary
dart tool/package.dart macos --release --tag "$TAG" --env stable --notary-profile "$NOTARY_PROFILE" \
  --update-base-url https://download.xgent.ai/http-proxy/ \
  --update-pub-key "$SIGNING_DIR/update-signing.pub"
dart tool/release.dart stage --tag "$TAG" --channel stable --manifest dist/manifest.json \
  --key-file "$SIGNING_DIR/update-signing.key" --out dist/publish
dart tool/release.dart stage --tag "$TAG" --channel pre --manifest dist/manifest.json \
  --key-file "$SIGNING_DIR/update-signing.key" --out dist/publish
dart tool/release.dart verify --publish-dir dist/publish --pub-key-file "$SIGNING_DIR/update-signing.pub"
```

`stage` 会核对打包时记录的公钥（`dist/manifest.json`）与签名密钥是否一致，任一不符即拒绝；它不从安装包
内独立读取公钥。`pre` 渠道接受预发布与稳定版，
`stable` 渠道拒绝预发布标签。预发布版本只更新 `pre` 渠道（省去 `--channel stable` 那一步）。

打包工具先对 DMG 签名并公证，附加公证票据后才计算哈希。校验和 macOS 真机验收通过后，只发布
`dist/publish/` 中已校验的内容，并保留目录结构：先上传 `<tag>/` 下的全部产物，最后一步才上传并切换
`<channel>/latest.json` 与 `latest.json.sig`。开发包仅用于本地测试，不得上传；`stage` 会拒绝开发包清单。

**签名密钥丢失或泄露时**，已安装版本只信任内嵌的旧公钥，新密钥签出的清单不会被接受，无法经应用内更新
恢复：改用 `keygen` 生成新密钥对并停用旧链（泄露后旧私钥仍能签出旧版本接受的清单，不得继续用它发布），
公告说明需手动更新；经独立可信渠道（官网直接下载）提供内嵌新公钥且平台签名合规的安装包，用户手动安装
一次后恢复应用内更新。

## 来源与许可

本项目是 chen08209 的 [FlClash](https://github.com/chen08209/FlClash) 的 fork，遵循
[GPL-3.0 许可证](LICENSE)；内核以 [chen08209/Clash.Meta](https://github.com/chen08209/Clash.Meta)
（MetaCubeX/mihomo 的 fork）交付，同为 GPL-3.0。本 fork 延续 GPL-3.0 并在
[github.com/XGENT-ai/xgent-ai-http-proxy](https://github.com/XGENT-ai/xgent-ai-http-proxy) 公开源码。打包的
第三方素材清单见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

缺陷与功能请求请到[源码仓库](https://github.com/XGENT-ai/xgent-ai-http-proxy)提出。

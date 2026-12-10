<div align="center">

<img src="assets/images/icon.png" alt="XGENT.ai HTTP Proxy" width="88">

# XGENT.ai HTTP Proxy

A multi-platform proxy client based on mihomo (Clash.Meta), forked from
[FlClash](https://github.com/chen08209/FlClash). Simple to use, open source and ad-free.

**English** · [简体中文](README_zh_CN.md)

[Source](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy) · [Download](#download) · [Build from source](#build-from-source)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="XGENT.ai HTTP Proxy dashboard on a MacBook and a phone" src="snapshots/preview.png" width="92%">
  </picture>
</p>

## Features

- **One app for Windows, macOS and Linux**, with x64 and ARM64 builds on the desktop.
- **mihomo core** with rule routing, proxy groups, latency tests, system proxy and TUN mode.
- **Profiles** from a subscription link or a file, with a built-in editor, override scripts, and custom rules,
  proxies and proxy groups.
- **Live views** of connections, requests, DNS queries and logs.
- **Material You design with Apple-style interaction**: dynamic color, light and dark themes, continuous corners,
  sheets that snap between heights, and layouts that adapt from phones to desktops.
- **Signed self-hosted updates**: the app only installs updates whose manifest carries a valid Ed25519 signature
  and whose files match the manifest's SHA-256 digests; downloads refuse redirects and non-HTTPS endpoints.
- **Backup and restore** through WebDAV or a local file.
- **Platform touches**: a tray menu, global hotkeys and per-app proxy on the desktop.
- **Open source and ad-free**, licensed under GPL-3.0.

## Download

Installers are published on the self-hosted update source at
[download.xgent.ai/http-proxy](https://download.xgent.ai/http-proxy/). The app checks that source for updates; each
release is a signed manifest plus the packages it names.

| Platform | Packages | Notes |
| --- | --- | --- |
| Windows 10 and later | Installer (`.exe`) or portable `.zip`, for x64 and ARM64 | Pick ARM64 on Snapdragon and other ARM laptops. |
| macOS 12 and later | DMG for Apple Silicon and Intel, signed and notarized | Updates install from inside the app. |
| Linux | `.deb`, `.rpm` and AppImage, for x64 and ARM64 | See the tray note below. |
| Android | Builds from source; packages are planned for a later release | |

**macOS first launch**

The app is signed and notarized, so Gatekeeper opens it normally. Updates install from inside the app.

**Linux tray icon**

The tray icon is a StatusNotifierItem. KDE Plasma, XFCE and most panels show it as is; GNOME needs the
AppIndicator and KStatusNotifierItem Support extension.

**Unattended desktop**

The app starts the core only after the disclaimer is accepted. Where nobody can click it, such as a container, set
`FLCLASH_ACCEPT_DISCLAIMER=1` in the app's environment to accept it on first launch.

## Usage

**Import a profile from a link.** Opening a link in this form imports the subscription into the app. The
`clashmeta://` and `xgent://` schemes work the same way.

```text
clash://install-config?url=<URL-encoded subscription link>
```

**Automate on Android.** Tasker, MacroDroid and similar apps can start, stop or toggle the proxy by starting the
exported confirmation activity with one of these actions; every automation trigger asks for confirmation in a
system dialog before it runs:

```text
ai.xgent.httpproxy.action.START
ai.xgent.httpproxy.action.STOP
ai.xgent.httpproxy.action.TOGGLE
```

From a computer, the same works over adb:

```bash
adb shell am start -a ai.xgent.httpproxy.action.TOGGLE
```

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 (release builds require 3.50.1),
[Go](https://go.dev/dl/) 1.27 and [Rust](https://rustup.rs/) installed through rustup. Each platform builds on its own
host, except Android, which builds anywhere.

```bash
git clone --recursive https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy.git
cd xgent-ai-http-proxy
flutter pub get
dart run tool/package.dart macos   # or windows, linux, android
```

Packages land in `dist/`. The Go core and the Rust libraries are compiled as part of the Flutter build.

| Platform | Also needed |
| --- | --- |
| Android | Android SDK with the NDK. Add `--arch arm64` to build a single ABI. |
| Windows | GCC (MinGW-w64) for the core. The installer is not built this release. |
| macOS | Xcode and Node.js. The script installs `appdmg` through npm. Release builds sign and notarize the DMG. |
| Linux | Debian or Ubuntu. The script installs the build packages with apt and downloads `appimagetool`. |

Run `dart run tool/package.dart --help` for the remaining options, such as `--targets` to build only some package
formats or `--dry-run` to list the files a run would write.

## Provenance and license

This project is a fork of [FlClash](https://github.com/chen08209/FlClash) by chen08209, which is released under the
[GPL-3.0 license](LICENSE); the mihomo core ships as the
[chen08209/Clash.Meta](https://github.com/chen08209/Clash.Meta) fork of MetaCubeX/mihomo, also GPL-3.0. This fork
keeps FlClash's code under GPL-3.0 and publishes its sources on
[git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy). Bundled third-party
material is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Bugs and feature requests go to the [source repository](https://git.wsjn.hk/XGENT.ai/xgent-ai-http-proxy).

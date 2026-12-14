<div align="center">

<img src="assets/images/xgent-app-icon.png" alt="XGENT.ai HTTP Proxy" width="88">

# XGENT.ai HTTP Proxy

A multi-platform proxy client based on mihomo (Clash.Meta), forked from
[FlClash](https://github.com/chen08209/FlClash). Simple to use, open source and ad-free.

**English** · [简体中文](README_zh_CN.md)

[Source](https://github.com/XGENT-ai/xgent-ai-http-proxy) · [Download](#download) · [Build from source](#build-from-source)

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

This release targets macOS. The self-hosted update source is
[download.xgent.ai/http-proxy](https://download.xgent.ai/http-proxy/); each release consists of a signed manifest and the
packages it names.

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

From a computer, the same works over adb. Naming the component explicitly is the most reliable form: a debug build
(`applicationId` carries a `.dev` suffix) derives its actions from its own package name, unlike the release build
(`ai.xgent.httpproxy`):

```bash
adb shell am start -n ai.xgent.httpproxy.dev/com.follow.clash.QuickActionConfirmActivity \
  -a ai.xgent.httpproxy.dev.action.TOGGLE
adb shell am start -n ai.xgent.httpproxy/com.follow.clash.QuickActionConfirmActivity \
  -a ai.xgent.httpproxy.action.TOGGLE
```

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 (release builds require 3.50.1),
[Go](https://go.dev/dl/) 1.27 and [Rust](https://rustup.rs/) installed through rustup. Each platform builds on its own
host, except Android, which builds anywhere.

```bash
git clone --recursive https://github.com/XGENT-ai/xgent-ai-http-proxy.git
cd xgent-ai-http-proxy
flutter pub get
dart tool/package.dart macos --out build/dev-packages   # or windows, linux, android on a supported host
```

Development packages go to the explicit `--out` directory, outside `dist/`. The Go core and the Rust libraries
are compiled as part of the Flutter build.

| Platform | Also needed |
| --- | --- |
| Android | Android SDK with the NDK. Add `--arch arm64` to build a single ABI. |
| Windows | GCC (MinGW-w64) for the core. The installer is not built this release. |
| macOS | Xcode and Node.js. The script installs `appdmg` through npm. Release builds sign and notarize the DMG. |
| Linux | Debian or Ubuntu. The script installs the build packages with apt and downloads `appimagetool`. |

Run `dart tool/package.dart --help` for options such as `--targets` or `--dry-run`.

## Prepare a macOS release

Use a Mac with a Developer ID Application identity and a configured `notarytool` keychain profile. For the first
release, generate the update-signing key pair with `dart tool/release.dart keygen --out "$SIGNING_DIR"`, where
`SIGNING_DIR` is a controlled directory outside the repository. The private file carries a type marker, and
`keygen` refuses to overwrite an existing identity; the public key goes into production builds through
`--update-pub-key`. Reuse the same pair for subsequent updates. Keep the private key out of the repository and the
publish tree.

With `SIGNING_DIR` set and the tag matching the package version:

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

`stage` cross-checks the public key the build recorded (`dist/manifest.json`) with the one the signing key
derives, and refuses any disagreement; it does not read a key back out of the installers. The `pre` channel
takes prereleases and stable versions, while `stable` rejects a
prerelease tag. A prerelease updates the `pre` channel only (drop the `--channel stable` step).

Packaging signs and notarizes the DMG, then staples the ticket before hashing it. After verification and the macOS
acceptance check, publish only the verified tree under `dist/publish/`, preserving its paths: upload everything
under `<tag>/` first, and switch `<channel>/latest.json` and `latest.json.sig` in the last step. Never upload a
development output directory: those packages are for local testing, and `stage` rejects them.

**If the signing key is lost or leaked**, installed versions only trust the old public key they embed, so
trust cannot be restored through the in-app update chain: generate a new key pair with `keygen` and retire
the old chain (a leaked key still signs manifests old versions accept; do not keep publishing with it),
announce that a manual update is required, distribute an installer that embeds the new public key and carries
a valid platform signature through an independent trusted channel (direct download from the site), and have
existing users install it manually once; in-app updates work again from there.

## Provenance and license

This project is a fork of [FlClash](https://github.com/chen08209/FlClash) by chen08209, which is released under the
[GPL-3.0 license](LICENSE); the mihomo core ships as the
[chen08209/Clash.Meta](https://github.com/chen08209/Clash.Meta) fork of MetaCubeX/mihomo, also GPL-3.0. This fork
keeps FlClash's code under GPL-3.0 and publishes its sources on
[github.com/XGENT-ai/xgent-ai-http-proxy](https://github.com/XGENT-ai/xgent-ai-http-proxy). Bundled third-party
material is listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Bugs and feature requests go to the [source repository](https://github.com/XGENT-ai/xgent-ai-http-proxy).

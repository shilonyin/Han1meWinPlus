<div align="center">

<p>
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-lockup.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/logo_lockup_light.svg">
  <img src="docs/logo-lockup.svg" alt="Han1meWinPlus" width="380">
</picture>

<h3>A Modern Hanime1 Desktop Client Crafted for Windows 10 / 11</h3>

<p>
  <b>Videos &amp; Comics in One Native Windows App</b><br>
  libmpv Hardware Decoding · Real-Time Anime4K Upscaling · Multi-Source Comic Reader · Offline Caching · DLNA Casting · Resilient Networking
</p>

<p>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases/latest"><img src="https://img.shields.io/github/v/release/shilonyin/Han1meWinPlus?style=for-the-badge&logo=github&label=Release&color=FB7299&labelColor=1F2328" alt="Latest Release"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases"><img src="https://img.shields.io/github/downloads/shilonyin/Han1meWinPlus/total?style=for-the-badge&label=Downloads&color=2EA043&labelColor=1F2328" alt="Downloads"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/stargazers"><img src="https://img.shields.io/github/stars/shilonyin/Han1meWinPlus?style=for-the-badge&label=Stars&color=E3B341&labelColor=1F2328" alt="Stars"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/actions/workflows/build-windows.yml"><img src="https://img.shields.io/github/actions/workflow/status/shilonyin/Han1meWinPlus/build-windows.yml?style=for-the-badge&label=Build&labelColor=1F2328" alt="Build Windows"></a>
</p>

<p>
  <img src="https://img.shields.io/badge/Windows-10%20%2F%2011%20x64-0078D4?style=flat-square&logo=windows11&logoColor=white" alt="Windows 10 / 11 x64">
  <img src="https://img.shields.io/badge/Flutter-3.47%2B-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.47+">
  <img src="https://img.shields.io/badge/Engine-libmpv%20%2B%20Anime4K-6F42C1?style=flat-square" alt="libmpv + Anime4K">
  <img src="https://img.shields.io/badge/UI-Material%20Design%203-FB7299?style=flat-square" alt="Material Design 3">
  <img src="https://img.shields.io/badge/i18n-EN%20%2F%20%E7%AE%80%20%2F%20%E7%B9%81-388BFD?style=flat-square" alt="Languages">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-2EA043?style=flat-square" alt="AGPL-3.0"></a>
</p>

<p>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases/latest"><b>⬇ Download Latest Release</b></a>
  &nbsp;·&nbsp;
  <a href="#highlights">Highlights</a>
  &nbsp;·&nbsp;
  <a href="#screenshots">Screenshots</a>
  &nbsp;·&nbsp;
  <a href="#download--install">Download</a>
  &nbsp;·&nbsp;
  <a href="#faq">FAQ</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/shilonyin/Han1meWinPlus/issues/new/choose">Issues</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/shilonyin/Han1meWinPlus/discussions">Discussions</a>
</p>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/home-light.webp">
  <img src="docs/screenshots/home-dark.webp" alt="Han1meWinPlus Home Preview" width="880">
</picture>

<p><sub>Adaptive Light / Dark / Pure-Black AMOLED themes · Covers and account details in screenshots are blurred · UI available in English, Simplified Chinese &amp; Traditional Chinese</sub></p>

</div>

---

## Highlights

| Area | What Han1meWinPlus Brings to Windows |
| :--- | :--- |
| **Videos &amp; Comics Unified** | Full video browsing (Home, Release Schedule, Hentai, Short Anime) plus a built-in comic &amp; manga reader with multi-source scripts, filters, reading history, and offline chapter caching |
| **Desktop-Class Video Player** | Powered by `libmpv` with `d3d11va` / `dxva2` / `nvdec` hardware decoding, **real-time Anime4K &amp; EWA Lanczos upscaling**, dialogue boost, rotation &amp; color equalizer, keyframe seeking, standalone player window, and global hotkeys |
| **Fluid Native Desktop UX** | Material Design 3 with a custom frameless title bar, unified 250ms directional transitions across every page, and **lazy-activated keep-alive navigation** — switch tabs with zero reloads and preserved scroll positions |
| **Resilient Network &amp; Stream Bridge** | Built-in Hosts, DoH, TLS 1.3 ECH, and flexible proxy modes, backed by a **local streaming proxy bridge** so `libmpv` and the downloader share the exact same network stack; built-in site diagnostics inspect DNS, TLS, structure, and login state |
| **Smart Offline Library** | Multi-threaded video &amp; comic caching, custom groups with automatic series grouping, automatic index recovery on corruption, release schedule tracking, artist subscriptions, and a local check-in heatmap |
| **DLNA Casting &amp; Zero Telemetry** | Cast directly to DLNA renderers on your LAN or turn your PC into a cast receiver; **zero analytics or telemetry** — all credentials and history remain strictly on your device |

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/home-dark.webp" alt="Home (Dark)"><br>
      <sub><b>Home · Dark Immersive Theme</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/home-light.webp" alt="Home (Light)"><br>
      <sub><b>Home · Light Theme</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/previews.webp" alt="Release Schedule"><br>
      <sub><b>Release Schedule · Timeline &amp; Poster Views</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/reading.webp" alt="Comic Reader"><br>
      <sub><b>Comic Reader · Multi-Source &amp; Offline Shelf</b></sub>
    </td>
  </tr>
</table>

<details>
<summary><b>Expand more screenshots (Categories · Check-in · Theme Settings · Sign In)</b></summary>
<br>
<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/category-hentai.webp" alt="Hentai Category"><br>
      <sub><b>Hentai Category</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/category-short.webp" alt="Short Anime Category"><br>
      <sub><b>Short Anime Category</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/check-in.webp" alt="Daily Check-in"><br>
      <sub><b>Daily Check-in · Local Heatmap &amp; Stats</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/settings-theme.webp" alt="Theme &amp; Color Settings"><br>
      <sub><b>Theme &amp; Dynamic Color · Light / Dark / AMOLED</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/screenshots/login.webp" alt="Sign In" width="680"><br>
      <sub><b>Sign In &amp; Account Management</b></sub>
    </td>
  </tr>
</table>
</details>

---

## Download &amp; Install

> **Requirements**: 64-bit Windows 10 (1809 or later) / Windows 11. Self-contained — no extra runtime dependencies required.

| Package | File | Best For | Download |
| :--- | :--- | :--- | :--- |
| **Installer (Recommended)** | `Han1meWinPlus-Setup.exe` | Single-file wizard, Start Menu shortcut, clean uninstaller, seamless in-place upgrades | **[⬇ Download Installer](https://github.com/shilonyin/Han1meWinPlus/releases/latest/download/Han1meWinPlus-Setup.exe)** |
| **Portable Archive** | `Han1meWinPlus-windows-x64.zip` | Unzip and launch `han1me_win_plus.exe` directly — no installation or admin rights needed | **[⬇ Download Portable ZIP](https://github.com/shilonyin/Han1meWinPlus/releases/latest/download/Han1meWinPlus-windows-x64.zip)** |
| **Releases &amp; Checksums** | `SHA256SUMS.txt` | Full release notes, previous builds, and SHA256 verification hashes | **[View Releases](https://github.com/shilonyin/Han1meWinPlus/releases/latest)** |

> [!NOTE]
> **About Windows SmartScreen**: Release binaries are built transparently by GitHub Actions from this repository's public source and are currently unsigned. If SmartScreen shows "Unknown publisher" on first run, select **"More info → Run anyway"**, or use the portable archive and verify hashes via `certutil -hashfile <file> SHA256`.

- **Per-user install without admin rights**: Run `Han1meWinPlus-Setup.exe /CURRENTUSER` to install into your user directory without UAC elevation.
- **In-app updater**: Older versions automatically notify you when a new release is available; downloads prefer fast mirror nodes by default (falling back to GitHub direct) and strictly verify SHA-256 before launching the installer.
- **Local data preserved**: Settings, history, subscriptions, and bookmarks live in `%APPDATA%\han1me_win_plus\` and survive upgrades; the uninstaller asks in two steps before removing app data and **prompts separately for downloaded videos (kept by default)**.

---

## Full Feature List

<details>
<summary><b>Expand complete feature breakdown</b></summary>
<br>

- **Windows Integration**: Custom frameless title bar, optional Mica / Acrylic window backdrop, windowed / fullscreen / PiP modes, standalone player window, system tray persistence, global playback hotkeys, `han1me://` protocol handler, multi-monitor &amp; high-DPI scaling, single-file installer + portable zip, in-app auto-updater (mirror-first + SHA-256 verified)
- **Video Playback (`libmpv`)**: `d3d11va` / `dxva2` / `nvdec` hardware decoding, Anime4K &amp; EWA Lanczos real-time super-resolution, dialogue boost (full FFmpeg audio filter chain), picture rotation &amp; color equalizer, key H-frame stepping, buffered range bar, hover preview
- **Networking &amp; Diagnostics**: Built-in Hosts, DNS over HTTPS (DoH), TLS 1.3 ECH, custom direct IP, local streaming proxy bridge for `libmpv`, system / direct / custom proxy, site grouping &amp; custom mirrors, startup reachability check &amp; itemized site diagnostics
- **Browsing, Search &amp; Motion**: Home feeds with anime-face smart cover framing, release schedule (timeline / poster layouts), Hentai &amp; Short Anime category views, multi-tag filtering &amp; search history, feed &amp; comment filters (keywords / authors / tags / duration / views), unified 250ms transitions with 10 keep-alive navigation branches
- **Comic &amp; Manga Reader**: Multi-source management &amp; script import, category browsing, chapter &amp; full-book offline caching, page-flip &amp; strip reading modes, per-book preferences, shelf &amp; reading history
- **Local Library, Sync &amp; Casting**: Watch later, favorites, playlists, watch history &amp; stats, multi-threaded downloads with automatic series grouping &amp; index recovery, local media folder scanning, WebDAV cloud sync &amp; local backup export/import, DLNA casting sender &amp; receiver
- **Appearance &amp; Localization**: Material Design 3 dynamic color, custom accent colors, Light / Dark / AMOLED themes, Simplified Chinese / Traditional Chinese / English UI

</details>

---

## FAQ

<details>
<summary>Windows shows "Unknown publisher" or antivirus flags the installer</summary>

The binaries are not code-signed yet, which triggers Windows' default warning for unsigned installers. Click **"More info → Run anyway"**, or use the portable zip and verify its SHA256 checksum against `SHA256SUMS.txt`.

</details>

<details>
<summary>Startup says it cannot reach the main site, or loading is slow</summary>

Open **Settings → Network Settings** to switch between **Follow System / Direct / Custom**. In Direct mode you can enable **Use Built-in Hosts**, **TLS ECH**, **DNS over HTTPS**, or configure a custom direct IP / mirror, then run **Connection test** for itemized diagnostics.

</details>

<details>
<summary>Hardware decoding fails, or playback shows artifacts / a black screen</summary>

Go to **Settings → Playback Settings → Decoder &amp; Renderer** (defaults to `auto-safe`):
1. Try switching **Hardware decoder** to `d3d11va-copy` or `dxva2-copy` for better driver compatibility.
2. If issues persist, disable **Hardware Decode** to fall back to software decoding.
3. Feel free to report your GPU model and driver version in [Issues](https://github.com/shilonyin/Han1meWinPlus/issues/new/choose).

</details>

<details>
<summary>In-app update check times out or downloads slowly</summary>

Update checks query GitHub Releases (falling back to the Atom feed when API rate limits hit), and downloads prefer fast mirror nodes by default before falling back to GitHub direct, with mandatory SHA-256 verification. If your network blocks all endpoints, download the latest build directly from [Releases](https://github.com/shilonyin/Han1meWinPlus/releases/latest) and install over your existing copy.

</details>

<details>
<summary>Will upgrading or uninstalling remove my library or downloaded videos?</summary>

Upgrading and reinstalling never remove your local data in `%APPDATA%\han1me_win_plus\`. Uninstalling shows two prompts: the first asks whether to remove app data (settings, watch history, subscriptions, web cache &amp; sign-in session), and the second **asks separately whether to delete downloaded videos in the default folder (defaults to No)**. Custom download folders are never touched.

</details>

<details>
<summary>Why does the top navigation collapse into a drawer on small or high-DPI screens?</summary>

Normal desktop windows enforce a minimum client size of `1080 × 600` logical pixels so the top navigation bar stays visible. On smaller displays or high DPI scaling (for example 1366×768 at 150%) where the usable work area's shortest side falls below 600 logical pixels, the shell automatically switches to a compact drawer to preserve content space. Lowering display scaling or moving to a higher-resolution monitor restores the top bar automatically.

</details>

<details>
<summary>How is Han1meWinPlus related to Han1mePlus?</summary>

All base code originates from [Han1mePlus](https://github.com/1wc10086/Han1mePlus) (AGPL-3.0), and this project remains licensed under AGPL-3.0. Han1meWinPlus focuses exclusively on **Windows desktop**, independently maintaining the frameless window chrome, libmpv hardware decoding &amp; Anime4K pipeline, streaming proxy bridge, keep-alive transitions, Inno Setup installer, and in-app updater. For Android and other platforms, please use [Han1mePlus](https://github.com/1wc10086/Han1mePlus).

</details>

---

## Build from Source &amp; Releases

> Windows builds use Flutter `3.47.4` pinned in `.fvmrc`, backed by 2,000+ automated unit, widget, and design-token guard tests.

```bash
flutter pub get
flutter test --no-pub
flutter build windows --release
```

To enable the full FFmpeg audio filter chain required by **Dialogue boost**, patch the bundled `libmpv-2.dll` before packaging (downloaded with SHA-256 verification):

```powershell
.\tools\patch-libmpv.ps1
```

With [Inno Setup 6.7+](https://jrsoftware.org/isinfo.php) installed, build the single-file installer locally (pass the full version including build number from `pubspec.yaml` so installer metadata matches the executable):

```bash
iscc /DMyAppVersion=2.0.9+5 windows/installer.iss
```

Official releases are built and published automatically by GitHub Actions ([`.github/workflows/build-windows.yml`](.github/workflows/build-windows.yml)) whenever a `v*` tag matching `pubspec.yaml` (e.g. `v2.0.9`) is pushed.

> [!IMPORTANT]
> Tags must begin with `v` followed by a numeric version (e.g. `v2.0.9`) and match `pubspec.yaml`; CI fails fast on mismatches.

---

## Privacy Policy

**This application never transmits data to external systems unless explicitly initiated by the user.**

- Network traffic goes only to user-initiated targets: **chosen video sites / preview sources / comic sources**, **GitHub Releases &amp; update mirrors** (update checks and SHA-256-verified installer downloads), plus **DoH / WebDAV** servers when explicitly enabled. No telemetry, analytics, or tracking SDKs exist.
- Credentials, watch/reading history, favorites, settings, and caches stay locally in `%APPDATA%\han1me_win_plus\` and `%LOCALAPPDATA%\Han1meWinPlus\`.
- WebView2 is provided by Microsoft; see the [Microsoft Privacy Statement](https://privacy.microsoft.com/privacystatement).
- Diagnostic logs remain on local disk unless manually exported by the user.

---

## Contributing &amp; License

Bug reports (with Windows version, app version, reproduction steps, and log snippets) are always welcome in [Issues](https://github.com/shilonyin/Han1meWinPlus/issues/new/choose), and general ideas in [Discussions](https://github.com/shilonyin/Han1meWinPlus/discussions). Please check [CONTRIBUTING.md](CONTRIBUTING.md) before opening a PR.

Licensed under **[GNU AGPL v3.0](LICENSE)**, derived from [Han1mePlus](https://github.com/1wc10086/Han1mePlus) with full attribution and source availability preserved.

<details>
<summary><b>Third-Party Licenses (Anime4K · libmpv / FFmpeg · lbpcascade_animeface)</b></summary>
<br>

- **Anime4K** ([bloc97/Anime4K](https://github.com/bloc97/Anime4K), MIT License, Copyright (c) 2019 bloc97) — real-time super-resolution shaders in `assets/shaders/*.glsl` with original license preserved at `assets/shaders/LICENSE`.
- **libmpv / FFmpeg** (GPL-2.0-or-later) — video playback core (`libmpv-2.dll`) sourced from reproducible [myfreeer/mpv-build-lite](https://github.com/myfreeer/mpv-build-lite) builds with full `speechnorm` / `dynaudnorm` audio filters enabled for dialogue boost. Upstream: [mpv](https://github.com/mpv-player/mpv) / [FFmpeg](https://github.com/FFmpeg/FFmpeg).
- **lbpcascade_animeface** ([nagadomi/lbpcascade_animeface](https://github.com/nagadomi/lbpcascade_animeface), MIT License, Copyright (c) 2011 nagadomi) — anime face cascade model for smart cover framing in `assets/face/lbpcascade_animeface.xml` (original MIT license preserved in the file header).

</details>

> [!CAUTION]
> **Disclaimer**: This is an unofficial third-party client intended strictly for adults aged 18 and over. Provided "as is" without warranty; users are solely responsible for complying with applicable laws and the terms of service of any accessed platform.

---

## Acknowledgements

Thanks to [Han1mePlus](https://github.com/1wc10086/Han1mePlus) (base codebase), [Han1meViewer](https://github.com/misaka10032w/Han1meViewer) (design inspiration), and [Anime4K](https://github.com/bloc97/Anime4K) (real-time upscaling shaders).

If **Han1meWinPlus** improves your Windows viewing &amp; reading experience, consider giving it a **Star ⭐**!

<div align="center">

[![Star History Chart](https://api.star-history.com/svg?repos=shilonyin/Han1meWinPlus&type=Date)](https://www.star-history.com/#shilonyin/Han1meWinPlus&Date)

</div>

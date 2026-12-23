<div align="center">

<p>
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo-lockup.svg">
  <source media="(prefers-color-scheme: light)" srcset="assets/logo_lockup_light.svg">
  <img src="docs/logo-lockup.svg" alt="Han1meWinPlus" width="380">
</picture>

<h3>专为 Windows 10 / 11 打磨的 Hanime1 现代桌面客户端</h3>

<p>
  <b>视频播放与漫画阅读双形态 · 一个应用全部看完</b><br>
  libmpv 硬件解码 · Anime4K 实时超分辨率 · 多源漫画阅读 · 离线缓存分组 · DLNA 投屏 · 抗封锁直连网络栈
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
  <img src="https://img.shields.io/badge/i18n-%E7%AE%80%20%2F%20%E7%B9%81%20%2F%20EN-388BFD?style=flat-square" alt="Languages">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-2EA043?style=flat-square" alt="AGPL-3.0"></a>
</p>

<p>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases/latest"><b>⬇ 立即下载最新版</b></a>
  &nbsp;·&nbsp;
  <a href="#核心亮点">核心亮点</a>
  &nbsp;·&nbsp;
  <a href="#界面预览">界面预览</a>
  &nbsp;·&nbsp;
  <a href="#下载与安装">下载与安装</a>
  &nbsp;·&nbsp;
  <a href="#常见问题">常见问题</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/shilonyin/Han1meWinPlus/issues/new/choose">反馈与建议</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/shilonyin/Han1meWinPlus/discussions">讨论区</a>
</p>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.webp">
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/home-light.webp">
  <img src="docs/screenshots/home-dark.webp" alt="Han1meWinPlus 首页预览" width="880">
</picture>

<p><sub>支持跟随系统自动切换浅色 / 深色 / 纯黑 AMOLED 主题 · 截图中的封面与账号信息已做模糊处理</sub></p>

</div>

---

## 核心亮点

| 体验维度 | Han1meWinPlus 为 Windows 桌面做了什么 |
| :--- | :--- |
| **视频 + 漫画双形态** | 内置完整视频分区（主页 / 新番放送表 / 里番 / 泡面番）与独立漫画阅读区：支持多书源脚本管理、分类筛选、阅读进度记忆与章节离线下载 |
| **旗舰级桌面播放器** | 基于 `libmpv`，支持 `d3d11va` / `dxva2` / `nvdec` 硬件解码、**Anime4K / EWA Lanczos 实时超分辨率**、对白增强、画面旋转与色彩调节、关键帧跳转、独立播放窗口与全局热键 |
| **原生丝滑桌面交互** | 遵循 Material Design 3 与自定义无边框标题栏，全站统一 250ms 方向微滑过渡，**主导航与设置页签懒激活常驻保活**——切页零重载、完整保留滚动位置 |
| **抗封锁网络与稳播桥接** | 内置 Hosts、DoH、TLS 1.3 ECH 加密直连与自定义代理，配合**本机流式播放代理桥接**让 `libmpv` 与下载器共享同一网络通道；内置一键站点诊断逐项排查 DNS / 证书 / 登录状态 |
| **离线缓存与追番管理** | 多线程视频与漫画离线缓存、自定义分组与系列自动归组、索引损坏自动扫描重建；新番放送表、作者订阅更新提醒与纯本地每日签到日历 |
| **投屏与零数据收集** | DLNA 控制点一键投屏至局域网电视 / 投影仪，并支持将本机作为投屏接收端；**零遥测、零统计上报**，所有凭据与观看记录仅存于本机 |

---

## 界面预览

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/home-dark.webp" alt="首页（深色模式）"><br>
      <sub><b>首页 · 深色沉浸主题</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/home-light.webp" alt="首页（浅色模式）"><br>
      <sub><b>首页 · 浅色清新主题</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/previews.webp" alt="新番放送表"><br>
      <sub><b>新番放送表 · 时间线与海报视图</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/reading.webp" alt="漫画阅读分区"><br>
      <sub><b>漫画阅读 · 多书源与离线书架</b></sub>
    </td>
  </tr>
</table>

<details>
<summary><b>点击展开更多界面截图（里番 / 泡面番 / 每日签到 / 主题配色 / 登录）</b></summary>
<br>
<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/category-hentai.webp" alt="里番分类浏览"><br>
      <sub><b>里番分类浏览</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/category-short.webp" alt="泡面番分类浏览"><br>
      <sub><b>泡面番分类浏览</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/check-in.webp" alt="每日签到日历"><br>
      <sub><b>每日签到 · 本地热力图与统计</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/settings-theme.webp" alt="主题与动态配色"><br>
      <sub><b>主题与动态配色 · 浅色 / 深色 / AMOLED</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" colspan="2">
      <img src="docs/screenshots/login.webp" alt="登录界面" width="680"><br>
      <sub><b>登录与账号管理</b></sub>
    </td>
  </tr>
</table>
</details>

---

## 下载与安装

> **系统要求**：Windows 10（1809 及以上）/ Windows 11，64 位（x64）。开箱即用，无需额外运行库。

| 版本形态 | 产物文件 | 特点与适用场景 | 获取方式 |
| :--- | :--- | :--- | :--- |
| **标准安装版（推荐）** | `Han1meWinPlus-Setup.exe` | 单文件向导安装，自动创建开始菜单快捷方式，支持标准卸载与增量覆盖升级 | **[⬇ 直接下载最新版](https://github.com/shilonyin/Han1meWinPlus/releases/latest/download/Han1meWinPlus-Setup.exe)** |
| **绿色免安装版** | `Han1meWinPlus-windows-x64.zip` | 解压后直接运行 `han1me_win_plus.exe`，适合 U 盘随身携带或免权限使用 | **[⬇ 直接下载压缩包](https://github.com/shilonyin/Han1meWinPlus/releases/latest/download/Han1meWinPlus-windows-x64.zip)** |
| **完整发布页与校验** | `SHA256SUMS.txt` | 查看完整更新日志、历史版本与各安装包 SHA256 校验值 | **[查看 Releases](https://github.com/shilonyin/Han1meWinPlus/releases/latest)** |

> [!NOTE]
> **关于 Windows SmartScreen 提示**：本项目的发行产物均由 GitHub Actions 从本仓库公开源码自动构建，目前未购买商业代码签名证书。首次运行安装程序时如提示「未知发布者」，点击 **「更多信息 → 仍要运行」** 即可，也可使用免安装压缩包或通过 `certutil -hashfile <文件名> SHA256` 核对校验值。

- **免管理员权限安装**：默认安装到 `Program Files`；若当前为标准用户账户，可运行 `Han1meWinPlus-Setup.exe /CURRENTUSER` 安装到个人目录。
- **应用内自动更新**：已有旧版本时应用会自动检测新版本并支持一键更新；下载默认优先使用加速镜像节点（失败自动回退 GitHub 直连），并在安装前强制校验安装包 SHA-256。
- **数据安全保留**：账号、设置、追番、观看历史与收藏全部保存在 `%APPDATA%\han1me_win_plus\`，覆盖安装或升级均不会丢失；卸载时会分两次询问是否清理应用数据，**已下载的视频单独确认且默认保留**。

---

## 完整功能一览

<details>
<summary><b>展开查看全部功能模块清单</b></summary>
<br>

- **Windows 桌面深度集成**：自绘无边框标题栏、Mica / Acrylic 窗口材质可选、窗口 / 全屏 / 画中画切换、独立播放窗口、系统托盘常驻、全局媒体热键、`han1me://` 协议唤起、多显示器与高 DPI 缩放适配、单文件安装包与免安装版、应用内自动更新（镜像优先 + SHA-256 校验）
- **视频播放器（libmpv）**：`d3d11va` / `dxva2` / `nvdec` 硬件解码、Anime4K / EWA Lanczos 多档实时超分辨率、对白增强（完整 FFmpeg 音频滤镜链）、画面旋转与色彩均衡器、关键 H 帧跳转、精准缓冲区间条、悬停预览
- **网络与诊断**：内置优选 Hosts、DNS over HTTPS（DoH）、TLS 1.3 ECH 加密直连、自定义直连 IP、本机流式播放代理桥接、系统代理 / 直连 / 自定义代理、站点分组与自定义镜像站、启动连通性自检与分项诊断（DNS / 连接 / 证书 / 页面结构 / 登录）
- **浏览、搜索与交互**：首页推荐分区、动漫人脸识别智能封面构图、新番放送表（时间线 / 海报）、里番 / 泡面番分类浏览、多条件标签搜索与搜索历史、推荐流与评论多维过滤（关键词 / 作者 / 标签 / 时长 / 播放量）、全站统一 250ms 过渡动效与 10 分支常驻保活
- **漫画阅读与书源**：多书源管理与导入、分类筛选、章节与整本离线下载、仿真翻页与多种阅读模式、独立单本阅读设置、书架与阅读历史
- **本地媒体库、同步与投屏**：稍后观看、喜欢的影片、播放清单、观看历史与观影统计、多线程视频缓存与系列分组管理、损坏索引自动重建、本地媒体目录扫描、WebDAV 云同步与本地数据备份导入导出、DLNA 投屏发送与接收端
- **个性化与多语言**：Material Design 3 动态取色、自定义主题色、浅色 / 深色 / 纯黑 AMOLED、简体中文 / 繁體中文 / English 三语即时切换

</details>

---

## 常见问题

<details>
<summary>首次运行提示「未知发布者」或被安全软件提示？</summary>

安装包未做商业代码签名，属于开源未签名程序的正常提示。点击「更多信息」→「仍要运行」即可，或下载免安装 zip 解压运行，并用发布页的 `SHA256SUMS.txt` 校验文件完整性。

</details>

<details>
<summary>启动后提示「连不上主站」或加载很慢怎么办？</summary>

打开 **设置 → 网络设置** 可以灵活切换 **跟随系统 / 直连 / 自定义代理**，在直连模式下可开启 **内置 Hosts / TLS ECH / DoH** 或填写自定义直连 IP 与镜像站，也可以点击「连接测试」进入站点诊断逐项定位原因。

</details>

<details>
<summary>硬件解码不生效、播放花屏或黑屏？</summary>

进入 **设置 → 播放设置 → 解码与渲染**（默认 `auto-safe`）：
1. 优先尝试把「硬件解码器」切换为 `d3d11va-copy` 或 `dxva2-copy`（兼容性更好）；
2. 如仍异常，关闭「硬件解码」改用软件解码；
3. 若某档位在特定显卡下表现明显更稳，欢迎在 [Issues](https://github.com/shilonyin/Han1meWinPlus/issues/new/choose) 附上显卡型号与驱动版本反馈。

</details>

<details>
<summary>应用内检查更新失败或下载缓慢？</summary>

应用内检查更新请求 GitHub Releases（配额受限时自动回退 Atom 源），下载安装包时默认优先尝试多条加速镜像并在失败时自动回退 GitHub 直连，且安装前强制校验 SHA-256。若当前网络无法访问上述源，可直接前往 [Releases](https://github.com/shilonyin/Han1meWinPlus/releases/latest) 手动下载覆盖安装。

</details>

<details>
<summary>升级或卸载会删掉我的收藏、记录和已下载视频吗？</summary>

覆盖安装与升级不会影响任何本地数据（位于 `%APPDATA%\han1me_win_plus\`）。卸载向导会分两次弹窗确认：第一次询问是否清理应用数据（设置、观看记录、追番、网页缓存与登录状态），第二次**单独询问是否删除默认目录中已下载的视频（默认选「否」保留）**；若你在设置中自定义过下载目录，卸载程序不会触碰该目录。

</details>

<details>
<summary>为什么在小屏或高缩放显示器上顶部导航会收进左上角抽屉？</summary>

常规桌面窗口的最小客户区为 `1080 × 600` 逻辑像素，始终保持常驻顶栏；若屏幕因分辨率较低或高 DPI 缩放（例如 1366×768 @ 150%）导致工作区最短边小于 600 逻辑像素，主导航会自动切换为紧凑抽屉以释放内容区空间，调低系统缩放或移至更高分辨率显示器即可恢复常驻顶栏。

</details>

<details>
<summary>本项目与 Han1mePlus 是什么关系？</summary>

本项目的全部基础代码源自 [Han1mePlus](https://github.com/1wc10086/Han1mePlus)（AGPL-3.0），并同样以 AGPL-3.0 开源。本仓库专注 **Windows 桌面端**，独立维护无边框桌面框架、libmpv 硬件解码与超分链路、抗封锁网络桥接、全站保活交互、Inno Setup 安装包与自动更新流程。Android 等其他平台请使用原项目 [Han1mePlus](https://github.com/1wc10086/Han1mePlus)。

</details>

---

## 从源码构建与发布

> Windows 构建使用 `.fvmrc` 锁定的 Flutter `3.47.4`，自动化回归测试涵盖 2000+ 条用例（播放、缓存、漫画、网络、界面令牌与守卫测试）。

```bash
flutter pub get
flutter test --no-pub
flutter build windows --release
```

为启用完整的「对白增强」音频滤镜链，打包前请运行补丁脚本替换 `media_kit` 自带的精简版 `libmpv-2.dll`（下载后自动校验 SHA-256）：

```powershell
.\tools\patch-libmpv.ps1
```

安装 [Inno Setup 6.7+](https://jrsoftware.org/isinfo.php) 后可在本地打单文件安装包（推荐传入与 `pubspec.yaml` 一致的完整版本号含 build 号，使安装包与主程序版本信息对齐）：

```bash
iscc /DMyAppVersion=2.0.9+5 windows/installer.iss
```

正式版本由 GitHub Actions（[`.github/workflows/build-windows.yml`](.github/workflows/build-windows.yml)）在推送与 `pubspec.yaml` 一致的 `v*` 标签（例如 `v2.0.9`）时自动完成编译、补全 `libmpv` 音频滤镜、打包安装包与便携 zip、生成 `SHA256SUMS.txt` 并发布到 Releases。

> [!IMPORTANT]
> 标签必须以 `v` + 数字版本开头（如 `v2.0.9`），且必须与 `pubspec.yaml` 中的版本号一致，否则 CI 会自动拦截防止发错包。

---

## 隐私说明

**本程序不会向任何未由用户主动触发的第三方服务器发送数据。**

- 仅按需连接用户主动触发的网络目标：**所选视频站点 / 新番预告源 / 漫画书源**、**GitHub Releases 及其更新镜像**（仅用于检查更新与下载经 SHA-256 校验的安装包），以及用户手动启用的 **DoH / WebDAV** 服务；不含任何遥测、统计或广告 SDK。
- 所有登录凭据、观看与阅读记录、收藏及缓存均保存在本机 `%APPDATA%\han1me_win_plus\` 与 `%LOCALAPPDATA%\Han1meWinPlus\`。
- WebView2 组件由 Microsoft 提供，其隐私政策参见 [Microsoft 隐私声明](https://privacy.microsoft.com/privacystatement)。
- 诊断日志仅存于本地磁盘，仅在用户主动导出时离开本机。

---

## 参与贡献与开源协议

欢迎通过 [Issues](https://github.com/shilonyin/Han1meWinPlus/issues/new/choose) 提交 Bug 反馈（附上系统版本、应用版本、复现步骤或日志片段能极大加快定位）或到 [Discussions](https://github.com/shilonyin/Han1meWinPlus/discussions) 交流建议；代码贡献请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

本项目严格遵循 **[GNU AGPL v3.0](LICENSE)** 开源协议，基于 [Han1mePlus](https://github.com/1wc10086/Han1mePlus) 开发并保留原作者署名与全部修改源码公开义务。

<details>
<summary><b>第三方开源组件许可证声明（Anime4K · libmpv / FFmpeg · lbpcascade_animeface）</b></summary>
<br>

- **Anime4K**（[bloc97/Anime4K](https://github.com/bloc97/Anime4K)，MIT License，Copyright (c) 2019 bloc97）
  - 用于播放器实时超分辨率着色器，位于 `assets/shaders/*.glsl`，原始 MIT 许可证保留于 `assets/shaders/LICENSE`。
- **libmpv / FFmpeg**（GPL-2.0-or-later）
  - 用于视频播放内核（随安装包分发 `libmpv-2.dll`），二进制取自公开可复现的 [myfreeer/mpv-build-lite](https://github.com/myfreeer/mpv-build-lite) 构建（含完整 `speechnorm` / `dynaudnorm` 音频滤镜以支持对白增强）。上游源码：[mpv](https://github.com/mpv-player/mpv) / [FFmpeg](https://github.com/FFmpeg/FFmpeg)。
- **lbpcascade_animeface**（[nagadomi/lbpcascade_animeface](https://github.com/nagadomi/lbpcascade_animeface)，MIT License，Copyright (c) 2011 nagadomi）
  - 用于视频封面动漫人脸检测与智能构图，位于 `assets/face/lbpcascade_animeface.xml`，原始 MIT 许可证保留于文件头部。

</details>

> [!CAUTION]
> **免责声明**：本应用为非官方第三方客户端，仅供年满 18 周岁的成年人使用。项目按「现状（As-Is）」提供，使用者须自行遵守当地法律法规及所访问平台的服务条款，开发者不对因使用本项目产生的任何直接或间接后果承担责任。

---

## 鸣谢与支持

感谢 [Han1mePlus](https://github.com/1wc10086/Han1mePlus)（基础代码来源）、[Han1meViewer](https://github.com/misaka10032w/Han1meViewer)（设计参考与灵感）以及 [Anime4K](https://github.com/bloc97/Anime4K)（实时超分辨率着色器）。

如果 **Han1meWinPlus** 让你的 Windows 观影与阅读体验变得更舒服，欢迎点亮右上角的 **Star ⭐** 支持项目持续更新！

<div align="center">

[![Star History Chart](https://api.star-history.com/svg?repos=shilonyin/Han1meWinPlus&type=Date)](https://www.star-history.com/#shilonyin/Han1meWinPlus&Date)

</div>

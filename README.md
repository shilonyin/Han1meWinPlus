# Han1meWinPlus

<p align="center">
  <a href="README.en.md">English</a> · <b>简体中文</b>
</p>

<p align="center">
  <img src="docs/logo-lockup.svg" alt="Han1meWinPlus" width="400">
</p>

<p align="center">
  <b>专为 Windows 10 / 11 打磨的 Hanime1 客户端 —— 视频与漫画，一个应用看完</b><br>
  硬件解码 · Anime4K 超分辨率 · 追番订阅 · 每日签到 · 漫画阅读与离线下载 · 投屏<br>
  <sub>Flutter + Material Design 3 · 中 / 英 / 繁三语 · 安装包与免安装版 · 应用内自动更新</sub>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Windows-10%20%2F%2011-0078D6?style=for-the-badge&logo=windows11&logoColor=white" alt="Windows 10 / 11">
  <img src="https://img.shields.io/badge/Flutter-3.47%2B-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter 3.47+">
  <img src="https://img.shields.io/badge/License-AGPL--3.0-4CAF50?style=for-the-badge" alt="License">
</p>

<p align="center">
  <a href="https://github.com/shilonyin/Han1meWinPlus/actions/workflows/build-windows.yml"><img src="https://img.shields.io/github/actions/workflow/status/shilonyin/Han1meWinPlus/build-windows.yml?style=for-the-badge&label=Build" alt="Build Windows"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases/latest"><img src="https://img.shields.io/github/v/release/shilonyin/Han1meWinPlus?style=for-the-badge&label=%E6%9C%80%E6%96%B0%E7%89%88%E6%9C%AC" alt="Latest Release"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/releases"><img src="https://img.shields.io/github/downloads/shilonyin/Han1meWinPlus/total?style=for-the-badge&label=%E4%B8%8B%E8%BD%BD%E9%87%8F" alt="Downloads"></a>
  <a href="https://github.com/shilonyin/Han1meWinPlus/stargazers"><img src="https://img.shields.io/github/stars/shilonyin/Han1meWinPlus?style=for-the-badge&color=FFB300" alt="Stars"></a>
</p>

<p align="center">
  <b>下载一个安装包就能用，不需要额外配置</b><br>
  <a href="../../releases/latest"><b>⬇ 立即下载最新版</b></a> · <a href="../../issues/new/choose">提交反馈</a> · <a href="../../releases">更新日志</a> · <a href="../../discussions">讨论区</a>
</p>

<p align="center">
  <img src="docs/screenshots/home-dark.webp" alt="首页" width="820">
</p>

## 为什么用 Han1meWinPlus

| | |
| --- | --- |
| **视频 + 漫画双形态** | 2.0 起除了视频分区，还内置完整的漫画阅读器：多源管理、分类筛选、阅读历史、章节离线缓存 |
| **播放器不将就** | libmpv 内核，d3d11va / dxva2 / nvdec 硬件解码，Anime4K 超分辨率把老番拉到高清，对白增强让轻声台词听得清 |
| **追番不用记** | 新番放送表按周排列，订阅作者后有更新直接推给你，签到记录纯本地保存 |
| **投屏到电视** | DLNA 控制点搜索同一网络下的投影设备，播放器顶栏一键投；还能把本机变成接收端 |
| **网络问题自己会修** | 启动自检主站连通性，出问题给「重连」而不是干等；站点诊断逐项列出 DNS / 连接 / 证书 / 页面结构 / 登录状态 |
| **不收集任何数据** | 没有遥测、没有统计、登录凭据与观看记录只落在本机 |

## 界面一览

| 首页（深色） | 首页（浅色） |
| --- | --- |
| ![首页深色](docs/screenshots/home-dark.webp) | ![首页浅色](docs/screenshots/home-light.webp) |

| 新番放送表 | 里番分类 |
| --- | --- |
| ![新番放送表](docs/screenshots/previews.webp) | ![里番分类](docs/screenshots/category-hentai.webp) |

| 泡面番分类 | 漫画阅读 |
| --- | --- |
| ![泡面番分类](docs/screenshots/category-short.webp) | ![漫画阅读](docs/screenshots/reading.webp) |

| 每日签到 | 主题与配色 |
| --- | --- |
| ![每日签到](docs/screenshots/check-in.webp) | ![主题与配色](docs/screenshots/settings-theme.webp) |

| 登录 |
| --- |
| ![登录](docs/screenshots/login.webp) |

> 截图中的影片封面与账号信息均已做模糊处理。

## 完整功能

- **Windows 专属**：原生窗口与自绘标题栏、窗口 / 全屏切换、多显示器与高 DPI 适配、安装包 + 免安装版、应用内自动更新（可走镜像）
- **播放器**：libmpv + 硬件解码（d3d11va / dxva2 / nvdec）+ 多档超分辨率（Anime4K、EWA Lanczos）+ 画面旋转与画面调节、对白增强、关键帧跳转、缓冲区间显示
- **网络**：内置直连地址、启动时自检主站连通性、站点诊断（DNS / 连接 / 证书 / 页面结构 / 登录）、延迟探测自动选优、系统代理 / 直连 / 自定义代理、自定义镜像站、DLNA 接收端
- **浏览与搜索**：首页分区、分类与标签筛选、多条件排序、搜索历史
- **阅读**：2.0 新增的阅读分区，支持漫画浏览、阅读历史与漫画下载
- **本地库**：稍后观看、喜欢的影片、播放清单、观看历史、离线下载、追番订阅
- **界面**：Material Design 3、动态取色、浅色 / 深色 / AMOLED、界面语言 中（简 / 繁）/ 英

## 项目来源

本项目的全部基础代码来自 [Han1mePlus](https://github.com/1wc10086/Han1mePlus)（AGPL-3.0），同样遵循 AGPL v3.0。在此基础上，Windows 端单独做了这些工作：

- **窗口与标题栏**：自绘标题栏、全屏窗口、多显示器与 DPI 缩放适配
- **播放器**：硬件解码档位、超分辨率、代理透传给播放器
- **安装包**：每次发版提供安装包与免安装包
- **更新流程**：应用内检查更新 + 镜像回退

其他平台的客户端请使用 [Han1mePlus](https://github.com/1wc10086/Han1mePlus)。

## 下载

### 推荐：安装版

**[Han1meWinPlus-Setup.exe](../../releases/latest)** —— 单文件，带开始菜单快捷方式，可正常卸载（[直接下载](../../releases/latest/download/Han1meWinPlus-Setup.exe)）

> 下载这一个文件、双击即可安装，不需要其它配套文件。
>
> **安装包目前没有代码签名**，所以属性 → 数字签名 是空的，Windows 首次运行会提示
> 「未知发布者」，属正常现象。

免安装版：`Han1meWinPlus-windows-x64.zip` —— 解压即用，运行 `han1me_win_plus.exe`（[直接下载](../../releases/latest/download/Han1meWinPlus-windows-x64.zip)）

> 首次运行如果出现「未知发布者」提示，点「更多信息 → 仍要运行」即可；免安装版不经过安装流程，不会被拦。

- **系统要求**：Windows 10（1809 及以上）/ Windows 11，64 位
- **安装权限**：默认需要管理员权限（装到 `Program Files`）。如果你的账户是纯标准用户（不在 Administrators 组里），可以加 `/CURRENTUSER` 参数免管理员安装到用户目录：`Han1meWinPlus-Setup.exe /CURRENTUSER`
- **校验下载**：同版本提供 `SHA256SUMS.txt`（内容也附在 Release 说明里），可在 PowerShell 里用 `certutil -hashfile <文件名> SHA256` 核对
- **数据目录**：`%APPDATA%\han1me_win_plus\`，覆盖安装或升级不会丢失。卸载时会询问是否一并清理（设置与记录、网页缓存与登录状态）；**下载的视频会单独再问一次，默认不删**
- **升级**：已经在用旧版本时，应用内会自动提示更新，也可以在 设置 → 关于 里手动检查

全部历史版本与更新日志见 [Releases](../../releases) 页面。

## 项目状态

- **Windows**：维护中，功能持续完善
- **其他平台**：已移除，仓库里只剩 Windows 平台

已知限制（写在前面，避免误预期）：

- 仅支持 Windows，其他平台无法编译或运行
- 部分站点图片 CDN 较慢，首屏封面可能需要等待，之后会走本地缓存
- 未提供自动化测试覆盖全部功能，仓库内目前只有更新检查与界面守卫相关的单元测试

## 常见问题

<details>
<summary>首次运行提示「未知发布者」或被杀毒软件拦截？</summary>

安装包没有做代码签名，这是未签名程序的正常提示。点「更多信息」→「仍要运行」即可，也可以直接下载免安装版解压运行。

</details>

<details>
<summary>应用内检查更新失败或很慢？</summary>

更新检查走 GitHub Releases，网络受限时可能超时。设置 → 关于 里的「自动使用更新镜像」会在直连失败时依次尝试镜像地址；也可以直接到本仓库的 Releases 页面手动下载安装。

</details>

<details>
<summary>启动后提示「连不上主站」？</summary>

应用启动时会自检主站连通性，连不上就说明当前的代理设置可能不可用。点提示里的「打开网络设置」可以改代理模式或换镜像站，改完重新进入页面即可。

</details>

<details>
<summary>这个项目和 Han1mePlus 是什么关系？</summary>

本项目的全部基础代码来自 Han1mePlus，Windows 端的窗口、播放器、安装包与更新流程在这里单独维护，每次发版都提供可直接安装的产物。详见上方「项目来源」。

</details>

<details>
<summary>卸载会删掉我的数据吗？更新后数据还在吗？</summary>

不会。数据都在 `%APPDATA%\han1me_win_plus\`（账号、追番、观看历史、收藏、播放清单），覆盖安装与升级都不会动它，卸载也不会删除；需要彻底清理请手动删除该目录。

</details>

<details>
<summary>硬件解码不生效、播放花屏或黑屏？</summary>

设置 → 播放设置 → 解码与渲染 里有「硬件解码」开关与「硬件解码器」选项，默认是 `auto-safe`。遇到花屏 / 绿屏 / 黑屏可以这样试：

1. 把「硬件解码器」换成 `d3d11va-copy` 或 `dxva2-copy`（copy 模式兼容性更好，代价是多一次内存拷贝）
2. 仍然异常就关掉「硬件解码」改用软解（更吃 CPU，但兼容性最好）

如果某个解码器在你的显卡上明显更稳，欢迎回来报一下显卡型号与驱动版本。

</details>

<details>
<summary>怎么设置代理或镜像站？</summary>

都在 设置 → 网络设置 里：

- **代理**：跟随系统 / 直连 / 自定义地址（`host:port`）。保存后界面请求与播放器（libmpv）会使用同一套代理
- **站点**：切换视频源站点，弹层底部的「站点分组」可以自定义分组名称与排序
- **自定义镜像站**：填入镜像地址后可点「测试连接」验证是否能正常解析

</details>

<details>
<summary>窗口拉窄后左侧栏消失、界面变成手机式布局？</summary>

这是预期行为：窗口最短边小于 600 逻辑像素时会自动切到紧凑布局，侧栏收进抽屉，把窗口拉宽即恢复。
若出现窗口位置错位、退出全屏后没还原，请先升级到最新版（最近修复过这类问题）；仍异常请带截图提 Issue。

</details>

## 从源码构建

> **必须使用 Flutter ≥ 3.47.0**（`m3e_core: ^1.1.1` 的约束），`.fvmrc` 已锁定为 `3.47.4`，建议使用相同版本构建。Flutter 版本偏低时 `flutter pub get` 会直接解析失败，与业务代码无关。

```bash
flutter pub get
flutter build windows --release
```

打包 Windows 安装程序（需先安装 [Inno Setup](https://jrsoftware.org/isinfo.php)）：

```bash
iscc /DMyAppVersion=2.0.0 windows/installer.iss
```

> `/DMyAppVersion=` 用于把版本号写进安装包，省略时会用 `installer.iss` 里的内置默认值，建议总是显式传入（CI 就是这么做的）。

## 发布新版本

发布由 GitHub Actions 自动完成（[`.github/workflows/build-windows.yml`](.github/workflows/build-windows.yml)），不需要本地打包。

1. 更新 `pubspec.yaml` 里的 `version:`，提交并推送到 `master` 分支
2. 打 tag 并推送，tag 必须和 `pubspec.yaml` 的版本号一致：

   ```bash
   git tag v2.0.0
   git push origin v2.0.0
   ```

3. Actions 会用 `.fvmrc` 锁定的 Flutter 版本编译，再用 Inno Setup 打包，最后把 `Han1meWinPlus-Setup.exe`、`Han1meWinPlus-windows-x64.zip` 与 `SHA256SUMS.txt` 发到 Releases，并按 `feat` / `fix` 等前缀自动生成分类更新日志

> [!IMPORTANT]
> tag 必须是 `v` + 数字版本开头（`v2.0.0`、`v2.0.0-win.1` 都可以）。应用内「检查更新」只解析 tag 的前三段数字，写成 `win-v2.0.0` 会被当成 `0.0.0`，永远检测不到更新。tag 与 `pubspec.yaml` 版本不一致时 CI 会直接失败，避免发出对不上号的包。

> [!NOTE]
> 本项目的发行产物由 GitHub Actions 在本仓库源码上自动构建，**当前均未做代码签名**，Windows 首次运行可能提示「未知发布者」，属正常现象。

## 隐私政策

**本程序不会向其他联网系统传输任何信息，除非用户或安装/操作本程序的人明确要求。**

具体说明：

- 应用只连接两处外部服务：**用户自行填写的视频站点地址**，以及本项目的 **GitHub Releases**
  （用于检查更新）。除此之外没有遥测、统计或上报。
- 应用在本地保存的数据（登录凭据、观看历史、收藏、设置、图片缓存）全部位于用户本机
  `%APPDATA%\han1me_win_plus\` 与 `%LOCALAPPDATA%\Han1meWinPlus\`，不会上传。
- WebView2 组件由 Microsoft 提供，其数据处理参见
  [Microsoft 隐私声明](https://privacy.microsoft.com/privacystatement)。
- 诊断日志（设置 → 日志）只写在本地磁盘，**只有用户主动导出**才会离开本机。

## 如何贡献

本项目目前由个人维护。欢迎提 Issue 和功能建议，代码贡献请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。

> [!TIP]
> **在 Issue 中提交建议**： 随时欢迎分享你的想法！

> [!NOTE]
> **分享想法与建议**： 如果你觉得缺少某个功能，或者有什么有意思的想法，欢迎随时新建一个 Issue。

> [!WARNING]
> **反馈 Bug**： 遇到了应用崩溃或运行异常？请创建一个 Issue 并尽可能提供详细信息，以便我排查和解决问题。

- **功能建议 / 使用问题**：新建 [Issue](../../issues/new/choose) 或到 [Discussions](../../discussions) 聊聊
- **Bug 反馈**：附上系统版本与应用版本（设置 → 关于）、复现步骤与截图，能大幅提高定位效率
- 其他平台的通用问题请提到 [Han1mePlus 仓库](https://github.com/1wc10086/Han1mePlus/issues)

## 开源协议

本项目遵循 [AGPL v3.0](LICENSE) 协议，使用者必须严格遵守该协议的相关条款。

本仓库是 [Han1mePlus](https://github.com/1wc10086/Han1mePlus) 的修改版本：依据 AGPL-3.0 保留原作者署名、公开全部修改后的源代码，且不提供任何额外授权。分发本仓库（含编译后的二进制）时必须一并提供对应源码。

### 第三方组件

本应用在 AGPL-3.0 之外使用了以下第三方组件，其原始许可证独立保留：

- **Anime4K**（[github.com/bloc97/Anime4K](https://github.com/bloc97/Anime4K)，MIT License，Copyright (c) 2019 bloc97）
  - 用途：播放器超分辨率着色器（CNN 修复 / 放大、Clamp、AutoDownscale 等档位）
  - 源文件位置：`assets/shaders/*.glsl`
  - 原始许可证：`assets/shaders/LICENSE`（MIT，原样保留）
  - 兼容性：MIT 与 AGPL-3.0 兼容，着色器文件作为独立组件按 MIT 条款分发

- **libmpv / FFmpeg**（GPL-2.0-or-later）
  - 用途：视频播放内核（`media_kit` 依赖），随安装包分发 `libmpv-2.dll`
  - 二进制来源：[myfreeer/mpv-build-lite](https://github.com/myfreeer/mpv-build-lite) 的 `v0.42.0-239-g6a9819831` 构建（mpv v0.42.0），构建配置与 CI 公开可复现
  - 上游源码：https://github.com/mpv-player/mpv 、https://github.com/FFmpeg/FFmpeg
  - 兼容性：GPL 与 AGPL-3.0 同属 copyleft 家族，动态链接该 DLL 不改变本项目的 AGPL-3.0 许可状态；本仓库按 AGPL-3.0 要求公开全部源码
  - 为什么不用 `media_kit` 自带的那份：它裁掉了 `speechnorm` / `dynaudnorm` 等音频滤镜，「对白增强」会静默失效

本应用为非官方客户端。使用者须自负合规审查责任，确保自身行为符合所访问平台的服务条款及适用法律。

本应用仅供年满 18 周岁的成年人使用。

本项目按“现状（As-Is）”提供，开发者不保证程序运行的连续性、稳定性或安全性。开发者不对因使用本项目而导致的任何形式的损失、损害、账号异常或法律纠纷承担任何法律责任。下载、安装或运行本项目即视为您已阅读、理解并完全同意本免责声明的所有条款。

## 鸣谢

[Han1mePlus](https://github.com/1wc10086/Han1mePlus)

本项目的基础代码来源，Windows 客户端在此基础上开发。

[Han1meViewer](https://github.com/misaka10032w/Han1meViewer)

一个优秀的开源项目，为本项目提供了参考与灵感。

[Anime4K](https://github.com/bloc97/Anime4K)

由 bloc97 开发的开源动漫超分辨率着色器，本应用播放器的超分辨率能力基于此实现（MIT License）。

如果这个项目对你有帮助，欢迎点亮 Star ⭐

遇到问题、想提建议或者想聊聊用法，欢迎到 [Issues](../../issues/new/choose) 与 [Discussions](../../discussions) —— 明确的 Bug 报告和可复现的步骤最有帮助。想提交代码请看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## Star 历史

[![Star History Chart](https://api.star-history.com/svg?repos=shilonyin/Han1meWinPlus&type=Date)](https://www.star-history.com/#shilonyin/Han1meWinPlus&Date)

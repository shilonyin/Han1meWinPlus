# 深度审计统一交接记录

## 文档用途

本文档是 Han1meWinPlus 当前深度审计、缺陷修复、自动更新和发布前验证的唯一交接入口。

播放器超分状态同步见 `cabc03d`，暂停切档、菜单选中底色及磁盘缓存修复见 `612eaf2`。自动更新的隔离验证记录见本文后半部分。

## 播放器超分状态同步

**Windows 实测结论**　关闭、平滑、效率、质量四档在同一片源、同一时间点产生了可区分的输出。进入全屏、切换画质和退出全屏后，按钮与菜单跟随当前播放器的生效档位。4K 保护生效时，用户的质量档偏好保留，界面显示关闭。切回 1080p 后恢复质量档。

### 暂停切档的故障与修复

旧逻辑在暂停时清除播放稳定时间，禁止调整输出尺寸。实测暂停在 2.500 秒切换三个开启档位时，mpv 属性已经改变，但纹理一直是 640×360。单独下发 `setSize` 后，暂停画面没有下一帧触发纹理重建。对照实验中，只有相对当前位置精确定位零秒后，实测纹理宽度才从 640 变为请求的 1120。

[播放器内核](../lib/src/core/configured_media_kit_video_player.dart) 现在保留暂停前已出图的稳定时间。调整尺寸仍需满足 1.5 秒稳定期、3 秒重建间隔和着色器冷却条件，缓冲、切源和播放结束期间禁止调整。尺寸下发成功后，`refreshPausedVideoFrame` 检查片源可定位、未在跳转，并再次确认控制器仍是当前实例且仍然暂停，才向 mpv 发送 `seek 0 relative+exact` 请求重绘。不可定位的流不强制跳转。

### 按钮与菜单的状态来源

原先控件直接按 `settingsProvider` 中的偏好高亮，导致 4K 保护已停用超分时仍选中质量档。现在控制条通过 `effectiveSuperResolutionMode(controller)` 获取当前播放器确认的档位，尚无确认结果时显示关闭。内部枚举 `natural` 对应界面上的“平滑”，通过缩放器属性确认。效率和质量档还需核对着色器文件与 mpv 读回的列表。

| 维护入口 | 关键行为 |
| --- | --- |
| [播放器内核](../lib/src/core/configured_media_kit_video_player.dart) | 每个正片播放器独立维护 `PlayerSuperResolution`。串行下发，丢弃过期或释放后的结果。热池仅复用已确认且匹配的配置。 |
| [控制条](../lib/src/features/video/video_player_controls.dart) 和 [菜单样式](../lib/src/features/video/player_menu_style.dart) | 宽屏按钮和窄屏“更多”菜单共用当前播放器状态。开启时图标实心，关闭时空心。选中行保留半透明底色，单色主题下移开鼠标也能辨认。 |
| [播放面板](../lib/src/features/video/video_player_panel.dart) | 已保存档位与当前档位不一致时允许同档重试。内核在原始画面长边达到 3840 时停用超分并保留调色，空尺寸不会提前解除保护。 |
| [尺寸和重绘测试](../test/video_output_size_test.dart) | 核对零位移精确定位命令，以及不可定位、跳转中、播放中和异步等待时切源等保护条件。 |
| [菜单与状态测试](../test/video_detail_polish_test.dart) | 覆盖单色选中底色、展开中的宽窄菜单、横竖 4K、切回 720p、多播放器隔离、失败回退及迟到回调。 |

### Windows 真实视频验证

2026-12-29 在 RTX 4070 Ti SUPER 上运行隔离的 Windows Release 测试入口 `SrWindowProbe.exe`，使用项目的 `VideoPlayerPanel`、libmpv 和 D3D11VA 硬解。探针通过 Flutter 指针事件操作播放器控件，配置和临时目录与正式应用隔离。源文件为 `video_player` 示例 `Butterfly-209.mp4`，原始尺寸 1280×720。360p 为本地文件，其余画质通过本机 HTTP 服务切换。1080p 和 2160p 由原片放大，用于验证尺寸分支和状态恢复，不能用于判断原生 4K 细节。

**播放流程共 11 个检查点，全部通过。** 每次核对偏好、当前档位、按钮填充、菜单选中行、播放时间推进、原始片源高度和 Windows 全屏状态。下表中的尺寸为视频纹理尺寸。

| 操作 | 纹理尺寸 | 菜单选中项 | mpv 读回 |
| --- | --- | --- | --- |
| 360p 窗口初始关闭 | 640×360 | 关闭 | `bilinear`，无着色器 |
| 切到平滑 | 1706×960 | 平滑 | `ewa_lanczossharp`，无 Anime4K 着色器 |
| 切到效率 | 1706×960 | 效率 | 7 个着色器文件 |
| 切到质量 | 1706×960 | 质量 | 6 个着色器文件 |
| 进入全屏 | 1920×1080 | 质量 | 6 个 |
| 全屏切到 720p | 2560×1440 | 质量 | 6 个 |
| 全屏切到 2160p | 3840×2160 | 关闭 | `bilinear`，列表清空 |
| 全屏切回 1080p | 2560×1440 | 质量 | 6 个 |
| 退出全屏 | 1920×1080 | 质量 | 6 个 |
| 切回本地 360p | 1706×960 | 质量 | 6 个 |
| 最后关闭 | 640×360 | 关闭 | `bilinear`，列表清空 |

**暂停复测**　在 360p 窗口依次选择关闭、平滑、效率、质量、关闭。五次采样均为 `pause=yes`、`time-pos=2.500000`。三个开启档位的纹理均从原来的 640×360 提升至 1706×960，最后关闭时恢复 640×360。

**同帧对比**　在 1706×1024 的窗口截图中，取横向 57%–86%、纵向 19%–73% 的画面区域，避开标题、进度条和暂停提示。按 8 位颜色通道计算相对同轮初始关闭档的平均绝对差值（MAE）。播放流程在每档播放后定位至 2.500 秒取样，暂停流程在同一时间点直接切档。

| 验证方式 | 平滑 | 效率 | 质量 | 最后关闭 |
| --- | ---: | ---: | ---: | ---: |
| 播放后定位 | 1.311 | 5.725 | 3.302 | 0.000 |
| 保持暂停切档 | 1.316 | 5.731 | 3.302 | 0.000 |

两次关闭时取样区域均与各自基准逐像素一致。差值反映画面变化幅度，不能据此给档位排画质优劣。当前 libmpv 的 `vo-passes/fresh/count` 未提供可用的逐步执行清单，着色器文件数来自 `glsl-shaders` 属性。未验证其他显卡和驱动。

**告警和排查**　原先本地源会继承磁盘缓存设置，切到网络源后仍会出现 `Failed to create file cache`。现在初始化时默认设置 `cache-on-disk=no`，保留正片自定义参数优先级。两轮复测都读回 `no`，未再出现该告警。两轮各有一次启动阶段的 `Failed to create EGL surface` 警告，随后均正常出图，退出码和 WER 崩溃事件数均为 0。若警告伴随黑屏，需核对后续 `VideoOutput.Resize`、首帧和播放进度。

### 本机证据与复测

原始材料位于被 Git 忽略的 `.design_tmp/sr_live/`。其他机器可按上面的操作顺序复测。

| 目录 | 证据 |
| --- | --- |
| `run_20261229_172807/` | 修复前的 `probe.log`，暂停切档时纹理始终为 640×360 |
| `run_20261229_173035/` | 暂停重绘对照实验，查看 `probe.log` 中的 `paused redraw` 记录 |
| `run_20261229_173236/` | 修复后的暂停测试，查看 `probe.log`、`pause_*.png` 和 `outcome.log` |
| `run_20261229_173323/` | 完整流程，查看 `events.jsonl`、`probe.log`、`outcome.log`、画面及菜单截图 |

| 检查 | 结果 |
| --- | --- |
| 代码与版本 | `master` 上的 `612eaf2`，应用版本 `2.1.3+9` |
| 播放器定向测试 | 5 个文件，55 通过，0 失败 |
| 全仓测试 | 2137 通过，2 跳过，0 失败，退出码 0。未设置 `RUN_LIVE_SOURCE_TEST=1`，[漫画源真实网络测试](../test/config_source_live_test.dart) 的两个用例按默认配置跳过。 |
| 本地 OCR | 按 `612eaf2` 复核 4 个 Dart 文件，覆盖暂停重绘、缓存配置、菜单样式和回归测试，未发现阻塞问题 |
| 静态分析 | `No issues found!` |
| Windows Release 构建 | 验证结束后用 `lib/main.dart` 重新构建成功。已核对 `FLUTTER_TARGET` 指向主程序，`han1me_win_plus.exe` 的产品版本为 `2.1.3+9`。 |

```powershell
flutter build windows --release --no-pub --target=lib/main.dart
flutter analyze --no-pub
flutter test --no-pub -r expanded test/video_detail_polish_test.dart test/player_controls_alignment_test.dart test/video_output_size_test.dart test/video_rotation_test.dart test/play_window_entry_test.dart
flutter test --no-pub -r compact
& .\tools\ocr\review.ps1 -Commit 612eaf2 -Out .design_tmp\review_sr_612eaf2.md -MaxDiffLines 1000
& .\tools\ocr\review.ps1 -Out .design_tmp\review_pending.md
git diff --check
```

## 自动更新修复概览

项目此前已经完成播放器、网络、漫画缓存、代理生命周期、原子下载和启动恢复等多轮高风险修复。本轮修复了自动更新的两个层面：

1. **校验信息获取与回退**：优先使用 GitHub 资产 `digest`，缺少时读取 `SHA256SUMS.txt`（包含 API 额度耗尽后的 Atom feed 兜底）。有合法校验值时在应用内下载并静默安装，没有合法校验值时弹窗按钮明确显示“打开发布页”。
2. **静默安装执行链路（实机测试新发现并已修复的真实 P0/P1 缺陷）**：原代码在下载校验成功后不仅可能直接 `exit(0)` 导致引擎未释放而崩溃，还使用了无法运行 PowerShell `-File` 脚本的 `ProcessStartMode.detached`，以及会连带等待新版本应用进程而永远不结束的 `Start-Process -Wait`。这三个问题都会导致“点了更新后应用退出但没有安装”或“安装后脚本和安装包残留”，现已全部修复并在 Windows 实机上验证通过。

## 自动更新修复

### 原因

旧逻辑只有在下载地址是 `.exe` 且存在 64 位 SHA-256 时才允许应用内自动安装。如果 GitHub API 资产没有 `digest`，或者 API 额度耗尽后走 Atom feed，`sha256` 会为空，代码直接调用 `launchUrl` 打开浏览器。

旧代码的安全判断位于 `UpdateInstaller.canAutoInstall`。缺少校验值时直接跳过下载，是为了避免安装未经验证的安装包。原来的界面仍然把这个动作显示成“安装”，造成了用户看到“点击安装却打开网页”的体验问题。

### GitHub digest 优先

`UpdateChecker.latestRelease()` 现在优先读取 Windows 安装资产的 `digest` 字段，并且只接受合法的 64 位十六进制 SHA-256。

支持的自动安装条件仍然是：

- 下载 URL 的路径以 `.exe` 结尾。
- 校验值是 64 位十六进制 SHA-256。

满足条件后，`UpdateInstaller.downloadAndInstall()` 会继续走镜像或官方地址下载、SHA-256 校验和 Windows 静默安装脚本。

### SHA256SUMS.txt 回退

GitHub 资产没有 `digest` 时，更新检查器会继续寻找下面的校验文件资产：

```text
SHA256SUMS.txt
SHA256SUMS
checksums.txt
checksums.sha256
```

如果资产列表没有校验文件，也会按 Release 下载地址约定尝试读取：

```text
<repo>/releases/download/<tag>/SHA256SUMS.txt
```

解析器会按安装包文件名匹配校验值，并支持以下格式：

```text
hash *Han1meWinPlus-Setup.exe
Han1meWinPlus-Setup.exe hash
SHA256 (Han1meWinPlus-Setup.exe) = hash
```

文件名匹配会忽略路径前缀和大小写差异。

### Atom feed 兜底

GitHub REST API 失败时，更新检查器仍然会使用 Releases Atom feed 取得版本号和更新说明。Atom feed 没有资产列表，因此现在也会尝试读取对应 Release 的 `SHA256SUMS.txt`。

如果 Atom feed 路径最终仍拿不到合法校验值，更新弹窗会转为“打开发布页”，不会尝试下载或安装未经校验的文件。

### 更新弹窗行为

更新弹窗会根据实际能力选择按钮文案：

- 有 `.exe` 和合法 SHA-256 时显示“安装”。
- 缺少可信校验值时显示“打开发布页”。

缺少校验值时的说明会提示用户手动前往发布页下载。回退地址使用 `UpdateInfo.htmlUrl`，不会误把 `.exe` 地址交给浏览器。

`UpdateInstaller` 对 `fallbackUrl` 做了严格域名与路径白名单校验：只接受 `https://github.com/<repoOwner>/<repoName>/releases/tag/...`，其它地址一律回退到 `$repoUrl/releases/latest`，杜绝把非官方下载链接交给浏览器。

## 实机测试发现并修复的安装执行层缺陷（关键）

在 Windows 实机运行完整自动更新链路时，先后发现并修复了三个仅靠单元测试（`onInstall` 替身或 `onExit` 替身）无法暴露的真实缺陷：

### 1. 退出方式 `exit(0)` 导致引擎未释放崩溃

- **现象**：首次隔离实机测试中，下载与 SHA-256 校验通过后，旧进程在 `coremessaging.dll` 以 `0xc0000005`（访问冲突）崩溃退出，Windows 事件日志记录 Application Error Event ID 1000。
- **根因**：`UpdateInstaller._launchWindowsAutoInstaller` 末尾调用 `exit(0)`，直接终止进程而不走 runner 的 `WM_DESTROY`。`windows/runner/main.cpp` 在 `WM_DESTROY` 中释放 `FlutterViewController` 并在消息循环存活期间让引擎线程收尾，`exit(0)` 跳过了这一步。
- **修复**：改为 `await WindowChrome.closeAfterSaving()`（先 `setPreventClose(false)` 解除关闭拦截与托盘拦截，再 `windowManager.close()` 走正常 `WM_DESTROY` 流程）。保留 `onExit` 和新增的 `onCloseWindow` 注入点供测试使用。
- **验证**：修复后隔离实机测试中旧进程退出码为 `0`，测试期间 `WER` 崩溃事件（Event ID 1000/1001）数量为 `0`。

### 2. `ProcessStartMode.detached` 导致 PowerShell 不执行脚本

- **现象**：改为正常关窗后，旧进程退出码为 `0`、不再崩溃，但外部安装脚本 `auto_update.ps1` 完全没有执行，应用退出后没有任何后续动作。
- **根因**：原代码以 `ProcessStartMode.detached`（Win32 `DETACHED_PROCESS`）启动 `powershell.exe`。在本机实测中，该模式启动的 PowerShell 缺少控制台与标准句柄，进程被创建后不执行 `-File` 脚本就直接退出。
- **修复**：改为 `ProcessStartMode.normal` 并立即 `await process.stdin.close()`。对比实验（独立 marker 文件）验证：父进程退出后，子 PowerShell 能独立完整执行脚本并写入结果。关闭 `stdin` 防止子进程读取父进程句柄悬挂。

### 3. `Start-Process -Wait` 连带等待新版本应用进程

- **现象**：前两处修复后，Inno 静默安装成功覆盖了文件、版本号已更新为 `2.1.3+9`、新版本也被自动拉起，但 `auto_update.ps1` 一直不退出，下载的 40MB 安装包和脚本文件残留在磁盘上。
- **根因**：PowerShell 5.1 的 `Start-Process -PassThru -Wait` 会等待目标进程的整个后代进程树。Inno 在 `/AUTOUPDATE` 模式下通过 `[Run]` 拉起新版本应用（脚本 PowerShell 的孙进程），导致 PowerShell 永远等不到孙进程退出。对照实验确认：孙进程存活 12 秒时 `Start-Process -Wait` 卡住，改用 `$setup.WaitForExit()` 后 792ms 即返回并正确读取 `ExitCode`。
- **修复**：`buildWindowsAutoInstallScript` 中改为 `$setup = Start-Process ... -PassThru` 后调用 `$setup.WaitForExit()`，只等待 Inno 安装器本身退出。安装成功后 900ms 删除临时安装包、末尾删除脚本自身的逻辑随后正常执行。

## 自动更新测试覆盖

### `update_checker_test.dart`

新增和保留的测试覆盖：

- GitHub 资产带 `digest` 时直接使用。
- GitHub 资产没有 `digest` 时从 `SHA256SUMS.txt` 回填。
- 三种常见 `SHA256SUMS` 文件格式。
- GitHub API 额度耗尽时使用 Atom feed，并拉取对应 tag 下的 `SHA256SUMS.txt` 回填哈希。
- Atom 兜底安装包 URL 固定到具体 tag（`releases/download/<tag>/...`），不使用浮动的 `latest/download`。
- 首次清单未匹配导致 `sha256 == null` 后，下次检查不使用旧 ETag 条件请求，能补回清单中的哈希。
- 同一安装包在清单中出现两个不同哈希时返回 `null`，拒绝自动安装。
- 本地缓存和 ETag 条件请求。
- `tearDown` 关闭 `dio` 与 `server`，防止连接与句柄泄漏。

### `update_installer_test.dart`

覆盖：

- SHA-256 匹配后才执行安装动作。
- SHA-256 不匹配时删除安装包，不执行安装。
- 缺少可信 SHA-256 时不下载、不安装，打开对应 tag 的发布页；非官方或恶意 `fallbackUrl` 回退到官方 `releases/latest`。
- `downloading`、`verifying`、`installing` 阶段顺序。
- 下载取消后清理临时安装包。
- 下载校验通过后依次调用阶段回调与关窗回调。
- 验证以 `powershell.exe -File auto_update.ps1` 启动脚本，先执行 `beforeExit` 再触发退出，且脚本使用 `$setup.WaitForExit()` 而不使用 `-PassThru -Wait`。
- 测试 `tearDown` 关闭 `dio` 和 `server`、重试清理临时目录，并处理 `url_launcher` 测试环境对 `HttpOverrides` 的替换。

### `update_dialog_test.dart`

覆盖：

- 有校验值时显示并执行应用内安装流程。
- 下载失败时原位显示错误并允许重试。
- 缺少校验值时显示“打开发布页”。
- 点击回退按钮时把 `htmlUrl` 作为 `fallbackUrl` 传给安装器。

## 其他已完成的高风险修复

### 漫画下载与缓存

- HTTP 200 返回 HTML、非图片内容或损坏图片时判定下载失败。
- 缺页不会写入成功的 `meta.json`。
- 重复下载使用临时目录，失败不会破坏旧的完整章节。
- 正式目录替换使用备份和回滚保护。
- 启动时恢复有效的 `.bak_` 章节备份目录。
- 正式目录存在时不被备份覆盖，旧备份会清理。
- 无效备份不会被扫盘登记成完成章节。
- 归档、封面和阅读临时目录共用安全文件名映射。
- Windows 保留设备名、特殊字符、超长 ID 和清洗冲突已经覆盖测试。

### 网络与代理

- 代理快速切换通过 `_proxyRevision` 丢弃迟到旧结果。
- `ComicHttpTransport.close()` 设置 `_closed` 并使在途代理解析失效。
- 关闭期间的旧代理任务不能恢复 Dio adapter 或重新创建 `HttpClient`。
- Rust HTTP/2 single-flight 修复了释锁到等待之间的唤醒窗口。

### 播放器与 mpv

以下为此前的播放器修复记录。

- GLSL 清空命令改为 `clr` 四参数形式。
- 本地桥接和直连路径会清空旧 `http-proxy`。
- 热池复用会清理循环、代理、音频滤镜和播放状态。
- 轻量悬停预览跳过正片看门狗。
- 播放器并发遍历使用 player ID 快照。

## 运行日志风险

此前日志多次出现：

```text
WARN[player] mpv[libmpv_render/dxva2-egl] Failed to create EGL surface
```

前一轮 Windows 实机复核认为，这些记录发生在纹理创建和 `open()` 之前，随后能正常完成 `VideoOutput.Resize` 出图，当日没有看门狗卡死或 `ERROR`。当前暂按 ANGLE 初始化探测回退处理，后续如果出现黑屏或画面不更新，需要重新采集完整日志和复现步骤。

之前还观察到 244ms 和 147ms 的偶发帧尖峰，初步判断为冷启动并发回包建树、首帧纹理上传和详情页首帧的瞬态耗时。持续出现时应按 [performance.md](performance.md) 区分 Dart 构建和 GPU 光栅瓶颈。

## 自动更新阶段历史验证记录

以下结果保留自自动更新修复阶段。

```powershell
flutter analyze --no-pub
flutter test --no-pub -r expanded test/update_checker_test.dart test/update_dialog_test.dart test/update_installer_test.dart
flutter test --no-pub -r compact
& .\tools\ocr\review.ps1 -Out .design_tmp\review_pending.md
git diff --check
```

结果如下：

| 验证项 | 结果 |
| --- | --- |
| `flutter analyze --no-pub` | 通过，`No issues found!` |
| 更新相关定向测试 | 通过，`33 passed / 0 failed` |
| 自动更新阶段全仓测试 | 通过，`2130 passed / 2 skipped / 0 failed`，退出码 0 |
| 本地 OCR + 人工复核 | 自动更新阶段覆盖 14 个代码、测试和本地化文件 |
| 真实 GitHub 网络解析 | 当前公网出口命中 API 403 限流时，`UpdateChecker` 自动走 Atom + `SHA256SUMS.txt` 解析出 `v2.1.3` 和哈希 `4dfc3753...beaa`，`canAutoInstall=true` |
| GitHub 正式 Release 资产核对 | `v2.1.3` 含 `Han1meWinPlus-Setup.exe` 与 `SHA256SUMS.txt`；从 GitHub 下载的正式安装包实测 SHA-256 为 `4dfc3753d5593362043a367bd62aeb1565535ab22df404121b8eb19574eebeaa`，与清单一致 |
| Windows 隔离实机端到端验证 | 通过（`LAB_RESULT=PASS`），详情见下节 |

### Windows 实机验证说明与证据

本机正式安装位于 `D:\Program Files (x86)\Han1meWinPlus\han1me_win_plus.exe`（版本已是 `2.1.3+9`，机器级管理员安装，AppId `{B7C4E9A2-...}`）。为了不覆盖用户真实安装、不触发管理员 UAC 干扰和真实 `han1me:` 协议注册，验证使用了隔离副本：

- 隔离进程名：`HwpProbe213.exe`
- 隔离安装器：`HwpProbe213-Setup.exe`，AppId `{34918D4C-AE28-46D4-A383-8836A1877374}`，`PrivilegesRequired=lowest`，无快捷方式与协议注册表写入，安装包 SHA-256 为 `963ab9c37d0ed3ad44c25b036bc08f1d3aa212810fe7c6fee2f0740ce2aaac3c`（40,673,635 字节）。
- 隔离安装包内部 payload 是正常的 `lib/main.dart` Release 构建产物，ProductVersion 为 `2.1.3+9`；初始被测旧程序由 `probe.dart` 入口编译，版本号为 `2.1.2+8`。
- 隔离环境变量：`APPDATA`、`LOCALAPPDATA`、`TEMP`、`TMP` 全部指向临时测试目录，配置 `autoUpdate:false` 防止后台自动检查干扰探针。
- 探针内置本地 `HttpServer` 模拟 GitHub API 403 限流、Atom feed 和 `SHA256SUMS.txt`，真实渲染更新弹窗并点击主按钮，使用真实的 `UpdateChecker`、`UpdateInstaller` 和 `url_launcher`。

实机验证结果（证据保存在 `.design_tmp/win_update_213/verify_20261229_122614/`）：

1. 无校验值路径：弹窗显示“打开发布页”，点击后 `url_launcher` 以 `LaunchMode.externalApplication` 打开 `https://github.com/shilonyin/Han1meWinPlus/releases/tag/v2.1.3`。
2. 有校验值路径（通过 `SHA256SUMS.txt` 提供）：弹窗显示“安装”，应用内下载 40,673,635 字节安装包并通过 SHA-256 校验，执行 `beforeExit` 后通过 `WindowChrome.closeAfterSaving()` 关闭旧窗口。
3. 旧进程退出码为 `0`，全程无新的 `HwpProbe213.exe` 崩溃事件（`WER_CRASH_EVENTS=0`）。
4. Inno 日志确认 `Installation process succeeded.`，旧目录中的 `HwpProbe213.exe` 被覆盖为 ProductVersion `2.1.3+9`，并在安装完成后自动拉起新版本（PID `26132`，正常运行 8 秒以上无崩溃）。
5. 脚本 `auto_update.ps1` 和临时下载的安装包均已自动删除（`SCRIPT_REMAINING=False`、`WORK_INSTALLER_REMAINING=False`）。
6. 测试完成后，测试进程、临时隔离卸载注册表键均已清理；仓库构建产物已通过 `flutter build windows --release --no-pub --target=lib/main.dart` 恢复正常。

实机验证的已知边界：

- 为避开现有安装与 UAC，隔离安装包使用 `PrivilegesRequired=lowest` 和独立 AppId，未直接对真实 `D:\Program Files (x86)\Han1meWinPlus` 做覆盖升级。
- 生产代码中针对管理员安装（HKLM 卸载项不在 HKCU 时会走 ShellExecute 自动 UAC）的逻辑沿用原有实现，本次未改动该判断。
- 仓库 `windows/runner/main.cpp` 的单实例互斥名是固定的 `Han1meWinPlus.instance.mutex`，运行隔离副本时本机需没有正在运行的正式版 `han1me_win_plus.exe`（本次验证前已确认未运行，结束后也未启动正式版进程）。

## 自动更新复查问题处理结果

### 已确认并修复的问题

- 测试用例不再真实启动 PowerShell。所有安装脚本测试都注入 spawnScript，使用可控的 Process 替身，避免清理脚本误杀其它 flutter_tester 实例。
- 无校验值时的弹窗补上三语本地化文案，并在打开发布页等待期间保持明确的“正在打开...”状态。底部内容区只在下载或安装阶段显示。
- PowerShell 启动增加 READY 握手、唯一 update-result.txt 交接标记和启动超时。脚本未就绪、进程提前结束或关窗失败时，会撤销标记、删除临时文件并保留应用运行。
- 安装器句柄在 WaitForExit 前显式初始化，退出码为空时不会继续清理或误判成功。
- GitHub API、Atom feed 和校验清单请求都有 8 秒连接与接收超时。
- Windows 自动更新只选择精确文件名 installerBaseName.exe。Release 中存在其它 EXE 时不会误装其它程序。
- Atom feed 跳过 alpha、beta、rc 以及其它不符合稳定版本格式的条目。REST 返回 prerelease 或 draft 时不会进入稳定更新通道。
- 缓存中的下载地址不符合正式安装包规则时不再复用。
- PowerShell 只处理当前安装目录中与完整路径匹配的进程。卸载脚本也改为使用 WMI 查询完整可执行路径，避免结束其它目录中的同名进程。
- WindowChrome.closeAfterSaving() 先绑定 window_manager，避免插件初始化时序导致关窗失败。
- 新增更新失败结果提示。下次启动时会读取安装结果并在界面中提示重试，成功升级后会根据实际版本消化 pending 标记。

### 截图中三条反馈的核实结论

1. 测试缺少 spawnScript 注入的问题属实，已修复并加入回归测试。
2. 无校验值按钮底部进度区域的问题已按状态区分，补充文案与等待状态测试后确认不存在。
3. setup.Handle 需要先访问的防御性建议已纳入，且新增退出码为空时的回归测试。

### 额外反馈的核实结论

- 多 EXE 选择错误属实，已改为精确匹配项目安装包名称并补测。
- Atom 预发布版本误进入稳定更新通道属实，已过滤稳定版本并补测。
- 按进程名清理其它安装目录程序的风险属实，PowerShell 与 Inno 脚本都已改为完整路径匹配。
- API 和 Atom 请求缺少超时属实，已补充超时并加入模拟 API 超时测试。
- 旧版本自举限制仍然存在。线上旧版需要手动覆盖安装一次，才能获得新的自动更新执行代码。
## 重要发布注意事项：从旧版本升级时的自举限制

**当前线上 `v2.1.3`（`dcfc02e`）客户端内置的是修复前的 `UpdateInstaller`**，包含上述三个执行层缺陷（`exit(0)` 崩溃、`ProcessStartMode.detached` 导致 PowerShell 不执行脚本、`Start-Process -Wait` 等待孙进程不退）。

自动更新的安装代码运行在**更新前的旧版本进程**里，因此：

- 安装了本次修复的新版本用户，之后再升级时才会使用修复后的安装逻辑。
- **已经在使用 `v2.1.3` 及更早版本的用户，通过应用内自动更新升级到下一个新版本时，仍然执行旧版本的安装代码**，大概率在下载后卡在“已退出但没有安装/没有重启”的状态。
- 发版后请通过 Release 说明、公告或其他渠道明确提示现有用户：**升级到本次修复所在的首个版本（例如 `v2.1.4`）时，请前往 GitHub Release 页面手动下载安装包覆盖安装一次**（覆盖安装不会丢失个人数据），升级到该版本后，后续版本才能正常使用应用内自动更新。

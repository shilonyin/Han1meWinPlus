## 项目定位

**只做 Windows 桌面**。仓库里已移除其它平台的代码，不考虑跨平台兼容。

唯一的验收标准是**界面美观、体验优秀**。判断一个改动值不值得做，按这个顺序：

1. 界面上看起来对不对、顺不顺手；
2. 性能与稳定性（卡顿、掉帧、崩溃，见 `docs/performance.md`）；
3. 其它一切让位于前两条。

由此推出的几条约束：

- **不为「以后可能上别的平台」留抽象**。Windows 专属逻辑直接写，不套平台判断。
- **系统集成优先用 Windows 原生能力**（窗口材质、任务栏、托盘、热键、通知），不要因为 Flutter 没有就退而求其次；没有现成插件就写 runner 通道。
- **UI 的默认答案是「更好看」而不是「更省事」**。守卫测试（圆角、间距、动效、图标风格）是为美观服务的，不该为了少改几行而放宽额度。

## 语言

- 始终使用简体中文输出，包括思考过程（thinking / reasoning）、解释、总结和计划。
- 代码、命令、标识符、文件路径、日志和报错原文保持原样，不翻译。

> 这条规则同时写在 [`.github/copilot-instructions.md`](.github/copilot-instructions.md)。
> 之所以在根 `AGENTS.md` 里**再写一遍**：部分 agent 只读根目录的 `AGENTS.md`、
> 不读 `.github/copilot-instructions.md`，只靠后者会导致输出仍是英文。

## 提交信息

只写**改了什么**，概括即可，不要把排查过程、推理链条、验证步骤、对照实验数据写进去。

```
类型(范围): 一句话说明

补充说明改动的要点，几行即可。
```

- 类型用 `修复` / `功能` / `文档` / `重构` / `构建` / `测试` 等
- 过程性的内容（怎么发现的、试过哪些方案、为什么之前的结论是错的）留在
  issue、PR 描述或代码注释里，不放进提交信息
- 篇幅控制在几行；确实需要交代背景时，指向对应文件或 issue，不复述

## 提交前本地代码审查（强制）

每次提交（commit）之前，**默认先跑一遍本地审查，确认没问题再提交/推送**。
这条规则同样写在 `.github/copilot-instructions.md`。

- 用 delegate 模式，不配 LLM API Key、不产生额外模型调用：
  `& .\tools\ocr\review.ps1 -Out .design_tmp\review_pending.md`
  （审查单个已提交版本用 `-Commit <sha>`，分支区间用 `-From main -To master`）。
- 脚本只做确定性的一半：按 `.opencodereview/rule.json` 筛文件/匹配规则/取 diff，
  生成 Markdown 材料。**实际的审查推理由 agent 自己完成** —— 读材料，按规则逐项核对
  （枚举序列化兼容、dispose 资源泄漏、三语 arb 与 getter 同步、Symbols 图标风格、
  Windows 平台判断等），有问题先改好再提交。
- 结论需要人工判断，OCR 历史上出过误报（曾把 PowerShell 变量累加判成作用域问题）。
- 审查材料写在 `.design_tmp/` 下，已被 .gitignore 忽略，不要提交。
- CI 自动审查已在 `ce4df3b` 移除（fork PR 会消耗仓库 owner 的额度），不要再恢复。

## 发布新版本前深度分析（强制）

每次发布新版本（修改 `pubspec.yaml` 版本号、打 `v*` tag 并推送触发 Release）之前，**必须先做一遍全链路深度分析，确认无高危隐患后再发版**。
这条规则同样写在 `.github/copilot-instructions.md`。

- **先查实时运行日志**：读取最新 `%APPDATA%\han1me_win_plus\logs\app.log`（UTF-8），排查新增 `WARN` / `ERROR` 与 `帧统计` 超预算尖峰，定位被静默吞掉的底层报错或高频重试告警。
- **双线深度代码审计**：围绕本次发版区间（上一 tag 至 `HEAD`）涉及的模块及关键链路，做有代码实证的深度排查（可并行派发只读审计子智能体）：
  1. **播放器与 mpv 底层**：核对 `native.command` / `setProperty` 参数个数与 libmpv 规范、热池复用与切源状态清理、渲染后端与着色器竞态、`Timer` / `StreamSubscription` 释放；
  2. **网络、缓存、漫画与并发安全**：核对代理/DoH/Rust ECH 并发与 FFI 指针释放、连接竞速超时销毁、图片与下载负缓存/超时、全仓 `Completer` 重复完成、`await` 后 `mounted` / `WidgetRef` 存活与懒初始化失败自愈。
- **先治本再发版**：对确认的 P0/P1 真实 Bug 必须先修复、补齐回归测试并通过 `flutter analyze --no-pub`、全仓 `flutter test --no-pub` 与本地 OCR 审查，再升级版本号、打 tag 推送发布；若确认无新增高危风险，汇报排查结论后继续发版。

## Agent skills

### UI 令牌与注释

动 UI 之前先读 [docs/design-tokens.md](docs/design-tokens.md)：圆角、动效、颜色各走哪个令牌，
哪些值必须推导而不是写死。写注释前读 [docs/comment-style.md](docs/comment-style.md)。

**守卫测试会挡住回退**（改不动时先读文件头的说明，不要直接调大额度）：

| 守卫 | 管什么 |
| --- | --- |
| `radius_token_guard_test` | `BorderRadius.circular(<数字>)` 与 `Radius.circular(<数字>)` |
| `motion_token_guard_test` | `Duration(milliseconds:)` 与 `Curves.xxx` 字面量 |
| `spacing_scale_guard_test` | 间距值必须落在 4 基阶梯上（额度写在 `_baseline`） |
| `surface_token_guard_test` | feature 层不许自己发明 surface 底色 |
| `dark_theme_guard_test` | UI 层不许直读 `AppDesignTokens` 的固定色 |
| `responsive_guard_test` | UI 层不许新增写死的大尺寸宽高 |
| `emoji_icon_guard_test` | 界面字符串里不许用 emoji 当图标 |
| `symbols_variant_guard_test` | 图标只用 `Symbols.*_rounded` |
| `comment_style_guard_test` | 中文文档注释以句号收尾（额度 748） |
| `triage_labels_guard_test` | 五个 triage label 在远端存在（需 `gh`） |

### 性能排查

遇到滚动卡顿、掉帧、「只有最大化才卡」时，**先读 [docs/performance.md](docs/performance.md)**：
Windows 渲染后端（Impeller → Skia）的来龙去脉、判定方法、排查顺序、调试开关和已修项都在里面。
`test/render_backend_guard_test.dart` 守住渲染后端的选择——升级 Flutter 后它失败，就说明
`windows/runner/main.cpp` 里的 `ImpellerSwitch::Disabled` 被模板覆盖了。

### Cmbok 参考实现

要移植或对照 Cmbok 的阅读器、漫画源、翻页动效、书架、设置时，**先读
[docs/cmbok-reference.md](docs/cmbok-reference.md)**：里面是逆向本机安装版得到的
模块地图（711 个 Dart 路径）、`cmbok.db` 33 张表结构、`real_page_flip` 31 个模块、
QuickJS 书源引擎、shader 资产和排错索引。不要重新逆向一遍。

### Issue tracker

### Issue tracker

Issues and specs live as GitHub issues on `shilonyin/Han1meWinPlus`，用 `gh` CLI 读写
（`gh issue list` / `gh issue view <n>` / `gh issue comment <n>`）。**操作时显式带
`--repo shilonyin/Han1meWinPlus`** —— remote 解析不是硬保证，误写到别的仓库的 issue
收不回来。

### Triage labels

五个 triage 角色，label 字符串等于角色名：`needs-triage` / `needs-info` /
`ready-for-agent` / `ready-for-human` / `wontfix`。
`test/triage_labels_guard_test.dart` 断言它们在远端存在（名字以测试里的为准）。

# Flutter 组件库评估笔记

> 抓取整理于 2026-12-06。起因是评估 [LeiBox](leibox-component-library-notes.md) 时发现它装不进来，
> 于是转向「那 Flutter 侧有没有我们可以引用的优秀组件库」。
> 结论：**不加新库，升级已有的三个**。本文记录判断依据，免得下次重新评估。
>
> 相关：[leibox-component-library-notes.md](leibox-component-library-notes.md)（Web 组件库，不可装）、
> [ui-ux-17-open-source-notes.md](ui-ux-17-open-source-notes.md)（17 个 Web UI 项目，结论同为不可直接装）、
> [design-tokens.md](../design-tokens.md)（令牌手册）。

## 结论先说

**本项目已经引用了三个专门的 UI 组件库，覆盖了玻璃质感、Material 3 Expressive、官方 Material 三个维度。**
再加新库基本是重复建设 —— 真正的增量在**把已有的升到最新版**。

数据来自 pub.dev 官方 API（`/api/packages/<name>` 与 `/score`），核实于 2026-12-06。

## 已在用的三个库

| 包 | 是什么 | 用在哪 | 升级前 → 升级后 |
| --- | --- | --- | --- |
| `material_ui` | **Flutter 官方** Material 库（github.com/flutter/packages），月下载 509 万、325 赞、160/160 分 | `lib/src/core/m3e_theme_bridge.dart` 一处，做主题桥接 | 1.10.0 → **1.12.0** |
| `m3e_core` | Material 3 Expressive 组件（形状、卡片列表、浮动工具栏、可展开卡片） | 31 个文件，38 处 `M3EContainedLoadingIndicator` 等 | 1.1.5 → **1.1.6** |
| `g1455` | **Liquid Glass**：折射、模糊、finish，bars/tabs/switches/sliders/menus/sheets/dialogs 共用一次捕获 | 7 个文件，20+ 处 `Glass*` 符号 | 0.1.4 → **0.5.0** |

三个包的评分都是 160/160。`material_ui` 是官方包（publisher 为空但仓库在 flutter/packages 下），
可以放心跟随；`g1455` 与 `m3e_core` 是个人维护，版本节奏要留意。

## 为什么要升 g1455（重点）

升级前锁在 `^0.1.4`（2026-10-05），而它已发到 0.5.0（2026-11-21）。
**`^0.1.4` 在 0.x 语义下只允许 0.1.x**，所以项目实际冻结在两个月前， unknowingly 落后 4 个 minor。

版本节奏：0.1.4（10-05）→ 0.2.0（10-10）→ 0.3.0（10-19）→ 0.4.0（10-24）→ 0.5.0（11-21）。

**0.4.0 是明确的 breaking change**（原文核实自 pub.dev changelog）：

- `GlassSwitch` / `GlassSlider` / `GlassSegmentedControl` / `GlassTabBar` / `GlassTextField` /
  `GlassSearchBar` / `GlassBadge` 的颜色参数改为 nullable，null 表示跟随 iOS 外观色；
  「传进去的颜色照旧绘制，**读回来**需要加 `??` 兜底」
- `GlassBar.padding` / `GlassCard.padding` / `GlassButton.padding` / `GlassScaffold.barMargin`
  改为 `EdgeInsetsGeometry`，按 ambient `Directionality` 解析，RTL 下 `EdgeInsetsDirectional` 会镜像；
  「把它们当 `EdgeInsets` 读的代码要先 `resolve`」
- `kGlassFieldHeight` 变成最小高度而非固定高度

**为什么我们没被 break**：全仓 20+ 处 `Glass*` 调用点**只传参、不读回属性** ——
`thumbColor` / `activeColor` 都是直接传 `Theme.of(context).colorScheme.primary`，
没有读回颜色或 padding 的代码。`flutter analyze` 干净通过，982 个测试全绿。

0.5.0 还修了一个实际 bug（#42）：玻璃部分超出屏幕边缘时不再向边缘变暗
（超出部分的捕获是空的，模糊向内扩散 + 折射向外弯曲都直接读到它，导致屏幕外的大半圆盘出现黑边）。
另外 0.5.0 新增 `GlassTabBar.trailingAction`（iOS 26 那种与标签分开的独立操作按钮），
以及 sheet 内列表与 sheet 的拖拽共享 —— 但 0.5.0 同时**改了一个手势行为**：
sheet 里列表在顶部时下拉会带动 sheet（此前是列表自己 overscroll、sheet 不动），
要保留旧行为需给列表单独 controller，或整块包 `PrimaryScrollController.none`。
**这一条我们目前没有用到 sheet，不受影响；将来若接入 sheet 要留意。**

## 候选库评估（都不采纳）

三个主流跨平台组件库，评分都是 160/160：

| 包 | 版本 | 赞 | 月下载 | 不采纳的理由 |
| --- | --- | --- | --- | --- |
| `shadcn_ui` | 0.61.2 | 985 | 10.9 万 | 依赖 13 个包（`slang`、`boxy`、`lucide_icons_flutter`、`universal_image`、`two_dimensional_scrollables` 等），与现有 Material 体系并存会有两套设计语言 |
| `forui` | 0.28.1 | 450 | 4.7 万 | 同样依赖 `material_ui` + `cupertino_ui`，桌面向但极简风格与影院风格不搭 |
| `fluent_ui` | 4.18.1 | 3232 | 2.8 万 | **唯一有明确增量**：Windows 11 原生 Fluent 设计，纯 Dart，依赖轻（只多 `recase` / `scroll_pos` / `math_expressions`）。但全局换 Fluent 会与 `g1455` 玻璃、`m3e_core` Expressive 冲突，不是加个依赖的事 |

`fluent_ui` 的复查条件：真要做「Windows 原生感的设置页 / 对话框」时再单独评估风格冲突。

其余调研过的单点能力包（都不是"组件库"，且多数场景已有自研件）：
`flutter_animate`、`animations`、`lottie`、`rive`、`skeletonizer`、`shimmer`、
`glassmorphism` / `glass_kit` / `frosted_glass`、`photo_view`、`extended_image`、
`toastification` / `bot_toast` / `another_flushbar` / `motion_toast`、
`flex_color_scheme` / `adaptive_theme`、`super_sliver_list`、`command_palette`。

对照 `lib/src/features/shared/` 下已有的 25 个自研件（`press_scale`、`staggered_entrance`、
`rolling_number`、`bouncy_toggle_icon`、`hover_zoom`、`fade_slide_in`、`glass/` 等），
这些包能提供的增量很有限。另有 9 个守卫测试守住设计语言，加新库等于绕开守卫。

## 平台兼容性说明

新版 pub.dev 的 `/api/packages/<name>` **不再返回 `platforms` 字段**（只有带原生实现的 plugin 才声明）。
纯 Dart 组件包不带该字段，所以「支不支持 Windows」不能靠 API 判断，实际门槛是两条：

1. **Flutter SDK 约束** —— 本项目 Flutter 3.47.4 / Dart 3.13.3，候选包要求 `>=3.47.0` 的都满足
2. **传递依赖里的原生插件** —— 才是真正会翻车的地方，需逐包看 `dependencies`

## 复查触发条件

- `g1455` 再发 breaking（0.x 阶段 minor 递增即 breaking），升级前先读 changelog 的
  「Breaking changes」段，并 grep 一遍 `Glass*` 调用点有没有读回属性
- 真要做 Windows 原生感设置页 → 重新评估 `fluent_ui`
- 现有三个库出现弃用或维护停滞 → 重新评估替代方案

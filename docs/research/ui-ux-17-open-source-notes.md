# UI/UX 17 个开源项目清单 学习笔记

> 抓取整理于 2026-12-01。原帖为阿拉伯语推文（[@cnemalek](https://x.com/cnemalek/status/2127125683528741253)，2026-11-29），
> 主题「17 个开源项目 = 一个完整的免费 UI/UX 工作室，可能不再需要 Figma」。
>
> 目的：判断这些项目对本项目（Flutter Windows 客户端）有没有可迁移的东西，
> 以及**哪些其实已经做过了** —— 免得下次又从头评估一遍。
>
> 相关：[design-tokens.md](../design-tokens.md)（令牌手册）、[ui-polish.md](../ui-polish.md)（打磨验收）、
> [design-inspiration-sites-notes.md](design-inspiration-sites-notes.md)（灵感站）。

## 结论先说

**17 个全是 Web/React 生态，没有一个能作为依赖直接装进本项目。**
清单覆盖的维度里，绝大多数本项目已经有更严格的实现在位 —— 尤其「令牌层 + 守卫测试」这套，
比清单里任何一项都严。真正还有增量的只有 3 条，见文末「缺口」。

判断方法：不看它们各自「是什么」，只看**它们解决了哪个问题**，再问本项目那个问题解决没有。

## 逐项对照

| # | 项目 | 它解决的问题 | 本项目对应物 | 结论 |
| --- | --- | --- | --- | --- |
| 1 | UI UX Pro Max | 生成整套设计系统 | 本机已装 `ui-ux-pro-max` skill（79 风格 / 192 配色 / 74 字体配对 / 119 条 UX 准则） | 可用作**设计决策参考**，不引代码 |
| 2 | Penpot | 开源的 Figma 替代 | 无多人设计协作需求 | 不需要 |
| 3 | shadcn/ui | 组件源码复制进项目而非装依赖 | 组件本来就在 `lib/src/features/shared/` | 已在做 |
| 4 | Radix UI | 无障碍交互原语 | Material 3 自带 | 已在做 |
| 5 | Tailwind CSS | 原子类收敛样式 | `AppRadius` / `AppMotion` / `AppSpacing` 令牌层 | 已在做，且有守卫测试 |
| 6 | Lucide | 统一图标风格 | `material_symbols_icons` + `emoji_icon_guard_test` | 已在做 |
| 7 | Motion | JS 动效库（spring 曲线） | `lib/src/core/app_motion.dart` | 已在做 |
| 8 | Magic UI | 视觉特效组件 | `bouncy_toggle_icon` / `staggered_entrance` / `rolling_number` / `press_scale` 等自定义件 | 已在做 |
| 9 | Floating UI | 浮层定位与碰撞翻转 | `MenuAnchor` / `Overlay` 自带 | 不需要 |
| 10 | cmdk | 可搜索的命令面板 | **无** | 有增量，见缺口 3 |
| 11 | Sonner | 精致的 toast | `app_toast.dart`，但另有 111 处 `ScaffoldMessenger` | 有债务，见缺口 2 |
| 12 | Embla Carousel | 可拖拽的轮播 | `flutter_staggered_grid_view` + 各页横向列表 | 无场景 |
| 13 | dnd-kit | 拖拽排序 | `Reorderable` 已用于 `home_categories_page` / `site_groups_page` | 已在做 |
| 14 | Recharts | 图表 | 无统计/数据面板页 | 没场景 |
| 15 | Storybook | 组件隔离预览 | 100 个 widget test 承担回归 | 不需要 |
| 16 | axe-core | 无障碍问题审计 | **零个 a11y 测试** | 有增量，见缺口 1 |
| 17 | Playwright | 跨浏览器 E2E | 无 `integration_test` | 不建议，见下 |

## 三条缺口（按风险 / 收益排序）

### 1. 无障碍守卫测试（对应 axe-core）—— 首选

现状：全仓 12 个文件共 16 处 `Semantics`，但 100 个测试文件里零个无障碍断言。
Flutter 自带 `meetsGuideline(...)`：`textContrastGuideline` / `androidTapTargetGuideline` / `labeledTapTargetGuideline`。
做法：给首页、书架、设置三个高频页各挂一条守卫，写法照抄 `test/radius_token_guard_test.dart`，不新开范式。

为什么值得：这是本项目唯一「既有守卫测试传统、又完全空缺」的维度，成本低且可增量。

### 2. 提示双轨并存（对应 Sonner）

`lib/src/features/shared/app_toast.dart` 是屏幕中央、约 1.7 秒、`IgnorePointer` 不拦点击的浮层；
但 21 个文件里仍有 111 处原味 `ScaffoldMessenger.of(context).showSnackBar`。
两套入口 = 两套时长 / 位置 / 层级各自漂移，和 `app_surface_tokens.dart` 开头记的
「玻璃浓度表两份真相」是同一类问题。

处理方向：确立 `showAppToast` 为唯一入口逐页替换；SnackBar 只保留「需要动作按钮 / 需要用户确认」的场景，
并先在 `app_toast.dart` 里补一个带 action 的变体。

### 3. 命令面板（对应 cmdk）

现状：全仓 `SingleActivator` / `Shortcuts` / `Intent` **0 匹配**；键盘能力只有
`hotkey_manager` 的全局热键（`lib/src/core/global_hotkeys.dart`）与播放窗口的
`lib/src/core/player_hotkey_registry.dart`。

桌面应用 + 页面多 + 已有大量可跳转目标，Ctrl+K 面板（跳页 / 跳分组 / 跳设置项，模糊匹配）有真收益，
但属于新模块，不该混在「学习一下」里顺手做。

## 不采纳的理由（记下来省得再评估）

- **Playwright**：Flutter 桌面 E2E 要跑真窗口，成本远高于 100 个 widget test 已覆盖的路径；收益不如把现有测试跑稳。
- **Tailwind / shadcn / Radix**：它们解决的是「Web 上样式与交互原语太散」；本项目用令牌模块 + 守卫测试解决了同一个问题，
  而 Flutter 本来就有 Material 3 原语，再套一层没有对应物。
- **Storybook**：Flutter 侧对应 widgetbook，但现有 widget test 已承担「组件在什么状态下长什么样」的回归，再引一套是重复建设。
- **Embla / Recharts**：没有对应页面场景，等真有需求再谈。

## 复查触发条件

只有出现下列情况才值得再翻这份清单：

- UI 要迁到 Web / 混合渲染（flutter_web、Tauri 外壳等）
- 真要落 Ctrl+K 命令面板，需要抄 cmdk 的模糊匹配与排序权重
- 需要给非技术同事一份可视化设计预览（那时才看 Storybook / Penpot）

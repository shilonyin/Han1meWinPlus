# LeiBox 组件库评估笔记

> 抓取整理于 2026-12-06。来源：<https://leibox.pantoria.cn/>（LeiBox — UI inspiration and component collection）。
> 目的：判断这套组件库能不能装进本项目，以及**哪些思路值得借鉴** —— 免得下次又从头评估一遍。
>
> 相关：[ui-ux-17-open-source-notes.md](ui-ux-17-open-source-notes.md)（同类评估：17 个 Web UI 项目，结论同为不可直接装）、
> [design-tokens.md](../design-tokens.md)（令牌手册）、[design-inspiration-sites-notes.md](design-inspiration-sites-notes.md)（灵感站）。

## 结论先说

**装不进去。这是运行时层面的硬性不兼容，不是配置问题。**

LeiBox 是**纯 Web** 组件库：87 个组件全部提供 React/Vue/Svelte/Solid/Preact/Vanilla 六框架版本，
运行时是 DOM / SVG / Canvas 2D / WebGL。本项目是 Flutter（Impeller/Skia 自绘），
没有 DOM 可注入、没有 CSS 可写，两者不存在共同的地基。

**没有安装 LeiBox Skill，也没有引入任何代码。** 装 Skill 只会让 agent 在需要时去检索一个用不上的库。
本文档记录评估过程与可借鉴点。

## 它是什么

| 项 | 内容 |
| --- | --- |
| 定位 | 网页交互与动效组件收藏箱，每个条目保留原始来源与许可 |
| 规模 | 87 个组件（目录接口 `/ai/catalog.json`，`revision` 见接口） |
| 交付 | 六框架源码包，按组件 + 框架取，另有 Skill（`npx skills add`）与 MCP 文档 |
| 渲染器 | 25 个用 WebGL、9 个用 WebGPU，其余为 DOM/CSS/Canvas 2D |
| 许可 | 站方声明**仅供学习使用**；63 个可再分发源码，24 个不可（`canRedistributeSource: false`） |
| 安装来源 | 77 个站内可取（`leibox`），9 个要回上游，1 个只给 GitHub 链接 |

分类分布（`discovery.category`）：卡片 15、输入 12、导航 11、反馈 10、媒体 9、背景 7、Hero 7、
布局 5、文字 3、光标 3、协作 2、数据 1、文件 1、滚动 1。

## 为什么装不了

| | LeiBox | Han1meWinPlus |
| --- | --- | --- |
| 运行时 | 浏览器 DOM / CSS | Flutter 自绘 |
| 平台 | 网页 | Windows 桌面 + android / ios / macos / linux，**无 `web/` 目录** |
| 着色器 | 34 个组件依赖 WebGL / WebGPU | 零个 Flutter FragmentShader，`pubspec.yaml` 无 `shaders:` 段 |

### 源码形态（抽查最小的 `dot-status`）

一个「Dot 工作状态」组件的 vanilla 包有 4 个文件，其中 `DotStatusEngine.js` **单文件 279 万字符**
（绝大部分是内联 base64 图片资源）。`motion-runtime.ts` 的核心是 `createSurface()`：
往目标 DOM 节点注入 **Shadow DOM + CSS + `FontFace`**，再挂 `requestAnimationFrame` 循环。

这套机制在 Flutter 里没有对应物 —— Flutter 的 widget 树不是 DOM，样式不走 CSS，字体加载也不用 `FontFace`。
移植等于重写，而重写时能参考的只有交互思路，代码一行都用不上。

### 着色器能力缺口

`shaders/` 目录是空的。现有 `lib/src/core/shader_assets.dart` 与 `shader_service.dart`
处理的是 **mpv 播放器的 Anime4K 超分 GLSL**，与 UI 着色器无关，不是可复用的基础设施。

要让 LeiBox 那 34 个 WebGL/WebGPU 组件（粒子、折射、流体金属、字符雨）有落点，
得先在 Flutter 侧从零建 FragmentShader 能力 —— 那是独立的大工程，不该为了几个动效开这条路。

## 可借鉴的：思路，不是代码

本项目的令牌层 + 守卫测试（`AppRadius` / `AppMotion` / `AppSpacing`，11 个 guard test）
比 LeiBox 的任何一项都严，**不缺基础设施**。真正有增量的只在思路层面：

| LeiBox 组件 | 本项目现状 | 借鉴价值 |
| --- | --- | --- |
| `dot-status` 点阵状态指示 | 有 `account_skeleton.dart` 等骨架屏，无状态指示件 | **高** —— 9 种相位循环的小状态指示，纯 Flutter 可写，件小 |
| `ai-generating` 点阵加载 | 加载态散落 12 个文件，多为 `CircularProgressIndicator` | 中 —— 可统一成一个点阵加载件 |
| `border-beam` 流光描边 | 无 | 中 —— `CustomPainter` 沿圆角路径走光，现有 3 个 CustomPainter 可参照 |
| `fluid-tooltip` 流体气泡 | 18 处原生 `Tooltip` | 低 —— 桌面端 tooltip 存在感弱 |

移植任何一条都要满足本项目的既有约束：圆角走 `AppRadius` 分档、时长走 `AppMotion` 语义名、
新增字面量要动 guard test 的额度表（见 [design-tokens.md](../design-tokens.md)）。

## 不采纳的理由（记下来省得再评估）

- **装 Skill / 引依赖**：Web 组件库对 Flutter 项目没有可执行部分，只增加检索噪音。
- **复制源码进仓库**：DOM/CSS/Canvas 代码在 Flutter 里跑不起来，属于死代码。
- **34 个 WebGL/WebGPU 组件**：前置条件是新建 FragmentShader 基础设施，成本与收益不成比例。
- **直接复用 LeiBox 的内联资源**（如 `dot-status` 的 emoji 图集）：站方明确未取得单独授权，不可再分发。

## 复查触发条件

只有出现下列情况才值得再翻这份清单：

- UI 要迁到 Web / 混合渲染（flutter_web、Tauri 外壳等）—— 那时 LeiBox 的六框架源码才有直接价值
- 项目决定建 Flutter FragmentShader 能力，那 34 个着色器组件可作为效果清单
- 需要给非技术同事一份可视化动效参考（LeiBox 的真实演示页可当素材库，但注意许可）

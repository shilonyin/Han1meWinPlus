# Copilot 指令

## 语言

- 始终使用简体中文输出，包括思考过程（thinking / reasoning）、解释、总结和计划。
- 代码、命令、标识符、文件路径、日志和报错原文保持原样，不翻译。

## 提交信息

只写**改了什么**，概括即可，不要把排查过程、推理链条、验证步骤、对照实验数据写进去。

```
类型(范围): 一句话说明

补充说明改动的要点，几行即可。
```

- 类型用 `修复` / `功能` / `文档` / `重构` / `构建` / `测试` 等
- 过程性的内容留在 issue、PR 描述或代码注释里，不放进提交信息
- 篇幅控制在几行；确实需要交代背景时，指向对应文件或 issue，不复述

## 提交前本地代码审查（强制）

每次提交（commit）之前，**默认先跑一遍本地审查，确认没问题再提交/推送**。
这条规则同时写在根 `AGENTS.md`。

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
这条规则同时写在根 `AGENTS.md`。

- **先查实时运行日志**：读取最新 `%APPDATA%\han1me_win_plus\logs\app.log`（UTF-8），排查新增 `WARN` / `ERROR` 与 `帧统计` 超预算尖峰，定位被静默吞掉的底层报错或高频重试告警。
- **双线深度代码审计**：围绕本次发版区间（上一 tag 至 `HEAD`）涉及的模块及关键链路，做有代码实证的深度排查（可并行派发只读审计子智能体）：
  1. **播放器与 mpv 底层**：核对 `native.command` / `setProperty` 参数个数与 libmpv 规范、热池复用与切源状态清理、渲染后端与着色器竞态、`Timer` / `StreamSubscription` 释放；
  2. **网络、缓存、漫画与并发安全**：核对代理/DoH/Rust ECH 并发与 FFI 指针释放、连接竞速超时销毁、图片与下载负缓存/超时、全仓 `Completer` 重复完成、`await` 后 `mounted` / `WidgetRef` 存活与懒初始化失败自愈。
- **先治本再发版**：对确认的 P0/P1 真实 Bug 必须先修复、补齐回归测试并通过 `flutter analyze --no-pub`、全仓 `flutter test --no-pub` 与本地 OCR 审查，再升级版本号、打 tag 推送发布；若确认无新增高危风险，汇报排查结论后继续发版。

## UI 令牌

- 圆角取 `AppRadius`、动效取 `AppMotion`、颜色按「基准面 vs 跟随主题」分（见 [docs/design-tokens.md](docs/design-tokens.md)）。
- 不要新写 `BorderRadius.circular(<数字>)` 或 `Duration(milliseconds: …)`，守卫测试会拦。
- 注释解释 why，不写过程流水账；规范见 [docs/comment-style.md](docs/comment-style.md)。

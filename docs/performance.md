# 性能与渲染

这份文档记录**已经踩过的性能坑**和**排查顺序**，避免同类问题重复发生。
新遇到「卡顿 / 不跟手 / 最大化才卡」时，按第二、三节的顺序查，不要从改组件开始猜。

## 一、必读：Windows 渲染后端（Impeller vs Skia）

### 症状

- **只有窗口最大化时**滚动卡，普通窗口尺寸完全正常；
- 帧日志里 `build` 只有 3–8ms，但 `raster` 是 40–160ms；
- 滚动手感本身没问题（跟手比 1.00、首帧迟滞 0ms），是掉帧不是「黏」。

### 根因

Flutter 3.35 起 Windows **默认启用 Impeller**。Impeller 在 Windows 上**不做 raster cache**
（不缓存图层位图），每一帧都从零光栅化整个可见区域。窗口模式约 2.1M 像素、GPU 有余量；
最大化后约 8.1M 像素，成本近似正比于面积，直接超预算。**不是硬件极限，是后端选择问题。**

### 判定（三步，全部可从帧日志看出）

1. `帧统计 ... | build最慢=Xms raster最慢=Yms` —— 若 `Y >> X`，瓶颈在 GPU 光栅化，不在 Dart；
2. `图层缓存=0.0MB` **全程恒为 0** —— Skia 会缓存图层位图，恒 0 说明没有 raster cache，即 Impeller；
3. 成本随窗口面积近似线性增长（本机实测：2.1M 像素 p95 15ms / 8.1M 像素 p95 50–155ms）。

### 决定

`windows/runner/main.cpp` 里显式关闭 Impeller，走 Skia：

```cpp
project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);
```

本机实测（同一台机器、同一组最大化拖拽手势）：

| 后端 | p95 | raster 最慢 | 超预算的帧窗口 |
|---|---|---|---|
| Impeller（Flutter 默认） | 50–155ms | 40–160ms | 每轮 5–9 个 |
| **Skia（当前）** | 不再触发阈值 | — | **0** |

### 复查信号（升级 Flutter 后必看）

- `test/render_backend_guard_test.dart` 会检查 `main.cpp` 仍写着 `ImpellerSwitch::Disabled`；
  升级时若被模板覆盖，这条测试会失败。
- 想对比两个后端：把 `Disabled` 改成 `Enabled` 重新构建即可；
- 如果将来 Impeller 在 Windows 支持了 raster cache，可以重新评估是否切回。

## 二、排查顺序：滚动卡顿

按顺序走，先看数据再动代码：

1. **看帧日志** `raster最慢` vs `build最慢`：
   - `raster` 大 → GPU 侧：后端（第一节）、离屏层、绘制面积；
   - `build` 大 → widget 树：列表结构、一次性构建、重复 setState。
2. **是否只有最大化卡** → 与面积相关 → 先怀疑渲染后端 / raster cache（第一节）。
3. **列表结构**：整页是否塞进**一个** `SliverToBoxAdapter`（视口裁不掉任何东西，整页每帧重绘）。
   正确做法：每个横排 / 区块各自一个 sliver。
4. **`shrinkWrap: true` 的滚动组件**：会一次性布局全部子项。大列表应改 `SliverGrid` /
   `ListView.builder`。**注意**：bottom sheet 里的 `shrinkWrap` 是合理用法，不要动。
5. **离屏层**：`ShaderMask` / `BackdropFilter` / `ImageFilter.blur` / `Opacity` /
   `AnimatedSwitcher` 包整块 —— 滚动路径上出现这些，基本等于每帧多一次全屏合成。
6. **大图**：`fadeInDuration` 非零（全宽大图淡入 = 每帧离屏）、未限定 `memCacheWidth`。
7. **滚动时被抢 GPU**：人脸检测（`FaceFocusService`）、悬停预览播放器（`HoverPreview`）。
   两者都应在滚动中让路。
8. **跟手比 / 首帧迟滞**：`CustomScrollView` 的 `dragStartBehavior` 应为 `down`
   （`ScrollTuning.dragStartBehavior`），默认 `start` 会吃掉每次起手的前几像素。

## 三、调试开关与观测

| 环境变量 | 作用 |
|---|---|
| `HAN1ME_SCROLL_PROBE=1` | 滚动探针：`[scroll] start/end`，含跟手比、首帧迟滞、惯性帧 |
| `HAN1ME_SCROLL_FIX=0` | 关闭 `dragStartBehavior` 修正（用于对照） |
| `HAN1ME_HOME_PROBE=1` | 首页数据变化后遍历渲染树统计对象数；默认关闭，避免正常使用时的整树遍历 |
| `HAN1ME_DISABLE_FACE=1` | 关闭人脸取景（隔离它是否抢 GPU） |
| `HAN1ME_NO_HOVER=1` | 关闭悬停预览播放器 |

`FrameMonitor` 每 2 秒输出一行：`帧统计 N帧 | p50 p95 p99 最慢 | 超16.7ms n帧 超24ms n帧 | build最慢 raster最慢`。
**只有确实超预算才输出**——没有输出意味着这段时间没掉帧。

## 四、已修项（同类问题再出现时先对照）

这一节原本逐条列出 13 项优化。**它们全部在源码的 doc 注释里有完整解释，其中 8 项
另有守卫测试** —— 文档再列一份目录等于让两处都漂移（实测已漂移过：`gutterFor(1280)`
文档写 24 实际 32、`accelerate`/`decelerate` 令牌根本不存在）。现在只留索引：

| 优化 | 解释在哪 | 守卫 |
| --- | --- | --- |
| Windows 渲染后端 Impeller → Skia | `windows/runner/main.cpp` | `render_backend_guard_test` |
| 圆角 / 动效 / 间距走令牌 | `app_radius.dart` / `app_motion.dart` | `radius_` `motion_` `spacing_scale_guard_test` |
| 图标只用 `Symbols.*_rounded` | `AGENTS.md` | `symbols_variant_guard_test` |
| 解码宽度统一 `DecodeSize` | `decode_size.dart` 文件头 | `decode_size_test` |
| 图片缓存上限按场景切换 | `image_cache_budget.dart` | `image_cache_budget_test` |
| 首页骨架屏 | `home_skeleton.dart` | `home_skeleton_test` |
| 封面存在性判断记忆化 | `cache_cards.dart` 的 `_existsCached` | `cover_exists_cache_test` |
| 内置中文字体整体移除（20MB → 0） | 本节第五项「不要做的优化」 | — |
| HTML 解析下沉 `Isolate.run` | `han1me_api.dart` 的 `_parseHome` 注释 | — |
| 滚动让路（人脸 / 悬停预览） | `face_focus_service.dart` / `hover_preview.dart` | — |
| 首页双排横滑按视口懒构建 | `explore_page.dart` 的「两排必须懒构建」注释 | `home_rail_lazy_test` |
| 首页分区补齐按内容跳过重建 | `explore_page.dart` 的 `_MemoizedSectionRail` | `home_rail_lazy_test` |
| 列表缓存独立落盘并按帧合并 | `feed_cache_store.dart` / `_scheduleCacheWrite` | `feed_cache_store_test` |
| 卡片元数据缓存后台合并写盘 | `video_meta_cache.dart` | `video_meta_cache_test` |
| 网络请求按优先级调度 | `request_priority.dart` / `webview_page_fetcher.dart` | `request_priority_queue_test` |
| 阅读首页共用一次推荐请求，分区首批先显示，封面按行加载 | `comic_pages.dart` / `reading_page.dart` / `venerax_source_loader.dart` | `reading_performance_test` |
| 漫画阅读按需解压当前页和预读页 | `comic_archive.dart` | `comic_archive_test` |
| 播放进度按周期写盘并在暂停/退出时保存 | `video_player_panel.dart` / `video_player_shutdown.dart` | `play_window_entry_test` |
| 日志同轮批量 append | `app_logger.dart` 的 `_writeLines` | `app_logger_test` |

**排查时按这张表找到对应的源码注释**，那里有「为什么这么改」和实测数据；
这张表只负责告诉你「有没有做过」。

### 阅读分区切换

主窗口首帧后预读本地源目录和上次选用的源。普通源只提取名称、标识和版本，首次实际使用时
才初始化该源。同一源的列表、分区和详情共用初始化请求。动态声明的源仍走脚本解析。
鼠标在「阅读」上停留 150ms 后预取当前源的推荐、分类和首排封面。

推荐与 Hero 共用首屏。10 分钟内的列表快照直接复用，过期快照先显示，后台更新供下次使用，
不会替换正在浏览的内容。手动刷新可立即更新，换源后丢弃过期回包。冷启动无快照时，
先显示第一个有内容的分区，聚合完成后再写盘。

网格按可见行构建，滑到距末尾约七成视口时继续接页。按漫画 ID 去重，空页、整页重复或到达源声明的
末页即停止。续页失败保留已有内容，底部提供重试。最近 8 个分区保留各自的首屏、追加内容和页码，
切换回来后直接从下一页继续。手动刷新重置当前分区，切源清除全部分区。书库与阅读历史始终使用本地记录。

`test/reading_performance_test.dart` 使用受控响应检查缓存、切源、列表追加和弱网恢复。
在 Windows 上将 Release 构建目录加入当前进程的 PATH 后，可用
`flutter test --no-pub tools/benchmarks/reading_source_test.dart` 检查 QuickJS 的按需加载与分页。
这两个测试均不访问漫画网站。

### 漫画翻页留白

仿真翻页会提前抓取相邻页。页边和双页末尾的空白半页都要把阅读底色绘制进快照，
异步图片解码或裁边完成后调用 `markPageDirty`，双页使用跨页索引。只有纵向连续滚动的占位图
可以使用上一张图做模糊底。单页折角保留阴影，关闭纸背透印以免旧页在边缘短暂出现。

`test/comic_flip_snapshot_test.dart` 用延迟解码的红绿测试页检查单页和双页的黑边、等待状态与往返翻页。

### 首页写盘基准

运行 `flutter test --no-pub -r expanded tools/benchmarks/home_cache_test.dart`。用 12 个分区同帧补齐的固定数据，对比逐次写入偏好文件和帧末合并写入列表缓存。首次本机测量由 12 次、575,928 字节降至 1 次、53,925 字节。耗时会随磁盘负载变化，界面帧率需在 Windows 实机另测。

首页日志的「更新至帧末」包含等待调度的时间。查看纯构建和光栅耗时可用帧统计中的 `build` 和 `raster`。

### `Isolate.run` 的两个坑（踩过一次）

**别把 `Isolate.run` 的闭包写在 `async` 方法的 `await` 之后** —— Dart 打包的是整个
异步上下文（实测堆栈 `Context num_variables: 5`），闭包参数经 Riverpod provider 链
持有 `Future` 时抛 `Illegal argument in isolate message: object is unsendable`，
首页数据整个拿不回来。修法是抽成独立的**同步**方法。

**`dom.Document` 发不过 isolate 边界** —— 要把「解析 + 提取」整体下沉成顶层函数，
返回 `Map` 与原始类型；入口只拿 HTML 文本。

完整说明见 `lib/src/data/remote/han1me_api.dart` 的 `_parseHome` 上方注释。

## 五、不要做的「优化」

- 给每个小卡片加 `RepaintBoundary`：层太多，反而更慢（要加就加在一整块静态区域上，如 Hero）；
- 把 bottom sheet 里的 `shrinkWrap` 改掉：那里必须按内容自适应高度；
- 为了省一帧把页面转场时长改大：只会把过渡放慢，不会更顺；
- **调小 `demuxer-readahead-secs=60`**：它不是「缓冲太多」的疏忽 —— `dbfaa97` 加大预读是为了进度条能显示已缓冲区间并抗网络抖动；画面卡死看门狗的判据（`shouldCountAsStalled`）也建立在「缓冲领先几十秒」这个行为上（`b36f490`），改了会让看门狗失效。要动得先重做那 13 个用例；
- **为了减体积去裁剪 / 子集化内置字体**：HarmonyOS Sans 的许可证禁止修改字体文件（含实例化、子集化），裁了就是终止授权。要减体积只能整体移除或改成按需下载。

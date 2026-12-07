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
| `HAN1ME_DISABLE_FACE=1` | 关闭人脸取景（隔离它是否抢 GPU） |
| `HAN1ME_NO_HOVER=1` | 关闭悬停预览播放器 |

`FrameMonitor` 每 2 秒输出一行：`帧统计 N帧 | p50 p95 p99 最慢 | 超16.7ms n帧 超24ms n帧 | build最慢 raster最慢`。
**只有确实超预算才输出**——没有输出意味着这段时间没掉帧。

## 四、已修项（同类问题再出现时先对照）

- **Windows 渲染后端**：Impeller → Skia（`windows/runner/main.cpp`）；
- **首页整页单 sliver** → 拆成真 sliver 列表（`explore_page.dart`）；
- **Hero 背景**：取消全宽大图淡入、`ShaderMask` 羽化改同色渐变、整块 `RepaintBoundary`；
- **轮播横幅**：取消大图淡入；
- **本地媒体列表**：`ListView(children:)` 全量展开 → `ListView.builder`；
- **滚动预加载范围**：`ScrollCacheExtent` 600 → 1200（最大化视口高约 1400 逻辑像素，600 不到半屏）；
- **拖拽起手**：`dragStartBehavior: down`，并统计里区分拖拽/惯性位移（跟手比只看拖拽段）；
- **解码**：卡片统一 `DecodeSize`，不按原图解码；
- **滚动让路**：人脸检测与悬停预览在滚动中暂停；
- **HTML 解析阻塞 UI 线程** → 首页与详情页的解析 + 字段提取整体下沉进 `Isolate.run`（`han1me_api.dart` 的 `_runParseHome` / `_runParseVideo`）。`build最慢` 实测 1200ms → 45ms。`dom.Document` 跨不了 isolate 边界，所以下沉的是「解析 + 提取」而不只是 `parse()`，只把 `Map` 与原始类型传回来；
- **内置中文字体**：`HarmonyOS_Sans_SC.ttf`（20MB 可变字体）整体移除，界面改用系统默认字体（`Microsoft YaHei UI`）。它原本是包里最大的单一资源（Release 目录 116MB → 96MB，`flutter_assets/assets` 21MB → 916KB）。许可证只允许分发**未修改**的副本，子集化即终止授权 —— 想减体积只能整体移除，不能裁字库；
- **图片缓存上限**：进漫画阅读器时从 100MB 放大到 256MB、离开时恢复并逐出（`ImageCacheBudget`）。单页按 `_decodeWidth` 解码到 1920 宽，竖版约 20.6MB，默认预加载 7 页 = 144MB 已超默认上限；超了会 LRU 逐出正在显示的那一页，翻页时重解码；
- **首页加载态**：居中转圈 → 骨架屏（`HomeSkeleton`）。首屏实测 2.5 秒（网络占 2475ms，压不动），原来这期间是一篇空白。

## 四点五、`Isolate.run` 的两个坑（踩过一次）

把重活挪出 UI isolate 时，这两个坑都真实发生过，写下来免得重踩。

**一、`Isolate.run` 的闭包不能写在 `async` 方法的 `await` 之后。**

`Isolate.run` 会把闭包连同它的捕获环境一起发给新 isolate。闭包若是在 `async` 方法里（`await` 之后）创建的，Dart 打包的是**整个异步上下文** —— 实测堆栈里是 `Context num_variables: 5`，里面躺着 `onSectionFilled` 这类闭包参数，它经 Riverpod 的 provider 链间接持有 `Future`，于是抛：

```
Illegal argument in isolate message: object is unsendable - _Future
```

现象是首页数据整个拿不回来，日志里一条未捕获异常。修法是把 `Isolate.run` 抽成独立的**同步**方法（`_runParseHome`），闭包只捕获自己的 String 参数。

**二、`dom.Document` 发不过 isolate 边界。**

所以不能只把 `html_parser.parse()` 挪出去 —— 跨 isolate 拿不到文档树，字段提取还是得在 UI isolate 上做。要把「解析 + 提取」整体下沉成顶层函数，返回 `Map` 与原始类型；入口只拿 HTML 文本。

`face_focus_service.dart` 里 `_detectJob` 那条注释（"必须是顶层函数"）说的是同一个约束，但它没提异步上下文这一层。

## 五、不要做的「优化」

- 给每个小卡片加 `RepaintBoundary`：层太多，反而更慢（要加就加在一整块静态区域上，如 Hero）；
- 把 bottom sheet 里的 `shrinkWrap` 改掉：那里必须按内容自适应高度；
- 为了省一帧把页面转场时长改大：只会把过渡放慢，不会更顺；
- **调小 `demuxer-readahead-secs=60`**：它不是「缓冲太多」的疏忽 —— `dbfaa97` 加大预读是为了进度条能显示已缓冲区间并抗网络抖动；画面卡死看门狗的判据（`shouldCountAsStalled`）也建立在「缓冲领先几十秒」这个行为上（`b36f490`），改了会让看门狗失效。要动得先重做那 13 个用例；
- **为了减体积去裁剪 / 子集化内置字体**：HarmonyOS Sans 的许可证禁止修改字体文件（含实例化、子集化），裁了就是终止授权。要减体积只能整体移除或改成按需下载。

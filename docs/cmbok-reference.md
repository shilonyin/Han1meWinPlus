# Cmbok 技术速查

> 本文是把本机安装版 Cmbok（2.0.x，Windows）逆向拆解后的速查手册。
> **遇到 Cmbok 相关问题，先查这里，不要重新逆向。**
>
> 证据来源：`D:\Programs\Cmbok\data\app.so`（Flutter AOT，711 个 Dart 包路径）、
> `D:\Programs\Cmbok\data\flutter_assets`（shader / 资源 / 内置手册）、
> `C:\Users\<user>\Documents\cmbok.db`（33 张表）、`data\app.so` 字符串表。
>
> 标注 **【实证】** 的是直接读到的二进制/文件/表结构；**【推断】** 的是从命名与结构合理推断，未逐行验证。

## 解析边界（重要）

| 层级 | 状态 | 说明 |
| --- | --- | --- |
| **模块结构** | ✅ 已解析 | 711 个 Dart 文件**路径**全部提取，按目录归类 |
| **数据库** | ✅ 已解析 | 33 张表的全部字段与类型 |
| **依赖** | ✅ 已解析 | 21 个插件 DLL、第三方 Flutter 包 |
| **资源** | ✅ 已解析 | 3 个 shader、阅读背景图、内置手册全文 |
| **业务规则** | ✅ 部分 | 源配置 schema、手势、设置项（来自内置手册与字符串） |
| **函数体源码** | ❌ 未解析 | `app.so` 是 Flutter **AOT 快照**，Dart 已编译成机器码，**没有源码可读**；要恢复需 `blutter`/`darter` 类反编译器（成本高、结果不完整） |
| **关键第三方库** | ✅ 已拿到源码 | `real_page_flip` 是 **pub.dev 公开包**，源码 11,012 行已下载（见 §3.4） |

**结论**：结构层与依赖层已"从头到尾"梳理完；**代码层不可能靠 AOT 快照读全**。
但翻页这个最关键的模块，因为它是公开包，**拿到了完整源码和公开 API**，比反编译更可靠。

---

## 0. 一句话架构

Flutter（Android / iOS / Windows 三端）+ **Legado 式配置化书源/漫画源引擎（QuickJS 执行 JS 规则）**
+ SQLite 单一数据库（`cmbok.db`）+ 原生加速组件（WebView2 / ONNX / Real-CUGAN / libmpv）。
漫画与图书**共用一套书架、进度、阅读历程**，但阅读器分别实现。

---

## 1. 基本信息

| 项 | 值 |
| --- | --- |
| 安装目录 | `D:\Programs\Cmbok` 【实证】 |
| 主程序 | `cmbok_app.exe`（Flutter Windows，约 72KB，逻辑在 `data\app.so`）【实证】 |
| AOT 快照 | `data\app.so`，约 38.5MB，x86_64 ELF 【实证】 |
| 数据库 | `%USERPROFILE%\Documents\cmbok.db` 【实证】 |
| 用户数据 | `%USERPROFILE%\Documents\Cmbok` 【实证】 |
| 官网 | `https://bluemood.xiaomy.net/` 【实证】 |
| 开源协议 | MIT（官网声明）；源码仓库 `hlning/cmbok_app` 已 404，仅存 fork/镜像 【实证】 |
| 版本线索 | 官网下载页提到 v2.0.6；`app.so` 含 `2.1.x` 系列版本串 【推断】 |

### 官方地址现状（2026-11 实测）

| 地址 | 状态 |
| --- | --- |
| `github.com/hlning/cmbok_app` | 404（官方 Flutter App 主仓库） |
| `github.com/hlning/cmbok` | 404（Python 漫画源后端） |
| `github.com/kmmao/cmbok` | 200（fork） |
| `github.com/lover520f/cmbok_app-2026` | 200（安卓 fork） |
| `yuhao0979/cmbok-sources` / `Rino0821/cmbok-comic` / `Venus521/book-comic-sources` | 漫画源/书源仓库 |
| `git.hiwiki.org/zh-CN/repo/hlning/cmbok_app` | 301 → 「已下架仓库」 |

---

## 2. 技术栈全景

### 2.1 Flutter 插件（从安装目录 DLL 反推）【实证】

| 插件 DLL | 用途 |
| --- | --- |
| `flutter_inappwebview_windows_plugin.dll` | WebView2 内核，用于过 Cloudflare / 登录 / 网页源 |
| `quickjs_engine_plugin.dll` + `quickjs_c_bridge_plugin.dll` | **QuickJS 引擎，执行书源 JS 规则**（核心） |
| `flutter_onnxruntime_plugin.dll` + `onnxruntime.dll` | ONNX 推理（AI 超分/人脸/OCR 类） |
| `realcugan-ncnn-vulkan.exe` | **Real-CUGAN 超分**，独立进程调用 GPU |
| `flutter_tts_plugin.dll` + `audioplayers_windows_plugin.dll` | TTS 朗读与音频播放 |
| `flutter_secure_storage_windows_plugin.dll` | 密钥/凭证安全存储 |
| `gal_plugin.dll` | 保存图片到相册 |
| `file_selector_windows_plugin.dll` / `share_plus_plugin.dll` / `url_launcher_windows_plugin.dll` | 文件选择 / 分享 / 外链 |
| `screen_brightness_windows_plugin.dll` | **阅读器亮度调节**（真实修改屏幕亮度） |
| `screen_retriever_windows_plugin.dll` / `window_manager_plugin.dll` | 窗口与屏幕信息 |
| `flutter_local_notifications_windows.dll` / `local_notifier_plugin.dll` | 新章节提醒等本地通知 |
| `hotkey_manager_windows_plugin.dll` | 全局快捷键 |
| `battery_plus_plugin.dll` / `connectivity_plus_plugin.dll` / `permission_handler_windows_plugin.dll` | 电量 / 网络 / 权限 |
| `bonsoir_windows_plugin.dll` | **局域网传书**（mDNS/DNS-SD） |
| `flutter_timezone_plugin.dll` | 时区（番茄钟/提醒） |
| `dartjni.dll` / `cnativeapi.dll` | JNI / 原生 API 桥 |

### 2.2 阅读器用到的 shader【实证】

`data\flutter_assets\shaders`：

| 文件 | 大小 | 用途 |
| --- | --- | --- |
| `page_curl.frag` | 34,312 B | **仿真书页卷曲**（SPIR-V，`GLSL.std.450`） |
| `ink_sparkle.frag` | 21,320 B | 墨水/粒子特效（翻页或主题动效） |
| `stretch_effect.frag` | 17,368 B | 拉伸回弹（下拉/越界） |

> 都是**编译后的 SPIR-V**（首字节 `IPLR`），不是 GLSL 源码，无法直接读取参数；
> 只能确认走 Flutter 的 `FragmentProgram`。

### 2.3 第三方 Flutter 包（从包路径反推）【实证】

| 包 | 用途 |
| --- | --- |
| `real_page_flip`（31 个模块） | **仿真翻页主力**：纸张物理、Clipper、Painter、Shading、触感 |
| `page_flip` | 另一套翻页效果（flip_effect / builders） |
| `cached_network_image` / `flutter_cache_manager` | 图片缓存 |
| `image` | 图片处理（含 `flip.dart`） |

---

## 3. 源码模块地图（711 个 `package:cmbok_app/*.dart`）【实证】

### 3.1 按顶层目录

| 目录 | 文件数 | 职责 |
| --- | --- | --- |
| `widgets/` | **270** | 所有 UI 组件（含 bookshelf 32、ai 15、guide 12、reader 5、glass 4、pet 4、comic 2、notes 1） |
| `services/` | **185** | 业务服务（含 ai 14、proxy 7、comic 1、ai_sr 3） |
| `pages/` | **79** | 页面级 Widget |
| `book_source/` | **49** | 书源引擎（engine 29、web_book 13） |
| `source/` | **34** | 源定义 / 解析 / 站点适配 |
| `database/` | **33** | SQLite 存取层（一表一 store） |
| `models/` | **33** | 数据模型 |
| `utils/` | 20 | 工具（含 `reader_exit_gesture` 等） |
| `theme/` | 4 | `jelly_palette` / `jelly_theme` / `smooth_page_transitions_builder` / `theme_background_painters` |
| `controllers/` | 3 | 书源探索页控制器 |

### 3.2 阅读器页面拆分（**核心**）

`pages/book_reader_page*.dart` 共 **12 个**，用 Dart 的 `part` 或扩展方法拆分【实证】：

| 文件 | 职责【推断，按命名与拆分粒度】 |
| --- | --- |
| `book_reader_page.dart` | 主壳：状态、生命周期、组合下面各块 |
| `book_reader_page_pagination.dart` | 分页计算（按字号/行高/屏幕切页） |
| `book_reader_page_rendering.dart` | 页面渲染 |
| `book_reader_page_components.dart` | 共用小部件 |
| `book_reader_page_toc.dart` | 目录/章节列表 |
| `book_reader_page_typo.dart` | 排版设置（字号、行距、字体、边距） |
| `book_reader_page_notes.dart` | 笔记/划线/书签 |
| `book_reader_page_note_paint.dart` | 笔记的**手绘/涂鸦**渲染 |
| `book_reader_page_tts.dart` | 听书（TTS 播放控制） |
| `book_reader_page_ai.dart` | 阅读页 AI（问书、总结） |
| `book_reader_page_source_manage.dart` | 书源切换/管理 |
| `book_reader_page_online_refresh.dart` | 在线章节刷新 |

### 3.3 阅读器专用组件 `widgets/reader/`（5 个）【实证】

| 文件 | 作用 |
| --- | --- |
| `double_spread_page_flip_widget.dart` | **双页并排 + 翻页**（双页模式的翻页实现） |
| `book_reader_double_hud.dart` | 图书双页 HUD |
| `manga_reader_double_hud.dart` | **漫画双页 HUD**（左右页各自页码/进度） |
| `reader_justified_page_layout.dart` | 两端对齐排版（图书） |
| `rich_book_native_reader_view.dart` | 富文本原生渲染视图 |

另有 `widgets/book_sim_flip_shared.dart`、`book_sim_flip_single.dart`：**仿真翻页的共享/单页封装**。

### 3.4 翻页引擎 `real_page_flip`——**pub.dev 公开包，可直接依赖**

> **这是最重要的发现。** Cmbok 的仿真翻页不是自研，而是依赖公开包
> [`real_page_flip`](https://pub.dev/packages/real_page_flip) 3.2.3（MIT，仓库
> `ChaPDCha/flutter_real_page_flip`）。我们**可以直接加依赖**，效果与 Cmbok 同源。

**公开 API**（`PageFlipWidget`）【实证，来自源码】：

```dart
PageFlipWidget({
  required Widget Function(BuildContext, int) itemBuilder,
  required int itemCount,
  PageFlipController? controller,
  Object? contentRevision,
  PageFlipConfig config = PageFlipConfig.defaultSettings,
  int initialIndex = 0,
  bool isDoubleSpread = false,                     // ← 双页
  PageFlipReadingDirection readingDirection = PageFlipReadingDirection.ltr, // ← 右左/左右
  ValueChanged<int>? onPageFlipped,
  VoidCallback? onFlipStart,
  VoidCallback? onFlipEnd,
  ValueChanged<int>? onPageChanged,
  ...
})
```

**`PageFlipConfig` 主要参数**【实证】：

| 参数 | 默认 | 作用 |
| --- | --- | --- |
| `duration` | 450ms | 翻页动画时长 |
| `cutoffForward` / `cutoffPrevious` | 0.4 / 0.4 | 松手后判定"翻过去/弹回"的进度阈值 |
| `isRightSwipe` | false | 反向滑动 |
| `enableSwipe` / `sensitivity` | true / 0.5 | 滑动开关与灵敏度 |
| `edgeTapWidthRatio` | 0.1 | 边缘点击翻页区宽度比例 |
| `skipTapAnimation` | true | 点击翻页是否跳过动画 |
| `respectReducedMotion` | true | 尊重系统"减少动画" |
| `enableKeyboardNavigation` / `enableWheelNavigation` | false | 键盘/滚轮翻页 |
| `enableHaptics` / `enableSound` | true / true | 触感 / 翻页声 |
| `paperOpacity` / `thinPaperStrength` | 1.0 / 0.15 | 纸张不透明度 / 薄纸感 |
| `doubleSpreadMidFoldBleed` | 0.15 | **双页中缝折叠渗出** |
| `singlePageBackContentOpacity` | 0.35 | 单页翻起后背面内容透明度 |
| `performanceProfile` | `medium` | 性能档（低端机可降） |
| `snapshotRefreshPolicy` | `always` | 快照刷新策略（决定内存占用） |
| `hapticTexturePreset` / `hapticQuality` / `hapticStrength` | standard / adaptive / medium | 纸张触感纹理与强度 |

**枚举**：`PageFlipSpreadMode`、`PageFlipReadingDirection`、`DevicePerformanceProfile`、
`PageFlipSnapshotRefreshPolicy`、`PaperTexturePreset`、`HapticQuality`、`HapticStrength`。

**包自带能力**（README 实证）：单页 + 双页 spread、纸张物理折叠、阴影、声音、触感、
暗色模式、6 平台（含 Windows）、**1500+ 测试、0 analyzer issues**。

**注意**：包里**没有** `page_curl.frag`——那个 shader 是 Cmbok 自己加的额外效果；
`real_page_flip` 本体是纯 Canvas 绘制，不依赖 shader 资产。

**内部实现（31 个模块）**【实证】：

| 子目录 | 模块 | 作用 |
| --- | --- | --- |
| `effects/` | `page_flip_engine`、`page_flip_painter`、`page_flip_clippers`、`page_flip_geometry`、`page_flip_path_builders`、`page_flip_shading`、`page_flip_texture_rects`、`page_flip_constants`、`page_flip_gesture` | 卷曲几何、裁剪 Path、光影、纹理矩形、手势 |
| `physics/` | `paper_physics`、`paper_physics_config`、`paper_physics_frame`、`paper_resistance_model`、`paper_texture_noise`、`stick_slip_controller`、`continuous_haptic_buffer` | **纸张物理**：阻力、粘滑、纹理噪声、连续触感 |
| `models/` | `page_flip_config`、`page_flip_effect_handler`、`paper_texture_preset`、`flip_layer_policy`、`haptic_quality`、`haptic_strength`、`advanced_haptic_engine`、`perceptual_haptic_gain` | 配置、纸张材质预设、触感强度 |
| `controllers/` | `page_flip_state_controller` | 翻页状态机 |
| `managers/` | `pre_render_manager` | **预渲染**（提前画好下一页，保证 60fps） |
| `widgets/` | `page_flip_widget`、`page_flip_gesture_layer`、`default_page_flip_effect_handler`、`edge_tap_feedback` | 对外 Widget、手势层、边缘点击反馈 |
| 其他 | `page_flip_layer_view` | 分层渲染视图 |

### 3.5 书源引擎 `book_source/`（49 个）【实证】

`book_source/engine/` 29 个，是 **Legado 规则的完整实现**：

| 模块 | 作用 |
| --- | --- |
| `analyze_by_jsonpath.dart` | JSONPath 规则求值 |
| `analyze_by_jsoup.dart` + `jsoup_single_rule.dart` | **Jsoup 式 CSS 选择器**（HTML 解析） |
| `analyze_by_xpath.dart` | XPath |
| `analyze_by_regex.dart` | 正则 |
| `analyze_rule.dart` / `rule_analyzer.dart` | 规则调度 |
| `analyze_url.dart` / `url_options.dart` | URL 构造与选项 |
| `js_bridge.dart` / `js_bridge_dispatch.dart` / `js_lib_loader.dart` / `js_preamble.dart` | **QuickJS 桥**：把 Java/JS 方法暴露给规则脚本 |
| `java_host_methods.dart` / `java_methods.dart` / `okhttp_host.dart` / `okhttp_host_isolate.dart` / `okhttp_host_pool.dart` | 模拟 Legado 的 Java/OkHttp 宿主机 API |
| `cookie_store.dart` / `source_session.dart` | Cookie / 会话 |
| `webview_ajax_bridge.dart` / `webview_host_client.dart` / `webview_host_server.dart` | **用 WebView 发 AJAX**（绕 CORS / 反爬） |
| `html_entities.dart` / `surrogate_sanitizer.dart` / `log_text.dart` / `net_utils.dart` / `sync_http_bridge.dart` | 工具 |

`book_source/web_book/` 13 个：网页书源的具体适配。

### 3.6 服务层（185 个）重点【实证】

| 模块 | 作用 |
| --- | --- |
| `services/comic_api.dart` | 漫画 API 聚合 |
| `services/comic_chapter_images_store.dart` | **章节图片缓存** |
| `services/comic_chapter_snapshot_service.dart` | **章节目录快照** |
| `services/comic_trim_store.dart`（`services/comic/`） | **裁白边缓存** |
| `services/native_trim.dart` | 原生裁边 |
| `services/trim_service.dart` / `trim_preset_service.dart` | 裁边服务与预设 |
| `services/manga_image_cache_service.dart` | 漫画图片缓存 |
| `services/manga_bookmark_service.dart` | 漫画书签 |
| `services/manga_pdf_writer.dart` / `manga_pdf_index.dart` | **导出 PDF** |
| `services/local_manga_service.dart` | 本地漫画导入 |
| `services/download_service.dart` / `book_download_service.dart` / `download_network_gate.dart` | 下载（含网络闸门） |
| `services/reader_brightness_service.dart` | 阅读亮度 |
| `services/reader_exit_trace.dart` | 阅读退出追踪（调试） |
| `services/book_tts_service.dart` / `book_tts_holder.dart` | 听书 |
| `services/bookshelf_service.dart` / `bookshelf_custom_deco_service.dart` | 书架与装饰 |
| `services/comic_book_detector.dart` | 判断条目是漫画还是图书 |
| `services/comic_login_service.dart` | 源站登录 |
| `services/comic_source_migrator.dart` | 源配置迁移 |
| `services/external_reader_source.dart` | 外部阅读器源 |
| `services/ai/*`（14 个） | AI 对话、上下文构建、TTS、动作 |
| `services/ai_sr/*`（3 个） | AI 超分：模型管理、缓存、队列 |

---

## 4. 数据层：`cmbok.db` 全表【实证】

### 4.1 书架与条目

| 表 | 关键字段 | 说明 |
| --- | --- | --- |
| `bookshelf` | id, name, sort_order, is_preset, hidden | 书架（默认 5 个） |
| `bookshelf_item` | bookshelf_id, item_id, type, meta, show_in_comic_tab, archived | 书架条目 |
| `bookshelf_folder` | bookshelf_id, type, name, item_ids | 书架分组 |
| `bookshelf_simulation_layout` | shelf_row, slot_order, stance, tilt_angle, stack_parent_id, deco_type | **3D 书架模拟摆放**（倾斜、堆叠、装饰） |
| `book_custom_info` | custom_title/author/cover, custom_spine_width/height/style/image | **自定义书脊**（3D 书架用） |
| `folder_custom_info` | custom_box_style, custom_box_color | 文件夹外观 |
| `favorite_item` | item_id, type, title, cover, json | 收藏 |
| `browse_history` | item_id, item_type, item_json | 浏览历史 |

### 4.2 阅读进度与状态

| 表 | 关键字段 | 说明 |
| --- | --- | --- |
| `reading_progress` | target_id, type, finished, json | **统一进度**（图书/漫画共用；json 存明细） |
| `reader_override` | item_id, item_type, config_json | **每本书独立阅读器配置** |
| `reader_bookmark` | target_id, type, json | 书签/划线/笔记锚点 |
| `book_note` | book_id, chapter, json | 笔记正文 |
| `tts_resume_point` | book_id, chapter_index, paragraph_index, char_offset | **听书续播点**（精确到字符） |
| `local_manga_progress` | id, chapter_index, image_index | 本地漫画进度 |

### 4.3 漫画

| 表 | 关键字段 | 说明 |
| --- | --- | --- |
| `manga_source` | seq, id, name, url, enabled, desktop_unsupported, json | **漫画源**（本机 15 个） |
| `comic_chapter_snapshot` | source_id, path_word, fetched_at, groups_json, detail_json | **章节目录快照**（离线可看） |
| `comic_download_task` | task_key, chapter_id, chapter_order, total_images, status, json | 漫画下载队列 |
| `comic_trim_cache` | image_key, crop_left/top/right/bottom | **裁白边结果缓存** |
| `local_manga` | id, title, path, cover_path, ext | 本地漫画库 |

### 4.4 图书

| 表 | 关键字段 | 说明 |
| --- | --- | --- |
| `book_source` | id, name, group_name, type, has_explore, has_login, has_review, explore_kinds, json | **书源** |
| `book_download_task` | book_id, status, source_key, json | 图书下载 |
| `book_page_cache` | book_id, cache_key, content_json | **图书分页缓存**（按内容哈希） |
| `txt_page_cache` | book_id, cache_key, chapter, page_count, json | TXT 分页缓存 |
| `txt_toc_cache` | book_id, fingerprint, encoding, entries_json | **TXT 目录识别**（按文件指纹+编码） |
| `network_book_snapshot` | book_id, source_key, book_url, snapshot_json | 网络书快照 |

### 4.5 源与网络

| 表 | 关键字段 | 说明 |
| --- | --- | --- |
| `source_cookie` | domain, cookie | 源站 Cookie |
| `source_session` | source_key, cookies_json, variable, login_header, values_json | **源会话/登录态** |
| `source_health_result` | status, stage, message, need_proxy, has_review, elapsed_ms, worker_ms | **源健康检查**（含耗时） |
| `explore_kinds_cache` | source_key, explore_url, kinds_json | 发现页分类缓存 |
| `explore_info_state` | source_key, values_json | 发现页筛选状态 |

### 4.6 AI 与其它

| 表 | 说明 |
| --- | --- |
| `ai_chat_message` | AI 对话历史（按 book_id + session_id） |
| `ai_favorite_item` | AI 问答收藏（含 tags） |
| `webdav_imported_item` | WebDAV 导入记录 |
| `app_meta` | 迁移标记与全局键值（如 `manga_source_key_id`） |

---

## 5. 设置系统

### 5.1 阅读设置弹窗（4 个 Tab）【实证 + 截图】

| Tab | 内容 |
| --- | --- |
| **阅读** | 阅读模式（右左 / 左右 / 消散 / 无动画 / 拼页）、预加载（1–10）、双页模式开关 |
| **操作** | 音量键翻页、点击区域、滑动翻页等 |
| **显示** | 背景、状态栏、亮度等 |
| **边距** | 页边距、页间距、裁白边 |

顶部还有：
- 「当前为全局设置，修改影响所有漫画」提示
- **「独立设置」开关** → 打开后写入 `reader_override.config_json`（只影响当前书）

### 5.2 `reader_override.config_json` 结构【推断，由字段名与实际存储值】

```json
{
  "mode": 0,
  "background": "black",
  "pageEffect": 0,
  "doubleSpread": true,
  "prefetchCount": 10,
  "fontSize": 18,
  "lineHeight": 1.6,
  "pagePadding": 16
}
```

> 本机实际存储里看到的是 `mode/background/pageEffect/doubleSpread/prefetchCount` 这几个键【实证】。

### 5.3 漫画源配置 `sources.json`【实证，来自随包《漫画源配置手册》】

结构：

```json
{ "version": 1, "sources": [ { "type": "config", "config": { ... } } ] }
```

| 类型 | 标识 | 能新增新站吗 |
| --- | --- | --- |
| **网页源** | `type: "config"` | ✅ 可以，纯 CSS 选择器配置 |
| 再漫画源 | `type:"api"` + `engine:"zaimanhua"` | ❌ 只能换域名 |
| 漫画人源 | `type:"api"` + `engine:"manhuaren"` | ❌ 只能换域名 |

网页源最小骨架：
```json
{
  "type": "config",
  "config": {
    "name": "我的漫画站",
    "url": "https://example.com/",
    "comic_name_dom": "...",
    "chapter_name_dom": "...",
    "chapter_link_dom": "...",
    "img_dom": "..."
  }
}
```

- 源 id 派生规则：`config` → `config:` + `name`；`api` → `config.id`
- `config.name` 必须全局唯一
- 手册位置：`data/flutter_assets/assets/config/漫画源配置手册.md`（31,865 字节，URL 编码文件名）

#### 源配置的真身：在数据库里，不在 app.so【实证】

`sources.json` 只是初始化时的默认值来源；**运行时每个源的实际配置存在
`manga_source.json` 字段**，可以直接从 `cmbok.db` 读出、也能导出/导入。

本机 15 个源【实证】：

| id | 名称 | 类型 | 备注 |
| --- | --- | --- | --- |
| `copymanga` | 拷贝漫画 | `api` / engine=copymanga | |
| `zaimanhua` | 再漫画 | `api` / engine=zaimanhua | |
| `manhuaren` | 漫画人 | `api` / engine=manhuaren | |
| `config:瓜子漫画` | 瓜子漫画 | `config` | |
| `config:顶漫画` | 顶漫画 | `config` | |
| `config:漫画160` | 漫画160 | `config` | |
| `config:来漫画` | 来漫画 | `config` | |
| `config:来漫画2` | 来漫画2 | `config` | |
| `config:包子漫画(国内)` | 包子漫画(国内) | `config` | |
| `config:漫画客` | 漫画客 | `config` | **needsMagic** |
| `config:动漫细说` | 动漫细说 | `config` | **needsMagic** |
| `config:MANGA` | MANGA | `config` | **needsMagic** |
| `config:怪兽漫画` | 怪兽漫画 | `config` | |
| `config:W漫画` | W漫画 | `config` | |
| `config:追更漫画` | 追更漫画 | `config` | json 7,969 字节，字段最全 |

`needsMagic` 标记的源需要额外处理（推测是 JS 注入/特殊反爬，未验证）【推断】。

#### 网页源（`type: config`）完整字段——以「追更漫画」为例【实证】

```jsonc
{
  "type": "config",
  "config": {
    "name": "追更漫画",
    "url": "https://www.zhuigeng.cc/",
    "icon": ".../favicon.ico",
    "use_frame": 1,                       // 是否在 iframe/WebView 里跑
    "categories": {                        // 发现页筛选：地区/题材
      "region": { "title": "地区", "options": [ {"value":"1","name":"国产漫画"}, ... ] }
    },
    "category_url": "/category/list/{region}",
    "category_list_dom": ".video-content-item",
    "category_cover_dom": ".video-img",
    "category_title_dom": ".video-name a",
    "category_url_dom": ".video-name a",
    "home": [ {"id":"guochan","title":"国产漫画","url":"/","listIndex":0}, ... ],
    "comic_cover_dom": ".block-fea.lazyload",
    "comic_name_dom": "h1.detail-info-title a",
    "comic_author_dom": ".detail-info-text > p.mb-0",
    "author_label": "作者",
    "comic_desc_dom": ".ewave-collapse-item > p.mb-0",
    "comic_tags_dom": ".detail-info-text ul.row li:first-child a",
    "chapter_link_dom": "ul.playlist li a",
    "chapter_name_dom": "ul.playlist li a",
    "chapter_url_pattern": "/chapter/",
    "img_decode_script": "// 从章节页响应文本提取 params 并解密出图片 URL 数组\nvar _m = result.match(...)"
  }
}
```

**最重要的字段是 `img_decode_script`**：一段 **JavaScript**，在 QuickJS 里执行，
负责从章节页 HTML/响应文本里**正则提取参数并解密出图片 URL 数组**。
这就是 Cmbok 必须内置 QuickJS 的原因——每个源都有自己的图片加密方式，
用脚本而不是编译进代码。

> 这也解释了为什么「配置化源」能免代码加新站：只要目标站的图片是明文 URL，
> 填一批 CSS 选择器即可；如果是加密的，再补一段 `img_decode_script`。

---

## 6. 阅读器交互与手势

### 6.1 点击分区【实证，来自截图与手册】

| 区域 | 行为 |
| --- | --- |
| 左 1/3 | 上一页 |
| 右 1/3 | 下一页 |
| 中间 1/3 | 显示/隐藏界面栏 |

### 6.2 隐藏手势（内置 `hidden_features_manual.epub`）【实证】

| 位置 | 操作 | 效果 |
| --- | --- | --- |
| 底部导航「漫画」/「图书」 | 长按 | 直接续读最近一本 |
| 底部导航「书架」 | 上滑 | 进入书架多选模式 |
| 书源选择面板 · 源名称 | 长按 | 直达该源登录页 |
| 浏览记录 | 长按 | 进入多选并选中当前项 |
| 搜索页右上角叠卡 | 左右滑 | 轮换快捷入口；下滑展开更多 |
| 漫画页聚搜结果区 | 下拉 | 切换「聚搜 ↔ 复搜」 |
| 书架右侧竖条 | 上下滑切换项，左滑展开选项 | 筛选（图书按格式、漫画按书源） |
| 书架顶部标签 | 长按 | 打开该书架管理菜单（「全部」除外） |
| 图书/书源标题旁「拉绳」 | 下拉 | 在图书/书源两层间切换（记住上次位置） |
| 书架内书目 | 长按拖到另一本书 | **合并成文件夹**；拖到文件夹则加入 |
| 阅读画面 | 按住停顿后下滑 | **添加/取消书签**（仿真翻页与拼页模式禁用） |
| 阅读器顶栏书签按钮 | 长按 | 重新打开书签颜色选择 |
| 阅读画面底部 | 快速上滑 | **直接退出阅读器**（拼页/缩放时禁用） |
| 漫画画面 | 双指缩放 | 放大/缩小（默认关闭，需在设置里开） |
| 图书正文 | 长按选字 | 复制 / 划线 / 写笔记 |
| 已有划线或笔记 | 点击 | 改范围、颜色、线型、补批注、删除、分享 |
| 阅读器底部功能按钮 | 长按拖动 | **自定义按钮排序**（软件记住） |
| 阅读设置 → 点击区域 | 九宫格 | 每格指定：上一页 / 菜单 / 下一页 / 无操作 |
| 图书目录右缘 | 按住上下拖 | 快速定位（只滚目录，不直接跳转） |
| 阅读器番茄钟 | 单击 / 双击 | 单击开始暂停；双击设循环次数与休息时长 |
| 阅读器朗读按钮 | 单击 / 双击 | 单击朗读；双击进朗读引擎设置 |
| 听书条播放键 | 长按 | **强制重启朗读引擎**（卡住时救活） |
| 听书条 | 向左快滑 | 收成右下角封面光碟；点光碟展开 |
| 听书沉浸播放页 | 向下拖/甩 | 收起回正文（朗读不停） |
| 听书条 | 「定位」/「从当前页朗读」 | 页追声音 / 声音追页 |

### 6.3 阅读器 HUD

- **单页**：顶部书名 + 时间；底部「卷 · 页码/总数 · 百分比」
- **双页**：左右**各一套**页码/百分比（`manga_reader_double_hud` / `book_reader_double_hud`）
- 完整工具栏**默认隐藏**，点击中间唤出（截图实证）

---

## 7. 漫画能力清单

| 能力 | 实现线索 |
| --- | --- |
| 多源聚合搜索 | `manga_source` 15 个源；聚搜/复搜（多标签跨源） |
| 章节目录快照 | `comic_chapter_snapshot` + `comic_chapter_snapshot_service` |
| 章节图片缓存 | `comic_chapter_images_store` + `manga_image_cache_service` |
| 离线下载 | `comic_download_task` + `download_service` |
| **裁白边** | `native_trim` + `comic_trim_cache` + `trim_preview_page`（可预览、可存预设） |
| **AI 超分** | `realcugan-ncnn-vulkan.exe` + `onnxruntime` + `ai_sr_*` |
| 双页并排 | `double_spread_page_flip_widget` |
| 仿真翻页 | `real_page_flip` + `page_curl.frag` |
| 导出 PDF | `manga_pdf_writer` + `manga_pdf_index` |
| 本地漫画导入 | `local_manga` + `local_manga_service` |
| 书签 | `manga_bookmark_service` + `reader_bookmark` |

---

## 8. 图书能力清单

| 能力 | 实现线索 |
| --- | --- |
| 7 种电子书格式 | 官网声明（EPUB / TXT / PDF / MOBI / AZW3 / FB2 / HTML 之类，具体未逐一验证）【推断】 |
| 分页 | `book_reader_page_pagination` + `book_page_cache`（按内容哈希缓存分页结果） |
| 排版 | `book_reader_page_typo` + `reader_justified_page_layout`（两端对齐） |
| TXT 目录识别 | `txt_toc_cache`（按文件指纹 + 编码） |
| 笔记/划线/涂鸦 | `book_reader_page_notes` + `book_reader_page_note_paint` |
| 听书（TTS） | `book_reader_page_tts` + `book_tts_service` + `tts_resume_point` |
| AI 问书 | `book_reader_page_ai` + `services/ai/*` |
| 沉浸式阅读 | `rich_book_native_reader_view` |

---

## 9. 其它值得一提的模块

| 模块 | 说明 |
| --- | --- |
| `widgets/pet/*`（4 个） | **桌面宠物**：`pet_care_dialog` / `pet_multi_painter` / `pet_peek_overlay` / `pet_settings_sheet`（官网说的「彩蛋」） |
| `widgets/guide/*`（12 个） | **新手引导**：每个页面一个 `*_guide_host`，配 `guide_tooltip_bubble` |
| `widgets/glass/*`（4 个） | 玻璃拟态材质 |
| `theme/jelly_* ` | 「魅力紫」默认主题（官网 8 套主题之一） |
| `theme/smooth_page_transitions_builder` | 页面切换过渡 |
| `services/proxy/*`（7 个） | 代理支持 |
| `book_source/web_book/*`（13 个） | 网页书源适配 |
| `utils/reader_exit_gesture` | 阅读器退出手势 |

---

## 10. 与 Han1meWinPlus 的差距对照

| Cmbok 能力 | 我们的现状 | 差距原因 |
| --- | --- | --- |
| 配置化源（QuickJS + CSS 选择器） | MangaDex 结构化 API | 需引入 QuickJS + HTML 解析 + 规则系统 |
| 仿真翻页（纸张物理 + page_curl.frag） | 内置 AnimatedSwitcher（Fade/Slide/Scale） | 需 `real_page_flip` 依赖 + shader 资产 |
| 裁白边（native_trim） | 未实现 | 需原生图像处理 |
| AI 超分（Real-CUGAN + ONNX） | 未实现 | 需模型与独立 exe |
| TTS 听书 | 未实现 | 需 TTS 引擎 |
| 3D 书架模拟 | 未实现 | 需自定义 book 布局引擎 |
| 笔记/划线/涂鸦 | 未实现 | — |
| 导出 PDF | 未实现 | — |
| WebDAV / 局域网传书 | 未实现 | 需 bonsoir + WebDAV 客户端 |
| 桌面宠物 / 新手引导 | 未实现 | 彩蛋类，非核心 |
| 双页并排 | ✅ 已实现 | — |
| 每书独立配置 | ✅ 已实现（`overrides`） | — |
| 章节目录快照 | ✅ 已实现（`ComicChapterCache`） | — |
| 按章节进度 | ✅ 已实现（`chapterProgress`） | — |
| 阅读器 HUD（书名/时间/页码/百分比） | ✅ 已实现 | — |
| 点击左右翻页 / 中间显隐 | ✅ 已实现 | — |

---

## 11. 排错索引

| 症状 | 先看 |
| --- | --- |
| 翻页卡顿 / 卡死 | §3.4 翻页引擎、§6.3 HUD、我们侧的 `_pageStage` |
| 双页不对齐 / 留白 | §3.3 `double_spread_page_flip_widget`、`manga_reader_double_hud` |
| 章节加载失败 | §4.3 `comic_chapter_snapshot` |
| 图片加载慢 / 内存高 | §2.3 缓存包、§7 图片缓存 |
| 源站登录失效 | §4.5 `source_session` / `source_cookie` |
| 书源解析失败 | §3.5 `book_source/engine`（先判断是 JSONPath / CSS / XPath / 正则） |
| 阅读进度不对 | §4.2 `reading_progress` / `reader_override` |
| 听书断点错乱 | §4.2 `tts_resume_point` |
| 设置不生效 | §5.1 四个 Tab、§5.2 `config_json` |
| 漫画源怎么加 | §5.3 `sources.json` 手册 |

---

## 12. 怎么复现这份解析

```powershell
# 1) 列出全部 Dart 模块
python - <<'PY'
import re
b=open(r'D:/Programs/Cmbok/data/app.so','rb').read()
for p in sorted(set(x.decode() for x in re.findall(rb'package:cmbok_app/[\w/.-]+\.dart', b))):
    print(p)
PY

# 2) 看全部表结构
python - <<'PY'
import sqlite3
c=sqlite3.connect(r'C:/Users/<user>/Documents/cmbok.db')
for (n,) in c.execute("select name from sqlite_master where type='table'"):
    print(n, [r[1] for r in c.execute(f'pragma table_info("{n}")')])
PY

# 3) 看 shader 与资源
ls 'D:/Programs/Cmbok/data/flutter_assets/shaders/'
ls 'D:/Programs/Cmbok/data/flutter_assets/assets/'
```

---

*文档生成于 2026-11-19，基于本机 Cmbok 2.0.x 安装版逆向。Cmbok 更新后需重新核对 §3、§4 的模块与表结构。*
---

## 13. 接入 `real_page_flip`（**已落地**，2026-11-19）

> 另：配置化源导入也已落地，见 §14。

> 状态：**已接入并通过 28 项测试 + Release 构建**。
> 依赖：`pubspec.yaml` → `real_page_flip: ^3.2.3`（Flutter 3.47.4 / Dart 3.13.3 满足其 `>=3.44.0` 要求）。

### 我们的实际映射

| 阅读模式（设置里的 5 档） | 实现 |
| --- | --- |
| 右左（index 0） | `PageFlipWidget` + `readingDirection: ltr` |
| 左右（index 1） | `PageFlipWidget` + `readingDirection: rtl` |
| 消散（index 2） | `FadeTransition`（AnimatedSwitcher） |
| 无动画（index 3） | `Duration.zero` 直接换页 |
| 拼页（`pageEffect = 4`） | 纵向无缝滚动，条漫滚动则保留页间距 |
| 横向连续（`mode = 6`） | `ComicHorizontalStrip` 按高度等比拼接，`rightToLeft` 控制方向，按阅读起始侧的页码恢复进度 |
| 双页并排（`doubleSpread = true`） | 拟真翻页使用 `PageFlipWidget` 的 `doubleSpread`，也可配合消散或无动画 |

**双页的关键坑**：`PageFlipSpreadMode.doubleSpread` 的语义是「**一个 index 就是一整幅跨页**」，
不是让包把两页并排。必须自己把 `(2n, 2n+1)` 合成一个 item：
`itemCount = ceil(总页数 / 2)`，`initialIndex = 页索引 ~/ 2`，`onPageChanged` 里
`单页索引 = index * 2`。Cmbok 的 `double_spread_page_flip_widget.dart` 做的正是这件事。

点击翻页仍由外层 `Listener` 处理（左 1/3 / 右 1/3 / 中间），折叠模式下调用
`PageFlipController.goToPage(next)`；滑动由引擎自己接管（外层已禁用重复滑动，避免双触发）。

### 13.1 加依赖

```yaml
dependencies:
  real_page_flip: ^3.2.3
```

### 13.2 替换阅读器内容区

我们现在的 `_pageStage()` 用 `AnimatedSwitcher` + Fade/Slide/Scale，
只是"过得去"。换成 `PageFlipWidget` 后是真正的纸张折叠：

```dart
PageFlipWidget(
  itemCount: comic.imageUrls.length,
  initialIndex: _page,
  isDoubleSpread: _doubleSpread,
  readingDirection: _mode == 1
      ? PageFlipReadingDirection.rtl
      : PageFlipReadingDirection.ltr,
  config: PageFlipConfig(
    duration: _turnDuration,
    enableHaptics: false,          // Windows 无触感马达，关掉省开销
    enableSound: false,            // 需要翻页音效时再开
    performanceProfile: DevicePerformanceProfile.medium,
    snapshotRefreshPolicy: PageFlipSnapshotRefreshPolicy.always,
    doubleSpreadMidFoldBleed: 0.15,
  ),
  itemBuilder: (context, index) => _Image(
    url: comic.imageUrls[index],
    cacheWidth: _decodeWidth(half: _doubleSpread),
  ),
  onPageChanged: (index) {
    setState(() => _page = index);
    _save();
    _prefetch();
  },
)
```

### 13.3 与现有功能的衔接

| 现有能力 | 处理方式 |
| --- | --- |
| 点击左右翻页 | `PageFlipConfig.edgeTapWidthRatio`（默认 0.1）+ `skipTapAnimation` |
| 点击中间显示/隐藏工具栏 | 包**不管**，仍用我们的 `Listener` 包在外层 |
| 五种动效（右左/左右/消散/无动画/卷曲） | `real_page_flip` 只有"折叠"一种；其余四种仍需我们自己的 `AnimatedSwitcher` 分支 |
| 双页并排 | `isDoubleSpread: true` |
| 进度保存 | `onPageChanged` 回调里写 `chapterProgress` |
| 预加载 | 继续用 `_prefetch()`（包内也有 `pre_render_manager`） |
| 缩放 | 包内**不支持**双指缩放；需要外层套 `InteractiveViewer` 或放弃缩放 |

### 13.4 接入前必须确认的风险

1. **Windows 上的渲染稳定性**：包自称 6 平台支持，但 Cmbok 在 Windows 上仍会崩（我们已定位是 UIA + UPX，不是包本身）。接入后要重新跑一遍 30 分钟压力测试。
2. **双页 + 缩放互斥**：`PageFlipWidget` 内部自己做手势与命中测试，外面再套 `InteractiveViewer` 容易争抢手势。
3. **内存**：`snapshotRefreshPolicy` 与 `maxSnapshotPixelRatio` 直接决定内存，桌面端建议 `medium` 档 + 限制像素比。
4. **体积**：纯 Dart/Canvas，无原生资产，不增加 DLL 体积。

### 13.5 决策建议

| 目标 | 建议 |
| --- | --- |
| 要「和 Cmbok 一样的翻页手感」 | **接 `real_page_flip`**，删掉我们自研的 `_pageTransition` 折叠分支 |
| 只想稳定、不追求手感 | 保持现在的 `AnimatedSwitcher`（已修好卡死） |
| 两种都要 | 用开关切换：折叠走包，其余四种走动效分支 |

---

*文档更新于 2026-11-19：补「解析边界」、`real_page_flip` 公开包 API、25 招完整手势、接入方案。*


---

## 14. 配置化漫画源导入（**已落地**，2026-11-19）

### 14.1 实现文件

| 文件 | 职责 |
| --- | --- |
| `lib/src/data/remote/comic_source_config.dart` | `ComicSourceConfig` 模型，22 个字段对齐 Cmbok；`tryParse` 同时吃 Cmbok 的 `{type,config}` 和扁平格式 |
| `lib/src/data/local/comic_source_store.dart` | `comic_sources.json` 读写 + `importJson`（重复 id 跳过，不覆盖） |
| `lib/src/data/remote/web_comic_source_api.dart` | CSS 选择器解析：列表 / 详情 / 章节 / 图片 |
| `lib/src/features/comics/comic_sources_page.dart` | 导入（粘贴 JSON）、列表、删除 |
| 路由 | `/comics/sources` |
| 入口 | 阅读页筛选栏「管理漫画源」按钮 |

### 14.2 兼容性

- 导入：直接粘贴 Cmbok 的 `sources.json`（整份 / 裸数组 / 单个源对象都行）
- 导出：`ComicSourceConfig.toJson()` 输出与 Cmbok 同构，可回给 Cmbok 用
- 单测：`test/comic_source_import_test.dart` 4 项覆盖 Cmbok 格式、裸数组、非法输入、导出回读

### 14.3 尚未实现（诚实边界）

| 项 | 原因 |
| --- | --- |
| `img_decode_script` 执行 | 需要 QuickJS 引擎；目前只保存不执行，图片走 `img_dom` 的 `src` |
| `use_frame`（iframe/WebView 请求） | 需要 WebView 抓取通道 |
| 导入的源参与实际浏览 | 目前只做「导入 + 管理」，还没接到阅读页的列表/详情/阅读流程 |
| 分类筛选 `categories` 渲染 | 字段已保存，UI 未接 |

---

## 15. 本轮修复记录（2026-11-19）

| 问题 | 根因 | 修法 |
| --- | --- | --- |
| 点「下一章」直接到最后一页 | `_restore` 用 `chapterProgress[key] ?? progress[id]`，新章节没有自己进度时**回退到漫画级进度**（上一章页码），页数少就被 clamp 到末页 | 抽出 `resolveReaderStartPage`：有 chapterId 时**只认本章进度**，否则从 0 开始；3 项单测锁住 |
| 阅读器右上角仍显示最小化/最大化/关闭 | 之前改成「布局避让」，没真隐藏 | 恢复 `WindowChrome.windowButtonsVisible`：只隐藏 `WindowTitleControls`，**保留拖拽窄带**（不能用 `visible`，那会删整条栏导致窗口拖不动） |
| 顶部三个功能键位置偏左 | 之前为避让窗口按钮留了 `right: 150` | 改为 `right: 12`，三个键贴右边缘 |
| 漫画源页右上角重叠 | 「添加」按钮在 AppBar 右侧，与窗口按钮抢位置 | 改成**右下角悬浮胶囊 FAB**；页面重做为 Cmbok 的「云端仓库 + 导入文件/从云端更新 + 共 N 个 + 筛选 + 列表」 |

### 14.4 导入的两条路径（2026-11-19 补）

| 入口 | 实现 |
| --- | --- |
| **导入文件** | `file_selector` 选 `.json` 读文本（之前误用了粘贴对话框，是假的） |
| **从云端更新** | 填 URL 直接拉取 |
| **添加源**（右下角胶囊） | 粘贴 JSON |

### 14.5 解析规则（关键：api 源 url 是空的）

Cmbok 的 **api 源**（`copymanga` / `zaimanhua` / `manhuaren`）在数据库里 `url` 字段是**空字符串**，
真实地址在 `config.base`。`tryParse` 的规则：

| 类型 | name | 地址 |
| --- | --- | --- |
| `config`（网页源） | 必需 | `url` 或 `base` 至少一个 |
| `api`（协议引擎） | 必需 | `base` 兜底；允许为空 |

导入结果现在会区分四种情况，不再一句「JSON 无效」：

- `syntaxError != null` → 「JSON 格式错误：<原文>」
- `candidates == 0` → 「没有识别到有效的源：每个源至少要有 name，网页源还要有 url」
- `added.isEmpty && duplicates > 0` → 「这 N 个源都已经导入过」
- 部分成功 → 「已导入 N 个：…（跳过 M 个重复）」

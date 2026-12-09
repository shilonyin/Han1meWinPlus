# 精简版 libmpv 构建方案

目标：产出一个**含对白增强所需音频滤镜、体积远小于 96.89MB** 的 `libmpv-2.dll`。

本文档只记录方案与依据，不含执行步骤的自动化 —— 构建在 GitHub Actions 上跑。

## 一、为什么需要它

`media_kit_libs_windows_video` 的 CMake 会下载自带的精简版 `libmpv-2.dll`（28.39 MB），
但那个版本**没有** `speechnorm` / `dynaudnorm` / `loudnorm` / `acompressor` 音频滤镜。
「对白增强」走 mpv 的 lavfi 滤镜链，mpv 收到不认识的滤镜会**静默丢弃** —— 开关看着开了
却没有任何声音变化。

现状是用一份 96.89 MB 的「完整版」顶着，但那份有两个问题：体积过大，且**来源无记录**。

### 升级 media_kit 解决不了（已实测）

media-kit 当前仓库是 **`libmpv-win32-video-cmake`**（未归档，2026-12-07 仍在推），
不是已归档的旧版 `libmpv-win32-video-build`。它的 `packages/ffmpeg.cmake`
第 305-307 行至今仍是：

```cmake
--disable-filters
--enable-filter=overlay
--enable-filter=equalizer
```

实测 media-kit 最新构建（20261123，mpv v0.42.0 + FFmpeg n9.1）`libmpv-2.dll` = **57.19 MB**，
**仍然没有** speechnorm / dynaudnorm / aformat / acompressor / loudnorm。
这是 media-kit 的长期设计。**必须自编译，没有捷径。**

### 现用 DLL 的真实来源（已从二进制提取）

内嵌的 meson 构建路径是 `/__w/mpv-winbuild/mpv-winbuild/mpv-winbuild-cmake/` ——
这是**第三个 fork**（既不是 shinchiro 也不是 media-kit），确实无法复现。

## 二、根因：裁剪在 FFmpeg 侧，不在 mpv 侧

`media-kit/libmpv-win32-video-cmake` 的 `packages/ffmpeg.cmake` 用
**「先全禁、再逐个开启」的白名单模式**：

```cmake
--disable-muxers --disable-decoders --disable-encoders --disable-demuxers
--disable-parsers --disable-protocols --disable-filters
```

然后逐个 `--enable-*` 开回来。滤镜白名单只有两个：

```cmake
--enable-filter=overlay
--enable-filter=equalizer
```

`speechnorm` 没进白名单 → 被 `--disable-filters` 禁掉。

mpv 侧几乎没裁（`vulkan=enabled`、`spirv-cross=enabled`、`lcms2=enabled`、
`javascript=enabled` 都在）。**所以「砍掉 GPU 组件来瘦身」是错的假设。**

### 决定性判定方法

看 DLL 里有没有滤镜的**源文件路径**，比看滤镜名字符串可靠：

| | `af_speechnorm.c` | `Speech Normalizer` |
| --- | --- | --- |
| media_kit 精简版 28.39 MB | ❌ | ❌ |
| 96.89 MB 完整版 | ✅ | ✅ |

FFmpeg 的滤镜注册表里，名字前有一个长度字节（`\x0b` = 11 = `speechnorm` 的长度），
看到这个才能确认滤镜**真的注册了**而不只是字符串残留。

## 三、体积构成（实测）

字符串命中数对比 —— 68 MB 的差距主要来自**编码器**：

| 组件 | 精简版 28.39M | 完整版 96.89M | 倍数 |
| --- | --- | --- | --- |
| 视频编码器 | 8 | 126 | **15.8x** |
| 音频编码器 | 0 | 10 | ∞ |
| 音频滤镜 | 7 | 25 | 3.6x |
| 视频解码器 | 182 | 380 | 2.1x |
| 硬件加速 | 68 | 131 | 1.9x |
| 网络协议 | 82 | 108 | 1.3x |

精简版**保留了** libplacebo / shaderc / vulkan / libass / h264 / hevc。

三份 DLL 的 zlib 压缩率都在 56-60%，说明体积是编译进去的代码本身，
**没有无损压缩的余地**。UPX 压缩版试过，运行时自解压破坏内存导致原生崩溃
（`0xc0000005` / `0xc000041d`，重启后 30-40 秒必崩），已排除。

## 四、现成构建对比（全部实测）

| 构建 | libmpv-2.dll | speechnorm | dynaudnorm | loudnorm |
| --- | --- | --- | --- | --- |
| media_kit 精简版 | 28.39 MB | ❌ | ❌ | ❌ |
| **zeze89 `win-v8-t1`** | **31.05 MB** | ✅ | ✅ | ✅ |
| 项目现在用的完整版 | 96.89 MB | ✅ | ✅ | ✅ |
| shinchiro 20261208 | 117.45 MB | ✅ | ✅ | ✅ |
| mpv 官方 v0.42.0 LGPL | 119.96 MB | ✅ | ✅ | ✅ |

**上游的现成构建都不更小**（mpv 这两年在长）。唯一的小体积方案是走
`media-kit` 那套交叉编译工具链。

## 五、现成方案：`myfreeer/mpv-build-lite`（推荐先用这个）

**社区已有现成构建，不必自己编译。**

| 项 | 实测值 |
| --- | --- |
| `libmpv-2.dll` | **44,065,280 字节（42.02 MiB）** |
| mpv 版本 | v0.42.0-239-g6a9819831（2026-11-30） |
| 6 个所需滤镜 | ✅ 全部存在 |
| UPX 压缩 | ❌ 未压缩（安全） |
| 许可 | **GPL** |
| 仓库 | 2017-11-05 建，12★，29 贡献者（含 shinchiro / zhongfly），未归档 |
| 构建来源 | DLL 内嵌 `/__w/mpv-build-lite/mpv-build-lite/` —— **与仓库名一致，可复现** |

体积对比：

```
media_kit 精简版   28.39 MB  ← 无 speechnorm
lite              42.02 MB  ← 6 滤镜全有 ✅
项目现在用的       96.89 MB  ← 6 滤镜全有
media_kit 官方     57.19 MB  ← 无 speechnorm
shinchiro        117.45 MB  ← 全有
mpv 官方 LGPL     119.96 MB  ← 全有
```

**比现在用的 96.89 MB 小 55 MB（57%）**，且含全部所需滤镜。

### 滤镜验证（与现用 DLL 逐项对比，结果完全一致）

| 证据 | lite | 现在用的 |
| --- | --- | --- |
| `af_speechnorm.c` 源路径 | ✅ | ✅ |
| `Speech Normalizer` 描述 | ✅ | ✅ |
| `Dynamic Audio Normalizer` 描述 | ✅ | ✅ |
| `EBU R128 scanner` 描述（loudnorm） | ✅ | ✅ |
| `Audio compressor` 描述 | ✅ | ✅ |
| `aformat` 描述串 | ✅ | ✅ |

注意 `af_dynaudnorm.c` / `af_loudnorm.c` / `af_acompressor.c` / `af_aformat.c`
的**源路径在两份里都缺失** —— 这是 LTO 内联所致，不是 lite 独有的问题。
判定滤镜是否编译进去要看**描述串**（AVOption 的 help 文本），它只在滤镜真被编译时存在。

### 许可：GPL（与现状相同）

`--enable-gpl --enable-libx264 --enable-librubberband --enable-avisynth`。
实测 DLL 含 `x264 - core` / `libx264` / `librubberband` / `avisynth`。

**项目现在用的 96.89 MB 同样是 GPL**（含 `x264 - core` / `libaom` / `SVT-AV1` /
`libmp3lame`），所以换成 lite **不会让许可状况变差，但也不会变好**。
要 LGPL 必须自己编译（见第九节）。

### 它的体积是怎么降下来的（部分查清）

实测组件数量对比：

| 组件 | lite | shinchiro | 现在用的 |
| --- | --- | --- | --- |
| 视频编码器 | **32** | 181 | 152 |
| 视频解码器 | 220 | 334 | 319 |
| 音频编码器 | 5 | 10 | 10 |

`.text` 段：lite **27.67 MB** vs shinchiro **94.94 MB**。

它的 `ffmpeg.cmake` **没有** `--disable-decoders` 之类的白名单裁剪，
`mpv.cmake` 也全开（`lua` / `javascript` / `rubberband` / `vulkan`），
CI 用 `-DCLANG_PACKAGES_LTO=ON`（与 shinchiro 相同）。

**尚未查清**：为什么编码器数量少 80%、`.text` 段小 67 MB。
已排除的解释：`--enable-opengl` 只少一行（2026-10-21 那次提交）、
strip 只去符号表不动 `.text`。
**如果要长期依赖这个构建，这一点值得搞清楚** —— 可能来自未记录的改动。

## 六、自编译方案（要 LGPL 或更小体积时才需要）

fork `media-kit/libmpv-win32-video-cmake`，在 `packages/ffmpeg.cmake` 的滤镜白名单里
**追加 14 行**。

**推荐它的理由**：
1. 它已经是「全关 + 白名单」那套裁剪配置，改动量最小
2. 它已有可用的 CI workflow（`mpv_clang.yml`，含 ccache + ThinLTO）
3. shinchiro 是**全开**策略（117.45 MB），要裁到小体积得重写整个 `ffmpeg.cmake`
4. 官方 MSYS2 路线用系统预编译 FFmpeg，**根本无法裁剪滤镜**

### 要加的滤镜（已逐个验证存在于 FFmpeg n9.1 的 `libavfilter/allfilters.c`）

14 个全部是 `ff_af_` 命名空间（音频），无 `ff_vf_` 重名冲突。依赖情况：
`aresample` 与 `pan` 需 `swresample`（已启用），**其余 12 个零外部依赖**。
**全部无 GPL 依赖**（GPL 依赖只出现在视频滤镜 `eq` / `boxblur` / `delogo` / `hqdn3d` 上）。

```cmake
--enable-filter=speechnorm      # 对白增强必需
--enable-filter=dynaudnorm      # 智能音量/夜间模式
--enable-filter=aresample       # 采样率转换
--enable-filter=aformat         # 格式协商
--enable-filter=acompressor     # 压缩
--enable-filter=loudnorm        # 响度归一
--enable-filter=equalizer       # 均衡器
--enable-filter=afade
--enable-filter=atempo
--enable-filter=asetrate
--enable-filter=pan
--enable-filter=volumedetect
--enable-filter=ebur128
--enable-filter=extrastereo
```

**必须保留的已有项**：`overlay`、`equalizer`、`scale`（mpv 软缩放路径要用）。

**建议补上 mpv 内部会用的**：`format`、`null`、`anull`、`volume`、`amix`、`amerge`、
`asplit`。白名单漏了这些会**静默失效** —— zeze89 的注释记了真实案例：
`yadif`/`bwdif` 单开不够，缺 `scale`/`format` 时 mpv 写
`ffmpeg: 'scale' filter not present` 然后把整个滤镜图关掉。

### 参考：zeze89 fork 踩过的坑

`zeze89/libmpv-win32-video-build`（个人 fork，**产物不可直接用**，但注释有参考价值）：

- `spdif` muxer 缺了，`audio-spdif`（音频直通）打不开音频设备，播放静默卡住
- `hqdn3d` 在 FFmpeg 里是 GPL，白名单里写了但 `--disable-gpl` 下**静默无效**
  （`Option vf: hqdn3d doesn't exist`）
- 它改了 20 个文件修上游归档后失效的构建（libplacebo 的 Python 3.14 patch、
  fontconfig、libzimg、libpng 等）—— **如果基于它改，这些修复是现成的**

### 关于 `speechnorm` 的隐式依赖（重要）

zeze89 的 `ffmpeg.cmake` 里**没有** `speechnorm`，但它的 31.05 MB 产物里有
（`af_speechnorm.c` 源路径存在）。是 `loudnorm` 的依赖链带进来的 —— FFmpeg 的
loudnorm 内部复用了 speechnorm 实现。

**隐式依赖不可靠**：FFmpeg 上游一旦改了 loudnorm 实现，speechnorm 就会消失，
而构建照样成功、对白增强照样静默失效。**自编译时必须显式开启。**

### 其他候选（均不满足 6 滤镜要求）

- `zeze89`：v8 的白名单**没写** `speechnorm`（被依赖链顺带拉进来），且缺 `acompressor`；
  标着 "full-filters" 的 v1 **反而没有 speechnorm**。两个版本都不满足要求。
- `coolight7/mpv-winbuild-cmake`：音频滤镜白名单最全（acompressor / loudnorm /
  dynaudnorm / dialoguenhance 都有）且 LGPL，但**唯独没写 speechnorm**，且无 release 产物。
- `Kosm8` / `mitzsch` / `dyphire` / `Headcrabed` / `EndlesslyFlowering`：
  要么无 speechnorm，要么全开 117 MB 级别。
- `178meorg/libmpv-windows-build`：93.3 MiB，LGPL，但 0★、2026-05 建，体积无优势。
- **专门做精简 libmpv 的项目不存在** —— `libmpv slim` / `minimal build` /
  `custom build` / `lite` / `精简` 六个关键词全部返回空。

## 七、构建环境

`media-kit` 那套工具链是**自建交叉编译**（LLVM + mingw-w64），CI 跑在
`ubuntu-latest` 的容器里。

**本机不需要装 MSYS2** —— C 盘只剩 14 GB（96% 满），MSYS2 全套依赖要 25-30 GB，
装不下；而 D 盘 246 GB 虽够，但没必要占。

### 关键命令

```bash
git clone https://github.com/<you>/libmpv-win32-video-cmake
cd libmpv-win32-video-cmake
# 改 packages/ffmpeg.cmake：在 --enable-filter=equalizer 后追加那 14 行

cmake -DTARGET_ARCH=x86_64-w64-mingw32 \
      -DCOMPILER_TOOLCHAIN=clang \
      -DCMAKE_INSTALL_PREFIX=$PWD/clang_root \
      -DMINGW_INSTALL_PREFIX=$PWD/build_64/x86_64-w64-mingw32 \
      -DSINGLE_SOURCE_LOCATION=$PWD/src_packages \
      -DRUSTUP_LOCATION=$PWD/clang_root/install_rustup \
      -DENABLE_CCACHE=ON -DCLANG_PACKAGES_LTO=ON \
      -G Ninja --fresh -B build_64 -S $PWD

ninja -C build_64
# 产物：build_64/.../mpv-dev-x86_64-<date>-git-<sha>.7z
```

耗时：完整构建 1-3 小时（取决于核数），首次务必开 ccache。
磁盘：预留 40-60 GB（LLVM/clang 工具链 + 84 个依赖源码 + ccache）。

### 已知风险

1. **`mpv.cmake` 拉的是 mpv master**（`GIT_REPOSITORY` + `UPDATE_COMMAND ""`，不钉版本），
   上游变动会直接导致构建失败。**建议钉死版本。**
2. **CI 偶发抖动** —— zeze89 的 `win-v8-qp` 分支同一天连续失败 3 次后第 4 次成功，
   失败步骤都是 `Building mpv`，大概率是依赖下载超时。**需要配重试。**
3. **构建成功 ≠ 播放正常** —— 裁剪后必须实测 H.264/HEVC/VP9 解码、字幕、
   音频滤镜链。这一步无法在 CI 里验证。
4. **mpv 版本抉择**（见下一节）。

## 八、体积预估（诚实版）

### 实测基线（PE 段分析）

| 版本 | 文件 | `.text` | `.rdata` |
| --- | --- | --- | --- |
| media-kit 2023（项目在用） | 29.76 MB | 21.44 MB | 5.37 MB |
| media-kit 2026（最新） | 57.19 MB | — | — |
| 项目现用「完整版」 | 96.89 MB | 76.31 MB | 18.97 MB |
| 官方 v0.42.0 LGPL | 119.96 MB | 91.41 MB | 23.00 MB |
| shinchiro 20261208 | 117.45 MB | 94.94 MB | 20.83 MB |

### 预估

14 个滤镜的 FFmpeg 源码合计 **393,757 字节（0.375 MB）**。按 C 代码编译膨胀经验，
编译后约 0.5-1.5 MB（含 option 表、字符串表、`.rdata` 里的 AVOption 描述符）。

- **留在 mpv 2023 版 + 只加 14 个滤镜** → **约 30-32 MB**。最可能的结果 ——
  0.375 MB 源码相对 21.44 MB 的 `.text` 是小量。
- **升到 mpv v0.42.0** → **约 55-60 MB**。注意 media-kit 2026 实测已是 57.19 MB，
  这个数字是实测而非估算。
- **裁掉 libplacebo + vulkan + 编码器 + GPL 组件** → 再省约 5-15 MB。

**必须说明**：30-32 MB 这个数字**未编译验证**，是基于源码体积 + 实测基线的推算。
真实值取决于 LTO 效果（`-Db_lto=true` 跨模块 LTO 会让增量比线性求和小）。
**第一次构建出来才知道确切值。**

### mpv v0.42.0 有什么（项目在用 2023-09-24 构建 ≈ v0.36.0 之后）

跨了 6 个版本、3 年多（v0.37.0 → v0.42.0）。**对项目实际有用的很少**：

| 变更 | 项目用得上吗 |
| --- | --- |
| 新增 `MPV_RENDER_API_TYPE_D3D11` 渲染 API（`render_d3d11.h`） | ❌ media_kit 走 `MPV_RENDER_API_TYPE_OPENGL`（`video_output.cc:56`），不用这个新 API。项目里已设的 `gpu-api=d3d11` 是 **`vo_gpu` 的后端选项**，与这个 libmpv 渲染 API 是两回事 |
| `lavfi-tempo` 新的变速音频滤镜 | ❌ 项目不用 `af=lavfi=[atempo]` 之外的变速 |
| 新增 libcurl 流后端（`--curl-enabled` 等 7 个选项） | ❌ 默认不启用，项目用 FFmpeg 自带的 http/https |
| `--hdr-reference-white=auto` 跟随系统 SDR 白位（Windows only） | ⚠️ 可能有观感影响，未验证 |
| `--tls-verify` 默认值改 `yes` | ⚠️ **项目没设这个属性**，会直接生效。项目走标准 HTTPS 的 `.m3u8`/`.mp4`，DoH 只影响 DNS 不影响证书，**预期无害但需实测** |
| `--hwdec-extra-frames` 默认改 `auto` | ⚠️ 可能影响硬解缓冲行为，未验证 |
| `ytdl_hook-all_formats` / `--ytdl-format` 默认值变更 | ❌ 项目不用 yt-dlp |
| 移除废弃的 `time-start` 属性、`end-file` 的 `error` 字段 | ❌ 项目未使用 |
| `loadfile` / `loadlist` 支持多 flag | ❌ 项目直接 `setProperty` 不走这两个命令 |
| 新增 `libplacebo-version` 属性、`env` 属性、`sub-lines` / `secondary-sub-lines` | ❌ 项目未使用 |
| OSC 的一堆 script-opt 变更 | ❌ 项目不用 OSC（内嵌渲染） |

**libmpv C API 版本**：项目在用的 2.1（v0.36.0）→ v0.42.0 是 **2.6**。
中间 v0.38.0（2.3）有一处**行为变更**：「partially revert the changes from API version 1.27,
remove libmpv as the default VO and move it to the bottom of the auto-probing order」——
影响自动选择 VO 的顺序，但项目显式传 `vo:`（`configured_media_kit_video_player.dart:745`），
**不依赖自动探测**。

### 结论：v0.42 对项目几乎没有实质收益

它带来的功能里，**没有一条是项目现在缺或会用的**。而代价是体积从 30 MB 涨到 55-60 MB
（翻倍），外加两个需要实测的默认值变更风险（`tls-verify`、`hwdec-extra-frames`）。

**建议留在 2023 版构建。** 如果将来有明确需求（比如要用 D3D11 渲染 API），再单独评估。

## 九、libplacebo：能去掉但代价高，第一版建议不动

mpv 的 `meson.build` 里 libplacebo 是**硬依赖**，由 commit `f5ca11e1`（2023-09-19）
"meson: make libplacebo a required dependency" 引入，作者原话是
"Make it not possible to build mpv without the latest libplacebo anymore"。
该 commit 同时删掉了源码里**全部** `HAVE_LIBPLACEBO` ifdef —— v0.42.0 全树搜索零命中。

v0.36.0 及更早可以 `-Dlibplacebo=disabled`；v0.37.0 → v0.42.0 全部不行。

### patch 需要改的 6 处（v0.42.0）

1. `meson.build:30-31`：`dependency('libplacebo', ...)` → 加 `required: false`
2. `meson.build:42`：从 `dependencies` 列表移除 `libplacebo`
3. `meson.build:52`：`'libplacebo': true` → `false`
4. `meson.build:267-273`：移除 `video/out/placebo/*.c` + `video/out/gpu_next/*.c` +
   `vo_gpu_next.c` 六个源文件
5. `meson.build:1345-1349`：`vulkan_opt` 的 `libplacebo.get_variable('pl_has_vulkan', ...)`
   → 删掉 placebo 后会崩，须改写
6. `video/out/vo.c:73`：删掉 `&video_out_gpu_next,`（否则链接失败）

### Windows 上不用它的实际影响

libplacebo 引用**全部隔离在两个目录**：`video/out/gpu_next/` 与 `video/out/placebo/`。
而 media_kit 的渲染路径完全不碰它们：

- `media_kit_video/lib/src/video_controller/native_video_controller/real.dart:120`
  强制 `vo: configuration.vo ?? 'libmpv'`
- `media_kit_video/windows/video_output.cc:56` 用 `MPV_RENDER_API_TYPE_OPENGL`
- `video/out/vo_libmpv.c`（786 行）与 `video/out/vo_gpu.c`：**libplacebo 引用数 = 0**

**唯一影响**：`gpu-next` VO（GPU 着色器缩放、色彩管理）消失。但 `vo_gpu`
（经典 GPU 渲染，含 `scale` / `dither` / 色彩管理 / `glsl-shaders`）仍完整可用，
且这才是 media_kit 走的路径。

**更强的证据**：media-kit 2026 自己就用 `-Dgl=disabled -Dvulkan=disabled`
（见 `cmake/packages_check.cmake:35-45`），纯 D3D11 渲染。而 `d3d11` 在
`meson.build:1069-1077` 只 require `shaderc` + `spirv-cross`，**不 require libplacebo**；
`video/out/d3d11/libmpv_d3d11.c` 的 placebo 引用数也是 0。

> 顺带纠正：搜索结果提到的 `libplacebo[glslang,-shaderc]` 绕开法在这里**不适用** ——
> 那解决的是 shaderc 依赖，而 mpv 侧 `d3d11` 恰恰**需要** shaderc（`meson.build:1070`）。

**结论**：收益约 5-15 MB，但这是**非官方 patch、无上游支持**，每次升级 mpv 都要 rebase，
且第 5 点会让 `vulkan` 选项连带失效。**第一版先不动，拿到可用 DLL 再说。**

## 十、合规：自编译后从「无法合规」变成「可合规」

### 现状诊断（实测）

项目在用的 96.89 MB DLL **是 GPL 构建**。从二进制里提取到：

- 内嵌 meson 构建路径 `/__w/mpv-winbuild/mpv-winbuild/mpv-winbuild-cmake/` ——
  第三个 fork，来源确实无记录
- **含 GPL 编码器**：`x264 - core`、`libaom AV1` / `libaom-av1 encoder`、
  `SVT-AV1 encoder`、`libmp3lame encoder`

mpv 侧虽写了 `-Dgpl=false`，但 FFmpeg 链接了 GPL 库 → 整体仍是 GPL。

**GPL 分发要求**：源码必须随附或提供书面要约（GPL-2.0 第 3 条），包括 mpv 全部源码 +
FFmpeg 全部源码 + 上述 GPL 库（x264 / x265 / libaom / SVT-AV1 / lame）的源码 + 构建脚本。
**现状做不到** —— 没有构建记录就无法重现，也拿不到对应的源码快照。

### mpv 的明确声明

mpv `Copyright` 文件写：*"The `-Dgpl=false` configure switch is provided as a convenience
for excluding the GPL only files... However, do note that the build system is provided
'as is' and using the `-Dgpl=false` configure switch **does not in itself create a
LGPLv2.1+ license grant**."*

同文件末尾：*"Linked libraries still can affect the final license (for example if
FFmpeg was built as GPL)."*

FFmpeg `configure` 第 4851-4865 行：`--disable-gpl` → `license="LGPL version 2.1 or later"`；
但 `EXTERNAL_LIBRARY_GPL_LIST`（第 2017-2031 行）里的 `libx264` / `libx265` / `libxvid` /
`librubberband` / `libdvdread` / `libdvdnav` / `libcdio` / `libdavs2` / `libvidstab` /
`libxavs` / `libxavs2` / `avisynth` / `frei0r` **任一启用**就会把整体拉成 GPL。

### 自编译后

`--disable-gpl --disable-nonfree --enable-version3`，且不启用任何
`EXTERNAL_LIBRARY_GPL_LIST` 成员 → `license="LGPL version 2.1 or later"`，
配合 mpv `-Dgpl=false` 排除 GPL-only 文件（Windows 上实际只影响 `vo_direct3d.c`、
`vo_caca.c`、`ao_jack.c`、`ao_oss.c`、`stream_cdda.c`、`stream_dvdnav.c` ——
这些在 Windows 上本来也用不上）。

**LGPL 分发要求**：动态链接的 DLL 只需随附许可证文本 + 声明使用了 LGPL 组件 +
提供该 DLL 的源码（或要约），**不要求**应用本身开源（LGPL-2.1 第 6 条，动态链接场景）。
同时必须允许用户替换该 DLL（不要静态打进 exe 或用签名锁死）。

**结论：合规性从「无法合规」变成「可合规」。** 附带收益：有了可重现的构建脚本和
commit 记录，源码要约才真正可执行。

## 十一、待确认

- [x] **mpv 版本抉择**：留在 2023 版。v0.42 的变更里没有一条是项目缺或会用的
      （详见第七节表格），而体积翻倍。**已定：留在 2023 版。**
- [ ] 钉死 mpv 版本以避免上游漂移导致构建失败
- [ ] CI 重试策略（应对依赖下载超时）
- [ ] 30-32 MB 的体积数字**未编译验证**，第一次构建出来才知道确切值
- [ ] libplacebo patch **未实际编译测试**，仅基于 `f5ca11e1` 的 diff 逆向推导
- [ ] 编码器是否全关（mpv 截图需要 `png` / `mjpeg`）


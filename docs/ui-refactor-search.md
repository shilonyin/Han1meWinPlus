# 搜索页筛选栏重构方案

> 状态：**未实施**。本文件是执行清单，不是已完成记录。
> 起因：2.0 界面体检时发现搜索结果被 5 层筛选控件压在首屏之外，筛选入口分散。
> 结论：改动集中在核心页面，需独立排期 + 全流程回归，不并入 2.0.0 发布。

## 一、现状（实测，`lib/src/features/search/search_page.dart`，2361 行）

页面有**两套分支**，各自一套筛选：

| 分支 | 触发条件 | 组成 |
|---|---|---|
| 浏览 | `query.text` 与 `query.genre` 都为空 | `browseHero` + `_CategoryStatsBar`（含 3 个排序胶囊）+ `_BrowseResults` |
| 搜索 | 有搜索词或类型 | `_GenreTabs` + `_SortRow` + `_SearchResults` |

`CustomScrollView`（`:682`）的 slivers 顺序：

```
SliverToBoxAdapter(child: browseHero)          // :688
SliverToBoxAdapter(child: _CategoryStatsBar)   // :689-696
_BrowseResults(...)                            // :697-714
```

筛选相关类（5 处入口）：

| 类 | 行 | 作用 |
|---|---|---|
| `_SearchInput` | 937 | 关键词输入 |
| `_GenreTabs` | 1066 | 类型 tab |
| `_CategoryStatsBar` | 1107 | 结果计数 + 排序胶囊（`showSort` 可关） |
| `_SortRow` / `_SortChip` | 1224 / 1284 | 搜索模式排序 |
| `_MoreFiltersMenu` | 1324 | 更多筛选（时长/日期等） |
| `_DateFilterDialog` | 1458 | 日期筛选弹窗 |
| `_TagFilterDialog` | 1637 | 标签筛选弹窗 |

三态已有：`_EmptyState`(:2231)、`_BrowseSkeleton`(:2253)、错误重试。

## 二、目标

1. 两套分支**共用一条筛选栏**；
2. 5 处入口收敛为「筛选栏 chip 行 + 一个『筛选』抽屉」；
3. 筛选栏**滚动时 fixed**（`SliverPersistentHeader(pinned: true)`），结果区不再被反复顶出视口；
4. 空态给出可执行动作（清空筛选 / 换词）。

## 三、迁移步骤（每步可独立验证）

### 步骤 1：抽公共组件（不改行为）

- 新建 `_SearchFilterBar`：入参 `query / notifier / options / total / showSort`，内部渲染「结果计数 + 排序胶囊 + 筛选按钮」。
- `_CategoryStatsBar` 与 `_SortRow` 都改为**委托**给它，先保证视觉零变化。
- 回归：浏览模式、搜索模式分别截图对比。

### 步骤 2：筛选抽屉收纳

- `_MoreFiltersMenu`、`_DateFilterDialog`、`_TagFilterDialog` **不删**，改为从筛选按钮弹出的同一个抽屉内的三段。
- 已选条件的摘要显示在筛选按钮上（如「筛选 · 2」）。
- 回归：每类筛选单独设置后，结果与计数是否同步。

### 步骤 3：钉住筛选栏

```dart
// 现在
SliverToBoxAdapter(child: _CategoryStatsBar(...))
// 改为
SliverPersistentHeader(pinned: true, delegate: _FilterBarDelegate(...))
```

- `maxExtent` **不要写死**：用 `AppResponsive.scaled` 或以 `LayoutBuilder` 量 `_SearchFilterBar` 的自然高度（当前 = 上 padding 18 + chip 行 ≈32 + 下 padding 10 ≈ 60）。
- 回归：字号放大到 130% 时筛选栏是否溢出。

## 四、回归检查点

- [ ] 浏览模式首屏能看到第一行结果（不需要滚动）
- [ ] 搜索模式输入后筛选条件不被重置
- [ ] 日期 + 标签 + 排序组合筛选，计数与实际条数一致
- [ ] 空态出现时可一键清空筛选
- [ ] 窗口 <900 与最大化两种尺寸下筛选栏不换行错位
- [ ] 从详情页返回搜索页，滚动位置与筛选状态保持

## 五、风险

1. **sticky 高度写死** → 文字缩放后溢出或被裁。必须用推导值，不能用魔数。
2. **两分支合流** → `showSort` 语义（浏览模式只露 3 个设计稿排序、搜索模式露全部）要在新组件里显式区分，否则两边行为互相污染。
3. **筛选状态来源**：`SearchQueryNotifier` 是唯一真源，抽屉里不要另存局部副本，否则关闭抽屉时状态回滚。

# 首页实现技术文档（Frontpage Architecture）

> 来源：Issue #1045 多轮迭代
> 文件：`frontend-mobile/src/pages/Home.jsx`
> 框架：React + Taro + Tailwind CSS

---

## 一、架构概述

首页采用五层 Z 轴分解架构，每一层职责单一、互不干扰：

```
  Z=10004  ┌─────────────────────────┐  粘连菜单（fixed top-62px, 仅 menuStuck 时显示）
  Z=10003  ├─────────────────────────┤  A: 搜索条（absolute top-0, transparent；#2354 同步 weapp）
  Z=10002  ├─────────────────────────┤  轮换图滑动层（#1540 手势捕获，滚动后降至 0）
  Z=100    ├─────────────────────────┤  B: 裁剪容器（fixed, overflow:hidden）
           │  ┌───────────────────┐  │    ├── C: ScrollView（flex-1, 列表滚动）
           │  │ 自然菜单 (opacity) │  │    └── BottomNav（底条，B 层内 flex 子元素）
           │  │ 乐器列表 Cards     │  │
           │  └───────────────────┘  │
  Z=5      ├─────────────────────────┤  E: 磨砂背板（fixed inset-0, scroll 后 backdrop-blur）
  Z=0      └─────────────────────────┘  D: 轮换图（fixed inset-0, 全屏背景）
```

| 层 | Z-index | 定位 | 背景 | 职责 |
|----|---------|------|------|------|
| D | 0 | `fixed inset-0` | 轮换图 + 背景色 | 视觉底层，全屏轮换背景 |
| E | 5 | `fixed inset-0` | `透明 → backdrop-blur-md` | 滚动后提供统一磨砂背板 |
| B+C | 100 | `fixed top-94px bottom-0` | `overflow:hidden` | 裁剪内容 + 包底条 |
| 粘连菜单 | 10004 | `fixed top-62px` | `bg-transparent` | menuStuck 时接管菜单可见性 |
| A | 10003 | `absolute top-0` | `bg-transparent` | 始终透明搜索条（**必须高于滑动层 10002**，否则点击被手势层吞掉；#2354） |
| 滑动层 | 10002 | `absolute top-0 h-240` | 透明 | banner 滑动/点击手势捕获；滚动后 `zIndex` 降为 0 以让位 |

**两端实现对照（#2354 同步后）**：

| 层 | H5（`src/pages/Home.jsx`） | weapp（`src/pages-weapp/Home.jsx`） |
|----|:---:|:---:|
| 粘连菜单 | 10004 | 10002（与滑动层同值，切换靠 opacity，不叠加） |
| 搜索条 | 10003 | 10003 |
| 轮换图滑动层 | 10002（滚动后 0） | 10002（滚动后 0） |

> 搜索条在任何一端都必须 **严格高于滑动层**，否则顶部 240px 带内的点击会先被手势层接走（#2354 weapp 真机现象：点搜索栏无响应、触发 banner 滑动）。

---

## 二、关键技术

### 2.1 B 层裁剪容器：`overflow:hidden` + `pointer-events:none`

**问题**：列表向上滚动时，卡片内容透过透明的搜索条和菜单条可见。

**思路历程**：
1. 第一阶段：各层独立毛玻璃（A/B/C 各自 `backdrop-blur-md`），导致多叠毛玻璃视觉怪异
2. 第二阶段：统一磨砂层 E + 纯色遮挡，颜色过重不自然
3. 第三阶段：`clip-path` 动态裁剪，坐标计算复杂且与 `transform` 存在渲染管线顺序问题
4. **最终方案**：B 层作为裁剪容器，`overflow:hidden` 从物理上阻断超出菜单下缘的内容

**实现**：

```jsx
// B 层：裁剪容器
<View className="fixed left-0 right-0 z-[100] flex flex-col"
  style={{ top: '94px', bottom: 0, overflow: 'hidden', pointerEvents: 'none' }}>

  // C 层：ScrollView（显式恢复触摸事件接收）
  <ScrollView className="flex-1 overflow-y-auto"
    style={{ pointerEvents: 'auto' }}>
    ...
  </ScrollView>

  // BottomNav 在 B 层内，不受裁剪影响
  <BottomNav ... />
</View>
```

**核心技巧**：
- `pointer-events: none` 让 B 层本身不拦截触摸事件，事件穿透到 ScrollView
- ScrollView 上显式 `pointer-events: auto` 恢复触摸接收
- BottomNav 放在 B 层内部作为 flex 子元素，确保不被列表遮挡

### 2.2 菜单跟手吸附（#2066）

**问题**：菜单初始位于 banner 底部下方，随列表滚动上移，滚到 `menuTop`（搜索条下方）后停住不再移动。旧实现把停止阈值硬编码为 `100 + stickyMenuHeight`（=148px 的猜测值），与真实 banner 底（由 `aspect_ratio` 推导）不一致，导致：
- banner 实际比 148px 高时，菜单在 banner 内就停住，出现"菜单悬在 banner 中间 + 下方留白割裂"
- banner 比 148px 矮时，菜单在 banner 底部就停住，永远到不了搜索条下方
- 菜单在 B 层（`overflow:hidden`）内被裁切，滚动到裁切线就消失

**方案**：菜单改为 B 层**外**的 `position:fixed` 单层，跟手位移量由真实 banner 底推导，且不随列表滚动做条件渲染切换。

```
menuTravel = max(0, bannerBottom - menuTop)      // 菜单跟手总行程
menuScroll = min(scrollY, menuTravel)             // 已滚位移，上限即行程
top = menuTravel === 0 ? menuTop                  // banner 不足一屏：直接停靠
                        : max(0, bannerBottom - menuScroll)   // 跟手：贴 banner 底上移，到顶停 menuTop
```

**实现**：

```jsx
// bannerBottom：由当前 banner 的归一化比例推导实际底边，依赖变化才重算（#3874）
// normalizeBannerAspectRatio：缺失/0/非法比例回退 750/456；BannerImage 缺失/0
// 比例按默认比例宽图 widthFix 渲染，不得进入 heightFix 全屏拉伸分支。
const bannerBottom = useMemo(() => {
  const fallbackBottom = menuTop + 100 + stickyMenuHeight
  if (banners.length === 0) return fallbackBottom
  return computeBannerBottom({
    aspectRatio: banners[normalizedBannerIdx]?.aspect_ratio,
    windowWidth: getWindowSize().width,
    viewportHeight: getViewportHeight(),
    fallbackBottom,
  })
}, [banners, normalizedBannerIdx, menuTop, stickyMenuHeight])

// 跟手行程 = banner 底到停靠位的距离，同时充当 ScrollView 内占位 spacer 高度
const menuTravel = Math.max(0, bannerBottom - menuTop)

// onScroll：位移上限 = 行程（不再用硬编码 100+48）
const ms = Math.min(newY, menuTravel)
if (ms !== menuScrollRef.current) { menuScrollRef.current = ms; setMenuScroll(ms) }

// B 层外固定菜单（memo 子组件 HomeMenu），z-10004 > 搜索条 z-10003 > 滑动层 z-10002
<HomeMenu menuTravel={menuTravel} menuTop={menuTop} bannerBottom={bannerBottom}
          menuScroll={menuScroll} stickyMenuHeight={stickyMenuHeight} ... />
```

**关键点**：
- 菜单 `top` 在 B 层**外**（`position:fixed`），不受 B 层 `overflow:hidden` 裁切
- 行程由真实 `bannerBottom` 推导，消除 148px 硬编码猜测；无 banner 时回退 `menuTop + 100 + stickyMenuHeight`，banner 比例缺失/0 时按默认比例 `750/456` 计算底边（#3874），与 `BannerImage` 归一化口径一致
- 滚动阈值与 spacer 高度**共用 `menuTravel`**，保证"菜单停住"与"列表留白结束"同刻发生，不会出现菜单已停但仍有空白（或反之）的错位
- 菜单包成 `memo` 子组件 `HomeMenu`：滚动中 `menuScroll` 每帧变化，仅该子树重渲染，Banner/列表大块不参与
- 不使用条件渲染或双层 `opacity` 切换（`{menuStuck && ...}` 会引发 ScrollView 内容高度突变与回弹，见 4.3）

### 2.3 E 层统一磨砂背板

**问题**：搜索条、菜单条、列表背景各自毛玻璃 → 叠加视觉怪异。

**方案**：单一 E 层覆盖全视口，滚动时转为磨砂，为所有透明层提供统一模糊背景。

```jsx
<View className={`fixed inset-0 z-[5] transition-colors duration-300
  ${scrolled ? 'bg-[#5A3B24]/15 backdrop-blur-md' : 'bg-transparent'}`} />
```

**优势**：
- 仅一层 `backdrop-blur`，渲染性能好
- 滚动时统一模糊 D 层轮换图，列表卡片白色背景自然凸显
- 未滚动时不模糊，轮换图清晰可见

### 2.4 轮换图 D 层

**特点**：
- `fixed inset-0 z-0`，全屏背景
- 轮换图盒子 = 屏宽 × 屏高，无限循环（clone n+2 模式，过了最后一张回到第一张）
- 高图（图片 ratio > 屏幕 ratio）：100% 屏高居中，左右区域填充数据库 `bg_color`
- 扁图（图片 ratio < 屏幕 ratio）：100% 屏宽置顶严格贴边（无 margin/padding），下方区域填充数据库 `bg_color`
- 圆点 `scrollY > 0` 时隐藏

**滑动切换**：

```jsx
// 透明触摸拦截层：z-60 覆盖轮换图区域
<View className="absolute top-0 left-0 right-0 z-[60]" style={{ height: 240 }}
  onTouchStart={e => { bannerTouchStartXRef.current = e.touches[0].clientX }}
  onTouchEnd={e => {
    const diff = e.changedTouches[0].clientX - bannerTouchStartXRef.current
    if (Math.abs(diff) > 50) {
      // 滑动切换
    } else {
      // 点击跳转 banner 链接
    }
  }}
/>
```

**自动轮播**：`setInterval` 每 4 秒切换，`useEffect` 管理生命周期。

### 2.5 搜索条 A 层

搜索条始终透明，无自身背景。滚动后搜索框微调边框透明度以适应 E 层磨砂背景：

```jsx
<View className="absolute top-0 left-0 right-0 z-[10003] pt-3 pb-2 px-6">
  <View className={`w-[250px] h-[42px] mx-auto rounded-full flex items-center px-4 shadow-sm
    ${scrolled
      ? 'bg-white/20 backdrop-blur-sm border border-white/10'
      : 'bg-white/10 backdrop-blur-sm border border-white/30'}`}>
    ...
  </View>
</View>
```

### 2.6 首页价格排序（#2355）

吸顶分类行右侧提供三态价格排序胶囊，H5 与 weapp 语义一致：

`价格⇅`（默认，原序）→ `价格↑`（升序）→ `价格↓`（降序）→ `价格⇅`。

**取数与分页**
- 默认模式保持 §七 的 50 条/页无限滚动。
- 价格模式同样**50 条/页无限滚动**，但排序由服务端承担：请求带 `sort=price_asc|price_desc`（#3047 交付的 `GET /api/public/instruments` 契约），前端只按 `page/total` 翻页；按 `id` 去重、过滤 `archived/lost`，请求序号防竞态。
- **卡片投影与压缩（#2995）**：首页默认模式、价格模式与 `loadMore` 统一追加 `fields=summary`（`HOME_LIST_FIELDS` 单一常量），服务端只返回 10 个卡片键且 `images` 最多 1 项；publicGroup 对 `Accept-Encoding: gzip` 透明压缩响应。其余排序/分页/缓存/回顶/回退语义不变。
- 价格模式 `loadMore` 与默认模式同一分页路径（首屏 1 个请求，滚动续页同样带当前 `sort` 与 `fields=summary`）。
- 首屏取数失败不提交任何结果：恢复切换前模式与原列表，并 toast「排序失败，请重试」。

**排序归属（#3048）**
- 排序的**唯一 owner 是服务端**（三类分段：可租且有价 → 可租无价 → 非可租；稳定序 `sn,id`；缺省 `created_at DESC`）。
- 前端不再持有第二套排序实现：`sortHomeInstruments` 与全量页计划 `planPriceFetchPages` 已删除，避免双份排序漂移（#2355 红线）。
- 前端保留的职责只有「排序价展示」：`getHomeDisplayPrice`（阶梯最低日均价，缺失回退 `daily_rate_cents`）。
- 排序期望序列的唯一夹具是 `backend/testdata/public_instruments_price_sort.json`（#3047 交付），前端只读不复制。

**卡片载荷白名单（#2993）**
- 服务端 `fields=summary`（#2995）先做同样的卡片投影（10 键、`images` 最多 1 张）；前端结果入库前仍用 `trimHomeInstrument` 裁剪到 11 键白名单（`id/sn/name/category_name/level_name/cover_image/thumbnail/images/daily_rate_cents/pricing/stock_status`）作防御性兜底（`images` 归一为最多 1 张，卡片只用 `images[0]`）。
- `pricing` / `daily_rate_cents` / `stock_status` **必须保留**，否则排序价会与卡片展示价脱钩（#2355 红线）。服务端投影与 publicGroup gzip 压缩共同降低传输体积，前端裁剪降低 setData/内存与解析开销。

**实例缓存与失效（#2993 / #3048）**
- 键 = `tenant|category_id|sort`（价格模式带 `asc|desc` 后缀，默认模式为空后缀即旧形态 `tenant|category_id`）；TTL 60s、LRU 3 条，缓存放组件实例 `useRef`，命中后 **0 请求**。
- 键必须含 mode（#3048 D3）：服务端排序后 asc/desc 的首屏内容不同，键不含 mode 会让两种模式互相命中 → 显示错误顺序。
- 失效：weapp 返回页面（`useDidShow` 非首次）先 `clear()` 再重取；H5 离开即卸载 → 重挂载天然失效；默认模式（50 条/页）每次成功取数后 `clear()`。数据新鲜度上界 = 60s。

**计时点（#2993，默认关闭）**
- `storage.home_perf = '1'` 时记录 `t0_sort_click` / `t1_pages_loaded` / `t2_sorted` / `t3_rendered` 并输出单条 `[home-perf]` 日志（真机 vConsole / Remote Debug 可读）；关闭时零日志、零副作用，不上报、不落 storage。

**排序口径（服务端，前端只做展示）**
- 分段与稳定序由服务端承担（#3047）：`stock_status === 'available'` 优先，非可租整体在后；可租组内按展示价排序，无有效价在升序/降序都最后；同价按 `sn, id` 元组稳定排序。
- 前端**不再参与排序**：卡片展示调用 `frontend-mobile/src/utils/homeSort.js` 的 `getHomeDisplayPrice`（优先阶梯最低日均价，缺失回退 `daily_rate_cents / 100`，round 2 位），其取值必须与服务端排序键一致，否则展示价与顺序脱钩（#2355 红线）。
- 排序状态仅保存在组件 state；跨一级/二级分类保留，页面重挂载恢复默认。每次成功切换后列表回顶（H5 `ScrollView` ref；weapp 顶部 spacer + `scrollIntoView`）。

**尺寸**
- 菜单左右 padding 16px、高度 48px；胶囊 52×32、`right: 8`、垂直居中、`zIndex: 2`。
- 分类可视宽度 `computeMenuAvailWidth(windowWidth) = windowWidth - 2*16 - 52`（375→291，320→236），不新增第三行。

### 2.7 首页分类行与默认分类（#3080）

首页吸顶分类行**没有「全部」项**：首项即第一个一级分类，默认视图固定落在该分类上（H5 `pages/Home.jsx` 与 weapp `pages-weapp/Home.jsx` 同构）。

**默认分类解析**
- 分类集合来自 `GET /api/public/categories`，服务端已按 `sort ASC, created_at ASC` 排序 → 前端**不重排**；默认分类 = 响应里第一条 `parent_id` 为空的一级分类。
- URL/页面参数给的 `category_id` 在集合内（含二级分类）→ 直接作为过滤条件（二级由后端展开后代）；不在集合内（已删除/非法）→ 回落默认分类，且不改写 URL（刷新幂等）。
- 默认分类**不写入 URL**（H5）；用户主动点任一分类（含第一个）才写 `?category_id=`。weapp 无 URL，显式选择保存在页面实例 state（`switchTab` 返回保留、`reLaunch` 重新解析）。

**取数门控（`categoryState`：`loading` / `ready` / `empty` / `failed`）**
- `loading`：分类请求未返回前**不发乐器列表请求**（含首屏 effect 与滚动触底的续页请求 `loadMore` 两条取数入口，避免先拉全库再切分类的闪现）；分类行渲染 4 根 `72×16` 灰条占位，列表区复用既有骨架，菜单外层高度仍为 48px（不改内容高度，防回弹）。
- `ready`：按 `activeCategoryId` 取数，首屏**恰好 1 个**列表请求（分类只拉一次，不随分类切换重复拉取）。
- `failed`（请求异常 / `code != 20000` / `list` 非数组）：回退全库（请求不带 `category_id`）+ 分类行右侧 `分类加载失败` 轻提示，列表照常可用。
- `empty`（成功但没有一级分类）：显示 `暂无分类`，**不发**乐器请求，不回退全库。

**空态文案（三分支，不得合并）**

| 状态 | 文案 |
|------|------|
| 分类集合为空 | `暂无分类` |
| 当前分类下无可用乐器 | `该分类暂无可用乐器` |
| 回退全库且为空 | `暂无乐器` |

**其他不变项**
- 二级菜单保留 `← 返回 / 全部 / 子分类…`，点「全部」仍按父分类过滤；进入二级自动选中父分类的行为不变。
- 分页与取数口径不变：默认模式 50/页无限滚动，价格模式 `sort=price_asc|price_desc` 服务端排序 50/页；实例缓存键 `tenant|category_id|sort` 的 `category_id` 取**已解析**的分类。
- 取消「全部」后用户不再有「浏览全库」入口（需求层变化，Owner 已确认，见各端用例文档）。


---

## 三、滚动状态管理

```jsx
const [scrollY, setScrollY] = useState(0)
const scrolled = scrollY > 0        // 控制圆点隐藏、E 层磨砂
const menuStuck = scrollY >= 150    // 控制菜单粘连切换
```

**关键常量**：

| 常量 | 值 | 含义 |
|------|-----|------|
| 搜索条高度 | 62px | `pt-3`(12) + `h-[42px]`(42) + `pb-2`(8) |
| 菜单自然位置 | 240px | B 层顶(94) + spacer(146) |
| B 层顶部 | 94px | 搜索条(62) + 菜单高(~32) |
| menuStuck 阈值 | 150px | 早于 B 裁切点(146) 4px |

---

## 四、常见误区与规避

### 4.1 不要用 `position:fixed` 的 ScrollView

`fixed` 定位 ScrollView 会导致内部触摸滚动失效。B 层用 `fixed` 包围 ScrollView，ScrollView 内部用 `flex-1` 或 `absolute`。

### 4.2 不要用 `clip-path` + `transform`

两者在 CSS 渲染管线中的处理顺序不确定，裁剪可能在变换之前，导致坐标错误。用 `overflow:hidden` 包裹更简单可靠。

### 4.3 不要动态改变内容高度

隐藏菜单时用 `opacity-0` 而非条件渲染（`{!condition && <Element/>}`），后者会导致 ScrollView 内容高度突变、`scrollY` 反弹、菜单闪烁来回切换。

**#1540 不变量的新实现（#2343）**：ScrollView 内容必须始终高于视口，否则短列表重载会触发原生滚动复位。weapp 端不再使用固定底部垫片，改为外层内容容器 `minHeight = viewport + 1`（`boxSizing: border-box`）+ `paddingBottom = 实测底栏高度`（`#bottom-nav` 的 `boundingClientRect().top`，失效回退 60）。这样既保留「内容 > 视口」，又保证探底后内容止于 tabBar 上沿、无法继续上滑。

### 4.4 `pointer-events: none` 会继承到子元素

B 层设置 `pointer-events:none` 后，其子元素也会失去触摸事件。必须显式给需要滚动的子元素设置 `pointer-events: auto`。

### 4.5 sticky 定位在 ScrollView 内部可能偏移

Taro 的 ScrollView 组件内部使用 CSS sticky 时，定位基准是 ScrollView 自身视口而非外层容器。当 ScrollView 在一个 offset 不为 0 的容器内时，需计算偏移量。

### 4.6 不要硬编码滚动阈值（#2066）

菜单跟手行程必须由**真实 banner 底**（`bannerBottom`，由归一化 `aspect_ratio` 经 `computeBannerBottom` 推导；缺失/0/非法比例回退默认 `750/456`）减去停靠位 `menuTop` 得出，不能写死 `100 + stickyMenuHeight`（148px 猜测值）。硬编码值只在"banner 底恰好等于该猜测值"时正确：高 banner 会让菜单悬在 banner 中间，矮 banner 会让菜单提前停住。

同理，滚动位移上限（`Math.min(newY, ...)`）与 ScrollView 内占位 spacer 高度必须**引用同一个 `menuTravel`**，否则会出现"菜单已停但列表仍有空白"或"空白已结束菜单还在动"的错位。

---

## 五、文件结构

```
frontend-mobile/src/pages/Home.jsx
├── InstrumentCard      # 乐器卡片子组件（getHomeDisplayPrice 统一展示价）
├── parseImages()       # 图片解析工具
├── MenuContent()       # 菜单条子组件（支持触摸滑动 + 价格排序胶囊）
└── Home()              # 首页主组件

frontend-mobile/src/utils/homeSort.js
├── SORT_MODE / SORT_LABEL / SORT_QUERY  # 三态 ↔ 服务端 sort=price_asc|price_desc
├── SORT_PAGE_SIZE / HOME_CARD_FIELDS
├── nextSortMode()                       # 三态循环
├── computeMenuAvailWidth()
├── getHomeDisplayPrice()                # 卡片展示价（排序由服务端承担）
├── shouldFetchNextPage()
├── normalizeHomeInstrumentPages()
└── trimHomeInstruments() / trimHomeInstrument()

frontend-mobile/src/pages-weapp/Home.jsx
├── MenuContent()       # 菜单条子组件（支持触摸滑动）
├── HomeMenu()          # 固定跟手菜单（memo，滚动中仅此子树重渲染，#2066）
└── Home()              # 首页主组件
```

> **卡片价格语义（#1842 / #3181）**：`InstrumentCard` 价格优先取阶梯最低日均价
> （`utils/pricing.js` `getMinTierDailyRateYuan`：解析 `/public/instruments` 返回的
> `pricing.tiers[].daily_rate`（单位元）取 min）并以小字「起」后缀（`/日起`）；
> `pricing` 无档位/解析失败时回退 `daily_rate_cents` 基准日租（不加「起」）。
> H5（`pages/Home.jsx`）与 weapp（`pages-weapp/Home.jsx`）同一语义，改动需双端同步。
> #2355/#3048 起两处卡片统一调用 `utils/homeSort.js` 的 `getHomeDisplayPrice`；价格排序由
> 服务端承担（`sort=price_asc|price_desc`），前端不再持有第二套排序实现。
>
> **tiers 的来源（#3181）**：`pricing` 是服务端**读时计算**的产物——`tiers` 由
> `base_daily_rate` 列（或 `pricing_overrides.daily_rent`）+ **当前**商户定价配置
> 派生，缺配置行按内置 0/20/40% 模板。因此**配置变更即时生效**（无需逐件修改乐器），
> 且 `instruments.pricing` 里的历史快照（如旧 base 冻结下来的 135/114.75/101.25）
> **不参与**展示与排序。卡片最低档 = 详情档位表最低档（同源），排序价与卡片价同值。


---

## 六、扩展指南

### 添加新的前置覆盖层

在 E 层之前插入新层，设置对应 Z-index：
```jsx
<View className="fixed inset-0 z-[3]" style={{ ... }}>
```

### 修改裁切位置

改变 B 层的 `top` 值和 spacer 高度：
```jsx
// B 层 top
style={{ top: 'NEW_VALUEpx', ... }}

// Spacer
<View style={{ height: 'NEW_VALUEpx' }}></View>

// menuStuck 阈值相应调整
const menuStuck = scrollY >= (NEW_SPACER + 4)
```

### 适配不同底条高度

修改 B 层内 BottomNav 的 `py-2` 或整体高度，B 层会自动适配（`flex-col` 布局）。

---

## 七、首页乐器列表分页（无限滚动，#2139）

首页乐器列表默认每页 50 条；上划触底**自动加载下一页**（无限滚动），而非一次性取全部。

**取数**
- `fetchInstruments(page, append)`：`page>1` 时 `setInstruments(prev => [...prev, ...list])`，否则替换；**按 `id` 去重**。
- `hasMore = page * 50 < total`（`total` 取 `/public/instruments` 响应的 `data.total`）。
- 独立 `loadingMore` 状态（不复用初始骨架屏 `loading`）。
- 客户端 `archived/lost` 过滤作用于**累积数组**。
- 切分类 / 切租户 → 重置 `page=1` 并替换。

**触底检测（跨端差异）**
- 复用两端已有的 `ScrollView.onScroll`（H5 读 `e.detail ?? e.target`；weapp 读 `e.detail`）。
- 判断 `scrollTop + viewport ≥ scrollHeight − 300`（统一阈值 `LOAD_MORE_THRESHOLD=300`）：
  - **weapp**：不再使用固定底部垫片（#2343），阈值直接对真实 `scrollHeight` 计算。
  - **H5**：无 spacer，同样不减。
- **不用** `useReachBottom`（列表在嵌套 `ScrollView` 内）；首页**保留**上述自有 300px 口径（两端已等价，保持不改）；**新增页面**一律用 `onScrollToLower`（2026-12 起 H5 由 `src/taro-shim.js` 的 `ScrollView` 组件合成，默认 50px、可 `lowerThreshold` 覆盖，见 `docs/spec/ui/ui.md` §2.1a）。

**footer（加载中 / 已全部加载）**
- 固定高度 24px + `opacity` 切换；**禁止 `&&` 条件渲染**（滚动路径中 DOM 插删会引发回弹，见 §4.3）。
- 置于列表后；weapp 外层内容容器由 `minHeight = viewport + 1` 与 `paddingBottom = 实测底栏高度` 收口。

**约束**：无原生 HTML 标签；不新增 weapp 样式禁区类；`lineHeight` 用字符串。

---

*适用于：需要背景层 + 滚动内容层 + 透明覆盖层的复杂列表页面。核心思想：Z 轴分解 + overflow:hidden 裁剪 + pointer-events 穿透 + 双层菜单切换。*

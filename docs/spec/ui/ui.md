# TuneLoop UI 设计文档

> 版本: v2.4 (会员系统: 会员级别管理 + 返点配置 + 折扣政策 + 引导页 + 结算页 + 逾期告警)
> 最后更新: 2026-09-11（§1.6 日期与时间显示规范·强制）
> 覆盖度: 15/16 项（features.md）；未实现 1 项：白标化（后端 brand-config 契约已就绪，PC 渲染层未接入，#2956）
> fence 示例代码首行若写文件路径，必须指向仓库中真实存在的文件；未实现的示例必须在首行标注 doc-example: illustrative 并写明原因（未实现/已废弃）与需求来源（scripts/check-doc-paths-3018.sh 校验）

> **乐币政策公共口径（#3578）**：仅 rent/renewal 可使用乐币；乐币只抵扣券后租金（`R_after_coupon`，比例取下单快照 `points_policy_snapshot`，1 乐币 = 1 元、整点使用），押金、物流费、补缴（`payment_shortfall`）、维修（`repair`）、定损（`damage`）、丢失赔偿（`loss`）、会员费（`membership`）、罚金（`overdue_penalty` 等）一律禁止；押金不含乐币；正常返还只退押金，不涉及退乐币；提前归还按 `R_after_coupon_actual × ratio_snapshot` 重算超额退点；取消订单全额退还实际使用乐币为独立合法路径；`refund_records` 中 `method=wechat_pay` 仅承载实际微信现金退款，乐币退还单列 `method=gift_points`；前端展示按 §2.14a 四段式分账展示契约与 §1.8 文案颜色语义，退款记录按渠道分组「现金退款 / 乐币退还 / 其他」分列，禁止跨账户混合「退款合计」或把乐币面值与现金相加（旧「退款合计」口径 superseded）。

---

## 一、设计原则

### 1.1 白标化适配 (White-labeling)

- **后端契约已就绪**：`GET /api/common/brand-config` 返回 `primary_color` / `logo_url` / `brand_name` / `support_phone`（契约见 `docs/spec/api/api.md` §3.1）。
- **PC 渲染层当前未接入**：仓库内没有品牌配置 Provider 组件，也没有任何 `--brand-primary` / `--brand-logo-url` 的写入方；App 与页面均不读取该端点（原 `BrandProvider` + 未路由的 `pages/Login` 已删除：#2956）。
- **接入渲染需先定义**：主题色 / Logo / 名称的落点（哪些页面）、品牌标识来源（`client_id` 或租户）、加载态与首屏阻塞策略——属产品/设计决策，定义后另立 Issue 实施。

### 1.2 状态色规范

#### Instrument 状态
```css
:root {
  --status-available: #10B981;     /* Green - 可租 */
  --status-rented: #3B82F6;        /* Blue/Indigo - 租赁中 */
  --status-maintenance: #F59E0B;   /* Orange - 维修中 */
  --status-archived: #9CA3AF;      /* Gray - 已下架 */
  --status-lost: #6B7280;          /* Dark Gray - 已丢失 */
}
```

#### Order 状态
```css
:root {
  --order-reserved: #3B82F6;       /* Blue - 已预约 */
  --order-paid: #F97316;           /* Orange - 待发货 */
  --order-pending-shipment: #F97316; /* Orange - 待发货 */
  --order-in-transit: #06B6D4;     /* Cyan - 运输中 */
  --order-shipped: #10B981;        /* Green - 已发货 */
  --order-in-lease: #6366F1;       /* Indigo - 租赁中 */
  --order-returning: #EAB308;      /* Yellow - 归还中 */
  --order-returned: #9CA3AF;       /* Gray - 已归还 */
  --order-completed: #9CA3AF;      /* Gray - 已完成 */
  --order-cancelled: #EF4444;      /* Red - 已取消 */
  --order-expired: #EF4444;        /* Red - 超期 */
  --order-transferred: #8B5CF6;    /* Purple - 已过户 */
}
```

### 1.3 色彩与光感原则（员工端通用）

> 源自 #968 #960 个人中心和首页迭代。作为除首页和乐器详情页之外（员工订单列表/详情、维修工单、网点管理等）的总体 UI 设计指导。

- **全站主背景**：放弃纯白或死板灰色，采用高明度暖色（如 `bg-[#915F38]` 太妃糖棕 或 `bg-[#FDFBF7]` 浅杏色），营造乐器温润木质感。
- **高阶渐变应用**：页面头部使用暖色→白色纵向线性渐变（如 `bg-gradient-to-b from-[#FDF4E7] to-white`），利用色彩暗示视觉自然流动。
- **功能色点缀**：文本使用 `text-black font-black`（高对比纯黑）与 `text-[#C21838]`（复古暗红）。状态/气泡/标签使用高饱和度原色做局部提神。

### 1.4 容器与骨架原则（员工端通用）

- **大圆角通铺白卡片**：功能模块一律 `bg-white rounded-2xl shadow-sm`，模块间用 gap 内联（`space-y-3`=12px / `space-y-4`=16px 的语义）做视觉隔离，禁止在 className 中使用 `space-y-*`（weapp 端失效），禁止使用生硬边框黑线。
- **非对称截断贴边**：商品/信息/过滤卡片采用左侧精准控距（`pl-7`）、右侧直角贴边（`pr-0 rounded-l-2xl`），最大化屏幕空间。
- **防御性 Flex 盒模型**：
  - 核心文本：`min-w-0 flex-1 truncate` 防止长内容溢出。
  - 价格/金额：`flex-shrink-0 ml-auto whitespace-nowrap` 保证数字绝不换行。

### 1.5 路径与交互原则（员工端通用）

- **大 Tab + 状态金刚区**：复杂历史和状态追踪页面采用一级双轨制大 Tab + 下方图标过滤层，路径扁平化。
- **无缝条件渲染**：有数据时精美卡片、无数据时极简插画 + 跳转链接，闭环写在同一页面，保证视觉饱满度。
- **常驻功能绝对脱离**：底部导航条/结算面板作为独立 DOM 节点（`absolute bottom-0 z-50`），锁定外层视口（`h-screen overflow-hidden`），确保滚动时底盘不动。
- **底部安全区（#3700）**：底部自定义 TabBar / 固定操作区 / 底部弹层必须避开运行时底部系统安全区（Android 经典三键导航栏、iOS home indicator），功能区完整显示在系统导航栏上方、图标文字可见可点。weapp 由平台层从 `safeArea`/`safeAreaInsets` 运行时计算 bottom inset，经 `PageShell` 下发 CSS 变量 `--safe-area-bottom`，供 `BottomNav` 内联 padding 与 `.safe-area-pb` 底栏类（`calc(16px + var(--safe-area-bottom, env(safe-area-inset-bottom, 0px)))`）消费；H5 使用 `env(safe-area-inset-bottom)`（`viewport-fit=cover`）。手势导航（无三键导航栏）下 inset=0，禁止额外留白；禁止硬编码机型像素，必须按运行时可获得的窗口/安全区信息计算。使用 `100vh` / 固定高度容器 / 底部定位 / 自定义 TabBar 的页面必须同步扣除或补偿底部安全区，保证底部控件可见可点、页面内容可达。
- **内部滚动容器显式可滚动契约（#3370，用户可见契约；族清单单一来源见 #3370）**：凡在「固定视口高度 + `overflow:hidden`」根层（`h-screen` / `height:100vh`）内承载滚动内容的容器，必须在**容器自身**显式写明 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`，三项缺一即不可滚。H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，`ScrollView` 即普通 `div`（`vite.config.mjs` 的 alias 生效），`scrollY` / `showScrollbar` 不生效；`minHeight: 0` 不可省（flex 列子项默认 `min-height: auto`，只加 `overflowY` 仍会被内容撑高）。weapp 侧用原生 `<ScrollView scrollY>` 自带滚动，**两端用户可见结果须等价**（内容区滚动、页首/底栏不动；机制差异登记见 `docs/cases/h5-weapp-differences.md` §7）。

### 1.6 日期与时间显示规范（强制）

> 来源：预生产实测反馈（2026-09-11，维修记录展示）。**所有面向用户的日期时间展示统一使用北京时间（UTC+8）+ 中文格式；禁止 `MM-DD` / `MM-DD HH:mm` / `YYYY-MM-DD` 等连字符格式。**

- **时区**：固定北京时间（Asia/Shanghai，UTC+8），不依赖设备时区/locale——设备在其他时区不得显示设备本地时间或英文日期（UTC+8 处理参考 `frontend-mobile/src/utils/format.js` 的 `formatBeijingDateTime`）
- **日期时间**：
  - 当年：`M月D日 HH:mm`（例：`9月11日 14:30`）
  - 跨年：`YYYY年M月D日 HH:mm`（例：`2025年12月31日 09:05`）
- **仅日期**：
  - 当年：`M月D日`（例：`9月11日`）
  - 跨年：`YYYY年M月D日`（例：`2025年12月31日`）
- **日志/记录/时间线行**：正文一行 + `<时间> · <操作人>` 一行；系统生成显示「系统」（沿用 `OrderTimeline` 的两行结构，时间格式按本节替换）
- **禁止**：`09-11`、`09-11 14:30`、`2026-09-11` 等连字符格式出现在任何用户可见展示文本（移动端 H5/weapp + PC 管理后台）。表单日期控件与机器可读数据（API 载荷/数据库/导出文件）不受此限。
- **迁移义务**：存量 `formatDisplayDate`（移动端 18 文件 45 处）、`formatLogTime`（8 处日志行）等连字符格式使用点按本规范逐步迁移；**新代码禁止使用产生连字符日期的格式函数**。

### 1.7 展示名口径（个人昵称 / 组织昵称 / 个人姓名，#3299）

> 来源：#3297（Owner 2026-12-11 需求变更）。API 侧语义见 `docs/spec/api/api.md` §1.8；本节只定义**用户可见展示**的裁决口径。

| 场景 | 典型页面 | 展示名 | 回退顺序 | 禁止 |
|------|----------|--------|----------|------|
| 工作场景（员工/商户视角） | 人员管理列表、成员详情、订单处理、日志/时间线的「操作人」、通知 | 组织昵称 | 组织昵称 → 个人姓名（`users.name`）→ 用户名 | **不得**展示个人昵称 |
| 顾客场景（顾客自身视角） | 顾客「我的」、订单详情、维修工单、评价、通知 | 个人昵称 | 个人昵称（`users.nickname`）→ 个人姓名 → 用户名 | **不得**展示组织昵称（即使该商户已设） |

**规则（强制）**

- **顾客在商户内查看自己的订单等顾客侧场景按顾客口径**：判定依据是「这是谁在看的场景」（受众），不是「请求里有没有租户上下文」。
- **前端不得自拼 `nickname || name`**（或任何等价回退）：展示名一律使用后端按受众解析后返回的字段；前端只负责渲染。
- 同一页面出现「工作场景操作人 + 顾客昵称」两类主体时，必须分别按各自受众解析，不得用同一套回退。

### 1.8 结算展示文案与颜色语义（#3711）

> 适用范围：所有结算 / 定损 / 补缴 / 退款相关页面与通知（§2.11 / §2.14 / §2.14a / §2.14b / §2.18 / §3.12 / §3.33）。本节与 §2.14a 为同一展示契约。

**标题与术语（强制）**
- 结算分账标题固定为「乐币明细」「现金明细」；不得使用「乐币账户」「现金账户」。
- 损坏赔偿统一写「损坏赔偿」（不得使用「定损费」「赔偿费」等别名）。
- 用户面页面与通知文案不写「仅」字，只描述实际存在的状态与项目。
- 乐币文案统一「消耗 / 退还」：点数不带负号，并同时展示点数与面值；精确样例：`消耗 1 点（面值 ¥1.00）`、`退还乐币 9 点（面值 ¥9.00）`。
- 「乐币明细」行固定为 `使用乐币` / `本单消耗` / `退还乐币`。

**六色语义表（强制）**

| 语义 | 色值 | 适用内容 |
|------|------|----------|
| 黑色（中性事实与总额） | `#000000` | 合同租金、实际租金、实际应付合计、合计实付、非零已收现金、消耗乐币 |
| 灰色（明细 / 零值） | `#71717a` | 明细、面值、括号说明、零值 |
| 绿色（优惠 / 退还） | `#16a34a` | 优惠券抵扣、退还乐币、应退现金、已退现金 |
| 红色（收费 / 扣款 / 需补缴） | `#ef4444` | 损坏赔偿、逾期费、应补缴现金 |
| 蓝色（链接 / 可点击） | `#2563eb` | 仅链接与可点击文案，不用于金额 |
| 橙色（状态） | `#f59e0b` | 待补缴、结算处理中、处理中 |

**禁止文案（强制）**
- 不得把乐币面值与现金相加为「退款合计」「净额」（旧口径 superseded，见 §2.14a.6）。
- 不得同时展示「应退现金」与「应补缴现金」。
- 不得使用旧混合数字「应退 ¥7」「应退款 ¥9」（旧展示口径，不得再出现）。

---

## 二、用户端（微信小程序）

### 2.1 页面架构

```
/pages
├── index/                          # 首页
│   ├── index.wxml
│   ├── index.wxss
│   └── index.js
├── instrument/
│   └── detail/                     # 乐器详情
│       └── detail.wxml
├── order/
│   ├── confirm/                    # 订单确认
│   ├── list/                       # 订单列表
│   └── detail/                     # 订单详情
├── maintenance/
│   ├── apply/                      # 维修工单申请
│   └── progress/                   # 维修工单进度
├── site/
│   └── detail/                     # 【新增】网点实境
├── certificate/
│   └── preview/                    # 【新增】证书预览
└── user/
    ├── index/                      # 个人中心
    ├── leases/                     # 租约管理
    ├── favorites/                  # 我的收藏
    └── addresses/                  # 地址管理
```

---

### 2.1a 跨端渲染基本准则（Taro H5 + 微信小程序）

> 来源：#1096《Text 垂直堆叠》反复修复 + #1122 同模式修复。Taro 的双端编译存在 CSS 行为差异。

| 准则 | 说明 | 反例 | 正例 |
|------|------|------|------|
| **每一行文本必须包 `<View>`** | Taro 的 `<Text>` 在 H5（Vite）端渲染为 `<span>`（inline），不会垂直堆叠。必须用 `<View>` 包裹才能利用 CSS 间距 | `<Text>行1</Text><Text>行2</Text>` → 横排挤在一起 | `<View><Text>行1</Text></View><View><Text>行2</Text></View>` → 垂直排列 |
| **列表间距用 gap 内联，永远不用 `margin-bottom`** | Tailwind 的 `space-y-*` 在 weapp（postcss wxsCompat）端被删除、对 Taro 的 `<Text>` 不生效；`margin-bottom` 依赖 `mb-*` 在 H5 端 `<Text>` 上可能被忽略 | 在父容器上写 `space-y-2`（weapp 失效）或 `<Text>` 子项用 `mb-*` | 父容器内联 `gap`（`gap:'8px'`），每个子项为 `<View>` 包裹 |
| **不依赖 `<Text>` 的 `margin` 类** | Taro H5 模式下 `<Text>` 的 `mb-*`/`mt-*` 等 margin 类可能被浏览器忽略；weapp 端 `space-y-*` 已被删除 | `<Text className="mb-3">` | 用外层 `<View>` 的 padding 或内联 `gap` 控制间距 |
| **`flex-row` 与 `flex flex-row` 的区别** | `flex-row` 在 Tailwind 中仅设置 `flex-direction:row`，不启用 `display:flex` | `<View className="flex-row">` → 不生效 | `<View className="flex flex-row">` |
| **`min-h-0` 防止 flex-1 溢出** | flex 子项默认 `min-height: auto`，阻止 `flex-1` 的子项收缩 | ScrollView 的 `flex-1` 推到底条以下 | ScrollView 加 `flex-1 min-h-0 overflow-y-auto` |
| **定高 ScrollView 必须显式 `overflowY`（H5）** | H5 端 ScrollView 即普通 `div`（`src/taro-shim.js`），`scrollY` 不生效；容器自身已限高（`h-screen` / `calc(100vh - Npx)`）时若只写 `scrollY`，内容溢出框外、退化成整页（document）滚动，与 weapp 原生框内滚动不等价 | `ScrollView scrollY className="h-screen"`（无 `overflowY`） | `ScrollView scrollY className="h-screen" style={{ overflowY: 'auto', WebkitOverflowScrolling: 'touch' }}`（#3377：会员中心 / 注册 / 发票） |
| **横向滚动条必须用 `<ScrollView scrollX>`** | 横向滚动容器的唯一写法是 `<ScrollView scrollX>`：H5 由 `src/taro-shim.js` 的 `ScrollView` 提供 `overflowX: 'auto'` + `overflowY: 'hidden'` + `-webkit-overflow-scrolling: 'touch'` + `maxWidth: '100%'` 契约，weapp 走原生 `<scroll-view scroll-x>`；内容用 `whitespace-nowrap`。**禁止**在页面手写 `overflowX` / `overflow-x-auto` 或把 chips 行塞进普通 `<View>`（单一 owner：#3381） | `<ScrollView scrollX className="px-4 py-2">` 内层手写 `overflowX: 'auto'`；或页面用普通 `<View className="overflow-x-auto">` 承载 chips 行 | `<ScrollView scrollX className="px-4 py-2"><View className="flex gap-2 whitespace-nowrap">…</View></ScrollView>`（契约由 shim 统一提供，调用点零改动） |
| **ScrollView 触底加载必须用 `onScrollToLower`** | 触底分页的唯一写法是 `onScrollToLower`（weapp 原生 `bindscrolltolower`；H5 由 `src/taro-shim.js` 的 `ScrollView` 组件用 `onScroll` + 距底 ≤ `lowerThreshold`（默认 50px）合成，prop 可覆盖）。禁止每页手写阈值；页面守卫只用自己列表的加载状态（`hasMore` / `loadingMore`），不得复用无关的 `loading` | 各页自行 `onScroll` + 魔法阈值（4 份重复判定，新页面继续踩坑）；守卫依赖别的列表的 `loading` | `onScrollToLower={() => { if (hasMore && !loadingMore) setPage(p => p + 1) }}`（首页 `Home.jsx` 的 300px 自有口径为历史实现，保持不改） |
 | **输入框宽度不得 `100% + padding` 组合** | 小程序 `box-sizing` 默认 `content-box`（#1514），`width:100% + padding` 总宽溢出、文字贴边 | `width:'100%'` + `padding:'0 12px'` + `boxSizing:'border-box'` | `width:'100%'` + 明确的 `paddingLeft/paddingRight`，不依赖 boxSizing |
| **操作按钮高度基准** | weapp 端 Taro `<Button>` 原生默认样式（padding/margin）干扰 Tailwind `py-*` 推算高度（#归还页/#1865） | `py-1.5 text-xs` → 高度≈字体 | 主操作 48px / 次要·行内 40-44px，内联 `height` + `margin:0` + flex 居中，禁止仅靠 `py-*` |
| **ScrollView 内边距范式** | weapp 子元素仍按屏宽 100% 计算，ScrollView 自身 padding 不砍子元素宽度（#1514/#1865） | `<ScrollView className="px-4">` → 内容贴右缘 | padding 移到 ScrollView **内部**普通 `<View style={{padding:'0 16px', boxSizing:'border-box'}}>` 承载 |
| **表单字段必须有明确垂直间距** | 多字段表单（昵称/手机/邮箱）字段间须显式间距，避免粘连（#1588） | 字段容器 `marginBottom: 0` 或依赖浏览器默认 | 每字段容器 `marginBottom: 20` + 标签 `marginBottom: 6` |
| **微信昵称控件不得用于可编辑昵称** | `type="nickname"` 是微信强制昵称选择器，锁死输入、无法自定义（#1588） | 编辑资料昵称框用 `type="nickname"` | 普通 `Input`，微信昵称仅作默认值预填 |
| **多个键值对须分行分列显示** | 表单多字段不得挤在一行，须分行分列清晰展示（#1588） | 昵称/手机/邮箱连续堆叠 | 每字段独立行 + 明确标签 + 间距 |
| **小程序页面不得自定义页首/回退按钮** | weapp 有原生导航栏（标题 + 返回），页面内再写页首/回退按钮属重复（#1511/#1513 与 AGENTS.md 方法论 7） | 手写 `<Button onClick={navigate(-1)}>` + `ArrowLeft` 页首 | `pages/` 共享 jsx 用 `{!env.isMiniProgram && (...)}` 包裹仅 H5 显示；`pages-weapp/` 独有 jsx 直接删除 |
| **多步流程须用独立页面（步骤视图不得页内切换）** | 多步流程用页内 state 切步骤视图 → weapp 原生返回与页内返回语义不一致、且重复页首（#2217） | 单页 `if (step) return <StepView/>` 步骤切换 | 每步独立页面/路由（H5 路由 + weapp 独立页 + 薄壳）；见 `AGENTS.md`「前端多步流程：独立页面原则」 |

**⚠️ weapp 样式禁区**（详见 `AGENTS.md` §weapp 样式禁区规则，#1831）：`space-y/x`、分数类（`w-1/2` 等）、变体类（`active:`/`hover:` 等）、透明度类（`bg-x/80`）、任意值类（`text-[10px]`/`bg-[#hex]` 等全部含 `[` 类）在 weapp 端被 postcss wxsCompat **静默删除**。内联写法参考：间距 `gap:'12px'`、宽度 `width:'50%'`、居中 `top:'50%'+transform:'translateY(-50%)'`。存量归 #1832 收敛，新代码禁止新增。

**⚠️ 内联边框必须同时写 `borderStyle: 'solid'`**：weapp 端没有 Tailwind preflight 的 `border-style` 重置，只写 `borderWidth` + `borderColor` 会静默不渲染（H5 靠 preflight 才可见，#2834 / #2837）。新增代码由 `scripts/check-inline-border-style.sh` 扫描（`borderWidth` 为正数且 ±8 行内无 `borderStyle` 即判红）。

---

### 2.1b React Mobile App 路由表（Vite 模式）

**组件**: `frontend-mobile/src/App-H5.jsx`

### 2.1c Taro 小程序路由表（Taro 模式）

**框架**: Taro v4.2.0，页面注册在 `src/app.config.ts`。

**已注册的 Taro 专有页面**（带独立 `index.tsx` 入口，`app.config.ts` 中注册）：

| 路由 | Taro 页面组件 | 对应 Vite JSX 组件 |
|------|--------------|-------------------|
| `pages/home/index` | `src/pages/home/index.tsx` | `Home.jsx` |
| `pages/detail/index` | `src/pages/detail/index.tsx` | `Detail.jsx` |

**双端兼容页面**（`.jsx` 文件使用 `@tarojs/components`，Vite 通过 taro-shim 映射，Taro 原生编译）：

| 文件 | 对应路由 | 说明 |
|------|---------|------|
| `Booking.jsx` | `/booking/:instrumentId` | 预约 |
| `Cart.jsx` | `/cart` | 购物车 |
| `Checkout.jsx` | `/checkout/:instrumentId` | 确认订单 |
| `Home.jsx` | `/` | 首页 |
| `Detail.jsx` | `/instrument/:id` | 乐器详情 |
| ~~`LeaseHistory.jsx`~~ | ~~`/leases`~~ | 已移除（#2187 孤儿页清理） |
| ~~`MaintenanceProgress.jsx`~~ | ~~`/staff/maintenance/:id`~~ | 已移除（#1886 遗留维保废弃） |
| `MessageDetail.jsx` | `/messages/:id` | 消息详情 |
| `Messages.jsx` | `/messages` | 消息列表 |
| ~~`MyContracts.jsx`~~ | ~~`/contracts`~~ | 已移除（#2188 孤儿页清理） |
| `MyLeases.jsx` | `/my-leases` | 我的租赁 |
| `MyService.jsx` | `/my-service` | 我的售后 |
| `OrderDetail.jsx` | `/order/:id` | 订单详情 |
| `PaymentComplete.jsx` | `/payment/complete` | 支付完成 |
| `Profile.jsx` | `/profile` | 个人中心 |
| `ReceiveConfirm.jsx` | `/receive/:orderId` | 确认收货 |
| `ReceivingInterface.jsx` | `/staff/receiving` | 收货界面 |
| `RepairScan.jsx` | `/staff/repair-scan` | 转出中转处理（#1888 勘误：原「维修扫码」描述不符实际） |
| `MyRepairs.jsx` | `/my-repairs` | 维修中心（扫码入口+维修列表） |
| `RepairWorkflow.jsx` | `/repair` | 维修工作流（多面板） |
| `CreateRepairRequest.jsx` | `/create-repair` | **已删除（#2055）** |
| `RepairRequestDetail.jsx` | `/repair-request/:id` | 维修工单详情 |
| `ReturnConfirm.jsx` | `/return/:orderId` | 归还确认 |
| `ShippingInterface.jsx` | `/staff/shipping` | 发货界面 |
| ~~`SiteDetail.jsx`~~ | ~~`/site/:id`~~ | 已移除（#2189 孤儿页清理） |
| `StaffInstrumentDetail.jsx` | `/staff/instrument/:id` | 员工乐器详情 |
| `StaffInstrumentForm.jsx` | `/staff/instrument/new` | 员工乐器表单 |
| `StaffInstruments.jsx` | `/staff/instruments` | 员工乐器管理 |
| ~~`StaffOrderDetail.jsx`~~ | `/staff/orders/:id` | 已移除死壳（#2191）；该路由由 `OrderDetail.jsx` 承载 |
| `StaffOrders.jsx` | `/staff/orders` | 员工订单管理 |
| `StaffDeliverConfirm.jsx` | `/staff/deliver` | 员工代收货确认（`shipped`；`PUT /api/warehouse/orders/:id/delivery`） |
| `StaffReceiveConfirm.jsx` | `/staff/receiving/:orderId` | 员工归还接收确认（`returning`；`PUT /api/warehouse/orders/:id/return-inspect`） |
| `Success.jsx` | `/success` | 成功页 |

**迁移状态**: 所有 29 个 `.jsx` 页面已完成 HTML 标签迁移（`<div>`→`<View>`等），可通过 Vite（taro-shim 映射）和 Taro（原生编译）双构建。Taro 专有页面（`index.tsx`）与 Vite 页面（`*.jsx`）共存。

**详细架构说明**: `docs/topics/wechat/weapp.md`

#### antd-mobile 兼容性说明

`package.json` 中依赖 `antd-mobile@^5.42.3`，但该库基于 DOM API（`document.createElement`、CSS-in-JS 等），在 Taro 小程序环境不可用。

- **当前状态**: 源码中无页面直接 `import` antd-mobile 组件，该依赖仅保留供 Vite H5 模式使用
- **小程序策略**: 如需移动端 UI 组件，应使用 Taro 兼容方案（如 `taro-ui`、`@antmjs/vantui` 或自定义组件）
- **Vite H5 策略**: antd-mobile 正常可用（依赖 DOM API，Vite 构建为浏览器环境）

| 路由 | 组件 | 认证 | 说明 |
|------|------|------|------|
| `/` | `Home` | 可选 | 首页（乐器浏览） |
| `/instrument/:id` | `Detail` | 可选 | 乐器详情 |
| `/order/:id` | `OrderDetail` | 必须 | 顾客订单详情 |
| `/profile` | `Profile` | 必须 | 个人中心 |
| `/cart` | `Cart` | 可选 | 购物车 |
| `/receive/:orderId` | `ReceiveConfirm` | 必须 | 确认收货 |
| `/return/:orderId` | `ReturnConfirm` | 必须 | 归还 |
| `/staff/orders` | `StaffOrders` | 必须 | 员工订单管理（含搜索+扫码） |
| `/staff/orders/:id` | `StaffOrderDetail` | 必须 | 员工订单详情 |
| `/staff/instruments` | `StaffInstruments` | 必须 | 员工乐器管理 |
| `/staff/instrument/:id` | `StaffInstrumentDetail` | 必须 | 员工乐器详情 |
| `/staff/instrument/new` | `StaffInstrumentForm` | 必须 | 新建乐器 |
| `/staff/shipping` | `ShippingInterface` | 必须 | 发货界面 |
| `/staff/receiving` | `ReceivingInterface` | 必须 | 收货界面 |
| `/staff/receiving/:orderId` | `StaffReceiveConfirm` | 必须 | 归还接收确认 |
| `/staff/deliver` | `StaffDeliverConfirm` | 必须 | 员工代收货确认 |

**移动端员工乐器页面角色边界（#3571）**：移动端按 #3568 管理角色边界收口，唯一判据为 `frontend-mobile/src/hooks/useInventoryManagerRole.js`（读取 `GET /api/users/me` 的 `business_role`，可管理白名单 `merchant_admin`/`site_admin`，fail-closed，不本地持久化）：
- `StaffInstruments.jsx` 仅管理角色显示「丢失 / 恢复」入口，非管理角色不渲染该按钮。
- 丢失三页（`InstrumentLossManage` / `InstrumentLossRegister` / `InstrumentLossDetail`）非管理角色直达渲染「无权限访问该页面」（`data-testid="loss-no-permission"`），不渲染台账/表单/恢复控件且不发起丢失相关 API 请求；管理角色保持既有行为。
- `StaffInstrumentForm.jsx` 非管理角色隐藏「租金设置」整块（第一阶梯日均价/物流费/押金/逾期日费输入），提交 `POST /api/instruments` 的请求体不含 `base_daily_rate`/`pricing` 等价格键；管理角色保持既有价格输入与提交行为。
- `StaffInstrumentDetail.jsx` 非管理角色隐藏「租赁设置」价格块，不渲染 `¥0.00` 兜底价格；基础信息与动作条保持既有行为，管理角色继续显示价格块。

---

### 2.1d 轮播图实现参考（Home.jsx / Detail.jsx）

### 无限循环轮播（clone + transitionEnd 模式）

**原理**：渲染 n 张真图片 + 首尾各一克隆图（共 n+2 张），自动/手动滑动到达克隆位置时触发 `transitionEnd` 瞬间跳回真图位置，实现无缝循环（无倒带）。

**关键 state**：
- `currentBanner` — 当前 `displayIndex - 1`。值域 `-1` ~ `n`。`-1` 为 clone-last 位，`n` 为 clone-first 位
- `jumpReset` — 是否正在执行复位跳。为 `true` 时 `transition: 'none'`（瞬间跳），复位完成后 `setTimeout(50ms)` 恢复 transition

**transition 驱动**：
```jsx
transition: jumpReset ? 'none' : 'transform 0.5s ease-in-out'
```
> ⚠️ **常见 Bug**：不要在渲染时用 `currentBanner === -1 || currentBanner === n` 判断来设 `transition: 'none'`——这会导致 transitionEnd 永不触发、轮播卡死在 clone 位置。必须用独立 `jumpReset` state 控制。

**transitionEnd 复位逻辑**：
```jsx
onTransitionEnd={() => {
  if (currentBanner === -1) {
    setJumpReset(true)
    setCurrentBanner(n - 1)
    setTimeout(() => setJumpReset(false), 50)
  } else if (currentBanner === n) {
    setJumpReset(true)
    setCurrentBanner(0)
    setTimeout(() => setJumpReset(false), 50)
  }
}}
```

**自动轮播定时器**：
```jsx
setInterval(() => {
  setCurrentBanner(prev => prev >= n ? 0 : prev < n - 1 ? prev + 1 : n)
}, 4000)
```
> `prev >= n` 安全阀：HMR 或异常时 state 残留在 clone 位，自动拉回。

**圆点指示器**：用归一化索引 `r = currentBanner < 0 ? n-1 : currentBanner >= n ? 0 : currentBanner` 代替直接 `currentBanner`。

### 拖拽/滑动支持（Home.jsx）

**层级**：
| Z | 元素 | pointer-events | 说明 |
|----|------|----------------|------|
| 10004 | 粘连菜单外层（H5） | auto | 最高，menuStuck 时接管菜单 |
| 10003 | 搜索栏外层 | `none`（容器）/ `auto`（输入框） | **必须高于 swipe 层**，否则点击被手势层吞掉（#2354） |
| 10002 | `<div>` swipe 层 | auto（默认） | banner 滑动/点击捕获；滚动后降至 0 让位（#1540） |
| 100 | 菜单+列表剪切层 | `none` | 穿透 |
| 5 | 磨砂背景 | `none` | 穿透 |

> **两端一致性（#2354）**：H5 `src/pages/Home.jsx` 与 weapp `src/pages-weapp/Home.jsx` 的搜索层均为 `10003`，滑动层均为 `10002`。weapp 粘连菜单为 `10002`（与滑动层同值，靠 opacity 切换、不叠加），H5 为 `10004`。

**鼠标/触摸事件**：
- 必须用原生 `<div>` 而非 Taro `<View>`——H5 模式下 Taro View 不转发 `onMouseDown`/`onMouseUp`
- 鼠标用 `onMouseDownCapture`（capture 阶段从 document 往下，swipe 在 DOM 序中先于 clip 层，故先截获）
- 触摸保留 Taro View 的 `onTouchStart`/`onTouchEnd`（正常转发）
- 阈值 `abs(diff) > 50px` 触发翻页，≤50px 视为点击

### 菜单文字可读性（Home.jsx）

**问题**：轮播图背景深浅不一，菜单文字难以辨认。

**方案**：三层防护确保文字在任何背景图上可读：
1. **Z=1 渐变遮罩**：`linear-gradient(to bottom, rgba(0,0,0,0.55) → transparent)` 覆盖顶部 240px
2. **MenuContent 容器背景**：`bg-black/20`（半透明黑色直角背景）
3. **文字样式**：白色 `text-white` + `textShadow: '0 1px 4px rgba(0,0,0,0.6)'`

**菜单层级**（对齐 `docs/topics/frontpage.md` §2.2）：
- 自然菜单：ScrollView 内，`scrollY < 130` 时可见，`scrolled={false}`
- 粘连菜单：Z=10001, `top:102px`，`menuStuck`（≥130）时接管
- 搜索栏：`top:60px`，文字统一白色 + 阴影

**数据源**：
- `Home.jsx`：`GET /public/banners` → `banners[]`（`image_url`, `bg_color`, `link_url`, `title`, `aspect_ratio`）；`aspect_ratio` 缺失/解码失败/缺省时后端返回默认比例 `750/456`（#3874），前端 `aspect_ratio <= 0`/缺省必须按默认比例宽图 `widthFix` 渲染，禁止进入 `heightFix` 全屏拉伸分支
- `Detail.jsx`：`GET /public/instruments/:id/display-media` → `displayMedia.images[]`（媒体 key 列表）

### 轮播图宽高比

- `Detail.jsx` 乐器展示图：3:4（`height = width × 4/3`）

---

### 2.2 首页 (`/pages/index`)

> **实际实现**：已从原设计重构为五层 Z 轴架构，详见 [`docs/topics/frontpage.md`](../../topics/frontpage.md)。
>
> **乐器列表分页（#2139）**：每页 50 条 + 上划触底无限滚动（`hasMore = page*50 < total`），详见 `frontpage.md` §七。

**布局结构**:
```html
<view class="container">
  <!-- LBS 网点地图卡片 -->
  <view class="site-map-card" bindtap="navigateToNearbySites">
    <map 
      latitude="{{userLat}}" 
      longitude="{{userLng}}"
      markers="{{nearbySites}}"
      style="width: 100%; height: 120px;"
    />
    <text class="site-card-title">查看附近可租网点 (1.5km内)</text>
  </view>

  <!-- 分类入口 -->
  <scroll-view class="category-nav" scroll-x>
    <view class="category-item" wx:for="{{categories}}">
      <image src="{{item.icon}}" />
      <text>{{item.name}}</text>
    </view>
  </scroll-view>

  <!-- 限时推荐 (高亮大师级) -->
  <view class="recommend-section">
    <text class="section-title">🎯 限时推荐</text>
    <view class="instrument-card" wx:for="{{recommendInstruments}}">
      <image class="card-cover" src="{{item.cover}}" />
      <view class="card-info">
        <text class="card-title">{{item.name}}</text>
        <text class="card-level tag-master">大师级</text>
        <text class="card-price">¥{{item.rent}}/月</text>
      </view>
    </view>
  </view>

  <!-- 快捷功能区 -->
  <view class="quick-actions">
    <view class="action-item" bindtap="navigateToOrders">
      <icon type="order" />
      <text>我的订单</text>
    </view>
    <view class="action-item" bindtap="navigateToMaintenance">
      <icon type="repair" />
      <text>维修服务</text>
    </view>
    <view class="action-item" bindtap="contactCustomerService">
      <icon type="service" />
      <text>联系客服</text>
    </view>
  </view>
</view>
```

**交互说明**:
- 网点地图卡片：点击跳转至 `/pages/site/detail?id=xxx`
- 分类入口：点击筛选对应品类乐器
- 推荐卡片：点击跳转乐器详情页

#### 首页价格排序入口（Home.jsx，#2355）

吸顶分类行右侧固定「价格」三态胶囊，H5（`pages/Home.jsx`）与 weapp（`pages-weapp/Home.jsx`）一致：

| 项 | 规格 |
|----|------|
| 状态/文案 | `价格⇅`（默认）→ `价格↑`（升序）→ `价格↓`（降序）→ `价格⇅` |
| 尺寸 | 52×32px，`right: 8px`，垂直居中，`zIndex: 2` |
| 菜单 | 左右 padding 16px、高度 48px，不新增第三行 |
| 分类宽度 | `windowWidth - 2*16 - 52`（375→291，320→236） |
| 禁用 | 初始加载、排序加载中、空列表时禁用（灰显） |
| 回顶 | 每次成功切换排序后列表回到顶部 |
| 数据 | 默认模式与价格模式请求统一带 `fields=summary` 卡片投影（10 键、`images` ≤1 项，服务端 publicGroup 对 gzip 透明压缩）；价格模式带 `sort=price_asc\|price_desc` 服务端排序、50/页无限滚动；默认模式 50/页无限滚动；失败回退原模式与原列表 |
| 跨分类 | 排序状态保留并按当前模式重载；页面重挂载恢复默认 |

#### 首页分类行与默认分类（Home.jsx，#3080）

吸顶分类行的首项与默认落点（H5 `pages/Home.jsx` 与 weapp `pages-weapp/Home.jsx` 同构）：

| 项 | 规格 |
|----|------|
| 分类行首项 | 第一个一级分类（`parent_id` 为空、服务端 `sort` 升序的第一条）；**没有「全部」项** |
| 默认落点 | 无 `category_id`（或该 id 已不在分类集合）进入 → 落到第一个一级分类，列表请求带 `category_id=<默认分类>` |
| URL 语义（H5） | 默认分类**不写入** URL；主动点任一分类（含第一个）写 `?category_id=`；二级分类深链原样保留；失效 id 回落默认分类但不改写 URL |
| 页面实例（weapp） | 无 URL，显式选择保存在页面实例 state：`switchTab` 返回保留，`reLaunch` 重新解析默认 |
| 取数门控 | 分类请求未返回前**不发乐器请求**（含首屏与滚动触底的续页请求 `loadMore`，避免先拉全库再切分类的闪现）；分类行渲染 4 根 72×16 灰条占位，列表区复用既有骨架 |
| 分类请求失败 | 回退全库（请求不带 `category_id`）+ 分类行右侧 `分类加载失败` 轻提示，列表照常可用 |
| 分类集合为空 | 显示 `暂无分类`，**不发**乐器请求 |
| 空态文案 | 分类内无乐器 → `该分类暂无可用乐器`；回退全库且为空 → `暂无乐器`（三分支不得合并） |
| 二级菜单 | 保留 `← 返回 / 全部 / 子分类…`，点「全部」按父分类过滤（既有行为不变） |
| 分页与排序 | 不变：默认 50/页无限滚动；价格模式 `sort=price_asc\|price_desc` 服务端排序 50/页 |

> 取消「全部」= 用户不再有「浏览全库」入口（需求层变化，Owner 已确认）。

#### 浮动购物车入口（Home.jsx，#2962）

首页右下角浮动购物车入口的身份可见性（用户可见契约，H5 `pages/Home.jsx` 与 weapp `pages-weapp/Home.jsx` 同源规则）：

| 项 | 规格 |
|----|------|
| 位置 | 右下角浮动胶囊（H5 `fixed bottom-24 right-4`；weapp `bottom: 96; right: 16`），标记 `data-testid="home-cart-entry"` |
| 顾客（`role=USER`、无 `oid`/`tid`） | 渲染入口，点击进 `/cart`（未登录先登录回跳） |
| 游客（无 token） | 渲染入口，点击触发登录分流 |
| 员工身份（`utils/role.js` 的 `isStaffRole()` 为真：`oid`/`tid` 非空 **或** 角色非 `USER`/`GUEST`） | **不渲染**（DOM 不存在，不是 `opacity`/`display:none`）；`handleCartClick` 同时短路返回 |
| 判定来源 | JWT claims（`isStaffRole()`），**不读** `/users/me` 的 role 快照（缓存可能滞后） |

> 购物车是顾客域功能：员工身份即使同一自然人曾有顾客身份，也不得看到/进入购物车（详见 §2.7「身份可用范围」）。

---

### 2.3 乐器详情页 (`/pages/instrument/detail`)

**布局结构**:
```html
<view class="instrument-detail">
  <!-- Banner 轮播图 -->
  <swiper class="image-swiper">
    <swiper-item wx:for="{{bannerImages}}">
      <image src="{{item}}" mode="aspectFill" />
    </swiper-item>
  </swiper>

  <!-- 视频播放器 (数据来源: GET /api/public/instruments/:id/display-media → data.video) -->
  <view wx:if="{{video}}" class="video-section">
    <video src="{{video.url}}" poster="{{video.thumb_url}}" controls />
  </view>

  <!-- 海报图片 (数据来源: instrument.poster，宽度限制 750px 适配微信) -->
  <image wx:if="{{instrument.poster}}" src="{{instrument.poster}}" mode="widthFix" style="max-width:750px" />

  <!-- 基础信息 -->
  <view class="info-section">
    <text class="instrument-name">{{instrument.name}}</text>
    <text class="instrument-brand">{{instrument.brand}}</text>
    <view class="level-badge level-{{instrument.level}}">
      {{instrument.level_name}}
    </view>
  </view>

  <!-- 服务权益对比浮层 (核心) -->
  <view class="service-comparison">
    <text class="section-title">📊 服务权益对比</text>
    <view class="comparison-table">
      <view class="table-header">
        <text class="header-item">权益项</text>
        <text class="header-item level-entry">入门级</text>
        <text class="header-item level-professional">专业级</text>
        <text class="header-item level-master">大师级</text>
      </view>
      <view class="table-row" wx:for="{{serviceItems}}">
        <text class="row-item service-name">{{item.name}}</text>
        <text class="row-item {{item.entry ? 'included' : 'excluded'}}">
          {{item.entry ? '✓' : '✗'}}
        </text>
        <text class="row-item {{item.professional ? 'included' : 'excluded'}}">
          {{item.professional ? '✓' : '✗'}}
        </text>
        <text class="row-item {{item.master ? 'included-highlight'}}">
          {{item.master ? '✓ 免费' : '✗'}}
        </text>
      </view>
    </view>
  </view>

  <!-- 规格选择器 -->
  <view class="spec-selector">
    <text class="selector-label">规格选择</text>
    <view class="spec-options">
      <view 
        class="spec-option {{selectedSpec == item.id ? 'active' : ''}}"
        wx:for="{{specs}}"
        bindtap="selectSpec"
        data-id="{{item.id}}"
      >
        {{item.name}}
      </view>
    </view>
  </view>

  <!-- 租期选择器 -->
  <view class="term-selector">
    <text class="selector-label">租期选择</text>
    <view class="term-options">
      <view 
        class="term-option {{selectedTerm == item.months ? 'active' : ''}}"
        wx:for="{{terms}}"
        bindtap="selectTerm"
        data-months="{{item.months}}"
      >
        <text>{{item.months}}个月</text>
        <text wx:if="{{item.discount < 1}}" class="discount-tag">
          {{item.discount * 10}}折
        </text>
      </view>
    </view>
  </view>

  <!-- 免押开关 (核心) -->
  <view class="deposit-section">
    <view class="deposit-switch">
      <text>信用免押金</text>
      <switch 
        checked="{{depositFreeEnabled}}" 
        bindchange="toggleDepositFree"
        disabled="{{!userDepositEligible}}"
      />
    </view>
    <view class="deposit-amount {{depositFreeEnabled ? 'crossed-out' : ''}}">
      押金 ¥{{instrument.deposit}}
    </view>
    <view wx:if="{{depositFreeEnabled}}" class="deposit-waiver">
      已免除 ¥{{instrument.deposit}}
    </view>
  </view>

  <!-- 计费汇总 -->
  <view class="pricing-summary">
    <text class="summary-label">首月租金</text>
    <text class="summary-value">¥{{calculatedRent}}</text>
    <text class="summary-label">押金</text>
    <text class="summary-value">{{depositFreeEnabled ? '¥0' : '¥' + instrument.deposit}}</text>
    <view class="summary-total">
      <text>合计</text>
      <text class="total-amount">¥{{totalAmount}}</text>
    </view>
  </view>

  <!-- 底部 CTA -->
  <view class="bottom-bar">
    <block wx:if="{{instrument.stock_status === 'in_stock'}}">
      <button class="btn-cart" bindtap="addToCart">🛒 加入购物车</button>
    </block>
    <button class="btn-primary" bindtap="createOrder">立即租用</button>
  </view>
</view>
```

**购物车交互**:
- **加入购物车**：乐器状态为 `in_stock` 时，底部操作栏并排显示"加入购物车"和"立即租赁"按钮
- **已加入状态**：已加入购物车时按钮显示「已加入购物车」（灰色，不可点击）；再次点击跳转购物车页
- **加入动画**：点击加入后不弹窗，🛒 浮动图标执行 scale(1→1.25→1) 弹跳动画（300ms）
- **购物车存储**：用户隔离 key：游客 `cart` / 已登录 `cart_{user_id}`

**核心交互**:
1. **服务权益对比**：动态高亮当前选中级别的免费项
2. **免押开关**：信用达标用户可开启，押金实时划线免除
3. **租期联动**：选择12个月自动显示95折标签
4. **实时计价**：所有选择联动更新合计金额

---

### 2.4 网点实境页 (`/pages/site/detail`) 【新增】

**布局结构**:
```html
<view class="site-detail">
  <!-- 门店实拍图 -->
  <swiper class="site-images">
    <swiper-item wx:for="{{site.images}}">
      <image src="{{item}}" mode="aspectFill" />
    </swiper-item>
  </swiper>

  <!-- 基础信息 -->
  <view class="site-info">
    <text class="site-name">{{site.name}}</text>
    <view class="info-row">
      <icon type="location" />
      <text>{{site.address}}</text>
    </view>
    <view class="info-row">
      <icon type="phone" />
      <text bindtap="makePhoneCall">{{site.phone}}</text>
    </view>
    <view class="info-row">
      <icon type="clock" />
      <text>营业时间: {{site.business_hours}}</text>
    </view>
  </view>

  <!-- 在线导航 -->
  <button class="nav-btn" bindtap="openMap">
    导航去这里
  </button>

  <!-- 实时库存 -->
  <view class="stock-status">
    <text class="section-title">本店可租库存</text>
    <view class="stock-items">
      <view class="stock-item" wx:for="{{site.stock_status}}">
        <text class="instrument-name">{{item.name}}</text>
        <view class="stock-counts">
          <text class="available">可租: {{item.available}}</text>
          <text class="renting">在租: {{item.renting}}</text>
          <text class="maintenance">维保: {{item.maintenance}}</text>
        </view>
      </view>
    </view>
  </view>
</view>
```

**交互说明**:
- `makePhoneCall`: 一键拨打门店电话
- `openMap`: 调用微信内置地图导航

---

### 2.5 个人中心页 (`/pages/user/index`)

**布局结构**:
```html
<view class="user-center">
  <!-- 用户信息 -->
  <view class="user-header">
    <image class="avatar" src="{{user.avatar}}" />
    <text class="user-name">{{user.name}}</text>
    <text class="user-phone">{{user.phone}}</text>
    <view wx:if="{{user.is_shadow}}" class="shadow-badge">
      👻 IAM同步用户
    </view>
  </view>

  <!-- 租转售进度组件 (高光) -->
  <view class="ownership-progress-widget">
    <view class="progress-ring" style="--progress: {{progress}}%">
      <text class="progress-text">{{accumulated}}/12 个月</text>
    </view>
    <text class="progress-message">{{progressMessage}}</text>
    <button 
      wx:if="{{transferEligible}}" 
      class="cert-btn"
      bindtap="viewCertificate"
    >
      查看电子证书
    </button>
    <text wx:else class="countdown">预计 {{remaining}} 个月后获得所有权</text>
  </view>

  <!-- 快捷入口 -->
  <view class="quick-menu">
    <view class="menu-item" bindtap="navigateToLeases">
      <icon type="lease" />
      <text>租约管理</text>
    </view>
    <view class="menu-item" bindtap="navigateToFavorites">
      <icon type="star" />
      <text>我的收藏</text>
    </view>
    <view class="menu-item" bindtap="navigateToAddresses">
      <icon type="address" />
      <text>收货地址</text>
    </view>
    <view class="menu-item" bindtap="navigateToHelp">
      <icon type="help" />
      <text>帮助中心</text>
    </view>
  </view>
</view>
```

**核心样式**:
```css
/* 动态进度环 */
.progress-ring {
  width: 120px;
  height: 120px;
  border-radius: 50%;
  background: conic-gradient(
    var(--progress-rent) 0deg, 
    var(--progress-rent) calc(var(--progress) * 3.6deg), 
    #eee calc(var(--progress) * 3.6deg)
  );
  display: flex;
  align-items: center;
  justify-content: center;
}

.progress-ring::before {
  content: '';
  width: 80px;
  height: 80px;
  border-radius: 50%;
  background: white;
}
```

---

### 2.5a 个人中心-React实现 (Profile Page)

**路由**: `/profile`
**组件**: `frontend-mobile/src/pages/Profile.jsx`

#### 头部身份徽标（#2502）

- **员工上下文**：姓名下一行显示 `{商户名} · {网点名} · {职位}`（分隔符固定为 ` · `）。
- **数据源**：`GET /users/me` 的 `tenant_name`（后端按组织锚链解析 `merchants.name`，锚链与歧义口径见 `docs/spec/api/api.md` §2.4.1，#2734）与 `site_name`（JWT `oid` → `sites.name`，#2449）；前端不得自拼组织查询。
- **回退**：缺任一组织段 → 只显示另一项；两者都缺 → 只显示职位；**禁止**渲染 `undefined`/`null`，也禁止出现前导/尾随 ` · `。
- **职位标签**：`site_admin` → 管理员、`site_member` → 员工、`repair_technician` → 维修师傅（多角色以 ` · ` 连接）；`site_admin` **隐含 `site_member`**，不并列展示「管理员 · 员工」（#2838）；无匹配角色 → 员工；非员工 → 顾客。**#2849**：职位 = `role` ∪ 网点角色 ∪ `functional_roles`（单一 owner：`utils/identity.js`）；**商户级技师**（relation `role=repair_technician`、`fn_roles` 为空）显示「维修师傅」，不得回退成「员工」。
- **双端一致**：H5（`pages/Profile.jsx`）与 weapp（`pages-weapp/Profile.jsx`）同文案、同顺序，统一由 `frontend-mobile/src/utils/identity.js` 的 `identityBadgeText()` 产出（禁止页面各自拼口径）。weapp 多身份顾客的「顾客」徽标 H5 无（H5 无 `login_contexts`），登记为 `docs/cases/h5-weapp-differences.md` A23。
- **可见性（#2502 D6）**：徽标仅在员工上下文显示——JWT `role` 非空且非 `USER`/`GUEST`（与 weapp `isStaff`、后端 `GetBusinessRole` 同口径，`isStaffBadgeVisible()`）。遗留 token 即使 `oid`/`tid` 非空但 `role=USER`，两端都不得显示商户/网点名。
- **会员等级行可见性（#2117 / #3791）**：仅顾客上下文（`!isStaff`）且 `/users/me.membership_level_id` 非空时在头部显示 `membership_level_name || Level <id>`；员工/商户/网点登录点不显示该行。H5 与 weapp 两端一致（同一门控口径）；「会员中心」入口同样仅顾客显示（`!isStaff`）。

#### 顾客视图

当 `businessRole` 不是 `site_admin` 或 `site_member` 时显示：

**当前租赁区**:
- 显示活跃订单列表（状态：`reserved`/`paid`/`pending_shipment`/`in_transit`/`shipped`/`in_lease`/`returning`/`expired`）
- 订单卡片：订单号、状态标签、租期、逾期提醒、月租/押金
- 点击 → 跳转 `/order/:id`（订单详情页）

**租赁历史区**:
- 显示已结束订单（`returned`/`completed`/`cancelled`/`transferred`）
- 显示押金退还状态
- 点击 → 跳转 `/order/:id`

**金刚区（快捷入口）**（#2053 / #2177）:
- 顾客：`租赁记录` → `/my-leases`；`维修记录` → `/my-repairs`（列表含进行中 + 已完成筛选）；`待支付` → `/my-leases?status=reserved`；`租赁中` → `/my-leases?status=in_lease`（#2177 由原「待付款 / 服务中 / 维修中」调整为 4 项，顺序：租赁记录 / 维修记录 / 待支付 / 租赁中；#3804 将原入口文案 `服务中` 统一为 `租赁中` 以对齐筛选文案）
- 员工：`乐器管理` → `/staff/instruments`；`接收` → `/staff/receiving`；`发货` → `/staff/shipping`（中转网点成员另显示 `中转工作台`）
- **纯维修师**（`isPureTechnician`＝`repair_technician` 且无 site 角色，#2089）：`待报价`（角标=待报价数 → `/my-repairs?tab=service&group=pending_quote`）/ `维修中`（→ `/my-repairs?tab=service&group=working`）/ `已完成`（→ `/my-repairs?tab=service&group=done`）/ `系统通知` → `/messages`；工作台初始分组经 `group` 查询参数传递（白名单 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`，H5 与 weapp 共用）；无 `group` 或非法 group 回退首个非空组
- **员工兼师傅**（site 角色 + `repair_technician`，#2089）：员工项 + `待报价`（第 5 项，角标同上，→ `/my-repairs?tab=service&group=pending_quote`）；参数判定 roles 来自 `GET /site-members/me`（= 网点角色 ∪ JWT `fn_roles`，#2082）
- **历史可达性**：会员中心「历史记录」区（`租赁历史` → `/my-leases?status=completed`；`维修历史` → `/my-repairs?tab=service`，#2053）；承租历史亦经 `MyLeases`「已完成」Tab，维修历史亦经 `/my-repairs`「已完成」筛选
- **双端一致性（#2053 整改 / #2177 调整 / #3804 文案统一）**：H5 `pages/Profile.jsx` 与 weapp `pages-weapp/Profile.jsx` 各自实现，**两侧顾客金刚区一致**（租赁记录 / 维修记录 / 待支付 / 租赁中，4 项）；「租赁记录」由原抽屉「我的租赁」上移至金刚区，抽屉不再保留该行；weapp 访客（`isGuest`）灰态分支保持 3 项（待付款 / 租赁中 / 维修中；#3804 由 `服务中` 同步改名）不变

**订单详情页**（顾客，`/order/:id`）:

| 状态 | 按钮 | 行为 |
|------|------|------|
| `reserved` | 支付 | `POST /orders/:id/pay`（二次确认） |
| `paid`/`pending_shipment`/`in_transit` | 取消订单 | `POST /orders/:id/cancel`（二次确认） |
| `shipped` | 确认收货 | 跳转 `/receive/:id` |
| `in_lease`/`expired` | 归还 | 跳转 `/return/:id` |
| `expired` | — | 状态区上方红框显示逾期天数+累计费 |
| `returning` | — | "乐器归还中，等待验收" |
| `cancelled`/`completed`/`returned`/`transferred` | — | 终端描述 |

#### 员工视图

当 `businessRole` 为 `site_admin` 或 `site_member` 时显示：

**员工功能区**（权限门控）：

| 按钮 | 目标 | 所需权限 |
|------|------|---------|
| 乐器管理 | `/staff/instruments` | `instrument:read` |
| 订单管理 | `/staff/orders` | `order:read` |

权限检查方式（客户端 bitmask）:
```js
const mapping = JSON.parse(localStorage.getItem('permission_mapping') || '{}')
const cusPerm = parseInt(localStorage.getItem('user_cus_perm') || '0')
const has = (code) => { const b = mapping[code]; return b !== undefined && (cusPerm & (1 << b)) !== 0 }
```

API 来源：
- `GET /api/config/permissions` → `cus_perm_mapping`（权限位映射）
- JWT claims → `sys_perm` / `cus_perm`（用户权限位掩码）

---

**布局结构**:
```html
<view class="certificate-preview">
  <image 
    class="certificate-image" 
    src="{{certificate.preview_url}}" 
    mode="widthFix"
  />
  <view class="preview-actions">
    <button class="btn-download" bindtap="downloadPDF">
      下载PDF证书
    </button>
    <button class="btn-share" bindtap="shareCertificate">
      分享证书
    </button>
  </view>
</view>
```

**交互**:
- `downloadPDF`: 调用 `/api/user/ownership/:id/download` 获取PDF流
- `shareCertificate`: 调用微信分享API

---

### 2.6 注册会员 / 编辑资料 / 发票申请（#1787 / #1786）

#### 2.6.1 注册会员页（weapp `/pages-weapp/profile-complete/index` + H5 `/register`）

**路由**: weapp `pages-weapp/profile-complete/index`（薄壳）→ `ProfileComplete.jsx`；H5 `/register` → `Register.jsx`

**布局**（weapp 正反面一行 + 第二证件照单独一行；#3562 恢复第二证件类型选择）:

| 槽位 | side | 组件 | 说明 |
|------|------|------|------|
| 身份证正面 | `front` | `<IdPhotoUploader defer sessionUpload={{sessionId}}>` | 30% 宽，defer 模式（选图本地预览）；**必填**（#3162：不再有「学生证可豁免」分支） |
| 身份证反面 | `back` | 同上 | 30% 宽；同上 |
| 第二证件照 | `other` | 同上 | 选填；标题「第二证件照（可选）」；**第二证件类型必选**（四选项 Picker：学生证/教职工证/工作证/其他）；无介绍信上传控件（#3162 退役） |

**流程**（weapp 两阶段注册）:
1. 填写昵称/地址等 → 点击注册 → 创建 session 拿到 `session_id`；**实名证件前置校验**：身份证正/反面必填（#1924 取消学生证豁免）；已选/已传第二证件时必须选择第二证件类型（无类型提示「请先选择第二证件类型」并中止，创建的 session body 携带 `id_photo_other_type`）
2. 已选图槽位通过 `uploadPending()` 上传到会话级匿名端点 `POST /auth/registration-sessions/:id/id-photo`（无 token）；**空槽返回 `skip` 不计失败**（#1845：修复「仅传身份证仍弹上传失败」误报）
3. 真实上传失败 → 弹窗「{侧面}上传失败，可在注册后于『编辑资料』补传」[继续支付 / 重试]（**非静默**）
4. 成功 → 跳转支付页；支付回调 `completeRegistrationFromSession` 将照片转入 `users` 表；支付完成后回首页并提示「可稍后完成实名认证」（不强制进入核身页，见 §2.6.2a-1）

**按钮规范**: 提交按钮文本「注册并支付」（动词+宾语）；进行中「处理中...」（#1744 按钮规范）

> **会员费边界（Owner 2026-12-14 确认，#3499）**：本页（标准注册 / 员工自助「注册为顾客」与结算拦截「尚未注册会员」）**保留两阶段会员费支付、身份证照片、第二证件/实名提示**。**员工邀请入职**的扫码无账户分支**不得走本页的证件/实名/会员费步骤**，改走 §2.6.1a 的邀请专用简化注册页（免会员费）。

#### 2.6.1a 邀请专用简化注册页（员工邀请扫码，无绑定账户时，#3499）

**入口**：用户扫管理端邀请绑定二维码（目标预建账号 X）→ `/pages-weapp/bind/index` `wx.login` + `GET /auth/wx-accounts` 返回 **accounts=[]** → 不调用 `wechat-bind/confirm`，带 `bind_token` 进入本页。

**页面字段**：

| 展示 | 字段/控件 | 说明 |
|---|---|---|
| 展示 | 邀请提示（可选） | 可展示「注册后邀请加入 XX（商户名）· YY（网点名）」 |
| 输入 | **姓名（必填）** | 无姓名则后端 `40002` |
| 输入 | **手机号（必填）** | 校验格式；与预建 X 冲突由邀请注册接口处理（不得简单 409） |
| 输入（可省略/折叠） | 昵称（默认=姓名）、邮箱（选填） | 昵称默认取姓名；邮箱可省略 |
| 勾选 | **相关协议（必选）** | 复用 `AgreementCheckbox`；打开协议页/返回不得丢失 `bind_token` |
| 按钮 | **「注册并继续」** | 提交中「处理中...」；不得显示「支付会员费」 |

**禁止出现**：头像上传、收货地址、**身份证正反面、第二证件照、实名认证提示/审核说明**、会员费金额/优惠码/支付按钮。

**行为**：
1. 提交 → 创建 active 基础顾客账户 Y（授予 `customer` 零权限角色）+ 绑定当前微信 openid + 本地用户同步；**不收会员费、不要求证件/实名**（后端邀请注册接口，见 `api.md`）。
2. 成功后回 Bind 页（保留原 `bind_token`），Bind 页重新 `wx.login` → `wx-accounts` 已有 Y → `wechat-bind/confirm` 返回 `needs_merge` → 显示合并确认并合并 X→Y。
3. 注册中途退出 → 邀请仍为待扫码绑定；已注册但未合并 → 再次扫码直接进入合并确认。
4. 绑定 token TTL 必须覆盖注册填表/协议跳页耗时；过期显式提示重新生成二维码（已注册的 Y 保留）。

#### 2.6.1b 员工自助开顾客账户（既有流程，保留收会员费）

- 入口：账号选择页 `/account-select` 无顾客上下文时显示「**注册为顾客**」（点击当前跳 `/pages-weapp/profile-complete/index`），以及购物车/租赁拦截的「您尚未注册会员，要注册吗？」→ 标准 weapp 注册页。
- 该流程**走标准两阶段注册、需支付会员费**，不属于 §2.6.1a 邀请入职简化注册。
- 现状备注：后端 `POST /api/user/register-as-customer` 可给既有登录账号追加 `customer` 角色，但前端目前无调用；`AccountSelect.goRegister` 实际跳标准注册页（#3499 记录偏差）。

#### 2.6.2 编辑资料页（weapp `/pages-weapp/profile/edit/index` + H5 `/profile/edit`）

**路由**: weapp `pages-weapp/profile/edit/index`（薄壳）→ `EditProfile.jsx`（共享 .jsx）

**身份证照片区**（#1807 布局调整：正反面一行 + 第二证件单独一行；#3562 恢复第二证件类型选择）:

| 槽位 | side | 初始值 | 布局 | 行为 |
|------|------|--------|------|------|
| 正面 | `front` | `GET /users/me → id_photo_front` | 一行（~48%） | 即时上传/替换/删除（删除需二次确认，见下「上传/删除硬规则」） |
| 反面 | `back` | `id_photo_back` | 一行（~48%） | 同上 |
| 第二证件照 | `other` | `id_photo_other` | 单独一行（下方） | 即时上传/替换/删除；标题「第二证件照（可选）」；**身份证正反面任一为空时阻止上传**（不止提示，见下「上传/删除硬规则」） |

**上传/删除硬规则（#3160）**：

1. **上传失败文案来源**：非 2xx 响应必须**先解析响应体**再判定失败，并展示服务端 `message` 原文（如「请先上传身份证正反面，再提交第二证件」）；**禁止只显示通用**「证件照上传失败」类兜底串。响应体缺失/非 JSON（网关 502 HTML、空 body）或网络层错误才允许中文兜底，且 ASCII 原始错误（`Failed to fetch` / `NetworkError`）不得外溢给用户。
2. **删除二次确认（#3160/#3561）**：删除任一证件照必须二次确认，文案按 `has_unreturned_rental` 与认证/审核状态分档（§2.25）；有未归还乐器时**只提示**「您有乐器未归还，不允许删除」（不弹确认、不发 `DELETE`、保留预览）；取消时零副作用（不发 `DELETE`、不改本地预览）。
3. **删除失败不清空**：`DELETE /api/user/id-photo` 非 `20000` 或网络失败时，照片预览与上传态**不得**变化（仅 `code === 20000` 才清空），并给出中文原因（含后端 `409/40900`「您有乐器未归还，不允许删除」）；删除成功后必须清除该槽的上传失败态，否则保存门禁会永久阻断。
4. **删除成功刷新（#3561/#3823）**：删除成功后刷新 `GET /api/users/me`，同步 `face_verified` / `id_verify_status`（重置为 `none`/未认证）、`id_photo_other_status`（第二证件转 `none`）、`id_photo_other_type`（**保留用户所选类型**）与 `has_unreturned_rental`；已认证绿卡/待审提示随服务端权威状态即时回退，不覆盖未保存表单字段。
5. **第二证件前置与类型校验（#3562/#3823/#3827）**：`id_photo_front`/`id_photo_back` 任一为空时，第二证件上传入口**阻止上传**（不发请求）并提示「请先上传身份证正反面，再上传第二证件」；**编辑资料允许先选图后选类型**（#3823）：未选类型时选图只做本地预览（不弹「请先选择第二证件类型」、不发上传请求、不丢图），类型在保存/上传前校验；选择类型后自动上传并携带 `second_doc_type`。介绍信分支仍退役。后端 `40902` 仍是权威（前端只做前置拦截，不改变错误码语义）。**#3827 豁免**：`face_verified=true` 时不再执行/显示该正反面前置提示，也**不得**阻断第二证件上传或重提（历史存量因旧 #3827 清理正反面；2027-01-03 口径新流程正反面保留）。

**第二证件区（#3562 恢复类型选择，取代 #3162 类型退役口径；#3823 交互调整）**：恢复第二证件类型 Picker（四选项：学生证/教职工证/工作证/其他；`data-testid="edit-second-doc-type-picker"`，占位「请选择第二证件类型」）；`GET /users/me` 的 `id_photo_other_type` 预填（`fetchUser` 与刷新同步）；历史有照片类型为空时显示「历史数据未指定类型，请选择」。**无介绍信上传控件**（`IntroLetterUploader` 仍删除，`intro_letter_url` 历史只读）。
- **上传前置（#3823）**：`gateSecondDoc` 仅判身份证正反面（提示「请先上传身份证正反面，再上传第二证件」）；`IdPhotoUploader side="other"` 设 `holdUpload={!secondDocType}` 与 `extraFields={{ second_doc_type }}`，选图与类型选择解耦：无类型先选图只本地预览（不 alert、零请求），类型就绪后自动上传（`second_doc_type` 携带最新值，幂等防重入）；本地待上传预览点 ✕ 只清本地、不发 `DELETE`。驳回后「重新提交第二证件照」CTA 走同一上传路径（类型保留时选择即上传；无类型先选图后选类型）。
- **保存门禁（#3823）**：已有第二证件照（或已选新照/本地预览）且类型为空 → toast「请先选择第二证件类型」并阻断 `PUT /users/me`（已选图片预览保留、零 PUT）；`PUT` body 在 `secondDocType` 非空时始终携带 `id_photo_other_type`（无照片时用户主动切换类型也可持久化）；删除第二证件保留 Picker 类型（不因删除/刷新清空），仅在用户主动更改 Picker 时变化；已认证时仍允许在 Picker 选择以便随替换照片提交新类型，仅类型变化而不换照由后端 `40903` 拦截并透传文案。
- **第二证件审核状态与驳回重提（#3518/#3823）**：按 `GET /users/me` 的 `id_photo_other_status` / `id_photo_other_reject_reason` 展示——`pending` →「第二证件照审核中」；`approved` →「第二证件已认证」；`rejected` → **隐藏旧缩略图**（上传组件 `initialUrl=''` 并以状态 `key` 重挂，占位标签「重新上传第二证件」）+ 红色面板显示「第二证件审核未通过」+「驳回原因：<reason>」（非空时）+ 失效提示 `data-testid="second-doc-rejected-expired"`「原证件照已失效，请重新上传」+ 说明「仅需重新提交第二证件照，无需重新进行人脸识别」+ 按钮 `data-testid="second-doc-resubmit"`（文案「重新提交第二证件照」），点击调用上传组件 `chooseFile()` 选择并上传 `side=other`（类型保留则直接带类型上传），刷新后转「第二证件照审核中」并展示新缩略图；不重做人脸、不跳转 `/face-verify`、保持已认证 `face_verified` 绿卡、不改变五态。
- **第二证件审核前置引导（#3825，H5/weapp 同源）**：`id_verify_status !== 'verified'`（第一证件未提交/已上传/待审核/已驳回；旧响应缺字段时回退 `face_verified && 正反面齐全`）时第二证件区显示固定引导「请先提交身份证照并完成实名认证」（`data-testid="second-doc-first-id-hint"`）；第二证件 `id_photo_other_status === 'pending'` 且第一证件未通过时显示「等待身份证照审核结果」（`data-testid="second-doc-waiting-first-doc"`）替代「第二证件照审核中」；第一证件 `verified` 时隐藏引导并恢复既有「第二证件照审核中/第二证件已认证/驳回重提」；存量 pending 第二证件在第一证件未通过时保持等待态，第一证件通过后自动恢复可审核。既有 #2039 正反面上传前置、#3562 类型 Picker、#3823 类型解耦与 #3518 驳回重提入口不变。

**证件类型展示（#3562 恢复；#3162 仅作追溯注记；#3823 删除保留类型）**：

| 状态 | 条件 | 展示/行为 |
|---|---|---|
| 有类型 | 有照片且类型非空 | Picker 显示中文类型（学生证/教职工证/工作证/其他） |
| 无类型（历史） | 有照片且类型为空 | Picker 占位「请选择第二证件类型」+ 旁提示「历史数据未指定类型，请选择」；保存/上传/重提前必须补选 |
| 删除后/无照片保留类型 | `id_photo_other` 为空且 `id_photo_other_type` 非空 | Picker 仍显示用户原选择（#3823）；重选图片无需再次选类型，直接带该类型上传；仅在用户主动更改 Picker 并保存时更新 |
| 无照片 | `id_photo_other` 为空 | 第二证件仍选填；Picker 可预选，不强制类型 |
| 介绍信 | `intro_letter_url` | 维持 #3162 退役（历史只读，无上传控件） |

**实名认证区块**（#1787/#1807/#3486：按 `id_verify_status` + 身份证正反面状态化展示）:

| 状态 | 条件 | 展示 | 操作 |
|------|------|------|------|
| 已认证 | `face_verified=true`（**不要求正反面仍在**；2027-01-03 口径审核通过保留证件照，历史 #3827 已清理存量仍兼容） | ✅ 已认证（绿底）+ 姓名 + 身份证掩码（`110***********1234`）+ 认证方式 + 认证时间 | 无（信息变更或删除/替换证件照需重新核身，#3517）；已认证用户第二证件上传/重提不受正反面前置限制 |
| 已拒绝（优先于缺正反面占位） | `id_verify_status=rejected`（**不要求正反面仍在**；2027-01-03 口径审核拒绝保留列值/3 年归档但当前有效材料失效；含 `rejected` + 原因） | 红色标题「⚠️ 审核未通过」+ 驳回原因行（`id_verify_reject_reason` 非空时「驳回原因：<id_verify_reject_reason>」，空时回落「请重新发起人脸识别」）；**不残留旧证件照缩略图**（即使 `users.id_photo_front/back` 仍保留，`rejected && !face_verified` 时 `IdPhotoUploader` 初始值为空并重挂载，不展示旧缩略图；展示重传提示与 CTA） | 「发起人脸识别」CTA（重新发起入口）；可重新上传证件照/重新采集 |
| 缺正反面（置灰占位） | 未认证（`!face_verified`）且 `id_verify_status!=rejected` 且 `id_photo_front`/`id_photo_back` 任一为空 | 置灰占位卡「上传身份证正反面后开启实名认证」 | **无任何可点 CTA**；**不显示**自指「去上传身份证」按钮；正反面上传后再出现核身入口 |
| 已上传待采集 | 正反面齐且 `id_verify_status=uploaded`（或首帧空值） | 「身份证照片已上传」+「待完成人脸识别」（琥珀色标题，**非红色**） | 「发起人脸识别」CTA |
| 待审核 | 正反面齐且 `id_verify_status=pending_review`（仅限真实新采集的人脸批次待审，#3836） | 琥珀色粗体标题「⏳ 实名认证待审核」+「已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。」；当后端 `latest_batch.status=pending && has_image=true && has_video=false` 时追加提示「照片已提交，动态视频尚未上传完成，可进入核身页继续上传视频或重新采集。」（`data-testid="edit-face-verify-resume-hint"`） | 常规无 CTA（等待人工审核；不显示「审核未通过」/「发起/重新发起人脸识别」）；存在不完整批次时显示「查看实名认证进度」入口（`data-testid="edit-face-verify-resume-cta"`，复用 `goFaceVerify`）进入核身页恢复/续传，**不自动跳转**；`has_video=true`/`latest_batch` 缺省/查询失败/字段损坏时不显示该入口（#3605） |

**上传后即时刷新（#3486）**：上传/删除身份证正反面成功后服务端已立即持久化（无需额外点「保存」），页面在同页重新请求 `GET /api/users/me` 刷新 `id_verify_status` + `id_verify_reject_reason`；正反面齐后立即转为对应状态面板，不再停留在过期状态。上传成功后在证件照区显示「证件照已保存」状态提示（`data-testid="edit-id-photo-saved"`）；该局部刷新只更新实名/证件照相关字段，**不得覆盖**用户尚未点「保存」的姓名/昵称/手机号/邮箱等表单输入。

**认证非一次性：删除/替换证件照后的状态回退与第二证件刷新（#3517）**：
- `face_verified=true` 用户删除正面/反面任一张并刷新后，立即回退为置灰占位「上传身份证正反面后开启实名认证」（`id_verify_status=none`），不再显示已认证；
- 已认证用户替换任一面并刷新后不再显示已认证：#3836 起不再回流 `pending_review`——主证件变更后（`identity_invalidated_at` 存在且 `face_verified=false`）双面齐统一显示「身份证照片已上传 / 待完成人脸识别 / 发起人脸识别」CTA（`uploaded`），并保留失效提示条「证件已变更，需重新完成实名核身」；不得显示「⏳ 实名认证待审核 / 已提交人脸采样」，只有真实新采集的人脸批次待审时才显示 `pending_review`；
- 删除/替换第二证件不改变已认证绿卡（仅触发刷新 `GET /api/users/me` 第二证件态，本地 `id_photo_other` 与 `id_photo_other_verified` 同步重置；#3823 删除后 `id_photo_other_type` 保留，Picker 不清空）；
- 数据来源为 `GET /api/users/me` 即时刷新，删除/替换后无需重新进入页面。

**审核完成后媒体处理的页面语义（2027-01-03 留存口径，取代旧 #3827 审核后删除证件照口径）**：人工审核完成后仅自拍照片/动态视频等 `face_capture` 原始素材经 `identity_media_purge_tasks` 清理任务从存储与登记立即删除（零宽限期）；身份证正反面与第二证件照保留在用户当前证件照与存储中，编辑资料/审核队列/审核历史可正常读取（审核通过后已认证用户仍展示已认证绿卡及保留的证件照；第二证件照保留）。审核拒绝时当前被拒证件照失效并进入 `identity_media_archives` 3 年归档留存（不参与当前有效展示），用户端即使后端仍返回保留的 `id_photo_front/back/other` 也按既有驳回态显示「审核未通过 + 驳回原因 + 重传提示 + 重新提交/发起人脸识别 CTA」且不残留旧缩略图（`initialUrl=''` + key 重挂载）；账户注销或实名失效后证件照归档保留 3 年，期满删除/匿名化。存量历史已按旧 #3827 清空的证件照不回溯，维持兼容（`face_verified=true` 仍派生 `verified`，第二证件重提的存量豁免保留）；`#3876` 合并审核会话/Token CAS 与 `#3887` 已认证空列重传失效语义保留。

**证件照上传中/失败对「发起人脸识别」CTA 的阻断与离页恢复（#3531）**：
- 任意证件照槽位上传中或存在失败未重试时，「发起人脸识别」CTA（`data-testid="edit-face-verify-cta"`）置灰弱化（`opacity: 0.5`、底色 `#fef3c7`）且点击不跳转——上传中 toast「证件照正在上传，请稍候」；失败未重试 toast「证件照上传未成功（{names}），请重新上传后再发起人脸识别」；仅上传成功且无失败时 CTA 可跳转。
- 证件照区持久提示：上传中显示 `data-testid="edit-id-photo-uploading"`（「证件照正在上传，请稍候」）；失败未重试显示 `data-testid="edit-id-photo-upload-failed"`（「证件照上传未成功（{names}），请重新上传后再保存（{reason}）」；reason 为空时仅保留前半句）。
- 离开页面再返回时恢复上传中/已保存/失败态与 CTA 门禁；上传完成返回后刷新照片 URL 与 `id_verify_status`。模块级 store 不持久化到 localStorage，整页刷新/杀进程后以 `GET /api/users/me` 服务端权威状态为准。

**证件变更失效提示（#3161）**：`GET /api/users/me` 返回 `identity_invalidated_at` 非空且 `face_verified=false` 时，编辑资料页证件照区上方显示提示「证件已变更，需重新完成实名核身」；核身页在 `id_verify_status != verified` 且 `identity_invalidated_at` 非空时显示提示条「证件信息已变更，请重新完成实名核身（审核通过后可继续下单）」（不改变既有五态分支与任何状态可退出的出口）。

**已认证卡片分行（#3071）**：`face_verified=true` 的四行（✅ 已认证 / 姓名 / 身份证掩码 / 认证时间）必须**逐行分列**——每行 `<Text>` 显式 `display:'block'`（weapp `<text>` 与 H5 Taro shim `<Text>`→`span` 默认都是 inline，不块级化会并作一行；且 `marginTop` 对 inline 元素垂直方向无效）；文案与顺序固定，**禁止**出现「已认证姓名：…身份证：…认证时间：…」连写。与 `docs/cases/id-photos.md`「编辑资料页实名提示（#2103 优化口径）」的「分行」条款同源，H5 与 weapp 共用同一 `.jsx`。

**实名信息填写方**（#1807）：平台员工在 PC 实名审核队列根据身份证照核对填写 `real_name` + `id_card_no`（approve 时必填），落库后顾客端仅展示姓名 + 掩码身份证。

**已认证用户修改姓名/身份证号** → 由员工在审核流程维护；信息变更后后端重置 `face_verified=false`（需重新核身）

**登录账号入口（#3546，并入个人资料）**：设置 PC 登录凭据的入口不再作为个人中心独立菜单行，**并入个人资料页**（`pages-weapp/profile/edit/index`）内，weapp-only、在「微信账户」区块之后显示「设置登录账号」可点击行；仅当 `env.isMiniProgram && isStaff && /users/me.needs_credentials=true` 时渲染，点击进入 `/pages-weapp/credentials/index`。纯顾客（`role=USER`/空，无员工上下文）、`needs_credentials=false` 或 H5 端不渲染该区块（无空白占位）。员工/合并后员工的凭据设置主链路见下。

**绑定微信与账户合并（#2228 P3）**：`绑定微信账户` 按钮（`POST /users/me/wx-bind`）。若该微信**已绑定其他账户** → 弹窗「发现您已使用此微信号注册有账户，将合并：当前账户的组织关系与密码将迁移至该微信账户，当前账户作废并需重新登录」：
- **拒绝** → 放弃绑定（当前账户不变）；
- **同意** → `POST /users/me/wx-merge`（本人令牌）→ 成功 toast「账户已合并，请重新登录」+ **自动登出**（清会话回首页）；重登（微信）后可见「切换登录点」（多上下文时）。

**失败提示（#2598）**：失败三元组必须「状态 ≡ code 家族 ≡ 文案可行动性」，禁止把持久失败写成可重试、或把瞬时故障写成数据冲突（口径见 `docs/spec/api/api.md` §14.4「错误三元组一致性」）：

| 上游失败类别 | HTTP / code | 用户可见文案 |
|---|---|---|
| 网络/超时/429/5xx（瞬时） | `502 / 50200` | 「微信绑定失败，请稍后再试」/「账户合并失败，请稍后再试」（前端按调用点 fallback 展示，`50200` 未入码表） |
| 409（真冲突） | `409 / 40900` | 「微信绑定失败：该微信已绑定其他账户，请确认合并后重试」/「账户合并失败：微信绑定关系已变更，请重新发起绑定」 |
| 400/422（用户可重做） | `400 / 40002` | 「微信授权已失效，请重新进入页面重试」/「账户合并失败：绑定信息已失效，请重新发起绑定」 |
| 401/403/404（持久配置/权限） | `500 / 50015` | 「身份服务配置异常，请联系平台管理员处理」 |

**PC 扫码绑定（#2410 / #2445）**：PC 生成小程序码 → 手机 Bind 页 `POST /api/wechat-bind/confirm`（`token` + `exchange_token`）。
- 成功 → Bind 页「绑定成功」，PC 轮询到 `bound` 后关闭弹窗；
- **成员邀请无邮箱+`password_mode=none`（#3493/#3496/#3499）**：管理员在邀请管理/网点申请记录为目标账号 X 生成绑定二维码；用户扫码打开 Bind 页 → `wx-accounts`：
  - **已有存活个人账户 Y** → `wechat-bind/confirm` 返回 `needs_merge` → Bind 页显示合并确认（**「邀请加入 XX（商户名）· YY（网点名）」**，商户级邀请无 YY，可附角色；说明管理员预建账号 X 将废止且其指定姓名保留为组织昵称）→ 确认后 `POST /wechat-bind/merge` 走既有合并流程：X 置 `obsolete`，Y 保留并承接组织关系，X 指定的姓名转为 Y 在本商户的组织昵称（不覆盖 Y 个人姓名/昵称）；不给 X 设密码/Y 无凭据按 #2446；
  - **无任何绑定账户** → **不调用 confirm 直接绑 X**；带 `bind_token` 进 §2.6.1a 邀请专用简化注册页（免会员费、无证件/实名）→ 创建基础顾客 Y 并绑定 openid → 回 Bind 页重新 `wx-accounts`（已有 Y）→ 走上面的合并确认；
  - 后端兜底：`wechat-bind/confirm` 对「预建邀请 X + openid 无存活账户」返回 `needs_registration`（或等价状态），不得直接绑定 X/显示绑定成功；
  - 取消合并/关闭页面/合并失败/注册中途退出保持 `pending_activation`（待扫码绑定），可重新扫码或重新生成二维码；绑定 token TTL 需覆盖注册耗时；邀请上下文的商户名/网点名来自后端（Bind 页不得自拼）；
- 该微信已绑定其他存活账户 → IAM 返回 `needs_merge` + `merge_ticket`，Bind 页显示「该微信已绑定个人账户」+ 说明（合并后员工账户作废、网点身份转入个人账户）+ 主按钮「合并到我的个人账户」/次按钮「取消」，**不得**显示「绑定成功」；无 `merge_ticket`（旧服务端）时提示让管理员重新生成二维码；
- 确认合并 → `POST /api/wechat-bind/merge` → 成功页「合并成功」+「请重新登录并在个人中心切换登录点」+「去登录」（清会话后拉起微信登录，多上下文进入登录点选择页）；
- 合并失败/凭证过期 → 显示「合并失败，请让管理员重新生成绑定二维码」，不显示成功；
- PC 轮询：`needs_merge` → 提示「请在小程序端确认合并」并停止轮询；`merged` → 提示「该微信已合并到员工个人账户，请员工重新登录并切换登录点」。
- 本地同步失败时接口返回 `warning`，UI 仍展示合并成功但提示联系管理员（回调自动重试）。

**Bind 页（扫码绑定）失败提示（#2601）**：`pages-weapp/bind`（`Bind.jsx`）的两个失败态（`error` / `merge_error`）文案**唯一来源** = `services/errorMessages.js` 的 `resolveErrorMessage`；页面只保留 fallback（「绑定失败，请稍后重试」/「合并失败，请稍后重试」），不得自写业务文案，也不得把任何失败一律写成「请重试」：

| 后端三元组 | 正文文案 | 约束 |
|---|---|---|
| `500 / 50015`（持久配置/权限） | 「身份服务配置异常，请联系平台管理员处理」 | **不得**出现「请重试」/「请稍后」（持久失败不可重试） |
| `502 / 50200`（瞬时） | 「绑定失败，请稍后重试」/「合并失败，请稍后重试」 | 可提示重试 |
| `400 / 40002`（用户可重做，携带 CJK message） | 透传后端文案（如「微信授权已失效，请重新进入页面重试」） | 不进合并引导，不显示「绑定成功」 |
| `409 / 40900` + `data.needs_merge` | **不是失败**：渲染合并引导（「合并到我的个人账户」） | 不得判为失败 |

#### 2.6.2a 实名核身自拍采集（#1787，编辑资料页内）

**五态状态机**: `none` / `uploaded` / `pending_review` / `verified` / `rejected`（派生见 docs/cases/id-photos.md）

**自拍采集区**（编辑资料页实名认证区块下方，`face_verified=false` 时显示）:

| 状态 | 展示 | 操作 |
|------|------|------|
| `none`（未上传证件照） | 提示「请先上传身份证照片」 | 跳转证件照上传区（正面 + 反面 + 第二证件照；#3562 第二证件类型必选） |
| `uploaded`（已上传照片未采集） | 「提交自拍核身素材」按钮（#1807：不再提示人脸认证） | 拉起自拍采集（weapp 相机 / H5 上传）→ `POST /user/face-capture` |
| `pending_review` | 琥珀色「⏳ 实名认证待审核」+「已提交人脸采样，平台员工审核中，审核通过后即完成实名认证（人工审核约需 1-2 个工作日；如页面提供微信自动核身，完成后即时生效）。」（#3486）；后端不完整批次时追加恢复提示（`edit-face-verify-resume-hint` + `edit-face-verify-resume-cta`「查看实名认证进度」） | 常规无 CTA（等待人工审核；不显示「审核未通过」/「重新发起」）；仅后端 `latest_batch.status=pending && has_image=true && has_video=false` 时显示「查看实名认证进度」入口进入核身页，不自动跳转（#3605） |
| `verified` | ✅ 已认证（绿底）+ 姓名 + 掩码身份证 + 方法（腾讯云/人工） | 无 |
| `rejected` | 红色「⚠️ 审核未通过」+「驳回原因：<id_verify_reject_reason>」（空时回落「请重新发起人脸识别」）+「请重新采集人脸信息后再次提交」（#3486） | 重新采集入口（weapp 相机快门 / H5「发起人脸识别」按钮） |

**自拍采集交互**:
- weapp: 相机拍摄（图片）→ 过渡界面（确认照片，可重拍/继续）→ 可选视频录制（最后 2s 随机动作提示）→ 提交 `POST /user/face-capture`（weapp 分离上传：先 image 创建批次，再带 batch_id 追加 video）
- H5: 文件上传（图片）+ 可选视频 → 同上
- 提交成功 → toast「已提交，等待审核」+ 状态变 `pending_review`

**上传离开 / 取消 / 恢复 / 部分失败（#3491）**:
- **上传中不得强制停留**：weapp 进度文案为「正在上传 X%（可离开本页，返回后可继续或查看状态）」/无进度「正在上传…（可离开本页，返回后可继续或查看状态）」；H5 显示「正在上传，可离开本页；返回后可查看上传状态」（按钮文字保留「处理中...」）。**禁止**出现强制用户停留的旧文案。双方均提供取消控件：weapp「取消上传并返回」、H5「取消上传」；取消即 abort 本地上传、保留恢复标记 `face_capture_upload_resume_v1`；H5 取消后显式提示「已取消上传，可重试」。
- **返回/再显示刷新**：页面使用 platform `useDidShow` 重新请求 `GET /api/users/me` 与 `GET /api/user/face-capture/status`。
- **恢复面板**（`data-testid="face-verify-resume-panel"`）：`status === 'pending_review'` 且后端 `latest_batch.status === 'pending'`、`has_image === true`、`has_video === false` 且查询成功时显示（面板可见性由后端完整度唯一决定，不要求本地 resume marker）。标题「实名认证上传未完成」，正文「照片已提交；动态视频尚未上传完成。可继续上传视频，或重新采集，或仅提交照片等待审核。」；本地 marker 缺失或 `videoPath` 为空时仍显示面板并追加「原视频临时文件已失效，请重新采集视频或仅提交照片。」，隐藏「继续上传视频」、保留「重新采集」「仅提交照片」。控件：「继续上传视频」（仅 weapp 有临时视频路径时，带 `batch_id` 追加既有 pending 批次，上传中显示「正在上传视频 X%（可离开本页，返回后可继续查看）」与「取消上传并返回」，失败显式展示「视频上传失败：<原因>」并可重试）、「重新采集」、「仅提交照片」。点「仅提交照片」后本次会话关闭面板（`resumeDismissed`）；`has_video=true` 或查询失败/字段损坏时不显示恢复面板（#3605）。
- **状态查询失败**：`/api/user/face-capture/status` 请求失败、非 20000、或 `latest_batch` 存在但 `has_image`/`has_video` 任一非 boolean → 显示「上传状态查询失败，请重试」+ 重试入口（`data-testid="face-verify-batch-query-failed"` / `face-verify-batch-retry`），不显示恢复面板、不猜测完成/未完成；`latest_batch` 缺省视为无批次并清除陈旧 marker。
- **H5 视频部分失败**：响应 `video_saved === false` 不得 toast 后直接成功；必须持久显示「视频保存失败，仅照片已提交」+「重试视频」（仅 `video` + `batch_id` 追加既有批次）与「仅提交照片」，保留已选素材与恢复标记直到成功或用户明确选择仅提交照片。weapp 保留 `askVideoFail` 的「重试视频 / 仅提交照片」语义与原有进度/重试/失败反馈。

**核身通道说明**（#1807 / #2272）：通道由 `GET /api/config` 的 `face_verify` 决定：
- `auto_enabled=true`（weapp，provider=eid/faceid）：**仅显示自动核身**（姓名/证号/发起核身），隐藏手动相机/上传；
- `auto_enabled=false`（weapp/H5，provider=manual 或缺参）：**仅显示手动采集**，不显示自动区块、不请求 token；
- **H5 永远仅手动**（EID/FaceID 仅小程序）；
- 能力未加载完成前显示 loading，不预渲染相机（避免无谓相机授权）。

**自动通道失败兜底（#3065）**：自动核身跳转失败（微信平台限制 / 目标小程序不可用 / 其他 fail）时，页面必须
①把失败原因与「用户主动取消」区分开（取消仍提示「已取消核身」，其余不得表述为取消）；
②展示失败卡片并提供「改走人工通道」按钮，点击后渲染既有手动采集通道（相机 + 自拍/视频 →
`POST /api/user/face-capture` → 人工审核）；③两种状态都必须保留「返回」与「暂不实名认证？前往退出登录」出口（§2.6.2a-1）。
默认（未失败）仍**仅显示自动核身**，不预先同时展示手动通道。

失败卡片文案（与实现逐字一致，不得拼接 `errMsg` 原文 / appid）：
- 微信平台限制（`违规` / `not allowed` 等）→「微信提示该功能暂不可用，可改用人工通道完成实名认证」
- 其他跳转失败（未知错误 / 目标小程序不可用）→「核身跳转失败，可重试或改用人工通道」
- 按钮统一为「改走人工通道」

##### 2.6.2a-1 实名核身门控与退出（#2202 → #3006）

**门控位置**：核身只在**履约入口**拦截——下单/支付命中 `40310` 时提示「请先完成实名认证」，并提供「去实名认证」与可关闭的退出路径（暂存结果如实告知，见下「下单/支付拦截口径」与 #3005）；`pending_review` 同样不可下单（必须 `verified`），但可自由浏览。

**下单/支付拦截口径（#3005）**：

1. **先暂存，再询问**：命中 `40310` 时先 `POST /api/user/pending-orders` 暂存本次 payload，再弹**可关闭对话框**；
2. **按 `data.reasons` 分流**：`no_id_photo` → 编辑资料；`not_verified` → 核身页；缺失或未知 → **编辑资料**（保守）；
3. **文案必须与事实一致**：暂存失败时**不得声称「已为您暂存」**，提示「暂存失败，请稍后重试」；
4. **取消不导航**：用户关闭对话框后停留当前页、表单与暂存订单保留；**会员费支付成功后**回首页并提示「可稍后完成实名认证」。

**禁止条款**：**不得**因 `id_verify_status` 做全局 `redirect`（含关闭小程序重开后自动跳回核身页）；未实名用户可自由浏览、加购，只在履约入口被拦截。

**核身页出口（#3006）**：核身页**任何状态都必须有可见出口**，无需先完成认证——6 类状态：

| 状态类 | 覆盖分支 | 出口控件 |
|---|---|---|
| `loading` / 能力加载中 | 首次拉取状态、`/api/config` 能力未就绪 | 「返回」+「暂不实名认证？前往退出登录」 |
| status-only（`verified` / 未上传证件照 / `pending_review`） | weapp 静态状态卡片 | 「返回」+「暂不实名认证？前往退出登录」 |
| **状态加载失败（#3160）** | `GET /api/users/me` 失败（证件照状态 = `unknown`） | 显示「加载失败，请稍后重试」+ 重试入口，**文案与重试入口分行**（#3486；#3160 原文案「加载失败，请重试」）；**不得**显示「请先上传身份证」假提示、**不得**渲染相机/采集组件；「返回」+「暂不实名认证？前往退出登录」仍必须存在 |
| 自动核身表单（weapp `auto_enabled=true`） | 微信自动核身（E证通）表单 | 「返回」+「暂不实名认证？前往退出登录」 |
| 桌面微信提示 | `platform ∈ {mac, windows}` | 「返回」+「暂不实名认证？前往退出登录」 |
| 相机采集态 / 采集失败态 | idle→fail、摄像头错误 | 「返回」（采集态另有顶部逃生入口） |

「返回」语义：栈内有上级 → `navigateBack`；无上级 → 回「我的」（**不得**无条件 `navigateBack`，#2238 框架错误）。

**H5 历史栈返回/替换语义（#3879）**：H5 端 `goBack` 优先应用内回退——当 `window.history.state.idx > 0`（存在应用内上级）时执行 `navigate(-1)`；直接打开 `/face-verify`（`idx <= 0`/无应用内上级）时 fallback 为 `navigate('/profile/edit', { replace: true })`。H5 提交成功回 `/profile/edit`、`goUploadId` 去 `/profile/edit?section=id-photo`、`goToProfile` 去 `/profile` 均使用 `replace`，不在历史栈留下可再次进入 `/face-verify` 的条目；weapp 的 `navigateBack`/`reLaunch`/`navigateTo`/`switchTab` 语义保持不变。

**豁免规则（保留）**：仅纯顾客（`role==='USER' && !oid && !tid`）；员工/管理员豁免；桌面微信阻断相机采集并提示用手机微信（提示页须有出口）。

**注册落地（#3006）**：注册/rebind 完成后**不**强制进入核身页——回首页并提示「可稍后完成实名认证」，用户可继续浏览。

#### 2.6.2b 核身警告条（checkout / order-detail，#1787）

**顾客侧警告条**（`id_verify_status != verified` 且订单未发货时展示，**不阻断提交**）:

**实现归属（#3105）**：两端共用同一组件 `frontend-mobile/src/components/VerifyWarningBar.jsx`，以 `surface` 入参区分形态（`'checkout'` 默认 / `'order'`）；H5 `/checkout` 与 weapp 结算页（`pages-weapp/checkout`，单件 + 批量）展示同文案同操作，不各写一份提示条。

| 位置 | 触发状态 | 文案 | 操作 |
|------|---------|------|------|
| `/checkout`（确认订单页，含 weapp 结算页） | none | 「请先完成实名认证与证件上传后才能下单」 | 「去核身」→ 编辑资料页 |
| `/checkout`（确认订单页，含 weapp 结算页） | uploaded | 「实名认证审核中，审核通过后才能下单」 | 「去核身」→ 编辑资料页 |
| `/checkout`（确认订单页，含 weapp 结算页） | rejected | 「实名核身审核未通过，请重新采集后下单」 | 「去核身」→ 编辑资料页 |
| `/checkout`（确认订单页，含 weapp 结算页） | pending_review | 「实名认证审核中，请等待审核通过后再下单」（**不阻断提交**，但下单/发货被 40310 拦截；#3105 实现） | 「查看审核状态」→ 编辑资料页 |
| `/order/:id`（订单详情，未发货） | none/uploaded/rejected | 同 checkout | 同上 |
| `/order/:id`（订单详情，未发货） | pending_review | 「实名认证审核中」（#3105 实现） | — |
| `/order/:id`（已发货） | 任意 | 不展示（履约已开始） | — |
| verified | 任意 | 无警告 | — |

#### 2.6.2c-新 实名认证五场景与合并审核（2027-01-01 定稿，目标语义）

> 与本节旧「独立 second_doc / 按 kind 分行 / 通过·拒绝双按钮」条款冲突时，以本小节为准（权威用例见 `docs/cases/id-photos.md` 新章节）。

- **用户侧五场景**（`EditProfile` / `Profile` / `VerifyWarningBar` / Checkout / OrderDetail，H5 与 weapp 共用同一逻辑）：场景1「证件照不齐」→ 补全全部证件，第二证件照保留但未认证；场景2a 已上传未提交人脸 → 可点击进入实名认证；场景2b「认证处理中」不可重复提交；场景2c 驳回 → 显示原因并按规则清照；场景3 仅第二证件照未提交 → 提示补传并选择类型（完整押金可租，零/差额押金不可）；场景4 仅第二证件照未认证 → 显示第二证件照与类型、审核中/需重提（**不得显示「未提供」**；完整押金可租，零/差额押金禁止）；场景5 完成认证。`VerifyWarningBar` 接受 `scenario`/`substate`/`second_doc_status` 并兼容旧 `status` 回退。
- **上传与提交分离**：`FaceVerify` / `FaceCaptureUploader` 上传自拍/视频只存草稿，不再自动宣称已提交；显示明确「提交认证」按钮调用 `POST /api/user/identity/submit`（先校验身份证正反面与人脸素材）；恢复面板支持 draft 的 `has_image`/`has_video`。证件照上传仅保存草稿，不自动进入待审。
- **PC `/face-review` 合并会话队列**：每用户本次待审合并会话一行；最左「认证对象」列（`data-testid="queue-review-target"`）展示：同时含身份证与第二证件 → `身份证和【第二证件类型名称】`（如「身份证和学生证」）；仅身份证 → `身份证`；仅第二证件 → 对应类型中文（历史空类型「第二证件（未指定类型）」）。删除第二证件后会话降级为身份证-only，标签自动变「身份证」。
- **行级审核对话框**（重写为受控合并审核组件）：顶部素材区展示本次认证照/自拍 + 视频；身份证行左侧正面/反面竖排，右侧第一行 `接受 / 拒绝`——接受展开 5 项身份证信息表单（姓名一致确认勾选），拒绝切换身份证 5 类拒绝理由表单；第二证件行仅当 `includes_second_doc=true` 出现：身份证接受时为 `接受 / 拒绝`（拒绝切换第二证件 2 类理由表单），身份证拒绝时切换为 `保留 / 拒绝`（清除原接受选择；保留=照片保留未认证，拒绝=当前照失效并按 3 年归档留存（不即时物理删除）并填理由）；底部仅 `确认 / 取消`。取消零写库/零清照/零状态变化；身份证未选择或校验不通过、或第二证件行存在但未明确选择时确认禁用；确认携带 `session_token` 与服务端行级 decisions；收到 409/40904 时显示「证件材料已变化或审核会话已被其他窗口接管，请刷新后重试」，关闭并刷新队列。
- **打开会话**：行内「开始审核」按钮先调用 `POST /api/admin/face-review/:batchId/open` 取得一次性 `session_token` 再打开对话框；打开失败/Token 失效提示刷新队列。
- **删除/替换确认与状态回退**：删除第二证件使当前第二证件照失效并归档 3 年、清除当前类型；删除/替换身份证任一面级联撤销第二证件认证、取消/降级会话并清 Token；`#3561` 未归还租赁时禁止删除身份证照并保留原文提示。
- **审核后媒体处理（2027-01-03 口径）**：人工审核完成后仅删除自拍/视频素材；身份证正反面与第二证件照按结果矩阵保留当前有效照（拒绝/删除的当前有效照失效并按 3 年归档留存）；已认证/已通过第二证件快照状态不因查看/归档回退。

#### 2.6.2c PC 实名审核队列页（#1787/#1807，平台员工）

**路由**: PC `/face-review`（平台员工/系统管理员，`SysPermUserUpdate`）

**页面结构**:
- 顶部说明：平台员工可见全量用户（非 org 隔离）；商户数据仍 tenant 隔离
- 支持 URL 参数 `?user_id=<id>` 按用户筛选（从用户详情「去审核队列」链接带入），显示筛选 Tag 可清除
- 列表：待审核批次（pending_review）→ 用户姓名 + 证件照片（按批次 `kind` 分组：注册核身/身份证复审仅身份证正面/反面；`second_doc` 仅第二证件照）+ 自拍图/视频（可播放）+ 提交时间
- **认证对象（#3560）**（#3603 合并列口径）：队列最左侧唯一「认证对象」纯文本列（`<Text data-testid="queue-review-target">`，不使用 Tag/不加多余标签）——`second_doc` → 用户所选第二证件类型中文（`student` →「学生证」、`teacher` →「教职工证」、`work` →「工作证」、`other` →「其他」，历史未知值回退原串）；`id_photo_other_type` 为空/null/仅空白的历史第二证件行显示「第二证件（未指定类型）」（不空白、不显示 `-`、不误显「身份证」）；`registration` / `identity` / 空或未知 →「身份证」（历史 #3560 曾以「第二证件」作为第二证件行取值，自 #3603 起由所选类型/兼容文案取代）；不再展示独立「第二证件类型」列及 `第二证件类型：` 前缀（不再注册 `queue-second-doc-type`；弹窗/历史只读类型展示保留，见下）；每行只展示本审核对象的信息与素材（身份证行无第二证件信息/素材，第二证件行仅第二证件照且自拍列「不适用」）；移除旧版实名采集状态标签、第二证件认证状态标签以及原「审核类型」Tag 列；队列不展示无有效素材的空待审行（空素材 pending 由后端过滤并在启动/删除清空时撤回）
- **审核类型（#3548）**（弹窗/类型词表保留；队列列已由 #3560「认证对象」纯文本列取代）：弹窗标题/类型标签与行级完整词表仍保留——`registration` →「实名核身审核（身份证+人脸）」、`second_doc` →「第二证件复审（仅第二证件照）」、`identity` →「身份证复审（身份证正反面）」；同用户 `registration` 与 `second_doc` 两条 pending 时两行可一眼区分（队列展示见上条 #3560）
- **照片分组（#3548）**：`GET /api/admin/face-review/queue` 的 `id_photos` 按 `kind` 分组返回（`registration` / `identity` 仅身份证正面/反面 + 自拍素材，`second_doc` 仅第二证件照）；证件照片列与弹窗 `IDPhotoCompare` 直接消费分组结果——非 `second_doc` 标签为「证件照正面」「证件照反面」，`second_doc` 仅「第二证件照」
- **弹窗标题（#3548/#3826）**：审核对话框标题随批次类型变化——`second_doc` 为「审核第二证件复审」，注册核身为「审核实名核身」，`identity` 为「审核身份证复审」；驳回对话框标题保持「驳回第二证件复审」/「驳回实名核身审核」/「驳回身份证复审」；弹窗内容顶部展示审核类型标签（`faceReviewQueueLabel`），不再使用旧通用标题；`second_doc` 自拍照片/自拍视频列显示「不适用」
- **行内操作（#3826）**：待审核表格操作列仅保留**一个「开始审核」按钮**（`data-testid="queue-start-review"`），不再显示行内「通过」「驳回」双按钮；点「开始审核」打开**审核对话框**（展示全部审核资料），对话框底部提供「拒绝」（`data-testid="review-reject"`）与「通过」（`data-testid="approve-submit"`）两个按钮。
- **审核对话框（#3826，复用既有审核资料区）**：
  - **证件照对照**：身份证正面/反面以 180×120 缩略图展示，点击可放大预览（`Image` preview）；
  - **待确认姓名（#3519）**：已采录 = 库内 5 项实名完整时走只读摘要（姓名 + 掩码证号 + 有效期 + 签发机关 + 住址）；未采录/半采录（仅姓名+证号或任一缺项）= 员工按证件照录入完整 5 项实名（真实姓名/身份证号/有效期/签发机关/住址）；
  - **强制确认**：勾选框「我已核对：身份证上的姓名与上方姓名一致」，**默认不勾选**；未勾选时「通过」按钮**禁用**（后端 `40002` 双保险，见 `api.md` §face-review approve）；
  - 已采录 / 未采录两条分支**都要求确认**；第二证件复审批次（`kind=second_doc`）只复核第二证件照与用户所选类型、不要求姓名确认（#3562：类型只读展示、无类型选择控件、介绍信仍退役）。
  - **通过**：框内「通过」保留既有门控与载荷（姓名一致勾选 / 未采录 5 项 / `second_doc` 无确认）并直接提交通过，成功后关闭审核对话框并刷新队列。
  - **拒绝**：框内「拒绝」再弹出既有驳回对话框（叠在审核对话框上方，审核对话框保留在下层）；取消驳回只关闭驳回对话框并回到审核对话框；确认驳回成功后关闭两层对话框并刷新队列。
  - **第二证件通过/驳回弹窗（#3518/#3562）**：显示用户姓名（`data-testid="second-doc-user-name"`）、第二证件照（仅「第二证件照」标签，不显示证件照正面/反面）、**第二证件类型只读行**——用户有类型时 `data-testid="second-doc-history-type"`，文案「第二证件类型：{中文}（用户提交，只读）」；历史空类型 `data-testid="second-doc-type-unset"`，文案「第二证件类型：未指定（历史数据）」，不阻塞审核；审核/驳回弹窗均展示该行；保留「最近核身/注册核身批次自拍照片与视频」区块（`data-testid="second-doc-face-capture"`）——`latest_face_capture` 存在时展示「来源批次：<batch_id> · <registration> · 提交时间：<时间>」与自拍照片（可放大预览）/自拍视频（`video controls` 可播放），缺失或某类为空时明确显示「无」，无核身批次显示「最近核身/注册核身批次：无」（接口无素材 `无则「无」`）；不新增类型选择控件、不新增视频上传。
- **第二证件审核前置等待态（#3825）**：`second_doc` 行且 `first_doc_approved === false`（第一证件未提交/待审/驳回）时**不渲染**「开始审核」按钮（操作列无任何按钮），仅显示「等待身份证照审核结果」（`data-testid="second-doc-waiting-first-doc"`）；`first_doc_approved === true`（身份证正反面齐全且 `face_verified=true`）后才出现唯一「开始审核」按钮→审核对话框（框内拒绝/通过）；旧 mock 缺 `first_doc_approved` 字段时保持既有按钮行为（严格 `=== false` 判定）。审核对话框与叠出的驳回对话框（`kind=second_doc`）均渲染「身份证正面 + 第二证件照」比对区（`data-testid="second-doc-compare"`）：左侧 `身份证正面` 使用 `id_front_photo`（可放大预览），右侧标签为「第二证件照」；仅展示身份证正面，不展示身份证反面/其他资料。**正常路径（第一证件通过且存在待审第二证件，按 #3827 保留例外保留 `id_photo_front`）必须展示真实身份证正面图片（`id_front_photo`），不得以占位通过**；仅存量已被 #3827 清理正面或异常缺失时显示「未返回身份证正面照片」占位（D18）。存量 pending 第二证件不迁移、不自动驳回、不隐藏，第一证件通过后同一行自动恢复可审核。
- **审核队列流程（#3826）**：开始审核 → 审核对话框（全部资料）→ 通过（直接通过，保留门控）或 拒绝（叠出驳回对话框）→ 选驳回类型/原因 → 确认驳回（关闭两层并刷新队列）。待审核列表/审核历史/状态文案、权限（`SysPermUserUpdate`）与审计留痕不变；前置门禁（第一证件未通过时第二证件无审核入口，服务端 409/40902 兜底）已由 #3825 实现；**审核后媒体删除由 #3827 实现**（审核完成后队列/历史不再展示已删媒体；审核历史详情媒体为空时显示空态不报错，快照显示 `media_purge` 摘要而非原始存储键/URL）。
- **驳回操作**（#3298 / #3547）：驳回对话框必须选「驳回类型」（5 类：姓名与身份证不一致 / 身份证照片不清晰或不完整 / 自拍与本人或证件照不符 / 身份证已过期 / 其他（见审核备注））。**标准 4 类**驳回原因选填——选中类型后「确认驳回」即可用，原因框 placeholder 为「审核备注（选填，仅供内部留痕；标准驳回类型无需填写）」；**仅选择「其他（见审核备注）」时驳回原因/审核备注必填**——未填时「确认驳回」禁用并显示可见提示「选择「其他」时请填写驳回原因」，placeholder 为「驳回原因（必填，将展示给顾客并写入审核备注）」。**姓名与身份证不一致时只能驳回**，不得通过。顾客侧收到「类型标签 + 处理指引」文案（如「姓名与身份证不一致：请重新上传本人身份证照片…」）；标准 4 类不展示审核备注后缀，仅「其他」追加「（审核备注：<原因>）」。
  - **`kind=second_doc` 驳回（#3604）**：驳回弹窗仅提供 2 项——「第二证件照片不清晰或不完整」（`id_photo_unclear`）与「其他（见审核备注）」（`other`），不出现「身份证照片…」等身份证专属文案；标准类原因选填 / 其他必填规则不变。历史列表/详情驳回类型标签按批次 `kind` 展示（`second_doc` → 第二证件语义、`registration`/`identity` → 原身份证口径）；历史筛选下拉保持全局 5 项 wire 值。`registration`/`identity` 弹窗保持 5 项原口径。
- 通过 → `verified`(method=manual) + `real_name/id_card_no` 一并落库 + 列表移除；驳回 → `rejected` + 结构化文案，顾客端显示重新采集
- **隐私边界**: 不展示身份证号明文（仅姓名 + 证件照，审核用）；顾客端仅展示掩码身份证
- **历史留存（#2242 / #3298）**: 页面分「待审核 / 审核历史」两个 Tab——
  - 队列不再有独立「第二证件类型」列：`kind==='second_doc'` 在合并后的最左「认证对象」列（`data-testid="queue-review-target"`）只读显示用户所选类型（学生证/教职工证/工作证/其他，历史空类型显示「第二证件（未指定类型）」）；`registration` / `identity` 等显示「身份证」，无 `第二证件类型：` 前缀；弹窗与审核历史仍保留只读类型展示（`second-doc-history-type` / `second-doc-type-unset` / `history-second-doc-type` / `history-second-doc-type-unset`，空值「未指定（历史数据）」）（#3603）
  - 历史列：审核时间 / 实名姓名（含用户）/ 批次类型 / 结果 / 姓名一致性 / 确认时间 / 驳回类型 / 驳回原因 / 审核人 / 查看详情
  - 支持**按实名姓名搜索**（服务端 `real_name`）+ 结果筛选（通过/驳回）+ **驳回类型筛选**（`reject_code`）+ 服务端分页
  - 「查看详情」弹窗展示**审批时快照**（实名姓名 / 证件号掩码 / 有效期 / 签发机关 / 住址 / 姓名一致性 / 确认时间 / 驳回类型 / 第二证件类型（#3562：非空显示中文标签，空值显示「未指定（历史数据）」）/ 驳回原因 / 审核时间 / 审核人）
  - 快照为审核当刻留存值，后续用户资料变更不影响历史记录；响应**禁止返回证件号明文**（仅后四位掩码）
  - 修复前的旧审批无确认留痕 → 一致性列显示「未记录」（不推断为已确认）


#### 2.6.2c1 PC 用户详情对话框实名核身区块（#1810，平台员工）

**位置**: PC 用户管理（`/user-management`）→ 点开用户 → 详情对话框底部「实名核身」区块

**区块结构**: 两个可折叠子面板（Collapse），默认折叠

##### 模块 1：身份证信息

| 状态 | 判定（`GET /admin/user-management/:id` 返回字段） | 展示 | 操作 |
|------|------|------|------|
| 未提供 | 三张证件照全空 | 提示「用户未上传证件照」 | 无 |
| 已提供·待采集 | 有证件照且 `real_name` 空 | 表单 5 项（真实姓名/身份证号/有效期/签发机关/住址，均可空） | 「保存」采集 / 「拒绝采用」 |
| 已采集（未核身） | 未核身且 `real_name` 非空 | 表单 5 项可编辑 | 「保存」 |
| 已核身·待补全 | `face_verified=true` 且 5 项实名信息任一缺失 | 标签「已核身」+ 黄色「待补全」；5 项仅回显既有值，姓名/证号锁定只读，有效期/签发机关/住址可编辑 | 「保存」补录 3 项（`PUT /admin/user-management/:id/id-card`） |
| 已核身·完整 | `face_verified=true` 且 5 项实名信息均非空 | 表单 5 项只读回显 | 无保存按钮 |

- **已核身·待补全（#3519）**：姓名/证号锁定不可改；有效期/签发机关/住址可补录并保存；完整后整块只读、无保存按钮；保存后刷新详情标签回到「已核身」。
- **保存**：`PUT /admin/user-management/:id/id-card`（身份证号格式校验 18 位，末位可 X；成功 → 系统通知「实名信息已采集」）
- **拒绝采用**：二次确认 → `POST /admin/user-management/:id/id-photo/reject`——事务内清空三张证件照 + 全部实名信息 + `face_verified/method` 置空 + **作废 pending 批次**（rejected，原因「证件照被管理员拒绝，请重新提交」）；成功 → 系统通知「证件照未通过，请重新上传」
- 隐私：实名信息仅平台员工可见（详情接口），顾客端仅展示掩码

##### 模块 2：人脸信息采集（#1813 改为只读展示，审核入口收敛到实名审核队列）

| 状态 | 判定（`id_verify_status` 五态，复用 `deriveIdVerifyStatus`） | 展示 | 操作 |
|------|------|------|------|
| 未采集 | `none`/`uploaded` 且无批次 | 提示「用户未提交人脸采集素材」 | 无 |
| 待审核 | 最新批次 `pending` | 自拍素材（图/视频）+ 提交/审核时间 | 「去实名审核队列处理 ›」链接（跳转 `/face-review?user_id=<id>`） |
| 已通过 | 最新批次 `approved` | ✓ 已核身 + 核身时间 + 通道（人工/自动） | 无 |
| 已驳回 | 最新批次 `rejected` | 驳回原因 + 提交时间 | 无（顾客端重新采集） |

- 数据源：`GET /admin/face-review/user/:userId`（该用户全部批次 + 自拍素材 URL，含历史驳回/通过，只读展示）
- 通道：`face_verify_method=manual` 显示人工审核标签；`tencent`（自动识别）显示自动识别标签
- **审核操作已移除**：审核（approve/reject）仅在实名审核队列页（`/admin/face-review/queue`，bit18 权限）执行，用户详情不再提供审核入口

##### 通知（ntype=`id_verify`，新增）

| 触发 | 标题 | 顾客端效果 |
|------|------|-----------|
| 身份证信息采集保存 | 「实名信息已采集」 | 消息列表可见 |
| 证件照拒绝采用 | 「证件照未通过，请重新上传」 | 消息列表可见 + 警告条（§2.6.2b）恢复提醒 |
| 人脸批次审核通过/驳回 | 复用 face-review 通知 | 顾客端状态联动 |
| 第二证件复审批次审核通过/驳回（`kind=second_doc`，#3545/#3604/#3828） | 按用户所选证件类型显示（`users.id_photo_other_type`：学生证/教职工证/工作证/其他证件；历史空/未知类型回退「第二证件」且不输出内部英文码）：通过「您的<类型>认证已通过」/正文「您的<类型>已审核通过」（如「您的学生证认证已通过」/「您的学生证已审核通过」）；驳回「您的<类型>审核未通过，请重新提交」（如「您的教职工证审核未通过，请重新提交」），驳回原因使用同一类型名的 `rejectText`（如「工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片」），不含「身份证」文案（`ntype=id_verify`） | 消息列表可见；不改变 `id_verify_status` 五态，也不声称人脸核身/实名认证结果 |

#### 2.6.2d 员工发货页核身校验（#1787）
**ShippingInterface.jsx**（weapp+h5 共享）:
- 订单加载后读 `id_verify_status`：
  - `verified` → 正常发货流程
  - 非 verified → 发货按钮置灰 + 按钮下提示「用户未完成实名核身，请联系平台运营完成审核」（**置灰不阻断数据录入，仅阻断提交**）
- 后端拒绝兜底：即使置灰，后端仍强制校验（40002），`resolveErrorMessage` 展示明确文案（**非静默**）
- 待发货列表/订单详情：非 verified 订单显示「未核身/审核中」角标（仅聚合状态，不展示敏感字段）

#### 2.6.3 发票申请页（weapp `/pages-weapp/invoice/index` + H5 `/invoice`）（#1786）

**路由**: weapp `pages-weapp/invoice/index`（薄壳）→ `Invoice.jsx`（共享 .jsx）

**顶部两 Tab**（默认「未申请」）:

| Tab | 数据源 | 展示 | 操作 |
|-----|--------|------|------|
| 未申请 | `GET /user/invoices/eligible` | 订单号、SN、下单日、实际消费（实际租金+逾期费用明细小字）、商户名 | 复选框多选 → 底部固定栏：已选 N 项 + 总开票金额 + 「提出申请」按钮（选中≥1 激活，灰态文案「请选择订单」） |
| 已申请 | `GET /user/invoices` | 订单号、SN、下单日、实际消费、申请发票日、回复日（未回复显示「待开票」） | 有回复/发票文件的显示回复内容 + 「查看发票」按钮 |

**确认步**（同页切换）: 按商户分组 → 每组商户名 + 订单数 + 开票金额 → 「确认提交」→ 成功 toast + 跳转已申请 Tab

**查看发票**: weapp `Taro.downloadFile` → `Taro.openDocument`（PDF/图片）；H5 `window.open`

**金额格式**: `¥(cents/100).toFixed(2)`（#1757 分语义）

#### 2.6.4 个人中心菜单入口

| 菜单项 | 可见条件 (weapp / H5) | 跳转 (weapp / H5) |
|--------|----------------------|------------------|
| 📄 平台规则 | `!isGuest` / 全员 | `/pages-weapp/setting/index` / `/setting` |
| 👑 会员中心 | `!isStaff && !isGuest` / 顾客 | `/pages-weapp/membership/index` / `/membership` |
| ✏️ 个人资料 | `!isGuest` / 全员 | `/pages-weapp/profile/edit/index` / `/profile/edit` |
| 🪪 证件照管理 | `!isGuest` / 全员 | `/pages-weapp/profile/edit/index?section=id-photo` / `/profile/edit?section=id-photo`（定位到证件照区块） |
| ✉️ 系统通知 | `!isGuest` / 全员 | `/pages-weapp/messages/index` / `/messages` |
| 🧾 申请发票 | `!isStaff && !isGuest` / 顾客 | `/pages-weapp/invoice/index` / `/content?key=invoice` |
| 🤝 加入商户 | **仅存在对我的 pending 定向邀请**（`pendingInvites.length > 0`；请求失败一律隐藏，#2216）；**行尾显示合并后的条目数角标**（#3087） | 打开 `JoinSiteModal`（按合并条目展示待接受邀请 → 一键接受，无需输入码） |
| 💼 商务合作 | 全员 | `/pages-weapp/content/index?key=cooperation` / `/content?key=cooperation` |
| 📞 联系我们 | 全员 | `/pages-weapp/content/index?key=contact_us` / `/content?key=contact_us` |
| ℹ️ 关于 | 全员 | `/pages-weapp/about/index` / `/about` |

> 「编辑资料」为常显通用入口（姓名/昵称/手机/邮箱/证件照管理，见 §2.6.2）。不得因实名认证完成而隐藏通用编辑入口（#1817）。
>
> **证件照上传直达（#2239）**：人脸识别页「去上传身份证」不再仅回退，而是跳转「编辑资料 → 证件照」区块（`?section=id-photo` 自动滚动定位）；个人中心新增「🪪 证件照管理」入口，解决现有用户无独立上传入口的问题。
>
> **「加入商户」文案与条目展示（#2222）**：受邀人收到的是**商户**的邀请（注明网点）——入口/弹窗标题为「加入商户」；**网点级受邀条目**展示「商户名（网点名）· 角色」（`merchant_name` 由 `GET /user/invitations/pending` 下发；缺失时回退网点名）。显隐门控、🤝 图标、一键接受机制不变（#2216）。
>
> **「加入商户」合并条目与数量角标（#3087）**：「加入商户」行尾显示**合并后的条目数**角标；弹窗按合并条目展示——同一商户有网点级邀请时，商户级 `merchant_member` 不单独占一条（1 条网点级 = 1 个岗位条目），计数与「我的」tab 角标同口径（见 §2.20）。仅商户级邀请时保留 1 条「商户成员」；商户无法唯一解析（歧义/悬空网点）时不合并，两条各自展示。

> **设置登录账号（#2446 / #3546）**：weapp-only 页面 `pages-weapp/credentials/index`；入口已**并入个人资料页**（§2.6.2），仅员工上下文（`isStaff`）且 `/users/me` 返回 `needs_credentials=true` 时显示，**纯顾客不显示**，个人中心不再保留独立 🔐 菜单行；字段为用户名（4–32 位字母/数字/下划线，预填手机号但禁止与手机号相同）、密码、确认密码（≥8 位且含大小写/数字）。提交 `PUT /users/me` 成功后清会话并重新登录；Bind 合并成功页在 `needs_credentials=true` 时提供同一页面入口。H5 无入口（A22）。

#### 2.6.4a 个人中心「切换登录点」按钮（头部，与「退出登录」并列）

| 端 | 可见条件 | 文案 | 跳转 |
|----|---------|------|------|
| weapp（#3805） | 已登录非游客且当前账号 `GET /api/auth/login-contexts` 返回 `contexts.length > 1`；单登录点/游客/加载中/请求失败隐藏（fail-closed） | 切换登录点 | `/pages-weapp/account-select/index` |
| H5（#3792 / #3805） | 已登录非游客且当前账号 `GET /api/auth/login-contexts` 返回 `contexts.length > 1`；单登录点/游客/加载中/请求失败隐藏（fail-closed） | 切换登录点 | `/account-select` |

> #3792/#3805：两端入口与「退出登录」同一行（H5 位于其右侧），样式一致；入口门槛共用共享纯函数 `loginPointEntryVisible(contexts)`，以 `GET /api/auth/login-contexts` 返回的 `contexts.length > 1` 为唯一权威（不读取本地 `login_contexts`）；`loginSuccess`/`useDidShow` 时重取 `/users/me` 与登录点。weapp 与 H5 入口条件已统一（#3805 Owner 裁定 A），差异登记见 `docs/cases/h5-weapp-differences.md` A37。

> #2081：一人多角账号（顾客+员工）以顾客上下文登录时此前无切换入口。多登录点账号登录必经登录点选择页（`/account-select`）选上下文，该页登录成功时将上下文列表落盘 `login_contexts`；`login_contexts` 在退出登录 / 会话失效降级时清除。
> #3243 D6：文案统一为「切换登录点」（登录时选择的是登录点，不是身份）。
> #3805：登录点切换只处理当前已登录账号的上下文/角色/顾客身份切换；weapp 入口改为与 H5 同口径（仅当前账号 `contexts.length > 1` 显示），本地 `login_contexts` 仅保留用于头部「多身份顾客」徽标判定，不再作为入口显隐门槛。游客/单登录点不显示该按钮；其他账号登录走退出登录后的登录页流程。
> 实名认证引导（`!isGuest && !face_verified`，橙色圆点）在编辑资料页内实名区块显示，不在此菜单列表中（#1817）。

---

### 2.7 购物车页 (`/cart`) 【新增】

**布局结构**:
```html
<view class="cart-page">
  <view class="cart-header">
    <text>购物车</text>
  </view>

  <!-- 按租户分组 -->
  <view class="cart-group" wx:for="{{groups}}">
    <view class="group-header">租户: {{item.tenant_id}}</view>
    <view class="cart-item" wx:for="{{item.items}}">
      <image src="{{subItem.images[0]}}" class="item-image" />
      <view class="item-info">
        <text class="item-name">{{subItem.name}}</text>
        <text class="item-brand">{{subItem.brand}} {{subItem.model}}</text>
        <text class="item-price">¥{{subItem.pricing.monthly_rent}}/月起</text>
      </view>
      <button class="btn-delete" bindtap="removeItem" data-id="{{subItem.instrument_id}}">
        🗑️
      </button>
    </view>
  </view>

  <!-- 空购物车 -->
  <view wx:if="{{items.length === 0}}" class="cart-empty">
    <text>购物车为空</text>
    <button bindtap="goHome">去逛逛</button>
  </view>

  <!-- 底部下单栏 -->
  <view class="bottom-bar" wx:if="{{items.length > 0}}">
    <button class="btn-order" bindtap="handleOrder">
      下单 ({{items.length}} 件)
    </button>
  </view>
</view>
```

**交互**:
- **分组显示**：按 `tenant_id` 将购物车中的乐器分组，每组显示租户标识
- **单项删除**：每个乐器项**右上角**有 `×` 控件（`data-testid="cart-item-remove"`，32×32 热区），点击弹出确认后从购物车移除
- **阶梯计价**：购物车自动从 `pricing_v2.tiers` 读取阶梯配置，按租期天数分段计算租金；显示 `（阶梯计价）` 标签而非扁平 `¥N/天 × M天` 公式
- **押金来源**：优先级 `pricing_v2.deposit` > `instrument.deposit` > 旧 `pricing.deposit`
- **合并对话框**：登录后若游客购物车与用户购物车均非空 → 弹窗询问「是否将之前的 N 件乐器合并到当前购物车？」
  - 确认 → 按 `instrument_id` 去重合并，清空游客购物车
  - 取消 → 保持用户购物车，清空游客购物车
- **下单校验**：
  - 未登录 → 跳转登录页，登录后返回购物车
  - 已登录 → 选中乐器进入结算页，调用批量下单 API
  - **批量结算取数（#3108，用户可见契约；判定唯一源 `frontend-mobile/src/utils/checkoutSelection.mjs`，H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 共用同一份判定，禁止各写一份）**：
    - 结算页只包含勾选项：购物车页写入快照 `cart_checkout`（`selected_ids` + 全量购物车指纹 `cart_sig`），结算页把 `selected_ids` 回流到**当前购物车行**（价格/租期取现值，**不得**直接使用快照内的条目副本）
    - `cart_sig` 存在且与当前购物车不匹配（勾选后购物车变过）→ **整体退回全量**，不得「交集结算」
    - 无快照（登录回跳 `post_auth_redirect=/checkout`、深链、历史链接）→ 全量
    - 旧格式快照（只有 `items`，无 `selected_ids` / `cart_sig`）与当前购物车无交集 → 整体退回全量（与指纹不匹配同口径；购物车本身为空时仍为空态）
    - 批量下单成功后两副本都删除 `cart_checkout`（H5 / weapp 同语义）；勾选 0 件时「去结算」保持 disabled
- **数据持久化**：用户隔离存储：
  - 游客：key `cart`
  - 已登录：key `cart_{user_id}`
  - 不同账户购物车互不影响
- **结算登录保护**：点击「去结算」若未登录 → 保存 `post_auth_redirect=/checkout` → 跳转登录页
- **勾选框视觉规范**（#2616，用户可见契约；两端同源生效）：
  - 未选中：`2px` 边框 `#71717A`（对白底 ≈4.8:1，满足非文本控件 3:1）+ `#FFFFFF` 填充（与页面 `#FDFBF7` / 卡片白底拉开层次）
  - 选中：`#B98E5F` 填充 + 白色 `✓`
  - 已租出（`stock_status !== 'available'`，禁用）：`#E4E4E7` 边框 + `#F4F4F5` 填充 + `opacity 0.6`，且点击不得改变选择（#1659 语义）
  - 可点热区 **≥32×32**（视觉框仍 20×20，热区内居中，视觉框顶边保持原 24px）
- **自定义导航头胶囊约束**（#2616，#1510 方法论的落地口径）：
  - `navigationStyle: 'custom'` 的页面（weapp `pages-weapp/cart`、`pages-weapp/home`）头部必须为原生胶囊预留右上角空间：
    右内边距 = `windowWidth - menu.left + 8`（`menu.left` 是胶囊**左边缘绝对 X 坐标**；`Home` 的 `windowWidth - menu.right + 8` 只适用于居中的窄元素，右对齐动作必须用左边缘）
  - 头部上内边距 = `statusBarHeight + 8`；H5 无胶囊 → 右/上内边距保持 `16` / `12`
  - 胶囊 API 不可用或抛错 → 保守兜底 `96px`，**不得**退化为 `0`（退化为 0 即重叠缺陷形态）
  - 右上角动作文案单行（`whiteSpace: nowrap`）且不得被压缩（`flexShrink: 0`）；空间不足时**标题先截断**（标题 `flex: 1 1 0%` + `minWidth: 0`）
- **批量删除「删除所选(N)」**（#2042，既有行为）：有选择时显示于头部右侧，点击走批量删除确认；无选择时不显示该入口
- **已租出覆盖标签**（#2735，用户可见契约；H5 与 weapp 同源，`frontend-mobile/src/pages/Cart.jsx`）：
  - 文案「已被租出」，显示条件 `stock_status !== 'available'`（`isRentedOut(item)`，与勾选框禁用同源）；可租行不显示
  - 位置：封面图容器内底部覆盖条（`position: absolute; left: 0; right: 0; bottom: 0`，半透明黑底）
  - **居中口径**：`textAlign: 'center'` 必须写在**块级覆盖容器**上（`Text` 是内联元素，写在其上不生效）
  - 字号 `9`、白色 `#fff`、`fontWeight: 'bold'` 保持现状；内边距/高度不在本条目调整范围
- **条目布局契约（#3359，用户可见契约；H5 与 weapp 同源，`frontend-mobile/src/pages/Cart.jsx`）**：
  - **租期步进器位置**：位于**封面图正下方**（左列第二个子元素），左列定宽 80；步进器盒 `width: 80`、`height: 30`、显式 `boxSizing: 'border-box'`（weapp 无 preflight）+ 显式 `borderStyle: 'solid'`（只写 width/color 不渲染）；左/右热区各 `22×28`，中间显示 `{days}天`；`+` / `—` 仍走 `adjustRentDays`（1..365 夹紧）
  - **值区（#3361）**：值区可用宽 = `80 − 2×1（边框） − 2×22（热区） = 34px`；值区容器 `overflow: 'hidden'`，`{days}天` 必须**单行**（`whiteSpace: 'nowrap'` + `lineHeight: '28px'` 像素字符串，数字会被当作倍数）；3 位数天数（`100–365`，如 `180天` / `365天`）不得折行、不得溢出盒高 30；**适配规则**：值区宽 ≥ 最宽标签 `365天`（按数字 `0.6em` + CJK `1em`、字号 11 计 ≈ `30.8px`）+ `2px` 安全边距。`1..365` 全范围必须满足该规则（`frontend-mobile/scripts/page-smoke/cart-days-3digit-3361.test.jsx`）
  - **识别码行**：识别码块独占条目首行剩余宽度，**禁止**再与步进器同行（#2963 的识别码全文契约不变，不得改为截断）
  - **单项删除**：条目**右上角** `×`，32×32 热区、`lineHeight` 必须写像素字符串（数字会被当作倍数）；是首行最后一个子元素；已租出条目同样保留（只隐藏步进器）
  - **删除确认文案与副作用不变**（`dialog.confirm('确定要删除该乐器吗？')` → 过滤 → 写 storage → 清 selected → 广播 `cartUpdated`）
  - **H5 与 weapp 同源**：同一 `.jsx`，不新增 `pages-weapp` 专用实现或跨端差异；已租出覆盖标签（#2735）与勾选禁用（#1659）不变
- **身份可用范围**（#2962，用户可见契约；H5 与 weapp 薄壳 `pages-weapp/cart` 同源，实现 `frontend-mobile/src/pages/Cart.jsx`）：
  - **顾客**（`role=USER`、无 `oid`/`tid`）：完整购物车（条目 / 勾选 / 批量删除 / 去结算），行为不变
  - **员工身份**（`utils/role.js` 的 `isStaffRole()` 为真）：只渲染**阻断视图**——保留页头「购物车」标题与返回，正文为「员工账户不支持购物车」+「请切换到顾客身份后使用」+「去首页」（标记 `data-testid="cart-staff-blocked"`）；**不渲染**条目、勾选框、「删除所选(N)」、「去结算」
  - **不清空**本地 `cart_{user_id}`：数据属同一自然人，切回顾客身份原样还在（隐藏 ≠ 删除）
  - **不自动跳转**：避免深链/登录回跳循环，阻断态即为稳定可断言页面
  - **同一身份规则继续适用于 `/checkout` 与 `/payment`**（直链同样阻断，见 §2.14「身份可用范围（#2964）」与 §2.22「确认订单页身份可用范围（#2964）」）：入口隐藏不是安全边界，直链/历史链接/登录回跳必须落到同一阻断视图
- **条目点击进详情**（#2963，用户可见契约；H5 与 weapp 同源，`frontend-mobile/src/pages/Cart.jsx`）：
  - 可点区域 = **封面图**、**识别码块**（SN + 等级/类别气泡）、**阶梯价格块**；点击进入该乐器的详情页
  - 跳转口径：H5 `navigate('/instrument?id=<instrument_id>')`；weapp `Taro.navigateTo({ url: '/pages-weapp/detail/index?id=<instrument_id>' })`（复用 `nav()` 映射，禁止第二套路径）
  - **不可点区域**（点击不导航）：勾选热区、租期 `+`/`−`、单项删除、头部动作（返回 / 批量删除）、「去结算」按钮
  - **`stock_status` 不门控浏览**：已租出行（封面带「已被租出」覆盖条）同样可进详情——进详情是只读动作，`#1659` 只禁选中与提交，详情页自身按 `isRentable` 关闭租赁/加购
  - 脏条目（缺 `instrument_id`/`id`）不导航（不得拼出 `?id=undefined`）
- **识别码全文**（#2963）：标题列识别码（SN）不得单行省略，允许换行（`whiteSpace: 'normal'` + `wordBreak: 'break-all'`），长码即便无可断点也折行展示全文
- **空购物车视觉规范**（#3073，用户可见契约；H5 与 weapp 同源，`frontend-mobile/src/pages/Cart.jsx`）：
  - **水平同轴居中**：图标块（🛒 + 🎸 角标）、主文案「购物车还是空的」、行动链接「去逛逛」三者必须在同一垂直轴上居中对齐
  - **容器盒模型**：空态容器必须 `boxSizing: border-box`（weapp 样式入口无 Tailwind preflight/`@tailwind base`，`width:100%` + 横向 `padding` 按 content-box 计算会溢出 48px、整块相对视口右移 24px）
  - **主文案为块级盒**：`display:block` + `width:100%` + `textAlign:center`；**不得**只依赖父容器 `items-center`（`Text` 是内联元素，weapp 上盒内文字按平台默认 `text-align:left` 贴左，表现为「文字偏左 / 与图标不对齐」）
  - **行动链接**：外层为满宽居中块（`width:100%` + `textAlign:center`），链接自身 `inline-block`，使 `border-b` 下划线仍贴合文字而非横贯整行
  - 文案「购物车还是空的」/「去逛逛」、图标结构与点击行为（`handleGoHome` → 首页）均不变
  - H5 与 weapp 同源：两端共用同一 `.jsx`，本条目是两端共同契约，不新增跨端差异

### 2.8 乐器详情页加入购物车

**按钮**：
- 乐器可租且用户为顾客时显示「加入购物车」
- 已加入购物车 → 按钮变为「已加入购物车」，灰色不可点击
- 已加入时再次点击 → 跳转 `/cart`

**身份可见性**（#2962，用户可见契约）：
- 「加入购物车 / 立即租赁」按钮与浮动购物车图标**仅顾客身份显示**（`isStaffRole()` 为真即员工 → 两者都不渲染，底部只保留既有「乐器可租赁 / 当前乐器可供租赁」提示）
- 员工身份不得通过详情页加购或进入购物车（购物车页另有阻断视图，见 §2.7）

**交互**：
- 点击加入 → 不弹窗、不跳转
- 🛒 浮动图标执行 scale(1→1.25→1) 弹跳动画（300ms ease-in-out）
- 图标仅顾客身份渲染（含角标数字）

**信息卡展示（#2967）**（用户可见契约；H5 `pages/Detail.jsx` 与 weapp `pages-weapp/Detail.jsx` 各自实现、同口径）：
- **标题** = `instrument.name || instrument.sn`，保持**单行省略**：H5 `truncate`、weapp `whiteSpace: 'nowrap'` + `textOverflow: 'ellipsis'`（#1842「标题与押金不交叠」契约不回退），测试锚点 `data-testid="detail-title"`
- **「识别码」只读行**：信息卡内展示完整 `sn`（`data-testid="detail-sn"`），不得单行省略 → `whiteSpace: 'normal'` + `wordBreak: 'break-all'`；长码即便无可断点也必须折行展示全文
- 公开详情接口 `GET /api/public/instruments/:id` **不返回 `name`** → 顾客端标题实际渲染 `sn`，因此该只读行是读全识别码的唯一路径
- weapp 端该行使用**内联样式**（不依赖 Tailwind 任意值/变体类；`postcss wxsCompat` 会静默删除此类规则）

---

### 2.9 维修域页面设计（#1888）

> 来源：维修域全面静态审计（#1877-#1889）。本节定义**目标行为**（R1-R7 规则落地后），实现差距逐项标注关联 Issue；执行修复时以本节为验收依据。

#### 2.9.0 角色 × 页面矩阵与全局规则

| 页面 | 顾客 USER | 网点员工 site_member/admin | 维修师傅 repair_technician |
|------|:---:|:---:|:---:|
| `/my-repairs` | 我的维修工单列表 + 创建入口 | 本网点维修工单列表 + 待发回填物流 | 我的维修 + 待维修列表 |
| `/repair` | ❌ 不可达 | **验收面板**（已修复 · 本站点 · 非本单维修人） | 维修面板（开始/记录/完成/接手） |
| `/repair-request` | 维修工单详情 + 接受/拒绝报价 + 支付 + 评价/申诉 | 本单站点：收发货/过程记录 | 本单站点 / 覆盖该站点的商户级技师（JWT fn_roles 含 repair_technician 且 oid==tid）：报价/维修/过程记录 |
| `/create-repair` | **已删除（#2055）** | — | — |
| `/receiving-repair-scan` | ❌ | 收货识别 | — |
| `/staff/repair-scan` | ❌ | 转出中转处理 | — |
| `/repair-quote` | ✅（接受报价后跳支付） | — | — |
| `/repair-payment-complete` | ✅ | — | — |

**全局规则（R1-R7）**：
- **R1 禁止自验收**：`/repair` 验收操作仅**乐器所在站点**的 `site_admin/site_member` 且 `≠ repair_worker_id`（兼职身份也不例外）
- **R2** 进入维修（定损/收货 damaged）时写入 `current_site_id` = 操作员站点（回退 order.org_id）
- **R3** 验收驳回原因写入 `repair_records`（comment 前缀「验收驳回：」），记录列表可见
- **R4** 接手仅限同站点（操作员站点 ∩ 乐器 current_site_id）
- **R5** 改派负责人仅 `site_admin`
- **R6** 遗留维保（maintenance）模块废弃（前端 4 页/路由移除，表数据保留）
- **R7** 报价可见性：顾客本人 / 该单所属站点成员 / 覆盖该站点的商户级技师（JWT fn_roles 含 repair_technician 且 oid==tid）；无归属返回空集

**通用要求**：错误反馈一律 `dialog.alert`（weapp 无全局 alert）；时间按 §1.6；照片经 `photoSrc` 补 origin + 点击 `previewImage`；异步按钮须 loading/disabled 防重；跨端控件用 Taro 组件（禁原生 `<textarea>/<input>`）。

#### 2.9.1 维修中心 `/my-repairs`

**角色视图**（顶部 tab 由角色生成）：
- 顾客：我的维修服务（`user/repair-services`）+ 只读「历史维修工单」区（本人 `repair_requests`，仅查看/跟进，**无创建**——创建已废弃 #2055）
- **当前登录组织上下文（#3656 Rev3，Owner 2026-12-20 定稿）**：PC `/repair/requests` 与移动端 `/my-repairs` 统一只消费 `GET /api/site-members/me` 的 `repair_access`（`tabs/default_tab/work_scopes/default_work_scope/service_scopes/default_service_scope/can_claim`）；角色只按**当前登录组织关系**判定，禁止合并其它组织、本地 `site_members`、`users.roles` 做能力放大。
- 商户员工（`merchant_staff`/`merchant_admin`，非维修师）：`tabs=["service","warranty"]`、默认服务单；服务单范围仅 `all`（本商户服务单，`GET /api/admin/repair-services?scope=all&page=1&page_size=25`）；工单范围 `all`/`unassigned`（默认 `all`，`GET /api/repair-requests?scope=all`）。
- 纯维修师（`repair_technician`）：`tabs=["service","warranty"]`、默认服务单；服务单范围 `mine`（维修师工作台 `GET /api/repair-services?scope=mine`）；工单范围 `mine`/`unassigned`（默认 `mine`，移动端分别 `GET /api/repair-requests?scope=mine` 与 `?scope=unassigned`，合并去重）。
- 组合身份（维修师 + 商户管理/员工）：`tabs=["service","warranty"]`、默认服务单；服务单 `all`/`mine`（本商户列表 + 维修师工作台）；工单 `all`/`mine`/`unassigned`（默认 `all`）；`can_claim=true`。
- 网点级（`site_admin`/`site_member`）：`tabs=["warranty"]`、默认维修工单；仅本网点，工单范围 `all`/`mine`（`all`=本网点全部、`mine`=本站点 `created_by` 本人）；**无服务单 Tab、不请求服务单接口**（接口 403）；保留「填物流发回」动作（`return_pending`）+ **待验收乐器列表**（本站点 `repair_completed`，`repair/acceptance`，「去验收」→ `/repair?instrument_id=`，#1892）。
- 平台/系统管理员、顾客/未知：`tabs=[]`，不请求任何内部列表端点；不显示 Tab。
- 默认 Tab 由 `default_tab` 决定；显式 `?tab=service|legacy` 优先；旧 `scope=site` 已移除；接口 403/异常显示中文错误文案与重试，不显示误导性空态；不新增原生 HTML 交互/媒体标签（仅 Taro 组件）。

- **工作台初始分组（#3679）**：`TechRepairSections` 接受 `initialGroup`（来源 `useSearchParams().get('group')`，白名单六组 `pending_quote` / `pending_payment` / `shipping` / `working` / `pending_return` / `done`）；显式 `?group=<key>` 于首次加载选中该组（可为空组），无 `group` 或非法值回退第一个非空组默认逻辑（`pending_quote → pending_payment → shipping → working → pending_return → done`，全空回退 `pending_quote`）；用户手动点选状态格后不再自动切换（含刷新/排序重取）；个人中心入口映射：待报价→`pending_quote`、维修中→`working`、已完成→`done`。

**交互**：
- 列表项点击 → `/repair-request?request_id=` 或 `/repair?instrument_id=`（`nav()` 跨端封装）
- 「填物流发回」异步按钮须 loading/disabled（防重复提交）
- 扫码入口：员工/维修师视图提供扫码按钮 → `/receiving-repair-scan` 或 `/repair?instrument_id=`
- 列表项文本分行：SN / 状态各自 `<View>` 包裹（ui.md:110）

**底部导航（#2083 统一约定；底部安全区 #3700）**：
- **底部安全区**：`components-weapp/BottomNav.jsx` 的 `paddingBottom = 6 + getSafeAreaBottomInset()`（背景铺底、图标文字位于系统经典三键导航栏上方）；H5 `components/BottomNav.jsx` 使用 `env(safe-area-inset-bottom)`；手势导航 inset=0 时保持原 padding，不额外留白。
- **tabs 一律由 `components/BottomNav.jsx`（H5）/ `components-weapp/BottomNav.jsx`（weapp）按当前账户角色构造**，页面只传 `active` / `badges`（H5 另传 `navigate`；weapp Home 另传 `tenant` 以透传 `tab_params`）。**禁止页面自行拼 `tabs` 数组**（#2083 事故根因：各页显隐口径漂移，Profile 漏过滤导致纯师傅仍见租赁）。
- 判定统一 `utils/role.js` 的 `isPureTechnician(roles)`（roles 来自 `GET /site-members/me` = 网点角色 ∪ JWT `fn_roles`）：纯维修师（无 `site_admin`/`site_member`）隐藏「商城」tab（H5 + weapp 一致，#1884；#2175 由原「租赁」tab 更名）。
- **角色刷新（#3722）**：`BottomNav` 角色来源统一由共享 `hooks/useSiteRoles.js` 拉取；挂载、平台 `useDidShow` 页面重新显示（weapp tab `switchTab` 复显 / H5 `pageshow`/`visibilitychange`）与 `loginSuccess`（登录/切换登录点/切换账号）时刷新；按当前 token 缓存角色，token 变化或清除时丢弃旧角色与在途过期响应；未登录/游客不拉取角色、按顾客显示「商城」；纯维修师在首页/维修/我的底栏均为三项（首页/维修/我的）并隐藏「商城」。
- 导航语义统一：首页/商城/我的用 tab 切换（weapp `switchTab`）；维修 tab 员工 → `my-repairs`、顾客 → `tech-list`（weapp 以 `navigateTo`，栈深 ≥9 时 `reLaunch`；同一 tab 重复点击 no-op）。
- **#2175 调整**：底条「租赁」tab 改为「商城」（`/mall`，图标 `assets/mall.png`）；「我的租赁」`/my-leases` 由 tab 降为**二级页**（weapp `navigateTo`），顾客入口 = 个人中心菜单「我的租赁」，员工入口 = 金刚区「订单管理」；页头带 `←` 返回。
- **#2210 商城页内容**：`/mall` 读取 `GET /public/mall-images`（平台级全站配置，`mall_images` 表，与租户无关）竖排**无缝**展示图片列表（weapp `<Image mode="widthFix">`）；点击 `link_url` 非空则跳转、为空则**不跳转**（仅 `previewImage` 大图预览）；列表为空回退「建设中，敬请期待」；tabBar 页经 `useDidShow` 刷新，避免返回/切回后陈旧。
- **#2176 回退**：底条「维修」员工端目标恢复为**维修页 `my-repairs`**（`navigateTo`，栈深 ≥9 `reLaunch`）；`tech-repair-workbench`（独立工作台）为**二级页**（`navigateTo`），**不再**注册为 tabBar 页（回退 `5b063d7c` 的导航偏离）。

#### 2.9.2 维修工作台 `/repair`（共享页，按状态×角色裁剪）

| repair_status | 员工（本站点） | 维修师（本单负责人） | 其他维修师 |
|---|---|---|---|
| `repair_pending` | 开始维修 | 开始维修 | 开始维修（谁点谁负责） |
| `repair_in_progress` | 信息视图 | 添加记录 + 维修完成 | 显示负责人 + 接手（同站点，R4） |
| `repair_completed` | 验收通过 / 验收不通过（R1、R3） | 「已修复，等待网点员工验收」信息卡（无按钮） | 仅状态信息 |

- **添加记录**：评论 + 照片（H5 `input capture` / weapp `Taro.chooseImage`，最多 10 张，缩略图可预览）；「维修完成」后端要求至少一条含照片的记录
- **验收不通过**：必填原因（weapp `Taro.showModal editable` / H5 `prompt`）；提交后乐器回 `repair_in_progress`，原因写入维修记录（R3）
- **验收通过**：乐器回 `available`，清空 `repair_status/repair_worker_id`
- 面板展示：乐器信息 / 定损信息 / 维修记录（`时间 · 提交人` + 照片网格）
- loading：每个操作按钮独立 loading（`处理中...`），互斥禁用

#### 2.9.3 维修工单详情 `/repair-request`

**可见性**：顾客本人 / 该单站点（`site_id`、`transit_site_id`、`controlled_site_id`）成员 / 覆盖该站点的商户级技师（JWT fn_roles 含 repair_technician 且 oid==tid，覆盖本商户所属网点）；其余 404（防探测）。受控情形对站点成员脱敏顾客联系信息（§双向脱敏）。**#2229 注**：受控商户维修**当前不支持**，故 PC 商户/网点管理员服务单列表所见顾客信息为**完整值**（不脱敏）；维修师信息对用户、用户信息对商户**双向可见**。

**阶段面板**（按状态 + 站点归属）：
- 待估价：报价列表（R7 隔离）+ 维修师报价表单（技师：本单站点有效角色含 `repair_technician`，或覆盖该站点的商户级技师；报价归属工单站点）
- 待付款：支付入口（顾客）；价格明细（分 → /100）
- 待发送：填物流（顾客）
- 已发货/转入中：网点/中转网点收货（含拆箱拍照）
- 维修中：维修师过程记录（**技师/员工可见输入表单**，含覆盖该站点的商户级技师）+ 完成维修；重新报价（仅一次）
- 待发回：员工填发回物流
- 已发回：顾客确认收货 → 评价/申诉

**过程记录面板**（`RepairRecordPanel`）：
- 跨端控件（Taro Textarea/Input + `platform.uploadFile` + weapp `Taro.chooseImage/chooseMedia`）
- 记录列表：正文 / 照片网格（可预览）/ 操作人 + 时间分行显示

#### 2.9.4 创建维修工单 `/create-repair`（**已删除 #2055**）

- **状态**：页面 + H5 路由 + weapp 薄壳 + `app.config.ts` 注册 + `navigation.js` 映射 + 端点 `POST /repair-requests` **已全部删除**。
- **原因**：顾客手选「商户-网点」的 v3 创建流程废弃。新路径：顾客 → 维修师列表 `/tech-list` → 维修师详情 → 创建维修服务单（`repair-service-create?technician_id=`，`POST /user/repair-services`）。
- **保留**：`GET /repair-requests`（顾客只读历史「历史维修工单」区 + 员工网点维修工单列表）与在途单操作端点。

#### 2.9.5 扫码工作页（员工）

- **收货识别 `/receiving-repair-scan`**：输入/扫描乐器识别码 → 匹配维修工单（显示状态/受控）→ 拆箱拍照 → 确认收货（`transit_in` 场景）
- **转出中转处理 `/staff/repair-scan`**：输入返回运单号 → 匹配转出单 → 拆箱拍照 → 提交转出（`transit_out` 场景）
- 两页均需**站点员工角色**（非员工显示无权提示）；入口：`/my-repairs` 员工视图扫码按钮
- **文档勘误**：ui.md 历史路由表把 `/staff/repair-scan` 标注为「维修扫码」，实际为「转出中转处理」（本节为准）

#### 2.9.6 报价页 `/repair-quote`（顾客）

- 展示报价对比（材料/服务/物流/工期/评论）；接受报价 → 跳转支付
- 支付按钮守卫：`paying` 状态生效（防重复点击）

#### 2.9.7 支付完成 `/repair-payment-complete`（顾客）

- 展示支付金额；提供返回维修工单详情入口

---

### 2.10 用户申诉 (UserAppeal)

**路由**: `/user/appeals`

**权限**: 用户本人

**功能点**:
- 申诉列表
- 申诉详情
  - 定损通知（照片、评论、金额）
  - 同意定损按钮
  - 申诉提交表单
- 申诉提交
  - 输入申诉理由
  - 支持上传反驳证据

**状态流转**:
- 收到定损通知后 72 小时内可操作
- 同意：押金扣除，生成退还事务或支付页面
- 申诉：进入经理仲裁流程
- 超时未操作：按申诉处理


---

### 2.11 用户订单详情 (Customer Order Detail)

**路由**: `/order/:id`
**组件**: `frontend-mobile/src/pages/OrderDetail.jsx`

**权限**: 需要登录，仅可查看本人订单（后端 `user_id` 过滤）

**入口**: Profile 页「当前租赁」/「租赁历史」点击订单卡片

**数据来源**: `GET /api/orders/:id`

**展示项**:
- 订单编号（大字醒目）
- 当前状态标签
- 超期警告条（红框，显示逾期天数 + 累计逾期费 + 日费率）
- 乐器信息：图片轮播、SN、类型、级别、商户、网点
- 配送信息：下单人、收货地址
- 租期信息：租期起点、预计天数、预计到期日
- 日期口径（#1847）：`end_date` 列存租期末日（start + rent_days − 1）；「预计到期日 / 预期归还日」展示 = start + rent_days（归还截止日，LeaseInfo 计算口径）。租期展示一律走计算口径，裸读 end_date 会比预期归还早一天
- 费用信息：日租金、租期天数、分级计价明细、押金、物流费、逾期费；结算相关费用按 §2.14a 四段式分账展示（实付部分 → 实际应付部分 → 分账结算[乐币明细 + 现金明细] → 结算状态与操作），只读 `fee_detail.paid_block` / `fee_detail.payable_block` / `fee_detail.points_account` / `fee_detail.cash_account` / `fee_detail.payable_account`，前端不做金额合计、差额或方向推算
- 结算明细（已完成订单，旧逐项展示口径 superseded）：按 §2.14a 四段式展示实际租金、逾期费、物流费、损坏赔偿、乐币明细、现金明细与结算状态；`deposit_refunding` 状态统一显示「结算处理中」；现金方向只读 `cash_account.net_cash_direction`（`refund|shortfall|none`），不展示跨账户「净额」
- 退款区（#3584，旧口径 superseded）：旧「退款区」以「退款合计」/ `settlement.total_refund` 作为退款展示与「已退款/无需退款」判定的口径已被 §2.14a 取代——改按分账结算（乐币明细 + 现金明细）与「结算状态与操作」展示；展示与状态判定只读 `settlement.refund_status` / `cash_account.net_cash_direction` / `settlement.payable_shortfall`，不得再以 `settlement.total_refund > 0` 驱动退款区或状态，禁止前端把现金退款 / 乐币退还 / 预付点相加
- 收支记录（#3584，渠道分组）：逐条渲染后端的 `payment_records` / `refund_records`；退款记录按渠道分组，固定顺序「现金退款」→「乐币退还」→「其他」（仅渲染存在的分组），`method` 映射：`wechat_pay` →「现金退款（微信）」、`gift_points` →「乐币退还」、`cash_withdrawal` →「现金退款」、`prepaid` →「预付点」、空/未知 →「退款」；H5/weapp 共用 `frontend-mobile/src/utils/refundDisplay.js` 的 `formatRefundMethodLabel`（未知渠道 fail-safe 回退「退款」，不得回退为「微信」）；禁止「退款 · 微信」混合行与跨账户「退款合计」
- 订单日志：时间线视图（下单 → 付款 → 发货 → 租赁中 → 归还 → 结算确认）

**错误态（#3756）**：仅 HTTP 404 或业务码 `40400` 显示「订单不存在」；其它非 200/网络错误显示明确可重试错误文案（`resolveErrorMessage`，如后端用户文案 `结算计算失败，请稍后重试`）与「重试」按钮，不得误报「订单不存在」。历史 `fee_detail` 缺 `points_account`/`cash_account`/`payable_account` 对象时按无账户态渲染既有 `paid_block`/`payable_block`，不崩溃。

**状态按钮**:

| 状态 | 按钮 | 行为 | 确认弹窗 |
|------|------|------|---------|
| `reserved` | 支付 | `POST /orders/:id/pay` | 二次确认 |
| `paid` | 取消订单 | `POST /orders/:id/cancel` | 二次确认 |
| `pending_shipment` | 取消订单 | `POST /orders/:id/cancel` | 二次确认 |
| `in_transit` | 取消订单 | `POST /orders/:id/cancel` | 二次确认 |
| `shipped` | 确认收货 | 跳转 `/receive/:id` | — |
| `in_lease` | 归还 | 跳转 `/return/:id` | — |
| `in_lease` | 续期 | 跳转 `/renewal/:id` | — |
| `expired` | 归还 | 跳转 `/return/:id` | — |
| `expired` | 续期 | 跳转 `/renewal/:id` | — |
| `returning` | 无 | 显示「乐器归还中，等待验收」 | — |
| `cancelled` | 无 | 显示「该订单已取消」 | — |
| `returned` / `completed` / `transferred` | 无 | 显示「该订单已完成」 | — |

**订单操作按钮文案/色值统一对照表（#1849）**：

同一动作在 列表（MyLeases）/ 详情（OrderDetail）× H5 / weapp 四个表面使用同一文案与色值；权威值来源 = 详情页现值。导航行为不在统一范围（列表「确认收货」仍跳详情）。

| 动作 | 统一文案 | 统一色值 | 出现表面 |
|------|---------|---------|---------|
| 支付 | 支付 | `#000000` 黑 | 列表+详情（顾客 reserved）|
| 取消订单 | 取消订单 | `#ef4444` 红底白字 | 列表+详情（reserved/paid/pending_shipment）|
| 确认收货 | 确认收货 | `#16a34a` 绿 | 列表+详情（shipped/in_transit，顾客）|
| 续期 | 续期 | `#2563eb` 蓝 | 详情（in_lease/expired，顾客）|
| 归还 | 归还 | `#f97316` 橙 | 列表+详情（in_lease/expired，顾客）|
| 发货 | 发货 | `#000000` 黑 | weapp 列表 + 双端详情（paid/pending_shipment，员工；H5 列表见 #1846）|
| 接收并转发 | 接收并转发 | `#06b6d4` 青 | 详情（in_transit，员工）|
| 代收货 | 代收货 | `#15803d` 深绿 | H5 详情（shipped，员工；weapp 见 #1846）|
| 接收 | 接收 | `#be123c` 玫红 | 列表+详情（returning 无补缴，员工）|
| 退款 | 退款 | `#d97706` 琥珀 | 详情（deposit_refunding，员工）|
| 终态/归还中占位 | （状态文案）| `#71717a` 灰字浅灰底 | 列表+详情（无动作状态）|

**超期提醒**:
- 当 `status === 'expired'` 或 `in_lease` 且 `end_date < now` 时，在状态区域下方显示醒目红框
- 内容：超期 X 天 · 累计逾期费 ¥XXX（¥XX/天）

**路由**: `/user/rentals`

**权限**: 用户本人

**功能点**:
- 租赁会话列表
  - 乐器类别
  - 到期时间
  - 当前状态
- 租赁详情
  - 乐器信息（图片、品牌、型号）
  - 租赁周期
  - 日/周/月租金
  - 押金说明
- 归还操作
  - 点击期满的租赁会话
  - 输入物流信息
  - 提交归还请求

**状态说明**:
- active: 租赁中
- expiring_soon: 即将到期（3天内）
- overdue: 已逾期


---

### 2.12 乐器浏览 (InstrumentBrowse)

> 内容已归入正文 §2.2 首页（乐器浏览），本节保留编号作占位。


---

### 2.13 乐器详情 (InstrumentDetail)

> 内容已归入正文 §2.3 乐器详情页，本节保留编号作占位。


---

### 2.14 订单支付 (OrderPayment)

**路由**: `/orders/:id/payment`

**权限**: 用户本人

**功能点**:
- 订单确认
  - 乐器信息
  - 租赁时间
  - 租金明细（按天/周/月计算）
  - 押金金额
- 收货地址确认
- 支付方式选择
- 支付确认

**说明**: 完成支付后，乐器进入预订状态

**身份可用范围（#2964，用户可见契约；H5 `frontend-mobile/src/pages/Payment.jsx` 与 weapp `frontend-mobile/src/pages-weapp/payment/Payment.jsx` 是两份独立实现，两端逐字一致）**:
- **顾客 / 游客**：完整支付页（金额明细 / 优惠码 / 点数选择 / 支付按钮），既有行为不变
- **员工身份**（`utils/role.js` 的 `isStaffRole()` 为真，即 JWT `oid`/`tid` 非空或角色非 `USER`/`GUEST`）：
  - 只渲染**阻断视图**：标题「员工账户不支持支付」+ 说明「请切换到顾客身份后使用」+ 动作「去首页」（`data-testid="payment-staff-blocked"` / `payment-staff-go-home`）
  - **不渲染**支付按钮、金额明细、优惠码、点数选择
  - 两个数据 effect 首行短路：员工态**不发** `/api/pay/calculate` 与 `/api/orders/:id/credit-status`
  - **不自动跳转**（同 §2.7 口径）；weapp「去首页」用 `Taro.switchTab`（Home 是 tabBar 页）
- 在途订单不受影响：**服务端支付链路不加身份门控**（同一自然人切回顾客身份可继续支付，见 `api.md` §6.2 说明与本页既有语义）

**结算类支付子项（#3711，H5 + weapp 同口径）**:
- 覆盖 `damage` / `payment_shortfall` / `appeal` / `refund` / 取消退款；页面只读服务端计算的 `details` 分账户字段（`points_account` / `cash_account` / `payable_account`，以 `/pay/api` 计算 details 为准），前端不做金额合计/差额/方向推算。
- 现金方向按 `net_cash_direction` 互斥展示：`refund` →「应退现金 ¥X」、`shortfall` →「应补缴现金 ¥X」、`none` →「无需现金退补」；不得同时出现两个现金方向。
- 乐币消耗 / 退还按点数 + 面值分列（如「消耗 1 点（面值 ¥1.00）」「退还乐币 9 点（面值 ¥9.00）」），点数不带负号；损坏赔偿统一写「损坏赔偿」；文案与颜色语义按 §1.8，四段式字段与只读边界按 §2.14a。
- 不得出现旧混合数字「应退 ¥7」「应退款 ¥9」；`net_cash_direction=refund` 或 `none` 时不得显示付款动作。
- 补缴页（`payment_shortfall`）不引用退款进度，按服务端 details 展示券后租金 / 物流费 / 逾期费 / 损坏赔偿 / 应付合计 / 已收现金 / 乐币消耗 / 乐币退还分列；weapp 仍使用 Taro 组件。


**批量支付汇总页（#3833）**:
- **路由**：H5 `/batch-payment?order_ids=id1,id2,...`；weapp `/pages-weapp/batch-payment/index?order_ids=...`（共享 `pages/BatchPayment.jsx`，两端同批注册 `ROUTE_MAP` / `app.config.ts` / 薄壳）
- **展示**：汇总卡展示订单数量、订单合计与待支付合计（`¥` 两位小数，取后端 `payable_amount` 分口径）；逐单行展示乐器名/订单号/状态/应付金额
- **逐单入口**：`reserved` 且需评测未 approved →「去评测」；其余 `reserved` →「去支付」；已支付/已取消无支付按钮；点击跳转 `/payment?...&return_path=...` 或 `/credit-assessment?...&return_path=...`
- **回跳**：支付成功后按合法 `return_path` 回到汇总页（仅 `type=rent`）；无 `return_path` 保持 `/success?order_id=...`
- **终态**：全部订单已支付显示完成态与「查看我的订单」；缺失 `order_ids` 显示「缺少订单信息」+「返回我的订单」

**一键合并支付（#3880）**:采用微信支付 APIv3 合单支付，
- **主按钮**：仅当无加载失败、无待评测行、可支付行 2–10 单时渲染 `data-testid="batch-pay-all"`「一键支付全部（N单） ¥X」，**金额=待支付合计**；`isPaying` + `payingRef` 同步防重复提交
- **阻塞提示**：存在待评测行/超过 10 单/加载失败时不显示一键按钮，渲染 `data-testid="batch-combine-hint"` 失败显式提示；**逐单入口保留**（逐行去支付/去评测可达）
- **支付流程**：点击发 `POST /api/pay/prepay`（`order_ids` 2–10 单，header `x-client-platform` h5/weapp）；H5 复用 `components/PayQrOverlay` 二维码 + `/pay/query` 轮询，weapp 调 `Taro.requestPayment`；成功后 toast + 重载订单显示完成态
- **后端口径**：金额=待支付合计由服务端权威重算；合单回调与查询按子单记账（逐单入口保留、失败显式提示），本页只消费 prepay/query 响应

---

### 2.14a 结算四段式分账展示契约（#3709 / #3710 / #3711）

> 本节是结算相关页面与通知的唯一展示契约；文案与颜色语义统一遵循 §1.8。旧展示口径在 §2.14a.6 逐项标记 superseded / deprecated，任何页面不得再以旧字段作为展示、合计或方向来源。

#### 2.14a.1 适用范围与页面覆盖

- 移动端 `OrderDetail.jsx`（H5 `frontend-mobile/src/pages/OrderDetail.jsx` + weapp `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`）
- 移动端 `Payment.jsx`（H5 `frontend-mobile/src/pages/Payment.jsx` + weapp `frontend-mobile/src/pages-weapp/payment/Payment.jsx`，覆盖 `damage` / `payment_shortfall` / `appeal` / `refund` / 取消退款）
- 移动端 `ReturnSettlement.jsx`
- 移动端 `MessageDetail.jsx`（H5 + weapp，独立契约见 §2.14b）
- 员工端订单详情（`StaffOrderDetail` 路由共用 `OrderDetail.jsx`，weapp 独立页面同口径，见 §3.12）
- PC 端 `frontend-pc/src/pages/OrderDetail.jsx`（见 §3.33）

#### 2.14a.2 数据来源与只读边界

- 只读字段（页面不得自造或推导）：
  - `fee_detail.paid_block` / `fee_detail.payable_block` / `fee_detail.points_account` / `fee_detail.cash_account` / `fee_detail.payable_account`；
  - `settlement.refund_status` / `settlement.refund_method` / `settlement.payable_shortfall` / `settlement.breakdown.prepaid_points_used_cents`；
  - `payment_records` / `refund_records`；
  - 结算预览页只读 `GET /api/user/settlements/:id/calculate` 的同名账户对象（`points_account` / `cash_account` / `payable_account`）；
  - 支付确认页只读 `/pay/api` 计算 `details` 的分账户字段；
  - 通知详情只读 `ref.damage` 分账户字段（见 §2.14a.5）。
- 复用字段清单：`payable_account.payable_total_cents`（与 `payable_block.subtotal` 逐分一致）、`points_account.used_points` / `points_account.consumed_points` / `points_account.refund_points` 及 `points_account.used_cents` / `points_account.consumed_cents` / `points_account.refund_cents`、`cash_account.cash_paid_collected_cents` / `cash_account.cash_refundable_cents` / `cash_account.cash_shortfall_cents` / `cash_account.net_cash_cents` / `cash_account.net_cash_direction`、`payable_account.overdue_fee_cents` / `payable_account.shipping_fee_cents` / `payable_account.damage_fee_cents`、`payable_block.damage_fee.amount`。
- **前端不做任何金额合计、差额、方向推算**；现金方向只读 `net_cash_direction`（`refund|shortfall|none`），未知/缺失时不显示方向行。
- 旧字段 `net_block` / `total_refund` / `fee_items` / `discounted_due` 不再作为展示、合计或方向来源（`net_block` 标注 deprecated / superseded）；毛额 `*_gross_cents` 仅用于对账/明细，不得作为并存动作下发。
- **金额定稿**：定损接受 / 申诉终裁 / 验收后为最终金额，不标「预估」；补缴展示与退款状态互不阻塞。

#### 2.14a.3 四段式结构（固定顺序）

所有结算相关页面按固定顺序展示四段：**实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作**。

1. **实付部分**
   - 合同租金（下单日期、阶梯明细）、优惠券抵扣、押金（金额为 0 显示「免押金」）、续费（各次阶梯与优惠）；
   - 合计实付（`paid_block.subtotal`）；
   - 支付构成：`乐币消耗 X 点（面值 ¥Y）`（`points_account.used_points` / `points_account.used_cents`）；`现金实付 ¥Z`（`cash_account.cash_paid_collected_cents`）；`预付点` 仅 `settlement.breakdown.prepaid_points_used_cents > 0` 时显示。
2. **实际应付部分**
   - 实际租金（按实际租期阶梯明细）、优惠券抵扣、逾期费、物流费、**损坏赔偿**（`payable_block.damage_fee.amount`，缺失回退 `payable_account.damage_fee_cents`，红色 `#ef4444`）；
   - 实际应付合计（只读 `payable_block.subtotal`，缺失回退 `payable_account.payable_total_cents`，前端不做加法）；
   - 支付构成：`乐币消耗 X 点（面值 ¥Y）`（`points_account.consumed_points` / `points_account.consumed_cents`）；`现金应付 ¥Z`（`cash_account.cash_shortfall_cents`）；
   - 与实际应付金额相同的「（折后）应付」不重复展示（旧行 superseded）。
3. **分账结算**
   - **乐币明细**（标题不得写「乐币账户」）：
     - `使用乐币 X 点`（`points_account.used_points`）；
     - `本单消耗 X 点（面值 ¥Y）`（`points_account.consumed_points` / `points_account.consumed_cents`）；
     - `退还乐币 X 点（面值 ¥Y）`（`points_account.refund_points` / `points_account.refund_cents`，点数不带负号；退还 > 0 绿色 `#16a34a`，零值灰色 `#71717a`）。
   - **现金明细**（标题不得写「现金账户」）：
     - 固定显示 `已收现金 ¥X`（`cash_account.cash_paid_collected_cents`，非零黑色 `#000000` / 零值灰色 `#71717a`）；
     - 只显示唯一方向：
       - `net_cash_direction=refund` → `应退现金 ¥X`（`cash_account.cash_refundable_cents`，绿色 `#16a34a`）；
       - `net_cash_direction=shortfall` → `应补缴现金 ¥X`（`cash_account.cash_shortfall_cents`，红色 `#ef4444`），并附明细 `其中：逾期费` / `其中：物流费` / `其中：损坏赔偿`（取 `payable_account.overdue_fee_cents` / `payable_account.shipping_fee_cents` / `payable_account.damage_fee_cents`，仅 > 0 时显示，不求和）；
       - `net_cash_direction=none` → `无需现金退补`（灰色 `#71717a`）；
     - 「应退现金」与「应补缴现金」两方向不得同时出现；
     - 禁止展示跨账户混合「退款合计」「净额」，不得将乐币面值与现金相加。
4. **结算状态与操作**
   - 状态徽标：`待补缴` / `结算处理中` / `退款失败` / `已退款` / `已完成` / `处理中`（橙色 `#f59e0b` 表示待补缴 / 结算处理中 / 处理中，红色 `#ef4444` 表示退款失败，绿色 `#16a34a` 表示已退款 / 已完成）；
   - `refund_status` 驱动退款状态：`pending` → 待补缴（有 `payable_shortfall > 0`）或处理中；`refunding` → 退款处理中；`completed` → 有现金退款显示已退款、仅退乐币同步完成显示已完成、无资金动作显示无需退款；`failed` → 退款失败并允许重试；
   - `deposit_refunding` 状态标签统一为「结算处理中」（旧文案「押金退款中」superseded）；
   - `payable_shortfall > 0` 在任意订单状态（含 `completed`）均显示需补缴金额：顾客侧「去补缴」、员工侧「待顾客补缴」；
   - 员工退款按钮不得因待补缴而禁用，仅按退款处理中/加载态门控；
   - 顾客补缴后员工侧提示「顾客已补缴 ¥X」（取 `cash_account.cash_shortfall_cents`，取消/过户订单不误显）；
   - 仅退乐币同步完成显示「已完成」。

#### 2.14a.4 收支记录按渠道分列

- 支付记录/退款记录逐条展示；退款记录按渠道分组，固定顺序为「现金退款」→「乐币退还」→「其他」（仅渲染存在的分组）。
- 渠道中文映射：`wechat_pay` → `现金退款（微信）`、`cash_withdrawal` → `现金退款`、`gift_points` → `乐币退还`、`prepaid` → `预付点`、空/未知 → `退款`（fail-safe，不得回退「微信」）。
- 禁止「退款 · 微信」混合行；禁止跨账户「退款合计」「净支出」「净额」。

#### 2.14a.5 定损 / 补缴 / 退款确认页与通知

- 定损通知 / 确认框 / 消息详情（`ref.damage`、订单详情 `damage` 面板）：`refund` / `shortfall` 仅表示现金应退 / 应补缴，按 `net_cash_direction` 互斥；乐币退还由 `points_refund`（点）/ `points_refund_cents`（面值分）单列；按实际存在项分列展示「应退现金 ¥X」/「需补缴 ¥X」/「乐币退还 X 点（面值 ¥Y）」，不得出现旧混合数字「应退 ¥7」「应退款 ¥9」，不得把乐币面值与现金退补混成单一退款/补缴金额；接受定损后 `amount` / `pay_amount` = 现金补缴 `shortfall`，现金方向为退款/零时不得引导付款；通知标题统一「结算通知」，文案不写「仅」字。
- 收据 / 结算通知：应付合计取 `payable_account.payable_total_cents`；显示租金（券后）/ 物流费 / 逾期费 / 损坏赔偿分项；乐币行显示「乐币消耗：N 点（面值 ¥X）」（`points_account.consumed_points`）与「乐币退还：N 点（面值 ¥X）」（`points_account.refund_points`，> 0 时显示）；现金行按 `net_cash_direction` 互斥显示「应退现金 ¥X」或「应补缴现金 ¥X」；不得把乐币与现金相加为单一合计，有几项写几项（不写「仅」字）。
- 补缴页 / 补缴通知：补缴确认页按服务端 `payment_shortfall` details 展示券后租金、物流费、逾期费、损坏赔偿、应付合计、已收现金、乐币消耗、乐币退还分列；补缴通知只围绕补缴义务，不引用退款进度/退款金额；补缴成功通知独立幂等（重放与并发回调不重发）；结算/补缴通知标题统一「结算通知」。
- 退款确认页 / 取消退款页：现金退款与乐币退还分列，不混加；旧 `total_paid` / `total_refund` 为 deprecated 兼容字段，仅兼容展示，不作为新页面金额合计或方向判定。

#### 2.14a.6 Superseded 旧口径表

| 旧口径（已废弃 / superseded） | 新契约（当前唯一口径） |
|---|---|
| 「退款合计」/ `settlement.total_refund` 驱动退款区（superseded） | 四段式分账结算 + 收支记录渠道分组（现金退款 / 乐币退还 / 其他） |
| `net_block.direction` 作为展示方向（deprecated / superseded） | `cash_account.net_cash_direction`（唯一方向） |
| 乐币显示「待退租金」（已废弃） | 乐币明细「退还乐币 X 点（面值 ¥Y）」 |
| `deposit_refunding` 旧文案「押金退款中」（superseded） | 「结算处理中」 |
| 重复的「（折后）应付」行（superseded） | 实际应付合计（只读后端字段） |
| 前端混算 / 客户端合计（禁止，superseded） | 只读后端分账户字段，不做金额合计/差额/方向推算 |

### 2.14b 移动端消息详情结算展示（#3711）

**组件**: `frontend-mobile/src/pages/MessageDetail.jsx`（H5 + weapp 共用）

**数据来源**: `GET /api/notifications/:id`（通知详情 `ref.damage` 分账户字段）

**展示契约**:
- 定损通知 / 确认框只读 `ref.damage` 分账户字段：`refund` / `shortfall` 仅表示现金应退 / 应补缴、按 `net_cash_direction` 互斥；乐币退还由 `points_refund`（点）/ `points_refund_cents`（面值分）单列；按实际存在项分列展示，不得出现旧混合数字「应退 ¥7」「应退款 ¥9」。
- 现金方向为退款/零（`net_cash_direction=refund` 或 `none`）时不得引导付款，并沿用 `payment_required` / `payment_type` 分流。
- 补缴通知只围绕补缴义务与补缴明细（券后租金 / 物流费 / 逾期费 / 损坏赔偿 / 应付合计 / 已收现金 / 乐币消耗 / 乐币退还分列），不引用退款进度。
- 状态文案：`deposit_refunding` =「结算处理中」、`refunding` =「退款处理中」、`failed` =「退款失败」；文案与颜色语义按 §1.8，不写「仅」字；四段式字段与只读边界按 §2.14a。

### 2.15 电子合同 (LeaseContract)

**路由**: `/user/contracts/:id`

**权限**: 用户本人

**功能点**:
- 合同/收据展示
  - PDF 格式
  - 租赁凭证
- 下载功能
- 存储位置：用户的"我的资料"中

**生成时机**: 支付完成后自动生成


---

### 2.15a 担保协议签署（顾客）

**路由**: `/agreement-sign?order_id=<订单 id>`（H5）；weapp `pages-weapp/agreement-sign/index`（原生导航栏，不画页首）。参数统一 query `order_id`（#1674，禁止路径参数）。

**权限**: 订单承租人本人（员工/他人不可上传）。

**展示项**:
- 协议状态徽标：`待上传` / `待审核` / `已通过` / `已驳回`（`not_required` 为无需签署）
- 后端 `message` 提示文案（前端不自写业务结论）
- `rejected` 时展示驳回原因（`agreement.reject_reason`）

**控件矩阵**:

| 操作 | 控件 | 目标平台 | 前置条件 / 置灰 |
|------|------|----------|----------------|
| 选择签字件（相册 + 拍照） | `agreement-sign-choose` | weapp：`Taro.chooseImage({sourceType:['album','camera']})`；H5：运行期隐式 `input[type=file]`（不入 JSX） | 始终可见可点 |
| 选择 PDF 签字件 | `agreement-sign-choose-pdf` | weapp：`Taro.chooseMessageFile({extension:['pdf']})` | 仅 weapp 渲染 |
| 提交签字件 | `agreement-sign-upload` | 两端 `platform.uploadFile` → `POST /api/orders/:id/agreement/signed` | 未选择文件 / 上传中置灰，并展示「请先选择签字件再提交」 |
| 状态/驳回原因 | `agreement-sign-status` / `agreement-sign-reject-reason` | 两端 | 驳回态才展示原因 |
| 错误提示 | `agreement-sign-error` | 两端 | 原样展示后端 `message`（禁止改成固定文案） |

**规则**:
- 独立页面（#2217）：选择 → 提交 → 成功/待审核不靠页内切步骤；上传成功后状态切 `待审核`。
- **禁止**原生 HTML 交互/媒体标签做 weapp 可达控件（全部 Taro 组件 View/Text/Button）；weapp 必须同时支持**相册**与**拍照**两条取图路径。
- 本页**不提供**「下载协议」入口（协议实例下载属 #3427）。

---

### 2.15b 担保协议审核（员工，PC）

**路由**: `/agreement/reviews`

**权限**: `order:update`（菜单与路由共用 `AGREEMENT_REVIEW_PERMISSION`）。

**功能点**:
- 待审队列（本租户 `pending_review`，分页）：订单号、顾客、乐器 SN、押金档、上传时间、上传次数、状态
- 预览签字件：经鉴权端点 `GET /api/orders/:id/agreement/signed`（`fetchBlob` 带 Authorization），**禁止**拼接公开静态路径
- 通过：`POST /api/orders/:id/agreement/review` `{decision:'approve'}`
- 驳回：弹窗填写原因（**必填**，空原因不发请求并提示）；`{decision:'reject', reason}`
- 失败原样展示后端 `message`；不提供「下载协议实例」入口（属 #3427）

---

**订单详情「担保协议」卡片（移动端 H5 + weapp 副本对等）**:

| 角色 | 状态 | 卡片展示 | 上传入口 |
|------|------|----------|----------|
| 顾客（承租人） | `not_uploaded` / `pending_review` / `approved` / `rejected` | 状态徽标 + 后端 `message`；`rejected` 展示驳回原因 | **有**「上传签字件」→ `/agreement-sign?order_id=…`（weapp 为 `pages-weapp/agreement-sign/index?order_id=…`） |
| 员工 | 同上 | 只读状态徽标 + `message` + 驳回原因 | **无** |
| 任意 | `required=false` | **不渲染卡片** | 无 |

### 2.15c 担保协议下载（顾客/员工）

**入口位置**: 订单详情「担保协议」卡片内（H5 `frontend-mobile/src/pages/OrderDetail.jsx` 与 weapp 独立副本 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 对等）。

**显示条件**: `required && template`（订单需要签署担保协议且存在适用启用模板时展示）。

**控件**:
- 「下载担保协议」按钮（`agreement-download-entry`）：点击经鉴权端点 `GET /api/orders/:id/agreement/instance` 下载服务端生成的实例 PDF；
- weapp 走 `Taro.downloadFile`（带 `Authorization` 头）+ `Taro.openDocument({fileType:'pdf'})` 系统预览；
- H5 走 `fetch`（带 `Authorization`）+ blob 浏览器下载；
- 禁止拼接 `/uploads` 公开路径；失败文案原样展示后端 `message`（不静默吞掉）。

**前置依赖（weapp）**: weapp 真机下载依赖微信公众平台「downloadFile 合法域名」加入 API 域（见 `docs/topics/wechat/weapp.md`）；未配置时真机表现为 `downloadFile:fail url not in domain list`，属配置前置，不得回退 `/uploads` 直链。

---

### 2.16 归还流程 (ReturnProcess)

**路由**: `/user/rentals/:id/return`

**权限**: 用户本人

**功能点**:
- 归还确认
  - 确认归还乐器 SN
  - 确认租赁结束时间
- 物流信息录入
  - 物流公司
  - 物流单号
- 提交归还

**物流费提醒红字**（#1732）:
- 归还确认页（`/return/:orderId`，ReturnConfirm.jsx）所有订单无条件显示红色提醒文案：
  「尊敬的顾客您好，感谢您选择云租吧的乐器，乐器寄回时请优先选择顺丰快递且保价，还原初始包装保护乐器，为保障您的权益，我们将第一时间查收并检验乐器状态，谢谢您，祝您生活愉快！」

**订单动态时间线**（#1848）:
- 归还页与订单详情页时间线格式一致（共享 `components/OrderTimeline.jsx`）：每条日志正文一行 + 「时间 · 操作人」一行（时间格式按 §1.6：当年 `M月D日 HH:mm`、跨年 `YYYY年M月D日 HH:mm`；system 显示为「系统」）；事件文案映射与详情页 EVENT_LABELS 同表

**状态变更**:
- 提交后租赁会话状态变为 returning
- 系统生成归还通知给库管

---


---


---

### 2.17 移动端首次登录引导页 (`/onboarding`) — **已废弃**

> ⚠️ **已废弃**：本节保留编号作占位，功能已由替代页面承担。


> **状态**: 已废弃（2026-08-10）。字段收集由 H5 注册页（/register）与编辑资料页承担。
> - 前端 `/onboarding` 路由与 `Onboarding.jsx` 已移除
> - OAuth 登录回调默认跳首页（不再跳 `/onboarding`）
> - 后端 `GET/PUT /user/onboarding` 端点保留（兼容存量数据）
> - 原功能参考（历史）：
>   - 昵称输入（可选）、收货地址（可选）、身份证照片（可选）、预购点数（可选）、提交/跳过


---

### 2.18 移动端归还结算页 (`/return-settlement/:orderId`)

**组件**: `frontend-mobile/src/pages/ReturnSettlement.jsx`

**权限**: 已登录用户（订单所属用户）

**触发条件**: 用户提交归还申请后跳转

**布局**: 卡片分块展示

**间距规范**（遵循 §1.3 跨端渲染规则）:
- 面板标题：用 `<View>` 包裹 `<Text>`（`<View><Text className="text-base font-black text-black">标题</Text></View>`）
- 标题与正文间距：16px（等价于 `space-y-4` 语义），正文内行间距 8px（等价于 `space-y-2` 语义）——用内联 `gap`（`gap:'16px'` / `gap:'8px'`）实现，禁止在 className 中使用 `space-y-*`（weapp 端失效）
- 禁止在 `<Text>` 上使用 `mb-*` margin 类

**功能**:
 1. **租金计算** — 实际租期 × 日租金
2. **乐币调整** — 仅 `rent`/`renewal` 可使用乐币；**提前归还**按券后租金 `R_after_coupon_actual` × 下单快照 `points_policy_snapshot` 重算 `p_cap = floor(R_after_coupon_actual × ratio_snapshot)`、`p_consumed = min(p_used, p_cap)`、`p_refund = p_used − p_consumed`（整点），超额退回原批次；**正常返还只退押金**（押金不含乐币，不涉及退乐币，`gift_points_refunded = 0`）
3. **逾期费用** — 逾期扣款汇总（如有）
4. **退款明细（按 §2.14a 四段式/分账语义）** — 数据源 `GET /api/user/settlements/:id/calculate` 的 `points_account` / `cash_account` / `payable_account`；唯一方向 `net_cash_direction`（`refund|shortfall|none`），实际应付合计只读后端字段（`payable_account.payable_total_cents` / `payable_block.subtotal`），损坏赔偿独立展示；乐币明细展示消耗 / 退还点数与面值（点数不带负号），现金明细展示已收现金与唯一现金方向，禁止跨账户混合。旧「退款合计」/ `total_refund` 预览公式口径为 deprecated / superseded（不改后端公式，仅不再作为前端展示或断言来源）。`refund_records` 的 `method=wechat_pay` 仅实际微信现金退款，乐币退还单列 `method=gift_points`，按 §2.14a.4 渠道分组展示。金额在定损接受 / 验收后为最终金额，不标「预估」。
5. 确认结算 → 标记 order.completed，更新余额 → 跳转租期列表


---

### 2.19 移动端支付确认点数选择

**组件**: `frontend-mobile/src/pages/Checkout.jsx`

**功能**: 在 `SingleCheckout`（独立租琴）结算时：
- 展示当前乐币余额
- 仅 `rent`/`renewal` 可使用乐币；可选使用乐币抵扣（输入整数元/整点金额）
- 乐币由系统自动计算（来源为下单快照 `points_policy_snapshot`，基数为券后租金，最高使用比例为快照 `ratio_snapshot`；押金/物流等其他费用不进基数）；非 `rent`/`renewal` 不展示乐币入口（`max_gift_amount = 0`）
- 底部确认栏显示：月租金、租期、押金、运费、乐币优惠、实付合计


---

### 2.19a 支付页优惠码校验（#2291）

**组件**: `frontend-mobile/src/pages/Payment.jsx` + `frontend-mobile/src/pages-weapp/payment/Payment.jsx`

**交互**:
- 用户输入优惠码 → 点击「应用」→ 调 `POST /api/coupons/validate`（`{code, amount_cents}`）
- 成功：展示服务端返回的 `final_amount_cents`（分）与提示；`waive` 显示「全额免除」
- 失败：提示 `resolveErrorMessage`（如「优惠码无效」「优惠码配置异常」），清空已应用状态
- **禁止**在页面硬编码任何码值或折扣比例；prepay 若被服务端拒绝，清空已应用优惠码并提示

---

### 2.20 移动端个人中心角标（「我的」tab）

**组件**: `frontend-mobile/src/pages/Profile.jsx` + `frontend-mobile/src/pages-weapp/Profile.jsx` + `frontend-mobile/src/utils/profileBadge.mjs` + `frontend-mobile/src/components/BottomNav.jsx`

**功能**:
- `BottomNav` 新增 `badges` prop: `{ tabKey: number }`
- 有数字时在图标右上角显示红圈数字（>99 显示 `99+`）
- **「我的」tab 数字 = 个人中心页可见数字徽标之和**（#3087 D3，两端共用纯函数 `profileBadgeTotal`）：
  `未读消息 + 待处理邀请（合并条目数） + 待报价（仅 isStaff && isTech） + （顾客）待支付 + 租赁中`；
  **员工同样计入**（不再恒 0 —— 旧口径 `isStaff ? 0 : unreadCount` 已废止），订单计数只在顾客分支计入
- #3824：Profile 未读角标只显示**当前登录上下文未读**（`GET /api/notifications/unread-count` 默认 `scope=current`，不混入「全部消息」未读）；在 `loginSuccess`（登录点切换）后立即刷新，避免沿用上一身份未读
- Profile 在页面加载、每次页面显示（weapp `useDidShow` / H5 `useDidShow`）、以及收到事件总线 `unreadSync` 时刷新未读数，与邀请/订单/待报价徽标共同参与求和
- `markRead` / `markAllRead`（消息中心）与打开详情自动已读（MessageDetail）成功后经 `eventBus.emit('unreadSync')` 即时同步未读角标（H5/weapp 双端）
- 跳转消息列表后未读清零


---

### 2.21 移动端会员中心（#1830）

**组件**: `frontend-mobile/src/pages/MembershipCenter.jsx`（H5 + weapp 共享页，weapp 入口：我的 → 会员中心）

**页面结构（自上而下）**:
1. **会员等级卡**：当前档位名称（`/users/me` 的 `membership_level_name`，未定级显示「普通会员」）；卡片底部以分隔线 + 居中提示小字「请详细阅读页面下方会员规则与权益手册」（`text-xs text-amber-700`，`leading-relaxed`，#2273）
2. **会员权益卡**（#1830 新增）：标题「会员权益」+ 当前档位名；内容 = `GET /api/membership/benefits?level_id=当前档`（admin 在 PC 会员级别管理维护）。行结构：标题加粗 + 说明小字；权益为空时不渲染该卡；用户等级变化后重新拉取自动跟随（仅展示当前档位，无切换器）
3. **统计卡**：消费总额（元）；**乐币**（`promo_points` 存分，页面 `÷ 100` 按 1 乐币 = 1 元展示——2026-09-07 起移除「预付点数」行，系统不再支持预付点）
4. **推广二维码卡**：文案「邀请好友注册，赚取奖励乐币」
5. **收货地址卡**：新增/编辑地址表单为跨端控件（Taro `Input` + 省/市/区 `Picker`，三级联动）
6. **会员规则与权益手册入口卡**（#3780 改为独立页，原 #1830 内联折叠已移除）：页面最底部一行标题「会员规则与权益手册」+ 右侧 `❯`（`data-testid="membership-handbook-entry-row"`），点击进入独立页 H5 `/membership-handbook` / weapp `/pages-weapp/membership-handbook/index`；会员中心不再内联折叠展示，也不在会员中心内渲染手册正文

**会员规则与权益手册独立页（#3780）**：共享页 `frontend-mobile/src/pages/MembershipHandbook.jsx`（H5 + weapp 唯一业务源；weapp 薄壳 `pages-weapp/membership-handbook/index` 使用原生导航标题「会员规则与权益手册」）；H5 顶部统一 `H5PageHeader` 标题「会员规则与权益手册」+ 返回（`navigation.safeBack('/membership')`），weapp 使用原生导航栏；正文优先渲染后台配置的富文本（PC「策略配置-会员手册编辑」，存储 key `membership_handbook`，走 `GET /public/settings/:key` 读取，`RichContent` 图片经 `normalizeContentUrls` 归一），后台未配置或为空时回退为**统一静态文案**（`HANDBOOK_SECTIONS` 常量：会员体系 / 升级门槛 / 返现乐币 / 乐币使用 / 其他权益），所有会员一致

**注销账号危险入口（#3612）**：推广二维码卡之后、会员规则与权益手册卡之前，独立危险区块 + 红色文案「注销账号」，跳转 H5 `/account-cancel` / weapp `/pages-weapp/account-cancel/index`；随会员中心顾客门控；协议页不提供。

---


---

### 2.22 移动端下单/归还物流费提醒（#1732 / #2299）

**适用端**: H5 移动端 + 微信小程序（weapp）顾客端

**下单页（Checkout.jsx，双副本同步：`pages/Checkout.jsx` H5 + `pages-weapp/Checkout.jsx` weapp）**:

适用入口（两端均覆盖）：
- 单件结算 `/checkout?id=<instrument_id>`（`SingleCheckout`）
- 批量结算 `/checkout`（`BatchCheckout`）

判定口径（覆盖「乐器本身 0 押金」与「免押金开关」两种场景）：
- 单件：`effectiveDeposit = 免押金开关 ? 0 : instrument.deposit`
- 批量：`effectiveDeposit = 免押金开关 ? 0 : Σ(item.deposit)`（混合押金购物车按**合计**判定；合计 `> 0` 使用押金扣除文案）

| 条件 | 文案 |
|------|------|
| `effectiveDeposit === 0` | 尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时我们将选择顺丰快递到付且保价，请注意检查乐器状态后方可支付运费，谢谢您，祝您使用愉快！ |
| `effectiveDeposit > 0` | 尊敬的顾客您好，乐器往返物流费需您承担，乐器寄出时的物流费届时将从您的押金中扣除，请注意查收并检验乐器状态，谢谢您，祝您使用愉快！ |

位置：单件在合计摘要行下方；批量在 TOTAL 卡内**分组明细之后、「暖心提示」之前**（同属合计摘要区域）。

**确认订单页身份可用范围（#2964，用户可见契约；H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 是两份独立实现，两端逐字一致）**：

- **顾客 / 游客**：完整确认订单页（地址表单 / 费用明细 / 提交订单），既有行为不变
- **员工身份**（`utils/role.js` 的 `isStaffRole()` 为真）：只渲染**阻断视图**——标题「员工账户不支持下单」+ 说明「请切换到顾客身份后使用」+ 动作「去首页」（`data-testid="checkout-staff-blocked"` / `checkout-staff-go-home`）；**不渲染**「提交订单」、地址表单、费用明细
- 阻断在 `SingleCheckout` / `BatchCheckout` 挂载**之前**返回：员工态不发起地址/乐器/担保人请求
- **不自动跳转**（同 §2.7 口径）；weapp「去首页」用 `Taro.switchTab`（Home 是 tabBar 页）
- 服务端同规则：`POST /api/user/orders` 与 `/batch` 对员工上下文返回 `403` + `40312`（见 `docs/spec/api/api.md` §6.2 / §6.3）

**归还页（ReturnConfirm.jsx，共享版即两端）**: 所有订单无条件显示：

尊敬的顾客您好，感谢您选择云租吧的乐器，乐器寄回时请优先选择顺丰快递并保价，还原初始包装保护乐器，为保障您的权益，我们将第一时间查收并检验乐器状态，谢谢您，祝您生活愉快！

**下单页协议提示（#2273）**: 单件/批量、H5 与 weapp 双副本的固定底栏「合计摘要与提交按钮之间」显示居中提示文本（13px / 字重 500 / 行高 20px / `#C21838` / 下外边距 8px），H5 与 weapp 同口径（共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的 `NOTICE_LEGAL`）：

下单之前请您仔细阅读《租用服务协议》、《平台规则文档》、《乐器损耗与赔偿标准》细则

为容纳该提示，内容区底部留白同步放大：单件 `pb-28 → pb-44`（weapp `112 → 176`）、批量 `pb-28 → pb-36`（weapp `112 → 144`）。

**下单页底栏留白与遮挡（#3371）**: 固定底栏的高度由**内容**决定（合计行 + 协议提示换行行数 + 48px 主 CTA），而内容区底部留白一旦写死就会在小屏/字体放大时不足——底栏盖住内容末尾，「+ 使用新地址」以及展开后的「详细地址 / 邮编」永久停在底栏后面（用户感知为「点了没反应 / 表单不出现」）。

- **口径**：内容区底部留白 = `max(实测底栏高度 + 16, 176/144)`（单件 176、批量 144 为 #2273 的**下限**，不推翻）；实测不可得或非法（0 / NaN / 负数）时保下限。
- **唯一判定**：`frontend-mobile/src/utils/scrollLayout.js` 的 `computeBarClearance`（配 `CHECKOUT_BAR_MIN_CLEARANCE` / `BAR_CLEARANCE_GAP`）；任何调用点禁止自行写常量或自行算余量。
- **载体**：单件（weapp `pages-weapp/Checkout.jsx` 根容器）用 `paddingBottom`；批量用**滚动内容末尾的 spacer**（`data-testid="checkout-batch-bottom-spacer"`），不得把留白挂在 `scroll-view` 自身 padding 上（微信原生滚动容器把自身 padding 当视口内边距，内容滚不到该区域）。
- **测量**：`Taro.createSelectorQuery()` 量 `#checkout-single-bar` / `#checkout-batch-bar`（同首页底部导航 `#2343` 口径）；无该 API（旧基础库 / jsdom）时直接回落下限，分支不得抛错。
  **H5 分支（#3369）**：H5（Vite 打包，`ScrollView` = `div`）没有 `Taro.createSelectorQuery` → 用 DOM 测量（元素 `ref` 的 `offsetHeight`，`ResizeObserver` 可用时跟踪变化），取值仍由 `computeBarClearance` 产出；无布局环境（jsdom，`offsetHeight` 恒 0）时回落下限。
- **结构不变**（§1.5）：单件底栏 `fixed bottom:0`、批量底栏 `absolute bottom:0` + `zIndex:50`；批量根层保持 `height:100vh` + `overflow:hidden`。
- **验收**：320 / 375 两档宽下「详细地址」「邮编」均可滚动到达并输入，底栏不遮挡；H5 副本已由 #3369 收敛（批量滚动容器 + 实测留白；单件 320px 下 156 < 176 无需动态化）。

**H5 批量结算滚动容器（#3369）**：批量结算 `/checkout`（`BatchCheckout`）在 H5 走「固定底栏 + 内部滚动」布局（根层 `h-screen … overflow-hidden flex flex-col`，底栏 `absolute bottom-0 z-50`，见 §1 全站契约）。H5 生产由 Vite 打包，`@tarojs/components` 别名到 `src/taro-shim.js`，`ScrollView` 即普通 `div`（`scrollY` / `showScrollbar` 不生效），因此滚动容器**必须**显式写明 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`（与 §2.1a #3377 同源），缺任一项都会导致「详细地址 / 邮编」不可达（#3369 现场）。

- **留白载体**：H5 用滚动容器自身 `paddingBottom`（`div` 的 padding 参与 `scrollHeight`），值取 `computeBarClearance`，输入为底栏实测高度（`#checkout-batch-bar` 的 `offsetHeight`）与 `fallback: 144`；`pb-36`（144）类名保留为**下限与兜底**，内联值只增不减。weapp 批量用滚动内容末尾 spacer（`scroll-view` 自身 padding 不参与滚动高度），两端可见结果等价（`docs/cases/h5-weapp-differences.md` A28）。

**样式**: 三处辅助说明文案（下单页物流费提示、支付页物流费提示、归还页归还提醒）共用 `frontend-mobile/src/utils/noticeStyles.mjs` 的同一 base（13px / 500 / `20px` / `#C21838`），仅对齐方式（居中 vs 左对齐）与外边距方向不同：

- 下单页（`pages/Checkout.jsx` H5 与 `pages-weapp/Checkout.jsx` weapp）在合计摘要区域（单件：合计行下方；批量：分组明细之后、「暖心提示」之前）用 `NOTICE_WARNING`；协议提示用 `NOTICE_LEGAL`（居中）；H5 与 weapp 逐项一致（#3081 同时消除了 H5 原 16px 默认字号的漂移）；
- 支付页（weapp `pages-weapp/payment/Payment.jsx` 租赁支付「费用明细」块内合计行之后）用 `NOTICE_WARNING`；
- 归还页（`pages/ReturnConfirm.jsx`，共享实现即 H5 + weapp 两端，订单信息卡之后）用 `NOTICE_WARNING`，留白由所在卡片 `p-4` 提供，`marginTop` 置 0。

历史形态（旧 Tailwind 红字类、旧十六进制红、未设字号的默认字号、`18px` 行高）已不再用于上述三处（#3081 / #3084）。

- **共享地址选择器（#3727）**：租赁 Checkout（H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 的 Single/Batch 四实例）统一使用共享 `AddressSelector`（`mode="checkout"`，`autoSelectDefault`）：内联只显示当前地址摘要 + `修改`（无当前地址时显示 `选择收货地址`），弹窗负责地址选择与新增（新建即保存，无「设置为我的收货地址」复选框）；默认地址挂载后自动选中；未选地址提交弹 `请选择收货地址` 并阻止下单；`orders.delivery_address` 快照格式统一由 `formatAddressSnapshot` 生成（收件人 + 手机号 + 省市区 + 详细地址 + 可选邮编）。
**收货地址提交与保存（#2774）**: 下单页「使用新地址 + 勾选『设置为我的收货地址』」是核心下单流程里用户可见的承诺，必须**先校验、再保存、失败可见**（H5 `pages/Checkout.jsx` 与 weapp `pages-weapp/Checkout.jsx` 两副本**同口径**，判断逻辑唯一实现在 `frontend-mobile/src/utils/addressFlow.mjs`）：

1. **提交前必填校验**：`recipient_name` / `phone` / `province` / `city` / `detail` 五项（空白串视同缺失），`district` **可选**（直辖市/特别行政区无区级，要求它会把合法地址拦死）。缺失即本地拦截并提示「请填写<称呼>」，**不发出**保存或下单请求。
2. **保存失败按错误码分流**（后端契约见 `docs/spec/api/api.md` §8.10.2，#2765）：
   - `40002`（地址不合法）→ 中文提示 + **中止本次提交**，并把提交按钮复位（不得卡在「处理中...」）；
   - `40900`（**重复地址**）→ 提示「**该地址已存在，已为您选中**」→ **自动选中**后端 `data.address_id` 指向的既有地址（`is_default` 按现值，不写库）→ **中止本次提交**（不建单、不跳评测页）；用户再次点提交才下单；
   - 其它（网络错误 / 5xx）→ 中文提示（ASCII 技术串一律回落中文兜底）+ **继续下单**，避免「同一地址重复保存」把下单永久卡死。
3. **禁止静默吞错**：`catch` 里只 `console.error` 而不给用户反馈属缺陷（本单已 4 处清零）。
4. **提示必须 `await`（#2979）**：`dialog.alert(...)` 返回 Promise，任何保存失败的提示都要 `await` 后再决定继续/中止——弹窗未关闭前**不得**创建订单或跳转页面（现场事故：弹窗与 `POST /api/user/orders` 同秒发生，订单已生成并跳到信用评测页）。


---


---

### 2.23 发票申请表单（移动端 `Invoice.jsx`）（#1941）

> 确认页按**商户分组**新增发票信息表单：发票类型（单选：普通发票/专用发票，默认普通）| 发票抬头（文本必填 ≤255）| 税号（普通选填/专用必填；宽松校验 15/18/20 位字母数字）
> PC `InvoiceList` 详情 Descriptions 增：发票类型 / 抬头 / 税号

### 2.24 移动端登录点选择页（组织上下文）（#2025 / #2026 / #3243）

> **一人一记录 + 多组织上下文**（`docs/topics/iam/iam-notes.md`）。页面 `/account-select`。
> **#3243 展示规则（D1–D6，唯一口径）**：与 PC「选择组织页」对齐——label 同源、顺序确定、当前登录点可辨识。
> **登录点模型（D1）**：登录时选择的是**登录点**，不是身份 —— 一个登录点 = 一个组织关系（IAM `org_id`）或「顾客」。同一组织的多重角色（关系角色 `OWNER/ADMIN/STAFF/member` + 功能角色 `functional_roles`）合并为该登录点的**角色徽标**，**禁止**按角色拆出多个选项；维修师由 `functional_roles` 承载（#3257/#3258），不是独立身份。
> **#3805 职责分离（两端统一，Owner 裁定 A）**：登录点选择页只负责登录点选择；已登录切换模式只调用 `GET /api/auth/login-contexts` 渲染「当前账号登录点」，不调用 `wx-accounts`、不渲染微信绑定分区/跨账号提示/用户名密码表单；用户名密码登录归登录页（weapp `pages-weapp/login/index`，游客态 Profile 与注册页可达，H5 走 OAuth 登录流程）；未登录 weapp 登录流程的微信绑定账号列表与「注册为顾客」保留；其他账号登录走退出登录后的登录流程，不额外增加账号切换次级入口。

- **顶部 greeting**：「欢迎 {name}」（`user.name`）；无名字时标题为「选择登录点」，副标题「该微信关联了 N 个登录点」（未登录微信登录流程；#3805 已登录模式见下方「当前账号登录点」）
- **D2 label 规则（服务端唯一展示口径）**：列表项主文本只渲染服务端 `contexts[].label`（legacy 账户渲染 `accounts[].label`），前端**不得自拼** `sites.name` 或 `商户名 · 网点名`
  - 基名 = IAM 覆盖 label（`ct.label` 非空且 ≠ `org_name`，如 primary 组织的「平台总部」）→ `org_name` → `site_name` → `merchant_name` → `#<org_id 前 8 位>`
  - 冲突升级（同一响应内基名成组时整体升级）：`商户名 · 基名` → `商户名 · 网点名` → `基名 · #<org_id 前 6 位>` → `基名 · #<user_id 前 4 位>`（跨账户同一 `org_id`：两个不同用户的同一组织靠 `user_id` 前缀区分）→ 仍重名时按 `(user_id, account)` 升序、从第 2 条起追加 ` · #<序数>`（序数从 2 起，并打兜底日志）。不变量：**同一响应内非顾客 label 严格互不相同**（由第 5 级兜底保证，不依赖 fixture 巧合；消歧与输入顺序无关且幂等）
  - 顾客登录点固定「顾客」；legacy 员工（`is_customer=false`、`org_id` 空）基名回退 `site_name` → `merchant_name` → `name` → `nickname` → 「员工登录点」，**永不**写成「顾客」
  - `org_name` / `merchant_name` / `site_name` 仍随响应返回（排障与二级信息）
- **D3 排序契约（rank 0/1 + 三级全序）**：服务端下发机器可读 `rank`（组织登录点 0 / 顾客 1）；规范序 = `rank` 升序 → `label` 码点序升序 → `user_id` 升序（三级全序，幂等且与输入顺序无关）
  - 服务端在每个账户内按该比较器排 `contexts[]`；跨账户的全局序由共享比较器 `frontend-mobile/src/utils/accountSelect.mjs`（`compareLoginPoints` / `sortLoginPoints`）产出，页面按它渲染，**不得**自写第二套排序或读 `sites` 表拼文本
  - **消歧的作用域是整次响应**：页面把 `accounts[].contexts[]` 平铺成同一个列表，因此服务端先合并**全部账户**的登录点条目（含 legacy 账户级 `label`）统一消歧，再按账户回填 `contexts[]`；按账户各算一次会出现重名 label（#3243 Round 1 审计）
  - `accounts[]` 的元素顺序沿用 IAM 返回序
- **D4 角色徽标（`role_badges`，服务端唯一组合）**：`codes = 归一(role) ∪ 归一(functional_roles)`（`ADMIN→site_admin`、`OWNER→merchant_admin`、`STAFF/WORKER→site_member`、`repair_technician` 原样）；`role=ADMIN` 且 `functional_roles` 含 `merchant_admin`（且不含 `site_admin`）时归一到 `merchant_admin`，**不追加** `site_admin`（#3678）
  - 展示序固定：网点管理员 → 员工 → 维修师傅 → 商户管理员 → 商户员工
  - `site_admin` 隐含 `site_member`（出现 `site_admin` 时丢弃 `site_member`）；未知 code 丢弃；组织登录点无已知 code → 员工；顾客 → 顾客
  - 前端只渲染 `role_badges.join(' · ')`；字段缺失（旧服务端 / legacy 响应）回退 `identityRoleText`（#2849 口径）
  - Owner 示例落点：商户 B 直属员工 + 技师 → 「员工 · 维修师傅」；网点 C 管理员 → 「网点管理员」
- **D5 当前登录点**：读取本地 `login_context = {type, context}`，命中行显示「当前登录点」徽标，右侧按钮为「当前」且点击**不发起登录**；无记录（首次登录 / 历史会话）不显示徽标
- **D6 切换入口**：个人中心「切换登录点」是唯一入口（#3805 两端统一：仅已登录非游客且当前账号 `GET /api/auth/login-contexts` 返回 `contexts.length > 1` 时显示；单登录点/游客/加载中/请求失败隐藏 fail-closed；纯顾客多登录点也显示）；PC 一次 OAuth 会话只绑定一个组织，无会话内切换语义，不做
- **H5 当前账号登录点切换（#3792）**：H5 入口仅在已登录非游客且 `GET /api/auth/login-contexts` 返回 `contexts.length > 1` 时显示（单登录点/游客/加载中/请求失败隐藏，fail-closed），点击跳 `/account-select`。H5 `/account-select`（`frontend-mobile/src/pages/AccountSelect.jsx` + `pages/account-select/index.tsx` 薄壳）只展示当前账号登录点：调用既有 `GET /api/auth/login-contexts`（Bearer），复用共享纯函数 `buildLoginPoints` / `sortLoginPoints` / `currentLoginPointKey` / `isCurrentLoginPoint` 渲染服务端 `label` / `role_badges` / `rank`（组织在前、顾客最后），当前项「当前登录点」徽标；点击非当前项调用既有 `POST /api/auth/login-select {context}`（Bearer），成功写新 token / refresh（set-or-clear）/ `login_context`（带 `user_id`）/ `login_contexts` / 权限缓存，`resetSiteRolesCache()` + `eventBus.emit('loginSuccess')` 并回 `/profile` 刷新用户、角色与会员展示；无 token/游客显示「请先登录」不请求；加载失败显示「无法加载当前账号登录点，请重试」+「重试」不回落；不提供微信绑定分区、用户名密码登录、注册为顾客入口（差异登记 A37）。
- **PC 对齐（beaconiam#534）**：PC 选择组织页由 IAM 渲染，主文本已是 IAM 组织名（本单 label 同源目标）；其副标题中文职位、排序分组与徽标渲染由 `HiJohns/beaconiam#534` 落地，本仓不改 IAM 代码
- **入口**：个人中心「切换登录点」（#3805 两端统一入口门槛为当前账号 `loginPointCount > 1`——`GET /api/auth/login-contexts` 返回 `contexts.length > 1`；单登录点/游客隐藏；weapp 跳 `/pages-weapp/account-select/index`、H5 跳 `/account-select`；按钮原名「切换账户」/「切换身份」已废弃）
- **「用户名密码登录」归属（#3805）**：登录点选择页只负责登录点选择，不内嵌用户名密码表单；用户名密码登录归登录页（weapp `pages-weapp/login/index`，登出后游客态 Profile 与注册页 `ProfileComplete` 可达；H5 OAuth 登录流程）；已登录切换页不展示微信绑定他账号分区。
- **操作**：点击项 → `POST /auth/wx-login-select { code, context }`（未登录 weapp 登录流程）；顾客上下文 tid 空（D1）
- **账密多上下文选择（#3565）**：用户名密码登录若返回 `needs_context_selection`（多组织员工 / 组织+顾客），登录页不写 token，将 `{exchange_token, user_id, contexts}` 暂存 `session.pwd_login_pending` 并导航 `/pages-weapp/account-select/index?mode=pwd-select`；登录点选择页进入 **pending 步骤**（独立页面）渲染全部登录点（组织在前、顾客最后），点击项 → `POST /api/auth/login-select {exchange_token, context}`；成功写 token/refresh（set-or-clear）、`login_context`、`login_contexts`（pending 全量），清 `pwd_login_pending`/`wx_accounts_prefetched`/`wx_login_token`；40110 显示过期提示并清 pending。pending 模式不调用 `wx.login` / `wx-accounts`。
- **已登录切换模式（#3565 / #3805）**：有 token 且无 pending 时，页面**只**调用 `GET /api/auth/login-contexts` 渲染「**当前账号登录点**」列表（带「当前登录点」徽标）；**不调用** `/api/auth/wx-accounts`、不渲染微信绑定账号分区/跨账号提示、不内嵌用户名密码表单；当前账号项点击 → `POST /api/auth/login-select {context}`（带当前 bearer token）切换并更新 token/refresh、`login_context`、`login_contexts`。未登录微信登录流程（prefetch / `wx.login` + `wx-accounts`）与 pending 模式保持既有逻辑。
- **账密输入占位（#3565 / #D7）**：登录页（weapp `pages-weapp/login/index`）账密输入占位统一「用户名 / 邮箱 / 手机号」（用户名/邮箱/11 位手机号等价；非 11 位纯数字如 `456789` 不是合法手机号）。
- **当前账号加载失败不回落（#3601）**：已登录模式 `GET /api/auth/login-contexts` 失败（HTTP 非 2xx / 非 `20000` / 网络异常 / 响应缺 `contexts`）时显示「无法加载当前账号登录点，请重试」+「重试」按钮，**不回落**渲染微信绑定账号列表（不调用 `wx-accounts`、不显示其他账号登录点）；点击「重试」重新拉取当前账号上下文，成功后恢复页面。
- **`mode=pwd-select` pending 失效态（#3601）**：`/account-select?mode=pwd-select` 且 `pwd_login_pending` 缺失/损坏时显示「登录选择已失效，请返回重新登录」+「返回登录」（跳 `/pages-weapp/login/index`），清理坏 pending，**不调用** `wx-accounts`、不渲染其他账号登录点。
- **跨账号提示（#3601 / #3805）**：`#3805` 起已登录切换页不再调用 `/api/auth/wx-accounts`、不渲染「当前微信绑定账号」分区与跨账号提示；跨账号登录走退出登录后的登录页流程（weapp `pages-weapp/login/index`）。
- **已登录 greeting 与副标题归属（#3601 / #3805）**：已登录切换模式主标题固定「选择登录点」、副标题「当前账号有 N 个登录点」（N = 当前账号 `login-contexts` 返回的上下文数）；未登录模式 greeting「欢迎 {name}」/ 副标题「该微信关联了 N 个登录点」仅用于微信登录流程。
- **当前登录点徽标归属隔离（#3601）**：`login_context` 写入附带可选 `user_id`，`currentLoginPointKey`/`isCurrentLoginPoint` 对携带 `user_id` 的记录按账号精确匹配；`pending` 行不显示「当前登录点」徽标且保持可点击（即使 legacy `login_context` 无 `user_id`）；已登录页面已无微信绑定分区（#3805）。
- **`member` 不是登录点（#3601）**：登录点集合由 IAM `DeriveLoginContexts`/`BuildLoginContexts` 单点派生，`member` 零权限影子组织关系不是登录点；`linwx1978@163.com` 正确显示 3 个组织 + 顾客 = 4 个登录点（不是 5 个）。
- **「注册为顾客」入口（仅未登录 weapp 登录流程，#3805）**：未登录且无顾客上下文时显示；点击跳标准注册页 `/pages-weapp/profile-complete/index`（两阶段注册，**需支付会员费**），属于员工自助开顾客账户的既有流程（见 §2.6.1b）；已登录切换页不显示注册入口；后端本人自助追加 `customer` 角色的 `POST /api/user/register-as-customer` 暂无前端调用（#3499 记录偏差）
- **兼容期**：存量多户（同 openid 多 user）双形态展示，待 #2029 合并

### 2.21.1 身份前置交互（#2037）

> 三处交互（对应 R1/R3）：
> 1. **证件上传页**（个人资料）：未上传身份证正反面时，第二证件上传入口禁用/提示「请先上传身份证正反面」
> 2. **Checkout 下单被拦**：命中 `40310` → **先暂存**（`POST /api/user/pending-orders`）→ 可关闭对话框（文案由真实暂存结果派生，暂存失败时不得声称「已为您暂存」）→ 用户确认后按 `data.reasons` 分流（`no_id_photo` → 编辑资料；`not_verified` → 核身页；缺失/未知 → 编辑资料），取消则零导航
> 3. **系统消息 / 我的**：`id_verify`（实名通过/驳回）通知与其它类型一致，点击进入 `message-detail` 消息详情页（#2178 起）——`storage.open_pending_modal=1` 不再由消息置入；「待提交订单」弹层保留作为 Checkout 拦截（命中 40310 写入待提交订单）的续提入口，不再由消息点击自动触发。——**「我的」菜单中不再提供「待提交订单」菜单入口（#2174）**
>    - **双端一致性（#2041 整改 / #2053 整改 / #2174 调整 / #2178）**：H5（`pages/Profile.jsx` 的 `PendingOrdersModal`）与 weapp（`pages-weapp/Profile.jsx` 独立实现）**均保留「待提交订单」弹层**（#2174 已移除「我的」菜单入口）。
>    - 续提跳转：已实名 → `checkout?id=<instrument_id>&resume_pending=<pending_id>`（weapp 用 `/pages-weapp/checkout/index`）；未实名 → 个人资料编辑页。

### 2.22.2 注册页第二证件（#2314，口径由 #3562 恢复类型选择，取代 #3162 类型退役）

> 注册页（H5 `Register.jsx` / weapp `ProfileComplete.jsx`）第二证件区：
> - 先上传身份证正/反面，第二证件槽才可用；否则提示「请先上传身份证正反面，再上传第二证件」。
> - **#3562：提交第二证件必须选择类型** —— 渲染四选项 Picker（学生证/教职工证/工作证/其他；H5 `data-testid="register-second-doc-type-picker"`，weapp `data-testid="profile-complete-second-doc-type-picker"`，占位「请选择第二证件类型」）；无介绍信上传控件（`IntroLetterUploader` 仍删除）。
> - 未选类型上传/提交：`beforeUpload` 提示「请先选择第二证件类型」且不发请求；已选图未选类型点击注册 → alert/toast「请先选择第二证件类型」并中止（零注册/session 请求）；上传/创建 session 携带 `second_doc_type` / `id_photo_other_type`；注册完成持久化 `users.id_photo_other_type`（`intro_letter_url` 仍不写）。
> - 历史无类型数据只读兼容；审核端（PC）只读展示用户所选类型。

> **历史兼容（historical_baseline）**：旧「按 kind 分行/独立 second_doc 弹窗/通过·拒绝双按钮」描述已被 §2.6.2c-新（2027-01-01 目标语义）取代。

### 2.21.2 PC 审核页：注册核身与第二证件复审分离（#2313）

> PC「实名审核队列」按 `kind` 分开展示与操作：
> - `kind=registration`：只展示/提交实名 5 项与通过/驳回；队列「认证对象」列显示「身份证」，无独立「第二证件类型」列/前缀，不展示类型选择控件，不要求 `second_doc_type`（#3603）。
> - `kind=second_doc`：独立条目，展示第二证件照片与用户所选类型（队列合并后的最左「认证对象」列显示所选类型：学生证/教职工证/工作证/其他，历史空类型「第二证件（未指定类型）」；通过/驳回弹窗只读行空值「未指定（历史数据）」）；**无类型选择控件**（#3562），历史介绍信图片仍只读展示；approve 只写 `id_photo_other_verified=true`（不回填类型、无「需介绍信」门禁）；审核快照记录用户当前类型（空类型省略键）。
> - 两批次的通过/驳回互不影响；删除第二证件后待审 second_doc 批次自动 rejected（后端 #2311）。
> - **#3548 类型区分与照片分组（弹窗/照片分组保留）**：`id_photos` 按 `kind` 分组（`second_doc` 仅第二证件照，注册核身仅身份证正反面）；审核对话框标题随类型变为「审核第二证件复审」/「审核实名核身」/「审核身份证复审」，驳回对话框标题为「驳回第二证件复审」/「驳回实名核身审核」/「驳回身份证复审」（#3826 起行内仅「开始审核」按钮，拒绝再弹驳回框），弹窗内展示审核类型标签（口径见 §2.6.2c）。**#3560/#3603 认证对象列**：队列最左为唯一「认证对象」纯文本列（`second_doc` → 用户所选类型（学生证/教职工证/工作证/其他，历史空类型「第二证件（未指定类型）」；历史 #3560 曾显示「第二证件」），`registration` / `identity` →「身份证」，不用 Tag/不加多余标签），不再有独立「第二证件类型」列及 `第二证件类型：` 前缀；移除旧版实名采集状态标签、第二证件认证状态标签与原「审核类型」Tag 列；同名 pending 两行首列不同可一眼区分；队列不展示无有效素材的空待审行（口径见 §2.6.2c）。
> - **#3518/#3562/#3823 第二证件展示与重提**：`second_doc` 通过/驳回弹窗展示用户姓名、第二证件照、第二证件类型只读（有值中文/空值「未指定（历史数据）」）与最近核身/注册核身批次自拍照片/视频（来源批次+时间，照片可放大、视频可播放，无则「无」），不展示 front/back，无类型选择；用户侧编辑资料在第二证件驳回后**不展示旧缩略图**，显示「第二证件审核未通过」+ 驳回原因 + 失效提示「原证件照已失效，请重新上传」（`data-testid="second-doc-rejected-expired"`）+「重新提交第二证件照」（`data-testid="second-doc-resubmit"`），重提要求选择类型/携类型上传，重新提交后显示新缩略图，不重做人脸、不影响 `face_verified`/五态；删除第二证件保留用户所选类型（#3823）。

### 2.22.1 注册页证件审核提示（#2044）

> 注册页（H5/weapp）身份证照片与第二证件上传区下方展示一行说明：「实名信息将由平台审核；完成微信核身的可即时生效，人工审核约需 1-2 个工作日，结果将通过系统消息通知您」——内联 style，灰字小号（#2112：兼顾微信自动核身即时路径）。

### 2.23.1 个人资料 · 收货地址管理（#2022）

> 位置：个人资料编辑页（`/profile/edit`，`AddressManager` 组件）。会员中心**不再**包含地址区块。

- 区块标题「收货地址」+「+ 新地址」按钮
- 列表项：收货人 / 电话 / 默认标签；省市区详细地址
- 操作：编辑 / 设默认（非默认时）/ 删除
- 表单：收货人、电话、省市区（weapp 用 `Picker`，H5 用原生 select）、详细地址、邮编（6 位校验）
- **保存前必填校验（#2774）**：收货人 / 手机号 / 省 / 市 / 详细地址（**区可选**），缺失即本地拦截并提示「请填写<称呼>」；校验实现复用 `frontend-mobile/src/utils/addressFlow.mjs`（与下单页同一份判定，禁止自写第二套必填规则）
- 跨端：Taro 组件 + 平台 `dialog`/`getInputValue`

### 2.20.1 PC 乐器管理（乐器列表 + 库存监控，两独立页）

> **#2212 撤销 #2043/#2101 的错误菜单合并**，恢复两个独立页：「**乐器列表**」`/instruments/list`（渲染 `List.jsx`，乐器档案新增/编辑/导入/导出/排序；**不含任何价格操作**，批量定价只在库存监控，见 #2710 D1）与「**库存监控**」`/site/stock`（渲染 `InstrumentStock.jsx`，**透传 `?status=`**，Dashboard 链接不得破坏；工具栏含 导出/批量导入/批量设价/批量删除 + **筛选（识别码/分类/状态/清空筛选，#2577）**，除批量设价按业务角色外均按 cusPerm 门控）。

> **#2710 批量定价入口收敛与角色门控**：① 同一能力不设两个入口——`/instruments/list` **不出现**批量改价（按钮/弹窗/`pricingApi` 一并移除），批量定价只在 `/site/stock`；② 库存监控「批量设价」由 cusPerm（`instrument:update`）改为**业务角色白名单**：`merchant_admin` / `site_admin` 可见，其余（员工 `site_member`、维修师傅、顾客、平台员工、`system_admin`）**隐藏**——与后端 `RequireRole("ADMIN","OWNER","site_admin")` 对偶，前端判据唯一出口 `isInventoryManagerRole()`（`frontend-pc/src/utils/businessRole.js`），页面禁止自写角色比较。③ `namespace_admin`（`system_admin`）**不参与**租户内定价：该角色不在后端 `RequireRole` 名单内（必 403），且其 JWT 无租户作用域（`table.tenant_id` 过滤命中 0 条），放行按钮只会制造死路，故一并隐藏；如需平台代操作须另立 Issue 设计语义。④ 乐器列表工具条剩余的批量上架/下架对齐 `instrument:update`、批量删除对齐 `instrument:delete`（与后端 cusPerm 逐条同源），不再渲染「可见但必 403」的按钮。

> **#3568 库存监控角色边界（Owner 2026-12-17）**：`/site/stock` 菜单与 `/site/stock`、`/site/stock/:id` 路由仅对 `merchant_admin` / `site_admin` 可见可进（唯一常量 `INVENTORY_STOCK_PERMISSION` = `businessRoles: [merchant_admin, site_admin]`，与 `INVENTORY_MANAGER_ROLES` 同源）；`site_member` / `merchant_staff` / `repair_technician` / `customer` 菜单隐藏且直输 URL 显示权限不足；`system_admin` / `platform_staff` 走既有 #2008 系统级路由旁路且不在治理菜单。**库管工作台 `/warehouse` 保留给 `site_member`**（菜单/路由仍为 `instrument:read`/`instrument:update`，后端 `/api/warehouse/*` 不加管理角色守卫）。

- **列表列（#2537 两页列口径区分）**：
  - **乐器列表** `/instruments/list`（`List.jsx`）：图片 / 识别码 / 分类 / 乐器分级 / 加入时间 / 网点 / 状态 / 操作（**无**标准日租金、**无**押金列；价格口径归库存监控页）
  - **库存监控** `/site/stock`（`InstrumentStock.jsx`）：图片 / 识别码 / 分类 / 所属网点 / 标准日租金 / **逾期租金** / **全额押金** / **差额押金** / 操作（**无**级别、**无**状态列）
  - **识别码即详情入口**（D6）：两页「识别码」为可点击链接（乐器列表 → `/instruments/detail/:id`，库存监控 → `/site/stock/:id`），不再提供独立的「查看」/「详情」按钮
- **价格可见性（#3568）**：价格列（标准日租金 / 逾期租金 / 全额押金 / 差额押金）与导出价格三列仅管理角色可见——`isManagerLike = isInventoryManagerRole(readCachedBusinessRole())`（删除旧 `hasCusPerm('instrument:delete')` 代理）；非管理角色列表接口不返回价格六键（`base_daily_rate`/`pricing`/`resolved_daily_rate`/`deposit`/`deposit_reduced`/`overdue_daily_fee`），前端保留 `??`/fallback 防御性渲染。非管理角色进入页面已被路由门控拒绝；页面内操作按钮保留既有 cusPerm 门控，且后台路由对非管理角色 403 兜底。
- **价格列（#2528，2026-11-26 起按 #2537 拆分）**：
  - 「标准日租金」= API `resolved_daily_rate`（pricing-v2 生效值，**分**）> 0 优先，回落 `base_daily_rate`；两者皆无/≤0 显示 `-`。展示必须经 `formatCents`（分→元），**禁止**裸 `toLocaleString()`（旧实现「估值」把分当元 → 放大 100 倍）
  - 「逾期租金」= API `overdue_daily_fee`（**分**，与 pricing-v2 同链）；`null`/≤0 → `-`
  - 「全额押金」= API `deposit`（分）：`null` → `-`（不伪造 0），显式 `0` → `¥0.00`
  - 「差额押金」= API `deposit_reduced`（分）：`null` → `未配置`，显式 `0` → `¥0.00`（与详情页同文案）
  - 旧列名「估值」与合并式「押金（差额 ¥X）」均已废弃
  - 取源/换算/兜底统一走 `frontend-pc/src/utils/instrumentDisplay.js`（`instrumentImageSrc` / `formatDailyRate` / `formatOverdueDailyFee` / `formatDepositFull` / `formatDepositReduced`）
- **图片列取源（#2528）**：`thumbnail` → `poster` → `images[0]`（兼容 JSON 字符串）→ **内置 data-URI 占位**；`onError` 回落同一占位。禁止引用未入库静态资源（旧 `/images/default-instrument.jpg` 即为 404 → 二次空图），也禁止新增二进制占位文件
- **操作门控**：按 cusPerm **不渲染**无权限按钮
  - `update`：编辑 / 丢失 / 恢复 / 批量上架 / 批量下架；`delete`：删除 / 批量删除；**批量设价：业务角色 `merchant_admin` / `site_admin` 可见，其余隐藏（后端 `RequireRole` 兜底，#2710）**
- **批量设价弹窗（#2711：四项 + 依赖态）**：
  - 字段顺序固定：日租金 / 逾期日租金 / 押金（全额）/ **差额押金**；每项一个「改 / 不改」开关 + 金额输入
  - **缩进从属**：差额押金行缩进一级（`paddingLeft: 24px`；值来自 `BATCH_PRICE_FIELDS[].indent`，其余三项为 0，不重排既有三行）
  - **前置依赖**：必须先把「押金（全额）」开关置为「改」，差额押金行才可编辑；未开时该行 **disabled**；关闭全额押金开关时自动把差额押金复位为「不改」（避免「子项已勾选但开关已禁用」的死态）
  - **可留空**：全额押金已开而差额押金开关保持「不改」= 不设差额档（请求体不带 `deposit_reduced*`，库内旧值不变）
  - **校验文案**（与后端 `400 / 40002` 前缀逐字一致）：`差额押金需先开启押金（全额）` / `差额押金不能为负数` / `差额押金不能大于全额押金`；金额 `0` 合法（显式零差额）
  - **单一渲染 owner**：`frontend-pc/src/components/BatchPricingFields.jsx`（仅库存监控「批量设价」使用；#2710 D1 已移除乐器列表的批量改价入口，禁止在乐器列表重新引入价格操作，也不要各页复制渲染或自维护字段列表）
- **状态范围按角色（服务端）**：员工默认 可用/在租/维护；管理员增量 下架/已出售/丢失——实现为服务端 `exclude_status=lost,archived,sold`（非管理员），客户端不再过滤
- **筛选（#2577）**：工具栏（仅「库存」视图渲染，权限门控与既有按钮一致）新增 **识别码搜索 / 分类筛选 / 状态筛选 / 清空筛选**
  - **URL 即筛选唯一来源**：读取 `?status=`（兼容读 `?stock_status=`）→ 状态；`?sn=` → 识别码；`?category_id=` → 分类；写回**只用 `status`**（`stock_status` 仅为兼容读别名）。Dashboard 深链 `?status=rented` / `?status=available` 仍生效，控件回显
  - **识别码**：`Input.Search`（回车 / 点搜索 / 清空触发），不做输入即搜
  - **分类**：选项取 `GET /instruments/filter-options` 的 `categories`（与乐器列表同源），服务端按后代分类展开
  - **状态词表**：`available=待租`、`rented=在租`、`maintenance=维修中`、`reserved=已预订`、`shipping=配送中`、`lost=已丢失`、`archived=已下架`、`sold=已售出`；未知值原样展示
  - **非管理级状态选项**剔除 丢失/已下架/已售出；若 URL 显式带入这些状态（管理级深链），下拉保留该值、请求叠加 `stock_status` 并**不**追加 `exclude_status`（否则恒为 0 行）
  - **筛选变化**（搜索/分类/状态/清空）→ 回第 1 页 + 清空行选择（批量设价/删除只作用当前可见选中行）
  - **首屏 loading** 走 `Table loading`（不整页 `Spin`），筛选时不卸载工具栏（输入框不失焦）

- **导出字段集合（#2579）**：
  - 库存监控页（固定集合，与表格列一致）：`sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status`
  - 乐器列表页（弹窗可选）：识别码 / 分类 / 级别 / 日租金 / 押金 / 逾期租金 / 状态 / 描述（默认 `sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status`，价格列按业务角色 `isInventoryManagerRole` 裁剪，#3568）；**不再提供** 品牌 / 型号 / 库存 / 月租金
  - 金额列展示「元、2 位小数」；无值显示 `-`（显式 0 显示 `0.00`）
  - **按角色裁剪（#2579 D9 / #3568）**：非管理角色（`site_member` / `merchant_staff` / `repair_technician` / `customer`，即使旧 token 带 `instrument:delete` 位）导出时**不包含**日租金 / 押金 / 逾期租金三列；
    字段选择器同步隐藏这三项，且后端按 `CanViewInstrumentPrice` 二次裁剪（不依赖前端传入）——「导出信息不得超出列表」

- **导出（#2578）**：工具栏「导出 Excel」**跟随当前筛选**（识别码 / 分类（含后代）/ 状态 / 可见性范围），
  请求 `GET /api/instruments/export`（参数 `sn` / `category_id` / `status` / `exclude_status` / `fields=sn,category_name,status`），
  统一走 `fetchBlob`（带 Bearer、空参剔除）；产物为 `.xlsx`，文件名 `instruments_export_<date>.xlsx`（与乐器列表一致）。
  非管理级仍按服务端 `exclude_status=lost,archived,sold` 排除隐藏状态；显式选择这些状态时不叠加排除。

- **服务端分页（#2140）**：Table 改服务端 `page`/`pageSize`，`total` 取后端 `data.total`；状态筛选服务端化（`?status=` → 查询 `stock_status`）；移除 `pageSize:200` 硬编码与客户端 `filteredAssets` 过滤
- **字段可见性**：标准日租金 / 逾期租金 / 押金 / 差额押金 → 仅 `merchant_admin` / `site_admin`（及系统级读旁路）可见，员工隐藏（判据 `isInventoryManagerRole`，#3568，不再用 `hasCusPerm('instrument:delete')` 代理）
- **详情/编辑**：统一「资产卡片」组件（两旧详情路径收敛，兼容重定向）
- **乐器详情页（唯一）：`/instruments/detail/:id`（`frontend-pc/src/pages/admin/instrument/Detail.jsx`，#2538）**：
  - **入口统一**：`/site/stock/:id` 为**兼容重定向**（`App.jsx` 的 `LegacyStockDetailRedirect` → `<Navigate replace>` 到 `/instruments/detail/:id`）；旧存根 `AssetDetail.jsx` / `utils/assetDetail.js` 已删除（#2529 的临时实现被本页取代）。库存监控与乐器列表的「识别码」即详情入口（见上「识别码即详情入口」）
  - **页头摘要（一屏可见，不必切 tab）**：160×160 主图 + 摘要网格 2×3 —— **标准日租金 / 逾期租金 / 全额押金 / 差额押金 / 估值 / 加入日期**
    - 口径：标准日租金 = pricing-v2 `base_daily_rate`（分）→ `¥X.XX/天`；逾期租金 = `overdue_daily_fee`（分）→ `¥X.XX/天`；全额押金 = `deposit`（分，显式 0 有效）→ `¥X.XX`；差额押金 = `deposit_reduced`（分，空 → `未配置`）；估值 = `instruments.total_price`（分）→ `¥X.XX`；加入日期 = `created_at`（`formatBeijingDateTimeShort`）
    - 摘要口径抽成纯函数 `frontend-pc/src/utils/assetSummary.js` 的 `buildAssetSummary(instrument, pricingV2)`（返回 6 项 `{key,label,value}`），页面只渲染；缺失一律 `-`（差额押金 `未配置`）
    - 主图取源与列表同源（`instrumentImageSrc`：`media.display[0].url` → `poster` → `images[0]` → 内置 data-URI 占位），`onError` 回落同一占位
  - **页头以下为 tab**：基本信息 / 价格策略（标签：标准日租金、全额押金、差额押金、押金模式、逾期租金，含阶梯折扣）/ 多媒体 / 动态属性 / 当前租赁 / 日志 / 促销覆盖。**基本信息不再重复「创建时间」**（值即页头「加入日期」；「更新时间」保留）
  - **非管理角色隐藏规则（#3568）**：`site_member` 等非管理角色不请求 `GET /api/instruments/:id/pricing-v2`，页头摘要过滤 `daily_rate`/`overdue_daily_fee`/`deposit`/`deposit_reduced`/`total_price`（保留「加入日期」），不渲染「价格策略」tab/编辑控件，删除按钮仅管理角色渲染；其他 tab 保留。表单页 `Form.jsx` 的定价区仅管理角色显示，提交时非管理角色省略全部价格字段（`base_daily_rate`/`total_price`/`deposit`/`deposit_reduced_enabled`/`deposit_reduced`/`pricing`），编辑档案不再触发 403 且保留既有定价。乐器列表 `List.jsx` 的删除/批量删除/导入按钮同样要求管理角色（`isInventoryManagerRole`）。
  - **日志 = 唯一事件视图**：`ActivityLogTab`（`GET /instruments/:id/activity-log` 订单会话事件 + `/admin/audit-logs` 操作记录）；**不再有「流转轨迹」**，**不再有「关联单据」**占位（该功能未实现，整体移除）
  - **取数**：`GET /api/instruments/:id` 单条（`GetInstrumentByID`）；**禁止**拉列表首页再内存查找
  - **其它 PC 占位图**：`InstrumentListUser.jsx`、`IdPhotoDisplay.jsx` 的 `fallback` 统一为 `IMAGE_PLACEHOLDER`（`frontend-pc/src/utils/instrumentDisplay.js` 导出的同一 data-URI 常量），不得引用 `/placeholder-instrument.png` / `/placeholder.png`（均未入库 → 404）
- **排序语义（#2241 方案 A）**：分类内排序——默认列表按分类分组、组内按 `sort_order`；行内上移/下移在组内换位并重排序号（不再出现记录被甩到列表尾部/跨页）。组内首/末：后端返回 `already first` / `already last`，前端以 **warning** 提示「已在最前 / 已在最后」并禁用该方向按钮；移动成功后自动回到默认组内视图（避免表头 created_at 排序下“看起来没反应”）。

### 2.24.1 成员角色多选（#2035）

> 成员管理（网点/中转）角色列为 **多选**（`Select mode="multiple"`）：展示并直接编辑一个成员在该网点的**全部角色**（如 员工 + 维修师傅）；保存提交 `roles[]`。仅当角色集为空时提示「至少保留一个角色」。

### 2.25 删除/移除确认文案（#2025 D4）

| 场景 | 文案 |
|------|------|
| 网点管理员申请转出（#3623，网点成员管理 site_admin） | 按钮「申请转出」；确认 title「提交转出申请？」；description「审批前不会解除该成员身份；审批通过后由商户管理员按当前身份处理：仅解除本网点身份或商户级开除。」 |
| 商户管理员审批结果预告（#3623） | 多身份：「审批通过后仅解除「{网点名}」身份，保留其余 {N} 个身份与权限」；单身份：「审批通过后将执行商户级开除：解除商户及该商户下全部网点关系，保留账号为顾客」；stale：「该成员已不在本网点，无法执行转出」 |
| 网点成员列表状态（#3623） | 橙色 Tag「转出审批中」（pending 行不再显示重复申请按钮）；红色 Tag「转出被拒绝」+ 拒绝原因 |
| 网点移除成员（仅 merchant_admin/system_admin 受控直接路径） | 「将移除其 {网点名} 员工身份，账户保留」（site_admin 不再有此直接移除入口） |
| 商户移除成员 | 「将移除其 {商户名} 及下属网点全部身份，账户保留」 |
| 系统管理员标记删除 | 「将解除全部关联并标记删除，账户可重新加回」 |
| 删除证件照（#3561，按状态分档；组件内不得自造第二份） | ① 用户有未归还乐器（`GET /api/users/me` 的 `has_unreturned_rental=true`，后端订单状态 `in_lease` / `returning` / `expired`）→ 提示「您有乐器未归还，不允许删除」（不弹确认、不发 `DELETE`、保留预览）；② 身份证已认证（`face_verified=true` 或 `id_verify_status=verified`）/**第二证件已认证**（`id_photo_other_verified=true` 或 `id_photo_other_status=approved`）→ 确认「删除后您将无法租赁乐器，确认吧？」；③ 身份证未认证/上传/待审/驳回 → 确认「删除后您提交的身份证认证申请将自动作废，是否确认？」；④ 第二证件非 approved（pending 等）→ 确认「删除后您提交的第二证件认证申请将自动作废，是否确认？」 |

> 历史 #3160 文案（已由 #3561 分档替换）：「删除后需重新上传并重新审核，确定删除该证件照？」（仅保留给未传 `deleteContext` 的注册/Checkout 旧调用方；编辑资料 `EditProfile` 按上表分档）。


### 2.26 我的 → 会员中心 → 注销账号（#3169 / #3614 / #3612）

**适用**：H5 `/account-cancel`（`pages/AccountCancel.jsx`）与 weapp `pages-weapp/account-cancel/index`（同一份 jsx，薄壳 + `PageShell`）。后端端点 `POST /api/user/account/cancel`（S1 #3168；#3614 修订请求字段为可选）与 `GET /api/users/me`（只读当前账号展示）。

**入口**：我的 → 会员中心（`/membership`；weapp `pages-weapp/membership/index`）→ 推广二维码卡之后、会员规则与权益手册卡之前的独立危险区块，红色文案「注销账号」；协议页不再提供注销入口（`/setting` 恢复纯协议列表）。

**只读账号展示与平台差异**（同一页，不拆结果页；页面不展示确认输入框）：

| 项 | 说明 |
|------|------|
| 只读账号展示（`data-testid="account-cancel-readonly-account"`） | 页面挂载调用 `GET /api/users/me` 读取当前登录用户 `phone`，脱敏只读展示（11 位手机号如 `138****8926`）；无手机号或读取失败时展示当前登录账号标识（`email` → `username` → `name` → `id`，均无则「当前登录账号」）并明确提示「未获取到手机号」；只展示、不提交、不参与后端定位（注销目标始终只取 JWT `iam_sub`），读取失败不阻断注销提交 |
| 确认文案（`data-testid="account-cancel-confirm-hint"`） | 有手机号：「将注销手机号 {脱敏手机号} 绑定的账号，注销后不可恢复」；无手机号：「未获取到手机号，将注销当前登录账号 {账号标识}，注销后不可恢复」 |
| 登录密码输入框（H5） | 仅 H5（`!env.isMiniProgram`）展示为**可选**（占位「登录密码（微信登录账户可留空）」，`type="password"`）；留空提交 `{}`，非空才携带 `password` |
| weapp 密码框 | **不渲染**密码输入框（小程序注册用户无用户可感知密码/不知道密码，避免注销死胡同）；页面保留 4 条影响说明 + 只读手机号/确认提示 + 48px「注销账号」按钮，点击先弹二次确认，确认后提交 `{}`。H5/weapp 差异见 `docs/cases/h5-weapp-differences.md` A34 |
| 二次确认弹窗（#3693） | 点击「注销账号」先经平台 `dialog.confirm` 二次确认：标题「确认注销账号」，正文「注销后账户立即进入删除状态且不可恢复，确定要注销账号吗？」，确认按钮「确认注销」，取消按钮「取消」；仅确认（严格返回 `true`）后提交，取消/关闭零请求且保留表单与已输入密码，弹窗异常顶部显式报错「确认对话框打开失败，请重试」且零请求；H5/weapp 均适用，不恢复逐字确认输入框 |

提交请求体只包含可选 `password`（仅 H5 输入非空时）；**不得**包含 `phone`/`account`/`confirm_text`。

**影响说明**（页面常驻 4 条）：注销后账户立即进入删除状态且不可恢复；历史订单与发票记录保留并归属原账户；账户余额、乐币与会员等级不随注销继承；微信绑定将解绑，可用同一手机号重新注册。

**阻断与错误文案**（必须在页面内可见，不得只弹通用 toast；倒计时/终态/表单状态按既有契约保留）：

| 响应 | 展示 |
|------|------|
| 409 / `40921` 进行中订单 | 「存在进行中的订单，暂时无法注销」+ `order_no · 状态中文` + 「去处理订单」跳转；按钮恢复可点 |
| 409 / `40922` 未结清账单 | 「存在未结清的账单，暂时无法注销」+ `类型中文 ¥金额 状态中文` + 「去处理账单」跳转（金额按分转元两位小数）；#3710 类型含 `payment_shortfall`=欠款 / `overdue_order`=逾期未还 / `settlement_refund`=退款待处理，状态含 `pending`=待处理 / `expired`=已逾期 |
| 400 / `40002` 确认文本不匹配（防御性） | 顶部错误区显示服务端文案；页面不再产生该字段错误 |
| 409 / `40923` 密码不正确 | H5（有密码框）：密码框下行内错误，表单保留，可立即重试；weapp（无密码框）：顶部错误区（防御性，仅旧客户端/测试携带密码时可能返回） |
| 429 / `42900` 凭据频控 | 顶部错误「操作过于频繁，请稍后再试（剩余 N 秒）」，`N` 取 `data.retry_after_seconds`（缺省 60），倒计时内提交按钮禁用 |
| 423 / `42300` 账号锁定 | 顶部错误「账号已锁定，请在 N 秒后重试」，倒计时内提交按钮禁用 |
| 409 / `40924` IAM 拒绝终止 | 顶部错误「注销需要人工协助，请联系客服处理」，**不提供重试**（终态禁用） |

其余：40303 员工账户终态禁用；50000（含 502）顶部错误可重试。

**成功**：清空本地会话键（`token` / `token_expiry` / `refresh_token` / `login_contexts` / `login_context` / `user_*_perm` + session `token` / `wx_accounts_prefetched`，不走「会话失效」降级）→ toast「账号已注销」→ 回首页。

**提交按钮**：复用 `primaryButtonStyle()`（48px / `margin: 0`），文案「注销账号」，进行中统一「处理中...」。


---

### 2.6.2d 协议勾选显性阅读同意流（#2244 / #3864）

**适用**: **仅首次注册/补全**：H5 注册页 / weapp 补全页（共用 `AgreementCheckbox` 组件）

**不适用** weapp 登录页（`pages-weapp/login`）。

**登录页（#3864）**: weapp 登录页不渲染协议勾选框、不做未勾选阻断、不进入 15 秒同意流；微信一键登录与用户名密码登录均不因协议拦截。

**规则**:
- 勾选框**默认未选中**；勾选文案「我已阅读并同意所有「相关协议」」（「相关协议」为普通只读链路，点击仅浏览）
- **未选中状态下点击勾选框** → 进入合并阅读页「同意流」（`?key=related_agreements&consent=1`）：
  - 页面打开即开始 **15 秒倒计时**；「同意」按钮显性显示 `同意(15)` → `同意(14)` …，倒计时结束前**不可点击**（置灰）
  - 「不同意」随时可点（白底灰描边），「同意」为品牌金（`#915F38`）——两按钮颜色区分明显
  - 点「同意」→ 返回来源页，勾选框**选中**；点「不同意」→ 返回，保持**未选中**
- **已选中状态下点击勾选框** → 直接取消勾选（无需倒计时）
- 页面常驻协议入口：`ContentPage` 合并模式按序渲染 **`rental_agreement` → `damage_standard` → `privacy_policy`** 三份正文（RichContent），段间 `#e4e4e7` 1px 分割线；`damage_standard` 标题为「《乐器损耗与赔偿标准》细则」

### 2.99 押金三态（#2321）

- **全额**：默认；PC 乐器配置「押金」字段（0=零押金乐器）。
- **差额**：PC Form/Detail/RentSetting 增加「差额押金」开关+金额（空=未配置，0=差额 0）；必须 ≤ 全额。结算页仅在该乐器配置差额且用户满足资格（#3161：实名 + 第二证件已审核 + ≥2 担保人；**不再要求学生/教师，推荐信已退役**）时显示「差额押金（减免）」开关；实付差额。无差额配置时不显示折扣；用户不合格时不展示差额拉杆并渲染原因「差额押金需先完成第二证件认证」。
- **零押金**：乐器全额押金=0；结算页显示「¥0（零押金）」，不要求担保人。
- **批量**：仅当所有选中乐器均为零押金或配置差额时显示减免开关；否则提示「部分乐器未配置差额押金，按全额/零押金结算」。
- **历史**：旧 `deposit_waived` 订单不追溯；后端旧字段仅兼容为 reduced。

---

## 三、PC 端（商家管理端 & 平台运营端）

### 3.0 关于/版本（#2069）

- **入口**：Header 右上角「关于 · v{version}」文字（可点击）→ About Modal
- **内容**：后台版本（`GET /api/config` 的 `version`）、构建短码（`config.build`，回退 `VITE_APP_VERSION`）、环境（按 `location.host` 判定：`localhost`→开发 / `preweb`→预生产 / `cadenzayueqi.com`→生产）
- **数据源**：启动时 `App` 已拉取 `/config` 存 `window.APP_CONFIG`（无需新增请求）

### 3.1 技术栈
- **框架**: React 18 + TypeScript
- **UI 库**: Ant Design 5.x
- **样式**: Tailwind CSS
- **图表**: ECharts
- **地图**: AMap（高德地图）

---

### 3.2 登录页（IAM OAuth 托管，#2956）

- **PC 无本地 `/login` 路由**：登录统一由 IAM OAuth 托管 —— `frontend-pc/src/App.jsx` 用 `buildIAMLoginURL()` 构造授权地址、`redirectToIAMLogin()` 跳转；会话超时同样重定向到 IAM。
- **登录 UI 由 IAM（beaconiam）提供**：本仓不维护页面级登录组件。历史上存在的 `pages/Login/index.tsx` 与 `components/BrandProvider/index.tsx` 已删除（无路由、无挂载点、导入路径失效，属死代码）。
- **品牌化（白标）**：后端 `GET /api/common/brand-config` 契约已就绪（`docs/spec/api/api.md` §3.1），但 PC 渲染层未接入。若产品需要品牌化登录入口，先按 §1.1 定义落点与加载态，再另立 Issue 实施。

---

### 3.2.1 冷启动向导 (Setup)

**路由**: `/setup`  
**权限**: 无需登录（仅限未初始化系统访问）

**页面流程**:

1. **状态检测**: 页面加载时调用 `GET /api/setup/status`
   - 若 `requires_setup = false` → 自动重定向至登录页 `/`
   - 若 `requires_setup = true` → 显示初始化表单

2. **初始化表单**:
   - 邮箱（输入框，带格式验证）
   - 密码（密码框，强度提示）
   - 确认密码（密码框，一致性验证）
   - 『创建管理员』按钮（提交）

3. **提交处理**:
   - 表单验证通过后调用 `POST /api/setup/init`
   - 显示加载状态
   - 成功后后端返回 OIDC 授权 URL
   - 前端自动跳转至 IAM 完成首次认证

4. **错误处理**:
   - 系统已初始化（403）→ 显示错误并跳转登录页
   - 参数错误（400）→ 高亮显示错误字段

**交互细节**:
- 表单验证实时反馈
- 密码强度可视化（弱/中/强）
- 提交按钮禁用状态管理



---

### 3.3 Dashboard 首页 (`/dashboard`)

**组件结构**:
```tsx
// frontend-pc/src/pages/Dashboard.jsx（示意片段：stats 为示例值，非逐行 as-built）
import { Row, Col, Card, Statistic } from 'antd';
import { useNavigate } from 'react-router-dom';

const Dashboard: React.FC = () => {
  const navigate = useNavigate();

  // 统计卡片数据（可点击穿透）
  const stats = [
    {
      title: '今日订单',
      value: 12,
      filter: { created_today: 1 },
      route: '/merchant/leases',
    },
    {
      title: '在租资产',
      value: 85,
      filter: { status: 'renting' },
      route: '/merchant/assets',
    },
    {
      title: '逾期预警',
      value: 3,
      filter: { overdue: 1 },
      route: '/merchant/leases/overdue',
      valueStyle: { color: '#EF4444' }, // 状态色
    },
    {
      title: '待处理工单',
      value: 5,
      filter: { status: 'pending' },
      route: '/merchant/maintenance',
      valueStyle: { color: '#F59E0B' }, // 状态色
    },
  ];

  const handleStatClick = (stat: any) => {
    navigate(`${stat.route}?${new URLSearchParams(stat.filter)}`);
  };

  return (
    <div className="dashboard">
      <Row gutter={16}>
        {stats.map((stat, index) => (
          <Col span={6} key={index}>
            <Card 
              className="stat-card clickable" 
              onClick={() => handleStatClick(stat)}
              hoverable
            >
              <Statistic 
                title={stat.title} 
                value={stat.value} 
                valueStyle={stat.valueStyle}
              />
            </Card>
          </Col>
        ))}
      </Row>

      {/* 待办事项 */}
      <Card title="待办事项" style={{ marginTop: 24 }}>
        <List>
          <List.Item>
            <Badge dot><Icon type="warning" /></Badge>
            <span>订单 #L002 已逾期7天，请尽快联系客户</span>
            <Button size="small" onClick={() => navigate('/merchant/leases/overdue')}>
              立即处理
            </Button>
          </List.Item>
        </List>
      </Card>

      {/* 最近订单 */}
      <Card title="最近订单" style={{ marginTop: 24 }}>
        <Table 
          columns={recentOrderColumns} 
          dataSource={recentOrders}
          onRow={(record) => ({
            onClick: () => navigate(`/merchant/leases/${record.id}`),
          })}
        />
      </Card>
    </div>
  );
};
```

---

### 3.4 商家管理端 - 左侧边栏

> 以下为菜单结构示意（条目与路由以 `frontend-pc/src/App.jsx` 为准）。

**菜单结构**:
```tsx
// 菜单 owner：frontend-pc/src/App.jsx（菜单数组）+ frontend-pc/src/config/menuPermissions.js（权限判定）
const merchantMenu = [
  {
    key: 'asset',
    icon: <Icon component={PackageIcon} />,
    label: '资产管理',
    children: [
      {
        key: '/merchant/assets',
        label: '设备台账',
        route: '/merchant/assets',
      },
      {
        key: '/merchant/inventory',
        label: '库存监控',
        route: '/merchant/inventory',
      },
      {
        key: '/merchant/ownership-monitor',
        label: '所有权监控',
        route: '/merchant/ownership-monitor',
      },
      {
        key: '/merchant/inventory/transfer',
        label: '调拨申请', // 【新增】
        route: '/merchant/inventory/transfer',
      },
    ],
  },
  {
    key: 'lease',
    icon: <Icon component={FileTextIcon} />,
    label: '租赁管理',
    children: [
      {
        key: '/merchant/leases',
        label: '租约台账',
        route: '/merchant/leases',
      },
      {
        key: '/merchant/leases/overdue',
        label: '逾期预警',
        route: '/merchant/leases/overdue',
      },
    ],
  },
  {
    key: 'maintenance',
    icon: <Icon component={ToolIcon} />,
    label: '维保管理',
    children: [
      {
        key: '/merchant/maintenance',
        label: '工单列表',
        route: '/merchant/maintenance',
      },
      {
        key: '/merchant/maintenance/quotes',
        label: '报价中心',
        route: '/merchant/maintenance/quotes',
      },
    ],
  },
  {
    key: 'finance',
    icon: <Icon component={DollarIcon} />,
    label: '财务结算',
    children: [
      {
        key: '/merchant/finance/commissions',
        label: '佣金明细',
        route: '/merchant/finance/commissions',
      },
      {
        key: '/merchant/finance/statement',
        label: '流水报表',
        route: '/merchant/finance/statement',
      },
    ],
  },
];
```

---

### 3.5 平台运营端 - 左侧边栏

> 以下为菜单结构示意（条目与路由以 `frontend-pc/src/App.jsx` 为准）。

**菜单结构**:
```tsx
// 菜单 owner：frontend-pc/src/App.jsx（菜单数组）+ frontend-pc/src/config/menuPermissions.js（权限判定）
const adminMenu = [
  {
    key: 'merchant',
    icon: <Icon component={ShopIcon} />,
    label: '商家管理',
    children: [
      {
        key: '/admin/merchants',
        label: '商家准入审核',
        route: '/admin/merchants',
      },
      {
        key: '/admin/permissions',
        label: '权限管理',
        route: '/system/permissions',
      },
    ],
  },
  {
    key: 'pricing',
    icon: <Icon component={CalculatorIcon} />,
    label: '计费规则',
    children: [
      {
        key: '/admin/pricing-matrix',
        label: '定价矩阵',
        route: '/admin/pricing-matrix',
      },
      {
        key: '/admin/maintenance-packages',
        label: '维保服务包',
        route: '/admin/maintenance-packages',
      },
    ],
  },
  {
    key: 'finance',
    icon: <Icon component={BankIcon} />,
    label: '财务中心',
    children: [
      {
        key: '/admin/settlements',
        label: '全局结算',
        route: '/admin/settlements',
      },
      {
        key: '/admin/deposits',
        label: '押金监管',
        route: '/admin/deposits',
      },
    ],
  },
  {
    key: 'audit',
    icon: <Icon component={AuditIcon} />,
    label: '资产审计',
    children: [
      {
        key: '/admin/assets/trail',
        label: '流转轨迹',
        route: '/admin/assets/trail',
      },
      {
        key: '/admin/assets/map', // 【新增】
        label: '全网资产地图',
        route: '/admin/assets/map',
      },
    ],
  },
];
```

---

### 3.6 定价矩阵页 - Excel 网格编辑 UI (`/admin/pricing-matrix`)

**组件实现**:
```tsx
// doc-example: illustrative —— 未实现（仓库无 PricingMatrix 页面，/admin/pricing-matrix 未注册，现状为 /pricing/config 配置表单）；需求来源：features.md §三.2 全局计费规则「定价矩阵」
import { Table } from 'antd';

const PricingMatrix: React.FC = () => {
  const categories = ['钢琴', '小提琴', '吉他', '架子鼓'];
  const levels = ['entry', 'professional', 'master'];
  
  // 模拟数据
  const dataSource = categories.map(category => {
    const row: any = { category };
    levels.forEach(level => {
      row[`${level}_rent`] = pricingData[category][level].monthly_rent;
      row[`${level}_deposit`] = pricingData[category][level].deposit;
    });
    return row;
  });

  const columns = [
    {
      title: '品类',
      dataIndex: 'category',
      fixed: 'left',
      width: 120,
    },
    {
      title: '入门级',
      children: [
        {
          title: '租金',
          dataIndex: 'entry_rent',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
        {
          title: '押金',
          dataIndex: 'entry_deposit',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
      ],
    },
    {
      title: '专业级',
      children: [
        {
          title: '租金',
          dataIndex: 'professional_rent',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
        {
          title: '押金',
          dataIndex: 'professional_deposit',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
      ],
    },
    {
      title: '大师级',
      children: [
        {
          title: '租金',
          dataIndex: 'master_rent',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
        {
          title: '押金',
          dataIndex: 'master_deposit',
          editable: true,
          render: (value: number) => `¥${value}`,
        },
      ],
    },
  ];

  return (
    <div className="pricing-matrix">
      <Card title="定价矩阵 (Excel网格编辑)">
        <Table
          dataSource={dataSource}
          columns={columns}
          bordered
          pagination={false}
          scroll={{ x: 800 }}
          components={{
            body: {
              cell: EditableCell, // 自定义可编辑单元格
            },
          }}
        />
        <div style={{ marginTop: 16 }}>
          <Button type="primary" onClick={saveMatrix}>
            保存修改
          </Button>
        </div>
      </Card>
    </div>
  );
};

// 可编辑单元格组件
const EditableCell: React.FC = ({
  editing,
  dataIndex,
  title,
  record,
  index,
  children,
  ...restProps
}) => {
  const inputNode = <InputNumber />;
  return (
    <td {...restProps}>
      {editing ? (
        <Form.Item
          name={dataIndex}
          style={{ margin: 0 }}
          rules={[{ required: true, message: `请输入${title}` }]}
        >
          {inputNode}
        </Form.Item>
      ) : (
        children
      )}
    </td>
  );
};
```

**交互特性**:
- 双击单元格进入编辑模式
- 支持批量修改
- 实时校验输入
- 保存前预览变更

---

### 3.7 资产流转轨迹 - Timeline 视图 (`/admin/assets/:id/trail`)

**组件实现**:
```tsx
// doc-example: illustrative —— 已废弃（/admin/assets/:id/trail 未注册，能力由乐器详情页 ActivityLogTab 日志视图取代）；需求来源：features.md §三.5 资产全生命周期审计「流转轨迹」（能力已由日志视图交付，本页不实现）
import { Timeline } from 'antd';
import { ClockCircleOutlined, CheckCircleOutlined, ToolOutlined } from '@ant-design/icons';

const AssetTrail: React.FC = () => {
  const timelineItems = [
    {
      dot: <ClockCircleOutlined style={{ fontSize: '16px', color: '#10B981' }} />,
      color: '#10B981',
      children: (
        <div>
          <h4>入库</h4>
          <p>北京总仓</p>
          <p>2024-01-15</p>
          <p>采购入库 - 供应商: 雅马哈中国</p>
        </div>
      ),
    },
    {
      dot: <FileTextOutlined style={{ fontSize: '16px', color: '#3B82F6' }} />,
      color: '#3B82F6',
      children: (
        <div>
          <h4>租约 #L001</h4>
          <p>租客: 张三</p>
          <p>2026-03-21 ~ 2027-03-21</p>
          <p>状态: 已完成</p>
        </div>
      ),
    },
    {
      dot: <ToolOutlined style={{ fontSize: '16px', color: '#F59E0B' }} />,
      color: '#F59E0B',
      children: (
        <div>
          <h4>维保记录 #T001</h4>
          <p>师傅: 李师傅</p>
          <p>2026-08-10</p>
          <p>问题: 琴弦松动</p>
          <p>费用: ¥0 (服务包内)</p>
        </div>
      ),
    },
    {
      dot: <FileTextOutlined style={{ fontSize: '16px', color: '#3B82F6' }} />,
      color: '#3B82F6',
      children: (
        <div>
          <h4>租约 #L002 (当前)</h4>
          <p>租客: 王五</p>
          <p>2026-04-01 ~ 2027-04-01</p>
          <p>状态: 在租中</p>
          <p>已累计: 8个月</p>
        </div>
      ),
    },
    {
      dot: <GiftOutlined style={{ fontSize: '16px', color: '#8B5CF6' }} />,
      color: '#8B5CF6',
      children: (
        <div>
          <h4>转售/报废 (预计)</h4>
          <p>预计日期: 2027-04-01</p>
          <p>剩余: 4个月</p>
          <Progress percent={66.7} strokeColor="#8B5CF6" />
        </div>
      ),
    },
  ];

  return (
    <div className="asset-trail">
      <Card title="资产流转轨迹">
        <div className="asset-info">
          <h3>资产编号: INS-2024-00001</h3>
          <p>SN码: SN-2024-0001</p>
          <p>名称: 雅马哈立式钢琴 U1</p>
          <p>当前状态: 在租中</p>
        </div>
        
        <Timeline mode="left">
          {timelineItems.map((item, index) => (
            <Timeline.Item key={index} dot={item.dot} color={item.color}>
              {item.children}
            </Timeline.Item>
          ))}
        </Timeline>
      </Card>
    </div>
  );
};
```

**视觉特性**:
- 不同事件类型使用不同颜色图标
- 左侧垂直时间轴，清晰展示资产全生命周期
- 包含时间、地点、参与方、费用等完整信息

---

### 3.8 全网资产地图 (`/admin/assets/map`) 【新增】

**组件实现**:
```tsx
// doc-example: illustrative —— 未实现（/admin/assets/map 未注册，仓库无地图组件/依赖）；需求来源：未立项（features.md 无对应功能行）
import AMapLoader from '@amap/amap-jsapi-loader';

const AssetsMap: React.FC = () => {
  const mapRef = useRef<HTMLDivElement>(null);
  const [amap, setAmap] = useState<any>(null);

  useEffect(() => {
    AMapLoader.load({
      key: 'your-amap-key',
      version: '2.0',
    }).then((AMap) => {
      const map = new AMap.Map(mapRef.current, {
        zoom: 5,
        center: [116.4074, 39.9042], // 北京
      });

      // 按城市聚合资产数据
      const cityData = [
        { name: '北京', center: [116.4074, 39.9042], total: 150, renting: 120 },
        { name: '上海', center: [121.4737, 31.2304], total: 120, renting: 95 },
        { name: '广州', center: [113.2644, 23.1291], total: 80, renting: 65 },
        { name: '深圳', center: [114.0579, 22.5431], total: 90, renting: 78 },
      ];

      cityData.forEach((city) => {
        const marker = new AMap.Marker({
          position: city.center,
          content: `
            <div class="asset-marker">
              <div class="marker-total">${city.total}</div>
              <div class="marker-renting">${city.renting}</div>
            </div>
          `,
        });
        map.add(marker);
      });

      setAmap(map);
    });
  }, []);

  return (
    <div className="assets-map">
      <Card title="全网资产分布地图">
        <div ref={mapRef} style={{ width: '100%', height: '600px' }} />
        
        <div className="map-legend">
          <div className="legend-item">
            <span className="color-box total"></span>
            <span>资产总数</span>
          </div>
          <div className="legend-item">
            <span className="color-box renting"></span>
            <span>在租数量</span>
          </div>
        </div>

        <div className="map-stats">
          <Row gutter={16}>
            <Col span={6}>
              <Statistic title="全国资产总数" value={440} />
            </Col>
            <Col span={6}>
              <Statistic title="在租总数" value={358} />
            </Col>
            <Col span={6}>
              <Statistic title="在租率" value={81.4} suffix="%" />
            </Col>
            <Col span={6}>
              <Statistic title="覆盖城市" value={4} />
            </Col>
          </Row>
        </div>
      </Card>
    </div>
  );
};

// 自定义标记样式
const markerStyle = `
  .asset-marker {
    width: 40px;
    height: 40px;
    border-radius: 50%;
    background: #6366F1;
    color: white;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    font-size: 12px;
    font-weight: bold;
  }
  .marker-total::after {
    content: ' 总';
    font-size: 10px;
  }
  .marker-renting {
    font-size: 10px;
  }
  .marker-renting::after {
    content: ' 租';
  }
`;
```

**功能特性**:
- 地图展示各城市资产分布
- 聚合标记显示总数和在租数
- 点击查看城市详情
- 右侧统计面板实时更新

---

### 3.9 影子用户状态标识

**组件实现**:
```tsx
// doc-example: illustrative —— 未实现（前端无该组件，is_shadow 仅为后端字段）；需求来源：未立项（features.md 无对应功能行）
import { Tooltip, Badge } from 'antd';

interface ShadowUserBadgeProps {
  isShadow: boolean;
  userSource?: string; // IAM来源
}

const ShadowUserBadge: React.FC<ShadowUserBadgeProps> = ({ isShadow, userSource }) => {
  if (!isShadow) return null;

  return (
    <Tooltip title={`来自 ${userSource || 'IAM'} 自动同步`}>
      <Badge count="👻" style={{ backgroundColor: '#8B5CF6' }} />
    </Tooltip>
  );
};

// 使用示例：在用户列表中
const UserList: React.FC = () => {
  const columns = [
    {
      title: '用户',
      render: (record: User) => (
        <Space>
          {record.user_name}
          <ShadowUserBadge 
            isShadow={record.is_shadow} 
            userSource={record.identity_source}
          />
        </Space>
      ),
    },
    // 其他列...
  ];

  return <Table columns={columns} dataSource={userData} />;
};
```

---

### 3.10 IAM 同步按钮 (IAM Sync Button)

#### 3.10.1 网点管理 - IAM 组织同步按钮

**位置**: `src/pages/SiteManagement.jsx` 页面头部

**按钮文案**: "从 IAM 同步组织"

**权限控制**:
- 仅对 `role === 'ADMIN'` 或 `role === 'OWNER'` 的用户可见
- 无权限用户不渲染此按钮

**交互流程**:
```javascript
// 点击 handler
const handleSyncFromIAM = async () => {
  setSyncLoading(true);
  try {
    const response = await api.post('/api/iam/organizations/sync');
    if (response.code === 20000) {
      message.success(`同步成功：新增 ${response.data.synced} 个组织`);
      // 重新加载网点树
      fetchSiteTree();
    }
  } catch (error) {
    message.error('同步失败：' + error.message);
  } finally {
    setSyncLoading(false);
  }
};
```

**UI 状态**:
- **默认**: "从 IAM 同步组织" (Button type="primary")
- **加载中**: 显示 `<Spin />` 图标 + "同步中..." (按钮 disabled)
- **成功**: message.success + 自动刷新列表
- **失败**: message.error

**视觉设计**:
```jsx
<Button 
  type="primary" 
  icon={<CloudSyncOutlined />}
  onClick={handleSyncFromIAM}
  loading={syncLoading}
  disabled={!isAdminOrOwner}
>
  从 IAM 同步组织
</Button>
```

---

### 3.10.2 人员管理 - IAM 用户同步按钮

**位置**: `src/pages/StaffManagement.jsx` 页面头部（或用户管理页面）

**按钮文案**: "从 IAM 同步用户"

**权限控制**:
- 仅对 `role === 'ADMIN'` 或 `role === 'OWNER'` 的用户可见

**交互流程**:
```javascript
const handleSyncUsersFromIAM = async () => {
  setSyncLoading(true);
  try {
    const response = await api.post('/api/iam/users/sync');
    if (response.code === 20000) {
      message.success(`同步成功：新增 ${response.data.synced} 个用户`);
      // 重新加载用户列表
      fetchUsers();
    }
  } catch (error) {
    message.error('同步失败：' + error.message);
  } finally {
    setSyncLoading(false);
  }
};
```

**UI 状态**: 同 3.10.1

**视觉设计**:
```jsx
<Button 
  type="primary" 
  icon={<UserAddOutlined />}
  onClick={handleSyncUsersFromIAM}
  loading={syncLoading}
  disabled={!isAdminOrOwner}
>
  从 IAM 同步用户
</Button>
```

---

#### 3.10.2.1 创建网点 - 目标商户选择（#2266）

**位置**: `frontend-pc/src/pages/SiteManagement.jsx` 创建网点表单

- **商户管理员**（`user_info.tid === user_info.oid`）：**不显示**「目标商户」字段，服务端按操作者解析本商户。
- **平台/无商户解析的操作者**：显示「目标商户」`Select`（数据源 `GET /api/merchants?pageSize=100`），提交时透传 `merchant_id`。
- 字段仅用于**平台代建**；商户管理员传入他人商户会被后端 **403** 拒绝。
- 后端以该商户 `org_id` 作为 `sites.tenant_id` 与 IAM 新组织父级（锚模型见 #2266 / #2245）。

**网点类型（2026-11-26 组织模型）**：

| 类型 | 表单表现 | IAM 组织 |
|---|---|---|
| 直营店（默认） | 管理员**可选**（允许零成员） | `parent_id = 商户 org_id`（branch，无 OWNER） |
| 加盟店 | **暂未开放**：选项 `disabled`（文案「加盟店（暂未开放）」），待 `HiJohns/beaconiam#509`（IAM 独立组织模型）就绪后开放；开放后为**所有人（OWNER）必填** + 管理员可选 | 命名空间下独立组织（franchise，有 OWNER）+ `org_link` 关联当前商户 |
| 合作店 | **不提供**（暂不做） | — |

**当前阶段（父单 #3256 未收口前）**：创建网点表单只提供「直营店」可选（默认值，提交 `type=direct`）；「加盟店」保留但 `disabled`，文案「加盟店（暂未开放）」；「合作店」不提供。编辑存量网点时类型字段只读，提交 payload 不含 `type`（保留后端原值）。解锁条件：`HiJohns/beaconiam#509`。

- 角色模板定义权归**组织 OWNER**（直营店 = 商户 OWNER；加盟店 = 自身 OWNER），网点管理员只能分配。
- 中转网点（平台直属直营）在系统管理端创建，`parent_id = 命名空间组织`，无 OWNER（见 `docs/cases/transit.md`）。

---

### 3.10.3 权限管理页面设计（#660）


**路由**: `/system/permissions`  
**权限**: sys_perm bit 26 (`permission:manage`)，商户管理员可见  
**组件**: `frontend-pc/src/pages/admin/PermissionManage/index.jsx`

#### 页面结构

双 Tab 布局：

```
┌──────────────────────────────────────────────────────┐
│  权限管理                                             │
│  ┌──────────────┐ ┌──────────────┐                   │
│  │ 成员权限     │ │ 角色管理     │                   │
│  └──────────────┘ └──────────────┘                   │
│                                                      │
│  [Tab 内容区]                                         │
└──────────────────────────────────────────────────────┘
```

#### Tab 1 — 成员权限

**表格列**: 姓名 | 所属网点 | 角色标签 | 权限摘要 | 操作

**编辑权限 Modal**：
- 角色下拉：从 `GET /admin/roles` 获取角色列表
- 个人权限 Checkbox：按「乐器」和「订单」两个域分组显示
  - 乐器: 创建/查看/编辑/删除/定价/维修管理
  - 订单: 创建/查看/编辑/取消
- 管理员未持有的权限码置灰 + Tooltip 提示
- 保存后提示「权限已更新，该用户下次登录后生效」

#### Tab 2 — 角色管理（商户管理员可见）

**表格列**: 角色名称 | 代码 | 权限数 | 权限详情 | 操作

- 系统角色（owner/admin/staff/worker）：不可删除
- 自定义角色：可编辑/删除
- 删除前检查是否有成员使用，若有则需先重新分配

**新建/编辑角色 Modal**：
- 角色名称 + 代码（新建时填写，编辑时只读）
- 权限 Checkbox：按域分组
- 权限列表自动过滤为当前管理员持有的权限子集

#### 人员管理·创建用户（#2068）

**位置**: 人员管理页 →「创建用户」（原 Modal 内「搜索用户/创建用户」双 Tab 已移除——搜索 Tab 为死 Tab，state 从未写入）

- **表单范围（#2390 起；#2766 修订；#2934 再裁定）**：人员管理页的「创建员工」入口与创建类型**按 `business_role` 派生**（创建类型出口 `frontend-pc/src/utils/staffCreateMode.js::resolveStaffCreateMode`，入口可见性出口 `frontend-pc/src/utils/siteMemberEntry.js::resolveSiteMemberEntries`），表单首项**不再**是「用户类型」Radio：

| business_role | 创建员工入口 | 创建类型 | 归属 | 条件字段 | 提交阻断 |
|---------------|:---:|------|------|----------|----------|
| `merchant_admin` / `system_admin` / `platform_staff` | ✅ | 商户直属员工（`merchant_direct`） | 商户根组织 | 职位 | — |
| `site_admin` | ❌（**不提供创建入口**） | — | — | — | `blockedReason=role`；改为「网点成员管理」+「申请加入」（见 §3.31） |
| `site_member` | ❌ | — | — | — | `blockedReason=role`（fail-closed） |
| 未知 / 空 `business_role` | ✅ | 商户直属员工（`merchant_direct`） | 商户根组织 | 职位 | —（后端角色守卫为权威，前端不劣化既有可用性） |

  - **#2934（Owner 裁定，取代 #2766 的局部放宽）**：网点管理员**不得直接创建员工/账户**，只能「申请加入」→ 商户管理员审批并发邀请 → 用户接受 → 后台完成「绑定网点 + 分配角色」（`docs/cases/organization.md` O-06）。因此 `/staff` 对其**隐藏**「创建员工」「批量导入」，并**新增**「网点成员管理」「申请加入」两个入口（入口位置与弹窗字段见 §3.31）。
  - `site_admin` 无归属网点（`/users/me.site_id` 为空）：两个入口 `disabled`，页首 `warning` 提示「未找到您的归属网点，「网点成员管理」「申请加入」暂不可用。请让商户管理员在「网点管理 → 成员」中核对您的网点归属。」
  - 创建视图残留（直链/截图还原的 `viewMode='create'`）：无创建权限的角色进入即回落到列表，不留「能填但必被 403」的死表单；即使被强制打开，页首也提示 403 文案「仅商户管理员可创建/邀请，请提交申请」且提交禁用。
  - `site_admin` 不渲染「前往网点管理」提示与死链（无 `sys_perm bit10`，#2447）；该提示与跳转仅对 `merchant_direct` 路径且持有网点管理权限的角色显示
  - 维修师改由独立的「创建维修师」入口创建（见下）
- **唯一性冲突**：提交前 `GET /users/check`；命中既有账户 → **先提示冲突**，由管理员在确认框内选择「邀请身份」（直属员工 / 维修师傅）后发送「加入邀请」（#3276 起；#2052 的「自动发送」口径已废止），由被邀请人自助接受/拒绝（不硬报冲突、不代挂）
- **用户名语义（#2290）**：用户名 = 登录账号（可选，平台内唯一；留空自动使用邮箱）。姓名可重名，不参与唯一性；表单「用户名」不得用于填姓名
- **IAM 冲突提示（#2290）**：创建时若 IAM 返回字段冲突，提示必须指明具体字段与值，并给可操作建议（更换用户名 / 留空用邮箱 / 更换手机号或邮箱 / 让本人登录后自助加入）；不得只显示「服务器开小差」或三字段合一文案
- **#2073：照片 + 富文本简介对「所有类型」开放**（原先仅维修师傅）：照片=**头像**（创建后经 `POST /api/admin/users/:id/avatar` 上传，256²WebP）；简介富文本落 `users.bio`（师傅另双写 `technician_profiles.bio`）；`technician_profiles.photo`（师傅列表/档案展示）仍由「维修师档案」页管理
- **#2070 细化**：
  - 照片统一用**共享控件 `components/PhotoUploader.jsx`**（抽自「维修师档案」页）：**选择即预览**（本地 objectURL）、**编辑场景回显现有图**；禁止再用裸 `input[type=file]`（「维修师档案」页亦已改用该组件）
  - **维修师不设「职位」枚举**：人员列表/档案中维修师统一显示「维修师傅」，后端 `assemblePersonnel` 在 position 为空时按角色回退（`backend/handlers/personnel.go`）；「创建维修师」对话框的「职位/专长」是自由文本专长说明（如「钢琴维修」），不是员工职位枚举
  - 富文本简介高度：全局 CSS `.ql-editor { min-height: 140px }`（创建师徒表单与「维修师档案」页同根修复）

**创建维修师（#2679）**

- **入口（两处，门控不同，以实现为准）**:
  - 人员管理页（`/staff`）卡片操作区「创建维修师」按钮：门控 `(merchant_admin || system_admin) && (isSystemLevelRole || cus_perm instrument:update) && !isPlatformAdmin`——`system_admin` / `platform_staff` 在本页**不下发**该入口（`#2391` D4：该入口对平台管理员本就是 `40310` 死路，已收敛为不可见）；其余角色必须真的持有 `instrument:update` 权限位
  - 直属成员管理页（`/staff/direct`）保留原「创建维修师」入口：门控仍为仅 `merchant_admin`（判定 `business_role === 'merchant_admin'`），该页**不校验** `instrument:update`，`system_admin` 在此页不显示该按钮；原内联实现 `handleCreateTech` 已删除，按钮改挂同一共享对话框，行为不变
- **成功后关闭**: 提交成功后创建对话框自动关闭并刷新列表（保留 `/staff/direct` 基线成功即关闭的行为）；自动生成密码时随即弹出一次性「初始密码仅显示一次」（`InitialPasswordModal`），不会与创建表单两层 Modal 叠加
- **控件**: 共享对话框 `frontend-pc/src/components/CreateTechnicianModal.jsx` 是**唯一实现**，`/staff` 与 `/staff/direct` 均 import 并挂载同一组件（禁止第二套创建逻辑）
- **端点**: 提交只调 `staffApi.createUser` → `POST /users`（`user_type=repair_technician`）；服务端在同一次调用内创建 `users` + `technician_profiles` 各一行并返回 `technician_profile_id`，管理员**不需要**再去「技师档案」页绑定 `user_id`
- **冲突/错误提示**: 业务可纠正冲突（HTTP 409 / code `40900` / `40911`（用户名重复）/ `40913`（手机号重复）/ `40914`（邮箱重复））在表单内用 `FormConflictAlert` 持久提示（提交开始或改输入即清空），不倒计时 toast；文案必须是**含具体冲突对象的中文原因**（如「用户名『zhaojiu』已被其他账号使用」/「该员工已是本商户的维修师，请选择其他人」）；**#3276 起撞库必须在同一提示内追加可行出口**（共享文案 `TECH_INVITE_HINT`：指向「直属成员管理 → 邀请身份=维修师傅」），禁止只留通用冲突文案让管理员无路可走（`#2402` 死路径），也**禁止**在创建对话框内内联发邀请（`#3276` D6）；**禁止**建议「刷新后重试」（刷新不能解决重名/重复关联）与任何英文机器串；其余错误经 `userFacingErrorMessage` / `resolveErrorMessage` 映射，禁止裸常量兜底
- **已知限制（#2247 → #2391 已收敛）**: `/staff` 已对平台管理员（`system_admin` / `platform_staff`）**隐藏**该入口（服务端归属规则对平台管理员返回 `40310`，原样透出该错误曾是死路）；`/staff/direct` 口径不变（`system_admin` 本就不显示）。若需平台管理员真能创建维修师，须另立 Issue 调整服务端归属规则

#### 账户管理（#2064）

**位置**: 平台管理 → 「账户管理」（`/system/user-management`，原「用户管理」改名）

**权限**: 菜单与路由 `sysPermBits:[6]`（tenant:list）→ 仅 system/namespace admin 可见；商户/网点管理员**不再出现该入口**（修复此前「菜单可见但接口 40303」的错配）。

**筛选**: `全部 / 顾客 / 员工+管理员`（Radio 按钮组，传 `personnel_type`）；用途 = 全命名空间查找账户并关停（保留标记删除/积分授予操作）。

#### 人员管理三视图（#2065）

**组件**: `frontend-pc/src/pages/StaffManagement.jsx`（数据源 `GET /api/staff/members`，#2391 D1）

| businessRole | 列表范围 | 列 |
|---|---|---|
| merchant_admin | 本商户全员（含维修师傅） | **展示名**/姓名/邮箱/手机号/**所属网点**/职位/状态/操作 |
| site_admin / site_member | 仅本网点成员（不含师傅） | 同上但**隐藏「所属网点」列**（既有 `isSiteLevel` 按 `site_name` 键过滤） |
| system_admin | 平台员工 + 中转网点成员 | 同商户管理员；平台员工显示「平台」、中转网点成员显示网点名 |

**#2393 成员详情抽屉（维修师档案承载位置）**：
- **入口**：人员管理 `/staff` 成员列表**行点击打开成员详情抽屉**（`MemberDetailDrawer`，受控 `open/member/onClose`）；行内操作按钮/勾选/删除确认不触发行点击。
- **四块内容（顺序固定）**：基础信息（展示名/姓名/用户名/手机/邮箱/状态）、身份（`identity_labels` 中文标签）、网点（`sites[]` 名称与角色）、**维修师档案（仅与维修师相关）**。
- **档案段落始终显示**：标题固定「维修师档案（仅与维修师相关）」，即使非维修师成员或无权限角色也渲染该段落（无权限显示权限提示，不发起档案请求）；置于详情靠后位置。
- **档案查看/编辑/补录**：按 `user_id` 读取 `GET /api/technician-profiles?user_id=...`（1:1，历史档案如 linghuqi 直接显示，不做迁移）；编辑复用 `PUT /api/technician-profiles/:id`、照片经 `POST /api/technician-profiles/:id/photo`（FormData 媒体管线）、无档案的维修师提供「补录档案」`POST /api/technician-profiles`（带 `user_id`，非技师成员不提供）。
- **权限/状态语义**：`merchant_admin` 与平台只读角色（`system_admin`/`platform_staff`）可查看，`site_admin`/`site_member` 只显示权限提示且不请求档案接口；仅 `merchant_admin` 且成员 active 且档案 active（或不存在）时可编辑/补录；成员停用/未激活或档案 inactive 时只读，不删除档案行。
- **独立入口下线**：无独立「维修师档案」菜单/路由入口；`/technician-profiles` 直接 404（不重定向）。

**#3778 列表展示名（display_name）**：
- 列表新增只读「展示名」列（取后端 `display_name`，`dataIndex: 'display_name'`；空值仅做显示回退 `record.name || '-'`）；
- 「展示名」由后端按工作场合解析：组织昵称 → 个人姓名；无组织昵称或清空后回退个人姓名，不得回退个人昵称；跨商户互不影响；前端不得自拼 `nickname || name`；
- 「姓名」列与编辑页（`StaffEdit.jsx`）的 `name` 继续为个人姓名（`users.name`，可写），列表记录同时保留个人 `name` 与只读 `display_name`，编辑回填/提交不得被展示名污染。

职位列取 `position`（缺失时回退 role 映射；师傅显示「维修师傅」）。

**#2526 归属缺失标记**：`attribution_missing=true` 的行（本地 `users.tenant_id`/`org_id` 为空或 nil UUID 的存量数据）在「所属网点」列网点名后追加 `归属缺失`（`Tag color="gold"`，`title` 说明为本地归属缺失、数据按成员关系展示、不影响编辑）。判定抽为纯函数 `frontend-pc/src/utils/personnelQuery.js` 的 `attributionMissingBadge(record)`（接受 `true` 与字符串 `'true'`），三视图一致；商户/网点/系统行均由后端同一来源填充。

**#2462 角色列与编辑页预填口径**：
- 角色列对直属员工（无 `site_members` 行 / 无 `site_name`）显示 `商户直属员工`（`merchant_staff`），不再显示「成员」；
- 员工编辑页（`StaffEdit.jsx`）角色初值做域判定：该用户**无网点归属**（无 `site_id`）且历史 `role` 为网点角色（`site_member`/`site_admin`）时回填 `商户直属员工`；正常网点员工保持原值。该修正只影响表单初始值，不回写后端、不改列表返回。
- 编辑页角色项同时展示**全部角色集合**（`describeRoleSet`，来源后端 `roles[]` 多值集合，中文名以 ` · ` 连接、空集合显示 `—`；主角色仍由单值 `Select` 编辑，多选编辑归 `#2580`）。

**#3678 维修师编辑页归属只读与兼任角色**（`frontend-pc/src/pages/StaffEdit.jsx` + `frontend-pc/src/utils/staffForm.js`）：
- 维修师编辑页（`resolveStaffFormMode` = `technician`）的「归属」显示**只读** `直属商户（维修师傅）`（与直属员工一致），不显示/不允许「归属网点」选择，保存不提交 `site_id`；
- 维修师角色区：固定只读「角色 = 维修师傅」+「兼任角色」单选（可清空 = 仅维修师傅；可选项仅 `商户直属员工`（`merchant_staff`）与 `商户管理员`（`merchant_admin`），二者互斥，网点级角色不出现在选项中）；保存提交 `roles` 完整集合（始终保留 `repair_technician`，即 `["repair_technician"]` / `["repair_technician","merchant_staff"]` / `["repair_technician","merchant_admin"]`），不再提交单值 `role`；
- 其它类型编辑页（网点员工 / 直属员工 / 平台角色）主角色仍为既有单值 `Select`；通用多角色多选（`site_members.roles`）仍归 `#2580`。

**#3301 编辑页「组织昵称（本商户）」字段**（`frontend-pc/src/pages/StaffEdit.jsx`）：
- 「姓名」字段保持个人姓名（`users.name`，可写），不回写组织昵称；
- 新增「组织昵称（本商户）」输入（`org_nickname`，≤64）：明示「只影响本商户；留空则显示个人姓名」；留空/空串 = 清除本商户昵称，展示回退个人姓名；
- 回显来源为 `GET /api/admin/staff/:id` 响应字段 `org_nickname`；保存时仅在值发生变化时提交 `org_nickname`（未改动不提交，避免误清空既有昵称）；
- 写入只落 `tenant_user_profiles`，不污染个人姓名/个人昵称，也不影响该用户在其他商户的展示。

#### 网点管理员角色分配

**组件**: `frontend-pc/src/components/SiteMemberManagement.jsx`

网点管理员在人员管理页面通过行内 `Select` 下拉为成员分配角色。下拉选项实时从 `GET /admin/roles` 获取：
- 2 个网点标准角色（网点管理员/网点员工）
- 商户管理员创建的自定义角色（全商户可见）

选择角色后调用 `PUT /sites/:id/members/:user_id`（body `{role}`）实时更新；角色下拉来源 `GET /admin/roles`（过滤 `site_admin`/`site_member`）。**#2849**：网点角色下拉**不再包含** `repair_technician`（维修师傅是商户级角色）；技师由「人员管理 → 创建成员 → 维修师傅」（`user_type=repair_technician`）创建，网点域写入技师一律 `400` + `40002`。

---


---

### 3.11 申诉处理 (AppealManagement)

**路由**: `/appeals`

**权限**: MANAGER

**功能点**:
- 申诉列表
  - 乐器信息（类别、型号）
  - 当前图片
  - 用户、员工信息
  - 员工定损说明
  - 用户申诉理由
  - 租赁过程
- 申诉详情页
  - 完整信息展示
  - 仲裁操作面板
- 仲裁操作
  - 无损坏（取消赔款，直接生成退还事务，乐器在库状态）
  - 调整定损金额
  - 输入仲裁说明
  - 确定（乐器进入维修状态，押金扣除赔款后>0自动生成退还事务）

**状态流转**:
- pending: 待处理（用户申诉提交）
- reviewing: 经理仲裁中
- resolved: 已处理
- canceled: 用户撤销

**交互逻辑**:
- 申诉提交后通知经理
- 仲裁决策需填写完整说明
- 调整金额需合理范围验证
- 处理结果通知双方用户


---

### 3.12 库管工作台 / 员工订单管理 (Staff Order Management)

**移动端路由**: `/staff/orders` → `/staff/orders/:id`
**移动端组件**: `frontend-mobile/src/pages/StaffOrders.jsx`, `frontend-mobile/src/pages/StaffOrderDetail.jsx`

**权限**: `businessRole === 'site_admin' || businessRole === 'site_member'`

**入口**: Profile 页「员工功能」→「订单管理」（权限 `order:read`）

#### 订单列表页 (`/staff/orders`)

**功能点**:
- 顶部搜索栏：手动输入订单号（H5/weapp 共用 Taro Input + 平台 `getInputValue` 的 `onInput`；weapp `confirmType="search"`/`onConfirm`，H5 保留 Enter；提供可见「搜索」按钮）。点击搜索按钮或键盘确认触发列表按订单号头部前缀匹配（`order_prefix`，作用于 `GET /api/warehouse/orders`）过滤，不跳转详情；空输入不触发搜索，清空输入（或空值搜索）恢复当前 Tab/子筛原列表；关键字与状态筛选、触底分页协同（切换 Tab/子筛保留当前关键字，后续页持续携带 `order_prefix` 与状态集合）；输入先 `trim` 并剥离开头可选 `#`（`#5b` 与 `5b` 等价，查询参数不携带 `#`）。搜索栏采用显式内联样式保证两端排版：行 `display:flex; align-items:center; box-sizing:border-box`，输入容器 `flex-grow:1; flex-shrink:1; flex-basis:0%; min-width:0` 可收缩且 `box-sizing:border-box`，输入框 `width:100%; height:40px; box-sizing:border-box`，按钮 `flex-shrink:0; height:40px; 黑色圆角; 左右内边距; 居中` 完整可见可点；扫码按钮（H5 微信浏览器调用 `scanQRCode` 识别二维码）行为不变
- 状态筛选 Tab：分「进行中」「已完成」两个主 Tab；「进行中·全部」包含 reserved/paid/pending_shipment/in_transit/shipped/in_lease/expired/returning/pending_damage_response/damage_appealing/deposit_refunding；「待发货」同时含 paid 与 pending_shipment；「已完成」含「全部」子筛，范围 returned/completed/cancelled/transferred；分页按服务端过滤后的 `total` 触底加载
- 订单卡片：订单号、下单人、乐器 SN、到期日、状态标签
- 点击卡片 → 进入订单详情

#### 订单详情页 (`/staff/orders/:id`)

**数据来源**: `GET /api/orders/:id`

**展示项**:
- 订单编号（大字醒目）
- 当前状态标签
- 乐器信息：图片轮播、SN、类型、级别、商户、网点
- 客户信息：下单人、收货地址
- 租期信息：租期起点、预计天数、预计到期日
- 费用信息（四段式分账展示，按 §2.14a；后端 `fee_detail` 服务端计算，前端只读渲染；金额全部分）：
  - 四段固定顺序：**实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作**；字段来源只读 `fee_detail.paid_block` / `fee_detail.payable_block` / `fee_detail.points_account` / `fee_detail.cash_account` / `fee_detail.payable_account`。
  - **实付部分**：合同租金（含下单日期）→ 各阶梯明细（`第N阶梯 ¥x/天 × D天 = ¥y`，缩进）→ 优惠券抵扣（绿色）→ 押金（amount=0 时「免押金」）→ 各次续费（阶梯明细 + 优惠）→ 合计实付（`paid_block.subtotal`）→ 支付构成（乐币消耗 X 点（面值 ¥Y）/ 现金实付 ¥Z / 预付点按后端字段）。
  - **实际应付部分**：实际租金（阶梯按实际租期 actualDays 截断，Σtiers 与实际租金逐分一致，#1850）→ 优惠券抵扣 → 逾期费（含天数）→ 物流费 → 损坏赔偿（`payable_block.damage_fee.amount`，缺失回退 `payable_account.damage_fee_cents`）→ 实际应付合计（`payable_block.subtotal`，与 `payable_account.payable_total_cents` 逐分一致，不做前端加法）；与实际应付金额相同的「（折后）应付」不重复展示（旧行 superseded）。
  - **分账结算**：乐币明细（使用乐币 / 本单消耗 / 退还乐币，点数 + 面值，点数不带负号）与现金明细（已收现金 + 唯一方向 `net_cash_direction`：应退现金 / 应补缴现金[含其中项] / 无需现金退补）；`net_cash_direction` 为唯一方向来源，毛额 `*_gross_cents` 仅对账/明细，不得作为并存动作下发；旧 `net_block.direction` 净额段与「退款合计」口径 superseded/deprecated，乐币与现金不得混加为单一净额/退款合计。
  - **口径说明**：paid_block 合同段天数 = `rent_days − Σ续费days`（contractDays 反推，#1838/#1837 共用），与段模型同源；`discount_amount` = Σtiers.subtotal − amount（各支付段独立计算）
  - **实际租期口径（#1852）**：ReturnedAt/DeliveredAt 覆盖归还后全部未结算态（returning / pending_damage_response / damage_appealing / deposit_refunding）——租期已定格不回退 end_date；赔偿金额 pending/appealing 态预扣 `damage_amount`（行标注「（等待回应中）/（申诉中）」），deposit_refunding（agreed）用 `DepositDeducted` 裁决值；定损预览与费用明细同一折后口径（优惠码订单实租租金按段模型折后）
- 结算状态（金额明细已并入 fee_detail；此处仅执行状态，按 §2.14a 与 §1.8）：状态徽标（待补缴 / 结算处理中 / 退款失败 / 已退款 / 已完成 / 处理中）；`refund_status` 驱动退款状态（`pending` → 待补缴（`payable_shortfall > 0`）或处理中；`refunding` →「退款处理中」；`failed` →「退款失败」并保留员工重试；`completed` → 有现金退款显示「已退款」、仅退乐币同步完成显示「已完成」、无资金动作显示「无需退款」）；`payable_shortfall > 0` 在任意订单状态（含 `completed`）均展示「需补缴」，员工侧只读「待顾客补缴」且退款按钮不得因待补缴而禁用，顾客侧保留「去补缴」→ 订单支付页（`/payment?type=payment_shortfall&id=:order_id`）；顾客补缴后员工侧提示「顾客已补缴 ¥X」（取 `cash_account.cash_shortfall_cents`，取消/过户订单不误显）；`deposit_refunding` 状态标签统一为「结算处理中」
- 退款区（#3584，旧口径 superseded）：旧「退款合计」/`settlement.total_refund` 驱动口径已废弃（superseded），改按 §2.14a 分账结算与渠道分组展示；收支记录逐条渲染 `payment_records` / `refund_records`，退款记录按固定顺序「现金退款」→「乐币退还」→「其他」分组（仅渲染存在分组），`method` 映射：`wechat_pay` →「现金退款（微信）」、`gift_points` →「乐币退还」、`cash_withdrawal` →「现金退款」、`prepaid` →「预付点」、空/未知 →「退款」；H5/weapp 共用 `utils/refundDisplay.js` 的 `formatRefundMethodLabel`；禁止「退款 · 微信」混合行与跨账户「退款合计」
- 订单日志：时间线视图（下单 → 付款 → 发货 → 租赁中 → 归还 → 结算确认）

**状态按钮**:

| 状态 | 按钮 | 目标 | 权限 |
|------|------|------|------|
| `reserved` | 无 | 等待用户支付 | — |
| `paid` / `pending_shipment` | 发货 | /staff/shipping | order:update |
| `in_transit` | 接收并转发 | /staff/shipping | order:update |
| `shipped` | 代收货 | `/staff/deliver?order_id=:order_id&instrument=:instrument_id` | order:update |
| `in_lease` | 无 | 租赁中 | — |
| `expired` | 无 | 租约已超期 ⚠️ | — |
| `returning` | 接收 | `/staff/receiving?order_id=:order_id` | inventory:manage |
| `returned` / `completed` | 无 | 该订单已完成 | — |
| `cancelled` | 无 | 该订单已取消 | — |
| `transferred` | 无 | 已过户 | — |

> 员工代收货（`shipped`）：点击「代收货」进入 `/staff/deliver?order_id=:order_id&instrument=:instrument_id`（`StaffDeliverConfirm.jsx`，H5 薄壳 `pages/staff-deliver-confirm/index.tsx` + weapp 薄壳 `pages-weapp/staff-deliver-confirm/index.tsx`），页面必须拍照留档并提交 `PUT /api/warehouse/orders/:id/delivery`（`{ delivered_at, photos }`），以实际到货时间起租；不得调用归还验收 `PUT /api/warehouse/orders/:id/return-inspect`。归还接收（`returning`）仍走 `/staff/receiving` → `StaffReceiveConfirm.jsx`。

> 员工退款（#3619 / #3710 / #3711）：员工在订单详情 `deposit_refunding` 状态点击「退款」且 `POST /api/orders/:id/refund` 返回 20000 后，页面 toast「退款已提交，处理中」并重新 `GET /api/orders/:id`；此时订单仍 `deposit_refunding`（「结算处理中」）、`settlement.refund_status=refunding`（「退款处理中」），退款按钮显示处理中并禁用，**不得本地强制 `completed`**；待 `REFUND.SUCCESS` 回调后刷新为「该订单已完成」/「已退款」，退款按钮消失；`failed` 状态保留可点击「重试退款」。退款按钮仅在退款处理中/加载态禁用，**不得因 `payable_shortfall > 0` 而禁用**。**不跳转顾客支付页** `/payment?type=refund`（员工访问支付页仅见 §2.14 的「员工账户不支持支付」阻断视图）。H5 与 weapp 同口径。
>
> 续租页（H5/weapp，`Renewal.jsx`）：`POST /api/orders/:id/renewal/calculate` 返回 `has_pending_obligations=true` 时显示非阻断提示「存在待补缴或逾期未归还义务，建议先处理；不影响续租」，仍允许提交续租。

#### 发货界面 (`/staff/shipping`)

**组件**: `frontend-mobile/src/pages/ShippingInterface.jsx`

**权限**: `businessRole === 'site_admin' || businessRole === 'site_member'`

**入口**:
1. **扫码模式**（无参数）：Profile 页「员工功能」→「发货」→ 显示扫码 + 乐器 SN 输入面板
2. **订单模式**（有参数）：订单详情页点击「发货」按钮，附带 `?order=XXX` 参数，跳过扫码直接加载

**扫码面板**:
- 扫码按钮（调用 `scanQRCode` 平台 API，支持 QR + Barcode）
- 手动乐器 SN 输入框 + 查询按钮
- 提交后调用 `GET /api/orders/by-instrument-sn?sn={code}`
- 未找到乐器 → 显示"未找到该乐器的待发货订单"
- 订单状态非 `paid`/`pending_shipment` → 显示"该订单当前不可发货"
- 找到且状态正确 → 隐藏扫码面板，加载订单数据

**信息面板（订单加载后，卡片布局）**:
1. **乐器信息**: SN、类型、级别、展示图片（缩略图）、商户名、网点名
2. **网点信息**: 商户、网点名、地址、电话（通过 `GET /api/common/sites/:id` 获取）
3. **订单信息**: 订单号、创建时间、创建人、**收件地址**（字段名为 `delivery_address`，即目标用户地址；**不设独立"收货人信息"面板**，避免地址重复展示）

**物流信息表单**:
- 承运公司 + 快递单号（必填）

**拍照存档（强制）**:
- 标题红字标记「必填，至少 1 张」
- 最多 10 张
- 未拍照时提交按钮文案为"请先拍照存档"，且按钮不可点击
- 提交时上传至 `PUT /api/upload`, 打捆至 `PUT /api/warehouse/orders/:id/shipping`

**状态按钮**: 见上方状态按钮表格（`paid`/`pending_shipment` → 发货）

**交互逻辑**:
- 扫码使用 `platform.scanQRCode()`（跨端适配：浏览器使用 BarcodeDetector API，小程序使用 Taro.scanCode）
- 订单信息实时加载，拍照后即可提交
- 发货成功后跳转至 `/staff/orders`

#### 收货界面 (`/staff/receiving`)

**功能点**:
- 扫码/手动输入订单号 → 搜索 → 进入订单详情
- 订单详情中 `returning` 状态点击「收货」→ 进入收货验收流程

**状态流转（订单维度）**:
- `reserved` → `paid`（支付完成）
- `paid` → `pending_shipment` → `in_transit` → `shipped`（发货流程）
- `shipped` → `in_lease`（用户签收）
- `in_lease` → `returning`（用户发起归还）
- `returning` → `returned`（验收通过）
- `returning` → `completed`（验收通过或维修完成关闭）
- `in_lease` → `expired`（租约超期）
- `expired` → `returning`（用户归还）
- `reserved` → `cancelled`（10分钟超时或用户取消）
- `paid` / `pending_shipment` / `in_transit` → `cancelled`（用户取消）
- `in_lease` → `transferred`（租转售完成）

**交互逻辑**:
- 扫码使用移动端相机 + BarcodeDetector API
- 订单详情实时渲染，状态变更后自动刷新
- 发货/收货需填写完整物流信息

**追缴费用区块（#1801，替换原「定损评估」区块）**:
- 4 个输入框（无「无损坏/有损坏」toggle）：
  1. **逾期未缴租金（元）** — 数字输入，默认 0.00
  2. **追加物流费（元）** — 数字输入，默认 0.00
  3. **损坏维修赔偿（元）** — 数字输入，默认 0.00；**=0 表示无损坏**，>0 进入定损确认流程（pending_damage_response）
  4. **备注说明** — 文字输入，选填
- 有无损坏由「损坏维修赔偿」金额自动判断，员工无需选择
- 提交按钮 disabled 条件：照片未上传（无 toggle 前置条件）

#### PC 库管工作台（`/warehouse`）收货 / 验收拍照存档（#3267 / #3566 / #3820）

**组件**: `frontend-pc/src/pages/WarehouseManagement.jsx` + `frontend-pc/src/components/OrderAcceptanceModal.jsx`
**校验/载荷**: `frontend-pc/src/utils/warehouseAcceptance.js`（纯函数，唯一判定）

- **照片必填 ≥1 张**：未选照片时提交按钮禁用，并显示「请先至少上传 1 张照片」；上限 10 张（与移动端一致）。
- **提交链路**：先逐张 `POST /api/upload` 取 `data.url`，再把 URL 列表随 `PUT /api/warehouse/orders/:id/delivery`（确认收货）或 `PUT /api/warehouse/orders/:id/return-inspect`（归还验收）提交；任一张上传失败则不发送业务请求。
- **照片采集**：PC 用原生文件选择器（`<input type="file" accept="image/*" multiple>`）拍照/选文件，不再使用 `getUserMedia` + `ImageCapture`（非标准 API，桌面常无摄像头）。
- **归还验收动作（#3566）**：`returning` 列表行与扫码验收弹窗的动作按钮为 `无损坏`（主按钮，`damage_amount=0`）与 `有损坏`（危险按钮，`damage_amount>0`）；不再使用动作文案 `通过` / `拒绝`。`#3820` 起这两个按钮作为同一 `OrderAcceptanceModal` 的初始选择快捷入口，打开后在弹窗内可继续切换。
- **归还验收-有损坏**：必须填写「赔偿金额」（`damage_amount > 0`，最多两位小数），否则无法提交——只传 `condition=damaged` 会被服务端按 `damage_amount=0` 改写为 `good`（订单完成 + 自动退款）。「损坏描述」选填，随 `notes` 提交。
- **统一验收弹窗与数字金额输入（#3820）**：`mode=inspect` 弹窗标题统一为 `归还验收 · 订单号`，不再按分支区分标题；弹窗内 `acceptance-decision-toggle`（`无损坏` / `有损坏` 单选）切换字段与主按钮 `确认验收通过` / `提交定损`（取消均为 `取消`）。赔偿金额使用 antd `InputNumber` 数字输入（`acceptance-damage-amount`），只接受大于 0 且最多两位小数的合法金额；拒绝汉字/字母/负数等非数字输入（即时剥离/拦截），空/0/超精度即时显示 `acceptance-damage-error` 并禁用提交；无损坏分支不校验/不提交金额（`damage_amount` 固定 0）。
- **成功提示（#3566）**：无损坏（无短款）→ `验收通过，结算退款已自动发起`；无损坏（有短款）→ `已发起结算，待顾客补缴 ¥…，补缴完成后订单自动完成`；有损坏 → `已提交定损，等待顾客确认`；确认收货 → `收货确认成功`。
- **失败文案**：后端中文 `message` 原样显示在对话框内的错误 Alert（如「参数不合法：照片不能为空」），不再折叠成「确认失败」「操作失败」。
- **按钮文案**：`确认收货` / `无损坏` / `有损坏` / `确认验收通过` / `提交定损`；进行中统一 `处理中...`；取消不发请求。
- **行内操作序列号（#3567）**：
  - 列表行「无损坏/有损坏」（归还验收）优先使用行内 `instrument_sn`（去首尾空格）自动填充，不再强制手输；仅当行内缺少序列号（空/纯空白）时才 `prompt('请输入乐器序列号:')` 提示输入补充（`return-inspect` 契约要求 `instrument_sn`）；取消或空白输入不打开弹窗、不发请求。
  - 「确认收货」（delivery）不要求也不发送乐器序列号（接口仅 `delivered_at` + `photos`，见 `docs/spec/api/api.md` §6.15），点击后直接打开拍照/确认弹窗。
  - 验收/收货弹窗顶部只读展示「订单号」与「乐器序列号」（trim，缺省 `-`）供提交前核对，不提供可编辑 SN 控件；delivery 仅展示行上 SN，不参与请求。
  - 扫码验收路径显式传入 `instrument_sn`（缺失时按钮禁用）行为保持不变。

---


---

### 3.13 PC 乐器详情页 (`/instruments/detail/:id`)

**组件**: `frontend-pc/src/pages/admin/instrument/Detail.jsx`

**布局**: Tab 分页（3 个 Tab）

**Tab 1 — 基本信息**:
- 左侧: 乐器信息 (SN/分类/级别/状态/评分/创建时间/描述)
- 右侧: 价格配置（分段租金表 + 底价/押金/物流费/逾期费）+ 当前租赁信息
  - **#2315**：逾期费展示/编辑读取 `pricing-v2.overdue_daily_fee`（分→元）；旧 `instrument.pricing.overdue_daily_fee` 仅作 fallback。

**Tab 2 — 多媒体**:
- 左侧: 展示图像（当前展示图 + 上传/替换按钮，单幅，宽度≤1920px）+ 视频（显示/删除）
- 右侧: 操作记录图像（按 batch_type 分组的操作阶段图像列表，可设为展示或删除）

**Tab 3 — 日志**:
- 按租借会话分组（每笔订单为一个会话）
- 每个会话内按时间排序显示操作事件（发货/接收/归还/定损等）
- 每事件显示：事件名称、时间、操作人、关联图像（≤3 张缩略图）


---

### 3.14 PC 逾期告警视图 (`/overdue-alerts`)

**组件**: `frontend-pc/src/pages/OverdueAlerts.jsx`

**路由注册**: `frontend-pc/src/App.jsx` — 库存监控子菜单

**权限**: `instrument:read`

**功能**:
- 表格展示 failed/partial 状态的逾期扣款记录
- 列：乐器、用户(手机)、扣款日期、逾期金额、已扣预付、欠款余额(红色)、状态、失败原因、创建时间
- 状态筛选器（全部/扣款失败/部分扣款）
- 分页


---

### 3.15 PC 会员级别管理 (`/system/membership-levels`)

**组件**: `frontend-pc/src/pages/System/MembershipLevelsPage.jsx`

**路由注册**: `frontend-pc/src/App.jsx` — 系统管理子菜单

**权限**: `membership:manage`

**功能**:
- 表格展示所有会员级别（id、名称、折扣率、升级消费门槛、排序）
- 新建/编辑/删除会员级别
- 表单：级别名称、折扣率、最低消费金额、排序号


---

### 3.16 PC 返点配置 (`/system/rebate-config`)

> ⚠️ **已废弃**：本节保留编号作占位，功能已由替代页面承担。


> ⚠️ **已废弃（#1899 方案 A）**：页面/菜单/路由与后端接口已移除（表数据保留）；返点统一到「乐币规则」。


**组件**: `frontend-pc/src/pages/System/RebateConfigPage.jsx`

**路由注册**: `frontend-pc/src/App.jsx` — 系统管理子菜单

**权限**: `rebate:manage`

**功能**:
- 按会员级别设置租金→点数返还比例
- 表格：级别名称 + 返点比例输入框
- 保存按钮


---

### 3.17 PC 折扣政策管理 (`/system/promo-plans` / `/merchant/promo-plans`)

> ⚠️ **已废弃**：本节保留编号作占位，功能已由替代页面承担。


> ⚠️ **已废弃（#1899 方案 A）**：页面/菜单/路由与后端接口已移除（表数据保留）；返点统一到「乐币规则」。


**组件**: `frontend-pc/src/pages/System/PromoPlanManagePage.jsx`（两个 scope 共用同一组件）

**路由注册**: `frontend-pc/src/App.jsx` — 系统管理 + 组织管理子菜单

**权限**: `promo:manage`

**功能**:
- 列表展示折扣政策（名称、类型、启用状态）
- 新建/编辑/删除
- 政策详情管理：按会员级别设折扣率
- scope 切换：sys_admin 见系统级，merchant_admin 见商户级


---

### 3.18 PC 定价策略配置 (`/pricing/config`)

**组件**: `frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx`

**路由**: 经营策略 → 定价策略

**权限**: `instrument:price_config`

**功能**:
- 阶梯定价表：天数上限 + 折扣率（%），支持添加/删除阶梯
- 押金模式选择：按原价比列（百分比滑块） / 自定义金额
- 保存后**立即影响本商户在售乐器的展示价**（列表与详情读时按当前配置重算；不逐件改写乐器行，已创建订单价格冻结）
- 页面顶部提示文案（#3181）：「保存后立即影响本商户在售乐器的展示价（列表与详情同源，按当前配置实时重算），无需逐件修改乐器价格；已创建订单的价格按创建时的快照冻结，不受本次配置改动影响。」
- 阶梯价格预览（假设基准日租 ¥100）

> **列表与详情同源（#3181）**：首页卡片展示价 = 详情页档位表最低档（服务端同一读时计算链），商户配置改动对两者同时生效；`instruments.pricing` 存量快照不参与展示。定价策略页提示必须保留「在售 / 立即影响 / 已创建订单」三要素，避免管理员误以为需要逐件改价或担心影响既有订单。


---

### 3.19 PC 租金设定 (`/inventory/rent-setting`)

**组件**: `frontend-pc/src/pages/*/inventory/*`（库存监控组）

**路由**: 经营策略 → 租金设定

**权限**: `instrument:price`

**功能**:
- 乐器列表展示（识别码、分类、网点、级别、日租金、押金、物流费、逾期日费）
- 筛选：品牌、型号、类别、级别、网点
  - **#2316**：品牌/型号为文本包含匹配（后端 `instrument_properties` 的 `品牌`/`型号`，ILIKE）；类别/级别为下拉选择真实 ID（`/categories`、`/instruments/levels`）。
- 在线编辑各字段，保存后批量更新（`PUT /api/inventory/rent-setting/batch`）
- **保存结果逐条可见（#3183）**：存在失败条目时提示「已修改 N 个，失败 M 个（reason×k）」，**不得**显示纯成功提示；失败行保持可编辑以便重试。两处保存（编辑定价 / 批量设价）统一走 `frontend-pc/src/utils/batchPricing.js` 的 `batchPricingFeedback`，禁止页面自写 `failed[]` 解析或文案拼接。


---

### 3.20 中转中心 (`/transit-center`)（#1938）

> 平台级「中转网点 + 中转路由 + 成员管理」管理页。**权限门 `sysPermBits:[5]`**（后端 `RequireSysPerm(SysPermTenantView)`）；菜单「中转中心」（交易管理）；面包屑「交易管理 / 中转中心」；**仅 PC**。

**页面结构**
1. 卡片「中转网点（平台直辖）」：表格 + 右上「创建中转网点」
2. 卡片「中转路由（受控网点 ↔ 中转网点）」：表格 + 右上「新增路由」
3. 「成员管理」弹窗（`Modal width=720`，标题「成员管理 — {网点名}」，**复用 `frontend-pc/src/components/SiteMemberManagement.jsx`**）

**中转网点表格**
- 列：名称 | 类型（Tag「中转网点」）| 地址 | 电话 | 路由引用（Tag「N 条」）| 成员 | 状态（启用/停用）
- 行操作：编辑（Modal 回填）| 成员（打开成员管理弹窗）| 停用（仅 `status==='active'` 显示，**Popconfirm 二次确认**；被路由引用时后端 400 拒绝，透出文案）
- 创建/编辑 Modal（`layout="vertical"`）：名称* | 地址*（物流面单用）| 电话* | 联系人（选填）；地址/电话后端亦校验非空
- **建组织失败提示（#2598）**：上游配置/权限类（IAM 400/403/404，或服务端代发请求被上游拒绝）→ 「身份服务配置异常，请联系平台管理员处理」（`500/50015`，**不可重试**，不出现「请稍后再试」）；网络/超时/5xx → `502/50200` +「中转网点组织创建失败，请稍后再试」；同名组织 → `409/40900` +「同名组织已存在，请更换名称后重试」

**中转路由表格**
- 列：受控网点 | 中转网点（按 `sites` 名称渲染，缺则截断 id）| 默认（Tag）| 优先级 | 操作（删除，**Popconfirm 二次确认**）
- 新增路由 Modal：受控网点（下拉，来源 `GET /admin/controlled-sites`）| 中转网点（下拉，来源 `GET /admin/transit-sites`）| 设为默认（Select 是/否，默认「否」）
- 端点：`GET/POST/DELETE /transit-routes`（`RequireSysPerm(SysPermTenantView)`）

**失败提示（#2597）**
- 创建/编辑/停用/新增路由/删除路由的失败**一律**走 `resolveErrorMessage` 唯一出口（#2497 口径：5xx 中文内部诊断不透传，业务码走 `code_map`）；页面**禁止**直出 `r.message` / `e.message`，且 5xx 抛出的 `ApiError` 必须被 `try/catch` 接住（否则用户看不到任何提示）。
- 配置类错误（命名空间主组织数 ≠ 1）显示「命名空间主组织配置异常（应为 1 个），请联系平台管理员处理」（码 `50014`，不可重试）；瞬时类（IAM 不可达）只给「稍后再试」。
- 编辑分支必须判 `r.code !== 20000`：404/409 由客户端返回对象（不抛），不判码会把失败误报为「已更新」。

**成员管理区（复用的 `SiteMemberManagement`）**
- 组件注入：`membersBase="/admin/transit-sites"`、`roles=[{code:'site_admin',name:'中转网点管理员'},{code:'site_member',name:'中转网点员工'}]`（**静态两类，不走 `/admin/roles`**——该端点权限门为 `SysPermPermissionCreate`，与中转中心 bit5 不同）、`onRefresh`
- 端点契约：
  - `GET  /admin/transit-sites/:id/members` → `data.list[{user_id,user_name,user_email,role,created_at}]`（JOIN users enrich）
  - `POST /admin/transit-sites/:id/members` → `{user_id(+role) | user_ids:[{user_id,role}] | new_users:[{username,name,email,phone,role}], skip_activation}` → `data{directly_added[], bind_errors?, initial_passwords?, role_errors?}`
  - `PUT  /admin/transit-sites/:id/members/:user_id`（body `{role}`）
  - `DELETE /admin/transit-sites/:id/members/:user_id`（按 `site_id` + `user_id` 归属校验，跨站 404）
- 列表列：姓名 | 邮箱 | 角色（**行内 Select 即时更新**）| 加入时间 | 操作（移除，**Popconfirm**）；搜索框「搜索姓名或邮箱」（前端过滤）；空态「暂无成员」；加载态 Table `loading`
- 添加成员 Modal（宽 520）：
  - **新建用户**：用户名* / 姓名* / 邮箱（选填）/ 手机*；`username`/`email`/`phone` 失焦调 `GET /users/check?<field>=`，命中即标红「已注册」并提供「改为绑定现有用户」；**#3809**：命中已注册账号后「确认添加」必须禁用且提交守卫拒绝 `new_users` 请求，须先切「绑定现有用户」再提交（不支持按新用户创建）；角色下拉（静态两类，默认 `site_member`）；**密码设置**（共享组件 `PasswordSettingFields`）：`自动生成`（后端生成 12 位随机密码，创建后仅展示一次）/ `手动设置`（前端校验强度）+ 复选「首次登录需修改密码」（`force_password_change`）
    - 邮箱只作通知通道：`自动生成` + 填了邮箱同样**直接激活**并回显一次性密码（#2788；旧「有邮箱即邀请」已废止）
    - 密码与邮箱**二者至少填一项**，否则后端 `40001`（邀请无投递通道）
  - **绑定现有用户**：展示只读用户名/姓名/邮箱/手机 + 角色下拉；提交 `user_ids`
  - 提交后续：成功（20000/20100）关闭 + 重置 + 刷新列表 + `onRefresh`；`deferred_roles`（pending 账号角色顺延，`reason=pending_activation`）**不产生失败告警**，仅提示「已添加，激活后自动分配权限」；真实 `role_errors` → `message.warning`；`bind_errors` → 显示错误并刷新；`initial_passwords` → `Modal.success` **一次性**展示（`copyable`）；`40901` 冲突按「同商户不同网点 → 确认后加入 / 已是本网点 → 提示 / 与商户无关 → 提示联系商户管理员」处理
    - `deferred_roles` **只可能出现在「绑定既有 pending 账号」路径**（提交 `user_ids`）；新建用户路径走密码模式（`auto_generate` / 手填密码）恒直接激活、IAM bind 不排队，不会产生顺延提示（#2801 D4：该分支加提示即不可达代码）
    - 商户成员管理（`MerchantMemberManagement.jsx`，`POST /admin/merchants/:id/members`）同规则：`deferred_roles` 只提示不顺延、`role_errors` 仍为 `message.warning`（#2801）
- 角色仅 `site_admin`/`site_member`；**IAM 同步**（bind 先行，失败不写本地缓存）；错误一律 `message.error` 透出（禁止静默）
- **#2052 创建员工（`StaffManagement.jsx`）**：弹窗默认显示**创建表单**（`createTab='create'`，搜索为次 Tab）；表单提交若 `GET /users/check` 命中既有账户 → **不再弹冲突选择框**，改为 `POST /sites/:id/invites/send` 发送**加入邀请通知** → `Modal.info` 提示「已发送邀请，请其在『系统消息』接受/拒绝」
- **#2052 消息页**：`staff_invite` 通知卡片渲染**接受 / 拒绝**按钮（`POST /user/invitations/:id/accept|reject`），点击卡片本身不跳转

**权限/角色**
- 页面与全部端点：平台管理员（`sys_perm bit5`）
- 成员角色：中转网点管理员（`site_admin`）/ 中转网点员工（`site_member`），与网点成员角色代码同构但**不承接维修师傅等细分角色**

---


---

### 3.21 乐币规则（`/system/gift-policies`，菜单原「赠点策略」）（#1939 / #1945）

> 菜单/面包屑名称：**乐币规则**（原「赠点策略」，#1945 合并）。
> 全局参数卡片（`GET/PUT /admin/point-settings`，`rebate:manage`）：抵扣上限 `pay_ratio_max`（0~1.0，默认 1.0）| 乐币有效期 `point_batch_validity_months`（1~120 月，默认 24）| 到期提醒提前量 `point_expiry_reminder_days`（0~365 天，默认 30）；保存后即时生效。
> 表格列：会员级别 | 抵扣比例（`pay_ratio`，手册值 100%）| 裂变比例（`referral_ratio`，乐手 2%/首席 5%/演奏家 8%）| 邀请奖（`referral_reg_points`，默认 10）| 状态 | 操作
> 编辑 Modal：pay_ratio（0 ~ `pay_ratio_max`，手册值=全额抵扣）、referral_ratio（0~1.0）、referral_reg_points（0~100000）+ 启用开关；~~退款返点比例~~（`refund_ratio` 字段废弃，已移除）
> 保存失败必须 `message.error` 透出（`level_id=0` 兜底行可编辑）


---

### 3.22 订单对象页展示规范

**背景**: 所有涉及订单的对象页应统一展示乐器信息和订单信息，确保用户体验一致。

**规则**:
- **乐器信息**：缩略图、SN、类别、所属商户、所属网点，可点击跳转乐器详情页 (`/instrument/:id`)
- **订单信息**：下单人、地址、起止日期、状态

**统一模板**:
```jsx
{instrument && (
  <div className="cursor-pointer" onClick={() => navigate(`/instrument/${instrument.id}`)}>
    <h3>乐器信息</h3>
    <div className="flex gap-3">
      <img src={images[0] || PLACEHOLDER_IMAGE} className="w-16 h-16 object-cover rounded" />
      <div>
        <p className="font-mono">SN: {instrument.sn}</p>
        <p className="text-xs text-gray-500">{instrument.category_name}</p>
        {instrument.tenant_name && <p className="text-xs text-gray-400">{instrument.tenant_name}</p>}
        {instrument.site_name && <p className="text-xs text-gray-400">网点: {instrument.site_name}</p>}
      </div>
    </div>
  </div>
)}
```

**适用页面**:
| 页面 | 完成状态 |
|------|---------|
| StaffOrderDetail | 新增乐器信息卡片 + 跳转 |
| OrderDetail（顾客） | 已有卡片，新增跳转 |
| ReceiveConfirm | 已有卡片，新增商户名 + 跳转 |
| ReturnConfirm | 已有卡片，新增跳转 |
| StaffDeliverConfirm | 已有乐器信息卡片 + 跳转（员工代收货） |
| StaffReceiveConfirm | 已有卡片，新增商户名 + 跳转 |
| ShippingInterface | 已有卡片，新增商户/网点 + 跳转 |
| ReceivingInterface | 已有卡片，新增商户/网点 + 跳转 |

---


---

### 3.23 PC/移动端个人中心会员级别展示

**组件**: `frontend-pc/src/pages/UserProfile.jsx` + `frontend-mobile/src/pages/Profile.jsx`

**功能**:
- 展示当前用户会员级别名称
- 展示累计消费总额（total_spending）
- 显示下一级别的消费缺口
- 移动端「我的」（`Profile.jsx` / `pages-weapp/Profile.jsx`）仅顾客上下文展示会员等级行；员工/商户/网点登录点不显示（#2117 / #3791）；PC `UserProfile.jsx` 保持既有展示


---

### 3.24 本地化规范 (Localization Rule)

**生效范围**: PC 管理端 (`frontend-pc`) + 微信小程序端 (`frontend-mobile`) + 后端返回的错误信息

**原则**: 本项目面向国内市场，所有面向用户的可见文本必须使用中文。

**具体要求**:

| 类别 | 必须中文 | 可保留英文 |
|------|---------|-----------|
| 页面标题/章节标题 | ✅ | — |
| 按钮/链接文本 | ✅ | — |
| 表单标签/占位符 | ✅ | — |
| 表格列名 | ✅ | — |
| Toast/Alert 提示 | ✅ | — |
| 空状态/加载状态提示 | ✅ | — |
| 图表标签/图例 | ✅ | — |
| 后端错误信息 message | ✅ | — |
| 代码变量名/函数名/属性名 | — | ✅ |
| URL 路径/路由参数 | — | ✅ |
| 日志输出 (console.log) | — | ✅ |
| 状态枚举值 (如 stock_status) | — | ✅ |

**注意**: 状态枚举值在底层使用英文（如 `"pending"`, `"rented"`），但在渲染时必须映射为中文显示（如 `"待支付"`, `"在租"`）。

---


---

### 3.25 维修服务页组（weapp + PC 后台）（#1942）

> 完整流程见 `docs/cases/repair-service.md`（RS-01~RS-10）。页面组：
> - 用户（weapp）：创建维修单（描述/照片，提交后展示 **6 位唯一编码** 并提示写物流单）| 选维修师（维修师列表）| 报价接受/支付（虚拟商品）| 寄出填单 | 加价响应 | 评价（评分/留言/拍照）
> - **#3622/#3662/#3718/#3720 加价类型与金额拆分（用户响应卡）**：`adjust_pending` 响应卡展示加价类型（`必选加价` / `可选增项`）、加价说明、金额/必选已产生检测/前置工时费与拒绝后果；拆分加价记录展示 `加价后工时费`、`加价后物料费`、`加价后物流费`（无 `adjust_logistics_cents` 沿用 `quote_logistics_cents`）、`新总价（不含物流费）`（= `adjusted_quote_cents`）与 `加价后合计（含物流费）`（= `新总价（不含物流费）` + 有效物流费；历史记录保留 `新修理费总价` 并展示双合计），补差按 `全量新总价（含有效物流费）− 原报价全量合计（工时费 + 物料费 + 物流费预估）`（未传新物流字段等价 `新总价 −（原修理费 + 原物料费）`）；接受按钮两类通用「继续修理并补差价 ¥X」；拒绝按钮按类型：可选增项「不继续增项，继续原报价维修」（继续基础维修），必选加价「拒绝加价，终止维修并安排发回」（结算扣除已产生工时费）。详情费用明细展示加价类型与说明，拆分行展示 `加价后工时费`/`加价后物料费`/`加价后物流费`，历史行保留 `加价后修理费`，必选拒绝展示已产生检测/前置工时费（可选拒绝不展示该行）
> - **#2096 标准支付页**：accept → 跳支付确认页（`type=repair_service` 明细分项渲染 + 优惠码 waive/percent）→ 拉起微信支付；结算 actual 扣除已支付 coupon_discount（折扣不被吞）
- **#3728 维修师联系信息**：工作台待报价卡片展开「填写报价」时在既有 `返程地址` 行旁展示 `顾客手机号`（取列表行 `customer_phone`，trim 空 → `未提供`）；`RepairServiceDetail` 在 `isStaffView` 全状态展示「顾客联系信息」卡（`返程地址` 复用基础卡 fallback 顺序 `return_address` → `customer.address` → `未填写` + `顾客手机号` 取 `detail.customer.phone` trim 空 → `未提供`），顾客视角不渲染；PC `MerchantRepairList` 服务单详情 Modal 在既有 `返程地址` 行旁补 `顾客手机号`（`detail.customer.phone` trim 空 → `未提供`）；H5/weapp 共用 `.jsx`，仅 Taro 组件无原生 HTML；文案统一「返程地址」「顾客手机号」。
- **#3727 服务线术语统一与地址展示**：详情页费用明细/寄回面板标签统一为 `物流费/上门费预估`、`物流费/上门费校正`、`物流费/上门费补缴`、`物流费/上门费（元）`；基础信息卡始终展示 `返程地址`，值顺序 = `repair.return_address` 快照 → 历史老单 fallback `detail.customer.address` → `未填写`；员工 `done_repair` 发回面板收件信息改用 `return_address` 快照（历史 fallback `detail.customer.address`）；移动端员工/维修师详情、维修师工作台待报价卡片与 PC `MerchantRepairList` 服务单详情 Modal 同步展示 `返程地址`（同 fallback/`未填写`）；分段物流费（`分段物流费登记` / `分段物流费（实填）` / `第 N 段物流费`）与寄递提示标签（`物流公司`/`物流单号`/`物流信息`/`寄出物流`/`发回物流`）保持不变。
- **#3718 报价合计口径**：初始报价统一展示 `修理费` / `物料费` / `物流费/上门费预估` 及两个合计行：`报价合计（不含物流费）` = `quote_repair_cents + quote_material_cents`、`报价合计（含物流费）` = 前者 + `quote_logistics_cents`（空值按 0）；加价后统一展示 `新总价（不含物流费）`（拆分加价 = `adjusted_quote_cents`，历史加价 = `adjusted_quote_cents + quote_material_cents`，拆分记录保留 `加价后工时费`/`加价后物料费`，历史记录保留 `加价后修理费`/`新修理费总价`）与 `加价后合计（含物流费）` = `新总价（不含物流费）` + 有效物流费（`adjust_logistics_cents ?? quote_logistics_cents`，空值按 0）；PC 服务单列表列头改为 `报价合计（含物流费）`（值为 `quote_total_cents = quote_repair_cents + quote_material_cents + quote_logistics_cents`），PC 详情 Modal 补 `物料费` 并与移动端详情同标签/同口径；初始报价物流费按 `quote_logistics_cents` 预估口径，加价后按有效物流费口径，实际分段物流费另以物流费/上门费校正展示。
> - **#2093 拒绝报价**：报价卡双按钮（接受报价并支付 / 拒绝报价）；拒绝弹层 = 理由单选（太贵了 / 已找别人修了 / 问题已解决 / 其他）+ 备注（可选 ≤200）→ 终态「已取消」
> - **#3697/#3721 维修服务详情再次显示刷新**：详情页通过 platform `useDidShow` 在首次挂载及每次再次显示（weapp `onShow`；H5 `visibilitychange` 可见 / `pageshow(persisted)`）重新拉取 `GET /api/user/repair-services/:id`；初次挂载显示加载态且仅 1 次 GET；再次显示为后台静默刷新，不置整页 loading、不卸载页面/表单、保留未提交输入（加价/报价/拒绝备注/评价草稿）；刷新期间禁用陈旧报价操作（接受报价并支付 / 拒绝报价 / 确认拒绝报价），刷新返回后按最新状态渲染（接受报价后显示 `去支付`，不再显示 `拒绝报价`）；直接拒绝待处理报价流程不变。
> - 维修师（weapp 工作台，#2084 共享组件 `TechRepairSections`：MyRepairs 维修服务 Tab 内联 + 独立页 `/tech-repair-workbench` 复用；**#2148 状态网格看板：顶部 flex-wrap 六 chip（含计数）——待报价 / 已报价·待付款（#2088）/ 已寄出·待收货（#2116）/ 维修中 / 待发回（#2091）/ 已完成；#3679 初始分组：有 `?group=` 时按白名单（pending_quote / pending_payment / shipping / working / pending_return / done）选中指定初始组，无/非法时默认首个非空组；用户点选后不再自动切换；下方仅渲染选中组列表**）：报价（修理费+料钱+物流费预估，受控模式预估 3 段；料钱 #2085）| 加价表单（共享 `RepairServiceAdjustForm`：**类型单选「必选加价/可选增项」**、加价说明必填 ≤200 字、**拆分金额输入「新工时费（全量，含原价）」「新物料费（全量，含原价，可空）」「新物流费（全量，含原预估）」（placeholder `全量，如 250` / `全量，如 30` / `全量，如 50`，物流费预填 `quote_logistics_cents`（两位小数，缺省 0.00）、≥0 数字校验失败提示 `请填写正确的物流费`）+ 顶部基准 `原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W` + 实时只读「新总价（全量，含物流）」与「本次增加」**、**必选时显示并校验「已产生检测/前置工时费」**（>0 且 ≤ 新总价）、可选时提示不接受仍继续基础维修；全量新总价低于基准时红字 `新总价不能低于原报价合计（¥W）` 并禁用提交；单项低于原报价/预估提示 `工时费低于原报价 ¥X`/`物料费低于原报价 ¥Y`/`物流费低于原报价 ¥Z` 但不拦截；拆分请求提交 `adjust_labor_cents`/`adjust_material_cents`/`adjust_logistics_cents`/`new_quote_cents`；初始报价物料费与物流费计入原总价并参与拆分补差基数；**#3719 预填与数字输入**：打开加价表单时预填当前原报价工时费/物料费（如 200/30；零值可留空）与物流费（如 50.00），首屏即显示 `新总价（全量）` 等于原报价全量合计（含物流费）、`本次增加 +¥0.00`，不展示低于基准红字；金额输入为数字输入（H5 `type=number` + `min=0` + `step=0.01`，weapp `type=digit`），用户修改后低于基准仍显示 `新总价不能低于原报价合计（¥W）` 并禁用提交；单项低于原报价提示与已接受过加价隐藏入口保持不变；后端 40002 仍为权威）| 完成修理。**#3622 工作台入口**：`repairing` 卡片提供「发起加价/收起」切换展开共享表单；已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后隐藏「发起加价」并显示「已接受过加价，不能再次发起加价」；`adjust_pending` 卡片提示按类型显示「加价待用户确认（必选加价/可选增项）」
> - 网点员工（weapp）：分段发运（实填本段物流费）| 待发回清单 | 发回（末段实填 → 触发结算）；「网点维修服务工作台」卡片仅 site 角色可见（#2084）
> - **#2094 评价卡判定**：评价表单仅在 `closed` 且时间线含 `settled`（真结算）时显示；未支付超时置 `cancelled`（PaymentScheduler，时间线 `payment_timeout`）→ 详情显示「服务已关闭」信息卡（无误出的评价）
> - **#2293 维修服务详情·维修师报价**：`/repair-service-detail` 在 `status='pending_quote' && technician_id` 且员工/技师视角时渲染「维修师报价」面板（修理费/料钱/物流费预估；共享 `RepairServiceQuoteForm`）；提交成功 → `pending_payment`，顾客侧「查看报价」可见。顾客视角不显示；无技师仍走「选择维修师」。
> - **#2090 通知**：新服务流通知（创建→师傅 / 报价·加价·拒绝→顾客或师傅 / 已寄出→师傅与商户管理员）在消息中心渲染操作按钮：`repair_svc_quote`→「进入维修工作台」；`repair_svc_review`→「查看报价」；`repair_svc_adjust`→「查看加价并确认」；`repair_svc_receive`/商户 `info`→「查看维修单」（均跳 `/repair-service-detail?order_id=…`）
> - **#3673 完成修理强制拍照留痕**：`repairing`「完成修理」前必须完成修理拍照留档（共享 `ImageUploader`，至少 1 张、最多 9 张；未选择照片时提交按钮禁用，点击兜底提示「请先拍照留档」）；成功后「完成修理」时间线照片在服务单详情「进度记录」与 PC 维修管理详情 Modal「状态时间线」展示（裸 key 映射 `/uploads/media/<key>`，可预览）；历史无照片记录保持可读；H5 与 weapp 共用同一 `.jsx`。
> - **#3677 维修服务支付汇总与优惠抵扣展示**：详情「费用明细」在 `coupon_discount_cents > 0` 时展示「实付现金 / 优惠码抵扣 / 已付合计」三行（`made_cents` 含优惠，已付合计 = 实付现金 + 优惠码抵扣，全额优惠已支付不得显示 ¥0.00）；无优惠时保留「已付合计」单行；同一 `.jsx` H5/weapp 共用；PC 服务单列表「已付」与详情 Modal 支付汇总同口径。
> - **#2297 维修服务详情·物流面板与角色**：`paid`（已支付·待寄出）顾客显示「寄出乐器」（收件地址/维修师/编码/物流公司/单号/确认寄出，RS-04）；`done_repair` 且 `isStaffView` 员工显示「寄回物流（顾客收件信息）+ 实际物流费 + 确认发回并结算」；`shipping` 员工收货拍照；`pending_repair` 员工开始；`repairing` 完成。顾客不显示员工面板；详情动作必须绑定当前维修单 ID，空 ID 不得发请求。
> - **#2297 通知入口**：顾客已寄出 → 维修师 `repair_svc_receive`、商户管理员 `info`（`ref_type=repair_service`）均显示「查看维修单」，跳 `/repair-service-detail?order_id=…`；空 ID 不渲染按钮。
> - PC 后台：维修服务全量列表 + 评价（评分/留言/照片）展示；**#2229：网点管理员**（`site_admin`）在「待报价」行可**转派**给本商户其他在册维修师（弹窗：目标师傅下拉 + **原因必填**；提示「先线下与顾客沟通同意」；转派留痕时间线/审计）。**#3123 转派下拉数据源**：目标师傅下拉走窄读选项端点（方法 GET；路径 `/api/technician-options`，守卫 `repair:read`，只返回 `id`/`name`），不依赖维修师档案页权限（档案页为 `member:invite` 的商户级人员管理）；#2229 顾客信息完整展示（不脱敏——受控商户口径不适用）
>
> **#2050 角色互斥（入口门控，强制）**：
> - **顾客（`role` 为空或 `USER`）**：维修入口 → `/tech-list`（维修师列表/维修服务）；`/my-repairs` **仅渲染「维修服务」内容**（`?tab=service`，维修工单 Tab 隐藏）；**不得**出现「内部维修工单/维修工单」**创建**入口；但保留**只读**「历史维修工单」区（v3 legacy 存量/在途单，仅查看跟进，无创建）
> - **员工（`role ≠ USER`）**：维修入口 → `/my-repairs`（内部维修工单/网点视角）；**不得**出现「维修服务（选维修师）」入口（直接访问 `/tech-list` → 重定向回 `/my-repairs`）
> - 底部导航「维修」Tab（tabs 统一由 `components/BottomNav.jsx`（H5）/ `components-weapp/BottomNav.jsx`（weapp）按角色构造，#2083；页面只传 `active`/`badges`）均按上述分流；维修服务与内部维修工单**不互链**
> - 判定统一走 `frontend-mobile/src/utils/role.js` 的 `isStaffRole()`（员工 = `oid`/`tid` 非空 **或** 员工角色非 `USER`/非 `GUEST`；顾客 = 其余。顾客组织方案已废弃，故 `oid/tid` 非空即员工；`/tech-list`、`/my-repairs` 等入口均以此为准）
>
> **#2051 首屏与下单路径**：
> - **首屏 = 维修师列表**（`/tech-list`）：每张卡片 = 左侧 **108px 圆形头像**（无图 → 人像占位符「师」，`#F4F4F5` 底 + `#D4D4D8` 描边）+ 姓名（头像下方居中）；右栏 = **3 行 craft 固定槽位**（`experience` 前 3 条，不足留空槽、卡片不得塌陷）+ 简介（纯文本**按句截断，最多 4 行**）；卡片底部**通栏按钮「维修师详情」**→ `/tech-detail?technician_id=…`；**整卡不可点击**（无 onClick / 无右侧箭头）（#3227）
> - 维修师详情「创建维修订单」→ `repair-service-create?technician_id=…`
> - **创建页（`repair-service-create`）**：`technician_id` 存在 → **锁定卡**（照片 + `维修师：{name || '未选定'}` + 「已锁定，无需选择商户/网点」）；**缺失** → **维修师选择器**（同列表接口，选中即锁定）。提交无维修师 → `请选择维修师` 停留本页
- **#3727 创建页送修方式说明与返程地址**：试奏视频块之后、`提交维修服务单` 按钮之前展示 `乐器送修方式*`：第一段 `自行送修：支持自送或快递寄送，维修完成并验收确认后，可前来自取或快递` + 高亮 `到付` + `寄回。`；第二段 `预约上门：支持预约维修师上门服务。根据上门地址所在地的距离，超距产生额外的维修师交通费及住宿费，由` + 高亮 `用户承担` + `。`。仅 `到付` 与 `用户承担` 用 `#C21838` 高亮（其余正文常规辅助色，禁止 `#DC2626`/`#D97706`）。说明之后替换为共享 `AddressSelector`（`mode="return"`，必填）：内联未选展示标题 `返程地址 *`、`选择返程地址`（`NOTICE_BASE.color = #C21838`）与提示 `用于维修完成后的寄回`；已选仅展示当前地址摘要（收件人 + 手机号 + 完整省市区详址）+ `修改`；提交未选弹 `请选择返程地址` 并阻止创建；弹窗打开时拉取地址列表（内部滚动加载中/失败显示 `地址加载失败，请重试` + `重试`，失败不静默当无地址），自动高亮当前已选（无当前选择时高亮默认地址，确认后才回填），底部固定 `取消` / `确认`（未选/加载中/保存中禁用），`取消` 保留原选择；`+ 新增地址` 表单复用 `addressValidationMessage` / `saveCheckoutAddress` 校验与保存分流（成功自动选中回填；重复 40900 + `data.address_id` 提示后自动选中既有地址；40002/网络错误保留表单并提示）；weapp 分支仅使用 Taro 组件（`View`/`Text`/`Button`/`Input`/`Picker`/`ScrollView`），禁止原生 HTML 交互标签。
> - 创建成功页主按钮 = 「查看维修单」（不再出现「下一步：选择维修师」绕路）
>
> **#3227 维修师列表卡片布局**（`TechList.jsx`，H5 与 weapp 共用同一业务文件）：
> - 卡片：白底圆角卡片；**整卡不可点击**（无 `onClick`、无导航）；唯一入口是底部通栏按钮
> - 头像：108px 圆形（半径 54），位于卡片左侧；无图时显示占位（占位底/描边用页面既有色值），占位字符仍为「师」
> - 姓名：与头像同列（头像下方），17px bold 居中
> - 右栏：**3 行 craft 固定槽位**——无论 `experience` 条数多少都占位 3 行（`experience` 前 3 条；空槽留白不塌陷，卡片高度恒定）
> - 简介：纯文本**按句截断**（不是按字符硬切、不出现半个词），最多 4 行，超出以省略号收尾
> - 底部：卡片底部**通栏按钮「维修师详情」**→ `/tech-detail?technician_id=<id>`；**无新增路由，路由沿用既有**（`/tech-list` → `/tech-detail?technician_id=`）
> - 间距/颜色：行高一律 px 字符串（禁 `lineHeight: <数字>` 倍数陷阱）；颜色全部沿用页面/仓库既有色值
> - 双端：交互控件只用跨端组件（`View/Text/Image/Button`），禁止原生 `div/img/button`
>
"> **#2049 维修师档案（PC，入口已下线，#2393 起由成员详情承载）**：
> - **独立页/菜单/路由已下线**：独立「维修师档案」菜单项、面包屑映射、`openKeys`、`/technician-profiles` 路由与 `System/TechnicianProfiles.jsx` 已删除；访问 `/technician-profiles` 直接 404（不重定向）。
> - **成员详情承载**：人员管理 `/staff` 行点击打开成员详情抽屉（`MemberDetailDrawer`），其中「维修师档案（仅与维修师相关）」段落**始终显示**（靠后位置）；档案按 `user_id` 与成员 1:1 关联（历史档案如 linghuqi 按 `user_id` 显示，不做数据迁移）。
> - **查看/编辑/补录**：仅 `merchant_admin` 且成员 active 且档案 active（或无档案技师）时可编辑/补录；无档案维修师提供「补录档案」（`POST /api/technician-profiles` 带 `user_id`），非技师成员不提供；停用/未激活成员或停用档案只读，不删除档案行；平台只读角色仅查看。
> - **照片**：本地选择后预览，保存时经 `POST /api/technician-profiles/:id/photo` 走媒体管线（原图 WebP + `_thumb.jpg`，FormData）。
> - **简介 `bio`**：`react-quill` 富文本编辑器（HTML 存储）；移动端 `TechDetail` 用共享 `<RichContent html={bio} />` 渲染（#1907 红线，禁裸 `RichText`），`TechList` 列表摘要用 `summarizePlainText(bio, …)`（按句截断，helper 在 `frontend-mobile/src/utils/content.js`，#3227）
> - 维修师列表/详情：无照片 → 人像占位符「师」（列表优先 `avatar_thumb`，详情用 `avatar` 原图）


---

### 3.26 乐器丢失与恢复入口（员工 weapp + PC 后台）（instrument-loss.md）

> **角色边界（#3571）**：丢失入口与丢失三页仅管理角色（`merchant_admin`/`site_admin`）可见/可用；非管理角色在 `StaffInstruments` 看不到「丢失 / 恢复」，直达三页渲染「无权限访问该页面」（`data-testid="loss-no-permission"`）且不调用丢失 API。移动端员工页面的角色判据唯一来源为 `hooks/useInventoryManagerRole.js`（`GET /api/users/me` 的 `business_role`）；移动端新建乐器表单非管理隐藏「租金设置」且不提交价格字段，员工乐器详情非管理隐藏「租赁设置」价格块（不显示 `¥0.00` 兜底）。
>
> **形态（#2615 收敛）：丢失记录列表 + 单一登记入口 + 详情页恢复**——不再在「在管乐器」每一行放红色「丢失登记」按钮（1000 台 = 1000 个红按钮），也不再在列表里展开恢复表单。
>
> **① 丢失记录列表**（`/instrument-loss-manage`，员工 weapp + H5）
> - 数据源 `GET /api/instrument-loss?page&pageSize=20&status=all`（分页 20/页，触底加载；`useDidShow` 回到本页即刷新第 1 页）
> - 每行：封面缩略图 + `SN` + 类别/级别 + **丢失时间** + 状态徽标（`丢失中` 红 `#DC2626` / `已恢复` 绿 `#16A34A`）+ 责任方·比例 + 赔偿/承担金额
> - **整行点击 → 详情页**（`/instrument-loss-detail?id=<record.id>`）；**行内没有任何危险按钮**（危险色只允许出现在「提交丢失登记」「确认恢复」两个确认按钮上）
> - 页首**唯一登记入口**「＋ 登记丢失」→ 登记页；空态同样只给这一个入口
>
> **② 登记页**（`/instrument-loss-register`）
> - 乐器选择 = **SN 文本检索**（300ms 防抖，`GET /instruments?sn=&exclude_status=lost,archived,sold&page=1&pageSize=20`）→ 点选一个乐器
> - 表单：责任方（用户/物流公司/平台/网点，默认用户）+ 用户责任比例（0-100，用户=100%、其他=0%，可改）+ 赔偿金额（元）+ 用户承担金额（元，留空=按比例）+ 丢失描述（必填）+ 现场照片（≤6，相机/相册）
> - 就地校验：未选乐器「请选择丢失的乐器」/ 描述空「请填写丢失描述」/ 比例越界「责任比例须为 0-100」
> - 提交 `POST /instruments/:id/lost` → 「丢失登记完成」→ 返回列表（列表自动刷新）
>
> **③ 详情页**（`/instrument-loss-detail?id=<record.id>`）
> - 展示：乐器摘要（SN/类别/封面）+ 丢失时间 + 责任方·比例 + 赔偿/承担 + 丢失描述 + 现场照片（点图多图预览）
> - `丢失中`：底部「恢复上架」→ 展开恢复表单（是否有损坏 是/否 + 找回说明 + 照片 ≤6）→ `POST /instruments/:id/restore` → 「已恢复上架（有/无损坏）」→ 返回列表
> - `已恢复`：展示恢复留痕（恢复时间 / 是否有损坏 / 找回说明 / 恢复照片），**不渲染恢复按钮**
> - 无 settled 分支：恢复仅「上架 + 留痕」，不做结算重算/冲正（LS-05/05a）


---

### 3.27 PC 端侧边栏菜单与权限（Imported from AGENTS.md, 2026-04-17）

#### 菜单层级

**1. 仪表盘 (Dashboard)**
- **路由**: `/`
- **权限**: 所有已登录用户
- **说明**: 系统首页

**2. 乐器管理**
- **路由**: 一级菜单
- **权限**: 所有已登录用户
- **子菜单**:
  - 乐器列表 (`/instruments/list`)
  - 分类设置 (`/instruments/categories`)
  - 属性管理 (`/instruments/properties`)

**3. 库存监控** ⭐
- **路由**: 一级菜单
- **权限**: site_manager, admin, owner
- **子菜单**:
  - 库存调拨 (`/inventory/transfer`)
  - 租金设定 (`/inventory/rent-setting`)

**4. 组织管理**
- **路由**: 一级菜单
- **权限**: 所有已登录用户
- **子菜单**:
  - 网点管理 (`/organization/sites`)
  - 人员管理 (`/staff`)

**5. 系统管理**
- **路由**: 一级菜单
- **权限**: 商户管理员（含 sys_perm bit 26 可看权限管理）
- **子菜单**:
  - 商户管理 (`/merchants`) — sys_perm bit 5 **或** `businessRole=merchant_admin`（本商户，见下「商户管理员视角」）
    - 创建/编辑表单新增**商户类型**下拉选择（全权商户/受控商户）
    - 选择"受控商户"时条件显示中转地址、中转电话、中转联系人字段
    - 创建表单新增**跳过邮箱验证** Checkbox，勾选后管理员直接激活无需确认邮件
    - 勾选"跳过邮箱验证"且创建成功时，弹窗显示管理员初始密码
    - **商户详情 →「所有人」Tab（#2546）**：
      - 顶部「所有人（唯一）」卡片：姓名/邮箱/加入时间 + `OWNER` 标签，**不可移除**；卡片以**归一化后的 `owner_uid`** 为准（不按成员行存在性判定），`owner_uid` 为空时区分两类空态并禁用转让：
        - `admin_uid` 无值（`owner_anchor_present=false`）→「未锚定所有人（请联系平台核对）」
        - `admin_uid` 有值但两种 ID 空间都不命中（`owner_anchor_present=true`）→「成员记录缺失，请联系平台」
      - 「转让所有权」按钮：仅后端 `viewer_is_owner === true`（归一化 `merchants.admin_uid` = 当前登录账号的本地 `users.id`）且 `owner_uid` 已锚定、存在候选成员时显示——**禁止**用平台级 `user_info.isOwner`（= `users.is_owner` 遗留标记，与组织 OWNER 无关）；候选按 `include=all&page_size=100` 分页补拉到 `total`；弹窗内选择候选（本商户 active 成员，排除当前所有人）+ 固定文案「转让后你将成为管理员」+ 二次确认（不可撤销）
      - 管理员列表：「添加管理员」只创建 **ADMIN**（不再有「设为负责人」选项）；管理员可移除（最后 1 名管理员禁用移除，后端 `40009` 兜底）；所有人行不显示「移除」；**商户管理员视角下「添加管理员」按钮与行内「移除」整体隐藏**（成员增删仍是平台专属写路由，`40303`）
      - **跨租户分支（#3276）**：已注册账号属**其他租户**时不直接绑定，而是按所选「邀请身份」（直属员工 / 维修师傅，控件 `InviteKindSelect`）发送**加入邀请**——邀请不授予管理员权限（后端无 `merchant_admin` kind）；同租户分支仍为直接绑定 + `role=merchant_admin`（`#2546`），两种分支的文案必须显式区分
      - **重复账号提交门禁（#3809）**：新建用户表单 `GET /users/check` 命中已注册账号时，标红提示之外「确认添加」必须禁用，提交守卫拒绝 `new_users` 创建请求，须先切「绑定现有用户」；切到绑定现有用户后按上方跨租户邀请身份 / 同租户直接绑定分支提交
    - **商户管理员视角（#2546 D13）**：菜单「商户管理」对其可见，列表/详情数据面收窄到**本商户**；隐藏「创建商户」「删除」「编辑基本信息」「分账配置」与列表编辑入口（平台专属写操作对商户管理员仍 `40303`）；详情默认落在「所有人」Tab（只读信息 + 转让）
    - **信息架构（#3816）**：商户管理按路由拆分为**独立视图**，不再将详情/创建表单置于列表表格下方（列表表格不残留）——
      - `/merchants` 仅展示列表表格；点击商户名/行进入独立详情视图 `/merchants/:id`，点击「创建商户」进入独立创建视图 `/merchants/new`，详情点击「编辑基本信息」进入独立编辑视图 `/merchants/:id?mode=edit`；
      - 详情顶栏提供「返回列表」，创建/编辑表单提供「取消」；列表分页 `page`/`pageSize` 同步到 URL query（默认 1/20 不带 query），进入详情/创建/编辑时转发，**返回列表保留原分页**（如 `/merchants?page=2&pageSize=20`）；
      - 深链 `/merchants/:id`（或编辑深链）目标不在当前页列表时经既有 `GET /api/merchants/:id` 加载单条，不存在/失败显示「未找到该商户」（`data-testid="merchant-detail-not-found"`），不再显示旧空态提示；加载中显示 Spin；
      - 商户 CRUD、分账配置（#3781）、成员/权限门控（#2546/#3810）与创建/删除/分账失败核对语义不变；上述布局为该页唯一信息架构，旧布局（详情/表单置于列表下方）已废弃。
    - **分账配置表单（#3781）**：平台管理员在商户详情「分账配置」Tab 维护分账配置——
      - `profit_share_ratio` 为必填数字输入框（antd `InputNumber`，`min=0` / `max=100` / `step=1`，带 `%` 后缀与占位 `0–100`），仅接受 0–100 的有限数字；空值提示「请输入分账比例」，非数字/越界提示「分账比例必须为 0–100 的数字」并在保存前阻断提交（不发出 PUT）；范围与文案唯一来源 `frontend-pc/src/utils/settlementForm.js`，页面不得重复字面量/边界；
      - `is_enabled` 开关标签为「启用分账配置」，旁侧固定说明「仅启用后参与分账；关闭保留配置但暂不生效」；关闭开关保存保留配置行但不生效，保存后重新读取/刷新界面仍显示关闭与已保存比例（不实现关闭即清空配置）；
      - 后端 `PUT /api/admin/merchant/:id/settlement` 对 `profit_share_ratio` 同口径强校验：非有限数或超出 0–100 → `400/40002`「分账比例必须在 0–100 之间」，不落库（见 `docs/spec/api/api.md` §12.3.6）。
      - **个人接收方扫码授权（#3817）**：接收方类型选项为「商户号」/「个人微信（扫码授权）」；选择「个人微信（扫码授权）」后**不渲染可编辑的 openid 输入框**（无「接收方账号」输入项、无手输 openid 输入框），自动创建扫码授权会话并展示小程序码图片（`data-testid="settlement-receiver-qr"`，`data:image/png;base64,...`）与固定提示「请使用微信扫一扫，在打开的小程序中确认授权」；页面每 2 秒轮询授权状态（`GET /admin/merchant/:id/settlement/receiver-auth/:auth_id`），组件卸载/切商户/切类型/成功/终态时清理定时器；
      - 授权状态中文提示唯一来源 `settlementReceiverAuthStatusMessage`：`pending`「请使用微信扫一扫，在打开的小程序中确认授权」、`expired`「二维码已过期，请点击「刷新二维码」重新获取」、`cancelled`「授权已取消，请点击「刷新二维码」重新扫码」、`poll_failed`「授权状态查询失败，请点击「刷新二维码」重试」、`create_failed`「生成授权二维码失败，请稍后重试」；过期/取消/查询/创建失败均显示对应固定中文并保留「刷新二维码」按钮（`data-testid="settlement-receiver-auth-refresh"`），点击重新创建会话；
      - 授权成功后停止轮询，展示绿色「已授权」标签、收款人名称（`data-testid="settlement-receiver-name"`）与脱敏标识（`data-testid="settlement-receiver-masked"`，仅展示 `receiver_account_masked`，绝不渲染原始 openid），表单隐藏字段记录 `receiver_auth_id` 并提供「重新扫码授权」；保存 `PUT` 对个人类型不发送 `receiver_account`（`buildSettlementPayload` 单一来源），未授权且无既有接收方时阻止提交并显示「请先完成微信扫码授权」；
      - 已保存个人配置回显：展示既有 `receiver_name`/`receiver_account_masked`，不自动生成新二维码；表单保留 `keep_existing_receiver=true`，仅修改比例/开关保存时携带该字段（不发送 `receiver_account`）；点击「重新扫码授权」才替换接收方；商户号类型仍渲染「接收方账号」输入框（placeholder「请输入商户号」）并保存 `receiver_account`。
    - **提交后续（#2841）**：
      - **成功判定兼容 `20000` / `20100`**（创建类端点返回 `20100`）：统一走 `frontend-pc/src/utils/responseCodes.js` 的 `isBusinessSuccess(resp)`，禁止页面内联 `code !== 20000`（该写法会把成功创建判成失败 → 弹「操作失败」且不导航、不刷新列表）；
      - 成功 → `message.success`（创建/更新）→ 进入商户详情 → 刷新列表 → 路由到 `/merchants`；
      - `data.deferred_roles` 非空（pending 管理员角色顺延）→ `message.info`「已添加，激活后自动分配权限」（`pendingActivationNotice` 单一来源，不得用 warning/error，页面不得自解析 `deferred_roles`）；
      - `409`/`40900`（商户名重名等）→ 表单内 `FormConflictAlert` 持久提示（`setFormConflict`），不得变成成功提示；
      - 同页 `handleDelete`（DELETE）与 `saveSettlement`（PUT）成功码恒 `20000`，不使用该谓词（#2841 D5）。
      - **失败后结果核对（#3319）**：创建失败 ≠ 未创建（响应可能在传输中断丢失，或 5xx 在落库后发生）——
        - 失败（非成功码 / `catch`）后先 best-effort 核对 `GET /api/merchants?page=1&pageSize=20`（新行按 `created_at DESC` 落在第 1 页顶部）；
        - 命中同名（`trim` + 大小写不敏感 + **完全**匹配，唯一 owner `frontend-pc/src/utils/createOutcome.js` 的 `findCreatedMerchant`）→ 页面级持久提示「系统内已存在同名商户，请勿重复提交；点「查看该商户」确认」+ 按钮「查看该商户」（刷新第 1 页并**同步分页 state** `setPage(1)`，使列表内容与 `Table current` 一致，再进入该商户详情）；提示文案由 `CREATED_NOTICE` 常量单一来源提供，页面不得内联中文字面量；
        - 核对失败且原失败为传输层/5xx（`isAmbiguousCreateFailure`）→ 持久提示「提交结果未知（请求中断），请刷新列表确认是否已创建，避免重复提交」+ 按钮「刷新列表核对」（刷新第 1 页并回到列表视图）；
        - 未命中 / 明确 4xx / 编辑路径 → 既有 `userFacingErrorMessage` / `conflictText` 口径不变；编辑路径**不**核对，保持 #2700 catch 语义；
        - `409`/`40002` 仍落表单内 `FormConflictAlert`（持久提示）：判据锚点由 `handleSubmit` 内联字面量改为唯一入口 `reportSubmitFailure` 的编辑早退 / `failed` 分支，**行为不变**（#3319 Rev 2 同批翻转既有守卫 `merchantCreateSuccess-2841`）；
        - 判定优先级 `created > unknown > 既有文案` 的单一出口是 `createFailureNotice`，页面不得自写优先级；持久提示节点跨 `viewMode` 常驻（表单视图接管列表区，否则用户看不到结果）。
      - **删除/分账保存失败后的结果核对（#3330）**：与创建路径同源缺口——删除/保存请求失败 ≠ 未执行，失败后必须先核对服务端实际结果：
        - **删除失败**（`handleDelete`）→ 核对 `GET /api/merchants/:id`：`20000` 且 `data.status === 'inactive'`（软删已生效）**或** `40400`（行已不存在）→ 判「已执行」→ toast「该商户已删除（上次操作已生效），列表已刷新」+ 自动刷新列表（详情即该商户时回列表）；仍 `active` → 既有 30 秒 toast 文案不变；核对失败且原失败为传输层/5xx → 页面级持久提示「删除结果未知…」+ 按钮「刷新列表核对」；
        - **分账保存失败**（`saveSettlement`）→ 核对 `GET /api/admin/merchant/:id/settlement` 并与提交值比对（`receiver_type` / `receiver_account` 逐字、`profit_share_ratio` ±`1e-6`、`is_enabled` 布尔；只比提交中已给出的字段，全缺 → 保守判未执行）→ 一致 → toast「分账配置已保存（上次保存已生效），已重新读取服务端配置」+ 自动重新读取；不一致 / 无配置（`data:null`）→ 既有 `FormConflictAlert` / toast 口径不变；核对失败且原失败为传输层/5xx → 持久提示「分账保存结果未知…」+ 按钮「重新读取分账配置」；
        - 唯一判定出口 = `frontend-pc/src/utils/operationOutcome.js` 的 `createOperationNotice`（页面不得自写优先级），文案由 4 个 `*_NOTICE` 常量单一来源提供；「结果未知」谓词复用 `createOutcome.js` 的 `isAmbiguousCreateFailure`（不复制实现）；
        - 删除 / 分账的**成功判定仍为 `resp.code !== 20000` 两处**（#2841 D5 不回退）；本单只动失败分支，`handleSubmit` / `reportSubmitFailure` / `createOutcome.js` 零改动。
  - 操作日志 (`/system/audit-logs`) — sys_perm bit 5
  - 权限管理 (`/system/permissions`) — sys_perm bit 26（商户管理员）
  - 内容管理 (`/system/banners`) — cus_perm `banner:manage`：轮播图管理；列表返回 `file_exists` 文件校验标记（仅 `/uploads/media/` 本地文件校验，外链恒 true），缺失文件缩略图显示「图片缺失 / 图片文件缺失」占位与提示（#3874）；列表排序按 `sort_order asc, created_at asc, id asc` 稳定 tie-break，上下移动在 `sort_order` 并列时归一化为连续序号 1..N；同页下方「商城页图片管理」Card（cus_perm `mall_image:manage`，平台级全站配置、与租户无关，图片建议 750×400px）
  - 担保协议模板 (`/system/agreement-templates`，#3427) — cus_perm `banner:manage`：模板列表（适用范围/版本/标题/文件名/大小/sha256 短值/启用态/启用与停用时间）、上传控件（`.doc/.docx/.pdf`，≤20MB，仅 `.docx` 可启用）、启用冲突弹窗（409 → 替换确认后以 `replace=1` 重发）、停用（历史只读）、鉴权下载（`fetchBlob` 带 Authorization，禁止 `/uploads` 公开路径）；菜单与路由共用 `AGREEMENT_TEMPLATE_PERMISSION`
- **租户即商户（#2518）**：本项目不存在独立的「租户管理」页面，租户 ≡ 商户，统一由「商户管理」(`/merchants`) 承载列表与新建；「客户端管理」不承载（OAuth client 属 IAM 概念，平台端无此实体）。


#### 权限控制汇总 (v2.2 — 10 cus_perm + sys_perm 25-26)

> 完整权限-人员矩阵和菜单-权限映射参见 [`docs/spec/permissions.md`](../permissions.md)。
> 以下为本 UI 文档特化的菜单可见性规则概览。

**菜单可见性 = sys_perm + cus_perm + businessRole 组合判断**：
- 组合菜单（网点管理/人员管理/角色配置）：需 sys_perm 授权 **且** cus_perm 含有任一业务权限
- 纯业务菜单（乐器/库存/维修/财务）：仅需对应 cus_perm 代码
- 纯管理菜单（商户/权限/操作日志）：仅需对应 sys_perm 位码

角色可见菜单详见 [`docs/spec/permissions.md` §四](../permissions.md#四角色-权限分配矩阵)，各菜单项所需权限详见 [`docs/spec/permissions.md` §五](../permissions.md#五菜单-权限映射)。


#### 右上角用户信息

**显示格式**（#3157）: 👤 **{姓名} · {商户名} · {网点名} · {身份标签}**

- 顺序固定：姓名 → 商户名 → 网点名 → 身份标签，分隔符固定 ` · `；
- 缺段自动省略（缺网点省网点、缺商户省商户），禁止前导/尾随 ` · ` 或空段；
- 单组织账号照常显示组织段；无组织上下文（平台管理员/顾客）时不显示组织段，仅显示 `{姓名} · {身份标签}`，行为不变；
- 文案唯一 owner：`frontend-pc/src/utils/identity.js` 的 `buildTopbarIdentity()`（与 §2.5a「我的」页身份徽标同一数据源与双段口径，不另起映射）。

**数据来源**（优先级）:
1. 展示名（姓名/邮箱）：JWT token payload（优先）
   - name: name, username, preferred_username, displayName, nickName, nickname
   - email: email, mail
2. localStorage fallback (`user_info`)
- **组织段**（商户名/网点名）：`GET /api/users/me` 的 `tenant_name` / `site_name`（由 token 的 `tid` / `oid` 反查，口径同 §2.5a）；前端不得根据 `tid`/`oid` 自行拼接猜测；
- **身份标签**：`GET /api/users/me` 的 `business_role`（经 `businessRoleLabel()` 映射）；JWT payload 不携带业务角色，`role` / `roles` / `authorities` 不再作为身份标签展示。

**面包屑导航**:
- TuneLoop: 可点击，返回首页
- 乐器管理: 可点击，返回首页（在相关页面）


#### 个人中心页面

**路由**: `/user/profile`  
**组件**: `frontend-pc/src/pages/UserProfile.jsx`  
**权限**: 所有已登录用户可见

**页面布局**:

```
┌──────────────────────────────────────┐
│  个人中心                              │
├──────────────────────────────────────┤
│  基本信息                              │
│  ┌──────────────────────────────────┐│
│  │ 用户名: xxx                       ││
│  │ 姓名: xxx                        ││
│  │ 邮箱: xxx@example.com             ││
│  │ 角色: site_admin                  ││
│  └──────────────────────────────────┘│
├──────────────────────────────────────┤
│  账户安全                              │
│  ┌──────────────────────────────────┐│
│  │ [修改密码]                         ││
│  │ [通过邮件重置密码]（有邮箱时可用）    ││
│  │ 邮箱未配置时重置密码按钮灰显（带提示） ││
│  └──────────────────────────────────┘│
├──────────────────────────────────────┤
│  关联信息                              │
│  ┌──────────────────────────────────┐│
│  │ 关联网点: {商户名} · {网点名}        ││
│  │ 商户: xxx                         ││
│  │ 网点 ID: xxx                      ││
│  └──────────────────────────────────┘│
└──────────────────────────────────────┘
```

> **#2455**：「关联网点」= `tenant_name · site_name`（任一缺失回退单项，均缺失显示 `-`，不渲染 `undefined`），并单列「商户」。
> 只显示 `sites.name` 时，两家商户下同名网点（如两处「卡丹萨乐器」）在 PC 员工身份上无法区分。

**操作流程**:
1. 用户点击「通过邮件重置密码」按钮
2. 弹出确认框："系统将向您的邮箱 xxx 发送密码重置邮件，邮件中的链接 24 小时内有效"
3. 用户确认后调用 `POST /api/user/reset-password`
4. 后端频率限制：每用户每 30 分钟最多 3 次
5. 后端调用 beaconiam 发送重置邮件
6. 用户在 beaconiam 页面设置新密码
7. 返回成功/失败 Toast 提示

**账户安全按钮**:
- 「修改密码」: 始终显示，跳转 `/user/change-password`
- 「通过邮件重置密码」: 邮箱已配置时可用；未配置时按钮灰显 + 提示"请先配置邮箱后再使用密码重置功能"

---


#### 修改密码页面

**路由**: `/user/change-password`  
**组件**: `frontend-pc/src/pages/ChangePassword.jsx`  
**权限**: 所有已登录用户可见

**两种模式**:

1. **普通模式**（从个人中心进入）：
   - 保留侧边栏和顶栏
   - 页面内居中卡片：`maxWidth:480`、`padding:24`、背景透明（保持既有 480 卡片形态，不套用首次登录桌面认证壳）
   - 无首次登录 Alert，不渲染品牌说明栏
   - 显示"取消"按钮返回到上一页，提交按钮文案为"修改密码"

2. **首次登录强制改密模式**（`?first_login=1`，PC 桌面端双栏认证页，`#3839`）：
   - 全屏锁定态：无侧边栏、无顶栏、无返回按钮
   - **PC 桌面端不使用 H5/手机 `maxWidth:480` 窄卡片**；采用全屏 `#f0f2f5` 桌面背景 + 居中白色圆角双栏认证壳（`maxWidth:1080`，最小高度 520px，圆角 12px，阴影容器）
   - 左侧 340px 品牌说明栏：底色 `#002140`（与 PC 管理后台主色一致）、白字，显示「TuneLoop 管理后台」「首次登录安全设置」及说明「为保障账户安全，请在首次登录时设置新密码，完成后即可正常使用系统功能。」
   - 右侧自适应表单区：`flex:1`、白色背景，内部表单内容 `maxWidth:420`；保留黄色 Alert 提示："首次登录需修改密码"、密码要求提示与「确认修改」主按钮，无「取消」按钮
   - 修改成功后自动跳转首页；宽屏（如 1440x900）无水平溢出
   - 前端路由守卫拦截所有导航（防止用户直接改 URL 逃离）

**页面布局**（首次登录模式，PC 桌面端双栏认证壳）:

```
┌──────────────────────────────────────────────────────────────┐
│  #f0f2f5 全屏背景                                   1440x900  │
│      ┌────────────────────────────────────────────────┐      │
│      │ #002140 品牌栏 340px │ 白色表单区 maxWidth:420 │      │
│      │ TuneLoop 管理后台    │ ⚠ 首次登录需修改密码     │      │
│      │ 首次登录安全设置     │ 新密码     [········] 👁 │      │
│      │ 为保障账户安全…      │ 确认新密码 [········] 👁 │      │
│      │                     │ 密码要求：8 位 + 大小写… │      │
│      │                     │        [确认修改]        │      │
│      └────────────────────────────────────────────────┘      │
│                  桌面壳 maxWidth:1080，minHeight:520          │
└──────────────────────────────────────────────────────────────┘
```

**密码规则校验**（前后端双重）:
- 长度 ≥ 8
- 至少 1 个大写字母
- 至少 1 个小写字母
- 至少 1 个数字

---


#### 用户创建/编辑

> cases/cases.md §0.2 要求："用户搜索与创建功能直接内嵌在表单中，不再使用弹窗对话框"。
> 创建使用面板替换模式：点击按钮 → 列表面板**替换**为创建表单 → 提交成功自动翻转回列表。
> 编辑使用独立路由：点击行「编辑」→ 导航到 `/staff/:id/edit`

**组件**:
- 列表+创建：`frontend-pc/src/pages/StaffManagement.jsx`
- 编辑：`frontend-pc/src/pages/StaffEdit.jsx`
- 密码重置：`frontend-pc/src/pages/StaffResetPassword.jsx`

**位置**: 人员管理页中，使用 `viewMode` 控制（'list' | 'create'）

**交互模式**：

```
┌─────────────────────────────────────────────────┐
│  点击「创建用户」→ viewMode='create'             │
│  ───────────────────────                         │
│  搜索 Tab │ 创建 Tab                             │
│  ───────────────────────                         │
│  输入任意文本 → 300ms debounce → 调 staffApi     │
│  .list({name})                                   │
│                                                  │
│  ↓ 有结果                                       │
│  显示用户列表 [姓名 手机 邮箱] [状态Tag]         │
│                                                  │
│  ↓ 无结果                                       │
│  "未找到匹配用户 → 创建新用户"（可点击切到创建） │
│                                                  │
│  切换到创建 Tab → 显示创建表单：                   │
│   姓名、用户名、邮箱、手机                        │
│   密码设置：自动生成 / 手动设置                   │
│   首次登录强制修改密码 ✓                          │
│   归属网点、角色                                  │
│   [创建用户] [取消] → setViewMode('list')        │
├─────────────────────────────────────────────────┤
│  点击行「编辑」→ navigate('/staff/:id/edit')      │
│  独立页面：/staff/:id/edit                        │
│  通过 navigate state 传递用户数据                 │
│  编辑表单：                                      │
│   姓名、邮箱（改邮箱需确认）、手机                │
│   归属网点、角色                                  │
│   [保存] [取消] → navigate('/staff')             │
└─────────────────────────────────────────────────┘
```

**密码设置区域（创建和密码重置页）**:

```
┌──────────────────────────────────────────┐
│ 密码设置                                  │
│ ○ 自动生成密码                            │
│ ● 手动设置密码  [················] 👁     │
│   要求：8 位 + 大写字母 + 小写字母 + 数字   │
│                                          │
│ ‥ 首次登录时强制修改密码                   │
└──────────────────────────────────────────┘
```


#### 密码重置（独立页面）

**路由**: `/staff/:id/reset-password`  
**组件**: `frontend-pc/src/pages/StaffResetPassword.jsx`  
**入口**: 编辑列表中点击用户行「重设密码」按钮

**交互流程**:
1. 进入页面显示用户信息（姓名、邮箱、手机号）
2. 密码设置：自动生成（默认）/ 手动设置（Radio 切换）
3. 手动模式显示密码输入框（8位+大写+小写+数字）
4. Checkbox：首次登录时强制修改密码（默认启用）
5. 点击「确认重置」→ 调 `staffApi.resetPassword(userId, redirectUrl)` → 成功导航回列表

**批量重置**：多选用户后点击顶部「重设密码」→ 保持原有逻辑不变（不跳转路由）

**创建成功后流程**:
- 自动生成密码 → 弹出密码展示 Modal（仅展示一次，含复制按钮）
- 手动设置密码 → 直接创建成功（无 Modal）
- 提交成功后自动 `setViewMode('list')` → 回到成员列表

**编辑成功后流程**:
- 邮箱变更 → 触发 IAM 邮箱变更确认流程
- 提交成功后自动 `setViewMode('list')` → 回到成员列表


#### 权限判断逻辑 (v2.2 — 10码位图驱动)

> 参见 [`docs/spec/permissions.md` §七](../permissions.md#七权限检查流程)

**核心文件**:
- `frontend-pc/src/config/menuPermissions.js` — 菜单权限规则定义 (含 bits 25-26)
- `frontend-pc/src/App.jsx` — 菜单结构 + 权限过滤
- `frontend-pc/src/hooks/usePermission.js` — hasCusPerm / hasSysPerm 钩子
- `frontend-pc/src/services/api.js` — permissionConfigApi + adminApi
- `backend/services/permission_registry.go` — 10 cus_perm 码定义


---

## 四、原子组件设计 (Atomic Design)

### 4.1 基础组件清单

| 组件名称 | 用途 | 支持平台 |
|----------|------|----------|
| `AssetCard` | 资产卡片展示 | 小程序/PC |
| `OwnershipProgressBar` | 租转售进度条 | 小程序/PC |
| `ShadowUserBadge` | 影子用户标识 | PC |
| `PricingMatrixGrid` | 定价矩阵网格 | PC |
| `AssetTimeline` | 资产流转时间轴 | PC |
| `AssetsMap` | 资产分布地图 | PC |

> 上表 6 个原子组件为 v2.0 设计稿清单，当前仓库均未实现（§4.2 / §4.3 的示例已标注「示意」）。

---

### 4.2 AssetCard 组件 (跨平台)

**小程序实现**:
```html
<!-- doc-example: illustrative —— 未实现（仓库无 AssetCard 组件目录）；需求来源：未立项（features.md 无对应功能行） -->
<view class="asset-card {{className}}">
  <image class="card-cover" src="{{coverImage}}" mode="aspectFill" />
  <view class="card-info">
    <text class="card-title">{{title}}</text>
    <view class="card-meta">
      <text class="level-tag level-{{level}}">{{levelName}}</text>
      <text class="price">¥{{monthlyRent}}/月</text>
    </view>
    <view class="card-status">
      <text class="status-dot status-{{status}}"></text>
      <text class="status-text">{{statusText}}</text>
    </view>
  </view>
</view>
```

**PC 端实现**:
```tsx
// doc-example: illustrative —— 未实现（仓库无 AssetCard 组件目录）；需求来源：未立项（features.md 无对应功能行）
import { Card } from 'antd';

interface AssetCardProps {
  title: string;
  coverImage: string;
  level: 'entry' | 'professional' | 'master';
  levelName: string;
  monthlyRent: number;
  status: 'available' | 'renting' | 'maintenance';
  statusText: string;
  onClick?: () => void;
}

const AssetCard: React.FC<AssetCardProps> = (props) => {
  const { title, coverImage, level, levelName, monthlyRent, status, statusText, onClick } = props;

  return (
    <Card 
      className="asset-card" 
      hoverable 
      onClick={onClick}
      cover={<img alt={title} src={coverImage} />}
    >
      <Card.Meta
        title={title}
        description={
          <div>
            <Tag className={`level-tag level-${level}`}>{levelName}</Tag>
            <div className="price">¥{monthlyRent}/月</div>
            <div className="status">
              <span className={`status-dot status-${status}`}></span>
              <span>{statusText}</span>
            </div>
          </div>
        }
      />
    </Card>
  );
};
```

**共享样式**:
```css
/* 跨平台共享样式 */
.asset-card {
  border-radius: 8px;
  overflow: hidden;
  transition: all 0.3s;
}

.asset-card:hover {
  transform: translateY(-4px);
  box-shadow: 0 8px 24px rgba(0,0,0,0.15);
}

.level-tag {
  padding: 4px 8px;
  border-radius: 4px;
  font-size: 12px;
  font-weight: 500;
}

.level-entry { background: #E0F2FE; color: #0891B2; }
.level-professional { background: #FEF3C7; color: #D97706; }
.level-master { background: #F3E8FF; color: #7C3AED; }

.status-dot {
  display: inline-block;
  width: 8px;
  height: 8px;
  border-radius: 50%;
  margin-right: 4px;
}

.status-available { background: var(--status-online); }
.status-renting { background: var(--progress-rent); }
.status-maintenance { background: var(--status-maintenance); }
```

---

### 4.3 OwnershipProgressBar 组件

**小程序实现**:
```html
<!-- doc-example: illustrative —— 未实现（仓库无 OwnershipProgressBar 组件目录，租转售进度条未实现）；需求来源：features.md §一.5 个人中心「租约管理」租转售进度条（电子证书见同节「资产所有权」电子所有权转移证明） -->
<view class="ownership-progress">
  <view class="progress-ring" style="--progress: {{progress}}%">
    <text class="progress-text">{{accumulated}}/{{total}} 个月</text>
  </view>
  <view class="progress-info">
    <text class="progress-message">{{message}}</text>
    <text wx:if="{{!transferEligible}}" class="countdown">
      预计 {{remaining}} 个月后获得所有权
    </text>
    <button 
      wx:if="{{transferEligible}}" 
      class="cert-btn"
      bindtap="viewCertificate"
    >
      查看电子证书
    </button>
  </view>
</view>
```

**PC 端实现**:
```tsx
// doc-example: illustrative —— 未实现（仓库无 OwnershipProgressBar 组件目录，租转售进度条未实现）；需求来源：features.md §一.5 个人中心「租约管理」租转售进度条（电子证书见同节「资产所有权」电子所有权转移证明）
import { Progress, Button } from 'antd';

interface OwnershipProgressBarProps {
  accumulated: number;
  total: number;
  remaining: number;
  transferEligible: boolean;
  onViewCertificate?: () => void;
}

const OwnershipProgressBar: React.FC<OwnershipProgressBarProps> = (props) => {
  const { accumulated, total, remaining, transferEligible, onViewCertificate } = props;
  const progress = (accumulated / total) * 100;
  
  const message = transferEligible
    ? '🎉 恭喜！您已获得永久所有权'
    : `🎁 距离永久拥有仅剩 ${remaining} 个月`;

  return (
    <div className="ownership-progress-bar">
      <Progress
        type="circle"
        percent={progress}
        format={(percent) => `${accumulated}/${total} 个月`}
        strokeColor={
          transferEligible ? '#10B981' : '#3B82F6'
        }
        width={120}
      />
      
      <div className="progress-info">
        <div className="progress-message">{message}</div>
        {!transferEligible && (
          <div className="countdown">
            预计 {remaining} 个月后获得所有权
          </div>
        )}
        {transferEligible && (
          <Button type="primary" onClick={onViewCertificate}>
            查看电子证书
          </Button>
        )}
      </div>
    </div>
  );
};
```

---

## 五、Features.md 覆盖率验证

> **口径（能力面）**：本表每一「行」= 一个能力面（允许替代实现，但必须在「依据」列写明替代路径）；「依据」取值只能是四类：`evidence:<path>`（已 as-built 交付且路径真实存在，页面类须已注册路由）、`partial:<path>`（仅部分交付或有替代实现，须在功能点列写明缺哪项）、`missing:#N` / `missing:unfiled`（未交付，且已有／尚无需求 Issue）。覆盖率必须与依据自洽：`evidence:` ⇔ `100%`、`partial:` ⇔ 非 `100%`、`missing:*` ⇔ `0%`／`未实现`。平台列：`✅` = 该端已交付该行能力、`⚠️` = 仅部分／替代实现、`-` = 无实现或不适用。
> **与 `docs/spec/features.md` 的关系**：`features.md` 的 16 行是**功能清单**（需求口径）；本表 16 行是同一组能力的 **as-built 交付核对**（能力口径，允许替代实现）。两表口径不得混用。

| 功能模块 | 功能点 | 小程序 | PC端 | 覆盖率 | 依据 |
|----------|--------|--------|------|--------|------|
| **注册登录** | 微信快捷登录（PC 为 IAM OAuth 账号登录，无微信快捷登录） | ✅ | ⚠️ | 50% | partial:frontend-mobile/src/pages-weapp/login/Login.jsx |
| **乐器租赁** | 分类列表/详情/阶梯定价/租期折扣 | ✅ | ✅ | 100% | evidence:frontend-mobile/src/pages/Home.jsx |
| **订单支付** | 免押金/首期汇总/协议签署 | ✅ | ✅ | 100% | evidence:frontend-mobile/src/pages/Checkout.jsx |
| **维保服务** | 在线维修/工单追踪/服务包查询（服务包仅 PC 财务配置项，移动端无查询入口） | ✅ | ⚠️ | 67% | partial:frontend-mobile/src/pages/MyRepairs.jsx |
| **个人中心** | 租约管理/收藏（无实现）/地址 | ✅ | - | 67% | partial:frontend-mobile/src/pages/Profile.jsx |
| **租转售** | 进度条/电子证书（均无实现） | - | - | 0% | missing:unfiled |
| **商家管理** | 设备台账/库存监控/所有权监控（`AssetAuditDashboard.jsx` 未注册路由，不可达） | - | ⚠️ | 67% | partial:frontend-pc/src/pages/AssetAuditDashboard.jsx |
| **租赁管理** | 租约台账/逾期预警 | - | ✅ | 100% | evidence:frontend-pc/src/pages/LeaseLedger.jsx |
| **维保调度** | 工单管理/报价中心 | - | ✅ | 100% | evidence:frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx |
| **财务结算** | 佣金明细（无实现）/流水报表（`/admin/billing` 账单报表） | - | ⚠️ | 50% | partial:frontend-pc/src/pages/admin/billing/BillingDashboard.jsx |
| **平台治理** | 商家准入/RBAC/定价矩阵（以配置表单实现，非矩阵视图）/押金监管（`DepositFlow.jsx` 未注册路由） | - | ⚠️ | 75% | partial:frontend-pc/src/pages/admin/pricing/MerchantPricingConfig.jsx |
| **资产审计** | 流转轨迹（由乐器详情日志视图替代）/统计大屏（`AssetAuditDashboard.jsx` 未注册路由） | - | ⚠️ | 50% | partial:frontend-pc/src/pages/admin/instrument/Detail.jsx |
| **增强功能** | LBS网点地图（无实现）/服务包对比（无实现）/免押开关 | ✅ | - | 33% | partial:frontend-mobile/src/utils/depositWaiver.js |
| **管理增强** | 调拨申请/全网资产地图/Timeline（均无实现） | - | - | 0% | missing:unfiled |
| **技术增强** | 影子用户标识（两端均无实现） | - | - | 0% | missing:unfiled |
| **技术增强** | 白标化（后端 `brand-config` 契约已就绪，PC 渲染层未接入，#2956） | - | - | 未实现（规划中） | missing:#2956 |

**总体覆盖率: evidence: 4 项 / partial: 8 项 / missing: 4 项 = 16 项（行 = 能力面，含替代实现；口径见本节开头）**

---

## 六、技术实现要点

### 6.1 Lin-IAM 白标化适配

**当前状态（真实口径，2026-12-03 核验；口径与 §1.1 / §3.2 一致，#2956）**:

- **后端契约已就绪**：`GET /api/common/brand-config` 返回 `primary_color` / `logo_url` / `brand_name` / `support_phone`，契约见 `docs/spec/api/api.md` §3.1。该端点是公共接口，任何接入方可直接使用。
- **前端渲染层未接入**：
  - PC：仓库内**没有**品牌配置 Provider / Hook，也没有任何 `--brand-primary` / `--brand-logo-url` 的写入方（原 `components/BrandProvider` 已删除，#2956）；`App.jsx` 与各页面均不读取该端点。`text-brand-primary` / `bg-brand-primary` 等类名来自 `frontend-pc/tailwind.config.js` 的静态 `brand.*` 令牌，与品牌配置无关。
  - 小程序 / H5：**没有**品牌配置加载器文件，也没有 `getApp().globalData.brandConfig` 之类的全局写入方。
  - 已删除的历史文件：`frontend-pc/src/components/BrandProvider/index.tsx`、`frontend-pc/src/pages/Login/index.tsx`（无挂载点 / 无路由 / 导入路径失效）。
- **接入前需先定义**（产品/设计决策，定义后另立 Issue 实施）：
  1. 品牌标识来源：`client_id` 还是租户；
  2. 注入范围：主题色 / Logo / 品牌名 / 客服电话分别落在哪些页面（PC / H5 / 小程序各自的范围）；
  3. 加载态：是否阻塞首屏、请求失败时的兜底色（当前为 Tailwind 静态令牌）。
- **本节约束**：本节只描述仓库内真实存在的能力，不得再给出「已实现」性质的代码示例；任何示例必须指向仓库内真实文件，否则删除。此前本节的两段虚构实现（PC Hook 注入 CSS 变量、小程序全局缓存）正是 #2956 返工的根因。

---

### 6.2 原子组件库搭建

**项目结构**:
```
components/
├── AssetCard/                    # 资产卡片
│   ├── index.tsx                 # PC端
│   ├── index.wxml                # 小程序
│   ├── index.wxss
│   └── index.js
├── OwnershipProgressBar/         # 租转售进度条
│   ├── index.tsx
│   ├── index.wxml
│   └── index.wxss
├── ShadowUserBadge/              # 影子用户标识
│   └── index.tsx
├── PricingMatrixGrid/            # 定价矩阵网格
│   └── index.tsx
├── AssetTimeline/                # 资产时间轴
│   └── index.tsx
└── AssetsMap/                    # 资产地图
    └── index.tsx
```

**发布方案**:
- 小程序: 作为项目本地组件
- PC端: 可独立发布为 `@tuneloop/ui` npm包

---

### 6.3 性能优化

| 优化项 | 小程序 | PC端 |
|--------|--------|------|
| 图片懒加载 | ✅ 使用 `lazy-load` | ✅ 使用 `loading="lazy"` |
| 组件按需加载 | ✅ 分包加载 | ✅ React.lazy + Suspense |
| 数据分页 | ✅ `scroll-view` + `onReachBottom` | ✅ Table pagination |
| 缓存策略 | ✅ `wx.setStorage` | ✅ react-query/SWR |
| 骨架屏 | ✅ 页面级骨架屏 | ✅ 组件级 Skeleton |

---

## 七、版本记录

| 版本 | 日期 | 变更内容 |
|------|------|----------|
| v1.0 | 2026-03-20 | 初始版本 |
| v2.0 | 2026-03-21 | 整合客户反馈：LBS网点地图、服务包对比、免押开关、白标化、影子用户标识、资产流转Timeline、全网资产地图 |

---


---

## 附录 A: 页面路由清单

| 页面 | 路由 | 权限 |
|------|------|------|
| 登录回调 | `/callback` | 公开 |
| 仪表盘 | `/dashboard` | 需要登录 |
| 乐器列表 | `/instruments/list` | 需要登录 |
| 新增乐器 | `/instruments/new/edit` | OWNER |
| 编辑乐器 | `/instruments/:id/edit` | OWNER |
| 乐器详情 | `/instruments/detail/:id` | 需要登录 |
| 乐器分类 | `/instruments/categories` | 需要登录 |
| 属性管理 | `/instruments/properties` | 需要登录 |
| 订单列表 | `/orders` | 需要登录 |
| 维修工单 | `/maintenance` | 需要登录 | ⚠️ 已废弃（#1888 R6，清理见 #1886） |
| 维修师傅管理 | `/maintenance/workers` | MANAGER | ⚠️ 已废弃（改由网点管理-成员管理） |
| 维修会话 | `/maintenance/sessions` | MANAGER/技师 | ⚠️ 已废弃（#1886 移除） |
| 库存调拨 | `/inventory/transfer` | 需要登录 |
| 库存管理&租金设定 | `/inventory/rent-setting` | MANAGER |
| 租赁台账 | `/leases` | 需要登录 |
| 押金流水 | `/deposits` | 需要登录 |
| 财务配置 | `/finance` | ADMIN |
| 网点管理 | `/sites` | 需要登录 |
| 客户管理 | `/clients` | 需要登录 |
| 权限管理 | `/permissions` | ADMIN |
| 租户管理 | `/tenants` | ADMIN |
| 用户租赁列表 | `/user/rentals` | 用户本人 |
| 乐器浏览 | `/instruments` | 需要登录 |
| 乐器详情 | `/instruments/:id` | 需要登录 |
| 订单支付 | `/orders/:id/payment` | 用户本人 |
| 电子合同 | `/user/contracts/:id` | 用户本人 |
| 归还流程 | `/user/rentals/:id/return` | 用户本人 |
| 操作日志 | `/system/audit-logs` | tenant_view (sys_perm bit 5) |
| 库管工作台 | `/warehouse` | MANAGER |
| 申诉处理 | `/appeals` | MANAGER |
| 用户申诉 | `/user/appeals` | 用户本人 |
| 会员级别管理 | `/system/membership-levels` | `membership:manage` |
| 返点配置 | `/system/rebate-config` | `rebate:manage` |
| 系统折扣政策 | `/system/promo-plans` | `promo:manage` |
| 商户折扣政策 | `/merchant/promo-plans` | `promo:manage` |
| 逾期告警 | `/overdue-alerts` | `instrument:read` |
| 定价策略 | `/pricing/config` | `instrument:price_config` |
| 租金设定 | `/inventory/rent-setting` | `instrument:price` |
| 维修管理 | `/repair/requests` | 菜单 `交易管理 → 维修管理`；`REPAIR_LIST_PERMISSION`（`functionalRoles: repair_technician|merchant_admin|merchant_staff|site_admin|site_member` / `businessRoles: merchant_admin|site_admin` / `excludeSystemRoles: true`，无 `cusPermCodes`）；`tabs=["service","warranty"]` 默认服务单（`service_scopes` all/mine，`work_scopes` all/mine/unassigned）；网点级仅 `tabs=["warranty"]`；无能力显示权限提示；平台/系统管理员拒绝（#3656 Rev3） |

---

### 3.28 PC 邀请与直属成员管理 + 消息中心（#2114）

> **v2 口径（#3122；#3493/#3496/#3499 2026-12-14 修订）**：成员添加/邀请的权威用例见 [`docs/cases/member-invitation-v2.md`](../../cases/member-invitation-v2.md)。本节旧「申请加入 / P3 接受时自注册 / 仅 identifier 字段」口径待迁移；以 v2 为准：create（未注册，**邮箱选填**；审批后按 `password_mode=none|auto|manual` 建号：`none`+邮箱发邀请邮件；`none`+无邮箱生成绑定二维码，用户扫码走既有合并流程 X→Y（无绑定账户时先进入§2.6.1a 邀请专用简化注册页，免会员费/无证件实名），X 废止、姓名保留为组织昵称；`auto/manual` 直接激活）与 invite（已注册，接受后绑定）两条路径；默认需商户审批，`member:add` 可授予网点管理员免审批；同商户邀请免审批。
>
> 落地「各级管各级」成员管理模型（网点 / 商户 / 平台各管本级）。阶段 1 地基 beaconiam#491，阶段 2 业务层 #2114。
> 领域契约见 [`docs/cases/organization.md`](../../cases/organization.md) O-02/O-04/O-05；API 见 [`docs/spec/api/api.md`](../api/api.md) §邀请与成员申请。

#### 3.28.1 人员管理入口（`/staff`）
- **单入口 + 两 Tab（#2391）**：列表默认展示「直属成员（默认）」，可切到「全体成员」；Tab 状态读写 URL
  `?scope=direct|all`（`useSearchParams` + `replace`，不新增历史项；缺省/非法值回落默认 `direct`）。
  旧 URL `/staff/direct` 的重定向落点即本页 `?scope=`；`/technician-profiles` 直接 404（不重定向，#2393）。
- **数据源**：`GET /api/staff/members?scope=direct|all`（聚合成员视图，只读；`scope` 由 Tab 决定）。
  网点角色（`site_admin` / `site_member`）没有 Tab，恒取 `scope=all`（后端已把 `all` 收敛到本人网点）。
- **平台管理员只读（#2391 D4）**：`system_admin` / `platform_staff` 可看 Tab、可切 Tab，但**不下发**
  「创建员工」「批量导入」「创建维修师」「申请/邀请管理」「直属成员管理」（`POST /api/users` 对平台管理员恒 `40310`，是死路）。
- 卡片右上两个管理入口由 `resolveSiteMemberEntries(effectiveBusinessRole).canManageInvites` 与
  `canManageInvitesOnStaffPage(effectiveBusinessRole)` 合取门控（仅 `merchant_admin` 显示；平台管理员只读不下发）：
  - **申请/邀请管理**（文案唯一源 `INVITE_MANAGE_LABEL`）：带**待审批徽标**（`GET /api/admin/invites/pending-count` + #3623 `GET /api/admin/member-transfer-requests/pending-count` 合计），点击进入 `/staff/invites`（含「加入申请 / 转出申请」Tabs）
  - **直属成员管理**：点击进入 `/staff/direct`
- 入口的显示判断以 `GET /api/users/me` 的 `business_role`（后端 `middleware.GetBusinessRole` 权威判定）为权威来源：页面 `effectiveBusinessRole = meContext.businessRole || readCachedBusinessRole()`，`localStorage.user_business_role` 仅作请求返回前的兜底，不得只靠缓存 state 决定审批入口（#2686 / #3492）。前端**不得**用租户/组织结构特征或 JWT 功能角色本地推导业务角色。
- **Tab 策略（唯一判定 `frontend-pc/src/utils/staffMembersView.js::resolveStaffScopePolicy`）**：

| business_role | Tab | 默认 scope | 可切换 |
|---|---|:--:|:--:|
| `merchant_admin` | 直属成员 / 全体成员 | `direct` | ✅ |
| `system_admin` / `platform_staff` | 直属成员 / 全体成员 | `direct` | ✅ |
| `site_admin` / `site_member` | 无（单一列表） | `all` | ❌ |
| 未知 / 空 | 直属成员 / 全体成员 | `direct` | ✅（不得锁死，后端守卫是权威） |

#### 3.28.2 申请/邀请管理子页（`/staff/invites`，组件 `InviteManagement.jsx`）
- **路由**：`/staff/invites`；**权限**：`member:invite`（商户管理员；系统级角色放行）
- **#3623 Tabs**：卡片内分「加入申请」「转出申请」两个 Tab（默认「加入申请」，其默认筛选仍为 `pending_approval`，不破坏既有邀请流程）；「转出申请」Tab 承载 `MemberTransferApproval.jsx`：
  - **URL 深链（#3724）**：`/staff/invites?tab=transfer` 直达「转出申请」Tab；缺省/非法 `tab` 回退「加入申请」；切换 Tab 用 `replace` 同步 URL query（不新增历史项）。
  - 列表列：提交网点 / 对象（姓名 + 手机/邮箱）/ 申请人 / 申请时间 / 状态（待审批橙、已通过绿、已拒绝红）/ 操作；默认筛选 `pending`，可按状态筛选、刷新、分页；
  - 行「审批」→ `GET /api/admin/member-transfer-requests/:id` 打开详情 Modal：展示申请网点、目标成员、**当前全部关联身份列表**（各网点角色/商户直属身份/维修师中文标签）与**批准前结果预告**（仅解除本网点 vs 商户级开除），`stale=true` 时显示「该成员已不在本网点，无法执行转出」并禁用同意；
  - Modal 操作「同意转出」（二次确认后 `POST .../approve`，不调用成员 DELETE）与「拒绝」（填写原因后 `POST .../reject`，body 含 `reason`）；
  - 人员管理「申请/邀请管理」待审批徽标合计 `invites pending-count + member-transfer-requests pending-count`（并发请求，任一失败不阻塞另一项）。
- **列表列**：提交网点（`site_name`，商户级显示「商户直属」，平台级显示「平台」）/ 对象（姓名 + 手机/邮箱；create 申请必须显示申请时填写的姓名，不得因 `invitee_name` 丢失显示 `-`）/ 类型·职位 / 时间 / 状态 / 操作
- **状态**：`pending_approval` 待审批（橙）/ `pending_activation` 待激活（新建模式：已创建、已批准但尚未登录；子态：**邀请邮件已发** / **待扫码绑定**）/ `pending` 待接受（邀请模式，蓝）/ `accepted` 已完成（绿）/ `abandoned` 已放弃（商户拒绝）/ `rejected` 已拒绝（用户拒绝，红）/ `expired` 已过期 / `cancelled` 已取消
- **操作**：`pending_approval` → 「同意 / 拒绝」；`pending_activation`：有邮箱子态 → 「重发邀请邮件 / 查看激活状态」；无邮箱子态 → 「生成绑定二维码」（展示小程序码 + 有效期 + 刷新，可重新生成；提示用户用已有个人账户微信扫码合并；不得显示绑定/激活成功，直到合并确认完成）；`pending` 等待对方接受。同意 → `POST /api/admin/invites/:id/approve`：create 模式按 `password_mode`/邮箱分支建号（见 §3.28.4），invite 模式转 `pending`；拒绝 → 弹窗填写原因 → `POST /api/admin/invites/:id/reject`
- 顶部按状态筛选 + 刷新；卡片标题「申请/邀请管理」（`INVITE_MANAGE_LABEL`），默认筛选 `pending_approval`（待审批，进入即待审批列表），清空筛选可看全部状态（#3492）。
- **网点管理员可见的申请记录**：提交申请的 `site_admin` 在人员管理/添加成员入口可查看本网点/本人提交的申请状态（含 `pending_approval`、`pending_activation` 两子态、`accepted`/`rejected`/`expired`）；对 `pending_activation` 无邮箱（待扫码绑定）的行提供「生成绑定二维码」（与商户管理员共用端点，限本网点范围），解决「申请创建后不知道审批去向/状态」问题（另见 #3492）。

#### 3.28.3 直属成员管理子页（`/staff/direct`，组件 `DirectMemberManagement.jsx`）
- **路由**：`/staff/direct`；**权限**：`member:invite` 或 `user_view`（系统级角色放行）
- **商户管理员**：顶部展示本人所属商户（`GET /api/admin/my-merchant`）；列表为「只看直属员工」（`GET /api/admin/personnel?direct=true`）；「邀请直属成员」→ `POST /api/admin/merchants/:id/invites {identifier, kind}`；「创建员工」**单击直达** `/staff` 创建表单（`location.state` 一次性意图，落地页消费后 `replace` 清空——刷新/后退不重复打开，#2478）
- **平台管理员**：展示「邀请平台员工」→ `POST /api/admin/platform-staff/invites {identifier}`
- 邀请均需对方已注册（手机号/邮箱）；待对方在移动端「我的 → 系统消息」接受后生效。
- **邀请身份（#3276，Owner 裁定 comment #4）**：邀请必须显式选择「邀请后担任什么角色」，提交的 `kind` 与所选身份逐字一致：

| 邀请身份（下拉 label） | `kind` | 接受邀请后落库 | 归属 |
|---|---|---|---|
| 直属员工 | `merchant_staff` | `merchant_members(role=merchant_staff)` | 商户级（`site_id IS NULL`） |
| 维修师傅 | `repair_technician` | `technician_profiles(active)`；**不写** `merchant_members`（`#3258` D-3：技师不必然是员工，见 `docs/ops/technician-identity.md`） | 商户级（`site_id IS NULL`），与直属员工并列不互斥 |

  - `kind` 白名单的唯一 owner 是 `frontend-pc/src/utils/inviteKind.js`（`MERCHANT_INVITE_KINDS` / `INVITE_KIND_OPTIONS` / `buildMerchantInvitePayload`），下拉控件唯一实现是 `frontend-pc/src/components/InviteKindSelect.jsx`；页面内禁止自写 options 或字面量 kind（后端 `default` 分支会把未知 kind 静默降级为 `merchant_member`）。
  - **三处邀请发送点都必须选身份**（同一 util + 同一控件）：① 本页「邀请直属成员」弹窗；② 人员管理「创建员工」撞库确认框（`StaffManagement.jsx`，`#2402` 死路径的收敛点）；③ 商户详情「添加管理员」跨租户分支（`MerchantMemberManagement.jsx`）。
  - **网点角色边界（`#3276` D2，非静默丢弃）**：商户级邀请端点固定 `SiteID: nil`，**无法**承载网点管理员/网点员工；网点角色走「网点成员管理」（`SiteMemberManagement.jsx`，`site_admin`/`site_member` + 网点上下文）与 `POST /api/sites/:id/invites/send` 的 `pending_approval` 审批流。因此三处商户邀请弹窗的身份下拉**只出现商户级两类**，不得出现「选择后发不出去」的网点选项；人员管理 IA 统一（含网点选择）见 `#2384`/`#2391`。

#### 3.28.4 网点成员管理「添加成员」弹窗（`SiteMemberApplyModal.jsx`，#3492 统一）
- 唯一「添加成员」弹窗（标题 `ADD_MEMBER_LABEL` =「添加成员」，不再叫「申请加入」）；顶部固定 Alert 使用唯一文案源 `APPROVAL_GUIDE`（`utils/siteMemberEntry.js`）同处说明两条路径语义：本商户成员直接添加立即生效、无需审批；新用户或非本商户成员提交申请由本商户的**商户管理员**（`merchant_admin`）审批，审批入口「人员管理 → 申请/邀请管理」。
- 直接添加（同商户成员 / 新建用户）：`POST /api/sites/:id/members`，成功显示「成员已添加，立即生效」（无需审批，成员已绑定到本网点；有初始密码继续弹一次性密码 Modal）。
- 申请：`40311`（HTTP 403 异常形态，catch 侧 `isNeedApplyError` 判定）/ `40911`（HTTP 409 result 分支）→ 确认框「需要商户管理员同意」（明确审批角色与入口）→ `POST /api/sites/:id/members/apply`；提交成功（`20100`）后 `Modal.success` 显示审批角色「商户管理员」与审批入口「人员管理 → 申请/邀请管理（待审批列表）」；`40900` 等冲突保持表单内持久提示。
- `SiteMemberManagement.jsx` 不再内联添加表单/按钮；`/staff` 内嵌时传 `showAddButton={false}`（仅管理现有成员列表/角色/移除：`PUT /api/sites/:id/members/:id`、`DELETE /api/sites/:id/members/:id`）；独立调用方（如 `/organization/sites`）保持 `showAddButton` 默认 `true` 复用同一弹窗。
- **v2 目标口径（#3122 / #3493，尚未合并实现）**：后续由 `members/lookup` 结果驱动 create/invite 表单（create：姓名/登录名/邮箱选填/手机号/职位/简介/角色/备注 + `password_mode=none|auto|manual`，不含照片；invite：identifier/role/note）；`pending_activation` 无邮箱行生成绑定二维码（用户扫码无账户时先进入 §2.6.1a 邀请专用简化注册页，免会员费/无证件实名）。在 #3122 实现合并前，本弹窗仍保留 #2939 的 `40311/40911 need_apply` 二次确认与直接添加路径（#3492 Out of Scope 明确不实现 v2 lookup 表单）。
> **历史口径（#2939）**：由后端 `40311/40911 need_apply` 触发「是否提出加入申请？」二次确认；错误文案/透出规则保持。v2 起改由 lookup 结果驱动表单为后续收敛方向。

#### 3.28.5 PC 消息中心（`NotificationCenter.jsx`，顶栏铃铛）
- **位置**：PC 顶栏「关于」左侧；**铃铛 + 未读徽标**（`GET /api/notifications/unread-count`，每 60 秒轮询；#3824 默认 `scope=current`，只反映当前组织上下文，不把全量未读当工作台 badge）
- **下拉列表**（`GET /api/notifications`）：类型标签（邀请申请 / 申请被拒 / 加入邀请 / **转出申请** / **转出申请已提交** / **转出通过** / **转出被拒**，后者 4 类为 #3623 转出通知）+ 标题 + 内容 + 未读高亮；「全部已读」（`POST /api/notifications/mark-all-read`）
- **#3824 上下文视图**：默认展示「当前组织」（`scope=current`，顾客上下文只显示顾客通知、组织上下文只显示当前组织员工通知）；提供「全部消息」切换（`scope=all`，本人跨组织与顾客通知）及来源标注（`source_name`：顾客 / 网点 / 商户 / 历史通知）；「全部已读」按当前 scope 传参（`scope=current` 或 `scope=all`），不触碰其他上下文未读
- **移动端消息页（`/messages`，H5/weapp 共用 `Messages.jsx`，#3824）**：两个 Taro tab「当前身份」（默认，`scope=current`）与「全部消息」（`scope=all`）；全部消息顶部来源筛选 chips `全部 / 顾客 / 组织 / 历史`（`group=customer|org|legacy`），列表渲染 `source_name` 徽标；「全部已读」按当前视图与筛选发同 scope/group 参数，成功后 `eventBus.emit('unreadSync')`；不使用原生 HTML 交互/媒体标签
- **动作直达**：点击项 `POST /api/notifications/:id/read` 标记已读；`action_type=invite_manage` → 跳 `/staff/invites`；`staff_invite`（被邀请人）提示在移动端「我的 → 系统消息」处理。
- **转出申请通知（#3724）**：通知标题/正文必须包含**目标成员姓名 + 申请网点名**；`type=member_transfer_application` → 跳 `/staff/invites?tab=transfer`（转出申请 Tab）；`type=member_transfer_requested` / `member_transfer_approved` / `member_transfer_rejected` 为信息通知（`action_type=info`），不展示「去处理」、点击只标已读不跳转（兼容修复前旧数据 `action_type=invite_manage` 的三类结果通知同样不跳转）；`action_type=invite_manage` 的邀请申请仍跳 `/staff/invites`。
- **维修服务通知直达（#3656）**：`action_type` 为 `repair_svc_quote` / `repair_svc_receive` / `repair_svc_review` / `repair_svc_adjust` / `repair_svc_declined` / `repair_svc_reassign`，或 `ref_type=repair_service`（含 `info` 的顾客已寄出/商户管理员通知）时，先标已读再跳 `/repair/requests?tab=service&order_id=<ref_id>`（`ref_id` 缺省取 `action_data.repair_id`，仍缺则回退 `/repair/requests?tab=service`，不得点击无响应）。
- 复用既有 `notifications` 表与端点，未引入新表。


### 3.29 维修管理「维修工单 / 服务单」Tab（#2129 / #3656 Rev3）

- **菜单与标题**：菜单 `交易管理 → 维修管理`（`REPAIR_MENU_LABEL`）；面包屑 `TuneLoop / 交易管理 / 维修管理`（`REPAIR_ROUTE_TITLE`）；路由 `/repair/requests` 保持兼容；**页面内无重复总标题**（移除旧 Card title「维修管理」）。
- **权限常量**：菜单项与 `ProtectedRoute` 共用 `REPAIR_LIST_PERMISSION`（`functionalRoles: [repair_technician, site_member, site_admin, merchant_staff, merchant_admin]`、`businessRoles: ['merchant_admin', 'site_admin']`、`excludeSystemRoles: true`；无 `cusPermCodes`）；平台/系统管理员（`system_admin`/`platform_staff`/`namespace_admin`/`sys_admin`）菜单隐藏、路由「权限不足」；无能力（顾客/未知）fail-closed。
- **唯一能力来源**：后端 `GET /api/site-members/me` 的 `repair_access`（`normalizeRepairAccess` 校验 subset/顺序/默认值自洽，缺失或非法 fail-closed 为无 Tab）；前端不再用 `userInfo`/`cusPerm`/本地 site_members 推导角色。
- **角色上下文矩阵（当前登录组织）**：

| 当前上下文身份 | 可见 Tab（顺序） | 默认 Tab | 工单范围按钮（单选，默认） | 服务单范围按钮（单选，默认） | 认领 | 数据源 |
|---|---|---|---|---|---|---|
| 商户管理员/直属员工（非维修师） | `service`,`warranty` | 服务单 | 全部 / 未分配（默认全部） | 全部（默认全部） | 否 | 工单 `GET /api/merchant/repair-requests`；服务单 `GET /api/admin/repair-services` |
| 仅维修师（merchant org） | `service`,`warranty` | 服务单 | 我的 / 未分配（默认我的） | 我的（默认我的） | 是 | 服务单 `scope=mine`；工单 `scope=mine|unassigned` |
| 维修师 + 商户管理/员工 | `service`,`warranty` | 服务单 | 全部 / 我的 / 未分配（默认全部） | 全部 / 我的（默认全部） | 是 | 同上（按 scope） |
| 网点管理员/网点员工 | `warranty` | 维修工单 | 全部 / 我的（默认全部） | **无服务单 Tab** | 否 | 工单接口 `scope=all|mine`（严格本网点） |
| 平台/系统管理员、顾客/未知 | 无 | — | — | — | 否 | 不发任何内部列表请求 |

- **服务单永不出现「未分配」**；按钮组同一 Tab 内单选（`Radio.Group` buttonStyle solid）；`service_scopes`/`work_scopes` 仅发送合法枚举，越权由后端 403；默认 Tab 有服务单时为服务单。
- **筛选/排序/分页/时间**：服务端过滤 + `created_at DESC`；`page_size` 白名单 `25`/`50` 默认 `25`；时间筛选默认全部时间（无常驻「全部（时间）」），设置后显示可移除 `Tag`（× 取消回全部时间）；状态筛选 placeholder「全部状态」（选项不含裸「全部」）；范围/状态/时间/分页大小变更回第 1 页。
- **认领**：`can_claim=true` 的维修师对 `worker_id` 为空且非 `closed/cancelled` 的行显示「认领」；调用 `POST /api/repair-requests/:id/claim`，成功 `认领成功` 并刷新，409（已被其他维修师认领/已结束）显示明确中文错误。
- **错误显式化**：任何非 `20000`/网络异常（含 403/40300/40305）显示显式错误 Alert（如「当前账号无权执行此操作」/「加载维修工单失败」），不得以「暂无数据」空表掩盖。
- **深链**：`/repair/requests?tab=service&order_id=<id>` 切服务单并直接 `GET /api/user/repair-services/:id` 打开详情 Modal（不受默认筛选/分页影响）；消息中心维修服务通知使用同一 URL。
- **详情与列**：服务单列 维修编码/状态/顾客/维修师/报价合计（含物流费）/已付/待补缴/创建时间/更新时间/操作；详情 Modal 含维修编码/状态/描述/报价/时间线/评价；纯维修师只读（PC 不新增报价/加价/完成表单，开始/结束仍在微信小程序）。**#3677 支付展示**：服务单列表「已付」列展示 `paid_cents` 合计；当 `coupon_discount_cents > 0` 时附行显示「优惠抵扣 ¥X」；详情 Modal「支付汇总」展示 `已付 ¥X`，优惠 >0 时附「（实付现金 ¥Y ｜ 优惠抵扣 ¥Z）」，并保留已退/待补缴。**#3718 报价展示**：列表列头 `报价合计（含物流费）`；详情 Modal 展示 `修理费` / `物料费` / `物流费/上门费预估` / `报价合计（不含物流费）` / `报价合计（含物流费）`，有加价时按拆分/历史展示 `加价后工时费`/`加价后物料费` 或 `加价后修理费`，并追加 `新总价（不含物流费）` 与 `加价后合计（含物流费）`，与移动端详情同口径。
- **移动端 `/my-repairs`**：只消费 `repair_access`；商户员工默认服务单（`GET /api/admin/repair-services?scope=all&page=1&page_size=25`）；纯维修师默认服务单工作台（`/repair-services?scope=mine`）；网点级仅维修工单且不请求服务单接口；组合身份同时显示本商户服务单列表与维修师工作台；工单按 `work_scopes` 请求 `scope=all` 或 `mine`+`unassigned`；403/异常中文错误+重试；顾客视图不变。

### 3.30 PC 顾客域下单身份门控（#2964 / #2998）

**适用页面**：PC `/instruments/:id`（`frontend-pc/src/pages/InstrumentDetailUser.jsx`）——「立即租赁」属**顾客域下单**动作。

**身份判据**（唯一 owner `frontend-pc/src/utils/role.js::isStaffRole`，镜像后端 `middleware.IsStaffContext`）：
- **员工** = JWT `oid`/`tid` 非空，或 `role` 非空且非 `USER`/`GUEST`（含遗留 `USER + oid` 形态）
- **顾客** = 其余（`role=USER` 且无 `oid`/`tid`）；`GUEST` 为匿名访客，按顾客处理
- **禁止**用 `user_business_role`（#2686 业务角色口径；缓存缺失时回落 `site_member` 会把顾客误判为员工）
- 判据 **fail-open**：token 缺失/过期 → 判顾客，最终由后端门控（403 + 40312）兜底

**员工可见形态**：
- 「立即租赁」按钮 **禁用**，并在按钮下方展示 `ERROR_CODE_MAP[40312]`（「员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁」；文案唯一 owner = `services/errorMessages.js`，页面不得另写字面量）
- PC 文案单一 owner 为 `frontend-pc/src/services/errorMessages.js`：`ERROR_CODE_MAP[40312]` 与后端旧中文 message 的 PC `ERROR_MESSAGE_MAP` 映射共用同一常量（PC 后台不提供顾客登录，提示引导至 H5/微信小程序）；移动端（H5/微信小程序）与后端既有文案保持不变
- `handleRent` 前置守卫与按钮禁用必须保留，且**先于** `POST /api/user/orders`：即使按钮被绕过（Modal / 键盘 / 未来入口）也不发起请求（#3783）

**错误出口**：
- `POST /api/user/orders` 的 403/40312 文案必须经 `userFacingErrorMessage(error, '创建订单失败')`（#2609）透传；**禁止**回落固定串「创建订单失败」——该串只用于非 `ApiError`（断网/跨域）场景

### 3.31 人员创建/邀请与重置入口（#2448，#2934 落地，v2 #3122）

> v2：网点管理员入口为「网点成员管理」「**添加成员**」（不再是「申请加入」）。权威用例见 [`member-invitation-v2.md`](../../cases/member-invitation-v2.md)。

| 角色 | `/staff` 可见入口 |
|---|---|
| 商户管理员 | 「直属成员（默认）/ 全体成员」Tab；创建员工、批量导入、**申请/邀请管理**、直属成员管理 |
| 平台管理员（`system_admin` / `platform_staff`） | 「直属成员（默认）/ 全体成员」Tab；**只读**：无创建员工、无批量导入、无创建维修师、无申请/邀请管理、无直属成员管理 |
| 网点管理员 | **仅**「网点成员管理」「**添加成员**」（唯一添加入口；无旧「申请加入」）；不显示 Tab、创建/批量导入/申请邀请管理/直属 |
| 网点成员 | 无管理入口 |

**入口落地（#2934，#3492 收口，唯一实现）**

- 派生函数：`frontend-pc/src/utils/siteMemberEntry.js::resolveSiteMemberEntries(businessRole)` → `{canCreateStaff, canManageOwnSite, canAddSiteMember, canManageInvites}`（单一出口，`node --test` 覆盖；旧 `canApplyJoin` 字段已移除）。`site_admin` → `{false, true, true, false}`；`merchant_admin`/`system_admin` → `{true, false, false, true}`；`platform_staff` → `{true, false, false, false}`；`site_member` → 全 `false`；未知/空 → `{canCreateStaff:true, 其余 false}`。页面层再与 `frontend-pc/src/utils/staffMembersView.js::canManageInvitesOnStaffPage(businessRole)` 合取，`system_admin` / `platform_staff` 在本页只读、不下发「申请/邀请管理」「直属成员管理」入口（#2391 D4/D8）。
- 网点管理员入口「网点成员管理」「添加成员」位于 **`/staff` 卡片操作区右上**（与商户「申请/邀请管理」「直属成员管理」同一位置），**不新增独立路由、不依赖 `sys_perm bit10`**（`/organization/sites` 对网点管理员是死链，#2447）。无归属网点（`/users/me.site_id` 为空）时两个按钮 `disabled` 并给出 warning 说明。页面上不再渲染外层「申请加入」入口。
- 「网点成员管理」= `Modal`（`width=720`，`destroyOnClose`）内嵌共享件 `components/SiteMemberManagement.jsx`：`siteId` 锁定 `/users/me.site_id`，`roles` 由页面注入（`site_admin`=网点管理员 / `site_member`=网点员工），组件内不再外调 `/admin/roles`（网点管理员无该权限位）；**内嵌时传 `showAddButton={false}`**，不渲染内层「添加成员」按钮/弹窗（成员列表、角色更新保留）。
  - **#3623 角色分支**：`membersBase=/sites` 且 `business_role=site_admin` 时，操作列显示「申请转出」（Popconfirm 确认，提交 `POST /api/sites/:id/members/:uid/transfer-requests`）与状态 Tag「转出审批中 / 转出被拒绝（+原因）」，**不显示直接「移除」按钮**；`merchant_admin` / `system_admin` / 中转中心（`membersBase=/admin/transit-sites`）保留既有「移除」直接路径，不出现「申请转出」。
- 「添加成员」= `components/SiteMemberApplyModal.jsx`（唯一弹窗，#3492）：直接添加本商户成员/新用户走 `POST /api/sites/:id/members`，成功提示「成员已添加，立即生效」；未注册/非本商户成员返回 `40311`（`need_apply`，HTTP 403 异常形态、在 `handleSubmit` 的 `catch` 侧由 `isNeedApplyError` 判定）或 `40911`（HTTP 409 结果对象响应分支）→ 确认框「需要商户管理员同意」→ `POST /api/sites/:id/members/apply`；提交成功显示审批角色「商户管理员」与审批入口「人员管理 → 申请/邀请管理（待审批列表）」，`40900` 在表单内持久提示「该手机号/邮箱已有待处理的邀请申请」。详见 §3.28.4。
- 商户管理员「申请/邀请管理」入口文案为 `INVITE_MANAGE_LABEL`，带待审批徽标，落页 `/staff/invites` 默认筛选 `pending_approval`（待审批），可清空看全部；状态与 IAM 时序见 [`member-invitation-v2.md`](../../cases/member-invitation-v2.md)。
- 默认 `pending_approval`；若商户管理员授予网点管理员 `member:add`，create/商户外邀请直接 `pending_activation`/`pending`，免审批；同商户成员邀请始终免审批（v2 目标口径，见 §3.28.4）。
- 新建模式审批通过后由 tuneloop 调 IAM 建号：`password_mode=none` + 有邮箱 → 邀请邮件设密码（tuneloop 不保存密码）；`none` + 无邮箱 → 不发送邮件、`pending_activation`（待扫码绑定），管理端生成绑定二维码，用户用已有个人账户微信扫码走既有合并流程；若扫码微信无任何绑定账户 → 先进入 §2.6.1a 邀请专用简化注册页（免会员费、无证件/实名）创建基础顾客 Y 并绑定 openid，再回 Bind 页确认合并（展示「邀请加入 XX（商户名）· YY（网点名）」）；X 废止、Y 保留并承接组织关系、X 姓名保留为组织昵称；不给 X 设密码，Y 无凭据走 #2446 设置登录账号；`auto`/`manual` → 初始密码直接激活并加密暂存。邀请模式审批通过后 `pending`，用户接受后绑定网点 + 分配角色。
- 网点管理员提交的申请可在人员管理/添加成员入口查看状态；`pending_activation` 无邮箱行可生成绑定二维码（限本网点权限）；扫码合并完成后人员管理按 #3299 组织昵称展示管理员指定姓名（不显示为顾客个人昵称）。
- 网点转移选择：默认 `transfer`（移出原网点）；商户管理员可切换 `multi_site`（保留原网点）。
- 无邮箱重置：行内与批量使用同一弹窗——标题「该账号未配置邮箱」，正文「无法通过邮件重置密码。请由商户管理员在成员详情中直接设置临时密码（功能对接中）。」，仅「知道了」；不得出现「去补充邮箱」或假成功。
- 403 文案（固定，逐字）：「仅商户管理员可创建/邀请，请提交申请」。触发面：`site_admin` 调 `POST /api/users`、`POST /api/admin/bulk-import/accounts`、`POST /api/sites/:id/invites/send`（见 `docs/spec/api/api.md` §10.18.1「业务角色门控」）。

### 3.32 PC 顾客端乐器浏览与「确认租赁」报价（#3204）

**列表页 `/instruments`（顾客）**

- 筛选参数与后端契约一致：级别下拉发送 `level_id`，搜索框发送 `search`（命中 `sn` / 品牌 / 型号，见 `docs/spec/api/api.md` §6.0）。前端列表页零改动（由后端补齐参数），但新增筛选字段必须沿用同一参数名。

**详情页 `/instruments/:id` 的「确认租赁」确认框**

| 项 | 口径 |
|---|---|
| 金额来源 | **唯一**来源是 `POST /api/rental/calculate`（§8.12）。页面**禁止**自造「日租 × 天数」公式，禁止展示来自列表/详情响应的估算金额作为确认金额 |
| 分段明细 | 逐条渲染 `tiers[]`：`days_in_tier` 天 × `effective_rate` 元/天 → `subtotal`（分，经 `utils/money.js::formatCents` 展示）。不展示 `discount_percent`（#3222 已将该字段语义修正为「该段实际生效折扣」，与 `effective_rate` 逐值同源，不再恒为 0；确认框展示仍以 `effective_rate` × `days_in_tier` → `subtotal` 为准） |
| 合计 | `合计 = total_rent + deposit`（均为分，`formatCents` 后展示），并在副行写明「租金 ¥X + 押金 ¥Y（还琴后退还）」。押金不是租金，两者不得合并成单一数字而丢掉构成 |
| 物流费 | 下单**不收**物流费（#1621），在归还验收时结算；确认框以说明行标注，不计入合计 |
| 加载中 | 显示「计算中…」，确认按钮 `disabled` |
| 报价失败 | 显示「价格计算失败，请重试」+ 可点的「重试」，**不得**回落本地公式或展示旧金额；确认按钮保持 `disabled`（阻塞提交） |
| 提交 | `POST /api/user/orders` 必须携带 `rent_days`，`end_date` 按 `start + (rent_days − 1)` 计算（服务端仍为权威，#1762）；「弹窗写 N 天 = 实收 N 天」 |
| 员工身份 | 沿用 §3.30 门控（`isStaffRole` → 禁用下单 + 40312 文案），本页新增逻辑不得绕过；PC 提示引导 H5/微信小程序（#3783） |

**回归约束**: 任何后续改动若让确认框金额重新来自前端计算（而非 `POST /api/rental/calculate`），即视为回归；`scripts/verify-3204.sh r6` 锁定该接线（调用点恰 1 处、旧公式 0 命中）。

### 3.33 PC 订单详情（订单管理 → 详情，#3515）

**入口/路由**：`/orders` 订单列表点击订单行或订单号 → `/orders/:id`（`frontend-pc/src/pages/OrderDetail.jsx`）；`App.jsx` 注册受 `order:read` 权限保护的只读路由；列表筛选态（`status`/`sn`/`start_date`/`end_date`/`page`）写入 URL query，返回时保留。

**只读边界**：#3515 基础页为只读；#3516 新增唯一写入口「修改金额」（仅 `reserved` 且具备 `order:amount_edit` 权限位时渲染，见 §3.33.1）。其余动作与调试订单 Modal 仍留在既有页面/另立单。

**展示区块**

1. 头部：返回、订单号（`order_no || id`）、15 状态标签、下一步提示、下单时间、支付时间；
2. 逾期提示：仅 `in_lease`/`expired` 且 `end_date` 严格早于北京时间当日时显示，天数/金额取 `fee_detail.payable_block.overdue_fee.days/amount`（禁止前端按日租金换算）；
3. 乐器：公共乐器接口封面/类别/级别/商户/网点，失败回退订单字段（SN/名称/类别/级别/商户）；
4. 客户：姓名、手机、邮箱、收货地址（JSON 解析为可读地址）、核身状态、受控商户中转网点；
5. 租期：`lease_term`、起始/结束日期、到货/归还时间、`actual_rent_days`（服务端派生值）；
6. 金额明细（#3711，按 §2.14a 四段式）：渲染 `fee_detail` 账户字段 `paid_block` / `payable_block` / `points_account` / `cash_account` / `payable_account` 与 `settlement`（`refund_status` / `refund_method` / `payable_shortfall`）：实付部分 → 实际应付部分 → 分账结算（乐币明细 → 现金明细） → 结算状态与操作；现金方向只读 `cash_account.net_cash_direction`（`refund|shortfall|none`）且两方向互斥；旧 `net_block` 三段与「退款合计」口径 superseded / deprecated，不再作为展示/方向/合计来源；金额仅用 `formatCents` 格式化，**前端不做任何金额算术**；
   - 结算状态与操作（只读，无退款按钮）：状态徽标（待补缴 / 结算处理中 / 退款失败 / 已退款 / 已完成 / 处理中）；`deposit_refunding` 统一「结算处理中」；`payable_shortfall > 0` 在任意订单状态（含 `completed`）展示，员工侧只读「待顾客补缴」、顾客补缴后提示「顾客已补缴 ¥X」（取 `cash_account.cash_shortfall_cents`，取消/过户订单不误显）；仅退乐币同步完成显示「已完成」；
   - 收支记录（#3711）：`completed`/`returned` 且存在记录时逐条展示 `payment_records`/`refund_records`；退款记录按渠道分组「现金退款」→「乐币退还」→「其他」（仅渲染存在分组），渠道中文映射：`wechat_pay` →「现金退款（微信）」、`gift_points` →「乐币退还」、`cash_withdrawal` →「现金退款」、`prepaid` →「预付点」、空/未知 →「退款」；禁止「退款 · 微信」混合行与跨账户混合「退款合计」「净支出」「净额」，旧 PC 原始 `method` 渠道展示与混合合计口径 superseded；
7. 履约：定损（只读）、担保人/推荐信（`deposit_waived`）、担保协议只读卡片（`GET /api/orders/:id/agreement`，`required=false` 不渲染；状态 5 态文案 + 后端 `message` + `rejected` 驳回原因，无上传/审核入口）、信用免押（`deposit_credit_path`/`credit_state`）、发票（`invoice_applied`/`invoice_applied_at`）；
8. 日志时间线：循环分页 `GET /api/orders/:id/logs?page=N&pageSize=100` 取全量日志；事件文案只消费后端 `event_label`（`event_label || event`，PC 不维护事件映射表；`amount_edited` 显示「修改金额」）；时间用 `formatBeijingDateTimeShort`；`operator === 'system'` 显示「系统」；结构化 `log.detail`（对象；若为 JSON 字符串则 `JSON.parse` 兼容）渲染 `items[]` 为逐项中文行「租金：¥100.00 → ¥80.00」（仅展示未变化外的实际变更项）、原因 `reason_text` 与操作人 `operator.name`、总计 `total_before_cents`/`total_after_cents`，其余键回退 JSON，不得丢弃。

**15 状态矩阵（标签 / 下一步提示 / 条件区块）**

| 状态 | 标签 | 下一步提示 | 条件区块 |
|---|---|---|---|
| `reserved` | 未支付 | 等待用户支付 | 全部通用区块；无收支明细 |
| `paid` | 待发货 | 待发货 | 全部通用区块 |
| `pending_shipment` | 待发货 | 待发货 | 全部通用区块 |
| `in_transit` | 运输中 | 运输中 | 全部通用区块 |
| `shipped` | 已发货 | 已发货，等待签收 | 全部通用区块 |
| `in_lease` | 租赁中 | 租赁中 | 逾期判定可触发 |
| `returning` | 归还中 | 归还中，待收货验收 | 结算状态块 |
| `returned` | 已归还 | 已归还，待结算 | 结算状态块、收支明细（存在记录时） |
| `completed` | 已完成 | 已完成 | 结算状态块、收支明细（存在记录时） |
| `cancelled` | 已取消 | 已取消 | 全部通用区块 |
| `deposit_refunding` | 结算处理中 | 结算处理中 | 结算状态块 |
| `damage_appealing` | 定损申诉 | 定损申诉中 | 定损信息块（只读） |
| `pending_damage_response` | 待回应定损 | 待回应定损 | 定损信息块（只读） |
| `expired` | 超期 | 已超期 | 逾期判定可触发 |
| `transferred` | 已过户 | 已过户 | 全部通用区块 |

**错误态**：仅 404/`40400` 显示「订单不存在或无权查看」；其它非 200/5xx 显示可重试错误（透出后端用户文案或「订单加载失败，请稍后重试」）与「重试」按钮，不得误报不存在；历史 `fee_detail` 缺分账户对象时按无账户态降级渲染（#3756）。401 由既有 `api` 拦截器跳登录；加载中 Skeleton；`/agreement` 失败降级为无协议卡片，不阻塞主内容。

### 3.33.1 PC 订单详情「修改金额」（#3516）

- **可见条件**：仅当 `order.status === 'reserved'` **且** `checkPermission(ORDER_AMOUNT_EDIT_PERMISSION, sysPerm, cusPerm, cusPermMapping, userInfo)` 为真（权限常量 `ORDER_AMOUNT_EDIT_PERMISSION = { cusPermCodes: ['order:amount_edit'] }`，来自 `frontend-pc/src/config/menuPermissions.js`，不得散写字面量）时，在「金额明细」卡片右上角渲染「修改金额」按钮；非 `reserved` 或无权限时不渲染（后端 `PUT /api/orders/:id/amounts` 以 `RequireCusPermStrict` 强制门禁）。
- **编辑弹窗**：租金（元，2 位小数字符串 → 分，整数分校验）/ 押金（元）/ 物流费（元）3 个输入框（留空=不改）；实时展示各字段「修改前 → 修改后」（修改前取接口返回值，修改后取输入值）与应付预览（总应付 = 租金 + 押金 + 物流费，仅用接口返回值/输入值，不重算服务端 `fee_detail`）；原因分类下拉（5 项，默认 `other`）+ 原因必填（≤200 字）；提交按钮文案「提交修改」。
- **提交与幂等**：调用 `api.put('/orders/' + order.id + '/amounts', body)`，`request_id` 由 `crypto.randomUUID`（降级生成）产生；同一弹窗会话内失败重试复用同一 `request_id`，成功后关闭弹窗、清空表单/`request_id` 并重新拉取订单详情与日志；失败展示后端错误文案（40002/40305/40400/40904 等）。
- **日志展示**：日志时间线中 `amount_edited` 事件文案为「修改金额」（后端 `event_label` 单一来源），`detail` 渲染逐项「字段：¥改前 → ¥改后」、原因与操作人；未变化项不显示（后端 `items` 已仅含变化项）。

### 3.34 PC 富文本编辑器共享组件（#3733）

- **单一实现**：PC 端可插入图片的富文本编辑器唯一实现为 `frontend-pc/src/components/RichTextEditor.jsx`（配纯函数助手 `frontend-pc/src/utils/richTextEditor.js`），统一负责 Quill toolbar 配置、图片上传 handler、当前光标处 `insertEmbed`、上传失败显式提示「图片上传失败」与 `modules` 稳定引用（保留 #1927 防 regenerate/空白）。工具栏图片按钮点击必须上传所选图片并在当前光标位置插入图片、保存后持久化；上传失败必须显式提示，不得静默无响应。
- **复用页面**：`frontend-pc/src/pages/System/MembershipHandbookPage.jsx`（`/system/membership-handbook` 会员手册编辑）与 `frontend-pc/src/pages/admin/ContentEdit.jsx`（`/system/content-edit` 内容编辑多 tab）均复用该组件；每个编辑器实例独立持有 Quill ref 与 modules，禁止页面复制 `imageHandler`、内联 `modules`/toolbar 配置或直接调用 `/upload` 图片插入逻辑。
- **简化编辑器边界**：`StaffManagement.jsx` / `TechnicianProfileFields.jsx` 的 `bio` 简介为无图片上传的简化 ReactQuill 使用点，不包含自定义 toolbar/handlers；如需图片上传必须迁移至 `RichTextEditor`。
- **选区捕获与上传中状态（#3780）**：工具栏图片按钮的 handler 在同步阶段（`input.click()` 前）调用 `captureSelection(quill)` 保存当前选区 `{index,length}`；上传成功后 `insertImageAtCursor(quill, url, savedRange)` 按捕获的 `savedRange.index` 执行 `insertEmbed` 并 `setSelection(index+1)`，不依赖异步上传完成后的 `getSelection(true)`（其默认 savedRange 为 0 会把图片插到开头）。上传期间 `RichTextEditor` 渲染 `data-testid="rich-text-upload-overlay"` 覆盖层（文案「上传中...」，覆盖工具栏与编辑区）并在 handler 内阻断重复触发；上传成功/失败/异常后 `finally` 复位上传状态并移除覆盖层；失败仍显式提示「图片上传失败」。`modules` 仍保持稳定引用（#1927）。

## 八、微信支付分与三档押金 UI（#2327 S3/S4；#3163 停用期/启用期口径）

### 8.1 结算页三档

- 乐器全额押金 > 0 时展示全额押金；配置了差额档且用户第二证件已审核（`id_photo_other_verified=true`）时展示「差额押金」拉杆（默认关），展开后可勾选已保存担保人（>=2）并支持本页新增；不合格时不展示拉杆并显示原因「差额押金需先完成第二证件认证」。
- 担保人新增表单口径（#3520 / #3585）：身份证正面/反面 + 第三槽「担保合同*」（不再出现「其他证件*」；上传框内标签「担保合同」；缺失提示「请上传担保合同」）；**担保人三槽（身份证正面/反面/担保合同）均经 `POST /api/upload` 通用上传接口保存**，不得调用 `POST /api/user/id-photo` 或 `DELETE /api/user/id-photo`，不写入/不重置顾客本人身份证/第二证件与实名审核状态，删除仅清本地状态；「担保人信息」区提供「下载担保合同模板」入口（H5 新窗口打开；weapp `Taro.downloadFile` + `Taro.openDocument({fileType:'pdf'})`，失败 `setClipboardData` 复制链接并 toast，不静默）；模板静态路径 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`。
- 担保人新增表单布局口径（#3631）：weapp 端三个上传槽（身份证正面*/身份证反面*/担保合同*）纵向逐行排列、每槽宽度 100%（外层容器 `flexDirection: column`），不得沿用同行 30% 宽布局导致固定 128×80px 上传框互相遮挡；「已选 X/2（需至少 2 位担保人）」为独立 block 行并位于「+ 新增担保人 / − 收起」切换行上方，两行各自 `width: 100%` + `marginBottom: 8px`，不得作为相邻 inline Text 叠放。H5 保持现有同行三槽布局不变。
- 全额押金 = 0 时不展示档位选择，押金显示 ¥0；**零押金资格 = 顾客双证**：`id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 均非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`（`id_photo_other_type` 仅类型标签不参与判定）。提交前对第二证件未审核给出局部提示「零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核」（H5 与 weapp、单件与批量一致）；其余不合格由后端 HTTP 403 / `40301` + `data.reasons` 按 `waiverReasonCopy.mjs` 展示（`id_card_photos_missing`→「请先上传身份证正反面照片」／`face_not_verified`→「需先完成实名认证」／`second_doc_missing`→「请先上传第二证件照片」／`second_doc_not_verified`→「第二证件照尚未审核通过」）。前端局部提示只覆盖第二证件，后端 40301 + reasons 为权威双证资格校验；不再展示任何信用分或旧内部免押资格文案。
- 档位结果随下单提交：`deposit_tier` + `guarantor_ids` + `deposit_credit_path=payscore`。
- 下单返回 `40313`（差额押金第二证件门禁）时以可关闭对话框展示后端原文，不新增全局跳转；资格接口 `load_failed`/未知不得当「不合格」拦截。

### 8.2 支付页「微信信用评测」入口（停用期 / 启用期）

- **停用期（`credit_assessment.enabled=false` / `PAYSCORE_ENFORCE=0`，默认现行口径）**：确认页不展示评测相关文案/入口（差额档副标题为「需 2 位担保人」）；下单后直接进入支付页；支付页不展示「微信信用评测」区块/入口且不拦截支付（`creditGate(..., {assessmentEnabled:false})` → `canPay=true/showEntry=false`）；评测页入口隐藏（停用期不可达）；即使收到 `40320` 也不复活入口。能力位缺失/旧后端按启用处理（`resolveAssessmentEnabled` fail-closed）。
- **启用期（`PAYSCORE_ENFORCE=true` / 能力位 true 或缺失）**：`full` / `reduced` / `zero` 三档一致（`#2418` / `#2980`）：只要 `credit_state != approved`，支付页展示「微信信用评测」入口并禁用支付按钮。`zero` 的 `payscore` 新单同样必须 `approved`（零押金不豁免评测）。
- 入口跳转信用评测页；评测通过后回到支付页，金额与所选档位一致。

### 8.3 信用评测页契约

- 页面只接收 `order_id`（由后端返回 `risk_amount_cents` / `tier`）；不再接收前端传入的 `tier`/风险金额。
- 唯一微信交接点：小程序 `wx.openBusinessView`；H5 暂未启用（见 §8.4）。
- `return_path`：评测完成后返回的站内路径（默认支付页），仅允许站内相对路径。
- 评测标的金额 = 乐器原价（`risk_amount_cents`），不得显示「—」；金额尚未返回（`risk_amount_cents <= 0`）时显示「待微信返回」。
- **「无需评测」终态**（#2980 / #3163）：`requires_assessment=false` 覆盖「停用期三档」与「启用期历史非 payscore 零押金单」；展示「本单无需信用评测，可直接支付」，主按钮为「返回继续支付」，且**不得**自动补建评测。停用期不自动补建评测，`POST /api/orders/:id/credit-assessment` 返回 HTTP 400 / `40002`「信用评测已停用」时展示错误文案与可点「返回订单」出口。
- **失败出口**（#2980）：发起评测失败（`40002` / `502` / 状态拉取失败）时必须提供可点的「返回订单」出口，禁止只留 disabled 按钮。
- `pending` 且未 `approved` 时**不得**展示「返回继续支付」（否则二次死路），该状态只允许拉起评测或返回订单。
- **支付截止提示的可见性（#3072）**：仅「仍需评测且订单仍在支付窗口」（`credit_state` 为 `pending` 或未发起，且 `order_status=reserved`）时展示「请在 HH:MM（约 N 分钟）前完成信用评测与支付，超时订单将自动取消」；`credit_state=approved` / `rejected` / `expired` 与 `requires_assessment=false` 时**不得**再出现该倒计时（`approved` 只保留「评测通过」状态行 + 「返回继续支付」主按钮），因为 `payment_deadline` 在支付成功后并不清空。判定收敛在 `frontend-mobile/src/utils/creditFlow.mjs::shouldShowPaymentDeadlineHint`（页面禁止内联第二份状态门槛）。

### 8.4 H5 / weapp 差异

- **停用期（`PAYSCORE_ENFORCE=0` / `credit_assessment.enabled=false`）**：两端均不进入评测页（提交订单后直接进支付页）且均不展示评测入口/文案；**启用期**沿用以下既有 H5/weapp 差异（见 `docs/cases/h5-weapp-differences.md`）。
- weapp：小程序内通过 `wx.openBusinessView` 拉起支付分服务单。
- H5：`jweixin` + 微信 JSAPI 的支付分拉起**待 v2（D6）**，当前 H5 不展示支付分入口；微信外浏览器不支持时降级为普通支付并提示。
- 两端差异登记见 `docs/cases/h5-weapp-differences.md`。

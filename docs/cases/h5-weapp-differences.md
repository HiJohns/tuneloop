# H5 与微信小程序：可被接受的功能实现差异（Acceptable Platform Differences）

> **强制同步要求**：本文件是 H5（`wx.cadenzayueqi.com`）与微信小程序（weapp）之间「**可被接受的功能实现差异**」的**唯一权威清单**。
> 任何开发/调试/评审中，若发现某处 H5 与 weapp 的实现差异**未被本文件覆盖**，**必须先更新本文件**（新增条目或明确判定为"真分歧"并建收敛 Issue，关联 #2172），**再**继续实现。
> 违反此要求 = 静默引入平台差异，视为缺陷（呼应 AGENTS.md 的「文档先行」与「流程可达性审计」原则）。

## 0. 术语

| 端 | 域名/载体 | 代码库 |
|----|-----------|--------|
| **H5** | `wx.cadenzayueqi.com`（**非微信手机浏览器**，如 Safari/Chrome） | `frontend-mobile`（Vite H5） |
| **weapp** | 微信小程序（微信内） | `frontend-mobile`（Taro weapp） |
| **PC** | `web.cadenzayueqi.com`（桌面管理后台） | `frontend-pc` |

> 一致性范围：**H5 ↔ weapp**（同一 `frontend-mobile` 双端编译）。PC 与移动端功能集不同属**另一维度**的合理差异，不在本清单的强制范围（如涉及需另行评估）。

## 1. 判定口径

- **可被接受差异（本清单）**：由平台机制**必然导致**、且用户可感知**结果等价**（H5↔weapp 行为等价，见 #2172 D6）。
- **真分歧（不在本清单，需收敛）**：同一业务意图两端**结果不等价**（导航目标不同、一端弹窗另一端静默、刷新时机不等价、入口不一致、样式静默失效、控件不渲染等）→ 建收敛 Issue（关联 #2172）。

## 2. 可被接受差异清单

| # | 维度 | H5（非微信手机浏览器） | weapp（小程序） | 判定依据 |
|---|------|------------------------|-----------------|----------|
| A1 | 登录/身份 | OAuth / 账号密码 / 短信（无微信 JSAPI） | `wx.login` 无感登录 + 微信授权手机号/头像 | 平台能力；**登录后的会话/权限语义须等价** |
| A2 | 支付 | **Native 扫码**（后端 `code_url` 二维码）+ **轮询 `POST /pay/query`** 判定成功（Native 无客户端回调） | **JSAPI**（`Taro.requestPayment` 一键拉起，客户端 success 回调） | 平台能力；**支付结果/订单状态语义须等价、禁止假成功**（#2185）。**H5 必须拿到 `code_url`；服务端返回 JSAPI `prepay_id` 时 H5 无可用支付方式（见 #3401）**；服务端按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关，#3401） |
| A2b | 会员支付两阶段提示 | 无（H5 注册即建号） | 「注册处理中 / 会员已激活，赠点已到账 / 注册成功」等（**两阶段注册 #1663 专属**） | 平台/流程差异；weapp 两阶段注册专属，**H5 不适用**（#2198 登记） |
| A3 | 导航栏/返回 | 浏览器地址栏；无系统返回 → **页内补 `←`** | 系统导航栏 + 原生 `←` + 手势返回 | 平台 UI；**标题文案与返回目标须一致** |
| A4 | 导航机制 | react-router（无动画） | `switchTab`（tab，无动画）/ `navigateTo`（滑入） | 机制差异；**tab 集合与 active 判定须一致** |
| A5 | 生命周期刷新 | 无 `useDidShow` → `visibilitychange`/路由/轮询 | `useDidShow`（切前台/返回触发） | 机制差异；**"何时刷新"须语义等价** |
| A6 | 扫码 | 无原生 → 手动输入 / 摄像头 | `scanQRCode` 原生 | 平台能力 |
| A7 | 相机/相册 | `<input type=file>` | `chooseImage` 原生 | 平台能力；上传结果语义等价 |
| A8 | 定位 | 浏览器 geolocation（HTTPS+授权） | 微信授权定位 | 平台能力 |
| A9 | 分享/传播 | 无原生分享；微信内 JS-SDK 或复制链接 | `onShareAppMessage` 卡片 | 平台能力 |
| A10 | 样式/渲染 | 标准浏览器（伪类/透明度/任意值全支持） | 无伪类/透明度/`backdrop-filter`；`<rich-text>` 图片受限 | 引擎差异；**须遵守 #1831 禁区、#1907 富文本红线** |
| A11 | 入口/深链 | URL（任意渠道可打开） | 小程序码 / 分享卡片 | 载体差异 |
| A12 | 通知 | 无（或短信/公众号模板） | 订阅消息 | 平台能力 |
| A13 | 文件落地 | 下载 / 长按保存 | `saveImageToPhotosAlbum` | 平台能力 |
| A14 | 沉浸式首页 | H5 实现 | weapp 自定义导航 + 胶囊对齐 | 视觉机制不同（#1510）；**数据/导航/交互行为须一致** |
| A15 | 平台层能力分支 | `platform/browser.js` | `platform/index.weapp.js` | 抽象层实现差异（导出须对称） |
| A16 | 收货（接收）交互 | **独立收货页** `StaffReceiveConfirm`（`/staff/receive`） | 订单详情**内联**收货 + 拍照 | 机制不同；**收货结果/图证流程须等价**（#2191 核对） |
| A17 | 退款结果呈现 | 跳**退款页** `/payment?type=refund` | 结果 **Toast** 提示 | 机制不同；**退款结果须可见且一致**（#2191 核对） |
| A18 | 续提回填范围（#2041 `resume_pending`） | 回填**续航天数 + 优惠码** | 仅回填**续航天数**（weapp Checkout 无优惠码功能） | 功能差异；续提核心（天数/失效校验/清理）两端须一致（#2201） |
| A19 | 登录/资料完善页归属（#2244/#2300/#3864） | 无独立 weapp-only 登录/资料完善路由；H5 注册页使用协议同意流，H5 OAuth 登录无协议勾选 | `pages-weapp/login`（登录页，无强制协议勾选/无 15 秒同意流，微信/账密登录不因协议阻断）、`pages-weapp/profile-complete`（首次注册/补全，使用 15s 显性阅读同意流） | 页面归属/流程差异；仅首次注册/补全场景要求必选同意（两端等价）；登录页两端均不得强制阅读协议或阻断登录（#3864） |
| A20 | 支付分信用评测拉起（#2327 S4 / #2352 / #3163） | **独立评测页** `/credit-assessment?order_id=…`（进入即拉起 `jweixin.openBusinessView`，需 APIv2 JS-SDK 签名，未配置时提示改用小程序；微信外浏览器降级为不可拉起） | **独立评测页** `pages-weapp/credit-assessment/index?order_id=…`（拉起 `wx.openBusinessView`，`businessType: 'wxpayScoreUse'`） | 机制不同（A15 平台层能力分支）；**启用期（`PAYSCORE_ENFORCE=true`）**两端流程等价：确认页不含评测 → 提交订单后进入评测页（标的=乐器原价）→ 支付页；**停用期（`PAYSCORE_ENFORCE=0` / `credit_assessment.enabled=false`）**两端均不进入评测页，提交订单后直接进支付页，确认页/支付页不展示评测入口/文案（#3173）；评测页 URL 用于支付分申请（S0 #2328）；**mock / 缺 package / 未签名时两端都不得伪造拉起成功**（#2328 联调） |
| A21 | 首页价格排序回顶（#2355） | `ScrollView` ref 设 `scrollTop=0` | 顶部 spacer `id="home-list-top"` + `scrollIntoView`（nextTick 设置） | 机制不同；**三态/价格口径/服务端排序取数（`sort=price_asc\|price_desc`，50/页无限滚动）/默认分页/失败回退语义两端须一致** |
| A22 | 合并后设置登录账号（#2446 / #3546） | 无独立页面（员工 PC 后台登录使用账号密码；H5 无此流程） | `pages-weapp/credentials`（weapp-only）；入口位于个人资料页内（#3546），仅员工上下文且 `needs_credentials=true` 时显示，纯顾客不显示 | 页面仅服务员工 PC 登录凭据设置；**不改变 H5 顾客资料/密码流程**，无 H5 对等入口（#2446 D4 / #3546） |
| A23 | 「我的」身份徽标（#2502） | 姓名下一行显示 `商户名 · 网点名 · 职位`（`pages/Profile.jsx`） | 同 H5 同文案（`pages-weapp/Profile.jsx`），另有多身份顾客「顾客」徽标 | 员工身份徽标两端同文案、同顺序、同回退（缺项只显示剩余项）；**weapp 顾客徽标 H5 无**（weapp 由登录点上下文列表额外展示「顾客」徽标；H5 已支持多登录点入口与 `/account-select` 切换，#3792，见 A37）→ 可接受差异 |
| A24 | 首页默认分类的来源（#3080） | URL 同步：默认分类不写 `?category_id=`，主动点分类才写入，刷新/后退可恢复；失效 id 回落默认分类 | 无 URL：显式分类存页面实例 state，`switchTab` 返回保留已选、`reLaunch` 重新解析默认分类 | 机制不同；**两端用户可见语义一致**：首项 = 第一个一级分类（无「全部」）、默认落点同一个分类、分类未就绪不发列表请求、失败回退全库 + `分类加载失败`、空态三文案（`暂无分类` / `该分类暂无可用乐器` / `暂无乐器`）、二级「全部」保留 |
| A25 | 成员添加/邀请（v2 #3122） | 无入口（PC 后台 `/staff` 专有） | 无入口 | **无差异**：成员添加/邀请只在 PC 管理后台；IAM 邀请邮件设密码走 IAM 页面（浏览器/微信内均可打开）；受邀人接受邀请在两端「我的 → 系统消息」（`GET /user/invitations/pending`），语义一致 |
| A26 | 注册时填写的收货地址落库路径（#3313） | 注册成功后前端独立 `POST /api/user/addresses`（`is_default: true`）；失败弹窗「收货地址保存失败…」，注册不回滚 | 表单 `address` 随会话存 `form_data`，**支付回调建户事务内**由后端写 `user_addresses`（`recipient_name`/`phone` 取表单并回退本地用户；`province`/`city`/`detail` 必填，`district` 可空；`user_id+recipient_name+phone+detail` 去重；首条为默认；失败仅写审计 `registration_address_persist_failed`，不阻断建户） | 机制不同（前端补一次 POST vs 后端事务内落库）；**两端用户可见语义一致**：注册完成后收货地址可用、首条地址为默认、重复填写不产生重复行 |
| A27 | 定高滚动容器（#3377） | 会员中心 / 注册 / 发票：根或内部 ScrollView 自身定高（`h-screen` / `calc(100vh - Npx)`），H5 由 Vite 打包后 `ScrollView` = `div`（`src/taro-shim.js`），必须显式 `overflowY: 'auto'` 才在框内滚动 | 原生 `ScrollView scrollY` 自带框内滚动（`pages-weapp/membership` / `pages-weapp/invoice` 共用同一 `.jsx`；注册页为 H5 专有） | 打包链路机制差异；**两端用户可见结果须等价**：内容在框内滚动、页首 Tab 与 `position: fixed` 底条不随内容滚走；weapp 副本不加 `overflowY` |
| A28 | 下单页固定底栏的内容区留白（#3371 weapp / #3369 H5） | 由固定 `pb-44`（单件）/ `pb-36`（批量）承担；**批量结算已由 #3369 收敛**为运行时测量（`computeBarClearance`，输入 `measuredHeight = 底栏 offsetHeight`、`fallback = 144`）并写入滚动容器 `paddingBottom`（`pb-36` 保留下限/兜底），单件 `pb-44`(176) ≥ 320px 下底栏 156 保持固定；H5 批量滚动容器还须显式 `overflowY: 'auto'` + `flex: '1 1 0%'` + `minHeight: 0`（与 A27 同源） | 运行时测量底栏实际高度，留白 = `max(实测 + 16, 176/144)`；单件载体 = 根容器 `paddingBottom`，批量载体 = 滚动内容末尾 spacer（`data-testid="checkout-batch-bottom-spacer"`） | 机制差异（H5 用 DOM `offsetHeight` 测量 / weapp 用 `Taro.createSelectorQuery` 实测 + 纯函数 `computeBarClearance`），两端留白算术同源；**两端用户可见结果等价**：320/375 宽下「详细地址」「邮编」均可滚动到达并输入，底栏不遮挡；H5 侧差异仅为载体与测量机制 |
| A29 | `ScrollView` 触底事件 `onScrollToLower`（#3372） | `ScrollView` 是 `src/taro-shim.js` 的 `forwardRef` 组件：用 `onScroll` + 距底 ≤ `lowerThreshold`（默认 50px）合成 `onScrollToLower`；未触底、`scrollHeight ≤ 0`（不可测量）不回调；同一 `(scrollTop, scrollHeight, clientHeight)` 只回调一次（位置/高度变化后重新武装） | 原生 `bindscrolltolower`（`lowerThreshold` 默认 50px，prop 优先） | **语义等价**（可接受差异）：阈值同为 `lowerThreshold` 默认 50 且 prop 优先、未触底不回调、不可测量不回调；H5 额外做同位置去重（`scroll` 事件 ~60Hz 而页面守卫是异步 state，不去重会连跳两页），不改变用户可见结果 |
| A30 | 横向滚动容器 `ScrollView scrollX`（#3381） | `ScrollView` 是 `src/taro-shim.js` 的 `forwardRef` 组件：`scrollX` 为真时合并横向 overflow 契约 `overflowX: 'auto'` + `overflowY: 'hidden'` + `-webkit-overflow-scrolling: 'touch'` + `maxWidth: '100%'`（调用方 `style` 在后可覆盖），并保留 `data-scroll-x="1"` 定位标记；容器成为自身可横向滚动的视口，内容 `whitespace-nowrap` 不撑宽页面 | 原生 `<scroll-view scroll-x>` 自带横向滚动，内容不收缩、页面不因内容撑宽，纵向不滚动 | **语义等价**（可接受差异）：内容不收缩、页面不被撑宽、容器可横滑、纵向容器不受影响；`scrollY` 路径不注入横向契约，页面层禁止手写 `overflowX` |
| A31 | 人脸采样上传离开/取消/恢复（#3491/#3605；A30 已被 #3381 占用，行号顺延） | H5 单次 multipart 上传：无上传进度百分比事件，用 `AbortController` 取消；离开/取消保留 marker（无本地 File 可复用，`videoPath=''`），返回靠状态查询 + 重新采集/仅提交照片；`video_saved=false` 持久提示「视频保存失败，仅照片已提交」+「重试视频」（仅 video + `batch_id` 追加）或「仅提交照片」 | weapp 分离上传：显示进度百分比 + 「取消上传并返回」；保留本地临时视频路径，返回可在恢复面板「继续上传视频」（带 `batch_id` 追加既有批次） | 机制差异（平台能力差异，可接受）；**用户可见结果等价**：两端编辑资料在 `pending_review + 不完整批次` 时均提供「查看实名认证进度」入口进入核身页；两端上传中均显示「可离开本页」且禁止强制停留文案、可取消、返回重新查询 `latest_batch.has_image/has_video`、未完成显式展示「实名认证上传未完成」并提供续传/「重新采集」/「仅提交照片」；恢复面板在 marker 缺失/本地路径不可用时两端均显示「原视频临时文件已失效，请重新采集视频或仅提交照片。」并保留「重新采集」「仅提交照片」（weapp 保留临时视频路径时额外提供「继续上传视频」）；查询失败显示「上传状态查询失败，请重试」、不得静默失败 |
| A32 | 会员费支付装载与定价（#3400） | 支付页 `/payment?type=membership&amount=<分>` 由**客户端**从跳转方传入的分值装载明细（不调 `/pay/calculate`，后端不支持该 type），prepay 走 **Native 扫码**（`code_url` + `/pay/query` 轮询） | 支付页由**客户端**装载 `Amount`（两阶段 session 返回的分值）+ JSAPI 拉起 | 机制不同（Native vs JSAPI）；**两端用户可见语义一致**：会费金额由**服务端**定价（`system_settings.membership_fee` 元→分，客户端 `amount` 仅展示）、缺金额一律终止态（不发明价格）、明细为「入会费 + 合计」 |
| A33 | 担保合同模板下载（#3520） | 点击「下载担保合同模板」→ `window.open(url, '_blank')` 新窗口打开/下载静态 PDF | 点击「下载担保合同模板」→ `Taro.downloadFile` 获取临时文件 → `Taro.openDocument({fileType:'pdf'})` 打开；失败（含 downloadFile 域名未白名单）→ `Taro.setClipboardData({data:url})` 复制链接 + toast 提示，不静默 | 平台机制差异、**两端用户可见结果等价**：均可取得模板或可访问链接，失败显式提示；模板路径 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf` |
| A34 | 注销账号页密码框（#3614） | H5 保留可选登录密码输入框（占位「登录密码（微信登录账户可留空）」）做额外二次确认 | weapp 不显示密码输入框，避免小程序注册用户无用户可感知密码/不知道密码形成注销死胡同 | 可接受平台差异（Owner Decision 2026-12-18）；两端均不展示确认输入框、均只读展示脱敏手机号（`GET /api/users/me`）+ 确认提示、点击「注销账号」先经平台二次确认弹窗（H5/weapp 均使用 `dialog.confirm`，标题「确认注销账号」，确认按钮「确认注销」），确认后提交（weapp `{}`，H5 可带可选 `password`） |
| A35 | 确认订单页担保人表单布局（#3631） | 三上传槽保持现有同行 `flex gap-2` + 三个 `flex-1` 包装；「已选」位于担保人信息区顶部 | weapp 三上传槽纵向逐行（容器 `flexDirection: column`、每槽 `width:100%`），「已选 X/2…」独立 block 行位于「+ 新增担保人 / − 收起」切换行上方 | 平台渲染差异（weapp `<text>` 默认 inline、上传框固定 128×80，30% 同行容器会遮挡）；两端功能/交互语义等价：三槽可见可点、上传/删除/预览/保存与 ≥2 位选择逻辑一致，H5 不回归 |
| A36 | 底部系统安全区（#3700） | H5 使用 CSS `env(safe-area-inset-bottom)` + `viewport-fit=cover` 避开底部安全区 | weapp 由平台层从 `getWindowInfo`/`getSystemInfoSync` 的 `safeArea`/`safeAreaInsets` 运行时计算 bottom inset，经 `PageShell` 下发 CSS 变量 `--safe-area-bottom` 与平台 helper 供 `BottomNav`/固定底栏消费 | 机制不同（可接受），两端用户可见结果等价：经典三键导航时自定义 TabBar/固定操作区位于系统导航栏上方、图标文字可见可点；手势导航无多余空白；禁止硬编码机型像素 |
| A37 | 多登录点切换入口与 `/account-select` 范围（#3792 / #3805） | H5 个人中心入口仅当前账号多登录点（`GET /api/auth/login-contexts` 返回 `contexts.length > 1` 且非游客；单登录点/游客/加载中/请求失败隐藏）；H5 `/account-select` 只展示当前账号登录点（复用共享纯函数排序与徽标），切换走 `POST /api/auth/login-select` bearer 模式；无微信绑定分区、用户名密码登录、注册为顾客入口 | weapp 入口与 H5 同口径（#3805）：已登录非游客且 `GET /api/auth/login-contexts` 返回 `contexts.length > 1` 显示；已登录 `/account-select` 同样只展示当前账号登录点（不调用 `wx-accounts`、无微信绑定分区、无用户名密码面板、切换走 `POST /api/auth/login-select` bearer 模式）；未登录 weapp 登录流程的微信绑定账号列表（#1639）与「注册为顾客」、登录页（微信一键登录 + 用户名密码登录，游客态 Profile 与注册页可达）保留为平台登录机制差异 | 已登录切换语义两端一致（#3805 Owner 裁定 A：职责分离）；剩余平台机制差异仅限未登录登录流程（H5 OAuth vs weapp 微信 JSAPI/账密登录页），可接受 |
| A38 | 实名认证五场景与上传/提交分离（#3876，2027-01-01 定稿） | 与 weapp 共用 `EditProfile.jsx` / `FaceVerify.jsx` / `FaceCaptureUploader.jsx` / `VerifyWarningBar.jsx`：上传只存草稿，显示「提交认证」CTA 调用 `POST /api/user/identity/submit`；五场景文案/跳转一致；场景4 审核中文案不含「未提供」；审核后清理快照状态保持 | 同 H5（共享 .jsx + platform 抽象，无 weapp 专属分支；Taro 组件渲染，无原生 HTML 交互控件） | **无新增可接受差异（两端等价）**；H5↔weapp 行为断言由 R6 渲染测试与构建探针共同覆盖（同一组件两平台 mock） |

### 2.1 已核对一致的行为（非差异，登记防回归）

| 行为 | H5 | weapp | 依据 |
|------|----|-------|------|
| 推广/分享二维码落地 | **首页**（`/?ref=<code>`，落地存 `ref_code`） | **首页**（小程序码 `scene=ref=<code>`，首页 `useDidShow` 捕获） | 两端均**落首页、落地即捕获邀请码、注册时消费**（#2203）；禁止改回"落注册页" |
| 支付 provider 选择（#3401） | 浏览器（H5/PC）恒 Native 扫码（`code_url` + `/pay/query` 轮询），与 openid 是否存在无关；prepay 请求声明 `x-client-platform: h5` | 小程序恒 JSAPI（缺 openid 显式 `40002`，不静默降级 Native） | 服务端 `payProviderFor(isMiniProgram, openid)` 单一判定：`!isMiniProgram → native`、`isMiniProgram && openid=="" → reject`、否则 `jsapi`（#3401） |
| 下单页 D1 物流费提醒 | 单件 `/checkout?id=` 与批量 `/checkout` 均显示；批量按合计有效押金判定 | 同 H5（双副本同构） | 两端单件/批量同文案、同判定（#2299；`docs/spec/ui/ui.md` §2.22） |
| 维修服务支付成功落地（#3405） | `navigate('/repair-service-detail?order_id=…')`（`pages/Payment.jsx` `afterPaySuccess`） | `Taro.redirectTo('/pages-weapp/repair-service-detail/index?order_id=…')`（`pages-weapp/payment/Payment.jsx`，#2115） | 两端结果等价：回维修单详情、可继续寄出/查看时间线与补缴，**不落租赁口径成功页 `/success`** |
| 首页价格排序实例缓存与失效 | 缓存放组件实例 `useRef`；离开即卸载 → 重挂载天然失效 | 同样放实例 `useRef`；返回页面（`useDidShow` 非首次）先 `clear()` 再重取 | 两端等价：键 `tenant\|category_id`、TTL 60s、LRU 3、命中 0 请求（#2993）；陈旧上界 ≤60s，返回页面立即失效 |
| 本地会话存储的环境隔离（#3230） | localStorage 按 **origin** 天然隔离（`prewx` 与 `wx` 不同域，互不可见） | Taro Storage 按 **appid** 共用，故按构建期 `TARO_APP_API_BASE_URL` 派生 **键命名空间**（`pre:` / `prod:` / `<host>:`；`default`（本地 dev/jsdom 单环境）不加前缀，沿用 legacy 无前缀键名） | 两端等价：同一浏览器/同一 appid 下，预生产与生产的 `token`/`refresh_token`/`login_context(s)` 互不覆盖；升级前未加前缀的身份键一次性清理（需重新登录一次），非身份数据（购物车/搜索历史）同样随命名空间隔离、旧未加前缀值一次性不可读（#3230 R1/R2） |
| 支付页订单标识键（#3399） | 入口一律传 `id=<维修单id或订单id>`（`MessageDetail` 的 H5 分支与 `RepairServiceDetail` 各入口一致） | 入口同样传 `id`；weapp 支付页兼容层另接受历史别名 `order_id`（`options.id` \| `options.order_id`） | 两端用户可见行为等价：同一业务传同一个键、载入同一份 `/pay/calculate` 数据（#3399 收敛键名分裂；H5 不接受 `order_id`） |
| 维修服务单补缴支付明细（#3399） | `Payment.renderDetailsBlock` 的 `repair_service` 分支渲染 `details.items` 明细行 + 「合计」（金额取服务端 `items[].amount` / `total`，单位分） | 同语义分支（`pages-weapp/payment/Payment.jsx` 的 `repair_service`，用 Taro 组件渲染同一份服务端数据） | 两端均渲染 items + 「合计」（此前 H5 明细块整块空白，#3399 收敛） |
| 个人中心会员等级行与会员中心入口（#3791） | 员工/商户/网点登录点不显示会员等级行与会员中心入口；顾客登录点仍显示（`!isStaff` 门控） | 同 H5（#2117 门控）：员工上下文隐藏、顾客显示 | 两端一致：H5 员工上下文泄漏会员等级行已收敛（#3791），登记防回归 |
| 我的租赁筛选交互/选项/文案（#3790） | 主 Tab `进行中/已完成` + 二级横向 chips（进行中：全部/未支付/待发货/已发货/租赁中/已超期/归还中；已完成：全部/已完成/已取消/已归还/已过户） | 同 H5（共用 `LeaseFilterBar` + `leaseFilters.mjs`） | 两端一致：选项/顺序/文案/DOM 逐项相同，`?status=reserved/in_lease/completed/transferred` 同一映射，切 Tab 重置「全部」，横向筛选条不撑宽页面（#3381 契约）；旧 weapp 单 Picker「全部订单」已移除 |
| 我的金刚区租赁入口文案（#3804） | H5 顾客金刚区（含 weapp 访客 `isGuest` 灰态 3 项）统一显示 `租赁中`，点击进入 `in_lease` 筛选（`/my-leases?status=in_lease` / `/pages-weapp/my-leases/index?status=in_lease`）并高亮 `租赁中` | 同 H5（`pages-weapp/Profile.jsx` 顾客入口与访客灰态分支同步改名） | 两端一致：由 `服务中` 统一为 `租赁中` 以对齐 #3790 筛选文案，登记防回归 |

| 实名认证五场景/合并提交/审核清理等价（#3876） | H5 与 weapp 共用同一 `EditProfile` / `FaceVerify` / `FaceCaptureUploader` / `VerifyWarningBar`；上传草稿、显式提交 CTA、五场景文案与门禁、场景4 不出现「未提供」、审核后快照状态保持 | 同左（同一 .jsx，platform 抽象差异不改变用户可见语义） | 两端等价断言（R6 渲染测试以 H5/weapp 平台 mock 双跑）；禁止引入真分歧 |
## 3. 覆盖判定流程（每次平台差异相关改动）

1. 问：该差异属于 §2 中的哪一条？→ 属则**无需收敛**（引用条目号）。
2. 不属于 §2 且两端**行为等价** → 补登 §2 新条目（含判定依据）。
3. 不属于 §2 且两端**行为不等价** → **真分歧**：在本文件「§4 已知真分歧/收敛中」登记 + 建收敛 Issue（关联 #2172）。
4. 结论写入对应 Issue/PR 说明。

## 4. 已知真分歧 / 收敛中（动态维护）

| 项 | 描述 | 关联 |
|----|------|------|
| C1 | H5 支付能力缺口（现状「暂不支持」→ 走 Native 二维码） | #2185 |
| C2 | ~~`user-warnings` 仅 H5 有（weapp 无）~~ **已决**：判定为 PC 后台功能，H5 端已移除（weapp 本无） | #2186 已清理 |
| C3 | 双实现页漂移（Home/Profile/Checkout/MyLeases/Detail/Success）；MyLeases 筛选交互已收敛（#3790），其余页面漂移仍待 D1 | 见 D1 收敛 Issue |
| C4 | ~~H5-only 功能是否补到 weapp~~ **已决**：`lease-history`/`my-contracts`/`site-detail`/`transit-workflow` 确认为孤儿 → H5 移除（#2187–#2190）；`staff-order-detail` → 向 weapp 看齐（#2191） | #2187–#2191 |
| C5 | ~~H5 批量结算缺 D1 物流费提示~~ **已收敛**：两端 `BatchCheckout` 均补齐（按合计有效押金判定）；weapp 批量此前同样缺失，现与 H5 单件/批量一致 | #2299 已修复 |
| C6 | ~~`scrollX` 横向滚动容器缺 `overflowX`（`MyLeases` 子筛选条内容超宽 → 撑开页面且无法横滑；与触底事件侧不同族，属容器 overflow 族）~~ **已收敛**：`taro-shim.js` 的 `ScrollView` 在 `scrollX` 为真时合并 `overflowX: 'auto'` + `overflowY: 'hidden'` + `-webkit-overflow-scrolling: 'touch'` + `maxWidth: '100%'` 横向契约，调用点零改动，页面不再被撑宽且可横滑（#3381） | #3381 已修复 |
| C7 | ~~H5 会员费支付页缺 `membership` 装载分支~~ **已收敛（#3400）**：H5 支付页补会员费装载分支（分值契约 + 缺金额终止态），prepay 给浏览器/Native 回退（`code_url`），非 session 会费改服务端定价；weapp 仍 JSAPI（有 openid） | #3400 已修复 |
| C8 | ~~会员费权益卡差异~~ **已收敛（#3402）**：两端统一渲染共享组件 `MembershipBenefitsCard`（同文案、同服务端数值源 `GET /api/user/points/balance` 的 `membership_gift_points` + `max_pay_ratio`、同回退口径「缺值隐藏数值行 + 显式 warn」），不再硬编码 99/0.3，也不再请求不存在的 `/user/points` | #3402 已修复 |
| C9 | ~~H5/PC 支付页拿到 JSAPI prepay_id 时无可用支付方式（服务端按 openid 而非客户端能力选 provider）~~ **已收敛（#3401）**：单一口径 payProviderFor 按客户端能力选 provider（weapp=JSAPI；H5/PC=Native，与 openid 无关），H5 支付页声明 x-client-platform: h5 且对 JSAPI 参数显式失败不假成功 | #3401 已修复 |

## 5. 维护

- 责任人：任何改动触及 H5↔weapp 差异的开发/评审。
- 更新时机：发现未覆盖差异时**先改本文件**（见顶部强制要求）。
- 关联：`scripts/h5-weapp-parity.sh`（机械快照）、`docs/topics/h5-weapp-parity.md`（白名单+快照）、Issue #2172（一致性 umbrella）。

## 6. 微信支付分拉起（#2327）

| 维度 | H5（`wx.cadenzayueqi.com`） | weapp | 判定 |
|---|---|---|---|
| 拉起 API | `jweixin` + `openBusinessView`（待 v2/D6） | `wx.openBusinessView`（`platform/index.weapp.js`） | 可接受差异（H5 待实现） |
| 入口展示 | 启用期暂不展示支付分入口（D6）；停用期 (`PAYSCORE_ENFORCE=0` / `credit_assessment.enabled=false`) 隐藏 | 启用期 `reduced`/`zero` 未 approved 时展示「微信信用评测」；停用期 (`PAYSCORE_ENFORCE=0` / `credit_assessment.enabled=false`) 隐藏（两端停用期均不展示评测入口/文案，下单后直接进支付页） | 可接受差异（停用期两端一致隐藏；启用期沿用既有 H5 限制） |
| 微信外浏览器 | 不支持支付分，降级普通支付并提示 | 不适用 | 可接受差异 |

- H5 启用支付分前必须完成公众号 JSAPI/APIv2 密钥配置与真机验证；在此之前不得在 H5 展示「微信信用评测」按钮。
- 任何新增差异必须先登记本文件（AGENTS.md 强制同步要求）。

## 7. 内部滚动容器（#3370）

| 维度 | H5（`wx.cadenzayueqi.com`） | weapp | 判定 |
|---|---|---|---|
| 滚动原语 | `@tarojs/components` → `src/taro-shim.js`，`ScrollView` = 普通 `div`（`vite.config.mjs` 的 alias 生效于生产构建） | 原生 `<ScrollView scrollY>` 自带滚动 | 机制差异（可接受） |
| 必要写法 | 容器自身显式 `flex: '1 1 0%'` + `minHeight: 0` + `overflowY: 'auto'`，缺一不可滚（根层 `h-screen overflow-hidden` 会裁掉溢出） | 仅需 `scrollY`；同一内联样式在 weapp 端中性 | 机制差异（可接受） |
| 用户可见结果 | 内容区可滚动，页首与常驻底栏不动 | 同左 | **必须等价** |

- 族清单与逐页分诊的单一来源：父单 #3370；首个落地页 `/checkout` 见 #3369；购物车 `/cart` 与我的 `/profile` 见 #3373。
- **不**改动 §2 的 A 行表格（A25 由 #3369 认领）。

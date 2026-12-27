## Accepted Plan (Rev 1)

Issue: #3765 — [Follow-up of #3612] [Bug][H5] 非入口 H5 页面缺少统一标题栏与返回按钮（平台规则/注销账号等）
Checks-Index: v1
Tags: bug, status:todo, ui, frontend, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js,ui,frontend,status:todo" --files "frontend-mobile/src/components/H5PageHeader.jsx,frontend-mobile/src/pages/Setting.jsx,frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/src/pages/Invoice.jsx,frontend-mobile/src/pages/ReturnSettlement.jsx,frontend-mobile/src/pages/profile/edit/index.tsx,frontend-mobile/scripts/page-smoke/h5-page-header-3765.test.jsx,frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx,scripts/verify-3765.sh,docs/evidence/3765/plan.md,docs/evidence/3765/R1-h5-header-component.txt,docs/evidence/3765/R2-h5-header-pages.txt,docs/evidence/3765/R3-header-convergence.txt,docs/evidence/3765/R4-regression-build.txt,docs/evidence/3765/evidence.json,docs/evidence/3765/pre-ready-3765.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`。
> * `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG status:todo`（框架/流程标签，不是 checks 模块，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=fn-contract-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_CHECK` / `SKIP:CHECK_NOT_SELECTED`：`frontend-ui-interaction-check` 与 `render-smoke-check` 由 R1/R2 的真实 `render(` + `fireEvent` + `screen` 渲染断言承担；`frontend-diag` / `diag-feasibility` 本单是静态视觉缺口而非 JS 运行时错误或 console 诊断；`i18n-scan` 只复用既有 `t()`/中文标题常量，不新增 locale 分支；`presentation-contract` 仅新增单一展示组件 `H5PageHeader`，无 section/locale/export 体系扩展；`api-path-check` / `contract-check` 本单不新增/不修改任何 API 端点、请求/响应结构或后端文件；其余未选模块按不触发处理）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `vitest` / `node` / `npm run build` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e80b5bdd`）

| # | 事实（可复现） | 位置（baseline） | 影响 |
|---|---|---|---|
| F1 | H5 没有系统原生导航栏；部分非入口页完全没有标题栏/返回按钮：`Setting` 直接渲染协议列表、`AccountCancel` 直接渲染注销说明与表单 | `frontend-mobile/src/pages/Setting.jsx:31-49`；`frontend-mobile/src/pages/AccountCancel.jsx:353-380`；`frontend-mobile/src/App-H5.jsx:276-279` | Owner 验收 #3612 反馈的直接缺陷 |
| F2 | 其他缺失标题栏/返回按钮的 H5 非入口页：`Invoice`、`EditProfile`、`ReturnSettlement`、`PaymentComplete`、`RepairPaymentComplete`、`Success`、`Register`、`account-select` 占位页无标题栏；`TransitWorkbench`、`TransitReceive`、`TransitShip`、`StaffOrders` 有标题但无返回按钮；`MembershipCenter` 的返回用 `window.history.back()` 且图标/样式与其它页不一致 | `Invoice.jsx:56-64`；`pages-weapp/profile/edit/EditProfile.jsx:415-425`；`ReturnSettlement.jsx:95-110,233-260`；`PaymentComplete.jsx:37-68`；`RepairPaymentComplete.jsx:23-50`；`Success.jsx:15-35`；`Register.jsx:177-183`；`pages/account-select/index.tsx:10-25`；`TransitWorkbench.jsx:64-72`；`TransitReceive.jsx:103-110`；`TransitShip.jsx:59-66`；`StaffOrders.jsx:208-214`；`MembershipCenter.jsx:158-164` | 需求「所有 H5 页面都应有标题栏；非入口页左上回退按钮」未满足，且存在多处重复手写 |
| F3 | 现有 H5 页面各自手写标题栏，样式/返回字形（`‹` / `❮` / `<` / `ArrowLeft`）/高度/安全区/左右对齐至少有 5 套；共享组件不存在 | `grep -n "!env.isMiniProgram && ("` 命中 30+ 页面；`pages/About.jsx:48-54`、`pages/ContentPage.jsx:122-129`、`pages/MembershipCenter.jsx:158-164`、`pages/CreditAssessment.jsx:245-251`、`pages/InvoiceConfirm.jsx:109-114` 等 | 需要单一 `H5PageHeader` owner 收敛，避免继续复制 |
| F4 | 既有测试锚点依赖两个细节：丢失记录/技术详情滚动测试通过 `textContent === '‹'` 找返回控件（`h5-scroll-loss-3375.test.jsx:116`、`h5-scroll-tech-3374.test.jsx:287,338`）；Cart 的 weapp 自定义 `navigationStyle: custom` 头部有胶囊避让断言 `cart-header-2616.test.jsx` | `frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx:113-117`；`frontend-mobile/scripts/page-smoke/h5-scroll-tech-3374.test.jsx:280-292`；`frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx:35-125`；`frontend-mobile/src/pages-weapp/cart/index.config.ts` | `H5PageHeader` 的返回控件必须保留叶子文本 `‹`；Cart 的 weapp 分支必须保持原胶囊头部不被误改 |
| F5 | weapp 页面标题权威在 `pages-weapp/<page>/index.config.ts`；其中 `setting` =「协议」、`receive-confirm` =「收货确认」、`return-confirm` =「归还物流」，而 H5 现状分别为无标题/「确认收货」/「归还乐器」；另 `instrument-loss-manage` weapp =「乐器丢失 / 恢复」而 H5 =「丢失记录」，`RepairWorkflow` weapp =「维修」而 H5 =「维修 - {sn}」 | `frontend-mobile/src/pages-weapp/setting/index.config.ts`；`receive-confirm/index.config.ts`；`return-confirm/index.config.ts`；`instrument-loss-manage/index.config.ts`；`repair/index.config.ts`；`frontend-mobile/src/pages/InstrumentLossManage.jsx:95`；`RepairWorkflow.jsx:175` | 需要锁定 H5/weapp 标题一致口径：表内 3 个 config 同步为 H5 现有文案；H5 两处对齐 weapp 文案；动态标题（MyRepairs/Payment）两端同步 |
| F6 | 入口 Tab 页为 `Home`（全屏沉浸搜索）、`Profile`（身份头部）、`Mall`（标题栏）、`MyRepairs` / `TechList`（维修 Tab）；其中 `Mall`/`MyRepairs`/`TechList` 有 H5 标题栏但无返回按钮，`Home`/`Profile` 不是常规标题栏 | `App-H5.jsx:273-296`；`BottomNav.jsx:16-22`；`pages/Mall.jsx:47-53`；`pages/MyRepairs.jsx:506-511`；`pages/TechList.jsx:68-77`；`pages/Home.jsx:426-545`；`pages/Profile.jsx:315-365` | 入口 Tab 页不得出现返回按钮；`Mall`/`MyRepairs`/`TechList` 用 `H5PageHeader` 无 `onBack`；`Home`/`Profile` 保留沉浸式头部 |
| F7 | `pages/Checkout.jsx`/`Detail.jsx`/`MyLeases.jsx`/`Payment.jsx`/`Success.jsx`/`Search.jsx`/`Register.jsx` 是 H5 专用文件；其余共享 `.jsx` 同时被 `pages-weapp/*/index.tsx` 薄壳复用，必须由组件内部 `env.isMiniProgram` 返回 `null` 保证 weapp 不渲染手写栏 | `frontend-mobile/src/pages-weapp/*/index.tsx`；`frontend-mobile/src/platform/browser.js:323-331`；`frontend-mobile/src/platform/index.weapp.js:307-313` | 组件必须内部判断 `env.isMiniProgram`，共享页面零条件重复、weapp 仍只走原生导航栏（`ui.md` §2.1a 规则） |
| F8 | 既有测试基线：`npm run smoke` 已覆盖 100+ page-smoke；其中若干用例按标题文案做页面标记（`ReturnConfirm` 的「归还乐器」、`ReceiveConfirm` 的「确认收货」、`StaffDeliverConfirm` 的「代收货」、`ReturnSettlement` 的「归还申请已提交」等） | `h5-path-param-routes-3390.test.jsx:76,88,107`；`fetch-failure-terminal-3414.test.jsx:329`；`missing-param-terminal-3392.test.jsx:305`；`staff-deliver-confirm-3618.test.jsx:173` | 迁移必须保留这些标题原文/页面标记，不翻转既有断言；R4 全量 `npm run smoke` 做回归 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 统一 H5 页面标题栏组件/样式（标题居中、左侧返回箭头、固定高度/安全区） | 新增单一组件 `frontend-mobile/src/components/H5PageHeader.jsx`：内部 `env.isMiniProgram === true` 时返回 `null`；H5 根节点固定 `height: calc(48px + env(safe-area-inset-top, 0px))`、`paddingTop: env(safe-area-inset-top, 0px)`、`boxSizing: border-box`、白底 + 底边线；左侧 44×44 可点返回区（叶子 `Text` 文本固定 `‹`，`data-testid="h5-page-back"`，`aria-label="返回"`），标题绝对/弹性居中（`data-testid="h5-page-title"`），`onBack` 可选（缺省不渲染返回按钮），支持 `right` 插槽、`testId`/`titleTestId`/`style`/`titleStyle` 覆盖（供 Cart 既有测试契约或特殊右侧操作使用） |
| 平台规则、注销账号等缺失页面补齐 | 见下方完整清单：`Setting`（标题「平台规则」）、`AccountCancel`（「注销账号」）、`Invoice`（「申请发票」）、`EditProfile`（「编辑资料」）、`ReturnSettlement`（「费用更新」）、`PaymentComplete`（「支付完成」）、`RepairPaymentComplete`（「支付完成」）、`Success`（「支付成功」）、`Register`（「注册账号」）、`account-select` 占位页（「选择账户」）全部渲染 `H5PageHeader` + 可用返回按钮 |
| 排查其他 H5 非入口页并收敛，避免重复手写 | 把所有 H5 手写标题栏统一替换为 `H5PageHeader`（见清单）；`TransitWorkbench`/`TransitReceive`/`TransitShip`/`StaffOrders` 补返回按钮；`MembershipCenter` 返回改为 `navigation.safeBack('/profile')`；保留 Cart 的 weapp 自定义导航头部（H5 分支保持现有 #2616 契约，不破坏胶囊测试）与 Home/Profile 入口沉浸头部（见 Decision Lock D2/D3） |
| weapp 继续使用原生导航栏，不重复渲染手写标题栏 | `H5PageHeader` 在 `env.isMiniProgram` 时返回 `null`；所有共享 `.jsx` 只渲染组件不额外分支；weapp `pages-weapp/*/index.config.ts` 仅同步 3 个标题；新增测试在 weapp env 下断言标题栏节点不存在 |
| 验收：列出缺失标题栏页面清单并逐页验证返回按钮可用 | 计划内清单逐页列出；R2 真实渲染测试对 14 个缺失/缺返回页逐页断言标题 + 点击返回触发预期导航（fallback/safeBack），并断言入口 Tab 页无返回按钮；R3 静态审计确认全部迁移页使用单一组件、无遗留手写 H5 标题栏、标题与 weapp config 一致 |
| 验收：回归入口 Tab 页不出现异常返回按钮 | R2 渲染 `Home`/`Profile`/`Mall`/`MyRepairs`/`TechList` 断言无 `[data-testid="h5-page-back"]`；`MyRepairs`/`TechList`/`Mall` 用 `H5PageHeader` 不传 `onBack`；`Home`/`Profile` 不接入 `H5PageHeader` |
| 验收：H5/weapp 同页标题一致 | 清单列出每页标题与 weapp config；`setting`/`receive-confirm`/`return-confirm` config 同步到 H5 既有文案；`instrument-loss-manage`/`repair` H5 对齐 weapp 文案；动态标题 `MyRepairs`/`Payment` 在 weapp 用 guarded `Taro.setNavigationBarTitle` 同步 H5 文案；R3 静态断言逐项比对 |

## 0.1 缺失标题栏 / 返回按钮清单（Owner 验收逐页清单）

> `缺失` = baseline 完全没有 H5 标题栏；`缺返回` = 有标题栏但非入口页无返回按钮；`收敛` = 已有手写标题栏，本次迁入统一组件（保留既有标题与行为）。

| 页面 | H5 路由 / weapp 路由 | 归属 | 分类 | 基线状态 | 计划标题 | 返回动作/fallback |
|---|---|---|---|---|---|---|
| `Setting.jsx` | `/setting` / `pages-weapp/setting/index` | 共享 | 缺失 | 无标题栏无返回 | `平台规则`（weapp config 同步） | `navigation.safeBack('/profile')` |
| `AccountCancel.jsx` | `/account-cancel` / `pages-weapp/account-cancel/index` | 共享 | 缺失 | 无标题栏无返回 | `注销账号` | `navigation.safeBack('/membership')` |
| `Invoice.jsx` | `/invoice` / `pages-weapp/invoice/index` | 共享 | 缺失 | 仅 Tabs，无标题栏 | `申请发票` | `navigation.safeBack('/profile')` |
| `pages-weapp/profile/edit/EditProfile.jsx` | `/profile/edit` / `pages-weapp/profile/edit/index` | 共享 | 缺失 | 无标题栏无返回 | `编辑资料` | `navigation.safeBack('/profile')` |
| `ReturnSettlement.jsx` | `/return-settlement` / `pages-weapp/return-settlement/index` | 共享 | 缺失 | 仅收据+底部返回按钮 | `费用更新` | `navigation.safeBack(orderId ? '/order/' + orderId : '/my-leases')` |
| `PaymentComplete.jsx` | `/payment-complete` / `pages-weapp/payment-complete/index` | 共享 | 缺失 | 仅结果卡+按钮 | `支付完成` | `navigation.safeBack('/profile')` |
| `RepairPaymentComplete.jsx` | `/repair-payment-complete` / `pages-weapp/repair-payment-complete/index` | 共享 | 缺失 | 仅结果卡+按钮 | `支付完成` | `navigation.safeBack('/my-repairs')` |
| `Success.jsx` | `/success` / `pages-weapp/success/index` | H5-only（weapp 独立副本） | 缺失 | 仅结果卡+返回首页链接 | `支付成功` | `navigate('/', { replace: true })` |
| `Register.jsx` | `/register` | H5-only | 缺失 | 仅页内标题文案 | `注册账号` | `navigation.safeBack('/')` |
| `pages/account-select/index.tsx` | `/account-select` | H5-only 占位 | 缺失 | 仅居中占位说明 | `选择账户` | `navigate('/')` |
| `TransitWorkbench.jsx` | `/transit-workbench` / `pages-weapp/transit-workbench/index` | 共享 | 缺返回 | 有标题无返回 | `中转工作台` | `navigation.safeBack('/profile')` |
| `TransitReceive.jsx` | `/transit-receive` / `pages-weapp/transit-receive/index` | 共享 | 缺返回 | 有标题无返回 | `中转收货` | `navigation.safeBack('/transit-workbench')` |
| `TransitShip.jsx` | `/transit-ship` / `pages-weapp/transit-ship/index` | 共享 | 缺返回 | 有标题无返回 | `中转发货` | `navigation.safeBack('/transit-workbench')` |
| `StaffOrders.jsx` | `/staff/orders` / `pages-weapp/staff-orders/index` | 共享 | 缺返回 | 有标题无返回（非 Tab 路由，从 Profile 进入） | `订单管理` | `navigation.safeBack('/profile')` |
| `MembershipCenter.jsx` | `/membership` / `pages-weapp/membership/index` | 共享 | 收敛 | 手写标题+`window.history.back()` | `会员中心` | `navigation.safeBack('/profile')` |

其余 H5 页面收敛清单（标题均保持原文，返回沿用既有 handler；入口页不传 `onBack`）：

| 页面 | 分类 | 标题 | 备注 |
|---|---|---|---|
| `About.jsx` | 收敛 | `关于` | 既有 `goBack` |
| `AgreementSign.jsx` | 收敛 | `t('签署担保协议')` | 既有 `goBack` |
| `Checkout.jsx` | 收敛 | `t('确认订单')` | 两个 H5 分支（单品/批量）都迁移；批量现有「确认支付」统一为「确认订单」与 weapp 一致 |
| `ContentPage.jsx` | 收敛 | `titles[key] || '内容详情'` | `h5Header` 变量继续传给 `TerminalState`；weapp 动态标题已由 `Taro.setNavigationBarTitle` 设置 |
| `CreditAssessment.jsx` | 收敛 | `t('微信信用评测')` | 既有 `nav(-1)` |
| `Detail.jsx` | 收敛 | `乐器详情` | 保留右侧「★ 收藏」插槽 |
| `FaceVerify.jsx` | 收敛 | `人脸识别` | 既有 `goBack`（回 `/profile/edit`） |
| `InstrumentLossDetail.jsx` | 收敛 | `丢失记录详情` | 返回叶子 `‹`（保留 `h5-scroll-loss-3375` 锚点） |
| `InstrumentLossManage.jsx` | 收敛 | `乐器丢失 / 恢复` | 对齐 weapp config；返回叶子 `‹` |
| `InstrumentLossRegister.jsx` | 收敛 | `登记丢失` | 既有 `nav(-1)` |
| `InvoiceConfirm.jsx` | 收敛 | `确认申请` | 既有 `goBack` |
| `Mall.jsx` | 收敛（入口 Tab） | `t('商城')` | 无 `onBack` |
| `MessageDetail.jsx` | 收敛 | `消息详情` | 既有返回 |
| `Messages.jsx` | 收敛 | `消息` | 保留右侧「全部已读」插槽 |
| `MyLeases.jsx` | 收敛 | `我的租赁` | H5-only；既有 `navigate(-1)` |
| `MyRepairs.jsx` | 收敛（入口 Tab） | `isCustomer ? '我的维修服务' : isPureTech ? '维修工作台' : '维修工单管理'` | 无 `onBack`；weapp guarded `Taro.setNavigationBarTitle` 同步 |
| `OrderDetail.jsx` | 收敛 | `订单详情` | 3 个 H5 根分支统一 |
| `Payment.jsx` | 收敛 | `pType === 'appeal' ? '申诉结果确认' : pType === 'payment_shortfall' ? '补缴确认' : isRefund ? '退款确认' : '支付确认'` | H5-only；weapp `pages-weapp/payment/Payment.jsx` 加 guarded `Taro.setNavigationBarTitle` 同步 |
| `ReceiveConfirm.jsx` | 收敛 | `确认收货` | weapp config `receive-confirm` 同步为「确认收货」 |
| `ReceivingInterface.jsx` | 收敛 | `收货确认` | 既有 `navigate(-1)` |
| `ReceivingRepairScan.jsx` | 收敛 | `收货识别` | 既有 `nav(-1)` |
| `Renewal.jsx` | 收敛 | `续期` | 既有 `navigate(-1)` |
| `RepairQuote.jsx` | 收敛 | `维修报价` | 既有 `goBack` |
| `RepairRequestDetail.jsx` | 收敛 | `维修工单详情` | 既有 `goBack` |
| `RepairScan.jsx` | 收敛 | `转出中转处理` | 既有 `nav(-1)` |
| `RepairServiceComplete.jsx` | 收敛 | `创建成功` | 既有 `goBack` |
| `RepairServiceCreate.jsx` | 收敛 | `创建维修服务` | 既有 `goBack` |
| `RepairServiceDetail.jsx` | 收敛 | `维修服务详情` | 2 个 H5 分支统一 |
| `RepairWorkflow.jsx` | 收敛 | `维修` | 对齐 weapp config（原含 SN 的动态标题按静态页标题收敛） |
| `ReturnConfirm.jsx` | 收敛 | `归还乐器` | weapp config `return-confirm` 同步为「归还乐器」；保留既有测试 marker |
| `Search.jsx` | 收敛 | `搜索` | 新增标题栏；原「返回 + 搜索输入 + 搜索按钮」行拆为标题栏 + 下方搜索输入行，保留 placeholder/输入/按钮行为 |
| `ShippingInterface.jsx` | 收敛 | `发货` | 既有 `navigate(-1)` |
| `StaffDeliverConfirm.jsx` | 收敛 | `t('代收货')` | 既有 `navigate(-1)` |
| `StaffInstrumentDetail.jsx` | 收敛 | `乐器详情` | 既有 `navigate(-1)` |
| `StaffInstrumentForm.jsx` | 收敛 | `新建乐器` | 既有 `navigate(-1)` |
| `StaffInstruments.jsx` | 收敛 | `乐器管理` | 既有 `navigate(-1)` |
| `StaffReceiveConfirm.jsx` | 收敛 | `t('接收确认')` | 既有 `navigate(-1)` |
| `TechDetail.jsx` | 收敛 | `维修师` | 既有 `nav(-1)` |
| `TechList.jsx` | 收敛（入口 Tab） | `维修` | 无 `onBack` |
| `TechRepairWorkbench.jsx` | 收敛 | `维修服务 · 维修师工作台` | 既有 `nav(-1)` |
| `Cart.jsx` | 例外保留 | `购物车` | weapp `navigationStyle: custom` 胶囊头 (#2616) 与 H5 现有标题栏/返回均保留，不迁移到 H5 专用组件（D3） |
| `Home.jsx` | 入口例外 | —（全屏沉浸搜索） | 不接入 `H5PageHeader`、无返回按钮（D2） |
| `Profile.jsx` | 入口例外 | —（身份头部） | 不接入 `H5PageHeader`、无返回按钮（D2） |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/components/H5PageHeader.jsx`（新增单一 owner）

- 导出默认组件 `H5PageHeader({ title, onBack, right = null, testId = 'h5-page-header', titleTestId = 'h5-page-title', backTestId = 'h5-page-back', style, titleStyle })`。
- 首行：`if (env.isMiniProgram) return null`（从 `../platform` 读取 `env`；weapp 永远不渲染手写标题栏）。
- H5 根：`<View data-testid={testId} data-h5-page-header="1" style={{ height: 'calc(48px + env(safe-area-inset-top, 0px))', paddingTop: 'env(safe-area-inset-top, 0px)', paddingLeft: 12, paddingRight: 12, boxSizing: 'border-box', flexShrink: 0, width: '100%', backgroundColor: '#FFFFFF', borderBottom: '1px solid #F4F4F5', display: 'flex', alignItems: 'center', justifyContent: 'space-between', position: 'relative', ...(style || {}) }}>`。
- 左侧返回区：仅 `onBack` 为函数时渲染；`<View data-testid={backTestId} role="button" aria-label="返回" onClick={onBack} style={{ width: 44, height: 44, flexShrink: 0, display: 'flex', alignItems: 'center', justifyContent: 'center', cursor: 'pointer' }}><Text style={{ fontSize: 24, lineHeight: '24px', color: '#18181B', fontWeight: 700 }}>‹</Text></View>`；`onBack` 缺省时渲染等宽 44px 占位 `View`，保证标题仍居中。
- 标题：`<Text data-testid={titleTestId} style={{ flex: 1, minWidth: 0, textAlign: 'center', fontSize: 16, fontWeight: 700, color: '#18181B', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap', ...(titleStyle || {}) }}>{title}</Text>`；右侧 `right` 有值时渲染，否则 44px 占位，保证视觉居中。
- 只使用 Taro `View` / `Text`（无原生 HTML 标签，weapp 构建安全）；不引入 lucide 依赖；点击热区 44×44。

### 1.2 页面迁移规则

- 共享页面（`pages/*.jsx` 被 `pages-weapp/*/index.tsx` 薄壳复用）直接 `<H5PageHeader ... />`，组件内部按 `env.isMiniProgram` 返回 `null`，删除原 `{!env.isMiniProgram && (...)}` 手写标题块；weapp 构建/runtime 不再渲染重复页首（`ui.md` §2.1a）。
- H5 专用页面（`Checkout`/`Detail`/`MyLeases`/`Payment`/`Success`/`Search`/`Register`/`account-select/index.tsx`）同样使用同一组件（H5 下 `env.isMiniProgram=false` 渲染）；`Detail` 通过 `right` 保留「★ 收藏」，`Messages` 通过 `right` 保留「全部已读」。
- 新增/缺少页返回 handler 统一用 `navigation.safeBack(fallback)`（import `navigation` from `../platform`；`platform/browser.js:189-197` 已有 H5 实现：有 history 回退，无 history 跳 fallback）；既有页保留既有 `goBack`/`nav(-1)` 语义（不改变已通过测试的行为）。
- 每个页面正常主渲染分支必须渲染标题栏；既有 loading/缺失参数/取数失败的 `TerminalState`/占位早退分支保持原契约（`ContentPage` 的 `h5Header` 继续传递；`ReturnSettlement` 正常收据分支与主渲染增加标题栏，不改变 `missing-param-terminal-3392` / `fetch-failure-terminal-3414` / `terminal-state-3514` 的终止态语义）。
- 迁移页面删除未再使用的 `ArrowLeft` 等 import（若页面其它位置仍用则保留），避免 ESLint no-unused-vars；不得新增 weapp 样式禁区类（本组件仅 H5 渲染但仍遵循无禁区新增）。
- `Cart.jsx`：不改动 weapp 自定义头部与 H5 现有 `renderCartHeader`；保持 `cart-header` / `cart-header-title` 测试契约（D3 例外）。
- `Home.jsx` / `Profile.jsx`：保持现有全屏搜索/身份头部；不添加返回按钮（D2 入口例外）。
- 标题文案与 weapp config 同步：修改 `frontend-mobile/src/pages-weapp/setting/index.config.ts`（`协议` → `平台规则`）、`receive-confirm/index.config.ts`（`收货确认` → `确认收货`）、`return-confirm/index.config.ts`（`归还物流` → `归还乐器`）；`InstrumentLossManage` H5 标题改「乐器丢失 / 恢复」、`RepairWorkflow` H5 标题改「维修」；`MyRepairs.jsx` 在 `env.isMiniProgram` 时用 guarded `Taro.setNavigationBarTitle({ title: headerTitle })`（`typeof Taro.setNavigationBarTitle === 'function'` 防 taro-stub 缺失）；`frontend-mobile/src/pages-weapp/payment/Payment.jsx` 增加 guarded `useEffect` 按 `pType` 设置「申诉结果确认 / 补缴确认 / 退款确认 / 支付确认」与 H5 一致。

### 1.3 测试与证据脚本

1. `frontend-mobile/scripts/page-smoke/h5-page-header-3765.test.jsx`（vitest jsdom + `@testing-library/react` 真实 `render` + `fireEvent` + `screen`，mock `../../src/platform` 切换 `env.isMiniProgram`）：
   - `#3765 COMPONENT`：H5 渲染标题/返回 `‹`/`data-testid`；点击返回调用 `onBack`；根节点样式含固定高度 `calc(48px + env(safe-area-inset-top, 0px))` 与 `env(safe-area-inset-top, 0px)`；无 `onBack` 时无返回按钮；`right` 插槽渲染；`testId`/`titleTestId` 覆盖生效；`env.isMiniProgram=true` 时组件渲染 `null`（无标题栏节点）。输出 tokens：`R1_H5_TITLE_RENDER=1`、`R1_BACK_CLICK_CALLS=1`、`R1_HEIGHT_SAFEAREA=1`、`R1_NO_BACK_WHEN_OMITTED=1`、`R1_RIGHT_SLOT=1`、`R1_TESTID_OVERRIDE=1`、`R1_WEAPP_RENDER_NULL=1`、`R1_COMPONENT_EXIT=0`。
2. `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`（真实 `render` + `fireEvent` + `screen` + `waitFor`，真实 H5 platform + MemoryRouter；fetch 用 setup 默认桩或按页补最小桩；用 `vi.spyOn(navigation, 'safeBack')` 或路由目标 stub 断言返回）：
   - `#3765 PAGES`：逐页渲染 14 个缺失/缺返回页（Setting/AccountCancel/Invoice/EditProfile/ReturnSettlement/PaymentComplete/RepairPaymentComplete/Success/Register/account-select/TransitWorkbench/TransitReceive/TransitShip/StaffOrders）+ MembershipCenter，逐页断言标题文本 === 清单值、`[data-testid="h5-page-back"]` 存在且叶子文本 `‹`、点击返回触发预期导航（`navigation.safeBack` 的 fallback 参数或目标路由出现，例如 Success→`/`、AccountSelect→`/`、MembershipCenter→safeBack('/profile')）；每个页面单独 `expect`；汇总 `R2_MISSING_TITLE_PAGES=10`、`R2_MISSING_BACK_PAGES=4`、`R2_MIGRATED_MEMBERSHIP=1`、`R2_PAGE_OK=15`、`R2_PAGE_TITLES_OK=15`、`R2_PAGE_BACK_OK=15`、`R2_RENDER_EXIT=0`。
   - `#3765 ENTRY`：渲染入口 Tab 页 `Home`/`Profile`/`Mall`/`MyRepairs`/`TechList`，断言页面无 `[data-testid="h5-page-back"]`；`Mall`/`MyRepairs`/`TechList` 存在 `[data-testid="h5-page-header"]` 且标题正确；Home/Profile 不出现 `h5-page-header`；输出 `R2_ENTRY_NO_BACK=1`、`R2_ENTRY_HEADER_OK=1`、`R2_ENTRY_EXIT=0`。
   - `#3765 WEAPP`：在 `env.isMiniProgram=true` 下渲染共享页（Setting/AccountCancel/Invoice 等）断言无 `h5-page-header`（weapp 原生导航栏不重复）；输出 `R2_WEAPP_NO_HEADER=1`、`R2_WEAPP_EXIT=0`。
3. `scripts/verify-3765.sh`（遵循 #3046）：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3765`，末行 `verify_lib_finish 3765`；支持 `r1|r2|r3|r4|all`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；Node 22 探测，缺失/依赖缺失 exit 2；dirty 排除 `docs/evidence/3765` 与 `tmp`：
   - `r1` → `R1-h5-header-component.txt`：vitest 过滤 `-t "3765 COMPONENT"`，校验组件 tokens 与退出码。
   - `r2` → `R2-h5-header-pages.txt`：vitest 过滤 `-t "3765 PAGES"`、`-t "3765 ENTRY"`、`-t "3765 WEAPP"`（同一文件三次运行或一次全文件；token 需完整），校验页面 tokens。
   - `r3` → `R3-header-convergence.txt`：只读 Node 审计（读取源码文件/清单，不启动构建）：对 52 个迁移页面文件逐个断言包含 `H5PageHeader` import 与 `<H5PageHeader`，且不再包含旧手写 H5 标题块特征（`onClick={() => navigate(-1)}>❮` / `ArrowLeft size={20}` 位于 `!env.isMiniProgram` 标题块 / `window.history.back()` 标题等，按清单文件逐个判定）；断言 `Cart`/`Home`/`Profile` 为登记例外、`Home`/`Profile` 不含 `h5-page-back`、`Cart` 仍含 `cart-header`；断言 `setting`/`receive-confirm`/`return-confirm` config 标题与清单一致、`InstrumentLossManage`/`RepairWorkflow` H5 标题与 weapp config 一致；输出 `R3_MIGRATED_FILES_OK=52`、`R3_RAW_HEADER_COUNT=0`、`R3_ENTRY_EXCEPTIONS_OK=1`、`R3_TITLE_PARITY_OK=1`、`R3_AUDIT_EXIT=0`。
   - `r4` → `R4-regression-build.txt`：Node 22 `./node_modules/.bin/eslint` 针对所有改动产品文件/测试文件（统计 `no-undef=0`，`R4_ESLINT_UNDEF=0`、`R4_ESLINT_EXIT=0`）+ `npm run smoke`（全量既有 page-smoke 回归，`R4_SMOKE_EXIT=0`、`R4_SMOKE_TESTS_PASS=1`）+ 清空 `dist-h5`/`dist-weapp` 后 fresh `npm run build:h5`（`R4_H5_BUILD_EXIT=0`）与 `npm run build:weapp`（`R4_WEAPP_BUILD_EXIT=0`）+ wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml' | grep -v '/base.wxml$'` 文件数=0，`R4_WEAPP_RAW_HTML=0`）。
4. `/work` 在 fix commit 后于干净树运行 `bash scripts/verify-3765.sh all` 生成 R1–R4 产物、`docs/evidence/3765/evidence.json`（schema v1，`dirty=false`，`commit` = 最新 fix commit，`build` 含短码，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `diag-feasibility.md`）与 `docs/evidence/3765/pre-ready-3765.json`（`pre-ready-check.sh` 持久 gate 报告）。

### 1.4 被翻转/保持的既有断言

| 文件 | 旧期望 | 处理 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/account-cancel-entry-3612.test.jsx` | Setting 渲染 8 行协议列表、无注销入口 | 保持语义；新增标题栏不改变 `agreement-list` 行数与「无注销账号」断言 | 标题「平台规则」不包含注销入口 |
| `frontend-mobile/scripts/page-smoke/h5-scroll-loss-3375.test.jsx`、`h5-scroll-tech-3374.test.jsx` | 返回控件为叶子 `Text` 文本 `‹` 且位于滚动容器外 | 保持；`H5PageHeader` 返回叶子文本固定 `‹`，标题栏在 `ScrollView` 前 | 不翻转锚点 |
| `frontend-mobile/scripts/page-smoke/terminal-state-3514.test.jsx`、`missing-param-terminal-3392.test.jsx`、`fetch-failure-terminal-3414.test.jsx` | 缺参/取数失败仍渲染统一 `TerminalState`，不含表单/收据 | 保持；早退分支不增加冲突标题，R4 全量回归验证 | 不改变终止态契约 |
| `frontend-mobile/scripts/page-smoke/h5-path-param-routes-3390.test.jsx` | `ReceiveConfirm` marker「确认收货」、`ReturnConfirm` marker「归还乐器」 | 保持标题原文（weapp config 同步），marker 不变 | 不翻转断言 |
| `frontend-mobile/scripts/page-smoke/staff-deliver-confirm-3618.test.jsx` | 标题「代收货」可见 | 保持标题「代收货」；`H5PageHeader` 渲染唯一标题节点 | 不翻转断言 |
| `frontend-mobile/scripts/page-smoke/cart-header-2616.test.jsx` | Cart H5/weapp 胶囊 padding 与标题样式 | 保持 Cart 现有头部不改（D3） | weapp custom nav 契约不变 |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 平台规则页无标题栏无返回 | H5 我的 → 平台规则 `/setting` | 从未为 H5 建立共享 PageHeader，Setting 只渲染协议列表 | 现有测试只断言 8 行协议/无注销入口，未断言标题/返回 | 所有 `pages/*.jsx` 手写 H5 头部 | 新增 `components/H5PageHeader.jsx` + 页面接入 | R2 Setting 标题/返回断言修复前缺节点 → FAIL；修复后 PASS | R3 静态审计 + R2 逐页 render |
| 注销账号页无标题栏无返回 | H5 我的 → 会员中心 → 注销账号 `/account-cancel` | AccountCancel 仅在 body 渲染说明，无 H5 头部 | `account-cancel-*.test.jsx` 只测表单/提交/密码，标题栏缺位未覆盖 | 同类缺失页面 Invoice/ReturnSettlement 等 | 同一 `H5PageHeader` + `navigation.safeBack('/membership')` | R2 修复前无 `h5-page-header`/back；修复后标题「注销账号」+ 点击调用 safeBack | R2 逐页 + R3 清单 |
| 多页手写标题样式/字形不一致 | 各页面复制 `{!env.isMiniProgram && (...)}` 标题块 | 缺少单一 owner，每页自行写 `❮`/`<`/`ArrowLeft`/padding | 既有测试只覆盖个别页面滚动/头部，不检查跨页一致性 | InstrumentLoss*/Staff*/Repair*/Checkout/Detail 等 50+ 页 | 单一组件 `H5PageHeader`（固定高度/安全区/居中标题/44px 点击区） | R1 组件样式/交互；R3 断言全部迁移页引用同一组件且旧手写块计数 0 | R3 静态清单 + R1/R2 |
| 中转工作台/收货/发货/订单管理有标题无返回 | 从 Profile 进入 `/transit-*`、`/staff/orders` | 开发时按「有标题」处理，忽略非入口页需返回对齐原生导航栏 | 既有测试未点这些页的返回控件 | 其他非入口页 | 这些页面接入 `H5PageHeader` 并传 `navigation.safeBack(fallback)` | R2 修复前无 `h5-page-back`；修复后点击调用 safeBack fallback | R2 逐页 + R3 |
| Entry Tab 误出现返回按钮 | Mall/MyRepairs/TechList 接入统一组件时误传 `onBack` | 未区分入口 Tab 页与二级页 | 旧测试没有统一断言入口页无返回 | Home/Profile 入口沉浸页 | 组件 `onBack` 可选；入口 Tab 不传 `onBack`；Home/Profile 不接入/无 back | R2 ENTRY 断言 5 个入口页均无 `h5-page-back` | R2 ENTRY + R3 例外清单 |
| weapp 重复渲染手写标题栏 | 共享 `.jsx` 同时被 weapp 薄壳渲染 | 组件若只依赖 H5 渲染而忘记 `env.isMiniProgram` 判定，会污染 weapp | 既有 weapp 构建检查未断言页首节点 | 所有 `pages/` 共享页面 | 组件内部 `if (env.isMiniProgram) return null` | R1/R2 WEAPP 断言 weapp 下 `h5-page-header` 不存在；R4 weapp 构建 + wxml 探针通过 | R2 WEAPP + R4 |
| H5/weapp 标题文案漂移 | weapp config 与 H5 手写标题各改一处，Setting/Receive/Return 等不一致 | 缺少标题清单与同步规则 | 既有测试未比较 H5 标题与 weapp config | 58 个 H5 页面 | 清单锁定 + 3 个 weapp config 同步 + H5 两处对齐 + 动态标题两端 guarded 同步 | R3 标题对账修复前不一致 → FAIL；修复后 PASS；R2 断言缺失页标题 | R3 静态对账 + R2 |
| 返回按钮在直达/无 history 时不可用 | H5 直接打开深链点击返回 | 手写 `navigate(-1)`/`window.history.back()` 在无 history 时无效 | 既有测试未覆盖深链返回 fallback | 新补标题的 14 页 | 新增页统一 `navigation.safeBack(fallback)`（复用 browser.js #2434 实现） | R2 spy `safeBack` 收到预期 fallback；修复前窗口后退无 fallback | R2 逐页返回断言 |
| 迁移破坏既有页面测试锚点 | 删除 `‹` 叶子、改变 marker 标题或改 Cart weapp 头部 | 迁移时只看外观，未保留既有测试契约 | 既有 smoke 用例分散但可全量回归 | Cart #2616、滚动测试 `‹`、marker 标题 | 组件保留 `‹` 叶子；标题原文保持；Cart/Home/Profile 例外不动 | R4 `npm run smoke` 全量通过（修复前若有破坏则 FAIL） | R4 全量 smoke + 翻转清单 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 统一 `H5PageHeader` 组件：H5 标题居中/左侧 `‹` 返回/固定高度+顶部安全区/右侧插槽/无 onBack 不渲染返回/weapp 返回 null | `frontend-mobile/src/components/H5PageHeader.jsx`、`frontend-mobile/scripts/page-smoke/h5-page-header-3765.test.jsx`、`scripts/verify-3765.sh` | `bash scripts/verify-3765.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`） | H5 渲染、点击返回、无 onBack、right、testId 覆盖、weapp env=true | 移动端 H5 + weapp（共享组件） | 标题渲染、点击调用 onBack、`height: calc(48px + env(safe-area-inset-top, 0px))`、`paddingTop: env(safe-area-inset-top, 0px)`、无 onBack 无 back 节点、right 节点渲染、覆盖 testId 生效、weapp 渲染 null | `bash scripts/verify-3765.sh r1` → `docs/evidence/3765/R1-h5-header-component.txt` |
| R2 缺失标题栏/返回页逐页补齐（14 页 + MembershipCenter）与入口 Tab 无返回、weapp 不重复标题栏 | `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`、`scripts/verify-3765.sh` | `bash scripts/verify-3765.sh r2`（vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`，MemoryRouter + 真实 H5 platform / weapp env mock） | 逐页渲染 Setting/AccountCancel/Invoice/EditProfile/ReturnSettlement/PaymentComplete/RepairPaymentComplete/Success/Register/account-select/TransitWorkbench/TransitReceive/TransitShip/StaffOrders + MembershipCenter；入口 Tab Home/Profile/Mall/MyRepairs/TechList；weapp env 共享页 | 移动端 H5 + weapp | 15 页标题与清单一致、`h5-page-back` 叶子 `‹` 可点且调用预期导航/fallback；5 个入口 Tab 无 `h5-page-back`；weapp 不渲染 `h5-page-header` | `bash scripts/verify-3765.sh r2` → `docs/evidence/3765/R2-h5-header-pages.txt` |
| R3 全量 H5 页面标题栏收敛静态审计：所有迁移页用 `H5PageHeader`、无遗留手写 H5 标题块、例外清单正确、标题与 weapp config 对账 | `scripts/verify-3765.sh` | `bash scripts/verify-3765.sh r3`（只读 Node/静态源码结构断言） | 迁移清单 52 个页面文件 + Cart/Home/Profile 例外 + 3 个 weapp config + 动态标题映射 | 移动端 H5 源码 / weapp config | `R3_MIGRATED_FILES_OK=52`、`R3_RAW_HEADER_COUNT=0`、`R3_ENTRY_EXCEPTIONS_OK=1`、`R3_TITLE_PARITY_OK=1`、`R3_AUDIT_EXIT=0` | `bash scripts/verify-3765.sh r3` → `docs/evidence/3765/R3-header-convergence.txt` |
| R4 ESLint + 全量既有 page-smoke 回归 + fresh H5/weapp 构建 + wxml 原生 HTML 探针 | `scripts/verify-3765.sh` | `bash scripts/verify-3765.sh r4`（Node 22 ESLint + `npm run smoke` + 清空 dist 后 `npm run build:h5` / `npm run build:weapp` + wxml grep 探针） | fix commit 后干净工作树；Node 22；依赖可用 | 移动端 H5 构建 + weapp 构建/探针 + 既有 smoke | `R4_ESLINT_UNDEF=0`、`R4_ESLINT_EXIT=0`、`R4_SMOKE_EXIT=0`、`R4_SMOKE_TESTS_PASS=1`、`R4_H5_BUILD_EXIT=0`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_RAW_HTML=0` | `bash scripts/verify-3765.sh r4` → `docs/evidence/3765/R4-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen`（H5/weapp 组件行为与样式） |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（逐页标题/返回、入口 Tab 无返回、weapp 不渲染） |
| R3 | static | 只读源码结构断言（收敛清单/例外/标题对账）；属于 UI static exemption（见 Decision Lock D5，Architect 豁免） |
| R4 | static | ESLint / 全量既有 smoke 退出码 / fresh H5+weapp 构建 / wxml 原生 HTML 静态探针；无 UI 新行为声称，UI 行为由 R1/R2 真实 render 承担（Decision Lock D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 组件单元 fixture：`Title`/`onBack` spy/`right` node/`env.isMiniProgram` 切换；H5 默认 env；weapp env=true | `bash scripts/verify-3765.sh r1` | `docs/evidence/3765/R1-h5-header-component.txt` | exit 0；首行 provenance；`R1_H5_TITLE_RENDER=1`、`R1_BACK_CLICK_CALLS=1`、`R1_HEIGHT_SAFEAREA=1`、`R1_NO_BACK_WHEN_OMITTED=1`、`R1_RIGHT_SLOT=1`、`R1_TESTID_OVERRIDE=1`、`R1_WEAPP_RENDER_NULL=1`、`R1_COMPONENT_EXIT=0`；末行 `RESULT: PASS` | H5 无标题/无 `‹`、点击不调 `onBack`、样式缺固定高度/安全区、无 onBack 仍渲染返回、weapp 渲染标题栏、right/testId 失效 → 对应 token 非期望值 |
| R2 | 真实页面 fixture：setup.js fetch 桩 + 各页合法 query/state；15 个页面逐一渲染；入口 Tab 5 页渲染；weapp env mock | `bash scripts/verify-3765.sh r2` | `docs/evidence/3765/R2-h5-header-pages.txt` | exit 0；首行 provenance；`R2_MISSING_TITLE_PAGES=10`、`R2_MISSING_BACK_PAGES=4`、`R2_MIGRATED_MEMBERSHIP=1`、`R2_PAGE_OK=15`、`R2_PAGE_TITLES_OK=15`、`R2_PAGE_BACK_OK=15`、`R2_ENTRY_NO_BACK=1`、`R2_ENTRY_HEADER_OK=1`、`R2_WEAPP_NO_HEADER=1`、`R2_RENDER_EXIT=0`；末行 `RESULT: PASS` | 任一页缺标题/返回、返回调用错误 fallback、入口 Tab 出现 `h5-page-back`、weapp 出现 `h5-page-header`、页面标题与清单不一致 → 对应计数/token 失败或 exit 非 0 |
| R3 | 只读清单：52 个迁移页面源码 + Cart/Home/Profile 例外 + 3 个 weapp config + 标题映射；不依赖运行期数据 | `bash scripts/verify-3765.sh r3` | `docs/evidence/3765/R3-header-convergence.txt` | exit 0；首行 provenance；`R3_MIGRATED_FILES_OK=52`、`R3_RAW_HEADER_COUNT=0`、`R3_ENTRY_EXCEPTIONS_OK=1`、`R3_TITLE_PARITY_OK=1`、`R3_AUDIT_EXIT=0`；末行 `RESULT: PASS` | 任一迁移页未 import/使用 `H5PageHeader`、仍存在旧手写 H5 标题块、例外页被误加返回、标题对账不一致 → 对应 token 非期望值；审计失败 exit 非 0 |
| R4 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；清空 `dist-h5`/`dist-weapp` 后 fresh 双构建 | `bash scripts/verify-3765.sh r4` | `docs/evidence/3765/R4-regression-build.txt` | exit 0；首行 provenance；`R4_ESLINT_UNDEF=0`、`R4_ESLINT_EXIT=0`、`R4_SMOKE_EXIT=0`、`R4_SMOKE_TESTS_PASS=1`、`R4_H5_BUILD_EXIT=0`、`R4_WEAPP_BUILD_EXIT=0`、`R4_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | ESLint `no-undef>0` 或非 0；`npm run smoke` 任一既有测试失败；H5/weapp 构建失败或复用旧 dist；wxml 命中原生 HTML 交互/媒体标签 → 对应 token 失败或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3765`，dirty 排除 `docs/evidence/3765` 与 `tmp`）；`dirty=true` 无效，必须在 fix commit 之后的干净树重跑。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3765` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **derived values**：`R2_PAGE_OK` 由测试中通过的页面对象计数得出；`R3_MIGRATED_FILES_OK` 由清单内实际包含 `H5PageHeader` 的文件数得出；`R3_RAW_HEADER_COUNT` 由旧手写 H5 标题块特征匹配计数得出；`R4_SMOKE_TESTS_PASS` 由 `npm run smoke` 退出码 =0 且 vitest 输出含 `passed` 判定。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端；全量 Go gate 由批次 gate 承担）。
- **禁止替代证据**：R1/R2 必须真实 `render(` + `fireEvent`，不得用源码 grep/构建通过替代；R4 不得复用旧 dist；R3 只作收敛结构审计，不替代 R1/R2 渲染证据。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3765/R1-h5-header-component.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3765/R2-h5-header-pages.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3765/R3-header-convergence.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3765/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3765/pre-ready-3765.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3765.sh r1` | `docs/evidence/3765/R1-h5-header-component.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_H5_TITLE_RENDER=1` `R1_BACK_CLICK_CALLS=1` `R1_HEIGHT_SAFEAREA=1` `R1_NO_BACK_WHEN_OMITTED=1` `R1_RIGHT_SLOT=1` `R1_TESTID_OVERRIDE=1` `R1_WEAPP_RENDER_NULL=1` `R1_COMPONENT_EXIT=0` | 8 个 token 取断言列值 | 组件缺标题/返回、点击不触发 onBack、缺固定高度/安全区样式、无 onBack 仍渲染返回、weapp 渲染标题栏、right/testId 失效 → 对应 token 归零；vitest 失败 → `R1_COMPONENT_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3765.sh r2` | `docs/evidence/3765/R2-h5-header-pages.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_MISSING_TITLE_PAGES=10` `R2_MISSING_BACK_PAGES=4` `R2_MIGRATED_MEMBERSHIP=1` `R2_PAGE_OK=15` `R2_PAGE_TITLES_OK=15` `R2_PAGE_BACK_OK=15` `R2_ENTRY_NO_BACK=1` `R2_ENTRY_HEADER_OK=1` `R2_WEAPP_NO_HEADER=1` `R2_RENDER_EXIT=0` | 10 个 token 取断言列值 | 任一缺失页无标题/无返回、返回 fallback 错误、入口 Tab 出现 `h5-page-back`、weapp 出现 `h5-page-header`、页面标题与清单不符 → 计数或 token 非期望值；vitest 失败 → `R2_RENDER_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3765.sh r3` | `docs/evidence/3765/R3-header-convergence.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_MIGRATED_FILES_OK=52` `R3_RAW_HEADER_COUNT=0` `R3_ENTRY_EXCEPTIONS_OK=1` `R3_TITLE_PARITY_OK=1` `R3_AUDIT_EXIT=0` | 5 个 token 取断言列值 | 迁移页未引用 `H5PageHeader`、旧手写 H5 标题块仍存在、入口例外被误加返回、H5/weapp 标题不一致 → 对应 token 失败；审计异常 → `R3_AUDIT_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3765.sh r4` | `docs/evidence/3765/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_ESLINT_UNDEF=0` `R4_ESLINT_EXIT=0` `R4_SMOKE_EXIT=0` `R4_SMOKE_TESTS_PASS=1` `R4_H5_BUILD_EXIT=0` `R4_WEAPP_BUILD_EXIT=0` `R4_WEAPP_RAW_HTML=0` | 7 个 token 取断言列值 | ESLint `no-undef>0`/非 0、`npm run smoke` 失败、H5/weapp 构建失败或复用旧 dist、wxml 命中原生 HTML 标签 → 对应 token 非期望值 | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3765 正文（Owner 验收 #3612 反馈）+ 验收建议 | 已读：所有 H5 页面应有标题栏；非入口页左上返回；入口 Tab 免返回；weapp 原生导航栏不重复渲染；H5/weapp 同页标题一致 |
| 页面源码与路由 | `frontend-mobile/src/App-H5.jsx:273-345`；`frontend-mobile/src/app.config.ts`；`frontend-mobile/src/pages/**` 逐文件审计 | 已确认 58 个 H5 页面文件；14 个缺失/缺返回页 + MembershipCenter 收敛 + 其余 43 页手写标题迁移；Home/Profile/Cart 例外见 D2/D3 |
| 平台 env 与导航实现 | `frontend-mobile/src/platform/index.js`（`export * from './browser'`）；`platform/browser.js:184-201,323-331`；`platform/index.weapp.js:307-313` | H5 `env.isMiniProgram` 来自 `window.__wxjs_environment`（测试默认为 false）；`navigation.safeBack(fallback)` 已实现 history>1 回退否则 fallback；weapp `env.isMiniProgram=true` 可被单测切换 |
| weapp 标题真值 | `frontend-mobile/src/pages-weapp/*/index.config.ts`（58 个 config） | 已逐项核对：Setting/ReceiveConfirm/ReturnConfirm 需同步 config；H5 InstrumentLossManage/RepairWorkflow 对齐 weapp；动态页 MyRepairs/Payment 用 guarded `Taro.setNavigationBarTitle` 对齐 |
| 测试基线与锚点 | `frontend-mobile/vitest.config.js`；`scripts/page-smoke/setup.js`；`h5-scroll-loss-3375`/`h5-scroll-tech-3374`/`cart-header-2616`/`account-cancel-entry-3612`/`terminal-state-3514`/`h5-path-param-routes-3390`/`staff-deliver-confirm-3618` | 已核对：返回叶子 `‹` 必须保留；Cart weapp 自定义头不动；标题 marker 保持；全量 `npm run smoke` 作 R4 回归 |
| Tool Preflight / 盲区 | vitest jsdom + `@testing-library/react` 真实 `render(`；MemoryRouter；setup fetch 桩；`vi.spyOn(navigation, 'safeBack')`；node 静态审计；fresh build + wxml 探针 | 盲区：jsdom 无真实像素/ iOS 安全区视觉；R1 断言固定高度/安全区 style 三要素，真机视觉归 acceptance 人工；weapp 原生 HTML 由 fresh `build:weapp` + wxml 探针覆盖；动态字符串标题由 R2/R3 对照表覆盖 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 `/analyze` 只读，不执行重命令 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 统一组件样式 | Architect | `H5PageHeader` 为唯一 H5 标题栏 owner：固定高度 `calc(48px + env(safe-area-inset-top, 0px))`、顶部安全区 `env(safe-area-inset-top, 0px)`、白底 `#FFFFFF` + 1px `#F4F4F5` 底边线、标题 16px/700/`#18181B` 居中、左侧 44×44 返回区叶子 `‹`、可选 `right` 插槽；weapp env 返回 null | 已锁定，R1/R3 断言 token |
| D2 入口 Tab 例外 | Architect | `Home`（全屏沉浸搜索）与 `Profile`（身份头部）不接入 `H5PageHeader`、不渲染返回；`Mall`/`MyRepairs`/`TechList` 使用 `H5PageHeader` 但 `onBack` 缺省（无返回按钮）；其余所有页面必须有返回按钮 | 已锁定，R2 ENTRY + R3 断言 |
| D3 Cart 例外 | Architect | `Cart.jsx` 的 weapp 自定义 `navigationStyle: custom` 头部（胶囊避让 #2616）与 H5 现有 `cart-header` 标题/返回保持原样，不迁移到 H5 专用组件，避免破坏 weapp 胶囊与 `cart-header-2616` 断言；Cart H5 已满足标题栏+返回可见 | 已锁定，R3 例外清单 + R4 全量 smoke |
| D4 标题权威与同步 | Architect | 以页面清单为唯一口径：缺失页标题取 weapp config；`Setting`/`ReceiveConfirm`/`ReturnConfirm` 同步 weapp config 到 H5 既有文案；`InstrumentLossManage`/`RepairWorkflow` H5 对齐 weapp；动态标题 `MyRepairs`/`Payment` 在 weapp 加 guarded `Taro.setNavigationBarTitle`；不改变既有测试 marker | 已锁定，R2/R3 断言 |
| D5 UI static exemption | Architect | R3（源码清单/标题对账）与 R4（ESLint/smoke/构建/wxml 探针）为 `evidence_type: static` 的结构/构建行，无 UI 行为声称；真实 UI 行为由 R1/R2 的 `render(`/`fireEvent`/`screen` 承担。给予 Architect 豁免（`UI static exemption`） | 已锁定，plan-lint 可验证 |
| D6 selector 告警登记 | Architect | `WARN:CHECK_UNKNOWN_TAG frontend`、`WARN:CHECK_UNKNOWN_TAG status:todo` 为框架/流程标签，非 checks 模块，登记于此不阻塞；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |
| D7 真机视觉/安全区像素 | Architect | jsdom 只验证 style 固定高度/安全区字符串与交互；实机刘海/底部手势与像素观感在 acceptance 阶段人工确认（非代码未完成项） | 记录于 Out of Scope，不阻塞代码验收 |
| D8 范围与文档 | Architect | 方案与 `docs/spec/ui/ui.md` §2.1a「weapp 不得自定义页首；pages/ 共享 jsx 仅 H5 显示」一致，无冲突；本单无 Core Update，不改核心文档/后端/迁移 | 已锁定，Out of Scope 登记 |

## Out of Scope

- 不改任何后端 handler/service/model/数据库迁移/API 端点/响应契约；不新增或修改 `GET/POST/PUT/DELETE` API 调用（本单纯 H5 展示层）。
- 不改核心文档 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/spec/features.md` / `docs/spec/permissions.md` / `docs/cases/**` / `docs/topics/h5-weapp-parity.md`（现有 §2.1a 规则已一致，无 Core Update）。
- 不重构 `Cart.jsx` 的双端自定义导航头部（weapp `navigationStyle: custom` 胶囊避让 #2616 契约保留）；不修改 Home 全屏沉浸搜索布局与 Profile 身份区布局；不改 BottomNav tabs/active 语义。
- 不改 `pages-weapp/Detail.jsx`/`Checkout.jsx`/`Home.jsx`/`MyLeases.jsx`/`Profile.jsx`/`Success.jsx` 等 weapp 独立副本（除新增的 `pages-weapp/payment/Payment.jsx` 标题动态同步与 3 个 `index.config.ts` 标题同步外）；不改 weapp 原生导航栏机制。
- 不新增页面/路由；不改既有页面业务逻辑、表单提交、API 参数、滚动合同、结算/支付/维修/丢失业务口径；不运行全量 `go test ./...`（全量 gate 由批次 gate 承担）。
- 不在 `/work` 执行真机截图/人工视觉回执或预生产部署；真机安全区观感/像素由 acceptance 人工确认。
- 不运行 `npm run smoke` 以外的新测试框架；不新增 console 诊断日志；不引入新的依赖或设计系统文件。

### Workload

- Size: L
- Basis: 1 个新共享组件 `H5PageHeader.jsx` + 54 个 H5 页面文件标题栏收敛/补齐 + 1 个 weapp Payment 动态标题同步 + 3 个 weapp `index.config.ts` 标题同步 + 2 个新增 page-smoke 测试文件 + 1 个证据 runner（4 行合同/R1–R4 产物）+ 证据/预检文件；无后端/API/migration/外部依赖；按 `docs/ops/workload-sizing.md` 记为 L（同源跨多页收敛，一次性完成以保证单一组件口径）
- Confidence: high（H5/weapp 路由与标题真值已只读逐项核对；组件/测试/构建模式均沿用既有 #3762/#3759/#3761 先例；仅真机视觉安全区归 acceptance 人工）

### Files（变更文件清单）

实现（组件与页面）：

- `frontend-mobile/src/components/H5PageHeader.jsx`
- `frontend-mobile/src/pages/About.jsx`
- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/src/pages/AgreementSign.jsx`
- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages/ContentPage.jsx`
- `frontend-mobile/src/pages/CreditAssessment.jsx`
- `frontend-mobile/src/pages/Detail.jsx`
- `frontend-mobile/src/pages/FaceVerify.jsx`
- `frontend-mobile/src/pages/InstrumentLossDetail.jsx`
- `frontend-mobile/src/pages/InstrumentLossManage.jsx`
- `frontend-mobile/src/pages/InstrumentLossRegister.jsx`
- `frontend-mobile/src/pages/Invoice.jsx`
- `frontend-mobile/src/pages/InvoiceConfirm.jsx`
- `frontend-mobile/src/pages/Mall.jsx`
- `frontend-mobile/src/pages/MembershipCenter.jsx`
- `frontend-mobile/src/pages/MessageDetail.jsx`
- `frontend-mobile/src/pages/Messages.jsx`
- `frontend-mobile/src/pages/MyLeases.jsx`
- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages/PaymentComplete.jsx`
- `frontend-mobile/src/pages/ReceiveConfirm.jsx`
- `frontend-mobile/src/pages/ReceivingInterface.jsx`
- `frontend-mobile/src/pages/ReceivingRepairScan.jsx`
- `frontend-mobile/src/pages/Register.jsx`
- `frontend-mobile/src/pages/Renewal.jsx`
- `frontend-mobile/src/pages/RepairPaymentComplete.jsx`
- `frontend-mobile/src/pages/RepairQuote.jsx`
- `frontend-mobile/src/pages/RepairRequestDetail.jsx`
- `frontend-mobile/src/pages/RepairScan.jsx`
- `frontend-mobile/src/pages/RepairServiceComplete.jsx`
- `frontend-mobile/src/pages/RepairServiceCreate.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/src/pages/RepairWorkflow.jsx`
- `frontend-mobile/src/pages/ReturnConfirm.jsx`
- `frontend-mobile/src/pages/ReturnSettlement.jsx`
- `frontend-mobile/src/pages/Search.jsx`
- `frontend-mobile/src/pages/Setting.jsx`
- `frontend-mobile/src/pages/ShippingInterface.jsx`
- `frontend-mobile/src/pages/StaffDeliverConfirm.jsx`
- `frontend-mobile/src/pages/StaffInstrumentDetail.jsx`
- `frontend-mobile/src/pages/StaffInstrumentForm.jsx`
- `frontend-mobile/src/pages/StaffInstruments.jsx`
- `frontend-mobile/src/pages/StaffOrders.jsx`
- `frontend-mobile/src/pages/StaffReceiveConfirm.jsx`
- `frontend-mobile/src/pages/Success.jsx`
- `frontend-mobile/src/pages/TechDetail.jsx`
- `frontend-mobile/src/pages/TechList.jsx`
- `frontend-mobile/src/pages/TechRepairWorkbench.jsx`
- `frontend-mobile/src/pages/TransitReceive.jsx`
- `frontend-mobile/src/pages/TransitShip.jsx`
- `frontend-mobile/src/pages/TransitWorkbench.jsx`
- `frontend-mobile/src/pages/account-select/index.tsx`
- `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/pages-weapp/setting/index.config.ts`
- `frontend-mobile/src/pages-weapp/receive-confirm/index.config.ts`
- `frontend-mobile/src/pages-weapp/return-confirm/index.config.ts`

测试与证据 runner：

- `frontend-mobile/scripts/page-smoke/h5-page-header-3765.test.jsx`
- `frontend-mobile/scripts/page-smoke/h5-page-header-pages-3765.test.jsx`
- `scripts/verify-3765.sh`

证据与报告：

- `docs/evidence/3765/plan.md`
- `docs/evidence/3765/R1-h5-header-component.txt`
- `docs/evidence/3765/R2-h5-header-pages.txt`
- `docs/evidence/3765/R3-header-convergence.txt`
- `docs/evidence/3765/R4-regression-build.txt`
- `docs/evidence/3765/evidence.json`
- `docs/evidence/3765/pre-ready-3765.json`

*Model: DeepSeek V4.1 Flash 1214*


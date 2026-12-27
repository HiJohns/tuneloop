## Accepted Plan (Rev 2)

Issue: #3761 — [Follow-up of #3747] [Enhancement][H5/weapp] 订单详情四段式金额分区可折叠（默认收缩，+/-）
Checks-Index: v1
Tags: enhancement, status:todo, ui, frontend, code:js

> **selector（唯一权威）**：`bash scripts/select-checks.sh --tags "enhancement,status:todo,ui,frontend" --files "frontend-mobile/src/utils/settlementPresentation.mjs,frontend-mobile/src/utils/settlementPresentation.test.mjs,frontend-mobile/src/pages/OrderDetail.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx,frontend-mobile/scripts/page-smoke/order-detail-collapsible-3761.test.jsx,frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx,frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx,frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx,scripts/verify-3761.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-ui-interaction-check.md` / `i18n-scan.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG frontend`（流程/框架标签，登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,contract-check.md,external-api-check.md,frontend-diag.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,multi-node-collaboration.md`（未选模块不打开，按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED <module>`：`render-smoke-check` / `frontend-diag` 由 R2/R3 真实 `render(` + `fireEvent` + `screen` + `waitFor` 承担；`presentation-contract` 的折叠标题/符号由既有单一 owner `settlementPresentation.mjs` 扩展承担；`api-path-check` 本单不新增端点；`rich-content-check` 无富文本改动；其余未选模块按不触发处理）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / `selector` / `api-endpoint-check` / `plan-lint`），未运行 `vitest` / `node --test` / `npm run build` / `eslint` / `make` / 全量 pre-ready、未创建 worktree。运行期证据由 `/work` 在 heavy 结点生成。

## Rev 2 修订说明（响应评论 #2 Plan Gap：`fixture_mismatch`）

- 根因：R3 纳入的既有 `order-detail-settlement-status-3710.test.jsx` 在 baseline `origin/develop` @ `0e80b5bdd` 上已有 1 个与本单无关的失败用例——`PC/后端标签静态断言` 仍断言 `frontend-pc/src/pages/OrderDetail.jsx` 内联旧字面量 `settlement.refund_status === 'refunding') return '退款处理中'`，而 PC 页已在 baseline 祖先提交 `a19a1e08a` 改用共享 `frontend-pc/src/utils/settlementPresentation.js` 的 `refundStatusText`/`refundStatusColor`（`git show origin/develop:frontend-pc/src/pages/OrderDetail.jsx | grep -n "refunding\|退款处理中"` 无输出）。
- 决策（选项 ①）：把 `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx` 加入本单 Files / 翻转清单，仅修正该文件 `PC/后端标签静态断言` 用例使其对齐 baseline 已落地的 PC 共享展示模块（断言 PC 页使用 `refundStatusText`/`refundStatusColor` 且共享模块含 `退款处理中`/`退款失败` 文案）；该文件移动端 4 个用例（含 `STATUS_LABEL_SETTLING` / `REFUND_STATUS_PROCESSING` / `REFUND_STATUS_FAILED` / `SHORTFALL_VISIBLE_COMPLETED` 等 R3 合同 token）语义不变、不删除不弱化。不采用选项 ②（`-t` 过滤 + follow-up）：R3 合同要求 6 文件全绿，过时静态断言的漂移修正在同一测试目录/同一展示契约域内，且仅改测试文件、不触碰 `frontend-pc/**` 产品代码，避免遗留红测与额外 follow-up Issue。
- 其余实现（R1/R2/R4、§1.1–§1.3 产品改动、`verify-3761.sh` 契约与全部 token 集合）保持 Rev 1 不变；已提交的 `issue-3761` 分支实现追加 3710 修正并重新生成全部 4 份证据（post-fix）。

## 0. 现状核对（只读，baseline `origin/develop` @ `0e80b5bdd`，已含 #3747）

| # | 事实（可复现） | 位置 | 影响 |
|---|---|---|---|
| F1 | H5 订单详情四段式金额区已落地：`settlement-section-paid` / `settlement-section-payable` / `settlement-section-split` 三个子段标题为 `text-xs font-bold text-zinc-400`（12px 浅灰），内容始终渲染 | `frontend-mobile/src/pages/OrderDetail.jsx:651-887` | 与 Issue「小标题字号小于正文且浅灰，不易识别；默认收缩，标题行加粗/提高对比度，右侧 ➕/➖」冲突 |
| F2 | weapp 订单详情同四段式：三个子段标题内联 `fontSize: 11, fontWeight: '700', color: '#a1a1aa'`，状态段标题同样 11px 浅灰；内容始终渲染 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:611-875,876-925` | 需要前端双端同步改为可折叠、加粗黑色标题与 ➕/➖ 指示 |
| F3 | 第四段 `结算状态与操作` 在 H5 独立卡片（`settlement-section-status`，标题 `text-base font-black text-black`），weapp 同段 `settlement-section-status`；`payable_shortfall > 0` 的 CTA/员工提示、状态徽标、员工退款按钮都在该段 | `frontend-mobile/src/pages/OrderDetail.jsx:1129-1180`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:876-925,940-1010` | 设计决策：状态段保持常显，不纳入折叠，避免补缴/退款操作默认隐藏 |
| F4 | 共享展示单源 `settlementPresentation.mjs` 已导出 `SETTLEMENT_TEXT` / `SETTLEMENT_COLORS` / 格式化与映射；当前无折叠符号/默认展开常量 | `frontend-mobile/src/utils/settlementPresentation.mjs:1-190` | 本单扩展该单一 owner 的 toggle 文案/默认收缩常量/纯函数，H5/weapp 共用 |
| F5 | 历史 fallback：`!order.fee_detail && order.payment_records?.length > 0` 渲染「实付金额/实付合计」；`fee_detail` 缺账户（如 #3602 夹具）降级渲染 `paid_block`/`payable_block` 且不渲染分账结算/支付构成 | `frontend-mobile/src/pages/OrderDetail.jsx:889-920`；`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:809-833` | 不得破坏；无 `fee_detail` 的 fallback 保持常显，legacy `fee_detail` 仅前两段可折叠并可展开查看 |
| F6 | 既有 page-smoke：`order-detail-settlement-3747.test.jsx` 直接断言四段行（未点击展开）；`order-refund-split-3584.test.jsx` 直接 `waitFor` 分账结算行「应退现金」；`order-detail-shortfall-staff-3609` / `order-detail-refund-staff-3619` / `order-detail-settlement-status-3710` 依赖状态段常显；`damage-receipt-3602` 使用 legacy `fee_detail`（无账户）并依赖状态段/accept 确认框 | `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx:251-380,630-675`；`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx:197-230,258-290`；其余同名 page-smoke | 默认收缩后 3747/3584 必须先点击展开再断言（翻转）；3609/3619/3710/3602 因状态段常显/fallback 不受折叠影响，保持语义 |
| F7 | Taro weapp 端该金额区已只用 `View/Text` 等 Taro 组件，无原生 HTML 交互/媒体标签；`data-testid` 约定 `settlement-section-*` / `amount-*` / `settlement-status-badge` 等被既有测试消费 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:611-925`；`frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx:251-305` | 新增折叠控件继续只用 Taro `View/Text`；保留既有 section/amount testid 顺序与名称不变 |
| F8 | baseline 既有的 `order-detail-settlement-status-3710.test.jsx` 有 1 个过时失败用例：`PC/后端标签静态断言` 断言 `frontend-pc/src/pages/OrderDetail.jsx` 含字面量 `settlement.refund_status === 'refunding') return '退款处理中'` / `'failed') return '退款失败'`，但 PC 页自 baseline 祖先 `a19a1e08a`（`feat(pc): four-section settlement display and split records for order detail`）改用 `frontend-pc/src/utils/settlementPresentation.js` 的 `refundStatusText`/`refundStatusColor`（共享文案 `refundProcessing: '退款处理中'`、`refundFailed: '退款失败'` 位于该文件 48-49 行）；`git show origin/develop:frontend-pc/src/pages/OrderDetail.jsx` 中搜索 `refunding` 与 `退款处理中` 无输出 | `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx:316-334`；`frontend-pc/src/pages/OrderDetail.jsx:8-31,392-393`；`frontend-pc/src/utils/settlementPresentation.js:48-49,256` | R3 全文件通过前必须修正该过时静态断言（仅测试文件）：改为断言 PC 页使用共享 `refundStatusText`/`refundStatusColor` + 共享模块含 `退款处理中`/`退款失败`，保留其余 PC/后端断言与移动端 4 用例 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 四段式金额区前三段可折叠、默认收缩 | H5 与 weapp `OrderDetail` 均新增 `paidExpanded` / `payableExpanded` / `splitExpanded` 状态，初始值统一取 `SETTLEMENT_SECTION_DEFAULT_EXPANDED`（`false`）；三个段用条件渲染（折叠时不渲染 `settlement-content-*`），第四段 `结算状态与操作` 不设折叠状态、始终渲染 |
| 标题行加粗/提高对比度，右侧显示 `➕`；点击展开后变 `➖` 可收起 | 三个可折叠段标题行改为可点击头部：H5 用 `View data-testid="settlement-toggle-{paid,payable,split}"` + 标题 `Text data-testid="settlement-title-*"`（`text-sm font-black`、`color: #000000`）+ 图标 `Text data-testid="settlement-toggle-icon-*"`（`text-sm font-black`、`color: #000000`）；weapp 用 `View` + 标题/图标 `Text`（`fontSize: 14, fontWeight: '900', color: #000000`）；图标文本来自 `sectionToggleSymbol(expanded)`（收起 `➕` / 展开 `➖`）；点击头部切换状态并反转图标；weapp 状态段标题同步提高到 14px/900/黑色以对齐标题对比度；H5/weapp 交互/文案/符号逐字一致 |
| H5 与 weapp 交互/文案保持一致 | H5/weapp 共用 `SETTLEMENT_TEXT.toggle`（`collapsed: '➕'`, `expanded: '➖'`）、`sectionToggleSymbol`、`SETTLEMENT_SECTION_DEFAULT_EXPANDED`、既有 `SETTLEMENT_TEXT.sections`；两端使用同一 `data-testid` 集合，R2 双端真实渲染断言 |
| 建议 `结算状态与操作` 保持常显 | **决策 D1：采纳建议**，状态段保持常显且不显示折叠图标/没有 toggle testid；补缴/退款/状态徽标/收支记录（独立卡片/区）不受折叠影响，R2 断言默认收起时状态段内容仍可见 |
| 标题/四段内容完整可见（展开后） | 展开后四段子项与 R2/#3747 断言一致：实付（合同租金/押金免押金/合计实付/支付构成/乐币消耗+面值/现金实付）、实际应付（实际租金/物流费/损坏赔偿/实际应付合计/支付构成）、分账结算（乐币明细三行/现金明细已收现金/唯一方向及其中项）、状态与操作（徽标/退款状态/补缴 CTA/员工提示）；R2 断言展开态四段顺序与关键行全部可见、折叠态内容不渲染 |
| 不改变后端金额字段与计算口径 | 不修改 `backend/**`、`database/**`、任何 API 路由/字段；`settlementPresentation.mjs` 仍只做标签/颜色/格式化/直读，不新增金额运算；不新增 `net_block`/`total_refund`/`fee_items` 使用 |
| 回归无 `fee_detail` 历史订单 fallback | R2 新增 H5+weapp 真实渲染用例：`fee_detail` 缺失且 `payment_records` 存在时仍常显「实付金额/实付合计」fallback 且无崩溃；legacy `fee_detail`（无 `points_account/cash_account/payable_account`）默认仅显示标题，展开 paid/payable 后可看到既有行、无分账结算、无崩溃 |
| 验收：H5/weapp 渲染断言（默认收起、展开/收起切换、标题样式、四段子项完整）；回归测试；不改后端 | R2 新测试 `order-detail-collapsible-3761.test.jsx`（H5+weapp 真实 `render(` + `fireEvent` + `screen` + `waitFor`）覆盖完整折叠闭环/标题样式/状态常显/展开完整/legacy fallback；R1 扩展模块单测；R3 更新并运行 3747/3584（先展开再断言）、修正 3710 过时 PC 静态断言并保持其移动端 4 用例、既有 3609/3619/3602 回归；R4 eslint+build:h5/build:weapp+wxml 探针 |

## 1. 实现设计（实现前锁定）

### 1.1 `frontend-mobile/src/utils/settlementPresentation.mjs`（扩展单一 owner）

- `SETTLEMENT_TEXT` 新增 `toggle: { collapsed: '➕', expanded: '➖' }`；其余已有文案不改。
- 新增 `export const SETTLEMENT_SECTION_DEFAULT_EXPANDED = false`（默认收缩的唯一判定）。
- 新增 `export function sectionToggleSymbol(expanded) { return expanded ? SETTLEMENT_TEXT.toggle.expanded : SETTLEMENT_TEXT.toggle.collapsed }`。
- 不新增任何金额/点数运算；不读取旧 `net_block` / `total_refund` / `fee_items`；不引入禁词「乐币账户」「现金账户」「仅」。

### 1.2 `frontend-mobile/src/pages/OrderDetail.jsx`（H5）

- import 新增 `SETTLEMENT_SECTION_DEFAULT_EXPANDED`、`sectionToggleSymbol`。
- 组件 state 新增 `const [paidExpanded, setPaidExpanded] = useState(SETTLEMENT_SECTION_DEFAULT_EXPANDED)`、`payableExpanded`、`splitExpanded` 同款；不影响既有 `showContract` 等其他状态。
- `费用信息` 卡片内：
  - 每个可折叠段外层保留既有 `data-testid="settlement-section-paid|payable|split"`（保持四段 DOM 顺序与 #3747 的 `assertFourSections`）。
  - 段头改为：`<View data-testid="settlement-toggle-paid" role="button" aria-expanded={paidExpanded} onClick={() => setPaidExpanded((v) => !v)} className="flex items-center justify-between mt-3 cursor-pointer"><Text data-testid="settlement-title-paid" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{SETTLEMENT_TEXT.sections.paid}</Text><Text data-testid="settlement-toggle-icon-paid" className="text-sm font-black" style={{ color: SETTLEMENT_COLORS.black }}>{sectionToggleSymbol(paidExpanded)}</Text></View>`；`payable` / `split` 同结构同 testid 后缀。
  - 段内容包在 `{paidExpanded && (<View data-testid="settlement-content-paid"> ...既有行... </View>)}`；`payable` / `split` 同款；折叠时内容节点不渲染（不是仅隐藏文字），展开后原有全部行/颜色/格式/testid 不变。
  - `split` 自身仍仅在 `hasAccounts` 时渲染；`settlement-section-split` 容器与 toggle 在无账户时不存在（legacy 兼容）。
- 第四段 `settlement-section-status` 保持原位置与原内容（仅确认标题样式已为 `text-base font-black text-black`）；不添加 toggle、不包折叠条件。
- 不改旧 `!order.fee_detail` fallback、实际租期、定损预览、合同快照、担保人、收支明细（含渠道分组）等逻辑。

### 1.3 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`（weapp）

- import 同 H5 新增常量/函数；组件 state 新增同样的三个布尔折叠状态，初始 `SETTLEMENT_SECTION_DEFAULT_EXPANDED`。
- 与 H5 对等实现：三个 `settlement-toggle-{paid,payable,split}` 可点击 `View` 头部（`onClick` 切换，`display: flex`、`alignItems: center`、`justifyContent: space-between`、`marginTop: 12/8/8`、`marginBottom: 4`）；标题 `settlement-title-*` 与图标 `settlement-toggle-icon-*` 使用 `fontSize: 14, fontWeight: '900', color: SETTLEMENT_COLORS.black`；内容包在 `{paidExpanded && <View data-testid="settlement-content-paid">...}` 等条件内；`split` 仍仅 `hasAccounts` 渲染。
- 状态段 `settlement-section-status` 保持常显，标题改为 `fontSize: 14, fontWeight: '900', color: '#000000'`（与前三段标题对比度一致，且与 H5 标题语义对齐）；不添加 toggle。
- 所有新增节点只用现有 Taro `View/Text`，不新增原生 HTML 标签；不改 legacy `!fee_detail` fallback、旧 `fee_detail` 无账户降级、状态/补缴/收支/退款逻辑。

### 1.4 测试与断言翻转

- `frontend-mobile/src/utils/settlementPresentation.test.mjs`：新增断言 `SETTLEMENT_TEXT.toggle` 等于 `{ collapsed: '➕', expanded: '➖' }`、`SETTLEMENT_SECTION_DEFAULT_EXPANDED === false`、`sectionToggleSymbol(false) === '➕'`、`sectionToggleSymbol(true) === '➖'`；保留既有全部断言与禁词/源码静态扫描；新增 emit `COLLAPSE_TOGGLE_LABELS_OK=1`、`COLLAPSE_DEFAULT_COLLAPSED_OK=1`。
- 新增 `frontend-mobile/scripts/page-smoke/order-detail-collapsible-3761.test.jsx`（vitest jsdom，H5 真实 platform + weapp `vi.doMock('../../src/platform')` → `platform/index.weapp.js` + Taro request spy，沿用 #3747 测试模式）：
  - **R2 折叠主场景**（H5 + weapp 双端，截图订单形状复用 #3747 fixture：`fee_detail` 账户齐全、settlement pending shortfall 200）：默认渲染后断言三个 toggle 图标均为 `➕`、`settlement-content-paid/payable/split` 均不存在、正文不含折叠区关键行（`合计实付`、`实际应付合计`、`乐币明细`、`应补缴现金` 等）；状态段 `settlement-section-status` 存在，状态徽标「待补缴」、`需补缴`、`去补缴 ¥2.00`、`退款状态` 可见，且 `settlement-toggle-status` 不存在；标题 `settlement-title-{paid,payable,split,status}` 样式断言：H5 `class` 含 `font-black` 且 `style.color` = `#000000`，weapp `style.fontSize` = `14px`、`style.fontWeight` = `900`、`style.color` = `#000000`；点击 `settlement-toggle-paid` → `settlement-content-paid` 出现、图标变 `➖`、paid 行（`合计实付`、`支付构成`、`乐币消耗`、`现金实付`）可见；再次点击 → 内容消失、图标回 `➕`；payable/split 同法独立验证展开/收起（payable 出现 `实际应付合计`/`损坏赔偿`；split 出现 `乐币明细`/`现金明细`/`使用乐币`/`应退现金` 或 `应补缴现金`），最后三段全部展开断言四段顺序（paid→payable→split→status）与关键子项完整可见；状态段在整个过程中始终可见；H5/weapp 各跑一遍，精确 emit `H5_DEFAULT_COLLAPSED=1` `WEAPP_DEFAULT_COLLAPSED=1` `H5_TOGGLE_EXPAND_COLLAPSE=1` `WEAPP_TOGGLE_EXPAND_COLLAPSE=1` `COLLAPSE_TITLE_STYLE=1` `STATUS_ALWAYS_VISIBLE=1` `EXPANDED_FOUR_SECTIONS=1` `COLLAPSE_RENDER_EXIT=0`（每个 token 全文件只 emit 一次）。
  - **legacy fallback 回归**（同一文件独立 `it`）：① 无 `fee_detail` + `payment_records`（含 `wechat_pay` 700）→ H5/weapp 均显示常显 `实付金额`、`实付合计`、`¥7.00`，不崩溃、无折叠 toggle；② legacy `fee_detail`（无账户，`paid_block`/`payable_block` 旧结构）→ 默认前两段收起、可点击展开看到既有行（`合同租金`/`合计实付`/`实际应付合计`），无 `settlement-section-split`，不崩溃；emit `H5_LEGACY_FALLBACK=1` `WEAPP_LEGACY_FALLBACK=1` `LEGACY_ACCOUNTS_DEGRADE=1` `LEGACY_RENDER_EXIT=0`。
- 更新既有翻转断言：
  - `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`：新增 helper `expandSection(key)` / `expandAllSections()`（若 `settlement-content-<key>` 不存在则 `fireEvent.click(q('settlement-toggle-<key>'))`）；R2 H5/weapp 与不一致 fixture 在断言前 `expandAllSections()`；R3 7 组组合回归在 `waitFor` split 段后点击 `settlement-toggle-split` 再 `evaluateCombo`；其余状态/补缴/收支断言不用展开；既有 tokens 期望值不变。
  - `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`：H5/weapp 在等待 `应退现金` 前先断言默认 `settlement-content-split` 不存在并点击 `settlement-toggle-split`，再沿用既有断言与 tokens（`H5_REFUND_SPLIT_OK=1` / `WEAPP_REFUND_SPLIT_OK=1` 等不变）。
  - `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`（仅修正 baseline 过时 PC 静态断言，移动端用例不变）：`PC/后端标签静态断言` 用例中移除对 `pcDetail.includes("settlement.refund_status === 'refunding') return '退款处理中'")` 与 `pcDetail.includes("settlement.refund_status === 'failed') return '退款失败'")` 的旧字面量断言；改为断言 `pcDetail.includes("from '../utils/settlementPresentation'")`、`pcDetail.includes('refundStatusText(settlement')`、`pcDetail.includes('refundStatusColor(settlement')`，并读取 `frontend-pc/src/utils/settlementPresentation.js` 断言 `includes("refundProcessing: '退款处理中'")` 与 `includes("refundFailed: '退款失败'")`；`pcStatus` / `pcWarehouse` / `backendEvents` 既有断言与 `!includes('押金退款中')` 负例全部保留，`PC_LABEL_SETTLING` 仍 emit（不加入 R3 合同 token 集合）；该文件其余 4 个移动端用例（`STATUS_LABEL_SETTLING` / `REFUND_STATUS_PROCESSING` / `REFUND_STATUS_FAILED` / `SHORTFALL_VISIBLE_COMPLETED` / `ACCOUNT_CANCEL_OVERDUE_LABEL` / `ACCEPT_COMPLETED_NO_PAY_NAV`）不得修改语义或删除。
  - 既有 3609/3619/3602 不修改语义（状态段常显、legacy 降级兼容，R3 复跑确认全绿）。
- `scripts/verify-3761.sh`（证据 runner，遵循 #3046）：`source scripts/verify-lib.sh`、`verify_lib_provenance 3761`、`verify_lib_finish 3761`、dirty 排除 `docs/evidence/3761` 与 `tmp`、支持 `r1|r2|r3|r4|all`、重命令经 `heavy-run.sh --scope host`；Node 22 缺失或依赖缺失 exit 2；r1 `node --test src/utils/settlementPresentation.test.mjs`；r2 新 collapsible 测试文件；r3 运行既有 6 个 page-smoke 文件（`order-detail-settlement-3747.test.jsx`、`order-refund-split-3584.test.jsx`、`order-detail-shortfall-staff-3609.test.jsx`、`order-detail-refund-staff-3619.test.jsx`、`order-detail-settlement-status-3710.test.jsx`、`damage-receipt-3602.test.jsx`）并汇总 tokens；r4 `./node_modules/.bin/eslint --no-ignore` 改动的 3 个源文件 + `npm run build:h5` + `npm run build:weapp` + wxml 原生 HTML 探针。

## 被翻转的既有断言（语义变更强制清单）

| 文件:行（当前 baseline） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx:329-374,340-366,657-675`（R2/R3） | 渲染完成后直接断言四段金额行/支付构成/分账结算方向行存在，默认全部展开 | 渲染后先断言折叠态并由 helper 点击 `settlement-toggle-{paid,payable,split}` 展开，再断言同样的四段行；既有 tokens 与期望值保持不变 | #3761：前三段默认收缩，展开后内容与 #3747 契约完全一致 |
| `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx:189-230,250-290`（H5/weapp） | 渲染后直接 `waitFor` 行「应退现金」与分账结算各行 | 先断言默认 `settlement-content-split` 不存在，点击 `settlement-toggle-split` 后 `waitFor` 同一行与既有断言；`H5_REFUND_SPLIT_OK=1` / `WEAPP_REFUND_SPLIT_OK=1` 等 token 不变 | #3761：分账结算默认收缩；断言语义不弱化 |
| `frontend-mobile/scripts/page-smoke/order-detail-shortfall-staff-3609.test.jsx`（保留，不翻转） | 状态段 `待顾客补缴`/`去补缴 ¥25.00` 默认可见 | 保持（状态段按 D1 常显） | #3761 D1 设计决策 + #3609 兼容 |
| `frontend-mobile/scripts/page-smoke/order-detail-refund-staff-3619.test.jsx`（保留，不翻转） | 员工退款按钮/toast/回调后状态默认可见 | 保持（状态段常显，按钮逻辑不变） | #3761 D3 + #3619 兼容 |
| `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx:316-334`（仅 PC 静态断言对齐 baseline） | `PC/后端标签静态断言` 断言 `frontend-pc/src/pages/OrderDetail.jsx` 含旧字面量 `settlement.refund_status === 'refunding') return '退款处理中'` / `'failed') return '退款失败'`（baseline @ `0e80b5bdd` 已失败：PC 页在 `a19a1e08a` 改用共享 `settlementPresentation`） | 断言 PC 页 import 并使用 `refundStatusText(settlement` / `refundStatusColor(settlement`，且 `frontend-pc/src/utils/settlementPresentation.js` 含 `refundProcessing: '退款处理中'` 与 `refundFailed: '退款失败'`；`pcStatus`/`pcWarehouse`/`backendEvents` 断言与 `押金退款中` 负例保留；移动端 4 用例（`结算状态`/`待补缴`/`无需退款` 等默认可见）保持不翻转 | baseline 过时静态断言的测试漂移修正（非本单功能语义变更），R3 6 文件全绿 |
| `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx:103-314`（移动端用例，保留不翻转） | `结算状态`/`待补缴`/`无需退款` 等默认可见 | 保持（状态段常显/标题仍含「结算状态」子串） | #3761 D1 + #3710 兼容 |
| `frontend-mobile/scripts/page-smoke/damage-receipt-3602.test.jsx`（保留，不翻转） | legacy `fee_detail` 页面可渲染、接受确认框可用 | 保持（legacy 降级不崩溃；接受按钮/确认框不受折叠影响） | #3761 D3 + legacy 兼容 |

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享展示模块扩展折叠标题符号/默认收缩常量/纯函数，既有标签/颜色/格式化/状态映射不回归 | `frontend-mobile/src/utils/settlementPresentation.mjs`、`frontend-mobile/src/utils/settlementPresentation.test.mjs`、`scripts/verify-3761.sh` | `bash scripts/verify-3761.sh r1`（`cd frontend-mobile && node --test src/utils/settlementPresentation.test.mjs`，非 DOM 源码静态与纯函数断言） | 纯模块/视图模型测试：toggle 文案/默认值/符号函数 + 既有全部 presentation 断言与禁词/源码扫描 | mobile utils（Node 22 `node --test`） | `SETTLEMENT_TEXT.toggle` = `➕`/`➖`、默认不展开 `SETTLEMENT_SECTION_DEFAULT_EXPANDED=false`、`sectionToggleSymbol` 双向映射正确；既有标签/颜色/格式化/方向/状态/员工提示/渠道映射 tokens 全为 1；`PRESENTATION_TEST_EXIT=0` | `bash scripts/verify-3761.sh r1` → `docs/evidence/3761/R1-presentation-toggle-contract.txt` |
| R2 订单详情 H5/weapp 前三段可折叠（默认收缩、点击展开/收起、标题加粗黑色、状态段常显、展开后四段子项完整）+ 无 fee_detail 历史 fallback/legacy 降级 | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-collapsible-3761.test.jsx`、`scripts/verify-3761.sh` | `bash scripts/verify-3761.sh r2`（Node 22 vitest 真实 `render(` + `fireEvent` + `screen` + `waitFor`；H5 真实 platform + weapp platform mock） | 截图订单形状（含账户）默认态/展开/收起/全展开；标题样式/状态段常显；无 `fee_detail` + `payment_records` fallback；legacy `fee_detail` 无账户降级 | mobile H5 + weapp 真实 DOM（render） | 默认三段仅显示标题与 `➕`、内容节点不存在；点击后 `settlement-content-*` 出现、图标 `➖`、再点击恢复；标题 H5 `font-black`+黑色、weapp 14px/900/黑色；状态段无 toggle 且徽标/补缴/退款状态默认可见；全展开后四段顺序与关键行完整；legacy fallback 常显且不崩溃；tokens `H5_DEFAULT_COLLAPSED=1` `WEAPP_DEFAULT_COLLAPSED=1` `H5_TOGGLE_EXPAND_COLLAPSE=1` `WEAPP_TOGGLE_EXPAND_COLLAPSE=1` `COLLAPSE_TITLE_STYLE=1` `STATUS_ALWAYS_VISIBLE=1` `EXPANDED_FOUR_SECTIONS=1` `H5_LEGACY_FALLBACK=1` `WEAPP_LEGACY_FALLBACK=1` `LEGACY_ACCOUNTS_DEGRADE=1` `COLLAPSE_RENDER_EXIT=0` | `bash scripts/verify-3761.sh r2` → `docs/evidence/3761/R2-collapsible-render.txt` |
| R3 既有 OrderDetail page-smoke 回归（#3747 四段式断言适配展开、#3584 分账断言适配展开、#3710 过时 PC 静态断言对齐 baseline，3609/3619/3602 保持兼容） | `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`、`frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`、`frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`、`scripts/verify-3761.sh` | `bash scripts/verify-3761.sh r3`（Node 22 vitest 真实 `render(` + `fireEvent` + `screen` + `waitFor` 运行 6 个既有 page-smoke 文件） | fix commit 后干净工作树；3747 R2/R3 与 3584 H5/weapp 先展开再断言；3710 移动端 4 用例不展开、PC 静态断言对齐共享展示模块；状态与 legacy 既有用例不展开 | mobile H5 + weapp 真实 DOM（render）+ PC 静态源码断言 | 6 个既有测试文件全部用例通过（含 3710 `PC/后端标签静态断言` 对齐后通过）；`H5_REFUND_SPLIT_OK=1` `WEAPP_REFUND_SPLIT_OK=1` `SCREENSHOT_RENDER_EXIT=0` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `H5_STAFF_HINT=1` `WEAPP_STAFF_HINT=1` `H5_TOAST=1` `WEAPP_TOAST=1` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `SHORTFALL_VISIBLE_COMPLETED=1` `C3602_ORDER_H5_CONFIRM_110=1` `C3602_ORDER_W_CONFIRM_110=1` `H3602_H5_ROWS_OK=1` `W3602_W_ROWS_OK=1` `EXISTING_TEST_EXIT=0` | `bash scripts/verify-3761.sh r3` → `docs/evidence/3761/R3-existing-tests-regression.txt` |
| R4 ESLint / H5+weapp 构建 / weapp wxml 原生 HTML 探针 | `frontend-mobile/src/utils/settlementPresentation.mjs`、`frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`scripts/verify-3761.sh` | `bash scripts/verify-3761.sh r4`（Node 22 `./node_modules/.bin/eslint --no-ignore` + `npm run build:h5` + `npm run build:weapp` + `grep -rlE` wxml DOM 探针） | fix commit 后干净工作树；Node 22；fresh 构建产物 | mobile H5 构建 + weapp 构建 + wxml DOM 探针 | eslint exit 0（0 error/no-undef）；build:h5 与 build:weapp exit 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签文件数=0；tokens `MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | `bash scripts/verify-3761.sh r4` → `docs/evidence/3761/R4-lint-build-probe.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | command | Node 22 `node --test` 纯函数/视图模型与源码静态断言 |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 + weapp）默认收缩/展开收起/标题样式/状态常显/四段完整/legacy fallback |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` + `waitFor`（H5 + weapp）既有 6 个 page-smoke 回归 |
| R4 | command | Node 22 ESLint + fresh `npm run build:h5` + `npm run build:weapp` + wxml 原生 HTML DOM 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 纯展示输入：既有截图账户对象 + `SETTLEMENT_TEXT`/`SETTLEMENT_COLORS` 常量与 `sectionToggleSymbol(false/true)` 调用 | `bash scripts/verify-3761.sh r1`（`cd frontend-mobile && node --test src/utils/settlementPresentation.test.mjs`） | `docs/evidence/3761/R1-presentation-toggle-contract.txt`（provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`COLLAPSE_TOGGLE_LABELS_OK=1` `COLLAPSE_DEFAULT_COLLAPSED_OK=1` `PRESENTATION_LABELS_OK=1` `PRESENTATION_COLORS_OK=1` `PRESENTATION_FORMAT_OK=1` `PRESENTATION_DIRECTION_OK=1` `PRESENTATION_STATUS_OK=1` `PRESENTATION_STAFF_NOTICE_OK=1` `REFUND_CHANNEL_MAP_OK=1` `PRESENTATION_TEST_EXIT=0` | toggle 文案非 `➕`/`➖`、默认值为 `true`、`sectionToggleSymbol` 反向、标签/颜色/格式化/状态映射任一 token=0、出现禁词或旧混合字段 → 对应 token=0 |
| R2 | 截图订单形状 `fee_detail`（实付/实际应付/分账账户齐全、settlement `payable_shortfall=200`、方向 shortfall）+ 无 `fee_detail` 且 `payment_records` 有 `wechat_pay 700` 的历史订单 + legacy `fee_detail` 无账户（仅 `paid_block`/`payable_block`） | 真实 `render(` OrderDetail H5+weapp（weapp `vi.doMock` platform → `platform/index.weapp.js` + Taro request spy），`fireEvent.click` 各 `settlement-toggle-*`，`screen`/`waitFor`；runner `bash scripts/verify-3761.sh r2` | `docs/evidence/3761/R2-collapsible-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_DEFAULT_COLLAPSED=1` `WEAPP_DEFAULT_COLLAPSED=1` `H5_TOGGLE_EXPAND_COLLAPSE=1` `WEAPP_TOGGLE_EXPAND_COLLAPSE=1` `COLLAPSE_TITLE_STYLE=1` `STATUS_ALWAYS_VISIBLE=1` `EXPANDED_FOUR_SECTIONS=1` `H5_LEGACY_FALLBACK=1` `WEAPP_LEGACY_FALLBACK=1` `LEGACY_ACCOUNTS_DEGRADE=1` `COLLAPSE_RENDER_EXIT=0` | 默认展开（默认态内容节点/金额行可见）、图标不是 `➕`/`➖`、点击不切换内容、标题非加粗/非黑色、状态段被折叠或默认隐藏 CTA/徽标、展开后缺关键子项、`fee_detail` 缺失 fallback 崩溃/缺失、legacy `fee_detail` 崩溃或渲染 split、出现原生 HTML 交互控件 → 对应 token=0 |
| R3 | fix commit 后干净工作树；更新后的 `order-detail-settlement-3747.test.jsx`（R2/R3 展开辅助）与 `order-refund-split-3584.test.jsx`（H5/weapp split 展开）fixture；`order-detail-settlement-status-3710.test.jsx`（PC 静态断言对齐共享展示模块，移动端 4 用例不变）；未改语义的 3609/3619/3602 既有 fixture | `bash scripts/verify-3761.sh r3`（Node 22 vitest 运行 6 个既有 page-smoke 文件，真实 `render(` + `fireEvent` + `screen` + `waitFor`；3710 另含 PC/后端静态源码断言） | `docs/evidence/3761/R3-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_REFUND_SPLIT_OK=1` `WEAPP_REFUND_SPLIT_OK=1` `SCREENSHOT_RENDER_EXIT=0` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `H5_STAFF_HINT=1` `WEAPP_STAFF_HINT=1` `H5_TOAST=1` `WEAPP_TOAST=1` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `SHORTFALL_VISIBLE_COMPLETED=1` `C3602_ORDER_H5_CONFIRM_110=1` `C3602_ORDER_W_CONFIRM_110=1` `H3602_H5_ROWS_OK=1` `W3602_W_ROWS_OK=1` `EXISTING_TEST_EXIT=0` | 任一既有测试失败/token=0；3747/3584 未先展开导致断言失败；3710 PC 静态断言仍保留过时字面量或未对齐共享模块；3609/3619/3602 任一回归失败；等价于旧 `net_block`/混合合计/禁词重新出现 → 对应 token=0 |
| R4 | fix commit 后干净工作树；Node 22；3 个改动移动端源文件；fresh `dist-h5` / `dist-weapp` 构建产物 | `bash scripts/verify-3761.sh r4`（`eslint --no-ignore` + `npm run build:h5` + `npm run build:weapp` + `grep -rlE` wxml 探针） | `docs/evidence/3761/R4-lint-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | eslint error/no-undef；build:h5 或 build:weapp exit 非 0；`dist-weapp` 非 base.wxml 含原生 HTML 交互/媒体标签（计数>0）→ 对应 token 非 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3761`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物出现且值等于期望值。
- ID set：R1 10 token；R2 11 token；R3 17 token；R4 5 token（与 Evidence Contract 逐字一致）。
- title/section order：H5/weapp DOM 中 `settlement-section-paid` → `settlement-section-payable` → `settlement-section-split` → `settlement-section-status` 顺序保持不变；前三段默认仅显示标题行（`settlement-toggle-{paid,payable,split}` + `settlement-title-*` + `settlement-toggle-icon-*`），`settlement-content-{paid,payable,split}` 仅展开后渲染；第四段始终可见且无 `settlement-toggle-status`。
- title style：前三段与状态段标题黑色加粗（H5 `font-black` + `#000000`；weapp `fontSize: 14, fontWeight: 900` + `#000000`），图标 `➕`（收起）/`➖`（展开）。
- language / forbidden：用户面禁止词保持 #3747 约束（无「应退款」「乐币账户」「现金账户」「-1 点」「退款合计」「净额」「（折后）应付」「仅」）；toggle 符号严格为 `➕`/`➖`；不改既有金额文案/颜色语义。
- derived values：不改变只读/不推算契约（`payable_block.subtotal` 等仍原样展示；不改后端字段/计算）；默认不展开由 `SETTLEMENT_SECTION_DEFAULT_EXPANDED === false` 单一决定。
- provenance：全部产物由 fix commit 之后干净工作树生成（dirty 仅统计 tracked 产品文件，排除 `docs/evidence/3761` 与 `tmp`）；`evidence.json.commit` 等于最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-ui-interaction-check.md` / `i18n-scan.md`；pre-ready P5/P20 按既有规则。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3761/R1-presentation-toggle-contract.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3761/R2-collapsible-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3761/R3-existing-tests-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3761/R4-lint-build-probe.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3761.sh r1` | `docs/evidence/3761/R1-presentation-toggle-contract.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`COLLAPSE_TOGGLE_LABELS_OK=1` `COLLAPSE_DEFAULT_COLLAPSED_OK=1` `PRESENTATION_LABELS_OK=1` `PRESENTATION_COLORS_OK=1` `PRESENTATION_FORMAT_OK=1` `PRESENTATION_DIRECTION_OK=1` `PRESENTATION_STATUS_OK=1` `PRESENTATION_STAFF_NOTICE_OK=1` `REFUND_CHANNEL_MAP_OK=1` `PRESENTATION_TEST_EXIT=0` | 同左 | toggle 文案非 `➕`/`➖`、默认值非 false、符号函数反向、既有标签/颜色/格式化/状态/渠道断言任一失败、出现禁词或旧混合字段；任一 token 反向 | dev |
| R2 | `bash scripts/verify-3761.sh r2` | `docs/evidence/3761/R2-collapsible-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_DEFAULT_COLLAPSED=1` `WEAPP_DEFAULT_COLLAPSED=1` `H5_TOGGLE_EXPAND_COLLAPSE=1` `WEAPP_TOGGLE_EXPAND_COLLAPSE=1` `COLLAPSE_TITLE_STYLE=1` `STATUS_ALWAYS_VISIBLE=1` `EXPANDED_FOUR_SECTIONS=1` `H5_LEGACY_FALLBACK=1` `WEAPP_LEGACY_FALLBACK=1` `LEGACY_ACCOUNTS_DEGRADE=1` `COLLAPSE_RENDER_EXIT=0` | 同左 | 默认展开或内容节点默认存在；图标非 `➕`/`➖` 或点击不切换；标题非加粗/非黑色；状态段被折叠/CTA 或徽标默认不可见；展开后缺四段子项；无 fee_detail fallback 缺失或崩溃；legacy fee_detail 渲染 split/崩溃；出现原生 HTML 交互控件；任一 token 反向 | dev |
| R3 | `bash scripts/verify-3761.sh r3` | `docs/evidence/3761/R3-existing-tests-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`H5_REFUND_SPLIT_OK=1` `WEAPP_REFUND_SPLIT_OK=1` `SCREENSHOT_RENDER_EXIT=0` `H5_REGRESSION_COMBOS=1` `WEAPP_REGRESSION_COMBOS=1` `H5_STAFF_HINT=1` `WEAPP_STAFF_HINT=1` `H5_TOAST=1` `WEAPP_TOAST=1` `STATUS_LABEL_SETTLING=1` `REFUND_STATUS_PROCESSING=1` `REFUND_STATUS_FAILED=1` `SHORTFALL_VISIBLE_COMPLETED=1` `C3602_ORDER_H5_CONFIRM_110=1` `C3602_ORDER_W_CONFIRM_110=1` `H3602_H5_ROWS_OK=1` `W3602_W_ROWS_OK=1` `EXISTING_TEST_EXIT=0` | 同左 | 任一既有测试失败或 token=0；3747/3584 未展开导致断言失败；3710 过时 PC 静态断言未对齐共享展示模块或移动端用例回归；3609/3619/3602 任一回归；旧混合合计/禁词回归；任一 token 反向 | dev |
| R4 | `bash scripts/verify-3761.sh r4` | `docs/evidence/3761/R4-lint-build-probe.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LINT_BUILD_EXIT=0` | 同左 | eslint error/no-undef；build:h5/weapp 非 0；wxml 原生 HTML 标签计数 >0；任一 token 反向 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3761 正文（默认收缩、标题加粗/对比度、右侧 `➕`/展开后 `➖`、H5/weapp 一致、状态段常显建议、验收建议）；② 当前实现真值：`frontend-mobile/src/pages/OrderDetail.jsx:651-887,1129-1180` 与 `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx:611-925`（四段式已有，三段标题浅灰小字且内容常显）；③ 共享展示契约 owner：`frontend-mobile/src/utils/settlementPresentation.mjs`（只扩展 toggle 符号/默认展开/纯函数，不引入金额运算）；④ 既有测试真值：§0 F6/F8（3747/3584 需翻转展开；3609/3619/3602 保持；3710 移动端保持、其 PC 静态断言在 baseline 已过时需修正对齐共享展示模块）；⑤ 规格文档：`docs/spec/ui/ui.md` §2.14a 四段顺序/字段/文案/颜色契约继续满足，本单不改文档（#3745 仍 OPEN，文档跟进另走该单，不阻塞）。
- **差异核对**：`git fetch origin --prune`；`origin/develop`=`0e80b5bddd39c26b0250e449537ccbca36a38cc6`；本单不改后端/数据库/路由。若 `/work` 发现基线已漂移或同文件存在冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule；本单不新增/不改后端路由，仅消费既有只读字段）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/orders/:id` | `backend/main.go:785`；`handlers.GetOrder` | 读取 `fee_detail`（四段式展示数据）、`settlement`、`payment_records`、`refund_records`；本单不改响应字段/计算 |
| `POST /api/orders/:id/refund` | `backend/main.go:597`；`UserSettlementHandler.StaffRefundOrder` | 既有员工退款按钮行为（状态段常显，回归 #3619 不受折叠影响） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3761/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 只读（`gh`/`git`/`grep`/`sed`/`cat`/selector/`api-endpoint-check`/`plan-lint`），未运行 Node/vitest/build/eslint/全量 pre-ready/未创建 worktree；运行期证据由 `/work` 在 heavy 结点执行。盲区：jsdom 不执行微信真机页面栈/触摸与渲染引擎，但可验证 Taro 组件树/文本/颜色/点击事件；weapp 原生 HTML 不在 jsdom 暴露，由 R4 编译产物 wxml DOM 探针兜底；ESLint 忽略 `*.test.jsx`，测试文件由 vitest 执行验证。
- **执行顺序**：扩展 `settlementPresentation.mjs` + 更新 `settlementPresentation.test.mjs` → 改 H5 `OrderDetail.jsx` → 改 weapp `OrderDetail.jsx` → 新增 `order-detail-collapsible-3761.test.jsx` → 更新 3747/3584 测试展开辅助 → 修正 3710 `PC/后端标签静态断言` 对齐共享展示模块 → 新增 `scripts/verify-3761.sh` → fix commit 后干净 worktree 运行 `bash scripts/verify-3761.sh all` → 生成 `docs/evidence/3761/plan.md`/`evidence.json`/`pre-ready-3761.json`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 折叠范围：前三段（实付部分、实际应付部分、分账结算）可折叠且默认收缩；第四段「结算状态与操作」保持常显、不提供折叠控件；`!fee_detail` 的实付金额 fallback 与收支明细保持常显 | Architect（Issue 建议 + 主操作可达性） | 已锁定：R2 `H5_DEFAULT_COLLAPSED=1` `WEAPP_DEFAULT_COLLAPSED=1` `STATUS_ALWAYS_VISIBLE=1`；R3 3609/3619/3710/3602 回归全绿 | 无；若实现将状态段折叠或隐藏 CTA 即 FAIL |
| D2 交互与标题样式：H5/weapp 点击标题行切换展开/收起，收起显示 `➕`、展开显示 `➖`；标题加粗提高对比度（H5 `text-sm font-black` + `#000000`；weapp `fontSize: 14, fontWeight: '900', color: '#000000'`）；符号/默认状态来自 `settlementPresentation.mjs` 单一 owner（`SETTLEMENT_TEXT.toggle`、`sectionToggleSymbol`、`SETTLEMENT_SECTION_DEFAULT_EXPANDED`）；新增 `settlement-toggle-*` / `settlement-title-*` / `settlement-toggle-icon-*` / `settlement-content-*` testid，保留既有 `settlement-section-*` / `amount-*` testid | Architect（Issue 要求 + #3747 展示契约延续） | 已锁定：R1 `COLLAPSE_TOGGLE_LABELS_OK=1` `COLLAPSE_DEFAULT_COLLAPSED_OK=1`；R2 `H5_TOGGLE_EXPAND_COLLAPSE=1` `WEAPP_TOGGLE_EXPAND_COLLAPSE=1` `COLLAPSE_TITLE_STYLE=1` `EXPANDED_FOUR_SECTIONS=1` | 无 |
| D3 数据与语义不变：不改后端金额字段/计算/路由；不改四段顺序、颜色语义、只读边界、无客户端合计；不改 #3747 四段文案/方向/渠道/状态契约；legacy `fee_detail`（无账户）降级仍可用并可折叠展开；无 `fee_detail` fallback 保持原样 | Architect（Issue 验收建议 + #3747 回归） | 已锁定：R2 `LEGACY_ACCOUNTS_DEGRADE=1` `H5_LEGACY_FALLBACK=1` `WEAPP_LEGACY_FALLBACK=1`；R3 既有 6 测全绿；R4 构建/探针 | 无 |
| D4 核心文档一致性：`docs/spec/ui/ui.md` §2.14a 仍满足（四段固定顺序、字段只读、文案/颜色/状态契约不变）；本单仅新增折叠展示交互，不修改核心文档；规格文档同步归 #3745（OPEN）/后续文档单，不在本单扩张 | Architect（Core Document scan） | 已锁定：计划不改 `docs/spec/ui/ui.md` 且不改任何字段口径 | 无 |
| D5 既有断言翻转：`order-detail-settlement-3747.test.jsx` 与 `order-refund-split-3584.test.jsx` 增加“先展开再断言”步骤（默认收缩语义翻转）；`order-detail-settlement-status-3710.test.jsx` 仅其 `PC/后端标签静态断言` 对齐 baseline 已落地的 PC 共享展示模块（修正 baseline 过时断言，非语义弱化），移动端用例不改语义；3609/3619/3602 保持不改语义；任何实现若依赖旧“默认展开”断言即 FAIL | Architect（语义变更强制清单） | 已锁定：R3 `SCREENSHOT_RENDER_EXIT=0` `H5_REFUND_SPLIT_OK=1` `WEAPP_REFUND_SPLIT_OK=1` `EXISTING_TEST_EXIT=0` | 无 |
| D6 检查模块/标签登记：`WARN:CHECK_UNKNOWN_TAG enhancement`/`status:todo`/`frontend` 为流程/框架标签；selector 返回 5 模块（`light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-ui-interaction-check.md` / `i18n-scan.md`）；`checks_applied` 按此写入；未选模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 保持 light 只读 | Architect | 已登记；无未知业务标签阻塞 | 无 |
| D7 R3 baseline 3710 过时 PC 静态断言处置（Plan Gap #2）：选选项 ① —— 将 `order-detail-settlement-status-3710.test.jsx` 纳入本单 Files/翻转清单，仅修正其 `PC/后端标签静态断言` 对齐 baseline 祖先 `a19a1e08a` 已落地的 `frontend-pc/src/utils/settlementPresentation.js`（`refundStatusText`/`refundStatusColor`）；R3 仍运行完整 6 文件并要求全部用例通过、R3 合同 token 集合不变；选项 ②（`-t` 过滤 + follow-up）不采用 | Architect（Plan Gap 评论 #2） | 已锁定：R3 `EXISTING_TEST_EXIT=0` 与全部既有 token 为 1；3710 移动端 4 用例保留 | 无；若直接删掉 3710 用例或跳过整文件即 FAIL |

## Out of Scope

- 不修改后端任何代码/字段/路由/计算；不改数据库模型/迁移；不新造任何字段。
- 不改 `docs/spec/ui/ui.md` 或其它规格/用例文档（`#3745` 仍 OPEN，文档跟进另立/沿用该单，不阻塞本实现）。
- 不改 `frontend-mobile/src/pages/Payment.jsx`、`pages-weapp/payment/Payment.jsx`、`ReturnSettlement.jsx`、`MessageDetail.jsx`、`frontend-pc/**` 产品源码（仅修正 `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx` 中的过时 PC 静态断言）；不修改四段式之外的卡片/流程（除标题样式与折叠必要改动）；不引入新页面/新路由/新设计系统。
- 不改变 `!order.fee_detail && payment_records` fallback 的展示结构/位置（仅回归验证）；不改变 `收支明细` 的渠道分组或常显逻辑；不折叠 `结算状态与操作`。
- 不把全量 `npm run smoke`/全量构建放入行级 Evidence Contract；行级只跑定向 vitest 文件、`node --test`、eslint、fresh build:h5/build:weapp 与 wxml 探针（全量回归由父/批次 gate 承担）。

### Workload

- Size: M
- Basis: 3 个源文件（共享展示模块 + H5/weapp OrderDetail）+ 3 个既有测试文件更新（3747/3584 展开辅助、3710 过时 PC 静态断言对齐）+ 1 个新 page-smoke 测试 + `scripts/verify-3761.sh` + 4 行证据与 pre-ready/evidence 产物；无后端/迁移/新端点/新页面；涉及双端折叠交互、标题样式与既有测试断言语义翻转
- Confidence: high

### Files（变更文件清单）

实现与工具：

- `frontend-mobile/src/utils/settlementPresentation.mjs`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`

测试与证据 runner：

- `frontend-mobile/src/utils/settlementPresentation.test.mjs`
- `frontend-mobile/scripts/page-smoke/order-detail-collapsible-3761.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-3747.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-refund-split-3584.test.jsx`
- `frontend-mobile/scripts/page-smoke/order-detail-settlement-status-3710.test.jsx`
- `scripts/verify-3761.sh`

证据与报告：

- `docs/evidence/3761/R1-presentation-toggle-contract.txt`
- `docs/evidence/3761/R2-collapsible-render.txt`
- `docs/evidence/3761/R3-existing-tests-regression.txt`
- `docs/evidence/3761/R4-lint-build-probe.txt`
- `docs/evidence/3761/plan.md`
- `docs/evidence/3761/evidence.json`
- `docs/evidence/3761/pre-ready-3761.json`

*Model: DeepSeek V4.1 Flash 1214*



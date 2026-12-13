## Accepted Plan (Rev 1)

Issue: #3399 — [Bug] H5 维修服务补缴跳转用 order_id，支付页只读 id → 补缴页落「支付数据不存在」
Checks-Index: v1

Tags: bug, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend" --files "frontend-mobile/src/pages/MessageDetail.jsx,frontend-mobile/src/pages/Payment.jsx,frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx,scripts/verify-3399.sh,docs/cases/repair-service.md,docs/cases/h5-weapp-differences.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D13** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不改文案/不改控件**，只把跳转 URL 的查询键对齐既有契约、并补 H5 明细分项渲染；控件可达性由 R1 的 `fireEvent.click` + R2/R3 的 `render(`+`screen.getByRole('button')` 承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：两处 effect 的 `catch {}` 是既有形态且**零改动**；本单不改取数/错误分支，只改 URL 键与一个纯渲染分支）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：入口是消息列表「去补缴」点击与维修单详情「支付」按钮，均属常规点击路径，无上游数据前置，见 `## 可达性` 与 D1）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 `POST /api/pay/calculate` 契约与参数名，只改前端 URL 键）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（内联：`docs/cases/h5-weapp-differences.md` 与 `docs/cases/repair-service.md` 均**不在** `AGENTS.md ## Core Documents` 列表内；本单对两者只做「已收敛行为登记 + 既有错误陈述纠正」，不改规格口径，见 D9）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由 DOM 渲染断言与请求 URL/请求体断言直接判定）。
> - `frontend-diag` 已执行：Issue 描述的是**参数键不一致**（不是 JS 运行时错误），无需 Console 截图/后端日志取证；判据由「跳转 URL 的查询键 + 支付页渲染文本 + `/pay/calculate` 请求体」直接判定（见 `## Bug Reflection Matrix`）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `vitest` / `eslint` / `go build` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `b9786bdaa`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 Vite + `App-H5.jsx` 路由表；`/payment` 与 `/message-detail` 均已注册 | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；`frontend-mobile/src/App-H5.jsx:296`（`/payment`）、`:293-294`（`/messages/:id`、`/message-detail`），均包 `ProtectedRoute` |
| 2 | H5 支付页订单标识**只读 `id`** | `frontend-mobile/src/pages/Payment.jsx:25`（`pType = searchParams.get('type')`）、`:26`（`pId = searchParams.get('id')`）；`grep -n "order_id" frontend-mobile/src/pages/Payment.jsx` → 0 命中 |
| 3 | weapp 支付页**双源**接受 `id \|\| order_id` | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:31-32`（初值 `params.id \|\| params.order_id`）、`:48-54`（`useLoad` 同解析）、`:59-62`（`useDidShow` 同解析） |
| 4 | 缺陷行：消息详情「去补缴」的 H5 分支用 `order_id`，weapp 分支也用 `order_id` | `frontend-mobile/src/pages/MessageDetail.jsx:512-518`（`isRepair` 判定 + `Taro.redirectTo` / `navigate` 两分支） |
| 5 | 补缴通知的 `action_data.order_id` 就是**维修单 UUID**（`repair_requests.id`），`order_type=repair_service` | `backend/handlers/repair_service.go:1774-1790`（`ad["order_id"] = rr.ID`、`ad["order_type"] = "repair_service"`；通知 `ref_id=rr.ID`、`ref_type="repair"`、`action_type="payment_shortfall"`） |
| 6 | 后端 `/pay/calculate` 对 `repair_service` **前置 uuid 校验**，空 id → `40002 支付数据不存在，请返回后重新进入` | `backend/handlers/payment_calculate.go:52-58`（uuid 集合含 `repair_service`）；`:80-82`（`case "repair_service"`） |
| 7 | `repair_service` calculate 返回 `title` + `details.items/total`（补缴场景 `title="物流费补缴"`，items 单项「物流费补缴」） | `backend/handlers/payment_calculate.go:193-230`（`loadRepairServicePayment`：`models.RepairReqStatusClosed` + pending shortfall → `Title="物流费补缴"`、`Details={items:[{label:"物流费补缴",amount}], total}`） |
| 8 | **weapp 支付页有 `repair_service` 明细分项分支**（items + 合计） | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:825-838`（`renderDetailsBlock` 的 `type === 'repair_service'`：`svcItems.map` + `合计` 行） |
| 9 | **H5 支付页没有 `repair_service` 明细分项分支** → `renderDetailsBlock` 对该 type 返回 `undefined`，明细块整块空白（无 items、无「合计」） | `frontend-mobile/src/pages/Payment.jsx:537-620+`（分支仅覆盖 `rent` / `repair|requote` / `damage` / `refund` / `payment_shortfall` / `renewal` 等，**无** `repair_service`）；调用点 `:178`（`renderDetailsBlock(data.details, data.type)`） |
| 10 | 因此 H5 上 `type=repair_service&id=<uuid>` **本来就可从维修单详情 4 个入口到达**，且到达后明细为空（既有潜伏缺口，不止消息详情一条入口） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:277`、`:324`、`:349`、`:775` 均 `nav('/payment?type=repair_service&id=' + orderId)`；该页是**共享 jsx**（H5 `App-H5.jsx:313` 注册 `/repair-service-detail`；weapp `pages-weapp/repair-service-detail/index.tsx:2`） |
| 11 | 既有文档对 URL 键的表述**已与代码冲突**：文档说「维修服务→标准支付页统一使用 `order_id`」，实际 4/5 处调用点用 `id` | `docs/cases/repair-service.md:111`（「**支付跳转参数（#2110）**：维修服务→标准支付页统一使用 `order_id`（支付页 `id \|\| order_id` 双源兼容）」）vs 事实 #10（`RepairServiceDetail` 4 处 `id=`）与事实 #4（只有 `MessageDetail` 1 处 `order_id`） |
| 12 | API 层权威口径是 `id`（请求体字段名） | `docs/spec/api/api.md:4916`（`POST /api/pay/calculate {type:"repair_service", id:<维修单id>}`） |
| 13 | H5 支付页 `!data` 终止态文案 = `支付数据不存在` | `frontend-mobile/src/pages/Payment.jsx:140`（`<span className="text-zinc-400">{t("支付数据不存在")}</span>`） |
| 14 | 兄弟票 **#3394（`accepted`，未实现）** 会把「缺 `id`」前置为终止态「支付参数缺失，请从订单详情重新进入」，即本单的 `order_id` 负例在两票任意先后顺序下都必须判红 | `gh issue view 3394 --json labels` → `status:accepted`；其 Accepted Plan D2（`missingParams = !pType \|\| (pType !== 'membership' && !pId)` + 终止分支在 `isStaff` 之后、`loading` 之前） |
| 15 | 兄弟票 **#3400（H5 `membership` 装载）** / #3391 / #3395 与 #3399 均无文件级冲突（`Payment.jsx` 只被 #3394/#3400 同时触及，本单只加渲染分支 + 不改取数前置） | `gh issue view 3394/3400 --json labels`；本单 diff 面 = `renderDetailsBlock` 内新增一个 `if` 块 + `MessageDetail` 一处 URL 字符串 |
| 16 | H5 `/payment` 既有用例均为**带参**形态（`type=rent`），无 `repair_service` 用例 | `frontend-mobile/scripts/page-smoke/routes.js:32-38`；`frontend-mobile/scripts/page-smoke/smoke.test.jsx:47-95`；`grep -rln "type=repair_service" frontend-mobile/scripts/page-smoke/` → 0 命中 |
| 17 | page-smoke 的 `fetch` 桩是 `vi.fn`（可断言请求 URL 与请求体），且 `platform/browser.js` 的 `request` 走 `fetch` → 桩可拦截 `axios` 之外的 `api.*` 调用 | `frontend-mobile/scripts/page-smoke/mock-platform.js:27-50`（`installFetchMock`）、`:55`（`vi.stubGlobal('fetch', …)`）；`frontend-mobile/src/platform/browser.js:74-86`（`request = fetch(...)`）；`frontend-mobile/src/services/api.js:660-666`（`notificationApi.detail` → `api.get('/notifications/<id>')`） |
| 18 | 消息详情 H5 入参读 query `id`，列表页 H5 跳 `/message-detail?id=<n>` → 用例入口确定 | `frontend-mobile/src/pages/MessageDetail.jsx:40`；`frontend-mobile/src/pages/Messages.jsx:97` |
| 19 | 两端支付页标题一致（`支付确认`），补缴场景卡片标题来自服务端 `data.title`（`物流费补缴`）→ 本单**不改标题** | weapp `pages-weapp/payment/index.config.ts`（`navigationBarTitleText: "支付确认"`）；H5 `Payment.jsx:165-168`（非 `appeal`/`payment_shortfall` 时 `支付确认`）；事实 #7 |
| 20 | 构建/测试必须 Node 22（Taro v4 不兼容 Node 24）；`smoke` = `vitest run --config vitest.config.js`，include `scripts/page-smoke/**/*.test.jsx` | `frontend-mobile/package.json:15`；`frontend-mobile/vitest.config.js:14-21` |
| 21 | `payment_shortfall`（租赁补缴）分支**本来就正确**（跳转与读取都用 `id`），本单不得改动其行为 | `frontend-mobile/src/pages/MessageDetail.jsx:518`；`Payment.jsx:26`；计算分支 `backend/handlers/payment_calculate.go:94-99` |
| 22 | 既有 smoke 中不存在「`type=repair_service` 明细渲染」断言 → 零翻转 | `grep -rn "repair_service" frontend-mobile/scripts/page-smoke/` → 0 命中 |

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 消息详情（补缴通知）→「去补缴」 | `notification.action_type=payment_shortfall` + `action_data.order_type=repair_service` | H5 跳 `/payment?type=repair_service&order_id=<uuid>` → `pId=''` → `/pay/calculate` 空 id → `40002` → 落「支付数据不存在」（**入口可见、跳转成功、落地即失败**） | 跳 `/payment?type=repair_service&id=<uuid>` → 载入「物流费补缴」明细 + 支付按钮 |
| 维修单详情 →「支付 / 补缴」按钮 | `id=<uuid>` | 明细块**空白**（无 items、无「合计」），只剩标题 + 金额 + 支付按钮 | 渲染 items 分级 + 「合计」 |
| 租赁补缴（对照，不改） | `type=payment_shortfall&id=<uuid>` | 正常 | 正常（零改动） |

- 上游前置条件：**无**。两条入口都是应用内常规点击（`MessageDetail.jsx:512` 的按钮、`RepairServiceDetail.jsx:277/324/349/775`），不需要手输地址或特殊条件 → 无「新逻辑不可达」风险。
- 判据可假性（R1/R2/R3 各带一条负例，见 `## Assertions`）。

## 变更设计（实现前锁定）

### D1 口径：跳转方对齐 `id`（Issue 建议的 A 方案），不改 weapp 参数形态

- 依据：`id` 是后端唯一认可的请求字段（事实 #6/#12），也是 4/5 处调用点与 weapp 兼容层的**共同可读键**（事实 #3/#10）。选 A 后**两端所有入口都传 `id`**，用户可见行为完全等价；weapp 的 `order_id` 别名仅作历史兼容保留（零 diff）。
- 否决 B（H5 支付页也接 `order_id`）：会让「同一页面两种键」在 H5 扩散，且 `MessageDetail` 的 weapp 分支与 `RepairServiceDetail` 仍不统一，问题只是被容忍而非消除；同时与本单「负数判据可判红」的要求冲突（容忍了就无法用 `order_id` 形态证明判据）。

### D2 `MessageDetail.jsx`（H5 分支一行改键）

`:516-518` 的 `else` 分支（仅 H5）把 `order_id=` 改为 `id=`；weapp 分支（`:513`）**逐字不变**（D8）。同时把 `#2122` 注释补一句「URL 键统一 `id`（#3399）」，避免下次再写 `order_id`。

### D3 `Payment.jsx`（H5 明细分项：新增 `repair_service` 分支）

在 `renderDetailsBlock`（`:537`）**最前**新增分支，镜像 weapp（事实 #8）但用 H5 DOM 元素（`<div>` / `<span>`，与同函数既有分支同构）：

```jsx
  // #3399：维修服务单补缴明细（与服务端 /pay/calculate type=repair_service 对齐，
  // items 由服务端权威给出；与 weapp renderDetailsBlock 的 repair_service 分支等价）
  if (type === 'repair_service') {
    const svcItems = details?.items || []
    return (
      <div>
        {svcItems.map((it, i) => (
          <Row key={i} label={it.label} value={`¥${formatCents(Number(it.amount || 0))}`} valueSize="13px" />
        ))}
        <Row label={t("合计")} value={`¥${formatCents(Number(details?.total || 0))}`} bold />
      </div>
    )
  }
```

- 只加渲染分支，**不改**取数、不改 `pId` 解析、不改 `afterPaySuccess`、不改终止态（D5/D6）。
- 金额口径 `formatCents(Number(...))` 与同文件其他分支一致（服务端返回「分」）。

### D4 文档口径纠错（两处，先于实现完成）

| 文件 | 现状 | 修后 |
|------|------|------|
| `docs/cases/repair-service.md:111` | 「维修服务→标准支付页统一使用 `order_id`（支付页 `id \|\| order_id` 双源兼容）」——与事实 #10/#4 不符（4 处 `id`、1 处 `order_id`），是本缺陷的**文档级根因** | 「标准支付页 URL 统一使用 `id=<维修单id>`（= 后端 `/pay/calculate` 的 `id` 字段）；weapp 支付页兼容层另接受历史别名 `order_id`（#2110 形态），**H5 不接受**（#3399）」 |
| `docs/cases/h5-weapp-differences.md` §2.1（已核对一致，登记防回归） | 未覆盖「支付页订单标识键 / `repair_service` 明细分项」这条已收敛差异 | 新增 2 行：① 订单标识键：两端入口均传 `id`，weapp 兼容层别名 `order_id` 不改变用户可见行为；② `repair_service` 支付明细：两端均渲染 items + 「合计」（#3399 收敛，此前 H5 空白） |

- 判定：属该文件 §3 步骤 2（两端行为等价 → 补登），**不改变规格口径**，故本 Issue 不需要 `## Core Update` 章节（见 D9）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 消息详情点「去补缴」（维修服务单）→ 支付页渲染终止文案「支付数据不存在」，**补缴无法完成**；即使键对齐，H5 支付页的补缴明细块也是空白（无 items / 无「合计」） |
| trigger | 通知 `action_type=payment_shortfall` + `action_data.order_type='repair_service'`（`repair_service.go:1774-1790`）→ 点按钮走 `env.isMiniProgram === false` 分支 → `navigate('/payment?type=repair_service&order_id=<uuid>')` → `Payment.jsx:26` 取 `searchParams.get('id')` 得 `''` → `POST /api/pay/calculate {type:'repair_service', id:''}` → `40002`（`payment_calculate.go:52-58`）→ `data` 为空 → `:140` 终止态 |
| root cause | ① **键名分裂**：同一业务在 H5 用 `order_id`、在 weapp 用 `id \|\| order_id`，#2110 只给 weapp 加了双源兼容，H5 侧加了 `order_id` 调用却没加读取；② **文档反向背书**：`docs/cases/repair-service.md:111` 声明「统一使用 `order_id`」，而 4/5 调用点实际用 `id`，缺一个唯一权威口径；③ **H5 缺 `repair_service` 明细分支**：`renderDetailsBlock` 无该 type → 即使键对齐也只渲染标题/金额 |
| test blind spot | page-smoke 的 `/payment` 只有 `type=rent` 带参用例（`routes.js:32-38`、`smoke.test.jsx:47-95`），`grep -rln "type=repair_service" scripts/page-smoke/` → 0；`MessageDetail` 的「去补缴」按钮**零测试**；构建/Lint 全绿（键名只影响运行时 URL 语义） |
| same-class paths | 同类「跳转键 ≠ 读取键」扫描（已核对，本单范围外）：`type=payment_shortfall` 与 `type=damage`/`appeal`/`refund`/`rent` 的 H5 跳转均用 `id`（事实 #21）；weapp 侧统一 `id \|\| order_id`；后端只认 `id`（事实 #12） |
| fix layer | 前端两处：`MessageDetail` 的 H5 URL 字符串（1 个键）+ `Payment.renderDetailsBlock` 一个纯渲染分支；配套 2 处文档口径。零后端、零路由、零 weapp 代码、零交互控件变化 |
| red-green | 红：R1 用**修前形态**（`order_id=` 的内联 `NegNav` 组件）点击后目标 URL 含 `order_id` → `P3399_NAV_RED_PROOF=1` 证明断言可判假；R2 用**修前形态**（无 `repair_service` 分支的内联 `NegDetails`）渲染后无「合计」→ `P3399_DETAIL_RED_PROOF=1`；R3 用 `order_id=` 直达支付页 → 无明细/无支付按钮 + 终止文案 → 证明旧形态不会静默通过 |
| prevention | 新增 jsdom 用例固定「调用方键 = `id`」与「`repair_service` 明细渲染」两条契约；负例组件保证判据非恒真；文档改为唯一权威口径（`id`），避免下一个人再按旧文档写 `order_id` |
| blast radius | `MessageDetail` 只动 H5 `else` 分支（weapp 分支逐字不变）；`Payment.renderDetailsBlock` 只新增一个 type 分支（其余 type 走原路径）；租赁补缴/租金/定损/退款/续期/会员费链路零改动；文档仅纠正错误陈述 + 登记已收敛行为 |
| semantics authority | 本单为 `target_semantics`（目标口径：URL 键统一 `id`、H5 必须渲染 `repair_service` 明细）；`docs/cases/repair-service.md:111` 的旧表述作为 `historical_baseline` 被纠正，不作判据 |
| observability | 前端无埋点通道；判定靠 DOM 渲染断言 + `fetch` 请求 URL/请求体断言，不依赖运行时观测 → 记录为已知边界 |
| rollback | 三处小 hunk（1 个 URL 键、1 个渲染分支、2 段文档）→ revert 即回原行为，无 schema/接口依赖 |
| follow-ups | 见 D6：H5 支付成功后落通用 `/success` 页（weapp 回维修单详情）记为**另一条入口收敛**，当日立项 **#3405**；不改前端“缺参终止态”（#3394）、不改 H5 `membership` 装载（#3400） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 「去补缴」跳转键 = `id`：`fireEvent.click` 后目标 URL 含 `type=repair_service` 与 `id=<维修单uuid>`、**不含** `order_id=`；修前形态负例组件（`NegNav`）点击后 URL 含 `order_id=`（判据可判假）；租赁补缴按钮仍为 `type=payment_shortfall&id=` | `frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx` | `bash scripts/verify-3399.sh r1`（单文件 `vitest run -t '^R1 '`；`@testing-library/react` `render(` + `fireEvent.click` + `MemoryRouter` + `useLocation` 探针） | 修后工作树；fetch 桩提供 `GET /api/notifications/:id`（`action_type=payment_shortfall`、`action_data={order_id, order_type:'repair_service', shortfall_amount}`） | H5（jsdom 渲染真实 `MessageDetail.jsx`） | `P3399_NAV_TYPE_OK=1`、`P3399_NAV_ID_OK=1`、`P3399_NAV_NO_ORDER_ID=1`、`P3399_NAV_SHORTFALL_RENT_OK=1`、`P3399_NAV_RED_PROOF=1`、`P3399_R1_EXIT=0` | `docs/evidence/3399/R1-nav-param.txt` |
| R2 H5 `/payment?type=repair_service&id=<uuid>` 渲染补缴明细：标题「物流费补缴」+ 明细行 + 「合计」+ 支付按钮；`/pay/calculate` 请求体 `{type:'repair_service', id:<uuid>}`；修前形态负例组件（`NegDetails`）无「合计」 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx` | `bash scripts/verify-3399.sh r2`（`vitest run -t '^R2 '`；`render(` + `screen.getByText` / `getByRole('button')`） | 修后工作树；fetch 桩按后端语义返回 `{title:'物流费补缴', amount, details:{items:[{label:'物流费补缴',amount}], total}}` | H5（jsdom 渲染真实 `Payment.jsx`） | `P3399_DETAIL_TITLE=1`、`P3399_DETAIL_ITEM=1`、`P3399_DETAIL_TOTAL=1`、`P3399_PAY_BUTTON=1`、`P3399_CALC_BODY_ID_OK=1`、`P3399_DETAIL_RED_PROOF=1`、`P3399_R2_EXIT=0` | `docs/evidence/3399/R2-detail-render.txt` |
| R3 负例：旧形态 `type=repair_service&order_id=<uuid>` **不**可支付（无明细行、无「合计」、无支付按钮，且出现终止文案——`支付数据不存在` 与 #3394 的 `支付参数缺失，请从订单详情重新进入` 任一皆可，兼容两票先后顺序） | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx` | `bash scripts/verify-3399.sh r3`（`vitest run -t '^R3 '`；`render(` + `screen.queryBy…`） | 修后工作树；桩按后端语义对空/非 uuid `id` 返回 `40002` | H5（jsdom） | `P3399_LEGACY_NO_DETAIL=1`、`P3399_LEGACY_NO_PAY_BUTTON=1`、`P3399_LEGACY_TERMINAL=1`、`P3399_CALC_EMPTY_ID=1`、`P3399_R3_EXIT=0` | `docs/evidence/3399/R3-legacy-shape.txt` |
| R4 两个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3399.sh` | `bash scripts/verify-3399.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `P3399_ESLINT_EXIT=0`、`P3399_ESLINT_NO_UNDEF=0`、`P3399_ESLINT_FILES=2` | `docs/evidence/3399/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3399.sh` | `bash scripts/verify-3399.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `P3399_H5_BUILD_EXIT=0` | `docs/evidence/3399/R5-h5-build.txt` |
| R6 冒烟全量回归通过（含本单新增用例与既有 `/payment` 带参、员工阻断用例） | `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`、`scripts/verify-3399.sh` | `bash scripts/verify-3399.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `P3399_SMOKE_EXIT=0`、`P3399_SMOKE_PASSED_FILES_POSITIVE=1`、`P3399_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3399/R6-smoke.txt` |
| R7 `MessageDetail`（共享 jsx）与 weapp 支付页编译不受损：weapp 构建通过、产物无原生 HTML 交互标签、两页 bundle 存在 | `scripts/verify-3399.sh` | `bash scripts/verify-3399.sh r7`（`npm run build:weapp` + wxml 原生标签探针 + 产物存在，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `P3399_WEAPP_BUILD_EXIT=0`、`P3399_WEAPP_NATIVE_TAGS=0`、`P3399_WEAPP_PAGE_BUNDLE=2` | `docs/evidence/3399/R7-weapp-probe.txt` |
| R8 文档口径：`docs/cases/repair-service.md` 旧陈述（「统一使用 `order_id`」）零命中、新口径（`id=<维修单id>`）命中；`docs/cases/h5-weapp-differences.md` §2.1 两条登记行命中（**非 UI 行，`evidence_type: static`**） | `scripts/verify-3399.sh` | `bash scripts/verify-3399.sh r8`（`grep` 计数，仓库内文档） | 修后工作树 | 文档 | `P3399_DOC_OLD_CLAIM_HITS=0`、`P3399_DOC_NEW_CLAIM=1`、`P3399_DOC_PARITY_ROWS=2` | `docs/evidence/3399/R8-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 包装 `fetch` 桩：`/notifications/n-1` → `{code:20000,data:{notification:{id:'n-1',type:'payment_shortfall',action_type:'payment_shortfall',action_data:JSON.stringify({order_id:'7f3c…uuid',order_type:'repair_service',shortfall_amount:1500}),ref_id:'7f3c…uuid',ref_type:'repair',status:'read'},ref:{}}}`；另一条 `payment_shortfall`（无 `order_type`）用于租赁补缴对照；`MemoryRouter` 的 `*` 路由挂 `useLocation` 探针记录跳转 | `render(<MemoryRouter initialEntries={['/message-detail?id=n-1']}><Routes><Route path="/message-detail" element={<MessageDetail/>}/><Route path="*" element={<Probe/>}/></Routes></MemoryRouter>)` + `fireEvent.click(screen.getByText('去补缴'))` | `docs/evidence/3399/R1-nav-param.txt`（文本，vitest stdout 回放） | 见 Assertions R1 | 内联 `NegNav`（逐字复刻修前 `:517` 的 `order_id=` 字符串）点击后 URL 必须含 `order_id=` → `P3399_NAV_RED_PROOF=1` 证明判据非恒真；把 `:518` 的租赁分支也改成 `order_id` → `P3399_NAV_SHORTFALL_RENT_OK=0`；把 H5 分支改回 `order_id` → `P3399_NAV_NO_ORDER_ID=0` 且 `P3399_NAV_ID_OK=0` |
| R2 | 包装 `fetch` 桩：`/pay/calculate` 读请求体，`type==='repair_service'` 且 `id` 为 uuid 时返回 `{code:20000,data:{type:'repair_service',title:'物流费补缴',amount:1500,details:{items:[{label:'物流费补缴',amount:1500}],total:1500},wallet:{promo_points:0,max_gift_amount:0}}}`；内联 `NegDetails` 复刻修前 `renderDetailsBlock`（无 `repair_service` 分支） | `render(<MemoryRouter initialEntries={['/payment?type=repair_service&id=7f3c…uuid']}><Routes><Route path="/payment" element={<Payment/>}/></Routes></MemoryRouter>)`；顾客 token（`customerToken()`） | `docs/evidence/3399/R2-detail-render.txt`（文本） | 见 Assertions R2 | 删除新增分支（回到修前 `renderDetailsBlock`）→ `P3399_DETAIL_TOTAL=0`、`P3399_DETAIL_ITEM=0`；明细块改用 `data.details.items` 之外的字段 → `P3399_DETAIL_ITEM=0`；`NegDetails` 若意外渲染出「合计」→ `P3399_DETAIL_RED_PROOF=0` |
| R3 | 同一桩：`id` 为空/非 uuid → `{code:40002,message:'支付数据不存在，请返回后重新进入'}` | `render(<MemoryRouter initialEntries={['/payment?type=repair_service&order_id=7f3c…uuid']}>…)` | `docs/evidence/3399/R3-legacy-shape.txt`（文本） | 见 Assertions R3 | 若 H5 支付页改回双源（接受 `order_id`）→ `P3399_LEGACY_NO_DETAIL=0`（旧形态又能支付，说明契约未收敛）；若桩不按后端语义拒绝空 id → `P3399_CALC_EMPTY_ID=0` |
| R4 | 修后 fix commit 工作树 + Node 22；`frontend-mobile/src/pages/MessageDetail.jsx`、`frontend-mobile/src/pages/Payment.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3399/R4-eslint.txt`（文本） | 见 Assertions R4 | 漏 import / 未定义变量 → `P3399_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `P3399_ESLINT_FILES` 变 `1` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3399/R5-h5-build.txt`（文本） | 见 Assertions R5 | 构建失败 → `P3399_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量 | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3399/R6-smoke.txt`（文本） | 见 Assertions R6 | 既有用例回归（如 `routes.js` 的 `/payment?type=rent` 被新分支破坏）→ `P3399_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `P3399_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `P3399_SMOKE_FAILED_TOKENS` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + `grep -rlE '<(div\|span\|img\|button\|input\|textarea\|p\|select\|a)\b' dist-weapp --include='*.wxml'`（排除 `base.wxml`）+ 两页 bundle 存在 | `docs/evidence/3399/R7-weapp-probe.txt`（文本） | 见 Assertions R7 | weapp 可达路径引入原生 HTML 交互标签 → `P3399_WEAPP_NATIVE_TAGS` 非 `0`；`dist-weapp/pages-weapp/{message-detail,payment}/index.js` 缺失 → `P3399_WEAPP_PAGE_BUNDLE` 非 `2` |
| R8 | 修后 fix commit 工作树；两份文档 | `grep -c` 计数（旧陈述 / 新口径 / §2.1 新增行） | `docs/evidence/3399/R8-docs.txt`（文本） | 见 Assertions R8 | 只改代码不改文档 → `P3399_DOC_OLD_CLAIM_HITS` 非 `0`、`P3399_DOC_PARITY_ROWS` 变 `0`；改写后仍保留旧句 → 同上 |

### Assertions

- **R1**：`P3399_NAV_TYPE_OK=1`、`P3399_NAV_ID_OK=1`、`P3399_NAV_NO_ORDER_ID=1`、`P3399_NAV_SHORTFALL_RENT_OK=1`、`P3399_NAV_RED_PROOF=1`、`P3399_R1_EXIT=0`。
  - 用户面语义：断言对象是**点击后真实路由到的 URL**（`useLocation().search` 解析后的 `type` / `id` 键值），不是源码字符串。
  - `P3399_NAV_ID_OK`：`type=repair_service` 分支的 `id` 必须等于通知 `action_data.order_id` 的 uuid；`P3399_NAV_NO_ORDER_ID`：该 URL 不得出现 `order_id` 键。
  - `P3399_NAV_SHORTFALL_RENT_OK`：无 `order_type` 的补缴通知（租赁）仍跳 `type=payment_shortfall&id=<uuid>`（防止本单误伤事实 #21 的正确分支）。
  - 可假性：内联 `NegNav` 复刻修前 `order_id=` 字符串，点击后 URL 含 `order_id` → `P3399_NAV_RED_PROOF=1`。
- **R2**：`P3399_DETAIL_TITLE=1`、`P3399_DETAIL_ITEM=1`、`P3399_DETAIL_TOTAL=1`、`P3399_PAY_BUTTON=1`、`P3399_CALC_BODY_ID_OK=1`、`P3399_DETAIL_RED_PROOF=1`、`P3399_R2_EXIT=0`。
  - `screen.getByText('物流费补缴')` 命中（服务端 `title`）；明细行「物流费补缴 / ¥15.00」命中；「合计」命中；`getByRole('button', { name: /微信支付 ¥15\.00/ })` 可点（`formatCents(1500)`）。
  - `P3399_CALC_BODY_ID_OK`：`fetch` 桩收到的 `/pay/calculate` 请求体 `id` 为 uuid、`type==='repair_service'`（不是空串）。
  - 可假性：内联 `NegDetails`（修前 `renderDetailsBlock`，无 `repair_service` 分支）渲染同一 `details` → 无「合计」→ `P3399_DETAIL_RED_PROOF=1`。
- **R3**：`P3399_LEGACY_NO_DETAIL=1`、`P3399_LEGACY_NO_PAY_BUTTON=1`、`P3399_LEGACY_TERMINAL=1`、`P3399_CALC_EMPTY_ID=1`、`P3399_R3_EXIT=0`。
  - `order_id=` 直达：`queryByText('合计')` 为 `null`、无支付按钮（`queryByRole('button', { name: /微信支付|确认支付/ })` 为 `null`）、页面出现终止文案（`支付数据不存在` **或** #3394 落地后的 `支付参数缺失，请从订单详情重新进入`，两者任一即满足 → 与 #3394 先后顺序解耦）。
  - `P3399_CALC_EMPTY_ID`：`/pay/calculate` 请求体 `id` 为空串（证明旧形态确实以空 id 发请求；若 #3394 已落地使该形态零请求，则本 token 记为 `-`（不适用），由 R1 的调用方断言独立兜底——runner 必须显式打印 `-` 并在 `Assertions` 说明，不得静默跳过）。
- **R4**：`P3399_ESLINT_EXIT=0`、`P3399_ESLINT_NO_UNDEF=0`、`P3399_ESLINT_FILES=2`。
- **R5**：`P3399_H5_BUILD_EXIT=0`。
- **R6**：`P3399_SMOKE_EXIT=0`、`P3399_SMOKE_PASSED_FILES_POSITIVE=1`、`P3399_SMOKE_FAILED_TOKENS=0`。
- **R7**：`P3399_WEAPP_BUILD_EXIT=0`、`P3399_WEAPP_NATIVE_TAGS=0`、`P3399_WEAPP_PAGE_BUNDLE=2`。
- **R8**：`P3399_DOC_OLD_CLAIM_HITS=0`、`P3399_DOC_NEW_CLAIM=1`、`P3399_DOC_PARITY_ROWS=2`。
- **provenance**：8 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3399` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3399/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3399/R1-nav-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R2-detail-render.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R3-legacy-shape.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3399/R8-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3399.sh r1` | `docs/evidence/3399/R1-nav-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R1 '` + `@testing-library/react` `render(`/`fireEvent.click` + `useLocation` 探针，断言点击后 URL 的 `type`/`id` 键与租赁对照分支 `P3399_NAV_TYPE_OK=1`、`P3399_NAV_ID_OK=1`、`P3399_NAV_NO_ORDER_ID=1`、`P3399_NAV_SHORTFALL_RENT_OK=1`、`P3399_NAV_RED_PROOF=1`、`P3399_R1_EXIT=0`；末行 `RESULT: PASS` | `P3399_NAV_TYPE_OK=1`、`P3399_NAV_ID_OK=1`、`P3399_NAV_NO_ORDER_ID=1`、`P3399_NAV_SHORTFALL_RENT_OK=1`、`P3399_NAV_RED_PROOF=1`、`P3399_R1_EXIT=0` | H5 分支改回 `order_id=` → `P3399_NAV_ID_OK`/`P3399_NAV_NO_ORDER_ID` 变 `0`；租赁分支被误改 → `P3399_NAV_SHORTFALL_RENT_OK` 变 `0`；负例组件不再产生 `order_id` → `P3399_NAV_RED_PROOF` 变 `0` | dev |
| R2 | `bash scripts/verify-3399.sh r2` | `docs/evidence/3399/R2-detail-render.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R2 '` + `render(` + `screen.getByText`/`getByRole('button')` DOM 断言 `P3399_DETAIL_TITLE=1`、`P3399_DETAIL_ITEM=1`、`P3399_DETAIL_TOTAL=1`、`P3399_PAY_BUTTON=1`、`P3399_CALC_BODY_ID_OK=1`、`P3399_DETAIL_RED_PROOF=1`、`P3399_R2_EXIT=0`；末行 `RESULT: PASS` | `P3399_DETAIL_TITLE=1`、`P3399_DETAIL_ITEM=1`、`P3399_DETAIL_TOTAL=1`、`P3399_PAY_BUTTON=1`、`P3399_CALC_BODY_ID_OK=1`、`P3399_DETAIL_RED_PROOF=1`、`P3399_R2_EXIT=0` | 删除 `repair_service` 分支 → `P3399_DETAIL_ITEM`/`P3399_DETAIL_TOTAL` 变 `0`；请求体改用 `order_id` 字段 → `P3399_CALC_BODY_ID_OK` 变 `0`；负例组件意外渲染「合计」→ `P3399_DETAIL_RED_PROOF` 变 `0` | dev |
| R3 | `bash scripts/verify-3399.sh r3` | `docs/evidence/3399/R3-legacy-shape.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R3 '` + `render(` 断言旧形态无明细/无支付按钮/有终止文案 `P3399_LEGACY_NO_DETAIL=1`、`P3399_LEGACY_NO_PAY_BUTTON=1`、`P3399_LEGACY_TERMINAL=1`、`P3399_CALC_EMPTY_ID`（`1` 或 `-` 不适用）、`P3399_R3_EXIT=0`；末行 `RESULT: PASS` | `P3399_LEGACY_NO_DETAIL=1`、`P3399_LEGACY_NO_PAY_BUTTON=1`、`P3399_LEGACY_TERMINAL=1`、`P3399_CALC_EMPTY_ID=1`、`P3399_R3_EXIT=0`（#3394 先落地时该 token 允许 `-`，见 Assertions） | H5 支付页改回双源（接受 `order_id`）→ `P3399_LEGACY_NO_DETAIL`/`P3399_LEGACY_NO_PAY_BUTTON` 变 `0`；桩不拒绝空 id → `P3399_CALC_EMPTY_ID` 变 `0` | dev |
| R4 | `bash scripts/verify-3399.sh r4` | `docs/evidence/3399/R4-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `P3399_ESLINT_EXIT=0`、`P3399_ESLINT_NO_UNDEF=0`、`P3399_ESLINT_FILES=2`；末行 `RESULT: PASS` | `P3399_ESLINT_EXIT=0`、`P3399_ESLINT_NO_UNDEF=0`、`P3399_ESLINT_FILES=2` | 漏 import → `P3399_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `P3399_ESLINT_FILES` 变 `1` | dev |
| R5 | `bash scripts/verify-3399.sh r5` | `docs/evidence/3399/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `P3399_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `P3399_H5_BUILD_EXIT=0` | 构建失败 → `P3399_H5_BUILD_EXIT` 非 `0` | dev |
| R6 | `bash scripts/verify-3399.sh r6` | `docs/evidence/3399/R6-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数与失败计数 `P3399_SMOKE_EXIT=0`、`P3399_SMOKE_PASSED_FILES_POSITIVE=1`、`P3399_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `P3399_SMOKE_EXIT=0`、`P3399_SMOKE_PASSED_FILES_POSITIVE=1`、`P3399_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `P3399_SMOKE_EXIT` 非 `0`；新用例未收录 → `P3399_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `P3399_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R7 | `bash scripts/verify-3399.sh r7` | `docs/evidence/3399/R7-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 两页 bundle 存在 `P3399_WEAPP_BUILD_EXIT=0`、`P3399_WEAPP_NATIVE_TAGS=0`、`P3399_WEAPP_PAGE_BUNDLE=2`；末行 `RESULT: PASS` | `P3399_WEAPP_BUILD_EXIT=0`、`P3399_WEAPP_NATIVE_TAGS=0`、`P3399_WEAPP_PAGE_BUNDLE=2` | 引入原生 `div/img/button` → `P3399_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `P3399_WEAPP_PAGE_BUNDLE` 非 `2` | dev |
| R8 | `bash scripts/verify-3399.sh r8` | `docs/evidence/3399/R8-docs.txt` | exit 0；首行 provenance；文档 `grep -c` 计数 `P3399_DOC_OLD_CLAIM_HITS=0`、`P3399_DOC_NEW_CLAIM=1`、`P3399_DOC_PARITY_ROWS=2`；末行 `RESULT: PASS` | `P3399_DOC_OLD_CLAIM_HITS=0`、`P3399_DOC_NEW_CLAIM=1`、`P3399_DOC_PARITY_ROWS=2` | 只改代码不改文档 → `P3399_DOC_OLD_CLAIM_HITS` 非 `0`；漏登 §2.1 → `P3399_DOC_PARITY_ROWS` 变 `0` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `fireEvent.click` + `MemoryRouter` 真实路由，断言点击后 URL 查询键，含修前形态负例组件 |
| R2 | render | 同上，`render(` + `screen.getByText`/`getByRole` 断言明细与支付按钮，含修前形态负例组件 |
| R3 | render | 同上，负向判据（旧形态不可支付），兼容 #3394 终止文案 |
| R4 | build | 改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R7 | build | weapp 构建 + wxml 探针 + 页面产物存在 |
| R8 | static | 仓库内文档内容核对（**非 UI 行**：无页面/控件断言，故不适用 render 判据） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build` |
| 路由表 | `frontend-mobile/src/App-H5.jsx:293-294`（`/messages/:id`、`/message-detail`）、`:296`（`/payment`）、`:313`（`/repair-service-detail`） | 四条 canonical 路由均注册；本单不改路由文件 |
| 缺陷行 | `frontend-mobile/src/pages/MessageDetail.jsx:512-518` | H5 分支 `order_id=`；weapp 分支同（零改动） |
| 支付页读取 | `frontend-mobile/src/pages/Payment.jsx:25-26/140/178/537` | 只读 `id`；`!data` 终止态；明细块调用点；`renderDetailsBlock` 无 `repair_service` 分支 |
| 目标参照实现 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:31-32/48-54/59-62/825-838` | 双源键读取 + `repair_service` items/合计 分支（H5 镜像它的语义，不复制 weapp DOM） |
| 后端契约 | `backend/handlers/payment_calculate.go:52-58/80-82/193-230`、`backend/handlers/repair_service.go:1774-1790` | uuid 前置校验、`repair_service` 装载、补缴通知 `action_data` 语义（`order_id`=维修单 UUID） |
| API/用例文档 | `docs/spec/api/api.md:4916`、`docs/cases/repair-service.md:111` | `id` 是请求字段权威；`repair-service.md:111` 的 URL 键陈述与代码冲突 → 本单纠正（D4） |
| H5↔weapp 差异权威清单 | `docs/cases/h5-weapp-differences.md` §1/§2.1/§3 | 判据：两端行为等价 → §3 步骤 2 补登 §2.1；不等价 → 真分歧并建收敛 Issue |
| 测试档位 | `frontend-mobile/vitest.config.js:14-21`、`scripts/page-smoke/{setup,mock-platform,harness}.js(x)` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 为 `vi.fn`；`platform/browser.js:74-86` 的 `request` 走 `fetch`（桩可拦截 `api.*`） |
| 既有测试面 | `scripts/page-smoke/routes.js:32-38`、`smoke.test.jsx:47-95`、`staff-order-gate-2964.test.jsx:75` | `/payment` 有带参/员工阻断用例（R6 回归）；`repair_service` 零用例（事实 #16/#22） |
| 接口注册 | `bash scripts/api-endpoint-check.sh --extract` | 本单涉及的 `GET /api/notifications/:id`、`POST /api/pay/calculate` 均命中；**本单不改请求字段与方法**（仅改前端 URL 查询键，不触 API 契约） |

**差异核对与损坏输入拒绝**

- Issue 正文行号与 `origin/develop` 实测一致（`MessageDetail.jsx:516-518`、`Payment.jsx:25-26`）；Issue 正文引用的 `payment_calculate.go:52-58` 亦一致。
- Issue 正文的「二选一」由本单 **D1** 裁定为 A（跳转方对齐 `id`）；若审计要求改判 B（H5 双源）→ 回 Architect 重排 D1/D3 与 R3 判据（容忍后 R3 的负例不再成立）。
- Issue 正文建议的验收「负例：恢复 `order_id=` 形态 → 支付页落终止态」被**保留为 R3**，但终止文案同时接受 #3394 落地后的 `支付参数缺失…`（事实 #14），不写死单一句子。
- 夹具必须让三类稳定文本唯一可辨：`物流费补缴`（明细标题）/`合计`（明细末行）/`支付确认`（页头标题），且请求断言按 `/pay/calculate` 的请求体字段，不接受「源码里出现某字符串」这类代理证据。
- 若实现时发现 `MessageDetail.jsx` / `Payment.jsx` 已被并发改动（#3394/#3400 或 #3297 类），以本计划 D2/D3 的**分支语义与键名**为准 rebase，不改判据。

**工具预检（light 边界）**

- 本轮只读：`gh issue view`、`git grep/log/show/fetch`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash scripts/contract-tokens.sh`（本地草稿自检）、`bash ~/.config/opencode/scripts/plan-lint.sh`（本地草稿自检）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R3 只证明分支/请求/DOM 文本语义，不证明视觉位置；真机（微信内打开 H5 / 小程序）不在本单（D7）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 口径 = A：跳转方对齐 `id`；H5 支付页**不**接 `order_id` | Architect | `id` 是后端唯一请求字段（事实 #6/#12），且 4/5 调用点已用 `id`（事实 #10）；weapp 兼容层保留别名不改变用户可见行为 | 若审计要求改 B（H5 双源）→ 回 Architect：D3 增加键兼容、R3 负例失效需重写判据，且需同步 `h5-weapp-differences` §2.1 判定 |
| **D2** `MessageDetail` 只改 H5 分支（1 个查询键），weapp 分支逐字不变 | Architect | weapp 兼容层已接受两键（事实 #3），改它属无收益变更；`Out of Scope` 已声明不改 weapp 参数形态 | 若要求两端统一为 `id` → 回 Architect（需 weapp 参数注入夹具，现有 `taro-stub` 无法覆盖 `useLoad` 形态） |
| **D3** `Payment.renderDetailsBlock` 新增 `repair_service` 分支（items + 合计），**不改**取数/终止态/成功跳转 | Architect | 该分支只做渲染；`data.type` 由后端回填 `repair_service`（事实 #7）；H5 已有 4 个入口到达该 type（事实 #10），明细空白是既有缺口 | 若要求一起改「成功跳转/页头标题」→ 回 Architect（属 D6 的 follow-up 面，见下） |
| **D4** 两处文档：`repair-service.md:111` 纠正为 `id` 口径、`h5-weapp-differences.md` §2.1 补 2 行 | Architect | 文档是缺陷的成因之一（旧句与代码冲突），且差异清单有「先改本文件」的强制要求 | 若审计认为文档改动应另立 Issue → 回 Architect（本单会失去「防复发」维度，R8 需删除） |
| **D5** 本单**不**做「缺参不发请求 / 缺参终止态」 | Architect | 由 **#3394**（`accepted`）承接；本单只让该路径从「空 id 请求 + 支付数据不存在」变为「正常载入」 | 若审计要求并入 → 回 Architect（与 #3394 同文件冲突，且超出本单合同） |
| **D6** 本单**不**做 H5 补缴支付成功后的落地页收敛（H5 → 通用 `/success`「付款完成！感谢您的租赁」；weapp → 维修单详情 `#2115`） | Architect | 该差异是**独立的入口收敛**（不是本缺陷的成因），且需要「付成功后的跳转」夹具（H5 走 `doPay`/二维码轮询路径），证据成本高；按 deferral-must-land 当日立项为 **#3405**（`status:todo`，含入口/证据/验收要求） | 若审计要求并入 → 回 Architect 扩矩阵 R2/R3（并同步 `h5-weapp-differences.md` 判定） |
| **D7** weapp 仅做构建 + 产物探针，不做真机 | Architect | `MessageDetail.jsx` 是共享 jsx（weapp 分支零改动），`Payment.jsx` 是 H5 独立实现；本单分支无平台 API | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D8** 不改 weapp 支付页、不改后端、不改路由表 | Architect | `pages-weapp/payment/Payment.jsx` 已具备双源 + 明细分支（事实 #3/#8）；后端契约不变（事实 #6/#12） | 若审计要求两端对称改 → 回 Architect |
| **D9** 文档改动**不触发** `## Core Update`（`docs/cases/*` 不在 `AGENTS.md ## Core Documents` 列表内） | Architect | `## Core Documents` 仅含 `README.md`/`AGENTS.md`/`docs/spec/features.md`/`docs/spec/api/api.md`/`docs/spec/ui/ui.md`/`docs/topics/**`/`docs/cases/h5-weapp-differences.md`；本单对 H5 差异清单只做 §3 步骤 2 的**等价行为登记**，不改规格；`docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` **零 diff**（`id` 口径已由 api.md:4916 定义，无需新增 UI 口径） | 若 Owner 认定需写进 `ui.md` → 回 Architect（Issue 正文需先补 `## Core Update` 章节） |
| **D10** 语义权威 = `target_semantics`（URL 键统一 `id`；H5 必须渲染 `repair_service` 明细） | Architect | `docs/cases/repair-service.md:111` 旧句作为 `historical_baseline` 被纠正；`## Bug Reflection Matrix` 的 semantics authority 行已声明 | 若审计按历史基线评 → 回 Architect（会让「H5 明细空白 + 补缴不可支付」被当成既有行为放过） |
| **D11** 证据 8 行全部由 `scripts/verify-3399.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3399` | 缺行/改名 → plan-lint / P12 判红 |
| **D12** 不改验收工具/规则 | Architect | 本单只改产品代码 + 新增用例/runner；`scripts/tests/**`、`verify-lib.sh`、`contract-tokens.sh`、`plan-lint`、`pre-ready-check` 零 diff | 任何工具改动 → REJECT |
| **D13** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |

## 既有断言翻转清单（语义变更强制）

| 既有断言 | 旧期望 | 新期望 | 理由 |
|----------|--------|--------|------|
| （无） | — | — | 本单**零翻转**：page-smoke 中不存在 `type=repair_service` 相关断言（事实 #16/#22），也不存在「H5 支付页对 `repair_service` 渲染空白」断言（该形态从未被测试覆盖）；既有 `/payment` 用例均为 `type=rent` 带参形态（`routes.js:32-38`、`smoke.test.jsx:47-95`、`staff-order-gate-2964.test.jsx:75`），语义不变，由 R6 全量冒烟兜底。「旧行为不再发生」的负例判据由 **R3**（旧 `order_id` 形态不可支付）+ R1/R2 的负例组件承担 |

## Out of Scope

- **缺参终止态 / 缺参不发请求**：`/payment` 的 `missingParams` 与 `/repair-quote` 终止态归 **#3394**（`accepted`，D5）。
- **H5 会员费 `membership` 装载分支**：归 **#3400**（`accepted`）。
- **H5 补缴支付成功后的落地页收敛**（H5 → 通用 `/success`；weapp → 维修单详情 `#2115`）：归当日立项的 **#3405**（D6），本单**不改** `afterPaySuccess`。**不得**把该缺陷静默留作「已知问题」。
- **其他缺参/空 id 形态**：`/receive`、`/content` 归 #3391；`/return`、`/staff/receive`、`/return-settlement` 归 #3392；`/instrument` 归 #3395。
- **路径参数形态兼容层**（`/payment/:id` 重定向）：归 #3390。
- **不改后端**：`backend/**` 零 diff，不改 `POST /api/pay/calculate` / `POST /api/pay/prepay` 契约、不改 uuid 前置校验（#2110）、不改 DB/迁移。
- **不改 weapp 支付页与 weapp 参数形态**（`pages-weapp/payment/Payment.jsx` 零 diff；`MessageDetail` 的 weapp 分支零 diff）。
- **不改路由表**（`App-H5.jsx`、`app.config.ts`）、不新增页面/路由/依赖（`package.json` 零改动）。
- **不改交互控件与文案**：不新增按钮/输入框；页头标题保持 `支付确认`（与 weapp `navigationBarTitleText` 一致，事实 #19）；不新增 i18n 字符串（`合计` / `物流费补缴` 均已在用）。
- **不改 `docs/spec/ui/ui.md` / `docs/spec/api/api.md`**（D9）。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 两页 bundle 存在（D7）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh` 零 diff（D12）。

## Files（变更文件清单）

- `frontend-mobile/src/pages/MessageDetail.jsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/shortfall-payment-param-3399.test.jsx`
- `docs/cases/repair-service.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3399.sh`
- `docs/evidence/3399/plan.md`
- `docs/evidence/3399/evidence.json`
- `docs/evidence/3399/pre-ready-3399.json`
- `docs/evidence/3399/R1-nav-param.txt`
- `docs/evidence/3399/R2-detail-render.txt`
- `docs/evidence/3399/R3-legacy-shape.txt`
- `docs/evidence/3399/R4-eslint.txt`
- `docs/evidence/3399/R5-h5-build.txt`
- `docs/evidence/3399/R6-smoke.txt`
- `docs/evidence/3399/R7-weapp-probe.txt`
- `docs/evidence/3399/R8-docs.txt`

### Workload

- Size: S
- Basis: 2 个产品源文件（`MessageDetail.jsx` 1 行 URL 键 + 注释；`Payment.jsx` 1 个渲染分支）+ 1 个新增 jsdom 用例文件 + 1 个证据 runner + 2 个文档口径行；8 条证据行（3 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建 + 产物探针、1 文档静态）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无


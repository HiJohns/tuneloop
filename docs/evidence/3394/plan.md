## Accepted Plan (Rev 1)

Issue: #3394 — [Bug] H5 /payment 与 /repair-quote 缺参直达永久停在加载中（#3391 同类剩余面）
Checks-Index: v1

Tags: bug, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,frontend" --files "frontend-mobile/src/pages/Payment.jsx,frontend-mobile/src/pages/RepairQuote.jsx,frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx,scripts/verify-3394.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile`：标签不在 `prompts/checks/index.tsv`，按 **D11** 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增/不修改任何控件**，只补「无数据可渲染」的终止文案；控件可达性由 R3 带参回归的 `render(` 断言承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：两页 effect 的「缺参不取数」是**有意短路**，本单把「不取数」的后果显式化为终止态，不新增吞错分支，既有 `catch` 零改动）、
>   `SKIP:CHECK_NOT_SELECTED reachability.md`（内联：可达入口 = canonical 路由 `App-H5.jsx:296/321`，由浏览器直接命中，无上游数据前置，见「可达性」与 D1）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 API 契约、不改模型）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由渲染断言与请求 URL 计数直接判定）。
> - `frontend-diag` 已执行：Issue 描述的是**缺参终止态缺失**（不是 JS 运行时错误），无需 Console 截图/后端日志取证；判据由「渲染文本 + 请求 URL」直接判定（见 `## Bug Reflection Matrix` 的 trigger / root cause）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `npm run build:weapp` / `vitest` / `go build` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 事实口径与现状核对（只读，`origin/develop` @ `124837a3`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 生产入口是 **Vite + `App-H5.jsx` 路由表**（不是 Taro H5） | `frontend-mobile/src/main.jsx:3`（`import App from './App-H5.jsx'`）；`frontend-mobile/package.json`（`build` = `vite build`） |
| 2 | 两条 canonical 路由**已注册**（路径参数形态另有 #3390 负责） | `frontend-mobile/src/App-H5.jsx:296`（`/payment`）、`:321`（`/repair-quote`），均包 `ProtectedRoute` |
| 3 | `/payment` 组件缺 `type` 时**不取数**且 `loading` 恒 `true` → 永久 spinner | `frontend-mobile/src/pages/Payment.jsx:25-26`（`searchParams.get('type')` / `get('id')`）、`:29`（`useState(true)`）、`:49`（`if (!pType) return`）、`:110-113`（loading 分支 `t("加载中...")`）、`:115`（`if (!data)` 终止态只在 loading 之后） |
| 4 | `/repair-quote` 组件缺 `request_id` 时**不取数**且 `loading` 恒 `true` → 永久 spinner；终止文案**已存在** | `frontend-mobile/src/pages/RepairQuote.jsx:12`（`get('request_id')`）、`:31`（`useState(true)`）、`:35`（`if (!requestId) return`）、`:54`（`useEffect(fetchData... )`）、`:62`（loading 分支「加载中...」）、`:63`（`if (!request)` → `维修工单不存在`） |
| 5 | weapp 支付页**已有**缺参终止分支，且文案已入字典 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:100-104`（`!pType` → 800ms 后 `setParamsReady(true)`）、`:175-182`（`!pType && paramsReady` → `t("支付参数缺失，请从订单详情重新进入")`）；`frontend-mobile/src/i18n/locales/zh-CN.json:139` |
| 6 | weapp 支付页 `useLoad` 同时接受 `id`/`order_id`；H5 支付页只读 `id` | `pages-weapp/payment/Payment.jsx:48-54`（`id: options.id \|\| options.order_id \|\| ''`）；`pages/Payment.jsx:26` |
| 7 | `type=membership` 是**唯一无需 `id`** 的支付入口（注册页只带 `amount`） | `frontend-mobile/src/pages/Register.jsx:160-162`（`navigate(\`/payment?type=membership&amount=${fee}\`)`）；其余 20 处 `/payment?type=` 入口均带 `id`（`git grep -n "payment?type=" -- frontend-mobile/src`） |
| 8 | 后端 `/pay/calculate` 对**订单类 type** 前置 uuid 校验（空 id 即 `40002`），`membership`/`appeal` 不在该校验集合 | `backend/handlers/payment_calculate.go:51-58`（`switch req.Type` 的 uuid 集合：`rent,repair_service,repair,requote,damage,refund,deposit-refund,renewal,payment_shortfall`） |
| 9 | `/payment` 已有既有渲染用例（**带参**主链路），H5 与 weapp 各一条 + 员工阻断两条 + 信用闸门一条 | `frontend-mobile/scripts/page-smoke/routes.js:32-38`（H5 `/payment` customer）、`:60-65`（H5 员工阻断）、`:118-124`（weapp payment customer）、`:66-72`（weapp 员工阻断）；`smoke.test.jsx:47-95`（信用闸门）；`staff-order-gate-2964.test.jsx:75` |
| 10 | `/repair-quote` **零既有用例** → 无既有断言需翻转 | `grep -rln "RepairQuote" frontend-mobile/scripts/page-smoke/` → 0 命中 |
| 11 | 两页终止态写法已有同构先例（居中一行 `text-zinc-400`） | `pages/Payment.jsx:140`（`t("支付数据不存在")`）、`pages/RepairQuote.jsx:63`（`维修工单不存在`）、`Checkout.jsx:466`、`OrderDetail.jsx:382` |
| 12 | `t()` 缺字典项时**恒等回退**原串 → 复用既有串零行为风险 | `frontend-mobile/src/i18n/index.js:17`（`dict[key] !== undefined ? dict[key] : key`） |
| 13 | `Payment` 的 `isStaff` 阻断视图在 `loading` 之前（#2964），本单必须保持该顺序 | `pages/Payment.jsx:43-45`（`isStaffRole()`）、`:102-109`（`payment-staff-blocked`） |
| 14 | 两个改动源文件均被 ESLint `no-undef: error` 覆盖；`*.test.jsx` 在 ignores 内 | `frontend-mobile/eslint.config.mjs:73`（`files`）、`:84`（`no-undef`）、`:70`（ignores 含 `**/*.test.jsx`） |
| 15 | 构建/测试必须 Node 22（Taro v4 不兼容 Node 24）；`smoke` = `vitest run --config vitest.config.js` | `frontend-mobile/package.json`（`smoke`/`build`/`build:weapp`）；`frontend-mobile/vitest.config.js:14-21`（include `scripts/page-smoke/**/*.test.jsx`）；`scripts/verify-3227.sh:76-81` 的 `NODE22_BIN` 先例 |
| 16 | weapp 薄壳：`/pages-weapp/payment` 是**独立实现**（不是共享 jsx），`/pages-weapp/repair-quote` 是**共享 jsx 薄壳** | `pages-weapp/payment/index.tsx:1-6`（`import Payment from './Payment'`）；`pages-weapp/payment/Payment.jsx`（独立文件，本单零 diff）；`pages-weapp/repair-quote/index.tsx:2`（`import RepairQuote from '../../pages/RepairQuote'`） |
| 17 | 本单涉及的读接口均已注册 | `bash scripts/api-endpoint-check.sh --extract`：`POST /api/pay/calculate`、`POST /api/pay/prepay`、`GET /api/repair-requests/:id`、`GET /api/repair-requests/:id/quotes`、`GET /api/orders/:id/credit-status`、`GET /api/user/settlements/:id/calculate` 全部命中；本单**不改请求参数** |
| 18 | 既有测试中**没有**「缺参 → 永久 spinner」断言（零翻转） | `grep -rn "加载中" frontend-mobile/scripts/page-smoke/*.test.jsx` → 仅 `credit-assessment-deadline-3072.test.jsx:75`、`credit-assessment-zero-deposit-2980.test.jsx:71`（断言 spinner **消失**，与本单无关）；`grep -rn "payment?type=" .../*.test.jsx` → 均为**带参**入口 |
| 19 | Issue 正文行号（`Payment.jsx:49`、`:110`；`RepairQuote.jsx:35`、`:50`、`:62`）与 `origin/develop` 实测一致或仅 1 行漂移（`:50` 实为 `:51` 附近的 `setLoading(false)`），**控制流与缺陷形态不变** | 事实 #3/#4 的行号 |
| 20 | 兄弟票 **#3391 / #3392 / #3389 / #3390 / #3395 目前均为 `status:accepted`（未实现）** → 本单不得依赖它们的产物或文件名 | `gh issue view 3391/3392/3389/3390/3395 --json labels`（均为 `status:accepted`） |

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 浏览器直接打开 `/payment`（手输/外链/分享链接被截断） | 无 `type` | 永久「加载中...」，**0 个请求** | 终止态「支付参数缺失，请从订单详情重新进入」，**0 个请求** |
| `/payment?type=rent`（`type` 在、`id` 丢） | 非 `membership` 缺 `id` | 永久「加载中...」（`:49` 只挡 `!pType`；`:66-70` 以空 id 请求 `/pay/calculate` 后 `40002` → `data` 空 → 落 `支付数据不存在`）→ 实际为「先空 id 请求，再落错误文案」 | 终止态，**0 个请求** |
| `/payment?type=appeal`（缺 `id`） | `appeal` 缺 `id` | 以空 id 请求 `/user/settlements//calculate` 后落错误文案 | 终止态，**0 个请求** |
| `/repair-quote`（无 `request_id`） | 无 `request_id` | 永久「加载中...」，**0 个请求** | 终止态「维修工单不存在」，**0 个请求** |

- 上游前置条件：**无**。两条 canonical 路由由 React Router 直接匹配（`App-H5.jsx:296/321`），不依赖登录态以外的数据，也不需要后端配合 → 不存在「新逻辑不可达」风险。
- `type=membership`（无 `id`）**不是**缺参形态（事实 #7）：注册页只带 `amount`，修后必须仍走 `/pay/calculate`（R3 的反向判据），否则会把注册漏斗最后一跳改成终止态。

## 变更设计（实现前锁定）

### D1 方向：两页各补一条「缺参终止态」，判定量 = 归一化后的 `type`/`id`/`request_id`

- `Payment` 的 `if (!pType) return`（`:49`）与 `RepairQuote` 的 `if (!requestId) return`（`:35`）是**正确的**（缺参不发请求，事实 #3/#4/#8）；缺的只是「不取数之后渲染什么」→ 只补终止态，不新增页面、不改路由、不改取数逻辑。
- `Payment` 的必填判定按后端口径（事实 #8）扩展为 **`type` 必填，且除 `membership` 外 `id` 必填**：`appeal` 会读 `${pId}`（`:54`）同样需要 `id`；`membership` 由 `Register.jsx:162` 无 `id` 进入，属合法形态。

### D2 `/payment`（`pages/Payment.jsx`）实现

在 `:45` 之后派生缺参量，并在 loading 早退（`:110`）**之前**、`isStaff` 阻断（`:102`）**之后**加终止分支（保持 #2964 的员工阻断优先级，事实 #13）：

```jsx
  // #3394：缺参直达（手输/外链/截断分享）不得永久停留在「加载中...」。
  // type 必填；除 membership（Register.jsx:162 只带 amount）外 id 必填（后端 uuid 前置校验，payment_calculate.go:51-58）。
  const missingParams = !pType || (pType !== 'membership' && !pId)

  useEffect(() => {
    if (isStaff) return
    if (missingParams) return   // 原 `if (!pType) return` 的等价扩展：缺参不发请求
```

```jsx
  if (missingParams) {
    return <div data-testid="payment-missing-params" className="h-screen flex items-center justify-center">
      <span className="text-zinc-400">{t("支付参数缺失，请从订单详情重新进入")}</span>
    </div>
  }
```

- 文案复用 **weapp 支付页既有串**（`pages-weapp/payment/Payment.jsx:179` + 字典 `zh-CN.json:139`）→ 两端缺 `type` 形态**文案与语义一致**，**不新增 i18n key、不改 `docs/spec/ui/ui.md`**（D8）。
- 视觉沿用本页既有终止态（`text-zinc-400` 居中，`:140` 同构），不新增控件、不新增依赖。
- effect 依赖数组仍为 `[pType, pId]`（`missingParams` 由其同步派生），不影响既有行为。

### D3 `/repair-quote`（`pages/RepairQuote.jsx`）实现

在 `:62` 的 loading 早退**之前**加缺参早退（`requestId` 由 `:12` 同步派生，首帧可判定）：

```jsx
  // #3394：缺 request_id 直达（手输/外链/截断分享）不得永久停留在「加载中...」。
  if (!requestId) return <View className="h-screen flex items-center justify-center"><Text className="text-zinc-400">维修工单不存在</Text></View>
```

- 文案复用本文件 `:63` 已存在的「维修工单不存在」（与「工单取不到」同语义）→ 不新增字符串。
- 该文件是**跨端共享 jsx**（事实 #16）：weapp `/pages-weapp/repair-quote` 同享此修复（同一份代码），无需改 weapp 文件。

### D4 同批扫描结论（Issue 「修复方向」第 3 条必须回答）

| 扫描项 | 结论 | 处置 |
|--------|------|------|
| `Payment` 的 `type` 与 `id` 是否应同时必填 | **不是**：`id` 除 `membership` 外必填（事实 #7/#8；`appeal` 也读 `pId`） | 本单实现（D2），并加 R3 反向判据防误伤 |
| `/repair-quote` 是否属「其它页面的上游入口保护缺失」 | **不是**：唯一入口 `RepairRequestDetail.jsx:123/575` 恒带 `request_id`，无缺参跳转 | 本单不做上游改造（记录为事实，见 `## Input Truth` 事实 #7 同级证据） |
| `Payment` 缺 `id` 时是否还有其它调用方受影响 | **有 1 处既有缺陷**：`MessageDetail.jsx:517` H5 分支用 `order_id` 传参（支付页只读 `id`）→ 已立 **#3399**（不改本单范围） | 本单只让该路径从「空 id 请求 + 支付数据不存在」前置为「支付参数缺失」，根因由 #3399 修 |
| `type=membership` 在 H5 能否支付 | **不能**：H5 支付页无 `membership` 装载分支，`/pay/calculate` 对该 type 返回 `40002` → 已立 **#3400**（真分歧，需产品口径） | 本单不扩面（D10），`membership` 仅作为「`id` 非必填」的豁免形态保留 |

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 直接打开 `/payment`（无 `type`）或 `/repair-quote`（无 `request_id`）后，页面**永久停在「加载中...」**；`/payment?type=rent`（缺 `id`）则先发一次空 id 请求再落错误文案 |
| trigger | 浏览器命中 `App-H5.jsx:296`（`/payment`）或 `:321`（`/repair-quote`）；组件从 query 取参得空串 → `Payment.jsx:49` 的 `if (!pType) return` / `RepairQuote.jsx:35` 的 `if (!requestId) return` 短路 → `loading` 保持初值 `true`（`:29` / `:31`）→ `if (loading)`（`:110` / `:62`）渲染 spinner |
| root cause | 两页把「首屏取数」写成「有参才取数，无参直接 return」，但 `loading` 初值为 `true` 且**没有「参数缺失」终止态** → 缺参形态与「加载中」不可区分；终止态只覆盖「取数失败/对象为空」（`Payment.jsx:115` 的 `!data`、`RepairQuote.jsx:63` 的 `!request`），未覆盖「参数缺失」。`Payment` 还缺 `id` 维度的判定（只挡了 `!pType`） |
| test blind spot | `routes.js` 的 `/payment` 用例与 `smoke.test.jsx` 的信用闸门用例均为**带参**入口；`/repair-quote` **零用例**（事实 #10）；应用内 20 处 `/payment?type=` 入口都带 `id`，常规点击不触发；构建通过 + Console 无报错 → 永久 spinner 不进任何断言 |
| same-class paths | 同族 canonical 路由中，「永久 spinner」类：本单 `/payment`、`/repair-quote`；`/receive`、`/content` 归 #3391（`accepted`，未实现）；「空 id 请求/空表单/空收据」类：`/return`、`/staff/receive`、`/return-settlement` 归 #3392，`/instrument` 归 #3395；路径参数形态 7 条归 #3390、`/staff/instrument/:id` 归 #3389 |
| fix layer | 仅两个页面组件的**渲染分支 + 一处取数前置**（`Payment` 的 `missingParams`）；路由层、后端、DB、weapp 独立实现（`pages-weapp/payment/Payment.jsx`）全部零改动 |
| red-green | 红：同文件内联复刻修前形态（`useState(true)` + 无终止分支）在 `/payment`、`/repair-quote` 缺参下必然出现「加载中...」（`R1_NAIVE_SPINNER_RED=1` / `R2_NAIVE_SPINNER_RED=1`）；修后同入口无「加载中...」、出现终止文案、业务请求数为 0（`R1_NO_SPINNER=1` / `R1_ZERO_BUSINESS_REQUESTS=1`） |
| prevention | 两页各新增 jsdom 渲染回归（缺参终态 + 零请求 + 带参回归 + `membership` 豁免反向判据），并断言 canonical 路由仍指向组件本体；负例组件保证「无终止分支 → 必然转圈」判据恒可证伪；既有 `/payment` 带参用例由 R6 全量冒烟兜底 |
| blast radius | 空参语义只在两页各一处改变（转圈 → 终止文案；空 id 请求 → 零请求）；有参主链路（租金/押金/定损/退款/补缴/申诉支付、优惠码、乐币抵扣、扫码支付、维修报价支付按钮）零改动；weapp `repair-quote` 同享同一修复，weapp `payment` 独立实现零 diff |
| semantics authority | 本单为 `target_semantics`（目标口径 = 缺参必须终止态且零请求；`membership` 例外保留） |
| observability | 前端无既有埋点通道，本单不新增日志/埋点；判定靠渲染断言与请求计数，不靠运行时观测 → 记录为已知边界 |
| rollback | 两个单文件小 hunk（`Payment` 一处派生 + 一处早退 + effect 前置；`RepairQuote` 一处早退），无 schema/接口依赖 → revert 即回原行为 |
| follow-ups | #3399（`MessageDetail.jsx:517` H5 补缴跳转用 `order_id`）；#3400（H5 会员费 `membership` 装载分支缺失）；#3391/#3392/#3395/#3390 为同族其它形态（各自独立，本单不依赖其产物） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `/payment` 缺参（无 `type`、`?type=`、`?type=rent` 无 `id`、`?type=rent&id=`、`?type=appeal` 无 `id`）不再永久加载：无「加载中...」、出现「支付参数缺失，请从订单详情重新进入」、业务请求 0 次；修前形态负例仍转圈 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx` | `bash scripts/verify-3394.sh r1`（内部 `vitest run -t '^R1 '` 单文件 + `@testing-library/react` `render(` jsdom 渲染，`MemoryRouter` 五入口 + 负例组件） | 修后工作树；fetch 桩由 `setup.js` 安装；顾客 token（`customerToken()`） | H5（jsdom 渲染同一 H5 组件） | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_APPEAL_NO_ID_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0` | `docs/evidence/3394/R1-payment-missing-param.txt` |
| R2 `/repair-quote` 缺参（无 `request_id`、`?request_id=`）不再永久加载：无「加载中...」、出现「维修工单不存在」、`/repair-requests/` 请求 0 次；修前形态负例仍转圈 | `frontend-mobile/src/pages/RepairQuote.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx` | `bash scripts/verify-3394.sh r2`（内部 `vitest run -t '^R2 '` + `render(` jsdom 渲染，两入口 + 负例组件） | 修后工作树；fetch 桩由 `setup.js` 安装 | H5（jsdom） | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_REPAIR_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | `docs/evidence/3394/R2-repair-quote-missing-param.txt` |
| R3 带参主链路零回归 + `membership`（无 `id`）不被误判为缺参 + canonical 接线不变：`/payment?type=rent&id=order-1` 渲染支付确认；`/payment?type=membership&amount=99` 不落终止态且请求 `/pay/calculate`；`/repair-quote?request_id=req-1` 渲染费用明细与确认支付；`discoverH5Routes()` 中 `/payment` → `Payment`、`/repair-quote` → `RepairQuote` | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages/RepairQuote.jsx`、`frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx` | `bash scripts/verify-3394.sh r3`（内部 `vitest run -t '^R3 '` + `render(` jsdom 渲染 + `discoverH5Routes()` 接线断言） | 修后工作树；fetch 桩返回 `fixtures.payment`；本文件在 `it` 内局部覆盖 `/repair-requests/` 响应 | H5（jsdom） | `R3_PAYMENT_WITH_PARAM=1`、`R3_MEMBERSHIP_WITHOUT_ID=1`、`R3_REPAIR_QUOTE_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0` | `docs/evidence/3394/R3-with-param-regression.txt` |
| R4 两个改动源文件 ESLint `no-undef` 为 0 | `scripts/verify-3394.sh` | `bash scripts/verify-3394.sh r4`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 + weapp 共用源 | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | `docs/evidence/3394/R4-eslint.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过 | `scripts/verify-3394.sh` | `bash scripts/verify-3394.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `R5_H5_BUILD_EXIT=0` | `docs/evidence/3394/R5-h5-build.txt` |
| R6 冒烟全量回归通过（含本单新增用例与既有 `/payment` 带参用例） | `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx`、`scripts/verify-3394.sh` | `bash scripts/verify-3394.sh r6`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3394/R6-smoke.txt` |
| R7 weapp 构建通过、产物无原生 HTML 交互标签、两页 bundle 存在（共享 jsx 的 Taro 编译不回退） | `scripts/verify-3394.sh` | `bash scripts/verify-3394.sh r7`（`npm run build:weapp` + wxml 探针，Node 22） | 修后工作树；`dist-weapp/` 由本次构建生成 | weapp | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2` | `docs/evidence/3394/R7-weapp-probe.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | fetch 桩（`setup.js`）+ `customerToken()`；五入口 `['/payment', '/payment?type=', '/payment?type=rent', '/payment?type=rent&id=', '/payment?type=appeal']`；负例组件 `NaivePayment`（内联复刻 `Payment.jsx:49` 的 `if (!pType) return` + `:110` 无终止分支） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/payment" element={<Payment />} /></Routes></MemoryRouter>)` | `docs/evidence/3394/R1-payment-missing-param.txt`（文本，vitest stdout 回放） | 见 Assertions R1 | 恢复修前形态（无 `missingParams` 早退）→ `R1_TERMINAL_TEXT=0`、`R1_NO_SPINNER=0`；effect 改成无条件取数 → `R1_ZERO_BUSINESS_REQUESTS=0`；丢掉 `appeal` 的 `id` 判定 → `R1_APPEAL_NO_ID_TERMINAL=0`；负例组件不再转圈 → `R1_NAIVE_SPINNER_RED=0` |
| R2 | 同上 fetch 桩；两入口 `['/repair-quote', '/repair-quote?request_id=']`；负例组件 `NaiveRepairQuote`（内联复刻 `RepairQuote.jsx:35` 早退 + `:62` 无终止分支） | `render(<MemoryRouter initialEntries={[entry]}><Routes><Route path="/repair-quote" element={<RepairQuote />} /></Routes></MemoryRouter>)` | `docs/evidence/3394/R2-repair-quote-missing-param.txt`（文本） | 见 Assertions R2 | 恢复修前形态 → `R2_TERMINAL_TEXT=0`、`R2_NO_SPINNER=0`；effect 改成无条件取数 → `R2_ZERO_REPAIR_REQUESTS=0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED=0` |
| R3 | fetch 桩：`/pay/calculate` → `fixtures.payment`；`it` 内局部覆盖 `/repair-requests/req-1/quotes` → `{list:[{status:'accepted',material_fee:1000,service_fee:2000,logistics_fee:0,total_amount:3000}]}`、`/repair-requests/req-1` → `{id:'req-1',status:'pending_payment',merchant_type:'self'}`；路由表由 `discoverH5Routes()` 解析真实 `App-H5.jsx` | `render(<MemoryRouter initialEntries={['/payment?type=rent&id=order-1']}>…)`、`render(<MemoryRouter initialEntries={['/payment?type=membership&amount=99']}>…)`、`render(<MemoryRouter initialEntries={['/repair-quote?request_id=req-1']}>…)` + `discoverH5Routes()` | `docs/evidence/3394/R3-with-param-regression.txt`（文本） | 见 Assertions R3 | 早退条件写成 `if (loading)` 或放到 loading 之后 → 带参链路被误判缺参（`R3_PAYMENT_WITH_PARAM=0`）；把 `membership` 一起纳入 `id` 必填 → `R3_MEMBERSHIP_WITHOUT_ID=0`；`!requestId` 早退误吞带参请求 → `R3_REPAIR_QUOTE_WITH_PARAM=0`；canonical 路由被改指/重定向 → `R3_CANONICAL_ROUTES_WIRED` 变 `0` 或 `1` |
| R4 | 修后 fix commit 工作树 + Node 22；`pages/Payment.jsx`、`pages/RepairQuote.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3394/R4-eslint.txt`（文本） | 见 Assertions R4 | 漏 import（如 `t`/`Text` 未引入）→ `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `R4_ESLINT_FILES` 变 `1` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3394/R5-h5-build.txt`（文本） | 见 Assertions R5 | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） |
| R6 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量（含本单新增用例、既有 `/payment` 带参与员工阻断用例） | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3394/R6-smoke.txt`（文本） | 见 Assertions R6 | 既有用例回归（如 `smoke.test.jsx` 的 `/payment` 带参渲染被早退拦截）→ `R6_SMOKE_EXIT` 非 `0`；新用例未被 include 收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` |
| R7 | 修后 fix commit 工作树 + Node 22；`dist-weapp/` 由本次构建生成 | `npm run build:weapp` + wxml 原生标签探针 + 两页 bundle 存在 | `docs/evidence/3394/R7-weapp-probe.txt`（文本） | 见 Assertions R7 | weapp 可达路径引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建（`dist-weapp/pages-weapp/{payment,repair-quote}/index.js` 缺失）→ `R7_WEAPP_PAGE_BUNDLE` 变 `0` 或 `1` |

### Assertions

- **R1**：`R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_APPEAL_NO_ID_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0`。
  - 用户面语义：断言对象是**渲染出来的 DOM 文本 + 真实请求 URL**，不是源码变量名。五入口 `waitFor` 稳定后：`screen.queryByText('加载中...')` 为 `null`、`screen.getByText('支付参数缺失，请从订单详情重新进入')` 命中；`global.fetch.mock.calls` 中**不含** `/pay/calculate`、`/orders/`、`/user/settlements/`（业务请求 0）。
  - `R1_APPEAL_NO_ID_TERMINAL`：`/payment?type=appeal`（`type` 在、`id` 缺）同样落终止态，证明 `id` 必填不只覆盖订单类 type（`appeal` 走 `/user/settlements/${pId}/calculate`，缺 `id` 会拼出空段 URL）。
  - 可假性：同文件内联 `NaivePayment`（`useState(true)` + `if (!pType) return` + 无终止分支）在 `/payment` 下必须出现「加载中...」→ `R1_NAIVE_SPINNER_RED=1` 证明判据不是恒真。
- **R2**：`R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_REPAIR_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`。
  - 两入口：无「加载中...」、出现「维修工单不存在」；`fetch` 桩调用参数**不含** `/repair-requests/`。
  - 可假性：`NaiveRepairQuote` 复刻修前形态 → 必然出现「加载中...」（`R2_NAIVE_SPINNER_RED=1`）。
- **R3**：`R3_PAYMENT_WITH_PARAM=1`、`R3_MEMBERSHIP_WITHOUT_ID=1`、`R3_REPAIR_QUOTE_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0`。
  - `/payment?type=rent&id=order-1`：出现「支付确认」与 `¥400.00`（`fixtures.payment.amount=40000`），请求命中 `/pay/calculate`。
  - `/payment?type=membership&amount=99`（**无 `id`**）：`queryByText('支付参数缺失，请从订单详情重新进入')` 为 `null`，且请求命中 `/pay/calculate`（证明 `membership` 豁免成立、注册漏斗不被改成终止态）。
  - `/repair-quote?request_id=req-1`：出现「费用明细」「合计」「¥30.00」与「确认支付」按钮，请求命中 `/repair-requests/req-1` 与 `/repair-requests/req-1/quotes`。
  - `R3_CANONICAL_ROUTES_WIRED`：`discoverH5Routes()` 中 `path === '/payment'` → `Payment`、`'/repair-quote'` → `RepairQuote`（两条命中记 `2`）。
- **R4**：`R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`。
- **R5**：`R5_H5_BUILD_EXIT=0`。
- **R6**：`R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`。
- **R7**：`R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2`。
- **provenance**：7 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3394` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3394/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3394/R1-payment-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R2-repair-quote-missing-param.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R3-with-param-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R4-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R6-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3394/R7-weapp-probe.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3394.sh r1` | `docs/evidence/3394/R1-payment-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R1 '` + `@testing-library/react` `render(` DOM 断言 `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_APPEAL_NO_ID_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R1_TERMINAL_TEXT=1`、`R1_NO_SPINNER=1`、`R1_ZERO_BUSINESS_REQUESTS=1`、`R1_APPEAL_NO_ID_TERMINAL=1`、`R1_NAIVE_SPINNER_RED=1`、`R1_VITEST_EXIT=0` | 恢复修前无终止分支 → `R1_NO_SPINNER` 变 `0`；effect 无条件取数 → `R1_ZERO_BUSINESS_REQUESTS` 变 `0`；丢 `appeal` 的 `id` 判定 → `R1_APPEAL_NO_ID_TERMINAL` 变 `0`；负例不再转圈 → `R1_NAIVE_SPINNER_RED` 变 `0` | dev |
| R2 | `bash scripts/verify-3394.sh r2` | `docs/evidence/3394/R2-repair-quote-missing-param.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R2 '` + `render(` DOM 断言 `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_REPAIR_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R2_TERMINAL_TEXT=1`、`R2_NO_SPINNER=1`、`R2_ZERO_REPAIR_REQUESTS=1`、`R2_NAIVE_SPINNER_RED=1`、`R2_VITEST_EXIT=0` | 恢复修前 spinner 分支 → `R2_NO_SPINNER` 变 `0`；无条件取数 → `R2_ZERO_REPAIR_REQUESTS` 变 `0`；负例不再转圈 → `R2_NAIVE_SPINNER_RED` 变 `0` | dev |
| R3 | `bash scripts/verify-3394.sh r3` | `docs/evidence/3394/R3-with-param-regression.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R3 '` + `render(` DOM 断言 + `discoverH5Routes()` 接线断言 `R3_PAYMENT_WITH_PARAM=1`、`R3_MEMBERSHIP_WITHOUT_ID=1`、`R3_REPAIR_QUOTE_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0`；末行 `RESULT: PASS` | `R3_PAYMENT_WITH_PARAM=1`、`R3_MEMBERSHIP_WITHOUT_ID=1`、`R3_REPAIR_QUOTE_WITH_PARAM=1`、`R3_CANONICAL_ROUTES_WIRED=2`、`R3_VITEST_EXIT=0` | 早退顺序写反 → `R3_PAYMENT_WITH_PARAM` 变 `0`；`membership` 被纳入 `id` 必填 → `R3_MEMBERSHIP_WITHOUT_ID` 变 `0`；`!requestId` 误吞带参 → `R3_REPAIR_QUOTE_WITH_PARAM` 变 `0`；canonical 路由被改 → `R3_CANONICAL_ROUTES_WIRED` 非 `2` | dev |
| R4 | `bash scripts/verify-3394.sh r4` | `docs/evidence/3394/R4-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2`；末行 `RESULT: PASS` | `R4_ESLINT_EXIT=0`、`R4_ESLINT_NO_UNDEF=0`、`R4_ESLINT_FILES=2` | 漏 import → `R4_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `R4_ESLINT_FILES` 变 `1` | dev |
| R5 | `bash scripts/verify-3394.sh r5` | `docs/evidence/3394/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码进 token `R5_H5_BUILD_EXIT=0`；末行 `RESULT: PASS` | `R5_H5_BUILD_EXIT=0` | 构建失败 → `R5_H5_BUILD_EXIT` 非 `0`；Node 24 构建 → 失败（须 Node 22） | dev |
| R6 | `bash scripts/verify-3394.sh r6` | `docs/evidence/3394/R6-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数与失败计数 `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `R6_SMOKE_EXIT=0`、`R6_SMOKE_PASSED_FILES_POSITIVE=1`、`R6_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `R6_SMOKE_EXIT` 非 `0`；新用例未收录 → `R6_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `R6_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R7 | `bash scripts/verify-3394.sh r7` | `docs/evidence/3394/R7-weapp-probe.txt` | exit 0；首行 provenance；`npm run build:weapp` 退出码 + 原生标签探针命中数 + 两页 bundle 存在 `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2`；末行 `RESULT: PASS` | `R7_WEAPP_BUILD_EXIT=0`、`R7_WEAPP_NATIVE_TAGS=0`、`R7_WEAPP_PAGE_BUNDLE=2` | 引入原生 `div/img/button` → `R7_WEAPP_NATIVE_TAGS` 非 `0`；任一页未进构建 → `R7_WEAPP_PAGE_BUNDLE` 非 `2` | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | `@testing-library/react` `render(` + `MemoryRouter` 真实路由渲染，断言 DOM 文本与请求 URL 计数，含修前形态负例组件 |
| R2 | render | 同上，含修前形态负例组件的对照渲染 |
| R3 | render | 同上，含 `membership` 反向判据与 `discoverH5Routes()` 接线断言 |
| R4 | build | 改动源文件 ESLint |
| R5 | build | Vite H5 生产构建 |
| R6 | render | jsdom 冒烟全量（用例均以 `render(` 渲染页面） |
| R7 | build | weapp 构建 + wxml 探针 + 页面产物存在 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| H5 生产入口 | `frontend-mobile/src/main.jsx:3`、`frontend-mobile/package.json` | `main.jsx` import `App-H5.jsx`；`build` = `vite build`（**不是** Taro `build:h5`） |
| 路由表 | `frontend-mobile/src/App-H5.jsx:296`、`:321` | 两条 canonical 路由均注册且包 `ProtectedRoute`；本单不修改该文件（D7） |
| `/payment` 组件 | `frontend-mobile/src/pages/Payment.jsx:25-26/29/43-45/49/102-109/110-113/115-140` | 只读 query；缺 `type` 不取数；`loading` 初值 true；终止态只在 loading 之后；员工阻断在 loading 之前 |
| `/repair-quote` 组件 | `frontend-mobile/src/pages/RepairQuote.jsx:12/31/34-35/54/62/63` | 同上（`requestId` 同步派生，缺参不取数，`维修工单不存在` 已存在） |
| 可复用文案 | `pages-weapp/payment/Payment.jsx:179`、`pages/RepairQuote.jsx:63`、`locales/zh-CN.json:139`、`:144` | 两条文案均已存在于项目用户面；`t()` 缺失回退原串（`src/i18n/index.js:17`） |
| 既有终止态先例 | `pages/Payment.jsx:140`、`pages/RepairQuote.jsx:63`、`Checkout.jsx:466`、`OrderDetail.jsx:382` | 同构写法（居中一行 `text-zinc-400`），不新增组件 |
| 后端 type 口径 | `backend/handlers/payment_calculate.go:51-58`（uuid 前置集合）、`:70-95`（switch） | `membership` 不在 uuid 集合且 switch 无 case（→ #3400），因此本单**只**用它作为「`id` 非必填」豁免形态，不改其后端行为 |
| weapp 侧 | `pages-weapp/payment/index.tsx:1-6`、`pages-weapp/payment/Payment.jsx`（独立实现）、`pages-weapp/repair-quote/index.tsx:2`（共享 jsx） | `repair-quote` 同享本单修复；`payment` 独立实现零 diff（D10） |
| 测试档位 | `frontend-mobile/vitest.config.js:14-21`、`scripts/page-smoke/setup.js`、`mock-platform.js`、`routes.js` | include `scripts/page-smoke/**/*.test.jsx`；`installFetchMock` 自动安装且为 `vi.fn`（可数请求）；`discoverH5Routes()` 可解析真实路由表 |
| 既有测试面 | `scripts/page-smoke/routes.js:32-38/60-72/118-124`、`smoke.test.jsx:47-95`、`staff-order-gate-2964.test.jsx:75` | `/payment` 有**带参**与员工阻断用例（R6 回归）；`/repair-quote` 无用例（事实 #10） |
| 接口注册 | `bash scripts/api-endpoint-check.sh --extract` | 本单涉及的 6 条端点全部 `OK`；本单不改请求 |

**差异核对与损坏输入拒绝**

- Issue 正文行号轻微漂移（`RepairQuote.jsx:50` → 实测 `:51` 附近），**控制流一致**（事实 #19）；计划以实测行号为准，不因此改范围。
- Issue 正文「文案优先复用页面/项目既有串」：`Payment` 缺参终止文案复用 **weapp 既有串** `支付参数缺失，请从订单详情重新进入`（字典已有），`RepairQuote` 复用文件内 `维修工单不存在`；两条都不是新造设计口径 → 不触发 `ui.md` 变更（D8）。
- Issue 正文把「同批扫描」交由 Architect 定范围：本单按 D4 表逐项给出结论，并**不**把 `MessageDetail` 参数名（#3399）与 H5 `membership` 装载（#3400）塞进本单（D10，deferral 已当日立项）。
- 夹具必须让**终止文案**、「加载中」、带参页稳定文本三者唯一可辨（`支付参数缺失，请从订单详情重新进入` / `加载中...` / `支付确认`），且请求计数按 URL 断言；不接受「源码里出现某字符串」这类代理证据。
- 若实现时发现 `Payment.jsx` / `RepairQuote.jsx` 已被并发改动（如 #3399/#3400 或 #3297 类改动进入同文件），以本计划 D2/D3 的**分支语义与判定量**为准 rebase，不改判据。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/create`、`git fetch/log/show/grep`、`grep`、`sed`、`ls`、`bash scripts/select-checks.sh`、`bash scripts/api-endpoint-check.sh`、`bash ~/.config/opencode/scripts/issue-context.sh`、`bash ~/.config/opencode/scripts/select-checks.sh`（本地草稿自检 plan-lint 由 accept 触发）。
- `/work` 的重命令（`vitest` / `npm run build` / `npm run smoke` / `npm run build:weapp` / `eslint`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令），并 `nvm use 22`。
- 盲区：jsdom 不做布局计算，R1–R3 只证明分支/请求/文本语义，不证明视觉位置；weapp 真机与视觉不在本单（D6）；`discoverH5Routes()` 是正则解析（非 AST），因此接线断言与真实渲染断言成对使用。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 两页各补「缺参终止态」，不新增页面、不改路由、不改取数语义 | Architect | 缺参**本就不该**发请求（`if (!pType)` / `if (!requestId)` 是正确防线）；缺口只在「不取数之后渲染什么」 | 若审计要求改取数逻辑（无条件取数）→ 回 Architect（会产生无效请求，违反 R1/R2 的零请求判据） |
| **D2** `/payment` 判定量 = `!type` 或（`type !== 'membership'` 且 `!id`）；终止分支在 `isStaff` 之后、`loading` 之前 | Architect | `type`/`id` 同步派生首帧可判定；`isStaff` 阻断（#2964）优先级必须保留；`membership` 由 `Register.jsx:162` 无 `id` 进入属合法形态 | 若审计要求 `id` 对 `membership` 也必填 → 回 Architect（会把注册末跳改成终止态，需与 #3400 一并设计）；若要求终止分支放在 `isStaff` 之前 → 回 Architect（会让员工身份看不到阻断视图） |
| **D3** `/repair-quote` 缺参早退在 `if (loading)` 之前，文案复用 `维修工单不存在` | Architect | `requestId` 由 `:12` 同步派生前置可判定；文案已存在于 `:63` | 若审计要求新文案（如「缺少工单参数」）→ 需同步 `ui.md` + i18n 字典 + R2 断言（回 Architect） |
| **D4** 同批扫描按 `## 变更设计` 的 D4 表逐项结案（`id` 必填范围、`/repair-quote` 上游入口、`MessageDetail` 参数名、`membership` 可用性） | Architect | 四项各有只读证据（事实 #7/#8、`RepairRequestDetail.jsx:123/575`、`MessageDetail.jsx:517`、`payment_calculate.go:70-95`） | 若审计要求把 #3399/#3400 并入本单 → 回 Architect 重新拆分/扩矩阵（Developer 不得静默扩面） |
| **D5** `MessageDetail` 参数名缺陷、H5 `membership` 装载缺陷**不在本单**，已当日立项 #3399 / #3400 | Architect | deferral-must-land：两处都是用户可见缺陷，均带复现证据与验收要求；本单只让其从「空 id 请求」前置为终止态 | 若审计要求本单一次修完 → 回 Architect 重排依赖与矩阵 |
| **D6** weapp 仅做构建 + 产物探针，不做真机 | Architect | `repair-quote` 是共享 jsx（同享修复）；`payment` 是独立实现（零 diff）；本单分支无平台 API | 记录为 RISK 而非 PASS：weapp 真机属 Out of Scope |
| **D7** 本单 **不改** `App-H5.jsx`（路径参数重定向归 #3390） | Architect | 两条 canonical 路由已正确接线（事实 #2）；#3390 是 `App-H5.jsx` 的唯一 owner，避免同文件冲突 | 若审计要求本单顺手改路径参数 → 回 Architect（范围变更 + 与 #3390 冲突） |
| **D8** 本单**不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`** | Architect | 两条文案均为项目既有串（`zh-CN.json:139` / `RepairQuote.jsx:63`），无新交互控件、无新路由；`AGENTS.md ## Core Documents` 各项无冲突 | 若审计认定需在 ui.md 记录「缺参终止态」口径 → 回 Architect 扩 Files（本 Issue 正文无 `## Core Update`） |
| **D9** 本单**不改** `docs/cases/h5-weapp-differences.md` | Architect | 修复前「H5 永久 spinner」是 weapp 没有的**缺陷**（不是「可接受差异」）；修复后缺 `type` 形态两端**同文案同语义**；weapp 缺 `id` 时仍以空 id 请求后落「支付数据不存在」，属 #3395 的**空 id 请求类**且 weapp 无手输地址入口（非本单可达缺陷） | 若审计认定须登记该端差异 → 回 Architect 扩 Files（新增 §2.1 已核对行），不在实现期由 Developer 自行改核心文档 |
| **D10** 不改 weapp 支付页（独立实现）与后端 | Architect | `pages-weapp/payment/Payment.jsx` 已有 `!pType` 终止分支（事实 #5），其后端/参数行为不在本单判据内；后端 uuid 前置校验（事实 #8）保持不变 | 若审计要求两端对称改 → 回 Architect（需要 weapp 参数注入夹具，现有 `taro-stub` 无法覆盖 `useLoad` 形态，证据不可判定） |
| **D11** `WARN:CHECK_UNKNOWN_TAG frontend` / `scope:mobile` | Architect | 两标签只标注领域/范围，不派生检查模块 | 已登记 |
| **D12** 证据 7 行全部由 `scripts/verify-3394.sh` 生成（`verify-lib` 对账） | Architect | #3046：token 唯一源 = 本计划合同；runner 必须 `source scripts/verify-lib.sh` + `verify_lib_finish 3394` | 缺行/改名 → plan-lint / P12 判红 |
| **D13** 语义权威 = `target_semantics`（缺参必须终止态 + 零请求；`membership` 例外） | Architect | 不涉及历史基线口径对比；`## Bug Reflection Matrix` 的 semantics authority 行声明 | 若审计要求按历史基线评 → 回 Architect（会让「永久转圈」被当作既有行为放过） |
| **D14** 不改验收工具/规则 | Architect | 本单只改产品代码 + 新增用例/runner；验收规则独立性 | 任何工具改动 → REJECT（`scripts/tests/**`、`verify-lib.sh`、`contract-tokens.sh`、`plan-lint`、`pre-ready-check` 零 diff） |

## 既有断言翻转清单（语义变更强制）

| 既有断言 | 旧期望 | 新期望 | 理由 |
|----------|--------|--------|------|
| （无） | — | — | 本单**零翻转**：既有 page-smoke 中不存在「`/payment` 或 `/repair-quote` 缺参 → 永久 spinner」断言（事实 #18）。既有 `/payment` 用例均为**带参**（`routes.js:32-38`、`smoke.test.jsx:47-95`、`staff-order-gate-2964.test.jsx:75`），语义不变，由 R6 全量冒烟兜底；`/repair-quote` 零用例（事实 #10）。「旧行为不再发生」的负例判据由 R1/R2 的 `R1_NO_SPINNER` / `R2_NO_SPINNER` 与负例组件（`R1_NAIVE_SPINNER_RED` / `R2_NAIVE_SPINNER_RED`）承担 |

## Out of Scope

- **`MessageDetail` 补缴参数名缺陷**：`MessageDetail.jsx:517` H5 分支用 `order_id`，已立 **#3399**（D5）。
- **H5 会员费支付能力**：`membership` 装载分支缺失（`/pay/calculate` 不支持该 type），已立 **#3400**（D5）。
- **兄弟路由缺参形态**：`/receive`、`/content` 归 #3391；`/return`、`/staff/receive`、`/return-settlement` 归 #3392；`/instrument` 归 #3395（均含「空 id 请求」类），不重复。
- **路径参数形态**（`/payment/:id` 类重定向兼容层）：由 **#3390** 承接（D7）。
- **不改后端**：不改 `backend/**`、不改 `POST /api/pay/calculate` / `POST /api/pay/prepay` / `GET /api/repair-requests/:id` / `GET /api/repair-requests/:id/quotes` 契约、不改 DB/迁移。
- **不新增/不删除路由、不改 `App-H5.jsx`**（D7）。
- **不新增 i18n 字符串、不改 `docs/spec/ui/ui.md`、不改 `docs/cases/h5-weapp-differences.md`**（D8/D9）。
- **不改 weapp 支付页**（独立实现）与 weapp 参数形态（D10）。
- **不改交互控件**：无新增按钮/输入框/上传入口（`微信支付`、`确认支付`、`确认退款`、`应用` 优惠码等既有控件零改动）。
- **weapp 真机视觉/手势**：R7 只证明构建通过 + 产物无原生 HTML 交互标签 + 两页 bundle 存在（D6）。
- **不改验收工具/规则**：`~/.config/opencode/scripts/plan-lint.sh`、`pre-ready-check.sh`、`scripts/tests/**`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/api-endpoint-check.sh` 零 diff（D14）。
- **不新增依赖/页面注册**：`package.json`、`app.config.ts` 零改动。

## Files（变更文件清单）

- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages/RepairQuote.jsx`
- `frontend-mobile/scripts/page-smoke/missing-param-terminal-3394.test.jsx`
- `scripts/verify-3394.sh`
- `docs/evidence/3394/plan.md`
- `docs/evidence/3394/evidence.json`
- `docs/evidence/3394/pre-ready-3394.json`
- `docs/evidence/3394/R1-payment-missing-param.txt`
- `docs/evidence/3394/R2-repair-quote-missing-param.txt`
- `docs/evidence/3394/R3-with-param-regression.txt`
- `docs/evidence/3394/R4-eslint.txt`
- `docs/evidence/3394/R5-h5-build.txt`
- `docs/evidence/3394/R6-smoke.txt`
- `docs/evidence/3394/R7-weapp-probe.txt`

### Workload

- Size: S
- Basis: 2 个产品源文件（`Payment.jsx` 一处派生 + 一处早退 + effect 前置；`RepairQuote.jsx` 一处早退）+ 1 个新增 jsdom 用例文件 + 1 个证据 runner；7 条证据行（3 渲染、1 ESLint、1 H5 构建、1 全量冒烟、1 weapp 构建加产物探针）；无 migration / 无 API 变更 / 无 DB / 无跨仓依赖 / 无新增依赖 / 无新增页面或路由
- Confidence: high

## Dependencies

无

*Model: deepseek-flash*


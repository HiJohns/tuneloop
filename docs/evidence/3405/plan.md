## Accepted Plan (Rev 2)

Issue: #3405 — [Bug] H5 维修服务支付成功后落通用成功页（租赁文案、无回维修单入口），weapp 回维修单详情 → 两端不等价
Checks-Index: v1

Tags: bug, frontend

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug" --files "frontend-mobile/src/pages/Payment.jsx,frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx,scripts/verify-3405.sh,docs/cases/h5-weapp-differences.md,docs/cases/repair-service.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_CAP dropped=…`：按「未选中即禁止打开」执行内联最小步骤并登记：
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单**不新增控件、不改文案、不改样式**，只改支付成功后的**一行导航目标**；控件可达性由 R1 的 `fireEvent.click` + `render(` 承担）、
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：`Payment.jsx` 的 `catch {}` 取数形态零改动；本单不改请求/错误分支）、
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：唯一入口是维修单详情的「接受报价并支付 / 支付 / 补缴」按钮，属常规点击路径，见 `## 可达性`）、
>   `SKIP:CHECK_NOT_SELECTED contract-check`（内联：零 `backend/**` diff、不改 `/pay/calculate` 与 `/pay/prepay` 契约与字段）、
>   `SKIP:CHECK_NOT_SELECTED migration-audit`（内联：不触碰 `backend/database/migrations/`）、
>   `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`docs/cases/h5-weapp-differences.md` 属 `AGENTS.md` 核心文档，但其自身**要求**「发现未被覆盖的 H5/weapp 差异必须先更新本文件」，本单是执行该要求、不改变其判定口径 → 无 `## Core Update` 冲突；仍保留 `## Core Update` 章节说明变更内容）、
>   `SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非数据/报表链路，结果正确性由 DOM 渲染后的真实路由断言直接判定）。
> - `frontend-diag` 已执行：Issue 描述为**导航目标不一致**（不是运行时异常）；判据由「点击支付后的真实 location」直接判定，无需 Console/后端日志取证（见 `## Bug Reflection Matrix`）。
> - 本轮未执行 `npm run build` / `npm run smoke` / `vitest` / `eslint` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## Rev 2 Delta（plan_gap 补计划，2026-12-13）

Rev 1 → Rev 2 只做**声明 / 元数据**修正：不改 `## Verification Matrix`、不改 `## Evidence Contract`、不改 Evidence Types / G0 / Assertions / Artifact Provenance / Out of Scope，也不改任何产品行为判据。

### 触发（Developer Investigation Packet，`root_cause: plan_gap`）

gate 实测 P6：

```
CHECK:P6 FAIL changed files not declared in the plan (Architect approval required):
  docs/evidence/3405/claim-base.json docs/evidence/3405/evidence.json
```

`--changed-files` 取自 `git diff --name-only origin/develop...HEAD`，即本单两个提交（`fix(issue-3405)` + `docs(evidence)`）的完整变更集。

### Architect 复核（独立复现，不采信 packet 结论）

| 事项 | 复核方法 | 结果 |
|---|---|---|
| P6 口径 = 精确匹配「`### Files` 反引号路径 + Verification Matrix 文件列」 | `sed -n '421,440p;1592,1615p' ~/.config/opencode/scripts/pre-ready-check.sh` | 已确认：变更集中未声明的路径即 FAIL（`--allow-file` 为唯一豁免） |
| 未声明文件恰好两个 | 复用同一 `extract_plan_allowed_paths` awk 逻辑对 `docs/evidence/3405/plan.md` 抽取，再 `comm -13` 比对 `git diff --name-only origin/develop...origin/issue-3405` | 命中 `docs/evidence/3405/claim-base.json`、`docs/evidence/3405/evidence.json`，**无其它** |
| 分支状态 | `git log --oneline origin/develop..origin/issue-3405` | `796b42660 docs(evidence): issue-3405 evidence bundle`、`dcff2372a fix(issue-3405): …` |
| evidence.json 5 行齐全 | `jq -r '.rows[] \| "\(.id) pass=\(.pass) exit=\(.exit)"'` + 逐产物首末行 | R1–R5 全 `pass=true` / `exit=0`；5 个 artifact 首行 provenance、末行 `RESULT: PASS` |
| claim-base 归属 | `git log -1 --format=%s c57fccaf2`、`601b4dbd3`；`docs/evidence/3316/escalation-3316.md:22` | 最近两笔提交与 #3316 均把 claim-base 定为 **host-local（不入库、不入 Files）** |
| P21 口径 | `sed -n '1258,1296p' ~/.config/opencode/scripts/pre-ready-check.sh` | `checks_applied` 每项须可解析为 `prompts/checks/<name>`；裸名（`light-heavy`）→ `E_CHECKS_APPLIED_UNKNOWN` + 基线缺失 |
| 复核基线 | `git rev-parse origin/develop` / `git merge-base origin/develop origin/issue-3405` | develop `386b0c5f8`；本分支 merge-base `8db0d4b62`（Rev 1 事实口径仍成立，无代码面冲突） |
| 合入无冲突 | `git merge-tree --write-tree --name-only origin/issue-3405 origin/develop` | 无冲突（exit 0）；`Payment.jsx` 自 `a71e67c4c` 起在 develop 上零改动（`git log --oneline a71e67c4c..origin/develop -- frontend-mobile/src/pages/Payment.jsx` 为空）→ Rev 1 行号事实仍成立 |

### D8 证据包路径（本单唯一计划变更）

- `docs/evidence/3405/evidence.json`：**交付物** → 入库并登记 `### Files`（P12/P21 读取，`/review` 与 `render-report.sh` 的唯一证据源；同级 #3391/#3394 同形）。
- `docs/evidence/3405/claim-base.json`：**claim 期 marker，host-local** → 不入库、不入 `### Files`；P19/P22 从工作树读取即可（缺失只 WARN `legacy`）。
- 负例（两种都判红）：① 两者都不声明 → P6 FAIL（本轮实测已复现）；② 把 `claim-base.json` 也入库并声明 → 跨节点 `base_sha` 指向他人集成点，后续 claim 覆盖历史（与 `c57fccaf2`(#3356) / `601b4dbd3`(#3241) 的口径相反）。
- 不在本单新增 `.gitignore` 全局忽略规则：那是跨所有 Issue 的仓库级策略变更，属 Out of Scope（如需收敛另立 Issue）；本单用既有 `--allow-file` 机制。

### D9 证据包元数据（不做会立刻再红一轮）

- `evidence.json` 的 `checks_applied` 必须是 `prompts/checks/` 下的**文件名（含 `.md`）**且包含基线三项，取值与本单 Rev 1 selector 结果一致：
  `["light-heavy.md","verification-matrix.md","plan-completeness.md","frontend-diag.md","api-path-check.md"]`。
- `docs/evidence/3405/plan.md` 必须刷新为本 Rev 2 全文：`bash ~/.config/opencode/scripts/plan-source.sh --issue 3405 --fresh`。

### 交付步骤（`/work` 只需这 4 步；判据、产物、证据行、负例集合全不变）

1. `git rm --cached docs/evidence/3405/claim-base.json`（**保留工作树文件**，不要删除本地 marker）。
2. 按 D9 修正 `docs/evidence/3405/evidence.json` 的 `checks_applied`；按 D9 刷新 `docs/evidence/3405/plan.md`。
3. 提交（**subject 不得以 `fix(issue-3405)` 开头**，否则 P12 的 expected fix commit 会漂移到新提交）：`chore(issue-3405): keep the claim-base marker host-local and fix the evidence bundle metadata`，footer 含 `Model: <model>`。
4. 重跑 gate：`claim-base.json` 与 gate 刚生成的 `pre-ready-3405.json` 若为未跟踪状态，按 P5 允许名单显式传入：
   `--allow-file docs/evidence/3405/claim-base.json --allow-file docs/evidence/3405/pre-ready-3405.json`。
   R1–R5 产物**无需重建**：其首行 provenance 指向 fix commit `dcff2372a`，追加 chore 提交不改变该事实（P12 只要求 `evidence.commit` = 最新 `fix(issue-3405)` 提交）。

### 不变项（复核用）

- `## Verification Matrix` / `## Evidence Types` / `## G0 Golden Acceptance` / `### Assertions` / `## Artifact Provenance` / `## Evidence Contract` / `## Out of Scope`：**逐字未改**（契约 token 与负例集合不变）。
- 产品行为、判据与 Rev 1 已锁定的 D1–D7：不变；`### Files` 仅追加 1 行（`evidence.json`）。

## 事实口径与现状核对（只读，`origin/develop` @ `a71e67c4c`）

| # | 事实 | 证据（可复现命令/位置） |
|---|------|--------------------------|
| 1 | H5 支付成功（非 membership）统一导航 `/success?order_id=<id>`，无 `repair_service` 分支 | `frontend-mobile/src/pages/Payment.jsx:392-401`（`afterPaySuccess`；`:399` = `navigate(\`/success?order_id=${orderIdForSuccess}\`, { replace: true })`） |
| 2 | weapp（#2115）对 `repair_service` 明确回维修单详情，未命中才回成功页 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:481-487`（`Taro.redirectTo({ url: \`/pages-weapp/repair-service-detail/index?order_id=${orderIdForSuccess}\` })`） |
| 3 | H5 维修单详情页读 `order_id` query（不是 `id`） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:76-79`（`new URLSearchParams(window.location.search).get('order_id')`） |
| 4 | H5 已注册 `/repair-service-detail`（`ProtectedRoute`）与 `/success` | `frontend-mobile/src/App-H5.jsx:279`（`/success`）、`:313`（`/repair-service-detail`） |
| 5 | `/success` 页是**租赁口径**静态页（「付款完成！感谢您的租赁」+ 仅「返回首页」） | `frontend-mobile/src/pages/Success.jsx:21-22`（文案）、`:25-31`（唯一按钮 `返回首页`） |
| 6 | H5 维修服务支付入口均在维修单详情页，URL 用 `type=repair_service&id=<uuid>`（键正确，本单不依赖 #3399） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:277`、`:324`、`:349`、`:775` |
| 7 | `afterPaySuccess` 被三条真实支付路径复用：Native 扫码轮询成功、0 元点数/waive 成功、扫码 overlay `onPaid` | `frontend-mobile/src/pages/Payment.jsx:357`（`onPaid`）、`:420`（优惠码 waive 成功）、`:430`（0 元即时成功） |
| 8 | 支付页 `pId` 读 `id`（非 `order_id`），`repair_service` 入口已满足 | `frontend-mobile/src/pages/Payment.jsx:25-26` |
| 9 | `repair_service` 支付页 `payBlocked=false`（信用闸门只对 `rent`）、`cashAmount=0` 时主按钮文案 = `确认支付 ¥0（使用点数）` | `frontend-mobile/src/pages/Payment.jsx:147`（`payBlocked` 仅 `rent`）、`:341-349`（按钮文案） |
| 10 | 0 元路径不调 prepay 也能走到 `afterPaySuccess`（`dialog.alert` 后立即跳转） | `frontend-mobile/src/pages/Payment.jsx:429-431` |
| 11 | page-smoke 用 `vitest`+jsdom，`@tarojs/components` → `src/taro-shim.js`，include `scripts/page-smoke/**/*.test.jsx` | `frontend-mobile/vitest.config.js:8-22` |
| 12 | 现有 smoke 无「支付成功后落点」断言，也无 `type=repair_service` 用例 | `grep -rn "type=repair_service" frontend-mobile/scripts/page-smoke/` → 0 命中；`frontend-mobile/scripts/page-smoke/routes.js:32-38`（仅 `type=rent`） |
| 13 | `npm run smoke` = `vitest run --config vitest.config.js`；`npm run build` = `vite build`（H5 生产构建） | `frontend-mobile/package.json:15`、`:9` |
| 14 | 构建/测试必须 Node 22（Taro v4 不兼容 Node 24） | `AGENTS.md`「Node.js 版本要求」 |
| 15 | `docs/cases/h5-weapp-differences.md` 要求：未覆盖的 H5/weapp 差异必须先登记（§2 可接受差异 / §2.1 已核对一致 / §4 真分歧） | `docs/cases/h5-weapp-differences.md:1-7`、`§3 覆盖判定流程` |
| 16 | `docs/cases/repair-service.md` RS-03 只写「支付成功 → 会话建立」，**未写支付成功后落点**；`docs/spec/ui/ui.md` 只列 `Success.jsx` 页面登记，无支付成功落点的规范条款 | `docs/cases/repair-service.md:101-127`；`docs/spec/ui/ui.md:213` |
| 17 | `docs/cases/repair-service.md:111` 的「统一使用 `order_id`」参数口径归属 **#3399**（accepted 未实现），本单不修改该行以免双写冲突 | `docs/cases/repair-service.md:111`；`gh issue view 3399 --json labels` → `status:accepted` |
| 18 | 兄弟票 #3394（缺参终止态）/ #3400（membership 装载）与 #3399 均只动 `Payment.jsx` 的**取数前置 / 明细渲染**，与本单 `afterPaySuccess` 一行分支零语义冲突 | `gh issue view 3394/3399/3400 --json labels`；本单 diff 面 = `afterPaySuccess` 内新增 1 个分支 |
| 19 | `src/pages/Payment.jsx` 仅 H5 使用（weapp 用 `src/pages-weapp/payment/Payment.jsx`）；Taro 构建只编译 `app.config.ts` 列出的页面，`src/pages/payment/index` 不存在 | `frontend-mobile/src/app.config.ts:19`（仅 `pages-weapp/payment/index`）；`sed -n '83-84p;295-296p' frontend-mobile/src/App-H5.jsx` |
| 20 | `success` 页读取 `order_id` 仅用于展示（实际未使用），改为维修单详情不影响其它支付类型 | `frontend-mobile/src/pages/Success.jsx:7-13`（仅清购物车） |

## 可达性（这缺陷为什么真实存在）

| 入口 | 参数 | 现状 | 修后 |
|------|------|------|------|
| 维修单详情「接受报价并支付 / 支付 / 补缴」 | `type=repair_service`、`id=<维修单 uuid>` | 0 元点数支付或扫码轮询成功后 → `afterPaySuccess` → `/success?order_id=<uuid>`（租赁口径文案、无回维修单入口） | → `/repair-service-detail?order_id=<uuid>`（维修单详情，可继续寄出/查看时间线/补缴） |
| 消息详情「去补缴」（维修服务单） | H5 当前跳 `order_id=`（#3399 未实现，落地即失败） | 支付不可达 | **本单不改变该入口**；#3399 修复后自动走同一条 `afterPaySuccess`，落点由本单收敛 |
| 其它支付类型（rent / damage / payment_shortfall / renewal / repair / requote） | `id=<uuid>` | 落 `/success` | **保持落 `/success`**（本单显式守护，D4） |

- 上游前置条件：**无**。入口是应用内常规点击（`RepairServiceDetail.jsx:277/324/349/775`），不依赖 #3399（#3399 只影响消息详情入口的**支付可达性**，不影响本单落点逻辑）。
- 判据可假性：R1 内置修前形态负例组件（复刻 `:399` 的历史分支），点击后必须落 `/success` → 证明「落点 !== `/success`」断言非恒真。

## 变更设计（实现前锁定）

### D1 落点：`/repair-service-detail?order_id=<id>`（与 weapp #2115 目标逐字对齐）

- 目标页 H5 真实存在且受保护（事实 #4），参数键 `order_id` 是该页唯一读取键（事实 #3）。
- 不用 `/repair-payment-complete`（该页属**维修工单** `repair_request` 语义、且依赖 `location.state`，`grep` 显示无导航点：`frontend-mobile/src/pages/RepairPaymentComplete.jsx:1-40`）。
- 保持 `{ replace: true }`（支付页不应回退可达），与现有 `/success` 分支一致（事实 #1）。

### D2 `frontend-mobile/src/pages/Payment.jsx`（唯一源码改动）

在 `afterPaySuccess` 的 `else` 与 `membership` 之间新增分支（不触碰调用点、不改 `pId` 解析、不改按钮文案）：

```js
  // #3405：维修服务单支付成功回维修单详情（与 weapp #2115 等价），
  // 不落通用 /success（该页为租赁口径文案 + 仅「返回首页」）。
  if (pType === 'repair_service') {
    navigate(`/repair-service-detail?order_id=${orderIdForSuccess}`, { replace: true })
    return
  }
```

- 三条支付路径自动生效（事实 #7）；`membership` 分支与 `else` 分支逐字不变。

### D3 文档口径（2 文件，先于/同批完成）

| 文件 | 现状 | 修后 |
|------|------|------|
| `docs/cases/repair-service.md`（RS-03 段内，`支付走标准支付页（#2096）` 之后） | 未写支付成功后落点 | 新增一行：「**支付成功落地（#3405）**：H5 与 weapp 均回维修单详情 `/repair-service-detail?order_id=<维修单id>`（H5 路由 `App-H5.jsx`；weapp `redirectTo pages-weapp/repair-service-detail`），**不落通用 `/success`**（该页为租赁口径）」；**不改** `:111` 的参数键句（归 #3399） |
| `docs/cases/h5-weapp-differences.md` §2.1（已核对一致，登记防回归） | 无该条 | 新增 1 行：`维修服务支付成功落地（#3405）`：H5 `navigate('/repair-service-detail?order_id=…')` / weapp `Taro.redirectTo(...repair-service-detail...)`；判定依据「两端结果等价：回维修单详情、可继续操作与查看时间线、不落租赁口径成功页」 |

- 不修改 `docs/spec/ui/ui.md`：其 `:213` 仅为页面登记表，无「支付成功落点」规范条款；若后续需要 spec 级口径另立单（Out of Scope）。

### D4 范围收敛：只处理 `repair_service`

- `repair` / `requote` / `damage` / `payment_shortfall` / `renewal` 的落点**本单不改**（weapp 侧同样落 `/success`，事实 #2 只有 `membership` 与 `repair_service` 两个特例）→ 两端仍等价，不制造新差异。
- 需要扩面时另立 Issue（`## Out of Scope`）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/h5-weapp-differences.md` | §2.1 无「维修服务支付成功落地」条目 | 新增 1 行（H5/weapp/判定依据，见 D3） | 该文件自身的强制同步要求：已被修复的 H5/weapp 差异必须登记，防回归 |
| `docs/cases/repair-service.md` | RS-03 未写支付成功落点 | 新增「支付成功落地（#3405）」一行 | 业务用例需明确支付完成后的用户路径，避免再次出现「两端各自落地」 |

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | H5 维修服务单支付成功后落通用 `/success`：文案是「感谢您的租赁」，唯一动作是「返回首页」，用户看不到维修单状态推进（如 `paid` 后应「寄出乐器」），也没有回维修单的入口 |
| trigger | 维修单详情「接受报价并支付 / 支付 / 补缴」→ `/payment?type=repair_service&id=<uuid>` → 0 元点数支付（`:430`）或 Native 扫码轮询成功（`:357`）→ `afterPaySuccess(pId)` → `:399` `navigate('/success?...')` |
| root cause | `afterPaySuccess` 只区分 `membership` 与「其它」，把 `repair_service` 归入租赁类通用成功页；weapp 在 #2115 已单独为 `repair_service` 建分支，H5 未同步 → 同一业务两端结果不等价（`h5-weapp-differences.md` §1「真分歧」） |
| test blind spot | page-smoke 只有 `/payment?type=rent` 的渲染用例（`routes.js:32-38`、`smoke.test.jsx:47-95`），无任何「支付成功后落点」断言；构建/Lint 全绿（导航目标只影响运行时路由） |
| same-class paths | 同函数还有 `membership` 特例（已正确）；其余 type 在 weapp 同样落 `/success`（事实 #2），故本单不倒逼其它 type。`RepairPaymentComplete` 属另一业务（`repair_request`），不复用 |
| fix layer | 前端单文件单分支（`Payment.jsx` `afterPaySuccess`）；零后端、零路由、零 weapp 代码、零控件变化 |
| red-green | 红：R1 内置 `LegacyLanding`（复刻修前 `:399` 的 `/success` 目标）点击后必须落 `/success` → `P3405_LANDING_RED_PROOF=1`；绿：真实 `Payment.jsx` 同条件点击后落 `/repair-service-detail?order_id=<uuid>` → `P3405_LANDING_REPAIR_OK=1` |
| prevention | 新增 jsdom 用例固定「`repair_service` 支付成功落点」与「其它 type 仍落 `/success`」两条契约；负例组件保证判据非恒真；文档登记防回归 |
| blast radius | 仅 `afterPaySuccess` 新增一个 `if`；`membership`/`else` 分支与三条调用点零改动；weapp 副本零改动；其它支付类型行为不变（R1 守护） |
| semantics authority | 本单为 `target_semantics`（目标口径 = 与 weapp #2115 等价：回维修单详情）；`historical_baseline` = 修前统一落 `/success`，仅用于负例自证伪，不作判据 |
| observability | 前端无埋点通道；判定靠 DOM 点击后的真实路由（`useLocation`）断言，不依赖运行时观测 → 已知边界 |
| rollback | 单 hunk（一个 `if` 分支 + 2 段文档）→ revert 即恢复原行为，无 schema/接口依赖 |
| follow-ups | 其它支付类型是否也该回业务页（`repair`/`requote`/`damage`/`payment_shortfall`/`renewal`）= 本单 Out of Scope，若需扩面另立 Issue；#3399 的参数键修复仍由 #3399 承担 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 `repair_service` 支付成功落点为维修单详情（非 `/success`）；同页 `damage` 仍落 `/success`；修前形态负例自证伪 | `frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx` | `bash scripts/verify-3405.sh r1`（单文件 `vitest run -t '^R1 '`；`@testing-library/react` 的 `render(` + `fireEvent.click` + `MemoryRouter` + `useLocation` 探针） | 修后工作树；fetch 桩按后端语义返回 `{code:20000,data:{type:'repair_service',title:'支付确认',amount:0,details:{},wallet:{promo_points:0,max_gift_amount:0}}}` | H5（jsdom 渲染真实 `Payment.jsx`） | `P3405_LANDING_REPAIR_OK=1`、`P3405_LANDING_NOT_SUCCESS=1`、`P3405_LANDING_ORDER_ID_OK=1`、`P3405_OTHER_TYPE_SUCCESS=1`、`P3405_LANDING_RED_PROOF=1`、`P3405_R1_EXIT=0` | `docs/evidence/3405/R1-repair-success-landing.txt` |
| R2 文档口径：RS-03 记录「支付成功后回维修单详情」，`h5-weapp-differences.md` §2.1 新增该已核对一致条目（`evidence_type: static`） | `docs/cases/repair-service.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3405.sh r2`（`grep -c` 计数） | 修后工作树 | 文档 | `P3405_DOC_RS03_LANDING=1`、`P3405_DOC_PARITY_ROW=1`、`P3405_DOC_TARGET_REF=1` | `docs/evidence/3405/R2-docs.txt` |
| R3 改动源码 ESLint `no-undef` 为 0 | `scripts/verify-3405.sh` | `bash scripts/verify-3405.sh r3`（`npx eslint` 逐文件，Node 22） | 修后工作树 | H5 源码 | `P3405_ESLINT_EXIT=0`、`P3405_ESLINT_NO_UNDEF=0`、`P3405_ESLINT_FILES=2` | `docs/evidence/3405/R3-eslint.txt` |
| R4 冒烟全量回归通过（含本单新增用例与既有 `/payment` 用例） | `scripts/verify-3405.sh` | `bash scripts/verify-3405.sh r4`（`npm run smoke`，Node 22） | 修后工作树 | H5（jsdom 全量） | `P3405_SMOKE_EXIT=0`、`P3405_SMOKE_PASSED_FILES_POSITIVE=1`、`P3405_SMOKE_FAILED_TOKENS=0` | `docs/evidence/3405/R4-smoke.txt` |
| R5 H5 生产构建（Vite `npm run build`）通过且产物存在 | `scripts/verify-3405.sh` | `bash scripts/verify-3405.sh r5`（`npm run build`，Node 22） | 修后工作树 | H5（Vite 生产构建） | `P3405_H5_BUILD_EXIT=0`、`P3405_H5_BUILD_BUNDLE=1` | `docs/evidence/3405/R5-h5-build.txt` |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom `render(` + `fireEvent.click` + `useLocation`（真实页面代码） |
| R2 | static | 文档 `grep -c` 计数；UI static exemption（不涉及控件渲染） |
| R3 | command | ESLint 退出码 + `no-undef` 计数 |
| R4 | batch | 既有 smoke 全量回归（`npm run smoke`） |
| R5 | command | H5 生产构建 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | `fetch` 桩：`/pay/calculate` 对 `type=repair_service` 与 `type=damage` 均返回 `amount:0`；顾客 token（`customerToken()`）；`MemoryRouter` 的 `*` 路由挂 `useLocation` 探针 | `render(<MemoryRouter initialEntries={['/payment?type=repair_service&id=<uuid>']}><DialogHost/><Routes><Route path="/payment" element={<Payment/>}/><Route path="*" element={<Probe/>}/></Routes></MemoryRouter>)` + `fireEvent.click(screen.getByRole('button', { name: /确认支付 ¥0/ }))` | `docs/evidence/3405/R1-repair-success-landing.txt`（文本，vitest stdout 回放） | 见 Assertions R1 | 内联 `LegacyLanding` 复刻修前 `:399` 目标（`/success?order_id=…`），点击后必须落 `/success` → `P3405_LANDING_RED_PROOF=1`；删除新增分支 → `P3405_LANDING_REPAIR_OK=0`；目标键写成 `id=`（非 `order_id=`）→ `P3405_LANDING_ORDER_ID_OK=0` |
| R2 | 修后工作树的两份文档 | `grep -c` 计数（RS-03 新行 / §2.1 新行 / 目标路径引用） | `docs/evidence/3405/R2-docs.txt`（文本） | 见 Assertions R2 | 只改代码不改文档 → `P3405_DOC_RS03_LANDING=0`、`P3405_DOC_PARITY_ROW=0`；§2.1 行不写目标路径 → `P3405_DOC_TARGET_REF=0` |
| R3 | 修后 fix commit 工作树 + Node 22；`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx` | `npx eslint` 逐文件（`frontend-mobile/`） | `docs/evidence/3405/R3-eslint.txt`（文本） | 见 Assertions R3 | 漏 import / 未定义变量 → `P3405_ESLINT_NO_UNDEF` 非 `0`；只 lint 1 文件 → `P3405_ESLINT_FILES` 变 `1` |
| R4 | 修后 fix commit 工作树 + Node 22；`scripts/page-smoke/**/*.test.jsx` 全量 | `npm run smoke`（`frontend-mobile/`） | `docs/evidence/3405/R4-smoke.txt`（文本） | 见 Assertions R4 | 既有用例回归（`/payment?type=rent` 等）→ `P3405_SMOKE_EXIT` 非 `0`；新用例未收录 → `P3405_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；汇总出现 failed → `P3405_SMOKE_FAILED_TOKENS` 非 `0` |
| R5 | 修后 fix commit 工作树 + Node 22 | `npm run build`（`frontend-mobile/`，Vite） | `docs/evidence/3405/R5-h5-build.txt`（文本） | 见 Assertions R5 | 构建失败 → `P3405_H5_BUILD_EXIT` 非 `0`；产物 `dist/assets/index-*.js` 缺失 → `P3405_H5_BUILD_BUNDLE` 变 `0` |

### Assertions

- **R1**：`P3405_LANDING_REPAIR_OK=1`、`P3405_LANDING_NOT_SUCCESS=1`、`P3405_LANDING_ORDER_ID_OK=1`、`P3405_OTHER_TYPE_SUCCESS=1`、`P3405_LANDING_RED_PROOF=1`、`P3405_R1_EXIT=0`。
  - 用户面语义：断言对象是**点击后真实路由到的 location**（`pathname` + `search` 解析出的 `order_id`），不是源码字符串。
  - `P3405_LANDING_REPAIR_OK`：`pType=repair_service` + `amount=0` 点击主按钮后 `pathname === '/repair-service-detail'`；`P3405_LANDING_NOT_SUCCESS`：`pathname !== '/success'`；`P3405_LANDING_ORDER_ID_OK`：`search` 的 `order_id` 等于入口 `id` 的 uuid。
  - `P3405_OTHER_TYPE_SUCCESS`：同页换 `type=damage`（`amount=0`）点击后 `pathname === '/success'`（守护 D4，防止误伤其它类型）。
  - 可假性：`LegacyLanding` 复刻修前 `/success` 目标 → `P3405_LANDING_RED_PROOF=1`。
- **R2**：`P3405_DOC_RS03_LANDING=1`（RS-03 段内出现 `#3405` 与 `/repair-service-detail?order_id=`）、`P3405_DOC_PARITY_ROW=1`（`h5-weapp-differences.md` §2.1 出现 `#3405` 行）、`P3405_DOC_TARGET_REF=1`（该行含 `repair-service-detail`）。
- **R3**：`P3405_ESLINT_EXIT=0`、`P3405_ESLINT_NO_UNDEF=0`、`P3405_ESLINT_FILES=2`。
- **R4**：`P3405_SMOKE_EXIT=0`、`P3405_SMOKE_PASSED_FILES_POSITIVE=1`、`P3405_SMOKE_FAILED_TOKENS=0`。
- **R5**：`P3405_H5_BUILD_EXIT=0`、`P3405_H5_BUILD_BUNDLE=1`。
- **provenance**：5 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；token 唯一源 = 本计划 `## Evidence Contract`（runner 用 `verify_lib_finish 3405` 对账）。
- **negative（全局）**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`；`docs/evidence/3405/` 内不得出现 `FULL_SUITE_EXIT=` / `PANIC_COUNT=` / 无 `-run` 的 `go test` 行（P20）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3405/R1-repair-success-landing.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3405/R2-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3405/R3-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3405/R4-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3405/R5-h5-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3405.sh r1` | `docs/evidence/3405/R1-repair-success-landing.txt` | exit 0；首行 provenance；单文件 `vitest run -t '^R1 '` + `render(` / `fireEvent.click` + `useLocation` 探针，断言点击后 `pathname`/`order_id` 与其它 type 对照及负例 `P3405_LANDING_REPAIR_OK=1`、`P3405_LANDING_NOT_SUCCESS=1`、`P3405_LANDING_ORDER_ID_OK=1`、`P3405_OTHER_TYPE_SUCCESS=1`、`P3405_LANDING_RED_PROOF=1`、`P3405_R1_EXIT=0`；末行 `RESULT: PASS` | `P3405_LANDING_REPAIR_OK=1`、`P3405_LANDING_NOT_SUCCESS=1`、`P3405_LANDING_ORDER_ID_OK=1`、`P3405_OTHER_TYPE_SUCCESS=1`、`P3405_LANDING_RED_PROOF=1`、`P3405_R1_EXIT=0` | 删除 `repair_service` 分支 → `P3405_LANDING_REPAIR_OK`/`P3405_LANDING_NOT_SUCCESS` 变 `0`；目标键写 `id=` → `P3405_LANDING_ORDER_ID_OK` 变 `0`；把 `damage` 也改跳维修详情 → `P3405_OTHER_TYPE_SUCCESS` 变 `0` | dev |
| R2 | `bash scripts/verify-3405.sh r2` | `docs/evidence/3405/R2-docs.txt` | exit 0；首行 provenance；`grep -c` 计数两份文档的新增口径 `P3405_DOC_RS03_LANDING=1`、`P3405_DOC_PARITY_ROW=1`、`P3405_DOC_TARGET_REF=1`；末行 `RESULT: PASS` | `P3405_DOC_RS03_LANDING=1`、`P3405_DOC_PARITY_ROW=1`、`P3405_DOC_TARGET_REF=1` | 只改代码不改文档 → 三个 token 均变 `0`；§2.1 行不写目标页 → `P3405_DOC_TARGET_REF` 变 `0` | dev |
| R3 | `bash scripts/verify-3405.sh r3` | `docs/evidence/3405/R3-eslint.txt` | exit 0；首行 provenance；两文件 ESLint 退出码与 `no-undef` 命中 `P3405_ESLINT_EXIT=0`、`P3405_ESLINT_NO_UNDEF=0`、`P3405_ESLINT_FILES=2`；末行 `RESULT: PASS` | `P3405_ESLINT_EXIT=0`、`P3405_ESLINT_NO_UNDEF=0`、`P3405_ESLINT_FILES=2` | 漏 import → `P3405_ESLINT_NO_UNDEF` 非 `0`；只 lint 一文件 → `P3405_ESLINT_FILES` 变 `1` | dev |
| R4 | `bash scripts/verify-3405.sh r4` | `docs/evidence/3405/R4-smoke.txt` | exit 0；首行 provenance；`npm run smoke` 退出码 + 汇总通过文件数与失败计数 `P3405_SMOKE_EXIT=0`、`P3405_SMOKE_PASSED_FILES_POSITIVE=1`、`P3405_SMOKE_FAILED_TOKENS=0`；末行 `RESULT: PASS` | `P3405_SMOKE_EXIT=0`、`P3405_SMOKE_PASSED_FILES_POSITIVE=1`、`P3405_SMOKE_FAILED_TOKENS=0` | 既有用例回归 → `P3405_SMOKE_EXIT` 非 `0`；新用例未收录 → `P3405_SMOKE_PASSED_FILES_POSITIVE` 变 `0`；出现 failed → `P3405_SMOKE_FAILED_TOKENS` 非 `0` | dev |
| R5 | `bash scripts/verify-3405.sh r5` | `docs/evidence/3405/R5-h5-build.txt` | exit 0；首行 provenance；`npm run build` 退出码 + 产物 `dist/assets/index-*.js` 存在 `P3405_H5_BUILD_EXIT=0`、`P3405_H5_BUILD_BUNDLE=1`；末行 `RESULT: PASS` | `P3405_H5_BUILD_EXIT=0`、`P3405_H5_BUILD_BUNDLE=1` | 构建失败 → `P3405_H5_BUILD_EXIT` 非 `0`；产物缺失 → `P3405_H5_BUILD_BUNDLE` 变 `0` | dev |

## Input Truth & Tool Preflight

- **Source of truth**：weapp 既有行为（`pages-weapp/payment/Payment.jsx:481-487`，Issue #2115）+ 目标页参数契约（`RepairServiceDetail.jsx:76-79` 只读 `order_id`）+ H5 路由表（`App-H5.jsx:279/:313`）。
- **差异核对**：`grep -n "afterPaySuccess" frontend-mobile/src/pages/Payment.jsx`（H5 单一函数、3 个调用点）与 `pages-weapp/payment/Payment.jsx:472-492`（weapp 同名函数、2 个特例）逐行比对；确认仅缺 `repair_service` 分支。
- **损坏输入拒绝**：`pId` 为空时支付页在 `data` 为空时已渲染终止态（`:140`），不会进入 `afterPaySuccess`；本单不新增空 id 分支（缺参终止态归 #3394）。
- **工具 preflight**：`vitest`/`eslint`/`vite build` 全部由 `scripts/verify-3405.sh` 单条命令执行并经 `heavy-run.sh` 取 host 锁；JS 动态字符串盲区（`pType` 来自 query）由用例显式覆盖两条 type；无 AST 级扫描需求（单文件单函数）。

## Decision Lock

- **D1（落点）**：`/repair-service-detail?order_id=<id>`；已锁定（weapp #2115 逐字对齐 + 目标页键契约）。不选 `/repair-payment-complete`（`repair_request` 语义、依赖 `location.state`）。
- **D2（实现面）**：只改 `afterPaySuccess`；`membership`/`else` 分支与调用点零改动。已锁定。
- **D3（文档）**：改 RS-03 落点 + `h5-weapp-differences.md` §2.1 一行；**不改** `repair-service.md:111` 的参数键句（归 #3399，避免双写）。已锁定。
- **D4（范围）**：其它 payment type 落点不变（显式 R1 守护）。已锁定。
- **D5（并行票协调）**：#3399（参数键）/ #3394（缺参终止态）/ #3400（membership 装载）均可能先合入 `Payment.jsx`：本单只插入 1 个 `if` 分支，若冲突则按「保留对方改动 + 追加本分支」解决；文档表格追加行同理。已锁定（非阻塞）。
- **D6（口径权威）**：本单为 **target_semantics**（目标口径：与 weapp 等价）；修前「统一落 `/success`」仅作 **historical_baseline** 用于负例自证伪。已锁定。
- **D7（UI 静态行）**：R2 为文档静态断言，按 **UI static exemption** 处理（无控件渲染）。已锁定。
- **D8（证据包路径）**：`docs/evidence/3405/evidence.json` 入库并登记 `### Files`；`docs/evidence/3405/claim-base.json` 为 claim 期 host-local marker，**不入库、不入 Files**，gate 用 `--allow-file` 放行。已锁定（口径同 #3356 / #3241 / #3316）。
- **D9（证据包元数据）**：`checks_applied` 用 `prompts/checks/<name>.md` 形式且含基线三项；`plan.md` 刷新为 Rev 2。已锁定。
- **未决项**：无（产品口径由 Issue 指定「先只收敛 `repair_service`」）。

## Out of Scope

- 不改其它支付类型（`rent` / `damage` / `payment_shortfall` / `renewal` / `repair` / `requote`）的成功落点（需扩面另立 Issue）。
- 不改 `/success` 页文案本身（租赁语义对租赁支付仍正确）。
- 不改 weapp 侧（`pages-weapp/payment/Payment.jsx` 已是目标形态）。
- 不改后端 `POST /api/pay/prepay`、`POST /api/pay/calculate` 契约与结算/回调逻辑。
- 不修 #3399 的 H5 参数键（`MessageDetail` → `/payment?...order_id=`）；不修 #3394/#3395/#3391 的缺参终止态。
- 不新增 `docs/spec/ui/ui.md` 规范条款（现无该条款；如需要另立单）。
- 不改 `frontend-mobile/src/pages/RepairServiceDetail.jsx`（参数/刷新逻辑已正确）。

### Files（变更文件清单）

- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/scripts/page-smoke/payment-repair-success-3405.test.jsx`
- `scripts/verify-3405.sh`
- `docs/cases/repair-service.md`
- `docs/cases/h5-weapp-differences.md`
- `docs/evidence/3405/plan.md`
- `docs/evidence/3405/evidence.json`
- `docs/evidence/3405/R1-repair-success-landing.txt`
- `docs/evidence/3405/R2-docs.txt`
- `docs/evidence/3405/R3-eslint.txt`
- `docs/evidence/3405/R4-smoke.txt`
- `docs/evidence/3405/R5-h5-build.txt`
- `docs/evidence/3405/pre-ready-3405.json`

### Workload

- Size: S
- Basis: 1 个源码文件（`afterPaySuccess` 新增 1 个分支）+ 1 个 page-smoke 用例 + 1 个 evidence runner + 2 份文档；5 条证据行；无 migration、无后端、无外部依赖。
- Confidence: high

*Model: deepseek-flash*



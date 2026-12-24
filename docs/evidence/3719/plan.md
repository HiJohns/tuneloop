## Accepted Plan (Rev 1)

Issue: #3719 — [Follow-up of #3681][Enhancement][维修服务] 加价表单首开即报错：应预填原报价、数字输入并设下限约束
Checks-Index: v1

Tags: enhancement, code:js, ui, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S,agent:node-opencode-s20-p20-ff7298" --files "frontend-mobile/src/components/RepairServiceAdjustForm.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx,scripts/verify-3719.sh,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/evidence/3719/plan.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:S` / `agent:node-opencode-s20-p20-ff7298` 为流程/规模/占用标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。
> **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`，未运行 `npm`、`vitest`、`eslint`、`go`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。
> **contract-check 应用**：本单不改提交字段名/类型/包装（仍为 `new_quote_cents`、`adjust_labor_cents`、`adjust_material_cents`、`adjust_type`、`adjust_note`、可选 `incurred_cents`），不改响应消费路径；仅把已传入的 `baseLaborCents`/`baseMaterialCents` 回填为表单初值（Create/Backfill 语义），零值保持空串兼容未传 base 的既有调用/测试；后端 40002 下限校验与结算公式保持权威；无结构性契约变化。
> **核心文档一致性**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/ui/ui.md` §3.25（L3652 当前只写 #3681 的全量文案/基准/下限/单项提示/已接受隐藏，未规定打开表单预填、首屏不报错、数字输入约束）、`docs/cases/repair-service.md`（L158/L265 当前同缺预填与首屏口径）、`docs/spec/api/api.md`（payload/40002 契约不变）、`docs/spec/features.md`/`docs/spec/permissions.md`（无相关条目）、`docs/topics/iam/iam.md`（symlink 不改）、`docs/cases/h5-weapp-differences.md`（两端用户可见行为等价，仅复用既有 `env.isMiniProgram` 数字输入类型分支，无新增可接受差异条目）。任务 body 未含 `## Core Update` / `## 核心修改`，但本单会补充表单预填/首屏/数字约束用户可见口径 → 按 **`[Core Update Required]`** 处理：先修订 UI 与用例文档，再改代码（见 `## Core Update`）。

## 0. 现状与真值核对（只读，baseline `origin/develop` @ `05bbe26fa`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 共享加价表单的 `laborYuan`/`materialYuan` 初始为空串；即使调用方已传入 `baseLaborCents=20000`/`baseMaterialCents=3000`，首屏 `totalCents=0`、`baseTotal=23000`，派生 `belowBase=true`、`delta=-23000`，立即显示红字 `新总价不能低于原报价合计（¥230.00）` 且提交按钮 disabled | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:34-52,137-160` | Issue 现象直接根因；`新总价（全量）¥0.00`、`本次增加 -¥230.00` 同源 |
| F2 | 两个生产入口均已传入当前原报价基准：工作台 `TechRepairSections` 与维修服务详情 `RepairServiceDetail` 都传 `baseLaborCents={base.laborCents}` / `baseMaterialCents={base.materialCents}`（`base = adjustBaseCents(rr)`） | `frontend-mobile/src/components/TechRepairSections.jsx:371-378`；`frontend-mobile/src/pages/RepairServiceDetail.jsx:1086-1093` | 无需修改调用方；只需表单消费 props 做初值回填 |
| F3 | 表单三个金额输入均为 `type="digit"`；H5 下 taro-shim 原样透传为 `<input type="digit">`（非法 type → 浏览器按文本处理），无 `min`/`step` 数值约束 | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:137,143,162`；`frontend-mobile/src/taro-shim.js` 的 `Input`；仓库既有跨端写法 `type={env.isMiniProgram ? 'digit' : 'number'}` | Issue 第 2 点；weapp 原生 `digit` 数字键盘保留，H5 改 `number` + `min`/`step` |
| F4 | 后端 `Adjust` 的 40002 下限校验（`新总价不能低于原报价合计（¥X）`）与已接受加价 40900 守卫均已在 #3681 落地并有定向回归 | `backend/handlers/repair_service.go:1468-1650`（`repairServiceOriginalTotal` / `repairServiceHasAcceptedAdjust`）；`backend/handlers/repair_service_adjust_baseline_3681_test.go` | Issue 第 3 点：本单不改后端，仅以定向回归证明权威校验未被前端预填放松 |
| F5 | 既有表单测试 `repair-service-adjust-3622.test.jsx` / `repair-service-adjust-split-3662.test.jsx` 渲染 `<RepairServiceAdjustForm serviceId=... />` 未传 base（默认 0）；`repair-service-adjust-baseline-3681.test.jsx` 传 `baseLaborCents={20000} baseMaterialCents={3000}` 后以 `fireEvent.input` 覆写输入；`repair-service-detail-resume-preserve-{h5,weapp}-3721.test.jsx` 在详情页展开表单并覆写输入值后断言保留 | 上述四个既有测试文件 | 零值回填返回空串即可保持旧测试初值语义；#3681/#3721 测试覆写后断言不变，无需翻转既有断言 |
| F6 | `docs/spec/ui/ui.md` §3.25 与 `docs/cases/repair-service.md` RS-12 当前只记录 #3681 全量文案/基准/下限/已接受隐藏，未记录打开表单预填原报价、首屏不展示错误、H5 `number`+`min`/`step` 与 weapp `digit` 的数字输入约束 | `docs/spec/ui/ui.md:3652`；`docs/cases/repair-service.md:158,265` | Core Update 需补齐预填/首屏/数字约束口径，保留全部 #3622/#3662/#3681 原词 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. 打开表单时预填当前原报价的工时费/物料费（如 `4A4100` 为 200 / 30），或至少未修改前不展示错误 | `RepairServiceAdjustForm.jsx` 用 `baseLaborCents`/`baseMaterialCents`（调用方已传）经 `toYuan` 初始化 `laborYuan`/`materialYuan`（`>0` 才填，零值保持空串）；初始 `totalCents === baseTotal`，`belowBase=false`、`delta=0`，首屏无红字且按钮可提交（仍需填类型/说明）；props 变化不覆盖用户输入（保持 #3721 刷新保留语义） |
| 2. 使用数字输入框并设置下限（min/step 等输入约束），低于下限时在输入层约束/提示，避免首屏红字报错 | H5 下金额输入使用 `type="number" min="0" step="0.01" inputMode="decimal"`；weapp 保持 `type="digit"`；保留既有 `belowBase` 红字 `新总价不能低于原报价合计（¥X）` + 按钮 disabled + `submit()` 守卫作为输入层提示；预填后首屏不触发，仅用户改成低于基准时提示 |
| 3. 保留后端下限校验（`40002`）作为权威，不得因前端预填放松 | 不修改任何 `backend/**` 生产/测试文件；`scripts/verify-3719.sh r3` 运行既有 `TestRepairService3681_` 定向回归（下限 40002、等于基准允许、旧 payload 下限、已接受 40900 等）必须 exit 0 |
| 4. 预填后仍能正确显示 `新总价（全量）` 和 `本次增加`，修改后实时更新 | 不改变既有派生逻辑 `totalCents=laborCents+materialCents`、`delta=totalCents-baseTotal`；预填初值显示 `¥230.00` 与 `+¥0.00`，修改为 250/60 后实时显示 `¥310.00` 与 `+¥80.00`（R1 断言） |
| 5. 已接受过加价隐藏「发起加价」等 #3681 既有行为不回归 | 不修改 `TechRepairSections.jsx` / `RepairServiceDetail.jsx` 的 `adjustAlreadyAccepted` 分支；R2 定向回归包含 `repair-service-adjust-baseline-3681.test.jsx` 并断言 `UI_ACCEPTED_ENTRY_HIDDEN=1`、`UI_FULL_VALUE_COPY_VISIBLE=1` |

## Core Update（`[Core Update Required]`，先文档后代码）

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §3.25（L3652 加价表单条目） | 只写 #3622/#3662/#3681 全量文案、基准、实时总价/本次增加、下限红字禁用、单项提示、已接受隐藏 | 在该条目补充 **#3719**：打开加价表单时预填当前原报价工时费/物料费（如 200/30；零值可留空），首屏即显示 `新总价（全量）= 原报价`、`本次增加 +¥0.00`，不再显示低于基准红字；金额输入为数字输入（H5 `type=number` + `min=0` + `step=0.01`，weapp `type=digit`），用户修改后低于基准仍显示 `新总价不能低于原报价合计（¥Z）` 并禁用提交；单项低于原报价提示与已接受过加价隐藏入口保持不变；后端 40002 仍为权威。保留全部既有 #3622/#3662/#3681 词条与 `新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`原报价：工时费`、`新总价（全量）`、`本次增加`、`新总价不能低于原报价合计`、`已接受过加价，不能再次发起加价` 原词 | UI 规格必须与共享表单一实现（H5/weapp）的预填/首屏/数字输入行为一致 |
| `docs/cases/repair-service.md`（RS-12 L158 与 L265 操作区） | L158 写 #3681 全量标签/基准/实时值；L265 写打开表单字段与下方红字禁用，未写预填与首屏 | 增加 **#3719** 说明：打开加价表单预填当前原报价工时费/物料费（金额元，零值可空），首屏显示 `新总价（全量）` 等于原报价且 `本次增加` 为 `+¥0.00`，不展示首屏红字；金额输入为数字输入并带 `min=0`/`step=0.01`（H5 `type=number`，weapp `type=digit`），用户修改后低于基准仍红字并禁用提交；预填不放松后端 40002 校验（后端仍拒绝低于原报价合计） | 用例文档同步记录预填/数字输入/首屏行为，避免后续把空表单首屏报错视为实现依据 |

> `docs/spec/api/api.md` 不改：请求 payload、40002/40900 错误文案与结算语义均无变化；`docs/cases/h5-weapp-differences.md` 不改：两端用户可见行为等价（预填/首屏/下限提示一致），仅复用既有 `env.isMiniProgram` 数字输入表现层分支；`docs/spec/features.md`、`docs/spec/permissions.md`、`README.md` 无相关描述不改。

## 1. 实现设计（实现前锁定）

### 1.1 共享表单预填与数字输入（`frontend-mobile/src/components/RepairServiceAdjustForm.jsx`）

- 顶部 import 调整为从 `../utils/money` 同时引入 `toYuan`：`import { formatCents, toYuan, yuanToCents } from '../utils/money'`。
- 在组件外新增纯辅助（分 → 输入框元字符串；所有单位换算仍经 `utils/money`）：
  ```js
  // #3719：打开表单时用当前原报价预填；0/缺失保持空串（可选物料费为空，兼容未传 base 的调用方）
  const prefillYuanText = (cents) => {
    const c = Number(cents || 0)
    if (!Number.isFinite(c) || c <= 0) return ''
    return String(toYuan(c))
  }
  ```
- 仅把 `laborYuan` / `materialYuan` 的 `useState('')` 改为惰性初值（只在首次挂载消费 props；不新增 useEffect 同步，避免 #3721 再次显示静默刷新时覆盖用户正在编辑的值）：
  ```js
  const [laborYuan, setLaborYuan] = useState(() => prefillYuanText(baseLaborCents))
  const [materialYuan, setMaterialYuan] = useState(() => prefillYuanText(baseMaterialCents))
  ```
- 在组件内定义跨端数字输入 props（复用仓库既有 `env.isMiniProgram ? 'digit' : 'number'` 模式，`env` 已从 `../platform` 引入）：
  ```js
  // #3719：H5 使用原生数字输入并带下限/步进约束；weapp 使用 digit 数字键盘
  const amountInputProps = env.isMiniProgram
    ? { type: 'digit' }
    : { type: 'number', min: '0', step: '0.01', inputMode: 'decimal' }
  ```
  将 `amountInputProps` 展开到新工时费、新物料费输入（保持不变 `style={inputStyle}`、`value`、`onInput`、`placeholder`），新物料费 `min` 仍为 `0`；同时把必选 `incurredYuan` 输入也复用相同数字输入 props（不改变其必填/上限校验与占位符）。H5 侧不使用任何原生 HTML 标签，仍用 Taro `Input`/`View`/`Text`/`Button`；weapp 侧仍走 Taro `Input`，`amountInputProps` 仅 `type: 'digit'`。
- 保持既有派生与校验逻辑不变：`safeCents` / `laborCents` / `materialCents` / `totalCents` / `baseLabor` / `baseMaterial` / `baseTotal` / `delta` / `belowBase` / `laborBelowBase` / `materialBelowBase`、`submit()` 开头 `if (totalCents < baseTotal)` 守卫、底部红字 `新总价不能低于原报价合计（¥X）`、`disabled={submitting || belowBase}`、payload 字段与成功/失败 `dialog.alert` 文案全部保持。预填后首屏 `totalCents === baseTotal`，`belowBase === false`，红字不显示且按钮可用；用户改成低于基准后仍显示红字并禁用。
- 不改 `TechRepairSections.jsx` / `RepairServiceDetail.jsx`（两处已传 `baseLaborCents`/`baseMaterialCents`，且已接受隐藏入口逻辑保持）；不改后端、路由、迁移、其他页面。

### 1.2 新增 render 测试（`frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`）

- 形态复用 `repair-service-adjust-baseline-3681.test.jsx`：vitest + jsdom + `@testing-library/react` 真实 `render(` / `fireEvent` / `waitFor` / `screen`；`afterEach` cleanup + unstub + restore mocks；`dialog.alert` spy；`fetch` stub 捕获 POST；每用例断言后 `process.stdout.write` 输出布尔 token（1/0）。
- `FORM 预填与数字约束` 用例：
  - 渲染 `<RepairServiceAdjustForm serviceId="svc-3719" baseLaborCents={20000} baseMaterialCents={3000} />`。
  - 断言新工时费输入 `value === '200'`、新物料费输入 `value === '30'`，且 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00` 可见 → `UI_PREFILL_VALUES=1`。
  - 断言首屏：`新总价（全量）` 行含 `¥230.00`、`本次增加` 行含 `+¥0.00`；不出现 `新总价不能低于原报价合计（¥230.00）`；`提交加价申请` 按钮 `disabled !== true` → `UI_NO_FIRST_OPEN_ERROR=1`。
  - 断言 H5 数字输入：两个金额输入 `getAttribute('type') === 'number'`、`getAttribute('min') === '0'`、`getAttribute('step') === '0.01'` → `UI_NUMERIC_CONSTRAINTS=1`。
  - 可证伪负例：内联 `const oldEmptyInitialBelow = 0 < 23000` 为 true（旧空初值会低于基准报错），而真实表单首屏无错 → 两者同时成立输出 `UI_PREFILL_NEGATIVE_RED=1` 并断言为 true。
  - 修改工时费 `250`、物料费 `60`：断言显示 `¥310.00` 与 `+¥80.00` → `UI_PREFILL_DELTA_UPDATE=1`；再改为 `150`/`60` 后出现 `新总价不能低于原报价合计（¥230.00）`、按钮 `disabled === true`、点击不产生 fetch 调用 → `UI_BELOW_STILL_BLOCKED=1`。
  - 零物料费夹具：渲染 `baseLaborCents={20000} baseMaterialCents={0}`，断言工时费输入 `'200'`、物料费输入 `''`、无首屏红字 → `UI_ZERO_MATERIAL_PREFILL=1`。
  - 零基准兼容夹具：渲染 `<RepairServiceAdjustForm serviceId="svc-3719-zero" />`，断言两个输入均为空串且无红字 → `UI_ZERO_BASE_NO_PREFILL=1`。
- `ENTRY 工作台/详情入口预填可达性` 用例（与真实生产入口同构）：
  - 工作台：mock `/repair-services?` 返回单条 `status='repairing'`、`quote_repair_cents=20000`、`quote_material_cents=3000`、`quote_status='pending'`、`adjusted_quote_cents=null` 的夹具；渲染 `<TechRepairSections />`，等 `发起加价`，点击展开表单；断言输入值 `'200'`/`'30'`、无红字 `新总价不能低于原报价合计`、`新总价（全量）` 含 `¥230.00` → `UI_WORKBENCH_PREFILL_NO_ERROR=1`。
  - 员工详情：写员工 token（`makeToken()`），mock `GET /api/user/repair-services/:id` 返回 `repair`（`status='repairing'`、`quote_repair_cents=20000`、`quote_material_cents=3000`、`quote_status='pending'`、`adjusted_quote_cents=null`、`repair_code='R3719S'`）；以 `MemoryRouter` `/repair-service-detail?order_id=...` 渲染 `<RepairServiceDetail />`，等待 `R3719S` 与 `发起加价`，点击展开；断言输入值 `'200'`/`'30'`、无首屏红字 → `UI_DETAIL_PREFILL_NO_ERROR=1`。
  - 已接受不回归由既有 `repair-service-adjust-baseline-3681.test.jsx` 回归覆盖（R2 断言 `UI_ACCEPTED_ENTRY_HIDDEN=1`）。

### 1.3 文档（Core Update，先文档后代码）

- 按 `## Core Update` 更新 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`（保留 #3622/#3662/#3681 原词与标签文案，新增 #3719 预填/首屏/数字输入/后端权威说明）；不改 `docs/spec/api/api.md` / `docs/cases/h5-weapp-differences.md` / `README.md`。

### 1.4 证据 runner（新增 `scripts/verify-3719.sh`）

- 结构复用 `scripts/verify-3681.sh` / `scripts/verify-lib.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3719`；末行 `verify_lib_finish 3719`；`verify_lib_dirty` 排除 `docs/evidence/3719` 与 `tmp`；支持 `r1` / `r2` / `r3` / `all`；重命令（vitest/eslint/build/go test）经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失/依赖缺失 exit 2 不得 PASS；后端测试设默认 `POSTGRES_HOST=127.0.0.1` / `POSTGRES_PORT=15433` / `POSTGRES_USER=tuneloop_user` / `POSTGRES_PASSWORD=trust`（沿用 `verify-3681.sh` 约定）；不运行全量 `npm run smoke` / 全量 `go test ./...`。
- `r1`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`；从 stdout 提取并 emit：`UI_PREFILL_VALUES`、`UI_NO_FIRST_OPEN_ERROR`、`UI_NUMERIC_CONSTRAINTS`、`UI_PREFILL_DELTA_UPDATE`、`UI_BELOW_STILL_BLOCKED`、`UI_ZERO_MATERIAL_PREFILL`、`UI_ZERO_BASE_NO_PREFILL`、`UI_WORKBENCH_PREFILL_NO_ERROR`、`UI_DETAIL_PREFILL_NO_ERROR`、`UI_PREFILL_NEGATIVE_RED` 均期望 `1`；按 vitest 退出码输出 `PREFILL_FORM_TEST_EXIT` 期望 `0`；写 `docs/evidence/3719/R1-prefill-form-render.txt`。
- `r2`：Node 22：① `./node_modules/.bin/eslint --no-ignore -f json -o <tmp-json> src/components/RepairServiceAdjustForm.jsx` 统计 `no-undef`，输出 `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`；② 定向 vitest `render(` 回归 8 文件：`repair-service-adjust-prefill-3719.test.jsx`、`repair-service-adjust-baseline-3681.test.jsx`、`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-service-detail-resume-preserve-h5-3721.test.jsx`、`repair-service-detail-resume-preserve-weapp-3721.test.jsx`，输出 `MOBILE_REGRESSION_EXIT=0`，且输出日志含 `UI_PREFILL_VALUES=1`、`UI_FULL_VALUE_COPY_VISIBLE=1`、`UI_ACCEPTED_ENTRY_HIDDEN=1` 时输出 `PREFILL_REGRESSION_INCLUDED=1`；③ `rm -rf dist-h5 dist-weapp` 后 fresh `npm run build:h5`（`MOBILE_H5_BUILD_EXIT=0`）、fresh `npm run build:weapp`（`MOBILE_WEAPP_BUILD_EXIT=0`）；④ weapp wxml 原生 HTML 探针排除 `base.wxml` 计数 `WEAPP_RAW_HTML_COUNT=0`；⑤ 文档静态断言：`docs/spec/ui/ui.md` 含 `#3719`、`预填`、`首屏`、`数字输入`、`min`、`step`、`新工时费（全量，含原价）`、`新总价不能低于原报价合计`、`已接受过加价` → `DOC_UI_PREFILL=1`；`docs/cases/repair-service.md` 含 `#3719`、`预填`、`首屏`、`数字输入`、`min`、`step`、`原报价：工时费`、`新总价（全量）` → `DOC_CASE_PREFILL=1`；文档断言命令退出码 `DOCS_CHECK_EXIT=0`；写 `docs/evidence/3719/R2-regression-build-docs.txt`。
- `r3`：`cd backend && go test ./handlers -run '^TestRepairService3681_' -count=1`，按退出码输出 `BACKEND_LOWER_BOUND_REGRESSION_EXIT=0`；写 `docs/evidence/3719/R3-backend-baseline-authority.txt`。
- `/work` 在 fix commit 后于干净 worktree 运行 `bash scripts/verify-3719.sh all` 刷新 R1–R3，生成 `docs/evidence/3719/plan.md`、`docs/evidence/3719/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3719/pre-ready-3719.json`（`pre-ready-check.sh` 持久 gate 报告）。

## 被翻转的既有断言

- 既有自动化测试断言不翻转、不修改：`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-adjust-baseline-3681.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-service-detail-resume-preserve-h5-3721.test.jsx`、`repair-service-detail-resume-preserve-weapp-3721.test.jsx` 均保持原样通过；无 base 的无参渲染因零值回填空串保持原初值语义。
- 文档口径补充（非冲突翻转）：`docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md` 追加 #3719 预填/首屏/数字约束口径，保留全部既有 #3681 词条。
- 负例红绿：基线旧实现（`laborYuan`/`materialYuan` 初值为空、无预填）使新测试首屏 `UI_PREFILL_VALUES=0`、`UI_NO_FIRST_OPEN_ERROR=0`、`UI_PREFILL_NEGATIVE_RED` 判定为旧空初值低于基准且真实表单有错（不满足同时成立），从而可证伪；H5 未改输入类型时 `UI_NUMERIC_CONSTRAINTS=0`。

## 角色 × 状态沙盘（前端可达性）

| 角色 / 状态 | 看到什么 | 可做操作 | 控件（H5/weapp 共用 Taro 组件，weapp 可见可点） | 期望 |
|---|---|---|---|---|
| 维修师/员工 / `repairing` | 原报价基准行、加价类型单选、说明输入、新工时费/新物料费（预填原报价值）、新总价（全量）、本次增加；低于基准时红字 | 选择必选/可选、编辑金额、提交加价申请、取消 | `View` 类型单选（可点）、`Textarea`、`Input`（H5 `type=number min=0 step=0.01`、weapp `type=digit`）、`Button`「提交加价申请」/「取消」 | 首屏预填 `200`/`30`、`¥230.00`/`+¥0.00`、无红字、按钮可用；编辑为低于 230 后红字且按钮禁用；编辑 ≥230 可提交（必填项仍校验）；均不发原生 HTML 标签 |
| 维修师/员工 / `repairing` + 已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空） | `已接受过加价，不能再次发起加价` | 无发起加价入口 | 无新增控件；入口隐藏逻辑不变 | 不显示 `发起加价`，显示禁止提示（#3681 回归） |
| 维修师/员工 / 工作台或详情 `repairing` 未接受加价 | 可点 `发起加价` 展开共享表单 | 点击展开/收起 | `Button`/`Text` 入口（Taro 组件） | 打开即预填原报价、首屏无错误，两入口一致 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享加价表单预填原报价/首屏无错误/数字输入约束/实时总价与本次增加/低于基准仍提示禁用/零值兼容 + 工作台与员工详情两入口预填可达性（真实 `render(` + `fireEvent` + `waitFor` + `screen`，含可证伪负例） | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`、`scripts/verify-3719.sh` | `bash scripts/verify-3719.sh r1`（Node 22 vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` + fetch stub） | 表单 `baseLaborCents=20000, baseMaterialCents=3000`（及 20000/0、0/0）；`TechRepairSections` 与 `RepairServiceDetail` repairing 夹具同报价 20000/3000 展开加价表单 | mobile H5 + weapp 共享 `.jsx`（jsdom 真实 DOM 渲染） | 预填 `200`/`30`、基准行可见（`UI_PREFILL_VALUES=1`）；首屏无红字、按钮可用、总价 `¥230.00`、本次增加 `+¥0.00`（`UI_NO_FIRST_OPEN_ERROR=1`）；H5 数字输入 `type=number`/`min=0`/`step=0.01`（`UI_NUMERIC_CONSTRAINTS=1`）；编辑 250/60 显示 `¥310.00`/`+¥80.00`（`UI_PREFILL_DELTA_UPDATE=1`）；改低于基准红字且禁用无请求（`UI_BELOW_STILL_BLOCKED=1`）；零物料/零基准兼容（`UI_ZERO_MATERIAL_PREFILL=1`、`UI_ZERO_BASE_NO_PREFILL=1`）；两入口预填无错误（`UI_WORKBENCH_PREFILL_NO_ERROR=1`、`UI_DETAIL_PREFILL_NO_ERROR=1`）；负例可证伪（`UI_PREFILL_NEGATIVE_RED=1`）；`PREFILL_FORM_TEST_EXIT=0` | `bash scripts/verify-3719.sh r1` → `docs/evidence/3719/R1-prefill-form-render.txt` |
| R2 移动端变更源文件 ESLint（`no-undef=0`）+ 8 个维修服务定向 render 回归（含 #3681 已接受隐藏与全量文案、#3622/#3662/#3657/#3661/#3721 双端保留）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 + #3719 文档静态契约（先改文档生效） | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`、`scripts/verify-3719.sh`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md` | `bash scripts/verify-3719.sh r2`（Node 22 ESLint JSON 统计 `no-undef` + 8 文件定向 vitest `render(` 回归 + fresh `npm run build:h5` + fresh `npm run build:weapp` + wxml 原生标签 grep + 文档 grep 断言） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用；文档与代码均更新 | mobile H5 + weapp 构建产物 + 文档（DOM render 回归 + 静态契约） | `MOBILE_ESLINT_EXIT=0`、`MOBILE_ESLINT_UNDEF=0`、`MOBILE_REGRESSION_EXIT=0`、`MOBILE_H5_BUILD_EXIT=0`、`MOBILE_WEAPP_BUILD_EXIT=0`、`WEAPP_RAW_HTML_COUNT=0`、`PREFILL_REGRESSION_INCLUDED=1`（含 `UI_PREFILL_VALUES=1`/`UI_FULL_VALUE_COPY_VISIBLE=1`/`UI_ACCEPTED_ENTRY_HIDDEN=1`）、`DOC_UI_PREFILL=1`、`DOC_CASE_PREFILL=1`、`DOCS_CHECK_EXIT=0` | `bash scripts/verify-3719.sh r2` → `docs/evidence/3719/R2-regression-build-docs.txt` |
| R3 后端权威下限校验回归（本单不改后端）：既有 #3681 后端定向测试证明 40002 低于原报价合计仍拒绝、等于允许、旧 payload 拒绝、单项低于总价允许、已接受后 40900 等全部通过 | `scripts/verify-3719.sh`、`docs/evidence/3719/R3-backend-baseline-authority.txt` | `bash scripts/verify-3719.sh r3`（`cd backend && go test ./handlers -run '^TestRepairService3681_' -count=1`） | fix commit 后；backend 模块；测试 DB 可用（POSTGRES_HOST/PORT/USER/PASSWORD 默认约定）；前端预填与后端校验权威并存 | backend handlers（Go 定向测试） | `BACKEND_LOWER_BOUND_REGRESSION_EXIT=0`；下限 40002、40900、首轮允许、旧 payload 下限、可选拒绝重试全部保持通过；后端生产文件零改动 | `bash scripts/verify-3719.sh r3` → `docs/evidence/3719/R3-backend-baseline-authority.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` 验证共享表单首屏预填/无错/数字约束/实时值/下限禁用/零值兼容与两入口可达性，含可证伪负例 |
| R2 | command+render+static | ESLint 源文件 + 8 个定向 vitest `render(` 回归 + fresh 双端构建 + wxml 探针 + 文档静态契约 |
| R3 | command | 既有后端 `TestRepairService3681_*` 定向回归，证明 40002/40900 后端权威未被放松 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `RepairServiceAdjustForm` base `20000/3000`（基准 23000）；零物料 `20000/0`；零基准无 props；编辑输入 `250/60`（31000）、`150/60`（21000）；工作台夹具 `status='repairing'`, `quote_repair_cents=20000`, `quote_material_cents=3000`, `quote_status='pending'`, `adjusted_quote_cents=null`；员工详情同报价夹具 `repair_code='R3719S'` + 员工 `makeToken()`；内联旧空初值负例 `0 < 23000` | `bash scripts/verify-3719.sh r1`（vitest jsdom 真实 `render(` `RepairServiceAdjustForm` / `TechRepairSections` / `RepairServiceDetail` + `fireEvent`/`waitFor`/`screen` + fetch stub） | `docs/evidence/3719/R1-prefill-form-render.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；`PREFILL_FORM_TEST_EXIT=0` `UI_PREFILL_VALUES=1` `UI_NO_FIRST_OPEN_ERROR=1` `UI_NUMERIC_CONSTRAINTS=1` `UI_PREFILL_DELTA_UPDATE=1` `UI_BELOW_STILL_BLOCKED=1` `UI_ZERO_MATERIAL_PREFILL=1` `UI_ZERO_BASE_NO_PREFILL=1` `UI_WORKBENCH_PREFILL_NO_ERROR=1` `UI_DETAIL_PREFILL_NO_ERROR=1` `UI_PREFILL_NEGATIVE_RED=1`；language 精确断言 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、`新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`全量，如 250`、`全量，如 30`、`新总价（全量）`、`本次增加`、`+¥0.00`、`¥230.00`、`¥310.00`、`+¥80.00`、`新总价不能低于原报价合计（¥230.00）`、`发起加价`；输入值 `200`/`30`、属性 `type=number`/`min=0`/`step=0.01` | 首屏仍空初值 → `UI_PREFILL_VALUES=0`、`UI_NO_FIRST_OPEN_ERROR=0`（红字/禁用出现）；未预填或预填值错误；H5 仍 `type=digit` 且无 min/step → `UI_NUMERIC_CONSTRAINTS=0`；编辑后总价/本次增加不更新 → `UI_PREFILL_DELTA_UPDATE=0`；低于基准仍可提交或按钮不禁用 → `UI_BELOW_STILL_BLOCKED=0`；零物料被填成 0 或零基准报错 → 对应 token 0；工作台/详情入口未传 base 或未预填 → 对应 token 0；旧空初值负例不成立 → `UI_PREFILL_NEGATIVE_RED=0`；vitest 非 0 → `PREFILL_FORM_TEST_EXIT=1` |
| R2 | fix commit 后干净工作树；Node 22；源文件 `RepairServiceAdjustForm.jsx`；定向 8 个测试文件；fresh `dist-h5`/`dist-weapp`；更新后的 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md` | `bash scripts/verify-3719.sh r2`（ESLint JSON 统计 `no-undef` + 定向 vitest `render(` 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 原生标签 grep + 文档 grep 静态断言） | `docs/evidence/3719/R2-regression-build-docs.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PREFILL_REGRESSION_INCLUDED=1` `DOC_UI_PREFILL=1` `DOC_CASE_PREFILL=1` `DOCS_CHECK_EXIT=0`；文档含 `#3719`、`预填`、`首屏`、`数字输入`、`min`、`step`、既有 #3681 文案词 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>`；回归未包含 #3719 或 #3681 断言（缺 `UI_PREFILL_VALUES=1`/`UI_FULL_VALUE_COPY_VISIBLE=1`/`UI_ACCEPTED_ENTRY_HIDDEN=1`）；ui.md 或 cases 缺 #3719 预填/首屏/数字输入/min/step 词；#3681 已接受隐藏或 3721 表单保留回归失败；以全量 `npm run smoke` 作为行级命令（不允许，由批次 gate 承担）→ 对应 token 反向 |
| R3 | fix commit 后；backend 模块；测试 DB 可用（POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433 POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust 默认约定）；既有 `TestRepairService3681_*` 夹具（报价 20000/3000 基准 23000，下限/等值/旧 payload/单项低/可选拒绝重试/已接受 40900） | `bash scripts/verify-3719.sh r3`（`cd backend && go test ./handlers -run '^TestRepairService3681_' -count=1`，经 heavy-run host 锁） | `docs/evidence/3719/R3-backend-baseline-authority.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_LOWER_BOUND_REGRESSION_EXIT=0`；测试输出含 `ADJ_BASELINE_BELOW_REJECTED=1` `ADJ_BASELINE_EQUAL_ALLOWED=1` `ADJ_SECOND_AFTER_ACCEPT_REJECTED=1` 等既有通过标记（不要求新增 token） | 后端 40002 下限被放松（低于基准被接受）、等于基准被误拒、旧 payload 下限绕过、已接受后再次 adjust 被接受、可选拒绝后不能重试 → go test 非 0 或 `BACKEND_LOWER_BOUND_REGRESSION_EXIT=1`；本单修改 `backend/**` 生产文件导致语义变化（范围外）→ 不允许 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3719`；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 11 个 token；R2 10 个 token；R3 1 个 token）。
- ID set：R1 tokens = `PREFILL_FORM_TEST_EXIT`、`UI_PREFILL_VALUES`、`UI_NO_FIRST_OPEN_ERROR`、`UI_NUMERIC_CONSTRAINTS`、`UI_PREFILL_DELTA_UPDATE`、`UI_BELOW_STILL_BLOCKED`、`UI_ZERO_MATERIAL_PREFILL`、`UI_ZERO_BASE_NO_PREFILL`、`UI_WORKBENCH_PREFILL_NO_ERROR`、`UI_DETAIL_PREFILL_NO_ERROR`、`UI_PREFILL_NEGATIVE_RED`；R2 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`PREFILL_REGRESSION_INCLUDED`、`DOC_UI_PREFILL`、`DOC_CASE_PREFILL`、`DOCS_CHECK_EXIT`；R3 tokens = `BACKEND_LOWER_BOUND_REGRESSION_EXIT`。
- language：用户面中文文案逐字断言 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、`新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`新总价（全量）`、`本次增加`、`+¥0.00`、`¥310.00`、`+¥80.00`、`新总价不能低于原报价合计（¥230.00）`、`发起加价`；文档断言关键原词 `#3719`、`预填`、`首屏`、`数字输入`、`min`、`step`、`新工时费（全量，含原价）`、`新总价（全量）`、`新总价不能低于原报价合计`、`已接受过加价`。
- derived values：预填初值 20000 分→`200`、3000 分→`30`；初值 total 23000 分→`¥230.00`、delta 0→`+¥0.00`；编辑 250/60→25000+6000=31000 分→`¥310.00`、delta 8000 分→`+¥80.00`；低于基准 150/60→21000 < 23000 红字与禁用；零值 base 不回填（`''`）；属性 `type=number`、`min=0`、`step=0.01`；token 均为 1，退出码 0。
- title/section order：R1 先断言打开即预填与无首屏错误，再断言数字约束与实时更新，再断言修改到低于基准后红字/禁用，再断言两入口展开后预填无错；R2 先 ESLint/回归再 fresh 双端构建与 wxml 探针最后文档静态；R3 单独后端定向测试。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3719` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3719/R1-prefill-form-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3719/R2-regression-build-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3719/R3-backend-baseline-authority.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3719.sh r1` | `docs/evidence/3719/R1-prefill-form-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PREFILL_FORM_TEST_EXIT=0` `UI_PREFILL_VALUES=1` `UI_NO_FIRST_OPEN_ERROR=1` `UI_NUMERIC_CONSTRAINTS=1` `UI_PREFILL_DELTA_UPDATE=1` `UI_BELOW_STILL_BLOCKED=1` `UI_ZERO_MATERIAL_PREFILL=1` `UI_ZERO_BASE_NO_PREFILL=1` `UI_WORKBENCH_PREFILL_NO_ERROR=1` `UI_DETAIL_PREFILL_NO_ERROR=1` `UI_PREFILL_NEGATIVE_RED=1`（vitest `render(` 真实 DOM 断言） | 同左 | 首屏仍空初值红字/禁用（`UI_PREFILL_VALUES=0`/`UI_NO_FIRST_OPEN_ERROR=0`）；H5 仍 `type=digit` 无 min/step（`UI_NUMERIC_CONSTRAINTS=0`）；编辑后总价/本次增加不更新；低于基准仍可提交；零值 base 填 `0` 或报错；两入口未预填；负例不红；vitest 非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3719.sh r2` | `docs/evidence/3719/R2-regression-build-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PREFILL_REGRESSION_INCLUDED=1` `DOC_UI_PREFILL=1` `DOC_CASE_PREFILL=1` `DOCS_CHECK_EXIT=0`（含 8 文件定向 vitest `render(` 回归与文档静态契约断言） | 同左 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；回归未包含 #3719 或 #3681 断言；ui.md/cases 缺 #3719 预填/首屏/数字输入/min/step 词或 #3681 已接受隐藏/3721 保留回归失败；以全量 `npm run smoke` 作为行级命令 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3719.sh r3` | `docs/evidence/3719/R3-backend-baseline-authority.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_LOWER_BOUND_REGRESSION_EXIT=0`（既有 `TestRepairService3681_` 定向回归证明 40002/40900 后端权威） | 同左 | 后端 40002 下限被放松、等于基准被误拒、旧 payload 下限绕过、已接受后再次 adjust 被接受、可选拒绝后不能重试；或本单修改 `backend/**` 生产文件 → 后端定向回归非 0 或 `BACKEND_LOWER_BOUND_REGRESSION_EXIT=1` | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3719 正文（Owner 2026-12-24 预生产 1.0.145 复测 #3681，表单首开红字/`新总价 ¥0.00`/`本次增加 -¥230.00`）；② 表单实现 = `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:34-52,137-163`；③ 两调用方传 base = `frontend-mobile/src/components/TechRepairSections.jsx:371-378`、`frontend-mobile/src/pages/RepairServiceDetail.jsx:1086-1093`；④ 共享金额换算 = `frontend-mobile/src/utils/money.js`（`toYuan`/`formatCents`/`yuanToCents`）；⑤ 跨端输入模式 = `frontend-mobile/src/platform/browser.js` / `index.weapp.js` 的 `env.isMiniProgram` 与既有 `type={env.isMiniProgram ? 'digit' : 'number'}` 用法；⑥ 后端权威校验 = `backend/handlers/repair_service.go` 的 `repairServiceOriginalTotal`/`repairServiceHasAcceptedAdjust` 与 `backend/handlers/repair_service_adjust_baseline_3681_test.go`；⑦ 文档权威 = `docs/spec/ui/ui.md:3652`、`docs/cases/repair-service.md:158,265`、`docs/spec/api/api.md:5327-5338`；⑧ 证据框架 = `scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/verify-3681.sh`、`scripts/verify-3721.sh`；⑨ 测试框架 = `frontend-mobile/vitest.config.js`（jsdom + `@tarojs/components` → `src/taro-shim.js`；`@tarojs/taro` → `scripts/page-smoke/taro-stub.js`）。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认工作树基于当前 `origin/develop`（含 #3681 已合并实现与 #3721 表单保留）；`git grep -n "laborYuan\|materialYuan\|baseLaborCents" frontend-mobile/src/components/RepairServiceAdjustForm.jsx` 复核当前空初值与 props 存在；`git grep -n "新工时费（全量，含原价）" docs/spec/ui/ui.md docs/cases/repair-service.md` 复核文档仍缺 #3719 预填口径；若代码/文档已被他单改动（如 #3720 修改物流费同时触碰本文件）则按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，本单不新增/不修改路由与 payload）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/adjust` | `backend/main.go` 注册；`RepairServiceHandler.Adjust` | 表单提交目标（既有路径、字段与成功/错误处理不变；后端 40002 下限权威保持） |
| `GET /api/user/repair-services/:id` | `backend/main.go` 注册；`RepairServiceHandler.Get` | 员工详情页夹具读取维修单（既有读取入口不变，提供 `quote_repair_cents`/`quote_material_cents` 用于预填） |
| `GET /api/repair-services` | `backend/main.go` 注册；维修服务工作台列表 | 工作台 `TechRepairSections` 夹具读取 repairing 列表（既有入口不变，提供原报价字段用于预填） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3719/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `npm`、`vitest`、`eslint`、`go`、`make`、全量 pre-ready，未创建 worktree；工具盲区：jsdom 不执行真实浏览器数字键盘/微信真机输入，R1 用真实 `render(`/`fireEvent` DOM 断言预填、首屏无错、属性与实时值，R2 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底，真机/预生产人工复测归部署侧验收（Out of Scope）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 预填口径：打开表单用当前原报价 `baseLaborCents`/`baseMaterialCents` 预填新工时费/新物料费（元字符串；`>0` 才填，0/缺失保持空串）；仅首次挂载初始化，不随 props 变化覆盖用户输入（兼容 #3721 静默刷新保留）；初始 `新总价（全量）= 原报价`、`本次增加=+¥0.00`、无首屏红字 | Architect（依 Issue 第 1、4 点与 #3721 保留语义） | 已锁定：R1 `UI_PREFILL_VALUES=1`/`UI_NO_FIRST_OPEN_ERROR=1`/`UI_ZERO_MATERIAL_PREFILL=1`/`UI_ZERO_BASE_NO_PREFILL=1`/`UI_WORKBENCH_PREFILL_NO_ERROR=1`/`UI_DETAIL_PREFILL_NO_ERROR=1`；R2 既有 #3721/#3681 回归 | 若需在 props 变化时重置用户输入 → 回 Architect 并核对 #3721 回归，不擅自覆盖 |
| D2 数字输入与下限：H5 `type=number` + `min=0` + `step=0.01` + `inputMode=decimal`，weapp `type=digit`；保持既有 `belowBase` 红字 `新总价不能低于原报价合计（¥X）` + 按钮禁用 + `submit()` 守卫（仅用户修改后低于基准才触发，不在首屏报错）；单项低于原报价仅提示不拦截不变 | Architect（依 Issue 第 2 点与 #3681 既有行为） | 已锁定：R1 `UI_NUMERIC_CONSTRAINTS=1`/`UI_BELOW_STILL_BLOCKED=1`/`UI_PREFILL_NEGATIVE_RED=1`；R2 fresh weapp 构建与 wxml 探针 | 若发现 Taro `number`/`digit` 在目标端不可用 → 改由平台层检查并回报 plan_gap，不放松下限 |
| D3 后端权威：不改 `backend/**` 生产与测试文件；保留 40002 下限校验与 40900 已接受守卫；R3 跑既有 `TestRepairService3681_` 定向回归证明未被放松 | Architect（依 Issue 第 3 点） | 已锁定：R3 `BACKEND_LOWER_BOUND_REGRESSION_EXIT=0` | 若后端测试基线失败 → 先区分基线/环境根因，不以改后端语义绕过 |
| D4 文案与入口：保留 #3681 全部标签/基准/总价/本次增加/红字/已接受隐藏原文；新增说明只追加预填、首屏无错、数字输入（H5 `type=number` / weapp `type=digit`、`min=0`/`step=0.01`）；不改 `TechRepairSections.jsx`/`RepairServiceDetail.jsx` 入口逻辑 | Architect | 已锁定：R1 文案断言与两入口 token；R2 `UI_ACCEPTED_ENTRY_HIDDEN=1`/`UI_FULL_VALUE_COPY_VISIBLE=1` 与文档 token | 任何文案/入口变化需同步计划与测试 |
| D5 文档先行与语义权威：采用 `target_semantics`（Issue #3719 为目标口径；旧文档为 `historical_baseline` 对照）；`[Core Update Required]` 更新 `docs/spec/ui/ui.md` 与 `docs/cases/repair-service.md`；不改 `docs/spec/api/api.md`（API 无变）与 `docs/cases/h5-weapp-differences.md`（用户可见等价） | Architect | 已锁定：R2 `DOC_UI_PREFILL=1`/`DOC_CASE_PREFILL=1`；`docs/spec/api/api.md` 现有 #3681 错误条目保留 | 文档未先改 → `/work` 不进入代码实现（Core Update 为前置步骤） |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG enhancement`/`status:todo`/`size:S`/`agent:node-opencode-s20-p20-ff7298` 为宽泛/流程/规模/占用标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已读取 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md` | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：不改 `TechRepairSections.jsx`/`RepairServiceDetail.jsx`/后端/路由/迁移/PC/其它维修流程；不修改既有测试文件；不运行全量 `go test ./...`/`npm run smoke` 作为行级证据（批次 gate 承担）；不执行预生产发布、真机/浏览器人工验收 | Architect（依 Issue 最小增强范围） | 已锁定：Out of Scope 逐项列出；R1–R3 行级证据 | 发现阻塞项回 Architect 扩展计划 |

## Out of Scope

- 不修改 `TechRepairSections.jsx`、`RepairServiceDetail.jsx`（两处已正确传 base 且已接受隐藏入口保持；不改其布局/入口/其他表单）。
- 不修改后端生产/测试代码、API 路由/payload/响应/错误码/结算语义、数据库迁移与历史数据；不修改 `RepairServiceQuoteForm.jsx`、`MyRepairs.jsx`、PC 后台、其它维修流程。
- 不修改既有测试文件断言的既有语义（`repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx`、`repair-service-adjust-baseline-3681.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-service-detail-resume-preserve-h5-3721.test.jsx`、`repair-service-detail-resume-preserve-weapp-3721.test.jsx` 仅作为 R2 定向回归运行）。
- 不新增/修改 API 路由、页面、weapp 薄壳、`app.config.ts`；不新增平台专属/本机专属文件；不改 `docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无用户可见差异）、`docs/spec/api/api.md`（API 无变）、`README.md`（无相关描述）。
- 不新增原生 HTML 交互/媒体标签、weapp 样式禁区类（`space-y/x`、分数类、新增变体/透明度/任意值类）；不修改 taro-shim 全局 Input 行为（仅在共享表单使用 `env.isMiniProgram` 分支）。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）；不执行预生产发布/部署、真实微信真机/H5 人工复测（部署侧人工验收另走 accept 后 `ops-followup.sh` 清单）。

### Workload

- Size: S
- Basis: 1 个前端共享组件源文件（预填初值 + 数字输入 props 最小改动）+ 1 个新 render 测试文件 + 1 个证据 runner（3 行合同、3 个证据产物）+ 2 份文档补充（ui.md/cases）；无后端/路由/迁移/外部依赖，无既有断言翻转
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`
- `scripts/verify-3719.sh`

文档（Core Update）：

- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`

证据产物：

- `docs/evidence/3719/plan.md`
- `docs/evidence/3719/R1-prefill-form-render.txt`
- `docs/evidence/3719/R2-regression-build-docs.txt`
- `docs/evidence/3719/R3-backend-baseline-authority.txt`
- `docs/evidence/3719/evidence.json`
- `docs/evidence/3719/pre-ready-3719.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*


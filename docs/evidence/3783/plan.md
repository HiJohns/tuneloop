## Accepted Plan (Rev 1)

Issue: #3783 — [Follow-up of #3009] [UX][PC] 员工乐器详情禁用提示应引导至 H5/小程序而非切换顾客身份
Checks-Index: v1
Tags: enhancement, frontend-ux, doc

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo" --files "frontend-pc/src/services/errorMessages.js,frontend-pc/src/pages/InstrumentDetailUser.jsx,frontend-pc/tests/staffOrderPcCopy-3783.test.mjs,frontend-pc/tests/staffOrderPcWiring-3783.test.mjs,frontend-pc/tests/staffOrderMessage-2998.test.mjs,scripts/verify-3783.sh,docs/spec/ui/ui.md,docs/evidence/3783/plan.md,docs/evidence/3783/R1-pc-copy.txt,docs/evidence/3783/R2-wiring-static.txt,docs/evidence/3783/R3-docs-disposition.txt,docs/evidence/3783/R4-lint-build.txt,docs/evidence/3783/evidence.json,docs/evidence/3783/pre-ready-3783.json" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`WARN:CHECK_UNKNOWN_TAG status:todo`（流程/性质标签，不是 checks 模块，登记于 Decision Lock D8，不静默忽略）。
> * `WARN:CHECK_CAP dropped=...` 未选模块不打开；按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`：本单不新增/修改 API 端点、请求体、响应结构或持久化模型（`api-path-check` / `contract-check` 的强检查项为不适用）；`frontend-ui-interaction-check` / `render-smoke-check` 由 R2 源码接线断言 + 既有 `#2998` 门控接线回归承担（`frontend-pc` 无 jsdom/vitest，见 D6）；`frontend-diag` 不触发（无 JS 运行时错误/Console/白屏）；`i18n-scan` 不新增 locale 分支，文案唯一 owner 仍为 `services/errorMessages.js`；`presentation-contract` 仅修改一个既有 PC 文案 owner，无 section/locale/export 体系扩展；其余未选模块不触发。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `nl` / `sed` / selector / `plan-lint.sh`），未运行 `node` / `npm` / `eslint` / `vite build` / `go build` / 全量 pre-ready，未创建 worktree；运行期/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/ui/ui.md` §3.30（PC 员工禁用提示口径）；详见 `## Core Update`。

## 0. 现状核对（只读，baseline `origin/develop` @ `d0a1aad41`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | PC 侧 `ERROR_CODE_MAP[40312]` 为「员工账户不支持下单，请切换到顾客身份后使用」 | `frontend-pc/src/services/errorMessages.js:31` | 缺陷文案本体：PC 后台不提供顾客登录，提示引导到不可达路径 |
| F2 | `/instruments/:id` 员工态禁用「立即租赁」并在按钮下方显示 `staffBlockedHint`（`ERROR_CODE_MAP[40312]`）；`handleRent` 守卫先于 `POST /api/user/orders` | `frontend-pc/src/pages/InstrumentDetailUser.jsx:14-18,66-71,242-261` | 门控/禁用行为需**保留**（Issue 明确要求） |
| F3 | `catch` 经 `userFacingErrorMessage(error, '创建订单失败')` 透传 `ApiError.message`；40312 响应在传输层经 `resolveErrorMessage` 解析 | `frontend-pc/src/pages/InstrumentDetailUser.jsx:104-108`；`frontend-pc/src/services/apiError.js:52-64` | 兜底出口需继续使用，且 PC 不能把后端旧中文串原样显示成「切换到顾客身份」 |
| F4 | PC 解析层 L1 `ERROR_MESSAGE_MAP` 先于 L2 中文透传；`resolveErrorCore` 顺序为 message_map → human_message → code_map → fallback | `frontend-pc/src/services/errorMessages.js:162-191` | 可把后端 40312 固定旧中文串在 PC `ERROR_MESSAGE_MAP` 映射到新 PC 文案，不改解析层顺序 |
| F5 | 后端两个下单入口对员工上下文固定返回 `403 + 40312 + 旧中文文案`；移动端 `ERROR_CODE_MAP[40312]` 与页面阻断文案也为旧口径 | `backend/handlers/user_rental.go:535-541,1138-1144`；`frontend-mobile/src/services/errorMessages.js:33` | 后端门控与移动端口径**保持不变**（Issue：保留门控、不改移动下单能力） |
| F6 | 既有 `#2998` 测试 `staffOrderMessage-2998.test.mjs:57-65` 断言 PC 与 mobile 的 40312 字面量逐字相同 | `frontend-pc/tests/staffOrderMessage-2998.test.mjs:57-66` | 与本单「PC 引导 H5/微信小程序」目标冲突 → 按语义变更规范翻转该断言（见翻转清单） |
| F7 | `docs/spec/ui/ui.md` §3.30 当前写明 PC 员工可见形态为旧 40312 文案 | `docs/spec/ui/ui.md:4606-4621` | 核心文档需同步新 PC 口径 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| 优化 PC 员工禁用提示文案/交互口径，不提示「切换到顾客身份」 | PC `ERROR_CODE_MAP[40312]` 改为唯一新文案 `员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁`（single owner 仍为 `frontend-pc/src/services/errorMessages.js`）；按钮禁用态与按钮下方 Alert 保留 |
| 示例方向：引导至 H5/小程序（或隐藏/说明下单入口） | 采用文案方案（Issue 首选项），不隐藏按钮、不新增不可验证外链/跳转；文案明确「不支持在 PC 后台下单」+「使用 H5 或微信小程序以顾客身份租赁」 |
| 保留后端 `POST /api/user/orders` 员工门控 | 不改后端 handler/测试/message；R2 静态断言两个入口（单件 + `/batch`）仍先于落库返回 40312，R3 断言 `docs/spec/api/api.md` 后端固定文案契约不变 |
| 保留按钮禁用行为 | 保留 `disabled={instrument.stock_status !== 'available' || staffBlocked}`、Alert、`handleRent` 前置守卫（均先于 `POST`）；R2 静态接线断言 |
| 不改顾客域 PC/移动下单能力 | 不改移动端页面/错误码表/后端门控/传输层/报价与下单逻辑；R1 断言 mobile 40312 文案保持原值，R2 断言 mobile 页面阻断文案未变 |

## 变更设计（实现前锁定）

### D1 PC 侧 40312 文案单一 owner 收敛为 H5/小程序引导

- `frontend-pc/src/services/errorMessages.js`：
  - 新增模块内常量 `PC_STAFF_ORDER_BLOCKED_MESSAGE = '员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁'`（单一字面量 owner，`ERROR_CODE_MAP[40312]` 与 `ERROR_MESSAGE_MAP` 均引用该常量，禁止页面重复字面量）。
  - `ERROR_CODE_MAP[40312]` 改为 `PC_STAFF_ORDER_BLOCKED_MESSAGE`（PC-only map；不回改 mobile）。
  - 在 `ERROR_MESSAGE_MAP` 增加精确键 `'员工账户不支持下单，请切换到顾客身份后使用': PC_STAFF_ORDER_BLOCKED_MESSAGE`（注释指向 #3783 / #2964）：后端 40312 仍返回旧中文串，PC 解析层 L1 `message_map` 先于 L2 `human_message`，命中后 PC catch 仍显示新 PC 文案，避免绕过前置守卫时回吐不可达引导。
  - 不改变 `resolveErrorCore` 层序、不新增 code、不修改 `apiError.js`、不改其他错误码。

### D2 `InstrumentDetailUser.jsx` 保持门控结构，仅同步文案注释

- 页面仍使用 `const staffBlockedHint = ERROR_CODE_MAP[40312]`（唯一文案来源，页面不写中文字面量）；
- 保留：`staffBlocked` 判据（`isStaffRole(getToken())`）、按钮禁用条件、Alert `data-testid="staff-order-blocked-hint"`、`handleRent` 首部守卫、`catch` 的 `userFacingErrorMessage(error, '创建订单失败')`；
- 仅更新组件内注释：文案口径改为「PC 后台引导 H5/微信小程序（#3783）」，不引入任何「切换顾客身份」旧串。
- 不改按钮文案「立即租赁 / 暂不可租」、报价 Modal、`POST` 载荷与路由。

### D3 后端/移动端保持不动（契约边界）

- `backend/handlers/user_rental.go` 单件 `CreateOrder` 与 `BatchCreateOrder` 的 `middleware.IsStaffContext` 门控、40312 状态码、旧中文固定 message 全部不变；
- `backend/handlers/user_rental_2964_test.go:138` 断言不变；
- `frontend-mobile/src/services/errorMessages.js:33` 与 mobile 页面员工阻断文案不变；`docs/spec/api/api.md` 的 40312 后端契约不变（R3 断言）；
- 不在本单改 `docs/cases/h5-weapp-differences.md`（PC 文案收敛不引入 H5↔weapp 新差异）。

### D4 测试与证据策略（纯函数 + 静态接线 + 构建）

- 新增 `frontend-pc/tests/staffOrderPcCopy-3783.test.mjs`（`node --test` 纯函数）：R1 —— PC 40312 精确文案、含 PC后台/H5/微信小程序、不含「切换到顾客身份」、无 ASCII 长串泄漏、空 message 走 code_map、后端旧中文 message 经 L1 `message_map` 映射新 PC 文案、mobile 40312 字面量保持不变；内置负例（旧文案片段必须判红）。
- 新增 `frontend-pc/tests/staffOrderPcWiring-3783.test.mjs`（`node --test` 源码结构断言）：R2 —— 页面使用 `ERROR_CODE_MAP[40312]`、按钮禁用保留、Alert 保留、守卫先于 `POST /api/user/orders`、catch 使用 `userFacingErrorMessage`、页面无旧串；后端两个 40312 门控仍在；mobile 阻断文案保持；内置三条注入负例（旧字面量提示 / 删 Alert / 删守卫）必须判红。
- 翻转 `frontend-pc/tests/staffOrderMessage-2998.test.mjs:57-66` 的跨端口径断言（见「既有旧断言翻转清单」）；`staffOrderGateWiring-2998.test.mjs` 等其余既有断言保持不变；`scripts/verify-2998.sh` 与 `docs/evidence/2998/**` 历史证据冻结不改。
- 新增 `scripts/verify-3783.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3783`；`verify_lib_finish 3783` 收尾；支持 `r1|r2|r3|r4|all`；重命令 `npx eslint` / `npm run build` 经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22 探测，缺失 exit 2；产物仅写 `docs/evidence/3783/R*.txt`）：
  - r1 → `docs/evidence/3783/R1-pc-copy.txt`（`node --test tests/staffOrderPcCopy-3783.test.mjs tests/staffOrderMessage-2998.test.mjs`，收集 R1_* token）；
  - r2 → `docs/evidence/3783/R2-wiring-static.txt`（`node --test tests/staffOrderPcWiring-3783.test.mjs`，收集 R2_* token）；
  - r3 → `docs/evidence/3783/R3-docs-disposition.txt`（只读 Node 静态审计 `docs/spec/ui/ui.md` §3.30、`docs/spec/api/api.md`、mobile 文档口径，输出 R3_* token）；
  - r4 → `docs/evidence/3783/R4-lint-build.txt`（改动源文件 eslint + `frontend-pc` `npm run build`，输出 R4_* token）；
  - `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3783.sh all` 生成全部产物与 `verify_lib_finish` 对账，再生成 `docs/evidence/3783/evidence.json`（schema v1，`dirty=false`，`commit` 为最新 fix commit，`build` 含短码，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3783/pre-ready-3783.json`（持久 gate 报告）。

### D5 文档口径同步（Core Update）

更新 `docs/spec/ui/ui.md` §3.30：PC 员工可见形态的文案改为新 PC 文案，并注明单一 owner 仍为 `services/errorMessages.js`、移动端与后端既有旧口径保持不变；§3.32 的「沿用 §3.30 门控」保持有效（可补一句「PC 提示引导 H5/微信小程序」）。`docs/spec/api/api.md` 不变（后端仍返回固定旧中文 message，仅 PC 前端展示层收敛）。

## Core Update

[Core Update Required] —— 本单只更新 PC 前端展示文案与对应 UI 规格；后端门控/移动端口径不变。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §3.30「员工可见形态」第 1 条写 PC 员工看到「员工账户不支持下单，请切换到顾客身份后使用」 | 该条改为 `ERROR_CODE_MAP[40312]` 新文案「员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁」；补充：PC 文案单一 owner 为 `frontend-pc/src/services/errorMessages.js`（含 `ERROR_CODE_MAP` 与后端旧中文 message 的 PC 映射）；移动端/后端既有文案保持不变；`handleRent` 守卫与按钮禁用保留；§3.32 员工身份行补充 PC 提示引导 H5/微信小程序 | 核心 UI 规格必须与 PC 可观察行为一致，消除「PC 引导切换顾客身份」的不可达文案 |

## 既有旧断言翻转清单（强制）

| 文件:行 | 旧断言/夹具 | 新期望 | 理由 |
|---|---|---|---|
| `frontend-pc/tests/staffOrderMessage-2998.test.mjs:57-66` | 断言 `ERROR_CODE_MAP[40312]` 与 mobile `errorMessages.js` 的 `40312:` 字面量逐字相同（`R3_PC_MOBILE_PARITY=1`） | 改为断言跨端**有分工**：PC 文案为新的 PC 后台/H5/微信小程序引导且不含「切换到顾客身份」；mobile 40312 仍为旧串（不再断言两端逐字相等）；保留 403 → ApiError → resolver 与兜底边界断言 | #3783 / #3009 Owner 验收反馈：PC 后台不允许顾客登录，PC 与移动端提示必须分化；后端与移动端口径不变 |
| `scripts/verify-2998.sh` / `docs/evidence/2998/**` | 历史 `#2998` 证据与 runner（pinned fix commit `86e63f0a3`，含旧跨端一致 token） | **不翻转/不修改**：作为历史交付归档；本单新证据由 `scripts/verify-3783.sh` 独立承载 | 历史证据不可篡改；新语义由 #3783 计划与 runner 锁定 |
| `frontend-pc/tests/staffOrderGateWiring-2998.test.mjs` | 断言 `ERROR_CODE_MAP[40312]` 接线、按钮禁用、Alert、守卫先于 POST、catch 用 resolver、无裸 `message.error('创建订单失败')` | **保持**（本单不改这些接线与断言；新 R2 测试另加 `#3783` 旧串/负例守卫） | #2998 门控结构保留；仅文案变化 |

## Input Truth & Tool Preflight

- **Source of truth**：
  1. PC 文案唯一 owner = `frontend-pc/src/services/errorMessages.js`（`ERROR_CODE_MAP[40312]` / `ERROR_MESSAGE_MAP`）；
  2. PC 下单门控接线 = `frontend-pc/src/pages/InstrumentDetailUser.jsx`（`isStaffRole(getToken())`、`ERROR_CODE_MAP[40312]`、`disabled`、`handleRent` 守卫、`userFacingErrorMessage`）；
  3. 身份判据 = `frontend-pc/src/utils/role.js::isStaffRole`（镜像 `backend/middleware/iam.go::IsStaffContext`）；
  4. 后端契约 = `backend/handlers/user_rental.go:535-541,1138-1144`（`POST /api/user/orders` 与 `POST /api/user/orders/batch` 均先门控返回 `403 + 40312`）；`docs/spec/api/api.md` 的 40312 固定中文文案；
  5. 解析层顺序 = `frontend-pc/src/services/errorMessages.js::resolveErrorCore`（L1 message_map → L2 human_message → L3 code_map → fallback）；传输层 = `frontend-pc/src/services/apiError.js`。
- **差异/基线核对（只读命令，baseline `d0a1aad41`）**：
  - `rg -n "40312" frontend-pc/src frontend-mobile/src backend docs/spec`：PC/mobile map 旧串、后端两处固定 message、api.md 三处固定文案；
  - `rg -n "切换到顾客身份" frontend-pc/src`：命中 PC `errorMessages.js:31` 一处（本单唯一要改的 PC 文案 owner）；页面无旧字面量；
  - `nl -ba frontend-pc/src/pages/InstrumentDetailUser.jsx`：门控接线在位（见 F2/F3）。
- **损坏输入拒绝规则**：
  1. 若实现把 PC 新文案写成页面硬编码而非 `ERROR_CODE_MAP[40312]` → 不得以改断言收场，按 `root_cause: plan_gap` 回 Architect；
  2. 若实现改到移动端 `frontend-mobile/**`、后端 handler 或 `docs/spec/api/api.md` → 违反 Out of Scope，回 Architect；
  3. 若删改按钮禁用/Alert/`handleRent` 守卫/`userFacingErrorMessage` → 违反 Issue「保留门控与禁用」要求，回 Architect；
  4. 若既有 `#2998` 测试的旧跨端一致断言未按翻转清单更新导致 node --test 失败 → 以翻转清单为准，不得跳过测试或静默删除。
- **工具盲区与 preflight**：
  1. `frontend-pc` 无 jsdom/@testing-library/vitest（`package.json` 仅 `dev`/`build`/`lint`），故 R2 为源码接线断言 + 三条注入负例（`evidence_type: static`，D6 Owner 豁免）；不声称真实浏览器渲染；
  2. `node --test` 为轻命令；`npm run build`（vite）为重命令，必须经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；本轮 `/analyze` 均未执行；
  3. `resolveErrorCore` L1 精确匹配先于 L2 中文透传：R1 专门断言后端旧中文 message 经 PC 解析后输出新 PC 文案（防止「只改 map 但实际响应走 L2 旧串」的假修复）；
  4. 真实浏览器点击复验归部署/验收侧（D5），不写成阻塞本单的合同行；R2 的注入负例证明接线断言可判红，非恒真。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 PC 40312 文案与解析链：新文案引导 PC 后台/H5/微信小程序，不含「切换到顾客身份」；空 message 走 code_map；后端旧中文 message 经 PC L1 message_map 仍显示新 PC 文案；mobile 字面量不变；旧文案负例判红 | `frontend-pc/src/services/errorMessages.js`、`frontend-pc/tests/staffOrderPcCopy-3783.test.mjs`、`frontend-pc/tests/staffOrderMessage-2998.test.mjs` | `bash scripts/verify-3783.sh r1`（`node --test` 纯函数） | `resolveHttpFailure(403, {code:40312, message:''})`、`{code:40312, message:'员工账户不支持下单，请切换到顾客身份后使用'}`、PC/mobile map 字面量 | PC（Node 纯函数） | `R1_PC_COPY_EXACT=1` `R1_GUIDES_PC_BACKEND=1` `R1_GUIDES_H5_WEAPP=1` `R1_NO_SWITCH_PROMPT=1` `R1_ASCII_NOT_LEAKED=1` `R1_EMPTY_MSG_USES_CODE_MAP=1` `R1_BACKEND_OLD_MSG_MAPS_PC_COPY=1` `R1_BACKEND_MSG_LAYER_MESSAGE_MAP=1` `R1_MOBILE_COPY_UNCHANGED=1` `R1_NEGATIVE_OLD_COPY_RED=1` `R1_TEST_EXIT=0` | `bash scripts/verify-3783.sh r1` → `docs/evidence/3783/R1-pc-copy.txt` |
| R2 页面/后端/移动端接线静态守卫（`evidence_type: static`，UI static exemption 见 D6）：提示来源 `ERROR_CODE_MAP[40312]`、按钮禁用/Alert/守卫先于 POST/catch resolver 保留、页面无旧串；后端单件与 batch 两入口 40312 门控保留；mobile 阻断文案不变；三条负例判红 | `frontend-pc/src/pages/InstrumentDetailUser.jsx`、`frontend-pc/tests/staffOrderPcWiring-3783.test.mjs` | `bash scripts/verify-3783.sh r2`（`node --test` 源码接线断言，无 UI 行为声称） | 修后工作树（含注入负例：旧字面量提示 / 删 Alert / 删守卫） | PC（源码静态）+ 后端/移动端边界只读 | `R2_HINT_USES_CODE_MAP=1` `R2_BUTTON_DISABLED_PRESERVED=1` `R2_HINT_ALERT_PRESENT=1` `R2_GUARD_BEFORE_POST=1` `R2_CATCH_USES_RESOLVER=1` `R2_NO_OLD_COPY_IN_PAGE=1` `R2_BACKEND_GATE_PRESERVED=1` `R2_BACKEND_DUAL_PATH=1` `R2_MOBILE_UI_UNCHANGED=1` `R2_NEGATIVE_OLD_HINT_RED=1` `R2_NEGATIVE_NO_HINT_RED=1` `R2_NEGATIVE_NO_GUARD_RED=1` `R2_WIRING_EXIT=0` | `bash scripts/verify-3783.sh r2` → `docs/evidence/3783/R2-wiring-static.txt` |
| R3 文档口径同步与契约边界（`evidence_type: static`）：`docs/spec/ui/ui.md` §3.30 含新 PC 文案/owner/无旧 PC 文案、§3.32 保持 §3.30 引用；后端旧固定文案的 API 规格契约未改；mobile UI 规格旧口径保留 | `docs/spec/ui/ui.md` | `bash scripts/verify-3783.sh r3`（只读 Node 静态断言） | 修后文档（baseline 对比） | 文档（静态） | `R3_UI_SPEC_PC_COPY=1` `R3_UI_SPEC_HINT_OWNER=1` `R3_UI_SPEC_NO_OLD_PC_COPY=1` `R3_API_SPEC_UNCHANGED=1` `R3_MOBILE_SPEC_UNCHANGED=1` `R3_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3783.sh r3` → `docs/evidence/3783/R3-docs-disposition.txt` |
| R4 改动文件 ESLint + `frontend-pc` 生产构建（`evidence_type: static`，无 UI 行为声称） | `frontend-pc/src/services/errorMessages.js`、`frontend-pc/src/pages/InstrumentDetailUser.jsx` | `bash scripts/verify-3783.sh r4`（Node 22 `npx eslint` + `npm run build`） | fix commit 后干净工作树；frontend-pc 依赖可用 | PC（lint + build） | `R4_ESLINT_ERRORS=0` `R4_ESLINT_EXIT=0` `R4_BUILD_EXIT=0` `R4_BUILD_INDEX=1` | `bash scripts/verify-3783.sh r4` → `docs/evidence/3783/R4-lint-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | unit | `node --test` 纯函数：错误码表、解析层 L1/L3 链、mobile 字面量静态抽取、负例 |
| R2 | static | 页面/后端/移动端源码结构断言 + 三条注入负例（UI static exemption，见 Decision Lock D6） |
| R3 | static | 只读文档断言（`docs/spec/ui/ui.md`、`docs/spec/api/api.md`） |
| R4 | static | Node 22 ESLint + `frontend-pc` 生产构建（无 UI 行为声称，UI static exemption 覆盖） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 40312 空 message、40312 后端旧中文 message、PC/mobile 源 map 字面量；旧文案片段负例 | `bash scripts/verify-3783.sh r1`（`node --test`，消费真实 `errorMessages.js` / `apiError.js`） | `docs/evidence/3783/R1-pc-copy.txt` |
| R2 | 修后页面/错误表/后端 handler/mobile 页面源码 + 三条注入片段（旧字面量提示 / 删 Alert / 删守卫） | `bash scripts/verify-3783.sh r2`（`node --test` 源码断言） | `docs/evidence/3783/R2-wiring-static.txt` |
| R3 | 修后 `docs/spec/ui/ui.md` §3.30/§3.32 与 `docs/spec/api/api.md` 40312 条目、mobile 规格条目 | `bash scripts/verify-3783.sh r3`（只读 Node 静态审计） | `docs/evidence/3783/R3-docs-disposition.txt` |
| R4 | 修后两个 PC 源文件 + `frontend-pc` 生产构建 | `bash scripts/verify-3783.sh r4`（`npx eslint` + `npm run build`，经 heavy-run） | `docs/evidence/3783/R4-lint-build.txt` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 一致；证据在 fix commit 之后生成。
- **自检结论**：每份产物末行 `RESULT: PASS`（由 `verify_lib_finish` 对账输出），不出现 `MISMATCH`/`FAIL` 自检行。
- **R1**：`ERROR_CODE_MAP[40312]` 恰为新 PC 文案；含 `PC 后台` / `H5` / `微信小程序`；不含 `切换到顾客身份`；`resolveHttpFailure(403,{code:40312,message:''})` 与 `{code:40312,message:'员工账户不支持下单，请切换到顾客身份后使用'}` 经 `userFacingErrorMessage` 都得到新 PC 文案且后者层为 `message_map`；mobile `40312:` 字面量仍为旧串；旧串负例 `evaluateCopy` 必须 false。
- **R2**：生产源码接线 9 项为真；三条注入负例必须判红；后端 `CreateOrder` 与 `BatchCreateOrder` 均保留 `middleware.IsStaffContext` → 40312 门控；mobile `Checkout/Payment/Cart` 员工阻断旧文案保持。
- **R3**：`docs/spec/ui/ui.md` §3.30 含新 PC 文案、`ERROR_CODE_MAP[40312]` 与 `userFacingErrorMessage` 口径且不含旧 PC 文案；`docs/spec/api/api.md` 仍保留后端固定旧中文 message 的 40312 契约；mobile 规格仍保留「请切换到顾客身份后使用」。
- **R4**：ESLint `errorCount=0` 且 exit 0；`vite build` exit 0 且产出 `frontend-pc/dist/index.html`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → pre-ready P20 判红（本单不跑全量套件）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3783.sh r1` | `docs/evidence/3783/R1-pc-copy.txt` | exit 0；首行 provenance；`R1_PC_COPY_EXACT=1` `R1_GUIDES_PC_BACKEND=1` `R1_GUIDES_H5_WEAPP=1` `R1_NO_SWITCH_PROMPT=1` `R1_ASCII_NOT_LEAKED=1` `R1_EMPTY_MSG_USES_CODE_MAP=1` `R1_BACKEND_OLD_MSG_MAPS_PC_COPY=1` `R1_BACKEND_MSG_LAYER_MESSAGE_MAP=1` `R1_MOBILE_COPY_UNCHANGED=1` `R1_NEGATIVE_OLD_COPY_RED=1` `R1_TEST_EXIT=0`；末行 `RESULT: PASS` | 11 个 token 取断言列值 | PC 文案仍含「切换到顾客身份」或退回旧串 → `R1_NO_SWITCH_PROMPT`/`R1_PC_COPY_EXACT` 失配；后端旧中文 message 透传旧串 → `R1_BACKEND_OLD_MSG_MAPS_PC_COPY` 归零；mobile 被误改 → `R1_MOBILE_COPY_UNCHANGED` 归零；旧串负例未判红 → `R1_NEGATIVE_OLD_COPY_RED` 归零；node --test 失败 → `R1_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3783.sh r2` | `docs/evidence/3783/R2-wiring-static.txt` | exit 0；首行 provenance；`R2_HINT_USES_CODE_MAP=1` `R2_BUTTON_DISABLED_PRESERVED=1` `R2_HINT_ALERT_PRESENT=1` `R2_GUARD_BEFORE_POST=1` `R2_CATCH_USES_RESOLVER=1` `R2_NO_OLD_COPY_IN_PAGE=1` `R2_BACKEND_GATE_PRESERVED=1` `R2_BACKEND_DUAL_PATH=1` `R2_MOBILE_UI_UNCHANGED=1` `R2_NEGATIVE_OLD_HINT_RED=1` `R2_NEGATIVE_NO_HINT_RED=1` `R2_NEGATIVE_NO_GUARD_RED=1` `R2_WIRING_EXIT=0`；末行 `RESULT: PASS` | 13 个 token 取断言列值 | 页面硬编码旧串/删 Alert/删守卫/守卫在 POST 后 → 对应接线 token 归零或负例 token 归零；后端门控被删或漏 `/batch` → `R2_BACKEND_GATE_PRESERVED`/`R2_BACKEND_DUAL_PATH` 归零；mobile 文案被改 → `R2_MOBILE_UI_UNCHANGED` 归零；node --test 失败 → `R2_WIRING_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3783.sh r3` | `docs/evidence/3783/R3-docs-disposition.txt` | exit 0；首行 provenance；`R3_UI_SPEC_PC_COPY=1` `R3_UI_SPEC_HINT_OWNER=1` `R3_UI_SPEC_NO_OLD_PC_COPY=1` `R3_API_SPEC_UNCHANGED=1` `R3_MOBILE_SPEC_UNCHANGED=1` `R3_DOC_AUDIT_EXIT=0`；末行 `RESULT: PASS` | 6 个 token 取断言列值 | §3.30 未写新 PC 文案/仍写旧 PC 文案/缺 owner → 对应 token 归零；`api.md` 被误改或 mobile 规格被删 → `R3_API_SPEC_UNCHANGED`/`R3_MOBILE_SPEC_UNCHANGED` 归零；审计脚本异常 → `R3_DOC_AUDIT_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3783.sh r4` | `docs/evidence/3783/R4-lint-build.txt` | exit 0；首行 provenance；`R4_ESLINT_ERRORS=0` `R4_ESLINT_EXIT=0` `R4_BUILD_EXIT=0` `R4_BUILD_INDEX=1`；末行 `RESULT: PASS` | 4 个 token 取断言列值 | eslint errorCount 大于 0 或 exit 非 0 → `R4_ESLINT_ERRORS`/`R4_ESLINT_EXIT` 失配；`vite build` 非 0 或未产 `dist/index.html` → `R4_BUILD_EXIT`/`R4_BUILD_INDEX` 失配 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3783/R1-pc-copy.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3783/R2-wiring-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3783/R3-docs-disposition.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3783/R4-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | 采用**文案引导**方案（不隐藏「立即租赁」按钮、不加不可验证外链）：PC 新文案逐字为 `员工账户不支持在 PC 后台下单，请使用 H5 或微信小程序以顾客身份租赁`；按钮继续禁用并保留 Alert | Architect 已锁定 |
| D2 | 文案 owner 仍为 `frontend-pc/src/services/errorMessages.js`；`ERROR_CODE_MAP[40312]` 与 `ERROR_MESSAGE_MAP['员工账户不支持下单，请切换到顾客身份后使用']` 共用单一常量，保证后端旧中文 message 在 PC 也显示新文案；不改解析层顺序与 `apiError.js`；此语义变更以 `target_semantics` 为唯一权威 | Architect 已锁定 |
| D3 | 后端门控（单件 + batch）、后端 40312 固定 message、后端测试、mobile errorMessages/页面、`docs/spec/api/api.md` 全部保持不变；如实现需要改这些 → `root_cause: plan_gap` 回 Architect | Architect 已锁定 |
| D4 | 翻转 `frontend-pc/tests/staffOrderMessage-2998.test.mjs:57-66` 跨端逐字一致断言为「PC 引导 H5/微信小程序、mobile 保留旧串」；历史 `scripts/verify-2998.sh` 与 `docs/evidence/2998/**` 不修改 | Architect 已锁定 |
| D5 | 不新增依赖/jsdom/vitest runner；PC 渲染测试缺口沿用 #2998 先例，用纯函数单测 + 源码静态接线 + 生产构建覆盖；真实浏览器最终复验属部署/验收侧（既有 #3009/#3143 跟踪），不在本单阻塞 | Architect 已锁定 |
| D6 | **UI static exemption**（Owner 豁免）：R2/R4 为源码接线/构建行，不声称真实渲染行为；`frontend-pc` 无 jsdom/vitest，真实渲染复验归部署侧；R1 消费真实模块的纯函数断言，R2 以注入负例保证非恒真 | Owner 豁免已授予（沿用 #2998 D6） |
| D7 | 工作量 Size: S；若审计新增范围（>3 个非证据实现文件或需改后端/mobile）→ 回 Architect 重估 | Architect 已锁定 |
| D8 | `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` 为流程标签，不映射 checks 模块；未选模块按计划头部说明不打开 | Architect 已锁定 |

## Out of Scope

- 后端 `backend/handlers/user_rental.go`、后端 40312 固定 message、`backend/handlers/user_rental_2964_test.go`、`docs/spec/api/api.md`：**不改**（保留员工门控与 mobile/API 契约）。
- 移动端 `frontend-mobile/**`（错误码表、Cart/Checkout/Payment/weapp 页面与文案）：**不改**；不改顾客域 PC/移动下单能力、路由、报价/支付逻辑。
- 不隐藏「立即租赁」按钮、不新增 H5/小程序跳转外链、不改 Modal/按钮文案「立即租赁 / 暂不可租」。
- 不改 `frontend-pc/src/utils/role.js`、`api.js`、`apiError.js`、`services/errorMessages.js::resolveErrorCore` 层序。
- 不修改历史证据 `docs/evidence/2998/**` 与 `scripts/verify-2998.sh`；不重跑全量 `go test ./...` / 全量 `npm run smoke`（由批次 gate 承担）。
- 不新增 jsdom/@testing-library/vitest 依赖或页面渲染测试 runner。

### Workload

- Size: S
- Basis: 1 个 PC 文案 owner（`errorMessages.js`）+ 1 个 PC 页面注释同步 + 1 个既有测试断言翻转 + 2 个新 node:test 文件 + 1 个 verify runner + 1 份 core UI 文档（§3.30）；4 行证据产物/持久 gate；无后端/migration/新端点/依赖变更。
- Confidence: high（缺陷与文案 owner 已由 `errorMessages.js:31`、`InstrumentDetailUser.jsx:14-18,66-71,242-261` 定位；#2998 门控与测试模式已验证；PC 无渲染测试 runner 的既有豁免口径沿用 #2998）。

### Files（变更文件清单）

实现：

- `frontend-pc/src/services/errorMessages.js`
- `frontend-pc/src/pages/InstrumentDetailUser.jsx`

测试：

- `frontend-pc/tests/staffOrderPcCopy-3783.test.mjs`
- `frontend-pc/tests/staffOrderPcWiring-3783.test.mjs`
- `frontend-pc/tests/staffOrderMessage-2998.test.mjs`
- `scripts/verify-3783.sh`

文档：

- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3783/plan.md`
- `docs/evidence/3783/R1-pc-copy.txt`
- `docs/evidence/3783/R2-wiring-static.txt`
- `docs/evidence/3783/R3-docs-disposition.txt`
- `docs/evidence/3783/R4-lint-build.txt`
- `docs/evidence/3783/evidence.json`
- `docs/evidence/3783/pre-ready-3783.json`

*Model: deepseek-v4.1-flash*


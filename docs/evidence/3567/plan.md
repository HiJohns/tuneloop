## Accepted Plan (Rev 1)

Issue: #3567 — [Bug][UX] PC 库管工作台行内操作仍强制手输乐器序列号：行上已有 SN，且确认收货接口根本不需要 SN
Checks-Index: v1

Tags: bug, frontend, ui, doc

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-pc/src/pages/WarehouseManagement.jsx,frontend-pc/src/components/OrderAcceptanceModal.jsx,frontend-pc/src/utils/warehouseAcceptance.js,frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs,frontend-pc/tests/warehouseInlineActions-3567.test.mjs,scripts/verify-3567.sh,scripts/verify-3567.mjs,scripts/verify-3267.sh,docs/spec/ui/ui.md,docs/evidence/3567/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S` 为流程/规模标签，非任务特征（登记于 Decision Lock D-10）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。
> 本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；运行时 DOM 证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单更新核心文档 `docs/spec/ui/ui.md` §3.12 的 PC 库管工作台小节，补充 #3567 行内操作序列号口径；`docs/spec/api/api.md` 契约无变更（§6.15/§6.16 已与目标一致）。详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `1d2893cb5`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | 行内「确认收货」调用 `startDelivery(record)`，函数内先 `prompt('请输入乐器序列号:')` 且取消则提前返回；`instrumentSn` 写入 acceptance payload，但 `submitAcceptance` 的 delivery 分支调用 `buildDeliveryBody({ deliveredAtIso, photoUrls })` 并不使用它 | `frontend-pc/src/pages/WarehouseManagement.jsx:287-298,335-345`；`frontend-pc/src/utils/warehouseAcceptance.js` 的 `buildDeliveryBody` |
| 2 | 行内「通过/拒绝」调用 `startInspect(record, pass 或 reject)`，未传第三参 → `startInspect` 在第三参为空时走 `prompt(...)` 必然弹 prompt；列表行数据已返回 `instrument_sn`（乐器列也渲染它） | `frontend-pc/src/pages/WarehouseManagement.jsx:300-312,443,510-526` |
| 3 | 只有扫码验收弹窗路径显式传 `scanOrder.instrument_sn`（`scanSn`）且 `closeScanOnSuccess=true`；缺 SN 时通过按钮禁用 | `frontend-pc/src/pages/WarehouseManagement.jsx:705-767` |
| 4 | 后端 `PUT /api/warehouse/orders/:id/delivery` 契约只有 `delivered_at` + `photos`（`photos` required），无 `instrument_sn`；`PUT /api/warehouse/orders/:id/return-inspect` 契约 `instrument_sn binding:"required"` + `scan_time` + `photos` | `backend/handlers/warehouse.go:319-324,513-522`；`docs/spec/api/api.md` §6.15/§6.16（`4200-4247`） |
| 5 | 验收弹窗 `OrderAcceptanceModal` 当前 props 为 `open/mode/decision/orderNo/submitting/errorMessage/onSubmit/onCancel`，标题展示 `{copy.title} · {orderNo}`，无乐器 SN 只读展示；父层仅传 orderNo | `frontend-pc/src/components/OrderAcceptanceModal.jsx:33-45,128-140`；`frontend-pc/src/pages/WarehouseManagement.jsx:798-808` |
| 6 | `frontend-pc` 无 jsdom/vitest 测试栈；PC 运行时证据沿用本仓 `scripts/verify-3267.mjs` / `verify-3519.mjs` 模式：esbuild 打包真实组件/页面 + headless Chromium + fetch/prompt stub | `frontend-pc/package.json`；`scripts/verify-3267.mjs`；`scripts/verify-3519.mjs:250-300,440-460` |
| 7 | 既有 #3267 接线测试/runner 断言「页面 prompt 总数 = 2」；#3567 移除 startDelivery 的 prompt 后该断言与新需求矛盾，必须翻转（详见 `## 被翻转的既有断言`） | `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs:23,64-93,143-150`；`scripts/verify-3267.sh` 的 `run_r3`（`expect R3_PROMPT_TOTAL ... 2`） |
| 8 | `docs/spec/ui/ui.md` §3.12 的「PC 库管工作台（`/warehouse`）收货 / 验收拍照存档（#3267）」小节只写照片/提交/拒绝/失败文案/按钮口径，未写行内操作 SN 来源与弹窗只读展示 | `docs/spec/ui/ui.md:3248-3260` |

## 缺陷根因与可达性（为什么真实存在）

| 现象 | 可达路径 | 根因 |
|------|----------|------|
| 点击行内「通过/拒绝」必弹 `prompt('请输入乐器序列号:')` 才能继续 | 库管工作台列表 `status='returning'` 行渲染「通过」「拒绝」按钮 → `startInspect(record, pass 或 reject)` 不传 SN → 第三参为空 → 命中 `prompt(...)` | 行内调用点没有把已返回的 `record.instrument_sn` 交给 `startInspect`，`startInspect` 也未在缺显式参数时回退行内字段 |
| 点击行内「确认收货」必弹 SN prompt，且取消后直接无反应 | 列表 `status='shipped'` 行「确认收货」→ `startDelivery(record)` 先 prompt，取消 `return`；即使输入值，delivery 载荷构造器 `buildDeliveryBody` 根本不使用 SN | `startDelivery` 沿用旧「先收集 SN」形态；#3267 收口后 delivery 契约只需要 `delivered_at` + `photos`，该 prompt 是纯冗余前置 |
| 弹窗无法核对即将提交的乐器 SN | 打开验收弹窗只看到标题中的订单号；SN 无法在提交前确认（行缺 SN 经 prompt 输入后也无回显） | `OrderAcceptanceModal` 没有只读摘要区；父层未传 SN |

- 上游前置条件：库管工作台 `/warehouse` 列表由 `GET /api/warehouse/orders` 返回，行数据含 `instrument_sn`（`WarehouseManagement.jsx:80-88,443`），常规点击行内按钮可达；无需外部依赖。
- 判据可假性（负例）：R1 使用真实页面 DOM + prompt/fetch stub，并在植入副本（delivery 恢复 prompt）上验证 prompt 探针会变红；R2 用 3 个源码变异负例（delivery 加 prompt / 删掉行内 SN 传参 / 删掉弹窗只读 SN）确保接线断言可假。

## 变更设计（实现前锁定）

### D1 `WarehouseManagement.jsx`：行内操作 SN 解析与请求形态

- `startDelivery(record)`（`frontend-pc/src/pages/WarehouseManagement.jsx:287-298`）：
  - 删除 `prompt('请输入乐器序列号:')` 与 `if (!instrumentSn) return`；
  - 直接 `openAcceptance({ order: record, mode: 'delivery', decision: 'pass', closeScanOnSuccess: false })`（不携带业务用 `instrumentSn`；delivery 提交体仍只由 `buildDeliveryBody({ deliveredAtIso, photoUrls })` 生成）；
  - 更新上方注释：引用 #3567，说明 delivery 契约只需 `delivered_at + photos`，不再 prompt SN。
- `startInspect(record, decision, instrumentSn, closeScanOnSuccess)`（`:300-312`）：
  - SN 优先级：显式传入（扫码路径 `scanSn`）→ 行内 `record.instrument_sn`（经 `resolveInspectInstrumentSn` 去首尾空格）→ 仅当两者均为空时才 `prompt('请输入乐器序列号:')` 兜底；
  - `prompt` 返回 null / 空白 → `return false`（不打开弹窗、不产生请求）；有效值 trim 后进入 acceptance payload；
  - `closeScanOnSuccess` 语义不变。
- 行内按钮调用点（`:510-526`）：`通过` → `startInspect(record, 'pass', record.instrument_sn)`；`拒绝` → `startInspect(record, 'reject', record.instrument_sn)`（与 `startInspect` 内部的行内回退双保险，防未来新增行内调用点遗漏）。
- 弹窗 props（`:799-808`）：新增 `instrumentSn` 只读展示值：`acceptance.instrumentSn`（inspect 已用 SN / prompt 输入值）优先，否则取 `acceptance.order.instrument_sn`（delivery 仅展示行上 SN 供核对，不参与请求），统一 `String(...).trim()`；保留既有 `orderNo`、`onSubmit`、`onCancel` 等接线。
- 扫码路径（`:709-767`）：`scanSn = (scanOrder.instrument_sn || '').trim()`、`startInspect(scanOrder, 'pass'|'reject', scanSn, true)`、缺 SN 禁用按钮及提示保持不变；本次只改 `startInspect` 的兜底解析，不改变显式传参行为。

### D2 `warehouseAcceptance.js`：可单测的纯函数 SN 解析

- 新增导出 `resolveInspectInstrumentSn({ explicitSn, recordSn } = {})`（`frontend-pc/src/utils/warehouseAcceptance.js`）：
  - 复用既有 `toTrimmedString`；
  - `explicitSn` trim 非空 → 返回它；否则返回 `recordSn` trim 结果（可为 `''`，交由调用方决定是否 prompt）；
  - 空值/`null`/`undefined`/纯空白均安全返回 `''`。
- 现有 `validateAcceptance` / `buildDeliveryBody` / `buildReturnInspectBody` / `collectPhotoUrls` 行为与字段不变（delivery 仍不含 `instrument_sn`/`scan_time`）。

### D3 `OrderAcceptanceModal.jsx`：只读展示订单号与乐器 SN

- 新增 prop `instrumentSn = ''`（`frontend-pc/src/components/OrderAcceptanceModal.jsx`），引入 antd `Descriptions`。
- 弹窗正文顶部新增只读摘要区（`data-testid="acceptance-summary"`）：
  - `订单号`：`<span data-testid="acceptance-order-no">{orderNo || '-'}</span>`；
  - `乐器序列号`：`<span data-testid="acceptance-instrument-sn">{String(instrumentSn || '').trim() || '-'}</span>`；
  - 仅文本展示，不提供 SN 输入框/可编辑控件；不改变既有照片必填、拒绝金额校验、按钮文案、错误 Alert、提交/取消行为；标题保持 `{copy.title} · {orderNo}`。
- `open=false` 复位逻辑保持不变。

### D4 既有断言翻转（#3267 → #3567）

- 详见 `## 被翻转的既有断言`：`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs` 与 `scripts/verify-3267.sh` 的 prompt 总数期望由 2 翻转为 1（`startDelivery` 不再 prompt，仅 `startInspect` 缺失 SN 兜底保留 1 处）。不改弱其它 #3267 断言（photos 接线 2、上传入口、死亡弹窗 0、兜底串 0、单一 PUT 出口、弹窗接线全部保持）。

### D5 文档口径同步（Core Update）

- 更新 `docs/spec/ui/ui.md` §3.12 的 PC 库管工作台小节（见 `## Core Update`），补充行内操作 SN 口径、delivery 不要求/不发送 SN、弹窗只读展示、扫码路径不变。
- `docs/spec/api/api.md` 无需修改：§6.15 已是 `delivered_at + photos`，§6.16 已是 `instrument_sn` 必填。

### D6 测试与证据 runner

- 新增 `frontend-pc/tests/warehouseInlineActions-3567.test.mjs`（`node --test`，沿用 #3267 wiring 测试的 `VERIFY_TOKEN_FILE` emit 模式 + 变异负例）：
  - 纯函数：`resolveInspectInstrumentSn` 显式优先 / 行内回退 / 双向空返回空（`R2_RESOLVE_EXPLICIT`/`R2_RESOLVE_RECORD`/`R2_RESOLVE_EMPTY`）；
  - 源码接线断言（`WarehouseManagement.jsx`）：全页 `prompt(` 计数 = 1 且位于 `startInspect` 区间、`startDelivery` 区间 0 个 `prompt(` 且无 `instrumentSn:` 业务字段；行内「通过/拒绝」两处调用传 `record.instrument_sn`；`startInspect` 调用 `resolveInspectInstrumentSn` 并传入 `record.instrument_sn` 回退；扫码两处调用仍为 `startInspect(scanOrder, ..., scanSn, true)` 且 `scanSn` 取自 `scanOrder.instrument_sn`；弹窗接线传 `instrumentSn`（`R2_DELIVERY_NO_PROMPT`/`R2_PROMPT_ONLY_INSPECT`/`R2_INLINE_CALLSITE_SN`/`R2_INSPECT_FALLBACK_SN`/`R2_SCAN_PATH_UNCHANGED`）；
  - 弹窗断言（`OrderAcceptanceModal.jsx`）：`acceptance-order-no`、`acceptance-instrument-sn`、`Descriptions` 只读展示且 SN 无 `<Input>` 绑定（`R2_MODAL_READONLY`）；
  - 负例注入：delivery 恢复 `prompt(`、行内调用去掉 `record.instrument_sn` 传参、弹窗删掉只读 SN 节点 → 判据必须判红（`R2_NEG_DELIVERY_PROMPT`/`R2_NEG_CALLSITE_DROP`/`R2_NEG_MODAL_SUMMARY_DROP`）。
- 更新 `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`：`KEPT_PROMPTS = 1` 并更新注释/测试名（`R2_EXISTING_3267_PROMPT_TOTAL`）。
- 更新 `scripts/verify-3267.sh`：`run_r3` 的 `expect R3_PROMPT_TOTAL ... 2` → `1`，头部注释同步（`R2_EXISTING_3267_RUNNER_EXPECT`）。
- 新增 `scripts/verify-3567.mjs`（esbuild 打包真实 `WarehouseManagement` 页面 + headless Chromium + fetch/prompt stub，模式 `dom` / `plant`）：
  - 夹具订单：`d1`（`status:'shipped'`，`order_no:'YL-SHIP-1'`，`instrument_sn:'  SN-SHIP-1  '`）、`r1`（`status:'returning'`，`order_no:'YL-RET-1'`，`instrument_sn:'  SN-RET-1  '`）、`r2`（`status:'returning'`，`order_no:'YL-RET-2'`，`instrument_sn:''`）、`r3`（`status:'returning'`，`order_no:'YL-RET-3'`，`instrument_sn:'   '`）；
  - DOM 步骤：① 点击 `d1`「确认收货」→ prompt 计数 0、弹窗只读摘要显示订单号 `YL-SHIP-1` 与 SN `SN-SHIP-1`、摘要区无输入框；注入 1 张照片并提交 → `PUT .../delivery` 载荷仅 `delivered_at` + `photos`（无 `instrument_sn`）；② 点击 `r1`「通过」→ prompt 仍未增加、摘要 SN `SN-RET-1`、选照片提交 → `PUT .../return-inspect` 的 `instrument_sn === 'SN-RET-1'` 且 `damage_amount === 0`；③ 点击 `r1`「拒绝」→ prompt 仍未增加、选照片 + 填赔偿金额 `500` 提交 → `PUT .../return-inspect` 的 `instrument_sn === 'SN-RET-1'` 且 `damage_amount === 500`；④ 点击 `r2`「通过」（prompt stub 返回 `'  MANUAL-SN-2  '`）→ prompt 恰好调用 1 次且消息为 `请输入乐器序列号:`、摘要 SN 为去空格后的 `MANUAL-SN-2`、提交载荷 `instrument_sn === 'MANUAL-SN-2'`；⑤ 点击 `r3`「拒绝」（prompt stub 返回 `null`）→ 本次未打开验收弹窗且未产生新 PUT 请求；⑥ 全程 `window.onerror` / `unhandledrejection` 为 0；
  - plant 负例：复制页面源到临时植入副本并仅把 `prompt('请输入乐器序列号:')` 加回 `startDelivery` → 同一 harness 点击 delivery 后 prompt 计数 ≥ 1（探针可检出回归）→ `R1_NEG_DELIVERY_PROMPT_DETECTED=1`；测试后清理植入副本。
- 新增 `scripts/verify-3567.sh`：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3567`，末行 `verify_lib_finish 3567`，支持 `r1..r4`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3567/R*.txt`；Chromium 缺失 exit 2（基础设施错误，不得当 PASS）；测量缺失 fail-closed 输出 `-`。
  - `r1` 调 `node scripts/verify-3567.mjs dom` 与 `plant`，写 `docs/evidence/3567/R1-inline-actions-dom.txt`（token 见合同）；
  - `r2` 运行 `node --test tests/warehouseAcceptance-3267.test.mjs tests/warehouseAcceptanceWiring-3267.test.mjs tests/warehouseInlineActions-3567.test.mjs` + grep `scripts/verify-3267.sh` 的期望值 = 1，写 `docs/evidence/3567/R2-wiring-unit.txt`；
  - `r3` 运行 PC Vite build + 3 个改动源文件 ESLint（`no-undef=0`）+ 植入未定义标识符负例（检出 `no-undef`），写 `docs/evidence/3567/R3-pc-build-lint.txt`；
  - `r4` grep `docs/spec/ui/ui.md` 的 #3567 小节关键条款并验证负例文档片段缺失即判红，写 `docs/evidence/3567/R4-docs.txt`。

## Core Update

[Core Update Required] —— 更新核心文档 `docs/spec/ui/ui.md` 的 PC 库管工作台小节；`docs/spec/api/api.md`、`docs/spec/features.md` 及用例文档无需修改（API/业务流程不变）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` | §3.12 PC 库管工作台（`/warehouse`）收货 / 验收拍照存档（#3267）小节只描述照片、提交链路、拒绝金额、失败文案与按钮文案，未说明行内操作序列号行为 | 在该小节追加「行内操作序列号（#3567）」条目：列表行「通过/拒绝」优先取行内 `instrument_sn`（去空格）自动填充、仅行内缺 SN 时才提示输入补充（`return-inspect` 要求 `instrument_sn`）；「确认收货」不要求也不提交序列号（接口仅 `delivered_at` + `photos`，见 `docs/spec/api/api.md` §6.15）；验收/收货弹窗只读展示订单号与乐器序列号供核对；扫码验收路径显式传 `instrument_sn` 行为不变 | 核心 UI 规格必须与修复后的 PC 库管交互一致，避免后续实现/审计误以为行内弹 prompt 是预期行为 |

## 被翻转的既有断言

| 文件:位置 | 旧期望 | 新期望 | 理由 |
|-----------|--------|--------|------|
| `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`（`KEPT_PROMPTS` / `promptTotal` 断言） | 页面 `prompt(` 总数 = 2（`startDelivery` + `startInspect` 各 1，注释称 Out of Scope） | `KEPT_PROMPTS = 1`：仅 `startInspect` 缺失 SN 时的兜底 prompt；`startDelivery` 0 prompt（#3567 新测试另断言 delivery 0 prompt） | Owner #3567 明确要求「确认收货不再要求输入 SN」；旧断言固化了两处 prompt 的旧行为，与新语义冲突 |
| `scripts/verify-3267.sh`（`run_r3` 的 `expect R3_PROMPT_TOTAL ... 2` 与头部说明） | 期望 `R3_PROMPT_TOTAL=2` | 期望 `R3_PROMPT_TOTAL=1` | 与上行同源；不同步会导致 #3267 接线测试产物与 runner 期望矛盾。仅翻转该计数期望，不修改其他 #3267 判定；不重新生成历史 `docs/evidence/3267/R3-wiring.txt` |

**保持不变（明确不翻转）**：#3267 的 `R3_PHOTOS_WIRED=2`、`R3_UPLOAD_ENTRY=1`、`R3_DEAD_MODAL=0`、`R3_GENERIC_FALLBACK=0`、`R3_PREFIX_PHOTOS=0`、`R3_NEG_PHOTOS=1`、`R3_NEG_FALLBACK=1`；`warehouseAcceptance-3267.test.mjs` 全部载荷/校验断言（`buildDeliveryBody` 不含 `instrument_sn`/`scan_time`、`buildReturnInspectBody` 不含 `condition` 等）；后端 `Photos []string binding:"required"` 两处契约断言保持不变。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 在 `/warehouse` 列表行直接点「确认收货」或「通过/拒绝」时，浏览器原生 `prompt('请输入乐器序列号:')` 先弹出要求手输；行数据已返回 `instrument_sn`，且「确认收货」接口根本不需要 SN |
| trigger | `shipped` 行点「确认收货」→ `startDelivery(record)` 首行 `prompt(...)`（取消即无反应）；`returning` 行点「通过/拒绝」→ `startInspect(record, pass 或 reject)` 第三参缺省 → 因缺少行内 SN 回退而直接命中 `prompt(...)` |
| root cause | ① `startDelivery` 沿用旧「先收集 SN」形态而 #3267 后 delivery 契约只需 `delivered_at + photos`，SN 完全未进入 `buildDeliveryBody`；② 行内「通过/拒绝」调用点未把已返回的 `record.instrument_sn` 传给 `startInspect`，`startInspect` 也无行内字段回退；③ 弹窗无只读摘要，用户无法核对将提交的 SN |
| test blind spot | #3267 的 wiring 测试把「页面恰好 2 处 prompt」写成 Out of Scope 的绿断言（`KEPT_PROMPTS=2`），反而固化了缺陷；DOM 证据只渲染 `OrderAcceptanceModal` 组件本身，未渲染 `WarehouseManagement` 页面并点击行内按钮，因此从未观察 `prompt` 是否在点击时触发；无「delivery 载荷不含 SN 且不 prompt」断言 |
| same-class paths | 同页扫码验收路径 `startInspect(scanOrder, pass 或 reject, scanSn, true)` 已显式传 SN（正确，不得回归）；PC 其它行内操作（`openShipping(record)`）已无 prompt；后端 delivery/return-inspect 契约无需改动；#3266 已移除发货的 3 次 prompt，本单清理同页剩余冗余 prompt |
| fix layer | PC 前端页面交互层（`WarehouseManagement.jsx` 行内调用/`startDelivery`/`startInspect`/弹窗 props）+ 弹窗只读展示（`OrderAcceptanceModal.jsx`）+ 纯函数 helper（`warehouseAcceptance.js`）；不改后端/路由/DB/移动端 |
| red-green | 红：R1 plant 副本恢复 delivery prompt → `R1_NEG_DELIVERY_PROMPT_DETECTED` 必须变 0 判红；R2 三个源码变异（delivery 加 prompt / 行内去 `record.instrument_sn` / 弹窗删只读 SN）必须全部判红；绿：修复后同一夹具 token 全为 1 且 `R1_RENDER_ERRORS=0` |
| prevention | 新增页面级真实 DOM harness（esbuild + headless Chromium + prompt/fetch stub）覆盖「行内点击不弹 prompt + 请求载荷正确 + 弹窗只读 SN/订单号」；wiring 测试带变异负例；#3267 的 prompt 计数断言翻转为 1；`docs/spec/ui/ui.md` 固化行内 SN 口径 |
| blast radius | 仅 PC `/warehouse` 页（`WarehouseManagement` + `OrderAcceptanceModal`）；扫码验收显式 SN 路径、照片必填/上传/拒绝金额校验、发货弹窗、列表/详情展示、后端接口全部保持不变 |
| semantics authority | **target_semantics**：行内 inspect 优先 `record.instrument_sn`，仅缺失时 prompt 兜底；delivery 永不 prompt/不发送 SN；**historical_baseline** 仅指修复前「两处 prompt」的旧行为，用于负例自证伪（不写入现行规格） |
| observability | 前端无新增埋点；验收/收货成功沿用既有 AntD `message` 成功提示与 `fetchOrders()` 刷新；失败沿用错误 Alert 回传后端 message；请求体可直接由 DOM harness 断言 |
| rollback | 回滚本单 = 还原 3 个前端源文件 + 2 处 #3267 断言翻转 + ui.md 小节；无 DB/迁移/API 契约变更，回滚无数据副作用 |
| follow-ups | 无新增待办；#3551/#3267 为已存在的关联单，本单不改其范围；「行缺 SN 时改用自定义弹窗输入」不在本单（保持既有 prompt 兜底） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 页面级真实 DOM：行内确认收货不 prompt/不带 SN、通过/拒绝优先行内 SN（去空格）、缺 SN 才 prompt 兜底（取消不打开/不提交）、弹窗只读订单号+SN、plant 负例检出 | `frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/components/OrderAcceptanceModal.jsx`、`frontend-pc/src/utils/warehouseAcceptance.js`、`scripts/verify-3567.mjs` | `bash scripts/verify-3567.sh r1`（真实页面 render/fireEvent via esbuild + headless Chromium + fetch/prompt stub；点击 `[确认收货]`/`[通过]`/`[拒绝]`/弹窗 Ok，注入文件与金额） | 订单夹具 `d1`(shipped, SN 带空格) / `r1`(returning, SN 带空格) / `r2`(returning, 空 SN) / `r3`(returning, 空白 SN)；delivery / inspect pass / inspect reject / missing-SN prompt 返回与 cancel | PC Chromium 真实 DOM | delivery：prompt 0 次、弹窗标题含订单号、摘要只读显示 `YL-SHIP-1`/`SN-SHIP-1`、摘要区无输入框、`PUT delivery` 体仅 `delivered_at`+`photos`；inspect pass/reject：行内 SN `SN-RET-1` 自动使用（prompt 0 次、载荷 `instrument_sn=SN-RET-1`，reject `damage_amount=500`）；missing SN：prompt 恰 1 次且摘要/载荷用去空格 `MANUAL-SN-2`，prompt 取消不打开弹窗且无请求；plant 副本 delivery prompt 回归被检出；`R1_RENDER_ERRORS=0` | `bash scripts/verify-3567.sh r1` → `docs/evidence/3567/R1-inline-actions-dom.txt` |
| R2 单测/接线与变异负例：`resolveInspectInstrumentSn` 优先级、prompt 仅保留 inspect 兜底、行内调用传 `record.instrument_sn`、扫码路径不变、弹窗只读无输入框、3 个变异负例；#3267 prompt 断言翻转一致 | `frontend-pc/src/utils/warehouseAcceptance.js`、`frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/components/OrderAcceptanceModal.jsx`、`frontend-pc/tests/warehouseInlineActions-3567.test.mjs`、`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`、`scripts/verify-3267.sh`、`scripts/verify-3567.sh` | `bash scripts/verify-3567.sh r2`（`node --test` 3 个 PC 测试文件 + `scripts/verify-3267.sh` 期望值 grep；evidence_type: static，真实 DOM 由 R1 承担） | fix commit 后干净工作树（Node 22） | linux Node 22（无浏览器） | 纯函数显式/行内/空三态正确；页面 `prompt(` 仅 1 处且在 `startInspect` 区间、`startDelivery` 0 prompt；行内 pass/reject 均传 `record.instrument_sn`；startInspect 回退行内 SN 并处理 prompt 取消；扫码路径显式 `scanSn`+`closeScanOnSuccess` 不变；弹窗只读 summary 存在且 SN 无可编辑输入；3 个注入负例全部判红；#3267 wiring 测试 `R3_PROMPT_TOTAL=1` 且 runner 期望 1 | `bash scripts/verify-3567.sh r2` → `docs/evidence/3567/R2-wiring-unit.txt` |
| R3 PC 构建与 ESLint（改动 3 个源文件 `no-undef=0` + 植入未定义标识符负例） | `frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/components/OrderAcceptanceModal.jsx`、`frontend-pc/src/utils/warehouseAcceptance.js`、`scripts/verify-3567.sh` | `bash scripts/verify-3567.sh r3`（`vite build` + `eslint --format json` + plant undef；evidence_type: static，真实 DOM 由 R1 承担） | fix commit 后干净工作树（Node 22） | PC 构建 + ESLint | `R3_PC_BUILD_EXIT=0`、`R3_PC_ESLINT_FILES=3`、`R3_PC_ESLINT_UNDEF=0`、`R3_PLANT_UNDEF=1` | `bash scripts/verify-3567.sh r3` → `docs/evidence/3567/R3-pc-build-lint.txt` |
| R4 核心文档同步：`docs/spec/ui/ui.md` §3.12 增加 #3567 行内 SN 口径（delivery 不要求/不发送 SN、inspect 行内优先/缺失才提示、弹窗只读摘要、扫码不变） | `docs/spec/ui/ui.md`、`scripts/verify-3567.sh` | `bash scripts/verify-3567.sh r4`（静态 grep 断言；evidence_type: static，真实 DOM 由 R1 承担） | fix commit 后干净工作树 | docs（Markdown） | ui.md 含 `#3567` 条目且覆盖：行内 `instrument_sn` 自动填充、缺失才提示、确认收货不要求/不发送 SN 并引用 §6.15、弹窗只读展示订单号与乐器序列号 | `bash scripts/verify-3567.sh r4` → `docs/evidence/3567/R4-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 列表夹具 `d1`(shipped, `YL-SHIP-1`, SN `  SN-SHIP-1  `)/`r1`(returning, `YL-RET-1`, SN `  SN-RET-1  `)/`r2`(returning, `YL-RET-2`, 空 SN, prompt 返回 `'  MANUAL-SN-2  '`)/`r3`(returning, `YL-RET-3`, 空白 SN, prompt 返回 `null`)；fetch stub 拦截 `GET /api/warehouse/orders`、`POST /api/upload`、`PUT /api/warehouse/orders/:id/delivery` 与 `PUT /api/warehouse/orders/:id/return-inspect` | `bash scripts/verify-3567.sh r1`（`node scripts/verify-3567.mjs dom` + `plant`，真实页面渲染 + 点击/文件注入） | `docs/evidence/3567/R1-inline-actions-dom.txt`（文本：provenance + token + RESULT） | `R1_RENDER_ERRORS=0` `R1_DELIVERY_NO_PROMPT=1` `R1_DELIVERY_SUMMARY_ORDER=1` `R1_DELIVERY_SUMMARY_SN=1` `R1_DELIVERY_READONLY=1` `R1_DELIVERY_PAYLOAD_OK=1` `R1_INSPECT_PASS_NO_PROMPT=1` `R1_INSPECT_PASS_SN_USED=1` `R1_INSPECT_REJECT_SN_USED=1` `R1_MISSING_SN_PROMPT_FALLBACK=1` `R1_MISSING_SN_PROMPT_CANCEL=1` `R1_NEG_DELIVERY_PROMPT_DETECTED=1`；末行 `RESULT: PASS` | delivery 仍 prompt → `R1_DELIVERY_NO_PROMPT=0`；delivery 体带 `instrument_sn`/缺 photos → `R1_DELIVERY_PAYLOAD_OK=0`；摘要缺订单号/SN 或出现可编辑 SN 输入 → 对应 token 0；inspect 未用行内 SN → `R1_INSPECT_PASS_SN_USED=0`/`R1_INSPECT_REJECT_SN_USED=0`；缺 SN 不 prompt 或 prompt 取消仍开弹窗/发请求 → `R1_MISSING_SN_PROMPT_FALLBACK=0`/`R1_MISSING_SN_PROMPT_CANCEL=0`；plant 负例未检出 prompt 回归 → `R1_NEG_DELIVERY_PROMPT_DETECTED=0`；渲染抛错 → `R1_RENDER_ERRORS>0` |
| R2 | 源码树真实文件 + 内存变异（delivery 恢复 prompt / 行内调用去掉 SN 传参 / 弹窗删只读 SN）+ `resolveInspectInstrumentSn` 三态输入 + 既有 #3267 测试/runner | `bash scripts/verify-3567.sh r2`（`node --test` 指定 3 个 PC 测试文件 + grep `scripts/verify-3267.sh`） | `docs/evidence/3567/R2-wiring-unit.txt` | `R2_RESOLVE_EXPLICIT=1` `R2_RESOLVE_RECORD=1` `R2_RESOLVE_EMPTY=1` `R2_DELIVERY_NO_PROMPT=1` `R2_PROMPT_ONLY_INSPECT=1` `R2_INLINE_CALLSITE_SN=1` `R2_INSPECT_FALLBACK_SN=1` `R2_SCAN_PATH_UNCHANGED=1` `R2_MODAL_READONLY=1` `R2_NEG_DELIVERY_PROMPT=1` `R2_NEG_CALLSITE_DROP=1` `R2_NEG_MODAL_SUMMARY_DROP=1` `R2_EXISTING_3267_PROMPT_TOTAL=1` `R2_EXISTING_3267_RUNNER_EXPECT=1` `R2_NODE_TEST_EXIT=0`；末行 `RESULT: PASS` | 行内未传 `record.instrument_sn` → `R2_INLINE_CALLSITE_SN=0`；prompt 仍出现在 startDelivery 或总数≠1 → `R2_DELIVERY_NO_PROMPT=0`/`R2_PROMPT_ONLY_INSPECT=0`；扫码路径被改 → `R2_SCAN_PATH_UNCHANGED=0`；弹窗缺只读 SN/订单号或新增可编辑输入 → `R2_MODAL_READONLY=0`；任一变异负例未判红 → 对应 `R2_NEG_*=0`；#3267 测试或 runner 仍期望 2 → `R2_EXISTING_3267_PROMPT_TOTAL=0`/`R2_EXISTING_3267_RUNNER_EXPECT=0`；测试失败 → `R2_NODE_TEST_EXIT≠0` |
| R3 | 修复后 3 个 PC 源文件 + 临时植入未定义标识符文件 | `bash scripts/verify-3567.sh r3` | `docs/evidence/3567/R3-pc-build-lint.txt` | `R3_PC_BUILD_EXIT=0` `R3_PC_ESLINT_UNDEF=0` `R3_PC_ESLINT_FILES=3` `R3_PLANT_UNDEF=1`；末行 `RESULT: PASS` | 语法/构建失败 → `R3_PC_BUILD_EXIT≠0`；改动文件出现 `no-undef` → `R3_PC_ESLINT_UNDEF>0`；ESLint 未扫到 3 文件 → `R3_PC_ESLINT_FILES≠3`；植入未定义标识符未被检出 → `R3_PLANT_UNDEF=0` |
| R4 | 修复后 `docs/spec/ui/ui.md` 真身（#3567 条目） | `bash scripts/verify-3567.sh r4` | `docs/evidence/3567/R4-docs.txt` | `R4_DOC_UI_INLINE_SN=1` `R4_DOC_UI_DELIVERY_NO_SN=1` `R4_DOC_UI_READONLY_SUMMARY=1` `R4_DOC_UI_API_REF=1`；末行 `RESULT: PASS` | 删除/改写 #3567 条目中任一条款 → 对应 token 0；把「确认收货不要求 SN」写成需要 SN，或把「行内优先」写成必须手输 → `R4_DOC_UI_DELIVERY_NO_SN=0`/`R4_DOC_UI_INLINE_SN=0`；缺少 §6.15 引用 → `R4_DOC_UI_API_REF=0` |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3567.sh r1` | `docs/evidence/3567/R1-inline-actions-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_RENDER_ERRORS=0` `R1_DELIVERY_NO_PROMPT=1` `R1_DELIVERY_SUMMARY_ORDER=1` `R1_DELIVERY_SUMMARY_SN=1` `R1_DELIVERY_READONLY=1` `R1_DELIVERY_PAYLOAD_OK=1` `R1_INSPECT_PASS_NO_PROMPT=1` `R1_INSPECT_PASS_SN_USED=1` `R1_INSPECT_REJECT_SN_USED=1` `R1_MISSING_SN_PROMPT_FALLBACK=1` `R1_MISSING_SN_PROMPT_CANCEL=1` `R1_NEG_DELIVERY_PROMPT_DETECTED=1` | 12 个 token 取上述值 | delivery 仍 prompt 或载荷含 `instrument_sn` → `R1_DELIVERY_NO_PROMPT=0`/`R1_DELIVERY_PAYLOAD_OK=0`；摘要缺订单号/SN 或可编辑 → `R1_DELIVERY_SUMMARY_ORDER=0`/`R1_DELIVERY_SUMMARY_SN=0`/`R1_DELIVERY_READONLY=0`；inspect 未用行内 SN → `R1_INSPECT_PASS_SN_USED=0`/`R1_INSPECT_REJECT_SN_USED=0`；缺 SN 兜底/取消语义错误 → `R1_MISSING_SN_PROMPT_FALLBACK=0`/`R1_MISSING_SN_PROMPT_CANCEL=0`；plant 未检出 → `R1_NEG_DELIVERY_PROMPT_DETECTED=0` | dev |
| R2 | `bash scripts/verify-3567.sh r2` | `docs/evidence/3567/R2-wiring-unit.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_RESOLVE_EXPLICIT=1` `R2_RESOLVE_RECORD=1` `R2_RESOLVE_EMPTY=1` `R2_DELIVERY_NO_PROMPT=1` `R2_PROMPT_ONLY_INSPECT=1` `R2_INLINE_CALLSITE_SN=1` `R2_INSPECT_FALLBACK_SN=1` `R2_SCAN_PATH_UNCHANGED=1` `R2_MODAL_READONLY=1` `R2_NEG_DELIVERY_PROMPT=1` `R2_NEG_CALLSITE_DROP=1` `R2_NEG_MODAL_SUMMARY_DROP=1` `R2_EXISTING_3267_PROMPT_TOTAL=1` `R2_EXISTING_3267_RUNNER_EXPECT=1` `R2_NODE_TEST_EXIT=0` | 15 个 token 取上述值 | 行内未传行内 SN → `R2_INLINE_CALLSITE_SN=0`；prompt 超 1 或 delivery 有 prompt → `R2_PROMPT_ONLY_INSPECT=0`/`R2_DELIVERY_NO_PROMPT=0`；扫码路径变更 → `R2_SCAN_PATH_UNCHANGED=0`；弹窗只读缺失 → `R2_MODAL_READONLY=0`；负例未判红 → 对应 `R2_NEG_*=0`；#3267 断言未翻转一致 → 对应 token 0；测试失败 → `R2_NODE_TEST_EXIT≠0` | dev |
| R3 | `bash scripts/verify-3567.sh r3` | `docs/evidence/3567/R3-pc-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_PC_BUILD_EXIT=0` `R3_PC_ESLINT_UNDEF=0` `R3_PC_ESLINT_FILES=3` `R3_PLANT_UNDEF=1` | 4 个 token 取上述值 | 构建失败 → `R3_PC_BUILD_EXIT≠0`；`no-undef` 非 0 → `R3_PC_ESLINT_UNDEF>0`；扫描文件数≠3 → `R3_PC_ESLINT_FILES≠3`；plant 未检出 → `R3_PLANT_UNDEF=0` | dev |
| R4 | `bash scripts/verify-3567.sh r4` | `docs/evidence/3567/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_DOC_UI_INLINE_SN=1` `R4_DOC_UI_DELIVERY_NO_SN=1` `R4_DOC_UI_READONLY_SUMMARY=1` `R4_DOC_UI_API_REF=1` | 4 个 token 取上述值 | 删除 #3567 条目 → 对应 token 0；把 delivery 写成需要 SN 或把行内写成必须手输 → `R4_DOC_UI_DELIVERY_NO_SN=0`/`R4_DOC_UI_INLINE_SN=0`；缺只读展示或 §6.15 引用 → `R4_DOC_UI_READONLY_SUMMARY=0`/`R4_DOC_UI_API_REF=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3567/R1-inline-actions-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3567/R2-wiring-unit.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3567/R3-pc-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3567/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3567/pre-ready-3567.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth（只读核对，baseline `origin/develop` @ `1d2893cb5`）**

| 输入 | 位置 | 核对方式 |
|---|---|---|
| Owner 反馈与期望 | Issue #3567 正文（已修正其中裸端点引用为 `PUT /api/warehouse/orders/:id/delivery` 以通过 Endpoint Table Rule） | `gh issue view 3567`；`scripts/api-endpoint-check.sh --check` |
| 行内操作与 prompt 现状 | `frontend-pc/src/pages/WarehouseManagement.jsx:287-312,443,501-527,705-767,798-808` | 读源码；行号逐项核对 |
| 验收弹窗现状 | `frontend-pc/src/components/OrderAcceptanceModal.jsx:33-45,128-145` | 读源码；确认 props/标题/无 SN 展示 |
| 载荷构造与纯函数 | `frontend-pc/src/utils/warehouseAcceptance.js`（`buildDeliveryBody` 无 `instrument_sn`；`buildReturnInspectBody` 需 `instrumentSn`；`toTrimmedString`） | 读源码；`warehouseAcceptance-3267.test.mjs` 既有断言 |
| 后端/API 契约 | `backend/handlers/warehouse.go:319-324,513-522`；`docs/spec/api/api.md` §6.15/§6.16（`4200-4247`） | 确认 delivery 仅 `delivered_at`+`photos`、return-inspect `instrument_sn` required；本单零后端改动 |
| 既有断言 | `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs:23,64-93,143-150`；`scripts/verify-3267.sh:run_r3` | 识别需翻转的 prompt 总数断言 |
| PC DOM 证据模式 | `scripts/verify-3267.mjs`（esbuild + headless Chromium + plant 负例）；`scripts/verify-3519.mjs:250-300,440-460`（页面级 fetch stub + `import.meta.env` define） | 沿用以真实渲染替代静态断言 |
| 文档现状 | `docs/spec/ui/ui.md:3248-3260` | 确认没有矛盾条款，仅补充 #3567 口径 |
| 端点权威 | `backend/main.go:726-731,811`；`bash scripts/api-endpoint-check.sh --extract` | 端点表见下；本单不新增/不修改路由 |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/warehouse/orders` | `backend/main.go:726` | 列表数据源（行内含 `instrument_sn`），只消费不改 |
| `PUT /api/warehouse/orders/:id/delivery` | `backend/main.go:811`；`docs/spec/api/api.md` §6.15 | PC 确认收货提交 `delivered_at`+`photos`；不再发送 SN |
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:728`；`docs/spec/api/api.md` §6.16 | PC 归还验收提交 `instrument_sn`（行内 SN/扫码 SN/缺失兜底） |
| `POST /api/upload` | `backend/main.go:748` | 既有照片上传入口（`uploadToApi` 唯一入口），不改 |

`bash scripts/api-endpoint-check.sh --check docs/evidence/3567/plan.md` 对本计划与修正后的 Issue body 必须 `UNKNOWN=0` 且 `TOTAL>0`。

**差异核对与损坏输入拒绝**

- SN 解析优先级唯一：显式（扫码）→ 行内 `record.instrument_sn`（`toTrimmedString`）→ prompt 兜底；显式/行内为纯空白视同缺失；prompt 返回 null / 空串 / 纯空白 → 中止（`return false`，无弹窗、无请求）。
- delivery 请求体必须且只能由 `buildDeliveryBody` 生成（`delivered_at` + `photos` 清洗后非空），不得出现 `instrument_sn`/`scan_time`；若回归出现 → R1/R2 红。
- 只读摘要不得引入可编辑 SN 控件（弹窗内只能有照片文件输入与拒绝分支的金额/备注输入）；SN 展示统一 trim，空值显示 `-`；回归 → R1/R2 红。
- 扫码路径必须保持显式 `scanSn` + `closeScanOnSuccess=true`、缺 SN 禁用；回归 → R2 `R2_SCAN_PATH_UNCHANGED=0`。
- 文档条款缺失/口径倒退（如写成 delivery 需 SN）→ R4 红。

**工具预检与未选模块处理**

- 本轮只读：`gh` / `git` / `grep` / `sed` / `cat` / `bash scripts/api-endpoint-check.sh --check`；未运行 go/npm/vite/eslint/make/pre-ready，未创建 worktree。
- `frontend-pc` 无 jsdom/vitest：R1 采用仓库既定 esbuild + headless Chromium + `Memory` 无关的真实页面挂载与 fetch/prompt stub（`verify-3267.mjs`/`verify-3519.mjs` 先例）；R2 为 `node --test` 纯函数 + 接线断言 + 变异负例；R3 为 Vite build + ESLint；Chromium 缺失按 exit 2 基础设施错误处理。
- 未选模块（`WARN:CHECK_CAP`）按内联最小步骤处理并登记：`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单不新增控件，只移除行内 prompt 并增加弹窗只读摘要；行内按钮可达性由 R1 真实点击证明）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：已核对 `docs/spec/ui/ui.md` 核心文档并列出 `## Core Update`）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不触碰 .rpt/DB/API 结构契约，仅 PC 前端交互与只读展示）、`SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：仅复用既有中文文案常量，不新增硬编码枚举/长文案）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无 migration/模型/DB 变更）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：非报表/数据链路任务）、`SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：交互等价性由 R1 真实 DOM 逐按钮断言承担）。
- `frontend-diag` 已执行：Issue 描述的是确定性源码行为（每次行内点击必弹 prompt），非浏览器 Console 异常；判据由 R1 页面级 DOM（prompt 调用计数/摘要文本/请求载荷）直接判定。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 确认收货不 prompt / 不带 SN | `startDelivery` 直接打开 delivery 弹窗；请求体仅 `buildDeliveryBody` 的 `delivered_at`+`photos`，永不含 `instrument_sn` | architect | 本计划 accept | 若需求要求 delivery 也校验 SN → 范围变更，回 `/analyze`；实现回归 → R1/R2 红 |
| D-2 inspect SN 优先级 | 显式（扫码）→ 行内 `record.instrument_sn`（trim）→ 两者皆空才 `prompt('请输入乐器序列号:')`；prompt 取消/空白中止且零请求 | architect | 本计划 accept | 若改为弹窗内输入或强制校验 SN 格式 → 范围变更；回归 → R1/R2 红 |
| D-3 弹窗只读摘要 | `OrderAcceptanceModal` 顶部只读展示订单号 + 乐器序列号（trim，空显示 `-`），无 SN 输入控件；delivery 仅展示行上 SN 供核对 | architect | 本计划 accept | 出现可编辑 SN 或缺失展示 → R1/R2 红 |
| D-4 扫码路径不变 | `scanSn` 显式传入 `startInspect(..., true)`、缺 SN 禁用按钮/提示保持；本单只改 `startInspect` 兜底解析 | architect | 本计划 accept | 扫码行为漂移 → R2 `R2_SCAN_PATH_UNCHANGED=0` |
| D-5 既有断言翻转 | #3267 的 prompt 总数期望 2→1：更新 `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`（`KEPT_PROMPTS=1`）与 `scripts/verify-3267.sh`（`expect R3_PROMPT_TOTAL ... 1`）；不弱化其它 #3267 断言，不重建历史 #3267 产物 | architect | 本计划 accept | 仍期望 2 或偷改其它断言 → R2 红 / 审计 REJECT |
| D-6 UI 证据形态 | R1 页面级真实 DOM（esbuild + headless Chromium + fetch/prompt stub + plant 负例）；R2 node --test 纯函数/接线/变异负例；R3 Vite build+ESLint；R4 docs grep；`evidence_type: static` 豁免仅覆盖非渲染行，真实渲染由 R1 承担（architect 豁免） | architect | 本计划 accept | Chromium 不可用按 exit 2 不计 PASS；禁止以「构建通过/字符串存在」替代 R1 |
| D-7 核心文档范围 | 仅更新 `docs/spec/ui/ui.md` §3.12（`## Core Update`）；`docs/spec/api/api.md` 已与目标一致无需改；不改 `docs/spec/features.md`/用例 | architect | 本计划 accept | 出现 API 契约变更或未更新 ui.md → R4 红/审计 REJECT |
| D-8 无后端/DB/路由变更 | 零后端文件、零 migration、零路由新增；`PUT delivery`/`return-inspect`/`GET orders`/`POST upload` 仅复用既有契约 | architect | 本计划 accept | 出现后端改动或路由变更 → 回 `/analyze` 拆分 |
| D-9 语义权威标记 | `historical_baseline` = 修复前两处 prompt 旧行为（仅用于负例自证伪）；`target_semantics` = 本单 D-1/D-2/D-3 口径（现行规格以 ui.md #3567 条目为准） | architect | 本计划 accept | 计划/实现混用旧口径为新规格 → 审计 REJECT |
| D-10 标签与工具 | `WARN:CHECK_UNKNOWN_TAG status:todo`、`size:S` 非任务特征标签（状态/规模标签），已登记不静默忽略；实现规模按实际文件/证据重估为 `Size: M`（accept 自动更新） | architect | 本计划 accept | 若规模争议 → 以 Workload Basis 为准 |

## Out of Scope

- 后端任何改动（`backend/handlers/warehouse.go` 契约、`photos` 必填口径、路由、权限）、数据库迁移/回填、API 文档修改（§6.15/§6.16 已正确）；
- 移动端（H5/weapp）任何改动及跨端差异登记（本单纯 PC 内部 UX，不改变两端功能语义）；
- 行内缺 SN 时改用自定义弹窗输入（保持既有 `prompt` 兜底形态）；
- 扫码验收弹窗 UI/相机/搜索行为改造（仅要求保持现状不回归）；
- 重新生成 #3267 的历史证据产物 `docs/evidence/3267/R3-wiring.txt`（只在 #3567 内翻转其测试/runner 期望以匹配新需求）；
- 引入 PC 端 jsdom/vitest 测试基础设施（沿用现有 esbuild + Chromium harness 与 `node --test`）；
- #3551/#3267 自身业务问题修复（关联单，不在本单范围）。

### Workload

- Size: M
- Basis: 3 个 PC 源文件 + 1 个新测试 + 1 个既有测试翻转 + 1 个新 DOM harness/runner + 1 个既有 runner 期望翻转 + 1 份 ui.md 文档；4 条证据行；无 migration/无新端点/无跨仓依赖
- Confidence: high

### Files（变更文件清单）

实现：

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/components/OrderAcceptanceModal.jsx`
- `frontend-pc/src/utils/warehouseAcceptance.js`
- `frontend-pc/tests/warehouseInlineActions-3567.test.mjs`
- `frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`
- `scripts/verify-3567.mjs`
- `scripts/verify-3567.sh`
- `scripts/verify-3267.sh`
- `docs/spec/ui/ui.md`

证据与簿记：

- `docs/evidence/3567/plan.md`
- `docs/evidence/3567/R1-inline-actions-dom.txt`
- `docs/evidence/3567/R2-wiring-unit.txt`
- `docs/evidence/3567/R3-pc-build-lint.txt`
- `docs/evidence/3567/R4-docs.txt`
- `docs/evidence/3567/evidence.json`
- `docs/evidence/3567/pre-ready-3567.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3567.sh r1`（页面 DOM）/ `r2`（纯函数+接线+翻转一致性）/ `r3`（PC build+ESLint）/ `r4`（ui.md 文档）。
- 受影响命令（P4）：`bash scripts/verify-3567.sh r1`、`bash scripts/verify-3567.sh r2`、`bash scripts/verify-3567.sh r3`、`bash scripts/verify-3567.sh r4`。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3567 --summary-file tmp/pre-ready-3567-summary.md --changed-files tmp/pre-ready-3567-changed.txt --evidence-file docs/evidence/3567/evidence.json --report docs/evidence/3567/pre-ready-3567.json`
- 本单无后端改动，无需 `go build/test`；全量前端构建由 Gate-Board #2450 波次承担（D-8）。

*Model: DeepSeek V4.1 Flash 1214*


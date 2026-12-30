## Accepted Plan (Rev 1)

Issue: #3820 — [Enhancement][PC] 库管工作台归还验收：统一无损坏/有损坏弹窗并改用数字金额输入（拒绝汉字）
Checks-Index: v1
Tags: code:js, frontend-ux, docs, status:todo, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S,code:js,frontend-ux,docs" --files "frontend-pc/src/components/OrderAcceptanceModal.jsx,frontend-pc/src/pages/WarehouseManagement.jsx,frontend-pc/src/utils/warehouseAcceptance.js,frontend-pc/tests/warehouseTerminology-3566.test.mjs,frontend-pc/tests/warehouseAcceptance-3820.test.mjs,frontend-pc/tests/warehouseModalUnified-3820.test.mjs,scripts/verify-3820.sh,scripts/verify-3820.mjs,docs/spec/ui/ui.md,docs/cases/lease.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `diag-feasibility.md` / `fn-contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:S` / `frontend-ux` / `docs` 为流程/规模/领域标签，非 checks 模块（登记于 Decision Lock D6）。
> * `WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`（`core-doc-check` 已只读核对并登记 `## Core Update`；`frontend-ui-interaction-check` 由 R1/R2 真实 DOM + 负例承担；`contract-check`/`api-path-check` 由端点表与不改后端契约说明承担）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh` / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `npm`/`vite`/`eslint`/`go`/全量 pre-ready，未创建 worktree；运行时 DOM / 构建 / ESLint 证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期完成记录（#3808/#3809/#3811 等）。

> `[Core Update Required]`：现行核心文档 `docs/spec/ui/ui.md` §3.12（PC 库管工作台）明确写着「无损坏分支标题 `归还验收（无损坏）`、有损坏分支标题 `归还验收（有损坏）`」，且「赔偿金额」未定义数字输入控件；与本单 Owner 反馈「统一为一个验收对话框 + 表单内选择无损坏/有损坏 + 数字输入拒绝汉字」冲突。先按 `## Core Update` 修订 `docs/spec/ui/ui.md` 与 `docs/cases/lease.md`，再改代码与测试。

## 0. 事实口径（只读核对，baseline `origin/develop` @ `0e2e160b8`）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | 归还验收按 `decision` 分成两个分支：`MODE_COPY.inspectPass` 标题 `归还验收（无损坏）` / `okText 确认验收通过`，`MODE_COPY.inspectReject` 标题 `归还验收（有损坏）` / `okText 提交定损`；同一个 `OrderAcceptanceModal` 按 props 渲染**二选一**的表单，但无弹窗内选择控件 | `frontend-pc/src/components/OrderAcceptanceModal.jsx:18-28,48,55,113-125,196-224` | 两入口各自呈现一套分裂表单；需要在同一表单内选择损坏/无损坏并即时切换字段/按钮文案 |
| F2 | 赔偿金额使用普通文本 `<Input prefix="¥" inputMode="decimal">`，仅靠 `validateAcceptance` 的 `Number()` 校验；`Number('五百')` 为 NaN 被拦截但输入框可录入汉字，负数/非法输入只在禁用/提交时提示 | `frontend-pc/src/components/OrderAcceptanceModal.jsx:196-210`；`frontend-pc/src/utils/warehouseAcceptance.js:48-61` | 无即时数字约束；输入汉字可进入受控 state；需要 `InputNumber` + 输入期净化/即时错误提示 |
| F3 | 列表行与扫码验收弹窗仍是 `无损坏`（主按钮）/`有损坏`（危险按钮）两个入口，调用 `startInspect(record|scanOrder, 'pass'|'reject', sn, closeScanOnSuccess)`，再打开唯一的 `OrderAcceptanceModal` | `frontend-pc/src/pages/WarehouseManagement.jsx:518-535,758-780,803-816` | 保留 #3566 入口术语；两个入口作为同一统一弹窗的初始选择快捷方式，弹窗内可切换，不得新增第二个 Modal |
| F4 | 父层 `submitAcceptance` 用 `current.decision` 构造 `buildReturnInspectBody` 并决定成功提示；`OrderAcceptanceModal.onSubmit` 只回传 `(files, damageAmountYuan, notes)` | `frontend-pc/src/pages/WarehouseManagement.jsx:317-381` | 弹窗内切换 decision 后父层必须使用**最新选择**构造请求与成功文案（回调增加 decision 参数或等效单一权威） |
| F5 | 后端契约不变：`PUT /api/warehouse/orders/:id/return-inspect` 要求 `photos` 必填、`instrument_sn`、`scan_time`，`condition` 不入载荷；`damage_amount=0` 由服务端判定 good，`>0` 判定 damaged；`notes` 选填；`PUT /api/warehouse/orders/:id/delivery` 要求 `photos` 必填、`delivered_at` | `docs/spec/api/api.md` §6.15/§6.16；`backend/handlers/warehouse.go`（`Photos []string binding:"required"` ×2） | 本单不改后端/API/DB；前端必须继续满足照片必填、损坏金额必填 >0、最多两位小数、字段名逐字对齐 |
| F6 | 既有 #3267/#3566/#3567 断言：`warehouseAcceptance-3267.test.mjs` 覆盖纯函数判定/载荷；`warehouseAcceptanceWiring-3267.test.mjs` 覆盖两处 PUT 构造器 + 唯一 `uploadToApi` + `OrderAcceptanceModal` 接线；`warehouseInlineActions-3567.test.mjs` 覆盖行内 SN 与只读摘要；`warehouseTerminology-3566.test.mjs` 断言分支标题 `归还验收（无损坏）`/`（有损坏）` 只能二选一（**需翻转**） | `frontend-pc/tests/warehouseAcceptance-3267.test.mjs`；`frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs`；`frontend-pc/tests/warehouseInlineActions-3567.test.mjs`；`frontend-pc/tests/warehouseTerminology-3566.test.mjs:55-81,110-135` | 语义变更：弹窗标题统一后 `warehouseTerminology-3566.test.mjs` 的 `passTitle/rejectTitle/genericInspectTitle` 断言翻转；其余 #3267/#3567 断言保持 |
| F7 | `docs/spec/ui/ui.md` §3.12 写明 #3267/#3566 口径；`docs/cases/lease.md` L-04/seq 6 注释引用 #3566 按钮术语 | `docs/spec/ui/ui.md:3472-3493`；`docs/cases/lease.md:275-277,441-443,484-488` | 需按 `## Core Update` 更新为统一弹窗 + 表单内选择 + 数字金额输入 |
| F8 | 端点已注册：`PUT /api/warehouse/orders/:id/return-inspect`、`PUT /api/warehouse/orders/:id/delivery`，本单不改路由/handler/DB | `backend/main.go:739,825`；`bash scripts/api-endpoint-check.sh --extract` 命中两条 | 纯 PC 前端交互/校验/组件测试/文档同步，无 API 契约变化 |

## 1. 实现设计（实现前锁定）

### 1.0 先文档（[Core Update Required]）

按 `## Core Update` 先修订 `docs/spec/ui/ui.md` §3.12 与 `docs/cases/lease.md`（记录统一弹窗、表单内选择、数字金额输入与即时校验口径），再改代码与测试。

### 1.1 统一归还验收弹窗（`frontend-pc/src/components/OrderAcceptanceModal.jsx`）

1. **单一对话框表单**：`mode === 'inspect'` 时标题统一为 `归还验收 · ${orderNo}`（无 `（无损坏）`/`（有损坏）` 分支标题）；`delivery` 仍为 `确认收货 · ${orderNo}`。全仓只保留父层一个 `<OrderAcceptanceModal ... />` 实例，不新增第二个 Modal。
2. **弹窗内选择分支**：在只读摘要与错误 Alert 之后、照片区之前（或照片区标题后）渲染 antd `Radio.Group`（`data-testid="acceptance-decision-toggle"`，`optionType="button"` 或 `Segmented` 等价单选控件）：
   - 选项 `无损坏`（value `'pass'`）、`有损坏`（value `'reject'`），文案保持 #3566 术语（不得出现 `通过`/`拒绝` 动作文案或旧分支标题）。
   - 组件持有 `decision` 局部 state，初始值取 props `decision`（父层行内/扫码入口传入的默认选择）；`open`/props `decision` 变化时同步重置。
   - 切换时即时显示/隐藏「赔偿金额」「损坏描述」字段并切换主按钮文案：`pass` → `确认验收通过`；`reject` → `提交定损`；取消仍为 `取消`。`delivery` 不渲染该选择控件，行为不变。
3. **提交回传最新选择**：`handleOk` 仍先以 `validateAcceptance({ mode, decision, photoCount: files.length, damageAmountYuan })` 做门禁（`!judgement.ok` 不调用 `onSubmit`），通过后调用 `onSubmit(files, judgement.damageAmountYuan, notes.trim(), decision)`；失败文案继续由父层 `errorMessage` 回传并在弹窗内 `Alert`（`data-testid="acceptance-error"`）原样展示，不折叠。
4. **保留既有 #3267/#3567 元素**：只读摘要 `acceptance-summary`/`acceptance-order-no`/`acceptance-instrument-sn`、照片区 `acceptance-photo-input`/`acceptance-photo-list`（≥1 张、≤10 张）、`acceptance-disabled-reason`、`acceptance-error` 保持；不新增可编辑 SN 控件；照片采集仍为原生 `<input type="file">`（PC 桌面端既有口径）。

### 1.2 数字赔偿金额输入与即时校验（`OrderAcceptanceModal.jsx` + `warehouseAcceptance.js`）

1. **纯函数净化器**：在 `frontend-pc/src/utils/warehouseAcceptance.js` 新增并导出 `sanitizeDamageAmountInput(raw)`：
   - 输入 `null/undefined` → `''`；转字符串后只保留数字与小数点 `[0-9.]`（汉字、字母、空格、`¥`、`-` 等一律即时剥离/拒绝，**不得**进入金额 state）；
   - 只保留第一个小数点；小数部分最多保留 2 位（第 3 位起截断）；前导单独 `.` 归一为 `0.`；返回规范化字符串。
   - `parseDamageAmount` / `validateAcceptance` / `buildReturnInspectBody` 既有金额判定保持不变（`>0` 且最多两位小数，0/空/负数/NaN 拒绝），继续作为提交前最后防线；`validateAcceptance` 的 `damage_amount` 错误文案沿用 `请填写赔偿金额` / `赔偿金额最多两位小数`。
2. **InputNumber 控件**：将损坏分支的普通 `<Input>` 替换为 antd `InputNumber`：
   - `data-testid="acceptance-damage-amount"`（外层/输入控件均可被 DOM 探针定位）、`inputMode="decimal"`、`min={0}`、`step={0.01}`、`precision={2}`、`controls={false}`、`prefix="¥"`、`placeholder="必须大于 0，最多两位小数"`；
   - `parser={(text) => sanitizeDamageAmountInput(text)}`（拦截/净化粘贴与键入的汉字、字母、负号等非数字）；受控值与 `validateAcceptance` 的 `damageAmountYuan` 保持同一 state（数字或字符串均可，组件内统一；
   - 用户输入期间（含空/0/非法）在字段下方即时展示 `data-testid="acceptance-damage-error"`（文案取 `judgement.errors.damage_amount`，如 `请填写赔偿金额`），并保持主按钮 `okButtonProps={{ disabled: !judgement.ok }}` 禁用；切换到 `无损坏` 时不校验/不显示金额错误、不提交金额（`damage_amount` 固定 0），切回 `有损坏` 时保留或重新校验输入值；`notes` 仅 `reject` 分支显示且选填，保持不变。
3. **父层提交与成功文案（`WarehouseManagement.jsx`）**：
   - `submitAcceptance(files, damageAmountYuan, notes, selectedDecision)` 以 `selectedDecision` 为归还验收唯一判定（缺省回退 `current.decision`，delivery 固定 pass）；`buildReturnInspectBody({ decision: effectiveDecision, ... })` 继续生成载荷（`condition` 不出现，pass `damage_amount=0`，reject 必须 >0），成功提示继续按 #3566 三段口径：`验收通过，结算退款已自动发起` / `已发起结算，待顾客补缴 ¥…，补缴完成后订单自动完成` / `已提交定损，等待顾客确认`；确认收货仍 `收货确认成功`；错误继续 `resolveErrorMessage` 透传后端中文 `message`。
   - 行内/扫码入口按钮保持 `无损坏`/`有损坏`（#3566）作为打开统一弹窗的初始选择快捷方式；扫码路径 `closeScanOnSuccess` 与 `hasSn` 门禁不变。

### 1.3 单元/静态测试

1. **新增 `frontend-pc/tests/warehouseAcceptance-3820.test.mjs`**（`node --test`，纯函数）：导入 `sanitizeDamageAmountInput` 与既有 `validateAcceptance`/`buildReturnInspectBody`：
   - 净化表：`'五百元'`/`'abc汉字'`/`'12a.34'` → 仅数字（汉字/字母为空或被剥离）；`'-5'` → 非负数字串（被剥离负号）；`'12.345'` → `'12.34'`；`'1.2.3'` → `'1.23'`；`'.5'` → `'0.5'`；`''`/`null` → `''`；
   - 校验：净化后空/0 仍被 `validateAcceptance` 拒绝并给 `请填写赔偿金额`；`'500'`/`'99.99'` 通过且 `buildReturnInspectBody` 产出 `damage_amount=500`/`99.99`；pass 分支忽略金额产出 `0`；负例：绕过净化直接给非法值时 `buildReturnInspectBody` 抛错不静默落 0。
2. **新增 `frontend-pc/tests/warehouseModalUnified-3820.test.mjs`**（`node --test` 源码接线 + 注入负例，仅辅助静态守卫）：断言 `OrderAcceptanceModal.jsx`：
   - `mode==='inspect'` 统一标题 `归还验收`（无 `归还验收（无损坏）`/`归还验收（有损坏）` 分支标题字面量）；存在 `acceptance-decision-toggle` 与 `无损坏`/`有损坏` 选项；存在 `InputNumber` 且无普通文本 `<Input` 作为赔偿金额（排除 `Input.TextArea` 与照片区 `Input` 导入用法）；
   - `handleOk` 向 `onSubmit` 传第 4 个参数（decision），`WarehouseManagement.submitAcceptance` 使用该 decision 构造 `buildReturnInspectBody`；父层只有一个 `<OrderAcceptanceModal` 实例；
   - 注入负例：恢复旧分支标题 `归还验收（无损坏）` / 把 `InputNumber` 换回 `<Input` / 去掉 `acceptance-decision-toggle` / `OrderAcceptanceModal` 内去掉 decision 回传 → 断言分别判红（每个负例成功变异后 judged=false）。
3. **翻转 `frontend-pc/tests/warehouseTerminology-3566.test.mjs`**：
   - `modalJudgement` 改为断言统一标题 `归还验收`（无 `归还验收（无损坏）`/`归还验收（有损坏）`）、存在 `acceptance-decision-toggle` 与 `无损坏`/`有损坏`、仍含 `确认验收通过` 与 `提交定损` 两个主按钮文案、无「拒绝」字面量；原「分支标题必须存在」断言删除/翻转；
   - 保留列表/扫码按钮 `无损坏`/`有损坏`（≥2 处）与三段成功提示断言；负例 2 改为「注入旧分支标题 `归还验收（无损坏）` → 统一弹窗判据判红」。
4. **保持不变的既有测试**：`warehouseAcceptance-3267.test.mjs`、`warehouseAcceptanceWiring-3267.test.mjs`（两处 PUT 构造器、唯一 `uploadToApi`、`OrderAcceptanceModal` 接线正则需保持 `onSubmit={submitAcceptance}` 与 `onCancel={closeAcceptance}` 连续/可匹配）、`warehouseInlineActions-3567.test.mjs`（行内 SN、只读摘要、单 prompt）继续通过；如正则因 props 顺序需要小幅同步，只允许无语义变化的接线适配并在 Work Summary 说明，禁止放宽 photos/SN 断言。

### 1.4 真实 DOM 证据 harness（`scripts/verify-3820.mjs` + `scripts/verify-3820.sh`）

- 沿用 `scripts/verify-3267.mjs` / `scripts/verify-3566.mjs` 模式：从 `frontend-pc/node_modules/vite/node_modules/esbuild/lib/main.js` 打包真实组件 + antd，在 `~/.cache/ms-playwright` headless Chromium 中渲染/驱动，measurements 写入 `$VERIFY_OUT` JSON；Chromium 缺失 exit 2（基础设施错误，不得当 PASS）。
- `scripts/verify-3820.sh` 新增：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3820`，末行 `verify_lib_finish 3820`；`dirty` 排除 `docs/evidence/3820` 与 `tmp`；支持 `r1|r2|r3|r4|r5|all`；重命令（Chromium/esbuild、`node --test`、`npm run build`、`npx eslint`）逐条经 `heavy-run.sh --scope host`；Node 22（`pick_node`）。
- `scripts/verify-3820.mjs` 支持模式：
  - `modal`（R1）：渲染 `OrderAcceptanceModal`（inspect，初始 decision pass 与 reject 两路 + delivery）；断言只有一个 `.ant-modal`、标题统一 `归还验收 · {orderNo}`、toggle 存在且切换后字段/okText 变化；`InputNumber` 存在（`.ant-input-number-input`）且没有普通文本金额输入；向金额输入注入 `五百元abc` / `12.345` / `-5` / `0`，断言 DOM 值中无汉字、最多两位小数、0/空显示 `acceptance-damage-error` 且提交禁用；注入照片后填 `500` 提交，断言回调 payload `{files:1, amount:500, decision:'reject'}`，切回 `pass` 提交 `{files:1, amount:0, decision:'pass'}`；照片缺失禁用且提示 `请先至少上传 1 张照片`；`errorMessage` 原样显示在 `acceptance-error`；负例：内联旧分支标题/普通文本输入夹具与旧行为判据必须判红。
  - `page`（R2）：打包真实 `WarehouseManagement` + `window.fetch` stub（`GET /api/warehouse/orders`、`POST /api/upload`、`PUT /api/warehouse/orders/:id/return-inspect`、`PUT /api/warehouse/orders/:id/delivery`），渲染 returning 行：点击行内 `无损坏`/`有损坏` 均只出现一个可见 `.ant-modal`（统一标题）；在弹窗内切换选择并提交：无损坏 PUT body `damage_amount=0` + `photos` 长度 1 + `instrument_sn`；有损坏输入 `500` 后 PUT body `damage_amount=500` + `photos`；注入照片后确认收货 PUT body `delivered_at` + `photos`；成功 toast 三段文案与确认收货文案正确；后端错误 `message` 原样显示在 `acceptance-error`；负例：恢复旧分支标题/删除 decision 回传/普通文本输入夹具必须判红。
- `scripts/verify-3820.sh` 各模式：
  - `r1` → `docs/evidence/3820/R1-unified-modal-dom.txt`：`node scripts/verify-3820.mjs modal`（经 heavy），提取 `R1_CHROME_EXIT`/`R1_SINGLE_MODAL`/`R1_UNIFIED_TITLE`/`R1_TOGGLE_SWITCH`/`R1_INPUT_NUMBER`/`R1_CJK_REJECTED`/`R1_DECIMALS_MAX2`/`R1_INLINE_ERROR_DISABLED`/`R1_PASS_REJECT_PAYLOAD`/`R1_PHOTO_GATE_ERROR_ALERT`/`R1_NEG_OLD_COPY`；
  - `r2` → `docs/evidence/3820/R2-page-regression-dom.txt`：`node scripts/verify-3820.mjs page`（经 heavy），提取 `R2_PAGE_RENDER_ERRORS`/`R2_SINGLE_MODAL_PER_ENTRY`/`R2_PAYLOAD_PASS_ZERO`/`R2_PAYLOAD_DAMAGE_500`/`R2_DELIVERY_PAYLOAD`/`R2_SUCCESS_COPY`/`R2_BACKEND_ERROR_MESSAGE`/`R2_NEG_PAGE`；
  - `r3` → `docs/evidence/3820/R3-unit-static-tests.txt`：`node --test frontend-pc/tests/warehouseAcceptance-3820.test.mjs frontend-pc/tests/warehouseModalUnified-3820.test.mjs frontend-pc/tests/warehouseTerminology-3566.test.mjs frontend-pc/tests/warehouseAcceptance-3267.test.mjs frontend-pc/tests/warehouseAcceptanceWiring-3267.test.mjs frontend-pc/tests/warehouseInlineActions-3567.test.mjs`，提取 `R3_UNIT_3820_EXIT`/`R3_TERMINOLOGY_3566_EXIT`/`R3_WIRING_3267_EXIT`/`R3_INLINE_3567_EXIT`/`R3_NEG_UNIFIED_TITLE`/`R3_NEG_INPUT_NUMBER`/`R3_NEG_TOGGLE`/`R3_NEG_DECISION_ARG`；
  - `r4` → `docs/evidence/3820/R4-build-lint.txt`：`cd frontend-pc && npm run build` + `npx eslint src/components/OrderAcceptanceModal.jsx src/pages/WarehouseManagement.jsx src/utils/warehouseAcceptance.js tests/warehouseAcceptance-3820.test.mjs tests/warehouseModalUnified-3820.test.mjs tests/warehouseTerminology-3566.test.mjs`（no-undef=0）+ 植入未定义标识符负例；提取 `R4_PC_BUILD_EXIT`/`R4_PC_ESLINT_EXIT`/`R4_PC_ESLINT_UNDEF`/`R4_PLANT_UNDEF`；
  - `r5` → `docs/evidence/3820/R5-docs.txt`：只读 grep 静态断言 `docs/spec/ui/ui.md` 含 `#3820`、统一标题 `归还验收 ·`、`acceptance-decision-toggle`/表单内选择、`InputNumber`/数字金额/拒绝汉字、且不再要求分支标题 `归还验收（无损坏）`/`归还验收（有损坏）`；`docs/cases/lease.md` 记录 #3820 统一弹窗/数字输入；含旧文档夹具负例；提取 `R5_DOC_UI_UNIFIED`/`R5_DOC_UI_TOGGLE`/`R5_DOC_UI_NUMERIC`/`R5_DOC_OLD_TITLE_REMOVED`/`R5_DOC_CASES_LEASE`/`R5_DOC_AUDIT_EXIT`。
- `/work` 在 fix commit 后干净树运行 `bash scripts/verify-3820.sh all` 生成 R1–R5 产物并写 `docs/evidence/3820/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`diag-feasibility.md`/`fn-contract-check.md`）与 `docs/evidence/3820/pre-ready-3820.json`（`pre-ready-check.sh 3820 --summary-file ... --changed-files ... --evidence-file docs/evidence/3820/evidence.json --report docs/evidence/3820/pre-ready-3820.json`）。

## Core Update

[Core Update Required] —— 先文档后代码：核心 UI 文档与用例文档同步统一弹窗与数字金额输入口径。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §3.12（约 3472-3493 行） | 写 `无损坏分支标题 归还验收（无损坏）、主按钮 确认验收通过；有损坏分支标题 归还验收（有损坏）、主按钮 提交定损`；赔偿金额仅要求 >0 且最多两位小数，未定义控件 | 改为 `#3820` 统一验收弹窗口径：`returning` 行/扫码验收的 `无损坏`/`有损坏` 按钮是同一 `OrderAcceptanceModal` 的初始选择入口（#3566 术语保持）；`mode=inspect` 弹窗标题统一 `归还验收 · 订单号`，弹窗内 `acceptance-decision-toggle`（无损坏/有损坏）切换字段与主按钮 `确认验收通过`/`提交定损`；不再有分支标题 `归还验收（无损坏）`/`归还验收（有损坏）`；赔偿金额使用 `InputNumber` 数字输入，只接受 >0 且最多两位小数，汉字/字母/负数等非数字输入即时剥离/拒绝，空/0/超精度即时提示且提交禁用；后端 `PUT /api/warehouse/orders/:id/return-inspect` 契约（`photos` 必填、`damage_amount` 判定 good/damaged、`notes` 选填）不变 | 核心 UI 文档必须与 Owner 反馈后的统一弹窗/数字输入行为一致 |
| `docs/cases/lease.md`（L-04 seq 6 / 验收相关 control 注释，约 275/441/485 行） | 注释只写 `#3566：...动作按钮为无损坏/有损坏`，controls 列 `定损金额输入` 未说明数字输入/统一弹窗 | 补充 `#3820` 说明：PC 统一验收弹窗内选择无损坏/有损坏（入口按钮为初始选择快捷方式），赔偿金额为数字输入（拒绝汉字/非数字、最多两位小数） | 用例控制的 PC 口径与 UI 文档同步，避免后续审计按旧分裂弹窗口径误判 |

## 被翻转的既有断言

- **既有自动化断言（必须同批更新）**：`frontend-pc/tests/warehouseTerminology-3566.test.mjs` 的 `modalJudgement/modalOk`（约 55-81、110-135 行）原断言「弹窗代码必须包含 `归还验收（无损坏）` 与 `归还验收（有损坏）` 分支标题且不存在通用 `归还验收` 标题」→ 新断言「弹窗统一标题 `归还验收`（`归还验收 · 订单号`），存在 `acceptance-decision-toggle` 与 `无损坏`/`有损坏` 选项，仍含 `确认验收通过`/`提交定损` 文案，不存在 `归还验收（无损坏）`/`归还验收（有损坏）` 旧分支标题」；负例 2 由「恢复通用标题判红」翻转为「恢复旧分支标题判红」。理由：#3820 Owner 要求合并为统一弹窗并在弹窗内选择分支。
- **保持不变的既有断言**：`warehouseTerminology-3566.test.mjs` 的列表/扫码行按钮 `无损坏`/`有损坏`（≥2 处、无动作文案 `通过`/`拒绝`）与成功提示三段口径保持；`warehouseAcceptance-3267.test.mjs` 的照片 ≥1、拒绝金额空/0/负/非数字/超两位小数拒判、载荷字段名逐字对齐（不含 `condition`）、`buildReturnInspectBody` 非法金额抛错保持；`warehouseAcceptanceWiring-3267.test.mjs` 的两处 PUT 构造器带 `photos`、唯一 `uploadToApi`、单一 PUT 出口、无通用兜底串、`OrderAcceptanceModal` 接线保持；`warehouseInlineActions-3567.test.mjs` 的行内 SN 优先/缺失 prompt 兜底/扫码 SN 门禁/弹窗只读摘要/无 SN 输入保持。
- **文档化契约翻转（需 Core Update）**：`docs/spec/ui/ui.md` §3.12「无损坏/有损坏分支标题 `归还验收（无损坏）`/`归还验收（有损坏）`」→「统一弹窗标题 `归还验收 · 订单号`，弹窗内 `无损坏/有损坏` 选择切换字段与主按钮；赔偿金额数字输入拒绝汉字」；依据 = #3820 Owner 反馈。
- **历史证据 runner 说明**：`scripts/verify-3566.mjs` 的 R2 旧分支标题夹具是 #3566 历史证据（pin 于 #3566 修复语义），本单不改其历史产物/token；新语义由 #3820 的 R1/R2/R3 承担。`frontend-pc/tests/warehouseTerminology-3566.test.mjs` 作为仍在运行的 `node --test` 守卫必须同批翻转（见上）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 归还验收统一弹窗 + 表单内选择 + 数字金额输入真实 DOM render/交互（含汉字拒绝、最多两位小数、即时错误、照片必填、错误透传、负例） | `frontend-pc/src/components/OrderAcceptanceModal.jsx`、`frontend-pc/src/utils/warehouseAcceptance.js`、`scripts/verify-3820.mjs`、`scripts/verify-3820.sh` | `bash scripts/verify-3820.sh r1`（esbuild + headless Chromium 真实 DOM `render`/事件驱动 `OrderAcceptanceModal`） | inspect 初始 decision pass/reject + delivery；DOM 输入 `五百元abc`、`12.345`、`-5`、`0`、`500`；文件注入；errorMessage 注入；负例旧分支标题/普通文本输入 | PC Web（Chromium 真实 DOM） | 单一可见 Modal、统一标题 `归还验收 · YL...`、toggle 存在且切换后字段/okText 变化；`.ant-input-number-input` 存在；汉字/字母不进值、最多两位小数、空/0 显示 `acceptance-damage-error` 且提交禁用；照片缺失禁用并提示；500 提交回调 `decision=reject`、pass 提交 `damage_amount=0`；错误 Alert 原样；负例判红；`R1_CHROME_EXIT=0` `R1_SINGLE_MODAL=1` `R1_UNIFIED_TITLE=1` `R1_TOGGLE_SWITCH=1` `R1_INPUT_NUMBER=1` `R1_CJK_REJECTED=1` `R1_DECIMALS_MAX2=1` `R1_INLINE_ERROR_DISABLED=1` `R1_PASS_REJECT_PAYLOAD=1` `R1_PHOTO_GATE_ERROR_ALERT=1` `R1_NEG_OLD_COPY=1` | `bash scripts/verify-3820.sh r1` → `docs/evidence/3820/R1-unified-modal-dom.txt` |
| R2 库管工作台整页真实 DOM 回归：行内/扫码双入口打开同一统一弹窗，提交载荷/成功提示/错误透传不回归，负例判红 | `frontend-pc/src/pages/WarehouseManagement.jsx`、`frontend-pc/src/components/OrderAcceptanceModal.jsx`、`scripts/verify-3820.mjs`、`scripts/verify-3820.sh` | `bash scripts/verify-3820.sh r2`（esbuild + headless Chromium + fetch/upload/API stub 渲染真实 `WarehouseManagement`） | returning 行 `无损坏`/`有损坏` 点击；弹窗内切换选择；`PUT /api/warehouse/orders/:id/return-inspect` payload；`PUT /api/warehouse/orders/:id/delivery` payload；后端错误响应；负例 | PC Web（Chromium 真实 DOM） | 每个入口仅一个可见 Modal + 统一标题；无损坏 PUT body `damage_amount=0`、`photos` 长度 1、含 `instrument_sn`；有损坏 500 → `damage_amount=500`、`photos` 长度 1；确认收货 body 含 `delivered_at`、`photos`；三段成功文案与确认收货文案；后端 message 原样显示；负例判红；`R2_PAGE_RENDER_ERRORS=0` `R2_SINGLE_MODAL_PER_ENTRY=1` `R2_PAYLOAD_PASS_ZERO=1` `R2_PAYLOAD_DAMAGE_500=1` `R2_DELIVERY_PAYLOAD=1` `R2_SUCCESS_COPY=1` `R2_BACKEND_ERROR_MESSAGE=1` `R2_NEG_PAGE=1` | `bash scripts/verify-3820.sh r2` → `docs/evidence/3820/R2-page-regression-dom.txt` |
| R3 单元/静态接线测试与既有回归：净化函数、统一弹窗源码断言、翻转后的 #3566 术语守卫、既有 #3267/#3567 断言通过，注入负例判红 | `frontend-pc/tests/warehouseAcceptance-3820.test.mjs`、`frontend-pc/tests/warehouseModalUnified-3820.test.mjs`、`frontend-pc/tests/warehouseTerminology-3566.test.mjs`、`scripts/verify-3820.sh` | `bash scripts/verify-3820.sh r3`（`node --test` 定向 6 个测试文件，含变异负例） | 净化表 / 校验表 / 源码接线 / 变异负例；既有 #3267/#3567 回归 | PC 前端测试（Node 22 `node --test`；DOM 语义由 R1/R2 承担） | `R3_UNIT_3820_EXIT=0` `R3_TERMINOLOGY_3566_EXIT=0` `R3_WIRING_3267_EXIT=0` `R3_INLINE_3567_EXIT=0` `R3_NEG_UNIFIED_TITLE=1` `R3_NEG_INPUT_NUMBER=1` `R3_NEG_TOGGLE=1` `R3_NEG_DECISION_ARG=1` | `bash scripts/verify-3820.sh r3` → `docs/evidence/3820/R3-unit-static-tests.txt` |
| R4 PC 构建与定向 ESLint：`npm run build` exit 0、改动文件 `no-undef=0`、植入未定义标识符负例被检出 | `scripts/verify-3820.sh` | `bash scripts/verify-3820.sh r4`（Node 22：`cd frontend-pc && npm run build` + `npx eslint` 变更文件 + 植入负例） | fix commit 后干净工作树；Node 22；frontend-pc 依赖可用 | PC Web 构建与 lint | `R4_PC_BUILD_EXIT=0` `R4_PC_ESLINT_EXIT=0` `R4_PC_ESLINT_UNDEF=0` `R4_PLANT_UNDEF=1` | `bash scripts/verify-3820.sh r4` → `docs/evidence/3820/R4-build-lint.txt` |
| R5 核心 UI 文档与用例文档同步修订（`#3820` 统一弹窗、表单内选择、InputNumber 拒绝汉字；旧分支标题被移除）静态断言 | `docs/spec/ui/ui.md`、`docs/cases/lease.md`、`scripts/verify-3820.sh` | `bash scripts/verify-3820.sh r5`（只读 `grep -F` 静态断言 + 旧文档负例） | fix commit 后工作树；先文档后代码 | 文档（Markdown 静态断言） | `R5_DOC_UI_UNIFIED=1` `R5_DOC_UI_TOGGLE=1` `R5_DOC_UI_NUMERIC=1` `R5_DOC_OLD_TITLE_REMOVED=1` `R5_DOC_CASES_LEASE=1` `R5_DOC_AUDIT_EXIT=0` | `bash scripts/verify-3820.sh r5` → `docs/evidence/3820/R5-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | esbuild + headless Chromium 真实组件 `render` 与事件驱动（统一弹窗/切换/数字输入/错误透传）+ 注入负例 |
| R2 | render | esbuild + headless Chromium 真实 `WarehouseManagement` + fetch/upload stub 的整页 DOM 交互回归 + 注入负例 |
| R3 | static | `node --test` 纯函数/源码接线/既有测试回归 + 变异负例（DOM 行为由 R1/R2 承担） |
| R4 | command | `npm run build` + 定向 ESLint + 未定义标识符负例 |
| R5 | static | `docs/spec/ui/ui.md`、`docs/cases/lease.md` 文档口径静态断言 + 旧文档负例 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `OrderAcceptanceModal` open、inspect 初始 `pass`/`reject` 与 delivery；DOM 输入 `五百元abc`、`12.345`、`-5`、`0`、`500`；1 张照片文件注入；`errorMessage='参数不合法：照片不能为空'`；内联旧分支标题与普通文本输入负例夹具 | `bash scripts/verify-3820.sh r1`（`node scripts/verify-3820.mjs modal`，Chromium 真实 DOM） | `docs/evidence/3820/R1-unified-modal-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CHROME_EXIT=0` `R1_SINGLE_MODAL=1` `R1_UNIFIED_TITLE=1` `R1_TOGGLE_SWITCH=1` `R1_INPUT_NUMBER=1` `R1_CJK_REJECTED=1` `R1_DECIMALS_MAX2=1` `R1_INLINE_ERROR_DISABLED=1` `R1_PASS_REJECT_PAYLOAD=1` `R1_PHOTO_GATE_ERROR_ALERT=1` `R1_NEG_OLD_COPY=1` | 出现两个可见 Modal 或旧分支标题 `归还验收（无损坏）`/`归还验收（有损坏）` → `R1_SINGLE_MODAL`/`R1_UNIFIED_TITLE` 不成立；无 toggle 或切换不变字段/按钮 → `R1_TOGGLE_SWITCH` 不成立；赔偿金额仍是普通文本 Input/N 汉字可进输入值 → `R1_INPUT_NUMBER`/`R1_CJK_REJECTED` 不成立；`12.345` 未截断/未拒绝 → `R1_DECIMALS_MAX2` 不成立；空/0 无即时错误或按钮可点 → `R1_INLINE_ERROR_DISABLED` 不成立；缺照片可提交或错误未显示 → `R1_PHOTO_GATE_ERROR_ALERT` 不成立；500/pass 回调值错误 → `R1_PASS_REJECT_PAYLOAD` 不成立；旧行为夹具未被判红 → `R1_NEG_OLD_COPY` 不成立 |
| R2 | 真实 `WarehouseManagement` + fetch stub：`GET /api/warehouse/orders` 返回 1 条 returning 订单（`instrument_sn='SN123'`）与 store upload/return-inspect/delivery stub；行内 `无损坏`/`有损坏` 点击、弹窗内切换、500 输入、错误响应 stub；负例恢复旧分支标题/删 decision 回传/普通文本输入 | `bash scripts/verify-3820.sh r2`（`node scripts/verify-3820.mjs page`，Chromium 真实 DOM） | `docs/evidence/3820/R2-page-regression-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_PAGE_RENDER_ERRORS=0` `R2_SINGLE_MODAL_PER_ENTRY=1` `R2_PAYLOAD_PASS_ZERO=1` `R2_PAYLOAD_DAMAGE_500=1` `R2_DELIVERY_PAYLOAD=1` `R2_SUCCESS_COPY=1` `R2_BACKEND_ERROR_MESSAGE=1` `R2_NEG_PAGE=1` | 任一入口弹出两个 Modal/标题非统一 → `R2_SINGLE_MODAL_PER_ENTRY` 不成立；无损坏 body 非 `damage_amount=0` 或缺 photos/instrument_sn → `R2_PAYLOAD_PASS_ZERO` 不成立；有损坏 body 非 500 或缺 photos → `R2_PAYLOAD_DAMAGE_500` 不成立；确认收货缺 `delivered_at`/photos → `R2_DELIVERY_PAYLOAD` 不成立；成功文案缺失 → `R2_SUCCESS_COPY` 不成立；后端 message 被折叠 → `R2_BACKEND_ERROR_MESSAGE` 不成立；负例未判红 → `R2_NEG_PAGE` 不成立 |
| R3 | 真实 `frontend-pc/tests` 测试文件（新增 2 个 + 翻转 `warehouseTerminology-3566.test.mjs` + 既有 #3267/#3567 测试）与内联变异负例 | `bash scripts/verify-3820.sh r3`（`node --test` 6 文件） | `docs/evidence/3820/R3-unit-static-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UNIT_3820_EXIT=0` `R3_TERMINOLOGY_3566_EXIT=0` `R3_WIRING_3267_EXIT=0` `R3_INLINE_3567_EXIT=0` `R3_NEG_UNIFIED_TITLE=1` `R3_NEG_INPUT_NUMBER=1` `R3_NEG_TOGGLE=1` `R3_NEG_DECISION_ARG=1` | 净化函数漏掉汉字/超两位小数/负数 → `R3_UNIT_3820_EXIT` 非 0；#3566 术语测试仍断言旧分支标题或文案回退 → `R3_TERMINOLOGY_3566_EXIT` 非 0；#3267/#3567 接线/回归破坏 → 对应 EXIT 非 0；负例未判红 → 对应 NEG token 不成立 |
| R4 | fix commit 后干净工作树、Node 22、frontend-pc 依赖；变更源/测试文件 ESLint；植入未定义标识符的临时负例文件 | `bash scripts/verify-3820.sh r4`（`cd frontend-pc && npm run build` + `npx eslint ...` + 植入负例） | `docs/evidence/3820/R4-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_PC_BUILD_EXIT=0` `R4_PC_ESLINT_EXIT=0` `R4_PC_ESLINT_UNDEF=0` `R4_PLANT_UNDEF=1` | `npm run build` 失败 → `R4_PC_BUILD_EXIT` 非 0；ESLint 失败或 `no-undef` 非 0 → 对应 token 不成立；植入负例未被检出 → `R4_PLANT_UNDEF` 不成立；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` |
| R5 | 仓库真身 `docs/spec/ui/ui.md`、`docs/cases/lease.md` + 旧文档文本负例夹具 | `bash scripts/verify-3820.sh r5`（只读 `grep -F`） | `docs/evidence/3820/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_DOC_UI_UNIFIED=1` `R5_DOC_UI_TOGGLE=1` `R5_DOC_UI_NUMERIC=1` `R5_DOC_OLD_TITLE_REMOVED=1` `R5_DOC_CASES_LEASE=1` `R5_DOC_AUDIT_EXIT=0` | ui.md 缺 `#3820` 统一弹窗/表单内选择/数字输入拒绝汉字口径或仍要求旧分支标题 → 对应 token 不成立；lease.md 无 #3820 说明 → `R5_DOC_CASES_LEASE` 不成立；旧文档负例未被检出 → `R5_DOC_OLD_TITLE_REMOVED` 不成立 |

### Assertions

- **R1**：`R1_CHROME_EXIT=0`、`R1_SINGLE_MODAL=1`、`R1_UNIFIED_TITLE=1`、`R1_TOGGLE_SWITCH=1`、`R1_INPUT_NUMBER=1`、`R1_CJK_REJECTED=1`、`R1_DECIMALS_MAX2=1`、`R1_INLINE_ERROR_DISABLED=1`、`R1_PASS_REJECT_PAYLOAD=1`、`R1_PHOTO_GATE_ERROR_ALERT=1`、`R1_NEG_OLD_COPY=1`。
- **R2**：`R2_PAGE_RENDER_ERRORS=0`、`R2_SINGLE_MODAL_PER_ENTRY=1`、`R2_PAYLOAD_PASS_ZERO=1`、`R2_PAYLOAD_DAMAGE_500=1`、`R2_DELIVERY_PAYLOAD=1`、`R2_SUCCESS_COPY=1`、`R2_BACKEND_ERROR_MESSAGE=1`、`R2_NEG_PAGE=1`。
- **R3**：`R3_UNIT_3820_EXIT=0`、`R3_TERMINOLOGY_3566_EXIT=0`、`R3_WIRING_3267_EXIT=0`、`R3_INLINE_3567_EXIT=0`、`R3_NEG_UNIFIED_TITLE=1`、`R3_NEG_INPUT_NUMBER=1`、`R3_NEG_TOGGLE=1`、`R3_NEG_DECISION_ARG=1`。
- **R4**：`R4_PC_BUILD_EXIT=0`、`R4_PC_ESLINT_EXIT=0`、`R4_PC_ESLINT_UNDEF=0`、`R4_PLANT_UNDEF=1`。
- **R5**：`R5_DOC_UI_UNIFIED=1`、`R5_DOC_UI_TOGGLE=1`、`R5_DOC_UI_NUMERIC=1`、`R5_DOC_OLD_TITLE_REMOVED=1`、`R5_DOC_CASES_LEASE=1`、`R5_DOC_AUDIT_EXIT=0`。
- **provenance**：全部产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3820`）；末行 `RESULT: PASS`；token 唯一源为本文 `## Evidence Contract`。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`VERIFY: FAIL`、无 `-run` 的全量 go test；不得以 `tmp/` 或仓库外路径作为产物；不得用源码 grep 替代 R1/R2 的真实 DOM 断言。

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3820/R1-unified-modal-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3820/R2-page-regression-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3820/R3-unit-static-tests.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3820/R4-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3820/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3820.sh r1` | `docs/evidence/3820/R1-unified-modal-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_CHROME_EXIT=0` `R1_SINGLE_MODAL=1` `R1_UNIFIED_TITLE=1` `R1_TOGGLE_SWITCH=1` `R1_INPUT_NUMBER=1` `R1_CJK_REJECTED=1` `R1_DECIMALS_MAX2=1` `R1_INLINE_ERROR_DISABLED=1` `R1_PASS_REJECT_PAYLOAD=1` `R1_PHOTO_GATE_ERROR_ALERT=1` `R1_NEG_OLD_COPY=1` | `R1_CHROME_EXIT=0` `R1_SINGLE_MODAL=1` `R1_UNIFIED_TITLE=1` `R1_TOGGLE_SWITCH=1` `R1_INPUT_NUMBER=1` `R1_CJK_REJECTED=1` `R1_DECIMALS_MAX2=1` `R1_INLINE_ERROR_DISABLED=1` `R1_PASS_REJECT_PAYLOAD=1` `R1_PHOTO_GATE_ERROR_ALERT=1` `R1_NEG_OLD_COPY=1` | 两个可见弹窗或旧分支标题出现 → `R1_SINGLE_MODAL`/`R1_UNIFIED_TITLE` 不成立；无 toggle/切换无效 → `R1_TOGGLE_SWITCH` 不成立；金额非 InputNumber 或汉字可进值 → `R1_INPUT_NUMBER`/`R1_CJK_REJECTED` 不成立；超两位小数未约束 → `R1_DECIMALS_MAX2` 不成立；空/0 无即时错误/可提交 → `R1_INLINE_ERROR_DISABLED` 不成立；500/pass 回调错误 → `R1_PASS_REJECT_PAYLOAD` 不成立；缺照片可提交/错误折叠 → `R1_PHOTO_GATE_ERROR_ALERT` 不成立；旧行为负例未判红 → `R1_NEG_OLD_COPY` 不成立 | dev |
| R2 | `bash scripts/verify-3820.sh r2` | `docs/evidence/3820/R2-page-regression-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_PAGE_RENDER_ERRORS=0` `R2_SINGLE_MODAL_PER_ENTRY=1` `R2_PAYLOAD_PASS_ZERO=1` `R2_PAYLOAD_DAMAGE_500=1` `R2_DELIVERY_PAYLOAD=1` `R2_SUCCESS_COPY=1` `R2_BACKEND_ERROR_MESSAGE=1` `R2_NEG_PAGE=1` | `R2_PAGE_RENDER_ERRORS=0` `R2_SINGLE_MODAL_PER_ENTRY=1` `R2_PAYLOAD_PASS_ZERO=1` `R2_PAYLOAD_DAMAGE_500=1` `R2_DELIVERY_PAYLOAD=1` `R2_SUCCESS_COPY=1` `R2_BACKEND_ERROR_MESSAGE=1` `R2_NEG_PAGE=1` | 入口出现双弹窗/旧标题 → `R2_SINGLE_MODAL_PER_ENTRY` 不成立；PUT 载荷金额/photos/SN 错误 → `R2_PAYLOAD_*` 不成立；delivery 载荷缺字段 → `R2_DELIVERY_PAYLOAD` 不成立；成功文案或后端 message 透传回退 → `R2_SUCCESS_COPY`/`R2_BACKEND_ERROR_MESSAGE` 不成立；页面负例未判红 → `R2_NEG_PAGE` 不成立 | dev |
| R3 | `bash scripts/verify-3820.sh r3` | `docs/evidence/3820/R3-unit-static-tests.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_UNIT_3820_EXIT=0` `R3_TERMINOLOGY_3566_EXIT=0` `R3_WIRING_3267_EXIT=0` `R3_INLINE_3567_EXIT=0` `R3_NEG_UNIFIED_TITLE=1` `R3_NEG_INPUT_NUMBER=1` `R3_NEG_TOGGLE=1` `R3_NEG_DECISION_ARG=1` | `R3_UNIT_3820_EXIT=0` `R3_TERMINOLOGY_3566_EXIT=0` `R3_WIRING_3267_EXIT=0` `R3_INLINE_3567_EXIT=0` `R3_NEG_UNIFIED_TITLE=1` `R3_NEG_INPUT_NUMBER=1` `R3_NEG_TOGGLE=1` `R3_NEG_DECISION_ARG=1` | 净化/校验/接线断言失败 → 对应 EXIT 非 0；旧分支标题断言未翻转或回归 → `R3_TERMINOLOGY_3566_EXIT` 非 0；#3267/#3567 回归失败 → 对应 EXIT 非 0；注入负例未被判红 → 对应 NEG token 不成立 | dev |
| R4 | `bash scripts/verify-3820.sh r4` | `docs/evidence/3820/R4-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_PC_BUILD_EXIT=0` `R4_PC_ESLINT_EXIT=0` `R4_PC_ESLINT_UNDEF=0` `R4_PLANT_UNDEF=1` | `R4_PC_BUILD_EXIT=0` `R4_PC_ESLINT_EXIT=0` `R4_PC_ESLINT_UNDEF=0` `R4_PLANT_UNDEF=1` | 构建失败 → `R4_PC_BUILD_EXIT` 非 0；ESLint 失败/`no-undef` 非 0 → 对应 token 不成立；植入未定义标识符未检出 → `R4_PLANT_UNDEF` 不成立；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` | dev |
| R5 | `bash scripts/verify-3820.sh r5` | `docs/evidence/3820/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R5_DOC_UI_UNIFIED=1` `R5_DOC_UI_TOGGLE=1` `R5_DOC_UI_NUMERIC=1` `R5_DOC_OLD_TITLE_REMOVED=1` `R5_DOC_CASES_LEASE=1` `R5_DOC_AUDIT_EXIT=0` | `R5_DOC_UI_UNIFIED=1` `R5_DOC_UI_TOGGLE=1` `R5_DOC_UI_NUMERIC=1` `R5_DOC_OLD_TITLE_REMOVED=1` `R5_DOC_CASES_LEASE=1` `R5_DOC_AUDIT_EXIT=0` | ui.md 缺统一弹窗/表单内选择/数字输入拒绝汉字口径或仍保留旧分支标题要求 → 对应 token 不成立；lease.md 缺 #3820 说明 → `R5_DOC_CASES_LEASE` 不成立；旧文档负例未被检出 → `R5_DOC_OLD_TITLE_REMOVED` 不成立 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3820 正文（Owner 反馈 A8-2 #3267 验收期间）：① 无损坏/有损坏入口后续表单放入**同一个验收对话框**，在对话框内选择损坏/无损坏；② 赔偿金额用数字输入（InputNumber 或等价组件），只接受合法金额（非负/正数、最多两位小数），拒绝汉字等非数字输入，非法输入输入时即时约束/提示，不靠服务端报错；③ 既有 #3267 照片必填、确认收货/验收成功与错误透传不回归。
  2. 实现真值（baseline `origin/develop` @ `0e2e160b8`）：`frontend-pc/src/components/OrderAcceptanceModal.jsx:1-233`；`frontend-pc/src/utils/warehouseAcceptance.js:1-160`；`frontend-pc/src/pages/WarehouseManagement.jsx:270-381,480-540,740-820`；`frontend-pc/tests/warehouse*`。
  3. 后端契约（只读，不改）：`docs/spec/api/api.md` §6.15/§6.16；`backend/handlers/warehouse.go`（`Photos []string binding:"required"` ×2）。
  4. 核心文档：`AGENTS.md` `## Core Documents` → `docs/spec/ui/ui.md` §3.12；`docs/cases/lease.md`。
  5. 测试基线：`frontend-pc/tests/warehouseAcceptance-3267.test.mjs`、`warehouseAcceptanceWiring-3267.test.mjs`、`warehouseInlineActions-3567.test.mjs`、`warehouseTerminology-3566.test.mjs`；DOM harness 参考 `scripts/verify-3267.mjs`、`scripts/verify-3566.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git grep -n 'MODE_COPY\\|acceptance-damage-amount\\|归还验收（' -- frontend-pc/src docs/spec/ui/ui.md docs/cases/lease.md`；确认当前如 F1–F8；若同区域已有他人修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册；本单不新增/不改端点）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `PUT /api/warehouse/orders/:id/return-inspect` | `backend/main.go:739`；`backend/handlers/warehouse.go` `InspectReturn` | 归还验收既有契约（只读引用；前端继续按 `damage_amount=0` good / `>0` damaged 提交） |
| `PUT /api/warehouse/orders/:id/delivery` | `backend/main.go:825`；`backend/handlers/warehouse.go` `ConfirmDelivery` | 确认收货既有契约（只读引用；回归保护） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3820/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **损坏输入拒绝**：照片 0 张或 >10 张 → 提交禁用并展示 `请先至少上传 1 张照片`/`最多上传 10 张照片`；有损坏分支金额空/0/负数/NaN/超两位小数 → 即时错误 + 禁用（`buildReturnInspectBody` 仍二次拒绝并抛错，绝不落 0）；汉字/字母/符号输入 → `sanitizeDamageAmountInput` 与 `InputNumber.parser` 即时剥离/拒绝，值中不出现非数字；无损坏分支忽略金额固定 `damage_amount=0`。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 只读：`gh` / `git` / `grep` / `sed` / selector / `api-endpoint-check` / `plan-lint` / `contract-tokens --lint-plan`；未运行 npm/vite/eslint/node 测试/全量 pre-ready，未创建 worktree。
  2. `frontend-pc` 无 jsdom/@testing-library/vitest；DOM 行为沿用 #3267/#3566 的 esbuild + headless Chromium（`~/.cache/ms-playwright`）真实组件方案，纯函数/静态接线用 `node --test`（Node 22）。盲区：不覆盖真实浏览器手工操作与预生产弹窗截图；负例夹具与真实组件同源打包并断言判据会判红。
  3. 既有 `scripts/verify-3267.mjs` 的组件 props 兼容：保留 `decision` prop 作为初始选择，R1/R2 新 harness 覆盖切换后的真实 decision；历史 #3267/#3566 证据 runner 不重跑，仍运行的 `node --test` 守卫按 `## 被翻转的既有断言` 翻转。
  4. 测试不引入新依赖（仅使用现有 antd `InputNumber`/`Radio`/`Segmented` 可用组件、esbuild、Chromium）。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|---|---|
| D1 统一归还验收弹窗：`OrderAcceptanceModal` 在 `mode='inspect'` 下标题统一 `归还验收 · 订单号`，表单内提供 `无损坏/有损坏` 选择控件（`acceptance-decision-toggle`）切换字段与主按钮 `确认验收通过`/`提交定损`；父层仅一个 `<OrderAcceptanceModal>` 实例；列表行/扫码弹窗的 `无损坏`/`有损坏` 按钮保留为同一弹窗的初始选择快捷入口（#3566 术语不回归） | Architect 已锁定（#3820 Owner 反馈 1 + #3566 术语保持） |
| D2 赔偿金额改数字输入：使用 antd `InputNumber`（`min=0`、`precision=2`、`step=0.01`、`controls=false`、`prefix="¥"`、`data-testid="acceptance-damage-amount"`），新增 `sanitizeDamageAmountInput` 即时剥离汉字/字母/负号等非数字并最多两位小数；空/0/超精度即时错误 `acceptance-damage-error` + 禁用提交；`validateAcceptance`/`buildReturnInspectBody` 作为二次防线 | Architect 已锁定（#3820 Owner 反馈 2） |
| D3 后端与载荷契约不变：两处 PUT 的 `photos` 必填、`return-inspect` 字段 `instrument_sn/scan_time/photos/damage_amount/notes`（无 `condition`）、`delivery` 字段 `delivered_at/photos`；成功提示三段口径与后端中文错误透传保持；不改 `backend/`、DB、migration、`docs/spec/api/api.md` | Architect 已锁定（#3267/#3566 回归保护 + Endpoint Table Rule） |
| D4 弹窗内切换后的 decision 是提交与成功文案的唯一权威：`onSubmit(files, damageAmountYuan, notes, decision)` 回传，父层 `submitAcceptance` 以该 decision 构造 `buildReturnInspectBody` 与成功提示；旧 `decision` prop 仅作初始选择/兼容 | Architect 已锁定 |
| D5 Core Update：`[Core Update Required]`，先按 `## Core Update` 修订 `docs/spec/ui/ui.md` §3.12 与 `docs/cases/lease.md`，再改代码/测试；翻转 `frontend-pc/tests/warehouseTerminology-3566.test.mjs` 分支标题断言，新增 2 个 `node --test` 文件；历史 `scripts/verify-3566.mjs` 不重跑 | Architect 已锁定 |
| D6 选择器/检查模块与证据行：`WARN:CHECK_UNKNOWN_TAG enhancement/status:todo/size:S/frontend-ux/docs` 为流程/领域标签；已选并读取 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`diag-feasibility.md`/`fn-contract-check.md`；未选模块按 `SKIP:CHECK_NOT_SELECTED`；证据 5 行 R1–R5 严格 source `verify-lib.sh` + `verify_lib_finish 3820`，真实 DOM 由 R1/R2、回归由 R3、构建 lint 由 R4、文档由 R5 承担 | Architect 已锁定 |

## Out of Scope

- 不改后端/API/DB/migration/handler（`backend/handlers/warehouse.go`、`backend/main.go`、`docs/spec/api/api.md` 均不改）；不新增/修改路由。
- 不改确认收货（`delivery`）业务流、照片数量/存储链路、上传入口 `uploadToApi`、订单/结算/退款计算与状态机。
- 不移除/改名列内与扫码验收的 `无损坏`/`有损坏` 动作按钮（#3566 术语保持）；不新增第二个验收 Modal 或额外表单弹窗。
- 不改移动端 H5/weapp 归还验收页面；不改 `docs/cases/h5-weapp-differences.md`。
- 不改 `AccountCancel`/其他页面；不修改历史 `docs/evidence/3566`、`scripts/verify-3566.mjs` 的既有历史证据产物与 token；不运行全量 `go test ./...` / 全量 pre-ready 本地重复 gate（全量回归由批次 gate 承担）。
- 不包含预生产/生产真机回归与部署（部署侧验收由后续流程执行）。

### Workload

- Size: S
- Basis: 3 个 PC 前端源码（`OrderAcceptanceModal.jsx`、`WarehouseManagement.jsx`、`warehouseAcceptance.js`）+ 2 个新 `node --test` 文件 + 翻转 1 个既有测试文件 + 1 套证据 runner/harness（`scripts/verify-3820.sh`/`scripts/verify-3820.mjs`）+ 2 份文档（`docs/spec/ui/ui.md`、`docs/cases/lease.md`）；无后端/DB/新依赖/外部依赖。
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-pc/src/components/OrderAcceptanceModal.jsx`
- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `frontend-pc/src/utils/warehouseAcceptance.js`
- `frontend-pc/tests/warehouseAcceptance-3820.test.mjs`
- `frontend-pc/tests/warehouseModalUnified-3820.test.mjs`
- `frontend-pc/tests/warehouseTerminology-3566.test.mjs`
- `scripts/verify-3820.mjs`
- `scripts/verify-3820.sh`

文档：

- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`

证据产物：

- `docs/evidence/3820/plan.md`
- `docs/evidence/3820/R1-unified-modal-dom.txt`
- `docs/evidence/3820/R2-page-regression-dom.txt`
- `docs/evidence/3820/R3-unit-static-tests.txt`
- `docs/evidence/3820/R4-build-lint.txt`
- `docs/evidence/3820/R5-docs.txt`
- `docs/evidence/3820/evidence.json`
- `docs/evidence/3820/pre-ready-3820.json`

*Model: DeepSeek V4.1 Flash 1214*


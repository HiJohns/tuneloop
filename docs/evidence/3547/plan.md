## Accepted Plan (Rev 1)

Issue: #3547 — [Follow-up][UX] 实名审核驳回原因仅在「其他（见审核备注）」时必填，标准驳回类型不强制填写备注
Checks-Index: v1

Tags: code:go, ui, doc, api-contract

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,code:go,ui,doc,api-contract" --files "backend/handlers/face_review.go,backend/handlers/face_review_reject_reason_3547_test.go,backend/handlers/face_review_name_check_3298_test.go,backend/handlers/face_review_1791_test.go,backend/handlers/face_review_history_test.go,backend/handlers/bind_migration_2880_test.go,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/src/utils/faceReviewCheck.js,frontend-pc/tests/faceReviewCheck-3298.test.mjs,frontend-pc/tests/faceReviewCheck-3547.test.mjs,scripts/verify-3547.mjs,scripts/verify-3547.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_UNKNOWN_TAG enhancement`：GitHub 分类标签，不在 `prompts/checks/index.tsv`，不映射检查模块；在此显式登记，不静默忽略（Decision Lock D6）。
> - `WARN:CHECK_CAP dropped=…`：被丢弃模块逐个内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED <module>`——
>   `SKIP:CHECK_NOT_SELECTED enum-validation`（内联：`reject_code` 仍固定 5 值 `name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other`，不新增/删除枚值，不新增 DB 列）；
>   `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（内联：见 `## Core Update` 与 R4）；
>   `SKIP:CHECK_NOT_SELECTED design-doc-coverage`（内联：用户可见行为变化全部落在 `ui.md` / `api.md` / `cases/id-photos.md`，见 R4）；
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：角色 × 状态控件对照见 §1.4；控件可见可点由 R2 的真实 DOM 渲染+交互承担，不用源码 grep 替代）；
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：PC 无组件测试运行器，渲染证据沿用 #3298/#3519 的 esbuild + headless Chromium，见 R2 与 D5）；
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不新增吞错路径；校验失败仍 40002 直接返回，不落库）；
>   `SKIP:CHECK_NOT_SELECTED reachability`（内联：入口为既有生产路由 `POST /api/admin/face-review/:batchId` 的 `Review` reject 分支，R1 通过真实 handler 覆盖标准码/other/校验顺序三态）；
>   `SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：R1 为真实 PG 定向用例，R2 为真实 DOM，R3 为 node --test + ESLint + PC 构建，R4 为文档锚点；每条均含负例）；
>   `SKIP:CHECK_NOT_SELECTED i18n-scan` / `presentation-contract`（内联：仅改 PC 中文审核文案与后端中文文案，不引入共享 section/label/locale 契约）；
>   `SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（内联：无 DDL / 无模型列变更，仅复用既有 `audit_logs.details` JSONB 增加 `reject_note` 键）；
>   `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：§1.4 的角色 × 状态控件对照，R2 DOM 断言覆盖「标准类型可空提交」「其他类型需原因」两态）；
>   `SKIP:CHECK_NOT_SELECTED import-removal` / `external-api-check` / `fn-contract-check` / `frontend-diag` / `diag-feasibility` / `data-replay` 系列（内联：无文件移动、无出站第三方 API、无异步返回类型变更、非数据/报表链路）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据由 `/work` 在 heavy worker 生成。

## 0. 事实口径（只读核对，2026-12-16）

| # | 事实 | 位置 |
|---|------|------|
| F1 | 前端 `validateRejectForm` 无条件要求 `reason` 非空（与类型无关） | `frontend-pc/src/utils/faceReviewCheck.js:145-155` |
| F2 | PC 驳回弹窗文本框 placeholder 写「驳回原因（必填，将展示给顾客并写入审核备注）」，按钮 disabled 取 `!gate.ok`；顶部说明「驳回类型与原因都会展示给顾客」 | `frontend-pc/src/components/FaceReviewModals.jsx:254-321`（：268、：287、：291、：306） |
| F3 | 后端 `Review` 校验顺序为 `reason` 非空（对所有 reject）→ `validRejectCode(req.RejectCode)`；文案 `reason is required for reject` | `backend/handlers/face_review.go:300-309` |
| F4 | 后端 `rejectReasonText(code, note)` 对所有类型都把非空 `note` 拼成 `（审核备注：<note>）` 后缀 | `backend/handlers/face_review.go:575-584` |
| F5 | reject 审计快照含 `reject_reason`（结构化文案）与 `reject_code`，**无**原始 note 键 | `backend/handlers/face_review.go:481-488` |
| F6 | 顾客可见文案同时落 `face_capture_batches.reject_reason` 与通知 `content`（`+rejectText`） | `backend/handlers/face_review.go:358`、`:418-422`、`:514-522` |
| F7 | `docs/spec/api/api.md` 当前写 `reason`「驳回原因（reject 时必填）」、校验顺序 `reason → reject_code`、文案「审核备注非空时追加（审核备注：<reason>）」 | `docs/spec/api/api.md:6024`、`:6031`、`:6059` |
| F8 | `docs/spec/ui/ui.md` §2.6.2c 当前写驳回「必须选类型并填写原因；两者齐备前『确认驳回』禁用」 | `docs/spec/ui/ui.md:1084` |
| F9 | `docs/cases/id-photos.md` 当前 controls 写「驳回按钮（必填类型+原因）」，gate 写 `reject 必填 reject_code + reason` | `docs/cases/id-photos.md:184`、`:191` |
| F10 | 既有测试/夹具固化了旧语义「所有 reject 必须 reason」或「标准码文案带审核备注」：`face_review_name_check_3298_test.go:173-175`（无 reason 仍报 reason）、`bind_migration_2880_test.go:312`（reject 无 reason 触发 business 分支）、`face_review_1791_test.go:177-205`（standard 文案/通知含备注）、`face_review_history_test.go:160-183`（history 文案含备注）、`frontend-pc/tests/faceReviewCheck-3298.test.mjs:135-145`（标准码缺 reason 判 false） | 对应文件行号 |
| F11 | `reject_code` 码表 5 值前后端各一处唯一来源（`REJECT_CODE_OPTIONS` / `validRejectCode`），本单不改码表 | `frontend-pc/src/utils/faceReviewCheck.js:13-20`、`backend/handlers/face_review.go:551-558` |
| F12 | 端点已注册且本单不改路由：`POST /api/admin/face-review/:batchId`（Review）、`GET /api/admin/face-review/history`（History） | `backend/main.go:381-385` |
| F13 | 无 DB schema 变更：只需复用 `audit_logs.details` JSONB 写入可选 `reject_note` 键，不新增模型列/迁移 | `backend/handlers/face_review.go:481-511`；`backend/models/models.go` |

## 1. 变更设计（实现前锁定）

### 1.1 后端 `backend/handlers/face_review.go`

1. **校验顺序改为 `reject_code` → `other` 的 `reason` → 批次 404 → 其余既有顺序**：
   - `req.Action == "reject" && !validRejectCode(req.RejectCode)` → 400 `40002` + 既有 `rejectCodeRequiredMessage`；
   - 仅当 `req.Action == "reject" && req.RejectCode == "other" && strings.TrimSpace(req.Reason) == ""` → 400 `40002` + 保持既有文案 `reason is required for reject`（不改变既有精确文案断言；该文案现在只对应 `other` 缺原因）。
   - 标准 4 类（`name_mismatch` / `id_photo_unclear` / `selfie_mismatch` / `id_expired`）允许 `reason` 缺失/空串/纯空白，直接通过。
   - 更新校验注释为：`reject_code → other reason → batch(404) → second_doc → 5 项实名 → 姓名确认`。
2. **顾客可见文案 `rejectReasonText(code, note)`**：
   - 标准 4 类：恒为 `<标签>：<顾客指引>`，**不追加** `（审核备注：...）` 后缀（即员工可选填写的备注不展示给顾客）；
   - `other`：保持 `<标签>：<顾客指引>（审核备注：<trimmed note>）`（`other` 必填 note，故非空）。
3. **审计快照**：
   - 保留 `snapshot["reject_reason"] = rejectText`、`snapshot["reject_code"] = req.RejectCode`；
   - 若 `strings.TrimSpace(req.Reason) != ""`，新增 `snapshot["reject_note"] = strings.TrimSpace(req.Reason)`（标准 4 类可选备注也留痕，便于追溯；空则省略该键）。不改变其它快照键与历史响应字段；DB schema 不变。

### 1.2 前端纯函数 `frontend-pc/src/utils/faceReviewCheck.js`

`validateRejectForm({ rejectCode, reason })`：

- `rejectCode` 为空 → `errors.reject_code = '请选择驳回类型'`（不变）；
- `rejectCode` 不在 `REJECT_CODE_VALUES` → `errors.reject_code = '驳回类型无效'`（不变）；
- 仅 `rejectCode === 'other' && !trimmed(reason)` → `errors.reason = '请填写驳回原因'`；
- 标准 4 类即使 `reason` 为空/空白也 `ok: true`。

`buildRejectPayload({ rejectCode, reason })` 保持形状 `{ action: 'reject', reject_code: rejectCode, reason: trimmed(reason) }`（标准码无备注时 `reason` 为 `''`，后端接受；`other` 由前端门控保证非空）。

### 1.3 前端弹窗 `frontend-pc/src/components/FaceReviewModals.jsx`

`FaceReviewRejectModal`：

- 顶部说明改为「驳回类型会展示给顾客；仅「其他（见审核备注）」需要填写驳回原因/审核备注。」；
- 文本框 placeholder 按类型切换：
  - `rejectCode === 'other'` → `驳回原因（必填，将展示给顾客并写入审核备注）`；
  - 其他/未选 → `审核备注（选填，仅供内部留痕；标准驳回类型无需填写）`；
- 「确认驳回」按钮 `disabled` 仍取 `!gate.ok`（因此标准 4 类选中后立即可用；`other` 未填原因仍禁用）；
- 当 `rejectCode === 'other'` 且 `trimmed(reason)` 为空时，文本框下方显示可见提示 `选择「其他」时请填写驳回原因`（`data-testid="reject-other-reason-hint"`），满足「前端禁用提交 + 提示」；
- 保持受控弹窗、会话重置与 `buildRejectPayload` 唯一载荷来源不变。

### 1.4 控件对照（角色 × 状态）

| 角色 | 状态 | 位置 | 操作 | 控件（PC，可见可点） |
|------|------|------|------|----------------------|
| 平台员工 | 驳回弹窗初始 | `/face-review` 待审核行 → 驳回 | 选择驳回类型 | 驳回类型 `Select`（5 类）+「确认驳回」禁用 |
| 平台员工 | 已选标准 4 类、未填备注 | 驳回弹窗 | 直接提交驳回 | 标准类型选中后「确认驳回」可见可用（placeholder 为选填备注）+ 提交载荷 `reason:''` |
| 平台员工 | 已选「其他（见审核备注）」、未填原因 | 驳回弹窗 | 补填原因 | 「确认驳回」禁用 + 可见提示 `选择「其他」时请填写驳回原因` + 文本框必填 placeholder |
| 平台员工 | 已选「其他」、已填原因 | 驳回弹窗 | 提交驳回 | 「确认驳回」可见可用 + 载荷 `{reject_code:'other', reason:'...'}` |

### 1.5 既有断言翻转清单（AGENTS.md §语义变更：必须翻转旧断言）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `backend/handlers/face_review_name_check_3298_test.go:173-175` | `{"action":"reject"}` → 400 `reason is required for reject` | 400 `reject_code is required for reject`（缺类型先报类型）；在新增测试文件补「`reject_code=other` 缺 reason → 400 `reason is required for reject`」负例 | 校验顺序改为 `reject_code` 先于 `other` reason |
| `backend/handlers/bind_migration_2880_test.go:312` | body `{"action":"reject"}` → 40002 `reason is required for reject` | body 改为 `{"action":"reject","reject_code":"other"}` → 仍 40002 同文案 | 保留 #2880 对「业务支码与文案逐字保持」的断言，仅调整触发分支到 `other` |
| `backend/handlers/face_review_1791_test.go:189,205` | `RejectReason` 与通知含「照片与证件不符」（standard 码） | `NotContains` 两者含该备注与 `审核备注`；断言 `audit_logs.details` 含 `reject_note` 原文 | 标准码顾客可见文案不带备注后缀，备注留审计 |
| `backend/handlers/face_review_history_test.go:183` | history `reject_reason` 含「证件模糊」（standard 码） | `NotContains` 备注；含类型标签+指引；audit `details` 的 `reject_note` 仍含「证件模糊」（:168 保留） | 标准码文案去掉备注后缀、快照留原始备注 |
| `frontend-pc/tests/faceReviewCheck-3298.test.mjs:135-145` | `validateRejectForm({rejectCode:'name_mismatch'})` 为 `false`（类型+原因都必填） | 标准码空原因 `true`；`other` 空原因 `false`；`other` 带原因 `true` | 仅 `other` 必填原因 |

> 历史证据脚本 `scripts/verify-3298.mjs` / `scripts/verify-3298.sh` 与其固定 pin 的旧 artifact 不修改（冻结历史证据）；新语义由本单 `scripts/verify-3547.*` 与 R1–R4 承担，见 Out of Scope。

### 1.6 测试与证据设计

- 新增 `backend/handlers/face_review_reject_reason_3547_test.go`（真实 PG，使用 `testfixtures.SetupTestDB(t)` + 既有 `setupReviewUser` / `faceReviewRouter` / `postReview`）：
  - `TestFaceReviewRejectReason_StandardNoReason_3547`：`name_mismatch` 无 `reason`（与仅空白）→ 200；批次 `rejected`；`RejectReason` 精确等于 `姓名与身份证不一致：请重新上传本人身份证照片；如证件信息有误，请联系平台客服更正姓名`（不含 `（审核备注`）；通知 `content` 同源且不含备注后缀；审计快照 `reject_code=name_mismatch`、`reject_reason` 同文案、无 `reject_note` 键。
  - `TestFaceReviewRejectReason_StandardWithNote_3547`：`id_photo_unclear` + `reason:"  证件模糊  "` → 200；`RejectReason` 与通知均**不含**「证件模糊」/`（审核备注`；审计快照 `reject_code=id_photo_unclear`、`reject_note="证件模糊"`。
  - `TestFaceReviewRejectReason_OtherRequired_3547`：`other` 无 reason 与纯空白 reason 均 400 `reason is required for reject`，批次仍 `pending` 且无 audit 行；`other` 带 reason → 200，文案含「其他（见审核备注）」+指引+`（审核备注：<note>）`，通知同源，审计 `reject_code=other` + `reject_note`。
  - `TestFaceReviewRejectReason_Order_3547`：缺 `reject_code`（无论有无 reason）× 非法码 → 400 报 `reject_code is required for reject`（证明 code 在 other-reason 之前校验）。
  - 每个用例打印可机断言的 `R1_*=<0|1>` token（见 Evidence Contract）。
- 既有断言翻转见 §1.5；`face_review_notify_3545_test.go` 用 `rejectReasonText` 公式计算期望，函数语义更新后保持自洽，无需改断言。
- 新增 `frontend-pc/tests/faceReviewCheck-3547.test.mjs`（`node --test`）：真值表覆盖标准 4 类空/空白 reason 均 `ok:true`、`other` 空/空白 reason `false`、`other` 有 reason `true`、缺码/非法码 `false`、`buildRejectPayload` 形状与 trim；并带两条可执行注入负例（把实现改成「标准码也必须 reason」→ `R3_NEG_STD_REQUIRED_RED=1`；把实现改成「other 也可空 reason」→ `R3_NEG_OTHER_OPTIONAL_RED=1`）。
- 修改 `frontend-pc/tests/faceReviewCheck-3298.test.mjs` 翻转旧断言并输出 `R3_LEGACY_3298_FLIP=1`。
- 新增 `scripts/verify-3547.mjs`（esbuild 打包真实 `FaceReviewRejectModal` + headless Chromium，沿用 `scripts/verify-3298.mjs` 模式）：
  - 场景 A（标准类型）：打开弹窗初始「确认驳回」禁用 → 打开下拉选「姓名与身份证不一致」→ 未填原因按钮立即可用 → 点击提交，捕获载荷 `{action:'reject', reject_code:'name_mismatch', reason:''}`；placeholder 为选填备注。
  - 场景 B（`other`）：重开弹窗选「其他（见审核备注）」→ 未填原因按钮仍禁用且可见提示 `选择「其他」时请填写驳回原因` → 填入「请补充材料」→ 按钮可用 → 点击提交，载荷 `{reject_code:'other', reason:'请补充材料'}`。
  - 植入副本负例：把 modal 的 gate 替换为「只要有 reject_code 就 ok」（去掉 other 原因门）→ 场景 B 未填原因即可提交 → 负例判据 `R2_DOM_PLANT_OTHER_GATE_RED=1`（表示可检出；若实现/判据损坏则为 0）。
- 新增 `scripts/verify-3547.sh`：r1–r4 四个模式；`source scripts/verify-lib.sh` + `scripts/go-test-guard.sh` + `heavy-run.sh`；首行 provenance + 末行 `RESULT:`；go 模式只用 `-run` 定向选择器；Chromium 缺失 exit 2（不得当 PASS）。
  - r1：`cd backend && heavy go test ./handlers -run '^(TestFaceReviewRejectReason_StandardNoReason_3547|TestFaceReviewRejectReason_StandardWithNote_3547|TestFaceReviewRejectReason_OtherRequired_3547|TestFaceReviewRejectReason_Order_3547|TestFaceReviewNameCheck_RejectCodeRequired_3298|TestFaceReviewNameCheck_RejectStructuredReason_3298|TestBindMigration2880_BusinessBranch|TestFaceReview_Reject|TestFaceReviewHistory_RejectAndActionFilter_2242)$' -v -count=1 -timeout 15m`，断言顶层 `--- PASS` 数 = 9 且 token 全为期望值。
  - r2：`node scripts/verify-3547.mjs reject`（经 heavy-run）+ 读取 measurements。
  - r3：`node --test frontend-pc/tests/faceReviewCheck-3547.test.mjs frontend-pc/tests/faceReviewCheck-3298.test.mjs` + 定向 ESLint（3 个 PC 文件）+ `cd frontend-pc && vite build`。
  - r4：文档锚点静态计数（api.md / ui.md / cases/id-photos.md）。

### 1.7 文档

- `docs/spec/api/api.md`：`reason` 字段改为「驳回原因（仅 `reject_code=other` 时必填；标准 4 类选填，空串接受）」；校验顺序改为 `reject_code → other reason → batch(404) → ...`；逻辑段与文案段写明标准 4 类文案只含标签+指引（不追加审核备注），`other` 追加 `（审核备注：<reason>）`；快照段补 `reject_note`（可选原始备注）键。
- `docs/spec/ui/ui.md` §2.6.2c 驳回操作：必须选 5 类之一；标准 4 类原因选填、选中即允许提交；仅「其他（见审核备注）」必填原因且未填时禁用+提示；顾客侧文案口径同上。
- `docs/cases/id-photos.md`：controls 改为「驳回按钮（必选类型；仅『其他』时必填原因）」；gate 改 `reject 必选 reject_code（5 值之一，缺失/非法 → 40002）；仅 reject_code=other 时必填 reason（缺失/空白 → 40002）；标准 4 类 reason 选填（空串接受）`；rule 同步标准文案不含审核备注后缀、other 才带备注。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内；`docs/cases/id-photos.md` 为实名认证用例权威。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `reason` 写「reject 时必填」；校验顺序 `reason → reject_code`；文案写「审核备注非空时追加」；快照键无 `reject_note` | 写清仅 `other` 必填 reason、校验顺序 `reject_code → other reason`、标准 4 类文案不带备注后缀、`other` 才追加、快照新增可选 `reject_note` | API 校验合同变化，前后端/第三方调用语义必须唯一口径 |
| `docs/spec/ui/ui.md` | §2.6.2c 写「必须选类型并填写原因；两者齐备前禁用」 | 改为「必选类型；标准 4 类原因选填，选中即可提交；仅『其他』必填原因并提示禁用」 | 审核弹窗交互变化必须有设计口径，审计据此判定控件 |
| `docs/cases/id-photos.md` | controls「驳回按钮（必填类型+原因）」；gate `reject ... + reason` | controls/gate/rule 按新语义同步（标准类空 reason 通过、other 缺 reason 400、文案无备注后缀） | 用例是审核行为验收来源，必须与实现一致 |

> 与核心文档其余约束**无冲突**：`reject_code` 5 值码表、姓名一致确认门、不展示身份证号明文、审计/通知同源落库口径全部保持不变；本单只调整 reason 必填条件与标准类型文案后缀。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端驳回校验/文案/通知/审计：标准 4 类空 reason 接受且文案无备注后缀、可选备注留审计；`other` 缺/空白 reason 400 且批次不变；校验顺序 code 先于 other reason；既有 #3298/#2880/#1791/#2242 断言按新语义翻转通过 | `backend/handlers/face_review.go`、`backend/handlers/face_review_reject_reason_3547_test.go`、`backend/handlers/face_review_name_check_3298_test.go`、`backend/handlers/face_review_1791_test.go`、`backend/handlers/face_review_history_test.go`、`backend/handlers/bind_migration_2880_test.go` | `POST /api/admin/face-review/:batchId` → `bash scripts/verify-3547.sh r1` | 真实 PG 测试库；fixture=pending 批次 + standard 无 reason / standard 空白 reason / standard 带备注 / other 无 reason / other 空白 reason / other 带 reason / 缺 code / 非法 code | backend（Go 定向用例，真实 handler+DB） | `R1_STD_EMPTY_REASON_200=1`、`R1_STD_TEXT_NO_NOTE=1`、`R1_STD_NOTIFY_NO_NOTE=1`、`R1_STD_AUDIT_CODE=1`、`R1_STD_NOTE_NOT_VISIBLE=1`、`R1_STD_AUDIT_NOTE_KEPT=1`、`R1_OTHER_EMPTY_REASON_400=1`、`R1_OTHER_BLANK_REASON_400=1`、`R1_OTHER_WITH_REASON_200=1`、`R1_OTHER_TEXT_WITH_NOTE=1`、`R1_OTHER_BATCH_PENDING_ON_400=1`、`R1_CODE_BEFORE_REASON=1`、`R1_CASES_PASSED=9` | `bash scripts/verify-3547.sh r1 > docs/evidence/3547/R1-backend-reason.txt 2>&1` |
| R2 PC 驳回弹窗真实 DOM：标准类型选中后无原因即可提交且载荷 `reason:''`；other 未填原因禁用并显示提示、填入后提交且载荷含原因；植入副本负例可检出 | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`scripts/verify-3547.mjs` | 真实 DOM `render(` + 下拉选择/输入/点击 → `bash scripts/verify-3547.sh r2` | fixture=A 标准类型（name_mismatch，无备注）/ B other（无原因 → 填原因）；植入副本（去掉 other 原因门） | PC（headless Chromium 真实 DOM，`evidence_type: render`） | `R2_DOM_STD_SUBMIT_NO_REASON=1`、`R2_DOM_STD_PAYLOAD_EMPTY_REASON=1`、`R2_DOM_OTHER_DISABLED_NO_REASON=1`、`R2_DOM_OTHER_HINT_VISIBLE=1`、`R2_DOM_OTHER_ENABLED_WITH_REASON=1`、`R2_DOM_OTHER_PAYLOAD=1`、`R2_DOM_RENDER_ERRORS=0`、`R2_DOM_PLANT_OTHER_GATE_RED=1` | `bash scripts/verify-3547.sh r2 > docs/evidence/3547/R2-reject-modal.txt 2>&1` |
| R3 前端纯函数/接线：标准 4 类空原因 ok、other 空原因拒绝、旧 #3298 断言翻转通过、注入负例可检出、ESLint 无 no-undef、PC 构建通过 | `frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/tests/faceReviewCheck-3547.test.mjs`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs` | `node --test` + 定向 ESLint + `vite build` → `bash scripts/verify-3547.sh r3` | Node 22；修后源码真身；2 个测试文件（含注入负例） | PC（static 单测/接线/构建，见 D5） | `R3_STD_EMPTY_OK=1`、`R3_OTHER_REQUIRED=1`、`R3_LEGACY_3298_FLIP=1`、`R3_NEG_STD_REQUIRED_RED=1`、`R3_NEG_OTHER_OPTIONAL_RED=1`、`R3_ESLINT_NO_UNDEF=0`、`R3_PC_BUILD_EXIT=0` | `bash scripts/verify-3547.sh r3 > docs/evidence/3547/R3-frontend-wiring.txt 2>&1` |
| R4 三份文档口径同步：api reason 选填/校验顺序/文案无后缀、ui 仅 other 必填、cases controls/gate 更新 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3547.sh r4` | 修后干净树（静态锚点计数） | 文档（仓库内 Markdown） | `R4_API_REASON_OPTIONAL=1`、`R4_API_VALIDATION_ORDER=1`、`R4_API_STD_NO_SUFFIX=1`、`R4_UI_OTHER_REQUIRED=1`、`R4_CASES_GATE_UPDATED=1` | `bash scripts/verify-3547.sh r4 > docs/evidence/3547/R4-docs.txt 2>&1` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupReviewUser(t)` 的 pending 批次；请求体 7 态：`{action:'reject',reject_code:'name_mismatch'}`、`{...,'id_photo_unclear',reason:'   '}`、`{...,'id_photo_unclear',reason:'证件模糊'}`、`{...,'other'}`、`{...,'other',reason:'   '}`、`{...,'other',reason:'请补充材料'}`、`{action:'reject'}`/非法码；另跑翻转后的 #3298 RejectCodeRequired/RejectStructuredReason、#2880 BusinessBranch、#1791 FaceReview_Reject、#2242 History_RejectAndActionFilter | `FaceReviewHandler.Review`（`POST /api/admin/face-review/:batchId`）与 `FaceReviewHandler.History`（`GET /api/admin/face-review/history`）；真实 PG handler 路径 | `docs/evidence/3547/R1-backend-reason.txt`（文本：provenance + token + `RESULT:`） |
| R2 | DOM A=`{kind:'registration'}` + 选 `name_mismatch` 不填原因 → 提交；DOM B=选 `other` 不填原因（禁用+提示）→ 填 `请补充材料` → 提交；植入副本去掉 other 原因门 | `render(<FaceReviewRejectModal open record=… onSubmit=…>)`（真实组件，headless Chromium） | `docs/evidence/3547/R2-reject-modal.txt` |
| R3 | 修后源码真身 + `faceReviewCheck-3547.test.mjs` + 翻转后的 `faceReviewCheck-3298.test.mjs`；Node 22；定向 ESLint；`vite build` | `node --test`、`npx eslint src/pages/admin/face-review/index.jsx src/components/FaceReviewModals.jsx src/utils/faceReviewCheck.js`、`cd frontend-pc && vite build` | `docs/evidence/3547/R3-frontend-wiring.txt` |
| R4 | 仓库内三份 Markdown 真身 | `bash scripts/verify-3547.sh r4`（`grep -c` 静态锚点，无网络/无 DB） | `docs/evidence/3547/R4-docs.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- section order：R4 断言 `api.md` 的 `reason` 字段行在 approve 请求表内、校验顺序段位于「姓名一致性确认」段、文案段位于历史字段段之前；`ui.md` 驳回操作行位于 §2.6.2c；`cases/id-photos.md` gate 行位于人工审核流程段。
- row count：R1 恰 9 个顶层用例 `--- PASS`（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）；R2/R3/R4 为单脚本测量行。
- ID set：R1 `{R1_STD_EMPTY_REASON_200, R1_STD_TEXT_NO_NOTE, R1_STD_NOTIFY_NO_NOTE, R1_STD_AUDIT_CODE, R1_STD_NOTE_NOT_VISIBLE, R1_STD_AUDIT_NOTE_KEPT, R1_OTHER_EMPTY_REASON_400, R1_OTHER_BLANK_REASON_400, R1_OTHER_WITH_REASON_200, R1_OTHER_TEXT_WITH_NOTE, R1_OTHER_BATCH_PENDING_ON_400, R1_CODE_BEFORE_REASON, R1_CASES_PASSED}`；R2 `{R2_DOM_STD_SUBMIT_NO_REASON, R2_DOM_STD_PAYLOAD_EMPTY_REASON, R2_DOM_OTHER_DISABLED_NO_REASON, R2_DOM_OTHER_HINT_VISIBLE, R2_DOM_OTHER_ENABLED_WITH_REASON, R2_DOM_OTHER_PAYLOAD, R2_DOM_RENDER_ERRORS, R2_DOM_PLANT_OTHER_GATE_RED}`；R3 `{R3_STD_EMPTY_OK, R3_OTHER_REQUIRED, R3_LEGACY_3298_FLIP, R3_NEG_STD_REQUIRED_RED, R3_NEG_OTHER_OPTIONAL_RED, R3_ESLINT_NO_UNDEF, R3_PC_BUILD_EXIT}`；R4 `{R4_API_REASON_OPTIONAL, R4_API_VALIDATION_ORDER, R4_API_STD_NO_SUFFIX, R4_UI_OTHER_REQUIRED, R4_CASES_GATE_UPDATED}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_CASES_PASSED=9`；`R2_DOM_RENDER_ERRORS=0`；`R3_ESLINT_NO_UNDEF=0`、`R3_PC_BUILD_EXIT=0`；其余 token=`1`。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R1 恢复「所有 reject 必须 reason」→ `R1_STD_EMPTY_REASON_200` 变 0（且 `TestFaceReviewNameCheck_RejectCodeRequired_3298`/`TestBindMigration2880_BusinessBranch` 判红）；去掉 other 原因校验 → `R1_OTHER_EMPTY_REASON_400` 变 0；标准码仍拼审核备注 → `R1_STD_TEXT_NO_NOTE` 变 0；不写 `reject_note` → `R1_STD_AUDIT_NOTE_KEPT` 变 0；校验顺序倒回 reason 先 → `R1_CODE_BEFORE_REASON` 变 0；R2 植入副本去掉 other 原因门 → `R2_DOM_OTHER_DISABLED_NO_REASON` 变 0 且 `R2_DOM_PLANT_OTHER_GATE_RED` 变 0；R3 注入「标准码也必须 reason」→ `R3_NEG_STD_REQUIRED_RED` 变 0；注入「other 可空 reason」→ `R3_NEG_OTHER_OPTIONAL_RED` 变 0；R4 删除任一文档锚点或写回旧口径 → 对应 token 变 0。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---------|---------|------------|-----------------|------------------|-----------|-----------|------------|
| 选「姓名与身份证不一致」仍被强制填「驳回原因」，确认驳回按钮不可点 | PC 实名审核驳回弹窗选标准类型 | `validateRejectForm` 无条件要求 reason；按钮 disabled 取 `!gate.ok` | 旧 #3298 只测「类型+原因都必填」的正向门，未测标准类型空原因 | `FaceReviewModals.jsx` 按钮门 / `validateRejectForm` | 前端纯函数按 `other` 条件必填 + 弹窗提示 | R2/R3 标准类型空原因通过且载荷 `reason:''`；other 仍禁用 | 单测 + 真实 DOM 双证据覆盖标准/other 两态 |
| 标准类型顾客文案出现「（审核备注：测试驳回）」噪声 | 后端口令原因被拼进 `rejectReasonText` | `rejectReasonText` 对所有 code 追加 suffix | 旧测试只断言 contains 标签/指引，未断言不含 suffix | 通知 content / `face_capture_batches.reject_reason` / 历史展示 | 后端标准 4 类不追加 suffix，other 保留 | R1 标准码 `R1_STD_TEXT_NO_NOTE=1`、通知同源；旧 #1791/#2242 断言翻转 | 精确断言不含「（审核备注」+ 既有测试翻转清单 |
| 标准类型可选备注丢失无法追溯 | 员工在标准类型下仍填写备注 | 旧实现备注仅嵌在顾客文案，去掉后缀后无处落 | 审计快照断言只查 reject_code/reject_reason | `audit_logs.details` 快照写入 | 快照新增可选 `reject_note` | R1 `R1_STD_AUDIT_NOTE_KEPT=1` 且标准文案不含备注 | 快照键断言 + api.md 登记 reject_note |
| 仅「其他」应必填原因，但后端仍先校验 reason 导致缺类型报错误文案 | 请求缺 reject_code 且缺 reason | 旧校验顺序 reason → reject_code | 旧 #3298 顺序锁定断言本身依赖旧语义 | `Review` 校验链 / 错误码文案 | 调整顺序 reject_code → other reason | R1 `R1_CODE_BEFORE_REASON=1`；#3298/#2880 断言翻转 | 固定顺序注释 + 负例用例 + 既有测试 fixture 更新 |
| other 缺原因仍被后端接受 | 前端被绕过直接调 API 传 `{reject_code:'other'}` | 若只改标准码分支而漏掉 other 必填 | 旧测试只测「任何 reject 缺 reason 400」，未区分 code | `POST /api/admin/face-review/:batchId` reject 分支 | 保留 other 必填（含空白 trim） | R1 `R1_OTHER_EMPTY_REASON_400=1`、`R1_OTHER_BLANK_REASON_400=1`、批次仍 pending | 双负例（空串+空白）与无 audit 行断言 |
| 标准类型空 reason 后端 400 与前端放开不一致 | 前端发 `reason:''` | 后端仍无条件校验 `req.Reason == ""` | 旧测试全部带 reason，未覆盖空串 | API 合同 / 前端载荷 / 历史 | 后端标准 4 类跳过 reason 必填 | R1 `R1_STD_EMPTY_REASON_200=1` | 前端真值表 + 后端 4 类标准码用例 |
| 文档仍写 reject 必填 reason，后续审计按旧文档判红 | 核心文档 api.md/ui.md/cases 未同步 | 旧 #3298 写入旧口径 | 文档无新口径锚点 | `api.md`/`ui.md`/`cases` | Core Update 先于代码同步 | R4 5 个锚点命中 | 文档静态锚点行情 + Decision Lock |

## Input Truth & Tool Preflight

- **Source of truth**：① 后端校验/文案/审计以 `backend/handlers/face_review.go` 为准；② 前端纯函数以 `frontend-pc/src/utils/faceReviewCheck.js` 为准；③ 弹窗控件以 `frontend-pc/src/components/FaceReviewModals.jsx` 为准；④ 文档真值 = `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/id-photos.md`；⑤ 旧断言翻转范围见 §1.5。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'validateRejectForm\|rejectReasonText\|reason is required for reject' origin/develop -- backend frontend-pc`；若同义实现已存在 → 停手按 `plan_gap` 回 Architect，不猜。
- **端点口径**：已只读核对 `POST /api/admin/face-review/:batchId` 与 `GET /api/admin/face-review/history` 均在 `backend/main.go` 注册；本单不改路由/HTTP 方法，不新增端点。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3547/plan.md --lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认匹配 9 个顶层用例（不含 subtest 计数）；Chromium/esbuild 存在性由 `verify-3547.mjs` 的 `findChrome()` 判定，缺失 → `CHROMIUM_NOT_FOUND`（exit 2，**不得**当 PASS）。
- **输入损坏拒绝**：r1 若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红；node --test 非 0 即红。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记；`docs/cases/id-photos.md` 非 Core Documents，但属实名认证用例权威，一并同步。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 在 heavy worker 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 标准 4 类（`name_mismatch`/`id_photo_unclear`/`selfie_mismatch`/`id_expired`）`reason` 选填、空串/空白接受；仅 `reject_code=other` 时 `reason` trim 后必须非空，否则 400 `reason is required for reject`；校验顺序固定 `reject_code → other reason → batch(404)` | Architect（本单） | Issue 正文「期望」明确；Owner 复测反馈标准类型本身足够清楚 | 若产品要求其他标准码也必填 → 另立 Issue 调整码表语义 |
| D2 标准 4 类顾客可见文案恒为 `<标签>：<指引>`，**不展示** `（审核备注：...）` 后缀（即使员工选填了备注）；`other` 保持「标签+指引+审核备注」；选填备注仍写入 `audit_logs.details.reject_note`（trimmed，空则省略）供内部追溯，不改 `reject_reason`/通知 | Architect（本单） | Issue 正文要求「标准文案不带后缀」；「是否仍展示」由产品口径收口为不展示，但备注不能丢，故留审计 | 若 Owner 要求标准类型也展示备注 → 另立 UI/文案 Issue，本单不扩面 |
| D3 前端弹窗：`reject_code` 必选；标准 4 类选中后按钮立即可用、原因框为选填备注（placeholder 标注）；`other` 未填原因按钮禁用并显示可见提示；载荷保持 `{action:'reject', reject_code, reason: trimmed(reason)}`（标准码无备注时 `reason:''`） | Architect（本单） | 与 D1/D2 同源；前端门控与后端双保险 | 若前端允许不发送 `reason` 键 → 与既有 `buildRejectPayload` 契约不符，不在本单改 |
| D4 无 DB schema 变更、无迁移、无模型列变更；只在既有 `audit_logs.details` JSONB 增加可选 `reject_note` 键 | Architect（本单） | 所需快照载体已存在；新增列会触发启动 schema 校验与迁移工件 | 需要列级索引/统计 → 另立迁移 Issue |
| D5 前端证据形态：R2 = 真实 DOM（esbuild 打包真实组件 + headless Chromium `render(`/点击/输入），R3 = node --test + ESLint + PC 构建（按既有权衡登记 static；R2 才是控件可见可点判据），R4 = 文档静态锚点 | Architect（本单） | `frontend-pc` 无 jsdom/@testing-library/vitest，沿用 #3298/#3519 形态 | 若审计要求 R3 也做 DOM → 需先为 PC 建组件测试基础设施（另立 Issue），不得把 static 断言写成 render 证据 |
| D6 全量回归归属：本单独立 Issue（无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行出现全量套件 → `E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`，回 Architect 改合同 |
| D7 既有 #3298/#2880/#1791/#2242 旧断言按 §1.5 翻转；`scripts/verify-3298.*` 与旧 artifact 冻结不修改（新语义由 `verify-3547.*` 覆盖） | Architect（本单） | AGENTS.md §语义变更必须翻转旧断言；旧证据脚本固定 pin 保留历史可复现性 | 若旧 runner 被要求复跑新语义 → 另立 Issue 版本化迁移，不在本单改旧合同 |
| D8 `WARN:CHECK_UNKNOWN_TAG enhancement` 显式登记（GitHub 分类标签，不映射检查模块） | Architect（本单） | selector 输出 | 不静默忽略 |

## Dependencies

无

## Out of Scope

- **不修改 `reject_code` 码表 5 值**（不增删/不改标签文本）与 `validRejectCode` 枚举集合。
- **不修改姓名一致确认门、approve 5 项实名语义、第二证件复审弹窗/通知、历史筛选/展示字段**（除 `reject_note` 快照键留痕外）。
- **不改移动端页面/文案**（`frontend-mobile`）。
- **不新增/修改路由、不新增 DB 列/迁移、不改模型**（D4）。
- **不修改旧 #3298 证据脚本/旧 artifact**（`scripts/verify-3298.mjs`、`scripts/3298*`、`docs/evidence/3298/*` 冻结，D7）；不修改 `scripts/verify-3298.sh` 的固定 pin。
- **不改 `face_review_notify_3545_test.go` 文案断言**（其用 `rejectReasonText` 公式自洽）；不改 `face_review_idcard_complete_3519_test.go`。
- **不给标准类型新增「可选备注展示在顾客端」的能力**（D2 锁定不展示，若要展示另立 Issue）。
- **不跑全量 `go test ./...` 作为合同行**（D6）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3547.sh r1` | `docs/evidence/3547/R1-backend-reason.txt` | `R1_STD_EMPTY_REASON_200=1`、`R1_STD_TEXT_NO_NOTE=1`、`R1_STD_NOTIFY_NO_NOTE=1`、`R1_STD_AUDIT_CODE=1`、`R1_STD_NOTE_NOT_VISIBLE=1`、`R1_STD_AUDIT_NOTE_KEPT=1`、`R1_OTHER_EMPTY_REASON_400=1`、`R1_OTHER_BLANK_REASON_400=1`、`R1_OTHER_WITH_REASON_200=1`、`R1_OTHER_TEXT_WITH_NOTE=1`、`R1_OTHER_BATCH_PENDING_ON_400=1`、`R1_CODE_BEFORE_REASON=1`、`R1_CASES_PASSED=9` | 全 `1`，`R1_CASES_PASSED=9` | 恢复无条件 reason 必填 → `R1_STD_EMPTY_REASON_200` 变 0；去掉 other reason 校验 → `R1_OTHER_EMPTY_REASON_400` 变 0；标准码仍拼备注后缀 → `R1_STD_TEXT_NO_NOTE` 变 0；不写 reject_note → `R1_STD_AUDIT_NOTE_KEPT` 变 0；校验顺序倒回 reason 先 → `R1_CODE_BEFORE_REASON` 变 0 | dev |
| R2 | `bash scripts/verify-3547.sh r2` | `docs/evidence/3547/R2-reject-modal.txt` | `R2_DOM_STD_SUBMIT_NO_REASON=1`、`R2_DOM_STD_PAYLOAD_EMPTY_REASON=1`、`R2_DOM_OTHER_DISABLED_NO_REASON=1`、`R2_DOM_OTHER_HINT_VISIBLE=1`、`R2_DOM_OTHER_ENABLED_WITH_REASON=1`、`R2_DOM_OTHER_PAYLOAD=1`、`R2_DOM_RENDER_ERRORS=0`、`R2_DOM_PLANT_OTHER_GATE_RED=1` | `R2_DOM_RENDER_ERRORS=0`，其余 `1` | 植入副本去掉 other 原因门 → `R2_DOM_PLANT_OTHER_GATE_RED` 变 0；标准类型仍要求 reason → `R2_DOM_STD_SUBMIT_NO_REASON` 变 0；other 缺原因提示缺失 → `R2_DOM_OTHER_HINT_VISIBLE` 变 0；other 未填原因仍可提交 → `R2_DOM_OTHER_DISABLED_NO_REASON` 变 0 | dev |
| R3 | `bash scripts/verify-3547.sh r3` | `docs/evidence/3547/R3-frontend-wiring.txt` | `R3_STD_EMPTY_OK=1`、`R3_OTHER_REQUIRED=1`、`R3_LEGACY_3298_FLIP=1`、`R3_NEG_STD_REQUIRED_RED=1`、`R3_NEG_OTHER_OPTIONAL_RED=1`、`R3_ESLINT_NO_UNDEF=0`、`R3_PC_BUILD_EXIT=0` | `R3_ESLINT_NO_UNDEF=0`、`R3_PC_BUILD_EXIT=0`，其余 `1` | 保留旧「标准码也必须 reason」→ `R3_STD_EMPTY_OK` 与 `R3_LEGACY_3298_FLIP` 变 0；other 允许空原因 → `R3_OTHER_REQUIRED` 变 0；负例注入判据失效 → `R3_NEG_STD_REQUIRED_RED` 或 `R3_NEG_OTHER_OPTIONAL_RED` 变 0 | dev |
| R4 | `bash scripts/verify-3547.sh r4` | `docs/evidence/3547/R4-docs.txt` | `R4_API_REASON_OPTIONAL=1`、`R4_API_VALIDATION_ORDER=1`、`R4_API_STD_NO_SUFFIX=1`、`R4_UI_OTHER_REQUIRED=1`、`R4_CASES_GATE_UPDATED=1` | 全 `1` | 删除任一文档锚点或写回「reason reject 时必填」→ 对应 token 变 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R2 | render | headless Chromium 真实 DOM `render(` + 下拉/输入/点击交互 |
| R3 | static | node --test + ESLint + PC build（D5 Owner exemption；渲染证据由 R2 承担） |
| R4 | static | 文档锚点静态计数 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3547/R1-backend-reason.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3547/R2-reject-modal.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3547/R3-frontend-wiring.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3547/R4-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/handlers/face_review.go`（reject 校验顺序 + 仅 other 必填 reason + rejectReasonText 标准码不加后缀 + 快照 reject_note）
- `backend/handlers/face_review_reject_reason_3547_test.go`（新增：R1 4 个定向用例 + token 输出）
- `backend/handlers/face_review_name_check_3298_test.go`（既有断言翻转：缺 code 先报 code）
- `backend/handlers/face_review_1791_test.go`（既有断言翻转：standard 文案/通知不含备注、audit reject_note 留痕）
- `backend/handlers/face_review_history_test.go`（既有断言翻转：history reject_reason 不含备注）
- `backend/handlers/bind_migration_2880_test.go`（fixture body 改 `reject_code=other`，文案/码逐字保持）
- `frontend-pc/src/utils/faceReviewCheck.js`（validateRejectForm 仅 other 要求 reason）
- `frontend-pc/src/components/FaceReviewModals.jsx`（驳回弹窗 placeholder/提示/选填语义）
- `frontend-pc/tests/faceReviewCheck-3298.test.mjs`（旧「类型+原因都必填」断言翻转）
- `frontend-pc/tests/faceReviewCheck-3547.test.mjs`（新增：真值表 + 2 条注入负例 + token）
- `scripts/verify-3547.mjs`（新增：esbuild + headless Chromium DOM 渲染/交互 + 植入副本负例）
- `scripts/verify-3547.sh`（新增：r1–r4 证据 runner，`verify-lib` + `go-test-guard`）
- `docs/spec/api/api.md`（reason 选填/校验顺序/文案/快照 reject_note）
- `docs/spec/ui/ui.md`（§2.6.2c 驳回弹窗口径）
- `docs/cases/id-photos.md`（controls/gate/rule 同步）
- `docs/evidence/3547/plan.md`（本计划）
- `docs/evidence/3547/R1-backend-reason.txt`
- `docs/evidence/3547/R2-reject-modal.txt`
- `docs/evidence/3547/R3-frontend-wiring.txt`
- `docs/evidence/3547/R4-docs.txt`
- `docs/evidence/3547/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3547/pre-ready-3547.json`（持久 gate 报告）

### Workload

- Size: M
- Basis: 后端 1 handler + 1 新增测试 + 4 个既有测试按新语义翻转、PC 1 util + 1 modal + 1 新 node 测试 + 1 旧测试翻转、证据脚本 2 个、文档 3 份；无路由/DDL/迁移；跨前后端但改动面收敛在实名审核驳回表单
- Confidence: high（根因与父任务 #3506 复测现象逐条可复现；无外部依赖/无迁移风险）

*Model: DeepSeek V4.1 Flash 1214*


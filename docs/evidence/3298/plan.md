## Accepted Plan (Rev 1)

Issue: #3298 — [Task] 实名认证人工审核：员工必须确认姓名与身份证一致（当前无显式核对步骤）
Checks-Index: v1

Tags: code:go, ui, doc, api-contract

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,ui,doc,api-contract" --files "backend/handlers/face_review.go,backend/handlers/face_review_name_check_3298_test.go,frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/src/utils/faceReviewCheck.js,frontend-pc/tests/faceReviewCheck-3298.test.mjs,frontend-pc/tests/faceReviewWiring-3298.test.mjs,scripts/verify-3298.mjs,scripts/verify-3298.sh,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/id-photos.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> - `WARN:CHECK_CAP dropped=…`：被丢弃模块逐个内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED <module>`——
>   `SKIP:CHECK_NOT_SELECTED enum-validation`（内联：新增枚举 = `reject_code` 5 值，由后端 `validRejectCode` 单一判定 + 前端选项集与后端逐字比对 R6，且**不新增 DB 列/枚举类型**）；
>   `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit`（内联：见 `## Core Update` 与 F12）；
>   `SKIP:CHECK_NOT_SELECTED design-doc-coverage`（内联：用户可见行为变化全部落在 `ui.md` / `api.md` / `cases`，见 R7）；
>   `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：角色 × 状态控件对照见 §1.4；控件可见可点由 R4/R5 真实 DOM 渲染+交互承担，不用源码 grep 替代）；
>   `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：审计写失败改为 fail-closed，见 D3）；
>   `SKIP:CHECK_NOT_SELECTED test-and-audit-card` / `reachability`（内联：R1–R3 是生产 handler 入口 + 定向用例；新分支入口 = `Review` 的 approve/reject 两态，已由现有路由 `POST /api/admin/face-review/:batchId` 覆盖）；
>   `SKIP:CHECK_NOT_SELECTED i18n-scan` / `presentation-contract`（内联：新增中文文案属 PC 中文界面既有语言，不引入共享 section/label/locale 契约）；
>   `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：PC 无组件测试运行器，渲染证据走 headless Chromium，见 D4）；
>   `SKIP:CHECK_NOT_SELECTED db-migration-check` / `migration-audit`（内联：本单**无** DDL / 无模型列变更，见 D3）；
>   `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：§1.4 的控件 ↔ 操作对照，R4/R5 DOM 断言逐项覆盖）；
>   `SKIP:CHECK_NOT_SELECTED import-removal` / `external-api-check` / `fn-contract-check` / `frontend-diag` / `diag-feasibility` / `data-replay` 系列（内联：无文件移动、无出站第三方 API、无异步返回类型变更、非数据/报表链路）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据由 `/work` 在 heavy worker 生成。

## 0. 事实口径（只读核对，2026-12-11）

| # | 事实 | 位置 |
|---|------|------|
| F1 | 通过弹窗**不展示证件照**，也没有任何「姓名 ↔ 证件一致」的确认控件：已采录分支只列只读摘要（姓名/掩码证号/有效期/签发机关/住址），未采录分支只有 5 个手填输入框 | `frontend-pc/src/pages/admin/face-review/index.jsx:435-522` |
| F2 | 通过按钮的 `disabled` 只由「第二证件=学生证且无介绍信」决定，**与姓名核对无关** | `frontend-pc/src/pages/admin/face-review/index.jsx:429-433` |
| F3 | 前端 approve 载荷只组装 `action` / 5 项实名（未采录）/ `second_doc_type`，**没有确认字段**；提交前只有 5 项非空与 18 位格式校验 | `frontend-pc/src/pages/admin/face-review/index.jsx:103-160` |
| F4 | 后端 approve 仅校验 5 项非空（且仅未采录分支）；**已采录分支只需 `{action:"approve"}` 即通过**，无任何一致性确认要求 | `backend/handlers/face_review.go:252-316`（校验 `:304-312`） |
| F5 | reject 只校验 `reason` 非空，**无结构化原因**；用户可见文案 = 员工自由文本 | `backend/handlers/face_review.go:272-275`、`:475-483` |
| F6 | 审计快照键固定为 `batch_id/kind/result/real_name/id_card_no_masked/id_card_expire/id_card_authority/id_card_address/second_doc_type/reject_reason`，**无确认结论/确认时间/驳回类型** | `backend/handlers/face_review.go:404-451` |
| F7 | 历史端点从 `audit_logs.details` 合并快照；supported filters = `user_id`/`action`/`real_name`，**无 `reject_code` 过滤** | `backend/handlers/face_review.go:521-600`（filter `:530-545`，snapshot struct `:574-585`） |
| F8 | 用户侧可见渠道 = 通知（`id_verify`，content 拼自由文本 reason）+ `GET /api/user/face-capture/status` 的 `latest_batch.reject_reason` | `backend/handlers/face_review.go:474-484`、`backend/handlers/face_capture.go:195-232` |
| F9 | `face_capture_batches` 无 `reject_code` / 确认列；新增模型列会触发启动 schema 校验与迁移工件断言（本单不新增列，见 D3） | `backend/models/models.go:61-71`；AGENTS.md「模型变更必须配 migration + 启动校验兜底」 |
| F10 | 队列条目已返回证件照三张（`id_photos`：正/反/其他）+ 已采录姓名；弹窗所需数据**已在前端 record 里**，无需新端点 | `backend/handlers/face_review.go:38-167`（`faceReviewItem`/Queue） |
| F11 | 第二证件复审批次（`kind=second_doc`）的 approve 只需 `second_doc_type`，**不涉及姓名/身份证号录入**；其「第二证件 ↔ 身份证照一致」是 #2037 既有评审项 | `backend/handlers/face_review.go:293-303`、`docs/cases/id-photos.md:278-283` |
| F12 | 现状文档：`ui.md` §2.6.2c 只写「通过操作 = 弹框填写 5 项」，无对照/确认；`api.md` approve 请求体只有 `action`/`reason`；`cases/id-photos.md` 审核用例 controls 无确认控件 | `docs/spec/ui/ui.md:985-999`、`docs/spec/api/api.md:5752-5795`、`docs/cases/id-photos.md:178-193` |
| F13 | `frontend-pc` 无 jsdom / @testing-library / vitest（`package.json` 只有 `dev/build/preview/lint`）；既有 UI 真实 DOM 证据形态 = esbuild 打包真实组件 + headless Chromium | `frontend-pc/package.json:6-11`、`scripts/verify-3266.mjs:1-80` |
| F14 | 本机 Chromium 与 esbuild 均可用（`~/.cache/ms-playwright/chromium-1255/...`、`frontend-pc/node_modules/vite/node_modules/esbuild`） | 仓库内 `ls` 实测（与 `verify-3266.mjs` 的 `findChrome()` 同一布局） |
| F15 | 端点存在性：`POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history`、`GET /api/admin/face-review/queue`、`GET /api/user/face-capture/status` 全部命中注册表 | `bash scripts/api-endpoint-check.sh --check tmp/3298-endpoints.txt` → `OK=4 UNKNOWN=0 TOTAL=4` |
| F16 | 现有 approve/reject 调用点（测试）**不带确认字段/结构化码**，语义变更后必须同步翻转（清单见 §1.6） | `backend/handlers/face_review_1791_test.go:105,152,173,339,380`、`face_review_history_test.go:105,155,192`、`face_second_doc_1924_test.go:95,116`、`face_second_doc_autobatch_2435_test.go:22,57,78` |
| F17 | PC 传输层：`faceReviewApi.review` 走 `api.post('/admin/face-review/${batchId}')`，`API_BASE_URL='/api'` → 无双重前缀；本单不改路径 | `frontend-pc/src/services/api.js:707-714`、`:5` |

## 1. 变更设计（实现前锁定）

### 1.1 后端 `Review` 入参契约：approve 必须显式确认姓名一致

`backend/handlers/face_review.go:258-268` 的匿名请求结构新增两个字段：

```go
		NameMatchesIDCard bool   `json:"name_matches_id_card"` // #3298: 员工已核对「姓名与身份证一致」（注册核身 approve 必须为 true）
		RejectCode        string `json:"reject_code"`          // #3298: 结构化驳回类型（reject 必填）
```

校验顺序（保持既有 404 语义与既有测试文案）：

1. `action` 绑定（不变）；
2. `reject` 且 `reason == ""` → 400 `reason is required for reject`（**保持在前**，`bind_migration_2880_test.go:312` 依赖该文案）；
3. `reject` 且 `!validRejectCode(req.RejectCode)` → 400 `{"code":40002,"message":"reject_code is required for reject and must be one of name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other"}`（放在 batch 查询**之前**，与 reason 同层）；
4. batch 查询（`status='pending'`，否则 404，不变）；
5. `approve` + `kind=second_doc`：既有类型/介绍信校验（不变）；
6. `approve` + 非 `second_doc`：
   a. 既有 5 项非空校验（未采录，文案不变——`face_review_1791_test.go:339` 依赖）；
   b. **新增**：`if !req.NameMatchesIDCard { 400 "name_matches_id_card must be true (reviewer must confirm real_name matches the ID card)" }`。
   → 已采录 / 未采录两条分支**都必须**为 true；缺失与显式 false 都是 400（bool 零值，不区分，语义一致）。

### 1.2 结构化驳回类型（唯一判定 + 顾客可见明确指引）

新增包内唯一判定与文案表（`face_review.go` 内，紧随 `validSecondDocType`）：

```go
// #3298: 结构化驳回类型（唯一判定）。前端选项集必须与此一致（R6 一致性断言）。
func validRejectCode(code string) bool { ... name_mismatch | id_photo_unclear | selfie_mismatch | id_expired | other ... }

// rejectCodeText 返回（标签, 顾客可见指引）——顾客提示的唯一文案源。
func rejectCodeText(code string) (string, string) {
	// name_mismatch   → 姓名与身份证不一致 / 请重新上传本人身份证照片；如证件信息有误，请联系平台客服更正姓名
	// id_photo_unclear→ 身份证照片不清晰或不完整 / 请重新上传清晰、完整的身份证正反面照片
	// selfie_mismatch→ 自拍与本人或证件照不符 / 请重新采集自拍核身素材（确保本人出镜、光线充足）
	// id_expired     → 身份证已过期 / 请更新身份证后重新上传证件照
	// other          → 其他（见审核备注） / 请按审核备注补充材料后重新提交
}

// rejectReasonText 拼装写入 face_capture_batches.reject_reason 的顾客可见文案：
//   "<标签>：<指引>"（审核备注非空时追加 "（审核备注：<reason>）"）
func rejectReasonText(code, note string) string { ... }
```

reject 分支（`:387-397`）落库改为 `"reject_reason": reasonText`，通知（`:479-482`）沿用 `原因：` + `reasonText`。
→ 姓名不一致时员工**只能**选 `name_mismatch` 驳回，顾客在通知与核身状态里看到「姓名与身份证不一致：请重新上传本人身份证照片…」。

### 1.3 审计与历史：确认结论 / 确认时间 / 驳回类型可追溯

审批快照（`:404-451`）追加键：

- approve 且 `kind != second_doc`：`name_checked=true`、`name_checked_at=<RFC3339>`、`name_consistency="matched"`；
- reject：`reject_code=<code>`（`reject_reason` 改存 §1.2 的 `reasonText`）；
- `kind=second_doc` 的 approve：不写 name_* 键（该批次无姓名核对对象，历史展示「—」）。

`History`（`:499-645`）：

- 快照 struct（`:574-585`）与 `faceReviewHistoryItem`（`:500-517`）新增 `name_checked` / `name_checked_at` / `name_consistency` / `reject_code`；
- 新增可选过滤 `reject_code`（非法值 → 400 `40002`，不静默返回空）：按 `audit_logs.details->>'reject_code'` 且 `action='face_review_reject'` 的批次子查询过滤（与既有 `real_name` 快照子查询同一形态）；
- 旧审批（修复前记录）无对应键 → `name_checked=false`、`reject_code` 空（UI 显示「未记录」），**不得**推断为已确认。

### 1.4 PC 审核页：证件照对照 + 强制确认 + 结构化驳回

新增 `frontend-pc/src/components/FaceReviewModals.jsx`（两个受控对话框，表单状态内聚；沿用 #3266 `ShippingModal` 形态——便于真实 DOM 证据直接渲染组件，无需 stub API）：

- `FaceReviewApproveModal`（`record.kind === 'second_doc'` 时保持现状：仅类型选择 + 介绍信）：
  - **证件照对照**：`record.id_photos[0]`（正面）/`[1]`（反面）用 antd `Image` 以 180×120 展示，点击可放大（`preview`）；
  - **待确认姓名**：未采录 = 5 项输入（姓名即被确认对象）；已采录 = 只读摘要（姓名 + 掩码证号等，沿用现有摘要块）；
  - **强制确认**：`<Checkbox checked={nameConfirmed}>我已核对：身份证上的姓名与上方姓名一致</Checkbox>`，**默认不勾选**；`nameConfirmed` 只在 checkbox `onChange` 里赋值；
  - OK 按钮 `disabled = !gate.ok`，`gate = canSubmitApprove({kind, nameConfirmed, secondDocType, hasIntroLetter})`；未勾选时按钮下给红字提示「未确认姓名一致性不能通过；如不一致请驳回」；
  - 提交载荷由 `buildApprovePayload({...})` 生成，**唯一**来源写入 `name_matches_id_card: true`。
- `FaceReviewRejectModal`：新增「驳回类型」`Select`（5 项，`REJECT_CODE_OPTIONS`）+ 既有原因 `TextArea`；OK `disabled` 直到两者齐备；提示「姓名与身份证不一致请选择『姓名与身份证不一致』」。
- 页面 `frontend-pc/src/pages/admin/face-review/index.jsx`：删除内联表单状态与校验（移入 modal/util），`handleApprove(payload)` / `handleReject({reject_code, reason})` 直接转发；历史 Tab 增加「驳回类型」筛选（`reject_code`）+ 历史列「姓名一致性 / 确认时间 / 驳回类型」，详情弹窗同步展示。

控件 ↔ 操作对照（角色：平台员工 / 系统管理员，`SysPermUserUpdate`）：

| 步骤 | 操作 | 控件 | 平台 |
|------|------|------|------|
| 1 | 看证件照并放大 | `Image` ×2（正/反） | PC |
| 2 | 录入实名（未采录）/ 复核摘要（已采录） | `Input` ×5 / 只读摘要 | PC |
| 3 | 确认姓名一致 | `Checkbox`（默认未选） | PC |
| 4 | 通过 | `Modal` OK（未勾选 disabled） | PC |
| 5 | 姓名不一致 → 驳回 | 驳回弹窗 `Select`（name_mismatch）+ `TextArea` | PC |

### 1.5 前端纯函数单测 + 接线断言

- 新增 `frontend-pc/src/utils/faceReviewCheck.js`：`REJECT_CODE_OPTIONS`/`REJECT_CODE_LABELS`/`rejectCodeLabel`/`isNameConfirmRequired`/`canSubmitApprove`/`validateApproveForm`（搬既有 5 项 + 18 位校验）/`buildApprovePayload`/`validateRejectForm`/`buildRejectPayload`/`nameConsistencyLabel`。
- 新增 `frontend-pc/tests/faceReviewCheck-3298.test.mjs`（`node --test`）：真值表（collected / uncollected / second_doc / 空值 / 非法证号）+ 载荷键集合 + 前端驳回码集合 ≡ 后端 `validRejectCode`（读文件比对）+ 三条注入负例（去掉确认门 / 载荷漏 `name_matches_id_card` / 前端多一个后端不认的码）。
- 新增 `frontend-pc/tests/faceReviewWiring-3298.test.mjs`（`node --test` 源码接线，±25 行窗口）：页面只经 util 生成载荷（页面内无 `name_matches_id_card` 字面量）；`setNameConfirmed` 仅出现在 Checkbox `onChange`（OCR/预填**无法**置确认态）；历史列/详情接入新字段；两条注入负例判红。

### 1.6 既有断言翻转清单（AGENTS「语义变更必须翻转旧断言」）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `face_review_1791_test.go:105`、`:152` | approve 载荷无确认字段 → 200 | 载荷加 `name_matches_id_card: true` → 200 | #3298 强制确认 |
| `face_review_1791_test.go:339` | `{action:"approve"}` → 400（5 项文案） | 保持 400 + 同一文案（确认校验在 5 项之后） | 顺序锁定，避免吞掉既有错误语义 |
| `face_review_1791_test.go:380` | 已采录 `{action:"approve"}` → 200 | 载荷加 `name_matches_id_card: true` → 200；新增用例覆盖「缺字段 → 400」 | #3298 双分支都要求确认 |
| `face_review_1791_test.go:173` | reject `{reason}` → 200 且 `reject_reason == "照片与证件不符"` | 载荷加 `reject_code` → 200；`reject_reason` 改为 `Contains`（生成文案含备注原文） | 结构化文案由后端生成 |
| `face_review_1791_test.go:276` | 无 reason → 400 | 不变（顺序保证仍报 reason） | 既有语义 |
| `face_review_history_test.go:105,192` | approve 无确认 → 200 | 加确认字段 | 同上 |
| `face_review_history_test.go:155,178` | reject 无码 → 200；`Equal("证件模糊")` | 加 `reject_code`；`Contains("证件模糊")` | 同上 |
| `face_second_doc_1924_test.go:95,116` | registration approve 无确认 → 200 | 加确认字段 | 同上 |
| `face_second_doc_autobatch_2435_test.go:22,57,78` | registration approve 无确认 → 200 | 加确认字段 | 同上 |
| `face_second_doc_1924_test.go:65,85`、`intro_letter_2057_test.go:117,134` | `second_doc` approve → 200 | 不变（本单不要求 second_doc 确认，D1） | 范围锁定 |
| `bind_migration_2880_test.go:312` | reject 无 reason → 400 `reason is required for reject` | 不变 | 校验顺序锁定 |

新增 `backend/handlers/face_review_name_check_3298_test.go`：approve 确认门（collected/uncollected/缺/false/true）、审计键、second_doc 不要求、reject code 必填/非法/结构文案/通知/快照、历史字段与 `reject_code` 过滤、旧记录兼容。

### 1.7 文档

- `docs/spec/api/api.md`（:5752 approve 请求表 + 逻辑/留痕段）：新增 `name_matches_id_card`、`reject_code` 必填语义与 400 文案；audit `details` 新键；history 响应新字段与 `reject_code` 过滤。
- `docs/spec/ui/ui.md`（§2.6.2c :985-999）：通过弹窗 = 证件照对照（可放大）+ 姓名 + 强制勾选（默认不选，未选禁用）+ 两分支一致；不一致只能驳回并从 5 类中选择；历史列/详情/筛选新增字段。
- `docs/cases/id-photos.md`（:178-193）：controls 增「证件照对照」「姓名一致确认勾选框」；`gate` 段补充确认必填与驳回码；用户可见提示口径。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内；`docs/cases/id-photos.md` 为实名认证用例权威。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | approve 请求体只列 `action`/`reason`（`:5752-5770`），未提确认字段；驳回无结构化码；历史响应字段无确认结论 | 补 `name_matches_id_card`（注册核身 approve 必填 true，缺失/false → 400）、`reject_code`（reject 必填，5 值）、审计 details 新键、history 新字段与 `reject_code` 过滤 | 合同变更后前端/第三方按旧契约调用会被 400，必须写清 400 语义 |
| `docs/spec/ui/ui.md` | §2.6.2c 只写「弹出填写框…确认通过」，无对照/确认控件 | 新增证件照对照（正/反可放大）、强制确认勾选（默认不勾选、未勾选禁用）、两分支一致、驳回类型选择、历史列/详情/筛选 | 用户可见审核交互变化必须有设计口径，否则审计无法判定「是否必须确认」 |
| `docs/cases/id-photos.md` | 审核用例 controls 无对照/确认；`gate` 只写 approve 必填 5 项 | controls 增两项；`gate` 补确认必填 + 驳回码 + 用户提示 | 用例是审核行为的验收来源，必须与实现一致 |

> 与核心文档**无冲突**：`ui.md` 既有「不展示身份证号明文」「顾客侧不输入实名」不变；本单只在审核端增加确认步骤。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 approve 必须显式确认姓名一致（已采录/未采录两分支；缺失或 false → 400），确认后通过且审计含结论+时间 | `backend/handlers/face_review.go`、`backend/handlers/face_review_name_check_3298_test.go` | `POST /api/admin/face-review/:batchId` → `bash scripts/verify-3298.sh r1` | 真实 PG 测试库 `tuneloop_test_3298`；fixture=已采录用户 / 未采录用户 / second_doc 批次 | backend（Go 定向用例，真实 handler+DB） | `R1_MISSING_CONFIRM_COLLECTED_400=1`、`R1_MISSING_CONFIRM_UNCOLLECTED_400=1`、`R1_FALSE_CONFIRM_400=1`、`R1_CONFIRMED_APPROVED=1`、`R1_AUDIT_NAME_CONSISTENCY_MATCHED=1`、`R1_AUDIT_NAME_CHECKED_AT_SET=1`、`R1_BATCH_REVIEWED_BY_SET=1`、`R1_SECOND_DOC_UNCHANGED=1`、`R1_CASES_PASSED=2` | `bash scripts/verify-3298.sh r1 > docs/evidence/3298/R1-approve-confirm.txt 2>&1` |
| R2 驳回必须带结构化类型（缺失/非法 → 400），顾客可见文案含标签+指引，审计留 `reject_code` | `backend/handlers/face_review.go`、`backend/handlers/face_review_name_check_3298_test.go` | `POST /api/admin/face-review/:batchId` → `bash scripts/verify-3298.sh r2` | 真实 PG；fixture=reject `name_mismatch` / `other` / 缺码 / 非法码 | backend（Go 定向用例，真实 handler+DB） | `R2_MISSING_CODE_400=1`、`R2_INVALID_CODE_400=1`、`R2_NAME_MISMATCH_REJECTED=1`、`R2_REASON_HAS_LABEL=1`、`R2_REASON_HAS_GUIDANCE=1`、`R2_NOTIFY_HAS_GUIDANCE=1`、`R2_AUDIT_REJECT_CODE=1`、`R2_NOTIFY_TITLE_KEPT=1`、`R2_CASES_PASSED=2` | `bash scripts/verify-3298.sh r2 > docs/evidence/3298/R2-reject-code.txt 2>&1` |
| R3 历史可追溯确认结论/确认时间/驳回类型，支持 `reject_code` 过滤，旧记录不推断为已确认 | `backend/handlers/face_review.go`、`backend/handlers/face_review_name_check_3298_test.go` | `GET /api/admin/face-review/history` → `bash scripts/verify-3298.sh r3` | 真实 PG；fixture=新审批 1 条 approve + 1 条 reject + 1 条旧格式快照 | backend（Go 定向用例，真实 handler+DB） | `R3_HISTORY_NAME_CHECKED_TRUE=1`、`R3_HISTORY_NAME_CHECKED_AT_SET=1`、`R3_HISTORY_CONSISTENCY_MATCHED=1`、`R3_HISTORY_REJECT_CODE_MATCH=1`、`R3_HISTORY_FILTER_HITS=1`、`R3_HISTORY_FILTER_MISS=0`、`R3_LEGACY_NO_NAME_CHECK=1`、`R3_CASES_PASSED=2` | `bash scripts/verify-3298.sh r3 > docs/evidence/3298/R3-history.txt 2>&1` |
| R4 PC 通过弹窗：证件照对照可见、姓名可见、确认勾选默认未选、未勾选时通过禁用、勾选后可提交且载荷含确认字段（已采录/未采录两分支） | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/src/pages/admin/face-review/index.jsx` | 真实 DOM `render(` + 交互 → `bash scripts/verify-3298.sh r4` | fixture A=未采录（2 张证件照）、B=已采录（real_name 王五 + 掩码）、C=second_doc | PC（headless Chromium 真实 DOM，`evidence_type: render`） | `R4_PHOTO_IMAGES=2`、`R4_NAME_SHOWN=1`、`R4_CHECKBOX_DEFAULT_UNCHECKED=1`、`R4_OK_DISABLED_UNCHECKED=1`、`R4_OK_ENABLED_AFTER_CHECK=1`、`R4_PAYLOAD_NAME_MATCHES_TRUE=1`、`R4_COLLECTED_BRANCH_CONFIRM=1`、`R4_SECOND_DOC_NO_CONFIRM=1`、`R4_RENDER_ERRORS=0`、`R4_PLANT_DISABLE_RED=1` | `bash scripts/verify-3298.sh r4 > docs/evidence/3298/R4-approve-modal.txt 2>&1` |
| R5 PC 驳回弹窗：5 类结构化原因可选，缺类型或缺原因时驳回禁用，提交载荷为 `{reject_code, reason}` | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js` | 真实 DOM `render(` + 交互 → `bash scripts/verify-3298.sh r5` | fixture=reject 对话框（默认空） | PC（headless Chromium 真实 DOM，`evidence_type: render`） | `R5_CODE_OPTIONS=5`、`R5_OK_DISABLED_WITHOUT_CODE=1`、`R5_OK_DISABLED_WITHOUT_REASON=1`、`R5_PAYLOAD_CODE_IS_NAME_MISMATCH=1`、`R5_RENDER_ERRORS=0`、`R5_PLANT_CODE_GATE_RED=1` | `bash scripts/verify-3298.sh r5 > docs/evidence/3298/R5-reject-modal.txt 2>&1` |
| R6 页面接线 + 前后端码表一致 + 预填（OCR）不得置确认态 + ESLint/构建（`evidence_type: static`，见 D4） | `frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`frontend-pc/tests/faceReviewWiring-3298.test.mjs` | `node --test` + `npx eslint` + `npm run build` → `bash scripts/verify-3298.sh r6` | 修后干净树 + 三条注入负例（确认门移除 / 码表漂移 / 页面内联确认字面量） | PC（static 接线与码表一致性，见 D4） | `R6_PAGE_USES_UTIL=1`、`R6_CONFIRM_ONLY_FROM_CHECKBOX=1`、`R6_CODES_MATCH_BACKEND=1`、`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0`、`R6_NEG_CONFIRM_GATE_RED=1`、`R6_NEG_CODE_PARITY_RED=1`、`R6_CASES_PASSED=2` | `bash scripts/verify-3298.sh r6 > docs/evidence/3298/R6-wiring.txt 2>&1` |
| R7 三份文档口径同步（api 合同/400 语义、ui 交互、cases 审核用例） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3298.sh r7` | 修后干净树（静态锚点计数） | 文档（仓库内 Markdown） | `R7_API_CONFIRM_FIELD=1`、`R7_API_REJECT_CODE=1`、`R7_API_HISTORY_FIELDS=1`、`R7_UI_CONFIRM_STEP=1`、`R7_UI_REJECT_CODE=1`、`R7_CASES_CONFIRM_CONTROL=1` | `bash scripts/verify-3298.sh r7 > docs/evidence/3298/R7-docs.txt 2>&1` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupReviewUserCollected`（已采录）+ `setupReviewUser`（未采录）+ `second_doc` 批次；请求体四态：缺字段 / `false` / `true` / second_doc | `FaceReviewHandler.Review`（`POST /api/admin/face-review/:batchId`） | `docs/evidence/3298/R1-approve-confirm.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 同一 fixture 的 pending 批次；`reject_code` = `name_mismatch`（备注「证件与本人不符」）/ `other` / 缺 / 非法 `foo` | `FaceReviewHandler.Review`（reject 分支）+ `services.Notify` 落库 | `docs/evidence/3298/R2-reject-code.txt` |
| R3 | 三条审批（approve 新格式 / reject `name_mismatch` / 旧格式无 name_* 键的快照行） | `FaceReviewHandler.History`（`GET /api/admin/face-review/history`，含 `reject_code=name_mismatch`） | `docs/evidence/3298/R3-history.txt` |
| R4 | A=`{kind:'registration', id_info_collected:false, id_photos:[front,back]}`；B=`{...collected:true, real_name:'王五', id_card_no_masked:'****1234'}`；C=`{kind:'second_doc'}` + 植入副本（删 `disabled` / 删载荷键） | `render(<FaceReviewApproveModal open record=… onSubmit=…>)`（真实组件，headless Chromium） | `docs/evidence/3298/R4-approve-modal.txt` |
| R5 | 空驳回表单 → 选 `name_mismatch` → 填备注；植入副本（去 code 门） | `render(<FaceReviewRejectModal open onSubmit=…>)`（真实组件，headless Chromium） | `docs/evidence/3298/R5-reject-modal.txt` |
| R6 | 修后源码真身 + 三条内存注入负例；Node 22；`npx eslint` 三文件；`npm run build` | `node --test frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`node --test frontend-pc/tests/faceReviewWiring-3298.test.mjs`、`cd frontend-pc && npx eslint …`、`cd frontend-pc && npm run build` | `docs/evidence/3298/R6-wiring.txt` |
| R7 | 仓库内三份 Markdown 真身 | `bash scripts/verify-3298.sh r7`（`grep -c` 静态锚点，无网络/无 DB） | `docs/evidence/3298/R7-docs.txt` |

### Assertions

- headers：七条产物首行严格为 `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- section order：R7 断言 `api.md` 的确认字段段位于 approve 请求表之后、history 段之前；`ui.md` 的确认步骤段位于 §2.6.2c「通过操作」段内。
- row count：R1/R2/R3/R6 各恰 2 个顶层用例 `--- PASS`（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）；R4/R5/R7 为单脚本测量行。
- ID set：R1 `{R1_MISSING_CONFIRM_COLLECTED_400, R1_MISSING_CONFIRM_UNCOLLECTED_400, R1_FALSE_CONFIRM_400, R1_CONFIRMED_APPROVED, R1_AUDIT_NAME_CONSISTENCY_MATCHED, R1_AUDIT_NAME_CHECKED_AT_SET, R1_BATCH_REVIEWED_BY_SET, R1_SECOND_DOC_UNCHANGED, R1_CASES_PASSED}`；R2 `{R2_MISSING_CODE_400, R2_INVALID_CODE_400, R2_NAME_MISMATCH_REJECTED, R2_REASON_HAS_LABEL, R2_REASON_HAS_GUIDANCE, R2_NOTIFY_HAS_GUIDANCE, R2_AUDIT_REJECT_CODE, R2_NOTIFY_TITLE_KEPT, R2_CASES_PASSED}`；R3 `{R3_HISTORY_NAME_CHECKED_TRUE, R3_HISTORY_NAME_CHECKED_AT_SET, R3_HISTORY_CONSISTENCY_MATCHED, R3_HISTORY_REJECT_CODE_MATCH, R3_HISTORY_FILTER_HITS, R3_HISTORY_FILTER_MISS, R3_LEGACY_NO_NAME_CHECK, R3_CASES_PASSED}`；R4 `{R4_PHOTO_IMAGES, R4_NAME_SHOWN, R4_CHECKBOX_DEFAULT_UNCHECKED, R4_OK_DISABLED_UNCHECKED, R4_OK_ENABLED_AFTER_CHECK, R4_PAYLOAD_NAME_MATCHES_TRUE, R4_COLLECTED_BRANCH_CONFIRM, R4_SECOND_DOC_NO_CONFIRM, R4_RENDER_ERRORS, R4_PLANT_DISABLE_RED}`；R5 `{R5_CODE_OPTIONS, R5_OK_DISABLED_WITHOUT_CODE, R5_OK_DISABLED_WITHOUT_REASON, R5_PAYLOAD_CODE_IS_NAME_MISMATCH, R5_RENDER_ERRORS, R5_PLANT_CODE_GATE_RED}`；R6 `{R6_PAGE_USES_UTIL, R6_CONFIRM_ONLY_FROM_CHECKBOX, R6_CODES_MATCH_BACKEND, R6_ESLINT_NO_UNDEF, R6_PC_BUILD_EXIT, R6_NEG_CONFIRM_GATE_RED, R6_NEG_CODE_PARITY_RED, R6_CASES_PASSED}`；R7 `{R7_API_CONFIRM_FIELD, R7_API_REJECT_CODE, R7_API_HISTORY_FIELDS, R7_UI_CONFIRM_STEP, R7_UI_REJECT_CODE, R7_CASES_CONFIRM_CONTROL}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R4_PHOTO_IMAGES` = DOM 中证件照 `img` 数（2）；`R5_CODE_OPTIONS` = 展开下拉后的 option 数（5）；`R4_RENDER_ERRORS`/`R5_RENDER_ERRORS` = 页面 error 事件数（0）；`R6_ESLINT_NO_UNDEF` = `no-undef` error 数（0）。
- provenance：七条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R1 去掉确认门 → `R1_MISSING_CONFIRM_COLLECTED_400` 变 0；R2 接受未知码 → `R2_INVALID_CODE_400` 变 0；R3 忽略 `reject_code` 过滤 → `R3_HISTORY_FILTER_MISS` 变 1；R4 植入「删 `disabled`」副本 → `R4_PLANT_DISABLE_RED` 变 0；R5 植入「去 code 门」副本 → `R5_PLANT_CODE_GATE_RED` 变 0；R6 内存注入（确认门移除 / 码表漂移）→ 对应 NEG token 变 0；R7 删除任一文档锚点 → 对应 token 变 0。

## Input Truth & Tool Preflight

- **Source of truth**：① 审核行为以 `backend/handlers/face_review.go` 的 `Review`/`History` 为准；② 队列数据形态以 `faceReviewItem`/`Queue` 为准（`:38-167`）；③ 前端契约以 `frontend-pc/src/pages/admin/face-review/index.jsx` 与 `frontend-pc/src/services/api.js:707-714` 为准；④ 用户侧可见口径以 `backend/handlers/face_capture.go:195-232` 与 `services.Notify` 为准；⑤ 文档真值 = `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/id-photos.md` 当前文本。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'name_matches_id_card\|reject_code' origin/develop -- backend frontend-pc`；若已存在同义实现（本单可能被他人先做）→ 停手按 `plan_gap` 回 Architect，不猜。
- **端点口径**：`bash scripts/api-endpoint-check.sh --check tmp/3298-endpoints.txt` → `OK=4 UNKNOWN=0 TOTAL=4`（只读核对，本轮已执行）；本单**不改路由**，只扩请求/响应字段。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3298/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（r1/r2/r3 期望各 2 个顶层用例，r6 期望 2 个）；Chromium/esbuild 存在性由 `verify-3298.mjs` 的 `findChrome()` 判定，缺失 → `CHROMIUM_NOT_FOUND`（exit 2，**不得**当 PASS）。
- **输入损坏拒绝**：r1–r3 若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判定 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记；`docs/cases/id-photos.md` 非 Core Documents，但属实名认证审核用例权威，按 design-doc-coverage 一并同步。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 确认字段 = `name_matches_id_card`（bool），**注册核身批次 approve 必须 true**；`second_doc` 复审批次不要求（该批次无姓名录入对象，其证件一致性是 #2037 既有评审项） | Architect（本单） | #3298 验收「已采录与未采录两条分支都要求确认」只覆盖注册核身；第二证件复审不产生 `users.real_name`，强行套用会把「类型指定」误判为「姓名核对」 | 若 Owner 要求第二证件复审也必须确认 → 另立 Issue（需新增独立语义字段），实现期不得自行把 `name_matches_id_card` 套到 second_doc |
| D2 结构化驳回码 = 5 值枚举，后端 `validRejectCode` 为唯一判定，前端选项集必须逐字一致 | Architect（本单） | 前端选项若多一个后端不认的码 → 员工提交必 400；R6 码表一致性断言把两侧钉死 | 若产品要求增删码值 → 先改本单计划与 R6 断言，不得只改前端 |
| D3 **无 DB schema 变更**：确认结论/时间/驳回码落 `audit_logs.details`（既有快照路径），顾客可见文案落既有 `face_capture_batches.reject_reason`；审计写失败改为 fail-closed（回滚 + 500），不再 log-only | Architect（本单） | 新增模型列会触发启动 schema 校验与迁移工件断言（AGENTS「模型变更必须配 migration + 启动校验兜底」），而本单的追溯需求在既有快照合并路径内可满足；审计是「不得未核对即通过」的证明，写失败不能当成功 | 若 Owner 要求可按驳回码做 DB 级统计/索引 → 另立迁移 Issue（新增 `reject_code` 列），本单不扩面 |
| D4 前端证据形态：R4/R5 = 真实 DOM（esbuild 打包真实组件 + headless Chromium `render(`/点击），R6 = 源码接线 + 码表一致性 + ESLint/构建，按 **UI static exemption（Architect 豁免）** 登记 | Architect（本单） | `frontend-pc` 无 jsdom/@testing-library/vitest（F13），既有先例 #3266/#3267 用同形态；R4/R5 才是控件可见可点的判据，R6 只证明接线与码表，不替代渲染 | 若审计要求 R6 也做 DOM → 需先为 PC 建组件测试基础设施（另立 Issue），不得把 static 断言写成 render 证据 |
| D5 全量回归归属：本单是独立 Issue（无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行出现全量套件 → `E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`，回 Architect 改合同 |
| D6 用户侧提示渠道 = 通知内容（`id_verify`）+ `/user/face-capture/status` 响应里的 `latest_batch.reject_reason`（后端生成的标签+指引文案）；不改移动端页面文案 | Architect（本单） | #3298 只要求「用户侧收到明确提示（重填姓名 / 重传证件照）」，两渠道已覆盖；移动端页内分型文案（rejected 状态下按码显示）属增量体验 | 若 Owner 要求核身页/编辑资料页按码显示不同文案 → 另立 Issue（涉及 `frontend-mobile` 双端页面） |
| D7 判据可假：每行至少一条注入负例，且负例结果必须记录；不得只堆正向断言 | Architect（本单） | #2339/#2435 长返工教训（只堆正向会让「根本没改」判绿） | 任一负例无法执行（缺夹具/缺注入点）→ 回 Architect 调整行，不得静默删除 |

## Dependencies

无

## Out of Scope

- **不给第二证件复审批次加姓名确认**（D1）；其「第二证件 ↔ 身份证照一致」仍是 #2037 的评审项。
- **不新增数据库列 / 不新增迁移**（D3）；不改 `backend/models/models.go`。
- **不改移动端 UI 文案**（D6）：提示经通知与 `face-capture/status` 下发。
- **不改 OCR 能力本身**（#2310 未接入 `IdPhotoUploader`）：本单只保证确认态**只能**来自员工勾选，任何预填（含未来 OCR）都不能置确认（R6 断言）。
- **不改 IAM / beaconiam**：审核权限与人员体系不变。
- **不改 `/user/face-capture` 提交路径**与队列/用户详情端点结构（只读复用 F10）。
- **不改 `/admin/face-review/user/:userId`**（用户详情区块只读展示，`ui.md:1028` 口径不变）。
- **不跑全量 `go test ./...` 作为合同行**（D5）。
- **不引入前端组件测试基础设施**（vitest/jsdom）——那会扩大本单到工具链改造（D4）。
- **不改驳回后的用户侧 `id_verify_status` 派生逻辑**（`rejected` 语义不变）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3298.sh r1` | `docs/evidence/3298/R1-approve-confirm.txt` | `R1_MISSING_CONFIRM_COLLECTED_400=1`、`R1_MISSING_CONFIRM_UNCOLLECTED_400=1`、`R1_FALSE_CONFIRM_400=1`、`R1_CONFIRMED_APPROVED=1`、`R1_AUDIT_NAME_CONSISTENCY_MATCHED=1`、`R1_AUDIT_NAME_CHECKED_AT_SET=1`、`R1_BATCH_REVIEWED_BY_SET=1`、`R1_SECOND_DOC_UNCHANGED=1`、`R1_CASES_PASSED=2` | 全 `1`，`R1_CASES_PASSED=2` | 去掉 `name_matches_id_card` 门 → `R1_MISSING_CONFIRM_COLLECTED_400` 与 `R1_MISSING_CONFIRM_UNCOLLECTED_400` 变 0；审计不写确认键 → `R1_AUDIT_NAME_CONSISTENCY_MATCHED` 变 0；要求 second_doc 也确认 → `R1_SECOND_DOC_UNCHANGED` 变 0 | dev |
| R2 | `bash scripts/verify-3298.sh r2` | `docs/evidence/3298/R2-reject-code.txt` | `R2_MISSING_CODE_400=1`、`R2_INVALID_CODE_400=1`、`R2_NAME_MISMATCH_REJECTED=1`、`R2_REASON_HAS_LABEL=1`、`R2_REASON_HAS_GUIDANCE=1`、`R2_NOTIFY_HAS_GUIDANCE=1`、`R2_AUDIT_REJECT_CODE=1`、`R2_NOTIFY_TITLE_KEPT=1`、`R2_CASES_PASSED=2` | 全 `1`，`R2_CASES_PASSED=2` | 接受未知码（只校验非空）→ `R2_INVALID_CODE_400` 变 0；`reject_reason` 直接存自由文本 → `R2_REASON_HAS_GUIDANCE` 变 0；通知仍只拼自由文本 → `R2_NOTIFY_HAS_GUIDANCE` 变 0 | dev |
| R3 | `bash scripts/verify-3298.sh r3` | `docs/evidence/3298/R3-history.txt` | `R3_HISTORY_NAME_CHECKED_TRUE=1`、`R3_HISTORY_NAME_CHECKED_AT_SET=1`、`R3_HISTORY_CONSISTENCY_MATCHED=1`、`R3_HISTORY_REJECT_CODE_MATCH=1`、`R3_HISTORY_FILTER_HITS=1`、`R3_HISTORY_FILTER_MISS=0`、`R3_LEGACY_NO_NAME_CHECK=1`、`R3_CASES_PASSED=2` | 全 `1`，`R3_HISTORY_FILTER_MISS=0`，`R3_CASES_PASSED=2` | 历史不返回确认字段 → `R3_HISTORY_NAME_CHECKED_TRUE` 变 0；忽略 `reject_code` 过滤 → `R3_HISTORY_FILTER_MISS` 变 1；旧记录缺失时默认 true → `R3_LEGACY_NO_NAME_CHECK` 变 0 | dev |
| R4 | `bash scripts/verify-3298.sh r4` | `docs/evidence/3298/R4-approve-modal.txt` | `R4_PHOTO_IMAGES=2`、`R4_NAME_SHOWN=1`、`R4_CHECKBOX_DEFAULT_UNCHECKED=1`、`R4_OK_DISABLED_UNCHECKED=1`、`R4_OK_ENABLED_AFTER_CHECK=1`、`R4_PAYLOAD_NAME_MATCHES_TRUE=1`、`R4_COLLECTED_BRANCH_CONFIRM=1`、`R4_SECOND_DOC_NO_CONFIRM=1`、`R4_RENDER_ERRORS=0`、`R4_PLANT_DISABLE_RED=1` | `R4_PHOTO_IMAGES=2`、其余 `1`、`R4_RENDER_ERRORS=0` | 删 `disabled={!gate.ok}` → `R4_PLANT_DISABLE_RED` 变 0；载荷漏确认字段 → `R4_PAYLOAD_NAME_MATCHES_TRUE` 变 0；已采录分支不渲染勾选 → `R4_COLLECTED_BRANCH_CONFIRM` 变 0 | dev |
| R5 | `bash scripts/verify-3298.sh r5` | `docs/evidence/3298/R5-reject-modal.txt` | `R5_CODE_OPTIONS=5`、`R5_OK_DISABLED_WITHOUT_CODE=1`、`R5_OK_DISABLED_WITHOUT_REASON=1`、`R5_PAYLOAD_CODE_IS_NAME_MISMATCH=1`、`R5_RENDER_ERRORS=0`、`R5_PLANT_CODE_GATE_RED=1` | `R5_CODE_OPTIONS=5`、其余 `1`、`R5_RENDER_ERRORS=0` | 去掉 code 必填门 → `R5_PLANT_CODE_GATE_RED` 变 0；载荷键写成 `code` → `R5_PAYLOAD_CODE_IS_NAME_MISMATCH` 变 0 | dev |
| R6 | `bash scripts/verify-3298.sh r6` | `docs/evidence/3298/R6-wiring.txt` | `R6_PAGE_USES_UTIL=1`、`R6_CONFIRM_ONLY_FROM_CHECKBOX=1`、`R6_CODES_MATCH_BACKEND=1`、`R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0`、`R6_NEG_CONFIRM_GATE_RED=1`、`R6_NEG_CODE_PARITY_RED=1`、`R6_CASES_PASSED=2` | `R6_ESLINT_NO_UNDEF=0`、`R6_PC_BUILD_EXIT=0`、其余 `1`，`R6_CASES_PASSED=2` | 页面内联确认字面量（绕过 util）→ `R6_PAGE_USES_UTIL` 变 0；前端多一个后端不认的码 → `R6_CODES_MATCH_BACKEND` 变 0；预填也能置确认 → `R6_CONFIRM_ONLY_FROM_CHECKBOX` 变 0 | dev |
| R7 | `bash scripts/verify-3298.sh r7` | `docs/evidence/3298/R7-docs.txt` | `R7_API_CONFIRM_FIELD=1`、`R7_API_REJECT_CODE=1`、`R7_API_HISTORY_FIELDS=1`、`R7_UI_CONFIRM_STEP=1`、`R7_UI_REJECT_CODE=1`、`R7_CASES_CONFIRM_CONTROL=1` | 全 `1` | 删除任一文档锚点 → 对应 token 变 0；api.md 只写字段名不写 400 语义 → `R7_API_CONFIRM_FIELD` 变 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R2 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R3 | backend | Go 定向用例 + 真实 PG（`-run` 选择器） |
| R4 | render | headless Chromium 真实 DOM `render(` + 点击/输入交互 |
| R5 | render | headless Chromium 真实 DOM `render(` + 下拉/输入交互 |
| R6 | static | 源码接线 + 码表一致性 + ESLint/构建（D4 = UI static exemption，Architect 豁免；渲染证据由 R4/R5 承担） |
| R7 | static | 文档锚点静态计数 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3298/R1-approve-confirm.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R2-reject-code.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R3-history.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R4-approve-modal.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R5-reject-modal.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R6-wiring.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3298/R7-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/handlers/face_review.go`（确认门 + 驳回码 + 生成文案 + 审计快照 + 历史字段/过滤 + 审计失败 fail-closed）
- `backend/handlers/face_review_name_check_3298_test.go`（新增：R1–R3 定向用例）
- `backend/handlers/face_review_1791_test.go`（翻转 approve/reject 载荷与 1 条文案断言）
- `backend/handlers/face_review_history_test.go`（翻转载荷 + `Contains` 文案断言）
- `backend/handlers/face_second_doc_1924_test.go`（registration approve 载荷加确认字段）
- `backend/handlers/face_second_doc_autobatch_2435_test.go`（registration approve 载荷加确认字段）
- `frontend-pc/src/pages/admin/face-review/index.jsx`（改用新对话框 + 历史列/详情/筛选）
- `frontend-pc/src/components/FaceReviewModals.jsx`（新增：通过/驳回对话框 + 证件照对照 + 强制确认 + 结构化驳回）
- `frontend-pc/src/utils/faceReviewCheck.js`（新增：选项/门控/载荷/校验纯函数）
- `frontend-pc/tests/faceReviewCheck-3298.test.mjs`（新增：真值表 + 码表一致性 + 注入负例）
- `frontend-pc/tests/faceReviewWiring-3298.test.mjs`（新增：页面接线静态断言 + 注入负例）
- `scripts/verify-3298.mjs`（新增：esbuild + headless Chromium DOM 渲染/交互 + 植入副本负例）
- `scripts/verify-3298.sh`（新增：r1–r7 证据 runner，`verify-lib` + `go-test-guard`）
- `docs/spec/api/api.md`（approve/reject 契约 + 400 语义 + 审计快照键 + history 字段/过滤）
- `docs/spec/ui/ui.md`（§2.6.2c 审核交互 + 历史列/详情/筛选）
- `docs/cases/id-photos.md`（审核用例 controls/gate 更新）
- `docs/evidence/3298/plan.md`（本计划）
- `docs/evidence/3298/R1-approve-confirm.txt`
- `docs/evidence/3298/R2-reject-code.txt`
- `docs/evidence/3298/R3-history.txt`
- `docs/evidence/3298/R4-approve-modal.txt`
- `docs/evidence/3298/R5-reject-modal.txt`
- `docs/evidence/3298/R6-wiring.txt`
- `docs/evidence/3298/R7-docs.txt`
- `docs/evidence/3298/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3298/pre-ready-3298.json`（持久 gate 报告）

### Workload

- Size: L
- Basis: 前后端契约同批落地（后端 1 文件 + 5 个测试文件、PC 1 页 + 1 组件 + 1 util + 2 测试、证据脚本 2 个、文档 3 份）；不改路径/不加列/无迁移；L 由文件数（>5）与「同一语义三端（后端/PC/文档）一致」决定
- Confidence: high（现状事实逐条可复现；DDL 与 OCR 已显式排除）
- 不拆分理由：确认字段是**同一部署单元**的契约（后端强制 + PC 提交 + 文档）；拆成后端先合会让旧 UI 立即 400，拆成前端先合会发送后端不认的字段 → 中间态不可发布

*Model: DeepSeek V4.1 Flash 1017*


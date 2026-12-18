## Accepted Plan (Rev 1)

Issue: #3604 — [Bug][UX] 第二证件复审驳回原因仍套用身份证文案（id_photo_unclear 等全局驳回码未按 kind 区分）
Checks-Index: v1

Tags: bug, status:todo, size:S, code:go, code:js

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S,code:go,code:js" --files "backend/handlers/face_review.go,backend/handlers/face_review_second_doc_3604_test.go,frontend-pc/src/utils/faceReviewCheck.js,frontend-pc/src/components/FaceReviewModals.jsx,frontend-pc/src/pages/admin/face-review/index.jsx,frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs,scripts/verify-3604.sh,scripts/verify-3604.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md" --list`
>   → 选中 `light-heavy` / `verification-matrix` / `plan-completeness`（必选 baseline）+ `frontend-diag` / `enum-validation`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S`：GitHub 流程与规模标签，不在 `prompts/checks/index.tsv`，显式登记（Decision Lock D7），不静默忽略。
> - 已选中但触发器不匹配：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（Issue 无浏览器 JS 异常/Console/白屏报错；缺陷为驳回文案未按 `kind` 区分，由 Go handler 测试 + 真实 DOM 渲染判定）。
> - `WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤登记：`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：已读 `AGENTS.md ## Core Documents` 以及 `docs/spec/api/api.md` `POST /api/admin/face-review/:batchId` / `docs/spec/ui/ui.md` §2.6.2c / `docs/cases/id-photos.md` P-04；现有核心文档把驳回类型固定为 5 类身份证口径，需按 `kind=second_doc` 补第二证件语义并登记 `[Core Update Required]`）、`SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`## Core Update` 逐文档列现状/修改/原因）、`SKIP:CHECK_NOT_SELECTED enum-validation`（内联：不改任何枚举 wire 值；`reject_code` 五值 `name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other` 与 `face_capture_batches.kind` 均保持不变，新增的只是按 kind 的文案映射与前端子集）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改请求/响应字段、不新增端点、不改表结构；`reject_code`/`reason`/`reject_reason`/通知 `ntype=id_verify` 契约不变，仅 `second_doc` 文案按 kind 生成）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不改任何错误分支，通知仍在事务提交后既有 `Notify` 路径）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无模型/迁移/DDL 变更，历史记录不重写）、`SKIP:CHECK_NOT_SELECTED reachability`（内联：生产入口 `POST /api/admin/face-review/:batchId` → `FaceReviewHandler.Review` → `rejectReasonTextForKind(batch.Kind, ...)`；`second_doc` 批次经 `batch.Kind == faceCaptureKindSecondDoc` 分支，PC 入口 `FaceReviewRejectModal` 消费 `rejectCodeOptionsForKind(record.kind)` 与 `validateRejectForm({kind})`；`GET /api/admin/face-review/history` 返回批次的 `reject_reason` 与 `kind`，前端历史列/详情按 `kind` 显示标签）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：真实 DOM 证据由 R3 的 Chromium 渲染/点击承担，非源码 grep）、`SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：R3 真实 DOM + R4 node --test/ESLint/build）、`SKIP:CHECK_NOT_SELECTED api-path-check`（内联：不新增/修改 HTTP 调用路径，仅改 PC 本地选项与文案；既有端点 `POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history` 已注册）、`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：R1/R2 Go handler 测试含真实 PG + 负例；R3 真实 DOM + 植入负例；R4 码表一致性/现有测试/ESLint/build）。
> - **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / `api-endpoint-check.sh` / `api-text`；未执行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未写业务代码。运行期证据 R1–R5 由 `/work` 在 heavy 结点生成。

## 现状核对（只读，baseline `origin/develop` @ `f79732630`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| 1 | `FaceReviewHandler.Review` 对所有 kind 统一调用 `rejectReasonText(req.RejectCode, req.Reason)` 生成顾客可见文案，未传入 `batch.Kind` | `backend/handlers/face_review.go:501`；`rejectCodeText` / `rejectReasonText` `:734-759` |
| 2 | `rejectCodeText` 全局固定身份证/人脸口径：`id_photo_unclear` → `身份证照片不清晰或不完整` / `请重新上传清晰、完整的身份证正反面照片`；`name_mismatch`/`id_expired` 等同样为身份证口径 | `backend/handlers/face_review.go:734-747` |
| 3 | 驳回文案单一写入 `rejectText`：`face_capture_batches.reject_reason`、审计快照 `audit_logs.details.reject_reason`、通知正文原因全部复用同一变量（因此改文案源即可三处同源） | `backend/handlers/face_review.go:501,558-564,654-660,686-698` |
| 4 | `second_doc` 复审驳回后的通知标题/正文前缀已按 kind 使用第二证件语义（#3545），但正文原因仍拼接 `rejectText`（身份证口径） | `backend/handlers/face_review.go:686-698`；`backend/handlers/face_review_notify_3545_test.go:69-122` |
| 5 | 前端 `REJECT_CODE_OPTIONS` 是 5 项全局身份证口径，`REJECT_CODE_VALUES`/`REJECT_CODE_LABELS` 无 kind 维度；`FaceReviewRejectModal` 不区分 kind 直接 `options={REJECT_CODE_OPTIONS}` | `frontend-pc/src/utils/faceReviewCheck.js:14-51`；`frontend-pc/src/components/FaceReviewModals.jsx:332-405`（options 在 `:391`） |
| 6 | 历史列表列 `reject_code` 与详情弹窗驳回类型都调用无 kind 的 `rejectCodeLabel(v)`；历史筛选下拉使用全局 5 项 `REJECT_CODE_OPTIONS` | `frontend-pc/src/pages/admin/face-review/index.jsx:310-315,404,480` |
| 7 | `validRejectCode` 五值枚举（wire 值）与 `reason` 校验规则（仅 `other` 必填）是现有契约，必须保持 | `backend/handlers/face_review.go:725-731,442-452`；`docs/spec/api/api.md:6156-6168` |
| 8 | 前端码表一致性测试当前只比对 `REJECT_CODE_VALUES` 与后端 `validRejectCode` 逐字同集（5 值）；无 kind 语义一致性断言 | `frontend-pc/tests/faceReviewCheck-3298.test.mjs:162-183` |
| 9 | 既有真实 DOM 驳回弹窗证据只覆盖 registration 5 项与原因门；无 `second_doc` 驳回弹窗 DOM 断言 | `scripts/verify-3298.mjs:222-290`；`scripts/verify-3547.mjs` |
| 10 | 既有 `#3545` 测试对 second_doc 只用 `reject_code=other`（文案「其他（见审核备注）」不变），故本单不翻转其断言；`#3545` 计划 D4「second_doc 驳回原因沿用全局 rejectCodeText」由本单按新需求更新（非测试断言翻转） | `backend/handlers/face_review_notify_3545_test.go:69-122`；`docs/evidence/3545/plan.md` D4 |
| 11 | 移动端 `EditProfile` 直接展示 `id_photo_other_reject_reason`（= 最新 second_doc 批次 `reject_reason`）；通知正文直接展示后端写入内容；历史接口 `reject_reason` 取 `face_capture_batches.reject_reason`（快照仅有 `reject_code`/`kind`，无覆盖原因） | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:465-467,111`；`backend/handlers/face_review.go:920-947`；`docs/spec/api/api.md:888` |
| 12 | 现有 `#3298/#3547` 码表/原因门工作流：前端 `validateRejectForm` 仅校验全局 5 值；仅 `other` 必填 reason；标准类自动可用 | `frontend-pc/src/utils/faceReviewCheck.js:151-166`；`backend/handlers/face_review_reject_reason_3547_test.go` |

## 变更设计（实现前锁定）

### D1 后端：kind-aware 驳回文案（单源）

`backend/handlers/face_review.go`（只改文案选择与函数签名扩展，不动事务/状态/快照字段/通知类型）：

1. 新增 `rejectCodeTextForKind(kind, code string) (string, string)`：
   - `kind == faceCaptureKindSecondDoc` → 调用 `secondDocRejectCodeText(code)`；
   - 其余 kind（`registration` / `identity` / 历史空值等）→ 逐字返回既有 `rejectCodeText(code)`，保证 regression 不变。
2. 新增 `secondDocRejectCodeText(code string) (string, string)`，覆盖全部 5 个既有 wire 值（wire 枚举不变；UI 只提供其中 2 项，其余为旧客户端/历史值兼容映射），**任何文案不得含「身份证」/「人脸」/「实名认证」**：

| wire `reject_code` | second_doc 标签 | second_doc 顾客指引 |
|---|---|---|
| `name_mismatch` | `第二证件信息与提交信息不一致` | `请核对并重新上传本人第二证件照片` |
| `id_photo_unclear` | `第二证件照片不清晰或不完整` | `请重新上传清晰、完整的第二证件照片` |
| `selfie_mismatch` | `第二证件照片与提交信息不符` | `请重新上传清晰、完整的第二证件照片` |
| `id_expired` | `第二证件已过期` | `请更新有效证件后重新上传证件照` |
| `other` | `其他（见审核备注）` | `请按审核备注补充材料后重新提交` |

3. 新增 `rejectReasonTextForKind(kind, code, note string) string`：调用 `rejectCodeTextForKind(kind, code)` 拼装 `<标签>：<指引>`；仅 `code == "other"` 且 note 非空时追加 `（审核备注：<trim(note)>）`；空白 note 忽略（与 #3547 一致）。
4. 保留 `rejectCodeText(code)` 与 `rejectReasonText(code, note)` 作为默认（registration）包装，避免破坏既有测试/调用方。
5. `Review()` 中 `rejectText = rejectReasonTextForKind(batch.Kind, req.RejectCode, req.Reason)`；既有 `face_capture_batches.reject_reason`、审计快照 `reject_reason`、通知正文原因继续全部复用 `rejectText`，因此通知/历史/快照自动同源一致。
6. `validRejectCode` 五值与校验顺序（`reject_code` → `other` reason → batch 404 → second_doc/5 项/姓名确认）不变；`second_doc` 仍接受全部 5 个 wire 值（不因 kind 拒绝旧客户端/历史值，避免版本错配）。
7. 通知标题/正文前缀保持 #3545 已锁定的第二证件语义（`第二证件审核未通过，请重新提交` / `您的第二证件审核未通过，请重新提交。原因：` + `rejectText`）；`ntype=id_verify`、`ref_id=user_id`、`ref_type=user` 不变。

### D2 前端纯函数层（`frontend-pc/src/utils/faceReviewCheck.js`）

1. `REJECT_CODE_OPTIONS`（5 项）与 `REJECT_CODE_VALUES`/`REJECT_CODE_LABELS` **保持逐字不变**（wire 码表与 registration/identity 选项不变）。
2. 新增 `SECOND_DOC_REJECT_CODE_LABELS`（覆盖全部 5 个 wire 值，标签与后端 `secondDocRejectCodeText` 逐字一致）：
   - `name_mismatch` → `第二证件信息与提交信息不一致`
   - `id_photo_unclear` → `第二证件照片不清晰或不完整`
   - `selfie_mismatch` → `第二证件照片与提交信息不符`
   - `id_expired` → `第二证件已过期`
   - `other` → `其他（见审核备注）`
3. 新增 `SECOND_DOC_REJECT_CODE_OPTIONS`（仅 2 项：`id_photo_unclear` 使用第二证件标签 + `other`）与 `SECOND_DOC_REJECT_CODE_VALUES`。
4. 新增 `rejectCodeOptionsForKind(kind)`：`kind === 'second_doc'` 返回 `SECOND_DOC_REJECT_CODE_OPTIONS`，否则返回 `REJECT_CODE_OPTIONS`。
5. `rejectCodeLabel(code, kind)`：`kind === 'second_doc'` 时查 `SECOND_DOC_REJECT_CODE_LABELS`，否则查 `REJECT_CODE_LABELS`；未知 code 仍返回 `-`（兼容旧记录）。
6. `validateRejectForm({ rejectCode, reason, kind } = {})`：按 kind 选择允许集合（second_doc → `SECOND_DOC_REJECT_CODE_VALUES`；其余/缺省 → `REJECT_CODE_VALUES`），非法仍返回 `驳回类型无效`；`other` 必填 reason 规则不变。`buildRejectPayload` 形状不变（`{action:'reject', reject_code, reason}`）。

### D3 前端弹窗与历史展示

1. `frontend-pc/src/components/FaceReviewModals.jsx`：
   - `FaceReviewRejectModal` 的 `Select` 改为 `options={rejectCodeOptionsForKind(record && record.kind)}`；
   - `validateRejectForm({ rejectCode, reason, kind: record && record.kind })`；
   - 下拉 placeholder/hint 保持通用说明（不出现身份证文案）；`other` 必填提示/禁用在 second_doc 下沿用既有逻辑。
2. `frontend-pc/src/pages/admin/face-review/index.jsx`：
   - 历史表格 `reject_code` 列改为 `render: (v, r) => (v ? rejectCodeLabel(v, r.kind) : '-')`；
   - 历史详情弹窗驳回类型改为 `rejectCodeLabel(historyDetail.reject_code, historyDetail.kind)`；
   - 历史筛选下拉 `options={REJECT_CODE_OPTIONS}` 保持全局 5 值（跨 kind 过滤，wire 值不变），避免筛选遗漏。
3. 不改移动端代码：`EditProfile` 直接展示后端 `id_photo_other_reject_reason`（来自 `face_capture_batches.reject_reason`），系统通知展示后端写入的正文；后端同源修复后两端自动得到第二证件文案。

### D4 测试与证据（红绿 / 负例）

1. **新增 `backend/handlers/face_review_second_doc_3604_test.go`**（`testfixtures.SetupTestDB(t)`，复用同包 `faceReviewRouter`/`postReview`，无裸连接/DDL/TRUNCATE）：
   - `TestFaceReviewSecondDoc3604_RejectSemantics`：
     - fixture：用户 `id_photo_front/back/other` 非空、`face_verified=false`、`id_photo_other_type='work'`；`kind=second_doc` pending 批次（可另建同用户 `registration` pending 保持不受影响）。
     - `POST /api/admin/face-review/:batchId` `{"action":"reject","reject_code":"id_photo_unclear","reason":"证件模糊"}`（标准类 reason 可选）→ 200。
     - 断言 `face_capture_batches.reject_reason == "第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片"`（无「身份证」，无「审核备注」，不含 note）；通知恰 1 条 `type=id_verify`，标题 `第二证件审核未通过，请重新提交`、正文 `您的第二证件审核未通过，请重新提交。原因：` + 上述文案，且不含「身份证」「人脸核身」；审计快照 `kind=second_doc`、`reject_code=id_photo_unclear`、`reject_reason` 与批次/通知一致、`reject_note="证件模糊"`；`GET /api/admin/face-review/history?reject_code=id_photo_unclear` 命中该批次且 `reject_reason`/`reject_code`/`kind` 一致；`registration` pending 仍 pending。
     - 输出 token：`S3604_SD_REJECT_STATUS=1`、`S3604_SD_BATCH_TEXT_SECOND_DOC=1`、`S3604_SD_NO_ID_CARD_COPY=1`、`S3604_SD_NOTIFY_MATCHES=1`、`S3604_SD_NOTIFY_NO_FACE_COPY=1`、`S3604_SD_SNAPSHOT_MATCHES=1`、`S3604_SD_HISTORY_MATCHES=1`。
   - `TestFaceReviewSecondDoc3604_AllWireCodes`：
     - 断言 `validRejectCode` 仍接受全部 5 个既有 wire 值；
     - 对 5 个 code 调 `rejectReasonTextForKind("second_doc", code, "内部备注")`，每个结果都含「第二证件」/「其他」且**不含**「身份证」「人脸」「实名认证」；`id_photo_unclear` 精确等于第二证件标签+指引；`other` 精确追加 `（审核备注：内部备注）`。
     - 输出 token：`S3604_WIRE_CODES_UNCHANGED=1`、`S3604_SD_ALL_CODES_NO_ID_CARD=1`。
   - `TestFaceReviewSecondDoc3604_RegistrationRegression`：
     - `kind=registration` pending 批次用同一请求（`id_photo_unclear` + note）→ 200；批次 `reject_reason` 精确等于旧文案 `身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片`，通知标题 `实名认证未通过，请重新采集`、正文 `您的人脸核身审核未通过，请重新采集。原因：`+旧文案，审计快照 `reject_reason` 同旧文案；`rejectReasonTextForKind("identity", "id_photo_unclear", "")` 同旧文案。
     - 输出 token：`S3604_REG_BATCH_TEXT_UNCHANGED=1`、`S3604_REG_NOTIFY_UNCHANGED=1`、`S3604_REG_SNAPSHOT_UNCHANGED=1`、`S3604_IDENTITY_TEXT_UNCHANGED=1`。
2. **新增 `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`**（`node --test`，输出 `VERIFY_TOKEN_FILE` token）：
   - `rejectCodeOptionsForKind('second_doc')` 恰 2 项 `id_photo_unclear`/`other`，label 为第二证件语义且无「身份证」；`rejectCodeOptionsForKind('registration')`/`('identity')`/缺省仍为 5 项原标签；
   - `rejectCodeLabel('id_photo_unclear','second_doc')` = 第二证件标签，`rejectCodeLabel('id_photo_unclear','registration')` = 原身份证标签；
   - `validateRejectForm({rejectCode:'id_photo_unclear', kind:'second_doc'})` ok、`{rejectCode:'name_mismatch', kind:'second_doc'}` 拒绝、`{rejectCode:'name_mismatch'}` 仍 ok、`other` 缺 reason 仍拒绝；`buildRejectPayload` 形状不变；
   - **前后端码表一致性**：解析 `backend/handlers/face_review.go` 的 `validRejectCode` 与 `REJECT_CODE_VALUES` 仍逐字同集（5）；解析 `secondDocRejectCodeText` 的标签映射与 `SECOND_DOC_REJECT_CODE_LABELS` 逐字一致（5 个键），且 `SECOND_DOC_REJECT_CODE_VALUES` 是 wire 集子集并保留 `other`；每个第二证件标签/指引无「身份证」；
   - 注入负例（可执行）：① 将 `rejectCodeOptionsForKind` 改成永远返回全局选项 → 同一判据判红；② 将后端 `secondDocRejectCodeText` 的 `id_photo_unclear` 标签改回身份证口径 → 标签一致性判据判红。
   - 输出 token：`S3604_FE_SD_OPTIONS_TWO=1`、`S3604_FE_SD_NO_ID_CARD_LABEL=1`、`S3604_FE_SD_LABELS_MATCH_BACKEND=1`、`S3604_FE_REG_OPTIONS_FIVE=1`、`S3604_FE_REG_COPY_UNCHANGED=1`、`S3604_FE_NEG_KIND_TABLE_RED=1`、`S3604_FE_NEG_LABEL_PARITY_RED=1`。
3. **新增 `scripts/verify-3604.mjs` + `scripts/verify-3604.sh`**（沿用 `verify-3547.mjs` esbuild + headless Chromium 真实组件渲染模式；`heavy-run.sh --scope host` 包重命令；首行 provenance，尾行 `verify_lib_finish 3604`；`go test` 经 `scripts/go-test-guard.sh` 零用例判红；Chromium 缺失 exit 2 不得伪装 PASS）：
   - R1：`go test ./handlers -v -run '^TestFaceReviewSecondDoc3604_(RejectSemantics|AllWireCodes)$'` → 搬运 9 个 `S3604_SD_*`/`S3604_WIRE_*` token + `S3604_SD_TEST_EXIT=0`；
   - R2：`go test ./handlers -v -run '^TestFaceReviewSecondDoc3604_RegistrationRegression$'` + 既有 face-review 定向回归（`^TestFaceReview_(Approve|Reject|SecondDoc)$`、`^TestFaceReviewRejectReason_.*$`、`^TestFaceReviewNotify3545_.*$`、`^TestFaceReviewNameCheck_.*$`）+ `cd backend && go build ./...` → 搬运 4 个 `S3604_REG_*`/`IDENTITY` token + `S3604_GO_BUILD_EXIT=0`、`S3604_REGRESSION_EXIT=0`；
   - R3：`node scripts/verify-3604.mjs reject` → 真实 DOM：`second_doc` 弹窗打开下拉选项数=2、含「第二证件照片不清晰或不完整」、弹窗文本无「身份证」、选该类型后无需 reason 可提交、提交 payload `reject_code=id_photo_unclear`/`reason=''`；`registration` 弹窗选项数=5 且含旧「身份证照片不清晰或不完整」；植入「second_doc 不走 kind 选项过滤」副本负例被捕获；输出 9 个 `S3604_DOM_*` token；
   - R4：`node --test` 新测试 + `faceReviewCheck-3298.test.mjs` + `faceReviewCheck-3547.test.mjs` + `faceReviewWiring-3298.test.mjs`（4 个文件均 exit 0）+ 定向 ESLint 三文件 `no-undef=0` + `cd frontend-pc && vite build` exit 0 → 输出 7 个 `S3604_FE_*` token + `S3604_FE_NODE_TEST_FILES_PASSED=4`、`S3604_FE_ESLINT_NO_UNDEF=0`、`S3604_FE_PC_BUILD_EXIT=0`；
   - R5：静态 grep 文档锚点 → `S3604_DOC_API_KIND_COPY=1`、`S3604_DOC_UI_KIND_COPY=1`、`S3604_DOC_CASES_KIND_COPY=1`、`S3604_DOC_REG_KEPT=1`。
4. 既有测试不翻转：`faceReviewCheck-3298.test.mjs` 的 `R6_CODES_MATCH_BACKEND`（全局 5 值）与 `verify-3298.mjs` 的 registration 5 选项/CSS 均保持绿；`faceReviewCheck-3547.test.mjs` 的 `validateRejectForm` 无 kind 调用语义不变；`#3545` 的 second_doc `other` 文案不变；只新增测试断言。

### D5 文档同步（Core Update，见下表）

见 `## Core Update`；除 `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 两份核心文档外，同步 `docs/cases/id-photos.md` 的 P-04 用例口径（controls/rule）。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 属 `AGENTS.md ## Core Documents`；现有文档把驳回文案固定为全局 5 类身份证口径，本单新增 `kind=second_doc` 的第二证件语义与 2 项弹窗选项，需同步核心文档（`docs/cases/id-photos.md` 为非核心用例文档，一并同步）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`POST /api/admin/face-review/:batchId` 的 `reject_code` 字段行、逻辑段、历史字段段，约 `:6156-6189`） | `reject_code` 五值枚举与 `rejectText` 说明未按 `kind` 区分；通知段只锁定了标题/前缀，原因仍写通用 `rejectText` | 补充 `#3604`：wire 五值枚举不变；`kind=second_doc` 使用第二证件语义（`id_photo_unclear` → `第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片`；`other` 保持「其他（见审核备注）」并保留备注后缀；其余 wire 值兼容映射为第二证件口径，文案不含「身份证」）；`registration`/`identity` 保持现有身份证/人脸口径；`face_capture_batches.reject_reason`、审计快照 `reject_reason`、`GET /api/admin/face-review/history` 的 `reject_reason` 与通知正文同源一致；历史按 `kind` 展示驳回类型标签 | 让后端/前端/运维对第二证件驳回原因有唯一权威，避免再次出现「第二证件通知正文带身份证文案」 |
| `docs/spec/ui/ui.md`（§2.6.2c 驳回操作段约 `:1088`，§2.6.2d 通知表约 `:1141`） | 驳回对话框固定列 5 类身份证口径，未说明 `second_doc` 选项子集/文案；通知表仅写「正文原因按结构化 rejectText」 | 在驳回操作段补充 `#3604`：`kind=second_doc` 驳回弹窗仅提供 2 项（`第二证件照片不清晰或不完整` / `其他（见审核备注）`），不出现身份证专属文案；标准类原因选填/其他必填规则不变；历史列表/详情驳回类型标签按 `kind` 展示；`registration`/`identity` 保持 5 项原口径；通知表第二证件行补充「驳回原因使用第二证件语义（不含身份证文案）」 | 消除文档与 PC 弹窗/第二证件通知文案的不一致 |
| `docs/cases/id-photos.md`（P-04 平台员工审核队列 controls 行 `:185` 与 rule 行 `:193`） | controls 写「驳回类型选择（5 类）」；rule 只写全局 `rejectText` 口径 | controls 追加 `#3604` 说明（`second_doc` 仅 2 类）；rule 追加 `#3604`：`kind=second_doc` 驳回选项仅 `id_photo_unclear`（标签「第二证件照片不清晰或不完整」）与 `other`，顾客可见 `reject_reason`/通知/快照使用第二证件语义（不含「身份证」），wire `reject_code` 五值不变；`registration`/`identity` 原口径不变 | 用例文档同步审核交互与文案期望 |

## 被翻转的既有断言

无。既有测试/证据（`faceReviewCheck-3298.test.mjs`、`faceReviewCheck-3547.test.mjs`、`verify-3298.mjs`、`verify-3547.mjs`、Go registration 测试）都覆盖默认/registration 路径或 `other`，本单保留默认路径与 `other` 文案不变，仅新增断言；`#3545` 计划 D4 的「第二证件驳回原因沿用全局 rejectCodeText」按本单需求更新（非测试断言翻转）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `second_doc` 驳回 `id_photo_unclear`：批次文案/通知/快照/历史同源第二证件语义，无身份证文案；全 5 wire 码兼容映射无身份证文案 | `backend/handlers/face_review.go`、`backend/handlers/face_review_second_doc_3604_test.go` | `bash scripts/verify-3604.sh r1`（`POST /api/admin/face-review/:batchId` → `FaceReviewHandler.Review`，`GET /api/admin/face-review/history`） | `second_doc` pending 批次 + `reject_code=id_photo_unclear`/`reason=证件模糊`；全 5 code 文案循环 | linux（Go handler + 真实测试库） | 批次 `reject_reason` = 第二证件标签+指引；通知标题/正文第二证件语义且无「身份证」「人脸核身」；快照/历史同文案；all5 无身份证；9 token=1 + `S3604_SD_TEST_EXIT=0`，末行 `RESULT: PASS` | `docs/evidence/3604/R1-backend-second-doc-reject.txt` |
| R2 registration/identity 回归 + 编译/既有 face-review 定向测试 | `backend/handlers/face_review.go`、`backend/handlers/face_review_second_doc_3604_test.go` | `bash scripts/verify-3604.sh r2`（`POST /api/admin/face-review/:batchId` + `cd backend && go build ./...`） | `registration` pending + `reject_code=id_photo_unclear` + note；`identity` 默认文案 | linux（Go handler + 真实测试库/编译） | registration 批次/通知/快照文案逐字不变（含身份证标签+指引）；4 token=1；`S3604_GO_BUILD_EXIT=0`、`S3604_REGRESSION_EXIT=0`；末行 `RESULT: PASS` | `docs/evidence/3604/R2-registration-regression.txt` |
| R3 PC 驳回弹窗真实 DOM：second_doc 仅 2 项且无身份证文案、payload 正确；registration 5 项保留；植入负例可判红 | `frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/utils/faceReviewCheck.js`、`scripts/verify-3604.mjs` | `bash scripts/verify-3604.sh r3`（headless Chromium 真实 DOM `render(` `FaceReviewRejectModal` + antd Select 点击/提交） | `second_doc` 弹窗（type=work）/ `registration` 弹窗；下拉展开选择后提交 | PC（Chromium DOM） | second_doc 选项数=2、含「第二证件照片不清晰或不完整」、弹窗无「身份证」、无需 reason 提交 payload `reject_code=id_photo_unclear`；registration 选项数=5 且保留身份证标签；植入负例=1；`S3604_DOM_RENDER_ERRORS=0`；末行 `RESULT: PASS` | `docs/evidence/3604/R3-reject-modal-dom.txt` |
| R4 前端码表/纯函数单测（含前后端码表一致性+负例）+ 既有前端测试 + ESLint/build（非 UI 渲染行；DOM render( 证据由 R3 承担） | `frontend-pc/src/utils/faceReviewCheck.js`、`frontend-pc/src/components/FaceReviewModals.jsx`、`frontend-pc/src/pages/admin/face-review/index.jsx`、`frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs` | `bash scripts/verify-3604.sh r4`（Node 22 `node --test` 4 文件 + 三文件定向 ESLint + `cd frontend-pc && vite build`） | 修后干净工作树；新测试含两条注入负例 | PC（Node 22 + ESLint + Vite build） | 7 个 `S3604_FE_*` token=1；`S3604_FE_NODE_TEST_FILES_PASSED=4`；`S3604_FE_ESLINT_NO_UNDEF=0`；`S3604_FE_PC_BUILD_EXIT=0`；末行 `RESULT: PASS` | `docs/evidence/3604/R4-frontend-code-table.txt` |
| R5 核心文档与用例文档同步第二证件驳回口径（保留 registration 原口径） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3604.sh r5`（静态 grep 锚点） | 修后工作树 | docs（Markdown 静态断言） | 4 个 `S3604_DOC_*` token=1（api/ui/cases 新口径 + registration 保留）；末行 `RESULT: PASS` | `docs/evidence/3604/R5-docs.txt` |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend-handler | Go 定向 handler 测试（真实测试库）+ 通知/快照/历史响应断言 |
| R2 | backend-handler | Go 定向 handler 回归测试 + `go build ./...` |
| R3 | render | headless Chromium 真实 DOM 渲染 `FaceReviewRejectModal` + antd Select 点击/提交 + 植入负例 |
| R4 | static+node-test | `node --test`（含码表一致性/注入负例）+ ESLint no-undef + Vite build |
| R5 | doc-static | 文档锚点静态断言 |

## G0 Golden Acceptance

| 记录 | fixture（精确输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | PG 夹具：用户 `id_photo_front/back/other` 非空、`face_verified=false`、`id_photo_other_type='work'`；`second_doc` pending 批次 + 同用户 `registration` pending；请求 `POST /api/admin/face-review/:batchId` `{action:"reject", reject_code:"id_photo_unclear", reason:"证件模糊"}`；第二个用例对 5 个 wire code 调 `rejectReasonTextForKind("second_doc", code, ...)` | `bash scripts/verify-3604.sh r1` | `docs/evidence/3604/R1-backend-second-doc-reject.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `S3604_SD_REJECT_STATUS=1`、`S3604_SD_BATCH_TEXT_SECOND_DOC=1`、`S3604_SD_NO_ID_CARD_COPY=1`、`S3604_SD_NOTIFY_MATCHES=1`、`S3604_SD_NOTIFY_NO_FACE_COPY=1`、`S3604_SD_SNAPSHOT_MATCHES=1`、`S3604_SD_HISTORY_MATCHES=1`、`S3604_WIRE_CODES_UNCHANGED=1`、`S3604_SD_ALL_CODES_NO_ID_CARD=1`、`S3604_SD_TEST_EXIT=0` | 旧实现不区分 kind：通知/批次/历史文案含「身份证照片不清晰或不完整」→ `S3604_SD_NO_ID_CARD_COPY=0`、`S3604_SD_BATCH_TEXT_SECOND_DOC=0`、`S3604_SD_ALL_CODES_NO_ID_CARD=0`；快照/历史/通知不同文案 → 对应 token=0；registration pending 被改动 → `S3604_SD_REJECT_STATUS=0` | `# build=1.0.<fix短码> # commit=<40位sha> # dirty=false`（`verify_lib_provenance 3604`） |
| G0-R2 | `registration` pending 批次 + `{action:"reject", reject_code:"id_photo_unclear", reason:"证件模糊"}`；`identity` 调 `rejectReasonTextForKind`；另跑既有 face-review 定向测试 | `bash scripts/verify-3604.sh r2` | `docs/evidence/3604/R2-registration-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `S3604_REG_BATCH_TEXT_UNCHANGED=1`、`S3604_REG_NOTIFY_UNCHANGED=1`、`S3604_REG_SNAPSHOT_UNCHANGED=1`、`S3604_IDENTITY_TEXT_UNCHANGED=1`、`S3604_GO_BUILD_EXIT=0`、`S3604_REGRESSION_EXIT=0` | registration 文案被第二证件口径替换 → 对应 REG token=0；编译失败 → `S3604_GO_BUILD_EXIT` 非 0；既有测试失败/零用例 → `S3604_REGRESSION_EXIT` 非 0 | 同上 |
| G0-R3 | `FaceReviewRejectModal` 真实组件：fixture second_doc `{batch_id:'b-3604-sd',kind:'second_doc',id_photo_other_type:'work',id_photos:['/uploads/other.jpg']}` 与 registration `{kind:'registration',id_photos:['/uploads/front.jpg','/uploads/back.jpg']}`；点击 antd Select 展开并选择第二证件标签后提交；植入副本绕过 kind 选项过滤 | `bash scripts/verify-3604.sh r3` | `docs/evidence/3604/R3-reject-modal-dom.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `S3604_DOM_SD_OPTION_COUNT=2`、`S3604_DOM_SD_LABEL_SECOND_DOC=1`、`S3604_DOM_SD_NO_ID_CARD_COPY=1`、`S3604_DOM_SD_SUBMIT_NO_REASON=1`、`S3604_DOM_SD_PAYLOAD=1`、`S3604_DOM_REG_OPTION_COUNT=5`、`S3604_DOM_REG_ID_CARD_LABEL_KEPT=1`、`S3604_DOM_RENDER_ERRORS=0`、`S3604_DOM_NEG_KIND_FILTER_RED=1` | second_doc 仍显示 5 项/含「身份证照片不清晰或不完整」→ `S3604_DOM_SD_OPTION_COUNT` 非 2、`S3604_DOM_SD_NO_ID_CARD_COPY=0`；无法提交/错误 payload → `S3604_DOM_SD_SUBMIT_NO_REASON=0`/`S3604_DOM_SD_PAYLOAD=0`；registration 选项变少 → `S3604_DOM_REG_OPTION_COUNT` 非 5；植入负例未捕获 → `S3604_DOM_NEG_KIND_FILTER_RED=0`；渲染异常 → `S3604_DOM_RENDER_ERRORS` 非 0 | 同上 |
| G0-R4 | 修后工作树（新测试 + 既有 3 个前端测试）；Node 22；ESLint 三文件；Vite build | `bash scripts/verify-3604.sh r4` | `docs/evidence/3604/R4-frontend-code-table.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `S3604_FE_SD_OPTIONS_TWO=1`、`S3604_FE_SD_NO_ID_CARD_LABEL=1`、`S3604_FE_SD_LABELS_MATCH_BACKEND=1`、`S3604_FE_REG_OPTIONS_FIVE=1`、`S3604_FE_REG_COPY_UNCHANGED=1`、`S3604_FE_NEG_KIND_TABLE_RED=1`、`S3604_FE_NEG_LABEL_PARITY_RED=1`、`S3604_FE_NODE_TEST_FILES_PASSED=4`、`S3604_FE_ESLINT_NO_UNDEF=0`、`S3604_FE_PC_BUILD_EXIT=0` | kind 选项表缺失/前后端标签漂移 → 对应 FE token=0；任一既有测试失败/文件数非 4 → `S3604_FE_NODE_TEST_FILES_PASSED` 非 4；ESLint 有 no-undef → token 非 0；build 失败 → `S3604_FE_PC_BUILD_EXIT` 非 0 | 同上 |
| G0-R5 | 修后 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/id-photos.md` | `bash scripts/verify-3604.sh r5` | `docs/evidence/3604/R5-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `S3604_DOC_API_KIND_COPY=1`、`S3604_DOC_UI_KIND_COPY=1`、`S3604_DOC_CASES_KIND_COPY=1`、`S3604_DOC_REG_KEPT=1` | api.md 缺 second_doc 文案/枚举兼容说明 → `S3604_DOC_API_KIND_COPY=0`；ui.md 缺 second_doc 2 项/通知口径 → `S3604_DOC_UI_KIND_COPY=0`；cases 缺同步 → `S3604_DOC_CASES_KIND_COPY=0`；registration 原口径被删 → `S3604_DOC_REG_KEPT=0` | 同上 |

### Assertions

- **headers**：五份产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3604` 生成；`contract-tokens.sh --verify` 断言）。
- **row count**：每份产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；不得出现计划外合同 token；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- **ID set**：R1 `{S3604_SD_REJECT_STATUS, S3604_SD_BATCH_TEXT_SECOND_DOC, S3604_SD_NO_ID_CARD_COPY, S3604_SD_NOTIFY_MATCHES, S3604_SD_NOTIFY_NO_FACE_COPY, S3604_SD_SNAPSHOT_MATCHES, S3604_SD_HISTORY_MATCHES, S3604_WIRE_CODES_UNCHANGED, S3604_SD_ALL_CODES_NO_ID_CARD, S3604_SD_TEST_EXIT}`；R2 `{S3604_REG_BATCH_TEXT_UNCHANGED, S3604_REG_NOTIFY_UNCHANGED, S3604_REG_SNAPSHOT_UNCHANGED, S3604_IDENTITY_TEXT_UNCHANGED, S3604_GO_BUILD_EXIT, S3604_REGRESSION_EXIT}`；R3 `{S3604_DOM_SD_OPTION_COUNT, S3604_DOM_SD_LABEL_SECOND_DOC, S3604_DOM_SD_NO_ID_CARD_COPY, S3604_DOM_SD_SUBMIT_NO_REASON, S3604_DOM_SD_PAYLOAD, S3604_DOM_REG_OPTION_COUNT, S3604_DOM_REG_ID_CARD_LABEL_KEPT, S3604_DOM_RENDER_ERRORS, S3604_DOM_NEG_KIND_FILTER_RED}`；R4 `{S3604_FE_SD_OPTIONS_TWO, S3604_FE_SD_NO_ID_CARD_LABEL, S3604_FE_SD_LABELS_MATCH_BACKEND, S3604_FE_REG_OPTIONS_FIVE, S3604_FE_REG_COPY_UNCHANGED, S3604_FE_NEG_KIND_TABLE_RED, S3604_FE_NEG_LABEL_PARITY_RED, S3604_FE_NODE_TEST_FILES_PASSED, S3604_FE_ESLINT_NO_UNDEF, S3604_FE_PC_BUILD_EXIT}`；R5 `{S3604_DOC_API_KIND_COPY, S3604_DOC_UI_KIND_COPY, S3604_DOC_CASES_KIND_COPY, S3604_DOC_REG_KEPT}`。
- **language**：token 行由 runner `verify_lib_emit` / Go `t.Logf` / node 测试 `VERIFY_TOKEN_FILE` / Chromium harness JSON 输出 `NAME=<整数>`；`RESULT:` 行逐字一致；用户可见文案必须中文且不含「身份证」泄漏到 second_doc 路径。
- **derived values**：R1 second_doc `id_photo_unclear` 文案 = `第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片`；R2 registration 文案 = `身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片`；R3 DOM 选项数 second_doc=2 / registration=5；R4 4 个前端测试文件均 exit 0；R5 4 个文档 token=1。
- **negative**：R1 任一 second_doc 文案含「身份证」「人脸」「实名认证」或通知/快照/历史不一致 → FAIL；R2 registration/identity 文案被改变 → FAIL；R3 second_doc 弹窗出现身份证选项/5 项或 payload 错误或负例未捕获 → FAIL；R4 前后端码表/标签漂移或 ESLint/build/既有测试失败 → FAIL；R5 文档缺新口径或删 registration 原口径 → FAIL。
- **provenance**：全部产物在 fix commit 之后、`dirty=false` 工作树生成（证据本身 `docs/evidence/3604/` 与 `tmp/` 排除）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3604.sh r1` | `docs/evidence/3604/R1-backend-second-doc-reject.txt` | exit 0；`S3604_SD_REJECT_STATUS=1` `S3604_SD_BATCH_TEXT_SECOND_DOC=1` `S3604_SD_NO_ID_CARD_COPY=1` `S3604_SD_NOTIFY_MATCHES=1` `S3604_SD_NOTIFY_NO_FACE_COPY=1` `S3604_SD_SNAPSHOT_MATCHES=1` `S3604_SD_HISTORY_MATCHES=1` `S3604_WIRE_CODES_UNCHANGED=1` `S3604_SD_ALL_CODES_NO_ID_CARD=1` `S3604_SD_TEST_EXIT=0` | 同左 | second_doc 文案仍含「身份证」/快照或历史或通知不同源 → 对应 token=0；wire 枚举被改 → `S3604_WIRE_CODES_UNCHANGED=0`；测试未执行 → `S3604_SD_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3604.sh r2` | `docs/evidence/3604/R2-registration-regression.txt` | exit 0；`S3604_REG_BATCH_TEXT_UNCHANGED=1` `S3604_REG_NOTIFY_UNCHANGED=1` `S3604_REG_SNAPSHOT_UNCHANGED=1` `S3604_IDENTITY_TEXT_UNCHANGED=1` `S3604_GO_BUILD_EXIT=0` `S3604_REGRESSION_EXIT=0` | 同左 | registration/identity 文案被 second_doc 口径覆盖 → 对应 REG/IDENTITY token=0；编译或既有回归失败 → 对应 exit token 非 0 | dev |
| R3 | `bash scripts/verify-3604.sh r3` | `docs/evidence/3604/R3-reject-modal-dom.txt` | exit 0；`S3604_DOM_SD_OPTION_COUNT=2` `S3604_DOM_SD_LABEL_SECOND_DOC=1` `S3604_DOM_SD_NO_ID_CARD_COPY=1` `S3604_DOM_SD_SUBMIT_NO_REASON=1` `S3604_DOM_SD_PAYLOAD=1` `S3604_DOM_REG_OPTION_COUNT=5` `S3604_DOM_REG_ID_CARD_LABEL_KEPT=1` `S3604_DOM_RENDER_ERRORS=0` `S3604_DOM_NEG_KIND_FILTER_RED=1` | 同左 | second_doc 弹窗仍显示 5 项或身份证文案 → `S3604_DOM_SD_OPTION_COUNT` 非 2 / `S3604_DOM_SD_NO_ID_CARD_COPY=0`；提交 payload 不符 → `S3604_DOM_SD_PAYLOAD=0`；registration 选项变少 → `S3604_DOM_REG_OPTION_COUNT` 非 5；植入负例未捕获 → `S3604_DOM_NEG_KIND_FILTER_RED=0`；渲染错误 → `S3604_DOM_RENDER_ERRORS` 非 0 | dev |
| R4 | `bash scripts/verify-3604.sh r4` | `docs/evidence/3604/R4-frontend-code-table.txt` | exit 0；`S3604_FE_SD_OPTIONS_TWO=1` `S3604_FE_SD_NO_ID_CARD_LABEL=1` `S3604_FE_SD_LABELS_MATCH_BACKEND=1` `S3604_FE_REG_OPTIONS_FIVE=1` `S3604_FE_REG_COPY_UNCHANGED=1` `S3604_FE_NEG_KIND_TABLE_RED=1` `S3604_FE_NEG_LABEL_PARITY_RED=1` `S3604_FE_NODE_TEST_FILES_PASSED=4` `S3604_FE_ESLINT_NO_UNDEF=0` `S3604_FE_PC_BUILD_EXIT=0` | 同左 | 前后端码表/标签漂移 → `S3604_FE_SD_LABELS_MATCH_BACKEND=0`/对应负例 token=0；任一测试文件失败 → `S3604_FE_NODE_TEST_FILES_PASSED` 非 4；ESLint no-undef>0 → `S3604_FE_ESLINT_NO_UNDEF` 非 0；build 失败 → `S3604_FE_PC_BUILD_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3604.sh r5` | `docs/evidence/3604/R5-docs.txt` | exit 0；`S3604_DOC_API_KIND_COPY=1` `S3604_DOC_UI_KIND_COPY=1` `S3604_DOC_CASES_KIND_COPY=1` `S3604_DOC_REG_KEPT=1` | 同左 | 任一文档缺 #3604 second_doc 口径 → 对应 token=0；registration 原口径被删 → `S3604_DOC_REG_KEPT=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3604/R1-backend-second-doc-reject.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3604/R2-registration-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3604/R3-reject-modal-dom.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3604/R4-frontend-code-table.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3604/R5-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3604/pre-ready-3604.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| second_doc 驳回通知正文=「原因：身份证照片不清晰或不完整：请重新上传清晰、完整的身份证正反面照片」 | PC 审核队列对 `kind=second_doc` 批次选 `id_photo_unclear` 驳回 | `Review()` 调 `rejectReasonText(req.RejectCode, req.Reason)` 未传 `batch.Kind`；`rejectCodeText` 全局固定身份证口径 | 既有 #3298/#3547 测试只覆盖 registration（缺省 kind）与 `other`；#3545 只断言 second_doc 通知标题/前缀，未断言正文原因禁词 | `second_doc` 全部 5 个 reject_code；`face_capture_batches.reject_reason`、审计快照 `reject_reason`、通知正文三个消费面 | `backend/handlers/face_review.go` 新增 kind-aware `rejectCodeTextForKind`/`secondDocRejectCodeText`/`rejectReasonTextForKind`，Review 传入 `batch.Kind`，三处继续复用同一 `rejectText` | 修复前 R1 的 `S3604_SD_NO_ID_CARD_COPY=0`/`S3604_SD_BATCH_TEXT_SECOND_DOC=0`；修复后全部 token=1 | R1 断言三处同源 + 全 5 wire code 无「身份证」；R2 锁 registration/identity 回归；R5 同步文档 |
| PC 驳回弹窗给 second_doc 展示 5 项身份证选项，员工可选「姓名与身份证不一致/身份证已过期」等无意义类型 | 打开 `FaceReviewRejectModal` 且 record.kind=second_doc | `FaceReviewModals.jsx` 固定 `options={REJECT_CODE_OPTIONS}`；util 码表无 kind 维度 | 既有 DOM 证据（verify-3298.mjs/verify-3547.mjs）只渲染 registration fixture；无 second_doc 弹窗 DOM 断言 | 前端 `REJECT_CODE_OPTIONS` 消费点：驳回弹窗、历史筛选、历史详情标签；后端历史按 kind 展示标签 | `faceReviewCheck.js` 新增 `SECOND_DOC_REJECT_CODE_OPTIONS/LABELS` 与 `rejectCodeOptionsForKind`/`rejectCodeLabel(code,kind)`/kind-aware validation；弹窗按 record.kind 取选项；历史列/详情按 kind 取标签 | 修复前 R3 `S3604_DOM_SD_OPTION_COUNT=5`、`S3604_DOM_SD_NO_ID_CARD_COPY=0`；修复后 2 且无身份证文案；R4 负例证明绕过 kind 过滤会被捕获 | R3 真实 DOM 负例 + R4 前后端码表一致性（解析 Go 标签与前端表逐字比对）+ 注入负例 |
| 审核历史列表/详情中 second_doc 的驳回类型仍显示「身份证照片不清晰或不完整」 | 历史 Tab 行 `reject_code` 或详情弹窗 | `index.jsx` 调 `rejectCodeLabel(v)` 未传 kind | 无历史 UI 按 kind 展示的测试；既有 wiring 只检查调用了 rejectCodeLabel | 历史表格列、历史详情、历史筛选下拉（跨 kind 保持 5 项 wire 值） | `rejectCodeLabel(code, kind)` 支持 kind；index.jsx 传入 `r.kind` / `historyDetail.kind`；筛选保留全局 5 项 | R4 单测断言 `rejectCodeLabel('id_photo_unclear','second_doc')` ≠ 身份证标签且等于第二证件标签；DOM/单元回归通过 | R4 断言 old/new 标签分支；R5 ui.md 记录历史按 kind 显示 |
| 前后端码表漂移：改前端 second_doc 标签而未改后端文案（或反向）导致弹窗选项与通知原因不一致 | 任一侧单独修改标签/指引或码表 | 前端 `REJECT_CODE_OPTIONS` 与后端 `validRejectCode` 仅靠人工同步；原有一致性测试只比 5 个 wire 值 | `faceReviewCheck-3298.test.mjs` 只断言 `validRejectCode` 集合相等，不断言 kind 标签；无后端测试断言 second_doc 文案字面量 | `REJECT_CODE_OPTIONS` / `SECOND_DOC_REJECT_CODE_LABELS` ↔ `validRejectCode` / `secondDocRejectCodeText` | 新增前端测试解析后端 Go 源码 `secondDocRejectCodeText` 标签映射并与 `SECOND_DOC_REJECT_CODE_LABELS` 逐字比对（含注入负例）；后端 R1 断言 exact 文案 | R4 `S3604_FE_SD_LABELS_MATCH_BACKEND=1`；负例改后端标签 → `S3604_FE_NEG_LABEL_PARITY_RED=1`（修复前旧测试不会发现） | R4 码表/标签一致性测试 + 双向注入负例；文档在 api/ui/cases 固化文案表 |
| 修复 second_doc 文案时影响 registration/identity 人脸核身文案（回归） | 修改共享 `rejectCodeText`/`rejectReasonText` 未保留默认分支 | 若直接替换全局文案而非按 kind 分支，会破坏 registration 5 项身份证/人脸口径 | 既有 #3298/#3547 测试断言 registration 文案；若无 kind 分支显式回归验证可能漏检通知/快照 | registration/identity 审核驳回 + 通知 + 快照 + 历史 | 保留旧 `rejectCodeText`/`rejectReasonText` 默认逻辑；新增 `rejectCodeTextForKind` 仅对 second_doc 分流；不改既有文案函数 | R2 断言 registration 批次/通知/快照/identity 文案逐字不变（4 token=1）；若被覆盖则 token=0 | R2 定向回归 + 既有 face-review 测试；R5 文档保留 registration 原口径 |
| 历史与通知正文不一致（批次改了文案但快照/历史仍旧/或反之） | 修改仅作用于通知或仅作用于批次 | 若在多处分别拼装文案会漂移；当前实现用同一 `rejectText` 变量 | 旧测试只断言部分面；token 需同时覆盖批次/通知/快照/历史 | `face_capture_batches.reject_reason`、`audit_logs.details.reject_reason`、`notifications.content`、`GET /api/admin/face-review/history` 的 `reject_reason` | Review 单点生成 `rejectText` 后复用；不新增第二套文案拼装；快照与通知继续取同一变量 | R1 同时断言批次、通知、快照、历史文案一致（S3604_SD_NOTIFY_MATCHES/SNAPSHOT_MATCHES/HISTORY_MATCHES=1） | R1 四消费面同源断言；R5 api.md 记录同源契约 |
| 旧客户端/历史记录 wire 值兼容被破坏（按 kind 拒绝 name_mismatch/id_expired 等） | 新后端对 second_doc 严格拒绝非 2 项 code 或改枚举 | 为隐藏不适用选项而顺手改 `validRejectCode` 或按 kind 拒绝请求 | 既有码表一致性测试只测 5 值；无“second_doc 接收全部 5 wire 值仍成功”断言 | `validRejectCode` / `Review` 校验 / 历史过滤 `?reject_code=` / 旧前端缓存 | 保持 `validRejectCode` 5 值不变；second_doc 后端接受 5 值并映射第二证件文案；仅前端弹窗按 kind 提供 2 项 | R1 `S3604_WIRE_CODES_UNCHANGED=1` + `S3604_SD_ALL_CODES_NO_ID_CARD=1`；R4 全局 `REJECT_CODE_VALUES` 仍 5 且 parity 保持 | D2 决策锁定 + R1 全 5 码测试 + R4 既有 parity 测试保留 |
| 历史数据被误改/迁移或移动端被重复加工 | 为消除旧记录身份证文案而回填 DB 或改移动端 | 误以为需历史清洗；实际仅新审核写入与前端标签展示 | 本单不涉及 DB 迁移；无移动端改动 | 历史 `second_doc` 旧 `reject_reason`、`EditProfile`/通知展示 | 不重写 DB；前端仅按 kind 展示标签（历史原因原串仍由后端返回）；移动端直接展示后端内容 | 无 DB 变更（Files 无 migration）；R1 只验证新写入；既有 `second_doc-resubmit-3518` 等移动端测试不受影响 | D4/D6 锁定 + Out of Scope 显式列出历史回填范围 |
| 证据/测试只测静态字符串而漏真实 DOM 渲染与点击路径 | 仅用 grep/源码断言验证弹窗选项与提交 | 缺少真实 antd Select 渲染/点击证据（#3298 原有经验） | 旧 runner 的 DOM 夹具只覆盖 registration；新 util 单测无法证明组件真的用 `rejectCodeOptionsForKind` | `FaceReviewRejectModal` 的 antd Select、按钮禁用态、payload 构造 | 新增 `scripts/verify-3604.mjs` headless Chromium 渲染真实组件并点击/提交；植入副本负例证明判据可假 | R3 修复前 second_doc 选项=5/含身份证 → DOM token 红；修复后 option_count=2、payload 正确、plant 负例被捕获 | R3 真实 DOM + 植入负例；R4 ESLint/build 兜底 |
| R1/R2 证据脚本误跑全量或零用例假绿 | verify-3604.sh 选择器写错/缺测试库/未 guard | 契约要求定向测试；go test 无 `-run` 或零用例会掩盖问题 | 旧脚本靠 `go-test-guard.sh`；新脚本若不接 guard 会假绿 | `scripts/verify-3604.sh` r1/r2 的 go test 命令与 guard | r1/r2 只用 `-run '^Test...'` 定向测试 + `scripts/go-test-guard.sh` 零用例判红 + `heavy-run.sh` 单命令锁；不跑全量 `go test ./...` | 若选择器不匹配 → guard 判红；若测试失败 → token=0/exit 非 0 | 契约 R1/R2 token 与 exit token；verify_lib_finish 对账 |

## Files（变更文件清单）

实现：

- `backend/handlers/face_review.go`
- `frontend-pc/src/utils/faceReviewCheck.js`
- `frontend-pc/src/components/FaceReviewModals.jsx`
- `frontend-pc/src/pages/admin/face-review/index.jsx`

测试与证据脚本：

- `backend/handlers/face_review_second_doc_3604_test.go`
- `frontend-pc/tests/faceReviewSecondDoc-3604.test.mjs`
- `scripts/verify-3604.sh`
- `scripts/verify-3604.mjs`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

计划/证据产物：

- `docs/evidence/3604/plan.md`
- `docs/evidence/3604/R1-backend-second-doc-reject.txt`
- `docs/evidence/3604/R2-registration-regression.txt`
- `docs/evidence/3604/R3-reject-modal-dom.txt`
- `docs/evidence/3604/R4-frontend-code-table.txt`
- `docs/evidence/3604/R5-docs.txt`
- `docs/evidence/3604/evidence.json`
- `docs/evidence/3604/pre-ready-3604.json`

### Workload

- Size: S
- Basis: 后端 1 文件文案分支 + 前端 3 文件（util/弹窗/历史展示）+ 2 个测试文件 + 2 个证据脚本 + 3 份文档；5 条 Evidence Contract 行；无 migration/API 结构/新依赖；单语言/双端小幅修复
- Confidence: high

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置（本轮只读核对） | 说明 |
|---|---|---|
| 驳回文案单源 | `backend/handlers/face_review.go:501,734-759` | `rejectReasonText` 生成 `rejectText`，同时写批次/快照/通知；所有 kind 共用 |
| second_doc 通知分支 | `backend/handlers/face_review.go:686-698` | #3545 已按 kind 切换标题/正文前缀；正文原因仍为 `rejectText` |
| wire 枚举与校验 | `backend/handlers/face_review.go:725-731,442-452`；`docs/spec/api/api.md:6156-6168` | 5 值 `validRejectCode`、仅 `other` 必填 reason、校验顺序不可变 |
| 前端码表 | `frontend-pc/src/utils/faceReviewCheck.js:14-51,151-166`；`frontend-pc/tests/faceReviewCheck-3298.test.mjs:162-183` | `REJECT_CODE_OPTIONS` 5 项；与后端 `validRejectCode` 逐字一致；无 kind 维度 |
| PC 驳回弹窗 | `frontend-pc/src/components/FaceReviewModals.jsx:332-405` | 固定 `options={REJECT_CODE_OPTIONS}`、`validateRejectForm({rejectCode, reason})` |
| PC 历史展示 | `frontend-pc/src/pages/admin/face-review/index.jsx:310-315,404,480` | 驳回类型列/详情无 kind；筛选全局 5 项 |
| 历史与移动端展示 | `backend/handlers/face_review.go:920-947`；`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx:465-467,111`；`docs/spec/api/api.md:888` | 历史 `reject_reason` 来自批次；移动端直接显示；通知直接显示正文 |
| 测试夹具契约 | `scripts/check-test-fixtures.sh`；`backend/handlers/testfixtures/db.go` | 新 Go 测试必须 `testfixtures.SetupTestDB(t)`，禁止裸连接/局部 DDL/TRUNCATE |
| 真实 DOM 模式先例 | `scripts/verify-3298.mjs`、`scripts/verify-3547.mjs`、`scripts/verify-3547.sh` | esbuild + headless Chromium 渲染真实组件；Chromium 缺失 exit 2 |

### 差异核对与损坏输入拒绝

- 实现前 `git fetch origin --prune`，基于最新 `origin/develop`；若发现 `face_review.go` / `faceReviewCheck.js` 已有等价的 kind-aware 文案实现或他人改动冲突 → 停止并写 `root_cause: plan_stale` 走 escalation，不覆盖。
- `reject_code` 必须保持 5 个既有 wire 值；`kind=second_doc` 不因 wire 值被拒绝（兼容旧客户端/历史值）。任何把 wire 枚举删除/新增、或改变 `other` 必填规则、或改变 `ntype=id_verify`/`ref_id`/`ref_type` 的实现 → 判红。
- 用户可见文案：`second_doc` 路径不得出现「身份证」「人脸核身」「实名认证」子串；registration/identity 路径必须逐字保留现有标签/指引与通知标题/正文。
- 历史已有数据不重写（无 migration/回填）；只影响新审核写入与前端按 kind 展示的标签。
- 证据命令任一失败、token 缺失/取值不符、provenance 缺失 → `RESULT: FAIL`；Go 测试零用例（未真执行）→ 判红（`scripts/go-test-guard.sh`）；Chromium 缺失/基础设施错误 exit 2，不得伪装 PASS。

### 工具预检（盲区与手工步骤）

- 实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3604/plan.md --lint-plan` 与 `--checklist`（`/work` 在生成 plan.md 后执行；analyze 只验证本计划文本 lint）。
- `scripts/verify-3604.sh` 只跑定向 Go handler 测试 + `go build ./...` + 定向 Node 测试/ESLint/Vite build，不跑全量 `go test ./...`、`build:weapp` 或预生产验证（全量回归由批次 gate 承担）。
- 重命令（`go test`/`go build`/`node --test`/`vite build`/`eslint`）经 `~/.config/opencode/scripts/heavy-run.sh --scope host`（host 锁只覆盖单条命令），不包整批；测试库需 `POSTGRES_*` 既有默认值（缺库视为基础设施错误）。
- 盲区：esbuild/Chromium 只验证 PC 组件 DOM，不验证真机;  `node --test` 解析 Go 源码标签映射是静态字符串解析，不执行 Go 函数；因此 R1 的 Go 运行期断言直接覆盖实际 `rejectReasonTextForKind`，R4 的一致性测试负责两侧字面量同步；R3 只断言当前 PC 弹窗 DOM，不覆盖旧缓存页面；`api-endpoint-check.sh` 已核对 `POST /api/admin/face-review/:batchId`、`GET /api/admin/face-review/history` 存在。
- 检查模块执行：selector 输出 `light-heavy`/`verification-matrix`/`plan-completeness`/`frontend-diag`/`enum-validation`，已读取；未选中模块逐条 `SKIP:CHECK_NOT_SELECTED`（见头部）；无 `WARN:CHECK_UNKNOWN_TAG` 静默忽略。
- light/heavy 说明：本轮 `/analyze` 未执行 go test/build/npm/make/pre-ready 或创建 worktree；R1–R5 由 `/work` 在 heavy 结点生成。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 语义权威（target_semantics）：`second_doc` 驳回文案/弹窗使用第二证件语义；`registration`/`identity`/历史空 kind 保持现有身份证/人脸口径；`#3545` D4 对 second_doc 驳回原因的旧口径由本单取代 | Architect | 已锁定：R1 断言 second_doc 全 wire 码无「身份证」且 exact 文案；R2 断言 registration/identity 逐字不变；R5 文档同步 | 需改文案字面量 → 回 Architect 更新本计划及两侧码表，Developer 不得自行改字 |
| D2 | wire 枚举兼容：`reject_code` 5 值集合、`validRejectCode`、`other` reason 必填、校验顺序、`reject_reason`/快照/通知 `ntype=id_verify` 全部不变；后端正对 second_doc 接受全 5 wire 值并映射为第二证件口径 | Architect | 已锁定：R1 `S3604_WIRE_CODES_UNCHANGED=1`、全 5 码 no ID card；R2 既有回归；R4 全局 `REJECT_CODE_VALUES` 仍 5 且与后端同集 | 若改为按 kind 拒绝 wire 值或改枚举 → 回 Architect（会破坏旧客户端兼容），不得静默变更 |
| D3 | 弹窗选项集：`kind=second_doc` 仅提供 `id_photo_unclear`（标签「第二证件照片不清晰或不完整」）+ `other`（「其他（见审核备注）」）2 项；registration/identity 保留 5 项；历史筛选保留全局 5 项、历史行/详情按 record.kind 显示标签 | Architect | 已锁定：R3 DOM `S3604_DOM_SD_OPTION_COUNT=2` / `S3604_DOM_REG_OPTION_COUNT=5`；R4 util 测试与 parity 测试 | 若需在 second_doc 展示其它选项/改名 → 回 Architect 更新计划与两侧码表 |
| D4 | 历史数据不重写、无 migration/回填；只影响新审核写入与前端按 kind 显示的标签；旧 `second_doc` 已存 `reject_reason`（历史身份证文案）保持原样，不在本单改库 | Architect | 已锁定：无 DDL/迁移变更，R1 仅验证新写入同源；Out of Scope 列出历史回填 | 需要清洗历史数据 → 另立 Issue/运维授权，不在本单执行 DB 写 |
| D5 | 核心文档同步 `[Core Update Required]`：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`（并同步 `docs/cases/id-photos.md`）；`## Core Update` 逐文档列现状/修改/原因 | Architect | 已锁定：R5 四个文档 token=1；不改现有 registration 口径 | 若文档无法与计划一致 → 回 Architect 先修订文档段再实现 |
| D6 | 前端不修改移动端代码：通知/编辑资料直接展示后端写入内容，后端同源修复即可覆盖；若需要新增移动端文案加工另立 Issue | Architect | 已锁定：R1 验证后端同源；移动端现有 `second_doc-resubmit-3518` 等测试保持不涉及本单改动 | 若发现移动端硬编码身份证文案 → 回 Architect 评估是否扩面 |
| D7 | `WARN:CHECK_UNKNOWN_TAG status:todo`、`size:S` 登记为流程/规模标签（非任务特征标签）；`bug` 标签已触发 Bug Reflection Matrix；selector cap 丢弃模块以内联最小步骤登记 | Architect | selector 对非索引标签告警，不静默忽略；本计划已登记 | 不阻塞实现；审计按本计划 Decision Lock 核对 |
| D8 | 不新增/修改 API 路由与请求响应字段，不做全量 pre-ready/部署；证据只跑定向 Go handler + go build + 前端单测/ESLint/Vite build + 真实 DOM | Architect | 端点存在性已核对；R1–R5 命令均在 5 分钟内可执行的定向检查 | 若需路由/契约变更 → 另立 Issue，不在本单扩展 |

## Out of Scope

- 不改 `reject_code` 五值 wire 枚举、`validRejectCode`、`other` reason 必填规则、校验顺序或 `POST /api/admin/face-review/:batchId` 请求/响应结构。
- 不改 `kind=registration` / `kind=identity` / 历史空 `kind` 的驳回标签、指引、通知文案与快照内容。
- 不重写/回填历史 `face_capture_batches.reject_reason` 或历史审计快照；不执行数据库迁移/运维写操作。
- 不改 `id_verify_status` 五态派生、`face_verified` 判定、`second_doc` 审核状态流转、`ntype=id_verify`/通知模型或迁移。
- 不改移动端页面/本机微信真机行为；不改历史筛选下拉的全局 5 项 wire 口径（仅历史行/详情按 kind 显示标签）。
- 不处理 #3596 测试计划中的其它条目（#3545/#3531/#3491/#3518/#3517/#3166/#3161）或预生产发布。

## Dependencies

无


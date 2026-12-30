## Accepted Plan (Rev 1)

Issue: #3828 — [UX][Notification] 第二证件审核通过通知按具体证件类型展示（如「您的学生证认证已通过」），不要写「第二证件」
Checks-Index: v1

Tags: enhancement, status:todo, size:S, code:go

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,size:S" --files "backend/handlers/face_review.go,backend/handlers/face_review_notify_3545_test.go,backend/handlers/face_review_second_doc_3604_test.go,backend/handlers/face_review_second_doc_type_3828_test.go,scripts/verify-3828.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md" --list`
>   → 选中 `light-heavy` / `verification-matrix` / `plan-completeness`（必选 baseline）+ `enum-validation` / `core-doc-check`。
> - `WARN:CHECK_UNKNOWN_TAG enhancement`、`size:S`：GitHub 流程/类型/规模标签不在 `prompts/checks/index.tsv`，已显式登记（Decision Lock D7），不静默忽略。
> - `WARN:CHECK_CAP` 丢弃的模块未读取，按内联最小步骤登记：`SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`## Core Update` 逐文档列现状/修改/原因）、`SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/表/迁移/DDL 变更，只改通知与驳回文案生成）、`SKIP:CHECK_NOT_SELECTED design-doc-coverage`（内联：不新增页面/交互，只改通知文案；`docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 注册表同步）、`SKIP:CHECK_NOT_SELECTED frontend-diag`（内联：无前端代码改动，通知/历史/编辑资料直接展示后端写入文本）、`SKIP:CHECK_NOT_SELECTED contract-check`（内联：不改请求/响应字段、端点、表结构；通知 `ntype=id_verify`、`ref_id=user_id`、`ref_type=user` 不变，仅按 `users.id_photo_other_type` 生成中文类型名）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：无前端 UI/控件改动）、`SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：无前端构建/渲染变更）、`SKIP:CHECK_NOT_SELECTED api-path-check`（内联：不新增/修改 API 路径；仅消费既有 `POST /api/admin/face-review/:batchId`）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不改任何错误分支，通知仍在事务提交后既有 `Notify` 路径）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无迁移）、`SKIP:CHECK_NOT_SELECTED reachability`（内联：生产入口 `POST /api/admin/face-review/:batchId` → `FaceReviewHandler.Review`；`targetUser` 已 `Select` 读取 `id_photo_other_type`（`backend/handlers/face_review.go:467-469`），通知块与 `rejectText` 生成点均可直接使用该字段；`second_doc` 批次经 `batch.Kind == "second_doc"` 分支）、`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：R1 新 Go handler 测试覆盖 4 类型 + 历史空/未知回退与负例；R2 既有测试翻转+回归+编译；R3 文档锚点）。
> - **light 边界**：本轮 `/analyze` 仅只读 `gh` / `git show|log|diff|grep` / `sed` / selector；未执行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree、未写业务代码。

## 现状核对（只读，baseline `origin/develop` @ `0e2e160b8`）

| # | 事实 | 位置（可复现） |
|---|------|----------------|
| 1 | `second_doc` 审批通过通知硬编码泛称：标题 `第二证件审核已通过`，正文 `您的第二证件已审核通过` | `backend/handlers/face_review.go:695-696` |
| 2 | `second_doc` 驳回通知硬编码泛称：标题 `第二证件审核未通过，请重新提交`，正文 `您的第二证件审核未通过，请重新提交。原因：` + `rejectText` | `backend/handlers/face_review.go:698-699` |
| 3 | `second_doc` 驳回原因生成 `rejectReasonTextForKind(batch.Kind, ...)` → `secondDocRejectCodeText(code)` 也硬编码「第二证件」（如 `第二证件照片不清晰或不完整`），通知正文因此也带泛称 | `backend/handlers/face_review.go:502,763-791` |
| 4 | `Review()` 已在事务前 `Select ... id_photo_other_type ...` 到 `targetUser`，通知与 `rejectText` 生成点都可读到用户所选类型；无类型为 `nil`/空串 | `backend/handlers/face_review.go:467-469`；`models.User.IdPhotoOtherType` `backend/models/models.go:41` |
| 5 | 后端目前没有第二证件类型中文标签映射；合法枚举为 `student | teacher | work | other` | `backend/handlers/face_review.go:59-66` |
| 6 | 前端已有同一套标签：移动端 `student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他`；PC 同表 | `frontend-mobile/src/utils/secondDocType.js:9-14`；`frontend-pc/src/utils/faceReviewCheck.js:53-58` |
| 7 | 前端消息页直接展示后端写入的 `notification.title` / `content`，无需前端改动 | `frontend-mobile/src/pages/Messages.jsx`（通知列表渲染） |
| 8 | 既有测试断言旧泛称文案：`face_review_notify_3545_test.go`（approve/reject）；`face_review_second_doc_3604_test.go`（驳回文案/通知/快照/历史 + AllWireCodes） | `backend/handlers/face_review_notify_3545_test.go:98-99,139-140,169-172`；`backend/handlers/face_review_second_doc_3604_test.go:147-148,218-232` |
| 9 | 核心文档 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 仍把 second_doc 通知/驳回文案锁定为「第二证件」泛称；用例 `docs/cases/id-photos.md` 同口径 | `docs/spec/api/api.md:6407`；`docs/spec/ui/ui.md:1181`；`docs/cases/id-photos.md:193` |
| 10 | `registration` / `identity` / 历史空 kind 通知与驳回文案已有独立断言，本单必须逐字保留 | `backend/handlers/face_review_notify_3545_test.go:169-230`；`backend/handlers/face_review_second_doc_3604_test.go:267-303` |

## 变更设计（实现前锁定）

### D1 后端类型标签单一来源（`backend/handlers/face_review.go`）

新增唯一后端标签函数（通知、驳回原因、后续调用点全部复用，不在调用点重复映射）：

```go
// #3828: 第二证件类型中文标签唯一来源（与前端 SECOND_DOC_LABELS 对齐）。
// known enum → 中文；空值/未知历史值 → 泛称回退，绝不输出内部英文码。
func secondDocTypeLabel(raw string) string {
    switch strings.TrimSpace(raw) {
    case "student": return "学生证"
    case "teacher": return "教职工证"
    case "work":    return "工作证"
    case "other":   return "其他证件"
    default:        return "第二证件"
    }
}
```

- 映射值：`student→学生证`、`teacher→教职工证`、`work→工作证` 与前端 `SECOND_DOC_LABELS` 逐字一致；`other` 在通知句子中使用 `其他证件`（前端选择器仍显示 `其他`，由 Decision Lock D1 锁定，`docs/spec/api/api.md` 记录）；
- 未知值（如 `bogus`）、空串、`nil`、仅空白 → `第二证件`（明确回退；不得把 `bogus` 等内部英文码写入通知）；
- 不修改 `validSecondDocType` 枚举与任何校验规则。

### D2 通知文案按类型生成（`backend/handlers/face_review.go:690-705`）

`Review()` 在通知块前计算 `docLabel := secondDocTypeLabel(trimmedDeref(targetUser.IdPhotoOtherType))`；`batch.Kind == "second_doc"` 分支改为：

| action | title | content |
|---|---|---|
| approve | `您的{docLabel}认证已通过` | `您的{docLabel}已审核通过` |
| reject | `您的{docLabel}审核未通过，请重新提交` | `您的{docLabel}审核未通过，请重新提交。原因：` + `rejectText` |

示例：`student` approve → 标题 `您的学生证认证已通过` / 正文 `您的学生证已审核通过`；`teacher` reject → 标题 `您的教职工证审核未通过，请重新提交` / 正文 `您的教职工证审核未通过，请重新提交。原因：…`。回退（空/未知类型）→ `您的第二证件认证已通过` / `您的第二证件已审核通过`；`您的第二证件审核未通过，请重新提交`。

- `ntype=id_verify`、`refID=targetUser.ID`、`refType="user"`、`tx.Commit()` 后发送的时机均不变；
- `registration` / `identity` / 历史空 kind 分支文案逐字不变（`实名认证已通过` / `实名认证未通过，请重新采集` 及正文）；
- 不新增通知类型、不改通知模型、无需数据迁移。

### D3 驳回原因按类型生成（`backend/handlers/face_review.go:761-791`）

让驳回原因与通知正文同源带具体类型（避免通知正文仍出现「第二证件」泛称）：

1. `secondDocRejectCodeText(label, code string) (string, string)` 改为接收已解析标签（`label`），生成：
   - `name_mismatch` → `{label}信息与提交信息不一致` / `请核对并重新上传本人{label}照片`
   - `id_photo_unclear` → `{label}照片不清晰或不完整` / `请重新上传清晰、完整的{label}照片`
   - `selfie_mismatch` → `{label}照片与提交信息不符` / `请重新上传清晰、完整的{label}照片`
   - `id_expired` → `{label}已过期` / `请更新有效{label}后重新上传证件照`
   - `other` → 保持 `其他（见审核备注）` / `请按审核备注补充材料后重新提交`（不拼 `label`，与既有测试一致）
2. `rejectCodeTextForKind(kind, docType, code string) (string, string)`：`kind == faceCaptureKindSecondDoc` → `secondDocRejectCodeText(secondDocTypeLabel(docType), code)`；其余 kind → 既有 `rejectCodeText(code)` 逐字不变。
3. `rejectReasonTextForKind(kind, docType, code, note string) string`：规则不变（`<标签>：<指引>`；仅 `code=="other"` 且 note 非空追加 `（审核备注：<trim(note)>）`）。
4. `Review()` 调用改为 `rejectReasonTextForKind(batch.Kind, trimmedDeref(targetUser.IdPhotoOtherType), req.RejectCode, req.Reason)`；`face_capture_batches.reject_reason`、审计快照 `reject_reason`、通知正文、审核历史继续复用同一 `rejectText` 变量，四处同源。
5. `rejectReasonText(code, note)` / `rejectCodeText(code)` 保持不变供 registration/identity 默认路径使用；wire `reject_code` 五值与校验顺序不变。

### D4 测试更新与新增

1. **更新 `backend/handlers/face_review_notify_3545_test.go`**（翻转旧断言，fixture 带类型）：
   - `seedFaceReviewNotify3545User` 增补参数或测试内设置 `IdPhotoOtherType`：`SecondDoc_Reject` 用 `student`，`SecondDoc_Approve` 用 `teacher`；
   - `TestFaceReviewNotify3545_SecondDoc_Approve`（teacher）：标题 `您的教职工证认证已通过`、正文 `您的教职工证已审核通过`；断言不含「第二证件」「人脸核身」「实名认证已通过」；
   - `TestFaceReviewNotify3545_SecondDoc_Reject`（student，`reject_code=other`）：标题 `您的学生证审核未通过，请重新提交`、正文 `您的学生证审核未通过，请重新提交。原因：` + `*batch.RejectReason`；断言不含「第二证件」「实名认证未通过」；
   - registration approve/reject 断言逐字保持，不翻转；
   - 现有 `N3545_*` token 名称保留并按新断言输出 `=1`。
2. **更新 `backend/handlers/face_review_second_doc_3604_test.go`**（fixture 已设 `id_photo_other_type='work'`）：
   - `RejectSemantics`：`wantText` 改为 `工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`；通知 `wantTitle` = `您的工作证审核未通过，请重新提交`、`wantContent` = `您的工作证审核未通过，请重新提交。原因：` + `wantText`；批次/快照/历史断言同步 `wantText`；`noIDCardCopy` 保留且新增 `NotContains("第二证件")`；
   - `AllWireCodes`：调用改为 `rejectReasonTextForKind("second_doc", "work", code, "内部备注")`；5 个 wire 码结果必须含 `工作证`（`other` 含 `其他`）且不含「身份证」「人脸」「实名认证」；exact unclear = 工作证标签+指引，exact other 不变；
   - `RegistrationRegression`：`rejectReasonTextForKind("identity", "", "id_photo_unclear", "")` 与 registration 批次/通知/快照文案逐字不变；
   - 现有 `S3604_*` token 名称保留并输出 `=1`。
3. **新增 `backend/handlers/face_review_second_doc_type_3828_test.go`**（`testfixtures.SetupTestDB(t)`，复用同包 `faceReviewRouter`/`postReview`，无裸连接/DDL/TRUNCATE）：
   - `TestFaceReviewSecondDocType3828_LabelTable`：`secondDocTypeLabel` 表驱动——`student/teacher/work/other/""/"bogus"/"  student  "`；输出 token `T3828_LABEL_STUDENT=1`、`T3828_LABEL_TEACHER=1`、`T3828_LABEL_WORK=1`、`T3828_LABEL_OTHER=1`、`T3828_LABEL_FALLBACK_EMPTY=1`、`T3828_LABEL_FALLBACK_UNKNOWN=1`、`T3828_LABEL_TRIM=1`；
   - `TestFaceReviewSecondDocType3828_NotifyMatrix`：对 `student` approve、`teacher` approve、`work` reject（`id_photo_unclear`）、`other` approve、历史空类型 approve、未知值 `bogus` reject 六个夹具走真实 `POST /api/admin/face-review/:batchId`，断言：
     - 各类型标题/正文精确匹配 D2/D3 表；`work` reject 的批次/通知原因 = `工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`；
     - 已知类型通知不含「第二证件」；全部通知不含「人脸核身」「实名认证」；未知值通知不含 `bogus`、使用回退 `第二证件`；
     - 输出 `T3828_NOTIFY_STUDENT=1`、`T3828_NOTIFY_TEACHER=1`、`T3828_NOTIFY_WORK_REJECT=1`、`T3828_NOTIFY_OTHER=1`、`T3828_NOTIFY_FALLBACK_EMPTY=1`、`T3828_NOTIFY_FALLBACK_UNKNOWN=1`、`T3828_NO_GENERIC_FOR_KNOWN=1`、`T3828_NO_INTERNAL_CODE=1`、`T3828_NO_FACE_COPY=1`；
   - 负例可判定：任一已知类型仍输出「第二证件」→ `T3828_NO_GENERIC_FOR_KNOWN≠1`；未知值原样输出 `bogus` → `T3828_NO_INTERNAL_CODE≠1`；文案含人脸/实名 → `T3828_NO_FACE_COPY≠1`（旧实现下 `student` 通知为 `第二证件审核已通过` → `T3828_NOTIFY_STUDENT≠1`、`T3828_NO_GENERIC_FOR_KNOWN≠1`）。

### D5 证据 runner `scripts/verify-3828.sh`

沿用 `scripts/verify-3545.sh` / `scripts/verify-3604.sh` 形态：`set -uo pipefail`、`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3828`、尾行 `verify_lib_finish 3828`、`export FIX_REF="${FIX_REF:-HEAD}"`；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条包裹；Go 定向测试经 `scripts/go-test-guard.sh` 零用例判红；不跑全量 `go test ./...`。

- `r1`：`cd backend && go test ./handlers -v -count=1 -run '^TestFaceReviewSecondDocType3828_'` → 写入 `docs/evidence/3828/R1-notification-type-matrix.txt`，搬运上面 9 个 `T3828_NOTIFY_*/NO_*` + 7 个 `T3828_LABEL_*`，并输出 `T3828_R1_TEST_EXIT=0`；
- `r2`：`cd backend && go build ./...` + `cd backend && go test ./handlers -v -count=1 -run '^TestFaceReview(Notify3545_|SecondDoc3604_)'` → 写入 `docs/evidence/3828/R2-regression-build.txt`，断言输出含 `--- PASS: TestFaceReviewNotify3545_Registration_Approve` / `Registration_Reject` / `SecondDoc_Approve` / `SecondDoc_Reject` / `TestFaceReviewSecondDoc3604_RejectSemantics` / `AllWireCodes` / `RegistrationRegression`，并搬运 `N3545_REG_APPROVE_TITLE=1`、`N3545_REG_APPROVE_CONTENT=1`、`N3545_REG_REJECT_TITLE=1`、`N3545_REG_REJECT_CONTENT=1`、`S3604_REG_BATCH_TEXT_UNCHANGED=1`、`S3604_REG_NOTIFY_UNCHANGED=1`、`S3604_IDENTITY_TEXT_UNCHANGED=1`；输出 `T3828_R2_GO_BUILD_EXIT=0`、`T3828_R2_TEST_EXIT=0`、`T3828_R2_FLIPPED_PASS=1`、`T3828_R2_REG_UNCHANGED=1`；
- `r3`：静态锚点检查三份文档 → 写入 `docs/evidence/3828/R3-docs.txt`，输出 `T3828_DOC_API_TYPED_NOTIFY=1`、`T3828_DOC_API_TYPED_REJECT=1`、`T3828_DOC_UI_TYPED_NOTIFY=1`、`T3828_DOC_CASES_TYPED_NOTIFY=1`、`T3828_DOC_FALLBACK=1`。

### D6 文档同步（核心文档 + 用例）

见 `## Core Update`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 属 `AGENTS.md ## Core Documents`；现有文档把 `second_doc` 审核通过/驳回通知与驳回原因锁定为「第二证件」泛称，与本单按 `users.id_photo_other_type` 展示具体证件类型的新口径冲突，需同步。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`POST /api/admin/face-review/:batchId` 审核结果通知段，约 `:6407`；驳回原因段约 `:6156-6189` 引用 `second_doc` 语义） | 通知段写死 approve `第二证件审核已通过`/正文 `您的第二证件已审核通过`，reject `第二证件审核未通过，请重新提交`；驳回原因段写死「第二证件照片不清晰或不完整…」 | 改写 **#3828** 口径：`second_doc` 通知与驳回原因按 `users.id_photo_other_type` 生成具体类型名（`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`）；approve 标题 `您的<类型>认证已通过`/正文 `您的<类型>已审核通过`；reject 标题 `您的<类型>审核未通过，请重新提交`/正文 `您的<类型>审核未通过，请重新提交。原因：<rejectText>`；驳回原因 `secondDocRejectCodeText` 使用同一类型名（`<类型>照片不清晰或不完整：请重新上传清晰、完整的<类型>照片` 等，`other` 保持「其他（见审核备注）」）；历史空/未知类型回退 `第二证件` 且不输出内部英文码；`registration`/`identity` 文案逐字不变；`ntype=id_verify` 不变 | 让后端/前端/运维对第二证件通知与驳回原因有唯一权威，避免泛称「第二证件」 |
| `docs/spec/ui/ui.md`（§2.6.2d 通知表，约 `:1181`） | 通知表第二证件行写死「第二证件审核已通过」/「第二证件审核未通过，请重新提交」，驳回原因示例为「第二证件照片不清晰或不完整…」 | 改为按用户所选类型显示（`您的学生证认证已通过`、`您的教职工证审核未通过，请重新提交` 等；类型映射同 api.md；历史空/未知类型回退「第二证件」；驳回原因使用同一类型名，`other` 保持「其他（见审核备注）」）；保留不改变 `id_verify_status` 五态、不声称人脸核身/实名认证结果 | 消除文档与第二证件通知文案的不一致 |
| `docs/cases/id-photos.md`（审核队列 rule 行约 `:193` / P-04） | rule 行写 second_doc 顾客可见 `reject_reason`/通知为「第二证件语义」 | 追加 **#3828**：通知与 `reject_reason` 使用用户所选类型名（学生证/教职工证/工作证/其他证件），不再使用「第二证件」泛称；历史空/未知类型回退「第二证件」且不显示英文码；`registration`/`identity` 原口径不变 | 用例文档同步审核结果通知期望，防止复测遗漏 |

## 被翻转的既有断言

| 文件:行 | 旧期望 | 新期望（#3828） | 理由 |
|---|---|---|---|
| `backend/handlers/face_review_notify_3545_test.go:139-140` `SecondDoc_Approve` | 标题 `第二证件审核已通过`、正文 `您的第二证件已审核通过`（fixture 无类型） | fixture `IdPhotoOtherType=teacher`；标题 `您的教职工证认证已通过`、正文 `您的教职工证已审核通过`；不含「第二证件」 | Issue #3828 要求按具体类型展示 |
| `backend/handlers/face_review_notify_3545_test.go:98-99` `SecondDoc_Reject` | 标题 `第二证件审核未通过，请重新提交`、正文 `您的第二证件审核未通过…` | fixture `IdPhotoOtherType=student`；标题 `您的学生证审核未通过，请重新提交`、正文 `您的学生证审核未通过，请重新提交。原因：…` | 同上（驳回通知同步具体类型） |
| `backend/handlers/face_review_second_doc_3604_test.go:147-148,117` `RejectSemantics` | 批次/通知/快照/历史 `第二证件照片不清晰或不完整：请重新上传清晰、完整的第二证件照片`；标题 `第二证件审核未通过，请重新提交` | fixture 已有 `work`；`工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`；标题 `您的工作证审核未通过，请重新提交`、正文同类型名 + 原因 | 同上；驳回原因与通知同源带类型 |
| `backend/handlers/face_review_second_doc_3604_test.go:218-232` `AllWireCodes` | `rejectReasonTextForKind("second_doc", code, ...)` 含「第二证件」 | 调用带 `work`；结果含 `工作证`（`other` 含 `其他`）且不含「身份证」「人脸」「实名认证」 | 函数签名扩展为类型感知 |
| `docs/spec/api/api.md:6407`、`docs/spec/ui/ui.md:1181`、`docs/cases/id-photos.md:193` | 文档写死「第二证件」泛称通知 | 按类型名口径（见 Core Update） | 文档与实现/验收一致 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 第二证件类型标签与通知矩阵：4 类型 approve/reject + 历史空/未知回退，通知/驳回原因按具体类型且不泄漏内部英文码 | `backend/handlers/face_review.go`、`backend/handlers/face_review_second_doc_type_3828_test.go` | `bash scripts/verify-3828.sh r1`（`POST /api/admin/face-review/:batchId` → `FaceReviewHandler.Review`；辅助 `secondDocTypeLabel`） | `second_doc` pending 批次，用户 `id_photo_other_type` ∈ `student/teacher/work/other/""/bogus`；approve 与 reject（`id_photo_unclear`） | linux（Go handler + 真实测试库） | 通知标题/正文与驳回原因精确匹配 D2/D3；已知类型不含「第二证件」；未知值不含 `bogus` 且回退「第二证件」；无「人脸核身」「实名认证」；16 个 token=1 且 `T3828_R1_TEST_EXIT=0`；末行 `RESULT: PASS` | `docs/evidence/3828/R1-notification-type-matrix.txt` |
| R2 既有 #3545/#3604 测试翻转后通过 + registration/identity 回归 + 编译 | `backend/handlers/face_review.go`、`backend/handlers/face_review_notify_3545_test.go`、`backend/handlers/face_review_second_doc_3604_test.go` | `bash scripts/verify-3828.sh r2`（`cd backend && go build ./...` + `go test ./handlers -v -run '^TestFaceReview(Notify3545_|SecondDoc3604_)'`） | 修后干净工作树；既有 second_doc 断言已按 D4 翻转；registration/identity 断言不变 | linux（Go handler + 真实测试库/编译） | 7 个既有测试 PASS；registration/identity 文案 token 保持 =1；`T3828_R2_GO_BUILD_EXIT=0`、`T3828_R2_TEST_EXIT=0`、`T3828_R2_FLIPPED_PASS=1`、`T3828_R2_REG_UNCHANGED=1`；末行 `RESULT: PASS` | `docs/evidence/3828/R2-regression-build.txt` |
| R3 文档同步：api/ui/cases 记录按类型通知/驳回与回退口径 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3828.sh r3`（静态 grep 锚点） | 修后工作树 | docs（Markdown 静态断言） | 5 个 `T3828_DOC_*` token=1；末行 `RESULT: PASS` | `docs/evidence/3828/R3-docs.txt` |

## Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend-handler | Go 定向 handler 测试（真实测试库）+ 通知/驳回文案精确断言 + 负例 |
| R2 | backend-handler | Go 既有测试翻转回归 + registration/identity 回归 + `go build ./...` |
| R3 | doc-static | 文档锚点静态断言 |

## G0 Golden Acceptance

| 记录 | fixture（精确输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | PG 夹具：用户 `id_photo_front/back/other` 非空、`face_verified=false`；`second_doc` pending 批次；分别设 `id_photo_other_type` = `student`(approve)、`teacher`(approve)、`work`(reject `id_photo_unclear`)、`other`(approve)、空(approve)、`bogus`(reject `id_photo_unclear`)；另调 `secondDocTypeLabel` 表驱动 7 例 | `bash scripts/verify-3828.sh r1` | `docs/evidence/3828/R1-notification-type-matrix.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `T3828_LABEL_STUDENT=1`、`T3828_LABEL_TEACHER=1`、`T3828_LABEL_WORK=1`、`T3828_LABEL_OTHER=1`、`T3828_LABEL_FALLBACK_EMPTY=1`、`T3828_LABEL_FALLBACK_UNKNOWN=1`、`T3828_LABEL_TRIM=1`、`T3828_NOTIFY_STUDENT=1`、`T3828_NOTIFY_TEACHER=1`、`T3828_NOTIFY_WORK_REJECT=1`、`T3828_NOTIFY_OTHER=1`、`T3828_NOTIFY_FALLBACK_EMPTY=1`、`T3828_NOTIFY_FALLBACK_UNKNOWN=1`、`T3828_NO_GENERIC_FOR_KNOWN=1`、`T3828_NO_INTERNAL_CODE=1`、`T3828_NO_FACE_COPY=1`、`T3828_R1_TEST_EXIT=0` | 旧实现通知为「第二证件审核已通过」→ `T3828_NOTIFY_STUDENT≠1`、`T3828_NO_GENERIC_FOR_KNOWN≠1`；未知值输出 `bogus` → `T3828_NO_INTERNAL_CODE≠1`；驳回原因仍为「第二证件照片…」→ `T3828_NOTIFY_WORK_REJECT≠1`；含人脸/实名文案 → `T3828_NO_FACE_COPY≠1` | `# build=1.0.<fix短码> # commit=<40位sha> # dirty=false`（`verify_lib_provenance 3828`） |
| G0-R2 | 修后工作树；既有 `face_review_notify_3545_test.go` 与 `face_review_second_doc_3604_test.go`（按 D4 翻转）；`cd backend && go build ./...` | `bash scripts/verify-3828.sh r2` | `docs/evidence/3828/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `T3828_R2_GO_BUILD_EXIT=0`、`T3828_R2_TEST_EXIT=0`、`T3828_R2_FLIPPED_PASS=1`、`T3828_R2_REG_UNCHANGED=1`、`N3545_REG_APPROVE_TITLE=1`、`N3545_REG_APPROVE_CONTENT=1`、`N3545_REG_REJECT_TITLE=1`、`N3545_REG_REJECT_CONTENT=1`、`S3604_REG_BATCH_TEXT_UNCHANGED=1`、`S3604_REG_NOTIFY_UNCHANGED=1`、`S3604_IDENTITY_TEXT_UNCHANGED=1` | 某翻转测试仍断言旧文案/失败 → `T3828_R2_FLIPPED_PASS≠1`；registration/identity 文案被改 → `T3828_R2_REG_UNCHANGED≠1`；编译失败 → `T3828_R2_GO_BUILD_EXIT` 非 0；测试失败/零用例 → `T3828_R2_TEST_EXIT` 非 0 | 同上 |
| G0-R3 | 修后 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3828.sh r3` | `docs/evidence/3828/R3-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `T3828_DOC_API_TYPED_NOTIFY=1`、`T3828_DOC_API_TYPED_REJECT=1`、`T3828_DOC_UI_TYPED_NOTIFY=1`、`T3828_DOC_CASES_TYPED_NOTIFY=1`、`T3828_DOC_FALLBACK=1` | api.md 缺按类型通知/驳回口径 → `T3828_DOC_API_TYPED_NOTIFY≠1`/`T3828_DOC_API_TYPED_REJECT≠1`；ui.md 未更新 → `T3828_DOC_UI_TYPED_NOTIFY≠1`；cases 未同步 → `T3828_DOC_CASES_TYPED_NOTIFY≠1`；缺回退说明 → `T3828_DOC_FALLBACK≠1` | 同上 |

### Assertions

- **headers**：三份产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance 3828` 生成；`contract-tokens.sh --verify` 断言）。
- **row count**：每份产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；不得出现计划外合同 token；runner 自检输出不得含 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 结论（出现即该行失败）。
- **ID set**：R1 `{T3828_LABEL_STUDENT, T3828_LABEL_TEACHER, T3828_LABEL_WORK, T3828_LABEL_OTHER, T3828_LABEL_FALLBACK_EMPTY, T3828_LABEL_FALLBACK_UNKNOWN, T3828_LABEL_TRIM, T3828_NOTIFY_STUDENT, T3828_NOTIFY_TEACHER, T3828_NOTIFY_WORK_REJECT, T3828_NOTIFY_OTHER, T3828_NOTIFY_FALLBACK_EMPTY, T3828_NOTIFY_FALLBACK_UNKNOWN, T3828_NO_GENERIC_FOR_KNOWN, T3828_NO_INTERNAL_CODE, T3828_NO_FACE_COPY, T3828_R1_TEST_EXIT}`；R2 `{T3828_R2_GO_BUILD_EXIT, T3828_R2_TEST_EXIT, T3828_R2_FLIPPED_PASS, T3828_R2_REG_UNCHANGED, N3545_REG_APPROVE_TITLE, N3545_REG_APPROVE_CONTENT, N3545_REG_REJECT_TITLE, N3545_REG_REJECT_CONTENT, S3604_REG_BATCH_TEXT_UNCHANGED, S3604_REG_NOTIFY_UNCHANGED, S3604_IDENTITY_TEXT_UNCHANGED}`；R3 `{T3828_DOC_API_TYPED_NOTIFY, T3828_DOC_API_TYPED_REJECT, T3828_DOC_UI_TYPED_NOTIFY, T3828_DOC_CASES_TYPED_NOTIFY, T3828_DOC_FALLBACK}`。
- **language**：token 行由 runner `verify_lib_emit` / Go `t.Logf` 输出 `NAME=<整数>`；`RESULT:` 行逐字一致；用户可见文案必须中文；`second_doc` 已知类型通知不得出现「第二证件」；全部通知不得出现「人脸」「实名认证」；未知类型不得出现内部英文码。
- **derived values**：`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`、空/未知→`第二证件`；approve 标题 `您的<类型>认证已通过`、正文 `您的<类型>已审核通过`；reject 标题 `您的<类型>审核未通过，请重新提交`、正文同标题 + `。原因：<rejectText>`；`work` reject 原因 `工作证照片不清晰或不完整：请重新上传清晰、完整的工作证照片`。
- **negative**：R1 任一已知类型仍泛称/未知值泄漏英文码/含人脸或实名文案/驳回原因不随类型 → 对应 token=0；R2 既有翻转测试失败、零用例、编译失败或 registration/identity 文案变化 → 对应 token 非 1/0；R3 文档缺新口径 → 对应 token=0。
- **provenance**：全部产物在 fix commit 之后、`dirty=false` 工作树生成（证据本身 `docs/evidence/3828/` 与 `tmp/` 排除）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3828.sh r1` | `docs/evidence/3828/R1-notification-type-matrix.txt` | exit 0；`T3828_LABEL_STUDENT=1` `T3828_LABEL_TEACHER=1` `T3828_LABEL_WORK=1` `T3828_LABEL_OTHER=1` `T3828_LABEL_FALLBACK_EMPTY=1` `T3828_LABEL_FALLBACK_UNKNOWN=1` `T3828_LABEL_TRIM=1` `T3828_NOTIFY_STUDENT=1` `T3828_NOTIFY_TEACHER=1` `T3828_NOTIFY_WORK_REJECT=1` `T3828_NOTIFY_OTHER=1` `T3828_NOTIFY_FALLBACK_EMPTY=1` `T3828_NOTIFY_FALLBACK_UNKNOWN=1` `T3828_NO_GENERIC_FOR_KNOWN=1` `T3828_NO_INTERNAL_CODE=1` `T3828_NO_FACE_COPY=1` `T3828_R1_TEST_EXIT=0` | 同左 | 旧实现泛称「第二证件」→ `T3828_NOTIFY_STUDENT≠1`/`T3828_NO_GENERIC_FOR_KNOWN≠1`；未知值泄漏 `bogus` → `T3828_NO_INTERNAL_CODE≠1`；work 驳回原因不含「工作证」→ `T3828_NOTIFY_WORK_REJECT≠1`；含「人脸」「实名认证」→ `T3828_NO_FACE_COPY≠1` | dev |
| R2 | `bash scripts/verify-3828.sh r2` | `docs/evidence/3828/R2-regression-build.txt` | exit 0；`T3828_R2_GO_BUILD_EXIT=0` `T3828_R2_TEST_EXIT=0` `T3828_R2_FLIPPED_PASS=1` `T3828_R2_REG_UNCHANGED=1` `N3545_REG_APPROVE_TITLE=1` `N3545_REG_APPROVE_CONTENT=1` `N3545_REG_REJECT_TITLE=1` `N3545_REG_REJECT_CONTENT=1` `S3604_REG_BATCH_TEXT_UNCHANGED=1` `S3604_REG_NOTIFY_UNCHANGED=1` `S3604_IDENTITY_TEXT_UNCHANGED=1` | 同左 | 翻转测试失败或仍断言旧文案 → `T3828_R2_FLIPPED_PASS≠1`；registration/identity 文案被改 → `T3828_R2_REG_UNCHANGED≠1` 及对应 token=0；编译失败 → `T3828_R2_GO_BUILD_EXIT` 非 0；测试失败/零用例 → `T3828_R2_TEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3828.sh r3` | `docs/evidence/3828/R3-docs.txt` | exit 0；`T3828_DOC_API_TYPED_NOTIFY=1` `T3828_DOC_API_TYPED_REJECT=1` `T3828_DOC_UI_TYPED_NOTIFY=1` `T3828_DOC_CASES_TYPED_NOTIFY=1` `T3828_DOC_FALLBACK=1` | 同左 | api.md 缺按类型通知/驳回口径 → 对应 `T3828_DOC_API_*` token=0；ui.md 未更新 → `T3828_DOC_UI_TYPED_NOTIFY≠1`；cases 未同步 → `T3828_DOC_CASES_TYPED_NOTIFY≠1`；缺回退说明 → `T3828_DOC_FALLBACK≠1` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3828/R1-notification-type-matrix.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3828/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3828/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3828/pre-ready-3828.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

实现：

- `backend/handlers/face_review.go`

测试与证据脚本：

- `backend/handlers/face_review_notify_3545_test.go`
- `backend/handlers/face_review_second_doc_3604_test.go`
- `backend/handlers/face_review_second_doc_type_3828_test.go`
- `scripts/verify-3828.sh`

文档：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

计划/证据产物：

- `docs/evidence/3828/plan.md`
- `docs/evidence/3828/R1-notification-type-matrix.txt`
- `docs/evidence/3828/R2-regression-build.txt`
- `docs/evidence/3828/R3-docs.txt`
- `docs/evidence/3828/evidence.json`
- `docs/evidence/3828/pre-ready-3828.json`

### Workload

- Size: S
- Basis: 后端 1 文件（类型标签 helper + 通知/驳回原因两处调用点）+ 2 个既有测试更新 + 1 个新测试文件 + 1 个证据脚本 + 3 份文档；3 条 Evidence Contract 行；无 migration/API 结构/前端/新依赖
- Confidence: high

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置（本轮只读核对） | 说明 |
|---|---|---|
| 通知文案现状 | `backend/handlers/face_review.go:690-705` | `second_doc` approve/reject 硬编码「第二证件」；其余 kind 走人脸/实名分支 |
| 驳回原因现状 | `backend/handlers/face_review.go:502,761-791` | `rejectReasonTextForKind` → `secondDocRejectCodeText(code)` 硬编码「第二证件」；通知正文拼接同一 `rejectText` |
| 用户类型字段 | `models.User.IdPhotoOtherType` `backend/models/models.go:41`；`Review()` `Select` 已含 `id_photo_other_type` `backend/handlers/face_review.go:467-469`；`trimmedDeref` `:185-190` | `student/teacher/work/other` 或 NULL/空串；历史空类型不阻塞审核 |
| 枚举合法值 | `validSecondDocType` `backend/handlers/face_review.go:59-66`；`docs/spec/api/api.md:6024` | `student | teacher | work | other`，不改枚举 |
| 前端类型标签 | `frontend-mobile/src/utils/secondDocType.js:9-14`；`frontend-pc/src/utils/faceReviewCheck.js:53-58` | `student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他`；后端通知 `other` 用「其他证件」成句 |
| 通知展示 | `frontend-mobile/src/pages/Messages.jsx`（通知列表直接渲染 title/content）；`docs/spec/ui/ui.md:1181` | 后端写入即为用户所见，无前端加工 |
| 既有测试 | `backend/handlers/face_review_notify_3545_test.go`、`backend/handlers/face_review_second_doc_3604_test.go` | 旧断言需翻转；registration/identity 断言必须逐字保持 |
| 文档锚点 | `docs/spec/api/api.md:6407`、`docs/spec/ui/ui.md:1181`、`docs/cases/id-photos.md:193` | 三份文档均写死「第二证件」泛称，需同步 |
| 测试夹具契约 | `scripts/check-test-fixtures.sh`；`backend/handlers/testfixtures/db.go` | 新 Go 测试必须 `testfixtures.SetupTestDB(t)`，禁止裸连接/局部 DDL/TRUNCATE |
| 证据脚本先例 | `scripts/verify-3545.sh`、`scripts/verify-3604.sh`、`scripts/verify-lib.sh`、`scripts/go-test-guard.sh` | 首行 `verify_lib_provenance`、尾行 `verify_lib_finish`；重命令经 `heavy-run.sh --scope host` |

### 差异核对与损坏输入拒绝

- 实现前 `git fetch origin --prune` 并以最新 `origin/develop` 为准（本轮 baseline `0e2e160b8`）；若发现 `face_review.go` 已有等价的类型感知通知/驳回实现或冲突改动 → 停止并写 `root_cause: plan_stale` 走 escalation，不覆盖。
- `id_photo_other_type` 只允许既有 4 值；**任何改变 `validSecondDocType` 枚举、把未知值原样写入通知、或把 `other` 写成空串的实现 → 判红**。
- 用户可见文案：`second_doc` 已知类型通知不得出现「第二证件」；未知/空类型回退「第二证件」且不得出现内部英文码（如 `bogus`、`student`）；全部 `second_doc` 通知不得出现「人脸核身」「实名认证」；`registration`/`identity` 文案必须逐字不变。
- 历史已写入的旧通知/旧 `reject_reason` 不重写、无 DB 迁移；本单只影响新审核写入。

### 工具预检（盲区与手工步骤）

- 实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3828/plan.md --lint-plan` 与 `--checklist`（`/work` 在 plan.md 落盘后执行；analyze 只验证本计划文本 lint）。
- `scripts/verify-3828.sh` 只跑定向 Go handler 测试（`-run '^TestFaceReviewSecondDocType3828_'`、`-run '^TestFaceReview(Notify3545_|SecondDoc3604_)'`）+ `go build ./...` + 静态文档 grep，不跑全量 `go test ./...`、不跑前端/weapp build（无前端改动）；全量回归由批次 gate 承担。
- 重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条包裹（host 锁只覆盖单条命令）；Go 测试经 `scripts/go-test-guard.sh` 零用例判红；测试库需 `POSTGRES_*` 既有默认值（缺库视为基础设施错误）。
- 盲区：Go 测试只执行 CPU 层 handler 与 DB 断言，不做真机/微信消息页截图；移动端通知页不改，直接展示后端文案（现有 `Messages.jsx` 渲染路径未变）；`other` 映射为「其他证件」仅在通知句子使用，前端选择器仍显示「其他」（Decision Lock D1 锁定）；文档静态行不替代运行期断言。
- 检查模块执行：selector 输出 `light-heavy`/`verification-matrix`/`plan-completeness`/`enum-validation`/`core-doc-check`，已读取；未选中模块逐条 `SKIP:CHECK_NOT_SELECTED`（见头部）；`WARN:CHECK_UNKNOWN_TAG enhancement`、`size:S` 已登记（Decision Lock D7）。
- light/heavy 说明：本轮 `/analyze` 未执行 go test/build/npm/make/pre-ready 或创建 worktree；R1–R3 由 `/work` 在 heavy 结点生成。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 类型标签值（target_semantics）：`student→学生证`、`teacher→教职工证`、`work→工作证`、`other→其他证件`（前端选择器仍显示「其他」，通知句子用「其他证件」成句）；空/未知历史值回退 `第二证件` 且不输出英文码 | Architect | 已锁定：R1 表驱动与 6 夹具精确断言；`docs/spec/api/api.md` 记录映射与回退 | 需改任一字面量 → 回 Architect 更新本计划与文档，Developer 不得自行改字 |
| D2 | 通知文案：approve 标题 `您的<类型>认证已通过` / 正文 `您的<类型>已审核通过`；reject 标题 `您的<类型>审核未通过，请重新提交` / 正文同标题 + `。原因：<rejectText>`；`ntype=id_verify`、`ref_id=user_id`、`ref_type=user`、`tx.Commit()` 后发送不变 | Architect | 已锁定：R1/R2 精确断言 | 若产品要求不同措辞 → 回 Architect 更新计划与测试，不得静默改字 |
| D3 | 驳回原因同源带类型：`secondDocRejectCodeText(label, code)` 对 `name_mismatch`/`id_photo_unclear`/`selfie_mismatch`/`id_expired` 使用 `<类型>`，`other` 保持「其他（见审核备注）」；批次 `reject_reason`、审计快照、通知正文、历史继续复用同一 `rejectText` | Architect | 已锁定：R1 work reject 精确断言 + R2 3604 批次/快照/历史同源断言 | 若只改通知不改驳回原因（仍泛称「第二证件」）→ 判红；需调整 → 回 Architect |
| D4 | 兼容边界：`registration`/`identity`/历史空 kind 通知与驳回文案逐字不变；`validSecondDocType` 与 `reject_code` 五值枚举、校验顺序不变；无 DB 迁移/历史消息回填 | Architect | 已锁定：R2 `T3828_R2_REG_UNCHANGED=1` + 既有 `N3545_REG_*`/`S3604_REG_*`/`S3604_IDENTITY_TEXT_UNCHANGED=1`；Out of Scope 列历史回填 | 若需历史回填或改枚举 → 另立 Issue/运维授权，不在本单 |
| D5 | 核心文档同步 `[Core Update Required]`：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`（核心）+ `docs/cases/id-photos.md`（用例）；`## Core Update` 逐文档列现状/修改/原因 | Architect | 已锁定：R3 五个文档 token=1；保留 registration 原口径 | 若文档无法与计划一致 → 回 Architect 先修订文档段再实现 |
| D6 | 不改前端代码（移动端/PC）：通知、历史、编辑资料直接展示后端写入内容；若发现前端另有「第二证件」硬编码残留 → 回 Architect 评估是否扩面（本单 Out of Scope） | Architect | 已锁定：Files 无前端文件；R1/R2 覆盖后端写入口 | 前端文案另有需求 → 另立 Issue |
| D7 | `WARN:CHECK_UNKNOWN_TAG enhancement`、`size:S` 登记为流程/类型/规模标签（非任务特征标签）；selector cap 丢弃模块以内联最小步骤登记 | Architect | selector 已告警，本计划已登记，不静默忽略 | 不阻塞实现；审计按本计划 Decision Lock 核对 |
| D8 | 不新增/修改 API 路由与请求响应字段，不做全量 pre-ready/部署；证据只跑定向 Go handler + `go build ./...` + 文档静态 | Architect | 端点 `POST /api/admin/face-review/:batchId` 既有；R1–R3 均为定向命令 | 若需路由/结构变更 → 另立 Issue，不在本单扩展 |

## Out of Scope

- 不改 `validSecondDocType` 枚举（`student | teacher | work | other`）、`reject_code` 五值 wire 枚举、`validRejectCode`、`other` reason 必填规则与校验顺序。
- 不改 `kind=registration` / `kind=identity` / 历史空 `kind` 的通知、驳回文案、快照或流程。
- 不改前端/移动端代码与 UI 控件；不改 `Messages.jsx`、`EditProfile`、PC 审核页；不新增通知类型（`ntype=id_verify` 不变）、不改通知模型、不执行 DB 迁移或历史通知/驳回原因回填。
- 不改 `id_verify_status` 五态派生、`face_verified`、`id_photo_other_verified` 状态流转或审核快照字段结构（仅 `reject_reason` 文本随类型变化）。
- 不改 `docs/spec/features.md` 等其它未涉及文档；不处理 #3823/#3825/#3826/#3827 或预生产发布。

## Dependencies

无


*Model: deepseek/deepseek-flash*


## Accepted Plan (Rev 1)

Issue: #3545 — [Bug] 第二证件复审驳回/通过通知套用了人脸核身文案（“人脸核身审核未通过”），与实名状态矛盾
Checks-Index: v1

Tags: bug, code:go, doc

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "backend/handlers/face_review.go,backend/handlers/face_review_notify_3545_test.go,scripts/verify-3545.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/evidence/3545/plan.md" --list`
>   → 选中 `light-heavy` / `verification-matrix` / `plan-completeness`（必选 baseline）+ `frontend-diag` / `contract-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S`：GitHub 流程与规模标签，不在 `prompts/checks/index.tsv`，不映射检查模块；在此显式登记（Decision Lock D6），不静默忽略。
> - 已选中但触发器不匹配：`SKIP:CHECK_TRIGGER_NOT_MATCHED frontend-diag`（Issue 无浏览器 JS 异常/Console/白屏报错，缺陷为后端通知文案分支错误，由 Go handler 定向测试判定）、`SKIP:CHECK_TRIGGER_NOT_MATCHED contract-check`（不改 API 请求/响应字段或持久化结构，`ntype`/`ref_id`/`ref_type` 保持既有契约；仅按现有 `Notify` 调用点改标题/正文，契约边界在 Input Truth 中列明）。
> - 未选中模块按「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：已读 `AGENTS.md ## Core Documents` 与 `docs/spec/ui/ui.md §2.6.2d 通知`、`docs/spec/api/api.md POST /api/admin/face-review/:batchId`；现有文档只登记「人脸批次审核通过/驳回复用 face-review 通知」，未规定 `second_doc` 文案，无矛盾；本单补齐第二证件通知口径并登记 `[Core Update Required]`）、`SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：`## Core Update` 逐文档列出现状/修改内容/原因）、`SKIP:CHECK_NOT_SELECTED enum-validation`（内联：不改任何枚举值，`reject_code` 五值保持 `name_mismatch/id_photo_unclear/selfie_mismatch/id_expired/other`，`ntype` 保持 `id_verify`）、`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：不改任何错误分支，通知仍在事务提交后 best-effort 既有 `Notify` 路径）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：无数据库/迁移/模型变更）、`SKIP:CHECK_NOT_SELECTED reachability`（内联：入口为 `FaceReviewHandler.Review` 事务提交后 `if targetUser.ID != ""` 分支，逐行确认 `second_doc` 批次经过此处）、`SKIP:CHECK_NOT_SELECTED test-and-audit-card`（内联：R1/R2 新增 Go handler 定向测试覆盖 reject/approve 与 registration 回归，R3 编译+既有测试回归，负例写入合同）。
> - 本轮未执行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读，baseline `origin/develop` @ `b954fe7d3`）

| # | 事实 | 证据（可复现位置） |
|---|------|----------------------|
| 1 | `FaceReviewHandler.Review` 事务提交后只按 `req.Action` 发通知，未判断 `batch.Kind` | `backend/handlers/face_review.go:514-523` |
| 2 | 当前 reject 对所有批次都发标题「实名认证未通过，请重新采集」、正文「您的人脸核身审核未通过，请重新采集。原因：」+`rejectText` | `backend/handlers/face_review.go:519-522` |
| 3 | 当前 approve 对所有批次都发标题「实名认证已通过」、正文「您的人脸核身已审核通过，实名认证已完成」 | `backend/handlers/face_review.go:516-518` |
| 4 | `second_doc` 批次 approve 只置 `id_photo_other_verified=true`；reject 只改批次 status/reject_reason；均不改 `face_verified` | `backend/handlers/face_review.go:379-382`、`:417-427` |
| 5 | `rejectText` 由 `rejectReasonText(req.RejectCode, req.Reason)` 生成，格式 `<标签>：<指引>（审核备注：<reason>）`，落库与通知同源 | `backend/handlers/face_review.go:355-359`、`:565-574`；`:419-421` |
| 6 | 通知类型 `ntype=id_verify` 已被第二证件失效通知复用（`notifySecondDocInvalidated`） | `backend/handlers/identity_lifecycle.go:140-145` |
| 7 | 移动端消息页 `typeConfig` 没有 `id_verify` 键，统一回落 `typeConfig.order`（系统通知）；不依赖新 ntype 才能展示 | `frontend-mobile/src/pages/Messages.jsx:9-19`、`:137` |
| 8 | `docs/spec/ui/ui.md §2.6.2d 通知` 表格仅列「人脸批次审核通过/驳回 → 复用 face-review 通知」，未登记 `second_doc` 结果通知文案 | `docs/spec/ui/ui.md:1127-1133` |
| 9 | `docs/spec/api/api.md POST /api/admin/face-review/:batchId` 逻辑段未说明审核结果通知按 `kind` 分支 | `docs/spec/api/api.md:6004-6030` |
| 10 | 既有测试断言 registration 路径标题（approve「实名认证已通过」、reject「实名认证未通过，请重新采集」）与 `second_doc` approve 状态更新 | `backend/handlers/face_review_1791_test.go:141-145,201-205`；`backend/handlers/face_second_doc_1924_test.go:57-70` |
| 11 | Issue 复测场景：同一用户同时有 `kind=second_doc` 与 `kind=registration` 两条 pending 批次，驳回 `second_doc` 后 `registration` 仍为 pending | Issue #3545 正文「现象」；`backend/handlers/face_review.go:313-316`（按 `batchId` 精确审核单批次） |

## 变更设计（实现前锁定）

### D1 `backend/handlers/face_review.go`：通知按 `batch.Kind` 分支

事务提交后的通知块（`backend/handlers/face_review.go:514-523`）改为按 `batch.Kind == "second_doc"` 选择文案，其余 `kind`（`registration` / `identity` / 历史空值等）**逐字保留**现有文案：

| `batch.Kind` | action | title | content |
|---|---|---|---|
| `second_doc` | approve | `第二证件审核已通过` | `您的第二证件已审核通过` |
| `second_doc` | reject | `第二证件审核未通过，请重新提交` | `您的第二证件审核未通过，请重新提交。原因：` + `rejectText` |
| 其它（含 `registration`） | approve | `实名认证已通过`（不变） | `您的人脸核身已审核通过，实名认证已完成`（不变） |
| 其它（含 `registration`） | reject | `实名认证未通过，请重新采集`（不变） | `您的人脸核身审核未通过，请重新采集。原因：` + `rejectText`（不变） |

- `ntype` 继续使用 `id_verify`；`refID=targetUser.ID`、`refType="user"`、action 默认 `"info"` 均不变（**兼容口径**：不新增通知类型、不改移动端、无需数据迁移；`identity_lifecycle.go` 已用 `id_verify` 发送第二证件失效通知，历史消息仍可读）。
- 通知块仍在 `tx.Commit()` 之后执行、条件仍为 `targetUser.ID != ""`；不改事务内审核逻辑、审计快照、状态流转。
- 不抽公共函数/不做与通知无关的重构；`batch.Kind` 已在事务查询出的 `batch` 上（`db.Where("id = ? AND status = ?", ...).First(&batch)`），直接使用，无需额外查询。

### D2 新增 Go handler 测试 `backend/handlers/face_review_notify_3545_test.go`

使用 `testfixtures.SetupTestDB(t)` + 既有 `faceReviewRouter` / `postReview` 辅助（同包测试，不自建连接/DDL），覆盖：

1. `TestFaceReviewNotify3545_SecondDoc_Reject`：
   - fixture：用户在 `id_photo_front/back/other` 均有值、`face_verified=false`，同一用户同时有 `status=pending` 的 `kind=second_doc` 与 `kind=registration` 批次（复刻 Issue 现象）。
   - `POST /api/admin/face-review/:batchId`（`:batchId` 取 `second_doc` 批次 ID）`{"action":"reject","reason":"测试驳回","reject_code":"other"}` → 200。
   - 断言：`second_doc` 批次 `rejected` 且 `reject_reason` 含「其他（见审核备注）」「请按审核备注补充材料后重新提交」「测试驳回」；`registration` 批次仍 `pending`；`face_verified=false`。
   - 断言通知恰 1 条（`type=id_verify`，`user_id=userID`）：`Title == "第二证件审核未通过，请重新提交"`；`Content == "您的第二证件审核未通过，请重新提交。原因："+*batch.RejectReason`；`NotContains` 旧标题「实名认证未通过，请重新采集」、`NotContains` 内容中的「人脸核身」「实名认证未通过」「实名认证已完成」。
   - 输出 token：`N3545_SD_REJECT_TITLE=1`、`N3545_SD_REJECT_CONTENT=1`、`N3545_SD_REJECT_NO_FACE_COPY=1`、`N3545_SD_REJECT_NTYPE=1`、`N3545_SD_REJECT_REG_PENDING_KEPT=1`。
2. `TestFaceReviewNotify3545_SecondDoc_Approve`：
   - fixture：用户 `face_verified=false`、`id_photo_other` 有值、`second_doc` pending。
   - approve（无需 `name_matches_id_card`/`second_doc_type`，按 #3162 现状）→ 200。
   - 断言：`id_photo_other_verified=true`；`face_verified` 仍为 `false`；通知 `type=id_verify`、`Title == "第二证件审核已通过"`、`Content == "您的第二证件已审核通过"`；不含「人脸核身」「实名认证已通过」「实名认证已完成」。
   - 输出 token：`N3545_SD_APPROVE_TITLE=1`、`N3545_SD_APPROVE_CONTENT=1`、`N3545_SD_APPROVE_NO_FACE_COPY=1`、`N3545_SD_APPROVE_NTYPE=1`、`N3545_SD_APPROVE_FACE_UNCHANGED=1`。
3. `TestFaceReviewNotify3545_Registration_Approve` 与 `TestFaceReviewNotify3545_Registration_Reject`：
   - 用 `kind=registration` pending 批次分别 approve（携带 5 项实名 + `name_matches_id_card:true`）与 reject（`reject_code=id_photo_unclear` + reason）。
   - 断言通知 `type=id_verify`，approve 标题/正文严格等于「实名认证已通过」/「您的人脸核身已审核通过，实名认证已完成」，reject 标题严格等于「实名认证未通过，请重新采集」且正文含「您的人脸核身审核未通过，请重新采集。原因：」+`rejectText`。
   - 输出 token：`N3545_REG_APPROVE_TITLE=1`、`N3545_REG_APPROVE_CONTENT=1`、`N3545_REG_REJECT_TITLE=1`、`N3545_REG_REJECT_CONTENT=1`、`N3545_REG_NTYPE=1`。
4. 测试命名与夹具遵守测试夹具契约（`setup*` 命名、`testfixtures.SetupTestDB`、`t.Cleanup` 由夹具负责、无裸 `gorm.Open`/DDL/TRUNCATE）。

### D3 新增证据 runner `scripts/verify-3545.sh`

形态照 `scripts/verify-3486.sh` / `scripts/verify-3531.sh`：`set -uo pipefail`、`source scripts/verify-lib.sh`、`verify_lib_provenance 3545` 首行、`verify_lib_finish 3545` 末行对账、`FAILED` 累加；重命令（`go test`/`go build`）经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；`export FIX_REF="${FIX_REF:-HEAD}"`（fix commit 后可 pin）。四个 mode：

- `r1`：`cd backend && heavy go test ./handlers -v -run '^TestFaceReviewNotify3545_SecondDoc' -count=1` → 写入 `docs/evidence/3545/R1-second-doc-notify.txt`，搬运 10 个 `N3545_SD_*` token，末行前输出 `N3545_SD_TEST_EXIT=<rc>`；go 测试日志经既有 `scripts/go-test-guard.sh` 判定确实执行用例（零用例判红）。负例：`-run '^TestFaceReviewNotify3545_SecondDoc'` 在旧实现下 `N3545_SD_REJECT_NO_FACE_COPY=0` / `N3545_SD_REJECT_TITLE=0` 等（旧文案命中）。
- `r2`：`cd backend && heavy go test ./handlers -v -run '^TestFaceReviewNotify3545_Registration' -count=1` → 写入 `docs/evidence/3545/R2-registration-notify-unchanged.txt`，搬运 5 个 `N3545_REG_*` token 与 `N3545_REG_TEST_EXIT=<rc>`。
- `r3`：`cd backend && heavy go build ./...` + `cd backend && heavy go test ./handlers -v -run '^TestFaceReview_(Approve|Reject|SecondDoc)' -count=1` → 写入 `docs/evidence/3545/R3-build-regression.txt`；输出 `N3545_GO_BUILD_EXIT=0`、`N3545_FACE_REVIEW_TESTS_EXIT=0`、`N3545_EXISTING_APPROVE_PASS=1`（grep `--- PASS: TestFaceReview_Approve`）、`N3545_EXISTING_REJECT_PASS=1`（grep `--- PASS: TestFaceReview_Reject`）。不跑全量 `go test ./...`。
- `r4`：静态 grep 校验 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 新口径：输出 `N3545_DOC_API_SECOND_DOC=1`、`N3545_DOC_UI_SECOND_DOC=1`、`N3545_DOC_UI_FACE_KEPT=1`、`N3545_DOC_NTYPE_COMPAT=1`，写入 `docs/evidence/3545/R4-docs.txt`。

### D4 文档同步（核心文档）

见 `## Core Update`；修改 `docs/spec/api/api.md`（`POST /api/admin/face-review/:batchId` 逻辑段）与 `docs/spec/ui/ui.md`（§2.6.2d 通知表）。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 属 `AGENTS.md ## Core Documents`；本单修正用户可见通知文案并明确 `second_doc` 通知兼容口径，需同步核心文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`POST /api/admin/face-review/:batchId` **逻辑**段，约 `:6024-6027`） | 仅写 approve/reject 状态与留痕，未说明审核结果通知按 `batch.kind` 分支 | 新增一条 **审核结果通知（#3545）**：事务提交后按 `batch.kind` 发系统通知（`ntype=id_verify`、`ref_id=user_id`、`ref_type=user`）；`kind=second_doc` 使用第二证件语义（approve 标题「第二证件审核已通过」/正文「您的第二证件已审核通过」；reject 标题「第二证件审核未通过，请重新提交」/正文「您的第二证件审核未通过，请重新提交。原因：<rejectText>」，不得出现「人脸核身」「实名认证已通过/未通过」表述）；其余 `kind` 保持既有人脸核身通知文案不变；`second_doc` 审核只更新 `id_photo_other_verified`，不改变 `face_verified` 与 `id_verify_status` 五态派生 | 明确通知兼容口径（不新增 `ntype`、不改前端），让后端/前端/运维对第二证件通知语义有唯一权威 |
| `docs/spec/ui/ui.md`（§2.6.2d 通知表，约 `:1127-1133`） | 仅列「人脸批次审核通过/驳回 → 复用 face-review 通知」，未登记 `second_doc` 结果通知 | 在表内新增一行：`第二证件复审批次审核通过/驳回（kind=second_doc，#3545）` → 标题「第二证件审核已通过」/「第二证件审核未通过，请重新提交」（`ntype=id_verify`，正文原因按结构化 `rejectText`）→ 消息列表可见；不改变 `id_verify_status` 五态，也不声称人脸核身/实名认证结果。保留既有人脸批次行不改 | 消除「第二证件驳回却通知人脸核身审核未通过」的文档空白与文案歧义 |

## 被翻转的既有断言

无。既有测试 `TestFaceReview_Approve` / `TestFaceReview_Reject` 断言的是 `kind` 缺省（`registration` 语义）路径的标题，本单保留该路径文案不变；`TestFaceReview_SecondDoc_*` 未断言通知文案。新增测试仅增加断言，不修改任何既有测试文件。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `second_doc` 批次审核通知按第二证件语义（reject/approve），不出现人脸核身/实名认证文案，且不改变人脸状态与同用户 registration pending | `backend/handlers/face_review.go`、`backend/handlers/face_review_notify_3545_test.go` | `bash scripts/verify-3545.sh r1`（Go handler 定向测试 `TestFaceReviewNotify3545_SecondDoc`） | 同一用户 `second_doc` + `registration` 双 pending；驳回 `second_doc`（`reject_code=other` + 备注）；另测 `second_doc` approve（`face_verified=false`） | linux（Go handler + 真实测试库） | `N3545_SD_REJECT_TITLE=1`、`N3545_SD_REJECT_CONTENT=1`、`N3545_SD_REJECT_NO_FACE_COPY=1`、`N3545_SD_REJECT_NTYPE=1`、`N3545_SD_REJECT_REG_PENDING_KEPT=1`、`N3545_SD_APPROVE_TITLE=1`、`N3545_SD_APPROVE_CONTENT=1`、`N3545_SD_APPROVE_NO_FACE_COPY=1`、`N3545_SD_APPROVE_NTYPE=1`、`N3545_SD_APPROVE_FACE_UNCHANGED=1`、`N3545_SD_TEST_EXIT=0`，末行 `RESULT: PASS` | `docs/evidence/3545/R1-second-doc-notify.txt` |
| R2 `registration` 批次 approve/reject 通知保持原人脸核身文案与 `ntype=id_verify` 不变（含结构化 rejectText 原因） | `backend/handlers/face_review.go`、`backend/handlers/face_review_notify_3545_test.go` | `bash scripts/verify-3545.sh r2`（Go handler 定向测试 `TestFaceReviewNotify3545_Registration`） | `registration` approve（5 项实名 + 姓名确认）；`registration` reject（`reject_code=id_photo_unclear` + 备注） | linux（Go handler + 真实测试库） | `N3545_REG_APPROVE_TITLE=1`、`N3545_REG_APPROVE_CONTENT=1`、`N3545_REG_REJECT_TITLE=1`、`N3545_REG_REJECT_CONTENT=1`、`N3545_REG_NTYPE=1`、`N3545_REG_TEST_EXIT=0`，末行 `RESULT: PASS` | `docs/evidence/3545/R2-registration-notify-unchanged.txt` |
| R3 `go build ./...` 通过且既有 face-review 相关定向测试（approve/reject/second_doc）不回归 | `backend/handlers/face_review.go`、`backend/handlers/face_review_notify_3545_test.go` | `bash scripts/verify-3545.sh r3`（`go build ./...` + `go test ./handlers -run '^TestFaceReview_(Approve|Reject|SecondDoc)'`） | 修后干净工作树（源码编译 + 既有定向回归） | linux（Go 编译 + 定向测试） | `N3545_GO_BUILD_EXIT=0`、`N3545_FACE_REVIEW_TESTS_EXIT=0`、`N3545_EXISTING_APPROVE_PASS=1`、`N3545_EXISTING_REJECT_PASS=1`，末行 `RESULT: PASS` | `docs/evidence/3545/R3-build-regression.txt` |
| R4 核心文档同步第二证件通知文案与 `ntype=id_verify` 兼容口径，并保留人脸批次通知条目 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3545.sh` | `bash scripts/verify-3545.sh r4`（静态 grep） | 修后工作树 | linux（文档静态断言） | `N3545_DOC_API_SECOND_DOC=1`、`N3545_DOC_UI_SECOND_DOC=1`、`N3545_DOC_UI_FACE_KEPT=1`、`N3545_DOC_NTYPE_COMPAT=1`，末行 `RESULT: PASS` | `docs/evidence/3545/R4-docs.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 用户 `face_verified=false`，`id_photo_front/back/other` 非空；同用户 `kind=second_doc` pending + `kind=registration` pending；`POST /api/admin/face-review/:batchId`（`second_doc` 批次）分别 reject（`reason=测试驳回`、`reject_code=other`）与 approve（另一 fixture 仅 `second_doc` pending、`face_verified=false`） | `bash scripts/verify-3545.sh r1` | `docs/evidence/3545/R1-second-doc-notify.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含全部 10 个 `N3545_SD_*` 期望值与 `N3545_SD_TEST_EXIT=0`；通知 `type=id_verify`；`registration` 批次仍 pending | 旧实现（不判断 `kind`）→ `N3545_SD_REJECT_TITLE=0`、`N3545_SD_REJECT_NO_FACE_COPY=0`、`N3545_SD_APPROVE_TITLE=0`、`N3545_SD_APPROVE_NO_FACE_COPY=0`；reject 误动 `registration` 批次 → `N3545_SD_REJECT_REG_PENDING_KEPT=0`；approve 误写 `face_verified` → `N3545_SD_APPROVE_FACE_UNCHANGED=0`；错用其它 `ntype` → `N3545_SD_REJECT_NTYPE=0`/`N3545_SD_APPROVE_NTYPE=0` | `# build=1.0.<fix> # commit=<sha> # dirty=false`（`verify_lib_provenance 3545`） |
| G0-R2 | `kind=registration` pending 批次：approve（`real_name` 等 5 项 + `name_matches_id_card:true`）；reject（`reason=证件模糊`、`reject_code=id_photo_unclear`） | `bash scripts/verify-3545.sh r2` | `docs/evidence/3545/R2-registration-notify-unchanged.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 5 个 `N3545_REG_*` 期望值与 `N3545_REG_TEST_EXIT=0`；通知标题/正文与修前逐字一致 | registration approve 标题被第二证件文案覆盖 → `N3545_REG_APPROVE_TITLE=0`、`N3545_REG_APPROVE_CONTENT=0`；reject 标题被覆盖 → `N3545_REG_REJECT_TITLE=0`；`ntype` 变更 → `N3545_REG_NTYPE=0` | 同上 |
| G0-R3 | 修后工作树（含新增测试文件） | `bash scripts/verify-3545.sh r3` | `docs/evidence/3545/R3-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `N3545_GO_BUILD_EXIT=0`、`N3545_FACE_REVIEW_TESTS_EXIT=0`、`N3545_EXISTING_APPROVE_PASS=1`、`N3545_EXISTING_REJECT_PASS=1` | 编译失败 → `N3545_GO_BUILD_EXIT` 非 0；既有 `TestFaceReview_Approve`/`TestFaceReview_Reject` 失败 → 对应 `EXISTING_*_PASS=0` 或 `FACE_REVIEW_TESTS_EXIT` 非 0 | 同上 |
| G0-R4 | 修后 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` | `bash scripts/verify-3545.sh r4` | `docs/evidence/3545/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `N3545_DOC_API_SECOND_DOC=1`、`N3545_DOC_UI_SECOND_DOC=1`、`N3545_DOC_UI_FACE_KEPT=1`、`N3545_DOC_NTYPE_COMPAT=1` | 文档缺少 API 第二证件通知口径 → `N3545_DOC_API_SECOND_DOC=0`；ui.md 缺少第二证件通知行 → `N3545_DOC_UI_SECOND_DOC=0`；误删既有人脸批次通知行 → `N3545_DOC_UI_FACE_KEPT=0`；未写明 `ntype=id_verify` 兼容口径 → `N3545_DOC_NTYPE_COMPAT=0` | 同上 |

### Assertions

- **provenance**：四份产物首行由 `verify_lib_provenance 3545` 生成，格式 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`scripts/verify-3545.sh` 以 `verify_lib_finish 3545` 收尾，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **negative（全局）**：R1/R2 断言旧人脸核身文案在 `second_doc` 通知中不得出现；R3 仅定向 `go test ./handlers -run` + `go build ./...`，不跑全量 `go test ./...`；R4 同时断言既有人脸批次通知行仍在。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3545.sh r1` | `docs/evidence/3545/R1-second-doc-notify.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`N3545_SD_REJECT_TITLE=1`、`N3545_SD_REJECT_CONTENT=1`、`N3545_SD_REJECT_NO_FACE_COPY=1`、`N3545_SD_REJECT_NTYPE=1`、`N3545_SD_REJECT_REG_PENDING_KEPT=1`、`N3545_SD_APPROVE_TITLE=1`、`N3545_SD_APPROVE_CONTENT=1`、`N3545_SD_APPROVE_NO_FACE_COPY=1`、`N3545_SD_APPROVE_NTYPE=1`、`N3545_SD_APPROVE_FACE_UNCHANGED=1`、`N3545_SD_TEST_EXIT=0` | 11 个 token 全为期望值 | 旧实现不区分 `kind` → `N3545_SD_REJECT_TITLE=0`/`N3545_SD_REJECT_NO_FACE_COPY=0`/`N3545_SD_APPROVE_TITLE=0`/`N3545_SD_APPROVE_NO_FACE_COPY=0`；reject 误改 registration 批次 → `N3545_SD_REJECT_REG_PENDING_KEPT=0`；approve 误改 `face_verified` → `N3545_SD_APPROVE_FACE_UNCHANGED=0` | dev |
| R2 | `bash scripts/verify-3545.sh r2` | `docs/evidence/3545/R2-registration-notify-unchanged.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`N3545_REG_APPROVE_TITLE=1`、`N3545_REG_APPROVE_CONTENT=1`、`N3545_REG_REJECT_TITLE=1`、`N3545_REG_REJECT_CONTENT=1`、`N3545_REG_NTYPE=1`、`N3545_REG_TEST_EXIT=0` | 6 个 token 全为期望值 | registration 标题/正文被第二证件文案替换 → 对应 `N3545_REG_APPROVE_*`/`N3545_REG_REJECT_*` 变 0；`ntype` 变更 → `N3545_REG_NTYPE=0` | dev |
| R3 | `bash scripts/verify-3545.sh r3` | `docs/evidence/3545/R3-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`N3545_GO_BUILD_EXIT=0`、`N3545_FACE_REVIEW_TESTS_EXIT=0`、`N3545_EXISTING_APPROVE_PASS=1`、`N3545_EXISTING_REJECT_PASS=1` | 4 个 token 全为期望值 | 编译失败 → `N3545_GO_BUILD_EXIT` 非 0；既有 `TestFaceReview_Approve`/`TestFaceReview_Reject` 失败 → `N3545_EXISTING_*_PASS=0` 或 `N3545_FACE_REVIEW_TESTS_EXIT` 非 0 | dev |
| R4 | `bash scripts/verify-3545.sh r4` | `docs/evidence/3545/R4-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`N3545_DOC_API_SECOND_DOC=1`、`N3545_DOC_UI_SECOND_DOC=1`、`N3545_DOC_UI_FACE_KEPT=1`、`N3545_DOC_NTYPE_COMPAT=1` | 4 个 token 全为期望值 | api.md 缺第二证件通知口径 → `N3545_DOC_API_SECOND_DOC=0`；ui.md 缺第二证件通知行 → `N3545_DOC_UI_SECOND_DOC=0`；既有人脸批次通知行被删 → `N3545_DOC_UI_FACE_KEPT=0`；未写明 `ntype=id_verify` → `N3545_DOC_NTYPE_COMPAT=0` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3545/R1-second-doc-notify.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3545/R2-registration-notify-unchanged.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3545/R3-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3545/R4-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3545/pre-ready-3545.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- 实现：`backend/handlers/face_review.go`
- 测试：`backend/handlers/face_review_notify_3545_test.go`
- 证据脚本：`scripts/verify-3545.sh`
- 文档：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`
- 计划/证据：`docs/evidence/3545/plan.md`、`docs/evidence/3545/R1-second-doc-notify.txt`、`docs/evidence/3545/R2-registration-notify-unchanged.txt`、`docs/evidence/3545/R3-build-regression.txt`、`docs/evidence/3545/R4-docs.txt`、`docs/evidence/3545/evidence.json`、`docs/evidence/3545/pre-ready-3545.json`

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 驳回 `second_doc` 第二证件复审批次后，顾客「系统通知」收到「实名认证未通过，请重新采集」/「您的人脸核身审核未通过，请重新采集」，但人脸 registration 批次仍 pending、实名状态仍为待审核 |
| trigger | PC 后台 `/admin/face-review` 对 `kind=second_doc` 批次执行 approve/reject；`FaceReviewHandler.Review` 事务提交后进入通知块 |
| root cause | `backend/handlers/face_review.go:514-523` 通知分支只判断 `req.Action`，未按 `batch.Kind` 区分 `second_doc` 与 face 批次，导致第二证件复审批次复用「人脸核身/实名认证」文案 |
| test blind spot | 既有 `face_review_1791_test.go` 仅覆盖缺省 `registration` 批次通知文案；`face_second_doc_1924_test.go` 仅断言认证态/类型回退，未断言通知标题/正文；`id_verify_status` 派生已排除 `second_doc`（#3314），但通知文案仍复用同一分支 |
| same-class paths | `backend/handlers/face_review.go` 内 approve 与 reject 两条通知分支共用同一处无 `kind` 判断块；`identity_lifecycle.go` 的第二证件失效通知已使用第二证件文案且 `ntype=id_verify`，可复用作文案风格/类型兼容参照；`user_management_idcard.go` 的实名采集/证件照拒绝通知保持人脸实名语义不受影响 |
| fix layer | 在共享审核入口 `FaceReviewHandler.Review` 的通知块按 `batch.Kind == "second_doc"` 选择第二证件标题/正文，其余 `kind` 保持既有文案；不在前端做文案替换或判种 |
| red-green | 新增 `TestFaceReviewNotify3545_SecondDoc_*` 在旧代码下红灯（标题/正文仍是人脸核身且命中禁词，`N3545_SD_REJECT_TITLE=0` / `NO_FACE_COPY=0`），修复后转绿（10 个 token 全 1）；`TestFaceReviewNotify3545_Registration_*` 防回归保持绿灯 |
| prevention | 新增 handler 测试锁定 `second_doc` approve/reject 通知标题/正文、禁词负例、`ntype=id_verify` 兼容与状态不变式；同步 api.md/ui.md 通知契约，后续改动可见 |
| blast radius | 仅影响审核结果通知的标题/正文选择；事务内状态流转、审计快照、`reject_reason` 生成、`id_verify_status` 五态派生、其它 kind 文案均不变；无数据库/路由/前端变更 |
| semantics authority | **target_semantics**：`second_doc` 通知使用第二证件语义且不得声称人脸/实名结果；**historical_baseline**（旧的人脸文案）仅作为新增测试的禁词负例，不保留为兼容行为 |
| observability | 无新增埋点；回归信号为 handler 定向测试 token 与既有 face-review 测试；通知仍通过既有 `services.Notify` 写库 |
| rollback | 回滚 `backend/handlers/face_review.go` 的通知分支即可恢复旧文案（无数据/配置/迁移变更） |
| follow-ups | 无；`#3506` / `#3314` / `#3486` / `#3298` 仅作为上下文引用，不在本单扩展范围 |

### Workload

- Size: S
- Basis: 1 个生产 handler 文件（`face_review.go` 通知分支）+ 1 个新增 Go handler 测试 + 1 个 verify 脚本 + 2 个核心文档段落 + 4 条证据行；无迁移/API 结构/前端变更
- Confidence: high

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置（本轮只读核对） | 说明 |
|---|---|---|
| 通知分支现状 | `backend/handlers/face_review.go:514-523` | 仅按 `req.Action` 分支；无 `batch.Kind` 判断 |
| 第二证件审核语义 | `backend/handlers/face_review.go:330-335`、`:379-382`、`:417-427` | `second_doc` 只更新 `id_photo_other_verified`/批次状态，不改 `face_verified` |
| 驳回文案唯一源 | `backend/handlers/face_review.go:355-359`、`:549-574` | `rejectText = rejectReasonText(req.RejectCode, req.Reason)`，通知沿用 |
| 通知服务契约 | `backend/services/notification.go:18-40` | `Notify(db, tenantID, userID, ntype, title, content, refID, refType, action...)`；`type` 为字符串无 DB 枚举约束 |
| 第二证件通知兼容先例 | `backend/handlers/identity_lifecycle.go:140-145` | `ntype=id_verify` 已用于「第二证件已变更，需重新审核」 |
| 前端通知展示兼容 | `frontend-mobile/src/pages/Messages.jsx:9-19`、`:137` | 无 `id_verify` 键时回落「系统通知」，不依赖新增类型 |
| 既有测试基线 | `backend/handlers/face_review_1791_test.go:141-145,201-205`；`backend/handlers/face_second_doc_1924_test.go:57-92` | registration 通知标题断言、second_doc approve 状态断言 |
| 核心文档通知表 | `docs/spec/ui/ui.md:1127-1133`；`docs/spec/api/api.md:6004-6030` | 现在只覆盖人脸批次通知，无第二证件通知口径 |
| 测试夹具契约 | `backend/handlers/testfixtures/db.go:298-355`；`scripts/check-test-fixtures.sh` | 新增 handler 测试必须 `testfixtures.SetupTestDB(t)`，禁止裸连接/局部 DDL |

**差异核对与损坏输入拒绝**

- 通知只允许按 `batch.Kind` 分支，不允许前端按标题字符串 hack；`second_doc` 通知必须严格使用锁定标题/正文，且 `registration` 文案逐字不变。
- 通知 `type` 必须保持 `id_verify`、`ref_id=user_id`、`ref_type=user`；任何变更都视为破坏兼容 → R1/R2 判红。
- `rejectText` 原样作为原因后缀，不得截断/改写/丢结构化标签；`second_doc` reject 必须保留 `registration` pending 状态与 `face_verified=false`。
- 证据命令任一失败、token 缺失/取值不符、provenance 缺失 → `RESULT: FAIL`；Go 测试零用例（未真正执行）→ 判红（`scripts/go-test-guard.sh`）。
- 缺测试数据库/Go 工具链等基础设施错误 exit 2，不得以 SKIP 冒充 PASS。

**工具预检（盲区与手工步骤）**

- `scripts/verify-3545.sh` 仅运行定向 Go handler 测试与 `go build ./...`，不跑全量 `go test ./...`、前端构建或预生产验证（全量回归由批次 gate 承担）。
- handler 测试经 `heavy-run.sh --scope host` 单条命令锁执行；需真实测试库（同其它 handler 测试的 `POSTGRES_*` 默认值/环境），缺库视为基础设施错误。
- `verify_lib_finish` 按 `docs/evidence/3545/plan.md` 的 Evidence Contract 对账；R1/R2/R3/R4 顺序生成全部产物后再整体复跑一遍使末行转绿（幂等）。
- `WARN:CHECK_CAP dropped=...` 的未选中模块以内联最小步骤在 Analyze 上下文段逐项登记（`SKIP:CHECK_NOT_SELECTED`），不额外打开未选中模块文件。

## Decision Lock

| # | 决策 | Owner | 锁定条件 / 未锁定处理 |
|---|---|---|---|
| D1 | 通知类型继续使用 `ntype=id_verify`，不新增通知枚举、不改移动端 `typeConfig`、不做历史消息迁移 | Architect | 与 `identity_lifecycle.go` 既有第二证件通知一致，前端未知类型回落系统通知；若改为新 `ntype` 需另立 Issue 并同步前端与文档 |
| D2 | `second_doc` 文案锁定：approve 标题「第二证件审核已通过」/正文「您的第二证件已审核通过」；reject 标题「第二证件审核未通过，请重新提交」/正文「您的第二证件审核未通过，请重新提交。原因：`+rejectText` | Architect | 取自 Issue 期望「第二证件审核未通过/已通过」且不声称人脸/实名结果；若文案需调整由 Architect 更新本计划后实现，Developer 不得自行改字 |
| D3 | 其余 `kind`（`registration`、`identity`、历史空值）通知文案逐字保留现状 | Architect | Issue 仅要求 `second_doc` 改第二证件语义并保留 `registration`；扩大改动面会引入非本单回归风险 |
| D4 | `rejectText`/`reject_code` 五值枚举与标签文案不改，第二证件驳回原因沿用同一结构化文案 | Architect | Issue 明确「原因按结构化 rejectText」；其中个别标签/指引出现「身份证」字样属既有驳回码表口径，若要按证件类型拆文案需另立 Issue（Out of Scope） |
| D5 | 审计快照与数据库结构不变（快照已含 `kind=batch.Kind`，无需新增字段/迁移） | Architect | 现有 `audit_logs.details.kind` 已可区分批次类型；改动仅限通知标题/正文 |
| D6 | `WARN:CHECK_UNKNOWN_TAG status:todo`、`size:S` 登记为流程/规模标签（非任务特征标签）；`bug` 标签已触发 `## Bug Reflection Matrix` | Architect | selector 对非索引标签告警；在此显式登记，不静默忽略 |
| D7 | `[Core Update Required]`：同步 `docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 的第二证件通知口径；`## Core Update` 列出逐文档修改 | Architect | 核心文档属 AGENTS.md 清单；现有条款未规定 `second_doc` 文案，本次为补全定义而非破坏冲突 |
| D8 | 不新增路由/API 契约/前端代码；证据仅用 Go handler 定向测试 + `go build` + 静态文档断言 | Architect | 缺陷为后端通知文案分支；端点/请求/响应结构未变，`api-endpoint-check.sh` 无新增端点需登记 |

## Out of Scope

- 不修改 `rejectCodeText` / `reject_code` 五值标签与指引文案（含其中的「身份证」字样），不新增第二证件专属驳回码表。
- 不修改 `kind=registration` / `kind=identity` / 历史空 `kind` 的通知标题/正文。
- 不修改 `id_verify_status` 五态派生、`face_verified` 判定、`second_doc` 审核状态流转、`audit_logs` 快照结构或 `face_capture_batches` 表结构。
- 不新增通知类型枚举、前端页面/样式/`typeConfig` 映射，不修改 `notification` 模型或迁移。
- 不做历史通知回填、不修改预生产/生产数据，不执行部署或 `make release`。
- 不处理 #3506 / #3314 / #3486 / #3298 的其它行为（仅引用为上下文），不在本单扩展范围。

## Dependencies

无

*Model: deepseek/deepseek-flash*


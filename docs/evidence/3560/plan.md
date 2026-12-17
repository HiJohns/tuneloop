## Accepted Plan (Rev 1)

Issue: #3560 — [Follow-up][UX] PC 实名审核队列：新增「认证对象」纯文本列，移除「实名已采录」「第二证件未认证」标签，清理空素材待审行
Checks-Index: v1

Tags: code:go, code:js, doc, frontend-ux

> selector（唯一权威）：
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,enhancement,size:S" --files "backend/handlers/face_review.go,backend/handlers/user_onboarding.go,backend/main.go,backend/handlers/face_review_empty_3560_test.go,frontend-pc/src/pages/admin/face-review/index.jsx,scripts/verify-3560.sh,scripts/verify-3560.mjs,scripts/verify-3548.mjs,scripts/verify-3518.mjs,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/id-photos.md,docs/evidence/3560/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `enhancement` / `size:S`（流程/规模标签，非任务特征，登记于 Decision Lock D-9）；`WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤处理（见 `## Input Truth & Tool Preflight`）。本轮 `/analyze` 只读（`gh` / `git` / `grep` / `sed` / 源码阅读），未运行 go/npm/make/全量 pre-ready，未创建 worktree；渲染、构建与 Go 测试证据由 `/work` 在 heavy 结点生成。

> `[Core Update Required]`：本单同步核心文档 `docs/spec/api/api.md`（`GET /api/admin/face-review/queue` 空素材待审行过滤/撤回语义）与 `docs/spec/ui/ui.md`（PC 审核队列「认证对象」纯文本列、移除旧标签、空行不展示），以及用例文档 `docs/cases/id-photos.md`；详见 `## Core Update`。

## 现状核对（只读，baseline `origin/develop` @ `19fe25097`）

| # | 事实 | 位置 / 依据 |
|---|---|---|
| 1 | 队列页用户列在 `id_info_collected` 时显示「实名已采录」Tag；证件照片列在 `has_second_doc` 时显示「第二证件{已认证/未认证}」Tag；身份证复审行也会因用户存在第二证件而带「第二证件未认证」 | `frontend-pc/src/pages/admin/face-review/index.jsx:140-146`（用户列 Tag）、`:164-178`（照片列 Tag） |
| 2 | 队列列现为：用户 / 审核类型（#3548 Tag）/ 证件照片 / 自拍照 / 自拍视频 / 提交时间 / 操作；没有最左「认证对象」纯文本列 | `frontend-pc/src/pages/admin/face-review/index.jsx:135-251` |
| 3 | 后端 `Queue` 对 `status='pending'` 批次直接计数/分页返回，不校验用户是否仍有对应有效证件照；用户证件照被清空后 pending（`identity`/`second_doc`/`registration`）仍可能出现在队列/`total` 中 | `backend/handlers/face_review.go:153-211`；Owner 复测用户 `436591912` 两条 pending（identity 与 second_doc）无素材仍显示 |
| 4 | `DeleteIdPhoto` / `AdminDeleteIdPhoto` 删 second_doc（`side=other`）会拒绝 pending `second_doc`；删 front/back 仅在旧值非空（`primaryDeleted`）时经 `invalidatePrimaryIdentity` 拒绝非 `second_doc` pending；旧值已空时再次清除不会撤回异常 pending | `backend/handlers/user_onboarding.go:340-433`、`:619-720`；`backend/handlers/identity_lifecycle.go:58-109` |
| 5 | `PUT /api/users/me` 与 `PUT /api/admin/user-management/:id` 清空 front/back 时经 `invalidatePrimaryIdentity` + `requeueIdentityReview` 处理，已有测试覆盖非空旧值清空 | `backend/handlers/user_staff.go:2360-2440`、`backend/handlers/user_management.go:220-245`、`backend/handlers/id_photo_reset_3517_test.go` |
| 6 | 无 schema 变更需求：`users.id_photo_front/back/other` 与 `face_capture_batches.kind/status/reject_reason` 列均已存在；`resolveSelfieURL` 归一化/签名逻辑已存在 | `backend/models/models.go:61-71`、`backend/handlers/face_review.go:24-55,112-150` |
| 7 | 既有 #3548 弹窗标题/类型标签/照片分组由 `FaceReviewModals.jsx` + `faceReviewKind.js` 承担；#3560 要求「既有弹窗类型标题、照片分组不回退」 | `frontend-pc/src/components/FaceReviewModals.jsx:180-330`、`frontend-pc/src/utils/faceReviewKind.js:1-35` |
| 8 | #3548/#3518 真实 DOM harness 用 `[data-testid="queue-kind-label"]` 识别队列行，并断言行级标签为完整审核类型文案；新需求把队列行首列改为「认证对象」纯文本后，这两个既有断言/选择器必须同批翻转 | `scripts/verify-3548.mjs:139-223`、`scripts/verify-3518.mjs:131-133` |
| 9 | 既有断言依赖：`scripts/verify-3166.sh r5` 与 `scripts/verify-3548.sh r4` 均断言页面 `faceReviewKindLabel(` 接线计数=2；`faceReviewKind.test.mjs` 真值表保持不变 | `scripts/verify-3166.sh:260-295`、`scripts/verify-3548.sh:302-304`、`frontend-pc/tests/faceReviewKind.test.mjs:15-45` |
| 10 | 既有路由已注册且本单不改路由/新增端点：`GET /api/admin/face-review/queue`、`DELETE /api/user/id-photo`、`DELETE /api/admin/user-management/:id/id-photo`、`PUT /api/admin/user-management/:id` | `backend/main.go:381-385,510,821`；端点表校验见 Input Truth |

## 变更设计

### D1 后端队列过滤空素材 pending 行 + 存量清理（`backend/handlers/face_review.go`、`backend/main.go`）

- 在 `backend/handlers/face_review.go` 定义共享「有效素材」谓词/辅助：
  - `second_doc`：`users.id_photo_other` TrimSpace 后非空；
  - 其它 kind（`registration` / `identity` / 空或未知）：`users.id_photo_front` 或 `users.id_photo_back` TrimSpace 后至少一项非空；
  - 用户行不存在的孤儿 pending 批次视为无素材。
- `Queue` 的 `Count` 与 `Find` 共用同一过滤条件（`EXISTS (SELECT 1 FROM users u WHERE u.id = face_capture_batches.user_id AND (...))`），保证 `total` 与分页列表一致、不出现空待审行；仍保留 `platformDB`（零租户顾客可见，#1812 不回退）与既有 `user_id` 过滤/分页/排序/照片按 kind 分组/`latest_face_capture` 逻辑。
- 新增 `WithdrawEmptyPendingReviewBatches(db *gorm.DB) (int64, error)`（或等价命名）：幂等 `UPDATE face_capture_batches SET status='rejected', reject_reason='证件照缺失，审核申请已自动撤回', ... WHERE status='pending' AND <无有效素材或用户不存在>`，清理存量异常空行；返回 rows affected。
- 在 `backend/main.go` `database.BootstrapDatabase(db)` 成功后调用一次 `handlers.WithdrawEmptyPendingReviewBatches(db)`，失败写 `log.Printf` 告警不 panic（不静默吞错：日志包含 error）；成功且 `n>0` 打印撤回数量。无 DB DDL/迁移文件、无模型变更。
- 接口响应字段保持不变（`kind`/`id_photos`/`has_second_doc` 等）；空素材行不再返回。

### D2 删除/清空证件照时撤回对应 pending 申请（`backend/handlers/face_review.go`、`backend/handlers/user_onboarding.go`）

- 新增共享辅助 `withdrawPendingPhotoReviewBatches(tx *gorm.DB, userID, side string) error`（放在 `face_review.go` 或 `identity_lifecycle.go`，小函数、显式 error）：
  - `side == "other"` → 将该用户 `kind='second_doc' AND status='pending'` 批次置 `rejected`（reject_reason 保留既有/统一撤回原因）；
  - `side` 为 `front` / `back` → 将该用户 `kind IS DISTINCT FROM 'second_doc' AND status='pending'`（`registration`/`identity`）批次置 `rejected`；
  - 始终返回 error 给调用方，禁止吞错。
- `DeleteIdPhoto` 与 `AdminDeleteIdPhoto`：
  - `side == "other"` 的 pending `second_doc` 撤回统一走该辅助（放在事务内或保持现有等价更新，但必须无 error 吞掉；现有 `second document deleted` 行为与测试保持兼容）；
  - `side == "front"/"back"`：在既有 `invalidatePrimaryIdentity`（旧值非空时，reason 保持 `证件已变更，请重新采集` 不变）+ `requeueIdentityReview` 之后，**无条件**调用 `withdrawPendingPhotoReviewBatches(tx, userID, side)`，覆盖 `oldKey==""` 的重复清除/异常 pending；无论单删正面或反面，pending 身份证审核申请均被撤回。
- `PUT /api/users/me`（`UpdateCurrentUser`）与 `PUT /api/admin/user-management/:id`（`UserManagement.Update`）清空 front/back 的既有 `invalidatePrimaryIdentity` + `requeueIdentityReview` 行为保持；不修改非空旧值清空语义与 reason；本单不处理在租校验/确认文案（#3561）。
- 撤回后对应 pending 行不再出现在 `Queue`（status 已 rejected），同时 D1 过滤兜底。

### D3 PC 审核队列最左「认证对象」纯文本列 + 移除多余标签（`frontend-pc/src/pages/admin/face-review/index.jsx`）

- `columns` 最左侧新增 `认证对象` 列（置于「用户」之前），**纯文本**渲染（不使用 `Tag`、`Badge` 等标签控件）：
  - `kind === 'second_doc'`（经 `faceReviewKindLabel(record.kind) === '第二证件复审'` 判定）→ `第二证件`；其它（`registration`/`identity`/空/未知）→ `身份证`；
  - 以 `<Text data-testid="queue-review-target">...</Text>` 渲染；保持 `index.jsx` 中 `faceReviewKindLabel(` 接线计数=2（新列 1 处 + 历史列「批次」1 处），兼容既有 `verify-3166.sh r5` 与 `verify-3548.sh r4` 断言。
- 移除原「审核类型」Tag 列（其信息由纯文本「认证对象」承载，避免重复标签/多余标签；弹窗类型标题与类型标识保持 #3548 行为不回退）。
- 用户列：移除 `实名已采录` Tag，仅保留姓名与 `user_id`。
- 证件照片列：移除 `第二证件已认证/未认证` Tag（`has_second_doc` 条件块整体移除）；保留按 kind 分组后的 `id_photos` 列表与「无」占位；`data-testid="queue-id-photos"` 保留。
- 每行只对应其审核对象：身份证行不渲染任何第二证件信息/素材（`id_photos` 仅 front/back，行内无第二证件文字）；第二证件行仅展示第二证件照（`id_photos` 仅 other），自拍照片/自拍视频列继续显示「不适用」。
- 不改 `FaceReviewModals.jsx` 的弹窗标题/类型标签/照片分组/最近核身素材区块（#3518/#3548 不回退），不改 API 调用路径与载荷。

### D4 既有断言翻转与旧 harness 适配（`scripts/verify-3548.mjs`、`scripts/verify-3518.mjs`）

- `scripts/verify-3548.mjs`：
  - `visibleRows()` / `rowKindLabel()` 改用 `[data-testid="queue-review-target"]`（新纯文本列）；
  - 行识别与标签断言更新为：registration 行目标文本 `身份证`、second_doc 行目标文本 `第二证件`（`R2_ROW_KIND_DISTINCT` / `R2_REG_ROW_LABEL_OK` / `R2_SECOND_ROW_LABEL_OK` 语义相应改为目标文本断言，token 名/期望值仍为 1）；
  - 其余弹窗标题、类型标签、照片标签、旧通用标题零命中断言保持不变。
- `scripts/verify-3518.mjs`：`visibleRows()` 选择器改为 `[data-testid="queue-review-target"]`，其余 second_doc 弹窗断言不变。
- 不改 `scripts/verify-3166.sh` / `scripts/verify-3548.sh` 的 token 真值（页面 `faceReviewKindLabel(` 计数仍为 2），不改 `frontend-pc/tests/faceReviewKind.test.mjs` 既有断言。

### D5 证据 runner / DOM harness / 红绿实证（新增 `scripts/verify-3560.sh`、`scripts/verify-3560.mjs`）

- `scripts/verify-3560.sh`：支持 `r1|r2|r3|r4`；开头 `source scripts/verify-lib.sh`，provenance 用 `verify_lib_provenance 3560`，末尾 `verify_lib_finish 3560` 对账合同 token；产物仅写 `docs/evidence/3560/R*.txt`；重命令经 `heavy-run.sh --scope host`（只覆盖单条命令）；Go 测试经 `go-test-guard.sh` 防零用例。
  - `r1`：`cd backend && go test ./handlers -run '^TestFaceReviewEmptyPending3560$' -v -count=1 -timeout 10m`（测试环境变量沿用 `verify-3548.sh` 同款 `POSTGRES_*`/`TUNELOOP_TEST_DB=tuneloop_test_3560`/`GIN_MODE=release`）；从测试日志采集 `R1_EMPTY_FILTERED` / `R1_VALID_KEPT` / `R1_CLEANUP_REJECTED` / `R1_DELETE_FRONT_WITHDRAWN` / `R1_DELETE_OTHER_WITHDRAWN` / `R1_ADMIN_CLEAR_WITHDRAWN` 并断言；`R1_GO_TEST_EXIT` 断言 0。
  - `r2`：Node 22 `node scripts/verify-3560.mjs page`（esbuild 打包真实 `FaceReviewPage` + `MemoryRouter`，headless Chromium 渲染并点击行内「通过」「驳回」；fetch stub 返回同用户 `registration`（id_photos front/back、selfie、`has_second_doc=true`、`id_photo_other_verified=false`、`id_info_collected=true`）与 `second_doc`（id_photos other、selfie_urls=[]、`has_second_doc=true`、`id_photo_other_verified=false`）两条 pending）；采集 `R2_*` token；Chromium 缺失 exit 2 基础设施错误不降级 PASS。
  - `r3`：静态断言三份文档含 #3560 新口径且旧标签文案不在 UI/用例规范中，同时保留 #3548 既有文档关键词（`审核类型（#3548）`、`实名核身审核（身份证+人脸）`、`第二证件复审（仅第二证件照）`、`通过第二证件复审`、`驳回第二证件复审` 等，保证 `verify-3548.sh r3` 不回退）。
  - `r4`：Node 22 `node --test frontend-pc/tests/faceReviewKind.test.mjs` 与 `faceReviewCheck-3298.test.mjs`；ESLint（`frontend-pc/node_modules/eslint/bin/eslint.js`，对 `index.jsx` 统计 `no-undef` 与退出码）；`cd backend && go build ./...`；`cd frontend-pc && vite build`；`grep -o 'faceReviewKindLabel(' frontend-pc/src/pages/admin/face-review/index.jsx | wc -l` 断言 =2。
- `scripts/verify-3560.mjs`：真实 DOM harness（沿用 `verify-3548.mjs` 的 esbuild + Chromium `--dump-dom` + base64 result 模式），断言：
  1. 表头顺序首列为「认证对象」，后续列为 用户 / 证件照片 / 自拍照 / 自拍视频 / 提交时间 / 操作；表头不含「审核类型」。
  2. 同用户两行：registration 行首列为纯文本「身份证」（首列单元格内无 `.ant-tag`），second_doc 行首列为纯文本「第二证件」（无 `.ant-tag`），两行首列文本不同。
  3. 表格中不出现「实名已采录」「第二证件未认证」「第二证件已认证」文本；行内无 `queue-kind-label` 标签。
  4. registration 行文本不含「第二证件」，`queue-id-photos img` 数量=2；second_doc 行 `queue-id-photos img` 数量=1，自拍照片/自拍视频单元格显示「不适用」。
  5. 点击 second_doc「通过」：标题「通过第二证件复审」、类型标签「第二证件复审（仅第二证件照）」、照片仅 1 张且标签「第二证件照」；取消后点击 registration「通过」：标题「通过实名核身审核」、照片 2 张且标签「证件照正面」「证件照反面」；取消后点击 second_doc「驳回」：标题「驳回第二证件复审」；全程旧标题「通过核身申请」「驳回核身申请」零命中。
  6. `window.error`/unhandledrejection 计数=0。
- **红绿实证（强制随 /work 交付）**：
  - R1 红：在 fix commit 的临时 worktree 中把 `backend/handlers/face_review.go`（与 `user_onboarding.go` 若改动）临时还原为 baseline 版本（保留新测试文件），运行 `cd backend && go test ./handlers -run '^TestFaceReviewEmptyPending3560$' -count=1 -v`，期望 FAIL（空行未过滤/未撤回），输出存 `docs/evidence/3560/R1-red-defect.txt`。
  - R2 红：把 `frontend-pc/src/pages/admin/face-review/index.jsx` 临时还原为 baseline 版本（保留新 harness），运行 `node scripts/verify-3560.mjs page`，期望 FAIL（`R2_OLD_TAGS_ABSENT=0`、`R2_COLUMNS_OK=0` 或 target 缺失），输出存 `docs/evidence/3560/R2-red-defect.txt`。
  - 绿：fix commit 上 `bash scripts/verify-3560.sh r1` / `r2` 复跑 PASS（R1/R2 产物）。红绿产物必须放在 `docs/evidence/3560/` 并纳入提交。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（`GET /api/admin/face-review/queue` 章节 `:5941` 附近） | 只描述按 kind 分组的证件照与 `latest_face_capture`，未说明空素材待审行过滤/撤回 | 新增「**空素材待审过滤（#3560）**」：队列只返回有有效素材的 pending 批次——`second_doc` 需 `id_photo_other` 非空；`registration`/`identity` 需 `id_photo_front` 或 `id_photo_back` 非空；无有效素材或用户不存在的 pending 不返回且不计入 `total`；删除/清空对应证件照后该 pending 申请撤回（置 `rejected`），启动时幂等清理存量异常空行；保留 #3548 分组段落与既有端点路径/响应字段 | 外部契约语义变化：队列结果集合与 `total` 过滤空行，前端/审计必须依据 API 文档 |
| `docs/spec/ui/ui.md`（§2.6.2c `:1070` 附近、§2.21.2 `:1939` 附近） | 写有 #3548 独立「审核类型」Tag 列、用户列「实名已采录」Tag、照片列「第二证件未认证」Tag | §2.6.2c 新增「**认证对象（#3560）**」：队列最左「认证对象」纯文本列（`second_doc` →「第二证件」，`registration`/`identity` →「身份证」，不用 Tag/不加多余标签）；移除「实名已采录」「第二证件未认证/已认证」以及原「审核类型」Tag 列；每行只展示本对象素材（身份证行无第二证件信息/素材，第二证件行仅第二证件照 + 对应素材）；队列不展示无有效素材的空待审行；保留 #3548 弹窗标题/照片分组/类型标签与 #3518 第二证件弹窗素材（并保留 `审核类型（#3548）` 历史词表关键词供既有 runner 断言）；§2.21.2 补 #3560 同口径引用 | 把 Owner 明确方案写成可判定 UI 契约，消除误导标签与空行 |
| `docs/cases/id-photos.md`（`kind` 词表与审核队列小节 `:511` 附近） | 只记 #3548 审核类型列与照片分组，未记认证对象纯文本列/旧标签移除/空素材过滤 | 在「审核队列类型区分与照片分组（#3548）」之后新增「**审核队列认证对象与空素材清理（#3560）**」：最左「认证对象」纯文本（身份证/第二证件）、表格无「实名已采录」「第二证件未认证」标签、身份证行无第二证件信息/素材、第二证件行仅第二证件照与对应素材；证件照删除/清空撤回对应 pending 申请；队列不展示空素材待审行；保留 #3548 弹窗/照片分组口径 | 用例覆盖 Owner 2026-12-17 复测路径与可判定期望，防止回归 |

## 被翻转的既有断言

| 文件:位置 | 旧断言 | 新期望 | 理由 |
|---|---|---|---|
| `scripts/verify-3548.mjs:139-142,207-223` | 用 `[data-testid="queue-kind-label"]` Tag 识别行；registration 行标签 =「实名核身审核（身份证+人脸）」、second_doc 行标签 =「第二证件复审（仅第二证件照）」 | 选择器改 `[data-testid="queue-review-target"]`；registration 行目标文本 =「身份证」、second_doc 行目标文本 =「第二证件」；弹窗标题/类型标签/照片分组断言不变 | #3560 明确把队列行首列改为「认证对象」纯文本并移除「审核类型」Tag 列；弹窗词表仍保留 |
| `scripts/verify-3518.mjs:131-133` | `visibleRows()` 用 `[data-testid="queue-kind-label"]` 选行 | 改 `[data-testid="queue-review-target"]` | 队列列 testid 改名/迁移；second_doc 弹窗断言不变 |

不翻转的断言：`frontend-pc/tests/faceReviewKind.test.mjs`（`KIND_IDENTITY_LABEL` / `KIND_SECOND_DOC_LABEL` / `KIND_DEFAULT_LABEL` 与 #3548 标题真值表不变）；`scripts/verify-3166.sh r5` 与 `scripts/verify-3548.sh r4` 的页面 `faceReviewKindLabel(` 接线计数=2 保持；`scripts/verify-3298.mjs` / `verify-3519.mjs` 弹窗夹具不变；`scripts/verify-3548.sh r3` 文档关键词通过#3560 文档中保留的 #3548 词表继续满足。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端空素材待审行过滤（列表+total 一致）+ 存量清理函数 + 删除/清空证件照撤回 pending | `backend/handlers/face_review.go`、`backend/handlers/user_onboarding.go`、`backend/main.go`、`backend/handlers/face_review_empty_3560_test.go` | `bash scripts/verify-3560.sh r1`（`GET /api/admin/face-review/queue` + `DELETE /api/user/id-photo` + `PUT /api/admin/user-management/:id` + `WithdrawEmptyPendingReviewBatches` handler 级测试） | 用户证件照为空但存在 pending `identity`/`second_doc`；另有有效 front/back 的合法 pending；删除 front/other 与管理员清空 front 时 | backend Go handler / testfixtures PostgreSQL | 空素材行不出现在队列且 total 仅计合法行；存量空行清理函数拒绝空 pending；删除 front 撤回 identity/registration pending 并保留 second_doc；删除 other 撤回 second_doc 并保留人脸 pending；管理员清空 front 撤回 pending；Go 测试 exit 0 | `bash scripts/verify-3560.sh r1` → `docs/evidence/3560/R1-backend-filter-withdraw.txt` |
| R2 PC 审核队列最左「认证对象」纯文本列、移除旧标签、每行仅本对象素材、弹窗不回退（真实 DOM 渲染与点击） | `frontend-pc/src/pages/admin/face-review/index.jsx`、`scripts/verify-3560.mjs` | `bash scripts/verify-3560.sh r2`（esbuild 打包真实页面 + headless Chromium `MemoryRouter` + fetch stub） | 同用户 `registration`（front/back+selfie，`id_info_collected=true`，`has_second_doc=true`）与 `second_doc`（other，selfie 空）两条 pending；点击通过/驳回 | PC / Chromium 真实 DOM（`/face-review`） | 表头首列「认证对象」且无「审核类型」；registration 首列纯文本「身份证」无 Tag、行内无「第二证件」；second_doc 首列纯文本「第二证件」无 Tag、照片 1 张、自拍列「不适用」；全表无「实名已采录」「第二证件未认证/已认证」；弹窗标题/类型标签/照片分组保持 #3548；旧通用标题零命中；`R2_RENDER_ERRORS=0` | `bash scripts/verify-3560.sh r2` → `docs/evidence/3560/R2-pc-queue-target.txt` |
| R3 核心/用例文档同步（认证对象列、旧标签移除、空素材过滤/撤回、保留 #3548 弹窗口径） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3560.sh r3` | fix commit 后干净工作树 | docs（Markdown 静态断言） | api.md 含空素材过滤/撤回条款；ui.md 含「认证对象」纯文本列与旧标签/空行条款；cases.md 含 #3560 用例小节；ui/cases 中不把「实名已采录」「第二证件未认证」作为队列展示标签；#3548 既有文档关键词仍保留 | `bash scripts/verify-3560.sh r3` → `docs/evidence/3560/R3-docs.txt` |
| R4 既有 Node 纯函数测试 + ESLint + Go/PC build + kind 接线计数回归；旧 harness 适配 | `frontend-pc/src/pages/admin/face-review/index.jsx`、`scripts/verify-3548.mjs`、`scripts/verify-3518.mjs`、`scripts/verify-3560.sh` | `bash scripts/verify-3560.sh r4` | fix commit 后干净工作树（Node 22；Go 构建；Vite build） | backend build + PC ESLint/build + Node tests | `faceReviewKind.test.mjs` 与 `faceReviewCheck-3298.test.mjs` exit 0；`index.jsx` ESLint `no-undef=0` 且 exit 0；`cd backend && go build ./...` exit 0；PC `vite build` exit 0；`index.jsx` 中 `faceReviewKindLabel(` 接线计数=2 | `bash scripts/verify-3560.sh r4` → `docs/evidence/3560/R4-regression-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `testfixtures.SetupTestDB` 真实测试库：用户 A 无证件照 + pending `identity` 与 `second_doc`；用户 B front/back 非空 + pending `registration`；用户 C front/back/other 非空 + pending `registration` 与 `second_doc`；随后 DELETE front/other 与 PUT admin user-management 清空 front | `bash scripts/verify-3560.sh r1`（`FaceReviewHandler.Queue`、`UserOnboardingHandler.DeleteIdPhoto`、`UserManagementHandler.Update`、`WithdrawEmptyPendingReviewBatches`） | `docs/evidence/3560/R1-backend-filter-withdraw.txt`（文本：provenance + token + `RESULT: PASS`） | `R1_EMPTY_FILTERED=1`；`R1_VALID_KEPT=1`；`R1_CLEANUP_REJECTED=1`；`R1_DELETE_FRONT_WITHDRAWN=1`；`R1_DELETE_OTHER_WITHDRAWN=1`；`R1_ADMIN_CLEAR_WITHDRAWN=1`；`R1_GO_TEST_EXIT=0`；末行 `RESULT: PASS` | 去掉队列空素材过滤 → 用户 A 两条 pending 返回、total 变 3，`R1_EMPTY_FILTERED=0`；去掉删除撤回 helper → `R1_DELETE_FRONT_WITHDRAWN=0`/`R1_DELETE_OTHER_WITHDRAWN=0`；清理函数 no-op → `R1_CLEANUP_REJECTED=0` |
| R2 | esbuild 打包真实 `FaceReviewPage` + `MemoryRouter`；fetch stub 返回 `total=2` 队列：同用户 `registration`（id_photos=[front,back]，selfie_urls=[selfie.jpg]，`id_info_collected=true`，`has_second_doc=true`，`id_photo_other_verified=false`）与 `second_doc`（id_photos=[other]，selfie_urls=[]，`has_second_doc=true`）；点击行内「通过」「驳回」读真实 DOM | `bash scripts/verify-3560.sh r2`（`node scripts/verify-3560.mjs page` → headless Chromium 渲染 `/face-review` 生产页面组件） | `docs/evidence/3560/R2-pc-queue-target.txt` | `R2_COLUMNS_OK=1`；`R2_REG_TARGET_OK=1`；`R2_SECOND_TARGET_OK=1`；`R2_OLD_TAGS_ABSENT=1`；`R2_REG_NO_SECOND=1`；`R2_REG_ROW_PHOTOS=2`；`R2_SECOND_ROW_PHOTOS=1`；`R2_SECOND_SELFIE_NA=1`；`R2_MODAL_TITLES_OK=1`；`R2_MODAL_PHOTOS_OK=1`；`R2_RENDER_ERRORS=0`；末行 `RESULT: PASS` | 保留「实名已采录」或「第二证件未认证」Tag → `R2_OLD_TAGS_ABSENT=0`；新列用 Tag 渲染或不在最左 → `R2_COLUMNS_OK=0`/`R2_REG_TARGET_OK=0`；registration 行渲染第二证件 Tag → `R2_REG_NO_SECOND=0`；移除弹窗类型标题/照片分组 → `R2_MODAL_TITLES_OK=0`/`R2_MODAL_PHOTOS_OK=0`；渲染抛错 → `R2_RENDER_ERRORS>0` |
| R3 | 仓库内 `docs/spec/api/api.md` + `docs/spec/ui/ui.md` + `docs/cases/id-photos.md` 真身；脚本 grep 断言 | `bash scripts/verify-3560.sh r3` | `docs/evidence/3560/R3-docs.txt` | `R3_API_EMPTY_FILTER=1`；`R3_UI_TARGET_COL=1`；`R3_CASES_TARGET_NOTE=1`；`R3_OLD_TAGS_ABSENT=1`；`R3_LEGACY_3548_DOC=1`；末行 `RESULT: PASS` | 删 api.md #3560 条款 → `R3_API_EMPTY_FILTER=0`；删 ui.md 认证对象条款 → `R3_UI_TARGET_COL=0`；删 cases #3560 小节 → `R3_CASES_TARGET_NOTE=0`；把「实名已采录」写回 ui.md 规范 → `R3_OLD_TAGS_ABSENT=0`；删 #3548 历史词表 → `R3_LEGACY_3548_DOC=0` |
| R4 | fix commit 后干净工作树；Node 22 运行 2 个既有纯函数测试；ESLint 对 `index.jsx`；Go 模块 `backend`；PC Vite build；页面接线 grep | `bash scripts/verify-3560.sh r4` | `docs/evidence/3560/R4-regression-build-lint.txt` | `R4_KIND_NODE_TEST_EXIT=0`；`R4_CHECK_NODE_TEST_EXIT=0`；`R4_ESLINT_UNDEF=0`；`R4_ESLINT_EXIT=0`；`R4_GO_BUILD_EXIT=0`；`R4_PC_BUILD_EXIT=0`；`R4_KIND_PAGE_WIRED=2`；末行 `RESULT: PASS` | 注入未定义变量 → `R4_ESLINT_UNDEF` 非 0；破坏 JSX/Go 语法 → 构建 exit 非 0；删页面 kind 接线之一 → `R4_KIND_PAGE_WIRED`≠2；破坏既有 node 断言 → 测试 exit 非 0 |

### Assertions

- **provenance**：每份合同产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3560`）；`dirty=true` 无效。
- **对账**：token 唯一来源为本计划 `### Evidence Contract`；`verify_lib_finish 3560` 调用 `scripts/contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **用户面语义**：队列最左列头逐字「认证对象」，行值为纯文本「身份证」/「第二证件」；表格 DOM 中「实名已采录」「第二证件未认证」「第二证件已认证」零命中；弹窗标题保留「通过第二证件复审」「通过实名核身审核」「驳回第二证件复审」；旧通用标题「通过核身申请」「驳回核身申请」零命中。
- **目标端范围**：只改 PC 平台审核页与后端队列/删除逻辑，不涉及 `frontend-mobile`/weapp 页面；无 weapp 原生 HTML 探针行。
- **红绿实证**：`docs/evidence/3560/R1-red-defect.txt`（baseline 后端 + 新测试 FAIL）与 `docs/evidence/3560/R2-red-defect.txt`（baseline 页面 + 新 harness FAIL）必须随 fix commit 提交，并在 Work Summary 给出红→绿关键输出；只有绿产物不得 ready。
- **negative（全局）**：产物出现未带 `-run` 的全量 `go test` 行或 `FULL_SUITE_EXIT=` 或全量 `npm run smoke` 输出 → pre-ready P20 判红；本单后端只跑定向 `-run '^TestFaceReviewEmptyPending3560$'`，前端只跑既有 node 纯函数测试 + 单次 PC build。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3560.sh r1` | `docs/evidence/3560/R1-backend-filter-withdraw.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_EMPTY_FILTERED=1` `R1_VALID_KEPT=1` `R1_CLEANUP_REJECTED=1` `R1_DELETE_FRONT_WITHDRAWN=1` `R1_DELETE_OTHER_WITHDRAWN=1` `R1_ADMIN_CLEAR_WITHDRAWN=1` `R1_GO_TEST_EXIT=0` | 7 个 token 取上述值 | 去掉空素材过滤 → `R1_EMPTY_FILTERED=0`；去掉删除/清空撤回 → `R1_DELETE_FRONT_WITHDRAWN=0`/`R1_DELETE_OTHER_WITHDRAWN=0`/`R1_ADMIN_CLEAR_WITHDRAWN=0`；清理 no-op → `R1_CLEANUP_REJECTED=0`；Go 断言失败 → `R1_GO_TEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3560.sh r2` | `docs/evidence/3560/R2-pc-queue-target.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_COLUMNS_OK=1` `R2_REG_TARGET_OK=1` `R2_SECOND_TARGET_OK=1` `R2_OLD_TAGS_ABSENT=1` `R2_REG_NO_SECOND=1` `R2_REG_ROW_PHOTOS=2` `R2_SECOND_ROW_PHOTOS=1` `R2_SECOND_SELFIE_NA=1` `R2_MODAL_TITLES_OK=1` `R2_MODAL_PHOTOS_OK=1` `R2_RENDER_ERRORS=0`（esbuild + Chromium 真实 DOM） | 11 个 token 取上述值 | 保留旧标签 → `R2_OLD_TAGS_ABSENT=0`；新列用 Tag/不在最左 → `R2_COLUMNS_OK=0`/`R2_REG_TARGET_OK=0`；身份证行出现第二证件 → `R2_REG_NO_SECOND=0`；弹窗回退 → `R2_MODAL_TITLES_OK=0`/`R2_MODAL_PHOTOS_OK=0`；渲染抛错 → `R2_RENDER_ERRORS>0` | dev |
| R3 | `bash scripts/verify-3560.sh r3` | `docs/evidence/3560/R3-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_API_EMPTY_FILTER=1` `R3_UI_TARGET_COL=1` `R3_CASES_TARGET_NOTE=1` `R3_OLD_TAGS_ABSENT=1` `R3_LEGACY_3548_DOC=1` | 5 个 token 取上述值 | 删 api.md #3560 条款 → `R3_API_EMPTY_FILTER=0`；删 ui.md 认证对象条款 → `R3_UI_TARGET_COL=0`；删 cases #3560 小节 → `R3_CASES_TARGET_NOTE=0`；ui.md 保留「实名已采录」展示规范 → `R3_OLD_TAGS_ABSENT=0`；删 #3548 历史词表 → `R3_LEGACY_3548_DOC=0` | dev |
| R4 | `bash scripts/verify-3560.sh r4` | `docs/evidence/3560/R4-regression-build-lint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R4_KIND_NODE_TEST_EXIT=0` `R4_CHECK_NODE_TEST_EXIT=0` `R4_ESLINT_UNDEF=0` `R4_ESLINT_EXIT=0` `R4_GO_BUILD_EXIT=0` `R4_PC_BUILD_EXIT=0` `R4_KIND_PAGE_WIRED=2` | 7 个 token 取上述值 | 注入未定义变量 → `R4_ESLINT_UNDEF` 非 0；语法错误 → 构建 exit 非 0；删页面 kind 接线 → `R4_KIND_PAGE_WIRED`≠2；破坏既有 node 断言 → 测试 exit 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3560/R1-backend-filter-withdraw.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3560/R2-pc-queue-target.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3560/R3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3560/R4-regression-build-lint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3560/pre-ready-3560.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | batch | 定向 Go handler 测试（`-run '^TestFaceReviewEmptyPending3560$'`）真实 testfixtures PostgreSQL：空素材过滤/total、存量清理、删除/清空撤回 |
| R2 | render | esbuild 打包真实 PC 页面 + headless Chromium `MemoryRouter` + fetch stub 的真实 DOM 渲染与点击 |
| R3 | static | 三份文档契约 grep 断言 + 旧标签展示规范移除 + #3548 历史关键词保留 |
| R4 | build | Node 22 纯函数测试 + ESLint no-undef/exit + Go build + PC vite build + 页面接线计数 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 核对方式（只读） |
|---|---|---|
| 队列 handler 现状 | `backend/handlers/face_review.go:153-211` | 源码阅读（origin/develop @ 19fe25097）：`Count`/`Find` 只按 `status='pending'` 过滤，无有效素材校验 |
| 删除/清空路径 | `backend/handlers/user_onboarding.go:340-433,619-720`、`backend/handlers/identity_lifecycle.go:58-109`、`backend/handlers/identity_requeue.go:20-72`、`backend/handlers/user_staff.go:2280-2440`、`backend/handlers/user_management.go:160-245` | 源码阅读：确认 second_doc 删除撤回、front/back 旧值非空撤回与旧值空缺口；无 schema 变更 |
| 启动入口 | `backend/main.go:1075-1090`（`InitDB` + `BootstrapDatabase`） | 源码阅读：确认可在 BootstrapDatabase 后调用幂等库存量清理，不新增迁移文件 |
| 批次模型 | `backend/models/models.go:61-71`（`Status`/`Kind`/`RejectReason`/`SubmittedAt`） | 源码阅读：`kind` 默认 `registration`，涵盖 `registration`/`second_doc`/`identity` |
| PC 页面现状 | `frontend-pc/src/pages/admin/face-review/index.jsx:135-251`、`frontend-pc/src/components/FaceReviewModals.jsx:180-330`、`frontend-pc/src/utils/faceReviewKind.js:1-35` | 源码阅读：确认旧 Tag 位置、列顺序、`faceReviewKindLabel(` 接线 2 处、弹窗标题/照片分组逻辑 |
| 既有验证面 | `frontend-pc/tests/faceReviewKind.test.mjs`、`frontend-pc/tests/faceReviewCheck-3298.test.mjs`、`scripts/verify-3166.sh r5`、`scripts/verify-3548.mjs`、`scripts/verify-3518.mjs`、`scripts/verify-3548.sh` | 读取并确认被翻转断言仅 `verify-3548.mjs` 行标签与 `verify-3518.mjs` 行选择器；其余保持 |
| 文档权威 | `docs/spec/api/api.md:5930-5990`、`docs/spec/ui/ui.md:1063-1090,1939-1955`、`docs/cases/id-photos.md:506-540` | 读取并定位需新增 #3560 条款与旧标签规范位置 |
| 端点权威 | `backend/main.go:381-385,510,821` | `bash scripts/api-endpoint-check.sh --extract` 输出含下列 METHOD/path |
| 证据 runner 约定 | `scripts/verify-lib.sh`、`scripts/verify-3548.sh`、`scripts/verify-3519.sh`、`scripts/contract-tokens.sh`、`scripts/go-test-guard.sh` | 复用 `verify_lib_provenance`/`verify_lib_finish`/`verify_lib_emit`/`gtg_verify_log`；新 runner 必须 `source scripts/verify-lib.sh` 并 `verify_lib_finish 3560` |

**端点表（Endpoint Table Rule）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/admin/face-review/queue` | `backend/main.go:381`（`--extract` 可复现） | 修改待审列表按有效素材过滤（列表与 total 一致）；前端调用不变 |
| `DELETE /api/user/id-photo` | `backend/main.go:821`（`--extract` 可复现） | 删除证件照时撤回对应 pending 申请；请求/响应契约不变 |
| `DELETE /api/admin/user-management/:id/id-photo` | `backend/main.go:510`（`--extract` 可复现） | 管理员删除证件照时撤回对应 pending 申请；契约不变 |
| `PUT /api/admin/user-management/:id` | `backend/main.go`（`PUT /api/admin/user-management/:id`，`--extract` 可复现） | 管理员清空 front/back 时既有 invalidation/requeue 撤回 pending；契约不变 |

**差异核对与损坏输入拒绝**

- 开工先 `git fetch origin --prune` 并确认 `backend/handlers/face_review.go`、`backend/handlers/user_onboarding.go`、`backend/main.go`、`frontend-pc/src/pages/admin/face-review/index.jsx`、三份文档与三份旧 harness 相对 `origin/develop` 无他人同改；若已有相同修复落地 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh`，不覆盖。
- 空值处理：`users.id_photo_*` 为 NULL/空串/仅空白时均视为无素材；`kind` 空/未知按 `registration` 处理；`id_photos` 在无素材时返回空数组/缺省，前端已用 `(record.id_photos || [])` 防御；`Queue` 用户行不存在时跳过且不报错；`WithdrawEmptyPendingReviewBatches` 在无匹配行时返回 0 且不报错。
- 幂等性：启动清理函数可重复执行；`DELETE /api/user/id-photo?side=front` 对已空字段/已无 pending 用户重复调用成功且不产生额外撤销/通知（保留既有 handler 语义）；空素材清理不触碰 `approved`/`rejected` 批次。
- `resolveSelfieURL` 历史双前缀归一化与 OSS 签名逻辑不得绕过（沿用现有调用）。
- PC 页面 `record.kind` 为 null/未知时「认证对象」返回「身份证」；`record` 为 null 时弹窗标题/类型标签安全返回 registration 文案；不新增 API 调用。
- Node 22 解析沿用 `verify-3548.sh` 的 nvm v22 探测；PC 构建与 esbuild 需 `frontend-pc/node_modules`（worktree 缺失时按既有做法从主树软链）。
- **工具预检**：写 runner 前 `bash scripts/contract-tokens.sh --plan docs/evidence/3560/plan.md --checklist`；`--lint-plan` 必须先通过；`bash -n scripts/verify-3560.sh` 语法预检；`node --check scripts/verify-3560.mjs`；Chromium 缺失时 harness exit 2 + `CHROMIUM_NOT_FOUND`，不得当 PASS；Go 测试经 `go-test-guard.sh` 防零用例假绿；`bash scripts/api-endpoint-check.sh --check docs/evidence/3560/plan.md` 应 `UNKNOWN=0`。
- **数据链路契约**：Contract B（Egress）——`Queue` 响应字段形状与前端消费路径不变（`id_photos` 仍 `[]string`，`kind`/`has_second_doc`/`id_info_collected` 字段保留仅前端不渲染旧 Tag）；Contract S（结构性契约兼容性）——无结构性格式变更、无 DB 迁移/回填；旧/新行为判别点 = pending 批次的有效素材（按 `kind` 取 users 列），存量异常行读取时被过滤且启动幂等清理，正向（旧数据 → 新代码）无需数据迁移、反向（旧代码 → 新数据）仅丢失过滤能力，不存在不可逆点。
- **静态扫描盲区与内联步骤**：
  - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：PC 审核页入口 `/face-review` 由 `App.jsx:765` `ProtectedRoute` 门控（sysPermBits 18）；角色=平台员工/系统管理员；操作=通过/驳回既有按钮；新列/旧标签移除/弹窗不回退由 R2 真实 DOM 渲染并点击验证；PC 非 weapp 无原生 HTML 探针行）。
  - `SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：PC 页面既有中文文案约定；新增「认证对象」「身份证」「第二证件」中文标签，无多语言分支/机器名）。
  - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：新辅助函数显式返回 error，调用方处理/日志不吞错；无外部 API 调用链改动）。
  - `SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无模型/DDL/迁移/新列；仅对既有 `face_capture_batches.status/reject_reason` 行做幂等 UPDATE，无需 `defaultMigrationArtifacts` 登记）。
  - `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：无 `frontend-mobile` 改动；PC 以 R2 真实 Chromium DOM 渲染为 UI 证据）。
  - `SKIP:CHECK_NOT_SELECTED ux-walkthrough`（内联：角色=平台审核员；入口=`/face-review` 待审核 Tab；状态=同用户 `registration` + `second_doc` 两条 pending；操作=通过/驳回；控件=行内按钮 + 弹窗；R2 点击验证可见文本/照片数量；Verdict：REACHABLE）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 队列以「认证对象」纯文本列取代原「审核类型」Tag 列（最左列），不放两个重复概念 | Architect（本单） | Issue 期望第 1/2 条明确：最左新增纯文本「认证对象」（身份证/第二证件），移除表格中的「实名已采录」「第二证件未认证」等标签，不加其他多余标签；保留 #3548 弹窗标题/类型标签/照片分组不回退 | 若需同时保留「审核类型」Tag 列 → 与「不加多余标签」冲突，须 Owner 新口径再改计划 |
| D-2 「认证对象」取值 `second_doc`→第二证件，其余（registration/identity/空/未知）→身份证 | Architect（本单） | Issue 期望「直接用纯文本说明是「身份证」还是「第二证件」」；审核对象是证件而非流程阶段；弹窗标题仍区分注册核身/身份证复审/第二证件复审 | 若要求 identity 显示其他文案 → 需 Owner 明确，回 Architect 改计划与测试 |
| D-3 有效素材判定：second_doc 需 `id_photo_other` 非空；registration/identity 需 front 或 back 至少一项非空 | Architect（本单） | Owner 反馈空素材待审行（identity 与 second_doc 均无证件照）；队列单行对应对象，无证件照即无东西可审；保留既有 #1791 测试登记仅 front 照片的 fixture 兼容与「删除单面即撤回」写入侧更严格规则 | 若要求 registration 必须 front+back 齐全才展示 → 需同步改 #1791 既有 fixture 断言，回 Architect 评估 |
| D-4 写入侧单面删除/清空即撤回对应 pending（front/back 撤回所有非 second_doc pending；other 撤回 second_doc pending）；在租校验/确认文案不属本单 | Architect（本单） | Issue 第 4 条写「与证件删除规则一致，见 #3561」；#3561 独立 Issue 承载在租禁止删除、按状态确认文案、第二证件确认文案等完整规则；本单只保证删除/清空后 pending 撤回与队列不残留 | 若 /work 需实现 #3561 规则 → 走 `root_cause: scope_change` 或等 #3561 独立执行，不静默扩面 |
| D-5 存量异常空行用「读取过滤 + 启动幂等清理函数」双保险，不新增数据迁移文件 | Architect（本单） | 无 DDL/新列；启动时在 BootstrapDatabase 后执行幂等 UPDATE 将空 pending 置 rejected；Queue COUNT/FIND 同时过滤确保列表与 total 一致；避免数据迁移不可逆/版本冲突 | 若要求改库存量以 DB migration 形式发布 → 回 Architect 另立迁移与工件登记步骤 |
| D-6 UI 证据使用真实 Chromium DOM（esbuild 打包生产页面 + MemoryRouter + fetch stub），不得只 grep/构建 | Architect（本单） | `frontend-pc` 无 jsdom/vitest；沿用 #3298/#3519/#3548 harness；R2 断言表头/首列纯文本/旧标签零命中/行素材隔离/弹窗不回退 | Chromium 缺失 → exit 2 基础设施错误，不降级为静态 PASS |
| D-7 全量 gate 归属 | Architect（本单） | `Gate Scope: local` + `Gate-Board: #2450`（OPEN，含 `type:batch`）；行级只跑定向 Go handler 测试、node 纯函数测试、ESLint、Go build、PC build | 若 #2450 关闭 → 重新确认看板后再 accept |
| D-8 未知标签与选择器说明 | Architect（本单） | `WARN:CHECK_UNKNOWN_TAG status:todo/enhancement/size:S` 为流程/规模标签非任务特征；实际任务特征 `code:go`/`code:js`/`frontend-ux`/`doc`，已选 5 模块（baseline 3 + api-path-check + contract-check） | 不阻塞；后续新增标签按 selector 重选模块 |
| D-9 不涉及的文档/平台 | Architect（本单） | 不改 `docs/spec/permissions.md` / `docs/cases/h5-weapp-differences.md`（无权限/H5/weapp 差异）；不改 `FaceReviewModals.jsx` 弹窗组件、不改后端审核提交/通知逻辑（#3545/#3562 独立） | 若发现 #3562 类型展示需同步 → 留待 #3562，不扩本单 |

## Out of Scope

- **证件照删除规则完整改造（在租禁止删除、按认证状态确认文案、第二证件删除重置/文案统一等）**：属 #3561，本单不做在租校验/文案/移动端提示改动。
- **第二证件类型选择与审核弹窗展示用户所选类型/用户提交视频**：属 #3562（本单保留 #3518 现有最近核身素材区块与 #3548 弹窗标题/照片分组不回退）。
- **后端审核提交 `POST /api/admin/face-review/:batchId` 载荷/通知文案逻辑、审核历史页字段**：不改。
- **移动端/H5/weapp 页面与 `frontend-mobile`**：本单仅 PC 审核队列与后端队列/删除撤回逻辑。
- **新增 DB 迁移/DDL/新列/数据回填脚本**：无 schema 变更；存量空行由启动幂等清理 + 读取过滤处理。
- **全量 `go test ./...` / 全量前端套件**：由 Gate-Board #2450 批次 gate 承担（D-7）。
- **真机/预生产观感与 Ops 回评**：本单以 Chromium DOM + 构建/测试证据验证；部署侧复核按 ops-followup 流程另行处理，不在本单创建 bare `waitForConfirm` Issue。

## Dependencies

- none（无前置 Issue；不拆分：后端空素材过滤/撤回与前端认证对象列/旧标签移除/文档属同一展示与数据一致性契约，拆开会产生「队列仍有空行/旧标签」或「已过滤但前端仍标错对象」中间态）。

协调说明（非前置依赖）：本单先提供 pending 撤回辅助与空行过滤，证件删除规则单后续扩展在租校验与确认文案时复用本单辅助（详见 Decision Lock D-4）。

## Replay Availability

- 本单证据全部为仓库内可复跑：R1 为 `backend/handlers/face_review_empty_3560_test.go` 的定向 Go 测试（`testfixtures.SetupTestDB` 真实测试库，不依赖预生产/真实业务数据）；R2 为 esbuild 打包真实 PC 页面 + headless Chromium 的 DOM 渲染（fetch stub 内联于 `scripts/verify-3560.mjs`，确定性可读）；R3 为文档静态 grep；R4 为 Node 22 纯函数测试 + ESLint + Go build + PC vite build；红绿实证为同一测试在 baseline 源码上的失败输出与 fix 版本通过输出。不需要 session / `.rpt` / `.dat` 回放，不依赖真机或外部服务；产物全部为文本（每文件 < 1 MiB），无需 Seafile。
- 复跑命令：`for r in r1 r2 r3 r4; do bash scripts/verify-3560.sh $r; done`（首遍若 Evidence 产物尚未落盘由 `verify_lib_finish` 对账时报 MISS，落盘后复跑通过）。

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450
- 行级只跑定向 Go handler 测试 + Node 纯函数测试 + PC ESLint/build + 单次 Go build；全量套件由 Gate-Board #2450 波次承担。

### Workload

- Size: M
- Basis: 后端 2 个 handler 源文件（`face_review.go`、`user_onboarding.go`）+ `main.go` 启动清理调用 + 1 个新 Go 测试；前端 1 个页面源文件 + 2 个旧 DOM harness 适配；2 个新证据脚本（bash runner + esbuild/Chromium harness）；3 份核心/用例文档；4 条合同行（1 batch Go + 1 render DOM + 1 static docs + 1 build/lint）；无 DB 迁移/新端点/新依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_review.go`
- `backend/handlers/user_onboarding.go`
- `backend/main.go`
- `backend/handlers/face_review_empty_3560_test.go`（新增 Go handler 测试）
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `scripts/verify-3560.sh`（新增证据 runner，`source scripts/verify-lib.sh`，r1–r4）
- `scripts/verify-3560.mjs`（新增 esbuild + Chromium 真实 DOM harness）
- `scripts/verify-3548.mjs`（行级目标文本/选择器适配，弹窗断言不变）
- `scripts/verify-3518.mjs`（行选择器适配）
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/id-photos.md`

证据与簿记：

- `docs/evidence/3560/plan.md`
- `docs/evidence/3560/R1-backend-filter-withdraw.txt`
- `docs/evidence/3560/R1-red-defect.txt`
- `docs/evidence/3560/R2-pc-queue-target.txt`
- `docs/evidence/3560/R2-red-defect.txt`
- `docs/evidence/3560/R3-docs.txt`
- `docs/evidence/3560/R4-regression-build-lint.txt`
- `docs/evidence/3560/evidence.json`
- `docs/evidence/3560/pre-ready-3560.json`

*Model: deepseek/deepseek-flash*


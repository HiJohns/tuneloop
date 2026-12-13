## Accepted Plan (Rev 1)

Issue: #3314 — [Bug] 第二证件批次被当成人脸审核：未做人脸就显示「实名认证审核中·已提交人脸采样」，文案挤成一行且无前进入口
Checks-Index: v1

Tags: bug, code:go, code:js, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,doc" --files "backend/handlers/face_verify_status.go,backend/handlers/identity_gate.go,backend/handlers/merchant_order.go,backend/handlers/face_capture.go,backend/handlers/face_verify_second_doc_3314_test.go,frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx,scripts/verify-3314.sh,docs/spec/api/api.md,docs/cases/id-photos.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`（`WARN:CHECK_CAP dropped=...` 为选择器 cap 截断，非错误）。
> * 未命中的高危模块以**内联最小步骤**承担，逐条记 `SKIP:CHECK_NOT_SELECTED <module>`（见 §Input Truth 末段）：`silent-error-check`（查询失败必须 log + 显式降级，禁止静默吞 `second_doc` 判错）、`reachability`（`deriveIdVerifyStatus` 的 5 个生产调用点见 §0）、`core-doc-check`（api.md 属核心文档 → `## Core Update`）。
> * `enum-validation`：本单新增的硬编码字面量只有 `"second_doc"`（已存在于 `models/models.go:65` 注释与 `face_review.go:296/347`）、`display: 'block'`（CSS 值）与 `data-testid` 字符串，无业务枚举越界。
> * 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`bug` / `code:go` / `code:js` / `doc` 均在 `prompts/checks/index.tsv` 注册）。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / `bash <selector>`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R8）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，origin/develop `e7217e1f4`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 五态派生**只按时间取最新批次，不过滤 `kind`**（根因 A） | `backend/handlers/face_verify_status.go:44-46`：`db.Where("user_id = ?", user.ID).Order("submitted_at DESC").First(&batch)` | 最新批次若是 `second_doc` 的 pending/rejected，会直接派生 `pending_review` / `rejected` |
| 注册链路会**自动**建一条 `second_doc` pending 批次 | `backend/handlers/registration_helpers.go:146-148`（触发条件 `form.IDPhotos["other"] != ""`）→ `ensureSecondDocBatch`（`:150-178`，`:173-175` 写 `Status:"pending", Kind:"second_doc"`） | 用户只上传证件照（含第二证件）、从未提交任何人脸素材，最新批次即为 `second_doc pending` |
| `kind` 语义（无新枚举） | `backend/models/models.go:61-71`（`kind varchar(20) not null default 'registration'`，注释 `registration / second_doc`，#1924） | 只有这两类；第二证件审批通过**不写** `face_verified`（`backend/handlers/face_review.go:345-352`） |
| 批量预加载同样不过滤 `kind` | `backend/handlers/merchant_order.go:118-124`（`SELECT DISTINCT ON (user_id) user_id, status FROM face_capture_batches WHERE user_id IN ?`） | 员工订单列表的 `user_id_verify_status` 与单条派生同源错误 |
| 状态端点的 `latest_batch` 不过滤 `kind` | `backend/handlers/face_capture.go:218-219`（`db.Where("user_id = ?"…).Order("submitted_at DESC").First(&batch)`） | 只有第二证件批次时会返回该批次为 `latest_batch` |
| 下单门槛的「审核中」文案只看任意 pending 批次 | `backend/handlers/identity_gate.go:41-43`、`:47-53`（`hasPendingFaceBatch`：`Where("user_id = ? AND status = ?", userID, "pending")`） | 第二证件待审 → 40310 文案误报「实名认证审核中，请等待审核通过后再下单」 |
| 五态派生的生产消费面（可达性） | `backend/handlers/face_capture.go:215`、`backend/handlers/user_management.go:322`、`backend/handlers/warehouse.go:198`（发货门槛）、`backend/handlers/order.go:447`（订单详情）、`backend/handlers/user_staff.go:1979`、批量 `backend/handlers/merchant_order.go:126` | 一处派生被 6 个入口消费；前端 `id_verify_status` 全部来自这些接口 |
| 前端状态条多行 `<Text>` 全部缺 `display: 'block'`（根因 B） | `frontend-mobile/src/pages/FaceVerify.jsx:556-609`：`:561`、`:570`、`:571`、`:577`、`:585`、`:586`、`:588`、`:596`、`:597`、`:604`；同族还含卡标题 `:619`、`:892`（靠 `marginBottom: 8`，inline 下纵向 margin 不生效） | weapp `<text>` / H5 shim `span` 默认 `display: inline` → 标题与正文挤在同一行内流 |
| 状态误判导致「无前进入口」（根因 C） | `frontend-mobile/src/pages/FaceVerify.jsx:615`（`status === 'pending_review'` → 静态卡片，只渲染 `renderStatusBar()` + `renderExitControls()`）、H5 `:905-908`（`status !== 'pending_review'` 才渲染 `FaceCaptureUploader`） | 修复 A 后状态回到 `uploaded`，采集/上传入口自然恢复；本单用 R6 锁死「uploaded → 可见快门、无状态条」 |
| 既有测试无「kind 维度」断言（无需翻转旧断言） | `backend/handlers/face_verify_1789_test.go:66-113`（5 个派生用例，批次均未写 `Kind` → DB 默认 `registration`）；`backend/handlers/face_capture_1790_test.go:113-150`（`pending` → `pending_review`）；`grep -rn "second_doc" backend/handlers/*_test.go | grep -i "id_verify|pending_review"` → 0 命中 | 本单**没有**与新语义相反的既有断言；`face_second_doc_autobatch_2435_test.go` 只断言第二证件批次计数，不动五态 |
| 前端后端同源（H5 与 weapp 共用一份页面实现） | `frontend-mobile/src/pages-weapp/face-verify/index.tsx:1`（`import Page from '../../pages/FaceVerify'`） | 状态条在两端是同一函数，一处修复两端生效；测试需覆盖两种 `env.isMiniProgram` |
| 文档口径（Core Update 目标） | `docs/spec/api/api.md:5661-5684`（`GET /api/user/face-capture/status` 的 `id_verify_status` / `latest_batch`）；`docs/cases/id-photos.md:344-357`（五态状态机表） | 两处都未写明「`second_doc` 批次不参与实名五态」→ 本单补登 |
| 环境事实 | 测试库为**真 PostgreSQL**（`backend/handlers/testfixtures/db.go:140-170`，`pg_terminate_backend` / `pg_tables`），与本仓既有 `IS DISTINCT FROM` 用法一致（`backend/services/user_roles_backfill.go:317`） | 谓词可用 PG 语义 `IS DISTINCT FROM`；不需要 migration（`kind` 列已存在） |

## 1. 实现设计

### 1.1 后端：单一谓词（排除 `second_doc`）

`backend/handlers/face_verify_status.go` 新增常量（唯一出口，禁止各调用点手写）：

```go
// #3314: 第二证件复审批次（kind=second_doc）只代表证件审核，
// 不参与实名核身五态；IS DISTINCT FROM 让存量 NULL/空串仍按人脸批次处理。
const faceCaptureKindSecondDoc = "second_doc"
const faceBatchKindPredicate = "kind IS DISTINCT FROM ?"
```

### 1.2 `deriveIdVerifyStatus`（单条派生）

第 3 步查询改为：

```go
if err := db.Where("user_id = ? AND "+faceBatchKindPredicate, user.ID, faceCaptureKindSecondDoc).
    Order("submitted_at DESC").First(&batch).Error; err != nil { … 行为不变 … }
```

语义不变项（显式保留，防回归）：① 三张证件照全空 → `none`（优先于批次）；② `face_verified=true` → `verified`；③ 无（人脸）批次 → `uploaded`；④ 查询失败 → log + `uploaded`（R2 H4 容错口径不变）；⑤ `approved` 且 `face_verified=false` → `uploaded`。

### 1.3 `latestFaceBatchStatuses`（批量预加载，单一实现）

`backend/handlers/face_verify_status.go` 新增（从 `merchant_order.go` 内联 SQL 上移，避免第二份口径）：

```go
// latestFaceBatchStatuses 一次查询返回 user_id → 最新「人脸批次」状态（排除 second_doc）。
func latestFaceBatchStatuses(db *gorm.DB, userIDs []string) (map[string]string, error)
```

- 仍为**一次** IN 查询（`SELECT DISTINCT ON (user_id) … WHERE user_id IN ? AND kind IS DISTINCT FROM ? ORDER BY user_id, submitted_at DESC`），保留 #1791 T2 H6 的 N+1 优化。
- `merchant_order.go:114-124` 改为调用该 helper；错误 **log + 空映射**（列表接口不因此 500，但不得静默：`log.Printf` 带 user 数与 error）。
- `deriveIdVerifyStatusBulk` 签名与语义不变（消费方仍只传 `latestBatchStatus`）。

### 1.4 `GET /api/user/face-capture/status`（`backend/handlers/face_capture.go:218-219`）

最新批次查询加 `AND `+`faceBatchKindPredicate`；无（人脸）批次时**不返回** `latest_batch`（既有缺省行为），`id_verify_status` 走同一派生函数。

### 1.5 下单门槛文案（`backend/handlers/identity_gate.go:47-53`）

`hasPendingFaceBatch` 增加 `AND kind IS DISTINCT FROM ?`（同一常量），使「实名认证审核中」只在**人脸**批次待审时出现；第二证件待审不再误报（`40310` 码与 `reasons` 不变）。

### 1.6 前端：状态条逐行成块 + 测试锚点（`frontend-mobile/src/pages/FaceVerify.jsx`）

1. `renderStatusBar()` 内**全部** `<Text>` 补 `display: 'block'`：`:561`、`:570`、`:571`、`:577`、`:585`、`:586`、`:588`、`:596`、`:597`、`:604`（10 个节点）。
2. 同族布局缺陷（同一 inline+纵向 margin 根因）：卡标题 `:619`（weapp 静态卡）与 `:892`（H5 卡片）补 `display: 'block'`（其余同类已带，见 `:632`/`:634`/`:647`）。
3. 5 个状态条分支的**外层 `<View>`**（`:560`、`:569`、`:584`、`:595`、`:603`）加 `data-testid="face-verify-status-bar"`，作为渲染断言的唯一锚点（不改文案、不改布局结构、不新增组件）。
4. **不改**任何状态机判断（`pending_review` 分支保留）：状态误判由 1.1–1.3 修复，前端只负责「多行分行」；根因 C（无前进入口）由 R6 锁死「`uploaded` 态渲染快门、不渲染状态条」。

### 1.7 测试（红绿实证）

**后端** `backend/handlers/face_verify_second_doc_3314_test.go`（新）：

| 用例 | fixture | 期望（修复前 → 修复后） |
|---|---|---|
| `TestDeriveIdVerifyStatus_SecondDocKind_3314` | 证件照已传；① 仅 `second_doc pending` ② 仅 `second_doc rejected` ③ `registration pending`(新) + `second_doc pending` ④ `registration rejected`(新) + `second_doc pending` ⑤ `kind='' pending`（存量空串） | ①`uploaded` ②`uploaded` ③`pending_review` ④`rejected` ⑤`pending_review`（①② 修复前分别为 `pending_review`/`rejected` → 红） |
| `TestLatestFaceBatchStatuses_3314` | 用户 A 仅 `second_doc pending`；B `registration approved`(旧) + `second_doc pending`(新)；C `kind=''` pending；D `registration pending` + `second_doc approved` | A 无条目；B=`approved`；C=`pending`；D=`pending`；且 `deriveIdVerifyStatusBulk` 与 `deriveIdVerifyStatus` 对 A–D 逐人一致 |
| `TestCheckIdentityForOrder_SecondDocPending_3314` | 证件照齐 + 仅 `second_doc pending`；对照：`registration pending` | ①`40310` + 文案=`请先上传身份证照片并完成实名认证（平台审核通过后）再下单`；②`40310` + 文案=`实名认证审核中，请等待审核通过后再下单`（修复前 ① 误报审核中 → 红） |
| `TestFaceCaptureStatus_SecondDocOnly_3314` | 仅 `second_doc pending`；对照：`registration pending` | ①`id_verify_status=uploaded` 且响应无 `latest_batch`；②`pending_review` 且 `latest_batch.status=pending`（修复前 ① 为 `pending_review` + 有 `latest_batch` → 红） |

**前端** `frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx`（新，jsdom 真实 `render(` + `@testing-library/react`）：
- R1：5 个状态条形态（`verified` / 取数失败 `unknown` / `none` / `pending_review` / `rejected`）各自渲染后，`[data-testid="face-verify-status-bar"]` 内**每个** `<span>` 的 `getComputedStyle(…).display` 必须是 `block`；H5（`isMiniProgram=false`）的 `pending_review` 同断言。**负例控制**：裸 `inline` span 的 computed display 必须不是 `block`（证明断言有鉴别力）。
- R2：`uploaded` + 证件照齐 + weapp → 页面出现快门文案 `拍照`（可见可点控件），且**无**状态条；`pending_review` → 状态条存在且**无**快门（负例：未审核不得放行采集）。
- 复用 `face-verify-exit-3006.test.jsx` 的 `vi.mock('../../src/platform')` + `env.isMiniProgram` 开关与 fetch 打桩手法（不改产品代码引入测试钩子）。

### 1.8 文档（`## Core Update`）

- `docs/spec/api/api.md`（核心文档）：`GET /api/user/face-capture/status` 的 `id_verify_status` / `latest_batch` 字段说明补一句「只取**人脸/自拍批次**（`kind != second_doc`）；第二证件复审批次不参与五态，也不返回为 `latest_batch`（#3314）」。
- `docs/cases/id-photos.md`：五态状态机表下补「`second_doc`（第二证件复审批次）不参与本表派生；仅 `id_photo_other_verified` 承载第二证件状态（#3314）」+ 下单门槛文案只由人脸批次决定。

## 2. 执行顺序（`/work`）

1. 后端 1.1–1.5 + 测试 1.7（后端）→ `cd backend && go build ./...` + 定向 `go test ./handlers -run '3314'`（红→绿）；
2. 前端 1.6 + 测试 1.7（前端）→ 定向 `vitest` 用例 + ESLint（`no-undef` 0）；
3. 文档 1.8；
4. `scripts/verify-3314.sh` 8 个模式各跑两遍（首遍因其余产物尚未落盘，`verify_lib_finish` 报 FAIL 属预期；第二遍全部 `RESULT: PASS`），提交产物 + `evidence.json` + `pre-ready-3314.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 五态派生排除 `second_doc`（单条） | `backend/handlers/face_verify_status.go`、`backend/handlers/face_verify_second_doc_3314_test.go` | `bash scripts/verify-3314.sh r1` | ①仅 `second_doc pending` ②仅 `second_doc rejected` ③人脸 `pending`+第二证件 `pending` ④人脸 `rejected`+第二证件 `pending` ⑤`kind=''` pending | backend / Go（PG 测试库 `tuneloop_test_3314`） | ①`uploaded` ②`uploaded` ③`pending_review` ④`rejected` ⑤`pending_review` | `docs/evidence/3314/R1-status-derive.txt` |
| M2 批量预加载单一谓词 + 批量/单条 parity | `backend/handlers/face_verify_status.go`、`backend/handlers/merchant_order.go`、`backend/handlers/face_verify_second_doc_3314_test.go` | `bash scripts/verify-3314.sh r2` | A 仅 `second_doc pending`；B `registration approved`+`second_doc pending`；C `kind=''` pending；D 人脸 `pending`+`second_doc approved` | backend / Go（PG 测试库 `tuneloop_test_3314`） | A 无条目；B=`approved`；C=`pending`；D=`pending`；bulk 与单条逐人一致 | `docs/evidence/3314/R2-bulk-preload.txt` |
| M3 下单门槛「审核中」文案只由人脸批次决定 | `backend/handlers/identity_gate.go`、`backend/handlers/face_verify_second_doc_3314_test.go` | `bash scripts/verify-3314.sh r3` | ①证件照齐 + 仅 `second_doc pending` ②证件照齐 + 人脸 `pending` | backend / Go（PG 测试库 `tuneloop_test_3314`） | ①`40310` + `请先上传身份证照片并完成实名认证（平台审核通过后）再下单` ②`40310` + `实名认证审核中，请等待审核通过后再下单` | `docs/evidence/3314/R3-order-gate-message.txt` |
| M4 状态端点 `latest_batch` 只取人脸批次 | `backend/handlers/face_capture.go`、`backend/handlers/face_verify_second_doc_3314_test.go` | `bash scripts/verify-3314.sh r4` | ①仅 `second_doc pending` ②人脸 `pending` | backend / Go（PG 测试库 `tuneloop_test_3314`） | ①`id_verify_status=uploaded` 且无 `latest_batch` ②`pending_review` 且 `latest_batch.status=pending` | `docs/evidence/3314/R4-status-endpoint.txt` |
| M5 状态条多行逐行成块（H5 + weapp 同源） | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx` | `bash scripts/verify-3314.sh r5` | 5 个状态条形态：`verified` / 取数失败 `unknown` / `none` / `pending_review` / `rejected`；另加 H5 `pending_review` | mobile（jsdom `render(` + `@testing-library/react`，`env.isMiniProgram` 双端） | 每个状态条内**所有** `<span>` 的 computed `display=block`；负例控制 bare inline span 的 computed display 不是 `block` | `docs/evidence/3314/R5-status-bar-blocks.txt` |
| M6 修复后 `uploaded` 态可见可点的采集入口 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx` | `bash scripts/verify-3314.sh r6` | `uploaded` + 证件照齐（weapp）；对照 `pending_review` | mobile（jsdom `render(` + `@testing-library/react`） | `uploaded`：出现快门文案 `拍照` 且无状态条；`pending_review`：有状态条且无快门 | `docs/evidence/3314/R6-uploaded-entry.txt` |
| M7 核心文档与用例文档口径登记 | `docs/spec/api/api.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3314.sh r7` | 仓库工作树（fix commit 后） | docs（Markdown，静态断言） | api.md 含 `second_doc` 排除说明与 `#3314`；id-photos.md 含「不参与本表派生」与 `#3314` | `docs/evidence/3314/R7-docs.txt` |
| M8 编译 + 前端 lint 冒烟 | `backend`（模块根 `go.mod`）、`frontend-mobile/src/pages/FaceVerify.jsx` | `bash scripts/verify-3314.sh r8` | — | backend / Go + mobile / ESLint | `go build ./...` exit 0；ESLint `no-undef` 计数 0 | `docs/evidence/3314/R8-build-lint.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| G0-1 | 用户 `id_photo_front` 非空；批次 5 组：`second_doc pending` / `second_doc rejected` / `registration pending`(晚于 second_doc) / `registration rejected`(晚于 second_doc) / `kind=''` pending | `bash scripts/verify-3314.sh r1`（`go test ./handlers -run 'TestDeriveIdVerifyStatus_SecondDocKind_3314'`） | `docs/evidence/3314/R1-status-derive.txt`（文本：provenance + token + RESULT） |
| G0-2 | 用户 A–D 各写 `registration`/`second_doc`/`kind=''` 批次（含新旧顺序），调用生产 helper `latestFaceBatchStatuses` 与 `deriveIdVerifyStatusBulk` | `bash scripts/verify-3314.sh r2` | `docs/evidence/3314/R2-bulk-preload.txt` |
| G0-3 | 证件照齐（front/back）用户 2 个：仅 `second_doc pending` / 人脸 `pending`；直接调用 `CheckIdentityForOrder` | `bash scripts/verify-3314.sh r3` | `docs/evidence/3314/R3-order-gate-message.txt` |
| G0-4 | 同上用户 2 个，走 gin 路由 `GET /api/user/face-capture/status`（`faceCaptureRouter`） | `bash scripts/verify-3314.sh r4` | `docs/evidence/3314/R4-status-endpoint.txt` |
| G0-5 | `vi.mock` 平台层 + fetch 打桩 `/users/me`（5 个 `id_verify_status`）与 `/config`；`render(` `/FaceVerify` | `bash scripts/verify-3314.sh r5` | `docs/evidence/3314/R5-status-bar-blocks.txt` |
| G0-6 | 同上打桩，`uploaded`+证件照齐 与 `pending_review` 两态对照 | `bash scripts/verify-3314.sh r6` | `docs/evidence/3314/R6-uploaded-entry.txt` |
| G0-7 | 仓库内两份真身文档 | `bash scripts/verify-3314.sh r7`（`grep` 命中计数，无网络/无 DB） | `docs/evidence/3314/R7-docs.txt` |
| G0-8 | 仓库工作树（fix commit 后、`dirty=false`） | `bash scripts/verify-3314.sh r8` | `docs/evidence/3314/R8-build-lint.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一 token 在产物内只出现 1 次。
- ID set：R1 `{D1_SECOND_DOC_PENDING, D2_SECOND_DOC_REJECTED, D3_FACE_PENDING_WINS, D4_FACE_REJECTED_WINS, D5_LEGACY_EMPTY_KIND}`；R2 `{B1_EXCLUDE_SECOND_DOC, B2_NEWEST_FACE_BATCH, B3_LEGACY_EMPTY_INCLUDED, B4_BULK_PARITY}`；R3 `{G1_SECOND_DOC_ONLY_CODE, G2_SECOND_DOC_ONLY_MSG_BASE, G3_FACE_PENDING_MSG_REVIEW}`；R4 `{S1_SECOND_DOC_ONLY_STATUS, S2_SECOND_DOC_ONLY_NO_BATCH, S3_FACE_PENDING_STATUS, S4_FACE_PENDING_BATCH_PRESENT}`；R5 `{L1_BLOCK_ALL_STATES, L2_STATES_COVERED, L3_INLINE_NEGATIVE}`；R6 `{E1_UPLOADED_SHUTTER, E2_UPLOADED_NO_STATUS_BAR, E3_PENDING_NO_SHUTTER}`；R7 `{DOC_API_3314, DOC_CASES_3314, DOC_SECOND_DOC_EXCLUSION}`；R8 `{BUILD_EXIT, ESLINT_UNDEF}`；不得出现计划外 token。
- derived values：`D*`/`B*`/`G2`/`G3`/`S*`/`L*`/`E*` 均为布尔标志（1 = 该断言命中期望状态/字符串）；`G1_SECOND_DOC_ONLY_CODE=40310`；`L2_STATES_COVERED=5`（5 个状态条形态）；`BUILD_EXIT=0`、`ESLINT_UNDEF=0`。
- language：token 行由 `verify_lib_emit` 输出（`NAME=<整数>`）；`RESULT:` 行逐字一致。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 文件）。
- negative：R1 任一 `D*` 为 0（`second_doc` 仍参与派生，或人脸批次被误排除）即 FAIL；R2 `B1`/`B4` 为 0 即 FAIL；R3 `G2` 或 `G3` 为 0（文案误报 / #2202 回归）即 FAIL；R4 `S2`/`S4` 为 0（`latest_batch` 仍泄漏第二证件批次）即 FAIL；R5 `L3_INLINE_NEGATIVE` 为 0（bare inline span 也被判 `block` → 断言无鉴别力）即 FAIL；R6 `E3_PENDING_NO_SHUTTER` 为 0（待审用户仍渲染快门）即 FAIL；R7 任一为 0 即 FAIL；R8 `BUILD_EXIT` 非 0 或 `ESLINT_UNDEF` 非 0 即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3314.sh r1` | `docs/evidence/3314/R1-status-derive.txt` | `D1_SECOND_DOC_PENDING=1` `D2_SECOND_DOC_REJECTED=1` `D3_FACE_PENDING_WINS=1` `D4_FACE_REJECTED_WINS=1` `D5_LEGACY_EMPTY_KIND=1` | 同左 | 任一为 0（`second_doc` 仍派生 `pending_review`/`rejected`，或人脸批次被误排除）即 FAIL | dev |
| R2 | `bash scripts/verify-3314.sh r2` | `docs/evidence/3314/R2-bulk-preload.txt` | `B1_EXCLUDE_SECOND_DOC=1` `B2_NEWEST_FACE_BATCH=1` `B3_LEGACY_EMPTY_INCLUDED=1` `B4_BULK_PARITY=1` | 同左 | `B1` 为 0（第二证件批次仍进映射）或 `B4` 为 0（批量与单条口径分叉）即 FAIL | dev |
| R3 | `bash scripts/verify-3314.sh r3` | `docs/evidence/3314/R3-order-gate-message.txt` | `G1_SECOND_DOC_ONLY_CODE=40310` `G2_SECOND_DOC_ONLY_MSG_BASE=1` `G3_FACE_PENDING_MSG_REVIEW=1` | 同左 | `G2` 为 0（第二证件待审仍报「审核中」）或 `G3` 为 0（人脸待审不再报「审核中」，#2202 回归）即 FAIL | dev |
| R4 | `bash scripts/verify-3314.sh r4` | `docs/evidence/3314/R4-status-endpoint.txt` | `S1_SECOND_DOC_ONLY_STATUS=1` `S2_SECOND_DOC_ONLY_NO_BATCH=1` `S3_FACE_PENDING_STATUS=1` `S4_FACE_PENDING_BATCH_PRESENT=1` | 同左 | `S2` 为 0（无脸批次仍返回 `latest_batch`）或 `S4` 为 0（有脸批次却缺 `latest_batch`）即 FAIL | dev |
| R5 | `bash scripts/verify-3314.sh r5` | `docs/evidence/3314/R5-status-bar-blocks.txt` | `L1_BLOCK_ALL_STATES=1` `L2_STATES_COVERED=5` `L3_INLINE_NEGATIVE=1` | 同左 | `L1` 为 0（仍有 inline `<Text>`）或 `L2` 小于 5（漏测状态）或 `L3` 为 0（断言无鉴别力）即 FAIL | dev |
| R6 | `bash scripts/verify-3314.sh r6` | `docs/evidence/3314/R6-uploaded-entry.txt` | `E1_UPLOADED_SHUTTER=1` `E2_UPLOADED_NO_STATUS_BAR=1` `E3_PENDING_NO_SHUTTER=1` | 同左 | `E1` 为 0（`uploaded` 无可见可点采集控件）或 `E3` 为 0（`pending_review` 仍渲染快门，未审核用户被放行采集）即 FAIL | dev |
| R7 | `bash scripts/verify-3314.sh r7` | `docs/evidence/3314/R7-docs.txt` | `DOC_API_3314=1` `DOC_CASES_3314=1` `DOC_SECOND_DOC_EXCLUSION=1` | 同左 | 任一为 0（文档未同步，Core Update 未落地）即 FAIL | dev |
| R8 | `bash scripts/verify-3314.sh r8` | `docs/evidence/3314/R8-build-lint.txt` | `BUILD_EXIT=0` `ESLINT_UNDEF=0` | 同左 | `BUILD_EXIT` 非 0 或 `ESLINT_UNDEF` 非 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3314/R1-status-derive.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R2-bulk-preload.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R3-order-gate-message.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R4-status-endpoint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R5-status-bar-blocks.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R6-uploaded-entry.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R7-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3314/R8-build-lint.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 从未做人脸的用户，核身页显示「实名认证审核中 · 已提交人脸采样」 | 注册时上传了第二证件 → `ensureSecondDocBatch` 自动建 `second_doc pending` | `deriveIdVerifyStatus` 只按 `submitted_at` 取最新批次，不过滤 `kind` | 5 个派生用例的批次都没写 `Kind` 维度，`second_doc` 从未进入夹具 | `merchant_order.go` 批量预加载、`face_capture.go` `latest_batch`、`identity_gate.go` `hasPendingFaceBatch` | `backend/handlers/face_verify_status.go`（单条 + 批量同谓词） | R1：修复前 `D1=0`/`D2=0`（得 `pending_review`/`rejected`），修复后 1；R4 同类 | 谓词常量化 `faceBatchKindPredicate`，批量/单条共用一个出口；R2 `B4` 锁 parity |
| 第二证件批次被驳回 → 人脸页显示「审核未通过，请重新发起人脸识别」 | 第二证件 pending 被员工 reject | 同上（rejected 分支同样不看 kind） | 无 `second_doc rejected` 用例 | 派生 `rejected` 分支、`VerifyWarningBar` 红条、发货角标 | 同上 | R1 `D2`（修复前 `rejected` → 红） | 同一谓词覆盖 pending/rejected 两分支 |
| 员工订单列表里的买家核身状态同样错标 | 员工查看订单列表 | 批量预加载 SQL 无 kind 谓词 | 无批量路径用例（`DISTINCT ON` 原生 SQL 被视为「无法测」） | `merchant_order.go`、`order.go:447` | `latestFaceBatchStatuses` 单一 helper | R2 `B1`/`B2`（修复前 B1 命中、B2 取到 `second_doc`） | SQL 上移为 helper，可被 PG 测试库直接覆盖 |
| 状态端点返回第二证件批次为 `latest_batch` | 前端/外部调用 `GET /api/user/face-capture/status` | 端点内另写一份「最新批次」查询 | `face_capture_1790_test.go` 只造 `registration` 批次 | 端点 + 后续可能的审核提示 | `backend/handlers/face_capture.go` | R4 `S2`（修复前有 `latest_batch`） | 端点复用同一谓词常量 |
| 只上传了证件照的用户下单时被告知「实名认证审核中」而不是「请先上传身份证照片并完成实名认证」 | 第二证件 pending + 未实名 | `hasPendingFaceBatch` 只看 `status='pending'` | `identity_gate_test.go` 只覆盖有/无人脸 pending | 40310 文案、结算/发货提示 | `backend/handlers/identity_gate.go` | R3 `G2`（修复前文案=审核中） | 文案判定与五态派生同源谓词 |
| 核身页状态条两行文案挤成一行 | weapp `<text>` / H5 `span` 默认 `display:inline`，纵向 margin 与块级换行均不生效 | 状态条多行 `<Text>` 全部未写 `display:'block'`（同族还有卡标题） | page-smoke 用例只断言文案存在或 exit 控件，未断言「块级分行」 | `:561`/`:570`/`:571`/`:577`/`:585`/`:586`/`:588`/`:596`/`:597`/`:604`、卡标题 `:619`/`:892` | `frontend-mobile/src/pages/FaceVerify.jsx` | R5 `L1`（修复前 computed display=`inline` → 红）+ `L3` 负例控制 | 以 `getComputedStyle` 断言块级，而非 grep 文案 |
| 状态被误判成 `pending_review` 后页面只剩「返回」，核心流程走不通 | `pending_review` 分支只渲染状态条 + 逃生出口 | 状态误判（根因 A）叠加「无采集入口」的渲染分支 | 无「`uploaded` → 采集控件可见可点」用例 | H5 `:905-908`（`pending_review` 隐藏 `FaceCaptureUploader`） | 后端派生（A）+ 前端断言（R6） | R6 `E1`/`E2`/`E3`（`uploaded` 有快门、`pending_review` 无快门） | 流程可达性用「控件存在 + 另一态不存在」双向断言 |
| 文档继续教「最新批次即核身状态」 | 只改代码不改文档 | api.md / id-photos.md 未定义 kind 排除规则 | 无文档口径断言 | 其它「最新批次」表述 | docs | R7 三个文档 token（修复前为 0） | Core Update + R7 合同行 |
| 修复只在单条派生落地，批量/端点各写一份 → 长期分叉 | 后续有人改一处忘另一处 | 同一语义散落在 4 处手写查询 | 无跨路径 parity 用例 | `merchant_order.go`、`face_capture.go`、`identity_gate.go` | 单一谓词常量 + helper | R2 `B4`（bulk 与单条逐人一致） | 常量单一出口；新增调用点必须复用 |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_verify_status.go`（谓词常量 + 单条派生过滤 + `latestFaceBatchStatuses` helper）
- `backend/handlers/merchant_order.go`（改用 helper，删除内联 SQL）
- `backend/handlers/face_capture.go`（`latest_batch` 过滤 `second_doc`）
- `backend/handlers/identity_gate.go`（`hasPendingFaceBatch` 过滤 `second_doc`）
- `backend/handlers/face_verify_second_doc_3314_test.go`（新增：R1–R4 用例 + token 打印）
- `frontend-mobile/src/pages/FaceVerify.jsx`（状态条与卡标题 `display: 'block'` + 5 处 `data-testid`）
- `frontend-mobile/scripts/page-smoke/face-verify-status-3314.test.jsx`（新增：R5/R6 jsdom 用例 + token 打印）
- `scripts/verify-3314.sh`（新增证据 runner，`source scripts/verify-lib.sh`）

文档：

- `docs/spec/api/api.md`（Core Update）
- `docs/cases/id-photos.md`

证据产物：

- `docs/evidence/3314/plan.md`
- `docs/evidence/3314/R1-status-derive.txt`
- `docs/evidence/3314/R2-bulk-preload.txt`
- `docs/evidence/3314/R3-order-gate-message.txt`
- `docs/evidence/3314/R4-status-endpoint.txt`
- `docs/evidence/3314/R5-status-bar-blocks.txt`
- `docs/evidence/3314/R6-uploaded-entry.txt`
- `docs/evidence/3314/R7-docs.txt`
- `docs/evidence/3314/R8-build-lint.txt`
- `docs/evidence/3314/evidence.json`
- `docs/evidence/3314/pre-ready-3314.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 五态语义 = Issue #3314 正文「正确语义」段 + `docs/cases/id-photos.md:344-357`（`second_doc` 不参与，`target_semantics`）；② `kind` 取值集 = `backend/models/models.go:65`（`registration` / `second_doc`），第二证件审批**不写** `face_verified`（`backend/handlers/face_review.go:345-352`）；③ 生产派生实现 = `backend/handlers/face_verify_status.go`（本单唯一修改点）；④ 前端布局权威 = `AGENTS.md`「weapp 显式 display」既有规则与同文件已带 `display:'block'` 的 `:632`/`:634`/`:647`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后 `git grep -n 'faceBatchKindPredicate\|second_doc.*kind' origin/develop -- 'backend/**/*.go'`；若他人已落地同类过滤，**停**并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` → `accepted + needMore`，不猜、不覆盖。
- **语义翻转清单（#语义变更强制）**：**无**——`face_verify_1789_test.go` 与 `face_capture_1790_test.go` 的夹具批次不带 `Kind`（DB 默认 `registration`），新谓词下结果不变；`face_second_doc_autobatch_2435_test.go` 只断言批次计数。若实现时发现任何既有断言依赖「`second_doc` 参与五态」→ 停并按 `plan_gap` 回 Architect。
- **损坏/缺失输入拒绝规则**：批次查询失败 → 保持既有容错（log + `uploaded`，R2 H4 口径），**不得**因过滤条件把该失败当「无批次」而静默放行 `verified`；`userIDs` 为空 → helper 返回空映射且不报错；`status` 列出现未知值 → 既有 `default: uploaded` 分支不变。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3314/plan.md --checklist` 与 `--lint-plan`（token 只从合同表照抄）；`go test ./handlers -list '3314'` 必须非空（零匹配 → 判红，不得 skip）；`frontend-mobile` 需已安装依赖（`node_modules/.bin/vitest` 存在），缺失时 runner 必须显式 `exit 1` 并打印安装提示，**禁止**静默跳过 R5/R6。
- **静态扫描盲区**：`grep -rn "face_capture_batches" backend --include=*.go` 穷举批次查询点（§0 已列 4 处读路径）；若实现时发现第 5 处按「最新批次」派生实名的读路径 → 回本计划补行，不得私自扩大或遗漏。
- **核心文档一致性**：`docs/spec/api/api.md` 属核心文档 → 已登记 `## Core Update`；`docs/cases/id-photos.md` 同步；`AGENTS.md` 未定义第二证件与五态的关系，无冲突。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：新增 helper 的错误路径 `log.Printf` + 显式降级，R2 断言空映射而非 panic）；`SKIP:CHECK_NOT_SELECTED reachability`（内联：派生函数 5 个生产调用点见 §0，`second_doc` 批次由注册链路真实产生 —— Issue 实测 `kind=second_doc status=pending`，非死代码）；`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：§1.8 + R7）；`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R5/R6 用 `render(` + `@testing-library` 真渲染，weapp 无新增原生 HTML 标签）；`SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：无 schema 变更，`kind` 列已存在）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 语义权威 = `target_semantics`：`second_doc` 批次**不参与**实名五态 | Architect（本单） | `models.go:65` 的两类 kind 语义 + `face_review.go:345-352`（第二证件审批不写 `face_verified`）+ Issue 正文「正确语义」段 | 若 Owner 改判「第二证件未核定也应阻断下单」，则本单 abort，另立产品口径 Issue（会牵动 40310 reasons 与前端文案） |
| D-2 过滤谓词 = `kind IS DISTINCT FROM 'second_doc'`（不加 migration） | Architect（本单） | `kind` 列 NOT NULL + 默认 `registration`（`models.go:65`，migration 20260829003 已存在）；`IS DISTINCT FROM` 让存量空串/未来 NULL 仍按人脸批次处理；测试库与生产库均为 PostgreSQL | 若审计要求用 `kind = 'registration'` 白名单 → 需先确认无其他 face-kind 存量值，否则会漏计；按 `plan_gap` 回 Architect |
| D-3 存量数据**不写库** | Architect（本单） | 误建的 `second_doc pending` 是**合法**的第二证件复审批次（用户注册时确实上传了第二证件）；修复后它不影响五态，仍由 `GET /api/admin/face-review/queue` 正常审结；AI 不得改 DB（红线） | 若 Owner 要求删除/核准该批次 → 由 Owner 或审核侧在后台操作，本单不写库、不加合同行 |
| D-4 审核队列与后台待审计数保持「含 `second_doc`」 | Architect（本单） | `face_review.go:97`（待审批次队列）与 `admin.go:65`（待审计数）语义是「待审批次」，不是实名五态 | 若审计要求队列按 kind 分栏 → 另立 Follow-up（牵动 PC 审核页 UI），本单不改 |
| D-5 不改路由/字段名，只改派生语义 + 新增 `data-testid` | Architect（本单） | `docs/spec/api/api.md:5661-5684` 的响应结构不变（`latest_batch` 仅在「无人脸批次」时缺省，属既有行为） | 若要求新增 `face_batch` 字段或 `kind` 回显 → 走 `## Core Update` 扩展与前端消费，另立 Issue |
| D-6 前端只补 `display:'block'` 与测试锚点，不改文案/结构 | Architect（本单） | 文案已在 `docs/cases/id-photos.md:344-357` 定义；根因 C 由后端派生修复自然消解 | 若 Owner 要求改写「审核中」文案 → 另立文案 Issue（双端 + 用例文档同步），本单不改 |
| D-7 R5/R6 只做 jsdom 渲染断言，真机截图由 Ops 侧补 | Architect（本单） | weapp 真机无法在流水线内截图；`AGENTS.md` 前端可达性要求用「可见可点控件」的渲染证据，jsdom 下可用 `getComputedStyle` + 控件文本双向断言 | 若审计要求真机证据 → 走 §7.1b「环境/部署事实」路线由 Ops 回评，本单合同不变 |

## Out of Scope

- **预生产那条误建的 `second_doc pending` 批次的数据处置**（approve/reject/删除）：属审核侧后台操作，写库需 Owner 授权（Decision Lock D-3）。
- **审核队列/后台待审计数的 kind 分栏**（`backend/handlers/face_review.go:97`、`backend/handlers/admin.go:65`）：见 D-4。
- **身份信息变更时作废所有 pending 批次**（`backend/handlers/user_staff.go:2349`、`backend/handlers/user_management_idcard.go:154`）：那是「作废过期复核项」，与实名五态派生不同语义，本单不改。
- **第二证件类型/认证态的审批链路**（`face_review.go`、`user_onboarding.go`、`second_doc_requeue_1921.go`）：不改。
- **人脸采集/上传、E证通自动核身**（`face_capture.go` 上传路径、`face_verify.go` 腾讯结果解析）：不改。
- **其它页面状态条**（`components/VerifyWarningBar.jsx`、`Profile.jsx` 徽标）：本单只改核身页；其它页面本轮未观察到同类渲染缺陷。
- **文案改写**（例如把「已提交人脸采样」改成更中性的表述）：语义修正后文案与事实一致，见 D-6。

### Workload

- Size: M
- Basis: 4 个后端源文件（含 1 个新 helper 落点）+ 1 个后端测试文件 + 1 个前端页面 + 1 个前端 page-smoke 用例 + 1 个证据 runner + 2 份文档；8 条合同行；无 migration、无新增依赖、无外部依赖、无路由变更；同一语义（`second_doc` 不参与实名五态）的跨层接线 + 一处纯 CSS 布局修复
- Confidence: high

## Dependencies

无前置 Issue（`## Dependencies`：无）。不拆分：本单是**单一语义缺陷**的两层修复（后端派生排除 `second_doc` + 前端多行成块），拆开会造成「后端已改、页面仍挤在一行」或「页面已改、状态仍误判」的不可独立验收中间态。

### 证据来源

- Issue #3314 正文（Owner 预生产实测：`users.id=62bbbae0-…`、`face_capture_batches` 仅 1 条 `second_doc pending`、全库批次分布）
- 代码实测：`backend/handlers/face_verify_status.go:20-95`、`backend/handlers/registration_helpers.go:146-178`、`backend/handlers/merchant_order.go:100-128`、`backend/handlers/face_capture.go:196-238`、`backend/handlers/identity_gate.go:22-54`、`backend/handlers/face_review.go:280-420`、`backend/models/models.go:61-71`
- 前端实测：`frontend-mobile/src/pages/FaceVerify.jsx:556-609`、`:611-700`、`:884-918`
- 用例文档：`docs/cases/id-photos.md:344-357`；接口文档：`docs/spec/api/api.md:5661-5684`

## Replay Availability

- 本单证据为**仓库内可复跑的 Go 定向测试 + vitest 渲染用例 + 静态计数**，无需 session / `.rpt` / `.dat` 回放：执行者与审计员共用同一仓库与同一测试库名（`tuneloop_test_3314`），产物以文本形式入库（每个文件 < 1 MiB），无需 Seafile。
- 复跑命令（**两遍**，首遍因其余产物尚未落盘会 FAIL，属预期）：`for p in 1 2; do for r in r1 r2 r3 r4 r5 r6 r7 r8; do bash scripts/verify-3314.sh $r; done; done`。
- DB 为一次性测试库（`POSTGRES_PORT` 默认 `15433`），不保留数据、不影响开发库；前端用例为 jsdom（无真机依赖）。

*Model: deepseek/deepseek-flash*


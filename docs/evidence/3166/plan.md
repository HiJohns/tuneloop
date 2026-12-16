## Accepted Plan (Rev 2)

Issue: #3166 — [Bug] 证件审核闭环：第二证件纳入下单门槛；身份证重传/删除必须回到待审核
Checks-Index: v1
Tags: bug, code:go, api-contract, data-model-touch (no schema change), doc

> **Rev 2 = 计划缺口仲裁（Investigation Packet, root_cause: plan_gap）。** Rev 1 与同批已 accept 的
> #3161 / #3171 在「同一函数、同一业务码、同一失效链路」上冲突，`/work` 自检已产出 Packet
> （comment `## Investigation Packet`，plan_sha256 3c1c6618…）。本轮按 Packet `recommendation: option 1` 收敛：
> #3166 让出「第二证件下单门槛 + 免押口径」给 #3171 / #3161，**独占「证件变更 → 回到待审核」回流段**
> （`kind=identity` 复审批次 + PC 审核队列 kind 词表 + 用例/接口文档）。Rev 1 的 R1（40310 reasons 扩面）、
> R3（免押单源）、R4 的第二证件断言、R5（`identityGate.js` 分流）**全部删除**，其余收敛为 R1–R7。
>
> selector（`scripts/select-checks.sh --tags "bug,code:go,api-contract,doc"`）返回
> `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`frontend-diag`；
> `WARN:CHECK_CAP dropped=core-doc-check,contract-check,frontend-ui-interaction-check,reachability`
> → 内联最小步骤：核心文档一致性（§Core Update 逐行）、端点注册核对（§Input Truth 逐个 `grep
> backend/main.go`）、静默吞错核对（新增分支全部 `return`，无 `log.Printf` 后继续）、可达性核对（D9 双通道收敛）。
> `WARN:CHECK_UNKNOWN_TAG` 未出现；`SKIP:CHECK_NOT_SELECTED presentation-contract`
> （不新增 section/label/locale/export）。

## 需求重映射（Rev 2 仲裁结果）

Issue 正文「## 要求」1–5 与同批 Issue 的归属逐一固定如下（Packet `plan_delta` 1–5 落地）：

| 要求 | Rev 1 归属 | Rev 2 归属 | 依据 |
|---|---|---|---|
| 1. 下单门槛加入第二证件（`no_second_doc` / `second_doc_not_verified` 扩 40310） | #3166 | **#3171（zero 档，`40301`）+ #3161（reduced 档，`40313`）**；40310 reasons **不扩面** | Owner 19:37 裁定「full 档不要求第二证件」；`requireIdentityForOrder` 在档位解析之前（`user_rental.go:509`/`:1105`），40310 一旦扩面必然覆盖 full 档 → 与 #3163/#3171 验收反例直接冲突 |
| 2. 身份证重传/删除回到待审核 | #3166 | **拆两段**：失效段（`face_verified=false`、清 `face_verify_method/at`、审计、系统消息、作废 pending registration 批次）= **#3161**；回流段（`kind=identity` 待审核批次 + PC kind 词表）= **#3166** | Packet `open_questions` 2 的仲裁见 D8/D9；两段合并才闭环「重传 → 待审核 → 审核通过 → 可下单」 |
| 3. 免押/差额复用同一判定 | #3166 | **#3171**（`EvaluateDepositWaiverEligibility` 四条判定定稿，Order 闸门 `40301` 调同一函数） | #3171 D1/D2/D3；#3166 若再断言会与 #3171「四条判定」设计相反（其 D1 明确保留 `second_doc_missing`/`second_doc_not_verified`），故本单不动 `deposit_waiver.go` |
| 4. 无需存量迁移/宽限期 | #3166 | #3166（无 schema 变更、无回填批次） | Issue 要求 4（产品已确认验收期无真实顾客） |
| 5. 文档同步 | #3166（5 份） | **按段拆分**：#3166 = `docs/cases/id-photos.md`（复审生命周期）+ `docs/spec/api/api.md`（上传/删除的批次副作用）；`docs/spec/features.md` / `docs/spec/ui/ui.md` / `docs/cases/lease.md` 的**门槛口径**由 #3161 Core Update 与 #3171 承担 | 避免同一段落在两单各写一份（`presentation-contract` 单 owner 同源精神） |

## 现状核对（Analyze 只读扫描 origin/develop 94d93eeba）

| 能力 | 现状 | 位置 |
|---|---|---|
| 复审批次 kind 词表 | 生产已用 `registration`（缺省）/ `second_doc`；**无** `identity` | `backend/handlers/face_capture.go:159-166`、`registration_helpers.go:173`、`user_onboarding.go:263` |
| 审批语义（非 second_doc） | approve → `face_verified=true` + `face_verify_method=manual` + `face_verified_at=now`；已采录（`userHasCoreIDInfo`）时**无需**重填 5 项实名信息 | `backend/handlers/face_review.go:68-70`、`:320-350` |
| 审核队列 kind 过滤 | 只按 `status=pending`，不按 kind；条目已返回 `Kind` | `backend/handlers/face_review.go:97`、`:126-131` |
| 审核队列 PC 列渲染 | 「证件照片」列 hardcode `record.kind === 'second_doc'`；「批次」列二分 `second_doc` / 其它 → 其它一律显示「注册核身」 | `frontend-pc/src/pages/admin/face-review/index.jsx:214`、`:305-313` |
| 单 pending 不变式 | `uq_face_capture_batches_user_pending`（部分唯一索引，**不分 kind**） | `backend/database/migrations/20260829004_face_capture_pending_unique.up.sql:2-4` |
| 队列「审核中」提示 | `hasPendingFaceBatch`（不分 kind）→ 40310 文案「实名认证审核中，请等待审核通过后再下单」 | `backend/handlers/identity_gate.go:42-53` |
| 五态派生 | `face_verified=false` 时取**最新批次**（`submitted_at DESC`）：pending → `pending_review` | `backend/handlers/face_verify_status.go:45-60` |
| 证件照写入路径 | 顾客上传/删除 2 条 + 管理员上传/删除 2 条 + `PUT /api/users/me` 1 条，**均只写列/重置第二证件态**，无回流批次 | `user_onboarding.go:226-282`、`:383-406`、`:516-553`、`:555-645`、`user_staff.go:2244-2275` |
| 回归夹具 | `testfixtures.SetupTestDB` 已建 `FaceCaptureBatch` 表；既有 ID 照片用例的用户**无** `real_name`/`id_card_no` | `backend/handlers/testfixtures/db.go:57`、`backend/handlers/user_id_photos_test.go:36-49` |

**闭环缺口（本单要修的那一段）**：已实名用户重传/删除身份证正反面后，即使 #3161 已把 `face_verified` 清零，
**审核队列里没有任何待审条目**（无 `kind=identity` 批次）→ `/users/me` 派生 `uploaded` 而非 `pending_review`、
员工看不到新证件照、顾客无法通过「等待审核」回到已实名，只能被迫重做自拍视频采集。

## 变更设计（实现前锁定）

### D1 回流函数（单一权威，新增 `backend/handlers/identity_requeue.go`）

```go
const IdentityReviewKind = "identity"

// requeueIdentityReview enqueues a `kind=identity` pending batch when a
// previously verified user's primary ID photos are complete again.
func requeueIdentityReview(tx *gorm.DB, userID string) error
```

判定顺序（全部满足才入队，任一不满足即 `return nil`，**不建批次也不报错**）：

1. 读取 `real_name, id_card_no, id_photo_front, id_photo_back`（`First(&u, "id = ?", userID)`）；
   读失败 → 返回 error（由调用方映射 5xx，禁止静默吞掉）；
2. `userHasCoreIDInfo(&u)`（复用 `face_review.go:68` 既有判定：姓名 + 证件号非空 = 员工/eID 曾审定）——
   从未实名的注册用户沿用「提交自拍 → `registration` 批次」原流程，**不新建空批次**；
3. 双面齐备（`id_photo_front`、`id_photo_back` 均非空）——照片不齐时审核无标的，由 `40310` 门控拦截；
4. 该用户无任何 `status=pending` 批次（维护单 pending 不变式，**不区分 kind**）——已存在 pending 时审核端读的是
   **当前**照片，无需新建；不抢占他人批次；
5. 插入 `kind=identity`、`status=pending` 批次，`Clauses(clause.OnConflict{DoNothing: true})` 兜并发
   （生产有部分唯一索引；测试库由 AutoMigrate + 迁移链重放同样建索引）。

调用点（5 个，全部同一入口，禁止各写一份）：

| 入口 | 函数 | 调用时机 |
|---|---|---|
| `POST /api/user/id-photo`（side=front\|back） | `UploadIDPhoto` | 写列成功后（#3161 失效调用之后） |
| `DELETE /api/user/id-photo`（side=front\|back） | `DeleteIdPhoto` | 清列后（照片不齐 → 条件 3 自然不成立） |
| `POST /api/admin/user-management/:id/id-photo` | `AdminUploadIDPhoto` | 写列成功后（同口径） |
| `DELETE /api/admin/user-management/:id/id-photo` | `AdminDeleteIdPhoto` | 清列后（同口径） |
| `PUT /api/users/me`（照片键实际变化） | `UpdateCurrentUser` | 并入既有 `identityChanged` 事务，顺序「写用户字段 → 作废 pending → 失效（#3161）→ 回流」 |

`side=other`（第二证件）**不调用**：保持既有「重置 `id_photo_other_verified` + 幂等建 `second_doc` 批次」。

失败语义：调用失败 → `50004`（上传/删除）或 `50000`（`PUT /api/users/me`）显式失败，禁止「照片已换、批次没建」
的半成品（对齐 `user_onboarding.go:236-272` 既有 50004 模式）。

### D2 删除不成批（只失效，不入队）

删除任一面后双面必然不齐（条件 3 不成立）→ 不新建批次；顾客重传补齐两面时由上传路径入队。
`DeleteIdPhoto` / `AdminDeleteIdPhoto` 仍**显式调用**同一函数（统一入口，靠条件而非分支表达语义），
断言「删除后 pending 批次数不增加」。

### D3 单 pending 不变式（不抢占）

count > 0 即跳过；并发由 `ON CONFLICT DO NOTHING` + 部分唯一索引兜底。已存在的 `second_doc` / `registration`
pending 批次**不被本单驳回**（那是 #3161 的失效段职责，且只驳 `kind=registration`）。审核结案后如需补建，
自拍通道或下一次证件变更会再次入队，无死锁。

### D4 40310 reasons 不扩面（口径冻结）

`CheckIdentityForOrder` **不改**：`Select` 仍为 `face_verified, id_photo_front, id_photo_back`，reasons 仍只有
`no_id_photo` / `not_verified`。第二证件门槛归 #3171（zero `40301`）/ #3161（reduced `40313`）。
本单以「不修改」为验收：源码扫描 `no_second_doc` / `second_doc_not_verified` 在 `identity_gate.go` 命中数为 0。

### D5 免押口径不动

`backend/handlers/deposit_waiver.go` **不修改**（#3171 D1 定稿四条判定）。

### D6 PC 审核队列 kind 词表

新增 `frontend-pc/src/utils/faceReviewKind.js`：

```js
export function faceReviewKindLabel(kind) // identity → 身份证复审；second_doc → 第二证件复审；其它/空 → 注册核身
```

`frontend-pc/src/pages/admin/face-review/index.jsx` 两处改为调用该函数（`:214` 证件照片列的 kind Tag、`:305-313`
「批次」列渲染），避免「身份证复审」被标成「注册核身」。

### D7 无迁移、无回填

不改表结构、不新增列、不回填历史已实名用户的 `identity` 批次（仅在「证件实际变更/补齐」时入队）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 顾客上传回流：已实名用户重传正/反面后恰好 1 个 `kind=identity` pending，重复上传不新增 | `backend/handlers/identity_requeue.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/identity_requeue_3166_test.go` | `bash scripts/verify-3166.sh r1` | 定向用例 `TestIdentityRequeueOnUpload3166`：①已采录用户（real_name+id_card_no，双面已有键）替换 front ②再替换 back ③重复替换 front | backend | ①后恰 1 个 pending `kind=identity`；②③后仍为 1（幂等）；从未实名用户（无姓名/证件号）上传 → 0 个 identity 批次；单 pending 不变式下不出现 2 行 | `bash scripts/verify-3166.sh r1` 产出 `docs/evidence/3166/R1-requeue-upload.txt` |
| R2 删除/管理员路径：删除不成批；管理员上传同口径入队，管理员删除不成批 | `backend/handlers/identity_requeue.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/identity_requeue_3166_test.go` | `bash scripts/verify-3166.sh r2` | 定向用例 `TestIdentityRequeueDeleteAndAdmin3166`：①顾客删除 front ②管理员上传 back ③管理员删除 back ④已有 `kind=second_doc` pending 的用户上传 front | backend | ①③后 pending 批次数不增加（0 个 identity）；②后恰 1 个 identity pending；④不新建批次、原 second_doc 仍 pending（不抢占、不报 23505） | `bash scripts/verify-3166.sh r2` 产出 `docs/evidence/3166/R2-requeue-delete-admin.txt` |
| R3 `PUT /api/users/me` 改照片回流：仅值实际变化才入队 | `backend/handlers/user_staff.go`、`backend/handlers/identity_requeue_3166_test.go` | `bash scripts/verify-3166.sh r3` | 定向用例 `TestIdentityRequeuePutMe3166`：①已采录用户提交**不同** `id_photo_front` ②同值重复提交（归一化后相同） | backend | ①后恰 1 个 identity pending；②后不新增批次 | `bash scripts/verify-3166.sh r3` 产出 `docs/evidence/3166/R3-requeue-putme.txt` |
| R4 真实下单入口闭环：重传 → 40310 审核中文案 → 员工 approve identity 批次 → 下单放行 | `backend/handlers/identity_requeue_3166_test.go` | `bash scripts/verify-3166.sh r4` | 定向用例 `TestIdentityRequeueClosure3166`：已采录已实名用户（双面齐）→ 删除并重传双面 → `POST /api/user/orders` → `POST /api/admin/face-review/:batchId`（approve）→ 再下单 | backend | 重传后下单 `40310` + `reasons` 含 `not_verified` + message 含「审核中」（`hasPendingFaceBatch` 命中 identity 批次）；approve 后 `face_verified=true`、`face_verify_method=manual`；再下单 `20000`（负例：approve 前不得放行） | `bash scripts/verify-3166.sh r4` 产出 `docs/evidence/3166/R4-requeue-closure.txt` |
| R5 PC 审核队列 kind 词表（纯函数真值表 + 页面接线只读断言） | `frontend-pc/src/utils/faceReviewKind.js`、`frontend-pc/tests/faceReviewKind.test.mjs`、`frontend-pc/src/pages/admin/face-review/index.jsx` | `bash scripts/verify-3166.sh r5` | Node 真值表：`faceReviewKindLabel('identity'|'second_doc'|'registration'|'')` + 页面源码结构断言 | PC | `identity`→「身份证复审」、`second_doc`→「第二证件复审」、`registration`/空→「注册核身」；页面两处（证件照片列 + 批次列）均引用该函数且不再出现 `second_doc ? '第二证件复审' : '注册核身'` 的硬编码二分 | `bash scripts/verify-3166.sh r5` 产出 `docs/evidence/3166/R5-pc-kind-label.txt` |
| R6 文档口径同步（复审生命周期 + 批次副作用；门槛口径不重复写） | `docs/cases/id-photos.md`、`docs/spec/api/api.md` | `bash scripts/verify-3166.sh r6` | 文档合同点 grep（kind 词表 / 回流条件 / 删除不成批 / 审核通过恢复实名） | 文档 | `docs/cases/id-photos.md` 含「证件变更 → 失效 → `kind=identity` 待审核 → approve 恢复实名」生命周期与「删除不成批」「首传不入队」两条负例口径；`docs/spec/api/api.md` 的上传/删除副作用段含 `kind=identity` 幂等入队；两文档均**不**声明 40310 扩面 | `bash scripts/verify-3166.sh r6` 产出 `docs/evidence/3166/R6-docs.txt` |
| R7 回归与编译（既有 ID 照片/审核队列用例 + 编译冒烟） | `backend/handlers/identity_requeue_3166_test.go`、`frontend-pc/tests/faceReviewKind.test.mjs` | `bash scripts/verify-3166.sh r7` | 受影响用例族（`-run '^(TestIdPhotoUploadPersistsAndDeletes|TestIdPhotoAdminUploadDelete|TestUploadIDPhoto_SecondDocTriggersReview|TestDeleteIdPhotoOther2305_ClearsAndRejectsBatch|TestEnsureSecondDocBatch2305_Idempotent|TestFaceReview_.*|TestIdentityRequeue.*3166)$'`）+ `go build ./...` + 编译冒烟 + PC node 用例 | backend + PC | 用例族全绿；`BUILD_EXIT=0`；编译冒烟 `-run '^$'` 为 0；`faceReviewKind.test.mjs` 全绿 | `bash scripts/verify-3166.sh r7` 产出 `docs/evidence/3166/R7-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 用户 A：`real_name` + `id_card_no` 非空、`id_photo_front/back` 已有键、`face_verified=false`（= #3161 失效后）；用户 B：同 A 但 `real_name=NULL`；用户 C：同 A 但 `id_photo_back=NULL` | `POST /api/user/id-photo`（`UploadIDPhoto`） | `docs/evidence/3166/R1-requeue-upload.txt` |
| R2 | 用户 A：双面齐 + 已采录；用户 D：已有 `kind=second_doc status=pending` 批次 + 已采录；管理员 actor（`testutil.MakeSiteAdmin`） | `DELETE /api/user/id-photo`、`POST|DELETE /api/admin/user-management/:id/id-photo` | `docs/evidence/3166/R2-requeue-delete-admin.txt` |
| R3 | 用户 A（已采录 + 双面齐 + `iam_sub` 绑定）；两次 `PUT /api/users/me`：不同键 / 同键（归一化相同） | `PUT /api/users/me`（`UpdateCurrentUser`） | `docs/evidence/3166/R3-requeue-putme.txt` |
| R4 | 用户 A（已采录 + 已实名 + 可租乐器 `stock_status=available`）；序列：删除双面 → 重传双面 → 下单 → 取 identity 批次 id → `POST /api/admin/face-review/<batchId>` approve → 再下单 | `POST /api/user/orders`、`POST /api/admin/face-review/:batchId` | `docs/evidence/3166/R4-requeue-closure.txt` |
| R5 | `faceReviewKindLabel('identity'|'second_doc'|'registration'|'')` 四个入参 + `index.jsx` 源码结构 | PC 审核队列「证件照片」列 Tag 与「批次」列 | `docs/evidence/3166/R5-pc-kind-label.txt` |
| R6 | 修后工作树的两份文档快照 | 文档（无运行时入口） | `docs/evidence/3166/R6-docs.txt` |
| R7 | 既有 ID 照片/审核队列用例夹具（未补实名信息 → 回流不触发） | 上述各入口 + `scripts/verify-3166.sh` 内构建 | `docs/evidence/3166/R7-regression.txt` |

### Assertions

- R1：`REQ_CREATE_IDENTITY_BATCH=1`、`REQ_IDEMPOTENT_REPEAT=1`、`REQ_SINGLE_PENDING=1`、`REQ_FIRST_TIME_NO_BATCH=1`、
  `REQ_INCOMPLETE_PHOTOS_NO_BATCH=1`。负例：从未实名用户上传后出现 identity 批次 → 本行判红；重复上传出现 2 个
  pending → 判红；`id_photo_back` 为空仍建批次 → 判红。
- R2：`REQ_DELETE_NO_BATCH=1`、`REQ_ADMIN_UPLOAD_BATCH=1`、`REQ_ADMIN_DELETE_NO_BATCH=1`、
  `REQ_PENDING_SECOND_DOC_SKIP=1`、`REQ_SECOND_DOC_STILL_PENDING=1`。负例：删除后新增 identity 批次 → 判红；
  已存在 `second_doc` pending 时被抢占/新建 → 判红。
- R3：`PUTME_REQUEUE_BATCH=1`、`PUTME_SAME_VALUE_NO_BATCH=1`。负例：同值重提交产生新批次 → 判红。
- R4：`ORDER_REUPLOAD_CODE=40310`、`ORDER_REUPLOAD_REASONS_NOT_VERIFIED=1`、`ORDER_REUPLOAD_MSG_REVIEW=1`、
  `APPROVE_IDENTITY_RESTORES_VERIFIED=1`、`APPROVE_IDENTITY_METHOD_MANUAL=1`、`ORDER_AFTER_APPROVE_CODE=20000`。
  负例：approve 之前下单返回 20000 → 判红；approve 后仍 40310 → 判红。
- R5：`KIND_IDENTITY_LABEL=1`、`KIND_SECOND_DOC_LABEL=1`、`KIND_DEFAULT_LABEL=1`、`KIND_PAGE_WIRED=2`、
  `KIND_PAGE_HARDCODE_LEFT=0`。负例：页面未引用词表函数（引用次数不足 2）→ 判红；仍有二分硬编码 → 判红。
- R6：`DOC_CASES_REQUEUE_LIFECYCLE=1`、`DOC_CASES_DELETE_NO_BATCH=1`、`DOC_API_IDENTITY_BATCH=1`、
  `DOC_NO_40310_EXPANSION=1`。负例：任一文档声称 40310 新增 `no_second_doc` → 判红。
- R7：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`PC_NODE_TEST_EXIT=0`。
  负例：用例族非 0（如夹具缺实名信息导致既有上传用例被新批次打断）→ 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3166.sh r1` | `docs/evidence/3166/R1-requeue-upload.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 定向用例 PASS | `REQ_CREATE_IDENTITY_BATCH=1`、`REQ_IDEMPOTENT_REPEAT=1`、`REQ_SINGLE_PENDING=1`、`REQ_FIRST_TIME_NO_BATCH=1`、`REQ_INCOMPLETE_PHOTOS_NO_BATCH=1` | 从未实名用户被建出批次，或重复上传出现 2 个 pending → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3166.sh r2` | `docs/evidence/3166/R2-requeue-delete-admin.txt` | exit 0 + token 值相等 + 定向用例 PASS | `REQ_DELETE_NO_BATCH=1`、`REQ_ADMIN_UPLOAD_BATCH=1`、`REQ_ADMIN_DELETE_NO_BATCH=1`、`REQ_PENDING_SECOND_DOC_SKIP=1`、`REQ_SECOND_DOC_STILL_PENDING=1` | 删除后仍新建批次，或抢占已存在的 `second_doc` pending → FAIL | dev |
| R3 | `bash scripts/verify-3166.sh r3` | `docs/evidence/3166/R3-requeue-putme.txt` | exit 0 + token 值相等 + 定向用例 PASS | `PUTME_REQUEUE_BATCH=1`、`PUTME_SAME_VALUE_NO_BATCH=1` | 同值重提交产生新批次 → FAIL | dev |
| R4 | `bash scripts/verify-3166.sh r4` | `docs/evidence/3166/R4-requeue-closure.txt` | exit 0 + token 值相等 + 定向用例 PASS | `ORDER_REUPLOAD_CODE=40310`、`ORDER_REUPLOAD_REASONS_NOT_VERIFIED=1`、`ORDER_REUPLOAD_MSG_REVIEW=1`、`APPROVE_IDENTITY_RESTORES_VERIFIED=1`、`APPROVE_IDENTITY_METHOD_MANUAL=1`、`ORDER_AFTER_APPROVE_CODE=20000` | approve 前下单返回 20000（负例未拦住）或 approve 后仍 40310 → FAIL | dev |
| R5 | `bash scripts/verify-3166.sh r5` | `docs/evidence/3166/R5-pc-kind-label.txt` | exit 0 + token 值相等 + node 真值表 PASS + 页面接线只读断言 | `KIND_IDENTITY_LABEL=1`、`KIND_SECOND_DOC_LABEL=1`、`KIND_DEFAULT_LABEL=1`、`KIND_PAGE_WIRED=2`、`KIND_PAGE_HARDCODE_LEFT=0` | 页面未接线（词表函数引用次数不足 2）或仍有二分硬编码 → FAIL | dev |
| R6 | `bash scripts/verify-3166.sh r6` | `docs/evidence/3166/R6-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_CASES_REQUEUE_LIFECYCLE=1`、`DOC_CASES_DELETE_NO_BATCH=1`、`DOC_API_IDENTITY_BATCH=1`、`DOC_NO_40310_EXPANSION=1` | 文档仍写 40310 扩面，或缺少回流生命周期 → FAIL | dev |
| R7 | `bash scripts/verify-3166.sh r7` | `docs/evidence/3166/R7-regression.txt` | exit 0 + token 值相等 + 定向用例族 PASS + 编译冒烟 | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`PC_NODE_TEST_EXIT=0` | 受影响用例族非 0（既有上传用例被新批次打断）→ FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库，生产 handler 入口） |
| R2 | backend | 同上（删除 + 管理员两入口 + 不抢占） |
| R3 | backend | 同上（`PUT /api/users/me`） |
| R4 | backend | 订单入口 replay（`POST /api/user/orders`）+ 真实审核端点 approve |
| R5 | static | 纯函数真值表（`node --test`）+ 页面源码接线只读断言；frontend-pc 无组件测试运行器，Owner 静态豁免见 Decision Lock D10 |
| R6 | static | 文档口径 grep |
| R7 | backend | 受影响用例族 + 构建 + 编译冒烟 + PC node 用例 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3166/R1-requeue-upload.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R2-requeue-delete-admin.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R3-requeue-putme.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R4-requeue-closure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R5-pc-kind-label.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R6-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3166/R7-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 重传/删除身份证后永远回不到「已实名」 | 已实名用户重传或删除 `side=front|back` | 证件照写入只改列（Rev1 前连 `face_verified` 也不清），**无任何复审批次入队** → 审核队列无标的、`/users/me` 派生 `uploaded` | 既有用例只断言「列值被覆盖/清空」 | `AdminUploadIDPhoto`、`AdminDeleteIdPhoto`、`PUT /api/users/me` | 新增回流函数 + 5 个调用点 | `TestIdentityRequeueOnUpload3166` 修前红（0 个 identity 批次）→ 修后绿 | 证件照写入路径统一过同一回流函数（禁止各写一份） |
| 首传即被当作「待审核复审」 | 从未实名用户上传双面 | 若以「双面齐备」为唯一条件 | 无首传用例 | 注册期会话端点（不在本单） | 入队条件含 `userHasCoreIDInfo` | `REQ_FIRST_TIME_NO_BATCH` 修前红（误建批次）→ 修后绿 | 条件用既有 `userHasCoreIDInfo` 单源，不自造谓词 |
| 删除照片后凭空多出一个待审核 | 删除单面 | 若删除路径无条件入队 | 无删除态用例 | 管理员删除 | 双面齐备条件 | `REQ_DELETE_NO_BATCH` 修前红 → 修后绿 | 删除不改「待审核」语义（只失效） |
| 重复上传产生重复 pending | 连续替换同一面 | 幂等只看同一 kind，唯一索引不分 kind | 无重复提交用例 | 并发写入 | count(any pending) + ON CONFLICT DO NOTHING | `REQ_IDEMPOTENT_REPEAT` 修前红 → 修后绿 | 单 pending 不变式集中在 helper |
| 抢占第二证件复审批次 | 已有 `second_doc` pending 时改身份证 | 入队不检查其它 kind | 无跨 kind 用例 | 自拍通道（create 会作废旧 pending） | count(any pending) 跳过 | `REQ_PENDING_SECOND_DOC_SKIP` 修前红 → 修后绿 | 不抢占、等结案后由下一次变更/自拍补建 |
| 审核队列把身份证复审标成「注册核身」 | 新 `kind=identity` 批次 | PC 页面 kind 标签只有 `second_doc` / 其它两分支 | 无 kind 标签用例 | 历史 tab、用户批次弹窗 | `faceReviewKind.js` + 页面接线 | `KIND_*` 用例修前红 → 修后绿 | kind 词表集中一处 |
| 顾客不知道要等审核 | 重传后下单 | 无批次时 `hasPendingFaceBatch` 为假 → 文案退化为「请先上传照片并完成实名认证」 | 无文案断言 | 批量下单同一门控 | 回流批次让文案自然变「审核中」 | `ORDER_REUPLOAD_MSG_REVIEW` 修前红 → 修后绿 | 门控文案由批次事实驱动，不新增常量 |
| 重传后「我的」页显示「已上传待核身」而不是「审核中」 | 重传双面后查看实名状态 | `deriveIdVerifyStatus` 取最新批次判 pending；无批次 → `uploaded` | 无「重传后五态」派生断言 | 用户详情 / 员工端同一派生（`deriveIdVerifyStatusBulk`） | 回流批次使派生自然为 `pending_review` | R4 中 `/users/me` 派生 `pending_review`（修前 `uploaded`）→ 修后绿 | 派生规则不改，靠「有批次」这一事实表达状态 |
| 管理员代传证件照后顾客仍需重做自拍 | PC 管理端替换用户证件照 | 管理员两条写入路径同样只写列，未入队 | 无管理员路径的状态断言 | `AdminDeleteIdPhoto` | 同 helper 同口径 | `REQ_ADMIN_UPLOAD_BATCH` 修前红 → 修后绿 | 所有写入路径必须过同一 helper（含管理员） |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册 | `backend/main.go` | `bash scripts/api-endpoint-check.sh --check <本计划端点清单>` → `OK=9 UNKNOWN=0 TOTAL=9`；本单**不新增端点/方法** |
| 回流入口全集 | `backend/handlers/user_onboarding.go`（4 个 handler）、`backend/handlers/user_staff.go:2244-2275` | 逐行定位；`oldUser` 读取块与 `normalizeMediaKey` 归一化比较是「值实际变化」的既有判据 |
| 审核端语义 | `backend/handlers/face_review.go:68,97,250-420` | 非 `second_doc` 的 approve 在「已采录」时免填 5 项实名信息；approve 写 `face_verified=true` + `method=manual` |
| 单 pending 不变式 | `backend/database/migrations/20260829004_face_capture_pending_unique.up.sql` | 部分唯一索引按 `status='pending'`，**不分 kind** |
| 五态派生 | `backend/handlers/face_verify_status.go:45-60` | 最新批次 pending → `pending_review`（回流批次即让顾客看到「审核中」） |
| 回归夹具 | `backend/handlers/testfixtures/db.go:57`、`backend/handlers/user_id_photos_test.go:36-49` | 既有 ID 照片用例用户无实名信息 → 回流不触发，期望值不变 |
| PC 页面基线 | `frontend-pc/src/pages/admin/face-review/index.jsx:214,305-313`；`frontend-pc/tests/*.test.mjs`（`node --test` 纯函数） | frontend-pc 无 `@testing-library/react`/`vitest` → R5 用纯函数 + 源码接线断言（D10） |
| 文档权威 | `docs/cases/id-photos.md`（用例）、`docs/spec/api/api.md:603-612,5112+` | 门槛口径（40301/40313/40310）不在本单改写 |

**差异核对与损坏输入拒绝**

- 跨单口径：Packet 与 #3171 D4、#3161 R6/R7 一致——**full 档不要求第二证件**，40310 不扩面（D4）。
- 损坏输入：同一用户若已有 2 个 pending 批次（历史脏数据，唯一索引未生效的旧库）→ 不猜优先级、不删除，只按条件跳过，
  并在证据里记录 `PENDING_BATCH_ROWS` 实测值。
- 首传 vs 变更：回流只看「是否曾采录 + 双面是否齐备 + 是否已有 pending」，不自行比较旧键是否相同
  （#3161 已在失效段用 `oldKey` 区分首传；回流侧无需重复，重传同图也算变更）。
- 证据产物只写 `docs/evidence/3166/`；`tmp/` 仅作运行期中转，不作证据。

**Tool preflight（盲区）**

- 盲区 1：`plan-lint` / `contract-tokens` 只校验 token 文本与取值，不校验业务语义；每条期望由 Go / node 用例承担。
- 盲区 2：`go test ./handlers` 依赖环境提供的测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；不可达即非 0，禁 skip 充 PASS。
- 盲区 3：frontend-pc 无 DOM 运行器 → R5 的「可见可点」只能由「纯函数取值 + 页面接线」二段证明；
  本单不新增任何交互控件、不改布局，可达性面不变（D10）。
- 盲区 4：既有 ID 照片用例若因回流批次断言失败（例如用例里顺带断言 pending 总数），以**补夹具/补期望**处理并在
  Work Summary 逐条列出，禁止为过测试放松入队条件。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 回流条件 = `userHasCoreIDInfo` + 双面齐备 + 无任何 pending 批次 → 建 `kind=identity` | Architect（本计划） | Issue 要求 2「回到待审核」；复用既有 `userHasCoreIDInfo` 单源谓词 | 已锁定：四条断言（建/幂等/首传不建/照片不齐不建）同时验 |
| **D2** 删除证件照不新建批次（只失效） | Architect | 删除后照片不齐，审核无标的；重传补齐时入队 | 已锁定：`REQ_DELETE_NO_BATCH` / `REQ_ADMIN_DELETE_NO_BATCH` |
| **D3** 不抢占已有 pending（含 `second_doc` / `registration`） | Architect | 单 pending 不变式（迁移 20260829004）；审核端读当前照片 | 已锁定：`REQ_PENDING_SECOND_DOC_SKIP` + `REQ_SECOND_DOC_STILL_PENDING` |
| **D4** `CheckIdentityForOrder` 的 40310 reasons **不扩面**（保持 `no_id_photo` / `not_verified`） | Architect（按 Owner 19:37 裁定） | #3163 父任务「全额：不变」+ #3171 验收反例「full 档无第二证件仍可下单」；`requireIdentityForOrder` 先于档位解析，扩面必然覆盖 full 档 | 已锁定：`DOC_NO_40310_EXPANSION` + `identity_gate.go` 不修改；若 Owner 反转裁定 → 需新 revision 并同步 #3163/#3171/#3172 |
| **D5** 第二证件下单门槛归属：#3171（zero → `40301`）、#3161（reduced → `40313`） | Architect | 同批已 accept 计划（#3171 D2/D3、#3161 §3） | 已锁定：本单不实现、不改码值；R4 只断言 40310 与回流 |
| **D6** 免押资格定稿归 #3171（`deposit_waiver.go` 本单不修改） | Architect | #3171 D1 四条判定（含 `second_doc_missing`/`second_doc_not_verified`） | 已锁定：本单 Files 不含 `deposit_waiver.go` |
| **D7** 无 schema 变更、无存量回填批次 | Owner（Issue 要求 4 已确认验收期无真实顾客）+ Architect | 不改表/列；历史已实名用户不发批次 | 已锁定；若出现真实存量用户 → 另立迁移/回填 Issue |
| **D8** hunk 归属（Packet `plan_delta` 3）：#3166 拥有 `identity_requeue.go` + 5 个回流调用点 + PC kind 词表 + `docs/cases/id-photos.md` / `docs/spec/api/api.md`；#3161 拥有失效链路（`identity_lifecycle.go`、审计、系统消息、`/users/me` 投影、zero/reduced 门禁、Checkout/FaceVerify 前端）；#3171 拥有 `EvaluateDepositWaiverEligibility` 定稿与 zero `40301` | Architect | 三单已 accept 计划互不重复实现同一语义 | 已锁定：本单 Files 与 #3161/#3171 Files 无同名新增文件；同文件（`user_onboarding.go` / `user_staff.go`）只追加回流调用 |
| **D9** 重验形态**共存**（回答 Packet `open_questions` 2）：失效段（#3161）后，回流段（本单）投递 `kind=identity` 批次供员工复审新证件照；自拍通道仍有效且会作废旧 pending（`face_capture.go:148-160`），两条路径都收敛到同一 approve 语义（`face_verified=true`），无死锁、无二选一 | Architect | Issue 要求 2 的「回到待审核」需要队列条目；#3161 的「重做核身」是另一条可选路径，二者不冲突 | 已锁定：R4 证明「回流 → approve → 再下单」闭环；若 Owner 要求只保留自拍通道 → 本单 R1–R4 作废、转 abort |
| **D10** R5 采用 `evidence_type: static` 的 **Owner 静态豁免**（UI static exemption） | Architect（沿用 #2766/#2934/#3160 口径） | frontend-pc 无组件测试运行器（devDependencies 无 vitest/@testing-library）；本单不新增交互控件、不改布局 | 未豁免时需引入 PC 组件测试运行器 → 会阻塞本单 |
| **D11** 合并顺序与前置：`#3171 → #3161 → #3166`（Packet `open_questions` 3）。本单以 #3161 为硬前置：回流调用点紧邻 #3161 的失效调用（同一函数内相邻语句），且 R4 闭环依赖 #3161 已把 `face_verified` 清零（否则重传后下单不会被 40310 拦截）；#3171 与本单无代码交叉（本单不碰 `deposit_waiver.go` / `user_rental.go`），仅共享 D4/D5 口径，不构成阻塞 | Architect | #3166 的调用点紧邻 #3161 的失效调用；前者未合入时本单 rebase 需重排 | 已锁定：见 `## Dependencies`（仅声明 #3161） |

## Out of Scope

- **第二证件下单门槛与码值**：#3171（zero 档 `40301` + `EvaluateDepositWaiverEligibility` 定稿）、#3161（reduced 档 `40313`）；
  本单**不修改** `CheckIdentityForOrder` 的 reasons 枚举（D4），不改 `backend/handlers/deposit_waiver.go`（D6）。
- **失效段**：`face_verified=false` / `face_verify_method` / `face_verified_at` 清零、`audit_logs` 留痕、系统消息、
  `GET /api/users/me` 的 `identity_invalidated_at` 投影、Checkout 资格前置与核身页提示 —— 全部归 #3161，本单不重复实现。
- **注册期会话端点** `POST /api/auth/registration-sessions/:id/id-photo`（无 `users` 行、无认证态），不接入回流。
- **`side=other`（第二证件）**：保持既有「重置 verified + 幂等建 `second_doc` 批次」，不改为 identity 批次。
- **五态派生规则**（`deriveIdVerifyStatus`）不改：回流批次天然派生 `pending_review`（既有行为）。
- **PC 审核队列布局/分页/历史 tab** 不改（仅 kind 词表接线）。
- **`docs/spec/features.md` / `docs/spec/ui/ui.md` / `docs/cases/lease.md`** 的门槛口径由 #3161 Core Update 与 #3171 承担，
  本单不重复改写（避免同一段落两单各写一份）。
- **存量回填**：不给历史已实名用户补建 `identity` 批次，不做数据迁移（D7）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/id-photos.md` | §「上传规则」「查看规则」只描述列写入与第二证件批次；无「证件变更 → 待审核 → 恢复实名」生命周期 | 新增小节「证件变更复审回流（#3166）」：①`kind` 词表（`registration` 注册核身 / `second_doc` 第二证件复审 / `identity` 身份证复审）；②回流条件（曾采录 + 双面齐备 + 无 pending）；③删除不成批、首传不入队；④`approve` 恢复 `face_verified=true` + `method=manual`，此前下单 `40310` 文案为「审核中」 | 用例需覆盖本次 bug 的复现路径与验收负例 |
| `docs/spec/api/api.md` | :603-612「身份前置与待提交订单契约」与 :5112「`POST /api/user/id-photo`」只写列写入/第二证件批次 | 在「证件上传」段追加：`side=front\|back` 写入后，若该用户曾被采录（`real_name`+`id_card_no`）且双面齐备且无 pending 批次 → 幂等投递 `kind=identity` pending 批次（删除不成批）；`PUT /api/users/me` 照片键实际变化同口径 | 接口副作用属契约（审核队列条目来源），不写会让调用方与运维误判「重传后无需审核」 |

## Files（变更文件清单）

- `backend/handlers/identity_requeue.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/identity_requeue_3166_test.go`
- `frontend-pc/src/utils/faceReviewKind.js`
- `frontend-pc/tests/faceReviewKind.test.mjs`
- `frontend-pc/src/pages/admin/face-review/index.jsx`
- `docs/cases/id-photos.md`
- `docs/spec/api/api.md`
- `scripts/verify-3166.sh`
- `docs/evidence/3166/plan.md`
- `docs/evidence/3166/evidence.json`
- `docs/evidence/3166/pre-ready-3166.json`
- `docs/evidence/3166/R1-requeue-upload.txt`
- `docs/evidence/3166/R2-requeue-delete-admin.txt`
- `docs/evidence/3166/R3-requeue-putme.txt`
- `docs/evidence/3166/R4-requeue-closure.txt`
- `docs/evidence/3166/R5-pc-kind-label.txt`
- `docs/evidence/3166/R6-docs.txt`
- `docs/evidence/3166/R7-regression.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 既有 ID 照片/审核队列用例的夹具用户无 `real_name`/`id_card_no`（`backend/handlers/user_id_photos_test.go:36-49`），回流条件不成立，期望值**全部保持**。Rev 1 里 `identity_gate_test.go:31-59` 三条翻转随 R1 删除而**不再需要**（40310 不扩面，D4）；`deposit_waiver_1867_test.go` / `testutil/seed.go` 的夹具补第二证件由 #3171/#3161 承担。若 R7 用例族暴露「顺带断言 pending 总数」的既有用例，按 Work Summary 逐条列出后补期望（不得放松入队条件）。 |

### Workload

- Size: M
- Basis: 9 个实现/测试/文档文件 + 1 个证据 runner（6–15 文件档）；跨 5 个生产写入入口 + 1 个新增复用 helper + 1 个前端纯函数模块；7 条证据行；无 migration、无 API 契约变更（仅文档副作用登记）；既有断言翻转 0 处
- Confidence: high

## Dependencies

#3161

*Model: DeepSeek V4.1 Flash 1017*


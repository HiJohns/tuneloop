## Accepted Plan (Rev 1)

Issue: #3328 — [Follow-up] 人脸重新提交会把用户已有的 second_doc（第二证件）pending 批次一并置为 rejected（reason「已重新提交」）
Checks-Index: v1

Tags: bug, code:go, doc, migration

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,doc" --files "backend/handlers/face_capture.go,backend/handlers/registration_helpers.go,backend/handlers/second_doc_requeue_1921.go,backend/handlers/face_capture_second_doc_3328_test.go,backend/handlers/second_doc_requeue_1921_test.go,backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql,backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.down.sql,scripts/verify-3328.sh,docs/spec/api/api.md,docs/cases/id-photos.md,docs/ops/account-lifecycle.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`（输出 `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,...db-migration-check.md,migration-audit.md,...`，为选择器 cap 截断，非错误）。
> * 已读并应用：`light-heavy`（本轮只读 gh/git/grep/sed + 选择器 + plan-lint）、`verification-matrix`、`plan-completeness`（逐条覆盖 Issue 的 finding/business_rationale/proposed_acceptance）、`enum-validation`（本单不新增业务枚举：只复用既有 `second_doc` 常量与 `kind` 列）。
> * `SKIP:frontend-diag`（选择器命中，但本单无前端改动：队列页已按 kind 渲染，见 §0 事实 9）。
> * cap 丢弃的高危模块以**内联最小步骤**承担，逐条记 `SKIP:CHECK_NOT_SELECTED <module>`：
>   - `SKIP:CHECK_NOT_SELECTED db-migration-check` → §1.2 内联：up/down 成对、版本号 20261211001 高于现存最高 20261209001、`DROP ... IF EXISTS` + `CREATE ... IF NOT EXISTS` 幂等、down 先收敛重复再重建旧索引；R2 在真实 PG 测试库断言 up 幂等 + down 可回滚。
>   - `SKIP:CHECK_NOT_SELECTED migration-audit` → §1.1 内联评估「替代型迁移」：本单是索引粒度替换（单 pending → 每 kind 单 pending），无数据模型替换；存量 NULL/空串 kind 由 `IS DISTINCT FROM` 与列 `NOT NULL DEFAULT 'registration'` 覆盖（§0 事实 3）。
>   - `SKIP:CHECK_NOT_SELECTED silent-error-check` → §1.6 R1/R2/R6 断言错误路径不得静默：提交/写库失败必须 5xx（既有 50000/50004 语义不变），R6 负例断言 `50004` 计数为 0。
>   - `SKIP:CHECK_NOT_SELECTED reachability` → §0 事实 7/9：受影响入口（POST 提交、上传第二证件、审核队列、五态派生、下单门槛）逐一列出。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` → 本单触碰两份核心文档（`docs/spec/api/api.md`、`docs/ops/account-lifecycle.md`），已写 `## Core Update`（§1.7）。
>   - `SKIP:CHECK_NOT_SELECTED contract-check` / `external-api-check` → 无新增/变更对外端点：仅改变既有 `POST /api/user/face-capture` 的批处理语义（字段/路径/响应不变），api.md 同源更新。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|grep` / `sed` / `bash <selector>` / `plan-lint`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R8）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` `1c8861352`）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| **缺陷本体**：人脸创建模式作废该用户**所有** pending 批次（无 kind 谓词） | `backend/handlers/face_capture.go:149-175`：`Where("user_id = ? AND status = ?", localUser.ID, "pending").Updates({status: rejected, reject_reason: "已重新提交"})` | 第二证件待审批次被静默驳回，员工在用户详情看到「已重新提交」的第二证件驳回记录（用户从未重提第二证件） |
| 函数注释同样写着「旧 pending 批次事务内作废」 | `backend/handlers/face_capture.go:39-42` | 注释与实现都要改，避免二次误导 |
| `kind` 列**非空**且有默认值 | `backend/database/migrations/20260914001_add_second_doc_verification.up.sql`（`ALTER TABLE face_capture_batches ADD COLUMN IF NOT EXISTS kind VARCHAR(20) NOT NULL DEFAULT 'registration'`）+ `backend/models/models.go:61-71` | 无 NULL kind；`IS DISTINCT FROM 'second_doc'` 仍覆盖空串存量（与 #3314 同一谓词） |
| 唯一索引是**单 pending（不分 kind）**的根因 | `backend/database/migrations/20260829004_face_capture_pending_unique.up.sql:3-5`：`CREATE UNIQUE INDEX ... ON face_capture_batches (user_id) WHERE status = 'pending'` | 人脸新建批次前必须清空全部 pending，故只能顺带驳回 second_doc |
| 两个 helper 依赖该索引，显式**全局** pending 检查 | `backend/handlers/registration_helpers.go:146-158`；`backend/handlers/second_doc_requeue_1921.go:34-45` | 索引粒度放宽后这两段成为「延后创建」的唯一来源，需同步为 kind 级，否则同一状态因入口不同而分叉 |
| 第二证件上传只用 **kind 级**检查 | `backend/handlers/user_onboarding.go:229-246`（`Where("user_id = ? AND kind = ? AND status = ?", ..., "second_doc", "pending")` 后直接 `Create`） | 旧索引下「人脸批次待审 + 无 second_doc pending」时上传第二证件会撞唯一索引 → `50004`（本单顺带修复的存量用户可见缺陷，R6 覆盖） |
| 人脸审结后的补建路径 | `backend/handlers/face_review.go:364-369`：`if batch.Kind != "second_doc" && secondDocPresent && !IdPhotoOtherVerified { ensureSecondDocBatch(tx, ...) }` | second_doc 仍 pending 时 helper 幂等跳过 → 不重复造批（R4） |
| 五态派生/下单文案已排除 second_doc（#3314） | `backend/handlers/face_verify_status.go:11-15`（`faceCaptureKindSecondDoc` / `faceBatchKindPredicate`）、`:52-55`；`backend/handlers/identity_gate.go:47-56` | 双 pending 共存不会让用户显示「审核中」或误挡下单；本单直接复用同一谓词常量 |
| 审核队列已支持同行出现多条不同 kind 的 pending | `frontend-pc/src/pages/admin/face-review/index.jsx:214`（kind 标签）、`:309-310`（kind 列）、`:365`（`rowKey="batch_id"`） | 两个 pending 渲染为两行，无前端改动、无 key 冲突 |
| 测试库是「AutoMigrate → shimmed migrations → seed」模板克隆 | `backend/handlers/main_test.go:160-165`、`backend/handlers/testfixtures/template.go:188-200`（`rebuildTemplate`）、`backend/handlers/testfixtures/migration_source.go:86-110`（迁移指纹进过期判定） | 新迁移会被真实 PG 测试库重放；`pg_indexes` 断言有既有范式 `backend/handlers/site_name_unique_2455_test.go:420-450` |
| 既有测试无「两条不同 kind 的 pending」夹具 | `backend/handlers/face_capture_1790_test.go:149-185`（同 kind 重复提交）、`backend/handlers/second_doc_requeue_1921_test.go:52-55,120-138`（Case C 明确断言被全局 pending 阻塞） | Case C 与新口径相反，属**必须翻转**的既有断言（§1.6.3） |
| 文档口径需同步（Core Update） | `docs/spec/api/api.md:5651`（「旧 pending 批次作废」）、`docs/cases/id-photos.md:450-457`（第二证件独立复审 6 条）、`docs/ops/account-lifecycle.md:97`（引用旧索引名） | api.md / account-lifecycle.md 属 AGENTS.md 核心文档 → `## Core Update` |
| Issue 正文行号已过期（写于 #3314 合入前） | Issue body `backend/handlers/face_capture.go:155-175`；`origin/develop` 实际为 `:149-175`（#3314 改了 4 行） | 本计划按 `1c8861352` 行号执行；实现前先 `git merge --ff-only origin/develop` |

## 1. 决策与实现设计

### 1.1 口径裁定：方案 (a) —— 「每 (user_id, kind) 至多一个 pending」

Issue 给了两个候选口径。**选 (a)**，理由（可判定）：

1. **产品语义**：`second_doc` 批次代表第二证件复审，与「人脸采样复审」是两个独立队列项；人脸重提不应取消正在排队、且用户已付费/已上传的证件审核（D-3 期望该批次由 face-review 队列正常审结）。
2. **免押金链路**：`backend/handlers/deposit_waiver.go:85` 用 `second_doc_not_verified` 作为免押金/信用门槛依据；批量取消会把本可通过的审核延后到人脸审结之后。
3. **(b) 只是把噪声改成有标注的噪声**：批次仍被取消、仍需重建，用户详情的驳回记录仍在，未解决「用户从未重提第二证件」的事实矛盾。
4. **(a) 顺带修复一个存量 500**：见 §0 事实 6（上传第二证件在人脸待审时返回 `50004`），仅靠放宽索引即可闭合，无需另立单。

并发幂等保证**不减弱**：唯一约束从「每用户 1 个 pending」收紧为「每用户每 kind 1 个 pending」，两个人脸批次并发提交仍至多存活一个 pending（`registration` 维度唯一）。

### 1.2 迁移（新文件，成对 up/down）

`backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql`：

```sql
-- #3328：人脸重新提交只作废人脸批次，第二证件复审批次独立存续。
-- 旧索引 (user_id) 让两类批次互斥，导致 SubmitFaceCapture 必须连带驳回
-- second_doc pending（reason 误写成「已重新提交」）。改为 (user_id, kind)：
-- 仍保证「每类至多一个 pending」（并发幂等不减弱），但两类可共存。
DROP INDEX IF EXISTS uq_face_capture_batches_user_pending;
CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_kind_pending
    ON face_capture_batches (user_id, kind) WHERE status = 'pending';
```

`...down.sql`（回滚必须先把重复 pending 收敛，否则重建旧索引直接失败）：

```sql
-- 回滚到「每用户仅一个 pending」：每用户保留 submitted_at 最新的一条，其余置 rejected
-- （不静默删行；reason 可审计）。之后重建旧索引。
UPDATE face_capture_batches AS b
   SET status = 'rejected',
       reject_reason = '回滚到单 pending 不变式（#3328 down migration）'
 WHERE b.status = 'pending'
   AND b.id NOT IN (
       SELECT DISTINCT ON (user_id) id
         FROM face_capture_batches
        WHERE status = 'pending'
        ORDER BY user_id, submitted_at DESC, id
   );
DROP INDEX IF EXISTS uq_face_capture_batches_user_kind_pending;
CREATE UNIQUE INDEX IF NOT EXISTS uq_face_capture_batches_user_pending
    ON face_capture_batches (user_id) WHERE status = 'pending';
```

约束：版本号 `20261211001` 高于现存最高 `20261209001`；up/down 均幂等（`IF EXISTS` / `IF NOT EXISTS`）；不改表结构列，故 `defaultMigrationArtifacts` 无需新增条目（该清单只覆盖表/列，见 Decision Lock D6）。历史迁移 `20260829004_face_capture_pending_unique.up.sql` 的「单 pending」注释**不改写**（#2342 裁定：历史迁移文件只读），由本迁移与其注释负责新口径。

### 1.3 `SubmitFaceCapture` 只作废人脸批次（`backend/handlers/face_capture.go`）

- 更新 `:39-42` 函数注释：`旧 pending 批次` → `旧 pending **人脸**批次（kind IS DISTINCT FROM 'second_doc'）`。
- 事务内更新语句（`:152-158`）加同一谓词常量（复用 `backend/handlers/face_verify_status.go:11-15`，禁止第二次手写字符串）：

```go
// #3328：只作废人脸批次；second_doc 复审批次独立存续（每 kind 至多一个 pending）。
if err := tx.Model(&models.FaceCaptureBatch{}).
    Where("user_id = ? AND status = ? AND "+faceBatchKindPredicate,
        localUser.ID, "pending", faceCaptureKindSecondDoc).
    Updates(map[string]interface{}{"status": "rejected", "reject_reason": rejectReason}).Error; err != nil {
    return err
}
```

- 追加模式（`batch_id` 存在）不变；新建批次仍是 `Kind` 默认 `registration`。

### 1.4 两个 helper 同步为 kind 级（删除全局 pending 检查）

- `backend/handlers/registration_helpers.go:146-158`：删除「任意 kind 有 pending 就 return」分支，保留 `kind = 'second_doc' AND status IN ('pending','approved')` 幂等检查；注释改为「每 (user_id, kind) 至多一个 pending；second_doc 与人脸批次互不阻塞」。
- `backend/handlers/second_doc_requeue_1921.go:34-45`：同上删除全局 pending 检查，保留 `open`（pending/approved）检查；错误必须 `return count, err`（不得静默 continuation）。
- 理由：索引放宽后，`user_onboarding.go` 已能在人脸待审时建 second_doc pending；若 helper 仍按全局延后，同一状态会因入口不同而分叉（计划完整性）。

### 1.5 显式不改的路径

| 路径 | 位置 | 口径 |
|---|---|---|
| 上传第二证件 | `backend/handlers/user_onboarding.go:229-246` | 已是 kind 级；不改代码，R6 断言不再 50004 |
| 管理员驳回证件 / 身份信息变更 / 注销 | `backend/handlers/user_management_idcard.go:153-160`、`backend/handlers/user_staff.go:2349-2356`、`backend/handlers/user_account_cancel.go:446` | 语义就是「全部 pending 作废」，保持不分 kind |
| 五态派生 / 下单文案 / `latest_batch` / 批量预加载 | `face_verify_status.go`、`identity_gate.go`、`face_capture.go:218-221`、`merchant_order.go` | #3314 已按 kind 过滤，本单不重复改 |
| 审核 approve 补建 | `backend/handlers/face_review.go:364-369` | 保持；R4 断言不重复造批 |
| 前端审核队列 | `frontend-pc/src/pages/admin/face-review/index.jsx` | 已支持多 kind 行（§0 事实 9），不改 |

### 1.6 测试（红绿实证，真实 PG 测试库）

新增 `backend/handlers/face_capture_second_doc_3328_test.go`（每个用例末尾打印 `#3328 <TOKEN>=<int>` 供 runner 取值）：

1. `TestFaceSubmitKeepsSecondDocPending3328`（R1）：用户有 `second_doc pending` → `POST /api/user/face-capture`。
   期望：HTTP 200；`second_doc` 仍 `pending` 且 `reject_reason IS NULL`；新 `registration` pending 存在；该用户 pending 总数 = 2。
   **红**：修复前 `second_doc` 变 `rejected`（reason `已重新提交`）；只改代码不改索引 → INSERT 撞 `uq_face_capture_batches_user_pending` → HTTP 500。
2. `TestFaceCapturePendingIndexPerKind3328`（R2）：按语句执行 up 迁移 → 断言 `pg_indexes` 有 `uq_face_capture_batches_user_kind_pending`、`indexdef` 含 `UNIQUE INDEX`/`user_id`/`kind`/`pending`、旧索引不存在；重复执行 up 成功（幂等）；同 kind 第二条 pending INSERT 必须报错（并发幂等仍在）；插入 1 条 `second_doc` + 1 条 `registration` pending 成功（共存）；执行 down → 该用户 pending 收敛为 1 条（保留最新）+ 旧索引恢复 + 新索引消失；`t.Cleanup` 重新执行 up 恢复新索引（同包后续用例依赖）。
3. `TestFaceResubmitRejectsOnlyFaceBatch3328`（R3）：连续提交两次人脸（前置 second_doc pending）。
   期望：旧 `registration` = `rejected` + reason `已重新提交`；`second_doc` 仍 `pending`；pending `registration` = 1、pending `second_doc` = 1。
4. `TestFaceApproveNoDuplicateSecondDoc3328`（R4）：提交人脸（second_doc pending）→ 走 `POST /api/admin/face-review/:id` approve 人脸批次。
   期望：HTTP 200、用户 `face_verified=true`；`second_doc` 批次总数不变（=1，仍 pending），未因 approve 补建第二条。
5. `TestSecondDocBatchCoexistsWithFacePending3328`（R5）：① 存在 pending `registration` 时直接调 `ensureSecondDocBatch` → 创建 1 条 second_doc pending，再调一次不新增；② `RequeueSecondDocBatches(false)` 夹具：用户 X（人脸 pending + 第二证件未认证 + 无 second_doc 批次）与用户 Y（已有 second_doc pending）→ X 被入队 1 条、Y 跳过。
6. `TestUploadSecondDocWhileFacePending3328`（R6）：用户 `face_verified=false`、证件正反面已传、仅有 `registration pending` → `POST /api/user/id-photo`（`side=other`）。
   期望：HTTP 200 / `code=20000`；新增 1 条 second_doc pending；响应与日志不含 `50004`（旧索引下该路径唯一键冲突 → 500）。

翻转既有断言（强制登记）：

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/second_doc_requeue_1921_test.go:52-55`（Case C 注释） | 「registration pending → skip（唯一索引不分 kind）」 | 「registration pending 不再阻塞 second_doc 批次」 | 索引改为每 kind |
| `backend/handlers/second_doc_requeue_1921_test.go:118-138` | dry/real run 计数 `3`；`blockedPending` 断言 `0` | 计数 `4`；`blockedPending` 断言 `1` | Case C 从「被阻塞」变为「入队」 |
| `backend/handlers/face_capture_1790_test.go:182-185`（注释） | 「仅一个 pending 存活」 | 「仅一个 pending **人脸**批次存活（kind 级）」（断言值不变：该夹具无 second_doc 批次） | 口径收敛，避免误导 |

### 1.7 文档（Core Update）

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | `:5651` 写「建 FaceCaptureBatch(pending)（旧 pending 批次作废）」 | 改为「建 FaceCaptureBatch(pending)（作废同一用户的旧**人脸**批次 `kind != 'second_doc'`；`second_doc` 第二证件复审批次保留并独立审结，#3328）」 | 核心文档；对外契约语义变化必须同源登记 |
| `docs/cases/id-photos.md` | `:450-457` 第二证件独立复审仅 6 条 | 追加第 7 条：人脸重提只作废 `kind != 'second_doc'` 的 pending；`second_doc` pending 由 face-review 队列独立审结；每用户每 kind 至多一个 pending（索引 `uq_face_capture_batches_user_kind_pending`）；人脸审结后 `ensureSecondDocBatch` 幂等不重复造批 | 用例文档是本缺陷的验收口径来源（D-3） |
| `docs/ops/account-lifecycle.md` | `:97` 引用 `uq_face_capture_batches_user_pending` | 索引名改为 `uq_face_capture_batches_user_kind_pending`（`(user_id, kind) WHERE status='pending'`），并说明注销仍作废全部 kind 的 pending | 核心文档；索引重命名后旧名失效 |

## 2. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|--------|-----------|-----------|----------|----------|----------|------|
| R1 人脸提交不再驳回 second_doc pending | `backend/handlers/face_capture.go` / `backend/handlers/face_capture_second_doc_3328_test.go` | `POST /api/user/face-capture` → `SubmitFaceCapture`（`bash scripts/verify-3328.sh r1`） | 用户仅有 `second_doc pending`，提交人脸照片（无 `batch_id`） | backend / Go（真实 PG 测试库 `tuneloop_test_3328`） | HTTP 200；`second_doc` 仍 `pending` 且无 reject_reason；新建 1 条 `registration` pending；pending 总数 2 | `bash scripts/verify-3328.sh r1` → `docs/evidence/3328/R1-second-doc-survives.txt` |
| R2 唯一索引改为「每 kind 一个 pending」且 up/down 安全 | `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql` / `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.down.sql` / `backend/handlers/face_capture_second_doc_3328_test.go` | `bash scripts/verify-3328.sh r2`（真实 PG 执行迁移语句 + `pg_indexes`） | 空库模板已重放全部迁移；再执行 up（幂等）；然后造 2 条不同 kind pending 并执行 down | backend / Go（真实 PG 测试库） | 新索引存在且列含 `user_id`/`kind`、谓词含 `pending`；旧索引不存在；同 kind 第二条 pending 报唯一冲突；different-kind 共存成功；down 后 pending 收敛为 1 且旧索引恢复；cleanup 复原新索引 | `bash scripts/verify-3328.sh r2` → `docs/evidence/3328/R2-index-per-kind.txt` |
| R3 重复提交只作废上一条人脸批次 | `backend/handlers/face_capture.go` / `backend/handlers/face_capture_second_doc_3328_test.go` | `POST /api/user/face-capture` ×2（`bash scripts/verify-3328.sh r3`） | 前置 1 条 `second_doc pending`；连续两次创建模式提交 | backend / Go（真实 PG 测试库） | 旧 `registration` = `rejected` 且 reason=`已重新提交`；`second_doc` 仍 `pending`；pending `registration`=1、pending `second_doc`=1 | `bash scripts/verify-3328.sh r3` → `docs/evidence/3328/R3-resubmit-kind-scope.txt` |
| R4 人脸审结后不重复造 second_doc 批次 | `backend/handlers/face_review.go`（只读）+ `backend/handlers/registration_helpers.go` / `backend/handlers/face_capture_second_doc_3328_test.go` | `POST /api/admin/face-review/:id` approve（`bash scripts/verify-3328.sh r4`） | 人脸 pending + second_doc pending 共存，员工 approve 人脸批次 | backend / Go（真实 PG 测试库） | HTTP 200、`users.face_verified=true`；second_doc 批次数仍为 1（pending），未新增 | `bash scripts/verify-3328.sh r4` → `docs/evidence/3328/R4-approve-no-duplicate.txt` |
| R5 helper/requeue 与 kind 级不变式一致 | `backend/handlers/registration_helpers.go` / `backend/handlers/second_doc_requeue_1921.go` / `backend/handlers/second_doc_requeue_1921_test.go` / `backend/handlers/face_capture_second_doc_3328_test.go` | `bash scripts/verify-3328.sh r5`（`ensureSecondDocBatch` + `RequeueSecondDocBatches`） | ① 有 pending `registration` 时调 helper；② requeue 夹具含「人脸 pending + 无 second_doc 批次」与「已有 second_doc pending」 | backend / Go（真实 PG 测试库） | ① 建 1 条 second_doc pending，二次调用不新增；② 人脸 pending 用户被入队 1 条，已有 pending 用户跳过；翻转后的 Case C 计数=4 | `bash scripts/verify-3328.sh r5` → `docs/evidence/3328/R5-helper-requeue.txt` |
| R6 上传第二证件不再撞唯一索引（存量 500 回归） | `backend/handlers/user_onboarding.go`（只读，无改动）/ `backend/handlers/face_capture_second_doc_3328_test.go` | `POST /api/user/id-photo`（`side=other`）（`bash scripts/verify-3328.sh r6`） | `registration pending` 存在、无 second_doc 批次、证件正反面已传 | backend / Go（真实 PG 测试库） | HTTP 200 / `code=20000`；新增 1 条 second_doc pending；无 `50004` | `bash scripts/verify-3328.sh r6` → `docs/evidence/3328/R6-upload-other-regression.txt` |
| R7 三份文档口径同步（含两份核心文档） | `docs/spec/api/api.md` / `docs/cases/id-photos.md` / `docs/ops/account-lifecycle.md` | `bash scripts/verify-3328.sh r7`（静态 grep，无网络/无 DB） | post-fix 工作树 | docs（Markdown 静态断言） | api.md 人脸创建模式段含 `second_doc` + `#3328`；id-photos.md 含「每 kind」+ `#3328`；account-lifecycle.md 含新索引名且不含旧索引名 | `bash scripts/verify-3328.sh r7` → `docs/evidence/3328/R7-docs.txt` |
| R8 编译与包编译冒烟 | `backend/handlers/face_capture.go` 等 5 个 Go 文件 | `bash scripts/verify-3328.sh r8`（`go build ./...` + `go test ./handlers -run '^$'`） | post-fix 干净工作树 | backend / Go（heavy 锁内执行） | `go build ./...` exit 0；`go test ./handlers -run '^$'` exit 0 | `bash scripts/verify-3328.sh r8` → `docs/evidence/3328/R8-build-compile.txt` |

## 3. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 代码/迁移/文档：`origin/develop` = `1c8861352361fc5672a67be2d048f00914065882`（`/work` 开始前必须 `git merge --ff-only origin/develop`，本机旧分支 `e7217e1f4` 缺 #3314 修复，实现前先对齐）。
2. 索引现状：`backend/database/migrations/20260829004_face_capture_pending_unique.up.sql`（`(user_id) WHERE status='pending'`）。
3. kind 语义：`backend/models/models.go:61-71` + `backend/handlers/face_verify_status.go:11-15`（`second_doc` 常量唯一出口）。
4. 测试库机制：`backend/handlers/main_test.go:160-165` + `backend/handlers/testfixtures/template.go:188-200`（迁移指纹变化 → 模板重建，新迁移必然在测试库生效）。
5. Issue 契约：`## original_contract` 指向 #3314 Accepted Plan（sha256=`7a8969fc0ed0bb6c3973875f9bb4d6e5a656f3fbb1aa32d2f8bdf5a01b9f5c1e`）。

**差异核对（已核）**

| 差异 | 处置 |
|---|---|
| Issue 正文行号 `face_capture.go:155-175` ≠ develop 现状 `149-175` | 以 §0 行为准（#3314 合入导致行号位移）；实现步骤按内容而非行号 |
| Issue 正文说「唯一索引 uq_face_capture_batches_user_pending」——develop 上仍在用 | 确认无其他迁移改名；本单新迁移显式 `DROP` 旧名 |
| `docs/evidence/3166/plan.md` 记录「单 pending 不变式（不分 kind）」 | 属历史证据快照（不回溯改写）；现行口径由本单迁移 + `docs/ops/account-lifecycle.md` 更新承担 |
| `docs/cases/id-photos.md` 已有 #3162 类型退役口径 | 本单只追加 kind/pending 规则，不动类型退役语义 |

**损坏输入拒绝规则**：若 `origin/develop` 的 `SubmitFaceCapture` 已带 kind 谓词（说明他人已修），或 `20260829004` 索引已不是 `(user_id)`，则 `/work` 必须停手并回评论，禁止重复实现。

**Tool Preflight**

- `scripts/select-checks.sh`：已跑，输出见头部；cap 丢弃模块以 §0/§1 内联步骤覆盖。
- `~/.config/opencode/scripts/plan-lint.sh`：本轮已本地运行（accept 前必跑）。
- `scripts/contract-tokens.sh --plan ... --lint-plan/--checklist`：`/work` 实现前先跑，按输出实现 token。
- 盲区与替代验证：① grep 不能证明运行时索引生效 → R2 用真实 PG + `pg_indexes`；② 测试库模板缓存可能导致旧 schema → 迁移指纹变化触发重建，R2 直接断言 up/down 语句（不依赖模板新鲜度）；③ 同包其他测试受测试内 DDL 影响 → R2 `t.Cleanup` 重放 up；④ 跨文件调用点靠 §1.5 表格逐条核对 + R5/R6 行为断言，不靠“看代码”。

## 4. Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 口径选择：方案 (a)（保留 second_doc pending）而非 (b)（改文案） | Architect（本计划） | 已锁定：`target_semantics` = 每 (user_id, kind) 一个 pending | 不适用；若 Owner 改选 (b)，计划作废重写，不叠补丁 |
| D2 索引定义与命名：`(user_id, kind) WHERE status='pending'`，命名 `uq_face_capture_batches_user_kind_pending` | Architect | 已锁定（并发幂等按 kind 维度保持） | 不适用 |
| D3 down 回滚策略：保留每用户最新一条 pending，其余置 `rejected` + 可审计 reason | Architect | 已锁定（避免回滚因重复键直接失败） | 回滚前如需保留全部待审，由 Ops 人工决策，不走 migration down |
| D4 存量数据：不重放历史被误驳回的 `second_doc` 批次 | Architect + Ops | 已锁定（历史驳回可人工/审核侧处置；`RequeueSecondDocBatches` 可幂等补建未认证用户） | 不阻塞本单；不得在迁移中 revoke 历史驳回 |
| D5 前端不改：审核队列已按 `batch_id` 行渲染 kind | Architect | 已锁定（§0 事实 9） | 若后续 UI 需要合并展示，另立 Issue |
| D6 迁移工件断言限制：`defaultMigrationArtifacts` 只支持表/列，索引不入清单 | Architect | 已锁定（用 R2 的 `pg_indexes` + 预生产部署后 `psql` 复核替代；不扩共享校验器） | 若审计要求索引级启动断言，另立 Issue（涉及 db.go 共享校验器） |
| D7 Gate 范围：本单按 AGENTS「单 Issue gate」= `go build ./...` + 定向 `-run` + 编译冒烟 | Architect | 已锁定（AGENTS #2651） | 全量回归由批次/发布前 gate 承担；不得在证据里跑全量（P20） |
| D8 选择器 cap 丢弃的模块以 §1 内联步骤承担 | Architect | 已锁定（本计划头部逐条 `SKIP:CHECK_NOT_SELECTED`） | 不适用 |
| D9 `docs/evidence/3166/plan.md` 的历史「单 pending」表述不回溯改写 | Architect | 已锁定（历史证据只读） | 不适用 |

## 5. Out of Scope

- 不修改 `#3162` 的第二证件类型/介绍信退役语义（该单 owner-driven，仍在推进）；本单只处理 `pending` 生命周期。
- 不做前端改动：审核队列、用户详情、核身页均不改（D5）。
- 不处理并发双人脸提交撞唯一键后的友好重试/合并（既有 `50000` 行为不变，另立 Issue）。
- 不重放/撤销历史已误驳回的 `second_doc` 批次（D4）。
- 不改「管理员驳回证件 / 身份信息变更 / 账号注销」三处全员 pending 作废语义。
- 不在本单跑全量 `go test ./...` / `npm run build`（D7，P20）。
- 不扩展 `backend/database/db.go` 的迁移工件校验器到索引级（D6）。

## 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 用户 `id_photo_front` 非空 + 1 条 `second_doc pending`；提交 multipart `image=selfie.jpg` | `bash scripts/verify-3328.sh r1`（`POST /api/user/face-capture`，`SubmitFaceCapture`） | `docs/evidence/3328/R1-second-doc-survives.txt`（文本：provenance + token + RESULT） |
| R2 | 仓库内 up/down 迁移文件；一条用户造 1 条 `second_doc pending` + 1 条 `registration pending` | `bash scripts/verify-3328.sh r2`（真实 PG 执行迁移语句 + `pg_indexes`） | `docs/evidence/3328/R2-index-per-kind.txt` |
| R3 | 用户 1 条 `second_doc pending`；连续两次 `POST /api/user/face-capture` | `bash scripts/verify-3328.sh r3` | `docs/evidence/3328/R3-resubmit-kind-scope.txt` |
| R4 | 人脸 pending + second_doc pending；`POST /api/admin/face-review/:id` approve 人脸批次 | `bash scripts/verify-3328.sh r4` | `docs/evidence/3328/R4-approve-no-duplicate.txt` |
| R5 | ① pending registration 用户调 `ensureSecondDocBatch`；② requeue 夹具 X（人脸 pending + 无 second_doc）/ Y（已有 second_doc pending） | `bash scripts/verify-3328.sh r5` | `docs/evidence/3328/R5-helper-requeue.txt` |
| R6 | 用户 front/back 已传、`registration pending`、无 second_doc 批次；`POST /api/user/id-photo` `side=other` | `bash scripts/verify-3328.sh r6` | `docs/evidence/3328/R6-upload-other-regression.txt` |
| R7 | 仓库内三份真身文档（post-fix） | `bash scripts/verify-3328.sh r7`（静态 grep，无网络/无 DB） | `docs/evidence/3328/R7-docs.txt` |
| R8 | post-fix 干净工作树 | `bash scripts/verify-3328.sh r8`（`go build ./...` + `go test ./handlers -run '^$'`，经 heavy 锁） | `docs/evidence/3328/R8-build-compile.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成，`contract-tokens.sh --verify` 对账）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一 token 在产物内只出现 1 次。
- ID set：R1 `{R1_SUBMIT_HTTP, R1_SECOND_DOC_SURVIVES, R1_SECOND_DOC_REJECT_REASON_EMPTY, R1_REG_PENDING_CREATED, R1_PENDING_TOTAL}`；R2 `{R2_INDEX_FOUND, R2_INDEX_UNIQUE, R2_INDEX_COLUMNS, R2_INDEX_PARTIAL, R2_OLD_INDEX_ABSENT, R2_UP_IDEMPOTENT, R2_DUP_REG_REJECTED, R2_DUP_SECOND_DOC_REJECTED, R2_DOWN_CONVERGED, R2_DOWN_INDEX_RESTORED}`；R3 `{R3_OLD_REG_REJECTED, R3_OLD_REG_REASON, R3_SECOND_DOC_STILL_PENDING, R3_PENDING_REG_COUNT, R3_PENDING_SECOND_DOC_COUNT}`；R4 `{R4_APPROVE_HTTP, R4_FACE_VERIFIED, R4_SECOND_DOC_TOTAL, R4_SECOND_DOC_PENDING}`；R5 `{R5_ENSURE_COEXISTS, R5_ENSURE_IDEMPOTENT, R5_REQUEUE_CREATED, R5_REQUEUE_OPEN_SKIPPED}`；R6 `{R6_UPLOAD_HTTP, R6_UPLOAD_CODE, R6_SECOND_DOC_PENDING, R6_ERROR_50004}`；R7 `{R7_API_DOC, R7_CASES_DOC, R7_ACCOUNT_DOC}`；R8 `{R8_BUILD_EXIT, R8_COMPILE_SMOKE_EXIT}`。
- derived values：`R1_SUBMIT_HTTP=200`、`R6_UPLOAD_CODE=20000`、`R1_PENDING_TOTAL=2`、`R2_DUP_REG_REJECTED=1`、`R4_SECOND_DOC_TOTAL=1`、`R5_REQUEUE_CREATED=1`、`R6_ERROR_50004=0`、`R8_BUILD_EXIT=0`、`R8_COMPILE_SMOKE_EXIT=0`；其余布尔 token 1=命中期望。
- provenance：全部产物由 fix commit 之后的**干净**工作树生成（`dirty=false` 只统计 tracked 文件）。
- negative：R1 `R1_SECOND_DOC_SURVIVES=0` 或 `R1_SUBMIT_HTTP=500`（第二证件被驳回 / 旧索引冲突）即 FAIL；R2 `R2_OLD_INDEX_ABSENT=0`（旧索引残留）或 `R2_DUP_REG_REJECTED=0`（并发幂等丢失）或 `R2_DOWN_CONVERGED=0` 即 FAIL；R3 `R3_SECOND_DOC_STILL_PENDING=0` 或 `R3_OLD_REG_REASON=0` 即 FAIL；R4 `R4_SECOND_DOC_TOTAL=2`（重复造批）即 FAIL；R5 `R5_REQUEUE_OPEN_SKIPPED=0`（重复造批）即 FAIL；R6 `R6_ERROR_50004=1`（仍撞唯一索引）即 FAIL；R7 任一为 0 即 FAIL；R8 任一非 0 即 FAIL。

## 7. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3328.sh r1` | `docs/evidence/3328/R1-second-doc-survives.txt` | exit 0；`R1_SUBMIT_HTTP=200` `R1_SECOND_DOC_SURVIVES=1` `R1_SECOND_DOC_REJECT_REASON_EMPTY=1` `R1_REG_PENDING_CREATED=1` `R1_PENDING_TOTAL=2` | 同左 | 任一为 0，或 `R1_SUBMIT_HTTP` 取 500（旧索引冲突）/ 第二证件被驳回即 FAIL | dev |
| R2 | `bash scripts/verify-3328.sh r2` | `docs/evidence/3328/R2-index-per-kind.txt` | exit 0；`R2_INDEX_FOUND=1` `R2_INDEX_UNIQUE=1` `R2_INDEX_COLUMNS=1` `R2_INDEX_PARTIAL=1` `R2_OLD_INDEX_ABSENT=1` `R2_UP_IDEMPOTENT=1` `R2_DUP_REG_REJECTED=1` `R2_DUP_SECOND_DOC_REJECTED=1` `R2_DOWN_CONVERGED=1` `R2_DOWN_INDEX_RESTORED=1` | 同左 | `R2_OLD_INDEX_ABSENT=0`（旧索引残留）或 `R2_DUP_REG_REJECTED=0`（并发幂等丢失）或 `R2_DOWN_CONVERGED=0`（down 不能收敛）即 FAIL | dev |
| R3 | `bash scripts/verify-3328.sh r3` | `docs/evidence/3328/R3-resubmit-kind-scope.txt` | exit 0；`R3_OLD_REG_REJECTED=1` `R3_OLD_REG_REASON=1` `R3_SECOND_DOC_STILL_PENDING=1` `R3_PENDING_REG_COUNT=1` `R3_PENDING_SECOND_DOC_COUNT=1` | 同左 | `R3_SECOND_DOC_STILL_PENDING=0`（重提人脸再次驳回第二证件）或 `R3_OLD_REG_REASON=0`（reason 非「已重新提交」）即 FAIL | dev |
| R4 | `bash scripts/verify-3328.sh r4` | `docs/evidence/3328/R4-approve-no-duplicate.txt` | exit 0；`R4_APPROVE_HTTP=200` `R4_FACE_VERIFIED=1` `R4_SECOND_DOC_TOTAL=1` `R4_SECOND_DOC_PENDING=1` | 同左 | `R4_SECOND_DOC_TOTAL=2`（approve 后重复造批）或 `R4_FACE_VERIFIED=0` 即 FAIL | dev |
| R5 | `bash scripts/verify-3328.sh r5` | `docs/evidence/3328/R5-helper-requeue.txt` | exit 0；`R5_ENSURE_COEXISTS=1` `R5_ENSURE_IDEMPOTENT=1` `R5_REQUEUE_CREATED=1` `R5_REQUEUE_OPEN_SKIPPED=1` | 同左 | `R5_ENSURE_COEXISTS=0`（helper 仍被全局 pending 阻塞）或 `R5_REQUEUE_OPEN_SKIPPED=0`（重复造批）即 FAIL | dev |
| R6 | `bash scripts/verify-3328.sh r6` | `docs/evidence/3328/R6-upload-other-regression.txt` | exit 0；`R6_UPLOAD_HTTP=200` `R6_UPLOAD_CODE=20000` `R6_SECOND_DOC_PENDING=1` `R6_ERROR_50004=0` | 同左 | `R6_ERROR_50004=1`（旧索引下唯一键冲突）或 `R6_SECOND_DOC_PENDING=0` 即 FAIL | dev |
| R7 | `bash scripts/verify-3328.sh r7` | `docs/evidence/3328/R7-docs.txt` | exit 0；`R7_API_DOC=1` `R7_CASES_DOC=1` `R7_ACCOUNT_DOC=1` | 同左 | 任一为 0（Core Update 未落地 / 旧索引名残留）即 FAIL | dev |
| R8 | `bash scripts/verify-3328.sh r8` | `docs/evidence/3328/R8-build-compile.txt` | exit 0；`R8_BUILD_EXIT=0` `R8_COMPILE_SMOKE_EXIT=0` | 同左 | `R8_BUILD_EXIT` 非 0（编译失败）或 `R8_COMPILE_SMOKE_EXIT` 非 0 即 FAIL | dev |

## 8. Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/3328/R1-second-doc-survives.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R2-index-per-kind.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R3-resubmit-kind-scope.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R4-approve-no-duplicate.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R5-helper-requeue.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R6-upload-other-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R7-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3328/R8-build-compile.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 9. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 用户从未重提第二证件，用户详情却出现「已重新提交」的第二证件驳回记录 | 用户有 `second_doc pending` 时首次/再次提交人脸 | `SubmitFaceCapture` 无 kind 谓词地作废全部 pending | 既有夹具只有同 kind 的重复提交，从未造「异 kind pending」 | `face_capture.go:149-175` | handler 谓词 | R1：修复前 `R1_SECOND_DOC_SURVIVES=0`/`R1_SUBMIT_HTTP=500`，修复后 1/200 | 复用 `faceBatchKindPredicate` 常量，矩阵 R1/R3 双向锁定 |
| 第二证件待审被取消 → 免押金/信用资格延后到人脸审结之后 | 注册时上传第二证件 + 随后提交人脸 | 唯一索引 `(user_id)` 让两类 pending 互斥 | 索引粒度无测试；`pg_indexes` 从未覆盖该索引 | `20260829004_...up.sql` | DB 迁移 | R2：`R2_INDEX_COLUMNS`/`R2_DUP_REG_REJECTED` 修复前无法共存（0） | R2 断言索引列 + 同 kind 唯一冲突，防「放宽成完全无约束」 |
| 员工在审核队列看到同一用户两条待审，其中一条状态莫名其妙 | 双 pending 共存后队列渲染 | 前端若按 user 聚合会覆盖 | 队列 UI 无多 kind 同用户夹具 | `frontend-pc/src/pages/admin/face-review/index.jsx:365` | 前端（不改，rowKey=batch_id） | R4 走真实 approve 路由，证明两条可独立处理 | D5 记录不改前端；若未来聚合展示另立 Issue |
| 人脸待审时上传第二证件返回「提交第二份证件材料失败」 | 已有 `registration pending`，用户在资料页上传第二证件 | `user_onboarding.go` 只查 kind 级 pending，INSERT 撞旧索引 | 无「人脸 pending + 上传第二证件」用例 | `user_onboarding.go:229-246` | DB 迁移（放宽索引） | R6：修复前 `R6_ERROR_50004=1`/HTTP 500，修复后 0/200 | R6 作为存量缺陷回归断言 |
| 注册完成时若人脸批次已在审，second_doc 批次被延后创建 | `ensureSecondDocBatch` 全局 pending 检查 | 旧索引的技术限制被写成了业务规则 | 只有 approve 后补建的用例，无「注册期已有人在审」用例 | `registration_helpers.go:146-158` | helper 谓词 | R5：修复前 `R5_ENQUEUE_COEXISTS=0` | R5 同时断言幂等 |
| 批处理 requeue 在有用户在审时整批跳过该用户 | `RequeueSecondDocBatches` 全局 pending 检查 | 同上 | Case C 恰好把旧行为写成了期望（断言 0） | `second_doc_requeue_1921.go:34-45` | helper 谓词 | R5：翻转后计数 4、`blockedPending=1` | 旧断言显式翻转登记（§1.6.3） |
| 回滚 migration 时因重复 pending 直接失败，导致回滚卡死 | 线上出现双 pending 后执行 down | down 未做数据收敛 | 迁移 down 无测试 | `20261211001_...down.sql` | 迁移 | R2：`R2_DOWN_CONVERGED=1`/`R2_DOWN_INDEX_RESTORED=1` | R2 在真实 PG 上执行 down |
| 文档仍写「旧 pending 批次作废」，下一位开发者按文档继续写全量驳回 | 只改代码不改文档 | api.md / id-photos.md / account-lifecycle.md 未同步 | 无文档口径断言 | 三份文档 | docs | R7：修复前三个 token 为 0 | Core Update + R7 合同行 |
| 修复只在提交路径落地，helper/requeue 仍按全局 pending → 同一状态两种结果 | 后续有人只改一处 | 语义散落在 3 个入口 | 无跨入口 parity 用例 | `face_capture.go` / `registration_helpers.go` / `second_doc_requeue_1921.go` | 单一谓词 + 三路径一致 | R1/R3/R5 三入口各自断言 | 计划 §1.4 要求三处同批修改 |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/face_capture.go`
- `backend/handlers/registration_helpers.go`
- `backend/handlers/second_doc_requeue_1921.go`
- `backend/handlers/face_capture_second_doc_3328_test.go`
- `backend/handlers/second_doc_requeue_1921_test.go`
- `backend/handlers/face_capture_1790_test.go`（仅更新注释，不断言值）
- `backend/handlers/user_onboarding.go`（只读回归验证，不改代码）
- `backend/handlers/face_review.go`（只读参考：approve 后补建路径，不改代码）
- `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.up.sql`
- `backend/database/migrations/20261211001_face_capture_pending_per_kind_3328.down.sql`
- `scripts/verify-3328.sh`

文档：

- `docs/spec/api/api.md`
- `docs/cases/id-photos.md`
- `docs/ops/account-lifecycle.md`

证据产物：

- `docs/evidence/3328/plan.md`
- `docs/evidence/3328/R1-second-doc-survives.txt`
- `docs/evidence/3328/R2-index-per-kind.txt`
- `docs/evidence/3328/R3-resubmit-kind-scope.txt`
- `docs/evidence/3328/R4-approve-no-duplicate.txt`
- `docs/evidence/3328/R5-helper-requeue.txt`
- `docs/evidence/3328/R6-upload-other-regression.txt`
- `docs/evidence/3328/R7-docs.txt`
- `docs/evidence/3328/R8-build-compile.txt`
- `docs/evidence/3328/evidence.json`
- `docs/evidence/3328/pre-ready-3328.json`

### Workload

- Size: M
- Basis: 5 个 Go 文件（3 改 + 1 新测试 + 1 断言翻转）+ 2 个 migration（up/down 成对）+ 1 个证据 runner + 3 份文档（2 份核心）+ 8 条证据行
- Confidence: high

## 10. 执行顺序（`/work`）

1. `git merge --ff-only origin/develop`（对齐 `1c8861352`）→ `scripts/plan-source.sh --issue 3328 --fresh`。
2. 迁移 1.2 → `cd backend && go build ./...` → 定向 `go test ./handlers -run 'TestFaceCapturePendingIndexPerKind3328' -count=1`（先看 R2 红→绿：只加迁移即可让索引断言通过）。
3. 代码 1.3/1.4 + 测试 1.6（R1/R3/R4/R5/R6 依次红→绿）→ `go build ./...` + 定向 `-run '3328'`。
4. 文档 1.7；`scripts/contract-tokens.sh --plan docs/evidence/3328/plan.md --checklist` 对齐 token 后落地 `scripts/verify-3328.sh`。
5. `bash scripts/verify-3328.sh r1` … `r8`（首遍其余产物未落盘时 `RESULT: FAIL` 属预期；第二遍全 PASS）→ 提交产物 + `evidence.json` + `pre-ready-3328.json` → `pre-ready-check.sh 3328 --summary-file ... --changed-files ... --evidence-file ... --report docs/evidence/3328/pre-ready-3328.json`。

*Model: DeepSeek V4.1 Flash 1017*


## Accepted Plan (Rev 1)

Issue: #3831 — [Bug][Test] #3161 R8 用例与 #3561 证件照删除守卫口径冲突：in_lease 订单删除证件照预期 200 实际 409
Checks-Index: v1
Tags: bug, status:todo, size:S, code:go

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "backend/handlers/identity_invalidate_3161_test.go,scripts/verify-3831.sh,docs/evidence/3831/plan.md,docs/evidence/3831/R1-r8-guard-renewal.txt,docs/evidence/3831/R2-regression.txt" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`。
> * `WARN:CHECK_UNKNOWN_TAG status:todo`、`WARN:CHECK_UNKNOWN_TAG size:S`（流程/工作量标签，不是 checks 模块名；登记于 Decision Lock D5，不静默忽略）。
> * `WARN:CHECK_CAP dropped=core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,evidence-provenance.md`：未选模块不打开；本单仅改测试与证据，无产品代码/契约/文档变更（core-doc 已只读核对 `AGENTS.md` 身份/照片守卫与测试策略，无冲突）。
> * `frontend-diag` / `enum-validation` 由 selector 返回：本单不涉及前端运行时报错与新增硬编码枚举值（仅复用既有 `models.OrderStatusInLease` 夹具与既有状态码 `40900`，无新增字面量）；按内联最小步骤记录为不适用，无额外动作。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * `[Core Update Required]`：无（本单仅修正过期测试断言与证据，不改核心文档/API/UI/数据库）。

## 0. 现状核对（只读，baseline `origin/develop` @ `bcec60e3f`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | `TestIdentity3161R8ExistingOrderExempt` 用 `setupRenewalOrder` 创建 `status=in_lease` 订单后执行 `DELETE /api/user/id-photo?side=back`，断言 `http.StatusOK`（200） | `backend/handlers/identity_invalidate_3161_test.go:631-684`（删除断言在 `:659-661`） | 与 #3561 守卫口径冲突，测试恒红 |
| F2 | #3561 统一删除守卫：`unreturnedRentalOrderStatuses = in_lease/returning/expired`，`guardUnreturnedRentalForDelete` 在 `DeleteIdPhoto` / `AdminDeleteIdPhoto` / `PUT` 清空照片前拦截并返回 HTTP 409 + `{code:40900,message:"您有乐器未归还，不允许删除"}`；替换上传（`POST /api/user/id-photo`）不在删除守卫拦截范围 | `backend/handlers/id_photo_delete_guard.go:17-67`；`backend/handlers/user_onboarding.go:379`；`backend/handlers/user_onboarding.go:662`；`backend/handlers/user_staff.go:2791` | 产品行为按 #3561 正确，R8 用例过期 |
| F3 | R8 原意：既存 `in_lease` 订单在证件照变更（身份失效）后仍豁免重新实名，订单行不变、续期 `ConfirmRenewal` 返回 `20000`，且门禁调用点不扩张（`requireIdentityForOrder`=2、`requireSecondDocVerified`=1） | `backend/handlers/identity_invalidate_3161_test.go:644-684`；`docs/evidence/3161/plan.md:186`；`scripts/verify-3161.sh:365-388` | 修复必须保留原意，不能只改断言为 409 了事 |
| F4 | 合法替换上传路径 `UploadIDPhoto` 在旧键非空时走 `invalidatePrimaryIdentity(..., "changed")`，置 `face_verified=false`、清 method/at、写 `identity_invalidated` 审计并通知；不受 #3561 删除守卫拦截 | `backend/handlers/user_onboarding.go:197-253`；`backend/handlers/identity_invalidate_3161_test.go:159-207`（R1 已验证） | 可作为 R8 中「在租期证件变更」的合法路径 |
| F5 | #3561 回归测试 `TestIdPhotoDeleteGuard3561` 覆盖在租三状态 × front/back/other 删除 409/40900 零变化、管理员路径、非在租状态放行、PUT 清空拦截/替换放行、`has_unreturned_rental`；`TestIdPhotoDeleteWithdrawsPending3561` 覆盖删除撤回 | `backend/handlers/id_photo_delete_3561_test.go:245-...` | 作为回归面一并验证 |
| F6 | #3161 R8 合同 token（`EXISTING_ORDER_ROW_UNCHANGED=1`、`EXISTING_ORDER_RENEWAL_CODE=20000`、`EXISTING_ORDER_PAY_GATE_EXIT=0`、`IDENTITY_GATE_CALL_SITES=2`、`SECOND_DOC_GATE_CALL_SITES=1`）在修复后仍成立；`docs/evidence/3161/evidence.json` 历史行无需改口径 | `docs/evidence/3161/plan.md:254`；`docs/evidence/3161/R8-existing-order-exempt.txt` | 保持 token 值不变，避免改写 #3161 冻结合同 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 期望 | 具体处置步骤 |
|---|---|
| 同步 #3161 R8 用例与 #3561 删除守卫口径：验证在租订单删除身份证照返回 409/40900 且不写库 | D1：R8 先执行 `DELETE side=back`，断言 HTTP 409 + code 40900 + message「您有乐器未归还，不允许删除」，并断言用户照片/认证态/审计/通知零变化；新增 token `EXISTING_ORDER_DELETE_BLOCKED=1`、`EXISTING_ORDER_PHOTO_UNCHANGED=1` |
| 将「既有订单豁免」场景改为不会被 #3561 守卫拦截的合法路径，同时保留 renewal 豁免校验，确保仍覆盖 #3161 原意 | D1：随后经合法替换上传 `POST /api/user/id-photo side=back` 触发 `invalidatePrimaryIdentity`（`face_verified=false`、审计+1），断言订单行（status/deposit/deposit_tier/updated_at）不变，再 `POST /api/orders/:id/renewal/confirm` 仍 `20000`、pay gate exit 0；新增 token `EXISTING_ORDER_REPLACE_INVALIDATED=1` |
| 更新 `docs/evidence/3161` 相关 R8 断言/证据（如需要） | 3161 R8 合同 token 与期望值不变，不改写 #3161 计划/evidence.json（保留历史提交证据）；#3831 新增 R1 产物以同一批 token + 新守卫 token 重新证明 R8 用例 PASS（见 D2） |
| 回归：`TestIdentity3161R*` 与 `TestIdPhotoDeleteGuard*` 全部通过 | D2 R2：定向运行 `TestIdentity3161R1`–`R8`（8 个）+ `TestIdPhotoDeleteGuard3561` + `TestIdPhotoDeleteWithdrawsPending3561`（2 个）+ `go build ./...`；输出 8/2 通过计数与退出码 token |

## 变更设计（实现前锁定）

### D1 `backend/handlers/identity_invalidate_3161_test.go::TestIdentity3161R8ExistingOrderExempt` 对齐 #3561 守卫并保留 #3161 原意

1. 保留现有夹具：`setupMockIAMAndDB` + `testfixtures.SetupWechatPayMock` + 已实名用户（front=`/uploads/media/r8-front.jpg`、back=`/uploads/media/r8-back.jpg`）+ `setupRenewalOrder(t, tenantID, userID, orgID, 0)`（`status=in_lease`）；`deleteRouter := identityRouter3161(testutil.MakeCustomer(tenantID, userID), false)`（该路由同时注册 `POST /api/user/id-photo` 与 `DELETE /api/user/id-photo`）。
2. 在租删除必须先被 #3561 守卫拦截（负例/口径对齐）：
   - `httpCode, body := deleteIDPhoto3161(t, deleteRouter, "back")`
   - `require.Equal(t, http.StatusConflict, httpCode, body)`；解析/断言响应 body 含 `"code":40900` 且 `message` 逐字等于 `unreturnedRentalDeleteMessage`（`您有乐器未归还，不允许删除`）；
   - 重读用户行：`FaceVerified == true`、`IdPhotoBack` 仍为 `/uploads/media/r8-back.jpg`、`IdPhotoFront` 仍为 `/uploads/media/r8-front.jpg`；`countAudit3161(t, db, userID, AuditActionIdentityInvalidated) == 0`、`countNotify3161(t, db, userID) == 0`（零写库/零副作用）；
   - `emit3161(t, "EXISTING_ORDER_DELETE_BLOCKED", 1)`、`emit3161(t, "EXISTING_ORDER_PHOTO_UNCHANGED", 1)`（由断言保护，失败即测试失败）。
3. 在租期通过合法替换上传使身份失效（保留 #3161 原意：既有订单豁免重新实名）：
   - `upCode, upBody := uploadIDPhoto3161(t, deleteRouter, "back")`；`require.Equal(t, http.StatusOK, upCode, upBody)`；
   - 重读用户行：`FaceVerified == false`、`IdPhotoBack != nil && *IdPhotoBack != "" && *IdPhotoBack != "/uploads/media/r8-back.jpg"`、`countAudit3161(t, db, userID, AuditActionIdentityInvalidated) == 1`；
   - `emit3161(t, "EXISTING_ORDER_REPLACE_INVALIDATED", 1)`。
4. 保持既有订单豁免断言不变：
   - `after` 与 `before` 的 `Status`/`DepositTier`/`Deposit`/`UpdatedAt` 全部相等 → `EXISTING_ORDER_ROW_UNCHANGED=1`；
   - `renewalRouter(tenantID, userID)` 调 `POST /api/orders/:id/renewal/confirm`（`additional_days=3`），断言 `resp.Code == 20000`；`EXISTING_ORDER_RENEWAL_CODE` 输出实际码、`EXISTING_ORDER_PAY_GATE_EXIT=0`（`resp.Code == BIZNeedIdentity || BIZNeedSecondDoc` 为假）。
5. 不修改 R1–R7、不删除任何既有断言、不新增生产代码/路由/模型/迁移；不改变 `deleteIDPhoto3161`/`uploadIDPhoto3161` helper；不改 #3161 R8 既有 token 名称或值。

### D2 证据 runner `scripts/verify-3831.sh`（新增）

- 结构沿用 `scripts/verify-3161.sh` / `scripts/verify-3819.sh`：`source scripts/verify-lib.sh`；首行 provenance 由 `verify_lib_provenance 3831` 生成；末行由 `verify_lib_finish 3831` 输出 `RESULT: PASS|FAIL`；支持 `r1|r2|all`；重命令（`go test` / `go build`）逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 持锁；测试库环境沿用 `POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`POSTGRES_USER=tuneloop_user`、`POSTGRES_PASSWORD=trust`、`TUNELOOP_TEST_DB=tuneloop_test_3831`、`TUNELOOP_DB_SIMPLE_PROTOCOL=1`（不可达非 0，禁 skip）。
- `r1` → `docs/evidence/3831/R1-r8-guard-renewal.txt`：
  - 运行 `cd backend && heavy go test ./handlers -run '^TestIdentity3161R8ExistingOrderExempt$' -count=1 -v`；
  - 从 `-v` 日志解析 `#3161` 前缀 token：`EXISTING_ORDER_DELETE_BLOCKED`、`EXISTING_ORDER_PHOTO_UNCHANGED`、`EXISTING_ORDER_REPLACE_INVALIDATED`、`EXISTING_ORDER_ROW_UNCHANGED`、`EXISTING_ORDER_RENEWAL_CODE`、`EXISTING_ORDER_PAY_GATE_EXIT`，缺失即 `MISSING_TOKEN` 并判 FAIL；
  - 追加 `verify_lib_emit "R1_GO_TEST_EXIT=$rc"`；断言 7 个 token 取期望值（见合同）。
- `r2` → `docs/evidence/3831/R2-regression.txt`：
  - 运行 `cd backend && heavy go test ./handlers -run '^(TestIdentity3161R[1-8].*|TestIdPhotoDeleteGuard3561|TestIdPhotoDeleteWithdrawsPending3561)$' -count=1 -v`；解析 `--- PASS: TestIdentity3161R` 计数（期望 8）与 `--- PASS: TestIdPhotoDeleteGuard3561` / `TestIdPhotoDeleteWithdrawsPending3561` 计数（期望 2）；
  - 运行 `cd backend && heavy go build ./...`；记录退出码；
  - emit `R2_GO_TEST_EXIT`、`R2_IDENTITY_R_PASS_COUNT`、`R2_DELETE_GUARD_PASS_COUNT`、`R2_BUILD_EXIT`；任一子命令非 0 或计数不符即 MODE_FAIL。
- 产物仅写 `docs/evidence/3831/R1-r8-guard-renewal.txt`、`docs/evidence/3831/R2-regression.txt`；`dirty=false` 在 fix commit 后干净工作树生成；不跑全量 `go test ./...`（仅定向 `-run` + `go build ./...`），全量由批次 gate 承担。
- `/work` 在 fix commit 后运行 `bash scripts/verify-3831.sh all` 生成 R1/R2，并按 schema v1 写 `docs/evidence/3831/evidence.json`（每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `frontend-diag.md` / `enum-validation.md`）与 `docs/evidence/3831/pre-ready-3831.json`。

## 被翻转的既有断言

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `backend/handlers/identity_invalidate_3161_test.go:659-661` | `in_lease` 订单 `DELETE /api/user/id-photo?side=back` 预期 `200` | 预期 `409` + `code=40900` + message「您有乐器未归还，不允许删除」，且用户照片/认证态/审计/通知零变化 | #3561 统一删除守卫（`backend/handlers/id_photo_delete_guard.go`）产品口径：在租/逾期/归还中禁止删除；本单 #3831 修复过期断言 |
| `backend/handlers/identity_invalidate_3161_test.go:663-684`（原删除后订单不变+续期） | 依赖上述 200 删除后检查订单不变与续期 | 仍检查订单不变 + 续期 `20000`，但失效来源改为合法替换上传 `POST /api/user/id-photo side=back`（200，`face_verified=false`） | 保留 #3161 R8 原意（既存订单豁免重新实名），同时不违反 #3561 删除守卫 |

其余 `TestIdentity3161R1`–`R7`、`TestIdPhotoDeleteGuard3561`、`TestIdPhotoDeleteWithdrawsPending3561` 断言全部保持通过，不翻转。

## Dependencies

无

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| `go test ./handlers -run '^TestIdentity3161R8ExistingOrderExempt$'` 恒红：删除证件照预期 200 实际 409/40900 | `develop` 上运行 #3161 R8 用例（订单 fixture 为 `in_lease`） | #3561 新增 `guardUnreturnedRentalForDelete` 统一拦截在租订单删除；#3161 R8 断言未随口径更新 | 既有 #3161 R8 测试在合并 #3561 后未纳入定向回归；#3561 测试用独立夹具未覆盖 #3161 R8 | 任何「有在租订单 + 删除/清空证件照」的既有用例（`grep -rn 'deleteIDPhoto3161\|side=back'` 核对；仅 R8 构造 in_lease 订单） | 测试层：`identity_invalidate_3161_test.go::TestIdentity3161R8ExistingOrderExempt` 断言对齐 409 并改用合法替换上传触发失效 | 红：当前 HEAD 运行 R8 失败（DELETE 返回 409 但测试 require 200）；绿：修复后 R1/R2 产物 PASS 且 token 期望值满足 | #3831 R2 定向回归同时覆盖 `TestIdentity3161R*` 与 `TestIdPhotoDeleteGuard*`，防止再次漂移 |
| 在租/逾期/归还中删除证件照被误放行（守卫回归） | 用户存在 `in_lease`/`returning`/`expired` 订单时调用 `DELETE /api/user/id-photo` | `guardUnreturnedRentalForDelete` 必须在任何文件/DB/审计/通知副作用之前执行 | 若只改 R8 测试为 409 而不保留守卫回归，守卫失效可能被漏掉 | `AdminDeleteIdPhoto`、`PUT /api/users/me` 清空、`PUT /api/admin/user-management/:id` 清空 | 生产代码不改（#3561 守卫已正确）；R2 定向回归 `TestIdPhotoDeleteGuard3561` 锁定 | R2 `R2_DELETE_GUARD_PASS_COUNT=2`；失败即暴露 | 固定回归测试集包含 `TestIdPhotoDeleteGuard3561` 与 `TestIdPhotoDeleteWithdrawsPending3561` |
| R8 只把 200 改成 409 导致「既有订单豁免身份门禁」原意覆盖丢失 | 仅机械修过期断言 | 为让测试变绿的最小改法会跳过「失效后仍可续期」证明 | 原 R8 的价值是既存订单续期不受身份失效影响 | 续期/支付链路身份门禁调用点 | 测试同时覆盖删除被拦截 + 合法替换上传失效 + 续期 20000 | R1 要求 `EXISTING_ORDER_REPLACE_INVALIDATED=1` 且 `EXISTING_ORDER_RENEWAL_CODE=20000` | R1 token 同时锁定失效事实与续期豁免 |
| 在租删除被 409 后用户照片/认证态/审计/通知仍被写入（部分副作用） | 守卫检查晚于文件删除或 DB 更新 | #3561 要求守卫先于任何副作用 | 只看 HTTP 状态码不足 | `DeleteIdPhoto` / `AdminDeleteIdPhoto` 两个入口 | 生产实现既有顺序已正确；R1 在测试中断言用户行与 audit/notify 计数均不变 | `EXISTING_ORDER_PHOTO_UNCHANGED=1` 与零审计/零通知断言 | R1 负例：照片被清或出现审计/通知 → 测试失败 |
| 合法替换上传被误加删除守卫拦截，导致在租用户无法更新证件 | 实现者为对齐删除守卫而错误拦截 `POST /api/user/id-photo` | #3561 设计明确只拦截删除与 PUT 清空，替换上传是合法失效路径 | 缺少在租期合法替换上传的集成覆盖 | `UploadIDPhoto` `side=front/back/other` | 生产代码不改；R1 走合法替换上传 `side=back` 断言 200 + 失效 | `EXISTING_ORDER_REPLACE_INVALIDATED=1`；若上传 409/500 则 require 失败 | R1 同时验证上传未被守卫误伤 |
| 替换上传只改照片列但未重置 `face_verified`（失效逻辑回归） | 在租期替换上传后 `face_verified` 仍为 true | #3161 要求替换已有键即 `invalidatePrimaryIdentity` | R8 旧断言只看删除后的订单行，未显式断言 `face_verified=false` | `PUT /api/users/me` 改照、删除路径 | 生产 `UploadIDPhoto` 既有失效已存在；R1 显式重读用户行断言 `FaceVerified=false` + 审计 1 条 | 负例：`FaceVerified` 仍 true → `EXISTING_ORDER_REPLACE_INVALIDATED` 断言失败 | R1 断言用户行事实而非仅 token |
| 修复测试夹具时把续期支付 mock 或 IAM openid stub 破坏，导致续期假失败 | 修改 R8 夹具或路由构造方式 | 续期链路依赖 `testfixtures.SetupWechatPayMock` 与 `setupRenewalIAMStub` | 续期失败可能被误判为身份门禁问题 | `TestRenewal_*` 夹具复用方 | 保留原夹具调用顺序；R1 断言 `resp.Code == 20000` 且 `EXISTING_ORDER_PAY_GATE_EXIT=0` | 负例：续期码非 20000 或 gate exit 为 1 → R1 FAIL | 保留既有 helper 调用与订单 `EndDateOffset=0` 设置 |
| 证据 runner 未走 `verify-lib.sh` 或误跑全量 `go test ./...` 被 pre-ready 判红 | 新增 `scripts/verify-3831.sh` 时手写 token 或使用全量命令 | #3046 证据合同要求 token 单一来源与 `verify_lib_finish` 对账；#2651 禁止逐 Issue 全量 | 若 runner 只输出手打 token，pre-ready P12/P20 失败 | 其他 `scripts/verify-*.sh` | D2 统一 `source scripts/verify-lib.sh` + `verify_lib_finish 3831`，仅定向 `-run` + `go build ./...` | R1/R2 合同行 exit 0 且首尾 provenance/RESULT；负例列出全量痕迹判 FAIL | 产物由 runner 生成并由 contract-tokens 对账 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 R8 用例对齐 #3561 守卫并保留既存订单豁免：在租删除 409/40900 零变化 + 合法替换上传失效 + 订单行不变 + 续期 20000 | `backend/handlers/identity_invalidate_3161_test.go`、`scripts/verify-3831.sh` | `DELETE /api/user/id-photo?side=back`、`POST /api/user/id-photo`（side=back）、`POST /api/orders/:id/renewal/confirm`；`bash scripts/verify-3831.sh r1`（Go handler 定向测试 `TestIdentity3161R8ExistingOrderExempt`） | 用户已实名 + `setupRenewalOrder` 创建 `in_lease` 订单；先删除（被守卫拦截），再替换上传（合法失效），再续期 | linux Go handler + 真实测试库 + 微信支付 mock | 删除返回 HTTP 409 + code 40900 + message「您有乐器未归还，不允许删除」且用户照片/`face_verified=true`/审计/通知零变化（`EXISTING_ORDER_DELETE_BLOCKED=1`、`EXISTING_ORDER_PHOTO_UNCHANGED=1`）；替换上传 200 且 `face_verified=false`、审计 1 条（`EXISTING_ORDER_REPLACE_INVALIDATED=1`）；订单行 status/deposit/deposit_tier/updated_at 不变（`EXISTING_ORDER_ROW_UNCHANGED=1`）；续期码 `20000`、不报身份/第二证件（`EXISTING_ORDER_PAY_GATE_EXIT=0`）；定向用例退出码 0 | `bash scripts/verify-3831.sh r1` → `docs/evidence/3831/R1-r8-guard-renewal.txt` |
| R2 定向回归：`TestIdentity3161R*` 8 个 + `TestIdPhotoDeleteGuard3561`/`TestIdPhotoDeleteWithdrawsPending3561` 2 个通过 + `go build ./...` | `backend/handlers/identity_invalidate_3161_test.go`、`scripts/verify-3831.sh` | `bash scripts/verify-3831.sh r2`（Go handler 定向 `-run` 回归 + 后端编译） | fix commit 后干净工作树（Go + 测试库可用） | linux 后端（Go 编译与定向测试） | `R2_GO_TEST_EXIT=0`、`R2_IDENTITY_R_PASS_COUNT=8`、`R2_DELETE_GUARD_PASS_COUNT=2`、`R2_BUILD_EXIT=0` | `bash scripts/verify-3831.sh r2` → `docs/evidence/3831/R2-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | httptest 生产路由 + 生产 handler + 真实测试库 + 微信支付 mock（`DeleteIdPhoto` → `UploadIDPhoto` → `ConfirmRenewal`） |
| R2 | runtime | Go handler 定向回归 + `go build ./...` 编译退出码（非全量测试） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 用户已实名（front/back 非空）+ `setupRenewalOrder(..., 0)` 创建 `status=in_lease` 订单（复用 `renewal_test.go` 夹具）；微信支付 mock；IAM openid stub | `DeleteIdPhoto`（409 拦截）→ `UploadIDPhoto`（替换失效）→ `ConfirmRenewal` | `docs/evidence/3831/R1-r8-guard-renewal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EXISTING_ORDER_DELETE_BLOCKED=1` `EXISTING_ORDER_PHOTO_UNCHANGED=1` `EXISTING_ORDER_REPLACE_INVALIDATED=1` `EXISTING_ORDER_ROW_UNCHANGED=1` `EXISTING_ORDER_RENEWAL_CODE=20000` `EXISTING_ORDER_PAY_GATE_EXIT=0` `R1_GO_TEST_EXIT=0` | 删除返回 200（旧断言未更新）→ 测试失败/`R1_GO_TEST_EXIT` 非 0；删除拦截后仍写照片/认证态/审计/通知 → `EXISTING_ORDER_PHOTO_UNCHANGED` 断言失败；替换上传未失效（`face_verified` 仍 true）→ `EXISTING_ORDER_REPLACE_INVALIDATED` 断言失败；订单行被改 → `EXISTING_ORDER_ROW_UNCHANGED` 变 0；续期被身份门禁拦 → `EXISTING_ORDER_RENEWAL_CODE` 非 20000 或 `EXISTING_ORDER_PAY_GATE_EXIT` 变 1 |
| R2 | fix commit 后干净工作树；Go 与测试库可用；定向 regex 覆盖 `TestIdentity3161R1`–`R8` 与 `TestIdPhotoDeleteGuard3561` / `TestIdPhotoDeleteWithdrawsPending3561` | `bash scripts/verify-3831.sh r2`（`go test ./handlers -run ...` + `go build ./...`） | `docs/evidence/3831/R2-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_GO_TEST_EXIT=0` `R2_IDENTITY_R_PASS_COUNT=8` `R2_DELETE_GUARD_PASS_COUNT=2` `R2_BUILD_EXIT=0` | 任一 `TestIdentity3161R*` 失败 → `R2_IDENTITY_R_PASS_COUNT` ≠ 8 或 `R2_GO_TEST_EXIT` 非 0；任一删除守卫测试失败 → `R2_DELETE_GUARD_PASS_COUNT` ≠ 2；后端编译失败 → `R2_BUILD_EXIT` 非 0；出现全量 `go test ./...` 痕迹 → 判 FAIL |

### Assertions

- **R1**：`EXISTING_ORDER_DELETE_BLOCKED=1`、`EXISTING_ORDER_PHOTO_UNCHANGED=1`、`EXISTING_ORDER_REPLACE_INVALIDATED=1`、`EXISTING_ORDER_ROW_UNCHANGED=1`、`EXISTING_ORDER_RENEWAL_CODE=20000`、`EXISTING_ORDER_PAY_GATE_EXIT=0`、`R1_GO_TEST_EXIT=0`。用户面语义：在租订单删除证件照被 409/40900 逐字文案拒绝且零副作用；合法替换上传仍会使实名失效；既存订单行不变、续期照常 `20000`。
- **R2**：`R2_GO_TEST_EXIT=0`、`R2_IDENTITY_R_PASS_COUNT=8`、`R2_DELETE_GUARD_PASS_COUNT=2`、`R2_BUILD_EXIT=0`。语义：`TestIdentity3161R*` 全部 8 个与 `TestIdPhotoDeleteGuard*` 两个守卫用例全部通过，后端编译通过。
- **provenance**：2 份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`；token 唯一源为本计划 `## Evidence Contract`，runner 经 `scripts/verify-lib.sh` + `verify_lib_finish 3831` 对账。
- **negative（全局）**：产物不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`EMIT_INVALID:`、`MISSING_TOKEN:`；不得使用 `tmp/` 或仓库外路径作为产物；不得以全量 `go test ./...` 代替定向行级证据。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3831/R1-r8-guard-renewal.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3831/R2-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3831/pre-ready-3831.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3831.sh r1` | `docs/evidence/3831/R1-r8-guard-renewal.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；7 个 token 取断言列值 | `EXISTING_ORDER_DELETE_BLOCKED=1`、`EXISTING_ORDER_PHOTO_UNCHANGED=1`、`EXISTING_ORDER_REPLACE_INVALIDATED=1`、`EXISTING_ORDER_ROW_UNCHANGED=1`、`EXISTING_ORDER_RENEWAL_CODE=20000`、`EXISTING_ORDER_PAY_GATE_EXIT=0`、`R1_GO_TEST_EXIT=0` | 删除仍能成功（旧断言 200）→ `R1_GO_TEST_EXIT` 非 0；在租删除产生副作用或照片被清 → `EXISTING_ORDER_PHOTO_UNCHANGED` 变 0；替换上传未使 `face_verified=false` → `EXISTING_ORDER_REPLACE_INVALIDATED` 变 0；订单行被修改 → `EXISTING_ORDER_ROW_UNCHANGED` 变 0；续期被身份门禁拦 → `EXISTING_ORDER_RENEWAL_CODE` 非 20000 或 `EXISTING_ORDER_PAY_GATE_EXIT` 变 1 | dev |
| R2 | `bash scripts/verify-3831.sh r2` | `docs/evidence/3831/R2-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；4 个 token 取断言列值 | `R2_GO_TEST_EXIT=0`、`R2_IDENTITY_R_PASS_COUNT=8`、`R2_DELETE_GUARD_PASS_COUNT=2`、`R2_BUILD_EXIT=0` | 任一 `TestIdentity3161R*` 失败 → `R2_IDENTITY_R_PASS_COUNT` ≠ 8 或 `R2_GO_TEST_EXIT` 非 0；删除守卫回归失败 → `R2_DELETE_GUARD_PASS_COUNT` ≠ 2；`go build ./...` 失败 → `R2_BUILD_EXIT` 非 0；出现全量套件痕迹 → 判 FAIL | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  1. Issue #3831 正文：`develop` 上 `TestIdentity3161R8ExistingOrderExempt` 删除 `in_lease` 订单身份证照预期 200 实际 409/40900；产品行为按 #3561 守卫正确，属用例过期；要求同步 R8 用例口径、更新 3161 R8 证据（如需要）、回归 `TestIdentity3161R*` 与 `TestIdPhotoDeleteGuard*`。
  2. 实现真值（baseline `origin/develop` @ `bcec60e3f`）：`backend/handlers/identity_invalidate_3161_test.go:631-685`；`backend/handlers/id_photo_delete_guard.go:1-67`；`backend/handlers/user_onboarding.go:197-253,331-444`；`backend/handlers/renewal.go:61-83,237-360`；`scripts/verify-3161.sh:365-388`。
  3. 既有回归面：`backend/handlers/id_photo_delete_3561_test.go`（`TestIdPhotoDeleteGuard3561` / `TestIdPhotoDeleteWithdrawsPending3561`）；`backend/handlers/identity_invalidate_3161_test.go` R1–R7。
- **差异核对（只读）**：仅 R8 用例与 #3561 守卫冲突；修复仅改测试断言 + 新增证据 runner/产物，不改生产 handler、模型、迁移、API、前端、核心文档。若 `/work` 前基线漂移或同文件已有冲突修改，按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **损坏输入/拒绝规则**
  - 缺失/无法解析的 `#3161` token → `MISSING_TOKEN` 并判 FAIL，不得 silent -1。
  - 测试库不可达 → runner 非 0（禁 skip）；`go test`/`go build` 任一失败 → 对应 token 非期望并判 FAIL。
  - in_lease 订单删除返回非 409/40900 或 message 非逐字 → R1 失败。
- **工具预检 / 盲区**
  1. 本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint.sh` / `contract-tokens.sh --lint-plan`），未运行 `go` / `node` / `npm` / `make` / 全量 pre-ready，未创建 worktree。
  2. 定向 Go 测试需 PostgreSQL 测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB`）；由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 运行；不跑全量 `go test ./...`（由批次 gate 承担）。
  3. 不涉及 UI 渲染/weapp 构建（无前端改动）；`frontend-diag` / `enum-validation` 不适用已登记 D5。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 R8 口径方案 | Architect | 采用「在租删除 409/40900 零副作用 + 合法替换上传触发失效 + 订单行不变 + 续期 20000」组合；不删除 R8 原意，不只改断言为 409 | 已锁定，R1 合同 |
| D2 token 与 #3161 合同边界 | Architect | 保留 #3161 R8 既有 token 名与值（`EXISTING_ORDER_ROW_UNCHANGED` / `EXISTING_ORDER_RENEWAL_CODE` / `EXISTING_ORDER_PAY_GATE_EXIT` / 调用点计数不变）；仅新增 `EXISTING_ORDER_DELETE_BLOCKED` / `EXISTING_ORDER_PHOTO_UNCHANGED` / `EXISTING_ORDER_REPLACE_INVALIDATED`；不改写 `docs/evidence/3161/evidence.json` 或 #3161 plan 合同（历史证据保留） | 已锁定；若需改 #3161 合同 → 走 `plan_gap` 回 Architect |
| D3 修复范围 | Architect | 仅修改 `backend/handlers/identity_invalidate_3161_test.go` R8 用例，新增 `scripts/verify-3831.sh` 与 `docs/evidence/3831/*`；不改生产代码/迁移/前端/核心文档 | 已锁定，Out of Scope 登记 |
| D4 证据运行边界 | Architect | runner 严格 source `verify-lib.sh` + `verify_lib_finish 3831`；只跑定向 `-run` + `go build ./...`；不跑全量 `go test ./...` / 全量 pre-ready | 已锁定，R1/R2 合同 |
| D5 selector 告警与标签登记 | Architect | `WARN:CHECK_UNKNOWN_TAG status:todo`/`size:S` 为流程/工作量标签；selector 返回 5 模块（`light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`frontend-diag.md`/`enum-validation.md`）；`checks_applied` 按此写入；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED` | 已登记，不静默忽略 |

## Out of Scope

- 不修改 `backend/handlers/id_photo_delete_guard.go`、`user_onboarding.go`、`user_staff.go`、`user_management.go` 等生产代码（#3561 守卫行为是正确产品口径，本单只同步过期测试）。
- 不修改 `backend/handlers/identity_invalidate_3161_test.go` 的 R1–R7 用例或 `backend/handlers/id_photo_delete_3561_test.go`。
- 不改写 `docs/evidence/3161/plan.md`、`docs/evidence/3161/evidence.json`、`docs/evidence/3161/R8-existing-order-exempt.txt` 历史证据（token 值未变，历史记录保留）。
- 不修改核心文档、API/UI 规格、数据库模型或迁移；不新增端点/字段/枚举字面量。
- 不运行全量 `go test ./...`、全量 pre-ready、前端构建或 `make`；全量 gate 由批次/父级 gate 承担。

### Workload

- Size: S
- Basis: 1 个测试文件（`backend/handlers/identity_invalidate_3161_test.go` 单函数更新）+ 1 个新增证据 runner（2 行合同/R1–R2 产物）+ 5 个证据/计划元数据文件；无生产代码/migration/新端点/外部依赖；重命令仅定向 Go 测试与 `go build ./...`。
- Confidence: high（根因唯一、#3561 守卫与 #3161 R8 原意均已在源码核对，合法替换上传路径有 R1 先例）。

### Files（变更文件清单）

实现/测试：

- `backend/handlers/identity_invalidate_3161_test.go`
- `scripts/verify-3831.sh`

证据产物：

- `docs/evidence/3831/plan.md`
- `docs/evidence/3831/R1-r8-guard-renewal.txt`
- `docs/evidence/3831/R2-regression.txt`
- `docs/evidence/3831/evidence.json`
- `docs/evidence/3831/pre-ready-3831.json`

*Model: DeepSeek V4.1 Flash 1214*


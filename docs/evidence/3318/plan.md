## Accepted Plan (Rev 1)

Issue: #3318 — [Bug] POST /api/merchants 非原子：5xx 响应可残留商户行（重试撞「商户名已存在」）
Checks-Index: v1

Tags: bug, code:go, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/merchant.go,backend/handlers/merchant_create_atomic_3318_test.go,scripts/verify-3318.sh,docs/spec/api/api.md,docs/evidence/3318/plan.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`
> （选择器输出 `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,evidence-provenance.md`；cap=5 截断，非错误。）
> * 被丢弃模块逐条记 `SKIP:CHECK_NOT_SELECTED <module>`，其硬要求由 `AGENTS.md` 既有规则承载：
>   `silent-error-check`（失败注入与错误映射不得静默吞错，见 §3.3）、`reachability`（事务块的两个写与唯一 5xx 映射的调用面见 §3.2/§3.4）、
>   `core-doc-check` / `core-update-audit`（`docs/spec/api/api.md` 属核心文档 → `## Core Update`）、
>   `db-migration-check`（**零 migration**：只改写入顺序/事务边界，不改表结构）、`evidence-provenance`（`verify_lib_provenance`）。
> * `frontend-diag` 记 `SKIP:NOT_APPLICABLE`：本单零前端改动（前端「失败后核对结果」是姊妹单 #3319）。
> * `enum-validation`：本单不新增枚举/字面量（唯一新符号是 unexported 错误类型 `createMerchantLocalWriteError`）。
> * 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`bug` / `code:go` 均在 `prompts/checks/index.tsv` 注册）。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git fetch|log|diff|show` / `grep` / `sed` / `awk` / `ls` / `bash <selector>` / `bash ~/.config/opencode/scripts/work_deps.sh 3318`；
>   **未**跑 `go build/test`、`make`、全量 pre-ready，未创建 worktree，未连数据库。行为证据（R1–R5）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对，`origin/develop` @ `874252558`；`backend/handlers/merchant.go` 与该 ref 逐字相同）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 本地写顺序：`tenants` upsert（WARN）→ `merchants` insert（**已提交**）→ IAM bind（WARN）→ `initSystemRoles`（WARN）→ IAM 角色模板 assign（只进 `roleErrors`）→ `users` 镜像 update | `merchant.go:401-408` / `:410-417` / `:419-433` / `:435-439` / `:441-492` / `:494-527` | insert 之后仍有两条非 2xx 出口 |
| insert 成功后的非 2xx 出口只有两处 | `merchant.go:519`、`:524`（`awk 'NR>410 && /c\.JSON\(http\.Status/ {print NR}' backend/handlers/merchant.go` → `412`（insert 自身失败分支）、`519`、`524`、`569`（201）） | 即 Issue 正文的 `:517/:522` 分支 |
| 镜像 update 不依赖 `merchant.ID` | `merchant.go:498-514`（只用 `iamOrgID` / `adminIAMSub` / `bindQueued` / `adminIAMStatus` / `mirror`） | 因此可整体前移到 insert 之前 |
| 重试被本地同名预检挡下 | `merchant.go:217-224`（`40002 商户名已存在`） | 现象「第一次失败、第二次已存在」 |
| IAM 同名组织复用补偿已存在 | `merchant.go:344-367`（`strings.Contains(err.Error(), "name conflict")` → `ListOrganizationsWithToken` 复用同名 `iamOrgID`；`:362-365` 的 `uuid.Nil` 兜底） | 哨兵 `ErrOrganizationNameConflict` 文本为 `iam organization name conflict`（`services/iam_client.go:58`、`:72`），子串判定成立 |
| 测试库是真 PostgreSQL（template 克隆） | `backend/handlers/testfixtures/template.go`（`CREATE DATABASE … TEMPLATE`）+ `backend/handlers/main_test.go:135-200`（`TUNELOOP_TEST_DB` 白名单） | 事务内任一语句报错 ⇒ 整个事务 `aborted`，后续语句必 fail（**不能**把 WARN-only 写放进事务） |
| GORM `Begin` 继承 `Statement.Context` | `gorm.io/gorm/finisher_api.go:665-669`（`Session(&Session{Context: db.Statement.Context, …})`）；先例 `backend/handlers/face_capture.go:151-168`、`backend/handlers/instrument_loss.go:299` | 租户作用域回调（`backend/database/db.go:70-73`）在事务内仍生效 |
| 失败注入已有先例 | `backend/handlers/merchant_error_sanitize_2592_test.go:78-86`（`Callback().Update().Before("gorm:update")` + `AddError` + `Remove`）；`backend/handlers/user_account_cancel_test.go:662-690`（注入失败 + 事务回滚断言） | 本单 R1/R2 沿用同一手法 |
| `initSystemRoles` 只 WARN，不是错误出口 | `merchant.go:435-439` 调用；`:1090-1131` 定义（写 `roles` 表 `:1103-1111` + IAM 同步 `:1114-1131`） | 不得放进事务（Postgres 会中毒） |
| 三条 500 文案无既有测试断言 | `grep -rn 'failed to persist merchant admin roles\|failed to encode merchant admin roles\|Failed to create merchant' --include='*.go' --include='*.md' .`（`tmp/` 快照除外）→ 仅命中 `merchant.go` 自身 | 文案可原样保留，也可被本单断言 |
| `api.md` 已登记端点/字段/错误码，但**无失败原子性口径** | `docs/spec/api/api.md:8053-8136`（`POST /api/merchants` 请求/响应/错误码 `40002`/`40001`/`40900`） | 属核心文档 → 本单补一段 |
| 既有 `deferred_roles`/roles 镜像口径 | `backend/handlers/merchant_create_deferred_2819_test.go:199-322`（三例）、`merchant.go:509-526`（#2647 镜像形状） | 本单不得改断言、不得改形状 |

## 1. 不变量与判定口径

> **不变量（Issue 原文）**：同一 `POST /api/merchants` 请求返回任何 4xx/5xx ⇒ 该请求**没有**留下 `merchants` 行。
> **本单选择的强化（Option 1 的收益）**：本地写单元 = `users` 管理员镜像 + `merchants` insert，二者**整体提交或整体回滚**（insert 失败时镜像也不得留下）。

判定口径（唯一实现 = `CreateMerchant` 内的事务块，其它位置不得再写本地行）：

| 场景 | 事务内行为 | 响应 | `merchants` 行 | `users` 镜像 |
|---|---|---|---|---|
| 镜像编码失败（`setUserRolesMirror`） | 返回 `createMerchantLocalWriteError` → 回滚 | `500` / `50000` `failed to encode merchant admin roles: …` | 0 | 未变 |
| 镜像写入失败（`tx.Model(&models.User{})…Updates`） | 同上 → 回滚 | `500` / `50000` `failed to persist merchant admin roles: …` | 0 | 未变 |
| `tx.Create(&merchant)` 失败 | 同上 → 回滚 | `500` / `50000` `Failed to create merchant: …` | 0 | **未变**（回滚） |
| 全部成功 | commit | `201` / `20100` | 1 | org/tenant/role/roles/status 写入 |
| 事务 begin/commit 基础设施失败 | 无提交 | `500` / `50000` `Failed to create merchant: <err>` | 0 | — |

## 2. 实现设计（实现前锁定）

### 2.1 选择 Option 1（事务），并说明为何不选 Option 2（纯重排）

| 方案 | 满足 Issue 不变量 | 优点 | 代价 | 结论 |
|---|---|---|---|---|
| **Option 1 事务**（本单） | ✅ | 两个本地写成为一个原子单元：insert 失败时镜像也回滚；可用一条断言（R2）与正常态区分 | 需把 IAM 调用移出事务（保持短事务），并新增一个 unexported 错误类型做映射 | **采用** |
| Option 2 纯重排 | ✅（仅「5xx ⇒ 无商户行」） | diff 更小、零事务语义 | insert 失败会留下「镜像已改、商户行不存在」的反向脏数据，且该形态与正常态难以用断言区分（只能靠人工审阅） | 不采用 |

### 2.2 事务边界（精确到「搬哪几块」）

```
① IAM：CreateOrGetUser（邀请分支）/ CreateOrganization(+ name-conflict recovery)   不变
② tenants upsert（OnConflict DoNothing，失败只 WARN）                              不变（事务外，见 D3）
③ IAM bind → bindQueued                                                            **上移**（原 :419-433，移到 ② 之后、事务之前）
④ db.Transaction(func(tx) error {                                                 **新增**
       users 镜像 update（原 :494-527 整块搬入；写路径改用 tx）                      **搬入**
       tx.Create(&merchant)（原 :410-417）                                          **搬入**
   })
⑤ initSystemRoles（WARN only）                                                     保持位置（事务之后）
⑥ IAM 角色模板 assign / pending 顺延（只进 roleErrors / deferredRoles）             保持位置（事务之后）
⑦ 20100 响应                                                                       不变
```

- **③ 为什么必须上移**：镜像 update 依赖 `bindQueued`（事实口径第 3 行），而镜像 update 必须在事务内、且必须在 insert 之前；`bindQueued` 只能由 bind 产生 ⇒ bind 必须早于事务。
- **⑤/⑥ 为什么留在事务后**：二者不是错误出口（`initSystemRoles` 只 WARN，角色分配只进 `roleErrors`/`deferredRoles`）；且 `initSystemRoles` 会写 `roles` 表 + 调 IAM 同步（网络），放进事务会在 Postgres 下把「WARN」变成「事务 aborted」（事实口径第 6 行），等于把容忍失败改成硬失败。
- **② 为什么留在事务外**：见 `## Decision Lock` D3（纳入事务需把 WARN 升级为 fatal，属行为变更；且 `tenants` 行幂等、重试自愈，Issue 的不变量只覆盖 `merchants` 行）。
- **IAM 侧不原子**（外部系统不可回滚，Issue 已接受）：本地回滚后 IAM 侧可能已建组织/已 bind/已 assign；重试由 `:344-367` 的同名补偿复用 `iam_org_id`（R3 验证）。

### 2.3 错误映射（三条 500 文案逐字不变）

`backend/handlers/merchant.go` 新增（紧随 `MerchantHandler` 定义，unexported）：

```go
// createMerchantLocalWriteError 让事务内任一本地写失败映射回既有的 500/50000 文案，
// 同时保证「非 2xx ⇒ 整个本地写单元回滚」（#3318）。
type createMerchantLocalWriteError struct{ message string }

func (e *createMerchantLocalWriteError) Error() string { return e.message }
```

- 事务内三处失败各返回一个 `&createMerchantLocalWriteError{message: <原文案> + err.Error()}`，逐字沿用现有串：
  `failed to encode merchant admin roles: ` / `failed to persist merchant admin roles: ` / `Failed to create merchant: `。
- 事务外**唯一**映射出口：

```go
if err := db.Transaction(func(tx *gorm.DB) error { … }); err != nil {
    var lw *createMerchantLocalWriteError
    if !errors.As(err, &lw) {
        lw = &createMerchantLocalWriteError{message: "Failed to create merchant: " + err.Error()}
    }
    c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": lw.message})
    return
}
```

- `log.Printf` 位置与内容保持现状（含 `iam_sub=` / `name=`），只把 `db.` 写路径改成 `tx.`；不得新增/删除日志字段（`merchant_error_sanitize_2592` 类审计口径不变）。
- `errors` / `gorm` 已在 `merchant.go` import 列表内（`:1-20`），无需新增依赖。

### 2.4 不变量守卫（静态结构断言，非行为证据）

`backend/handlers/merchant_create_atomic_3318_test.go` 读真实源文件求值：

| token | 判据 |
|---|---|
| `STRUCT_TX_WRAPS_LOCAL_WRITES` | `func (h *MerchantHandler) CreateMerchant(` 函数体内存在 `db.Transaction(func(tx *gorm.DB) error {`，且该块内**同时**出现 `tx.Model(&models.User{})` 与 `tx.Create(&merchant)` |
| `STRUCT_SUCCESS_LAST` | 同一函数体内 `c.JSON(http.StatusCreated` 恰 1 次，且是所有 `c.JSON(` 中的**最后一处**（成功响应之后不得再有响应） |

## 3. 测试设计（红绿实证）

新文件 `backend/handlers/merchant_create_atomic_3318_test.go`（package `handlers`）：
`fixture` 用 `testfixtures.SetupTestDB(t)` + `testutil.SetDB(t, db)` + `httptest` 假 IAM（自包含 `iam3318`，**不**复用 `merchant_create_deferred_2819_test.go` 的 mock 以避免耦合）；假 IAM 行为对齐 beaconiam：
- `/api/v1/auth/token` → access_token；`/api/v1/users`（GET 空列表 / POST 建号返回 `{user_id,status:"pending"}`）；
- `/api/v1/users/{uid}/roles` → pending 账号 404 `user not found in organization`；
- `/api/v1/organizations/{org}/users/{uid}/bind` → `{success:true,"message":"user binding queued for pending user, …"}`（`queued`）；
- `/api/v1/namespaces/{ns}/organizations`（POST）→ 以 **name→org_id 注册表** 建组织；**同名再次 POST 返回 409**（`{"error":"name conflict"}`）；
- `/api/v1/organizations?namespace_id=…`（GET）→ `{"organizations":[{id,name,…}],"total":N}`（供 `:344-367` 同名复用）；
- `/api/v1/namespaces/{ns}/role-templates`（GET）→ `[{id,code:"merchant_admin"}]`。

失败注入（沿用 `:78-86` 先例，`t.Cleanup` 里 `Remove`）：
- **R1**：`Callback().Update().Before("gorm:update")`，仅当 `Statement.Schema.Name == "User"` 且 `Dest` 是 map 且同时含 `role`/`org_id`/`roles` 时 `AddError`（精确命中镜像 update，不影响其它 users 写）。
- **R2**：`Callback().Create().Before("gorm:create")`，仅当 `Statement.Schema.Name == "Merchant"` 时 `AddError`（`tenants` 的 schema 是 `Tenant`，不受影响）。

| 用例 | fixture / 注入 | 断言（修复前 → 修复后） |
|---|---|---|
| `TestCreateMerchant3318_MirrorWriteFailureLeavesNoMerchant`（R1） | 邀请分支（`admin_name`+`admin_email`，本地已有镜像行 `id=L, iam_sub=U`）+ 镜像 update 注入失败 | 修复前：`500` 但 `merchants` 计数 **1**（红）；修复后：`500`/`50000` + 文案 = `failed to persist merchant admin roles: …` + 计数 **0** + 镜像 `org_id`/`role`/`roles` 未变。**判别力控制**：同用例内按**旧顺序**手工复现（先 `db.Create` 落一行 control 商户 → 再触发同一注入失败）→ control 计数 = **1**（证明注入真失败、且「先插入后失败」必然残留） |
| `TestCreateMerchant3318_MerchantInsertFailureRollsBackMirror`（R2） | 同上 fixture + `merchants` create 注入失败 | 修复前：不存在该分支（镜像在 insert 之后才写 ⇒ 镜像保持未改，但计数 0 的语义偶然成立）；修复后：`500` + 文案 = `Failed to create merchant: …` + 计数 **0** + 镜像 **未变**（证明两个写在同一事务内整体回滚，Option 2 会失败于此） |
| `TestCreateMerchant3318_RetryAfterFailureSucceeds`（R3） | 第一次带镜像注入失败 → 撤销注入 → 第二次提交同一 `name`（假 IAM 此时对同名组织回 409，组织列表可复用） | 修复后：第一次 `500` + 计数 0；第二次 `201`/`20100` + 计数 **1** + `merchant.org_id == 第一次创建的组织 id`（`IAM_ORG_REUSED=1`）+ 镜像 `org_id`/`role=merchant_admin` 已写入 + `deferred_roles` 1 条（邀请分支形状不变） |
| `TestCreateMerchant3318_NormalCreateUnchanged`（R4） | 无注入；邀请分支 | `201`/`20100` + 计数 1 + `users.role='merchant_admin'` + `users.roles` jsonb 恰为 `["merchant_admin"]` + `users.status='pending'` + `deferred_roles` 1 条；同时跑既有 `merchant_create_deferred_2819_test.go` 三例全绿（`deferred_roles`/`assignCalls`/`bindCalls` 口径不变） |
| `TestCreateMerchant3318_LocalWriteUnitStructure`（R5） | 读 `backend/handlers/merchant.go` 源码 | `STRUCT_TX_WRAPS_LOCAL_WRITES=1`、`STRUCT_SUCCESS_LAST=1`（§2.4 判据） |

**红绿观察口径**：`/work` 先落测试（红：在**未改** `merchant.go` 的树上跑 R1 → 残留行计数为 1（非 0）且用例失败），再实现到绿；红观察命令与输出写入 Work Summary 的 red 行。R1 内的「旧顺序手工复现」作为**常驻判别力控制**留在绿色证据里（同 #3042 的 `MAP_SHAPED_FALLBACK` 手法），避免「只测 happy path」。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `:8053-8136`「12.3.1 创建商户」只有请求/响应/字段与错误码 `40002`/`40001`/`40900`，**没有**失败原子性与重试语义 | 在「错误码」之后追加 `- **失败原子性（#3318）**`：① 任何非 2xx（含 `50000`）保证本次请求**没有**写入 `merchants` 行；② 本地写单元 = `users` 管理员镜像（`org_id`/`tenant_id`/`role`/`roles`/`status`）+ `merchants` 插入，同一事务提交，任一失败整体回滚；③ IAM 侧组织创建**不可回滚**（外部系统），本地回滚后重试依赖 `name conflict` 复用同名 `iam_org_id`（因此「首次失败 + 重试成功」是受支持路径）；④ 前端在非 2xx 后应核对实际结果（见 #3319），不得把 5xx 直接当「未创建」 | 新增了对外可依赖的失败语义（客户端据此判断是否需要核对/重试），不写文档则「5xx 后商户行是否存在」无权威口径 |

> 与核心文档**无冲突**：不新增/改名端点，不改请求/响应字段，不改 IAM 关系角色口径（`OWNER`，`#2540 D4`），不改 `deferred_roles` 形状（`#2819`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 本地写单元回滚（`users` 镜像写失败）：非 2xx 且零 `merchants` 行，镜像未被改；注入判别力控制（旧顺序必然残留） | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_atomic_3318_test.go` | `bash scripts/verify-3318.sh r1` | 邀请分支（pending 管理员，本地有镜像行）+ `users` 更新注入失败 | backend / Go（真 PostgreSQL 测试库 `tuneloop_test_3318`） | `HTTP_STATUS=500`、`CODE=50000`、`MERCHANT_ROWS=0`、`MIRROR_ORG_ID_EMPTY=1`、`MESSAGE_PERSIST_ROLES=1`、`FIXTURE_INJECTED_ERROR=1`、`OLD_ORDER_LEAKS=1` | `docs/evidence/3318/R1-mirror-write-failure.txt` |
| R2 本地写单元回滚（`merchants` 插入失败）：零行且镜像一并回滚（Option 1 专有语义） | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_atomic_3318_test.go` | `bash scripts/verify-3318.sh r2` | 同一 fixture + `merchants` 插入注入失败 | backend / Go（真 PostgreSQL 测试库） | `HTTP_STATUS=500`、`MERCHANT_ROWS=0`、`MIRROR_ROLLED_BACK=1`、`MESSAGE_CREATE_MERCHANT=1` | `docs/evidence/3318/R2-insert-failure.txt` |
| R3 失败后重试成功：IAM 同名组织被复用，第二次提交落 1 行且镜像/`deferred_roles` 正常 | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_atomic_3318_test.go` | `bash scripts/verify-3318.sh r3` | 第一次失败（注入）→ 撤销注入 → 第二次同名提交（IAM 409 + 列表可复用） | backend / Go（真 PostgreSQL 测试库） | `ATTEMPT1_STATUS=500`、`ATTEMPT1_ROWS=0`、`ATTEMPT2_STATUS=201`、`ATTEMPT2_CODE=20100`、`RETRY_ROWS=1`、`IAM_ORG_REUSED=1`、`MIRROR_APPLIED=1`、`DEFERRED_ROLES=1` | `docs/evidence/3318/R3-retry.txt` |
| R4 正常创建与既有口径回归：`201`/`20100`、镜像字段逐字段不变、`deferred_roles` 形状不变、`merchant_create_deferred_2819_test.go` 三例全绿 | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_atomic_3318_test.go` | `bash scripts/verify-3318.sh r4` | 无注入；邀请分支（pending 管理员） | backend / Go（真 PostgreSQL 测试库） | `NORMAL_STATUS=201`、`NORMAL_CODE=20100`、`NORMAL_ROWS=1`、`MIRROR_ROLE_MERCHANT_ADMIN=1`、`MIRROR_ROLES_EXACT=1`、`MIRROR_STATUS_PENDING=1`、`REGRESSION_2819_EXIT=0` | `docs/evidence/3318/R4-normal-regression.txt` |
| R5 不变量守卫 + 编译冒烟：事务块包住两个本地写、成功响应是最后一处响应；`go build ./...` 通过 | `backend/handlers/merchant.go`、`backend/handlers/merchant_create_atomic_3318_test.go` | `bash scripts/verify-3318.sh r5` | 读真实源码求值 + `cd backend && go build ./...` | backend / Go（静态结构断言 + 编译） | `STRUCT_TX_WRAPS_LOCAL_WRITES=1`、`STRUCT_SUCCESS_LAST=1`、`BUILD_RC=0` | `docs/evidence/3318/R5-structure-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 测试库（template 克隆）+ tenant + operator 行 + 本地镜像行 `id=L, iam_sub=U`；假 IAM：邀请分支建 pending 管理员、bind `queued`、`merchant_admin` 模板；注入：`users` map 更新（含 `role`/`org_id`/`roles`）时 `AddError`；判别力控制用独立 `control` 商户名 + 同一注入 | `POST /api/merchants`（真实 gin handler `CreateMerchant`，httptest 路由 + 真实测试库） | `docs/evidence/3318/R1-mirror-write-failure.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 同 R1 fixture；注入改为 `Statement.Schema.Name == "Merchant"` 的 create 失败 | `POST /api/merchants` | `docs/evidence/3318/R2-insert-failure.txt` |
| R3 | 同 R1 fixture；第一次注入镜像失败，第二次前撤销注入且假 IAM 对同名组织回 409、组织列表返回第一次的 `org_id` | `POST /api/merchants`（同一进程内两次调用） | `docs/evidence/3318/R3-retry.txt` |
| R4 | 同 R1 fixture，无注入；另有 `merchant_create_deferred_2819_test.go` 三例（R1a/R1b/R2） | `POST /api/merchants` + `go test ./handlers -run '^TestCreateMerchant2819'` | `docs/evidence/3318/R4-normal-regression.txt` |
| R5 | `backend/handlers/merchant.go` 修后源码；`backend` 模块（依赖就绪） | `go test ./handlers -run '^TestCreateMerchant3318_LocalWriteUnitStructure$'` + `cd backend && go build ./...` | `docs/evidence/3318/R5-structure-build.txt` |

### Assertions

- headers：五条产物首行严格匹配 `^# build=1\.0\.[0-9a-f]{7,40} # commit=[0-9a-f]{7,40} # dirty=false$`。
- row count：R1 的 `MERCHANT_ROWS=0` 必须与 `OLD_ORDER_LEAKS=1` 同现（缺一即判红：前者证明修复有效，后者证明判据有鉴别力）；R3 的 `ATTEMPT1_ROWS=0` 与 `RETRY_ROWS=1` 必须同现；R4 的 `REGRESSION_2819_EXIT=0` 表示既有三例全部 `PASS`。
- ID set：R1 `{HTTP_STATUS, CODE, MERCHANT_ROWS, MIRROR_ORG_ID_EMPTY, MESSAGE_PERSIST_ROLES, FIXTURE_INJECTED_ERROR, OLD_ORDER_LEAKS}`；R2 `{HTTP_STATUS, MERCHANT_ROWS, MIRROR_ROLLED_BACK, MESSAGE_CREATE_MERCHANT}`；R3 `{ATTEMPT1_STATUS, ATTEMPT1_ROWS, ATTEMPT2_STATUS, ATTEMPT2_CODE, RETRY_ROWS, IAM_ORG_REUSED, MIRROR_APPLIED, DEFERRED_ROLES}`；R4 `{NORMAL_STATUS, NORMAL_CODE, NORMAL_ROWS, MIRROR_ROLE_MERCHANT_ADMIN, MIRROR_ROLES_EXACT, MIRROR_STATUS_PENDING, REGRESSION_2819_EXIT}`；R5 `{STRUCT_TX_WRAPS_LOCAL_WRITES, STRUCT_SUCCESS_LAST, BUILD_RC}`；不得出现计划外 token。
- language：R1/R2 的 500 文案按**前缀**断言（`failed to persist merchant admin roles: ` / `Failed to create merchant: `），不断言底层驱动错误串。
- derived values：`MIRROR_ROLES_EXACT=1` = `users.roles` jsonb 解析后恰为单元素 `["merchant_admin"]`（不是「含」）；`IAM_ORG_REUSED=1` = 第二次 `merchants.org_id` 与第一次创建的 `iam_org_id` 字符串相等；`MIRROR_ORG_ID_EMPTY=1` = 镜像行 `org_id` 仍为空串。
- provenance：五条产物必须由 fix commit 之后的干净树生成（`dirty=false`），`FIX_REF` 取 `fix(issue-3318)` 提交。
- negative：R1 产物不得只出现 `MERCHANT_ROWS=0` 而缺 `OLD_ORDER_LEAKS=1`（否则等同「只测 happy path」）；R3 产物中 `ATTEMPT1_ROWS` 不得为 1；R5 的 `STRUCT_TX_WRAPS_LOCAL_WRITES` 在「镜像 update 留在 `db.` 作用域」时会判 0（可证伪）。

## Input Truth & Tool Preflight

| 项 | 内容 |
|----|------|
| Source of truth（写入顺序） | `backend/handlers/merchant.go:401-527`（实测行号见 §0；`git diff origin/develop -- backend/handlers/merchant.go` 为空 ⇒ 行号与 `origin/develop` 一致） |
| Source of truth（端点契约） | `docs/spec/api/api.md:8053-8136`；计划内唯一端点 `POST /api/merchants`（`bash scripts/api-endpoint-check.sh --check docs/evidence/3318/plan.md` 必须 `UNKNOWN=0`） |
| Source of truth（错误映射/角色派生） | `backend/handlers/user_roles_jsonb.go:21-51`（`setUserRolesMirror` 唯一出口）、`backend/services/role_derive.go:180-221` + `:87-93`（`merchant_admin` 为 `businessRolePriority` 首位 ⇒ `Primary=merchant_admin`、`All=["merchant_admin"]`） |
| 差异核对 | Issue 正文「代码事实」3 条逐条复核成立（`:410` / `:517-520`(=519) / `:522-525`(=524)）；Issue 称 `initSystemRoles` 只 WARN 亦成立 |
| 损坏输入拒绝规则 | 注入回调必须**精确匹配**目标（`Schema.Name` + map 键）——过宽会让 `CreateOrGetUser`/`initSystemRoles` 的写提前失败，产生假红；R1/R2 的 `t.Cleanup` 必须 `Remove` 回调，否则污染同包其它用例 |
| 工具 dry-run / 盲区 | (1) `go test` 的 `t.Logf` 带文件行前缀 ⇒ 用例统一以 `#3318 NAME=<int>` 输出，runner 用 `pick` 提取后经 `verify_lib_emit` 落产物（沿用 `scripts/verify-3168.sh:162-167` 口径）；(2) 事务内注入失败会让 Postgres 事务 `aborted`，因此**只**在最后一条语句失败后用 `require` 断言响应；(3) `initSystemRoles` 的 IAM 同步在失败注入下仍会调用假 IAM，断言不得依赖其调用次数；(4) 结构守卫依赖锚点字符串（`db.Transaction(func(tx *gorm.DB) error {`、`c.JSON(http.StatusCreated`）——重构改锚点必须同步守卫（D6） |
| 测试库/命令 | `POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB=tuneloop_test_3318`（`backend/handlers/main_test.go:30-60` 白名单校验）；重命令经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只包命令本身）；**禁止**全量 `go test ./...`（P20） |

## Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 采用 **Option 1（事务）**，事务边界 = `users` 镜像 update + `merchants` insert，**不含**任何 IAM/网络调用 | Architect | 已锁定（Issue「实现方向」二选一；§2.1 取舍表）；把 `initSystemRoles`/角色分配放进事务 → REJECT（Postgres 中毒 + 长事务跨 HTTP） |
| D2 | `bind` 上移到事务之前；`initSystemRoles` 与角色模板分配保持「事务之后」的现有相对位置 | Architect | 已锁定（§2.2 依赖推导）；改变 ⑤/⑥ 顺序 → 需 Architect 重评 |
| D3 | `tenants` upsert **留在事务外**（失败仍只 WARN，幂等 `OnConflict DoNothing`，重试自愈） | Architect | 已锁定：Issue 不变量只覆盖 `merchants` 行；纳入事务必须把 WARN 升级为 fatal（Postgres 事务内报错即 aborted），属行为变更。若 Owner 要求「`tenants` 也必须回滚」→ 另立 Issue（需同时定义 WARN→fatal 的对外语义） |
| D4 | 三条 500 文案与 `log.Printf` 字段逐字保留；错误只经一个 `createMerchantLocalWriteError` 映射出口 | Architect | 已锁定（事实口径：无既有断言 + `merchant_error_sanitize_2592` 不泄漏口径）；改文案 → 需另行评估前端 `userFacingErrorMessage` 消费面 |
| D5 | IAM 侧不引入回滚/补偿新逻辑，沿用 `:344-367` 的同名复用；本单只**验证**重试可成功（R3） | Architect | 已锁定（Issue「Out of Scope」+ F5） |
| D6 | R5 结构守卫是**回归护栏**，不得替代 R1–R4 的行为证据；锚点字符串变更须同步守卫 | Architect | 已锁定；用结构断言替代行为证据 → REJECT |
| D7 | 幂等键 / 对外契约变更（同请求重复提交语义）不在本单 | Architect | 已锁定（Issue「Out of Scope」第 2 条） |
| D8 | 前端「失败后核对实际结果」不在本单（姊妹单 #3319） | Architect | 已锁定（Issue「Out of Scope」第 1 条） |

## Out of Scope

- 前端失败后核对实际结果 / 恢复入口：姊妹单 #3319。
- 引入幂等键（`Idempotency-Key`）或改 `POST /api/merchants` 请求/响应契约：需单独定契约，另立 Issue。
- IAM 侧组织创建/绑定/角色分配的回滚或补偿：外部系统不可回滚，沿用既有 `name conflict` 复用（D5）。
- `tenants` 行随事务回滚（需把 WARN 升级为 fatal，见 D3）。
- 并发同名创建（无唯一索引）导致的重复行：本单不引入唯一索引/串行化，属独立设计。
- `initSystemRoles` 失败语义（WARN → 错误出口）与 `roleErrors` 口径变更：本单不动。
- `merchants` 其它写入路径（改名 `:680-790`、删除 `:970-1080`、转让所有权）的原子性：不在本单范围；如发现同类缺陷另立 Issue。

## Dependencies

- 前置：无
- 下游：无

判定依据：`bash ~/.config/opencode/scripts/work_deps.sh 3318` → `PROCEED`（无显式依赖声明）；`origin/develop` 已含 `deferred_roles` 顺延与 roles 镜像的既有口径。平行姊妹单（PC 前端结果核对）见 `## Out of Scope` 第一条，不构成依赖。

### Workload

- Size: M
- Basis: 1 个 Go 源文件（单函数内块重排 + 事务边界 + 错误映射 + 1 个 unexported 错误类型）、1 个测试文件（5 用例 + 自包含假 IAM + 2 类失败注入）、1 个证据 runner（5 模式）、1 段核心文档、5 条证据行；零 migration、零新端点、零新依赖
- Confidence: high

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3318.sh r1` | `docs/evidence/3318/R1-mirror-write-failure.txt` | `HTTP_STATUS=500`、`CODE=50000`、`MERCHANT_ROWS=0`、`MIRROR_ORG_ID_EMPTY=1`、`MESSAGE_PERSIST_ROLES=1`、`FIXTURE_INJECTED_ERROR=1`、`OLD_ORDER_LEAKS=1` | `HTTP_STATUS=500`、`CODE=50000`、`MERCHANT_ROWS=0`、`OLD_ORDER_LEAKS=1` | 把镜像 update 留在 `db.` 作用域（即回到修复前顺序）→ `MERCHANT_ROWS` 变 1；把注入条件放宽到任意 `users` 写 → 失败点前移、`MIRROR_ORG_ID_EMPTY` 仍 1 但 `MESSAGE_PERSIST_ROLES` 变 0；删掉旧顺序手工复现 → `OLD_ORDER_LEAKS` 缺失（判红） | dev |
| R2 | `bash scripts/verify-3318.sh r2` | `docs/evidence/3318/R2-insert-failure.txt` | `HTTP_STATUS=500`、`MERCHANT_ROWS=0`、`MIRROR_ROLLED_BACK=1`、`MESSAGE_CREATE_MERCHANT=1` | `HTTP_STATUS=500`、`MERCHANT_ROWS=0`、`MIRROR_ROLLED_BACK=1` | 改成 Option 2（只把镜像 update 前移、不开事务）→ `MIRROR_ROLLED_BACK` 变 0（镜像已写、商户行回滚）；把插入失败改判成功（返回 201）→ `HTTP_STATUS` 变 201 | dev |
| R3 | `bash scripts/verify-3318.sh r3` | `docs/evidence/3318/R3-retry.txt` | `ATTEMPT1_STATUS=500`、`ATTEMPT1_ROWS=0`、`ATTEMPT2_STATUS=201`、`ATTEMPT2_CODE=20100`、`RETRY_ROWS=1`、`IAM_ORG_REUSED=1`、`MIRROR_APPLIED=1`、`DEFERRED_ROLES=1` | `ATTEMPT1_ROWS=0`、`ATTEMPT2_CODE=20100`、`RETRY_ROWS=1`、`IAM_ORG_REUSED=1` | 让假 IAM 不对同名组织回 409（每次新建组织）→ `IAM_ORG_REUSED` 变 0；第二次仍带注入 → `ATTEMPT2_STATUS` 变 500、`RETRY_ROWS` 变 0 | dev |
| R4 | `bash scripts/verify-3318.sh r4` | `docs/evidence/3318/R4-normal-regression.txt` | `NORMAL_STATUS=201`、`NORMAL_CODE=20100`、`NORMAL_ROWS=1`、`MIRROR_ROLE_MERCHANT_ADMIN=1`、`MIRROR_ROLES_EXACT=1`、`MIRROR_STATUS_PENDING=1`、`REGRESSION_2819_EXIT=0` | `NORMAL_STATUS=201`、`NORMAL_CODE=20100`、`NORMAL_ROWS=1`、`REGRESSION_2819_EXIT=0` | 把 `mirror.All` 写死成空集合 → `MIRROR_ROLES_EXACT` 变 0；把 `localStatus` 改回无条件 `active` → `MIRROR_STATUS_PENDING` 变 0；改 `deferred_roles` 形状 → `REGRESSION_2819_EXIT` 非 0 | dev |
| R5 | `bash scripts/verify-3318.sh r5` | `docs/evidence/3318/R5-structure-build.txt` | `STRUCT_TX_WRAPS_LOCAL_WRITES=1`、`STRUCT_SUCCESS_LAST=1`、`BUILD_RC=0` | `STRUCT_TX_WRAPS_LOCAL_WRITES=1`、`STRUCT_SUCCESS_LAST=1`、`BUILD_RC=0` | 把 `tx.Create(&merchant)` 移出事务块 → `STRUCT_TX_WRAPS_LOCAL_WRITES` 变 0；在成功响应后再补一个 `c.JSON` → `STRUCT_SUCCESS_LAST` 变 0；引入未使用变量 → `BUILD_RC` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3318/R1-mirror-write-failure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3318/R2-insert-failure.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3318/R3-retry.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3318/R4-normal-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/3318/R5-structure-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 首次点「提交」提示「操作失败」，重试提示「商户已存在」——商户行其实已在第一次请求里落库（#2705 人工回执 2026-12-11 第 6 项 FAIL） |
| trigger | `POST /api/merchants` 在 `merchants` insert 之后仍可能返回 5xx（`users` 镜像 update 的两条出口） |
| root cause | 本地写不是一个原子单元：`merchants` insert 先提交，`users` 镜像 update 在它之后且仍能把整条请求判成 5xx；「写失败」与「已落库」可以同时成立 |
| test blind spot | 既有 `#2819` 用例只钉 `deferred_roles`/`assignCalls`/镜像 `status`（happy path）；没有任何用例在 insert 之后注入本地写失败，因此「5xx + 残留行」从未被覆盖 |
| same-class paths | `PUT /api/merchants/:id`、`DELETE /api/merchants/:id`、转让所有权等其它写路径未见同类「先提交后判 5xx」顺序（已 grep `c.JSON(http.Status` 逐条核对，见 Out of Scope）；若有其它实体同形，另立 Issue |
| fix layer | 服务端 handler 本地写层：把「镜像 + 插入」收为一个事务单元，insert 成为最后一个可能失败的本地写；IAM 侧保持不原子（外部系统），靠既有同名复用支持重试 |
| red-green | 红：未改 `merchant.go` 时 R1 → 残留行计数为 1（5xx 与残留行同时成立）；Controls：旧顺序手工复现恒为 1。绿：R1 `MERCHANT_ROWS=0` + `OLD_ORDER_LEAKS=1`；R2 `MIRROR_ROLLED_BACK=1`；R3 重试 `201`/1 行/同 org；R4 正常态与 `#2819` 三例全绿 |
| prevention | 不变量改为「本地写单元原子提交」并由 R2 断言反方向；`STRUCT_TX_WRAPS_LOCAL_WRITES` / `STRUCT_SUCCESS_LAST` 静态护栏阻止未来把响应/失败出口放回 commit 之后；契约层把「任何非 2xx ⇒ 无商户行」写进 `api.md`，前端（#3319）据此决定核对策略 |

### Files（变更文件清单）

- `backend/handlers/merchant.go`
- `backend/handlers/merchant_create_atomic_3318_test.go`
- `scripts/verify-3318.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3318/R1-mirror-write-failure.txt`
- `docs/evidence/3318/R2-insert-failure.txt`
- `docs/evidence/3318/R3-retry.txt`
- `docs/evidence/3318/R4-normal-regression.txt`
- `docs/evidence/3318/R5-structure-build.txt`
- `docs/evidence/3318/evidence.json`
- `docs/evidence/3318/pre-ready-3318.json`
- `docs/evidence/3318/plan.md`

## 实施顺序（供 /work）

1. `docs/evidence/3318/plan.md` 已与 Accepted Plan 评论逐字一致（`plan-source.sh --fresh` 会比对）。
2. 先落 `backend/handlers/merchant_create_atomic_3318_test.go`（R1–R5），在**未改** `merchant.go` 的树上跑一次 R1 记录红（残留行计数为 1），写入 Work Summary。
3. 改 `backend/handlers/merchant.go`：③ bind 上移 → ④ 新增事务块（镜像 update 搬入 + `tx.Create(&merchant)`）→ 错误映射（§2.3）；`initSystemRoles` / 角色分配保持原位（§2.2）。
4. 跑 R2/R3/R4/R5 到绿；`go build ./...` 与定向 `go test ./handlers -run '^(TestCreateMerchant3318|TestCreateMerchant2819)'`。
5. `scripts/verify-3318.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3318`、末行 `verify_lib_finish 3318 --plan docs/evidence/3318/plan.md`；重命令经 `heavy-run.sh`；token 只从合同派生，用例以 `#3318 NAME=<int>` 输出、runner 用 `pick` 提取后 `verify_lib_emit` 落产物）。首遍生成全部产物、第二遍全绿。
6. `docs/spec/api/api.md` 追加「失败原子性（#3318）」（`## Core Update` 表内容）。
7. 生成 `docs/evidence/3318/evidence.json`（post-fix、`dirty=false`、`commit` = fix commit）→ 跑 `pre-ready-check.sh 3318 …` 产出 `docs/evidence/3318/pre-ready-3318.json`。

*Model: DeepSeek V4.1 Flash 1017*


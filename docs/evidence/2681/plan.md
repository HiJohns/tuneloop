## Accepted Plan — #2681（`GetBusinessRole` 判定顺序：IAM 关系角色先于 `tid==oid` 兜底）

> **计划载体补齐（plan_gap 收口）**：本条评论把 Issue 正文中的计划**原文迁移**为 `/work`、`pre-ready` 唯一可读载体，并按 P1/P12 要求补齐 `Input Truth & Tool Preflight` / `Decision Lock` / `Evidence Contract` / `Files` / `G0`。
> **Rev.2**：按 `plan-lint` 要求补 `Artifact Provenance` 与 `Dependencies` 格式（判定口径、矩阵、合同行均未变）。
> **不改变**正文已锁定的修复口径（判定顺序修正 + R1–R6 矩阵），仅补登记与断言口径。

### 现象（Owner 预生产实测）

`tech1129`（`merchant_staff`；`users.org_id` = 商户根组织；IAM 关系角色 `STAFF`；`functional_roles=[]`）登录 PC，顶栏身份徽标为「管理员」。

### 根因（代码为据）

`backend/middleware/iam.go:647-650`：`if tid == oid { return BusinessRoleMerchantAdmin }` **先于**角色判定执行。商户直属员工的 `users.org_id` 就是商户根组织（`merchants.org_id`），于是 `tid == oid` 恒成立 → 一律被判为 `merchant_admin`（`:656-658` 的 `STAFF/WORKER → site_member` 永远轮不到）。

### 变更点

1. **判定顺序修正**（`GetBusinessRole`，`backend/middleware/iam.go`）：在 `NAMESPACE_ADMIN` / `tid==""` / `PLATFORM_ROOT_ORG_ID` 三个既有前置分支**之后**、`tid==oid` 兜底**之前**，插入 `role ∈ {STAFF, WORKER} → site_member`；`OWNER` 与 `ADMIN` 在 `tid==oid`（商户根组织）下仍由 `tid==oid` 兜底判 `merchant_admin`（既有语义不回归）。
2. **站点维度语义不变**：`role=ADMIN` + `tid!=oid` → `site_admin`；`role=STAFF/WORKER` + `tid!=oid` → `site_member`（改动前后一致）。
3. **回归护栏**：新增表驱动用例（真实角色组合 × tid/oid 关系），含负例「`role=STAFF` 且 `tid==oid` 不得是 `merchant_admin`」。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/middleware/iam.go:647-650` 的行为面（无既有单测直接断言 `role=STAFF + tid==oid`） | `role=STAFF` + `tid==oid` → `merchant_admin` | `→ site_member` | 本单根因：商户直属员工被升格为管理员 |
| `backend/handlers/platform_staff_1795_test.go`（`TestGetBusinessRole_MerchantAdmin_NotPlatformStaff` / `_NotConfigured`，均 `role=ADMIN` + `tid==oid`） | `merchant_admin` | **保持** `merchant_admin`（不改） | 商户 `ADMIN` 仍是商户管理员，本单只移动 `STAFF/WORKER` 分支 |
| `backend/handlers/instrument_loss_2515_test.go:190-207`（`role=ADMIN` + `tid==oid` 看全量） | 全量可见 | **保持**（不改） | 同上；`site_member` 只影响 `STAFF/WORKER` |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 商户直属员工（STAFF/WORKER 且 tid==oid）不得被判 merchant_admin | `backend/middleware/iam.go`；`backend/middleware/business_role_2681_test.go` | `middleware.GetBusinessRole(ctx)`（JWT claims 经上下文键注入，PC/H5 全部请求共用） | `role=STAFF` 或 `WORKER`，`tid==oid`，`oid≠PLATFORM_ROOT_ORG_ID` | 后端 | 返回 `site_member`；负例硬断言 `got≠merchant_admin`（改动前为 `merchant_admin`） | R1 |
| R2 商户管理员（OWNER/ADMIN 且 tid==oid）不回归 | 同上 | 同上 | `role=OWNER` 与 `role=ADMIN`，`tid==oid` | 后端 | 均返回 `merchant_admin` | R2 |
| R3 网点管理员（ADMIN 且 tid!=oid）不回归 | 同上 | 同上 | `role=ADMIN`，`tid!=oid`，`oid≠PLATFORM_ROOT_ORG_ID` | 后端 | 返回 `site_admin` | R3 |
| R4 网点员工（STAFF/WORKER 且 tid!=oid）不回归 | 同上 | 同上 | `role=STAFF` / `WORKER`，`tid!=oid` | 后端 | 均返回 `site_member` | R4 |
| R5 系统/平台/顾客语义不回归 | 同上 | 同上 | `role=NAMESPACE_ADMIN`；`fn_roles` 含 `namespace_admin`；`tid==""`；`oid=PLATFORM_ROOT_ORG_ID`；`role=USER` 与空 role | 后端 | 依次 `system_admin`、`system_admin`、`system_admin`、`platform_staff`、`customer` | R5 |
| R6 构建 + 定向测试 | `backend/`（全量包构建冒烟） | `go build ./...`、`go vet ./middleware`、`go test ./middleware -run TestGetBusinessRole -count=1` | 修后干净树 | 后端 | 三条命令 exit 0 | R6 |

### Input Truth & Tool Preflight

- **Source of truth**：`backend/middleware/iam.go:624-661`（`GetBusinessRole` 唯一判定点）；claims 注入键为 `ContextKeyRole` / `ContextKeyTenantID` / `ContextKeyOrgID` / `ContextKeyFunctionalRoles`（同文件 `:39-53`、`:469-516`），本单用例直接以这些键构造上下文（与 IAMInterceptor 注入完全一致，无需 HTTP/DB）。
- **前置事实**（`origin/develop` 核对）：
  - `PLATFORM_ROOT_ORG_ID` 分支（`:643-645`）依赖 `SetPlatformRootOrgIDForTesting`；未配置时该分支不触发 → 用例必须显式设置/清理，否则 R5 的 `platform_staff` 行恒真/恒假。
  - 既有 `merchant_admin` 断言全部用 `role=ADMIN`（`platform_staff_1795_test.go:41-62`、`instrument_loss_2515_test.go:190-207`）→ 新顺序下仍为 `merchant_admin`，**无需翻转**。
  - `GetVisibleOrgIDs`（`:663-681`）对 `merchant_admin` 取 `oid + 后代`、对 `site_member` 取 `[oid]` → 本单**会**让商户直属员工的数据可见面从「商户根 + 全部子网点」收敛为「商户根」。属判定修正的直接后果，不在本单扩面处理（见 Out of Scope）。
- **差异核对**：同类 `tid==oid` 推断的另一处是 `frontend-pc/src/App.jsx:267`（前端本地镜像），**不读后端 `business_role`**；正文 Out of Scope 原句「前端徽标读 business_role，本单修好后自动正确」与代码不符 → 本单按正文既定范围只改后端，前端镜像另立 follow-up Issue 并回链，Work Summary 明确回答 Owner 提问。
- **损坏输入拒绝**：`role` 为空/`USER` 仍走 `customer`（不得因新分支变成员工）；`tid`/`oid` 任一为空时 `tid==oid` 不会误命中（空串比较），R5 覆盖 `tid==""`。
- **工具盲区**：本单为纯函数级判定，无 DB/HTTP 依赖；证据以 `go test -v` 的机器可判定 token 呈现（每个用例打印 `BR_CASE=<name> got=<role> want=<role> ok=<0|1>`），由 `scripts/verify-2681.sh` 逐行过滤后落到独立 artifact。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | 判定顺序：前置分支（`NAMESPACE_ADMIN`/`tid==""`/`fn namespace_admin`/`PLATFORM_ROOT_ORG_ID`）→ **`STAFF/WORKER → site_member`** → `tid==oid → merchant_admin` → `ADMIN → site_admin` → 兜底 `site_member` | Architect | 本计划锁定 | 阻塞实现，回 Architect |
| D2 | 不新增 `merchant_staff` 这一 `business_role` 取值：商户直属员工复用 `site_member`（新增取值会影响全部前端分支，另单评估） | Architect | 本计划锁定 | 若要求新增取值 → 另立 Issue，本单不扩面 |
| D3 | `merchant_admin` 保留给 `tid==oid` 的 `OWNER`/`ADMIN`；本单**不**改 `GetVisibleOrgIDs`、不改任何 handler 门控 | Architect | 本计划锁定 | 阻塞实现 |
| D4 | 前端本地镜像（`frontend-pc/src/App.jsx:267`、`StaffManagement.jsx:72`、`SiteManagement.jsx:76`）**不在本单范围**：正文 Out of Scope 的前提虽不成立，但改前端属范围变更 → 另立 follow-up Issue，本单 Work Summary 回链并回答 Owner 提问 | Architect | 本计划锁定 | 审计若要求本单修前端 → 回 Architect 更新 Files/矩阵后重做 |
| D5 | 证据形态：判定行为 `go test` 机器 token（非截图），红绿实证用「修前代码 + 新用例 → FAIL」同一 artifact 目录留存 | Architect | 本计划锁定 | 阻塞实现 |

### Out of Scope

- 前端徽标文案与前端本地 `tid==oid` 镜像（`frontend-pc/src/App.jsx:267`、`StaffManagement.jsx:72`、`SiteManagement.jsx:76`）→ follow-up Issue。
- 新增 `merchant_staff` 这一 `business_role` 取值（D2）。
- `GetVisibleOrgIDs` / `ApplyOrgScope` 的可见面调整、任何 handler 门控改动（D3）。
- `#2679`（维修师创建入口可见性）——与本单共享根因但不是同一验收面。
- 全量 `go test ./...` 之外的部署侧真机走查。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2681.sh r1` | `docs/evidence/2681/R1-role-matrix.txt` | exit 0；grep `MATRIX_CASES=2`、`MATRIX_FAIL=0`、`R1_STAFF_MERCHANT_ROOT=site_member`、`R1_WORKER_MERCHANT_ROOT=site_member`、`R1_NOT_MERCHANT_ADMIN=1` | PASS | `R1_STAFF_MERCHANT_ROOT=merchant_admin` 或 `R1_NOT_MERCHANT_ADMIN=0` → FAIL | dev |
| R2 | `bash scripts/verify-2681.sh r2` | `docs/evidence/2681/R2-merchant-admin.txt` | exit 0；grep `R2_OWNER_MERCHANT_ROOT=merchant_admin`、`R2_ADMIN_MERCHANT_ROOT=merchant_admin` | PASS | 任一 `≠merchant_admin` → FAIL | dev |
| R3 | `bash scripts/verify-2681.sh r3` | `docs/evidence/2681/R3-site-admin.txt` | exit 0；grep `R3_ADMIN_SITE=site_admin` | PASS | `R3_ADMIN_SITE≠site_admin` → FAIL | dev |
| R4 | `bash scripts/verify-2681.sh r4` | `docs/evidence/2681/R4-site-member.txt` | exit 0；grep `R4_STAFF_SITE=site_member`、`R4_WORKER_SITE=site_member` | PASS | 任一 `≠site_member` → FAIL | dev |
| R5 | `bash scripts/verify-2681.sh r5` | `docs/evidence/2681/R5-existing-semantics.txt` | exit 0；grep `R5_NAMESPACE_ADMIN=system_admin`、`R5_FN_NAMESPACE_ADMIN=system_admin`、`R5_EMPTY_TENANT=system_admin`、`R5_PLATFORM_STAFF=platform_staff`、`R5_USER=customer`、`R5_EMPTY_ROLE=customer` | PASS | 任一 token 与期望不符 → FAIL | dev |
| R6 | `bash scripts/verify-2681.sh r6` | `docs/evidence/2681/R6-build-test.txt` | exit 0；grep `BUILD_EXIT=0`、`VET_EXIT=0`、`TARGETED_TEST_EXIT=0` | PASS | 任一 `≠0` → FAIL | dev |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2681/R1-role-matrix.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false # issue=2681` |
| `docs/evidence/2681/R2-merchant-admin.txt` | 同上 |
| `docs/evidence/2681/R3-site-admin.txt` | 同上 |
| `docs/evidence/2681/R4-site-member.txt` | 同上 |
| `docs/evidence/2681/R5-existing-semantics.txt` | 同上 |
| `docs/evidence/2681/R6-build-test.txt` | 同上 |
| `docs/evidence/2681/R1-red-prefix.txt` | `# build=1.0.<base短码> # commit=<base> # dirty=false # issue=2681` + 次行标注「修前复现」 |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `role=STAFF, tid=oid=<商户根>`, `role=WORKER, tid=oid=<商户根>`, `fn_roles=nil`, `PLATFORM_ROOT_ORG_ID` 未指向该 org | `middleware.GetBusinessRole(ctx)` | `docs/evidence/2681/R1-role-matrix.txt`（`go test -v` 截取） |
| R2 | `role=OWNER` / `role=ADMIN`，`tid=oid=<商户根>` | 同上 | `docs/evidence/2681/R2-merchant-admin.txt` |
| R3 | `role=ADMIN`，`tid=<商户根>`，`oid=<网点 org>` | 同上 | `docs/evidence/2681/R3-site-admin.txt` |
| R4 | `role=STAFF` / `WORKER`，`tid=<商户根>`，`oid=<网点 org>` | 同上 | `docs/evidence/2681/R4-site-member.txt` |
| R5 | `role=NAMESPACE_ADMIN`；`role=STAFF + fn_roles=[namespace_admin]`；`tid=""`；`oid=PLATFORM_ROOT_ORG_ID`；`role=USER`；`role=""` | 同上 | `docs/evidence/2681/R5-existing-semantics.txt` |
| R6 | 修后干净树（fix commit 之上） | `go build ./... && go vet ./middleware && go test ./middleware -run TestGetBusinessRole -count=1` | `docs/evidence/2681/R6-build-test.txt` |

### Files（变更文件清单）

- `backend/middleware/iam.go`
- `backend/middleware/business_role_2681_test.go`
- `scripts/verify-2681.sh`
- `docs/evidence/2681/R1-role-matrix.txt`
- `docs/evidence/2681/R2-merchant-admin.txt`
- `docs/evidence/2681/R3-site-admin.txt`
- `docs/evidence/2681/R4-site-member.txt`
- `docs/evidence/2681/R5-existing-semantics.txt`
- `docs/evidence/2681/R6-build-test.txt`
- `docs/evidence/2681/R1-red-prefix.txt`
- `docs/evidence/2681/claim-base.json`
- `docs/evidence/2681/evidence.json`
- `docs/evidence/2681/plan.md`
- `docs/evidence/2681/pre-ready-2681.json`

### Dependencies

- （无前置依赖）

### 关联与交付边界

- **判定顺序实际后果**：商户直属员工由 `merchant_admin` 收敛为 `site_member` → `GetVisibleOrgIDs` 由「商户根 + 全部子网点」收敛为「商户根」（D3 锁定，不在本单扩面）。若该群体确需跨网点只读数据，应按 D2 另立 `merchant_staff` 取值 Issue 评估。
- **既有 `merchant_admin` 账号（role=OWNER/ADMIN）**：判定不变（R2 覆盖），无需数据迁移、无需重新登录以外的前端动作；JWT 未变、`business_role` 为请求期计算。
- **前端徽标**：PC 顶栏读前端本地镜像（`App.jsx:267`），**不会**因本单自动变正确 → follow-up Issue（D4）。

*Model: DeepSeek V4.1 Flash 1017*


## Accepted Plan — #2747 派生主角色口径：功能角色优先 + 影子行不算员工 + 对账 allow 并集 functional_roles

### 0. 结论与范围

本单是**一个不变量、三个消费者**：`users.role` 是**派生主角色（功能角色）**，而 `merchant_members.role` 里的
`member` / `site_member` / `site_admin` 只是「商户能统计全部人员」的**影子归属，不代表权限、不算员工**。
不变量收敛为**单一谓词** `services.IsDirectMerchantRole(role)`（直属 = `merchant_admin` / `merchant_staff` /
`repair_technician`；其余一律影子），再由三个消费者复用：

1. `backend/handlers/user_cache.go::resolveUserCache` —— 派生改为「功能角色优先」：`site_members.roles` /
   `technician_profiles` / 直属 `merchant_members.role` 产出主角色；影子行只提供归属上下文，**不参与主角色**，
   单独存在时得到顾客态 `USER`（归属列保留，不零化）。
2. `backend/handlers/personnel.go` —— 商户视图的「直属员工」只认直属白名单（影子行不再当直属），
   `direct=true` 与 by-id 可见性（`hasMerchantMembership`）同源收口。
3. `scripts/reconcile-user-cache.sh` —— 允许集合 = `map(iam_role) ∪ functional_roles`（不再要求正向映射
   等于关系角色），多角色用户不再被误报 `ROLE_MISMATCH`。

同源（same-class）收口一并做，否则不变量在隔壁页面立刻复现：`backend/handlers/user_management.go`
（账户管理 `personnel_type` 与详情区块门控）、`backend/services/user_roles_backfill.go`（回填计划器把影子码
并入 `users.roles` 镜像）。

**明确不做**：存量 `merchant_members.role` 值的回填/改写（DB 写红线 + 需 Owner 授权，落 `ops` 待办）；
前端（PC/H5/weapp）零改动（过滤在后端，响应字段不变）；鉴权/JWT claims 不变（权限仍走 IAM）。

### 1. Input Truth & Tool Preflight

- **Source of truth（实现）**：仓库代码 + 表结构（`merchant_members.role varchar(20) default 'site_member'`、
  `site_members.roles jsonb`、`technician_profiles`）+ 既有单源派生点
  `backend/services/role_derive.go::DeriveRoles`（#2626 D4 优先级：`merchant_admin > site_admin >
  repair_technician > merchant_staff > site_member`）。
- **Source of truth（数据形态）**：本单正文给出的实测计数（prod：5 名网点人员 `merchant_members.role='site_member'`
  但功能角色为 `site_admin`×2 / `repair_technician`×1；pre：`1243547→repair_technician`、
  `56587/234252→site_admin`）。analyze 为轻节点，**不连生产/预生产库**；数字只作为夹具设计依据，
  不作为验收断言（验收断言全部落在本地测试库与离线 fixture）。
- **差异核对**：`users.roles`（IAM `functional_roles` 镜像，迁移 20261128001 只加列 + #2703/#2724 回填）
  与成员表可能分叉 —— 本单**不把 `users.roles` 作为 `resolveUserCache` 的派生输入**（否则 #2703 回填进去的
  影子码会回流成主角色，缺陷原样复活）；镜像的单一 owner 仍是 `services.DeriveRoles`（#2657 已登记
  `REGISTRY_ROLE_NO_MIRROR`：`user_cache.go` 只写三列缓存、不写镜像）。
- **损坏输入拒绝规则**：`site_members` 行指向不存在的 `sites` 行 → `resolveUserCache` 仍返回错误（不猜归属）；
  `merchant_members.role` 为空/未知码 → 一律按影子处理（fail-closed，不升权）；夹具与期望矛盾 →
  回 Architect 修计划，Developer 不得自改期望值。
- **Tool Preflight**：证据执行器 `scripts/verify-2747.sh` 分 8 个 mode，每个 mode 先打印
  `FIXTURE=<name> SEED=<摘要>` 与 provenance 首行，再跑定向命令并输出 `TOKEN=VALUE`；
  脚本自身 dry-run：`bash scripts/verify-2747.sh r1` 先于修复在分支上跑一次（红样本），修复后重跑（绿）。
  盲区显式登记：脚本无法覆核真实 IAM 侧 `functional_roles`（只在对账 fixture 中合成），
  生产/预生产数据核对由 `ops` 行承担。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/handlers/personnel_2065_test.go:106`（`directMember` 夹具） | `merchant_members{role:'site_member'}` 且断言在商户视图与 `direct=true` 中出现为「直属员工」 | **夹具改为 `role:'merchant_staff'`**，正向断言保持；新增 `shadowMember`（`role:'site_member'`、无网点）断言**不在**列表 | 影子行不算直属（本单口径） |
| `backend/handlers/personnel_2065_test.go`（`TestPersonnel2067_MembershipAnchorAndDirect`） | 含「直属员工」= 任意 `merchant_members` 行 | **保持**（夹具改 `merchant_staff` 后语义不变） | 只改夹具数据形态，不改断言意图 |
| `backend/handlers/account_mgmt_2064_test.go` | 员工筛选 = 存在任一成员行 | **保持**既有子集断言；新增影子用户 → `personnel_type=customer` | 新增用例，不翻转旧行 |
| `backend/handlers/user_detail_2108_test.go` | 网点成员/师傅 = `staff` | **保持**；新增影子用户 = `customer` | 新增用例 |
| `backend/services/user_roles_backfill_2703_test.go` | U1–U4 期望集合 | **保持**；新增 U5（影子 only）→ `SkipNoStaff`、镜像不并入 `site_member` | 新增用例 |
| `scripts/tests/test_reconcile_user_cache_2623.sh:85` | `ROLE_MISMATCH=2` | **`ROLE_MISMATCH=3`**（新增 `u-fn-negative` 反例：`STAFF` + fn `site_member` 而本地 `site_admin`，仍须报）；同时新增 `u-fn-multi`（`STAFF` + fn `site_member,site_admin`，本地 `site_admin`）→ **不报** | allow 并集后仍须保留对未合法化角色的判定 |
| `backend/handlers/account_merge_2567_test.go` | Y（直属 `merchant_staff`）得 `merchant_staff` / 商户租户/组织 | **保持** | 直属优先的上下文锚点语义不变 |
| **合计翻转既有断言：1 处**（`personnel_2065_test.go` 的夹具数据形态 + 其正向/负向断言重排）；其余为保持或新增 | — | — | — |

### 3. 实现要点（逐缺陷，含验证方式）

#### 3.1 `resolveUserCache`（缺陷 1）

- 新增 `backend/services/role_derive.go`：

  ```go
  // directMerchantRoles = 真正的商户直属角色（写入口径：member/site_member/site_admin 均为影子）。
  func IsDirectMerchantRole(role string) bool
  func DirectMerchantRoles() []string // 供 SQL IN 使用（返回副本）
  ```

- `resolveUserCache` 重写为「候选集合 → 单点派生」：
  1. `site_members`（active，`created_at ASC`）：候选 += `EffectiveRoles()`，上下文锚 = 首行所属 `sites` 行；
  2. `technician_profiles`（存在即候选 `repair_technician`；上下文兜底 tenant）；
  3. `merchant_members`（active）：**仅直属角色**进候选与上下文；影子行只记归属；
  4. `primary = services.DeriveRoles("", "", candidates).Primary`；为空则 `USER`；
  5. 上下文优先级：直属商户关系 > 网点（`sites.tenant_id` / `sites.org_id`）> 商户直属技师档案 > 仅影子
     （保留归属列）> 无成员关系（`USER` + nil UUID）。
- **验证**：`go test ./handlers -run 'TestUserCache2747ClassMatrix|TestUserCache2747ContextAndIdempotency'`，
  token：`CLASS_SITE_ADMIN=1`、`CLASS_SITE_TECH=1`、`CLASS_MERCHANT_STAFF=1`、`CLASS_MERCHANT_TECH=1`、
  `CLASS_SHADOW_ROLE=USER`、`CACHE_IDEMPOTENT=1`、`CACHE_WRITES_NO_ROLES_MIRROR=1`。

#### 3.2 `personnel.go`（缺陷 2）

- `personnelMerchantView` 第 2 步扫描 `merchant_members` 时按 `services.DirectMerchantRoles()` 过滤；
  `assemblePersonnel` 的 `isDirect` 因此只对直属角色为真（影子 + 无网点 → 不进列表）。
- `hasMerchantMembership` 的 `merchant_members` 子句加同一角色过滤（by-id 可见性与列表同口径，
  api.md §10.18.6 的「可见 = 列表 membership 口径 ∪ …」保持成立）。
- **验证**：`TestPersonnel2747DirectFilter` + 既有 `TestPersonnel2065_MerchantView` /
  `TestPersonnel2067_MembershipAnchorAndDirect` 同批回归（token `SHADOW_MEMBER_ABSENT=1`、`BYID_SHADOW_HIDDEN=1`）。

#### 3.3 `reconcile-user-cache.sh`（缺陷 3）

- `allowed_local_roles`：基础集合仍由 IAM 关系角色映射；随后把 `functional_roles` 中**属于已知功能角色码**
  （`ToIAMRole` 正向原像：`merchant_admin`/`site_admin`/`site_member`/`merchant_staff`/`repair_technician`）
  的码**无条件并入**（不再要求 `iam_role_of_template(code) == relation_role`）。
- 未知关系角色 + 空 fn 仍 `ROLE_UNVERIFIED`；`ROLE_REPAIR_SUPPORTED` 恒 0、只读闸门（`DB_WRITES=0`）不变。
- **验证**：`bash scripts/tests/test_reconcile_user_cache_2623.sh r1`（新增 fixture 两行 + 断言 `ROLE_MISMATCH=3`
  与 `u-fn-multi` 不出现在 DETAIL；`u-fn-negative` 仍出现）。

#### 3.4 同源收口（不变量复用）

- `user_management.go`：`personnel_type` 筛选与 `isStaffPerson` 的 `merchant_members` 子句改用
  `services.DirectMerchantRoles()`（影子 → 顾客；`site_members` / `technician_profiles` 判定不变）。
- `services/user_roles_backfill.go`：候选集合只接受直属 `merchant_members.role`（影子码不再并入 `users.roles`）。
- **验证**：`TestUserManagement2747ShadowNotStaff` + `TestUserRolesBackfill2747Shadow`；既有
  `TestUserManagement2064_PersonnelTypeFilter` / `TestUserRolesBackfill2703` 同批回归。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 主角色派生四类映射 | `backend/handlers/user_cache.go`、`backend/services/role_derive.go`、`backend/handlers/user_cache_2747_test.go` | `bash scripts/verify-2747.sh r1` | 网点管理员/网点技师/直属 staff/直属技师/仅影子 五种夹具 | 后端 | 前四类分别得 `site_admin`/`repair_technician`/`merchant_staff`/`repair_technician`；仅影子得 `USER` 且 `role != site_member`；`BASE_LACKS_DIRECT_PREDICATE=1` 且 `HEAD_HAS_DIRECT_PREDICATE=1` | R1 |
| R2 上下文锚定与幂等 | `backend/handlers/user_cache.go`、`backend/handlers/user_cache_2747_test.go` | `bash scripts/verify-2747.sh r2` | 网点成员 + 影子商户行（org 必须取 `sites.org_id`）；直属 + 网点并存（直属优先）；重复调用两次 | 后端 | `CONTEXT_SITE_ORG_FROM_SITES=1`、`CONTEXT_SHADOW_DOES_NOT_OVERWRITE=1`、`CONTEXT_DIRECT_PRECEDES=1`、`CACHE_IDEMPOTENT=1`、`CACHE_WRITES_NO_ROLES_MIRROR=1` | R2 |
| R3 人员管理直属判定 | `backend/handlers/personnel.go`、`backend/handlers/personnel_2065_test.go` | `bash scripts/verify-2747.sh r3` | 影子行（`site_member`/`member`）无网点；直属 `merchant_staff`；网点成员；`direct=true`；by-id | 后端 | 影子行不出现（`SHADOW_MEMBER_ABSENT=1`、`SHADOW_MEMBER_ABSENT_DIRECT=1`），直属 staff 与网点成员仍出现，by-id 对影子行返回不可见（`BYID_SHADOW_HIDDEN=1`） | R3 |
| R4 账户管理人员类型 | `backend/handlers/user_management.go`、`backend/handlers/account_mgmt_2064_test.go`、`backend/handlers/user_detail_2108_test.go` | `bash scripts/verify-2747.sh r4` | 影子用户 + 网点成员 + 师傅 + 纯顾客，筛选 `personnel_type=staff` / `=customer`；详情 `personnel_type` | 后端 | 影子用户落 customer 且在 staff 筛选外（`STAFF_FILTER_EXCLUDES_SHADOW=1`），网点成员/师傅仍 staff（`STAFF_FILTER_KEEPS_SITE_MEMBER=1`），详情 `DETAIL_SHADOW_CUSTOMER=1` | R4 |
| R5 回填计划器排除影子码 | `backend/services/user_roles_backfill.go`、`backend/services/user_roles_backfill_2703_test.go` | `bash scripts/verify-2747.sh r5` | 仅影子 `merchant_members.role='site_member'` + 空镜像 | 后端 | 该行 `SkipNoStaff=1` 且期望集合不含 `site_member`（`BACKFILL_SHADOW_SKIPPED=1`）；直属 `merchant_staff` 仍并入（`BACKFILL_DIRECT_INCLUDED=1`） | R5 |
| R6 对账 allow 并集 | `scripts/reconcile-user-cache.sh`、`scripts/tests/test_reconcile_user_cache_2623.sh`、`scripts/fixtures/reconcile-2623/iam.tsv`、`scripts/fixtures/reconcile-2623/local.tsv` | `bash scripts/verify-2747.sh r6` | `STAFF` + fn `site_member,site_admin`（本地 `site_admin`）；反例 `STAFF` + fn `site_member`（本地 `site_admin`） | 后端（离线 fixture） | `u-fn-multi` 不产生 DETAIL（`RECONCILE_FN_MULTI_NOT_FLAGGED=1`），`u-fn-negative` 仍报（`RECONCILE_FN_NEGATIVE_STILL_FLAGGED=1`），`ROLE_MISMATCH=3`，`DB_WRITES=0` | R6 |
| R7 编译与格式 | `backend/handlers/user_cache.go`、`backend/handlers/personnel.go`、`backend/handlers/user_management.go`、`backend/services/role_derive.go`、`backend/services/user_roles_backfill.go` | `bash scripts/verify-2747.sh r7` | 修后干净树 | 后端 | `GO_BUILD_EXIT=0`、全包编译冒烟（`-run '^$'`）退出 0（`COMPILE_SMOKE_EXIT=0`）、`gofmt -l` 对 5 个改动文件输出为空（`GOFMT_CLEAN=1`） | R7 |
| R8 文档口径同步 | `docs/spec/api/api.md`、`docs/ops/user-cache-reconcile.md` | `bash scripts/verify-2747.sh r8` | 修后文档 | 文档 | 合并小节写明「直属关系优先、影子不参与派生」（`API_MERGE_PRIORITY_UPDATED=1`）；人员管理小节写明直属白名单与影子排除（`API_SHADOW_DIRECT_SEMANTICS=1`）；对账文档写明 allow 并集 fn（`RECONCILE_DOC_FN_UNION=1`）与影子术语（`RECONCILE_DOC_SHADOW_TERM=1`） | R8 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 5 个用户：`site_members.roles=['site_admin']`+影子行；`roles=['site_member','repair_technician']`；`merchant_members.role='merchant_staff'`；仅 `technician_profiles`；仅影子 `role='site_member'` | `reconcileUserCache(tx,userID)`（生产入口：成员变更事务内重算） | `docs/evidence/2747/R1-cache-class.txt` |
| R2 | 网点成员（`site.org_id != merchant org`）+ 影子商户行；直属 staff + 同租户网点成员；同一用户连跑两次 | 同上 | `docs/evidence/2747/R2-cache-context.txt` |
| R3 | 影子行（`site_member`/`member`，无网点）、直属 `merchant_staff`、网点成员、`direct=true`、`GET /api/admin/personnel/:id` 等价 by-id 判定 | `GET /api/admin/personnel`（merchant 视图） | `docs/evidence/2747/R3-personnel-direct.txt` |
| R4 | 影子用户 + 网点成员 + 师傅 + 纯顾客；`personnel_type=staff/customer`；`GET /api/admin/user-management/:id` | `GET /api/admin/user-management`、`/:id` | `docs/evidence/2747/R4-usermgmt-type.txt` |
| R5 | 影子 only（`role='site_member'`，空 `users.roles`）+ 直属 `merchant_staff` + 师傅 | `services.PlanUserRolesBackfill`（回填工具） | `docs/evidence/2747/R5-backfill-shadow.txt` |
| R6 | `scripts/fixtures/reconcile-2623`（新增 `u-fn-multi` / `u-fn-negative` 两行） | `scripts/reconcile-user-cache.sh --fixture`（预生产巡检同一入口） | `docs/evidence/2747/R6-reconcile-allow.txt` |
| R7 | 修后干净树、5 个改动 Go 文件 | `go build ./...`、`go test ./... -run '^$'`、`gofmt -l` | `docs/evidence/2747/R7-compile-smoke.txt` |
| R8 | 修后 `docs/spec/api/api.md`（合并小节 + 10.18.0）、`docs/ops/user-cache-reconcile.md`（角色小节） | 文档静态断言 | `docs/evidence/2747/R8-docs.txt` |

### Assertions

- headers: 每个 artifact 首行为 `# build=1.0.<fix短码> # commit=<40位 sha> # dirty=false`，第三行 `# tree=<sha>`，末行 `# RESULT=PASS`
- title/section order: R8 断言 api.md 中「#2567 缓存镜像」段在「人员管理」段之前（保持文档结构）
- row count: 每个 artifact 的 `TOKEN=VALUE` 行数 = 该行断言 token 数（8/6/5/5/3/5/3/4），缺行即 FAIL
- ID set: R1 的 5 类用户 ID 集合精确等于夹具 seed 的 5 个 UUID；DETAIL 行 ID 集合精确等于 fixture 期望
- language: token 名全大写英文；断言值只允许 `0/1/customer/staff/USER`
- derived values: `CLASS_SHADOW_ROLE` 必须逐字等于 `USER`；`ROLE_MISMATCH` 必须等于 `3`；`personnel_type` 必须等于 `customer`
- provenance: artifact 的 `# commit` 必须是本单 `fix(issue-2747)` 提交且为其祖先；`dirty=false`
- negative: R1 不得出现 `CLASS_SHADOW_ROLE=site_member`；R3 不得出现影子行姓名；R6 DETAIL 不得出现 `u-fn-multi`；R5 期望集合不得含 `site_member`

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 口径权威 = `target_semantics`（#2747 Owner 2026-12-01 四类成员表）；历史形态只作为红样本对照 | Owner | 本计划接受即锁定 | 不接受则阻塞（不得按旧 `merchant_members` 优先口径实现） |
| D2 仅影子用户（`member`/`site_member`/`site_admin` 且无网点/技师档案）→ `users.role=USER`，`tenant_id/org_id` **保留商户归属**（不零化，避免破坏统计归属与 `attribution`） | Architect | Owner 未反对即按此实现；如需零化另立 Issue | 记录 RISK：若 Owner 要求零化，仅需改一处上下文分支（矩阵 R2 负例已固定） |
| D3 `merchant_members.role` 取值（`member` vs `site_member`）统一为**读侧谓词**（`IsDirectMerchantRole`），**不做存量值回填/改写**（DB 写红线，需 Owner 授权） | Owner + Ops | `ops` 行核对预生产 3 行漂移后由 Owner 决定是否回填 | 不回填则影子行按影子处理，功能不受影响（写入侧口径另立） |
| D4 `users.roles` 镜像不作为 `resolveUserCache` 派生输入（避免 #2703 回填的影子码回流；镜像单源仍为 `services.DeriveRoles`） | Architect | 本计划接受即锁定 | 若改为读镜像，R1 影子类断言会回到 `site_member` → 不得接受 |
| D5 三缺陷同单承载（不拆分）：同一不变量 + 同一谓词 + 同一文档口径，拆分将复制 foundation 并产生两份口径 | Architect + Owner | Owner 未要求拆分即锁定 | Owner 要求拆分 → 本计划 abort，另立 3 个子单 |
| D6 `historical_baseline` 只用于红样本（`BASE_LACKS_DIRECT_PREDICATE=1`），所有验收行以 `target_semantics` 为准 | Architect | 本计划接受即锁定 | 混用时按 `E_SEMANTICS_AUTHORITY` 处理 |

## Out of Scope

- `backend/handlers/staff_members.go`（`GET /staff/members`）的 `scope=direct` 同类判据：该端点**无前端调用方**
  （`grep -rn "staff/members" frontend-pc/src frontend-mobile/src` 为 0 命中），不在 api.md §10.18 人员管理视图内；
  本单不扩面，若日后接线须复用 `services.DirectMerchantRoles()`。
- `backend/handlers/merchant_member.go`（商户成员管理）：该页展示的是真实 `merchant_members` 行，影子行是本页
  合法数据（统计归属），不按「员工」语义过滤。
- 存量 `merchant_members.role` 值回填/改写（DB 写红线，需 Owner 授权）：由 `ops` 行核对后另行处置。
- 前端（`frontend-pc` / `frontend-mobile`）零改动：过滤全部在后端，响应字段集合不变，页面不需要改文案或门控。
- 鉴权与 JWT claims：权限判定走 IAM（`middleware.GetBusinessRole` 读 claims），本单不改鉴权路径，
  也不改 `users.roles` 的写入口径（#2657 `REGISTRY_ROLE_NO_MIRROR` 保持）。
- 删除/合并 `member` 影子行本身、以及对账工具 `--include-role` 的 `ROLE_MISMATCH` 自动修复（多对一不可逆，
  仍由人工/新单决定）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2747.sh r1 > docs/evidence/2747/R1-cache-class.txt` | `docs/evidence/2747/R1-cache-class.txt` | exit 0 且含 `GO_BUILD_EXIT=0`、`CACHE_CLASS_TEST_EXIT=0`、`CLASS_SITE_ADMIN=1`、`CLASS_SITE_TECH=1`、`CLASS_MERCHANT_STAFF=1`、`CLASS_MERCHANT_TECH=1`、`CLASS_SHADOW_ROLE=USER`、`BASE_LACKS_DIRECT_PREDICATE=1`、`HEAD_HAS_DIRECT_PREDICATE=1` | PASS（9 项 token 全为期望值） | `CLASS_SHADOW_ROLE` 落到 `site_member`（影子进入主角色）、任一类映射错位、`GO_BUILD_EXIT` 非 0、`HEAD_HAS_DIRECT_PREDICATE` 未命中 → FAIL | dev |
| R2 | `bash scripts/verify-2747.sh r2 > docs/evidence/2747/R2-cache-context.txt` | `docs/evidence/2747/R2-cache-context.txt` | exit 0 且含 `CACHE_CONTEXT_TEST_EXIT=0`、`CONTEXT_SITE_ORG_FROM_SITES=1`、`CONTEXT_SHADOW_DOES_NOT_OVERWRITE=1`、`CONTEXT_DIRECT_PRECEDES=1`、`CACHE_IDEMPOTENT=1`、`CACHE_WRITES_NO_ROLES_MIRROR=1` | PASS（6 项 token 全为期望值） | 影子行把 `org_id` 写回商户组织（`CONTEXT_SHADOW_DOES_NOT_OVERWRITE` 不成立）、二次调用角色漂移（`CACHE_IDEMPOTENT` 不成立）、`users.roles` 被写入（`CACHE_WRITES_NO_ROLES_MIRROR` 不成立）→ FAIL | dev |
| R3 | `bash scripts/verify-2747.sh r3 > docs/evidence/2747/R3-personnel-direct.txt` | `docs/evidence/2747/R3-personnel-direct.txt` | exit 0 且含 `PERSONNEL_TEST_EXIT=0`、`DIRECT_STAFF_LISTED=1`、`SHADOW_MEMBER_ABSENT=1`、`SHADOW_MEMBER_ABSENT_DIRECT=1`、`SITE_MEMBER_STILL_LISTED=1`、`BYID_SHADOW_HIDDEN=1` | PASS（6 项 token 全为期望值） | 影子行出现在商户视图或 `direct=true`（`SHADOW_MEMBER_ABSENT` 不成立）、直属 staff 消失、by-id 仍可打开影子行（`BYID_SHADOW_HIDDEN` 不成立）→ FAIL | dev |
| R4 | `bash scripts/verify-2747.sh r4 > docs/evidence/2747/R4-usermgmt-type.txt` | `docs/evidence/2747/R4-usermgmt-type.txt` | exit 0 且含 `USERMGMT_TEST_EXIT=0`、`PERSONNEL_TYPE_SHADOW=customer`、`STAFF_FILTER_EXCLUDES_SHADOW=1`、`DETAIL_SHADOW_CUSTOMER=1`、`STAFF_FILTER_KEEPS_SITE_MEMBER=1` | PASS（5 项 token 全为期望值） | `PERSONNEL_TYPE_SHADOW=staff`、影子用户出现在 `personnel_type=staff` 结果、网点成员被误排除 → FAIL | dev |
| R5 | `bash scripts/verify-2747.sh r5 > docs/evidence/2747/R5-backfill-shadow.txt` | `docs/evidence/2747/R5-backfill-shadow.txt` | exit 0 且含 `BACKFILL_TEST_EXIT=0`、`BACKFILL_SHADOW_SKIPPED=1`、`BACKFILL_DIRECT_INCLUDED=1` | PASS（3 项 token 全为期望值） | 影子行期望集合含 `site_member`（`BACKFILL_SHADOW_SKIPPED` 不成立）、直属 `merchant_staff` 被误跳过 → FAIL | dev |
| R6 | `bash scripts/verify-2747.sh r6 > docs/evidence/2747/R6-reconcile-allow.txt` | `docs/evidence/2747/R6-reconcile-allow.txt` | exit 0 且含 `RECONCILE_TEST_EXIT=0`、`RECONCILE_FN_MULTI_NOT_FLAGGED=1`、`RECONCILE_FN_NEGATIVE_STILL_FLAGGED=1`、`ROLE_MISMATCH=3`、`DB_WRITES=0` | PASS（5 项 token 全为期望值） | `u-fn-multi` 仍出现在 DETAIL（`RECONCILE_FN_MULTI_NOT_FLAGGED` 不成立）、`u-fn-negative` 消失、`DB_WRITES` 非 0 → FAIL | dev |
| R7 | `bash scripts/verify-2747.sh r7 > docs/evidence/2747/R7-compile-smoke.txt` | `docs/evidence/2747/R7-compile-smoke.txt` | exit 0 且含 `GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GOFMT_CLEAN=1` | PASS（3 项 token 全为期望值） | `go build ./...` 非 0、编译冒烟非 0、`gofmt -l` 输出非空 → FAIL | dev |
| R8 | `bash scripts/verify-2747.sh r8 > docs/evidence/2747/R8-docs.txt` | `docs/evidence/2747/R8-docs.txt` | exit 0 且含 `DOCS_EXIT=0`、`API_MERGE_PRIORITY_UPDATED=1`、`API_SHADOW_DIRECT_SEMANTICS=1`、`RECONCILE_DOC_FN_UNION=1`、`RECONCILE_DOC_SHADOW_TERM=1` | PASS（5 项 token 全为期望值） | api.md 仍写「`merchant_members` 优先」、人员管理仍把 `merchant_members` 全量当直属、对账文档仍写「正向映射等于关系角色」才并入 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/role_derive.go`
- `backend/handlers/user_cache.go`
- `backend/handlers/personnel.go`
- `backend/handlers/user_management.go`
- `backend/services/user_roles_backfill.go`
- `backend/handlers/user_cache_2747_test.go`
- `backend/handlers/personnel_2065_test.go`
- `backend/handlers/account_mgmt_2064_test.go`
- `backend/handlers/user_detail_2108_test.go`
- `backend/services/user_roles_backfill_2703_test.go`
- `scripts/reconcile-user-cache.sh`
- `scripts/tests/test_reconcile_user_cache_2623.sh`
- `scripts/fixtures/reconcile-2623/iam.tsv`
- `scripts/fixtures/reconcile-2623/local.tsv`
- `scripts/verify-2747.sh`
- `docs/spec/api/api.md`
- `docs/ops/user-cache-reconcile.md`
- `docs/evidence/2747/plan.md`
- `docs/evidence/2747/R1-cache-class.txt`
- `docs/evidence/2747/R2-cache-context.txt`
- `docs/evidence/2747/R3-personnel-direct.txt`
- `docs/evidence/2747/R4-usermgmt-type.txt`
- `docs/evidence/2747/R5-backfill-shadow.txt`
- `docs/evidence/2747/R6-reconcile-allow.txt`
- `docs/evidence/2747/R7-compile-smoke.txt`
- `docs/evidence/2747/R8-docs.txt`
- `docs/evidence/2747/evidence.json`
- `docs/evidence/2747/pre-ready-2747.json`

### Workload

- Size: L
- Basis: 6 个产品文件（含 1 个谓词单点与 1 个离线对账脚本）+ 6 个测试/夹具文件 + 1 个证据执行器 + 2 份核心/运维文档 + 10 个证据产物；无 migration、无前端、无跨仓依赖
- Confidence: medium（口径已在正文给定，但 D2「仅影子用户的归属列保留」与 D3「不回填存量值」属本单决策，需 Owner 默认认可）

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2747 --summary-file tmp/pre-ready-2747-summary.md --changed-files tmp/pre-ready-2747-changed.txt --evidence-file docs/evidence/2747/evidence.json --report docs/evidence/2747/pre-ready-2747.json`
- 全量回归不在行级执行（#2651 吞吐规则）：`go build ./...` + 定向测试 + 编译冒烟在本单，`go test ./...` 全量由 /review 阶段 P5 baseline 差分承担。
- 部署侧（`ops`，非本单阻塞）：预生产 `merchant_members.role` 漂移行核对、以及 `reconcile-user-cache.sh --apply`（Owner 授权）后的 `ROLE_MISMATCH` 复测，由本单收口时创建的 `Ops-Followup` 跟踪单（label `waitForConfirm`，无 `status:*`）承载；Work Summary 只登记待办，不得写成已完成。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 网点管理员被写回 `site_member` | 任何成员变更触发 `reconcileUserCache` | `resolveUserCache` 以 `merchant_members.role` 优先，影子行覆盖功能角色 | 无 `resolveUserCache` 单测；#2567 用例只有直属 `merchant_staff` 形态 | 解绑/移除成员、账户合并、扫码绑定三处重算点 | `backend/handlers/user_cache.go` | 影子 + 网点夹具修前得 `site_member`、修后得 `site_admin`；`BASE_LACKS_DIRECT_PREDICATE=1` | 谓词单点 `services.IsDirectMerchantRole` 三处复用 |
| 「直属员工/直属商户」把统计影子当员工 | 商户视图或 `direct=true` | `personnelMerchantView` 收全部 active `merchant_members` 行 | 夹具本身用 `role='site_member'` 断言为直属（缺陷被测试固化） | `user_management.go` 员工筛选、`hasMerchantMembership`、回填计划器 | `backend/handlers/personnel.go` | `SHADOW_MEMBER_ABSENT=1`；夹具改 `merchant_staff` 后正向仍绿 | 夹具改按「直属 vs 影子」成对 seed |
| 影子行把 `users.org_id` 拉回商户组织 | 网点成员同时有商户影子 | 商户分支先命中即 `return`，不再看 `sites` | 单一站点夹具无法暴露上下文错位 | 账户合并站点变体、扫码绑定 | `backend/handlers/user_cache.go` | `CONTEXT_SHADOW_DOES_NOT_OVERWRITE=1`（修前为 0） | `site.org_id != merchant org` 作为夹具硬约束 |
| 多角色用户被误报 `ROLE_MISMATCH` | IAM `STAFF` + fn `site_member,site_admin` | `allowed_local_roles` 只并入「正向映射等于关系角色」的 fn 码 | fixture 只有单 fn 码，多码形态未覆盖 | 对账 `--apply` 修复通道（#2624）与 #2595 回填 | `scripts/reconcile-user-cache.sh` | 新增 `u-fn-multi`（修前报、修后不报）与 `u-fn-negative`（始终报） | allow 集合改为「映射 ∪ 已知功能角色码」并留反例 |
| 账户管理把影子顾客算员工、隐藏顾客资料区块 | `personnel_type=staff` 筛选或详情 | `staffExists` 只看成员行存在，不看角色语义 | 既有 #2064 夹具无影子形态 | 员工详情 `isStaffPerson` | `backend/handlers/user_management.go` | `PERSONNEL_TYPE_SHADOW=customer`（修前 staff） | 与人员管理共用同一角色白名单 |
| 回填把影子码写进 `users.roles` | 运维执行 #2703 回填工具 | 计划器候选集合直接并入 `merchant_members.role` | 回填用例无影子形态 | 未来任何「成员并集 → 镜像」脚本 | `backend/services/user_roles_backfill.go` | `BACKFILL_SHADOW_SKIPPED=1`（修前为 0） | 计划器复用同一谓词；镜像单源仍为 `DeriveRoles` |
| 预生产存在 `mm=site_member` + `users.role=merchant_staff` 漂移行 | 历史写入口径不一（邀请/改角色写点） | 写侧把网点域角色写入商户影子行 | 无跨表一致性断言 | `staff_invite.go` 影子写点、`user_staff.go` 改角色同步 | 读侧容忍（本单）+ ops 数据核对 | `OPS_PENDING_ROWS=3` 与正文一致 | ops 行核对后由 Owner 决定回填（不静默改库） |
| 重复重算导致角色抖动 | 同一用户连续两次成员变更 | 派生无单点、分支互相覆盖 | 无幂等用例 | 合并/绑定/解绑重算 | `resolveUserCache` | `CACHE_IDEMPOTENT=1` | 追加「连跑两次结果一致」断言 |
| `/staff/members` 仍把影子当直属 | 该端点 `scope=direct` | 同类 SQL 未收敛 | 该端点无前端调用方，测试缺 | `staff_members.go` | Out of Scope（登记） | 不适用（端点无调用方） | Out of Scope 写明「接线时须复用 `services.DirectMerchantRoles()`」 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2747/R1-cache-class.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R2-cache-context.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R3-personnel-direct.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R4-usermgmt-type.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R5-backfill-shadow.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R6-reconcile-allow.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R7-compile-smoke.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2747/R8-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §「扫码绑定」行为第 4 条（约 L377） | 「Y 继承组织身份（`merchant_members` 优先，其次 `site_members`+`sites`）」 | 改为「直属商户关系（`merchant_admin`/`merchant_staff`/`repair_technician`）优先，其次 `site_members`+`sites`；`member`/`site_member`/`site_admin` 影子行不参与主角色派生，仅保留归属」 | 派生优先级变更（缺陷 1） |
| `docs/spec/api/api.md` §10.18.0 人员列表（约 L6825、L6835） | 「各网点成员 ∪ **商户直属员工**（`merchant_members`）∪ 维修师傅」；`direct` 语义同为 `merchant_members` 全量 | 改为「直属员工 = `merchant_members.role ∈ {merchant_admin, merchant_staff, repair_technician}`；影子行（`member`/`site_member`/`site_admin`）不计入列表与 `direct=true`，也不参与 by-id 可见性」 | 缺陷 2 + 同源收口 |
| `docs/ops/user-cache-reconcile.md` §3 角色集合（约 L81-L92） | 「关系上的 `functional_roles` 若含唯一可正向映射到该 IAM 角色的角色模板码，会并入允许集合」 | 改为「允许集合 = `map(iam_role)` ∪ `functional_roles` 中属于已知功能角色码的项（不再要求正向映射等于关系角色）；未知关系角色 + 空 fn 仍 `ROLE_UNVERIFIED`」；并补一行「影子码（`member`/`site_member`/`site_admin`）在 `merchant_members.role` 上不算员工」 | 缺陷 3 + 术语统一 |

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*


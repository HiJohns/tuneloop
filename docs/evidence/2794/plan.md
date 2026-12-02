## Accepted Plan — #2794 [Bug] 账号合并：本地镜像必须跟随 IAM 合并后的最终关系（本地不得高于 IAM）+ `ACCOUNT_MERGE` 审计幂等（Rev.2 · 2026-12-02 · 按 Investigation Packet 校正 R7 登记面）

Tags: bug, code:go, code:test, code:doc

> **范围裁定（Architect）**：本单交付 **tuneloop 侧**。Issue 的两层缺陷分开归属：
> ① **IAM 合并去重不升级角色**（`beaconiam/internal/auth/handler.go` `performWxMerge` 的 `dup > 0` 分支只停用源关系）是
> 「角色未转入」的**根因**，属共享引擎，按 `AGENTS.md`「根因下沉」不得在应用层做补偿 → 已另立 **HiJohns/beaconiam#522**（`status:todo`）。
> ② **本单**收口 tuneloop 侧两条真实缺陷：`migrateMergedAccountLocal` 把成员行无条件改挂 Y 并用成员关系派生 `users.role`，
> 使本地**高于** IAM（本地 `merchant_staff` / IAM `member`），且 `users.roles` 镜像从不更新；以及 `ACCOUNT_MERGE` 审计在
> 「同步调用 + `user.account_merged` 回调」并发/重放下写 2 条（预生产实测 `04:06:57.122` / `.137`）。
>
> 本单不重复实现 IAM 的合并策略（不调 IAM 写接口「补偿」角色）：`UpdateUserRoleInOrg` 之类的应用层补偿会让
> 「同 org 冲突合并」在 IAM 与 tuneloop 各有一份策略，且其它 IAM 消费方仍拿不到角色 —— 与 `AGENTS.md`
> 《根因下沉预判》冲突。
>
> 交付后语义是**单一权威**：本地 staff 行与 `users.role/roles` 一律以 IAM 合并后的最终关系为准；IAM 授权到什么程度，
> 本地就迁移/镜像到什么程度（未授权 → 不迁移、不升级）。beaconiam#522 落地后，同一份代码自动得到「角色转入」。

> **Rev.2（计划自愈，`root_cause: plan_gap`）**：Developer 在 `/work` 提交 Investigation Packet
> （基于 `plan_sha256: b521f2521cab0d6fd7a04510e7113e2c304d4ec88d05bc16608267329ef5c54a`）指出原 B5 / R7 与工具口径冲突：
> 1. B2.4 的新写点是 **`users.roles` 镜像写点**（`setUserRolesMirror`），扫描器归入 `sites`（镜像侧，`REGISTRY`），
>    不是 `REGISTRY_ROLE`（role 赋值写点表）；把镜像键登记进 `REGISTRY_ROLE` → `ROLE_SITES_STALE=1` → 门禁红。
> 2. `ROLE_SITE_SAME_SOURCE = ROLE_SITES_ENUM − no_mirror(1)`（`scripts/verify-2647.sh:1022/1098`），
>    所以 `ROLE_SITES_ENUM=9` 与 `ROLE_SITE_SAME_SOURCE=9` **数学上不可同时成立**。
>
> **采纳 Packet 选项 1（推荐）**：本单只新增镜像写点（`users.role` 列仍由 `reconcileUserCache` 单写，Decision Lock D4 不变），
> 因此改登记 **`REGISTRY`**（镜像写点表 8 → 9）、`expected['WRITE_SITES_ENUM']` 改由登记集合派生；`REGISTRY_ROLE` /
> `REGISTRY_ROLE_NO_MIRROR` 一律不动 → `ROLE_SITE_SAME_SOURCE` **保持 8**。R7 从此证明的是「新镜像写点已入册 + 镜像侧零漂移」，
> 不再证明「本单新增了一对 role+mirror 写点」——这不是验收缺口（本单的 role 列按 D4 本就不新增写点）。
> 附带：`scripts/verify-2653.sh` 的清洁树常量断言 `WRITE_SITES_ENUM=8` 随写点 +1 翻转为 9（断言翻转，非判定放宽）。
> **修前实测基线**（HEAD=c34496f64，`bash scripts/verify-2647.sh _gate "$PWD" backend/handlers`）：
> `WRITE_SITES_ENUM=8` / `WRITE_SITES_UNREGISTERED=0` / `WRITE_SITES_STALE=0` / `ROLE_SITES_ENUM=9` /
> `ROLE_SITES_UNREGISTERED=0` / `ROLE_SITES_STALE=0` / `ROLE_SITE_SAME_SOURCE=8` / `NO_MIRROR_REGISTRY_EXEMPT=1` /
> `NO_MIRROR_REGISTRY_CONFLICT=0` / `UNRESOLVED_TARGET=0`。
> **口径标注（Decision Lock D11）**：上述修前数字是 **`historical_baseline`**（`WRITE_SITES_ENUM=8` / `ROLE_SITES_ENUM=9` /
> `ROLE_SITE_SAME_SOURCE=8`），本计划的**期望值**是 **`target_semantics`**（`WRITE_SITES_ENUM=9` / `ROLE_SITES_ENUM=9` /
> `ROLE_SITE_SAME_SOURCE=8`）；两者不得在同一验收行混用。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 本地合并把 X 的三张 staff 表**无条件**改挂 Y（`site_members` / `merchant_members` / `technician_profiles`），不校验 IAM 是否真的授予了该组织身份 | `backend/handlers/account_merge.go:126`（调用）、`:282`、`:321`、`:358` |
| 2 | Y 的缓存三元组由**成员关系**派生（`merchant_members` 优先），因此本地 `users.role` 可以高于 IAM | `backend/handlers/user_cache.go:48`（`resolveUserCache`）、`:101`（`reconcileUserCache`）、`account_merge.go:149` |
| 3 | `users.roles` 镜像按设计**不在**缓存重算点写（`REGISTRY_ROLE_NO_MIRROR`），合并路径也没有任何 `setUserRolesMirror` 调用 → 合并后镜像永远缺 `merchant_staff` | `backend/handlers/user_cache.go:109-115`；`scripts/verify-2647.sh:132-135`；`grep setUserRolesMirror backend/handlers/account_merge.go` 为空 |
| 4 | IAM 合并回调 payload 只有 `{from_user_id,to_user_id,openid}`，不含最终关系；tuneloop 目前没有任何「合并后读取 Y 的 IAM 关系」的代码 | `~/beaconiam/internal/auth/handler.go:2201`；`backend/handlers/iam_callback.go:219` |
| 5 | IAM 详情端点**已**返回每个活跃关系的 `role` + `functional_roles`（`COALESCE(functional_roles::text,'')`），tuneloop 客户端却只解析 `user`/`data`，顶层 `organizations` 被丢弃 | `~/beaconiam/internal/handler/user_handler.go:383-404`；`backend/services/iam_client.go:1195-1226`（`GetUser` 结构体只含 `user`/`data`） |
| 6 | 同 org 冲突时 IAM 只把 X 的关系 `is_active=false`，保留 Y 的 `member` / `[]` | `~/beaconiam/internal/auth/handler.go:2143-2160` |
| 7 | 合并本地迁移被**两个入口**调用：`POST /wechat-bind/merge`（同步）与 `user.account_merged` 回调（重试安全网），二者可并发 | `backend/handlers/wechat_bind.go:379`、`backend/handlers/iam_callback.go:219`、`backend/handlers/user_staff.go:2613` |
| 8 | `writeAccountMergeAudit` 无条件插入，没有幂等键/唯一约束 → 并发或重放各写一条 | `backend/handlers/account_merge.go:232-280`（`:276` `tx.Create`） |
| 9 | 既有用例只断言「行会迁移」，没有「IAM 未授权」分支，也没有双入口并发用例 | `backend/handlers/bind_merge_2445_test.go:38`、`backend/handlers/account_merge_2567_test.go:84` |
| 10 | 意图口径文档已按「角色随关系迁移」写成既成事实（文档领先于实现） | `docs/topics/iam/iam-notes.md:218`；`docs/cases/organization.md:343-345`；`docs/spec/api/api.md:372`（行为 2） |

**结论**：可交付修复 = ① 新增 IAM 关系读取（`GetUserRelations`）作为唯一权威输入；② `migrateMergedAccountLocal` 以该权威
**逐组织**判定是否迁移 staff 行，并用 `DeriveRoles` 重写 Y 的 `users.roles` 镜像；③ 审计改用**状态 CAS**只写一次
（不新增迁移、不删存量行）；④ 7 组新用例（含并发/未授权/缺网点三条负路径）；⑤ 文档三处口径同步 + 审计幂等说明。

### 变更点

**B1. `backend/services/iam_client.go`：新增 IAM 权威关系读取**

- 新增类型：
  ```go
  // UserOrgRelation 是 IAM GET /api/v1/users/:id 顶层 organizations[] 的元素（#2794）。
  type UserOrgRelation struct {
      OrgID           string
      Role            string   // 关系角色：OWNER/ADMIN/STAFF/member（IAM 原样）
      FunctionalRoles []string // 功能角色码（IAM 原样，可能含 customer）
  }
  ```
- 新增方法 `func (c *IAMClient) GetUserRelations(userID string) ([]UserOrgRelation, error)`：
  - 复用客户端凭证 `GET /api/v1/users/{id}`（与 `GetUser` 同端点；beaconiam `GetUser` 的 `checkUserNamespaceAccess` 对 CLIENT 令牌放行，`permission.go` 里 CLIENT → `PermissionOwner`）；
  - 解析**顶层** `organizations[]`，并兼容 `user.organizations` / `data.organizations`（与 `GetUserOrgIDs` 的同款容错）；
  - 每元素取 `id`、`role`、`functional_roles`：`functional_roles` 在 beaconiam 是 **JSON 文本**（`COALESCE(...::text,'')`），
    实现须同时接受「JSON 文本」「原生数组」「空串/缺省」三种形态（空串 → 空集合，不是错误）；
  - `is_active=false` 显式跳过（端点已只返回活跃关系，这里做防御）；`id` 为空跳过；
  - 404 → 返回 `ErrUserNotFound` 包装；其它非 200 / 解析失败 → 返回 error。**禁止**把失败降级成「无关系」（空集合会判成「未授权」，静默吞错会把合并数据判错）。
- **不修改** `GetUser`（其 `User` 结构不含 organizations，改动波及支付/发信等既有调用方）。

**B2. `backend/handlers/account_merge.go`：唯一权威判定 + 镜像 + 审计幂等**

- **B2.1 签名（必填权威，无 nil 例外）**
  `migrateMergedAccountLocal(db *gorm.DB, fromIAMSub, toIAMSub string, authority []services.UserOrgRelation) error`
  - `authority` 语义 = IAM 合并**之后** Y 的活跃关系全集；空切片 = IAM 侧无任何活跃关系（fail-closed，等同未授权）。
- **B2.2 唯一授权谓词**（包级函数，禁止在各 helper 里各写一份）
  ```go
  func iamGrantsOrgStaff(authority []services.UserOrgRelation, orgID string) bool
  ```
  - `orgID` 空 / `zeroUUID` → `false`；
  - 命中 `strings.EqualFold(r.OrgID, orgID)` 且 `isStaffRelation(r)`：
    - 关系角色 `strings.ToUpper(TrimSpace(r.Role))` ∈ `{OWNER, ADMIN, STAFF}`（`member` 明确不算），**或**
    - `r.FunctionalRoles` 中存在通过 `services.KnownRoleCode` 的规范码（`customer`/历史域角色不是规范码 → 不算授权）。
- **B2.3 逐行门闩（未授权 → 不迁移，行留在已废止的 X）**
  - `migrateMerchantMembers`：按 `row.TenantID` 判定；
  - `migrateSiteMembers`：按 `sites.org_id` 判定（沿用 `resolveUserCache` 的 sites join 口径；站点行查不到 → 未授权，fail-closed）；
  - `migrateTechnicianProfiles`：按 `row.TenantID` 判定；
  - 三个 helper 改为 `(migrated int, skipped int, err error)`；skipped 只记日志 + 进审计 details，不报错（合并本身已成功）。
- **B2.4 `users.roles` 镜像（IAM 是唯一来源）**
  - `union` = 所有命中关系的 `functional_roles` 保序拼接；`primaryRole` = 与「本次实际迁移到的组织」匹配的最高优先级关系角色（无匹配则取首条关系角色）；
  - `derived := services.DeriveRoles("", primaryRole, union)`；`all := services.FilterKnownRoleCodes(derived.All)`；
  - 写回：`updates := map[string]interface{}{}` + `setUserRolesMirror(updates, all)` + `tx.Model(&models.User{}).Where("id = ?", toUser.ID).Updates(updates)`；错误上抛（镜像写入失败视为本地同步失败，不得静默）；
  - 语义 = **按权威集合覆盖**（输入是「已知」集合，不是未知）：`merchant_staff` 出现即写入，`customer` 等非规范码被 `FilterKnownRoleCodes` 丢弃，空集合写 `[]`（清掉陈旧码）；
  - **不动** `reconcileUserCache`（保持 `REGISTRY_ROLE_NO_MIRROR` 的 no-mirror 口径），**不动** `resolveUserCache` 的优先级（#2747 负责派生主角色口径）。
- **B2.5 审计幂等（状态 CAS，不新增 DDL）**
  - 把 `account_merge.go:137-140` 的 `Updates({"status":"obsolete"})` 改为
    `Where("id = ? AND status <> ?", fromUser.ID, "obsolete").Update("status", "obsolete")`，取 `RowsAffected`；
  - `firstRun := RowsAffected == 1`；**仅** `firstRun` 调用 `writeAccountMergeAudit`（同一事务 → 「状态变更 + 审计」原子，
    事务回滚会连带撤销 CAS）；`!firstRun` 打印 `[AccountMerge] replay: ACCOUNT_MERGE already recorded (from=… to=…)`；
  - 迁移/重算**仍然执行**（可修复历史上「已 obsolete 但行未迁」的半途失败），只是不再写第二条审计；
  - 不建唯一索引、不删除存量重复审计行（预生产已有 2 条，删改审计行需 Owner 授权，且 CAS 已在 READ COMMITTED 下保证单写者）。
- **B2.6 审计 details 扩展**：`"staff_transfer": "migrated"|"skipped_no_iam_grant"`、`"staff_rows_skipped": <int>`、
  `"iam_authority_orgs": <int>`；既有键（`from_local`/`from_iam_sub`/`to_local`/`to_iam_sub`/`org_id`/`source`/`reconcile_source`/`invites_closed`/`confirm_sessions_closed`）保持不变。

**B3. 三个调用点接线（读取权威失败即显式失败，不猜）**

- `backend/handlers/wechat_bind.go:379`：`authority, aerr := services.NewIAMClient().GetUserRelations(result.ToUserID)`；
  `aerr != nil` → 归入既有 `localSyncErr` 分支（响应 `local_sync:false` + `warning` + 回调重试安全网）并 `log.Printf`；
- `backend/handlers/iam_callback.go:219`：同样读取；失败 → `500 / 50000`（IAM 重试）；
- `backend/handlers/user_staff.go:2613`：同样读取；失败 → 既有 `local_sync:false` + warning 路径。

**B4. 测试**

- 新增 `backend/handlers/account_merge_2794_test.go`（沿用 `testfixtures.SetupTestDB` + `SeedTenantFK`）：
  - `TestAccountMergeMirrorFollowsIAM_2794` 子用例：`grant_present` / `grant_absent` / `customer_only_relation`；
  - `TestAccountMergeSiteVariant_2794`：授权命中 / 未授权 / 站点行缺失三支；
  - `TestAccountMergeAuditIdempotent_2794`：顺序二次调用；
  - `TestAccountMergeAuditIdempotentConcurrent_2794`：两个 goroutine 各调一次（真实 PG，READ COMMITTED 竞争）；
  - 每条断言把机器可判定 token 打到 `t.Logf`（由 `scripts/verify-2794.sh` 抓取）。
- 新增 `backend/services/iam_user_relations_2794_test.go`：`httptest` fake IAM 覆盖 `functional_roles` 三种形态 + 顶层/嵌套位置 + 404/500。
- **既有夹具补参（断言一律不改）**：`account_merge_2567_test.go` 8 处、`bind_merge_2445_test.go` 2 处补授权实参；
  `bind_merge_2445_test.go` 的 fake IAM `/api/v1/users/` 响应补 `organizations[]`（该 fake 目前只返回 `user`）。

**B5. `scripts/verify-2647.sh` 写点登记（镜像写点入册，判定不放宽）**

- `REGISTRY`（**镜像写点表**，现 8 条）增一行 `backend/handlers/account_merge.go	map-assign	1`
  —— B2.4 的 `setUserRolesMirror(updates, all)` 被扫描器识别为镜像侧 `map-assign`（`scripts/verify-2647.sh:615-626`），
  是该表第 9 条；
- **`REGISTRY_ROLE` / `REGISTRY_ROLE_NO_MIRROR` 一律不动**：本单不新增 role 赋值写点（`users.role` 仍由
  `reconcileUserCache` 从成员关系派生，D4）；把镜像键登记进 role 表只会得到 `ROLE_SITES_STALE=1`；
- `expected['WRITE_SITES_ENUM']` 由魔法数字 `8` 改为**登记集合派生** `len(reg_roles)`（与同文件
  `ROLE_SITES_ENUM: len(reg_role_all)` 同一写法，`#2657 D2` 口径，`scripts/verify-2647.sh:1088`）；强度不变：
  仍由 `WRITE_SITES_UNREGISTERED=0`（检测 ⊆ 登记）+ `WRITE_SITES_STALE=0`（登记 ⊆ 检测）双向闭合承担，二者不得删除；
- `scripts/verify-2653.sh:91` 清洁树常量断言 `WRITE_SITES_ENUM=8` → `9`（**断言翻转**：该断言的输入（写点数量）+1，
  不是阈值放宽；同文件 `ROLE_SITES_ENUM=9` / `ROLE_SITE_SAME_SOURCE=8` 维持不变，#2653 历史 evidence 产物不重跑）。

**B6. 文档**

- `docs/spec/api/api.md`（核心）§`POST /api/wechat-bind/merge`：行为 2/3/4/6 补「同 org 冲突时 IAM 保留目标关系 → 本地**不迁移**该组织
  staff 行、`users.role` 不高于 IAM」「`users.roles` 镜像来源 = IAM `user_org_relations`（`DeriveRoles`）」「审计按状态 CAS 幂等，重放不写第二条」；
- `docs/topics/iam/iam-notes.md`（核心）`:213-221` 三态表补「同 org 冲突合并」一行，并把「角色沿用 C 的关系角色」标注为
  「IAM 按角色优先级取高（beaconiam#522）；未落地期间本地不迁移」；
- `docs/cases/organization.md` O-06（`:343-348`）：合并条款补同口径角色规则 + 跨仓链接。

**B7. `scripts/verify-2794.sh`（r1–r8 证据生成器）**

- 首行 provenance `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，末行 `# RESULT=PASS|FAIL`；
- 测试库 = 一次性 PostgreSQL `POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433`（`require_pg` 不可达 → `exit 2` 基础设施错误，禁止连 dev 库）；
- 重命令一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁，#2651）；`tmp/` 不作证据；
- `r7` 调 `scripts/verify-2647.sh _gate "$PWD" backend/handlers docs/evidence/2794/R7-role-write-sites.txt`（判定零复制，#2653/#2657 先例），
  `r6` 再把该文件的关键 token 抄进 `R6-regression-build.txt` 并断言 `ROLE_REGISTRY_GATE_EXIT=0`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 IAM 关系读取：`functional_roles` 三形态 + 位置兼容 + 失败不降级 | `backend/services/iam_client.go`、`backend/services/iam_user_relations_2794_test.go` | `IAMClient.GetUserRelations`（`GET /api/v1/users/:id`，`bash scripts/verify-2794.sh r1`） | fake IAM：①文本 `["merchant_staff"]` ②数组 ③空串 ④`{user:{organizations}}` ⑤404 ⑥500 | 后端（httptest fake IAM） | ①②解得 1 个功能角色；③得空集合且 `error=nil`；④同样解得关系；⑤返回 `ErrUserNotFound`；⑥返回 error（**不得**返回空集合冒充「无关系」） | R1 |
| R2 IAM 授权 → 迁移成员行并写 `users.roles` 镜像（merchant 直属员工变体） | `backend/handlers/account_merge.go`、`backend/handlers/account_merge_2794_test.go` | `migrateMergedAccountLocal`（`bash scripts/verify-2794.sh r2`） | X=tenant T 的 `merchant_staff`；IAM 合并后 Y 在 T 为 `STAFF` + `["merchant_staff"]` | 后端（一次性 PG） | `merchant_members` 行挂到 Y（共 1 行）；Y `role=merchant_staff`、`tenant_id/org_id=T`、`roles` 含 `merchant_staff`；X `status=obsolete`；审计 1 条且 `details.staff_transfer=migrated` | R2 |
| R3 IAM 未授权 → 不迁移、本地不高于 IAM（本单核心负例） | `backend/handlers/account_merge.go`、`backend/handlers/account_merge_2794_test.go` | `migrateMergedAccountLocal`（`bash scripts/verify-2794.sh r3`） | X=tenant T 的 `merchant_staff`；IAM 合并后 Y 在 T 仍为 `member` + `[]` | 后端 | `merchant_members` 行仍在 X（Y 0 行）；Y `role=USER`、`roles=[]`、`tenant_id/org_id=nil UUID`；审计 1 条且 `staff_transfer=skipped_no_iam_grant`、`staff_rows_skipped=1`（token `Y_MERCHANT_ROWS_ZERO=1`、`X_MERCHANT_ROWS_KEPT=1`） | R3 |
| R4 网点员工变体：按 `sites.org_id` 判定（含站点行缺失 fail-closed） | `backend/handlers/account_merge.go`、`backend/handlers/account_merge_2794_test.go` | `migrateMergedAccountLocal`（`bash scripts/verify-2794.sh r4`） | `site_members` 行 + IAM 关系在 `sites.org_id`：①`STAFF`+`["site_member","repair_technician"]` ②`member`+`[]` ③站点行不存在 | 后端 | ①迁移 1 行、Y `role=site_member`（`roles[0]`）、镜像含 `repair_technician`；②不迁移；③不迁移（未授权，不 panic、不猜测） | R4 |
| R5 `ACCOUNT_MERGE` 幂等：顺序重放 + 双入口并发 | `backend/handlers/account_merge.go`、`backend/handlers/account_merge_2794_test.go` | `migrateMergedAccountLocal`（`bash scripts/verify-2794.sh r5`） | ①同一对 X→Y 顺序调用 2 次 ②两个 goroutine 并发各调 1 次（`wechat-bind/merge` 同步路径 + IAM 回调路径等效竞争） | 后端（一次性 PG） | 两种情形 `audit_logs` 中 `action=ACCOUNT_MERGE` 均恰 1 条；成员行恰 1 行；两次调用都返回 `nil`（重放不报错） | R5 |
| R6 既有回归 + 编译（夹具补授权实参，断言不改） | `backend/handlers/account_merge.go`、`backend/handlers/account_merge_2567_test.go`、`backend/handlers/bind_merge_2445_test.go` | `bash scripts/verify-2794.sh r6`（内部 `go build ./...`、`go vet ./handlers`、`go test ./... -run '^$'`、定向回归） | 既有 9 个合并/可见性用例（正则 `TestAccountMerge(ReconcilesCache|SiteMemberReconcile|WritesAudit|AuditAttribution|ClosesLocalTodo)_2567\|TestMigrateMergedAccountLocal_2445\|TestBindMergeFlow_2445\|TestListStaffHidesObsolete_2567\|TestPersonnelMerchantViewHidesObsolete_2567`） | 后端 | `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES=9`、`GOFMT_CLEAN=1`、`ROLE_REGISTRY_GATE_EXIT=0` | R6 |
| R7 `users.roles` 镜像写点登记（镜像侧入册，role 侧不动） | `scripts/verify-2647.sh`、`scripts/verify-2653.sh` | `scripts/verify-2647.sh _gate "$PWD" backend/handlers`（`bash scripts/verify-2794.sh r7`） | 扫描 `account_merge.go` 的 `setUserRolesMirror` 写点 | 后端（静态扫描） | `WRITE_SITES_ENUM=9`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`NO_MIRROR_REGISTRY_CONFLICT=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`UNRESOLVED_TARGET=0` | R7 |
| R8 文档口径（api.md / iam-notes.md / organization.md） | `docs/spec/api/api.md`、`docs/topics/iam/iam-notes.md`、`docs/cases/organization.md` | `bash scripts/verify-2794.sh r8` | 修后文本 | 文档 | 六个 token 全为 1：IAM 权威判定、审计幂等、同 org 冲突规则、本地不得高于 IAM、`users.roles` 来源、跨仓回链 | R8 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | fake IAM `GET /api/v1/users/{id}`：①`functional_roles: "[\"merchant_staff\"]"` ②`["merchant_staff"]` ③`""` ④顶层改嵌套 `user.organizations` ⑤404 ⑥500 | `services.NewIAMClient().GetUserRelations`（CLIENT 令牌，同生产调用） | `docs/evidence/2794/R1-iam-relations-parse.txt` |
| R2 | `SeedTenantFK(T)` + 本地 X(`merchant_staff`, `merchant_members[T]`) / Y(`USER`, nil) + authority `[{T, STAFF, [merchant_staff]}]` | `migrateMergedAccountLocal(db, X.iam_sub, Y.iam_sub, authority)`（`POST /wechat-bind/merge` 与 `user.account_merged` 的共同实现） | `docs/evidence/2794/R2-grant-migrate.txt` |
| R3 | 同 R2，但 authority = `[{T, member, []}]`（= 预生产 2026-12-02 的真实 IAM 状态） | 同上 | `docs/evidence/2794/R3-no-grant-skip.txt` |
| R4 | `SeedTenantFK(T)` + `sites(S, org=O)` + X 的 `site_members[S]`；authority 三支：`[{O, STAFF, [site_member,repair_technician]}]` / `[{O, member, []}]` / `[]` 且 `sites` 无该行 | 同上 | `docs/evidence/2794/R4-site-variant.txt` |
| R5 | R2 fixture + 真实 PG；①顺序 2 次 ②`sync.WaitGroup` 两 goroutine 同时调用 | 同上（两入口共享同一事务实现） | `docs/evidence/2794/R5-audit-idempotency.txt` |
| R6 | `git archive <FIX_SHA> backend` 干净树 + 一次性 PG 模板库 + 既有 9 用例（仅补授权实参） | `cd backend && go build ./...` / `go vet ./handlers` / `go test ./... -run '^$'` / 定向回归 | `docs/evidence/2794/R6-regression-build.txt` |
| R7 | 修后工作树（`REGISTRY` 新增 `account_merge.go` 行 + `expected['WRITE_SITES_ENUM']` 由登记集合派生） | `scripts/verify-2647.sh _gate`（静态扫描，唯一判定源） | `docs/evidence/2794/R7-role-write-sites.txt` |
| R8 | 修后三份文档 | `bash scripts/verify-2794.sh r8`（文本断言） | `docs/evidence/2794/R8-docs.txt` |

### Assertions

- R1：`GO_TEST_EXIT=0`、`REL_PARSE_TEXT=1`、`REL_PARSE_ARRAY=1`、`REL_PARSE_EMPTY_OK=1`、`REL_PARSE_NESTED=1`、`REL_404_IS_NOT_FOUND=1`、`REL_500_ERROR=1`、`REL_EMPTY_ON_ERROR=0`。
- R2：`GO_TEST_EXIT=0`、`MIGRATED_ROWS=1`、`Y_MERCHANT_ROWS=1`、`Y_ROLE=merchant_staff`、`Y_ROLES_HAS_MERCHANT_STAFF=1`、`Y_TENANT_MATCH=1`、`X_STATUS=obsolete`、`AUDIT_ROWS=1`、`AUDIT_STAFF_TRANSFER=migrated`。
- R3：`GO_TEST_EXIT=0`、`Y_MERCHANT_ROWS_ZERO=1`、`X_MERCHANT_ROWS_KEPT=1`、`Y_ROLE=USER`、`Y_ROLES_EMPTY=1`、`Y_TENANT_ZERO=1`、`AUDIT_ROWS=1`、`AUDIT_STAFF_TRANSFER=skipped_no_iam_grant`、`AUDIT_STAFF_ROWS_SKIPPED=1`。
- R4：`GO_TEST_EXIT=0`、`GRANTED_MIGRATED=1`、`GRANTED_Y_ROLE=site_member`、`GRANTED_ROLES_HAS_REPAIR_TECH=1`、`UNGRANTED_MIGRATED=0`、`UNGRANTED_Y_SITE_ROWS=0`、`MISSING_SITE_MIGRATED=0`。
- R5：`GO_TEST_EXIT=0`、`SEQ_AUDIT_ROWS=1`、`SEQ_MEMBERSHIP_ROWS=1`、`CONC_AUDIT_ROWS=1`、`CONC_MEMBERSHIP_ROWS=1`、`CONC_CALLS_OK=2`、`REPLAY_NO_ERROR=1`。
- R6：`BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES=9`、`GOFMT_CLEAN=1`、`ROLE_REGISTRY_GATE_EXIT=0`。
- R7：`GATE_EXIT=0`、`WRITE_SITES_ENUM=9`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`NO_MIRROR_REGISTRY_CONFLICT=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`UNRESOLVED_TARGET=0`。
- R8：`DOCS_EXIT=0`、`API_MERGE_IAM_AUTHORITY=1`、`API_AUDIT_IDEMPOTENT=1`、`API_ROLES_MIRROR_SOURCE=1`、`IAM_NOTES_CONFLICT_RULE=1`、`ORG_MERGE_ROLE_RULE=1`、`NO_LOCAL_ABOVE_IAM=1`、`CROSS_REPO_REF=1`。
- 负例（必须判红，不得恒真）：
  - 去掉 B2.3 的授权门闩（改回无条件迁移）→ R3 的 `Y_MERCHANT_ROWS_ZERO` 变 0、`AUDIT_STAFF_TRANSFER` 变 `migrated` → 判红；
  - 去掉 B2.4 的 `setUserRolesMirror` → R2 `Y_ROLES_HAS_MERCHANT_STAFF` 变 0 → 判红；
  - 去掉 B2.5 的 CAS（改回无条件 `Updates` + 无条件审计）→ R5 `CONC_AUDIT_ROWS` / `SEQ_AUDIT_ROWS` 变 2 → 判红；
  - B2.2 用 `role != ""` 代替白名单（把 `member` 也算授权）→ R3 变红；
  - `GetUserRelations` 把非 200 降级为空集合 → R1 `REL_EMPTY_ON_ERROR` 变 1 → 判红；
  - 不登记 `REGISTRY`（新镜像写点不入册）→ R7 `WRITE_SITES_UNREGISTERED` ≥ 1 → 判红；把该镜像写点误登记进
    `REGISTRY_ROLE` → R7 `ROLE_SITES_STALE` ≥ 1 → 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2794.sh r1` | `docs/evidence/2794/R1-iam-relations-parse.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`REL_PARSE_TEXT=1`、`REL_PARSE_ARRAY=1`、`REL_PARSE_EMPTY_OK=1`、`REL_PARSE_NESTED=1`、`REL_404_IS_NOT_FOUND=1`、`REL_500_ERROR=1`、`REL_EMPTY_ON_ERROR=0` | PASS（8 个 token 全为期望值） | 空串被当成解析错误、数组形态不识别、非 200 降级为空集合 → FAIL | dev |
| R2 | `bash scripts/verify-2794.sh r2` | `docs/evidence/2794/R2-grant-migrate.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`MIGRATED_ROWS=1`、`Y_MERCHANT_ROWS=1`、`Y_ROLE=merchant_staff`、`Y_ROLES_HAS_MERCHANT_STAFF=1`、`Y_TENANT_MATCH=1`、`X_STATUS=obsolete`、`AUDIT_ROWS=1`、`AUDIT_STAFF_TRANSFER=migrated` | PASS（9 个 token 全为期望值） | 授权存在却不迁移、`users.roles` 缺 `merchant_staff`、审计缺失或 2 条 → FAIL | dev |
| R3 | `bash scripts/verify-2794.sh r3` | `docs/evidence/2794/R3-no-grant-skip.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`Y_MERCHANT_ROWS_ZERO=1`、`X_MERCHANT_ROWS_KEPT=1`、`Y_ROLE=USER`、`Y_ROLES_EMPTY=1`、`Y_TENANT_ZERO=1`、`AUDIT_ROWS=1`、`AUDIT_STAFF_TRANSFER=skipped_no_iam_grant`、`AUDIT_STAFF_ROWS_SKIPPED=1` | PASS（9 个 token 全为期望值） | 未授权仍迁移（本地高于 IAM）、`member` 被判成授权、审计写 2 条 → FAIL | dev |
| R4 | `bash scripts/verify-2794.sh r4` | `docs/evidence/2794/R4-site-variant.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`GRANTED_MIGRATED=1`、`GRANTED_Y_ROLE=site_member`、`GRANTED_ROLES_HAS_REPAIR_TECH=1`、`UNGRANTED_MIGRATED=0`、`UNGRANTED_Y_SITE_ROWS=0`、`MISSING_SITE_MIGRATED=0` | PASS（7 个 token 全为期望值） | 站点变体漏门闩、站点行缺失时 panic 或误迁移 → FAIL | dev |
| R5 | `bash scripts/verify-2794.sh r5` | `docs/evidence/2794/R5-audit-idempotency.txt` | 首行 provenance + exit 0；含 `GO_TEST_EXIT=0`、`SEQ_AUDIT_ROWS=1`、`SEQ_MEMBERSHIP_ROWS=1`、`CONC_AUDIT_ROWS=1`、`CONC_MEMBERSHIP_ROWS=1`、`CONC_CALLS_OK=2`、`REPLAY_NO_ERROR=1` | PASS（7 个 token 全为期望值） | 重放/并发写 2 条审计、并发产生 2 行成员、重放返回 error → FAIL | dev |
| R6 | `bash scripts/verify-2794.sh r6` | `docs/evidence/2794/R6-regression-build.txt` | 首行 provenance + exit 0；含 `BUILD_EXIT=0`、`VET_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES=9`、`GOFMT_CLEAN=1`、`ROLE_REGISTRY_GATE_EXIT=0` | PASS（7 个 token 全为期望值） | 编译失败、既有用例被改断言才通过（`REGRESSION_CASES≠9`）、扫描门禁红 → FAIL | dev |
| R7 | `bash scripts/verify-2794.sh r7` | `docs/evidence/2794/R7-role-write-sites.txt` | exit 0；含 `WRITE_SITES_ENUM=9`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`ROLE_SITES_ENUM=9`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`NO_MIRROR_REGISTRY_CONFLICT=0`、`NO_MIRROR_REGISTRY_NO_REASON=0`、`UNRESOLVED_TARGET=0` | PASS（10 个扫描 token 全为期望值） | 新镜像写点未入 `REGISTRY`（`WRITE_SITES_UNREGISTERED≥1`）、误入 `REGISTRY_ROLE`（`ROLE_SITES_STALE≥1`）、登记腐烂、与 no-mirror 冲突 → FAIL | dev |
| R8 | `bash scripts/verify-2794.sh r8` | `docs/evidence/2794/R8-docs.txt` | 首行 provenance + exit 0；含 `DOCS_EXIT=0`、`API_MERGE_IAM_AUTHORITY=1`、`API_AUDIT_IDEMPOTENT=1`、`API_ROLES_MIRROR_SOURCE=1`、`IAM_NOTES_CONFLICT_RULE=1`、`ORG_MERGE_ROLE_RULE=1`、`NO_LOCAL_ABOVE_IAM=1`、`CROSS_REPO_REF=1` | PASS（8 个 token 全为期望值） | 文档仍宣称「无条件转入」、未写本地不高于 IAM、未回链跨仓单 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2794.sh`（`r1`–`r8`；首行 provenance、`FIX_REF` 可覆盖锚点、重命令经 `heavy-run.sh`、
  测试库一次性 PG `127.0.0.1:15433`、`tmp/` 不作证据、`r7` 复用 `verify-2647.sh _gate` 判定而非复制扫描逻辑）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，其后 `GENERATED_AT_HEAD=<HEAD sha>` 与 `FIX_REF=<fix sha>`。
- 逐条清单（全部位于 `docs/evidence/2794/`）：
  - `docs/evidence/2794/R1-iam-relations-parse.txt`
  - `docs/evidence/2794/R2-grant-migrate.txt`
  - `docs/evidence/2794/R3-no-grant-skip.txt`
  - `docs/evidence/2794/R4-site-variant.txt`
  - `docs/evidence/2794/R5-audit-idempotency.txt`
  - `docs/evidence/2794/R6-regression-build.txt`
  - `docs/evidence/2794/R7-role-write-sites.txt`
  - `docs/evidence/2794/R8-docs.txt`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | httptest fake IAM + 真实 `IAMClient` 解析路径（生产入口同函数） |
| R2 | runtime | 一次性 PG + `migrateMergedAccountLocal`（两生产入口的共同实现） |
| R3 | runtime | 同上（未授权分支 = 预生产真实状态） |
| R4 | runtime | 同上（网点变体 + 站点行缺失） |
| R5 | runtime | 同上（顺序重放 + 并发双入口） |
| R6 | build | `go build ./...` + `go vet ./handlers` + 编译冒烟 + 既有 9 用例 + 扫描门禁 |
| R7 | static | `scripts/verify-2647.sh _gate` 静态扫描（唯一判定源） |
| R8 | doc | 三份文档的文本断言 |

### Input Truth & Tool Preflight

- **Source of truth**
  - 组织/角色权威 = IAM `user_org_relations`（`GET /api/v1/users/:id` 的 `organizations[]`：`role` + `functional_roles`）；
  - 本地派生唯一实现 = `backend/services/role_derive.go` 的 `DeriveRoles` / `FilterKnownRoleCodes`（禁止在 handler 内联角色字面量，`#2626 R2` 静态扫描）；
  - 缓存三元组唯一实现 = `backend/handlers/user_cache.go` 的 `reconcileUserCache`（`#2567 D2`）；
  - `users.roles` 写形状唯一实现 = `backend/handlers/user_roles_jsonb.go` 的 `setUserRolesMirror`（`#2647 R7`）。
- **实施前差异核对（先跑，结果写进 Work Summary）**
  - `grep -n "migrateMergedAccountLocal" backend/handlers/*.go` → 3 处生产调用（`wechat_bind.go:379`、`iam_callback.go:219`、`user_staff.go:2613`）+ 10 处测试调用；
  - `grep -n "Organizations" backend/services/iam_client.go` → 现有解析只有 `GetUserOrgIDs` 的 `orgItem{ID,IsActive}`，无 `functional_roles`；
  - `grep -n "setUserRolesMirror" backend/handlers/account_merge.go` → 实施前应为空（实施后恰 1 处）；
  - `bash scripts/verify-2647.sh _gate "$PWD" backend/handlers` → 修前实测 `WRITE_SITES_ENUM=8` / `WRITE_SITES_STALE=0` /
    `ROLE_SITES_ENUM=9` / `ROLE_SITE_SAME_SOURCE=8`（Rev.2 基线，见上方 Rev.2 段），修后应仅 `WRITE_SITES_ENUM` 变 9；
  - `git diff --stat <fix>` 只应出现 `backend/services/iam_client.go`、`backend/handlers/account_merge.go`、`wechat_bind.go`、`iam_callback.go`、
    `user_staff.go`、2 个新测试文件、2 个既有测试文件（补参）、`scripts/verify-2647.sh`（1 行登记 + 1 行期望派生）、
    `scripts/verify-2653.sh`（1 行断言翻转）、`scripts/verify-2794.sh`、3 份文档、`docs/evidence/2794/*`。
- **损坏输入拒绝规则**
  - IAM 详情 5xx / JSON 解析失败 → `migrateMergedAccountLocal` 的调用方返回错误（回调 500 重试 / 同步路径 `local_sync:false`），**不得**用空集合继续；
  - `authority` 为空切片 → 视为「IAM 无活跃关系」→ 不迁移任何 staff 行（fail-closed）；
  - `sites` 行缺失 / `sites.org_id` 为空 / nil UUID → 未授权，不迁移；
  - `merchant_members.tenant_id` 为 nil UUID → 未授权（不猜测目标组织）。
- **工具盲区（必须由 Work Summary 记录）**
  - 一次性 PG + injected authority 不能证明预生产真实 IAM 数据分布（哪些用户在哪些组织上是 `member`）→ 预生产只读复验属部署侧（D9）；
  - 并发用例只能覆盖 READ COMMITTED 下的 CAS 竞争，不能证明跨进程时钟/网络重试的全部时序；
  - `analyze` 阶段只读代码与文档，不读预生产 DB、不跑 `go build/test`（轻节点口径，#123）。

### Decision Lock

| ID | 项 | 裁定 | 状态 |
|---|---|---|---|
| D1 | 「同 org 冲突合并」的产品语义 | **承接 C 的关系（角色优先级取高 + `functional_roles` 并集）**，不是保留 Y 的低角色。依据：`docs/topics/iam/iam-notes.md:218`、`docs/cases/organization.md:343-345`（Owner+Ken 2026-11-26 裁定）、合并确认页文案 | 已锁定（IAM 侧实现由 HiJohns/beaconiam#522 交付） |
| D2 | tuneloop 是否在应用层「补偿」IAM 角色（调 `UpdateUserRoleInOrg` 等） | **不做**。根因在 IAM 合并去重分支，应用层补偿会让策略存在两份且其它消费方仍拿不到角色（`AGENTS.md`《根因下沉预判》） | 本计划锁定 |
| D3 | 本地 staff 行迁移判据 | **单一谓词** `iamGrantsOrgStaff(authority, orgID)`（关系角色 ∈ {OWNER,ADMIN,STAFF} 或含规范功能角色码）；禁止在各 helper 各写一份 | 本计划锁定 |
| D4 | `users.roles` 镜像来源 | 合并路径按 IAM 权威集合**覆盖**（`DeriveRoles` + `FilterKnownRoleCodes`）；`reconcileUserCache` 仍不写镜像（`#2647` no-mirror 登记保持） | 本计划锁定 |
| D5 | 审计幂等实现 | **状态 CAS**（`status <> 'obsolete'`）+ 同事务写审计；不建唯一索引、不删存量重复行（删改审计需 Owner 授权） | 本计划锁定 |
| D6 | 既有用例处理 | 只补授权夹具实参 / fake IAM 响应字段，**断言一行不改**；确需新断言一律进 `*_2794_test.go` | 本计划锁定 |
| D7 | `resolveUserCache` 主角色优先级（merchant 优先导致的降级问题） | **不在本单**：由 #2747 负责派生主角色口径 | 本计划锁定 |
| D8 | 证据一律由 `scripts/verify-2794.sh` 生成，重命令经 `heavy-run.sh`，`tmp/` 不作证据 | 测试库 = 一次性 PG `127.0.0.1:15433`，不可达 → `exit 2` 基础设施错误 | 本计划锁定 |
| D9 | 预生产只读复验（Y 的 IAM 关系升级后本地一致）属部署侧 | 收口时以 `[Ops-Followup of #2794]`（`waitForConfirm`，无 `status:*`）立项，**不作为合同行** | Architect / ops |
| D10 | 存量已合并账户（预生产 Y）的本地 staff 行 | 不写预生产 DB（红线）；beaconiam#522 部署后由重放 `migrateMergedAccountLocal`（幂等、不重复写审计）或运维按需修复，归 D9 的 ops 复验 | Architect / ops |
| D11 | R7 登记面口径（Rev.2，按 Investigation Packet 选项 1） | 新 `users.roles` **镜像**写点登记 `REGISTRY`（镜像侧 8→9，`expected['WRITE_SITES_ENUM']` 改登记集合派生）；`REGISTRY_ROLE`/`REGISTRY_ROLE_NO_MIRROR` 不动 → `ROLE_SITE_SAME_SOURCE` 保持 8。**接受** R7 不再证明「本单新增一对 role+mirror 写点」——本单 `users.role` 列按 D4 不新增写点，属登记面校正而非判定放宽（`UNREGISTERED=0` + `STALE=0` 双向闭合保留） | 本计划锁定 |

### Out of Scope

- **beaconiam 侧代码**（`performWxMerge` 的 `dup > 0` 角色合并）——跨仓，另立 HiJohns/beaconiam#522；本仓 worktree 不跨仓（项目未登记 `~/projects.csv`）。
- `resolveUserCache` 派生主角色优先级（技师/网点管理员被 `merchant_members` 降级）——由 #2747 处理，本单不改。
- 预生产/生产**数据修复**（Y 的 IAM 关系、孤儿账户 `fe2c2249…` 清理、`audit_logs` 存量重复行）——红线：改 DB 需 Owner 授权；孤儿检测口径见 #2773。
- 前端文案（合并确认页「员工身份已转入」）：beaconiam#522 落地后文案即为真，本单不改前端。
- 全量 `go test ./...`：由批次 gate / pre-ready P5 baseline 差分承担，本单只做定向 + 编译冒烟。

## Dependencies

- 无

### 关联 Issue（跨仓，不构成硬依赖）

- 根因单：**HiJohns/beaconiam#522**「同 org 冲突合并只停用源关系、不升级角色」（`status:todo`，2026-12-02 建）。本单的
  「未授权不迁移」分支在 #522 落地前后都正确：落地后 authority 变为 `STAFF`+`["merchant_staff"]`，同一份代码自动迁移并写镜像。
- 同族参考：HiJohns/beaconiam#518（用户列表未填 `organizations[].functional_roles`）——本单**不依赖**它，改读详情端点。
- 关联：#2747（派生主角色口径）、#2773（IAM 孤儿账号检测）、#2567（合并语义裁定）、#2445（合并实现起点）。

### Workload

- Size: M
- Basis: 3 个实现文件（`iam_client.go` 新增读取 / `account_merge.go` 门闩+镜像+CAS / 3 个调用点接线）+ 2 个新测试文件（约 7 个子用例）+ 2 个既有测试文件补参 + 2 个扫描脚本登记/派生（`verify-2647.sh` 2 行、`verify-2653.sh` 1 行断言翻转）+ 1 个证据脚本（8 模式）+ 3 份文档 + 8 条证据行；无 migration、无新增外部依赖
- Confidence: high

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 信任单侧权威 | 本地按成员行派生角色，不读 IAM 最终关系 → 本地高于 IAM（Issue 实测 `merchant_staff` vs `member`） | B2.1 强制传入 IAM 权威；B2.3 逐组织门闩；R3 负例钉死「未授权不迁移」 |
| 只在症状层修 | 只把 `users.role` 改小、仍迁移 staff 行 → 人员管理显示员工、IAM 拒绝，分叉换位置 | D3 单一谓词同时约束三张 staff 表；R3/R4 同时断言行数与列值 |
| 判据复制粘贴 | 若在 merchant/site/technician 三处各写一份授权判断，迟早分叉 | B2.2 唯一谓词 `iamGrantsOrgStaff`，三处只传 `orgID` |
| 静默吞错 | IAM 读取失败若降级成「无关系」，会把有授权的合并误判成未授权（数据丢一半） | B1 失败返回 error、B3 两入口显式上抛；R1 `REL_EMPTY_ON_ERROR=0` |
| 双入口/重放 | 合并被「同步调用 + 回调」两条路径执行，审计无条件插入 → 预生产实测 2 条 | B2.5 状态 CAS 单写者；R5 顺序 + 并发双用例 |
| 为过闸改测试 | 让既有 2445/2567 用例迁就新实现是最常见的假绿 | D6 只补夹具实参，断言不改；R6 固定 9 个既有用例计数 |
| 镜像第二来源 | 在缓存重算点补写 `users.roles` 会让镜像出现两个来源并可能降级多角色（`#2647 R9`） | D4：镜像只在合并路径按 IAM 权威写一次，`reconcileUserCache` 保持 no-mirror |
| 新写点未登记 | 新增 `users.roles` 镜像写点不进登记册 → 扫描门禁静默放行或腐烂 | B5 登记 `REGISTRY` 一行（镜像侧 8→9）+ R7 断言 `WRITE_SITES_UNREGISTERED=0` / `WRITE_SITES_STALE=0` |
| 文档领先/落后实现 | 三份文档已按「角色随关系迁移」写成事实，实现却没做；本单又把「冲突」写实 | B6 同步三处口径，R8 六个 token 断言 |
| 上层 workaround | 在 tuneloop 调 IAM 写接口「补偿」能让本单自测变绿，但根因留在共享引擎 | D1/D2：根因单独立（beaconiam#522），本单只做「镜像不高于 IAM」 |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `backend/handlers/account_merge.go:54`（签名） | `migrateMergedAccountLocal(db, from, to)`（无权威输入，无条件迁移） | `migrateMergedAccountLocal(db, from, to, authority)`（I/O 闸门） | 语义变为「本地跟随 IAM」；空切片 = 未授权 |
| `backend/handlers/account_merge_2567_test.go:88,110,164,217,280,334,411,466` | 直接调用两参版本 | 补授权 fixture 实参（`[{org, "STAFF", [对应角色码]}]` 或空切片） | 输入变了，断言不变 |
| `backend/handlers/bind_merge_2445_test.go:83,110` | 同上 | 同上（授予 tenant 组织 `STAFF`） | 同上 |
| `backend/handlers/bind_merge_2445_test.go:154-161`（fake IAM `/api/v1/users/`） | 只返回 `{user:{…}}`（无 organizations） | 增加 `organizations:[{id: <org>, role: "STAFF", functional_roles: "[\"site_admin\"]"}]` | 生产端点本就返回该字段；缺它等于 IAM 未授权 |
| `account_merge.go:137-144`（状态更新） | 无条件把 X 置 `obsolete` 并总是写审计 | CAS（`status <> 'obsolete'`）+ 仅 CAS 成功才写审计 | 审计幂等；重放仍执行迁移 |
| `scripts/verify-2647.sh:70-79`（`REGISTRY` 镜像写点表） | 8 个 `users.roles` **镜像**写点 | 9 个（新增 `backend/handlers/account_merge.go map-assign 1`） | 新镜像写点入册；`REGISTRY_ROLE` / `REGISTRY_ROLE_NO_MIRROR` 不动 |
| `scripts/verify-2647.sh:1088`（`expected['WRITE_SITES_ENUM']`） | 常量 `8` | `len(reg_roles)`（登记集合派生） | `#2657 D2` 口径：期望值由登记集合派生，强度由 `WRITE_SITES_UNREGISTERED`/`STALE` 双向闭合 |
| `scripts/verify-2653.sh:91`（清洁树常量断言） | `WRITE_SITES_ENUM=8` | `WRITE_SITES_ENUM=9` | 写点 +1 的必然翻转；同文件 `ROLE_SITES_ENUM=9` / `ROLE_SITE_SAME_SOURCE=8` 不变 |

**保持不变的断言**（明确不改）：`A_ROLE=merchant_staff`、`A_SITE_ROLE=site_admin`、`MEMBERSHIP_ROWS=1`、
`IDEMPOTENT_*`、`C_*`（X 回落顾客态）、`audit details` 既有九键、`TestBindMergeFlow_2445` 的三段流程断言。

### Files（变更文件清单）

- `backend/services/iam_client.go`
- `backend/services/iam_user_relations_2794_test.go`
- `backend/handlers/account_merge.go`
- `backend/handlers/account_merge_2794_test.go`
- `backend/handlers/account_merge_2567_test.go`
- `backend/handlers/bind_merge_2445_test.go`
- `backend/handlers/wechat_bind.go`
- `backend/handlers/iam_callback.go`
- `backend/handlers/user_staff.go`
- `scripts/verify-2647.sh`
- `scripts/verify-2653.sh`
- `scripts/verify-2794.sh`
- `docs/spec/api/api.md`
- `docs/topics/iam/iam-notes.md`
- `docs/cases/organization.md`
- `docs/evidence/2794/plan.md`
- `docs/evidence/2794/R1-iam-relations-parse.txt`
- `docs/evidence/2794/R2-grant-migrate.txt`
- `docs/evidence/2794/R3-no-grant-skip.txt`
- `docs/evidence/2794/R4-site-variant.txt`
- `docs/evidence/2794/R5-audit-idempotency.txt`
- `docs/evidence/2794/R6-regression-build.txt`
- `docs/evidence/2794/R7-role-write-sites.txt`
- `docs/evidence/2794/R8-docs.txt`
- `docs/evidence/2794/evidence.json`
- `docs/evidence/2794/pre-ready-2794.json`

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（核心，§`POST /api/wechat-bind/merge` 行为 2/3/4/6） | 行为 2 写「组织关系（含职能角色）迁移到 Y」；行为 3 写「同步本地员工表」无条件迁移；行为 6 未提审计幂等 | 行为 2 补「同 org 冲突时 IAM 保留目标关系 → 本地不迁移该组织 staff 行、`users.role` 不高于 IAM」；行为 3 补逐组织授权判据；行为 4 补 `users.roles` 镜像来源 = IAM `user_org_relations`（`DeriveRoles`/`FilterKnownRoleCodes`）；行为 6 补「审计按状态 CAS 幂等，重放不写第二条」 | 实现契约变化（新增权威输入与幂等语义），核心 API 文档必须先于代码同步 |
| `docs/topics/iam/iam-notes.md`（核心，合并三态表 `:213-221`） | 「合并后（IAM 权威）… 承接 C 的组织 relation（角色沿用 C 的关系角色）」——与同 org 冲突分支的实际行为相反 | 三态表补「同 org 冲突」一行（IAM 按角色优先级取高，beaconiam#522）；「本地缓存」行补「IAM 未授权时本地不迁移 staff 行」 | 文档已是既成事实口径，必须显式标注未落地部分与本地镜像规则 |

Model: DeepSeek V4.1 Flash 1017



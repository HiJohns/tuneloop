## Accepted Plan — #2767 IAM 用户同步把商户用户改写进平台组织：租户/组织改为「按最深关系派生」+ 跨租户只读跳过

### 0. 结论与范围

**根因（已逐行核对 `backend/handlers/iam_proxy.go:875-1075`）**

| 缺陷 | 代码 | 后果 |
|------|------|------|
| ① `tenant_id` 取**调用者**的 tenant | `if existingUser.TenantID != tenantID { updates["tenant_id"] = tenantID }`（`:1037-1039`） | 平台管理员（`tid=oid=平台组织`）一按同步，所有被匹配到的商户用户 `tenant_id` 变成平台组织 |
| ② 作用域闭包只含**直接子组织** | `validOrgIDs := {userOrgID}` + `org.ParentID == userOrgID`（`:910-923`） | 平台组织的直接子组织是商户组织；**网点级**用户（site org 是孙子层）匹配不到，落入「回退到 caller 自身 org」分支（`:951-958`）→ `org_id` 被写成平台组织 |
| ③ 匹配顺序是「数组里第一个命中」而非「最深命中」 | `:936-958` 两段 `for` | 同一用户的多个 active 关系（网点 + 商户 + 平台）里可能选中父级 org，归属被粗化 |
| ④ 组织级别用 `validOrgIDs[matchedOrgID]` 派生角色 | `:967-975` | 若 `matchedOrgID` 为 caller 自身 org，仍会被当成用户归属参与派生 |

**本单做法（一条口径 + 两条护栏）**

1. **口径**：`users.tenant_id` / `org_id` 一律 **由用户自身最深（最具体）的在范围内 IAM 关系派生**，**永不**取自调用者；
2. **护栏 A**：作用域闭包 = 调用者 org 的**全部后代**（BFS），匹配取**最深** active 关系（同深度按 org id 排序保证确定性）；
3. **护栏 B**：派生租户 ≠ 调用者租户 → 整行跳过（`result: "skipped_out_of_tenant"`），**不写任何列**（含 name/phone/role/status），并把原因带在 `details` 里 —— 平台身份同步不再改动商户用户。

**明确不做**：不改 IAM（beaconiam）接口、不改 `users` 表结构/迁移、不改手机号「IAM 覆盖本地」的既有语义（同租户内仍 IAM wins）、不做历史脏数据修复（本次已被快照还原，如需另立 ops）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 端点 | `POST /api/iam/users/sync`（`backend/main.go:312`，`RequireSysPerm(SysPermUserCreate)`）→ `IAMProxyHandler.SyncUsers` |
| 调用者角色 | 平台管理员（`tid=oid=平台组织`）与商户管理员（`tid=商户 org`）均可调用（sys_perm 位 17） |
| 关系来源 | `client.ListUsersWithToken(userToken)`（`include_orgs`）→ `user.Organizations[]`（含 `IsActive`/`Role`）；`ListOrganizationsWithToken` 提供 `ParentID`/`Type` |
| 现有派生 | `services.DeriveRoles(orgLevel, relationRole, existingRoles)`（#2626）；`ensureSiteMember(db, userID, matchedOrgID, matchedRole, tenantID)`（`:1104+`，第二个 tenant 参数需与派生租户一致） |
| 语义参照 | `users.tenant_id` 对商户用户 = 商户根 org（#2367）；`sites.org_id` 是网点组织、`sites.tenant_id` 是商户 org（#2508/#2449） |
| 实测污染 | 预生产 8 行 `tenant_id`/`org_id` → `3cfa99da`（平台组织），1 行 phone 被 IAM 覆盖；已按快照还原（`users` 67 行 md5 `6d5bd8b9…`、`site_members` 11 行 md5 `0bec5608…`）——本单只需修复「产生路径」+ 回归 |
| 既有测试 | `backend/handlers/` 下无 sync 端点测试（`grep -n "SyncUsers" backend/handlers/*_test.go` 0 命中）→ 本次新增 |
| 前端影响 | PC 只调 `api.post('/iam/users/sync')`，不渲染 `details[].result`（`grep` 0 命中）→ 新增 reason 字符串安全 |
| 损坏输入拒绝 | 夹具：IAM 组织列表为空 → 作用域闭包退化为 `{caller org}`（不得报 500）；`user.Organizations` 全非 active → 跳过（`skipped`） |
| 重命令 | `go build ./...` / `go test ./handlers` 经 `scripts/heavy-run.sh`（#2651） |

### 2. 语义变更：被翻转的既有行为 / 断言

| 位置 | 旧行为 | 新行为 | 理由 |
|------|--------|--------|------|
| `SyncUsers` 的 `tenant_id` 更新 | 写成调用者 `tenantID` | 写成**派生租户**（`tenantIDForOrg(matchedOrg)`）；派生租户 ≠ 调用者租户时整行跳过 | 平台身份同步不得跨租户改归属 |
| 作用域闭包 | caller org + 直接子组织 | caller org 的**全部后代**（BFS，含孙子层网点） | 网点级用户此前匹配失败 → 回退到平台 org |
| 关系匹配顺序 | 数组顺序（先子后父，取第一个命中） | **最深** active 关系（同深度按 org id 升序） | 归属应取最具体组织，不受 IAM 返回顺序影响 |
| `details[].result` | `added/updated/existing/skipped/skipped_inactive/error` | 新增 `skipped_out_of_tenant`（**只新增，不改既有字符串**） | 跨租户跳过需要可解释原因，且不破坏既有消费方 |
| `ensureSiteMember(..., tenantID)` | 传调用者 tenant | 传**派生租户** | site_members.tenant_id 必须与站点租户一致 |
| 新建 shadow user 的 `TenantID/OrgID` | `TenantID: tenantID`（调用者） | `TenantID: derivedTenant`、`OrgID: matchedOrgID` | 同口径；平台身份不会造出跨租户影子用户 |
| phone/email/name/role/status 更新 | IAM wins | **保持**（仅在派生租户 == 调用者租户时执行） | 同租户内 IAM 是权威，既有语义不变 |

**合计翻转：`tenant_id` 来源、闭包范围、匹配顺序、`ensureSiteMember` 入参、shadow 用户 `TenantID` 共 5 处行为**；HTTP/code 与响应结构不变（仅新增一个 reason 值）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`「`POST /api/iam/users/sync`」小节（约 §10 附近，`:785-790`） | 只写「同步 name/email/phone/role/org_id/status」 | 补充：① `users.tenant_id`/`org_id` 由**用户最深 active 关系**派生（`sites.org_id` → `sites.tenant_id`，否则取关系 org 本身），**不取调用者 tenant**；② 作用域 = 调用者 org 的全部后代；③ 派生租户 ≠ 调用者租户 → `result: "skipped_out_of_tenant"` 且整行不写；④ `details[].result` 取值集合（含新增值）；⑤ 同步不修改跨租户行（平台身份需以商户身份执行） | api.md 是核心文档，数据归属口径必须可被验收直接引用；本缺陷正是「口径只存在于实现里」的产物 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 `backend/handlers/iam_proxy.go`：作用域与派生

```go
type orgMeta struct{ parentID string; depth int; level string }

// buildOrgClosure 返回 callerOrg 及其全部后代的 id 集合与深度表（BFS）。
func buildOrgClosure(orgs []services.Organization, callerOrg string) (map[string]bool, map[string]orgMeta)

// deepestActiveOrg 在闭包内挑深度最大的 active 关系（同深度按 org id 升序，确定性）。
func deepestActiveOrg(rels []services.UserOrgRelation, inScope map[string]bool, meta map[string]orgMeta) (orgID, relationRole string, ok bool)

// tenantIDForOrg 由组织反推本地租户：sites.org_id → sites.tenant_id；否则 org 自身（商户根/平台组织）。
func tenantIDForOrg(db *gorm.DB, orgID string) string
```

- 主循环：先算 `matchedOrgID/matchedRole` 与 `derivedTenant := tenantIDForOrg(db, matchedOrgID)`；
  `if derivedTenant != tenantID { skipped++; details=[result:"skipped_out_of_tenant"]; continue }`（**在任何写入之前**）。
- 删除 `updates["tenant_id"] = tenantID` 分支；改为 `if existingUser.TenantID != derivedTenant { updates["tenant_id"] = derivedTenant }`。
- `ensureSiteMember(..., derivedTenant)`；新建 shadow user 用 `TenantID: derivedTenant`。
- 组织级别（`orgLevels[matchedOrgID]`）来自 `meta`（同一批次），派生角色逻辑不变。

### 3.2 新增回归测试 `backend/handlers/iam_sync_scope_2767_test.go`

夹具（fake IAM + `testfixtures.SetupTestDB`）：
- 组织树：`platformOrg`（平台，is_primary）→ `merchantA`（商户）→ `siteA1`（网点）；`merchantB`（另一商户，跨租户）。
- 本地 `users`：U1（商户 A、org=siteA1）、U2（商户 A、org=merchantA）、U3（平台自有员工、org=platformOrg）、U4（商户 B、org=merchantB）。
- IAM 关系：U1 = {siteA1 active, platformOrg active}；U2 = {merchantA active}；U3 = {platformOrg active}；U4 = {merchantB active}。

用例：
1. **平台身份同步**（caller = platformOrg）：U1/U2/U4 → `skipped_out_of_tenant`；U3 正常更新；**U1/U2/U4 的 `tenant_id`/`org_id` 全部不变**（行级指纹）。
2. **商户 A 身份同步**（caller = merchantA）：U1 的 `org_id` = `siteA1`（**最深命中**，不是 merchantA、不是 platformOrg）；`tenant_id` = `merchantA`（不变）；U2 的 `org_id` = `merchantA`；跨租户 U4 → `skipped_out_of_tenant`。
3. **新建 shadow user**（仅商户 A 身份）：IAM 侧新用户关系 = {siteA1} → 本地新建 `TenantID=merchantA`、`OrgID=siteA1`。
4. **静态口径断言**：`grep` 断言 `iam_proxy.go` 中不再出现 `updates["tenant_id"] = tenantID`（`CALLER_TENANT_WRITE=0`）。
5. 回归：同租户内 phone/name/role 仍按 IAM 更新（语义不变）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 平台身份同步：跨租户只读跳过、行不变 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_sync_scope_2767_test.go` | `bash scripts/verify-2767.sh r1` | caller=平台组织；U1/U2/U4 为商户用户 | 后端 | `PLAT_MERCHANT_SKIPPED=3`、`PLAT_REASON_OUT_OF_TENANT=3`、`PLAT_TENANT_UNCHANGED=1`、`PLAT_ORG_UNCHANGED=1`、`PLAT_OWN_UPDATED=1` | R1 |
| R2 商户身份同步：最深关系命中 + 租户不变 | 同上 | `bash scripts/verify-2767.sh r2` | caller=商户 A；U1 关系含网点/商户/平台三个 | 后端 | `MERCHANT_DEEPEST_ORG=siteA1`、`MERCHANT_TENANT_UNCHANGED=1`、`MERCHANT_SIBLING_SKIPPED=1`、`MERCHANT_ROLE_DERIVED=site_admin` | R2 |
| R3 新建 shadow 用户按派生租户/组织 | 同上 | `bash scripts/verify-2767.sh r3` | 商户 A 身份；IAM 新用户关系 {siteA1} | 后端 | `NEW_USER_TENANT=merchantA`、`NEW_USER_ORG=siteA1`、`NEW_SITE_MEMBER_TENANT=merchantA` | R3 |
| R4 静态口径：调用者 tenant 不再写入 | `backend/handlers/iam_proxy.go` | `bash scripts/verify-2767.sh r4` | 修后源码扫描 | 后端 | `CALLER_TENANT_WRITE=0`、`DERIVED_TENANT_WRITE=1`、`SCOPE_CLOSURE_BFS=1`、`DEEPEST_MATCH=1` | R4 |
| R5 编译 / gofmt / 编译冒烟 | `backend/handlers/iam_proxy.go`、`backend/handlers/iam_sync_scope_2767_test.go` | `bash scripts/verify-2767.sh r5` | 修后工作树（重命令经 `scripts/heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | R5 |
| R6 契约文档（派生 + 跳过原因 + 后代闭包） | `docs/spec/api/api.md` | `bash scripts/verify-2767.sh r6` | 修后文档 | 文档 | `API_TENANT_DERIVED=1`、`API_OUT_OF_TENANT_SKIP=1`、`API_SCOPE_DESCENDANTS=1`、`API_RESULT_REASONS=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 组织树 `platform→merchantA→siteA1`、`merchantB`；本地 U1(siteA1)/U2(merchantA)/U3(platform)/U4(merchantB)；fake IAM 关系如上 | `SyncUsers`（真实 gin handler + fake IAM） | `docs/evidence/2767/R1-platform-sync.txt` | 首行 provenance；5 项 token；U1/U2/U4 的 `tenant_id`/`org_id` 与 seed 逐字相等；`details[].result` 全为 `skipped_out_of_tenant` | 任一商户行 `tenant_id`/`org_id` 变化（旧缺陷复现）、跨租户行被写 name/phone、`skipped` 未计入 → FAIL |
| R2 | 同上；caller=merchantA | `SyncUsers` | `docs/evidence/2767/R2-merchant-sync.txt` | 4 项 token；U1 `org_id == siteA1`（最深）且 `tenant_id == merchantA`；U2 `org_id == merchantA`；U4 跳过 | U1 被写成 merchantA/platformOrg 或 tenant 变化、U4 被写 → FAIL |
| R3 | caller=merchantA；IAM 新用户 `iam_sub=new-1` 关系 {siteA1} | `SyncUsers` | `docs/evidence/2767/R3-shadow-user.txt` | 3 项 token；新行 `tenant_id=merchantA`、`org_id=siteA1`；`site_members.tenant_id=merchantA` 且 `site_id` 指向 siteA1 的站点 | 新行 tenant=平台组织、org=商户根、site_members 租户错位 → FAIL |
| R4 | 修后 `iam_proxy.go` | `bash scripts/verify-2767.sh r4`（源码口径扫描） | `docs/evidence/2767/R4-static.txt` | `CALLER_TENANT_WRITE=0`（无 `updates["tenant_id"] = tenantID`）、`DERIVED_TENANT_WRITE=1`、`SCOPE_CLOSURE_BFS=1`（存在 BFS 闭包实现）、`DEEPEST_MATCH=1` | 仍存在调用者 tenant 写入、闭包仍只取直接子组织、匹配仍取首个命中 → FAIL |
| R5 | 修后工作树 | `bash scripts/verify-2767.sh r5` | `docs/evidence/2767/R5-build.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败 / gofmt 差异 / 冒烟非 0 → FAIL |
| R6 | 修后 `docs/spec/api/api.md` sync 小节 | `bash scripts/verify-2767.sh r6` | `docs/evidence/2767/R6-docs.txt` | 4 个文档 token 为 1；小节内出现 `skipped_out_of_tenant` 与「最深」断言点 | 文档仍只写「同步 name/email/...」（无归属派生/跳过语义）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2767)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R1/R2/R3 段序 `result 统计` → 行级指纹断言 → token；R4 为单段 token。
- **row count**：R1 覆盖 4 行（3 跳过 + 1 更新）；R2 覆盖 4 行；R3 覆盖 1 新行 + 1 site_members 行。
- **ID set**：R1/R2 的 id 集合精确等于夹具 U1/U2/U3/U4。
- **language**：token 名全大写英文；`details[].result` 值为既有集合 + `skipped_out_of_tenant`。
- **derived values**：`*_TENANT_UNCHANGED` 由「改前指纹 vs 改后指纹」比较得出，不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 平台管理员同步把商户用户挪进平台组织 | `POST /iam/users/sync`（平台身份） | `tenant_id` 取调用者；闭包只含直接子组织；回退到 caller org | sync 端点**零测试** | 其它「同步/回填」任务 | handler 派生 + 跳过 | R1 行级指纹（修前变化） | R1 常驻 |
| 网点级用户归属被粗化成商户/平台 | 同上 | 闭包不含孙子层组织 + 首个命中 | 无 | `ensureSiteMember` 的 org 语义 | 闭包 + 最深匹配 | R2 `org_id=siteA1` | R2 |
| 跨租户行被顺手改 name/phone/role | 同上 | 未按租户前置拦截 | 无 | 所有 IAM wins 更新分支 | 跳过前置 | R1 `PLAT_*_UNCHANGED=1` | R1 |
| 平台身份「同步全部用户」的错觉 | 产品预期不清 | 文档只写字段、不写归属口径 | 无 | 文档 | Core Update | R6 | R6 |
| shadow 用户 tenant 写成调用者 | 首次同步 | 同 ① | 无 | 新用户创建路径 | 派生租户 | R3 | R3 |
| 多关系用户归属随 IAM 返回顺序漂移 | 关系数组顺序变化 | 取「第一个」而非「最深」 | 无 | 所有多组织用户 | 确定性最深匹配 | R4 `DEEPEST_MATCH=1` | R2/R4 |
| IAM 组织列表拉取失败时静默降级 | IAM 抖动 | 当前 `if err == nil` 静默跳过 | 无 | 同步端点 | 显式降级（闭包={caller}）并计数 | R4 `SCOPE_CLOSURE_BFS=1` | §3.1 |
| 历史脏数据（本次已还原） | 已发生 | 旧实现 | 无 | 预生产数据 | ops（不属本单） | 不适用 | Out of Scope |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 `tenant_id`/`org_id` 一律由**用户最深 active 关系**派生，永不取调用者 tenant | Architect | 本计划接受即锁定 | 任何「取调用者」的写法都会让平台身份同步再次跨租户改写 |
| D2 作用域闭包 = 调用者 org 的**全部后代**（BFS），匹配取**最深**（同深度按 org id） | Architect | 本计划接受即锁定 | 只取直接子组织会漏网点级用户；取首个命中会让归属随 IAM 顺序漂移 |
| D3 派生租户 ≠ 调用者租户 → **整行跳过**（`skipped_out_of_tenant`，不写任何列） | Architect | 本计划接受即锁定 | 只跳过 org 不跳过 name/phone 会造成「跨租户脏写」；Issue 期望 1 明确要求跳过 + 原因 |
| D4 `details[].result` **只新增** `skipped_out_of_tenant`，既有值不变 | Architect | 本计划接受即锁定 | 改既有值会破坏未知消费方（前端未渲染，但 API 消费者可能有） |
| D5 同租户内 name/email/phone/role/status 仍 IAM wins（不扩面到「人工优先」） | Architect | 本计划接受即锁定 | 改动会与 #2647/#2654 的镜像语义冲突 |
| D6 不修历史脏数据、不改表结构/迁移 | Architect + Owner | 本计划接受即锁定（数据已按快照还原，指纹见 §1） | 若需数据修复，属 ops 单独立项（红线：AI 不改库） |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2767 --summary-file tmp/pre-ready-2767-summary.md --changed-files tmp/pre-ready-2767-changed.txt --evidence-file docs/evidence/2767/evidence.json --report docs/evidence/2767/pre-ready-2767.json`
- 行级验证：`bash scripts/verify-2767.sh r1 r2 r3 r4 r5 r6`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单本地跑定向测试 + `go build ./...` + 编译冒烟。
- 部署侧：合入后在预生产**先记录 `users`/`site_members` 指纹**，再以平台身份跑一次同步，断言商户行不变（AI 无预生产账号，归部署侧回评）。

## Out of Scope

- 历史脏数据修复（本次已按快照还原；如再出现，ops 单独立项，AI 不改库）。
- `phone` 覆盖语义（IAM wins）：Issue 提及但未列为期望；同租户内保持不变。
- IAM（beaconiam）侧接口（`ListUsersWithToken` / `include_orgs` / `functional_roles` 缺失）：跨仓，另立。
- `services.DeriveRoles` 的派生优先级（#2626）：不动。
- 前端 PC「与 IAM 同步」页面：不需要改（不渲染 details reason）；如需展示跳过原因另立。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2767.sh r1` | `docs/evidence/2767/R1-platform-sync.txt` | exit 0 且含 `PLAT_MERCHANT_SKIPPED=3`、`PLAT_REASON_OUT_OF_TENANT=3`、`PLAT_TENANT_UNCHANGED=1`、`PLAT_ORG_UNCHANGED=1`、`PLAT_OWN_UPDATED=1` | PASS（5 项 token 全为期望值） | 商户行被改写、跳过未计数、平台自有行未更新 → FAIL | dev |
| R2 | `bash scripts/verify-2767.sh r2` | `docs/evidence/2767/R2-merchant-sync.txt` | exit 0 且含 `MERCHANT_DEEPEST_ORG=siteA1`、`MERCHANT_TENANT_UNCHANGED=1`、`MERCHANT_SIBLING_SKIPPED=1`、`MERCHANT_ROLE_DERIVED=site_admin` | PASS（4 项 token 全为期望值） | 归属取到商户根/平台、跨租户同僚被写、角色派生错 → FAIL | dev |
| R3 | `bash scripts/verify-2767.sh r3` | `docs/evidence/2767/R3-shadow-user.txt` | exit 0 且含 `NEW_USER_TENANT=merchantA`、`NEW_USER_ORG=siteA1`、`NEW_SITE_MEMBER_TENANT=merchantA` | PASS（3 项 token 全为期望值） | 新行租户/组织取调用者、site_members 租户错位 → FAIL | dev |
| R4 | `bash scripts/verify-2767.sh r4` | `docs/evidence/2767/R4-static.txt` | exit 0 且含 `CALLER_TENANT_WRITE=0`、`DERIVED_TENANT_WRITE=1`、`SCOPE_CLOSURE_BFS=1`、`DEEPEST_MATCH=1` | PASS（4 项 token 全为期望值） | 仍有调用者 tenant 写入、闭包仍直接子组织、匹配仍首个命中 → FAIL | dev |
| R5 | `bash scripts/verify-2767.sh r5` | `docs/evidence/2767/R5-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（3 项 token 全为期望值） | 编译失败 / gofmt 差异 / 冒烟非 0 → FAIL | dev |
| R6 | `bash scripts/verify-2767.sh r6` | `docs/evidence/2767/R6-docs.txt` | exit 0 且含 `API_TENANT_DERIVED=1`、`API_OUT_OF_TENANT_SKIP=1`、`API_SCOPE_DESCENDANTS=1`、`API_RESULT_REASONS=1` | PASS（4 项 token 全为期望值） | 文档缺派生/跳过/闭包口径 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/iam_proxy.go`
- `backend/handlers/iam_sync_scope_2767_test.go`
- `scripts/verify-2767.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2767/plan.md`
- `docs/evidence/2767/R1-platform-sync.txt`
- `docs/evidence/2767/R2-merchant-sync.txt`
- `docs/evidence/2767/R3-shadow-user.txt`
- `docs/evidence/2767/R4-static.txt`
- `docs/evidence/2767/R5-build.txt`
- `docs/evidence/2767/R6-docs.txt`
- `docs/evidence/2767/evidence.json`
- `docs/evidence/2767/pre-ready-2767.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | Go 定向测试（平台身份 + fake IAM + 行级指纹） |
| R2 | runtime | Go 定向测试（商户身份 + 最深关系） |
| R3 | runtime | Go 定向测试（新用户派生租户） |
| R4 | static | 源码口径扫描（禁止调用者 tenant 写入 / 闭包与匹配实现） |
| R5 | runtime | `go build` / gofmt / 编译冒烟 |
| R6 | static | 文档 token |

### Workload

- Size: M
- Basis: 1 个 handler 文件（闭包/最深匹配/派生租户/跳过护栏 + 5 处行为调整）+ 1 个新测试（3 组场景 + 静态口径）+ 1 个证据执行器 + 1 份核心文档 + 6 份证据产物 + evidence.json；无 migration、无前端、无模型变更
- Confidence: high（根因 4 条逐行定位；本地数据模型与租户语义有 #2367/#2449/#2508 既有口径可对照；sync 端点零测试，回归由本单补齐）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2767/R1-platform-sync.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2767/R2-merchant-sync.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2767/R3-shadow-user.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2767/R4-static.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2767/R5-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2767/R6-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*


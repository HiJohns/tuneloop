## Accepted Plan — #2904 GET /admin/staff/:id 的 is_direct_staff 收敛到 services.IsDirectMerchantRole（Rev.1）

### 0. 结论与范围

Follow-up of #2747。#2747 把「直属商户 vs 影子归属」收敛为**单一谓词** `services.IsDirectMerchantRole(role)`（直属 = `merchant_admin` / `merchant_staff` / `repair_technician`；`member` / `site_member` / `site_admin` 只是统计影子），并让 `user_cache.go` / `personnel.go` / `user_management.go` / `user_roles_backfill.go` 复用。**漏了 `GET /api/admin/staff/:id`**：`backend/handlers/user_staff.go:1236-1249` 仍用「存在任一 active `merchant_members` 行」判定 `is_direct_staff`，与同源谓词不一致。

**现状（`origin/develop` `63b9d3bb7`，`user_staff.go:1236-1249`）**

```go
// 直属商户（merchant_members）
var mm struct{ MerchantID, Role string }
db.Table("merchant_members").Select("merchant_id, role").
    Where("user_id = ? AND status = 'active'", user.ID).Scan(&mm)   // ① 单结构体只吃第一行（未排序）② 错误被吞
...
isDirectStaff := mm.MerchantID != "" || !isSiteStaff                // ③ 任一成员行即「直属」（含影子）
```

**三处缺陷（同函数同一子句）**

1. **谓词不同源**：影子行（`merchant_members.role='site_member'|'member'|'site_admin'`）被判为「直属员工」，与 #2747 的唯一判定点相反。
2. **多行取行不确定**：`Scan(&mm)` 只取第一行且无 `ORDER BY`；用户同时有影子行与直属行时，`merchant_id` / `merchant_role` / `resolved roles` 回退值取决于数据库返回顺序。
3. **Scan 错误被静默吞掉**（`grep` 无 `.Error` 检查）：查询失败时零行 → 静默按「无直属/无商户」渲染（#2427 R3 已判定的同类缺陷）。

**本单做三件事**

1. `user_staff.go`：抽取 `loadStaffMerchantMembership(db, userID)`，用 `services.IsDirectMerchantRole` 判定直属；多行按 `created_at ASC, merchant_id ASC` 确定化，直属行优先作为展示行，影子行仍保留归属（不零化，符合 #2747 D2）；`isDirectStaff := isDirect || (len(rows) == 0 && !isSiteStaff)`。
2. 新增 `backend/handlers/user_staff_direct_2904_test.go`：影子行 → `is_direct_staff=false`（**验收用例**）；影子+直属混行 → `true` 且 `merchant_id` 取直属行；无任何关系 → `true`（锁住 #2429 兜底）；Scan 失败 → 500 + 中文文案（错误路径用例）。
3. `scripts/verify-2904.sh` + 4 份证据：红绿实证、定向回归、构建、静态单源核对。

**语义矩阵（旧 → 新）**

| site_members | merchant_members active 行 | 旧 `is_direct_staff` | 新 | 依据 |
|---|---|---|---|---|
| 有 | 无 | false | false | 不变 |
| 有 | 直属行（`merchant_admin`/`merchant_staff`/`repair_technician`） | true | true | 双身份（#2483）保持 |
| 有 | 仅影子行（`site_member`/`member`/`site_admin`） | **true** | **false** | 本单修正 |
| 无 | 直属行 | true | true | 不变 |
| 无 | 仅影子行 | **true** | **false** | 本单修正（验收用例） |
| 无 | 无 | true | true | #2429 兜底保持（无归属用户编辑页仍 direct） |
| 任 | 影子行 + 直属行（混行） | 取决于未排序首行 | true 且展示行为直属行 | 本单修正（确定化） |

**明确不做**：前端零改动（`staffForm.resolveStaffFormMode` 的 site 优先与 `direct` 兜底保持 #2483 口径）；不改 `merchant_members` 存量数据（DB 写红线，归 #2747 的 ops 待办）；不改其他 handler 的直属判定（已由 #2747 收口）；不给 `/api/admin/staff/:id` 补 api.md 章节。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已实测，2026-12-02，基线 `origin/develop` `63b9d3bb7`） |
|----|----------------------------------------------------------------|
| 端点注册 | `backend/main.go:573` → `authRequired.GET("/admin/staff/:id", middleware.RequireSysPerm(middleware.SysPermUserList), staffHandler.GetStaffUser)`（路径与权限均已注册，勿臆造） |
| 待改函数 | `backend/handlers/user_staff.go`：`GetStaffUser`，merchant 子句 `1236-1244`、`isDirectStaff` `1249`；`resolveStaffRoleSet` 在此文件 `1323`，`services` 已 import（`user_staff.go:20`） |
| 谓词来源 | `services.IsDirectMerchantRole(role)` / `services.DirectMerchantRoles()`（#2747 交付，**当前只在 `origin/issue-2747`**：`backend/services/role_derive.go:64-90`）；`normalizeRole` 先小写再比对，空/未知码 → false（fail-closed） |
| 依赖状态 | #2747 = `status:rejected`（OPEN，fixreview 中），其 `role_derive.go` 谓词**尚未合入 develop**（`git grep IsDirectMerchantRole origin/develop` = 0 命中）。本单必须 HOLD 到 #2747 `status:done`，**禁止**自行复制一份白名单（会在合入后形成双源） |
| 数据形态 | `merchant_members.role varchar(20) default 'site_member'`；`status` 过滤沿用 `active`；`MerchantMember` 有 `created_at`（`models/models.go:1167-1177`）→ 确定化排序可用 |
| 现有测试 | `user_staff_site_noop_2429_test.go`：`d2`（`merchant_members.role='merchant_admin'`，无 site）→ `is_direct_staff=true`；`TestGetStaffUser_MultiSiteDual_2429`（`merchant_staff` + 2 网点）→ 双 true。本单**不翻转**这两条断言（直属角色仍为 true） |
| 测试夹具 | `setupUserStaffTest(t)` → `testfixtures.GetTestDB(t)`（隔离 PostgreSQL 克隆 + `database.SetDB`）；`createTestUser` 建 `users.role='staff'`，影子用户必须靠 `site_members`/`merchant_members` 造形态 |
| 损坏输入拒绝 | 执行器断言 token 缺失 → `exit 1`；依赖未满足（`services.IsDirectMerchantRole` 不存在）→ 编译失败即判红，不得以本地私有 helper 绕过 |
| 重命令 | `go build ./...`、`go test ./handlers -run ...`、`go test ./... -run '^$'` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；`grep`/`sed` 为秒级轻命令 |

**已登记盲区**

1. 「无 site 且无 merchant 行 → true」是 #2429 的兼容兜底（无归属用户编辑页仍走 direct），本单不改；该口径已写入测试防回流。
2. 前端 `resolveStaffFormMode` 在无 `site_id` 时仍回落 `direct`（#2483 D2），因此影子用户在 PC 编辑页仍显示只读商户区块——本单只修**后端判据**，不动该交互（登记于 `## Out of Scope`）。
3. `merchant_members` 查询未按 tenant 过滤（沿用现状，用户可见性已由 `loadVisibleStaffUser` 收口）——跨租户多行属数据面问题，不在本单扩围。

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `user_staff.go` merchant 子句（1236-1249） | 「存在任一 active 行」→ 直属 | 「存在**直属角色**行」→ 直属（`services.IsDirectMerchantRole`） | #2747 单一判定点；本单根因 |
| 同函数 `Scan(&mm)` | 单行、无序、忽略错误 | 多行 + `ORDER BY created_at, merchant_id` + 错误返回 500 | 确定化 + 不静默吞错（#2427 R3 同类） |
| `user_staff_site_noop_2429_test.go` `d2` | `merchant_admin` → true | **保持 true** | 直属角色，不翻转 |
| `user_staff_site_noop_2429_test.go` 双身份用例 | `merchant_staff` + site → 双 true | **保持双 true** | 双身份口径不变（#2483） |
| 新增影子用例 | 无 | `site_member`/`member` 仅影子 → false | 本单验收 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 `backend/handlers/user_staff.go`

- 抽取：

```go
// staffMerchantMembership 是 GetStaffUser 的 merchant_members 读侧结果（只读上下文）。
type staffMerchantMembership struct {
    MerchantID string
    Role       string
    IsDirect   bool // 该展示行是否直属角色
    HasAny     bool // 是否存在任一 active 行（影子也算）
}

// loadStaffMerchantMembership 按 #2747 的唯一谓词区分直属与影子：
// 直属行优先作为展示行；只有影子行时保留归属（不零化）。
func loadStaffMerchantMembership(db *gorm.DB, userID string) (staffMerchantMembership, error)
```

- 查询：`db.Table("merchant_members").Select("merchant_id, role").
  Where("user_id = ? AND status = 'active'", userID).Order("created_at ASC, merchant_id ASC")` → `[]struct{MerchantID, Role string}`；`Scan` 错误 `return fmt.Errorf("query merchant memberships: %w", err)`。
- 遍历：`services.IsDirectMerchantRole(row.Role)` 命中 → `IsDirect=true`，首个直属行作为展示行；无直属行但有影子行 → 首行为展示行且 `IsDirect=false`；`HasAny = len(rows) > 0`。
- `GetStaffUser`：查询失败 → `log.Printf("[GetStaffUser] ERROR: ...")` + `c.JSON(http.StatusInternalServerError, gin.H{"code": 50000, "message": "查询商户归属失败，请稍后重试"})`（新文案含 CJK，符合 api.md §1.3；上游详情只进日志）。
- 判定：`isDirectStaff := m.IsDirect || (!isSiteStaff && !m.HasAny)`；`merchant_id` / `merchant_role` / `resolveStaffRoleSet(..., m.Role)` 改用 `m`。
- **验证**：R1（红绿）、R2（回归）、R4（静态单源）。

### 3.2 `backend/handlers/user_staff_direct_2904_test.go`（新）

| 用例 | 夹具 | 断言 |
|------|------|------|
| `TestGetStaffUserShadowMerchantNotDirect_2904` | 无 `site_members`；`merchant_members{role:'site_member', status:'active'}`（表驱动再补 `member` / `site_admin`） | `is_direct_staff=false`；`merchant_id` 非空（归属不零化）；`site_id==""` |
| `TestGetStaffUserDirectRowWinsOverShadow_2904` | 两行：影子（`site_member`，`created_at` 更早）+ 直属（`merchant_staff`，更晚） | `is_direct_staff=true`；`merchant_id == 直属行`；`merchant_role=="merchant_staff"` |
| `TestGetStaffUserNoRelationsKeepsDirect_2904` | 无 site、无 merchant 行 | `is_direct_staff=true`（锁 #2429 兜底，防未来静默翻转） |
| `TestLoadStaffMerchantMembershipScanError_2904` | `postgres.Open("host=127.0.0.1 port=1 ...")` 造独立坏连接池 → 调 helper | `require.Error`；错误串含 `query merchant memberships` |

- 复用 `setupUserStaffTest` / `createTestUser`（不新建夹具框架）；gin in-process 路由同 #2429 用例；**不触碰**共享测试库既有行（每 run 独立克隆）。
- **验证**：R1（前两条用例红→绿）、R2（全部 + #2429 用例回归）。

### 3.3 `scripts/verify-2904.sh`（新，证据执行器）

- `r1` 红绿：`git show <base>:backend/handlers/user_staff.go` 覆盖工作树同名文件（`trap` 保证恢复）→ `go test ./handlers -run 'TestGetStaffUserShadowMerchantNotDirect_2904|TestGetStaffUserDirectRowWinsOverShadow_2904'` 必须 FAIL（`RED_EXIT!=0` 且含 `--- FAIL:`）；`git checkout --` 恢复后重跑必须 PASS（`GREEN_EXIT=0` 且含 `--- PASS:`）。`<base>` = `git merge-base HEAD origin/develop`（可 `BASE` 覆盖）。
- `r2` 定向回归：`go test ./handlers -run 'TestGetStaffUser|TestUpdateUser_SameSiteSkipsIAM_2429|TestUpdateUser_MultiSiteSameOrgSkipsIAM_2429|TestLoadStaffMerchantMembershipScanError_2904'` → `TESTS_RUN>=5`、`TESTS_FAIL=0`。
- `r3` 构建 + 编译冒烟：`cd backend && go build ./...` + `go test ./... -run '^$' -count=1` → `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`。
- `r4` 静态单源：`user_staff.go` 含 `services.IsDirectMerchantRole` ≥1；旧判据 `mm.MerchantID != ""` = 0；merchant 查询含 `Order(` 与多行切片；`Scan` 错误处理存在（`query merchant memberships` ≥1）；`INLINE_ROLE_COMPARE=0`（禁止在 handler 内写 `role == "merchant_admin"` 这类内联白名单；注意 `user_staff.go` 里另有 2 处 `merchant_admin` 文本属 403 文案与注释，不参与该 token）。
- 首行 provenance：`# build=1.0.<fix-short> # commit=<40 sha> # dirty=false`（只统计已跟踪文件）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 影子行不再判直属（红→绿） | `backend/handlers/user_staff.go`、`backend/handlers/user_staff_direct_2904_test.go` | `bash scripts/verify-2904.sh r1` | 夹具：无 site + `merchant_members{site_member/member/site_admin}`；混行（影子+`merchant_staff`） | Go handler（隔离 PostgreSQL） | 修复前 `RED_EXIT!=0` 且含 `--- FAIL:`；修复后 `GREEN_EXIT=0` 且含 `--- PASS:`、`RED_FAIL_CASES>=2` | R1 |
| R2 既有 #2429/#2483 语义不回归 | `backend/handlers/user_staff.go`、`backend/handlers/user_staff_site_noop_2429_test.go` | `bash scripts/verify-2904.sh r2` | 直属行（`merchant_admin`/`merchant_staff`）+ 双身份 + 无关系 + Scan 错误 | Go handler | `TESTS_RUN>=5`、`TESTS_FAIL=0`、`TESTS_PASS>=5`、`GO_TEST_EXIT=0` | R2 |
| R3 构建与全包编译 | `backend/handlers/user_staff.go` | `bash scripts/verify-2904.sh r3` | 修复后工作树 | Go module `backend` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 单一谓词 / 无内联白名单 / 无静默吞错 | `backend/handlers/user_staff.go` | `bash scripts/verify-2904.sh r4` | 修复后源码静态扫描 | 源码 | `PREDICATE_USES>=1`、`OLD_PATTERN=0`、`INLINE_ROLE_COMPARE=0`、`MULTIROW_ORDERED=1`、`SCAN_ERROR_HANDLED=1` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 用户 U（`users.role='staff'`，无 `site_members`）+ `merchant_members{role:'site_member', status:'active'}`；用户 V：影子行（早）+ `merchant_staff` 行（晚） | `GET /api/admin/staff/:id`（gin in-process，`staffHandler.GetStaffUser`） | `docs/evidence/2904/R1-redgreen.txt` | 首行 provenance；`RED_EXIT!=0` 且 `RED_FAIL_CASES>=2`（base 版 `user_staff.go`）；`GREEN_EXIT=0` 且 `GREEN_PASS_CASES>=2`；`RESTORE_OK=1` | 修复前跑同一用例却 PASS（说明用例没有覆盖影子行）→ `RED_FAIL_CASES=0` → FAIL；或临时覆盖的 base 文件未恢复 → `RESTORE_OK!=1` → FAIL |
| R2 | 既有夹具（#2429 d1/d2、双身份 2 网点）+ 新无关系夹具 + 坏 DSN 连接池 | `go test ./handlers -run '<R2 正则>'` | `docs/evidence/2904/R2-tests.txt` | `TESTS_RUN>=5`、`TESTS_PASS>=5`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0`；`--- PASS:` 覆盖 #2429 两条 + 新三条 | 直属角色被误判为 false（过度收紧）→ 既有 `d2` 用例 FAIL → `TESTS_FAIL>0` → FAIL |
| R3 | 修复后 `backend` 工作树 | `cd backend && go build ./...` + `go test ./... -run '^$' -count=1` | `docs/evidence/2904/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败/全包编译冒烟非 0 → FAIL |
| R4 | 修复后 `backend/handlers/user_staff.go` | `bash scripts/verify-2904.sh r4`（静态 grep/awk） | `docs/evidence/2904/R4-static.txt` | `PREDICATE_USES>=1`、`OLD_PATTERN=0`、`INLINE_ROLE_LITERALS=0`、`MULTIROW_ORDERED=1`、`SCAN_ERROR_HANDLED=1` | 仍用 `mm.MerchantID != ""`、或自写 `role == "merchant_staff"` 白名单、或无 `ORDER BY` → 对应 token 判红 |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`；`evidence.json` 三者一致（P14）。
- **fixture→状态**：R1 的 base 版覆盖只替换 `user_staff.go` 一个文件（新增测试文件保留），保证「同一夹具、不同实现」的对照。
- **derived values**：`RED_FAIL_CASES` / `GREEN_PASS_CASES` 由 `go test` 输出中 `--- FAIL:` / `--- PASS:` 行数实测。
- **language**：新增响应文案必须是中文（`查询商户归属失败，请稍后重试`），不得新增纯 ASCII `message`（与 `scripts/scan-ascii-messages.sh --check` 增量冻结口径一致）。
- **negative**：见 G0 各行 negative 列。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 复用 #2747 的 `services.IsDirectMerchantRole` 单一谓词，禁止在 `user_staff.go` 内联白名单 | Architect | 本计划接受即锁定 | 双源会在 #2747 二次调整时静默分叉；`## Dependencies` 已声明 #2747，未 done 前 `/work` HOLD |
| D2 「无 site 且无任何 merchant 行 → true」保持 #2429 兼容；影子单行（哪怕无 site）→ false | Architect | 本计划接受即锁定 | 若把兜底也收紧为 false，无归属存量用户编辑页会退化为 site 模式（需 Product 决策，另立） |
| D3 多行确定化：`ORDER BY created_at ASC, merchant_id ASC`，直属行优先展示；影子行仍返回 `merchant_id`/`merchant_role`（不零化） | Architect | 本计划接受即锁定 | 不排序会让展示值随 DB 顺序漂移（不可测）；零化会丢归属上下文（与 #2747 D2 相反） |
| D4 前端零改动（`resolveStaffFormMode` 的 site 优先 / direct 兜底不变） | Architect | 本计划接受即锁定 | 改前端会扩到 #2483 的既有契约，且本单验收只看后端判据 |
| D5 Scan 错误返回 500 + 中文文案（不再静默吞错） | Architect | 本计划接受即锁定 | 保留静默会让 DB 故障伪装成「无直属」，与 #2427 R3 判定同类缺陷 |
| D6 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`，已核实） | 若看板关闭或换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2904 --summary-file tmp/pre-ready-2904-summary.md --changed-files tmp/pre-ready-2904-changed.txt --evidence-file docs/evidence/2904/evidence.json --report docs/evidence/2904/pre-ready-2904.json`
- 行级验证：`bash scripts/verify-2904.sh r1 r2 r3 r4`。
- 后端全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单行级只跑定向 + 编译冒烟）。

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | 响应字段名不变（`is_direct_staff` / `merchant_id` / `merchant_role` / `is_site_staff`）；`docs/spec/api/api.md` 无该端点章节，无文档改动 | 字段集合零变化（R2 断言既有用例仍通过） |
| docs ↔ handler | 无文档改动；`merchant_members.role` 语义以 #2747 谓词为准（代码注释引用该 Issue） | 不适用（零 docs diff） |
| handler ↔ frontend | 前端只消费 `is_direct_staff`（`staffForm.js`），字段名/类型不变；本单不改前端 | 契约不变（前端零 diff） |

## Out of Scope

- 前端 `frontend-pc/src/utils/staffForm.js` 的 `is_direct_staff` 消费方式（无 site 时仍回落 `direct`）→ 若需「影子用户不显示直属商户只读区」，另立 Product 决策 Issue（D4）。
- `merchant_members` 存量数据回填/清理（影子码改直属码）→ #2747 的 ops 待办（DB 写红线）。
- `merchant_members` 查询按 tenant 过滤（现状只按 `user_id`）→ 数据面 Issue，本单不动。
- `docs/spec/api/api.md` 增补 `/api/admin/staff/:id` 章节（现状无该端点文档）→ 属 api.md 补全线（#2776/#2777）。
- 其他 handler 的直属判定（`user_cache.go` / `personnel.go` / `user_management.go`）→ 已由 #2747 收口。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2904.sh r1` | `docs/evidence/2904/R1-redgreen.txt` | exit 0 且含 `RED_EXIT` 非 0、`RED_FAIL_CASES>=2`、`GREEN_EXIT=0`、`GREEN_PASS_CASES>=2`、`RESTORE_OK=1` | PASS（5 项 token 全为期望值） | base 版跑同一用例却 PASS（用例没覆盖影子行）、或 base 文件未恢复 → FAIL | dev |
| R2 | `bash scripts/verify-2904.sh r2` | `docs/evidence/2904/R2-tests.txt` | exit 0 且含 `TESTS_RUN>=5`、`TESTS_PASS>=5`、`TESTS_FAIL=0`、`GO_TEST_EXIT=0` | PASS（4 项 token 全为期望值） | 过度收紧（直属角色被判 false）→ 既有 #2429 用例 FAIL → `TESTS_FAIL>0` | dev |
| R3 | `bash scripts/verify-2904.sh r3` | `docs/evidence/2904/R3-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | PASS（2 项 token） | 构建或编译冒烟非 0 | dev |
| R4 | `bash scripts/verify-2904.sh r4` | `docs/evidence/2904/R4-static.txt` | exit 0 且含 `PREDICATE_USES>=1`、`OLD_PATTERN=0`、`INLINE_ROLE_COMPARE=0`、`MULTIROW_ORDERED=1`、`SCAN_ERROR_HANDLED=1` | PASS（5 项 token 全为期望值） | 保留旧判据/内联白名单/无排序/吞错误 → 对应 token 判红 | dev |

### Files（变更文件清单）

- `backend/handlers/user_staff.go`
- `backend/handlers/user_staff_direct_2904_test.go`
- `scripts/verify-2904.sh`
- `backend/handlers/user_staff_site_noop_2429_test.go`（只读：既有断言回归基线）
- `backend/services/role_derive.go`（只读：#2747 谓词来源）
- `backend/models/models.go`（只读：`MerchantMember` 列）
- `docs/evidence/2904/plan.md`
- `docs/evidence/2904/R1-redgreen.txt`
- `docs/evidence/2904/R2-tests.txt`
- `docs/evidence/2904/R3-build.txt`
- `docs/evidence/2904/R4-static.txt`
- `docs/evidence/2904/evidence.json`
- `docs/evidence/2904/pre-ready-2904.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 真实 handler + 隔离 PostgreSQL 的 base/head 对照执行 |
| R2 | runtime | 定向 Go 用例（含错误路径夹具） |
| R3 | runtime | 构建 + 全包编译冒烟（不跑业务用例） |
| R4 | static | 源码静态扫描（谓词单源、无内联白名单、排序与错误处理存在） |

### Workload

- Size: M
- Basis: 2 个 Go 文件（1 处实现 + 1 个新测试文件）+ 1 个 bash 执行器 + 4 份证据产物 + evidence.json；零前端、零 migration；硬依赖 #2747
- Confidence: high（缺陷行与谓词 API 均已实测；语义矩阵覆盖 6 种关系组合；红绿对照可复跑）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2904/R1-redgreen.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2904/R2-tests.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2904/R3-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2904/R4-static.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2747

*Model: DeepSeek V4.1 Flash 1017*


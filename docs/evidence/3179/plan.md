## Accepted Plan (Rev 1)

Issue: #3179 — [Follow-up of #3178] 成员与权限列表把 site_members.user_id 当 iam_sub join → 本地 id ≠ iam_sub 的成员不被列出（配权入口不可达）
Checks-Index: v1
Tags: bug, code:go
[Core Update Required]

> 选择器：`bash scripts/select-checks.sh --tags "bug,code:go" --files "backend/handlers/permission_manage.go,backend/handlers/permission_manage_list_3179_test.go,scripts/verify-3179.sh,docs/spec/api/api.md" --list`
> 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`frontend-diag`、`enum-validation`（被 cap 丢弃：`core-doc-check.md`、`core-update-audit.md`、`design-doc-coverage.md`、`db-migration-check.md`、`evidence-provenance.md`）。
> `SKIP:CHECK_NOT_SELECTED frontend-diag`：本单零前端改动（PC 页面只消费 `data.list`/`user_id`，契约不变）。
> `SKIP:CHECK_NOT_SELECTED enum-validation`：无新增/修改枚举、常量或命名约束。
> `SKIP:CHECK_NOT_SELECTED core-doc-check`：改为内联执行 —— 本单只把 `docs/spec/api/api.md` §10.4 的**既有代码口径**写进契约（见 `## Core Update`），不改端点/字段语义。

## 现状核对（Analyze 只读扫描，无构建/测试）

| 能力 | 现状 | 位置 |
|---|---|---|
| 列表端点 | `permRequired.GET("/admin/users", permManageHandler.ListUsers)`，组守卫 `RequireSysPerm(SysPermPermissionCreate)` | `backend/main.go:944` |
| `total` 计数 join | `JOIN users u ON u.iam_sub = sm.user_id::text`（**错**：把本地 uuid 当 IAM sub） | `backend/handlers/permission_manage.go:59-65`（join 在 62） |
| 列表 join | 同上；`SELECT sm.user_id, ...`（返回的是 site_members 列而非解析后的本地 id） | `backend/handlers/permission_manage.go:71-79`（select 72 / join 74） |
| 规范形态（写侧） | 所有创建/迁移路径写**本地** `users.id`：`UserID: userID`（AddMember）、`UserID: user.ID`（邀请接受）、`UPDATE site_members SET user_id = toLocalID`（账户合并） | `site_member_common.go:463`、`staff_invite.go:444`、`account_merge.go:505` |
| 消费侧（路径参数） | `PUT /api/admin/users/:id/permissions`、`PUT /api/admin/users/:id/roles` 的 `:id` 是本地 `users.id`；`SetUserPermissions` 以本地 id 更新 `site_members.cus_perm_codes` | `backend/handlers/permission_manage.go:113`、`141-146`、`169`、`227` |
| PC 页面 | `adminApi.listUsers()` → `resp.data.list`；每行 `user_id` 直接拼进 PUT 路径 → 列表返回值必须是本地 `users.id` | `frontend-pc/src/pages/admin/PermissionManage/index.jsx:84-90,139-142`、`frontend-pc/src/services/api.js:572-575` |
| 同一表其余 join | 8 处 `site_members` → `users` join 全部是 `users.id = site_members.user_id`；**只有本文件的 count/list 两处用 iam_sub** | `site_member.go:53,59`、`instrument.go:109`、`transit_site_admin.go:371,377`、`permission_manage.go:192`、`user_staff.go:109` |
| 契约文档 | `docs/spec/api/api.md` §10.4 仍是 `data: [ ... ]` 裸数组，且未声明 `user_id` 的取值域（代码自 #2161 起返回 `{list,total,page,page_size}`） | `docs/spec/api/api.md` §10.4 |
| 数据形态（只读实测，2026-12-08） | 生产 `tuneloop`：`site_members` 6 行，按 `users.id` 命中 6，按 `users.iam_sub` 命中 1，**仅 iam_sub 命中（legacy_only）0**；预生产 `tuneloop_pre_snapshot`：13/13 命中 id、4 命中 iam_sub、`id==iam_sub` 的 4 行、**legacy_only 0**；开发 `tuneloop_debug`：2/2 命中 id、0 命中 iam_sub、**legacy_only 0** | 只读查询见 `## Input Truth & Tool Preflight` |

**结论**：`#3178` 计划 D5 把「按 iam_sub 命中 4 行」推断为「存在历史 iam_sub 形态行」，本次逐行核对证伪 —— 那 4 行是 `users.id == users.iam_sub` 的账号（`both_same=4`、`both_diff=0`、`legacy_only=0`，三个环境口径一致）。因此本单的根因是**单一 join 口径错误**，不是数据形态多样。

## 变更设计（实现前锁定）

### D1 唯一判定：`site_members.user_id` 就是本地 `users.id`

- 写侧证据：`site_member_common.go:463`、`staff_invite.go:444`、`account_merge.go:505`（迁移后仍是本地 id）；
- 读侧证据：同表 8 处 join 全部按 `users.id`（见`现状核对`）；
- 消费侧证据：列表 `user_id` 直接进 `PUT /api/admin/users/:id/permissions` 与 `PUT /api/admin/users/:id/roles` 的路径参数，而这两个 handler 用本地 id 读写；
- 数据证据：三环境 `legacy_only=0`。
→ 列表 join 的主键必须是 `users.id = sm.user_id`（`uuid = uuid`，无 cast，走 `users_pkey`）。

### D2 历史形态兼容（Issue 验收第 4 条）：仅做「id 未命中」的二次匹配，id 优先

`sm.user_id` 是 `uuid`、`users.iam_sub` 是 `varchar`，历史上若真有行把 IAM sub 写进 `user_id`，按 D1 的单 join 会**静默丢行**。故解析表达式固定为「本地 id 优先，其次 iam_sub」，且**每个 `site_members` 行恰好解析为一个用户**：

```sql
JOIN users u ON u.id = COALESCE(
    (SELECT x.id FROM users x WHERE x.id = sm.user_id),
    (SELECT x.id FROM users x WHERE x.iam_sub = sm.user_id::text)
)
```

- 两个子查询各自命中索引（`users_pkey` / `users_iam_sub_key`），`users.iam_sub` 有唯一索引 → 单行不可能产出两条输出记录；
- `sm.user_id` 同时等于 A.id 与 B.iam_sub 时 **A 胜出**（写侧语义是本地 id），不产生重复行；
- 两个子查询都为空 → `u.id = NULL` → 该行被排除（与今日 iam_sub join 的排除行为同形，不是新增丢失面）；
- 不引入 `UNION` / `JOIN ... OR ...`（后者会让 `users` 走 seq scan，且无法保证去重）。

### D3 返回值 `user_id` = 解析出的本地 `users.id`

`SELECT u.id AS user_id`（不再回显 `sm.user_id`）。规范行两者相等；legacy 行则由 iam_sub 反解出真正的本地 id，保证 PUT 路径参数可用。

### D4 `total` 与列表同源：单一 SQL 片段常量

把 `FROM site_members sm JOIN users u ON ... JOIN sites s ... WHERE s.tenant_id = ?` 收成文件内唯一常量（如 `memberListFromSQL`），count 与 list **都只拼接该常量**，禁止各写一份（今日缺陷正是同一错误 join 被复制两遍：62 与 74）。这是消除「total 与列表漂移」的结构性手段，而不是靠人工同步。

### D5 无 schema / 迁移 / 端点 / 响应形状变更

不改表、不加索引、不迁移；响应仍是 `{code, data:{list,total,page,page_size}}`（#2161），字段名不变。

### D6 不扩张行为面（显式不做）

- 不新增 `site_members.status` 过滤（今日不过滤，加了会改变可见成员集合 → 需独立 Issue + 产品口径）；
- 不新增 `users.deleted_at IS NULL` 过滤（今日不过滤；软删用户是否该出现在列表属产品决策）；
- 不改 `ORDER BY` 语义（仍是 `s.name, u.name`）、不改分页默认值/上限。

### D7 邻居检查（只修本文件两处）

| 位置 | join 形态 | 判定 |
|---|---|---|
| `permission_manage.go:62`（count） | `u.iam_sub = sm.user_id::text` | **本单修复** |
| `permission_manage.go:74`（list） | `u.iam_sub = sm.user_id::text` | **本单修复** |
| `site_member.go:53,59`、`instrument.go:109`、`transit_site_admin.go:371,377`、`permission_manage.go:192`、`user_staff.go:109` | `users.id = site_members.user_id` | 正确，不动 |
| `permission_manage.go:143,227`（本地写入）、`user_staff.go:905,1946,1956` | `WHERE site_members.user_id = <本地 id>` | 正确，不动 |

全仓 `grep -rn "iam_sub = sm.user_id" backend/` 只有本文件两处 → 无第三个同源点。

### D8 文档同步（`[Core Update Required]`）

`docs/spec/api/api.md` §10.4 补齐两件事：① 响应形态改为代码实际的 `{list,total,page,page_size}`（#2161 起的既成事实，文档漂移）；② 显式声明 `user_id` 是**本地 `users.id`**，可直接作为 `PUT /api/admin/users/:id/permissions` 与 `PUT /api/admin/users/:id/roles` 的 `:id`。

## Input Truth & Tool Preflight

- **source of truth（三级区分，禁止混用）**：
  - 成员关系归属 = 本地 `site_members`（`user_id` = 本地 `users.id`，uuid）；
  - 身份展示/解析 = `users` 表（`id` 本地主键、`iam_sub` IAM 主体、`name` 展示名）；
  - 前端契约 = `docs/spec/api/api.md` §10.4（本单使其与新代码一致）。
- **差异核对（只读，本次已执行）**：

  ```sql
  SELECT count(*) AS total,
         count(*) FILTER (WHERE ub.id IS NOT NULL) AS match_id,
         count(*) FILTER (WHERE us.id IS NOT NULL) AS match_sub,
         count(*) FILTER (WHERE ub.id IS NULL AND us.id IS NOT NULL) AS legacy_only,
         count(*) FILTER (WHERE ub.id IS NOT NULL AND us.id IS NOT NULL AND ub.id <> us.id) AS both_diff,
         count(*) FILTER (WHERE ub.id IS NOT NULL AND us.id IS NOT NULL AND ub.id = us.id) AS both_same
  FROM site_members sm
  LEFT JOIN users ub ON ub.id = sm.user_id
  LEFT JOIN users us ON us.iam_sub = sm.user_id::text;
  ```

  实测：生产 `total=6 match_id=6 match_sub=1 legacy_only=0 both_diff=0`；预生产 `total=13 match_id=13 match_sub=4 legacy_only=0 both_diff=0 both_same=4`；开发 `total=2 match_id=2 match_sub=0 legacy_only=0`。

  ```sql
  -- 候选 join 的口径对齐验证（预生产，只读）：两条查询行数必须相等
  SELECT count(*) FROM site_members sm JOIN users u ON u.id = COALESCE(
      (SELECT x.id FROM users x WHERE x.id = sm.user_id),
      (SELECT x.id FROM users x WHERE x.iam_sub = sm.user_id::text))
  JOIN sites s ON s.id = sm.site_id;   -- 实测 13，与 id-join 13 一致
  ```

- **损坏输入拒绝规则**：
  - 成员行解析不到任何 `users` 行（id 与 iam_sub 皆无命中）→ 该行不进入列表，也**不计入 `total`**（两侧同源，D4 保证不会一方有一方无）；
  - `tenant_id` 为空 → 既有 `403/40300 no tenant in context` 不变（本单不改）；
  - 分页参数非法 → 既有 `parseInt`/`clampPageSize` 行为不变。
- **工具与盲区**：本单为后端定向用例 + 静态扫描，无抽取/AST 工具。已知盲区：① 静态 `grep` 只能证明「错误 join 行不再出现」，运行时行集合由 R1–R5 的真实 handler 入口覆盖；② 测试库无 `site_members.user_id` 外键（`pg_constraint` 实测 0 行），legacy 形态可直接插入 —— 若某环境启用了该外键，R3 的夹具需改为先建 `users` 行再改写（本单不依赖外键存在）；③ 三环境实测是**形态采样**（6/13/2 行），不是全量保证 —— 故 D2 保留兼容分支（legacy 行不会因采样外的情况被丢）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 本地 id ≠ iam_sub 的成员出现在列表，且 `user_id` = 本地 `users.id` | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | `GET /api/admin/users`；命令 `bash scripts/verify-3179.sh r1` | 租户 T：`users{id: localA(uuid), iam_sub: iamA(≠localA)}` + `site_members{user_id: localA}` + `sites{tenant: T}`，请求 `page=1&page_size=20` | backend | `200/20000`；`total=1`、`list=1`；该行 `user_id=localA`（等于本地 id，不等于 iamA） | `bash scripts/verify-3179.sh r1` 产出 `docs/evidence/3179/R1-local-id-member.txt` |
| R2 回归：本地 id == iam_sub 的既有账号仍被列出且只出现一次 | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | `GET /api/admin/users`；命令 `bash scripts/verify-3179.sh r2` | 租户 T：`users{id == iam_sub == sameC}` + `site_members{user_id: sameC}` | backend | `200/20000`；`total=1`、`list=1`；`user_id=sameC`；无重复行 | `bash scripts/verify-3179.sh r2` 产出 `docs/evidence/3179/R2-equal-id-regression.txt` |
| R3 历史 iam_sub 形态行不丢失、不重复，返回本地 id；夹具自证确为 legacy 形态 | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | `GET /api/admin/users`；命令 `bash scripts/verify-3179.sh r3` | 租户 T：`users{id: localD, iam_sub: iamD}` + `site_members{user_id: iamD}`（无任何 `users.id = iamD`） | backend | `200/20000`；`legacy_only=1`（夹具自证）；`total=1`、`list=1`；`user_id=localD`（不是 iamD） | `bash scripts/verify-3179.sh r3` 产出 `docs/evidence/3179/R3-legacy-iamsub-row.txt` |
| R4 冲突形态不重复：`sm.user_id` 同时等于 A.id 与 B.iam_sub 时本地 id 胜出 | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | `GET /api/admin/users`；命令 `bash scripts/verify-3179.sh r4` | 租户 T：`users{A: id=localA}`、`users{B: iam_sub=localA}`、`site_members{user_id: localA}` | backend | `200/20000`；`total=1`、`list=1`；`user_id=localA`（B 命中 0） | `bash scripts/verify-3179.sh r4` 产出 `docs/evidence/3179/R4-collision-dedup.txt` |
| R5 `total` 与列表同口径：分页、跨租户排除均一致 | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | `GET /api/admin/users`；命令 `bash scripts/verify-3179.sh r5` | 租户 T：2 网点 3 名成员；租户 T2：1 网点 1 名成员；先 `page=1&page_size=20` 再 `page=2&page_size=2` | backend | 首查 `total=3`、`list=3`；`page=2` 时 `total=3`、`list=1`；T2 成员行出现 0 次 | `bash scripts/verify-3179.sh r5` 产出 `docs/evidence/3179/R5-total-consistency.txt` |
| R6 静态残留：错误 join 归零、count/list 共用同一片段、返回 `u.id` | `backend/handlers/permission_manage.go`、`scripts/verify-3179.sh` | 只读源码扫描；命令 `bash scripts/verify-3179.sh r6` | 修后工作树 | backend | `iam_sub = sm.user_id` 命中 0；共享片段被 count+list 引用 2 次；`u.id AS user_id` 命中 1 | `bash scripts/verify-3179.sh r6` 产出 `docs/evidence/3179/R6-residual-scan.txt` |
| R7 编译与编译冒烟 | `backend/handlers/permission_manage.go`、`backend/handlers/permission_manage_list_3179_test.go` | 命令 `bash scripts/verify-3179.sh r7`（runner 内 `cd backend && go build ./...` + `go test ./handlers -run '^$'`，经 host 锁） | 修后工作树 `backend` 模块 | backend | 两条命令退出码均为 0 | `bash scripts/verify-3179.sh r7` 产出 `docs/evidence/3179/R7-build-compile-smoke.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `testfixtures.SetupTestDB` + `sites{T, org: T}` + `users{ID=localA, IAMSub=iamA, TenantID=T, OrgID=T, Status=active}` + `site_members{T, site, user_id=localA, role=site_member}` | `PermissionManageHandler.ListUsers`（`GET /api/admin/users`，gin 路由 + `testutil.TestActor{TenantID: T}` ctx） | `docs/evidence/3179/R1-local-id-member.txt` |
| R2 | `users{ID == IAMSub == sameC}` + `site_members{user_id=sameC}`（同租户同网点） | 同 R1 | `docs/evidence/3179/R2-equal-id-regression.txt` |
| R3 | `users{ID=localD, IAMSub=iamD}` + `site_members{user_id=iamD}`；测试内用 SQL 自证 `legacy_only=1` | 同 R1 | `docs/evidence/3179/R3-legacy-iamsub-row.txt` |
| R4 | `users{A: ID=localA, IAMSub=iamA}` + `users{B: ID=localB, IAMSub=localA}` + `site_members{user_id=localA}` | 同 R1 | `docs/evidence/3179/R4-collision-dedup.txt` |
| R5 | 租户 T：2 `sites` + 3 `users`（含 1 个 `id != iam_sub`）+ 3 `site_members`；租户 T2：1 `sites` + 1 `users` + 1 `site_members` | 同 R1（两次请求：`page=1&page_size=20`、`page=2&page_size=2`） | `docs/evidence/3179/R5-total-consistency.txt` |
| R6 | 修后工作树的 `backend/handlers/permission_manage.go` | 源码扫描（`grep -F` 命中计数） | `docs/evidence/3179/R6-residual-scan.txt` |
| R7 | 修后工作树 `backend` 模块 | `go build ./...` + `go test ./handlers -run '^$'` | `docs/evidence/3179/R7-build-compile-smoke.txt` |

### Assertions

- R1：`R1_STATUS=200`、`R1_CODE=20000`、`R1_TOTAL=1`、`R1_LIST_LEN=1`、`R1_USER_ID_IS_LOCAL=1`、`R1_USER_ID_IS_IAMSUB=0`、`R1_OK=1`。
  负例：列表缺行（total 变 0）或 `user_id` 回显为 IAM sub → 本行判红。
- R2：`R2_STATUS=200`、`R2_CODE=20000`、`R2_TOTAL=1`、`R2_LIST_LEN=1`、`R2_USER_ID_MATCHES=1`、`R2_OK=1`。
  负例：`id == iam_sub` 账号被当成两行或漏行 → 判红。
- R3：`R3_STATUS=200`、`R3_LEGACY_ONLY_ROWS=1`、`R3_TOTAL=1`、`R3_LIST_LEN=1`、`R3_USER_ID_IS_LOCAL=1`、`R3_USER_ID_IS_IAMSUB=0`、`R3_OK=1`。
  负例：夹具并未构造出 legacy 形态（自证计数变 0）或该行丢失 → 判红。
- R4：`R4_STATUS=200`、`R4_TOTAL=1`、`R4_LIST_LEN=1`、`R4_USER_ID_IS_A=1`、`R4_USER_ID_IS_B=0`、`R4_OK=1`。
  负例：同一成员行产出 2 条或解析成 B → 判红。
- R5：`R5_TOTAL_P1=3`、`R5_LIST_LEN_P1=3`、`R5_TOTAL_P2=3`、`R5_LIST_LEN_P2=1`、`R5_OTHER_TENANT_ROWS=0`、`R5_OK=1`。
  负例：`total` 与列表条数不同，或跨租户成员泄漏 → 判红。
- R6：`R6_BAD_JOIN_HITS=0`、`R6_BASE_FRAGMENT_USES=2`、`R6_USERID_SELECT=1`、`R6_OK=1`。
  负例：仍存在 `u.iam_sub = sm.user_id`，或 count/list 各写一份 join（引用数 ≠ 2），或仍 `SELECT sm.user_id` → 判红。
- R7：`R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1`。
  负例：任一命令非 0 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）；证据须在 fix commit 之后生成。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=` / `FULL_GATE_NEW_FAILURES=` / `PANIC_COUNT=`（P20 反向校验）；不得出现无 `-run` 的 `go test` 行。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3179/R1-local-id-member.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R2-equal-id-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R3-legacy-iamsub-row.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R4-collision-dedup.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R5-total-consistency.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R6-residual-scan.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3179/R7-build-compile-smoke.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| PC「成员与权限」列表几乎为空，管理员无法选中成员配权 | `users.id != users.iam_sub`（自注册/历史/pending 账号） | 列表把本地 uuid 当 IAM sub join（`u.iam_sub = sm.user_id::text`） | 该 handler 无任何用例：全仓无 `GET /api/admin/users` 列表断言（只有 `PUT .../roles`、`POST .../avatar` 用例） | `permission_manage.go:62`（count）、`permission_manage.go:74`（list） | 查询 join（同一片段覆盖两处） | R1 修前红（`total=0`）→ 修后绿 | R1 固定「本地 id ≠ iam_sub」形态 |
| `total` 与列表条数不一致（分页信息错） | count 与 list 各自维护一份 join | 同一错误 join 被复制两遍（62/74），修一处留一处 | 无 total/list 一致性断言 | `permission_manage.go:59-65` vs `71-79` | 单一 `FROM` 片段常量（D4） | R5 修前若只改 list 则 `total` 仍为 0 → 修后绿 | R6 断言片段引用数 = 2；R5 断言两侧同口径 |
| 历史 `site_members.user_id = iam_sub` 的行静默丢失 | 早期数据形态（本单实测 6/13/2 行三环境均为 0，属兜底） | 只按 `users.id` 连接会让该形态无命中 | 无 legacy 形态用例（#3178 D5 亦只靠 iam_sub 命中数推断，未逐行核对） | `permission_manage.go:62,74` | `COALESCE(id 子查询, iam_sub 子查询)`（D2） | R3 修前若用单 id join 则该行丢失 → 修后绿 | R3 夹具自证 `legacy_only=1`，防止「以为测了 legacy 其实没构造出来」 |
| 同一成员行重复出现（分页/计数翻倍） | `sm.user_id` 同时命中 A.id 与 B.iam_sub | 双匹配若无优先级会产生 2 行 | 无冲突形态用例 | 同上 | id 优先（D2） | R4 修前若无优先级则同一成员行产出 2 条 → 修后绿 | R4 固化 id 优先语义 |
| 列表返回的 `user_id` 不能直接用于 PUT（配权仍 404/无效） | 返回值与路径参数不同域 | 回显 `sm.user_id` 而非解析后的本地 `users.id` | 无「列表↔PUT 参数同域」断言 | `permission_manage.go:72`、前端 `PermissionManage/index.jsx:139-142` | `SELECT u.id AS user_id`（D3） | R1/R3 断言 `user_id` = 本地 id → 修后绿 | R6 断言 `u.id AS user_id` |
| 同类 id 混用继续在别处复现 | iam_sub / 本地 id 边界不清 | 无单一「成员行 → 用户」解析出口 | 无跨调用点断言 | 已核对 8 处其余 join 均正确（D7） | 本单只修列表口径 | N/A（其余处已正确） | D7 邻居检查表 + R6 全局残留扫描 |
| 契约文档与实现漂移，下一个调用点再次踩坑 | api.md §10.4 未写 `user_id` 取值域，且响应仍是裸数组 | 接口隐含前提未文档化（#2161 后未回写） | 无文档一致性检查 | `docs/spec/api/api.md` §10.4 | 文档（`## Core Update`） | N/A（静态文档行无红绿） | Core Update 显式声明 + 响应形态对齐代码 |
| 修复误扩行为面（顺手加 status/deleted_at 过滤）导致可见集合变化 | 「顺手优化」 | 列表语义未锁定 | 无边界断言 | 同文件 | 禁止（D6） | R1–R5 断言精确行数，任何过滤都会改变行数 → 变红 | D6 + Out of Scope 逐条列出 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3179.sh r1` | `docs/evidence/3179/R1-local-id-member.txt` | 退出码 0 + `verify_lib_finish` 对账 + 定向用例 PASS | `R1_STATUS=200`、`R1_CODE=20000`、`R1_TOTAL=1`、`R1_LIST_LEN=1`、`R1_USER_ID_IS_LOCAL=1`、`R1_USER_ID_IS_IAMSUB=0`、`R1_OK=1` | 列表缺该成员（total 变 0）或 `user_id` 等于 IAM sub → FAIL | dev |
| R2 | `bash scripts/verify-3179.sh r2` | `docs/evidence/3179/R2-equal-id-regression.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R2_STATUS=200`、`R2_CODE=20000`、`R2_TOTAL=1`、`R2_LIST_LEN=1`、`R2_USER_ID_MATCHES=1`、`R2_OK=1` | `id == iam_sub` 账号重复或漏行 → FAIL | dev |
| R3 | `bash scripts/verify-3179.sh r3` | `docs/evidence/3179/R3-legacy-iamsub-row.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R3_STATUS=200`、`R3_LEGACY_ONLY_ROWS=1`、`R3_TOTAL=1`、`R3_LIST_LEN=1`、`R3_USER_ID_IS_LOCAL=1`、`R3_USER_ID_IS_IAMSUB=0`、`R3_OK=1` | 夹具非 legacy 形态（自证计数变 0）或行丢失 → FAIL | dev |
| R4 | `bash scripts/verify-3179.sh r4` | `docs/evidence/3179/R4-collision-dedup.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R4_STATUS=200`、`R4_TOTAL=1`、`R4_LIST_LEN=1`、`R4_USER_ID_IS_A=1`、`R4_USER_ID_IS_B=0`、`R4_OK=1` | 冲突行产出 2 条或解析成 B → FAIL | dev |
| R5 | `bash scripts/verify-3179.sh r5` | `docs/evidence/3179/R5-total-consistency.txt` | 退出码 0 + token 对账 + 定向用例 PASS | `R5_TOTAL_P1=3`、`R5_LIST_LEN_P1=3`、`R5_TOTAL_P2=3`、`R5_LIST_LEN_P2=1`、`R5_OTHER_TENANT_ROWS=0`、`R5_OK=1` | `total` 与列表条数不一致或跨租户泄漏 → FAIL | dev |
| R6 | `bash scripts/verify-3179.sh r6` | `docs/evidence/3179/R6-residual-scan.txt` | 退出码 0 + 三组命中计数相等 | `R6_BAD_JOIN_HITS=0`、`R6_BASE_FRAGMENT_USES=2`、`R6_USERID_SELECT=1`、`R6_OK=1` | 错误 join 仍在，或片段只被引用一次（count/list 各写一份），或仍回显 `sm.user_id` → FAIL | dev |
| R7 | `bash scripts/verify-3179.sh r7` | `docs/evidence/3179/R7-build-compile-smoke.txt` | 退出码 0 + 两条命令退出码相等 | `R7_BUILD_EXIT=0`、`R7_SMOKE_EXIT=0`、`R7_OK=1` | 编译或编译冒烟非 0 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库 + gin 路由 + 生产 handler 入口 `ListUsers`） |
| R2 | backend | 同 R1（`id == iam_sub` 回归形态） |
| R3 | backend | 同 R1（legacy `iam_sub` 形态 + 夹具自证 SQL） |
| R4 | backend | 同 R1（双重匹配去重语义） |
| R5 | backend | 同 R1（分页 + `total` 同口径 + 跨租户排除） |
| R6 | static | 源码只读扫描（`grep -F` 命中计数）；非用户面行，不涉及 `E_UI_EVIDENCE` |
| R7 | backend | 全包构建 + 包级编译冒烟（`-run '^$'`） |

### 实现要点（供 /work 直接执行）

1. `backend/handlers/permission_manage.go`：新增文件内唯一常量 `memberListFromSQL`（`FROM site_members sm JOIN users u ON u.id = COALESCE((SELECT x.id FROM users x WHERE x.id = sm.user_id), (SELECT x.id FROM users x WHERE x.iam_sub = sm.user_id::text)) JOIN sites s ON s.id = sm.site_id WHERE s.tenant_id = ?`），count 用 `"SELECT COUNT(*) " + memberListFromSQL`，list 用 `"SELECT u.id AS user_id, u.name, sm.site_id, s.name AS site_name, sm.role, sm.cus_perm_codes " + memberListFromSQL + " ORDER BY s.name, u.name LIMIT ? OFFSET ?"`；注释明确「id 优先、iam_sub 仅在 id 未命中时兜底、`users.iam_sub` 唯一索引保证单行」。
2. `backend/handlers/permission_manage_list_3179_test.go`（新文件）：`testfixtures.SetupTestDB(t)`；按 G0 逐行 seed（`models.User` 显式给 `IAMSub`，避免 `SeedUserFK` 的 `IAMSub=ID` 默认值掩盖 R1/R3）；gin 路由 `GET /api/admin/users` + `testutil.TestActor{TenantID: T, OrgID: T, UserID: admin, Role: "ADMIN", SysPerm: -1}.InjectContext`；`NewPermissionManageHandler(db, nil, nil)`（`ListUsers` 不使用 IAM 客户端）；解析响应 `data.total` / `data.list`；用 `fmt.Printf("#3179 R<n>_TOKEN=%d\n", ...)` 输出契约 token（runner 用 `grep -oE '#3179 R[0-9A-Z_]+=[0-9]+'` 采集并去掉前缀）。
3. `scripts/verify-3179.sh`（新文件）：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3179`、末行 `verify_lib_finish 3179`；模式 `r1..r7`；重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host`；定向 `go test ./handlers -run 'TestPermissionListMembers3179' -count=1`（`-run` 必须出现在命令里，禁全量）；测试库由环境提供（`POSTGRES_*` / `TUNELOOP_TEST_DB`），不可达必须非 0（禁 skip）——`go test` 加 `TUNELOOP_TEST_ALLOW_SKIP=0`；R6 用 `grep -Fc` 统计三处命中并 `verify_lib_emit`。
4. `docs/spec/api/api.md` §10.4：按 `## Core Update` 更新响应示例与 `user_id` 声明。

## Decision Lock

| ID | 决策 | 决策者 | 理由 | 状态 |
|---|---|---|---|---|
| **D1** 规范形态 = 本地 `users.id`；join 主键 `users.id = sm.user_id` | Architect | 三条写路径 + 8 处读路径 + 三环境数据全部指向本地 id；唯一错误点就是本文件 count/list | 已锁定：R1/R2/R5/R6 |
| **D2** legacy 兼容 = 「id 优先、`iam_sub` 仅兜底」，`COALESCE` 双子查询，每行恰好一个用户 | Architect | Issue 验收第 4 条要求「历史 iam_sub 形态不丢失、不重复」；实测该形态三环境为 0，属兜底而非主路径 | 已锁定：R3/R4 |
| **D3** 返回 `user_id` = 解析后的本地 `users.id` | Architect | 该值直接作为 `PUT /api/admin/users/:id/permissions` 与 `PUT /api/admin/users/:id/roles` 路径参数；前端 `PermissionManage/index.jsx:139-142` 已如此消费 | 已锁定：R1/R3/R6 |
| **D4** `total` 与 list 共用同一 `FROM` 片段常量 | Architect | 今日缺陷正是同一 join 被复制两遍（62/74），只修一处会留下分页漂移 | 已锁定：R5/R6 |
| **D5** 无 schema / 迁移 / 端点 / 响应形状变更 | Architect | 缺陷是读取口径，不涉及数据模型 | 已锁定：Files 无 migration |
| **D6** 不新增 `status` / `deleted_at` 过滤、不改排序与分页默认值 | Architect | 任何过滤都会改变可见成员集合（需产品口径），与「让成员可见」的目标相反 | 已锁定：Out of Scope + R1–R5 精确行数 |
| **D7** 邻居检查：全仓仅本文件两处错误 join，其余 8 处正确 | Architect | `grep -rn "iam_sub = sm.user_id" backend/` 命中 2（均在 `permission_manage.go`） | 已锁定：R6 全局残留扫描 |
| **D8** `docs/spec/api/api.md` §10.4 同步（含响应形态漂移） | Architect | 契约文档是前后端唯一真值；#2161 改成分页后未回写，属既成事实需对齐 | 已锁定：`## Core Update` |
| **D9** R6 为 `static` 源码扫描（非用户面行） | Architect | 扫描对象是 Go 调用式而非界面控件，不涉及 `E_UI_EVIDENCE` | 已锁定：Evidence Types |
| **D10** 合并顺序：无前置 | Architect | 本单不依赖 #3176/#3177/#3178（各自独立入口/文件面）；与 #3178 并行不冲突（后者改 `SetUserPermissions`/`SetUserRole` 的函数体，本单改 `ListUsers` 的 SQL） | 已锁定：`## Dependencies` `none` |

## Out of Scope

- **显式声明本单不翻转任何既有断言**：全仓无 `GET /api/admin/users` 列表的既有用例（`grep` 仅命中 `PUT /api/admin/users/:id/roles`、`POST /api/admin/users/:id/avatar`），故 `既有断言翻转清单` 为「无」。
- **`site_members.status` 过滤**：pending/inactive 成员是否该出现在列表需产品口径，另立 Issue（D6）。
- **软删用户（`users.deleted_at`）是否可见**：今日不过滤，维持现状；如需要另立 Issue。
- **`user_id` 已是 `iam_sub` 的站点成员历史回填**：本单只保证读取不丢（D2），不做数据回填/迁移。
- **`SetUserPermissions` / `SetUserRole` 的 IAM 主体/组织**：#3178 范围（已出计划）。
- **中转移除成员 unbind**：#3177 范围。
- **PC 前端改动**：页面契约不变（仍读 `data.list` / `data.total`），零改动。
- **预生产真机/浏览器验证**：需真实商户管理员与「本地 id ≠ iam_sub」成员，属部署侧；`/review` 通过后按需另立 `waitForConfirm` 跟踪单，不写入本单矩阵。
- **性能硬化（索引/执行计划调优）**：`site_members` 规模（生产 6 行）不构成压力面；如后续增长另立 Issue。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §10.4「权限管理 — 成员列表」 | 响应示例为裸数组 `data: [ {...} ]`，且未声明 `user_id` 取值域 | ① 响应示例改为当前实现的 `data: {list, total, page, page_size}`（#2161 起的既成行为）；② 显式声明：**`user_id` 是本地 `users.id`（不是 IAM `sub`），可直接作为 `PUT /api/admin/users/:id/permissions` 与 `PUT /api/admin/users/:id/roles` 的 `:id`；`site_members.user_id` 亦为本地 `users.id`，服务端在解析成员所属用户时以 `users.id` 优先匹配** | 该取值域是接口的隐含前提；不写进契约会让下一个调用点再次把本地 id 当 IAM sub（#3179 就是 #660 遗留的同类错误），并让前端无法判断 `user_id` 的归属域 |

## Files（变更文件清单）

- `backend/handlers/permission_manage.go`
- `backend/handlers/permission_manage_list_3179_test.go`
- `scripts/verify-3179.sh`
- `docs/spec/api/api.md`
- `docs/evidence/3179/plan.md`
- `docs/evidence/3179/evidence.json`
- `docs/evidence/3179/pre-ready-3179.json`
- `docs/evidence/3179/R1-local-id-member.txt`
- `docs/evidence/3179/R2-equal-id-regression.txt`
- `docs/evidence/3179/R3-legacy-iamsub-row.txt`
- `docs/evidence/3179/R4-collision-dedup.txt`
- `docs/evidence/3179/R5-total-consistency.txt`
- `docs/evidence/3179/R6-residual-scan.txt`
- `docs/evidence/3179/R7-build-compile-smoke.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| —（无） | — | — | 本单**不翻转**任何既有断言：全仓没有 `GET /api/admin/users` 列表的既有用例（`grep -rn "admin/users" backend/handlers/*_test.go` 只命中 `PUT .../roles` 与 `POST .../avatar`），也没有断言旧 `iam_sub` join 的测试。若 `/work` 阶段发现隐藏断言依赖旧 join 语义，必须在 Work Summary 逐条列出并补期望值（禁止放松为不校验）。 |

### Workload

- Size: M
- Basis: 3 个实现/测试/脚本文件（1 个 handler 改 join + 1 个新测试文件 + 1 个证据 runner）+ 1 份接口文档 §10.4 + 7 条证据行；无 migration、无 schema/端点变更；既有断言翻转 0 处；无外部依赖
- Confidence: high

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1017*


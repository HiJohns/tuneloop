## Accepted Plan (Rev 2)

Issue: #3297 — [Task] Employee binding keeps admin-assigned display name
Checks-Index: v1

Tags: code:go, doc

Rev 2 说明：仅格式修正，语义/矩阵/合同/文件清单与 Rev 1 **完全一致** —— ① 末尾补模型署名（流程要求）；② `## Dependencies` 从文末移到 `## Decision Lock` 之后，使署名落在 `### Workload` 之后而不是依赖小节内（依赖声明仍为「无」）。

> **selector**：`bash scripts/select-checks.sh --tags "code:go,migration,doc" --files "backend/models/models.go,backend/handlers/account_merge.go,backend/handlers/personnel.go,backend/database/db.go,docs/spec/api/api.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器触发 `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃的 `db-migration-check` / `test-and-audit-card` / `reachability` / `silent-error-check` 记为 `SKIP:CHECK_NOT_SELECTED`，其要求由 AGENTS.md 既有硬规则承载（无 DDL/无迁移、后端行为必须带测试、新逻辑必须可达、禁止静默吞错）。
> `enum-validation` 经内容判定**不适用**（本单不新增枚举/状态字符串；只写既有 `users.name` 与两个既有审计取值 `migrated` / `none` 中的一个新键值，见 §1.1），记 `SKIP:NOT_APPLICABLE enum-validation`。
> `import-removal` 经内容判定**不适用**（无文件移动/模块合并/import 删除），记 `SKIP:NOT_APPLICABLE import-removal`。
> 选择器无 `WARN:CHECK_UNKNOWN_TAG`（`code:go` / `doc` 均为 index.tsv 已注册标签）。
> **light 边界**：本轮只读 `gh` / `git show|log|diff` / `grep` / `sed` / `awk` / `ls` / `sha256sum` / `bash scripts/api-endpoint-check.sh --check`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 的 runner 在 heavy 节点生成。

## 0. 事实口径（只读核对，2026-12-10）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 扫码绑定 = 账户合并 X→Y，X（管理员预建员工账户）被废止 | `backend/handlers/wechat_bind.go:299-410`（`MergeBind`）、`backend/handlers/account_merge.go:96-266`（`migrateMergedAccountLocal`） | 合并方向固定 X→Y；组织关系/成员行迁到 Y |
| 人员管理的「姓名」列 = `users.name`（单一来源，无第二份展示名） | `backend/handlers/personnel.go:452-458`（`assemblePersonnel` 的 `Name: u.Name`）、`:259`（keyword `name ILIKE`）、`backend/handlers/user_staff.go:1950`（详情 `"name": user.Name`）、`frontend-pc/src/pages/StaffManagement.jsx:530-536`（`dataIndex: 'name'`） | 列表/详情/编辑页都读同一列 → 只改这一列即可让三处一致 |
| 合并**不**迁移 X 的姓名：只有「Y 本地无行」时才把 X 的名字写进新建的 shadow 行 | `backend/handlers/account_merge.go:118-142`（shadow 分支 `Name: fromUser.Name`）vs `:145-266`（Y 已存在分支完全不动 `name`） | **两条分支行为相反** —— Y（顾客个人账户）已存在时，人员管理继续显示顾客自填姓名。这是本单要消除的不一致 |
| 合并只在同一事务镜像 `role/tenant_id/org_id`（+ `roles` 覆盖写），不触碰 `name` | `backend/handlers/user_cache.go:199-225`（`reconcileUserCache` 只写三元组）、`backend/handlers/account_merge.go:209-230` | 姓名必须显式转移，不能指望缓存重算 |
| `users.name` 同时是 IAM 账户名的本地缓存；`is_shadow=true` 的行每次 `/users/me` 都会用 IAM 名覆盖本地 | `backend/models/models.go:22`（`IsShadow default:true`）、`backend/handlers/user_staff.go:1992-2013`（shadow 同步 `updates["name"] = iamUser.Name` 后置 `is_shadow=false`） | **只写本地**会在员工下一次打开「我的」时被 IAM 旧名覆盖回去 → 必须同时镜像 IAM |
| 三个生产入口共用 `syncMergedAccountLocal`（读 IAM 权威 → 本地迁移） | `backend/handlers/account_merge.go:69-83`；调用点 `wechat_bind.go:382`、`user_staff.go:2942`、`iam_callback.go:231` | 姓名转移放在共享事务内 → 三个入口 + 回调重放自动一致 |
| 合并审计 `ACCOUNT_MERGE` 已有 `staff_transfer` 等键，写入失败整笔回滚 | `backend/handlers/account_merge.go:333-385`；既有断言 `account_merge_2567_test.go:330-370`（不校验键集合，只查具体键） | 追加 `name_transfer` 键不破坏既有断言 |
| IAM `UpdateUser` 支持只更新 `name`（部分更新，其余字段 `omitempty`） | `backend/services/iam_client.go:1801-1852`；beaconiam `internal/handler/user_handler.go:409-425`（`Name *string`） | 镜像只需一次 `UpdateUser{Name}` |
| 人员管理现状口径 | `docs/spec/api/api.md:7535-7560`（响应行 `{…, name, …}`，未声明来源）、`docs/spec/ui/ui.md:2820-2832`（列清单，未声明姓名来源） | 文档需补「姓名来源」；不与既有条文冲突（非 `## Core Update` 的冲突场景，见 `## Core Update`） |
| 合并语义权威表 | `docs/cases/account-select.md:314-326`（#2567 表：C 废止 / A 继承 / 密码 / 审计，无「姓名」行） | 需补一行「姓名」，否则该表与实现相反（表里没说，实现却改名） |

## 1. 变更设计

### 1.1 `backend/handlers/account_merge.go` — 姓名随「员工身份」转移（唯一判定 + 同事务写入 + 审计留痕）

在 `migrateMergedAccountLocal` 内、staff 行迁移完成之后、`reconcileUserCache` 之前插入（同一事务）：

```go
// mergeLocalOutcome (#3297) 报告本地镜像实际改了什么，供 syncMergedAccountLocal
// 把同一事实镜像到 IAM（users.name 是 IAM 账户名的缓存）。
type mergeLocalOutcome struct {
	StaffName string // 随合并转移的管理员设定姓名（"" = 无可镜像）
}
```

```go
		// #3297：管理员设定的员工姓名随「员工身份」一起转移。
		// 触发条件 = staff 行**真的**跟随了合并（IAM 授权该组织 → result.Migrated > 0）：
		// 纯顾客合并不改名；IAM 未授权（行留在已废止的 X）也不改名（fail-closed，
		// 与 #2794 D3 同一谓词，不新写第二份判定）。
		if adminName := strings.TrimSpace(fromUser.Name); adminName != "" && result.Migrated > 0 {
			outcome.StaffName = adminName
			if toUser.Name != adminName {
				if err := tx.Model(&models.User{}).Where("id = ?", toUser.ID).
					Update("name", adminName).Error; err != nil {
					return fmt.Errorf("transfer admin-assigned staff name to %s: %w", toUser.ID, err)
				}
				log.Printf("[AccountMerge] #3297 admin-assigned staff name transferred: from=%s to=%s name=%q",
					fromUser.ID, toUser.ID, adminName)
			}
		}
```

要点（Review 期逐条核）：

1. **触发判定复用既有唯一谓词**：`result.Migrated > 0` 来自 `iamGrantsOrgStaff`（`:387-420`）逐组织判定后真正迁移成功的行数；本单**不新增**第二份「是否授权」判定（这是 #2794 的缺陷形态）。
2. **Y 已存在分支与 shadow 分支行为统一**：shadow 分支本来就写 `Name: fromUser.Name`（`:125`）；本改动让「Y 已存在（顾客个人账户）」分支得到同一结果 —— 差异消失，而不是新增一条特例。
3. **`nickname` 不动**：移动端展示为 `nickname || name`（`frontend-mobile/src/pages/Profile.jsx:240`、`pages-weapp/Profile.jsx:214`），顾客侧展示不变；仅有「从未设昵称的微信自注册账户」会展示新姓名（即本人真实姓名）。
4. **重放可重试**：`migrateMergedAccountLocal` 之外再加一层「已转移」识别，写在内层事务重读 `toAfter` 之后：

```go
		// 重放（本次 Migrated==0）时识别「上一轮已转移」，让 IAM 镜像可重试：
		// user.account_merged 回调重放是幂等安全网（IAM 返回 500 时才重投）。
		if outcome.StaffName == "" && adminName != "" && toAfter.Name == adminName {
			outcome.StaffName = adminName
		}
```

5. **函数签名不变**：保留 `migrateMergedAccountLocal(db, from, to, authority) error`（既有 12 处测试调用不改），内部委托新增的 `migrateMergedAccountLocalOutcome(...) (mergeLocalOutcome, error)`；`outcome` 在事务闭包外声明、闭包内赋值。
6. **审计留痕**：`writeAccountMergeAudit` 增加一个 `nameTransfer string` 形参（唯一调用点 `:253`），`details` 追加 `"name_transfer": "migrated" | "none"`；既有键与 `staff_transfer` 语义不变。副作用需在 Work Summary 说明：审计行 `actor_name` 取合并后重读的 `toAfter.Name`，因此随本改动变为管理员设定姓名（既有测试不断言该字段，`grep -rn 'ActorName' backend/handlers/*_test.go` → 无命中）。

### 1.2 `backend/handlers/account_merge.go` — `syncMergedAccountLocal` 把同一姓名镜像到 IAM

```go
func syncMergedAccountLocal(db *gorm.DB, fromIAMSub, toIAMSub string) error {
	iamClient := services.NewIAMClient()
	authority, err := iamClient.GetUserRelations(toIAMSub)
	if err != nil {
		return fmt.Errorf("read IAM relations for merged account %s: %w", toIAMSub, err)
	}
	outcome, err := migrateMergedAccountLocalOutcome(db, fromIAMSub, toIAMSub, authority)
	if err != nil {
		return err
	}
	if outcome.StaffName == "" {
		return nil
	}
	// #3297：本地迁移后把同一姓名镜像到 IAM —— `users.name` 是 IAM 账户名的缓存，
	// 只写本地会被下一次 /users/me 的 shadow 同步用 IAM 旧名覆盖回去。
	if err := iamClient.UpdateUser(toIAMSub, &services.UpdateUserRequest{Name: outcome.StaffName}); err != nil {
		return fmt.Errorf("mirror admin-assigned staff name to IAM user %s: %w", toIAMSub, err)
	}
	return nil
}
```

顺序与失败语义（Decision Lock D4）：**先本地事务**（与 staff 行迁移原子，姓名源来自本地管理员录入值）→ **后 IAM 镜像**；镜像失败**返回 error**（禁止 `log` 后继续），调用方按既有 `local_sync:false + warning` 语义显式回传，回调入口返回 500 让 IAM 重投 → 重放按 §1.1 第 4 点重试镜像。

### 1.3 `backend/handlers/wechat_bind.go:406-409` / `backend/handlers/user_staff.go:2943-2946` — 同步失败文案不再特指「本地」

`员工身份本地数据同步失败` → `员工身份同步未完成`（两处各一行；`；如员工身份未生效请联系管理员` 后缀保留）。原因：镜像失败时**本地已成功**，旧文案把 IAM 侧失败说成本地失败（误导排障）。无文档/前端引用该串（`grep -rn '员工身份本地数据同步失败' docs/ frontend-pc/ frontend-mobile/` → 0）。

### 1.4 文档口径（`docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/account-select.md`）

1. `docs/spec/api/api.md`：在合并行为 `#2794 多值镜像`（`:405`）之后新增一条 **#3297 姓名承继**（同一事务写 `users.name`、触发条件 `Migrated > 0`、`nickname` 不动、事务提交后镜像 IAM 账户名、镜像失败 `warning` + 回调重试、重放识别）；并在 `:410` 的 `details` 键清单追加 `name_transfer`（`migrated` / `none`）。
2. `docs/spec/api/api.md` 人员管理章（`:7555` 响应行之后）新增一段 **姓名来源（#3297）**：`name` 取 `users.name`；扫码绑定合并后该列为「管理员创建员工账号时设定的姓名」，成员详情/编辑页读同一列（改名即改展示名），`keyword` 搜索同样按该列。
3. `docs/spec/ui/ui.md`（`:2830` 之后）新增 **姓名列（#3297）**：取后端 `name`；合并后为管理员创建时设定的姓名；编辑页「姓名」改同一字段；顾客端展示不受影响（移动端取 `nickname || name`）。
4. `docs/cases/account-select.md`（`:318-325` 的 #2567 表）新增一行 **姓名（#3297）**：A 的 `users.name` 改为 C（管理员创建时设定）的姓名并镜像 IAM 账户名；`nickname` 不动；触发条件 = C 的 staff 行真的跟随合并，纯顾客合并 / IAM 未授权不改名。

### 1.5 新增 `backend/handlers/account_merge_name_3297_test.go`（4 个用例）

复用既有夹具 `seedMergeEnv2567(t)`（X=`原员工C` / merchant_staff，Y=`顾客A` / USER，两者都有本地行 —— 正是缺陷形态）与 `iamAuthority2794(...)`：

| 用例 | 断言（失败即红） |
|---|---|
| `TestAccountMergeTransfersAdminAssignedName_3297` | 合并后 `Y.name == 原员工C`；`X.name` 不变；`X.status=obsolete`、`Y.status=active`；审计恰 1 条且 `details.name_transfer=migrated`；**重放**后 `Y.name` 仍是 `原员工C`、审计仍 1 条 |
| `TestAccountMergeNameSkippedWithoutIAMGrant_3297` | `authority=nil`（IAM 未授权该组织）：`Y.name` 仍为 `顾客A`；审计 `details.name_transfer=none`；X 的 staff 行留在 X |
| `TestPersonnelShowsAdminAssignedName_3297` | 走**生产入口** `GET /api/admin/personnel`（`NewPersonnelHandler().List` + `testutil.TestActor` 注入 merchant_admin 上下文，同 `personnel_2065_test.go:130-175` 口径）：列表 1 行、`user_id`=Y、`name`=`原员工C`；`?name=原员工C` 命中 1 行；`?name=顾客A` 命中 0 行；把 `users.name` 改为 `改名后` 再查 → 列表为 `改名后`（证明列表读 `users.name`，不是 obsolete 行） |
| `TestMergedNameMirrorsToIAM_3297` | `httptest` 假 IAM（`/api/v1/auth/token` + `api/v1/users/{id}` 的 GET 关系/PUT 更新，`services.SetIAMInternalURLForTesting`，同 `site_update_iam_first_2457_test.go:99` 口径）：`syncMergedAccountLocal` 后 PUT 次数 = 1 且 body `name` = `原员工C`；**负例**：PUT 返回 500 → 函数返回 error（不得静默）且本地 `Y.name` 仍为 `原员工C`；恢复 200 后**重放**再调用 → 再发 1 次 PUT（`count=2`） |

测试日志用 `T3297_LOG_*` 前缀打印语义值，runner 再归一为合同 token（`verify_lib_emit` 只接受整数，见 #3046）。

### 1.6 新增 `scripts/verify-3297.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh`；每模式下首行 `verify_lib_provenance 3297`，末段 `verify_lib_finish 3297 --dir docs/evidence/3297`（整张合同对账，失败即 `RESULT: FAIL`）。
- 模式 `r1|r2|r3|r4` 分别对应 R1–R4；`r1`–`r3` 用 `go-test-guard.sh` 的 `gtg_verify_log` 判「是否真跑了用例」（零匹配/全 skip 即红，不依赖退出码）。
- 重命令统一经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host --`（缺失时直跑），单条 `cd backend && go test ./handlers -run '<sel>' -count=1 -v`。
- 环境：`TUNELOOP_TEST_DB=tuneloop_test_3297`、`POSTGRES_*` 默认 127.0.0.1:15433、`unset TUNELOOP_TEST_ALLOW_SKIP`（缺库必须红，不得 SKIP）、`PATH` 补 `/usr/local/go/bin`。
- `r4` 只做静态口径核对（`grep -c` 文档锚点），无 DB 依赖。
- **对账需两遍**：`verify_lib_finish` 校验整张合同，首遍兄弟产物未齐时先红；四模式各跑两遍后四条产物均 `RESULT: PASS`（同 #3265 口径，见 §2 第 4 步）。

### 2. 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3297 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`；
1. 改 `backend/handlers/account_merge.go`（§1.1 + §1.2）；改 `wechat_bind.go` / `user_staff.go` 两行文案（§1.3）；
2. 新增 `backend/handlers/account_merge_name_3297_test.go`（§1.5）；先跑一次 `cd backend && go test ./handlers -run 'TestAccountMergeTransfersAdminAssignedName_3297' -count=1 -v` 确认夹具可用；
3. 改三份文档（§1.4）；写 `scripts/verify-3297.sh`（§1.6），token 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3297/plan.md --checklist` 抄写，禁止手打；
4. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3297.sh $r > docs/evidence/3297/<artifact> 2>&1; done`（首遍允许 `RESULT: FAIL`）→ **整体再跑一遍**，四条产物均须 `RESULT: PASS`；
5. 写 `docs/evidence/3297/evidence.json`（4 行 `pass=true`，`dirty=false`，`commit`=本轮 fix commit）；
6. 提交 fix commit 后**重跑第 4 步**（证据必须 post-fix，产物首行 `# commit=<fix>`）；
7. `~/.config/opencode/scripts/pre-ready-check.sh 3297 …`（独立 Issue，P5 全量由本单承担）→ `exit 0` 后 `status:ready`。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 合并行为步骤（`:395-411`）只描述关系/缓存三元组/`roles`/待办/审计，未提姓名；`details` 键清单（`:410`）无 `name_transfer`；人员管理响应行（`:7555`）只列 `name` 字段名，不声明来源 | 新增「#3297 姓名承继」段（触发条件 `Migrated > 0`、同事务写 `users.name`、`nickname` 不动、镜像 IAM、失败 `warning` + 回调重试）；`details` 追加 `name_transfer`；人员管理章补「姓名来源」段（列表/详情/编辑/搜索同一列） | 实现新增了一条对用户可见的合并语义，文档若不写，运维/前端会按「成员列表显示顾客姓名」的旧理解排障 |
| `docs/spec/ui/ui.md` | 人员管理三视图（`:2820-2832`）列出「姓名」列但未声明取值来源与合并后语义 | 新增「姓名列（#3297）」段：取后端 `name`；合并后为管理员创建时设定的姓名；编辑页改同一字段；顾客端展示（`nickname || name`）不变 | UI 规范需覆盖用户可见行为变化（design-doc-coverage），否则「姓名列该显示谁的名字」没有权威口径 |

> 与核心文档**无冲突**：`api.md:421` 的「废止 ≠ 删除」与「人员管理只列 `active/pending`」不受影响（X 仍废止、仍不出现）；`ui.md` 三视图列集合不变（只补语义）。故无需改 Issue 正文。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 合并后 Y 的 `users.name` = 管理员设定姓名（X 名不变），审计留痕 `name_transfer=migrated`，重放幂等；**未授权不改名** | `backend/handlers/account_merge.go` | `bash scripts/verify-3297.sh r1` | 修后干净树 + 测试库 `tuneloop_test_3297`；fixture X=`原员工C`(merchant_staff) / Y=`顾客A`(USER) | backend（Go test，真实 PG） | `R1_SURVIVOR_NAME_IS_ADMIN=1`、`R1_RETIRED_NAME_UNCHANGED=1`、`R1_RETIRED_OBSOLETE=1`、`R1_SURVIVOR_ACTIVE=1`、`R1_AUDIT_NAME_TRANSFER_MIGRATED=1`、`R1_AUDIT_COUNT=1`、`R1_REPLAY_NAME_STABLE=1`、`R1_SKIP_NO_GRANT_NAME_UNCHANGED=1`、`R1_SKIP_NO_GRANT_AUDIT_NONE=1`、`R1_CASES_PASSED=2` | `docs/evidence/3297/R1-name-transfer.txt` |
| R2 人员管理列表（生产入口）显示管理员设定姓名，且来源是 `users.name`（可改、搜索同列） | `backend/handlers/account_merge.go`（写入方；读路径 personnel 视图不变） | `bash scripts/verify-3297.sh r2` | 合并后 + `GET /api/admin/personnel`（merchant_admin 上下文） | backend（handler + 三视图查询 + 真实 PG） | `R2_LIST_ROW_COUNT=1`、`R2_LIST_NAME_IS_ADMIN=1`、`R2_LIST_ROW_IS_SURVIVOR=1`、`R2_SEARCH_ADMIN_NAME_HITS=1`、`R2_SEARCH_PERSONAL_NAME_HITS=0`、`R2_RENAME_REFLECTED=1`、`R2_CASES_PASSED=1` | `docs/evidence/3297/R2-personnel-list.txt` |
| R3 姓名镜像到 IAM 账户名；镜像失败显式返回错误且不丢本地姓名；重放重试镜像；失败文案不再特指「本地」 | `backend/handlers/account_merge.go`、`backend/handlers/wechat_bind.go`、`backend/handlers/user_staff.go` | `bash scripts/verify-3297.sh r3` | 假 IAM（httptest）200/500 两态 + 重放；静态文案核对 | backend（Go test + 静态） | `R3_IAM_PUT_COUNT=1`、`R3_IAM_PUT_NAME_IS_ADMIN=1`、`R3_MIRROR_ERROR_RETURNED=1`、`R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL=1`、`R3_REPLAY_MIRROR_RETRIED=1`、`R3_WARNING_TEXT_NEUTRAL=2`、`R3_CASES_PASSED=1` | `docs/evidence/3297/R3-iam-mirror.txt` |
| R4 文档口径同步（api.md 合并语义 + 人员管理姓名来源；ui.md 姓名列；cases 合并语义表姓名行） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/account-select.md` | `bash scripts/verify-3297.sh r4` | 修后干净树（静态锚点计数） | 文档（仓库内 Markdown） | `R4_API_MERGE_NAME=1`、`R4_API_PERSONNEL_NAME=1`、`R4_UI_PERSONNEL_NAME=1`、`R4_CASE_ACCOUNT_SELECT_NAME=1` | `docs/evidence/3297/R4-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `seedMergeEnv2567`：X=`原员工C`（merchant_staff + merchant_members 行）、Y=`顾客A`（USER，本地行已存在）；authority=`iamAuthority2794(tenant,org)`（授权）与 `nil`（未授权）两态 | `migrateMergedAccountLocal`（三个生产入口共用的合并事务，`syncMergedAccountLocal` 内部调用） | `docs/evidence/3297/R1-name-transfer.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 同上（授权态合并后的库内数据） | `GET /api/admin/personnel`（`NewPersonnelHandler().List`，`testutil.TestActor` 注入 merchant_admin） | `docs/evidence/3297/R2-personnel-list.txt` |
| R3 | 假 IAM：关系 GET 返回 `{organizations:[{id:<org>,role:STAFF,is_active:true}]}`；更新 PUT 先 200 后 500 再 200 | `syncMergedAccountLocal`（`wechat-bind/merge`、`/users/me/wx-merge`、`user.account_merged` 回调的统一入口） | `docs/evidence/3297/R3-iam-mirror.txt` |
| R4 | 仓库内三份 Markdown 真身 | `bash scripts/verify-3297.sh r4`（`grep -c` 静态锚点，无网络/无 DB） | `docs/evidence/3297/R4-docs.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- title/section order：R4 断言 api.md 的 #3297 段位于合并行为步骤之后、人员管理章存在独立「姓名来源」段（锚点计数，不比对全文）。
- row count：R1 恰 2 个顶层用例 `--- PASS`；R2/R3 各恰 1 个（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）。
- ID set：R1 `{R1_SURVIVOR_NAME_IS_ADMIN, R1_RETIRED_NAME_UNCHANGED, R1_RETIRED_OBSOLETE, R1_SURVIVOR_ACTIVE, R1_AUDIT_NAME_TRANSFER_MIGRATED, R1_AUDIT_COUNT, R1_REPLAY_NAME_STABLE, R1_SKIP_NO_GRANT_NAME_UNCHANGED, R1_SKIP_NO_GRANT_AUDIT_NONE, R1_CASES_PASSED}`；R2 `{R2_LIST_ROW_COUNT, R2_LIST_NAME_IS_ADMIN, R2_LIST_ROW_IS_SURVIVOR, R2_SEARCH_ADMIN_NAME_HITS, R2_SEARCH_PERSONAL_NAME_HITS, R2_RENAME_REFLECTED, R2_CASES_PASSED}`；R3 `{R3_IAM_PUT_COUNT, R3_IAM_PUT_NAME_IS_ADMIN, R3_MIRROR_ERROR_RETURNED, R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL, R3_REPLAY_MIRROR_RETRIED, R3_WARNING_TEXT_NEUTRAL, R3_CASES_PASSED}`；R4 `{R4_API_MERGE_NAME, R4_API_PERSONNEL_NAME, R4_UI_PERSONNEL_NAME, R4_CASE_ACCOUNT_SELECT_NAME}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_CASES_PASSED` = `--- PASS` 顶层用例数（2）；`R2_SEARCH_PERSONAL_NAME_HITS` = `?name=顾客A` 返回行数（0）；`R3_IAM_PUT_COUNT` = 首次同步的 PUT 次数（1）；`R3_WARNING_TEXT_NEUTRAL` = 两处中性文案命中数（2）。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。
- negative：R1 的 `R1_SKIP_NO_GRANT_NAME_UNCHANGED=1`（无条件改名会变 0）；R3 的 `R3_MIRROR_ERROR_RETURNED=1`（静默吞错会变 0）；R2 的 `R2_RENAME_REFLECTED=1`（列表若改读 obsolete X 行会变 0）；任一子用例 `--- FAIL` 必须使该行 FAIL（不得吞错、不得 skip）。

## Input Truth & Tool Preflight

- **Source of truth**：① 合并语义以 `backend/handlers/account_merge.go`（`migrateMergedAccountLocal` / `iamGrantsOrgStaff` / `syncMergedAccountLocal`）为准；② 人员管理姓名来源以 `backend/handlers/personnel.go` 的 `assemblePersonnel` 为准；③ IAM 账户名权威以 `backend/services/iam_client.go` 的 `UpdateUser` / `GetUserRelations` 为准；④ 文档真值 = `docs/spec/api/api.md` / `docs/spec/ui/ui.md` / `docs/cases/account-select.md` 当前文本。
- **差异核对**：开工先 `git fetch origin --prune`，再 `git grep -n 'migrateMergedAccountLocal\|syncMergedAccountLocal\|name_transfer' origin/develop -- backend/handlers`；若 `origin/develop` 已有姓名转移实现（本单可能被他人先做）→ 停手按 `plan_gap` 回 Architect，不猜。
- **损坏输入拒绝**：R1/R2/R3 的用例若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判定为 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3297/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（R1 期望 2 个用例、R2/R3 各 1 个）。
- **端点口径**：`bash scripts/api-endpoint-check.sh --check tmp/3297-endpoints.txt`（含 `POST /api/wechat-bind/merge`、`GET /api/admin/personnel`）→ `OK=2 UNKNOWN=0`；本单不改路由、不改响应结构（`UpdateUser` 是 IAM 内部调用，不是 tuneloop 端点）。
- **核心文档一致性**：命中 `docs/spec/api/api.md` / `docs/spec/ui/ui.md` → 已在 `## Core Update` 登记；`docs/cases/account-select.md` 非 Core Documents，但属合并语义权威案例表，按 design-doc-coverage 一并同步。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**（#3297 正文：人员管理员工列表展示名 = 管理员创建员工账号时设定的姓名）。机制 = **单一姓名模型**：合并时把 X 的 `users.name` 转移给 Y，并镜像 IAM；不新增「员工展示名」列 | Architect（本单） | #3297 正文验收口径 + 既有 shadow 分支已把 `fromUser.Name` 写入 Y（`account_merge.go:125`）——本单只让两条分支一致；列表/详情/编辑页同列，避免出现「列表显示 A 名、编辑页显示 B 名」 | 若 Owner 要求「员工个人资料姓名保持不变、仅在人员管理展示管理员姓名」→ 需回 Architect 改合同（备选：新增 `users.staff_display_name` 列 + 迁移 + 编辑页双字段），实现期不得自行改方向 |
| D2 `nickname` 不动 | Architect（本单） | 顾客侧展示为 `nickname || name`（`frontend-mobile/src/pages/Profile.jsx:240`、`pages-weapp/Profile.jsx:214`）；改昵称会直接改变顾客感知的展示名 | 若发现员工端依赖 `nickname` 覆盖显示导致管理员姓名不可见 → 该场景记 RISK 并另立 Issue，不改本单矩阵 |
| D3 触发判定 = `result.Migrated > 0`（复用 `iamGrantsOrgStaff` 唯一谓词） | Architect（本单） | 与 #2794 D3「本地不得高于 IAM」同源；纯顾客合并 / IAM 未授权不得改名（R1 负例行） | 若实现期发现迁移计数与「员工身份是否转移」不等价（例如行迁走但 IAM 未授权）→ 按 `plan_gap` 回 Architect，禁止在实现里另写第二份组织判定 |
| D4 顺序 = 先本地事务（原子）/ 后 IAM 镜像；镜像失败返回 error（不静默） | Architect（本单） | 姓名源来自本地管理员录入值（不是 IAM 下发的权威字段），且必须与 staff 行迁移同一事务；IAM 是账户名权威，因此镜像失败由既有 `local_sync:false + warning` 显式回传、回调 500 重投 | 若审计要求「IAM 先写、本地后写」→ 会与事务原子性冲突（重放无法恢复姓名），需 Architect 重新裁定并改本单合同 |
| D5 全量回归归属：本单是独立 Issue（无 `Parent:`），`go test ./...` 由 pre-ready **P5** 承担；合同行只跑 `-run` 定向用例 | Architect（本单） | `pre-ready-check.sh` 的 P5 定义 | 合同行出现全量套件 → `E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`，回 Architect 改合同 |
| D6 判据非恒真：四条产物必须含可翻转的负例 token（R1 未授权不改名 / R2 改名生效 / R3 镜像失败显式） | Architect（本单） | #2339/#2435 长返工教训：只堆正向断言会让「根本没改」也判绿 | 任一负例无法执行（缺夹具/缺注入点）→ 回 Architect 调整行，不得静默删除 |

## Dependencies

无

## Out of Scope

- **不新增列、不改模型、无迁移**：不复用 `users.real_name`（那是实名认证值），不新增 `staff_display_name`（备选方案见 D1）。
- **不迁移其它档案字段**：`position` / `bio` / `avatar` / `nickname` 不随合并转移 —— 本单未要求，且不构成缺陷声明；如后续要做，另立 Issue。
- **不改前端**：人员管理/编辑页直接读后端 `name`，无 UI 改动；不改 `frontend-pc`、`frontend-mobile`。
- **不改确认页文案**：`describeMergeTarget`（`wechat_bind.go:255-292`）已展示「原员工：{C 姓名}」，无需变更。
- **不改 IAM 合并引擎（beaconiam）**：本单只在 tuneloop 侧做本地转移 + 账户名镜像；合并方向/关系迁移/角色冲突仍由 IAM 与 beaconiam#522 负责。
- **不改旧 `/api/staff` 列表与成员管理接口**：同一 `users.name` 数据源，自动一致，不新增断言行。
- **不跑全量 `go test ./...`** 作为合同行（D5）。
- **不改 `/users/me/wx-merge`（登录期合并）的流程本身**：它共用同一迁移事务，行为随 D3 判定自动一致，但不为本单新增验收行。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3297.sh r1 > docs/evidence/3297/R1-name-transfer.txt 2>&1` | `docs/evidence/3297/R1-name-transfer.txt` | `R1_SURVIVOR_NAME_IS_ADMIN=1`、`R1_RETIRED_NAME_UNCHANGED=1`、`R1_RETIRED_OBSOLETE=1`、`R1_SURVIVOR_ACTIVE=1`、`R1_AUDIT_NAME_TRANSFER_MIGRATED=1`、`R1_AUDIT_COUNT=1`、`R1_REPLAY_NAME_STABLE=1`、`R1_SKIP_NO_GRANT_NAME_UNCHANGED=1`、`R1_SKIP_NO_GRANT_AUDIT_NONE=1`、`R1_CASES_PASSED=2` | 全 `1`，`R1_AUDIT_COUNT=1`、`R1_CASES_PASSED=2` | 去掉 `result.Migrated > 0` 门（无条件改名）→ `R1_SKIP_NO_GRANT_NAME_UNCHANGED` 变 0；去掉 `name_transfer` 键 → `R1_AUDIT_NAME_TRANSFER_MIGRATED` 变 0；重放再写审计 → `R1_AUDIT_COUNT` 变 2 | dev |
| R2 | `bash scripts/verify-3297.sh r2 > docs/evidence/3297/R2-personnel-list.txt 2>&1` | `docs/evidence/3297/R2-personnel-list.txt` | `R2_LIST_ROW_COUNT=1`、`R2_LIST_NAME_IS_ADMIN=1`、`R2_LIST_ROW_IS_SURVIVOR=1`、`R2_SEARCH_ADMIN_NAME_HITS=1`、`R2_SEARCH_PERSONAL_NAME_HITS=0`、`R2_RENAME_REFLECTED=1`、`R2_CASES_PASSED=1` | 全 `1`，`R2_SEARCH_PERSONAL_NAME_HITS=0` | 列表改为读已废止 X 行的姓名 → `R2_RENAME_REFLECTED` 变 0；姓名未转移 → `R2_LIST_NAME_IS_ADMIN` 与 `R2_SEARCH_ADMIN_NAME_HITS` 变 0、`R2_SEARCH_PERSONAL_NAME_HITS` 变 1 | dev |
| R3 | `bash scripts/verify-3297.sh r3 > docs/evidence/3297/R3-iam-mirror.txt 2>&1` | `docs/evidence/3297/R3-iam-mirror.txt` | `R3_IAM_PUT_COUNT=1`、`R3_IAM_PUT_NAME_IS_ADMIN=1`、`R3_MIRROR_ERROR_RETURNED=1`、`R3_LOCAL_NAME_KEPT_ON_MIRROR_FAIL=1`、`R3_REPLAY_MIRROR_RETRIED=1`、`R3_WARNING_TEXT_NEUTRAL=2`、`R3_CASES_PASSED=1` | 全 `1`，`R3_WARNING_TEXT_NEUTRAL=2` | 镜像失败改为只 log 不返回 → `R3_MIRROR_ERROR_RETURNED` 变 0；去掉重放识别 → `R3_REPLAY_MIRROR_RETRIED` 变 0；文案改回「本地」→ `R3_WARNING_TEXT_NEUTRAL` 变 0 | dev |
| R4 | `bash scripts/verify-3297.sh r4 > docs/evidence/3297/R4-docs.txt 2>&1` | `docs/evidence/3297/R4-docs.txt` | `R4_API_MERGE_NAME=1`、`R4_API_PERSONNEL_NAME=1`、`R4_UI_PERSONNEL_NAME=1`、`R4_CASE_ACCOUNT_SELECT_NAME=1` | 全 `1` | 删任何一处文档锚点 → 对应 token 变 0；api.md 只写字段名不写来源 → `R4_API_PERSONNEL_NAME` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3297/R1-name-transfer.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3297/R2-personnel-list.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3297/R3-iam-mirror.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3297/R4-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/handlers/account_merge.go`（姓名转移 + `mergeLocalOutcome` + 审计 `name_transfer` + IAM 镜像）
- `backend/handlers/wechat_bind.go`（同步失败文案中性化，1 行）
- `backend/handlers/user_staff.go`（同步失败文案中性化，1 行）
- `backend/handlers/account_merge_name_3297_test.go`（新增 4 个用例）
- `scripts/verify-3297.sh`（新增证据 runner：r1/r2/r3/r4）
- `docs/spec/api/api.md`（合并语义 #3297 姓名承继 + `name_transfer` + 人员管理姓名来源）
- `docs/spec/ui/ui.md`（人员管理姓名列语义）
- `docs/cases/account-select.md`（#2567 合并语义表新增「姓名（#3297）」行）
- `docs/evidence/3297/plan.md`（本计划）
- `docs/evidence/3297/R1-name-transfer.txt`
- `docs/evidence/3297/R2-personnel-list.txt`
- `docs/evidence/3297/R3-iam-mirror.txt`
- `docs/evidence/3297/R4-docs.txt`
- `docs/evidence/3297/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3297/pre-ready-3297.json`（持久 gate 报告）

### Workload

- Size: L
- Basis: 8 个实现/文档/脚本文件（3 处 handler 小改 + 1 个新测试文件 + 1 个新证据 runner + 3 份文档）+ 4 条证据行；**无迁移**（不新增列）、无新端点/无响应结构变更、无外部依赖（IAM 用 httptest 假服务）；L 由文件数（>5）决定，代码面本身是单函数内的门控写入 + 一个镜像调用
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*


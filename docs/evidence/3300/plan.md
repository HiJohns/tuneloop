## Accepted Plan (Rev 1)

Issue: #3300 — [Sub-task of #3297] S2 绑定/合并链路写组织昵称（停止改写 users.name / 昵称 / IAM 账户名）
Checks-Index: v1

Tags: code:go, doc, api-contract

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,doc,api-contract" --files "backend/handlers/account_merge.go,backend/handlers/user_staff.go,backend/services/display_name.go,backend/handlers/org_nickname_transfer_3300_test.go,docs/cases/account-select.md,docs/spec/api/api.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`。
> 选择器触发 `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`（cap=5）：被丢弃模块统一记 `SKIP:CHECK_NOT_SELECTED`，其硬要求由 `AGENTS.md` 既有规则承载（新逻辑必须可达、展示失败不得静默吞错、无迁移/无新枚举、核心文档单一口径、后端行为必须带测试）。
> 选择器未输出 `WARN:CHECK_UNKNOWN_TAG`（`code:go` / `doc` / `api-contract` 均在 `prompts/checks/index.tsv` 注册）。
> **light 边界**：本轮只读 `gh` / `git fetch|show|log|diff|grep` / `sed` / `awk` / `ls` / `bash scripts/work_deps.sh --list-deps` / `bash scripts/api-endpoint-check.sh`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 在 heavy 结点生成。

## 0. 事实口径（origin/develop `7c04ac400`，只读核对）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 依赖的 S1 仍是待办 | `gh issue view 3299 --json labels` → `status:todo` | 本单 plan 可锁定，但 `/work` 必须等 S1 `status:done` 才开工（`## Dependencies`） |
| S1 契约（本单唯一消费面） | `#3299` 正文「数据模型」「单一解析 owner」 | 表 `tenant_user_profiles(id, tenant_id, user_id, nickname varchar(64), created_at, updated_at)`、唯一键 `(tenant_id, user_id)`；`services.Audience`（`AudienceStaff` / `AudienceCustomer`）、`services.ResolveDisplayName(...)`、`services.LoadTenantNicknames(db, tenantID, userIDs)`。本单**不自建表、不改表、不复制解析优先级** |
| 合并唯一实现 + 4 个入口 | `backend/handlers/account_merge.go:96`（`migrateMergedAccountLocal`）；入口 `wechat_bind.go:382`、`user_staff.go:2942`、`iam_callback.go:231`（均经 `syncMergedAccountLocal`，`account_merge.go:77`），另有 `account_merge_replay.go:160` 直接调用 | 姓名/昵称逻辑只改这一处 → 三个生产入口 + 回调重放 + 运维重放自动一致 |
| shadow 分支**复制**了 X 的姓名/昵称 | `account_merge.go:120-142`（`Name: fromUser.Name` 在 `:125`、`Nickname: fromUser.Nickname` 在 `:126`） | Y 本地无行时新建 shadow 行；复制会让「管理员设定名」经顾客侧 `nickname \|\| name` 泄漏成顾客个人资料（本单删除点） |
| 「Y 本地已存在」分支完全不碰姓名 | `account_merge.go:145-190` | 两条分支行为相反 → 本单把姓名**彻底移出** `users`，两条分支都不再写 |
| 触发谓词已存在且唯一 | `result.Migrated`（`account_merge.go:171-186`，三个 `migrate*` helper 的计数合并）；来源 `iamGrantsOrgStaff`（`account_merge.go:387-420`） | 复用，**禁止**另写第二份「是否授权」判定（#2794 D3 缺陷形态） |
| 创建员工 = `POST /api/users` + 本地单事务 | 路由 `backend/main.go:527`（`SysPermUserCreate`）；handler `backend/handlers/user_staff.go:185`；请求体 `:195-208`（`Name` 必填）；本地事务 `:568-625`（user + site_members / merchant_members / technician_profiles）；响应 `:650-660` | 组织昵称初值写入点 = 同一本地事务；失败即整笔回滚（随后既有 IAM purge） |
| 其它建号入口存在但不在本单 | `backend/handlers/site_member_common.go:125`（`newUserCreateReq`，成员邀请/添加链路）、`iam_proxy.go` 的 IAM 直建 | 见 `## Out of Scope`：这些入口不写初值，展示按 N2 回退个人姓名（与写初值同结果），必要时由 S3 补设 |
| `users.nickname` 仅个人昵称 | `backend/models/models.go:16`（`nickname varchar(64)`） | 本单**不得写**该列（N6） |
| 顾客侧展示口径 | `frontend-mobile/src/pages/Profile.jsx:240`、`frontend-mobile/src/pages-weapp/Profile.jsx:214`（`nickname \|\| name`） | 负例：合并前后 Y 的该拼接结果必须逐字不变 |
| shadow 行的 `users.name` 由 IAM 账户名回填 | `backend/handlers/user_staff.go:1992-2013`（`is_shadow=true` → `updates["name"] = iamUser.Name`，成功后置 `is_shadow=false`） | 删除 shadow 分支的姓名复制后，Y 的姓名由 IAM 账户同步填充（不会长期空） |
| 合并审计唯一写入点 | `account_merge.go:333-385`（`writeAccountMergeAudit`，唯一调用点 `:253`，仅在状态 CAS 胜出时写） | 追加 `org_nickname_transfer` 键；既有键语义不变 |
| 审计 `actor_name` 无测试断言 | `grep -rn 'ActorName' backend --include=*_test.go` → 0 命中 | 允许「空值兜底为组织昵称」的最小改动（见 §1.4 / D6） |
| 合并重放状态比较不含姓名 | `account_merge_replay.go:201-280`（`replayUserState` 只取 role/roles/status/tenant_id/org_id） | 本单不改重放报告结构；重放「无写入」语义不变 |
| 现有测试未断言姓名随合并转移 | `bind_merge_2445_test.go` / `wx_merge_2228_test.go` / `account_merge_2794_test.go` / `account_merge_replay_test.go` 中 `grep -n '\.Name\b'` → 0 命中 | **无需翻转既有断言**；本单新增用例覆盖新语义与负例 |
| 测试库建表清单是显式列表 | `backend/handlers/testfixtures/db.go:21`（`var allTables`） | 新表必须登记（S1 负责）；S1 漏登则本单补登一行，否则 R1–R3 建表失败 |
| 文档锚点 | `docs/cases/account-select.md:314-326`（#2567 合并语义表）、`docs/spec/api/api.md:393-415`（合并行为步骤 + `details` 键清单） | 本单只在这两处追加（S1/S3/S4 各自拥有其它段落） |
| 端点真值 | `POST /api/users`（`main.go:527`）、`GET /api/admin/personnel`（`main.go:381`，S4 读路径，本单不改） | 本单**不新增路由、不改响应结构** |

## 1. 实现设计

### 1.1 新增 `backend/handlers/org_nickname.go`（写侧唯一实现，只有 4 个符号）

```go
const orgNicknameMaxRunes = 64

// truncateRunes 按 rune 截断（varchar(64) 是字符数，不是字节数）。
func truncateRunes(s string, n int) string

// lookupTenantNickname 读该租户下的组织昵称；无行 → ("", nil)。
func lookupTenantNickname(tx *gorm.DB, tenantID, userID string) (string, error)

// upsertTenantNickname 幂等 upsert（唯一键 tenant_id,user_id）。
func upsertTenantNickname(tx *gorm.DB, tenantID, userID, nickname string) error
```

- 访问方式 = **显式列名 raw SQL**（与 S3 `#3301` D5 同口径）：不依赖 S1 的 Go 模型命名，也不复制 S1 的解析优先级（本文件**不含**任何 `name` / `nickname` 优先级判断，只做读写）。
- upsert 语句固定：`INSERT INTO tenant_user_profiles (id, tenant_id, user_id, nickname, created_at, updated_at) VALUES (?,?,?,?, now(), now()) ON CONFLICT (tenant_id, user_id) DO UPDATE SET nickname = EXCLUDED.nickname, updated_at = now()`。
- 失败一律 `fmt.Errorf(...: %w)` 上抛，**禁止** log 后继续（红线：禁止静默吞错）。

### 1.2 `CreateUser`（`POST /api/users`）：同一本地事务写组织昵称初值

在 `user_staff.go:568` 的 `db.Transaction(func(tx *gorm.DB) error { ... })` 内、`tx.Create(&user)` 之后插入：

```go
		// #3297 S2: 组织昵称初值 = 管理员建员工时设定的名字（N5）。
		// 与 users/成员行同一事务：写失败整笔回滚（调用方随后 purge IAM，不留半态）。
		// 落点 = tenant_user_profiles(tenant_id,user_id)；不写 users.name / users.nickname。
		if nickname := truncateRunes(strings.TrimSpace(user.Name), orgNicknameMaxRunes); nickname != "" {
			profileTenant := strings.TrimSpace(user.TenantID)
			if profileTenant == "" || profileTenant == zeroUUID {
				return fmt.Errorf("create user %s: empty tenant for org nickname", user.ID)
			}
			if profileTenant != strings.TrimSpace(tenantID) {
				log.Printf("[CreateUser] #3297 WARN: org nickname tenant differs from request tenant (user=%s user_tenant=%s request_tenant=%s)",
					user.ID, profileTenant, tenantID)
			}
			if err := upsertTenantNickname(tx, profileTenant, user.ID, nickname); err != nil {
				return fmt.Errorf("write initial org nickname for %s: %w", user.ID, err)
			}
		}
```

要点（Review 期逐条核）：

1. **键 = 该用户自己的租户**（`user.TenantID`，即 `merchantOrg`），与 S4 的「按行租户解析」同源；请求租户不同时只 WARN（namespace 管理员代建场景不写错租户，见 D2）。
2. **`users.name` 仍写管理员设定的名字**：那是这个被创建账号自身的账户名（IAM 账户名的本地缓存），不是「组织昵称」；本单只**新增**组织昵称行，不把组织昵称写进 `users.*`（N6 约束的是合并/绑定链路）。
3. **`users.nickname` 不写**（个人昵称，只在顾客场合生效）。
4. **超长（> 64 rune）按 rune 截断 + `log.Printf` WARN**（`varchar(64)` 不截断会 22P02 让整笔创建失败）；个人姓名仍保留全长（D4）。
5. **空租户 → 显式 error**（不回退、不跳过）：让整笔创建回滚并 500，而不是留下无组织昵称的半态。

### 1.3 `migrateMergedAccountLocal`：组织昵称随「员工身份」转移（唯一判定）

在 staff 计数合并完成之后（`account_merge.go:186` 之后）、状态 CAS（`:194`）之前插入：

```go
		// #3297 S2: 组织昵称随员工身份转移 —— 唯一判定复用 result.Migrated > 0
		// （IAM 授权该组织且 staff 行真的跟随）；纯顾客合并 / 未授权不写（fail-closed）。
		// 只写 tenant_user_profiles，不碰 users.name / users.nickname，不调 IAM 改名。
		outcome := mergeLocalOutcome{OrgNicknameTransfer: "none"}
		if result.Migrated > 0 {
			srcTenant := strings.TrimSpace(fromUser.TenantID)
			if srcTenant == "" || srcTenant == zeroUUID {
				log.Printf("[AccountMerge] #3297 WARN: source tenant missing; org nickname not transferred (from=%s)", fromUser.ID)
			} else {
				src, err := lookupTenantNickname(tx, srcTenant, fromUser.ID)
				if err != nil {
					return fmt.Errorf("read source organization nickname for %s: %w", fromUser.ID, err)
				}
				if strings.TrimSpace(src) == "" {
					src = fromUser.Name // 存量员工没有该行 → 回退个人姓名
				}
				src = truncateRunes(strings.TrimSpace(src), orgNicknameMaxRunes)
				if src != "" {
					if err := upsertTenantNickname(tx, srcTenant, toUser.ID, src); err != nil {
						return fmt.Errorf("transfer organization nickname to %s: %w", toUser.ID, err)
					}
					outcome.OrgNickname = src
					outcome.OrgNicknameTransfer = "migrated"
					log.Printf("[AccountMerge] #3297 organization nickname transferred: from=%s to=%s tenant=%s nickname=%q",
						fromUser.ID, toUser.ID, srcTenant, src)
				}
			}
		}
```

要点：

1. **测试口径要求的「X 不变」**：X 的 profile 行既不删也不改（X 已 `obsolete`，不再出现在成员列表）；重放时源值仍可读，upsert 幂等。
2. **源值优先级 = 组织昵称 → `users.name`**（正文明确）；X 的 `users.nickname`（个人昵称）**永不**作为源。
3. **目标 = upsert**：Y 在该租户已有不同的组织昵称时被覆盖（正文「目标：upsert」，与「管理员设定名代表该员工身份」一致，R2 覆盖用例）。
4. **不新增 IAM 调用**：`syncMergedAccountLocal` 签名与行为不变（本单不镜像 IAM 账户名）。
5. **多租户不串号**：只动 `srcTenant` 一个租户的行；X 在其它租户的行保持不变。

### 1.4 审计：`ACCOUNT_MERGE.details.org_nickname_transfer`

- 新增 `type mergeLocalOutcome struct { OrgNicknameTransfer string; OrgNickname string }`（事务闭包外声明、闭包内赋值）。
- `writeAccountMergeAudit` 增加一个 `outcome mergeLocalOutcome` 形参（唯一调用点 `account_merge.go:253`），`details` 追加：
  - `"org_nickname_transfer": outcome.OrgNicknameTransfer`（`migrated` / `none`）
  - 既有键（`from_local` / `staff_transfer` / `iam_authority_orgs` …）**语义与取值不变**。
- `actor_name` 兜底：`actor := strings.TrimSpace(toUser.Name); if actor == "" { actor = outcome.OrgNickname }` —— 删除 shadow 姓名复制后，新建 Y 行的 `name` 为空，若不兜底审计会出现空 actor（观测回归）；有名字时行为完全不变（D6）。
- 写入失败仍为 `fmt.Errorf` → 事务回滚（既有语义）。

### 1.5 删除 shadow 分支的姓名/昵称复制

`account_merge.go:120-142` 的 `models.User{...}` 字面量中删除两行：

```go
-				Name:     fromUser.Name,
-				Nickname: fromUser.Nickname,
```

- `Phone` / `Email` / `TenantID` / `OrgID` 保留（不在本单范围，另见 `## Out of Scope`）。
- 理由（N3 负例）：顾客侧展示是 `nickname || name`；把管理员设定名复制进 Y 的个人资料会把工作场合的姓名泄漏到顾客场景，且跨商户互相覆盖。
- 本单**不新增**任何 `services.UpdateUser` 账户名镜像（Rev 1 §1.2 已作废；`grep -n 'UpdateUser(' backend/handlers/account_merge.go` → 0，确认无需删除历史代码）。

### 1.6 测试（真实 PG 测试库 + 生产入口；新文件 `backend/handlers/org_nickname_transfer_3300_test.go`）

夹具复用：`setupCreateUser2800(t)` / `postCreateUser2800(t, ...)`（`create_user_invite_deferred_2800_test.go:52/170`，生产入口 `POST /api/users` + 假 IAM）、`seedMergeEnv2567(t)`（`account_merge_2567_test.go:44`，X=商户直属员工 / Y=纯顾客）、`iamAuthority2794(...)`（`account_merge_2794_test.go:36`）。

| 用例 | 关键断言（失败即红） |
|---|---|
| `TestCreateStaffOrgNicknameInitial3300` | `POST /api/users`（`name="管理员设定名"`）→ 200；`tenant_user_profiles` 恰 1 行、`tenant_id = users.tenant_id`、`nickname = 管理员设定名`；`users.nickname` 仍为空串 |
| `TestCreateStaffOrgNicknameLongName3300` | `name` = 65 rune → 账号仍创建成功（200），组织昵称 = 前 64 rune（`utf8.RuneCountInString == 64`），`users.name` 保留全长 |
| `TestCreateStaffOrgNicknameRollback3300` | 用测试库临时 `BEFORE INSERT` 触发器让 profile 写入 `RAISE EXCEPTION` → `POST /api/users` 返回 500，且 `users` 无该行、`tenant_user_profiles` 无该行（证明 profile 写在同一事务内，而非事务外只 log） |
| `TestMergeTransfersOrgNickname3300` | X 的 profile = `管理员设定名`；`authority` 授权 → Y 的 profile = `管理员设定名`；X 的 profile 不变、X `status=obsolete`；审计恰 1 条且 `details.org_nickname_transfer=migrated`；**重放**后审计仍 1 条、Y 昵称不变；Y 的 `users.name`/`users.nickname` 与合并前逐字一致 |
| `TestMergeOrgNicknameFallsBackToUserName3300` | X **无** profile 行 → Y 的 profile = X 的 `users.name`（回退断言；若实现直接读 X 的 `users.name` 也通过，但下面的覆盖用例与 `R2_SOURCE_ROW_UNCHANGED` 区分两种来源） |
| `TestMergeOrgNicknameOverwritesTarget3300` | Y 已有该租户 profile `老昵称` → 合并后 = `管理员设定名`（upsert 覆盖） |
| `TestMergeOrgNicknameSkippedWithoutGrant3300` | `authority=nil`（纯顾客合并 / IAM 未授权）→ Y 无 profile 行、审计 `org_nickname_transfer=none`、X 行不变 |
| `TestMergeShadowDoesNotCopyNames3300` | Y 本地**无**行（走 shadow 分支）→ 合并后 Y `users.name == ""` 且 `users.nickname == ""`（证明复制已删除）；Y 的 profile = `管理员设定名`；审计 `actor_name` 非空（兜底生效） |
| `TestBindKeepsAdminNameEndToEnd3300` | 组合链路：`POST /api/users`（写初值）→ `migrateMergedAccountLocal` → 用 S1 解析器：`ResolveDisplayName(AudienceStaff, ...)` = `管理员设定名`、`ResolveDisplayName(AudienceCustomer, ...)` = Y 的个人姓名（`顾客A`，无个人昵称）；X 的 profile 行仍在 |

测试日志用 `T3300_*` 前缀打印语义值，runner 归一为合同 token（`verify_lib_emit` 只接受 `NAME=<整数>`）。

### 1.7 证据 runner `scripts/verify-3300.sh`

- `source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh`；每模式首行 `verify_lib_provenance 3300`，末段 `verify_lib_finish 3300 --dir docs/evidence/3300`（整张合同对账，失败即 `RESULT: FAIL`）。
- 重命令经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host --`（host 锁只包单条命令；缺失时直跑）。
- 环境：`TUNELOOP_TEST_DB=tuneloop_test_3300`、`POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`unset TUNELOOP_TEST_ALLOW_SKIP`（缺库必须红，不得 SKIP）、`PATH` 补 `/usr/local/go/bin`。
- 模式：`r1|r2|r3` = `cd backend && go test ./handlers -run '<selector>' -count=1 -v` + `gtg_verify_log`（零匹配/全 skip 即红，不依赖退出码）；`r4` = 文档锚点 `grep -c` + `bash scripts/api-endpoint-check.sh --check docs/evidence/3300/plan.md`（无 DB/无网络）。
- **对账两遍**：`verify_lib_finish` 校验整张合同，首遍兄弟产物未齐时先红；四模式各跑两遍后四条产物均 `RESULT: PASS`。

### 1.8 文档（只碰正文指定的两处，避免与 S1/S3/S4 段落冲突）

1. `docs/spec/api/api.md`（`POST /api/wechat-bind/merge` 行为段，`393-415`）：
   - 在步骤 4 之后追加一条 **#3297 组织昵称承继**：组织昵称初值来自管理员建员工（`POST /api/users`，同事务写 `tenant_user_profiles`）；合并时把 C 在该商户的组织昵称（缺失回退 C 的 `users.name`）upsert 给 A；触发条件 = C 的员工行真的跟随合并（`Migrated > 0`），纯顾客合并 / IAM 未授权不写；**姓名不再迁移**（不改 `users.name` / `users.nickname`、不镜像 IAM 账户名，新建 shadow 行不再复制姓名/昵称）。
   - 在步骤 6 的 `details` 键清单追加 `org_nickname_transfer`（`migrated` / `none`）。
2. `docs/cases/account-select.md`（`314-326` 的 #2567 语义表）新增一行 **组织昵称（#3297）**：A 继承 C 的管理员设定名作为本商户组织昵称；A 的个人昵称/姓名不变；触发条件同上；审计键 `org_nickname_transfer`。

### 1.9 与兄弟子任务的边界（不重复实现，避免第二份判定）

- **S1**（`#3299`）拥有表/迁移/解析器；本单只读写表、只在 R3 调用解析器。
- **S3**（`#3301`）拥有「管理员编辑组织昵称」写入口；本单不碰 `PUT /api/users/:id`。
- **S4**（`#3302`）拥有展示路径改造；本单不改 `personnel.go` / `repair_service.go` / 前端。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md` 在 `AGENTS.md` §Core Documents 清单内（`docs/cases/account-select.md` 为合并语义权威案例表，非 Core Documents，但必须同步）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | 合并行为步骤（`393-415`）只描述关系迁移 / 缓存三元组 / `roles` 镜像 / 待办关闭 / 审计；`details` 键清单无 `org_nickname_transfer`；未声明「姓名是否迁移」 | 步骤 4 后新增 `#3297 组织昵称承继` 段（含初值来源、触发条件、回退、`姓名不再迁移` 与 shadow 不复制）；步骤 6 `details` 追加 `org_nickname_transfer` | 实现改变了用户可见的合并语义（管理台员工列表的展示名来源），文档不写会让运维/前端继续按「合并会改 `users.name`」的旧口径排障 |
| `docs/cases/account-select.md` | #2567 语义表（`314-326`）只列 C 废止 / A 继承 / 密码 / 审计，无「组织昵称」行 | 新增「组织昵称（#3297）」行 | 该表是合并语义权威；缺行会与实现相反（表里没说，实现却写组织昵称） |

> 与核心文档**无冲突**：不改 `users` 表、不改既有字段语义、不改页面与路由；`api.md` 中 #2794/#2567 既有条文保持不变（本单只追加）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 建员工写组织昵称初值（同一事务）、超长按 rune 截断、写失败整笔回滚 | `backend/handlers/user_staff.go`、`backend/handlers/org_nickname.go` | `bash scripts/verify-3300.sh r1`（生产入口 `POST /api/users`） | 修后干净树 + 真实 PG 测试库；name 正常 / 65 rune / 触发器强制失败三态 | backend（Go test，真实 PG） | `R1_PROFILE_NICKNAME_IS_ADMIN=1`、`R1_PROFILE_TENANT_IS_USER_TENANT=1`、`R1_PROFILE_ROWS=1`、`R1_USERS_NICKNAME_NOT_WRITTEN=1`、`R1_LONG_NAME_TRUNCATED_64=1`、`R1_LONG_NAME_ACCOUNT_CREATED=1`、`R1_ROLLBACK_HTTP_500=1`、`R1_ROLLBACK_USER_ABSENT=1`、`R1_ROLLBACK_PROFILE_ABSENT=1`、`R1_CASES_PASSED=3` | `docs/evidence/3300/R1-create-initial-nickname.txt` |
| R2 合并转移组织昵称（含回退 / 覆盖 / 未授权 / shadow 不复制姓名）+ 审计键 + 重放幂等 | `backend/handlers/account_merge.go`、`backend/handlers/org_nickname.go` | `bash scripts/verify-3300.sh r2`（`migrateMergedAccountLocal`，三个生产入口与回调重放共用） | 修后干净树 + 真实 PG 测试库；授权/未授权、X 有/无 profile 行、Y 有/无行 | backend（Go test，真实 PG） | `R2_TARGET_NICKNAME_IS_ADMIN=1`、`R2_SOURCE_ROW_UNCHANGED=1`、`R2_SOURCE_OBSOLETE=1`、`R2_AUDIT_TRANSFER_MIGRATED=1`、`R2_AUDIT_ROWS_AFTER_FIRST=1`、`R2_AUDIT_ROWS_AFTER_REPLAY=1`、`R2_REPLAY_NICKNAME_STABLE=1`、`R2_FALLBACK_SOURCE_IS_USER_NAME=1`、`R2_OVERWRITES_EXISTING_TARGET=1`、`R2_NO_GRANT_TARGET_ROW_ABSENT=1`、`R2_NO_GRANT_AUDIT_NONE=1`、`R2_SHADOW_TARGET_NAME_EMPTY=1`、`R2_SHADOW_TARGET_NICKNAME_EMPTY=1`、`R2_TARGET_USERS_NAME_UNCHANGED=1`、`R2_TARGET_USERS_NICKNAME_UNCHANGED=1`、`R2_CASES_PASSED=5` | `docs/evidence/3300/R2-merge-transfer.txt` |
| R3 组合链路：建员工 → 合并 → 解析器输出（staff = 管理员设定名 / customer = 个人资料不变） | `backend/handlers/user_staff.go`、`backend/handlers/account_merge.go`、S1 解析器（services 包，只读消费） | `bash scripts/verify-3300.sh r3`（`POST /api/users` + `migrateMergedAccountLocal` + S1 解析器） | 修后干净树 + 真实 PG 测试库；单商户单员工扫码绑定 | backend（Go test，真实 PG） | `R3_STAFF_DISPLAY_IS_ADMIN=1`、`R3_CUSTOMER_DISPLAY_IS_PERSONAL=1`、`R3_SOURCE_ROW_KEPT=1`、`R3_AUDIT_SINGLE_MIGRATED=1`、`R3_USERS_NAME_UNCHANGED=1`、`R3_CASES_PASSED=1` | `docs/evidence/3300/R3-end-to-end.txt` |
| R4 文档口径同步（api.md 合并步骤 + `details` 键；cases 语义表新增行）与端点登记 | `docs/spec/api/api.md`、`docs/cases/account-select.md` | `bash scripts/verify-3300.sh r4` | 修后干净树（静态锚点 + 端点核对） | 文档（仓库内 Markdown） | `R4_API_ORG_NICKNAME_STEP=1`、`R4_API_NO_NAME_MIGRATION=1`、`R4_API_AUDIT_KEY=1`、`R4_CASE_TABLE_ORG_NICKNAME=1`、`R4_ENDPOINT_UNKNOWN=0` | `docs/evidence/3300/R4-docs.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 / R2 / R3 | runtime（Go test，真实 PG） | 生产入口 + 唯一实现 + 解析器；断言读写库内真身与审计行 |
| R4 | static | 文档锚点 `grep -c` + `api-endpoint-check.sh`（仓库真身，无运行时依赖） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `setupCreateUser2800` 世界（tenant/site/operator + 假 IAM）；三次请求：`name=管理员设定名`、`name=<65 rune>`、临时触发器阻断 profile 插入 | `POST /api/users`（`UserStaffHandler.CreateUser`，`SysPermUserCreate` 之外的 handler 本体） | `docs/evidence/3300/R1-create-initial-nickname.txt`（文本：provenance + token + `RESULT:`） |
| R2 | `seedMergeEnv2567`（X=`原员工C` merchant_staff + merchant_members 行；Y=`顾客A` USER，本地行已存在）；另一夹具删掉 Y 本地行走 shadow 分支；X 的 profile 行三态（有 / 无 / 有但 Y 也有） | `migrateMergedAccountLocal`（`wechat-bind/merge`、`/users/me/wx-merge`、`user.account_merged` 回调、重放 CLI 共用的唯一实现） | `docs/evidence/3300/R2-merge-transfer.txt` |
| R3 | `setupCreateUser2800` 创建员工（写初值）→ 在该世界补一个顾客 Y 行与 `merchant_members` | `POST /api/users` → `migrateMergedAccountLocal` → `services.ResolveDisplayName` | `docs/evidence/3300/R3-end-to-end.txt` |
| R4 | 仓库内 `docs/spec/api/api.md` / `docs/cases/account-select.md` 真身 | `bash scripts/verify-3300.sh r4`（静态，无 DB/无网络） | `docs/evidence/3300/R4-docs.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- title/section order：R4 断言 api.md 的 `#3297` 段出现在步骤 4 之后、`org_nickname_transfer` 出现在步骤 6 段落内；cases 表新增行位于 #2567 表内（锚点计数，不比对全文）。
- row count：R1 恰 3 个顶层用例 `--- PASS`；R2 恰 5 个；R3 恰 1 个（`gtg_verify_log` 计数，零匹配/全 skip 即 FAIL）。
- ID set：R1 `{R1_PROFILE_NICKNAME_IS_ADMIN, R1_PROFILE_TENANT_IS_USER_TENANT, R1_PROFILE_ROWS, R1_USERS_NICKNAME_NOT_WRITTEN, R1_LONG_NAME_TRUNCATED_64, R1_LONG_NAME_ACCOUNT_CREATED, R1_ROLLBACK_HTTP_500, R1_ROLLBACK_USER_ABSENT, R1_ROLLBACK_PROFILE_ABSENT, R1_CASES_PASSED}`；R2 `{R2_TARGET_NICKNAME_IS_ADMIN, R2_SOURCE_ROW_UNCHANGED, R2_SOURCE_OBSOLETE, R2_AUDIT_TRANSFER_MIGRATED, R2_AUDIT_ROWS_AFTER_FIRST, R2_AUDIT_ROWS_AFTER_REPLAY, R2_REPLAY_NICKNAME_STABLE, R2_FALLBACK_SOURCE_IS_USER_NAME, R2_OVERWRITES_EXISTING_TARGET, R2_NO_GRANT_TARGET_ROW_ABSENT, R2_NO_GRANT_AUDIT_NONE, R2_SHADOW_TARGET_NAME_EMPTY, R2_SHADOW_TARGET_NICKNAME_EMPTY, R2_TARGET_USERS_NAME_UNCHANGED, R2_TARGET_USERS_NICKNAME_UNCHANGED, R2_CASES_PASSED}`；R3 `{R3_STAFF_DISPLAY_IS_ADMIN, R3_CUSTOMER_DISPLAY_IS_PERSONAL, R3_SOURCE_ROW_KEPT, R3_AUDIT_SINGLE_MIGRATED, R3_USERS_NAME_UNCHANGED, R3_CASES_PASSED}`；R4 `{R4_API_ORG_NICKNAME_STEP, R4_API_NO_NAME_MIGRATION, R4_API_AUDIT_KEY, R4_CASE_TABLE_ORG_NICKNAME, R4_ENDPOINT_UNKNOWN}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_CASES_PASSED` = `--- PASS` 顶层用例数（3）；`R2_CASES_PASSED` = 5；`R3_CASES_PASSED` = 1；`R2_AUDIT_ROWS_AFTER_FIRST` = 首次合并后 `ACCOUNT_MERGE` 行数（1）；`R2_AUDIT_ROWS_AFTER_REPLAY` = 重放后行数（1）；`R4_ENDPOINT_UNKNOWN` = `api-endpoint-check.sh --check` 的 `UNKNOWN`（0）。
- negative：R1 若把 profile 写放到事务外 → `R1_ROLLBACK_USER_ABSENT` 变 0；若写 `users.nickname` → `R1_USERS_NICKNAME_NOT_WRITTEN` 变 0；若按字节截断（65 个 3 字节字符）→ `R1_LONG_NAME_TRUNCATED_64` 变 0。R2 若去掉 `result.Migrated > 0` 门 → `R2_NO_GRANT_TARGET_ROW_ABSENT` 与 `R2_NO_GRANT_AUDIT_NONE` 变 0；若源值直接取 `users.nickname`/不做 upsert → `R2_OVERWRITES_EXISTING_TARGET` 变 0；若恢复 shadow 姓名复制 → `R2_SHADOW_TARGET_NAME_EMPTY` 变 0；若把组织昵称写进 `users.name` → `R2_TARGET_USERS_NAME_UNCHANGED` 变 0。R3 若解析器被绕过（工作场合回退个人昵称/姓名）→ `R3_STAFF_DISPLAY_IS_ADMIN` 变 0。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3300.sh r1 > docs/evidence/3300/R1-create-initial-nickname.txt 2>&1` | `docs/evidence/3300/R1-create-initial-nickname.txt` | `R1_PROFILE_NICKNAME_IS_ADMIN=1`、`R1_PROFILE_TENANT_IS_USER_TENANT=1`、`R1_PROFILE_ROWS=1`、`R1_USERS_NICKNAME_NOT_WRITTEN=1`、`R1_LONG_NAME_TRUNCATED_64=1`、`R1_LONG_NAME_ACCOUNT_CREATED=1`、`R1_ROLLBACK_HTTP_500=1`、`R1_ROLLBACK_USER_ABSENT=1`、`R1_ROLLBACK_PROFILE_ABSENT=1`、`R1_CASES_PASSED=3` | 全 `1`，`R1_PROFILE_ROWS=1`、`R1_CASES_PASSED=3` | profile 写入放到事务外/只 log → `R1_ROLLBACK_USER_ABSENT` 变 0；写 `users.nickname` → `R1_USERS_NICKNAME_NOT_WRITTEN` 变 0；按字节截断 → `R1_LONG_NAME_TRUNCATED_64` 变 0；不写初值 → `R1_PROFILE_NICKNAME_IS_ADMIN` 与 `R1_PROFILE_ROWS` 变 0 | dev |
| R2 | `bash scripts/verify-3300.sh r2 > docs/evidence/3300/R2-merge-transfer.txt 2>&1` | `docs/evidence/3300/R2-merge-transfer.txt` | `R2_TARGET_NICKNAME_IS_ADMIN=1`、`R2_SOURCE_ROW_UNCHANGED=1`、`R2_SOURCE_OBSOLETE=1`、`R2_AUDIT_TRANSFER_MIGRATED=1`、`R2_AUDIT_ROWS_AFTER_FIRST=1`、`R2_AUDIT_ROWS_AFTER_REPLAY=1`、`R2_REPLAY_NICKNAME_STABLE=1`、`R2_FALLBACK_SOURCE_IS_USER_NAME=1`、`R2_OVERWRITES_EXISTING_TARGET=1`、`R2_NO_GRANT_TARGET_ROW_ABSENT=1`、`R2_NO_GRANT_AUDIT_NONE=1`、`R2_SHADOW_TARGET_NAME_EMPTY=1`、`R2_SHADOW_TARGET_NICKNAME_EMPTY=1`、`R2_TARGET_USERS_NAME_UNCHANGED=1`、`R2_TARGET_USERS_NICKNAME_UNCHANGED=1`、`R2_CASES_PASSED=5` | 全 `1`，`R2_AUDIT_ROWS_AFTER_FIRST=1`、`R2_AUDIT_ROWS_AFTER_REPLAY=1`、`R2_CASES_PASSED=5` | 无条件转移（去掉授权门）→ `R2_NO_GRANT_TARGET_ROW_ABSENT` 与 `R2_NO_GRANT_AUDIT_NONE` 变 0；不做 upsert（只在无行时插入）→ `R2_OVERWRITES_EXISTING_TARGET` 变 0；恢复 shadow 姓名复制 → `R2_SHADOW_TARGET_NAME_EMPTY` 变 0；重放重复写审计 → `R2_AUDIT_ROWS_AFTER_REPLAY` 变 2 | dev |
| R3 | `bash scripts/verify-3300.sh r3 > docs/evidence/3300/R3-end-to-end.txt 2>&1` | `docs/evidence/3300/R3-end-to-end.txt` | `R3_STAFF_DISPLAY_IS_ADMIN=1`、`R3_CUSTOMER_DISPLAY_IS_PERSONAL=1`、`R3_SOURCE_ROW_KEPT=1`、`R3_AUDIT_SINGLE_MIGRATED=1`、`R3_USERS_NAME_UNCHANGED=1`、`R3_CASES_PASSED=1` | 全 `1`，`R3_CASES_PASSED=1` | 初值未写 → `R3_STAFF_DISPLAY_IS_ADMIN` 变 0；把管理员设定名写进 `users.name` → `R3_CUSTOMER_DISPLAY_IS_PERSONAL` 与 `R3_USERS_NAME_UNCHANGED` 变 0；删除 X 的 profile 行 → `R3_SOURCE_ROW_KEPT` 变 0 | dev |
| R4 | `bash scripts/verify-3300.sh r4 > docs/evidence/3300/R4-docs.txt 2>&1` | `docs/evidence/3300/R4-docs.txt` | `R4_API_ORG_NICKNAME_STEP=1`、`R4_API_NO_NAME_MIGRATION=1`、`R4_API_AUDIT_KEY=1`、`R4_CASE_TABLE_ORG_NICKNAME=1`、`R4_ENDPOINT_UNKNOWN=0` | 全 `1`，`R4_ENDPOINT_UNKNOWN=0` | 删掉 api.md 的 `#3297` 段 → `R4_API_ORG_NICKNAME_STEP` 变 0；不写「姓名不再迁移」→ `R4_API_NO_NAME_MIGRATION` 变 0；缺 `org_nickname_transfer` → `R4_API_AUDIT_KEY` 变 0；cases 未加行 → `R4_CASE_TABLE_ORG_NICKNAME` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3300/R1-create-initial-nickname.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3300/R2-merge-transfer.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3300/R3-end-to-end.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3300/R4-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① 需求 = `#3300` 正文 + `#3297` comment #3/#4（Owner 2026-12-11 口径）；② 表/解析器契约 = `#3299` 正文（本单不建表、不改表）；③ 代码现状 = `origin/develop` @ `7c04ac400` + §0 行号；④ 路由真值 = `backend/main.go`。
- **差异核对**：开工先 `git fetch origin --prune`；确认 `#3299` 为 `status:done`，并 `git grep -n 'tenant_user_profiles' origin/develop -- backend` 命中 S1 的迁移/模型/`modelsToValidate`/`defaultMigrationArtifacts` 与测试建表清单；S1 未完成或表契约不同（列名 / 唯一键 / `nickname` 长度）→ `plan_gap` 回 Architect，禁止局部补丁或自建表。
- **解析器签名适配**：R3 调用 S1 的 `services.ResolveDisplayName` / `services.LoadTenantNicknames`；若 S1 实际签名与 `#3299` 正文不同（如改结构体入参），**按 S1 的所有权签名调用**并把实际签名写进 Work Summary —— 禁止在本单复制解析优先级；若 S1 未提供解析器或把工作场合回退改成个人昵称 → `plan_gap`。
- **端点口径**：`bash scripts/api-endpoint-check.sh --check docs/evidence/3300/plan.md` 期望 `UNKNOWN=0`（`POST /api/users`、`GET /api/admin/personnel` 均 `OK`）；本单不新增路由、不改响应结构。
- **损坏输入拒绝**：R1–R3 用例若被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红。R1 的触发器注入若创建失败 → 用例 FAIL（不得降级为「跳过回滚断言」），cleanup 用 `t.Cleanup` 删除触发器与函数。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3300/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器在 heavy 上先 `-list` 确认非空（R1 期望 3、R2 期望 5、R3 期望 1 个顶层用例）；测试库 `tuneloop_test_3300` 需可建表（`testfixtures` 会在缺表时重建）。
- **核心文档一致性**：`docs/spec/api/api.md` 在 Core Documents 清单内 → 已在 `## Core Update` 登记；`docs/cases/account-select.md` 一并同步（合并语义权威表）。本单不改 `users` 表、不改页面/路由 → 与核心文档无冲突。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 在 heavy 结点生成。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**（Owner comment #3/#4）：组织昵称只落 `tenant_user_profiles`；本单**停止**写 `users.name` / `users.nickname` / IAM 账户名 | Architect（本单） | `#3297` comment #3 第 2 点 + `#3299` 数据模型（个人昵称 vs 组织昵称分层） | 若 Owner 要求合并改回写 `users.name` → 回 Architect 重写合同（会与 N3 顾客场景冲突），实现期不得自行改方向 |
| D2 初值键 = **用户自己的租户**（`users.tenant_id`，即 `merchantOrg`），请求租户不同只 WARN | Architect（本单） | S4 按「行租户」解析；S3 用调用方 `tid` 写入时在商户上下文下与 `users.tenant_id` 同值，两处一致 | 若 S1 的解析 owner 明确要求「按请求租户」读写 → `plan_gap` 回 Architect（不得两处各写一套键） |
| D3 合并触发 = **复用 `result.Migrated > 0`**，不新增第二份「是否授权」判定 | Architect（本单） | 与 #2794 D3「本地不得高于 IAM」同源；纯顾客合并 / 未授权不得写（R2 负例） | 若发现该计数与「员工身份是否转移」不等价 → `plan_gap` 回 Architect，禁止在本单写第二份组织判定 |
| D4 超长姓名 = **按 rune 截断到 64 + WARN**（不拒绝创建），个人姓名保留全长 | Architect（本单） | 建员工是核心流程：`varchar(64)` 不截断会 22P02 让整笔创建失败 + IAM purge；组织昵称只是展示名，个人姓名不受影响 | 若审计要求「与 S3 一样 400 拒绝」→ 需先回答「旧客户端 100 字姓名能否继续建号」，否则会造成建号失败回归；改口径须回 Architect |
| D5 合并源值 = X 在该租户的组织昵称 → 回退 X 的 `users.name`；**永不用** `users.nickname` | Architect（本单） | 正文范围第 2 条明确；`users.nickname` 是个人昵称（顾客场合），用作工作场合展示名会违反 N2 | 若要求「无组织昵称时不转移」→ 与 N5（保留管理员设定名）冲突，回 Architect |
| D6 审计 `actor_name` 仅在为空时兜底为转移的组织昵称 | Architect（本单） | 删除 shadow 姓名复制后新建 Y 的 `name` 为空；不兜底会出现空 actor（观测回归）。有名字时行为不变（既有测试无 `ActorName` 断言） | 若审计要求审计 actor 恒为个人姓名 → 需先在 shadow 创建路径补数据源，另立 Issue |
| D7 shadow 分支只删除 `Name` / `Nickname` 复制，保留 `Phone` / `Email` / 租户/组织 | Architect（本单） | 正文只要求删除姓名/昵称复制；电话/邮箱影响登录兜底，不在本单证据面 | 若审计要求一并删除 → 需评估 `users.phone` 唯一性与登录兜底，另立 Issue |
| D8 `POST /api/users` 仍写 `users.name` = 管理员设定名 | Architect（本单） | 那是被创建账号自身的账户名（IAM 账户名缓存），与「组织昵称」是两个概念；N6 约束的是合并/绑定链路 | 若 Owner 要求建号也不写 `users.name` → 会破坏 IAM 账户名一致性，回 Architect 重设计 |
| D9 历史已合并账户不回溯补组织昵称 | Architect（本单） | 触发判定必须复用 `Migrated > 0`，历史合并重放时计数为 0；强行回溯等于第二份判定（D3 禁止），且历史管理员设定名已不可恢复 | 若 Owner 要求回溯 → 需单独的数据修复方案（S3 手工设定或一次性运维脚本 + 独立 Issue），不在本单 |
| D10 全量回归归属：子任务只跑定向用例（runner 内 `-run`）；父任务 `#3297` 在 4 个子任务完成后承担一次全量 gate | Architect（本单） | `#3297` 拆分计划 Rev 3 + `AGENTS.md` 子任务 gate 规则（`E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`） | 若合同行出现全量套件 → plan-lint 直接红；需要全量证据时引用父/批次 gate 产物 |

## Dependencies

- #3299

依赖契约（开工前核对，S1 未满足即 HOLD，不得局部补丁或自建表）：S1 必须已 `status:done`，并提供 `tenant_user_profiles` 表（唯一键 `(tenant_id, user_id)`、`nickname varchar(64)`）、migration up/down、`modelsToValidate` / `defaultMigrationArtifacts` 登记、测试建表清单登记，以及 `services.Audience` / `ResolveDisplayName` / `LoadTenantNicknames`。表契约或解析器签名不同 → `plan_gap` 回 Architect。

## Out of Scope

- **展示路径改造**（人员管理列表/详情、工单、订单、日志、导出、通知）：全部归 S4（`#3302`）。
- **管理入口编辑组织昵称**（`PUT /api/users/:id` 的 `org_nickname`）：归 S3（`#3301`）。
- **表 / 迁移 / 解析器实现**：归 S1（`#3299`）；本单不建表、不改表、不写解析优先级。
- **其它建号入口**（成员邀请/添加、IAM 直建）：不写组织昵称初值；按 N2 展示回退 `users.name`，结果与写初值一致，需要时由 S3 补设。
- **历史已合并账户的组织昵称回溯**：见 D9。
- **shadow 行的 `Phone` / `Email` 复制**：见 D7。
- **IAM / beaconiam 合并引擎**（合并方向、关系迁移、角色冲突）：仍由 IAM 负责；本单不新增 IAM 调用、不镜像账户名。
- **移动端确认页文案**（`describeMergeTarget` 的「原员工：{C 姓名}」）：保持现状。
- **实名认证「姓名 ↔ 身份证」核对**：已另立 `#3298`。
- **全量 `go test` 作为合同行**：见 D10。

## Files（变更文件清单）

- `backend/handlers/org_nickname.go`（新增：`truncateRunes` / `lookupTenantNickname` / `upsertTenantNickname`，写侧唯一实现）
- `backend/handlers/user_staff.go`（`CreateUser` 本地事务内写组织昵称初值）
- `backend/handlers/account_merge.go`（合并转移组织昵称 + 审计 `org_nickname_transfer` + 删除 shadow 姓名/昵称复制 + `actor_name` 兜底）
- `backend/handlers/org_nickname_transfer_3300_test.go`（新增：R1 三条 + R2 五条 + R3 一条用例）
- `backend/handlers/testfixtures/db.go`（**仅当** S1 未登记测试建表时补 `&models.TenantUserProfile{}` 一行）
- `scripts/verify-3300.sh`（新增证据 runner：r1/r2/r3/r4）
- `docs/spec/api/api.md`（合并步骤追加 `#3297 组织昵称承继` + `details` 键 `org_nickname_transfer`）
- `docs/cases/account-select.md`（#2567 合并语义表新增「组织昵称（#3297）」行）
- `docs/evidence/3300/plan.md`（本计划快照）
- `docs/evidence/3300/R1-create-initial-nickname.txt`
- `docs/evidence/3300/R2-merge-transfer.txt`
- `docs/evidence/3300/R3-end-to-end.txt`
- `docs/evidence/3300/R4-docs.txt`
- `docs/evidence/3300/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3300/pre-ready-3300.json`（持久 gate 报告）

### Workload

- Size: L
- Basis: 4 个实现文件（1 个新增 helper + 2 处 handler 改动 + 1 个测试文件）+ 2 份文档 + 1 个证据 runner + 证据产物；两条链路（建号事务 / 合并事务）各自需要正例 + 负例（回滚、未授权、shadow 不复制），并需消费 S1 解析器做组合验证；L 由文件数（>5）与「事务边界 + 授权门 + 幂等」三处一致性要求决定
- Confidence: medium（依赖 `#3299` 的表与解析器签名；R1 的回滚用例用测试库临时触发器注入失败，需在 heavy 结点实测触发器创建权限）

## 执行顺序（/work）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3300 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`，且 `#3299` 为 `status:done`（否则按依赖 HOLD）；核对 `tenant_user_profiles` 已登记在 `modelsToValidate`、`defaultMigrationArtifacts` 与测试建表清单。
1. 新增 `backend/handlers/org_nickname.go`（§1.1）；改 `user_staff.go`（§1.2）与 `account_merge.go`（§1.3–1.5）；`cd backend && go build ./...` 编译冒烟。
2. 新增 `backend/handlers/org_nickname_transfer_3300_test.go`（§1.6）；先 `cd backend && go test ./handlers -list 'Test(CreateStaffOrgNickname|MergeTransfersOrgNickname|MergeOrgNickname|MergeShadowDoesNotCopyNames|BindKeepsAdminNameEndToEnd)'` 确认选择器非空，再跑定向用例。
3. 改两份文档（§1.8）；写 `scripts/verify-3300.sh`（§1.7），token 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3300/plan.md --checklist` 抄写，禁止手打。
4. 生成证据：`for r in r1 r2 r3 r4; do bash scripts/verify-3300.sh $r > docs/evidence/3300/<artifact> 2>&1; done`（首遍允许 FAIL）→ **整体再跑一遍**，四条产物均须 `RESULT: PASS`。
5. 写 `docs/evidence/3300/evidence.json`（4 行 `pass=true`，`dirty=false`，`commit`=本轮 fix commit）。
6. 提交 fix commit 后**重跑第 4 步**（证据必须 post-fix，产物首行 `# commit=<fix>`）。
7. `~/.config/opencode/scripts/pre-ready-check.sh 3300`（子任务：P5 全量由父任务 `#3297` 承担，合同行只跑 `-run` 定向用例）→ `exit 0` 后 `status:ready`。

*Model: deepseek/deepseek-flash*


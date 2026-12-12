## Accepted Plan (Rev 3)

Issue: #3299 — [Sub-task of #3297] S1 组织昵称数据模型 + 展示名解析单一 owner
Checks-Index: v1

Tags: code:go, migration, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,migration,doc" --files "backend/models/models.go,backend/services/display_name.go,backend/database/db.go,backend/database/migrations/20261212001_tenant_user_profiles_3299.up.sql,backend/database/migrations/20261212001_tenant_user_profiles_3299.down.sql,docs/spec/api/api.md,docs/spec/ui/ui.md,scripts/verify-3299.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `import-removal`。
> 选择器触发 `WARN:CHECK_CAP dropped=...`（cap=5）：被丢弃的 `db-migration-check` / `migration-audit` / `reachability` / `silent-error-check` / `test-and-audit-card` / `core-doc-check` / `core-update-audit` / `design-doc-coverage` / `contract-check` / `external-api-check` / `e2e-replay-assertion` / `replay-equivalence` / `multi-node-collaboration` 记为 `SKIP:CHECK_NOT_SELECTED`，其要求由 AGENTS.md 既有硬规则承载（迁移 up/down 成对 + `modelsToValidate` / `defaultMigrationArtifacts` 登记、后端行为必须带测试、新逻辑必须可达、禁止静默吞错、核心文档 Core Update、共享契约单一 owner）。
> `enum-validation` 经内容判定**不适用**：本单新增的两个字符串常量 `staff` / `customer` 是 `services.Audience` 的**新建枚举**（定义在本单，不是既有业务状态取值），取值集合由 R1 用例表固定，不与任何既有状态机交叉；记 `SKIP:NOT_APPLICABLE enum-validation`（详见 §1.4 的枚举说明）。
> `import-removal` 经内容判定**不适用**（无文件搬移 / 模块合并 / import 删除），记 `SKIP:NOT_APPLICABLE import-removal`。
> 选择器无 `WARN:CHECK_UNKNOWN_TAG`（`code:go` / `migration` / `doc` 均为 `index.tsv` 已注册标签）。
> **light 边界**：本轮只读 `gh` / `git show|grep|log` / `grep` / `sed` / `ls` / `wc` / `bash scripts/select-checks.sh --list` / `bash ~/.config/opencode/scripts/work_deps.sh --list-deps`；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R1–R3）由 `/work` 的 runner 在 heavy 节点生成。
> **子任务边界**：本单是 `#3297`（`[Task] Employee binding keeps admin-assigned display name`）的 S1 foundation，按 `## Split Plan (Rev 3)` 只交付「数据模型 + 唯一解析 owner + 契约文档」；S2 `#3300` / S3 `#3301` / S4 `#3302` 只消费，不在本单实现。拓扑：S1（本单）无前置依赖，是 S2 / S3 / S4 的 foundation。

### Rev 3 变更（`plan_gap` 收口：迁移版本号与 develop 已合并迁移重号 → 整目录重复迁移）

来源：#3299 comment #7「## Plan Gap: 迁移版本 `20261211001` 与 develop 已合并的 #3328 重号」（`root_cause: plan_gap`；Round 1 Audit comment #6 的 Bug 1 同时给出运行期后果）。

**根因**：Rev 1 撰写时（`origin/develop` @ `7c04ac400`）迁移目录最大版本是 `20261209001`，计划据此取「下一个空号 `20261211001`」。但 `20261211001_face_capture_pending_per_kind_3328.{up,down}.sql` 已于 2026-12-11T15:22Z 合入 `origin/develop`，且已在本分支 base（`32f796d99`）内；Rev 2 只修了列数（5→6），**没有复核版本号**，于是实现严格照计划落地成同号迁移（feature commit `94455a763`，Round 1 audit 记的 fix commit 为 `e93110f3a`；`git log --oneline --diff-filter=A -- backend/database/migrations/20261211001_tenant_user_profiles_3299.up.sql` → `94455a763`）。这是**计划输入过期**，不是实现偏离。

**运行期后果（可复现代码路径）**：`backend/database/db.go:349` 用 `migrate.NewWithDatabaseInstance("file://database/migrations", …)`；`source/file` 驱动 `Open` → 内嵌 `iofs.PartialDriver.Init`（`github.com/golang-migrate/migrate/v4@v4.19.1/source/file/file.go:34`）→ `source.Migrations.Append`（`source/migration.go:47-53`）对同 `(version, direction)` 第二次 Append 返回 `false` → `Init` 返回 `source.ErrDuplicateMigration` → 应用启动直接失败。该缺陷**不依赖合并即成立**（分支自带），也不是「只有 docs 行」的问题。

| 位置 | Rev 2 | Rev 3 | 依据 |
|------|-------|-------|------|
| §0.2 事实表「最新迁移版本」行 | `20261209001_site_type_enum_3256` | `origin/develop` 现最大版本 = `20261211002_data_migration_ledger_3308`（`20261211001` = `#3328` 已占用）；并写入「**开工前现场复核版本号**」纪律 | `git ls-tree --name-only origin/develop backend/database/migrations/ \| sed 's#.*/##' \| grep -oE '^[0-9]+' \| sort -n \| uniq \| tail -3` → `20261209001 / 20261211001 / 20261211002` |
| §1.2 迁移文件名 | `20261211001_tenant_user_profiles_3299.{up,down}.sql` | `20261212001_tenant_user_profiles_3299.{up,down}.sql`（**rename**，DDL 逐字不变） | 见下方「版本号选型」 |
| §1.3 `defaultMigrationArtifacts` | `{20261211001, "tenant_user_profiles", "", …}` | `{20261212001, "tenant_user_profiles", "", …}` | 与 `### 0.2` 迁移真身同号 |
| §1.5 第 2 项 / 测试常量 | `tenantUserProfilesMigration3299 = "20261211001_tenant_user_profiles_3299"`；`MigrationArtifactRegisteredForTest(20261211001, …)` | 常量与断言版本同步为 `20261212001…` / `20261212001` | 同上 |
| §1.5 第 2 项（新增用例） | 无「整目录版本唯一」断言 | 新增 `TestMigrationVersionsUnique3299`：用**与生产同一条解析路径**（`iofs.PartialDriver.Init` → `source.DefaultParse` → `source.Migrations.Append`）打开真实 `backend/database/migrations`，任一 `(version, direction)` 重复即 FAIL；并断言本单版本 up/down 两向可读 | 生产失败面 = `ErrDuplicateMigration`（见上）；`R3` 原用例只读**本单自己**的迁移文件，对「同号」是盲的（Audit comment #6 §AC R3） |
| `## Verification Matrix` R3 行 | 10 token / 用例数 2 | 新增 `R3_VERSIONS_UNIQUE`、`R3_VERSION_ABOVE_DEVELOP`；用例数 3；文件列改为新路径 | 唯一性用例 + 跨分支版本领先性 |
| `## G0 Golden Acceptance` R3 行 | fixture = 一次性 scratch schema + 本单迁移真身 | fixture 追加「**整目录**迁移文件真身」；entry 追加 `iofs` 解析路径 | 同 R3 |
| `## Evidence Contract` R3 行 | 断言 10 个 / 用例数 2 | 断言 12 个 / 用例数 3；负例补「保留同号迁移 → `R3_VERSIONS_UNIQUE` 判 0 且用例 FAIL」「版本 ≤ develop 最大版本 → `R3_VERSION_ABOVE_DEVELOP` 判 0」 | 同上 |
| `### Files` | 两条 `20261211001_*` 路径 | 新增两条 `20261212001_*` 路径，并保留两条 `20261211001_*` 路径标注「rename 删除」，供 `pre-ready` P6 逐字放行 | P6 按 `git diff --name-only origin/develop..HEAD` 逐字比对，rename = 删旧 + 增新 |

#### 版本号选型（Architect 决定，含 plan_delta 的偏离说明）

**采用 `20261212001`**（`YYYYMMDD+3位序号`，2026-12-12）：

1. **必须严格大于 develop 现最大版本**：`20261212001 > 20261211002`。若取 ≤ develop 最大值，任何已跑过更高版本的库（预生产/生产/开发）在 `m.Up()` 时都会**跳过**本迁移 → 表缺失 → `modelsToValidate` 启动 FATAL（与 #1986/#1913 同类停机面），比同号冲突更隐蔽。
2. **全仓远端零占用（plan 时点实测）**：`for ref in $(git for-each-ref --format='%(refname:short)' refs/remotes | grep -v HEAD); do git ls-tree --name-only "$ref" backend/database/migrations/ | sed 's#.*/##' | grep -E '^2026121[2-9]'; done | sort -u` → **空**（无任何分支使用 `20261212xxx`）。
3. **偏离 plan_delta 的 `20261211003` 的理由**：#3308 的 D8 已把「顺延到下一个空号（develop max+1）」写成纪律（`backend/database/db.go` 的 `defaultMigrationArtifacts` 注释：「版本 20261211001 已被 #3328 占用，本单按 Decision Lock D8 顺延到下一个空号」）——**所有**遵循该纪律的在飞计划都会各自算出 `003`，这是当前**竞争最激烈**的槽位（与 #3328/#3299 都落到 `001` 是同一失效模式）；`20261212001` 按「版本日期 = 创建日期」的既有约定（`20261209001` / `20261211001` / `20261211002` 均与当日日期一致）取了另一条不重叠的号段。
4. **残余风险由断言兜住，不靠人肉记忆**：`R3_VERSIONS_UNIQUE` 抓「分支内已同号」（含合并 develop 后暴露的情况），`R3_VERSION_ABOVE_DEVELOP` 抓「版本没跑在 develop 前面」。任一为 0 → R3 该行 FAIL，不进入 ready。


### Rev 2 变更（`plan_gap` 收口：`R3_UP_COLUMNS` 5 → 6）— 历史记录，已并入 Rev 3

来源：#3299 comment「## Plan Gap: R3_UP_COLUMNS 期望值（5）与计划自身 DDL（6 列）矛盾」（`root_cause: plan_gap`，实测 `expected: int(5) / actual: int64(6)`）。

| 位置 | Rev 1 | Rev 2 | 依据 |
|------|-------|-------|------|
| §1.5 第 2 项 | 「断言表/5 列」 | 「断言表恰 6 列（列名集合 `{id, tenant_id, user_id, nickname, created_at, updated_at}`）」 | 本计划 §1.2 的 up DDL 建 6 列、§1.1 模型 6 字段 |
| `## Verification Matrix` R3 | 「up 建表（5 列）」/ 该 token 取 5 | 「up 建表（6 列）」/ 该 token 取 6 | Issue 正文「数据模型」= 6 列；S2 `#3300` 消费契约同为 6 列 |
| `## G0 Golden Acceptance` derived values | 「该表列数（5）」 | 「该表列数（6）」 | 同上 |
| `## Evidence Contract` R3（断言 / 期望值 / 负例） | 该 token 取 5 | 该 token 取 6；负例补「删任一列 → 5 → 该行 FAIL」 | 同上 |

其余契约（`R3_UNIQUE_INDEX` / `R3_UNIQUE_ENFORCED` / `R3_UP_TWICE_IDEMPOTENT` / `R3_DOWN_DROPS` / `R3_UP_AFTER_DOWN` / 三处登记，以及 R1 / R2 / R4 全部 token）**不变**。

`/work` 对齐动作（不是放宽断言）：把 `backend/database/tenant_user_profiles_3299_test.go` 的列数期望由 `5` 改为 `6`（列名集合仍逐字断言）；期望值仍由 `information_schema.columns`（`table_schema = current_schema()`）精确计数，删/加任一列即判红。

## 0. 需求与事实口径（只读核对，`origin/develop` @ `592883227`）

### 0.1 需求来源（Owner 2026-12-11 需求变更，覆盖原 Rev 1/Rev 2）

| # | 需求 | 来源 |
|---|------|------|
| N1 | 昵称拆两层：**个人昵称**（`users.nickname`，仅顾客场合）/ **组织昵称**（用户 × 租户，商户设定） | #3297 comment #3 |
| N2 | 工作场合 = 组织昵称，未设则**个人姓名**（`users.name`），**不回退个人昵称** | #3297 comment #4 |
| N3 | 顾客场合 = 个人昵称 → 无昵称则个人姓名；**即使该商户给他设了组织昵称** | #3297 comment #3/#4 |
| N4 | 多商户互不影响（X 设「B」、Y 设「C」） | #3297 comment #3 |
| N5 | 「管理员创建员工账号时设定的名字」= 该商户**组织昵称初值**（S2 落库，本单只提供承载） | #3297 comment #3 |
| N7 | 解析函数**单一 owner**，禁止各 handler 各写一份 `nickname \|\| name` | #3297 comment #3 第 3 点 |
| N10 | 文档同步 `api.md` / `ui.md`，标注 `[Core Update Required]` | #3297 comment #3 第 7 点 |
| — | 实名认证「姓名 ↔ 身份证」核对另立 **#3298**，不进本单 | #3297 comment #4 |

### 0.2 代码事实（可复现）

| 事实 | 位置（`origin/develop`） | 对本单的意义 |
|---|---|---|
| `users.nickname` 是个人昵称的唯一存储（`varchar(64)`） | `backend/models/models.go:16`；migration `20260713001_add_user_nickname.up.sql` | 组织昵称必须另立存储，禁止复用该列 |
| 全仓无「租户级用户资料」表/列 | `git grep -n 'tenant_user_profiles\|org_nickname\|DisplayName' origin/develop -- backend` → 0 命中（唯一命中是 `api.go:1287` 的历史注释） | 本单是新建表，无既有实现冲突 |
| 现有租户域成员表 | `backend/models/models.go:1078`（`SiteMember`）、`:1166`（`MerchantMember`，`TableName() = merchant_members`） | 成员行表达「关系」，不承载昵称：挂上去会出现多网点多值歧义 |
| JWT `tid` = **商户 org**（`merchants.tenant_id` 才是命名空间 org） | `backend/handlers/user_staff.go:252-257`（`merchantOrg := tenantID`，注释 #2367 明确两者区别）；`backend/middleware/iam.go:469`（`GetTenantID`） | 组织昵称的 `tenant_id` 隔离维度必须与 `users.tenant_id` / JWT `tid` 同域（同一商户一个值），否则多商户会串号 |
| 人员管理列表姓名 = `users.name` | `backend/handlers/personnel.go:453`（`assemblePersonnel` 的 `Name: u.Name`） | 本单不改读路径（S4 负责）；解析器是 S4 的消费面 |
| 后端现存「工作场合回退到个人昵称」实现（与新口径相反） | `backend/handlers/repair_service.go:426-432`（`n := u.Name; if n == "" { n = u.Nickname }`） | 必须收敛到解析器；收敛动作在 S4，本单只提供唯一的正确实现并锁死优先级 |
| 顾客侧展示已是「个人昵称优先」 | `frontend-mobile/src/pages/Profile.jsx:240`（`nickname \|\| name \|\| username`） | 与 N3 一致，本单不动前端 |
| 启动 schema 校验清单 / 工件断言 | `backend/database/db.go:675`（`modelsToValidate`，末条 `:761`）、`:497`（`defaultMigrationArtifacts` 末条）；测试用访问器 `:765` / `:771` | 新表必须两处登记，否则启动 FATAL / 快照漂移静默 |
| 最新迁移版本 = `20261211002_data_migration_ledger_3308`（`20261211001` = `#3328` 已占用；目录 419 文件） | `backend/database/migrations/`（`git ls-tree --name-only origin/develop backend/database/migrations/ \| sed 's#.*/##' \| grep -oE '^[0-9]+' \| sort -n \| uniq \| tail -3` → `20261209001 / 20261211001 / 20261211002`） | 本单迁移版本取 `20261212001`（`YYYYMMDD+3位序号`，**严格大于 develop 最大版本**，且全仓远端零占用）。**Rev 3 修订**：Rev 1/Rev 2 取 `20261211001` 已被 `#3328` 占用（同号 → 启动 FATAL，见 `### Rev 3 变更`） |
| 迁移 `(version, direction)` 唯一性是启动前置 | `backend/database/db.go:349`（`migrate.NewWithDatabaseInstance("file://database/migrations", …)`）→ `source/file/file.go:34` `Init` → `source/iofs/iofs.go:63-83` `source.Migrations.Append` → 重复返回 `false` → `source.ErrDuplicateMigration`（v4.19.1） | R3 必须断言**整目录**唯一，而不是只验本单自己的文件；同时断言本单版本 > develop 最大版本（否则 `m.Up()` 会跳过本迁移 → 表缺失 FATAL） |
| handlers 测试模板 = AutoMigrate(`allTestModels`) + 迁移链重放 | `backend/handlers/main_test.go:81-133`（模型清单）、`:160-200`（模板构建）；`backend/handlers/testfixtures/template.go:140-176`（模板指纹含迁移链） | 新迁移会自动进模板；但 `testfixtures.allTables`（`backend/handlers/testfixtures/db.go:21`）驱动的**独立 schema** 测试需要显式登记，S2/S3 依赖该登记 |
| services 层已有真实 PG 测试入口 | `backend/services/testdb_2949_test.go:125`（`ensureServiceTestDB2949`，缺库即 Fatal 不 skip） | R2 用它取真实 PG 句柄，再 `AutoMigrate` 本单模型 |

## 1. 变更设计

### 1.1 `backend/models/models.go` — 新增 `TenantUserProfile`（表 `tenant_user_profiles`）

追加到文件末尾（`PCSession` 之后，`:1545`）：

```go
// TenantUserProfile (#3299) 是「用户 × 租户」的组织昵称：商户为该用户设定的展示名。
// 工作场合展示 = 组织昵称 → 个人姓名；顾客场合不读本表（个人昵称优先）。
// 唯一键 (tenant_id, user_id) → 单用户在同一商户只有一行，写入即 upsert。
type TenantUserProfile struct {
	ID        string    `gorm:"type:uuid;primaryKey;default:gen_random_uuid()" json:"id"`
	TenantID  string    `gorm:"type:uuid;not null;uniqueIndex:idx_tenant_user_profiles_tenant_user" json:"tenant_id"`
	UserID    string    `gorm:"type:uuid;not null;uniqueIndex:idx_tenant_user_profiles_tenant_user" json:"user_id"`
	Nickname  string    `gorm:"type:varchar(64);not null;default:''" json:"nickname"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}
```

选型（Architect 已锁定，见 `## Decision Lock` D2）：不挂 `site_members`（同一用户可属多网点 → 多值歧义）、不复用 `merchant_members`（平台员工 / 仅网点成员无该行）；成员关系被清理不影响已设昵称。

### 1.2 新增迁移 `backend/database/migrations/20261212001_tenant_user_profiles_3299.{up,down}.sql`

> **Rev 3**：文件名/版本号由 `20261211001` 改为 `20261212001`（**rename，DDL 逐字不变**）。分支上已存在的 `20261211001_tenant_user_profiles_3299.{up,down}.sql` 必须 `git mv` 到新名（不是复制），确保目录内不再有同号文件。`20261212001` 的选型依据见 `### Rev 3 变更` §版本号选型；开工前复核命令见 §2 步骤 0。

`up`（幂等，供 #2342 的 M1-via-shim 重放；不使用 FK，与 `iam_orphan_records` 等既有表一致）：

```sql
-- #3299: 组织昵称（用户 × 租户）。工作场合展示 = 组织昵称 → 个人姓名（users.name）；
-- 顾客场合不读本表（个人昵称 users.nickname 优先）。商户设定，跨商户互不影响。
CREATE TABLE IF NOT EXISTS tenant_user_profiles (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id  UUID NOT NULL,
    user_id    UUID NOT NULL,
    nickname   VARCHAR(64) NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_tenant_user_profiles_tenant_user
    ON tenant_user_profiles (tenant_id, user_id);

COMMENT ON TABLE tenant_user_profiles IS
    '#3299 组织昵称：商户为该用户设定的展示名（唯一键 tenant_id+user_id）';
COMMENT ON COLUMN tenant_user_profiles.nickname IS
    '组织昵称（≤64）；'' 空串 = 未设，展示时回退 users.name';
```

`down`：`DROP TABLE IF EXISTS tenant_user_profiles;`（`CREATE ... IF NOT EXISTS` 保证二次 up 幂等）。

### 1.3 `backend/database/db.go` — 启动校验与工件断言登记（AGENTS.md 迁移纪律，缺一即漏）

1. `defaultMigrationArtifacts`（末条 `:497` 之后）追加：
   `{20261212001, "tenant_user_profiles", "", "组织昵称表（#3299）"},`
2. `modelsToValidate`（末条 `:761` 之后）追加：
   `&models.TenantUserProfile{}, // #3299: 组织昵称（20261212001 migration）`

### 1.4 新增 `backend/services/display_name.go` — 展示名解析的**唯一 owner**

```go
package services

// #3299: 展示名解析（个人昵称 / 组织昵称 / 个人姓名）的唯一实现。
//
// 口径（Owner 2026-12-11，#3297 comment #3/#4）：
//   AudienceStaff    -> 组织昵称 -> 个人姓名(users.name) -> 用户名
//   AudienceCustomer -> 个人昵称(users.nickname) -> 个人姓名 -> 用户名
// 工作场合永不显示个人昵称；顾客场合永不显示组织昵称（即使该商户已设）。
// 受众由调用方**显式声明**：禁止用「有没有 tenant_id」推断（顾客在商户内看自己
// 订单就是有租户上下文但必须横顾客口径）。
// 任何 handler 不得再自写 `nickname || name`。

import (
	"context"
	"fmt"
	"strings"

	"gorm.io/gorm"

	"tuneloop-backend/database"
	"tuneloop-backend/models"
)

// Audience 是展示受众（新建枚举，取值固定为下面两个）。
type Audience string

const (
	AudienceStaff    Audience = "staff"    // 有租户上下文的工作场合
	AudienceCustomer Audience = "customer" // 顾客自身视角
)

// ResolveDisplayName 是唯一的解析入口；空值逐级回退，最终可能返回 ""（调用方决定占位）。
func ResolveDisplayName(user models.User, orgNickname string, audience Audience) string {
	// 未声明/未知受众一律按顾客口径（fail-safe）：宁可少显示组织昵称，
	// 也不能把商户设定的昵称泄漏到顾客场合（N3）。
	if audience == AudienceStaff {
		if v := strings.TrimSpace(orgNickname); v != "" { return v }
		if v := strings.TrimSpace(user.Name); v != "" { return v }
		return strings.TrimSpace(user.Username)
	}
	if v := strings.TrimSpace(user.Nickname); v != "" { return v }
	if v := strings.TrimSpace(user.Name); v != "" { return v }
	return strings.TrimSpace(user.Username)
}

// LoadTenantNicknames 批量装载某租户的组织昵称（列表禁止 N+1）。
// tenantID 为空 / userIDs 为空 → 空 map + nil error（不查库）；空串昵称不放入 map
// （空串 = 未设，与 migration DEFAULT '' 同义）。
func LoadTenantNicknames(db *gorm.DB, tenantID string, userIDs []string) (map[string]string, error) { ... }
```

`LoadTenantNicknames` 实现要点：
1. `tenantID` / `userIDs` 先 `TrimSpace`、去空、去重保序；两者任一为空 → 返回空 map、`nil`（空入参不产生 SQL）。
2. 查询一律经 `database.IdentityCtx(context.Background())` 关闭自动 tenant scope，`WHERE tenant_id = ? AND user_id IN ?` 把隔离维度**显式**写在谓词里（避免调用方 ctx 缺 tid 时静默查空 / 串号）。
3. 错误必须返回（`fmt.Errorf("load tenant nicknames (tenant=%s): %w", ...)`），禁止只 log。

### 1.5 测试

1. **新增 `backend/services/display_name_3299_test.go`**
   - `TestResolveDisplayNameMatrix3299`：表驱动，**恰好 12 个用例**（枚举见下表），每个用例断言语义值，并 `t.Logf("T3299_ROW_%d=%s", i, got)` 便于 runner 归一。
   - `TestResolveDisplayNameAudienceFailSafe3299`：零值/未知 `Audience`（`""`、`"admin"`）在「组织昵称 + 个人昵称都有」时返回个人昵称（组织昵称不泄漏）。
   - `TestLoadTenantNicknames3299`：真实 PG（`ensureServiceTestDB2949(t)` + `db.AutoMigrate(&models.TenantUserProfile{})`，`t.Cleanup` 清理本用例 tenant），断言批量装载、租户隔离、空串忽略、去重幂等、空入参不查库。

   | 用例 | audience | orgNickname | user.Nickname | user.Name | user.Username | 期望 | 语义 |
   |---|---|---|---|---|---|---|---|
   | 1 | staff | `组织昵称B` | `` | `个人姓名` | `u1` | `组织昵称B` | 组织昵称优先 |
   | 2 | staff | `` | `` | `个人姓名` | `u1` | `个人姓名` | 工作场合回退个人姓名 |
   | 3 | staff | `` | `` | `` | `u1` | `u1` | 用户名兜底 |
   | 4 | staff | `` | `` | `` | `` | `` | 全空返回空串 |
   | 5 | staff | `` | `个人昵称` | `个人姓名` | `u1` | `个人姓名` | **工作场合不回退个人昵称**（N2 负例） |
   | 6 | customer | `组织昵称B` | `个人昵称` | `个人姓名` | `u1` | `个人昵称` | **顾客场合不读组织昵称**（N3 负例） |
   | 7 | customer | `` | `` | `个人姓名` | `u1` | `个人姓名` | 顾客无昵称回退姓名 |
   | 8 | customer | `` | `` | `` | `u1` | `u1` | 顾客用户名兜底 |
   | 9 | `""`（未声明） | `组织昵称B` | `个人昵称` | `个人姓名` | `u1` | `个人昵称` | 未知受众按顾客（fail-safe） |
   | 10 | staff | `   ` | `` | `个人姓名` | `u1` | `个人姓名` | 空白组织昵称视为未设 |
   | 11 | customer | `` | `  ` | `个人姓名` | `u1` | `个人姓名` | 空白个人昵称视为未设 |
   | 12 | staff ×2 | `B`（商户 X）/ `C`（商户 Y） | `` | `个人姓名` | `u1` | `B` / `C` | 多商户不串号（同一 user 两次调用） |

2. **新增 `backend/database/tenant_user_profiles_3299_test.go`**
   - 常量 `tenantUserProfilesMigration3299 = "20261212001_tenant_user_profiles_3299"`（**Rev 3**：原值 `20261211001…`，与迁移 rename 同步）。
   - `TestTenantUserProfilesMigration3299`：在一次性 scratch schema（复用同包 `p4DSN` / `p4Env` / `p4QuoteIdent` 的连接口径 + `readMigrationFile`）重放 up → 断言表恰 6 列（列名集合 `{id, tenant_id, user_id, nickname, created_at, updated_at}`）/唯一索引/唯一约束真的生效（重复 `(tenant_id,user_id)` 插入必须失败）→ 二次 up 幂等 → down 删表 → 再 up 成功 → `t.Cleanup` 删 schema。
   - `TestTenantUserProfilesRegistration3299`：`MigrationArtifactRegisteredForTest(20261212001, "tenant_user_profiles", "")` 为真、`ModelsToValidateForTest()` 含 `*models.TenantUserProfile`、`backend/handlers/testfixtures/db.go` 的 `allTables` 含 `models.TenantUserProfile{}`（S2/S3 的独立 schema 测试依赖该登记）。
   - **`TestMigrationVersionsUnique3299`（Rev 3 新增，无 DB 依赖）**：用**与生产同一条解析路径**打开真实迁移目录——`iofs.New(os.DirFS("."), "migrations")`（`go test ./database` 的包 cwd 是 `backend/database`），即 `source/file` 驱动内部同样的 `iofs.PartialDriver.Init` → `source.DefaultParse` → `source.Migrations.Append`。
     - 断言 1（**版本唯一**）：`iofs.New` 返回 `nil` error；若目录存在同 `(version, direction)` 两份迁移 → 返回 `source.ErrDuplicateMigration` → `require.NoError` 判红，失败信息带出冲突文件名。
     - 断言 2（**本单版本真的在其中且两向可读**）：`drv.ReadUp(20261212001)` 与 `drv.ReadDown(20261212001)` 均 `NoError`（返回的 reader 必须 `Close`；防止「rename 了文件但常量/登记没跟」或只写了一向）。
     - `t.Logf("R3_VERSIONS_UNIQUE=1")`（断言全过才打印；FAIL 时无该 token → runner 取 `-`，合同判红）。
     - **红绿实证（负例，必须在本单执行并写进 Work Summary）**：临时把 rename 前的 `20261211001_tenant_user_profiles_3299.{up,down}.sql` 放回目录（或 `cp` 一份同版本副本）→ 该用例 FAIL 且报 `ErrDuplicateMigration`；删除后 PASS。**禁止**用「跳过该用例」代替。

3. **`backend/handlers/testfixtures/db.go`**：`allTables`（`:21` 起）追加 `&models.TenantUserProfile{}, // #3299: 组织昵称（租户级用户资料）`。

### 1.6 文档（契约单一 owner，后续子任务只消费）

1. `docs/spec/api/api.md`：在 `### 1.7 客户端错误上报（#2320）`（`:180-212`）之后、`## 二、认证与授权模块`（`:214`）之前新增 `### 1.8 展示名解析（个人昵称 / 组织昵称 / 个人姓名，#3299）`，内容：
   - 三层定义与存储：个人昵称 = `users.nickname`（顾客自己设，仅顾客场合）；组织昵称 = `tenant_user_profiles.nickname`（商户为该用户设，唯一键 `(tenant_id,user_id)`，空串 = 未设）；个人姓名 = `users.name`（工作场合回退值）。
   - **单一口径（回应 Owner comment #4 的待裁决点）**：**展示用 `users.name`；实名审核用 `users.real_name`**（`real_name` 由平台员工按身份证审核填写，`docs/spec/api/api.md:5714-5726` 的审核口径），两者不得互写、不得互相覆盖。
   - 解析优先级表（staff / customer 两行 + 「未知受众按 customer」fail-safe + 「工作场合不回退个人昵称 / 顾客场合不读组织昵称」两条禁令）。
   - 唯一实现 owner：`backend/services/display_name.go` 的 `ResolveDisplayName` / `LoadTenantNicknames`；禁止 handler 自写 `nickname || name`。
   - 受众必须由调用方**显式声明**（`AudienceStaff` / `AudienceCustomer`），不得由「有无 `tenant_id`」推断。
   - 多租户：`tenant_id` 与 `users.tenant_id` / JWT `tid` 同域（商户 org）；跨租户不得串号。
   - 字段落地由后续子任务补：`org_nickname` 入参（S3）、合并步骤（S2）、响应字段来源（S4）——本节只锁语义，不改任何现存条文的字段表。
2. `docs/spec/ui/ui.md`：在 `### 1.6 日期与时间显示规范（强制）`（`:71-86`）之后、`## 二、用户端（微信小程序）`（`:88`）之前新增 `### 1.7 展示名口径（个人昵称 / 组织昵称 / 个人姓名，#3299）`：工作场景 vs 顾客场景口径表（组织昵称 → 个人姓名 → 用户名 / 个人昵称 → 个人姓名 → 用户名）、"顾客在商户内查看自己的订单等顾客侧场景按顾客口径"、以及「前端不得自拼 `nickname || name`，只展示后端按受众解析后的展示名字段」。

`[Core Update Required]` 已登记（见 `## Core Update`）。

### 1.7 新增 `scripts/verify-3299.sh`（证据 runner，遵循 #3046）

- `source scripts/verify-lib.sh` + `source scripts/go-test-guard.sh`；每模式首行 `verify_lib_provenance 3299`，末段 `verify_lib_finish 3299 --dir docs/evidence/3299`（自动对账整张合同，失败即 `RESULT: FAIL`）；支持 `selfcheck`（只验接线，不跑重命令）。
- 模式 `r1|r2|r3|r4`；`r1` 先 `go build ./...`（`R1_BUILD_OK`），再跑解析矩阵；`r1`–`r3` 用 `gtg_verify_log` 判「真跑了用例」（零匹配 / 全 skip 即红，不依赖退出码）。
- 重命令统一经 `$HOME/.config/opencode/scripts/heavy-run.sh --scope host --`（缺失时直跑），单条：
  - `cd backend && go test ./services -run '^(TestResolveDisplayNameMatrix3299|TestResolveDisplayNameAudienceFailSafe3299)$' -count=1 -v`
  - `cd backend && go test ./services -run '^TestLoadTenantNicknames3299$' -count=1 -v`
  - `cd backend && go test ./database -run '^(TestTenantUserProfilesMigration3299|TestTenantUserProfilesRegistration3299|TestMigrationVersionsUnique3299)$' -count=1 -v`（**Rev 3**：选择器加入唯一性用例；`R3_CASES_PASSED` 因此为 3）
- **`r3` 额外两条静态判定（Rev 3）**：
  - `R3_VERSIONS_UNIQUE`：取日志里 `R3_VERSIONS_UNIQUE=<0|1>`（缺失 → `-`）。
  - `R3_VERSION_ABOVE_DEVELOP`：`OURS=20261212001`；`DEV_MAX=$(git ls-tree --name-only origin/develop backend/database/migrations/ | sed 's#.*/##' | grep -oE '^[0-9]+' | sort -n | tail -1)`；`OURS > DEV_MAX` → `1`，否则 `0`；`origin/develop` 不存在 → 输出 `# origin/develop 缺失，请先 git fetch` 并让 token 取 `-`（该行 FAIL，不静默）。同时 print 一行 `# ours=20261212001 dev_max=<N>` 便于审计复算。
- 环境：`TUNELOOP_TEST_DB=tuneloop_test_3299`、`POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`POSTGRES_USER=tuneloop_user`、`POSTGRES_PASSWORD=trust`、`TUNELOOP_DB_SIMPLE_PROTOCOL=1`；`unset TUNELOOP_TEST_ALLOW_SKIP`（缺库必须红，不得 SKIP）；`PATH` 补 `/usr/local/go/bin`；`TMPDIR`/`GOCACHE` 落 `tmp/`（本机 /tmp 是受限 tmpfs）。
- `r4` 只做静态锚点（`grep -c` 文档小节 + 规则行），无 DB 依赖。
- **对账需两遍**：`verify_lib_finish` 校验整张合同，首遍兄弟产物未齐时先红；四模式各跑两遍后四条产物均 `RESULT: PASS`（同 #3265 口径）。

## 2. 执行顺序（`/work`）

0. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3299 --fresh`；确认 `status:accepted`、无 `needMore`/`needs-owner`；`git fetch origin --prune` 后 `git grep -n 'tenant_user_profiles' origin/develop -- backend` 必须为空（若已有实现 → `plan_gap` 回 Architect）。
   - **迁移版本号现场复核（Rev 3 强制，先于任何改动）**：
     ```bash
     git fetch origin --prune
     # ① develop 现最大版本
     git ls-tree --name-only origin/develop backend/database/migrations/ | sed 's#.*/##' \
       | grep -oE '^[0-9]+' | sort -n | tail -1
     # ② 全仓远端分支占用扫描（含本单计划版本 20261212001，覆盖 12 月剩余号段）
     for ref in $(git for-each-ref --format='%(refname:short)' refs/remotes | grep -v HEAD); do
       git ls-tree --name-only "$ref" backend/database/migrations/ 2>/dev/null \
         | sed 's#.*/##' | grep -E '^2026121[2-9]'; done | sort -u
     ```
     判定：`20261212001` 必须 **> ①** 且 **不在 ② 的输出里**（plan 时点实测 ① = `20261211002`、② = 空）。任一不满足 → 说明计划输入又过期：**禁止**自行改号或改名后继续，按 `root_cause: plan_gap` 回 Architect 出 Rev 4（这是输入过期，不是实现偏差）。
   - **先把 `origin/develop` 合进本分支**（PR #3353 当前 `mergeStateStatus=DIRTY / CONFLICTING`）：`git merge origin/develop`，预期冲突只在 `backend/database/db.go`（`defaultMigrationArtifacts` / `modelsToValidate` 的追加位置与 `#3308` 相邻）——两边都保留，按版本升序排列；合并后本分支目录里**必然同时含** `20261211001_face_capture_pending_per_kind_3328` / `20261211002_data_migration_ledger_3308`，这正是 `TestMigrationVersionsUnique3299` 要校验的真实数据面。冲突未解干净 → 不得继续（`git status` 必须干净）。
1. **rename 迁移（Rev 3 第一刀，先做再改内容）**：`git mv backend/database/migrations/20261211001_tenant_user_profiles_3299.up.sql backend/database/migrations/20261212001_tenant_user_profiles_3299.up.sql`，`.down.sql` 同理；确认 `ls backend/database/migrations | grep 20261211001` 只剩 `#3328` 的两条。
2. 改 `backend/models/models.go`（§1.1；已实现则跳过）+ 改 `backend/database/db.go`（§1.3，版本字面量 `20261212001`）。迁移 DDL 内容**逐字不变**（§1.2）。
3. 新增 `backend/services/display_name.go`（§1.4）+ `backend/services/display_name_3299_test.go`（§1.5 第 1 项）+ `backend/handlers/testfixtures/db.go` 一行登记（§1.5 第 3 项）。**已实现则只核对，不重写。**
4. 改 `backend/database/tenant_user_profiles_3299_test.go`（§1.5 第 2 项）：常量/登记版本改 `20261212001`，新增 `TestMigrationVersionsUnique3299`，并按 §1.5 做一次红绿实证（放回同号文件 → FAIL；移除 → PASS）。先单独跑一次 migration 用例确认 scratch schema 可建。
   - **Rev 2 对齐（已落地，保留）**：列数期望为 `6`，并逐字校验列名集合 `{id, tenant_id, user_id, nickname, created_at, updated_at}`；`R3_UP_COLUMNS=6`。**禁止**删列去凑 5，也禁止把 token 改成「业务列数」。
5. 改两份核心文档（§1.6）。**已实现则只核对。**
6. 写/改 `scripts/verify-3299.sh`（§1.7）；token 用 `bash scripts/contract-tokens.sh --plan docs/evidence/3299/plan.md --checklist` 抄写，禁止手打；`r3` 选择器加 `TestMigrationVersionsUnique3299`，并产出 `R3_VERSIONS_UNIQUE` / `R3_VERSION_ABOVE_DEVELOP`。
7. 生成证据：四模式各跑两遍 → 全部 `RESULT: PASS`；写 `docs/evidence/3299/evidence.json`（4 行 `pass=true`、`dirty=false`、`commit`=本轮 fix commit、`checks_applied` 含 baseline `light-heavy`/`verification-matrix`/`plan-completeness`）。
8. 提交 fix commit 后**重跑第 7 步**（证据必须 post-fix，产物首行 `# commit=<fix>`）。
9. `~/.config/opencode/scripts/pre-ready-check.sh 3299 --summary-file <file> --changed-files <file> --evidence-file docs/evidence/3299/evidence.json --report docs/evidence/3299/pre-ready-3299.json` → `exit 0` 后 `status:ready`（子任务的 P5 全量为 `na`，由父任务/批次 gate 承担）。**P6 会看到 rename 的「删旧 + 增新」四条迁移路径**，`### Files` 已逐字登记，不得用 `--allow-files` 绕过。

## Core Update

[Core Update Required] —— `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 均在 `AGENTS.md` §Core Documents 清单内。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | `§1.7` 之后直接进入 `## 二`；全库无「组织昵称 / 个人昵称 / 个人姓名」三层口径（`grep -n 'nickname' api.md` 仅字段名级提及）；`real_name` 与展示名的关系未声明 | 新增 `### 1.8 展示名解析（#3299）`：三层定义与存储、staff/customer 解析优先级、两条禁令（工作场合不回退个人昵称 / 顾客场合不读组织昵称）、未知受众 fail-safe、唯一实现 owner、受众显式声明、`tenant_id` 与 JWT `tid` 同域、**展示用 `users.name` / 实名审核用 `users.real_name`** 的单一口径 | 不写则后续 S2/S3/S4 各自猜口径，`org_nickname` 会被误写回 `users.name`（正是原 Rev 1 被作废的形态） |
| `docs/spec/ui/ui.md` | `§1.6` 之后直接进入 `## 二`；无展示名口径章节 | 新增 `### 1.7 展示名口径（#3299）`：工作场景 vs 顾客场景口径表 + 顾客侧场景例外 + 「前端不得自拼 `nickname \|\| name`」 | 用户可见展示语义变化必须有 UI 权威口径，否则列表该显示谁的名字没有裁决依据 |

> 与核心文档**无冲突**：本节只追加口径，不改任何既有字段表 / 端点 / 视图列集合（`org_nickname` 入参归 S3、合并语义归 S2、响应字段归 S4）。故无需改 Issue 正文。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 展示名解析矩阵（12 用例）：工作场合 组织昵称→个人姓名→用户名，**永不回退个人昵称**；顾客场合 个人昵称→个人姓名→用户名，**不读组织昵称**；未知受众按顾客；空白值视为未设；多商户不串号 | `backend/services/display_name.go` / `backend/services/display_name_3299_test.go` | `bash scripts/verify-3299.sh r1` | 修后干净树（Go 单测，纯函数 + `go build ./...`） | backend（Go test） | `R1_BUILD_OK=1`、`R1_STAFF_ORG_FIRST=1`、`R1_STAFF_FALLBACK_NAME=1`、`R1_STAFF_IGNORES_PERSONAL_NICKNAME=1`、`R1_CUSTOMER_NICKNAME_FIRST=1`、`R1_CUSTOMER_FALLBACK_NAME=1`、`R1_USERNAME_LAST_RESORT=1`、`R1_UNKNOWN_AUDIENCE_NO_ORG=1`、`R1_WHITESPACE_UNSET=1`、`R1_EMPTY_INPUT_EMPTY=1`、`R1_MULTITENANT_NO_CROSSTALK=1`、`R1_TABLE_CASES=12`、`R1_CASES_PASSED=2` | `docs/evidence/3299/R1-resolver.txt` |
| R2 组织昵称批量装载（真实 PG）：按租户批量取、跨租户不返回、空串昵称不入 map、重复 userID 去重、空入参不查库 | `backend/services/display_name.go` / `backend/services/display_name_3299_test.go` | `bash scripts/verify-3299.sh r2` | 修后干净树 + 测试库 `tuneloop_test_3299`（`AutoMigrate` 建表） | backend（Go test，真实 PG） | `R2_LOADED_COUNT=2`、`R2_TENANT_ISOLATED=1`、`R2_EMPTY_NICKNAME_OMITTED=1`、`R2_DEDUPE_IDS=1`、`R2_EMPTY_TENANT_NO_MAP=1`、`R2_EMPTY_USERS_NO_MAP=1`、`R2_CASES_PASSED=1` | `docs/evidence/3299/R2-tenant-nicknames.txt` |
| R3 迁移可重放 + 登记齐全 + **目录版本唯一**：up 建表（6 列）/ 唯一索引 / 唯一约束真的生效 / 二次 up 幂等 / down 删表 / down 后再 up；**整目录无同 `(version, direction)` 重复、本单版本 up/down 均可读、且严格大于 `origin/develop` 最大版本**；`defaultMigrationArtifacts`、`modelsToValidate`、`testfixtures.allTables` 三处登记 | `backend/database/migrations/20261212001_tenant_user_profiles_3299.up.sql` / `backend/database/db.go` / `backend/database/tenant_user_profiles_3299_test.go` | `bash scripts/verify-3299.sh r3` | 修后干净树 + 一次性 scratch schema（真实 PG）+ 迁移目录真身（`iofs` 解析） | backend（Go test + 迁移真身） | `R3_UP_COLUMNS=6`、`R3_UNIQUE_INDEX=1`、`R3_UNIQUE_ENFORCED=1`、`R3_UP_TWICE_IDEMPOTENT=1`、`R3_DOWN_DROPS=1`、`R3_UP_AFTER_DOWN=1`、`R3_ARTIFACT_REGISTERED=1`、`R3_MODELS_VALIDATE_REGISTERED=1`、`R3_TEST_TABLES_REGISTERED=1`、`R3_VERSIONS_UNIQUE=1`、`R3_VERSION_ABOVE_DEVELOP=1`、`R3_CASES_PASSED=3` | `docs/evidence/3299/R3-migration.txt` |
| R4 文档口径落地（单一 owner）：api.md 新小节含三层定义 + staff/customer 规则 + 展示/实名双口径；ui.md 新小节含工作场景与顾客场景口径表 + 禁止自拼 | `docs/spec/api/api.md` / `docs/spec/ui/ui.md` | `bash scripts/verify-3299.sh r4` | 修后干净树（静态锚点计数，无 DB / 无网络） | 文档（仓库内 Markdown） | `R4_API_SECTION=1`、`R4_API_STAFF_RULE=1`、`R4_API_CUSTOMER_RULE=1`、`R4_API_REALNAME_AUTHORITY=1`、`R4_UI_AUDIENCE_TABLE=1`、`R4_UI_NO_LOCAL_CONCAT=1` | `docs/evidence/3299/R4-docs.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | §1.5 的 12 行用例表（纯函数入参，无 DB）；另加零值/未知受众 2 例 | `services.ResolveDisplayName`（S4 及所有工作/顾客展示路径的唯一入口） | `docs/evidence/3299/R1-resolver.txt`（文本：provenance + token + `RESULT:`） |
| R2 | 测试库 `tuneloop_test_3299` + `AutoMigrate(TenantUserProfile)`；租户 T1 两名用户（一名设昵称、一名昵称空串）、租户 T2 同名用户（设不同昵称） | `services.LoadTenantNicknames`（列表批量装载唯一入口） | `docs/evidence/3299/R2-tenant-nicknames.txt` |
| R3 | 一次性 scratch schema + 迁移文件真身（`20261212001_tenant_user_profiles_3299`）+ **整目录迁移文件集合**（含 `#3328` 的 `20261211001_*`、`#3308` 的 `20261211002_*`） | `readMigrationFile` + `db.Exec(up/down)`；目录唯一性经 `iofs.New(os.DirFS("."), "migrations")`（production `source/file` 同一 `PartialDriver.Init` 路径）；登记断言经 `MigrationArtifactRegisteredForTest` / `ModelsToValidateForTest` / `testfixtures/db.go` 真身；跨分支版本领先性经 `git ls-tree origin/develop` | `docs/evidence/3299/R3-migration.txt` |
| R4 | 仓库内两份 Markdown 真身（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`） | `bash scripts/verify-3299.sh r4`（`grep -c` 静态锚点） | `docs/evidence/3299/R4-docs.txt` |

### Assertions

- headers：四条产物首行严格为 `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false`（`contract-tokens.sh --verify` 断言）。
- row count：R1 恰 2 个顶层用例 `--- PASS`（`gtg_verify_log` 计数）；R2 恰 1 个；R3 恰 **3** 个（`Migration` / `Registration` / `MigrationVersionsUnique`）。零匹配 / 全 skip → 该行 FAIL。
- ID set：R1 `{R1_BUILD_OK, R1_STAFF_ORG_FIRST, R1_STAFF_FALLBACK_NAME, R1_STAFF_IGNORES_PERSONAL_NICKNAME, R1_CUSTOMER_NICKNAME_FIRST, R1_CUSTOMER_FALLBACK_NAME, R1_USERNAME_LAST_RESORT, R1_UNKNOWN_AUDIENCE_NO_ORG, R1_WHITESPACE_UNSET, R1_EMPTY_INPUT_EMPTY, R1_MULTITENANT_NO_CROSSTALK, R1_TABLE_CASES, R1_CASES_PASSED}`；R2 `{R2_LOADED_COUNT, R2_TENANT_ISOLATED, R2_EMPTY_NICKNAME_OMITTED, R2_DEDUPE_IDS, R2_EMPTY_TENANT_NO_MAP, R2_EMPTY_USERS_NO_MAP, R2_CASES_PASSED}`；R3 `{R3_UP_COLUMNS, R3_UNIQUE_INDEX, R3_UNIQUE_ENFORCED, R3_UP_TWICE_IDEMPOTENT, R3_DOWN_DROPS, R3_UP_AFTER_DOWN, R3_ARTIFACT_REGISTERED, R3_MODELS_VALIDATE_REGISTERED, R3_TEST_TABLES_REGISTERED, R3_VERSIONS_UNIQUE, R3_VERSION_ABOVE_DEVELOP, R3_CASES_PASSED}`；R4 `{R4_API_SECTION, R4_API_STAFF_RULE, R4_API_CUSTOMER_RULE, R4_API_REALNAME_AUTHORITY, R4_UI_AUDIENCE_TABLE, R4_UI_NO_LOCAL_CONCAT}`；不得出现计划外 token。
- language：token 行与 `RESULT:` 行逐字一致；说明行中文/英文不限。
- derived values：`R1_TABLE_CASES` = §1.5 用例表行数（12）；`R1_CASES_PASSED` = `--- PASS` 顶层用例数（2）；`R2_LOADED_COUNT` = 租户 T1 命中昵称数（2）；`R2_CASES_PASSED` = 1；`R3_UP_COLUMNS` = 迁移后 `information_schema.columns`（`table_schema = current_schema() AND table_name = 'tenant_user_profiles'`）中该表列数（6 = `id` / `tenant_id` / `user_id` / `nickname` / `created_at` / `updated_at`）；`R3_CASES_PASSED` = `go test ./database` 的 `--- PASS` 顶层用例数（3）；`R3_VERSIONS_UNIQUE` = `TestMigrationVersionsUnique3299` 通过且打印的 `1`；`R3_VERSION_ABOVE_DEVELOP` = `20261212001 > git ls-tree origin/develop` 的最大迁移版本（`1`/`0`；`origin/develop` 缺失时取 `-`）。
- provenance：四条产物必须由 fix commit 之后的干净树生成（`dirty=false`）；`R4` 的锚点必须在**本次新增小节**内命中（`awk` 截取小节文本后 `grep -c`，不全文命中）。
- negative：R1 的 `R1_STAFF_IGNORES_PERSONAL_NICKNAME=1`（若工作场合回退个人昵称 → 0）与 `R1_CUSTOMER_NICKNAME_FIRST=1`（若顾客场合读组织昵称 → 0）、`R1_UNKNOWN_AUDIENCE_NO_ORG=1`（若未知受众按 staff → 0）；R2 的 `R2_TENANT_ISOLATED=1`（若漏 `tenant_id` 谓词 → 0）、`R2_EMPTY_TENANT_NO_MAP=1`；R3 的 `R3_UNIQUE_ENFORCED=1`（若唯一索引缺失 → 0）、`R3_ARTIFACT_REGISTERED=1`（若忘记登记工件 → 0）、`R3_VERSIONS_UNIQUE=1`（若目录里保留同号迁移 → 用例 FAIL、token 缺失 → 0）、`R3_VERSION_ABOVE_DEVELOP=1`（若版本 ≤ develop 最大版本 → 0）；R4 的 `R4_UI_NO_LOCAL_CONCAT=1`（若删掉禁令句 → 0）。任一子用例 `--- FAIL` 必须使该行 FAIL（不得吞错、不得 skip）。

## Input Truth & Tool Preflight

- **Source of truth**：① 语义 = `#3297` comment #3 / #4（Owner 2026-12-11，最新口径，覆盖 Rev 1/Rev 2）；② 代码事实 = `origin/develop` @ `592883227`（Rev 3 于 2026-12-12 重新核对）；③ 表/列/唯一键契约 = 本计划 §1.1/§1.2（S2/S3/S4 的消费面）；④ 迁移登记真值 = `backend/database/db.go` 的 `defaultMigrationArtifacts` / `modelsToValidate`；⑤ **迁移版本真值 = `origin/develop` 迁移目录最大版本 + 全仓远端分支占用扫描（命令见 §2 步骤 0）**。
- **差异核对**：开工前 `git fetch origin --prune`，再 `git grep -n 'tenant_user_profiles\|ResolveDisplayName\|LoadTenantNicknames' origin/develop -- backend` → 必须为空（本单是首个实现）；非空 → 停手按 `plan_gap` 回 Architect，不猜。
- **版本号输入复核（Rev 3，防重犯）**：迁移版本必须 **> `origin/develop` 最大版本** 且 **不被任何远端分支占用**（命令与判定见 §2 步骤 0）。不满足 → 输入过期，按 `plan_gap` 回 Architect；**禁止**在 /work 里自行改号继续。目录级唯一性另由 `TestMigrationVersionsUnique3299` 与 `R3_VERSION_ABOVE_DEVELOP` 机器兜底。
- **损坏输入拒绝**：R2/R3 若因缺库被 `TUNELOOP_TEST_ALLOW_SKIP` 跳过 → runner `unset` 该变量并判 FAIL（缺库不能算通过）；`gtg_verify_log` 零匹配即红；`R3_UNIQUE_ENFORCED` 若插入异常不是唯一冲突（SQLSTATE 23505）→ FAIL（不能把任意错误当「约束生效」）；`R3_VERSIONS_UNIQUE` / `R3_VERSION_ABOVE_DEVELOP` 取不到值（`-`）→ FAIL，不得当「不适用」。
- **工具预检**：写 runner 前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3299/plan.md --checklist` 与 `--lint-plan`；`go test -run` 选择器先 `-list` 确认非空（R1 期望 2 个、R2 期望 1 个、R3 期望 **3** 个）。
- **端点口径**：本单**不新增、不修改任何路由**（`git diff --stat` 不得出现 `backend/main.go`），计划中不引用端点路径；`org_nickname` 入参与响应字段来源分别归 S3 / S4。
- **核心文档一致性**：`docs/spec/api/api.md` / `docs/spec/ui/ui.md` 命中 → 已在 `## Core Update` 登记；两者均只追加新小节，不改既有条文（无冲突）。
- **light 边界**：本轮无 `go test`/`npm`/`make`/`pre-ready`/worktree；行为证据由 `/work` 在 heavy 节点生成。
- **DB 写红线**：R3 的 DDL 只在**一次性 scratch schema**（`tu3299_<rand>`，`t.Cleanup` 删除）内执行，不碰共享库 `public`；不修改开发/预生产数据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 = **target_semantics**（`#3297` comment #3/#4 为新口径；工作场合回退个人姓名、顾客场合只认个人昵称） | Architect（本单） | Owner 两条评论为最新需求，且明确作废 Rev 1/Rev 2 的「写 `users.name` + 镜像 IAM」 | 若 Owner 改口径（例如工作场合也回退个人昵称）→ 回 Architect 改契约与 §1.4/§1.5 用例表，实现期不得自行改方向 |
| D2 组织昵称落点 = 新表 `tenant_user_profiles`，唯一键 `(tenant_id, user_id)`，`nickname varchar(64) not null default ''` | Architect（本单） | 父计划 `Split Plan (Rev 3)` D2 已锁定；S2/S3/S4 均已按此表/列写合同（`docs/evidence/3300/plan.md`、`docs/evidence/3301/plan.md`、`docs/evidence/3302/plan.md`） | 若 Owner 要求挂到成员行 → 回 Architect 重设计，S2/S3/S4 合同一起作废 |
| D3 `tenant_id` 语义 = 商户 org（与 `users.tenant_id` / JWT `tid` 同域），**不是** `merchants.tenant_id`（命名空间 org） | Architect（本单） | `backend/handlers/user_staff.go:252-257`（#2367 注释）+ `middleware.GetTenantID`（`iam.go:469`）双证据；用命名空间 org 会让同一命名空间下两个商户共享昵称（违反 N4） | 若实现期发现 JWT `tid` 与 `users.tenant_id` 不同域（如组织级登录）→ 记 RISK 并回 Architect，**禁止**在解析器里猜 |
| D4 解析器签名 = `ResolveDisplayName(user models.User, orgNickname string, audience Audience) string`，装载 = `LoadTenantNicknames(db *gorm.DB, tenantID string, userIDs []string) (map[string]string, error)` | Architect（本单） | `docs/evidence/3302/plan.md:227` 已按该签名写调用点；入参传 `models.User` 而非 4 个同类型 string，避免顺序错插 | 若 S4 实现期需要额外入参（如 `ctx`）→ 由 S4 在调用点适配并在 Work Summary 记录；**语义**（优先级/回退）不一致 → `plan_gap` 回 Architect |
| D5 未知受众 fail-safe = 按顾客口径（永不泄漏组织昵称） | Architect（本单） | N3 是隐私/产品红线；「少显示组织昵称」代价远低于「把商户设定昵称泄漏到顾客场合」 | 若 S4 需要「未知受众报错」→ 回 Architect，不得在解析器里 panic 或返回组织昵称 |
| D6 全量回归归属：本单是子任务（`Parent: #3297`），`pre-ready` P5 = `na`（父/批次 gate 承担）；合同行只跑 `-run` 定向用例 + `go build ./...` | Architect（本单） | `pre-ready-check.sh:1448`（子任务 P5 = na） | 合同行出现全量套件 → `E_SUBTASK_GATE` / `E_LOCAL_FULL_SUITE`，回 Architect 改合同 |
| D7 判据非恒真：四行必须含可翻转的负例 token（工作场合不回退昵称 / 顾客场合不读组织昵称 / 唯一约束 / 登记缺失） | Architect（本单） | #2339/#2435 长返工教训：只堆正向断言会让「根本没改」也判绿 | 任一负例无法执行（缺夹具/缺注入点）→ 回 Architect 调整行，不得静默删除 |
| D8 登记三处齐全（`defaultMigrationArtifacts` + `modelsToValidate` + `testfixtures.allTables`） | Architect（本单） | AGENTS.md 迁移纪律（缺表 FATAL / 快照漂移）；`docs/evidence/3300/plan.md`、`docs/evidence/3301/plan.md` 的依赖小节显式要求 S1 完成该登记 | 少登记任一处 → S2/S3 开工即 HOLD 或测试库缺表；本单 R3 直接判红 |
| D9 迁移版本 = `20261212001`（rename 自 `20261211001`），且「**目录内 `(version, direction)` 唯一**」+「**版本 > `origin/develop` 最大版本**」两条由 R3 机器断言 | Architect（本单） | Rev 3 根因：版本号来自过期事实（`#3328` 已占 `20261211001`）→ 启动 `ErrDuplicateMigration`；选型依据见 `### Rev 3 变更` §版本号选型（`20261212001 > 20261211002`，全仓远端零占用） | 若开工时复核发现 `20261212001` 已被占 / 不再大于 develop 最大值 → **不是**在 /work 改号（会让 `### Files` 与 P6 失配），而是 `root_cause: plan_gap` 回 Architect 出 Rev 4 |

## Dependencies

无

## Out of Scope

- **不改任何 handler / 读路径**：人员管理列表、成员详情、订单、日志、通知的展示收敛归 **S4 `#3302`**（本单只提供唯一解析实现，不改调用点）。
- **不写绑定/合并链路**：`POST /api/users` 组织昵称初值、`migrateMergedAccountLocal` 转移、停止写 `users.name`/IAM 归 **S2 `#3300`**。
- **不做管理入口**：`PUT /api/users/:id` 的 `org_nickname` 入参、PC 编辑页字段归 **S3 `#3301`**。
- **不改 `users` 表结构与 `users.name` / `users.nickname` 语义**（N6/D5）；不写 IAM 账户名；不改 `real_name`（实名认证值，归 #3298 / 现有审核流程）。
- **不改前端**：`frontend-pc` / `frontend-mobile` 零改动（顾客侧 `nickname \|\| name` 现状已符合 N3）。
- **不做组织昵称批量导入/导出、不做跨租户昵称检索**。
- **不跑全量测试作为合同行**（D6）。
- **不新增路由**（无 `backend/main.go` 改动）。
- **不改迁移 DDL 语义**：Rev 3 的 rename 只改**版本号与文件名**，列集合 / 唯一索引 / COMMENT 逐字不变（列集合变更 = 契约变更，必须另立 Issue）；不改历史迁移文件（`#2342` 裁定）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3299.sh r1 > docs/evidence/3299/R1-resolver.txt 2>&1` | `docs/evidence/3299/R1-resolver.txt` | `R1_BUILD_OK=1`、`R1_STAFF_ORG_FIRST=1`、`R1_STAFF_FALLBACK_NAME=1`、`R1_STAFF_IGNORES_PERSONAL_NICKNAME=1`、`R1_CUSTOMER_NICKNAME_FIRST=1`、`R1_CUSTOMER_FALLBACK_NAME=1`、`R1_USERNAME_LAST_RESORT=1`、`R1_UNKNOWN_AUDIENCE_NO_ORG=1`、`R1_WHITESPACE_UNSET=1`、`R1_EMPTY_INPUT_EMPTY=1`、`R1_MULTITENANT_NO_CROSSTALK=1`、`R1_TABLE_CASES=12`、`R1_CASES_PASSED=2` | 全 `1`，`R1_TABLE_CASES=12`、`R1_CASES_PASSED=2` | 工作场合回退个人昵称（case 5 期望改成 `个人昵称`）→ `R1_STAFF_IGNORES_PERSONAL_NICKNAME` 变 0；顾客场合读组织昵称（case 6 期望改成 `组织昵称B`）→ `R1_CUSTOMER_NICKNAME_FIRST` 变 0；未知受众按 staff → `R1_UNKNOWN_AUDIENCE_NO_ORG` 变 0；去掉 `TrimSpace` → `R1_WHITESPACE_UNSET` 变 0 | dev |
| R2 | `bash scripts/verify-3299.sh r2 > docs/evidence/3299/R2-tenant-nicknames.txt 2>&1` | `docs/evidence/3299/R2-tenant-nicknames.txt` | `R2_LOADED_COUNT=2`、`R2_TENANT_ISOLATED=1`、`R2_EMPTY_NICKNAME_OMITTED=1`、`R2_DEDUPE_IDS=1`、`R2_EMPTY_TENANT_NO_MAP=1`、`R2_EMPTY_USERS_NO_MAP=1`、`R2_CASES_PASSED=1` | 全 `1`，`R2_LOADED_COUNT=2` | 查询去掉 `tenant_id = ?`（只按 `user_id IN`）→ `R2_TENANT_ISOLATED` 变 0 且 `R2_LOADED_COUNT` 变 3；空字符串昵称放进 map → `R2_EMPTY_NICKNAME_OMITTED` 变 0；崩溃式解引用空 `userIDs`（触发 `IN ()` 语法错）→ 该行 FAIL 而非 PASS | dev |
| R3 | `bash scripts/verify-3299.sh r3 > docs/evidence/3299/R3-migration.txt 2>&1` | `docs/evidence/3299/R3-migration.txt` | `R3_UP_COLUMNS=6`、`R3_UNIQUE_INDEX=1`、`R3_UNIQUE_ENFORCED=1`、`R3_UP_TWICE_IDEMPOTENT=1`、`R3_DOWN_DROPS=1`、`R3_UP_AFTER_DOWN=1`、`R3_ARTIFACT_REGISTERED=1`、`R3_MODELS_VALIDATE_REGISTERED=1`、`R3_TEST_TABLES_REGISTERED=1`、`R3_VERSIONS_UNIQUE=1`、`R3_VERSION_ABOVE_DEVELOP=1`、`R3_CASES_PASSED=3` | 全 `1`，`R3_UP_COLUMNS=6`、`R3_CASES_PASSED=3` | 唯一索引从迁移删掉 → `R3_UNIQUE_INDEX` 与 `R3_UNIQUE_ENFORCED` 变 0；忘记登记 `defaultMigrationArtifacts` → `R3_ARTIFACT_REGISTERED` 变 0；忘记登记 `modelsToValidate` / `testfixtures.allTables` → 对应 token 变 0；`down` 写成空文件 → `R3_DOWN_DROPS` 变 0；删/加任一列（如删 `created_at`）→ `R3_UP_COLUMNS` 变 5 或 7 → 该行 FAIL；**把同号的 `20261211001_tenant_user_profiles_3299.{up,down}.sql` 留在目录（或复制一份同版本副本）→ `TestMigrationVersionsUnique3299` FAIL（`source.ErrDuplicateMigration`）→ `R3_VERSIONS_UNIQUE` 缺失变 0**；**把版本改回 `20261211001`（≤ develop 最大版本 `20261211002`）→ `R3_VERSION_ABOVE_DEVELOP` 变 0** | dev |
| R4 | `bash scripts/verify-3299.sh r4 > docs/evidence/3299/R4-docs.txt 2>&1` | `docs/evidence/3299/R4-docs.txt` | `R4_API_SECTION=1`、`R4_API_STAFF_RULE=1`、`R4_API_CUSTOMER_RULE=1`、`R4_API_REALNAME_AUTHORITY=1`、`R4_UI_AUDIENCE_TABLE=1`、`R4_UI_NO_LOCAL_CONCAT=1` | 全 `1` | 删掉 api.md 新小节标题 → `R4_API_SECTION` 变 0；只写字段名不写解析优先级 → `R4_API_STAFF_RULE` 与 `R4_API_CUSTOMER_RULE` 变 0；删掉「展示用 users.name / 实名审核用 users.real_name」句 → `R4_API_REALNAME_AUTHORITY` 变 0；删掉「前端不得自拼昵称回退」禁令 → `R4_UI_NO_LOCAL_CONCAT` 变 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3299/R1-resolver.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3299/R2-tenant-nicknames.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3299/R3-migration.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |
| `docs/evidence/3299/R4-docs.txt` | `# build=1.0.<fix-short> # commit=<fix-sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Files（变更文件清单）

- `backend/models/models.go`（新增 `TenantUserProfile` 模型）
- `backend/database/migrations/20261212001_tenant_user_profiles_3299.up.sql`（新表 + 唯一索引 + COMMENT；Rev 3 rename 目标）
- `backend/database/migrations/20261212001_tenant_user_profiles_3299.down.sql`（drop；Rev 3 rename 目标）
- `backend/database/migrations/20261211001_tenant_user_profiles_3299.up.sql`（**Rev 3 rename 删除**：`git mv` 到 `20261212001_tenant_user_profiles_3299.up.sql`，内容逐字不变；`pre-ready` P6 会看到该删除）
- `backend/database/migrations/20261211001_tenant_user_profiles_3299.down.sql`（**Rev 3 rename 删除**，同上）
- `backend/database/db.go`（`defaultMigrationArtifacts` + `modelsToValidate` 各一行登记，版本 `20261212001`）
- `backend/database/tenant_user_profiles_3299_test.go`（迁移重放 + 整目录版本唯一 + 三处登记断言）
- `backend/services/display_name.go`（`Audience` / `ResolveDisplayName` / `LoadTenantNicknames`）
- `backend/services/display_name_3299_test.go`（12 用例矩阵 + 受众 fail-safe + PG 装载）
- `backend/handlers/testfixtures/db.go`（`allTables` 登记一行）
- `docs/spec/api/api.md`（新增 §1.8 展示名解析）
- `docs/spec/ui/ui.md`（新增 §1.7 展示名口径）
- `scripts/verify-3299.sh`（证据 runner：r1/r2/r3/r4 + selfcheck）
- `docs/evidence/3299/plan.md`（本计划）
- `docs/evidence/3299/R1-resolver.txt`
- `docs/evidence/3299/R2-tenant-nicknames.txt`
- `docs/evidence/3299/R3-migration.txt`
- `docs/evidence/3299/R4-docs.txt`
- `docs/evidence/3299/evidence.json`（合同证据账本，post-fix 生成）
- `docs/evidence/3299/pre-ready-3299.json`（持久 gate 报告）

### Workload

- Size: M
- Basis: 8 个实现/文档/脚本文件（1 个模型 + 2 个迁移（Rev 3 为 rename）+ db.go 两行登记 + 1 个 service + 2 个测试文件 + testfixtures 一行 + 2 份文档 + 1 个 runner）+ 4 条证据行；Rev 3 增量 = 2 次 `git mv` + 1 个无 DB 依赖的 Go 用例 + runner 2 个 token；无新端点、无前端改动、无外部依赖
- Confidence: high

*Model: DeepSeek V4.1 Flash 1017*




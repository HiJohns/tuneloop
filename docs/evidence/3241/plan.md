## Accepted Plan (Rev 3)

Issue: #3241 — [P1] 乐器 PUT/DELETE 缺少组织级隔离（按 ID 可改同租户其他网点乐器）
Checks-Index: v1

> **Rev 3 变更范围（Rev 2 → Rev 3，仅回归面）**
>
> - 触发：执行侧 Investigation Packet（comment #4，`root_cause: plan_gap`）——`pre-ready-check.sh` 的 **P5**（HEAD 全量 vs baseline 全量差分）报 `--- FAIL: TestBindMigration2878_BindFailure`，同一次报告里 P4（本单定向 `TestInstrumentWriteScope3241`）/ P12 / P14 / P17 / P19 / P21 全 PASS ⇒ 缺口在计划的**影响面枚举**，不在实现。
> - 缺口：Rev 2 事实 13 断言「其余触及写路径的夹具都带与操作者同 org 的 `OrgID`」**不成立**——`backend/handlers/bind_migration_2878_test.go` 的乐器行 `OrgID`/`SiteID` 双 NULL（只写 `current_site_id`），其 actor 经 `site_members` 解析出 `SiteIDs=[siteID]` ⇒ 新哨兵判 `writeScopeForbidden` ⇒ `INSTRUMENT_UPDATE` 由 `400 / 40002` 退化为 `403 / 40300`。Rev 2 的 D9 只登记了 `bindScoped2883Instrument` 一处。
> - 采纳 **Option A**（既有夹具补可见范围字段，断言一字不改）；**否决 Option B**（把 `ShouldBindJSON` 前移到授权判定之前：会让不可见/跨租户目标先回 `400`，破坏 R3 的 404 语义与 D2）；**禁止 Option C**（把该用例从 gate 排除：它正是「绑定错误面不得回退」的守门用例）。
> - 改动行：**R7**（Verification Matrix / G0 / Evidence Contract 三处，新增 `REG_BIND_SUITE_EXIT` token）+ 现状核对事实 **12/13 重写** + 新增 `### 回归面完整枚举（Rev 3）` + 事实 **19/20** + 设计新增 **D6（Rev 3）** + Decision Lock **D9 重写 + D13** + Input Truth 2 行 + Out of Scope 2 条 + Bug Reflection「prevention」+ **Files 增 `backend/handlers/bind_migration_2878_test.go`** + Workload basis。
> - **R1–R6、R8 与产品代码零变化**（`backend/handlers/api.go` / `backend/handlers/instrument.go` 不动）；已产出且 PASS 的 R1–R8 证据 artifact 不删除，R7 扩 selector 后重跑，`pre-ready`（P4/P5）重跑一次。

> **Rev 2 变更范围（Rev 1 → Rev 2，仅 R8 口径）**
>
> - 触发：执行侧 Investigation Packet（`root_cause: fixture_mismatch`）实测「**修前树**裸 `scan-ascii-messages.sh --check` 本身为红」——`NEW_ASCII=1`，键 `backend/handlers/technician_profile.go|failed to list technician options`（#3123 引入，`docs/ops/ascii-message-baseline.txt` 由 #3132 重生成时漏收），与本单改动无关。Rev 1 的 R8 期望值（裸 `--check` 的 `NEW_ASCII=0` / exit 0）因此**不可满足**。
> - 采纳 **Option A（归属化）**：R8 改为「本单归属增量 = branch `NEW_ASCII`/`NEW_EXPR` 键集 − base（修前树）键集」，与 `pre-ready-check.sh` **P22** 既有口径（`BRANCH_ONLY_NEW_ASCII` / `E_ASCII_BASELINE_ATTRIBUTION`）一致；**token 名与期望值不变**（`ASCII_NEW_LITERAL=0` / `ASCII_NEW_EXPR=0` / `ASCII_PARSE_ERROR=0` / `ASCII_SCAN_EXIT=0`），只改判定口径与命令。
> - 改动行：**R8**（Verification Matrix / G0 / Evidence Contract 三处）+ 现状核对新增事实 15–18 + Decision Lock 新增 **D12** + Input Truth 新增 3 行 + Out of Scope 新增 3 条 + 设计新增 **D5**（runner 归属化伪代码）+ Bug Reflection「prevention」措辞。**R1–R7 与 Files 均不变**（Files 已含 `scripts/verify-3241.sh`）。
> - 未采纳 **Option B**（重生成 `docs/ops/ascii-message-baseline.txt`）：会把与本单无关的 #3123 存量 ASCII 文案写进冻结清单（本单替别人背书），且 `--update-baseline` 是全量重写、diff 归因不干净。

> **Analyze 上下文（light 节点只读）**
>
> - selector（Rev 3 重跑，Files 增加两个既有夹具文件）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:go,api-contract" --files "backend/handlers/api.go,backend/handlers/instrument.go,backend/handlers/instrument_scope_3241_test.go,backend/handlers/bind_scoped_2883_test.go,backend/handlers/bind_migration_2878_test.go,docs/spec/api/api.md,docs/spec/permissions.md,scripts/verify-3241.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（与 Rev 2 同一组，`WARN:CHECK_CAP dropped=...` 同前）。
> - `WARN:CHECK_UNKNOWN_TAG security` / `backend`：两个标签不在 `prompts/checks/index.tsv`，按 D10 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=...`：按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED golden-acceptance`（内联：G0 六列在本计划内自带，fixture/entry/artifact/assertions/negative 逐行给出）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：零 `frontend-*/src/**` 变更；PC 端 `userFacingErrorMessage` 已把 `40300` 映射为「暂无权限执行此操作」，无需改动）、`SKIP:CHECK_NOT_SELECTED migration-audit`（内联：零 `backend/database/migrations/` 变更，零模型/列变更）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`AGENTS.md ## Core Documents` 逐项核对见 **## Core Update**，两份文档同批更新）、`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：无 section/title/label/locale/export 变更）。
> - 本轮未执行 `go build` / `go test` / `make` / 全量 pre-ready、未创建 worktree（light 边界）；运行期证据全部由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| # | 事实 | 位置 |
|---|------|------|
| 1 | `PUT /api/instruments/:id` 路由只挂 `ExplicitTenantScope()` + `RequireCusPerm("instrument:update")`，无组织/网点谓词 | `backend/main.go:366` |
| 2 | `DELETE /api/instruments/:id` 同款；`DELETE /api/instruments/batch` 亦同款 | `backend/main.go:418`、`:420` |
| 3 | `UpdateInstrument` 取数只 `id + tenant_id`，之后 `db.Model(&instrument).Where("id = ? AND tenant_id = ?")` 写库——同租户任意网点的乐器都能被改 | `backend/handlers/instrument.go:520`、取数在 `:536` |
| 4 | `deleteInstrumentWithChecks(db, tenantID, instrumentID)` 同样只 `id + tenant_id`，单条与批量删除共用该函数（修一处即覆盖两条路由；**不带 ctx**，无法拿到操作者可见范围） | `backend/handlers/instrument.go:1161`、调用点 `:1190`、`:1232` |
| 5 | 列表/导出/丢失台账/排序**已经**有可见性谓词：`applyInstrumentListScope` = 网点域按 `site_members`（多网点 #1911）→ 否则 `ApplyOrgScope`（org 子树） | `backend/handlers/api.go:355`、`backend/handlers/instrument.go:1279`、`backend/handlers/instrument_loss.go:453`、`backend/handlers/instrument_import.go:210` |
| 6 | 谓词底层：`GetVisibleOrgIDs`（`system_admin`/`platform_staff` → 不过滤；`site_member` → `[oid]` 或商户子树；其余 → `getOrgDescendants(oid)`）+ `ApplyOrgScope`（`org_id IN ?`） | `backend/middleware/iam.go:690`、`:751` |
| 7 | 网点域判定来源是 `business_role`（`site_admin` / `site_member` / `merchant_admin` / `system_admin` / `platform_staff`），由 JWT `role + tid + oid + functional_roles` 派生；`STAFF`/`WORKER` 关系角色一律 `site_member`（#2681），`merchant_admin` 只认 `OWNER`/`ADMIN`（#2687） | `backend/middleware/iam.go:625-671` |
| 8 | 网点员工的多网点可见集合来自本地 `site_members`（先按 `iam_sub` 找 `users.id`，再 `site_members.user_id`），**不是** JWT `oid` 单值 | `backend/handlers/repair.go:589` |
| 9 | 丢失/找回（`POST /api/instruments/:id/lost`、`/restore`）用的是**第三套自写谓词**：`inst.CurrentSiteID` → `sites.org_id == oid`，且 `CurrentSiteID == NULL` 时**整段跳过**（fail-open） | `backend/handlers/instrument_loss.go:46-73` |
| 10 | 前端已具备 403 语义：`ERROR_CODE_MAP[40300] = 暂无权限执行此操作`；乐器编辑/删除调用点全部走 `userFacingErrorMessage`，本单零前端改动 | `frontend-pc/src/services/errorMessages.js:28`、`frontend-pc/src/pages/admin/instrument/Detail.jsx:149-165`、`:512` |
| 11 | `scan-ascii-messages.sh` 禁止**新增**纯 ASCII 的 `"message": "<literal>"`；存量 `"access denied"` 已冻结在基线，新 403 文案必须中文（前端 L2 原样透传） | `scripts/scan-ascii-messages.sh`（口径 D2/D4）、`docs/ops/ascii-message-baseline.txt` |
| 12 | 既有用例里**第一处**会被本单改到夹具的是 `bindScoped2883Instrument`：它 seed 的乐器 **`OrgID`、`SiteID` 均为 nil**（只有 `current_site_id`），actor 是 `Role=ADMIN` 且 `tid != oid`（→ `site_admin`）→ 新谓词下会被判为「租户内、可见范围外」 | `backend/handlers/bind_scoped_2883_test.go:63-78`、`:89`；actor 见 `backend/handlers/bind_migration_2879_test.go:114-116` |
| 13 | **（Rev 3 修正，原结论不成立）** 并非「其余夹具都带与操作者同 org 的 `OrgID`」：`bind_migration_2878_test.go` 的乐器行 `OrgID`/`SiteID` **双 NULL**，且该文件确实经 `PUT /api/instruments/:id` 调用 `UpdateInstrument`。完整枚举（10 个用例族 / 18 个 grep 命中文件）见 `### 回归面完整枚举（Rev 3）` | 本轮逐文件 `grep -n "models.Instrument{\|TestActor{\|Role:"` 只读核对；反例见事实 19 |
| 14 | **商户直属员工**（IAM 关系角色 `STAFF`、`oid == tid == 商户根`、无 `site_members` 行）的 `business_role` 是 `site_member`，`GetVisibleOrgIDs` 的 `site_member` 分支**只**对 `repair_technician` 放行子树（#2849 D6/R7），其余一律 `[oid]`＝商户根组织 → 其可见集是**商户根 org**，不是「商户根 + 网点子树」；商户管理员（`OWNER`/`ADMIN`，`tid == oid`）走 default 分支才拿到子树 | `backend/middleware/iam.go:690-706`、`backend/services/technician_scope.go:34-41` |
| 15 | **修前树文案闸本身为红（基线漂移，与本单无关）**：`origin/develop`（含本单 base `346195e14`）跑 `bash scripts/scan-ascii-messages.sh --check` = `CURRENT_TOTAL=961` / `CURRENT_ROWS=702` / `NEW=1` / `NEW_ASCII=1` / `NEW_EXPR=0` / `PARSE_ERROR=0`，唯一 `NEW_ASCII` 键是 `backend/handlers/technician_profile.go\|failed to list technician options`；该键不在 `docs/ops/ascii-message-baseline.txt`（`grep -c 'technician options'` = 0）→ 裸 `--check` 的「`NEW_ASCII=0`」期望不可满足 | 本轮实测（Rev 2）：`git archive 346195e14` 抽取基线/扫描器/handlers/middleware 后 `--check`；漂移来源 #3123（`051901b74`）与 #3132（`49d3c26ba`，二者均为 `346195e14` 祖先） |
| 16 | **merge gate 已经是归属化口径**：`pre-ready-check.sh` 的 **P22** 判定 = 「branch `NEW_ASCII` 键集 − trunk `NEW_ASCII` 键集」（`BRANCH_ONLY_NEW_ASCII` / `E_ASCII_BASELINE_ATTRIBUTION`；trunk 的新增键只作 `TRUNK_NEW_ASCII` 报告，不让本分支失败）→ 本单 R8 口径必须与 P22 一致，否则同一 tool 出两套结论 | `~/.config/opencode/scripts/pre-ready-check.sh`（P22 段：`p22_setdiff_count` / `comm -13`；host 侧只读核对） |
| 17 | **修后树的归属增量为 0（已实测）**：分别从 `origin/issue-3241`（`04123ed8e`）与 base `346195e14` 抽取「`scripts/scan-ascii-messages.sh` + 两份基线 + `backend/handlers` + `backend/middleware`」后独立 `--check` → 两次 `NEW_ASCII` 键集**逐字相同**（都只有事实 15 那一个键），`comm -13 branch base` = **0**；两次均 `NEW_EXPR=0`、`PARSE_ERROR=0`。本单新增的 `"message"` 是中文（`无权操作该乐器：超出当前账号的数据范围`）；`backend/handlers/instrument.go\|instrument not found` 的重复出现不产生新唯一键（`NEW_ASCII` 按唯一 `file\|message` 键计数） | 本轮实测（Rev 2，scratch 副本扫描，未改工作树）；口径见 `scripts/scan-ascii-messages.sh:600-655` |
| 18 | scanner 支持扫描根与基线覆盖：`ASCII_SCAN_ROOT` / `ASCII_BASELINE` / `ASCII_EXPR_BASELINE`（默认仓库根 + `docs/ops/*`）→ runner 可以在 scratch 目录内对「修前树」独立跑闸（抽取集与 P22 相同） | `scripts/scan-ascii-messages.sh:62-70`、`:128` |
| 19 | **（Rev 3）** `setupBindFixture2878` 的乐器行只写 `CurrentSiteID`，`OrgID`/`SiteID` 双 NULL；actor 是 `Role=ADMIN`、`tid=f.tenantID != oid=f.orgID` 且 seed 了 `site_members(site=f.siteID, user=actorLocalID)` → `resolveInstrumentScope` 走网点分支 `SiteIDs=[f.siteID]` → `site_id IN (?)` 命不中 `SiteID IS NULL` 的行 → 「只按 `id + tenant_id`」存在性探测命中 → `writeScopeForbidden`。该文件唯一的写乐器用例是 `INSTRUMENT_UPDATE`（malformed JSON，期望 `400 / 40002` + bindmsg 中文文案） | `backend/handlers/bind_migration_2878_test.go:95-106`（actor + `site_members`）、`:120-127`（乐器行）、`:188`（`INSTRUMENT_UPDATE`）；修后哨兵 `backend/handlers/instrument.go:1196-1234`（`origin/issue-3241`） |
| 20 | **（Rev 3）** Rev 2 的 R7 selector 只覆盖 6 个用例族（`TestInstrumentCRUD`、`TestBatchDeleteInstruments`、`TestInstrumentsWrite_ExplicitScope_2276`、`TestUpdateInstrumentExplicitZeroDeposit_2444`、`TestUpdateInstrumentPricingClearsOverride3198`、`TestBindScoped2883Callsites`），`TestBindMigration2878` 不在其中 ⇒ R7 绿而 P5 红；两者口径不一致是本次返工的直接原因 | `scripts/verify-3241.sh`（`row_r7` 的 `selector`，`origin/issue-3241`）；P5 日志见 comment #4 |

### 回归面完整枚举（Rev 3）

来源：`grep -rln 'UpdateInstrument\|DeleteInstrument\|BatchDeleteInstruments\|deleteInstrumentWithChecks' backend/handlers/*_test.go` = **18** 个文件；逐个核对「是否真的进入 `loadInstrumentForWrite` 的授权分支」与「夹具行在新谓词下是否可见」，得到**10 个用例族**（本节即 R7 selector 的权威清单，事实 13/20）。

| # | 用例族 | 入口（文件:行） | actor → 作用域解析 | 夹具行可见字段 | 判定 |
|---|--------|------------------|--------------------|----------------|------|
| 1 | `TestInstrumentCRUD` | `instrument_crud_test.go:66` `PUT /api/instruments/:id` | `MakeSiteAdmin(tid, oid)` = `ADMIN`、`tid != oid`、无 `site_members` → `OrgIDs=[oid]` | 经 `CreateInstrument` 创建（`org_id` 取 `sites.org_id`） | 可见 ✅ |
| 2 | `TestUpdateInstrument`、`TestUpdateInstrumentPricingField` | `instrument_update_test.go:85`、`:233`（直接调用 handler） | ctx 只有 `tenant_id`（无 role/org）→ 顾客域 → `OrgIDs=nil`（不过滤） | `OrgID=&orgID` | 可见 ✅（`instrument not found` 仍是 404） |
| 3 | `TestBatchDeleteInstruments` | `instrument_batch_delete_test.go:95-96` | `MakeSiteAdmin` → `OrgIDs=[oid]` | `OrgID` + `SiteID` | 可见 ✅ |
| 4 | `TestInstrumentsWrite_ExplicitScope_2276` | `instruments_write_2276_test.go:42-43` | `Role=OWNER`、`tid==oid` → `merchant_admin` → `OrgIDs=[oid]` | `OrgID=&org`（同 org） | 可见 ✅；跨租户分支仍 404 |
| 5 | `TestOrdersInstrumentsDelete_ExplicitScope_2261` | `orders_instruments_delete_2261_test.go:48` | 同 #4 | `OrgID=&org` | 可见 ✅ |
| 6 | `TestUpdateInstrumentExplicitZeroDeposit_2444`、`TestCreateInstrumentExplicitZeroDeposit_2444` | `instrument_deposit_2444_test.go:54` | ctx `tenant_id` + `org_id` 同值、无 role → 顾客域 → `OrgIDs=[tid]` | `OrgID=&tenantID` | 可见 ✅ |
| 7 | `TestUpdateInstrumentPricingClearsOverride3198`、`TestUpdateInstrumentUnmentionedOverrideKept3198`、`TestUpdateInstrumentBaseRateAndDepositClearsOverride3198`、`TestUpdateInstrumentPricingReadPathParity3198` | `instrument_override_shadow_3198_test.go:117/159/195/239`（复用 2444 路由器） | 同 #6 | `OrgID=&tenantID` | 可见 ✅ |
| 8 | `TestDepositTiers_2321_RejectsReducedAboveFull` | `deposit_tiers_2321_test.go:192` | `MakeSiteAdmin` → `OrgIDs=[oid]` | `OrgID=&orgID` | 可见 ✅（期望 400 不变） |
| 9 | `TestBindScoped2883Callsites`（`UPDATE_INSTRUMENT`） | `bind_scoped_2883_test.go:89` + 夹具 `:63-78` | `Role=ADMIN`、`tid != oid`、无 `site_members` → `OrgIDs=[oid]` | `OrgID=&fx.orgID`（本分支已按 D9 补） | 可见 ✅ |
| 10 | `TestBindMigration2878_BindFailure`、`TestBindMigration2878_BusinessBranch` | `bind_migration_2878_test.go:141` + 夹具 `:103-106` | `Role=ADMIN`、`tid != oid` + `site_members(site=f.siteID)` → `SiteIDs=[f.siteID]` | `OrgID=nil`、`SiteID=nil`（仅 `current_site_id`）→ **命不中** | ❌ 需按 D6（Rev 3）补 `OrgID` + `SiteID` |

不在回归面的 8 个 grep 命中文件（只触及**别的** handler 或只在 `ShouldBindJSON` 前返回）：`bind_error_2603_test.go`（`UpdateInstrumentStatus`）、`bind_error_2604_test.go`（`BatchDeleteInstruments` 的空 id → 40002 在删库前返回）、`bind_error_2608_test.go` / `error_message_2639_test.go` / `promo_override_1863_test.go` / `write_attribution_2260_test.go`（`UpdateInstrumentPromoOverride`）、`instrument_batch_2519_test.go`（状态更新）、`instrument_leftovers_scope_2276_test.go`（状态/设价/排序）。

**缺陷链（Issue 复现 ↔ 代码事实）**

1. 操作者是网点 A 的 `site_member`（持 `instrument:update` / `instrument:delete`，事实 7/8）。
2. 他知道同租户网点 B 的乐器 ID（列表虽已按网点过滤，ID 可从订单、导出、日志、旧链接等渠道获得）。
3. 他对网点 B 的乐器发起 `PUT /api/instruments/:id`（或 `DELETE /api/instruments/:id`）→ handler 只查 `id + tenant_id`（事实 3/4）→ 通过 → 写库成功。**跨租户已被 tenant 作用域拦住（404），但同租户跨网点完全无隔离。**

## 变更设计（实现前锁定）

### D1 单一可见性谓词：`resolveInstrumentScope`（`backend/handlers/api.go`）

把 `applyInstrumentListScope` 的判定体抽成可复用的作用域值 + 单一应用函数，**列表行为逐字不变**：

```go
type instrumentScope struct {
	SiteIDs []string // 非 nil → site_id IN (?)
	OrgIDs  []string // 非 nil → org_id IN (?)
	Deny    bool     // 员工域角色但无法解析可见范围 → 写路径 fail-closed
}

func resolveInstrumentScope(db *gorm.DB, ctx context.Context) instrumentScope
func (s instrumentScope) apply(q *gorm.DB) *gorm.DB
func applyInstrumentListScope(db *gorm.DB, ctx context.Context, q *gorm.DB) *gorm.DB {
	return resolveInstrumentScope(db, ctx).apply(q) // 列表/导出/台账/排序 全部沿用，不新增分支
}
```

- 判定顺序与现状一致：`business_role ∈ {site_admin, site_member}` 且 `site_members` 非空 → `SiteIDs`；否则 `GetVisibleOrgIDs` 非 nil → `OrgIDs`；`nil` → 不过滤（`system_admin` / `platform_staff` / 顾客域）。
- `Deny` **只**对写路径生效（`apply()` 忽略它，列表 zero-diff）：`business_role ∈ {site_admin, site_member, merchant_admin}` 且 `OrgIDs == nil` 且无 `SiteIDs` → `Deny=true`（即「有租户、却没有可解析组织」的异常令牌）。`GetVisibleOrgIDs` 返回 error 时同样 `Deny=true`（现状列表在此分支 fail-open，保持不变）。

### D2 写路径哨兵：`loadInstrumentForWrite`（`backend/handlers/instrument.go`）

```go
const (
	writeScopeOK = iota
	writeScopeNotFound
	writeScopeForbidden
)
func loadInstrumentForWrite(db *gorm.DB, ctx context.Context, tenantID, id string) (*models.Instrument, int)
```

- `tenantID == ""` 或 `id` 空 → `NotFound`（与现状 404 一致）。
- 先按 `id + tenant_id` + `resolveInstrumentScope(...).apply(...)` 取行：命中 → `OK`。
- 未命中且 `Deny` → `Forbidden`（不查存在性）。
- 未命中且可行 → 再做一次**只按 `id + tenant_id`** 的存在性探测：存在 → `Forbidden`（403），不存在 → `NotFound`（404）。存在性只在**同租户内**探测，不泄露其他租户。

### D3 接线

| 端点 | 改动 |
|---|---|
| `PUT /api/instruments/:id`（`UpdateInstrument`） | 取数（`instrument.go:536`）换成 `loadInstrumentForWrite`；`Forbidden` → `403 / 40300 / 无权操作该乐器：超出当前账号的数据范围`，`NotFound` → 现有 `404 / 40401` 不变 |
| `DELETE /api/instruments/:id`（`DeleteInstrument`） | `deleteInstrumentWithChecks` 增加 `ctx` 形参并改用同一哨兵；新增 reason `access denied` → `403 / 40300 / 同上中文文案`；其余 reason 映射不变 |
| `DELETE /api/instruments/batch`（`BatchDeleteInstruments`） | 同一函数、同一 reason；`failed[]` 增加 `{"id": ..., "reason": "access denied"}`，其余语义（部分成功）不变 |

- 写库语句保持 `id + tenant_id`（行已被哨兵校验过；不加 org/site 条件，避免给 `site_id` 调拨后的行制造二义性）。
- 新 403 文案为**中文**（事实 11），前端 L2 透传；不新增 ASCII 字面量。

### D4 不动的东西（防越界）

- `applyInstrumentListScope` 的 SQL 形状、调用点集合、列表/导出/台账/排序行为：**零 diff 语义**。
- `middleware.GetVisibleOrgIDs` / `ApplyOrgScope`：不改（本单只消费）。
- 前端：零改动（事实 10）。
- 兄弟 by-ID 端点（status / batch/status / batch-pricing / media ×6 / scrap / lost / restore / `GET /api/instruments/:id`）：不在本单，已在 **#3246** 立项（D7）。

### D5（Rev 2）R8 runner 的归属化实现（`scripts/verify-3241.sh` → `row_r8`）

伪代码（只改 `row_r8`，其余行不动）：

```bash
row_r8() {
  ARTIFACT="$OUT_DIR/R8-ascii-gate.txt"; BODY="$WORK/r8.body"; : > "$BODY"

  # 0) base ref 解析（不得静默取 HEAD）
  base_ref="${BASE_REF:-}"
  [ -n "$base_ref" ] || base_ref="$(jq -r '.base_sha // empty' "$OUT_DIR/claim-base.json" 2>/dev/null)"
  [ -n "$base_ref" ] || base_ref="origin/develop"
  git rev-parse --verify "$base_ref^{commit}" >/dev/null 2>&1 || exit 2   # 基础设施错误：ERROR: 后 exit 2，不产出 PASS artifact

  # 1) branch 扫描（当前工作树；清掉外部覆盖，避免环境变量污染）
  ( unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$WORK/r8-branch.log" 2>&1; br_rc=$?
  # 2) base 扫描（抽取集与 pre-ready P22 一致；cwd = scratch 目录，用该树自己的基线）
  for p in scripts/scan-ascii-messages.sh docs/ops/ascii-message-baseline.txt \
           docs/ops/ascii-message-expr-baseline.txt backend/handlers backend/middleware; do
    git archive "$base_ref" "$p" | tar -x -C "$WORK/r8-base"
  done
  ( cd "$WORK/r8-base" && unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE
    bash scripts/scan-ascii-messages.sh --check ) > "$WORK/r8-base.log" 2>&1; base_rc=$?

  # 3) rc 契约：0/1 可用；其它（含 PARSE_ERROR>0）→ exit 2，不得当 PASS 也不得当 0
  #    base 扫描不可用（抽取失败 / rc∉{0,1} / PARSE_ERROR>0）→ exit 2
  # 4) 键集差（LC_ALL=C，与 P22 的 p22_setdiff_count 同实现）
  #    ASCII_NEW_LITERAL = |branch NEW_ASCII keys − base NEW_ASCII keys|
  #    ASCII_NEW_EXPR    = |branch NEW_EXPR  keys − base NEW_EXPR  keys|
  #    ASCII_PARSE_ERROR = branch PARSE_ERROR（必须 0）
  #    ASCII_SCAN_EXIT   = 0 ⇔ 以上三项全 0
}
```

- artifact 头部保留原有 `# ASCII …` 原始统计行，并加两行 `# ASCII raw_branch …` / `# ASCII raw_base <base_ref> …`（含 `NEW_ASCII=` / `NEW_EXPR=` / `PARSE_ERROR=` / `rc=`）以便审计；这些是注释行，不作为合同 token。
- 合同 token 仍只 4 个（`ASCII_NEW_LITERAL` / `ASCII_NEW_EXPR` / `ASCII_PARSE_ERROR` / `ASCII_SCAN_EXIT`），名字与期望值不变（D12）。
- runner 顶部用法注释的 `r8` 描述同步改成「归属化文案闸」。

### D6（Rev 3）回归面：既有夹具按可见范围补字段（Option A）

```go
// backend/handlers/bind_scoped_2883_test.go（Rev 2 已实现；Rev 3 仅确认，不再改）
db.Create(&models.Instrument{
    ID: instrumentID, TenantID: fx.tenantID, OrgID: &fx.orgID, SN: "SN2883" + ...,
    CurrentSiteID: &siteUUID, StockStatus: "in_stock", RepairStatus: "repair_in_progress",
})

// backend/handlers/bind_migration_2878_test.go（Rev 3 新增，2 个字段）
db.Create(&models.Instrument{
    ID: f.instrument, TenantID: f.tenantID, OrgID: &f.orgID, SiteID: &siteUUID,
    SN: "SN2878" + ..., CurrentSiteID: &siteUUID,
    StockStatus: "in_stock", RepairStatus: "repair_in_progress",
})
```

- **只加字段**：路由、用例集合、期望（`INSTRUMENT_UPDATE` 仍 `400 / 40002` + bindmsg 中文文案）一字不改；`f.siteID` / `f.orgID` 的既有生成方式不动。
- `OrgID` 与 `SiteID` **两个都补**：2878 的 actor 走网点成员分支（`SiteIDs=[f.siteID]`），只补 `OrgID` 仍会 403；补 `SiteID` 命中主路径，补 `OrgID` 覆盖「成员关系解析失败时回退 org 作用域」这一路径，夹具不依赖单一路径。
- 不调整该夹具里 `sites.org_id`（`siteOrg`）与 actor `org_id`（`f.orgID`）的既有不一致：本单只保证写路径可见，改动组织关系会波及同文件另外 19 个绑定用例的既有语义（超出本单）。
- 与生产一致性：`CreateInstrument` 必写 `site_id`（来自请求）并 `org_id`（优先取 `sites.org_id`，回退 actor org），补字段后夹具与生产写入形状同形（事实 19 的根因）。
- `scripts/verify-3241.sh` 的 `row_r7` 同步扩为**三组 selector** 并 emit/check `REG_BIND_SUITE_EXIT`：`scope` = `TestInstrumentWriteScope3241`；`crud` = 枚举表 #1–#8 的用例名（含 `TestUpdateInstrument` / `TestUpdateInstrumentPricingField` / `TestOrdersInstrumentsDelete_ExplicitScope_2261` / 3198 四例 / `TestDepositTiers_2321_RejectsReducedAboveFull`）；`bind` = `TestBindScoped2883Callsites` + `TestBindMigration2878`（`TestBindMigration2878` 用前缀匹配以同时覆盖 `_BindFailure` 与 `_BusinessBranch`）。

## Bug Reflection Matrix

| 项 | 内容 |
|----|------|
| symptom | 网点 A 的员工改/删同租户网点 B 的乐器：HTTP 200 + 落库（Issue 正文） |
| trigger | 请求方 `business_role ∈ {site_admin, site_member}`，目标乐器 `site_id` / `org_id` 不在其可见集合（事实 1/2/3/4） |
| root cause | 列表侧有可见性谓词（事实 5/6），写路径（单条 update / 单条 delete / 批量 delete）只有 tenant 谓词；`ExplicitTenantScope` 关掉的是 GORM 自动租户范围，不是组织范围 |
| test blind spot | 既有用例只覆盖「跨租户 404」（`instruments_write_2276_test.go`、`instrument_leftovers_scope_2276_test.go`），**没有**同租户跨网点用例，因此缺陷在两轮审计下仍全绿 |
| same-class paths | ①状态更新 `PUT /api/instruments/:id/status`、②批量状态 `PUT /api/instruments/batch/status`、③批量设价 `PUT /api/instruments/batch-pricing`、④媒体写入 6 个端点、⑤报废 `POST /api/instruments/:id/scrap`、⑥丢失/找回 `POST /api/instruments/:id/lost` 与 `POST /api/instruments/:id/restore`（第三套自写谓词且 fail-open，事实 9）、⑦读取面 `GET /api/instruments/:id` → 全部转 **#3246** |
| fix layer | HTTP handler 取数层（`UpdateInstrument` / `deleteInstrumentWithChecks`），谓词复用列表层单一 owner，不下沉到 GORM 回调（会波及 public/user 路由） |
| red-green | 红：修前 `PUT`/`DELETE` 跨网点 = 200 且落库（R1/R2 的 `*_HTTP` 期望 403、`*_UNCHANGED` 期望 1，直接对旧实现取证必失败）；绿：修后 403 + 零写库 |
| prevention | R1–R5 运行期断言（含 fail-closed 与跨租户回归）+ R7 三组回归 selector（**Rev 3：影响面按「触及三个写 handler 的全量用例族」枚举**，10 族逐一给出可见性判定并进合同 token）+ R8 ASCII 文案闸（**归属化**：只拦本单新增的纯 ASCII `"message"` / 风险表达式，不替 #3123 的存量基线漂移背书，口径与 `pre-ready` P22 一致）；文档契约同批更新（R6） |
| rework history（Rev 3） | R1：R8 期望值与修前树基线漂移矛盾（`fixture_mismatch`）→ Rev 2 改归属化口径；R2：R7 selector 漏收 `bind_migration_2878_test.go`（`plan_gap`，P5 报 `TestBindMigration2878_BindFailure`）→ Rev 3 改为全量枚举 + 新增 `REG_BIND_SUITE_EXIT`。两轮都源自「计划的影响面口径与机器 gate 口径不一致」，教训是**回归面必须由 grep 全量枚举反推，不靠抽样断言** |
| dependency | 无前置 Issue；#3246 依赖本单抽出的谓词（拓扑序：本单 → #3246） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 网点域更新按可见范围隔离：本网点可改；同租户跨网点（`site_admin` 与 `site_member` 两种 actor）403 且**零写库**；多网点员工（两条 `site_members`）两处都可改 | `backend/handlers/instrument.go`、`backend/handlers/api.go`、`backend/handlers/instrument_scope_3241_test.go` | `PUT /api/instruments/:id`（`UpdateInstrument`） | 修后工作树；fixture：tenant T、org OA/OB、site SA/SB、乐器 IA(site SA, org OA)/IB(site SB, org OB)；actor = SA 的 `site_member`/`site_admin`（含/不含 `site_members` 行） | Go / 一次性测试库 | 本网点 200 且字段生效；跨网点 403 且 `description`/`sn` 原值不变；多网点 actor 对 SA+SB 均 200 | `bash scripts/verify-3241.sh r1` → `docs/evidence/3241/R1-update-site-scope.txt` |
| R2 网点域删除按可见范围隔离：本网点单条删除 200 + 行消失；跨网点单条 403 + 行保留；批量混合 [本网点, 跨网点] → `deleted=[本网点]`、`failed=[{跨网点, access denied}]`、跨网点行保留 | `backend/handlers/instrument.go`、`backend/handlers/instrument_scope_3241_test.go` | `DELETE /api/instruments/:id`、`DELETE /api/instruments/batch` | 修后工作树；fixture 同 R1（乐器均无关联订单、非在租） | Go / 一次性测试库 | 本网点删除成功且行消失；跨网点单条与批量均**不写库**且行保留；批量响应含 `access denied` | `bash scripts/verify-3241.sh r2` → `docs/evidence/3241/R2-delete-site-scope.txt` |
| R3 租户隔离回归：跨租户 update 仍 404、delete 仍 404（不得因新谓词变成 403 而泄露其他租户存在性） | `backend/handlers/instrument.go`、`backend/handlers/instrument_scope_3241_test.go` | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | 修后工作树；actor = tenant T2 的 `site_admin`；目标乐器属 tenant T1 | Go / 一次性测试库 | 两者均 404；T1 乐器字段不变、行保留 | `bash scripts/verify-3241.sh r3` → `docs/evidence/3241/R3-tenant-isolation.txt` |
| R4 商户级子树：`merchant_admin`（`tid==oid`、`ADMIN`）可改/删本商户**子网点**乐器（200）；同租户但组织不在子树内 → 403 且零写库；商户直属员工（`STAFF`、`tid==oid`、无 `site_members`）可改本商户**根 org** 乐器（200，其可见集按现有谓词为 `[oid]`，事实 14，不扩面） | `backend/handlers/instrument.go`、`backend/handlers/api.go`、`backend/handlers/instrument_scope_3241_test.go` | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | 修后工作树；fixture：注入 httptest IAM 组织树（商户根 M → 网点组织 S1/S2，另一棵 O 不相关），乐器 org=S2 / org=O / org=M | Go / 一次性测试库 | 子树 200 且生效；`org=O` 403 且字段不变；根 org 200（组织树经真实 `services.IAMClient` 解析，不用 nil 客户端降级路径） | `bash scripts/verify-3241.sh r4` → `docs/evidence/3241/R4-merchant-subtree.txt` |
| R5 fail-closed：`business_role=site_member` 但 `oid` 为空且无 `site_members` 行（异常令牌）→ update/delete 均 403 且零写库（不得因为「解析不到范围」而放行） | `backend/handlers/api.go`、`backend/handlers/instrument.go`、`backend/handlers/instrument_scope_3241_test.go` | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | 修后工作树；actor = `TestActor{TenantID: T, OrgID: "", Role: "STAFF"}` | Go / 一次性测试库 | 403 + 字段不变 + 行保留（列表谓词行为不变，回归由 R7 承担） | `bash scripts/verify-3241.sh r5` → `docs/evidence/3241/R5-fail-closed.txt` |
| R6 文档契约：`PUT /api/instruments/:id` 增 `403 / 40300` 行 + 数据范围说明；`DELETE /api/instruments/:id` 增 `403 / 40300` 行；`DELETE /api/instruments/batch` 的 `failed.reason` 增 `access denied`；`docs/spec/permissions.md` §3.2.1 增「编辑/删除按可见范围（本网点/本商户子树）」 | `docs/spec/api/api.md`、`docs/spec/permissions.md` | 静态文档 | 修后工作树 | 仓库文本 | 4 处改动全部存在且与代码文案逐字一致；文档内不残留「仅 tenant 作用域」的旧表述 | `bash scripts/verify-3241.sh r6` → `docs/evidence/3241/R6-docs.txt` |
| R7 既有用例族回归 + 编译 + 回归面全量枚举（Rev 3）：① 本单定向 `TestInstrumentWriteScope3241`；② 更新/删除用例族（CRUD / update / batch-delete / explicit-scope / deposit-2444 / 3198 ×4 / deposit-tiers）；③ 绑定错误面用例族（`TestBindScoped2883Callsites` + `TestBindMigration2878`，两处既有夹具按 D6 补可见范围字段后**断言一字不改**）；④ `go build ./...`；⑤ `go test ./... -run '^$'` 编译冒烟 | `backend/handlers/instrument.go`、`backend/handlers/api.go`、`backend/handlers/bind_scoped_2883_test.go`、`backend/handlers/bind_migration_2878_test.go` | 三组定向 `go test ./handlers -run <regex>`（scope / crud / bind）+ `go build ./...` + 编译冒烟 `go test ./... -run '^$'` | 修后工作树 | Go 1.25 / 一次性测试库 | 五组命令 exit 0；`bindScoped2883Instrument`（`OrgID`）与 `setupBindFixture2878`（`OrgID` + `SiteID`）补字段后仍断言字段绑定错误（断言语义不变）；枚举覆盖 `### 回归面完整枚举（Rev 3）` 的 10 族 | `bash scripts/verify-3241.sh r7` → `docs/evidence/3241/R7-regression.txt` |
| R8 文案闸（**归属化**）：本单新增的 403 中文文案不得产生**本单归属**的纯 ASCII `"message"` 字面量增量，也不得新增 `err.Error()` 类表达式增量；修前树已存在的基线漂移（#3123 的 `technician_profile.go` 键）不计入本单 | `backend/handlers/instrument.go`、`scripts/verify-3241.sh` | `bash scripts/verify-3241.sh r8`（runner 内三步：① 当前树 `bash scripts/scan-ascii-messages.sh --check`；② 从 base ref 抽取「`scripts/scan-ascii-messages.sh` + `docs/ops/ascii-message-baseline.txt` + `docs/ops/ascii-message-expr-baseline.txt` + `backend/handlers` + `backend/middleware`」到 scratch 目录后再跑一次 `--check`；③ 键集差 `comm -13 base branch`） | 修后工作树 + base ref（解析顺序：`BASE_REF` 环境变量 → `docs/evidence/3241/claim-base.json` 的 `.base_sha` → `origin/develop`）；两次扫描都 `unset ASCII_SCAN_ROOT ASCII_BASELINE ASCII_EXPR_BASELINE` | 仓库文本扫描（Go 工具链无关） | `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0`、`ASCII_SCAN_EXIT=0`；base 扫描不可用（抽取失败 / base `PARSE_ERROR>0` / rc∉{0,1}）→ exit 2 基础设施错误，**不得**判 PASS | `bash scripts/verify-3241.sh r8` → `docs/evidence/3241/R8-ascii-gate.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | tenant T + org OA/OB + site SA/SB + 乐器 IA/IB + `users`/`site_members` 行；actor = SA 域员工（`site_member` 与 `site_admin` 各一遍，另加一个同时属 SA/SB 的多网点员工） | `PUT /api/instruments/:id` → `UpdateInstrument`（真实 gin 路由 + `ExplicitTenantScope`） | `docs/evidence/3241/R1-update-site-scope.txt` | `UP_OWN_HTTP=200`、`UP_OWN_APPLIED=1`、`UP_MULTI_SITE_HTTP=200`、`UP_MULTI_SITE_SECOND_HTTP=200`、`UP_OTHER_SITE_ADMIN_HTTP=403`、`UP_OTHER_SITE_STAFF_HTTP=403`、`UP_OTHER_SITE_DESC_UNCHANGED=1` | 去掉谓词（旧实现）→ `UP_OTHER_SITE_*_HTTP` 变 `200`、`UP_OTHER_SITE_DESC_UNCHANGED` 变 `0` |
| R2 | 同 R1（另 seed 两行无订单、非在租乐器供删除） | `DELETE /api/instruments/:id`、`DELETE /api/instruments/batch` | `docs/evidence/3241/R2-delete-site-scope.txt` | `DEL_OWN_HTTP=200`、`DEL_OWN_GONE=1`、`DEL_OTHER_SITE_HTTP=403`、`DEL_OTHER_SITE_KEPT=1`、`BDEL_DELETED_OWN=1`、`BDEL_FAILED_OTHER=1`、`BDEL_OTHER_KEPT=1`、`BDEL_REASON_AD=1` | 去掉谓词 → `DEL_OTHER_SITE_HTTP` 变 `200`、`DEL_OTHER_SITE_KEPT` 变 `0`、`BDEL_OTHER_KEPT` 变 `0` |
| R3 | tenant T1 乐器 + tenant T2 的 `site_admin` actor | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | `docs/evidence/3241/R3-tenant-isolation.txt` | `XT_UPDATE_HTTP=404`、`XT_UPDATE_DESC_UNCHANGED=1`、`XT_DELETE_HTTP=404`、`XT_DELETE_KEPT=1` | 把租户条件换成「先全库取行再判 403」→ `XT_UPDATE_HTTP` 变 `403`（泄露跨租户存在性） |
| R4 | httptest IAM 组织树：M → S1/S2；另 O（无父）；乐器 org=S2、org=O、org=M；actor = `merchant_admin`（M）与商户直属员工（M，无 `site_members`） | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | `docs/evidence/3241/R4-merchant-subtree.txt` | `MA_SUBTREE_UPDATE_HTTP=200`、`MA_SUBTREE_DELETE_HTTP=200`、`MS_ROOT_UPDATE_HTTP=200`、`MA_OUTSIDE_HTTP=403`、`MA_OUTSIDE_DESC_UNCHANGED=1` | 把 org 子树退化成 `oid` 相等（不解析 IAM）→ `MA_SUBTREE_UPDATE_HTTP` 变 `403`；把谓词退化成「同租户全放行」→ `MA_OUTSIDE_HTTP` 变 `200` |
| R5 | tenant T + `site_members` 空 + actor `{TenantID: T, OrgID: "", Role: "STAFF"}` | `PUT /api/instruments/:id`、`DELETE /api/instruments/:id` | `docs/evidence/3241/R5-fail-closed.txt` | `NS_UPDATE_HTTP=403`、`NS_DELETE_HTTP=403`、`NS_DESC_UNCHANGED=1` | 把 `Deny` 分支删掉（沿用列表 fail-open）→ `NS_UPDATE_HTTP` 变 `200`、`NS_DESC_UNCHANGED` 变 `0` |
| R6 | 修后工作树的两份文档 | `rg` 静态断言（`docs/spec/api/api.md` §5.5.2 / §5.7.4 / §5.7.5、`docs/spec/permissions.md` §3.2.1） | `docs/evidence/3241/R6-docs.txt` | `DOC_PUT_403_ROW=1`、`DOC_DELETE_403_ROW=1`、`DOC_BDEL_REASON_ROW=1`、`DOC_SCOPE_STATEMENT=1`、`DOC_CONTRADICTION=0` | 任一文档缺行 → 对应 token 变 `0`；文档仍写「仅 tenant 作用域」→ `DOC_CONTRADICTION` 变 `1` |
| R7 | 修后工作树 + 一次性测试库 + Go 1.25（`origin/issue-3241` 的 fix 提交 + 本轮夹具补字段） | 三组定向 `go test ./handlers -run ...`（scope / crud / bind）+ `go build ./...` + `go test ./... -run '^$'` | `docs/evidence/3241/R7-regression.txt` | `REG_SCOPE_SUITE_EXIT=0`、`REG_CRUD_SUITE_EXIT=0`、`REG_BIND_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 漏补 `setupBindFixture2878` 的 `OrgID`/`SiteID` → `REG_BIND_SUITE_EXIT` 非 `0`（P5 已实证：`--- FAIL: TestBindMigration2878_BindFailure`，comment #4）；漏补 `bindScoped2883Instrument` 的 `OrgID` → `REG_BIND_SUITE_EXIT` 非 `0`；漏改某调用点 → `BUILD_EXIT` 非 `0` |
| R8 | 修后工作树 + base ref（`claim-base.json` 的 `.base_sha`，缺省 `origin/develop`）；base 抽取集与 pre-ready P22 相同（scanner + 两份基线 + `backend/handlers` + `backend/middleware`） | `bash scripts/verify-3241.sh r8`（两次 `scan-ascii-messages.sh --check` + `comm -13` 键集差） | `docs/evidence/3241/R8-ascii-gate.txt` | `ASCII_SCAN_EXIT=0`、`ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0` | ① 403 文案写成纯 ASCII 英文 `"access denied…"` → branch-only `ASCII_NEW_LITERAL=1`；② `"message": err.Error()` → branch-only `ASCII_NEW_EXPR=1`；③ 判定退回裸 `--check`（不做键集差）→ `ASCII_NEW_LITERAL=1`（trunk 键被误算成本单增量，即 Rev 1 的不可满足形态）；④ base 扫描不可用 → `ASCII_SCAN_EXIT=2`（基础设施错误，不得当 0） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3241/R1-update-site-scope.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R2-delete-site-scope.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R3-tenant-isolation.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R4-merchant-subtree.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R5-fail-closed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R6-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R7-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3241/R8-ascii-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3241.sh r1` | `docs/evidence/3241/R1-update-site-scope.txt` | exit 0；首行 provenance；`./handlers` 定向用例（`-run 'TestInstrumentWriteScope3241/update'`）输出 `UP_OWN_HTTP=200`、`UP_OWN_APPLIED=1`、`UP_MULTI_SITE_HTTP=200`、`UP_MULTI_SITE_SECOND_HTTP=200`、`UP_OTHER_SITE_ADMIN_HTTP=403`、`UP_OTHER_SITE_STAFF_HTTP=403`、`UP_OTHER_SITE_DESC_UNCHANGED=1`；末行 `RESULT: PASS` | `UP_OWN_HTTP=200`、`UP_OWN_APPLIED=1`、`UP_MULTI_SITE_HTTP=200`、`UP_MULTI_SITE_SECOND_HTTP=200`、`UP_OTHER_SITE_ADMIN_HTTP=403`、`UP_OTHER_SITE_STAFF_HTTP=403`、`UP_OTHER_SITE_DESC_UNCHANGED=1` | 旧实现（无谓词）→ `UP_OTHER_SITE_ADMIN_HTTP` 与 `UP_OTHER_SITE_STAFF_HTTP` 变 `200`，`UP_OTHER_SITE_DESC_UNCHANGED` 变 `0` | dev |
| R2 | `bash scripts/verify-3241.sh r2` | `docs/evidence/3241/R2-delete-site-scope.txt` | exit 0；首行 provenance；输出 `DEL_OWN_HTTP=200`、`DEL_OWN_GONE=1`、`DEL_OTHER_SITE_HTTP=403`、`DEL_OTHER_SITE_KEPT=1`、`BDEL_DELETED_OWN=1`、`BDEL_FAILED_OTHER=1`、`BDEL_OTHER_KEPT=1`、`BDEL_REASON_AD=1`；末行 `RESULT: PASS` | `DEL_OWN_HTTP=200`、`DEL_OWN_GONE=1`、`DEL_OTHER_SITE_HTTP=403`、`DEL_OTHER_SITE_KEPT=1`、`BDEL_DELETED_OWN=1`、`BDEL_FAILED_OTHER=1`、`BDEL_OTHER_KEPT=1`、`BDEL_REASON_AD=1` | 旧实现 → `DEL_OTHER_SITE_HTTP` 变 `200`、`DEL_OTHER_SITE_KEPT` 变 `0`、`BDEL_OTHER_KEPT` 变 `0` | dev |
| R3 | `bash scripts/verify-3241.sh r3` | `docs/evidence/3241/R3-tenant-isolation.txt` | exit 0；首行 provenance；输出 `XT_UPDATE_HTTP=404`、`XT_UPDATE_DESC_UNCHANGED=1`、`XT_DELETE_HTTP=404`、`XT_DELETE_KEPT=1`；末行 `RESULT: PASS` | `XT_UPDATE_HTTP=404`、`XT_UPDATE_DESC_UNCHANGED=1`、`XT_DELETE_HTTP=404`、`XT_DELETE_KEPT=1` | 先全库取行再判 403 → `XT_UPDATE_HTTP` 变 `403`（跨租户存在性泄露） | dev |
| R4 | `bash scripts/verify-3241.sh r4` | `docs/evidence/3241/R4-merchant-subtree.txt` | exit 0；首行 provenance；httptest IAM 组织树注入后输出 `MA_SUBTREE_UPDATE_HTTP=200`、`MA_SUBTREE_DELETE_HTTP=200`、`MS_ROOT_UPDATE_HTTP=200`、`MA_OUTSIDE_HTTP=403`、`MA_OUTSIDE_DESC_UNCHANGED=1`；末行 `RESULT: PASS` | `MA_SUBTREE_UPDATE_HTTP=200`、`MA_SUBTREE_DELETE_HTTP=200`、`MS_ROOT_UPDATE_HTTP=200`、`MA_OUTSIDE_HTTP=403`、`MA_OUTSIDE_DESC_UNCHANGED=1` | nil IAM 客户端降级为 `[oid]` → `MA_SUBTREE_UPDATE_HTTP` 变 `403`；谓词退化为同租户全放行 → `MA_OUTSIDE_HTTP` 变 `200` | dev |
| R5 | `bash scripts/verify-3241.sh r5` | `docs/evidence/3241/R5-fail-closed.txt` | exit 0；首行 provenance；输出 `NS_UPDATE_HTTP=403`、`NS_DELETE_HTTP=403`、`NS_DESC_UNCHANGED=1`；末行 `RESULT: PASS` | `NS_UPDATE_HTTP=403`、`NS_DELETE_HTTP=403`、`NS_DESC_UNCHANGED=1` | 删掉 `Deny` 分支 → `NS_UPDATE_HTTP` 变 `200`、`NS_DESC_UNCHANGED` 变 `0` | dev |
| R6 | `bash scripts/verify-3241.sh r6` | `docs/evidence/3241/R6-docs.txt` | exit 0；首行 provenance；`rg` 文档断言输出 `DOC_PUT_403_ROW=1`、`DOC_DELETE_403_ROW=1`、`DOC_BDEL_REASON_ROW=1`、`DOC_SCOPE_STATEMENT=1`、`DOC_CONTRADICTION=0`；末行 `RESULT: PASS` | `DOC_PUT_403_ROW=1`、`DOC_DELETE_403_ROW=1`、`DOC_BDEL_REASON_ROW=1`、`DOC_SCOPE_STATEMENT=1`、`DOC_CONTRADICTION=0` | 文档缺 403 行 → 对应 token 变 `0`；残留旧口径 → `DOC_CONTRADICTION` 变 `1` | dev |
| R7 | `bash scripts/verify-3241.sh r7` | `docs/evidence/3241/R7-regression.txt` | exit 0；首行 provenance；三组定向用例（scope / crud / bind）+ `go build ./...` + `./...` 编译冒烟（`-run '^$'`）的退出码进 token：`REG_SCOPE_SUITE_EXIT=0`、`REG_CRUD_SUITE_EXIT=0`、`REG_BIND_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`；末行 `RESULT: PASS` | `REG_SCOPE_SUITE_EXIT=0`、`REG_CRUD_SUITE_EXIT=0`、`REG_BIND_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | 漏补任一既有夹具的可见范围字段 → `REG_BIND_SUITE_EXIT` 非 `0`；漏改某调用点 → `BUILD_EXIT` 非 `0` | dev |
| R8 | `bash scripts/verify-3241.sh r8` | `docs/evidence/3241/R8-ascii-gate.txt` | exit 0；首行 provenance；**归属化**文案闸（branch `NEW_ASCII` / `NEW_EXPR` 键集 − base 键集）输出 `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0` 与归属化判定退出码 `ASCII_SCAN_EXIT=0`；末行 `RESULT: PASS` | `ASCII_NEW_LITERAL=0`、`ASCII_NEW_EXPR=0`、`ASCII_PARSE_ERROR=0`、`ASCII_SCAN_EXIT=0` | ① 新 403 文案写成纯 ASCII 英文 → branch-only `ASCII_NEW_LITERAL` 非 `0`；② `err.Error()` 直出 `message` → branch-only `ASCII_NEW_EXPR` 非 `0`；③ 退回裸 `--check`（不归属化）→ `ASCII_NEW_LITERAL=1`、`ASCII_SCAN_EXIT=1`；④ base 扫描不可用 → `ASCII_SCAN_EXIT=2` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 路由注册 | `backend/main.go:366`（PUT）、`:418`（单条 DELETE）、`:420`（批量 DELETE） | 三处均只 `ExplicitTenantScope` + `RequireCusPerm`（事实 1/2） |
| 写 handler | `backend/handlers/instrument.go:520`（UpdateInstrument）、`:1161`（deleteInstrumentWithChecks）、`:1184`、`:1210` | 取数只 `id + tenant_id`（事实 3/4） |
| 可见性谓词 | `backend/handlers/api.go:355`；`backend/handlers/repair.go:589` | 网点域按 `site_members`（多网点），否则 `ApplyOrgScope`（事实 5/8） |
| 组织作用域 | `backend/middleware/iam.go:690`（`GetVisibleOrgIDs`）、`:751`（`ApplyOrgScope`） | `nil` = 不过滤；`err` 现状 fail-open（事实 6） |
| 业务角色派生 | `backend/middleware/iam.go:625-671` | `site_member` / `merchant_admin` 的判定依据（事实 7） |
| 第三套谓词 | `backend/handlers/instrument_loss.go:46-73` | lost/restore 自写 + `current_site_id` NULL 时 fail-open（事实 9）→ #3246 |
| 前端错误映射 | `frontend-pc/src/services/errorMessages.js:28`；`frontend-pc/src/pages/admin/instrument/Detail.jsx:149-165` | `40300` 已映射，零前端改动（事实 10） |
| 文案闸 | `scripts/scan-ascii-messages.sh`、`docs/ops/ascii-message-baseline.txt` | 新 `"message"` 必须中文（事实 11） |
| 文案闸归属口径（Rev 2） | `~/.config/opencode/scripts/pre-ready-check.sh`（P22 段） | 同一 tool 的归属化判定 = `comm -13 base branch`；R8 与之同源（事实 16） |
| 修前树基线漂移（Rev 2） | `backend/handlers/technician_profile.go:170`、`docs/ops/ascii-message-baseline.txt` | 修前树 `NEW_ASCII=1`（该键不在基线）；与本单 diff 无关（事实 15） |
| 修后树归属增量（Rev 2） | `origin/issue-3241`（`04123ed8e`）vs base `346195e14` | 键集差 = 0、`NEW_EXPR=0`、`PARSE_ERROR=0`（事实 17，scratch 实测） |
| 既有夹具（Rev 3） | `backend/handlers/bind_scoped_2883_test.go:63-78`；`backend/handlers/bind_migration_2878_test.go:103-127` | 两处需补可见范围字段（`OrgID`；后者再加 `SiteID`），断言不变（事实 12/19，D6） |
| 回归面枚举（Rev 3） | `backend/handlers/*_test.go`（18 个 grep 命中文件） | 10 族进入写路径授权分支，8 个文件不在回归面（见 `### 回归面完整枚举（Rev 3）`，事实 13/20） |
| 修后哨兵接线（Rev 3） | `origin/issue-3241` 的 `backend/handlers/instrument.go:1196-1234`、`backend/handlers/api.go:351-421` | `loadInstrumentForWrite` 在 `ShouldBindJSON` **之前**调用（顺序不改，D2/D13 否决 Option B） |
| 端点注册表 | `bash scripts/api-endpoint-check.sh --extract`、`--check` | 本计划（含 Issue body 合并扫描）`OK=60 UNKNOWN=0 TOTAL=60`；follow-up #3246 的 body `OK=17 UNKNOWN=0` |
| 测试库 | `backend/handlers/testfixtures/db.go:140`；#3198 口径（`POSTGRES_*` / `TUNELOOP_TEST_DB`，端口 15433） | 不可达时 `go test` 非 0（禁 skip） |

**差异核对与损坏输入拒绝**

- fixture → 期望值推演（逐条核过）：
  - `site_member`（有 `site_members(SA)`）→ `SiteIDs=[SA]` → IA(SA) 命中 / IB(SB) 未命中 → 403（IB 同租户存在）。
  - 多网点（`site_members(SA)` + `site_members(SB)`）→ `SiteIDs=[SA,SB]` → IA、IB 均命中 → 200。
  - `merchant_admin`（`tid==oid==M`）→ `OrgIDs=getOrgDescendants(M)=[M,S1,S2]` → IA(org S2) 命中 → 200；`org=O` 未命中 → 403。
  - 商户直属员工（`Role=STAFF`、`oid==tid==M`、无 `site_members`）→ `business_role=site_member`（#2681）→ 无 membership → `GetVisibleOrgIDs` 的 `site_member` 分支（非 `repair_technician`）→ `OrgIDs=[M]` → 只有**商户根 org** 的乐器命中（事实 14 / D3b；子树覆盖属授权变更，本单不做）。
  - `{TenantID:T, OrgID:"", Role:"STAFF"}` → `business_role=site_member`、`GetVisibleOrgIDs` → `nil`、无 membership → `Deny=true` → 403。
- 损坏/异常输入拒绝：`tenantID == ""` → `NotFound`（不查库、不 500）；`id` 为空 → 走既有 `40002` 分支；`GetVisibleOrgIDs` 返回 error → 写路径 `Deny`（403），**不**吞错放行。
- 若 `/work` 复核发现 `applyInstrumentListScope` 还有本计划未列出的调用点被本单改动波及 → 先回 Architect 扩矩阵（不得顺手改列表语义）。
- （Rev 3）若 `/work` 复核发现还有**第 11 个**用例族进入写路径授权分支（本轮 grep 未覆盖到的动态注册/子测试）→ 先回 Architect 扩 `### 回归面完整枚举（Rev 3）` 与 R7 selector，不得在实现里改期望值迁就实现。

**工具预检（light 边界）**

- 本轮只读：`gh issue view/list`、`grep`、`sed`、`git log/show`、`bash scripts/api-endpoint-check.sh --check`（本计划 `OK=60 UNKNOWN=0`）、`plan-lint.sh`（PASS）、`contract-tokens.sh --lint-plan`（PASS）。Rev 2 追加只读核对：`git archive` 把 base/branch 的扫描输入抽到 `tmp/` 后各跑一次 `bash scripts/scan-ascii-messages.sh --check`（纯文本扫描，不触 Go 工具链、不改工作树、不建 worktree）。
- Rev 3 只读核对：`grep -rln` 列出 18 个命中测试文件 + 逐文件 `grep -n "models.Instrument{\|TestActor{\|Role:\|InjectContext"` + 读 `git show origin/issue-3241:backend/handlers/{api.go,instrument.go}` 确认哨兵顺序；**未运行** `go test` / `go build` / `pre-ready`（light 边界），故 P5 结论引用 comment #4 的执行日志。
- `/work` 的重命令（`go test` / `go build`）一律经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；不跑全量 `go test ./...`（用 `-run` 定向 + `-run '^$'` 编译冒烟）。
- 盲区：断言全部走 gin 路由 + 一次性测试库，**不覆盖**生产预生产真机联调（无需：本单是纯后端授权面）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 复用 `applyInstrumentListScope` 的判定体（抽 `resolveInstrumentScope`），**不新写谓词** | Architect | Issue 范围明确要求「复用既有可见性谓词，禁止各 handler 另写一套」；列表/导出/台账/排序四处已在用（事实 5） | 已锁定：R1–R5 全部经该谓词断言；R7 证明列表行为未变 |
| **D2** 错误面：租户外 404、租户内可见范围外 403 | Architect | Issue 验收要求「网点员工跨网点 → 403」；跨租户必须保持 404 以免泄露存在性（现状即 404） | 已锁定：R3 断言跨租户仍 404、R1/R2 断言跨网点 403 |
| **D3** 网点域用 `site_members`（多网点），商户域用 org 子树 | Architect | #1911 已把「网点员工的可见集合 = 所有 membership」定成列表口径；按 `oid` 单值会把多网点员工误伤 | 已锁定：R1 含多网点 actor、R4 含子树 actor |
| **D3b** 商户**直属员工**（`STAFF`、`oid==tid`、无 `site_members`）的可见集沿用 `GetVisibleOrgIDs` 的 `[oid]`（＝商户根 org），**不扩面到网点子树** | Owner 决策（本单只记录，不改） | 事实 14：现有谓词只给 `repair_technician` 放行子树（#2849 D6/R7）；把 `STAFF` 也扩到子树属于**授权变更**，不在 Issue「复用既有谓词」范围内；且列表侧早已是同一口径（他们本来就看不到子网点乐器） | 已锁定：R4 只断言「根 org 200」，不把「子网点 403」钉死；如需扩面 → Owner 另立授权 Issue（口径已记入 #3246） |
| **D4** 员工域角色解析不到范围 → 写路径 `Deny`（403） | Architect | 现状 `GetVisibleOrgIDs` 在 `oid==""`/出错时返回 `nil`（列表 fail-open）；写路径不能沿用 | 已锁定：R5；列表 fail-open 本身见 #3246（不在本单） |
| **D5** `instruments.org_id` 为 NULL 的存量乐器：对商户级不可见**也不可写**（与列表同口径） | Architect | 列表已用 `ApplyOrgScope(org_id IN ?)`，NULL 行早已不可见；放宽写路径会与列表口径分裂 | 用户可见影响：商户管理员无法改/删 org 为空的旧乐器（本就读不到）；backfill 归 #3246 |
| **D6** `DELETE /api/instruments/batch` **纳入本单** | Architect | 与单条删除共用 `deleteInstrumentWithChecks`（事实 4）；不修则留下一行代码即可绕过的同族缺口 | 已锁定：R2 含批量行 |
| **D7** 兄弟 by-ID 端点（状态更新 / 批量状态 / 批量设价 / 媒体写入 6 端点 / 报废 / 丢失 / 找回 / `GET /api/instruments/:id` 读取面）**不在本单**，已立 **#3246** | Owner/Architect | Issue「范围」只列 PUT/DELETE；这些端点各带独立语义（媒体写文件、丢失结算、读取面），同批改动会把 size 推到远超 L 且混淆验收 | 已在 Out of Scope 写明 #3246；本单抽出的谓词是 #3246 的前置（拓扑序：本单 → #3246） |
| **D8** 新 403 文案用中文，不加纯 ASCII `"message"` | Architect | `scan-ascii-messages.sh` 禁新增 ASCII 字面量（事实 11）；前端 L2 原样透传中文、L3 已映射 `40300` | 已锁定：R8 |
| **D9（Rev 3 重写）** **两处**既有夹具按可见范围补字段（**非**断言翻转）：`bindScoped2883Instrument` → `OrgID: &fx.orgID`（Rev 2 已实现）；`setupBindFixture2878` → `OrgID: &f.orgID` + `SiteID: &siteUUID` | Architect | 两处 seed 的行都缺 `org_id`/`site_id`，与生产 `CreateInstrument`（必写两列）不一致；断言（400 字段绑定错误）不变；2878 的 actor 走网点成员分支，只补 `OrgID` 仍 403（事实 19） | 已锁定：R7 断言两族仍绿；若 `/work` 发现断言本身需改 → 回 Architect（禁止改 `400 → 403` 迁就实现） |
| **D10** `WARN:CHECK_UNKNOWN_TAG security` / `backend` | Architect | 两个标签不派生检查模块（`prompts/checks/index.tsv` 无此 tag），只标注领域 | 已登记 |
| **D11** 不拆分（2 个产品源文件 + 1 个新测试 + 2 个既有夹具 + 2 份文档 + runner） | Architect | 「按 ID 写路径必须有可见性校验」是**同一不变量**；把 update 与 delete 拆开仍各自可复现 Issue 现象（只剩一半修复） | 若 Owner 要求拆分：S1=update、S2=delete（含 batch），共用谓词由 S1 先行交付 |
| **D12（Rev 2）** R8 文案闸改为**归属化**口径（Option A）：`ASCII_NEW_LITERAL` = branch `NEW_ASCII` 键集 − base 键集，`ASCII_NEW_EXPR` 同口径；token 名与期望值不变；**不**重生成 `docs/ops/ascii-message-baseline.txt`（否决 Option B） | Architect | 事实 15：修前树裸 `--check` = `NEW_ASCII=1`（`technician_profile.go` 键，来自 #3123、基线由 #3132 漏收）→ Rev 1 期望值不可满足；事实 16：`pre-ready` P22 已在用同一归属口径，R8 与 gate 必须同源同结论；事实 17：修后树归属增量实测为 0 | 已锁定：R8 三处（矩阵 / G0 / 合同）同步改口径。失败处置：归属增量 > 0 → 本单自己的文案/表达式违规，`/work` 修实现；base 扫描不可用 → `exit 2` 基础设施错误，禁止降级为 PASS，也禁止退回归属前口径 |
| **D13（Rev 3）** 回归面按「触及 `UpdateInstrument` / `DeleteInstrument` / `BatchDeleteInstruments` 的**全量**用例族」枚举（10 族，见 `### 回归面完整枚举（Rev 3）`），R7 用三组 selector 覆盖（scope / crud / bind），并把 bind 族升为独立 token `REG_BIND_SUITE_EXIT`；**否决** Option B（`ShouldBindJSON` 前移到授权判定之前）与 Option C（把用例排除出 gate） | Architect | 事实 20：Rev 2 的 6 族 selector 与 P5 全量差分口径不一致，导致 R7 绿而 P5 红；Option B 会破坏「不可见/跨租户目标一律 404 或 403、不回 400」的既有语义（R3/D2）；Option C 放弃「绑定错误面不得回退」的守门用例 | 已锁定：R7 三处（矩阵 / G0 / 合同）同步加 token。失败处置：`REG_BIND_SUITE_EXIT` 非 0 → 先修夹具可见范围（D6/D9），**不得**改断言或反选用例；若发现第 11 族 → 回 Architect 扩枚举 |

## Core Update

> `[Core Update Required]`：本单改变的是**已文档化的 API 契约与权限口径**，两份核心文档必须与代码同批更新（先文档、后代码）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §5.5.2（`PUT /api/instruments/:id`）错误响应只列 `50001/50000`，无 403；§5.7.4（`DELETE /api/instruments/:id`）错误表只有 `40400/40900/40901/50000`；§5.7.5 未列 `access denied` reason | §5.5.2 与 §5.7.4 增 `403 / 40300`（文案「无权操作该乐器：超出当前账号的数据范围」）+ 一句数据范围说明（网点域限本网点/本商户子树、商户域限本商户子树、`system_admin`/`platform_staff` 不限）；§5.7.5 的 `failed.reason` 增 `access denied` | 事实 3/4：写路径新增组织级判定，契约必须显式 |
| `docs/spec/permissions.md` | §3.2.1「乐器管理页 操作-权限矩阵」中「编辑（含动态属性）」「删除 / 批量删除」两行**只有 cus_perm，没有数据范围说明** | 两行补「+ 数据范围（本网点 / 本商户子树）；超出范围 → `403 / 40300` 且零写库」，与「查看列表/详情」行同口径 | 事实 1/2/7：权限矩阵缺数据范围描述，是本次缺陷长期未被发现的文档面原因 |

## Out of Scope

- **兄弟 by-ID 端点**（`PUT /api/instruments/:id/status`、`PUT /api/instruments/batch/status`、`PUT /api/instruments/batch-pricing`、`POST /api/instruments/:id/media`、`PUT /api/instruments/:id/media/display`、`DELETE /api/instruments/:id/media/:batch_id`、`DELETE /api/instruments/:id/media/key/:storage_key`、`POST /api/instruments/:id/display-image`、`POST /api/instruments/:id/cover-image`、`POST /api/instruments/:id/scrap`、`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore`、`GET /api/instruments/:id`）→ 另立 **#3246**（本单抽出的谓词是其前置）。
- **`instruments.org_id` 为 NULL 的存量乐器 backfill**、以及 `PUT /api/instruments/:id` 改 `site_id` 但不同步 `org_id` 的数据完整性问题 → #3246 附带项。
- **商户直属员工的可见范围是否扩到网点子树**（事实 14 / D3b）：本单沿用现有谓词 `[oid]`，扩面属授权变更 → 另议（口径记入 #3246）。
- **列表/查询路径的 fail-open 边界**（事实 6：`GetVisibleOrgIDs` 返回 `nil` 时不过滤）→ 本单只让写路径 fail-closed，列表行为保持不变；边界收敛归 #3246。
- **前端改动**：零（`40300` 已映射，事实 10）。
- **模型/迁移**：零 `backend/models/**`、零 `backend/database/migrations/**` 变更。
- **维修任务与身份模型改造**（Issue「不包含」明确排除）。
- **验收工具零改动**：`scripts/plan-lint.sh`、`scripts/pre-ready-check.sh`、`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/scan-ascii-messages.sh`、`scripts/tests/**` 零 diff。
- **基线重生成（Option B，Rev 2 否决）**：不跑 `scan-ascii-messages.sh --update-baseline`，`docs/ops/ascii-message-baseline.txt` 与 `docs/ops/ascii-message-expr-baseline.txt` **零 diff**——会把与本单无关的 #3123 存量文案写进冻结清单（替别人背书），且全量重写导致 diff 归因不干净。
- **修前树存量 ASCII 漂移的收敛**（`backend/handlers/technician_profile.go` 的 `failed to list technician options`，以及 #2778 的存量英文文案清理）→ 归 #3123 / #2778，本单只在 R8 里做归属化排除，不改该文件。
- **全量 `go test ./...`**：本单为独立 Issue，全量 gate 由 `pre-ready-check.sh` 的 P5 baseline 差分承担，不进证据合同。
- **（Rev 3）把既有用例排除出 gate（Option C，禁止）**：不得用 `-run` 反选、`t.Skip` 或删除用例来让 `TestBindMigration2878` / `TestBindScoped2883Callsites` 转绿。
- **（Rev 3）调整 `ShouldBindJSON` 与授权判定的先后（Option B，否决）**：不在本单；`400 / 403 / 404` 的优先级保持现状（不可见与跨租户目标不回 `400`），与 R3/D2 一致。

## Files（变更文件清单）

- `backend/handlers/api.go`
- `backend/handlers/instrument.go`
- `backend/handlers/instrument_scope_3241_test.go`
- `backend/handlers/bind_scoped_2883_test.go`
- `backend/handlers/bind_migration_2878_test.go`
- `docs/spec/api/api.md`
- `docs/spec/permissions.md`
- `scripts/verify-3241.sh`
- `docs/evidence/3241/plan.md`
- `docs/evidence/3241/evidence.json`
- `docs/evidence/3241/pre-ready-3241.json`
- `docs/evidence/3241/R1-update-site-scope.txt`
- `docs/evidence/3241/R2-delete-site-scope.txt`
- `docs/evidence/3241/R3-tenant-isolation.txt`
- `docs/evidence/3241/R4-merchant-subtree.txt`
- `docs/evidence/3241/R5-fail-closed.txt`
- `docs/evidence/3241/R6-docs.txt`
- `docs/evidence/3241/R7-regression.txt`
- `docs/evidence/3241/R8-ascii-gate.txt`

### Workload

- Size: L
- Basis: 5 个 Go 文件（2 个产品源文件 + 1 个新测试 + **2 个既有夹具**）+ 2 份核心文档 + 1 个证据 runner + 8 行证据；API 契约变更（新增 403 语义）；回归面 10 个用例族 / 3 组 selector；无 migration、无跨仓依赖
- Confidence: high

*Model: deepseek/deepseek-flash*




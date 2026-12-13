## Accepted Plan (Rev 1)

Issue: #3259 — fix(reconcile): 对账口径按角色模型收口（平台组织排除 / 层级化 allow 集合 / 大小写归一）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "scripts/reconcile-user-cache.sh,scripts/tests/test_reconcile_user_cache_3259.sh,docs/ops/user-cache-reconcile.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `enum-validation` / `db-migration-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：不在 `prompts/checks/index.tsv`，按 D9 登记。
> - 本单不改模型/枚举/迁移：`enum-validation` 按内联核对（角色码集合只读引用 `backend/services/role_templates.go`），`db-migration-check` 无适用行（不触碰 `database/migrations/`），结论见 Decision Lock D-5。
> - light 边界：未运行 `psql` 写操作、未跑全量 pre-ready、未创建 worktree；证据由 `/work` 在 heavy worker 生成。

## 现状核对（只读）

| 事实 | 位置 | 说明 |
|---|---|---|
| allow 集合只按关系角色映射 | `scripts/reconcile-user-cache.sh:367-390` | `OWNER→merchant_admin`、`STAFF→{site_member,merchant_staff}`、`repair_technician→repair_technician`；**不区分 org 层级** |
| 关系角色区分大小写 | 同上 `case "$role"` | beaconiam 侧为不敏感（`strings.ToUpper`），历史数据存在 `staff` 小写 → `ROLE_UNVERIFIED` |
| 平台组织未排除 | `scripts/reconcile-user-cache.sh:244-252`（`IAM_REL_SQL`） | 只取 `role/functional_roles/parent_id`，无 `is_primary`；`tuneloop` 平台组织 OWNER 被当商户角色 |
| 组织层级不可判 | `load_org_parent` / `ORG_PARENT`（`:134-152`、`:330-352`） | 只有 parent 链，无"平台根 / 商户根 / 网点"分类 |
| 维修师 role 映射 | `iam_role_of_template`（`:356-364`） | `repair_technician→repair_technician`，仍按关系角色语义参与 |
| 既有测试/夹具 | `scripts/tests/test_reconcile_user_cache_{2623,2624,2625,2631}.sh`、`scripts/fixtures/reconcile-2623/` | 6 列 iam.tsv；无平台组织/小写/层级 fixture |
| 文档口径 | `docs/ops/user-cache-reconcile.md` §3.2 | 需同步层级 allow 与平台排除规则 |

## 变更设计

### D1 IAM 关系增加组织主组织标记（向后兼容）

- `IAM_REL_SQL` 追加第 7 列：`COALESCE(o.is_primary, false)`（编辑/读取均为只读查询）；
- `load_iam_line` 解析第 7 列（缺列时默认 `0`，旧 fixture 不失效）；fixture 头部注释同步为 7 列；
- `git grep` 确认无其它消费方依赖 6 列（仅本脚本与 fixtures）。

### D2 组织层级判定

新增 `org_level(org_id)`（基于 `ORG_PARENT` + `ORG_PRIMARY`）：

| 条件 | 层级 |
|---|---|
| `ORG_PRIMARY[org]=1` | `platform` |
| 无 parent 且非 primary | `merchant` |
| 有 parent（沿链可达 merchant 根） | `site` |
| 冲突/缺失 | `unknown`（fail-closed，保持原比对路径并计 `ORG_UNRESOLVED`） |

### D3 关系角色大小写归一

- 读取后统一 `tr '[:lower:]' '[:upper:]'` 再进入映射；
- `STAFF`/`ADMIN`/`OWNER`/`member` 判定均在归一后；
- `repair_technician` 不参与大小写归一（它本不应作为关系角色出现，见 D5）。

### D4 层级化 allow 集合

`allowed_local_roles(level, iam_role, froles)`：

| level | 关系角色 | 允许的本地角色 |
|---|---|---|
| platform | OWNER/ADMIN | **跳过角色比对**（计入 `PLATFORM_ADMIN` 计数，不报 `ROLE_MISMATCH`） |
| merchant | STAFF | `merchant_staff`、`repair_technician` |
| merchant | OWNER/ADMIN | `merchant_admin` |
| site | STAFF | `site_member`、`repair_technician` |
| site | ADMIN | `site_admin`、`merchant_admin` |
| 任意 | `member` | **跳过角色比对**（零权限行，计 `MEMBER_ONLY`） |
| 其它/未知 | 任意 | 保持 `ROLE_UNVERIFIED`（fail-closed） |

`functional_roles` 仍按 #2747 并入已知功能角色码，但 `iam_role_of_template` 不再把 `repair_technician` 映射为关系角色（D5）。

### D5 维修师角色语义

- `iam_role_of_template` 移除 `repair_technician` 分支（避免把功能角色当关系角色）；
- allow 集合通过 D4 的层级表显式包含 `repair_technician`，保证"商户级 STAFF + 本地 repair_technician"一致；
- 差异负例保持：商户级 STAFF 本地 `repair_technician` 但 IAM `functional_roles` **不含**技师 → 仍报 `ROLE_MISMATCH`（allow 集合虽含该值，但需 fn 证据；实现为「allow 集合命中 ∧ fn 含技师」双条件）。

### D6 文档

`docs/ops/user-cache-reconcile.md` §3.2：补层级 allow 表、平台组织排除、大小写归一、`member` 行跳过、`PLATFORM_ADMIN` 计数口径。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 平台组织排除 | `scripts/reconcile-user-cache.sh`、`scripts/fixtures/reconcile-3259/` | `bash scripts/tests/test_reconcile_user_cache_3259.sh r1` | 平台 OWNER + 本地 namespace_admin | linux | 不产生 `ROLE_MISMATCH`；`PLATFORM_ADMIN=1`（`PLATFORM_EXCLUDED=1`） | `docs/evidence/3259/R1-platform.txt` |
| R2 大小写归一 | 同上 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r2` | 关系角色 `staff` 小写 | linux | 归一为 STAFF 后一致，`ROLE_UNVERIFIED=0`（`LOWERCASE_NORMALIZED=1`） | `docs/evidence/3259/R2-lowercase.txt` |
| R3 层级 allow（维修师一致） | 同上 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r3` | 商户 STAFF + 本地 repair_technician + fn 含技师 | linux | 不报差异（`MERCHANT_TECH_CONSISTENT=1`） | `docs/evidence/3259/R3-merchant-tech.txt` |
| R4 负例（不得放行） | 同上 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r4` | 商户 STAFF + 本地 repair_technician + fn 无技师；本地 site_admin vs IAM site_member | linux | 两例均报差异（`NEG_TECH_MISMATCH=1`、`NEG_SITE_ROLE_MISMATCH=1`） | `docs/evidence/3259/R4-negative.txt` |
| R5 文档口径 | `docs/ops/user-cache-reconcile.md` | `bash scripts/tests/test_reconcile_user_cache_3259.sh r5` | 文档静态断言 | linux | 含层级 allow 表/平台排除/大小写/`member` 跳过（`DOC_LEVEL_ALLOW=1`、`DOC_PLATFORM=1`、`DOC_CASE=1`） | `docs/evidence/3259/R5-docs.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| allow 集合现状 | `scripts/reconcile-user-cache.sh:367-390` | 见现状核对 |
| IAM 关系 SQL / 列约定 | `:23`（header）、`:244-252` | 6 列；无 is_primary |
| 组织父链 | `:134-152`、`:330-352` | `ORG_PARENT`，可扩展 primary 标记 |
| 角色正向映射 | `backend/services/role_templates.go:129-156` | `repair_technician→repair_technician` |
| IAM 角色大小写不敏感 | beaconiam `internal/middleware/permission.go:54` | `strings.ToUpper` |
| 既有测试 | `scripts/tests/test_reconcile_user_cache_*.sh` | fixture 驱动，token 断言；可直接复用 harness 模式 |

**差异核对与损坏输入拒绝**

- 旧 6 列 fixture 必须继续可用（第 7 列缺失 = `0`）；新增 fixture 用 7 列。
- `ORG_PARENT` 缺失/冲突时 fail-closed：层级判 `unknown`，保持原比对（不因新逻辑放行）。
- 平台组织判定只认 `is_primary=1`（不按 org 名称或是否根节点猜测），避免误排除商户根。
- `member` 行必须零权限（`functional_roles` 为空）才跳过；带功能角色的 `member` 行仍参与比对（负例覆盖）。
- 不允许把 `repair_technician` 直接当关系角色映射（D5）；allow 命中仍需 fn 证据。

**工具预检（light 边界）**

- 只用 `gh issue view`、`sed`、`grep`、`git grep`、`ls`；未执行 `psql` 写入、未跑全量 pre-ready。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 平台组织排除 | 仅 `organizations.is_primary=true` 视为平台；平台 OWNER/ADMIN 跳过角色比对并计 `PLATFORM_ADMIN` | architect | 本计划 accept | 按名称/根节点判断 → 误排除商户根，验收判红 |
| D-2 商户 STAFF allow | `{merchant_staff, repair_technician}`（不含 `site_member`） | architect | 本计划 accept；若 #3232 身份契约不同 → 本计划需改版（RISK） | 含 `site_member` → 商户员工被网点角色掩盖，负例失败 |
| D-3 网点 STAFF allow | `{site_member, repair_technician}` | architect | 本计划 accept | 漏 `repair_technician` → 存量网点技师误报 |
| D-4 `member` 行 | 零权限行跳过比对；带 fn 的 member 仍比对 | architect | 本计划 accept | 一律跳过 → 越权行被放行（负例） |
| D-5 模型/枚举/迁移 | 零改动；`repair_technician` 从 `iam_role_of_template` 移除（仅脚本口径） | architect | 已核对 `role_templates.go` 只读 | 若需改后端映射 → 另立 Issue |

## Out of Scope

- 存量数据纠偏（`--apply` 保持 `ROLE_REPAIR_SUPPORTED=0`）；
- 角色模板/后端映射变更（`backend/services/role_templates.go` 只读引用）；
- 维修师身份模型实现（#3232–#3240）；
- 其它对账脚本（`reconcile-*` 之外）口径统一。

## G0 Golden Acceptance

| 记录 | fixture | entry | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 平台 OWNER + 本地 namespace_admin | `bash scripts/tests/test_reconcile_user_cache_3259.sh r1` | `docs/evidence/3259/R1-platform.txt` | `PLATFORM_EXCLUDED=1`、`ROLE_MISMATCH=0` | 去掉 is_primary 判定 → `ROLE_MISMATCH` 变 1 | `# build=`/`# commit=`/`# dirty=` |
| G0-R2 | 小写 `staff` | 同上 `r2` | `docs/evidence/3259/R2-lowercase.txt` | `LOWERCASE_NORMALIZED=1`、`ROLE_UNVERIFIED=0` | 去掉 ToUpper → `ROLE_UNVERIFIED` 变 1 | 同上 |
| G0-R3 | 商户 STAFF + repair_technician + fn | 同上 `r3` | `docs/evidence/3259/R3-merchant-tech.txt` | `MERCHANT_TECH_CONSISTENT=1` | 移除 allow 中的 repair_technician → 误报 | 同上 |
| G0-R4 | 两条负例 fixture | 同上 `r4` | `docs/evidence/3259/R4-negative.txt` | `NEG_TECH_MISMATCH=1`、`NEG_SITE_ROLE_MISMATCH=1` | 放宽 allow → 两个负例变 0 | 同上 |
| G0-R5 | 文档 | 同上 `r5` | `docs/evidence/3259/R5-docs.txt` | 三个 DOC token 均为 1 | 文档缺层级表 → DOC token 变 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r1 > docs/evidence/3259/R1-platform.txt 2>&1` | `docs/evidence/3259/R1-platform.txt` | exit 0；首行 provenance；`PLATFORM_EXCLUDED=1`；`ROLE_MISMATCH=0` | `PLATFORM_EXCLUDED=1` | 平台判定改为按根节点 → `ROLE_MISMATCH` 变 1 | dev |
| R2 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r2 > docs/evidence/3259/R2-lowercase.txt 2>&1` | `docs/evidence/3259/R2-lowercase.txt` | exit 0；`LOWERCASE_NORMALIZED=1`；`ROLE_UNVERIFIED=0` | 两个 token 符合 | 去掉归一 → `ROLE_UNVERIFIED` 变 1 | dev |
| R3 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r3 > docs/evidence/3259/R3-merchant-tech.txt 2>&1` | `docs/evidence/3259/R3-merchant-tech.txt` | exit 0；`MERCHANT_TECH_CONSISTENT=1` | `MERCHANT_TECH_CONSISTENT=1` | allow 缺 repair_technician → 变 0 | dev |
| R4 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r4 > docs/evidence/3259/R4-negative.txt 2>&1` | `docs/evidence/3259/R4-negative.txt` | exit 0；`NEG_TECH_MISMATCH=1`；`NEG_SITE_ROLE_MISMATCH=1` | 两个 token 均为 1 | 放宽 allow/跳过 member 校验 → 负例变 0 | dev |
| R5 | `bash scripts/tests/test_reconcile_user_cache_3259.sh r5 > docs/evidence/3259/R5-docs.txt 2>&1` | `docs/evidence/3259/R5-docs.txt` | exit 0；`DOC_LEVEL_ALLOW=1`、`DOC_PLATFORM=1`、`DOC_CASE=1` | 三个 token 均为 1 | 文档缺章节 → 对应 token 变 0 | dev |

## Artifact Provenance

- `docs/evidence/3259/R1-platform.txt` — 首行 `# build=1.0.<sha> # commit=<sha> # dirty=false`；末行 `RESULT: PASS`
- `docs/evidence/3259/R2-lowercase.txt` — 同上
- `docs/evidence/3259/R3-merchant-tech.txt` — 同上
- `docs/evidence/3259/R4-negative.txt` — 同上
- `docs/evidence/3259/R5-docs.txt` — 同上
- `docs/evidence/3259/evidence.json` — evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- `docs/evidence/3259/pre-ready-3259.json` — gate 报告

## Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 脚本修复 | `scripts/reconcile-user-cache.sh` |
| 新增测试 | `scripts/tests/test_reconcile_user_cache_3259.sh` |
| 新增夹具 | `scripts/fixtures/reconcile-3259/iam.tsv`、`scripts/fixtures/reconcile-3259/local.tsv` |
| 文档 | `docs/ops/user-cache-reconcile.md` |
| 计划 | `docs/evidence/3259/plan.md` |
| 证据 | `docs/evidence/3259/R1-platform.txt`、`docs/evidence/3259/R2-lowercase.txt`、`docs/evidence/3259/R3-merchant-tech.txt`、`docs/evidence/3259/R4-negative.txt`、`docs/evidence/3259/R5-docs.txt` |
| 证据元数据 | `docs/evidence/3259/evidence.json` |
| gate 报告 | `docs/evidence/3259/pre-ready-3259.json` |

### Workload

- Size: M
- Basis: 1 个脚本（allow/SQL/层级/归一 4 处）+ 1 个测试脚本 + 2 个 fixture + 文档 + 5 行证据
- Confidence: medium（层级判定依赖现有 ORG_PARENT 行为）


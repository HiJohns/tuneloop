## Accepted Plan — #2653 [Follow-up of #2647] R2 写点枚举补三形态（Rev.3 / plan_gap 修订）

Tags: bug, code:tooling
Parent: #2647

### Rev.3 修订摘要（本 revision 的 delta）

触发：`/work` escalation（`root_cause: plan_gap`，2026-11-29）。实现完成后 R1 只有 1 项断言失败（`COLUMN_UPDATE_EXCLUDED=4 expected=1`），其余 20 项与计划一致（既有 16 项 token 一个都没漂移：`WRITE_SITES_ENUM=8`、`ROLE_SITES_ENUM=8`、`ROLE_SITE_SAME_SOURCE=8`、`ALLOWLIST_ENTRIES=3`、`INIT_IAM_ROLE_ENTRIES=11` 等）。

| # | 位置 | Rev.2 | Rev.3 | 依据 |
|---|---|---|---|---|
| 1 | 现状核对 fact 2 | 「全仓 `Update("role")` 仅 1 处」 | **4 处**（1 处单行 + 3 处跨行链式） | 单行 grep 的假象：链式语句的 `.` 落在上一行，`\.Update(` 跨行不可见 |
| 2 | Verification Matrix 的 R1 行 / Evidence Contract 的 R1 行 / G0 的 R1 行 | `COLUMN_UPDATE_EXCLUDED=1` | `COLUMN_UPDATE_EXCLUDED=4` | 跨行链式扫描实测：4 条非 users 列级写点全部正确进 `EXCLUDED` |
| 3 | Input Truth 的 fact 2 命令 | 单行 grep（1 命中） | 点号可选的跨行感知 grep（4 命中） | 同上 |
| 4 | 现状核对 fact 1 与 fact 5 措辞 | fact 1 钉死行号；fact 5 称「少数由 helper 构造 → 须登记」 | 行号不钉死；users 目标 `Updates(<ident>)` **全部**是同函数本地 map 字面量 → `REGISTRY_OPAQUE_MAPS` 清洁树为空表 | 实现实测 |
| 5 | Decision Lock | 无 D9 / D10 | 新增 D9（期望值修订纪律）、D10（禁止钉死行号） | 本单教训 |

**这是事实订正，不是「改验收迁就实现」**：方向仍只收紧不放宽（新增 3 形态可见性、3 条注入负例、5 项闭环 token；既有 16 项期望值与 8 个写点登记一个不改）。`1 → 4` 是**清洁树真实值**，不是实现产物值，语义解释见下节；另一条路（把扫描改成只认单行以凑出 1）会让 3 个真实可行写点重新不可见，等于把本单要修的闭包缺口再挖回去，故排除。

### 被翻转的既有断言（语义变更清单，强制）

| 文件 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|
| `scripts/verify-2653.sh`（r1 的 `assert_tokens` 块） | `COLUMN_UPDATE_EXCLUDED=1` | `COLUMN_UPDATE_EXCLUDED=4` | 旧值来自单行 grep 的假象；4 才是清洁树真值。若仍断言 1 → r1 必红（G0 已把 `=1` 列为负例） |
| `scripts/verify-2647.sh`（`_gate` 的 `expected` 字典） | `'COLUMN_UPDATE_EXCLUDED': 1` | `'COLUMN_UPDATE_EXCLUDED': 4` | 同上（清洁树 expected 与 r1 断言必须同源，否则两处判定分叉） |

`COLUMN_UPDATE_EXCLUDED` 的语义（Rev.3 明确锁定，D2 不变）：**清洁树中被正确排除的非 `users` 目标列级 `role` / `roles` 写点条数**。非零属于期望状态，它同时证明两件事：① 跨行链式形态**可见**（否则该 token 为 0）；② 这些写点被**排除**而没有被误计入 `ROLE_SITES_ENUM`（若误计入，`ROLE_SITES_ENUM` 会从 8 变成 12，G0 立刻红）。

### 事实核对（Rev.3，实测）

单行 grep 与跨行感知 grep 的差异（命令可直接复跑）：

```bash
# 单行：只看见 1 处（链式语句的 `.` 在上一行行尾）
grep -rnE '\.(Update|UpdateColumn)\("roles?"' backend/handlers/*.go
# 跨行感知（点号可选）：4 处
grep -rnE '(\.)?(Update|UpdateColumn)\("roles?"' backend/handlers/*.go
```

4 个写点（行号随基线漂移，**不作断言**）：

| # | 文件 | 模型 | 语句形态 | 单行 grep 可见 |
|---|---|---|---|---|
| 1 | `backend/handlers/transit_site_admin.go` | `SiteMember`（`var member models.SiteMember`） | `db.Model(&member).Update("role", req.Role)` | 是 |
| 2 | `backend/handlers/merchant_member.go` | `MerchantMember` | `db.Model(&models.MerchantMember{}).Where(…).Update("role", input.Role)` | 否（跨行） |
| 3 | `backend/handlers/merchant_member.go` | `MerchantMember` | `tx.Model(&models.MerchantMember{}).Where(…).Update("role", "merchant_admin")` | 否（跨行） |
| 4 | `backend/handlers/user_staff.go` | `MerchantMember` | `db.Model(&models.MerchantMember{}).Where(…).Update("role", newRole)` | 否（跨行） |

→ `COLUMN_UPDATE_EXCLUDED=4`；模型集合 = {SiteMember, MerchantMember}；**没有任何 `models.User` 目标**（否则 `ROLE_SITES_ENUM` 必须变化）。

其余形态复核：

- `map[string]any` 全仓 2 处（均在 `backend/handlers/confirmation_session.go`），目标模型是 `ConfirmationSession`、键为 `status` / `confirmed_at` / `updated_at`，**无 `role` 键** → 不进入 `sites` / `role_sites` → `MAP_ANY_LITERAL=0` 保持成立；
- users 目标的 `Updates(<ident>)`（`updates` / `localUpdates` / `adminUpdates` / `photoUpdates`）**全部**在同函数内以 `map[string]interface{}{…}` 或 `{}` 构造 → `UNRESOLVED_TARGET=0`、`REGISTRY_OPAQUE_MAPS` 清洁树为空表；登记机制保留（`injF3` 证明类型化参数会立即判红）。

Rev.2 的 fact 1 / 3 / 4 / 6 / 7 / 8 / 9 / 10 未被本轮推翻，仍成立（fact 1 的行号以实测为准，不再写入断言）。

### 变更点

1. **F1 新形态 ⑥ `column-update`（单列 Update / UpdateColumn）**：在 `scan_sites()` 中新增「链式语句」扫描——以 `Model(` 起始、允许跨行（按括号配平与行尾续行）收集语句；解析 `Model(<target>)` 的**实际模型**（`&models.X{}` → X；`&ident` → `ident_model`）；命中 `.(Update|UpdateColumn)("roles?", <expr>)` 时：
   - key=`roles` 且 model=`User` → 追加 `sites` 条目（`form='column-update'`，`target='users@<func>'`）；
   - key=`role` 且 model=`User` → 追加 `role_sites` 条目（`form='column-update'`，同 target）；
   - model≠`User`（如 `SiteMember` / `MerchantMember`）→ 进 `excluded`，`reason='non-users column update'`，计入 `COLUMN_UPDATE_EXCLUDED`（**清洁树真值 4**）；
   - model 解析不到（`unknown`）且 key 属于 {role, roles} → 进 `excluded`，`reason='unresolved column update model'`，**不**计入写点（避免把请求字段当 DB 写）。
2. **F2 `map[string]any` 等价拼写**：形态识别点改为 `map\[string\](?:interface\{\}|any)\{`，两种拼写走同一形态与同一登记键；新增 token `MAP_ANY_LITERAL`（清洁树 0）。
3. **F3 非本地 map target → UNRESOLVED 段**：users 目标的 `Updates(<ident>)`：同函数内本地 map 字面量 → 可解析不计数；命中 `REGISTRY_OPAQUE_MAPS`（`path<TAB>func<TAB>ident<TAB>reason`，逐条 reason）→ 登记豁免；其余 → `## UNRESOLVED_TARGET` 段 + `UNRESOLVED_TARGET`。新 token：`UNRESOLVED_TARGET`（0）、`UNRESOLVED_REGISTRY_UNLINKED`（0，防登记腐烂）、`UNRESOLVED_REGISTRY_STALE`（0）。原 `UNRESOLVED_DERIVED` 语义与值（0）保持不变。
4. **配对口径（F1 必需）**：`site_target()` 对 `column-update` 返回 `users@<func>`，使同函数内 `Update("role", …)` 与 `Update("roles", <mirror>.All)` 可按 D9（同文件 + 同函数 + 同 target + ≤15 行）配对；不得与既有 `ident` / `lit@line` / `inline@idx` 键冲突。
5. **注入负例 F1 / F2 / F3**：沿用既有「副本树 + 必须 `EXIT=1`」模式，在 `user_staff.go` 同一锚点后分别注入：
   - `injF1`：`_ = db.Model(&models.User{}).Where("id = ?", userID).Update("role", newRole)`（期望红因：`ROLE_ASSIGN_WITHOUT_MIRROR=1`）；
   - `injF2`：`upd := map[string]any{"role": "site_admin"}; _ = db.Model(&models.User{}).Where("id = ?", userID).Updates(upd)`（期望红因：`ROLE_SITES_UNREGISTERED=1`）；
   - `injF3`：新增 helper `func zzUnresolved2653(db *gorm.DB, payload map[string]interface{}) { db.Model(&models.User{}).Where("id = ?", 1).Updates(payload) }`（期望红因：`UNRESOLVED_TARGET=1`）。
   - artifact 每条必须输出 `R2_INJECT_<form>_EXIT=1` **与** `R2_INJECT_<form>_ATTRIBUTION=<token>=<value>`（证明红来自预期机制，而非任意失败）。
6. **判定逻辑单一入口**：把「7 形态注入」抽成 `run_form_injections <artifact>`，由 `row_r2` 与新增内部模式 `_inject [artifact]` 共用；`row_r2` 行为对既有 4 形态保持等价（token 名与期望值不变）。
7. **`scripts/verify-2653.sh`（本单证据执行器，薄封装）**：
   - `ISSUE_OVERRIDE` 支持：`scripts/verify-2647.sh` 的 `ISSUE="${ISSUE_OVERRIDE:-2647}"`（默认行为与 provenance 完全不变）；
   - `verify-2653.sh r1` → `ISSUE_OVERRIDE=2653` + `verify-2647.sh _gate` → 写 `docs/evidence/2653/R1-clean-gate.txt`（清洁树 21 项 token，其中 `COLUMN_UPDATE_EXCLUDED=4`）；
   - `verify-2653.sh r2` → `ISSUE_OVERRIDE=2653` + `verify-2647.sh _inject` → 写 `docs/evidence/2653/R2-inject-forms.txt`（7 形态注入 + 归因行）；
   - 两个 artifact 首行均为本单 provenance（`# build=1.0.<短码> # commit=<fix 40 位> # dirty=false`），次行 `# tree=<HEAD>`。
8. **零业务改动**：#2647 的 8 个写点登记（`REGISTRY` / `REGISTRY_ROLE`）、`ALLOWLIST`、`REGISTRY_LITERAL_IAM`、`expected` 中既有 16 项 token 的期望值**一个都不改**（只追加；唯一例外是被翻转清单里的 `COLUMN_UPDATE_EXCLUDED`，它由 1 改 4）。

### 既有断言影响（除被翻转清单外 0 翻转，纯追加）

| 检查 | 结果 | 依据 |
|---|---|---|
| 既有 16 项 token 期望值 | **不变**（新增形态不得改变清洁树计数） | fact 1 / 3 / 8 与 R1 实测 |
| `COLUMN_UPDATE_EXCLUDED` | **1 → 4**（已在「被翻转的既有断言」登记） | Rev.3 事实核对 |
| 既有 4 形态注入（injC / injD / injH / injI） | **行为不变**（仍 `EXIT=1` + 同名 token） | `r2` 实测 PASS |
| `UNRESOLVED_DERIVED` | **语义与值不变**（0）；F3 用独立 token，不复用不覆盖 | 变更点 3 |
| 8 个写点登记 / allowlist 条目 | **不变**（不增不减；`UNRESOLVED_REGISTRY_*` 是**新**表，与写点登记分离） | 变更点 8 |
| 业务代码与 Go 测试 | **零改动**（本单只改门禁脚本） | 变更点 1 至 7 |

### 验收规则变更授权（强制声明）

本单**改的是验收器本身**。依据 `#2647` Round 4 审计结论（PASS 期间登记的「验收器闭包缺口」），且由独立 Issue（本单，`Parent: #2647`）承接 → 符合「验收规则变更须独立 Issue 且不得在同一 Issue 内为迁就实现而改门禁」的要求。方向**只收紧不放宽**：新增 3 形态可见性、3 条注入负例、5 项闭环 token；唯一数值修订是把一个**实测错误的前提值**（1）改成真实值（4），既有 16 项期望值与 8 个写点登记零改动。

### Files（变更文件清单）

- `scripts/verify-2647.sh`
- `scripts/verify-2653.sh`
- `docs/evidence/2653/plan.md`
- `docs/evidence/2653/R1-clean-gate.txt`
- `docs/evidence/2653/R2-inject-forms.txt`
- `docs/evidence/2653/evidence.json`
- `docs/evidence/2653/pre-ready-2653.json`

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 清洁树门禁等值（既有 16 项 与 新增 5 项） | `scripts/verify-2647.sh` | `bash scripts/verify-2653.sh r1` | 清洁树 `backend/handlers` | CLI（python 扫描 与 bash 门禁） | `WRITE_SITES_ENUM=8`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`WRITE_INLINE_LITERAL=0`、`ROLE_SITES_ENUM=8`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_REGISTERED=1`、`UNRESOLVED_DERIVED=0`、`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0`、`INIT_IAM_ROLE_ENTRIES=11`、`INIT_IAM_ROLE_UNLINKED=0`、`LITERAL_ROLE_UNACCOUNTED=0`、`COLUMN_UPDATE_EXCLUDED=4`、`MAP_ANY_LITERAL=0`、`UNRESOLVED_TARGET=0`、`UNRESOLVED_REGISTRY_UNLINKED=0`、`UNRESOLVED_REGISTRY_STALE=0` | R1 |
| R2 七形态注入负例（既有 4 与 新增 3） | `scripts/verify-2653.sh` | `bash scripts/verify-2653.sh r2` | 副本树注入 `user_staff.go` | CLI（副本树 与 同一 `gate_run`） | `R2_INJECT_injC_EXIT=1`、`R2_INJECT_injD_EXIT=1`、`R2_INJECT_injH_EXIT=1`、`R2_INJECT_injI_EXIT=1`、`R2_INJECT_injF1_EXIT=1`、`R2_INJECT_injF2_EXIT=1`、`R2_INJECT_injF3_EXIT=1`、`R2_INJECT_injF1_ATTRIBUTION=ROLE_ASSIGN_WITHOUT_MIRROR=1`、`R2_INJECT_injF2_ATTRIBUTION=ROLE_SITES_UNREGISTERED=1`、`R2_INJECT_injF3_ATTRIBUTION=UNRESOLVED_TARGET=1`、`R2_FORMS_COVERED=7`、`R2_INJECT_RED_ALL=1`、`EXIT=0` | R2 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 清洁树 `backend/handlers`（artifact 次行 `# tree=<HEAD sha>` 记录）+ `REGISTRY_OPAQUE_MAPS` 登记表 | `bash scripts/verify-2653.sh r1` | `docs/evidence/2653/R1-clean-gate.txt` | 21 项 token（16 项既有等值 与 `COLUMN_UPDATE_EXCLUDED=4`、`MAP_ANY_LITERAL=0`、`UNRESOLVED_TARGET=0`、`UNRESOLVED_REGISTRY_UNLINKED=0`、`UNRESOLVED_REGISTRY_STALE=0`），且 artifact 的 `EXCLUDED` 段含 4 条 `reason=non-users column update`，其文件集合为 {`transit_site_admin.go`, `merchant_member.go`, `user_staff.go`}、模型集合为 {`SiteMember`, `MerchantMember`}（**不钉死行号**，行号随基线漂移） | `COLUMN_UPDATE_EXCLUDED=1`（退回单行扫描）→ FAIL；`COLUMN_UPDATE_EXCLUDED` 为 0 或 5 及以上（形态丢失或新增非 users 写点未被复核）→ FAIL；任一既有 token 漂移（如 `ROLE_SITES_ENUM=12`，说明 SiteMember / MerchantMember 被误计入）→ FAIL；`UNRESOLVED_REGISTRY_UNLINKED` 大于 0（登记腐烂）→ FAIL |
| R2 | 7 个固定注入片段（`injC` / `injD` / `injH` / `injI` 既有 与 `injF1` / `injF2` / `injF3` 新增），均在 `tmp/evidence-2653/inj-<form>/` 副本树 | `bash scripts/verify-2653.sh r2` | `docs/evidence/2653/R2-inject-forms.txt` | `R2_INJECT_<form>_EXIT=1` 共 7 条 与 新增三例的 `_ATTRIBUTION` 归因行 与 `R2_FORMS_COVERED=7` 与 `R2_INJECT_RED_ALL=1` 与 `EXIT=0` | 任一注入 `EXIT=0`（形态不可见）→ FAIL；红因不符（如 injF1 靠 `WRITE_SITES_UNREGISTERED` 而非 `ROLE_ASSIGN_WITHOUT_MIRROR`）→ FAIL；注入污染工作树（`git status --porcelain -- backend/` 非空）→ FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2653.sh r1` | `docs/evidence/2653/R1-clean-gate.txt` | exit 0 且含 `WRITE_SITES_ENUM=8` `WRITE_SITES_UNREGISTERED=0` `WRITE_SITES_STALE=0` `WRITE_INLINE_LITERAL=0` `ROLE_SITES_ENUM=8` `ROLE_SITES_UNREGISTERED=0` `ROLE_SITES_STALE=0` `ROLE_SITE_SAME_SOURCE=8` `ROLE_ASSIGN_WITHOUT_MIRROR=0` `DELTA_ONLY_REGISTERED=1` `UNRESOLVED_DERIVED=0` `ALLOWLIST_ENTRIES=3` `ALLOWLIST_UNLINKED=0` `INIT_IAM_ROLE_ENTRIES=11` `INIT_IAM_ROLE_UNLINKED=0` `LITERAL_ROLE_UNACCOUNTED=0` `COLUMN_UPDATE_EXCLUDED=4` `MAP_ANY_LITERAL=0` `UNRESOLVED_TARGET=0` `UNRESOLVED_REGISTRY_UNLINKED=0` `UNRESOLVED_REGISTRY_STALE=0` | PASS（21 项 token 全为期望值） | 既有 token 漂移（`ROLE_SITES_ENUM=12` 等）、`COLUMN_UPDATE_EXCLUDED` 为 1 或漂移、清洁树出现 `UNRESOLVED_TARGET` 大于 0、登记表腐烂（UNLINKED 大于 0）→ FAIL | dev |
| R2 | `bash scripts/verify-2653.sh r2` | `docs/evidence/2653/R2-inject-forms.txt` | exit 0 且含 `R2_INJECT_injC_EXIT=1` `R2_INJECT_injD_EXIT=1` `R2_INJECT_injH_EXIT=1` `R2_INJECT_injI_EXIT=1` `R2_INJECT_injF1_EXIT=1` `R2_INJECT_injF2_EXIT=1` `R2_INJECT_injF3_EXIT=1` `R2_INJECT_injF1_ATTRIBUTION=ROLE_ASSIGN_WITHOUT_MIRROR=1` `R2_INJECT_injF2_ATTRIBUTION=ROLE_SITES_UNREGISTERED=1` `R2_INJECT_injF3_ATTRIBUTION=UNRESOLVED_TARGET=1` `R2_FORMS_COVERED=7` `R2_INJECT_RED_ALL=1` `EXIT=0` | PASS（13 项 token 全为期望值） | 任一注入 EXIT 非 1（形态不可见）、归因 token 不符、`R2_FORMS_COVERED` 少于 7 → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2653.sh`（`r1` / `r2`）→ 内部复用 `scripts/verify-2647.sh` 的 `_gate` / `_inject`（同一 `scan_sites` 与 `gate_run`，不复制判定）。
- provenance：`ISSUE_OVERRIDE=2653` → `COMMIT=$(git log --grep='^fix(issue-2653)' -1)`；每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=false`，次行 `# tree=<HEAD sha>`。
- 注入全部在 `tmp/evidence-2653/inj-<form>/` 副本树完成，**工作树零改动**（`dirty=false` 由脚本自身核对）。
- 证据必须在 fix commit 之后重新生成（Rev.3 的期望值变更必须重新跑 `r1`/`r2`，不得只改 artifact 里的一行数字）。
- 逐条清单：
  - `docs/evidence/2653/R1-clean-gate.txt`
  - `docs/evidence/2653/R2-inject-forms.txt`
- 计划快照同步：Rev.3 发布后，`/work` 首次运行 `scripts/plan-source.sh --issue 2653 --fresh` 会因 `plan.md` 落后而 `E_PLAN_STALE`，按提示执行 `REFRESH: gh issue view 2653 --json comments --jq '[.comments[] | select(.body|startswith("## Accepted Plan"))] | last | .body' > docs/evidence/2653/plan.md` 后重试（属本地状态，不转 analysis）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2653 --summary-file tmp/pre-ready-2653-summary.md --changed-files tmp/pre-ready-2653-changed.txt --evidence-file docs/evidence/2653/evidence.json --report docs/evidence/2653/pre-ready-2653.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 被检测对象 = `backend/handlers/*.go`（只读扫描，不改）；
  - 门禁判定 = `scripts/verify-2647.sh` 的 `scan_sites()` 与 `gate_run()`（唯一判定入口，本单只扩形态，不复制逻辑）；
  - 形态清单 = 本单 F1 / F2 / F3 与既有形态 ① 至 ⑤（`scan_sites` 头部注释为准）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rnE '(\.)?(Update|UpdateColumn)\("roles?"' backend/handlers/*.go` → 必须**恰好 4 命中**，且模型集合为 {`SiteMember`, `MerchantMember`}、无 `models.User` 目标（对照 Rev.3 事实核对表的 4 行）；
  - 对照命令（说明单行盲区）：`grep -rnE '\.(Update|UpdateColumn)\("roles?"' backend/handlers/*.go` → 1 命中；
  - `grep -rn 'map\[string\]any' backend --include='*.go'` → 允许非 0（当前 2 处，`confirmation_session.go`，目标 `ConfirmationSession` 且无 `role` 键）；判定口径是 `MAP_ANY_LITERAL=0`（users 目标中的 `any` 拼写 role 写点为 0），**不是**全局文本为 0；
  - `grep -rnoE '\.Updates\([A-Za-z_][A-Za-z0-9_]*\)' backend/handlers/*.go` → 逐条判定「同函数本地 map 字面量 / 已登记 / UNRESOLVED」，把 baseline 清单与理由写进 `REGISTRY_OPAQUE_MAPS` 与 Work Summary 的 `### OPAQUE_MAP_PROBE` 段。
- **损坏输入拒绝规则**：
  - 扫描器必须 fail-loud：模型 / 键集合解析不到 → 进 `EXCLUDED` 或 `UNRESOLVED` 段留痕，**禁止静默丢弃**；
  - `UNRESOLVED` 段条目必须带 `reason`，无 reason 视为实现缺陷；
  - 注入用例不得修改工作树（副本树），脚本结束必须 `git status --porcelain -- backend/` 为空。
- **工具盲区（Work Summary 必须记录）**：
  - 扫描器是正则 与 花括号配平的**近似**分析，不做 Go 类型推导 / 跨函数数据流：`Updates(buildX())`、反射、ORM 钩子、`Exec` 原生 SQL 写 role 仍不可见 → 本单不承诺这些形态（列入 Out of Scope）；
  - F1 的「语句边界」按括号配平 与 行尾续行符启发，可能对极端链式写法漏判；
  - 形态可见性由注入负例证明（`EXIT=1` 与 归因），**不得**用「正则已加入」代替运行证据。
- **契约影响**：零 API / DB / 前端契约变更（本单只改门禁脚本）→ Work Summary 需 `### 契约三向核对` 段并说明「无契约面」。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | **只收紧不放宽**：既有 16 项 token 期望值、8 个写点登记、allowlist 全部不变 | 本计划锁定 |
| D2 | F1 必须解析 `Model(<target>)` 实际模型；非 users（`SiteMember` / `MerchantMember`）进 `EXCLUDED` 并计入 `COLUMN_UPDATE_EXCLUDED`，禁止整族计数 | 本计划锁定 |
| D3 | F2 以 `map[string](interface{} 或 any)` 等价识别；两种拼写走同一形态与同一登记键 | 本计划锁定 |
| D4 | F3 口径 = users 目标 与 `Updates(<ident>)` 与 同函数内不可解析为本地 map 字面量 与 未登记 → `UNRESOLVED_TARGET`；登记表必须逐条 reason，`UNRESOLVED_REGISTRY_UNLINKED=0` 防腐烂 | 本计划锁定 |
| D5 | 注入全部在副本树；每条必须同时断言 `EXIT=1` **与归因 token**（红因可核验） | 本计划锁定 |
| D6 | 不改业务代码、不改 `#2647` 的 8 写点登记与 allowlist、不改 `UNRESOLVED_DERIVED` 语义 | 本计划锁定 |
| D7 | `verify-2653.sh` 只做薄封装（provenance 与 模式分派），扫描 / 判定逻辑唯一来源仍是 `verify-2647.sh` | 本计划锁定 |
| D8 | 验收器变更授权 = `#2647` Round 4 审计登记的闭包缺口 与 独立 Issue（本单，`Parent: #2647`）；不得在本单夹带业务断言修改 | Architect（本计划锁定） |
| D9 | **期望值修订纪律**：清洁树 token 期望值只能来自实测事实；修订必须走 plan revision（记录旧值 / 新值 / 实测命令 / 语义）并同步翻转旧断言，**禁止**在实现侧静默改期望值或改扫描口径去凑旧值。`COLUMN_UPDATE_EXCLUDED` 的权威值是 4（语义：被正确排除的非 users 列级写点条数），非零为健康信号 | Architect（Rev.3 锁定） |
| D10 | **禁止钉死行号**：矩阵 / G0 / 登记表一律只钉 `path`、模型、`reason`、token 值；行号随 rebase 与合并漂移，不得作为断言 | Architect（Rev.3 锁定） |
| D11 | 若 rebase 到最新 `origin/develop` 后出现**本轮未记录**的既有 token 漂移（例如 develop 新增了合法 role 写点导致 `ROLE_SITES_ENUM` 变化），按 `root_cause: plan_gap` 再次升级并附 `r1` artifact，**不得**在本单内改登记表或期望值 | Architect（Rev.3 锁定） |

### Out of Scope

- 业务代码、API、DB、前端任何改动。
- 跨函数数据流 / 反射 / ORM 钩子 / 原生 `Exec` SQL 写 role 的检测（需 AST 或运行时插桩，另立评估 Issue）。
- 把扫描器从 Python 正则迁移到 Go AST（另立 Issue）。
- `#2647` 的 8 个写点增删、allowlist 调整、`expected` 中既有 16 项 token 期望值调整。
- 全量 `go test ./...` / 构建（本单零 Go 改动）。
- `docs/evidence/2647/` 既有 artifact 的重生成（`ISSUE=2647` 默认行为不变）。

### Dependencies

- #2647

### Workload

- Size: M
- Basis: 2 个门禁脚本（`verify-2647.sh` 形态扩展 与 `verify-2653.sh` 薄封装） 与 2 条证据行 与 2 个 artifact 与 1 条 gate；零业务代码、零 Go 测试、零外部依赖；Rev.3 仅改期望值与事实口径，不扩范围
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 三种真实可行的 `users` role 写形态对门禁不可见，`_gate` 仍 `exit 0`（假绿）；且清洁树非 users 列级写点被单行 grep 少算 3 处 | fact 1 至 5 与 Rev.3 事实核对 |
| 2 | 触发条件（trigger） | 开发者用 `Update("role", …)` / `map[string]any{…}` / `Updates(<外来 map>)` 写 role 而不写镜像时 | fact 1 / 3 / 5 |
| 3 | 根因（root cause） | 扫描器形态白名单按**字面拼写**与**单行**实现：未覆盖单列 Update 语句、`any` 别名、非本地 map 目标 | fact 4 / 9 |
| 4 | 测试盲点（test blind spot） | 既有注入负例只覆盖 4 形态（②③④⑤ 的子集），缺 F1 / F2 / F3 → 缺口无法自证；计划侧则以单行 grep 作为基线，进一步放大假绿 | fact 7 与 Rev.3 修订 #1 |
| 5 | 同类扫描（same-class paths） | 其余近似分析盲区（跨函数 / 反射 / 原生 SQL）已显式列入 Out of Scope，不在本单静默扩张 | Out of Scope |
| 6 | 修复层（fix layer） | 门禁脚本层（扫描形态 与 登记表 与 注入负例），不下沉业务层、不改被检对象 | 变更点 1 至 7 |
| 7 | 红绿实证（red-green） | 红：注入 F1 / F2 / F3 后门禁 `EXIT=1`（含归因 token）；绿：清洁树 21 项 token 全为期望值 | R1 / R2 |
| 8 | 防复发（prevention） | ① 三形态各有注入负例且要求归因；② `UNRESOLVED_REGISTRY_UNLINKED=0` 防登记腐烂；③ 既有 16 项 token 等值锁死清洁树计数；④ D9 规定期望值只能来自实测且需翻转旧断言；⑤ D10 禁止钉死行号 | R1 / R2、D1 / D4 / D5 / D9 / D10 |
| 9 | 影响面（blast radius） | 仅 `scripts/verify-2647.sh`（默认行为不变）与新增 `scripts/verify-2653.sh`；`docs/evidence/2647/*` 不重生成 | 变更点 7 / 8、Out of Scope |
| 10 | 未修边界（deferred） | 跨函数数据流 / 反射 / ORM 钩子 / 原生 SQL / AST 迁移 → 另立；不构成本单验收面 | Out of Scope |

*Model: DeepSeek V4.1 Flash 1017*


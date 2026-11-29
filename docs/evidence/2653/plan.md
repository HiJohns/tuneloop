## Accepted Plan — #2653 [Follow-up of #2647] R2 写点枚举补三形态（单列 Update / map[string]any / 非本地 map target）

Tags: bug, code:tooling
Parent: #2647

### 背景（验收器闭包缺口，非业务缺陷）

`#2647` Round 4 审计（PASS）期间发现 `scripts/verify-2647.sh` 的 R2 写点枚举存在**闭包缺口**：三种**真实可行**的 `users.role` / `users.roles` 写形态对扫描器不可见，`_gate` 仍 `exit 0` → 门禁形同虚设。本单只补枚举面与负例，**不动业务代码**、**不放宽任何既有断言**。

### 现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | F1「单列 Update 写 role」在清洁树已有一个**真实案例**，但它写的是 `SiteMember`（必须排除，否则 `ROLE_SITES_ENUM` 会从 8 变 9 而误报） | `backend/handlers/transit_site_admin.go:393` `db.Model(&member).Update("role", req.Role)`；`:375` `var member models.SiteMember` |
| 2 | 同上，全仓 `Update("role"\|"roles")` 仅此 1 处；`UpdateColumn` 0 处 → F1 检测器的**清洁树基线** = 「看见 1 个非 users 列写并排除」 | `grep -rnE '\.(Update\|UpdateColumn)\("roles?"' backend/handlers/*.go` → 1 命中（transit_site_admin.go:393）；`\.UpdateColumn\(` → 0 命中 |
| 3 | F2「`map[string]any`」在 `backend/` 全域 **0 命中** → 形态对齐不改变清洁树计数 | `grep -rn 'map\[string\]any' backend --include='*.go'` → 0 |
| 4 | 扫描器当前只认 `map[string]interface{}{`（F2 缺口根因） | `scripts/verify-2647.sh:565`、`:575`、`:600`、`:606`、`:659`、`:660` 的 `map\[string\]interface\{\}\{` 硬编码正则 |
| 5 | F3「`Updates(<ident>)` 键集合在扫描面外」：清洁树有大量 `Updates(<ident>)`，其中 users 目标的 `updates` / `localUpdates` / `photoUpdates` 等多为**同函数本地 map 字面量**（可解析），少数由 helper 构造（不可解析）→ 后者须登记 | `grep -rnoE '\.Updates\([^)]{0,40}' backend/handlers/*.go`（30+ 命中）；`backend/handlers/iam_proxy.go:622 Updates(localUpdates)`、`backend/handlers/user_onboarding.go:82 Updates(updates)` 等 |
| 6 | 门禁判定唯一入口 `gate_run`：tokens 与 `expected` 全等断言；写点登记键 = `path+form+occurrence-index`（不含行号） | `scripts/verify-2647.sh:697-940` |
| 7 | 既有注入负例 4 形态（`injC/injD/injH/injI`）走「副本树注入 + 必须 `EXIT=1`」模式，注入锚点 = `user_staff.go` 的 `setUserRolesMirror(updates, mirror.All)` 块之后 | `scripts/verify-2647.sh:944-990` |
| 8 | 清洁树期望 token 是**字面量等值**（`WRITE_SITES_ENUM=8`、`ROLE_SITES_ENUM=8`、`ALLOWLIST_ENTRIES=3`、`INIT_IAM_ROLE_ENTRIES=11` 等 16 项），任何形态扩展都必须保持这些值 | `scripts/verify-2647.sh:825-848`（`expected` 字典） |
| 9 | 内部模式 `_gate <root> <tree> [artifact]` 已是「R2/R10/R12/注入共用同一判定」的唯一入口 → 本单新增形态只改 `scan_sites` + `expected`，**不得**复制判定逻辑 | `scripts/verify-2647.sh:4`、`:1389-1394` |
| 10 | provenance 由 `ISSUE` 派生（`COMMIT=git log --grep="^fix(issue-$ISSUE)"`、`EDIR=docs/evidence/$ISSUE`）→ #2653 复用时必须以 override 方式改 `ISSUE`，否则 P14 provenance 会对不上本单 fix commit | `scripts/verify-2647.sh:26-27`、`:48-51` |

### 变更点

1. **F1 新形态 ⑥ `column-update`（单列 Update / UpdateColumn）**：在 `scan_sites()` 中新增「链式语句」扫描——以 `Model(` 起始、允许跨行（按括号配平与行尾 `.`／`(` 续行）收集语句；解析 `Model(<target>)` 的**实际模型**（`&models.X{}` → X；`&ident` → `ident_model`）；命中 `.(Update|UpdateColumn)\("roles?", <expr>)` 时：
   - key=`roles` 且 model=`User` → 追加 `sites` 条目（`form='column-update'`，`target='users@<func>'`）；
   - key=`role` 且 model=`User` → 追加 `role_sites` 条目（`form='column-update'`，同 target）；
   - model≠`User`（如 `SiteMember`）→ 进 `excluded`，`reason='non-users column update'`，并计入新 token `COLUMN_UPDATE_EXCLUDED`；
   - model 解析不到（`unknown`）且 key∈{role,roles} → 进 `excluded`，`reason='unresolved column update model'`，**不**计入写点（避免把请求字段当 DB 写）。
2. **F2 `map[string]any` 等价拼写**：把所有 `map\[string\]interface\{\}\{` 的形态识别点改为 `map\[string\](?:interface\{\}|any)\{`（`map-literal-key` / `inline-map-literal` 两条链），并在 `locals()` 的「本地 map 字面量」判定（F3 用）同步支持 `any`。新增 token `MAP_ANY_LITERAL`（清洁树 0）。
3. **F3 非本地 map target → UNRESOLVED 段**：对 users 目标的 `Updates(<ident>)`：
   - ident 在**同函数内**由 `map[string]interface{}{…}` / `map[string]any{…}` 本地构造 → 可解析（键由既有形态覆盖），不计数；
   - ident 命中登记表 `REGISTRY_OPAQUE_MAPS`（`path<TAB>func<TAB>ident<TAB>reason`，逐条 reason，如 `helper-built` / `typed param`）→ 登记豁免；
   - 其余 → 进 `unresolved` 段（artifact 输出 `## UNRESOLVED_TARGET` 段，含 `path:line func ident reason`），并计入 `UNRESOLVED_TARGET`。
   - 新 token：`UNRESOLVED_TARGET`（清洁树 0）、`UNRESOLVED_REGISTRY_UNLINKED`（登记但未命中 = 0，防登记腐烂）、`UNRESOLVED_REGISTRY_STALE`（0）。原 `UNRESOLVED_DERIVED` 语义与值（0）保持不变，两者互不替代。
4. **配对口径（F1 必需）**：`site_target()` 对 `column-update` 返回 `users@<func>`，使同函数内 `Update("role", …)` 与 `Update("roles", <mirror>.All)` 可按 D9（同文件 + 同函数 + 同 target + ≤15 行）配对；不得与既有 `ident` / `lit@line` / `inline@idx` 键冲突。
5. **注入负例 F1/F2/F3**：沿用既有「副本树 + 必须 `EXIT=1`」模式，在 `user_staff.go` 同一锚点后分别注入
   - `injF1`：`_ = db.Model(&models.User{}).Where("id = ?", userID).Update("role", newRole)`（期望红因：`ROLE_ASSIGN_WITHOUT_MIRROR=1`）；
   - `injF2`：`upd := map[string]any{"role": "site_admin"}; _ = db.Model(&models.User{}).Where("id = ?", userID).Updates(upd)`（期望红因：`ROLE_SITES_UNREGISTERED=1`）；
   - `injF3`：新增 helper `func zzUnresolved2653(db *gorm.DB, payload map[string]interface{}) { db.Model(&models.User{}).Where("id = ?", 1).Updates(payload) }`（期望红因：`UNRESOLVED_TARGET=1`）。
   - artifact 每条必须输出 `R2_INJECT_<form>_EXIT=1` **与** `R2_INJECT_<form>_ATTRIBUTION=<token>=<value>`（证明红来自预期机制，而非任意失败）。
6. **判定逻辑单一入口**：把「7 形态注入」抽成 `run_form_injections <artifact>`，由 `row_r2` 与新增内部模式 `_inject [artifact]` 共用；`row_r2` 行为对既有 4 形态保持等价（token 名与期望值不变）。
7. **`scripts/verify-2653.sh`（本单证据执行器，薄封装）**：
   - `ISSUE_OVERRIDE` 支持：`scripts/verify-2647.sh` 的 `ISSUE="${ISSUE_OVERRIDE:-2647}"`（默认行为与 provenance 完全不变）；
   - `verify-2653.sh r1` → `ISSUE_OVERRIDE=2653` + `verify-2647.sh _gate` → 写 `docs/evidence/2653/R1-clean-gate.txt`（清洁树 21 项 token）；
   - `verify-2653.sh r2` → `ISSUE_OVERRIDE=2653` + `verify-2647.sh _inject` → 写 `docs/evidence/2653/R2-inject-forms.txt`（7 形态注入 + 归因行）；
   - 两个 artifact 首行均为本单 provenance（`# build=1.0.<短码> # commit=<fix 40 位> # dirty=false`），次行 `# tree=<HEAD>`。
8. **零业务改动**：#2647 的 8 个写点登记（`REGISTRY` / `REGISTRY_ROLE`）、`ALLOWLIST`、`REGISTRY_LITERAL_IAM`、`expected` 中既有 16 项 token 的期望值**一个都不改**（只追加）。

### 既有断言影响（0 翻转，纯追加）

| 检查 | 结果 | 依据 |
|---|---|---|
| 既有 16 项 token 期望值 | **不变**（新增形态不得改变清洁树计数） | 事实 1/3/8；`ROLE_SITES_ENUM=8`、`WRITE_SITES_ENUM=8` 等 |
| 既有 4 形态注入（injC/injD/injH/injI） | **行为不变**（仍 `EXIT=1` + 同名 token） | 事实 7；变更点 6 |
| `UNRESOLVED_DERIVED` | **语义与值不变**（0）；F3 用独立 token，不复用不覆盖 | 变更点 3 |
| 8 个写点登记 / allowlist 条目 | **不变**（不增不减；`UNRESOLVED_REGISTRY_*` 是**新**表，与写点登记分离） | 变更点 8 |
| 业务代码与 Go 测试 | **零改动**（本单只改门禁脚本） | 变更点 1–7 |

### 验收规则变更授权（强制声明）

本单**改的是验收器本身**。依据 `#2647` Round 4 审计结论（PASS 期间登记的「验收器闭包缺口」），且由独立 Issue（本单，`Parent: #2647`）承接 → 符合「验收规则变更须独立 Issue 且不得在同一 Issue 内为迁就实现而改门禁」的要求。方向**只收紧不放宽**：新增 3 形态可见性 + 3 条注入负例 + 3 项闭环 token。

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
| R1 清洁树门禁等值（既有 16 项 + 新增 5 项） | `scripts/verify-2647.sh` | `bash scripts/verify-2653.sh r1` | 清洁树 `backend/handlers` | CLI（python 扫描 + bash 门禁） | `WRITE_SITES_ENUM=8`、`WRITE_SITES_UNREGISTERED=0`、`WRITE_SITES_STALE=0`、`WRITE_INLINE_LITERAL=0`、`ROLE_SITES_ENUM=8`、`ROLE_SITES_UNREGISTERED=0`、`ROLE_SITES_STALE=0`、`ROLE_SITE_SAME_SOURCE=8`、`ROLE_ASSIGN_WITHOUT_MIRROR=0`、`DELTA_ONLY_REGISTERED=1`、`UNRESOLVED_DERIVED=0`、`ALLOWLIST_ENTRIES=3`、`ALLOWLIST_UNLINKED=0`、`INIT_IAM_ROLE_ENTRIES=11`、`INIT_IAM_ROLE_UNLINKED=0`、`LITERAL_ROLE_UNACCOUNTED=0`、`COLUMN_UPDATE_EXCLUDED=1`、`MAP_ANY_LITERAL=0`、`UNRESOLVED_TARGET=0`、`UNRESOLVED_REGISTRY_UNLINKED=0`、`UNRESOLVED_REGISTRY_STALE=0` | R1 |
| R2 七形态注入负例（既有 4 + 新增 3） | `scripts/verify-2653.sh` | `bash scripts/verify-2653.sh r2` | 副本树注入 `user_staff.go` | CLI（副本树 + 同一 `gate_run`） | `R2_INJECT_injC_EXIT=1`、`R2_INJECT_injD_EXIT=1`、`R2_INJECT_injH_EXIT=1`、`R2_INJECT_injI_EXIT=1`、`R2_INJECT_injF1_EXIT=1`、`R2_INJECT_injF2_EXIT=1`、`R2_INJECT_injF3_EXIT=1`、`R2_INJECT_injF1_ATTRIBUTION=ROLE_ASSIGN_WITHOUT_MIRROR=1`、`R2_INJECT_injF2_ATTRIBUTION=ROLE_SITES_UNREGISTERED=1`、`R2_INJECT_injF3_ATTRIBUTION=UNRESOLVED_TARGET=1`、`R2_FORMS_COVERED=7`、`R2_INJECT_RED_ALL=1`、`EXIT=0` | R2 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 清洁树 `backend/handlers`（`git rev-parse HEAD` 的 `# tree=` 记录）+ `REGISTRY_OPAQUE_MAPS` 登记表 | `bash scripts/verify-2653.sh r1` | `docs/evidence/2653/R1-clean-gate.txt` | 21 项 token（16 项既有等值 + `COLUMN_UPDATE_EXCLUDED=1`、`MAP_ANY_LITERAL=0`、`UNRESOLVED_TARGET=0`、`UNRESOLVED_REGISTRY_UNLINKED=0`、`UNRESOLVED_REGISTRY_STALE=0`），且 artifact 含 `## UNRESOLVED_TARGET` 段与 `EXCLUDED` 中 `transit_site_admin.go:393` 条目 | 任一既有 token 值漂移（如 `ROLE_SITES_ENUM=9`，说明 F1 未解析模型而误计 SiteMember）→ FAIL；`UNRESOLVED_REGISTRY_UNLINKED>0`（登记腐烂）→ FAIL |
| R2 | 7 个固定注入片段（`injC/injD/injH/injI` 既有 + `injF1/injF2/injF3` 新增），均在 `tmp/` 副本树 | `bash scripts/verify-2653.sh r2` | `docs/evidence/2653/R2-inject-forms.txt` | `R2_INJECT_<form>_EXIT=1` ×7 + 新增三例的 `_ATTRIBUTION` 归因行 + `R2_FORMS_COVERED=7` + `R2_INJECT_RED_ALL=1` + `EXIT=0` | 任一注入 `EXIT=0`（形态不可见）→ FAIL；红因不符（如 injF1 靠 `WRITE_SITES_UNREGISTERED` 而非 `ROLE_ASSIGN_WITHOUT_MIRROR`）→ FAIL；注入改了工作树 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2653.sh r1` | `docs/evidence/2653/R1-clean-gate.txt` | exit 0 且含 `WRITE_SITES_ENUM=8` `WRITE_SITES_UNREGISTERED=0` `WRITE_SITES_STALE=0` `WRITE_INLINE_LITERAL=0` `ROLE_SITES_ENUM=8` `ROLE_SITES_UNREGISTERED=0` `ROLE_SITES_STALE=0` `ROLE_SITE_SAME_SOURCE=8` `ROLE_ASSIGN_WITHOUT_MIRROR=0` `DELTA_ONLY_REGISTERED=1` `UNRESOLVED_DERIVED=0` `ALLOWLIST_ENTRIES=3` `ALLOWLIST_UNLINKED=0` `INIT_IAM_ROLE_ENTRIES=11` `INIT_IAM_ROLE_UNLINKED=0` `LITERAL_ROLE_UNACCOUNTED=0` `COLUMN_UPDATE_EXCLUDED=1` `MAP_ANY_LITERAL=0` `UNRESOLVED_TARGET=0` `UNRESOLVED_REGISTRY_UNLINKED=0` `UNRESOLVED_REGISTRY_STALE=0` | PASS（21 项 token 全为期望值） | 既有 token 漂移（`ROLE_SITES_ENUM=9` 等）、清洁树出现 `UNRESOLVED_TARGET>0`、登记表腐烂（UNLINKED>0）→ FAIL | dev |
| R2 | `bash scripts/verify-2653.sh r2` | `docs/evidence/2653/R2-inject-forms.txt` | exit 0 且含 `R2_INJECT_injC_EXIT=1` `R2_INJECT_injD_EXIT=1` `R2_INJECT_injH_EXIT=1` `R2_INJECT_injI_EXIT=1` `R2_INJECT_injF1_EXIT=1` `R2_INJECT_injF2_EXIT=1` `R2_INJECT_injF3_EXIT=1` `R2_INJECT_injF1_ATTRIBUTION=ROLE_ASSIGN_WITHOUT_MIRROR=1` `R2_INJECT_injF2_ATTRIBUTION=ROLE_SITES_UNREGISTERED=1` `R2_INJECT_injF3_ATTRIBUTION=UNRESOLVED_TARGET=1` `R2_FORMS_COVERED=7` `R2_INJECT_RED_ALL=1` `EXIT=0` | PASS（13 项 token 全为期望值） | 任一注入 EXIT 非 1（形态不可见）、归因 token 不符、`R2_FORMS_COVERED` 少于 7 → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2653.sh`（`r1` / `r2`）→ 内部复用 `scripts/verify-2647.sh` 的 `_gate` / `_inject`（同一 `scan_sites` + `gate_run`，不复制判定）。
- provenance：`ISSUE_OVERRIDE=2653` → `COMMIT=$(git log --grep='^fix(issue-2653)' -1)`；每个 artifact 首行 `# build=1.0.<fix短码> # commit=<fix 40 位> # dirty=false`，次行 `# tree=<HEAD sha>`。
- 注入全部在 `tmp/evidence-2653/inj-<form>/` 副本树完成，**工作树零改动**（`dirty=false` 由脚本自身核对）。
- 逐条清单（全部位于 `docs/evidence/2653/`）：
  - `docs/evidence/2653/R1-clean-gate.txt`
  - `docs/evidence/2653/R2-inject-forms.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2653 --summary-file tmp/pre-ready-2653-summary.md --changed-files tmp/pre-ready-2653-changed.txt --evidence-file docs/evidence/2653/evidence.json --report docs/evidence/2653/pre-ready-2653.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 被检测对象 = `backend/handlers/*.go`（只读扫描，不改）；
  - 门禁判定 = `scripts/verify-2647.sh` 的 `scan_sites()` + `gate_run()`（唯一判定入口，本单只扩形态，不复制逻辑）；
  - 形态清单 = 本单 F1/F2/F3 + 既有 ①–⑤（`scan_sites` 头部注释为准）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -rnE '\.(Update|UpdateColumn)\("roles?"' backend/handlers/*.go` → 必须仅 `transit_site_admin.go:393`（非 users，`var member models.SiteMember`）；
  - `grep -rn 'map\[string\]any' backend --include='*.go'` → 0 命中；
  - `grep -rnoE '\.Updates\([A-Za-z_][A-Za-z0-9_]*\)' backend/handlers/*.go` → 逐条判定「同函数本地 map 字面量 / 已登记 / UNRESOLVED」，把 baseline 清单与理由写进 `REGISTRY_OPAQUE_MAPS` 与 Work Summary 的 `### OPAQUE_MAP_PROBE` 段。
- **损坏输入拒绝规则**：
  - 扫描器必须 fail-loud：模型/键集合解析不到 → 进 `EXCLUDED` 或 `UNRESOLVED` 段留痕，**禁止静默丢弃**；
  - `UNRESOLVED` 段条目必须带 `reason`，无 reason 视为实现缺陷；
  - 注入用例不得修改工作树（副本树），脚本结束必须 `git status --porcelain -- backend/` 为空。
- **工具盲区（Work Summary 必须记录）**：
  - 扫描器是正则 + 花括号配平的**近似**分析，不做 Go 类型推导/跨函数数据流：`Updates(buildX())`、反射、ORM 钩子、`Exec` 原生 SQL 写 role 仍不可见 → 本单不承诺这些形态（列入 Out of Scope）；
  - F1 的「语句边界」按括号配平 + 行尾续行符启发，可能对极端链式写法（三元表达式拼链）漏判；
  - 形态可见性由注入负例证明（`EXIT=1` + 归因），**不得**用「正则已加入」代替运行证据。
- **契约影响**：零 API/DB/前端契约变更（本单只改门禁脚本）→ Work Summary 需 `### 契约三向核对` 段并说明「无契约面」。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | **只收紧不放宽**：既有 16 项 token 期望值、8 个写点登记、allowlist 全部不变 | 本计划锁定 |
| D2 | F1 必须解析 `Model(<target>)` 实际模型；非 users（`SiteMember` 等）进 `EXCLUDED` 并计入 `COLUMN_UPDATE_EXCLUDED`，禁止整族计数 | 本计划锁定 |
| D3 | F2 以 `map[string](interface{}\|any)` 等价识别；两种拼写走同一形态与同一登记键 | 本计划锁定 |
| D4 | F3 口径 = users 目标 + `Updates(<ident>)` + 同函数内不可解析为本地 map 字面量 + 未登记 → `UNRESOLVED_TARGET`；登记表必须逐条 reason，`UNRESOLVED_REGISTRY_UNLINKED=0` 防腐烂 | 本计划锁定 |
| D5 | 注入全部在副本树；每条必须同时断言 `EXIT=1` **与归因 token**（红因可核验） | 本计划锁定 |
| D6 | 不改业务代码、不改 `#2647` 的 8 写点登记与 allowlist、不改 `UNRESOLVED_DERIVED` 语义 | 本计划锁定 |
| D7 | `verify-2653.sh` 只做薄封装（provenance + 模式分派），扫描/判定逻辑唯一来源仍是 `verify-2647.sh` | 本计划锁定 |
| D8 | 验收器变更授权 = `#2647` Round 4 审计登记的闭包缺口 + 独立 Issue（本单，`Parent: #2647`）；不得在本单夹带业务断言修改 | Architect（本计划锁定） |

### Out of Scope

- 业务代码、API、DB、前端任何改动。
- 跨函数数据流 / 反射 / ORM 钩子 / 原生 `Exec` SQL 写 role 的检测（需 AST 或运行时插桩，另立评估 Issue）。
- 把扫描器从 Python 正则迁移到 Go AST（另立 Issue）。
- `#2647` 的 8 个写点增删、allowlist 调整、`expected` 中既有 token 期望值调整。
- 全量 `go test ./...` / 构建（本单零 Go 改动）。
- `docs/evidence/2647/` 既有 artifact 的重生成（`ISSUE=2647` 默认行为不变）。

### Dependencies

- #2647

### Workload

- Size: M
- Basis: 2 个门禁脚本（`verify-2647.sh` 形态扩展 + `verify-2653.sh` 薄封装）+ 2 条证据行 + 2 个 artifact + 1 条 gate；零业务代码、零 Go 测试、零外部依赖
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 三种真实可行的 `users` role 写形态对门禁不可见，`_gate` 仍 `exit 0`（假绿） | 事实 1–5 |
| 2 | 触发条件（trigger） | 开发者用 `Update("role", ...)` / `map[string]any{...}` / `Updates(<外来 map>)` 写 role 而不写镜像时 | 事实 1/3/5 |
| 3 | 根因（root cause） | 扫描器形态白名单按**字面拼写**与**单行**实现：未覆盖单列 Update 语句、`any` 别名、非本地 map 目标 | 事实 4/9 |
| 4 | 测试盲点（test blind spot） | 既有注入负例只覆盖 4 形态（②③④⑤ 的子集），缺 F1/F2/F3 → 缺口无法自证 | 事实 7 |
| 5 | 同类扫描（same-class paths） | 其余近似分析盲区（跨函数/反射/原生 SQL）已显式列入 Out of Scope，不在本单静默扩张 | Out of Scope |
| 6 | 修复层（fix layer） | 门禁脚本层（扫描形态 + 登记表 + 注入负例），不下沉业务层、不改被检对象 | 变更点 1–7 |
| 7 | 红绿实证（red-green） | 红：注入 F1/F2/F3 后门禁 `EXIT=1`（含归因 token）；绿：清洁树 21 项 token 全为期望值 | R1/R2 |
| 8 | 防复发（prevention） | ① 三形态各有注入负例且要求归因；② `UNRESOLVED_REGISTRY_UNLINKED=0` 防登记腐烂；③ 既有 16 项 token 等值锁死清洁树计数 | R1/R2、D1/D4/D5 |
| 9 | 影响面（blast radius） | 仅 `scripts/verify-2647.sh`（默认行为不变）+ 新增 `scripts/verify-2653.sh`；`docs/evidence/2647/*` 不重生成 | 变更点 7/8、Out of Scope |
| 10 | 未修边界（deferred） | 跨函数数据流 / 反射 / ORM 钩子 / 原生 SQL / AST 迁移 → 另立；不构成本单验收面 | Out of Scope |

*Model: DeepSeek V4.1 Flash 1017*


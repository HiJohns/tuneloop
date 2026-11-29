## Accepted Plan — #2661 把「删除既有 no-mirror 登记行 → fail-loud」做成可执行、可重放的负例（接管 #2657 R1 的不可执行措辞）

> **来源**：#2657 审计收口时按 Acceptance Freeze（#183）另立的验收缺口 follow-up（`followup:acceptance`，origin=#2657，fingerprint=dfc07e2a6b7a）。缺口是**证据形态**而非实现缺陷：#2657 的 R1 负例写「从 `REGISTRY_ROLE` 删掉 `user_cache.go` 行」，但该行从未存在于 `REGISTRY_ROLE`（它只在 `REGISTRY_ROLE_NO_MIRROR` 中），删不存在的行是 no-op，`ROLE_SITES_UNREGISTERED` 仍为 0；真正证明「删除既有登记 → 门禁转红」的等价负例只以文字写在 `docs/evidence/2657/evidence.json` 的 `negative_result` 里，**没有可重放 artifact**。
> **本单交付**：在 `scripts/verify-2657.sh` 新增 `r7` 执行器行（绿样 + 红样同一份门禁、同一棵树，只有「登记的 no-mirror 行是否被删除」这一差异），产出可重放 artifact `docs/evidence/2661/R1-nomirror-removal-negative.txt`，并**在本单计划/证据中校正** #2657 R1 的负例措辞（不回写 #2657 已冻结的历史 artifact）。

### 决策摘要

1. **新增 `r7` 行，而不是往 `r3` 加第四例**：`docs/evidence/2657/R3-no-mirror-registry.txt` 是已关闭 Issue 的冻结证据（`evidence.json` 记 `plan_sha256`，重跑会改写 build/commit provenance 并让历史链失真）。新增行把新证据落在本单目录，`r3` 的既有语义与产物一律不动（见 `## Decision Lock` D2）。
2. **绿样 + 红样成对出现在同一 artifact**：绿样 = 未改动的登记表跑门禁（`EXIT=0`、`NO_MIRROR_REGISTRY_EXEMPT=1`）；红样 = `verify-2647.sh` 副本删掉 `backend/handlers/user_cache.go` 的 no-mirror 登记行后跑同一门禁（`EXIT=1`、`ROLE_SITES_UNREGISTERED=1`、`ROLE_ASSIGN_WITHOUT_MIRROR=1`、`NO_MIRROR_REGISTRY_EXEMPT=0`），且红样的检测集合不变（`ROLE_SITES_ENUM=9`）。两者只差一行登记，排除「红样其实是别的原因转红」。
3. **红样必须留下归因行**：断言 `$out.detail` 中出现 `ASSERT_FAIL: ROLE_SITES_UNREGISTERED=backend/handlers/user_cache.go ...` 与 `ASSERT_FAIL: ROLE_ASSIGN_WITHOUT_MIRROR backend/handlers/user_cache.go:...`，证明转红来自该站点而非无关 token。
4. **`ISSUE_OVERRIDE` 支持**（复刻 #2653/#2657 D5 既有口径）：`scripts/verify-2657.sh` 的 `ISSUE=2657` 改为 `ISSUE="${ISSUE_OVERRIDE:-2657}"`，未设环境变量时 provenance/产物目录与现在**完全一致**（`docs/evidence/2657/*` 不被本单重写）。
5. **判定逻辑零复制**：`r7` 只做编排（复制脚本、删一行登记、跑 `_gate`、按 token 断言），形态识别与门禁判定仍唯一来自 `scripts/verify-2647.sh` 的 `gate_run`（禁止在本脚本复制判定逻辑，否则判据分叉）。
6. **不改业务代码**：`backend/handlers/*.go` 一律不动；本单只动验收执行器与证据。

### 语义变更 / 被校正的既有断言

| 位置 | 旧期望（不可执行） | 新期望（可执行） | 理由 |
|---|---|---|---|
| #2657 R1 负例措辞 | 「从 `REGISTRY_ROLE` 删掉 `user_cache.go` 行 → `ROLE_SITES_UNREGISTERED=1`」 | 「从 `REGISTRY_ROLE_NO_MIRROR` 删掉 `user_cache.go` 行 → `ROLE_SITES_UNREGISTERED=1` 且 `ROLE_ASSIGN_WITHOUT_MIRROR=1` 且 `NO_MIRROR_REGISTRY_EXEMPT=0` → 门禁 `EXIT=1`」 | `user_cache.go` 从未进 `REGISTRY_ROLE`，旧措辞是 no-op；新措辞与 `gate_run` 的 `reg_role_all = reg_role ∪ no_mirror_keys` 判定一致 |

- **正面断言零翻转**：本单不修改任何既有 token 的期望值（`ROLE_SITES_ENUM=9` / `ROLE_SITE_SAME_SOURCE=8` / `ROLE_ASSIGN_WITHOUT_MIRROR=0` / `NO_MIRROR_REGISTRY_*` 全部保持 #2657 冻结值）。
- **不回写历史**：`docs/evidence/2657/{plan.md,evidence.json,R1,R2,R3,R6,R11,R12}` 一律不重生成（`plan_sha256` 与 build/commit provenance 冻结）；措辞校正记录在本单计划与 `docs/evidence/2661/evidence.json`，使审计链为「#2657 R1（冻结，措辞有缺陷）→ #2661 R1（可执行负例 + artifact）」。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 「删除既有 no-mirror 登记行 → 门禁 fail-loud」可执行负例（绿样/红样成对 + 归因行），接管 #2657 R1 的不可执行措辞 | `scripts/verify-2657.sh` | `ISSUE_OVERRIDE=2661 bash scripts/verify-2657.sh r7` | 绿样 = 未改动登记表；红样 = `verify-2647.sh` 副本删掉 `user_cache.go` 的 no-mirror 登记行（同一棵树、同一门禁） | CLI（bash + python 静态扫描；零 DB、零网络、零 Go 构建） | 执行器自身 `EXIT=0`（负例按预期转红）：`R7_GREEN_EXIT=0`、`R7_GREEN_EXEMPT=1`、`R7_REMOVED_ROWS=1`、`R7_RED_EXIT=1`、`R7_RED_ROLE_SITES_ENUM=9`、`R7_RED_UNREGISTERED=1`、`R7_RED_RAM=1`、`R7_RED_EXEMPT=0`、`R7_RED_ASSERT_UNREGISTERED=1`、`R7_RED_ASSERT_RAM=1`、`R7_DEFAULT_ISSUE_2657=1` | R1 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 修后清洁树 `backend/handlers`（9 个 role 写点 = `REGISTRY_ROLE` 8 条 + `REGISTRY_ROLE_NO_MIRROR` 1 条）；红样 fixture = `scripts/verify-2647.sh` 的副本，仅把 `REGISTRY_ROLE_NO_MIRROR` 中的 `backend/handlers/user_cache.go<TAB>inline-map-literal<TAB>1<TAB>cache-triple-recompute…` 一行删除 | `ISSUE_OVERRIDE=2661 bash scripts/verify-2657.sh r7`（内部两次调用 `verify-2647.sh _gate`，判定唯一来源） | `docs/evidence/2661/R1-nomirror-removal-negative.txt`（文本：provenance 2 行 + `R7_*` token + `EXIT=`） |

### Assertions

- `EXIT=0`（执行器判定「负例按预期转红」，不是「门禁转红」）。
- 绿样（未改动）：`R7_GREEN_EXIT=0`、`R7_GREEN_EXEMPT=1`。
- 删除动作真实发生：`R7_REMOVED_ROWS=1`（副本脚本中 `user_cache.go` 的 no-mirror 登记行由 1 → 0）。
- 红样转红且归因正确：`R7_RED_EXIT=1`、`R7_RED_UNREGISTERED=1`、`R7_RED_RAM=1`、`R7_RED_EXEMPT=0`、`R7_RED_ASSERT_UNREGISTERED=1`、`R7_RED_ASSERT_RAM=1`。
- 检测集合不变（排除「红样因别的原因转红」）：`R7_RED_ROLE_SITES_ENUM=9` 与绿样 `NO_MIRROR_REGISTRY_EXEMPT=1` 同源事实一致。
- 默认口径不变：`R7_DEFAULT_ISSUE_2657=1`（脚本内 `ISSUE="${ISSUE_OVERRIDE:-2657}"` 恰好 1 处）。
- provenance：artifact 首行 `# build=1.0.<fix2661 短码> # commit=<fix2661 完整哈希> # dirty=false`，第二行 `# tree=<HEAD>`。
- **负例（本行即负例执行体，另加两条反向断言）**：
  - 若删除动作变成 no-op（`R7_REMOVED_ROWS=0`）→ 本行断言失配 → FAIL；
  - 若删除登记行后门禁仍绿（`R7_RED_EXIT=0`）或未登记站点被静默放行（`R7_RED_RAM=0`）→ FAIL。
  - 若有人把豁免改成全局静音，`R7_RED_EXEMPT=1` → FAIL。

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**
  - 判定与登记集合 = `scripts/verify-2647.sh` 的 `scan_sites` / `gate_run`：`reg_role_all = reg_role ∪ no_mirror_keys`，`unreg_role = det_role - reg_role_all`，`without_mirror` 只豁免 `applied_keys`（已登记且确无镜像的站点）。
  - no-mirror 登记表 = `scripts/verify-2647.sh` 的 `REGISTRY_ROLE_NO_MIRROR` here-doc（`path<TAB>form<TAB>index<TAB>reason`），当前 1 行，即 `backend/handlers/user_cache.go`（#2657 D3）。
  - 执行器复用口径 = `ISSUE_OVERRIDE`（`scripts/verify-2653.sh` 头部注释 / #2653 D7 / #2657 D5 已确立的既有模式）。
- **本单制定计划时的只读核对（analyze 阶段，light-only）**
  - `grep -n 'REGISTRY_ROLE_NO_MIRROR=' scripts/verify-2647.sh` → here-doc 首行 132、正文 133、结束 `TSV )"` 134；删除锚点唯一。
  - `grep -c 'user_cache.go' <(sed -n '114,124p' scripts/verify-2647.sh)` → `REGISTRY_ROLE` 内 **0** 命中（证实 #2657 R1 旧措辞是 no-op），`REGISTRY_ROLE_NO_MIRROR` 内 **1** 命中。
  - 读 `gate_run`（`scripts/verify-2647.sh:993-1027`）：删掉该登记行后 `unreg_role=[user_cache.go]`（=1）、`applied_keys=∅` → `without_mirror=1`、`NO_MIRROR_REGISTRY_EXEMPT=0`、`expected['ROLE_SITES_ENUM']=8 ≠ token 9` → `EXIT=1`，与 Issue 正文记录的本机重放一致。
  - `docs/evidence/2657/R1-clean-gate.txt` 现值为 `ROLE_SITES_UNREGISTERED=0` / `ROLE_ASSIGN_WITHOUT_MIRROR=0` / `NO_MIRROR_REGISTRY_EXEMPT=1` / `EXIT=0`（绿样基线）。
- **实施前差异核对（/work 必须跑并把结果写进 Work Summary）**
  - `ISSUE_OVERRIDE=2661 bash scripts/verify-2657.sh r7` → 期望 `EXIT=0` 且上述 `R7_*` token 全为期望值。
  - `grep -c '^ISSUE="\${ISSUE_OVERRIDE:-2657}"$' scripts/verify-2657.sh` → 1。
  - `git status --porcelain -- backend/` → 空（本单零 Go 改动）。
- **损坏输入 / 边界拒绝规则**
  - 删除锚点不存在（here-doc 结构被改）→ `python3` 抛异常 → 执行器 `exit 2`，禁止「删 0 行仍报 PASS」。
  - `R7_REMOVED_ROWS != 1` → 判红（防止「删错行 / 删多行」）。
  - 红样 token 若被门禁自身判为「未登记」之外的原因（`R7_RED_ROLE_SITES_ENUM != 9`）→ 判红（fixture 漂移）。
  - 副本脚本路径固定在 `tmp/evidence-2661/` 下，禁止就地改写仓库内 `scripts/verify-2647.sh`（红线：既有 artifact 与唯一判定源不得被负例污染）。
- **工具盲区（人工复核并写入 Work Summary）**
  - 本行只覆盖「登记表删除」这一档腐烂；「站点改名/删除」由 #2657 R3 负例 B（`NO_MIRROR_REGISTRY_UNLINKED`）覆盖，本单不重复。
  - 静态扫描边界（仅 `backend/handlers/*.go` 5 形态）沿用 #2647 D8，本单不扩。
  - `python3` here-doc 解析依赖 `REGISTRY_ROLE_NO_MIRROR="$(cat <<'TSV'` 字面量；若未来改成 `read -r -d ''` 等写法，`r7` 需同步（在脚本注释中标注该依赖）。

## Decision Lock

| ID | 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|---|
| D1 | **不回写 #2657 已冻结历史 artifact**（`docs/evidence/2657/*`）：R1 措辞缺陷由本单以「可执行负例 + 本单证据」接管，校正记录写在本单 plan/evidence/Work Summary | Architect | 本计划锁定 | 若 Owner 要求在 #2657 内改写 R1 措辞 → 会破坏 `evidence.json.plan_sha256` 与 build/commit provenance（已关闭单的历史链），需另立「历史证据修订」流程并由 Owner 决定，不在本单静默执行 |
| D2 | 负例落在**新增 `r7` 行**，不改 `r3`（不加第四例、不改 `NOMIRROR_CASES_PASS=3`） | Architect | 本计划锁定 | 若审计要求并入 r3 → 必须重生成 `docs/evidence/2657/R3-no-mirror-registry.txt`（改写已关闭单 provenance），回 Architect |
| D3 | 复用 `ISSUE_OVERRIDE` 模式（`ISSUE="${ISSUE_OVERRIDE:-2657}"`），默认行为与产物路径不变 | Architect | 本计划锁定 | 若审计反对参数化 → 回 Architect（备选：新建独立执行器，代价是判定逻辑复制风险） |
| D4 | 本单零业务代码改动（`backend/**` 不动），只改验收执行器与证据 | Architect | 本计划锁定 | 若发现实现缺陷（登记行本就该删/该改）→ 另立 Issue，不在本单夹带 |
| D5 | 负例必须**绿样 + 红样同 artifact**，且红样带 `ASSERT_FAIL` 归因行；只有红样没有绿样 → 不得 accept | Architect | 本计划锁定 | — |

## Out of Scope

- `scripts/verify-2647.sh` 的判定逻辑、登记表内容、期望值派生公式：**不改**（唯一判定源保持单份；本单只读它）。
- `docs/evidence/2657/*`（plan / evidence.json / R1 / R2 / R3 / R6 / R11 / R12）：**不重生成、不修改**（冻结 provenance）。
- `scripts/verify-2653.sh` 与 `docs/evidence/2653/*`：不动。
- `backend/handlers/user_cache.go` 与任何 Go 代码/注释：不动（本单零业务改动）。
- 站点改名/删除（`NO_MIRROR_REGISTRY_UNLINKED`）、空 reason（`_NO_REASON`）、双登记（`_CONFLICT`）三档检验：已由 #2657 R3 负例覆盖，本单不重复实现。
- 全量 `go test ./...` / 前端构建 / weapp 构建：本单零 Go、零前端改动，由批次 gate / pre-ready P5 承担。
- 预生产 / 真机复验：无运行时行为变更，不设 ops 行。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `ISSUE_OVERRIDE=2661 bash scripts/verify-2657.sh r7` | `docs/evidence/2661/R1-nomirror-removal-negative.txt` | exit 0；grep `R7_REMOVED_ROWS=1`、`R7_GREEN_EXIT=0`、`R7_GREEN_EXEMPT=1`、`R7_RED_EXIT=1`、`R7_RED_ROLE_SITES_ENUM=9`、`R7_RED_UNREGISTERED=1`、`R7_RED_RAM=1`、`R7_RED_EXEMPT=0`、`R7_RED_ASSERT_UNREGISTERED=1`、`R7_RED_ASSERT_RAM=1`、`R7_DEFAULT_ISSUE_2657=1`、`EXIT=0` | PASS | 删除登记行变成 no-op（`R7_REMOVED_ROWS=0`）或删行后门禁仍绿（`R7_RED_EXIT=0`）或未登记站点被静默放行（`R7_RED_RAM=0`）→ 断言失配 → FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2661/R1-nomirror-removal-negative.txt` | `# build=1.0.<fix2661 短码> # commit=<fix2661 完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Workload

- Size: S
- Basis: 1 个实现文件（`scripts/verify-2657.sh` 增 `r7` 行 + `ISSUE_OVERRIDE` 默认值）+ 1 条证据行 / 1 个 artifact + 1 个 gate artifact；零 migration、零 Go、零前端、零外部依赖（python3 静态扫描，无 DB/网络）
- Confidence: high（删除锚点与 `gate_run` 判定路径已逐行核对；Issue 正文记录的本机重放给出同一组期望值）

### Files（变更文件清单）

- `scripts/verify-2657.sh`
- `docs/evidence/2661/plan.md`
- `docs/evidence/2661/R1-nomirror-removal-negative.txt`
- `docs/evidence/2661/evidence.json`
- `docs/evidence/2661/pre-ready-2661.json`

### 实施要点（供 /work 执行，不含新功能）

1. `scripts/verify-2657.sh`：
   - `ISSUE=2657` → `ISSUE="${ISSUE_OVERRIDE:-2657}"`（默认不变）。
   - 用法扩为 `<r3|r6|r7>`；`ARTIFACT` 分派 `r7) ARTIFACT="$EDIR/R1-nomirror-removal-negative.txt"`。
   - 新增 `remove_nomirror_row <script> <path>`：python3 定位 `REGISTRY_ROLE_NO_MIRROR="$(cat <<'TSV'` 与 `TSV` 结束锚点，删掉 `path` 命中的行，**打印删除行数**；锚点缺失 → 非 0 退出。
   - 新增 `row_r7`：
     - 绿样：`gate "$ROOT" "$WORK/r7-green-tokens.txt"` → 记录 `R7_GREEN_EXIT` / `R7_GREEN_EXEMPT`。
     - 红样：`cp "$BASE" "$WORK/r7-nomirror-removal/scripts/verify-2647.sh"` → `R7_REMOVED_ROWS=$(remove_nomirror_row … 'backend/handlers/user_cache.go')` → `gate "$ROOT" "$WORK/r7-red-tokens.txt" "<副本>"` → 记录 `R7_RED_EXIT` / `R7_RED_ROLE_SITES_ENUM` / `R7_RED_UNREGISTERED` / `R7_RED_RAM` / `R7_RED_EXEMPT`。
     - 归因：从 `$WORK/r7-red-tokens.txt.detail` grep `^ASSERT_FAIL: ROLE_SITES_UNREGISTERED=backend/handlers/user_cache.go ` 与 `^ASSERT_FAIL: ROLE_ASSIGN_WITHOUT_MIRROR backend/handlers/user_cache.go:` → `R7_RED_ASSERT_UNREGISTERED` / `R7_RED_ASSERT_RAM`。
     - 默认口径守卫：`R7_DEFAULT_ISSUE_2657=$(grep -c '^ISSUE="${ISSUE_OVERRIDE:-2657}"$' scripts/verify-2657.sh)`。
     - 逐条断言（任一不符 → 本行返回 1，artifact `EXIT=1`）。
   - 头部注释补充：`r7` 说明 + 「**#2661 校正**：#2657 R1 旧负例（删 `REGISTRY_ROLE` 行）不可执行；可执行负例 = 删 `REGISTRY_ROLE_NO_MIRROR` 行」+ 对 here-doc 字面量的依赖提示。
2. 生成证据：`ISSUE_OVERRIDE=2661 bash scripts/verify-2657.sh r7`（fix commit 之后、清洁树上；`dirty=false`）。
3. 写 `docs/evidence/2661/evidence.json`（schema_version=1、issue=2661、build/commit=fix commit、dirty=false、R1 行 command/assert/expected/negative/negative_result 与上表逐字一致）与 `docs/evidence/2661/plan.md`（本计划原文，供 `plan-source.sh` 比对）。
4. 新增失败语义（未在既有断言覆盖的部分）：**删 0 行**（`R7_REMOVED_ROWS=0`）、**红样仍绿**（`R7_RED_EXIT=0`）、**豁免被静音**（`R7_RED_RAM=0`）三种退化各自触发本行 FAIL。

*Model: DeepSeek V4.1 Flash 1017*


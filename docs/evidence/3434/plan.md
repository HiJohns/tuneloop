## Accepted Plan (Rev 5)

Issue: #3434 — [Follow-up] #3433 只把 `scripts/verify-3359.sh` 的 fix commit 改为显式 pin；同类写法仍有 41 个 runner
Checks-Index: v1

> **Rev 5 变更摘要（相对 Rev 4，回应 #3434 comment #12 的 `PRECONDITION_FAIL`）**
> - Rev 4 的计划基线 `1de8a07ac` 之后又有 **2** 个未 pin 的 evidence runner 合入 `origin/develop`（`scripts/verify-3234.sh`、`scripts/verify-3428.sh`，分别随 PR #3480 / #3479 合入），反推行清单 257 → **259** 个文件 / 282 → **284** 行；Rev 4 的固定计数（`PINNED=49` / `ALLOWLISTED=208` / `DERIVE_VIOLATIONS=0`）再次无法同时成立。
> - 本 Rev 继续采用 **Option B**：把这 2 个新 runner 纳入本单 pin 范围（形式 **A′a**：`scripts/verify-3234.sh:70-74` 为 `HEAD_SHA` + `if [ -z "${FIX_REF:-}" ]` 块 + `FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"`，无 `export FIX_REF`；形式 **A′c**：`scripts/verify-3428.sh:61-65` 为 `if [ -z "${FIX_REF:-}" ]` 块 + `FIX_REF="${FIX_REF:-HEAD}"` + `export FIX_REF`），而不是把它们塞进 allowlist。`ALLOWLISTED` 与 `# baseline_count` 仍为 208，不抬高 ratchet。
> - `3234` pin = `108c3c177e68f0896ea3d936913935db2185fa2e`（`docs/evidence/3234/` provenance 众数 7/7 条，`dirty=false`；反推现值 == 基线，行为保持；为 `origin/develop` 祖先；subject `fix(issue-3234): r6 编译冒烟按豁免处理，产物不再写入矛盾的 RESULT: FAIL 行`）。
> - `3428` pin = `e01255fecc2bb3b5e823e826ad858e817b1dd27a`（`docs/evidence/3428/` provenance 众数 12/12 条，`dirty=false`；反推现值 == 基线，行为保持；为 `origin/develop` 祖先；subject `fix(issue-3428): signed agreement upload and review state machine`）。
> - 计数变化：scope 48 → **50** 个 runner（56 → **58** 行反推）；`PINNED` 49 → **51**；`PIN_TOTAL` / `BASELINE_MATCH` / `PIN_RESOLVABLE` / `PIN_ANCESTOR` 48 → **50**；`BASH_N_TOTAL` 52 → **54**；`ALLOWLISTED` 与 `# baseline_count` **仍为 208**（259 − 50 − 1 = 208）。
> - 未变：守卫判定规则（B1）、5 个自测夹具（B3）、`verify-3433.sh` 的两处 marker（B5）、既有 48 个 runner 的 pin 值（本轮复核 48/48 与基线相等）、6 条证据行的结构与负例设计（R1–R6）。
> - 漂移复发记录：R1/R2 仍按仓库快照计数（`PINNED=51` / `PIN_TOTAL=50` / `BASH_N_TOTAL=54`）；若 fix commit 之前又有新 runner 合入，按 DL-14 回 Architect 增补。本 Rev 不引入动态 scope（P6 要求变更文件逐一声明在 `### Files`，动态纳入无法与 P6 兼容，见 DL-15）。
>
> **Rev 4 变更摘要（相对 Rev 3，回应 #3434 comment #10 的 `PRECONDITION_FAIL`）**
> - Rev 3 的计划基线 `7b100347b` 之后又有 **1** 个未 pin 的 evidence runner 合入 `origin/develop`（`scripts/verify-3476.sh`，PR #3478），反推行清单 256 → **257** 个文件 / 281 → **282** 行；Rev 3 的固定计数（`PINNED=48` / `ALLOWLISTED=208` / `DERIVE_VIOLATIONS=0`）再次无法同时成立。
> - 本 Rev 继续采用 **Option B**：把这 1 个新 runner 纳入本单 pin 范围（形式 **A**：`scripts/verify-3476.sh:69` 为 `git log -1 --format=%H --grep="^fix(issue-$ISSUE)"`，`:71` 为 `export FIX_REF="${FIX_REF:-HEAD}"`），而不是把它塞进 allowlist。`ALLOWLISTED` 与 `# baseline_count` 仍为 208，不抬高 ratchet。
> - 本 runner pin = `15f0d486c16910cf326bcfa94146b435e87dd828`（`docs/evidence/3476/` provenance 众数 4/4 条，`dirty=false`；反推现值 == 基线，行为保持；为 `origin/develop` 祖先）。
> - 计数变化：scope 47 → **48** 个 runner（55 → **56** 行反推）；`PINNED` 48 → **49**；`PIN_TOTAL` / `BASELINE_MATCH` / `PIN_RESOLVABLE` / `PIN_ANCESTOR` 47 → **48**；`BASH_N_TOTAL` 51 → **52**；`ALLOWLISTED` 与 `# baseline_count` **仍为 208**（257 − 48 − 1 = 208）。
> - 未变：守卫判定规则（B1）、5 个自测夹具（B3）、`verify-3433.sh` 的两处 marker（B5）、既有 47 个 runner 的 pin 值（本轮复核 47/47 与基线相等）、6 条证据行的结构与负例设计（R1–R6）。
> - 漂移复发记录：R1/R2 仍按仓库快照计数（`PINNED=49` / `PIN_TOTAL=48` / `BASH_N_TOTAL=52`）；若 fix commit 之前又有新 runner 合入，按 DL-14 回 Architect 增补。本 Rev 不引入动态 scope（P6 要求变更文件逐一声明在 `### Files`，动态纳入无法与 P6 兼容，见 DL-15）。
>
> **Rev 3 变更摘要（相对 Rev 2，回应 #3434 comment #5 的 `PRECONDITION_FAIL`）**
> - Rev 2 的计划基线 `502a9fa5d` 之后又有 **4** 个未 pin 的 evidence runner 合入 `origin/develop`（`scripts/verify-3171.sh`、`scripts/verify-3243.sh`、`scripts/verify-3381.sh`、`scripts/verify-3414.sh`），反推行清单 252 → **256** 个文件 / 277 → **281** 行；Rev 2 的固定计数（`PINNED` 44 / `ALLOWLISTED` 208 / `DERIVE_VIOLATIONS` 0）再次无法同时成立。
> - 本 Rev 继续采用 **Option B**：把这 4 个新 runner 纳入本单 pin 范围（同形模板：`3171` / `3381` / `3414` 为 A；`3243` 为 A′ 的 `FIX_REF="${FIX_REF:-}"` 包裹形态，见 B4），而不是把它们塞进 allowlist。`ALLOWLISTED` 与 `# baseline_count` 仍为 208，不抬高 ratchet。
> - 计数变化：scope 43 → **47** 个 runner（51 → **55** 行反推）；`PINNED` 44 → **48**；`PIN_TOTAL` / `BASELINE_MATCH` / `PIN_RESOLVABLE` / `PIN_ANCESTOR` 43 → **47**；`BASH_N_TOTAL` 47 → **51**；`ALLOWLISTED` 与 `# baseline_count` **仍为 208**（256 − 47 − 1 = 208）。
> - 未变：守卫判定规则（B1）、5 个自测夹具（B3）、`verify-3433.sh` 的两处 marker（B5）、既有 43 个 runner 的 pin 值（本轮复核 43/43 与基线相等）、6 条证据行的结构与负例设计（R1–R6）。
> - 漂移复发记录：R1/R2 仍按仓库快照计数（`PINNED=48` / `PIN_TOTAL=47` / `BASH_N_TOTAL=51`）；若 fix commit 之前又有新 runner 合入，按 DL-14 回 Architect 增补。本 Rev 不引入动态 scope（P6 要求变更文件逐一声明在 `### Files`，动态纳入无法与 P6 兼容，见 DL-15）。

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,needMore,followup:acceptance,scripts,evidence" --files "scripts/check-evidence-pins.sh,scripts/evidence-pins-allowlist.txt,scripts/tests/test_check_evidence_pins.sh,scripts/verify-3434.sh,scripts/verify-3171.sh,scripts/verify-3243.sh,scripts/verify-3381.sh,scripts/verify-3414.sh,scripts/verify-3476.sh,scripts/verify-3234.sh,scripts/verify-3428.sh" --list`
>   → 返回 `light-heavy` / `verification-matrix` / `plan-completeness`（baseline 三件）+ `contract-check` / `external-api-check`（本单无 API/数据流改动，按内联最小步骤确认不适用）。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `needMore` / `followup:acceptance` / `scripts` / `evidence`：GitHub 流程标签，不在 `prompts/checks/index.tsv`，不映射检查模块；在此显式登记（DL-11），不静默忽略。
> - light 边界：本单分析只用 `gh issue view/list`、`git show/log/diff/rev-parse/grep`、`sed/awk/printf`、`select-checks.sh`、`plan-lint.sh`；**未**跑 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`、任一 `scripts/verify-*.sh`；**未**建 worktree；**未**改任何脚本或产品代码。所有证据由 `/work` 在 fix commit 之后生成。
> - 基线：`origin/develop` @ `a130a266d`（Rev 5 重测时点；`git fetch origin --prune` 后与本地 HEAD 一致；行号、计数与 pin 值以此为准）。

## 现状核对（只读，本轮实测）

本轮第一个结论是 **issue 正文的「41 个」是小口径**：它用的 `git grep -l 'git log -1 --format=%H --'` 只匹配 `-1` 在 `--format` **之前**的一种写法，漏掉了同一缺陷的其它等价写法。第二个结论（Rev 2 新增）是 **这份清单会随并发合入漂移**：Rev 1 发布后几小时内就有 2 个新 runner 合入；Rev 2 发布后又有 4 个（3171 / 3243 / 3381 / 3414）；Rev 3 发布后又有 1 个（3476）；Rev 4 发布后又有 2 个（3234 / 3428）。完整判定与实测如下。

| # | 事实 | 命令与输出 | 判定 |
|---|------|------------|------|
| 1 | 完整判定：`git log` + (`--grep=` 或 `--format=%H -- <pathspec>`) 且行内为「选一个提交」（`-1` / `--reverse` / `| head -1` / `| tail -1`） | `git grep -lE 'git log.*(--grep=\|--format=%H -- )' origin/develop -- 'scripts/verify-*.sh' \| wc -l` → **259**（Rev 1 时点 `69818dd92` 为 250，Rev 2 时点 `502a9fa5d` 为 252，Rev 3 时点 `7b100347b` 为 256，Rev 4 时点 `1de8a07ac` 为 257）；命中行 **284** 行（Rev 1 为 275，Rev 2 为 277，Rev 3 为 281，Rev 4 为 282），其中 `\| wc -l` 计数型 **0** 行（无假阳性） | 判定成立，口径收窄为「单提交历史反推」 |
| 2 | issue 正文的窄口径确实是子集 | 窄口径 `git grep -l 'git log -1 --format=%H --'` 只覆盖一种写法，**未**覆盖 `git log --format=%H --grep=... -1`（`3396` / `3419` / `3243` 即此类）、`--reverse \| head -1`、`\| tail -1` | 正文计数需按下表更正，验收面按「50 个 + 仓库级守卫」锁定 |
| 3 | 本单 scope = **50** 个 runner（259 − 208 存量 − `verify-3433.sh`），命中 **58** 行 | 逐文件统计（见 B4 表）：40 个 A 变体（`-1` 在 `--format` 之前）+ 3 个 A′ 变体（`-1` 在 `--format` 之后：3396/3419/3243）+ 3136/3149 各多 1 处路径兜底（B）+ 3139/3152 的 `FIRST_FIX`（C）+ 3136/3149 的 `FIX_BASE` 与 3160 的 `first_fix`（D）+ 4 个 `FIX_COMMIT` 路径反推（E）+ `verify-3390.sh` 的带引号 grep 变体（F）；行数 40 + 3 + 4（B/D 各 2）+ 2（C）+ 1（D 3160）+ 4（E）+ 2（F）= **56**；Rev 3 新增 `3171` / `3381` / `3414`（A）+ `3243`（A′）各 1 行，Rev 4 新增 `3476`（A）1 行，Rev 5 新增 `3234`（A′a）+ `3428`（A′c）各 1 行（合计 56 + 2 = 58 行） | scope 明确、可逐文件核对 |
| 4 | 每个 runner 的**校准基线**已有机器可读记录 | **50** 个 `docs/evidence/<N>/` 全部含 provenance 首行 `# build=… # commit=<40hex> # dirty=false`，且每个 issue 的取值**唯一**，如 `3160` → 12/12 条同为 `e9fa92f0…`、`3396` → 4/4 条 `0b788769…`、`3171` → 7/7 条 `1b830e34…`、`3243` → 8/8 条 `a3f34dea…`、`3381` → 6/6 条 `ff1d7404…`、`3414` → 8/8 条 `732e7fa8…`、`3476` → 4/4 条 `15f0d486…`、`3234` → 7/7 条 `108c3c17…`、`3428` → 12/12 条 `e01255fe…` | pin 的唯一权威 = 该 runner 自己证据产物的 provenance commit |
| 5 | **48 个** runner 当前反推值 == 校准基线（行为不变） | 例：`3136` 反推 `07001af8…` == 基线；`3230` 反推 `29c6db08…` == 基线；`3396` 反推 `0b788769…` == 基线；`3419` 反推 `2e388600…` == 基线；Rev 3 新增 4 个（3171/3243/3381/3414）、Rev 4 新增 1 个（3476）与 Rev 5 新增 2 个（3234/3428）反推值分别等于各自基线 | 改 pin 是**行为保持**的引用点替换（另 2 个 3361/3389 为修红，见 #6） |
| 6 | **2 个 runner 的反推值已漂移**（本单顺带修红） | `git log -1 --format=%H -- frontend-mobile/src/pages/Cart.jsx` → `85b29616…`（`fix(mobile): 购物车/我的滚动容器补显式可滚动契约 (#3373)`），而 `docs/evidence/3361/*` 基线是 `750123f8…`（`fix(cart): keep 3-digit rent days on one line in the stepper (#3361)`）；`git log -1 --format=%H -- frontend-mobile/src/routes/PathParamRedirect.jsx frontend-mobile/src/App-H5.jsx frontend-mobile/src/pages/StaffInstrumentDetail.jsx` → `0be2a33c…`（`fix(issue-3390)…`），而 `docs/evidence/3389/*` 基线是 `774e1945…`（`fix(issue-3389): restore H5 path-param entry for staff instrument detail`） | 与 #3433 同一缺陷：引用被后来的提交挪走 |
| 7 | 漂移已改变 3361 的「修前形态」切片 | `git diff --name-only 85b29616^ 85b29616 \| wc -l` → **7**；`git diff --name-only 750123f8^ 750123f8 \| wc -l` → **5**；smoke 目录下两个切片各命中 1 个**不同**文件（`cart-profile-scroll-3373.test.jsx` vs `cart-days-3digit-3361.test.jsx`） | 3361 的 r2/r4 diff 类算术已被换成别的 Issue 的改动 |
| 8 | 所有 **50** 个 pin 都是 `origin/develop` 的祖先，且能在历史中复现 | 50/50 `git merge-base --is-ancestor <pin> origin/develop` 成功；`git rev-parse --verify <pin>^{commit}` 成功 | pin 可用 |
| 9 | 剩余存量 = 259 − 50（本单）− 1（`verify-3433.sh` 用 marker 豁免）= **208** | 逐文件相减（脚本见 B2）；与 Rev 1 / Rev 2 / Rev 3 / Rev 4 同为 208 —— Rev 2 新增 2 个、Rev 3 新增 4 个、Rev 4 新增 1 个、Rev 5 新增 2 个 runner 全部进 pin 范围，不进 allowlist | 208 条进 ratchet allowlist，另立 #3436 分批收敛 |
| 10 | 既有 ratchet 先例 | `scripts/tests/verify-runners-allowlist.txt`（`# baseline_count: 252`，只减不增）+ `scripts/tests/test_verify_runners_use_lib.sh` | 本单守卫沿用同一形态，不发明新协议 |
| 11 | `verify-3433.sh` 的两处历史反推是**负例**与**守卫模式串**，不是缺陷 | `:253` `legacy_commit="$(git log -1 --format=%H -- "$CART_SRC" …)"`（r6 负例）、`:286` `print "FIX_COMMIT=\"$(git log -1 --format=%H -- \"$CART_SRC\")\" …"`（构造 legacy 副本） | 用显式 marker 豁免，不删逻辑 |
| 12 | 本单零产品改动面 | `git diff --stat origin/develop -- backend frontend-pc frontend-mobile docs/spec` 为空 | 无业务回归面、无 migration、无 API 契约 |
| 13 | 全量 gate 波次看板可用 | `gh issue view 2450` → `OPEN` / `type=batch` | `### Gate Scope` 可绑定 #2450 |
| 14 | **反推清单会随 `origin/develop` 并发合入漂移**（Rev 1 / Rev 2 / Rev 3 / Rev 4 四次返工的实际原因） | Rev 1→Rev 2：`comm -13` 新增 `scripts/verify-3396.sh`、`scripts/verify-3419.sh`（PR #3467 / #3466）；Rev 2→Rev 3：`comm -13` 新增 `scripts/verify-3171.sh`、`scripts/verify-3243.sh`、`scripts/verify-3381.sh`、`scripts/verify-3414.sh`（共 4 个，均 `git log` 单提交反推，正落在 detector 判定面内）；Rev 3→Rev 4：`comm -13` 新增 `scripts/verify-3476.sh`（1 个，PR #3478）；Rev 4→Rev 5：`comm -13` 新增 `scripts/verify-3234.sh`、`scripts/verify-3428.sh`（共 2 个，均 `git log` 单提交反推，正落在 detector 判定面内；PR #3480 / #3479） | Rev 2/Rev 3/Rev 4/Rev 5 收口方式见 DL-13；残余漂移的处理见 DL-14/DL-15 |

## 根因与修法（一句话）

50 个 evidence runner 都用「从 git 历史里挑一个提交」的方式**反推**自己的 fix commit（`git log --grep="^fix(issue-N)"`、`git log --format=%H -- <path>` + `-1|--reverse|head -1|tail -1`），再拿它的**第一父提交**做「修前形态」断言；只要对应源文件再被改动（#3361 → `85b29616`、#3389 → `0be2a33c` 已实测）或再出现一条同前缀的 `fix(issue-N)` 提交，这个引用就会被挪走，r2/r4 类断言在**未回归的产品上**恒红。修法 = **每个 runner 把自己的 fix commit 显式 pin 成不可变常量**（值取自该 runner 自己证据产物的 provenance），**新增仓库级静态守卫** `scripts/check-evidence-pins.sh`（含 ratchet allowlist 与可证伪自测），并把 208 个存量交 #3436 分批收敛。

## 变更点（逐文件，含验证方式）

**B1 新增 `scripts/check-evidence-pins.sh`（仓库级静态守卫）**

- 用法：`bash scripts/check-evidence-pins.sh [--root DIR] [--allowlist FILE] [--list] [--json]`；默认 `--root "$(git rev-parse --show-toplevel)"`、`--allowlist scripts/evidence-pins-allowlist.txt`。`--root` 只改扫描根（供自测造夹具），git 相关校验仍 `git -C "$ROOT"`。缺 `set -uo pipefail`、未知参数 → `exit 2`。
- **唯一判定（detector）**：遍历 `scripts/verify-*.sh`；一行为「历史反推行」当且仅当去掉行首空白后不以 `#` 开头、且同时匹配 `git log` 与 (`--grep=` 或 `--format=%H -- `)。
- **豁免 marker**：该行自身或**紧邻上一行**含 `# hist-derive:allow reason=<slug>` → 该行豁免（`verify-3433.sh` 的两处用 `reason=negative-proof` / `reason=guard-pattern`）。
- 规则与计数：
  1. 文件含 `FIX_COMMIT_PIN="<40hex>"` → **pinned**：非豁免反推行必须为 0（否则 `VIOLATION:PIN_WITH_DERIVE <file>:<line>`）；pin 必须 40-hex 且 `git rev-parse --verify` 成功（`PIN_UNRESOLVED`）；必须是 `HEAD` 祖先（`PIN_NOT_ANCESTOR`）；若 `docs/evidence/<N>/`（`N` 取自文件名 `verify-<N>…`）存在 provenance 行 `^# build=…# commit=([0-9a-f]{40})`，则**众数**必须等于 pin（`BASELINE_MISMATCH <file> pin=<> baseline=<>`；众数并列 → `BASELINE_AMBIGUOUS`）。
  2. 文件**未** pinned 且有非豁免反推行 → 必须出现在 allowlist（否则 `VIOLATION:UNPINNED_DERIVE <file>`）。
  3. allowlist 中列出但该文件已无非豁免反推行 → `VIOLATION:ALLOWLIST_STALE <file>`（强制「pin 后必须删行」，防止清单只增不减）。
  4. allowlist 行数 > `# baseline_count: <n>` → `VIOLATION:ALLOWLIST_GROWTH`。
- 输出（`--json` 之外，纯 `NAME=VALUE` 行，供 `verify_lib_emit` 搬运）：`PINNED=`、`ALLOWLISTED=`、`ALLOWLIST_BASELINE=`、`DERIVE_VIOLATIONS=`、`ALLOWLIST_STALE=`、`ALLOWLIST_GROWTH=`、`BASELINE_MISMATCH=`、`PIN_UNRESOLVED=`、`RESULT: PASS|FAIL`；退出码 0 通过 / 1 判红 / 2 用法与基础设施错误。`--list` 打印全部「文件:行:原文」，便于审阅。
- 边界：只判「引用来源」，不判 runner 的业务 token 与期望值；不读 `~/.config/opencode`；不写任何文件。

**B2 新增 `scripts/evidence-pins-allowlist.txt`（ratchet 存量清单，208 条）**

- 头注（逐行，不计入 allowlist 条目）：

```text
# Frozen inventory of evidence runners that still derive their fix reference
# from git history (#3434). The list may only SHRINK: never add a runner here;
# new runners must pin FIX_COMMIT_PIN="<40-hex>" from their own
# docs/evidence/<N>/ provenance (see scripts/check-evidence-pins.sh).
# Drain target: #3436 (batched, <= 15 runners per Issue).
# baseline_count: 208
```

- 正文 = 208 个路径，按 `LC_ALL=C sort` 升序，一行一个，无重复；由 `bash scripts/check-evidence-pins.sh --list` 在 fix commit 之前生成后剔除 **50** 个本单 scope 与 `scripts/verify-3433.sh`（后者用 marker 豁免）；头注写在正文之前：

```bash
# 生成清单（259 − 50 − 1 = 208）；`--list` 首列是 "file:line:text"，取 file 去重
{
  cat <<'EOF'
# Frozen inventory of evidence runners that still derive their fix reference
# from git history (#3434). The list may only SHRINK: never add a runner here;
# new runners must pin FIX_COMMIT_PIN="<40-hex>" from their own
# docs/evidence/<N>/ provenance (see scripts/check-evidence-pins.sh).
# Drain target: #3436 (batched, <= 15 runners per Issue).
# baseline_count: 208
EOF
  bash scripts/check-evidence-pins.sh --list \
    | sed -E 's/^([^:]+):[0-9]+:.*$/\1/' | sort -u \
    | grep -vE '^scripts/verify-(3136|3139|3149|3152|3156|3160|3162|3168|3170|3171|3176|3177|3178|3179|3180|3183|3193|3198|3207|3214|3219|3227|3230|3234|3243|3258|3261|3270|3275|3291|3318|3328|3343|3361|3369|3371|3377|3381|3389|3390|3391|3392|3394|3396|3399|3405|3414|3419|3428|3476)\.sh$' \
    | grep -vE '^scripts/verify-3433\.sh$'
} > scripts/evidence-pins-allowlist.txt
grep -cvE '^[[:space:]]*(#|$)' scripts/evidence-pins-allowlist.txt   # 必须为 208（头注 5 行不计）
```

- 验证：R1 的 `ALLOWLISTED=208` / `ALLOWLIST_STALE=0` / `ALLOWLIST_GROWTH=0`；自测中的 `FIXTURE_STALE_RED=1` 证明「列了却已不反推」会判红。

**B3 新增 `scripts/tests/test_check_evidence_pins.sh`（守卫自测，负例可证伪）**

- 位置与形态照 `scripts/tests/test_verify_runners_use_lib.sh`：`set -uo pipefail`、`ROOT="$(git rev-parse --show-toplevel)"`、`. "$ROOT/scripts/verify-lib.sh"`、`verify_lib_provenance 3434`、`FAIL` 累加、末行 `RESULT: PASS|FAIL`。
- 夹具全部落在 `tmp/selftest-3434-pins/`（`trap` 清理），5 个 fixture 各对应一条判定：
  1. `F1` 反推未 pin、且不在 allowlist → 期望 exit 1 且有 `VIOLATION:UNPINNED_DERIVE` ⇒ token `FIXTURE_UNPINNED_RED=1`；
  2. `F2` 反推行带 `# hist-derive:allow reason=fixture` → 期望 exit 0 ⇒ `FIXTURE_MARKER_EXEMPT=1`；
  3. `F3` 同时有 `FIX_COMMIT_PIN` 与反推行 → 期望 exit 1 且有 `VIOLATION:PIN_WITH_DERIVE` ⇒ `FIXTURE_PIN_AND_DERIVE_RED=1`；
  4. `F4` allowlist 列了已不反推的 runner → 期望 exit 1 且有 `VIOLATION:ALLOWLIST_STALE` ⇒ `FIXTURE_STALE_RED=1`；
  5. `F5` pin 与夹具 `docs/evidence/9904/*` 的 provenance commit 不一致 → 期望 exit 1 且有 `BASELINE_MISMATCH` ⇒ `FIXTURE_BASELINE_RED=1`。
- 打印 `SELFTEST_EXIT=<0|1>` 与上述 5 个 token；任一 fixture 未按期望判红/判绿 → `FAIL:...` 且末行 `RESULT: FAIL`。
- 验证：R4 的 6 个 token（含 `SELFTEST_EXIT=0`）。

**B4 50 个 runner：把 fix commit 从「历史反推」改成「显式 pin」（行为保持；2 个顺带修红）**

pin 值唯一权威 = 该 runner **自己** `docs/evidence/<N>/` 的 provenance `# commit=`（现状核对 #4）。下表逐行给出 pin；`A` / `A′` / `B` / `C` / `D` / `E` / `F` 是替换模板编号。

| issue | runner | 家族 | `FIX_COMMIT_PIN`（= 证据基线） |
|---|---|---|---|
| 3136 | `scripts/verify-3136.sh` | A+B+D（`FIX_BASE`） | `07001af86ce455ede4268458849e2c441d212c15` |
| 3139 | `scripts/verify-3139.sh` | A+C（`FIRST_FIX`） | `d05586b68dca9a22588ff22c8c8313796d45be8c` |
| 3149 | `scripts/verify-3149.sh` | A+B+D | `6d12639bc85d46d10710a24880fb5ea6d47c72d5` |
| 3152 | `scripts/verify-3152.sh` | A+C | `d82cb5d38520bd8bbfef372169f4366649ad2088` |
| 3156 | `scripts/verify-3156.sh` | A | `8f679f4f7895d81f2ddcf8f59a8debd309a68aa0` |
| 3160 | `scripts/verify-3160.sh` | A+D（`first_fix`：r9 修前基线） | `e9fa92f090f9ed791a29894bd232b484ddcc2593` |
| 3162 | `scripts/verify-3162.sh` | A | `cbaee4de7be4e1975a0c3a3ee45565e7be5438c8` |
| 3168 | `scripts/verify-3168.sh` | A | `a84858945c525e6a6a79857f0f96530e141cbc42` |
| 3170 | `scripts/verify-3170.sh` | A | `46fb748a77243ed73adaec51c034391c0dc14027` |
| 3171 | `scripts/verify-3171.sh` | A（Rev 3 新增） | `1b830e344683b9c3eb26c94ea093c7ef765c0e09` |
| 3176 | `scripts/verify-3176.sh` | A | `00293d15a01d2d1f488015bd052457f89290e3a8` |
| 3177 | `scripts/verify-3177.sh` | A | `79da6508a919adb9a79e3e6aca884e5228bce0e5` |
| 3178 | `scripts/verify-3178.sh` | A | `c667a2f876a2ce0f445e1063437fb8bf1b69f592` |
| 3179 | `scripts/verify-3179.sh` | A | `d19c1d6d8ecfdb42470166282a32996e74ed8f25` |
| 3180 | `scripts/verify-3180.sh` | A | `c2f09f6e1371bc6f56250b7e2de0ddd87ca889c0` |
| 3183 | `scripts/verify-3183.sh` | A | `1d0937990887cd005b8b3446f90800e098402c87` |
| 3193 | `scripts/verify-3193.sh` | A | `20fe5bb89f9998bb932bcb8bd374a52eed34833a` |
| 3198 | `scripts/verify-3198.sh` | A | `7d86feec4f21f2d4a5ebc78dfd44b1785ba93fdc` |
| 3207 | `scripts/verify-3207.sh` | A | `8b481bb24c727d00af20986034236e8df8c784f0` |
| 3214 | `scripts/verify-3214.sh` | A | `c87f0440606aec04297209a106bb93e7a6f5cf22` |
| 3219 | `scripts/verify-3219.sh` | A | `bc9ef530428a9aef5fc02e1270d773a584501f03` |
| 3227 | `scripts/verify-3227.sh` | A | `2b4b05ef9b8224a96ee6c7595941302fd86b4996` |
| 3230 | `scripts/verify-3230.sh` | E（`FIX_COMMIT` 路径反推） | `29c6db0842918ee0f076610724956c31ea1d4b3d` |
| 3234 | `scripts/verify-3234.sh` | **A′a（Rev 5 新增）** | `108c3c177e68f0896ea3d936913935db2185fa2e` |
| 3243 | `scripts/verify-3243.sh` | **A′（Rev 3 新增，`FIX_REF="${FIX_REF:-}"` 包裹形态）** | `a3f34deaacf4ef75599ad9638a3e52e133df8d3c` |
| 3258 | `scripts/verify-3258.sh` | A | `d79d39ba93f4a1101ea06ccc018f6a0f1c624321` |
| 3261 | `scripts/verify-3261.sh` | A | `192f57204361a32b7c1684f2076fa9cec41b4774` |
| 3270 | `scripts/verify-3270.sh` | A | `bd6e66c9713a0f8bff7c17fbf0847d04cdbf4bc3` |
| 3275 | `scripts/verify-3275.sh` | A | `e2511881af7b6473381dd7c42692ad2b29d09cc2` |
| 3291 | `scripts/verify-3291.sh` | A | `8c6f8e81db8eea15993580bd349c87e25cceb000` |
| 3318 | `scripts/verify-3318.sh` | A | `576e320e2fac02c9ca0974afc779f1da4d412e25` |
| 3328 | `scripts/verify-3328.sh` | A | `01ef1f5a79d8810811897a167cd95ae274609736` |
| 3343 | `scripts/verify-3343.sh` | A | `5fb115e8102b449006412157c269479ec5a89062` |
| 3361 | `scripts/verify-3361.sh` | E（**已漂移**：现取 `85b29616`） | `750123f83d87ec7185dc1447d2ca1612a645655e` |
| 3369 | `scripts/verify-3369.sh` | A | `fd442c42aa0e379b9e33fcde08bdfbd539faf077` |
| 3371 | `scripts/verify-3371.sh` | A | `1485b1c5e7c28946f43226c0f6db5d3ab23afd01` |
| 3377 | `scripts/verify-3377.sh` | E | `0815726a8a4d3b8f992177362abc2207726f9525` |
| 3381 | `scripts/verify-3381.sh` | A（Rev 3 新增） | `ff1d7404dcaed4fdd52bfbc856862003212737f3` |
| 3389 | `scripts/verify-3389.sh` | E（**已漂移**：现取 `0be2a33c`） | `774e19453bb9a2e3f577551afb82332d030bba67` |
| 3390 | `scripts/verify-3390.sh` | F（带引号 grep + 路径兜底） | `0be2a33c36e7e4dc700ceb675e65c76968608666` |
| 3391 | `scripts/verify-3391.sh` | A | `f1ede618fce5d34d8259db42b6b7f6602179579b` |
| 3392 | `scripts/verify-3392.sh` | A | `9bea07233610aa00f36e1ff023c81e7c0b38bc88` |
| 3394 | `scripts/verify-3394.sh` | A | `bf590d23648dfd3c945404a4bf9acaed5de775cb` |
| 3396 | `scripts/verify-3396.sh` | **A′（Rev 2 新增）** | `0b7887697a9fe77b9624f5d89fa07771e422d04d` |
| 3399 | `scripts/verify-3399.sh` | A | `1918e9f5999736f7ec250b39a8a41d336b853d2a` |
| 3405 | `scripts/verify-3405.sh` | A | `dcff2372aae83099d6a6f59f7f3a53f11b511ef6` |
| 3414 | `scripts/verify-3414.sh` | A（Rev 3 新增） | `732e7fa86e47c97f3544de8fed998b0e07f6c433` |
| 3419 | `scripts/verify-3419.sh` | **A′（Rev 2 新增）** | `2e3886009d1f99bd0cfd24aa84706abde5807fd4` |
| 3428 | `scripts/verify-3428.sh` | **A′c（Rev 5 新增）** | `e01255fecc2bb3b5e823e826ad858e817b1dd27a` |
| 3476 | `scripts/verify-3476.sh` | A（Rev 4 新增） | `15f0d486c16910cf326bcfa94146b435e87dd828` |

（表内 50 行，按 issue 编号升序排列；Rev 3 新增 `3171`、`3243`、`3381`、`3414`；Rev 4 新增 `3476`；Rev 5 新增 `3234`、`3428`。）

first-fix 侧（同一缺陷，5 个文件另有一处反推；值 = `git log --format=%H --grep="^fix(issue-N)" | tail -1` 的不可变结果）：

| issue | 变量 | `FIX_FIRST_PIN` |
|---|---|---|
| 3136 | `FIX_BASE`（3136 的 2 条 `fix(issue-3136)` 里更早的一条） | `8f9bbc1743f9b50ee39d67c80eab8edd30fcf493` |
| 3139 | `FIRST_FIX` | `d05586b68dca9a22588ff22c8c8313796d45be8c`（唯一一条，与 pin 同值） |
| 3149 | `FIX_BASE` | `6d12639bc85d46d10710a24880fb5ea6d47c72d5`（同上） |
| 3152 | `FIRST_FIX` | `d82cb5d38520bd8bbfef372169f4366649ad2088`（同上） |
| 3160 | `first_fix`（r9 修前基线） | `67cbebadf749514f66dabbcfe7abb11d847a524d` |

替换模板（逐字，`<PIN>` 取自上表；`<PIN_FIRST>` 取自上上表）。**/work 必须先 `grep -n` 逐文件确认原文与模板一致再改，不得用批量 `sed` 跨变体套用**（A 与 A′ 的参数顺序不同，混淆会改坏语义）：

- **A**（40 个文件；`-1` 在 `--format` 之前；Rev 3 新增 `3171` / `3381` / `3414`、Rev 4 新增 `3476` 属此形，其中 `verify-3171.sh:85` 在 `fi` 与 `export` 之间多一行旧注释 `# fix commit 不存在的分支上（只剩 feat）时回落到 HEAD，保持 runner 可用。`，该行与旧块一并删除）：删除

  ```bash
  if [ -z "${FIX_REF:-}" ]; then
    FIX_REF="$(git log -1 --format=%H --grep="^fix(issue-$ISSUE)" 2>/dev/null || true)"
  fi
  export FIX_REF="${FIX_REF:-HEAD}"
  ```

  改为

  ```bash
  # #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
  FIX_COMMIT_PIN="<PIN>"
  export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  ```

- **A′a**（`verify-3396.sh:67-70`、`verify-3419.sh:68-71`、`verify-3234.sh:71-73`（Rev 5 新增，`:70` `HEAD_SHA="$(git rev-parse HEAD)"` 与 `:74` `FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"` 保留不变）；`-1` 在 `--format` 之后，且**没有** `export FIX_REF` 行）：删除

  ```bash
  if [ -z "${FIX_REF:-}" ]; then
    FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
  fi
  ```

  改为

  ```bash
  # #3434: fix commit is an immutable pin；禁止由历史反推。
  FIX_COMMIT_PIN="<PIN>"
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  ```

  紧随其后的 `FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"`、祖先校验与 `prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }` **一字不改**。

- **A′b**（`verify-3243.sh:70-74`；同样 `-1` 在 `--format` 之后，但原文以 `FIX_REF="${FIX_REF:-}"` 包裹且头部无 `export`、无 `HEAD_SHA`）：删除

  ```bash
  FIX_REF="${FIX_REF:-}"
  if [ -z "$FIX_REF" ]; then
    FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
  fi
  [ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
  ```

  改为

  ```bash
  # #3434: fix commit is an immutable pin；禁止由历史反推。
  FIX_COMMIT_PIN="<PIN>"
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  ```

  紧随其后的 `COMMIT="$(git rev-parse "$FIX_REF")"` 与所有后续逻辑**一字不改**（`COMMIT="$FIX_REF"` 由 pin 解析）。

- **A′c**（`verify-3428.sh:61-65`，Rev 5 新增；同样 `-1` 在 `--format` 之后，`if` 块后还有 `FIX_REF="${FIX_REF:-HEAD}"` 与 `export FIX_REF` 两行）：删除

  ```bash
  if [ -z "${FIX_REF:-}" ]; then
    FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
  fi
  FIX_REF="${FIX_REF:-HEAD}"
  export FIX_REF
  ```

  改为

  ```bash
  # #3434: fix commit is an immutable pin；禁止由历史反推。
  FIX_COMMIT_PIN="<PIN>"
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
  export FIX_REF
  ```

  保留 `export FIX_REF`，不得残留 `${FIX_REF:-HEAD}` 回落；紧随其后的 `HEAVY_RUN=...` 与所有后续逻辑**一字不改**。

- **B**（3136 / 3149：A 之后还有 `git log -1 --format=%H -- backend/handlers/merchant_member.go` 兜底）：两段一起删，收敛为 A 的 3 行。
- **C**（3139 / 3152：`FIRST_FIX` + `BASE_REF`）：`FIRST_FIX="$(git log … | tail -n 1)"` 改为 `FIX_FIRST_PIN="<PIN_FIRST>"` + `FIRST_FIX="${FIRST_FIX:-$FIX_FIRST_PIN}"`；其后的 `git rev-parse --verify "${FIRST_FIX}^"` / `BASE_REF` 分支与 `export BASE_REF` **一字不改**。
- **D**（3136 / 3149 的 `FIX_BASE`、3160 的 `first_fix`）：同 C 的写法，变量名保持 `FIX_BASE` / `first_fix`，只把「反推」换成「读 pin」；3160 的 `fix_sha="$(git rev-parse "${first_fix:-$FIX_REF}")"` 不改。
- **E**（3230 / 3361 / 3377 / 3389）：删除 `FIX_COMMIT="$(git log -1 --format=%H -- …)" || exit 2` 与其后一行 `[ -n "$FIX_COMMIT" ] || { … }`，改为

  ```bash
  # #3434: fix commit is an immutable pin；禁止由历史反推。
  FIX_COMMIT_PIN="<PIN>"
  FIX_COMMIT="$FIX_COMMIT_PIN"
  git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
    || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
  ```

- **F**（`verify-3390.sh`）：把 `if [ -z "${FIX_REF:-}" ]` 块（带引号 grep + 路径兜底 + 两行 `[ -n "$FIX_REF" ]` 报错）替换为 `FIX_COMMIT_PIN="<PIN>"` + `export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"` + 一条 `git rev-parse --verify "${FIX_REF}^{commit}" … || exit 2`。
- 所有 **50** 个文件：业务 token、`want` 期望值、`heavy()` 形态、锁目录实参、调用点**一字不改**；仅替换引用来源（DL-2/DL-4）。

生成与核对命令（`/work` 执行，结果落 R1/R2 证据）：

```bash
# pin 与基线的一致性（50/50）
for n in 3136 3139 3149 3152 3156 3160 3162 3168 3170 3171 3176 3177 3178 3179 3180 3183 \
         3193 3198 3207 3214 3219 3227 3230 3234 3243 3258 3261 3270 3275 3291 3318 3328 \
         3343 3361 3369 3371 3377 3381 3389 3390 3391 3392 3394 3396 3399 3405 3414 3419 \
         3428 3476; do
  pin=$(grep -oE 'FIX_COMMIT_PIN="[0-9a-f]{40}"' "scripts/verify-$n.sh" | head -1 | sed -E 's/.*="([0-9a-f]{40})"/\1/')
  base=$(grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "docs/evidence/$n" | sed 's/.*commit=//' | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')
  [ "$pin" = "$base" ] && echo "MATCH:$n" || echo "MISMATCH:$n pin=$pin base=$base"
done
```

- 验证：R2（`PIN_TOTAL=50` / `BASELINE_MATCH=50` / `PIN_RESOLVABLE=50` / `PIN_ANCESTOR=50`）、R1（`PINNED=51` / `DERIVE_VIOLATIONS=0`）、R3（2 个漂移 runner 的红绿算术）、R5（54 个脚本 `bash -n`）。

**B5 `scripts/verify-3433.sh`：两处历史反推加显式 marker（不改逻辑）**

- `:253` 行尾加 ` # hist-derive:allow reason=negative-proof`（r6 的红样切片必须由历史反推构造，否则负例不成立）。
- `:286` 的 awk `print` 行前一行加 `  # hist-derive:allow reason=guard-pattern`（该字符串是「把 pin 改回反推写法」的夹具，本身不是缺陷）。
- 其余内容（r1..r6 断言、`PIN_SHA`、token）**一字不改**：3433 的合同与证据产物不重写（DL-8）。

**B6 新增 `scripts/verify-3434.sh`（本单 evidence runner，6 个 mode，全静态）**

- 头部：`set -uo pipefail`；`MODE` 只接受 `r1..r6`；`REPO="$(git rev-parse --show-toplevel)"`；`. "$REPO/scripts/verify-lib.sh"`；`PLAN="$REPO/docs/evidence/3434/plan.md"`；`FAILED=0` + `want` / `emit`（照抄 `verify-3359.sh:56-71` 的语义）；`WORK` 用 `mktemp -d` + `trap` 清理。
- `r1`：跑 `bash scripts/check-evidence-pins.sh`，搬运 `PINNED` / `ALLOWLISTED` / `DERIVE_VIOLATIONS` / `ALLOWLIST_STALE` / `ALLOWLIST_GROWTH`，并断言 `RESULT: PASS`；另跑 `--list` 打印命中数（信息行，不参与 token）。
- `r2`：对 **50** 个 runner 逐个算「pin vs `docs/evidence/<N>` 众数基线」→ `PIN_TOTAL` / `BASELINE_MATCH` / `PIN_RESOLVABLE` / `PIN_ANCESTOR`（祖先 = `git merge-base --is-ancestor <pin> HEAD`）。runner 名单以本计划 B4 表为准（50 个，硬编码在脚本里的 `for n in ...` 列表）。
- `r3`：漂移红绿算术（**全部用不可变常量**，不再有反推）：`LEGACY_3361=85b29616bc48bcb139cfea9e4131675131546368`、`PIN_3361=750123f8…`、`LEGACY_3389=0be2a33c36e7e4dc700ceb675e65c76968608666`、`PIN_3389=774e1945…`；断言 pin 的 subject 指向本 issue、legacy 的 subject 指向**别的** issue（`PIN_SUBJECT_ISSUE=2` / `LEGACY_SUBJECT_ISSUE=0` / `DRIFT_FOUND=2`），以及 `PINNED_SLICE_FILES_3361=5` / `LEGACY_SLICE_FILES_3361=7`。
- `r4`：跑 `bash scripts/tests/test_check_evidence_pins.sh`，搬运 `SELFTEST_EXIT` 与 5 个 `FIXTURE_*` token。
- `r5`：对本单改动的 **54** 个 shell 文件（50 runner + `verify-3433.sh` + `check-evidence-pins.sh` + `test_check_evidence_pins.sh` + `verify-3434.sh`）逐个 `bash -n` → `BASH_N_TOTAL=54` / `BASH_N_FAIL=0`。
- `r6`：`git diff --name-only origin/develop -- backend frontend-pc frontend-mobile docs/spec | wc -l` → `PRODUCT_DIFF_FILES=0`。
- 收尾：`verify_lib_finish 3434 --plan "$PLAN"`；断言失败但合同仍绿时必须改判 `RESULT: FAIL`（同 `verify-3433.sh` 的 `finish()`）。

**B7 证据产物**：`docs/evidence/3434/{plan.md,R1-guard-scan.txt,R2-pin-baseline.txt,R3-drift-red-green.txt,R4-guard-selftest.txt,R5-bash-n.txt,R6-no-product-diff.txt,evidence.json,pre-ready-3434.json,work-summary.md,changed-files.txt}`（`/work` 在 fix commit 之后生成并提交；`tmp/` 不作证据）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 仓库级守卫：51 个 pinned runner 内零历史反推、208 条存量冻结、清单无 stale/增长 | `scripts/check-evidence-pins.sh`、`scripts/evidence-pins-allowlist.txt` | `bash scripts/verify-3434.sh r1` | 干净 worktree，fix commit 之后 | 宿主 shell（无 UI） | `PINNED=51`、`ALLOWLISTED=208`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`RESULT: PASS` | `docs/evidence/3434/R1-guard-scan.txt` |
| R2 50 个 pin 与各自证据基线逐一相等，且可解析、是 HEAD 祖先 | 50 个 runner（pin 表见 B4） | `bash scripts/verify-3434.sh r2` | 同上 | 宿主 shell（无 UI） | `PIN_TOTAL=50`、`BASELINE_MATCH=50`、`PIN_RESOLVABLE=50`、`PIN_ANCESTOR=50` | `docs/evidence/3434/R2-pin-baseline.txt` |
| R3 漂移红绿算术：#3361 / #3389 的旧反推值指向别 Issue，pin 指向本 Issue；3361 修前切片文件数 7→5 | `scripts/verify-3434.sh` | `bash scripts/verify-3434.sh r3` | 同上（只用不可变常量，无网络/无重命令） | 宿主 shell（无 UI） | `DRIFT_FOUND=2`、`PIN_SUBJECT_ISSUE=2`、`LEGACY_SUBJECT_ISSUE=0`、`PINNED_SLICE_FILES_3361=5`、`LEGACY_SLICE_FILES_3361=7` | `docs/evidence/3434/R3-drift-red-green.txt` |
| R4 守卫可证伪：未 pin 反推 / marker 豁免 / pin+反推共存 / 清单 stale / 基线不符 五种夹具各自判红或判绿 | `scripts/tests/test_check_evidence_pins.sh` | `bash scripts/verify-3434.sh r4` | 同上 | 宿主 shell（无 UI） | `SELFTEST_EXIT=0`、`FIXTURE_UNPINNED_RED=1`、`FIXTURE_MARKER_EXEMPT=1`、`FIXTURE_PIN_AND_DERIVE_RED=1`、`FIXTURE_STALE_RED=1`、`FIXTURE_BASELINE_RED=1` | `docs/evidence/3434/R4-guard-selftest.txt` |
| R5 改动面语法自检：54 个 shell 脚本 `bash -n` 全通过 | 50 runner + `verify-3433.sh` + 守卫 + 自测 + `verify-3434.sh` | `bash scripts/verify-3434.sh r5` | 同上 | 宿主 shell（无 UI） | `BASH_N_TOTAL=54`、`BASH_N_FAIL=0` | `docs/evidence/3434/R5-bash-n.txt` |
| R6 零产品改动：本单不碰 `backend` / `frontend-pc` / `frontend-mobile` / `docs/spec` | 仓库工作树 | `bash scripts/verify-3434.sh r6` | 同上 | 宿主 shell（无 UI） | `PRODUCT_DIFF_FILES=0` | `docs/evidence/3434/R6-no-product-diff.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 真实仓库 50 个已 pin runner + `verify-3359.sh`（既有 pin）+ 208 条 allowlist | `bash scripts/verify-3434.sh r1` | `docs/evidence/3434/R1-guard-scan.txt` | `PINNED=51`；`ALLOWLISTED=208`；`DERIVE_VIOLATIONS=0`；`ALLOWLIST_STALE=0`；`ALLOWLIST_GROWTH=0`；末行 `RESULT: PASS` | 把任一 runner 的 pin 改回 `git log` 反推 → `DERIVE_VIOLATIONS` > 0；把 208 清单里已 pin 的文件仍留在清单 → `ALLOWLIST_STALE` > 0；往 allowlist 追加一行 → `ALLOWLIST_GROWTH` 大于 0 |
| R2 | 50 个 `docs/evidence/<N>/` 的 provenance 众数 + 50 个 runner 的 `FIX_COMMIT_PIN` | `bash scripts/verify-3434.sh r2` | `docs/evidence/3434/R2-pin-baseline.txt` | `PIN_TOTAL=50`；`BASELINE_MATCH=50`；`PIN_RESOLVABLE=50`；`PIN_ANCESTOR=50` | 把某个 pin 改成另一个 40-hex（如改成基线以外的提交）→ `BASELINE_MATCH` < 50；把 pin 改成不存在的 sha → `PIN_RESOLVABLE` < 50；把 pin 改成非祖先提交 → `PIN_ANCESTOR` < 50 |
| R3 | 常量：`LEGACY_3361=85b29616…`、`PIN_3361=750123f8…`、`LEGACY_3389=0be2a33c…`、`PIN_3389=774e1945…` | `bash scripts/verify-3434.sh r3` | `docs/evidence/3434/R3-drift-red-green.txt` | `DRIFT_FOUND=2`；`PIN_SUBJECT_ISSUE=2`；`LEGACY_SUBJECT_ISSUE=0`；`PINNED_SLICE_FILES_3361=5`；`LEGACY_SLICE_FILES_3361=7` | 把 `PIN_3361` 设成 `LEGACY_3361` → `PIN_SUBJECT_ISSUE` 变 1、`DRIFT_FOUND` 变 1；把 `PIN_3389` 设成 `LEGACY_3389` → 同上；断言改成只比 sha 非空 → `LEGACY_SUBJECT_ISSUE` 变 2 |
| R4 | `tmp/selftest-3434-pins/` 下 5 个夹具仓库树（F1..F5） | `bash scripts/verify-3434.sh r4` | `docs/evidence/3434/R4-guard-selftest.txt` | `SELFTEST_EXIT=0`；`FIXTURE_UNPINNED_RED=1`；`FIXTURE_MARKER_EXEMPT=1`；`FIXTURE_PIN_AND_DERIVE_RED=1`；`FIXTURE_STALE_RED=1`；`FIXTURE_BASELINE_RED=1` | 守卫退化为恒绿（不判 `UNPINNED_DERIVE`）→ `FIXTURE_UNPINNED_RED` 不为 1；marker 被忽略 → `FIXTURE_MARKER_EXEMPT` 不为 1；不判 stale → `FIXTURE_STALE_RED` 不为 1；不比对基线 → `FIXTURE_BASELINE_RED` 不为 1 |
| R5 | 54 个本单改动的 shell 文件 | `bash scripts/verify-3434.sh r5` | `docs/evidence/3434/R5-bash-n.txt` | `BASH_N_TOTAL=54`；`BASH_N_FAIL=0` | 任一 runner 替换后语法残缺（如漏 `;;`/漏 `fi`）→ `BASH_N_FAIL` > 0；漏跑某个改动文件 → `BASH_N_TOTAL` < 54 |
| R6 | 当前工作树 + `origin/develop` | `bash scripts/verify-3434.sh r6` | `docs/evidence/3434/R6-no-product-diff.txt` | `PRODUCT_DIFF_FILES=0` | 在 `backend/` 或 `frontend-mobile/` 里留下任何改动 → `PRODUCT_DIFF_FILES` > 0 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3434` 打印）；`dirty=true` 即证据无效，必须在 fix commit 之后、干净树上重跑。
- **对账**：token 唯一来源是本计划 `### Evidence Contract`；`verify_lib_finish 3434` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：守卫整体形状只由 R1 承担；50 个 pin 的一致性只由 R2 承担；漂移算术只由 R3 承担；守卫可证伪只由 R4 承担；语法只由 R5 承担；零产品改动只由 R6 承担（不复用同一份证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3434.sh r1 > docs/evidence/3434/R1-guard-scan.txt` | `docs/evidence/3434/R1-guard-scan.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PINNED=51`、`ALLOWLISTED=208`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0` | 5 个 token 全为期望值 | 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` > 0；清单留 stale 条目 → `ALLOWLIST_STALE` > 0；往 allowlist 追加 → `ALLOWLIST_GROWTH` 大于 0 | dev |
| R2 | `bash scripts/verify-3434.sh r2 > docs/evidence/3434/R2-pin-baseline.txt` | `docs/evidence/3434/R2-pin-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PIN_TOTAL=50`、`BASELINE_MATCH=50`、`PIN_RESOLVABLE=50`、`PIN_ANCESTOR=50` | 4 个 token 全为期望值 | pin 与 `docs/evidence/<N>` 众数基线不符 → `BASELINE_MATCH` < 50；pin 不可解析 → `PIN_RESOLVABLE` < 50；pin 非 HEAD 祖先 → `PIN_ANCESTOR` < 50 | dev |
| R3 | `bash scripts/verify-3434.sh r3 > docs/evidence/3434/R3-drift-red-green.txt` | `docs/evidence/3434/R3-drift-red-green.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `DRIFT_FOUND=2`、`PIN_SUBJECT_ISSUE=2`、`LEGACY_SUBJECT_ISSUE=0`、`PINNED_SLICE_FILES_3361=5`、`LEGACY_SLICE_FILES_3361=7` | 5 个 token 全为期望值 | pin 取回漂移值 → `DRIFT_FOUND` < 2 且 `PIN_SUBJECT_ISSUE` < 2；断言退化为「sha 非空即通过」→ `LEGACY_SUBJECT_ISSUE` > 0；切片比较改成同一提交 → `PINNED_SLICE_FILES_3361` 变 7 | dev |
| R4 | `bash scripts/verify-3434.sh r4 > docs/evidence/3434/R4-guard-selftest.txt` | `docs/evidence/3434/R4-guard-selftest.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SELFTEST_EXIT=0`、`FIXTURE_UNPINNED_RED=1`、`FIXTURE_MARKER_EXEMPT=1`、`FIXTURE_PIN_AND_DERIVE_RED=1`、`FIXTURE_STALE_RED=1`、`FIXTURE_BASELINE_RED=1` | 6 个 token 全为期望值 | 守卫不判未 pin 反推 → `FIXTURE_UNPINNED_RED` 不为 1；marker 失效 → `FIXTURE_MARKER_EXEMPT` 不为 1；不判 pin 与反推共存 → `FIXTURE_PIN_AND_DERIVE_RED` 不为 1；不判 stale → `FIXTURE_STALE_RED` 不为 1；不比对基线 → `FIXTURE_BASELINE_RED` 不为 1 | dev |
| R5 | `bash scripts/verify-3434.sh r5 > docs/evidence/3434/R5-bash-n.txt` | `docs/evidence/3434/R5-bash-n.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `BASH_N_TOTAL=54`、`BASH_N_FAIL=0` | 2 个 token 全为期望值 | 任一脚本语法残缺 → `BASH_N_FAIL` > 0；漏跑某个改动文件 → `BASH_N_TOTAL` < 54 | dev |
| R6 | `bash scripts/verify-3434.sh r6 > docs/evidence/3434/R6-no-product-diff.txt` | `docs/evidence/3434/R6-no-product-diff.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PRODUCT_DIFF_FILES=0` | 1 个 token 为期望值 | 本单夹带产品改动 → `PRODUCT_DIFF_FILES` > 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3434/R1-guard-scan.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/R2-pin-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/R3-drift-red-green.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/R4-guard-selftest.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/R5-bash-n.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/R6-no-product-diff.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3434/pre-ready-3434.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 仓库级脚本形状扫描（`grep` 计数 + `git rev-parse`），非 UI 行 |
| R2 | static | pin 与 `docs/evidence/<N>` provenance 的字符串一致性 |
| R3 | static | 历史切片算术（`git show -s --format=%s` / `git diff --name-only` 计数），非 UI 行 |
| R4 | static | 守卫自测（夹具树上的 exit code 与 `VIOLATION:` 行） |
| R5 | static | `bash -n` 语法检查 |
| R6 | static | `git diff --name-only` 空集断言 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 50 个 runner 的 pin（唯一权威） | 各自 `docs/evidence/<N>/` 的 provenance `# commit=` 众数（现状核对 #4） | 已核：50/50 取值唯一、无并列 |
| 缺陷判定（唯一权威） | `git log` + (`--grep=` 或 `--format=%H -- `) + 单提交选择 | 已核：259 个文件 / 284 行（Rev 2 时点 252/277，Rev 3 时点 256/281，Rev 4 时点 257/282），无 `| wc -l` 假阳性（#1） |
| 漂移实证（2 例） | `git show -s --format=%s 85b29616` → `(#3373)`；`0be2a33c` → `fix(issue-3390)`；对应基线 `750123f8` → `(#3361)`、`774e1945` → `fix(issue-3389)` | 已核（#6/#7） |
| Rev 2 新增 2 个 runner 的基线 | `docs/evidence/3396/` → 4/4 条 `0b7887697a9fe77b9624f5d89fa07771e422d04d`；`docs/evidence/3419/` → 3/3 条 `2e3886009d1f99bd0cfd24aa84706abde5807fd4` | 已核（#4/#5）；两者当前反推值 == 基线（行为保持） |
| Rev 3 新增 4 个 runner 的基线 | `docs/evidence/3171/` → 7/7 条 `1b830e344683b9c3eb26c94ea093c7ef765c0e09`；`docs/evidence/3243/` → 8/8 条 `a3f34deaacf4ef75599ad9638a3e52e133df8d3c`；`docs/evidence/3381/` → 6/6 条 `ff1d7404dcaed4fdd52bfbc856862003212737f3`；`docs/evidence/3414/` → 8/8 条 `732e7fa86e47c97f3544de8fed998b0e07f6c433` | 已核（#4/#5）；四者当前反推值 == 基线（行为保持）；`3243` 有 4 条 `fix(issue-3243)` 提交，`-1` 取最新 = 基线 |
| Rev 4 新增 1 个 runner 的基线 | `docs/evidence/3476/` → 4/4 条 `15f0d486c16910cf326bcfa94146b435e87dd828`（`dirty=false`） | 已核（#4/#5）；当前反推值 == 基线（行为保持）；`git merge-base --is-ancestor` 成功 |
| Rev 5 新增 2 个 runner 的基线 | `docs/evidence/3234/` → 7/7 条 `108c3c177e68f0896ea3d936913935db2185fa2e`（`dirty=false`）；`docs/evidence/3428/` → 12/12 条 `e01255fecc2bb3b5e823e826ad858e817b1dd27a`（`dirty=false`） | 已核（#4/#5）；当前反推值 == 基线（行为保持）；两者 `git merge-base --is-ancestor` 成功 |
| 存量清单 | `scripts/evidence-pins-allowlist.txt`（本单新增，208 条） | 生成规则见 B2；生成后必须 `LC_ALL=C sort -u` 去重，非注释非空正文行 = 208（头注 5 行另计） |
| 既有 ratchet 形态 | `scripts/tests/verify-runners-allowlist.txt`（`# baseline_count: 252`）+ `scripts/tests/test_verify_runners_use_lib.sh` | 已核（#10） |
| runner 契约 | `scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`） | 已核 |
| 合同 token 工具 | `scripts/contract-tokens.sh --plan docs/evidence/3434/plan.md --checklist` | 实施前先跑，按输出照抄 token（#3046 规则 2） |

**开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**

1. `git merge-base --is-ancestor 750123f83d87ec7185dc1447d2ca1612a645655e origin/develop` 成功，且 `git show -s --format=%s` 含 `(#3361)`；
2. `git show -s --format=%s 85b29616bc48bcb139cfea9e4131675131546368` 含 `(#3373)`；`git show -s --format=%s 0be2a33c36e7e4dc700ceb675e65c76968608666` 含 `(issue-3390)`；
3. `git grep -lE 'git log.*(--grep=|--format=%H -- )' origin/develop -- 'scripts/verify-*.sh' | wc -l` = **259**（本轮实测值；若大于 259，说明又有新 runner 合入 → `PRECONDITION_FAIL`，按 DL-14/DL-15 回 Architect 增补，不得自行扩张 scope）；
4. `test ! -e scripts/check-evidence-pins.sh && test ! -e scripts/evidence-pins-allowlist.txt && test ! -e scripts/tests/test_check_evidence_pins.sh && test ! -e scripts/verify-3434.sh`（本单新增四件）；
5. **50** 个 `docs/evidence/<N>/` 的 provenance 众数仍等于 B4 表中的 pin（`MISMATCH` 数为 0）；`scripts/verify-3396.sh:68`、`scripts/verify-3419.sh:69`、`scripts/verify-3243.sh:72`、`scripts/verify-3234.sh:72`、`scripts/verify-3428.sh:62` 仍为 `git log --format=%H --grep="^fix(issue-$ISSUE)" -1`（A′ 原文未变：3234 的 `:70` `HEAD_SHA` 与 `:74` `FIX_SHA` 保留；3243 外围 `FIX_REF="${FIX_REF:-}"` 包裹仍在；3428 的 `:64` `FIX_REF="${FIX_REF:-HEAD}"` 与 `:65` `export FIX_REF` 仍在）；`scripts/verify-3171.sh:83`、`scripts/verify-3381.sh:75`、`scripts/verify-3414.sh:101`、`scripts/verify-3476.sh:69` 仍为 `git log -1 --format=%H --grep="^fix(issue-$ISSUE)"`（A 原文未变，3476 的 `export FIX_REF="${FIX_REF:-HEAD}"` 在 `:71`）。

**损坏输入拒绝规则（负例设计的依据）**

1. pin 必须 40 位小写 hex 且可解析；不可解析 → 守卫 `PIN_UNRESOLVED`，runner 侧 `exit 2`。
2. pin 必须等于该 runner 自己证据的 provenance 众数；不相等 → `BASELINE_MISMATCH`（防止「顺手改成某个更新的提交」）。
3. allowlist 只能减：追加行 → `ALLOWLIST_GROWTH` 大于 0；pin 后不删行 → `ALLOWLIST_STALE` 判红。
4. marker 必须带 `reason=`；裸 `# hist-derive:allow` 视为无效（防止无理由豁免）。
5. 守卫不得对 `scripts/verify-3433.sh` 的负例逻辑做「就地删除」——只能 marker 豁免（DL-8）。

**工具盲区（登记）**

1. detector 只看单行 shell 文本，跨行拼接（如 `git log \\\n -1`）不可见；本仓现网 284 行全部是单行写法，由 R1 的 `--list` 输出可人工复核。
2. 守卫不判 runner 的业务 token 与期望值（只判引用来源），业务回归仍由各 runner 自己的 r 行承担。
3. 守卫的基线众数要求「唯一」；若某 issue 的产物出现并列基线（不同 commit 各占一半）→ `BASELINE_AMBIGUOUS` 判红，需人工裁定后重跑产物。
4. 208 条 allowlist 是**冻结存量**，不是「已验收」；清账见 #3436（单批 ≤ 15 个 runner）。
5. `bash -n` 只做语法检查，不执行脚本；语义等价性由 R1/R2 的字符串一致性与各 runner 自身历史绿值共同保证。
6. detector 的变体（A 的 `-1` 前置、A′ 的 `-1` 后置）都命中同一正则，但**替换模板是逐字文本**（A / A′a / A′b）：批量 `sed` 跨变体套用会改坏参数顺序或留下 HEAD 回落（`/work` 必须逐文件比对原文）。

## Bug Reflection Matrix

| # | 现象 | 触发条件 | 根因（本单认定） | 测试盲区（为什么此前没被发现） | 同类路径 | 修复层 | 红绿实证 | 防复发 |
|---|------|----------|------------------|-------------------------------|----------|--------|----------|--------|
| B1 | runner 的「修前形态」断言在未回归产品上恒红 | 对应源文件再被改动，或同前缀 `fix(issue-N)` 再出现 | fix commit 由 git 历史**反推**，引用随仓库状态漂移 | 生成证据那一刻反推值恰好正确，绿灯掩盖「引用会漂移」 | 50 个 runner 58 行 | evidence runner | #3361 现取 `85b29616`（#3373）/ #3389 现取 `0be2a33c`（#3390）→ pin 后分别指向 `(#3361)` / `(issue-3389)`（R3） | 显式 pin + 仓库级静态守卫（R1/R4） |
| B2 | issue 正文把缺陷规模低估为 41 | 只用 `git log -1 --format=%H --` 一种写法做 `git grep` | 手工 grep 覆盖不全，同一语义有 5 种写法 | 没有跨 runner 的统一判定 | 259 个文件 / 284 行（Rev 2 时点 252/277，Rev 3 时点 256/281，Rev 4 时点 257/282） | 计划层（本单 B1 的 detector 就是唯一判定） | 现状核对 #1/#2 | detector 写进守卫脚本，仓库内唯一 |
| B3 | 同类缺陷第三次复发（#3093 → #3359/#3433 → 本单） | 新 runner 抄旧 runner 的取历史写法 | 无仓库级守卫，只有点对点修复 | 每个 Issue 只审自己的 runner | 208 个存量（#3436） | 守卫 + ratchet | R1 的 `ALLOWLIST_GROWTH=0` + R4 的 `FIXTURE_UNPINNED_RED=1` | allowlist 只减不增 + 自测可证伪 |
| B4 | 假红被误读为产品回归 | 任何复跑存量 runner 证据的 Issue | 断言层与产品层耦合在同一 runner，失败信息不区分「断言过期」与「产品回归」 | 失败只报 token 名 | 全仓 runner | 计划层（DL-5 登记「历史切片」集合） | R3 把「旧反推值指向别 Issue」写成机器判定 | 守卫报 `BASELINE_MISMATCH` 时先查 pin 与基线 |
| B5 | 守卫可能「恒绿」 | 只写正向扫描、不做夹具反证 | 静态守卫最常见的失效形态 | 没有负例就没人验证守卫真的会红 | 各静态守卫 | 自测 | R4 的 5 个 `FIXTURE_*` token | 自测随守卫同批入库 |
| B6 | **计划里的「存量清单计数」在计划期内就失效**（Rev 1 → Rev 2、Rev 2 → Rev 3、Rev 3 → Rev 4 与 Rev 4 → Rev 5 四次返工） | 计划发布后、`/work` 开工前，其他 Issue 合入新的 evidence runner | 合同把「并发变化的仓库状态」（反推行总数）写成**固定期望值**，而仓库每天在新合入 runner | 计划期内的合入没有被任何门禁看见；只有 `/work` 的 preflight 才第一次比对 | 任何「当前仓库计数」型 token | 计划层（preflight + 回 Architect 增补） | 现状核对 #14（Rev 1→2 新增 2 个；Rev 2→3 新增 4 个；Rev 3→4 新增 1 个；Rev 4→5 新增 2 个）；Rev 5 已把这 2 个 runner 纳入 pin | preflight 明确写死计数 + 不自行扩张 scope（DL-14）；P6 逐文件 allowlist 使动态 scope 不可行（DL-15）；根治=让新 runner 一律 pin（本单守卫 + ratchet） |

## Decision Lock

| # | 决策 | 依据 / 责任人 |
|---|---|---|
| DL-1 | **pin 的唯一权威 = 该 runner 自己证据产物的 provenance `# commit=` 众数**，不是「最新改动该文件的提交」，也不是 commit subject 是否含 issue 号（`3230` / `3377` 的 fix subject 不含 issue 号，但基线唯一且被接受过） | Architect（#3433 已确立「不可变历史对象」口径） |
| DL-2 | **行为保持**：48 个 runner 的 pin 等于今天反推出来的值（含 Rev 2 新增的 `3396` / `3419`、Rev 3 新增的 `3171` / `3243` / `3381` / `3414` 、Rev 4 新增的 `3476` 与 Rev 5 新增的 `3234` / `3428`），改后 r 行的输入、token、期望值一字不改；3361 / 3389 的 pin 取基线（= 已验收证据里的值），因此这两处是**修红**而非改语义 | Architect |
| DL-3 | **验收面口径更正**：issue 正文的「41 个 + 仓库级 HIST_DERIVE=0」按「50 个 in-scope 反推清零 + 208 个存量冻结（只减不增）」落地；仓库级 `DERIVE_VIOLATIONS=0` 指「51 个 pinned runner 内为 0，且清单外无新增反推」。208 的清账另立 #3436（单批 ≤ 15） | Architect（正文本计数基于窄 grep，见现状核对 #2；不更正会把 208 个存量误当成本单遗漏） |
| DL-4 | **不动业务面**：50 个 runner 的 `want` 期望值、token 名、`heavy()` 形态、锁实参、调用点、hook 与夹具全部不改；只换 fix/first-fix 的引用来源 | Architect（`#3431` 已声明锁/重命令形态属其范围） |
| DL-5 | **两套口径分列**：3361 / 3389 的「旧反推值」只作为 `historical_baseline` 出现在 R3 的负例常量里；所有正向断言使用 `target_semantics`（pin = 已验收基线），同一行不混用 | Architect（`E_SEMANTICS_AUTHORITY` 口径） |
| DL-6 | **不拆单**：涉及 50 个 runner + 4 个新脚本 + 11 份簿记/证据文件，但产品面零改动、58 处替换同形且由一条守卫命令整体验证；拆开会制造「一半 runner 已 pin、一半仍反推」的中间态，并使 ratchet 基线反复抖动 | AGENTS.md 拆单原则在本单的例外理由 + Workload |
| DL-7 | **allowlist 是 ratchet 而非白名单**：`# baseline_count: 208`；只减不增；清单条目 stale 即判红（pin 后必须删行） | Architect（沿用 `scripts/tests/verify-runners-allowlist.txt` 的既有协议） |
| DL-8 | **不重写 #3433 的逻辑与证据**：`scripts/verify-3433.sh` 只加两处 `# hist-derive:allow` marker；`docs/evidence/3433/*` 与 3433 的合同不动 | Architect（3433 的负例必须保留「历史反推」形态才有意义） |
| DL-9 | **证据生成顺序**：`R5 → R6 → R2 → R3 → R4 → R1`（先轻后重；`verify_lib_finish` 对账要求 6 行齐备，首轮跑的行末行会是 `RESULT: FAIL`，必须按此顺序复跑一轮使全部为 `RESULT: PASS`） | dev |
| DL-10 | **不跑全量套件**：本单零产品代码；`go build ./...` 可作编译冒烟，`go test ./...` 与全量前端构建交 Gate-Board #2450（`### Gate Scope`） | `#2651` 吞吐规则 |
| DL-11 | `WARN:CHECK_UNKNOWN_TAG status:todo` / `followup:acceptance` 不映射检查模块，不改 `prompts/checks/index.tsv` | Architect |
| DL-12 | **守卫不接入 pre-ready / Makefile**：与 `scripts/tests/test_verify_runners_use_lib.sh` 现状一致（无自动调用点）；接入属另立单，避免改动 gate 流水线 | Architect |
| DL-13 | **Rev 2 / Rev 3 / Rev 4 / Rev 5 连续采纳 Option B（把新合入 runner 纳入 pin 范围）**：Rev 2 纳入 `verify-3396.sh` / `verify-3419.sh`（A′a）；Rev 3 纳入 `verify-3171.sh` / `verify-3243.sh` / `verify-3381.sh` / `verify-3414.sh`（`3243` 为 A′b，其余 A）；Rev 4 纳入 `verify-3476.sh`（A）；Rev 5 纳入 `verify-3234.sh`（A′a）/ `verify-3428.sh`（A′c）。pin 均取各自 `docs/evidence/<N>/` 的 provenance 众数（`1b830e34…` / `a3f34dea…` / `ff1d7404…` / `732e7fa8…` / `15f0d486…` / `108c3c17…` / `e01255fe…`），当前反推值与之相等 → 行为保持；`ALLOWLISTED` 与 `baseline_count` 保持 208，不抬高 | Architect（理由见 Rev 2/Rev 3/Rev 4/Rev 5 变更摘要；Option A 会把新债冻结进 ratchet，与 issue 的 `business_rationale` 相反） |
| DL-14 | **残余漂移窗口的处理**：本单 pin 面锁定为「B4 表 50 个 + 259 之外的 208 条 allowlist」。若 `/work` 开工时 `git grep ... | wc -l` **大于 259**，说明又有新 runner 合入 → 一律 `PRECONDITION_FAIL` 回 Architect 增补（与 Rev 1/Rev 2/Rev 3/Rev 4 同路径），**不得**由 Developer 自行把新 runner 加进 pin 或 allowlist（那是改合同，不是改实现） | Architect（`E_SUBTASK_GATE`/合同不可由 Developer 改写的既有规则） |
| DL-15 | **不改为动态 scope**：comment #4 建议把 R1 token 改为不变量并允许 `/work` 自行 pin 基线之后新合入的 runner。本 Rev 不采纳「动态纳入」：`pre-ready` P6 逐文件比对 `### Files`（无通配符），变更文件超出计划声明即判红，动态新增 runner 必须伴随计划修订；固定计数（`PINNED=51` / `PIN_TOTAL=50` / `BASH_N_TOTAL=54`）与 Files 一致，漂移仍走 DL-14 的 `PRECONDITION_FAIL` 路径 | Architect（计划冻结 + P6 精确 allowlist 约束） |

## Out of Scope

- **剩余 208 个 runner 的 pin 化**：本单只冻结（`scripts/evidence-pins-allowlist.txt`），清账在 #3436（单批 ≤ 15 个 runner，逐批下调 `baseline_count`）。
- 不改任何产品代码（`backend/**`、`frontend-pc/**`、`frontend-mobile/**`）与规格文档（`docs/spec/**`）。
- 不改 50 个 runner 的业务 token、期望值、`heavy()` 形态、锁目录实参、hook 与夹具（DL-4）。
- 不重写 `docs/evidence/3433/*`、不改 `scripts/verify-3433.sh` 的断言逻辑（只加 marker，DL-8）。
- 不改 `AGENTS.md` 与其他核心文档：本单是 runner 基建收敛，无核心文档口径变更，**不需要 `## Core Update`**。
- 不做「把守卫接入 `pre-ready-check.sh` / `Makefile` / CI」：见 DL-12。
- 不跑 `go test ./...`、全量 `npm run build`、`build:weapp`、`npm run smoke`（Gate-Board #2450，DL-10）。
- 不做真机 / 预生产回执：本单无用户面变化。
- 不为「未来合入的新 runner」预先扩 scope：见 DL-14/DL-15（超出 50 个一律回 Architect）。

### Workload

- Size: L
- Basis: 50 个 runner 的同形替换（58 行）+ 4 个新脚本/清单（守卫、自测、runner、allowlist 208 条）+ 6 条静态证据行 + 11 份簿记文件；零产品代码、零 migration、零 API 契约、零跨仓依赖、零重命令
- Confidence: high（pin 值全部来自已入库的 provenance 基线并已逐一核对为 `origin/develop` 祖先；2 处漂移已用 `git show`/`git diff --name-only` 算术实证；Rev 2 新增的 2 个、Rev 3 新增的 4 个、Rev 4 新增的 1 个与 Rev 5 新增的 2 个 pin 均已核为「反推现值 == 基线」）

### Files（变更文件清单）

50 个 runner：

- `scripts/verify-3136.sh`、`scripts/verify-3139.sh`、`scripts/verify-3149.sh`、`scripts/verify-3152.sh`、`scripts/verify-3156.sh`
- `scripts/verify-3160.sh`、`scripts/verify-3162.sh`、`scripts/verify-3168.sh`、`scripts/verify-3170.sh`、`scripts/verify-3171.sh`、`scripts/verify-3176.sh`
- `scripts/verify-3177.sh`、`scripts/verify-3178.sh`、`scripts/verify-3179.sh`、`scripts/verify-3180.sh`、`scripts/verify-3183.sh`
- `scripts/verify-3193.sh`、`scripts/verify-3198.sh`、`scripts/verify-3207.sh`、`scripts/verify-3214.sh`、`scripts/verify-3219.sh`
- `scripts/verify-3227.sh`、`scripts/verify-3230.sh`、`scripts/verify-3234.sh`、`scripts/verify-3243.sh`、`scripts/verify-3258.sh`、`scripts/verify-3261.sh`、`scripts/verify-3270.sh`
- `scripts/verify-3275.sh`、`scripts/verify-3291.sh`、`scripts/verify-3318.sh`、`scripts/verify-3328.sh`、`scripts/verify-3343.sh`
- `scripts/verify-3361.sh`、`scripts/verify-3369.sh`、`scripts/verify-3371.sh`、`scripts/verify-3377.sh`、`scripts/verify-3381.sh`、`scripts/verify-3389.sh`
- `scripts/verify-3390.sh`、`scripts/verify-3391.sh`、`scripts/verify-3392.sh`、`scripts/verify-3394.sh`、`scripts/verify-3396.sh`
- `scripts/verify-3399.sh`、`scripts/verify-3405.sh`、`scripts/verify-3414.sh`、`scripts/verify-3419.sh`、`scripts/verify-3428.sh`、`scripts/verify-3476.sh`

新增与其它改动：

- `scripts/check-evidence-pins.sh`
- `scripts/evidence-pins-allowlist.txt`
- `scripts/tests/test_check_evidence_pins.sh`
- `scripts/verify-3434.sh`
- `scripts/verify-3433.sh`（仅两处 marker）

证据与簿记：

- `docs/evidence/3434/plan.md`
- `docs/evidence/3434/R1-guard-scan.txt`
- `docs/evidence/3434/R2-pin-baseline.txt`
- `docs/evidence/3434/R3-drift-red-green.txt`
- `docs/evidence/3434/R4-guard-selftest.txt`
- `docs/evidence/3434/R5-bash-n.txt`
- `docs/evidence/3434/R6-no-product-diff.txt`
- `docs/evidence/3434/evidence.json`
- `docs/evidence/3434/pre-ready-3434.json`
- `docs/evidence/3434/work-summary.md`
- `docs/evidence/3434/changed-files.txt`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3434.sh r1`（守卫）/ `r2`（pin↔基线）/ `r3`（漂移红绿）/ `r4`（自测）/ `r5`（`bash -n`）/ `r6`（零产品改动）。
- gate：`pre-ready-check.sh 3434 --summary-file docs/evidence/3434/work-summary.md --changed-files docs/evidence/3434/changed-files.txt --evidence-file docs/evidence/3434/evidence.json --report docs/evidence/3434/pre-ready-3434.json`
- 全量：本单零产品代码，`go build ./...` 作编译冒烟；`go test ./...` 与全量前端构建由 Gate-Board #2450 波次承担（DL-10）。

*Model: DeepSeek V4.1 Flash 1214*




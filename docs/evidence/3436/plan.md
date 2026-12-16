## Accepted Plan (Rev 5)

Issue: #3436 — [Follow-up] 208 个 evidence runner 仍在运行时反推 fix commit（Owner 2026-12-15 裁定：单批一次收敛）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,followup:acceptance,scripts,evidence" --files "scripts/pin-evidence-runners.sh,scripts/tests/test_pin_evidence_runners.sh,scripts/verify-3436.sh,scripts/evidence-pins-allowlist.txt,docs/evidence/3436/plan.md" --list`
>   → 读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（前三个为 baseline）。
>   `contract-check` / `external-api-check` 本单无对应改动面（零 API、零跨端契约、零数据流），内联最小步骤：本单只替换 evidence runner 的引用来源并新增静态 pin 工具与守卫消费，不触碰任何 HTTP 端点、外部 API、模型或前端提交契约。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `followup:acceptance` / `scripts` / `evidence`：GitHub 流程标签与目录标签不在 `prompts/checks/index.tsv`，不映射检查模块；在此显式登记（DL-9），不静默忽略。
> - light 边界：本 run 只用 `gh issue view/list`、`git show/log/grep/diff/merge-base/rev-parse`、`awk/sed/grep/sort/uniq/wc`、`bash scripts/check-evidence-pins.sh`（只读守卫）、`select-checks.sh`、`plan-lint.sh`；**未**跑 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`、任一 `scripts/verify-<N>.sh`；**未**建 worktree；**未**改任何脚本、证据或产品代码。所有证据由 `/work` 在 fix commit 之后生成。
> - 基线：`origin/develop` @ `11b3a4102f12297a03dca79c05ef6285393964e6`（Rev 4：吸收 plan_gap 升级新增的 `scripts/verify-3519.sh` / `scripts/verify-3157.sh` / `scripts/verify-2995.sh`，在 Rev 3 基础上 scope 195→198、反推行 213→216、provenance 194→197；allowlist 仍 193 条，不扩 allowlist）。Rev 3 的快照基线为 `35ba9d2434eb79f54ad9df99058ba01ef1c0659a`，Rev 2 为 `eeb4fba10875fdb11c37408c45a9b1d8b0e2f051`，Rev 1 为 `481bdce4ccb2e3a8ba9399670b7a7cefc5d3dbba`。
> - Rev 5（更正版，回应 Round 2 plan_gap escalation / comment #17）：仅更正「人工清单与特殊语义 pin 表」中 `scripts/verify-3255.sh` / `scripts/verify-3339.sh` 两条 path pin 值（按 selector 自身语义取值，见 DL-15），在 P0 明确 path selector 的 git 调用形态（`--ref` 位于 `--` 之前：`git log --format=%H [--diff-filter=A] <ref> -- <path>`），并登记 8 个跨单复用变量 runner（`EVIDENCE_ISSUE` / `ISSUE_OVERRIDE` / `--issue`）的 pinned 解析口径（见 DL-16）。**scope / Verification Matrix / Evidence Contract token / G0 / Files 与 Rev 4 完全一致**；已实现的 `b3c04472…` / `fe6ab86b…` 为行为保持正确值，不得回退到 Rev 4 表内错误值。

## 现状核对（只读，本轮实测）

| # | 事实 | 命令与输出 | 判定 |
|---|------|------------|------|
| 1 | **#3437 的 pin 收敛已实际合入 `origin/develop`（PR #3511，merge `710bcaad6`）**，尽管 #3437 当前为 `CLOSED / status:abort`：它 pin 了 15 个原 allowlist runner + `verify-3481.sh`，新增 `scripts/verify-3437.sh`，allowlist 208 → 193。原 208 个 allowlist 存量 = **15 个已由 #3437 收敛 + 193 个本单 allowlist 剩余**；Rev 2 另纳入 plan_gap 升级新增的 `verify-3492.sh`，Rev 3 再纳入 `verify-3528.sh`，Rev 4 再纳入 `verify-3519.sh`、`verify-3157.sh`、`verify-2995.sh`。本单不 revert、不重复改动已 pin 文件 | `git show --stat 710bcaad6`；`git show origin/develop:scripts/evidence-pins-allowlist.txt` 数据行 193；`gh issue view 3437 --json state,labels` → `CLOSED / status:abort` | allowlist 仍为 193 条；Rev 4 scope = allowlist 193 + 5 个 plan_gap 扩展（`verify-3492.sh`、`verify-3528.sh`、`verify-3519.sh`、`verify-3157.sh`、`verify-2995.sh`）= **198** 个 runner，单批一次清零；#3437 已落地的 15 条计入原 208 总量 |
| 2 | Rev 4 scope = allowlist 的 **193** 个 runner + 5 个未入 allowlist 的 UNPINNED_DERIVE（`scripts/verify-3492.sh`，3 行；`scripts/verify-3528.sh`，1 行；`scripts/verify-3519.sh`，1 行；`scripts/verify-3157.sh`，1 行；`scripts/verify-2995.sh`，1 行）= **198** 个 runner / **216** 行历史反推；其中 **16** 个文件各 2–3 行（2575、2579×3、2586、2612、2626、2634、2700、2827、2934、2956、2964、3092、3093、3132、3255、3492×3），其余 182 个各 1 行；**0** 行 `wc -l` 计数型误报 | allowlist 193 条 + 上述 5 个 `--extra` 逐文件 awk 扫描同一判定（非注释行且含 `git log` + `--grep=` 或 `--format=%H -- `）→ 198 文件 / 216 行；行形态：latest-grep 174、first-selector 38、`%ct` 2、path 2 | scope 可逐文件枚举（Files 列全 198 条） |
| 3 | 当前仓库级守卫为 **FAIL**（Rev 4 基线新增 3 个 UNPINNED_DERIVE）：`PINNED=66`、`ALLOWLISTED=193`、`ALLOWLIST_BASELINE=193`、`DERIVE_VIOLATIONS` 为 5（非 0）、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`RESULT: FAIL` | `bash scripts/check-evidence-pins.sh` → `VIOLATION:UNPINNED_DERIVE scripts/verify-2995.sh`、`scripts/verify-3157.sh`、`scripts/verify-3492.sh`、`scripts/verify-3519.sh`、`scripts/verify-3528.sh`；`bash scripts/check-evidence-pins.sh --list` → 218 行 / 199 文件（193 allowlist + 上述 5 个 extra 共 7 行 + `verify-3433.sh` 2 行 marker 豁免） | 守卫规则不改；本单 pin 完 198 个 runner 后把 allowlist 193 条归零并修复守卫为 PASS |
| 4 | **197/198** 个 runner 的 `docs/evidence/<N>/` 有 40-hex provenance 众数（Rev 2 新增 `verify-3492.sh` 唯一众数 `61bcccacd639cdd5f76a73388d8a779b340ec5b8`:5；Rev 3 新增 `verify-3528.sh` 唯一众数 `057f0f0304afb8188db77d67a80865f4d41cf25b`:5；Rev 4 新增 `verify-3519.sh` 唯一众数 `aca8759e415a59b3fbb690ac8bae1b563962f05e`:6、`verify-3157.sh` 唯一众数 `cda76933dd08c1ad0c1c3460c82ee6d6b078f89c`:4、`verify-2995.sh` 唯一众数 `2f422cc2ce381065781d1820edf4cbab314beb5e`:5）；**1** 个无 40-hex provenance（`verify-2552.sh`：7 份 R*.txt 首行为 `# build=1.0.b31e7815d # commit=b31e7815d # dirty=false` 短码，`docs/evidence/2552/evidence.json:5` 与 `pre-ready-2552.json` 记全量 `b31e7815d5f9372fcba580e5255ad2fba39df144`）；**0** 个并列众数；**8** 个目录含 2 个 provenance commit 但众数唯一 | 逐 issue `git grep -hE '^# build=[^ ]+ # commit=[0-9a-f]{40}' origin/develop -- docs/evidence/<N>` + `sort` + `uniq -c` + `sort -rn`；8 个多值目录见下表 | pin 权威唯一、无猜测；2552 进人工清单并给书面依据 |
| 5 | **7** 个 runner 的当前反推 select **为空**（历史中无匹配 `fix(issue-N)` 的提交），pin 化后恢复为可用引用；**1** 个已漂移（3093）；其余主反推现值与基线相等（行为保持；新增 `verify-3492.sh` 主反推现值 `61bcccacd…` == 基线，first 反推 `b57c12b40…` 冻结为 `FIX_FIRST_PIN`；新增 `verify-3528.sh` 主反推现值 `057f0f030…` == 基线；Rev 4 新增 `verify-3519.sh` 主反推现值 `aca8759e…`、`verify-3157.sh` `cda76933…`、`verify-2995.sh` `2f422cc2…` 均 == 各自 provenance 众数） | 逐文件模拟原始 selector：空 → 2577/2677/2711/2720/2780/3080/3305；漂移 → 3093（现值 `3ff98fbe…`，基线 `158b2f2c…`）；`verify-3492` latest → `61bcccacd…`、first（`| tail -1`）→ `b57c12b40…`；`verify-3528` latest → `057f0f030…`；`verify-3519` latest（当前 origin/develop）= `aca8759e…`（3 个 `fix(issue-3519)` 提交中最新；escalation 记录的 `13a8f1ef…` 是其更早祖先）、`verify-3157` latest = `cda76933…`、`verify-2995` latest = `2f422cc2…` | 空 7 个恢复引用；3093 修红；3492/3528/3519/3157/2995 行为保持；其余行为保持 |
| 6 | 两例已漂移（#3361 / #3389）已由 #3434 正确 pin：`verify-3361.sh:70` `FIX_COMMIT_PIN="750123f8…"`、`verify-3389.sh:73` `FIX_COMMIT_PIN="774e1945…"`；旧反推值分别为 `85b29616…`（#3373）/ `0be2a33c…`（#3390） | `grep -n FIX_COMMIT_PIN scripts/verify-3361.sh scripts/verify-3389.sh`；`git show -s --format='%H %s'` 上述四提交 | 本单不重写，R7 显式确认正确值 |
| 7 | `verify-3433.sh` 的 2 行反推是负例/守卫模式串豁免（带 `# hist-derive:allow`），不在 allowlist；`verify-3437.sh` / `verify-3481.sh` 已 pin，亦不在本单 scope | `git grep -nE 'git log.*(--grep=|--format=%H -- )' origin/develop -- scripts/verify-3433.sh scripts/verify-3437.sh scripts/verify-3481.sh` | 验收 grep 目标 = 仅 `verify-3433.sh` 1 个文件；本单不改它们 |
| 8 | 前置守卫与清单存在（`scripts/check-evidence-pins.sh`（#3434 交付）与 `scripts/evidence-pins-allowlist.txt` 在 `origin/develop`；基线处守卫因 5 个未 pin runner（`verify-3492.sh` / `verify-3528.sh` / `verify-3519.sh` / `verify-3157.sh` / `verify-2995.sh`）暂 FAIL，见 #3/#9/#10/#11）；Gate-Board #2450 为 `OPEN` 且带 `type:batch` | `git ls-tree origin/develop -- scripts/check-evidence-pins.sh scripts/evidence-pins-allowlist.txt`；`gh issue view 2450 --json state,labels` → `OPEN / [Batch] 2026-11-21-tuneloop / type:batch` | 依赖已满足；本单只消费守卫，不改规则 |
| 9 | **Rev 2 吸收 plan_gap 升级**：#3492（PR #3527，merge `9b4c1c5e7`）在 Rev 1 基线 `481bdce4c` 之后合入 `scripts/verify-3492.sh`（3 行反推：`:49` latest + `:57`/`:136` first-fix `| tail -1`）；当前守卫报 `VIOLATION:UNPINNED_DERIVE scripts/verify-3492.sh`。按 DL-3 由 Architect 重出 Rev 2 纳入 scope（**不写入 allowlist**、不扩 allowlist） | `git log origin/develop --format='%H %s' -- scripts/verify-3492.sh`（4 个 `fix(issue-3492)`）；`git grep -nE 'git log.*(--grep=|--format=%H -- )' origin/develop -- scripts/verify-3492.sh` → 3 行；provenance 5 条均为 `61bcccacd639cdd5f76a73388d8a779b340ec5b8`；first（`tail -1`）= `b57c12b401cefef0e76c05582bc1a77d251ab496` | `verify-3492.sh` 纳入 Rev 2 scope；主 pin = provenance 众数，first pin = 冻结 first；不属人工清单 |
| 10 | **Rev 3 吸收 plan_gap 升级**：#3528 在 Rev 2 基线 `eeb4fba10` 之后合入 `scripts/verify-3528.sh`（1 行反推：`:66` latest `FIX_REF`）；当前守卫报 `VIOLATION:UNPINNED_DERIVE scripts/verify-3528.sh`。按 DL-3 由 Architect 重出 Rev 3 纳入 scope（**不写入 allowlist**、不扩 allowlist） | `git log origin/develop --format='%H %s' -- scripts/verify-3528.sh`（2 个 `fix(issue-3528)`）；`git grep -nE 'git log.*(--grep=|--format=%H -- )' origin/develop -- scripts/verify-3528.sh` → 1 行；provenance 5 条均为 `057f0f0304afb8188db77d67a80865f4d41cf25b`；当前 latest == 该 provenance 众数 | `verify-3528.sh` 纳入 Rev 3 scope；主 pin = provenance 众数；不属人工清单 |
| 11 | **Rev 4 吸收 plan_gap 升级**：#3519 / #3157 / #2995 在 Rev 3 基线 `35ba9d243` 之后合入 `origin/develop` @ `11b3a4102`（#3519 含 `13a8f1ef` → `368529a2` → `aca8759e` 三个 `fix(issue-3519)` 提交；#3157 `cda76933`；#2995 `2f422cc2`），新增 3 个各 1 行的 UNPINNED_DERIVE runner：`scripts/verify-3519.sh:57`、`scripts/verify-3157.sh:50`、`scripts/verify-2995.sh:94`（均为标准 latest-grep `FIX_REF`）。当前守卫报 5 个 `VIOLATION:UNPINNED_DERIVE`。按 DL-3 由 Architect 重出 Rev 4 纳入 scope（**不写入 allowlist**、不扩 allowlist） | `git grep -nE 'git log.*(--grep=|--format=%H -- )' origin/develop -- scripts/verify-3519.sh scripts/verify-3157.sh scripts/verify-2995.sh` → 各 1 行；`git log origin/develop --format=%H --grep="^fix(issue-3519)" -1` → `aca8759e…`（== provenance 众数 6/6）、`--grep="^fix(issue-3157)" -1` → `cda76933…`（4/4）、`--grep="^fix(issue-2995)" -1` → `2f422cc2…`（5/5）；三者均为 `origin/develop` 祖先 | 3 个 runner 纳入 Rev 4 scope；主 pin = provenance 众数；不属人工清单 |
| 12 | **Rev 5 更正两条 path pin 值（Round 2 审计 Bug 3）**：path selector 语义为「路径首次出现/最早触及」而非 latest-touch。`verify-3255.sh` 的 `legacy_commit` 源自 `git log --reverse --format=%H -- scripts/owner-compliance-report.sh \| head -1` → `b3c04472778a4550e68c92e169003294e0796443`（正确）；Rev 4 表值 `69e8b11f64b074a43e751c7d6ac4825fe22737b0` 是 `git log --format=%H -- scripts/owner-compliance-report.sh \| head -1` 的 latest-touch（错误）。`verify-3339.sh` 的 `fixture_commit` 源自 `git log --diff-filter=A --format=%H -- backend/handlers/testperf_3339_test.go \| tail -1` → `fe6ab86b6ae53968400a1fe2b3526505c3f8951d`（正确）；Rev 4 表值 `8049ee40d811e8abfc4aa8318587366c6ed502a9` 是 latest-touch（错误） | `git show -s --format='%H %s' b3c04472778a4550e68c92e169003294e0796443 fe6ab86b6ae53968400a1fe2b3526505c3f8951d`；`git log --reverse --format=%H -- scripts/owner-compliance-report.sh \| head -1` → `b3c04472…`；`git log --diff-filter=A --format=%H -- backend/handlers/testperf_3339_test.go \| tail -1` → `fe6ab86b…`；已实现值见 `origin/issue-3436:scripts/verify-3255.sh:38` 与 `origin/issue-3436:scripts/verify-3339.sh:36` | 更正计划表为已实现且行为保持的正确值；不改实现、不改断言/token |
| 13 | **Rev 5 登记跨单复用变量的 pinned 解析口径**：8 个 runner 支持跨 Issue 重放，默认 issue 解析 `FIX_COMMIT_PIN`；非默认 issue 从 `docs/evidence/<N>/evidence.json` 的 pinned `"commit"` 读取（缺失显式 exit 2 并提示 `COMMIT=<40-hex>`），**禁止运行时 `git log` 反推**。实例：`verify-2771.sh` 的 `EVIDENCE_ISSUE=3128` → `9608badb248484717b1a0a7645178e521b3028e9`；`verify-2647.sh` / `verify-2653.sh` / `verify-2657.sh` 的 `ISSUE_OVERRIDE=2657` → `675470c1947ee8ecde0c7000592e40a3123e4349`；`verify-2743.sh` / `verify-2755.sh` / `verify-2766.sh` / `verify-2866.sh` 的 `--issue 2749` → `758edf060cea7eadb0377733777a83bab2863c2a` | `for i in 3128 2657 2749; do git show origin/issue-3436:docs/evidence/$i/evidence.json \| grep -m1 '"commit"'; done` → 上述三值；`git show origin/issue-3436:scripts/verify-2771.sh` 的 `resolve_pinned_commit` 无 `git log` | 行为保持；R3 额外诊断 token `OVERRIDE_PIN_RESOLUTION=1`（不进入合同 token 集） |

### 多 provenance commit 目录（8 个，众数唯一）

| runner / 证据目录 | provenance 计数（commit:条数） | 选定 pin（众数） | 说明 |
|---|---|---|---|
| `scripts/verify-2512.sh` | `670597f7…`:6 / `b67d95af…`:2 | `670597f731453d620bba57034eef33d38bdc368e` | 众数唯一；当前主反推 == 基线 |
| `scripts/verify-2532.sh` | `0275ebc8…`:4 / `e77597a7…`:2 | `0275ebc843ea3087dcf9a9f316adb33619baadf2` | 众数唯一；当前主反推 == 基线 |
| `scripts/verify-2542.sh` | `7ef3e027…`:6 / `2ed1e0f2…`:1 | `7ef3e027143c3ec41896c79a2c68aa87b9f1357f` | 众数唯一；当前主反推 == 基线 |
| `scripts/verify-2575.sh` | `061e0668…`:4 / `bc778f5e…`:1 | `061e06682bb7644ca976f677ebe899c3f0eae2a9` | 主 pin = 众数；first 引用另用 `FIX_FIRST_PIN`（见下表） |
| `scripts/verify-2579.sh` | `6bfc3f05…`:9 / `bf0233bb…`:2 | `6bfc3f0593c3f35c080ea3c2a34804a14c8e468e` | 主 pin = 众数；first/doc 引用另用常量（见下表） |
| `scripts/verify-2687.sh` | `7f447cbc…`:5 / `0c25836f…`:2 | `7f447cbc831d0b467701650deb831793ad8881cb` | 众数唯一；first 反推 == 基线 |
| `scripts/verify-2956.sh` | `9935d5d2…`:3 / `aec9b71c…`:1 | `9935d5d2eba313c80a4bd18b7a3529069542b391` | 主 pin = 众数；first 引用另用 `FIX_FIRST_PIN`（见下表） |
| `scripts/verify-3093.sh` | `158b2f2c…`:5 / `3ff98fbe…`:4 | `158b2f2ce227c400eeaba26e5d501dff67ffe37d` | 主 pin = 众数（subject 为 `fix(issue-2827)…`，属既有基线口径）；first 引用 `FIX_FIRST_PIN=3ff98fbe…` |

### 空 select 恢复表（7 个；pin = 各自 provenance 众数）

| runner | 当前 selector | 恢复 pin（provenance 众数） |
|---|---|---|
| `scripts/verify-2577.sh` | `^fix(issue-2577)` 无命中 | `88b6e02b7abf01baddea208bce4171475e8ee3b5` |
| `scripts/verify-2677.sh` | `^fix(issue-2677)` 无命中 | `6594e932bedc552f0470affc5ca3245c3a08d100` |
| `scripts/verify-2711.sh` | `^fix(issue-2711)` 无命中 | `a8d68cfdfc099e9c67c6a15aa9fe59a6a46463a8` |
| `scripts/verify-2720.sh` | `^fix(issue-2720)` 无命中 | `ab79c69c265ade22e82fd34e20148738678fd106` |
| `scripts/verify-2780.sh` | `^fix(issue-2780)` 无命中 | `f0073ae4773b0ff9a51f9fa512177f9a58cdc4f7` |
| `scripts/verify-3080.sh` | `^\(feat\|fix\)(issue-3080)` 无命中 | `2f2dd97b9c4532911390ab4d51a93e28ad324de4` |
| `scripts/verify-3305.sh` | `^fix(issue-3305)` 无命中 | `7604e8ba3ad730050ffe6be0620ea20aeecabaee` |

### 人工清单（1 个）与特殊语义 pin 表

| runner | 形状 / 变量 | 常量 | 值 / 依据 |
|---|---|---|---|
| `scripts/verify-2552.sh` | 标准单行 latest（`FIX_SHA="${FIX_COMMIT:-…}"`）；**无 40-hex provenance** → 人工清单 | `FIX_COMMIT_PIN` | `b31e7815d5f9372fcba580e5255ad2fba39df144`；依据：`docs/evidence/2552/R1-member-tenant.txt` 等 7 份首行 `# build=1.0.b31e7815d # commit=b31e7815d # dirty=false` + `docs/evidence/2552/evidence.json:5` 全量 `commit=b31e7815d5f9372fcba580e5255ad2fba39df144` + `docs/evidence/2552/pre-ready-2552.json` 同值 + `git show -s` subject `fix(issue-2552): assert #2526 by-id compat as Rev.2 expectation; fold role/unbind org paths into R1`；当前反推值亦同值 |
| `scripts/verify-3492.sh` | latest 主引用（`FIX_REF`）+ 2 处 `first_fix`（`OLD_SOURCE_REF` / `run_r1`）；`--ref` 上原始 selector：latest → `61bcccacd…`，first（`| tail -1`）→ `b57c12b40…` | `FIX_COMMIT_PIN` / `FIX_FIRST_PIN` | 主 `61bcccacd639cdd5f76a73388d8a779b340ec5b8`（provenance 众数 5 条，== 当前 latest）；first `b57c12b401cefef0e76c05582bc1a77d251ab496`（4 个 `fix(issue-3492)` 中最早）；两处 `first_fix` 消费 `FIX_FIRST_PIN`（`OLD_SOURCE_REF="${first_fix}^"` 与 `git show "${first_fix}^:..."` 语义保持）；自检 `git rev-parse --verify` |
| `scripts/verify-3528.sh` | 标准单行 latest（`FIX_REF="${FIX_REF:-...}"`）；原始 selector：latest → `057f0f030…` | `FIX_COMMIT_PIN` | 主 `057f0f0304afb8188db77d67a80865f4d41cf25b`（provenance 众数 5 条，== 当前 latest）；`FIX_REF` 消费 `FIX_COMMIT_PIN` 并保留环境覆盖；自检 `git rev-parse --verify` |
| `scripts/verify-3519.sh` | 标准单行 latest（`FIX_REF="${FIX_REF:-...}"`）；原始 selector：latest → `aca8759e…` | `FIX_COMMIT_PIN` | 主 `aca8759e415a59b3fbb690ac8bae1b563962f05e`（provenance 众数 6 条，== 当前 `origin/develop` latest selector；`13a8f1ef…` 为更早祖先，不选）；`FIX_REF` 消费 `FIX_COMMIT_PIN` 并保留环境覆盖；自检 `git rev-parse --verify` |
| `scripts/verify-3157.sh` | 标准单行 latest（`FIX_REF="${FIX_REF:-...}"`）；原始 selector：latest → `cda76933…` | `FIX_COMMIT_PIN` | 主 `cda76933dd08c1ad0c1c3460c82ee6d6b078f89c`（provenance 众数 4 条，== 当前 latest）；`FIX_REF` 消费 `FIX_COMMIT_PIN` 并保留环境覆盖；自检 `git rev-parse --verify` |
| `scripts/verify-2995.sh` | 标准单行 latest（`FIX_REF="${FIX_REF:-...}"`）；原始 selector：latest → `2f422cc2…` | `FIX_COMMIT_PIN` | 主 `2f422cc2ce381065781d1820edf4cbab314beb5e`（provenance 众数 5 条，== 当前 latest）；`FIX_REF` 消费 `FIX_COMMIT_PIN` 并保留环境覆盖；自检 `git rev-parse --verify` |
| `scripts/verify-2575.sh` | `RED_BASE` first-fix（reverse head） | `FIX_FIRST_PIN` | `bc778f5e33f4e5f7c9adb3f0e27ce4c9531fab88`；主 `FIX_COMMIT_PIN=061e0668…`（众数）；`FIX_REF` 仍用主 pin |
| `scripts/verify-2579.sh` | `FIX_REF` 本身是 first-fix；`%ct` 的 `DOC_COMMIT`/`CODE_COMMIT` | `FIX_COMMIT_PIN` / `FIX_FIRST_PIN` / `DOC_COMMIT_PIN` | 主 `6bfc3f0593c3f35c080ea3c2a34804a14c8e468e`；first `34aba1b3721d27421851c637b0aeebcc6d5b16ad`；docs `89140de06cb1b55518f639e8cc5aa8c2fcfb6d83`；`CODE_COMMIT` 用 `git show -s --format=%ct "$FIX_COMMIT_PIN"`，`DOC_COMMIT` 用 `git show -s --format=%ct "$DOC_COMMIT_PIN"`（`DOC<=CODE` 仍成立：1795735320 <= 1795914756） |
| `scripts/verify-2586.sh` | `FIX_REF` / `FIRST_FIX` 均为 first-fix | `FIX_FIRST_PIN` | `8ebc823e51c5eff4f15a0e2cf9352ed378abbb1d`；主 `FIX_COMMIT_PIN=fd8dc424b264b54d6aeefa8fbce9481e8cc3eb56`（众数） |
| `scripts/verify-2612.sh` | `PRE_REF` first-fix（`| tail -1`） | `FIX_FIRST_PIN` | `fce5ce63afb51774dc1e56475c699bb1d7c1b392`；主 `89f8d434f676398bf0e3b2aa5786955973fb64f1` |
| `scripts/verify-2626.sh` | `PRE_REF` first-fix | `FIX_FIRST_PIN` | `a232c0c9c68b8a9b72d30aa7a9b97c3d7fd8c45c`；主 `71efa1144e976de00c476b6101bef17ed2d20299` |
| `scripts/verify-2634.sh` | `PRE_REF` first-fix | `FIX_FIRST_PIN` | `b4ced363f42de3f954fbf1377278d67e27fd2acf`；主 `4078e0c3a00e73e1e0e8ec1db8c2d45caa74aa9f` |
| `scripts/verify-2703.sh` | `FIX_REF` first-fix | `FIX_FIRST_PIN` | `2dba20e1ea7c8a54a66d6625927232619129ee9b`；主 `6b71d0746334b1486505ab546aa3d4b5bf170a4c` |
| `scripts/verify-2747.sh` | `FIX_REF` first-fix | `FIX_FIRST_PIN` | `e8b93e05badfd7f09d725bb6ac3917a1d2b37400`；主 `c5b6d3637fb1395223da67dc971ab59c242c02e5` |
| `scripts/verify-2827.sh` | `PREFIX_COMMIT` first-fix | `FIX_FIRST_PIN` | `427b66f09a6aeaed133529399da45719924f6ad0`；主 `158b2f2ce227c400eeaba26e5d501dff67ffe37d` |
| `scripts/verify-2934.sh` | 两处 `first_fix`；`FIX_SHA=HEAD` 不改 | `FIX_COMMIT_PIN` / `FIX_FIRST_PIN` | 主 `92a38d6679ae80e8c40f71e556e3a7ab89137f6d`；first `894273825e8823f8303e5bc8a0d34e04647d4ee9` |
| `scripts/verify-2956.sh` | `FIRST_FIX_SHA` first-fix | `FIX_FIRST_PIN` | `697dfa979a7e52cca763350cec593f5752def4b2`；主 `9935d5d2eba313c80a4bd18b7a3529069542b391` |
| `scripts/verify-2964.sh` | `FIRST_ISSUE_COMMIT`（`issue-$ISSUE` 非 `fix(`） | `FIRST_ISSUE_PIN` | `28bca204d5892978d8b95020d32efeb833d0b97e`；主 `fe6006a1d6252c89e80a94d34cb328757988a5c0` |
| `scripts/verify-3092.sh` | `FIRST_FIX_REF` first-fix | `FIX_FIRST_PIN` | `3ad3e2a61e526ec7352031289802500a49a9996d`；主 `564386335842dbebf9d54b45298fde76f9ca2015` |
| `scripts/verify-3093.sh` | 主 latest 已漂移 + `first_fix` | `FIX_COMMIT_PIN` / `FIX_FIRST_PIN` | 主 `158b2f2ce227c400eeaba26e5d501dff67ffe37d`（基线，修红）；first `3ff98fbe87b03e1ef1c0eaa71ecaf49fe6ae9e6f`；`FIX_REF` 用主 pin，`first_fix` 用 first pin |
| `scripts/verify-3195.sh` | `ref` first-fix（`precondition_symlinks`） | `FIX_COMMIT_PIN` / `FIX_FIRST_PIN` | 主 `34bcf066e343218e35022c6238947d31be2d22c0`；first `7e6470f44f8805dccf1df85dca529a5bc29235bb` |
| `scripts/verify-3255.sh` | `legacy_commit` path-first | `LEGACY_COMMIT_PIN` | `b3c04472778a4550e68c92e169003294e0796443`（Rev 5 更正；selector `--reverse | head -1` 语义 = 最早触及 `scripts/owner-compliance-report.sh` 的提交，非 Rev 4 表值 `69e8b11f64b074a43e751c7d6ac4825fe22737b0` 的 latest-touch）；主 `e13909db83d5622d585ba80e3511886858bf9e0f` |
| `scripts/verify-3339.sh` | `fixture_commit` path-add + 默认锚点改为 pin | `FIXTURE_ADD_PIN` / `FIX_COMMIT_PIN` | path `fe6ab86b6ae53968400a1fe2b3526505c3f8951d`（Rev 5 更正；selector `--diff-filter=A | tail -1` 语义 = 新增 `backend/handlers/testperf_3339_test.go` 的提交，非 Rev 4 表值 `8049ee40d811e8abfc4aa8318587366c6ed502a9` 的 latest-touch）；主 `e557c364670b7f63623b6cdcde0b95e6d5a8fa9f`；新增 `FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"`，`ANCHOR="${FIX_REF:-$FIX_COMMIT_PIN}"` |
| 其余 first-fix 与基线同值的文件（2587/2590/2683/2686/2687/2690/2700/2702/2708/2763/2765/2776/2777/2801/2963/2967/3089/3090/3132 等） | first-fix 语义保留 | `FIX_COMMIT_PIN` / 可选 `FIX_FIRST_PIN` | `FIX_COMMIT_PIN` = provenance 众数；若注释原为 first-fix 则声明 `FIX_FIRST_PIN`（同值）并让该变量引用 first pin，保证语义与行为不变 |

### 根因与修法（一句话）

198 个存量 evidence runner 以 `git log --grep=…` / `git log --format=%H -- <path>` 在运行时从历史中反推自己的 fix / first-fix / doc / path 引用；只要对应源文件后续再被改动或再出现同前缀提交，引用就会漂移（#3361 → `85b29616`、#3389 → `0be2a33c`、#3093 → `3ff98fbe` 已实测），修前形态断言会在未回归产品上恒红。修法 = **新增确定性 pin 工具 + 一次把 198 个 runner 的 216 行反推替换为不可变常量（主 pin 唯一权威 = 各自 `docs/evidence/<N>/` provenance 众数；first/path/doc 语义用独立 pin 常量保留）+ 清空 allowlist 为 `# baseline_count: 0`**；不改守卫规则、不改任何断言 token/期望值。

## 实施步骤

**P0 新增 `scripts/pin-evidence-runners.sh`（确定性 pin 工具；不改历史证据）**

- 用法：`bash scripts/pin-evidence-runners.sh [--root DIR] [--allowlist FILE] [--ref REF] [--extra PATH]... [--list|--apply]`；默认 `--list`（纯只读、不写任何文件）；`--apply` 才改写；`--root` 缺省为 git top-level；`--allowlist` 缺省 `scripts/evidence-pins-allowlist.txt`；`--ref` 缺省 `origin/develop`，仅用于一次性冻结 first/path/doc selector 的输出，**主 pin 永不从 `--ref` 推导**。
- scope 判定：allowlist 数据行（去空白、跳过 `#`/空行）**并集**可重复 `--extra <PATH>` 显式补充（Rev 4 传 `--extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh`；这 5 个路径只 pin、**不写入 allowlist**，仅因 plan_gap 升级纳入本单 pin 范围）；每个路径 `scripts/verify-<N>*.sh` 取 `<N>`；若 list 与预期不符以 allowlist + `--extra` 为准（Rev 4 应为 198 个 runner）；`--extra` 文件不存在 → exit 2。
- 反推检测：与 `scripts/check-evidence-pins.sh` 同一判定——非注释行（trim 后不以 `#` 开头）且同时含 `git log` 与 `--grep=` 或 `--format=%H -- `；不改检测规则本身。
- **主 pin 权威**（不改）：对 `docs/evidence/<N>/` 递归收集匹配 `^# build=[^ ]+ # commit=[0-9a-f]{40}` 的行，按 `commit=` 分组计数；唯一众数 → `pin`；无任何命中、并列众数 → 记 `BASELINE_AMBIGUOUS` 并 output 人工清单，**禁止猜、禁止改写该文件**。
- 语义派生 pin（冻结一次）：对 first-fix selector（`--reverse` 或 `| tail -1`）在 `--ref` 上执行原始 selector 取结果，冻结为 `FIX_FIRST_PIN`（或 `FIRST_ISSUE_PIN` 对非 fix 的 `issue-$ISSUE`）；对 path selector 冻结 `LEGACY_COMMIT_PIN` / `FIXTURE_ADD_PIN`；对 `%ct` selector 冻结 commit 为 `DOC_COMMIT_PIN` / `CODE_COMMIT_PIN` 并改写为 `git show -s --format=%ct "$<CONST>"`；每个冻结结果必须 40-hex、`git rev-parse --verify` 成功、且是 `--ref` 祖先，否则输出 `UNSUPPORTED_SHAPE` 进人工清单、不改写。
- **path selector 的 git 调用形态（Rev 5 明确，DL-15）**：工具必须把 `--ref` 作为 revision 放在 `--` 之前：`git log --format=%H [--diff-filter=A] <ref> -- <path>`（含 `--reverse` 等选项时也在 `<ref> -- <path>` 之前）；不得把 `--ref` 放在 `--` 之后（会被当成 pathspec 而非 revision）。`<ref>` 在目标 path 尚未出现时返回空 → `path_unresolved` 进人工清单且不改写；有效 ref 时按原始 selector 语义冻结：`--reverse | head -1` / 无 `--diff-filter` 取最早触及 path 的提交（如 `verify-3255.sh` → `b3c04472…`），`--diff-filter=A | tail -1` 取新增 path 的提交（如 `verify-3339.sh` → `fe6ab86b…`）。对应自测场景 `FIXTURE_PATH_REF=1`（path 出现前的 ref 必须 `path_unresolved` 且不改写；指向有效 ref 时 pin `LEGACY_COMMIT_PIN=c_add`）。
- **跨单复用变量的 pinned 解析（Rev 5 登记，DL-16）**：支持跨 Issue 重放/复用的 runner（8 个：`verify-2771.sh` 用 `EVIDENCE_ISSUE`；`verify-2647.sh` / `verify-2653.sh` / `verify-2657.sh` 用 `ISSUE_OVERRIDE`；`verify-2743.sh` / `verify-2755.sh` / `verify-2766.sh` / `verify-2866.sh` 用 `--issue N`）解析 provenance commit 时：目标 issue == 默认 issue → 使用 `FIX_COMMIT_PIN`；目标 issue ≠ 默认 issue → 读取 `docs/evidence/<N>/evidence.json` 的 pinned `"commit"`（40-hex）；该文件/字段缺失时显式 exit 2 并提示可设 `COMMIT=<40-hex>`。**禁止**在任何分支用 `git log` 反推。已知 pinned 实例：`EVIDENCE_ISSUE=3128` → `9608badb248484717b1a0a7645178e521b3028e9`；`ISSUE_OVERRIDE=2657` → `675470c1947ee8ecde0c7000592e40a3123e4349`；`--issue 2749` → `758edf060cea7eadb0377733777a83bab2863c2a`。对应 R3 诊断 token `OVERRIDE_PIN_RESOLUTION=1`（附加诊断，不改变 Evidence Contract 要求的 6 个 token 集）。
- 自动改写模板（保留变量名 / 环境覆盖 / 后续判定逻辑一字不改；只删该行 `git log`）：
  - 标准 latest 单行 `VAR="$(git log …)"` 或 `VAR="${OTHER:-$(git log …)}"` / `if [ -z "${VAR:-}" ]; then VAR="$(git log …)"; fi` → `# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。` + `FIX_COMMIT_PIN="<pin>"` + `VAR="${VAR:-$FIX_COMMIT_PIN}"`（原本有 `export VAR` 则保留 export 并把 `export VAR="${VAR:-HEAD}"` 替换为 `export VAR="${VAR:-$FIX_COMMIT_PIN}"`）+ `git rev-parse --verify "${VAR}^{commit}" >/dev/null 2>&1 || { echo "ERROR: VAR not resolvable: $VAR" >&2; exit 2; }`；`FIX_SHA="${FIX_COMMIT:-$(git log …)}"` 改为 `FIX_SHA="${FIX_COMMIT:-$FIX_COMMIT_PIN}"`。
  - first-fix 主引用（2579/2586/2703/2747/3195 等）：同样声明 `FIX_COMMIT_PIN="<provenance>"`（满足守卫基线校验）并声明 `FIX_FIRST_PIN="<frozen>"`；原 `FIX_REF`/`FIX_COMMIT`/`ref` 改为由 `FIX_FIRST_PIN` 取值，保留 `if [ -z ... ]` 或 `${VAR:-…}` 覆盖语义；加同样 `git rev-parse --verify` 自检。
  - 每个文件**必须**显式声明 `FIX_COMMIT_PIN="<40hex>"`（= 基线众数；2552 = 人工依据值），即使该文件真正消费的是 `FIX_FIRST_PIN` / `FIRST_ISSUE_PIN` / `LEGACY_COMMIT_PIN` / `FIXTURE_ADD_PIN`（防止改写常量名绕过守卫基线检查）。
  - 2579 额外：`DOC_COMMIT`/`CODE_COMMIT` 改用 `git show -s --format=%ct "$DOC_COMMIT_PIN"` / `"$FIX_COMMIT_PIN"`；3339 额外：`FIX_REF` 默认值设为 `$FIX_COMMIT_PIN`，`ANCHOR` 使用 `${FIX_REF:-$FIX_COMMIT_PIN}`。
  - 不支持/未知形状 → 输出 `UNSUPPORTED_SHAPE` 进人工清单，原行不动。
- `--apply` 行为：仅改写可判定条目；若仍存在 `BASELINE_AMBIGUOUS`/`UNSUPPORTED_SHAPE` 人工条目则以 exit 3 输出清单并**不触碰**这些文件；对已无残余非豁免反推的 allowlist 条目从清单删除（`--extra` 路径不进入 allowlist）；重写头注 `# baseline_count: <剩余条数>`（其余注释逐字保留）；无残留条目时文件仅剩头注且 `# baseline_count: 0`。重复 `--apply` 幂等（0 改写、exit 0）。
- `--list` 输出摘要可供 `/work` 记入证据：`SCOPE=<n> DERIVE_LINES=<n> PINABLE=<n> MANUAL=<n> BASELINE_AMBIGUOUS=<n> UNSUPPORTED=<n>`，人工行 `BASELINE_AMBIGUOUS <path> reason=no_provenance|tied_mode`（Rev 4 预期 `SCOPE=198 DERIVE_LINES=216 PINABLE=197 MANUAL=1`）。

**P1 一次性改写 198 个 `scripts/verify-*.sh`（只换引用来源）**

- `/work` 先跑 `bash scripts/pin-evidence-runners.sh --list --extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh` 记录基线（应得 198 / 216 / 197 PINABLE / 1 MANUAL(2552 no_provenance) / 0 tied / 0 unsupported）；再跑 `--apply --extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh` 自动改写 197 个可判定 runner（删除对应 215 行反推；2552 暂留；5 个 extra runner 在本轮 pin 但**不加入 allowlist**）；随后按上表人工改写 `scripts/verify-2552.sh`（模板同标准单行：`FIX_COMMIT_PIN="b31e7815…"` + `FIX_SHA="${FIX_COMMIT:-$FIX_COMMIT_PIN}"` + 自检；不改任何断言），再跑一次 `--apply --extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh` 清掉 2552 的 allowlist 条目（或确认工具在无残余反推时已可清零清单）。
- 每个 runner 的业务 token / 期望值 / `heavy()` 形态 / 锁实参 / 调用点 / 夹具全部不改；仅删除 `git log` 反推行、加入常量与自检行。
- 198 个范围以 `### Files` 逐一声明为准；不得触碰 `verify-3433.sh`（marker 豁免保留）、`verify-3437.sh`、`verify-3481.sh` 或任何不在 scope 的 runner。

**P2 清空 `scripts/evidence-pins-allowlist.txt`**

- 最终只保留原头注（注释行逐字保留，`# baseline_count: 193` 改为 `# baseline_count: 0`；首个头注中过时的 drained 文案可按实际改为单批收敛说明，但**不得**改变 allowlist 语义或加入新行）。无 runner 数据行。
- **不得**改 `scripts/check-evidence-pins.sh` 的判定规则 / 输出 token / 退出码。

**P3 新增 `scripts/tests/test_pin_evidence_runners.sh` 与 `scripts/verify-3436.sh`**

- `scripts/tests/test_pin_evidence_runners.sh`：用 `mktemp -d`（项目 `tmp` 下）构造独立 fixture（fake root 含 `scripts/verify-*.sh` + `docs/evidence/<N>` + allowlist），断言工具规则（不触碰真实仓库）：
  1. `FIXTURE_TIE_AMBIGUOUS=1`：两 commit provenance 并列 → `BASELINE_AMBIGUOUS`、`--apply` 不改写该文件；
  2. `FIXTURE_NO_PROV_MANUAL=1`：无 provenance → 人工清单、不猜、不改写；
  3. `FIXTURE_INSERTS_PIN=1`：标准 latest 单行 → 写入 `FIX_COMMIT_PIN` + 变量消费 + `git rev-parse --verify` 自检、删除 `git log`；
  4. `FIXTURE_PRESERVES_FIRST=1`：first-fix selector → `FIX_COMMIT_PIN`=众数 且实际变量用冻结的 `FIX_FIRST_PIN`（语义保持）；
  5. `FIXTURE_DRY_RUN_NO_WRITE=1`：`--list` 不改 fixture 文件（hash 不变）；
  6. `FIXTURE_IDEMPOTENT=1`：连续两次 `--apply` 第二次 0 改写、allowlist 只降不增、头注 count 同步；
  7. `FIXTURE_UNSUPPORTED_MANUAL=1`：未知反推形状 → `UNSUPPORTED_SHAPE` 不改写；
  8. `FIXTURE_ALLOWLIST_PRUNE=1`：pin 后条目从 allowlist 删除、`# baseline_count` 归零；
  9. `FIXTURE_PATH_REF=1`（Rev 5 补充）：path selector 的 `--ref` 指向 path 出现前的提交时必须 `path_unresolved` 且不改写；指向有效 ref 时冻结 `LEGACY_COMMIT_PIN=c_add`（验证 `--ref` 作为 revision 位于 `--` 之前，而非 pathspec）。
- `scripts/verify-3436.sh`：`#!/usr/bin/env bash`、`set -uo pipefail`、`MODE` 仅接受 `r1..r7`（非法 exit 2）、`. "$REPO/scripts/verify-lib.sh"`（满足 `test_verify_runners_use_lib.sh`）、`PLAN="$REPO/docs/evidence/3436/plan.md"`、`FAILED=0`/`want`/`emit` 包装 `verify_lib_emit`、每 mode 首行 `verify_lib_provenance 3436`、末行 `verify_lib_finish 3436 --plan "$PLAN"`。
- `verify-3436.sh` 内嵌冻结 **SCOPE 数组 = 本计划 Files 的 198 个 runner 路径（含 `verify-3492.sh`、`verify-3528.sh`、`verify-3519.sh`、`verify-3157.sh`、`verify-2995.sh`）**（不依赖已被清空的 allowlist，不用 `git log` 反推自己的 scope）；检测 derive 时复用 `check-evidence-pins.sh --list` 或在脚本内用拆分变量构造模式串；**`verify-3436.sh` 自身不得出现会命中验收 grep 的单行 `git log` + `--grep=`/`--format=%H -- ` 字面串**（否则验收 `git grep` 计数会变成 2）。
- 各 mode 断言 token（Evidence Contract 要求的 token 与期望值逐字一致；Rev 5 允许的附加诊断 token `OVERRIDE_PIN_RESOLUTION=1`（r3）与 `FIXTURE_PATH_REF=1`（r4）不进入合同 token 集）：
  - `r1`：`GUARD_PASS=1`、`ALLOWLISTED=0`、`ALLOWLIST_BASELINE=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`ALLOWLIST_RUNNER_LINES=0`、`DERIVE_FILES_WORKTREE=1`、`DERIVE_EXEMPT_FILES=1`。
  - `r2`：`SCOPE_TOTAL=198`、`PIN_CONST_DEFINED=198`、`BASELINE_MATCH=198`、`PIN_RESOLVABLE=198`、`PIN_ANCESTOR=198`、`MANUAL_PIN_BASIS_RECORDED=1`、`BASELINE_SOURCE_PROVENANCE=197`、`BASELINE_SOURCE_MANUAL=1`、`MULTI_PROVENANCE_MODE_UNIQUE=8`、`AMBIGUOUS_TIED=0`、`EXTRA_PIN_CONSTANTS_RESOLVABLE=1`。
  - `r3`：`SCOPE_TOTAL=198`、`SEMANTIC_PIN_CONSUMED=198`、`VERIFY_SELF_CHECK=198`、`RESIDUAL_DERIVE_LINES_IN_SCOPE=0`、`ALLOWLIST_RUNNER_LINES=0`、`ALLOWLIST_BASELINE_COUNT=0`。
  - `r4`：`TOOL_SELFTEST_EXIT=0`、`FIXTURE_TIE_AMBIGUOUS=1`、`FIXTURE_NO_PROV_MANUAL=1`、`FIXTURE_INSERTS_PIN=1`、`FIXTURE_PRESERVES_FIRST=1`、`FIXTURE_DRY_RUN_NO_WRITE=1`、`FIXTURE_IDEMPOTENT=1`、`FIXTURE_UNSUPPORTED_MANUAL=1`、`FIXTURE_ALLOWLIST_PRUNE=1`。
  - `r5`：`BASH_N_TOTAL=201`（198 runner + pin 工具 + 自测 + `verify-3436.sh`）、`BASH_N_FAIL=0`。
  - `r6`：`SCOPE_RUNNERS_CHANGED=198`、`OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED=0`、`NEW_RUNNER_ADDED=1`、`ASSERTION_LINES_CHANGED=0`、`PRODUCT_DIFF_FILES=0`。
  - `r7`：`DRIFT_PAIRS_CONFIRMED=2`、`DRIFT_3361_SUBJECT_OWN=1`、`DRIFT_3389_SUBJECT_OWN=1`、`DRIFT_3361_LEGACY_NOT_OWN=1`、`DRIFT_3389_LEGACY_NOT_OWN=1`、`MANUAL_RUNNERS=1`、`MANUAL_2552_PIN_MATCH=1`、`MANUAL_2552_EVIDENCE_MATCH=1`、`AMBIGUOUS_RUNNERS=0`。

**P4 证据生成（fix commit 之后、干净 worktree）**

- 产物：`docs/evidence/3436/R1-guard-zero.txt`、`R2-pin-baseline.txt`、`R3-pin-wiring.txt`、`R4-tool-selftest.txt`、`R5-bash-n.txt`、`R6-token-invariance.txt`、`R7-drift-manual.txt`、`evidence.json`、`pre-ready-3436.json`、`work-summary.md`、`changed-files.txt`、`plan.md`（均位于 `docs/evidence/3436/`）；`changed-files.txt` 列出全部 198 runner + 4 个脚本/清单 + 证据文件；`plan.md` 为本计划快照。
- 生成顺序（同 #3437 DL-8）：先各跑一次 `r1..r7` 产出全部 artifact；再按 `r4 → r5 → r6 → r7 → r3 → r2 → r1` 复跑一轮，使每份产物末行均为 `RESULT: PASS`（`verify_lib_finish` 对账要求 7 行齐备）。
- `evidence.json` 每行 command/assert/expected/negative/artifacts 与本计划逐字匹配，`dirty=false`，`commit` = 本单 fix commit，`checks_applied` 包含 baseline 三模块 + 实际读取的 `contract-check` / `external-api-check`。
- `pre-ready-check.sh 3436 --summary-file docs/evidence/3436/work-summary.md --changed-files docs/evidence/3436/changed-files.txt --evidence-file docs/evidence/3436/evidence.json --report docs/evidence/3436/pre-ready-3436.json` → `RESULT: PASS`，报告提交入库。
- **Rev 5 计划更新后的快照/哈希同步**：`/work` 先用 `bash scripts/plan-source.sh --issue 3436 --fresh` 将 `docs/evidence/3436/plan.md` 刷新为 Rev 5 Accepted Plan 注释全文（`plan_sha256` 随之更新），再在现有正确实现（`verify-3255.sh` 的 `b3c04472…`、`verify-3339.sh` 的 `fe6ab86b…` 及其余 198 个 runner）上按上述顺序重跑 r1..r7 与 `pre-ready-check.sh`，使 `evidence.json` / `pre-ready-3436.json` 的 `plan_sha256` 与 Rev 5 一致；不改变任何 Evidence Contract 行的 command/assert/expected/negative，不回退任何已正确的 pin 值。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫五项全零 + allowlist 清空 + 反推命中降至 1 文件：`ALLOWLISTED=0`、`ALLOWLIST_BASELINE=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`GUARD_PASS=1`、`ALLOWLIST_RUNNER_LINES=0`、`DERIVE_FILES_WORKTREE=1`（仅 `verify-3433`）、`DERIVE_EXEMPT_FILES=1` | `scripts/verify-3436.sh`、`scripts/evidence-pins-allowlist.txt` | `bash scripts/verify-3436.sh r1` | 干净 worktree，fix commit 之后 | 宿主 shell（无 UI） | `ALLOWLISTED=0`、`ALLOWLIST_BASELINE=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`GUARD_PASS=1`、`ALLOWLIST_RUNNER_LINES=0`、`DERIVE_FILES_WORKTREE=1`、`DERIVE_EXEMPT_FILES=1`、末行 `RESULT: PASS` | `docs/evidence/3436/R1-guard-zero.txt` |
| R2 198 个 runner 的 `FIX_COMMIT_PIN` 与自身证据基线/人工依据一致、可解析、为 HEAD 祖先；197 provenance + 1 manual(2552) + 8 multi-mode unique + 0 tied ambiguous；额外语义 pin 常量全部可解析（含 `verify-3492` 的 `FIX_FIRST_PIN`） | `scripts/verify-3436.sh`、198 个 scope runner | `bash scripts/verify-3436.sh r2` | 同上 | 宿主 shell（无 UI） | `SCOPE_TOTAL=198`、`PIN_CONST_DEFINED=198`、`BASELINE_MATCH=198`、`PIN_RESOLVABLE=198`、`PIN_ANCESTOR=198`、`MANUAL_PIN_BASIS_RECORDED=1`、`BASELINE_SOURCE_PROVENANCE=197`、`BASELINE_SOURCE_MANUAL=1`、`MULTI_PROVENANCE_MODE_UNIQUE=8`、`AMBIGUOUS_TIED=0`、`EXTRA_PIN_CONSTANTS_RESOLVABLE=1` | `docs/evidence/3436/R2-pin-baseline.txt` |
| R3 反推接线清零：198 个文件均声明 `FIX_COMMIT_PIN`、主/语义 pin 被实际消费、有 `git rev-parse --verify` 自检；scope 内残余反推行 0；allowlist 头注 count=0 且无 runner 行 | `scripts/verify-3436.sh`、198 个 scope runner、`scripts/evidence-pins-allowlist.txt` | `bash scripts/verify-3436.sh r3` | 同上 | 宿主 shell（无 UI） | `SCOPE_TOTAL=198`、`SEMANTIC_PIN_CONSUMED=198`、`VERIFY_SELF_CHECK=198`、`RESIDUAL_DERIVE_LINES_IN_SCOPE=0`、`ALLOWLIST_RUNNER_LINES=0`、`ALLOWLIST_BASELINE_COUNT=0` | `docs/evidence/3436/R3-pin-wiring.txt` |
| R4 pin 工具可证伪自测：并列众数/无 provenance 进人工清单且不改写；标准 pin 写入；first-fix 语义保留；dry-run 不写；幂等；未知形状人工；allowlist 剪枝归零 | `scripts/pin-evidence-runners.sh`、`scripts/tests/test_pin_evidence_runners.sh`、`scripts/verify-3436.sh` | `bash scripts/verify-3436.sh r4` | 同上（fixture 在仓库 `tmp/` 下临时目录） | 宿主 shell（无 UI） | `TOOL_SELFTEST_EXIT=0`、`FIXTURE_TIE_AMBIGUOUS=1`、`FIXTURE_NO_PROV_MANUAL=1`、`FIXTURE_INSERTS_PIN=1`、`FIXTURE_PRESERVES_FIRST=1`、`FIXTURE_DRY_RUN_NO_WRITE=1`、`FIXTURE_IDEMPOTENT=1`、`FIXTURE_UNSUPPORTED_MANUAL=1`、`FIXTURE_ALLOWLIST_PRUNE=1` | `docs/evidence/3436/R4-tool-selftest.txt` |
| R5 语法自检：198 个 runner + 工具 + 自测 + `verify-3436.sh` = 201 个 shell 文件 `bash -n` 全通过 | 201 个 shell 脚本 | `bash scripts/verify-3436.sh r5` | 同上 | 宿主 shell（无 UI） | `BASH_N_TOTAL=201`、`BASH_N_FAIL=0` | `docs/evidence/3436/R5-bash-n.txt` |
| R6 范围与 token 守恒：仅改 198 个 scope runner + 新增 `verify-3436.sh`；scope 外既有 runner 改动 0；既有断言/token 行改动 0；零产品改动（backend/frontend-pc/frontend-mobile/docs/spec） | 仓库工作树与合并基线差异 | `bash scripts/verify-3436.sh r6` | 同上 | 宿主 shell（无 UI） | `SCOPE_RUNNERS_CHANGED=198`、`OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED=0`、`NEW_RUNNER_ADDED=1`、`ASSERTION_LINES_CHANGED=0`、`PRODUCT_DIFF_FILES=0` | `docs/evidence/3436/R6-token-invariance.txt` |
| R7 漂移与人工清单确认：两例漂移 #3361/#3389 pin 正确且 subject 指向本单、legacy 反推值指向别单；人工清单 1 项 2552 的 pin 与文档化依据一致；并列 ambiguous=0 | `scripts/verify-3436.sh`、`scripts/verify-2552.sh` | `bash scripts/verify-3436.sh r7` | 同上（只用不可变常量/文档读取） | 宿主 shell（无 UI） | `DRIFT_PAIRS_CONFIRMED=2`、`DRIFT_3361_SUBJECT_OWN=1`、`DRIFT_3389_SUBJECT_OWN=1`、`DRIFT_3361_LEGACY_NOT_OWN=1`、`DRIFT_3389_LEGACY_NOT_OWN=1`、`MANUAL_RUNNERS=1`、`MANUAL_2552_PIN_MATCH=1`、`AMBIGUOUS_RUNNERS=0` | `docs/evidence/3436/R7-drift-manual.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 真实仓库（fix commit 后）：198 个已 pin scope runner、allowlist 清空、`verify-3433.sh` 2 行 marker 豁免 | `bash scripts/verify-3436.sh r1` | `docs/evidence/3436/R1-guard-zero.txt` | `GUARD_PASS=1`；`ALLOWLISTED=0`；`ALLOWLIST_BASELINE=0`；`DERIVE_VIOLATIONS=0`；`ALLOWLIST_STALE=0`；`ALLOWLIST_GROWTH=0`；`BASELINE_MISMATCH=0`；`PIN_UNRESOLVED=0`；`ALLOWLIST_RUNNER_LINES=0`；`DERIVE_FILES_WORKTREE=1`；`DERIVE_EXEMPT_FILES=1`；末行 `RESULT: PASS` | 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` 大于 0；allowlist 残留 runner 行 → `ALLOWLIST_RUNNER_LINES` 大于 0 或 `ALLOWLISTED` 大于 0；往 allowlist 追加 → `ALLOWLIST_GROWTH` 大于 0；误改 `verify-3433` marker → `DERIVE_FILES_WORKTREE` 仍为 1 但 `DERIVE_EXEMPT_FILES` 变 0 或 guard 报违规；新增另一文件含反推 → `DERIVE_FILES_WORKTREE` 大于 1 |
| R2 | 198 个 scope runner（含 `verify-3492.sh`、`verify-3528.sh`、`verify-3519.sh`、`verify-3157.sh`、`verify-2995.sh`）+ 197 个 `docs/evidence/<N>/` provenance 众数 + 2552 证据依据（`docs/evidence/2552/evidence.json`、`pre-ready-2552.json`、R*.txt 首行短码） | `bash scripts/verify-3436.sh r2` | `docs/evidence/3436/R2-pin-baseline.txt` | `SCOPE_TOTAL=198`；`PIN_CONST_DEFINED=198`；`BASELINE_MATCH=198`；`PIN_RESOLVABLE=198`；`PIN_ANCESTOR=198`；`MANUAL_PIN_BASIS_RECORDED=1`；`BASELINE_SOURCE_PROVENANCE=197`；`BASELINE_SOURCE_MANUAL=1`；`MULTI_PROVENANCE_MODE_UNIQUE=8`；`AMBIGUOUS_TIED=0`；`EXTRA_PIN_CONSTANTS_RESOLVABLE=1` | 某 pin 改成基线外的 40-hex → `BASELINE_MATCH` 小于 198；改成不存在 sha → `PIN_RESOLVABLE` 小于 198；改成非祖先提交 → `PIN_ANCESTOR` 小于 198；漏写某文件的 `FIX_COMMIT_PIN` → `PIN_CONST_DEFINED` 小于 198；把 2552 pin 改为猜测值 → `BASELINE_MATCH` / `MANUAL_PIN_BASIS_RECORDED` 失败 |
| R3 | 198 个已改写 runner（标准 latest / first-fix / 多行 / path / `%ct` 形状）+ 清空后的 allowlist | `bash scripts/verify-3436.sh r3` | `docs/evidence/3436/R3-pin-wiring.txt` | `SCOPE_TOTAL=198`；`SEMANTIC_PIN_CONSUMED=198`；`VERIFY_SELF_CHECK=198`；`RESIDUAL_DERIVE_LINES_IN_SCOPE=0`；`ALLOWLIST_RUNNER_LINES=0`；`ALLOWLIST_BASELINE_COUNT=0` | 只定义常量不消费（原 `git log` 仍在）→ `SEMANTIC_PIN_CONSUMED` 小于 198 且 `RESIDUAL_DERIVE_LINES_IN_SCOPE` 大于 0；漏写自检 → `VERIFY_SELF_CHECK` 小于 198；allowlist 留 1 行或头注非 0 → 对应 token 失败 |
| R4 | `scripts/tests/test_pin_evidence_runners.sh` 的 8 个独立 fixture 场景 | `bash scripts/verify-3436.sh r4` | `docs/evidence/3436/R4-tool-selftest.txt` | `TOOL_SELFTEST_EXIT=0`；`FIXTURE_TIE_AMBIGUOUS=1`；`FIXTURE_NO_PROV_MANUAL=1`；`FIXTURE_INSERTS_PIN=1`；`FIXTURE_PRESERVES_FIRST=1`；`FIXTURE_DRY_RUN_NO_WRITE=1`；`FIXTURE_IDEMPOTENT=1`；`FIXTURE_UNSUPPORTED_MANUAL=1`；`FIXTURE_ALLOWLIST_PRUNE=1` | 工具对并列众数猜一个 pin → `FIXTURE_TIE_AMBIGUOUS` 变 0 且自测 exit 非 0；对无 provenance 猜 pin → `FIXTURE_NO_PROV_MANUAL` 变 0；first-fix 写成主 pin → `FIXTURE_PRESERVES_FIRST` 变 0；`--list` 写文件 → `FIXTURE_DRY_RUN_NO_WRITE` 变 0；重复 apply 再改文件 → `FIXTURE_IDEMPOTENT` 变 0 |
| R5 | 198 个 scope runner + `scripts/pin-evidence-runners.sh` + `scripts/tests/test_pin_evidence_runners.sh` + `scripts/verify-3436.sh` | `bash scripts/verify-3436.sh r5` | `docs/evidence/3436/R5-bash-n.txt` | `BASH_N_TOTAL=201`；`BASH_N_FAIL=0` | 任一脚本语法残缺 → `BASH_N_FAIL` 大于 0；漏跑某个改动文件 → `BASH_N_TOTAL` 小于 201 |
| R6 | 工作树 + `origin/develop` 基线（198 scope runner + 新增 `verify-3436.sh`） | `bash scripts/verify-3436.sh r6` | `docs/evidence/3436/R6-token-invariance.txt` | `SCOPE_RUNNERS_CHANGED=198`；`OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED=0`；`NEW_RUNNER_ADDED=1`；`ASSERTION_LINES_CHANGED=0`；`PRODUCT_DIFF_FILES=0` | 改了 scope 外既有 runner（如 `verify-3433.sh`）→ `OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED` 大于 0；改动断言/期望值行 → `ASSERTION_LINES_CHANGED` 大于 0；夹带 `backend/` 或前端改动 → `PRODUCT_DIFF_FILES` 大于 0；少改某个 scope runner → `SCOPE_RUNNERS_CHANGED` 小于 198 |
| R7 | 固定常量（#3361 pin `750123f8…` / legacy `85b29616…`；#3389 pin `774e1945…` / legacy `0be2a33c…`）+ 2552 依据文件（R*.txt / evidence.json / pre-ready） | `bash scripts/verify-3436.sh r7` | `docs/evidence/3436/R7-drift-manual.txt` | `DRIFT_PAIRS_CONFIRMED=2`；`DRIFT_3361_SUBJECT_OWN=1`；`DRIFT_3389_SUBJECT_OWN=1`；`DRIFT_3361_LEGACY_NOT_OWN=1`；`DRIFT_3389_LEGACY_NOT_OWN=1`；`MANUAL_RUNNERS=1`；`MANUAL_2552_PIN_MATCH=1`；`MANUAL_2552_EVIDENCE_MATCH=1`；`AMBIGUOUS_RUNNERS=0` | 把 #3361 pin 改成 legacy 值 → `DRIFT_3361_SUBJECT_OWN` 变 0 且 `DRIFT_3361_LEGACY_NOT_OWN` 变 0；把 #3389 pin 改成 legacy 值 → 同理；2552 pin 与 evidence.json 不一致 → `MANUAL_2552_PIN_MATCH` / `MANUAL_2552_EVIDENCE_MATCH` 变 0 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3436` 打印）；`dirty=true` 即证据无效，必须在 fix commit 之后、干净树上重跑。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；`verify_lib_finish 3436` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：守卫/allowlist 清零与反推文件数只由 R1 承担；198 pin 基线/人工依据/多值确认只由 R2 承担；接线与残余反推只由 R3 承担；工具可证伪性只由 R4 承担；语法只由 R5 承担；范围/token 守恒与零产品改动只由 R6 承担；漂移两例与人工清单确认只由 R7 承担（不复用同一份证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或行级命令含无 `-run` 的 `go test` → pre-ready P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

## Input Truth & Tool Preflight

- **Source of truth**：`scripts/evidence-pins-allowlist.txt`（193 条）+ Rev 4 `--extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh` 为 scope（共 198 个 runner / 216 行）；`docs/evidence/<N>/` 中 `^# build=[^ ]+ # commit=[0-9a-f]{40}` 为唯一主 pin 权威；`scripts/check-evidence-pins.sh` 的判定与输出字段为守卫口径；`scripts/evidence-pins-allowlist.txt` 头注 `# baseline_count` 为 ratchet 计数。当前基线 `origin/develop` @ `11b3a4102` 已实测：allowlist 193 条 + 5 个 extra（`verify-3492.sh` 3 行、`verify-3528.sh`/`verify-3519.sh`/`verify-3157.sh`/`verify-2995.sh` 各 1 行）/ 216 行 / 199 命中文件（193 allowlist + 5 extra + `verify-3433.sh`）；守卫因 5 个未 pin runner 暂为 FAIL。
- **差异核对**：198 个路径/216 行、197 provenance + 1 manual、8 多值众数唯一、7 空 select、1 漂移（3093）、0 并列；两条 path pin 按 selector 语义更正为 `verify-3255.sh LEGACY_COMMIT_PIN=b3c04472…` 与 `verify-3339.sh FIXTURE_ADD_PIN=fe6ab86b…`（非 latest-touch）；跨单复用变量（`EVIDENCE_ISSUE` / `ISSUE_OVERRIDE` / `--issue`）走 pinned `evidence.json` commit 解析（默认 `FIX_COMMIT_PIN`），无 `git log` 反推；新增 `verify-3492.sh`（4 个 `fix(issue-3492)` 提交，latest `61bcccacd` == provenance 众数，first `b57c12b40`）已纳入 Rev 2；新增 `verify-3528.sh`（2 个 `fix(issue-3528)` 提交，latest `057f0f030` == provenance 众数）已纳入 Rev 3；Rev 4 新增 `verify-3519.sh`（3 个 `fix(issue-3519)` 提交，latest `aca8759e` == provenance 众数；escalation 记录的 `13a8f1ef` 为其祖先）、`verify-3157.sh`（latest `cda76933` == provenance 众数）、`verify-2995.sh`（latest `2f422cc2` == provenance 众数）；与 Issue 正文/Owner 评论的 208 差异已用 #3437 合入事实解释（15 + 193 = 208，且 #3437 另 pin `verify-3481.sh`；3492/3528/3519/3157/2995 为 plan_gap 扩展）。
- **损坏输入拒绝规则**：allowlist 缺 `# baseline_count` → 工具 exit 2；`--extra` 路径不存在 → exit 2；runner 文件名无法解析 issue 号 → `UNSUPPORTED_SHAPE` 人工清单不写；provenance 0 命中或并列众数 → `BASELINE_AMBIGUOUS` 人工清单不写；shape 不在支持表 → 不改写；`--apply` 遇到人工条目 exit 3 且不触碰这些文件。**禁止**用「当前反推值」或「最新改动该文件的提交」替代基线（2552 的当前反推值仅作为与书面依据的交叉核对，不是唯一来源）。
- **工具 dry-run / 盲区**：工具默认 `--list`，必须先 dry-run 再 `--apply`；检测面与 guard 相同（仅匹配非注释行、`git log` + `--grep=`/`--format=%H -- ` 单提交选择），不匹配注释/字符串内说明；对 `--format=%ct` 与 `-- scripts/<path>` 形状用专用分支（2579/3255/3339/3195/2934/2964 已在候选表逐条确认）；`--extra scripts/verify-3492.sh --extra scripts/verify-3528.sh --extra scripts/verify-3519.sh --extra scripts/verify-3157.sh --extra scripts/verify-2995.sh` 的 latest/first-fix 形状按特殊语义 pin 表逐条确认（新增 3 个均为标准 latest-grep 单行形状，见特殊语义 pin 表）。手工步骤：2552 的唯一人工改写（按表中依据写入 pin，不由工具猜测）；`verify-3433.sh` 的 marker 豁免与 `verify-3437/3481.sh` 已 pin 不动。新增 `verify-3436.sh` 不写单行 detector 字面量，避免验收 `git grep` 自命中。

## Decision Lock

| # | 决策 | 依据 / 责任人 |
|---|---|---|
| DL-1 | **主 pin 唯一权威 = 各 runner 自己的 `docs/evidence/<N>/` provenance 40-hex commit 众数**（不取最新改文件的提交、不取 issue subject 是否含编号；3093 例外见下）；无 40-hex provenance / 并列众数 → 人工清单、禁止猜。2552 的唯一依据 = 其 7 份 R*.txt 首行短码 + `evidence.json` / `pre-ready` 全量 + `fix(issue-2552)` subject，当前反推仅交叉核对 | Architect（#3433/#3434 口径 + Owner 2026-12-15 裁定） |
| DL-2 | **行为保持优先**：其余主反推现值 == 基线（含 Rev 2 新增 `verify-3492.sh` latest `61bcccacd` == 基线；Rev 3 新增 `verify-3528.sh` latest `057f0f030` == 基线；Rev 4 新增 `verify-3519.sh` latest `aca8759e`、`verify-3157.sh` latest `cda76933`、`verify-2995.sh` latest `2f422cc2` 均 == 基线）→ pin 是引用替换；7 个空 select（2577/2677/2711/2720/2780/3080/3305）pin 后恢复可用引用；first-fix 主引用（2579/2586/2703/2747/2934/3195 及新增 3492 的两处 `first_fix`）主 pin 仍写基线但实际变量消费冻结的 `FIX_FIRST_PIN` 保持修前切片语义；3093 为修正漂移（主 `158b2f2c` vs 当前 `3ff98fbe`），first 语义 `3ff98fbe` 保留；既有断言/token/期望值**一字不改**（R6 验证） | Architect |
| DL-3 | **scope 口径（Rev 4）**：本单 scope = allowlist 的 193 个 runner + plan_gap 升级纳入的 5 个 UNPINNED_DERIVE（`scripts/verify-3492.sh`、`scripts/verify-3528.sh`、`scripts/verify-3519.sh`、`scripts/verify-3157.sh`、`scripts/verify-2995.sh`）= **198 个 runner（216 行）**；#3437 已合入 pin 的 15 个 allowlist runner + `verify-3481.sh` 不在 scope、不 revert；原 208 = 15（#3437）+ 193（本单 allowlist）；5 个 extra runner 只 pin、不写入 allowlist（不扩 allowlist）；验收 `git grep` 目标 = 1 文件（`verify-3433.sh` 2 行 marker 豁免）。若再出现新 UNPINNED_DERIVE / allowlist 或基线变化 → 不就地扩 scope，按 `root_cause: plan_gap` 回 Architect 重出 Rev | Architect（#3437 合入事实 + #3436 plan_gap 升级 + #3434 Rev 漂移先例） |
| DL-4 | **不改守卫规则与清单语义**：`scripts/check-evidence-pins.sh` 判定、token、退出码、allowlist 只减不增语义均不改；不改 `verify-3433.sh` 的 2 处 marker；不把守卫接入 pre-ready/Makefile（维持 #3434 交付形态，接入另立单） | Owner 裁定「不得改守卫规则、不得自选 pin」 |
| DL-5 | **每个 scope 文件必须显式声明 `FIX_COMMIT_PIN="<40hex>"`（= 基线/人工依据）**；语义不同的引用另用独立常量（`FIX_FIRST_PIN` / `FIRST_ISSUE_PIN` / `LEGACY_COMMIT_PIN` / `FIXTURE_ADD_PIN` / `DOC_COMMIT_PIN`），防止改名绕过守卫基线检查；first-fix 语义不得被主 pin 覆盖 | Architect（#3436 comment #3 风险 1） |
| DL-6 | **人工清单仅 1 项（2552；新增 `verify-3492.sh` / `verify-3528.sh` / `verify-3519.sh` / `verify-3157.sh` / `verify-2995.sh` 均有唯一 provenance 众数，不属人工项）**；并列 ambiguous 0；8 个多值目录众数唯一逐一记录（含 3093 的 `historical_baseline`：基线 subject 指向 issue-2827 是既有证据接受结果，`target_semantics` 只用于 pin 值，二者不在同一断言行混用）；2552 与 3093、3361/3389 的确认写入 R2/R7 证据 | Architect |
| DL-7 | **不跑全量套件**：本单零产品代码；行级证据全静态；`go test ./...` / 全量前端构建由 Gate-Board #2450（`OPEN` + `type:batch`）承担（`### Gate Scope`） | `#2651` 吞吐规则 |
| DL-8 | **证据生成顺序**：先各跑一次 `r1..r7` 产出 7 份 artifact，再按 `r4 → r5 → r6 → r7 → r3 → r2 → r1` 复跑一轮，使每份产物末行均为 `RESULT: PASS`（`verify_lib_finish` 首轮会因其余行未齐短暂 FAIL，属预期） | dev |
| DL-9 | `WARN:CHECK_UNKNOWN_TAG status:todo` / `followup:acceptance` / `scripts` / `evidence` 不映射检查模块，不改 `prompts/checks/index.tsv` | Architect |
| DL-10 | **不重写历史证据**：`docs/evidence/<N>/`（其他 Issue 的既有产物）不重写；`docs/evidence/3436/*` 为本单新增证据；`plan.md` 由 `/work` 写入并纳入 changed-files | Architect |
| DL-11 | **不重写 #3437/#3434 已落地文件**（除本单 198 scope 外）；`verify-3437.sh` / `verify-3481.sh` / `verify-3433.sh` 不改；不把新工具接入 guard 扫描面之外的审核规则 | Architect |
| DL-12 | **零核心文档口径变更**：本单只改 evidence runner 基建与 pin 工具，不改 `AGENTS.md` / 核心文档，**不需要 `## Core Update`** | Architect |
| DL-13 | **Token/台账**：R1–R7 的 token 唯一来源为本计划 Evidence Contract；`verify-3436.sh` source `scripts/verify-lib.sh` 并 `verify_lib_finish 3436`；evidence.json `dirty=false`、`commit` = fix commit、`checks_applied` 含 baseline 三模块 + contract-check/external-api-check | Architect（#3046） |
| DL-14 | **verify-3519.sh pin 口径确认**：主 pin = provenance 众数 `aca8759e415a59b3fbb690ac8bae1b563962f05e`（6/6 条 R 产物 + `evidence.json`/`pre-ready-3519.json` 同值），亦等于当前 `origin/develop` @ `11b3a4102` 上 `git log --grep="^fix(issue-3519)" -1` 的返回值；`13a8f1ef02139ec8337dd89a4ba9f4d2c2d2b210` 为同一 issue 的更早祖先提交，不采用；不属漂移/人工清单 | Architect（回应 escalation #13 的口径确认请求） |
| DL-15 | **path selector 的 pin 口径（Rev 5 更正）**：path selector 在 `--ref` 上的 git 调用必须是 `git log --format=%H [--diff-filter=A] <ref> -- <path>`（`--ref` 位于 `--` 之前，作为 revision 而非 pathspec）；`<ref>` 上 path 不可解析 → `path_unresolved` 进人工清单不改写；有效 ref 按原始 selector 语义（`--reverse \| head -1` 取最早触及；`--diff-filter=A \| tail -1` 取新增）冻结。据此 `verify-3255.sh` 的 `LEGACY_COMMIT_PIN=b3c04472778a4550e68c92e169003294e0796443`（非 latest-touch `69e8b11f…`）、`verify-3339.sh` 的 `FIXTURE_ADD_PIN=fe6ab86b6ae53968400a1fe2b3526505c3f8951d`（非 latest-touch `8049ee40…`）；已实现值与证据一致，不得回退 | Architect（Round 2 审计 Bug 3 + escalation #17） |
| DL-16 | **跨单复用变量 pinned 解析（Rev 5 登记）**：`EVIDENCE_ISSUE`（`verify-2771.sh`）/ `ISSUE_OVERRIDE`（`verify-2647.sh`、`verify-2653.sh`、`verify-2657.sh`）/ `--issue`（`verify-2743.sh`、`verify-2755.sh`、`verify-2766.sh`、`verify-2866.sh`）在目标 issue 为默认 issue 时用 `FIX_COMMIT_PIN`；目标 issue 非默认时读 `docs/evidence/<N>/evidence.json` 的 pinned `"commit"`，缺失时显式 exit 2 并提示 `COMMIT=<40-hex>`；任何分支禁止 `git log` 运行时反推。已确认实例：`3128→9608badb…`、`2657→675470c1…`、`2749→758edf06…` | Architect（Round 2 审计 Bug 1 + escalation #17） |
| DL-17 | **Rev 5 不改变冻结合同面**：`## Verification Matrix`、`## Evidence Contract`（R1–R7 的 token 集/断言/期望值/负例）、`## G0 Golden Acceptance`、`### Files` 与 scope（198 runner）与 Rev 4 完全一致；不得以 Rev 5 名义新增合同行/改 token/改 scope；`OVERRIDE_PIN_RESOLUTION=1` 与 `FIXTURE_PATH_REF=1` 仅作附加诊断 token，不进入合同 | Architect（escalation #17 plan_delta 边界） |

## Out of Scope

- 不收敛 198 个 scope 之外的 runner（`verify-3433.sh` marker 豁免保留；`verify-3437.sh` / `verify-3481.sh` 与 #3434 已 pin 的 51 个不动）；不 revert #3437 已合入 pin。
- 不改 `scripts/check-evidence-pins.sh` 的判定规则/输出/退出码；不改 allowlist 只减不增语义；不新增 allowlist 条目；不改 `verify-3433.sh` 的 2 处 marker。
- 不重写任何既有 `docs/evidence/<N>/`（其他 Issue 的已验收产物）；只新增 `docs/evidence/3436/*`。
- 不改任何 runner 的业务 token、期望值、`heavy()`/锁/夹具/调用点；只换 fix/first-fix/doc/path 引用来源。
- 不改产品代码（`backend/**`、`frontend-pc/**`、`frontend-mobile/**`）与规格文档（`docs/spec/**`）。
- 不改 `AGENTS.md` 与其他核心文档（无需 `## Core Update`）。
- 不把守卫或新 pin 工具接入 `pre-ready-check.sh` / `Makefile` / CI（DL-4）。
- 不跑全量 `go test ./...`、全量 `npm run build`、`build:weapp`、`npm run smoke`（Gate-Board #2450，DL-7）。
- 不做真机/预生产回执：本单无用户面变化。

### Workload

- Size: L
- Basis: 198 个 runner（216 行反推）的一次性同形引用替换 + 1 个新确定性工具 + 1 个独立 fixture 自测 + 1 个 7-mode 静态证据 runner + allowlist 193→0 + 7 条证据行 + 12 份簿记/证据文件；零产品代码、零 migration、零 API 契约、零跨仓依赖、零重命令
- Confidence: high（198 个文件/216 行已逐行分类；197 个 provenance 众数均已核为唯一且可解析的 `origin/develop` 祖先；唯一人工项 2552 与 3093 漂移/两例既有漂移均有仓库内书面依据；工具规则与支持形状已逐类确认）

### Files（变更文件清单）

198 个 scope runner：

- `scripts/verify-2484.sh`、`scripts/verify-2485.sh`、`scripts/verify-2488.sh`、`scripts/verify-2489.sh`、`scripts/verify-2490.sh`
- `scripts/verify-2497.sh`、`scripts/verify-2502.sh`、`scripts/verify-2504.sh`、`scripts/verify-2510.sh`、`scripts/verify-2511.sh`
- `scripts/verify-2512.sh`、`scripts/verify-2515.sh`、`scripts/verify-2518.sh`、`scripts/verify-2519.sh`、`scripts/verify-2526.sh`
- `scripts/verify-2529.sh`、`scripts/verify-2532.sh`、`scripts/verify-2537.sh`、`scripts/verify-2538.sh`、`scripts/verify-2540.sh`
- `scripts/verify-2542.sh`、`scripts/verify-2552.sh`、`scripts/verify-2560.sh`、`scripts/verify-2563.sh`、`scripts/verify-2565.sh`
- `scripts/verify-2567.sh`、`scripts/verify-2575.sh`、`scripts/verify-2576.sh`、`scripts/verify-2577.sh`、`scripts/verify-2578.sh`
- `scripts/verify-2579.sh`、`scripts/verify-2581.sh`、`scripts/verify-2586.sh`、`scripts/verify-2587.sh`、`scripts/verify-2590.sh`
- `scripts/verify-2591.sh`、`scripts/verify-2592.sh`、`scripts/verify-2597.sh`、`scripts/verify-2598.sh`、`scripts/verify-2601.sh`
- `scripts/verify-2603.sh`、`scripts/verify-2604.sh`、`scripts/verify-2605.sh`、`scripts/verify-2608.sh`、`scripts/verify-2609.sh`
- `scripts/verify-2612.sh`、`scripts/verify-2615.sh`、`scripts/verify-2616.sh`、`scripts/verify-2620.sh`、`scripts/verify-2621.sh`
- `scripts/verify-2626.sh`、`scripts/verify-2634.sh`、`scripts/verify-2639.sh`、`scripts/verify-2643.sh`、`scripts/verify-2647.sh`
- `scripts/verify-2649.sh`、`scripts/verify-2653.sh`、`scripts/verify-2657.sh`、`scripts/verify-2660.sh`、`scripts/verify-2667.sh`
- `scripts/verify-2671.sh`、`scripts/verify-2674.sh`、`scripts/verify-2677.sh`、`scripts/verify-2679.sh`、`scripts/verify-2680.sh`
- `scripts/verify-2683.sh`、`scripts/verify-2686.sh`、`scripts/verify-2687.sh`、`scripts/verify-2690.sh`、`scripts/verify-2700.sh`
- `scripts/verify-2702.sh`、`scripts/verify-2703.sh`、`scripts/verify-2706.sh`、`scripts/verify-2707.sh`、`scripts/verify-2708.sh`
- `scripts/verify-2710.sh`、`scripts/verify-2711.sh`、`scripts/verify-2720.sh`、`scripts/verify-2729.sh`、`scripts/verify-2732.sh`
- `scripts/verify-2733.sh`、`scripts/verify-2734.sh`、`scripts/verify-2735.sh`、`scripts/verify-2743.sh`、`scripts/verify-2747.sh`
- `scripts/verify-2755.sh`、`scripts/verify-2763.sh`、`scripts/verify-2764.sh`、`scripts/verify-2765.sh`、`scripts/verify-2766.sh`
- `scripts/verify-2767.sh`、`scripts/verify-2769.sh`、`scripts/verify-2771.sh`、`scripts/verify-2773.sh`、`scripts/verify-2774.sh`
- `scripts/verify-2776.sh`、`scripts/verify-2777.sh`、`scripts/verify-2780.sh`、`scripts/verify-2788.sh`、`scripts/verify-2794.sh`
- `scripts/verify-2799.sh`、`scripts/verify-2800.sh`、`scripts/verify-2801.sh`、`scripts/verify-2815.sh`、`scripts/verify-2816.sh`
- `scripts/verify-2819.sh`、`scripts/verify-2827.sh`、`scripts/verify-2837.sh`、`scripts/verify-2839.sh`、`scripts/verify-2841.sh`
- `scripts/verify-2842.sh`、`scripts/verify-2849.sh`、`scripts/verify-2852.sh`、`scripts/verify-2866.sh`、`scripts/verify-2878.sh`
- `scripts/verify-2879.sh`、`scripts/verify-2880.sh`、`scripts/verify-2881.sh`、`scripts/verify-2882.sh`、`scripts/verify-2883.sh`
- `scripts/verify-2918.sh`、`scripts/verify-2934.sh`、`scripts/verify-2940.sh`、`scripts/verify-2956.sh`、`scripts/verify-2958.sh`
- `scripts/verify-2962.sh`、`scripts/verify-2963.sh`、`scripts/verify-2964.sh`、`scripts/verify-2967.sh`、`scripts/verify-2971.sh`
- `scripts/verify-2979.sh`、`scripts/verify-2980.sh`、`scripts/verify-2992.sh`、`scripts/verify-2993.sh`、`scripts/verify-2995.sh`、`scripts/verify-2998.sh`
- `scripts/verify-3004.sh`、`scripts/verify-3006.sh`、`scripts/verify-3028.sh`、`scripts/verify-3030.sh`、`scripts/verify-3031.sh`
- `scripts/verify-3042.sh`、`scripts/verify-3047.sh`、`scripts/verify-3048.sh`、`scripts/verify-3056.sh`、`scripts/verify-3059.sh`
- `scripts/verify-3061.sh`、`scripts/verify-3065.sh`、`scripts/verify-3071.sh`、`scripts/verify-3072.sh`、`scripts/verify-3073.sh`
- `scripts/verify-3080.sh`、`scripts/verify-3081.sh`、`scripts/verify-3084.sh`、`scripts/verify-3087.sh`、`scripts/verify-3089.sh`
- `scripts/verify-3090.sh`、`scripts/verify-3091.sh`、`scripts/verify-3092.sh`、`scripts/verify-3093.sh`、`scripts/verify-3105.sh`
- `scripts/verify-3108.sh`、`scripts/verify-3109.sh`、`scripts/verify-3110.sh`、`scripts/verify-3111.sh`、`scripts/verify-3121.sh`
- `scripts/verify-3123.sh`、`scripts/verify-3125.sh`、`scripts/verify-3126.sh`、`scripts/verify-3132.sh`、`scripts/verify-3157.sh`、`scripts/verify-3181.sh`
- `scripts/verify-3195.sh`、`scripts/verify-3201.sh`、`scripts/verify-3202.sh`、`scripts/verify-3204.sh`、`scripts/verify-3212.sh`
- `scripts/verify-3222.sh`、`scripts/verify-3241.sh`、`scripts/verify-3244.sh`、`scripts/verify-3245.sh`、`scripts/verify-3255.sh`
- `scripts/verify-3257.sh`、`scripts/verify-3260.sh`、`scripts/verify-3266.sh`、`scripts/verify-3267.sh`、`scripts/verify-3276.sh`
- `scripts/verify-3298.sh`、`scripts/verify-3305.sh`、`scripts/verify-3339.sh`、`scripts/verify-3340.sh`、`scripts/verify-3372.sh`
- `scripts/verify-3378.sh`、`scripts/verify-3397.sh`、`scripts/verify-3423.sh`、`scripts/verify-3492.sh`、`scripts/verify-3519.sh`、`scripts/verify-3528.sh`

新增与其它改动：

- `scripts/pin-evidence-runners.sh`
- `scripts/tests/test_pin_evidence_runners.sh`
- `scripts/verify-3436.sh`
- `scripts/evidence-pins-allowlist.txt`（删除 193 行 + `# baseline_count: 193` → `# baseline_count: 0`）

证据与簿记：

- `docs/evidence/3436/plan.md`
- `docs/evidence/3436/R1-guard-zero.txt`
- `docs/evidence/3436/R2-pin-baseline.txt`
- `docs/evidence/3436/R3-pin-wiring.txt`
- `docs/evidence/3436/R4-tool-selftest.txt`
- `docs/evidence/3436/R5-bash-n.txt`
- `docs/evidence/3436/R6-token-invariance.txt`
- `docs/evidence/3436/R7-drift-manual.txt`
- `docs/evidence/3436/evidence.json`
- `docs/evidence/3436/pre-ready-3436.json`
- `docs/evidence/3436/work-summary.md`
- `docs/evidence/3436/changed-files.txt`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3436.sh r1`（守卫/清单/反推文件数）/ `r2`（198 pin 基线）/ `r3`（接线与残余反推）/ `r4`（工具自测）/ `r5`（`bash -n`）/ `r6`（范围/token 守恒与零产品改动）/ `r7`（漂移两例与人工清单确认）。
- gate：`pre-ready-check.sh 3436 --summary-file docs/evidence/3436/work-summary.md --changed-files docs/evidence/3436/changed-files.txt --evidence-file docs/evidence/3436/evidence.json --report docs/evidence/3436/pre-ready-3436.json`
- 全量：本单零产品代码，`go build ./...` 作编译冒烟；`go test ./...` 与全量前端构建由 Gate-Board #2450 波次承担（DL-7）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3436.sh r1 > docs/evidence/3436/R1-guard-zero.txt` | `docs/evidence/3436/R1-guard-zero.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `GUARD_PASS=1`、`ALLOWLISTED=0`、`ALLOWLIST_BASELINE=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`ALLOWLIST_RUNNER_LINES=0`、`DERIVE_FILES_WORKTREE=1`、`DERIVE_EXEMPT_FILES=1` | 11 个 token 全为期望值 | 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` 大于 0；allowlist 留 runner 行 → `ALLOWLIST_RUNNER_LINES` 大于 0；追加 allowlist → `ALLOWLIST_GROWTH` 大于 0；误改 marker 或新增反推文件 → `DERIVE_EXEMPT_FILES` 或 `DERIVE_FILES_WORKTREE` 失配 | dev |
| R2 | `bash scripts/verify-3436.sh r2 > docs/evidence/3436/R2-pin-baseline.txt` | `docs/evidence/3436/R2-pin-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCOPE_TOTAL=198`、`PIN_CONST_DEFINED=198`、`BASELINE_MATCH=198`、`PIN_RESOLVABLE=198`、`PIN_ANCESTOR=198`、`MANUAL_PIN_BASIS_RECORDED=1`、`BASELINE_SOURCE_PROVENANCE=197`、`BASELINE_SOURCE_MANUAL=1`、`MULTI_PROVENANCE_MODE_UNIQUE=8`、`AMBIGUOUS_TIED=0`、`EXTRA_PIN_CONSTANTS_RESOLVABLE=1` | 11 个 token 全为期望值 | pin 与基线不符 → `BASELINE_MATCH` 小于 198；pin 不可解析 → `PIN_RESOLVABLE` 小于 198；pin 非祖先 → `PIN_ANCESTOR` 小于 198；漏 `FIX_COMMIT_PIN` → `PIN_CONST_DEFINED` 小于 198；2552 依据缺失/错误 → `MANUAL_PIN_BASIS_RECORDED` 变 0 | dev |
| R3 | `bash scripts/verify-3436.sh r3 > docs/evidence/3436/R3-pin-wiring.txt` | `docs/evidence/3436/R3-pin-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCOPE_TOTAL=198`、`SEMANTIC_PIN_CONSUMED=198`、`VERIFY_SELF_CHECK=198`、`RESIDUAL_DERIVE_LINES_IN_SCOPE=0`、`ALLOWLIST_RUNNER_LINES=0`、`ALLOWLIST_BASELINE_COUNT=0` | 6 个 token 全为期望值 | 反推未删净 → `RESIDUAL_DERIVE_LINES_IN_SCOPE` 大于 0；pin 常量未被消费 → `SEMANTIC_PIN_CONSUMED` 小于 198；缺自检 → `VERIFY_SELF_CHECK` 小于 198；allowlist 头注非 0 → `ALLOWLIST_BASELINE_COUNT` 非 0 | dev |
| R4 | `bash scripts/verify-3436.sh r4 > docs/evidence/3436/R4-tool-selftest.txt` | `docs/evidence/3436/R4-tool-selftest.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `TOOL_SELFTEST_EXIT=0`、`FIXTURE_TIE_AMBIGUOUS=1`、`FIXTURE_NO_PROV_MANUAL=1`、`FIXTURE_INSERTS_PIN=1`、`FIXTURE_PRESERVES_FIRST=1`、`FIXTURE_DRY_RUN_NO_WRITE=1`、`FIXTURE_IDEMPOTENT=1`、`FIXTURE_UNSUPPORTED_MANUAL=1`、`FIXTURE_ALLOWLIST_PRUNE=1` | 9 个 token 全为期望值 | 工具对并列/无 provenance 猜 pin 或改写 → `FIXTURE_TIE_AMBIGUOUS` / `FIXTURE_NO_PROV_MANUAL` 变 0；first-fix 语义被覆盖 → `FIXTURE_PRESERVES_FIRST` 变 0；dry-run 写文件 → `FIXTURE_DRY_RUN_NO_WRITE` 变 0；非幂等 → `FIXTURE_IDEMPOTENT` 变 0 | dev |
| R5 | `bash scripts/verify-3436.sh r5 > docs/evidence/3436/R5-bash-n.txt` | `docs/evidence/3436/R5-bash-n.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `BASH_N_TOTAL=201`、`BASH_N_FAIL=0` | 2 个 token 全为期望值 | 任一脚本语法残缺 → `BASH_N_FAIL` 大于 0；漏跑改动文件 → `BASH_N_TOTAL` 小于 201 | dev |
| R6 | `bash scripts/verify-3436.sh r6 > docs/evidence/3436/R6-token-invariance.txt` | `docs/evidence/3436/R6-token-invariance.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCOPE_RUNNERS_CHANGED=198`、`OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED=0`、`NEW_RUNNER_ADDED=1`、`ASSERTION_LINES_CHANGED=0`、`PRODUCT_DIFF_FILES=0` | 5 个 token 全为期望值 | 改 scope 外既有 runner → `OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED` 大于 0；改动断言/期望值行 → `ASSERTION_LINES_CHANGED` 大于 0；夹带产品改动 → `PRODUCT_DIFF_FILES` 大于 0；少改 scope runner → `SCOPE_RUNNERS_CHANGED` 小于 198 | dev |
| R7 | `bash scripts/verify-3436.sh r7 > docs/evidence/3436/R7-drift-manual.txt` | `docs/evidence/3436/R7-drift-manual.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `DRIFT_PAIRS_CONFIRMED=2`、`DRIFT_3361_SUBJECT_OWN=1`、`DRIFT_3389_SUBJECT_OWN=1`、`DRIFT_3361_LEGACY_NOT_OWN=1`、`DRIFT_3389_LEGACY_NOT_OWN=1`、`MANUAL_RUNNERS=1`、`MANUAL_2552_PIN_MATCH=1`、`MANUAL_2552_EVIDENCE_MATCH=1`、`AMBIGUOUS_RUNNERS=0` | 9 个 token 全为期望值 | #3361/#3389 pin 改为 legacy 值 → 对应 `SUBJECT_OWN`/`LEGACY_NOT_OWN` 失配；2552 pin 与 evidence.json 不一致 → `MANUAL_2552_PIN_MATCH` / `MANUAL_2552_EVIDENCE_MATCH` 变 0；存在 ambiguous 项 → `AMBIGUOUS_RUNNERS` 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3436/R1-guard-zero.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R2-pin-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R3-pin-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R4-tool-selftest.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R5-bash-n.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R6-token-invariance.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3436/R7-drift-manual.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1214*






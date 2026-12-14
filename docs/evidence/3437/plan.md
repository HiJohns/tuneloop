## Accepted Plan (Rev 2)

Issue: #3437 — [Sub-task of #3436] 收敛 evidence runner 历史反推 pin — B01/14（15 个 runner）+ 吸收 #3481
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,size:L,scripts,evidence,needMore" --files "scripts/verify-2257.sh,scripts/verify-2344-hygiene.sh,scripts/verify-2349-hygiene.sh,scripts/verify-2454.sh,scripts/verify-2455.sh,scripts/verify-2457.sh,scripts/verify-2459.sh,scripts/verify-2470.sh,scripts/verify-2475.sh,scripts/verify-2477.sh,scripts/verify-2478.sh,scripts/verify-2479.sh,scripts/verify-2480.sh,scripts/verify-2482.sh,scripts/verify-2483.sh,scripts/verify-3481.sh,scripts/evidence-pins-allowlist.txt,scripts/verify-3437.sh" --list`
>   → 读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（前三个为 baseline）。
>   `contract-check` / `external-api-check` 本单无对应改动面（零 API、零跨仓契约），按下述内联最小步骤处理：本单只改 evidence runner 的「引用来源」一行级代码，不触碰任何 HTTP/端点/外部 API 契约。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `size:L` / `scripts` / `evidence` / `needMore`：GitHub 流程标签与目录标签，不在 `prompts/checks/index.tsv`，不映射检查模块；在此显式登记（DL-9），不静默忽略。
> - light 边界：本 run 只用 `gh issue view/list`、`git log/show/rev-parse/grep/merge-base/diff`、`bash scripts/check-evidence-pins.sh`（只读守卫）、`grep/sed/awk/sort/uniq/wc/comm`、`select-checks.sh`、`plan-lint.sh`；**未**跑 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`、任一 `scripts/verify-<N>.sh`；**未**建 worktree；**未**改任何脚本或产品代码。所有证据由 `/work` 在 fix commit 之后生成。
> - 基线：`origin/develop` @ `3adab20dc`（本轮全部计数、行号、pin 以此为准）。

## Rev 2 变更说明（吸收 Plan Gap #6 / `verify-3481.sh`）

#3437 在实现前因开工基线复核发现外来未 pin runner `scripts/verify-3481.sh`（#3434 基线后合入、不在 allowlist）导致 `check-evidence-pins.sh` 报 `VIOLATION:UNPINNED_DERIVE` / `RESULT: FAIL`，按 `root_cause: plan_gap` 回 Architect（comment #6）。**Rev 2 采用选项 A（推荐）**：将 `scripts/verify-3481.sh` 纳入 #3437 本批范围，按同一口径做 pin 收敛（T6）；守卫判定规则、allowlist「只减不增」语义、`scripts/check-evidence-pins.sh` 本身均不改动。吸收后本批范围 = **16 个 runner**（原 15 + `verify-3481.sh`），allowlist 仍只删除原 15 条（`verify-3481.sh` 从未在 allowlist 中），目标状态仍为 `ALLOWLISTED=193` / `# baseline_count: 193` / `DERIVE_VIOLATIONS=0` / `RESULT: PASS`。#3434 已合入并 `status:done`，Rev 1 的「#3434 未合入」现状已被现状核对 #8 更新。

## 现状核对（只读，Rev 2 本轮实测）

| # | 事实 | 命令与输出 | 判定 |
|---|------|------------|------|
| 1 | 原批 15 个 runner 各有**恰好 1 行**历史反推，`verify-3481.sh` 另有 1 行（共 16 个文件 / 16 行），全部是「选一个提交」型（无 `wc -l` 计数型） | `bash scripts/check-evidence-pins.sh --list` → 16 个 in-scope 文件各 1 行；逐行形态：13 行 `git log --format=%H --grep="^fix(issue-$ISSUE)" -1`、2 行 `git log --format=%H --grep='issue-2344\|issue-2349' origin/develop \| tail -1`、1 行 `verify-3481.sh:52` `git log --format=%H --grep='^fix(issue-3481)' -1`；**0** 行含 `\| wc -l` | 判定成立，本批反推面 = 16 行 / 16 文件 |
| 2 | 原 15 条路径 = allowlist（`LC_ALL=C sort`）的**第 1–15 行**；`verify-3481.sh` **不在** allowlist | `sed -n '7,21p' scripts/evidence-pins-allowlist.txt` 与原 15 条路径逐字一致；`grep -nxF scripts/verify-3481.sh scripts/evidence-pins-allowlist.txt` → 无命中；allowlist 数据行 208、头注 `# baseline_count: 208` | allowlist 只删原 15 条 → 193；3481 靠 pin 直接退出违规，不涉及删行或加行 |
| 3 | 原 13/15 的 pin = 该 runner **自己证据产物**的 provenance 众数，且众数唯一；`verify-3481.sh` 同样有唯一 provenance 众数 | 逐 issue `grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' docs/evidence/<N>` + `sort \| uniq -c \| sort -rn`：`2257`→7/7、`2454`→7/7、`2455`→10（次多 1）、`2457`→14/14、`2459`→22/22、`2470`→9/9、`2475`→6/6、`2477`→6/6、`2478`→7/7、`2479`→7/7、`2480`→13/13、`2482`→8/8、`2483`→8/8、`3481`→6/6（全部 `commit=d7a55d3b84731c41c2467b385eb5d65fe31b7052`，`dirty=false`） | pin 权威成立（无 `BASELINE_AMBIGUOUS`） |
| 4 | `verify-2344-hygiene.sh` / `verify-2349-hygiene.sh` **无** `^# build=… # commit=` provenance 行，pin 权威 = 各自证据里的显式行 | `docs/evidence/2344/R5-hygiene.txt` 首行：`PROVENANCE build=strict-schema-fixtures commit=d49c0944064f1c8bfb6cbdca500999e78a62b499 dirty=false`；`docs/evidence/2349/R3-hygiene.txt` 第 2 行：`BASE 44fba3f6c4305bab838a0d767ee7f6acace63f92^`（= fix 提交的第一父提交） | 两处 pin 有**仓库内可复现的书面权威**，不是「取当前反推值」的循环论证 |
| 5 | 16/16 pin 可解析、是 `origin/develop` 祖先、subject 指向**各自 issue** | 逐个 `git cat-file -e <pin>^{commit}` / `git merge-base --is-ancestor <pin> origin/develop` / `git log -1 --format=%s <pin>` → 16/16 成功；`3481` subject = `fix(issue-3481): align R1/R2 fixtures with Rev 2 plan`；其他例：`fix(issue-2459): 统一商户改名两条通道的本地镜像写失败出口`、`fix(issue-2483): dual-identity staff edit keeps site assignable` | 「禁止批量套用」的两条断言（subject 指向本 Issue + 祖先）16/16 通过 |
| 6 | **16/16 的当前反推值 == pin**（本批无漂移项） | 逐 issue `git log --format=%H --grep="^fix(issue-$N)" -1` 与 pin 表逐字相等；2 个 hygiene 用其自身命令 `\| tail -1` 复算亦相等；`3481` 复算 = `d7a55d3b84731c41c2467b385eb5d65fe31b7052` | 本批是**行为保持**的引用来源替换，无「修红」项，因此不需要 pin 前失败→pin 后通过的红绿对照（父任务红绿要求只针对「反推今天解析为空 / 与 provenance 不等」的文件） |
| 7 | 原 15/15 已在 `scripts/tests/verify-runners-allowlist.txt`（grandfather 冻结集）；`verify-3481.sh` 不在其中但**已 source `scripts/verify-lib.sh`**（line 48） | 逐个 `grep -qxF` → 15/15 LISTED；`grep -nxF scripts/verify-3481.sh scripts/tests/verify-runners-allowlist.txt` → 无命中；`git show origin/develop:scripts/verify-3481.sh \| grep -n 'verify-lib.sh'` → `. "$REPO/scripts/verify-lib.sh"` | 改动这 16 个文件**不会**触发 `test_verify_runners_use_lib.sh` 的 `RUNNERS_NONCOMPLIANT`；新增的 `verify-3437.sh` 必须 `source scripts/verify-lib.sh` |
| 8 | 前置 **#3434 已合入并 `status:done`**：`scripts/check-evidence-pins.sh` 与 `scripts/evidence-pins-allowlist.txt` 存在于 `origin/develop` | `gh issue view 3434 --json state,labels` → `CLOSED` / `status:done`；`git ls-tree origin/develop -- scripts/check-evidence-pins.sh scripts/evidence-pins-allowlist.txt` → 两文件存在 | 依赖已满足；本单只需消费守卫与清单，不改判定规则 |
| 9 | 当前守卫唯一违规 = 本批新吸收的 `scripts/verify-3481.sh`；无其他外来违规（`verify-3433.sh` 的 2 行 derive 带 `# hist-derive:allow` 豁免，不计违规；allowlist 208 条全部命中） | `bash scripts/check-evidence-pins.sh` → `VIOLATION:UNPINNED_DERIVE scripts/verify-3481.sh`、`PINNED=51`、`ALLOWLISTED=208`、`ALLOWLIST_BASELINE=208`、`DERIVE_VIOLATIONS=1`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`、`RESULT: FAIL` | Rev 2 开工前唯一未 pin 违规已纳入本单（T6）；实现后 `DERIVE_VIOLATIONS=0` / `RESULT: PASS` |

## 根因与修法（一句话）

本批 16 个 evidence runner（原 15 + `verify-3481.sh`）都用「从 git 历史里挑一个提交」的方式**反推**自己的 fix commit（`git log --grep="^fix(issue-N)" -1` / `git log --grep='issue-N' origin/develop | tail -1`），再拿它的第一父提交或 provenance 做「修前形态」断言；只要对应源文件再被改动、或再出现一条同前缀 `fix(issue-N)` 提交，引用就会被挪走（#3361 → `85b29616`、#3389 → `0be2a33c` 已实测漂移）。修法 = **把这 16 处反推替换成显式不可变常量 `FIX_COMMIT_PIN` / `FIX_FIRST_PIN`**（值等于该 runner 自己历史绿证据里已记录的 commit），删除反推行、补一条 `git rev-parse --verify` 自检，并从 `scripts/evidence-pins-allowlist.txt` 删除原 15 行、头注 `# baseline_count` 由 208 下调为 193（`verify-3481.sh` 不在 allowlist，不删行）。

## 变更点（逐文件，含验证方式）

**P0 前置（已满足，本单不实现）**：#3434 已合入并交付 `scripts/check-evidence-pins.sh` 与 `scripts/evidence-pins-allowlist.txt`。本单只**消费**守卫与清单，不改其判定规则。

**P1 十个「单引用 + HEAD 兜底」runner：反推 → 显式 pin**

模板 **T1**（变量 `FIX_SHA`，8 个文件：`verify-2454.sh`、`verify-2457.sh`、`verify-2459.sh`、`verify-2475.sh`、`verify-2478.sh`、`verify-2479.sh`、`verify-2482.sh`、`verify-2483.sh`）——把这两行

```bash
FIX_SHA="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$FIX_SHA" ] || FIX_SHA="$(git rev-parse HEAD)"
```

替换为四段式（常量 + 环境覆盖 + 解析自检）

```bash
# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="<PIN>"
FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_SHA}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: FIX_SHA not resolvable: $FIX_SHA" >&2; exit 2; }
```

模板 **T2**（变量 `COMMIT`，2 个文件：`verify-2257.sh`、`verify-2455.sh`）——同一替换，只把变量名换成 `COMMIT`（`verify-2257.sh:34-35`、`verify-2455.sh:23-24`）。

**P2 三个 `FIX_REF` runner：反推 → 显式 pin（`FIX_REF` 覆盖语义保持不变）**

模板 **T3**（`verify-2470.sh:43` 单行 `FIX_REF="${FIX_REF:-$(git log …)}"`）——替换为

```bash
# #3436 B01: fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_COMMIT_PIN="<PIN>"
FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_REF}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: FIX_REF not resolvable: $FIX_REF" >&2; exit 2; }
```

其后的 `FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"` 与 `git merge-base --is-ancestor` 两行**一字不改**。

模板 **T4**（`verify-2477.sh:44-46`、`verify-2480.sh:38-40` 的 `if [ -z "${FIX_REF:-}" ] … fi` 三行）——整块替换为 T3 的四行；其后的 `FIX_SHA` / `merge-base` / `FIX_SHORT` / `PROV` 全部**一字不改**。

**P2b `verify-3481.sh`：`if [ -z "${FIX_REF:-}" ] … fi` 反推块 → 显式 pin（Rev 2 吸收）**

模板 **T6**（`verify-3481.sh:50-54`）——把注释 + `if` 块

```bash
# fix commit：按 commit message 定位，缺失时回退 HEAD（不硬编码 issue 标识）。
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep='^fix(issue-3481)' -1 2>/dev/null || true)"
  [ -n "$FIX_REF" ] || FIX_REF="HEAD"
fi
```

整块替换为 T3 的四行（`FIX_COMMIT_PIN="d7a55d3b84731c41c2467b385eb5d65fe31b7052"`）；其后的 `HEAVY_RUN=` / `heavy()` 等全部**一字不改**。该 runner 无独立 `FIX_SHA`/`merge-base` 行——`FIX_REF` 经后续 `verify_lib_provenance` → `verify_lib_commit`（`scripts/verify-lib.sh:33-51`）解析并校验祖先；`FIX_REF` 环境覆盖语义不变。`verify-3437.sh` 的 R3 "消费"断言需同时接受 T6 形态（`FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"`）。

**P3 两个 hygiene runner：first-fix 反推 → 显式 pin**

模板 **T5**（`verify-2344-hygiene.sh:7-15`、`verify-2349-hygiene.sh:6-14`）——把

```bash
BASE="${HYGIENE_BASE:-}"
if [ -z "$BASE" ]; then
  FIRST="$(git log --format=%H --grep='issue-NNNN' origin/develop 2>/dev/null | tail -1)"
  if [ -n "$FIRST" ]; then
    BASE="$FIRST^"
  else
    BASE="HEAD"
  fi
fi
```

替换为

```bash
# #3436 B01: first-fix commit is an immutable pin（#3434 同口径）；禁止由历史反推。
FIX_FIRST_PIN="<PIN>"
BASE="${HYGIENE_BASE:-}"
if [ -z "$BASE" ]; then
  git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 \
    || { echo "ERROR: first-fix pin not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }
  BASE="${FIX_FIRST_PIN}^"
fi
```

`HYGIENE_BASE` 仍是最外层覆盖；`BASE` 的取值语义（= first-fix 的第一父提交）不变；`FIRST` 变量的唯一使用点就是这两行，删除后无悬挂引用（现状核对 #1）。

**pin 表（16 个，唯一权威见 DL-1；`/work` 逐字照抄，禁止自选）**

| # | runner | 形状 | 变量 | pin / 权威 |
|---|--------|------|------|-----------|
| 1 | `scripts/verify-2257.sh` | T2 | `COMMIT` | `76c7d1a81acaf535130f27c02b71dee49caeee96`（provenance 众数 7/7） |
| 2 | `scripts/verify-2344-hygiene.sh` | T5 | `FIX_FIRST_PIN` | `d49c0944064f1c8bfb6cbdca500999e78a62b499`（`docs/evidence/2344/R5-hygiene.txt` 首行 `commit=`；subject `fix(issue-2344)`） |
| 3 | `scripts/verify-2349-hygiene.sh` | T5 | `FIX_FIRST_PIN` | `44fba3f6c4305bab838a0d767ee7f6acace63f92`（`docs/evidence/2349/R3-hygiene.txt` 第 2 行 `BASE …^`；subject `fix(issue-2349)`） |
| 4 | `scripts/verify-2454.sh` | T1 | `FIX_SHA` | `4494a64ba90f5f7df06256b8f63ab5d08b65864c`（7/7） |
| 5 | `scripts/verify-2455.sh` | T2 | `COMMIT` | `f66d3beaf1856b885fc345b4aa5ff80b51187aa0`（10，次多 1） |
| 6 | `scripts/verify-2457.sh` | T1 | `FIX_SHA` | `0a256c8dd0f69cd109dd3ba020a5f049f962c816`（14/14） |
| 7 | `scripts/verify-2459.sh` | T1 | `FIX_SHA` | `d59c220ad4a0f356aa0e7f5eda1e156c193c710a`（22/22） |
| 8 | `scripts/verify-2470.sh` | T3 | `FIX_REF` | `ceea4038e3f2c85f2df7196ceed9d210721836f9`（9/9） |
| 9 | `scripts/verify-2475.sh` | T1 | `FIX_SHA` | `b4f2b3c33e07c6d71a00c9b493efe80bc9ddc2ab`（6/6） |
| 10 | `scripts/verify-2477.sh` | T4 | `FIX_REF` | `1f1513e5073bc59360f1fddc181efa8290fc97e0`（6/6） |
| 11 | `scripts/verify-2478.sh` | T1 | `FIX_SHA` | `3959f40eb6583d935604f8b7f5901ce39497d021`（7/7） |
| 12 | `scripts/verify-2479.sh` | T1 | `FIX_SHA` | `ddd45358060d6e403dccb83596e07a38cf3b1475`（7/7） |
| 13 | `scripts/verify-2480.sh` | T4 | `FIX_REF` | `c931502a0152238d6f5a70c4a0a310dda8410db0`（13/13） |
| 14 | `scripts/verify-2482.sh` | T1 | `FIX_SHA` | `719e649291800235e48194c8ef10ad0420a3c70a`（8/8） |
| 15 | `scripts/verify-2483.sh` | T1 | `FIX_SHA` | `c58d75df6249d562023296fd8f52f436369e5669`（8/8） |
| 16 | `scripts/verify-3481.sh` | T6 | `FIX_REF` | `d7a55d3b84731c41c2467b385eb5d65fe31b7052`（provenance 众数 6/6；subject `fix(issue-3481): align R1/R2 fixtures with Rev 2 plan`） |

**P4 `scripts/evidence-pins-allowlist.txt`：删除原批 15 行并下调头注（`verify-3481.sh` 不在清单，不涉及）**

- 删除原 15 条路径行（路径名匹配为准，不依赖行号）；`# baseline_count: 208` → `# baseline_count: 193`；头注其余 5 行**逐字保留**（不改 allowlist 语义）。
- 必须**同时**删除（守卫规则 3：`VIOLATION:ALLOWLIST_STALE` 强制「pin 后必须删行」）。不得把 `verify-3481.sh` 加入 allowlist（只减不增；它走 pin 直接退出违规）。

**P5 新增 `scripts/verify-3437.sh`（本单 evidence runner，6 个 mode，全静态、无重命令）**

- 头部：`#!/usr/bin/env bash`；`set -uo pipefail`；`MODE` 只接受 `r1..r6`（非法 → `usage` + `exit 2`）；`REPO="$(git rev-parse --show-toplevel)"`；`. "$REPO/scripts/verify-lib.sh"`（满足 `test_verify_runners_use_lib.sh` 的 lib 要求）；`PLAN="$REPO/docs/evidence/3437/plan.md"`；`FAILED=0` + `want`/`emit` 包装 `verify_lib_emit`；首行 `verify_lib_provenance 3437`；末行 `verify_lib_finish 3437 --plan "$PLAN"`。
- **本批 16 个路径与 pin 以**「冻结常量表」写在 runner 内（`SCOPE` 数组：`<path>|<pin>`，含 `scripts/verify-3481.sh|d7a55d3b84731c41c2467b385eb5d65fe31b7052`），**不得**用 `git log` 反推自己的 scope（否则守卫会把本 runner 判成 `UNPINNED_DERIVE`）；runner 内任何 `git log` 调用不得命中守卫模式（不得出现 `--grep=` 或 `--format=%H -- ` 的非注释行）。
- `r1`（守卫扫描）：跑 `bash scripts/check-evidence-pins.sh`，搬运 `ALLOWLISTED` / `ALLOWLIST_BASELINE` / `DERIVE_VIOLATIONS` / `ALLOWLIST_STALE` / `ALLOWLIST_GROWTH`，并要求其输出含 `RESULT: PASS`；另算：
  - `SCOPE_PATHS_ALLOWLISTED` = 16 条 scope 路径中仍出现在 allowlist 的条数（期望 0；其中 `verify-3481.sh` 本就不在 allowlist）；
  - `ALLOWLIST_REMOVED` = `git show origin/develop:scripts/evidence-pins-allowlist.txt` 中命中的本批 allowlist 条目数 − 当前命中条数（期望 15 − 0 = 15；15 是 allowlist 中的 scope 条目数，不是 scope 总数 16）；
  - 信息行 `BASELINE_PRE=<origin/develop 头注值>`（不参与断言）。
- `r2`（pin ↔ 基线）：逐个读 runner 内的 pin 常量，断言 40-hex、`git rev-parse --verify` 成功、`git merge-base --is-ancestor <pin> HEAD` 成功、`git log -1 --format=%s <pin>` 含**该 runner 自己的 issue 号**、16 个 pin 互不相同；基线权威按 pin 表：14 个用 `docs/evidence/<N>/` 的 provenance 众数（13 原批 + `3481`），`2344` 用 `docs/evidence/2344/R5-hygiene.txt` 首行 `commit=`，`2349` 用 `docs/evidence/2349/R3-hygiene.txt` 的 `BASE <pin>^` 行。
- `r3`（接线与反推清零）：对 16 个文件逐个断言：pin 常量存在（`FIX_COMMIT_PIN=` 或 `FIX_FIRST_PIN=`）、被消费（`FIX_SHA="${FIX_SHA:-$FIX_COMMIT_PIN}"` / `COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"` / `FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"` / `BASE="${FIX_FIRST_PIN}^"` 之一）、有 `git rev-parse --verify "${…}^{commit}"` 自检行；并用守卫同一判定式（`^[[:space:]]*#` 开头的行不算）统计残余反推行 → `DERIVE_LINES_IN_SCOPE`。
- `r4`（语法）：对 16 个 runner + `scripts/verify-3437.sh` 逐个 `bash -n`。
- `r5`（范围守恒）：`git diff --name-only origin/develop -- 'scripts/verify-*.sh'` → 17 个（本批 16 + 本单新 runner `verify-3437.sh`），其中不在冻结清单（16 个 scope + `verify-3437.sh`）内的 0 个；`git diff --name-only origin/develop -- scripts/evidence-pins-allowlist.txt` 非空。
- `r6`（零产品改动）：`git diff --name-only origin/develop -- backend frontend-pc frontend-mobile docs/spec` 计数为 0。

**P6 证据产物**：`docs/evidence/3437/{plan.md,R1-guard-scan.txt,R2-pin-baseline.txt,R3-pin-wiring.txt,R4-bash-n.txt,R5-scope-diff.txt,R6-no-product-diff.txt,evidence.json,pre-ready-3437.json,work-summary.md,changed-files.txt}`（`/work` 在 fix commit 之后生成并提交；`tmp/` 不作证据）。

**生成与核对命令（`/work` 执行，结果落 R1/R2 证据）**

```bash
# pin 与基线的一致性（16/16：13 原批 provenance + 3481 provenance；另 2 hygiene 用显式证据行）
for n in 2257 2454 2455 2457 2459 2470 2475 2477 2478 2479 2480 2482 2483 3481; do
  pin=$(grep -oE 'FIX_COMMIT_PIN="[0-9a-f]{40}"' "scripts/verify-$n.sh" | head -1 | sed -E 's/.*="([0-9a-f]{40})"/\1/')
  base=$(grep -rhoE '^# build=[^ ]+ # commit=[0-9a-f]{40}' "docs/evidence/$n" | sed 's/.*commit=//' | sort | uniq -c | sort -rn | head -1 | awk '{print $2}')
  [ "$pin" = "$base" ] && echo "MATCH:$n" || echo "MISMATCH:$n pin=$pin base=$base"
done
```

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 原批 15 条路径已退出 ratchet 清单、`verify-3481.sh` 已 pin、守卫整体绿：`ALLOWLISTED` 由 208 降为 193、头注同步、无 stale/增长/未 pin 反推 | `scripts/evidence-pins-allowlist.txt` 与本批 16 个 runner（守卫脚本由 #3434 交付，本单只消费） | `bash scripts/verify-3437.sh r1` | 干净 worktree，fix commit 之后 | 宿主 shell（无 UI） | `ALLOWLISTED=193`、`ALLOWLIST_BASELINE=193`、`ALLOWLIST_REMOVED=15`、`SCOPE_PATHS_ALLOWLISTED=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`RESULT: PASS` | `docs/evidence/3437/R1-guard-scan.txt` |
| R2 16 个 pin 各自等于其证据基线（14 provenance 众数 + 2 证据显式行），可解析、是 HEAD 祖先、subject 指向各自 issue、互不相同 | 16 个 runner 的 pin 常量与各自历史证据产物（2344/2349 的权威行见 Decision Lock DL-1） | `bash scripts/verify-3437.sh r2` | 同上 | 宿主 shell（无 UI） | `PIN_TOTAL=16`、`BASELINE_MATCH=16`、`PIN_RESOLVABLE=16`、`PIN_ANCESTOR=16`、`PIN_SUBJECT_OWN_ISSUE=16`、`PIN_UNIQUE=16` | `docs/evidence/3437/R2-pin-baseline.txt` |
| R3 16 个文件的反推已删除、pin 常量被实际消费、四段式自检存在（反推行清零） | 16 个 runner | `bash scripts/verify-3437.sh r3` | 同上 | 宿主 shell（无 UI） | `PIN_CONST_DEFINED=16`、`PIN_CONSUMED=16`、`VERIFY_SELF_CHECK=16`、`DERIVE_LINES_IN_SCOPE=0` | `docs/evidence/3437/R3-pin-wiring.txt` |
| R4 改动面语法自检：16 个 runner + 本单新 runner `bash -n` 全通过 | 17 个 shell 脚本 | `bash scripts/verify-3437.sh r4` | 同上 | 宿主 shell（无 UI） | `BASH_N_TOTAL=17`、`BASH_N_FAIL=0` | `docs/evidence/3437/R4-bash-n.txt` |
| R5 范围守恒：只改本批 16 个 runner（+ 本单新 runner），不改其它 runner；allowlist 改 1 个文件 | 仓库工作树与合并基线 origin/develop 的差异集 | `bash scripts/verify-3437.sh r5` | 同上 | 宿主 shell（无 UI） | `SCOPE_RUNNERS_CHANGED=16`、`OUT_OF_SCOPE_RUNNERS_CHANGED=0`、`ALLOWLIST_CHANGED=1` | `docs/evidence/3437/R5-scope-diff.txt` |
| R6 零产品改动：本单不碰 `backend` / `frontend-pc` / `frontend-mobile` / `docs/spec` | 仓库工作树 | `bash scripts/verify-3437.sh r6` | 同上 | 宿主 shell（无 UI） | `PRODUCT_DIFF_FILES=0` | `docs/evidence/3437/R6-no-product-diff.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 真实仓库：本批 16 个已 pin runner（含 `verify-3481.sh`）+ allowlist（pre 208 行中命中本批 allowlist 条目 15 行） | `bash scripts/verify-3437.sh r1` | `docs/evidence/3437/R1-guard-scan.txt` | `ALLOWLISTED=193`；`ALLOWLIST_BASELINE=193`；`ALLOWLIST_REMOVED=15`；`SCOPE_PATHS_ALLOWLISTED=0`；`DERIVE_VIOLATIONS=0`；`ALLOWLIST_STALE=0`；`ALLOWLIST_GROWTH=0`；末行 `RESULT: PASS` | 把任一 runner 的 pin 改回 `git log` 反推（含 `verify-3481.sh`）→ `DERIVE_VIOLATIONS` 大于 0；pin 后仍把该路径留在 allowlist → `ALLOWLIST_STALE` 大于 0；往 allowlist 追加一行（如加入 `verify-3481.sh`）→ `ALLOWLIST_GROWTH` 大于 0；漏删本批某条 allowlist 路径 → `SCOPE_PATHS_ALLOWLISTED` 大于 0 |
| R2 | 14 个 `docs/evidence/<N>/` 的 provenance 众数（含 `3481` 的 6/6）+ `docs/evidence/2344/R5-hygiene.txt` 首行 + `docs/evidence/2349/R3-hygiene.txt` 的 `BASE` 行 + 16 个 runner 的 pin 常量 | `bash scripts/verify-3437.sh r2` | `docs/evidence/3437/R2-pin-baseline.txt` | `PIN_TOTAL=16`；`BASELINE_MATCH=16`；`PIN_RESOLVABLE=16`；`PIN_ANCESTOR=16`；`PIN_SUBJECT_OWN_ISSUE=16`；`PIN_UNIQUE=16` | 把某个 pin 换成基线以外的 40-hex → `BASELINE_MATCH` 小于 16；改成不存在的 sha → `PIN_RESOLVABLE` 小于 16；改成非祖先提交 → `PIN_ANCESTOR` 小于 16；把两个 runner 写成同一 pin → `PIN_UNIQUE` 小于 16；取一个指向别 Issue 的 commit → `PIN_SUBJECT_OWN_ISSUE` 小于 16 |
| R3 | 16 个已替换文件（T1×8 / T2×2 / T3×1 / T4×2 / T5×2 / T6×1） | `bash scripts/verify-3437.sh r3` | `docs/evidence/3437/R3-pin-wiring.txt` | `PIN_CONST_DEFINED=16`；`PIN_CONSUMED=16`；`VERIFY_SELF_CHECK=16`；`DERIVE_LINES_IN_SCOPE=0` | 只加常量但不消费（`FIX_SHA` 仍来自反推）→ `PIN_CONSUMED` 小于 16；漏删反推行 → `DERIVE_LINES_IN_SCOPE` 大于 0；漏写 `git rev-parse --verify` 自检 → `VERIFY_SELF_CHECK` 小于 16 |
| R4 | 16 个 runner + `scripts/verify-3437.sh` | `bash scripts/verify-3437.sh r4` | `docs/evidence/3437/R4-bash-n.txt` | `BASH_N_TOTAL=17`；`BASH_N_FAIL=0` | 替换后漏 `fi`/漏 `;;` → `BASH_N_FAIL` 大于 0；漏跑某个改动文件 → `BASH_N_TOTAL` 小于 17 |
| R5 | 当前工作树 + `origin/develop` | `bash scripts/verify-3437.sh r5` | `docs/evidence/3437/R5-scope-diff.txt` | `SCOPE_RUNNERS_CHANGED=16`；`OUT_OF_SCOPE_RUNNERS_CHANGED=0`；`ALLOWLIST_CHANGED=1` | 顺手改了清单外第 17 个 runner（如 `verify-3243.sh`）→ `OUT_OF_SCOPE_RUNNERS_CHANGED` 大于 0；没动 allowlist → `ALLOWLIST_CHANGED` 等于 0；少改本批某个 runner → `SCOPE_RUNNERS_CHANGED` 小于 16 |
| R6 | 当前工作树 + `origin/develop` | `bash scripts/verify-3437.sh r6` | `docs/evidence/3437/R6-no-product-diff.txt` | `PRODUCT_DIFF_FILES=0` | 在 `backend/` 或 `frontend-mobile/` 留下任何改动 → `PRODUCT_DIFF_FILES` 大于 0 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3437` 打印）；`dirty=true` 即证据无效，必须在 fix commit 之后、干净树上重跑。
- **对账**：token 唯一来源是本计划 `## Evidence Contract`；`verify_lib_finish 3437` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：ratchet 计数与 allowlist 增减只由 R1 承担；16 个 pin 的权威一致性只由 R2 承担；反推清零/接线只由 R3 承担；语法只由 R4 承担；改动面守恒只由 R5 承担；零产品改动只由 R6 承担（不复用同一份证据）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不跑全量；全量由 Gate-Board #2450 承担）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3437.sh r1 > docs/evidence/3437/R1-guard-scan.txt` | `docs/evidence/3437/R1-guard-scan.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `ALLOWLISTED=193`、`ALLOWLIST_BASELINE=193`、`ALLOWLIST_REMOVED=15`、`SCOPE_PATHS_ALLOWLISTED=0`、`DERIVE_VIOLATIONS=0`、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0` | 7 个 token 全为期望值 | 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` 大于 0；pin 后 allowlist 留 stale 条目 → `ALLOWLIST_STALE` 大于 0；往 allowlist 追加 → `ALLOWLIST_GROWTH` 大于 0；漏删本批路径 → `SCOPE_PATHS_ALLOWLISTED` 大于 0 | dev |
| R2 | `bash scripts/verify-3437.sh r2 > docs/evidence/3437/R2-pin-baseline.txt` | `docs/evidence/3437/R2-pin-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PIN_TOTAL=16`、`BASELINE_MATCH=16`、`PIN_RESOLVABLE=16`、`PIN_ANCESTOR=16`、`PIN_SUBJECT_OWN_ISSUE=16`、`PIN_UNIQUE=16` | 6 个 token 全为期望值 | pin 与基线不符 → `BASELINE_MATCH` 小于 16；pin 不可解析 → `PIN_RESOLVABLE` 小于 16；pin 非 HEAD 祖先 → `PIN_ANCESTOR` 小于 16；pin subject 指向别的 issue → `PIN_SUBJECT_OWN_ISSUE` 小于 16；两个 runner 同 pin → `PIN_UNIQUE` 小于 16 | dev |
| R3 | `bash scripts/verify-3437.sh r3 > docs/evidence/3437/R3-pin-wiring.txt` | `docs/evidence/3437/R3-pin-wiring.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PIN_CONST_DEFINED=16`、`PIN_CONSUMED=16`、`VERIFY_SELF_CHECK=16`、`DERIVE_LINES_IN_SCOPE=0` | 4 个 token 全为期望值 | 常量未消费 → `PIN_CONSUMED` 小于 16；反推未删净 → `DERIVE_LINES_IN_SCOPE` 大于 0；缺 `git rev-parse --verify` 自检 → `VERIFY_SELF_CHECK` 小于 16 | dev |
| R4 | `bash scripts/verify-3437.sh r4 > docs/evidence/3437/R4-bash-n.txt` | `docs/evidence/3437/R4-bash-n.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `BASH_N_TOTAL=17`、`BASH_N_FAIL=0` | 2 个 token 为期望值 | 任一脚本语法残缺 → `BASH_N_FAIL` 大于 0；漏跑改动文件 → `BASH_N_TOTAL` 小于 17 | dev |
| R5 | `bash scripts/verify-3437.sh r5 > docs/evidence/3437/R5-scope-diff.txt` | `docs/evidence/3437/R5-scope-diff.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCOPE_RUNNERS_CHANGED=16`、`OUT_OF_SCOPE_RUNNERS_CHANGED=0`、`ALLOWLIST_CHANGED=1` | 3 个 token 全为期望值 | 改了清单外第 17 个 runner → `OUT_OF_SCOPE_RUNNERS_CHANGED` 大于 0；allowlist 未改 → `ALLOWLIST_CHANGED` 等于 0；少改本批某个 runner → `SCOPE_RUNNERS_CHANGED` 小于 16 | dev |
| R6 | `bash scripts/verify-3437.sh r6 > docs/evidence/3437/R6-no-product-diff.txt` | `docs/evidence/3437/R6-no-product-diff.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PRODUCT_DIFF_FILES=0` | 1 个 token 为期望值 | 本单夹带产品改动 → `PRODUCT_DIFF_FILES` 大于 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3437/R1-guard-scan.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/R2-pin-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/R3-pin-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/R4-bash-n.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/R5-scope-diff.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/R6-no-product-diff.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3437/pre-ready-3437.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 仓库级脚本形状扫描（`check-evidence-pins.sh` 的 `NAME=VALUE` 行 + `git show` 计数），非 UI 行 |
| R2 | static | pin 与 `docs/evidence/<N>` provenance/`BASE` 行的字符串一致性 + `git rev-parse`/`merge-base` |
| R3 | static | shell 源文件结构断言（常量定义/消费/自检行）+ 反推行计数 |
| R4 | static | `bash -n` 语法检查 |
| R5 | static | `git diff --name-only` 集合断言 |
| R6 | static | `git diff --name-only` 空集断言 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 批次范围（唯一权威） | #3437 正文「文件清单（15 个，逐字，`LC_ALL=C sort` 序）」+ Rev 2 吸收的 `scripts/verify-3481.sh`（16 个） | 已核：原 15 条与 allowlist 前 15 行逐字一致；`verify-3481.sh` 是当前守卫唯一 `UNPINNED_DERIVE`（现状核对 #2/#9） |
| 16 个 pin（唯一权威） | 各自 `docs/evidence/<N>/` provenance 众数；`2344`/`2349` 用其证据里的显式 `commit=`/`BASE` 行（DL-1） | 已核：14 个众数唯一（含 `3481` 6/6）、2 个有书面行；取值与当前反推值全部相等（现状核对 #3/#4/#6） |
| 缺陷判定（唯一权威） | `scripts/check-evidence-pins.sh` 的 detector（#3434 交付）：`git log` + (`--grep=` 或 `--format=%H -- `) + 单提交选择，`# hist-derive:allow` 豁免 | 本单只消费，不改判定规则（P0） |
| ratchet 清单 | `scripts/evidence-pins-allowlist.txt`（#3434 交付，208 行 `LC_ALL=C sort`） | 本单删原 15 行、头注 −15；`verify-3481.sh` 不在清单（不加行）；pre 状态由 `git show origin/develop:` 读取（`origin/develop` 版本 = 合并基线） |
| 合同 token 工具 | `scripts/contract-tokens.sh --plan docs/evidence/3437/plan.md --checklist` | 实施前先跑，按输出照抄 token（#3046 规则 2） |
| runner 契约 | `scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`） | 已核：新增 runner 必须 `source` 它（`test_verify_runners_use_lib.sh` 只对非 allowlist runner 强制，现状核对 #7）；`verify-3481.sh` 已 source 它 |
| 门禁看板 | `gh issue view 2450` → `OPEN` / `type:batch` | 已核（`### Gate Scope` 可绑定） |

**开工基线复核（Rev 2 口径；任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**

1. `test -f scripts/check-evidence-pins.sh && test -f scripts/evidence-pins-allowlist.txt`（#3434 已合入）；
2. `bash scripts/check-evidence-pins.sh` → `ALLOWLISTED` 恰为 208、`ALLOWLIST_BASELINE` 恰为 208、`ALLOWLIST_STALE=0`、`ALLOWLIST_GROWTH=0`、`BASELINE_MISMATCH=0`、`PIN_UNRESOLVED=0`；`DERIVE_VIOLATIONS=1` 且输出中唯一违规行恰为 `VIOLATION:UNPINNED_DERIVE scripts/verify-3481.sh`、`RESULT: FAIL`（该文件已由 Rev 2 纳入本单；若出现另一文件的 `UNPINNED_DERIVE` 或 `DERIVE_VIOLATIONS` 不为 1 → `PRECONDITION_FAIL`）；
3. 原批 15 条路径在 allowlist 中命中 **15/15**（`grep -cxF` 求和 = 15），`verify-3481.sh` **不在** allowlist（命中 0），头注为 `# baseline_count: 208`；
4. 16 个 in-scope runner 的反推行仍恰好 16 行（原 15 个 + `verify-3481.sh:52`），且这 16 个 pin 与 pin 表逐字相等（`MISMATCH` 数为 0）；
5. `git merge-base --is-ancestor origin/develop HEAD` 成功且 `git status --porcelain` 在实现前为空（仅允许 `tmp/` 与本地未跟踪的 `docs/evidence/3437/plan.md` 快照由 work 处理）。

**损坏输入拒绝规则（负例设计的依据）**

1. pin 必须 40 位小写 hex 且可解析；不可解析 → 守卫 `PIN_UNRESOLVED`，runner 侧 `exit 2`。
2. pin 必须等于该 runner 自己证据的权威值（DL-1）；不相等 → `BASELINE_MISMATCH`（防止「顺手改成某个更新的提交」）。
3. allowlist 只能减：追加行 → `ALLOWLIST_GROWTH` 大于 0；pin 后不删行 → `ALLOWLIST_STALE` 判红；不得把 `verify-3481.sh` 加入 allowlist。
4. 本批路径一律按**路径名**匹配，不按记录行号；行号与 #3434 落地后的实际位置不一致时以清单为准，并在报告里记实际行号（Issue Out of Scope 已允许）。
5. 不得把 pin 与反推「共存」：同一文件既有 `FIX_COMMIT_PIN` 又有非豁免反推行 → `PIN_WITH_DERIVE` 判红。

**工具盲区（登记）**

1. detector 只看单行 shell 文本，跨行拼接（如 `git log \` 换行 `-1`）不可见；本批 16 行全部是单行写法，`--list` 输出可人工复核。
2. 守卫只判「引用来源」，不判 runner 的业务 token 与期望值；业务回归仍由各 runner 自己的 r 行承担（本批不重跑，见 DL-4）。
3. `bash -n` 只做语法检查，不执行脚本；语义等价性由 R2 的「pin == 历史绿证据里记录的 commit」与 R3 的接线断言共同保证。
4. `git show origin/develop:<allowlist>` 依赖合并基线上文件存在（#3434 已合入）；若基线缺失 → `r1` 直接 `exit 2`（不静默算 0）。
5. `verify-3437.sh` 自身的 `git log -1 --format=%s` / `git merge-base` 等只读命令不命中守卫的 `--grep=` / `--format=%H -- ` 模式；若实现时引入守卫模式将自判 `UNPINNED_DERIVE`（R1 会捕获）。

## Decision Lock

| # | 决策 | 依据 / 责任人 |
|---|---|---|
| DL-1 | **pin 唯一权威 = 该 runner 自己证据里记录的 commit**：14 个取 `docs/evidence/<N>/` 的 provenance `# commit=` 众数（原批 13 + `3481` 的 6/6 `d7a55d3b84731c41c2467b385eb5d65fe31b7052`）；`2344` 取 `docs/evidence/2344/R5-hygiene.txt` 首行 `commit=`；`2349` 取 `docs/evidence/2349/R3-hygiene.txt` 的 `BASE <pin>^`。**不是**「最新改动该文件的提交」，也不因为 2 个 hygiene 的 grep 缺 `^fix(` 锚点就改用别的值 | Architect（#3433/#3434 已确立「不可变历史对象」口径） |
| DL-2 | **行为保持**：16/16 的 pin 等于 Rev 2 时反推出来的值（现状核对 #6），替换后各 runner 的 `FIX_SHA`/`COMMIT`/`FIX_REF`/`BASE` 取值不变；本批**无**「修红」项，因此不设 pin 前失败→pin 后通过的红绿行（父任务只对「反推今天解析为空 / 与 provenance 不等」的文件要求红绿） | Architect |
| DL-3 | **计数口径分两层**：父任务冻结的绝对期望是 `ALLOWLISTED=193` / `# baseline_count: 193`（208 − 15）；本批自身可独立证明的不变量是 `ALLOWLIST_REMOVED=15`、`SCOPE_PATHS_ALLOWLISTED=0`、头注 −15、`DERIVE_VIOLATIONS=0`。开工前若 pre 状态不是 208 或出现本批之外的新 `UNPINNED_DERIVE` → `PRECONDITION_FAIL` 回 Architect，**不得**就地改数 | Architect（#3434 Rev 1→2 的同类先例） |
| DL-4 | **不重跑、不重写历史证据**：本批只换「引用来源」，16 个 runner 的业务 token / 期望值 / `heavy()` 形态 / 锁目录实参 / 调用点 / 设备夹具一字不改；`docs/evidence/<N>/`（16 个其它 Issue 的证据产物）不重写——父任务 Out of Scope 明令「不重写历史证据产物」。业务行的回归由 Gate-Board #2450 与各 Issue 原有证据承担 | Architect |
| DL-5 | **依赖先决**：#3434（守卫 + allowlist）必须先合入并 `status:done`；现已满足（现状核对 #8） | Architect（批次链 `#3434 → #3437 → …`） |
| DL-6 | **Plan Gap 选项 A（Rev 2）**：`scripts/verify-3481.sh` 在 #3434 基线后合入、未 pin、不在 allowlist，导致守卫 `VIOLATION:UNPINNED_DERIVE` / `RESULT: FAIL`；经 Architect 裁定纳入 #3437 本批收敛（T6 + pin `d7a55d3…`），**不改**守卫判定规则、**不加入** allowlist。今后本批清单之外若再出现新未 pin runner，仍**不**顺手改、**不**加进 allowlist，记入报告并按 `scripts/escalation_router.sh --cause plan_gap` 回 Architect | Architect（comment #6 plan_gap 裁定） |
| DL-7 | **不跑全量套件**：本单零产品代码；行级证据全静态；`go test ./...` / 全量前端构建交 Gate-Board #2450（`### Gate Scope`） | `#2651` 吞吐规则 |
| DL-8 | **证据生成顺序**：先跑 `r1..r6` 各一次产出 6 个 artifact，再按 `r4 → r5 → r6 → r3 → r2 → r1` 复跑一轮，使每份产物末行都是 `RESULT: PASS`（`verify_lib_finish` 逐行对账要求 6 行齐备，首轮会短暂 `RESULT: FAIL`，属预期） | dev |
| DL-9 | `WARN:CHECK_UNKNOWN_TAG status:accepted` / `size:L` / `scripts` / `evidence` / `needMore` 不映射检查模块，不改 `prompts/checks/index.tsv` | Architect |
| DL-10 | **不接入 pre-ready / Makefile**：守卫的调用点维持在 #3434 交付时的形态（无自动调用点，与 `test_verify_runners_use_lib.sh` 现状一致）；接入属另立单 | Architect |

## Out of Scope

- 不收敛本批以外的 runner（其它批次各自负责）；不重写任何历史证据产物（DL-4）。
- 不改 `scripts/check-evidence-pins.sh` 的判定规则、不改 allowlist 头注语义（改口径属另立单，不得在本批内夹带）。
- 不改任何 runner 的业务 token / 期望值 / `heavy()` 形态 / 锁目录实参 / 调用点（DL-4）。
- 不 pin / 不 allowlist 本批 16 个之外的外来未 pin runner（如 `verify-3243.sh`、`verify-3414.sh`；本批 16 个 = 原 15 + `verify-3481.sh`，见 DL-6）。
- 不改产品代码（`backend/**`、`frontend-pc/**`、`frontend-mobile/**`）与规格文档（`docs/spec/**`）。
- 不改 `AGENTS.md` 与其他核心文档：本单是 runner 基建收敛，无核心文档口径变更，**不需要 `## Core Update`**。
- 不把守卫接入 `pre-ready-check.sh` / `Makefile` / CI（DL-10）。
- 不跑 `go test ./...`、全量 `npm run build`、`build:weapp`、`npm run smoke`（Gate-Board #2450，DL-7）。
- 不做真机 / 预生产回执：本单无用户面变化。

### Workload

- Size: L
- Basis: 16 个 runner 的同形替换（16 行反推 → 16 个 pin 块，含 Rev 2 吸收的 `verify-3481.sh` T6）+ 1 个新静态 runner（6 mode）+ allowlist 删 15 行并下调头注 + 6 条静态证据行 + 11 份簿记文件；零产品代码、零 migration、零 API 契约、零跨仓依赖、零重命令
- Confidence: high（16/16 pin 已逐个核对为「自身证据基线」且是 `origin/develop` 祖先、subject 指向各自 issue；每个文件的替换形状与变量名已逐文件确认）

### Files（变更文件清单）

16 个 runner：

- `scripts/verify-2257.sh`、`scripts/verify-2344-hygiene.sh`、`scripts/verify-2349-hygiene.sh`
- `scripts/verify-2454.sh`、`scripts/verify-2455.sh`、`scripts/verify-2457.sh`、`scripts/verify-2459.sh`
- `scripts/verify-2470.sh`、`scripts/verify-2475.sh`、`scripts/verify-2477.sh`、`scripts/verify-2478.sh`
- `scripts/verify-2479.sh`、`scripts/verify-2480.sh`、`scripts/verify-2482.sh`、`scripts/verify-2483.sh`
- `scripts/verify-3481.sh`

新增与其它改动：

- `scripts/evidence-pins-allowlist.txt`（删 15 行 + 头注 208 → 193）
- `scripts/verify-3437.sh`（本单 evidence runner）

证据与簿记：

- `docs/evidence/3437/plan.md`
- `docs/evidence/3437/R1-guard-scan.txt`
- `docs/evidence/3437/R2-pin-baseline.txt`
- `docs/evidence/3437/R3-pin-wiring.txt`
- `docs/evidence/3437/R4-bash-n.txt`
- `docs/evidence/3437/R5-scope-diff.txt`
- `docs/evidence/3437/R6-no-product-diff.txt`
- `docs/evidence/3437/evidence.json`
- `docs/evidence/3437/pre-ready-3437.json`
- `docs/evidence/3437/work-summary.md`
- `docs/evidence/3437/changed-files.txt`

### Dependencies

- #3434

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3437.sh r1`（守卫 ratchet）/ `r2`（pin↔基线）/ `r3`（接线与反推清零）/ `r4`（`bash -n`）/ `r5`（改动面守恒）/ `r6`（零产品改动）。
- gate：`pre-ready-check.sh 3437 --summary-file docs/evidence/3437/work-summary.md --changed-files docs/evidence/3437/changed-files.txt --evidence-file docs/evidence/3437/evidence.json --report docs/evidence/3437/pre-ready-3437.json`
- 全量：本单零产品代码，`go build ./...` 作编译冒烟；`go test ./...` 与全量前端构建由 Gate-Board #2450 波次承担（DL-7）。

*Model: DeepSeek V4.1 Flash 1214*


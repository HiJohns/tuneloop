## Accepted Plan (Rev 2)

Issue: #3254 — fix(reconcile): cron 兜底路径未导出 env，夜间对账恒失败（MISSING_ENV → exit 2）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "scripts/reconcile-user-cache-cron.sh,scripts/tests/test_reconcile_user_cache_cron_3254.sh,docs/ops/user-cache-reconcile.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`（`prompts/checks/index.tsv` 未登记该标签）按 #3259/#3263 先例在此显式登记，不静默忽略。
> - `contract-check`：本单不改 API / 模型 / 枚举 / 迁移 / 后端代码，只改运行器 env 加载与文档，按内联最小步骤核对（Decision Lock D-6）。
> - `external-api-check`：不新增外部 API；运行器仍只调用 `gh`（已有）与只读对账脚本（已有），子进程 env 变更只影响既有调用，见 D-2。
> - light 边界：只读 `gh issue view` / `git show|log|status` / `grep` / `sed` / `ls`；未跑测试、未跑全量 pre-ready、未创建 worktree。证据由 `/work` 在 heavy worker 生成。

## Rev 2 变更（相对 Rev 1）

- **唯一验收变更**：`## Verification Matrix` 的「变更点」列首 token 由 `D1` / `D3` / `D1/D3` / `D6` / 无编号 改为与 `### Evidence Contract` 行 ID 一致的 `R1`…`R7`；行文描述逐字保留。
- **原因（plan gap，Issue 评论 #2）**：`matrix_parser.sh --mode rows` 以首列首个 token 作为矩阵行键；`render-report.sh` 的 `normalize_row_id` 同样取 `awk '{print $1}'`，再用该键到 `evidence.json` 的 `rows[].id` 查状态。Rev 1 的 `D1` / `D3` / `D1/D3` / `D6` / 无编号行都查不到 → Work Summary 的 `### Matrix n/n` 逐行渲染 `MISSING` → `pre-ready-check.sh` **P2** 判 `row has no status cell`。这是**验收映射缺陷**，不是实现缺陷。
- Rev 1 首列键不唯一：`D1` 出现 **3 次**（`D1 cron 路径 env 导出`、`D1 红态对照`、`D1 负例`），另有 `D3`、`D1/D3`、`D6`、无编号行。本次 7 行分别落 `R1`–`R7`，与合同行 1:1，键唯一。
- 除首列键名与本 Rev 2 小节外，`现状核对` / `变更设计` / `语义变更` / `Bug Reflection Matrix` / `G0 Golden Acceptance` / `Evidence Contract` / `Artifact Provenance` / `Input Truth` / `Decision Lock` / `Out of Scope` / `Files` / `Workload` / `Dependencies` **逐字不变**（含 Rev 1 的历史基线 `origin/main` = `e45753bd2`；`## 变更设计` 内 `D1`…`D6` 是设计决策编号，与 Decision Lock 的 `D-1`…`D-8` 对应，不参与矩阵/合同行键）。
- `evidence.json` 的 `rows[].id` 本就是 `R1`…`R7` 且 7 行全 `pass=true`；7 个证据产物（`docs/evidence/3254/R1..R7-*.txt`）**无需重做**，实现代码（`scripts/reconcile-user-cache-cron.sh`、`scripts/tests/test_reconcile_user_cache_cron_3254.sh`、`docs/ops/user-cache-reconcile.md`）**无需再改**。

### Rev 2 计划缺口核对（只读，2026-12-11）

| 事实 | 位置 | 本轮复核 |
|---|---|---|
| 矩阵行键取首列首个 token | `~/.config/opencode/scripts/matrix_parser.sh`（`--mode rows`） | 对 Rev 1 快照实跑输出 7 行，首行 = `D1 cron 路径 env 导出（dry-run 与实跑）`（无 `R` 前缀），与评论 #2 一致 |
| 渲染器按同一键查 `evidence.json` | `~/.config/opencode/scripts/render-report.sh:129-148`（`row_status` / `normalize_row_id`） | `normalize_row_id` = `awk '{print $1}'` → `D1` 命中 3 行、`D3`/`D1/D3`/`D6` 各 1 行、最后一行为中文首字；`D1`–`D6` 在 `rows[].id` 中均不存在 → `MISSING` |
| 合同行 ID 为 `R1`…`R7` | `origin/issue-3254:docs/evidence/3254/evidence.json` | `rows[].id` = `R1`…`R7`，全部 `pass=true`；`plan_sha256` = `ba550369…`（= `sha256(Rev 1 plan.md)`） |
| P2 只认 `PASS`/`N/A`/`RISK` | `~/.config/opencode/scripts/pre-ready-check.sh:502-606` | `MISSING` 落 `missing="row has no status cell"` → `fail P2`（与评论 #2 的 gate 结果一致） |
| 矩阵 ↔ 合同当前已 1:1 | Rev 1 `## Verification Matrix`（7 行） vs `### Evidence Contract`（7 行） | 7:7，仅行键命名不一致；改键不改行数、不改证据 |

### /work 续做清单（本轮只需这些，不重做实现与产物）

1. `bash ~/.config/opencode/scripts/plan-source.sh --issue 3254 --fresh` → 预期 `E_PLAN_STALE`；按 `REFRESH:` 用**本评论**覆盖 `docs/evidence/3254/plan.md`（评论正文即快照，逐字写入）。
2. 把 `docs/evidence/3254/evidence.json` 的 `plan_sha256` 更新为刷新后 `plan.md` 的 `sha256`（`pre-ready` P12 的 `plan_sha256 mismatch` 与 `plan-source.sh` 四源一致都以此为准）；`rows` / `assert` / `expected` / `artifacts` / `negative_result` / `build` / `commit` 一律不动。
3. 用 `render-report.sh` 重渲染 Work Summary：矩阵行键变为 `R1`…`R7` → 全部 `PASS`（禁止手写 `### Matrix n/n`）。
4. 重跑 gate 产出 `docs/evidence/3254/pre-ready-3254.json`：其 `plan_sha256` 必须等于刷新后的 `plan.md` sha；`gate-reuse.sh` 对本单判 `PLAN_CHANGED`（不可复用旧报告）。
5. 证据产物与实现文件**不改**；若 `pre-ready` P20/P12 提示证据须重生成，才按 `### Evidence Contract` 原命令重跑对应行。

## 现状核对（只读）

基线：`origin/main` = `e45753bd2`（行号均以该基线为准，`git show origin/main:<path>` 已逐条核对）。

| 事实 | 位置 | 说明 |
|---|---|---|
| env 文件被「读入但未导出」 | `scripts/reconcile-user-cache-cron.sh:74-78` | `. "$ENV_FILE" >/dev/null 2>&1 \|\| true`，**无 `set -a`** → 变量只在运行器 shell 内，未进入子进程环境 |
| 子进程是唯一的对账执行点 | `scripts/reconcile-user-cache-cron.sh:228` | `"$RECONCILE_BIN" --json --limit 20 > "$RAWS_OUT" 2> "$ERR_OUT"`（`--dry-run` 也走这一行，dry-run 分支在 `:327-338` 之后） |
| 子进程只认 env，不读文件 | `scripts/reconcile-user-cache.sh:19-20`、`:251-269`、`:316-323` | 头部只声明「真实库 env」，`need_env` 只读 `BEACONIAM_DB_NAME` / `TUNELOOP_DB_NAME`；**子脚本从不加载 `reconcile.env`** |
| 子进程缺 env 的失败形态 | `scripts/reconcile-user-cache.sh:257-259` | `fail_with 2 "missing env <name>"` → `RESULT: FAIL` + exit 2 → 运行器 `handle_failure` → 每晚建 `[Ops] 用户缓存对账失败 <date>` |
| 运行器只在自身 shell 校验两个库名 | `scripts/reconcile-user-cache-cron.sh:80-90` | `missing_env BEACONIAM_DB_NAME` / `TUNELOOP_DB_NAME` 通过，但变量未导出 → 校验通过、子进程仍失败（本 bug 的「看起来很对」来源） |
| cron 行使由 `cd REPO && <runner>`，无 env 注入 | `scripts/install-user-cache-reconcile-timer.sh:111-114` | 兜底路径完全依赖运行器自己加载 env |
| systemd 路径由 `EnvironmentFile=` 导出 | `scripts/install-user-cache-reconcile-timer.sh:56`、`:89` | 所以只有 cron / `--backend auto` 回退路径失败 |
| 默认日期在 env 加载**之前**求值 | `scripts/reconcile-user-cache-cron.sh:32`（`RECONCILE_DATE="$(date +%F)"`）对比 `:75`（env 加载） | env 文件里的 `TZ`（文档 §8.1 `:205` “宿主为 UTC 时请显式声明 `TZ`”）当前对运行器日期无效 → 一旦导出 `TZ`，运行器日期与子进程 token 日期将不一致（见 D-3） |
| 既有 harness 从不走 env 文件 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:211-217` | `run_runner` 直接把 `BEACONIAM_DB_NAME` / `TUNELOOP_DB_NAME` 放在父进程环境里 → 沙箱 `HOME` 下没有 `reconcile.env`，**env 文件导出路径 0 覆盖**（测试盲点） |
| 既有负例依赖「父进程传空值」 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:478` | `RUN_BEACONIAM_DB_NAME=''` → 断言 `MISSING_ENV`；修复后沙箱无 env 文件，仍应 `exit 2`（不得翻转） |
| 仓库内唯一同型代码 | `grep -rn '\. "\$ENV_FILE"' scripts/*.sh` → 仅 `scripts/reconcile-user-cache-cron.sh:77` | 同型缺陷无第二处；`scripts/migrate.sh:105-111` 已是 `set -a` + `source` + `set +a` 的既有写法（本单沿用它） |
| 文档 §8.1 无「必须 set -a」表述 | `git show origin/main:docs/ops/user-cache-reconcile.md` 内 `set -a` 命中数 = 0 | Issue 提到的「手工复跑需 `set -a`」只存在于**本地未提交**的 #2630 文档块（`/root/tuneloop-tools` 落位）；该块若先落地，其中的「**必须** `set -a` 导出」句必须同步改（D-6），本单断言 `R6_DOC_NO_MANUAL_EXPORT=0` 双分支覆盖 |

**结论**：缺的是「加载 → 导出」这一步，且必须与「env 在日期求值前生效」一起改，否则导出 `TZ` 会引入归档名与子进程 token 日期不一致的新缺陷。

## 变更设计（实现前锁定）

### D1 env 加载即导出（`set -a` / `set +a`）

`scripts/reconcile-user-cache-cron.sh` 的 env 加载块改为：

```bash
if [ -f "$ENV_FILE" ]; then
  set -a
  # shellcheck disable=SC1090
  if ! . "$ENV_FILE" >/dev/null 2>&1; then
    echo "WARN:ENV_FILE_LOAD_FAILED=$ENV_FILE"
  fi
  set +a
fi
```

- 采用 `set -a` 而非逐字段 `export`（Issue 方案 1）：字段清单只由文档 §8.2 与 `scripts/reconcile-user-cache.sh:16-19` 定义，运行器不再维护第二份清单。
- 加载失败不再完全静默：打印 `WARN:ENV_FILE_LOAD_FAILED=<path>`，随后仍由 `missing_env` 显式 `exit 2`（缺字段不得静默放行）。
- 子脚本自身**不**读 env 文件（保持「unit 零密钥 + 运行器注入」单一注入点，见 Out of Scope）。

### D2 导出范围与优先级（显式口径）

- 导出后，`reconcile.env` 内**所有**键对运行器派生的子进程可见（`reconcile-user-cache.sh`、`gh`、`jq`、`mktemp`、`date`）。
- 优先级：**env 文件值覆盖调用方继承值**（与 systemd `EnvironmentFile=` 覆盖 `Environment=` 一致）；`GH_BIN` / `RECONCILE_BIN` 允许由 env 文件给出并被采用。
- 运行器**控制变量**不受 env 文件支配：`RECONCILE_DATE`、`DRY_RUN` 加载后按命令行/默认值重新确定（见 D3），避免 env 文件误置 `DRY_RUN=1` 让夜间任务长期空转。

### D3 env 必须先于默认日期求值（否则引入日期不一致）

- 初始化改为 `DRY_RUN_ARG=0`、`ARG_DATE_SET=0`、`ARG_DATE=""`；`--date` 只写 `ARG_DATE` + `ARG_DATE_SET=1`，`--dry-run` 只写 `DRY_RUN_ARG=1`。
- 加载并导出 env **之后**再求 `RECONCILE_DATE="${ARG_DATE}"`（当 `ARG_DATE_SET=1`）或 `RECONCILE_DATE="$(date +%F)"`，然后执行原日期格式校验；`DRY_RUN="$DRY_RUN_ARG"` 在加载后重新赋值。
- 效果：env 文件里的 `TZ` 同时作用于运行器日期与子进程 token 日期 → 归档文件名 `${date}.json` 与 `.tokens.RECONCILE_DATE` 同口径（§8.1 `:205` 的 D10 承诺真正成立）。
- `--date ""` 负例保持：`ARG_DATE_SET=1` 且值为空 → 日期校验失败 → `MISSING_ENV=date` + exit 2（不得退化成「静默用今天」）。

### D4 新增离线 harness（红绿可证）

- 新增 `scripts/tests/test_reconcile_user_cache_cron_3254.sh`，行 `r1..r7`（见矩阵），沿用 #2625 的沙箱风格：`HOME`/`XDG_STATE_HOME` 沙箱、fake `gh`、fake 工具、fake `date`，零网络零真实库。
- 沙箱 `HOME/.config/tuneloop/reconcile.env` 由测试写入；运行子进程用 `env -u BEACONIAM_DB_NAME -u TUNELOOP_DB_NAME -u TZ` 清除继承值，确保「未预导出」是真实条件。
- fake 工具**镜像真子脚本的 env 闸门**（`BEACONIAM_DB_NAME` / `TUNELOOP_DB_NAME` 缺失即 `exit 2`），并把收到的环境写入 `RECONCILE_ENV_PROBE` 文件 → 既证「成功」，又证「值确实传到了子进程」。
- 红：`r2` 把 `git show <BASE_REF>:scripts/reconcile-user-cache-cron.sh` 取出的**修复前版本**放到沙箱跑同一场景，必须 `exit 2` + `RESULT: FAIL` + 无 probe 文件；绿：`r1` 用修复版跑同一场景必须 `RESULT: PASS` + `GH_CALLS=0`。
- `r4` 用 fake `date`：`+%F` 时 `TZ=UTC` 打印 `2030-01-01`，否则打印 `2030-01-09`；父进程 `env -u TZ` → 修复前打印 `2030-01-09`，修复后打印 `2030-01-01`（确定性区分 D3 是否真的改到顺序）。
- 既有 `..._2625.sh` / `..._2631.sh` **逐字不改**（#2631 `HARNESS_DIFF_NON_DATE_LINES=0`、`HARNESS_ASSERT_PARITY=1` 继续成立），`r7` 复跑它们证明无回归。

### D5 头部注释与 `-h` 输出

- 运行器头部注释补一行「凭据：运行器自行加载并**导出** `$HOME/.config/tuneloop/reconcile.env`（cron 兜底路径没有 `EnvironmentFile`）」。
- `-h` 用 `sed -n '2,21p' "$0"` 打印使用块（`scripts/reconcile-user-cache-cron.sh:39`）：若头部注释行数变化，必须同步该区间，保持 `-h` 输出只含使用说明。

### D6 文档口径（`docs/ops/user-cache-reconcile.md`）

- §8.1（`origin/main:188-211`）：新增「手工复跑（只读）：直接 `bash scripts/reconcile-user-cache-cron.sh --dry-run`，**无需**手工导出 env —— 运行器自行加载并导出 `reconcile.env`」。
- §8.2（`origin/main:213-224`）：在字段表后补三条口径：① 运行器用 `set -a` 导出 env 文件，子进程可见；② env 文件值覆盖继承值（与 `EnvironmentFile=` 同语义）；③ `TZ` 在导出后同时作用于运行器日期与子进程 token（D3）。
- §8.3（`origin/main:226+`）：分支表「缺 `gh` / 缺 env」行补一句「运行器自行加载并导出 env；文件缺失或字段缺失仍 `MISSING_ENV=<name>` + `exit 2`」。
- 若 #2630 的 `/root/tuneloop-tools` 落位块已在基线中存在，其中「**必须** `set -a` 导出」句必须改为「无需手工导出」，不得保留旧口径（`R6_DOC_NO_MANUAL_EXPORT=0` 判定）。

## 语义变更：被翻转的既有断言

> 依 AGENTS「语义变更：必须翻转旧断言」。

| # | 位置 | 旧断言/旧口径 | 新口径 | 理由 |
|---|---|---|---|---|
| 1 | `docs/ops/user-cache-reconcile.md` §8.1（仅存在于本地未提交 #2630 块） | 手工复跑「**必须** `set -a` 导出；子进程需要 env 可见」 | 运行器自行加载并导出，手工复跑**无需** `set -a` | 本单修复后该临时说明失效（Issue 验收方向第 4 条）；`origin/main` 无该句，落地时按 D6 写入新口径 |
| 2 | `scripts/reconcile-user-cache-cron.sh:32`（隐式口径） | 「`TZ` 由 env 文件声明即可影响运行日期」 | `TZ` 只有在 env 加载后求值才生效 → 本单把日期求值移到加载之后 | 否则导出 `TZ` 只影响子进程，制造文件名与 token 日期分裂（D3） |
| 3 | 既有 harness 的 env 传递方式 | 「父进程已 export 库名 = 覆盖了 cron 路径」 | cron 路径必须由**env 文件 → 导出 → 子进程**闭环验证 | 原测试把变量放在父进程环境，导致 0 覆盖（现状核对末三行） |
| 4 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:478` | 空库名 → `MISSING_ENV` | **保持**（不翻转）：沙箱无 env 文件时修复后仍 `exit 2` | 修复不得静默放行；`r7` 复跑守住 |

新增负例断言（旧行为不得再发生）：`R2_PREFIX_CHILD_PROBE_ABSENT=1`（修复前版本的 env 永远到不了子进程）、`R3_NO_ENVFILE_MISSING_IS_NAME=1`（缺文件仍显式失败，不得因修复而放过）、`R3_ENV_DRYRUN_IGNORED=1`（env 文件不得把夜间任务变成 dry-run）。

## Bug Reflection Matrix

| # | symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|---|
| B1 | 每晚建 `[Ops] 用户缓存对账失败 <date>`，`reconcile.env` 却完全正确 | cron 兜底或 `--backend auto` 回退（无 `EnvironmentFile=`） | `. "$ENV_FILE"` 未 `set -a` → 变量只在运行器 shell | 既有 harness 把库名放在父进程 env（`..._2625.sh:211-217`），从未走 env 文件 | `grep -rn '\. "$ENV_FILE"' scripts/*.sh` 仅本文件；`migrate.sh:105-111` 已是正确写法 | 运行器 env 加载块（`:74-78`） | `r2` 修复前版本 `exit 2` + 无 probe；`r1` 修复后 `RESULT: PASS` | R1/R2 合同行；新增 harness 每次验证「值确实到达子进程」 |
| B2 | 失败原因写 `MISSING_ENV=BEACONIAM_DB_NAME`，但同一 shell 里变量存在 | 运行器自身校验通过、子进程报缺 | 校验读的是 shell 变量，子进程读的是导出环境 | 只看运行器 stdout（`MISSING_ENV` 未出现）就以为 env 正常 | 任何「shell 设值 + 子进程消费」的组合 | 同上（导出） | `r1` 断言子进程 probe 含 env 文件值 | 合同断言用「子进程侧证据」而非运行器侧 token |
| B3 | `--dry-run` 也失败（Issue 复现命令即 dry-run） | dry-run 仍先调用子进程（`:228`） | 同 B1 | 既有 dry-run 行都自带父进程 env | 同上 | 同上 | `r1` dry-run 与实跑双分支 | 矩阵两行分离（dry-run / 实跑） |
| B4 | 运维按文档 `set -a` 手工复跑能过 → 误判「工具没问题」 | 手工操作补上了缺失的导出 | 文档把环境准备责任放在调用方 | 手工路径与 cron 路径行为不同，测试只覆盖前者 | 所有「手工可直接跑」的运维脚本 | 运行器（自动加载导出）+ 文档（去掉手工前置） | `r6` 文档断言 + `r1` 无手工导出即 PASS | D6 文档口径 + `R6_DOC_NO_MANUAL_EXPORT=0` |
| B5 | 导出 `TZ` 后归档名与 `tokens.RECONCILE_DATE` 可能不同日 | env 文件声明 `TZ`（文档 §8.1 `:205` 要求） | 日期在 env 加载前求值（`:32` vs `:75`） | 无测试覆盖 `TZ` 与日期关系 | 任何「先读默认值、后加载配置」的脚本 | 运行器初始化顺序（D3） | `r4` fake `date` 区分两种顺序 | Decision Lock D-3 + `R4_DATE_FROM_ENV_TZ=1` |
| B6 | env 文件误置 `DRY_RUN=1` 会让夜间任务长期空转 | 导出后 env 文件可覆盖运行器控制变量 | 控制变量与配置变量同处一个 shell 命名空间 | 无测试把控制变量放进 env 文件 | 任何 source 配置后不再复位控制变量的脚本 | 运行器加载后重设 `DRY_RUN`/`RECONCILE_DATE`（D2/D3） | `r3` 断言 env 文件 `DRY_RUN=1` 时仍实跑 | Decision Lock D-2 |
| B7 | env 文件写坏（语法错）时失败原因被 `>/dev/null 2>&1 \|\| true` 吞掉 | env 文件语法错误或不可读 | 加载失败完全静默 | 无负例 | 所有 `source ... \|\| true` | 运行器打印 `WARN:ENV_FILE_LOAD_FAILED` | `r3` 可后续扩展；本单以 `WARN` + `missing_env` 双层显式化 | 宪法「禁止静默吞错」 |
| B8 | 「子脚本自己读 env」这种修法会把凭据注入点复制成两份 | 图省事在 `reconcile-user-cache.sh` 里加加载 | 注入点应唯一 | 无测试约束注入点数量 | 其它 wrapper + child 组合 | 保持子脚本零配置（Out of Scope 排除） | `r7` 复跑既有用例 + `r5` unit 仍只有 `EnvironmentFile=` | Decision Lock D-1 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 cron 路径 env 导出（dry-run 与实跑） | `scripts/reconcile-user-cache-cron.sh`、`scripts/tests/test_reconcile_user_cache_cron_3254.sh` | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r1` | 沙箱 `HOME` 有完整 `reconcile.env`，父进程不导出库名 | linux bash | dry-run 与实跑均 `RESULT: PASS`、`GH_CALLS=0`；子进程 probe 含 env 文件值且文件值覆盖继承值 | R1 |
| R2 红态对照（修复前版本必须失败） | `scripts/tests/test_reconcile_user_cache_cron_3254.sh` | `..._3254.sh r2` | 同一场景跑 `git show <BASE_REF>` 取出的修复前运行器 | linux bash | `exit 2`、`RESULT: FAIL`、子进程 probe 不存在 | R2 |
| R3 负例（不得静默放行） | `scripts/reconcile-user-cache-cron.sh` | `..._3254.sh r3` | ① 无 env 文件 ② 只有 IAM 库名 ③ 子进程失败（模拟库不可达） ④ `--date ""` ⑤ env 文件 `DRY_RUN=1` | linux bash | ①② 仍 `MISSING_ENV=<name>` + exit 2；③ 建失败单 `FAILURE_ISSUE=777` + `RESULT: FAIL` + exit 2；④ `MISSING_ENV=date` + exit 2；⑤ 仍实跑（`DRY_RUN=0` 并落归档） | R3 |
| R4 env 先于默认日期求值 | `scripts/reconcile-user-cache-cron.sh`、`scripts/tests/test_reconcile_user_cache_cron_3254.sh` | `..._3254.sh r4` | 父进程 `env -u TZ`，env 文件 `TZ=UTC`，fake `date` 按 TZ 返回不同日期 | linux bash | `RECONCILE_DATE=2030-01-01`（env `TZ` 生效）、子进程 `TZ=UTC`、`RESULT: PASS` | R4 |
| R5 调度契约不变 | `scripts/tests/test_reconcile_user_cache_cron_3254.sh` | `..._3254.sh r5`（内部对安装器 `--print --backend systemd` 与 `--print --backend cron` 做静态断言，不写文件） | 安装器 `--print` 两种后端 | linux bash | unit 仍只有 `EnvironmentFile=%h/.config/tuneloop/reconcile.env`、无密钥字面量；cron 行仍无内联 env 与 `set -a`；`ExecStart` 不含 `--apply` | R5 |
| R6 文档口径 | `docs/ops/user-cache-reconcile.md` | `..._3254.sh r6` | 静态断言 | 文档 | 含「运行器自行加载并导出」；手工复跑不再要求 `set -a`（旧口径 0 处）；unit `EnvironmentFile=` 与 `TZ` 口径仍在 | R6 |
| R7 无回归（#2625 / #2631 既有 harness） | `scripts/tests/test_reconcile_user_cache_cron_3254.sh` | `..._3254.sh r7`（内部调用既有 #2625 r2 与 #2631 h1，两份文件逐字未改） | 既有 harness 复跑 | linux bash | `r2` 与 `h1` 均 `TEST_EXIT=0`；`H1_RUN1_ESCALATED=1` 且同日重跑 0 评论 | R7 |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 沙箱 `HOME` 写完整 `reconcile.env`（含 `BEACONIAM_DB_PASSWORD=env_pw`、`TZ=UTC`）；父进程 `env -u BEACONIAM_DB_NAME -u TUNELOOP_DB_NAME -u TZ` 且另置 `BEACONIAM_DB_PASSWORD=parent_pw`；fake `gh`；fake 工具写 `RECONCILE_ENV_PROBE` 并输出零差异 token | `bash scripts/reconcile-user-cache-cron.sh --dry-run`（再跑一次实跑） | `docs/evidence/3254/R1-cron-env-export.txt` | `R1_EXIT=0`、`R1_DRYRUN_RESULT_PASS=1`、`R1_DRYRUN_GH_CALLS=0`、`R1_DRYRUN_FILES_WRITTEN=0`、`R1_REAL_RESULT_PASS=1`、`R1_REAL_GH_CALLS=0`、`R1_CHILD_SAW_NAME=1`、`R1_CHILD_SAW_PASSWORD=1`、`R1_CHILD_PRECEDENCE_FILE=1` | 去掉 `set -a` → `R1_CHILD_SAW_NAME=0`、probe 缺值、`R1_DRYRUN_RESULT_PASS=0` | `# build=` / `# commit=` / `# dirty=` |
| G0-R2 | 同上，但运行器换成 `git show <BASE_REF>:scripts/reconcile-user-cache-cron.sh` 的修复前版本 | 同 G0-R1（dry-run） | `docs/evidence/3254/R2-prefix-red.txt` | `R2_PREFIX_EXIT=2`、`R2_PREFIX_RESULT_FAIL=1`、`R2_PREFIX_CHILD_PROBE_ABSENT=1` | 修复前版本意外成功 → `R2_PREFIX_EXIT` 变 0（说明 harness 没在测 env 导出） | 同上 |
| G0-R3 | ① 无 env 文件 ② env 文件只有 IAM 库名 ③ 完整 env + fake 工具 `exit 2` ④ `--date ""` ⑤ 完整 env 且含 `DRY_RUN=1` 后实跑 | G0-R1 入口按子场景切换参数 | `docs/evidence/3254/R3-negative.txt` | `R3_NO_ENVFILE_EXIT=2`、`R3_NO_ENVFILE_MISSING_IS_NAME=1`、`R3_PARTIAL_EXIT=2`、`R3_PARTIAL_MISSING_IS_NAME=1`、`R3_CHILD_FAIL_EXIT=2`、`R3_CHILD_FAIL_RESULT_FAIL=1`、`R3_CHILD_FAIL_ISSUE=777`、`R3_EMPTY_DATE_EXIT=2`、`R3_EMPTY_DATE_MISSING_IS_DATE=1`、`R3_ENV_DRYRUN_IGNORED=1` | 缺字段时放行 → `R3_PARTIAL_EXIT` 变 0；子进程失败被吞 → `R3_CHILD_FAIL_RESULT_FAIL` 变 0 | 同上 |
| G0-R4 | 父进程 `env -u TZ`；env 文件 `TZ=UTC`；fake `date`：`+%F` 且 `TZ=UTC` → `2030-01-01`，否则 `2030-01-09`；其余代理真 `date` | `bash scripts/reconcile-user-cache-cron.sh --dry-run`（不带 `--date`） | `docs/evidence/3254/R4-date-tz.txt` | `R4_EXIT=0`、`R4_DATE_FROM_ENV_TZ=1`、`R4_CHILD_TZ_UTC=1`、`R4_RESULT_PASS=1` | 把日期求值留在 env 加载之前 → 日期变 `2030-01-09`、`R4_DATE_FROM_ENV_TZ` 变 0 | 同上 |
| G0-R5 | 仓库内安装器（`--print` 无写入） | `bash scripts/install-user-cache-reconcile-timer.sh --print --backend systemd` 与 `--backend cron` | `docs/evidence/3254/R5-scheduling.txt` | `R5_UNIT_ENVFILE=1`、`R5_UNIT_SECRET_LINES=0`、`R5_CRON_NO_INLINE_ENV=1`、`R5_CRON_MARKER=1`、`R5_EXECSTART_NO_APPLY=1` | 把凭据写进 unit → `R5_UNIT_SECRET_LINES` 非 0；cron 行塞 `set -a` → `R5_CRON_NO_INLINE_ENV` 变 0 | 同上 |
| G0-R6 | 仓库内文档 | `..._3254.sh r6`（静态断言） | `docs/evidence/3254/R6-docs.txt` | `R6_DOC_SELF_LOAD=1`、`R6_DOC_NO_MANUAL_EXPORT=0`、`R6_DOC_UNIT_ENVFILE=1`、`R6_DOC_TZ_ORDER=1` | 文档保留「必须 `set -a`」→ `R6_DOC_NO_MANUAL_EXPORT` 变 1 | 同上 |
| G0-R7 | 逐字未改的既有 #2625 / #2631 harness | `..._3254.sh r7` 内部调用 `scripts/tests/test_reconcile_user_cache_cron_2625.sh r2` 与 `..._2631.sh h1` | `docs/evidence/3254/R7-regress.txt` | `R7_2625_R2_EXIT=0`、`R7_2625_R2_PASS=1`、`R7_2631_H1_EXIT=0`、`R7_2631_H1_ESCALATED=1` | 改动既有夹具或断言 → 复跑退出码非 0（#2631 `HARNESS_DIFF_NON_DATE_LINES` 同时变红） | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r1 > docs/evidence/3254/R1-cron-env-export.txt 2>&1` | `docs/evidence/3254/R1-cron-env-export.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_EXIT=0`；`R1_DRYRUN_RESULT_PASS=1`；`R1_DRYRUN_GH_CALLS=0`；`R1_DRYRUN_FILES_WRITTEN=0`；`R1_REAL_RESULT_PASS=1`；`R1_REAL_GH_CALLS=0`；`R1_CHILD_SAW_NAME=1`；`R1_CHILD_SAW_PASSWORD=1`；`R1_CHILD_PRECEDENCE_FILE=1` | 上述 token 全部取期望值 | 去掉 `set -a` 后子进程 probe 缺值，`R1_CHILD_SAW_NAME` 与 `R1_DRYRUN_RESULT_PASS` 变 0 | dev |
| R2 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r2 > docs/evidence/3254/R2-prefix-red.txt 2>&1` | `docs/evidence/3254/R2-prefix-red.txt` | exit 0；`R2_PREFIX_EXIT=2`；`R2_PREFIX_RESULT_FAIL=1`；`R2_PREFIX_CHILD_PROBE_ABSENT=1` | 修复前版本必须失败且未写出 probe | 修复前版本意外成功 → `R2_PREFIX_EXIT` 变 0（红态对照失效） | dev |
| R3 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r3 > docs/evidence/3254/R3-negative.txt 2>&1` | `docs/evidence/3254/R3-negative.txt` | exit 0；`R3_NO_ENVFILE_EXIT=2`；`R3_NO_ENVFILE_MISSING_IS_NAME=1`；`R3_PARTIAL_EXIT=2`；`R3_PARTIAL_MISSING_IS_NAME=1`；`R3_CHILD_FAIL_EXIT=2`；`R3_CHILD_FAIL_RESULT_FAIL=1`；`R3_CHILD_FAIL_ISSUE=777`；`R3_EMPTY_DATE_EXIT=2`；`R3_EMPTY_DATE_MISSING_IS_DATE=1`；`R3_ENV_DRYRUN_IGNORED=1` | 五个负例全部按上表取值 | 缺字段放行 → `R3_PARTIAL_EXIT` 取 0；子进程失败被吞 → `R3_CHILD_FAIL_RESULT_FAIL` 取 0；env 文件强制 dry-run → `R3_ENV_DRYRUN_IGNORED` 取 0 | dev |
| R4 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r4 > docs/evidence/3254/R4-date-tz.txt 2>&1` | `docs/evidence/3254/R4-date-tz.txt` | exit 0；`R4_EXIT=0`；`R4_DATE_FROM_ENV_TZ=1`；`R4_CHILD_TZ_UTC=1`；`R4_RESULT_PASS=1` | 运行器日期与子进程 `TZ` 同源（`2030-01-01`） | 日期求值留在 env 加载前 → `R4_DATE_FROM_ENV_TZ` 取 0 | dev |
| R5 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r5 > docs/evidence/3254/R5-scheduling.txt 2>&1` | `docs/evidence/3254/R5-scheduling.txt` | exit 0；`R5_UNIT_ENVFILE=1`；`R5_UNIT_SECRET_LINES=0`；`R5_CRON_NO_INLINE_ENV=1`；`R5_CRON_MARKER=1`；`R5_EXECSTART_NO_APPLY=1` | systemd 与 cron 调度契约逐项不变 | 凭据进 unit → `R5_UNIT_SECRET_LINES` 非 0；cron 行内联 env → `R5_CRON_NO_INLINE_ENV` 取 0 | dev |
| R6 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r6 > docs/evidence/3254/R6-docs.txt 2>&1` | `docs/evidence/3254/R6-docs.txt` | exit 0；`R6_DOC_SELF_LOAD=1`；`R6_DOC_NO_MANUAL_EXPORT=0`；`R6_DOC_UNIT_ENVFILE=1`；`R6_DOC_TZ_ORDER=1` | 文档写新口径且旧「必须 set -a」为 0 处 | 文档保留手工导出要求 → `R6_DOC_NO_MANUAL_EXPORT` 取 1 | dev |
| R7 | `bash scripts/tests/test_reconcile_user_cache_cron_3254.sh r7 > docs/evidence/3254/R7-regress.txt 2>&1` | `docs/evidence/3254/R7-regress.txt` | exit 0；`R7_2625_R2_EXIT=0`；`R7_2625_R2_PASS=1`；`R7_2631_H1_EXIT=0`；`R7_2631_H1_ESCALATED=1` | 既有 harness 逐字未改且全绿 | 改动既有夹具 → 复跑退出码非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3254/R1-cron-env-export.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R2-prefix-red.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R3-negative.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R4-date-tz.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R5-scheduling.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R6-docs.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3254/R7-regress.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- provenance 由本单 harness 打印（沿用 #2625/#3263 首行 `# build=1.0.<short> # commit=<sha> # dirty=<bool>`），`FIX_COMMIT` 未显式给出时取 `git log --grep="^fix(issue-3254)"`；被调用的既有 harness 输出缩进转述，因此 7 个产物首行都指向本单 fix commit。
- `docs/evidence/3254/pre-ready-3254.json` 由 `/work` 的持久 gate 报告提供（不入 Evidence Contract，避免「证据驱动 gate」自引用）。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| env 加载实现 | `git show origin/main:scripts/reconcile-user-cache-cron.sh:74-78` | 无 `set -a`；`\|\| true` 静默 |
| 子进程调用点 | 同上 `:228` | dry-run 之前执行 |
| 子脚本 env 契约 | `scripts/reconcile-user-cache.sh:16-20`（文档注释）、`:251-269`、`:316-323` | 只读 env，不读文件；仅两个库名必填，host/port/user 有默认值 |
| 子脚本失败形态 | `scripts/reconcile-user-cache.sh:257-259` | `fail_with 2 "missing env <name>"` |
| cron 行生成 | `scripts/install-user-cache-reconcile-timer.sh:111-114` | `cd REPO && CRON_BIN >> LOG`，无 env |
| unit 生成 | 同上 `:56`、`:89` | `EnvironmentFile=%h/.config/tuneloop/reconcile.env` |
| 既有 `set -a` 写法 | `scripts/migrate.sh:105-111` | 仓库既有 idiom，直接沿用 |
| 既有 harness 风格 | `scripts/tests/test_reconcile_user_cache_cron_2625.sh:211-217`、`..._2631.sh:150-151` | 沙箱 `HOME`/`XDG_STATE_HOME` + fake `gh`/fake 工具；本单复用风格但**不改这两份文件** |
| #2631 冻结守卫 | `scripts/tests/test_reconcile_user_cache_cron_2631.sh:400-441` | `HARNESS_ASSERT_PARITY=1`、`HARNESS_DIFF_NON_DATE_LINES=0` |
| 文档锚点 | `git show origin/main:docs/ops/user-cache-reconcile.md` §8.1 `:188-211`、§8.2 `:213-224`、§8.3 `:226+` | `set -a` 命中 0 处（旧口径只在本地未提交 #2630 块） |

**差异核对与损坏输入拒绝**

- 子脚本必须继续「零配置」：不得让它自己加载 `reconcile.env`（凭据注入点唯一，Out of Scope 明确排除）。
- env 文件缺失/字段缺失仍必须 `MISSING_ENV=<name>` + exit 2；导出只能改变「可见性」，不能改变「必填校验」。
- `--date ""` 必须继续 `MISSING_ENV=date` + exit 2（`ARG_DATE_SET` 语义，禁止静默回退今天）。
- env 文件不得覆盖 `DRY_RUN` / `RECONCILE_DATE`（D2/D3），否则夜间任务可能长期空转或写错日期。
- 既有 harness 逐字不改：任何「为了让新用例变绿」而修改 `..._2625.sh` / `..._2631.sh` 的行为都不接受。

**工具预检（light 边界）**

- 只用 `gh issue view`、`git show/log/status`、`grep`、`sed`、`ls`；未执行任何测试、`bash -n`、全量 pre-ready，也未创建 worktree。
- 由于 `docs/ops/user-cache-reconcile.md` 在本机主工作树有**未提交**改动（#2630 落位块），`/work` 必须在新 worktree（基于 `origin/main`）上改文档，禁止把该未提交 hunk 混入本单提交。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D-1 注入点唯一 | 只有运行器加载并导出 env；`reconcile-user-cache.sh` 保持不读文件 | architect | 本计划 accept | 子脚本自读 env → 凭据注入点复制成两份，`R5_UNIT_ENVFILE` 语义失效 |
| D-2 控制变量优先 | 加载后强制 `DRY_RUN="$DRY_RUN_ARG"`、`RECONCILE_DATE` 取 `ARG_DATE` 或今天；env 文件不得覆盖 | architect | 本计划 accept | 允许 env 文件决定 dry-run/日期 → `R3_ENV_DRYRUN_IGNORED` 取 0，夜间任务可静默空转 |
| D-3 env 先于日期求值 | 日期默认值在 env 加载之后求，`TZ` 对运行器与子进程同源 | architect | 本计划 accept；否则导出 `TZ` 会造成文件名与 token 日期分裂 | 顺序不变 → `R4_DATE_FROM_ENV_TZ` 取 0 |
| D-4 导出优先级 | env 文件值覆盖继承值（与 systemd `EnvironmentFile=` 同语义）；`GH_BIN` / `RECONCILE_BIN` 可被 env 文件指定 | architect | 本计划 accept | 改成「继承值优先」→ `R1_CHILD_ENV_PRECEDENCE` 取期望之外的取值 |
| D-5 失败仍 fail-closed | 缺文件/缺字段/子进程失败一律 `RESULT: FAIL` + exit 2，不因导出而放行 | architect | 本计划 accept | 任何负例变绿 → `R3_*` 判红 |
| D-6 文档与 #2630 交互 | 文档只写「运行器自行加载并导出 + 无需手工 set -a」；若基线含 #2630 落位块，其「必须 set -a」句必须改 | architect | 本计划 accept | 保留旧句 → `R6_DOC_NO_MANUAL_EXPORT` 取 1 |
| D-7 既有 harness 冻结 | `..._2625.sh` / `..._2631.sh` 逐字不变 | architect | 本计划 accept（依据 `docs/evidence/2631/plan.md:165`） | 改动 → #2631 R6 守卫失效，本单不得 ready |
| D-8 无契约/迁移变更 | 不改 API / 模型 / 枚举 / 迁移 / 后端代码；不改 `gh` 调用契约 | architect | 已核对上述路径只读 | 若实现需要改后端或工具 → 本计划失效，回 Architect |

## Out of Scope

- 目标机 `/root/tuneloop-tools/scripts/` 的文件覆盖与首夜实跑验证（部署侧，`#2630` 跟踪；本单只保证仓库内脚本与测试正确）。若 #2630 的落位块先合入，其块内「必须 `set -a`」句按 D-6 一并改为新口径，不改落位/权限内容。
- 让 `scripts/reconcile-user-cache.sh` 自己加载 `reconcile.env`（会复制凭据注入点，见 D-1）。
- Issue 方案 2「逐字段显式 `export`」（需维护第二份字段清单，与文档 §8.2 漂移风险）。
- `--apply` 修复通道与 `#2624` 流程（判定/写库口径不动）。
- 其它 wrapper 的同类改造：`grep -rn '\. "\$ENV_FILE"' scripts/*.sh` 全仓仅本文件一处，无第二处需改。
- 告警/升级语义（`#3263` 的 token 集与降级口径不动）。

## Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 运行器修复 | `scripts/reconcile-user-cache-cron.sh` |
| 新增测试 | `scripts/tests/test_reconcile_user_cache_cron_3254.sh` |
| 文档 | `docs/ops/user-cache-reconcile.md` |
| 计划 | `docs/evidence/3254/plan.md` |
| 证据 | `docs/evidence/3254/R1-cron-env-export.txt` |
| 证据 | `docs/evidence/3254/R2-prefix-red.txt` |
| 证据 | `docs/evidence/3254/R3-negative.txt` |
| 证据 | `docs/evidence/3254/R4-date-tz.txt` |
| 证据 | `docs/evidence/3254/R5-scheduling.txt` |
| 证据 | `docs/evidence/3254/R6-docs.txt` |
| 证据 | `docs/evidence/3254/R7-regress.txt` |
| 证据元数据 | `docs/evidence/3254/evidence.json` |
| gate 报告 | `docs/evidence/3254/pre-ready-3254.json` |

### Workload

- Size: S
- Basis: 1 个 shell 运行器（3 处：env 加载导出、初始化顺序/控制变量、头部注释与 `-h` 区间）+ 1 个离线 harness（7 行）+ 1 个文档（§8.1/§8.2/§8.3 三段）+ 7 行证据；无迁移、无外部依赖、无 Go/前端改动
- Confidence: high

## Dependencies

- none

*Model: deepseek/flash*



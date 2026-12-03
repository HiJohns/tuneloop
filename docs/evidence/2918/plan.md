## Accepted Plan — #2918 其余 verify 执行器接入零用例守卫（Rev.4：Rev.3 基础上逐条登记 base 清点补齐的接线文件与认领基线元数据）

**Rev.4 变更（root_cause: `plan_gap`，来源 #2918 `/work` 执行期 P6）**：Rev.3 的 `### Files` 只逐个登记了
base `7ab31c678` 的 141 个执行器快照；本单 claim-time base 为 `07d6be1f6`，`--freeze-batches` 清点的未接入
执行器为 **144** 个。Rev.3 §8 已授权「base 前进时按 base 清点一并接线」，但 P6 只接受逐条登记，故 Rev.4
把 3 个补齐文件与 `docs/evidence/2918/claim-base.json` 写入 `### Files`。**实现面、判据、矩阵、Evidence
Contract 与 Decision Lock 均不变**；R3/R7 的 token 与断言保持 Rev.3 口径（数值由工具产出）。

### 0. 结论与范围

**背景**：#2852 建立了「零用例 = 假绿」判据（`scripts/go-test-guard.sh`，判据只来自运行日志计数），
但其 Decision Lock D4 把接线范围限定在本单 3 个执行器，Out of Scope 写「其余按需另立 Issue」。
本单是该 follow-up：把同一判据推广到**其余全部** `go test` 证据执行器。

**Rev.3 修正（root_cause: `fixture_mismatch`，来源 #2918 Escalation Packet）**：Rev.2 把
**解析器相关的精确计数**写进了验收（`BATCH1/2/3_FILES=50/82/9`、`VARIABLE_GE_262`、`INVOCATIONS_GE_536`）。
Architect 在本轮用 3 个独立解析变体（A 切分含注释 / B 切分跳注释 / C 切分跳注释+echo）复算
`7ab31c678`，得到字面/变量/无选择器/冒烟 = `118/240/185/46`、`118/239/143/46`、`87/205/93/38`，
主类别批规模 = `51/77/13`、`51/77/13`、`47/76/18`；Escalation 独立复算为 `53/75/13`、`52/74/15`。
**没有任何变体落在 50/82/9 与 262**，即 Rev.2 把「估计值」当成了「可复现 fixture」。

**结构性纠正（D13）**：清点数字**一律由工具产出**，契约只断言
①**解析器无关的文件集事实**（`git grep` 口径的精确/下界）、②**恒等式**（合计 = 未接入数、分类求和 = 调用点总数、
diff 行数 = 2×文件数）、③**宽松下界**（防扫描器整体失灵）、④**确定性**（两次运行逐字节一致）。
`go test` 调用点分类与批规模是 **report-only**，写进 artifact 供人读，**不再作为精确期望值**。

**只读清点（base = `git merge-base origin/develop HEAD`；数字由工具产出，本单参考值仅供人读）**：

| 项 | 契约口径（R3/R7 断言） | 本单参考值（report-only；取自 base `7ab31c678`；当前 `develop` 已增至 215 总数 / 147 含 `go test`，故一律不写死）|
|----|------------------------|---------------------------|
| `verify-` 前缀脚本总数 | 不设阈值（仓库增长中）| 213 |
| 其中含 `go test` | `WITH_GO_TEST_GE_145=1` | 145 |
| 已 source 守卫（#2852）| `GUARDED_BEFORE=4` + `GUARDED_NAMES_MATCH=1`（名单精确）| 4：`verify-2375/2454/2461/2852.sh` |
| **未接入（本单范围）** | `UNGUARDED_IDENTITY=1`（= 含 `go test` − 已接入）＋ `BATCH_TOTAL_MATCH_UNGUARDED=1` | 141 |
| `go test` 调用点总数 | `CATEGORY_SUM_IDENTITY=1` + `INVOCATIONS_GE_FILES=1` + `RAW_GO_TEST_OCCURRENCES_GE_400=1`（原始行口径实测 572）| 423–589（视解析变体）|
| 字面 / 变量 / 无选择器 / 编译冒烟 | `LITERAL_GE_50`、`VARIABLE_GE_100`、`NO_SELECTOR_GE_50`、`COMPILE_SMOKE_GE_30`（宽松下界）| ≈118 / ≈239 / ≈143 / ≈46 |
| 批规模 S/V/F | 三份冻结清单：`BATCH_NONEMPTY=3`、`BATCH_LISTS_DISJOINT=1`、`BATCH_INVENTORY_MATCH=1` | ≈51 / ≈77 / ≈13 |

**方案（三层，判据仍只有一处）**：

1. **运行期判据（唯一门禁）**：`scripts/go-test-guard.sh` 扩展为「可 source 的运行时守卫」——
   source 后定义 `go()` 包装器，拦截 `go test`，把输出复制到临时日志，用 `gtg_verify_log` 判定
   「这次到底跑了几个用例」；零用例 / 全 skip / 无 test 文件 → 打印计数 + `# RESULT: FAIL (...)` 并返回 1。
   编译冒烟（`-run '^$'`、`-c`、`-o`）显式豁免并打印 `ZERO_CASE_GUARD: exempt (compile-smoke)`。
2. **接线**：base 清点出的**全部未接入**执行器（Rev.2 base 快照 141 个；base 前进时由冻结清单补齐）
   各 **+2 行（注释 + source）**，不改任何其它逻辑、不改产物路径、不改退出码语义。
3. **一次性清点（report-only）**：`scripts/audit-verify-guard.py` 产出未接入执行器的调用点清单与
   「选择器 → `backend/**/*_test.go` 符号」存活报告，用于证明没有残留死选择器；按 #2852 D1
   它**不作为常驻门禁**（静态扫描噪声大），常驻判据只有第 1 层的运行日志计数。

**为什么不是「逐调用点改写成 `run-go-test-verified.sh`」**：调用点分散在 140+ 个文件（Rev.2 base 单文件 1–16 处），形态含
`run_heavy`/`heavy` 包装、`bash -c` 字符串、`--affected-cmd` 字符串、`OUT=$(… go test …)` 命令替换、
函数封装（`go_handlers_test()`）与 `PIPESTATUS` 退出码；逐点改写会产生 500+ 处语义敏感改动
（重定向、产物路径、退出码），风险与返工远高于一次性 shim，且**新写执行器仍会回退**。shim 把接线面
压到每文件 1 行、判据只有一处，并且未来新增的 `go test` 调用自动被覆盖。因此本单同时提供显式入口
`scripts/run-go-test-verified.sh`，供包装器不可达的调用点（`env`/`command`/`sh -c`）使用；本单不改写
既有调用点（D2）。

**明确不做**：不改任何业务代码（`backend/**`、`frontend-*/**`）、不改任何测试、不改 `#2852` 已通过的
守卫判据与 4 个已接入执行器、不重写任何其它 Issue 已提交的 artifact/bundle、不改任何共享校验器
（`plan-lint.sh`、`pre-ready-check.sh`、`evidence-artifacts.sh`、`work_deps.sh` 等）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（只读核对，base=`origin/develop`） |
|----|------------------------------------------|
| 文件范围权威 | `git ls-tree origin/develop scripts/` 的 `scripts/verify-*.sh`；`git grep -l 'go test'` 取含调用者 |
| 判据权威 | 运行日志计数（`^=== +RUN +(Test\|Example\|Benchmark)`、`^ *--- +(PASS\|FAIL\|SKIP): `、`^ok[[:space:]]`、`\[no tests to run\]`、`\[no test files\]`）；不看选择器文本、不看退出码 |
| 用例符号权威 | `backend/**/*_test.go` 的 `^func (Test\|Example\|Benchmark)…`；包归属 = 文件所在目录 |
| 调用点形态分布 | 分类**由工具产出**（`audit-verify-guard.py --out`），计划不写死：本单 3 个解析变体复算为字面 118/118/87、变量 240/239/205、无选择器 185/143/93、冒烟 46/46/38；契约只断言 `CATEGORY_SUM_IDENTITY=1` 与宽松下界（R3）|
| 已接入基线 | 4 个文件 source `go-test-guard.sh`（名单精确：`verify-2375/2454/2461/2852.sh`）；`go-test-guard.sh --self-test` 现有 9 个 token（`ZERO_TESTS_FAIL` 等）被 `verify-2852.sh r1` 断言，本单**必须保持** |
| 死选择器现状（静态） | 字面选择器 + case 表解析出的选择器逐个按目标包匹配：`DEAD=0`；`verify-2454.sh` 的 3 个 `_500` 选择器是 beaconiam 上游 gated（#2852 R6 已登记，本单 allowlist 精确 3 条），其余为动态拼接（`DYNAMIC`）|
| 编译冒烟豁免面 | `-run '^$'` 形态按工具产出（本单复算 38–46 处），契约断言 `COMPILE_SMOKE_GE_30=1`；`go test -c`/`-o` 形态 0 处 |
| 包装器不可达面 | `bash -c "… go test …"` 4 处、`--affected-cmd "… go test …"` 5 处、`env … go test` 1 处；本单靠 `export -f go` 覆盖 `bash -c`，其余记入 R7 的 `INDIRECT` 计数并注明理由 |
| 抽取工具盲区 | 静态清点只解析字面量 + `case` 表 `TEST=…` 定义；动态拼接（`TEST="…_$ID"`）、`exec` 经 `heavy-lock` 的二进制路径、`sh -c` 子进程**无法静态证明**，一律计入 `DYNAMIC`/`INDIRECT` 并由运行期守卫兜底 |
| 损坏输入拒绝 | 产物缺 `=== RUN` 且缺 `--- PASS:`（verbose）或含 `[no tests to run]` 且无一条真实 `ok`（non-verbose）⇒ 判 FAIL；守卫日志文件不存在 ⇒ `TESTS_EXECUTED=0` ⇒ FAIL |
| 重命令 | 本单不动 Go/JS 源码，行级命令只有 middleware 包的真实测试运行（R2 夹具，秒级、无 PG）与 `verify-2423.sh r1`（services 纯函数，无 PG）；如执行器需要重命令，统一经 `heavy-run.sh`（host 锁）|
| 分支 base | `git merge-base origin/develop HEAD` 作为 R3 基线清点与 R8 diff 形态的比较基准（不依赖可能前进的 `origin/develop`）|

### 2. Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 判据唯一 = 运行期日志计数，实现只在 `scripts/go-test-guard.sh`；静态清点只作报告，不作常驻门禁 | Architect | 本计划接受即锁定（与 #2852 D1 一致）| 把静态扫描做成门禁会重复 #2852 实测的 113:6 噪声，导致 gate 长期红 → 回 Architect |
| D2 接线方式 = source-once shim（每文件 +2 行）＋显式入口只用于包装器不可达点；**不改写**既有测试调用点 | Architect | 本计划接受即锁定 | 逐点改写会让改动面从「每文件 2 行」扩到数百处语义敏感改动（重定向/退出码/产物路径），无法在单轮内可靠验收 |
| D3 非 verbose 判定：`[no tests to run]` 覆盖全部 `ok` 行、或全部为 `[no test files]`、或无任何 `ok` 行 ⇒ FAIL；存在 ≥1 条不含该标记的 `ok` 行 ⇒ PASS | Architect | 本计划接受即锁定 | 若对多包运行误判为 FAIL，全包行会集体变红 → 以 R2 的 `FULL_PKG_EXIT=0` 反证 |
| D4 编译冒烟豁免：`-run '^$'` / `-c` / `-o` 显式 `ZERO_CASE_GUARD: exempt (compile-smoke)`，不计入 PASS/FAIL | Architect | 本计划接受即锁定 | 不豁免会让 47 处编译冒烟全部变红（它们本来就不跑用例）|
| D5 全 skip 判红沿用 #2852 D9；`--self-test` 现有 9 个 token 值不得改变（`verify-2852.sh r1` 依赖）| Architect | 本计划接受即锁定 | 改 token 名会让已关闭的 #2852 证据行（`SELFTEST=PASS`）失效 |
| D6 source 不得改变调用方 shell 选项（`set -u`/`pipefail`/`-e` 状态快照并恢复）| Architect | 本计划接受即锁定 | 否则会给全部被接线脚本引入未审计的 shell 语义变化 |
| D7 包装器不可达点（`heavy-lock` 内部 `exec`、`sh -c`、`env -i`）不在本单逐点改造，记入 `INDIRECT` 并由 R7 输出计数 | Architect | 本计划接受即锁定 | 需要覆盖时另立 Issue（涉及 `heavy-lock.sh` 的 `exec` 语义）|
| D8 死选择器静态清点为一次性报告：`DEAD_UNEXEMPTED=0`，`verify-2454.sh` 的 3 个上游 gated 选择器登记在 allowlist（`GATED_DEAD=3`）| Architect | 本计划接受即锁定 | 不登记 allowlist 会把上游跨仓前置算成本单缺陷 → 假红 |
| D9 只加 2 行/文件，不改任何执行器的产物路径、token、退出码；`git diff` 形态由 R8 固化为**恒等式**（`ADDED_LINES = 2 × VERIFY_FILES_CHANGED`、`REMOVED_LINES=0`、`NON_CONVERSION_HUNKS=0`），绝对值只作 report-only | Architect | 本计划接受即锁定 | 任何顺手改动都会让已验证执行器的既有合同失去证据 |
| D10 不重写历史 artifact/bundle（沿用 #2852 D8）；R9 的重跑产物落 `docs/evidence/2918/regen-2423/` | Architect | 本计划接受即锁定 | 重写会让已关闭 Issue 的 bundle 失配（#2852 已实测 16→20 problem(s)）|
| D11 常驻强制（新执行器必须 source 守卫）不在本单落地：它需要改共享 pre-ready 或跨仓配置 | Architect | 本计划接受即锁定；收口时写入完成摘要 | 只做审计 + 文档约定；standalone 门禁另立 follow-up |
| D12 本单不拆 Issue：同一机制 + 每执行器 1 行接线 + 3 批 gate | Architect | 本计划接受即锁定 | 拆成 4 个子任务会让同一判据被 4 次验收，且子任务会触发 P20 的全量痕迹检查 |
| D13 **清点数字不得写死**：R3/R4–R6/R7/R8 的计数值一律由工具产出，契约只用「解析器无关的文件集事实 + 恒等式 + 宽松下界 + 确定性」断言；批清单内容由工具冻结，`BATCH_FILES` 只允许来自清单行数 | Architect | 本计划接受即锁定（Rev.3 结构性修正）| 再次写死解析器相关精确值（50/82/9、262）会复现本单 `fixture_mismatch`：任何独立复算都对不上 → 回 Architect |
| D14 主类别归属 = S（有字面选择器）> V（有变量/case 表选择器）> F（其余），单文件只进一批；已接入的 4 个文件不进批 | Architect | 本计划接受即锁定 | 归属规则不唯一会让同一文件的批次归属漂移，`BATCH_INVENTORY_MATCH` 失去意义 → 回 Architect |

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `scripts/go-test-guard.sh`（扩展为「可 source 的运行时守卫」，判据不变）

保持现有对外面（`--log` / `--self-test` / `gtg_require_ran` / 9 个自检 token 值不变），新增：

```
gtg_verify_log <log> <label>
  verbose（存在 '^ *--- (PASS|FAIL|SKIP): ' 或 '^=== RUN '）：沿用 gtg_require_ran 判据
  json   （存在 '"Action":"pass"' 且 '"Test":'）：按 JSON 事件计数
  non-verbose（默认）：见 D3
  输出 TESTS_EXECUTED= / TESTS_PASSED= / TESTS_SKIPPED= / ZERO_CASE_GUARD=PASS|FAIL|exempt
  失败追加 '# RESULT: FAIL (<label>: <reason>)'，返回 1

go() 包装器（source 后自动启用，GTG_DISABLE=1 可关；GTG_WRAP_ACTIVE 防重入）
  仅拦截 `go test`；其余子命令原样 command go "$@"
  豁免：-run '^$' / -run=^$ / -c / -o → ZERO_CASE_GUARD=exempt (compile-smoke)
  正常：输出旁路复制到 $GTG_LOG_DIR（默认 $TMPDIR/gtg）→ gtg_verify_log → 返回合并后的退出码
  export -f go（覆盖 bash -c 子进程）
source 语义：进入时快照 `set +o`，退出前恢复（D6）
```

验证：R1（自检红绿 7 夹具）、R2（真实测试运行四种形态）。

#### 3.2 `scripts/run-go-test-verified.sh`（显式入口）

`--workdir <dir> --pkg <pkg> [--selector <re>] [--artifact <path>] [--label L] [--verbose] [--compile-smoke]`：
固定 `-count=1`，tee 到 `--artifact`（可选，缺省仍 tee 到临时日志），调用 `gtg_verify_log`，退出码 =
测试运行或守卫失败。供包装器不可达点与未来新执行器使用。验证：R2 的 `RUNNER` 分段。

#### 3.3 `scripts/audit-verify-guard.py`（一次性清点 + strict 覆盖检查）

- `--ref <git-ref>`（默认 `HEAD`）：用 `git show <ref>:<path>` 读文件，基线可复现；
- `--out <tsv>`：`FILE<TAB>INVOCATIONS<TAB>LITERAL<TAB>VARIABLE<TAB>NO_SELECTOR<TAB>COMPILE_SMOKE<TAB>GUARD<TAB>INDIRECT`；
- `--strict`：任一含 Go 测试调用的 `verify-*.sh` 未 source 守卫或未调用 runner ⇒ exit 1；
- `--selectors`：解析字面量 + `case` 表 `TEST=…` 定义 → 按目标包匹配 `backend/**/*_test.go` 符号，
  输出 `RESOLVED/DYNAMIC/DEAD/GATED`（allowlist：`docs/evidence/2918/selector-allowlist.txt`）；
- `--self-test`：在 `tmp/` 生成合成夹具（未接守卫的文件 / 死选择器文件 / 已接守卫文件），断言
  `DETECTS_UNGUARDED=1`、`DETECTS_DEAD_SELECTOR=1`、`GUARDED_NOT_FLAGGED=1`——每批 gate 的负例断言来源；
- `--freeze-batches <dir>`：按**主类别**（D14 定义）把未接入文件写成 `batch-1-files.txt`（S）/ `batch-2-files.txt`（V）/
  `batch-3-files.txt`（F），**每份内部按 `LC_ALL=C` 排序**，供 `BATCH_FILES` 与 R4–R6 消费；
- 引号感知的调用切分（`|`/`)`/`;`/`&`/重定向），子用例选择器按首个 `/` 段判定（D2 口径）。

**D14 主类别（disjoint，单文件只进一批）**：S = 至少一处字面选择器调用；V = 无字面但至少一处变量/case 表选择器调用；
F = 只剩无选择器全包调用 / 编译冒烟。已 source 守卫的 4 个文件**不进任何批**。
**确定性（D13）**：同一 ref 连续两次运行 `--out`／`--freeze-batches` 必须逐字节一致（`TOOL_DETERMINISTIC=1`），
排序与输出不得依赖 locale、文件系统顺序或 Python `set` 迭代顺序。

验证：R3–R7。

#### 3.4 执行器接线（+2 行/文件，范围 = base 清点）+ 批划分

插入位置：**shebang 之后第 2–3 行**，逐字如下（已 source 守卫的 4 个文件不动）：

```
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
```

批次（按 D14「主类别」disjoint 划分，冻结为 `docs/evidence/2918/batch-<n>-files.txt`；**文件数由工具冻结，不在计划里写死**）：

| 批 | 主类别 | 文件数（R3 从冻结清单读取） | 含义 |
|----|--------|------------------------------|------|
| 1 | S | `BATCH_FILES`（本单参考 ≈51）| 至少一处字面选择器调用（最高假绿风险面）|
| 2 | V | `BATCH_FILES`（本单参考 ≈77）| 变量/case 表选择器调用（#2375 同类缺陷面）|
| 3 | F | `BATCH_FILES`（本单参考 ≈13）| 只有无选择器全包调用 / 编译冒烟混合 |

契约断言：`BATCH_TOTAL_MATCH_UNGUARDED=1`（三份清单合计 = base 未接入数）、`BATCH_LISTS_DISJOINT=1`、
`BATCH_NONEMPTY=3`、`BATCH_INVENTORY_MATCH=1`（每个列出的文件在 base 清点里含 `go test` 且主类别与批一致）。

验证：每批 R4/R5/R6（`BATCH_UNGUARDED=0` + `BATCH_FILES_MATCH_LIST=1` + `AUDIT_SELFTEST_DETECTS_UNGUARDED=1`）；整体 R7/R8。

#### 3.5 `scripts/verify-2918.sh`（本单证据执行器，行 r1–r9）

- `r1` 守卫自检（verbose 零/真/全 skip + non-verbose 零/真 + json + 编译冒烟豁免）；
- `r2` shim 运行期四形态（真选择器 / 死选择器 / 无选择器全包 / 编译冒烟），夹具脚本
  `scripts/fixtures/gtg-synthetic-executor.sh`（`tmp/` 生成调用方，真实 middleware 包测试运行）；
- `r3` 基线清点（`--ref <merge-base>`）+ 冻结批清单一致性（恒等式 + 确定性 + 解析器无关事实）；
- `r4`/`r5`/`r6` 批 1/2/3 覆盖审计（含 `--self-test` 负例）；
- `r7` HEAD strict 审计（`UNGUARDED_FILES=0` + `GUARDED_EQ_TOTAL=1`）+ 选择器存活清点（`DEAD_UNEXEMPTED=0` / `GATED_DEAD=3`）；
- `r8` `bash -n` 全部被改/新增脚本 + `py_compile` + diff 形态恒等式（`ADDED_LINES = 2 × VERIFY_FILES_CHANGED`、`/0`）；
- `r9` 真实执行器回归：`OUT_DIR=docs/evidence/2918/regen-2423 bash scripts/verify-2423.sh r1`
  （services 纯函数，无 PG），断言既有 `--- PASS:` 行仍在 + 新增 `ZERO_CASE_GUARD=PASS` /
  `TESTS_EXECUTED>=1` + 历史 `docs/evidence/2423/R1-t23.txt` sha256 未变。

每行产物首行 provenance，末行 `RESULT: PASS|FAIL`；行间失败返回非 0。

#### 3.6 计划源同步（前置）

生成任何证据前，`/work` 必须把本计划写入 `docs/evidence/2918/plan.md`
（`scripts/plan-source.sh --issue 2918 --fresh` 自检；`E_PLAN_STALE` 按 `REFRESH:` 刷新后重试）。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 判据红绿：verbose 零用例/全 skip FAIL、真用例 PASS、non-verbose 零 FAIL、json PASS、编译冒烟 exempt | `scripts/go-test-guard.sh`、`scripts/verify-2918.sh` | `bash scripts/verify-2918.sh r1` | 合成日志 7 夹具 | 证据执行器（bash） | `SELFTEST=PASS`、`VERBOSE_ZERO_EXIT=1`、`VERBOSE_ZERO_MARKER=1`、`ALL_SKIP_EXIT=1`、`VERBOSE_REAL_EXIT=0`、`NONVERBOSE_ZERO_EXIT=1`、`NONVERBOSE_REAL_EXIT=0`、`JSON_SELECTOR_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1` | R1 |
| R2 shim 运行期：真选择器 PASS、死选择器 FAIL、无选择器全包 PASS、编译冒烟 exempt | `scripts/go-test-guard.sh`、`scripts/fixtures/gtg-synthetic-executor.sh`、`scripts/run-go-test-verified.sh` | `bash scripts/verify-2918.sh r2` | 真实 Go 测试运行（middleware 包，无 PG）| 后端（middleware）| `REAL_SELECTOR_EXIT=0`、`REAL_SELECTOR_EXECUTED_GE1=1`、`DEAD_SELECTOR_EXIT=1`、`DEAD_SELECTOR_MARKER=1`、`FULL_PKG_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RUNNER_EXIT=0` | R2 |
| R3 基线清点：解析器无关的文件集事实 + 恒等式 + 确定性 + 冻结批清单一致性（不写死计数）| `scripts/audit-verify-guard.py`、`scripts/verify-2918.sh` | `bash scripts/verify-2918.sh r3` | base = `git merge-base origin/develop HEAD` | 仓库（python3 + git）| `GUARDED_BEFORE=4`、`GUARDED_NAMES_MATCH=1`、`WITH_GO_TEST_GE_145=1`、`UNGUARDED_IDENTITY=1`、`RAW_GO_TEST_OCCURRENCES_GE_400=1`、`INVOCATIONS_GE_FILES=1`、`CATEGORY_SUM_IDENTITY=1`、`LITERAL_GE_50=1`、`VARIABLE_GE_100=1`、`NO_SELECTOR_GE_50=1`、`COMPILE_SMOKE_GE_30=1`、`TOOL_DETERMINISTIC=1`、`BATCH_TOTAL_MATCH_UNGUARDED=1`、`BATCH_LISTS_DISJOINT=1`、`BATCH_NONEMPTY=3`、`BATCH_INVENTORY_MATCH=1`、`BATCH_LISTS_MATCH_BASELINE=1` | R3 |
| R4 批 1（S 类）覆盖审计 + 负例自检 | `scripts/verify-2918.sh`、`docs/evidence/2918/batch-1-files.txt` | `bash scripts/verify-2918.sh r4` | 修后 HEAD，冻结 S 类清单 | 仓库（python3 + grep）| `BATCH=1`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1` | R4 |
| R5 批 2（V 类）覆盖审计 + 负例自检 | `scripts/verify-2918.sh`、`docs/evidence/2918/batch-2-files.txt` | `bash scripts/verify-2918.sh r5` | 修后 HEAD，冻结 V 类清单 | 仓库（python3 + grep）| `BATCH=2`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1` | R5 |
| R6 批 3（F 类）覆盖审计 + 负例自检 | `scripts/verify-2918.sh`、`docs/evidence/2918/batch-3-files.txt` | `bash scripts/verify-2918.sh r6` | 修后 HEAD，冻结 F 类清单 | 仓库（python3 + grep）| `BATCH=3`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1` | R6 |
| R7 HEAD strict 覆盖 + 死选择器清点（allowlist 3 gated）| `scripts/audit-verify-guard.py`、`scripts/verify-2918.sh`、`docs/evidence/2918/selector-allowlist.txt` | `bash scripts/verify-2918.sh r7` | 修后 HEAD（全部含 Go 测试调用的 `verify-*.sh`）| 仓库（python3 + git）| `TOTAL_FILES_WITH_GO_TEST_GE_145=1`、`GUARDED_EQ_TOTAL=1`、`UNGUARDED_FILES=0`、`DEAD_UNEXEMPTED=0`、`GATED_DEAD=3`、`AUDIT_SELFTEST_DETECTS_DEAD_SELECTOR=1` | R7 |
| R8 语法 + diff 形态恒等式（每文件 +2/-0，无其它 hunk）| `scripts/verify-2918.sh`、`scripts/go-test-guard.sh`、`scripts/run-go-test-verified.sh` | `bash scripts/verify-2918.sh r8` | 修后 HEAD + `git diff <base>..HEAD` | 仓库（bash + python3 + git）| `BASH_N_FILES_GE_141=1`、`BASH_N_FAIL=0`、`PY_COMPILE_OK=1`、`VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=1`、`ADDED_LINES_EQ_2X=1`、`REMOVED_LINES=0`、`NON_CONVERSION_HUNKS=0` | R8 |
| R9 真实执行器回归：既有 PASS 行仍在 + 守卫标记出现 + 历史产物未动 | `scripts/verify-2918.sh`、`scripts/verify-2423.sh` | `bash scripts/verify-2918.sh r9` | `OUT_DIR=docs/evidence/2918/regen-2423`，services 纯函数用例 | 后端（services）| `EXECUTOR_EXIT=0`、`REAL_PASS_LINE=1`、`SHIM_MARKER=1`、`TESTS_EXECUTED_GE1=1`、`HISTORICAL_UNTOUCHED=1` | R9 |
| R10 门禁：pre-ready 全 PASS（P12 合同完整、P13 push、P20 N/A）| `docs/evidence/2918/evidence.json`、`docs/evidence/2918/pre-ready-2918.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2918 --summary-file docs/evidence/2918/work-summary.md --changed-files docs/evidence/2918/changed-files.txt --evidence-file docs/evidence/2918/evidence.json --report docs/evidence/2918/pre-ready-2918.json` | 修后 HEAD（干净树）| 仓库 + pre-ready gate | `RESULT: PASS`、P12/P13/P20 全 PASS（P20 = `na`）| R10 |

### 5. G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 7 段合成日志：verbose 零匹配（`ok … [no tests to run]`）、verbose 真用例（`=== RUN` + `--- PASS:`）、verbose 全 skip（`--- SKIP:`）、non-verbose 零匹配、non-verbose 真用例（`ok … 0.01s`）、json 真用例（`{"Action":"pass","Test":"…"}`）、`-run '^$'` 编译冒烟 | `bash scripts/verify-2918.sh r1` | `docs/evidence/2918/R1-guard-selftest.txt` | 首行 provenance；`SELFTEST=PASS`、`VERBOSE_ZERO_EXIT=1`、`VERBOSE_ZERO_MARKER=1`、`ALL_SKIP_EXIT=1`、`VERBOSE_REAL_EXIT=0`、`NONVERBOSE_ZERO_EXIT=1`、`NONVERBOSE_REAL_EXIT=0`、`JSON_SELECTOR_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RESULT: PASS` | 零匹配或全 skip 判 PASS；真用例判 FAIL；`-run '^$'` 被判 FAIL（应按 D4 豁免）→ FAIL |
| R2 | `scripts/fixtures/gtg-synthetic-executor.sh` 生成 4 个调用方到 `tmp/2918-shim-*`，source 守卫后跑真实 middleware 测试：真选择器 `^TestAuditRouteTransferOwnership_2546$`、死选择器 `^TestNoSuchGuardFixture_9999$`、无选择器全包、`-run '^$'` | `bash scripts/verify-2918.sh r2` | `docs/evidence/2918/R2-shim-runtime.txt` | 首行 provenance；`REAL_SELECTOR_EXIT=0`、`REAL_SELECTOR_EXECUTED_GE1=1`、`DEAD_SELECTOR_EXIT=1`、`DEAD_SELECTOR_MARKER=1`、`FULL_PKG_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RUNNER_EXIT=0`、`RESULT: PASS` | 死选择器 exit 0 或产物无 `ZERO_CASE_GUARD=FAIL`；无选择器全包被判 FAIL；编译冒烟未打豁免标记；runner 路径 exit≠0 → FAIL |
| R3 | base = `git merge-base origin/develop HEAD`；`scripts/verify-*.sh` 全量；冻结批清单三份（`--freeze-batches`）| `bash scripts/verify-2918.sh r3` | `docs/evidence/2918/R3-inventory-baseline.tsv` | 首行 provenance；`BASE_REF=` 记录 40 位 sha；`TOOL_SHA=` 记录工具 blob sha；`GUARDED_BEFORE=4`、`GUARDED_NAMES_MATCH=1`、`WITH_GO_TEST_GE_145=1`、`UNGUARDED_IDENTITY=1`、`RAW_GO_TEST_OCCURRENCES_GE_400=1`、`INVOCATIONS_GE_FILES=1`、`CATEGORY_SUM_IDENTITY=1`、`LITERAL_GE_50=1`、`VARIABLE_GE_100=1`、`NO_SELECTOR_GE_50=1`、`COMPILE_SMOKE_GE_30=1`、`TOOL_DETERMINISTIC=1`、`BATCH_TOTAL_MATCH_UNGUARDED=1`、`BATCH_LISTS_DISJOINT=1`、`BATCH_NONEMPTY=3`、`BATCH_INVENTORY_MATCH=1`、`BATCH_LISTS_MATCH_BASELINE=1`、`RESULT: PASS` | 已接入文件数 ≠4 或名单不符；未接入 ≠ 含 `go test` − 已接入；分类求和 ≠ 调用点总数；两次运行不一致；三份清单合计 ≠ 未接入数、有重叠、有空批、或某文件主类别与批不符 → FAIL |
| R4 | 修后 HEAD；`docs/evidence/2918/batch-1-files.txt`（S 类，行数由清单决定）| `bash scripts/verify-2918.sh r4` | `docs/evidence/2918/R4-batch1-audit.tsv` | 首行 provenance；`BATCH=1`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | 批内任一文件未 source 守卫（`BATCH_UNGUARDED>0`）；`BATCH_FILES` ≠ 清单行数；或审计自检无法识别未接线的合成夹具 → FAIL |
| R5 | 修后 HEAD；`docs/evidence/2918/batch-2-files.txt`（V 类）| `bash scripts/verify-2918.sh r5` | `docs/evidence/2918/R5-batch2-audit.tsv` | 首行 provenance；`BATCH=2`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | 同上（批 2 面）→ FAIL |
| R6 | 修后 HEAD；`docs/evidence/2918/batch-3-files.txt`（F 类）| `bash scripts/verify-2918.sh r6` | `docs/evidence/2918/R6-batch3-audit.tsv` | 首行 provenance；`BATCH=3`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`BATCH_INVOCATIONS_GE_1=1`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | 同上（批 3 面，含 `F` 类全包调用）→ FAIL |
| R7 | 修后 HEAD 的全部含 Go 测试调用的 `verify-*.sh`；allowlist 3 条（`verify-2454.sh` 的 `_500` gated 选择器）| `bash scripts/verify-2918.sh r7` | `docs/evidence/2918/R7-strict-audit.tsv` | 首行 provenance；`TOTAL_FILES_WITH_GO_TEST_GE_145=1`、`GUARDED_FILES=` 与 `TOTAL_FILES_WITH_GO_TEST=` 数值相等（`GUARDED_EQ_TOTAL=1`）、`UNGUARDED_FILES=0`、`DEAD_UNEXEMPTED=0`、`GATED_DEAD=3`、`SELECTORS_RESOLVED_GE_100=1`、`DYNAMIC_SELECTORS=` 值被记录、`INDIRECT_INVOCATIONS=` 值被记录、`AUDIT_SELFTEST_DETECTS_DEAD_SELECTOR=1`、`RESULT: PASS` | 任一文件未接线（`UNGUARDED_FILES>0` 或 `GUARDED_EQ_TOTAL=0`）；任一非 gated 选择器在目标包零匹配；allowlist 条目无法匹配（陈旧豁免）→ FAIL |
| R8 | 修后 HEAD；`git diff <base>..HEAD -- scripts/verify-*` 与 `bash -n` / `py_compile` | `bash scripts/verify-2918.sh r8` | `docs/evidence/2918/R8-syntax-and-diff.txt` | 首行 provenance；`BASH_N_FILES_GE_141=1`、`BASH_N_FAIL=0`、`PY_COMPILE_OK=1`、`VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=1`、`ADDED_LINES_EQ_2X=1`、`REMOVED_LINES=0`、`NON_CONVERSION_HUNKS=0`、`RESULT: PASS` | 任一脚本 `bash -n` 失败；改动文件数与冻结清单合计不等；`ADDED_LINES ≠ 2×VERIFY_FILES_CHANGED`；出现第 3 行以上的改动（`NON_CONVERSION_HUNKS>0`）；或 `REMOVED_LINES≠0` → FAIL |
| R9 | 修后 HEAD；`OUT_DIR=docs/evidence/2918/regen-2423`；`verify-2423.sh r1`（`TestComputeRefundSpecT23_2423`，services 纯函数，无 PG）| `bash scripts/verify-2918.sh r9` | `docs/evidence/2918/R9-real-executor.txt` | 首行 provenance；`EXECUTOR_EXIT=0`、`REAL_PASS_LINE=1`、`SHIM_MARKER=1`、`TESTS_EXECUTED_GE1=1`、`HISTORICAL_UNTOUCHED=1`、`RESULT: PASS` | 执行器 exit≠0（接线引入回归）；重跑产物无 `--- PASS: TestComputeRefundSpecT23_2423`；无守卫标记（未接线）；历史 `docs/evidence/2423/R1-t23.txt` 被改写 → FAIL |
| R10 | 修后 HEAD（干净树）；`docs/evidence/2918/evidence.json` 10 行全 pass | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2918 --summary-file docs/evidence/2918/work-summary.md --changed-files docs/evidence/2918/changed-files.txt --evidence-file docs/evidence/2918/evidence.json --report docs/evidence/2918/pre-ready-2918.json` | `docs/evidence/2918/pre-ready-2918.json` | `summary.result=PASS`、P12 `PASS`（10 行合同各 1 条 pass 记录）、P13 `PASS`（fix+证据在远端）、P20 `na`、`fail=0` | 任一 P 检查 FAIL；或 evidence.json 缺行/多行；或 dirty≠false → FAIL |

### Assertions（G0 通用口径）

- **headers**：10 份 artifact 首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2918/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **row/section 顺序**：每份 artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；R2 段序固定
  `REAL_SELECTOR` → `DEAD_SELECTOR` → `FULL_PKG` → `COMPILE_SMOKE` → `RUNNER` → `RESULT`；
  R4/R5/R6 段序固定 `BATCH=` → `BATCH_FILES=` → 文件清单 → 覆盖计数 → `AUDIT_SELFTEST_…` → `RESULT`。
- **ID 集合**：R4/R5/R6 的 `BATCH_FILES` 逐字等于对应冻结清单行数，且三份清单合计等于 R3 的
  `UNGUARDED_BEFORE`（**不写死绝对数**，见 D13）；R7 的 `GATED_DEAD` 明细逐字等于 allowlist 3 条。
- **语言**：token 名全大写英文；值只允许 `0/1/<整数>/<固定枚举>/用例名/仓库相对路径`。
- **派生值**：`TESTS_EXECUTED/PASSED/SKIPPED` 由守卫对日志计数得出；`VERIFY_FILES_CHANGED`/`ADDED_LINES`
  由 `git diff --numstat <base>..HEAD` 得（断言恒等式，不写死 141/282）；`HISTORICAL_UNTOUCHED` 由
  `sha256sum` 前后比较得；`BATCH_FILES` 由清单行数得。
- **report-only（不作验收断言，仅供人读）**：`INVOCATIONS` / `LITERAL` / `VARIABLE` / `NO_SELECTOR` /
  `COMPILE_SMOKE` 的绝对值、三份批清单的具体文件数、`BASH_N_FILES` 绝对值（对应下界/恒等式已覆盖）。
- **negative**：见 G0 各行 negative 列，均以 token/退出码固定。

### 6. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2918.sh r1` | `docs/evidence/2918/R1-guard-selftest.txt` | exit 0 且含 `SELFTEST=PASS`、`VERBOSE_ZERO_EXIT=1`、`VERBOSE_ZERO_MARKER=1`、`ALL_SKIP_EXIT=1`、`VERBOSE_REAL_EXIT=0`、`NONVERBOSE_ZERO_EXIT=1`、`NONVERBOSE_REAL_EXIT=0`、`JSON_SELECTOR_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RESULT: PASS` | PASS（9 项 token 全为期望值） | 零匹配或全 skip 判 PASS；真用例判 FAIL；`-run '^$'` 未豁免 → FAIL | dev |
| R2 | `bash scripts/verify-2918.sh r2` | `docs/evidence/2918/R2-shim-runtime.txt` | exit 0 且含 `REAL_SELECTOR_EXIT=0`、`REAL_SELECTOR_EXECUTED_GE1=1`、`DEAD_SELECTOR_EXIT=1`、`DEAD_SELECTOR_MARKER=1`、`FULL_PKG_EXIT=0`、`COMPILE_SMOKE_EXEMPT=1`、`RUNNER_EXIT=0`、`RESULT: PASS` | PASS（8 项 token 全为期望值） | 死选择器 exit 0；无选择器全包被判 FAIL；编译冒烟无豁免标记 → FAIL | dev |
| R3 | `bash scripts/verify-2918.sh r3` | `docs/evidence/2918/R3-inventory-baseline.tsv` | exit 0 且含 `GUARDED_BEFORE=4`、`GUARDED_NAMES_MATCH=1`、`WITH_GO_TEST_GE_145=1`、`UNGUARDED_IDENTITY=1`、`RAW_GO_TEST_OCCURRENCES_GE_400=1`、`INVOCATIONS_GE_FILES=1`、`CATEGORY_SUM_IDENTITY=1`、`LITERAL_GE_50=1`、`VARIABLE_GE_100=1`、`NO_SELECTOR_GE_50=1`、`COMPILE_SMOKE_GE_30=1`、`TOOL_DETERMINISTIC=1`、`BATCH_TOTAL_MATCH_UNGUARDED=1`、`BATCH_LISTS_DISJOINT=1`、`BATCH_NONEMPTY=3`、`BATCH_INVENTORY_MATCH=1`、`BATCH_LISTS_MATCH_BASELINE=1`、`RESULT: PASS` | PASS（18 项 token 全为期望值） | 已接入数 ≠4 或名单不符；未接入 ≠ 含 `go test` − 已接入；分类求和 ≠ 调用点总数；两次运行不一致；清单合计 ≠ 未接入数、有重叠、有空批、或主类别与批不符 → FAIL | dev |
| R4 | `bash scripts/verify-2918.sh r4` | `docs/evidence/2918/R4-batch1-audit.tsv` | exit 0 且含 `BATCH=1`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 批内出现未接线文件；`BATCH_FILES` ≠ 清单行数；或自检无法识别合成未接线夹具 → FAIL | dev |
| R5 | `bash scripts/verify-2918.sh r5` | `docs/evidence/2918/R5-batch2-audit.tsv` | exit 0 且含 `BATCH=2`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 同上（批 2 面）→ FAIL | dev |
| R6 | `bash scripts/verify-2918.sh r6` | `docs/evidence/2918/R6-batch3-audit.tsv` | exit 0 且含 `BATCH=3`、`BATCH_FILES_GE_1=1`、`BATCH_FILES_MATCH_LIST=1`、`BATCH_UNGUARDED=0`、`AUDIT_SELFTEST_DETECTS_UNGUARDED=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 同上（批 3 面）→ FAIL | dev |
| R7 | `bash scripts/verify-2918.sh r7` | `docs/evidence/2918/R7-strict-audit.tsv` | exit 0 且含 `TOTAL_FILES_WITH_GO_TEST_GE_145=1`、`GUARDED_EQ_TOTAL=1`、`UNGUARDED_FILES=0`、`DEAD_UNEXEMPTED=0`、`GATED_DEAD=3`、`AUDIT_SELFTEST_DETECTS_DEAD_SELECTOR=1`、`RESULT: PASS` | PASS（7 项 token 全为期望值） | 任一文件未接线（`UNGUARDED_FILES>0` 或 `GUARDED_EQ_TOTAL=0`）；非 gated 死选择器；allowlist 陈旧 → FAIL | dev |
| R8 | `bash scripts/verify-2918.sh r8` | `docs/evidence/2918/R8-syntax-and-diff.txt` | exit 0 且含 `BASH_N_FILES_GE_141=1`、`BASH_N_FAIL=0`、`PY_COMPILE_OK=1`、`VERIFY_FILES_CHANGED_MATCH_BATCH_TOTAL=1`、`ADDED_LINES_EQ_2X=1`、`REMOVED_LINES=0`、`NON_CONVERSION_HUNKS=0`、`RESULT: PASS` | PASS（8 项 token 全为期望值） | 语法错误；改动文件数与清单合计不等；`ADDED_LINES ≠ 2×VERIFY_FILES_CHANGED`；有删除行 → FAIL | dev |
| R9 | `bash scripts/verify-2918.sh r9` | `docs/evidence/2918/R9-real-executor.txt` | exit 0 且含 `EXECUTOR_EXIT=0`、`REAL_PASS_LINE=1`、`SHIM_MARKER=1`、`TESTS_EXECUTED_GE1=1`、`HISTORICAL_UNTOUCHED=1`、`RESULT: PASS` | PASS（6 项 token 全为期望值） | 执行器回归失败；重跑无 PASS 行；无守卫标记；历史产物被改写 → FAIL | dev |
| R10 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2918 --summary-file docs/evidence/2918/work-summary.md --changed-files docs/evidence/2918/changed-files.txt --evidence-file docs/evidence/2918/evidence.json --report docs/evidence/2918/pre-ready-2918.json` | `docs/evidence/2918/pre-ready-2918.json` | `jq` 断言 `summary.result=="PASS"`、`fail==0`、P12 与 P13 为 PASS、P20 为 NA | PASS（0 FAIL） | 任一 P 检查 FAIL（含 P12 缺行、P13 未 push、P14 provenance 失配）→ FAIL | dev |

### 7. Artifact Provenance

- 全部文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2918/evidence.json` 的 `build/commit/dirty` 与该首行逐字一致（P14）；
  `docs/evidence/2918/regen-2423/R1-t23.txt` 是**被重复生成的执行器产物**（`dirty` 由其自身判定记录），
  不参与本单 provenance 断言。
- 逐份产物：
  - `docs/evidence/2918/R1-guard-selftest.txt`
  - `docs/evidence/2918/R2-shim-runtime.txt`
  - `docs/evidence/2918/R3-inventory-baseline.tsv`
  - `docs/evidence/2918/R4-batch1-audit.tsv`
  - `docs/evidence/2918/R5-batch2-audit.tsv`
  - `docs/evidence/2918/R6-batch3-audit.tsv`
  - `docs/evidence/2918/R7-strict-audit.tsv`
  - `docs/evidence/2918/R8-syntax-and-diff.txt`
  - `docs/evidence/2918/R9-real-executor.txt`
  - `docs/evidence/2918/pre-ready-2918.json`
- 自由产物（非合同产物，供人读）：`docs/evidence/2918/evidence.json`、`docs/evidence/2918/plan.md`、
  `docs/evidence/2918/work-summary.md`、`docs/evidence/2918/changed-files.txt`、
  `docs/evidence/2918/batch-1-files.txt`、`docs/evidence/2918/batch-2-files.txt`、
  `docs/evidence/2918/batch-3-files.txt`、`docs/evidence/2918/selector-allowlist.txt`、
  `docs/evidence/2918/regen-2423/R1-t23.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Files（变更文件清单）

**接线范围说明（Rev.3）**：修改面 = **base 清点结果**（`--ref <base>` 下全部含 `go test` 且未 source 守卫的
`verify-` 前缀执行器）。下列三块是 Rev.2 在 base `7ab31c678` 上的 141 个文件快照；若 base 已前进
（本单校对时 `develop` 新增了 `verify-2747.sh`、`verify-2911.sh`），`/work` 必须按 `--freeze-batches` 的
base 清点**一并接线**，不得只接快照里的文件（否则 R7 `UNGUARDED_FILES=0` 不成立）。
三块只是**接线分组**（便于分 3 批提交/复核），不必等于 R4–R6 gate 使用的 S/V/F 主类别划分；
gate 分区由工具冻结清单决定，R7 strict 审计覆盖全部文件，分组差异不会漏文件。

**新增**

- `scripts/run-go-test-verified.sh`
- `scripts/audit-verify-guard.py`
- `scripts/verify-2918.sh`
- `scripts/fixtures/gtg-synthetic-executor.sh`
- `docs/ops/verify-guard.md`

**修改（共享判据）**

- `scripts/go-test-guard.sh`

**修改（base 清点补齐，Rev.4 登记；各 +2 行）**

- `scripts/verify-2747.sh`
- `scripts/verify-2896.sh`
- `scripts/verify-2911.sh`

**修改（接线组 1，各 +2 行；base 快照 50 个文件）**

- `scripts/verify-2342-cleanup.sh`
- `scripts/verify-2342-stale.sh`
- `scripts/verify-2406.sh`
- `scripts/verify-2423.sh`
- `scripts/verify-2428.sh`
- `scripts/verify-2429.sh`
- `scripts/verify-2435.sh`
- `scripts/verify-2446.sh`
- `scripts/verify-2455.sh`
- `scripts/verify-2456.sh`
- `scripts/verify-2479.sh`
- `scripts/verify-2508.sh`
- `scripts/verify-2511.sh`
- `scripts/verify-2513.sh`
- `scripts/verify-2515.sh`
- `scripts/verify-2519.sh`
- `scripts/verify-2528.sh`
- `scripts/verify-2529.sh`
- `scripts/verify-2532.sh`
- `scripts/verify-2537.sh`
- `scripts/verify-2540.sh`
- `scripts/verify-2542.sh`
- `scripts/verify-2565.sh`
- `scripts/verify-2567.sh`
- `scripts/verify-2575.sh`
- `scripts/verify-2577.sh`
- `scripts/verify-2578.sh`
- `scripts/verify-2579.sh`
- `scripts/verify-2586.sh`
- `scripts/verify-2587.sh`
- `scripts/verify-2598.sh`
- `scripts/verify-2603.sh`
- `scripts/verify-2608.sh`
- `scripts/verify-2615.sh`
- `scripts/verify-2626.sh`
- `scripts/verify-2643.sh`
- `scripts/verify-2647.sh`
- `scripts/verify-2681.sh`
- `scripts/verify-2683.sh`
- `scripts/verify-2702.sh`
- `scripts/verify-2703.sh`
- `scripts/verify-2711.sh`
- `scripts/verify-2729.sh`
- `scripts/verify-2733.sh`
- `scripts/verify-2734.sh`
- `scripts/verify-2743.sh`
- `scripts/verify-2766.sh`
- `scripts/verify-2773.sh`
- `scripts/verify-2801.sh`
- `scripts/verify-2887.sh`

**修改（接线组 2，各 +2 行；base 快照 82 个文件）**

- `scripts/verify-2257.sh`
- `scripts/verify-2336-order-fix.sh`
- `scripts/verify-2339.sh`
- `scripts/verify-2341-cleanup.sh`
- `scripts/verify-2341-failfast.sh`
- `scripts/verify-2341-stale.sh`
- `scripts/verify-2344-fixes.sh`
- `scripts/verify-2349-fixes.sh`
- `scripts/verify-2352-backend.sh`
- `scripts/verify-2361.sh`
- `scripts/verify-2362.sh`
- `scripts/verify-2379.sh`
- `scripts/verify-2386.sh`
- `scripts/verify-2389.sh`
- `scripts/verify-2402.sh`
- `scripts/verify-2403.sh`
- `scripts/verify-2405.sh`
- `scripts/verify-2408.sh`
- `scripts/verify-2414.sh`
- `scripts/verify-2418.sh`
- `scripts/verify-2424.sh`
- `scripts/verify-2425.sh`
- `scripts/verify-2427.sh`
- `scripts/verify-2443.sh`
- `scripts/verify-2444.sh`
- `scripts/verify-2445.sh`
- `scripts/verify-2449.sh`
- `scripts/verify-2451.sh`
- `scripts/verify-2452.sh`
- `scripts/verify-2453.sh`
- `scripts/verify-2457.sh`
- `scripts/verify-2459.sh`
- `scripts/verify-2462.sh`
- `scripts/verify-2466.sh`
- `scripts/verify-2470.sh`
- `scripts/verify-2475.sh`
- `scripts/verify-2477.sh`
- `scripts/verify-2482.sh`
- `scripts/verify-2510.sh`
- `scripts/verify-2512.sh`
- `scripts/verify-2526.sh`
- `scripts/verify-2527.sh`
- `scripts/verify-2546.sh`
- `scripts/verify-2552.sh`
- `scripts/verify-2576.sh`
- `scripts/verify-2581.sh`
- `scripts/verify-2592.sh`
- `scripts/verify-2597.sh`
- `scripts/verify-2601.sh`
- `scripts/verify-2604.sh`
- `scripts/verify-2605.sh`
- `scripts/verify-2620.sh`
- `scripts/verify-2621.sh`
- `scripts/verify-2639.sh`
- `scripts/verify-2649.sh`
- `scripts/verify-2671.sh`
- `scripts/verify-2674.sh`
- `scripts/verify-2677.sh`
- `scripts/verify-2679.sh`
- `scripts/verify-2680.sh`
- `scripts/verify-2687.sh`
- `scripts/verify-2690.sh`
- `scripts/verify-2706.sh`
- `scripts/verify-2707.sh`
- `scripts/verify-2720.sh`
- `scripts/verify-2755.sh`
- `scripts/verify-2763.sh`
- `scripts/verify-2764.sh`
- `scripts/verify-2765.sh`
- `scripts/verify-2767.sh`
- `scripts/verify-2769.sh`
- `scripts/verify-2771.sh`
- `scripts/verify-2780.sh`
- `scripts/verify-2788.sh`
- `scripts/verify-2794.sh`
- `scripts/verify-2798.sh`
- `scripts/verify-2799.sh`
- `scripts/verify-2800.sh`
- `scripts/verify-2815.sh`
- `scripts/verify-2816.sh`
- `scripts/verify-2819.sh`
- `scripts/verify-2842.sh`

**修改（接线组 3，各 +2 行；base 快照 9 个文件）**

- `scripts/verify-2334.sh`
- `scripts/verify-2336-attribution.sh`
- `scripts/verify-2338-containment.sh`
- `scripts/verify-2341-gate.sh`
- `scripts/verify-2342-gate.sh`
- `scripts/verify-2434.sh`
- `scripts/verify-2497.sh`
- `scripts/verify-2686.sh`
- `scripts/verify-2708.sh`

**证据产物**

- `docs/evidence/2918/R1-guard-selftest.txt`
- `docs/evidence/2918/R2-shim-runtime.txt`
- `docs/evidence/2918/R3-inventory-baseline.tsv`
- `docs/evidence/2918/R4-batch1-audit.tsv`
- `docs/evidence/2918/R5-batch2-audit.tsv`
- `docs/evidence/2918/R6-batch3-audit.tsv`
- `docs/evidence/2918/R7-strict-audit.tsv`
- `docs/evidence/2918/R8-syntax-and-diff.txt`
- `docs/evidence/2918/R9-real-executor.txt`
- `docs/evidence/2918/regen-2423/R1-t23.txt`
- `docs/evidence/2918/batch-1-files.txt`
- `docs/evidence/2918/batch-2-files.txt`
- `docs/evidence/2918/batch-3-files.txt`
- `docs/evidence/2918/selector-allowlist.txt`
- `docs/evidence/2918/evidence.json`
- `docs/evidence/2918/plan.md`
- `docs/evidence/2918/work-summary.md`
- `docs/evidence/2918/changed-files.txt`
- `docs/evidence/2918/pre-ready-2918.json`
- `docs/evidence/2918/claim-base.json`

### 9. Out of Scope

- **业务代码与测试**（`backend/**`、`frontend-pc/**`、`frontend-mobile/**`）：本单不改任何 Go/JS 源码或测试；
  零用例判据只作用于证据执行器。
- **改写既有测试调用点**：接线按 D2 用 source-once shim；显式 runner 只服务包装器不可达点，
  不逐点改写（否则改动面数百处、语义敏感）。
- **包装器不可达路径**（`heavy-lock.sh` 内部 `exec`、`sh -c`、`env -i`）：只计入 `INDIRECT` 报告，
  不改造 `heavy-lock.sh`（D7）。
- **常驻强制新执行器接线的共享门禁**（`pre-ready-check.sh` / 跨仓 opencode 配置）：不在本单改共享校验器
  （D11），只提供 `scripts/audit-verify-guard.py` 与 `docs/ops/verify-guard.md` 约定。
- **`scripts/verify-*.sh` 之外的测试脚本**（`scripts/run-*.sh`、`scripts/batch-gate.sh`、
  `scripts/evidence-2410.sh` 等 20+ 个）：它们是门禁/批次日执行器，不是证据执行器，不在 follow-up 范围。
- **其它 Issue 的 artifact/bundle 重生成**：沿用 #2852 D8 冻结；R9 的重跑产物落本单目录（D10）。
- **`#2852` 已通过的守卫判据与 4 个已接入执行器**：不改判据、不改 token、不改其产物。
- **`-timeout` / 全量后端测试在本单行级执行**：全量归 pre-ready P5 baseline 差分承担。

### Workload

- Size: L
- Basis: base 清点的未接入执行器各 +2 行（Rev.2 快照 141 个 ≈282 行）+ 5 个新增/扩展脚本（守卫扩展、runner、审计、证据执行器、合成夹具）+
  10 条证据行（其中 2 条真实测试运行行）+ 3 批 gate + 9 份产物 + 1 份运维文档
- Confidence: medium（接线为机械 1 行，面大；判据扩展涉及 non-verbose/json 两种日志形态）

### 11. Gate

- 行级验证：`bash scripts/verify-2918.sh r1` … `r9`（逐行 PASS/FAIL，产物落 `docs/evidence/2918/`）。
- 门禁：`bash ~/.config/opencode/scripts/pre-ready-check.sh 2918 --summary-file docs/evidence/2918/work-summary.md --changed-files docs/evidence/2918/changed-files.txt --evidence-file docs/evidence/2918/evidence.json --report docs/evidence/2918/pre-ready-2918.json`。
- 全量回归：本单不改业务代码，`go build ./...` 与全量测试由 pre-ready P5 baseline 差分承担（不新增 Gate Scope）。
- 部署侧：无（只改仓库脚本与证据产物，不触碰预生产/生产）。

*Model: DeepSeek V4.1 Flash 1017*




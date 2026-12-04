## Accepted Plan — #3022 翻转 `scripts/verify-2956.sh r4` 的 §7 覆盖率断言（委托 #3021 单一权威，Rev 1）

**Tags**: doc, meta

> **Architect 裁定摘要（基线 `origin/develop` @ `9a5b725bd`）**
>
> 1. **缺陷属实且可复现**：`r4` 仍用自研 `coverage()` 解析 `docs/spec/ui/ui.md` §7 的**旧表形**
>    （表尾 `已实现 n/m 项`、行内 `100%`/`未实现`），并在 `require_tokens` 里硬编码
>    `DOC_COVERAGE_IMPL_ROWS=15` / `DOC_COVERAGE_TOTAL_CONSISTENT=1`。#3021（fix `3ea2a81df`，
>    merge `9a5b725bd`）把 §7 改成 `依据` 列 + `evidence/partial/missing` 三类计数后，同一解析器在
>    `origin/develop` 上实测为 `ROWS` 16、`IMPL` 4、`UNIMPL` 1、`TOTAL_CONSISTENT` 0 ⇒ `r4` **恒红**（修前 15/1/1 ⇒ 绿）。
> 2. **收敛方式（Owner 在 Issue 中给出的首选）**：§7 覆盖率主张的判据**只保留一个权威实现**
>    ——#3021 的 `scripts/check-coverage-table-3021.sh`；`verify-2956.sh r4` 对 §7 **不再自研解析、
>    不再持有任何 §7 行数/计数硬编码**，改为**委托**该权威判据并断言其内容 token。
> 3. **品牌 sweep 不变**（Issue `proposed_acceptance` 2）：`DOC_BRAND_CLAIM_HITS=0` /
>    `DOC_BRAND_CODE_FENCE_HITS=0` / 红样 `697dfa979^` 两项 `_RED_ATLEAST_1=1` 全部保留。
> 4. **红绿可证**（Issue `proposed_acceptance` 3）：新 `r4` 每次运行自带 3 个红样——①旧表形
>    （`442d9c5c0` 的 §7）交权威判据必须**判红**；②把**当前 §7 表尾三类计数改错**的副本必须**判红**；③品牌围栏红样。三者都不成立即 FAIL，禁止空转绿灯。
> 5. **证据说明必须同步且可机器校验**：`docs/evidence/2956/evidence.json` 的 R4 行 `assert` 仍写着
>    `DOC_COVERAGE_IMPL_ROWS=15`——若只改脚本而不改证据，读者按证据复跑即误判。本单新增 `r4e`
>    模式把「执行器 token 集合 ↔ 证据文本 ↔ 刷新后的产物」做成机器判据（含 stale token 必须为 0 的
>    负向断言），并用同一命令刷新 `docs/evidence/2956/R4-docs.txt`。
> 6. **不改 §7 内容**（Issue Out of scope 4）：`docs/spec/ui/ui.md` 与 `scripts/check-coverage-table-3021.sh`
>    一行不改，红样全部取自 `git show <ref>:` 快照或 `tmp/` 副本。

### 0. 现状判定（逐条实测，可复现）

> 取数基线：`origin/develop` @ `9a5b725bd`（含 #3021 的 merge）。本机主工作树落后该提交，故以下
> 数值均在 `tmp/probe-3022/` 内用 `git show origin/develop:<path>` 快照 + 仓库脚本复算得到。

| # | 被测对象 | 命令（复现方式） | 实测 | 结论 |
|---|---|---|---|---|
| P1 | 旧自研解析器 vs #3021 之后的 §7 | 取 `origin/develop:docs/spec/ui/ui.md` 快照，用 `verify-2956.sh` 内现有 `coverage()` 复算 | `ROWS` 16、`IMPL` 4、`UNIMPL` 1、`TOTAL_CONSISTENT` 0 | **红**：`require_tokens` 期望 `IMPL_ROWS=15`/`TOTAL_CONSISTENT=1` ⇒ `r4` 在当前 develop **恒 FAIL**（复现 #3022） |
| P2 | 权威判据 r1 vs 当前 §7 | `bash scripts/check-coverage-table-3021.sh r1 --doc <develop 快照> --out-dir tmp/probe-3022/out` | `COVERAGE_ROWS` 16、`ROWS_INVALID_BASIS` 0、`RATE_BASIS_MISMATCH` 0、`FOOTER_CONSISTENT` 1、`R1_OK` 1 | **绿**：新表形在权威判据下成立（表尾 `evidence: 4 项 / partial: 8 项 / missing: 4 项 = 16 项`） |
| P3 | 权威判据 r1 vs 旧表形 | 同上，`--doc` 取 `442d9c5c0:docs/spec/ui/ui.md` | `ROWS_INVALID_BASIS` 16、`FOOTER_CONSISTENT` 0、`R1_OK` 0 | **红样 1 成立**：旧表形（无 `依据` 列）被判红 |
| P4 | 权威判据 r1 vs 表尾计数改错副本 | 同上，`--doc` 取「表尾 `evidence: 4 项` → `5 项`」的 `tmp/` 副本 | `FOOTER_CONSISTENT` 0、`R1_OK` 0 | **红样 2 成立**：表尾三类计数与逐行依据不一致 ⇒ 判红 |
| P5 | 品牌 sweep（工作树）vs #3021 之后的文档 | 用 `verify-2956.sh` 内现有 `scan()` 复算 develop 快照 | `prose` 0、`fence` 0 | **绿保持**：#3021 只动 §7，未回退 §1.1/§3.2/§6.1 的「未接入」表述 |
| P6 | 品牌红样 vs 删除前基线 | 同上，`697dfa979^` 快照 | `prose` 4、`fence` 16 | **红样成立**：`_RED_ATLEAST_1` 两项仍可为 1 |
| P7 | 权威判据是否在库 | `git ls-tree origin/develop scripts/check-coverage-table-3021.sh` | 存在（#3021 合入） | 委托面可用；worktree 默认 base=`origin/develop` ⇒ 天然包含 |
| P8 | 证据文本是否已漂移 | `docs/evidence/2956/evidence.json` R4 行 | `assert` 仍为旧 10 token（`DOC_COVERAGE_IMPL_ROWS=15` …） | **必须同步**，否则读者复跑误判 |

**结论**：缺陷是「语义变更后旧断言未翻转」的仓库级红（P1），根因是 §7 判据存在**两份实现**（P2 vs P1）；
本单把 §7 判据收敇为一份（委托），并把「证据文本 ↔ 执行器」也做成机器判据。

### 1. Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：
  1. §7 覆盖率主张 = `scripts/check-coverage-table-3021.sh`（r1：表结构 + `依据` 语法 + 覆盖率/依据自洽 + 表尾三类计数）；
  2. `r4` 的期望 token 集合 = `scripts/verify-2956.sh` 内**单一数组** `R4_TOKENS`（不得在别处复制第二份期望值）；
  3. `#2956` 证据文本 = `docs/evidence/2956/evidence.json` 的 R4 行（`assert`/`actual`/`negative`）+ 产物 `docs/evidence/2956/R4-docs.txt`。
- **开工基线复核（任一不符 → 停手回 Architect，禁止改期望值迁就现状）**：
  1. `bash scripts/check-coverage-table-3021.sh r1` 在 worktree 上**判绿**（P2）；
  2. `git cat-file -e 442d9c5c0:docs/spec/ui/ui.md` 通过（旧表形红样锚存在，P3）；
  3. `grep -c 'DOC_COVERAGE_IMPL_ROWS=15' docs/evidence/2956/evidence.json` = 1（漂移仍存在，P8）；
  4. `grep -c 'DOC_COVERAGE_IMPL_ROWS' scripts/verify-2956.sh` ≥ 1（旧断言仍在执行器内，P1）。
- **损坏输入拒绝规则（fail-closed，禁止默认值兜底）**：
  1. 权威脚本缺失 → `DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT` 取 0 并 FAIL（不得跳过 §7 切片）；
  2. 权威产物缺 `R1_OK=` / `COVERAGE_FOOTER_CONSISTENT=` → 对应 token 缺失 ⇒ `require_tokens` FAIL（不得把缺失当 0 或 1）；
  3. `442d9c5c0` 不可解析 → 输出 `OLD_FORM_REF_MISSING` 且该项 token 缺失 ⇒ FAIL（不得跳过红样）；
  4. `docs/evidence/2956/evidence.json` 无 R4 行 / `assert` 无法解析出 token → `r4e` FAIL（证据侧 token 计数为 0）；
  5. 证据或产物里仍出现旧 §7 token 名（`DOC_COVERAGE_ROWS`、`DOC_COVERAGE_IMPL_ROWS`、`DOC_COVERAGE_UNIMPL_ROWS`、`DOC_COVERAGE_TOTAL_CONSISTENT`、`DOC_COVERAGE_TOTAL_CONSISTENT_RED`）→ `STALE_TOKEN_COUNT` 大于 0 ⇒ FAIL。
- **工具盲区（显式登记）**：
  1. `r4` 只覆盖权威判据的 **r1 面**（结构/依据语法/覆盖率自洽/表尾计数）；`evidence:` 路径存在性与页面路由（r2 面）、红绿对照（r3 面）仍属 #3021 合同，本单不重复（避免第二份口径）；
  2. 权威判据自带 `EXPECTED_ROWS=16` 护栏：§7 若**合法**演进（增删行/改计数），只需更新权威判据一处，`r4` 自动跟随（`r4` 内不再写任何 §7 数字）；
  3. 委托调用**必须**把权威的 `--out-dir` 指向 `tmp/`/`$WORK` 暂存，禁止写 `docs/evidence/3021/`（该目录已冻结）；
  4. 权威判据在 dirty 工作树上会强制 `# RESULT=FAIL`（其 dirty 排除面只含 `docs/evidence/3021/` 与 `tmp/`），因此 `r4` **不以其退出码为判据**，改断言其**内容 token**（`R1_OK`/`COVERAGE_FOOTER_CONSISTENT`）——见 D3；
  5. 静态判据不替代「§7 主张是否真的 as-built」的人工裁决：该裁决已由 #3021 完成并冻结，本单只保证判据与证据不再各自漂移。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `scripts/verify-2956.sh`（`r4`） | 删除自研 `coverage()` 解析器及其 5 个 §7 token；r4 改为**委托** `scripts/check-coverage-table-3021.sh r1`：①工作树 §7（绿）②`442d9c5c0` 旧表形（红样 1）③表尾三类计数 +1 的 `tmp/` 副本（红样 2）；品牌 sweep（工作树 + `697dfa979^`）原样保留；期望值收敇为单一数组 `R4_TOKENS`（11 项，顺序见 §4/§5） |
| C2 | `scripts/verify-2956.sh`（新增 `r4e`） | 证据说明一致性判据：解析 `docs/evidence/2956/evidence.json` R4 行的 `assert` token 名集合，与 `R4_TOKENS` 名称集合比对；校验 `docs/evidence/2956/R4-docs.txt` 的 token 数量与取值；扫描旧 §7 token 名；内置负例（向 evidence 副本注入 `DOC_COVERAGE_IMPL_ROWS=15` 必须 mismatch）。产物 `R4-evidence.txt` |
| C3 | `scripts/verify-2956.sh`（provenance/dirty） | `r4`/`r4e` 的 provenance 改为**运行提交 HEAD**（`# build=1.0.<HEAD 短码> # commit=<HEAD sha> # dirty=<bool>`），`r1`–`r3` 保持 `#2956` fix 锚定不变；`r4`/`r4e` 的 dirty 判定排除**整个** `docs/evidence/` 与 `tmp/`（本轮同时刷新 `docs/evidence/2956` 并写 `docs/evidence/3022`），非证据改动仍判 dirty |
| C4 | `docs/evidence/2956/evidence.json`（R4 行） | `assert` 改为新 11 token（逐字，与 `R4_TOKENS` 一致）；`actual`/`negative`/`negative_result` 按实测重写；新增 `"superseded_by": "#3022"` 说明翻转来源；R1–R3 行与 `plan_sha256` 不动 |
| C5 | `docs/evidence/2956/R4-docs.txt` | 在 fix commit 之后用 `OUT_DIR=docs/evidence/2956 bash scripts/verify-2956.sh r4` **重新生成**（刷新为新 token + HEAD provenance） |
| C6 | `docs/evidence/3022/**` | `R4-docs.txt`、`R4-evidence.txt`、`evidence.json`、`pre-ready-3022.json`、`work-summary.md`、`changed-files.txt`（`plan.md` 由 `accept` 写入） |

### 3. 语义变更：保持 / 翻转（逐个既有断言）

> 依据 `AGENTS.md` §语义变更：必须翻转旧断言。**被翻转的既有断言必须逐条列明**，且必须有一条
> 「旧行为已不再发生」的负向断言。

| # | 既有断言 / 行为 | 位置（当前 develop） | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|---|
| F1 | §7 表体行数 token | `scripts/verify-2956.sh` r4 的 `require_tokens` | `DOC_COVERAGE_ROWS=16` | **删除** | 行数护栏属于权威判据（`EXPECTED_ROWS`），`r4` 不复制 |
| F2 | §7 `100%` 行数 token | 同上 | `DOC_COVERAGE_IMPL_ROWS=15` | **删除**，改 `DOC_COVERAGE_AUTHORITY_R1_OK=1` | 新表形下 `100%` 行数 = 4（P1），旧值不可能成立；单一权威取代自研统计 |
| F3 | §7 `未实现` 行数 token | 同上 | `DOC_COVERAGE_UNIMPL_ROWS=1` | **删除** | 同上（新表形用 `missing:` 三类计数表达） |
| F4 | §7 合计自洽 token | 同上 | `DOC_COVERAGE_TOTAL_CONSISTENT=1` | **删除**，改 `DOC_COVERAGE_AUTHORITY_FOOTER_CONSISTENT=1` | 旧 `n/m` 合计行的解析规则已随 #3021 消失（P1 实测 0） |
| F5 | 旧表形红样 token | 同上 | `DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`（对 `442d9c5c0` 自研解析） | **删除**，改 `DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=0` | 同一红样锚改由权威判据判红（P3 实测判红） |
| F6 | 表尾计数负例 | 无（旧实现只验合计 `n/m`） | — | **新增** `DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=0` + `..._CORRUPT_R1_OK=0` | Issue `proposed_acceptance` 3：把表尾三类计数改错必须判红（P4 实测） |
| F7 | 权威可用性 | 无 | — | **新增** `DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=1` | 委托面缺失必须显式失败，不得跳过 §7 切片 |
| F8 | 品牌 sweep 三项 | 同上 | `DOC_BRAND_CLAIM_HITS=0`、`DOC_BRAND_CODE_FENCE_HITS=0`、两项 `_RED_ATLEAST_1=1` | **保持**（逐字不变） | Issue `proposed_acceptance` 2 明令保留；P5/P6 实测仍成立 |
| F9 | `#2956` R4 证据文本 | `docs/evidence/2956/evidence.json` R4 `assert` | 旧 10 token | 新 11 token | 证据必须与执行器一致（P8），否则读者复跑误判 |
| F10 | `#2956` R4 产物 | `docs/evidence/2956/R4-docs.txt` | 旧 10 token + `#2956` fix provenance | 新 11 token + HEAD provenance | 产物必须能由当前执行器复现 |
| F11 | `r4` provenance | `scripts/verify-2956.sh` `PROV` | `#2956` fix 短码 | r4/r4e 用 HEAD；r1–r3 不变 | 证据须 post-fix 生成（P12/P14 与 #3022 提交对应） |
| F12 | `r4` dirty 排除面 | `DIRTY` 计算 | 仅 `docs/evidence/2956` + `tmp/` | r4/r4e 排除整个 `docs/evidence/` + `tmp/` | 同一轮会刷新 `docs/evidence/2956` 并写 `docs/evidence/3022`，否则两类产物互相把对方判成 dirty |
| F13 | 旧 §7 token 名 | 执行器 + 证据 | 5 个名字存在 | 全部消失（`STALE_TOKEN_COUNT=0`） | 「旧行为已不再发生」负向断言（AGENTS 语义变更规则 2） |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 §7 覆盖率主张改为委托 #3021 权威判据：删除自研解析与 §7 数字硬编码；旧表形与表尾计数改错必须判红；品牌 sweep 不变 | `scripts/verify-2956.sh`（§7 文档只读，不入 Files） | `bash scripts/verify-2956.sh r4` | 修后 HEAD（§7 为 #3021 新表形）；红样 1 = `442d9c5c0` 旧表形；红样 2 = 表尾 `evidence:` 计数 +1 副本；品牌红样 = `697dfa979^`（`historical_baseline` 面） | 仓库判据 + 文档（`target_semantics` 面） | 退出 0；11 个 token 全为期望值（品牌 2 项、`AUTHORITY_RUNNER_PRESENT=1`、`AUTHORITY_R1_OK=1`、`AUTHORITY_FOOTER_CONSISTENT=1`、旧表形与两处改错红样均为 0、品牌红样 2 项为 1、`DOCS_EXIT=0`），末行 `# RESULT=PASS` | R1 |
| R2 `#2956` 证据说明与执行器同步：evidence.json R4 `assert` 等于新 token 集合、刷新后的产物取值一致、旧 §7 token 名彻底消失 | `docs/evidence/2956/evidence.json`、`docs/evidence/2956/R4-docs.txt`、`scripts/verify-2956.sh` | `bash scripts/verify-2956.sh r4e` | 修后 HEAD 且 `R4-docs.txt` 已按新执行器刷新 | 仓库证据 | 退出 0；10 个 token：`SCRIPT_TOKEN_COUNT=11`、`EVIDENCE_TOKEN_COUNT=11`、`MISSING_IN_EVIDENCE=0`、`EXTRA_IN_EVIDENCE=0`、`STALE_TOKEN_COUNT=0`、`ARTIFACT_TOKEN_COUNT=11`、`ARTIFACT_VALUE_MISMATCH=0`、`PARITY_MATCH=1`、`PARITY_MATCH_RED=0`、`DOCS_EXIT=0` | R2 |
| R3 pre-ready 门禁（P12 证据合同 / P13 push / P14 provenance / P17 矩阵） | `docs/evidence/3022/pre-ready-3022.json` | `bash /home/coder/.config/opencode/scripts/pre-ready-check.sh` `3022` `--summary-file` `docs/evidence/3022/work-summary.md` `--changed-files` `docs/evidence/3022/changed-files.txt` `--evidence-file` `docs/evidence/3022/evidence.json` `--report` `docs/evidence/3022/pre-ready-3022.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3022` | 仓库 + 门禁 | `summary.result=PASS`、`fail=0`、P12/P13/P14/P17 均 PASS、P5 由批次看板 #2450 承担 | R3 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2956.sh r4` | `docs/evidence/3022/R4-docs.txt` | 退出 0；首行 provenance（`# build=1.0.<HEAD 短码> # commit=<HEAD sha> # dirty=false`）；逐行含 `DOC_BRAND_CLAIM_HITS=0`、`DOC_BRAND_CODE_FENCE_HITS=0`、`DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=1`、`DOC_COVERAGE_AUTHORITY_R1_OK=1`、`DOC_COVERAGE_AUTHORITY_FOOTER_CONSISTENT=1`、`DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=0`、`DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=0`、`DOC_COVERAGE_AUTHORITY_CORRUPT_R1_OK=0`、`DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1`、`DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1`、`DOCS_EXIT=0`；末行 `# RESULT=PASS` | 11 个 token 全为期望值且行序固定 | 权威脚本缺失（`RUNNER_PRESENT=0`）；旧表形红样取不到（`OLD_FORM_REF_MISSING` 且该项缺失）；表尾计数改错后仍判绿；§7 出现自研解析回归（token 名回退为 `DOC_COVERAGE_IMPL_ROWS`）→ 失败 | dev |
| R2 | `bash scripts/verify-2956.sh r4e` | `docs/evidence/3022/R4-evidence.txt` | 退出 0；首行 provenance；含 `SCRIPT_TOKEN_COUNT=11`、`EVIDENCE_TOKEN_COUNT=11`、`MISSING_IN_EVIDENCE=0`、`EXTRA_IN_EVIDENCE=0`、`STALE_TOKEN_COUNT=0`、`ARTIFACT_TOKEN_COUNT=11`、`ARTIFACT_VALUE_MISMATCH=0`、`PARITY_MATCH=1`、`PARITY_MATCH_RED=0`、`DOCS_EXIT=0`；末行 `# RESULT=PASS` | 10 个 token 全为期望值 | evidence `assert` 残留 `DOC_COVERAGE_IMPL_ROWS=15`（`STALE_TOKEN_COUNT>0`）；evidence 少写/多写 token（`MISSING_IN_EVIDENCE`/`EXTRA_IN_EVIDENCE`>0）；产物未刷新（`ARTIFACT_VALUE_MISMATCH>0`）；负例控制注入 stale token 后仍判「一致」→ 失败 | dev |
| R3 | `bash /home/coder/.config/opencode/scripts/pre-ready-check.sh` `3022` `--summary-file` `docs/evidence/3022/work-summary.md` `--changed-files` `docs/evidence/3022/changed-files.txt` `--evidence-file` `docs/evidence/3022/evidence.json` `--report` `docs/evidence/3022/pre-ready-3022.json` | `docs/evidence/3022/pre-ready-3022.json` | gate JSON 中 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 均 `PASS`、P5 非 `FAIL` | gate 0 FAIL | 任一门禁 FAIL（P12 缺行/`pass=false`、P13 未 push、P14 provenance 与证据不一致、P17 矩阵行缺失）→ 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 修后 HEAD 的 `docs/spec/ui/ui.md`（#3021 新表形：16 行 × 6 列、`依据` ∈ 四类、表尾 `evidence/partial/missing = 4/8/4/16`）；旧表形快照 `git show 442d9c5c0:docs/spec/ui/ui.md`；表尾 `evidence: 4 项 → 5 项` 的 `tmp/` 副本；品牌红样快照 `git show 697dfa979^:docs/spec/ui/ui.md` | `scripts/verify-2956.sh r4`（审计/读者按 Issue 复跑） | `docs/evidence/3022/R4-docs.txt`（11 行 token + provenance + `# RESULT`） |
| R2 | `docs/evidence/2956/evidence.json`（R4 行 11 token）与 `docs/evidence/2956/R4-docs.txt`（同一执行器刷新后的产物）；`tmp/` 内注入 stale token 的 evidence 副本 | `scripts/verify-2956.sh r4e` | `docs/evidence/3022/R4-evidence.txt`（10 行 token + provenance + `# RESULT`） |
| R3 | 修后 HEAD（干净树、已 push `origin/issue-3022`、`docs/evidence/3022/*` 已入库） | `pre-ready-check.sh` | `docs/evidence/3022/pre-ready-3022.json`（gate JSON） |

### Assertions

- **provenance**：`r4`/`r4e` 产物首行 `# build=1.0.<HEAD 短码> # commit=<HEAD 40 位 sha> # dirty=false`，与 `docs/evidence/3022/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；`r1`–`r3` 的产物锚定 `#2956` fix 不变。
- **行序/行数**：R1 产物 = provenance 1 行 + 11 token 行 + `# RESULT=PASS` 1 行；R2 产物 = provenance 1 行 + 10 token 行 + `# RESULT=PASS` 1 行（命中行号只写 stderr，不写产物）。
- **R1 断言**：`DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=1`（委托面存在）；`..._R1_OK=1` 且 `..._FOOTER_CONSISTENT=1`（当前 §7 在新权威判据下成立）；`..._OLD_FORM_R1_OK=0`（旧表形红样）；`..._CORRUPT_FOOTER_CONSISTENT=0` 且 `..._CORRUPT_R1_OK=0`（表尾三类计数改错红样）；品牌 2 绿 + 2 红不变。
- **R2 断言**：token 名称集合三方一致（执行器数组、evidence `assert`、刷新后产物）；`STALE_TOKEN_COUNT=0`（5 个旧 §7 token 名在证据与产物中 0 次出现）；`PARITY_MATCH_RED=0`（注入 `DOC_COVERAGE_IMPL_ROWS=15` 的副本必须 mismatch（负例控制项判红），证明比对可证伪）。
- **R3 断言**：`jq -r .summary.result` = `PASS`、`.summary.fail` = `0`、P12/P13/P14/P17 = `PASS`。
- **negative（全局）**：任何产物出现全量套件退出码、全量新增失败数、panic 计数行或无 `-run` 的 go 测试行 → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3022/R4-docs.txt` | `# build=1.0.<HEAD 短码> # commit=<HEAD 40 位 sha> # dirty=false` |
| `docs/evidence/3022/R4-evidence.txt` | `# build=1.0.<HEAD 短码> # commit=<HEAD 40 位 sha> # dirty=false` |
| `docs/evidence/2956/R4-docs.txt`（刷新） | `# build=1.0.<HEAD 短码> # commit=<HEAD 40 位 sha> # dirty=false` |
| `docs/evidence/3022/pre-ready-3022.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3022/evidence.json`：`schema_version=1`、`issue=3022`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物（非合同产物）：`docs/evidence/3022/plan.md`、`docs/evidence/3022/work-summary.md`、`docs/evidence/3022/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | §7 委托判定（绿）+ 旧表形/表尾改错双红样 + 品牌 sweep reset |
| R2 | static | 证据文本 ↔ 执行器 token 集合 ↔ 刷新产物三方一致性（含 stale 负向断言） |
| R3 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **§7 覆盖率主张只保留一个权威判据** = `scripts/check-coverage-table-3021.sh`（r1 面）；`verify-2956.sh r4` 删除自研 `coverage()` 与全部 §7 数字硬编码，改为委托并以内容 token 断言 | Issue `business_rationale`（单一口径）+ `proposed_acceptance` 1 首选分支；P1/P2 |
| D2 | 委托调用**必须**把权威的 `--out-dir` 指向 `tmp/`/`$WORK`，**禁止**写 `docs/evidence/3021/`（该目录是已冻结证据） | Acceptance Freeze（`instructions.md` §7.2a） |
| D3 | **不使用权威判据的退出码**作为 `r4` 判据：该脚本在 dirty 树上强制 `RESULT=FAIL`（其 dirty 排除面只含自己的证据目录与 `tmp/`），而 `r4` 需要的是**内容结论**。`r4` 断言 `R1_OK`/`COVERAGE_FOOTER_CONSISTENT`，并在产物中保留其 provenance 供审计；权威的 dirty 政策仍归 #3021 合同 | 实测（P2：dirty 树上内容判绿但脚本整体 `# RESULT=FAIL`）；避免「为了拿绿去放宽别人政策」 |
| D4 | 旧表形红样锚 = `442d9c5c0`（原 `R4_RED2_REF`，改名 `R4_OLD_FORM_REF`）；表尾计数负例 = 当前 §7 的 `tmp/` 副本（`evidence: N 项` → `N+1`）。两者都由**权威判据**判红，不引入第二解析 | Issue `proposed_acceptance` 3；P3/P4 |
| D5 | 品牌 sweep（散文层/围栏层 + `697dfa979^` 红样）**逐字保留**，不得整段删除 | Issue `proposed_acceptance` 2；P5/P6 |
| D6 | `docs/evidence/2956/evidence.json` R4 行与新 token 集合**逐字一致**，并由 `r4e` 机器校验（含 `STALE_TOKEN_COUNT=0` 与注入 stale token 的负例） | Issue `business_rationale`（读者按证据复跑误判）；P8 |
| D7 | 不改 `docs/spec/ui/ui.md`（含 §7）、不改 `scripts/check-coverage-table-3021.sh`、不改 `docs/evidence/3021/**` | Issue Out of scope 4；#3021 冻结 |
| D8 | `r4`/`r4e` 的 provenance = 运行提交 HEAD（证据 post-fix），dirty 排除整个 `docs/evidence/` 与 `tmp/`；`r1`–`r3` 保持 `#2956` fix 锚定与既有 dirty 面 | P12/P14；F11/F12 |
| D9 | 语义权威标注：`historical_baseline` = `#2956` fix 期的 §7 旧表形（15/16 旧表尾，由 `R4_OLD_FORM_REF` 快照锚定）；`target_semantics` = #3021 之后的 §7（`依据` 四类 + 三类计数），由权威判据判定。两者不得在同一断言里混用 | `AGENTS.md` §语义变更；`E_SEMANTICS_AUTHORITY` 预防 |
| D10 | 若 §7 将来**合法**演进（行数/计数变化），唯一改动点是权威判据；`r4` 不得因此新增第二份期望值（`r4` 内 §7 相关 token 只有 `RUNNER_PRESENT`/`R1_OK`/`FOOTER_CONSISTENT` 与红样） | D1；Issue `why_not_in_original`（旧执行器把工作树当绿样 ⇒ 永久红） |
| D11 | 纯静态判据任务：R1/R2 为 `evidence_type: static`，不跑 `npm run build`/`build:weapp`/`go test`；UI static exemption 沿用 #3001 D5 / #3018 D10 / #3021 D9（本单不触达任何前端文件） | `docs/ops/gate-wave.md`；Workload |

### 10. Out of Scope

- 不改 `docs/spec/ui/ui.md` 任何章节（含 §7 表体/表尾、§1.1/§3.2/§6.1 与 fence 面）——#3021/#3018 已冻结；发现 §7 内容错误另立需求 Issue，不在本单修订。
- 不改 `scripts/check-coverage-table-3021.sh`（r1/r2/r3 及其 `EXPECTED_ROWS`），不改 `docs/evidence/3021/**`。
- 不改 `scripts/verify-2956.sh` 的 `r1`/`r2`/`r3` 断言与产物（删除类红样/PC 构建/ESLint 保持原样）。
- 不新增 §7 的 r2 面（`evidence:` 路径存在性/页面路由）与 r3 面（红绿对照）委托——属 #3021 合同。
- 不重写 `docs/evidence/2956/plan.md`（冻结合同快照）与 `docs/evidence/2956/work-summary.md`（历史记录）；只更新 `evidence.json` 的 R4 行与 `R4-docs.txt` 产物。
- 不跑全量 `npm run build` / `build:weapp` / `go test`（纯判据 + 证据文本任务）。
- 不清理/删除 `scripts/` 下其它历史 `verify-*.sh`（同批未发现第二个解析 §7 的执行器，见 §11）。

### 11. 同类路径扫描（Check the Neighbors）

| 扫描面 | 命令 | 结果 |
|---|---|---|
| 解析 §7（`总体覆盖率`/`覆盖度`）的执行器 | `grep -rn "总体覆盖率\|覆盖度"` `scripts` | 仅 `scripts/verify-2956.sh`（本单修）与 `scripts/check-coverage-table-3021.sh`（权威，不改） |
| 断言 §7 的其它执行器 | `grep -rln "§7\|§五\|## 五"` `scripts` | 另有 `scripts/verify-2546.sh`（命中文本为「#2546 Rev.5 §7」，与 `ui.md` 无关） |
| 旧 §7 token 名残留在脚本/证据 | `grep -rn "DOC_COVERAGE_"` | `scripts/verify-2956.sh`（本单删）+ `docs/evidence/2956/{plan.md,evidence.json,work-summary.md}`（`evidence.json` 本单改；`plan.md`/`work-summary.md` 为冻结/历史记录，保持原样，由 D6 的 `evidence.json` + 产物承担现行口径） |

### 12. Files（变更文件清单）

- `scripts/verify-2956.sh`
- `docs/evidence/2956/evidence.json`
- `docs/evidence/2956/R4-docs.txt`
- `docs/evidence/3022/R4-docs.txt`
- `docs/evidence/3022/R4-evidence.txt`
- `docs/evidence/3022/pre-ready-3022.json`
- `docs/evidence/3022/evidence.json`
- `docs/evidence/3022/plan.md`
- `docs/evidence/3022/work-summary.md`
- `docs/evidence/3022/changed-files.txt`

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

> 本单为**判据/证据文本**任务：不跑 `npm run build` / `build:weapp` / `go test`；全量回归由批次波次（#2450，`type:batch`）承担。
> 若 `#2450` 在 `/work` 前关闭 → 显式记录理由或改跑全量 gate，不静默跳过。

## Dependencies

**依赖**: #3021

- 前置（§7 新表形 + 权威判据的 merge `9a5b725bd`）必须已在 `origin/develop`：开工前 `git cat-file -e origin/develop:scripts/check-coverage-table-3021.sh` 必须通过。
- worktree 默认 base = `origin/develop` ⇒ 天然满足；前置缺失 → `/work` 必须 HOLD，禁止用局部副本或自研解析替代权威判据。
- 下游：无（本单不改变任何调用方的标签/状态机）。

### Workload

- Size: M
- Basis: 1 个实现文件（`scripts/verify-2956.sh` 的 r4 重写 + 新增 r4e + provenance/dirty 调整）+ 2 个既有证据文件刷新（`docs/evidence/2956/evidence.json`、`docs/evidence/2956/R4-docs.txt`）+ 3 条证据行（R1/R2 + pre-ready）；无产品代码、无 migration、无 API/DB 契约变更、无外部依赖
- Confidence: high（P1–P8 全部实测；三个红样与委托判定已在 `tmp/` 内逐条复现）

*Model: DeepSeek V4.1 Flash 1017*


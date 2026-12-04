# Work Summary — #3022

## 修改内容

- `scripts/verify-2956.sh`
  - **r4 翻转**：删除自研 `coverage()` 解析器与全部 §7 行数/计数硬编码（旧 5 个 token），
    改为**委托** `scripts/check-coverage-table-3021.sh` r1（#3021 唯一权威判据）并只断言其内容 token
    `R1_OK` / `COVERAGE_FOOTER_CONSISTENT`（D3：不用其退出码，因为该脚本在 dirty 树上会自判 RESULT=FAIL）。
  - **红样内置**：①`442d9c5c0` 旧表形（无「依据」列）必须被权威判据判红；②当前 §7 表尾
    evidence 计数 N → N+1 的临时副本必须判红；③品牌红样 `697dfa979^` 保留。
  - **品牌 sweep 不变式逐字保留**（散文层 / 围栏层 + 两个 `_RED_ATLEAST_1`），未整段删除。
  - **期望值单一来源**：全部收敇为数组 `R4_TOKENS`（11 项）/ `R4E_TOKENS`（10 项），别处无第二份拷贝。
  - **新增 `r4e`**：`docs/evidence/2956/evidence.json` R4 `assert` ↔ `R4_TOKENS` ↔ 刷新后的
    `docs/evidence/2956/R4-docs.txt` 三方一致性（名称集合 + 取值 + 行数），旧 §7 token 名
    `STALE_TOKEN_COUNT=0`，并内置负例控制（向 evidence 副本注入旧 token ⇒ 必须 mismatch）。
  - **provenance/dirty**：`r4`/`r4e` 锚定**运行提交 HEAD**，dirty 排除整个 `docs/evidence/` 与 tmp/；
    `r1`–`r3` 保持 `#2956` fix 锚定与既有 dirty 面（未改动）。
- `docs/evidence/2956/evidence.json`：R4 行 `assert` 翻转为新 11 token，`actual`/`negative`/`negative_result`
  按实测重写，新增 `"superseded_by": "#3022"`；R1–R3 行与 `plan_sha256` 未动。
- `docs/evidence/2956/R4-docs.txt`：fix commit 后用同一执行器重新生成（新 token + HEAD provenance）。
- `docs/evidence/3022/`：R4-docs.txt、R4-evidence.txt、evidence.json、work-summary.md、changed-files.txt、
  plan.md（accept 写入）、pre-ready-3022.json。
- **未改**：`docs/spec/ui/ui.md`（含 §7）、`scripts/check-coverage-table-3021.sh`、`docs/evidence/3021/`
  （D7 / Out of scope 4 冻结）。

## 涉及文件

- `scripts/verify-2956.sh`
- `docs/evidence/2956/evidence.json`
- `docs/evidence/2956/R4-docs.txt`
- `docs/evidence/3022/R4-docs.txt`
- `docs/evidence/3022/R4-evidence.txt`
- `docs/evidence/3022/evidence.json`
- `docs/evidence/3022/work-summary.md`
- `docs/evidence/3022/changed-files.txt`
- `docs/evidence/3022/pre-ready-3022.json`

## Commit

- fix commit: `aec9b71cc`
- evidence commit: `docs(evidence): issue-3022`（fix commit 之后按新执行器重新生成产物）

## 验证层级（Issue #70）

- 本单为**纯判据/证据文本**任务：不跑 `npm run build` / `build:weapp` / `go test`（D11）。
- 定向验证 = 两个判据入口本身：`bash scripts/verify-2956.sh r4`、`bash scripts/verify-2956.sh r4e`（均 PASS）。
- 全量回归由批次波次 **#2450**（`type:batch`，OPEN）承担（`Gate Scope: local`）。

## Pre-ready gate

- 命令：`pre-ready-check.sh 3022 --summary-file docs/evidence/3022/work-summary.md --changed-files docs/evidence/3022/changed-files.txt --evidence-file docs/evidence/3022/evidence.json --report docs/evidence/3022/pre-ready-3022.json`
- 结果：**RESULT: PASS**（summary.result=PASS、summary.fail=0），报告 `docs/evidence/3022/pre-ready-3022.json`
- plan_sha256：`1148f1cf661e0e2ee6894cf31fd08e1f9c6ec477c45b4e5295335eda2a37e8fb`（= 最新 Accepted Plan 评论）
- 逐项：P1/P2/P3/P5（#2450）/P6/P11/P12/P13/P14/P17/P18/P19/P20 = PASS；P4 无 `--affected-cmd`（WARN，本单无受影响代码包，定向验证已由 R1/R2 入口承担）；P7–P10、P15、P16 = N/A
- 说明：P13 在本报告入库前会判 FAIL（artifact 未 push），入库后重跑即为 PASS；报告自身由 P14 `--exempt-path` 豁免。

## Remote

- `remote: origin/issue-3022`；fix + evidence 均已 push，详见 pre-ready 报告（P13）。
- 分支校验：`OK:WORK_BRANCH:issue-3022`。

## 红绿实证

1. **旧断言翻转（F2/F4/F5）**：取 fix commit 父提交的执行器（`git show HEAD~:scripts/verify-2956.sh`）运行 r4 →
   `DOC_COVERAGE_IMPL_ROWS=4`、`DOC_COVERAGE_TOTAL_CONSISTENT=0`、
   `ASSERT_FAIL: missing tokens: [DOC_COVERAGE_IMPL_ROWS=15] [DOC_COVERAGE_TOTAL_CONSISTENT=1]`、
   `RESULT: FAIL`；修后同一棵树 → `RESULT: PASS`，11 token 全为期望值。
2. **权威判据红样 1（旧表形）**：`--doc 442d9c5c0:docs/spec/ui/ui.md` → `COVERAGE_ROWS_INVALID_BASIS=16`、
   `COVERAGE_FOOTER_CONSISTENT=0`、`R1_OK=0` ⇒ `DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=0`（实测）。
3. **权威判据红样 2（表尾计数改错）**：当前 §7 副本把 evidence 计数 +1 →
   `COVERAGE_FOOTER_CONSISTENT=0`、`R1_OK=0` ⇒ `DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=0`、
   `DOC_COVERAGE_AUTHORITY_CORRUPT_R1_OK=0`（实测）。
4. **r4e 负例控制**：向 evidence 副本注入旧 §7 token → `EXTRA_IN_EVIDENCE>0`、`STALE_TOKEN_COUNT>0`、
   `PARITY_MATCH=0` ⇒ `PARITY_MATCH_RED=0`（若比对不可证伪则输出 1 并 FAIL）。

## Accepted Plan 对照（12/12）

| 计划项 | 状态 |
|---|---|
| C1 r4 删除自研解析 + 委托权威判据 + 红样 2 个 + 品牌 sweep 保留 + 单一 `R4_TOKENS` | ✅ |
| C2 新增 `r4e`（evidence ↔ tokens ↔ artifact + stale 负例 + 内置负例控制） | ✅ |
| C3 r4/r4e provenance=HEAD、dirty 排除 `docs/evidence/` 与 tmp/；r1–r3 不变 | ✅ |
| C4 `docs/evidence/2956/evidence.json` R4 行翻转（11 token + superseded_by） | ✅ |
| C5 `docs/evidence/2956/R4-docs.txt` fix 后用同一执行器刷新 | ✅ |
| C6 `docs/evidence/3022/` 六件产物 + plan.md | ✅ |
| F1–F7 / F9–F13 逐条翻转或新增（见下） | ✅ |
| F8 品牌 sweep 逐字保留 | ✅ |
| D1–D11 决策锁 | ✅ |
| Out of scope 4：`docs/spec/ui/ui.md` / `scripts/check-coverage-table-3021.sh` / `docs/evidence/3021/` 未改 | ✅ |
| §11 同类路径扫描：`grep -rn "DOC_COVERAGE_"` 仅执行器 + 2956 证据（本单修） | ✅ |
| §1 开工基线 4 项复核（权威 r1 绿、`442d9c5c0` 可解析、漂移仍在、旧断言仍在） | ✅ |

### 语义变更（被翻转的既有断言）

| # | 旧期望 | 新期望 | 证据 |
|---|---|---|---|
| F1 | `DOC_COVERAGE_ROWS=16` | 删除（行数护栏归权威判据 `EXPECTED_ROWS`） | `docs/evidence/3022/R4-docs.txt` |
| F2 | `DOC_COVERAGE_IMPL_ROWS=15` | `DOC_COVERAGE_AUTHORITY_R1_OK=1` | `docs/evidence/3022/R4-docs.txt` |
| F3 | `DOC_COVERAGE_UNIMPL_ROWS=1` | 删除 | `docs/evidence/3022/R4-docs.txt` |
| F4 | `DOC_COVERAGE_TOTAL_CONSISTENT=1` | `DOC_COVERAGE_AUTHORITY_FOOTER_CONSISTENT=1` | `docs/evidence/3022/R4-docs.txt` |
| F5 | `DOC_COVERAGE_TOTAL_CONSISTENT_RED=0`（自研解析） | `DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=0`（权威判红） | `docs/evidence/3022/R4-docs.txt` |
| F6 | （无） | `DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=0` + `DOC_COVERAGE_AUTHORITY_CORRUPT_R1_OK=0` | `docs/evidence/3022/R4-docs.txt` |
| F7 | （无） | `DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=1` | `docs/evidence/3022/R4-docs.txt` |
| F8 | 品牌 4 token | 保持不变 | `docs/evidence/3022/R4-docs.txt` |
| F9 | evidence `assert` 旧 10 token | 新 11 token（`STALE_TOKEN_COUNT=0`） | `docs/evidence/3022/R4-evidence.txt` |
| F10 | 2956 R4-docs.txt 旧 token + `#2956` fix provenance | 新 11 token + HEAD provenance | `docs/evidence/2956/R4-docs.txt` |
| F11 | r4 provenance = `#2956` fix | r4/r4e = 运行 HEAD | 首行 provenance |
| F12 | dirty 仅排除 `docs/evidence/2956` 与 tmp/ | r4/r4e 排除整个 `docs/evidence/` 与 tmp/ | `dirty=false` |
| F13 | 5 个旧 token 名存在 | 全部消失（`STALE_TOKEN_COUNT=0`） | `docs/evidence/3022/R4-evidence.txt` |

## Evidence Contract

| 行 | 命令 | 结果 | 产物 |
|---|---|---|---|
| R1 | `bash scripts/verify-2956.sh r4` | PASS（11 token，`DOCS_EXIT=0`，`# RESULT=PASS`） | `docs/evidence/3022/R4-docs.txt`（+ 刷新 `docs/evidence/2956/R4-docs.txt`） |
| R2 | `bash scripts/verify-2956.sh r4e` | PASS（10 token，`PARITY_MATCH=1`、`PARITY_MATCH_RED=0`） | `docs/evidence/3022/R4-evidence.txt` |
| R3 | `pre-ready-check.sh 3022 …` | PASS（summary.result=PASS、summary.fail=0） | `docs/evidence/3022/pre-ready-3022.json` |

- 合同逐行记录见 `docs/evidence/3022/evidence.json`（每行恰好一条，`pass=true`、`exit=0`）；
- `r4`/`r4e` 均以 `OUT_DIR=docs/evidence/3022` 生成 3022 产物，其中 R1 合同命令另以默认
  `OUT_DIR=docs/evidence/2956` 运行一次以刷新 2956 历史产物（同一命令、同一树、同一 HEAD）。

## G0 Golden Acceptance

| 矩阵行 | artifact | assertions |
|---|---|---|
| R1 | `docs/evidence/3022/R4-docs.txt` | provenance 1 行 + 11 token 行 + `# RESULT=PASS`；`AUTHORITY_RUNNER_PRESENT=1`、`AUTHORITY_R1_OK=1`、`AUTHORITY_FOOTER_CONSISTENT=1`、旧表形/表尾改错两处红样 =0、品牌 2 绿 + 2 红 |
| R2 | `docs/evidence/3022/R4-evidence.txt` | provenance + 10 token 行 + `# RESULT=PASS`；11/11 名称与取值一致、`STALE_TOKEN_COUNT=0`、`ARTIFACT_VALUE_MISMATCH=0`、`PARITY_MATCH_RED=0` |
| R3 | `docs/evidence/3022/pre-ready-3022.json` | summary.result=PASS、summary.fail=0、P12/P13/P14/P17 = PASS、P5 由 #2450 承担 |

## 矩阵 n/n

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 §7 覆盖率主张改为委托 #3021 权威判据：删除自研解析与 §7 数字硬编码；旧表形与表尾计数改错必须判红；品牌 sweep 不变 | PASS | `docs/evidence/3022/R4-docs.txt` |
| R2 #2956 证据说明与执行器同步：evidence.json R4 assert 等于新 token 集合、刷新后的产物取值一致、旧 §7 token 名彻底消失 | PASS | `docs/evidence/3022/R4-evidence.txt` |
| R3 pre-ready 门禁（P12 证据合同 / P13 push / P14 provenance / P17 矩阵） | PASS | `docs/evidence/3022/pre-ready-3022.json` |

## 证据真实性/持久化

- 三份产物均为仓库内路径（非 tmp/）；R1/R2 产物首行 provenance = 运行提交 HEAD（#3022 fix commit）；
- 不同矩阵行使用不同产物，无复用；`r1`–`r3` 的 2956 历史产物未改动（只刷新 R4）。

## 同类路径扫描（Check the Neighbors）

| 扫描面 | 命令 | 结果 |
|---|---|---|
| 旧 §7 token 名残留 | `grep -rn "DOC_COVERAGE_ROWS\|DOC_COVERAGE_IMPL_ROWS\|DOC_COVERAGE_UNIMPL_ROWS\|DOC_COVERAGE_TOTAL_CONSISTENT" scripts docs/evidence/2956/evidence.json` | 仅 `scripts/verify-2956.sh` 的 `STALE_TOKENS` 检测表与 `r4e` 负例注入行；证据与产物 0 命中 |
| 解析 §7 的执行器 | `grep -rn "总体覆盖率\|覆盖度" scripts` | 仅 `scripts/verify-2956.sh`（已改委托）与 `scripts/check-coverage-table-3021.sh`（权威，未改） |
| 持有 §7 数字 | `grep -n "EXPECTED_ROWS\|16\|15" scripts/verify-2956.sh` | r4 内无任何 §7 行数/计数硬编码（仅 `R4_TOKENS` 的 token 期望值） |

## 人工/部署侧

- 无（纯仓库内静态判据；不触达生产、无需回执）。

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*

# Work Summary — #3046 证据 runner 合同 token 对账（repo-local）

- **Fix commit**: `55de8fc3c705`（evidence commit 在本轮之后，未参与代码）
- **Branch**: `issue-3046`（base `origin/develop` @ `cbe08e1ec`），worktree `/tmp/opencode/tuneloop/wt-3046`
- **plan_sha256**: `91ec4601c743807ab43d71bf6245a448d2f0b9be28016da77ba4ebea9e4317ff`（= 最新 Accepted Plan 评论；`plan-source.sh --fresh` → `PLAN_SOURCE: FRESH`）

## 修改内容

把「计划合同 → 产物」的对账从**人工抄写**前移到**实现时 + 提交前**，全部 repo-local（D1：不动全局 /work、pre-ready-check.sh、verification-matrix.md）。

| # | 文件 | 内容 |
|---|------|------|
| B0 | `AGENTS.md` | 新增「🧾 证据 runner 与合同 token（#3046，强制）」：合同唯一源、新增/修改 runner 必须 source lib、禁止手打 token、`--checklist` 使用时机、粒度一致性、allowlist 只减不增 |
| B1 | `scripts/contract-tokens.sh` | `--checklist` / `--verify` / `--diff` / `--lint-plan`；诊断前缀 MISS / VALUE_MISMATCH / BAD_ARTIFACT / PROVENANCE_MISSING / NO_TOKENS / INCONSISTENT_GRANULARITY；exit 0/1/2 |
| B2 | `scripts/verify-lib.sh` | verify_lib_provenance / verify_lib_emit / verify_lib_result / verify_lib_finish（末行 RESULT，对账失败 → FAIL） |
| B3 | `scripts/tests/test_contract_tokens.sh`、`scripts/tests/test_verify_lib_finish.sh`、`scripts/tests/test_verify_runners_use_lib.sh` | 夹具矩阵 1–7、lib 端到端、runner 采纳守卫 + `--doc-check` |
| B4 | `scripts/tests/verify-runners-allowlist.txt` | `# baseline_count: 252` + 存量 252 个 runner 冻结清单（只减不增） |
| — | `scripts/tests/fixtures/contract-tokens/` | 7 份计划夹具 + 3 份产物夹具 + `scripts/tests/fixtures/contract-tokens/runner-fixture.sh` |

**同类路径对称扫描**：`git ls-files 'scripts/verify-*.sh'` 共 253 项，仅 `scripts/verify-lib.sh`（定义方，不 source 自身）排除，其余 252 项全部进 allowlist，扫描覆盖 100%；`grep -rn` 未发现第二处 runner 采纳入口或第二处手写 token 判定需要同步。全局 /work、pre-ready-check.sh P12、verification-matrix.md 均未修改（D1 / Out of Scope）。无硬编码 Issue 号：`verify_lib_finish <issue>` 与 `--plan` 均参数化。

## 验证层级

- **行级（本单全部验收）**：`bash scripts/tests/test_contract_tokens.sh`、`bash scripts/tests/test_verify_lib_finish.sh`、`bash scripts/tests/test_verify_runners_use_lib.sh`（秒级，全部 exit 0）+ `bash scripts/tests/test_contract_tokens.sh --doc-check`。
- **工具自证**：`bash scripts/contract-tokens.sh --plan docs/evidence/3046/plan.md --verify` → `VERIFY_HIT=22 VERIFY_MISS=0 VERIFY_MISMATCH=0 VERIFY: PASS`（本单自己的合同被自己的工具核对）。
- **全量**：本单无 Go / 前端改动；`go build ./...` + `go test ./...` 由 Gate-Board #2450（`type:batch`，OPEN）波次承担，Gate Scope: local。

## 红绿实证（变异体，全部实跑后已恢复）

| 变异 | 期望（红） | 实测输出 | 恢复后（绿） |
|------|-----------|----------|--------------|
| `scripts/contract-tokens.sh` 的 MISS 分支改为空语句 | 缺 token 不再判红 | FIXTURE_MISS=0、SELFTEST_EXIT=1、RESULT: FAIL、exit 1 | FIXTURE_MISS=1、SELFTEST_EXIT=0、RESULT: PASS |
| allowlist 删掉 `scripts/verify-2257.sh` | 未 source lib 的 runner 被扫出 | RUNNERS_NONCOMPLIANT=1、SELFTEST_EXIT=1、RESULT: FAIL、exit 1 | RUNNERS_NONCOMPLIANT=0、RESULT: PASS |
| `scripts/verify-lib.sh` 对账失败分支改成 `verify_lib_result pass; return 0` | 对账失败被吞 | LIB_MISS_EXIT=0、SELFTEST_EXIT=1、RESULT: FAIL、exit 1 | LIB_MISS_EXIT=1、RESULT: PASS |
| 删除 `AGENTS.md` 新增节 | 文档口径缺失 | DOC_RUNNER_LIB / DOC_TOKEN_SINGLESOURCE / DOC_CHECKLIST_USAGE / DOC_ALLOWLIST_SHRINK 全 0、SELFTEST_EXIT=1、RESULT: FAIL、exit 1 | 4/4 = 1、RESULT: PASS |

夹具本身即负例方向：`scripts/tests/fixtures/contract-tokens/plan-miss.md`（缺 token）、`scripts/tests/fixtures/contract-tokens/plan-value-mismatch.md`（取值不同）、`scripts/tests/fixtures/contract-tokens/plan-renamed.md`（合同改名、产物仍旧名，即 #2993 的 4 个 FAIL 形态）若被放行，测试即对应 FIXTURE 标记为 0。

## Accepted Plan 对照（11/11）

| 计划项 | 状态 |
|--------|------|
| B0 AGENTS.md 新增节（先文档） | 完成（R4） |
| B1 `scripts/contract-tokens.sh` 四种模式 + 诊断前缀 + 退出码 | 完成（R1） |
| B1 `--checklist` 输出「行 / 产物 / token / 合同命令」 | 完成（R1 附加断言） |
| B1 `--diff` 列 token 增/删/改（含改名 TOKEN_CHANGED） | 完成（R1 夹具 4） |
| B1 `--lint-plan` 7 列 / 单产物 / tmp 拒绝 / INCONSISTENT_GRANULARITY | 完成（R1 夹具 6、7） |
| B1 assert_type: prose 唯一豁免通道 + MANUAL_ROW | 完成（R1 夹具 5） |
| B2 provenance / finish / emit | 完成（R3） |
| B3 三个测试脚本 + fixtures | 完成（R1/R2/R3） |
| B4 allowlist `baseline_count: 252` + 只减不增 | 完成（R2） |
| B5 证据与总结 | 完成（本文件 + R1–R4 + `docs/evidence/3046/evidence.json`） |
| `## Core Update`（AGENTS.md 先改） | 完成（文档改动在 fix commit 内落地） |

## Evidence Contract（4/4 PASS）

| 行 | 产物 | 断言 | 结果 |
|----|------|------|------|
| R1 | `docs/evidence/3046/R1-contract-tokens.txt` | 8 token 全为期望值 + 末行 RESULT: PASS | PASS |
| R2 | `docs/evidence/3046/R2-runner-lib.txt` | 6 token 全为期望值 + 末行 RESULT: PASS | PASS |
| R3 | `docs/evidence/3046/R3-verify-lib.txt` | 6 token 全为期望值 + 末行 RESULT: PASS | PASS |
| R4 | `docs/evidence/3046/R4-doc.txt` | 4 token 全为期望值 + 末行 RESULT: PASS | PASS |

- `docs/evidence/3046/evidence.json`：4 行，每行恰好一条记录，`pass=true`，产物路径均存在。
- 自证：`bash scripts/contract-tokens.sh --plan docs/evidence/3046/plan.md --verify` → 22 token 命中，0 缺失，0 取值不符（22 = 8+6+6+4 减去 2 个派生占位：`ALLOWLIST_BASELINE=<n>`、`ALLOWLIST_COUNT<=ALLOWLIST_BASELINE` 不计字面量）。

## G0 Golden Acceptance

| artifact | assertions（可执行） | negative |
|----------|----------------------|----------|
| `docs/evidence/3046/R1-contract-tokens.txt` | FIXTURE_OK / FIXTURE_MISS / FIXTURE_VALUE_MISMATCH / FIXTURE_RENAME_DIFF / FIXTURE_PROSE_SKIP / FIXTURE_MULTI_ARTIFACT / FIXTURE_GRANULARITY 均为 1、SELFTEST_EXIT=0、首行 provenance、末行 RESULT: PASS | 任一夹具判反 → 对应 FIXTURE 标记为 0 |
| `docs/evidence/3046/R2-runner-lib.txt` | RUNNERS_NONCOMPLIANT=0、ALLOWLIST_BASELINE=252、ALLOWLIST_COUNT=252（≤ baseline）、UNLISTED_FAIL=1、ALLOWLIST_SHRINK_OK=1、SELFTEST_EXIT=0 | 未 source lib 仍绿 / allowlist 追加 → 对应 token 反转 |
| `docs/evidence/3046/R3-verify-lib.txt` | LIB_PASS_EXIT=0、LIB_MISS_EXIT=1、LIB_RESULT_LINE=1、LIB_PROVENANCE_LINE=1、LIB_TMP_ARTIFACT_EXIT=1、SELFTEST_EXIT=0 | 对账失败仍 0 / 缺 provenance / 接受 tmp 产物 → 对应 token 反转 |
| `docs/evidence/3046/R4-doc.txt` | DOC_RUNNER_LIB=1、DOC_TOKEN_SINGLESOURCE=1、DOC_CHECKLIST_USAGE=1、DOC_ALLOWLIST_SHRINK=1、SELFTEST_EXIT=0 | 缺节 → 对应 token 0 |

- headers：四份产物首行均为 `# build=1.0.55de8fc3c705 # commit=55de8fc3c705ebfbb45d94c71fd90ee0999c78af # dirty=false`。
- ID set：R1=8、R2=6、R3=6、R4=4，未增删。

## 矩阵 n/n（4/4）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| B1 合同解析/对账/差分/格式校验（验收矩阵 1–7） | PASS | `docs/evidence/3046/R1-contract-tokens.txt` |
| B4+B3 runner 采纳约束（验收矩阵 8） | PASS | `docs/evidence/3046/R2-runner-lib.txt` |
| B2 lib 端到端（provenance / RESULT / 对账失败传播 / tmp 产物拒绝） | PASS | `docs/evidence/3046/R3-verify-lib.txt` |
| B0 AGENTS.md 新增节 | PASS | `docs/evidence/3046/R4-doc.txt` |

无 N/A 行；无未完成行。

## Dependency Order / 验收规则

- 依赖：无（本单自包含；D6 要求工具不依赖 ~/.config/opencode，`scripts/contract-tokens.sh` 与 `scripts/verify-lib.sh` 只使用 bash + git + POSIX 文本工具）。
- 前置层：`scripts/verify-lib.sh`（B2）先于 runner 采纳守卫（B3/B4）落地；B0 文档先于代码。
- 未修改任何验收工具或规则（pre-ready-check.sh、verification-matrix.md、plan-lint.sh 均未触碰）；allowlist 只冻结现状，未新增条目。
- 无 out-of-scope 用户可见缺陷延期。

## 测试保真 / 端到端验收

- 不涉及回调 / 中间件 / 作用域 / 拦截器 → 测试保真 N/A。
- 不涉及数据、报表、执行链路 → E2E replay N/A（本单为静态工具 + 夹具矩阵；工具自身运行即为端到端：`--verify` 对本单合同 22 token 全绿）。

## 人工 / 部署侧

- 无部署侧动作（纯仓库内工具）：N/A。

## Pre-ready gate

`~/.config/opencode/scripts/pre-ready-check.sh 3046 ... --no-full-gate --gate-lock-scope host --fix-commit 55de8fc3c705ebfbb45d94c71fd90ee0999c78af`

- 报告：`docs/evidence/3046/pre-ready-3046.json`（`plan_sha256=91ec4601…`，`fix_commit=55de8fc3c705`）
- 结果：`RESULT: PASS`（P1/P2/P3/P4/P5/P6/P11/P12/P13/P14/P17/P18/P19/P20 PASS；P7/P8/P9/P10/P15/P16 N/A）
- 关键行：
  - `P4 PASS all 3 affected command(s) passed`
  - `P12 PASS Evidence Contract complete: 4 row(s) match the plan and have durable artifacts`
  - `P5 PASS covered by gate wave board #2450 (local scope)`
  - `P13 PASS fix commit and evidence artifacts are on origin/issue-3046`
  - `RESULT: PASS`

## Remote

- fix commit `55de8fc3c705` pushed：`origin/issue-3046@d09e17bea`（fix 为其祖先，P13 PASS）
- evidence commit pushed：`origin/issue-3046`（R1–R4 + evidence.json + 本文件）+ 本轮 gate 报告与总结更新


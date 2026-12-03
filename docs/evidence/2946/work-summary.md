## Work Summary — #2946 `api-endpoint-check --check` 对缺 `/api` 前缀的端点引用静默通过

### 修改内容与涉及文件

| 文件 | 变更 |
|------|------|
| `scripts/api-endpoint-check.sh` | 新增 `extract_refs_any()`（仅 `--check` 使用，方法集含 HEAD/OPTIONS，与外部 ENDPOINT_RE 对齐）；`cmd_check` 对每条引用判 `^/api(/|$)`，不满足 → `BAD_PREFIX: <METHOD> <原始路径> (line N)` 并计入 unknown；零引用 → `WARN:NO_ENDPOINTS_FOUND` + 不打印汇总行 + exit 1；`--quiet` 只抑制 `OK:`；`extract_refs()` 一字未动（`--coverage` 口径零变化）；头部用法注释同步 |
| `scripts/tests/test_api_endpoint_check.sh` | 新增 R4 段：裸路径 fixture、混合文档、空文件、纯散文、外部 URL、`HEAD` 裸路径、`--quiet`、`--coverage` 对裸路径 `stale=0` |
| `scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md` | 新增 fixture（2 条裸路径，第 3/4 行，对应 #2772 偏差形态） |
| AGENTS.md（核心文档） | 「Endpoint Table Rule」规则 4 增加 `TOTAL>0`；新增规则 6（缺 `/api` 前缀判违规 + 复现命令 + 方法集说明）；14 条历史偏差表补「表内为历史原文」注释 |
| `scripts/verify-2946.sh` | 新增证据执行器 r0（红绿）/ r1（前缀矩阵）/ r2（覆盖提取回归）/ r3（单测+语法+--help+文档 token） |

**Commit**：fix `0400f4380d23823f3d361467b61b9fc015b970f9`（短码 0400f4380）。

### 开工基线复核（Accepted Plan §1，全部符合）

| 复核项 | 期望 | 实测（修前） |
|--------|------|------|
| `scripts/tests/test_api_endpoint_check.sh` | exit 0 / `TESTS_PASSED=1` | 一致 |
| 裸路径 fixture 的 `--check` | exit 0 且 `TOTAL=0`（红态） | `OLD_EXIT=0`、`OLD_TOTAL=0`、`OLD_BAD=0` |
| `--coverage --json`（真实 api.md） | 与 §0 #6 一致 | 修后仍 `COV_REAL_SUM_OK=1`（库内 `covered+missing=total` 恒成立） |
| `--extract`（fixture main.go） | `TOTAL=5` | `EXTRACT_TOTAL=5` |

### 验证层级（Issue #70 / #2651）

- 本单层（已执行）：`bash scripts/tests/test_api_endpoint_check.sh`（`TESTS_PASSED=1`）、`bash -n` 语法、--help 口径、前缀/空输入/方法集矩阵（14 token）、覆盖与提取口径回归（11 token）、红绿对照（6 token）。
- 批次层（不在本单执行）：本单零 Go、零前端；全量回归由门禁波次看板 #2450 承担（Gate Scope: local）。

### Remote

remote: origin/issue-2946@<evidence-sha>; fix=0400f4380d23823f3d361467b61b9fc015b970f9 pushed=yes; evidence=<evidence-sha> pushed=yes

### 红绿实证（R0）

- 同一 fixture（`scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md`）、同一 registry fixture；旧版脚本取自 `git merge-base origin/develop HEAD`：
  `OLD_EXIT=0`、`OLD_TOTAL=0`、`OLD_BAD=0`（缺陷复现：完全没检查却报成功）。
- 修后脚本：`NEW_EXIT=1`、`NEW_TOTAL=2`、`NEW_BAD=2`（两条裸路径均 `BAD_PREFIX`）。
- 产物：`docs/evidence/2946/R0-redgreen.txt`

### Accepted Plan 对照（逐条）

| 计划项 | 状态 |
|--------|------|
| C1 脚本：宽提取器（仅 `--check`）+ 前缀判定 + 零引用判红 + `--quiet` 语义 + 头部注释 | 完成 |
| C2 单测追加 R4 段（8 类输入） | 完成 |
| C3 新增 fixture `scripts/tests/fixtures/api-endpoint-check/doc-no-prefix.md` | 完成 |
| C4 AGENTS.md 规则 4/新增规则 6/历史表注释 | 完成 |
| C5 `scripts/verify-2946.sh` r0–r3 | 完成 |
| §3 语义变更 F1–F7（F1/F2 翻转，F3–F7 保持） | 完成（`extract_refs` 零 diff） |
| Files 清单 | 全部落地（5 个实现/测试/文档 + 4 份证据 + plan.md + work-summary.md + changed-files.txt） |

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | 本单不改任何 API 端点；AGENTS.md「Endpoint Table Rule」规则 4/6 与本单实现的判定口径逐字对应（`BAD_PREFIX` / `TOTAL>0` / 方法集含 HEAD·OPTIONS） | 一致（R3 文档 token） |
| docs ↔ 工具 | `--check` 的三种输出（OK / UNKNOWN_ENDPOINT / BAD_PREFIX）与规则 1/4/6 一一对应；`--coverage` 仍走 `extract_refs()`（只认 `/api/`），与规则 5 的「只报告」一致 | 一致（R1/R2 token） |
| 工具 ↔ 外部消费方 | 新提取器方法集 `GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS` 与 ~/.config/opencode/scripts/plan-lint.sh / ops-followup.sh 的 `ENDPOINT_RE` 对齐，避免「外部触发 → 本脚本提取 0 → 被判红」的空转 | 一致（D4） |

### Evidence Contract

| 行 | 结论 | 产物 |
|----|------|------|
| R0 | PASS（`OLD_EXIT=0`/`OLD_TOTAL=0`/`OLD_BAD=0`；`NEW_EXIT=1`/`NEW_TOTAL=2`/`NEW_BAD=2`） | `docs/evidence/2946/R0-redgreen.txt` |
| R1 | PASS（14 token 全为期望值） | `docs/evidence/2946/R1-prefix-matrix.txt` |
| R2 | PASS（11 token；`COV_GOOD=5/0/0/5`、`COV_NOPREFIX_STALE=0`、`EXTRACT_TOTAL=5`） | `docs/evidence/2946/R2-regression.txt` |
| R3 | PASS（9 token；`TESTS_PASSED=1`、`AGENTS_DEVIATION_SAMPLES=14`） | `docs/evidence/2946/R3-tests.txt` |
| R4 | PASS（`RESULT: PASS`，fail=0） | `docs/evidence/2946/pre-ready-2946.json` |

汇总：`docs/evidence/2946/evidence.json`（build 含 fix 短码 0400f4380、commit 为 fix 提交、dirty=false）。

### G0 Golden Acceptance

| 行 | artifact | 可执行断言 | 负例（必须失败） |
|----|----------|-----------|------------------|
| R0 | `docs/evidence/2946/R0-redgreen.txt` | 首行 provenance；6 token 逐条相等 | 旧脚本也报 `OLD_TOTAL=2`（红态无效）/ 修后 `NEW_EXIT=0` |
| R1 | `docs/evidence/2946/R1-prefix-matrix.txt` | 首行 provenance；14 token；`BAD_PREFIX` 行号 3、4 | 裸路径仍 exit 0 / 空输入仍打印汇总行 / URL 被误判 / HEAD 未识别 |
| R2 | `docs/evidence/2946/R2-regression.txt` | 首行 provenance；11 token | `--coverage` 把裸路径算进 stale / extract 计数变化 |
| R3 | `docs/evidence/2946/R3-tests.txt` | 首行 provenance；9 token | 单测失败 / --help 截断 / AGENTS 规则缺失 |
| R4 | `docs/evidence/2946/pre-ready-2946.json` | summary.result=PASS、fail=0 | 任一 P FAIL |

### Dependency Order / 验收规则

- Dependencies：无。未修改任何既有验收工具语义（`extract_refs()` / `--coverage` / `--update-baseline` 均未改动）；`scripts/verify-2776.sh` / `scripts/verify-2777.sh` 未改（D8），其断言本应天然保持绿。
- 不改 `docs/spec/api/api.md` 内容（D10，另立后续）；不改 `backend/main.go` 路由。

### Verification Matrix（逐行）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R0 裸路径引用的红绿翻转 | PASS | `docs/evidence/2946/R0-redgreen.txt` |
| R1 前缀/空输入/方法集矩阵 | PASS | `docs/evidence/2946/R1-prefix-matrix.txt` |
| R2 覆盖/提取口径零回归 | PASS | `docs/evidence/2946/R2-regression.txt` |
| R3 单测 + 语法 + --help + AGENTS 规则 | PASS | `docs/evidence/2946/R3-tests.txt` |
| R4 门禁 | PASS | `docs/evidence/2946/pre-ready-2946.json` |

### 证据真实性 / 持久化

- 四份文本产物均落 `docs/evidence/2946/`，首行 `dirty=false`（生成于 fix 提交 0400f4380，tracked-clean）；provenance 由执行器 `scripts/verify-2946.sh` 自身产出（不手工拼装）。
- 不同矩阵行不复用同一份证据；R0 的旧版脚本来自 `git merge-base origin/develop HEAD`，与 §0 现状判定同源。

### 人工 / 部署侧（不阻塞本单 ready）

- 无。纯脚本 + 规则文档改动，随下一次合并生效。
- 后续（建议另立 Issue，Owner 决定）：ops-followup.sh 的 exit 1 分支只 grep `UNKNOWN_ENDPOINT:`，遇到 `BAD_PREFIX` 会落到兜底消息（跨仓，本单不改）；`docs/spec/api/api.md` 的 30 处裸路径引用是否统一补前缀。

*Model: deepseek/deepseek-flash*

### Pre-ready gate

命令（工作树 /home/coder/worktrees/tuneloop/wt-2946）：

```
~/.config/opencode/scripts/pre-ready-check.sh 2946 \
  --summary-file docs/evidence/2946/work-summary.md \
  --changed-files docs/evidence/2946/changed-files.txt \
  --affected-cmd "bash scripts/tests/test_api_endpoint_check.sh" \
  --evidence-file docs/evidence/2946/evidence.json \
  --fix-commit 0400f4380d23823f3d361467b61b9fc015b970f9 \
  --gate-lock-scope host \
  --report docs/evidence/2946/pre-ready-2946.json
```

结果：

```
P1 PASS  P2 PASS  P3 PASS  P4 PASS  P5 PASS (covered by gate wave board #2450, local scope)
P6 PASS  P7 N/A   P8 N/A   P9 N/A   P10 N/A
P11 PASS P12 PASS P13 PASS P14 PASS P15 N/A
P16 N/A  P17 PASS P18 PASS P19 PASS P20 PASS
RESULT: PASS
```

报告：`docs/evidence/2946/pre-ready-2946.json`（已推送，HEAD=88326fdc4）。

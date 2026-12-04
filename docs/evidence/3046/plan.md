## Accepted Plan — #3046（Rev 1）证据 runner 合同 token 对账（repo-local：`contract-tokens.sh` + `verify-lib.sh`）

**Tags**: code:bash, doc, meta
**依赖**: 无

> **Architect 裁定摘要（`origin/develop` @ `c1082193f`，只读核对）**
>
> 1. 缺陷属实且是**结构性的**：同一组 token 被手写在四处（计划 §5 合同、`scripts/verify-<N>.sh` 断言、测试里的 token 输出、`docs/evidence/<N>/evidence.json` 的 `assert`）。#2993 Round 1/2 的 4 个 FAIL 全是「`pass=true` 但产物里没有该 token / 取值不同」，而 `pre-ready-check.sh` P12 只比对 `evidence.json` 与计划**字符串**，不读产物，因此 gate 放行。
> 2. 本单**只做 repo-local 工具**，不改全局 `/work`、不改 `~/.config/opencode/scripts/pre-ready-check.sh`、不改 `verification-matrix.md`（提案 B 另立）。这是用户明确划定的边界（D1）。
> 3. 合同是唯一源：`scripts/contract-tokens.sh --checklist` 从**计划文件**解析 token 并输出「实现清单」，runner 用 `verify_lib_finish` 自动对账；对账失败该行 `RESULT: FAIL`。
> 4. 存量 252 个 `scripts/verify-*.sh` **不在本单改造**（只覆盖新增/修改）：用 `scripts/tests/verify-runners-allowlist.txt` 冻结清单 + `baseline_count` 头注，测试断言「非 allowlist 的新 runner 必须 source lib」且「allowlist 只减不增」。
> 5. `AGENTS.md` 属本仓核心文档（`## Core Documents`），本单在其内新增一节，故计划带 `## Core Update` 且**先改文档再改代码**。

### 0. 现状核对（`origin/develop` @ `c1082193f`，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `scripts/verify-*.sh`（`git ls-files` 计 252 个） | 各自手写 token 行；无一 source 公共库（`grep -l verify_lib_finish` = 0） | 新增 `scripts/verify-lib.sh`，存量走 allowlist 冻结 |
| 2 | 计划 §5 Evidence Contract | token 只以散文/期望值列出现 | `contract-tokens.sh --checklist/--verify` 解析 7 列合同表（`行 ID` / `命令` / `产物` / `断言` / `期望值` / `负例` / `责任人`） |
| 3 | `docs/evidence/<N>/evidence.json` | `assert` 与产物无机器对账 | 不在本单改 pre-ready；由 runner 侧 `verify_lib_finish` 前置拦截 |
| 4 | 全局 `pre-ready-check.sh` P12 | 只做字符串匹配 | **不改**（D1）；本单只让缺陷更早暴露 |
| 5 | `scripts/tests/` | 已有 bash 自测（如 `test_api_endpoint_check.sh`） | 沿用同族风格新增 3 个测试脚本 + fixtures |

### 1. Input Truth & Tool Preflight

- **Source of truth**：计划文件的 `## Evidence Contract` 表（7 列）与产物文本本身；`evidence.json` 与 runner 断言都不是事实来源（它们正是被对账的一方）。
- **口径**：token 形态固定 `NAME=VALUE`（`NAME` = `[A-Z][A-Z0-9_]*`，`VALUE` = 整数或 `0|1`）；同一行 token 粒度一致；每行**恰好一个**仓库可见产物（`tmp/` 路径判 `BAD_ARTIFACT`）。
- **豁免**：行内声明 `assert_type: prose` → 不判缺失，列入「人工判定行」清单（人工 rubric 由 Auditor 承担）。
- **聚合声明**：行内若同时出现 `T` 与 `T_<后缀>` 形态（聚合 + 分端），必须带 `aggregate_of: T_A,T_B`，否则 `INCONSISTENT_GRANULARITY`（对应 #2993 R4 的聚合/分端混用）。
- **损坏输入拒绝**：计划不可读 / 表头不是 7 列 / 产物不存在或为空 / 产物位于 `tmp/` → `verify` 判红（exit 1）；工具自身用法错误 → exit 2，不得返回 0。
- **工具盲区**：
  1. 只解析 canonical 7 列合同；旧 6 列计划按「责任人缺省 = dev」容忍（与 plan-lint 口径一致），但 `--verify` 仅对 7 列生效；
  2. 不解析散文断言（靠 `assert_type: prose` 显式豁免）；
  3. 不校验业务语义（DOM 顺序等仍由 fixture 负责）；
  4. 不引入 CI 阈值/覆盖率。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | 新增 runner 的 token 来源 | 手写 | 必须 `contract-tokens.sh --checklist` 产出后照抄，并由 `verify_lib_finish` 对账 | 本单 |
| F2 | 既有 252 个 runner | 无约束 | allowlist 冻结（`baseline_count` 头注 + 只减不增） | 本单 D3 |
| F3 | 计划合同格式 | 无机器校验 | `--lint-plan` 校验 `TOKEN=VALUE` / 单产物 / 粒度一致 | 本单 |
| F4 | 全局 `pre-ready-check.sh` / `/work` / `verification-matrix.md` | — | **逐字不改** | 本单 D1 |

### 3. 变更点（逐项，含验证方式）

- **B0（先做）`AGENTS.md` 新增一节「证据 runner 与合同 token」**：合同是唯一源、新增/修改 runner 必须 source `scripts/verify-lib.sh` 并以 `verify_lib_finish` 收尾、禁止手打 token、`TOKEN=VALUE` 与粒度一致性、实现前先跑 `--checklist`、allowlist 只减不增。验证：R4。
- **B1 `scripts/contract-tokens.sh`**：
  - `--plan <file> [--issue N]`：awk 解析 `## Evidence Contract` 数据行；忽略表头/分隔行；跳过 `assert_type: prose`；
  - `--checklist`：输出 `row | artifact | token=value ... | 合同命令`；
  - `--verify [--dir DIR]`：逐行核对存在性与取值 → `MISS:<row>:<token>` / `VALUE_MISMATCH:<row>:<token> expected=<x> actual=<y>` / `BAD_ARTIFACT:<row>:<path>`；有任一失败 exit 1；
  - `--diff <old.md>`：输出 `TOKEN_ADDED/REMOVED/CHANGED:<row>:<token>`；
  - `--lint-plan`：`TOKEN=VALUE` 形态、单产物、`tmp/` 拒绝、`INCONSISTENT_GRANULARITY` 检测（聚合须 `aggregate_of:`）；
  - 退出码：0 通过 / 1 判红 / 2 用法或基础设施。
  验证：R1（fixtures 1–7）。
- **B2 `scripts/verify-lib.sh`**：`verify_lib_provenance <issue>`（首行 `# build=1.0.<短码> # commit=<sha> # dirty=<bool>`）、`verify_lib_finish <issue> [--artifact DIR]`（末行 `RESULT: PASS|FAIL`，并在 fail 时打印 `MISS`/`VALUE_MISMATCH` 明细）、`verify_lib_emit TOKEN=VALUE`（只允许合法形态）。验证：R3。
- **B3 测试与 fixtures**：`scripts/tests/test_contract_tokens.sh`（覆盖 Issue 验收矩阵 1–7）、`scripts/tests/test_verify_lib_finish.sh`（lib 端到端 + `tmp/` 产物拒绝 + provenance 行）、`scripts/tests/test_verify_runners_use_lib.sh`（矩阵 8：allowlist 外 runner 未 source lib → FAIL；allowlist 只减不增）。验证：R1/R2/R3。
- **B4 `scripts/tests/verify-runners-allowlist.txt`**：`# baseline_count: <252>` 头注 + `git ls-files 'scripts/verify-*.sh'` 全量清单（本单新建，仅冻结现状）。验证：R2。
- **B5 证据与总结**：`docs/evidence/3046/{plan.md,evidence.json,work-summary.md,changed-files.txt,pre-ready-3046.json}` 与 R1–R4 产物。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1 合同解析/对账/差分/格式校验（验收矩阵 1–7） | `scripts/contract-tokens.sh` | `bash scripts/tests/test_contract_tokens.sh` | 修后 HEAD，fixtures 内联/文件 | bash + POSIX awk | `FIXTURE_OK=1`、`FIXTURE_MISS=1`、`FIXTURE_VALUE_MISMATCH=1`、`FIXTURE_RENAME_DIFF=1`、`FIXTURE_PROSE_SKIP=1`、`FIXTURE_MULTI_ARTIFACT=1`、`FIXTURE_GRANULARITY=1`、`SELFTEST_EXIT=0` | R1（`docs/evidence/3046/R1-contract-tokens.txt`） |
| B4+B3 runner 采纳约束（验收矩阵 8） | `scripts/tests/test_verify_runners_use_lib.sh` | `bash scripts/tests/test_verify_runners_use_lib.sh` | 修后 HEAD，遍历 `git ls-files 'scripts/verify-*.sh'` | bash | `RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=<n>`、`ALLOWLIST_COUNT<=ALLOWLIST_BASELINE`、`UNLISTED_FAIL=1`、`ALLOWLIST_SHRINK_OK=1`、`SELFTEST_EXIT=0` | R2（`docs/evidence/3046/R2-runner-lib.txt`） |
| B2 lib 端到端（provenance / RESULT / 对账失败传播 / tmp 产物拒绝） | `scripts/verify-lib.sh` | `bash scripts/tests/test_verify_lib_finish.sh` | 修后 HEAD，fixture runner + fixture 产物 | bash | `LIB_PASS_EXIT=0`、`LIB_MISS_EXIT=1`、`LIB_RESULT_LINE=1`、`LIB_PROVENANCE_LINE=1`、`LIB_TMP_ARTIFACT_EXIT=1`、`SELFTEST_EXIT=0` | R3（`docs/evidence/3046/R3-verify-lib.txt`） |
| B0 AGENTS.md 新增节 | `AGENTS.md` | `bash scripts/tests/test_contract_tokens.sh --doc-check` | 修后 HEAD，静态口径扫描 | 文档 | `DOC_RUNNER_LIB=1`、`DOC_TOKEN_SINGLESOURCE=1`、`DOC_CHECKLIST_USAGE=1`、`DOC_ALLOWLIST_SHRINK=1` | R4（`docs/evidence/3046/R4-doc.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/tests/test_contract_tokens.sh > docs/evidence/3046/R1-contract-tokens.txt` | `docs/evidence/3046/R1-contract-tokens.txt` | exit 0；首行 provenance；含 `FIXTURE_OK=1`、`FIXTURE_MISS=1`、`FIXTURE_VALUE_MISMATCH=1`、`FIXTURE_RENAME_DIFF=1`、`FIXTURE_PROSE_SKIP=1`、`FIXTURE_MULTI_ARTIFACT=1`、`FIXTURE_GRANULARITY=1`、`SELFTEST_EXIT=0`；末行 `RESULT: PASS` | 8 token 全为期望值 | 缺 token 不判红 → `FIXTURE_MISS=0`；取值不同不判红 → `FIXTURE_VALUE_MISMATCH=0`；散文行被误判缺失 → `FIXTURE_PROSE_SKIP=0`；多产物不报 `BAD_ARTIFACT` → `FIXTURE_MULTI_ARTIFACT=0`；聚合/分端混用不报 → `FIXTURE_GRANULARITY=0` | dev |
| R2 | `bash scripts/tests/test_verify_runners_use_lib.sh > docs/evidence/3046/R2-runner-lib.txt` | `docs/evidence/3046/R2-runner-lib.txt` | exit 0；首行 provenance；含 `RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=<n>`、`ALLOWLIST_COUNT<=ALLOWLIST_BASELINE`、`UNLISTED_FAIL=1`、`ALLOWLIST_SHRINK_OK=1`、`SELFTEST_EXIT=0`；末行 `RESULT: PASS` | 6 token 全为期望值 | 新增 runner 不 source lib 仍判绿 → `RUNNERS_NONCOMPLIANT>0`；allowlist 被追加 → `ALLOWLIST_SHRINK_OK=0`；allowlist 外 runner 被漏扫 → `UNLISTED_FAIL=0` | dev |
| R3 | `bash scripts/tests/test_verify_lib_finish.sh > docs/evidence/3046/R3-verify-lib.txt` | `docs/evidence/3046/R3-verify-lib.txt` | exit 0；首行 provenance；含 `LIB_PASS_EXIT=0`、`LIB_MISS_EXIT=1`、`LIB_RESULT_LINE=1`、`LIB_PROVENANCE_LINE=1`、`LIB_TMP_ARTIFACT_EXIT=1`、`SELFTEST_EXIT=0`；末行 `RESULT: PASS` | 6 token 全为期望值 | 对账失败仍 exit 0 → `LIB_MISS_EXIT=0`；末行不是 `RESULT:` → `LIB_RESULT_LINE=0`；缺 provenance → `LIB_PROVENANCE_LINE=0`；`tmp/` 产物被接受 → `LIB_TMP_ARTIFACT_EXIT=0` | dev |
| R4 | `bash scripts/tests/test_contract_tokens.sh --doc-check > docs/evidence/3046/R4-doc.txt` | `docs/evidence/3046/R4-doc.txt` | exit 0；首行 provenance；含 `DOC_RUNNER_LIB=1`、`DOC_TOKEN_SINGLESOURCE=1`、`DOC_CHECKLIST_USAGE=1`、`DOC_ALLOWLIST_SHRINK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 文档缺节 → 对应 token 0；文档仍鼓励手写 token → `DOC_TOKEN_SINGLESOURCE=0` | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `scripts/tests/fixtures/contract-tokens/` 下 7 份计划夹具（ok/miss/value-mismatch/renamed/prose/multi-artifact/granularity）+ 3 份产物夹具 | `bash scripts/tests/test_contract_tokens.sh` | `docs/evidence/3046/R1-contract-tokens.txt` | 7 个夹具各自期望退出码与诊断前缀（`MISS:` / `VALUE_MISMATCH:` / `TOKEN_CHANGED:` / `BAD_ARTIFACT:` / `INCONSISTENT_GRANULARITY`）逐一命中；`ok` 夹具 `--verify` exit 0 且 `MISS=0` | 任一夹具判反（如 miss 夹具 exit 0）→ 对应 `FIXTURE_*=0` |
| R2 | 真实 `git ls-files 'scripts/verify-*.sh'`（本单新增的 allowlist 冻结现状） | `bash scripts/tests/test_verify_runners_use_lib.sh` | `docs/evidence/3046/R2-runner-lib.txt` | 非 allowlist runner 全部 source lib；`ALLOWLIST_COUNT <= ALLOWLIST_BASELINE`；临时新增一个不 source lib 的 runner 夹具 → 判红（`UNLISTED_FAIL=1`） | allowlist 追加新行 → `ALLOWLIST_SHRINK_OK=0`；未 source lib 仍绿 → `RUNNERS_NONCOMPLIANT>0` |
| R3 | fixture runner `scripts/tests/fixtures/contract-tokens/runner-fixture.sh` + 对齐/缺失两份产物 | `bash scripts/tests/test_verify_lib_finish.sh` | `docs/evidence/3046/R3-verify-lib.txt` | 对齐产物 → exit 0 + `RESULT: PASS`；缺失产物 → exit 1 + `RESULT: FAIL` 且打印 `MISS:`；`tmp/` 产物 → exit 1 | 缺 token 仍 PASS → `LIB_MISS_EXIT=0`；无 provenance → `LIB_PROVENANCE_LINE=0` |
| R4 | `AGENTS.md` 新增节文本 | `bash scripts/tests/test_contract_tokens.sh --doc-check` | `docs/evidence/3046/R4-doc.txt` | 4 个文档 token 命中；不出现「手写 token 允许」类表述 | 缺节 → token 为 0 |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（由 `verify-lib.sh` 生成）。
- **title/section order**：provenance → 夹具 token → `SELFTEST_EXIT` → `RESULT: PASS|FAIL`。
- **ID set**：R1 = 8 token；R2 = 6；R3 = 6；R4 = 4；不得增删。
- **language**：token 名全大写英文；取值整数或 `0|1`；诊断前缀固定 `MISS:` / `VALUE_MISMATCH:` / `BAD_ARTIFACT:` / `INCONSISTENT_GRANULARITY`。
- **derived values**：`ALLOWLIST_BASELINE` 取 allowlist 头注；`ALLOWLIST_COUNT` 取文件非注释行数；`RUNNERS_NONCOMPLIANT` 由实际遍历派生，不写死。
- **semantic rubric（R1，评审角色 = Auditor）**：每个夹具必须**真的调用** `scripts/contract-tokens.sh`（不得在测试里伪造诊断字符串）；`ok` 夹具必须走完整 `--verify` 路径。
- **negative**：见 G0 negative 列；`negative_result` 写入 `docs/evidence/3046/evidence.json`。

## Artifact Provenance

- 每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（由 `scripts/verify-lib.sh` 生成，`FIX_REF` 可覆盖并校验祖先关系）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$ ，并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。
- artifact 清单（逐项出现在 `### Files`）：
  - `docs/evidence/3046/R1-contract-tokens.txt` — token：`FIXTURE_OK=1`、`FIXTURE_MISS=1`、`FIXTURE_VALUE_MISMATCH=1`、`FIXTURE_RENAME_DIFF=1`、`FIXTURE_PROSE_SKIP=1`、`FIXTURE_MULTI_ARTIFACT=1`、`FIXTURE_GRANULARITY=1`、`SELFTEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3046/R2-runner-lib.txt` — token：`RUNNERS_NONCOMPLIANT=0`、`ALLOWLIST_BASELINE=<n>`、`UNLISTED_FAIL=1`、`ALLOWLIST_SHRINK_OK=1`、`SELFTEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3046/R3-verify-lib.txt` — token：`LIB_PASS_EXIT=0`、`LIB_MISS_EXIT=1`、`LIB_RESULT_LINE=1`、`LIB_PROVENANCE_LINE=1`、`LIB_TMP_ARTIFACT_EXIT=1`、`SELFTEST_EXIT=0`、`RESULT: PASS`
  - `docs/evidence/3046/R4-doc.txt` — token：`DOC_RUNNER_LIB=1`、`DOC_TOKEN_SINGLESOURCE=1`、`DOC_CHECKLIST_USAGE=1`、`DOC_ALLOWLIST_SHRINK=1`、`RESULT: PASS`

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `AGENTS.md` | 无「证据 runner 与合同 token」相关章节（现有 §强制验证清单 只说明何时跑 gate） | 新增一节：合同（计划 `## Evidence Contract`）是 token 唯一源；新增/修改的 `scripts/verify-<N>.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish` 收尾；禁止手写 token；token 形态 `NAME=VALUE` 与同行粒度一致（聚合须 `aggregate_of:`）；实现前先跑 `contract-tokens.sh --checklist`；`scripts/tests/verify-runners-allowlist.txt` 只减不增 | #2993 Round 1/2 出现 4 行「`pass=true` 但产物无该 token」，P12 不读产物；把对账前移到实现时与提交前 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 只改 repo-local `scripts/` 与 `AGENTS.md`；**不改** 全局 `/work`、`pre-ready-check.sh`、`verification-matrix.md` | Architect | 本计划接受即锁定 | 越界改全局 = 跨仓影响其它项目 → REJECT |
| D2 合同是 token 唯一源；runner 侧对账失败必须让该行 `RESULT: FAIL` | Architect | 本计划接受即锁定 | 对账失败仍 PASS → `LIB_MISS_EXIT=0` FAIL |
| D3 存量 252 个 runner 不改造，allowlist 冻结且只减不增 | Architect | 本计划接受即锁定 | 追加 allowlist 条目 → `ALLOWLIST_SHRINK_OK=0` FAIL |
| D4 `assert_type: prose` 是唯一豁免通道；无豁免的散文断言按缺失判红 | Architect | 本计划接受即锁定 | 静默跳过散文 → `FIXTURE_PROSE_SKIP=0` 不可信 |
| D5 聚合/分端混用必须显式 `aggregate_of:` | Architect | 本计划接受即锁定 | 混用不报 → `FIXTURE_GRANULARITY=0` FAIL |
| D6 工具不依赖 `~/.config/opencode` 下任何脚本（唯一源必须本仓可复现） | Architect | 本计划接受即锁定 | 依赖全局脚本 = 他机不可复现 → REJECT |

## Out of Scope

- 不改全局 `/work`、`pre-ready-check.sh` P12/P21、`verification-matrix.md`（提案 B 另立 Issue）。
- 不改造存量 252 个 `scripts/verify-*.sh`（只冻结 + 约束新增/修改）。
- 不引入 CI 阈值、覆盖率或 token 全量迁移。
- 不解析散文断言的语义（只做豁免登记）。

## Dependencies

无

### Files

- `AGENTS.md`
- `scripts/contract-tokens.sh`
- `scripts/verify-lib.sh`
- `scripts/tests/test_contract_tokens.sh`
- `scripts/tests/test_verify_lib_finish.sh`
- `scripts/tests/test_verify_runners_use_lib.sh`
- `scripts/tests/verify-runners-allowlist.txt`
- `scripts/tests/fixtures/contract-tokens/plan-ok.md`
- `scripts/tests/fixtures/contract-tokens/plan-miss.md`
- `scripts/tests/fixtures/contract-tokens/plan-value-mismatch.md`
- `scripts/tests/fixtures/contract-tokens/plan-renamed.md`
- `scripts/tests/fixtures/contract-tokens/plan-prose.md`
- `scripts/tests/fixtures/contract-tokens/plan-multi-artifact.md`
- `scripts/tests/fixtures/contract-tokens/plan-granularity.md`
- `scripts/tests/fixtures/contract-tokens/artifact-ok.txt`
- `scripts/tests/fixtures/contract-tokens/artifact-miss.txt`
- `scripts/tests/fixtures/contract-tokens/artifact-mismatch.txt`
- `scripts/tests/fixtures/contract-tokens/runner-fixture.sh`
- `docs/evidence/3046/plan.md`
- `docs/evidence/3046/R1-contract-tokens.txt`
- `docs/evidence/3046/R2-runner-lib.txt`
- `docs/evidence/3046/R3-verify-lib.txt`
- `docs/evidence/3046/R4-doc.txt`
- `docs/evidence/3046/evidence.json`
- `docs/evidence/3046/work-summary.md`
- `docs/evidence/3046/changed-files.txt`
- `docs/evidence/3046/pre-ready-3046.json`

### Workload

- Size: L
- Basis: 2 个新工具 + 3 个测试脚本 + allowlist + 12 份 fixtures + 1 篇核心文档 + 4 条证据行；无 migration、无 API/DB、无跨仓依赖
- Confidence: medium（工具解析口径与「聚合/分端」判据需在实现时用夹具钉死）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/tests/test_contract_tokens.sh` / `bash scripts/tests/test_verify_lib_finish.sh` / `bash scripts/tests/test_verify_runners_use_lib.sh`（均为秒级）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3046 --summary-file docs/evidence/3046/work-summary.md --changed-files docs/evidence/3046/changed-files.txt --evidence-file docs/evidence/3046/evidence.json --report docs/evidence/3046/pre-ready-3046.json`
- 全量：`go build ./...` + `go test ./...` 由 Gate-Board #2450 波次承担（本单无 Go 改动）。

*Model: DeepSeek V4.1 Flash 1017*


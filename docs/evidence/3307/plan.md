## Accepted Plan (Rev 2)

Issue: #3307 — [Phase 1A] 补齐静态门禁测试与边界
Checks-Index: v1

Tags: doc, workflow

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "doc,workflow" --files "scripts/release-data-migration-check.sh,scripts/tests/test_release_data_migration_check.sh,docs/ops/release-data-migration.md,scripts/verify-3307.sh" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`。
> → 同次输出 `WARN:CHECK_CAP dropped=design-doc-coverage.md,audit-report-template.md,delivery-self-proof.md,evidence-provenance.md,golden-acceptance.md,investigation-packet.md,multi-node-collaboration.md,plan-source.md,pre-ready.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md`。
> 被丢弃模块一律记 `SKIP:CHECK_NOT_SELECTED <module>`，并在 `## Decision Lock` 内联承担：
> * `test-and-audit-card` / `golden-acceptance`：本单全部验收都是「fixture → 期望 rc/token」的确定性断言，§1.2 用例表即 G0 记录源，R1–R4 逐行给出 fixture/entry/artifact/assertions。
> * `evidence-provenance`：`scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_finish`）承担首行 provenance 与合同对账（#3046）。
> * `migration-audit` / `contract-check`：本单不新增/不修改任何 SQL 迁移与 API 端点（`git diff --stat` 只含 shell/markdown），`N/A`。
> * `silent-error-check` / `reachability`：门禁新增判定只改「合同结构校验」错误集合，无运行时分支；唯一新代码路径由 E1/E2/E3 正负例覆盖。
> * `core-doc-check` / `core-update-audit`：`docs/ops/release-data-migration.md` **不在** `AGENTS.md` §Core Documents 清单 → 无 `## Core Update`。
> * `multi-node-collaboration` / `plan-source` / `pre-ready`：`/work` 侧既有流程承担（`plan-source.sh --fresh`、`pre-ready-check.sh`），本计划不自造平行入口。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|ls-tree|grep|diff` / `grep` / `sed` / `ls` / `python3`（只在 `tmp/rdm-probe-3307` 的临时 git 仓库里做行为探针），未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连库。R1–R4 证据由 `/work` 在 heavy 结点生成。

## 0. 事实口径（只读核对）

| 事实 | 可复现证据 |
|---|---|
| 门禁/测试/设计文档尚未进入 `develop`（#3304 `status:todo`） | `git ls-tree -r --name-only origin/develop -- scripts/release-data-migration-check.sh scripts/tests/test_release_data_migration_check.sh docs/ops/release-data-migration.md` → 0 行；`gh issue view 3304 --json labels -q '.labels[].name'` → `status:todo` |
| 权威文件仍在设计分支 `6a0385cb8` | `git log --oneline -1 origin/feat/release-data-migration-check` → `6a0385cb8 docs(release): template — applied evidence, release order, dual status`；`git diff --stat origin/develop...origin/feat/release-data-migration-check` → 7 files |
| 既有测试套件 17 条断言、当前全绿 | `git show 6a0385cb8:scripts/tests/test_release_data_migration_check.sh \| grep -cE '(ok\|bad) "'` → 17；在 `tmp/rdm-probe-3307/rundir` 镜像目录执行套件 → 17×`PASS:` + `RESULT: PASS` |
| 门禁现有 38 个 `E_*` 错误码，**无**同名重复判定（Rev 1 记作 39，实测 38；新增后共 39） | `git show 6a0385cb8:scripts/release-data-migration-check.sh \| grep -oE 'E_DATA_[A-Z_]+' \| sort -u \| wc -l` → 38；`git show 6a0385cb8:scripts/release-data-migration-check.sh \| grep -c DUPLICATE` → 0 |
| Issue 第 1 条与第 4 条 Required Set 半句**已实现且已有断言**（Rev 1 只在 Input Truth 提到第 1 条） | `git show 6a0385cb8:scripts/tests/test_release_data_migration_check.sh \| sed -n '218,227p'` → `legacy DML without flag FAIL`（2 条：rc=1 + `E_DATA_CONTRACT_LEGACY_FLAG_MISSING`）与 `undefined required step FAIL` / `reports undefined required`（2 条：rc=1 + `E_DATA_CONTRACT_REQUIRED_NOT_DEFINED:missing_step`）；门禁 `E_DATA_CONTRACT_REQUIRED_SET_EMPTY`（L241-243）**无**断言 |
| 同名定义当前被**静默折叠** | `git show 6a0385cb8:scripts/release-data-migration-check.sh \| sed -n '246,247p'` → `valid_changes = [c for c in changes if isinstance(c, dict)]` / `change_names = {c.get("name") for ...}`（set 去重，无重复判定） |
| 其余 6 类边界**已实现**、仅缺测试 | 同一文件：`E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID`（L295/L304）、`E_DATA_CONTRACT_MIGRATION_VERSION_MISSING`（L297）、`E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING`（L310）、`E_DATA_CONTRACT_DEPENDENCY_UNKNOWN`（L357）、`E_DATA_CONTRACT_DEPENDENCY_CYCLE`（L365）、`E_DATA_CONTRACT_VERIFICATION_{MISSING,NOT_STRUCTURED,FIELDS_MISSING,ASSERTION_MISSING}`（L318-326） |
| 每个边界在真实 fixture 下的现行行为（探针） | 在 `tmp/rdm-probe-3307` 建临时 git 仓库逐项跑 `gate.sh`：无 `applied_evidence`→`E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:003_data`；无 `migration_version`→`..._MIGRATION_VERSION_MISSING:003_data`；`single` 缺限制→4 条 `..._EXECUTION_LIMIT_MISSING:004_single:<field>`；未知依赖→`..._DEPENDENCY_UNKNOWN:003_data:missing_step`；互环/自环→`..._DEPENDENCY_CYCLE`；`verification` 为字符串→`..._VERIFICATION_MISSING`；列表元素非 mapping→`..._NOT_STRUCTURED`；缺 `id`/`severity`→`..._FIELDS_MISSING`；`assertion` 缺 `type`/`expected`→`..._ASSERTION_MISSING`；**同名两份定义→`RESULT: PASS`（缺口）** |
| 门禁静态发现面只有 `backend/database/migrations/*.up.sql` | 同文件 `git diff --name-only ... -- "backend/database/migrations/*.up.sql"`（唯一扫描入口）；Go/Shell 文件改动不计入 `DML_FILES`（探针：只提交含 `UPDATE … SET` / `DELETE FROM …` 文本的 Go/Shell 文件 → `DML_FILES=0`、`RESULT: PASS`） |
| 粗糙的 Go/Shell DML 文本识别会产生大面积误报 | `grep -rlE "\b(UPDATE [a-z_]+ SET\|INSERT INTO \|DELETE FROM )" --include='*.go' backend/ \| wc -l` → 57；`--include='*.sh' scripts/` → 8 |
| 设计文档已把「同名重复定义 / 依赖循环 / 结构化 verification 等」列为测试缺口 | `git show 6a0385cb8:docs/ops/release-data-migration.md \| sed -n '412,422p'`（§9.4「测试缺口」条） |
| Issue 正文依赖声明格式（D12） | `bash ~/.config/opencode/scripts/work_deps.sh --lint-decl tmp/body-3307.md` → exit 0（Rev 2 复核：正文已是 `## Depends on` + `- #3304`；Rev 1 记录的散文行已被 accept 前修正）；`work_deps.sh 3307` → `HOLD 3304 todo blocked-dependency` |

## 1. 变更设计

### 1.1 门禁新增唯一判定：同名定义重复（`E_DATA_CONTRACT_DUPLICATE_NAME`）

Issue 正文第 4 条要求「同名定义重复 → FAIL」，但 `6a0385cb8` 的门禁**没有**该判定（`change_names` 是 set，L247 静默折叠）。在 `change_names` 之后插入：

```python
        # One name == one immutable definition (design §3 / §4.2): a contract
        # must not register the same step twice, even with identical content.
        for _dup in sorted({n for n in change_names
                            if sum(1 for c in valid_changes if c.get("name") == n) > 1}):
            errors.append(f"E_DATA_CONTRACT_DUPLICATE_NAME:{_dup}")
```

要点：

1. 判定对象是 `data_changes[].name` 的**出现次数**（≥2 即 FAIL），与内容是否相同、`checksum` 是否一致无关（D2）。
2. 追加进既有 `errors` 集合，因此与其余结构性错误同一严重级：默认 `RESULT: FAIL` / exit 1；`--warn-only` 下按既有语义降级为 WARN（D3，不新增严重级）。
3. 不触碰其余 38 个既有错误码（新增后共 39）、不改变 `dml_files`/manifest 判定、不引入 SQL Parser（Issue 非目标）。
4. 探针已验证：同一补丁下「同名两份定义」→ `E_DATA_CONTRACT_DUPLICATE_NAME:003_data` + `RESULT: FAIL`；合法合同与 `single` 合同仍 `RESULT: PASS`（无假阳性）。

### 1.2 测试套件：`scripts/tests/test_release_data_migration_check.sh`

现状：单个线性脚本，232 行，17 条断言，合同/清单为两段硬编码 heredoc。改造：

1. **gate 路径可注入**（红绿实证的前提）：
   ```bash
   CHECK="${RDM_GATE_SCRIPT:-$REPO_ROOT/scripts/release-data-migration-check.sh}"
   [ -r "$CHECK" ] || { echo "ERROR: gate script not readable: $CHECK"; exit 2; }
   ```
2. **fixture 去重**：`write_manifest` / `write_contract` 各写一次 base fixture；变体由 `variant <name>` 用 `python3` + PyYAML（门禁本身的硬依赖）生成到 `$WORK/contract-<name>.yaml`，禁止在 shell 里复制粘贴第三份 YAML。
3. **断言 helper**：`assert_case <case-id> <expected-rc> <expected-token>`（红例）与 `assert_pass_case <case-id>`（绿例），失败时打印 `FAIL: <case-id> ...`，末尾 `RESULT: PASS|FAIL` 并 `exit`。既有 17 条断言逐条保留（同一场景文本），新增用例：

| # | case id | fixture（相对 base 合同的变更） | 期望 rc | 期望 token |
|---|---|---|---|---|
| E1 | `dup-name-identical` | `data_changes` 追加一份与 `003_data` 完全相同的定义 | 1 | `E_DATA_CONTRACT_DUPLICATE_NAME:003_data` |
| E2 | `dup-name-different-checksum` | 同名但 `checksum` / `artifact.sha256` 不同 | 1 | `E_DATA_CONTRACT_DUPLICATE_NAME:003_data` |
| E3 | `dup-name-positive` | 追加 `004_a` / `005_b` 两个不同名定义 | 0 | 输出**不含** `E_DATA_CONTRACT_DUPLICATE_NAME`，且 `RESULT: PASS` |
| E4 | `applied-evidence-missing` | legacy 定义删掉 `applied_evidence` | 1 | `E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:003_data` |
| E5 | `applied-evidence-wrong` | legacy 定义写 `applied_evidence: data_migration_runs` | 1 | `E_DATA_CONTRACT_APPLIED_EVIDENCE_INVALID:003_data` |
| E6 | `migration-version-missing` | legacy 定义删掉 `migration_version` | 1 | `E_DATA_CONTRACT_MIGRATION_VERSION_MISSING:003_data` |
| E7 | `single-limits` | 追加 `004_single`（`mode: single`），`execution` 仅 `consistency_strategy` | 1 | 4 条 `E_DATA_CONTRACT_EXECUTION_LIMIT_MISSING:004_single:{max_expected_rows,max_duration_seconds,lock_timeout_seconds,statement_timeout_seconds}` |
| E8 | `single-positive` | 同 E7 + 四项限制齐全 | 0 | `RESULT: PASS`（无假阳性） |
| E9 | `dep-unknown` | `depends_on: [missing_step]` | 1 | `E_DATA_CONTRACT_DEPENDENCY_UNKNOWN:003_data:missing_step` |
| E10 | `dep-cycle-mutual` | `003_data → 004_single → 003_data` | 1 | `E_DATA_CONTRACT_DEPENDENCY_CYCLE` |
| E11 | `dep-cycle-self` | `depends_on: [003_data]` | 1 | `E_DATA_CONTRACT_DEPENDENCY_CYCLE:003_data` |
| E12 | `verification-scalar` | `verification: "do it"`（非列表） | 1 | `E_DATA_CONTRACT_VERIFICATION_MISSING:003_data` |
| E13 | `verification-item-not-mapping` | `verification: ["just a string"]` | 1 | `E_DATA_CONTRACT_VERIFICATION_NOT_STRUCTURED:003_data` |
| E14 | `verification-fields` | 条目缺 `id`/`severity` | 1 | `E_DATA_CONTRACT_VERIFICATION_FIELDS_MISSING:003_data` |
| E15 | `verification-assertion` | `assertion` 缺 `type` / `expected` | 1 | `E_DATA_CONTRACT_VERIFICATION_ASSERTION_MISSING:003_data` |
| E16 | `go-shell-boundary` | head 只新增 Go/Shell 文件（内含 `UPDATE … SET` / `DELETE FROM …` 文本），无 `*.up.sql` 变化 | 0 | `DML_FILES=0` + `RESULT: PASS` |
| E17 | `required-set-empty` | `required_data_migrations: []`（合同仍声明 `data_changes`），覆盖「Required Set 未定义」的空集分支 | 1 | `E_DATA_CONTRACT_REQUIRED_SET_EMPTY` |

**Issue 8 条范围 → 覆盖来源（traceability，Rev 2 新增）**

| Issue 范围条目 | 覆盖来源 |
|---|---|
| ① DML 已登记但 `legacy_schema_dml` 缺失 → FAIL | 既有断言 `legacy DML without flag FAIL` + `reports legacy flag missing`（保留，不改写） |
| ② `schema_embedded` 缺 `applied_evidence` / `migration_version` → FAIL | E4 / E5 / E6 |
| ③ `single` 缺 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds` → FAIL | E7（4 条 token 断言）+ E8 正例 |
| ④ 同名定义重复 → FAIL | E1 / E2（红）+ E3（绿） |
| ④ Required Set 未定义 → FAIL | 既有断言 `undefined required step FAIL` + `reports undefined required`（`REQUIRED_NOT_DEFINED`）+ **E17**（空集 `REQUIRED_SET_EMPTY`） |
| ⑤ `depends_on` 未知依赖 / 依赖环 → FAIL | E9（未知）/ E10（互环）/ E11（自环） |
| ⑥ `verification` 非结构化（缺 id/severity/assertion）→ FAIL | E12 / E13 / E14 / E15 |
| ⑦ 生产 `--warn-only` 拒绝（「若该入口已实现」） | 入口未实现 → Out of Scope 指向 #3305；§9.4 保留 `[ ]` |
| ⑧ Go/Shell 数据入口的 WARN/FAIL 策略（按门禁能力边界） | E16（`DML_FILES=0` + PASS）+ §1.3 策略 + 文档登记 |

断言增量：既有 17 + 新增 38（E1/E2/E3/E4/E5/E6/E8/E9/E10/E11/E12/E13/E14/E15/E17 各 2 条，E7 共 5 条，E16 共 3 条）= **55**。全套实测 ~2s（`time bash …` → 1.5s），可重复、离线、无 DB。

### 1.3 Go/Shell 数据入口的策略（按门禁能力边界）

**决策：不新增静态识别；边界用测试锁死 + 文档登记。** 理由（可复现）：

1. 设计 §9.1 把保证范围限定为「已知数据变更入口的发现集合 == Registry 登记集合」，明确排除形式化证明；Go/Shell 间接入口是**已知盲区**。
2. 逐字面匹配会大面积误报：本仓 57 个 Go 文件、8 个 shell 文件含 `UPDATE … SET` / `INSERT INTO` / `DELETE FROM` 文本（跑批、审计、迁移工具），几乎每次发版都会触发 WARN，形成告警疲劳；改成 FAIL 则会阻挡与发布数据变更无关的普通发版。
3. 因此策略是：**Go/Shell 改动 = `DML_FILES=0` + `RESULT: PASS`（登记义务保留在 checklist）**，并以 E16 把该边界固化为可执行断言——任何人后续想让门禁「假装覆盖」Go/Shell，都会红在 E16；任何想加检测的人必须先改设计文档与 E16，而不是悄悄加启发式。

### 1.4 文档同步（`docs/ops/release-data-migration.md`）

1. §9.2 规则表追加一行（口径实现注，不改既有口径）：

   ```markdown
   - `data_changes` 内的 `name` 必须唯一：同名定义（含内容完全相同的重复登记）→ `E_DATA_CONTRACT_DUPLICATE_NAME`（#3307）。
   ```

2. §9.4 的「测试缺口」条改为可勾选清单（`[x]` 已被 `scripts/tests/test_release_data_migration_check.sh` 覆盖并由 `bash scripts/verify-3307.sh r1` 复跑；`[ ]` 为明确的后续归属），共 **7 个 `[x]`** + **3 个 `[ ]`**：

   ```markdown
   - **测试缺口**（勾选项由 `scripts/tests/test_release_data_migration_check.sh` 覆盖，`bash scripts/verify-3307.sh r1` 复跑）：
     - [x] 同名重复定义（`E_DATA_CONTRACT_DUPLICATE_NAME`）
     - [x] `schema_embedded` 缺 `applied_evidence`
     - [x] `schema_embedded` 缺 `migration_version`
     - [x] `single` 缺 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds`
     - [x] `depends_on` 未知依赖 / 依赖环（互环 + 自环）
     - [x] `verification` 非结构化（缺 id/severity/assertion）
     - [x] Go/Shell 数据入口的静态边界（非 SQL 改动不计入发现集，PASS）
     - [ ] checksum 与实际工件字节比对 → Phase 1B（#3310）
     - [ ] `schema_embedded` × Required Set 运行时交叉校验 → Phase 1B（#3310）
     - [ ] 生产 `--warn-only` 机器拒绝 → #3305
   ```

### 1.5 证据 runner：`scripts/verify-3307.sh`

- `source scripts/verify-lib.sh`；每个模式先 `verify_lib_provenance 3307`，末尾 `verify_lib_finish 3307`（#3046 自动合同对账）。
- 模式与产物（runner 自己写产物，调用方不重定向）：

| 模式 | 产物 | 内容 |
|---|---|---|
| `r1` | `docs/evidence/3307/R1-suite-green.txt` | 复跑测试套件：`RDM_ASSERTIONS_PASSED=<n>` / `RDM_ASSERTIONS_FAILED=0` / `RDM_SUITE_RESULT=1` |
| `r2` | `docs/evidence/3307/R2-mutation-red.txt` | 变异测试：把门禁复制到 `tmp/verify-3307/` 后逐项删除一个判定（同名重复 / applied_evidence / migration_version / single 限制 / 依赖环 / verification 字段 / verification assertion），用 `RDM_GATE_SCRIPT=<变异体>` 复跑套件，必须 **7/7** 被判红 |
| `r3` | `docs/evidence/3307/R3-go-shell-boundary.txt` | 两个临时 git 仓库场景（仅 Go/Shell 改动 → `DML_FILES` 为 0 且 PASS；再加 DML `*.up.sql` → `DML_FILES` 为 1 且 FAIL）+ 文档 §9.1 保证范围与 §9.4 策略行断言 |
| `r4` | `docs/evidence/3307/R4-doc-sync.txt` | 文档 §9.4 勾选计数（7/3）、§9.2 重复规则、§9.4 引用测试脚本；内置 selftest（副本删一个 `[x]` → 计数 6） |
| `all` | 依次重生成四份产物 | 一次性重跑；生成顺序 `r1 r2 r3 r4 r1 r2 r3`（末轮四份产物均 `RESULT: PASS`） |

- r2 的变异体只在 `tmp/verify-3307/` 生成，**不修改**仓库内门禁；每个变异体做「原文唯一命中」校验（替换次数必须为 1，否则该变异体判 `EDITED=0`）。
- r2 产物只输出归一化 token（不把套件的 `FAIL:` 原始行写进产物），避免「自检输出含 FAIL」被误读为证据失败；套件原始输出落 `tmp/verify-3307/mut-<n>.log`。
- 重命令与锁：本单只用 `bash` / `git` / `python3`（无 `go` / `npm` / `make`），单模式 <20s，因此不取 host 锁，也不产生 `E_LOCAL_FULL_SUITE` 痕迹（产物中不出现全量测试命令）。

### 1.6 开工前置（依赖）

1. `git fetch origin --prune` 后确认：`gh issue view 3304` ∈ `done|ready`，且 `test -f scripts/release-data-migration-check.sh`、`grep -q 'E_DATA_CONTRACT_DEPENDENCY_CYCLE' scripts/release-data-migration-check.sh`、`git ls-files scripts/tests/test_release_data_migration_check.sh docs/ops/release-data-migration.md` 非空。任一不满足 → `bash ~/.config/opencode/scripts/holdon.sh hold 3307 --self-block --deps 3304`，**不**在 `develop` 上重建这些文件（那是 #3304 的交付面）。
2. 合并后的文件是唯一权威：若 §9.4 文案与 `6a0385cb8` 不同，以 `develop` 为准改本计划对应段落（`root_cause: plan_gap` 走 `escalation_router.sh`），**不得**按分支记忆覆盖合并结果。
3. 若合并后的门禁已含 `E_DATA_CONTRACT_DUPLICATE_NAME`（他人已补），跳过 §1.1 的实现、保留 E1/E2/E3 与全部文档/证据步骤，并在 Work Summary 记录「already-present」。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 套件绿证：既有 17 断言 + 新增 38 断言（17 类边界用例）全部通过 | `scripts/tests/test_release_data_migration_check.sh` | `bash scripts/verify-3307.sh r1` | base fixture（legacy `schema_embedded`）+ `single` 正例 + 16 个合同变体 + Go/Shell 边界 | linux / 离线 git 临时仓库 | `RDM_ASSERTIONS_FAILED=0`、`RDM_SUITE_RESULT=1`、末行 `RESULT: PASS` | `docs/evidence/3307/R1-suite-green.txt` |
| R2 红绿实证：7 个变异体（逐一删除一个判定）全部被套件判红 | `scripts/release-data-migration-check.sh`、`scripts/tests/test_release_data_migration_check.sh`、`scripts/verify-3307.sh` | `bash scripts/verify-3307.sh r2` | 门禁副本逐个去掉同名重复 / applied_evidence / migration_version / single 限制 / 依赖环 / verification 字段 / verification assertion 判定 | linux / 离线 git 临时仓库 | `RDM_MUTANTS_EDITED=7`、`RDM_MUTANTS_DETECTED=7`、7 条 `RDM_MUT_*_DETECTED=1`、末行 `RESULT: PASS` | `docs/evidence/3307/R2-mutation-red.txt` |
| R3 Go/Shell 边界：非 SQL 改动不进入发现集（PASS），DML `*.up.sql` 进入且 FAIL；文档 §9.1 保证范围与 §9.4 策略存在 | `scripts/release-data-migration-check.sh`、`docs/ops/release-data-migration.md` | `bash scripts/verify-3307.sh r3` | head 仅 Go/Shell 改动 → 追加 DML `*.up.sql` | linux / 离线 git 临时仓库 | `RDM_BOUNDARY_GO_SHELL_DML_FILES=0`、`RDM_BOUNDARY_GO_SHELL_PASS=1`、`RDM_BOUNDARY_SQL_DML_FILES=1`、`RDM_BOUNDARY_SQL_FAIL=1`、`RDM_DOC_GUARANTEE_SCOPE=1`、`RDM_DOC_GO_SHELL_POLICY=1` | `docs/evidence/3307/R3-go-shell-boundary.txt` |
| R4 文档勾选同步：§9.4 测试缺口 7 项已覆盖 / 3 项明确归属，§9.2 记录重复规则 | `docs/ops/release-data-migration.md` | `bash scripts/verify-3307.sh r4` | 仓库静态文档 + 副本 selftest | linux / 仓库静态 | `RDM_DOC_94_CHECKED=7`、`RDM_DOC_94_DEFERRED=3`、`RDM_DOC_92_DUPLICATE_RULE=1`、`RDM_DOC_94_TEST_REF=1`、`RDM_DOC_94_SELFTEST=1` | `docs/evidence/3307/R4-doc-sync.txt` |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 门禁实现与错误码集合 | `git show 6a0385cb8:scripts/release-data-migration-check.sh` | 38 个 `E_*` 码逐条比对 Issue 8 条范围：①④（Required Set 半句）已实现且已有断言；②③⑤⑥ 已实现、缺测试；④（同名重复）缺失；⑦未实现 → #3305；⑧属门禁能力边界 → E16 + §1.3 |
| 既有测试基线 | `git show 6a0385cb8:scripts/tests/test_release_data_migration_check.sh` | 17 条断言 + 5 个场景；改造后逐条保留 |
| 设计口径（保证范围 / 测试缺口清单） | `docs/ops/release-data-migration.md` §9.1 / §9.2 / §9.4 | §9.4 缺口条是本单的验收对象；§9.2 是新增规则行的落点 |
| 后续归属 | `gh issue view 3305`（`make release` 接入 + 生产拒绝 `--warn-only`）、`#3310`（统一 Applied Evidence / Required Set 运行时） | 两条都 `status:todo` / `status:accepted` 且未实现 → 本单只在 §9.4 与 Out of Scope 写指针，不代做 |
| 依赖状态 | `gh issue view 3304 --json labels` | `status:todo`；设计文件不在 `develop` → §1.6 HOLD 前置 |

**差异核对与损坏输入拒绝**

- Issue 正文第 1 条（DML 已登记但缺 `legacy_schema_dml` → FAIL）**已实现且已被既有断言覆盖**（`legacy DML without flag FAIL` 2 条）→ 本单不重复造用例，只在 §1.2 表格保留其既有断言归属。
- Issue 正文第 7 条（生产 `--warn-only` 拒绝）标注「若该入口已实现」→ 实测未实现（`gh issue view 3305` 为 `status:todo`，`grep -rn 'warn-only' Makefile scripts/` 仅命中门禁脚本自身）→ 不在本单造测试，Out of Scope 指向 #3305，§9.4 保留 `[ ]`。
- 若 `develop` 上 §9.4 已被 #3304 改写措辞：以合并文本为准（D9），计数型 token 只认实际勾选结构；结构不成立（如改成非清单）→ 先按 `plan_gap` 升级，不自造文档结构。
- 若开工时 `single` 合同语义变化（例如 `execution` 新增必填字段）→ E7 四字段断言随之调整，但「缺限制 → FAIL」的判定不放松；差异进 Work Summary。
- 失效输入：门禁/测试/文档任一缺失（#3304 未合）→ HOLD 3307，禁止新建同名文件「顶替」。

**工具预检（light 边界）**

- 本轮只读命令：`gh`、`git show|log|ls-tree|diff|grep`、`grep`、`sed`、`ls`、`python3`（含在 `tmp/rdm-probe-3307` 的临时 git 仓库行为探针）。
- 未运行：`go build/test`、`npm`、`make`、`pre-ready-check.sh`、worktree 创建、任何 DB 连接。
- accept 前本地执行 `bash ~/.config/opencode/scripts/plan-lint.sh --issue 3307 --require-gate-artifact docs/evidence/3307/plan.md`；实现前先 `bash scripts/contract-tokens.sh --plan docs/evidence/3307/plan.md --checklist` 照抄 token（禁止手打）。

## Decision Lock

| 决策 | 取值 | 责任人 | 锁定条件 | 未锁定处理 |
|---|---|---|---|---|
| D1 「同名重复 → FAIL」在本单落地 | 门禁新增 `E_DATA_CONTRACT_DUPLICATE_NAME` + §9.2 规则行；不重开 #3304 的设计冻结（§9.4 早已把它列为待补缺口） | architect | 本计划 accept | 只写测试不补判定 → E1/E2 必然红，本单无法收口 |
| D2 重复判定的粒度 | 按 `data_changes[].name` 出现次数 ≥2 即 FAIL，**含内容完全相同**的重复；不做「同名同 checksum 允许幂等重放」的例外 | architect | 本计划 accept | 允许同名幂等 → 违反设计 §3「同名不同 checksum 拒绝」的前置（定义唯一性先破坏） |
| D3 新错误码的严重级 | 并入既有 `errors`；默认 `RESULT: FAIL`/exit 1，`--warn-only` 按既有语义降级 WARN | architect | 本计划 accept | 新增独立严重级 → 与 38 个既有码不一致，发布入口（#3305）语义分裂 |
| D4 Go/Shell 入口策略 | **不**做静态识别：`DML_FILES=0` + PASS（登记义务留在 checklist），边界由 E16 锁死 | architect | 本计划 accept | 加启发式 WARN/FAIL → 57 Go + 8 shell 文件误报（告警疲劳 / 误挡发版），且违背 §9.1 的保证范围表述 |
| D5 明确转出的缺口 | checksum 与工件字节比对、`schema_embedded` × Required Set 运行时交叉校验 → #3310；生产 `--warn-only` 拒绝 → #3305 | architect | 本计划 accept | 在本单硬塞运行时校验 → 越过 Phase 1A 边界（设计 §10） |
| D6 fixture 生成方式 | `python3` + PyYAML（门禁本身的硬依赖）生成合同变体；不新增依赖、不用 `sed` 拼 YAML | architect | 本计划 accept | 用 `sed` 改 YAML → 缩进/字段位置敏感，用例脆弱 |
| D7 红绿实证形态 | 变异测试：7 个变异体各删除一个判定，套件必须判红；变异体只落 `tmp/verify-3307/` | architect | 本计划 accept | 只跑绿证 → 断言可能是自证的（#3046 教训） |
| D8 无运行时/无网络/无 DB | 门禁保持静态；测试套件用临时 git 仓库与本地文件 | architect | 本计划 accept | 引入 DB/网络 → 越出 Phase 1A（Issue 非目标） |
| D9 文档改动范围 | 只加 §9.2 一行规则 + 重写 §9.4 缺口条为勾选清单；不改 §0–§8/§10–§15 口径 | architect | 本计划 accept | 顺手改设计口径 → 越权修改 #3304 冻结内容 |
| D10 子任务边界 | 本单无 Go/前端改动；不跑全量 gate、不引 `Batch Gate Reference`；P20 期望「无全量痕迹」 | architect | 本计划 accept | 跑全量 → 违反 #2651 吞吐规则且 P20 判红 |
| D11 语义权威 | `target_semantics`：矩阵以设计 §9.1/§9.2/§9.4 的目标口径为准，「当前实现」只用于描述缺口 | architect | 本计划 accept | 混用历史基线 → `E_SEMANTICS_AUTHORITY` |
| D12 Issue 正文依赖格式归一 | `Depends on: #3304` 散文行改为 `## Depends on` + `- #3304`（仅格式，语义不变） | architect | 已完成（正文已是 `## Depends on` + `- #3304`；`work_deps.sh --lint-decl tmp/body-3307.md` exit 0） | 保留散文行 → `work_deps.sh --lint-decl` 报 `E_DEPENDENCY_PARSE` |
| D13 E17（空集 Required Set）的验证形态 | 属**既有判定**的覆盖用例（红=空集 → rc 1 + `REQUIRED_SET_EMPTY`，绿=base 合同 PASS），不纳入 R2 变异集；R2 仍为 7 个变异体（本单新增判定 + Issue 明列的 6 类既有判定） | architect | 本计划 accept | 把 E17 塞进变异集 → R2 的 `RDM_MUTANTS_*` token 与合同漂移，收益仅为重复证明既有代码存在 |

## Out of Scope

- `make release` / CI 接入静态门禁、生产 `--warn-only` 机器拒绝 → #3305。
- main 历史基线 `1.0.130` 清单与 baseline allowlist → #3306。
- checksum 与实际工件字节比对、`schema_embedded` × Required Set 运行时交叉校验、`definitions/runs` 账本 → #3308 / #3309 / #3310（Phase 1B）。
- 两个试点（`site_type_enum_3256`、新建 `single` 迁移端到端）→ #3311 / #3312。
- Go/Shell 数据入口的静态 DML 识别与启发式告警（D4 明确不做）。
- 门禁其余未列边界的测试（`compatibility` 组件校验、`recalc` 字段全量、`E_DATA_CONTRACT_*` 其余码）→ 后续按 §9.4 新增条目另立。
- 完整 SQL Parser（Issue 非目标）。
- `docs/ops/release-checklist.md` 的发布流程调整（属 #3305）。
- 全量 `go test ./...`（本单无 Go 改动，D10）。
- 预生产/生产部署与运行验证（部署侧动作，不在本单证据内）。

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions（可执行断言 + 负例） | provenance |
|---|---|---|---|---|---|
| G0-R1 | `tmp/rdm-probe` 等价的临时 git 仓库：base 含 `001_base.up.sql`，head 含 `002_schema.up.sql` + DML `003_data.up.sql`；base fixture 清单/合同 + 16 个合同变体 | 测试套件直接调用门禁 `scripts/release-data-migration-check.sh`（`--repo/--base/--head/--manifest/--contract`），`bash scripts/verify-3307.sh r1` | `docs/evidence/3307/R1-suite-green.txt`（文本） | `RDM_ASSERTIONS_FAILED=0`、`RDM_SUITE_RESULT=1`、`RDM_ASSERTIONS_PASSED=<n>`；E1–E17 逐条断言 rc 与错误码；负例：删掉门禁的同名重复判定 → E1/E2 打印 `FAIL:`、`RDM_ASSERTIONS_FAILED` ≠ 0（由 G0-R2 的变异体实证） | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| G0-R2 | 门禁副本 7 个变异体（每个只删一个判定分支） | `RDM_GATE_SCRIPT=tmp/verify-3307/gate-mut-<n>.sh bash scripts/tests/test_release_data_migration_check.sh`（由 `scripts/verify-3307.sh r2` 驱动） | `docs/evidence/3307/R2-mutation-red.txt` | `RDM_MUTANTS_EDITED=7`、`RDM_MUTANTS_DETECTED=7`、7 条 `RDM_MUT_*_DETECTED=1`；负例：套件缺 `dup-name-identical` 用例 → `RDM_MUT_DUPNAME_DETECTED` 变 0 | 同上 |
| G0-R3 | 临时 git 仓库 A（head 仅 Go/Shell 改动，含 `UPDATE … SET` / `DELETE FROM …` 文本）与仓库 B（A + DML `*.up.sql`） | `bash scripts/verify-3307.sh r3` | `docs/evidence/3307/R3-go-shell-boundary.txt` | `RDM_BOUNDARY_GO_SHELL_DML_FILES=0`、`RDM_BOUNDARY_GO_SHELL_PASS=1`、`RDM_BOUNDARY_SQL_DML_FILES=1`、`RDM_BOUNDARY_SQL_FAIL=1`、`RDM_DOC_GUARANTEE_SCOPE=1`、`RDM_DOC_GO_SHELL_POLICY=1`；负例：仓库 A 再加 DML SQL → `RDM_BOUNDARY_GO_SHELL_DML_FILES` 变 1 | 同上 |
| G0-R4 | `docs/ops/release-data-migration.md` §9.2/§9.4 + 副本（删一个 `[x]`） | `bash scripts/verify-3307.sh r4` | `docs/evidence/3307/R4-doc-sync.txt` | `RDM_DOC_94_CHECKED=7`、`RDM_DOC_94_DEFERRED=3`、`RDM_DOC_92_DUPLICATE_RULE=1`、`RDM_DOC_94_TEST_REF=1`、`RDM_DOC_94_SELFTEST=1`；负例：副本删一个 `[x]` → 计数 6（selftest 断言 6 期望成立） | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3307.sh r1` | `docs/evidence/3307/R1-suite-green.txt` | exit 0；首行 provenance；`RDM_ASSERTIONS_FAILED=0`、`RDM_SUITE_RESULT=1`、`RDM_ASSERTIONS_PASSED=<n>`；末行 `RESULT: PASS` | 上述 token 取所列值（`<n>` 为本轮实际断言数，≥55） | 删除门禁的同名重复判定后 E1/E2 打印 `FAIL:` 且 `RDM_ASSERTIONS_FAILED` 非 0（变异体实证见 R2） | dev |
| R2 | `bash scripts/verify-3307.sh r2` | `docs/evidence/3307/R2-mutation-red.txt` | exit 0；首行 provenance；`RDM_MUTANTS_EDITED=7`、`RDM_MUTANTS_DETECTED=7`、`RDM_MUT_DUPNAME_DETECTED=1`、`RDM_MUT_APPLIED_DETECTED=1`、`RDM_MUT_MIGVER_DETECTED=1`、`RDM_MUT_LIMITS_DETECTED=1`、`RDM_MUT_CYCLE_DETECTED=1`、`RDM_MUT_VERIF_FIELDS_DETECTED=1`、`RDM_MUT_VERIF_ASSERT_DETECTED=1`；末行 `RESULT: PASS` | 上述 token 取所列值 | 从套件删掉 `dup-name-identical` 用例 → `RDM_MUT_DUPNAME_DETECTED` 变 0、`RDM_MUTANTS_DETECTED` < 7 | dev |
| R3 | `bash scripts/verify-3307.sh r3` | `docs/evidence/3307/R3-go-shell-boundary.txt` | exit 0；首行 provenance；`RDM_BOUNDARY_GO_SHELL_DML_FILES=0`、`RDM_BOUNDARY_GO_SHELL_PASS=1`、`RDM_BOUNDARY_SQL_DML_FILES=1`、`RDM_BOUNDARY_SQL_FAIL=1`、`RDM_DOC_GUARANTEE_SCOPE=1`、`RDM_DOC_GO_SHELL_POLICY=1`；末行 `RESULT: PASS` | 上述 token 取所列值 | 仓库 A 追加一个 DML `*.up.sql` → `RDM_BOUNDARY_GO_SHELL_DML_FILES` 变 1（边界断言能分辨 SQL 与非 SQL） | dev |
| R4 | `bash scripts/verify-3307.sh r4` | `docs/evidence/3307/R4-doc-sync.txt` | exit 0；首行 provenance；`RDM_DOC_94_CHECKED=7`、`RDM_DOC_94_DEFERRED=3`、`RDM_DOC_92_DUPLICATE_RULE=1`、`RDM_DOC_94_TEST_REF=1`、`RDM_DOC_94_SELFTEST=1`；末行 `RESULT: PASS` | 上述 token 取所列值 | 副本删一个 `[x]` 项 → 计数 6（selftest 记录的实测值），说明计数断言非恒真 | dev |

> 注：合同 token 以 `bash scripts/contract-tokens.sh --plan docs/evidence/3307/plan.md --checklist` 的输出为唯一源；runner 不得手打 token。
> 生成顺序：`bash scripts/verify-3307.sh all`（内部 `r1 r2 r3 r4 r1 r2 r3`），保证四份产物末行均为 `RESULT: PASS`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3307/R1-suite-green.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3307/R2-mutation-red.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3307/R3-go-shell-boundary.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3307/R4-doc-sync.txt` | `# build=1.0.<fix短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 被翻转的既有断言（语义变更说明）

**无既有断言需要翻转**，但有 1 项语义收紧需要显式记录：

- 新增 `E_DATA_CONTRACT_DUPLICATE_NAME` 会把「同名两份定义」的合同从 `RESULT: PASS` 翻为 `FAIL`。已核对仓库现状：`git grep -c 'DUPLICATE_NAME' origin/develop` → 0 命中；既有 17 条断言中无任何断言依赖「同名重复被放行」（`git show 6a0385cb8:scripts/tests/test_release_data_migration_check.sh | grep -c duplicate` → 0）。因此不存在与新语义冲突的历史断言。
- 其余 6 类边界的判定未改，只新增测试；`--strict-schema`、`--warn-only`、schema-only WARN 三处既有语义保持不变（既有断言逐条保留）。

## Dependencies

- #3304

前置现状（Rev 2 复核 2026-12-11）：`gh issue view 3304 --json labels` → `status:todo`；`git ls-tree -r --name-only origin/develop -- scripts/release-data-migration-check.sh scripts/tests/test_release_data_migration_check.sh docs/ops/release-data-migration.md` → 0 行。前置未满足 → `/work` 必须 HOLD，不得在 `develop` 顶替重建（§1.6）。

## Revision Log

- **Rev 2（2026-12-11，architect 复核）**：① 事实修正 `39 → 38` 个既有 `E_*` 码（实测 `sort -u \| wc -l` = 38）；② 新增 E17 `required-set-empty`（Issue 第 4 条 Required Set 空集分支），断言总数 53 → 55；③ 新增「Issue 8 条范围 → 覆盖来源」traceability 表（Rev 1 只对第 1 条在 Input Truth 留痕，Required Set 半句无落点）；④ 矩阵/合同/G0/Workload 的计数同步。其余实现面（`E_DATA_CONTRACT_DUPLICATE_NAME` 判定、E1–E16、R2 7 变异体、文档 §9.2/§9.4、runner 四模式）与 Rev 1 一致。

## Core Update

无（`docs/ops/release-data-migration.md` 不在 `AGENTS.md` §Core Documents 清单；本单只在 §9.2 追加一行实现规则、把 §9.4 缺口条改为勾选清单，不改既有设计口径）。

### Files（变更文件清单）

| 类别 | 路径 |
|---|---|
| 门禁（新增同名重复判定） | `scripts/release-data-migration-check.sh` |
| 测试套件（17 类边界用例 + 变异入口） | `scripts/tests/test_release_data_migration_check.sh` |
| 设计文档（§9.2 规则 + §9.4 勾选清单） | `docs/ops/release-data-migration.md` |
| 证据 runner | `scripts/verify-3307.sh` |
| 计划快照 | `docs/evidence/3307/plan.md` |
| 证据 | `docs/evidence/3307/R1-suite-green.txt` |
| 证据 | `docs/evidence/3307/R2-mutation-red.txt` |
| 证据 | `docs/evidence/3307/R3-go-shell-boundary.txt` |
| 证据 | `docs/evidence/3307/R4-doc-sync.txt` |
| 证据元数据 | `docs/evidence/3307/evidence.json` |
| gate 报告 | `docs/evidence/3307/pre-ready-3307.json` |

### Workload

- Size: M
- Basis: 3 个产品文件（门禁 3 行判定、测试套件 232→~430 行 / 17 类用例、设计文档 2 段）+ 1 个 4 模式 runner + 4 份证据；无 Go/前端/DB/网络改动。
- Confidence: high（门禁 38 个错误码与每条边界行为已在临时仓库逐条实测；缺口仅「同名重复」一处，补丁已探针验证正负例；Rev 2 只补 E17 覆盖与事实修正，不改变实现面；测试改造沿用既有套件结构）。

### Gate Scope

- 本单是子任务（`Parent: #3303`）：无 Go/前端改动，不跑全量 gate，也不引用 `### Batch Gate Reference`；验收完全由上述 4 行 shell 证据承担（P20 期望「证据中无全量测试痕迹」）。

*Model: deepseek-v4.1-flash*（Rev 1 由 deepseek/deepseek-flash 起草，Rev 2 复核）*




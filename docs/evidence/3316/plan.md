## Accepted Plan (Rev 2)

Issue: #3316 — [Task] Add test fixture contract for backend tests
Checks-Index: v1

> Rev 2 来源：`## Plan Gap`（comment #2，`root_cause: plan_gap`）。仅按 plan_delta 修正 R4 负例中的裸 .go 后缀 token → `backend/**/*.go`（共 2 处：G0 R4 行与 Evidence Contract R4 行）；其余矩阵行、断言、期望值、Files 均不变。

> **Analyze 上下文（light 节点只读）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo" --files "AGENTS.md,scripts/check-test-fixtures.sh,scripts/verify-3316.sh" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：标签只标注状态，不在 `prompts/checks/index.tsv`，按 **D8** 登记。
> - `WARN:CHECK_CAP dropped=...`：被 cap 丢弃的模块按命令文件「未选中即禁止打开」执行内联最小步骤并登记：`SKIP:CHECK_NOT_SELECTED contract-check §A–D`（内联：本单零 handler/API/模型/迁移改动，只改测试守卫脚本与文档）、`SKIP:CHECK_NOT_SELECTED external-api-check`（内联：零外部 API 调用点）、`SKIP:CHECK_NOT_SELECTED e2e-replay-assertion`（内联：不改数据/报表/执行链路）、`SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：核心文档只动 `AGENTS.md` 新增一节，见 `## Core Update`）。
> - 本轮未运行 `go build` / 全量套件 / `make` / pre-ready，未创建 worktree（light 边界）；运行期证据由 `/work` 生成。

## 现状核对（只读）

| 对象 | 现状 | 位置 |
|---|---|---|
| 现有守卫 | 仅一条判据：`Migrator().(DropTable\|CreateTable)`，排除含 `fixture-guard:allow` 的文件；无 `--root`、无 `gorm.Open`/`sql.Open`/`TRUNCATE` 扫描 | `scripts/check-test-fixtures.sh:1-12` |
| **守卫当前状态（红）** | 直接运行即 exit 1，命中 `handlers/pc_idle_2456_test.go`（`ensurePCSessionsTable` 里 `CreateTable(&models.PCSession{})` 作模板兜底） | `backend/handlers/pc_idle_2456_test.go:39` |
| 自建连接存量 | 4 个文件各有 1 处 `gorm.Open`/`sql.Open`，均无 allow 标记 | `handlers/error_copy_2771_test.go`、`handlers/instrument_import_test.go`、`handlers/instrument_update_test.go`、`handlers/user_staff_direct_2904_test.go` |
| `TRUNCATE` 存量 | 2 个文件各 1 处 | `handlers/iam_orphan_ledger_2773_test.go`、`handlers/promo_override_1863_test.go` |
| 局部 DDL 存量 | 1 个文件（Issue 正文未列，本轮审计发现） | `handlers/pc_idle_2456_test.go:39` |
| allow 标记现状 | `grep -rln fixture-guard:allow backend/handlers/*_test.go` → 0 个文件（标记机制存在但未被使用） | 同上 |
| 统一入口 API | `GetTestDB(t)` / `SetupTestDB(t)` / `ResetTestDB(t)` / `NewTenantIDs(seed)`；`testutil.SetDB(t, db)` | `backend/handlers/testfixtures/db.go:107,140,203`、`backend/testutil/seed.go:78` |
| 守卫调用点 | **无**：`grep -rn check-test-fixtures` 在 `Makefile*`、`scripts/`、`docs/`（除 evidence）零命中 | 全仓 |
| 相关文档 | `AGENTS.md` 无「测试夹具契约」章节；#2264/#2271 的结论散落在 `docs/ops/test-fixture-audit-2264.md` | `AGENTS.md`、`docs/ops/test-fixture-audit-2264.md:41-60` |
| 既有断言面 | `scripts/tests/` 无 fixture 守卫用例（`ls scripts/tests | grep -i fixture` 空）→ 无既有断言需翻转 | `scripts/tests/` |

## 变更设计（实现前锁定）

### D1 守卫扩为三条判据（同一脚本）

| 判据 | 正则 | 规则名 |
|---|---|---|
| 局部 DDL（#2271 保留） | `Migrator()\.(DropTable\|CreateTable)` | `ddl` |
| 自建连接（新增） | `(gorm\|sql)\.Open\(` | `conn` |
| 局部清表（新增） | `TRUNCATE[[:space:]]+(TABLE[[:space:]]+)?["`a-zA-Z_]`（大小写不敏感） | `truncate` |

- 三条判据共用既有豁免：文件内含 `fixture-guard:allow` 子串即整体放行（README 建议写成 `allow-conn` / `allow-ddl` / `allow-truncate` 以便审阅）。
- 输出改为机械可判定：`SCANNED=` / `GRANDFATHER=` / `CONN=` / `DDL=` / `TRUNCATE=` / `VIOLATIONS=` + 每行 `VIOLATION:<rule>:<file>`，末行 `RESULT: PASS|FAIL`；exit 0 通过、1 违规、2 参数/环境错误。
- 不改 #2271 判据的语义与匹配范围，只把「硬编码 cd backend」参数化。

### D2 `--root` 参数（红绿可测的前提）

`bash scripts/check-test-fixtures.sh [--root <dir>] [--list]`，默认 `--root` = 仓库 `backend/`。`--root` 指向任意目录时按同一判据扫描该目录下 `handlers/*_test.go`，使「植入违规 → 红 / 改合规 → 绿」可以在 `tmp/` 夹具树上完成，**不污染真实测试目录**。`--list` 打印 grandfather 清单与扫描根。

### D3 grandfather 清单 = 7 条（Issue 的 6 条 + 审计发现的 1 条）

脚本内以数组给出并带 `# grandfather: 契约生效前存量（#3316），禁止新增条目` 注释：

- `conn`：`handlers/error_copy_2771_test.go`、`handlers/instrument_import_test.go`、`handlers/instrument_update_test.go`、`handlers/user_staff_direct_2904_test.go`
- `truncate`：`handlers/iam_orphan_ledger_2773_test.go`、`handlers/promo_override_1863_test.go`
- `ddl`：`handlers/pc_idle_2456_test.go`（**Issue 未列**；守卫在本单实现前就因它 exit 1，不纳入则「守卫对真实树放行」无法验收）

### D4 不新增自动调用点（死代码预警，见 D7）

本单只提供守卫脚本 + 文档契约；接入 gate / pre-ready 属跨仓（`~/.config/opencode/scripts/pre-ready-check.sh`）或 Makefile target，另立单。

### D5 AGENTS.md 新增契约段

`## 🧪 测试夹具契约（新增/修改测试，强制）`，内容 = Issue 的 4 条契约（统一句柄 / 禁止局部 DDL / 命名与清理 / 自包含）+ grandfather 7 条清单 + 守卫运行方式（含 `--root`）+ 已知限制（无自动调用点）+ 来源标注（#3316 / #2264 / #2271）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `AGENTS.md` | 无测试夹具契约章节；`## ✅ 强制验证清单` 只覆盖构建/冒烟，未约束测试库访问方式 | 在 `### 验证原则` 之后新增 `## 🧪 测试夹具契约（新增/修改测试，强制）`：4 条契约（`testfixtures.GetTestDB/SetupTestDB/ResetTestDB` 或 `testutil.SetDB`；`gorm.Open`/`sql.Open` 与 `DropTable`/`CreateTable`/`TRUNCATE` 禁令 + `fixture-guard:allow-*` 豁免；`seed*/setup*` 命名与 `t.Cleanup`；#2264 自包含）+ grandfather 7 条 + `bash scripts/check-test-fixtures.sh` 运行方式与 `--root` + 已知限制 | Issue「落地」第 1 条；`AGENTS.md` 属本仓 `## Core Documents`，契约必须成文才能约束后续新增夹具 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 守卫判断力（红绿）：自建连接 / 局部 DDL / 局部清表各 1 例被拦，`fixture-guard:allow` 文件与合规文件放行；同一夹具树改写为合规后转绿 | `scripts/check-test-fixtures.sh`、`scripts/verify-3316.sh` | `bash scripts/verify-3316.sh r1` | 修后工作树；`tmp/` 夹具树（5 个测试文件） | Linux shell（bash 守卫） | 红态 exit 1 且 `VIOLATIONS` 为 3（`CONN`/`DDL`/`TRUNCATE` 各 1）；allow 标记文件不计入；绿态 exit 0 且 `VIOLATIONS` 为 0 | `bash scripts/verify-3316.sh r1 > docs/evidence/3316/R1-guard-red-green.txt` |
| R2 真实树放行：7 条 grandfather 生效，当前 `backend/handlers` 零违规；Issue 列的 6 个文件全部在清单内，审计发现的 1 个也在清单内并带注释 | `scripts/check-test-fixtures.sh` | `bash scripts/verify-3316.sh r2` | 修后工作树（真实 `backend/`） | Linux shell | exit 0；`VIOLATIONS` 为 0；`GRANDFATHER` 为 7；6 个 Issue 文件 + 1 个发现文件均在清单；清单注释含 `grandfather: 契约生效前存量` | `bash scripts/verify-3316.sh r2 > docs/evidence/3316/R2-allowlist.txt` |
| R3 文档契约段：4 条契约、grandfather 说明、运行命令、allow 标记、扫描范围全部成文 | `AGENTS.md`、`scripts/verify-3316.sh` | `bash scripts/verify-3316.sh r3` | 修后工作树 | 文档 | 4 条契约特征串各命中 1；运行命令与 `--root` 在文档内；`fixture-guard:allow` 说明在文档内；grandfather 段含「禁止新增」 | `bash scripts/verify-3316.sh r3 > docs/evidence/3316/R3-agents-contract.txt` |
| R4 零 Go 行为变更：本单 diff 不含任何 `backend/**.go`，且 handlers 全包编译冒烟通过（`-run '^$'`） | `scripts/verify-3316.sh` | `bash scripts/verify-3316.sh r4` | 修后工作树；基线 = `docs/evidence/3316/claim-base.json` 的 `base_sha` | Linux + Go 工具链 | 变更的 Go 文件数 0；编译冒烟 exit 0 | `bash scripts/verify-3316.sh r4 > docs/evidence/3316/R4-no-go-change.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | 夹具树 `<WORK>/guard/backend/handlers/`：`planted_conn_test.go`（`gorm.Open(postgres.Open(dsn), &gorm.Config{})`）、`planted_ddl_test.go`（`db.Migrator().DropTable(&models.User{})`）、`planted_truncate_test.go`（`db.Exec("TRUNCATE TABLE users")`）、`allowed_conn_test.go`（同 `gorm.Open` + `// fixture-guard:allow-conn`）、`clean_test.go`（`testfixtures.SetupTestDB(t)`）；第二阶段把 3 个 planted 文件改写为合规写法 | `bash scripts/check-test-fixtures.sh --root <夹具树>` 红态与绿态各一次 | `docs/evidence/3316/R1-guard-red-green.txt` | 见 Assertions R1 | 守卫漏掉任一规则（如只保留 ddl）→ 红态 `VIOLATIONS` 变 `2` 且对应规则计数为 0；allow 标记失效 → `R1_ALLOWED_EXEMPT` 变 `0`；改写为合规后仍报错 → 绿态退出码非 `0` |
| R2 | 修后 fix commit 的真实 `backend/handlers/*_test.go`（含 4 conn + 2 truncate + 1 ddl 存量） | `bash scripts/check-test-fixtures.sh`（默认 `--root backend`） | `docs/evidence/3316/R2-allowlist.txt` | 见 Assertions R2 | 把任一非 grandfather 文件写坏（如新增 `gorm.Open`）→ 真实树退出码变 `1`；从清单删掉 `pc_idle_2456_test.go` → 退出码变 `1`；清单缺注释 → `R2_ALLOWLIST_COMMENT` 变 `0` |
| R3 | 修后 fix commit 的 `AGENTS.md` | `grep -F` 特征串（文档结构断言；适用范围见 D5 与 Input Truth 的静态行说明） | `docs/evidence/3316/R3-agents-contract.txt` | 见 Assertions R3 | 少写任一条契约 → 对应计数变 `3`；未写运行命令 → `R3_DOC_RUN_CMD` 变 `0`；未写 allow 标记 → `R3_DOC_ALLOW_MARKER` 变 `0`；grandfather 段缺「禁止新增」→ `R3_DOC_NO_NEW_GRANDFATHER` 变 `0` |
| R4 | 修后 fix commit；基线 `claim-base.json.base_sha`（缺省回落 `git merge-base HEAD origin/develop`） | `git diff --name-only <base>..HEAD -- 'backend'` + handlers 全包编译冒烟（`-run '^$'`） | `docs/evidence/3316/R4-no-go-change.txt` | 见 Assertions R4 | 误改任一 `backend/**/*.go`（哪怕只加注释）→ `R4_GO_FILES_CHANGED` 非 `0`；改动破坏编译 → `R4_COMPILE_EXIT` 非 `0` |

### Assertions

- **R1**：`R1_RED_EXIT=1`、`R1_RED_VIOLATIONS=3`、`R1_RED_CONN=1`、`R1_RED_DDL=1`、`R1_RED_TRUNCATE=1`、`R1_ALLOWED_EXEMPT=1`、`R1_CLEAN_HITS=0`、`R1_GREEN_EXIT=0`、`R1_GREEN_VIOLATIONS=0`。
  - 判定对象是**脚本的可执行行为**（夹具树上的退出码与计数），不是正则文本；allow 标记用「同一违规写法 + 标记」与「无标记」两文件对照证明豁免来自标记本身。
- **R2**：`R2_REAL_EXIT=0`、`R2_REAL_VIOLATIONS=0`、`R2_GRANDFATHER=7`、`R2_ISSUE6_PRESENT=1`、`R2_DISCOVERED_PRESENT=1`、`R2_ALLOWLIST_COMMENT=1`、`R2_SCANNED_MIN_OK=1`（扫描文件数 ≥ 300，证明不是空扫）。
- **R3**：`R3_DOC_RULES=4`、`R3_DOC_RUN_CMD=1`、`R3_DOC_ALLOW_MARKER=1`、`R3_DOC_GRANDFATHER_TABLE=1`、`R3_DOC_NO_NEW_GRANDFATHER=1`、`R3_DOC_SCOPE=1`（写明扫描范围 `backend/handlers/*_test.go`）。
- **R4**：`R4_GO_FILES_CHANGED=0`、`R4_COMPILE_EXIT=0`。
- **provenance**：4 份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`；对账由 `scripts/verify-lib.sh` 的 `verify_lib_finish` 完成，token 唯一源是本计划 `## Evidence Contract`。
- **全局负例**：产物内不得出现 `RESULT: FAIL`、`MISS:`、`VALUE_MISMATCH:`、`BAD_ARTIFACT:`、`EMIT_INVALID:`。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3316/R1-guard-red-green.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3316/R2-allowlist.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3316/R3-agents-contract.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3316/R4-no-go-change.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3316.sh r1 > docs/evidence/3316/R1-guard-red-green.txt` | `docs/evidence/3316/R1-guard-red-green.txt` | exit 0；首行 provenance；夹具树红态/绿态的退出码与三类违规计数、allow 标记豁免、合规文件零命中；末行 `RESULT: PASS` | `R1_RED_EXIT=1`、`R1_RED_VIOLATIONS=3`、`R1_RED_CONN=1`、`R1_RED_DDL=1`、`R1_RED_TRUNCATE=1`、`R1_ALLOWED_EXEMPT=1`、`R1_CLEAN_HITS=0`、`R1_GREEN_EXIT=0`、`R1_GREEN_VIOLATIONS=0` | 守卫漏掉 conn 规则 → `R1_RED_CONN` 变 `0` 且 `R1_RED_VIOLATIONS` 变 `2`；allow 标记失效 → `R1_ALLOWED_EXEMPT` 变 `0`；改写合规后仍报错 → `R1_GREEN_EXIT` 非 `0` | dev |
| R2 | `bash scripts/verify-3316.sh r2 > docs/evidence/3316/R2-allowlist.txt` | `docs/evidence/3316/R2-allowlist.txt` | exit 0；首行 provenance；真实树退出码/违规数/扫描文件数、grandfather 总数与 6+1 条目命中、清单注释；末行 `RESULT: PASS` | `R2_REAL_EXIT=0`、`R2_REAL_VIOLATIONS=0`、`R2_GRANDFATHER=7`、`R2_ISSUE6_PRESENT=1`、`R2_DISCOVERED_PRESENT=1`、`R2_ALLOWLIST_COMMENT=1`、`R2_SCANNED_MIN_OK=1` | 新增一个未豁免的违规文件 → `R2_REAL_EXIT` 变 `1`；清单漏掉 ddl 存量 → `R2_GRANDFATHER` 变 `6` 且 `R2_DISCOVERED_PRESENT` 变 `0`；空扫（根路径错）→ `R2_SCANNED_MIN_OK` 变 `0` | dev |
| R3 | `bash scripts/verify-3316.sh r3 > docs/evidence/3316/R3-agents-contract.txt` | `docs/evidence/3316/R3-agents-contract.txt` | exit 0；首行 provenance；`AGENTS.md` 的 6 个特征断言；末行 `RESULT: PASS` | `R3_DOC_RULES=4`、`R3_DOC_RUN_CMD=1`、`R3_DOC_ALLOW_MARKER=1`、`R3_DOC_GRANDFATHER_TABLE=1`、`R3_DOC_NO_NEW_GRANDFATHER=1`、`R3_DOC_SCOPE=1` | 少写一条契约 → `R3_DOC_RULES` 变 `3`；未写 `--root` → `R3_DOC_RUN_CMD` 变 `0`；未写 allow 标记 → `R3_DOC_ALLOW_MARKER` 变 `0`；grandfather 段缺「禁止新增」→ `R3_DOC_NO_NEW_GRANDFATHER` 变 `0` | dev |
| R4 | `bash scripts/verify-3316.sh r4 > docs/evidence/3316/R4-no-go-change.txt` | `docs/evidence/3316/R4-no-go-change.txt` | exit 0；首行 provenance；基线到 HEAD 的 `backend` 变更文件数 + handlers 全包编译冒烟退出码；末行 `RESULT: PASS` | `R4_GO_FILES_CHANGED=0`、`R4_COMPILE_EXIT=0` | 误改 `backend/**/*.go` → `R4_GO_FILES_CHANGED` 非 `0`；编译失败 → `R4_COMPILE_EXIT` 非 `0` | dev |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 守卫实现 | `scripts/check-test-fixtures.sh:1-12` | 仅 DDL 判据、硬编码 `cd backend`、无 `--root`、`set -euo pipefail` |
| 守卫当前结果 | `bash scripts/check-test-fixtures.sh` | **exit 1**，命中 `handlers/pc_idle_2456_test.go`（Issue 未列出） |
| 存量违规面 | `grep -rln -E "(gorm\|sql)\.Open\("`、`grep -rlniE "TRUNCATE[[:space:]]"`、`grep -rln -E "Migrator\(\)\.(DropTable\|CreateTable)"`（均排除 `fixture-guard:allow`） | conn 4 / truncate 2 / ddl 1（与 Issue 的 6 条 + 1 条新发现一致） |
| allow 标记使用情况 | `grep -rln fixture-guard:allow backend/handlers/*_test.go` | 0 个文件（机制存在、未使用；本单仅文档化） |
| 统一入口 API | `backend/handlers/testfixtures/db.go:107,140,203`、`backend/testutil/seed.go:78` | `GetTestDB` / `SetupTestDB` / `ResetTestDB` / `testutil.SetDB` 均存在 |
| 守卫调用点 | `grep -rn check-test-fixtures --include='*.sh' --include='*.md' --include='Makefile*'` | 零命中（除本单新增的 AGENTS 段与 verify runner） |
| 既有测试面 | `ls scripts/tests/`、`grep -rn "fixture" scripts/tests/` | 无 fixture 守卫用例 → 无需翻转既有断言 |

**差异核对与损坏输入拒绝**

- Issue「验收」写「对 6 个存量文件放行」，但审计发现守卫**本来就红**（`pc_idle_2456_test.go` 的 `CreateTable` 兜底）。本单把清单定为 7 条并在 D3/Decision Lock 说明；不改就永远无法验收「真实树放行」。
- Issue 未要求接入自动调用点：本单保留「无调用方」现状并在文档与 Work Summary 备案（D7），不自行接入 gate。
- `--root` 夹具树路径必须落在 `tmp/` 或 `mktemp -d`，禁止指向仓库外的系统目录；`--root` 不存在或没有 `handlers/` 子目录 → exit 2（fail-closed，不静默当 0 违规）。
- 若后续有人把新文件加入 grandfather，`R2_GRANDFATHER` 会偏离 `7`，守卫与契约都会暴露（不静默放行）。

**工具预检（light 边界）**

- 本轮只用 `gh`、`git log/diff`、`grep`、`sed`、`ls`、`bash scripts/check-test-fixtures.sh`（只读判据脚本）等；未跑 `go build`/全量套件/`make`/pre-ready，未创建 worktree。
- `/work` 重命令（R4 的 handlers 全包编译冒烟）经 `~/.config/opencode/scripts/heavy-run.sh --` 持锁执行。
- 产物对账需两遍：`contract-tokens.sh --verify` 校验全部 4 行，单行首次生成时其余产物未存在 → 首遍会含 `BAD_ARTIFACT:`/`RESULT: FAIL`；按 R1→R4 各生成一次后重跑一遍覆盖，最终 4 份产物都必须以 `RESULT: PASS` 结尾。
- 静态行（R2 清单结构 / R3 文档特征）与运行行（R1 夹具树行为、R4 编译）分工明确：R1/R4 承担可执行行为证据，R2/R3 承担清单与文档结构，不得互相替代。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 守卫三条判据（ddl / conn / truncate）+ 统一 `fixture-guard:allow` 豁免 | Architect | Issue「落地」第 2 条明确要求新增 `gorm.Open`/`sql.Open` 与 `TRUNCATE` 扫描，并保留既有 allowlist 机制 | 若要求拆成三条独立脚本：回 Architect 改 Files 与 R1 |
| **D2** `--root` 参数用于夹具树红绿 | Architect | 不参数化就必须在真实 `backend/handlers` 里植入违规文件才能证明红态，会污染真实树且违反「不改变现有测试」 | 若拒绝新增参数：R1 无法在 `tmp/` 内完成，需 Architect 重新设计证据形态 |
| **D3** grandfather = **7** 条（Issue 6 条 + `pc_idle_2456_test.go`） | Architect | 实测守卫在本单前即因该文件 exit 1（见现状核对）；Issue 的 6 条不完整 | 若 Owner 坚持只放行 6 条：必须先把 `pc_idle_2456_test.go` 迁到 `testfixtures`（属存量清理，Issue 明确排除）→ 需另立单 |
| **D4** 扫描范围 = `backend/handlers/*_test.go`（与 #2271 一致） | Architect | 其他包（`database`/`services`/`testutil`）的存量面未审计，纳入会引入未登记的 grandfather 扩张 | 若要求覆盖全 `backend`：回 Architect 先做存量盘点单 |
| **D5** 契约对「新增/修改」测试生效，grandfather 仅豁免存量 | Architect | Issue「契约（对新增/修改的测试生效）」原文 | 已锁定：新增条目会使 `R2_GRANDFATHER` 偏离 7 |
| **D6** 不接入自动调用点（gate/pre-ready/Makefile） | Architect | 跨仓（pre-ready 在 opencode 仓库）或平台敏感（Makefile 有 `Makefile.local` 约定） | 若要求本单接入：回 Architect 拆单，避免跨仓混改 |
| **D7** 死代码备案：`scripts/check-test-fixtures.sh` 目前无自动调用方 | Architect | 现状如此（#2271 起），本单只扩展判据；文档写明「手动/计划内执行」 | 已登记；若审计认定「无调用方」不可接受 → 需先出接入单，本单排队 |
| **D8** `WARN:CHECK_UNKNOWN_TAG status:todo` | Architect | 标签仅标注状态，不派生检查模块 | 已登记（本行），不静默忽略 |
| **D9** 本单不含任何全量套件行 | Architect | 零 `backend/**.go` 改动（R4 断言），行级证据用夹具树 + 编译冒烟；全量由 harness P5（基线差分）承担 | 若要求本单跑全量：违反 #2651 吞吐规则且本节点存在先红后红的环境红（见 #3315 升级） |

## Out of Scope

- **不做存量清理**：7 个 grandfather 文件一律不改写（Issue 明确 grandfather）；迁移到 `testfixtures` 另立单。
- **不覆盖 `backend/database|services|testutil` 等包的测试**：契约文本通用，机器守卫先覆盖 handlers（D4）。
- **不改任何 Go 代码/测试**：零 `backend/**.go` diff（R4 断言）。
- **不接入自动调用点**（D6/D7）：`pre-ready-check.sh`（opencode 仓库）、`Makefile`、CI 配置零 diff。
- **不改 `testfixtures` 包 API**：`GetTestDB/SetupTestDB/ResetTestDB` 语义不动。
- **不改 `handlers/pc_idle_2456_test.go` 等存量文件的 `fixture-guard` 标记**：本单不触碰测试文件。
- **不新增 npm/Go 依赖**，不改 `docs/ops/test-fixture-audit-2264.md` 历史结论。

## Files（变更文件清单）

- `AGENTS.md`
- `scripts/check-test-fixtures.sh`
- `scripts/verify-3316.sh`
- `docs/evidence/3316/plan.md`
- `docs/evidence/3316/evidence.json`
- `docs/evidence/3316/pre-ready-3316.json`
- `docs/evidence/3316/R1-guard-red-green.txt`
- `docs/evidence/3316/R2-allowlist.txt`
- `docs/evidence/3316/R3-agents-contract.txt`
- `docs/evidence/3316/R4-no-go-change.txt`

### Workload

- Size: M
- Basis: 3 个实现/文档文件（`AGENTS.md` 新增契约节、扩 `scripts/check-test-fixtures.sh`、新增 `scripts/verify-3316.sh`）+ 4 条证据行；零 Go 代码、零迁移、零 API、零跨仓依赖；不确定性来自守卫判据的正则边界（TRUNCATE 误报）与 grandfather 清单完整性（D3 已锁定 7 条）
- Confidence: high

## Dependencies

无

*Model: opencode-go/deepseek-v4.1-flash*



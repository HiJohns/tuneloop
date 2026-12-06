## Work Summary — #3024 worktree post-create hook（Rev 2：`.gitignore` 改非目录型，PC 依赖建链恢复）

### 修改内容

| 文件 | 改动 |
|------|------|
| `.gitignore` | node_modules/ → node_modules；frontend-pc/node_modules/ → frontend-pc/node_modules（只改这两条，各附一行原因注释） |
| `scripts/tests/test_worktree_post_create.sh` | r1 增 CASE8（复制本仓真实 `.gitignore` → 断言两链 + 干净树，`R1_CASES=8`）；r2 增 `GITIGNORE_NONDIR_OK` + `DOC_HAS_IGNORE_RULE_TYPES` + `DOC_HAS_NODE_SCOPE_LIMIT`；r3 允许集合加 `.gitignore` |
| `docs/ops/worktree-deps.md` | 新增「目录型 vs 非目录型 ignore 规则」小节（写法对照表 / 症状 / 判定 / 处置 / 副作用）；「works on every node」处补「适用前提（限制）：只在 ignore 规则为非目录型的仓库上生效」 |

Rev 1 已交付的钩子（`scripts/worktree-post-create.sh`）、清单（`scripts/worktree-deps.txt`）与全局接线**零改动**（S1）。

### 根因与修法

- **根因**：`.gitignore` 的两条 node_modules 规则是**目录型**（末尾带 `/`）。`git check-ignore` 对「尚不存在的路径」按文件判定，目录型规则不匹配；钩子建的是**软链**，目录型规则同样不匹配（且放宽后会脏化工作树）。于是 frontend-pc/node_modules 永远拿到 `WARN:DEPS_NOT_IGNORED` → 不建链（Rev 1 目标只完成一半）。
- **修法**：把两条规则改成**非目录型** → `check-ignore` 命中（rc=0）且软链不脏树 → 钩子对两个包都建链。判据仍是钩子原有的 `check-ignore` 闸（未放宽），只是规则形态变正确。

### 验证层级（Gate Scope: local / Gate-Board #2450）

- 本单（行级）：`bash scripts/tests/test_worktree_post_create.sh r1`（8 个 fixture 案例，经真实 `scripts/worktree-create.sh` 触发仓库内钩子）+ `r2`（静态可移植性/接线/文档/规则形态）+ `r3`（范围守卫）。
- 全量/产品构建：不适用且不在本单（`docs/**` + `.gitignore` + 测试/脚本；无产品代码改动），批次全量归看板 #2450（D6）。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

| 探针 | 结果 |
|------|------|
| (a) 把 `.gitignore` 两条规则改回目录型后重跑 r1 | `CASE8_REAL_RULES=0`、`CASE8_WARN_NOT_IGNORED=1`、`CASE8_LINK_COUNT=0`、`CASE8_PC_LINK=0`、`R1_FAIL=1`、`RESULT: FAIL` |
| (b) 删掉钩子的 `git check-ignore` 闸后重跑 r1 | `CASE7_WARN_NOT_IGNORED=0`、`CASE7_LINK_COUNT=2`、`CASE7_STATUS_EMPTY=0`（脏树）、`RESULT: FAIL` |
| 修后 | CASE1–CASE8 全 PASS；`R1_CASES=8`、`R1_FAIL=0`、`R1_OK=1`、`RESULT: PASS` |

（(c)(d)：去掉软链静默/断链重建 → `CASE1_RERUN_SILENT` / `CASE1_BROKEN_REPAIRED` 归 0；把 `ln` 失败当致命 → `CASE4_CREATE_RC≠0`。）

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | C0 `.gitignore` 两行改非目录型 + 注释 | 完成 |
| 2 | C0 其余规则不动 | 完成（diff 仅两行 + 两行注释） |
| 3 | C1/R1-12 钩子行为不变 | 完成（`scripts/worktree-post-create.sh` 0 diff） |
| 4 | C2 依赖清单不变（1 条） | 完成（0 diff） |
| 5 | C3 CASE8（真实规则 → 两链 + 干净树） | 完成（`CASE8_*` 全 PASS） |
| 6 | C3 `R1_CASES=8` | 完成 |
| 7 | C3 r2 增 3 个 token | 完成 |
| 8 | C3 r3 允许 `.gitignore` | 完成（`SCOPE_VIOLATIONS=0`） |
| 9 | C4 文档「目录型 vs 非目录型」小节 | 完成（`DOC_HAS_IGNORE_RULE_TYPES=1`） |
| 10 | C4 「every node」限定 | 完成（`DOC_HAS_NODE_SCOPE_LIMIT=1`） |
| 11 | C5 证据全部在新 fix commit 后重新生成 | 完成（三份产物首行 `commit=e117e473…`） |
| 12 | §3 S6–S9 翻转、S1–S5 保持 | 完成（S1–S5 由 r1/r2/r3 全绿 + 0 diff 证明） |

### Verification Matrix（计划 4 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 fixture 链路 **8** 案例（1 单层根 / 2 深层根 / 3 含空格根 / 4 ln 失败 / 5 主树缺依赖 / 6 worktree 已有真实目录 / 7 未 gitignore / **8 本仓真实 ignore 规则**） | PASS | `docs/evidence/3024/R1-fixtures.txt` |
| R2 静态可移植性 + 接线 + 文档契约 + **仓库 ignore 规则形态** | PASS | `docs/evidence/3024/R2-static.txt` |
| R3 范围守卫（diff 仅限 5 个实现/配置/文档文件 + 本单证据；无产品代码；无 node_modules 入库；真实工作树无残留） | PASS | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/3024/pre-ready-3024.json` |

### Evidence Contract（计划 4 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/tests/test_worktree_post_create.sh r1 | PASS（35 token + 末行 RESULT: PASS） | `docs/evidence/3024/R1-fixtures.txt` |
| R2 | bash scripts/tests/test_worktree_post_create.sh r2 | PASS（21 token） | `docs/evidence/3024/R2-static.txt` |
| R3 | bash scripts/tests/test_worktree_post_create.sh r3 | PASS（5 token） | `docs/evidence/3024/R3-scope-guard.txt` |
| R4 | pre-ready-check.sh 3024（见 Pre-ready gate 段） | PASS（gate 0 FAIL） | `docs/evidence/3024/pre-ready-3024.json` |

`docs/evidence/3024/evidence.json`：schema v1，4 行全部 pass=true、exit=0，build=1.0.e117e473、commit=e117e473…、dirty=false、plan_sha256=955755ed…（与 `docs/evidence/3024/plan.md` 一致）；三份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（fixture / entry / artifact / 断言 / 负例）

| 行 | fixture | entry | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | 8 个一次性 fixture git repo（含 CASE8 复制本仓真实 `.gitignore`）+ fixture registry | 真实 `scripts/worktree-create.sh`（`--no-fetch --min-free-gb 0 --registry <fixture>`） | `docs/evidence/3024/R1-fixtures.txt` | CASE1–8 全 PASS、`R1_CASES=8`、`R1_FAIL=0`、`CASE8_LINK_COUNT=2` | 目录型规则 → CASE8 两个链接归 0；删 check-ignore 闸 → CASE7 脏树 |
| R2 | 修后 5 个文件 + 全局接线行 | `bash scripts/tests/test_worktree_post_create.sh r2` | `docs/evidence/3024/R2-static.txt` | 21 token（含 `GITIGNORE_NONDIR_OK=1`、`DOC_HAS_IGNORE_RULE_TYPES=1`、`DOC_HAS_NODE_SCOPE_LIMIT=1`） | 回退规则/删文档小节/删限定语 → 对应 token 归 0 |
| R3 | `git diff --name-only origin/develop...HEAD` + 跟踪文件 + 真实树状态 | `bash scripts/tests/test_worktree_post_create.sh r3` | `docs/evidence/3024/R3-scope-guard.txt` | `SCOPE_VIOLATIONS=0`、`SCOPE_PRODUCT_CODE=0`、`SCOPE_TRACKED_NODE_MODULES=0`、`SCOPE_REAL_TREE_CLEAN=1` | 改允许集合/脏树/强制入库 → 对应 token 变红 |
| R4 | 修后 HEAD 干净树 + origin/issue-3024 已 push + evidence.json | `pre-ready-check.sh 3024` | `docs/evidence/3024/pre-ready-3024.json` | summary.result=PASS、summary.fail=0、P4/P6/P12/P13/P14/P17 PASS | 未 push / 缺产物 → P13/P12 判红（首跑实测） |

### 同类路径对称扫描

- 全仓目录型 node_modules 规则：`grep -vE '^\s*#' .gitignore | grep -cE '(^|/)node_modules/$'` = 0（修后）。
- `frontend-mobile/.gitignore` 的 node_modules 本就是非目录型（0 diff）。
- 其他 ignore 规则未动；被跟踪的 node_modules 路径仍为 0（改非目录型不会影响跟踪文件）。

### 死代码 / 调用方检查

- 无新增脚本/导出/环境变量；只改规则形态 + 测试断言 + 文档。
- 钩子与全局 `scripts/worktree-create.sh` 均 0 diff → 契约与调用方不变。

### 测试保真

- r1 每个案例都走真实 `scripts/worktree-create.sh` + 仓库内钩子（不是直接调钩子伪造链路），并断言 fixture 工作树的 `git status` 为空（证明「建链不脏树」）。
- CASE8 直接复制本仓 `.gitignore`（不是合成规则），因此「本仓规则能否建链」是被真实证明的，而不是用 fixture 规则替代。
- 负例 (a)(b) 都在同一入口下判红，说明断言可分辨修前/修坏。

### 计划偏差 / 口径澄清（须审计确认）

| # | 计划文本 | 实测 | 判定 |
|---|---------|------|------|
| 1 | R1 负例 (a) 预期「`CASE8_PC_LINK=0`、`CASE8_LINK_COUNT=1`」 | 实测回退目录型后 **两** 条链接都归 0（`CASE8_LINK_COUNT=0`、`MOBILE_LINK=0`、`PC_LINK=0`）——因为 CASE8 的 fixture 只复制了根 `.gitignore`，没有 `frontend-mobile/.gitignore`（真实仓里 mobile 还有一条非目录型规则） | 判定方向一致（行确实判红），只是失败面更大；若要在 fixture 中精确复现「mobile 仍成功」，需再复制 `frontend-mobile/.gitignore`，属 fixture 保真度增强，不改变验收口径。已如实记录 |

### 人工 / 部署侧（不由 Developer 完成）

- 无。本单只改仓库内文件；既有 worktree 的手工补跑方法已在文档中（`OPENCODE_REPO_ROOT=... OPENCODE_WORKTREE_DIR=... bash scripts/worktree-post-create.sh`），不属部署侧待办。

### plan 快照

- plan_sha256=955755ed6022336a02f601873c953b5dce7433d0ab3576a9a13038b565e9f6d4（`docs/evidence/3024/plan.md`，取自最新一条 Accepted Plan（Rev 2）评论）
- plan-source.sh --issue 3024 --fresh → PLAN_SOURCE: FRESH


### Pre-ready gate（实测）

```
P2   PASS   Work Summary covers all 4 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P4   PASS   all 1 affected command(s) passed
P12  PASS   Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
P13  PASS   fix commit and evidence artifacts are on origin/issue-3024
P14  PASS   artifact provenance matches evidence (4 artifacts)
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P6   PASS   all changed files are declared in the Accepted Plan
P5   N/A    no go.mod/package.json and no --full-gate-cmd: full gate not applicable
RESULT: PASS
```

报告：`docs/evidence/3024/pre-ready-3024.json`（overall=PASS，0 FAIL）。

### Remote

remote: origin/issue-3024; fix=e117e473e pushed=yes; evidence commits pushed=yes

*Model: DeepSeek V4.1 Flash 1017*

## Accepted Plan — #2911 证据包复活：#2375 的 7 份 artifact 首行 provenance（Rev.1）

### 0. 结论与范围

**缺陷链（只读核对，当前 `develop`）**

1. `docs/evidence/2375/` 的 7 份 artifact 首行是 `# build=<b> commit=<c> dirty=false`，字段之间**缺 ` # ` 分隔**。
2. 判定权威 `~/.config/opencode/scripts/evidence-artifacts.sh:186` 的正则为
   `^#\ build=([^\ ]+)\ #\ commit=([0-9a-f]{7,40})\ #\ dirty=(true|false)$` → 7 份全部命中 `invalid provenance header`。
   实测：`evidence-artifacts.sh --issue 2375 --repo .` → `FAIL: 7 problem(s)`（rc=1），这是 **#2852 之前就存在的既有债**，#2911 负责全额复活。
3. 同源第二债：`docs/evidence/2375/R5-update-pending.txt` 里是 `--- PASS: TestUpdateUserPendingRoleErrors_2375`，
   该用例在 #2816 已改名 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`（`backend/handlers/user_role_assign_2375_test.go:244`）。
   即旧产物是「零匹配假绿」留下的历史痕迹，单纯补 ` # ` 分隔符会**复刻假绿**，必须真跑现名用例。
4. 共享生成器 `scripts/verify-2375.sh` 在今天 `develop` 上仍 `echo "# build=$BUILD commit=$COMMIT dirty=$DIRTY"`（缺分隔符），
   `:11` selector 仍指向已删除的旧名 → **复用当前生成器只会再产出 7 份非法头 + 1 份假绿**。

**本单做什么**

- 新增 `scripts/verify-2911.sh`：单次复活执行器（`regen-r1`…`regen-r7` 逐行重生成 + `r1`…`r7` 只读断言）。
  - `regen-r*` 以 `evidence-artifacts.sh` 的同一正则写 provenance 首行，并对每个后端行加**零用例守卫**
    （缺 `=== RUN` 或 `--- PASS: <期望用例>` → 写 `RESULT: FAIL` 并 exit 1，产物留在树上供诊断，不提交）。
  - `r1`…`r7` 只做只读断言（秒级），产物落 `docs/evidence/2911/`。
- 在同一 commit 上重生成 `docs/evidence/2375/R1`–`R6`（真实 PG `127.0.0.1:15433` + `frontend-pc` 构建），
  `R7` 只**前置** provenance 首行、回执正文一字不改（Owner 已签 `RESULT: PASS`，不代签、不重签）。
- 同步 `docs/evidence/2375/evidence.json`：`build`/`commit`/`dirty` 与 7 份首行逐字一致；R5 断言换成现名用例；
  R7 由 `pending/pass:false` 更正为已签回执 `exit 0 / pass:true`。
- 终态：`evidence-artifacts.sh --issue 2375 --repo .` → `PASS: 7 artifacts`；负例（坏头 / 坏 commit）必须 `FAIL`。

**为什么不依赖 #2852（本单不写 `## Dependencies` 条目）**

#2852 的 Accepted Plan Rev.2 确实包含「生成器补 ` # ` 分隔符 + r5 selector 对齐 + 零用例守卫」，但该计划**尚未合并**，
且 #2852 现处 `status:holdon`、其 Holdon 块记录了**反向**依赖 `deps: #2911`（其自身计划写的是无依赖），
若本单再声明依赖 #2852 就形成 `#2911 -> #2852 -> #2911` 死锁。本单因此**自包含**：不改 `scripts/verify-2375.sh`
（该文件归 #2852），以本单自有执行器完成一次性复活；#2911 达 `done` 后 #2852 的 holdon 依赖被满足，
`holdon.sh auto` 会把它恢复为 `wip`，共享生成器仍由 #2852 修，长期口径不丢。

**明确不做**：不改 `backend/**`、`frontend-*/**` 任何源码/断言；不改 `evidence-artifacts.sh`、`plan-lint.sh`、
`pre-ready-check.sh` 等验收工具；不重写 #2375 之外的任何 evidence bundle。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已只读核对） |
|----|----------------------|
| 判定唯一权威 | `~/.config/opencode/scripts/evidence-artifacts.sh`：非 `.json` 产物看首行正则（`:186`），`.json` 看 `.provenance.{build,commit,dirty}`；每份产物必须与 bundle 的 `build/commit/dirty` 一致，`dirty` 必须为 `false`，commit 必须能在仓库解析 |
| 现状基线 | `evidence-artifacts.sh --issue 2375 --repo .` → 7 行 `EA1..EA7: invalid provenance header` + `FAIL: 7 problem(s)`（rc=1） |
| 现有首行 | `docs/evidence/2375/R1..R6` 均为 `# build=1.0.f727fb516 commit=f727fb516b93f8e354dce25ae53249dca20d5c50 dirty=false`（缺两处 ` # `） |
| R7 现状 | 首行 `# R7-role-column 人工回执 — #2375`；正文 `executor: user`、`操作人：user (Owner)`、`2026-11-24`、`preweb 1.0.95 / build c8b44252b`、末行 `RESULT: PASS` |
| R5 假绿证据 | `docs/evidence/2375/R5-update-pending.txt:6` `=== RUN   TestUpdateUserPendingRoleErrors_2375`、`:17` `--- PASS: TestUpdateUserPendingRoleErrors_2375`；该函数名在当前 `backend/**` 0 命中 |
| 存活用例清单（`backend/handlers/user_role_assign_2375_test.go`） | `TestCreateUserRoleErrors_2375`、`TestUpdateUserRole_2375`、`TestUpdateUserRoleForbidden_2375`、`TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`TestUpdateUserRoleIAMPayload_2375` 各 1 处定义 |
| 生成器现状 | `scripts/verify-2375.sh:38`（旧头格式）、`:11`（死 selector），#2852 修复未合入 → 本单不复用 |
| 重跑前置（本机实测） | PG `127.0.0.1:15433` 已在监听；`frontend-pc` 构建历史产物尾部为 `✓ built in 1m` |
| 重命令口径 | 预期用例与 `npm run build` 经 `scripts/heavy-run.sh`（host 锁）；`bash -n`、`grep`、`jq`、`sha256sum`、`test -f` 为秒级轻命令 |
| dirty 判定口径 | `DIRTY` 只排除本次产物目录（`docs/evidence/2375`、`docs/evidence/2911`）与 `tmp/`，**不排除**整棵 `docs/evidence`（避免掩盖跨 Issue 改写） |
| 损坏输入拒绝 | 首行不匹配权威正则、缺 `=== RUN`、缺 `--- PASS: <期望用例>`、`dirty=true`、bundle 与首行 `build/commit` 不一致 → 一律 `RESULT: FAIL` + 非 0 退出，禁止提交 |
| 盲区登记 | R7 是人工回执，无法由程序「跑」出来：本单只前置 provenance 首行，回执正文与版本标注（`c8b44252b`）原样保留，语义在 Decision Lock D2 登记 |
| 其它 bundle | `--issue 2339` / `--issue 2436` 同样红（11 / 8 条），属**别的** Issue 的历史债，本单不动（Out of Scope） |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧口径 | 新口径 | 理由 |
|------|--------|--------|------|
| `docs/evidence/2375/evidence.json` R5 `assert` | 含 `--- PASS: TestUpdateUserPendingRoleErrors_2375` | 含 `--- PASS: TestUpdateUserUnknownStatusKeepsRoleErrors_2375` | #2816 改名，用例语义未变（pending 用户改角色 IAM 失败仍返回 200 并带 `role_errors`）；旧名已不存在，保留旧断言等于固化假绿 |
| `docs/evidence/2375/evidence.json` R7 `exit/pass/actual` | `exit 1`、`pass false`、`actual PENDING` | `exit 0`、`pass true`、`actual 已签 PASS（2026-11-24，preweb 1.0.95）` | 回执正文早已 `RESULT: PASS`，bundle 记录落后于产物 |
| R1/R2/R3/R4/R6 断言 | 保持 | 保持（仅刷新 `actual` 中的执行时间/提交） | 语义无变化，不做无依据的断言改写 |
| 其它 bundle 的 artifact | 保持 | 保持（不被本单触碰） | 只动 `docs/evidence/2375` |

### 3. 实现要点（含验证方式）

**3.1 `scripts/verify-2911.sh`（新，唯一执行器）**

```
用法
  regen-r1 .. regen-r3 / regen-r5 / regen-r6   逐行重生成（后端定向用例 + 正确 provenance 首行 + 零用例守卫）
  regen-r4                          frontend-pc 构建，写 docs/evidence/2375/R4-list-role.txt
  regen-r7                          幂等前置/替换 R7 首行（已有合法首行则替换，不重复叠加）
  regen-all                         依次执行 regen-r1 .. regen-r7
  r1 .. r7                          只读断言，输出 docs/evidence/2911/R*.txt 内容
约定
  BUILD=1.0.<git rev-parse --short HEAD>；COMMIT=$(git rev-parse HEAD)；DIRTY 按 §1 口径计算
  header 行：printf '# build=%s # commit=%s # dirty=%s\n'（字段间 ` # `）
  零用例守卫：RUN=$(grep -c '^=== RUN'); PASS=$(grep -c '^--- PASS: <期望用例>')
              RUN=0 或 PASS=0 → 追加 `TESTS_EXECUTED=0` + `# RESULT: FAIL`，exit 1
```
- `/work` 开跑先 `scripts/plan-source.sh --issue 2911 --fresh`，把 Accepted Plan 同步到 `docs/evidence/2911/plan.md`。
- 验证：R3（真跑证明）、R7（重生成器自身形态由 r1 的负例反证）。

**3.2 重生成顺序（同一 commit `C1`，顺序不可乱）**

> 关键约束（`pre-ready-check.sh` P12/P14）：evidence bundle 的 `commit` 必须等于最新 `^fix(issue-2911)` 提交，
> 且 bundle 内每份产物首行必须与 bundle 的 `build/commit/dirty` 一致。因此 **所有** 产物（2375 的 7 份 + 2911 的 7 份）
> 都必须在同一个 `fix(issue-2911)` 提交 `C1` 上生成；证据提交本身用 `docs(evidence):` 前缀（不匹配 `^fix(issue-2911)`）。

1. 分支 `issue-2911`（基于 `origin/develop`），提交 `C1`：`fix(issue-2911): evidence 复活执行器 + 负例夹具`
   （`scripts/verify-2911.sh` + `docs/evidence/2911/neg/*`）。
2. 在 `C1` 干净树上 `bash scripts/verify-2911.sh regen-all`（真实 PG + `frontend-pc` 构建）→ 2375 的 7 份首行 `commit=C1`。
3. 写 `docs/evidence/2375/evidence.json`（`build=1.0.<C1 短码>`、`commit=C1`、`dirty=false`，行内 `command` 指向真实生产者 `bash scripts/verify-2911.sh regen-r*`）。
4. 依次 `bash scripts/verify-2911.sh r1..r7` → `docs/evidence/2911/R*.txt`（首行同 `C1`）；写 `docs/evidence/2911/evidence.json`（`C1`）。
5. 提交 `C2`：`docs(evidence): issue-2911 复活 2375 bundle + 2911 断言产物`。
6. push 后跑 pre-ready（`--evidence-file docs/evidence/2911/evidence.json`），P12 期望 commit 自动解析为 `C1`；gate 报告
   `docs/evidence/2911/pre-ready-2911.json` 由 `--exempt-path` 豁免 provenance，随 `C3` 提交并推送。
- 验证：R2（单一 commit 一致性）、R6（bundle 自洽）、P12/P14（gate 阶段）。

**3.3 负例夹具（提交入树，供 R7 反复复验）**

- `docs/evidence/2911/neg/R1-invalid-header.txt`：首行 `# build=1.0.deadbee commit=deadbee dirty=false`（缺 ` # `）。
- `docs/evidence/2911/neg/evidence-invalid.json`：bundle 指向上述坏头产物。
- `docs/evidence/2911/neg/evidence-mismatch.json`：bundle `commit` 改成不可解析值，产物为真实 R1。
- 断言：两次 `evidence-artifacts.sh --evidence <neg bundle> --repo .` 均 rc=1，且分别出现 `invalid provenance header` / `artifact commit not resolvable` 或 `provenance mismatch`。
- 验证：R7。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| 7 份 artifact 通过权威判定 | `docs/evidence/2375/evidence.json` | `bash scripts/verify-2911.sh r1` | `C1` 树 | 仓库（bash + jq） | 输出 `PASS: 7 artifacts`，0 条 EA 问题 | R1 |
| 单一 commit 与 dirty 一致性 | `scripts/verify-2911.sh` | `bash scripts/verify-2911.sh r2` | `C1` 树 | 仓库（git + grep） | 7/7 首行 build/commit/dirty 与 bundle 逐字一致，commit 可解析且是 HEAD 祖先 | R2 |
| R5 不再是零匹配假绿 | `docs/evidence/2375/R5-update-pending.txt` | `bash scripts/verify-2911.sh r3` | `C1` 树 | 后端定向用例产物 | 5 份后端产物各含 1 条 `=== RUN` 与 1 条 `--- PASS: <现名用例>`；旧名 0 命中 | R3 |
| R4 构建产物真实 | `docs/evidence/2375/R4-list-role.txt` | `bash scripts/verify-2911.sh r4` | `C1` 树 | frontend-pc 构建日志 | 含 `✓ built in`，首行合法，行数与字节数达到构建日志量级 | R4 |
| R7 人工回执未被改写 | `docs/evidence/2375/R7-role-column.md` | `bash scripts/verify-2911.sh r5` | `C1` 树 | 人工回执文件 | 首行为 provenance，第 2 行为原题名；`executor: user`、`c8b44252b`、`RESULT: PASS` 均在 | R5 |
| bundle 自洽（行/断言/落盘） | `docs/evidence/2375/evidence.json` | `bash scripts/verify-2911.sh r6` | `C1` 树 | 仓库（jq） | 7 行全 `pass=true`；R5 断言为现名；每行 1 份产物且存在；`build/commit/dirty` 与首行一致 | R6 |
| 负例必红（坏头 / 坏 commit） | `docs/evidence/2911/neg/evidence-invalid.json` | `bash scripts/verify-2911.sh r7` | 负例夹具 | 仓库（bash + jq） | 两次判定均 rc=1，且分别命中 `invalid provenance header` / commit 不可解析或 mismatch | R7 |

### 5. G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `C1` 树；`docs/evidence/2375/` 7 份重生成产物 | `bash scripts/verify-2911.sh r1` | `docs/evidence/2911/R1-bundle-pass.txt` | `BUNDLE_RESULT=PASS`、`ARTIFACTS=7`、`PROBLEMS=0`、`ARTIFACT_HEADERS_VALID=7`、末行 `RESULT: PASS` | 任一份首行缺 ` # ` 或 commit 不可解析 → `FAIL: <n> problem(s)`，本行判 FAIL |
| R2 | `C1` 树；2375 bundle 与 7 份首行 | `bash scripts/verify-2911.sh r2` | `docs/evidence/2911/R2-provenance-consistency.txt` | `BUNDLE_BUILD=1.0.<C1 短码>`、`HEADER_BUILD_MATCH=7`、`HEADER_COMMIT_MATCH=7`、`HEADER_DIRTY_FALSE=7`、`SEPARATOR_COUNT_OK=7`、`COMMIT_RESOLVABLE=1`、`COMMIT_IS_ANCESTOR=1`、`RESULT: PASS` | 首行 `build/commit/dirty` 任一项与 bundle 不同（含只改 artifact 不改 bundle）→ FAIL |
| R3 | 5 份后端产物 + 当前用例清单 | `bash scripts/verify-2911.sh r3` | `docs/evidence/2911/R3-real-test-proof.txt` | 每份 `RUN_COUNT>=1`、`PASS_COUNT=1`；`R5_PASS_LINE=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`OLD_NAME_HITS=0`、`TESTS_EXECUTED_GE1=1`、`RESULT: PASS` | 出现 `TestUpdateUserPendingRoleErrors_2375` 或某份 `PASS_COUNT` 不为 1（零用例假绿）→ FAIL |
| R4 | `frontend-pc` 构建产物 | `bash scripts/verify-2911.sh r4` | `docs/evidence/2911/R4-frontend-build-proof.txt` | `BUILD_TOKEN=1`（含 `✓ built in`）、`HEADER_VALID=1`、`LOG_LINES_GE10=1`、`RESULT: PASS` | 产物只有 provenance 而无构建输出（伪造）或首行非法 → FAIL |
| R5 | `C1` 树上的 R7 回执 | `bash scripts/verify-2911.sh r5` | `docs/evidence/2911/R5-receipt-preserved.txt` | `HEADER_VALID=1`、`TITLE_LINE_PRESERVED=1`、`EXECUTOR_USER=1`、`RECEIPT_VERSION=c8b44252b`、`FINAL_LINE_PASS=1`（末行逐字 `RESULT: PASS`）、`RESULT: PASS` | 回执正文被改写（题名/版本/结果任一缺失）或代签成新日期 → FAIL |
| R6 | `C1` 树上的 bundle | `bash scripts/verify-2911.sh r6` | `docs/evidence/2911/R6-bundle-json-integrity.txt` | `ROWS=7`、`ROWS_PASS_TRUE=7`、`R5_ASSERT_CURRENT_NAME=1`、`R7_EXIT_ZERO=1`、`ARTIFACTS_EXIST=7`、`PROVENANCE_MATCH=7`、`RESULT: PASS` | 某行 `pass=false`、R5 断言仍是旧名、或 listing 的产物缺失 → FAIL |
| R7 | `docs/evidence/2911/neg/` 两个负例 bundle | `bash scripts/verify-2911.sh r7` | `docs/evidence/2911/R7-negative-fixtures.txt` | `NEG1_RC=1`、`NEG1_HIT=invalid provenance header`、`NEG2_RC=1`、`NEG2_HIT=provenance mismatch`、`REAL_BUNDLE_UNTOUCHED=1`、`RESULT: PASS` | 任一负例被判 PASS（0 退出）；或负例运行改写了真实 bundle → FAIL |

### 6. Assertions（G0 通用口径）

- **headers**：7 份首行形如 `# build=1.0.<7-40 hex> # commit=<40 hex> # dirty=false`，字段之间必须有两个 ` # ` 分隔；
  `docs/evidence/2375/evidence.json` 的 `build/commit/dirty` 与首行逐字一致。
- **title/section order**：R1–R6 首行 provenance，其后为原始命令日志；R7 首行 provenance、第 2 行原题名、其后正文顺序不变。
- **row count**：2375 bundle 恰好 7 行（R1–R7）；2911 自有 bundle 恰好 7 行（R1–R7）。
- **ID set**：R5 断言中的用例名逐字等于 `TestUpdateUserUnknownStatusKeepsRoleErrors_2375`；旧名全集零命中。
- **language**：token 名为大写英文；断言值仅允许 `0/1/<整数>/固定枚举/用例名/仓库相对路径`。
- **derived values**：`RUN_COUNT`/`PASS_COUNT` 由产物行计数得出；`SEPARATOR_COUNT_OK` 由首行 ` # ` 计数得出；
  `PROVENANCE_MATCH` 由 bundle 与首行逐字段比较得出。
- **provenance**：所有 2911 产物首行 `commit=C1`，`dirty=false`，且 `C1` 可在仓库解析。
- **negative**：见各行 negative 列，均以退出码 + 固定 token 判定（不做人工目测）。

### 7. Artifact Provenance

- `docs/evidence/2911/R1-bundle-pass.txt` — 首行 `# build=1.0.<C1 短码>` + ` # commit=<C1 40 位>` + ` # dirty=false`
- `docs/evidence/2911/R2-provenance-consistency.txt` — 同上口径
- `docs/evidence/2911/R3-real-test-proof.txt` — 同上口径
- `docs/evidence/2911/R4-frontend-build-proof.txt` — 同上口径
- `docs/evidence/2911/R5-receipt-preserved.txt` — 同上口径
- `docs/evidence/2911/R6-bundle-json-integrity.txt` — 同上口径
- `docs/evidence/2911/R7-negative-fixtures.txt` — 同上口径
- `docs/evidence/2375/R1-role-errors.txt` — 首行 `# build=1.0.<C1 短码>` + ` # commit=<C1 40 位>` + ` # dirty=false`
- `docs/evidence/2375/R2-role-update.txt` — 同上口径
- `docs/evidence/2375/R3-forbidden.txt` — 同上口径
- `docs/evidence/2375/R4-list-role.txt` — 同上口径
- `docs/evidence/2375/R5-update-pending.txt` — 同上口径
- `docs/evidence/2375/R6-iam-mapping.txt` — 同上口径
- `docs/evidence/2375/R7-role-column.md` — 同上口径（正文为人工回执，原样保留）
- `docs/evidence/2911/evidence.json` 自身：其 `build` 字段必须满足
  `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`（与 14 份产物首行同值）。

### 8. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|-------|------|------|------|------|------|--------|
| R1 | `bash scripts/verify-2911.sh r1 > docs/evidence/2911/R1-bundle-pass.txt` | `docs/evidence/2911/R1-bundle-pass.txt` | `BUNDLE_RESULT=PASS`、`ARTIFACTS=7`、`PROBLEMS=0`、末行 `RESULT: PASS` | `PASS: 7 artifacts` | 坏头 → `FAIL: <n> problem(s)` 且本行 FAIL | dev |
| R2 | `bash scripts/verify-2911.sh r2 > docs/evidence/2911/R2-provenance-consistency.txt` | `docs/evidence/2911/R2-provenance-consistency.txt` | `HEADER_BUILD_MATCH=7`、`HEADER_COMMIT_MATCH=7`、`HEADER_DIRTY_FALSE=7`、`SEPARATOR_COUNT_OK=7`、`COMMIT_IS_ANCESTOR=1` | 7/7 一致且 commit 可解析 | 任一字段与 bundle 不同 → FAIL | dev |
| R3 | `bash scripts/verify-2911.sh r3 > docs/evidence/2911/R3-real-test-proof.txt` | `docs/evidence/2911/R3-real-test-proof.txt` | `PASS_COUNT=1`（5 份后端行各一）、`R5_PASS_LINE=TestUpdateUserUnknownStatusKeepsRoleErrors_2375`、`OLD_NAME_HITS=0` | 真跑现名用例，旧名零命中 | 零用例或旧名残留 → FAIL | dev |
| R4 | `bash scripts/verify-2911.sh r4 > docs/evidence/2911/R4-frontend-build-proof.txt` | `docs/evidence/2911/R4-frontend-build-proof.txt` | `BUILD_TOKEN=1`、`HEADER_VALID=1`、`LOG_LINES_GE10=1` | 构建日志真实且首行合法 | 只有首行无构建输出 → FAIL | dev |
| R5 | `bash scripts/verify-2911.sh r5 > docs/evidence/2911/R5-receipt-preserved.txt` | `docs/evidence/2911/R5-receipt-preserved.txt` | `TITLE_LINE_PRESERVED=1`、`EXECUTOR_USER=1`、`RECEIPT_VERSION=c8b44252b`、`FINAL_LINE_PASS=1` | 回执正文未被改写 | 正文缺题名/版本/结果 → FAIL | dev |
| R6 | `bash scripts/verify-2911.sh r6 > docs/evidence/2911/R6-bundle-json-integrity.txt` | `docs/evidence/2911/R6-bundle-json-integrity.txt` | `ROWS=7`、`ROWS_PASS_TRUE=7`、`R5_ASSERT_CURRENT_NAME=1`、`R7_EXIT_ZERO=1`、`ARTIFACTS_EXIST=7` | bundle 与产物自洽 | `pass=false` 或断言停留旧名 → FAIL | dev |
| R7 | `bash scripts/verify-2911.sh r7 > docs/evidence/2911/R7-negative-fixtures.txt` | `docs/evidence/2911/R7-negative-fixtures.txt` | `NEG1_RC=1`、`NEG2_RC=1`、`REAL_BUNDLE_UNTOUCHED=1` | 两个负例必红 | 负例被判 PASS → FAIL | dev |

### 9. Files（变更文件清单）

- `scripts/verify-2911.sh`
- `docs/evidence/2375/R1-role-errors.txt`
- `docs/evidence/2375/R2-role-update.txt`
- `docs/evidence/2375/R3-forbidden.txt`
- `docs/evidence/2375/R4-list-role.txt`
- `docs/evidence/2375/R5-update-pending.txt`
- `docs/evidence/2375/R6-iam-mapping.txt`
- `docs/evidence/2375/R7-role-column.md`
- `docs/evidence/2375/evidence.json`
- `docs/evidence/2911/R1-bundle-pass.txt`
- `docs/evidence/2911/R2-provenance-consistency.txt`
- `docs/evidence/2911/R3-real-test-proof.txt`
- `docs/evidence/2911/R4-frontend-build-proof.txt`
- `docs/evidence/2911/R5-receipt-preserved.txt`
- `docs/evidence/2911/R6-bundle-json-integrity.txt`
- `docs/evidence/2911/R7-negative-fixtures.txt`
- `docs/evidence/2911/evidence.json`
- `docs/evidence/2911/neg/R1-invalid-header.txt`
- `docs/evidence/2911/neg/evidence-invalid.json`
- `docs/evidence/2911/neg/evidence-mismatch.json`
- `docs/evidence/2911/pre-ready-2911.json`

### Workload

- Size: M
- Basis: 1 个新执行器（~200 行 bash）+ 7 份历史产物重生成（5 个后端定向用例 + 1 次 frontend-pc 构建 + 1 份人工回执只前置头）+ 2 份 bundle 同步 + 3 份负例夹具 + 7 份本单断言产物 + gate 报告；单 commit 内必须一次跑通，返工成本主要在「bundle 全局 build/commit」一致性
- Confidence: medium

### 10. Dependencies

无

### 11. Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 本单自包含：新增 `scripts/verify-2911.sh` 完成一次性复活，**不改**共享 `scripts/verify-2375.sh`（该文件归 #2852，且 #2852 现被反向 holdon 阻塞，声明依赖会形成死锁） | Architect | 本计划接受即锁定 | 若 Owner 要求「必须用修好的共享生成器」，需先释放 #2852 的 holdon 并让其合并，本单退回 pending |
| D2 R7 的 provenance 首行 = **收集期** bundle provenance（`commit=C1`），回执正文（含 `preweb 1.0.95 / build c8b44252b`、`2026-11-24`、`RESULT: PASS`）原样保留，不代签、不改结果 | Architect | 本计划接受即锁定；沿用已通过的 `docs/evidence/2429/R4-manual.md` 同一约定（人工回执首行 = bundle 收集期头） | 若审计坚持「人工回执不得带机器头」，则只能走 `--exempt-path`，但那会改变验收命令（`PASS: 7 artifacts` 口径），需 Owner 另行裁定 |
| D3 `docs/evidence/2375/evidence.json` 的每行 `command` 改为**真实生产者** `bash scripts/verify-2911.sh regen-r*`，保证可复现；不改写历史断言语义（除 R5 用例名/R7 状态两行） | Architect | 本计划接受即锁定 | 保留旧 command 会让 bundle 指向当前必产假绿的执行器 → 复核不可复现 |
| D4 bundle 只有一对全局 `build/commit`：7 份必须在**同一 commit**、同一干净树、一次连续重生成；禁止分批 | Architect | 本计划接受即锁定 | 分批会产生 `provenance mismatch`（#2852 Rev.2 已实测同类） |
| D5 R5 断言翻转（旧名 → 现名）属 #2816 改名的对齐，语义不变；其余 4 行断言保持 | Architect | 本计划接受即锁定 | 保留旧名 = 固化零匹配假绿 |
| D6 全量回归不在本单（#2651）：`Gate Scope: local` + 看板 #2450；本单无 Go 源码变更，行级只跑定向用例与 `frontend-pc` 构建 | Architect + Owner | #2450 必须 `OPEN` 且带 `type:batch` | 看板关闭/换波 → `/work` 需重新绑定，否则 `E_GATE_SCOPE_UNBOUND` |
| D7 负例必须**只读**运行：负例 bundle 放 `docs/evidence/2911/neg/`，真实 bundle 运行前后 sha256 不变（`REAL_BUNDLE_UNTOUCHED=1`） | Architect | 本计划接受即锁定 | 负例改写真实 bundle 会污染验收包 |
| D8 不改验收工具（`evidence-artifacts.sh` / `plan-lint.sh` / `pre-ready-check.sh`） | Architect | 本计划接受即锁定 | 改工具以适配实现属「验收规则独立性」违规，审计应 REJECT |
| D9 只复活 #2375 一个 bundle；`2339`/`2436` 等同类红债不在本单 | Architect | 本计划接受即锁定 | 扩面会把本单变成全仓 bundle 迁移 |
| D10 全部 14 份产物（2375 的 7 份 + 2911 的 7 份）必须在**同一个** `fix(issue-2911)` 提交 `C1` 上生成；后续证据/gate 提交一律用 `docs(evidence):` 前缀 | Architect | 本计划接受即锁定（P12 要求 bundle `commit` = 最新 `^fix(issue-2911)` 提交；P14 要求产物首行与 bundle 一致） | 分批生成会同时触发 P12（commit 不等）与 P14（provenance mismatch） |

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 7 份 artifact 判红 | 首行缺 ` # ` 分隔 | 生成器 echo 模板与判定正则不一致 | 无「首行合法性」断言 | 17 个 `verify-*.sh` 仍用旧模板 | 本单自有执行器 + #2852 修共享生成器 | `invalid provenance header` 从 7 → 0 | R1/R2 |
| R5 产物是假绿 | #2816 改名后 selector 死 | 零匹配仍 exit 0 | 执行器只看退出码 | 全部 `-run` 型执行器 | 本单加零用例守卫；共享守卫由 #2852 提供 | `OLD_NAME_HITS=0` | R3 |
| bundle 与产物失配 | 只改 artifact 不改 bundle | bundle 只有全局 `build/commit` | 无 bundle↔首行一致性断言 | 任何重生成历史产物的任务 | 单 commit 重生成 + R6 | `PROVENANCE_MATCH=7` | R2/R6 |
| 人工回执被机器头「伪签」 | 为过判定给 R7 补头 | 人工产物与自动产物同处一个 bundle | 无「正文未改写」断言 | 其它含 manual artifact 的 bundle | 只前置头 + 结构化断言 | `TITLE_LINE_PRESERVED=1` | R5 |
| 负例缺失导致永远无法证伪 | 只测绿不测红 | 验收缺负例 | 无负例夹具 | 所有证据迁移任务 | 负例入树 + 只读运行 | `NEG1_RC=1`/`NEG2_RC=1` | R7 |
| 伪造构建产物 | 只写首行冒充 R4 | 构建日志未校验内容 | 无「日志量级/成功 token」断言 | 所有前端构建行 | 断言 `✓ built in` + 行数 | `BUILD_TOKEN=1` | R4 |
| 跨 Issue 改写 | 顺手「修」其它 bundle | 范围未锁定 | 无范围断言 | 2339/2436 | Out of Scope + D9 | 本单只动 2375 | D9 |
| 验收工具被迁就 | 改正则适配旧头 | 改规则比改产物省事 | 无工具完整性检查 | 全部 gate | D8 + 不改工具 | 工具内容不变 | D8 |

### 13. Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2911 --summary-file tmp/pre-ready-2911-summary.md --changed-files tmp/pre-ready-2911-changed.txt --evidence-file docs/evidence/2911/evidence.json --report docs/evidence/2911/pre-ready-2911.json`
- 行级验证：`bash scripts/verify-2911.sh r1 r2 r3 r4 r5 r6 r7`（逐行 PASS/FAIL，产物落 `docs/evidence/2911/`）。
- 全量回归不在本单行级执行（#2651）：本单不改 `backend/**` 与 `frontend-*/**` 源码；`go build ./...` 与全量用例由看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（只改仓库脚本与历史证据产物，不触碰预生产/生产）。

### 14. Out of Scope

- **共享生成器形态修复**（`scripts/verify-2375.sh` 的 echo/selector/守卫）：归 #2852；本单不改该文件。
- **其余 16 个仍用旧头模板的 `verify-*.sh`**：按 #2852 D4 口径不在其单内逐个改造，本单同样不扩面。
- **其它 evidence bundle 的 provenance 红债**（`2339`、`2436` 等）：不重写、不同步。
- **验收工具修改**（`evidence-artifacts.sh` / `plan-lint.sh` / `pre-ready-check.sh`）：不改。
- **业务代码与测试断言**（`backend/**`、`frontend-*/**`）：不改。
- **R7 重新签核**：不代签、不改日期；如需新签由 Owner 另行发起。

*Model: DeepSeek V4.1 Flash 1017*


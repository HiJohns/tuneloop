## Accepted Plan — #2700 [Bug] 3 处 catch 仍裸透传 e?.message（断网会弹 ASCII 技术串）

Tags: bug

### 结论（任务真实性审计）

- `origin/develop`（`643b40f50`）当前确实仍有 **3 处** 裸透传站点（`CATCH_SITES=128 / CATCH_RAW=3 / CATCH_GUARDED=125`），`bash scripts/verify-2612.sh gate` 为 `RESULT: FAIL (gate)`（缺 `CATCH_RAW=0`、`CATCH_NETWORK_FALLBACK=1`）→ **缺陷真实存在**，走分支 B（Bug 修复）。
- 3 处站点位置与 Issue 一致，且都属「守卫已存在、调用点漏用」：#2612 建立了唯一出口 `userFacingErrorMessage`，但后续新页（`MerchantProfile`，随 #2459 引入）与合并残留（`MerchantManagement.jsx:210`，#2489 合入时保留了旧 `message.error(error?.message)` 分支）没走该出口。
- 修复范围 = 3 个调用点（2 文件）+ 1 条接线守卫测试 + 1 个证据生成器；**不改** helper 语义（`apiError.js` 由 #2612 锁定：仅 `name==='ApiError'` 透传，其余回落中文兜底）。

### 现状核对（Architect 只读实测，2026-11-30，`643b40f50`）

| 项 | 实测结果 | 依据 |
|---|---|---|
| 扫描计数 | `CATCH_SITES=128`、`CATCH_RAW=3`、`CATCH_GUARDED=125`、`CATCH_NETWORK_FALLBACK=0` | `bash scripts/scan-catch-guard-2609.sh` |
| 3 处站点 | `MerchantManagement.jsx:210 T3 fallback=操作失败`；`MerchantProfile.jsx:27 T3 fallback=读取商户资料失败`；`MerchantProfile.jsx:57 T3 fallback=保存失败`（均 `reachable=yes ascii=0 nofb=0`） | `bash scripts/scan-catch-guard-2609.sh --table` |
| 基线快照可复现 | `--base origin/develop` 同样 `PRE_SITES=3 / PRE_FILES=2` | `bash scripts/scan-catch-guard-2609.sh --table --base origin/develop` |
| 全局护栏 | `bash scripts/verify-2612.sh gate` → `RESULT: FAIL (gate)`（`ASSERT_FAIL: missing tokens: [CATCH_RAW=0] [CATCH_NETWORK_FALLBACK=1]`） | 同脚本 gate 模式 |
| helper 契约 | `userFacingErrorMessage(error, fallback)`：仅 `ApiError` 透传，浏览器 `TypeError`（`Failed to fetch` / `Load failed`）回落 fallback | `frontend-pc/src/services/apiError.js` |
| `verify-2609.sh` | 无 `gate` 模式（仅 `r1..r6`，断言为 #2609 自身基线）；本单的全局护栏改用 `verify-2612.sh gate` | `bash scripts/verify-2609.sh gate` → `usage: ... <r1..r6>` |

### 变更点

1. `frontend-pc/src/pages/merchant/MerchantProfile.jsx`
   - 补 import：`import { userFacingErrorMessage } from '../../services/apiError'`；
   - `:27` `message.error(e?.message || '读取商户资料失败')` → `message.error(userFacingErrorMessage(e, '读取商户资料失败'))`；
   - `:57` `message.error(e?.message || '保存失败')` → `message.error(userFacingErrorMessage(e, '保存失败'))`；
   - **不动**两个 `res.message || '...'` 后端响应体分支（接收者不是异常对象，断网走不到，扫描器也不计为站点）。
2. `frontend-pc/src/pages/MerchantManagement.jsx` `:210` `message.error(error?.message || '操作失败')` → `message.error(userFacingErrorMessage(error, '操作失败'))`；`userFacingErrorMessage` 的 import 已存在（`import { userFacingErrorMessage } from '../services/apiError'`），不得重复 import；保留外层 `isBusinessCorrectableConflict(error)` / `conflictText` 分支语义（#2489 的 409 表单内提示）。
3. 新增 `frontend-pc/tests/catchGuardWiring-2700.test.mjs`（`node --test`，接线守卫）：断言
   - `MerchantProfile.jsx` 含 `userFacingErrorMessage(e, '读取商户资料失败')` 与 `userFacingErrorMessage(e, '保存失败')`，且 import 存在；
   - `MerchantManagement.jsx` 含 `userFacingErrorMessage(error, '操作失败')`，且 import 存在；
   - 三个文件片段内**不出现** `?.message ||` / `.message ||` 形式的异常直出；
   - 输出 token `WIRING_SITES=3` / `WIRING_RAW=0`，失败则非 0 退出。
4. 新增 `scripts/verify-2700.sh`（证据生成器，`r1|r2|r3|r4`）：产物 `docs/evidence/2700/R*.txt`，首行 provenance `# build=1.0.<fix 短码> # commit=<fix 40 位> # dirty=false`（`dirty` 排除 `docs/evidence/2700/` 与 `tmp/`），末行 `# RESULT=PASS|FAIL`。`r4` 的 `npm run build` 必须经 `scripts/heavy-run.sh`（#2651 锁）执行；其余模式只跑 grep/node/eslint，不跑 `go` 全量。
5. 不新增/不修改 `scripts/scan-catch-guard-2609.sh`、`scripts/verify-2612.sh`（判定口径与 #2612 基线不动；本单只消费）。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `scripts/verify-2612.sh:gate` 输出 `CATCH_RAW` / `CATCH_NETWORK_FALLBACK` | `CATCH_RAW=3`、`CATCH_NETWORK_FALLBACK=0`（当前红） | `CATCH_RAW=0`、`CATCH_NETWORK_FALLBACK=1` | 本单修复后全站站点均走守卫，属**同一口径转绿**，不是口径变更 |
| 扫描器口径（`scan-catch-guard-2609.sh`） | `CATCH_SITES = CATCH_RAW + CATCH_GUARDED` | **保持不改**（修后 128 = 0 + 128，站点总数不变，禁止靠「站点消失」假绿） | 判定实现不得就地放宽 |

合计翻转既有断言：0 处（仅让既有红项转绿；无断言口径改写）。

### Bug Reflection Matrix

| 维度 | 内容 |
|---|---|
| 症状 | 断网或浏览器网络层失败时，PC 端 toast 弹出 ASCII 技术串（`Failed to fetch` / `NetworkError when attempting to fetch resource.` / `Load failed`），与 `docs/spec/api/api.md §1.3`「ASCII 机器串不外溢」相反 |
| 触发条件 | `fetch` reject 抛出浏览器 `TypeError`（无 `ApiError` 包装）→ 调用点 `catch` 直接取 `e?.message`，无中文兜底 |
| 根因 | catch 调用点没走唯一出口 `userFacingErrorMessage`；守卫函数存在但调用点漏用（新页与合并残留两类来源） |
| 测试盲点 | #2612 的站点扫描是「当时全仓一次收敛」，其后新增页面（#2459 的 `MerchantProfile`、#2489 合入时保留的 `MerchantManagement:210`）未纳入任何回归门；`verify-2612.sh gate` 只作为手动/审计命令，未进 CI 或 pre-ready，导致回归无感 |
| 同类路径 | 全仓 `CATCH_SITES=128`；本次 3 处为残留。同类判定唯一实现 = `scripts/scan-catch-guard-2609.sh`（禁止在页面层自行判 `error.name`） |
| 修复层 | 页面 catch 调用点（2 文件 3 处）；helper 语义不动（`apiError.js` 仅 `ApiError` 透传） |
| 红绿证据 | 基线快照（首个 fix 的父提交）`PRE_SITES=3` + 3 条 `ROW` 明细；修后工作树 `PRE_SITES=0`、`CATCH_RAW=0`、`CATCH_NETWORK_FALLBACK=1`，`verify-2612.sh gate` FAIL→PASS |
| 防复发 | ① `verify-2700.sh r2` 把 `verify-2612.sh gate` 纳入本单定向回归；② `catchGuardWiring-2700.test.mjs` 钉死 3 处 fallback 文案（防「换成别的中文兜底」）；③ 后续新增 PC 页面时由 `verify-2612.sh gate` 作为合并前必跑项（列入本单 Work Summary 提醒） |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 修前基线可复现（红）：3 处裸透传 + fallback 文案逐条对得上 | `frontend-pc/src/pages/merchant/MerchantProfile.jsx` `frontend-pc/src/pages/MerchantManagement.jsx` | `bash scripts/verify-2700.sh r1` | `BASE_REF` = 首个 `fix(issue-2700)` 的父提交（`git show` 读文件内容，工作树不动） | PC（静态扫描） | `RED_SITES=3`、`RED_FILES=2`、`RED_T3=3`、`FALLBACK_ASCII_LEAK=0`、`NO_FALLBACK_ROWS=0`，三条 `ROW` 明细依次为 `操作失败` / `读取商户资料失败` / `保存失败` | R1 |
| R2 修后清零且全局护栏转绿：无裸透传、全站走守卫、接线测试通过 | `frontend-pc/src/pages/merchant/MerchantProfile.jsx` `frontend-pc/src/pages/MerchantManagement.jsx` `frontend-pc/tests/catchGuardWiring-2700.test.mjs` | `bash scripts/verify-2700.sh r2` | 修后工作树（fix commit 之上） | PC（静态扫描 + node --test） | `GREEN_SITES=0`、`CATCH_SITES=128`、`CATCH_RAW=0`、`CATCH_GUARDED=128`、`CATCH_NETWORK_FALLBACK=1`、`GATE_2612=PASS`、`WIRING_PASS=1`、`WIRING_RAW=0` | R2 |
| R3 ESLint 0 error（两个改动文件 + 新增接线测试） | `frontend-pc/src/pages/merchant/MerchantProfile.jsx` `frontend-pc/src/pages/MerchantManagement.jsx` `frontend-pc/tests/catchGuardWiring-2700.test.mjs` | `bash scripts/verify-2700.sh r3` | 修后工作树，node v22 | PC（eslint） | `LINT_EXIT=0`、`LINT_ERRORS=0`（warning 允许，error 必须 0） | R3 |
| R4 PC 生产构建通过（接线改动不破坏打包） | `frontend-pc`（构建产物，改动文件见 R3） | `bash scripts/verify-2700.sh r4` | 修后工作树，node v22，经 heavy-run 取 host 锁 | PC 构建产物 | `PC_BUILD=0`、`BUILD_DONE=1` | R4 |

### G0 Golden Acceptance

| 行 | fixture（精确输入/seed） | entry（生产入口） | artifact | 断言 |
|---|---|---|---|---|
| R1 | `BASE_REF` = `$(git log --format=%H --grep='^fix(issue-2700)' \| tail -1)^`（修前父提交，工作树保持在 fix commit） | `bash scripts/scan-catch-guard-2609.sh --table --base "$BASE_REF"`（由 `verify-2700.sh r1` 包装） | `docs/evidence/2700/R1-red.txt` | 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`；`ROW frontend-pc/src/pages/MerchantManagement.jsx 210 T3 reachable=yes fallback=操作失败 ascii=0 nofb=0`；`ROW .../merchant/MerchantProfile.jsx 27 ... fallback=读取商户资料失败 ...`；`ROW .../merchant/MerchantProfile.jsx 57 ... fallback=保存失败 ...`；`PRE_SITES=3`、`PRE_FILES=2`、`TIER_T3_SUM=3`、`FALLBACK_ASCII_LEAK=0`、`NO_FALLBACK_ROWS=0`；末行 `# RESULT=PASS`。负例：基线出现 `PRE_SITES=0`（说明基线取错/已含修复）或出现第 4 条 `ROW` → 该行 FAIL |
| R2 | 修后工作树；扫描根 `frontend-pc/src`；接线测试 `frontend-pc/tests/catchGuardWiring-2700.test.mjs` | `bash scripts/scan-catch-guard-2609.sh --table` + `bash scripts/scan-catch-guard-2609.sh` + `bash scripts/verify-2612.sh gate` + `node --test tests/catchGuardWiring-2700.test.mjs`（由 `verify-2700.sh r2` 包装） | `docs/evidence/2700/R2-green.txt` | 首行 provenance；`PRE_SITES=0`、`PRE_FILES=0`；`CATCH_SITES=128`、`CATCH_RAW=0`、`CATCH_GUARDED=128`、`CATCH_NETWORK_FALLBACK=1`、`CATCH_FALLBACK_OK=128`；`RESULT: PASS (gate)`；`# pass 3`、`# fail 0`、`WIRING_SITES=3`、`WIRING_RAW=0`；末行 `# RESULT=PASS`。负例：`CATCH_SITES` 变为 <128（靠「站点消失」假绿）或 `GATE_2612=FAIL` → 该行 FAIL |
| R3 | 修后工作树；node v22（`~/.nvm/versions/node/v22.22.3/bin`）；eslint 配置 `frontend-pc` 默认 | `cd frontend-pc && npx eslint src/pages/merchant/MerchantProfile.jsx src/pages/MerchantManagement.jsx tests/catchGuardWiring-2700.test.mjs`（由 `verify-2700.sh r3` 包装） | `docs/evidence/2700/R3-lint.txt` | 首行 provenance；`LINT_EXIT=0`；`LINT_ERRORS=0`（统计 `error` 计数，warning 不计）；末行 `# RESULT=PASS`。负例：任一 `error`（如 `no-undef: userFacingErrorMessage is not defined` 说明 import 漏加）→ 该行 FAIL |
| R4 | 修后工作树；`frontend-pc/node_modules` 已就绪（worktree 内 `npm ci` 或从主工作树软链，不入库） | `cd frontend-pc && npm run build`（`verify-2700.sh r4` 经 `scripts/heavy-run.sh` 包装） | `docs/evidence/2700/R4-build.txt` | 首行 provenance；`PC_BUILD=0`；`BUILD_DONE=1`（匹配 `✓ built in`）；末行 `# RESULT=PASS`。负例：`PC_BUILD≠0` 或产物里出现 unresolved import → 该行 FAIL |

### Assertions（G0 语义项）

- 文案一致性：3 处 fallback 逐字等于 Issue 表格中的中文（`读取商户资料失败` / `保存失败` / `操作失败`），不得改写、不得合并成统一兜底（用户面语义：不同动作的失败提示必须可区分）。
- 语义边界：`res.message || '...'`（后端响应体分支）保持原样，不得被顺手改成 helper（那不是本缺陷类别，且会丢后端业务提示）。
- 计数守恒：`CATCH_SITES` 修前修后恒为 128（`CATCH_RAW + CATCH_GUARDED`），禁止以「站点减少」达成 0 raw。
- provenance：每个 artifact 首行三 token 与 `evidence.json` 一致（P14）。

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 修前基线快照的源码结构扫描（`--base` 读 git 对象） |
| R2 | static | 修后源码结构扫描 + 既有护栏脚本 + `node --test` 接线守卫（无 DOM 交互变更） |
| R3 | static | ESLint 静态检查 |
| R4 | static | 生产构建（打包结果，不涉及运行时交互） |

### Input Truth & Tool Preflight

- **Source of truth**：`origin/develop`（`643b40f50`）源码树 + `scripts/scan-catch-guard-2609.sh` 的判定口径（唯一实现）。Issue 表格中的行号只作定位参考，实际以扫描器 `ROW` 输出为准（其他提交可能移动行号）。
- **差异核对**：`git diff --stat` 只允许出现本单 `### Files` 内的 2 个页面 + 1 个测试 + 1 个证据脚本；任何 `scripts/scan-catch-guard-2609.sh` / `scripts/verify-2612.sh` / `frontend-pc/src/services/apiError.js` 改动 → 视为擅改判定口径，停止并回报。
- **损坏输入拒绝**：`scan-catch-guard-2609.sh` 退出非 0、或输出缺 `CATCH_SITES` → 视为工具失败（不得按 0 计）；`--base` 解析失败（`BASE_REF` 为空）→ R1 直接 FAIL；`verify-2612.sh gate` 因 `PRE_SITES≠117` 失败 → 说明基线漂移（不是本单缺陷），必须停下来回报 Architect，**不得**改 2612 的期望值。
- **工具盲区（需人工确认）**：本单证据是**静态 source 断言 + 构建**，不渲染浏览器；`userFacingErrorMessage` 的运行时行为已由 `frontend-pc/tests/userFacingErrorMessage.test.mjs`（4 例）锁定，本单不复测。真实「断网弹中文」的浏览器复核属部署侧（预生产手工/后续 E2E），不在本单矩阵内。
- **worktree 依赖预置**：worktree 无 `frontend-pc/node_modules`；`r3`/`r4` 前必须 `npm ci`（`frontend-pc`）或从主工作树软链 `node_modules`（`node_modules` 已 gitignore，禁止入库）。
- **重命令策略**：仅 `r4` 的 `npm run build`（约 26s，实测日志）经 `scripts/heavy-run.sh` 取 host 锁；其余模式为 grep/node/eslint，秒级。

### Decision Lock

| 项 | 责任人 | 锁定条件 | 未锁定影响 |
|---|---|---|---|
| 修复是否改 helper | Architect | **不改**：`apiError.js` 的 `ApiError`-only 透传由 #2612 锁定；本单只在调用点接线 | 改 helper 会波及 128 处站点，超范围 → 回 Architect |
| 兜底文案 | Architect | 逐字沿用 Issue 表格（3 条不同文案），不得统一 | 文案变化 → 用户面语义漂移，R2/接线测试 FAIL |
| `verify-2609.sh gate` | Architect | 该脚本无 `gate` 模式（仅 `r1..r6` 且断言为 #2609 自身基线）；等价全局护栏 = `verify-2612.sh gate` | 强行复用会误报 → 不得伪造 gate 模式 |
| 静态证据（无渲染） | Architect | `frontend-pc` 无浏览器测试运行器（仅 dev/build/lint/preview）；本单无 DOM/控件新增 → `evidence_type: static`，**Owner 豁免**（Architect 授予，同 #2454/#2455/#2459 先例）；浏览器断网复核转部署侧 | 若审计坚持 render 证据 → 另立 `frontend-pc` 测试基建 Issue，本单不扩张 |
| Node 版本 | dev | 统一 node v22（`~/.nvm/versions/node/v22.22.3/bin`）；无 node → R3/R4 记 `RISK` 并说明，不得静默跳过 | 版本不一致 → 构建/ESLint 结果不可比 |

### Out of Scope

- 页面新增交互/控件（本单只改 catch 文案来源），故不提供 render 级证据（见 Decision Lock「静态证据」条）。
- `frontend-pc/src/services/apiError.js` 的 `ApiError`-only 透传策略调整（#2612 已锁定）。
- 全仓其余 125 处已守卫站点的 fallback 文案复核 → #2652 / #2619 范围。
- `verify-2609.sh` 增补 `gate` 模式、`scan-catch-guard-2609.sh` 口径演进 → 另立 Issue。
- 浏览器真实断网复核、预生产手工走查（部署侧，由 Ops 按发布冒烟/手工清单执行）。
- 批次全量 `npm run build` / `go test ./...`（由批次 gate 承担；本单只做 `frontend-pc` 构建）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2700.sh r1` | `docs/evidence/2700/R1-red.txt` | exit 0；首行含 `# build=1.0.`、`# commit=`、`# dirty=false`；grep `RED_SITES=3`、`RED_FILES=2`、`RED_T3=3`、`FALLBACK_ASCII_LEAK=0`、`NO_FALLBACK_ROWS=0`，且三条 `ROW` 的 fallback 分别为 `操作失败`、`读取商户资料失败`、`保存失败`；末行 `# RESULT=PASS` | PASS | 基线 `PRE_SITES=0`（基线取错或已含修复）或出现第 4 条 `ROW` → 该行 FAIL | dev |
| R2 | `bash scripts/verify-2700.sh r2` | `docs/evidence/2700/R2-green.txt` | exit 0；首行 provenance；grep `GREEN_SITES=0`、`CATCH_SITES=128`、`CATCH_RAW=0`、`CATCH_GUARDED=128`、`CATCH_NETWORK_FALLBACK=1`、`GATE_2612=PASS`、`WIRING_PASS=1`、`WIRING_RAW=0`；末行 `# RESULT=PASS` | PASS | `CATCH_SITES` <128（靠站点消失假绿）、`CATCH_RAW` ≠0、或 `GATE_2612=FAIL` → 该行 FAIL | dev |
| R3 | `bash scripts/verify-2700.sh r3` | `docs/evidence/2700/R3-lint.txt` | exit 0；首行 provenance；grep `LINT_EXIT=0`、`LINT_ERRORS=0`；末行 `# RESULT=PASS` | PASS | 任一 eslint `error`（尤其 `no-undef: userFacingErrorMessage`）→ 该行 FAIL | dev |
| R4 | `bash scripts/verify-2700.sh r4` | `docs/evidence/2700/R4-build.txt` | exit 0；首行 provenance；grep `PC_BUILD=0`、`BUILD_DONE=1`；末行 `# RESULT=PASS` | PASS | `PC_BUILD` ≠0 或产物含 unresolved import → 该行 FAIL | dev |

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/2700/R1-red.txt | # build=1.0.<fix 短码> # commit=<fix 40 位> # dirty=false |
| docs/evidence/2700/R2-green.txt | # build=1.0.<fix 短码> # commit=<fix 40 位> # dirty=false |
| docs/evidence/2700/R3-lint.txt | # build=1.0.<fix 短码> # commit=<fix 40 位> # dirty=false |
| docs/evidence/2700/R4-build.txt | # build=1.0.<fix 短码> # commit=<fix 40 位> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `frontend-pc/src/pages/merchant/MerchantProfile.jsx`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/catchGuardWiring-2700.test.mjs`
- `scripts/verify-2700.sh`
- `docs/evidence/2700/plan.md`
- `docs/evidence/2700/R1-red.txt`
- `docs/evidence/2700/R2-green.txt`
- `docs/evidence/2700/R3-lint.txt`
- `docs/evidence/2700/R4-build.txt`
- `docs/evidence/2700/evidence.json`
- `docs/evidence/2700/pre-ready-2700.json`

### Dependencies

无

### Workload

- Size: M
- Basis: 4 个实现/测试/证据文件（2 个页面调用点 + 1 个 `node --test` 接线守卫 + 1 个证据生成器）+ 4 条证据行 + evidence.json + pre-ready gate 报告；无 migration、无 API 契约变更、无跨仓依赖；外部依赖仅 `frontend-pc` 的 `node_modules`（worktree 需 `npm ci` 或软链）
- Confidence: high（3 处站点与 fallback 文案均由扫描器逐条给出；全局护栏 `verify-2612.sh gate` 现为红，修后转绿可判定；helper 契约已由 #2612 锁定，无需再设计）

*Model: DeepSeek V4.1 Flash 1017*


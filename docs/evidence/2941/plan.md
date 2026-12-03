## Accepted Plan (Rev 1) — #2941 清理移动端 `ERROR_MESSAGE_MAP` 3 个死键（后端已不再返回）

Tags: bug, code:frontend, doc

> **Architect 裁定摘要**
>
> 1. **死键事实已核实（develop @ `07d6be1f6`）**：
>    - 3 个英文键只存在于 `frontend-mobile/src/services/errorMessages.js:99-102`（`ERROR_MESSAGE_MAP`，注释 `#1861: staff refund / settlement isolation messages`）；
>    - `backend/`（含 `handlers`/`services`/`middleware`）**0 命中**这 3 个串（`#2827` 已把退款族文案中文化）；
>    - `frontend-pc/src/services/errorMessages.js` 本就**没有**这 3 键。
>    因此它们是「后端不再产生、PC 端从未有」的纯遗留死条目，属于 #2941 正文的「删除」分支。
> 2. **删除即终态**：不保留「以防万一」的映射（保留会让后续批次误以为后端仍返回这三个机器串，正是本单要消除的永久漂移）。
> 3. **不改后端、不改 HTTP/code**：`user_settlement.go` 现有中文文案与状态码全不动（#2827 已收口）。
> 4. **防线**：新增移动端源码静态守卫（`node --test`，先例 #2416）同时钉死三件事——死键已删、相邻有效键仍在、后端不产生这 3 个串。若后端未来重新引入这些英文串，守卫会失败，提示同步恢复映射（双向不变量）。
> 5. **构建证据**：`frontend-mobile` 是 Taro 工程，映射表所在文件被 Vite 打包（`make release` 使用 `npm run build`），故以 `npm run build` exit 0 作为编译/落产物证据（Node 22，AGENTS 要求）。

### 0. 现状判定（逐行实测）

| # | 位置 | 现状 | 判定 |
|---|---|---|---|
| 1 | `frontend-mobile/src/services/errorMessages.js:99` | 注释 `// #1861: staff refund / settlement isolation messages` | 随键删除（对应 3 行） |
| 2 | `frontend-mobile/src/services/errorMessages.js:100` | `'order does not belong to your site': '订单不属于您所在的网点'` | **死键**（后端 0 生产者） |
| 3 | `frontend-mobile/src/services/errorMessages.js:101` | `'no permission to refund orders': '无退款权限'` | **死键** |
| 4 | `frontend-mobile/src/services/errorMessages.js:102` | `'order is not in refunding status': '订单当前状态不允许退款'` | **死键** |
| 5 | `frontend-mobile/src/services/errorMessages.js`（`ERROR_MESSAGE_MAP` 块） | 现有 **54** 个键（本单脚本可复算） | 删除后应为 **51** |
| 6 | `frontend-pc/src/services/errorMessages.js` | 0 命中这 3 键 | 无需改动 |
| 7 | `backend/**/*.go` | 0 命中这 3 串（`grep -rn` 实测） | 无需改动 |
| 8 | `docs/ops/ascii-message-scope.md:50-54` | L1 豁免清单是**另 9 个键**，不含这 3 键 | 无需改动 |
| 9 | `frontend-mobile/tests/*.test.mjs` | 无任何测试断言这 3 键 | 无既有断言需翻转 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：移动端文案解析唯一 owner = `frontend-mobile/src/services/errorMessages.js`
  （`ERROR_CODE_MAP` / `ERROR_MESSAGE_MAP` / `resolveErrorMessage`，见 #2504 D1）；后端 message 生产方
  以 `grep -rn` 全仓 `.go` 为准，不以历史 Issue 描述为准。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect，不自行扩围）：
  1. `python3` 解析 `ERROR_MESSAGE_MAP` 块键数 **= 54**；
  2. 3 个死键在移动端各 **1** 条、PC 端 **0** 条；
  3. `grep -rn "no permission to refund orders|order does not belong to your site|order is not in refunding status" backend --include=*.go` = **0**；
  4. 相邻有效键仍在：`wx_user_not_found`、`instrument in use`、`invalid or expired token` 各 1 条。
- **损坏输入拒绝**：若上述任一键在后端**有**生产者（说明 #2827 之后又回退成英文），停止删除，
  改为「保留 + 注明来源」并回 Architect 修订计划（本单正文给出的另一分支）。
- **工具盲区（显式登记）**：
  1. `errorMessages.js` 依赖 `../i18n`（JSON + Taro 环境），**不能**在 `node --test` 里直接 import →
     守卫用**源码文本断言**（抽取 `ERROR_MESSAGE_MAP` 块 + 键正则），与 #2416 先例同口径；
  2. 源码断言不证明运行时渲染；但本单只删映射键，映射表由 Vite 打包，`npm run build` 覆盖语法与引用；
  3. 后端生产方判定为**全字面量 grep**；若未来后端用变量拼接出这三个串，grep 会漏（登记为盲区，不新增解析器）。
- **重命令**：`cd frontend-mobile && npm run build` 经 `scripts/heavy-run.sh`（host 锁，Node 22）；
  `node --test`、`npx eslint`、`grep`、`python3 -c` 为秒级轻命令，直跑。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `frontend-mobile/src/services/errorMessages.js` | 删除 `:99` 注释与 `:100-102` 三个死键（`order does not belong to your site` / `no permission to refund orders` / `order is not in refunding status`）；`ERROR_MESSAGE_MAP` 键数 54 → 51；其余键与两张码表**一字不动** |
| C2 | `frontend-mobile/tests/errorMessages-dead-keys-2941.test.mjs`（新增） | 静态守卫（`node --test`）：① 3 死键在移动端 `ERROR_MESSAGE_MAP` 块内不存在；② `#1861` 注释已随键删除；③ 相邻有效键（`wx_user_not_found` / `instrument in use` / `invalid or expired token`）仍在；④ 块内键数 = 51 且无重复键；⑤ PC 映射表 0 命中；⑥ `backend/**/*.go` 0 命中原 3 串（双向不变量） |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 3 个 L1 映射键存在 | 存在（各 1 条） | **翻转**：删除 | 后端 0 生产者（§0 #7） |
| F2 | `ERROR_CODE_MAP`（code 家族兜底） | 已定义 | **保持**（一字不动） | #2504 D1；本单不涉及 code 语义 |
| F3 | `resolveErrorMessage` / L1→L5 层序 | `errorMessageResolution.mjs` 拥有 | **保持**（不动） | #2480/#2504 |
| F4 | `docs/ops/ascii-message-scope.md` 的 9 键 L1 豁免清单 | 列 9 键 | **保持**（本单不涉及这 9 键） | #2827 D1 |
| F5 | 退款族后端中文文案 | 已是中文 | **保持**（不改后端） | #2827 |
| F6 | 移动端既有测试（`errorMessageResolution.test.mjs` 等） | 不涉及这 3 键 | **保持**（预期不变） | 实测 0 命中 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 死键清理 + 双向不变量静态守卫 | `frontend-mobile/tests/errorMessages-dead-keys-2941.test.mjs`、`frontend-mobile/src/services/errorMessages.js` | `cd frontend-mobile && node --test tests/errorMessages-dead-keys-2941.test.mjs` | 修后工作树：3 死键 × 移动端/PC/后端三个来源 | Node 22（纯文本断言） | `MOBILE_DEAD_KEY_PERM=0`、`MOBILE_DEAD_KEY_SITE=0`、`MOBILE_DEAD_KEY_STATUS=0`、`MOBILE_DEAD_KEY_COMMENT=0`、`MOBILE_MAP_ENTRIES=51`、`MOBILE_MAP_DUP_KEYS=0`、`MOBILE_NEIGHBORS_KEPT=1`、`PC_DEAD_KEYS=0`、`BACKEND_PRODUCERS=0`、`NODE_TEST_FAIL=0` | R1 |
| R2 移动端构建（映射表被打包） | `frontend-mobile/src/services/errorMessages.js` | `cd frontend-mobile && npm run build` | 修后工作树（Node 22，经 heavy-run） | H5 移动端（Vite 产物） | exit 0；产物含 `BUILD_EXIT=0`；`dist/assets` 有新产物且无 `Could not resolve` 类错误 | R2 |
| R3 lint（改动文件 0 error） | `frontend-mobile/src/services/errorMessages.js` | `cd frontend-mobile && npx eslint src/services/errorMessages.js` | 修后工作树 | Node 侧 eslint | exit 0；产物含 `ESLINT_ERRORS=0` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/2941/pre-ready-2941.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2941 --summary-file docs/evidence/2941/work-summary.md --changed-files docs/evidence/2941/changed-files.txt --evidence-file docs/evidence/2941/evidence.json --report docs/evidence/2941/pre-ready-2941.json` | 修后 HEAD（干净树，已 push `origin/issue-2941`） | 仓库 + 门禁 | `RESULT: PASS`、`fail=0`、P12/P13/P14 PASS、P5 PASS（Gate Scope local → 批次看板 #2450） | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `cd frontend-mobile && node --test tests/errorMessages-dead-keys-2941.test.mjs > ../docs/evidence/2941/R1-static-guard.txt 2>&1` | `docs/evidence/2941/R1-static-guard.txt` | 命令 exit 0；产物含 `MOBILE_DEAD_KEY_PERM=0`、`MOBILE_DEAD_KEY_SITE=0`、`MOBILE_DEAD_KEY_STATUS=0`、`MOBILE_DEAD_KEY_COMMENT=0`、`MOBILE_MAP_ENTRIES=51`、`MOBILE_MAP_DUP_KEYS=0`、`MOBILE_NEIGHBORS_KEPT=1`、`PC_DEAD_KEYS=0`、`BACKEND_PRODUCERS=0`、`NODE_TEST_FAIL=0` | 10 个 token 全部为期望值 | 任一 token 不符（尤其死键仍在、键数非 51、邻居键被误删、后端仍产生这 3 串）、或 `node --test` 非 0 | dev |
| R2 | `cd frontend-mobile && npm run build > ../docs/evidence/2941/R2-build.txt 2>&1 && echo "BUILD_EXIT=0" >> ../docs/evidence/2941/R2-build.txt` | `docs/evidence/2941/R2-build.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0`；产物不含 `Could not resolve` 与 `SyntaxError` | 构建 exit 0，无解析/语法错误 | 构建非 0（`&&` 短路导致无 `BUILD_EXIT=0`）、或产物出现 `Could not resolve`/`SyntaxError` | dev |
| R3 | `cd frontend-mobile && npx eslint src/services/errorMessages.js > ../docs/evidence/2941/R3-eslint.txt 2>&1 && echo "ESLINT_ERRORS=0" >> ../docs/evidence/2941/R3-eslint.txt` | `docs/evidence/2941/R3-eslint.txt` | 命令 exit 0；产物含 `ESLINT_ERRORS=0`；产物不含 ` error ` 行 | 0 error（`no-undef` 0） | 出现 error 行、或 eslint 非 0（短路后无 token） | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2941 --summary-file docs/evidence/2941/work-summary.md --changed-files docs/evidence/2941/changed-files.txt --evidence-file docs/evidence/2941/evidence.json --report docs/evidence/2941/pre-ready-2941.json` | `docs/evidence/2941/pre-ready-2941.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P5 `E_GATE_SCOPE_UNBOUND`） | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 修后 `frontend-mobile/src/services/errorMessages.js`（51 键）+ `frontend-pc/src/services/errorMessages.js` + `backend/**/*.go` | `node --test` 源码守卫（抽取 `ERROR_MESSAGE_MAP` 块逐键判定） | `docs/evidence/2941/R1-static-guard.txt` | 10 token 逐条相等 | 死键残留 / 键数≠51 / 邻居键缺失 / 后端仍产出这 3 串 |
| R2 | 修后 `frontend-mobile` 工作树（Node 22） | `npm run build`（Vite 打包移动端） | `docs/evidence/2941/R2-build.txt` | `BUILD_EXIT=0`，无 `Could not resolve`/`SyntaxError` | 构建失败或产物缺失 token |
| R3 | 修后改动文件 | `npx eslint` | `docs/evidence/2941/R3-eslint.txt` | `ESLINT_ERRORS=0` 且无 error 行 | 任一 error 行 |
| R4 | 修后 HEAD 干净树 + 已 push `origin/issue-2941` | `pre-ready-check.sh` | `docs/evidence/2941/pre-ready-2941.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2941/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/2941/R1-static-guard.txt`
  - `docs/evidence/2941/R2-build.txt`
  - `docs/evidence/2941/R3-eslint.txt`
  - `docs/evidence/2941/pre-ready-2941.json`
- 自由产物（非合同产物，供人读）：`docs/evidence/2941/evidence.json`、`docs/evidence/2941/plan.md`、
  `docs/evidence/2941/work-summary.md`、`docs/evidence/2941/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 源码文本断言（映射表键集合 + 后端生产者 grep 等价），`node --test` 承载 |
| R2 | build | Vite 构建（映射表被真实打包） |
| R3 | static | eslint（解析 + `no-undef`） |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 采用「删除」分支，不做「保留 + 注明来源」 | 后端 0 生产者（§0 #7），保留会延续漂移 |
| D2 | 只删 3 键 + 其注释行；`ERROR_CODE_MAP`、层序核心、PC 映射表一字不动 | 最小改动；#2504 文案 owner 边界 |
| D3 | 守卫用源码文本断言而非运行时 import（`../i18n` 依赖 Taro/JSON，node 下不可 import） | 与 #2416 先例一致；已登记盲区 |
| D4 | 加入「后端不产生这 3 串」的双向不变量：后端若重新引入英文串 → 守卫红，提示恢复映射 | 防止再次出现「映射有键、后端不返回」或相反方向的漂移 |
| D5 | 构建证据用 `npm run build`（`make release` 使用的移动端 H5 打包命令），Node 22 | AGENTS「Taro 需 Node 22」；`build:weapp` 由批次/发布承担，不在本单 |
| D6 | 全量 `go test ./...` 与 `build:weapp` 由批次波次承担：`Gate Scope: local` + `Gate-Board: #2450` | #2651 吞吐规则；本单仅删除 3 条映射键 |
| D7 | 若 #2450 在 `/work` 前关闭 → 按 `--no-full-gate` + Work Summary 记录理由，或改跑全量 gate；不静默跳过 | 显式失败优先 |
| D8 | `historical_baseline` = 3 键存在（#1861 时期）；`target_semantics` = 3 键删除（#2827 后端已中文化） | 本计划锁定 |

### 10. Out of Scope

- 不改 `backend/**`（退款族中文文案、HTTP 状态、业务 code 全不动）。
- 不改 `frontend-pc/src/services/errorMessages.js`（本就无这 3 键）。
- 不清理 `docs/ops/ascii-message-scope.md` 的 9 键 L1 豁免清单（另有来源，#2827 D1）。
- 不清理 `backend/handlers` 的既有 ASCII 文案债（归 #2778），不触碰 #2942 的拼接闸门。
- 不改 `ERROR_CODE_MAP` / 层序核心 / i18n locales。
- 不跑 `build:weapp`（发布/批次负责）。

### 11. Bug Reflection Matrix

| # | 维度 | 结论 |
|---|---|---|
| B1 | 缺陷现象 | 移动端映射表存在 3 个后端永不返回的 L1 键 → 「映射有键、后端不返回」的永久漂移 |
| B2 | 直接原因 | #2827 把后端退款族文案中文化时，只清理了后端；前端码表按 D1 被冻结保留 |
| B3 | 根因 | D1 的「类」表述（401/403 鉴权族保持英文）与 R1 实际豁免清单（9 键）口径不一致，导致 3 个非鉴权串被误冻 |
| B4 | 为何没被测试抓到 | 没有「键 ↔ 后端生产者」一致性守卫；既有测试只测层序，不测键集合 |
| B5 | 同类站点扫描 | 全仓 `ERROR_MESSAGE_MAP` 仅此 3 键属死键（PC 映射表 0 命中；其余 51 键后端仍有生产者或为 #1861/#2601 系列已登记来源） |
| B6 | 修复口径 | 删 3 键 + 注释；加双向不变量守卫（键存在 ⇔ 后端可能返回） |
| B7 | 回归防线 | R1 的 `MOBILE_MAP_ENTRIES=51` + `BACKEND_PRODUCERS=0` + 邻居键存在三方断言 |
| B8 | 残留风险 | 后端若用变量拼接产生同类串，grep 守卫会漏（登记盲区）；weapp 真机构建未在本单跑（D5/D6） |

### 12. Files（变更文件清单）

- `frontend-mobile/src/services/errorMessages.js`
- `frontend-mobile/tests/errorMessages-dead-keys-2941.test.mjs`
- `docs/evidence/2941/R1-static-guard.txt`
- `docs/evidence/2941/R2-build.txt`
- `docs/evidence/2941/R3-eslint.txt`
- `docs/evidence/2941/pre-ready-2941.json`
- `docs/evidence/2941/evidence.json`
- `docs/evidence/2941/plan.md`
- `docs/evidence/2941/work-summary.md`
- `docs/evidence/2941/changed-files.txt`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

> 全量 `go test ./...` 与 `build:weapp` 由批次波次（#2450，`type:batch`）承担；本单只跑
> `npm run build`（Node 22）+ `node --test` 守卫 + eslint（#2651）。
> 若 #2450 在 `/work` 前关闭 → 按 D7 显式记录或改跑全量，不静默跳过。

### Workload

- Size: M
- Basis: 2 个实现文件（映射表 + 新守卫测试）+ 4 条证据行；无 migration、无 API/DB 契约变更、无外部依赖
- Confidence: high

### 13. 部署侧与后续

- 纯前端码表清理，无部署侧回评需求（随下一次 `make release` 生效）。
- 若后续 Owner 决定收敛 `iamErrorMessage`/其他 mapper 的英文外溢，另立 Issue（与 #2942 D3 同口径）。

*Model: DeepSeek V4.1 Flash 1017*


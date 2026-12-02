## Accepted Plan — #2841 [Follow-up] PC 商户创建页把成功响应当失败（`code=20100` 被判 `!== 20000`）

Tags: bug, code:frontend, code:test, code:doc

> **Architect 裁定摘要**：缺陷在**前端判定**，不在后端契约。
>
> - `POST /api/merchants` 成功返回 `20100`（`backend/handlers/merchant.go:570`，与全仓 13 个创建类端点一致）；
>   `frontend-pc/src/services/api.js:343-376` 对 2xx 原样返回 `{code:20100}`，**不归一**成 20000。
> - `frontend-pc/src/pages/MerchantManagement.jsx:190-197` 的 `handleSubmit` 用 `resp.code !== 20000` 判失败 →
>   成功创建也走 `message.error('操作失败')` + `return`（不导航、不刷新列表）。用户以为失败 → 重复提交 → 撞 409 重名。
> - 修法与全仓既有约定对齐：**创建类端点 = `20100`，查询/更新 = `20000`，客户端两者都算成功**（仓内已有 20+ 处
>   `code === 20000 || code === 20100`）。本单**不改后端**（改后端会让 13 个创建端点契约分叉，且会破坏按 `20100`
>   判定的既有前端调用点），而是把「业务成功码判定」收敛为**单一谓词** `isBusinessSuccess(resp)`，
>   由商户创建页消费；同时补 #2819 闭环所缺的一环——成功路径消费 `data.deferred_roles`
>   （`pendingActivationNotice` 单源，`message.info` 而非 warning/error）。
>
> 前端无组件测试运行器（无 vitest/jsdom/@testing-library），因此证据 = **可执行纯函数单测** + **接线结构断言**
> （#2801 D6 同口径 Owner 豁免，`evidence_type: static`）+ **base 树红绿**（base 上单测模块不存在 → 必红）。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 商户创建成功码 = `20100`（HTTP 201） | `backend/handlers/merchant.go:568-572`（`c.JSON(http.StatusCreated, gin.H{"code": 20100, ...})`） |
| 2 | 传输层对 2xx 原样返回 body（不改 code） | `frontend-pc/src/services/api.js:343-376`（`if ('code' in data) return data`） |
| 3 | 商户创建页以 `resp.code !== 20000` 判失败 | `frontend-pc/src/pages/MerchantManagement.jsx:190-197` |
| 4 | 仓内既有约定：`code === 20000 \|\| code === 20100` 视为成功（20+ 调用点，含 `DirectMemberManagement.jsx:98`、`StaffManagement.jsx:270`、`MerchantMemberManagement.jsx:254/299/387`、`SiteMemberManagement.jsx:222/269`、`MallImageManageCard.jsx:113` 等） | `grep -rn "20100" frontend-pc/src frontend-mobile/src` |
| 5 | 后端 14 个 handler 返回 `20100`（创建类），仅商户页把 `20100` 当失败 | `grep -rn "20100" backend/handlers/*.go \| grep -v _test`（14 处：`api.go:909`、`instrument.go:510`、`member_invite_2114.go:190/448/514`、`merchant.go:570`、`merchant_member.go:483`、`pending_order.go:89`、`pricing.go:192`、`setup.go:98`、`site_member.go:160`、`staff_invite.go:514`、`confirmation_session.go:128`） |
| 6 | #2819 已在商户创建响应 `data` 追加 `deferred_roles`（pending 管理员角色顺延），PC 尚未消费 | `backend/handlers/merchant.go:566-568`；`docs/spec/api/api.md` §12.3.1 响应含 `deferred_roles` 示例 |
| 7 | 顺延提示的**唯一判定源**已存在（`pendingActivationNotice` / `PENDING_ACTIVATION_NOTICE`），且被 2 个成员组件消费 | `frontend-pc/src/utils/deferredRoles.js`、`frontend-pc/tests/deferredRoles-2801.test.mjs`、`deferredRolesWiring-2801.test.mjs` |
| 8 | 同文件另两处 `resp.code !== 20000` 属 DELETE / PUT（成功码恒 `20000`），**不是**本缺陷 | `MerchantManagement.jsx:118`（`handleDelete`）、`:158`（`saveSettlement`） |
| 9 | 409 重名走表单内持久提示（`setFormConflict` + `FormConflictAlert`，#2489/#2581） | `MerchantManagement.jsx:190-203`、`frontend-pc/src/utils/formConflict.js` |
| 10 | `frontend-pc` 无 vitest/jsdom/@testing-library（无组件渲染测试能力） | `frontend-pc/package.json`（devDependencies 无 vitest/jsdom/@testing-library）；`frontend-pc/tests/*.mjs` 全部为 `node --test`（纯函数或结构断言） |
| 11 | 仓内 PC 接线守卫生效范式：#2801 用结构断言 + Owner 豁免（`evidence_type: static`） | `frontend-pc/tests/deferredRolesWiring-2801.test.mjs` 头部注释（D6 Architect/Owner 豁免） |

**结论**：缺陷属实且是**纯前端判定**问题。可交付修复 = A：新增单一谓词 `isBusinessSuccess(resp)`（`20000`/`20100` 均为成功）并在 `handleSubmit` 消费；B：成功路径消费 `data.deferred_roles`（`pendingActivationNotice` → `message.info`）；C：接线守卫 + 纯函数单测 + base 树红绿；D：契约固化（api.md §1.3 客户端成功码口径 + §12.3.1 客户端消费说明；ui.md §5 商户管理「提交后续」）。

### 变更点

B1. `frontend-pc/src/utils/responseCodes.js`（新增，纯函数，无 React/antd 依赖）：

- 导出 `SUCCESS_CODES = [20000, 20100]` 与 `isBusinessSuccess(resp)`：
  - `resp` 为 `null`/`undefined`/非对象 → `false`（不抛错）；
  - `resp.code` ∈ `SUCCESS_CODES`（宽松数值相等：`Number(resp.code)`）→ `true`；
  - 其余（`40001`/`40002`/`40300`/`40900`/`50015`/无 `code`）→ `false`。
- 注释写明口径来源（§1.3 + `backend/handlers/merchant.go:570`）与「禁止页面内联 `code !== 20000`」。

B2. `frontend-pc/src/pages/MerchantManagement.jsx`（仅 `handleSubmit`）：

- 引入 `isBusinessSuccess`（`../utils/responseCodes`）与 `pendingActivationNotice`（`../utils/deferredRoles`）。
- 失败判定改为 `if (!isBusinessSuccess(resp)) { … }`（分支体逐字保留：`isBusinessCorrectableConflict` → `setFormConflict(conflictText(...))`，否则 `message.error(resp.message || '操作失败')` + `return`）。
- 成功路径：`message.success(…)` 之后追加 `const notice = pendingActivationNotice(resp?.data); if (notice) message.info(notice);`；其余（`setFormConflict('')`、`setViewMode('detail')`、`fetchMerchants()`、`navigate('/merchants')`）顺序不变。
- **不修改**：`handleDelete` / `saveSettlement` 的成功判定（DELETE/PUT 成功码恒 `20000`，改动属无声语义变化，见 D5）、`catch` 分支、列表/详情/成员 Tabs、权限门控。

B3. `frontend-pc/tests/responseCodes-2841.test.mjs`（新增，`node --test`）：`isBusinessSuccess` 6 例 —— `{code:20000}`→true、`{code:20100}`→true、`{code:40900}`→false、`{code:40002}`→false、`{}`→false、`null`/`undefined`→false（且不得抛错）。

B4. `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`（新增，`node --test` 结构守卫，沿用 #2801 范式）：读取页面源码断言

- `WIRING_SUCCESS_GUARD=1`：`handleSubmit` 内使用 `isBusinessSuccess(resp)`（旧形态 `resp.code !== 20000` 在 `handleSubmit` 片段内出现 0 次）；
- `WIRING_INFO_NOTICE=1`：成功片段内出现 `pendingActivationNotice(` 且紧随其后（≤200 字符窗口）出现 `message.info(`；
- `WIRING_CONFLICT_KEPT=1`：`!isBusinessSuccess(resp)` 分支内仍调用 `setFormConflict(conflictText(`；
- `WIRING_SINGLE_SOURCE=1`：页面内 `deferred_roles` 字面量出现 0 次（单源约束：只经 `pendingActivationNotice`）；
- `WIRING_NAIVE_OLD_FORM_RED=1`：把「仅 `code !== 20000` 判失败、无 `message.info`」的旧形态片段喂给同一组守卫函数 → 全部判红（证明断言可证伪）。

B5. `scripts/verify-2841.sh`（新增，`r1`–`r6`，沿用 `scripts/verify-2735.sh` / `verify-2819.sh` 结构：`FIX_REF` 锚点 `^fix(issue-2841)`、provenance 首行、node 22 探测、重命令经 `heavy-run.sh`、base 红样树落 `$HOME/.cache/red-2841`）。

B6. 文档：

- `docs/spec/api/api.md` §1.3（统一响应格式）补「业务成功码」客户端口径（`20000` 查询/更新、`20100` 创建；客户端唯一谓词 `isBusinessSuccess`，禁止页面内联 `code !== 20000`；既有内联双码判定行为等价可逐步迁移）；
- `docs/spec/api/api.md` §12.3.1 补「客户端消费」说明（`20100` 视为成功、`data.deferred_roles` → `message.info`、`409/40900` 仍走表单内持久提示）；
- `docs/spec/ui/ui.md` §5 系统管理「商户管理」补「提交后续（#2841）」条目。

B7. 证据：按 `### Evidence Contract` 生成 `docs/evidence/2841/` 下 6 个文本产物 + `evidence.json` + `pre-ready-2841.json`。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 业务成功码判定纯函数 | `frontend-pc/src/utils/responseCodes.js`、`frontend-pc/tests/responseCodes-2841.test.mjs` | `bash scripts/verify-2841.sh r1` | 直接调用 `isBusinessSuccess`：20000 / 20100 / 40900 / 40002 / `{}` / null | Node 22（纯函数，无 DOM） | 6 例全绿、0 失败；null 与 `{}` 不抛错 | R1 |
| R2 商户创建页提交接线（成功码 + 顺延提示 + 冲突保留） | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` | `bash scripts/verify-2841.sh r2` | 静态结构断言：`handleSubmit` 判定式、成功片段、409 分支、旧形态复刻 | Node 22（`node --test` 结构断言；frontend-pc 无渲染运行器，见 D6） | `WIRING_SUCCESS_GUARD=1`、`WIRING_INFO_NOTICE=1`、`WIRING_CONFLICT_KEPT=1`、`WIRING_SINGLE_SOURCE=1`、`WIRING_NAIVE_OLD_FORM_RED=1`、`NODE_TEST_EXIT=0` | R2 |
| R3 既有 PC 用例回归（不修改既有用例） | `frontend-pc/tests/responseCodes-2841.test.mjs`（既有用例 = deferredRoles-2801 / deferredRolesWiring-2801 / siteConflict2581 / siteFormConflictWiring / formConflict，原样复跑） | `bash scripts/verify-2841.sh r3` | 5 个既有 `node --test` 文件 | Node 22 | `REGRESSION_EXIT=0`、`REGRESSION_OK=1`、`REGRESSION_FAILS=0` | R3 |
| R4 eslint + vite 生产构建 | `frontend-pc/src/pages/MerchantManagement.jsx`、`frontend-pc/src/utils/responseCodes.js` | `bash scripts/verify-2841.sh r4` | 改动文件 eslint（0 error）+ `npm run build` | Node 22 | `ESLINT_EXIT=0`、`BUILD_EXIT=0` | R4 |
| R5 base 树红绿实证 | `frontend-pc/tests/responseCodes-2841.test.mjs`、`frontend-pc/tests/merchantCreateSuccess-2841.test.mjs` | `bash scripts/verify-2841.sh r5` | `git archive BASE_REF` 检出 base 树后跑同一批用例；再与修后树对比 | Node 22（base 树 / 修后树对跑） | base 树必红（模块缺失 → 导入失败）；修后树 `GREEN_EXIT=0`；`BASE_OLD_FORM=1`（base 源码含 `resp.code !== 20000`）、`HEAD_OLD_FORM=0` | R5 |
| R6 契约固化（api.md §1.3/§12.3.1 + ui.md §5） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2841.sh r6` | 修后文档片段（awk 只截取相关小节） | 文档 | 含「客户端成功码 20000/20100」+ `isBusinessSuccess` 单一谓词 + `deferred_roles → message.info` + `409 表单内持久提示`；ui.md 含「提交后续（#2841）」 | R6 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 6 条响应字面量（`{code:20000}`、`{code:20100}`、`{code:40900}`、`{code:40002}`、`{}`、`null`） | `bash scripts/verify-2841.sh r1`（内部 `node --test frontend-pc/tests/responseCodes-2841.test.mjs`） | `docs/evidence/2841/R1-unit-predicate.txt` |
| R2 | 修后 `MerchantManagement.jsx` 源码 + 合成旧形态片段（仅 `resp.code !== 20000`） | `bash scripts/verify-2841.sh r2` | `docs/evidence/2841/R2-wiring.txt` |
| R3 | 5 个既有 `frontend-pc/tests/*.mjs` 原文（fixture 不变） | `bash scripts/verify-2841.sh r3` | `docs/evidence/2841/R3-regression.txt` |
| R4 | 修后树（`frontend-pc` 包，node 22） | `bash scripts/verify-2841.sh r4` | `docs/evidence/2841/R4-lint-build.txt` |
| R5 | `BASE_REF`（默认 `origin/develop` merge-base）整树 `git archive` + 新测试文件覆盖 | `bash scripts/verify-2841.sh r5` | `docs/evidence/2841/R5-redgreen.txt` |
| R6 | 修后 `docs/spec/api/api.md` §1.3 + §12.3.1、`docs/spec/ui/ui.md` 商户管理小节 | `bash scripts/verify-2841.sh r6` | `docs/evidence/2841/R6-docs.txt` |

### Assertions

- R1：`NODE_TEST_EXIT=0`、`UNIT_CASES=6`、`UNIT_PASS=6`、`UNIT_FAIL=0`、`UNIT_NULL_SAFE=1`。
- R2：`NODE_TEST_EXIT=0`、`WIRING_SUCCESS_GUARD=1`、`WIRING_INFO_NOTICE=1`、`WIRING_CONFLICT_KEPT=1`、`WIRING_SINGLE_SOURCE=1`、`WIRING_NAIVE_OLD_FORM_RED=1`。
- R3：`REGRESSION_EXIT=0`、`REGRESSION_OK=1`、`REGRESSION_FAILS=0`、`EXISTING_TESTS_UNCHANGED=1`。
- R4：`ESLINT_EXIT=0`、`ESLINT_ERRORS=0`、`BUILD_EXIT=0`。
- R5：`BASE_OLD_FORM=1`、`HEAD_OLD_FORM=0`、`RED_EXIT` 非 0、`RED_UNIT_IMPORT_FAILED=1`、`GREEN_EXIT=0`。
- R6：`DOCS_EXIT=0`、`API_CLIENT_SUCCESS_CODE=1`、`API_CLIENT_SINGLE_SOURCE=1`、`API_SITE_CLIENT_CONSUME=1`、`UI_MERCHANT_SUBMIT_SUCCESS=1`、`UI_MERCHANT_INFO_NOTICE=1`、`UI_MERCHANT_CONFLICT_KEPT=1`。
- 负例（必须判红，不得恒真）：`handleSubmit` 仍用 `resp.code !== 20000` → R2 的 `WIRING_SUCCESS_GUARD` / `WIRING_NAIVE_OLD_FORM_RED` 判红，R5 的 `HEAD_OLD_FORM` 不为 0；成功路径不消费 `deferred_roles` → R2 的 `WIRING_INFO_NOTICE` 判红；把顺延提示写成 `message.warning`/`message.error` → `WIRING_INFO_NOTICE` 判红；页面自写 `deferred_roles` 字面量 → `WIRING_SINGLE_SOURCE` 判红；409 分支被改成成功提示 → `WIRING_CONFLICT_KEPT` 判红；`isBusinessSuccess` 只认 20000 → R1 的 `UNIT_FAIL` 非零、R5 `GREEN_EXIT` 非零；改动既有 5 个既有用例以适配实现 → R3 的 `EXISTING_TESTS_UNCHANGED` 判红。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2841.sh r1 > docs/evidence/2841/R1-unit-predicate.txt` | `docs/evidence/2841/R1-unit-predicate.txt` | exit 0 且含 `NODE_TEST_EXIT=0` `UNIT_CASES=6` `UNIT_PASS=6` `UNIT_FAIL=0` `UNIT_NULL_SAFE=1` | PASS（5 项 token 全为期望值） | 只认 20000、`null` 抛错、用例数不足 → FAIL | dev |
| R2 | `bash scripts/verify-2841.sh r2 > docs/evidence/2841/R2-wiring.txt` | `docs/evidence/2841/R2-wiring.txt` | exit 0 且含 `NODE_TEST_EXIT=0` `WIRING_SUCCESS_GUARD=1` `WIRING_INFO_NOTICE=1` `WIRING_CONFLICT_KEPT=1` `WIRING_SINGLE_SOURCE=1` `WIRING_NAIVE_OLD_FORM_RED=1` | PASS（6 项 token 全为期望值） | 旧判定未移除 / 未消费顺延提示 / 提示用 warning/error / 页面自写 `deferred_roles` / 409 改成功 / 守卫不可证伪 → FAIL | dev |
| R3 | `bash scripts/verify-2841.sh r3 > docs/evidence/2841/R3-regression.txt` | `docs/evidence/2841/R3-regression.txt` | exit 0 且含 `REGRESSION_EXIT=0` `REGRESSION_OK=1` `REGRESSION_FAILS=0` `EXISTING_TESTS_UNCHANGED=1` | PASS（4 项 token 全为期望值） | 既有用例失败 / 既有用例被改动以迁就实现 → FAIL | dev |
| R4 | `bash scripts/verify-2841.sh r4 > docs/evidence/2841/R4-lint-build.txt` | `docs/evidence/2841/R4-lint-build.txt` | exit 0 且含 `ESLINT_EXIT=0` `ESLINT_ERRORS=0` `BUILD_EXIT=0` | PASS（3 项 token 全为期望值） | eslint error / vite 构建失败 → FAIL | dev |
| R5 | `bash scripts/verify-2841.sh r5 > docs/evidence/2841/R5-redgreen.txt` | `docs/evidence/2841/R5-redgreen.txt` | exit 0 且含 `BASE_OLD_FORM=1` `HEAD_OLD_FORM=0` `RED_UNIT_IMPORT_FAILED=1` `GREEN_EXIT=0`，且 `RED_EXIT` 非 0 | PASS（base 必红、修后必绿） | base 树也绿（断言未钉住缺陷）/ 修后树红 → FAIL | dev |
| R6 | `bash scripts/verify-2841.sh r6 > docs/evidence/2841/R6-docs.txt` | `docs/evidence/2841/R6-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `API_CLIENT_SUCCESS_CODE=1` `API_CLIENT_SINGLE_SOURCE=1` `API_SITE_CLIENT_CONSUME=1` `UI_MERCHANT_SUBMIT_SUCCESS=1` `UI_MERCHANT_INFO_NOTICE=1` `UI_MERCHANT_CONFLICT_KEPT=1` | PASS（7 项 token 全为期望值） | 契约未登记成功码口径 / 未写单一谓词 / ui.md 未登记提交后续 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2841.sh`（`r1`–`r6`；首行 provenance、`FIX_REF` 锚点（默认 `git log --grep="^fix(issue-2841)"`）、node 22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`lint`/`build` 经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、base 红样树落 `$HOME/.cache/red-2841`、`tmp/` 不作证据）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成。
- 逐条清单（全部位于 `docs/evidence/2841/`）：
  - `docs/evidence/2841/R1-unit-predicate.txt`
  - `docs/evidence/2841/R2-wiring.txt`
  - `docs/evidence/2841/R3-regression.txt`
  - `docs/evidence/2841/R4-lint-build.txt`
  - `docs/evidence/2841/R5-redgreen.txt`
  - `docs/evidence/2841/R6-docs.txt`
- 红样锚点：`BASE_REF`（默认 `origin/develop` 的 merge-base）整树 `git archive`；`BASE_OLD_FORM` = base 源码 `handleSubmit` 内存在 `resp.code !== 20000`（只作红绿对照，不复制旧实现进 `docs/`）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2841 --summary-file tmp/pre-ready-2841-summary.md --changed-files tmp/pre-ready-2841-changed.txt --evidence-file docs/evidence/2841/evidence.json --report docs/evidence/2841/pre-ready-2841.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 服务端成功码 = `backend/handlers/merchant.go:570`（`20100`）；传输层不归一（`frontend-pc/src/services/api.js:366-376`）；
  - 客户端成功码口径 = `docs/spec/api/api.md` §1.3（本单补写）；
  - 顺延提示唯一判定源 = `frontend-pc/src/utils/deferredRoles.js`（`pendingActivationNotice`，D2 单源约束，页面不得出现 `deferred_roles` 字面量）；
  - 冲突判定唯一 owner = `frontend-pc/src/utils/formConflict.js`（`isBusinessCorrectableConflict` / `conflictText`，本单不改）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -n "code !== 20000" frontend-pc/src/pages/MerchantManagement.jsx` → 修前 3 处（118 / 158 / 190），修后 2 处（仅 `handleDelete` / `saveSettlement`，D5 明确保留）；
  - `grep -rn "isBusinessSuccess" frontend-pc/src` → 修前 0，修后 = 定义 1 + 页面 1 + 测试 2；
  - `grep -n "pendingActivationNotice" frontend-pc/src/pages/MerchantManagement.jsx` → 修前 0，修后 1（消费 `resp?.data`）；
  - `grep -c "deferred_roles" frontend-pc/src/pages/MerchantManagement.jsx` → 必须为 0（修前修后一致，单源约束）；
  - `git diff --stat <fix>` 只应出现 B1–B6 七个文件 + `docs/evidence/2841/*`。
- **损坏输入拒绝规则（R1–R6 必须覆盖）**：
  - base 树跑 R1/R2 用例**不得**因路径/环境原因红（如 node 版本、模块解析）→ 红因必须是「模块缺失/旧形态」，故 R5 单独记录 `RED_UNIT_IMPORT_FAILED=1` 与 `BASE_OLD_FORM=1`；
  - 回归集合匹配到 0 个用例（文件名写错）→ `REGRESSION_OK` 判红（禁止以 exit 0 冒充全绿）；
  - `npm run build` 缺失或 node_modules 未安装 → `BUILD_EXIT` 非 0 判红（不得跳过该行）；
  - 结构断言的锚点串变更（重命名函数）时守卫必须判红而不是静默跳过（每条断言前 `assert.notEqual(anchor, -1, …)`）。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无渲染运行器（无 vitest/jsdom/@testing-library）→ 无法用 `render(` 证明「真实点击后不弹 error」；R2 的接线与「旧形态必红」承担结构证据，最终真机/浏览器回评属部署侧 Follow-Up（D7）；
  - 静态守卫只能证明**接线存在**，不能证明 antd `message.info` 的视觉呈现；因此 R1（纯函数）+ R2（接线）+ R5（红绿）三者互补，不得只交其一；
  - `npm run build`（vite）是重命令，必须经 `heavy-run.sh` 取锁，且不得与 `/work` 其它重命令并行。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 修前端、**不改后端**成功码：`20100` 是仓内创建类端点统一契约（14 个 handler），改后端会让契约分叉并破坏既有按 `20100` 判定的调用点 | 本计划锁定 |
| D2 | 成功码判定收敛为单一谓词 `isBusinessSuccess(resp)`（`frontend-pc/src/utils/responseCodes.js`），页面禁止内联 `code !== 20000`；既有 20+ 处内联双码判定行为等价，**不在本单迁移**（非缺陷，迁移属机械重构） | 本计划锁定 |
| D3 | 顺延提示只经 `pendingActivationNotice(resp?.data)`（`message.info`），页面不得出现 `deferred_roles` 字面量，也不得改 `PENDING_ACTIVATION_NOTICE` 文案 | 本计划锁定 |
| D4 | 409 重名路径保持 `setFormConflict` + `FormConflictAlert` 持久提示，不得变成成功提示（#2489/#2581 口径不回退） | 本计划锁定 |
| D5 | 同文件 `handleDelete`（DELETE）与 `saveSettlement`（PUT）的成功码恒 `20000`，**不改为** `isBusinessSuccess`（避免无声语义变化；如后续端点改码另行处理） | 本计划锁定 |
| D6 | `frontend-pc` 无渲染测试运行器 → R2 采用结构断言（`evidence_type: static`），经 Architect/Owner 豁免，与 #2801 D6 同口径 | 本计划锁定 |
| D7 | 真机/浏览器回评（点「创建商户」→ 不弹「操作失败」、进详情、看到 info 提示）属部署侧：收口时创建 `[Ops-Followup of #2841]`（`waitForConfirm`，无 `status:*`），**不作为合同行** | Architect / ops |
| D8 | 既有 5 个 PC 用例（deferredRoles-2801 / deferredRolesWiring-2801 / siteConflict2581 / siteFormConflictWiring / formConflict）**不修改**，仅复跑 | 本计划锁定 |
| D9 | 证据行 R1–R6 全部由 `scripts/verify-2841.sh` 生成；`tmp/` 不作证据 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `node --test` 纯函数矩阵（6 例，含 null 安全） |
| R2 | static | `node --test` 结构守卫（`frontend-pc` 无渲染运行器，D6 Owner 豁免）+ 旧形态自证伪 |
| R3 | unit | 既有 5 个 PC 用例复跑（原样，不修改） |
| R4 | build | `npx eslint`（0 error）+ `npm run build`（vite 生产构建） |
| R5 | test | base 树（`git archive`）与修后树对跑（红绿实证） |
| R6 | doc | api.md §1.3/§12.3.1 + ui.md §5 契约断言 |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 前后端契约错位 | 后端 `20100` 与前端 `!== 20000` 各自「看起来对」，组合起来即假失败 | R1 钉死 20000/20100 双码；R5 base 树必红 |
| 只修调用点、不收口判定 | 仓内 20+ 处内联双码判定说明这是**口径**问题，不是单页笔误 | D2 收敛为 `isBusinessSuccess` 单一谓词；api.md §1.3 固化 |
| 修一处漏同类 | 同文件还有两处 `code !== 20000`（DELETE/PUT） | D5 显式判定「成功码恒 20000，不属缺陷」并写入 `### 背景与现状核对` 第 8 条，避免误改 |
| 业务闭环缺失 | #2819 把 `deferred_roles` 写进响应，PC 未消费 → 顺延对平台管理员不可见 | B2 消费 `pendingActivationNotice` + `message.info`；R2 `WIRING_INFO_NOTICE=1` |
| 静默/误报等级错配 | 顺延不是失败，用 warning/error 会造成新的假告警 | D3 只走 `message.info`；负例断言 warning/error 判红 |
| 单源被破坏 | 页面自判 `deferred_roles` 会让 #2801 的单源约束失效 | R2 `WIRING_SINGLE_SOURCE=1`（页面 0 字面量） |
| 用测试迁就实现 | 改既有断言最易假绿 | D8 + R3 `EXISTING_TESTS_UNCHANGED=1` |
| 只测 happy path | 无负例无法证明守卫有效 | R2 `WIRING_NAIVE_OLD_FORM_RED=1` + R5 红绿 |
| 假证据（只交静态） | PC 无渲染器，容易退化成「grep 到字符串就算过」 | R1 纯函数可执行断言 + R2 结构 + R5 红绿 + D7 部署侧回评，四者互补 |
| 契约滞后 | api.md §12.3.1 只写了 `20100` 响应，未写「客户端必须当成功」，ui.md 未登记提交后续 | B6 + R6 七个 token |

### 既有断言/夹具变更清单（语义变更必备）

| 位置 | 旧期望/旧输入 | 新期望/新输入 | 理由 |
|---|---|---|---|
| `frontend-pc/src/pages/MerchantManagement.jsx:190`（`handleSubmit` 判定） | `resp.code !== 20000` → 20100 判失败 | `!isBusinessSuccess(resp)` → 20100 判成功 | 本单语义变更点（AC①） |
| `frontend-pc/src/pages/MerchantManagement.jsx:194-199`（成功路径） | 只 `message.success` + 导航 | 追加 `pendingActivationNotice(resp?.data)` → `message.info` | 本单语义变更点（AC②） |
| `frontend-pc/tests/deferredRoles-2801.test.mjs` / `deferredRolesWiring-2801.test.mjs` / `siteConflict2581.test.mjs` / `siteFormConflictWiring.test.mjs` / `formConflict.test.mjs` | 既有断言 | **保持原样并继续通过** | 本单不触碰其语义（`pendingActivationNotice` 行为与冲突判定不变） |

### Out of Scope

- 后端创建类端点成功码统一（D1 明确不改；如需改码，另立 API 契约 Issue）。
- 既有 20+ 处内联 `code === 20000 || code === 20100` 调用点的机械迁移（行为等价，非缺陷）。
- `handleDelete` / `saveSettlement` 的成功判定（D5）。
- 商户创建表单字段/校验/权限门控/成员 Tabs/详情页（`#2546` 口径不动）。
- `docs/en/ui.md` 同步：该英文文档为早期浓缩版（仍写已废弃的 `project_admin`），不含 §5 系统管理小节，本单只维护中文权威 UI 契约。
- 真机/浏览器回评（部署侧 Follow-Up，D7）。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 1 个实现文件（`MerchantManagement.jsx`，单函数）+ 1 个新纯函数模块 + 2 个测试文件 + 1 个证据脚本 + 2 份文档 + 6 条证据行；无接口/数据/迁移变更；无跨仓阻塞
- Confidence: high

### Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` §1.3 统一响应格式 | 只给 `20000` 成功示例与错误族口径；**未写创建类 `20100` 与客户端成功判定** | 追加「业务成功码」段：查询/更新=`20000`、创建=`20100`；客户端判定必须兼容两者，PC 唯一谓词 `isBusinessSuccess(resp)`（`frontend-pc/src/utils/responseCodes.js`）；禁止页面内联 `code !== 20000`；既有内联双码判定行为等价 | 缺陷根因是「契约未写清成功码集合」，导致页面按单码判定；不固化则下一个创建类页面会复现 |
| `docs/spec/api/api.md` §12.3.1 创建商户 | 响应示例已含 `20100` 与 `data.deferred_roles`，但未写客户端如何消费 | 追加「客户端消费」说明：`20100` 视为成功（进入详情 + 刷新列表）；`data.deferred_roles` 非空 → `message.info`（`pendingActivationNotice` 单源，不得 warning/error）；`409/40900` 仍走表单内持久提示 | 与 #2819 后端契约闭环，明确前端义务 |
| `docs/spec/ui/ui.md` §5 系统管理「商户管理 (`/merchants`)」 | 只描述表单字段/商户类型/Tabs/权限，**未登记提交后续**（成功码、提示、冲突） | 追加「提交后续（#2841）」条目：成功判定兼容 `20000`/`20100`；成功 → success 提示 + 进入详情 + 刷新列表 + 路由到 `/merchants`；`deferred_roles` → info 提示「已添加，激活后自动分配权限」；`409/40900` → 表单内 `FormConflictAlert` | 同仓已对成员创建登记同款口径（§成员管理「提交后续」），商户创建缺失导致实现漂移 |

### Files（变更文件清单）

- `frontend-pc/src/utils/responseCodes.js`
- `frontend-pc/src/pages/MerchantManagement.jsx`
- `frontend-pc/tests/responseCodes-2841.test.mjs`
- `frontend-pc/tests/merchantCreateSuccess-2841.test.mjs`
- `scripts/verify-2841.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2841/plan.md`
- `docs/evidence/2841/R1-unit-predicate.txt`
- `docs/evidence/2841/R2-wiring.txt`
- `docs/evidence/2841/R3-regression.txt`
- `docs/evidence/2841/R4-lint-build.txt`
- `docs/evidence/2841/R5-redgreen.txt`
- `docs/evidence/2841/R6-docs.txt`
- `docs/evidence/2841/evidence.json`
- `docs/evidence/2841/pre-ready-2841.json`

Model: DeepSeek V4.1 Flash 1017


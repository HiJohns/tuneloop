## Accepted Plan — #2732 [Bug] PC 登录失败页全中文 + 文案单一出口

Tags: bug, code:frontend, code:test, code:doc

> **Architect 裁定摘要**：缺陷不是「漏翻译一句话」，而是**页面 chrome 与失败提示两个文案出口并存**——`App.jsx` 硬编码英文标题/按钮/开发者提示，`authCallbackFailure.js` 给中文 message/hint，两者同屏渲染即中英混排。因此本单不逐个替换字符串，而是**把失败页用户可见文案收拢为单一 owner**（`CALLBACK_FAILURE_COPY` + 同模块的 query 错误/缺码描述），页面只消费常量，并对「页面不得出现 ASCII 英文词」建立可证伪的机器断言（含修前文本注入负例）。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 失败页 chrome 硬编码英文 3 处 | `frontend-pc/src/App.jsx:1005`（`Authentication Error`）、`:1010`（`Check browser console (F12) for debug details`）、`:1012`（`Retry Login`） |
| 2 | 同屏中文 hint 来自另一出口 | `frontend-pc/src/services/authCallbackFailure.js:16`（`ORG_CONTEXT_MISSING_HINT`，由 #2708 引入）→ `App.jsx:1008` 渲染 → 一屏两套语言 |
| 3 | `?error=<code>` 分支直出英文技术串 | `App.jsx:877` ``setErrorMsg(`OAuth 错误: ${error}`)`` → 用户看到 `OAuth 错误: access_denied` |
| 4 | 缺授权码分支文案独立于 copy owner | `App.jsx:887` ``setErrorMsg('缺少授权码')``（中文，但与其余分支不同源） |
| 5 | 网络错误兜底文案不在 copy owner | `App.jsx:984` `userFacingErrorMessage(error, '认证失败')`；`apiError.js:66-72` 对浏览器 `TypeError('Failed to fetch')` 一律回落该 fallback |
| 6 | 全仓仅这 3 处英文（无其他命中） | `grep -rn "Retry Login\|Authentication Error\|Check browser console" frontend-pc/src` → 仅 `App.jsx:1005/1010/1012` |
| 7 | 无既有断言锁定英文 → 断言翻转清单为空 | `grep -rn "Retry Login\|Authentication Error\|Check browser console" frontend-pc/tests` → 0 命中；`authCallbackFailure.test.mjs` 断言的是 message/hint，不涉 chrome |
| 8 | 前端无组件测试运行器 | `frontend-pc/package.json` 无 vitest/@testing-library/jsdom → UI 证据沿用 **static + Owner 豁免**惯例（#2708 D10 / #2577 D9 / #2528、#2526 D6） |
| 9 | api.md 已写 50202 的 PC 处置，但未写页面 chrome 口径 | `docs/spec/api/api.md:238-241` 只约束 message/hint 与「不得退化成认证失败」，未约束标题/按钮语言与开发者提示外溢 |
| 10 | 文案盘点表由脚本逐字节重建 | `docs/ops/i18n-inventory.md` 头部声明「禁止手改」，`scripts/i18n-inventory-build.mjs` 重建 → 本单不手改（见 Out of Scope） |
| 11 | DevTools 诊断信息在失败路径已有独立出口 | `App.jsx:930`（`exchange rejected`）、`:978`（`no access_token`）、`:982`（`exchange FAILED`）均为 `console.error` → 删除页面上的 F12 提示不会丢诊断能力 |

**结论**：用户可见缺陷 = 登录失败页「英文标题 + 中文提示」混排且把排查责任推给终端用户。可交付修复 = ① 文案收拢为单一 owner（页面零内联文案）；② 三类失败原因（`ORG_CONTEXT_MISSING` / token exchange / network）一律中文标题 + 中文说明；③ 开发者提示只留 console；④ 用「页面片段零 ASCII 英文词」+「修前文本注入必须变红」的断言把复发堵死。

### 变更点

B1. `frontend-pc/src/services/authCallbackFailure.js` 成为**失败页用户可见文案的唯一 owner**（不改变 #2708 的 `describeCallbackFailure` 返回值语义，只新增 chrome 文案与两个描述函数）：

```js
// 页面 chrome（标题 / 重试按钮 / 常驻说明 / 网络错误兜底）——禁止在 App.jsx 内联任何用户可见文案。
export const CALLBACK_FAILURE_COPY = {
  title: '登录失败',
  retryLabel: '重新登录',
  guidance: '请稍后重试；若仍失败，请联系平台管理员',
  fallbackMessage: '登录失败，请重新登录',
}

// OAuth 授权端点回跳 ?error=<code> 的中文说明（原实现把 ASCII 错误码直接拼进页面）。
export const OAUTH_ERROR_FALLBACK = '登录未完成，请重新登录'
export function describeOAuthErrorParam(errorCode) { /* → { code, message, hint }，未知码落 OAUTH_ERROR_FALLBACK */ }

// 回调缺少 code（`?error` 与 `code` 皆缺）。
export const MISSING_CODE_MESSAGE = '未收到登录授权码，请重新登录'
```

- `access_denied` / `invalid_request` / `invalid_scope` / `unauthorized_client` / `server_error` / `temporarily_unavailable` 给出固定中文说明（与 `pages/Login/index.tsx:66` 的「登录失败，请重试」同语义域，不新增英文出口）；
- 现有 `describeCallbackFailure` 契约（50202 message+hint、损坏体降级、ASCII 技术串落中文兜底）**保持不变**，只复用 `CALLBACK_FAILURE_COPY.fallbackMessage` 作为调用点兜底。

B2. `frontend-pc/src/App.jsx` 的 `OAuthCallback` 全部文案改为**只消费 copy owner**：

- `:877` → `describeOAuthErrorParam(error)` 的 `message`/`hint`，原始 `error` 码进 `console.debug`（不进页面）；
- `:887` → `MISSING_CODE_MESSAGE`；
- `:984` → `userFacingErrorMessage(error, CALLBACK_FAILURE_COPY.fallbackMessage)`；
- 失败视图（`:994-1016`）：`<h2>{CALLBACK_FAILURE_COPY.title}</h2>`、常驻说明 `<p>{CALLBACK_FAILURE_COPY.guidance}</p>`、按钮 `{CALLBACK_FAILURE_COPY.retryLabel}`；**删除** `Check browser console (F12) for debug details` 这一行（技术细节保留在既有 `console.error`，事实 11）；
- 成功路径、`relogin` 分支、`post_auth_redirect`、重试按钮 `onClick` 行为**全部不变**。

B3. 新增 `frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`（`node --test`，纯函数 + 源码结构断言）：

- 文案中文性：`CALLBACK_FAILURE_COPY` 四字段、`describeOAuthErrorParam` 各码、`MISSING_CODE_MESSAGE` 均满足「零 `[A-Za-z]{4,}` 英文词」（`JWT`/`F12` 类白名单本单不需要，改动后无 ASCII 片语）；
- 三类失败原因：50202（含后端 message 缺失兜底）、token exchange `50015` 中文透传、网络 `TypeError('Failed to fetch')` → `fallbackMessage`；
- query 错误码：`access_denied` → 中文且**不含** `access_denied` 字面；
- 接线结构断言：从 `App.jsx` 截取 `if (errorMsg) {` 到 `if (loading) {` 之间的**失败视图片段**（不做全文件 grep），断言 ① 三处文案来自 copy owner；② 片段零 ASCII 英文词；③ 无 `Check browser console`/`F12` 提示；④ `[CALLBACK DEBUG]` 的 `console.error` 仍在；
- **红绿可证伪**：内联**修前片段**（`Authentication Error` / `Check browser console (F12) for debug details` / `Retry Login`）跑同一套断言 → 必须判红（`PRE_FIX_RED=1`），证明守卫不是恒真。

B4. 新增 `scripts/verify-2732.sh`（`r1`–`r4`，沿用 `scripts/verify-2700.sh`/`verify-2729.sh` 结构：首行 provenance、node v22 探测、重命令经 `heavy-run.sh`、`FIX_REF` 锚定 fix commit、`tmp/` 仅作注入夹具不作证据）：

- `r1`：`node --test frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs` + token 汇总 → `docs/evidence/2732/R1-copy-unit.txt`；
- `r2`：失败视图接线静态断言（截取片段）+ 修前片段注入复跑（`tmp/verify-2732-inject/app-raw.jsx`）→ `docs/evidence/2732/R2-wiring-static.txt`；
- `r3`：`npx eslint`（改动文件）+ `npm run build`（经 `heavy-run.sh`）+ 既有 `authCallbackFailure.test.mjs` 回归 → `docs/evidence/2732/R3-build-lint.txt`；
- `r4`：`docs/spec/api/api.md` 口径断言（页面 chrome 全中文 / 开发者提示不外溢 / 文案单一 owner）→ `docs/evidence/2732/R4-docs.txt`。

B5. `docs/spec/api/api.md`（50202 PC 处置段落）追加失败页文案口径：[Core Update Required]：

- 标题/重试/常驻说明/网络兜底由 `frontend-pc/src/services/authCallbackFailure.js` 的 `CALLBACK_FAILURE_COPY` 单一 owner 提供，页面不得内联用户可见文案；
- 失败页禁止出现英文标题、英文按钮与「查看控制台」式开发者提示；技术细节只走 `console`；
- `?error=<code>` 必须映射为固定中文说明，ASCII 错误码不得出现在页面上。

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | `:238-241` 已写 50202 的 PC 处置（message + hint、损坏体降级、不得退化成「认证失败」），但未约束页面 chrome 语言与文案 owner | 追加「失败页文案口径」：`CALLBACK_FAILURE_COPY` 单一 owner（title/retryLabel/guidance/fallbackMessage）、失败页禁止英文 chrome 与开发者提示、`?error=<code>` 必须映射中文 | 事实 1/3/9：文档只约束了 message/hint，实现里另有 3 处英文 chrome 与 ASCII 错误码直出 → 契约缺一段，缺陷得以存在 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 文案单一 owner：失败页全部用户可见文案中文，覆盖三类失败原因 | `frontend-pc/src/services/authCallbackFailure.js`、`frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs` | `bash scripts/verify-2732.sh r1` | 纯函数 fixture：50202（有/无后端 message）、50015、`TypeError('Failed to fetch')`、`access_denied`、未知 error 码、缺 code | PC | 显示文案 = `CALLBACK_FAILURE_COPY`（标题「登录失败」/按钮「重新登录」/说明「请稍后重试；若仍失败，请联系平台管理员」）；三类失败原因均为中文；`access_denied` 页面文案不含 ASCII 错误码；网络错误落 `fallbackMessage`；修前片段在同一断言下判红（`PRE_FIX_RED=1`） | R1 |
| R2 失败视图接线：App.jsx 只消费 copy owner，页面零英文词，开发者提示不外溢 | `frontend-pc/src/App.jsx` | `bash scripts/verify-2732.sh r2` | 修后工作树（失败视图片段） | PC | 片段内标题/说明/按钮三处均取自 `CALLBACK_FAILURE_COPY`；片段零 `[A-Za-z]{4,}` 英文词；无 `Check browser console`/`F12` 字样；`[CALLBACK DEBUG]` 的 `console.error` 仍在；修前片段注入复跑必须变红 | R2 |
| R3 构建与静态门：改动文件 ESLint 0 error，PC 构建 0 退出，#2708 回调单测不回归 | `frontend-pc/src/App.jsx`、`frontend-pc/src/services/authCallbackFailure.js`、`frontend-pc/tests/authCallbackFailure.test.mjs` | `bash scripts/verify-2732.sh r3` | 修后工作树（node_modules 已装） | PC | `npx eslint` exit 0（0 error）；`npm run build` exit 0；`authCallbackFailure.test.mjs` 0 fail | R3 |
| R4 文档口径：api.md 记录文案单一 owner 与英文 chrome 禁令 | `docs/spec/api/api.md` | `bash scripts/verify-2732.sh r4` | 修后文档 | 文档 | 出现 `CALLBACK_FAILURE_COPY` 与「登录失败」「重新登录」；写明禁止英文 chrome / 开发者提示 / ASCII 错误码外溢；`?error` 映射要求成文 | R4 |

### G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | `describeCallbackFailure(502,{code:50202})`、`describeCallbackFailure(502,{code:50202,message:'login context missing'})`、`describeCallbackFailure(500,{code:50015,message:'身份服务配置异常，请联系平台管理员处理'})`、`userFacingErrorMessage(new TypeError('Failed to fetch'), CALLBACK_FAILURE_COPY.fallbackMessage)`、`describeOAuthErrorParam('access_denied')`、`describeOAuthErrorParam('weird_code')`、`MISSING_CODE_MESSAGE`、修前 JSX 片段常量 | `node --test frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`（包装于 `scripts/verify-2732.sh r1`） | `docs/evidence/2732/R1-copy-unit.txt` |
| R2 | `frontend-pc/src/App.jsx` 的失败视图片段（`if (errorMsg) {` … `if (loading) {`）+ `tmp/verify-2732-inject/app-raw.jsx`（修前片段注入） | `bash scripts/verify-2732.sh r2` | `docs/evidence/2732/R2-wiring-static.txt` |
| R3 | 修后工作树 + 已装 `frontend-pc/node_modules` | `bash scripts/verify-2732.sh r3` | `docs/evidence/2732/R3-build-lint.txt` |
| R4 | 修后 `docs/spec/api/api.md` 50202 段落 | `bash scripts/verify-2732.sh r4` | `docs/evidence/2732/R4-docs.txt` |

### Assertions

- R1：`COPY_TEST_EXIT=0`、`TITLE_CHINESE=1`、`RETRY_CHINESE=1`、`GUIDANCE_CHINESE=1`、`NO_ENGLISH_CHROME=1`、`CASE_ORG_CONTEXT_MISSING=1`、`CASE_TOKEN_EXCHANGE=1`、`CASE_NETWORK_FALLBACK=1`、`CASE_QUERY_ERROR_MAPPED=1`、`CASE_MISSING_CODE=1`、`PRE_FIX_RED=1`。
- R2：`WIRING_EXIT=0`、`APP_TITLE_FROM_COPY=1`、`APP_RETRY_FROM_COPY=1`、`APP_GUIDANCE_FROM_COPY=1`、`APP_BLOCK_NO_ENGLISH=1`、`APP_NO_CONSOLE_HINT=1`、`APP_KEEPS_CONSOLE_DIAG=1`、`INJECT_RAW_DETECTED=1`、`STATIC_INJECT_RED=1`。
- R3：`LINT_EXIT=0`、`PC_BUILD=0`、`COPY_TEST_EXIT=0`、`EXISTING_CALLBACK_TEST_EXIT=0`。
- R4：`DOCS_EXIT=0`、`API_COPY_OWNER_DOC=1`、`API_NO_ENGLISH_CHROME=1`、`API_QUERY_ERROR_DOC=1`。
- 负例（必须判红，不得恒真）：R1 的修前片段在「零英文词」断言下必须命中英文（`PRE_FIX_RED=1`）；R2 的注入片段必须被识别为英文（`INJECT_RAW_DETECTED=1`）；R4 对「页面 chrome 允许英文」这类反向表述必须判红（缺失任一 token 即 `DOCS_EXIT` 非 0）。
- provenance：每个 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，其后 `# tree=<HEAD sha>`。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2732.sh r1 > docs/evidence/2732/R1-copy-unit.txt` | `docs/evidence/2732/R1-copy-unit.txt` | exit 0 且含 `COPY_TEST_EXIT=0` `TITLE_CHINESE=1` `RETRY_CHINESE=1` `GUIDANCE_CHINESE=1` `NO_ENGLISH_CHROME=1` `CASE_ORG_CONTEXT_MISSING=1` `CASE_TOKEN_EXCHANGE=1` `CASE_NETWORK_FALLBACK=1` `CASE_QUERY_ERROR_MAPPED=1` `CASE_MISSING_CODE=1` `PRE_FIX_RED=1` | PASS（11 项 token 全为期望值） | 任一文案含 `[A-Za-z]{4,}` 英文词、`access_denied` 字面出现在页面文案、网络错误未落 `fallbackMessage`、修前片段未判红（`PRE_FIX_RED=0`）→ FAIL | dev |
| R2 | `bash scripts/verify-2732.sh r2 > docs/evidence/2732/R2-wiring-static.txt` | `docs/evidence/2732/R2-wiring-static.txt` | exit 0 且含 `WIRING_EXIT=0` `APP_TITLE_FROM_COPY=1` `APP_RETRY_FROM_COPY=1` `APP_GUIDANCE_FROM_COPY=1` `APP_BLOCK_NO_ENGLISH=1` `APP_NO_CONSOLE_HINT=1` `APP_KEEPS_CONSOLE_DIAG=1` `INJECT_RAW_DETECTED=1` `STATIC_INJECT_RED=1` | PASS（9 项 token 全为期望值） | 失败视图仍有内联英文标题/按钮、仍有 `Check browser console`/`F12`、`console.error` 诊断被一并删除、注入片段未被识别 → FAIL | dev |
| R3 | `bash scripts/verify-2732.sh r3 > docs/evidence/2732/R3-build-lint.txt` | `docs/evidence/2732/R3-build-lint.txt` | exit 0 且含 `LINT_EXIT=0` `PC_BUILD=0` `COPY_TEST_EXIT=0` `EXISTING_CALLBACK_TEST_EXIT=0` | PASS（4 项 token 全为期望值） | 任一非 0（ESLint error / 构建失败 / 既有 #2708 回调单测回归）→ FAIL | dev |
| R4 | `bash scripts/verify-2732.sh r4 > docs/evidence/2732/R4-docs.txt` | `docs/evidence/2732/R4-docs.txt` | exit 0 且含 `DOCS_EXIT=0` `API_COPY_OWNER_DOC=1` `API_NO_ENGLISH_CHROME=1` `API_QUERY_ERROR_DOC=1` | PASS（4 项 token 全为期望值） | api.md 未写单一 owner、仍允许英文 chrome、未约束 `?error` 映射 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2732.sh`（`r1`–`r4`；沿用 `scripts/verify-2700.sh` / `verify-2729.sh` 结构：首行 provenance、node v22 探测（`$HOME/.nvm/versions/node/v22.*`，缺失记 `RISK:no-node-v22` 并非 0 退出）、`FIX_REF` 可覆盖锚点、重命令经 `~/.config/opencode/scripts/heavy-run.sh` 取锁）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2732)"`）。
- 逐条清单（全部位于 `docs/evidence/2732/`）：
  - `docs/evidence/2732/R1-copy-unit.txt`
  - `docs/evidence/2732/R2-wiring-static.txt`
  - `docs/evidence/2732/R3-build-lint.txt`
  - `docs/evidence/2732/R4-docs.txt`
- 修前片段注入夹具：`tmp/verify-2732-inject/app-raw.jsx`（仅用于证明断言可证伪，**不作为证据**；证据 token 写入 `docs/evidence/2732/R2-wiring-static.txt`）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2732 --summary-file tmp/pre-ready-2732-summary.md --changed-files tmp/pre-ready-2732-changed.txt --evidence-file docs/evidence/2732/evidence.json --report docs/evidence/2732/pre-ready-2732.json`

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 用户可见文案 = `frontend-pc/src/services/authCallbackFailure.js`（`CALLBACK_FAILURE_COPY` / `describeCallbackFailure` / `describeOAuthErrorParam` / `MISSING_CODE_MESSAGE`）；
  - 页面渲染 = `frontend-pc/src/App.jsx:OAuthCallback` 失败视图（唯一生效路由 `/callback`，`docs/spec/ui/ui.md:3869`）；
  - 契约 = `docs/spec/api/api.md:238-241`（50202 的 PC 处置）+ 本单追加的失败页文案口径；
  - 诊断出口 = `App.jsx:930/978/982` 的 `console.error`（页面不展示，DevTools 可见）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -n "Authentication Error\|Check browser console\|Retry Login" frontend-pc/src/App.jsx` → 修前 3 命中、修后 0 命中；
  - `grep -n "OAuth 错误" frontend-pc/src/App.jsx` → 修前存在、修后 0 命中；
  - `grep -n "userFacingErrorMessage(error, '认证失败')" frontend-pc/src/App.jsx` → 修前命中、修后由 `CALLBACK_FAILURE_COPY.fallbackMessage` 取代（**1 处用户可见文案变更，需在本清单显式记录**，非静默改文案）；
  - `grep -rn "CALLBACK_FAILURE_COPY" frontend-pc/src` → 修前 0 命中、修后仅 `authCallbackFailure.js` 定义 + `App.jsx` 消费。
- **损坏输入拒绝规则（R1 fixture 必须覆盖）**：`payload` 为 `null`/HTML 串/数组、`code` 缺失或非数字、`message` 为空 → 仍必须给出中文可见文案且不抛二次异常；`describeOAuthErrorParam` 收到非字符串/空串/未知码 → 落 `OAUTH_ERROR_FALLBACK`，不得把入参拼进页面。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无 jsdom/@testing-library/vitest → R1/R2 的 UI 证据是**纯函数单测 + 失败视图片段结构断言**（`evidence_type: static` + Owner 豁免，见 D6）；真实浏览器渲染截图归部署侧（D9）；
  - `node` 不在默认 PATH（本机 nvm）→ `verify-2732.sh` 自行探测 v22；缺失则 `RISK:no-node-v22` 且非 0 退出，禁止静默跳过；
  - `npm run build` 为重命令 → 必须经 `heavy-run.sh`；`node --test`/`npx eslint` 为轻命令直跑；
  - 干净 worktree 无 `node_modules` → 复用主工作树（`git rev-parse --path-format=absolute --git-common-dir` 的父目录）或 `npm ci`。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 文案唯一 owner = `frontend-pc/src/services/authCallbackFailure.js`；`App.jsx` 失败视图**禁止内联任何用户可见文案**（含标题/按钮/常驻说明/网络兜底） | 本计划锁定 |
| D2 | `describeCallbackFailure` 的既有契约（50202 message+hint、损坏体降级、ASCII 落中文兜底）**不变**；本单只新增 chrome 文案与 `describeOAuthErrorParam`/`MISSING_CODE_MESSAGE` | 本计划锁定 |
| D3 | 「页面不展示开发者提示」= 删除 `Check browser console (F12) for debug details` 一行；**不得**删除 `console.error` 诊断（事实 11），技术细节改由 console 承担 | 本计划锁定 |
| D4 | `?error=<code>` 分支必须经 `describeOAuthErrorParam` 映射为中文；未知码落 `OAUTH_ERROR_FALLBACK`，ASCII 错误码只进 `console.debug` | 本计划锁定 |
| D5 | 既有断言翻转清单 = **0 条**（`frontend-pc/tests` 无英文 chrome 断言）；唯一用户可见文案变更为 `认证失败` → `登录失败，请重新登录`（网络错误兜底），已在 Input Truth 登记，非静默变更 | 本计划锁定 |
| D6 | R1/R2 的 UI 证据形态 = 纯函数单测 + 失败视图片段结构断言（`evidence_type: static`，**Owner 豁免**沿用 #2708 D10 / #2577 D9 / #2528、#2526 D6）；真实浏览器渲染与真机复验归部署侧 | Architect |
| D7 | `docs/ops/i18n-inventory.md/csv` 由 `scripts/i18n-inventory-build.mjs` 逐字节重建，本单**不手改**；行号漂移由下一次盘点任务收敛（Out of Scope） | 本计划锁定 |
| D8 | `docs/topics/iam/iam-notes.md:200` 的 `Authentication Error / 认证失败` 是 2026-11-30 事故**历史留痕**，保持原文（不追改历史记录） | 本计划锁定 |
| D9 | 预生产/生产真实浏览器复验（多组织账号登录失败页实际渲染）属部署侧，收口时按需创建 `[Ops-Followup of #2732]`（`waitForConfirm`，无 `status:*`），**不作为合同行** | Architect / ops |
| D10 | 证据行 R1–R4 全部由 `scripts/verify-2732.sh` 生成；重命令经 `heavy-run.sh`；`tmp/` 仅作注入夹具，不作证据 | 本计划锁定 |
| D11 | 全量回归由 pre-ready P5 baseline 差分与批次 gate 承担；合同行只做定向单测 + 构建 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 纯函数单测（页面文案 owner）+ 修前片段红绿（UI static exemption，Owner 豁免见 D6） |
| R2 | static | `App.jsx` 失败视图片段结构断言 + 修前片段注入负例（UI static exemption，Owner 豁免见 D6） |
| R3 | build | ESLint + PC 构建（`heavy-run.sh`）+ 既有回调单测回归 |
| R4 | doc | `docs/spec/api/api.md` 文案口径断言 |

### Out of Scope

- H5 / 小程序登录失败页文案（`frontend-mobile` 独立实现，本单不涉及）。
- 后端 50202 语义与 `authCallbackFailure` 的 message/hint 契约（#2708 已交付，保持）。
- 登录页 `frontend-pc/src/pages/Login/index.tsx` 的 `access_denied` 提示（已是中文「登录失败，请重试」）。
- 删除死代码 `frontend-pc/src/pages/AuthCallback/index.tsx`（#2708 D7 已裁定另立清理单）。
- `docs/ops/i18n-inventory.md` / `docs/ops/i18n-inventory.csv` 重生成（D7：生成器 owner）。
- `docs/topics/iam/iam-notes.md` 历史事故留痕改写（D8）。
- 引入 i18n 框架（`t()`/多语言切换）：本单只做中文口径收敛，不建设 i18n 基础设施。
- 预生产真机/浏览器渲染复验与截图（D9，部署侧）。
- 全量回归套件（D11，由 P5 baseline 差分与批次 gate 承担）。

### Dependencies

- 无仓库内前置 Issue；本单复用既有 50202 回调契约，不等待任何未合入的依赖。

### Workload

- Size: S
- Basis: 3 个实现文件（`authCallbackFailure.js` 文案 owner、`App.jsx` 失败视图接线、新增单测）+ 1 个证据脚本 + 1 份文档段落 + 4 条证据行；无 migration、无 API 契约结构变更、无跨仓依赖
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | PC 登录失败页中英混排：`Authentication Error` / `Check browser console (F12) for debug details` / `Retry Login` + 中文 hint | Issue 现象段；`App.jsx:1005/1010/1012` |
| 2 | 触发条件（trigger） | `OAuthCallback` 的 `errorMsg` 非空（50202 未选组织、token exchange 失败、网络失败、`?error=` 回跳、缺 code） | `App.jsx:876-890`、`:928-935`、`:980-986` |
| 3 | 根因（root cause） | 用户可见文案**两个出口并存**：#2708 只把 message/hint 收进 `authCallbackFailure.js`，页面 chrome 仍是更早期手写的英文 JSX；`?error` 分支还把 ASCII 码直拼进页面 | 事实 1/2/3；`authCallbackFailure.js:16` |
| 4 | 测试盲点 | #2708 的单测只覆盖 `describeCallbackFailure` 的返回值，**从不检查页面渲染文本**；前端无组件测试运行器，chrome 文案零断言 | `frontend-pc/tests/authCallbackFailure.test.mjs` 全文；事实 8 |
| 5 | 同类路径（same class） | 同页其余两条用户可见分支（`?error=` 直出码、网络错误 fallback 内联 `'认证失败'`）同属「页面内联文案」模式 | 事实 3/5 |
| 6 | 修复层（fix layer） | 页面层收敛：文案 owner 前移到既有纯函数模块（不新建组件层、不改后端），页面只消费常量 | B1/B2；D1 |
| 7 | 红绿实证（red-green） | 修前片段注入同一「零英文词」断言必须判红（`PRE_FIX_RED=1`），修后 `NO_ENGLISH_CHROME=1` / `APP_BLOCK_NO_ENGLISH=1`；`access_denied` 字面修前直出、修后映射中文 | R1/R2 负例列 |
| 8 | 防复发（prevention） | ① 文案只在 `CALLBACK_FAILURE_COPY` 定义（页面内联 = 断言失败）；② 失败视图片段零 ASCII 英文词作为硬断言；③ api.md 记录 chrome 口径，后续改动需同步文档 | R1/R2/R4；D1 |
| 9 | 诊断可见性 | 删除页面 F12 提示**不降低**可诊断性：`exchange rejected` / `no access_token` / `exchange FAILED` 仍走 `console.error`，`?error` 码改走 `console.debug` | 事实 11；`APP_KEEPS_CONSOLE_DIAG=1` |
| 10 | 影响面边界 | 仅 `/callback` 失败分支；成功路径、`relogin`、`post_auth_redirect`、重试跳转行为不变（回归由 R3 既有单测 + 构建承担） | B2；R3 |

### Files（变更文件清单）

- `frontend-pc/src/services/authCallbackFailure.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/authCallbackFailureCopy-2732.test.mjs`
- `frontend-pc/tests/authCallbackFailure.test.mjs`
- `scripts/verify-2732.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2732/plan.md`
- `docs/evidence/2732/R1-copy-unit.txt`
- `docs/evidence/2732/R2-wiring-static.txt`
- `docs/evidence/2732/R3-build-lint.txt`
- `docs/evidence/2732/R4-docs.txt`
- `docs/evidence/2732/evidence.json`
- `docs/evidence/2732/pre-ready-2732.json`

Model: DeepSeek V4.1 Flash 1017


## Accepted Plan (Rev 1)

Issue: #3837 — [UX][weapp] 绑定成功页两行文案紧贴无间距：success 状态 Text 缺少 display:block
Checks-Index: v1
Tags: enhancement, status:todo, size:S

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:S" --files "frontend-mobile/src/pages-weapp/bind/Bind.jsx,frontend-mobile/scripts/page-smoke/bind-success-spacing-3837.test.jsx,scripts/verify-3837.sh" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> * `WARN:CHECK_UNKNOWN_TAG enhancement`、`status:todo`、`size:S`：流程/类型/规模标签不是 checks 模块，登记于 Decision Lock D6，不静默忽略。
> * `WARN:CHECK_CAP dropped=external-api-check.md,frontend-diag.md,reachability.md,silent-error-check.md,test-and-audit-card.md,frontend-ui-interaction-check.md,i18n-scan.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,multi-node-collaboration.md`（含其余 cap 丢弃模块）：未选模块不打开，按内联最小步骤执行（UI 行为由 R1 真实 `render(` + `@testing-library/react` + DOM 断言承担；`render-smoke-check` 由 R2 的 fresh `build:weapp` + wxml 原生 HTML 探针承担；`api-path-check` / `contract-check` 本单不改任何 API 端点/请求/响应/后端文件；`i18n-scan` 不新增用户文案，仅修改既有 Text 内联样式；`reachability` 内联：success/error/merge_error 三个状态均为 Bind 页既有 `status` 分支，分别由 `/wechat-bind/confirm` 返回 20000 / 40002 / `/wechat-bind/merge` 返回 40002 到达）记录 `SKIP:CHECK_NOT_SELECTED`。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `grep` / `sed` / selector / `plan-lint.sh`），未运行 `vitest` / `node` / `npm run build` / `eslint` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> * **核心文档一致性**：`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/member-invitation-v2.md` 均只描述 Bind 页流程/文案，未锁定 `<Text>` display/margin 样式；本单为 weapp 样式缺陷修复，无核心文档需求冲突，无需 `## Core Update`，也不改任何文档。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 与当前代码/Issue 上下文；无与 #3837 冲突的既有结论。

## 0. 现状核对（只读，baseline `develop` @ `177b0ae82`）

| # | 事实（可复现） | 位置 | 判定 |
|---|---|---|---|
| F1 | `status === 'success'` 分支三个 `<Text>`（✅ / 绑定成功 / PC 端将自动刷新）均无 `display: 'block'`，仅 `marginBottom: 16/8/24`；微信小程序 `<Text>` 默认 inline，`marginBottom` 不生效 → 三行紧贴 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx:151-157` | 缺陷根因 |
| F2 | 同文件 `needs_merge` / `merged` 状态的 `<Text>` 已显式 `display: 'block'`，并带 `textAlign: 'center'`（如 `:162-163`、`:195-197`） | `frontend-mobile/src/pages-weapp/bind/Bind.jsx:162-206` | 目标写法参照 |
| F3 | 同文件 `status === 'merge_error'` 与 `status === 'error'` 两个分支的 `<Text>` 同样缺少 `display: 'block'`（`❌` / 标题 / 说明行紧贴），属同文件同类缺陷 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx:222-247` | 邻居检查：同批补齐 |
| F4 | `loading` / `merging` 为单行 inline `<Text>`，无多行紧贴问题；`Bind.jsx` 是 weapp 专属页面，无 H5 副本 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx:147-149`；`frontend-mobile/src/pages/` 无 `bind` 目录 | 不在本单范围 |
| F5 | Bind 页已有 page-smoke 测试（Vitest jsdom + `@testing-library/react` mock platform 渲染真实 Bind 组件），但只断言文案/调用，未断言内联样式 `display` / `marginBottom` / `textAlign` | `frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`、`bind-failure-2601.test.jsx`、`bind-wx-accounts.test.jsx`、`rebind-landing-3006.test.jsx`、`wechat-bind-ui-2426.test.jsx` | 需新增样式回归断言 |
| F6 | `taro-shim.js` 在 H5/jsdom 下将 `@tarojs/components` 的 `Text` 映射为 `span`，`style` 原样落到 DOM；jsdom 可断言 `element.style.display` 等内联样式 | `frontend-mobile/src/taro-shim.js:3-6`；`frontend-mobile/vitest.config.js` | 渲染断言可行 |
| F7 | weapp 构建后 wxml 不应出现原生 HTML 交互/媒体标签；ESLint 忽略 `**/*.test.jsx`，仅需 lint `src` 文件 | `AGENTS.md` 前端流程可达性审计；`frontend-mobile/eslint.config.mjs`（ignores 含 `**/*.test.jsx`） | R2 口径 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / 功能点 | 具体处置步骤 |
|---|---|
| `success` 状态各 `<Text>` 增加 `display: 'block'`，保留 `textAlign: 'center'` 与 margin，与 `merged`/`needs_merge` 一致 | D1：`Bind.jsx` success 分支三处 `<Text>` 增加 `display: 'block'`，标题/副标题补 `textAlign: 'center'`，保留 `marginBottom: 16/8/24` 与既有 fontSize/color/fontWeight |
| 补 weapp 渲染或样式回归断言 | D2：新增 `bind-success-spacing-3837.test.jsx`，mock platform 真实 `render(<Bind />)` 到 success 状态，DOM 断言三处 Text 的 `style.display === 'block'`、`marginBottom` 值、`textAlign === 'center'`；含负例守卫（合成旧 inline 样式被判定拒绝）；D3：`scripts/verify-3837.sh` R1 执行该测试并采集 token |
| 同文件同类缺陷（邻居检查） | D1：`merge_error` / `error` 分支的 `❌`/标题/说明 `<Text>` 同步补 `display: 'block'`（说明行已 `textAlign: 'center'`），D2 一并渲染断言（R1） |
| 不引入 weapp 原生 HTML 控件 / 不回归既有 Bind 行为 | R2：ESLint（`no-undef=0`）+ Bind 相关 5 个既有 page-smoke + 新测试定向回归 + fresh `npm run build:weapp` + wxml 原生 HTML 探针 |

## 1. 实现设计（实现前锁定）

### D1 `frontend-mobile/src/pages-weapp/bind/Bind.jsx`（唯一产品代码修改）

将三个多行文本分支的 `<Text>` 显式加 `display: 'block'`（与同文件 `needs_merge`/`merged` 一致）：

- `status === 'success'`（`:151-157`）：
  - `<Text style={{ display: 'block', fontSize: 48, marginBottom: 16 }}>✅</Text>`
  - `<Text style={{ display: 'block', fontSize: 18, fontWeight: '700', color: '#000', marginBottom: 8, textAlign: 'center' }}>绑定成功</Text>`
  - `<Text style={{ display: 'block', fontSize: 14, color: '#71717a', marginBottom: 24, textAlign: 'center' }}>PC 端将自动刷新</Text>`
- `status === 'merge_error'`（`:222-235`）：
  - `❌`、`合并失败` 标题、说明行与 `请让管理员重新生成绑定二维码后再扫码。` 行均加 `display: 'block'`；保留既有 `marginBottom`（16/8/8/24）、`textAlign: 'center'`、`lineHeight: '22px'`；
- `status === 'error'`（`:238-247`）：
  - `❌`、`绑定失败` 标题、说明行均加 `display: 'block'`；保留既有 `marginBottom`（16/8/24）、`textAlign: 'center'`、`lineHeight: '22px'`；
- 不改文案、不改 `loading`/`merging` 单行态、不改 `needs_merge`/`merged` 已正确分支、不改任何 API 调用/状态机/按钮样式/导航逻辑；不新增原生 HTML 标签。

### D2 回归测试 `frontend-mobile/scripts/page-smoke/bind-success-spacing-3837.test.jsx`（新增）

- Vitest jsdom + `@testing-library/react` `render(` + `waitFor` + `fireEvent`，mock `../../src/platform`（参考 `bind-needs-merge.test.jsx` 的 `platform` hoisted mock 与 `jsonResponse`）。
- 用例与 token（`process.stdout.write('KEY=value')`，测试名含 `#3837` 以便 `-t` 过滤）：
  1. **success 样式**：`/?token=...`，`/auth/wx-accounts` 返回 `{code:20000,data:{openid:'o-3837'}}`，`/wechat-bind/confirm` 返回 `{code:20000}`；等待「绑定成功」出现；按文本查找 `span` 元素（`✅`、`绑定成功`、`PC 端将自动刷新`），断言：
     - 三者 `style.display === 'block'` → `R1_SUCCESS_ALL_TEXTS_BLOCK=1`
     - 三者 `style.marginBottom` 分别为 `16px`/`8px`/`24px` → `R1_SUCCESS_MARGINS_KEPT=1`
     - 标题与副标题 `style.textAlign === 'center'` → `R1_SUCCESS_TEXT_CENTER=1`
     - 「返回」按钮存在且可点击 → `R1_SUCCESS_RETURN_BUTTON=1`
  2. **error 样式**：`/wechat-bind/confirm` 返回 `{code:40002,message:'绑定失败'}`，等待「绑定失败」；断言 `❌`/`绑定失败`/失败说明三处 `display: 'block'`，说明行 `textAlign === 'center'` → `R1_ERROR_ALL_TEXTS_BLOCK=1`
  3. **merge_error 样式**：confirm 返回 `40900 + needs_merge + merge_ticket`，`dialog.confirm` 返回 `true`，点击「确认合并」，`/wechat-bind/merge` 返回 `{code:40002,message:'合并失败'}`，等待「合并失败」；断言 `❌`/`合并失败`/说明三处 `display: 'block'` → `R1_MERGE_ERROR_ALL_TEXTS_BLOCK=1`
  4. **负例守卫**：构造合成 `document.createElement('span')`，仅设 `fontSize:'18px'` 与 `marginBottom:'8px'`（模拟修复前旧样式），用测试内同一判定函数 `isBlockText(el)` 校验必须返回 `false`；同时校验旧 `success` 片段源码形态（无 `display` 的 `marginBottom: 8` 标题行）被拒绝 → `R1_NEGATIVE_INLINE_ONLY_GUARD_REJECTS=1`
- 任一断言失败使 vitest 非 0，由 runner 输出 `R1_VITEST_EXIT` 判红；不以前端构建/grep 替代 UI 样式断言。

### D3 证据 runner `scripts/verify-3837.sh`（新增）

- 结构沿用 `scripts/verify-3791.sh`：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3837`、末行 `verify_lib_finish 3837`；`verify_lib_dirty` 排除 `docs/evidence/3837` 与 `tmp`；支持 `r1|r2|all`；重命令（vitest/eslint/build:weapp）经 `~/.config/opencode/scripts/heavy-run.sh --scope host` 单条持锁；Node 22/依赖缺失 exit 2 不降级 PASS。
- `r1` → `docs/evidence/3837/R1-bind-spacing-render.txt`：Node 22 运行 `vitest run --config vitest.config.js scripts/page-smoke/bind-success-spacing-3837.test.jsx -t "#3837"`，采集 8 个 R1 token 与 `R1_VITEST_EXIT=0`。
- `r2` → `docs/evidence/3837/R2-regression-build.txt`：Node 22 ESLint `src/pages-weapp/bind/Bind.jsx`（`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`）+ 6 文件定向 page-smoke（本单新测试 + `bind-needs-merge.test.jsx` + `bind-failure-2601.test.jsx` + `bind-wx-accounts.test.jsx` + `rebind-landing-3006.test.jsx` + `wechat-bind-ui-2426.test.jsx`，`R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`；不跑全量 `npm run smoke`）+ 清空 `dist-weapp` 后 fresh `npm run build:weapp`（`R2_WEAPP_BUILD_EXIT=0`）+ wxml 原生 HTML 探针文件数为 0（`R2_WEAPP_RAW_HTML=0`）。
- `/work` 在 fix commit 后干净树执行 `bash scripts/verify-3837.sh all` 生成 R1–R2 产物，再生成 `docs/evidence/3837/evidence.json`（schema v1：`dirty=false`、`commit`=最新 fix commit、`build` 含短码、每合同行恰一条 `pass=true`、`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）与 `docs/evidence/3837/pre-ready-3837.json`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 success/error/merge_error 三状态 Text 显式 `display: block`、margin/textAlign 保留 + 负例守卫 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx`、`frontend-mobile/scripts/page-smoke/bind-success-spacing-3837.test.jsx`、`scripts/verify-3837.sh` | `bash scripts/verify-3837.sh r1`（vitest jsdom 真实 `render(` + `@testing-library/react` + DOM style 断言） | confirm 20000（success）、confirm 40002（error）、merge 40002（merge_error）；`/?token=...` | weapp 页面（jsdom + Taro shim 真实渲染 DOM） | 三状态各 `<Text>` 的 `style.display === 'block'`；success marginBottom=16/8/24px 且标题/副标题 textAlign=center；返回按钮存在；合成旧 inline 样式被守卫拒绝；8 个 token=1 且 `R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | `docs/evidence/3837/R1-bind-spacing-render.txt` |
| R2 ESLint + Bind 定向回归 + fresh weapp 构建 + wxml 原生 HTML 探针 | `frontend-mobile/src/pages-weapp/bind/Bind.jsx`、`frontend-mobile/scripts/page-smoke/bind-success-spacing-3837.test.jsx`、`scripts/verify-3837.sh` | `bash scripts/verify-3837.sh r2`（Node 22 ESLint + 6 文件定向 `vitest run` + 清空 dist-weapp 后 `npm run build:weapp` + wxml 探针） | fix commit 后干净工作树；Node 22；`frontend-mobile/node_modules` 可用 | weapp 构建 + 定向回归 | `R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | `docs/evidence/3837/R2-regression-build.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | render | vitest jsdom 真实 `render(` + `@testing-library/react` + DOM 内联样式断言：success/error/merge_error 三状态 + 负例守卫 |
| R2 | static | Node 22 ESLint + 6 文件定向 page-smoke 退出码 + fresh `build:weapp` + wxml 原生 HTML 探针（无新增 UI 行为声称，UI 断言由 R1 承担；UI static exemption 见 D5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | jsdom + `/?token=3837abcd3837abcd`；success：`/auth/wx-accounts` 20000→openid，`/wechat-bind/confirm` 20000；error：confirm 返回 40002；merge_error：confirm 返回 40900+needs_merge+merge_ticket，`dialog.confirm` 返回 true，`/wechat-bind/merge` 返回 40002；合成旧样式 span（仅 fontSize+marginBottom 无 display）作负例 | `bash scripts/verify-3837.sh r1`（vitest `bind-success-spacing-3837.test.jsx -t "#3837"`） | `docs/evidence/3837/R1-bind-spacing-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_SUCCESS_ALL_TEXTS_BLOCK=1`、`R1_SUCCESS_MARGINS_KEPT=1`、`R1_SUCCESS_TEXT_CENTER=1`、`R1_SUCCESS_RETURN_BUTTON=1`、`R1_ERROR_ALL_TEXTS_BLOCK=1`、`R1_MERGE_ERROR_ALL_TEXTS_BLOCK=1`、`R1_NEGATIVE_INLINE_ONLY_GUARD_REJECTS=1`、`R1_VITEST_EXIT=0` | 修复前 success/error/merge_error 任一 Text 无 `display:block` → 对应 block token 为 0；margin/textAlign 丢失 → 对应 token 为 0；旧 inline 样式未被守卫拒绝 → 负例 token 为 0；任一用例失败 → `R1_VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22 + `frontend-mobile/node_modules`；变更 1 个产品文件 `src/pages-weapp/bind/Bind.jsx`；6 文件定向 page-smoke（新测试 + 5 个既有 bind 测试）；清空 `dist-weapp` 后 fresh `npm run build:weapp`；wxml 探针 | `bash scripts/verify-3837.sh r2` | `docs/evidence/3837/R2-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_ESLINT_EXIT=0`、`R2_ESLINT_UNDEF=0`、`R2_TARGETED_SMOKE_EXIT=0`、`R2_TARGETED_SMOKE_PASSED=1`、`R2_WEAPP_BUILD_EXIT=0`、`R2_WEAPP_RAW_HTML=0` | ESLint 非 0 或 `no-undef` > 0；6 文件定向 smoke 任一失败、无 passed 或含 failed；weapp 构建失败或复用旧 dist；wxml 命中原生 HTML 标签（base.wxml 除外）→ 对应 token 失配或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3837`）；`dirty=true` 无效；必须在 fix commit 后干净工作树重跑。
- **对账**：token 唯一源为本计划 `## Evidence Contract`；`verify_lib_finish 3837` 调用 `contract-tokens.sh --verify`，任一 MISS/VALUE_MISMATCH/PROVENANCE_MISSING → 末行 `RESULT: FAIL`。
- **R1**：真实 `render(` Bind 三状态；success 三行 Text `style.display === 'block'`，marginBottom 16/8/24px，标题/副标题 textAlign center，返回按钮存在；error/merge_error 三行 Text `style.display === 'block'`；合成旧样式被负例守卫拒绝；`R1_VITEST_EXIT=0`。
- **R2**：ESLint errorCount=0 且 `no-undef=0`；6 文件定向 smoke exit 0 且输出含 passed 不含 failed；fresh `build:weapp` exit 0；wxml 原生 HTML 探针文件数 0。
- **negative（全局）**：不得以构建通过/静态 grep 代替 R1 的 render 样式断言；产物出现 `FULL_SUITE_EXIT=`/`FULL_GATE_NEW_FAILURES=`/`PANIC_COUNT=` 或含 `...` 命令 → pre-ready P20/P12 判红（本单不动后端）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3837.sh r1` | `docs/evidence/3837/R1-bind-spacing-render.txt` | exit 0；首行 provenance；`R1_SUCCESS_ALL_TEXTS_BLOCK=1` `R1_SUCCESS_MARGINS_KEPT=1` `R1_SUCCESS_TEXT_CENTER=1` `R1_SUCCESS_RETURN_BUTTON=1` `R1_ERROR_ALL_TEXTS_BLOCK=1` `R1_MERGE_ERROR_ALL_TEXTS_BLOCK=1` `R1_NEGATIVE_INLINE_ONLY_GUARD_REJECTS=1` `R1_VITEST_EXIT=0`；末行 `RESULT: PASS` | 8 个 token 取断言列值 | 修复前 success/error/merge_error 任一 Text 缺 `display:block` → 对应 block token 为 0；success marginBottom/textAlign 丢失 → 对应 token 为 0；返回按钮缺失 → token 为 0；合成旧 inline 样式未被守卫拒绝 → 负例 token 为 0；任一用例失败 → `R1_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3837.sh r2` | `docs/evidence/3837/R2-regression-build.txt` | exit 0；首行 provenance；`R2_ESLINT_EXIT=0` `R2_ESLINT_UNDEF=0` `R2_TARGETED_SMOKE_EXIT=0` `R2_TARGETED_SMOKE_PASSED=1` `R2_WEAPP_BUILD_EXIT=0` `R2_WEAPP_RAW_HTML=0`；末行 `RESULT: PASS` | 6 个 token 取断言列值 | ESLint 非 0 或 `no-undef` 大于 0；6 文件定向 smoke 失败、无 passed 或含 failed；`build:weapp` 非 0 或缺产物；wxml 探针命中非 0 原生 HTML 标签 → 对应 token 失配或 exit 非 0 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3837/R1-bind-spacing-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3837/R2-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3837/pre-ready-3837.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：
  1. 缺陷现状 = `frontend-mobile/src/pages-weapp/bind/Bind.jsx:151-157`（success 三家 Text 无 display）、`:222-247`（merge_error/error 同类）；
  2. 目标写法 = 同文件 `needs_merge`/`merged`（`:162-206`）已使用 `display: 'block'` + `textAlign: 'center'`；
  3. 渲染测试模式 = `frontend-mobile/vitest.config.js`（jsdom + `@testing-library/react`；`@tarojs/components` alias → `src/taro-shim.js` 的 `Text = 'span'`）；`frontend-mobile/scripts/page-smoke/bind-needs-merge.test.jsx`（platform mock + `render(<Bind />)` + `waitFor`/`fireEvent`）；
  4. 证据 runner 先例 = `scripts/verify-3791.sh`（verify-lib 首行 provenance/末行 RESULT、heavy-run 持锁、token 对账）；
  5. 文档 = `docs/cases/member-invitation-v2.md`、`docs/spec/ui/ui.md` 未锁定 Bind 的 Text 内联样式，无需更新。
- **差异/基线核对（只读）**：`git grep -n "display: 'block'" frontend-mobile/src/pages-weapp/bind/Bind.jsx` 仅在 needs_merge/merged 命中，success/merge_error/error 缺失；`git status --porcelain -- frontend-mobile/src/pages-weapp/bind/Bind.jsx` 为空（无既有未提交改动）。
- **损坏输入拒绝规则**：
  1. 若实现仍让任一状态 Text 缺 `display: 'block'`（或只改 success 漏 error/merge_error）→ R1 对应 block token 为 0，必须修正实现而非改断言；
  2. 若为修复删除既有 `marginBottom` 或 `textAlign` → R1 margin/center token 为 0；
  3. 若新增原生 HTML 标签或破坏既有 bind 文案/流程 → R2 定向 smoke 或 wxml 探针 FAIL；
  4. 若 runner 在 Node 22/依赖缺失时降级 PASS → 违反契约，须 exit 2/FAIL。
- **Tool Preflight / 盲区**：
  1. jsdom 不运行真实微信渲染引擎；R1 通过 Taro shim 真实 React 渲染断言 inline style（`display: block` 是显式内联样式，不依赖 weapp CSS 解析差异），R2 以 fresh `build:weapp` + wxml 探针保证产物可构建且无原生 HTML 标签；
  2. 6 文件定向 smoke 避开既有全量基线失败（不要求全量 `npm run smoke`）；
  3. 重命令（vitest/eslint/build）在 `/work` 经 `heavy-run.sh --scope host`；本轮 `/analyze` 未执行；
  4. 证据产物首行 provenance、末行 RESULT 由 `verify_lib_*` 生成；token 唯一源为本计划合同表。

## Decision Lock

| # | 决策 | 责任人 / 状态 |
|---|------|---------------|
| D1 | success 状态三处 `<Text>` 加 `display: 'block'`（标题/副标题补 `textAlign: 'center'`，保留 marginBottom 16/8/24 与既有字号/颜色）；同文件 `merge_error`/`error` 同类 Text 一并补 `display: 'block'`；不改文案/按钮/状态机 | Architect 已锁定 |
| D2 | 新增 `bind-success-spacing-3837.test.jsx` 作为 R1 唯一渲染样式断言源（success/error/merge_error + 负例守卫）；R2 只做 lint/定向 smoke/weapp 构建/wxml 探针 | Architect 已锁定 |
| D3 | 不改 `loading`/`merging` 单行态、`needs_merge`/`merged` 已正确分支、任何 API/路由/后端/数据库/其他页面 | Architect 已锁定 |
| D4 | 无文档变更：核心文档与用例未锁定 Bind 内联样式，无需 `## Core Update`；R1–R2 不含文档行 | Architect 已锁定 |
| D5 | UI static exemption：R2 为静态构建/回归行（`evidence_type: static`），无 UI 新行为声称；UI 行为由 R1 真实 `render(` + DOM style 断言承担；给予 Architect 豁免 | Architect 已锁定 |
| D6 | `WARN:CHECK_UNKNOWN_TAG enhancement`、`status:todo`、`size:S` 为流程/类型/规模标签非 checks 模块，登记于此不阻塞；`WARN:CHECK_CAP` 未选模块按头部内联最小步骤执行 | Architect 已锁定 |
| D7 | 工作量 Size: S（1 个产品文件 + 1 个新测试 + 1 个 runner；无后端/迁移/新依赖/新端点/文档） | Architect 已锁定 |
| D8 | 不跑全量 `npm run smoke`；R2 用 6 文件定向回归覆盖 Bind 页相关测试 | Architect 已锁定 |

## Out of Scope

- 不修改 `needs_merge` / `merged` / `loading` / `merging` 分支的样式或文案（已符合目标或为单行态）；不改 Bind 页按钮、导航、合并确认流程、`maskOpenid`、错误文案解析（`services/errorMessages.js`）。
- 不修改任何后端 handler/service/model/数据库迁移/API 端点/请求与响应契约；不改 PC 端或 H5 其他页面；不新增原生 HTML 控件。
- 不修改 `docs/spec/ui/ui.md` 等文档；不修改既有 Bind 测试断言（`bind-needs-merge.test.jsx`、`bind-failure-2601.test.jsx` 等保持原样，仅作为 R2 定向回归）。
- 不运行全量 `npm run smoke` / `go test ./...`；不部署预生产/生产；真机视觉复核由 Owner 在验收阶段按二维码重扫路径人工确认，不作为 `/work` 未完成项。

### Workload

- Size: S
- Basis: 1 个产品文件（`Bind.jsx` 三个状态 Text 内联样式）+ 1 个 page-smoke 回归测试 + 1 个 verify runner（2 行合同/R1–R2 产物）+ evidence/plan 元数据；无后端/API/迁移/新依赖/文档。
- Confidence: high（缺陷与参照写法行号已只读核对；既有 Vitest jsdom Bind 渲染测试与 verify-lib runner 模式成熟可复用）。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages-weapp/bind/Bind.jsx`
- `frontend-mobile/scripts/page-smoke/bind-success-spacing-3837.test.jsx`
- `scripts/verify-3837.sh`

证据与计划：

- `docs/evidence/3837/plan.md`
- `docs/evidence/3837/R1-bind-spacing-render.txt`
- `docs/evidence/3837/R2-regression-build.txt`
- `docs/evidence/3837/evidence.json`
- `docs/evidence/3837/pre-ready-3837.json`

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1214*


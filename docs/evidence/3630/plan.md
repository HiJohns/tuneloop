## Accepted Plan (Rev 1)

Issue: #3630 — [Bug][weapp] 注销账号页确认错误红字与「登录密码」同行，挤压密码标签
Checks-Index: v1

Tags: bug, code:js, frontend-layout, cross-platform

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "frontend-mobile/src/pages/AccountCancel.jsx,frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx,scripts/verify-3630.sh,docs/evidence/3630/plan.md,docs/evidence/3630/R1-render-block-layout.txt,docs/evidence/3630/R2-lint-build-regression.txt" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`（baseline 三项齐全，cap 后保留 5 个）。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S` 为流程/规模标签、不派生检查模块，登记于 Decision Lock D6。
> `WARN:CHECK_CAP dropped=contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,evidence-provenance.md,multi-node-collaboration.md`：按「未选中即不打开」执行内联最小步骤并登记：
>   - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check` → 内联替代：§3 角色×状态流程表（本单不改角色/流程，仅改共享页错误/标签块级排版）+ R1 真实 `render(`/`fireEvent` 双端布局断言。
>   - `SKIP:CHECK_NOT_SELECTED render-smoke-check` → 内联替代：R1 使用 `@testing-library/react` 真实 `render(`/`screen`/`fireEvent` 断言 DOM 块级容器关系与 40923 错误态；R2 跑双端 fresh build + wxml 原生 HTML 探针。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` → 内联替代：已读 `AGENTS.md` 核心文档清单、`docs/spec/ui/ui.md` §2.26、`docs/cases/h5-weapp-differences.md` A34；文档已声明 H5 密码框/weapp 无密码框、H5 40923 密码框下行内错误，与目标一致，无需 `## Core Update`。
>   - `SKIP:CHECK_NOT_SELECTED silent-error-check` → 内联替代：不改错误映射/吞错路径，仅改 JSX 块级包裹；既有 3614/3169 测试回归保留。
>   - 其余 dropped 模块与本次布局修复无交集，不适用。
> - `frontend-diag`：本单不是 JS runtime 报错（无 ReferenceError/TypeError/白屏），根因为 Taro `Text` inline 排版与 `mt-*` 在 inline 元素失效；由源码与 `taro-shim.js` 直接定位，无需用户 Console 截图。
> - 本轮 `/analyze` 只读：`gh` / `git` / `grep` / `sed` / `bash ~/.config/opencode/scripts/select-checks.sh` / `bash scripts/api-endpoint-check.sh --extract` / `bash ~/.config/opencode/scripts/plan-lint.sh`。**未运行** `go build/test`、`npm build/smoke`、`make`、全量 pre-ready，未创建 worktree。运行期/渲染/构建证据全部由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` 核心文档清单，`docs/spec/ui/ui.md` §2.26「我的 → 会员中心 → 注销账号（#3169 / #3614 / #3612）」与 `docs/cases/h5-weapp-differences.md` A34 已定义：H5 保留可选登录密码框、weapp 不渲染密码框、H5 40923 密码框下行内错误、两端口径一致且均已移除逐字确认输入框。本单只修「共享页用 inline `Text` 承载带 `mt-*` 的标签/错误行」这一实现缺陷，使其符合既有文档口径，无冲突；无需 `## Core Update`，不改核心文档。

## 0. 任务真实性核对（只读，baseline `origin/develop`）

| # | 核对项 | 实测（可复现） | 结论 |
|---|--------|----------------|------|
| F1 | Issue 报告代码是否仍在当前 develop | `git log -1 --format='%H %ci %s' d7a7cfa8b` → `fix(issue-3614)`；`git merge-base --is-ancestor 872a7819b origin/develop` → 真；当前 `frontend-mobile/src/pages/AccountCancel.jsx:329-366` 已无 `confirmText` / `confirmError` / `account-cancel-confirm-input` / `account-cancel-confirm-error`，weapp 不渲染密码区（#3614 + A34） | Issue 所述「确认错误红字与登录密码同行」的旧形态（旧代码 `confirmError` 紧邻 `登录密码` Text，见 `git show d7a7cfa8b^:frontend-mobile/src/pages/AccountCancel.jsx \| sed -n '288,294p'`）已在 develop 被 #3614 移除；当前 main 1.0.138（`git merge-base --is-ancestor 872a7819b origin/main` 为假）尚未发布该改动，故 Owner 在预生产旧包复测时看到旧形态 |
| F2 | 当前 develop 是否仍有同类缺陷 | `frontend-mobile/src/pages/AccountCancel.jsx:339-363`：确认提示 `confirmHint` 为裸 `<Text className="text-sm text-zinc-500 mt-2">`；H5 分支 `登录密码` 为裸 `<Text className="text-base font-bold text-zinc-800 mt-4">`；`passwordError` 为裸 `<Text className="text-sm mt-2" ...>`。`frontend-mobile/src/taro-shim.js:4-5`：`View = 'div'`（块级）、`Text = 'span'`（inline） | 同一根因（inline `Text` 不换行且 `mt-*` 对 inline 元素不生效）仍存在于当前 H5 `登录密码` 标签/`passwordError` 与双端 `confirmHint`：H5 下 `confirmHint` 与 `登录密码` 是相邻 inline `span`（同一父容器），`mt-4` 不产生新行/上间距；`passwordError` 的 `mt-2` 同样不生效。weapp 原生 `text` 也是 inline，`confirmHint` 的 `mt-2` 不生效（密码区已按 A34 不渲染） |
| F3 | 同类路径扫描 | `grep -n '<Text[^>]*mt-[0-9]' frontend-mobile/src/pages/AccountCancel.jsx` 命中 `340`（confirmHint）、`348`（登录密码）、`360`（passwordError）；其余带 `mt-*` 的节点均为 `<View>`（块级）或位于块级 `<View>` 容器内（`319` 标题后接 `322` View、`330` 标题后接 `331` View、`368-372` formMessage 位于 View 内） | 本页同类缺陷仅这三处；一并收口，不留残余 inline `Text` + `mt-*` |
| F4 | 既有测试是否覆盖块级结构 | `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx` 只断言文本/输入框/testid 存在与交互，无「错误/标签是否位于独立块级容器」断言 | 现有测试盲区：span 与 div 都能通过文本断言，旧形态在 jsdom 下仍全绿；本单新增专用布局测试（含修前 inline 负例） |
| F5 | 目标口径是否与现有文档/平台差异冲突 | `docs/spec/ui/ui.md:2069-2104`（§2.26）与 `docs/cases/h5-weapp-differences.md:60`（A34）：H5 保留可选登录密码框、weapp 不渲染密码框；H5 40923 密码框下行内错误；两端口径按 A34 划分 | 不改变任何平台显隐/文案/错误映射；仅把承载文案/错误的 `Text` 包进块级 `View`，与文档目标一致 |
| F6 | 是否触碰后端/API/数据库/端点 | `bash scripts/api-endpoint-check.sh --extract \| grep -E '^(GET|POST) /api/(users/me|user/account/cancel)$'` → `GET /api/users/me`、`POST /api/user/account/cancel` 均存在；本单不改 `backend/`，仅改共享 JSX 排版与测试 | 无 API/DB/migration 变更，无新增端点 |
| F7 | 跨端共享与原生标签约束 | 页面为 `frontend-mobile/src/pages/AccountCancel.jsx`（H5 `/account-cancel` 与 weapp `pages-weapp/account-cancel/index` 同一共享 JSX）；修复只用 Taro `View`/`Text`，不引入原生 HTML 标签 | 满足 AGENTS 前端流程可达性/weapp 红线；R2 用 fresh `build:weapp` + wxml 原生 HTML 探针兜底 |

## 1. 变更设计（实现前锁定）

### 1.1 共享页 `frontend-mobile/src/pages/AccountCancel.jsx`

仅调整三处承载提示/标签/错误的 JSX 为块级 `View` 包裹（`View` 在 H5 → `div`、weapp → `view`，默认块级且 `mt-*` 生效），不改任何状态/提交/错误映射/平台显隐/文案：

1. `confirm-hint`（当前 `:339-344`）：改为
   ```jsx
   <View className="mt-2">
     <Text className="text-sm text-zinc-500" data-testid="account-cancel-confirm-hint">
       {confirmHint}
     </Text>
   </View>
   ```
   （`data-testid` 仍保留在 Text 上，既有测试 `getByTestId('account-cancel-confirm-hint').textContent` 不变。）
2. H5 `登录密码` 标签（当前 `:348`，仍位于 `!env.isMiniProgram` 分支内）：改为
   ```jsx
   <View className="mt-4">
     <Text className="text-base font-bold text-zinc-800" data-testid="account-cancel-password-label">登录密码</Text>
   </View>
   ```
   （新增 `data-testid="account-cancel-password-label"` 供布局断言；weapp 仍不渲染该分支，保持 A34。）
3. H5 `passwordError` 行内错误（当前 `:359-363`）：改为
   ```jsx
   {passwordError ? (
     <View className="mt-2" data-testid="account-cancel-password-error-block">
       <Text className="text-sm" style={{ color: '#ef4444' }} data-testid="account-cancel-password-error">
         {passwordError}
       </Text>
     </View>
   ) : null}
   ```
   （`data-testid="account-cancel-password-error"` 仍保留在 Text 上，既有测试不变。）
4. 不改 `formMessage` 顶部错误块（已是 `<View>` 包裹，`:368-372`）、不改阻断卡片/按钮/跳转/倒计时/终态逻辑、不新增或恢复确认输入框/确认错误（`confirmError` 保持不存在）、不改 `env.isMiniProgram` 分支条件。

### 1.2 新增布局渲染测试 `frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx`

复用 `account-cancel-3614.test.jsx` 的 platform mock / `MemoryRouter` / `@testing-library/react` 模式，使用真实 `render(` + `fireEvent` + `screen`（jsdom + `src/taro-shim.js`：`View`→`div`、`Text`→`span`），不修改既有 3614/3169 测试文件：

- helper `blockOwned(el, cls)`：断言 `el` 存在、`el.parentElement.tagName === 'DIV'` 且父级 `className` 含指定 `mt-*` class、父级只含该行文本（不含其它标签/错误）；
- **AC3630-H5-LAYOUT**（`env.isMiniProgram=false`，`/users/me` 返回 phone=`13800008926`）：
  - 断言 `account-cancel-confirm-input`、`account-cancel-confirm-error` 不存在；
  - `account-cancel-confirm-hint` 文本含「将注销手机号 138****8926 绑定的账号，注销后不可恢复」且 `blockOwned(hint, 'mt-2')` 为真；
  - `account-cancel-password-label` 文本为「登录密码」且 `blockOwned(label, 'mt-4')` 为真；
  - `hint.parentElement !== label.parentElement`（二者各自独立块级容器，不再同父 inline 并排）；
  - 密码框存在且 `type="password"`；
  - 触发 40923：`fireEvent.input(passwordInput, {target:{value:'pw-3630'}})` 后点击提交，mock 409/40923，`account-cancel-password-error` 文本含「请重新输入密码」且 `blockOwned(error, 'mt-2')` 为真；
  - 输出 token：`CANCEL3630_H5_RENDER_ERRORS=0`、`CANCEL3630_H5_CONFIRM_INPUT_ABSENT=1`、`CANCEL3630_H5_CONFIRM_ERROR_ABSENT=1`、`CANCEL3630_H5_HINT_BLOCK=1`、`CANCEL3630_H5_LABEL_BLOCK=1`、`CANCEL3630_H5_LABEL_MT4=1`、`CANCEL3630_H5_HINT_LABEL_SEPARATE_BLOCKS=1`、`CANCEL3630_H5_PASSWORD_ERROR_BLOCK=1`。
- **AC3630-H5-LEGACY-NEGATIVE**（可证伪负例）：内联定义 `LegacyInlineLayout`，复刻修前形态（`<View className="... card"><Text className="text-sm text-zinc-500 mt-2" data-testid="legacy-hint">…</Text><Text className="text-base font-bold text-zinc-800 mt-4" data-testid="legacy-label">登录密码</Text></View>`）；用同一 `blockOwned` 判定必须为 false（`legacy-hint`/`legacy-label` 的 parent 是卡片 div 且不含 `mt-2`/`mt-4`，且共享同一父级），输出 `CANCEL3630_H5_LEGACY_INLINE_RED=1`，证明 R1 断言不是恒真。
- **AC3630-WEAPP-LAYOUT**（`env.isMiniProgram=true`）：渲染页面，断言 `account-cancel-confirm-hint` 存在且 `blockOwned(hint, 'mt-2')` 为真、无 `account-cancel-password-label` / `account-cancel-password-input` / `account-cancel-password-error`（A34 无密码区）、无 `account-cancel-confirm-input` / `account-cancel-confirm-error`；输出 `CANCEL3630_WEAPP_RENDER_ERRORS=0`、`CANCEL3630_WEAPP_HINT_BLOCK=1`、`CANCEL3630_WEAPP_PASSWORD_ABSENT=1`、`CANCEL3630_WEAPP_CONFIRM_ERROR_ABSENT=1`。
- token 由 `console.info` 输出，由 `scripts/verify-3630.sh r1` 采集。

### 1.3 新增证据 runner `scripts/verify-3630.sh`

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3630`（dirty 只统计产品代码，排除 `docs/evidence/3630` 与 `tmp`）；末行由 `verify_lib_finish 3630` 对账后输出 `RESULT: PASS|FAIL`；支持 `r1` / `r2` / `all`；重命令逐条经 `heavy-run.sh --scope host`（Node 22）；产物只写 `docs/evidence/3630/R*.txt`；不跑全量套件（避免 P20 `E_LOCAL_FULL_SUITE`）。
- `r1`：Node 22 `vitest run --config vitest.config.js scripts/page-smoke/account-cancel-3630.test.jsx -t AC3630`，采集并核对全部 R1 token + `CANCEL3630_VITEST_EXIT`（0/1）→ `docs/evidence/3630/R1-render-block-layout.txt`。
- `r2`：Node 22：ESLint（`src/pages/AccountCancel.jsx` + `scripts/page-smoke/account-cancel-3630.test.jsx`，`no-undef=0`）→ 定向 vitest 回归（`account-cancel-3630.test.jsx`、`account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx`）→ fresh `npm run build:h5` → fresh `npm run build:weapp` → `dist-weapp/**/*.wxml`（排除 `base.wxml`）原生 HTML 交互/媒体标签探针；采集并核对 `CANCEL3630_ESLINT_EXIT=0`、`CANCEL3630_ESLINT_UNDEF=0`、`CANCEL3630_REGRESSION_VITEST_EXIT=0`、`CANCEL3630_H5_BUILD_EXIT=0`、`CANCEL3630_WEAPP_BUILD_EXIT=0`、`CANCEL3630_WEAPP_RAW_HTML_COUNT=0` → `docs/evidence/3630/R2-lint-build-regression.txt`。
- `docs/evidence/3630/plan.md`、`docs/evidence/3630/evidence.json`、`docs/evidence/3630/pre-ready-3630.json` 在 fix commit 后由 `/work` 生成并持久化；`checks_applied` 含 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check`。

### 1.4 跨端/角色可达性说明（内联最小步骤）

- 入口保持不变：我的 → 会员中心 → 注销账号（`/account-cancel` / `pages-weapp/account-cancel/index`）。
- 角色：已登录顾客（含普通顾客与带微信绑定顾客）；员工账户走 40303 终态提示。本单不新增/隐藏任何入口或控件，仅调整既有提示/标签/错误行的块级包装，不触碰 Taro 原生 HTML 红线（全部保持 Taro `View`/`Text`）。
- H5 与 weapp 共享同一 JSX；H5 密码区存在（A34），weapp 无密码区（A34），两端 `confirm-hint` 均为块级容器。

## 被翻转的既有断言

- **既有自动化断言**：无翻转。不修改 `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx`；新增 `account-cancel-3630.test.jsx`，R2 将 3614/3169 作为回归套件运行。
- **既有文档契约**：不翻转。`docs/spec/ui/ui.md` §2.26 与 `docs/cases/h5-weapp-differences.md` A34 已定义 H5/weapp 差异与错误行语义；本单实现对齐既有文档，不需要 `## Core Update`。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 确认错误红字与「登录密码」标签在同一行，挤压密码标签（#3630 报告形态） | 旧包空提交触发 `confirmError`，紧邻 `登录密码` `<Text mt-4>` | Taro `Text` 默认 inline（H5 shim→`span`，weapp→`text`），`mt-2`/`mt-4` 对 inline 不换行不加间距；旧代码裸 `Text` 相邻渲染 | 旧测试只断言文案存在/交互，不检查错误行与标签的块级容器关系 | 当前 develop 的 H5 `登录密码` 标签、`passwordError`、双端 `confirmHint` 仍为裸 `Text` + `mt-*` | `AccountCancel.jsx` 用块级 `View` 包裹确认提示、H5 密码标签、密码错误行（不改业务逻辑） | R1 `AC3630-H5-LEGACY-NEGATIVE` 用修前 inline 结构断言 `blockOwned=false` 判红；新结构 `HINT_BLOCK=1`/`LABEL_BLOCK=1`/`PASSWORD_ERROR_BLOCK=1` 判绿 | R1 DOM 块级断言 + `hint.parentElement !== label.parentElement`；R2 build/wxml 防回归 |
| 当前 develop 的 H5「登录密码」标签仍可能与确认提示同行且 `mt-4` 无效 | H5 `/account-cancel` 打开，`confirmHint` 与 `登录密码` 为相邻 `Text`（H5 shim 均为 `span`） | 同上：`Text` inline，无块级父容器；`mt-4` 被忽略 | 既有 #3614 测试只查 textContent 与密码框存在，不查标签是否独立块级行 | `confirmHint` 自身 `mt-2`；`passwordError` `mt-2` | 分别用 `<View className="mt-2">` / `<View className="mt-4">` 包裹 | R1 H5 用例：`HINT_LABEL_SEPARATE_BLOCKS=1`、`LABEL_MT4=1`；旧结构负例 `LEGACY_INLINE_RED=1` 证明可判红 | R1 合同 token + 固定 `data-testid=account-cancel-password-label` |
| 密码错误红字 `passwordError` 紧贴/未按 `mt-2` 留白 | H5 提交错误密码返回 409/40923 | `passwordError` 为裸 `<Text className="text-sm mt-2">`，inline 上边距失效 | #3614 只断言 40923 错误文本存在，不查其块级容器与 `mt-2` | 顶部 `formMessage`（已是 View 块级，不受影响）；weapp 40923 顶部错误 | `passwordError` 外层 `<View className="mt-2" data-testid="account-cancel-password-error-block">` | R1 H5 用例 mock 40923 后断言 `PASSWORD_ERROR_BLOCK=1` 与文本；旧结构下该断言为 0 | R1 渲染+错误交互断言；保留错误映射不变 |
| weapp `confirmHint` 的 `mt-2` 不生效（与上方账号/后续块无预期间距） | weapp 打开 `/pages-weapp/account-cancel/index` | weapp `Text` 为 inline；裸 `Text mt-2` 不产生块级上边距 | 既有测试只查文案，未验证块级包装 | 本页其它裸 `Text mt-*`（密码区仅 H5） | 双端共用 `<View className="mt-2">` 包裹 `confirmHint` | R1 weapp 用例 `WEAPP_HINT_BLOCK=1`；weapp 无密码区 `WEAPP_PASSWORD_ABSENT=1` | R1 weapp 布局断言 + R2 weapp 构建探针 |
| 修复时误恢复/保留已移除的确认输入或确认错误（#3614 已移除） | 复用旧代码/回退 JSX | 误以为需要修旧 confirmError 而重新引入 `confirmText`/`confirmError` | #3630 正文基于旧包，可能误导实现恢复旧控件 | 旧 `account-cancel-confirm-input`/`account-cancel-confirm-error` | 明确不引入确认输入/确认错误，仅在 `confirmHint`/密码区做块级包裹 | R1 H5/weapp 均断言 `*_CONFIRM_INPUT_ABSENT=1`、`*_CONFIRM_ERROR_ABSENT=1` | R1 负向 token + 既有 #3614 测试回归（R2） |
| 修复破坏 H5/weapp 平台差异（weapp 重新出现密码框/标签） | 包裹时误删 `!env.isMiniProgram` 分支或误放标签到分支外 | 跨端共享 JSX 分支边界处理粗心 | 既有测试测了 weapp 无密码框，但若改动分支可能回归 | `account-cancel-password-label` / `password-input` / `password-error` | 密码区（含新 View 包裹）严格留在 `!env.isMiniProgram` 内；weapp 分支不渲染 | R1 weapp 用例 `WEAPP_PASSWORD_ABSENT=1`、`WEAPP_CONFIRM_ERROR_ABSENT=1`；H5 用例密码框/标签均存在 | R1 双端用例 + `docs/cases/h5-weapp-differences.md` A34 口径不变 |
| 布局修复引入原生 HTML 标签或 weapp 样式禁区类导致 weapp 静默失效 | 用 `<div>`/`<span>` 或 Tailwind 变体/任意值/space-y 等替代 Taro 组件/样式 | 误把 H5 调试写法带入共享 JSX | 仅 jsdom 渲染不验证 weapp 构建与 wxml 原生标签 | 共享页所有控件/布局 | 仅使用 Taro `View`/`Text` 与既有 `mt-2`/`mt-4` 标准类，不新增禁区类 | R2 `CANCEL3630_WEAPP_RAW_HTML_COUNT=0`、`H5_BUILD_EXIT=0`、`WEAPP_BUILD_EXIT=0`、ESLint/Vitest 回归 | R2 双端 fresh build + wxml 探针 + ESLint |
| 改动引入 JS/JSX 语法或 `no-undef` 错误 | 手改 JSX 标签/属性失配或测试引用未定义变量 | 编辑错误/测试 mock 不全 | 仅靠旧测试或缓存可能漏检 | 变更源文件 + 新测试文件 | R2 ESLint 覆盖两文件并跑定向 vitest（新 + 既有 3614/3169 回归） | R2 `CANCEL3630_ESLINT_EXIT=0`、`ESLINT_UNDEF=0`、`REGRESSION_VITEST_EXIT=0` | R2 合同行 + pre-ready gate |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 注销页提示/标签/错误行改为独立块级容器（`View` 包裹，保留 `mt-2`/`mt-4`）：H5 `confirmHint` 与 `登录密码` 分属独立块级父容器且标签父级含 `mt-4`，40923 `passwordError` 在 `mt-2` 块级容器内；weapp `confirmHint` 为块级且无密码区/无确认输入与确认错误；修前 inline 结构可证伪负例 | `frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx` | `bash scripts/verify-3630.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `screen`，`MemoryRouter` `/account-cancel`，`@testing-library/react`） | H5 `isMiniProgram=false` + `/users/me` phone=`13800008926` + 409/40923；weapp `isMiniProgram=true`；修前 `LegacyInlineLayout` 负例 | mobile H5 + weapp 共享 JSX（jsdom 双分支渲染，`View`→`div` / `Text`→`span` 与 `taro-shim.js` 一致） | H5：无确认输入/确认错误；`confirm-hint` 父级为带 `mt-2` 的 `div`；`password-label` 父级为带 `mt-4` 的 `div`；hint/label 父容器不同；40923 错误在带 `mt-2` 的 `div`；weapp：hint 块级、无密码标签/输入/错误、无确认输入/错误；修前 inline 负例 `blockOwned=false` | `bash scripts/verify-3630.sh r1` → `docs/evidence/3630/R1-render-block-layout.txt` |
| R2 变更源文件与测试 ESLint（`no-undef=0`）+ 定向 vitest 回归（新 3630 + 既有 3614/3169）+ fresh H5/weapp 构建 + weapp wxml 原生 HTML 探针 | `scripts/verify-3630.sh`、`frontend-mobile/src/pages/AccountCancel.jsx`、`frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx` | `bash scripts/verify-3630.sh r2`（Node 22；重命令经 `heavy-run.sh --scope host`） | fix commit 后干净工作树；Node 22；frontend-mobile 依赖可用 | H5 + weapp 构建与移动端定向回归渲染 | ESLint exit 0 且 `no-undef=0`；定向 vitest exit 0；`build:h5` / `build:weapp` exit 0；`dist-weapp` wxml（排除 `base.wxml`）原生 HTML 交互/媒体标签命中 0 | `bash scripts/verify-3630.sh r2` → `docs/evidence/3630/R2-lint-build-regression.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `screen` 断言块级容器关系、40923 错误态、weapp 分支与修前 inline 可证伪负例 |
| R2 | render+command | ESLint + 定向 vitest（新测试 + 既有 3614/3169 回归）+ fresh H5/weapp 构建 + wxml 原生 HTML 探针 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|--------|----------------------|-------------------|-----------------------|------------|----------------------------|
| R1 | jsdom + `MemoryRouter` `/account-cancel` + platform mock；H5 `isMiniProgram=false`，`/users/me` 返回 `phone=13800008926`；提交返回 409/40923（`message='注销确认失败，请重新输入密码'`）；weapp `isMiniProgram=true`；`LegacyInlineLayout` 负例（相邻裸 `Text` span 同父卡片 div） | `bash scripts/verify-3630.sh r1`（vitest `account-cancel-3630.test.jsx -t AC3630`） | `docs/evidence/3630/R1-render-block-layout.txt`（文本：provenance + tokens + RESULT） | exit 0；首行 provenance；末行 `RESULT: PASS`；`CANCEL3630_H5_RENDER_ERRORS=0` `CANCEL3630_H5_CONFIRM_INPUT_ABSENT=1` `CANCEL3630_H5_CONFIRM_ERROR_ABSENT=1` `CANCEL3630_H5_HINT_BLOCK=1` `CANCEL3630_H5_LABEL_BLOCK=1` `CANCEL3630_H5_LABEL_MT4=1` `CANCEL3630_H5_HINT_LABEL_SEPARATE_BLOCKS=1` `CANCEL3630_H5_PASSWORD_ERROR_BLOCK=1` `CANCEL3630_H5_LEGACY_INLINE_RED=1` `CANCEL3630_WEAPP_RENDER_ERRORS=0` `CANCEL3630_WEAPP_HINT_BLOCK=1` `CANCEL3630_WEAPP_PASSWORD_ABSENT=1` `CANCEL3630_WEAPP_CONFIRM_ERROR_ABSENT=1` `CANCEL3630_VITEST_EXIT=0` | H5 仍无块级包裹（hint/label 共享父级或父级非块级/无 `mt-2`/`mt-4`）→ 对应 `*_BLOCK`/`*_MT4`/`*_SEPARATE_BLOCKS` 归零；`passwordError` 未包块级 → `PASSWORD_ERROR_BLOCK` 归零；页面出现确认输入/确认错误 → `*_ABSENT` 归零；weapp 渲染密码区 → `WEAPP_PASSWORD_ABSENT` 归零；修前 inline 负例被误判为通过 → `LEGACY_INLINE_RED` 归零；vitest 失败 → `VITEST_EXIT` 非 0 |
| R2 | fix commit 后干净工作树；Node 22；`AccountCancel.jsx` + `account-cancel-3630.test.jsx`；定向 vitest 回归（3630 + 3614 + 3169）；fresh `dist-h5`/`dist-weapp` 与 wxml 探针 | `bash scripts/verify-3630.sh r2`（ESLint + 定向 vitest + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3630/R2-lint-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`CANCEL3630_ESLINT_EXIT=0` `CANCEL3630_ESLINT_UNDEF=0` `CANCEL3630_REGRESSION_VITEST_EXIT=0` `CANCEL3630_H5_BUILD_EXIT=0` `CANCEL3630_WEAPP_BUILD_EXIT=0` `CANCEL3630_WEAPP_RAW_HTML_COUNT=0` | ESLint 失败或 `no-undef>0` → 对应 `ESLINT_*` 非期望值；定向 vitest 失败或回归失败 → `REGRESSION_VITEST_EXIT!=0`；H5/weapp 构建失败 → 对应 `*_BUILD_EXIT!=0`；wxml 含原生 HTML 交互/媒体标签 → `WEAPP_RAW_HTML_COUNT!=0`；跑全量套件命中 P20 `E_LOCAL_FULL_SUITE` |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3630`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在该产物内出现且值等于合同期望值。
- ID set：R1 `{CANCEL3630_H5_RENDER_ERRORS, CANCEL3630_H5_CONFIRM_INPUT_ABSENT, CANCEL3630_H5_CONFIRM_ERROR_ABSENT, CANCEL3630_H5_HINT_BLOCK, CANCEL3630_H5_LABEL_BLOCK, CANCEL3630_H5_LABEL_MT4, CANCEL3630_H5_HINT_LABEL_SEPARATE_BLOCKS, CANCEL3630_H5_PASSWORD_ERROR_BLOCK, CANCEL3630_H5_LEGACY_INLINE_RED, CANCEL3630_WEAPP_RENDER_ERRORS, CANCEL3630_WEAPP_HINT_BLOCK, CANCEL3630_WEAPP_PASSWORD_ABSENT, CANCEL3630_WEAPP_CONFIRM_ERROR_ABSENT, CANCEL3630_VITEST_EXIT}`；R2 `{CANCEL3630_ESLINT_EXIT, CANCEL3630_ESLINT_UNDEF, CANCEL3630_REGRESSION_VITEST_EXIT, CANCEL3630_H5_BUILD_EXIT, CANCEL3630_WEAPP_BUILD_EXIT, CANCEL3630_WEAPP_RAW_HTML_COUNT}`。
- language：用户文案逐字断言「登录密码」「将注销手机号 138****8926 绑定的账号，注销后不可恢复」「注销确认失败，请重新输入密码」；页面不得出现 `请输入「注销账号」以确认` 的确认输入/确认错误节点。
- derived values：布尔标志为 1 或 0；`*_EXIT=0`、`*_UNDEF=0`、`*_RAW_HTML_COUNT=0`。
- title/section order：R1 先等待 `/users/me` 只读账号加载（`138****8926`）再断言布局；40923 错误态先输入密码再点击提交并 `waitFor` 错误节点；weapp 用例在 `env.isMiniProgram=true` 下独立渲染。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3630` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3630.sh r1` | `docs/evidence/3630/R1-render-block-layout.txt` | `CANCEL3630_H5_RENDER_ERRORS=0` `CANCEL3630_H5_CONFIRM_INPUT_ABSENT=1` `CANCEL3630_H5_CONFIRM_ERROR_ABSENT=1` `CANCEL3630_H5_HINT_BLOCK=1` `CANCEL3630_H5_LABEL_BLOCK=1` `CANCEL3630_H5_LABEL_MT4=1` `CANCEL3630_H5_HINT_LABEL_SEPARATE_BLOCKS=1` `CANCEL3630_H5_PASSWORD_ERROR_BLOCK=1` `CANCEL3630_H5_LEGACY_INLINE_RED=1` `CANCEL3630_WEAPP_RENDER_ERRORS=0` `CANCEL3630_WEAPP_HINT_BLOCK=1` `CANCEL3630_WEAPP_PASSWORD_ABSENT=1` `CANCEL3630_WEAPP_CONFIRM_ERROR_ABSENT=1` `CANCEL3630_VITEST_EXIT=0` | 同左 | H5 hint/label/错误行非块级或共享父级或 `mt-2`/`mt-4` 缺失；出现确认输入/确认错误；weapp 渲染密码区；修前 inline 负例未被判红；vitest 非 0，均使对应 token 非期望值即 FAIL | dev |
| R2 | `bash scripts/verify-3630.sh r2` | `docs/evidence/3630/R2-lint-build-regression.txt` | `CANCEL3630_ESLINT_EXIT=0` `CANCEL3630_ESLINT_UNDEF=0` `CANCEL3630_REGRESSION_VITEST_EXIT=0` `CANCEL3630_H5_BUILD_EXIT=0` `CANCEL3630_WEAPP_BUILD_EXIT=0` `CANCEL3630_WEAPP_RAW_HTML_COUNT=0` | 同左 | ESLint 失败或 `no-undef>0`；定向/回归 vitest 失败；H5/weapp 构建失败；wxml 命中原生 HTML 交互/媒体标签；跑全量套件触发 P20 `E_LOCAL_FULL_SUITE` | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3630/R1-render-block-layout.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3630/R2-lint-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 当前实现 = `frontend-mobile/src/pages/AccountCancel.jsx:339-363`（`confirmHint` / `登录密码` / `passwordError` 裸 `<Text>`；`frontend-mobile/src/taro-shim.js:4-5` `View='div'`、`Text='span'`）；② UI 目标口径 = `docs/spec/ui/ui.md:2069-2104` §2.26（H5 可选密码框、weapp 不渲染密码框、H5 40923 密码框下行内错误）；③ 平台差异权威 = `docs/cases/h5-weapp-differences.md:60` A34（H5 保留密码框 / weapp 不显示，均无确认输入）；④ #3614 已落地事实 = `d7a7cfa8b` / merge `872a7819b`（已在 `origin/develop`，不在 `origin/main` 1.0.138）；⑤ 既有回归 = `frontend-mobile/scripts/page-smoke/account-cancel-3614.test.jsx`、`account-cancel-3169.test.jsx`（不修改，R2 运行）。
- **差异核对（开工即做）**：`git fetch origin --prune`；`git log -1 -- frontend-mobile/src/pages/AccountCancel.jsx`；`git grep -n 'account-cancel-password-label\|account-cancel-password-error-block\|CANCEL3630_' origin/develop`（应 0 命中）；若开工时发现该页已改为块级 `View` 包裹（他人已落地同修复），按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖；若发现 `env.isMiniProgram` 分支被改动导致 weapp 重新出现密码区，按 plan_gap 回 Architect，不自行改变 A34。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`）**

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/users/me` | `backend/main.go` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行；`AccountCancel.jsx` 既有只读账号请求 | 只读引用（测试 mock `/users/me`；不改端点/响应结构） |
| `POST /api/user/account/cancel` | `backend/main.go` 路由注册；`bash scripts/api-endpoint-check.sh --extract` 含该行；`AccountCancel.jsx` 既有注销请求 | 只读引用（测试 mock 409/40923；不改请求体/端点） |

  `bash scripts/api-endpoint-check.sh --extract | grep -E '^(GET|POST) /api/(users/me|user/account/cancel)$'` 输出上述 2 条完整路径，均存在于 `backend/main.go`；`bash scripts/api-endpoint-check.sh --check tmp/plan-3630.md` 须 `OK=4 UNKNOWN=0 TOTAL=4`（端点表 2 条 + 正文引用去重后共 4 次命中，全部已知）。
- **工具预检**：页面 smoke 使用 vitest + jsdom + `@tarojs/components` → `src/taro-shim.js` + `@tarojs/taro` → `scripts/page-smoke/taro-stub.js`；**盲区**：jsdom 不加载 Tailwind 计算样式、不执行真实微信原生渲染/真机，因此 R1 断言 DOM 结构（`Text`→`span` 父级必须是带 `mt-*` 的块级 `View`→`div`）而非真实视觉像素；R2 以 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真机复测属部署侧验收。`select-checks.sh` 输出见头部；未选模块按内联最小步骤处理，记录 `SKIP:CHECK_NOT_SELECTED` 于 Decision Lock。analyze 阶段只读，未运行任何重命令。
- **损坏输入拒绝规则**：`/users/me` 失败或无手机号时回退 `当前登录账号` 且不得阻断提交（既有 #3614 语义，R2 回归保留）；40923 仅在 H5 落 `passwordError`、weapp 落顶部 `formError`（既有语义，R1 验证 H5）；不引入新的输入解析逻辑。
- **数据初始化/执行顺序**：修改 `AccountCancel.jsx` 三处块级包裹 → 新增 `account-cancel-3630.test.jsx` → 新增 `scripts/verify-3630.sh` → fix commit 后在干净工作树运行 `bash scripts/verify-3630.sh all` 生成 R1/R2 产物 → 生成 `docs/evidence/3630/evidence.json` 与 `docs/evidence/3630/pre-ready-3630.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 修复点限定为 `AccountCancel.jsx` 三处块级 `View` 包裹（`confirmHint`、H5 `登录密码` 标签、H5 `passwordError`），保留原 `mt-2`/`mt-4` 间距类与 `data-testid`；不恢复已由 #3614 移除的确认输入/确认错误 | Architect（Issue #3630 建议 + `docs/spec/ui/ui.md` §2.26） | 已锁定：H5 `confirmHint` 与标签独立块级父容器；weapp 无密码区（A34） | 无 |
| D2 不改后端/API/DB/migration/其他页面/平台显隐逻辑；`env.isMiniProgram` 分支与 A34 保持 #3614 口径 | Architect（Issue #3630 仅 weapp/H5 排版缺陷） | 已锁定：`## Out of Scope` 显式排除后端、端点、文档、其他页面、确认输入恢复 | 开工发现后端/契约不一致 → 回 Architect，不擅自改 |
| D3 测试必须真实 `render(` + `fireEvent` + `screen` 断言 DOM 块级容器关系，并带修前 inline 可证伪负例；禁止只用文本/构建/字符串扫描代替布局验证 | Architect（verification-matrix §2.1 UI 行） | 已锁定：R1 含 14 个 token 与 `LegacyInlineLayout` 负例；R2 仅补 lint/构建/探针，不冒充布局证据 | 无 |
| D4 不修改核心文档（`docs/spec/ui/ui.md`、`docs/cases/h5-weapp-differences.md`、`docs/spec/api/api.md`）：现有文档已定义平台差异与错误行语义，属实现对齐而非规格变更 | Architect | 已锁定：无 `## Core Update`，Files 不含文档；若评审要求补「块级容器」文字说明，另立 Follow-up 不阻塞本单 | 无 |
| D5 不翻转既有断言：不修改 `account-cancel-3614.test.jsx` / `account-cancel-3169.test.jsx`；新增专用 `account-cancel-3630.test.jsx`；R2 运行三者定向回归；不跑全量 `npm run smoke` / `go test ./...` / 全量 pre-ready | Architect | 已锁定：R2 只跑定向回归 + ESLint + 双端构建 + wxml 探针；全量回归由批次 gate 承担 | 既有回归失败 → 核对是否本单引入，不修改既有断言 |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤（`SKIP:CHECK_NOT_SELECTED`）；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `api-path-check` | Architect | 已登记；无未知业务标签 | 无 |
| D7 证据 runner 按 #3046 契约：`scripts/verify-3630.sh` `source scripts/verify-lib.sh`，产物写 `docs/evidence/3630/R*.txt`（非 tmp），首行 provenance 末行 `RESULT: PASS`，重命令经 `heavy-run.sh --scope host`；`docs/evidence/3630/plan.md` 与 Accepted Plan 评论一致 | Architect | 已锁定：Evidence Contract / Artifact Provenance / Files 均按此声明 | 对账失败按 `verify_lib_finish` 返回 FAIL，不放行 |

## Out of Scope

- 不恢复#3614 已移除的逐字确认输入框/`confirmError`（Issue 正文基于 1.0.138 旧包形态；当前 develop 无该控件，本单只防同类 inline 回归，不改变交互）。
- 不改后端任何代码（`backend/` 无 diff）：不改 `user_account_cancel.go` 的请求字段可选化/错误码/频控/锁定/IAM 终态写；不改 API 契约、模型、数据库/migration。
- 不改 `AccountCancel.jsx` 的只读账号展示文案、脱敏规则、`/users/me` 请求逻辑、错误映射/阻断卡片/跳转路由/倒计时/终态按钮、提交 body 与成功清理会话逻辑。
- 不改 `docs/spec/ui/ui.md` / `docs/cases/h5-weapp-differences.md` / `docs/spec/api/api.md` 等核心文档；不新增 H5↔weapp 平台差异（保持 A34）。
- 不改 `account-cancel-3614.test.jsx` / `account-cancel-3169.test.jsx` / `account-cancel-entry-3612.test.jsx`；不改其他页面或 PC 端。
- 不运行全量 `npm run smoke` / `go test ./...` / 全量 pre-ready 本地重复 gate；全量回归由批次 gate 承担；analyze 阶段不运行任何重命令。
- 不含预生产部署/小程序上传/真机复测（部署侧验收由后续流程执行；preprod 旧包在 #3614 发布后自然消除旧 `confirmError` 形态）。

### Workload

- Size: S
- Basis: 1 个前端源文件（`AccountCancel.jsx` 三处 JSX 块级包裹）+ 1 个新 page-smoke 布局测试 + 1 个新证据 runner + 2 条证据合同行；无后端/迁移/文档/配置改动
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/src/pages/AccountCancel.jsx`
- `frontend-mobile/scripts/page-smoke/account-cancel-3630.test.jsx`
- `scripts/verify-3630.sh`

证据产物：

- `docs/evidence/3630/plan.md`
- `docs/evidence/3630/R1-render-block-layout.txt`
- `docs/evidence/3630/R2-lint-build-regression.txt`
- `docs/evidence/3630/evidence.json`
- `docs/evidence/3630/pre-ready-3630.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*


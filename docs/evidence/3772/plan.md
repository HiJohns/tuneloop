## Accepted Plan (Rev 1)

Issue: #3772 — [Bug] checkout-post-order-3172 R4-1 基线失败：weapp 确认订单 requires_assessment=false 未跳转支付页（#3727 后）
Checks-Index: v1

Tags: bug, code:js

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:js" --files "frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx,scripts/verify-3772.sh" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/frontend-diag.md` / `prompts/checks/diag-feasibility.md`。
> `WARN:CHECK_CAP dropped=...`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`；`frontend-diag` / `diag-feasibility` 不触发（本单无 JS 运行时错误、无 console 诊断新增）。核心文档、迁移、i18n、API 契约、前端可达性由只读核对与 R1–R3 覆盖。
> **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / `plan-lint`），未运行 `vitest` / `npm` / `eslint` / `make` / 全量 pre-ready，未创建 worktree；运行期/渲染/构建/运行器证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> **端点**：本单不改任何 API 端点、请求或响应；不新增路由。

## 0. 现状核对与根因（只读）

| # | 事实 | 位置（baseline `origin/develop` @ `cf20d03f2`） | 结论 |
|---|------|-----------------------------------------------|------|
| F1 | 失败测试为 `checkout-post-order-3172.test.jsx` 的 R4-1：weapp `requires_assessment=false` 时应 `Taro.redirectTo('/pages-weapp/payment/index?type=rent&id=o-3172')`，实际停在 Checkout | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:57-96` | 测试行为与 Issue 复现一致 |
| F2 | 测试夹具的地址桩**存在且为默认地址**：`fixtures.addresses = [address]`，`address.is_default = true`；`installFetchMock()` 对 `/user/addresses` 返回 `{ list: fixtures.addresses }`；测试的 `stubCheckoutApi()` 只拦截下单 POST，其余请求（含地址 GET）委托 `baseFetch` | `frontend-mobile/scripts/page-smoke/fixtures.js:57-70,152`；`frontend-mobile/scripts/page-smoke/mock-platform.js:18`；`frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:20-34` | **排除**「测试没有地址桩 / 无默认地址」假设；桩数据完整 |
| F3 | `AddressSelector` 在挂载后**异步**执行 `addressesApi.list()`，拿到 `is_default` 地址后调用 `onChange(def)`；该组件只在 Checkout 的 `loading` 结束后才挂载 | `frontend-mobile/src/components/AddressSelector.jsx:72-87`；`frontend-mobile/src/pages-weapp/Checkout.jsx:431-434,660`；`frontend-mobile/src/pages/Checkout.jsx` 同构 | #3727 设计为「页面显示后异步自动选中默认地址」，不是同步预取 |
| F4 | 旧测试的 readiness 只等待页面出现 `应付`；`应付` 在 `loading=false` 渲染时立即出现，此时 `AddressSelector` 的地址请求/状态回填尚未完成。测试随即点击「提交订单」，`selectedAddress` 仍为 `null` → `dialog.alert('请选择收货地址')` + 提前 `return`，`Taro.redirectTo` 不会调用 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:41-62`；`frontend-mobile/src/pages-weapp/Checkout.jsx:275-278` | **根因是测试夹具的异步等待缺口（race）**；不是 #3727 产品逻辑回归 |
| F5 | #3727 新增/改写的四实例测试明确等待默认地址摘要 `修改` 出现后再提交，证明异步自动选中的正确 readiness 是「地址摘要已选中」，不是仅「应付」出现 | `frontend-mobile/scripts/page-smoke/address-selector-3727.test.jsx:405-421,427-431,449-454` | 同仓既有测试先例已给出正确等待条件 |
| F6 | 同一文件内 R4-2/R4-3/R4-4、R5-1/R5-2/R5-3、R7-1..4 共用 `renderWeappCheckout` / `renderH5Checkout`；任一用例都可能因同一计时窗口出现偶发失败，不能只补 R4-1 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:41-62,88-296` | 修复必须落在共享 helper，覆盖 weapp 与 H5 两个渲染入口及全部 11 个用例 |

**根因判定（Decision Lock D1）**：`AddressSelector.autoSelectDefault` 的异步行为符合 #3727 Accepted Plan；`fixtures.addresses` 已有 `is_default:true` 的数据；失败的直接原因是旧测试 `renderWeappCheckout` / `renderH5Checkout` 在「应付」出现后就立即提交，未等待默认地址摘要回填。本单只修测试夹具与验证运行器，不修改产品代码。

## 1. 修复设计（测试夹具层）

### 1.1 修改 `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`

- 新增/提取一个共享 readiness helper（或直接内联到两个 render helper），在 `renderWeappCheckout` 与 `renderH5Checkout` 中等待：
  1. `document.body.textContent` 含 `应付`（页面结算区域已渲染）；
  2. `document.body.textContent` 含默认地址收件人 `测试收货人`（`fixtures.address.recipient_name`）；
  3. `document.body.textContent` 含 `修改`（`AddressSelector` 已进入「已选地址摘要 + 修改」态，等价于 `selectedAddress` 已由 `onChange` 回填）。
- 等待使用现有 `@testing-library/react` 的 `waitFor(..., { timeout: 5000 })`，不引入新依赖/新 sleep/任意固定延时；默认地址未回填时让测试直接超时失败（fail-closed），不得吞掉。
- 保留所有现有测试断言（R4-1..R4-4、R5-1..R5-3、R7-1..R7-4）不放宽、不删除；R4-1 仍断言 `Taro.redirectTo` 首次调用 URL 精确为 `/pages-weapp/payment/index?type=rent&id=o-3172`；R4-2/R4-3 仍断言评测路径与 fail-closed；R4-4/R5-3 仍断言批量路径；R7 仍断言两端文案。
- 仅改测试准备/等待逻辑，不改 `stubCheckoutApi` 的下单响应；继续使用现有 `installFetchMock()` 提供的默认地址数据，不在测试内重复造一份地址快照（避免与 fixture 漂移）。
- 增加简短注释引用 `#3772` 与 `#3727`：`AddressSelector.autoSelectDefault` 异步拉取默认地址；必须先等待摘要回填再点击提交。

### 1.2 新增 `scripts/verify-3772.sh`（证据运行器）

- `source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3772`，末尾 `verify_lib_finish 3772` 对账并输出 `RESULT: PASS|FAIL`。
- 支持 `r1|r2|r3|all`；重命令逐条经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；Node 22 探测；`frontend-mobile/node_modules` 缺失时按既有方式链接主树依赖（缺失则 `MISSING_INFRA` exit 2）。
- `r1`：`frontend-mobile` 下运行 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-post-order-3172.test.jsx`，采集测试退出码、passed/failed 数、11 个用例的既有 emit token；产出 `docs/evidence/3772/R1-checkout-post-order.txt`。
- `r2`：`frontend-mobile` 下运行 `npm run smoke`（全量 page-smoke，满足 Issue 期望），采集退出码、失败用例数、`checkout-post-order-3172.test.jsx` 通过行；产出 `docs/evidence/3772/R2-smoke-full.txt`。若全量套件出现其他基线失败，必须如实写入失败详情并判红，不得用过滤/token 掩盖。
- `r3`：`frontend-mobile` 下对修改的测试文件运行 `./node_modules/.bin/eslint --no-ignore -f json <test file>`，统计 `no-undef`；产出 `docs/evidence/3772/R3-eslint.txt`。
- 所有产物在 fix commit 后的干净工作树生成；运行器不修改产品文件。

## Dependencies

无

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 共享 readiness 等待默认地址回填后，R4-1 weapp 提交直达支付页；同一 helper 覆盖 R4/R5/R7 全部 11 个用例 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`、`scripts/verify-3772.sh` | `bash scripts/verify-3772.sh r1`（vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`） | jsdom + fetch 桩：`fixtures.addresses` 含 `is_default:true`；weapp/H5 Single/Batch；R4-1 在默认地址摘要回填后点击「提交订单」 | 移动端 weapp + H5（测试夹具层） | 11 个用例全部通过；R4-1 `Taro.redirectTo` URL 为 `/pages-weapp/payment/index?type=rent&id=o-3172`；R4-2/R4-3 仍分别跳评测页；R4-4/R5/R7 断言保持通过；`R1_VITEST_EXIT=0`、`R1_TESTS_PASSED=11`、`R1_TESTS_FAILED=0`、`R1_WEAPP_SUBMIT_PAY=1`、`R1_H5_SUBMIT_PAY=1`、`R1_WEAPP_BATCH_PAY=1` | `bash scripts/verify-3772.sh r1` → `docs/evidence/3772/R1-checkout-post-order.txt` |
| R2 全量 page-smoke 回归退出码 0（Issue 明确期望） | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`、`scripts/verify-3772.sh` | `bash scripts/verify-3772.sh r2`（`npm run smoke`，含真实 `render` 回归） | Node 22；`frontend-mobile` 全量 `vitest.config.js` 用例（含新增/既有 181 个测试文件；不筛选跳过） | 移动端 H5 + weapp | 全量 smoke exit 0；`R2_SMOKE_EXIT=0`、`R2_TESTS_FAILED=0`、`R2_POST_ORDER_FILE_PASS=1`；`checkout-post-order-3172.test.jsx` 通过行存在；无其他失败 | `bash scripts/verify-3772.sh r2` → `docs/evidence/3772/R2-smoke-full.txt` |
| R3 修改的测试文件定向 ESLint 无 `no-undef` | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`、`scripts/verify-3772.sh` | `bash scripts/verify-3772.sh r3`（ESLint JSON 统计） | 修后工作树；Node 22；`--no-ignore` 仅检查本单修改的测试文件 | `code:js` 静态检查 | `R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0` | `bash scripts/verify-3772.sh r3` → `docs/evidence/3772/R3-eslint.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor`：weapp/H5 确认订单页默认地址回填后提交与下单后路由断言 |
| R2 | render | 全量 page-smoke 真实 render 回归，证明基线失败消除且无其他用例回归 |
| R3 | static | ESLint 静态检查 `no-undef`；不替代 R1/R2 运行期证据 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 现有 `installFetchMock()` 返回 `fixtures.addresses = [address]`（`address.is_default:true`、`recipient_name:'测试收货人'`）；`stubCheckoutApi()` 拦截下单与批量下单的 POST 请求；weapp/H5 路由入口 `/weapp-checkout?id=inst-1`、`/checkout?id=inst-1`、批量入口 | `bash scripts/verify-3772.sh r1`（`vitest run --config vitest.config.js scripts/page-smoke/checkout-post-order-3172.test.jsx`） | `docs/evidence/3772/R1-checkout-post-order.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_VITEST_EXIT=0`、`R1_TESTS_PASSED=11`、`R1_TESTS_FAILED=0`、`R1_WEAPP_SUBMIT_PAY=1`、`R1_H5_SUBMIT_PAY=1`、`R1_WEAPP_BATCH_PAY=1`；运行器自检无 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` | 若只等待 `应付` 而不等默认地址摘要回填，R4-1 点击时 `selectedAddress=null` → 不调用 `Taro.redirectTo`，测试失败/超时或 `R1_WEAPP_SUBMIT_PAY` 非 1；任一用例失败 → `R1_VITEST_EXIT` 非 0 或 `R1_TESTS_FAILED` 非 0 |
| R2 | 修后干净工作树；Node 22；`frontend-mobile` 全量 page-smoke（`scripts/page-smoke/**/*.test.jsx`），含 `checkout-post-order-3172.test.jsx` 的 11 个用例 | `bash scripts/verify-3772.sh r2`（`npm run smoke`） | `docs/evidence/3772/R2-smoke-full.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SMOKE_EXIT=0`、`R2_TESTS_FAILED=0`、`R2_POST_ORDER_FILE_PASS=1`；输出含 `checkout-post-order-3172.test.jsx` 通过行；运行器自检无 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` | 全量 smoke 任一测试失败、输出无目标文件通过行、`R2_SMOKE_EXIT` 非 0 或 `R2_TESTS_FAILED` 非 0 → FAIL；不得以过滤命令冒充全量 |
| R3 | 修后 `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`；Node 22；ESLint `--no-ignore -f json` | `bash scripts/verify-3772.sh r3` | `docs/evidence/3772/R3-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0`；运行器自检无 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` | ESLint 非 0、JSON 解析失败或 `no-undef` 计数大于 0 → 对应 token 非期望值或 exit 非 0 |

### Assertions（G0 通用口径）

- **provenance**：三份 artifact 首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3772`，`dirty` 必须为 false）；必须在 fix commit 之后的干净工作树生成。
- **对账**：token 唯一源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish 3772` 调用 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` / `BAD_ARTIFACT` → 末行必须 `RESULT: FAIL`。
- **derived values**：`R1_TESTS_PASSED`/`R1_TESTS_FAILED` 由 vitest 实际汇总输出（`Tests ... passed/failed`）解析；`R1_WEAPP_SUBMIT_PAY=1` 等由测试内 `process.stdout.write` emitter 读取，禁止从断言文本推断；`R2_POST_ORDER_FILE_PASS=1` 由全量 smoke 日志中目标测试文件 `✓` 行判定；`R3_ESLINT_UNDEF` 由 ESLint JSON 中 `ruleId==="no-undef"` 计数。
- **自检结论断言**：runner 输出任何 `FAIL` / `ERROR` / `MISMATCH` / `ANOMALY` 自检行（如 `CHECK:*=MISMATCH`）时，该 G0 行必须失败，不能只看末行结果。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → P20 判红（本单不动后端）。
- **禁止替代证据**：R1 必须保留真实 `render(` + `fireEvent` + `waitFor`；R2 必须是 `npm run smoke` 全量退出码；不得用源码 grep、单用例过滤或构建通过替代。

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3772/R1-checkout-post-order.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3772/R2-smoke-full.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3772/R3-eslint.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3772/pre-ready-3772.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3772.sh r1` | `docs/evidence/3772/R1-checkout-post-order.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R1_VITEST_EXIT=0` `R1_TESTS_PASSED=11` `R1_TESTS_FAILED=0` `R1_WEAPP_SUBMIT_PAY=1` `R1_H5_SUBMIT_PAY=1` `R1_WEAPP_BATCH_PAY=1` | 6 个 token 取断言列值 | 只等待 `应付` 不等默认地址摘要：R4-1 停在 Checkout、`Taro.redirectTo` 未调用、测试失败/超时；任一用例失败或 emit token 非 1 → `R1_TESTS_FAILED` 非 0 或 exit 非 0 | dev |
| R2 | `bash scripts/verify-3772.sh r2` | `docs/evidence/3772/R2-smoke-full.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R2_SMOKE_EXIT=0` `R2_TESTS_FAILED=0` `R2_POST_ORDER_FILE_PASS=1` | 3 个 token 取断言列值 | 全量 smoke 任一测试失败（含 R4-1 未修好）、目标文件无通过行、用过滤命令冒充全量 → `R2_SMOKE_EXIT` 非 0 或 token 非期望值 | dev |
| R3 | `bash scripts/verify-3772.sh r3` | `docs/evidence/3772/R3-eslint.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`R3_ESLINT_EXIT=0` `R3_ESLINT_UNDEF=0` | 2 个 token 取断言列值 | ESLint 报 error、JSON 解析失败、`no-undef` 大于 0 → token 非 0 或 exit 非 0 | dev |

## Input Truth & Tool Preflight

| 输入/工具 | 位置/命令 | 核对结果 |
|---|---|---|
| 需求原文 | Issue #3772 正文：复现命令 `./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-post-order-3172.test.jsx`；1 failed / 10 passed | 已读；期望 R4-1 恢复通过且全量 `npm run smoke` 退出码 0 |
| 测试现状真值 | `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx:41-62,88-296` | 两个 render helper 只等待 `应付`；11 个用例共用；R4-1 首个失败点恰在 `selectedAddress` 空值拦截 |
| 地址夹具真值 | `frontend-mobile/scripts/page-smoke/fixtures.js:57-70,152`；`frontend-mobile/scripts/page-smoke/mock-platform.js:18`；测试 `stubCheckoutApi`:20-34 | `fixtures.addresses` 含 1 条 `is_default:true` 地址（`测试收货人`）；测试的包装 fetch 将地址请求交回 `installFetchMock`；夹具无缺口 |
| 产品现状真值 | `frontend-mobile/src/components/AddressSelector.jsx:72-87`；`frontend-mobile/src/pages-weapp/Checkout.jsx:275-278,431-434,660`；`frontend-mobile/src/pages/Checkout.jsx` 同构 | `autoSelectDefault` 挂载后异步 `addressesApi.list()` → `onChange(def)`；页面的 `selectedAddress` 空值拦截在 275-278 行；符合 #3727 Access Plan 的异步自动选中要求 |
| 同仓先例 | `frontend-mobile/scripts/page-smoke/address-selector-3727.test.jsx:405-421,427-431,449-454`；`docs/evidence/3764/plan.md` D8 / F8 | #3727 测试等待 `修改`（默认地址摘要）后再提交；#3764 在 `cf20d03f2` 上观察到本失败并另立本单 |
| 基线 | `git log -1 --oneline` → `cf20d03f2 docs: update blog for batch completion`；`git log --oneline -- frontend-mobile/src/pages-weapp/Checkout.jsx frontend-mobile/src/components/AddressSelector.jsx` 最新为 `e26089514 fix(issue-3727)` | 产品侧无后续改动；本单只需修测试夹具等待条件 |
| Tool Preflight / 盲区 | 本轮只读（`gh` / `git` / `rg` / `sed` / `cat` / selector / plan-lint）；`/work` 使用 Node 22 + `heavy-run.sh --scope host` 运行 vitest/ESLint | 盲区：jsdom 不验证真实小程序渲染时序；但测试目标为页面路由与默认地址回填后的按钮行为，`waitFor` 等待摘要文本等价于状态就绪；全量 smoke 作为回归兜底 |
| 重命令位置 | `/work` heavy 结点经 `heavy-run.sh --scope host` | 本轮 `/analyze` 不执行任何 vitest/npm/eslint |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|---|---|---|---|
| D1 根因分类 | Architect | **测试夹具等待条件过期**，非产品缺陷：`fixtures.addresses` 已有 `is_default:true` 默认地址；`AddressSelector.autoSelectDefault` 异步回填符合 #3727 Accepted Plan；旧 helper 仅等 `应付` 导致点击早于地址回填。本单不修改任何产品源码 | 若发现默认地址根本未回填，转 `root_cause: plan_gap` 回 Architect；禁止在本单夹带改产品逻辑 |
| D2 修改范围 | Architect | 仅修改 `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`（共享 render helper 等待条件）并新增 `scripts/verify-3772.sh` 与 `docs/evidence/3772/*` 证据 | 若需要改 `AddressSelector`/`Checkout` 产品代码，另立 Issue，不由本单扩面 |
| D3 readiness 条件 | Architect | `renderWeappCheckout` 与 `renderH5Checkout` 都必须同时等到 `应付`、`测试收货人`、`修改` 文本出现（对应 `selectedAddress` 已回填），超时 5000ms；不得使用固定 `sleep`、不得只等 `应付`、不得删除/放宽原有路由断言 | 任一 helper 未等待摘要 → R4/R5 用例判红，回 Architect |
| D4 验证粒度 | Architect | R1 定向 11 用例（真实 render/fireEvent/waitFor）；R2 全量 `npm run smoke`（Issue 期望退出码 0）；R3 修改测试文件 ESLint `no-undef=0`；三行独立产物与 token | 缺少全量 smoke 证据 → 不满足 Issue 期望；不得用定向命令替代 R2 |
| D5 核心文档/i18n | Architect | 本单不改任何产品代码、用户可见文案、API、DB、i18n 或核心文档，不触发 `[Core Update Required]`；不改 `docs/spec/ui/ui.md` / `docs/spec/api/api.md` / `docs/cases/**` | 若审计发现文档冲突，另立文档 Issue，不阻塞本测试夹具修复 |
| D6 selector 告警 | Architect | `WARN:CHECK_CAP dropped=...` 未选模块按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED`；`frontend-diag`/`diag-feasibility` 不触发（无 JS 运行时错误、无 console 诊断）；`code:js` 的 ESLint 由 R3 覆盖 | 不静默忽略；按本单范围执行 |
| D7 全量 smoke 失败处理 | Architect | R2 记录全量套件退出码与实际失败数；若出现 R4-1 之外的基线失败，必须如实判红并在 Work Summary 报告，不得过滤、改断言或把失败写成已完成 | 其他失败另立 Issue，但本单 R2 保持红直至全量 exit 0（Issue 期望） |
| D8 规格边界 | Architect | 规格设计另立 Issue #3727；本单只修已有测试夹具，不改变 `#3727` 的产品语义或 `requires_assessment` 路由合同 | 若需改路由/默认地址产品语义，另立 Issue 并重走 analyze |

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| R4-1 weapp `requires_assessment=false` 提交后未跳转支付页，停在 Checkout | 测试等待 `应付` 后立即点击「提交订单」 | 旧 render helper 未等 `AddressSelector.autoSelectDefault` 异步回填；点击时 `selectedAddress` 仍为 `null` → `请选择收货地址` 拦截 | 旧测试只断言 `waitFor 应付`，没有等待地址摘要状态；未覆盖异步状态就绪 | `renderWeappCheckout` 与 `renderH5Checkout` 共用同一 readiness；影响 R4/R5/R7 共 11 用例 | 测试夹具（wait predicate） | pre-fix R4-1 失败（1 failed / 10 passed）；post-fix R1 11/11 通过 | 共享 helper 强制等待 `测试收货人`/`修改`；R1 常驻 token + R2 全量 smoke |
| 同文件 R4-2/R4-3/R4-4 也可能偶发停在 Checkout | 订阅前默认地址尚未回填 | 同一测试 helper readiness 不足；不是路由逻辑问题 | 之前只观察到 R4-1 失败，未区分测试顺序/计时差异 | 所有 weapp Single/Batch 用例 | 测试夹具 | 修后 R1 `R1_TESTS_PASSED=11` | 所有用例统一 helper；不按用例打补丁 |
| H5 R5-1/R5-2/R5-3 存在同类计时窗口 | 同上，H5 页面同样异步挂载组件 | `renderH5Checkout` 也只等 `应付`；测试顺序变化可能随机失败 | 之前只通过 `waitFor` 文本间接依赖，未显式等地址摘要 | H5 Single/Batch | 测试夹具 | 修后 R1 `R1_H5_SUBMIT_PAY=1` 与 11/11 | 两个平台 helper 同一等待条件；全量 smoke 兜底 |
| 误判为「测试没有地址桩 / 无默认地址」 | 只读查看 `stubCheckoutApi` 未见 address handler | 实际测试包装 fetch 将 GET 委托给 `installFetchMock()`，后者返回 `fixtures.addresses` 且 `is_default:true` | Issue 初步观察只看局部 stub，未追踪 baseFetch | 其他 page-smoke 测试同样依赖 `installFetchMock()` 的地址共享夹具 | 计划/分析层（Input Truth） | 根因表格 F2/F3/F4 与 #3727 测试先例互证 | `Input Truth & Tool Preflight` 要求追踪 `baseFetch`；不改 fixture |
| 误判为 #3727 产品回归而改动 Checkout | 看到 `Checkout.jsx:275` 空地址拦截 | #3727 Accepted Plan 要求挂载后异步自动选中默认地址；#3727 测试显式等 `修改`，证明异步就绪是既定语义 | 未对照 #3727 计划与既有 `address-selector-3727.test.jsx` | `AddressSelector.autoSelectDefault` 的 4 个 Checkout 实例 | 测试夹具（不改产品） | 产品代码 `git diff` 保持为空；R1/R2 仍证明路由合同 | Decision Lock D1/D2 锁定范围；如需产品改动另立 Issue |
| R7 档位文案用例被共享 helper 影响 | 修改 render helper 时若写得过严（例如要求没有地址时不显示） | R7 也使用同一默认地址夹具；只要等待摘要出现即可，不应改断言 | 旧 helper 未覆盖文案用例的异步就绪 | R7-1..R7-4（weapp/H5） | 测试夹具（仅等待） | R1 11/11 与 R7 既有 token 仍通过 | 不改 R7 断言；R1 全文件运行 |
| R4-3 缺失 `requires_assessment` 仍应 fail-closed 跳评测页 | 等待默认地址后提交 | 若只修 R4-1 或改坏提交逻辑，可能误放行支付页 | 旧测试未把默认地址就绪与 fail-closed 路由分开 | R4-2/R4-3 与 R5-2 | 测试夹具（保留原断言） | R1 中 `WEAPP_SUBMIT_ASSESS` / `WEAPP_SUBMIT_MISSING_ASSESS` 仍为 1 | 不改路由断言；R2 全量回归 |
| 全量 smoke 仍因别的 page-smoke 基线失败或本测试偶发失败 | 只跑定向文件就宣告修复 | 未跑完整 `npm run smoke` 无法证明 Issue 期望的退出码 0 | 旧测试只跑单文件；#3764 为避障改跑 3 文件定向回归 | `frontend-mobile/scripts/page-smoke/**/*.test.jsx` 全部 181 文件 | 证据运行器（R2） | 预修复全量失败；修复后 R2 `R2_SMOKE_EXIT=0` + `R2_TESTS_FAILED=0` | R2 强制全量 `npm run smoke`；失败详情如实写入 artifact |
| 测试通过但 ESLint `no-undef` 引入回归 | 修改测试 helper 使用新变量/函数拼错 | 未对修改文件跑定向 lint | 旧工作流只看 vitest | 本单修改的 `.jsx` 测试文件 | 证据运行器（R3） | 修后 `R3_ESLINT_EXIT=0`、`R3_ESLINT_UNDEF=0` | R3 定向 ESLint 常驻，work summary 报 token |

## Out of Scope

- 不修改 `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/components/AddressSelector.jsx`、`frontend-mobile/src/utils/addressFlow.mjs` 等产品代码；根因是测试夹具等待条件，不是已证实的 #3727 产品回归。
- 不修改 `frontend-mobile/scripts/page-smoke/fixtures.js`、`mock-platform.js` 的共享夹具，不新增地址 mock。
- 不修改后端、API、数据库迁移、i18n、核心文档、README 或部署配置。
- 不新增/翻转 R4/R5/R7 之外的测试断言；不删除任何既有测试或 token。
- 不处理 #3764 的 H5 金刚区布局与 #3727 的其他需求（物流费文案、返程地址等）。
- 不在 `/analyze` 执行 vitest/npm/eslint/build/heavy 命令；运行期证据由 `/work` heavy 结点生成。
- 规格设计另立 Issue #3727（本单仅修复既有测试夹具，不改变产品规格与路由合同）。

### Workload

- Size: S
- Basis: 1 个测试文件（`frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx` 共享 render helper 等待默认地址摘要）+ 1 个证据运行器 `scripts/verify-3772.sh`（3 条合同行：定向 11 用例 / 全量 `npm run smoke` / 定向 ESLint）+ 证据与预检文件；无产品代码、无后端、无 API、无迁移、无新依赖。
- Confidence: high（已只读核对失败点 `pages-weapp/Checkout.jsx:275-278`、`AddressSelector.jsx:72-87`、`fixtures.js` 默认地址、`checkout-post-order-3172.test.jsx` 共享 helper、#3727 测试先例 `address-selector-3727.test.jsx:405-431`；`git log` 确认 #3727 后产品文件无变更）。

### Files（变更文件清单）

实现与测试：

- `frontend-mobile/scripts/page-smoke/checkout-post-order-3172.test.jsx`
- `scripts/verify-3772.sh`

证据与计划：

- `docs/evidence/3772/plan.md`
- `docs/evidence/3772/R1-checkout-post-order.txt`
- `docs/evidence/3772/R2-smoke-full.txt`
- `docs/evidence/3772/R3-eslint.txt`
- `docs/evidence/3772/evidence.json`
- `docs/evidence/3772/pre-ready-3772.json`

*Model: DeepSeek V4.1 Flash 1214*


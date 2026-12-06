## Accepted Plan — #3031 page-smoke 基线红：checkout-duplicate-address-2979 用全局员工令牌渲染阻断视图（Rev 1）

Tags: bug, code:frontend, test-fixture

> **Architect 裁定摘要（develop @ `574cdc641`）**
>
> 1. **根因已静态定位（不是页面回归）**：`frontend-mobile/scripts/page-smoke/setup.js:39` 的 `beforeEach` 全局写入
>    `makeToken()`（`role=STAFF` + `oid`/`tid` 非空，见 `mock-platform.js:43-54`）；`#2964`（`28bca204d`）给
>    `frontend-mobile/src/pages-weapp/Checkout.jsx:1312-1330` 加了员工门控 —— `isStaffRole()` 为真直接返回
>    `data-testid="checkout-staff-blocked"` 阻断视图，**不含**地址表单。
>    `checkout-duplicate-address-2979.test.jsx` 的 `renderWeappCheckout()` 依赖
>    `screen.getByPlaceholderText('姓名')`，因此在基线提交上必然超时失败。同类先例：`#2994`
>    （`cart-item-nav-2963.test.jsx` 同一根因，已按「测试夹具补顾客令牌」修复）。
> 2. **对照证据**：同目录已修的 `checkout-address-save-2774.test.jsx:117` 与
>    `identity-gate-3005.test.jsx` 的 `useCustomerToken()` 都显式写顾客令牌，故它们通过；#2979 文件是漏网。
> 3. **修法边界**：**只**在本文件的 `beforeEach` 写顾客令牌（`customerToken()`），**不改**任何 R1/R2/R3 断言、
>    **不改** `setup.js` 全局令牌（`staff-cart-2962.test.jsx` 的员工阻断正向用例依赖它）、**不改**页面门控。
> 4. 本单只改 1 个测试夹具 + 1 个证据脚本；`frontend-mobile/src/**` 零改动（页面行为无缺陷）。

### 0. 现状判定（逐条，代码为据）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/scripts/page-smoke/setup.js:36-39` | `beforeEach` 全局 `localStorage.setItem('token', token)`，`token = makeToken()`（STAFF） | 全局默认令牌 = 员工 |
| 2 | `frontend-mobile/scripts/page-smoke/mock-platform.js:43-54` | `makeToken()` 生成 `role=STAFF` + `oid=org-1` + `tid=tenant-1` | `isStaffRole()` 必为真 |
| 3 | `frontend-mobile/src/pages-weapp/Checkout.jsx:1312-1330` | `if (isStaffRole())` → `checkout-staff-blocked` 阻断视图（#2964） | 顾客域页面不渲染表单 |
| 4 | `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx:89-100` | `renderWeappCheckout()` 等 `getByPlaceholderText('姓名')` | 恒定超时 → 全部用例失败 |
| 5 | `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx:117` | 显式 `setItem('token', customerToken())` | 已修的对照范式 |
| 6 | `frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx` | 依赖全局员工令牌验证阻断视图 | 禁止改 `setup.js` 全局令牌 |
| 7 | `frontend-mobile/scripts/page-smoke/checkout-batch-total-2436.test.jsx`、`address-buttons-2432.test.jsx` | 相邻下单/地址用例，当前全绿 | 回归基线（R2） |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. 角色判定唯一出口 = `frontend-mobile/src/utils/role.js` 的 `isStaffRole(token = getToken())`；
  2. 顾客令牌夹具 = `frontend-mobile/scripts/page-smoke/mock-platform.js` 的 `customerToken()`；
  3. 全局默认令牌 = `frontend-mobile/scripts/page-smoke/setup.js` 的 `beforeEach`（员工语义，本单不动）；
  4. 门控实现 = `frontend-mobile/src/pages-weapp/Checkout.jsx` 的 `checkout-staff-blocked` 分支（#2964，本单不动）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**：
  1. `grep -c "localStorage.setItem('token', customerToken())" frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` = 0（修前）；
  2. `grep -c "role: 'STAFF'" frontend-mobile/scripts/page-smoke/mock-platform.js` = 1；
  3. `grep -c "checkout-staff-blocked" frontend-mobile/src/pages-weapp/Checkout.jsx` ≥ 1；
  4. `grep -c "getByPlaceholderText('姓名')" frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` = 1。
- **损坏输入拒绝规则**：
  1. 若把 `setup.js` 的全局令牌改成顾客令牌 → 拒绝（会静默废掉 `staff-cart-2962` 的正向阻断用例）；
  2. 若通过删除/跳过/放宽本文件的既有断言转绿 → 拒绝（本单只补夹具，断言零修改）；
  3. 若改 `pages-weapp/Checkout.jsx` 的门控（放开员工下单）→ 拒绝（越界且改变产品语义）。
- **工具盲区（登记）**：
  1. page-smoke 无 CI，全量 `npm run smoke` 不在单 Issue 内跑（归批次 gate #2450）；
  2. jsdom 下 Taro 事件形态与本文件既有 `taroInput`/`taroPick` 辅助函数一致，本单不触碰；
  3. 证据只跑 1 个目标文件 + 4 个相邻文件，避免把全量套件混进行级门禁。

### 2. 变更点（逐文件）

**B1. `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`（唯一实现改动）**

1. 顶部 `import { installFetchMock, customerToken } from './mock-platform'`（在既有 `installFetchMock` 导入上补齐 `customerToken`）；
2. `describe` 内的 `beforeEach` 增加一行，**先于** `installFetchMock()` 或紧随其后（两者无耦合）：
   ```js
   beforeEach(() => {
     installFetchMock()
     // #3031：确认订单页属顾客域（#2964 员工门控）——本文件必须显式用顾客令牌，
     // 否则 setup.js 的全局员工令牌会让页面渲染 checkout-staff-blocked 阻断视图。
     window.localStorage.setItem('token', customerToken())
   })
   ```
3. **断言零修改**：`WEAPP_409_*` 五个 token 与全部 `expect(...)` 逐字保持（不得因「跑通」而放宽）。

**B2. 新增 `scripts/verify-3031.sh`（证据生成器）**

- `r1`：`cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` → 落 `TARGET_FILE_FAILED=<n>`、`TARGET_FILE_PASSED=<n>`、`TARGET_FILE_EXIT=<rc>`、`CUSTOMER_TOKEN_IN_BEFORE_EACH=<0|1>`、`R1_OK=1`；
- `r2`：同一 vitest 命令追加相邻 4 个文件（`checkout-address-save-2774` / `checkout-batch-total-2436` / `address-buttons-2432` / `staff-cart-2962`）→ 落 `NEIGHBOR_FAILED=<n>`、`NEIGHBOR_FILES=4`、`R2_OK=1`；
- `r3`：守卫（**不弱化全局语义**）：`SETUP_STAFF_TOKEN=1`（`setup.js` 仍 `makeToken()`）、`WEAPP_STAFF_GATE=1`（`checkout-staff-blocked` 仍在）、`CUSTOMER_FIXTURE_USED=1`（目标文件出现 `customerToken()`）、`R3_OK=1`；
- 产物首行 provenance `# build=1.0.<短码> # commit=<sha> # dirty=false`，末行 `# RESULT=PASS|FAIL`；`dirty=true` 判 FAIL；
- 用法 `bash scripts/verify-3031.sh r1|r2|r3`。

### 3. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 本文件在全局员工令牌下渲染 weapp 下单页 | 红（阻断视图） | **翻转**为显式顾客令牌 | §0 第 1-4 条 |
| F2 | `setup.js` 全局默认令牌 = 员工 | 现状 | **保持**（不得改） | `staff-cart-2962` 正向用例 |
| F3 | weapp 下单页员工门控（#2964） | 现状 | **保持**（不得改） | 产品语义 |
| F4 | 本文件 `WEAPP_409_*` 五条断言 | 现状 | **保持**（零修改） | 本单只修夹具 |
| F5 | 相邻 `checkout-address-save-2774` 等用例 | 全绿 | **保持** | R2 回归基线 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 目标文件由红转绿：顾客令牌下 weapp 下单页正常渲染，409 重复地址用例全绿 | `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` | `bash scripts/verify-3031.sh r1` | 修复后源码；vitest 运行该单文件 | H5/weapp（jsdom 真实 render） | `TARGET_FILE_EXIT=0`、`TARGET_FILE_FAILED=0`、`TARGET_FILE_PASSED=1`、`CUSTOMER_TOKEN_IN_BEFORE_EACH=1`、`R1_OK=1` | R1 |
| R2 相邻下单/地址用例不回归（含员工阻断正向用例） | 相邻 4 个 page-smoke 文件：checkout-address-save-2774 / checkout-batch-total-2436 / address-buttons-2432 / staff-cart-2962（均不改） | `bash scripts/verify-3031.sh r2` | 修复后源码；4 个相邻文件 | H5/weapp（jsdom） | `NEIGHBOR_FILES=4`、`NEIGHBOR_FAILED=0`、`R2_OK=1` | R2 |
| R3 守卫生效：只改夹具，全局员工令牌与员工门控均未弱化 | 不变文件：setup.js、pages-weapp/Checkout.jsx；变更文件：目标测试夹具 | `bash scripts/verify-3031.sh r3` | 修复后源码 | 仓库（源码守卫，static） | `SETUP_STAFF_TOKEN=1`、`WEAPP_STAFF_GATE=1`、`CUSTOMER_FIXTURE_USED=1`、`R3_OK=1` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/3031/pre-ready-3031.json` | `pre-ready-check` 全参数命令见合同 R4 | 修后 HEAD 干净树 + 已 push `origin/issue-3031` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 走批次看板 #2450 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3031.sh r1` | `docs/evidence/3031/R1-target-green.txt` | exit 0；首行 provenance；含 `TARGET_FILE_EXIT=0`、`TARGET_FILE_FAILED=0`、`TARGET_FILE_PASSED=1`、`CUSTOMER_TOKEN_IN_BEFORE_EACH=1`、`R1_OK=1`；末行 `# RESULT=PASS` | 5 个 token 全为期望值 | 仍用员工令牌（页面渲染阻断视图）、跳过/删除用例、放宽既有断言 → 失败 | dev |
| R2 | `bash scripts/verify-3031.sh r2` | `docs/evidence/3031/R2-neighbors.txt` | exit 0；含 `NEIGHBOR_FILES=4`、`NEIGHBOR_FAILED=0`、`R2_OK=1`；末行 `# RESULT=PASS` | 3 个 token 全为期望值 | 相邻用例任一失败（尤其 `staff-cart-2962`）→ 失败 | dev |
| R3 | `bash scripts/verify-3031.sh r3` | `docs/evidence/3031/R3-guard.txt` | exit 0；含 `SETUP_STAFF_TOKEN=1`、`WEAPP_STAFF_GATE=1`、`CUSTOMER_FIXTURE_USED=1`、`R3_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | 改 `setup.js` 全局令牌、放开页面员工门控、改断言代替补夹具 → 失败 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3031 --summary-file docs/evidence/3031/work-summary.md --changed-files docs/evidence/3031/changed-files.txt --evidence-file docs/evidence/3031/evidence.json --report docs/evidence/3031/pre-ready-3031.json` | `docs/evidence/3031/pre-ready-3031.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL → 失败 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 目标测试文件（顾客令牌 + 409/40900 重复地址桩） | `npx vitest run --config vitest.config.js scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`（包装于 `verify-3031.sh r1`） | `docs/evidence/3031/R1-target-green.txt` |
| R2 | 4 个相邻 page-smoke 文件 | 同一 vitest 命令追加 4 文件（`verify-3031.sh r2`） | `docs/evidence/3031/R2-neighbors.txt` |
| R3 | 修后 3 个源码/夹具文件 | `bash scripts/verify-3031.sh r3` | `docs/evidence/3031/R3-guard.txt` |
| R4 | 修后 HEAD（干净树、已 push `origin/issue-3031`） | `pre-ready-check.sh` | `docs/evidence/3031/pre-ready-3031.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 一致（P14）。
- **R1**：`vitest` 退出码 0 且 `TARGET_FILE_FAILED=0`；`CUSTOMER_TOKEN_IN_BEFORE_EACH=1` 证明修法是**夹具令牌**而非跳过用例（同时 R3 的 `CUSTOMER_FIXTURE_USED=1` 交叉校验）。
- **R2**：4 个相邻文件同批运行，`NEIGHBOR_FAILED=0`；`staff-cart-2962` 在列即证明全局员工语义未被削弱。
- **R3**：`SETUP_STAFF_TOKEN=1`（`setup.js` 仍 `makeToken()`）、`WEAPP_STAFF_GATE=1`（`checkout-staff-blocked` 仍存在）。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3031/R1-target-green.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3031/R2-neighbors.txt` | 同上 |
| `docs/evidence/3031/R3-guard.txt` | 同上 |
| `docs/evidence/3031/pre-ready-3031.json` | gate JSON（`provenance.build/commit/dirty`） |

- `docs/evidence/3031/evidence.json`：`schema_version=1`、`issue=3031`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | render | jsdom 真实 `render()` weapp 下单页 + 409 地址桩（目标文件转绿） |
| R2 | render | 相邻 4 个 page-smoke 文件同批运行 |
| R3 | static | 夹具/门控源码守卫（UI static exemption，Owner 豁免见 D5） |
| R4 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 修法 = **夹具层**补顾客令牌（`customerToken()`），与 `checkout-address-save-2774` / `identity-gate-3005` 一致 | #2994 同根因先例；#2964 门控语义 |
| D2 | **禁止**改 `setup.js` 全局员工令牌 | `staff-cart-2962` 依赖员工语义做正向断言 |
| D3 | **禁止**改页面员工门控、**禁止**跳过/删除/放宽本文件既有断言 | 本单只修夹具；断言零修改 |
| D4 | 根因归属：既有红（test-debt），非 #3005/#3004/#3006/#3007 的回归 | §0 静态证据 + #3005 基线巡检记录 |
| D5 | R3 证据 = 源码守卫，**UI static exemption（Owner 豁免）**，沿用 #2674 D9 / #2703 D6 / #2733 D6 / #3005 D6；R1/R2 必须有真实 render | Architect / Owner |
| D6 | 全量 `npm run smoke` 与 `build:weapp` 交批次 gate #2450；行级只跑目标文件 + 4 个相邻文件 | #2651 |
| D7 | `historical_baseline` = 修前「本文件在全局员工令牌下渲染阻断视图（红）」；`target_semantics` = 「顾客令牌下渲染下单表单，409 用例全绿」 | 本计划锁定 |

### 10. Out of Scope

- 不改 `frontend-mobile/src/**`（页面行为无缺陷；员工门控 `#2964` 保持原样）。
- 不改 `frontend-mobile/scripts/page-smoke/setup.js` 的全局默认令牌。
- 不改本文件任何 `WEAPP_409_*` 断言与交互辅助函数。
- 不修其他基线红（若发现新的红 → 另立 Issue，不静默纳入本单）。
- 不跑全量 `npm run smoke` / `npm run build:weapp`（归批次 gate #2450）。

### 11. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 目标文件 11 个用例全超时，找不到地址表单 | 全局员工令牌 + 顾客域页面 | 夹具令牌与页面角色域不符（`#2964` 门控后未同步） | 无「令牌语义 = 页面角色域」断言 | `cart-item-nav-2963`（#2994 已修） | 测试夹具 | R1 `TARGET_FILE_FAILED=0`（修前 1 failed） | D1 + R3 `CUSTOMER_FIXTURE_USED=1` |
| 通过改 `setup.js` 全局令牌转绿 | 图省事改全局 | 破坏员工阻断正向用例 | 无全局语义守卫 | `staff-cart-2962` | 夹具 | R3 `SETUP_STAFF_TOKEN=1` + R2 含 `staff-cart-2962` | D2 |
| 通过跳过/删除用例转绿 | 用例难修 | 掩盖真实缺陷 | 无「断言零修改」判据 | 全部 page-smoke | 夹具 | R1 断言 token 全部保留 + R3 | D3 |
| 误判为页面回归去改 `Checkout.jsx` | 现象在页面 | 归因错误 | 无角色域对照 | H5/weapp 下单页 | 页面（错误层） | 本计划 §0 静态证据 | D1 + Out of Scope |
| 全局令牌改动导致相邻用例静默红 | 只跑目标文件 | 无邻居回归断言 | 无批量对照 | 同目录 page-smoke | 证据 | R2 `NEIGHBOR_FAILED=0` | D6 |
| 既有红长期无归属 | 无 CI，全量 smoke 不常跑 | 基线红缺登记通道 | 无基线对照记录 | 全部 page-smoke | 流程 | 本单立项 | 批次 gate #2450 + 基线红 Issue |
| 员工令牌在 `afterEach` 后被清空导致随机红 | `beforeEach` 顺序耦合 | 依赖 `setup.js` 全局状态 | 无显式令牌声明 | 同目录 page-smoke | 夹具 | R1 `CUSTOMER_TOKEN_IN_BEFORE_EACH=1` | 每文件显式声明令牌 |
| 令牌修复后仍红（另一根因叠加） | 多根因 | 只修最显眼的一层 | 无分层断言 | 目标文件 | 夹具/页面（视证据） | R1 绿前必须定位 | Work 先复现再改；失败则不 ready |

### 12. Files（变更文件清单）

- `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`（补顾客令牌，断言零修改）
- `scripts/verify-3031.sh`（新增：r1/r2/r3 证据生成器）
- `docs/evidence/3031/R1-target-green.txt`
- `docs/evidence/3031/R2-neighbors.txt`
- `docs/evidence/3031/R3-guard.txt`
- `docs/evidence/3031/pre-ready-3031.json`
- `docs/evidence/3031/evidence.json`
- `docs/evidence/3031/plan.md`
- `docs/evidence/3031/work-summary.md`
- `docs/evidence/3031/changed-files.txt`

### Dependencies

- none

### 13. Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Workload

- Size: S
- Basis: 1 个测试夹具文件（1 行令牌设置 + 1 个 import）+ 1 个证据脚本（3 个 mode）+ 4 条证据行；`frontend-mobile/src/**` 零改动
- Confidence: high（根因已由 `setup.js` + `mock-platform.js` + `Checkout.jsx:1312` 静态确证；同目录已有两个同范式对照文件）

*Model: DeepSeek V4.1 Flash 1017*


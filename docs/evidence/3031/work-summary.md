## Work Summary — #3031 page-smoke 基线红：checkout-duplicate-address-2979 补顾客令牌

### 修改内容

| 文件 | 改动 |
|------|------|
| `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` | import 补齐 customerToken；describe 的 beforeEach 在 installFetchMock() 之后加一行 window.localStorage.setItem('token', customerToken())，并留 #3031 注释说明角色域；**断言零修改**（5 条 WEAPP_409 emit 与全部 expect 逐字保持） |
| `scripts/verify-3031.sh` | 新增证据执行器 r1（目标文件）/ r2（相邻 4 文件）/ r3（夹具与门控源码守卫）；产物首行 provenance、末行 `# RESULT=PASS|FAIL`，dirty=true 判 FAIL；重命令经 heavy-run.sh 持锁，vitest 走 node 22 + vitest.config.js |

未改 `frontend-mobile/src/**`（页面行为无缺陷），未改 `frontend-mobile/scripts/page-smoke/setup.js` 的全局员工令牌，未改 `frontend-mobile/src/pages-weapp/Checkout.jsx` 的员工门控（#2964）。

### Commit / Remote

- fix commit：`6bd1854e4`（fix(issue-3031): page-smoke 2979 显式声明顾客令牌，解除 #2964 员工门控阻断）
- evidence commit：docs(evidence): issue-3031 …（R1–R3 产物 + evidence.json + summary）
- remote：origin/issue-3031（fix 与证据均已 push，见 P13）

### 根因与修法（红绿实证）

**根因（与计划 §0 一致，静态 + 动态双向确认）**：

1. `frontend-mobile/scripts/page-smoke/setup.js` 的 beforeEach 写入模块级 `const token = makeToken()`（role=STAFF + oid/tid）；
2. `#2964` 给 `frontend-mobile/src/pages-weapp/Checkout.jsx` 加了员工门控 → 渲染 `checkout-staff-blocked` 阻断视图（「员工账户不支持下单 / 请切换到顾客身份后使用」）；
3. 本文件 `renderWeappCheckout()` 等 `getByPlaceholderText('姓名')` → 恒定超时，**在 develop 基线即红**（与 #2978/#3004/#3005/#3006/#3007 无因果）。

**红绿实证（同一命令、同一文件）**：

| 阶段 | 命令 | 结果 |
|------|------|------|
| 修前（基线 6fe4949b1） | ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-duplicate-address-2979.test.jsx | `Test Files 1 failed (1)` / `Tests 1 failed (1)`，渲染出 checkout-staff-blocked 视图，getName('姓名') 超时 |
| 修后（6bd1854e4） | 同上 | `Test Files 1 passed (1)` / `Tests 1 passed (1)`，5 个 WEAPP_409 token 全为 1 |

**反向探针（证明不是「放宽断言转绿」）**：

- 删除新增的顾客令牌一行 → TARGET_FILE_EXIT=1、TARGET_FILE_FAILED=1、CUSTOMER_TOKEN_IN_BEFORE_EACH=0、R1_OK=0（探针后立即还原）；
- 向相邻文件 `frontend-mobile/scripts/page-smoke/address-buttons-2432.test.jsx` 注入 expect(1).toBe(2) → NEIGHBOR_FAILED=1、R2_OK=0（探针后立即还原）；
- 把 setup.js 全局令牌改成 customerToken → SETUP_STAFF_TOKEN=0、SETUP_CUSTOMER_TOKEN=1、R3_OK=0（探针后立即还原）。

### 验证层级（Gate Scope: local / Gate-Board #2450）

- 本单（行级）：目标文件 1 个 + 相邻 4 个 page-smoke 文件（vitest，jsdom 真实 render）；ESLint `--no-ignore` 对改动文件 0 error。
- 编译/全量：`npm run smoke` 全量与 `build:weapp` 归批次看板 #2450（D6），本单不在行级跑（也不产出 FULL_SUITE 类 token）。
- `frontend-mobile/src/**` 零改动 → 无页面构建面变化。

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | B1 import 补齐 customerToken | 完成 |
| 2 | B1 beforeEach 增加顾客令牌（先于或紧随 installFetchMock，两者无耦合） | 完成（紧随其后） |
| 3 | B1 断言零修改（WEAPP_409_* 与全部 expect） | 完成（git diff 只有 import + 1 行 + 注释） |
| 4 | B1 不改 setup.js 全局令牌 | 完成（0 diff） |
| 5 | B1 不改页面员工门控 | 完成（frontend-mobile/src 0 diff） |
| 6 | B2 verify-3031.sh r1 tokens | 完成（5 token + 末行 PASS） |
| 7 | B2 r2 相邻 4 文件 | 完成（NEIGHBOR_FILES=4 / NEIGHBOR_FAILED=0） |
| 8 | B2 r3 源码守卫 | 完成（SETUP_STAFF_TOKEN=1 / WEAPP_STAFF_GATE=1 / CUSTOMER_FIXTURE_USED=1） |
| 9 | B2 产物 provenance + 末行 RESULT | 完成（首行 build/commit/dirty，末行 `# RESULT=PASS`） |
| 10 | B2 dirty=true 判 FAIL | 完成（脚本内实测：未提交时输出 `# RESULT=FAIL (mode=r1 dirty=true)`） |
| 11 | §3 F1 翻转（本文件令牌） | 完成 |
| 12 | §3 F2–F5 保持（setup.js / 门控 / 断言 / 相邻用例） | 完成（R2/R3 双证） |

### Verification Matrix（计划 4 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 目标文件由红转绿：顾客令牌下 weapp 下单页正常渲染，409 重复地址用例全绿 | PASS | `docs/evidence/3031/R1-target-green.txt` |
| R2 相邻下单/地址用例不回归（含员工阻断正向用例） | PASS | `docs/evidence/3031/R2-neighbors.txt` |
| R3 守卫生效：只改夹具，全局员工令牌与员工门控均未弱化 | PASS | `docs/evidence/3031/R3-guard.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/3031/pre-ready-3031.json` |

### Evidence Contract（计划 4 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/verify-3031.sh r1 | PASS（5 token + 末行 `# RESULT=PASS`） | `docs/evidence/3031/R1-target-green.txt` |
| R2 | bash scripts/verify-3031.sh r2 | PASS（3 token） | `docs/evidence/3031/R2-neighbors.txt` |
| R3 | bash scripts/verify-3031.sh r3 | PASS（4 token） | `docs/evidence/3031/R3-guard.txt` |
| R4 | pre-ready-check.sh 3031（见 Pre-ready gate 段） | PASS（gate 0 FAIL） | `docs/evidence/3031/pre-ready-3031.json` |

`docs/evidence/3031/evidence.json`：schema v1，4 行全部 pass=true、exit=0，build=1.0.6bd1854e4、commit=6bd1854e4…、dirty=false、plan_sha256=02b3df5b…（与 `docs/evidence/3031/plan.md` 一致）；三份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（fixture / entry / artifact / 断言 / 负例）

| 行 | fixture（输入/seed） | entry（生产入口） | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | 目标测试文件（顾客令牌 + 409/40900 重复地址桩 + 受控 dialog.alert） | ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/checkout-duplicate-address-2979.test.jsx（包装于 verify-3031.sh r1） | `docs/evidence/3031/R1-target-green.txt` | TARGET_FILE_EXIT=0、TARGET_FILE_PASSED=1、TARGET_FILE_FAILED=0、CUSTOMER_TOKEN_IN_BEFORE_EACH=1、R1_OK=1、WEAPP_409_* 5/5 | 删令牌行 → FAILED=1 / R1_OK=0；基线（员工令牌）同文件 1 failed |
| R2 | 相邻 4 个 page-smoke 文件（均未改） | 同一 vitest 命令追加 4 文件（verify-3031.sh r2） | `docs/evidence/3031/R2-neighbors.txt` | NEIGHBOR_FILES=4、NEIGHBOR_PASSED_FILES=4、NEIGHBOR_FAILED=0、R2_OK=1 | 注入失败断言 → NEIGHBOR_FAILED=1 / R2_OK=0 |
| R3 | 修后 3 个源码/夹具位置（setup.js、Checkout.jsx、目标文件） | bash scripts/verify-3031.sh r3 | `docs/evidence/3031/R3-guard.txt` | SETUP_STAFF_TOKEN=1、SETUP_CUSTOMER_TOKEN=0、WEAPP_STAFF_GATE=1、CUSTOMER_FIXTURE_USED=1、ASSERTIONS_KEPT=1、R3_OK=1 | setup.js 改顾客令牌 → R3_OK=0；删断言 → ASSERTIONS_KEPT=0 |
| R4 | 修后 HEAD 干净树 + origin/issue-3031 已 push + evidence.json 已生成 | pre-ready-check.sh 3031 | `docs/evidence/3031/pre-ready-3031.json` | summary.result=PASS、summary.fail=0、P2/P3/P6/P12/P13/P14/P17 PASS；P5 N/A（子任务，全量归批次 #2450） | 未 push / 缺产物 → P13/P12 判红（首跑实测） |

### 同类路径对称扫描

- 同目录其他「顾客域」用例已显式声明令牌：`frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`、`frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx`（自带 STAFF/CUSTOMER 双令牌）、`frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx` → 本文件是唯一漏网，与 #2994（cart-item-nav-2963 同根因）属同一类。
- 扫描 page-smoke 目录中依赖全局令牌渲染顾客域页面的文件：本次只修目标文件（Out of Scope 明确「不修其他基线红，发现新红另立 Issue」）；R2 的 4 个相邻文件全绿，未发现新增红。

### 死代码 / 调用方检查

- 无新增导出/环境变量/路由；只新增一个 import 与一次 localStorage 写入，由本文件 beforeEach 直接消费。
- 未触碰页面门控，因此 `staff-cart-2962` 的正向语义不变（R2 已证）。

### 测试保真

- R1/R2 都是真实 jsdom render（@testing-library/react `render` + `fireEvent` + `waitFor`），409 响应走本文件既有 fetch 打桩，断言取 DOM 与 fetch 调用计数，不做源码 grep。
- R1 的 5 个 WEAPP_409 token 来自用例内真实交互观察值（弹窗文案、await 生效、未建单、已选中、按钮复位），未因转绿而放宽。
- R3 是源码守卫（static，计划 D5 已由 Owner 豁免 UI static 行），但它检查的是「不该改的文件确实没改」，与 R1/R2 的真实 render 互补。

### 计划偏差 / 口径澄清（须审计确认）

| # | 计划文本 | 实测 | 判定 |
|---|---------|------|------|
| 1 | D2 依据写「staff-cart-2962 依赖 setup.js 全局员工令牌」 | 实测 frontend-mobile/scripts/page-smoke/staff-cart-2962.test.jsx 的 26-27 行 自带 `makeToken()` 与 `customerToken()` 并在用例内显式 useToken(...)，**并不依赖 setup.js 的全局令牌**；把 setup.js 全局改成顾客令牌后 4 个相邻文件仍全绿 | 「不改 setup.js 全局令牌」的边界结论本身仍成立（其他文件可能依赖全局语义，且它属 #2994 之外的共享夹具）；只是 D2 的举证文件措辞不精确。已在 evidence.json 的 R3 negative_result 如实记录 |
| 2 | §5 R2 负例写「相邻用例任一失败（尤其 staff-cart-2962）→ 失败」 | 由于上一条，改 setup.js 不会让 staff-cart-2962 失败；本单改用「向相邻文件注入必然失败断言」证明 NEIGHBOR_FAILED 是真实计数（1 失败文件 → NEIGHBOR_FAILED=1、R2_OK=0） | 负例机制成立（检测器会判红），只是触发方式与计划举例不同；已在 negative_result 记录 |
| 3 | §0 第 2 条引「identity-gate-3005.test.jsx 的 useCustomerToken()」 | 仓库中不存在该文件（find/grep 均无）；同范式的实际先例是 `frontend-mobile/scripts/page-smoke/identity-browse-3004.test.jsx`（import customerToken + beforeEach 写入） | 引用笔误，不影响修法与验收：修法边界（只补夹具）/矩阵/合同均未依赖该文件 |

### 人工 / 部署侧（不由 Developer 完成）

- 无。本单是测试夹具修复，无迁移/部署待办；批次全量 `npm run smoke` 与 `build:weapp` 归批次看板 #2450（Gate Scope: local）。

### plan 快照

- plan_sha256=02b3df5bf21489f208dbd60fc726fae72ceea7d1460589527136d4b7c084d475（`docs/evidence/3031/plan.md`，取自最新一条 Accepted Plan（Rev 1）评论）
- plan-source.sh --issue 3031 --fresh → PLAN_SOURCE: FRESH


### Pre-ready gate（实测）

```
P2   PASS   Work Summary covers all 4 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P12  PASS   Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
P13  PASS   fix commit and evidence artifacts are on origin/issue-3031
P14  PASS   artifact provenance matches evidence (4 artifacts)
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P20  PASS   no local full-suite trace in the evidence artifacts
P5   N/A    sub-task: full gate belongs to the parent/batch gate
P4   WARN   no --affected-cmd supplied（合同 R4 命令未带该参数；行级证据由 R1/R2 承担）
RESULT: PASS
```

报告：`docs/evidence/3031/pre-ready-3031.json`（overall=PASS，0 FAIL）。

### Remote

remote: origin/issue-3031; fix=6bd1854e4 pushed=yes; evidence commits pushed=yes

*Model: DeepSeek V4.1 Flash 1017*

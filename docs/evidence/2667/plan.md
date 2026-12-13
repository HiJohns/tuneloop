## Accepted Plan — #2667 [Ops-Followup of #2634] 预生产 PC「扫码验收」复验：11 项逐项归因 + 消除 delivery 的 SN 死端 + 无摄像头可执行的确定性复验协议｜Rev.1 (v1)

> **Rev.1 说明**（触发：运营人工验收回执 comment #5（2026-12-11，整体 FAIL）+ `<!-- confirm:v1 result=fail-reopen policy=needMore -->`）
>
> ① **逐项归因是本单第一交付**：11 项里 5 项 FAIL，**没有一项能判定为 #2634 的实现缺陷**——
>    - **第 2 项**：回执记录的「实测现象」与复验手顺的期望**逐字一致**（`暂不支持自动识别，请手动输入订单号或乐器序列号` + 相机不可用提示 + 录入框 + `查询并定位`）→ 应判 PASS，属回执记录错误；
>    - **第 3 项**（`shipped` 单「没有『确认收货』」）：**与部署产物矛盾** —— 弹窗摘要按 `status` 二选一渲染，`shipped` 只出「确认收货」、`returning` 只出「通过/拒绝」，两者**不可能同时出现**；回执看到「通过 + 拒绝 可点」说明**被测订单真实状态是 `returning`（归还申请）**，不是 `shipped`；
>    - **第 8/9/10/11 项**：执行机**无摄像头** → 浏览器不弹权限框、`getUserMedia` 直接 reject，四项均**环境不可判定**（不构成实现证据）。
>
> ② **唯一可静态证明的真实缺口**（本单代码交付）：`shipped` →「确认收货」被一个**遗留的 `instrument_sn` 门禁** disabled，而后端 `PUT /api/warehouse/orders/:id/delivery` 只绑定 `delivered_at` + `photos`（`backend/handlers/warehouse.go:320-329`）、前端载荷 `buildDeliveryBody` 也只有这两个字段（`frontend-pc/src/utils/warehouseAcceptance.js:100-105`）→ 缺 SN 的 `shipped` 订单在弹窗内**永远无法确认收货**（核心流程死端）。这也是第 3 项「没有『确认收货』」的**第二种可能解释**（灰按钮）。本单消除该歧义。
>
> ③ **无摄像头也能判定相机/离线**：给出 Chrome 虚拟摄像头 / 站点阻止 / DevTools 离线三套可执行参数，并把回执必录字段写死（版本 + 订单号 + 该单状态标签 + 截图），使「通过/失败」可复算，不再出现「无摄像头 → 全项 FAIL」。
>
> ④ **不动** `returning`（通过/拒绝）的 SN 门禁：后端 `instrument_sn` 是 `binding:"required"`（`backend/handlers/warehouse.go:516`）。

Tags: bug, code:frontend, ops

### 归因：回执 11 项逐项判定（本单第一交付）

| # | 回执项 | 回执结果 | 本单判定 | 依据 |
|---|---|---|---|---|
| 1 | 入口 → 扫码验收 → 弹窗 | PASS | 一致 | 工具栏按钮 + Modal |
| 2 | 弹窗内容 | FAIL | **判 PASS（回执记录错误）** | 回执「实测」= 手顺期望：`暂不支持自动识别…` 提示 + `相机不可用（无权限或被占用），请手动输入` + 录入框 + `查询并定位`（`WarehouseManagement.jsx:646-673`） |
| 3 | `shipped` 单 → 查询 → 确认收货 | FAIL | **非实现缺陷（证据矛盾）**：代码与部署产物均显示 `shipped` 只出「确认收货」、`returning` 只出「通过/拒绝」；回执看到「通过 + 拒绝 可点」⇒ 被测订单真实状态为 `returning`。另：缺 SN 时「确认收货」渲染但 disabled（本单变更点 1 消除该灰按钮歧义） | `WarehouseManagement.jsx:727-768`；R1 部署产物探针 |
| 4 | `returning` 单 → 通过/拒绝 | PASS | 一致 | — |
| 5 | 不存在的订单号 → 未找到 | PASS | 一致 | — |
| 6 | Bug 1（1 字符不得报未找到） | PASS | 一致 | `scanQueriedCode` 结果基准 |
| 7 | Bug 2（改内容 → 旧摘要作废） | PASS | 一致 | `scanResultsCurrent` 派生判定 |
| 8 | Bug 3（权限弹窗未决时关闭 → 指示灯不常亮） | FAIL（「没有弹窗」） | **环境不可判定**：无摄像头 → 不弹权限框 | 见 `### Ops Retest Handoff` 步骤 C2 |
| 9 | 相机权限拒绝 | FAIL | **环境不可判定** | C3（站点阻止 / `--deny-permission-prompts`） |
| 10 | 相机被占用 | FAIL | **环境不可判定** | C4（双标签页占用虚拟设备；不可复现则记 `N/A` 附原因，不得判 FAIL） |
| 11 | 断网 → 打开弹窗并录入 | FAIL（「无弹窗」） | **环境不可判定**（同 8） | C5（DevTools Offline） |

> 归因结论：**本单不因第 3 项改「通过/拒绝」逻辑，也不改后端**；代码侧只消除「缺 SN → 确认收货变灰」这一死端（变更点 1），其余 4 项以确定性协议重跑。

### 背景与现状核对（代码为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 弹窗摘要按状态二选一渲染：`status === 'shipped'` → 仅「确认收货」；`status === 'returning'` → 仅「通过/拒绝」；其它状态 → 「无需验收」+「查看详情」 | `frontend-pc/src/pages/WarehouseManagement.jsx:727-777` |
| 2 | 「确认收货」被 `disabled={!hasSn}` + Tooltip「缺少乐器序列号，请在列表行手动确认」门禁 | 同文件 `:729-733` |
| 3 | **后端 delivery 端点不需要 SN**：只绑定 `delivered_at`（required）+ `photos`（required） | `backend/handlers/warehouse.go:320-329` |
| 4 | **前端 delivery 载荷也不含 SN**：`buildDeliveryBody` 只产出 `delivered_at` + `photos` | `frontend-pc/src/utils/warehouseAcceptance.js:100-105`；页面调用点 `:337` |
| 5 | **后端 return-inspect 端点需要 SN**：`InstrumentSN string \`json:"instrument_sn" binding:"required"\`` | `backend/handlers/warehouse.go:515-524` |
| 6 | 列表行 `startDelivery` 仍 `prompt('请输入乐器序列号:')` 后才开验收弹窗 | `WarehouseManagement.jsx:286-297` |
| 7 | 部署在预生产的版本（分析时实测）：`version=1.0.130`、`build=d3ad16a9c`，且该 build 是 `origin/develop` 祖先；部署产物内含 `扫码验收` / `查询并定位` / `暂不支持自动识别` / `确认收货`（4 处）/ `在…` 双分支标记 | `curl -s https://preweb.cadenzayueqi.com/api/config`；`curl -s https://preweb.cadenzayueqi.com/assets/index-KTYQKal5.js` |
| 8 | 部署产物里 `shipped` 分支与 `returning` 分支**共存于同一扫码弹窗块**（`status==="shipped"` + `确认收货`、`status==="returning"` + `通过`/`拒绝`） | 同上（R1 复算） |
| 9 | PC 端**无** `@testing-library` / jsdom 组件测试基建 → 组件级点击链不可在仓库内自动化 | `frontend-pc/package.json` devDependencies；`frontend-pc/tests/*.test.mjs` 只有纯函数用例 |
| 10 | `scripts/verify-2634.sh` r3 已因 #3267 重构（2026-12-10）与当前页面漂移（`ACTION_REUSE_DELIVERY` / `ACTION_REUSE_INSPECT` / `ACTION_AWAIT_SUCCESS` 断言的是已被 `openAcceptance` 取代的旧调用形态）→ **不得复用其断言，本单自建 runner** | `bash scripts/verify-2634.sh r3`；`git log -1 --format=%h c45efa1a8` |

### 角色 × 状态沙盘（前端流程可达性，强制）

| 步骤 | 内容 |
|---|---|
| 1 谁能进 | 侧边「交易管理 → 库管工作台」（`/warehouse`），权限 `cusPermCodes: ['instrument:read','instrument:update']`（网点员工 / 商户管理员），`ProtectedRoute` 拦截（不变） |
| 2 看到什么 | 工具栏「扫码验收」→ 弹窗：固定的 `暂不支持自动识别…` 提示 / 相机预览或相机不可用提示 / 录入框 / 「查询并定位」/ 候选下拉（多条时）/ 订单摘要（订单号、状态、乐器+SN、客户） |
| 3 能做什么 | ① 录入订单号或 SN → 查询定位；② `shipped` → 「确认收货」（**变更后恒可点**，不再依赖 SN）；③ `returning` → 「通过」/「拒绝」（仍需 SN，缺 SN 时 disabled + 明确补录指引）；④ 其它状态 → 「查看详情」；⑤ 关闭弹窗（停轨） |
| 4 哪个控件完成 | ① `Input`（`scanCode`）+ `Button`「查询并定位」；② `Button`「确认收货」→ `openAcceptance({mode:'delivery'})`；③ 两个 `Button` → `startInspect(scanOrder,'pass'/'reject',scanSn,true)`；④ `Button` → `handleViewDetails`；⑤ Modal `onCancel` + footer「关闭」 |
| 5 目标端可见可点吗 | PC（Web DOM，antd `Button`/`Input`/`Select`）→ 构建产物探针 R3 覆盖「文案在产物里」；**真实点击链**由 Ops 按 `### Ops Retest Handoff` 在预生产回评（`evidence_type: static`，Owner exemption，理由 = 事实 9） |

### 变更点

1. **【核心修复】`shipped` →「确认收货」解除遗留 SN 门禁**（`frontend-pc/src/pages/WarehouseManagement.jsx`，扫码弹窗摘要块）：
   - 删除该按钮的 `disabled={!hasSn}` 与外层 `Tooltip`（依据：事实 3/4 —— delivery 前后端均不使用 SN）；
   - `openAcceptance` 调用改为 `openAcceptance({ order: scanOrder, mode: 'delivery', decision: 'pass', closeScanOnSuccess: true })`（不再传 `instrumentSn`，让「不依赖 SN」在代码形态上可见）；
   - 结果：`shipped` 订单无论 SN 是否为空，「确认收货」**恒可见可点**；不再出现「唯一可点按钮是 通过/拒绝」之外的第二种歧义（灰按钮）。
2. **`returning` 的 SN 门禁保持不变，仅改 Tooltip 文案**：`缺少乐器序列号，请在列表行补录后验收`（避免被读成「没有这个按钮」）；`disabled={!hasSn}` 保留（依据：事实 5，后端 `binding:"required"`）。
3. **不改列表行 `startDelivery` 的 `prompt`**（事实 6）：#3267 已显式把「序列号收集保持原有形态」列为 out-of-scope；本单只改扫码弹窗内的 delivery 动作，避免扩大影响面（另立单承接见 `### Out of Scope`）。
4. **新增证据 runner `scripts/verify-2667.sh`（`r1`–`r4`，必须 `source scripts/verify-lib.sh` + `verify_lib_finish 2667`）**：
   - `r1` 部署期锚定 + 部署产物双分支探针：抓 `https://preweb.cadenzayueqi.com/api/config` 与首页 `index-*.js`，断言 `version` 形如 `1.0.<digits>`、`build` 在本地仓库存在且为 `origin/develop` 祖先、产物内同时含扫码弹窗块与 `shipped` / `returning` 两分支标记；网络不可达 → **exit 2（基础设施错误），不得当 PASS 也不得当 FAIL**。
   - `r2` 修复后接线断言（静态结构断言）+ **注入负例**：计数器口径见 `### Evidence Contract`；注入在 `tmp/` 副本上进行，工作树文件全程不动。
   - `r3` 构建 + 定向 ESLint + 产物探针（`frontend-pc` 的 `npm run build` / `npx eslint src/pages/WarehouseManagement.jsx`，经 `heavy-run.sh` 取锁）。
   - `r4` 复验协议文档结构断言（`docs/evidence/2667/retest-checklist.md` 的 marker / 11 项 / 3 个相机分支 / 离线步骤 / 4 个必录字段）。
5. **新增复验协议 `docs/evidence/2667/retest-checklist.md`**（带 `<!-- retest-checklist:v1 -->`）：把 `### Ops Retest Handoff` 的 C1–C6 步骤与 11 项判定表落成可打印/可回填清单；每项字段固定为「版本 / 订单号 / 该单状态标签 / 截图(或 Console)」。
6. **零后端、零新依赖、零新 API、零契约变更**（复用 `GET /api/warehouse/orders`、`PUT /api/warehouse/orders/:id/delivery`、`PUT /api/warehouse/orders/:id/return-inspect`）。

### Ops Retest Handoff（人工回执协议；非本单证据行，由 Ops 在预生产执行后回评）

> 目的：让「没有摄像头」不再是判 FAIL 的理由；每项结论必须可复算。

- **C0 前置**：记录 `curl -s https://preweb.cadenzayueqi.com/api/config` 的 `version` + `build`；确认版本**高于**本轮回执所用版本。
- **C1 允许分支（无摄像头可做）**：Chrome/Edge 以 `--use-fake-device-for-media-stream --use-fake-ui-for-media-stream` 启动 → 打开弹窗 → 期望：无权限弹窗、出现（虚拟）相机预览、不出现 `相机不可用` 提示；录入框与「查询并定位」可用。
- **C2 Bug 3（权限弹窗未决时关闭）**：仅 `--use-fake-device-for-media-stream`（**去掉** `--use-fake-ui-for-media-stream`）→ 打开弹窗 → 权限弹窗未决时点「关闭」→ 再点「允许」→ 期望：相机指示灯/虚拟采集**不常亮**，重开弹窗预览仍正常。
- **C3 拒绝分支**：地址栏站点设置 → 摄像头 → 「阻止」（或 `--deny-permission-prompts`）→ 打开弹窗 → 期望：出现 `相机不可用（无权限或被占用），请手动输入`，录入/查询/验收**全部可用**。
- **C4 占用分支**：第二个标签页先打开任意 `getUserMedia` 页面并保持采集，再回本页打开弹窗 → 期望同 C3；若虚拟设备允许并发（无冲突）→ 本项记 `N/A: fake-device-shared`（附截图），**不得判 FAIL**。
- **C5 断网**：DevTools → Network → Offline → 打开弹窗 → 录入不存在的单号 → 期望：中文失败文案（无 ASCII 机器串），录入框与按钮仍可用、弹窗不阻塞。
- **C6 全链路（数据准备）**：分别准备**一条 `shipped`** 与**一条 `returning`** 订单，逐项填写「订单号 + 该单在列表里的**状态标签中文**」；`shipped` 单必须实测到「确认收货」可点并成功、成功后弹窗关闭；`returning` 单实测「通过」与「拒绝」；不存在的单号实测「未找到匹配订单…」。
- **C7 回执格式**：11 项逐项 `PASS/FAIL + 现象`；FAIL 必须附截图或 Console 报错；第 3 项必须附「订单号 + 状态标签」以排除状态选错。

### 既有断言影响（0 翻转）

| 检查 | 结果 | 依据 |
|---|---|---|
| `scripts/verify-2634.sh` 的 r3 token（`CAMERA_GUARD` / `STREAM_CLEANUP` / `MANUAL_HINT` 等） | **本单不改相机与录入代码**，这些 grep 目标仍在工作树；但该脚本对 `handleConfirmDelivery(scanOrder.id, scanSn)` 的断言已被 #3267 取代（事实 10），本单**不修 #2634 的 runner**（属已关闭单的证据脚本，另立单治理） | 事实 10 |
| 本页列表行「确认收货」（`startDelivery` + `prompt`） | **不变**（变更点 3） | 事实 6 |
| 本页列表行「通过/拒绝」 | **不变**（仍走 `startInspect(record,'pass'/'reject')`） | `:517-528` |
| 弹窗 `returning` 的 `disabled={!hasSn}` | **不变**（仅 Tooltip 文案改） | 事实 5 |
| 后端 handler / 契约 / `docs/spec/api/api.md` | **零改动** | 变更点 6 |
| 纯函数 `resolveScanCandidates` 与其用例 | **不改、不翻** | `frontend-pc/tests/scanResolve.test.mjs` |

### Files（变更文件清单）

- `frontend-pc/src/pages/WarehouseManagement.jsx`
- `scripts/verify-2667.sh`
- `docs/evidence/2667/retest-checklist.md`
- `docs/evidence/2667/plan.md`
- `docs/evidence/2667/R1-deploy-artifact.txt`
- `docs/evidence/2667/R2-wiring.txt`
- `docs/evidence/2667/R3-build-lint.txt`
- `docs/evidence/2667/R4-retest-checklist.txt`
- `docs/evidence/2667/evidence.json`
- `docs/evidence/2667/pre-ready-2667.json`

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 部署期锚定 + 部署产物双分支 | `scripts/verify-2667.sh` | `bash scripts/verify-2667.sh r1` | 分析时点线上预生产产物 | PC 部署产物（静态） | `PREWEB_REACHABLE=1`、`PREWEB_VERSION_FORMAT_OK=1`、`PREWEB_BUILD_IN_REPO=1`、`DEPLOY_BUNDLE_SCAN_DIALOG=1`、`DEPLOY_SHIPPED_BRANCH=1`、`DEPLOY_RETURNING_BRANCH=1`、`DEPLOY_SN_TOOLTIP=1` | R1 |
| R2 `shipped` 确认收货解除 SN 门禁（接线 + 注入负例） | `frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-2667.sh r2` | 修后工作树 | PC（静态结构断言） | `SCAN_DELIVERY_SN_GATE_HITS=0`、`SCAN_INSPECT_SN_GATE_HITS=2`、`SCAN_DELIVERY_NO_SN_PAYLOAD=1`、`SCAN_RETURN_TOOLTIP_UPDATED=2`、`LIST_DELIVERY_PROMPT_UNCHANGED=1`、`R2_INJECT_SN_GATE_HITS=1` | R2 |
| R3 构建 + ESLint + 产物探针 | `frontend-pc/src/pages/WarehouseManagement.jsx` | `bash scripts/verify-2667.sh r3` | 修后工作树（依赖已装） | PC 构建产物 | `PC_BUILD_EXIT=0`、`LINT_EXIT=0`、`BUNDLE_SCAN_ENTRY=1`、`BUNDLE_DELIVERY_ACTION=1`、`BUNDLE_RETURN_ACTIONS=1`、`BUILD_LINT_OK=1` | R3 |
| R4 复验协议文档结构 | `docs/evidence/2667/retest-checklist.md` | `bash scripts/verify-2667.sh r4` | 修后工作树 | 文档（静态） | `CHECKLIST_MARKER=1`、`CHECKLIST_ITEMS=11`、`CHECKLIST_CAMERA_BRANCHES=3`、`CHECKLIST_OFFLINE_STEPS=1`、`CHECKLIST_REQUIRED_FIELDS=4` | R4 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 预生产 `https://preweb.cadenzayueqi.com` 的 `/api/config` + 首页引用的 `index-*.js`（分析时实测 version=1.0.130 / build=d3ad16a9c） | `bash scripts/verify-2667.sh r1` | `docs/evidence/2667/R1-deploy-artifact.txt` | `PREWEB_REACHABLE=1`、`PREWEB_VERSION_FORMAT_OK=1`、`PREWEB_BUILD_IN_REPO=1`、`DEPLOY_BUNDLE_SCAN_DIALOG=1`、`DEPLOY_SHIPPED_BRANCH=1`、`DEPLOY_RETURNING_BRANCH=1`、`DEPLOY_SN_TOOLTIP=1` | 产物里 `shipped`/`returning` 分支只有其一（说明复验版不含 #2634 的弹窗）；或 `build` 不在本地仓库（版本无法锚定）→ FAIL |
| R2 | 修后工作树（`WarehouseManagement.jsx`）+ 由 runner 生成的两份 `tmp/` 注入副本 | `bash scripts/verify-2667.sh r2` | `docs/evidence/2667/R2-wiring.txt` | `SCAN_DELIVERY_SN_GATE_HITS=0`、`SCAN_INSPECT_SN_GATE_HITS=2`、`SCAN_DELIVERY_NO_SN_PAYLOAD=1`、`SCAN_RETURN_TOOLTIP_UPDATED=2`、`LIST_DELIVERY_PROMPT_UNCHANGED=1`、`R2_INJECT_SN_GATE_HITS=1` | `shipped` 块仍含 `disabled={!hasSn}`（`SCAN_DELIVERY_SN_GATE_HITS>0`）；或 `returning` 的 SN 门禁被误删（`SCAN_INSPECT_SN_GATE_HITS<2`）；或注入副本未让计数变 1（断言无效 / 假绿）→ 任一即 FAIL |
| R3 | 修后工作树（`frontend-pc` 依赖已装，`npm run build` 产物在 `dist/`） | `bash scripts/verify-2667.sh r3` | `docs/evidence/2667/R3-build-lint.txt` | `PC_BUILD_EXIT=0`、`LINT_EXIT=0`、`BUNDLE_SCAN_ENTRY=1`、`BUNDLE_DELIVERY_ACTION=1`、`BUNDLE_RETURN_ACTIONS=1`、`BUILD_LINT_OK=1` | 构建非 0 / ESLint `no-undef` 或 `no-unused-vars` 错误 / 产物缺 `扫码验收`、`确认收货`、`通过`、`拒绝` → FAIL |
| R4 | 新增 `docs/evidence/2667/retest-checklist.md` | `bash scripts/verify-2667.sh r4` | `docs/evidence/2667/R4-retest-checklist.txt` | `CHECKLIST_MARKER=1`、`CHECKLIST_ITEMS=11`、`CHECKLIST_CAMERA_BRANCHES=3`、`CHECKLIST_OFFLINE_STEPS=1`、`CHECKLIST_REQUIRED_FIELDS=4` | 清单缺项（≠11）、缺相机三分支（允许/拒绝/占用）、缺离线步骤、缺必录字段，或再次沿用「无摄像头即 FAIL」措辞 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2667.sh r1` | `docs/evidence/2667/R1-deploy-artifact.txt` | exit 0 且含 `PREWEB_REACHABLE=1` `PREWEB_VERSION_FORMAT_OK=1` `PREWEB_BUILD_IN_REPO=1` `DEPLOY_BUNDLE_SCAN_DIALOG=1` `DEPLOY_SHIPPED_BRANCH=1` `DEPLOY_RETURNING_BRANCH=1` `DEPLOY_SN_TOOLTIP=1` | PASS（7 项 token 全为期望值） | 产物只有单一状态分支 / `build` 不在本地仓库 / 预生产不可达被当成 PASS → FAIL | dev |
| R2 | `bash scripts/verify-2667.sh r2` | `docs/evidence/2667/R2-wiring.txt` | exit 0 且含 `SCAN_DELIVERY_SN_GATE_HITS=0` `SCAN_INSPECT_SN_GATE_HITS=2` `SCAN_DELIVERY_NO_SN_PAYLOAD=1` `SCAN_RETURN_TOOLTIP_UPDATED=2` `LIST_DELIVERY_PROMPT_UNCHANGED=1` `R2_INJECT_SN_GATE_HITS=1` | PASS（6 项 token 全为期望值） | `shipped` 块残留 `disabled={!hasSn}`、`returning` 门禁被误删、delivery 载荷仍传 `instrumentSn`、Tooltip 未更新、列表行 `prompt` 被误删、注入负例未判红 → 任一即 FAIL | dev |
| R3 | `bash scripts/verify-2667.sh r3` | `docs/evidence/2667/R3-build-lint.txt` | exit 0 且含 `PC_BUILD_EXIT=0` `LINT_EXIT=0` `BUNDLE_SCAN_ENTRY=1` `BUNDLE_DELIVERY_ACTION=1` `BUNDLE_RETURN_ACTIONS=1` `BUILD_LINT_OK=1` | PASS（6 项 token 全为期望值） | 构建失败 / ESLint 报错 / 产物缺关键文案 → 任一即 FAIL | dev |
| R4 | `bash scripts/verify-2667.sh r4` | `docs/evidence/2667/R4-retest-checklist.txt` | exit 0 且含 `CHECKLIST_MARKER=1` `CHECKLIST_ITEMS=11` `CHECKLIST_CAMERA_BRANCHES=3` `CHECKLIST_OFFLINE_STEPS=1` `CHECKLIST_REQUIRED_FIELDS=4` | PASS（5 项 token 全为期望值） | 清单缺项 / 缺相机分支或离线步骤 / 缺必录字段 → FAIL | dev |

### Artifact Provenance

- 生成器：`scripts/verify-2667.sh`（`r1`–`r4`），每个 artifact 首行 `verify_lib_provenance 2667`（`# build=1.0.<fix短码> # commit=<FIX_REF> # dirty=false`）、末行 `RESULT: PASS|FAIL`（`verify_lib_finish 2667` 按本表对账）。
- `FIX_REF` 默认 `HEAD`；如需指认特定修复提交，用环境变量 `FIX_REF=<sha>`（必须是 `HEAD` 祖先）。
- 重命令（`npm run build` / `npx eslint` / 网络抓取后的解析）一律经 `~/.config/opencode/scripts/heavy-run.sh` 取锁；`r1` 只做 `curl` + 文本解析，不改仓库文件。
- `r1` 另把命中的产物片段（扫码弹窗块前后的 `确认收货` / `通过` / `拒绝` 上下文）写入 artifact 本体，便于复核归因；原始 2.7MB bundle **不入库**。
- 逐条清单（全部位于 `docs/evidence/2667/`，与 `### Evidence Contract` 一一对应）：
  - `docs/evidence/2667/R1-deploy-artifact.txt`（r1）
  - `docs/evidence/2667/R2-wiring.txt`（r2，含 `tmp/` 注入副本的计数）
  - `docs/evidence/2667/R3-build-lint.txt`（r3）
  - `docs/evidence/2667/R4-retest-checklist.txt`（r4）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2667 --summary-file tmp/pre-ready-2667-summary.md --changed-files tmp/pre-ready-2667-changed.txt --evidence-file docs/evidence/2667/evidence.json --report docs/evidence/2667/pre-ready-2667.json`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 页面现状 = `frontend-pc/src/pages/WarehouseManagement.jsx`（扫码弹窗摘要块 `:727-777`）；
  - delivery 契约 = `backend/handlers/warehouse.go:320-329`（`delivered_at` + `photos`）+ `frontend-pc/src/utils/warehouseAcceptance.js:100-105`；
  - return-inspect 契约 = `backend/handlers/warehouse.go:515-524`（`instrument_sn` required）；
  - 复验环境事实 = `https://preweb.cadenzayueqi.com/api/config`（`version` / `build`）。
- **实施前差异核对（命令与结果逐条写入 Work Summary）**：
  - `grep -n "disabled={!hasSn}" frontend-pc/src/pages/WarehouseManagement.jsx` → 修前应有 **3** 处（`:732`、`:752`、`:761`），修后 **2** 处（仅 `returning`）。
  - `grep -n "缺少乐器序列号，请在列表行手动确认" frontend-pc/src/pages/WarehouseManagement.jsx` → 修前 3 处，修后 2 处（文案改为「请在列表行补录后验收」）。
  - `sed -n '100,105p' frontend-pc/src/utils/warehouseAcceptance.js` → 确认 delivery 载荷不含 SN（本单不改该文件）。
  - `git merge-base --is-ancestor origin/develop HEAD` 为 0（基座含 #3266/#3267 对同文件的改动）。
- **损坏输入拒绝规则（本单为 UI 门禁，非数据入口）**：
  - `scanOrder.instrument_sn` 缺失时，`shipped` 的「确认收货」**必须仍可点**（新行为）；不得为绕过 SN 而传空 SN 给 return-inspect；
  - `returning` 缺 SN 时两个按钮 **必须 disabled**（旧行为保持），且 Tooltip 文案必须指向「在列表行补录」；
  - 任何情况下不得把 `instrumentSn` 塞回 delivery 载荷（后端不接收该字段 → 隐式契约漂移）。
- **工具盲区（Work Summary 必须记录）**：
  - PC 无组件测试基建（事实 9）→ 点击链只由「静态结构断言 + 部署产物探针 + 构建产物探针」覆盖；**真实点击/相机/离线由 Ops 按 C1–C7 在预生产回评**；
  - `r1` 依赖外网与预生产可用性：不可达 → exit 2（基础设施），**不得**当 PASS/FAIL；
  - 静态断言只能证明「代码形态符合」，不能证明视觉排版；
  - 逐行中文措辞由评审 rubric 判定（动词 + 宾语）。
- **契约影响**：零变更（复用既有三端点）→ Work Summary 需 `### 契约三向核对`（pre-ready P7）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | delivery（`shipped` →「确认收货」）**不得**以 `instrument_sn` 为前置：前后端载荷均不含 SN | 本计划锁定（Rev.1 核心） |
| D2 | return-inspect（`returning` → 通过/拒绝）**保留** SN 门禁（后端 `binding:"required"`），仅改 Tooltip 措辞 | 本计划锁定 |
| D3 | 不改列表行 `startDelivery` 的 `prompt`（#3267 已列为 out-of-scope 保持原形态） | 本计划锁定 |
| D4 | 不改后端、不新增端点、不改 `docs/spec/api/api.md`、不改 `frontend-pc/src/utils/warehouseAcceptance.js` | 本计划锁定 |
| D5 | UI 证据形态 = `evidence_type: static`（源码结构断言 + 部署产物探针 + 构建产物探针）+ **Owner exemption**（PC 无组件测试基建；真实点击链移交 Ops 预生产回评），与 #2634 D7 同口径 | Architect / Owner exemption |
| D6 | 回执第 8/9/10/11 项的「环境不可判定」不转代码缺陷；由 C1–C5 协议重跑后再判 | 本计划锁定 |
| D7 | 注入负例固化：`tmp/` 副本上把 `disabled={!hasSn}` 注回 `shipped` 块，`R2_INJECT_SN_GATE_HITS` 必须为 1（证明断言有效），工作树不触碰 | 本计划锁定 |
| D8 | 重命令经 `heavy-run.sh`；`npx eslint` 只覆盖本单改动文件 | 本计划锁定 |
| D9 | 回执必录字段 = 版本 / 订单号 / 该单状态标签 / 截图；缺任一项该条判定无效 | 本计划锁定 |
| D10 | 不改核心文档：`docs/spec/ui/ui.md` 无 PC 库管工作台扫码验收规格（沿用 #2634 D10 的 Case C） | Architect |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 部署期版本锚定 + 部署产物双分支探针（外部环境事实；`curl` + 文本解析） |
| R2 | static | 修后源码结构断言 + `tmp/` 注入负例（Owner exemption 见 D5） |
| R3 | build | `npm run build` + 定向 `npx eslint` + 产物文案探针 |
| R4 | static | 复验协议文档结构断言（11 项 / 3 相机分支 / 离线步骤 / 4 必录字段） |

### Out of Scope

- 列表行 `startDelivery` 的 `prompt('请输入乐器序列号:')` 改造（#3267 明确保持原形态；如需统一另立单）。
- 为 `returning` 在弹窗内补录 SN（`Input` 内联录入）：本单只改文案，交互改造另立单。
- 自动二维码识别（`qr-scanner`）：需评估体积/许可/CSP/离线，另立评估单。
- 后端任何改动（含给 delivery 增加 SN 字段）、`docs/spec/api/api.md` 变更。
- `docs/spec/ui/ui.md` 补 PC 库管工作台扫码验收规格（D10）。
- 为 PC 引入 `@testing-library` / jsdom 组件测试基建。
- 修复 `scripts/verify-2634.sh` 因 #3267 重构产生的断言漂移（已关闭单的证据脚本，另立单治理）。
- 预生产发布与人工复验本身（Ops 动作；本单只产出协议、代码修复与门禁）。

### Dependencies

- 无

### Workload

- Size: M
- Basis: 1 个页面文件的 1 处门禁移除 + 1 处文案（`returning`）+ 1 个 4 模式证据脚本（含 1 条注入负例）+ 1 份复验协议文档 + 4 条证据行；零后端、零新依赖、零新 API、零契约变更
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 预生产人工复验整体 FAIL：1 项记录错误（第 2）、1 项与产物矛盾（第 3）、3~4 项环境不可判定（第 8/9/10/11） | 回执 comment #5 |
| 2 | 触发条件（trigger） | ① 执行机无摄像头；② 复验用的「shipped 订单」实际处于 `returning`；③ `shipped` 单缺 `instrument_sn` 时「确认收货」变灰 | 事实 1/2/7 |
| 3 | 根因（root cause） | ① #3267（2026-12-10）把 delivery 载荷改成只含 `delivered_at`+`photos`，但页面仍保留 **SN 门禁**（遗留约束未随契约一起收口）；② 复验手顺未规定「必录订单号+状态标签」，导致状态选错无法发现；③ 手顺默认「有摄像头」，无摄像头机型无法判定相机分支 | 事实 2/3/4/7 |
| 4 | 测试盲点（test blind spot） | PC 无组件测试基建；#2634 的 R3 是 grep 级接线断言，无法发现「按钮 disabled 的条件早就不需要」；复验手顺无可复算字段 | 事实 9/10；`### Ops Retest Handoff` |
| 5 | 同类扫描（same-class paths） | 全仓 `disabled={!hasSn}` 仅本页 3 处（修后 2 处）；`buildDeliveryBody` 调用仅本页 1 处；`startDelivery` 仅列表行 1 处 | `grep -rn "disabled={!hasSn}" frontend-pc/src`；`grep -rn "buildDeliveryBody" frontend-pc/src` |
| 6 | 修复层（fix layer） | 门禁层（去掉 delivery 的 SN 前置）+ 文案层（returning 补录指引）+ 证据层（runner 4 模式 + 注入负例）+ 协议层（C1–C7 与必录字段） | 变更点 1–5 |
| 7 | 红绿实证（red-green） | 修前：`shipped` 块的 SN 门禁计数为 1、delivery 调用仍带 `instrumentSn`、Tooltip 旧文案计数为 0；修后：门禁计数 0、载荷不含 SN、新 Tooltip 计数 2；注入负例：把门禁注回后计数回 1（证明断言有效） | R2（含注入） |
| 8 | 防复发（prevention） | ① delivery 不依赖 SN 由「载荷形态断言 + 无 `disabled` 断言」双钉；② 注入负例证明断言有效；③ 回执必录「订单号 + 状态标签」使状态选错可被发现（D9）；④ 无摄像头机型改用虚拟设备协议，禁止把环境当缺陷（D6） | D1/D6/D7/D9；R1/R2 |
| 9 | 影响面（blast radius） | 仅扫码弹窗摘要块的 delivery 按钮与 returning Tooltip 文案；列表行、后端、契约、错误文案链路均不动 | `### 既有断言影响` |
| 10 | 未修边界（deferred） | 列表行 `prompt` 收敛、弹窗内 SN 内联录入、自动识别、组件测试基建、#2634 runner 漂移 → `### Out of Scope` 另立 | Out of Scope |

*Model: DeepSeek V4.1 Flash 1017*


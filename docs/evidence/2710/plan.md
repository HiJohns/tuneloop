## Accepted Plan — #2710 [Bug] 批量改价/批量设价入口未按角色隐藏（site_member 也可见，仅靠服务端兜底）

Tags: bug, code:frontend

> **Architect 裁定（两个开放问题）**
> 1. **入口归属 → 选项 A**：`/instruments/list` **移除**「批量改价」整块（按钮 + 弹窗 + 提交逻辑 + 相关 import），批量定价只保留在「库存监控」`/site/stock`。理由：① Owner 口径「乐器列表中不应该出现批量定价」；② #2537 已把价格口径整体归到库存监控页（乐器列表**无**日租金/押金列，价格在别的页面改是语义断裂）；③ 同一后端端点两个入口正是 #2514 前端分叉的温床。选项 B（保留 + 门控）被否决，结论写入 D1。
> 2. **`namespace_admin` 可见性 → 不可见（推翻 Issue 正文第 1 条的 `namespace_admin` 期望）**：后端该路由是 `RequireRole("ADMIN","OWNER","site_admin")`（`backend/main.go:611`）+ `ExplicitTenantScope()`，而 `NAMESPACE_ADMIN` 不对应任一允许值（`backend/middleware/iam.go:628-631` → `system_admin`），其 JWT 也没有租户作用域；即便放行，`middleware.GetTenantID(ctx)` 为空会使处理器 `tenant_id = ?` 过滤命中 0 条（`backend/handlers/pricing.go:262-263`）。**让按钮可见 = 制造一个必 403 / 必 0 更新的按钮**，因此前端隐藏，依据见 D3。

### 背景与现状核对（代码为据，`main` `3cd2c4384`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 乐器列表工具条四按钮（上架/下架/改价/删除）**无任何门控** | `frontend-pc/src/pages/admin/instrument/List.jsx:543-575`（`{selectedRowKeys.length > 0 && ...}` 直接渲染四个 `Button`） |
| 2 | 库存监控「批量设价」有 **cusPerm** 门控（`instrument:update`），不是角色门控 | `frontend-pc/src/pages/InstrumentStock.jsx:508-513`（`<PermissionGate code="instrument:update">`）——Issue 正文「无权限门控」表述不准确：`site_member` 通常持有 `instrument:update`，所以按钮可见，但后端 `RequireRole` 会 403 |
| 3 | 后端逐条门控口径 | `backend/main.go:611`（batch-pricing → `RequireRole("ADMIN","OWNER","site_admin")` + `ExplicitTenantScope`）；`:467`（batch/status → `RequireCusPerm("instrument:update")`）；`:464`（`DELETE /instruments/batch` → `RequireCusPerm("instrument:delete")`） |
| 4 | 前端已有业务角色唯一权威 | `frontend-pc/src/utils/businessRole.js`（`BUSINESS_ROLES` / `normalizeBusinessRole` / `readCachedBusinessRole`，#2686 D1/D2：不得本地推导业务角色） |
| 5 | 业务角色 ↔ IAM 关系角色映射（后端唯一派生点） | `backend/middleware/iam.go:628-671`：`OWNER/ADMIN`+`tid==oid`→`merchant_admin`；`ADMIN`+`tid!=oid`→`site_admin`；`STAFF/WORKER`→`site_member`；`NAMESPACE_ADMIN`/空 tid→`system_admin`；其余（含站点侧 `OWNER`、未知码）→`site_member`（`backend/middleware/business_role_2687_test.go:60` 的 `REG_OWNER_SITE`） |
| 6 | `PermissionGate` 是现有 cusPerm/sysPerm 渲染门控组件 | `frontend-pc/src/components/PermissionGate.jsx`；已在 `List.jsx:265/289/629/637` 使用 |
| 7 | 删除「批量改价」需要一并清理的依赖 | `List.jsx:5`（`DollarOutlined`）、`:6`（`pricingApi`，仅 `:438` 使用）、`:13-18`（`BATCH_PRICE_FIELDS`/`batchPricingFeedback`/`buildBatchPricingPayload`/`emptyBatchPricingValues`）、`:45-46`（`batchPriceModalVisible`/`batchPriceForm`）、`:417-460`（`showBatchPriceModal`/`handleBatchPriceSubmit`）、`:676-718`（Modal） |
| 8 | 同一批文件正被 #2711 改动（时序约束） | #2711（`status:accepted`）在**两页**引入共享组件 `BatchPricingFields` 并更新 `batchPricing.js`/`ui.md`；本单随后删除列表页那一段，**必须在其之后执行**（`## Dependencies` = #2711） |
| 9 | 文档需同步的两处 | `docs/spec/ui/ui.md:1610/1625`（乐器列表工具栏含「设价」、库存监控「`RequireRole`：批量设价」表述）与 `docs/cases/instrument.md:74/87`（工具栏列表 + 操作权限表都写了「批量设价」） |

**结论**：用户可见缺陷 = 无权限角色看到按钮并点出 403；修复 = **入口收敛（A）+ 前端门控与后端逐条对齐**；后端一行不动（双层防护，只收紧展示面）。

### 裁定后的目标形态

| 页面 | 工具条（选中行后） | 门控（前端） | 后端同源依据 |
|---|---|---|---|
| `/instruments/list` | 批量上架 / 批量下架 / 批量删除（**无批量改价**） | 上架+下架：`PermissionGate code="instrument:update"`；删除：`PermissionGate code="instrument:delete"` | 事实 3（`:467` / `:464`） |
| `/site/stock` | 批量设价（**角色白名单**）/ 删除所选 / 批量导入 | 批量设价：`canBatchPriceRole(businessRole)`（`merchant_admin` / `site_admin`）；删除/导入：沿用既有 cusPerm | 事实 3（`:611` `RequireRole`）+ 事实 5（businessRole ⇒ 关系角色） |

### 变更点

#### C1. 门控判据（唯一出口，纯函数）

`frontend-pc/src/utils/businessRole.js` 新增：

```js
/** 批量定价可见的业务角色白名单（与后端 RequireRole("ADMIN","OWNER","site_admin") 对偶）。 */
export const BATCH_PRICING_ROLES = Object.freeze(['merchant_admin', 'site_admin'])

/** businessRole 是否可进入批量定价；未知/空值一律 false（fail-closed）。 */
export function canBatchPriceRole(role) {
  return BATCH_PRICING_ROLES.includes(normalizeBusinessRole(role))
}
```

- 复用 `normalizeBusinessRole` → 未知值回落 `site_member` → `false`（不得新写角色白名单比较）。
- **不**在页面内写 `businessRole === 'site_admin' || ...`（#2686 D1 的唯一权威要求）。

#### C2. 库存监控：批量设价改角色门控

`frontend-pc/src/pages/InstrumentStock.jsx`：

- 引入 `canBatchPriceRole`（与既有 `readCachedBusinessRole`/localStorage 读取口径一致，优先复用文件内已有的角色读取方式；若该页当前未读角色，则用 `readCachedBusinessRole()`）；
- 「批量设价」按钮由 `<PermissionGate code="instrument:update">` 改为 `{canBatchPriceRole(businessRole) && view === 'stock' && selectedRowKeys.length > 0 && (<Button ...>批量设价（N）</Button>)}`；
- 「删除所选」「批量导入」门控**不变**（后端各自 cusPerm）；
- 注释从「服务端 RequireRole 兜底」改为「前端按业务角色隐藏，服务端 RequireRole 双层兜底（#2710）」。

#### C3. 乐器列表：移除批量改价 + 工具条补门控

`frontend-pc/src/pages/admin/instrument/List.jsx`：

- **删除**：`批量改价` 按钮、`<Modal title="批量修改价格">` 整块、`showBatchPriceModal`、`handleBatchPriceSubmit`、`batchPriceModalVisible`/`batchPriceForm` state，以及与批量定价相关的 import（`DollarOutlined`、`pricingApi`、`buildBatchPricingPayload`、`emptyBatchPricingValues`、`batchPricingFeedback`、`BATCH_PRICE_FIELDS`；#2711 若已引入 `BatchPricingFields` 一并删除）。保留 `batchStatusFeedback`（批量上下架仍在用）。
- **补门控**：`批量上架` + `批量下架` 包一层 `<PermissionGate code="instrument:update">`；`批量删除` 包一层 `<PermissionGate code="instrument:delete">`；「取消选择」与已选计数不受门控。
- 若某个角色三项都无权限，工具条仅剩「已选择 N 项 / 取消选择」（允许，且不再出现可点必 403 的按钮）。

#### C4. 测试

新增 `frontend-pc/tests/batchPricingEntryGate.test.mjs`（`node --test`，纯函数表驱动，覆盖 Issue 验收第 4 条）：

- `site_member` / `repair_technician` / `customer` / `platform_staff` → `false`；
- `site_admin` / `merchant_admin` → `true`；
- `system_admin` → `false`（D3 裁定）；
- 空串 / `null` / 未知名 / 大小写混合（`'MERCHANT_ADMIN'` 归一后应为 `true`）→ 期望值；
- **朴素实现对照**（`() => true`，即修复前「全员可见」）→ 断言 `site_member` 上两者结论不同（`NAIVE_LEAK=1`），证明 fixture 能区分缺陷实现。

#### C5. 文档

- `docs/spec/ui/ui.md`：§2.20.1 乐器列表工具栏去掉「设价」；库存监控「批量设价」门控改为「业务角色 `merchant_admin` / `site_admin` 可见，其余隐藏（后端 `RequireRole` 兜底）」；补一句 `namespace_admin`（`system_admin`）不参与租户内定价（无租户作用域，D3）；补「同一能力不在乐器列表出现（#2710 选项 A）」。
- `docs/cases/instrument.md`：入口段工具栏列表与「操作权限」表同步（删除「批量设价」行，改为「批量设价（仅库存监控）」+ 角色白名单）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 角色门控判据（表驱动） | `frontend-pc/src/utils/businessRole.js`、`frontend-pc/tests/batchPricingEntryGate.test.mjs` | `bash scripts/verify-2710.sh r1` | 9 组 businessRole（含空值/未知名/大小写）+ 朴素实现对照 | PC（纯函数运行时） | `merchant_admin`/`site_admin` → 可见；`site_member`/`repair_technician`/`customer`/`platform_staff`/`system_admin`/空/未知 → 不可见；归一化对大小写生效；朴素实现可区分 | R1 |
| R2 两页接线（移除入口 + 补门控） | `frontend-pc/src/pages/admin/instrument/List.jsx`、`frontend-pc/src/pages/InstrumentStock.jsx` | `bash scripts/verify-2710.sh r2` | 修后工作树 | PC | 列表页 0 处「批量改价」/0 处批量定价 import 或模态；工具条含 `instrument:update` 与 `instrument:delete` 两个 `PermissionGate`；库存页批量设价走 `canBatchPriceRole` 且不再挂 `instrument:update`；`npm run build` 与 `npm run lint`（0 `no-undef`）0 退出 | R2 |
| R3 服务端门控不变（双层防护，不做「只靠前端」） | `scripts/verify-2710.sh` | `bash scripts/verify-2710.sh r3` | 修后工作树 | 后端（静态） | `PUT /instruments/batch-pricing` 仍为 `ExplicitTenantScope()` + `RequireRole("ADMIN","OWNER","site_admin")`；`batch/status`/`instruments/batch` 仍为各自 cusPerm；本单零后端改动 | R3 |
| R4 文档口径同步 | `docs/spec/ui/ui.md`、`docs/cases/instrument.md` | `bash scripts/verify-2710.sh r4` | 修后文档 | 文档 | ui.md 乐器列表工具栏不再含「设价」、库存监控写角色白名单与 `namespace_admin` 说明；cases 工具栏与操作表同步 | R4 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | `['', null, 'site_member', 'site_admin', 'merchant_admin', 'system_admin', 'repair_technician', 'customer', 'platform_staff', 'MERCHANT_ADMIN', 'unknown_role']` + 朴素实现 `() => true` | `bash scripts/verify-2710.sh r1` | `docs/evidence/2710/R1-role-gate.txt` | `NODE_TEST_EXIT=0`、`OK_SITE_MEMBER_HIDDEN=1`、`OK_SITE_ADMIN_VISIBLE=1`、`OK_MERCHANT_ADMIN_VISIBLE=1`、`OK_SYSTEM_ADMIN_HIDDEN=1`、`OK_REPAIR_TECH_HIDDEN=1`、`OK_CUSTOMER_HIDDEN=1`、`OK_PLATFORM_STAFF_HIDDEN=1`、`OK_UNKNOWN_HIDDEN=1`、`OK_CASE_INSENSITIVE=1`、`NAIVE_LEAK=1` | 任一非白名单角色返回 true → FAIL；空值/未知名放行 → FAIL；朴素实现与真实实现不可区分 → FAIL |
| R2 | 修后两页源码（#2711 已合入，见 `## Dependencies`） | `bash scripts/verify-2710.sh r2` | `docs/evidence/2710/R2-frontend-wiring.txt` | `LIST_BATCH_PRICE_UI=0`、`LIST_PRICE_IMPORT=0`、`LIST_TOOLBAR_UPDATE_GATE=1`、`LIST_TOOLBAR_DELETE_GATE=1`、`STOCK_USES_ROLE_PREDICATE=1`、`STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=1`、`PC_BUILD_EXIT=0`、`LINT_EXIT=0`、`LINT_NO_UNDEF=0` | 列表页仍残留批量改价按钮/弹窗/import → FAIL；工具条任一按钮无门控 → FAIL；库存页仍用 `instrument:update` 门控批量设价 → FAIL；构建/ESLint 非 0 或 `no-undef` 非 0 → FAIL |
| R3 | 修后 `backend/main.go` 三行路由 + 零后端 diff | `bash scripts/verify-2710.sh r3` | `docs/evidence/2710/R3-backend-gate.txt` | `BACKEND_ROUTE_PRESENT=1`、`BACKEND_GATE_UNCHANGED=1`、`BACKEND_STATUS_GATE_UNCHANGED=1`、`BACKEND_DELETE_GATE_UNCHANGED=1`、`BACKEND_DIFF_EMPTY=1` | 任一门控被放宽/换成 cusPerm、或出现后端改动 → FAIL（违反「不做只靠前端」） |
| R4 | 修后两份文档 | `bash scripts/verify-2710.sh r4` | `docs/evidence/2710/R4-docs.txt` | `UI_LIST_TOOLBAR_NO_PRICE=1`、`UI_STOCK_PRICE_GATE_ROLE=1`、`UI_NAMESPACE_ADMIN_NOTE=1`、`CASES_LIST_TOOLBAR_NO_PRICE=1`、`CASES_PRICE_ROW_UPDATED=1`、`STALE_SERVER_ONLY_NOTE=0` | ui.md 乐器列表仍写「设价」、库存页仍写「服务端 RequireRole 兜底」而无前端门控 → FAIL；cases 仍把批量设价列在乐器列表工具栏 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2710.sh r1 > docs/evidence/2710/R1-role-gate.txt` | `docs/evidence/2710/R1-role-gate.txt` | exit 0 且含 `NODE_TEST_EXIT=0` `OK_SITE_MEMBER_HIDDEN=1` `OK_SITE_ADMIN_VISIBLE=1` `OK_MERCHANT_ADMIN_VISIBLE=1` `OK_SYSTEM_ADMIN_HIDDEN=1` `OK_REPAIR_TECH_HIDDEN=1` `OK_CUSTOMER_HIDDEN=1` `OK_PLATFORM_STAFF_HIDDEN=1` `OK_UNKNOWN_HIDDEN=1` `OK_CASE_INSENSITIVE=1` `NAIVE_LEAK=1` | PASS（11 项 token 全为期望值） | 任一非白名单角色为 true、空值/未知名放行、朴素实现不可区分 → FAIL | dev |
| R2 | `bash scripts/verify-2710.sh r2 > docs/evidence/2710/R2-frontend-wiring.txt` | `docs/evidence/2710/R2-frontend-wiring.txt` | exit 0 且含 `LIST_BATCH_PRICE_UI=0` `LIST_PRICE_IMPORT=0` `LIST_TOOLBAR_UPDATE_GATE=1` `LIST_TOOLBAR_DELETE_GATE=1` `STOCK_USES_ROLE_PREDICATE=1` `STOCK_PRICE_BLOCK_UNGUARDED_BY_PERM=1` `PC_BUILD_EXIT=0` `LINT_EXIT=0` `LINT_NO_UNDEF=0` | PASS（9 项 token 全为期望值） | 残留批量改价 UI/import、工具条按钮无门控、库存页仍用 cusPerm 门控批量设价、构建或 ESLint 非 0、`no-undef` 非 0 → FAIL | dev |
| R3 | `bash scripts/verify-2710.sh r3 > docs/evidence/2710/R3-backend-gate.txt` | `docs/evidence/2710/R3-backend-gate.txt` | exit 0 且含 `BACKEND_ROUTE_PRESENT=1` `BACKEND_GATE_UNCHANGED=1` `BACKEND_STATUS_GATE_UNCHANGED=1` `BACKEND_DELETE_GATE_UNCHANGED=1` `BACKEND_DIFF_EMPTY=1` | PASS（5 项 token 全为期望值） | 门控被放宽/替换、出现后端 diff → FAIL | dev |
| R4 | `bash scripts/verify-2710.sh r4 > docs/evidence/2710/R4-docs.txt` | `docs/evidence/2710/R4-docs.txt` | exit 0 且含 `UI_LIST_TOOLBAR_NO_PRICE=1` `UI_STOCK_PRICE_GATE_ROLE=1` `UI_NAMESPACE_ADMIN_NOTE=1` `CASES_LIST_TOOLBAR_NO_PRICE=1` `CASES_PRICE_ROW_UPDATED=1` `STALE_SERVER_ONLY_NOTE=0` | PASS（6 项 token 全为期望值） | 文档仍写「乐器列表含设价」或「仅服务端兜底」、cases 未同步、残留旧口径 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2710.sh`（`r1`–`r4`；沿用 `scripts/verify-2519.sh` 结构：首行 provenance、重命令经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`FIX_REF` 可覆盖锚点）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2710)"`）。
- r1 用 `node --test --test-reporter=tap`（与 R2 的 token 由脚本按 TAP 用例名换算）；r2 的 `npm run build` / `npx eslint` 经 `heavy-run.sh`；r3 为纯静态（`git diff --name-only origin/develop -- backend | wc -l` 必须为 0）。
- 逐条清单（全部位于 `docs/evidence/2710/`）：
  - `docs/evidence/2710/R1-role-gate.txt`
  - `docs/evidence/2710/R2-frontend-wiring.txt`
  - `docs/evidence/2710/R3-backend-gate.txt`
  - `docs/evidence/2710/R4-docs.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2710 --summary-file tmp/pre-ready-2710-summary.md --changed-files tmp/pre-ready-2710-changed.txt --evidence-file docs/evidence/2710/evidence.json --report docs/evidence/2710/pre-ready-2710.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 「谁能批量定价」= 后端 `RequireRole("ADMIN","OWNER","site_admin")`（`backend/main.go:611`）+ 业务角色派生（`backend/middleware/iam.go:628-671`，权威）；
  - 「前端业务角色」= `frontend-pc/src/utils/businessRole.js`（#2686 唯一权威，不得本地推导）；
  - 「工具条现状」= `List.jsx:543-575`、`InstrumentStock.jsx:508-513`。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -c "批量改价" frontend-pc/src/pages/admin/instrument/List.jsx` → 修前 **1**，修后 **0**；
  - `grep -c "instrument:update" frontend-pc/src/pages/admin/instrument/List.jsx` → 修前 **1**（编辑按钮），修后 **≥2**（工具条 + 编辑）；
  - `grep -c "canBatchPriceRole" frontend-pc/src/pages/InstrumentStock.jsx` → 修前 **0**，修后 **≥1**；
  - `grep -n "RequireRole(\"ADMIN\", \"OWNER\", \"site_admin\")" backend/main.go` → 修前修后**同一行**（本单零后端改动）；
  - `grep -c "批量设价" docs/cases/instrument.md` → 修前 **2**（入口段 + 操作表），修后口径为「仅库存监控 + 角色白名单」。
- **损坏输入拒绝规则（R1 必须覆盖）**：
  - `businessRole` 为空串 / `null` / `undefined` → `false`（fail-closed，不得默认可见）；
  - 未知名（如 `unknown_role`）→ 归一化为 `site_member` → `false`；
  - 大小写混合（`MERCHANT_ADMIN`）→ 归一化后 `true`（不得因大小写漏判）；
  - 角色缓存缺失（`readCachedBusinessRole` 回落 `site_member`）→ 不可见。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无浏览器/组件测试运行器 → R1 是**纯函数表驱动**、R2 是**源码结构断言 + 构建**（`evidence_type: static` + Owner 豁免，见 D6）；
  - 「按钮是否真渲染」的像素级证据（Issue 验收第 1 条的截图）由 Owner `/review` 人工确认，不在合同行（D6）；
  - 后端零改动 → 本单不需要 Go 测试新增；R3 只做「门控未被放宽」的静态判定；
  - 全量回归不在本单（由 pre-ready P5 baseline 差分与批次 gate 承担）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | **入口归属采纳选项 A**：`/instruments/list` 移除批量改价；批量定价仅保留 `/site/stock`。选项 B（两入口 + 门控）已否决 | 本计划锁定（依据见开头裁定 1） |
| D2 | 前端门控以 **businessRole**（面向人）为判据：`merchant_admin` / `site_admin` 可见，其余（含 `site_member` / `system_admin` / 未知）隐藏。允许前端比后端**更严**（`businessRole=site_member` 下若存在历史关系角色 `OWNER`@站点仍被后端放行，属后端遗留，不在本单收紧） | 本计划锁定（事实 5 + `business_role_2687_test.go:60`） |
| D3 | **推翻 Issue 正文「`namespace_admin` 可见」**：`system_admin` 隐藏。依据：`RequireRole` 不含 `NAMESPACE_ADMIN`（403），且 `ExplicitTenantScope` 下其无租户作用域（更新必 0 条）。若 Owner 确需平台侧代为定价，须另立 Issue 设计「平台代操作」语义，不得在本单放行按钮 | Architect |
| D4 | 门控口径与后端**逐条对齐**，不虚构角色：上架/下架 → `instrument:update`（cusPerm）、批量删除 → `instrument:delete`（cusPerm）、批量定价 → 业务角色白名单。Issue 验收「批量删除同样按角色门控」按「与后端同源的权限位」实现 | 本计划锁定（事实 3） |
| D5 | 本单**不改后端一行**（双层防护，不做「只靠前端」，也不放宽服务端）；R3 以「零 diff + 门控行不变」证明 | 本计划锁定 |
| D6 | R1/R2 的 UI 证据 = 纯函数表驱动 + 源码结构断言（`evidence_type: static`，**Owner 豁免**沿用 #2519/#2700/#2708 前端静态证据惯例）；真机/浏览器截图由 Owner 在 `/review` 人工确认 | Architect |
| D7 | 与 #2711 的时序：本单删除「#2711 刚在列表页引入的 `BatchPricingFields` 用法」。该churn 已知且接受——#2711 已 accepted 冻结，回滚其矩阵行成本更高；本单以「整块删除」保证 diff 可审 | 本计划锁定（事实 8） |
| D8 | 不在本单处理：批量上下架/删除的其它权限语义、`site_member` 对 `instrument:update` 的本体权限调整、pc 菜单可见性 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | 纯函数表驱动运行时单测（`node --test`，Owner 豁免见 D6） |
| R2 | build | PC 构建 + ESLint + 两页接线静态断言（Owner 豁免见 D6） |
| R3 | static | 后端路由门控行静态比对 + 零 diff 判定 |
| R4 | doc | 两份文档的结构断言 |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` | §2.20.1 乐器列表工具栏仍写「设价」；库存监控写「`RequireRole`：批量设价」且未说明前端门控与 `namespace_admin` 例外 | 乐器列表工具栏删除「设价」；库存监控「批量设价」改为「业务角色 `merchant_admin`/`site_admin` 可见（后端 `RequireRole` 兜底）」；补 `system_admin` 不参与租户内定价（D3）与「同一能力不在乐器列表出现（D1）」 | 页面门控口径是本单交付物；文档不写会再次「前端全暴露 + 只靠后端」 |

### Out of Scope

- 选项 B（乐器列表保留批量改价）——D1 已否决。
- 平台侧（`namespace_admin` / `system_admin`）代为定价能力——D3 已裁定另立 Issue。
- 后端任何权限调整（放宽 `RequireRole`、改为 cusPerm、调整 `ExplicitTenantScope`）——D5。
- 批量上下架/批量删除的**服务端**权限语义变更（只补前端展示面）。
- 移动端 / H5（无批量定价入口）。
- 全量回归套件（由 pre-ready P5 baseline 差分与批次 gate 承担）。

### Dependencies

- #2711

### Workload

- Size: S
- Basis: 7 个文件（1 纯函数扩展 + 2 页 + 1 新测试 + 1 证据脚本 + 2 份文档）+ 4 条证据行 + 1 gate 报告；无后端改动、无迁移
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | `site_member` 在 `/instruments/list`、`/site/stock` 都能看到批量改价/批量设价按钮，点下去 403 | Issue 现象；事实 1/2 |
| 2 | 触发条件（trigger） | 员工账号（无 `RequireRole` 命中的关系角色）登录 PC 并勾选行 | 事实 3/5 |
| 3 | 根因（root cause） | 前端有两套门控语言（cusPerm `PermissionGate` 与业务角色）却都没用在定价入口上：列表页零门控；库存页用错了维度（`instrument:update` ≠ `RequireRole`） | 事实 1/2/3 |
| 4 | 测试盲点 | 无「给定角色 → 按钮渲染」的表驱动用例；既有测试只覆盖 payload 与后端响应 | 事实 8（#2711 只测 payload） |
| 5 | 同类路径（same class） | 同一工具条的上架/下架/删除同样无门控（本单一并修） | 事实 1 |
| 6 | 修复层（fix layer） | 前端展示面（唯一出口纯函数 + 页面接线）+ 入口收敛；后端不动 | 变更点 C1–C3、D5 |
| 7 | 红绿实证（red-green） | R1 朴素实现（`() => true`）与真实实现可区分；R2 修前 `批量改价`=1、`canBatchPriceRole`=0；R3 证明门控行未被放宽 | R1–R3 负例列 |
| 8 | 防复发（prevention） | 「谁能看到哪个入口」收敛为 `businessRole.js` 单一判据（#2686 既有权威模块），页面禁止自写角色比较；文档记录 D3 例外 | C1；R2 `STOCK_USES_ROLE_PREDICATE=1` |
| 9 | 诊断可见性 | 不再出现「按钮可见 → 403」的死路；无权限即不渲染 | R2 |
| 10 | 部署顺序 | 纯前端与文档，无迁移/无环境变量；与 #2711 同批次发布即可 | — |

### Files（变更文件清单）

- `frontend-pc/src/utils/businessRole.js`
- `frontend-pc/tests/batchPricingEntryGate.test.mjs`
- `frontend-pc/src/pages/admin/instrument/List.jsx`
- `frontend-pc/src/pages/InstrumentStock.jsx`
- `scripts/verify-2710.sh`
- `docs/spec/ui/ui.md`
- `docs/cases/instrument.md`
- `docs/evidence/2710/plan.md`
- `docs/evidence/2710/R1-role-gate.txt`
- `docs/evidence/2710/R2-frontend-wiring.txt`
- `docs/evidence/2710/R3-backend-gate.txt`
- `docs/evidence/2710/R4-docs.txt`
- `docs/evidence/2710/evidence.json`
- `docs/evidence/2710/pre-ready-2710.json`

Model: DeepSeek V4.1 Flash 1017


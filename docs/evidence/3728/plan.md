## Accepted Plan (Rev 2)

Issue: #3728 — [Task] Show technician return address and customer phone
Checks-Index: v1

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,needMore,size:M,agent:node-opencode-s24-p24-906ae8" --files "backend/handlers/repair_service.go,backend/handlers/repair_service_3728_test.go,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/i18n/locales/zh-CN.json,frontend-mobile/scripts/page-smoke/repair-service-contact-3728.test.jsx,frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx,scripts/verify-3728-pc.mjs,scripts/verify-3728.sh,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/repair-service.md,docs/ops/i18n-inventory.csv,docs/ops/i18n-inventory.md,docs/evidence/3728/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `prompts/checks/verification-matrix.md` / `prompts/checks/plan-completeness.md` / `prompts/checks/api-path-check.md` / `prompts/checks/contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG status:todo,needMore,size:M,agent:node-opencode-s24-p24-906ae8` 均为流程/元数据标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=external-api-check.md,frontend-diag.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,migration-audit.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,evidence-provenance.md,multi-node-collaboration.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。
> **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check.sh --check` / `plan-lint.sh`），未运行 `go`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready，未创建 worktree；运行期证据由 `/work` 在 heavy 结点经 `heavy-run.sh --scope host` 生成。
> **核心文档一致性（[Core Update Required]）**：已读 `AGENTS.md` → `## Core Documents`，核对 `docs/spec/api/api.md` §7.15.1/§7.15.2b/§7.15.3、`docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-02/RS-12；按 #3727 Rev 3（已合入）的 `return_address` /「返程地址」口径先更新文档再改代码；`docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`、`docs/spec/database/database.md` 无新增差异不改。

## 0. 现状与依赖核对（只读，baseline `origin/develop` `7a3497cab`）

**依赖说明**：#3728 依赖 #3727 先落地的 `repair_requests.return_address`（模型字段 + migration + `POST /api/user/repair-services` 必填入参 + `GET /api/user/repair-services/:id` 的 `repair.return_address` 返回 + 顾客/员工详情、工作台待报价卡片、PC 详情的基本展示）。**#3727 已完成并合入**（`status:done`，fix `e26089514`，merge `2585349d2`，`git merge-base --is-ancestor 2585349d2 origin/develop` 为真）；#3727 Rev 3 已按 Owner 2026-12-25 口径把 `service_address` 重命名为 `return_address`、文案统一为「返程地址」。本单（Rev 2）按新口径只做**增量**：`ListTasks` 回填 `customer_phone`、维修师工作台待报价卡片展示顾客手机号、mobile 详情员工视角展示顾客手机号（并对齐返程地址展示）、PC 详情 Modal 补顾客手机号；不重复实现 #3727 已完成部分。

| # | 事实 | 位置（origin/develop，可复现） | 说明 |
|---|------|--------------------------------|------|
| F1 | 维修服务详情 `GET /api/user/repair-services/:id` 已有双上下文可见性守卫 `allowsServiceOrder`（顾客本人或商户员工/组合=本商户范围；纯维修师=本商户且 `technician_id` 双键本人；跨商户/非本人/网点/平台 → 403）；响应已有 `repair.return_address` 与 `customer{name,phone,address}`（`customer.phone` 取值：`users.phone`，若存在默认 `user_addresses` 且其 `phone` 非空则覆盖） | `backend/handlers/repair_service.go:791-890`（守卫 `:806`；`customer` 在 `:850-889`）；`backend/handlers/repair_visibility.go:497-515` | 手机号字段无需新增端点/新守卫，沿用现有 `allowsServiceOrder`；本单只做展示与列表只读回填 |
| F2 | 任务列表 `GET /api/repair-services` 目前仅回填 `user_name`，未回填顾客手机号；`return_address` 随 `models.RepairRequest` JSON 自动输出 | `backend/handlers/repair_service.go:2300-2368`（`ListTasks`，`resolveUserNamesByAnyID` 在 `:2359`，rows 循环 `:2361-2367`）；`backend/models/models.go:693`（`ReturnAddress ... json:"return_address"`） | 工作台「待报价/填写报价」卡片数据来自该列表 → 需批量为本页服务单回填只读 `customer_phone`（同商户范围，与详情 `customer.phone` 同源同口径；`scope=mine` 已限定本人指派），避免 N+1 与前端二次拉详情 |
| F3 | 维修师工作台待报价卡片已由 #3727 展示 `返程地址：{rr.return_address || t('未填写')}`，但无顾客手机号 | `frontend-mobile/src/components/TechRepairSections.jsx:280-312`（联系行 `:290`）；`t` 已 import（`:17`） | 只补 `顾客手机号` 一行（空值 `未提供`）；不改/不重复返程地址行文案 |
| F4 | 移动端详情基础信息卡已由 #3727 全状态展示 `返程地址`（顾客/员工共用，值 = `return_address` 快照 → `customer.address` 历史 fallback → `未填写`）；尚无面向员工/维修师的 `顾客联系信息` 卡或 `顾客手机号` 展示；`done_repair` 寄回面板已有 `detail.customer`（收件人/手机号/地址）展示 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:256`（`returnAddress`）、`:540-565`（基础信息卡含返程地址）、`:1068-1096`（`done_repair` 寄回面板）；`isStaffView` 定义 `:122` | 为 `isStaffView` 新增全状态「顾客联系信息」卡（`返程地址` 用同一 `returnAddress` 变量 + `顾客手机号` 用 `detail.customer.phone || 未提供`），保证与基础信息卡 fallback 口径一致；顾客视角不渲染；寄回面板既有展示保持不变 |
| F5 | PC `MerchantRepairList` 服务单详情 Modal 已由 #3727 展示 `返程地址` 行（同 fallback/未填写）；详情尚无 `顾客手机号` 行；列表「顾客」列已含 `customer_phone` | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:423`（列表列）、`:487-512`（Descriptions，`返程地址` 在 `:502-504`） | 详情 Modal 只补一行 `顾客手机号`（`detail?.customer?.phone` trim 后空 → `未提供`）；不改 `返程地址` 行与列表列 |
| F6 | 新用户可见文案遵循 `docs/topics/i18n-strategy.md`（源中文即 key、`t()` 缺失回退原串、`{name}` 插值）；`zh-CN.json` 已有 `返程地址`（:296）与 `未填写`（:298），无 `顾客联系信息` / `顾客手机号` / `未提供`；`docs/ops/i18n-inventory.*` 由 `node scripts/i18n-inventory-build.mjs` 重建、`node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md` 校验 | `frontend-mobile/src/i18n/index.js`；`frontend-mobile/src/i18n/locales/zh-CN.json`；`scripts/i18n-inventory-build.mjs`；`scripts/i18n-inventory-verify.mjs` | 本单新增 mobile 文案走 `t()` 并补 `zh-CN.json` 三个 key（只增不删），重建并校验 inventory；PC 按 Phase 3 暂不抽取 |
| F7 | 既有测试与证据基础设施：后端 `setupRepairServiceFixture`（`models.User`/`RepairRequest`/`svcPost`/`svcData`）；移动端 `vitest + @testing-library/react` 真实 `render(`/`fireEvent`/`screen`；PC 渲染证据走 `scripts/verify-3677-pc.mjs`（esbuild + headless Chromium，`CHROMIUM_NOT_FOUND` exit 2）；runner 结构见 `scripts/verify-3727.sh`（`verify_lib_provenance`/`verify_lib_finish`/`heavy` 持锁） | `backend/handlers/repair_service_test.go:28-140`；`frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx`、`repair-service-3727.test.jsx`；`scripts/verify-3677-pc.mjs`；`scripts/verify-3727.sh`；`scripts/verify-lib.sh` | 本单新增后端定向测试、mobile 真实 render 测试、PC headless render 脚本与统一 runner `scripts/verify-3728.sh`；不修改任何既有断言 |

## Issue 问题点 → 计划处置（plan-completeness）

| Issue 问题点 | 具体修改步骤 |
|---|---|
| 1. `return_address`（返程地址快照）对维修师可见 | #3727 已通过模型 JSON 序列化与详情/工作台/PC 展示提供基础；本单在 `GET /api/repair-services` 列表行继续随模型输出 `return_address` 并由 R1 断言，工作台待报价卡片保留既有 `返程地址` 行，mobile 详情的员工「顾客联系信息」卡复用同一 `returnAddress`（快照 → `customer.address` → `未填写`） |
| 2. 报价页面和维修服务单详情页向维修师展示该地址 | 工作台 `TechRepairSections.renderQuoteCard` 保留既有 `返程地址：{rr.return_address || 未填写}` 行；详情页 `RepairServiceDetail` 对 `isStaffView` 新增全状态「顾客联系信息」卡同时展示 `返程地址` 与 `顾客手机号`；详情页内报价面板同页受该卡覆盖；PC 详情 Modal 保留既有 `返程地址` 行 |
| 3. 顾客手机号在报价页、维修服务单详情页对维修师可见 | 后端 `ListTasks` 批量回填 `customer_phone`（按详情 `customer.phone` 同源：users 双键 + 默认地址 phone 覆盖）；详情 `Get` 已返回 `customer.phone`（沿用 `allowsServiceOrder`，不新增端点/不放宽权限）；mobile 详情员工卡与工作台待报价卡片展示 `顾客手机号`（空值 `未提供`）；PC 详情 Modal 补 `顾客手机号`（`detail.customer.phone` 空值 `未提供`） |
| 4. 历史老单无 `return_address` 快照时展示 fallback（现有 `customer.address`/未填写） | mobile 详情员工卡使用与基础信息卡相同的 `returnAddress` 计算（`return_address` → `customer.address` → `未填写`）；工作台待报价卡片无地址簿字段，空快照展示 `未填写`；PC 详情既有行保持 `return_address` → `customer.address` → `未填写`；R1/R2/R3 分别覆盖快照与空值 |
| 5. 沿用现有权限/可见范围守卫 | 不改 `allowsServiceOrder` / `applyServiceOrderScope` / `resolveRepairCallerScope` 逻辑；`ListTasks` 只在既有 `applyServiceOrderScope` 授权结果内批量回填手机号；R1 断言：指派维修师详情 200 可见 `return_address` 与 `customer.phone`，同商户未指派维修师详情 403 且响应体不含手机号，`scope=mine` 列表仅本人单且含 `customer_phone`/`return_address`，未指派维修师 `scope=mine` 不含本单 |
| 6. 仅顾客维修服务线（`repair_requests.type='service'`），不改租赁/v3 | 改动只落 `RepairServiceHandler.ListTasks`/维修服务 mobile 组件/PC 服务单详情；不触碰租赁、旧 v3 工单、分段物流费、模型/迁移/路由 |
| 7. 补充测试、文档、i18n | 后端定向测试 `repair_service_3728_test.go`；mobile render 测试 `repair-service-contact-3728.test.jsx`；PC render 脚本 `verify-3728-pc.mjs`；runner `verify-3728.sh`；Core Update 3 份文档；`zh-CN.json` 新 key + inventory 重建校验 |

## Core Update（[Core Update Required]，先文档后代码）

| 文档 | 当前状态（origin/develop） | 修改内容 | 原因 |
|------|----------------------------|----------|------|
| `docs/spec/api/api.md` §7.15.2b | 只写 `scope`/排序与 `list/total` 形状、`user_name` 补充，未写 `customer_phone` 与 `return_address` 行字段 | 增补 #3728 口径：`GET /api/repair-services` 行在既有 `applyServiceOrderScope` 授权结果内附带只读 `customer_phone`（按页内 `user_id` 批量解析 `users` 双键 `id`/`iam_sub`，默认地址 `user_addresses.phone` 非空时覆盖，与详情 `customer.phone` 同源；无值输出空串）与 `return_address`（#3727 模型字段序列化输出）；不新增端点/不放宽权限 | 列表响应契约需与前端工作台待报价卡片消费一致 |
| `docs/spec/api/api.md` §7.15.3 | 已写 `repair.return_address` 快照与 `customer.address` fallback，未写明 `customer{name,phone,address}` 对维修师/员工的可见口径 | 增补 #3728 口径：响应 `repair.return_address` 与 `customer.phone` 仅对顾客本人或通过 `allowsServiceOrder` 的调用方返回（指派维修师/本商户员工/组合；其他 403/404），手机号可见范围与既有守卫一致，不新增/不放宽权限 | 明确手机号与返程地址可见范围，防止越权读取 |
| `docs/spec/ui/ui.md` §3.25 | 已写 #3727 维修师工作台待报价卡片/详情基础信息卡/PC 详情 `返程地址` 展示，未写 #3728 顾客手机号与员工联系信息卡 | 增补 #3728 条目：工作台待报价卡片展开「填写报价」时在既有 `返程地址` 行旁展示 `顾客手机号`（`customer_phone` 或 `未提供`）；`RepairServiceDetail` 在 `isStaffView` 全状态展示「顾客联系信息」卡（`返程地址` 同基础卡 fallback 顺序 + `顾客手机号` 取 `detail.customer.phone` 或 `未提供`），顾客视角不渲染；PC 服务单详情 Modal 在既有 `返程地址` 行旁补 `顾客手机号`（`detail.customer.phone` 或 `未提供`）；H5/weapp 共用 `.jsx`，Taro 组件无原生 HTML；文案统一「返程地址」「顾客手机号」 | UI 规格与实现/验收一致 |
| `docs/cases/repair-service.md` RS-02 报价 / RS-12 详情 | RS-02 工作台待报价卡片已写 `返程地址`，未写顾客手机号；RS-12 详情未写员工视角「顾客联系信息」卡与 PC 详情顾客手机号 | RS-02 增补：待报价卡片/报价页面对承接维修师同时展示 `返程地址`（既有）与 `顾客手机号`（来源任务列表 `return_address`/`customer_phone`，空值 `未填写`/`未提供`）；RS-12 增补：`isStaffView` 全状态「顾客联系信息」卡（`返程地址` + `顾客手机号`，顾客视角不展示），PC 详情 Modal 同步 `顾客手机号`；手机号仅经既有可见性守卫（指派维修师/商户员工/顾客本人） | 用例文档记录维修师联系顾客/上门所需信息与权限边界 |

> 不改 `docs/spec/database/database.md`（`return_address` 列/迁移/字段说明由 #3727 负责）；不改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无新增跨端差异）。

## 1. 实现设计（实现前锁定）

### 1.1 后端（`backend/handlers/repair_service.go`，仅 `ListTasks` + 新私有 helper）

- 新增私有 helper `resolveCustomerPhonesByAnyID(db *gorm.DB, ids []string) map[string]string`（放在 `resolveUserNamesByAnyID` 附近，`:551`）：
  - 对 `ids` 去空/去重；空输入直接返回空 map（不发起 `IN ()` 查询）。
  - 用 `db`（`ListTasks` 已带 `database.IdentityCtx(ctx)`）查询 `models.User`：`SELECT id, iam_sub, phone FROM users WHERE id IN ? OR iam_sub IN ?`；构建双键映射 `key → localUserID` 与 `key → phone`（`u.ID` 与 `u.IAMSub` 非空时均登记），与 `resolveUserNamesByAnyID` / `Get` 的双键口径一致。
  - 收集 localUserID 后批量查询 `models.UserAddress`：`WHERE user_id IN ? ORDER BY is_default DESC, created_at DESC`；按 `user_id` 只取排序后的第一行（与 `Get` 的 `.Order("is_default DESC, created_at DESC").First(&addr)` 一致），若该行 `phone` 非空则用其覆盖对应用户 localID 的 phone；随后把 `key → localUserID` 的所有键映射为最终 phone（保持 `Get` 的 `customer.phone` 口径：`users.phone`，默认地址 `phone` 非空时覆盖）。
  - 返回 `map[key]string`，缺失键查得空字符串。
- `ListTasks` 在 `nameByUser := resolveUserNamesByAnyID(db, userIDs)` 后调用 `phoneByUser := resolveCustomerPhonesByAnyID(db, userIDs)`；rows 循环内追加 `m["customer_phone"] = phoneByUser[rr.UserID]`（空值输出空串），不修改 `user_name`、`list`/`total` 形状与排序；`return_address` 由 `json.Marshal(rr)` 自动带出（#3727 字段）。
- `Get`：保持现有 `allowsServiceOrder` 守卫与 `customer{name,phone,address}` 输出不变；不新增/不修改任何端点、路由、模型或迁移。
- 不改 `applyServiceOrderScope`、`allowsServiceOrder`、`resolveRepairCallerScope`、`ListMerchantRepairServices` 的权限范围逻辑。

### 1.2 Mobile 共享报价/工作台（`frontend-mobile/src/components/TechRepairSections.jsx`）

- `renderQuoteCard(rr)` 展开面板（`isOpen` 分支，既有 `返程地址` 行之后、`RepairServiceQuoteForm` 之前）新增一行：
  ```jsx
  <Text style={{ fontSize: 12, color: '#52525B' }}>
    {t('顾客手机号')}：{String(rr.customer_phone || '').trim() || t('未提供')}
  </Text>
  ```
- **保留**既有 `返程地址` 行原样（`{t('返程地址')}：{rr.return_address || t('未填写')}`），不重复、不改文案。
- 仅使用 Taro `View`/`Text`（weapp 渲染可见可点，无原生 HTML 标签）；不修改 `RepairServiceQuoteForm` 的提交字段/校验/布局；MyRepairs「维修服务」Tab 内联与 `/tech-repair-workbench` 共享同一组件，两个入口同时生效。

### 1.3 Mobile 维修服务详情（`frontend-mobile/src/pages/RepairServiceDetail.jsx`）

- 在基础信息卡（`:540-565`，已含 `返程地址`）之后新增 `isStaffView` 条件卡片（全状态，含 `pending_quote` 起）：
  ```jsx
  {isStaffView && (
    <View style={cardStyle}>
      <Text style={{ fontSize: 13, fontWeight: 'bold', color: '#18181B' }}>{t('顾客联系信息')}</Text>
      <View style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
        <Text style={{ fontSize: 12, color: '#71717A' }}>{t('返程地址')}</Text>
        <Text style={{ fontSize: 13, color: '#3F3F46' }}>{returnAddress}</Text>
      </View>
      <View style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
        <Text style={{ fontSize: 12, color: '#71717A' }}>{t('顾客手机号')}</Text>
        <Text style={{ fontSize: 13, color: '#3F3F46' }}>{String(detail?.customer?.phone || '').trim() || t('未提供')}</Text>
      </View>
    </View>
  )}
  ```
- `returnAddress` 复用既有 `:256` 变量（`rr.return_address → detail.customer.address → 未填写`），避免 fallback 口径分裂；基础信息卡对顾客/员工保持不变。
- 顾客视角（`!isStaffView`）不渲染该卡，不出现 `顾客联系信息`/`顾客手机号`/手机号；详情页报价面板（`isStaffView && rr.status === 'pending_quote' && rr.technician_id`）同页位于该卡之后，满足地址与手机号同时可见；`done_repair` 寄回面板既有 `detail.customer` 展示保持不变。
- 不新增原生 HTML 标签、不改动作面板/请求逻辑/路由/样式主题。

### 1.4 PC 服务单详情（`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`）

- 在详情 Modal 的 `Descriptions`（`:487-512`）中，既有 `返程地址` 行（`:502-504`，保留不动）之后新增一行：
  ```jsx
  <Descriptions.Item label="顾客手机号" span={2}>
    {String(detail?.customer?.phone || '').trim() || '未提供'}
  </Descriptions.Item>
  ```
- 不改列表列（`顾客` 列已有 `customer_phone`）、不改 `openDetail` 数据源（仍 `GET /api/user/repair-services/:id`）、不改转派/权限门控。

### 1.5 测试（新增，均为生产入口/真实 render）

- **后端** `backend/handlers/repair_service_3728_test.go`（复用 `setupRepairServiceFixture`，不新增 `gorm.Open`/DDL/TRUNCATE）：
  - 测试函数 `TestRepairService3728_TechnicianContactVisibility`；`f := setupRepairServiceFixture(t)`，顾客 actor `testutil.MakeCustomer("", f.customerSub)`；GORM 更新顾客 `users.phone = "13900003728"`（`f.customerID`）。
  - 准备第二维修师（新建本地 `models.User`（TenantID=f.tenantID/OrgID=f.orgID，id==iam_sub）+ `models.TechnicianProfile{Status:"active"}` + `models.SiteMember{Role:"repair_technician"}` 视夹具需要）用于「他人单」；`POST /api/user/repair-services` 创建服务单 A（`description`, `technician_id=f.techID`, `return_address:"上海市徐汇区返程地址 3728"`）→ 20000，`status=pending_quote`，锁定 `f.techID`；另建服务单 B 指派给第二维修师（用于 `scope=mine` 仅本人单断言）。
  - 指派维修师 actor（`TenantID:f.tenantID, OrgID:f.orgID, UserID:f.techID, Role:"STAFF", FunctionalRoles:["repair_technician"]`）`GET /api/user/repair-services/:id`（A）→ 200，`data.repair.return_address == "上海市徐汇区返程地址 3728"` 且 `data.customer.phone == "13900003728"` → `TECH_DETAIL_ADDRESS=1`、`TECH_DETAIL_PHONE=1`。
  - 商户员工 actor（`UserID:f.otherStaffSub`, `Role:"STAFF"`, `FunctionalRoles:["merchant_staff"]`）GET A → 200 且 `data.customer.phone == "13900003728"` → `MERCHANT_STAFF_DETAIL_PHONE=1`（保持既有 `allowsServiceOrder` 范围）。
  - 同商户未指派维修师（新本地用户，JWT 身份为该用户，`FunctionalRoles:["repair_technician"]`）GET A → 403，原始响应体不含 `"13900003728"` → `NEGATIVE_UNRELATED_TECH_DENIED=1`、`NEGATIVE_UNRELATED_TECH_NO_PHONE=1`。
  - 指派维修师 `GET /api/repair-services?scope=mine` → 200，`list` 仅含 A（不含 B），行内 `customer_phone == "13900003728"`、`return_address == "上海市徐汇区返程地址 3728"` → `LIST_MINE_PHONE=1`、`LIST_MINE_ADDRESS=1`、`LIST_MINE_SCOPE_ONLY=1`；未指派维修师 `scope=mine` → 200 且 `list` 不含 A → `NEGATIVE_UNRELATED_LIST_ABSENT=1`。
  - 地址簿同源复核：创建默认 `models.UserAddress{UserID:f.customerID, Phone:"13900003999", ..., IsDefault:true}` 后再次 GET A 与 `GET /api/repair-services?scope=mine`，断言详情 `data.customer.phone` 与列表行 `customer_phone` 同为 `"13900003999"`（与 `Get` 的默认地址 phone 覆盖口径一致，计入 `TECH_DETAIL_PHONE`/`LIST_MINE_PHONE` 两个 token 的合取条件）。
  - 所有 token 用 `fmt.Printf("NAME=%d\n", bit)` 输出供 runner 提取；断言使用 testify `require/assert`；每个子场景自包含且不依赖其他测试残留。
- **Mobile** `frontend-mobile/scripts/page-smoke/repair-service-contact-3728.test.jsx`（vitest + jsdom + 真实 `render(` / `fireEvent` / `waitFor` / `screen`，mock `fetch`，不 mock 组件内部实现）：
  - 员工 token `makeToken()` + `RepairServiceDetail` 渲染夹具（`repair.status='pending_quote'`、`repair.technician_id='tech-1'`、`repair.return_address='上海市徐汇区返程地址 3728'`、`customer.phone='13900003728'`、`customer.address='上海市黄浦区历史地址'`）→ 断言「顾客联系信息」「返程地址」与值、`顾客手机号` 与值可见 → `DETAIL_STAFF_ADDRESS=1`、`DETAIL_STAFF_PHONE=1`。
  - 顾客 token `customerToken()` 渲染同一夹具 → 断言「顾客联系信息」卡不出现、`顾客手机号` 与手机号文本不渲染（基础信息卡 `返程地址` 仍可见）→ `NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=1`。
  - 员工详情空值夹具（`return_address:''`、`customer.address:'上海市黄浦区历史地址'`、`customer.phone:''`）→ 员工卡 `返程地址` 显示 `customer.address` fallback、`顾客手机号` 显示 `未提供`；工作台待报价卡片空夹具（`return_address:''`、`customer_phone:''`）→ 展开显示 `未填写`/`未提供` → `EMPTY_ADDRESS_FALLBACK=1`、`EMPTY_PHONE_FALLBACK=1`。
  - `TechRepairSections` 真实 render：mock 六个列表查询，`status=pending_quote` 返回一条（含 `return_address` 与 `customer_phone`），点击 `填写报价` 展开 → 断言 `返程地址：…` 与 `顾客手机号：13900003728` 可见且联系信息行位于报价表单之前 → `WORKBENCH_QUOTE_ADDRESS=1`、`WORKBENCH_QUOTE_PHONE=1`。
  - `afterEach` `cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`。
- **PC** `scripts/verify-3728-pc.mjs`（复用 `scripts/verify-3677-pc.mjs` 的 esbuild + headless Chromium harness，mock `/site-members/me`、`/api/merchant/repair-requests`、`/api/admin/repair-services` 列表与 `/api/user/repair-services/:id` 详情夹具）：
  - 列表含服务单 row-a（详情 `repair.return_address='上海市徐汇区返程地址 3728'`、`customer.phone='13900003728'`）与 row-b（`return_address:''`、`customer.address='上海市黄浦区历史地址'`、`customer.phone:''`）；先点 row-a「详情」→ 断言 Modal 文本含 `返程地址` + 快照值、`顾客手机号` + 手机号值；关闭 Modal 后再点 row-b「详情」→ 断言 `返程地址` 显示 `customer.address` fallback、`顾客手机号` 显示 `未提供` → 输出 `PC_DETAIL_ADDRESS=1`、`PC_DETAIL_PHONE=1`、`PC_RENDER_FATAL=0`（`ERRORS` 为空），全部断言成立 exit 0；Chromium 缺失 `CHROMIUM_NOT_FOUND` exit 2（判 FAIL，不 SKIP）。
- **Runner** `scripts/verify-3728.sh`：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3728`；末行 `verify_lib_finish 3728`；`verify_lib_dirty` 排除 `docs/evidence/3728` 与 `tmp`；支持 `r1 r2 r3 r4 r5 all`；重命令经 `heavy-run.sh --scope host` 单条持锁；Node 22 缺失/依赖缺失 exit 2 不得 PASS；所有合同 token 必须 `expect` 为期望值，否则该行失败并最终 `RESULT: FAIL`。
  - `r1`：`cd backend && heavy go build ./...` + `heavy go test ./handlers -run 'TestRepairService3728' -count=1 -v`，提取/校验上述 token 与 `GO_BUILD_EXIT=0`、`BE_CONTACT_TEST_EXIT=0`；写 `docs/evidence/3728/R1-backend-contact.txt`。
  - `r2`：Node 22 `cd frontend-mobile && ./node_modules/.bin/vitest run --config vitest.config.js scripts/page-smoke/repair-service-contact-3728.test.jsx`，校验 token 与 `MOBILE_CONTACT_TEST_EXIT=0`；写 `docs/evidence/3728/R2-mobile-contact-render.txt`。
  - `r3`：`heavy node scripts/verify-3728-pc.mjs`，校验 `PC_DETAIL_ADDRESS=1` `PC_DETAIL_PHONE=1` `PC_RENDER_FATAL=0` `PC_CONTACT_RENDER_EXIT=0`；写 `docs/evidence/3728/R3-pc-detail-contact.txt`。
  - `r4`：Node 22 `eslint --no-ignore -f json` 统计 `src/components/TechRepairSections.jsx` + `src/pages/RepairServiceDetail.jsx` + `scripts/page-smoke/repair-service-contact-3728.test.jsx` 的 `no-undef`（=0）；定向 vitest 回归（新测试 + `repair-service-detail-3657/3661`、`repair-service-complete-photo-3673`、`repair-service-paid-coupon-3677`、`repair-service-timeline-labels-3680`、`repair-service-return-entry-3689`、`repair-service-3727`、`repair-service-detail-refresh-h5/weapp-3697`、`repair-service-adjust-3622`、`repair-service-adjust-split-3662`、`repair-service-adjust-baseline-3681`）；`rm -rf dist-h5 dist-weapp` 后 `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针计数=0；PC ESLint 变更文件 `no-undef` 数 + `cd frontend-pc && npm run build`；写 `docs/evidence/3728/R4-regression-build.txt`，校验 `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0`。
  - `r5`：文档静态断言（`grep -Fq`）：api.md 含 `#3728`、`customer_phone`、批量回填口径（`DOC_API_LIST_CUSTOMER_PHONE=1`）与 `allowsServiceOrder`、`customer.phone`（`DOC_API_DETAIL_CONTACT=1`）；ui.md 含 `#3728`、`顾客手机号`、`顾客联系信息`、`未提供`（`DOC_UI_TECH_CONTACT=1`）；repair-service.md 含 `#3728`、`顾客联系信息`、`customer_phone`（`DOC_CASE_REPAIR_CONTACT=1`）；三份文档不得含旧 `service_address`/`上门/发回地址`（出现即 FAIL）；`node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md` 退出 0（`I18N_INVENTORY_VERIFY_EXIT=0`）；写 `docs/evidence/3728/R5-docs-sync.txt`，校验 `DOCS_CHECK_EXIT=0`。
- `/work` 在 fix commit 之后于干净 worktree 运行 `bash scripts/verify-3728.sh all` 刷新 R1–R5，生成 `docs/evidence/3728/plan.md`（与 Accepted Plan 评论逐字一致）、`docs/evidence/3728/evidence.json`（schema v1，`dirty=false`，每合同行恰好一条 `pass=true`，`commit` 等于最新 fix commit，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3728/pre-ready-3728.json`（`pre-ready-check.sh` 持久 gate 报告）。

### 1.6 i18n（Core 规范，先字典后代码）

- `frontend-mobile/src/i18n/locales/zh-CN.json` 新增 key（值为源中文本身）：`顾客联系信息`、`顾客手机号`、`未提供`；既有 `返程地址`/`未填写` 复用不重复添加、不修改既有 key。
- `node scripts/i18n-inventory-build.mjs` 重建 `docs/ops/i18n-inventory.csv` 与 `docs/ops/i18n-inventory.md`；`node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md` 通过（保留 `RepairServiceCreate` 263/267 行硬编码断言不受本单影响）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端联系可见性：指派维修师详情含 `return_address` 与 `customer.phone`；同商户员工按既有守卫可见；未指派维修师 403 且响应不含手机号；`GET /api/repair-services?scope=mine` 行含 `return_address`/`customer_phone` 且仅本人单；默认地址 phone 覆盖后列表与详情同值 | `backend/handlers/repair_service.go`、`backend/handlers/repair_service_3728_test.go`、`scripts/verify-3728.sh` | `bash scripts/verify-3728.sh r1`（`GET /api/user/repair-services/:id` 与 `GET /api/repair-services?scope=mine` 经 gin httptest 真实路由调用；`go build ./...` 编译冒烟） | 服务单 `type=service`、`status=pending_quote`、已指派维修师、顾客有手机号、`return_address` 有值；未指派同商户维修师请求同一单；另有一张他人单；种子默认地址带不同 phone | backend（PostgreSQL 测试夹具） | `GO_BUILD_EXIT=0` `BE_CONTACT_TEST_EXIT=0` `TECH_DETAIL_ADDRESS=1` `TECH_DETAIL_PHONE=1` `MERCHANT_STAFF_DETAIL_PHONE=1` `LIST_MINE_PHONE=1` `LIST_MINE_ADDRESS=1` `LIST_MINE_SCOPE_ONLY=1` `NEGATIVE_UNRELATED_TECH_DENIED=1` `NEGATIVE_UNRELATED_TECH_NO_PHONE=1` `NEGATIVE_UNRELATED_LIST_ABSENT=1` | `bash scripts/verify-3728.sh r1` → `docs/evidence/3728/R1-backend-contact.txt` |
| R2 mobile 联系信息真实 render：员工详情「顾客联系信息」卡（返程地址+顾客手机号）；顾客视角隐藏；工作台待报价卡片展开显示返程地址+顾客手机号（位于报价表单前）；空值 fallback/占位 | `frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-contact-3728.test.jsx`、`frontend-mobile/src/i18n/locales/zh-CN.json` | `bash scripts/verify-3728.sh r2`（vitest jsdom 真实 `render(`/`fireEvent` + `RepairServiceDetail` 与 `TechRepairSections`） | 员工 token `makeToken()` 与顾客 token `customerToken()` 分别渲染同一详情夹具（`pending_quote`/已指派/`return_address` 有值/`customer.phone` 有值）；空值夹具；工作台 `pending_quote` 列表项展开「填写报价」 | mobile（H5/weapp 共用 `.jsx`，jsdom 真实 render） | `MOBILE_CONTACT_TEST_EXIT=0` `DETAIL_STAFF_ADDRESS=1` `DETAIL_STAFF_PHONE=1` `NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=1` `WORKBENCH_QUOTE_ADDRESS=1` `WORKBENCH_QUOTE_PHONE=1` `EMPTY_ADDRESS_FALLBACK=1` `EMPTY_PHONE_FALLBACK=1` | `bash scripts/verify-3728.sh r2` → `docs/evidence/3728/R2-mobile-contact-render.txt` |
| R3 PC 服务单详情 Modal：既有 `返程地址` 行（快照/历史 fallback）+ 新增 `顾客手机号` 行（有值/`未提供`）；无渲染异常 | `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3728-pc.mjs`、`scripts/verify-3728.sh` | `bash scripts/verify-3728.sh r3`（esbuild + headless Chromium 点击列表「详情」打开 Modal） | 商户管理员打开服务单列表；row-a 有 `return_address` 快照与 `customer.phone`；row-b 空快照走 `customer.address` fallback 且 `customer.phone` 空 | PC（headless Chromium 真实 DOM） | `PC_CONTACT_RENDER_EXIT=0` `PC_DETAIL_ADDRESS=1` `PC_DETAIL_PHONE=1` `PC_RENDER_FATAL=0` | `bash scripts/verify-3728.sh r3` → `docs/evidence/3728/R3-pc-detail-contact.txt` |
| R4 回归与构建：变更文件 ESLint `no-undef=0`；既有维修服务移动端 smoke 定向回归；fresh `build:h5`/`build:weapp`；wxml 全量原生 HTML 探针=0；PC ESLint + `npm run build` | `frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-contact-3728.test.jsx`、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`、`scripts/verify-3728.sh` | `bash scripts/verify-3728.sh r4`（Node 22 eslint + vitest 回归集合 + `npm run build:h5` + `npm run build:weapp` + wxml probe；PC eslint + `npm run build`） | fix commit 后干净 worktree；Node 22 与依赖可用；移动端维修服务测试集合（含新测试与 #3727 既有测试） | mobile（H5 + weapp 构建产物）+ PC 构建 | `MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | `bash scripts/verify-3728.sh r4` → `docs/evidence/3728/R4-regression-build.txt` |
| R5 文档与 i18n 同步：api.md/ui.md/repair-service.md 写入 #3728 增量口径；zh-CN.json 新 key 与重建后的 inventory csv/md parity/supplemental/md 校验通过；三份文档不含旧 `service_address`/`上门/发回地址` | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/repair-service.md`、`docs/ops/i18n-inventory.csv`、`docs/ops/i18n-inventory.md`、`frontend-mobile/src/i18n/locales/zh-CN.json`、`scripts/verify-3728.sh` | `bash scripts/verify-3728.sh r5`（grep 静态断言 + `node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md`） | fix commit 后文档文本与 i18n 字典/inventory 已更新 | docs + i18n 静态校验 | `DOC_API_LIST_CUSTOMER_PHONE=1` `DOC_API_DETAIL_CONTACT=1` `DOC_UI_TECH_CONTACT=1` `DOC_CASE_REPAIR_CONTACT=1` `I18N_INVENTORY_VERIFY_EXIT=0` `DOCS_CHECK_EXIT=0` | `bash scripts/verify-3728.sh r5` → `docs/evidence/3728/R5-docs-sync.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | PG `setupRepairServiceFixture`：顾客 `phone=13900003728`、指派维修师 `f.techID`、商户员工 `f.otherStaffSub`、未指派同商户维修师、第二维修师；服务单 A `return_address='上海市徐汇区返程地址 3728'`、服务单 B 指派他人；默认 `UserAddress{Phone:'13900003999', IsDefault:true}` | `bash scripts/verify-3728.sh r1`（`POST /api/user/repair-services`、`GET /api/user/repair-services/:id`、`GET /api/repair-services?scope=mine` 真实 gin 路由 + `go build ./...`） | `docs/evidence/3728/R1-backend-contact.txt` | 首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `BE_CONTACT_TEST_EXIT=0` `TECH_DETAIL_ADDRESS=1` `TECH_DETAIL_PHONE=1` `MERCHANT_STAFF_DETAIL_PHONE=1` `LIST_MINE_PHONE=1` `LIST_MINE_ADDRESS=1` `LIST_MINE_SCOPE_ONLY=1` `NEGATIVE_UNRELATED_TECH_DENIED=1` `NEGATIVE_UNRELATED_TECH_NO_PHONE=1` `NEGATIVE_UNRELATED_LIST_ABSENT=1` | 详情缺 `return_address`/`customer.phone`；列表缺 `customer_phone`/`return_address`；`customer_phone` 只读 `users.phone` 不跟随默认地址覆盖而与详情不一致；未指派维修师 GET 非 403 或响应含手机号；`scope=mine` 列表含他人单（B）或缺字段；编译/定向测试非 0 |
| R2 | vitest jsdom：`RepairServiceDetail` 员工/顾客 token + 详情夹具（`pending_quote`、`technician_id`、`return_address`、`customer.phone/address`）；空值夹具（`return_address:''` + `customer.address`，`customer.phone:''`）；`TechRepairSections` pending_quote 列表项（有值 + 空值，mock 六个列表查询）；`zh-CN.json` 真身 | `bash scripts/verify-3728.sh r2`（真实 `render(`/`fireEvent`/`screen`） | `docs/evidence/3728/R2-mobile-contact-render.txt` | 首行 provenance；末行 `RESULT: PASS`；`MOBILE_CONTACT_TEST_EXIT=0` `DETAIL_STAFF_ADDRESS=1` `DETAIL_STAFF_PHONE=1` `NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=1` `WORKBENCH_QUOTE_ADDRESS=1` `WORKBENCH_QUOTE_PHONE=1` `EMPTY_ADDRESS_FALLBACK=1` `EMPTY_PHONE_FALLBACK=1` | 顾客视角渲染 `顾客联系信息`/`顾客手机号`；员工详情缺 `返程地址` 或顾客手机号；文案非「返程地址」/「顾客手机号」或出现旧「上门/发回地址」；工作台待报价卡片缺手机号/改掉既有地址行/联系信息位于报价表单之后；空值显示 `undefined`/缺 `未填写`/`未提供`；空快照未走 `customer.address` fallback；vitest 非 0 |
| R3 | esbuild + headless Chromium：PC `MerchantRepairList` 列表 row-a/row-b + 详情夹具（A 快照+phone；B 空快照+`customer.address`+phone 空）；`/site-members/me`、`/api/admin/repair-services`、`/api/user/repair-services/:id` mock | `bash scripts/verify-3728.sh r3`（真实 DOM 点击「详情」断言 Modal） | `docs/evidence/3728/R3-pc-detail-contact.txt` | 首行 provenance；末行 `RESULT: PASS`；`PC_CONTACT_RENDER_EXIT=0` `PC_DETAIL_ADDRESS=1` `PC_DETAIL_PHONE=1` `PC_RENDER_FATAL=0` | PC 详情 Modal 缺 `顾客手机号` 行或值；空快照未 fallback 到 `customer.address`；空手机号未显示 `未提供`；出现旧 `service_address`/`上门/发回地址`；渲染异常（`PC_RENDER_FATAL` 非 0）；Chromium 缺失 exit 2 判 FAIL |
| R4 | fix commit 后干净 worktree；Node 22；mobile/PC 依赖；维修服务移动端 smoke 测试集合（新测试 + detail/complete/paid/timeline/return-entry/3727/refresh/adjust 回归）；fresh dist-h5/dist-weapp；PC eslint/build | `bash scripts/verify-3728.sh r4`（ESLint + vitest 回归 + build:h5 + build:weapp + wxml 探针 + PC ESLint + PC build） | `docs/evidence/3728/R4-regression-build.txt` | 首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；移动端详情/工作台新增裸原生 HTML 标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 |
| R5 | fix commit 后文档文本（api.md/ui.md/repair-service.md）+ `zh-CN.json` 新 key（`顾客联系信息`/`顾客手机号`/`未提供`）+ 重建后的 inventory csv/md | `bash scripts/verify-3728.sh r5`（grep 静态断言 + `i18n-inventory-verify.mjs --parity --check-supplemental --check-md`） | `docs/evidence/3728/R5-docs-sync.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOC_API_LIST_CUSTOMER_PHONE=1` `DOC_API_DETAIL_CONTACT=1` `DOC_UI_TECH_CONTACT=1` `DOC_CASE_REPAIR_CONTACT=1` `I18N_INVENTORY_VERIFY_EXIT=0` `DOCS_CHECK_EXIT=0` | 文档缺 #3728/字段/权限口径；三份文档含旧 `service_address`/`上门/发回地址`；i18n inventory 与实时扫描不 parity 或 supplemental/md 校验失败；`zh-CN.json` 缺失新 key；任一 token 0 |

### Assertions

- headers：每条产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3728`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 11 个 token；R2 8 个 token；R3 4 个 token；R4 9 个 token；R5 6 个 token）。
- ID set：R1 tokens = `GO_BUILD_EXIT`、`BE_CONTACT_TEST_EXIT`、`TECH_DETAIL_ADDRESS`、`TECH_DETAIL_PHONE`、`MERCHANT_STAFF_DETAIL_PHONE`、`LIST_MINE_PHONE`、`LIST_MINE_ADDRESS`、`LIST_MINE_SCOPE_ONLY`、`NEGATIVE_UNRELATED_TECH_DENIED`、`NEGATIVE_UNRELATED_TECH_NO_PHONE`、`NEGATIVE_UNRELATED_LIST_ABSENT`；R2 tokens = `MOBILE_CONTACT_TEST_EXIT`、`DETAIL_STAFF_ADDRESS`、`DETAIL_STAFF_PHONE`、`NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN`、`WORKBENCH_QUOTE_ADDRESS`、`WORKBENCH_QUOTE_PHONE`、`EMPTY_ADDRESS_FALLBACK`、`EMPTY_PHONE_FALLBACK`；R3 tokens = `PC_CONTACT_RENDER_EXIT`、`PC_DETAIL_ADDRESS`、`PC_DETAIL_PHONE`、`PC_RENDER_FATAL`；R4 tokens = `MOBILE_ESLINT_EXIT`、`MOBILE_ESLINT_UNDEF`、`MOBILE_REGRESSION_EXIT`、`MOBILE_H5_BUILD_EXIT`、`MOBILE_WEAPP_BUILD_EXIT`、`WEAPP_RAW_HTML_COUNT`、`PC_ESLINT_EXIT`、`PC_ESLINT_UNDEF`、`PC_BUILD_EXIT`；R5 tokens = `DOC_API_LIST_CUSTOMER_PHONE`、`DOC_API_DETAIL_CONTACT`、`DOC_UI_TECH_CONTACT`、`DOC_CASE_REPAIR_CONTACT`、`I18N_INVENTORY_VERIFY_EXIT`、`DOCS_CHECK_EXIT`。
- language：用户面中文文案逐字断言「顾客联系信息」「返程地址」「顾客手机号」「未填写」「未提供」「填写报价」；文档断言使用原词 `#3728`、`customer_phone`、`allowsServiceOrder`、`return_address`、`customer.phone`、`顾客联系信息`、`顾客手机号`、`未提供`；禁止旧 `service_address`/「上门/发回地址」。
- derived values：API `data.repair.return_address == "上海市徐汇区返程地址 3728"`；`data.customer.phone == "13900003728"`（种子默认地址 phone 覆盖后为 `"13900003999"` 且列表与详情一致）；`scope=mine` 列表行 `customer_phone`/`return_address` 等于夹具值且不含他人单；布尔 token 为 1/0；`*_EXIT=0`、`*_UNDEF=0`、`WEAPP_RAW_HTML_COUNT=0`、`PC_RENDER_FATAL=0`。
- title/section order：mobile 详情先断言员工 token 下「顾客联系信息」卡（含 `返程地址` + `顾客手机号`）可见，再断言顾客 token 下同卡不出现；工作台先展开待报价卡片再断言联系信息在报价表单之前；PC 依次点「详情」断言 Modal 文本。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3728` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`；`docs/evidence/3728/plan.md` 与 Accepted Plan 评论逐字一致。
- negative：见各 G0 行 negative 列；任一反例出现对应 token 非期望值即 FAIL。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3728/R1-backend-contact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3728/R2-mobile-contact-render.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3728/R3-pc-detail-contact.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3728/R4-regression-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3728/R5-docs-sync.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3728.sh r1` | `docs/evidence/3728/R1-backend-contact.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`GO_BUILD_EXIT=0` `BE_CONTACT_TEST_EXIT=0` `TECH_DETAIL_ADDRESS=1` `TECH_DETAIL_PHONE=1` `MERCHANT_STAFF_DETAIL_PHONE=1` `LIST_MINE_PHONE=1` `LIST_MINE_ADDRESS=1` `LIST_MINE_SCOPE_ONLY=1` `NEGATIVE_UNRELATED_TECH_DENIED=1` `NEGATIVE_UNRELATED_TECH_NO_PHONE=1` `NEGATIVE_UNRELATED_LIST_ABSENT=1` | 同左 | 详情缺 `return_address`/`customer.phone`；列表缺 `customer_phone`/`return_address`；列表与详情手机号不一致（未按默认地址覆盖）；未指派维修师 GET 非 403 或响应含手机号；`scope=mine` 列表含他人单或缺字段；`go build`/定向测试非 0 → 对应 token 反向/exit 非 0 | dev |
| R2 | `bash scripts/verify-3728.sh r2` | `docs/evidence/3728/R2-mobile-contact-render.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_CONTACT_TEST_EXIT=0` `DETAIL_STAFF_ADDRESS=1` `DETAIL_STAFF_PHONE=1` `NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=1` `WORKBENCH_QUOTE_ADDRESS=1` `WORKBENCH_QUOTE_PHONE=1` `EMPTY_ADDRESS_FALLBACK=1` `EMPTY_PHONE_FALLBACK=1` | 同左 | 顾客视角仍显示员工联系卡/手机号；员工详情或工作台待报价卡片缺返程地址/顾客手机号；出现旧「上门/发回地址」；空字段显示 `undefined` 或缺 `未填写`/`未提供`；空快照未 fallback `customer.address`；vitest 非 0 → 对应 token 反向/exit 非 0 | dev |
| R3 | `bash scripts/verify-3728.sh r3` | `docs/evidence/3728/R3-pc-detail-contact.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`PC_CONTACT_RENDER_EXIT=0` `PC_DETAIL_ADDRESS=1` `PC_DETAIL_PHONE=1` `PC_RENDER_FATAL=0` | 同左 | PC 详情 Modal 不含返程地址/顾客手机号；空快照未 fallback 到 `customer.address`；空手机号未显示 `未提供`；含旧 `service_address`/`上门/发回地址`；渲染异常（`PC_RENDER_FATAL` 非 0）；Chromium 缺失 exit 2 判 FAIL；任一 token 不符 | dev |
| R4 | `bash scripts/verify-3728.sh r4` | `docs/evidence/3728/R4-regression-build.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `PC_ESLINT_EXIT=0` `PC_ESLINT_UNDEF=0` `PC_BUILD_EXIT=0` | 同左 | 任一 ESLint/定向回归/构建非 0；`no-undef>0`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 或全量后端测试作为行级命令（不允许，由批次 gate 承担）；任一 token 不符 | dev |
| R5 | `bash scripts/verify-3728.sh r5` | `docs/evidence/3728/R5-docs-sync.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOC_API_LIST_CUSTOMER_PHONE=1` `DOC_API_DETAIL_CONTACT=1` `DOC_UI_TECH_CONTACT=1` `DOC_CASE_REPAIR_CONTACT=1` `I18N_INVENTORY_VERIFY_EXIT=0` `DOCS_CHECK_EXIT=0` | 同左 | 文档缺 #3728/字段/权限口径；三份文档含旧 `service_address`/`上门/发回地址`；i18n inventory parity/supplemental/md 校验失败或 `zh-CN.json` 缺新 key；任一 token 0 | dev |

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① Issue #3728 正文（在 #3727 `return_address` 基础上，维修师侧可见返程地址 + 顾客手机号，报价页/详情页展示，沿用可见性守卫）与 Owner 2026-12-25 口径调整评论（`return_address`/「返程地址」）；② 已合入依赖 #3727 Rev 3（`origin/develop` merge `2585349d2` / fix `e26089514`）：`backend/models/models.go:693` 的 `ReturnAddress`、`backend/handlers/repair_service.go:596,620,650`（Create 必填 trim/≤500）、`docs/spec/api/api.md` §7.15.1/§7.15.2b/§7.15.3；③ 后端实现真值：`backend/handlers/repair_service.go:791-890`（Get 守卫与 `customer` 解析）、`:2300-2368`（ListTasks 行序列化）、`backend/handlers/repair_visibility.go:497-515`（`allowsServiceOrder`）；④ 前端真值：`frontend-mobile/src/components/TechRepairSections.jsx:280-312`（待报价卡片，`:290` 返程地址）、`frontend-mobile/src/pages/RepairServiceDetail.jsx:256,540-565,1068-1096`（`returnAddress`/基础信息卡/寄回面板）、`frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx:423,487-512`（列表列/详情 Modal `返程地址`）；⑤ 测试与 runner 真值：`backend/handlers/repair_service_test.go:28-140`（`setupRepairServiceFixture`/`svcPost`/`svcData`）、`backend/handlers/repair_service_3727_test.go`（fixture 与 token 风格）、`frontend-mobile/scripts/page-smoke/repair-service-paid-coupon-3677.test.jsx`、`repair-service-3727.test.jsx`、`scripts/verify-3677-pc.mjs`、`scripts/verify-3727.sh`、`scripts/verify-lib.sh`；⑥ 文档真值：`docs/spec/api/api.md:5232-5300`、`docs/spec/ui/ui.md:3740-3800`、`docs/cases/repair-service.md:69-100,263-280`、`docs/topics/i18n-strategy.md`；⑦ 证据框架：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/i18n-inventory-build.mjs`、`scripts/i18n-inventory-verify.mjs`。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认工作树基于 `origin/develop`（含 `2585349d2`/`e26089514`）；`git grep -n "service_address\|上门/发回地址" -- backend/handlers/repair_service.go frontend-mobile/src frontend-pc/src docs/spec` 不应命中产品代码/契约文档；核对 `ListTasks` rows 循环、`TechRepairSections.renderQuoteCard`、`RepairServiceDetail` 基础信息卡与 `MerchantRepairList` 详情 `返程地址` 行；若结构/行内容不符 → 按 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖。
- **依赖核对**：#3727 已 `status:done` 且已合入 `origin/develop`；不重复实现模型字段/迁移/创建入参/详情返回/基础展示。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，来自 `backend/main.go` 注册，本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 详情页/PC 详情读取 `repair.return_address` 与 `customer.phone`（既有守卫 `allowsServiceOrder`；不改响应契约结构） |
| `GET /api/repair-services` | `backend/main.go:709`；`RepairServiceHandler.ListTasks` | 维修师/员工任务列表新增只读 `customer_phone` 行字段（`return_address` 随模型序列化；保持 `list/total` 形状与 `user_name`） |
| `POST /api/repair-services/:id/quote` | `backend/main.go:698`；`RepairServiceHandler.Quote` | 报价页提交（既有；本单不改请求/响应，仅页面展示联系信息） |
| `GET /api/admin/repair-services` | `backend/main.go:494`；`ListMerchantRepairServices` | PC 服务单列表（既有；已含 `customer_phone`；本单不改后端） |
| `POST /api/user/repair-services` | `backend/main.go:833` 附近注册（`api-endpoint-check.sh --extract` 可复现）；`RepairServiceHandler.Create` | 测试夹具创建服务单（既有；必填 `return_address` 来自 #3727） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3728/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check` / `plan-lint`），未运行 `go`、`npm`、`vitest`、`eslint`、`make`、全量 pre-ready、未创建 worktree；selector 被 cap 丢弃模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 不执行微信原生页面栈/触摸（R2 真实 render + R4 fresh weapp 构建与 wxml 原生 HTML 探针兜底）；Chromium headless 不覆盖真实微信/浏览器交互（真实真机/预生产复测归 accept 后人工验收清单，部署侧项不在本单运行）；静态 grep 文档断言只证明口径文本存在/旧词不存在（语义完整性由 R1/R2/R3 行为断言与人工复核共同覆盖）。
- **Fixture → 状态 → 期望值推演**：R1 创建服务单 A（`return_address` 非空、`technician_id=f.techID`、`type=service`）→ DB `ReturnAddress`=快照、`status=pending_quote`；指派维修师详情 200 返回 `repair.return_address` 与 `customer.phone=13900003728`；同商户员工 200 可见 phone；未指派维修师 403 且 body 无 phone；指派维修师 `scope=mine` 列表仅含 A 且 `customer_phone`/`return_address` 正确；未指派维修师 `scope=mine` 不含 A；种子默认地址 `phone=13900003999` 后详情与列表 phone 同步为 `13900003999`。R2 详情员工 token：`isStaffView` 真 → 渲染「顾客联系信息」卡，`返程地址` 取 `return_address`（空则 `customer.address` 再 `未填写`），`顾客手机号` 取 `detail.customer.phone`（空则 `未提供`）；顾客 token `isStaffView` 假 → 不渲染该卡；工作台待报价卡片点击「填写报价」展开 → 既有 `返程地址` 行 + 新 `顾客手机号` 行位于 `RepairServiceQuoteForm` 之前。R3 PC 点击 row-a/row-b「详情」→ Modal 分别显示快照+phone 与 fallback+`未提供`。R4 构建/回归全 0。R5 文档与 i18n inventory 校验通过。
- **损坏输入拒绝规则**：缺失/空/空白的 `customer_phone` 在列表行输出空串 `""`（不省略字段），前端展示 `未提供`；缺失/空 `return_address` 在详情走 `customer.address` fallback 再 `未填写`，工作台展示 `未填写`；`Get` 既有 403/404 守卫保持 fail-closed（未授权响应不含 phone/return_address）；文档缺任一关键字或出现旧字段/旧文案 → R5 token 0 判 FAIL；runner 遇 Node 22/依赖/Chromium 缺失 exit 2 判 FAIL 不得 SKIP。
- **测试夹具契约**：`repair_service_3728_test.go` 复用 `testfixtures.SetupTestDB(t)` + 同包 `setupRepairServiceFixture`，不新增 `gorm.Open`/`sql.Open`/`DDL`/`TRUNCATE`；`bash scripts/check-test-fixtures.sh` 应 `VIOLATIONS=0`（由 `/work` pre-ready 复核）。R2 使用 `cleanup()` + `vi.unstubAllGlobals()` + `vi.restoreAllMocks()`。
- **数据初始化/执行顺序**：确认 #3727 已合入 → 更新 Core Update 文档（api.md → ui.md → repair-service.md）→ 更新 `zh-CN.json` 三个 key 并重建 `docs/ops/i18n-inventory.*` → 后端 `resolveCustomerPhonesByAnyID` + `ListTasks` 回填 `customer_phone` → mobile `TechRepairSections.jsx` / `RepairServiceDetail.jsx` 展示 → PC `MerchantRepairList.jsx` 详情展示 → 新增后端/mobile/PC 测试与 `scripts/verify-3728.sh` → fix commit 后在干净 worktree 运行 `bash scripts/verify-3728.sh all` 生成 R1–R5 产物 → 生成 `docs/evidence/3728/plan.md` / `evidence.json` / `pre-ready-3728.json`（`/work` 经 `pre-ready-check.sh`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 字段/文案口径：一律使用 `return_address` 与「返程地址」，禁止 `service_address` 与「上门/发回地址」；#3727 已完成部分（创建必填/迁移/详情基础卡/工作台地址行/PC 地址行）只复用不重做；Dependencies 为 #3727（已 done/合入） | Architect（依据 Issue「在 #3727 新增的字段基础上」+ Owner 2026-12-25 口径调整） | 已锁定：R1/R2/R3 断言 `return_address`/`返程地址`；R5 断言三份文档无旧词 | 出现旧字段/旧文案或重复实现 #3727 → FAIL；基线变动按 `plan_stale` 升级 |
| D2 手机号可见范围与数据源：沿用现有 `allowsServiceOrder`（顾客本人/本商户员工/组合/指派维修师）与 `applyServiceOrderScope`（`scope=all|mine`），不新增端点、不放宽/不收紧权限；`ListTasks` 仅对已授权列表批量回填 `customer_phone`，值口径与 `Get` 的 `customer.phone` 完全一致（`users.phone`，默认 `user_addresses.phone` 非空时覆盖；users 按 `id`/`iam_sub` 双键匹配；无值输出空串） | Architect（依据 Issue「沿用现有权限/可见范围守卫」+ 既有详情/PC 列表口径） | 已锁定：R1 `TECH_DETAIL_PHONE=1`、`MERCHANT_STAFF_DETAIL_PHONE=1`、`NEGATIVE_UNRELATED_TECH_DENIED=1`、`NEGATIVE_UNRELATED_TECH_NO_PHONE=1`、`LIST_MINE_PHONE=1`、`LIST_MINE_SCOPE_ONLY=1`、`NEGATIVE_UNRELATED_LIST_ABSENT=1` | 无；实现偏离同源口径（仅 `users.phone`）→ R1 `LIST_MINE_PHONE`/`TECH_DETAIL_PHONE` 失败 |
| D3 展示位置与文案：mobile 详情 `isStaffView` 全状态新增「顾客联系信息」卡（`返程地址` 用既有 `returnAddress` 变量 + `顾客手机号` 用 `detail.customer.phone` trim 空→`未提供`），顾客视角不渲染，基础信息卡与 `done_repair` 寄回面板保持不变；工作台待报价卡片展开面板在既有 `返程地址` 行后补 `顾客手机号`（`customer_phone` trim 空→`未提供`）；PC 详情 Modal 在既有 `返程地址` 行后补 `顾客手机号`（trim 空→`未提供`） | Architect（依据 Issue 报价页/详情页同时展示 + 跨端与 PC 范围对齐） | 已锁定：R2 `DETAIL_STAFF_ADDRESS=1`、`DETAIL_STAFF_PHONE=1`、`NEGATIVE_CUSTOMER_STAFF_CARD_HIDDEN=1`、`WORKBENCH_QUOTE_ADDRESS=1`、`WORKBENCH_QUOTE_PHONE=1`、`EMPTY_ADDRESS_FALLBACK=1`、`EMPTY_PHONE_FALLBACK=1`；R3 `PC_DETAIL_ADDRESS=1`、`PC_DETAIL_PHONE=1` | 无 |
| D4 i18n：mobile 新增可见文案经 `t()` 并在 `zh-CN.json` 增 key（`顾客联系信息`、`顾客手机号`、`未提供`；值为源中文）；复用既有 `返程地址`/`未填写`；重建并校验 `docs/ops/i18n-inventory.csv`/`.md`；PC 按 Phase 3 不抽取；不改 `RepairServiceCreate` 既有硬编码行断言 | Architect（依据 `docs/topics/i18n-strategy.md` 与 #3727 i18n 要求） | 已锁定：R5 `I18N_INVENTORY_VERIFY_EXIT=0`、`DOCS_CHECK_EXIT=0` | 阻塞实现；缺 key/inventory 漂移即 FAIL |
| D5 验证范围：R1 Go 定向测试 + `go build ./...` 编译冒烟；R2 mobile 真实 render（员工/顾客/工作台/空值）；R3 PC headless Chromium 详情 Modal；R4 ESLint + 定向 vitest 回归 + fresh H5/weapp/PC 构建 + wxml 探针；R5 文档静态 + i18n inventory 校验；不把全量测试/全量 `npm run smoke` 作为行级命令 | Architect（依据 `verification-matrix.md` 与 #70 验证层级） | 已锁定：R1 11 token、R2 8 token、R3 4 token、R4 9 token、R5 6 token；回归清单固定 | 无 |
| D6 标签/检查模块：`WARN:CHECK_UNKNOWN_TAG status:todo,needMore,size:M,agent:node-opencode-s24-p24-906ae8` 均为流程/元数据标签（登记于此）；selector 返回 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`；`checks_applied` 按此写入；被 cap 丢弃模块按内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；analyze 阶段保持 light 只读 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：4 个产品源文件（后端 1、mobile 2、PC 1）+ 3 个测试/渲染脚本 + 1 个证据 runner + 3 份文档 + i18n 字典/inventory + 证据文件；不改模型/迁移/创建 API/路由/权限谓词/租赁/v3/分段物流费/报价表单字段；PC 列表列不改 | Architect（依据 Issue 最小范围 + #3727 边界） | 已锁定：Out of Scope 逐项列出；Files 仅列受影响文件 | 无 |

## Out of Scope

- 不新增/修改 `repair_requests.return_address` 模型字段、数据库 migration、`defaultMigrationArtifacts`、`POST /api/user/repair-services` 的创建入参与校验、详情/工作台/PC 的 `返程地址` 首次引入（均为 #3727 已完成范围；本单仅消费已落地字段/接口）。
- 不修改任何权限谓词/路由范围逻辑（`allowsServiceOrder`、`applyServiceOrderScope`、`resolveRepairCallerScope`、`ListMerchantRepairServices` 门控）；不新增端点/路由/迁移；不修改 `RepairServiceHandler.Get` 的 `customer` 对象结构（`name/phone/address` 既有字段）；不修改 `POST /api/repair-services/:id/quote` / `POST /api/user/repair-services` / `POST /api/repair-services/:id/adjust` / `dispatch` 等请求响应契约。
- 不修改 `frontend-mobile/src/components/RepairServiceQuoteForm.jsx`（报价表单字段/校验/布局不变；联系信息由工作台父容器与详情页员工卡展示，避免详情页重复）；不修改 `RepairServiceDetail` 的寄回面板既有 `detail.customer` 展示/动作面板/报价条件/路由/样式主题；不修改 `TechRepairSections` 的其他分组/按钮/分页逻辑与既有 `返程地址` 行文案。
- 不修改租赁业务线、旧 v3 维修工单、分段物流费（`repair_logistics_fees` / `POST /api/repair-services/:id/legs` / 时间线文案）、PC 列表列（`顾客` 列已含 `customer_phone`）、PC 转派/权限门控。
- 不改 `docs/spec/features.md`、`docs/spec/permissions.md`、`docs/topics/iam/iam.md`（symlink）、`docs/cases/h5-weapp-differences.md`（无新增可接受差异）、`docs/spec/database/database.md`（#3727 已记录字段）；不清理/修改预生产任何数据；不执行预生产部署、真实微信真机/H5 浏览器人工复测（accept 后人工验收清单另行）。
- 新增 mobile 文案按 i18n 策略走 `t()` + `zh-CN.json` key 并重建 inventory；PC 新增文案（Phase 3 未抽取）保持现有 PC 直接中文写法（不改 `frontend-pc` 错误文案表/全量抽取）。

### Workload

- Size: M
- Basis: 4 个产品源文件（后端 `repair_service.go` 列表回填手机号 helper+行字段；mobile `TechRepairSections.jsx` 手机号行 / `RepairServiceDetail.jsx` 员工联系信息卡；PC `MerchantRepairList.jsx` 详情手机号行）+ 3 个测试/渲染脚本（Go 定向测试、mobile render 测试、PC Chromium 验证）+ 1 个证据 runner（5 行合同：backend、mobile render、PC render、回归构建、文档/i18n）+ 3 份文档 Core Update + `zh-CN.json`/i18n inventory + 5 个证据产物 + plan/evidence/pre-ready 文件；依赖 #3727（已合入），无新增模型/迁移/端点/路由
- Confidence: high

### Files（变更文件清单）

实现：

- `backend/handlers/repair_service.go`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-pc/src/pages/admin/repair/MerchantRepairList.jsx`
- `frontend-mobile/src/i18n/locales/zh-CN.json`

测试与证据 runner：

- `backend/handlers/repair_service_3728_test.go`
- `frontend-mobile/scripts/page-smoke/repair-service-contact-3728.test.jsx`
- `scripts/verify-3728-pc.mjs`
- `scripts/verify-3728.sh`

文档（Core Update）：

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/repair-service.md`
- `docs/ops/i18n-inventory.csv`
- `docs/ops/i18n-inventory.md`

证据产物：

- `docs/evidence/3728/plan.md`
- `docs/evidence/3728/R1-backend-contact.txt`
- `docs/evidence/3728/R2-mobile-contact-render.txt`
- `docs/evidence/3728/R3-pc-detail-contact.txt`
- `docs/evidence/3728/R4-regression-build.txt`
- `docs/evidence/3728/R5-docs-sync.txt`
- `docs/evidence/3728/evidence.json`
- `docs/evidence/3728/pre-ready-3728.json`

## Dependencies

- #3727

*Model: DeepSeek V4.1 Flash 1214*


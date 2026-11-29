## Accepted Plan — #2579 导出 xlsx 字段取值修复（价格/分类/级别接单一数据源，删除无源字段）｜Rev.5

> **Rev.5 说明（承接 2026-11-28T22:02 `tool_gap` 升级；不改任何 Owner 裁决与 R1–R9 语义）**
> 三件事：
> ① **tool_gap 裁定（② 具备测试库的 heavy worker）**：本机（重跑节点）实测 `127.0.0.1:15433` **可达**、`docker`/`psql` 可用 → R1/R2/R5/R6/R7 仍走真实一次性 PG（`docs/ops/test-db-lifecycle.md`，#2341 口径），**不降级 static、不 skip**（见 `### Input Truth & Tool Preflight`）；
> ② **补齐上轮审计（Round 1）要求的断言口径**：R4 增负例 token（`API_EXAMPLE_VALID`/`API_NO_STALE_FIELD_LIST`/`API_REMOVED_FIELDS_BEHAVIOR`/`UI_EXPORT_NO_STALE_FIELDS`，审计 Bug 2/Bug 3 的 presence-only 教训）、R6 增 `FIELDS_UNKNOWN_HANDLED`、R1 增 `HEADER_EMPTY_COUNT=0`；新增 `### 上轮审计闭环映射`；
> ③ **计划卫生修正（非语义）**：fixture 基准价键名更正为 `pricing.daily_rent`（元语义，`services.ParseInstrumentPricing`）；补 `overdue_daily_fee` 值断言（上轮非阻断建议 1）；补登记前端既有断言翻转 S3–S5；`### Evidence Types`/`### Artifact Provenance`/`### Workload` 补 R6–R9 与真实规模；`### Core Update` 补 `docs/spec/permissions.md`。
> ④ **推翻一个错误前提（Round 1 Bug 1 同源）**：库存监控页表格列 = 图片 / 识别码 / 分类 / 所属网点 /（管理级：标准日租金 / 逾期租金 / 全额押金 / 差额押金）/ 操作 —— **没有「级别」「状态」列**，而导出集合含 `level`/`status`，故 Rev.3/4 的「导出列**与表格列一致**」不成立。本版改为可核验的口径（D18）：导出字段 ⊆ **列表可见字段**（`level`/`status` 在乐器列表 `/instruments/list` 可见且列表 API 返回 `level_name`/`stock_status`，非敏感），并**强制在 ui.md 列出「导出列 vs 表格列」的差异清单**；价格三列仍严格按 `instrument:delete` 裁剪（Owner 裁决 1 的实质要求）。

> 需求来源：`[Bug] 乐器导出 xlsx 的价格/分类/库存列恒为空或 0（getFieldValue 未接数据源）`。
> 根因：`backend/service/instrument.go` 的 `getFieldValue()` 只实现 `sn`/`level`/`stock`(硬编码 `"0"`)/`status`/`description`，其余走 `default: return ""`；而 `headerMap` 仍在导出 `brand`/`model`/`monthly_rate`/`stock` 这些**模型已删除或根本不存在**的列。
> 结果：默认导出的 6 列里「品牌/日租金/月租金/押金」空白、「库存数量」恒 0。

### Owner 裁决（2026-11-27）

| # | 决策 | 落地 |
|---|---|---|
| 1 | **导出信息不得超出列表** | 导出字段 = 列表可见字段：无 `instrument:delete`（员工）时**去掉** `daily_rate`/`deposit`/`overdue_daily_fee` 三列 |
| 2 | **未知 `fields` 值明确拒绝** | 后端白名单校验，未知字段 → `400 40002`（不再 200 + 空列） |
| 3 | **文档先行**：先把三份文档统一为「固定全集 7 列 + 角色裁剪」，**再改代码** | 变更点顺序 0. 文档 → 1. 后端 → 2. 前端 → 3. 证据 |

### 上轮审计闭环映射（Round 1 → 本计划）

| 上轮项 | 性质 | 本计划落地 | 机器可判定 token |
|---|---|---|---|
| Bug 1：库存监控导出绕过价格字段可见性 | 阻断 | D9；后端 `canSeeExportPriceFields` + `TrimPriceExportFields`；前端 `buildStockExportParams` 按角色产出（消除页面覆盖 = fields 双源） | R7：`STAFF_FIELDS_EXCLUDE_PRICE=1`、`ADMIN_FIELDS_INCLUDE_PRICE=1`、`FRONTEND_TRIMS_SAME=1`、`FIELDS_SINGLE_SOURCE=1` |
| Bug 2：`ui.md` 同节两套 `fields` 口径 | 阻断 | 变更点 0（ui.md 只留全集 7 列 + 角色裁剪） | R4：`UI_EXPORT_NO_STALE_FIELDS=1`；R8：`DOC_SINGLE_FIELDSET=1` |
| Bug 3：`api.md` 称「不再接收」但实现 200 + 空列 | 阻断 | D10（后端白名单 → `400 40002`）+ api.md 改写为「传入即拒绝」 | R6：`STATUS=400`、`CODE=40002`、`INVALID_FIELDS=brand`、`NO_FILE_BODY=1`、`FIELDS_UNKNOWN_HANDLED=1`；R4：`API_REMOVED_FIELDS_BEHAVIOR=1` |
| 审计要求「R4 重做：ui.md 唯一口径 + api.md 与实现一致」 | 断言强化 | R4 由 presence-only 改为 presence + 负例（D14） | R4：见上四 token + `API_EXPORT_FIELDS=1`、`API_REMOVED_FIELDS=1`、`API_MONEY_UNIT=1`、`UI_EXPORT_FIELDS=1` |
| 审计要求「R1 扩展：`FIELDS_UNKNOWN_HANDLED=1` / `HEADER_EMPTY_COUNT=0`」 | 断言强化 | `FIELDS_UNKNOWN_HANDLED` 落在**同一入口的独立行 R6**（产物 `R6-unknown-fields.txt`，审计原表也允许「400 即可」）；`HEADER_EMPTY_COUNT=0` 落在 R1 | R1：`HEADER_EMPTY_COUNT=0`；R6：`FIELDS_UNKNOWN_HANDLED=1` |
| 非阻断 1：`overdue_daily_fee` 有取值分支但无值断言 | 建议 | R1 增 `MONEY_OVERDUE_A`/`MONEY_OVERDUE_C`（A 显式 20 元、C 无定价 → `-`） | R1：`MONEY_OVERDUE_A=20.00`、`MONEY_OVERDUE_C=-` |
| 非阻断 2：测试常量名 `exportFields2580` 笔误 | 建议 | 变更点 4（b）改名 `exportFields2579` | `grep -c exportFields2580` → 0（R3 附带） |
| 非阻断 3/4：`MoneyFields` 未过 `sanitizeValue`、`FormatCentsYuan` float64 | 建议 | D15：接受现状（金额只承载服务端格式化数字；量级远低于 2^53） | — |
| 非阻断 5：红证复跑依赖基线未跟踪文件 | 建议 | D16 + R2 增 `RED_GREEN_VALUE_TOKENS_MATCH=1`（红绿同名 token 机器比对），并把「同一断言集」范围写实（`overdue_daily_fee` 列由本单引入，红证中不存在该列） | R2：`RED_GREEN_VALUE_TOKENS_MATCH=1` |

### 语义变更：被翻转的既有断言

> instructions 强制清单：改动语义时，必须登记被翻转的既有断言（文件:行 → 旧期望 → 新期望 → 理由）。

| # | 文件:行 | 用例 | 旧期望 | 新期望 | 理由 |
|---|---|---|---|---|---|
| S1 | `backend/handlers/instrument_import_test.go`（`successful export with filters`） | `TestExportInstruments/successful_export_with_filters` | `queryParams = "?category=钢琴&status=available&fields=name,brand,price"` → `200` + `application/octet-stream` | `queryParams = "?category=钢琴&status=available&fields=sn,level,status"` → `200` + `application/octet-stream`（断言体不变） | D10：`name`/`brand`/`price` 均不在白名单（`service.IsExportField` 只认 `headerMap` 的 9 个字段），旧参数会命中「未知字段」→ `400 40002` |
| S2 | `backend/handlers/instrument_import_test.go`（`export with custom fields`） | `TestExportInstruments/export_with_custom_fields` | `queryParams = "?fields=name,brand"` → `200` | `queryParams = "?fields=sn,level"` → `200`（断言体不变） | 同上（D10）；`sn`/`level` 在白名单内且不含价格列，不触发 D9 裁剪 |
| S3 | `frontend-pc/tests/instrumentStockFilters.test.mjs`（`exported.fields` 断言） | `buildStockExportParams` 导出字段 | `assert.equal(exported.fields, 'sn,category_name,status')` | `isManagerLike:true` → 全集 7 列；`isManagerLike:false` → `sn,category_name,level,status`（不含价格列） | Owner 裁决 1 + D9：导出字段 = 表格可见列，金额列仅管理级 |
| S4 | `frontend-pc/tests/instrumentStockFilters.test.mjs`（常量断言） | `STOCK_EXPORT_FIELDS` | `assert.equal(STOCK_EXPORT_FIELDS, 'sn,category_name,status')` | `assert.equal(STOCK_EXPORT_FIELDS, 'sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status')` | 同上；常量改为**全集 7 列**，裁剪由 `trimFieldsForRole` 承担 |
| S5 | `frontend-pc/tests/instrumentStockFilters.test.mjs`（默认参数三例） | `buildStockExportParams()` / `({})` / `(null)` | 三处 `.fields === 'sn,category_name,status'` | 三处 `.fields === 'sn,category_name,level,status'`（**缺省视为非管理级**，安全默认不泄露价格列） | 同上；D9 补充「未传 `canSeePrice` → 裁剪」 |

- S1/S2 为**入参翻转**，sqlmock 的 `ExpectQuery`/行夹具、状态码与 `Content-Type` 断言一律不变；不新增/删除用例。
- S3–S5 为**期望值翻转**，用例条数不变（新增 `trimFieldsForRole` 用例由 R9 `TESTS_PASS>=6` 覆盖）。
- 这三组是本单**全部**被翻转的既有断言；其它既有导出/库存筛选断言（`instrumentStockFilters.test.mjs` 其余 20+ 条）语义未变、必须保持绿。

### 变更点

#### 0. 文档先行（Owner 裁决 3，必须先于代码）

三份文档先统一为**同一套口径**，代码随后按文档实现：

| 文档 | 现状冲突 | 统一为 |
|---|---|---|
| `docs/spec/api/api.md` §5.8.2 导出 | ① 请求示例 `fields=name,brand,price`（含已移除字段，按 D10 实为 400）；② 旧 §5.6.2 重复章节的「可用导出字段」清单仍列 `name`/`brand`/`model`/`monthly_rate`/`stock`（已由 D11 判决同批删除/改写） | ① 两处请求示例均改为**全集 7 列** `fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status`；② 删改旧「可用导出字段」清单为 §5.8.2 的有效值表（9 字段）；③ 写明未知字段 → `400 40002`、金额分→元 2 位、`null` → `-` |
| `docs/spec/ui/ui.md` §2.20.1 | 同一节两套 `fields` 答案（固定全集 7 列 vs `fields=sn,category_name,status`） | 只保留**全集 7 列**一套 + 「按角色裁剪：无 `instrument:delete` → 去掉三个价格列」，旧句枚举改为「字段集合见上」 |
| `docs/spec/permissions.md` §导出 | 仅「导出 / 批量导入 = `instrument:read`」，未说明导出字段边界 | 明确：**导出权限 = `instrument:read`；导出字段 ⊆ 列表可见字段**（价格列需 `instrument:delete`）；未知 `fields` → `400 40002` |

#### 1. 字段集合 = 有数据源的字段（表头与选择器同源）

`backend/service/instrument.go` `headerMap`（9 字段）：

| 字段 | 表头 | 取值 |
|---|---|---|
| `sn` | 识别码 | `instrument.SN` |
| `category_name` | 分类名称 | `instrument.CategoryName` |
| `level` | 级别 | `LevelID` 非空 → `InstrumentLevel.Caption`；否则回落 `Level`；两者皆空 → `-` |
| `daily_rate` | 日租金 | 注入的定价解析器 `resolved_daily_rate`（分）→ 元 2 位 |
| `deposit` | 押金 | 同上 `deposit`（分；`null` → `-`；显式 `0` → `0.00`） |
| `overdue_daily_fee` | 逾期租金 | 同上 `overdue_daily_fee`（分；`null` → `-`） |
| `status` | 状态 | 原始码（D5） |
| `description` | 描述 | 不变 |
| `images` | 图片URL | `instrument.Images` |

- 白名单 = `headerMap` 的键（`IsExportField`）；`brand`/`model`/`monthly_rate`/`stock` 已移除，传入即 `400 40002`（D10），永不产出无名空列。
- 价格列 `priceExportFields` = `daily_rate`/`deposit`/`overdue_daily_fee`；`TrimPriceExportFields` 供 handler 按权限二次裁剪（D9，**不只靠前端**）。

#### 2. 金额走单一数据源（禁止导出侧自行解析 pricing JSONB）

`ExportOptions` 增 `MoneyFields func(*models.Instrument) map[string]string`（由 handler 注入）：

- `backend/handlers/instrument_import.go` 闭包调用**列表同一个** `instrumentListPriceFields(ctx, inst, configCache)`（`backend/handlers/pricing.go`，下游 `resolveDailyRateCents` → `services.CalculatePricing` → `pricingResponseWithInstrument`，与 pricing-v2 / 列表 / 详情同链，#2528/#2537），分 → 元字符串（`service.FormatCentsYuan`，2 位）；`configCache` 单次导出内复用；配置读取失败按列表既有 D7 行为降级默认模板并 `log.Printf`，**不**中断导出。
- `backend/service/instrument.go` `getFieldValue` 接收 `opts`；金额字段只经 `opts.MoneyFields`；`opts.MoneyFields == nil` → 金额列 `-`，不 panic。

#### 3. 前端字段选择器去死字段（含角色裁剪单点）

- `frontend-pc/src/pages/admin/instrument/List.jsx`：`fieldOptions` 去掉「品牌/型号/库存/月租金」，补「识别码/级别/日租金/押金/逾期租金」；默认选中 `sn,category_name,status`（D6）。
- `frontend-pc/src/utils/instrumentStockFilters.js`：`STOCK_EXPORT_FIELDS` 改为**全集 7 列**；新增 `trimFieldsForRole(fields, canSeePrice)`（`canSeePrice` 缺省/false → 去掉三个价格列），`buildStockExportParams({filters, isManagerLike})` 内部据此产出 `params.fields`（**fields 单点产出**）。
- `frontend-pc/src/pages/InstrumentStock.jsx`：删除 `handleExport` 中对 `exportParams.fields` 的**覆盖赋值**（消除双源），其余筛选参数仍由 `buildStockExportParams` 产出；价格列渲染仍按 `isManagerLike`（`hasCusPerm('instrument:delete')`）门控。
  - **导出列 vs 表格列的差异（必须写进 ui.md，D18）**：表格有而导出无 —— 图片、操作（不可导出）、所属网点 `site_name`（不在导出白名单）、差额押金 `deposit_reduced`（不在导出白名单）；导出有而表格无 —— `level`（乐器列表显示「乐器分级」`level_name`）、`status`（乐器列表显示「状态」）。禁止在文档/注释里再写「导出列 = 表格列」。
- `docs/spec/permissions.md`：见变更点 0。

#### 4. 证据（含红绿实证）

- (a) `backend/handlers/instrument_export_fields_2579_test.go`：`testfixtures.SetupTestDB` 造 A/B/C 三台乐器（见 G0 R1 fixture），逐单元格断言金额/级别/分类/状态 + `HEADER_EMPTY_COUNT=0` + 表头不含死字段；`TestExportUnknownFields2579`（R6）、`TestExportRoleFields2579`（R7）同文件。
- (b) 常量改名 `exportFields2580` → `exportFields2579`（上轮非阻断建议 2）。
- (c) `scripts/verify-2579.sh`：`r1`–`r9`，产物落 `docs/evidence/2579/`，首行 provenance；`r1 --expect-red` 采红证；重命令经 `heavy-run.sh`（D8）。
- **红**：`R2-red.txt` 为 fix 前采集（保留既有红证，provenance 记录 fix 前 commit + `dirty=false`）；**绿**：`r1` 通过；`r2` 机器比对红绿**同名值 token**（`MONEY_DAILY_A/B`、`MONEY_DEPOSIT_B`、`MONEY_DAILY_C`、`LEVEL_CAPTION_A`、`CATEGORY_NAME_A`、`STATUS_A`）一致（D16）。

### Files（变更文件清单）

- `backend/service/instrument.go`
- `backend/handlers/instrument_import.go`
- `backend/handlers/instrument_export_fields_2579_test.go`
- `backend/handlers/instrument_import_test.go`（既有 sqlmock 用例：`TestExportInstruments` 两处 `queryParams` 按 D10 翻转，见「语义变更」S1/S2）
- `frontend-pc/src/pages/admin/instrument/List.jsx`
- `frontend-pc/src/pages/InstrumentStock.jsx`
- `frontend-pc/src/utils/instrumentStockFilters.js`
- `frontend-pc/tests/instrumentStockFilters.test.mjs`（既有断言翻转 S3–S5 + 新增 `trimFieldsForRole` 用例）
- `docs/spec/permissions.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-2579.sh`
- `docs/evidence/2579/plan.md`
- `docs/evidence/2579/R1-field-values.txt`
- `docs/evidence/2579/R2-red.txt`
- `docs/evidence/2579/R2-red-green.txt`
- `docs/evidence/2579/R3-fields-static.txt`
- `docs/evidence/2579/R4-docs.txt`
- `docs/evidence/2579/R5-build.txt`
- `docs/evidence/2579/R6-unknown-fields.txt`
- `docs/evidence/2579/R7-role-fields.txt`
- `docs/evidence/2579/R8-docs-first.txt`
- `docs/evidence/2579/R9-frontend-unit.txt`
- `docs/evidence/2579/evidence.json`
- `docs/evidence/2579/pre-ready-2579.json`

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §5.8.2 有效字段表已登记，但请求示例仍 `fields=name,brand,price`；旧 §5.6.2 章节「可用导出字段」仍列 `name`/`brand`/`model`/`monthly_rate`/`stock` | 两处示例改为全集 7 列；旧清单改写/删除（指向 §5.8.2）；明确未知字段 `400 40002`、金额分→元 2 位、`null` → `-`、已移除字段 `brand`/`model`/`monthly_rate`/`stock` | 导出字段契约变更；文档与实现漂移即 Bug（上轮 Bug 3） |
| `docs/spec/ui/ui.md` | §2.20.1 同节两套 `fields` 口径（1597 / 1602）；且旧句称导出列「与表格列一致」（不成立） | 只留全集 7 列一套 + 角色裁剪（无 `instrument:delete` → 去三个价格列）；**补「导出列 vs 表格列」差异清单**（D18：`site_name`/`deposit_reduced`/图片/操作不导出；`level`/`status` 表格不显示但导出保留，理由=乐器列表可见）；金额元两位、缺失 `-` | 用户可见导出内容变更；同节必须唯一口径（上轮 Bug 2）；错误前提会复现 Bug 1 |
| `docs/spec/permissions.md` | §导出仅写「导出 / 批量导入 = `instrument:read`」 | 补：导出字段 ⊆ 列表可见字段（价格列需 `instrument:delete`，后端裁剪 + 前端选择器隐藏）；未知 `fields` → `400 40002` | 权限矩阵是导出可见性的权威文档；与 D9/D10 对齐 |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| 价格/分类/级别取值接单一数据源（分→元；null → `-`；含 `overdue_daily_fee` 值） | `backend/handlers/instrument_export_fields_2579_test.go` + `backend/service/instrument.go` | `GET /api/instruments/export?fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status` | fixture：A（`pricing={"daily_rent":100,"overdue_daily_fee":20}`、`deposit` NULL、`level_id`→专业）/ B（`pricing.daily_rent=200` + `pricing_overrides.daily_rent=150`、`deposit=0`）/ C（无 `pricing`） | backend（一次性 PG `127.0.0.1:15433`） | `GO_TEST_EXIT=0`、`MONEY_DAILY_A=100.00`、`MONEY_DAILY_B=150.00`、`MONEY_DEPOSIT_B=0.00`、`MONEY_DAILY_C=-`、`MONEY_OVERDUE_A=20.00`、`MONEY_OVERDUE_C=-`、`LEVEL_CAPTION_A=专业`、`CATEGORY_NAME_A=大提琴`、`STATUS_A=available`、`HEADER_EMPTY_COUNT=0` | R1 |
| 红绿实证（缺陷存在 → 修复生效；红绿同名值 token 一致） | `backend/service/instrument.go` | `bash scripts/verify-2579.sh r2` | 同一值断言集，fix 前红证 + fix 后绿证 | backend | `RED_CAPTURED=1`、`RED_TEST_EXIT=1`、`RED_BLANK_CELLS>=1`、`RED_GREEN_VALUE_TOKENS_MATCH=1`、`GREEN_OK=1` | R2 |
| 死字段移除 + 单一链复用 + 常量改名（结构断言） | `backend/service/instrument.go` + `frontend-pc/src/pages/admin/instrument/List.jsx` + `frontend-pc/src/pages/InstrumentStock.jsx` + `backend/handlers/instrument_export_fields_2579_test.go` | grep / 结构断言 | 修后源码（evidence_type: static） | 双端 | `DEAD_FIELDS_IN_HEADER=0`、`DEAD_FIELDS_IN_PC_OPTIONS=0`、`SINGLE_CHAIN_REUSE=1`、`DECLARED_FIELDS=9` | R3 |
| 文档同步（fields 集合 / 金额口径 / 已移除字段行为 / 示例与旧清单无死字段 / 导出列与表格列差异） | `docs/spec/api/api.md` + `docs/spec/ui/ui.md` | grep 结构断言（presence + 负例） | 修后文档（evidence_type: static） | 文档 | `API_EXPORT_FIELDS=1`、`API_REMOVED_FIELDS=1`、`API_MONEY_UNIT=1`、`API_EXAMPLE_VALID=1`、`API_NO_STALE_FIELD_LIST=1`、`API_REMOVED_FIELDS_BEHAVIOR=1`、`UI_EXPORT_FIELDS=1`、`UI_EXPORT_NO_STALE_FIELDS=1` | R4 |
| 构建 / lint / 回归 | `frontend-pc` + `backend` | `eslint` + `vite build` + `go build` + 定向 `go test` | 修后工作树 | 双端 | `ESLINT_OK=1`、`PC_BUILD_OK=1`、`GO_BUILD_OK=1`、`GO_EXPORT_TEST_OK=1`、`LEGACY_EXPORT_TEST_OK=1`（`TestExportInstruments` 按 S1/S2 翻转后仍 PASS） | R5 |
| 未知 fields 拒绝（裁决 2） | `backend/handlers/instrument_import.go` + `backend/handlers/instrument_export_fields_2579_test.go` | `GET /api/instruments/export?fields=brand` | 非法字段（已移除字段） | backend | `STATUS=400`、`CODE=40002`、`INVALID_FIELDS=brand`、`NO_FILE_BODY=1`、`FIELDS_UNKNOWN_HANDLED=1` | R6 |
| 导出字段 ⊆ 列表可见（裁决 1；金额列仅管理级，后端 + 前端同口径） | `backend/handlers/instrument_import.go` + `frontend-pc/src/utils/instrumentStockFilters.js` + `frontend-pc/src/pages/InstrumentStock.jsx` | 员工 / 管理员各一次导出（handler 直调） | 员工无 `instrument:delete` | backend + PC | `STAFF_FIELDS_EXCLUDE_PRICE=1`、`ADMIN_FIELDS_INCLUDE_PRICE=1`、`FRONTEND_TRIMS_SAME=1`、`FIELDS_SINGLE_SOURCE=1` | R7 |
| 文档先行统一（裁决 3） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md` | `git log --numstat` + grep 结构断言 | 修后树（文档提交 ≤ 首个代码提交） | 文档 | `DOC_SINGLE_FIELDSET=1`、`DOC_ROLE_TRIM=1`、`DOC_UNKNOWN_400=1`、`DOC_BEFORE_CODE=1` | R8 |
| 前端字段常量与角色裁剪单测（裁决 1） | `frontend-pc/src/utils/instrumentStockFilters.js` + `frontend-pc/tests/instrumentStockFilters.test.mjs` | `node --test tests/instrumentStockFilters.test.mjs` | 三类：全集 7 列 / 员工裁剪 / 管理员不裁剪 | PC | `STOCK_EXPORT_FIELDS_COUNT=7`、`STAFF_FIELDS_COUNT=4`、`ADMIN_FIELDS_COUNT=7`、`TESTS_PASS>=6` | R9 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | integration | Go 定向测试 + 一次性 PG，逐单元格解析 xlsx |
| R2 | integration | 同一值断言集的红/绿两次运行（红证 fix 前采集；红绿同名 token 机器比对） |
| R3 | static | 源码结构断言；按 D7 **Owner 豁免** |
| R4 | static | 文档 presence + 负例断言；按 D7 **Owner 豁免**（PC 无 DOM 运行器，文档为静态产物） |
| R5 | build | eslint / vite build / go build / 定向 go test（含既有导出单测） |
| R6 | integration | handler 直调 + 一次性 PG，断言 400 响应体（无文件流） |
| R7 | integration | handler 直调 + 一次性 PG（后端裁剪）；PC 侧 `FRONTEND_TRIMS_SAME` 为结构断言，按 D7 **Owner 豁免** |
| R8 | static | `git log --numstat` + 文档 grep 结构断言；按 D7 **Owner 豁免** |
| R9 | unit | `node --test`（纯函数：常量 + `trimFieldsForRole` + 默认参数） |

### Input Truth & Tool Preflight

- **Source of truth（金额口径唯一链）**：`instrumentListPriceFields`（`backend/handlers/pricing.go`）→ `resolveDailyRateCents` → `services.CalculatePricing` → `pricingResponseWithInstrument`（`instruments.deposit` 非 nil 即权威）。列表 `/api/instruments` 与 pricing-v2 均走该链（#2528 D6 / #2537 D4）。
- **模型事实**：`models.Instrument` 无 `Brand`/`Model`/库存数量字段；`Pricing`/`PricingOverrides` 为 JSONB，**禁止**导出侧自行解析（D1）。`instruments.pricing` 的金额键是**元语义**：基准价键为 `daily_rent`（`services.ParseInstrumentPricing`），逾期键为 `overdue_daily_fee`；`pricing.daily_rate` 不是该链的键（Rev.1–4 计划此处笔误，本版更正）。
- **测试库前提（tool_gap 裁定）**：handler 测试库为一次性 PostgreSQL `127.0.0.1:15433`（库 `tuneloop_test_*`，`POSTGRES_USER=tuneloop_user`，模板库 `tuneloop_test_template`），口径见 `docs/ops/test-db-lifecycle.md`（#2341）。**不可用 → 换具备该库的 heavy worker 重跑同一命令**；禁止把 R1/R2/R5/R6/R7 降级为 static，禁止 `t.Skip` 假绿（`SetupTestDB` 失败必须 `t.Fatal`）。
- **实施前差异核对**：
  - `grep -n "case \"" backend/service/instrument.go` → `getFieldValue` 覆盖 9 字段；
  - `grep -n "\"brand\"\|monthly_rate\|\"stock\"" backend/service/instrument.go frontend-pc/src/pages/admin/instrument/List.jsx` → 0 命中；
  - `grep -n "instrumentListPriceFields" backend/handlers/instrument_import.go` → 1 处（闭包注入）；
  - `grep -n "exportParams.fields" frontend-pc/src/pages/InstrumentStock.jsx` → 0 命中（无覆盖赋值）；
  - `grep -n "exportFields2580" backend/handlers/instrument_export_fields_2579_test.go` → 0 命中。
- **损坏输入拒绝**：`pricing`/`pricing_overrides` 非法 JSON → 定价链回落 0 → 金额列 `-`（不 panic、不整表失败）；`level_id` 指向不存在 level → 回落 `Level` 或 `-`；`opts.MoneyFields == nil` → 金额列 `-`。
- **工具盲区**：xlsx 单元格断言只覆盖 `fields` 显式列出的字段；PC 无渲染测试运行器 → 真实下载/打开文件由部署侧复核（D7）。R4 的负例断言只覆盖文档正文（`.md`），不覆盖图片/前端文案。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 金额口径唯一来源 = `instrumentListPriceFields`（handler 闭包注入 `MoneyFields`）；导出侧**禁止**解析 `pricing`/`pricing_overrides` JSONB | 本计划锁定 |
| D2 | 金额展示 = 分 → 元，2 位小数；链路不可解析 → `-`；链路可解析的 0 → `0.00`（与 pricing-v2 一致） | 本计划锁定 |
| D3 | 无数据源字段（`brand`/`model`/`monthly_rate`/`stock`）从 `headerMap` 与页面字段选择器移除 | 本计划锁定 |
| D4 | `level` = `InstrumentLevel.Caption`（`LevelID` 非空）→ 回落 `Level` → `-` | 本计划锁定 |
| D5 | `status` 列维持原始码（中文词表归前端 owner，#2577 D4） | 本计划锁定 |
| D6 | 乐器列表默认导出字段 = `sn,category_name,status` | 本计划锁定 |
| D7 | PC / 文档证据 = 结构断言 + 构建；真实渲染/下载归部署侧。**Owner 豁免**（沿用 #2577 D9 / #2528 / #2526 D6）；本计划 `evidence_type: static` 的 R3/R4/R7(PC 部分)/R8 均按本行豁免 | 本计划锁定 |
| D8 | 重命令（vite build / go test / eslint / node --test）一律经 `heavy-run.sh` 取锁执行 | 本计划锁定 |
| D9 | **导出字段 ⊆ 列表可见字段**（Owner 裁决 1）：无 `instrument:delete` → 去掉 `daily_rate`/`deposit`/`overdue_daily_fee`；后端裁剪 + 前端选择器裁剪同口径；`canSeePrice` **缺省/未传 = 无权限（裁剪）**，fields 由 `buildStockExportParams` 单点产出，页面不得覆盖 | Owner 2026-11-27 + 本计划 |
| D10 | **未知 `fields` → `400 40002`**（Owner 裁决 2）：白名单 = `headerMap` 9 字段；未知名逐条列出（`data.invalid_fields`），禁止 200 空列 | Owner 2026-11-27 |
| D11 | **文档先行**（Owner 裁决 3）：三份文档先统一，再改代码；R8 校验文档提交 ≤ 首个代码提交 | Owner 2026-11-27 |
| D12 | 既有 sqlmock 用例 `TestExportInstruments` 只翻转两处 `fields` 入参（S1/S2），断言体不变；不新增负例子用例（未知字段拒绝由 R6 覆盖同一入口） | 本计划锁定 |
| D13 | 文档重复章节收口：`api.md` 旧 §5.6.2 的导出示例与「可用导出字段」清单必须与 §5.8.2 一致（同节唯一口径）；**导入**契约（§5.6.1 模板字段、`import` 服务）不在本单 | 本计划锁定 |
| D14 | R4 采用 **presence + 负例** 断言（Round 1 教训：presence-only grep 无法发现同节矛盾与「文档宣称 vs 实现」漂移） | 本计划锁定 |
| D15 | 接受三项低风险：`MoneyFields` 返回值不过 `sanitizeValue`（仅承载服务端格式化数字）、`FormatCentsYuan` 用 float64（金额量级远低于 2^53）、导出 handler 未做 `|` 之类字符转义强化 —— 不在本单扩面 | 本计划锁定 |
| D16 | 红绿一致性范围 = **修前已存在的列**（`MONEY_DAILY_A/B`、`MONEY_DEPOSIT_B`、`MONEY_DAILY_C`、`LEVEL_CAPTION_A`、`CATEGORY_NAME_A`、`STATUS_A`）；`overdue_daily_fee` 列由本单引入（红证 `HEADER_JOINED` 中无该列），故 `MONEY_OVERDUE_A/C` 仅绿证断言 —— 由 `RED_GREEN_VALUE_TOKENS_MATCH=1` 机器校验上述同名 token 一致 | 本计划锁定 |
| D17 | 前端既有断言翻转清单 = S3/S4/S5（`instrumentStockFilters.test.mjs`）；其余既有断言必须保持绿 | 本计划锁定 |
| D18 | **导出字段 ⊆ 列表可见字段，不等于「逐列等于表格列」**（推翻 Rev.3/4 的错误前提）：库存监控页表格列 = 图片/识别码/分类/所属网点/（管理级：标准日租金/逾期租金/全额押金/差额押金）/操作；导出固定 7 列 = `sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status`。不导出：图片、操作、`site_name`、`deposit_reduced`（后两者不在 `headerMap` 白名单）；保留 `level`/`status`：乐器列表（`/instruments/list`）可见且列表 API 返回（`level_name`/`stock_status`），非敏感。价格三列仍严格按 `instrument:delete` 裁剪（Owner 裁决 1 实质要求） | 本计划锁定 |

### Out of Scope

- 导出过滤/可见性对齐（`sn`/`category_id`/`exclude_status`/网点范围）→ #2578（本单复用其交付）。
- 导出状态列的中文词表（前端 owner，见 #2577 D4）。
- 导出格式从 xlsx 改为 CSV。
- 乐器列表/库存监控导出**新增字段选择器**：库存监控页仍为固定字段集（全集 7 列，仅按角色裁剪）。
- **导入**契约（`api.md` §5.6.1 模板字段中的 `brand`/`model`/`monthly_rate`/`stock`、`POST /api/instruments/import`）→ 不在本单（D13）。
- 移动端（H5 / 小程序）任何改动。
- `pricing` JSONB 存储结构整治、月租金产品语义定义（当前定价链无月租金概念，需产品决策）。

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | A：`pricing={"daily_rent":100,"overdue_daily_fee":20}`、`deposit=NULL`、`level_id→专业`、`category_name=大提琴`、`stock_status=available`；B：`pricing={"daily_rent":200}` + `pricing_overrides={"daily_rent":150}`、`deposit=0`（显式零）；C：无 `pricing` | `GET /api/instruments/export?fields=sn,category_name,level,daily_rate,deposit,overdue_daily_fee,status`（`TestExportFieldValues2579`） | `docs/evidence/2579/R1-field-values.txt` | `GO_TEST_EXIT=0`、`MONEY_DAILY_A=100.00`、`MONEY_DAILY_B=150.00`、`MONEY_DEPOSIT_B=0.00`、`MONEY_DAILY_C=-`、`MONEY_OVERDUE_A=20.00`、`MONEY_OVERDUE_C=-`、`LEVEL_CAPTION_A=专业`、`CATEGORY_NAME_A=大提琴`、`STATUS_A=available`、`HEADER_EMPTY_COUNT=0` | 金额列为空/以 `0.00` 冒充缺失（C 应为 `-`）、级别取到 deprecated 字符串而非 caption、表头出现空列名 → FAIL |
| R2 | 与 R1 同一值断言集（D16 范围） | `bash scripts/verify-2579.sh r2`（红证 `R2-red.txt` 为 fix 前采集） | `docs/evidence/2579/R2-red-green.txt` | `RED_CAPTURED=1`、`RED_TEST_EXIT=1`、`RED_BLANK_CELLS>=1`、`RED_GREEN_VALUE_TOKENS_MATCH=1`、`GREEN_OK=1` | 未采集红证（只有绿证）、或修前已存在列的红/绿 token 不一致 → FAIL |
| R3 | 修后源码（service + 测试 + 两个 PC 页面 + util） | `bash scripts/verify-2579.sh r3` | `docs/evidence/2579/R3-fields-static.txt` | `DEAD_FIELDS_IN_HEADER=0`、`DEAD_FIELDS_IN_PC_OPTIONS=0`、`SINGLE_CHAIN_REUSE=1`、`DECLARED_FIELDS=9` | 死字段残留（仍导出空列）、导出侧自解析 pricing JSONB、常量仍名 `exportFields2580` → FAIL |
| R4 | 修后 `docs/spec/api/api.md` + `docs/spec/ui/ui.md` | `bash scripts/verify-2579.sh r4` | `docs/evidence/2579/R4-docs.txt` | `API_EXPORT_FIELDS=1`、`API_REMOVED_FIELDS=1`、`API_MONEY_UNIT=1`、`API_EXAMPLE_VALID=1`、`API_NO_STALE_FIELD_LIST=1`、`API_REMOVED_FIELDS_BEHAVIOR=1`、`UI_EXPORT_FIELDS=1`（含全集 7 列 + 角色裁剪 + 导出列与表格列差异清单，D18）、`UI_EXPORT_NO_STALE_FIELDS=1` | 文档仍含 `fields=name,brand,price`、仍列 `name`/`brand`/`model`/`monthly_rate`/`stock` 为可用导出字段、ui.md 同节两套口径、或仍称「导出列 = 表格列」而未列差异清单 → 任一即 FAIL |
| R5 | 修后工作树 | `bash scripts/verify-2579.sh r5` | `docs/evidence/2579/R5-build.txt` | `ESLINT_OK=1`、`PC_BUILD_OK=1`、`GO_BUILD_OK=1`、`GO_EXPORT_TEST_OK=1`、`LEGACY_EXPORT_TEST_OK=1` | 任一 lint/build/test 失败，或 `TestExportInstruments` 因未翻转 `fields` 而 400 → FAIL |
| R6 | `GET /api/instruments/export?fields=brand`（`brand` 已移除） | `bash scripts/verify-2579.sh r6` | `docs/evidence/2579/R6-unknown-fields.txt` | `STATUS=400`、`CODE=40002`、`INVALID_FIELDS=brand`、`NO_FILE_BODY=1`、`FIELDS_UNKNOWN_HANDLED=1` | 200 + 空列（或 200 空文件）、`invalid_fields` 未列出未知名 → FAIL |
| R7 | 同一租户两台乐器；员工（无 `instrument:delete`）与管理员各导出一次 | `bash scripts/verify-2579.sh r7` | `docs/evidence/2579/R7-role-fields.txt` | `STAFF_FIELDS_EXCLUDE_PRICE=1`、`ADMIN_FIELDS_INCLUDE_PRICE=1`、`FRONTEND_TRIMS_SAME=1`、`FIELDS_SINGLE_SOURCE=1` | 员工导出含任一价格列（在表头或数据）、页面仍覆盖 `exportParams.fields`、前后端裁剪结果不同 → FAIL |
| R8 | 三份文档 + 提交顺序 | `bash scripts/verify-2579.sh r8` | `docs/evidence/2579/R8-docs-first.txt` | `DOC_SINGLE_FIELDSET=1`、`DOC_ROLE_TRIM=1`、`DOC_UNKNOWN_400=1`、`DOC_BEFORE_CODE=1` | 文档两套口径、permissions.md 未写导出字段边界、代码提交早于文档提交 → FAIL |
| R9 | `buildStockExportParams` 全集 / 员工 / 管理员三组 + 缺省参数 | `bash scripts/verify-2579.sh r9` | `docs/evidence/2579/R9-frontend-unit.txt` | `STOCK_EXPORT_FIELDS_COUNT=7`、`STAFF_FIELDS_COUNT=4`、`ADMIN_FIELDS_COUNT=7`、`TESTS_PASS>=6` | 常量仍 3 列、缺省参数返回含价格列、未按角色裁剪 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2579.sh r1` | `docs/evidence/2579/R1-field-values.txt` | exit 0；含 `GO_TEST_EXIT=0`、`MONEY_DAILY_A=100.00`、`MONEY_DAILY_B=150.00`、`MONEY_DEPOSIT_B=0.00`、`MONEY_DAILY_C=-`、`MONEY_OVERDUE_A=20.00`、`MONEY_OVERDUE_C=-`、`LEVEL_CAPTION_A=专业`、`CATEGORY_NAME_A=大提琴`、`STATUS_A=available`、`HEADER_EMPTY_COUNT=0` | PASS | 金额空白/以 0 冒充缺失、逾期租金无断言、表头出现空列名 → FAIL | dev |
| R2 | `bash scripts/verify-2579.sh r2` | `docs/evidence/2579/R2-red-green.txt` | exit 0；含 `RED_CAPTURED=1`、`RED_TEST_EXIT=1`、`RED_BLANK_CELLS>=1`、`RED_GREEN_VALUE_TOKENS_MATCH=1`、`GREEN_OK=1` | PASS | 无红证、或修前已存在列的红/绿 token 不一致 → FAIL | dev |
| R3 | `bash scripts/verify-2579.sh r3` | `docs/evidence/2579/R3-fields-static.txt` | exit 0；含 `DEAD_FIELDS_IN_HEADER=0`、`DEAD_FIELDS_IN_PC_OPTIONS=0`、`SINGLE_CHAIN_REUSE=1`、`DECLARED_FIELDS=9` | PASS | 死字段残留、导出侧自解析定价、常量名笔误残留 → FAIL | dev |
| R4 | `bash scripts/verify-2579.sh r4` | `docs/evidence/2579/R4-docs.txt` | exit 0；含 `API_EXPORT_FIELDS=1`、`API_REMOVED_FIELDS=1`、`API_MONEY_UNIT=1`、`API_EXAMPLE_VALID=1`、`API_NO_STALE_FIELD_LIST=1`、`API_REMOVED_FIELDS_BEHAVIOR=1`、`UI_EXPORT_FIELDS=1`、`UI_EXPORT_NO_STALE_FIELDS=1` | PASS | 文档仍有已移除字段示例/清单、ui.md 两套口径 → FAIL | dev |
| R5 | `bash scripts/verify-2579.sh r5` | `docs/evidence/2579/R5-build.txt` | exit 0；含 `ESLINT_OK=1`、`PC_BUILD_OK=1`、`GO_BUILD_OK=1`、`GO_EXPORT_TEST_OK=1`、`LEGACY_EXPORT_TEST_OK=1` | PASS | 任一 lint/build/test 失败 → FAIL | dev |
| R6 | `bash scripts/verify-2579.sh r6` | `docs/evidence/2579/R6-unknown-fields.txt` | exit 0；含 `STATUS=400`、`CODE=40002`、`INVALID_FIELDS=brand`、`NO_FILE_BODY=1`、`FIELDS_UNKNOWN_HANDLED=1` | PASS | 200 + 空列 → FAIL | dev |
| R7 | `bash scripts/verify-2579.sh r7` | `docs/evidence/2579/R7-role-fields.txt` | exit 0；含 `STAFF_FIELDS_EXCLUDE_PRICE=1`、`ADMIN_FIELDS_INCLUDE_PRICE=1`、`FRONTEND_TRIMS_SAME=1`、`FIELDS_SINGLE_SOURCE=1` | PASS | 员工含价格列、fields 双源 → FAIL | dev |
| R8 | `bash scripts/verify-2579.sh r8` | `docs/evidence/2579/R8-docs-first.txt` | exit 0；含 `DOC_SINGLE_FIELDSET=1`、`DOC_ROLE_TRIM=1`、`DOC_UNKNOWN_400=1`、`DOC_BEFORE_CODE=1` | PASS | 文档两套口径、代码先于文档 → FAIL | dev |
| R9 | `bash scripts/verify-2579.sh r9` | `docs/evidence/2579/R9-frontend-unit.txt` | exit 0；含 `STOCK_EXPORT_FIELDS_COUNT=7`、`STAFF_FIELDS_COUNT=4`、`ADMIN_FIELDS_COUNT=7`、`TESTS_PASS>=6` | PASS | 常量仍 3 列、缺省参数含价格列 → FAIL | dev |

### Artifact Provenance

- 生成器 `scripts/verify-2579.sh`（`r1`–`r9`）。每个文本 artifact 首行 `# build=1.0.<短码> # commit=<40 位 sha> # dirty=false`，另起一行 `GENERATED_AT_HEAD=<40 位 sha>`。
- 时序：`R1/R3/R4/R5/R6/R7/R8/R9` 必须在**最终 fix commit 之后**生成；`R2-red.txt` 为 **fix 前**采集（记录 fix 前 commit 与 `dirty=false`）；`R2-red-green.txt` 在 fix 后生成并引用红证（含 `RED_GREEN_VALUE_TOKENS_MATCH`）。
- 逐条清单（全部位于 `docs/evidence/2579/`）：
  - `docs/evidence/2579/R1-field-values.txt`
  - `docs/evidence/2579/R2-red-green.txt`
  - `docs/evidence/2579/R2-red.txt`
  - `docs/evidence/2579/R3-fields-static.txt`
  - `docs/evidence/2579/R4-docs.txt`
  - `docs/evidence/2579/R5-build.txt`
  - `docs/evidence/2579/R6-unknown-fields.txt`
  - `docs/evidence/2579/R7-role-fields.txt`
  - `docs/evidence/2579/R8-docs-first.txt`
  - `docs/evidence/2579/R9-frontend-unit.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2579 --summary-file tmp/pre-ready-2579-summary.md --changed-files tmp/pre-ready-2579-changed.txt --evidence-file docs/evidence/2579/evidence.json --report docs/evidence/2579/pre-ready-2579.json`；`evidence.json` 的 `build` 字段须匹配 evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$；9 行 `pass=true`，`plan_sha256` 与本评论一致。

### Bug Reflection Matrix

| 症状 | 触发 | 根因 | 测试盲区 | 同类路径 | 修复层 | 红绿 | 预防 |
|---|---|---|---|---|---|---|---|
| 导出「日租金/月租金/押金」列空白 | 任意导出 | `getFieldValue` 未实现，`default` 返回 `""` | 既有 `TestExportInstruments` 只断言状态码，不看单元格 | 详情/列表同字段（均已接链） | 后端 service + handler 注入 | R2 | 单元格级断言进 R1 |
| 导出「品牌/型号」列空白 | 任意导出 | 模型字段已删除，表头未清理 | 表头集合无断言 | 移动端/PC 展示已去品牌 | 后端 `headerMap` + PC 字段选择器 | R3 | `DEAD_FIELDS=0` 结构断言 |
| 导出「库存数量」恒 0 | 任意导出 | 无库存概念，硬编码 `"0"` | 无值断言 | 无 | 后端 `headerMap` 移除 | R3 | 同上 |
| 导出「分类名称」空白 | 任意导出 | `category_name` 未在 switch 中 | 无值断言 | 列表用 `category_name` | 后端 `getFieldValue` | R1 | R1 断言分类名 |
| 导出「级别」显示 deprecated 码 | 有 `LevelID` 的乐器 | 只读 `instrument.Level` | 无断言 | 列表用 `level_name` | 后端 `getFieldValue` | R1 | `LEVEL_CAPTION` 断言 |
| 导出金额与列表/详情不一致 | 有 `pricing_overrides` 的乐器 | 若导出侧自行解析 JSONB 会漂移 | 无跨源一致性断言 | 列表/pricing-v2（同链） | 注入 `instrumentListPriceFields` | R1 | `SINGLE_CHAIN_REUSE=1` |
| 未知 `fields` 返回 200 + 无名空列 | 传已移除字段 | handler 无白名单，`headerMap[field]` 取零值 | 文档写「不再接收」，实现无校验 | 无 | handler 白名单 + R6 | R6 | `FIELDS_UNKNOWN_HANDLED=1` |
| 非管理级可导出价格列 | 员工点「导出 Excel」 | 表格列有 `isManagerLike` 门控，导出 `fields` 无门控（双源） | 无角色分支断言 | 无 | util 单点 + 后端二次裁剪 | R7/R9 | `FRONTEND_TRIMS_SAME` / `FIELDS_SINGLE_SOURCE` |
| 缺失定价被渲染为 `0`/空白混淆 | 无 `pricing` 的乐器 | 语义未区分「无值」与「0 元」 | 无负例 | 列表 `-`（#2528 D3） | 后端格式化 `-` | R1 负例 | `MONEY_DAILY_C=-` / `MONEY_OVERDUE_C=-` |

### Dependencies

- #2578

前置为 `status:done` 且已合入 `develop`；本单复用其 `headerMap sn` / `applyInstrumentListScope` / `buildStockExportParams` 既有实现，不复制。

### Workload

- Size: M
- Basis: 后端 2 文件（字段取值 + 白名单/角色裁剪/金额注入）+ 2 个测试文件（1 新增集成测试、1 既有 sqlmock 翻转 2 处入参）+ PC 2 页面 + 1 util + 1 单测（翻转 5 处断言）+ 3 份文档（api/ui/permissions）+ 1 个 9 模式证据 harness + 10 个 artifact；无 migration、无外部服务依赖
- Confidence: medium（R1–R9 断言均已有实现或纯函数可测；风险集中在测试库可用性与前端角色分支的单点化）

*Model: deepseek/deepseek-flash*


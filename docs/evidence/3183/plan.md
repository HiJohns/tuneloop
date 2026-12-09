## Accepted Plan (Rev 1)

Issue: #3183 — [Task] Harden pricing write paths: legacy overrides, merge semantics, failure visibility
Checks-Index: v1
Tags: bug, code:go, code:js, api-contract, doc

> **Analyze 上下文**：本轮 selector 为
> `bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,code:js,api-contract" --files "backend/handlers/pricing.go,backend/handlers/inventory.go,frontend-pc/src/pages/admin/inventory/RentSetting.jsx,docs/spec/api/api.md" --list`
> → 返回 `light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`contract-check`。
> `WARN:CHECK_UNKNOWN_TAG` 未出现（本轮未使用未知标签）。
> `WARN:CHECK_CAP dropped=…` 中与本单相关但不选中的模块按「内联最小步骤」执行并显式记录：
> `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：新增失败分支全部 `failed[]` 上报或 `return`，禁止 `log.Printf` 后继续写入）、
> `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：`docs/spec/api/api.md` 与 `docs/spec/ui/ui.md` 均属核心文档 → 见 `## Core Update`）、
> `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：本单前端只改「保存结果反馈」，不新增控件/不新增页面/不改布局，weapp 不可达 → 见 R5 与 `## Decision Lock` D7）、
> `SKIP:CHECK_NOT_SELECTED presentation-contract`（不新增 section/label/locale/export）。
> 本单在 light 节点（analyze）只做只读核对，未执行 `go build/test`、`npm build/test`、全量 pre-ready。
>
> **正文端点口径纠正（#2946 / Endpoint Table Rule）**：Issue 正文两处裸路径（缺 `/api` 前缀）已按路由注册表改写为
> `PUT /api/instruments/batch-pricing` 与 `PUT /api/inventory/rent-setting/batch`；
> `bash scripts/api-endpoint-check.sh --check` 对该正文片段结论 `OK=2 UNKNOWN=0`。语义未变，仅补前缀（#2946 `BAD_PREFIX`）。

## 现状核对（只读扫描 origin/develop 94d93eeba）

| 能力 | 现状 | 位置 |
|---|---|---|
| `batch-pricing` 请求结构 | 只有 4 个显式字段 + 差额押金开关，**无 `Overrides` 字段** → 旧客户端提交的 `overrides` 被 Gin 丢弃，若同时带 `base_daily_rate` 则该条仍算成功 | `backend/handlers/pricing.go:240-260` |
| `batch-pricing` 逐条失败 | 已有 `failed[]{id,reason}`，显式写入同时删除同名 override 键 | `backend/handlers/pricing.go:305-425` |
| 旧客户端真实契约（#2519 Rev.5 之前） | `base_daily_rate` 写列；`overrides` **整体覆盖** `pricing_overrides`；`CalculatePricing` 优先读 override | `git show 4bbd95e83^:backend/handlers/pricing.go`（`BatchSetInstrumentPricing`） |
| `rent-setting/batch` 响应 | 只有 `{updated}`；查找失败/序列化失败/DB 失败全部 `log.Printf` + `continue`（**静默**） | `backend/handlers/inventory.go:426-532` |
| `rent-setting/batch` overrides | **从空 map 整体重建**（`overrides := map[string]interface{}{}`）→ 未提及的键（`deposit_reduced`、历史未知键）被清除 | `backend/handlers/inventory.go:493-515` |
| `rent-setting/batch` 越界处理 | 差额押金非法时在**循环中途** `400` 返回（此前条目已落库） | `backend/handlers/inventory.go:477-483` |
| PC 租金设定保存反馈 | `handleSave` / `handleSaveBatch` 只判 `code===20000` → 直接 `message.success`，**不读 `failed[]`** | `frontend-pc/src/pages/admin/inventory/RentSetting.jsx:144-178` |
| 既有共享反馈契约 | `batchPricingFeedback(res, requested)` 已实现「优先读 `failed[]` → warning + reason 计数」，被乐器列表页/库存页使用 | `frontend-pc/src/utils/batchPricing.js:132-165` |
| 既有断言（R13） | `TestBatchSetInstrumentPricing_LegacyOverridesRejected_2519` 断言「只传 overrides → `no_fields`、不落库」 | `backend/handlers/pricing_overdue_2315_test.go:258-283` |
| 文档契约 | `api.md` §5.6.2 明写「旧的 `overrides` 入参**已废弃**：不消费」；`rent-setting/batch` **无任何接口文档** | `docs/spec/api/api.md:2198-2260` |
| UI 文档 | §3.19 只写「在线编辑各字段，保存后批量更新」，无失败反馈口径 | `docs/spec/ui/ui.md:3139` |

**结论**：Issue 正文列的 4 条同类风险全部成立，且第 4 条（页面不检查 `failed[]`）的真实成因是**两页各自拼 payload/反馈**，而非页面缺字段；仓库已有 `batchPricingFeedback` 单一契约，本单必须复用它而不是再写一份格式化器。

## 变更设计（实现前锁定）

### D1 兼容层（`backend/handlers/pricing.go`）

请求结构新增 `Overrides *map[string]interface{} \`json:"overrides"\``。每条形如：

| 旧客户端键 | 展开为显式字段 | 写入位置（与新版一致） |
|---|---|---|
| `daily_rent` | `base_daily_rate` | `instruments.base_daily_rate`（分）+ `pricing.daily_rent`（元） |
| `overdue_daily_fee` | `overdue_daily_fee` | `pricing.overdue_daily_fee`（元） |
| `deposit` | `deposit` | `instruments.deposit`（分）+ `pricing.deposit`（元） |
| `shipping_fee` / 其它未识别键 | —（无显式字段） | **按键合并**写回 `pricing_overrides`（保留旧客户端效果，不丢数据） |

- **显式字段优先**：同一条里显式字段与该键同时出现 → 用显式值，override 侧忽略（但仍计入 WARN 键名）。
- **D8 一致性**：展开后的显式字段仍删除 `pricing_overrides` 同名键，避免遗留 override 屏蔽新值。
- **可观测**：命中兼容层时 `log.Printf("WARN:LEGACY_OVERRIDES instrument=%s keys=%s", id, strings.Join(keys, ","))`（`keys` 排序，含展开键与残余键），供「旧客户端占比」统计与下线判定。
- `overrides` 现值不是数字 → 该键忽略（不 panic、不写脏值），仍记入 WARN。
- 该条目只传 `overrides` 且全部键未识别为显式字段时：走残余合并成功（与旧客户端「写 override」等价），**不再** `no_fields`。

### D2 override 合并单一实现（两处写路径共用）

新增纯函数（`backend/handlers/pricing.go`）：

```go
// mergePricingOverrides 按键合并 pricing_overrides：先删 remove，再写入 set，其余键原样保留。
func mergePricingOverrides(current string, set map[string]interface{}, remove []string) (string, error)
```

- `batch-pricing`：`set` = 兼容层残余键，`remove` = 显式字段同名键（替代当前 `gorm.Expr(... - ARRAY[...])`）。
- `rent-setting/batch`：`set` = 本次涉及键（`daily_rent` / `deposit` / `shipping_fee` / `overdue_daily_fee`），`remove` = 空（本接口无「清空某键」输入）→ **未提及键全部保留**。
- 语义锁定：本接口**不引入隐式删除**；「显式清空」仍由 `deposit_reduced_enabled=false` 走列字段（`instruments.deposit_reduced`），与 override 无关。

### D3 `rent-setting/batch` 逐条结果（`backend/handlers/inventory.go`）

响应扩展为 `{updated, failed:[{id, reason}]}`（`failed` 恒为数组，空数组不返回 `null`）。逐条失败原因词表：

`not_found_or_forbidden` / `query_failed` / `marshal_failed` / `update_failed` /
`invalid_daily_rent` / `invalid_overdue_daily_fee` / `invalid_shipping_fee` / `invalid_deposit` / `invalid_deposit_reduced`

**校验规则不变（只改「可见性」）**：

| 输入 | 现状 | 本单 |
|---|---|---|
| `daily_rent <= 0` | 不写（视为未提供） | **不变**（不报错） |
| `overdue_daily_fee == 0` | 回退为 `daily_rent`（历史语义） | **不变**（不报错） |
| `overdue_daily_fee < 0` / `shipping_fee < 0` / `deposit < 0` | 静默写入脏值或被忽略 | 该条 `failed[]`，**零写入** |
| `deposit_reduced_enabled=true` 且缺金额/为负 | 循环中途整批 `400`（此前条目已落库） | 该条 `failed[]{reason:"invalid_deposit_reduced"}`，其余条目正常生效 |

> 唯一契约收紧点 = 「中途 400 → 逐条失败」，理由：中途 400 会让「已写 + 报错」同时出现，也无法告知是哪一条；判定本身（非法即不接受）未变。

### D4 PC 反馈（复用共享契约，不新增格式化器）

- `frontend-pc/src/utils/batchPricing.js` 新增纯函数 `failedIds(res)`（从 `res.data.failed` 取 id 列表），供失败行保持可编辑。
- `RentSetting.jsx` 的 `handleSave` / `handleSaveBatch` 改为：
  `const fb = batchPricingFeedback(response, requestedCount)` → `message[fb.level](fb.text)`；
  `failed.length > 0` 时把 `editedIds` 重置为失败 id 集合（失败行仍高亮可重试），全部成功才清空。
- 两页共用同一反馈函数：禁止在 `RentSetting.jsx` 内自写 `failed[]` 解析/文案拼接。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 旧客户端兼容层：`overrides` 展开为显式字段并落库、可被读路径读到，同时产出 WARN | `backend/handlers/pricing.go`、`backend/handlers/pricing_legacy_overrides_3183_test.go` | `bash scripts/verify-3183.sh r1` | 定向用例 `TestBatchPricingLegacyOverridesCompat3183`：seed `pricing={"daily_rent":100}`、`pricing_overrides={}`；PUT `{id, base_daily_rate:120, overrides:{overdue_daily_fee:33}}` | backend | `updated=1`、`failed=[]`；`instruments.base_daily_rate=12000` 分、`pricing.overdue_daily_fee=33` 元、`pricing-v2.overdue_daily_fee=3300` 分；日志出现 `WARN:LEGACY_OVERRIDES` 且含该 id 与 `overdue_daily_fee`；`pricing_overrides` **无** `overdue_daily_fee` 键 | `bash scripts/verify-3183.sh r1` → `docs/evidence/3183/R1-legacy-overrides.txt` |
| R2 新客户端显式字段行为不变，且**不**触发兼容层 | `backend/handlers/pricing.go`、`backend/handlers/pricing_legacy_overrides_3183_test.go` | `bash scripts/verify-3183.sh r2` | 定向用例 `TestBatchPricingExplicitNoLegacyWarn3183`：PUT `{id, overdue_daily_fee:45}`（不带 `overrides`） | backend | `updated=1`、`failed=[]`、`pricing.overdue_daily_fee=45`、`pricing-v2.overdue_daily_fee=4500` 分、`pricing_overrides` 无同名键；日志中 `WARN:LEGACY_OVERRIDES` 行数 = 0 | `bash scripts/verify-3183.sh r2` → `docs/evidence/3183/R2-explicit-regression.txt` |
| R3 `rent-setting/batch` 逐条失败可见 | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3183_test.go` | `bash scripts/verify-3183.sh r3` | 定向用例 `TestRentSettingBatchFailedVisible3183`：一批 3 条 —— A 合法（`daily_rent=150`）、B `overdue_daily_fee=-5`、C 不存在 id | backend | 响应 `updated=1`、`failed` 恰 2 条且 id 集合 = {B,C}、reason 分别为 `invalid_overdue_daily_fee` / `not_found_or_forbidden`；A 的 `pricing.daily_rent=150` 落库；B 的乐器 `pricing`/`pricing_overrides` **零变化** | `bash scripts/verify-3183.sh r3` → `docs/evidence/3183/R3-rent-batch-failed.txt` |
| R4 `rent-setting/batch` overrides 按键合并：未提及键不被清除 | `backend/handlers/inventory.go`、`backend/handlers/inventory_rent_batch_3183_test.go` | `bash scripts/verify-3183.sh r4` | 定向用例 `TestRentSettingBatchPreservesOverrides3183`：seed `pricing_overrides={"deposit_reduced":123,"daily_rent":150,"legacy_key":7}`；只提交 `overdue_daily_fee=20` | backend | 提交后 4 个键同时存在：`deposit_reduced=123`、`daily_rent=150`、`legacy_key=7` 保留、`overdue_daily_fee=20` 新增；`LOST_KEYS=0`；且 `pricing-v2` 仍按 `daily_rent=150` 生效 | `bash scripts/verify-3183.sh r4` → `docs/evidence/3183/R4-overrides-merge.txt` |
| R5 PC 租金设定页：保存结果逐条可见（复用共享反馈 + 页面接线） | `frontend-pc/src/pages/admin/inventory/RentSetting.jsx`、`frontend-pc/src/utils/batchPricing.js`、`frontend-pc/tests/rentSettingFeedback.test.mjs` | `bash scripts/verify-3183.sh r5` | `node --test` 纯函数真值表（`batchPricingFeedback` / `failedIds`）+ 页面源码结构断言 | PC | `failed` 非空 → level `warning` 且文本含失败条数；无失败 → level `success`；`failedIds` 返回失败 id；页面两处保存调用均经 `batchPricingFeedback`，且两个 handler 内不再直接 `message.success(...)` | `bash scripts/verify-3183.sh r5` → `docs/evidence/3183/R5-pc-feedback.txt` |
| R6 负例总括：任何写价路径「响应成功 ⇒ 目标字段落库」 | `backend/handlers/pricing_legacy_overrides_3183_test.go`、`backend/handlers/pricing.go` | `bash scripts/verify-3183.sh r6` | 定向用例 `TestPricingWriteNoSilentSuccess3183`：4 种载荷（仅 `overrides`、`overrides`+显式、纯显式、仅未识别键 `shipping_fee`）+ 1 条非法（`base_daily_rate=-1`） | backend | 4 种载荷下 `updated=1` 且对应读路径值精确匹配（含 `shipping_fee` 残余键在 `pricing-v2` 生效）；非法条进 `failed[]{invalid_base_daily_rate}` 且列值不变；`SILENT_SUCCESS=0` | `bash scripts/verify-3183.sh r6` → `docs/evidence/3183/R6-no-silent-success.txt` |
| R7 文档契约同步 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3183.sh r7` | 文档 grep 合同点（兼容层 / 映射表 / WARN / 下线条件 / `rent-setting` 段 / `failed[]` / UI 失败反馈） | 文档 | `api.md` 含兼容层映射表、`WARN:LEGACY_OVERRIDES`、下线条件、`rent-setting/batch` 全新小节（请求字段 + `{updated, failed[]}` + reason 词表 + 按键合并）；`ui.md` §3.19 含失败反馈口径；**不再**出现「`overrides` 已废弃：不消费」的旧断言 | `bash scripts/verify-3183.sh r7` → `docs/evidence/3183/R7-docs.txt` |
| R8 回归与编译 | `backend/handlers/pricing_overdue_2315_test.go`、`frontend-pc/tests/rentSettingFeedback.test.mjs`、`scripts/verify-3183.sh` | `bash scripts/verify-3183.sh r8` | 受影响用例族（`-run` 定向）+ `go build ./...` + 编译冒烟 + PC node 用例 + ESLint | backend + PC | 既有 `batch-pricing` / `rent-setting` / #2444 用例族全绿（含翻转后的 R13）；`BUILD_EXIT=0`；编译冒烟 `-run '^$'` 为 0；`NODE_TEST_EXIT=0`；`ESLINT_EXIT=0` | `bash scripts/verify-3183.sh r8` → `docs/evidence/3183/R8-regression.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 乐器 A：`base_daily_rate=10000` 分、`pricing={"daily_rent":100}`、`pricing_overrides={}` | `PUT /api/instruments/batch-pricing`（`BatchSetInstrumentPricing`） | `docs/evidence/3183/R1-legacy-overrides.txt` |
| R2 | 乐器 B：同 A 的基础数据 | `PUT /api/instruments/batch-pricing` | `docs/evidence/3183/R2-explicit-regression.txt` |
| R3 | A：`pricing={"daily_rent":100}` 合法；B：同 A，提交 `overdue_daily_fee=-5`；C：随机 uuid（不存在） | `PUT /api/inventory/rent-setting/batch`（`BatchUpdateRent`） | `docs/evidence/3183/R3-rent-batch-failed.txt` |
| R4 | 乐器 D：`pricing={"daily_rent":100}`、`pricing_overrides={"deposit_reduced":123,"daily_rent":150,"legacy_key":7}` | `PUT /api/inventory/rent-setting/batch` + `GET /api/instruments/:id/pricing-v2` | `docs/evidence/3183/R4-overrides-merge.txt` |
| R5 | `batchPricingFeedback({data:{updated:1,failed:[{id,reason}]}},2)` / `failedIds(...)` / 页面源码快照 | PC 租金设定页「编辑定价」与「批量设价」两个保存按钮 | `docs/evidence/3183/R5-pc-feedback.txt` |
| R6 | 5 组载荷：`{overrides:{overdue_daily_fee:33}}` / `{base_daily_rate:120,overrides:{overdue_daily_fee:33}}` / `{overdue_daily_fee:45}` / `{overrides:{shipping_fee:9}}` / `{base_daily_rate:-1}` | `PUT /api/instruments/batch-pricing` + `GET /api/instruments/:id/pricing-v2` | `docs/evidence/3183/R6-no-silent-success.txt` |
| R7 | 修后工作树的两份文档快照 | 文档（无运行时入口） | `docs/evidence/3183/R7-docs.txt` |
| R8 | 既有 `batch-pricing` / `rent-setting` / #2444 夹具 + PC node 用例 | 上述各入口 + `scripts/verify-3183.sh` 内构建 | `docs/evidence/3183/R8-regression.txt` |

### Assertions

- R1：`LEGACY_UPDATED=1`、`LEGACY_FAILED=0`、`LEGACY_BASE_CENTS=12000`、`LEGACY_OVERDUE_CENTS=3300`、
  `LEGACY_WARN_ID=1`、`LEGACY_WARN_KEY=1`、`LEGACY_OVERRIDE_KEY_LEFT=0`。
  负例：`pricing_overrides` 仍留 `overdue_daily_fee` 键 → 判红；日志无 `WARN:LEGACY_OVERRIDES` → 判红。
- R2：`EXPLICIT_UPDATED=1`、`EXPLICIT_OVERDUE_CENTS=4500`、`EXPLICIT_WARN_LINES=0`、`EXPLICIT_OVERRIDE_LEFT=0`。
  负例：显式请求产出 `WARN:LEGACY_OVERRIDES` → 判红（兼容层误命中）。
- R3：`RENT_UPDATED=1`、`RENT_FAILED_COUNT=2`、`RENT_REASON_INVALID_OVERDUE=1`、`RENT_REASON_NOT_FOUND=1`、
  `RENT_VALID_ROW_WRITTEN=1`、`RENT_INVALID_ROW_UNTOUCHED=1`。
  负例：非法条目仍被写入（`pricing` 变化）→ 判红；`failed` 为空数组或 `null` → 判红。
- R4：`KEEP_DEPOSIT_REDUCED=1`、`KEEP_DAILY_RENT=1`、`KEEP_UNKNOWN_KEY=1`、`SET_OVERDUE=1`、`LOST_KEYS=0`。
  负例：任一未提及键消失 → 判红。
- R5：`FB_WARN_LEVEL=1`、`FB_WARN_TEXT_FAILED=1`、`FB_SUCCESS_LEVEL=1`、`FB_FAILED_IDS=2`、
  `RENT_PAGE_FEEDBACK_CALLS=2`、`RENT_PAGE_RAW_SUCCESS=0`、`NODE_TEST_EXIT=0`。
  负例：页面 handler 内仍直接 `message.success` → 判红；`batchPricingFeedback` 在 `failed` 非空时返回 `success` → 判红。
- R6：`MATRIX_CASES=5`、`SILENT_SUCCESS=0`、`NEG_FAILED_REPORTED=1`、`NEG_COLUMN_UNCHANGED=1`。
  负例：任一「响应成功但读路径值不匹配」计数 > 0 → 判红。
- R7：`DOC_COMPAT_MAPPING_ROWS=3`、`DOC_WARN_TOKEN=1`、`DOC_DOWNLINE=1`、`DOC_RENT_SECTION=1`、
  `DOC_RENT_FAILED=1`、`DOC_UI_FEEDBACK=1`、`DOC_STALE_DEPRECATED_CLAIM=0`。
  负例：文档仍写「`overrides` 已废弃：不消费」→ 判红。
- R8：`REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NODE_TEST_EXIT=0`、`ESLINT_EXIT=0`。
  负例：既有 `#2444` 用例（省略 deposit 不重算）或 R13 翻转后仍非 0 → 判红。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`；不得出现 `FULL_SUITE_EXIT=`（P20）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3183.sh r1` | `docs/evidence/3183/R1-legacy-overrides.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ 定向用例 PASS | `LEGACY_UPDATED=1`、`LEGACY_FAILED=0`、`LEGACY_BASE_CENTS=12000`、`LEGACY_OVERDUE_CENTS=3300`、`LEGACY_WARN_ID=1`、`LEGACY_WARN_KEY=1`、`LEGACY_OVERRIDE_KEY_LEFT=0` | 兼容层未生效（overdue 仍为 0 分）或同名 override 键残留 → FAIL | dev |
| R2 | `bash scripts/verify-3183.sh r2` | `docs/evidence/3183/R2-explicit-regression.txt` | exit 0 + token 值相等 + 定向用例 PASS | `EXPLICIT_UPDATED=1`、`EXPLICIT_OVERDUE_CENTS=4500`、`EXPLICIT_WARN_LINES=0`、`EXPLICIT_OVERRIDE_LEFT=0` | 显式请求被兼容层误判并打出 WARN → FAIL | dev |
| R3 | `bash scripts/verify-3183.sh r3` | `docs/evidence/3183/R3-rent-batch-failed.txt` | exit 0 + token 值相等 + 定向用例 PASS | `RENT_UPDATED=1`、`RENT_FAILED_COUNT=2`、`RENT_REASON_INVALID_OVERDUE=1`、`RENT_REASON_NOT_FOUND=1`、`RENT_VALID_ROW_WRITTEN=1`、`RENT_INVALID_ROW_UNTOUCHED=1` | 失败条目被静默写入或 `failed` 缺失 → FAIL | dev |
| R4 | `bash scripts/verify-3183.sh r4` | `docs/evidence/3183/R4-overrides-merge.txt` | exit 0 + token 值相等 + 定向用例 PASS | `KEEP_DEPOSIT_REDUCED=1`、`KEEP_DAILY_RENT=1`、`KEEP_UNKNOWN_KEY=1`、`SET_OVERDUE=1`、`LOST_KEYS=0` | 未提及键被整体重建清除 → FAIL | dev |
| R5 | `bash scripts/verify-3183.sh r5` | `docs/evidence/3183/R5-pc-feedback.txt` | exit 0 + token 值相等 + `node --test` PASS + 页面源码结构断言 | `FB_WARN_LEVEL=1`、`FB_WARN_TEXT_FAILED=1`、`FB_SUCCESS_LEVEL=1`、`FB_FAILED_IDS=2`、`RENT_PAGE_FEEDBACK_CALLS=2`、`RENT_PAGE_RAW_SUCCESS=0`、`NODE_TEST_EXIT=0` | 页面仍直接 `message.success`，或共享反馈在 `failed` 非空时判成功 → FAIL | dev |
| R6 | `bash scripts/verify-3183.sh r6` | `docs/evidence/3183/R6-no-silent-success.txt` | exit 0 + token 值相等 + 定向用例 PASS | `MATRIX_CASES=5`、`SILENT_SUCCESS=0`、`NEG_FAILED_REPORTED=1`、`NEG_COLUMN_UNCHANGED=1` | 出现「响应成功但目标字段未落库」的形态 → FAIL | dev |
| R7 | `bash scripts/verify-3183.sh r7` | `docs/evidence/3183/R7-docs.txt` | exit 0 + token 值相等（文档 grep 命中数） | `DOC_COMPAT_MAPPING_ROWS=3`、`DOC_WARN_TOKEN=1`、`DOC_DOWNLINE=1`、`DOC_RENT_SECTION=1`、`DOC_RENT_FAILED=1`、`DOC_UI_FEEDBACK=1`、`DOC_STALE_DEPRECATED_CLAIM=0` | 文档保留「`overrides` 废弃不消费」旧口径，或 `rent-setting` 段缺失 → FAIL | dev |
| R8 | `bash scripts/verify-3183.sh r8` | `docs/evidence/3183/R8-regression.txt` | exit 0 + token 值相等 + 定向用例族 PASS + 构建 + 编译冒烟 + node 用例 + ESLint | `REG_SUITE_EXIT=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`NODE_TEST_EXIT=0`、`ESLINT_EXIT=0` | 受影响用例族非 0（如 #2444 省略 deposit 语义被破坏）→ FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | backend | 定向 Go 用例（真实测试库，生产 handler 入口 + `pricing-v2` 读路径回读） |
| R2 | backend | 同上（显式字段回归 + 兼容层不误命中） |
| R3 | backend | 同上（`rent-setting/batch` 生产入口，逐条失败） |
| R4 | backend | 同上（override 按键合并 + 读路径佐证） |
| R5 | static | `node --test` 纯函数真值表 + 页面源码接线只读断言；frontend-pc 无组件测试运行器（devDependencies 无 vitest/@testing-library），Owner 静态豁免见 Decision Lock D7 |
| R6 | backend | 5 形态载荷矩阵（负例总括） |
| R7 | static | 文档口径 grep |
| R8 | backend | 受影响用例族 + `go build ./...` + 编译冒烟 + PC node 用例 + ESLint |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3183/R1-legacy-overrides.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R2-explicit-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R3-rent-batch-failed.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R4-overrides-merge.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R5-pc-feedback.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R6-no-silent-success.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R7-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3183/R8-regression.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 运营改「逾期日租」提示成功但小程序数值不变 | 旧前端包（`overrides` 载荷）+ 新后端 | 新请求结构无 `Overrides` 字段 → Gin 静默丢弃；`base_daily_rate` 仍写成功 → `updated:1` | 无「旧客户端载荷」回归用例；R13 只断言拒绝，未断言「静默成功」这一更危险形态 | `PUT /api/instruments/:id`（单条同语义，另单） | handler 兼容层展开 + WARN | `LEGACY_OVERDUE_CENTS` 修前红（0）→ 修后绿（3300） | 兼容层与显式字段同源于 `overrideKeys`；下线条件写进代码注释与文档 |
| 批量设价失败但页面显示「成功」 | `rent-setting/batch` 部分条目失败 | 响应只有 `{updated}`，失败仅 `log.Printf` | 既有用例只断言 `updated`，无失败可见性断言 | `batch-pricing`（已有 failed[]）、`batch/status`（已有 failed[]） | handler 响应 + PC 反馈 | `RENT_FAILED_COUNT` 修前红（0/字段缺失）→ 修后绿（2） | 写价批量接口一律 `{updated, failed[]}`，机器可读 reason |
| 批量保存后乐器押金差额档位被悄悄清空 | 走 `rent-setting/batch` 只改一个字段 | `pricing_overrides` 从空 map **整体重建** | 无「未提及键保留」用例 | 任何 `pricing_overrides` 写点 | handler 合并函数 | `LOST_KEYS` 修前红（3）→ 修后绿（0） | override 合并收敛到 `mergePricingOverrides` 单函数 |
| 部分条目报错时已写入的数据无法回收 | 同一批里差额押金非法 | 校验在写入循环中途 `400 return` | 无「中途 400」用例 | 其它批量循环内 `c.JSON(...400...)+return` 形态 | handler 逐条失败 | `RENT_UPDATED` 修前红（前序条目已写但无失败上报）→ 修后绿 | 批量循环内禁止请求级 `return`，一律 `failed[]` |
| 负数金额被写进 `pricing` | 直接调接口/脚本传负数 | 只判断 `> 0`，负数走 else 分支落到回退逻辑 | 无边界用例 | `shipping_fee` 同样 | handler 校验 | `RENT_REASON_INVALID_OVERDUE` 修前红（未上报）→ 修后绿 | 金额边界写入前统一校验，失败进 `failed[]` |
| 同名 override 屏蔽新写入的显式值 | 乐器历史 `pricing_overrides.daily_rent` 未清 | 显式写只写列/JSONB，不删 override | 已有 #2519 R5 覆盖 `batch-pricing`，`rent-setting/batch` 无对应断言 | `rent-setting/batch` | handler 合并（`remove` 参数） | R4 中 `daily_rent=150` 保留但覆盖语义不变（读路径仍 150）→ 显式写入时由 `remove` 清 | 两接口共用同一合并函数，`remove` 语义单点定义 |
| 兼容层永不下线，长期维护两套载荷 | 新前端已全量上线 | 缺可观测计数与退出条件 | 无 WARN 断言 | 无 | handler 日志 + 文档 | `LEGACY_WARN_KEY` 修前红（无日志）→ 修后绿 | WARN 带 id + 键名，文档写「连续 N 天无 WARN 即下线」 |
| 第二次同类缺陷：新增写价路径仍旧静默 | 未来新写价接口 | 没有统一响应契约 | 无跨入口负例 | 任一新增批量写价 handler | 契约 + 文档 | R6 `SILENT_SUCCESS` 修前红（旧载荷形态）→ 修后绿（0） | `{updated, failed[]}` 写入 api.md 作为写价接口强制形态 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|---|---|---|
| 端点注册 | `backend/main.go:616-617`（`/inventory/rent-setting`、`/inventory/rent-setting/batch`）、`backend/main.go` 的 `/api/instruments/batch-pricing` | `bash scripts/api-endpoint-check.sh --check` → `OK=5 UNKNOWN=0 TOTAL=5`（本单**不新增/不改路由**） |
| 旧客户端真实载荷 | `git show 4bbd95e83^:backend/handlers/pricing.go` | 旧实现的 `Overrides *map[string]interface{}` + 整体覆盖 `pricing_overrides` —— 兼容层映射表按此逐键对齐 |
| 读路径权威 | `backend/services/pricing.go:193-260` | override 优先，`pricing` JSONB 兜底；`overdue_daily_fee` 元 → `pricing-v2` 分 |
| 既有写价契约 | `docs/spec/api/api.md:2198-2260`（§5.6.2） | 显式字段 + `failed[]` 词表；「overrides 已废弃」需按本单翻转 |
| 既有断言 | `backend/handlers/pricing_overdue_2315_test.go:258-283`（R13） | 断言「只传 overrides → no_fields」→ 本单必须翻转（见下方清单） |
| 共享前端反馈 | `frontend-pc/src/utils/batchPricing.js:132-165` | 已有 `batchPricingFeedback`；本单只新增 `failedIds` 并接线，禁止再造格式化器 |
| 夹具与测试库 | `backend/handlers/testfixtures`（真实 Postgres）、`scripts/verify-3156.sh:88-104` 的测试库 env | runner 复用同口径 `POSTGRES_HOST/PORT/USER/PASSWORD/TUNELOOP_TEST_DB`；测试库不可达 → 用例非 0（禁 skip） |

**差异核对与损坏输入拒绝**

- `overrides` 现值不是数字（字符串/对象/数组）→ 该键忽略并计入 WARN，绝不 `panic`、绝不写脏值。
- `pricing_overrides` 列内容损坏（非合法 JSON）→ 合并函数返回 error，该条进 `failed[]{reason:"update_failed"}`（`batch-pricing`）/`marshal_failed`（`rent-setting`），不得静默重建为空对象而丢数据。
- `rent-setting/batch` 历史「`overdue_daily_fee=0` 回退日租」是既有语义（`backend/handlers/inventory.go:490-492`），本单**保留**并由 R8 用例族锁定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| **D1** 兼容层映射：`daily_rent→base_daily_rate`、`overdue_daily_fee→overdue_daily_fee`、`deposit→deposit`；`shipping_fee` 与未识别键走 `pricing_overrides` 按键合并；显式字段优先 | Architect（Issue 决策锁定 1） | 旧客户端载荷在 `git show 4bbd95e83^:backend/handlers/pricing.go` 可逐键复现 | 已锁定：R1/R6 同时验「落库」与「残余键不丢」；若 Owner 要求未识别键直接丢弃 → 改 R6 第 4 形态期望值后重出计划 |
| **D2** 兼容层下线条件：新版 PC 全量上线 + 连续 14 天无 `WARN:LEGACY_OVERRIDES` | Owner / Architect | Issue 决策锁定 1 要求「代码注明下线条件」 | 已锁定：代码注释 + `api.md` 双处登记；未观察到 WARN 才允许删兼容层（另立 Issue） |
| **D3** `rent-setting/batch` 校验：负数 → 逐条 `failed[]`；`daily_rent<=0` 视为未提供、`overdue_daily_fee==0` 回退日租**保持不变**；`deposit_reduced` 非法由「中途整批 400」改为「逐条失败」 | Architect（Issue 非目标 5「不改校验规则」） | 「接受/拒绝」判定不变，只把拒绝形式从整批 400 改为逐条可见；`#2444` 夹具（`overdue_daily_fee:0`、`daily_rent:120`）期望值不变 | 已锁定：R3 + R8 用例族同时验；若审计认为中途 400 必须保留 → 该行为拆 Follow-up，本单 R3 只验负数/不存在 id |
| **D4** override 合并用 Go 侧 read-modify-write 单函数 `mergePricingOverrides`（两接口共用），接受「同一列并发读改写」风险 | Architect | 该列仅这两个 admin 端点写入（`grep -rn "pricing_overrides"`），且已加载同一行；`pricing` JSONB 本就走同一模式 | 未锁定则需 Postgres 原子表达式（删除 + 合并两段 SQL），复杂度与可测性更差 → 记录为接受风险 |
| **D5** 响应契约只**扩展**：`batch-pricing` 增 `overrides` 输入兼容（不改输出），`rent-setting/batch` 增 `failed[]`（旧前端忽略新字段不报错） | Architect | 旧前端只判 `code===20000`（`RentSetting.jsx` 现状），新字段向后兼容 | 已锁定：R1/R3 同时断言响应形态 |
| **D6** 语义权威：本单以 `target_semantics` 为准——`api.md` 修订后的「兼容层 + failed[]」是唯一契约；#2519 D11「`overrides` 废弃不消费」被本单**翻转** | Architect | Issue 目标「让写价失败在任何客户端版本下都不可能静默」 | 已锁定：见「既有断言翻转清单」；历史证据 `docs/evidence/2519/plan.md` D11 保留为历史记录，不回收改写 |
| **D7** R5 采用 `evidence_type: static` 的 **UI static exemption（Owner 豁免）** | Architect（沿用 #3166 D10 / #2766 / #2934 口径） | frontend-pc 无组件测试运行器（`package.json` 无 vitest/@testing-library）；本单**不新增控件、不改布局**，只把两个按钮的回调从「直接 message.success」改为「共享反馈函数」 | 未豁免则需先引入 PC 组件测试运行器 → 会阻塞本单 |
| **D8** 不做：不改读路径计算、不改入库/导出链路、不删历史 override 数据、不改单条 `PUT /api/instruments/:id` | Architect（Issue 非目标 1/2/4） | 读路径（`services/pricing.go`）与单条写入不在本单 Files | 已锁定：`## Out of Scope` 逐条排除 |

## Out of Scope

- **读时统一计算**（`services/pricing.go` 的 override/JSONB 优先级）与其消费方（`pricing-v2`、列表、下单）——另单；
- **写路径统一**为单一入库入口（跨 handler 抽象）——另单；本单只在两个既有 handler 内收敛合并函数；
- **单条 `PUT /api/instruments/:id`** 的 override 清理语义（#2519 Rev.7 已定稿）不修改；
- **不删除/不回填**历史 `pricing_overrides` 数据（Issue 非目标 4）；
- **weapp / H5 移动端**：本单前端只改 PC 租金设定页，移动端无写价入口，不涉及；
- **`docs/spec/features.md` / `docs/spec/permissions.md` / `docs/cases/cases.md`** 不修改（权限与用例语义不变；`cases.md` 已描述批量更新行为，无需改口径）；
- **批量设价 UI 的字段模型**（`BATCH_PRICE_FIELDS` 开关模型）不重构，只在反馈层复用共享函数；
- **兼容层的移除**（下线）不在本单执行，仅登记下线条件。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | §5.6.2（:2198-2260）写「旧的 `overrides` 入参**已废弃**：不消费」；`PUT /api/inventory/rent-setting/batch` **无任何接口文档** | ①§5.6.2 新增「旧客户端 `overrides` 兼容层（#3183）」小节：四键映射表（`daily_rent`/`overdue_daily_fee`/`deposit` → 显式字段；`shipping_fee`/未识别键 → `pricing_overrides` 按键合并）、显式字段优先、`WARN:LEGACY_OVERRIDES instrument=<id> keys=<k1,k2>`、下线条件（新版 PC 全量上线 + 连续 14 天无该 WARN）；把「已废弃：不消费」改为「已由兼容层接管（#3183）」；②新增 §5.6.4「租金设定批量保存 `PUT /api/inventory/rent-setting/batch`」小节：请求字段（`daily_rent`/`deposit`/`deposit_reduced_enabled`/`deposit_reduced`/`shipping_fee`/`overdue_daily_fee`，单位元）、`daily_rent<=0` 视为未提供、`overdue_daily_fee==0` 回退日租、`deposit` 缺省不重算、`pricing_overrides` 按键合并（未提及键保留）、响应 `{updated, failed:[{id,reason}]}` 与 reason 词表 | 兼容层与逐条失败都是**契约**（调用方据此判断是否重试）；不写会让旧客户端/运维继续按「overrides 不消费」「只有 updated」理解 |
| `docs/spec/ui/ui.md` | §3.19（:3127-3139）只写「在线编辑各字段，保存后批量更新」，无保存结果反馈口径 | §3.19 功能列表新增一条：保存结果逐条可见——存在失败条目时提示「已修改 N 个，失败 M 个（reason×k）」，**不得**显示纯成功提示；失败行保持可编辑以便重试；反馈统一走 `frontend-pc/src/utils/batchPricing.js` 的 `batchPricingFeedback` | UI 行为变化（成功/失败提示口径）属 UI 规格，核心文档必须同步，避免页面与文档漂移 |

## Files（变更文件清单）

- `backend/handlers/pricing.go`
- `backend/handlers/inventory.go`
- `backend/handlers/pricing_legacy_overrides_3183_test.go`
- `backend/handlers/inventory_rent_batch_3183_test.go`
- `backend/handlers/pricing_overdue_2315_test.go`
- `frontend-pc/src/pages/admin/inventory/RentSetting.jsx`
- `frontend-pc/src/utils/batchPricing.js`
- `frontend-pc/tests/rentSettingFeedback.test.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-3183.sh`
- `docs/evidence/3183/plan.md`
- `docs/evidence/3183/evidence.json`
- `docs/evidence/3183/pre-ready-3183.json`
- `docs/evidence/3183/R1-legacy-overrides.txt`
- `docs/evidence/3183/R2-explicit-regression.txt`
- `docs/evidence/3183/R3-rent-batch-failed.txt`
- `docs/evidence/3183/R4-overrides-merge.txt`
- `docs/evidence/3183/R5-pc-feedback.txt`
- `docs/evidence/3183/R6-no-silent-success.txt`
- `docs/evidence/3183/R7-docs.txt`
- `docs/evidence/3183/R8-regression.txt`

## 既有断言翻转清单（语义变更强制）

| 文件:行 | 旧期望 | 新期望 | 理由 |
|---------|--------|--------|------|
| `backend/handlers/pricing_overdue_2315_test.go:258-283`（`TestBatchSetInstrumentPricing_LegacyOverridesRejected_2519`） | 只传 `overrides` → `updated=0`、`failed[]{reason:"no_fields"}`、`pricing_overrides` 为空、`pricing-v2.overdue=0` | 改名 `TestBatchSetInstrumentPricing_LegacyOverridesAccepted3183`：`updated=1`、`failed=[]`、`pricing.overdue_daily_fee=15`（元）、`pricing-v2.overdue=1500`（分）、`pricing_overrides` 无同名键、日志含 `WARN:LEGACY_OVERRIDES` | Issue 决策锁定 1「保留 `overrides` 兼容层」推翻 #2519 D11；旧断言固化的正是本次事故的成因 |
| `backend/handlers/inventory.go:477-483`（差额押金非法 → 请求级 400，无测试锚点） | 循环中途 `400`，响应无 `failed[]` | 该条进 `failed[]{reason:"invalid_deposit_reduced"}`，其余条目生效，HTTP 200 | D3：中途 400 会造成「已写 + 报错 + 不知哪条」，与逐条结果契约冲突；判定本身（非法不接受）不变 |
| `backend/handlers/inventory.go:493-515`（override 整体重建，无测试锚点） | 未提及键被清除 | 按键合并，未提及键保留 | Issue 决策锁定 3 |
| `docs/spec/api/api.md:2233`（「旧的 `overrides` 入参**已废弃**：不消费」） | 废弃声明 | 「已由兼容层接管（#3183）」，指向新小节 | D6 `target_semantics` |

> 未列入上表的既有断言（`TestBatchUpdateRent`、`#2444` 三例、`TestBatchSetInstrumentPricing_*` 的 #2519 R5 至 R9 用例）**保持原期望值**：本单不改 `daily_rent<=0` / `overdue==0` 回退 / `deposit` 缺省不重算语义。

### Workload

- Size: L
- Basis: 10 个实现/测试/文档文件 + 1 个证据 runner + 8 条证据行；跨 2 个后端写价 handler（含 1 个新增共享合并函数 + 1 个新增兼容层）、1 个 PC 页面 + 1 个共享前端 util、2 份核心文档；API 契约扩展 2 处（兼容层 + `failed[]`）；无 migration、无 schema 变更；既有断言翻转 3 处（含 R13 改名）
- Confidence: high

## Dependencies

无


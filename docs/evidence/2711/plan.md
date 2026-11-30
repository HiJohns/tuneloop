## Accepted Plan — #2711 [Feature] 批量设价补「差额押金」（缩进从属 + 依赖全额押金 + 可留空）Rev.2 [Core Update Required]

Tags: enhancement, code:go, code:frontend, code:test

> **Architect 摘要（Rev.2）**：本版只做 **plan_gap 补计划**，不改变 Rev.1 的产品语义（批量 `deposit_reduced_enabled=false` = 不改、上界解析顺序、单一 owner `batchPricing.js` + `BatchPricingFields.jsx`）。补的是执行侧必然踩到的两件事：**被遗漏的既有断言**（escalation 缺口 1，另由 Architect 自查出第二处）与**他单证据脚本的语义漂移**（缺口 2），并把 R5 作为「改他人脚本」的可验证证明。Rev.1 已核对的事实 1–10 全部保持成立（本轮重新抽验 `pricing.go:226-236,301-303`、`batchPricing.js:15-19`、`api.md:1853,1891`、`ui.md:1608-1620`、`models/models.go:108-109`）。

### Rev.2 补计划裁定（对 escalation 四问 + 一处 Architect 自查）

| # | 来源 | 缺口 | 裁定 | 落点 |
|---|---|---|---|---|
| G1 | escalation 缺口 1 | `frontend-pc/tests/batchPricing.test.mjs:21-27` 逐字断言字段清单恰为三项，F1 加第 4 项后必红，但未进 `### Files`/R2 | **纳入**：进 `### Files` + R2 行 + `### 既有断言翻转清单`（3→4） | F/矩阵 R2 |
| G2 | escalation 缺口 1 追问 | R2 是否一次覆盖三个 test 文件 | **是**：R2 单次 `node --test` 同时跑 `batchPricingToggles.test.mjs` + `batchPricing.test.mjs` + 新增 `batchPricingFields.test.mjs`（否则翻转后的用例无人执行） | R2 命令 |
| G3 | escalation 缺口 2 | `scripts/verify-2519.sh:255-266` 的 `FIELDS_CONST=3` 在本单落地后必红 | **纳入 Files 并翻转断言**（不冻结）：改为「≥3 且三支旧字段键全在」（`FIELDS_CONST>=3` + `LEGACY_FIELDS_PRESENT=3`），比原 `=3` **更强**；新增 R5 在当前树复跑该行（`OUT_DIR` 指向 `tmp/`，**不重写** `docs/evidence/2519/` 冻结产物） | R5 |
| G4 | escalation 缺口 3 | `docs/spec/api/api.md:1891` 历史叙述 | **保留历史句并追加 #2711 子句**（`#2711 起为四项`），R4 增 token 防漂移 | D1/R4 |
| G5 | **Architect 自查** | F1 把 `deposit` 的 label 改为「押金（全额）」→ `batchPricing.test.mjs:93` 的 `error === '押金不能为负数'` 精确串必红 | **纳入**：同步翻转为 `押金（全额）不能为负数`（escalation 未覆盖） | 翻转清单 #2/R2 |

**对 escalation 一处判断的纠正**：`scripts/verify-2514.sh` 的 r1 probe **并非**「随缺口 1 翻转即恢复绿」。它在 #2711 base（`3cd2c4384`/`97150c510`）**已经红**——probe 断言的是 #2519 之前的三段式入参（`{price_type,amount}` → `PAYLOAD_ITEMS=2` / `ITEM_KEYS=id,base_daily_rate`），而现行 `buildBatchPricingPayload` 对未知键返回 `请至少开启一项`（实测 `PAYLOAD_ITEMS=none`）。该红与 #2711 无关，属 #2519 遗留的**历史样本**，本单不修、不纳入 Files（见 Out of Scope）。

### 背景与现状核对（Rev.1 事实保持，新增 11–13）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 单个乐器更新已支持差额押金（`deposit_reduced_enabled` / `deposit_reduced`，`>= 0` 校验） | `backend/handlers/instrument.go:703-720` |
| 2 | 存储为**独立列** `instruments.deposit_reduced *Cents`（分），无 JSONB 镜像、无 override 键 | `backend/models/models.go:109` |
| 3 | 批量端点 item 只接受三个字段，逐项 `failed[]` | `backend/handlers/pricing.go:226-236,239-338` |
| 4 | 批量端点「至少一个字段」守卫只看 `pricingFields` | `backend/handlers/pricing.go:301-303` |
| 5 | 前端唯一实现是 `batchPricing.js`；两页各有一份逐字相同的渲染循环 + 同一段 info `Alert` | `frontend-pc/src/utils/batchPricing.js:15-19`；`InstrumentStock.jsx:465-491`；`admin/instrument/List.jsx:691-717` |
| 6 | 列表已有独立「差额押金」列（读分字段） | `InstrumentStock.jsx:188-196`；`docs/spec/ui/ui.md:1620` |
| 7 | 单条 PUT 的 `false` = **清空**（`updates["deposit_reduced"]=nil`），批量刻意不同 | `backend/handlers/instrument.go:710-712` |
| 8 | 写请求入参元、库内分 | `docs/spec/api/api.md:1468`；`models.ToCentsPtr` |
| 9 | 两个弹窗目前「三项并列 + 每项开关」 | `batchPricing.js:1-13`（#2519 D2） |
| 10 | 现有用例基线 | `frontend-pc/tests/batchPricingToggles.test.mjs`、`frontend-pc/tests/batchPricing.test.mjs`、`backend/handlers/instrument_batch_2519_test.go`、`pricing_overdue_2315_test.go`、`instrument_leftovers_scope_2276_test.go` |
| 11 | **两处既有断言逐字锁死三项 + 「押金」措辞**（Rev.1 仅登记了 toggles 一处） | `batchPricing.test.mjs:21-27`（字段清单）、`:93`（`'押金不能为负数'`）；`batchPricingToggles.test.mjs:17-23` |
| 12 | `scripts/verify-2519.sh` r10 把字段数写死 `=3`，读 `BATCH_PRICE_FIELDS` 常量块 | `scripts/verify-2519.sh:255-266` |
| 13 | `scripts/verify-2514.sh` r1 probe 断言 #2519 之前的三段式 payload → **本单 base 已红**（历史样本） | `scripts/verify-2514.sh:88-110`；实测 `buildBatchPricingPayload(['i1','i2'],{price_type,amount})` → `请至少开启一项` |

### 核心语义裁定（后端契约，含优先级消歧）

`PUT /api/instruments/batch-pricing` 每项新增 `deposit_reduced_enabled`（`*bool`）与 `deposit_reduced`（`*float64`，**元**）。

**优先级（D11，消除 Rev.1 表内歧义）**：先判 `deposit_reduced_enabled` 显式 `false`，命中即短路（不校验、不写入）；其余情况才进入校验。

| `deposit_reduced_enabled` | `deposit_reduced` | 行为 |
|---|---|---|
| `false` | 任意（含负数/越界） | **不改**，也不校验（短路；与单条 PUT「false=清空」刻意不同） |
| 缺省 | 缺省 | **不改**（该条若无其它字段 → `no_fields`） |
| `true` | 缺省 | **请求级** `400/40002` `差额押金必须填写金额（deposit_reduced）` |
| 缺省 | 有值 | 写入（沿用单条 `instrument.go:713-716` 的隐式启用语义） |
| `true` | 有值 | 写入 |
| 非 `false` | `< 0` | **请求级** `400/40002` `差额押金不能为负数（deposit_reduced）` |

**上界比较基准解析顺序（D3 不变）**：
1. 本项请求携带 `deposit` → 请求级比较（`deposit_reduced > deposit` → `400/40002` `差额押金不能大于全额押金（deposit_reduced > deposit）`，整批零写入）；
2. 否则取该乐器库内 `instruments.deposit`（`*Cents`，分）→ 逐项比较，越界 → `failed[]{reason:"invalid_deposit_reduced"}`，同批其它条仍生效；
3. 库内 `deposit` 为 `null` → `failed[]{reason:"deposit_not_configured"}`（禁止把 NULL 当 0）。

比较在**分**上做（`models.FromYuan(*item.DepositReduced) > *instrument.Deposit`），避免浮点误差与二次换算。

**「整批零写入」的实现**：请求级校验全部在 `for _, item := range req.Items` **之前**完成并 `return`，此时尚未产生任何写入或 `mergePricingFields` 结果。

### 变更点

#### B — 后端

B1. `backend/handlers/pricing.go` 的 `BatchSetInstrumentPricing`：

- item 结构增 `DepositReducedEnabled *bool \`json:"deposit_reduced_enabled"\``、`DepositReduced *float64 \`json:"deposit_reduced"\``。
- 循环前请求级校验块（顺序固定：`true` 缺金额 → 负值 → 越过请求内 `deposit`），错误体 `{"code":40002,"message":"<中文点名字段>"}` + `http.StatusBadRequest`。
- 循环内逐项：短路 `false`；否则 `reduced != nil` 时按 D3 解析基准（请求内 `deposit` → 库内 `instrument.Deposit` → NULL 判 `deposit_not_configured`），越界判 `invalid_deposit_reduced`，通过则 `updates["deposit_reduced"] = models.ToCentsPtr(item.DepositReduced)`。
- **修正 `no_fields` 守卫**：`if reason == "" && len(updates) == 0 && len(pricingFields) == 0 { reason = "no_fields" }`（只写列的差额押金不得被判 `no_fields`；只有 `overdue_daily_fee`/只有 `overrides` 的旧行为不变）。
- B3（防御性）：`updates["pricing"]` 仅在 `len(pricingFields) > 0` 时写；`updates["pricing_overrides"]` 仅在 `len(overrideKeys) > 0` 时写（reduced-only 条不再产生 `- ARRAY[]::text[]` 与空 `pricing` 重写；现有三字段路径行为不变，因为此时两集合必然非空）。
- 响应结构（`updated` / `failed[]`）不变；不写 `pricing` 镜像、不删 override 键（事实 2）。

B2. 新增 `backend/handlers/instrument_batch_pricing_reduced_2711_test.go`（table-driven，`testutil.SetDB` + `testutil.TestActor` 既有装配），三组用例：

- A 写入语义：`reduced=1000`+`deposit=2000` → 列 100000/200000；`reduced=0`（全额 0）→ 0；缺省 → 旧值 30000 不变；`enabled=false`+`reduced=9999` → 旧值 30000 不变。
- B 请求级 400 三例（`true` 缺金额 / 负值 / 越过请求内 `deposit`），每例断言 `updated==0` 且目标行**无变化**。
- C 逐项失败：库内 `deposit=1000` 而 `reduced=1500` → `invalid_deposit_reduced` 且该行不变、同批另一条 `updated`；库内 `deposit=NULL` → `deposit_not_configured` 且不写入；reduced-only 条 → `updated=1`（证明 `no_fields` 守卫修正）。
- 每个用例 `fmt.Printf("R1 <TOKEN>=<value>\n")` 输出 token 行，供 `scripts/verify-2711.sh r1` grep。

#### F — 前端

F1. `frontend-pc/src/utils/batchPricing.js`（唯一语义 owner）：

- `BATCH_PRICE_FIELDS` 第 4 项：`{ key: 'deposit_reduced', label: '差额押金', unit: '元', dependsOn: 'deposit', indent: 24 }`；第 3 项 `deposit` 的 label 改为 `押金（全额）`（与 Issue 文案、`ui.md` 用词一致）。
- 新增 `isBatchPricingFieldEditable(values, field)`：无 `dependsOn` → `true`；有 → `!!values?.[field.dependsOn]?.enabled`（开关 disabled 的唯一出口）。
- 新增 `dependentFieldKeys(fieldKey)`：返回全部 `dependsOn === fieldKey` 的 key（父开关关闭时复位子项）。
- `buildBatchPricingPayload` 增（文案见 D5，与后端**前缀逐字一致**）：
  - 子项启用但父未启用 → `差额押金需先开启押金（全额）`；
  - `deposit_reduced < 0` → `差额押金不能为负数`；
  - 同时启用 `deposit` 与 `deposit_reduced` 且 `reduced > deposit` → `差额押金不能大于全额押金`；
  - 允许 `0`；启用时写 `{ deposit_reduced_enabled: true, deposit_reduced: <n> }`，未启用时不带这两个键。
- `emptyBatchPricingValues` / `batchPricingFeedback` / `batchStatusFeedback` 行为不变（新项默认 `enabled:false`，不进入 `items[]`）。

F2. 新增 `frontend-pc/src/components/BatchPricingFields.jsx`（依赖态/缩进/提示文案唯一 owner）：

- 渲染 info `Alert`（文案：「勾选要修改的项并填写金额；未勾选的项不会被改动。日租金/逾期日租金须大于 0，押金可为 0（显式零押金）。差额押金须先开启押金（全额），且不得大于全额押金。」）+ `BATCH_PRICE_FIELDS.map(...)`（结构逐字沿用现有两页，避免视觉回归）；
- 行容器 `paddingLeft: field.indent || 0`；
- 开关 `disabled={!isBatchPricingFieldEditable(getFieldValue([]), field)}`；父开关 `onChange` 在关闭时对 `dependentFieldKeys(field.key)` 逐个 `form.setFieldValue([key,'enabled'], false)`；
- 输入框 `disabled={!getFieldValue([field.key,'enabled'])}`（沿用）。

F3. `frontend-pc/src/pages/InstrumentStock.jsx`、`frontend-pc/src/pages/admin/instrument/List.jsx`：删除各自内联 `BATCH_PRICE_FIELDS.map` 块与 info `Alert`，改为 `<BatchPricingFields form={...} />`；清理不再使用的 import（`InputNumber`/`Switch` 若仅此处使用一并清理，由 lint 判定）。提交/刷新逻辑（`buildBatchPricingPayload` → `pricingApi.batchSetPricing` → `batchPricingFeedback` → `loadData()`/`fetchInstruments()`）不改（D7）。

F4. 测试：
- `frontend-pc/tests/batchPricingToggles.test.mjs`：字段清单 3→4（翻转清单 #3）。
- `frontend-pc/tests/batchPricing.test.mjs`：字段清单 3→4 + 标题改写（#1）、`押金（全额）不能为负数`（#2）；其余 payload 用例（只提交开启项 / 全关拒绝 / 押金 0 合法 / 非数字拒绝 / 反馈）**保持有效不动**。
- 新增 `frontend-pc/tests/batchPricingFields.test.mjs`：依赖态、缩进规格（`indent===24`）、父关闭复位、越界/负值/依赖未开、零值、未启用不带键、字段清单=4、朴素实现对照（无依赖/无上界 → 必须与真实实现可区分）。

#### D — 文档

D1. `docs/spec/api/api.md` §5.6.2：请求体补两字段；判定矩阵（含优先级与「false = 不改」）；上界解析顺序；请求级 `400/40002` vs 逐项 `failed[]` 分工；`failed[]` reason 全集补 `invalid_deposit_reduced` / `deposit_not_configured`；删除 `:1853` 的「三个显式字段」；`:1891` 历史句**保留**并追加「（#2711 起为四项，差额押金视觉缩进从属于押金（全额））」。

D2. `docs/spec/ui/ui.md` §2.20.1：新增「批量设价弹窗」小节——四行布局、`差额押金` 缩进 24px（值来自 `BATCH_PRICE_FIELDS[].indent`）、依赖全额押金开关（未开 disabled、父关闭自动复位）、可留空（未开 = 不改）、校验文案；两页共用 `frontend-pc/src/components/BatchPricingFields.jsx`。

### 既有断言翻转清单（强制）

| # | 文件:行 | 旧断言 | 新断言 | 理由 |
|---|---|---|---|---|
| 1 | `frontend-pc/tests/batchPricing.test.mjs:21-27` | `BATCH_PRICE_FIELDS` keys `deepEqual` `['base_daily_rate','overdue_daily_fee','deposit']`，标题「…与后端三项显式字段同源…」 | keys `deepEqual` 含第 4 项 `deposit_reduced`；标题改为「…与后端四项显式字段同源…」 | F1 增加第 4 项（Issue 需求 1） |
| 2 | `frontend-pc/tests/batchPricing.test.mjs:93` | `assert.equal(..., '押金不能为负数')` | `assert.equal(..., '押金（全额）不能为负数')` | F1 把 `deposit` label 改为「押金（全额）」（Issue 用词 + ui.md） |
| 3 | `frontend-pc/tests/batchPricingToggles.test.mjs:17-23` | 同上三项 `deepEqual`，标题「field list is exactly the three backend fields」 | 四项清单，标题改写为 four | 同 #1 |
| 4 | `scripts/verify-2519.sh:255-266` | `[ "${FIELDS_CONST:-0}" = "3" ]` + `require_tokens 'FIELDS_CONST=3'` | `[ "${FIELDS_CONST:-0}" -ge 3 ]` + 新增 `LEGACY_FIELDS_PRESENT=3`（三支旧键 `base_daily_rate`/`overdue_daily_fee`/`deposit` 均在常量块中）+ `require_tokens 'LEGACY_SELECTORS=0' 'LEGACY_FIELDS_PRESENT=3'` | #2711 后字段集是 #2519 集合的**超集**；`=3` 是历史时刻快照，改为「≥3 且三支旧键未丢」比原断言更强，且不冻结为不可执行的死断言（AGENTS.md §语义变更 rule 3） |

**保持不动的相关断言（显式裁定，防「静默通过」）**：
- `batchPricing.test.mjs` 其余用例（只提交开启项 / 三项全开 / 全关拒绝 / 空选择 / 日租金&押金边界 / 设价反馈 / 状态反馈）：**保持**，新项默认关闭不进入 `items[]`。
- `batchPricingToggles.test.mjs` 其余用例：**保持**。
- `scripts/verify-2514.sh`：**保持并冻结**为 #2514 历史样本（本单 base 已红，与 #2711 无关，见 Out of Scope）。
- `backend/handlers/instrument_batch_2519_test.go` / `pricing_overdue_2315_test.go` / `instrument_leftovers_scope_2276_test.go`：**保持**（B3 对三字段路径是等价的）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端写入语义 + 请求级/逐项校验 + `no_fields` 守卫 + B3 | `backend/handlers/pricing.go`、`backend/handlers/instrument_batch_pricing_reduced_2711_test.go` | `bash scripts/verify-2711.sh r1` | 写入（含零值）/ 缺省 / `false` 短路 / 请求级越界 / 逐项越界 / 库内 deposit 为 NULL / reduced-only | 后端 | 列按元→分写入；缺省与 `false` 不改；请求级越界 400/40002 且整批零写入；逐项越界进 `failed[]` 且其它条生效；NULL → `deposit_not_configured`；reduced-only 不落 `no_fields` | R1 |
| R2 前端依赖态/缩进/提交体 + 三份 test 文件一次运行 + 文案对齐 | `frontend-pc/src/utils/batchPricing.js`、`frontend-pc/tests/batchPricingFields.test.mjs`、`frontend-pc/tests/batchPricingToggles.test.mjs`、`frontend-pc/tests/batchPricing.test.mjs` | `bash scripts/verify-2711.sh r2` | 未开全额押金 / 开启全额押金 / 父关闭复位 / 越界 / 负值 / 零值 / 缺省 / 字段清单 / 朴素实现对照 | PC | 子项仅在父项开启时可编辑；父关闭自动复位；越界/负值/依赖未开给出与后端前缀逐字一致的中文；零值可提交并带 `deposit_reduced_enabled=true`；未启用不带键；字段清单恰为四项；三份 test 一次 `node --test` 全绿 | R2 |
| R3 两页共用同一渲染 owner + PC 构建/静态门 | `frontend-pc/src/components/BatchPricingFields.jsx`、`frontend-pc/src/pages/InstrumentStock.jsx`、`frontend-pc/src/pages/admin/instrument/List.jsx` | `bash scripts/verify-2711.sh r3` | 修后工作树 | PC | 两页各 1 处 `<BatchPricingFields`、2 处 import、0 处内联 `BATCH_PRICE_FIELDS.map`、0 处重复 info `Alert`；字段规格含 `dependsOn`/`indent`；`npm run build` 与 ESLint（0 `no-undef`）静态结构断言 + 构建均通过 | R3 |
| R4 契约文档同步（api/ui，含历史句追加） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2711.sh r4` | 修后文档 | 文档 | api.md 含两字段、`false`=不改、上界解析顺序、请求级/逐项分工、两个新 reason、`:1891` 追加「#2711 起为四项」；ui.md 含 24px 缩进与依赖态；「三个显式字段」为 0 | R4 |
| R5 他单证据脚本语义漂移已翻转且不重写冻结产物 | `scripts/verify-2519.sh` | `bash scripts/verify-2711.sh r5` | 修后工作树 | 证据工具 | r10 在当前树 PASS（`FIELDS_CONST>=3` + 三支旧键在）；`docs/evidence/2519/` 工作树无改动（不重写 #2519 冻结产物） | R5 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | `testutil` 种子：3 个乐器（`deposit=2000 元` / `deposit=0` / `deposit=NULL`），各预置旧 `deposit_reduced=300 元`；每例独立事务 | `bash scripts/verify-2711.sh r1` | `docs/evidence/2711/R1-backend.txt` | `REDUCED_COL=100000`、`FULL_COL=200000`、`ZERO_COL=0`、`ABSENT_UNCHANGED=30000`、`DISABLED_UNCHANGED=30000`、`EXCEED_STATUS=400`、`EXCEED_CODE=40002`、`EXCEED_MSG_PREFIX=1`、`EXCEED_MSG_FIELD=1`、`EXCEED_DB_UNCHANGED=1`、`NEGATIVE_STATUS=400`、`NEGATIVE_MSG_PREFIX=1`、`TRUE_WITHOUT_VALUE_STATUS=400`、`TRUE_WITHOUT_VALUE_MSG_PREFIX=1`、`PER_ITEM_EXCEED_REASON=invalid_deposit_reduced`、`PER_ITEM_EXCEED_DB_UNCHANGED=1`、`PER_ITEM_OTHER_UPDATED=1`、`DEPOSIT_NOT_CONFIGURED_REASON=deposit_not_configured`、`REDUCED_ONLY_UPDATED=1`、`GO_TEST_EXIT=0` | 越界/负值放行或写入 → FAIL；缺省或 `false` 被当清空（300 元变 NULL）→ FAIL；reduced-only 被判 `no_fields` → FAIL；库内 NULL 时放行写入 → FAIL；错误文案不含中文字段名 → FAIL |
| R2 | `emptyBatchPricingValues()` 扩展的 8 组 fixture（依赖未开/开启/父关闭复位/越界/负值/零值/未启用/字段规格）+ 朴素实现（无依赖、无上界）对照；`node --test` 覆盖三份 test 文件 | `bash scripts/verify-2711.sh r2` | `docs/evidence/2711/R2-frontend-logic.txt` | `NODE_TEST_EXIT=0`、`TESTS_PASS_MIN=20`、`OK_DEP_STATE=1`、`OK_DEP_ON_EDITABLE=1`、`OK_INDENT=1`、`OK_DEP_OFF_RESET=1`、`OK_EXCEED=1`、`OK_NEGATIVE=1`、`OK_REQUIRES_DEPOSIT=1`、`OK_ABSENT=1`、`OK_ZERO=1`、`OK_FIELD_LIST=4`、`OK_DEPOSIT_LABEL=1`、`MSG_ALIGNED=3`、`NAIVE_LEAK=1` | 依赖未开仍可编辑/可提交 → FAIL；越界或负值通过 → FAIL；未启用却携带 `deposit_reduced` → FAIL；字段清单仍为三项（旧断言未翻转）→ FAIL；`押金` 精确串未翻转 → FAIL；朴素实现与真实实现不可区分 → FAIL |
| R3 | 修后工作树（`frontend-pc/node_modules` 就绪） | `bash scripts/verify-2711.sh r3` | `docs/evidence/2711/R3-wiring-build.txt` | `STOCK_USES_COMPONENT=1`、`LIST_USES_COMPONENT=1`、`COMPONENT_IMPORTS=2`、`DUPLICATE_FIELD_LOOP=0`、`DUPLICATE_INFO_ALERT=0`、`FIELD_SPEC_DEPENDS_ON=1`、`FIELD_SPEC_INDENT=1`、`PC_BUILD_EXIT=0`、`LINT_EXIT=0`、`LINT_NO_UNDEF=0` | 任一页仍内联渲染循环或重复 `Alert` → FAIL；规格缺 `dependsOn`/`indent` → FAIL；构建或 ESLint 非 0/出现 `no-undef` → FAIL |
| R4 | 修后 `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2711.sh r4` | `docs/evidence/2711/R4-docs.txt` | `API_HAS_REDUCED_FIELDS=1`、`API_HAS_REDUCED_NOOP=1`、`API_HAS_REDUCED_BOUNDS=1`、`API_HAS_PER_ITEM_REASONS=1`、`API_HAS_2711_HISTORY=1`、`UI_HAS_DEPENDENCY=1`、`UI_HAS_INDENT=1`、`STALE_THREE_FIELDS=0` | 仍写「三个显式字段」→ FAIL；未写 `false`=不改/上界顺序/新 reason → FAIL；`:1891` 未追加 #2711 子句 → FAIL；ui.md 缺缩进或依赖态 → FAIL |
| R5 | 修后工作树 + `OUT_DIR` 指向 `tmp/harness-2519`（不落 `docs/evidence/2519/`） | `bash scripts/verify-2711.sh r5` | `docs/evidence/2711/R5-legacy-harness.txt` | `HARNESS_R10_EXIT=0`、`HARNESS_R10_LEGACY_SELECTORS=0`、`HARNESS_R10_LEGACY_FIELDS=3`、`HARNESS_2519_ARTIFACT_UNTOUCHED=1` | r10 在当前树仍要求 `FIELDS_CONST=3` → FAIL；旧三支字段键丢失 → FAIL；`docs/evidence/2519/` 被改写 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2711.sh r1 > docs/evidence/2711/R1-backend.txt` | `docs/evidence/2711/R1-backend.txt` | exit 0 且含 `REDUCED_COL=100000` `FULL_COL=200000` `ZERO_COL=0` `ABSENT_UNCHANGED=30000` `DISABLED_UNCHANGED=30000` `EXCEED_STATUS=400` `EXCEED_CODE=40002` `EXCEED_MSG_PREFIX=1` `EXCEED_MSG_FIELD=1` `EXCEED_DB_UNCHANGED=1` `NEGATIVE_STATUS=400` `NEGATIVE_MSG_PREFIX=1` `TRUE_WITHOUT_VALUE_STATUS=400` `TRUE_WITHOUT_VALUE_MSG_PREFIX=1` `PER_ITEM_EXCEED_REASON=invalid_deposit_reduced` `PER_ITEM_EXCEED_DB_UNCHANGED=1` `PER_ITEM_OTHER_UPDATED=1` `DEPOSIT_NOT_CONFIGURED_REASON=deposit_not_configured` `REDUCED_ONLY_UPDATED=1` `GO_TEST_EXIT=0` | PASS（20 项 token 全为期望值） | 越界/负值放行或写入、缺省或 `false` 被清空、reduced-only 判 `no_fields`、库内 NULL 仍写入 → FAIL | dev |
| R2 | `bash scripts/verify-2711.sh r2 > docs/evidence/2711/R2-frontend-logic.txt` | `docs/evidence/2711/R2-frontend-logic.txt` | exit 0 且含 `NODE_TEST_EXIT=0` `TESTS_PASS_MIN=20` `OK_DEP_STATE=1` `OK_DEP_ON_EDITABLE=1` `OK_INDENT=1` `OK_DEP_OFF_RESET=1` `OK_EXCEED=1` `OK_NEGATIVE=1` `OK_REQUIRES_DEPOSIT=1` `OK_ABSENT=1` `OK_ZERO=1` `OK_FIELD_LIST=4` `OK_DEPOSIT_LABEL=1` `MSG_ALIGNED=3` `NAIVE_LEAK=1` | PASS（15 项 token 全为期望值） | 依赖态可绕过、越界/负值通过、未启用却提交、字段清单仍三项、`押金` 精确串未翻转、朴素实现不可区分 → FAIL | dev |
| R3 | `bash scripts/verify-2711.sh r3 > docs/evidence/2711/R3-wiring-build.txt` | `docs/evidence/2711/R3-wiring-build.txt` | exit 0 且含 `STOCK_USES_COMPONENT=1` `LIST_USES_COMPONENT=1` `COMPONENT_IMPORTS=2` `DUPLICATE_FIELD_LOOP=0` `DUPLICATE_INFO_ALERT=0` `FIELD_SPEC_DEPENDS_ON=1` `FIELD_SPEC_INDENT=1` `PC_BUILD_EXIT=0` `LINT_EXIT=0` `LINT_NO_UNDEF=0` | PASS（10 项 token 全为期望值） | 内联循环/重复 Alert 残留、规格缺依赖或缩进、构建或 ESLint 非 0、`no-undef` 非 0 → FAIL | dev |
| R4 | `bash scripts/verify-2711.sh r4 > docs/evidence/2711/R4-docs.txt` | `docs/evidence/2711/R4-docs.txt` | exit 0 且含 `API_HAS_REDUCED_FIELDS=1` `API_HAS_REDUCED_NOOP=1` `API_HAS_REDUCED_BOUNDS=1` `API_HAS_PER_ITEM_REASONS=1` `API_HAS_2711_HISTORY=1` `UI_HAS_DEPENDENCY=1` `UI_HAS_INDENT=1` `STALE_THREE_FIELDS=0` | PASS（8 项 token 全为期望值） | 过时措辞残留、缺语义/解析顺序/reason、历史句未追加、ui.md 缺依赖或缩进 → FAIL | dev |
| R5 | `bash scripts/verify-2711.sh r5 > docs/evidence/2711/R5-legacy-harness.txt` | `docs/evidence/2711/R5-legacy-harness.txt` | exit 0 且含 `HARNESS_R10_EXIT=0` `HARNESS_R10_LEGACY_SELECTORS=0` `HARNESS_R10_LEGACY_FIELDS=3` `HARNESS_2519_ARTIFACT_UNTOUCHED=1` | PASS（4 项 token 全为期望值） | r10 仍要求 `FIELDS_CONST=3`、旧键丢失、`docs/evidence/2519/` 被改写 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2711.sh`（`r1`–`r5`；沿用 `scripts/verify-2519.sh` 结构：首行 provenance、重命令经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`FIX_REF` 可覆盖锚点）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2711)"`）。
- r1 使用 `backend/testutil` 的既有 Postgres 测试库装配（`POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB`，与 `verify-2519.sh` 同源），重命令经 `heavy-run.sh`；r3 的 `npm run build` / `npx eslint` 同样经 `heavy-run.sh`。
- r5 **只**以 `OUT_DIR=<repo>/tmp/harness-2519` 调用 `scripts/verify-2519.sh r10`，禁止写入 `docs/evidence/2519/`（该目录是 #2519 的冻结证据）。
- 逐条清单（全部位于 `docs/evidence/2711/`）：
  - `docs/evidence/2711/plan.md`
  - `docs/evidence/2711/R1-backend.txt`
  - `docs/evidence/2711/R2-frontend-logic.txt`
  - `docs/evidence/2711/R3-wiring-build.txt`
  - `docs/evidence/2711/R4-docs.txt`
  - `docs/evidence/2711/R5-legacy-harness.txt`
  - `docs/evidence/2711/evidence.json`
  - `docs/evidence/2711/pre-ready-2711.json`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2711 --summary-file tmp/pre-ready-2711-summary.md --changed-files tmp/pre-ready-2711-changed.txt --evidence-file docs/evidence/2711/evidence.json --report docs/evidence/2711/pre-ready-2711.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 差额押金写路径与校验基线 = `backend/handlers/instrument.go:703-720`（单条 PUT，元入参）+ `backend/models/models.go:109`（列，分存储）；
  - 批量契约现状 = `backend/handlers/pricing.go:217-338`（含 `no_fields` 守卫 `:301-303`）；
  - 列表读路径 = `pricing.go:344-360`（`pricingResponseWithInstrument`）+ `docs/spec/ui/ui.md:1620`（列文案口径）；
  - 前端单点 = `frontend-pc/src/utils/batchPricing.js`（#2519 D2：两页只消费它）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - `grep -c "deposit_reduced" backend/handlers/pricing.go` → 修前 **0**，修后 ≥1；
  - `grep -c "deposit_reduced" frontend-pc/src/utils/batchPricing.js` → 修前 **0**；
  - `grep -c "BATCH_PRICE_FIELDS.map" frontend-pc/src/pages/InstrumentStock.jsx frontend-pc/src/pages/admin/instrument/List.jsx` → 修前各 **1**，修后 **0**；
  - `grep -c "三个显式字段" docs/spec/api/api.md` → 修前 **1**，修后 **0**；
  - `grep -n "len(pricingFields) == 0" backend/handlers/pricing.go` → 修前存在，修后为 `len(updates) == 0 && len(pricingFields) == 0`；
  - `grep -n "FIELDS_CONST" scripts/verify-2519.sh` → 修前要求 `=3`，修后 `>=3` + `LEGACY_FIELDS_PRESENT=3`。
- **损坏输入拒绝规则（R1 必须覆盖）**：
  - `deposit_reduced` 为字符串/布尔 → gin 绑定失败 `40001`（既有 bindmsg 路径，不新增分支）；
  - `deposit_reduced_enabled=true` 且 `deposit_reduced` 缺省 → 请求级 `400/40002`，**整批零写入**；
  - `deposit_reduced < 0`（未显式 `false`）→ 请求级 `400/40002`；
  - 库内 `instruments.deposit` 为 `null` 且请求未带 `deposit` → 该条 `failed[]{reason:"deposit_not_configured"}`，**不得**按 0 处理。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无浏览器/组件测试运行器（`package.json` 仅 `dev/build/lint/preview`）→ R2 的「依赖态/缩进/提交体」证据是**纯函数运行时单测**，R3 的 UI 接线是**静态结构断言 + 构建**（`evidence_type: static` + Owner 豁免，见 D6）；真实浏览器点击表现由 `/review` 人工核对；
  - 静态探针只看「两页是否消费同一组件」，不证明视觉缩进像素——缩进值由 R2 的规格断言（`indent===24`）与 R3 的组件源码断言共同覆盖；
  - R1 依赖本机 Postgres 测试库（`127.0.0.1:15433`）；缺失 → `INFRA-BLOCKED`（exit 2），不得伪造证据；
  - 全量后端回归不在本单（由 pre-ready P5 baseline 差分与批次 gate 承担）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | 差额押金 = `instruments.deposit_reduced` 单列（分），无 JSONB 镜像、无 override 键；`NULL` = 未配置、`0` = 显式零差额 | 本计划锁定（事实 2/6） |
| D2 | 批量 `deposit_reduced_enabled=false` = **不改**（不清空），与单条 PUT 的 false=清空**刻意不同** | 本计划锁定 |
| D3 | 上界基准解析顺序：请求内 `deposit`（请求级 400） → 库内 `instruments.deposit`（逐项 `failed[]`） → 库内 NULL（`deposit_not_configured`）；禁止把 NULL 当 0；比较在**分**上进行 | 本计划锁定 |
| D4 | 前端「依赖态 + 缩进 + 提示文案 + 提交体校验」只有一个 owner：`batchPricing.js`（纯函数）+ `BatchPricingFields.jsx`（渲染）；两页只消费 | 本计划锁定 |
| D5 | 错误文案（**前端与后端前缀逐字一致**，后端在括号内补字段名）：`差额押金必须填写金额` / `差额押金不能为负数` / `差额押金不能大于全额押金`；「不能大于」沿用产品既有文案（`frontend-pc/src/pages/admin/instrument/Detail.jsx:507`），不新造「不能超过」 | 本计划锁定 |
| D6 | R2/R3 的 UI 语义证据 = 纯函数运行时单测 + 源码结构断言（`evidence_type: static`，**Owner 豁免**沿用 #2519/#2700 前端静态证据惯例）；真实浏览器表现由 `/review` 携带截图核对 | Architect 批准（Owner 豁免） |
| D7 | 列表刷新沿用既有 `loadData()` / `fetchInstruments()`（列表 API 已返回 `deposit_reduced`）；不新增前端局部 patch、不改读路径 | 本计划锁定 |
| D8 | 缩进固定 24px，值定义在 `BATCH_PRICE_FIELDS[].indent`（单一 owner），组件只消费；不调整弹窗宽度、不重排既有三行 | 本计划锁定 |
| D9 | 不在本单处理 #2710（批量设价入口角色门控）、「清空差额押金」、周租/月租运算 | 本计划锁定 |
| D10 | **Architect 批准**改动 `scripts/verify-2519.sh` r10：由 `FIELDS_CONST=3` 改为 `>=3` + `LEGACY_FIELDS_PRESENT=3`（严格更强，非放宽）；该脚本属已关闭 Issue 的冻结证据工具，本单只翻转与 #2711 语义冲突的断言，禁止改写其产物 `docs/evidence/2519/`；任何进一步放宽须另立 Issue | Architect 批准 |
| D11 | 判定优先级：`deposit_reduced_enabled == false` 短路优先于所有 `deposit_reduced` 校验（含负值/越界），消除判定表歧义 | 本计划锁定 |
| D12 | `docs/spec/api/api.md:1891` 保留 #2514/#2519 历史叙述，仅追加 `#2711 起为四项` 子句；不改写历史 | 本计划锁定 |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | build | Go 定向单测（`testutil` + Postgres 测试库，经 heavy-run 取锁） |
| R2 | static | 纯函数运行时单测（`node --test`，Owner 豁免见 D6） |
| R3 | build | PC 构建 + ESLint + 两页接线静态结构断言（Owner 豁免见 D6） |
| R4 | doc | 两份核心文档的结构断言 |
| R5 | static | 他单证据脚本的静态一致性与产物不可变断言 |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §5.6.2 写「三个显式字段」，无 `deposit_reduced*`、无 `invalid_deposit_reduced` / `deposit_not_configured`；`:1891` 历史句止于 #2519 | 请求体补两字段；补判定矩阵（含优先级与 `false`=不改）；补上界解析顺序与「请求级 400 vs 逐项 `failed[]`」分工；`failed[]` reason 全集补两项；删除「三个显式字段」；`:1891` 追加「#2711 起为四项」 | 契约新增字段与校验分支，文档必须为唯一权威 |
| `docs/spec/ui/ui.md` | §2.20.1 无批量设价弹窗层级描述 | 新增「批量设价弹窗」小节：四行/差额押金缩进 24px/依赖全额押金（未开 disabled、父关闭自动复位）/可留空/校验文案；注明两页共用 `BatchPricingFields` | 交互层级与依赖态是本单交付物，缺文档会再次分叉 |

### Out of Scope

- 「清空差额押金」（批量 `enabled=false` 语义仍为「不改」；如需清空须另立 Issue 并同时定义前端「清除」入口，D2）。
- #2710（批量设价入口的角色门控，独立问题）。
- 周租 / 月租 / `increase` / `decrease` / `multiply` 运算（模型无字段，`docs/spec/api/api.md:1883-1885` 已列为已知边界）。
- 单条编辑页 / 乐器表单（已支持 `deposit_reduced_enabled`，`Detail.jsx:493-515`、`Form.jsx:1337-1345`）。
- H5 / 小程序端（本单只涉及 PC 后台；移动端无批量设价入口）。
- 列表列口径 / 读路径改造（已由 #2528/#2537 完成）。
- `scripts/verify-2514.sh`（probe 锚定 #2519 之前的三段式 payload，**本单 base 已红**，属 #2514 历史样本，不修、不重跑；如需复活另立 Issue）。
- 全量后端回归套件（由 pre-ready P5 baseline 差分与批次 gate 承担）。

### Dependencies

- 无

### Workload

- Size: L
- Basis: 13 个实现/文档/工具文件（后端 1+1、前端 1 纯函数+1 新组件+2 页+1 新测试+2 翻转测试、2 份核心文档、2 个证据脚本）+ 5 条证据行 + 1 gate 报告；含 API 契约变更
- Confidence: high

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 批量设价弹窗缺「差额押金」，单据层已支持 → 只能逐个进详情页设置 | 事实 1/3/9 |
| 2 | 触发条件（trigger） | 商户对多台乐器批量设置「差额押金」档位（会员/学生优惠押金） | Issue 需求段 |
| 3 | 根因（root cause） | 批量端点只定义三个字段（`:226-236`），前端字段规格只有三项（`batchPricing.js:15-19`）→ 能力缺口 | 事实 3/5 |
| 4 | 测试盲点 | 现有用例只断言三项字段列表与三字段 payload；**没有任何用例覆盖「只写列字段」的 `no_fields` 守卫**，也没有用例锁住「父依赖未开」的 UI 态 | 事实 10/11；`instrument_batch_2519_test.go` |
| 5 | 同类路径（same class） | 单条 Create/Update 已有 `deposit_reduced` 分支；批量端点之外无第三处写路径（`grep -rn DepositReduced backend` 仅 `instrument.go` 写、`pricing.go` 读） | 事实 1/2 |
| 6 | 修复层（fix layer） | 后端端点补字段 + 守卫修正 + B3 防御；前端补规格/纯函数/共享组件；不改模型、不改读路径 | 变更点 B/F |
| 7 | 红绿实证（red-green） | R1 修前 `grep -c deposit_reduced backend/handlers/pricing.go` = 0（字段被 gin 忽略 → 永不写入）；R2 修前字段列表 = 3、无依赖态；R3 修前两页内联循环 = 2；R4 修前「三个显式字段」= 1；R5 修前 r10 要求 `=3`（加第 4 项即红） | R1–R5 负例列 |
| 8 | 防复发（prevention） | 依赖态/缩进收敛到单一 owner（D4），两页不再复制渲染；`no_fields` 守卫同时看 `updates` 与 `pricingFields`；字段清单/文案/他单脚本三处既有断言同批翻转（翻转清单 1–4） | R2 `OK_FIELD_LIST=4`；R3 `DUPLICATE_FIELD_LOOP=0`；R5 |
| 9 | 诊断可见性 | 越界/负值/缺金额均返回中文点名字段，前端给出前缀一致提示，不出现「批量修改价格失败」这类无信息兜底 | D5；R1/R2 `MSG_ALIGNED=3` |
| 10 | 部署顺序 | 无迁移、无 DDL、无环境变量（列早已存在）→ 后端与 PC 同包发布即可 | 事实 2 |

### Files（变更文件清单）

- `backend/handlers/pricing.go`
- `backend/handlers/instrument_batch_pricing_reduced_2711_test.go`
- `frontend-pc/src/utils/batchPricing.js`
- `frontend-pc/src/components/BatchPricingFields.jsx`
- `frontend-pc/src/pages/InstrumentStock.jsx`
- `frontend-pc/src/pages/admin/instrument/List.jsx`
- `frontend-pc/tests/batchPricingFields.test.mjs`
- `frontend-pc/tests/batchPricingToggles.test.mjs`
- `frontend-pc/tests/batchPricing.test.mjs`
- `scripts/verify-2711.sh`
- `scripts/verify-2519.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2711/plan.md`
- `docs/evidence/2711/R1-backend.txt`
- `docs/evidence/2711/R2-frontend-logic.txt`
- `docs/evidence/2711/R3-wiring-build.txt`
- `docs/evidence/2711/R4-docs.txt`
- `docs/evidence/2711/R5-legacy-harness.txt`
- `docs/evidence/2711/evidence.json`
- `docs/evidence/2711/pre-ready-2711.json`

Model: DeepSeek V4.1 Flash 1017


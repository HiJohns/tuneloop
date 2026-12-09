## Accepted Plan (Rev 1)

Issue: #3204 — [Follow-up] PC 顾客端乐器浏览筛选/搜索参数契约对齐 + 详情「确认租赁」按后端档位报价
Checks-Index: v1
Tags: code:go, code:js, api-contract, doc, ui
[Core Update Required]

> **Analyze 上下文（light 节点，只读）**
>
> `bash scripts/select-checks.sh --tags "code:go,code:js,api-contract,doc,ui" --files "backend/handlers/user_rental.go backend/handlers/user_instruments_3204_test.go frontend-pc/src/pages/InstrumentDetailUser.jsx frontend-pc/tests/instrumentQuote-3204.test.mjs docs/spec/api/api.md docs/spec/ui/ui.md scripts/verify-3204.sh" --list`
> → `light-heavy`、`verification-matrix`、`plan-completeness`（3 baseline）、`api-path-check`、`contract-check`（2 触发）。
> `WARN:CHECK_CAP dropped=external-api-check.md,enum-validation.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md`（无 `WARN:CHECK_UNKNOWN_TAG`）。
> 未选中模块按「内联最小步骤」执行并显式记录：
> - `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：见 §2.2 角色×状态控件沙盘 + L6 源码接线断言「PC 端不再存在本地计价公式」）；
> - `SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：`frontend-pc` 无组件测试运行器 → L6 走 `evidence_type: static` + Owner 豁免（D6）；真实浏览器复验归部署侧 D9）；
> - `SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：见 `## Core Update`，逐文档列目标/现状/改动/原因）；
> - `SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：L6 断言报价失败时不回落本地公式、不静默展示旧数，而是阻塞提交并给可行动提示）。
>
> 本轮未执行 `go build/test`、`npm build/lint`、`pre-ready`，未创建 worktree。

## 0. 现状核对（只读扫描 origin/develop @ `c4efa1967`）

| # | 能力 | 现状（代码为据） | 判定 |
|---|---|---|---|
| 1 | 列表「级别」筛选 | 前端发 `level_id`（`frontend-pc/src/pages/InstrumentListUser.jsx:45`）；后端只读 `c.Query("level")`（`backend/handlers/user_rental.go:157`）并用 `level_id = ?` 比对（`:175`）→ 参数名不匹配，筛选静默失效 | 缺陷（finding ①）成立 |
| 2 | 列表「搜索」框 | 前端发 `search`（同文件 `:46`）；后端 `:155-179` 无 `search` 分支 → 输入任意关键词都返回全量 | 缺陷（finding ①）成立 |
| 3 | 可检索字段真相 | `models.Instrument` **没有** `brand`/`model` 列（`backend/models/models.go:92`、`:97` 注释「已删除 - 遗留字段」）；品牌/型号存放于 `instrument_properties`（`property_name ∈ {品牌,型号}`），既有 SQL 形态见 `backend/handlers/inventory.go:286-296`（#2316） | Issue 原文「sn/品牌/型号」需按真实数据模型落地（D2） |
| 4 | 详情确认框「总计」 | `frontend-pc/src/pages/InstrumentDetailUser.jsx:260`：`instrument.daily_rent * rentalDays` 前端自造公式，不按商户档位 | 缺陷（finding ②）成立 |
| 5 | 天数口径 | 同文件 `:51`：`endDate.setDate(start.getDate() + rentalDays)`；后端 `CalculateDays` 含结束日（`backend/services/daycalc.go:16-22`，#2339）→ 实收 `rentalDays + 1` 天，而弹窗写 `rentalDays` 天（off-by-one）；后端已支持服务端权威 `rent_days`（`backend/handlers/user_rental.go:409`、`:539-541`，#1762） | 与 finding ② 同一处金额分叉，必须同批修（D3） |
| 6 | 后端报价接口（已存在） | `POST /api/rental/calculate`（`backend/main.go:754`；实现 `user_rental.go:1608-1774`）返回 `tiers[]{days_min,days_max,days_in_tier,effective_rate,subtotal}`、`total_rent`、`deposit`、`shipping_fee`、`cash_to_pay`（分）；契约与不变量在 `docs/spec/api/api.md` §8.12（`sum(tiers[].subtotal)==total_rent`、`cash_to_pay==total_rent+deposit+shipping_fee`，#2414 D5） | 复用目标（不新增端点） |
| 7 | 下单实收口径 | `CreateOrder` 同源计价：`rentSubtotal = pricingBreakdown.TotalAmount`（档位逐段 `Rate = tiers[i].DailyRate`，`backend/services/rent_calculator.go:232-247`），`amount = 租金 + 押金`，**不含物流费**（`user_rental.go:626-628` #1621、`:639-700`、`:988-989`） | 「展示 = 实收」的对照基准 |
| 8 | 前端调用方现状 | 全仓 `grep -rn "rental/calculate" frontend-pc/src frontend-mobile/src` = **0 命中**；移动端 `frontend-mobile/src/pages/Checkout.jsx:697-703`、`:971-979` 的「合计 = 租金 ¥X + 押金 ¥Y」形态是 PC 应对齐的口径 | PC 将成为**唯一**调用点（D4） |
| 9 | 与 #3202 的关系 | #3202（`status:accepted`）只改**读价**（`ListInstruments`/`GetInstrument` 的 `daily_rent` 来源），其 Decision Lock D6 明确把「参数契约（`level_id`/`search`）+ PC 详情计价」留给本单 | 两组缺陷独立，但同函数/同文档 → 见 `## Dependencies` |
| 10 | 既有断言 | 本单**不翻转**任何 Go 断言：`backend/handlers/user_rental_test.go:22-84`（`TestListUserInstruments` 无筛选参数、无价格断言）与 `:118-119`（`daily_rent`/`deposit`）均不被本单改动；`scripts/verify-2414.sh` r7 的「前端无调用方」是 #2414 当时的历史观察，本单按 D4 显式翻转其语义（见 §3） | 语义变更显式登记 |

**结论**：Issue 正文的两组 finding 均成立且相互独立；后端参数契约（①）、前端档位报价与天数口径（②）须同批落地，否则「展示 = 实收」不成立。

## 1. Input Truth & Tool Preflight

**Source of truth（唯一权威）**

1. 端点注册表 = `backend/main.go`（`GET /api/user/instruments`、`GET /api/user/instruments/:id`、`POST /api/rental/calculate`、`POST /api/user/orders`、`GET /api/instruments/levels`）；handler 名不是端点。
2. 乐器可检索字段 = `backend/models/models.go:88-140`（`Instrument` 无 `brand`/`model` 列）+ `instrument_properties`（`property_name`/`value`），SQL 形态照抄 `backend/handlers/inventory.go:286-296`。
3. 计价口径 = `backend/services/pricing.go:236-320`（`CalculatePricing` 派生 tiers）+ `backend/services/rent_calculator.go:170-250`（`CalculatePricingBreakdown` 逐段 `Rate=tiers[i].DailyRate`）。
4. 天数口径 = `backend/services/daycalc.go`（`CalculateEndDate = start + days − 1`、`CalculateDays` 含结束日）。
5. 金额单位 = `docs/spec/api/api.md` §8.12（`total_rent`/`deposit`/`shipping_fee`/`subtotal` 为**分**；`effective_rate` 为**元/天**；`gift_points_max` 为元）。
6. 文档骨架 = `docs/spec/api/api.md` §六（6.1/6.2）、`docs/spec/ui/ui.md` §3.30/§3.31。

**开工基线复核**（任一不符 → `PRECONDITION_FAIL`，回 Architect 重出计划）

1. `grep -c "params.level_id" frontend-pc/src/pages/InstrumentListUser.jsx` = **1** 且 `grep -c "params.search"` = **1**；
2. `grep -c 'Query("search")' backend/handlers/user_rental.go` = **0**（`search` 尚未实现）；
3. `grep -c 'daily_rent \* rentalDays' frontend-pc/src/pages/InstrumentDetailUser.jsx` = **1**（旧公式仍在）；
4. `grep -rln "rental/calculate" frontend-pc/src frontend-mobile/src` 无输出（前端零调用方）；
5. `grep -n 'rent_days' backend/handlers/user_rental.go` 含 `:409`（结构体）与 `:539`（服务端重算）；
6. `git ls-files --error-unmatch backend/handlers/user_instruments_3204_test.go` 失败（新测试文件尚未存在）、且 `frontend-pc/tests/instrumentQuote-3204.test.mjs` 不存在。

**损坏输入拒绝规则（不得改断言收场）**

1. `level_id` 非 UUID：**fail-closed** 返回 HTTP 400 + `code=40002`（禁止静默忽略筛选、禁止 500）；若实现选择「忽略非法值」，L1 的 `L1_INVALID_LEVEL_SILENT_FILTER=0` 必红 → 回 Architect，不得改期望值；
2. `search` 为空白串（含全空格）：视为「未筛选」（`strings.TrimSpace` 后为空 → 不加条件）；
3. 报价接口失败/超时：前端**不得**回落 `daily_rent × rentalDays`、不得显示占位金额，必须阻塞提交（L6 断言）；
4. `POST /api/rental/calculate` 契约若已变化（缺 `tiers`/`total_rent`，或金额单位不再是分）→ 停手回 Architect（属另一处契约变更），不得在前端做单位猜测。

**工具盲区（显式登记）**

1. `frontend-pc` 无 jsdom / `@testing-library` / vitest（`frontend-pc/package.json` 仅 `dev/build/preview/lint`）→ UI 行只能给「源码接线断言 + 生产构建」，按 `evidence_type: static` + **Owner 豁免**（D6）处理，沿用 #2528/#2700/#2998 先例；
2. `go test` 需要外部测试库（`backend/handlers/testfixtures/db.go:107-138`：`database.LoadConfig()` + `TUNELOOP_TEST_DB` 等环境变量；不可达即 `t.Fatalf`，禁止 `TUNELOOP_TEST_ALLOW_SKIP=1` 假绿）；
3. `npm run build`（vite）与 `go test` 是重命令 → 必须经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁，单条命令粒度）；
4. 静态扫描无脚本可用（本单参数契约以真实 httptest 断言为准），无 AST/动态字符串盲区需要额外登记；真实浏览器点击归部署侧（D9）。

## 2. 变更设计（实现前锁定）

### 2.1 B1 后端：`ListInstruments` 参数契约（`backend/handlers/user_rental.go`）

1. **级别参数**：新增
   ```go
   levelParam := c.Query("level_id")
   if levelParam == "" { levelParam = c.Query("level") }   // 旧参数兼容
   ```
   - 非空时先 `uuid.Parse`；解析失败 → `c.JSON(400, gin.H{"code": 40002, "message": "级别筛选参数不合法"})` 并 `return`（fail-closed；不写库、不截断为全量）。
   - 合法时沿用既有 `query = query.Where("level_id = ?", levelParam)`；`level_id` 与 `level` 同时给出且不同 → 以 `level_id` 为准（文档写明）。
2. **搜索参数**：新增
   ```go
   search := strings.TrimSpace(c.Query("search"))
   if search != "" {
       like := "%" + search + "%"
       query = query.Where(`(sn ILIKE ?
           OR EXISTS (SELECT 1 FROM instrument_properties ip
                      WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?)
           OR EXISTS (SELECT 1 FROM instrument_properties ip
                      WHERE ip.instrument_id = instruments.id AND ip.property_name = ? AND ip.value ILIKE ?))`,
           like, "品牌", like, "型号", like)
   }
   ```
   - **整段 OR 必须包在一对括号内**：`tenant_id`/`stock_status`/`category_id`/`site_id` 作用域在外层 `Where`，未加括号的 `OR` 会把作用域短路成跨租户泄漏（L2 的 `L2_CROSS_TENANT_HITS=0` 就是这条负例）。
   - 不转义 `%`/`_` 通配符（与 `inventory.go:286-296`、`api.go:398` 同口径，D5）。
3. **不改**：`sort` 语义（`price` 排序表达式保持）、`distance`/`rating` 的 TODO、`daily_rent`/`deposit` 读价来源（#3202 领域）、响应字段集合。

### 2.2 B2 前端：PC 详情「确认租赁」按后端报价展示（`frontend-pc/src/pages/InstrumentDetailUser.jsx`）

**角色 × 状态 × 操作 × 控件沙盘（PC `/instruments/:id`）**

| 角色 | 状态 | 应看到 | 操作 | 控件（weapp 不涉及，PC 端） | 可见/可点判据 |
|---|---|---|---|---|---|
| 顾客 | 乐器 `available` | 日租/押金/档位分段明细 | 打开确认框 | 「立即租赁」`Button`（已存在，`:205-214`） | L6：按钮未禁用条件不变 |
| 顾客 | 确认框打开 / 切换 3/7/15/30 天 | 分段租金行 + 租金小计 + 押金 + 合计（租金+押金） | 查看报价 | `Modal` 内分段列表容器（`data-testid="rental-quote-tiers"`）+ 合计容器（`data-testid="rental-quote-total"`） | L6：源码存在两容器且渲染 `tiers`/`total_rent` |
| 顾客 | 报价加载中 | 「计算中…」且不可提交 | — | `Button disabled` | L6：`loading` 时禁用 |
| 顾客 | 报价失败 | 「价格计算失败，请重试」，**无**金额数字 | 重试 | 重试 `Button` + 确认按钮 `disabled` | L6：无本地公式回落（`L6_OLD_FORMULA_HITS=0`）、`L6_DISABLES_ON_ERROR=1` |
| 顾客 | 报价成功 | 合计 = 租金 + 押金 | 确认订单 | 「确认订单」`Button`（已存在 `onOk`） | L6：`rent_days` 已提交 |
| 员工 | 任意 | 已由 #2998 禁用 + 40312 文案 | — | 本单不改 | 回归：L6 断言 `staffBlocked` 仍生效 |

**实现要点**

1. 新增 `quote` state：`{ status: 'idle'|'loading'|'ready'|'error', data: null }`；
2. `useEffect` 依赖 `[orderModalVisible, rentalDays, id]`：打开弹窗或切换天数时 `api.post('/rental/calculate', { instrument_id: id, days: rentalDays })`，读 `resp?.data`；
3. 渲染：`tiers.map(t => `${t.days_in_tier} 天 × ¥${t.effective_rate}/天 → ¥${formatCents(t.subtotal)}`)`（`effective_rate` 元/天、`subtotal` 分，单位按 §8.12；**不显示** `discount_percent`，该字段在当前实现恒 0，见 D7）；
4. 合计行：`¥{formatCents(quote.data.total_rent + quote.data.deposit)}`，副行 `租金 ¥{formatCents(total_rent)} + 押金 ¥{formatCents(deposit)}`（与移动端 `Checkout.jsx:697-703` 同构）；物流费另起一行说明「物流费在归还验收时结算」（#1621）；
5. 删除 `instrument.daily_rent * rentalDays`（`L6_OLD_FORMULA_HITS=0`）；
6. `handleRent` 的 order payload 增加 `rent_days: rentalDays`，`end_date` 改 `start + (rentalDays − 1)`（服务端仍权威重算，#1762）；
7. 金额格式化统一 `import { formatCents } from '../utils/money'`（禁止内联 `/100`，`utils/money.js:1-20` 契约）；
8. `quote.status !== 'ready'` 时「确认订单」`disabled`（失败/加载中都不许提交）。

### 2.3 B3 文档

1. `docs/spec/api/api.md`：在 `### 6.1 预计算首期费用` 之前新增 `### 6.0 顾客端乐器浏览（#3204）`，写 `GET /api/user/instruments` 的完整参数表（`level_id`（新，主用）/`level`（兼容）/`search`/`category_id`/`site_id`/`status`/`sort`/`page`/`pageSize`）、`search` 命中字段（`sn` + `instrument_properties.品牌` + `instrument_properties.型号`，包含匹配、大小写不敏感、空白视为未筛选）、非法 `level_id` → `400/40002`，并交叉引用 §8.12 作为「顾客端展示金额唯一来源」。
2. `docs/spec/ui/ui.md`：在 §3.31 之后新增 `### 3.32 PC 顾客端乐器浏览与「确认租赁」报价（#3204）`，写明：确认框金额一律来自 `POST /api/rental/calculate`（分字段经 `formatCents`），合计 = 租金 + 押金（物流费不在下单收，#1621），报价失败阻塞提交，**禁止**页面内自造「日租 × 天数」公式；并写明列表筛选参数与后端一致（`level_id`/`search`）。

### 2.4 B4 证据 runner（`scripts/verify-3204.sh`）

- 形态照抄 `scripts/verify-3193.sh`：`r1..r9` 逐行执行、每行只写自己的 artifact；source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3204`、token 用 `verify_lib_emit`、末行由 `verify_lib_finish 3204` 产出 `RESULT: PASS|FAIL`；**兄弟行 artifact 未落盘时对账 FAIL 是预期**，按 r1→r9 跑一遍再跑一遍即全绿。
- 重命令（`go test`/`go build`/`npm run build`）经 `heavy-run.sh`；`go test` 命令带 `-run`，不跑全量（P20）。
- 测试库由环境提供（`POSTGRES_*` / `TUNELOOP_TEST_DB`），不可达即 exit 非 0（禁 skip）。

## 3. 语义变更：保持 / 翻转

| # | 既有行为 / 断言 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `GET /api/user/instruments?level_id=<uuid>` 忽略该参数（返回全量） | 缺陷 | **翻转**为「按级别过滤」 | 本单目标 ① |
| F2 | `GET /api/user/instruments?level=<uuid>`（旧参数） | 生效 | **保持**（兼容；`L1_LEVEL_COMPAT_SAME_SET=1`） | 兼容旧调用方 |
| F3 | `GET /api/user/instruments?search=...` 忽略该参数 | 缺陷 | **翻转**为「sn/品牌/型号包含匹配」 | 本单目标 ① |
| F4 | `(sn ILIKE ? OR EXISTS(...))` 未加括号 | — | **保持**「作用域必须包住 OR」不变量（负例 `L2_CROSS_TENANT_HITS=0`） | #688 数据隔离 |
| F5 | 详情确认框「总计 = `daily_rent × rentalDays`」 | 缺陷 | **翻转**为「后端 `/api/rental/calculate` 分段报价；合计 = 租金 + 押金」 | 本单目标 ② |
| F6 | 下单 `end_date = start + rentalDays`（实收 N+1 天） | 缺陷（展示 N 天） | **翻转**为「提交 `rent_days`，服务端 `end = start + N − 1`」 | #1762；`L5_ORDER_END_DATE_MATCH=1` |
| F7 | `scripts/verify-2414.sh` r7「`grep` 前端零调用方 → 断言 0」 | #2414 历史观察（当时无调用方） | **翻转语义**：本单新增**唯一**调用点（D4）。历史 runner 不重跑、不改写；新不变量由 L6 承担（`L6_QUOTE_CALL_SITES=1`），并在 `## Out of Scope` 登记 | #2414 正文「目前前端无调用方」是描述不是禁令 |
| F8 | `TestListUserInstruments` / `TestGetUserInstrumentDetail`（`user_rental_test.go:22-125`） | 断言 code/total/len 与 `daily_rent=12.5` | **保持不动**（本单不触碰读价口径；该断言由 #3202 翻转） | `## Dependencies` |

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 级别筛选契约：`level_id` 生效、`level` 兼容、非法值 fail-closed | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3204_test.go` | `cd backend && go test ./handlers -run 'TestUserInstrumentsLevelFilter3204' -count=1` | 3 件同租户 `available` 乐器（2 件 level A、1 件 level B），另 1 件属他租户 | Go httptest + 测试库 | `L1_TEST_EXIT=0`、`L1_UNFILTERED_TOTAL=3`、`L1_LEVEL_ID_TOTAL=2`、`L1_LEVEL_COMPAT_TOTAL=2`、`L1_LEVEL_COMPAT_SAME_SET=1`、`L1_BAD_LEVEL_HTTP=400`、`L1_BAD_LEVEL_CODE=40002`、`L1_INVALID_LEVEL_SILENT_FILTER=0`、`L1_OK=1` | R1 |
| R2 搜索契约：`sn`/品牌/型号包含匹配、空白不筛选、跨租户不泄漏 | `backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3204_test.go` | `cd backend && go test ./handlers -run 'TestUserInstrumentsSearch3204' -count=1` | 6 件夹具（sn/品牌/型号各 1 命中 3 件、3 件不命中）+ 1 件他租户同名片段 | Go httptest + 测试库 | `L2_TEST_EXIT=0`、`L2_SN_TOTAL=1`、`L2_BRAND_TOTAL=1`、`L2_MODEL_TOTAL=1`、`L2_NOMATCH_TOTAL=0`、`L2_BLANK_TOTAL=6`、`L2_CROSS_TENANT_HITS=0`、`L2_COMBINED_TOTAL=1`、`L2_OK=1` | R2 |
| R3 筛选不改变读价（相对不变量，不写死价格） | `backend/handlers/user_instruments_3204_test.go` | `cd backend && go test ./handlers -run 'TestUserInstrumentsPricingInvariant3204' -count=1` | 同一乐器：无筛选 / `level_id` / `search` 三种取法 | Go httptest + 测试库 | `L3_TEST_EXIT=0`、`L3_FIELDS_COMPARED=3`、`L3_PRICE_DIFFS=0`、`L3_ORDER_WRITES=0`、`L3_OK=1` | R3 |
| R4 报价接口按档位分段（复用既有一致性口径） | `backend/handlers/user_instruments_3204_test.go` | `cd backend && go test ./handlers -run 'TestRentalCalculateTiers3204' -count=1` | 乐器 base=100 元/天、`total_price`=1000 元；商户配置 tiers=[{15,0%},{-1,30%}]；`days=30` | Go httptest + 测试库 | `L4_TEST_EXIT=0`、`L4_TIER_ROWS=2`、`L4_RENT_DAYS=30`、`L4_TOTAL_RENT=255000`、`L4_TIER1_SUBTOTAL=150000`、`L4_TIER2_SUBTOTAL=105000`、`L4_DEPOSIT=100000`、`L4_SUM_MATCH=1`、`L4_CASH_INVARIANT=1`、`L4_OK=1` | R4 |
| R5 展示源 = 实收：报价合计与下单 `amount` 逐值相等 + 天数对齐 | `backend/handlers/user_instruments_3204_test.go` | `cd backend && go test ./handlers -run 'TestRentalQuoteMatchesCharge3204' -count=1` | 同 R4 夹具；先 `POST /api/rental/calculate days=30`，再 `POST /api/user/orders rent_days=30`（start=2024-03-01） | Go httptest + 测试库 | `L5_TEST_EXIT=0`、`L5_QUOTE_RENT_YUAN=2550`、`L5_QUOTE_DEPOSIT_YUAN=1000`、`L5_ORDER_AMOUNT=3550`、`L5_CHARGE_EQUALS_QUOTE=1`、`L5_ORDER_DAYS=30`、`L5_ORDER_END_DATE_MATCH=1`、`L5_OK=1` | R5 |
| R6 PC 确认框接线：唯一报价调用点、无本地公式、失败阻塞提交、提交 `rent_days` | `frontend-pc/src/pages/InstrumentDetailUser.jsx`、`frontend-pc/tests/instrumentQuote-3204.test.mjs` | `node --test frontend-pc/tests/instrumentQuote-3204.test.mjs` | 修后源码 + 两条注入负例（回填旧公式版 / 去掉 `rent_days` 版） | PC（源码接线断言，static） | `L6_TEST_EXIT=0`、`L6_QUOTE_CALL_SITES=1`、`L6_OLD_FORMULA_HITS=0`、`L6_SENDS_RENT_DAYS=1`、`L6_RENDERS_TIER_ROWS=1`、`L6_RENDERS_TOTAL=1`、`L6_DISABLES_ON_ERROR=1`、`L6_NEG_OLD_FORMULA_RED=1`、`L6_NEG_NO_RENT_DAYS_RED=1`、`L6_OK=1` | R6 |
| R7 API 文档：参数表 + 检索字段 + 错误码 + 报价来源交叉引用 | `docs/spec/api/api.md` | `bash scripts/verify-3204.sh r7` | 修后文档 | 文档 | `L7_DOC_EXIT=0`、`L7_DOC_LEVEL_ID=1`、`L7_DOC_LEVEL_COMPAT=1`、`L7_DOC_SEARCH_FIELDS=1`、`L7_DOC_BAD_LEVEL_CODE=1`、`L7_DOC_RENT_DAYS_REF=1`、`L7_DOC_QUOTE_SOURCE=1`、`L7_OK=1` | R7 |
| R8 UI 规格：确认框金额来自后端、合计=租金+押金、失败不回落 | `docs/spec/ui/ui.md` | `bash scripts/verify-3204.sh r8` | 修后文档 | 文档 | `L8_DOC_EXIT=0`、`L8_UI_QUOTE_FROM_API=1`、`L8_UI_NO_LOCAL_FORMULA=1`、`L8_UI_TOTAL_RENT_PLUS_DEPOSIT=1`、`L8_UI_ERROR_NO_FALLBACK=1`、`L8_OK=1` | R8 |
| R9 改动前端文件 lint 零 error + PC 生产构建通过 | `frontend-pc/src/pages/InstrumentDetailUser.jsx` | `bash scripts/verify-3204.sh r9` | 修后工作树（Node 22，`frontend-pc` 依赖已安装） | PC（构建） | `L9_ESLINT_ERRORS=0`、`L9_BUILD_EXIT=0`、`L9_BUILD_INDEX=1`、`L9_OK=1` | R9 |
| R10 pre-ready 门禁（静态 + 证据 + P5 门径） | `docs/evidence/3204/pre-ready-3204.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3204 --summary-file docs/evidence/3204/work-summary.md --changed-files docs/evidence/3204/changed-files.txt --evidence-file docs/evidence/3204/evidence.json --report docs/evidence/3204/pre-ready-3204.json` | 修后 HEAD 干净树 + 已 push `origin/issue-3204` | 仓库 + 门禁 | `summary.result=PASS`、`summary.fail=0`、P12/P13/P14/P17 PASS、P5 由 Gate Scope 承担（D8） | R10 |

## 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3204.sh r1` | `docs/evidence/3204/R1-level-filter.txt` | exit 0；首行 provenance；含 `L1_TEST_EXIT=0`、`L1_UNFILTERED_TOTAL=3`、`L1_LEVEL_ID_TOTAL=2`、`L1_LEVEL_COMPAT_TOTAL=2`、`L1_LEVEL_COMPAT_SAME_SET=1`、`L1_BAD_LEVEL_HTTP=400`、`L1_BAD_LEVEL_CODE=40002`、`L1_INVALID_LEVEL_SILENT_FILTER=0`、`L1_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | 非法级别被静默忽略（`L1_INVALID_LEVEL_SILENT_FILTER` 非 0）或 `level_id` 仍返回全量（`L1_LEVEL_ID_TOTAL` ≠ 2）→ 失败 | dev |
| R2 | `bash scripts/verify-3204.sh r2` | `docs/evidence/3204/R2-search.txt` | exit 0；含 `L2_TEST_EXIT=0`、`L2_SN_TOTAL=1`、`L2_BRAND_TOTAL=1`、`L2_MODEL_TOTAL=1`、`L2_NOMATCH_TOTAL=0`、`L2_BLANK_TOTAL=6`、`L2_CROSS_TENANT_HITS=0`、`L2_COMBINED_TOTAL=1`、`L2_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值 | OR 未分组导致跨租户命中（`L2_CROSS_TENANT_HITS` 非 0）或空白串退化为全表不筛选以外行为（`L2_BLANK_TOTAL` ≠ 6）→ 失败 | dev |
| R3 | `bash scripts/verify-3204.sh r3` | `docs/evidence/3204/R3-pricing-invariance.txt` | exit 0；含 `L3_TEST_EXIT=0`、`L3_FIELDS_COMPARED=3`、`L3_PRICE_DIFFS=0`、`L3_ORDER_WRITES=0`、`L3_OK=1`；末行 `RESULT: PASS` | 5 个 token 全为期望值 | 任一筛选组合改变 `daily_rent`/`weekly_rent`/`deposit`（差异非 0）或 GET 写库（`L3_ORDER_WRITES` 非 0）→ 失败 | dev |
| R4 | `bash scripts/verify-3204.sh r4` | `docs/evidence/3204/R4-quote-tiers.txt` | exit 0；含 `L4_TEST_EXIT=0`、`L4_TIER_ROWS=2`、`L4_RENT_DAYS=30`、`L4_TOTAL_RENT=255000`、`L4_TIER1_SUBTOTAL=150000`、`L4_TIER2_SUBTOTAL=105000`、`L4_DEPOSIT=100000`、`L4_SUM_MATCH=1`、`L4_CASH_INVARIANT=1`、`L4_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 档位折扣未生效（`L4_TIER2_SUBTOTAL` ≠ 105000）或 `sum(subtotal)≠total_rent`（`L4_SUM_MATCH` 非 1）→ 失败 | dev |
| R5 | `bash scripts/verify-3204.sh r5` | `docs/evidence/3204/R5-quote-matches-charge.txt` | exit 0；含 `L5_TEST_EXIT=0`、`L5_QUOTE_RENT_YUAN=2550`、`L5_QUOTE_DEPOSIT_YUAN=1000`、`L5_ORDER_AMOUNT=3550`、`L5_CHARGE_EQUALS_QUOTE=1`、`L5_ORDER_DAYS=30`、`L5_ORDER_END_DATE_MATCH=1`、`L5_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | 下单金额 ≠ 报价合计（`L5_CHARGE_EQUALS_QUOTE` 非 1）或天数错位（实收 31 天 → `L5_ORDER_END_DATE_MATCH` 非 1）→ 失败 | dev |
| R6 | `bash scripts/verify-3204.sh r6` | `docs/evidence/3204/R6-pc-wiring.txt` | exit 0；含 `L6_TEST_EXIT=0`、`L6_QUOTE_CALL_SITES=1`、`L6_OLD_FORMULA_HITS=0`、`L6_SENDS_RENT_DAYS=1`、`L6_RENDERS_TIER_ROWS=1`、`L6_RENDERS_TOTAL=1`、`L6_DISABLES_ON_ERROR=1`、`L6_NEG_OLD_FORMULA_RED=1`、`L6_NEG_NO_RENT_DAYS_RED=1`、`L6_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值 | 存在第二个报价调用点（`L6_QUOTE_CALL_SITES` ≠ 1）、旧公式残留（`L6_OLD_FORMULA_HITS` 非 0）、或两条注入负例未判红 → 失败 | dev |
| R7 | `bash scripts/verify-3204.sh r7` | `docs/evidence/3204/R7-docs-api.txt` | exit 0；含 `L7_DOC_EXIT=0`、`L7_DOC_LEVEL_ID=1`、`L7_DOC_LEVEL_COMPAT=1`、`L7_DOC_SEARCH_FIELDS=1`、`L7_DOC_BAD_LEVEL_CODE=1`、`L7_DOC_RENT_DAYS_REF=1`、`L7_DOC_QUOTE_SOURCE=1`、`L7_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值 | 缺 `level_id`/`search` 参数行、缺 `40002` 说明、或未交叉引用 §8.12 → 失败 | dev |
| R8 | `bash scripts/verify-3204.sh r8` | `docs/evidence/3204/R8-docs-ui.txt` | exit 0；含 `L8_DOC_EXIT=0`、`L8_UI_QUOTE_FROM_API=1`、`L8_UI_NO_LOCAL_FORMULA=1`、`L8_UI_TOTAL_RENT_PLUS_DEPOSIT=1`、`L8_UI_ERROR_NO_FALLBACK=1`、`L8_OK=1`；末行 `RESULT: PASS` | 6 个 token 全为期望值 | 规格仍允许页面自造公式或失败时展示金额 → 失败 | dev |
| R9 | `bash scripts/verify-3204.sh r9` | `docs/evidence/3204/R9-lint-build.txt` | exit 0；含 `L9_ESLINT_ERRORS=0`、`L9_BUILD_EXIT=0`、`L9_BUILD_INDEX=1`、`L9_OK=1`；末行 `RESULT: PASS` | 4 个 token 全为期望值 | eslint error 数 > 0 或 `vite build` 非 0 / 未产出 `frontend-pc/dist/index.html` → 失败 | dev |
| R10 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3204 --summary-file docs/evidence/3204/work-summary.md --changed-files docs/evidence/3204/changed-files.txt --evidence-file docs/evidence/3204/evidence.json --report docs/evidence/3204/pre-ready-3204.json` | `docs/evidence/3204/pre-ready-3204.json` | assert_type: prose — 人工判定行：`jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14/P17 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P17 计划来源不一致）→ 失败 | dev |

## 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|---|---|---|---|
| R1 | 租户 T：乐器 A(`sn=SN-ALPHA-001`, level A, 品牌=雅马哈)、B(`sn=SN-BETA-002`, level A, 型号=U1)、C(`sn=SN-GAMMA-003`, level B, 品牌=卡瓦依)；租户 U：D(`sn=SN-ALPHA-999`, level A)；请求 `?level_id=<A>`、`?level=<A>`、`?level_id=not-a-uuid` | `GET /api/user/instruments`（`ListInstruments`，httptest 挂载真实路由） | `docs/evidence/3204/R1-level-filter.txt` |
| R2 | 同 R1 的 A/B/C + 不命中件 E(`sn=SN-OMEGA-004`)、F(`sn=SN-DELTA-005`, 品牌=珠江)、G(`sn=SN-SIGMA-006`) + 租户 U 的 D；请求 `?search=ALPHA`、`?search=雅马哈`、`?search=U1`、`?search=不存在的型号ZZZ`、`?search=%20%20`、`?level_id=<A>&search=U1` | `GET /api/user/instruments` | `docs/evidence/3204/R2-search.txt` |
| R3 | 乐器 A 的三种取法（无筛选 / `level_id=<A>` / `search=ALPHA`） | `GET /api/user/instruments`（同一路由三次请求） | `docs/evidence/3204/R3-pricing-invariance.txt` |
| R4 | 乐器 X：`base_daily_rate=10000`（分）、`total_price=100000`（分）、`deposit=NULL`；`merchant_pricing_configs`(T)=`{"deposit_mode":"ratio","deposit_ratio":1.0,"tiers":[{"days_max":15,"discount_percent":0},{"days_max":-1,"discount_percent":30}]}`；`POST` body `{instrument_id:X, days:30}` | `POST /api/rental/calculate`（`CalculateRental`） | `docs/evidence/3204/R4-quote-tiers.txt` |
| R5 | 同 R4 夹具；`POST /api/rental/calculate {days:30}` 与 `POST /api/user/orders {instrument_id:X, start_date:"2024-03-01", end_date:"2024-03-30", rent_days:30, delivery_address:{...}}`（已核身顾客 + `org_id`） | `POST /api/rental/calculate` + `POST /api/user/orders`（两个生产路由） | `docs/evidence/3204/R5-quote-matches-charge.txt` |
| R6 | 修后 `frontend-pc/src/pages/InstrumentDetailUser.jsx` + 两条注入片段（① 回填 `instrument.daily_rent * rentalDays`；② 删除 `rent_days: rentalDays`） | `node --test frontend-pc/tests/instrumentQuote-3204.test.mjs`（包装于 `bash scripts/verify-3204.sh r6`） | `docs/evidence/3204/R6-pc-wiring.txt` |
| R7 | 修后 `docs/spec/api/api.md`（新增 §6.0） | `bash scripts/verify-3204.sh r7` | `docs/evidence/3204/R7-docs-api.txt` |
| R8 | 修后 `docs/spec/ui/ui.md`（新增 §3.32） | `bash scripts/verify-3204.sh r8` | `docs/evidence/3204/R8-docs-ui.txt` |
| R9 | 修后 `frontend-pc`（Node 22，依赖已装） | `npx eslint src/pages/InstrumentDetailUser.jsx` + `npm run build`（`frontend-pc`，经 `heavy-run.sh`） | `docs/evidence/3204/R9-lint-build.txt` |
| R10 | 修后 HEAD（干净树、已 push `origin/issue-3204`） | `pre-ready-check.sh` | `docs/evidence/3204/pre-ready-3204.json` |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；证据必须在 fix commit **之后**生成。
- **自检结论**：每份文本产物末行 `RESULT: PASS`（由 `verify_lib_finish` 对账产出），且 `<Ln>_OK=1` 存在。
- **R1**：`level_id` 与 `level` 同集合（2/3 命中），非法 UUID 返回 400/40002 而非静默全量（负例：忽略非法值 → `L1_INVALID_LEVEL_SILENT_FILTER` 非 0 判红）。
- **R2**：三类字段各命中 1 件；空白串等价「未筛选」（6 件）；跨租户同名片段命中数必须为 0（负例：OR 未分组 → 命中他租户 → 判红）。
- **R3**：三种取法下 `daily_rent`/`weekly_rent`/`deposit` 三字段逐值相等，差异计数 0（本行只断言**不变性**，不写死价格数值，避免与 #3202 的读价口径翻转耦合）。
- **R4**：30 天在 `[{15,0%},{-1,30%}]` 下切成 2 段（15×100 + 15×70）；`sum(subtotal)==total_rent`、`cash_to_pay==total_rent+deposit+shipping_fee`（#2414 D5 不变量）。
- **R5**：`order.amount(元) == total_rent/100 + deposit/100`；`orders.end_date == 2024-03-30`（start + 30 − 1），证明「弹窗写 30 天 = 实收 30 天」。
- **R6**：报价调用点恰好 1 处、旧公式 0 命中、`rent_days` 已提交、失败态禁用提交；两条注入负例必须判红（防恒真守卫）。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单只跑 `-run` 定向 + 编译冒烟，不跑全量）。

## 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3204/R1-level-filter.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R2-search.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R3-pricing-invariance.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R4-quote-tiers.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R5-quote-matches-charge.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R6-pc-wiring.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R7-docs-api.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R8-docs-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/R9-lint-build.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3204/pre-ready-3204.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3204/evidence.json`：`schema_version=1`、`issue=3204`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且每行带 `exit=0`、`pass=true`、`negative_result` 与实际运行说明。
- 自由产物（非合同产物）：`docs/evidence/3204/plan.md`、`docs/evidence/3204/work-summary.md`、`docs/evidence/3204/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | integration | httptest 挂载生产路由 + 测试库夹具（级别筛选真值表 + 非法输入负例） |
| R2 | integration | 同上（搜索三类字段 + 空白 + 跨租户负例） |
| R3 | integration | 同一乐器三种取法的读价不变性 |
| R4 | integration | `POST /api/rental/calculate` 档位分段与金额不变量 |
| R5 | integration | 两个生产路由串联：报价合计 == 下单 `amount`，且天数对齐 |
| R6 | static | 页面源码接线断言 + 两条注入负例（UI static exemption，Owner 豁免见 D6） |
| R7 | doc | `docs/spec/api/api.md` 参数/错误码/交叉引用断言 |
| R8 | doc | `docs/spec/ui/ui.md` 报价口径断言 |
| R9 | build | `npx eslint`（改动文件）+ `vite build`（`frontend-pc`） |
| R10 | gate | pre-ready 门禁 JSON（人工判定，`assert_type: prose`） |

## 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| **D1** | 参数契约方向选「**后端对齐前端**」：`GET /api/user/instruments` 接受 `level_id`（保留 `level` 兼容）并实现 `search`；前端列表页**零改动**（`InstrumentListUser.jsx` 不进 Files） | Issue 原文「二选一但必须有契约测试」；前端已有两组参数（`:45-46`），改后端能同时修复「筛选无效 + 搜索无效」且不动 UI。Owner 已锁定：本单不引入前端列表改动 |
| **D2** | `search` 命中字段 = `instruments.sn` + `instrument_properties(property_name='品牌')` + `instrument_properties(property_name='型号')`；**不含** `category_name`/`description`。原因：`Instrument` 无 `brand`/`model` 列（`models.go:92,97`），品牌/型号是动态属性；Issue 原文「sn/品牌/型号」据此落地 | 现有 SQL 形态 `inventory.go:286-296`（#2316）。空搜索/纯空白 = 不筛选。`category_name` 检索归 Out of Scope |
| **D3** | 同批修天数 off-by-one：下单提交 `rent_days`，`end_date = start + (rentalDays − 1)`。理由：只改金额公式而不修天数，弹窗仍写 N 天、实收 N+1 天，「展示 = 实收」依旧不成立（R5 直接断言 `orders.end_date`） | #1762 服务端权威；`daycalc.go:10-22`（含结束日） |
| **D4** | PC 详情页成为 `POST /api/rental/calculate` 的**唯一**前端调用点；L6 断言调用点恰为 1 处。历史 `scripts/verify-2414.sh` r7 的「前端零调用方」是 #2414 当时的状态描述，本单显式翻转其语义（F7），不改写该历史 runner | #2414 正文「目前前端无调用方」；本单要求「复用后端 CalculatePricing 口径，前端不得自造公式」 |
| **D5** | `search` 的 `%`/`_` 不转义（按字面通配符处理），与 `inventory.go:286-296`、`api.go:398`、`public.go:1020` 一致；不做最小长度限制（空/空白才跳过） | 与既有检索行为同口径（Consistency over novelty）；改变语义需另立 Issue 统一 |
| **D6** | `frontend-pc` 无组件测试运行器 → UI 行使用 `evidence_type: static` + **UI static exemption（Owner 豁免）**：源码接线断言 + 两条注入负例 + 生产构建；真实浏览器复验归部署侧（D9） | 先例 #2528 / #2700 / #2998 D6；`frontend-pc/package.json` 仅 `dev/build/preview/lint` |
| **D7** | 分段行展示 `days_in_tier` + `effective_rate` + `subtotal`，**不展示** `discount_percent`（当前实现把 `DiscountPercent` 恒置 0 后由 `DailyRate` 承载折扣，`user_rental.go:1671-1679`、`rent_calculator.go:232-247`）；本单不改该字段语义 | 避免展示误导；字段语义修正归 Out of Scope |
| **D8** | 全量 `go test ./...` 交给 develop 波次（`### Gate Scope` + `Gate-Board: #2450`）；本单 gate 只跑 `go build ./...` + `-run` 定向 + 编译冒烟 | #170 / #2651 吞吐规则 |
| **D9** | 真实浏览器点击（顾客在 PC 打开 `/instruments/:id`、切换 3/7/15/30 天、确认下单）不在本单合同内，归部署侧发布后冒烟 | 无渲染运行器（D6）；`scripts/prerelease-smoke/` 覆盖发布后 |
| **D10** | 读价口径（`daily_rent` 是快照还是读时计算）由 **#3202** 决定，本单不断言绝对价格（R3 只断言「筛选不改变取值」的不变性），避免两单断言互相翻转 | `## Dependencies`；语义变更规则 |
| **D11** | 依赖 #3202 的顺序理由：两单改同一函数 `ListInstruments`、同一批 `docs/spec/api/api.md` 章节，且 #3202 计划翻转 `user_rental_test.go:118-119` 的 `daily_rent` 断言；本单实现与证据在其合入（`ready`/`done`）后进行，`/work` 依赖未满足时按 holdon 挂起、满足后自动恢复（不是功能依赖，是改动面与控制基线顺序） | `docs/evidence/3181/plan.md:49,268,275`（#3181 排除该读路径）、#3202 D6（把参数契约与 PC 计价留给本单） |

## 10. Out of Scope

- **`frontend-pc/src/pages/InstrumentListUser.jsx`（列表页）零改动**：参数由后端补齐；列表页 `sort=distance|rating` 的无效选项不修（后端 TODO 保持）。
- **`search` 不检索** `category_name` / `description` / 乐器名称自由文本；不做拼音/模糊纠错/分词。
- **`%`/`_` 通配符转义、搜索最小长度/防抖**：不改变既有检索语义（D5）。
- **`instrument.brand`/`instrument.model` 字段缺失导致的详情页标题回退（`instrument.brand || instrument.sn`，`InstrumentDetailUser.jsx:155`）**：属数据模型/展示口径另一缺陷，不在本单。
- **`discount_percent` 恒 0 的契约修正**（`user_rental.go:1671-1679`）：只做展示口径规避（D7），不改后端字段语义。
- **移动端（`frontend-mobile`）零改动**：`Checkout.jsx` 已是「租金 + 押金」形态，无需对齐；H5/weapp 差异不引入。
- **读价来源（`daily_rent`/`deposit` 计算口径）、排序表达式**：#3202 领域，本单不改。
- **`POST /api/rental/calculate` 的 `shipping_fee` 硬编码 50 元与下单不收物流费的口径差异**（#1621）：本单只在 UI 说明中区分展示，不改接口金额。
- **`GET /api/user/instruments` 其他参数校验**（`site_id`/`category_id` 非法 UUID 仍会 500）：本单只对 `level_id`/`level` fail-closed，其余归 Out of Scope（统一参数校验另立 Issue）。
- **`scripts/verify-2414.sh` 不修改**：其 r7「前端零调用方」是历史证据，语义翻转登记在 F7/D4。
- **真实浏览器/真机验收**：部署侧（D9）。

## 11. Dependencies

- #3202

## 12. Core Update

**[Core Update Required]** — `docs/spec/api/api.md`、`docs/spec/ui/ui.md` 是 `AGENTS.md` 定义的核心文档。

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §六 只有 6.1 预计算/6.2 创建订单等，**没有** `GET /api/user/instruments` 的参数契约；`search`/`level_id` 从未登记 | 新增 `### 6.0 顾客端乐器浏览（#3204）`：参数表（`level_id` 主用/`level` 兼容/`search`/`category_id`/`site_id`/`status`/`sort`/`page`/`pageSize`）、`search` 命中字段与匹配语义、非法 `level_id` → `400/40002`、展示金额唯一来源交叉引用 §8.12 | 参数契约必须有唯一权威文档；否则前端发 `level_id`/`search` 与后端读取漂移无法审计（本缺陷即由此产生） |
| `docs/spec/ui/ui.md` | §3.30 只写了下单身份门控（#2964/#2998），**没有**确认框金额口径 | 新增 `### 3.32 PC 顾客端乐器浏览与「确认租赁」报价（#3204）`：金额来自 `POST /api/rental/calculate`（分字段 `formatCents`）、分段行字段、合计 = 租金 + 押金、物流费不在下单收（#1621）、报价失败阻塞提交、禁止页面自造「日租 × 天数」 | 顾客可见金额的唯一来源必须在 UI 规格里写死，避免再次出现前端自造公式 |

### Workload

- Size: M
- Basis: 6 个源码/文档文件（`backend/handlers/user_rental.go`、`backend/handlers/user_instruments_3204_test.go`、`frontend-pc/src/pages/InstrumentDetailUser.jsx`、`frontend-pc/tests/instrumentQuote-3204.test.mjs`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）+ 1 个证据 runner + 10 条证据行；无 migration；无新增端点/响应字段；跨语言（Go + PC）
- Confidence: medium（`go test` 依赖外部测试库；PC 端无渲染运行器，UI 行靠源码接线断言 + Owner 豁免；R5 的下单夹具需要 `SeedTenantFK`/`SeedVerifiedCustomer` 完整链路）

### Files（变更文件清单）

- `backend/handlers/user_rental.go`
- `backend/handlers/user_instruments_3204_test.go`
- `frontend-pc/src/pages/InstrumentDetailUser.jsx`
- `frontend-pc/tests/instrumentQuote-3204.test.mjs`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `scripts/verify-3204.sh`
- `docs/evidence/3204/plan.md`
- `docs/evidence/3204/evidence.json`
- `docs/evidence/3204/work-summary.md`
- `docs/evidence/3204/changed-files.txt`
- `docs/evidence/3204/R1-level-filter.txt`
- `docs/evidence/3204/R2-search.txt`
- `docs/evidence/3204/R3-pricing-invariance.txt`
- `docs/evidence/3204/R4-quote-tiers.txt`
- `docs/evidence/3204/R5-quote-matches-charge.txt`
- `docs/evidence/3204/R6-pc-wiring.txt`
- `docs/evidence/3204/R7-docs-api.txt`
- `docs/evidence/3204/R8-docs-ui.txt`
- `docs/evidence/3204/R9-lint-build.txt`
- `docs/evidence/3204/pre-ready-3204.json`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

## Endpoints（来源：`bash scripts/api-endpoint-check.sh --extract`）

| 端点 | 用途 | 本单操作 |
|---|---|---|
| `GET /api/user/instruments` | 顾客端乐器列表 | 新增 `level_id`/`search` 参数（保留 `level`） |
| `GET /api/user/instruments/:id` | 顾客端乐器详情 | 不改（读价由 #3202 处理） |
| `POST /api/rental/calculate` | 档位报价（§8.12） | 不改；PC 详情页成为唯一调用方 |
| `POST /api/user/orders` | 创建订单 | 不改；PC 详情页新增提交 `rent_days`（已存在字段，#1762） |
| `GET /api/instruments/levels` | 列表页级别下拉数据源 | 不改 |

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*


## Accepted Plan — #3013 [Follow-up] 5xx 固定中文文案分支补上游错误日志 + 去掉文案中的裸 UUID/枚举（#2797 Round 3）（Rev 1）

### 0. 结论与范围

本单是 #2797（P2-1 订单/支付/租赁英文 message 中文收口）的 **Acceptance Freeze 派生 Follow-up**。冻结合同（#2797 R1–R4、Decision Lock D2「日志全部不动」、Out of Scope「只改 message 字面量」）已完成并合入 `origin/develop@5f3604b28`；本单只补三项**合同外遗漏**：

| 组 | 内容 | 站点数 |
|---|---|---|
| A | #2797 把「中文前缀 + `err.Error()`」改成固定中文后，这些 5xx 分支已无任何 `log.Printf` → 生产上「查询订单 / 更新订单状态 / 创建支付单 / 查询支付记录 / 创建订单 / 创建用户记录 / 查询合同」失败时唯一线索消失 | 18 |
| B | 同批仍有 4 条 500 文案拼接裸乐器 UUID（`"…，乐器 " + item.InstrumentID`） | 4 |
| C | 1 条 40002 文案拼接内部枚举（`"…，业务类型为 " + req.OrderType`） | 1 |

**权威站点清单（23 点，取自 `origin/develop@5f3604b28` 树，非 Issue body 手抄）**

Issue body 的 `evidence:` 条目为空（只有「逐行核对：」后无内容），因此本计划以 **`git show adb7b983c -- backend/handlers`（#2797 Round 2 fix，18 行）+ 合并树 grep** 重建清单，并已逐行核验：

| ID | 文件:行 | handler / 动作 | 现文案 | 本单动作 |
|---|---|---|---|---|
| A01 | `backend/handlers/order.go:425` | `GetOrder` 查询订单 | 查询订单失败，请稍后重试 | +log(err) |
| A02 | `backend/handlers/order.go:842` | `PayOrder` 更新订单状态 | 更新订单状态失败，请稍后重试 | +log(err) |
| A03 | `backend/handlers/order.go:852` | `PayOrder` 更新收货地址 | 更新收货地址失败，请稍后重试 | +log(err) |
| A04 | `backend/handlers/order.go:919` | `PickupOrder` 更新订单状态 | 更新订单状态失败，请稍后重试 | +log(err) |
| A05 | `backend/handlers/order.go:1001` | `ReturnOrder` 更新订单状态 | 更新订单状态失败，请稍后重试 | +log(err) |
| A06 | `backend/handlers/order.go:1046` | `ReturnOrder` 更新乐器状态 | 更新乐器状态失败，请稍后重试 | +log(err) |
| A07 | `backend/handlers/order.go:1069` | `ReturnOrder` 写状态历史 | 记录订单状态变更失败，请稍后重试 | +log(err) |
| A08 | `backend/handlers/order.go:1129` | `CancelOrder` 更新订单状态 | 更新订单状态失败，请稍后重试 | +log(err) |
| A09 | `backend/handlers/order.go:1764` | `AdminUpdateOrder` 更新订单 | 更新订单失败，请稍后重试 | +log(res.Error) |
| A10 | `backend/handlers/user_rental.go:486` | `CreateOrder` 建影子用户 | 创建用户记录失败，请稍后重试 | +log(err) |
| A11 | `backend/handlers/user_rental.go:867` | `CreateOrder` 建订单 | 创建订单失败，请稍后重试 | +log(err) |
| A12 | `backend/handlers/user_rental.go:1120` | `BatchCreateOrder` 建影子用户 | 创建用户记录失败，请稍后重试 | +log(err) |
| A13 | `backend/handlers/user_rental.go:1442` | `ListContracts` 查询合同 | 查询合同失败，请稍后重试 | +log(err) |
| A14 | `backend/handlers/wechatpay_prepay.go:452` | `PrepayOrder` native 建支付单 | 创建支付单失败，请稍后重试 | +log(err) |
| A15 | `backend/handlers/wechatpay_prepay.go:492` | `PrepayOrder` jsapi 建支付单 | 创建支付单失败，请稍后重试 | +log(err) |
| A16 | `backend/handlers/wechatpay_prepay.go:569` | `PrepayOrder` renewal jsapi | 创建支付单失败，请稍后重试 | +log(err) |
| A17 | `backend/handlers/wechatpay_prepay.go:631` | `PrepayOrder` membership jsapi | 创建支付单失败，请稍后重试 | +log(err) |
| A18 | `backend/handlers/wechatpay_prepay.go:695` | `QueryPayment` 查支付记录 | 查询支付记录失败，请稍后重试 | +log(err) |
| B01 | `backend/handlers/user_rental.go:1368` | `BatchCreateOrder` 建订单 | 创建订单失败，乐器 `<uuid>` | 改固定文案 +log(err) |
| B02 | `backend/handlers/user_rental.go:1378` | `BatchCreateOrder` 关联担保人 | 关联担保人失败，乐器 `<uuid>` | 改固定文案 +log(err) |
| B03 | `backend/handlers/user_rental.go:1398` | `BatchCreateOrder` 建合同 | 创建合同失败，乐器 `<uuid>` | 改固定文案 +log(err) |
| B04 | `backend/handlers/user_rental.go:1405` | `BatchCreateOrder` 锁定库存 | 锁定乐器库存失败，乐器 `<uuid>` | 改固定文案 +log(err) |
| C01 | `backend/handlers/wechatpay_prepay.go:128` | `PrepayOrder` 缺 order_id 校验 | 缺少业务单据标识，无法发起支付，业务类型为 `<order_type>` | 去枚举 +log(orderType) |

**明确不做**：不改 HTTP 状态 / 业务 `code` / 分支顺序 / 判定条件；A 组 18 条文案**一个字都不改**（冻结 #2797 文案）；不翻译剩余存量英文文案（属 #2778 其他子批）；不改 `docs/ops/ascii-message-baseline.txt`。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| source of truth | `origin/develop@5f3604b28`（含 #2797 合入）的 `backend/handlers/{order,user_rental,wechatpay_prepay}.go`；本机工作树 `develop` 落后，**不得**以本地文件为口径 |
| 18 行来源 | `git show adb7b983c -- backend/handlers`（9 行 `order.go` + 4 行 `user_rental.go` + 5 行 `wechatpay_prepay.go` = 18）逐行与合并树比对一致 |
| 4 行 UUID 来源 | `grep -n '乐器 " + item.InstrumentID' backend/handlers/user_rental.go` → 1368/1378/1398/1405 |
| 1 行枚举来源 | `grep -n '业务类型为 " + req.OrderType' backend/handlers/wechatpay_prepay.go` → 128 |
| 同族邻居（**不在本单**） | 同 3 文件内其余固定中文 5xx 分支（如 `order.go:811/1198/1330/1813/1831`、`user_rental.go:752/877/914/939/959/966/971/1418/1662`、`wechatpay_prepay.go:148`）同样无日志；全仓 `"message"` + `50000` 站点 176 处、其中约 135 处无邻近 `log.Printf`。见 Out of Scope |
| 现有断言 | `grep -rn '创建订单失败\|查询订单失败\|更新订单状态失败\|查询支付记录失败\|创建支付单失败\|关联担保人失败\|创建合同失败\|锁定乐器库存失败\|创建用户记录失败\|查询合同失败\|更新订单失败\|缺少业务单据标识' backend/ --include=*_test.go` → **0 命中**：本单不改任何既有测试期望（无翻转断言） |
| 前端/文档耦合 | 上述后端 message 无前端映射、无 `docs/spec/api/api.md` 口径（`grep` 于 `docs/`、`frontend-pc/src`、`frontend-mobile/src` 无对应后端文案映射）；`frontend-pc` 的 `'查询订单失败'` 是客户端兜底常量，与本单无关 |
| 扫描器口径 | `scripts/scan-ascii-messages.sh` 只看 `"message":` 字面量/表达式；本单 5 条改动全部保持含 CJK，且 `"中文 " + 非风险变量` 本就被放行 → 基线不应变化（R4 守门） |
| 重命令 | `go build` / `go test` 一律经 `scripts/heavy-run.sh`（host 锁，#2651）；本计划只跑 `go build ./...` + 定向 `-run` + 编译冒烟，不跑全量 |
| 工具盲区 | ① r1 用「行窗口 ±3」而非 AST 判定日志相邻性 → 计划要求日志行紧贴响应（`c.JSON` 上一行）；② 同名文案（`更新订单状态失败，请稍后重试` ×4）按「逐次出现都必须带日志」判定，不做单点抽样；③ 注入型 fixture 依赖 GORM 回调匹配 `表名 + 操作 + 第 N 次`，若上游新增语句导致序号漂移，用例会显式 FAIL（不会静默通过） |
| 损坏输入拒绝 | 若 18 条冻结文案在 3 文件中的出现次数 ≠ 9/4/5，或 B/C 的拼接形态仍存在 → r1 记 FAIL（禁止把「找不到」当通过）；`--check` 解析失败（`PARSE_ERROR>0`）→ r4 记 FAIL |

### 2. 语义变更：被翻转 / 保持的既有断言

- **翻转断言**：无。上述 11 条文案在 `backend/**/*_test.go` 中零断言（见 §1），本单不修改任何既有测试期望。
- **保持**：所有断言 HTTP 状态与业务 `code` 的用例零改动；A 组 18 条文案逐字保持；`docs/ops/ascii-message-baseline.txt` 不动。
- **新增断言**（本单测试文件内）：失败响应 = 固定中文 + 不含上游原文、不含 UUID/枚举；同一请求的日志含**原始上游错误**。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 日志格式（22 条带 `err`，1 条带 `orderType`）

统一形态：`log.Printf("[<Handler>] <action>: <标识> err=%v", <标识值>, err)`，只落服务端、绝不进响应体。逐站点：

| ID | 拟加日志 |
|---|---|
| A01 | `[GetOrder] query order failed: orderID=%s err=%v` |
| A02 | `[PayOrder] update order status failed: orderID=%s err=%v` |
| A03 | `[PayOrder] update delivery address failed: orderID=%s err=%v` |
| A04 | `[PickupOrder] update order status failed: orderID=%s err=%v` |
| A05 | `[ReturnOrder] update order status failed: orderID=%s err=%v` |
| A06 | `[ReturnOrder] update instrument stock failed: instrumentID=%s err=%v` |
| A07 | `[ReturnOrder] write order status history failed: orderID=%s err=%v` |
| A08 | `[CancelOrder] update order status failed: orderID=%s err=%v` |
| A09 | `[AdminUpdateOrder] update order failed: orderID=%s tenantID=%s err=%v`（用 `res.Error`） |
| A10 | `[CreateOrder] create shadow user failed: userID=%s err=%v` |
| A11 | `[CreateOrder] create order failed: instrumentID=%s userID=%s err=%v` |
| A12 | `[BatchCreateOrder] create shadow user failed: userID=%s err=%v` |
| A13 | `[ListContracts] query contracts failed: userID=%s err=%v` |
| A14 | `[PrepayOrder] create native order failed: orderType=%s user=%s outTradeNo=%s err=%v` |
| A15 | `[PrepayOrder] create jsapi order failed: orderType=%s user=%s outTradeNo=%s err=%v` |
| A16 | `[PrepayOrder] create renewal jsapi order failed: user=%s outTradeNo=%s err=%v` |
| A17 | `[PrepayOrder] create membership jsapi order failed: user=%s sessionFlow=%v outTradeNo=%s err=%v` |
| A18 | `[QueryPayment] query wechat order failed: outTradeNo=%s err=%v` |
| B01-B04 | `[BatchCreateOrders] create order / link guarantor / create contract / reserve instrument failed: instrumentID=%s err=%v`（B02 另带 `guarantorID=%s`） |
| C01 | `[PrepayOrder] missing order id: orderType=%s user=%s`（无 `err`：该分支是请求校验失败，不是上游失败） |

#### 3.2 文案改动（5 条，与同族既有分支逐字一致）

| ID | 旧 | 新 |
|---|---|---|
| B01 | `创建订单失败，乐器 " + item.InstrumentID` | `创建订单失败，请稍后重试`（= `CreateOrder` A11 文案） |
| B02 | `关联担保人失败，乐器 " + item.InstrumentID` | `关联担保人失败，请稍后重试`（= `CreateOrder` 同名分支） |
| B03 | `创建合同失败，乐器 " + item.InstrumentID` | `创建合同失败，请稍后重试`（= `CreateOrder` 同名分支） |
| B04 | `锁定乐器库存失败，乐器 " + item.InstrumentID` | `锁定乐器库存失败，请稍后重试`（= `CreateOrder` 同名分支） |
| C01 | `缺少业务单据标识，无法发起支付，业务类型为 " + req.OrderType` | `缺少业务单据标识，无法发起支付` |

#### 3.3 测试文件 `backend/handlers/error_log_3013_test.go`

- **回调匹配口径**：`Statement.Parse` 在回调执行前已把 `Statement.Table` 置为模型表名，故回调可按 `Statement.Table` 精确匹配；`createOrderWithNo` 只在 unique violation 时重试，注入的哨兵错误非 unique violation → 立即返回（A11/B01 必定命中 500）。
- **注入工具（仅测试代码，生产路径零改动）**：`install3013(t, db, op, table, nth, sentinel)` → 在 `db.Callback().Create()/Update()/Query().Before("gorm:xxx")` 注册 `testkit3013:<op>:<table>`，命中 `Statement.Table == table` 的第 `nth` 次时 `tx.AddError(sentinel)`；`t.Cleanup` 用 `Remove(名字)` 撤销。`sentinel = errors.New("testkit3013 upstream failure: <case>")`。
- **日志捕获**：`log.SetOutput(&buf)` + `t.Cleanup` 还原（沿用 `client_error_test.go:160` / `iam_orphan_2364_test.go:105` 既有模式）。
- **23 例（每例一个 `t.Run`，结果行 `CASE=<ID> STATUS=… CODE=… LOG_RAW=… RAW_IN_MSG=… ID_TOKEN_IN_MSG=… VERDICT=PASS`）**：

| ID | seed / 注入（精确） |
|---|---|
| A01 | 空表；注入 `Query(orders,#1)`；`GET /api/orders/:id`（任意 uuid） |
| A02 | seed 用户+乐器+`orders(status=reserved,tenant_id,user_id)`；注入 `Update(orders,#1)` |
| A03 | 同 A02；body `{"delivery_address":"北京市朝阳区测试路 1 号"}`；注入 `Update(orders,#2)`（第 1 次 status=paid 放行） |
| A04 | 同 A02 但 `orders.status=paid`；注入 `Update(orders,#1)` |
| A05 | seed `users(iam_sub=<ctx user>)` + `orders(status=in_lease,user_id=<local id>,instrument_id)`；注入 `Update(orders,#1)` |
| A06 | 同 A05；注入 `Update(instruments,#1)` |
| A07 | 同 A05（不带 photos）；注入 `Create(order_status_history,#1)` |
| A08 | 同 A02（reserved）；注入 `Update(orders,#1)`（instrument 的 update 不受影响） |
| A09 | ctx tenant；body `{"status":"paid"}`（合法字段，`updates` 非空）；注入 `Update(orders,#1)` |
| A10 | `testutil.SeedVerifiedCustomer`；注入 `Query(users)` 且 `len(Statement.Selects)==0` 的第 2 次（#1 = `EnsureLocalUser` 的 `iam_sub` 查询，#2 = `where id = ?`）→ 进入影子用户分支，`Create(users)` 因主键冲突真实失败 |
| A11 | `SeedTenantFK`+`SeedSiteFK`+`SeedVerifiedCustomer`+`instruments(stock_status=available, pricing JSON)`；body `{"instrument_id","start_date":"2024-01-01","end_date":"2024-01-15"}`；注入 `Create(orders,#1)` |
| A12 | 同 A11 + 已实名；注入同 A10（`CheckIdentityForOrder` 走 `Select(...)` 查询，不参与 Select-less 计数） |
| A13 | 空表；注入 `Query(electronic_contracts,#1)`；`GET /api/user/contracts` |
| A14 | seed `orders`；body `{"order_type":"rent","order_id":"<seeded>","amount":10}`、无 `open_id`、UA 非 weapp；`wechatpay.SetClientForTesting(失败桩, &Config{})`；`services.SetIAMInternalURLForTesting("http://127.0.0.1:1")`（`t.Cleanup` 置空）保证 openid 回填快速失败不阻断 |
| A15 | 同 A14 + `"open_id":"o3013"`（走 jsapi） |
| A16 | body `{"order_type":"renewal","amount":10,"open_id":"o3013"}`（`order_id` 空 → 跳过 days 回填） |
| A17 | body `{"order_type":"membership","amount":10,"open_id":"o3013"}`（非 sessionFlow） |
| A18 | seed `order_payment_records(out_trade_no="T3013")`；body `{"out_trade_no":"T3013"}`；桩 `QueryOrder` 返错 |
| B01-B04 | 同 A11 seed（B02 额外：`instruments(deposit=500, deposit_reduced=100)` + 2 条 `guarantors(user_id=<ctx>)` + body `deposit_tier=reduced`、`deposit_credit_path=payscore`、`guarantor_ids=[g1,g2]`）；分别注入 `Create(orders,#1)` / `Create(order_guarantors,#1)` / `Create(electronic_contracts,#1)` / `Update(instruments,#1)`；入口 `POST /api/user/orders/batch` |
| C01 | body `{"order_type":"rent","amount":10}`（无 `order_id`）；断言 400 + `40002` + 文案无 `rent`；日志含 `orderType=rent` |

- 每例断言（`require`，失败即 FAIL）：HTTP 500（C01 为 400）、`code` 50000（C01 40002）、`message` 逐字等于 §3.1/§3.2 目标文案、`message` 不含 sentinel、不含 UUID 形态（`[0-9a-f]{8}-`）、不含枚举词（`rent`/`renewal`/`membership`）、缓冲区含 sentinel（C01 含 `orderType=rent`）。

#### 3.4 证据执行器 `scripts/verify-3013.sh`

模式 `r1`–`r4`，产物落 `docs/evidence/3013/`，首行 provenance（`# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=<true|false>`），末行 `# RESULT=PASS|FAIL`；`dirty=true` 判失败；重命令经 `scripts/heavy-run.sh`。

- `r1`（静态完整性）：对 3 文件的 23 个目标站点，逐站点断言「`c.JSON` 上一行（±3 行窗口）存在 `log.Print`」；统计 `SITES_EXPECTED/SITES_WITH_LOG/LOG_WITH_ERR/LOG_WITH_ORDERTYPE/FROZEN_MESSAGE_SITES`（18 条冻结文案按 9/4/5 逐文件计数）；断言 `ID_CONCAT_IN_MESSAGE=0`（无 `+ item.InstrumentID`）与 `ENUM_TOKEN_IN_MESSAGE=0`（无 `业务类型为 " +`）。
- `r2`（运行时双证据）：`go test ./handlers -run '^TestErrorLog3013_' -count=1 -v`，从输出聚合 `CASES_TOTAL/CASES_PASS/CASES_FAIL/HTTP_500_CASES/HTTP_400_CASES/LOG_RAW_HIT/LOG_ORDERTYPE_HIT/RESP_RAW_LEAK/ID_TOKEN_IN_RESP`，并保留逐例 `CASE=...` 行。
- `r3`（构建/编译冒烟）：`go build ./...` + `go test ./handlers -run '^$' -count=1`。
- `r4`（闸门不回退）：`bash scripts/scan-ascii-messages.sh --check` 与 `--report`，断言 `SCAN_EXIT=0`、`NEW=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`。

## 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 23 站点日志完整性 + 文案去裸标识（静态） | `scripts/verify-3013.sh`、`backend/handlers/order.go`、`backend/handlers/user_rental.go`、`backend/handlers/wechatpay_prepay.go` | `bash scripts/verify-3013.sh r1` | 修后 HEAD（3 文件已改、日志紧贴响应） | 后端（静态） | `SITES_EXPECTED=23`、`SITES_WITH_LOG=23`、`LOG_WITH_ERR=22`、`LOG_WITH_ORDERTYPE=1`、`FROZEN_MESSAGE_SITES=18`、`ID_CONCAT_IN_MESSAGE=0`、`ENUM_TOKEN_IN_MESSAGE=0` | R1 |
| R2 23 例运行时双证据：同一请求失败响应 + 日志含上游原文 + 原文不外溢 | `backend/handlers/error_log_3013_test.go`、`scripts/verify-3013.sh` | `bash scripts/verify-3013.sh r2`（内部 `go test ./handlers -run '^TestErrorLog3013_'`） | 真实测试库 + GORM 回调注入 / `wechatpay` 桩客户端 | 后端（handlers） | `CASES_TOTAL=23`、`CASES_PASS=23`、`CASES_FAIL=0`、`HTTP_500_CASES=22`、`HTTP_400_CASES=1`、`LOG_RAW_HIT=22`、`LOG_ORDERTYPE_HIT=1`、`RESP_RAW_LEAK=0`、`ID_TOKEN_IN_RESP=0` | R2 |
| R3 构建与编译冒烟 | `backend/handlers/order.go`、`backend/handlers/user_rental.go`、`backend/handlers/wechatpay_prepay.go` | `bash scripts/verify-3013.sh r3` | 修后干净工作树 | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R3 |
| R4 ASCII/表达式闸门不回退（本单不新增纯 ASCII 文案、不新增 err 直出） | `backend/handlers/wechatpay_prepay.go`、`scripts/verify-3013.sh` | `bash scripts/verify-3013.sh r4` | 修后 HEAD 与已提交文案 | 仓库 | `SCAN_EXIT=0`、`NEW=0`、`NEW_EXPR=0`、`PARSE_ERROR=0` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `origin/develop@5f3604b28` 的 3 个 handler 文件（23 站点见 §0 表）+ 修后 HEAD | `bash scripts/verify-3013.sh r1` | `docs/evidence/3013/R1-static.txt` | 首行 provenance；`SITES_EXPECTED=23`、`SITES_WITH_LOG=23`、`LOG_WITH_ERR=22`、`LOG_WITH_ORDERTYPE=1`、`FROZEN_MESSAGE_SITES=18`、`ID_CONCAT_IN_MESSAGE=0`、`ENUM_TOKEN_IN_MESSAGE=0`、`R1_OK=1`；末行 `# RESULT=PASS` | 任一站点的 `c.JSON` 上方 3 行内无 `log.Print`（`SITES_WITH_LOG<23`）；文案重新拼接 `+ item.InstrumentID`（`ID_CONCAT_IN_MESSAGE>0`）或 `业务类型为 " +`（`ENUM_TOKEN_IN_MESSAGE>0`）；18 条冻结文案被改写（`FROZEN_MESSAGE_SITES<18`）→ FAIL |
| R2 | §3.3 的 23 例（每例 seed + 注入 op/表/第 N 次 + 期望文案已逐行固定）；真实测试库（`POSTGRES_*` 可覆盖，不可达即硬失败，禁 skip）；`wechatpay.SetClientForTesting` 失败桩 | `bash scripts/verify-3013.sh r2` | `docs/evidence/3013/R2-runtime.txt` | `CASES_TOTAL=23`、`CASES_PASS=23`、`CASES_FAIL=0`、`HTTP_500_CASES=22`、`HTTP_400_CASES=1`、`LOG_RAW_HIT=22`、`LOG_ORDERTYPE_HIT=1`、`RESP_RAW_LEAK=0`、`ID_TOKEN_IN_RESP=0`、`R2_OK=1`；逐例 `CASE=<ID>` 行齐全；末行 `# RESULT=PASS` | 注入未生效导致返回 200（`HTTP_500_CASES<22`）；日志缺上游原文（`LOG_RAW_HIT<22`）；响应体回显注入原文（`RESP_RAW_LEAK>0`）或出现 UUID/枚举（`ID_TOKEN_IN_RESP>0`）→ FAIL（修前该分支没有任何日志，见 §5 红绿） |
| R3 | 修后干净工作树（`dirty=false`） | `bash scripts/verify-3013.sh r3` | `docs/evidence/3013/R3-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`R3_OK=1`；末行 `# RESULT=PASS` | 构建非 0 或编译冒烟非 0 → FAIL |
| R4 | 修后 HEAD；修前基线 `docs/ops/ascii-message-baseline.txt` 不变 | `bash scripts/verify-3013.sh r4` | `docs/evidence/3013/R4-ascii.txt` | `SCAN_EXIT=0`、`NEW=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`、`R4_OK=1`；末行 `# RESULT=PASS` | 新增纯 ASCII 文案（`NEW>0`）或新增 `err.Error()` 直出表达式（`NEW_EXPR>0`）或取值解析失败（`PARSE_ERROR>0`）→ FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；`commit` 必须是本单最新 `fix(issue-3013)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `# RESULT=PASS|FAIL` 收；`R2` 段内 `CASE=` 行按 §0 的 A01…C01 顺序。
- **ID set**：`R1`/`R2` 的站点与用例集合必须与 §0 表逐字对应（23 个），不得多、不得少。
- **language**：token 名全大写英文；值只允许 `0/1/<整数>/固定枚举`。
- **derived values**：`LOG_RAW_HIT`/`CASES_PASS` 由测试输出聚合得出，不得由断言文本推断（禁止手写常量）。
- **negative**：见各行 negative 列，均以 token 形式固定；注入负例（删一条 log / 恢复 UUID 拼接）在 §5 红绿实证中登记。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3013/R1-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3013/R2-runtime.txt` | 同上 |
| `docs/evidence/3013/R3-build.txt` | 同上 |
| `docs/evidence/3013/R4-ascii.txt` | 同上 |
| `docs/evidence/3013/pre-ready-3013.json` | gate JSON（`RESULT: PASS` 报告） |

- `docs/evidence/3013/evidence.json`：`schema_version=1`、`issue=3013`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|-------|------|------|------|------|------|--------|
| R1 | `bash scripts/verify-3013.sh r1` | `docs/evidence/3013/R1-static.txt` | exit 0；首行 provenance；`SITES_EXPECTED=23`、`SITES_WITH_LOG=23`、`LOG_WITH_ERR=22`、`LOG_WITH_ORDERTYPE=1`、`FROZEN_MESSAGE_SITES=18`、`ID_CONCAT_IN_MESSAGE=0`、`ENUM_TOKEN_IN_MESSAGE=0`、`R1_OK=1`；末行 `# RESULT=PASS` | 8 个 token 全为期望值 | 任一站点缺 log（`SITES_WITH_LOG<23`）、文案重回 UUID/枚举拼接（`ID_CONCAT_IN_MESSAGE>0` 或 `ENUM_TOKEN_IN_MESSAGE>0`）、18 条冻结文案被改（`FROZEN_MESSAGE_SITES<18`）→ FAIL | dev |
| R2 | `bash scripts/verify-3013.sh r2` | `docs/evidence/3013/R2-runtime.txt` | exit 0；`CASES_TOTAL=23`、`CASES_PASS=23`、`CASES_FAIL=0`、`HTTP_500_CASES=22`、`HTTP_400_CASES=1`、`LOG_RAW_HIT=22`、`LOG_ORDERTYPE_HIT=1`、`RESP_RAW_LEAK=0`、`ID_TOKEN_IN_RESP=0`、`R2_OK=1`；末行 `# RESULT=PASS` | 10 个 token 全为期望值 | 注入未生效（`HTTP_500_CASES<22`）、日志缺原文（`LOG_RAW_HIT<22`）、响应回显原文（`RESP_RAW_LEAK>0`）、响应含 UUID/枚举（`ID_TOKEN_IN_RESP>0`）→ FAIL | dev |
| R3 | `bash scripts/verify-3013.sh r3` | `docs/evidence/3013/R3-build.txt` | exit 0；`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`R3_OK=1`；末行 `# RESULT=PASS` | 2 个 token 均为 0 | 构建或编译冒烟非 0 → FAIL | dev |
| R4 | `bash scripts/verify-3013.sh r4` | `docs/evidence/3013/R4-ascii.txt` | exit 0；`SCAN_EXIT=0`、`NEW=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`、`R4_OK=1`；末行 `# RESULT=PASS` | 4 个 token 全为期望值 | 新增纯 ASCII 文案或 `err.Error()` 直出表达式、或解析失败 → FAIL | dev |

### Workload

- Size: M
- Basis: 3 个 handler 文件（各加少量日志 + 5 条文案）+ 1 个测试文件（23 例）+ 1 个证据脚本 + 4 条合同行；无 migration、无 API 契约变更、无跨仓依赖
- Confidence: medium（A10/A12 依赖「users 查询序号」与 GORM 回调匹配；B02 依赖 reduced 押金档 + 2 担保人 seed，序号漂移会显式 FAIL 并在计划外暴露）

## Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | A 组 18 条文案**逐字冻结**（#2797 合同），本单只加日志；B 组 4 条改为与 `CreateOrder` 同名分支逐字一致的固定文案；C 组去掉「业务类型为 `<enum>`」后缀 | #2797 冻结合同 + 同族一致性 |
| D2 | 原始上游错误**只进日志**（`err=%v`），绝不回响应体；响应 message 固定中文且不含 UUID/枚举 —— 「用户面去英文」的正确配套是可诊断性，不是静默吞错 | #2942/#2560 方向 + 红线（静默吞错） |
| D3 | C01（40002 缺 order_id）不写 `err`（无上游错误），只记录 `orderType`：该分支是请求校验失败；日志保留被移除的枚举以便定位 | 本计划锁定（诊断价值，非噪音） |
| D4 | 不改 HTTP 状态 / 业务 code / 分支顺序；不改 `docs/ops/ascii-message-baseline.txt`（本单 5 条改动全含 CJK，扫描口径不变） | #2797 D2 + 基线纪律 |
| D5 | 注入机制只存在于测试文件（GORM 回调 + `wechatpay.SetClientForTesting`），生产代码路径零改动；回调名带 `testkit3013:` 且 `t.Cleanup` 移除 | 测试隔离（#2288 每例独立 *gorm.DB） |
| D6 | 全仓其余同类缺口（约 135 处 5xx 无日志）**不在本单**，见 Out of Scope；本单不静默扩张 | Acceptance Freeze |

## Out of Scope

- **全仓同类缺口**：`backend/handlers` 其余固定中文 5xx 无 `log.Printf` 的分支（本单 3 文件内尚有 `order.go:811/1198/1330/1813/1831`、`user_rental.go:752/877/914/939/959/966/971/1418/1662`、`wechatpay_prepay.go:148`；全仓约 135 处）——类级收敛需另立 Issue（Owner 决定优先级与批次），本单不覆盖。
- **剩余存量英文文案**（`user sync failed`、`failed to query pricing config`、`failed to save payment record` 等）属 #2778 其他子批 / L1 映射豁免，不在本单翻译。
- **不重构为统一 error helper**（保持最小 diff，避免把 23 处改动变成跨 50+ 分支的批量重构）。
- **不改前端**（`frontend-pc` / `frontend-mobile` 无对应映射；PC 的 `'查询订单失败'` 是客户端兜底常量）。
- **不改 `docs/spec/api/api.md` / `docs/spec/ui/ui.md`**：两份文档未规定这 11 条 message 的字面值（已 grep 核对）。
- **不跑全量 `go test ./...`**：按 #2651，单 Issue 只做 build + 定向 `-run` + 编译冒烟；批次全量由 gate wave 承担。

### Files（变更文件清单）

- `backend/handlers/order.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/error_log_3013_test.go`
- `scripts/verify-3013.sh`
- `docs/evidence/3013/R1-static.txt`
- `docs/evidence/3013/R2-runtime.txt`
- `docs/evidence/3013/R3-build.txt`
- `docs/evidence/3013/R4-ascii.txt`
- `docs/evidence/3013/evidence.json`
- `docs/evidence/3013/plan.md`
- `docs/evidence/3013/pre-ready-3013.json`

## Red-Green 红绿实证（计划即含验证）

| 行 | 修前（缺陷态）预期 | 修后（目标态） |
|---|---|---|
| R1 | 23 个目标站点无一有邻近日志（覆盖数 0）；4 处文案仍拼接乐器 UUID、1 处仍拼接 `order_type` → FAIL | 23 站点全有日志（22 条带 `err`、1 条带 `orderType`）；拼接计数 0；18 条冻结文案未变 → PASS |
| R2 | A 组 18 例日志命中数为 0（无日志）；B01-B04 响应文案含 UUID 形态；C01 响应文案含 `rent` → FAIL | 22 例日志命中上游原文、响应零原文外溢、响应零 UUID/枚举 → PASS |
| R3 | 修前亦可编译（本行守门回归，不承担红绿） | 构建与编译冒烟均为 0 → PASS |
| R4 | 修前存量冻结（新增计数 0）；本行防「为过闸门把文案改回英文或直出 err」 | 扫描 exit 0、新增纯 ASCII 0、新增 err 表达式 0、解析失败 0 → PASS |

另需在 Work Summary 记录两条**注入负例**（对 `tmp/` 副本操作，不改工作树）：① 删除 A05 的 `log.Printf` 后重跑 r1 → 覆盖数降为 22，判红；② 把 B01 文案改回 `"创建订单失败，乐器 " + item.InstrumentID` 后重跑 r1 → 拼接计数升为 1，判红。

## Dependencies

Dependencies: none

- 执行前置（非 Issue 依赖）：上游批次已合入 `origin/develop@5f3604b28`，本单以该树为基线。
- 环境前置：仓库既有真实测试库（`testfixtures.SetupTestDB`），不可达即硬失败（不 skip）。


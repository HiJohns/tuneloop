# Work Summary — #3013 5xx 固定中文文案分支补上游错误日志 + 去裸 UUID/枚举

**Issue**: #3013（Follow-up of #2797 Round 3）
**Branch**: issue-3013（worktree /home/coder/tmp/opencode-wt/tuneloop/wt-3013，base origin/develop b97118ab4）
**Fix commit**: 2b7fffcd8493867e80aa58ebc1d09d874e113c8f
**Plan**: Accepted Plan Rev 1，plan_sha256=58d2bad86edccfbcaebc384540b9dc39572c27bcdeb67a6606c3ca8d8b2dedfb

## 修改内容（23 站点，32 insertions / 5 deletions）

| 组 | 站点 | 变更 |
|---|---|---|
| A（18） | order.go ×9（GetOrder / PayOrder×2 / PickupOrder / ReturnOrder×3 / CancelOrder / AdminUpdateOrder）、user_rental.go ×4（CreateOrder×2 / BatchCreateOrder 影子用户 / ListContracts）、wechatpay_prepay.go ×5（PrepayOrder×4 / QueryPayment） | 在固定中文 5xx 返回**前**补 log.Printf（22 条带 err、1 条带 orderType），文案逐字不动（#2797 冻结） |
| B（4） | user_rental.go BatchCreateOrder：建订单 / 关联担保人 / 建合同 / 锁定库存 | 500 文案去掉裸乐器 UUID，改为与 CreateOrder 同名分支逐字一致的「…，请稍后重试」；日志补 instrumentID（B02 另带 guarantorID）与 err |
| C（1） | wechatpay_prepay.go PrepayOrder 缺 order_id 校验 | 40002 文案去掉「业务类型为 <enum>」；日志记录 orderType 与 user（该分支无上游 err） |

新增：
- backend/handlers/error_log_3013_test.go：23 例运行时双证据（A01–A18 / B01–B04 / C01），GORM 回调 testkit3013:<ID>:<op>:<table> 注入 + wechatpay.SetClientForTesting 失败桩；断言「固定中文响应 + 零上游原文/UUID/枚举外泄 + 日志含上游错误（C01 为 orderType）」。
- scripts/verify-3013.sh：r1（静态 23 站点覆盖 + 冻结文案计数 + 拼接计数）、r2（运行时聚合）、r3（build + 编译冒烟）、r4（ascii/表达式闸门）。

未改：18 条冻结文案、HTTP 状态与业务 code、分支顺序、docs/ops/ascii-message-baseline.txt、前端、其他同类缺口（Out of Scope，约 135 处）。

## 与计划的偏差（均已登记，未改变验收面）

1. B 组日志 tag 用真实 handler 名 `[BatchCreateOrder]`（计划 §3.1 表格写作 `[BatchCreateOrders]`，同文件既有日志亦为单数）；r1 按该拼写断言。
2. A10 / A12 的上游错误是**真实主键冲突**（计划 §3.3 即如此设计），测试断言日志含 `duplicate key` 而非注入哨兵；其余 21 例断言注入哨兵 / orderType。
3. C01 的机器行 `LOG_RAW=1` 含义是「其日志期望（orderType=rent）命中」；r2 把 C01 计入 LOG_ORDERTYPE_HIT、不计入 LOG_RAW_HIT（产物内含说明行）。
4. r1 以**唯一日志标记**定位站点再向下 ±3 行校验响应与文案（同名文案在 order.go 出现 6 次、在册 4 次，向上匹配有歧义）；覆盖度等价，删/重复日志仍判红。
5. `ID_CONCAT_IN_MESSAGE` 统计 500 终态拼接形态；user_rental 仍有 5 处 Out of Scope 的 40002/40900 拼接，另以信息行 `ID_CONCAT_ANY_NON500=5` 报告，不参与判定。
6. r3 的 `go test ./handlers -run '^$'` 因 TestMain 会克隆模板库，故 r3 同样导出 POSTGRES_* 与 TMPDIR。
7. 证据产物按计划要求 `dirty=false`：本文件所列 4 份产物均在 fix commit 之后、干净树上重新生成（未使用 ALLOW_DIRTY 覆盖）。

## 验证层级（#2651）

- no-full-gate：计划 Out of Scope 明确「不跑全量 go test ./...」，全量由批次波次承担；本单只跑定向命令。
- 本单仅跑：go build ./...（exit 0）+ go test ./handlers -run '^TestErrorLog3013_'（23/23 PASS）+ go test ./handlers -run '^$'（exit 0）+ ascii 闸门。
- 全量 go test ./... 由批次波次承担（Out of Scope 已声明）；未执行全量。

## Remote

remote: origin/issue-3013；fix=2b7fffcd8 pushed=yes；evidence=见下一次提交（随后 push）

## 红绿实证

两个注入负例（对 tmp/ 副本操作，工作树未改）：
1. 删除 A05 的 log.Printf → r1 得到 SITES_WITH_LOG=22、FROZEN_MESSAGE_SITES=17 → `# RESULT=FAIL`；恢复后 PASS。
2. 把 B01 文案改回「创建订单失败，乐器 」+ item.InstrumentID → ID_CONCAT_IN_MESSAGE=1 → FAIL；恢复后 PASS。

## Accepted Plan 对照

| 计划项 | 状态 |
|---|---|
| A 组 18 条补日志（文案冻结） | ✅ 18/18 |
| B 组 4 条去 UUID + 固定文案 + 日志 | ✅ 4/4 |
| C 组 1 条去枚举 + 日志 | ✅ 1/1 |
| 测试文件 23 例双证据 | ✅ 23/23 |
| scripts/verify-3013.sh r1–r4 | ✅ 4/4 PASS |
| 不改状态码/业务码/分支/基线/前端 | ✅ 已核对 diff |

## Evidence Contract（4/4 PASS）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | docs/evidence/3013/R1-static.txt |
| R2 | PASS | docs/evidence/3013/R2-runtime.txt |
| R3 | PASS | docs/evidence/3013/R3-build.txt |
| R4 | PASS | docs/evidence/3013/R4-ascii.txt |

关键 token（全部与计划期望一致）：SITES_EXPECTED=23、SITES_WITH_LOG=23、LOG_WITH_ERR=22、LOG_WITH_ORDERTYPE=1、FROZEN_MESSAGE_SITES=18、ID_CONCAT_IN_MESSAGE=0、ENUM_TOKEN_IN_MESSAGE=0；CASES_TOTAL=23、CASES_PASS=23、CASES_FAIL=0、HTTP_500_CASES=22、HTTP_400_CASES=1、LOG_RAW_HIT=22、LOG_ORDERTYPE_HIT=1、RESP_RAW_LEAK=0、ID_TOKEN_IN_RESP=0；BUILD_EXIT=0、COMPILE_SMOKE_EXIT=0；SCAN_EXIT=0、NEW=0、NEW_EXPR=0、PARSE_ERROR=0。

汇总 docs/evidence/3013/evidence.json（schema v1；build=1.0.2b7fffcd8、dirty=false、plan_sha256 同上、tooling_commit=ddd308ed）。

## 矩阵 n/n（4/4 PASS）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 23 站点日志完整性 + 文案去裸标识（静态） | PASS | docs/evidence/3013/R1-static.txt |
| R2 23 例运行时双证据：同一请求失败响应 + 日志含上游原文 + 原文不外溢 | PASS | docs/evidence/3013/R2-runtime.txt |
| R3 构建与编译冒烟 | PASS | docs/evidence/3013/R3-build.txt |
| R4 ASCII/表达式闸门不回退（本单不新增纯 ASCII 文案、不新增 err 直出） | PASS | docs/evidence/3013/R4-ascii.txt |

## 契约三向核对

| 方向 | 内容 | 结论 |
|---|---|---|
| Plan / API | 不改任何 API 契约：状态码、业务 code（50000/40002/40312…）与端点均不变；仅用户面 message 的 5 条字面量按计划 §3.2 调整（B01–B04、C01），docs/spec/api/api.md 未规定这 11 条 message 字面值 | 一致 |
| 文档 | 本单不改 docs/spec 与 docs/ops 基线；ascii 闸门 R4 证明基线未回退 | 一致 |
| handler / frontend | 3 个 handler 仅新增 log 与 5 条文案；前端无对应映射（PC 的「查询订单失败」是客户端兜底常量），未改前端 | 一致 |

## 已发现但不在本单范围

- `TestCreateOrder_NoRentDays_LegacyPath`（backend/handlers/user_rental_1762_test.go）在基线即返回 403 而非 201：夹具注入非空 tenant/org → middleware.IsStaffContext → CreateOrder 首行 40312（#2964 员工门控），在我改动的任何代码之前中止。属既有测试夹具漂移，与本单无关，未在本单修复（Out of Scope；如需处理应另立 Issue）。
- user_rental.go 仍有 5 处 40002/40900 拼接乐器 UUID（信息行 ID_CONCAT_ANY_NON500=5）；全仓约 135 处同类 5xx 无日志 —— 均属计划 Out of Scope，需另立 Issue 由 Owner 排优先级。

## Pre-ready gate

```
（见下方 gate 结果）
```

*Model: DeepSeek V4.1 Flash 1017*

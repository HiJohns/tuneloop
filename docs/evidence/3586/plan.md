## Accepted Plan (Rev 1)

Issue: #3586 — [Follow-up of #3551] 重复 damage pending 支付记录未在定损到账回调幂等关闭
Checks-Index: v1

Tags: bug, code:go, doc

> **selector**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,code:go,doc" --files "backend/handlers/wechatpay_callback.go,backend/handlers/wechatpay_prepay.go,backend/handlers/damage_pending_3586_test.go,scripts/verify-3586.sh,docs/cases/settlement-accounting-rules.md,docs/cases/lease.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`。
> * `WARN:CHECK_CAP dropped=import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md`；未选中模块按内联最小步骤承担：`SKIP:CHECK_NOT_SELECTED import-removal` 本单不改 import 语义、无死调用点删除；`SKIP:CHECK_NOT_SELECTED reachability` 内联：`applySideEffects` 的 `case "damage"` 与 `PrepayOrder` 的 `order_type=damage` 分支均为真实生产入口，R1/R2/R3 直接打生产函数/路由；`SKIP:CHECK_NOT_SELECTED silent-error-check` 内联：回调关闭 pending 失败必须 `return err` 触发事务回滚，prepay 记录落地失败返回 50000；`SKIP:CHECK_NOT_SELECTED test-and-audit-card` 内联：PG 测试覆盖正常、重复、负例、跨订单/跨类型隔离与回归；`SKIP:CHECK_NOT_SELECTED db-migration-check` 内联：无模型/DDL/迁移变更，只更新已有 `status` 列的 `pending -> closed`；`SKIP:CHECK_NOT_SELECTED core-doc-check` / `core-update-audit` / `design-doc-coverage` 内联：不改 API/UI/权限/账户生命周期/weapp 核心文档，仅同步 `docs/cases` 记账与用例口径。
> * `frontend-diag` 被标签选中但本单为后端 Go 支付记录幂等修复，不涉及前端运行时 JS 错误/Console/白屏；不请求前端 Console 截图，也不据前端猜测修改代码。
> * `enum-validation` 内联：`order_type='damage'` 与 `status='pending'/'paid'/'closed'` 均为既有枚举值，本单不新增枚举、不改变列约束。
> * **light 边界**：本轮 `/analyze` 只读 `gh` / `git show|log|diff|grep` / `sed` / `ls` / selector / plan-lint；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree、未连数据库。行为证据（R1–R5）由 `/work` 在 heavy 结点生成。
> * **前置**：父 Issue 的 Accepted Plan Rev 2 定损到账不自动退款修复必须先合入 `develop` 再执行本单；`/work` 开工先核对 `git grep -n 'func insertInitialTermVersion'` 与 `damage_payment_3551_test.go` 存在，若父 Issue 未合入则 HOLD，禁止在本单内重复或篡改父 Issue 修复。

## 0. 事实口径（只读核对）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 定损到账回调分支 | `backend/handlers/wechatpay_callback.go:393-439`（`applySideEffects` `case "damage"`） | 当前只执行 `addOrderCashPaid`、订单 `completed`、`executeRefund`（及定损单押金回填），**不关闭同订单其它 `status=pending` 的 damage 支付记录** |
| 同类已实现参照 | `backend/handlers/wechatpay_callback.go:429-437`（`case "loss"` `#1948`）、`:451-456`（`case "payment_shortfall"` `#1838`） | 两处均在到账副作用中幂等把同订单 pending 记录置 `closed`；damage 缺失对应步骤 |
| 重复 prepay 入口 | `backend/handlers/wechatpay_prepay.go:188-201`（新建 `OrderPaymentRecord{Status:"pending"}`）与 `:492-570` / `:580-630`（Native/JSAPI 下 `db.Create(&record)`） | 每次 prepay 直接新建一条 pending damage 记录，未复用/关闭既有 pending |
| AgreeDamage 占位记录 | `backend/handlers/appeal.go:697-715` | 需补缴时创建一条 `order_type="damage"`、`status="pending"`、`method="jsapi"` 的支付记录（`dm_...` 单号）；随后真正 prepay 又建一条 pending，形成两条 pending |
| 复测 DB 证据 | #3551 comment 2026-12-17T01:07:22Z（`YL20261217-002`，order `e44d2ff8-d2d2-4d9f-83f2-6bf18381732f`） | 同毫秒存在一条 damage `20` 分 `paid` 与一条 damage `20` 分 `pending`；paid 到账后 pending 仍悬挂 |
| 现有测试盲区 | `backend/handlers/settlement_1855_test.go`、`damage_notify_detail_1858_test.go`、`prepay_shortfall_test.go`、`instrument_loss_test.go` | 未覆盖 damage 到账关闭 pending、重复回调不重复入账、重复 damage prepay 去重、跨订单/跨类型隔离 |
| #3551 已冻结语义 | `docs/evidence/3551/plan.md` Decision Lock D-4 / Out of Scope；Parent `#3551` Accepted Plan Rev 2 | 本单只做 damage pending 幂等/关闭与重复 prepay 防护；不得修改 `computeSettlement`、`order_term_version`、`executeRefund` 语义与 `#3551` 验收合同 |
| 用例/规则文档 | `docs/cases/settlement-accounting-rules.md` §4；`docs/cases/lease.md` L-04B | 需补充 damage 到账关闭 pending、重复 prepay 只留最新 pending 的口径 |

## 1. 实现设计

### 1.1 到账回调幂等关闭同订单其余 pending damage 记录

`backend/handlers/wechatpay_callback.go`：

1. 新增包内 helper（供回调与 prepay 共用）：
   ```go
   // closePendingDamagePaymentRecords 关闭同订单仍 pending 的 damage 记录。
   // excludeID 非空时跳过该记录（当前到账的 paid 记录自身绝不被关闭）。
   func closePendingDamagePaymentRecords(tx *gorm.DB, orderID, excludeID string) error {
       q := tx.Model(&models.OrderPaymentRecord{}).
           Where("order_id = ? AND order_type = ? AND status = ?", orderID, "damage", "pending")
       if excludeID != "" {
           q = q.Where("id <> ?", excludeID)
       }
       return q.Update("status", "closed").Error
   }
   ```
2. `applySideEffects` 的 `case "damage"`：在 `record.OrderID != nil` 且 `addOrderCashPaid` 之后、订单 `completed` 更新之前（或紧邻 `addOrderCashPaid` 之后）调用 `closePendingDamagePaymentRecords(tx, *record.OrderID, record.ID)`；返回 error 必须 `return err` 让事务回滚（不静默）。
3. 关闭条件严格限定 `order_id = 当前订单`、`order_type = 'damage'`、`status = 'pending'`、`id <> 当前记录 ID`：
   - 已 `paid` 记录及其金额不变；
   - 同订单 `payment_shortfall` / `loss` / `rent` 等其它 `order_type` 的 pending 不被触碰；
   - 其它订单的 damage pending 不被触碰；
   - 当前到账记录即使测试直接以内存 `record`（DB 行仍 pending 或已 paid）调用 `applySideEffects`，也因 `id <> record.ID` 不被关闭。
4. 不改 `executeRefund`、`computeSettlement`、`order_term_version` 及 `#3551` 冻结语义；定损到账仅补齐应付时仍不产生退款记录/退款调用（#3551 R5）。

### 1.2 防止重复 prepay 产生多条 pending damage 记录

`backend/handlers/wechatpay_prepay.go`：

1. 新增 helper（与 1.1 同包，便于复用 `closePendingDamagePaymentRecords`）：
   ```go
   // createPendingDamageRecord 在订单行锁事务内关闭旧 pending damage 并落新 pending。
   // 不新增 DDL；行锁串行化同订单并发 prepay，避免并行窗口产生两条 pending。
   func createPendingDamageRecord(db *gorm.DB, record *models.OrderPaymentRecord, orderID string) error {
       return db.Transaction(func(tx *gorm.DB) error {
           var locked models.Order
           if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).
               Select("id").Where("id = ?", orderID).First(&locked).Error; err != nil {
               return err
           }
           if err := closePendingDamagePaymentRecords(tx, orderID, ""); err != nil {
               return err
           }
           return tx.Create(record).Error
       })
   }
   ```
2. 在 `case "rent", "repair", "damage", "payment_shortfall", "loss":` 的 Native 成功落库与 JSAPI 成功落库两处，`req.OrderType == "damage"` 时改用 `createPendingDamageRecord(db, &record, effectiveOrderID)`；其它 `order_type` 保持原 `db.Create(&record)` 路径。失败分支（`Status="failed"`）不关闭旧 pending，不产生新的 pending。
3. 零金额 waiver 分支（`baseAmount == 0`）保持既有 `tx.Create(&record)` + `applySideEffects` 路径；`applySideEffects` 的 1.1 已关闭旧 pending（`excludeID=record.ID`）， waived 新记录自身保持 `paid`。
4. 选择「清理旧 pending + 新建最新 pending」而非复用旧 `out_trade_no`：每次 prepay 新单号可避免微信侧重复单号冲突与金额变更冲突；订单行锁保证并发 prepay 串行化。不新增唯一索引/DDL 迁移（避免扩大为 database schema 变更）。

### 1.3 PG 测试（`backend/handlers/damage_pending_3586_test.go`，只用 `testfixtures.SetupTestDB`）

测试统一使用 `testfixtures.SetupTestDB(t)`，订单 fixture 走 `testfixtures.SeedOrderParents`，退款 stub 用 `wechatpay.SetClientForTesting` + `t.Cleanup(wechatpay.ResetGlobalForTesting)`；不 `gorm.Open`、不 DDL、不 TRUNCATE。

- `TestDamagePendingClosure3586_Callback`（R1）：
  - fixture：#3551 R5 同形订单（1 天 ¥1、0 押金、rent 100 分 paid、`insertInitialTermVersion` 生成 v1 分单位、damage 20 分已落库 paid），另落一条同毫秒 damage 20 分 `pending`（模拟 `AgreeDamage`/重复 prepay），再落同订单 `payment_shortfall` pending 一条、另一订单 damage pending 一条；调用 `applySideEffects(db, &damageRec, now)`。
  - 断言：该订单 pending damage 计数=0；closed damage 计数=1；paid damage 计数=1 且金额仍 20 分；订单 `completed`、`cash_paid=120`；无 `order_refund_records`、退款 stub 调用=0；同订单其它 `order_type` pending 仍=1；其它订单 damage pending 仍=1。
  - 打印 token：`DMG3586_CALLBACK_PENDING_LEFT`、`DMG3586_CALLBACK_CLOSED_DUP`、`DMG3586_CALLBACK_PAID_DAMAGE`、`DMG3586_CALLBACK_PAID_AMOUNT_CENTS`、`DMG3586_CALLBACK_ORDER_COMPLETED`、`DMG3586_CALLBACK_CASH_PAID_CENTS`、`DMG3586_CALLBACK_REFUND_RECORDS`、`DMG3586_CALLBACK_REFUND_CALLS`、`DMG3586_CALLBACK_OTHER_TYPE_PENDING`、`DMG3586_CALLBACK_OTHER_ORDER_PENDING`。
- `TestDamagePendingClosure3586_RepeatCallback`（R2）：
  - fixture：同形订单，一条 damage 20 分 pending（待支付当前记录，带 `OutTradeNo`）+ 一条同毫秒/pending damage 副本 + 同订单其它 `order_type` pending；对当前记录调用 `processPaymentCallback` 两次（相同 `CallbackResult`，`Success=true`、金额 20 分）；`services.SetShippingBackoffsForTesting([]time.Duration{0})` + cleanup 避免虚拟发货重试等待。
  - 断言：两次均返回 true；第一次后 `cash_paid=120`、paid damage 计数=1、pending damage=0、closed damage=1；第二次后 `cash_paid` 仍=120（不重复入账）、paid damage 仍=1、pending/closed 计数不变（不误改其它记录）、其它 `order_type` pending 仍=1。
  - 打印 token：`DMG3586_REPEAT_FIRST_OK`、`DMG3586_REPEAT_SECOND_OK`、`DMG3586_REPEAT_CASH_PAID_CENTS`、`DMG3586_REPEAT_PAID_DAMAGE`、`DMG3586_REPEAT_PENDING_LEFT`、`DMG3586_REPEAT_CLOSED_DUP`、`DMG3586_REPEAT_OTHER_TYPE_PENDING`。
- `TestDamagePendingDedup3586_Prepay`（R3）：
  - fixture：种子用户 + 合法订单（供租户推导与 FK）+ 初始 `AgreeDamage` 形态的 damage 20 分 pending 记录 + 一条 damage 20 分 paid 记录 + 同订单 `loss` pending 一条 + 另一订单 damage pending 一条；`wechatpay.SetClientForTesting(stubJSAPIClient{}, &wechatpay.Config{NotifyURL:...})`；客户 JWT + `X-Client-Platform: browser`（Native 分支）。
  - 连续调用两次 `POST /api/pay/prepay`（`order_type=damage`、`order_id`、`amount=0.20`）：每次 HTTP 200 + code 20000；第一次后该订单 pending damage=1、closed damage=1；第二次后 pending damage=1、closed damage=2、最新 pending 的 `out_trade_no` 与旧 pending 单号不同；paid damage 记录仍=1（金额不变）；同订单 loss pending 仍=1；其它订单 damage pending 仍=1。
  - 打印 token：`DMG3586_PREPAY_PENDING_AFTER_1`、`DMG3586_PREPAY_PENDING_AFTER_2`、`DMG3586_PREPAY_CLOSED_AFTER_2`、`DMG3586_PREPAY_PAID_KEPT`、`DMG3586_PREPAY_OTHER_TYPE_PENDING`、`DMG3586_PREPAY_OTHER_ORDER_PENDING`、`DMG3586_PREPAY_OUTTRADE_ROTATED`。
- 回归（R4，由 `scripts/verify-3586.sh r4` 运行）：
  - `cd backend && go build ./...`；
  - 既有测试：`TestDamagePayment3551_NoAutoRefund`、`TestPrepayShortfall_OREZ`、`TestInstrumentLoss_ShortfallPayCallback`、`TestApplySideEffects_DamageWaive_NoRollback`、`TestGiftCallbackPersist_3521`。
- 文档同步（R5）：
  - `docs/cases/settlement-accounting-rules.md` §4 追加 damage pending 幂等/重复 prepay 口径；
  - `docs/cases/lease.md` L-04B 关键规则追加同一口径。

### 1.4 证据 runner

- 新增 `scripts/verify-3586.sh`（`r1|r2|r3|r4|r5`），必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3586` 收尾；沿用 `verify-3551.sh` 模式：`. scripts/go-test-guard.sh` 零用例守卫、重型命令经 `heavy-run.sh --scope host`、产出一行 provenance + 合同 token + `RESULT: PASS|FAIL`；`TUNELOOP_TEST_DB` 默认 `tuneloop_test_3586`。
- 模式：r1 跑 `^TestDamagePendingClosure3586_Callback$`；r2 跑 `^TestDamagePendingClosure3586_RepeatCallback$`；r3 跑 `^TestDamagePendingDedup3586_Prepay$`；r4 跑 `go build ./...` 与既有回归测试；r5 静态 grep 两个文档的规则句子。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| M1 定损到账回调幂等关闭同订单其余 pending damage 记录 | `backend/handlers/wechatpay_callback.go`、`backend/handlers/damage_pending_3586_test.go` | `applySideEffects` 的 `case "damage"`（`bash scripts/verify-3586.sh r1`） | 1 天 ¥1 订单 rent 100 分 paid + damage 20 分 paid + 同毫秒 damage 20 分 pending；另有其它类型/其它订单 pending | backend（Go + PG 测试库） | 该订单 pending damage=0、closed damage=1、paid damage=1 且金额 20 分；订单 completed、cash_paid=120；退款记录=0、退款调用=0；其它类型/其它订单 pending 保持 1 | `docs/evidence/3586/R1-damage-callback-closes-pending.txt`（R1） |
| M2 重复支付回调幂等 | `backend/handlers/wechatpay_callback.go`、`backend/handlers/damage_pending_3586_test.go` | `processPaymentCallback` 连续两次相同 damage 回调（`bash scripts/verify-3586.sh r2`） | damage 20 分 pending（当前记录）+ damage pending 副本；重复回调两次 | backend（Go + PG 测试库） | 两次回调均成功；cash_paid=120 不变；paid damage=1、pending=0、closed=1；其它类型 pending=1 | `docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt`（R2） |
| M3 重复 damage prepay 只保留最新 pending | `backend/handlers/wechatpay_prepay.go`、`backend/handlers/damage_pending_3586_test.go` | `POST /api/pay/prepay`（`order_type=damage`，Native 两次，`bash scripts/verify-3586.sh r3`） | 已有 1 条 damage pending（AgreeDamage 占位）+ 1 条 paid damage；同订单 loss pending + 另一订单 damage pending | backend（Go + PG 测试库） | 第一次/第二次后该订单 pending damage 均为 1；第二次后 closed damage=2；新 pending 单号与旧不同；paid damage 保持 1；其它类型/其它订单 pending=1 | `docs/evidence/3586/R3-damage-prepay-dedup.txt`（R3） |
| M4 编译与既有支付/定损/补缴/丢失/乐币回调回归 | `backend/handlers/wechatpay_callback.go`、`backend/handlers/wechatpay_prepay.go` | `bash scripts/verify-3586.sh r4` | fix commit 后干净工作树 | backend（Go + PG 测试库） | `go build ./...` exit 0；#3551 damage 不自动退款、#1838 prepay shortfall、#1948 loss callback、#1855 damage waived、#3521 乐币回调 既有测试均 exit 0 | `docs/evidence/3586/R4-build-regression.txt`（R4） |
| M5 结算记账与定损支付用例文档同步 | `docs/cases/settlement-accounting-rules.md`、`docs/cases/lease.md` | `bash scripts/verify-3586.sh r5` | fix commit 后工作树 | docs（Markdown） | 规则文档含 damage 到账关闭 pending、重复 prepay 旧 pending 置 closed；lease L-04B 含同口径规则 | `docs/evidence/3586/R5-docs.txt`（R5） |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| M1 | 1 天 ¥1 订单（rent 100 分 paid、cash_paid=100、damage 20 分 paid、另一条同毫秒 damage 20 分 pending、同订单 payment_shortfall pending、另一订单 damage pending）；`DamageReport.DepositDeducted=20`；`insertInitialTermVersion` | `bash scripts/verify-3586.sh r1`（`applySideEffects` damage case） | `docs/evidence/3586/R1-damage-callback-closes-pending.txt` |
| M2 | 1 天 ¥1 订单（rent 100 分 paid、cash_paid=100、当前 damage 20 分 pending + 副本 damage 20 分 pending + 同订单 payment_shortfall pending） | `bash scripts/verify-3586.sh r2`（`processPaymentCallback` 相同结果调用两次） | `docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt` |
| M3 | 订单 + 1 条 AgreeDamage 形态 damage 20 分 pending + 1 条 paid damage 20 分 + 同订单 loss pending + 另一订单 damage pending；browser Native prepay 两次 | `bash scripts/verify-3586.sh r3`（`POST /api/pay/prepay` order_type=damage） | `docs/evidence/3586/R3-damage-prepay-dedup.txt` |
| M4 | fix commit 后干净工作树 | `bash scripts/verify-3586.sh r4` | `docs/evidence/3586/R4-build-regression.txt` |
| M5 | 仓库内 `docs/cases/settlement-accounting-rules.md` 与 `docs/cases/lease.md`（fix commit 后） | `bash scripts/verify-3586.sh r5` | `docs/evidence/3586/R5-docs.txt` |

### Assertions

- headers：每条产物首行严格为 `# build=1.0.<short> # commit=<sha> # dirty=false`（`verify_lib_provenance` 生成；`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；同一合同 token 在单条产物内只出现 1 次；runner 自检输出中不得出现 `FAIL`、`ERROR`、`MISMATCH`、`ANOMALY` 结论（出现即该行失败）。
- ID set：R1 见合同 10 token；R2 见合同 7 token；R3 见合同 7 token；R4 见合同 6 token；R5 见合同 3 token；不得出现计划外合同 token。
- language：token 行由 `verify_lib_emit` / Go 测试 stdout 输出 `NAME=<整数>`；`RESULT:` 行逐字一致。
- derived values：R1 `PENDING_LEFT=0`、`CLOSED_DUP=1`、`PAID_DAMAGE=1`、`PAID_AMOUNT_CENTS=20`、`ORDER_COMPLETED=1`、`CASH_PAID_CENTS=120`、`REFUND_RECORDS=0`、`REFUND_CALLS=0`、`OTHER_TYPE_PENDING=1`、`OTHER_ORDER_PENDING=1`；R2 两个回调成功=1、`CASH_PAID_CENTS=120`、`PAID_DAMAGE=1`、`PENDING_LEFT=0`、`CLOSED_DUP=1`、`OTHER_TYPE_PENDING=1`；R3 `PENDING_AFTER_1=1`、`PENDING_AFTER_2=1`、`CLOSED_AFTER_2=2`、`PAID_KEPT=1`、`OTHER_TYPE_PENDING=1`、`OTHER_ORDER_PENDING=1`、`OUTTRADE_ROTATED=1`；R4 所有 exit=0；R5 三个文档规则 token=1。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 仅统计 tracked 产品/文档文件，排除 `docs/evidence/3586` 与 `tmp` 的再生）。
- negative：R1 任一 pending 残留、closed≠1、paid≠1、金额≠20、订单非 completed、cash_paid≠120、退款记录/调用≠0 或跨类型/跨订单 pending 被误关即 FAIL；R2 第二次回调后 cash_paid≠120 或 token 不满足即 FAIL；R3 任一次 pending≠1、第二次 closed≠2、已 paid 被改、跨类型/跨订单被关或单号未轮换即 FAIL；R4 任一 exit 非 0 即 FAIL；R5 任一规则 token 为 0 即 FAIL。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3586.sh r1` | `docs/evidence/3586/R1-damage-callback-closes-pending.txt` | `DMG3586_CALLBACK_PENDING_LEFT=0` `DMG3586_CALLBACK_CLOSED_DUP=1` `DMG3586_CALLBACK_PAID_DAMAGE=1` `DMG3586_CALLBACK_PAID_AMOUNT_CENTS=20` `DMG3586_CALLBACK_ORDER_COMPLETED=1` `DMG3586_CALLBACK_CASH_PAID_CENTS=120` `DMG3586_CALLBACK_REFUND_RECORDS=0` `DMG3586_CALLBACK_REFUND_CALLS=0` `DMG3586_CALLBACK_OTHER_TYPE_PENDING=1` `DMG3586_CALLBACK_OTHER_ORDER_PENDING=1` | 同左 | 任一 `PENDING_LEFT` 非 0、`CLOSED_DUP` 非 1、`PAID_DAMAGE` 非 1、`PAID_AMOUNT_CENTS` 非 20、`ORDER_COMPLETED` 非 1、`CASH_PAID_CENTS` 非 120、`REFUND_RECORDS` 或 `REFUND_CALLS` 非 0、跨类型或跨订单 pending 非 1 即 FAIL | dev |
| R2 | `bash scripts/verify-3586.sh r2` | `docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt` | `DMG3586_REPEAT_FIRST_OK=1` `DMG3586_REPEAT_SECOND_OK=1` `DMG3586_REPEAT_CASH_PAID_CENTS=120` `DMG3586_REPEAT_PAID_DAMAGE=1` `DMG3586_REPEAT_PENDING_LEFT=0` `DMG3586_REPEAT_CLOSED_DUP=1` `DMG3586_REPEAT_OTHER_TYPE_PENDING=1` | 同左 | 任一 `*_OK` 非 1、第二次后 `CASH_PAID_CENTS` 非 120、`PAID_DAMAGE` 非 1、pending 非 0、closed 非 1 或其它类型 pending 非 1 即 FAIL | dev |
| R3 | `bash scripts/verify-3586.sh r3` | `docs/evidence/3586/R3-damage-prepay-dedup.txt` | `DMG3586_PREPAY_PENDING_AFTER_1=1` `DMG3586_PREPAY_PENDING_AFTER_2=1` `DMG3586_PREPAY_CLOSED_AFTER_2=2` `DMG3586_PREPAY_PAID_KEPT=1` `DMG3586_PREPAY_OTHER_TYPE_PENDING=1` `DMG3586_PREPAY_OTHER_ORDER_PENDING=1` `DMG3586_PREPAY_OUTTRADE_ROTATED=1` | 同左 | 任一次 pending 非 1、第二次 closed 非 2、paid 被改/非 1、跨类型或跨订单 pending 非 1、单号未轮换即 FAIL | dev |
| R4 | `bash scripts/verify-3586.sh r4` | `docs/evidence/3586/R4-build-regression.txt` | `GO_BUILD_EXIT=0` `EXISTING_DAMAGE_3551_EXIT=0` `EXISTING_SHORTFALL_1838_EXIT=0` `EXISTING_LOSS_1948_EXIT=0` `EXISTING_DAMAGE_1855_EXIT=0` `EXISTING_GIFT_CALLBACK_3521_EXIT=0` | 同左 | 任一 exit 非 0 即 FAIL | dev |
| R5 | `bash scripts/verify-3586.sh r5` | `docs/evidence/3586/R5-docs.txt` | `DOC_DAMAGE_PENDING_CLOSE_RULE=1` `DOC_DAMAGE_PREPAY_DEDUP_RULE=1` `DOC_LEASE_DAMAGE_PENDING_RULE=1` | 同左 | 任一文档规则 token 为 0 即 FAIL | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3586/R1-damage-callback-closes-pending.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3586/R3-damage-prepay-dedup.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3586/R4-build-regression.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3586/R5-docs.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Bug Reflection Matrix

| symptom | trigger | root_cause | test blind_spot | same-class_paths | fix_layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 定损支付成功后仍残留同订单 damage pending 支付记录 | `applySideEffects` 的 `case "damage"` 入账后未关闭其它 pending damage | damage 分支缺少 #1838/#1948 同类的 pending 关闭步骤 | 既有 damage/结算测试未构造 paid + pending 同订单双记录，未断言 pending 计数 | `case "loss"` 有 method 过滤关闭；`case "payment_shortfall"` 有关闭；`case "damage"` 缺失 | `wechatpay_callback.go` `case "damage"` 调 `closePendingDamagePaymentRecords` | 修复前 R1 pending damage=1 → 红；修复后 pending=0、closed=1 → 绿 | R1 断言 pending=0/closed=1/paid=1；R4 回归 #3551/#1855 |
| 重复 prepay 产生多条 pending damage 记录 | 客户端重复调用 `POST /api/pay/prepay`（order_type=damage） | PrepayOrder 每次直接 `db.Create` 新 pending，不复用也不关闭旧 pending | 既有 prepay 测试只覆盖 shortfall/loss/rent，没有重复 damage prepay 断言 | AgreeDamage 占位 pending 与 prepay 新 pending 并存；Native/JSAPI 两落库分支 | `wechatpay_prepay.go` 新增订单行锁事务 `createPendingDamageRecord` | 修复前 R3 第二次 prepay 后 pending≈2 → 红；修复后 pending=1、closed=2 → 绿 | R3 断言两次 prepay 后 pending=1、单号轮换 |
| 重复支付回调重复入账或再次改动记录 | 微信重复推送同一 damage 支付成功回调 | 若 status 判断失效或副作用重跑会二次加 cash_paid；本单关闭逻辑不得影响该幂等 | 既有 #3521 重复回调覆盖 rent，无 damage 重复回调覆盖 | `processPaymentCallback` 早期 `status=paid` 返回；`applySideEffects` 关闭范围限定 pending | 回调入口保持既有幂等 + R2 端到端重复调用 | 修复前若重复副作用则 cash_paid=140 → 红；修复后两次后仍 120 → 绿 | R2 断言 first/second OK 与 cash_paid=120、paid=1 |
| 关闭 pending 误伤已支付记录或改金额 | `WHERE` 缺 status 或把当前 paid 记录自身包含 | 过滤条件写成仅 order_id+order_type 会把 paid 也改 closed；excludeID 缺失会误关当前测试内存记录 | 既有测试无 paid+pending 混合计数与金额断言 | 回调/关闭 helper 共用；prepay 关闭用 excludeID 空，回调用 record.ID | `closePendingDamagePaymentRecords` 固定 `status='pending'` + `id <> ?` | 修复前 R1 paid damage 可能=0 或金额被改 → 红；修复后 paid=1、金额 20 → 绿 | R1/R2/R3 同时断言 paid 计数与金额不变 |
| 关闭 pending 误伤其它订单或其它 order_type | 过滤只写 `status='pending'` 或未限定 order_id | 漏 `order_id`/`order_type` 会把同用户其它订单或其他补缴类型 pending 置 closed | 既有测试没有跨订单/跨类型隔离断言 | loss/shortfall/rent 等其它 pending 记录；其它订单 damage pending | helper 固定 `order_id` + `order_type='damage'` + `status='pending'` | 修复前其它类型或其它订单 pending 被清 0 → 红；修复后均为 1 → 绿 | R1/R2/R3 各带跨类型与跨订单负例断言 |
| 修复 damage pending 回归 #3551 定损到账自动退款 | 修改 `case "damage"` 时误动入账/结算顺序或 `executeRefund` 语义 | #3551 已冻结 damage 到账不自动退款；若改顺序或重复入账会导致 net_cash 非 0 | 单独新测试不跑 #3551 R5 可能漏掉回归 | `applySideEffects` damage 分支、`executeRefund`、`computeSettlement` | 仅在 `addOrderCashPaid` 后新增 pending 关闭，不改结算/退款调用 | 修复前若误退产生退款记录/调用或 net_cash 非 0 → 红；修复后 R1 退款=0 且 R4 #3551 exit 0 → 绿 | R1 断言退款记录=0/调用=0；R4 跑 `TestDamagePayment3551_NoAutoRefund` |
| 修复 damage prepay 回归 shortfall/loss/rent prepay 与乐币回调 | 在公共 prepay 分支错误改写所有 order_type 的落库路径或共用 helper 过滤 | 若把 damage 去重逻辑套用到 loss/shortfall 会误关其 pending 或改变方法过滤 | 既有 #1838/#1948/#3521 未与 damage 改动同批运行 | `wechatpay_prepay.go` 公共 `case "rent","repair","damage","payment_shortfall","loss"`；`processPaymentCallback` | damage 分支条件调用 `createPendingDamageRecord`，其它类型保留 `db.Create` | 修复前误伤使既有测试 exit 非 0 → 红；修复后 R4 全 exit 0 → 绿 | R4 固定 #1838/#1948/#1855/#3521 回归行 |
| 文档/证据 token 与实现漂移 | 只改代码未同步规则文档，或 runner 手打 token 与合同不一致 | 手写重复 token/无 contract-tokens 校验会假绿 | 文档 grep 与 runner 对账未覆盖 | `docs/cases/settlement-accounting-rules.md` §4、`docs/cases/lease.md` L-04B、`scripts/verify-3586.sh` | 合同为 token 唯一源，runner source `verify-lib.sh` 并以 `verify_lib_finish 3586` 对账 | 文档 token=0 或合同漂移 → FAIL；R5 三 token=1 → PASS | R5 静态 grep + `contract-tokens.sh --lint-plan --verify` |

### Files（变更文件清单）

实现与测试：

- `backend/handlers/wechatpay_callback.go`（新增 `closePendingDamagePaymentRecords` helper；`case "damage"` 到账后幂等关闭同订单其余 pending damage 记录）
- `backend/handlers/wechatpay_prepay.go`（damage Native/JSAPI 落库改为订单行锁事务 `createPendingDamageRecord`：关闭旧 pending 后创建最新 pending）
- `backend/handlers/damage_pending_3586_test.go`（新增 `TestDamagePendingClosure3586_Callback`、`TestDamagePendingClosure3586_RepeatCallback`、`TestDamagePendingDedup3586_Prepay`）
- `scripts/verify-3586.sh`（evidence runner r1–r5，source verify-lib + verify_lib_finish 3586）

文档：

- `docs/cases/settlement-accounting-rules.md`（§4 追加 damage pending 关闭与 prepay 去重口径）
- `docs/cases/lease.md`（L-04B 关键规则追加 damage pending 口径）

证据产物：

- `docs/evidence/3586/plan.md`
- `docs/evidence/3586/R1-damage-callback-closes-pending.txt`
- `docs/evidence/3586/R2-damage-repeat-callback-idempotent.txt`
- `docs/evidence/3586/R3-damage-prepay-dedup.txt`
- `docs/evidence/3586/R4-build-regression.txt`
- `docs/evidence/3586/R5-docs.txt`
- `docs/evidence/3586/evidence.json`
- `docs/evidence/3586/pre-ready-3586.json`

## Input Truth & Tool Preflight

- **Source of truth（唯一权威）**：① 缺陷现象 = Issue #3586 正文 + #3551 comment 2026-12-17T01:07:22Z 的 DB 证据（同订单 damage paid 20 分 + damage pending 20 分）；② 到账唯一生产入口 = `applySideEffects` `case "damage"`（`backend/handlers/wechatpay_callback.go:393-439`）；③ 重复 prepay 唯一生产入口 = `PrepayOrder`（`backend/handlers/wechatpay_prepay.go`）的 damage Native/JSAPI 落库；④ 既有同类实现口径 = `case "loss"` `#1948` 与 `case "payment_shortfall"` `#1838` 的 pending 关闭；⑤ #3551 冻结语义 = `docs/evidence/3551/plan.md` Rev 2 与父 Issue `#3551`。
- **差异核对（开工即做）**：`git fetch origin --prune` 后核对 `origin/develop` 已包含 `#3551` Accepted Plan Rev 2 的 `insertInitialTermVersion` 分单位修复与 `damage_payment_3551_test.go`；`git grep -n -E 'closePendingDamagePaymentRecords|createPendingDamageRecord' -- backend/handlers` 应无既有实现。若 `#3551` 未合入或他人已落地等价 damage pending 修复 → 停止并写 `root_cause: plan_stale` 走 `scripts/escalation_router.sh` 回 `accepted + needMore`，不猜测、不重复实现。
- **损坏输入拒绝规则**：`record.OrderID == nil` 时 damage 分支不得 panic、不得关闭任何其它记录；`order_id` 不存在的 damage prepay 行锁查询失败必须返回错误（事务回滚，不创建孤儿 pending）；关闭 pending 的 `Update` 出错必须返回 error 使回调事务回滚；`evidence.json` / artifact 缺 provenance、token 缺失或出现 `FAIL`/`ERROR`/`MISMATCH`/`ANOMALY` 自检结论一律判该行失败。
- **工具预检**：实现前运行 `bash scripts/contract-tokens.sh --plan docs/evidence/3586/plan.md --lint-plan` 与 `--checklist`；`cd backend && go test ./handlers -list 'TestDamagePendingClosure3586|TestDamagePendingDedup3586'` 必须非空；`scripts/verify-3586.sh` 必须 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3586` 收尾；重命令经 `~/.config/opencode/scripts/heavy-run.sh --scope host`；PG 测试只用 `testfixtures.SetupTestDB`，禁止测试内自建连接/DDL/TRUNCATE。
- **静态扫描盲区**：pending damage 记录可能由 `AgreeDamage`（`dm_...` 单号、`method=jsapi`）或 `PrepayOrder`（Native/JSAPI/waived）创建，仅按 `order_type='damage'` + `status='pending'` 匹配才能覆盖所有来源（不按 method 过滤）；跨订单/跨类型隔离需同时测试 `order_id` 与 `order_type` 两个维度。真实 PG 行锁行为由 R3 的顺序两次 prepay 与事务路径覆盖；不依赖生产库或真实订单 id。
- **核心文档一致性扫描**：按 `AGENTS.md` `## Core Documents` 核对 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md`、`docs/topics/wechat/wechat-pay-integration.md` 及 H5/weapp 差异文档——本单不改变 API 路径/请求/响应字段、不改变页面/权限/账户生命周期、不引入 H5/weapp 差异，与核心文档无冲突、无需 `## Core Update`；仅同步非核心 `docs/cases/settlement-accounting-rules.md` 与 `docs/cases/lease.md`。
- **检查模块执行**：selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `enum-validation`；未选中模块已逐条 `SKIP:CHECK_NOT_SELECTED` 内联（见头部）；`WARN:CHECK_CAP` 已记录，无 `WARN:CHECK_UNKNOWN_TAG`。
- **light/heavy 说明**：`/analyze` 未执行 go test/build；R1–R5 在 `/work` 由 heavy 结点运行 `go build`/`go test`（经 `heavy-run.sh --scope host`）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D-1 到账回调关闭条件：`order_id=当前订单` + `order_type='damage'` + `status='pending'` + `id<>当前记录ID` | Architect（本单） | Issue 要求「关闭同订单其余 `order_type='damage' AND status='pending'` 记录，保持已 paid 记录及金额不变」；`excludeID` 防止直接调用 `applySideEffects` 时误关当前记录 | 若审计要求改为按 method 过滤或关闭 paid → 拒绝，违背「保留 paid 与金额、覆盖 AgreeDamage/Prepay 多来源」 |
| D-2 重复 prepay 防护采用「订单行锁事务 + 关闭旧 pending + 创建最新 pending」，不新增唯一索引/DDL、不复用旧 `out_trade_no` | Architect（本单） | 每笔 prepay 生成新单号更安全；行锁串行化同订单并发；无迁移/DDL 扩大 | 若 Owner/审计要求数据库唯一约束 → 另立 migration Issue，不在本单扩围 |
| D-3 `#3551` 必须先合入 `develop`，本单不改 `#3551` 冻结的结算/退款语义与验收合同 | Architect（本单） | Issue 明确「不修改 #3551 已冻结的修复语义与验收合同」且 R1 需断言无退款（#3551 R5 语义） | 若 `#3551` 未合入 → `/work` HOLD，不得在本单复制/修改 `#3551` 修复 |
| D-4 范围仅 damage 路径；保留 `loss`（method 过滤）与 `payment_shortfall` 既有实现 | Architect（本单） | Issue 只针对 damage pending；其它路径已有测试与语义 | 若发现其它类型同类缺陷 → 记录并另立 Follow-up，不在本单顺手改 |
| D-5 文档仅同步非核心 case/规则文档，不改核心 API/UI/权限/wechat 文档 | Architect（本单） | 无字段/路由/页面/权限变化；仅登记支付记录 pending/closed 口径 | 若发现核心文档矛盾 → 回 Architect 补 `Core Update`，未锁定前不得实施 |
| D-6 不清理生产/预生产既有历史 pending damage 数据 | Architect（本单） | 本单是代码幂等修复；修改 DB 受红线约束 | 若需要历史数据清洗 → 另立数据迁移/ops Issue 并由 Owner 授权 dry-run |

## Out of Scope

- 前端页面/文案/交互改动（无前端行为变更）。
- 数据库 schema/模型/DDL/迁移变更与唯一索引新增（不改列、不建部分唯一索引）。
- `loss` / `payment_shortfall` / `rent` / `repair` 等其它 `order_type` 的 pending 清理或 prepay 去重改造。
- `#3551` 的 `computeSettlement`、`order_term_version`、`executeRefund` 语义与 `#3551` 验收合同修改。
- 生产/预生产历史 pending damage 记录的批量关闭或清理（需 Owner 授权独立 ops 流程）。
- 真实微信支付回调/退款 API 的预生产人工复测（本地 PG 合成 fixture 覆盖；预生产复测由 Owner 在预生产人工执行）。
- 不修改 `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/topics/wechat/wechat-pay-integration.md` 等核心文档（无契约变化）；不新增依赖。

### Workload

- Size: L
- Basis: 2 个后端实现文件（`wechatpay_callback.go`、`wechatpay_prepay.go`）+ 1 个新增测试文件 + 1 个证据 runner + 2 个非核心用例/规则文档 + 5 条 Evidence Contract 行；无 migration/DDL、无前端改动、无外部依赖；按 rubric「>5 文件或 >4 evidence rows」为 L。
- Confidence: high

## Dependencies

- #3551

（前置说明见 Decision Lock D-3：父 Issue 的 Accepted Plan Rev 2 必须合入 develop 后才执行本单，未合入时 /work HOLD。）

*Model: deepseek/deepseek-flash*


## Accepted Plan (Rev 2)

Issue: #3522 — 【bug】租期1天的订单。状态不正确。顾客刚刚确认收货，两分钟后归还失败，显示：订单状态超期，无法归还。
Checks-Index: v1

Tags: code:go, bug

> 来源：Issue 正文（preweb 订单 `4208c01f-58e8-459e-9408-c14e694f2df6`）+ 本轮只读代码核对（`git show`/`grep`/`sed`/只读 `gh`/只读预生产 DB 查询）+ `~/.config/opencode/scripts/select-checks.sh` 选中模块（`light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`）；`WARN:CHECK_UNKNOWN_TAG status:todo` 为状态标签而非任务特征标签，已登记于 Decision Lock。
> 未选中模块按 `SKIP:CHECK_NOT_SELECTED <module>` 处理（内联最小步骤见 `## Input Truth & Tool Preflight`），不额外打开未选中文件。
> **light 边界**：本轮 `/analyze` 仅使用只读命令（`git log/show/grep`、`grep`、`sed`、`gh issue view`、只读 SQL）；未跑 `go build/test`、`npm`、`make`、全量 pre-ready，未建 worktree。行为证据由 `/work` 在 heavy 结点生成。
> **Rev 2 变更（Plan Gap 修复）**：按 `/work` 的 `plan_gap` 回报（comment #2），仅在 `### Files（变更文件清单）` 补登 `docs/evidence/3522/evidence.json`（P12 schema v1 必需证据包，P6 要求声明的 changed file）。实现设计、Verification Matrix、G0 Golden Acceptance、Evidence Contract、Decision Lock 与 Out of Scope 均不变。因 plan 文本更新，`plan_sha256` 改变：`/work` 需以最新 Accepted Plan 评论刷新 `docs/evidence/3522/plan.md`，将 `docs/evidence/3522/evidence.json` 的 `plan_sha256` 更新为新 plan hash（fix commit / 工件 provenance 不变），在干净 worktree 重跑 `pre-ready-check.sh 3522`（生成持久 gate artifact `docs/evidence/3522/pre-ready-3522.json`）并确认 `scripts/verify-3522.sh r1|r2|r3` 产物仍全绿，再提交证据更新并重新收口。

## 0. 事实口径（只读核对，`origin/develop` 当前代码 + 预生产订单只读查询）

| 事实 | 位置（可复现） | 说明 |
|---|---|---|
| 订单实际时间线 | 预生产 `tuneloop_pre_snapshot.orders` + `order_logs`（订单 `4208c01f-58e8-459e-9408-c14e694f2df6`） | 08:36:35Z 下单；08:47:29Z 发货；08:48:24Z 签收（`delivered_at`，`start_date=2026-12-15`，`rent_days=1` → `end_date=2026-12-15`）；**08:50:44Z（北京 16:50）写入 `order_logs.event='expired'`**；09:12:05Z 续期 1 天后 `end_date=2026-12-16`；09:13:29Z 归还提交成功；09:13:49Z 验收完成。 |
| 超期调度器按「end_date 当天即超期」判定 | `backend/services/overdue_deduction_scheduler.go:81` | `Where("status = ? AND end_date <= ?", in_lease, todayStr)`。`end_date` 是租期末日（含当天，`services.CalculateEndDate` = start+days-1，`datecalc.go:8-11`），因此 1 天租约签收当天 `end_date == today` 即被转 `expired`（与订单时间线 2 分钟后 expired 完全吻合）。 |
| 前端/续期/逾期费口径均为「今天严格晚于 end_date 才超期」 | `frontend-mobile/src/pages/OrderDetail.jsx:446-450`、`backend/handlers/renewal.go:178-187`、`docs/cases/cases.md:390` | 前端 `isOverdue` 用 `endDayStr < todayBJ`；续期注释「Overdue days: endDate to yesterday (today not counted toward overdue)」；调度器 `<=` 与全站口径矛盾。 |
| `todayStr` 用 UTC 日界截断，非业务时区日历日 | `backend/services/overdue_deduction_scheduler.go:66-68` | `now.Truncate(24 * time.Hour).Format("2006-01-02")`：在 Asia/Shanghai（UTC+8）北京 00:00–07:59 期间截断结果是**前一日 UTC 00:00**，格式化得到昨天日期（`#1857` 已在签收日历日修复同类问题，见 `warehouse.go:384-388`）。 |
| 同型 `Truncate(24h)` 邻居 | `backend/services/return_reminder_scheduler.go:51`、`backend/handlers/renewal.go:85,92,154,256` | 同一时区漂移模式：归还提醒 5 天前日期与续期 `today` 在北京凌晨偏差 1 天；本单抽公共 helper 一并收敛。 |
| `ReturnOrder` 只允许 `in_lease`，拒绝 `expired` | `backend/handlers/order.go:1015-1021` | 错误消息「仅当订单状态为租赁中时才能归还」；而状态机规格 `docs/cases/cases.md:360` 明定 `expired -- 用户归还 --> returning`、`:390` 说明 expired「可续期或归还」；前端 `OrderDetail.jsx:462` 对 `expired` 同样渲染「归还」按钮。用户复现「归还失败」的直接原因即此。 |
| 状态历史 `StatusFrom` 写死 `in_lease` | `backend/handlers/order.go:1109-1113` | 若允许 expired 归还，历史记录必须记录实际来源状态，不能写成 `in_lease`。 |
| 既有测试未锁定 `expired→400` | `grep -rn "仅当订单状态为租赁中时才能归还" backend scripts`（仅 order.go 命中） | 无需翻转既有断言；新语义由 R2 新增用例锁定。 |

## 1. 实现设计

### 1.1 共享业务时区日历日 helper（根因下沉，`backend/services/daycalc.go`）

新增唯一 helper，避免各调度器/handler 各写一份「UTC 截断」：

```go
// BusinessDateIn formats t's calendar date in loc as YYYY-MM-DD.
func BusinessDateIn(t time.Time, loc *time.Location) string {
    return t.In(loc).Format("2006-01-02")
}

// BusinessDate uses the business timezone (time.Local, set to Asia/Shanghai in main.go).
func BusinessDate(t time.Time) string { return BusinessDateIn(t, time.Local) }

// BusinessDateStartIn returns local midnight of t's calendar day in loc.
func BusinessDateStartIn(t time.Time, loc *time.Location) time.Time {
    lt := t.In(loc)
    return time.Date(lt.Year(), lt.Month(), lt.Day(), 0, 0, 0, 0, loc)
}

// BusinessDateStart uses the business timezone (time.Local).
func BusinessDateStart(t time.Time) time.Time { return BusinessDateStartIn(t, time.Local) }
```

### 1.2 超期调度器（`backend/services/overdue_deduction_scheduler.go`）

- `todayStr := BusinessDate(time.Now())` 取代 `now.Truncate(24*time.Hour).Format(...)`。
- `transitionToExpired` 查询改为 `end_date < ?`：仅当业务时区今天**严格晚于**租期末日才转 `expired`；`end_date == today` 保持 `in_lease` 可归还。
- 不改 `expired` 之后逻辑、不恢复每日扣费（#1490 语义保持）。

### 1.3 同型邻居收敛（`backend/services/return_reminder_scheduler.go`、`backend/handlers/renewal.go`）

- `return_reminder_scheduler.go:51`：`today := BusinessDateStart(time.Now())`，`reminderDate := today.AddDate(0, 0, 5).Format("2006-01-02")`（替换 `Truncate(24h)` + `Add(5*24h)`）。
- `renewal.go` 两处 `today := BusinessDateStart(time.Now())`；`parseDatePtr` 空值 fallback 同样改用 `BusinessDateStart(time.Now())`。业务时区判定结果在正常时段与原实现等价（UTC 测试环境等价），修正北京 00:00–07:59 偏移。

### 1.4 允许 `expired` 订单归还（`backend/handlers/order.go`）

- 状态前置条件改为 `order.Status != in_lease && order.Status != expired` → 40002 + 「仅租赁中或已超期的订单可以归还」。
- 记录 `fromStatus := order.Status`，`OrderStatusHistory.StatusFrom` 使用 `fromStatus`（`in_lease` 或 `expired`）。
- 更新 SQL 保留当前逻辑（`id AND tenant_id` 定位，写 `status=returning/returned_at/...`）；`OrderLog`/照片/乐器状态逻辑不变。`returning` 之后验收/定损/结算路径不变（`InspectReturn` 已按 `end_date` 算逾期费）。

### 1.5 测试

- 新增 `backend/services/daycalc_3522_test.go`（纯函数，无 DB）：
  - `TestBusinessDateIn_ShanghaiEarlyMorning`：`2026-12-14T16:30:00Z` 在 `Asia/Shanghai` 为 `2026-12-15`（旧 `Truncate(24h)` 为 `2026-12-14` 负例对照）。
  - `TestBusinessDateStartIn_UsesCalendarDay`：同一瞬间 `BusinessDateStartIn(..., sh)` = `2026-12-15 00:00 +08`。
- 修改 `backend/handlers/overdue_scheduler_test.go` 新增：
  - `TestOverdueScheduler_EndDateTodayStaysInLease`：`end_date == services.BusinessDate(time.Now())` 的 `in_lease` 订单跑 `ProcessOverdueForTest()` 后仍 `in_lease`（旧实现 `<=` 会转 expired → 红绿）。
  - `TestOverdueScheduler_EndDateYesterdayExpires`：`end_date == BusinessDateStart(time.Now()).AddDate(0,0,-1)` 的订单转 `expired`。
- 新增 `backend/handlers/order_return_expired_3522_test.go`：
  - `TestReturnOrder_ExpiredToReturning`：夹具订单 `status=expired`，customer actor 调用 `POST /api/orders/:id/return` → HTTP 200 / code 20000 / `new_status=returning`；DB `orders.status=returning`；`order_status_history` 有 `StatusFrom=expired, StatusTo=returning`。
  - 负例 `TestReturnOrder_CompletedRejected`：`status=completed` → HTTP 400 / code 40002，状态不变。
- **被翻转的既有断言**：无（既有 `TestOverdueScheduler_*` 使用 yesterday/future 不受影响；无测试断言 expired→400）。新增测试覆盖新语义与负例。

## 2. 验证与证据

### 2.1 证据脚本

新增 `scripts/verify-3522.sh`（source `scripts/verify-lib.sh`，首行 `verify_lib_provenance 3522`，末行 `verify_lib_finish 3522`；Go 重命令经 `heavy-run.sh` 持 host 锁）：
- `r1` → `docs/evidence/3522/R1-scheduler-redgreen.txt`：
  - `cd backend && go test ./services -run 'TestBusinessDate(Start)?In_' -count=1`
  - `cd backend && go test ./handlers -run 'TestOverdueScheduler_(EndDateTodayStaysInLease|EndDateYesterdayExpires|TransitionToExpiredOnly|NoTransitionWhenNotDue)$' -count=1`
  - 旧逻辑对比（tmp Go 程序复刻旧 `Truncate(24h)` + `end_date <= today` 对本单 16:50 北京/end_date=今日的判定）输出 `OLD_LOGIC_PREMATURE_EXPIRE=1`；新 helper 输出 `NEW_LOGIC_PREMATURE_EXPIRE=0`。
  - 输出 tokens：`SCHED_END_TODAY_IN_LEASE=1`、`SCHED_END_YESTERDAY_EXPIRED=1`、`SCHED_TZ_EARLY_MORNING_DATE_OK=1`、`OLD_LOGIC_PREMATURE_EXPIRE=1`、`NEW_LOGIC_PREMATURE_EXPIRE=0`、`R1_TESTS_EXIT=0`。
- `r2` → `docs/evidence/3522/R2-expired-return.txt`：
  - `cd backend && go test ./handlers -run 'TestReturnOrder_(ExpiredToReturning|CompletedRejected)$' -count=1`
  - 输出 tokens：`RETURN_EXPIRED_HTTP=200`、`RETURN_EXPIRED_STATUS_RETURNING=1`、`RETURN_HISTORY_FROM_EXPIRED=1`、`RETURN_COMPLETED_REJECTED=1`、`R2_TESTS_EXIT=0`。
- `r3` → `docs/evidence/3522/R3-build-neighbor.txt`：
  - `gofmt -l` 改动 Go 文件（输出为空）→ `GOFMT_UNFORMATTED=0`；
  - `cd backend && go build ./...` → `GO_BUILD_EXIT=0`；
  - `cd backend && go test ./handlers -run 'TestLeaseFlow_CompleteLifecycle|TestReturnOrder_2062_Audit|TestOverdueScheduler_' -count=1` 与 `go test ./services -run 'TestCalculate|TestBusinessDate' -count=1` → `NEIGHBOR_TESTS_EXIT=0`。
- 产物先落 `tmp/` 再 `cp` 到 `docs/evidence/3522/`（避免 tracked 截断造成 dirty）；fix commit 后干净树采集，全产物齐备后重跑一次得全绿。

### Files（变更文件清单）

- 实现：`backend/services/daycalc.go`、`backend/services/overdue_deduction_scheduler.go`、`backend/services/return_reminder_scheduler.go`、`backend/handlers/renewal.go`、`backend/handlers/order.go`
- 测试：`backend/services/daycalc_3522_test.go`、`backend/handlers/overdue_scheduler_test.go`、`backend/handlers/order_return_expired_3522_test.go`
- 证据脚本与产物：`scripts/verify-3522.sh`、`docs/evidence/3522/plan.md`、`docs/evidence/3522/evidence.json`、`docs/evidence/3522/R1-scheduler-redgreen.txt`、`docs/evidence/3522/R2-expired-return.txt`、`docs/evidence/3522/R3-build-neighbor.txt`、`docs/evidence/3522/pre-ready-3522.json`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 1 天租约签收当天即显示超期 | `delivered_at` 当天，`rent_days=1` → `end_date == 当天`，调度器整点运行 | `end_date <= todayStr` 把含当天的租期末日判为超期 | 既有测试只用 yesterday/future，没有 `end_date == today` 边界 | 任何 1 天/短期租约在末日当天 | `services/overdue_deduction_scheduler.go` | R1 `TestOverdueScheduler_EndDateTodayStaysInLease`（旧 `<=` 红，新 `<` 绿） | 调度判定与 `CalculateEndDate`/cases.md/renewal 统一为 strict past end_date |
| 北京凌晨业务日期错一天 | 00:00–07:59 定时扫描 | `time.Now().Truncate(24h)` 是 UTC 日界，非 Asia/Shanghai 日历日 | 测试进程 `time.Local` 默认 UTC，未覆盖业务时区 | `return_reminder_scheduler.go`、`renewal.go` 的 `Truncate(24h)` | `services/daycalc.go` 共享 `BusinessDate*` helper + 3 处调用方收敛 | R1 固定瞬间 `2026-12-14T16:30:00Z` → `2026-12-15`（旧 `Truncate` 红） | 日期计算单一 helper（按 `time.Local` 业务时区），禁止新增 `Truncate(24h)` 取日期 |
| 超期订单点「归还」被后端拒绝 | 订单真实逾期后 `status=expired`，顾客提交归还 | `ReturnOrder` 只允许 `in_lease` | 无 `expired→returning` handler 用例 | 前端 OrderDetail 对 `expired` 也显示归还按钮 | `handlers/order.go` | R2 `TestReturnOrder_ExpiredToReturning`（旧 400 红，新 200 绿） | 状态机转换与 `docs/cases/cases.md` 对齐 |
| 归还历史来源状态写错 | `expired→returning` 发生时 | `StatusFrom` 硬编码 `in_lease` | 未断言 `order_status_history.status_from` | 其他状态转换的历史写入 | `handlers/order.go` | R2 `RETURN_HISTORY_FROM_EXPIRED=1`（旧值 `in_lease` 红） | `StatusFrom` 取 `order.Status` 实际值 |
| 归还提醒提前/延后一天 | 北京凌晨提醒扫描 | 同上 `Truncate(24h)` 日期偏移 | 无时区边界用例 | `return_reminder_scheduler.go` | 共享 `BusinessDateStart` helper | R1 纯函数 + R3 相邻回归 | helper 统一提供业务时区日历日/零点 |
| 续期逾期天数凌晨少算一天 | 北京 00:00–07:59 调用续期 | `renewal.go` `today` 用 `Truncate(24h)` | 无时区边界用例 | `renewal.go:85,92,154,256` | 共享 `BusinessDateStart` helper | R1 纯函数 + R3 renewal 定向回归 | 所有「今天」比较统一 helper |
| 已 expired 订单归还后异常状态 | 若仅前端放开/后端未放开 | 后端 guard 与规格分叉 | 无负例断言 completed 仍拒绝 | 未来新增状态转换 | `handlers/order.go` + 测试 | R2 `TestReturnOrder_CompletedRejected` 负例 | 状态白名单 + 负例测试 |
| 同类日期 bug 在其他调度器复发 | 后续新增定时任务 | 各脚本重复写日期截断 | 无共享 helper 断言 | 所有 `time.Now().Truncate(24*time.Hour)` 调用点 | `services/daycalc.go` | R1 `BusinessDateIn` 单测 + R3 build/回归 | PR 审查禁止新增裸 `Truncate(24h)` 取日期 |

### Workload

- Size: M
- Basis: 5 个 Go 生产文件（daycalc/overdue scheduler/return reminder/renewal handler/order handler）+ 3 个测试文件 + 1 个 verify 脚本 + 3 条证据行；无 API/DB schema/migration 变化
- Confidence: high

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 超期调度器边界与时区修复（end_date 当天不超期；北京凌晨日历日正确）+ 旧逻辑红绿 | `backend/services/daycalc.go`、`backend/services/overdue_deduction_scheduler.go`、`backend/services/return_reminder_scheduler.go`、`backend/handlers/renewal.go`、`backend/services/daycalc_3522_test.go`、`backend/handlers/overdue_scheduler_test.go` | `bash scripts/verify-3522.sh r1` | 干净 worktree；`end_date == 业务今天` 的 in_lease 订单；`end_date == 昨天` 的 in_lease 订单；固定瞬间 `2026-12-14T16:30:00Z`（北京 `2026-12-15 00:30`） | Go 后端（定向测试 + 纯函数） | 今日到期订单保持 `in_lease`（`SCHED_END_TODAY_IN_LEASE=1`）；昨日到期订单转 `expired`（`SCHED_END_YESTERDAY_EXPIRED=1`）；北京 00:30 的日历日为 `2026-12-15`（`SCHED_TZ_EARLY_MORNING_DATE_OK=1`）；旧算法对 end_date=今日判超期（`OLD_LOGIC_PREMATURE_EXPIRE=1`），新算法不判超期（`NEW_LOGIC_PREMATURE_EXPIRE=0`）；`R1_TESTS_EXIT=0` | `docs/evidence/3522/R1-scheduler-redgreen.txt` |
| R2 允许 expired 状态订单归还并记录真实来源状态 | `backend/handlers/order.go`、`backend/handlers/order_return_expired_3522_test.go` | `bash scripts/verify-3522.sh r2` | 干净 worktree；customer 对 `status=expired` 订单调用 `POST /api/orders/:id/return`；`status=completed` 负例 | Go 后端（gin handler 测试） | expired 归还 HTTP 200（`RETURN_EXPIRED_HTTP=200`）、响应 `new_status=returning` 且 DB 状态为 `returning`（`RETURN_EXPIRED_STATUS_RETURNING=1`）、历史记录 `from=expired,to=returning`（`RETURN_HISTORY_FROM_EXPIRED=1`）、completed 归还被 400 拒绝（`RETURN_COMPLETED_REJECTED=1`）、`R2_TESTS_EXIT=0` | `docs/evidence/3522/R2-expired-return.txt` |
| R3 后端编译 + gofmt + 既有相邻回归 | `backend/services/overdue_deduction_scheduler.go`、`backend/services/return_reminder_scheduler.go`、`backend/handlers/renewal.go`、`backend/handlers/order.go` | `bash scripts/verify-3522.sh r3` | 干净 worktree；`go build ./...`；既有 lease/return/overdue/renewal 定向用例 | Go 后端（编译 + 定向回归） | 改动文件 gofmt 无输出（`GOFMT_UNFORMATTED=0`）；`go build ./...` 通过（`GO_BUILD_EXIT=0`）；相邻定向测试全部通过（`NEIGHBOR_TESTS_EXIT=0`） | `docs/evidence/3522/R3-build-neighbor.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | `in_lease` 订单 A：`end_date = BusinessDate(now)`；订单 B：`end_date = BusinessDateStart(now)-1d`；纯函数瞬间 `2026-12-14T16:30:00Z` + `Asia/Shanghai`；旧算法复刻（`Truncate(24h)` + `<=`）对订单 A 判定 | `bash scripts/verify-3522.sh r1` | `docs/evidence/3522/R1-scheduler-redgreen.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCHED_END_TODAY_IN_LEASE=1`、`SCHED_END_YESTERDAY_EXPIRED=1`、`SCHED_TZ_EARLY_MORNING_DATE_OK=1`、`OLD_LOGIC_PREMATURE_EXPIRE=1`、`NEW_LOGIC_PREMATURE_EXPIRE=0`、`R1_TESTS_EXIT=0` | 仍使用 `end_date <= todayStr` → `SCHED_END_TODAY_IN_LEASE=0` 判红；仍用 `Truncate(24h)` → `SCHED_TZ_EARLY_MORNING_DATE_OK=0` 判红；新 helper 对今日到期仍判超期 → `NEW_LOGIC_PREMATURE_EXPIRE=1` 判红；旧算法复刻未复现缺陷 → `OLD_LOGIC_PREMATURE_EXPIRE=0` 判红 | `# build=1.0.<fix> # commit=<sha> # dirty=false`（首行 `verify_lib_provenance 3522`） |
| G0-R2 | 订单 `status=expired`（customer owner）；订单 `status=completed`（负例）；`POST /api/orders/:id/return` | `bash scripts/verify-3522.sh r2` | `docs/evidence/3522/R2-expired-return.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `RETURN_EXPIRED_HTTP=200`、`RETURN_EXPIRED_STATUS_RETURNING=1`、`RETURN_HISTORY_FROM_EXPIRED=1`、`RETURN_COMPLETED_REJECTED=1`、`R2_TESTS_EXIT=0` | 仍拒绝 expired 归还 → `RETURN_EXPIRED_HTTP=400` 判红；状态未变 returning → `RETURN_EXPIRED_STATUS_RETURNING=0`；历史 `StatusFrom` 仍写 in_lease → `RETURN_HISTORY_FROM_EXPIRED=0`；completed 被放行 → `RETURN_COMPLETED_REJECTED=0` | 同上 |
| G0-R3 | 改动后的 5 个 Go 生产文件；既有定向测试集合 | `bash scripts/verify-3522.sh r3` | `docs/evidence/3522/R3-build-neighbor.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `GOFMT_UNFORMATTED=0`、`GO_BUILD_EXIT=0`、`NEIGHBOR_TESTS_EXIT=0` | gofmt 有输出 → `GOFMT_UNFORMATTED` 非 0；编译失败 → `GO_BUILD_EXIT` 非 0；任一相邻回归用例失败 → `NEIGHBOR_TESTS_EXIT` 非 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3522.sh r1` | `docs/evidence/3522/R1-scheduler-redgreen.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `SCHED_END_TODAY_IN_LEASE=1`、`SCHED_END_YESTERDAY_EXPIRED=1`、`SCHED_TZ_EARLY_MORNING_DATE_OK=1`、`OLD_LOGIC_PREMATURE_EXPIRE=1`、`NEW_LOGIC_PREMATURE_EXPIRE=0`、`R1_TESTS_EXIT=0` | 6 个 token 全为期望值 | 仍用 `<=` 致今日到期订单被判 expired（`SCHED_END_TODAY_IN_LEASE=0`）；仍用 `Truncate(24h)` 致北京 00:30 日期为前一天（`SCHED_TZ_EARLY_MORNING_DATE_OK=0`）；旧算法未复现（`OLD_LOGIC_PREMATURE_EXPIRE=0`）或新逻辑仍误判（`NEW_LOGIC_PREMATURE_EXPIRE=1`）；定向测试非 0（`R1_TESTS_EXIT` 非 0）即判红 | dev |
| R2 | `bash scripts/verify-3522.sh r2` | `docs/evidence/3522/R2-expired-return.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `RETURN_EXPIRED_HTTP=200`、`RETURN_EXPIRED_STATUS_RETURNING=1`、`RETURN_HISTORY_FROM_EXPIRED=1`、`RETURN_COMPLETED_REJECTED=1`、`R2_TESTS_EXIT=0` | 5 个 token 全为期望值 | expired 仍返回 400/40002（`RETURN_EXPIRED_HTTP` 非 200）；DB/响应状态非 returning（`RETURN_EXPIRED_STATUS_RETURNING=0`）；历史 StatusFrom 仍为 in_lease（`RETURN_HISTORY_FROM_EXPIRED=0`）；completed 负例被放行（`RETURN_COMPLETED_REJECTED=0`）；定向测试非 0（`R2_TESTS_EXIT` 非 0）即判红 | dev |
| R3 | `bash scripts/verify-3522.sh r3` | `docs/evidence/3522/R3-build-neighbor.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `GOFMT_UNFORMATTED=0`、`GO_BUILD_EXIT=0`、`NEIGHBOR_TESTS_EXIT=0` | 3 个 token 全为期望值 | gofmt 输出非空（`GOFMT_UNFORMATTED` 非 0）；`go build ./...` 失败（`GO_BUILD_EXIT` 非 0）；既有 lease/return/overdue/renewal 定向回归失败（`NEIGHBOR_TESTS_EXIT` 非 0）即判红 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3522/R1-scheduler-redgreen.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3522/R2-expired-return.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |
| `docs/evidence/3522/R3-build-neighbor.txt` | `# build=1.0.<fix> # commit=<sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 三份产物首行由 `verify_lib_provenance 3522` 生成，`dirty=false` 需在 fix 提交后的干净 worktree 采集；`scripts/verify-3522.sh` 需 `source scripts/verify-lib.sh` 并以 `verify_lib_finish 3522` 收尾；首次按 R1 → R2 → R3 生成后，待全部产物齐备再重跑一次以得到全绿。

## Input Truth & Tool Preflight

### Source of truth

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 当前实现基线 | `origin/develop` @ `9ed00b7ad` | 行号事实见 §0；开工前 `git fetch origin --prune` 并核对 `overdue_deduction_scheduler.go:81` 仍为 `end_date <= ?`、`order.go:1015` 仍仅允许 `in_lease` |
| 租期日历语义 | `backend/services/daycalc.go:8-11`、`docs/cases/cases.md:360,390` | `CalculateEndDate = start + days - 1`（end_date 含当天）；`expired -- 用户归还 --> returning`；`expired` 状态说明「可续期或归还」 |
| 逾期判定口径 | `backend/handlers/renewal.go:178-187`、`frontend-mobile/src/pages/OrderDetail.jsx:446-450` | 「today not counted toward overdue」/ `endDayStr < todayBJ`：仅严格晚于 end_date 才算超期 |
| 业务时区 | `backend/main.go:1016-1018` | 启动设置 `time.Local = Asia/Shanghai`（#1857 口径） |
| 本单故障证据 | Issue #3522 预生产只读查询（订单 `4208c01f-...`） | 签收 08:48:24Z，2 分钟后 08:50:44Z `order_logs.event='expired'`；`end_date=2026-12-15` 即签收当日 |
| 共享检查模块 | selector 输出 `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check` | 已按选中模块执行；`SKIP:CHECK_NOT_SELECTED` 模块以内联最小步骤承担：enum-validation（无新枚举，复用既有状态常量）、silent-error-check（本单无新增吞错路径）、core-doc-check（与 cases/features 既有口径一致，无核心文档冲突）、db-migration-check（无模型/迁移变化） |

### 开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）

1. `backend/services/overdue_deduction_scheduler.go` 仍含 `now.Truncate(24 * time.Hour)` 与 `end_date <= ?`。
2. `backend/handlers/order.go` 的 `ReturnOrder` 仍只允许 `models.OrderStatusInLease`，且 `OrderStatusHistory.StatusFrom` 硬编码 `in_lease`。
3. `backend/services/return_reminder_scheduler.go` 与 `backend/handlers/renewal.go` 仍使用 `time.Now().Truncate(24 * time.Hour)`。
4. `backend/services/daycalc.go` 尚无 `BusinessDate`/`BusinessDateStart` helper（若已存在同语义 helper，复用而不重复造）。
5. `go test ./handlers -list 'TestOverdueScheduler|TestReturnOrder'` 非空（由 `/work` 在 heavy 侧执行）。

### 损坏输入拒绝规则（负例设计依据）

1. `end_date == 业务今天` 的 `in_lease` 订单**不得**转 `expired`；`end_date` 缺失/NULL 的订单不满足 `< today`，不主动转 expired。
2. 北京 00:00–07:59 期间业务日期必须为北京当日，不得退回 UTC 前一日；固定瞬间 `2026-12-14T16:30:00Z` 必须得到 `2026-12-15`。
3. `ReturnOrder` 对 `expired` 必须 200 且历史 `StatusFrom=expired`；对 `completed`/`returning` 等非 `in_lease|expired` 状态必须 400/40002 且不修改订单状态。
4. 证据行命令失败或任一 token 缺失/取值不符必须 `RESULT: FAIL`（exit 1）；缺 Go 工具链/依赖等基础设施错误 exit 2，不得 SKIP 充 PASS。

### 工具盲区（登记）

1. 调度器测试依赖当前进程 `time.Local`（Go 测试默认 UTC，生产 main.go 设为 Asia/Shanghai）；因此业务时区边界由纯函数 `BusinessDateIn(..., Asia/Shanghai)` 用例锁定，调度器集成用例按 `BusinessDate(time.Now())` 动态生成今日/昨日日期，避免跨时区测试环境漂移。
2. 本单不验证 `ReturnReminder`/`Renewal` 在生产时区的真实触发时刻；仅收敛为共享 helper 并由 R3 既有定向回归保证不回归（helper 本身有纯函数单测）。
3. 真实线上故障无法在只读分析阶段重放（需写库建单）；以 R1 的旧算法复刻 + 新算法对比作为确定性红绿证据，R2 用 handler 级测试覆盖 expired→returning 状态机。

## Decision Lock

| # | 决策 | Owner | 备选与否决理由 |
|---|---|---|---|
| **DL-1** | 超期转换条件改为 `end_date < business_today`（strict），并统一用业务时区日历日 helper `BusinessDate(time.Now())` | Architect | 保持 `<=` 会在租期末日当天把订单判超期（本单直接根因，且与 cases.md/renewal/前端口径矛盾）；仅改 `<` 不修 `Truncate(24h)` 会在北京 00:00–07:59 仍错一天（早该超期的订单晚 8 小时转 expired） |
| **DL-2** | 新增 `services.BusinessDate*` helper 并同批收敛 `overdue_deduction_scheduler` / `return_reminder_scheduler` / `renewal.go` 的 `Truncate(24*time.Hour)` | Architect | 根因下沉预判：同类时区截断在 3 处重复；只修调度器会留下同源隐蔽偏移；收敛后单一 helper 可纯函数测试，无外部依赖 |
| **DL-3** | `ReturnOrder` 接受 `in_lease` 与 `expired`，`StatusFrom` 记录实际来源状态；拒绝其他状态 | Architect | 状态机规格明定 `expired -- 用户归还 --> returning`，前端 expired 也显示归还按钮；不允许 expired 归还则真实逾期用户无法归还，本单「归还失败」仍会以其他订单复现 |
| **DL-4** | 不改逾期费计算与 `InspectReturn` 结算口径（逾期从 end_date 次日起算，已由 #1743/#1997 实现）；不恢复每日自动扣费 | Architect | #1490 已移除每日扣费；本单仅修状态转移与归还入口，避免扩大结算面 |
| **DL-5** | 核心文档同步：无。现有 `docs/cases/cases.md:360,390` 已规定 expired 可归还，`docs/spec/features.md:257` 已规定 scheduler 仅做 expired 状态转移；实现向其对齐，不新增口径，故 `[Core Update Required]` 不触发 | Architect | 若 `/work` 发现文档与实现存在未列冲突，按 `plan_gap` 走 `escalation_router.sh` 回 Architect，不自行改计划 |
| **DL-6** | 证据行用 3 条定向 Go 证据（R1/R2/R3），全量 `go test ./...` 不在本单执行，由批次 gate 承担（#2651） | Architect | 单 Issue 只跑定向测试 + `go build ./...` 编译冒烟；R3 包含 `go build ./...` 与相邻定向回归，不产生 `E_LOCAL_FULL_SUITE` |
| **DL-7** | `WARN:CHECK_UNKNOWN_TAG status:todo` 登记为状态管理标签（非任务特征标签），不触发额外检查模块 | Architect | selector 对非特征标签的告警；本单特征由 `bug` + `code:go`（Go 改动）推导，已按选中模块执行 |
| **DL-8** | 不在本单补生产数据修复/重放历史订单 `4208c01f-...`（该单已续期并 completed） | Architect | 历史订单已正常结束；本单修代码防止复发；如需数据修复另由 Owner 授权，非代码交付范围 |

## Out of Scope

- 不修改结算/逾期费计算/续期费用公式（`InspectReturn`、`user_settlement.go`、`renewal.go` 定价逻辑）。
- 不修改前端 OrderDetail / ReturnConfirm 渲染逻辑（前端已正确按「严格晚于 end_date」与 expired 可归还显示）。
- 不处理其他日期截断调用点之外的日期逻辑重构（如 `lease.go:58` 的过期查询属员工侧列表过滤，语义不同，保持不动）。
- 不新增 API 端点、不改数据库 schema/迁移、不改 IAM 权限。
- 不修复生产/预生产已有数据；不部署、不执行 `make release`。

*Model: deepseek/deepseek-flash*



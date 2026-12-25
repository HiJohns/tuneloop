# TestPlan 约定（status:readyForConfirm → 测试计划）

> 适用于 tuneloop 的正式验收状态机（`status:waitForConfirm` → `status:readyForConfirm`）。实现：`scripts/testplan_attach.py`（自动编组）、`scripts/testplan_result.py`（结果回评）+
> `~/.config/opencode/scripts/ready-for-confirm.sh`（状态迁移）。本文件是两者的共同口径。

## C1 归属不变式（强制）

> 每个处于 `status:readyForConfirm` 的 open Issue，
> **必须且只能**被一个 open `[TestPlan]` 的 `<!-- testplan-items: ... -->` 引用。

- 未编组 = `WARN:UNGROUPED`；重复编组 = `WARN:DUPLICATE`；
- 已有 `grouped` 但不在任何 open 计划的（历史遗留）= 重新纳入候选；
- 违反不变式只报告，不自动改状态。

## C2 组键与规模

优先级：**平台 → 前置账号/数据 → 只读先于写 → 规模**。

| 平台 | 键前缀 | 典型前置 | 默认验收方式 |
|---|---|---|---|
| 后端 API | `api-<topic>` | 预生产 + 角色 token（只读优先） | `auto`（`scripts/acceptance_api.py`） |
| PC 浏览器 | `pc-<topic>` | preweb + 角色账号 | `human` |
| weapp 真机 | `weapp-<topic>` | 体验版 + 真机 | `human` |
| DB·运维 | `ops-<topic>` | cadenza + Owner 授权 | `ops` |
| 外部依赖 | `ext-<topic>` | 外部单号/回执 | `ops` / `SKIP[external]` |

- 目标 **6–10 项 / 30–60 分钟**；同平台同前置 **3–5 项**可单独成组；
- 单平台不足 3 项 → 并入 `<platform>-mixed`（api 为 `api-ungrouped`）；
- **禁止**把「需 Owner 授权写库」与「自助可测」放同一组；
- **禁止**把「外部等待」与「可判 PASS/FAIL」放同一组。

## C3 新项 → 复用还是新建（决策树）

```
1) 有 open 的 testPlan 同 key + items < 10 + 创建 ≤7 天？
      → 追加（更新 testplan-items / 清单 / Refs + 一条 comment）
2) platform ∈ {ops, ext} 且已有同平台 open 计划（有剩余容量）
      → 追加（预生产类优先 ops-*prerelease*；宿主/生产类优先 *host-prod*）
3) 否则 → 新建 [TestPlan] <key> <YYYY-MM-DD>（同日重名用 -b/-c 后缀）
4) 计划已关闭 → 一律新建，不复活旧计划
5) 无法判定平台 → api-ungrouped，24h 内人工分流（并入或拆出）
```

## C4 计划单内容

沿用 testplan 模板，并补充：

- `验收方式` 逐项标注：`auto`（可脚本化）/ `human`（UI/真机）/ `ops`（需授权）；
- `阻塞归属`：`owner-auth` / `external:<单号>` / `device` / `none`（收口时据此判 `SKIP[external]` 或 `INVALID_SKIP`）；
- 数据准备必须包含「测后还原」。

## C5 生命周期

- 计划保持 open 直到 `MISSING=0`、`INVALID_SKIP=0` 且所有 FAIL 根因已交接；
  **FAIL 不阻止关闭计划**；
- 计划 open 超过 **14 天**且有未结论项 → 每周一提醒（只评论，不新建 Issue）；
- 计划关闭后，其 items 的 `grouped` 保留，直到 `/prerelease result` 收口对应验收单。

## C6 与验收状态机的关系

- 计划是验收容器，**不写 `status:*`**；
- 组候选唯一口径为正式 `status:readyForConfirm`；旧 bare `readyForConfirm` 标签已废弃（见一次性迁移）；
- `confirm pass|fail` 仍由 `/prerelease result`（旧）或验收状态机（新）执行，二选一。

## C7 自动化

`wait-confirm-daemon.sh` 在 `ready-for-confirm.sh --apply` 成功后调用：

```bash
python3 scripts/testplan_attach.py --repo <repo> --apply
```

- 幂等：已在 open 计划 items 中的跳过；重复执行不重复建单/追加；
- 单飞与日志沿用守护（`~/.local/state/opencode/wait-confirm/daemon.log`）；
- 手动 dry-run：`python3 scripts/testplan_attach.py --repo "$PWD"`（`--json` 机器可读）。

## C8 一次性计划原则（Owner 2026-12-13）

> **testplan 是一次性执行容器，不是全生命周期跟踪。** 生命周期始终归各个 Issue
> （`status:*` / 验收状态机），计划关闭不改变原 Issue 状态。

- **每个 item 必须有 disposition 才能关闭计划**：`PASS` / `FAIL` /
  `SKIP[external]` / `DEFER`。
- `DEFER` 必须链接继续跟踪的载体：`blocked_by: #N`（根因/修复单）和/或
  `retest_plan: #M`（新计划）；**不得无处置丢弃**。
- 不因 `blocked` / 部分覆盖 / 设备缺失而长期保持计划 open；这些项转由 Issue
  或新 plan 跟踪。
- 计划关闭后不复活；后续发布/设备补测用**新的** testplan 覆盖。
- 本次范例：#3141 关闭，iOS 未覆盖项转入 #3382 `weapp-ios-retest`，地址问题
  继续由 #3369 / #3371 跟踪。
- `/prerelease result` 支持 `PASS` / `FAIL` / `SKIP[external]` / `DEFER`（`BLOCKED` 同义）；
  `DEFER` 必须带 `blocked_by=` / `retest_plan=`，不改 Issue；`--no-issue-close`
  可只记录结果并关闭计划，实现“计划 / Issue 收口解耦”。（#3384）

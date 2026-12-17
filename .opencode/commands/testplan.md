---
description: 将 status:readyForConfirm 编组为测试计划；测试完成后按结果关闭/重开 Issue（默认 dry-run，项目本地流程）
agent: build
---

# /testplan — status:readyForConfirm 编组与结果回评

把当前板上 `status:readyForConfirm` 的 Issue 按「平台 + 前置账号/数据」编成若干组，每组一个测试计划 Issue（标签仅 `testPlan`），并给原单加 `grouped`（**保留 `status:readyForConfirm`**，不关闭原单）。

> 标签语义（正式验收流程）：`status:waitForConfirm` = 部署侧待办（等部署）；`status:readyForConfirm` = 已部署、可人工复测；`grouped` = 已并入测试计划。编组后原单仍是「可复测」，因此保留 `status:readyForConfirm`，不写回 `status:waitForConfirm`。旧口径 bare `readyForConfirm` 已废弃，不再作为候选。

测试完成后，在计划单上发一条 `## Test Results` 评论，再用 `result` 子命令按结论关闭验收单、重开根因单，并在所有测试点都有结论时关闭计划单。

幂等性：
- 编组只选 `status:readyForConfirm`、不含 `grouped`、且不是 `testPlan` 计划单；改标记后重复执行不会重复编组。
- 结果回评只处理 `MISSING=0` 的完整结果；重复执行不重复关闭/评论/重开。

## 参数

```text
/testplan                          # dry-run：打印分组，不写 GitHub
/testplan apply                    # 创建计划单并改原单标记
/testplan result <plan#> [--no-issue-close]           # dry-run：打印将关闭/重开的单
/testplan result <plan#> apply [--no-issue-close]     # 执行结果处理（--no-issue-close 只记录，不改 Issue 状态）
```

可选 `--comment <评论ID或URL>` 指定结果评论；默认汇总该计划单上**所有** `## Test Results` 评论。

## 硬性规则

### 编组

1. 只处理：`state=open`、有 `status:readyForConfirm`、**没有** `grouped`、**没有** `testPlan`。
2. 原单只做：add `grouped`（**保留 `status:readyForConfirm`**）；**不写** `status:waitForConfirm`。
3. **不关闭原单**；不修改标题/正文；只留一条评论：`已并入测试计划 #<plan>；结果由 /testplan result 处理。`
4. 先创建**全部**计划单，成功后再改原单；任一创建失败 → 关闭已创建的计划单（`not planned`）并退出，不改任何原单。
5. 标签不存在时先创建：`testPlan`、`grouped`、`status:readyForConfirm`。

### 结果回评

1. **所有测试点都有 disposition 才执行**：`MISSING>0` → 只输出缺失列表，**不做任何 close/reopen**。
2. PASS → 默认关闭验收单（`completed`）；`--no-issue-close` 时只记录。
3. FAIL → 默认关闭验收单（`not planned`）+ 重开根因单（`status:todo`）+ 关联评论；`--no-issue-close` 时只记录。
4. SKIP → **仅 `SKIP[external]`** 关闭验收单（`not planned`）+ 评论原因；不重开根因。
   `SKIP[config]` / `SKIP[data]` / `SKIP[deploy]` / 无分类 → `INVALID_SKIP`：不关闭、不计数为有结论，计划单保持 open，并输出补齐步骤（配置/数据/部署）。
5. DEFER / BLOCKED → 只记录，**不改 Issue**；必须带 `blocked_by` / `retest_plan`，缺链接 → `INVALID_DEFER`，计划保持 open。
6. 计划单关闭条件：`MISSING=0` 且 `INVALID_SKIP=0` 且 `INVALID_DEFER=0` 且所有 FAIL 的根因都成功交接（已重开/已 open）；**FAIL>0 不阻止关闭；DEFER 不阻止关闭**。
7. 根因交接失败（跨仓无权限等）→ `CROSS_REPO_MANUAL`，计划单保持 open，等人工重开后重跑。

## 编组执行步骤

### 1. 拉取候选

```bash
gh issue list --state open --label status:readyForConfirm --limit 200 \
  --json number,title,body,labels,url
```

过滤掉 `labels` 中含 `grouped` 或 `testPlan` 的；为空则输出 `NO_CANDIDATES` 并结束。

同时读取现有 open `testPlan` 单，用于防重：

```bash
gh issue list --state open --label testPlan --limit 200 --json number,title,body
```

若候选编号已出现在某个 open 计划单正文的 `<!-- testplan-items: ... -->` 或 `Refs` 中，跳过该候选。

### 2. 分组

按顺序判定，同组内聚、组间不重叠：

1. **平台**：`weapp 真机` / `PC 浏览器` / `curl 后端` / `DB·运维` / `外部依赖`；
2. **前置账号/数据**：同账号、同组织、同数据状态的放一起；需要改同一批数据的放一起；
3. **依赖顺序**：先只读、再写；先单账号、再多账号；
4. 每组 **6–10 项**，预计 30–60 分钟；超过 10 项拆 `A/B`；少于 4 项可并入同平台相邻组。

组名使用稳定 key：`weapp-<topic>` / `pc-<topic>` / `api-<topic>` / `ops-<topic>` / `ext-<topic>`。

计划单标题：`[TestPlan] <组名> <YYYY-MM-DD>`。

### 3. dry-run 输出

| 组 | 标题 | 原单 | 平台 | 前置 | 预计 |
|---|---|---|---|---|---|

末尾：`CANDIDATES=<n> GROUPS=<m> DRY_RUN=1`。到此结束。

### 4. apply

每组创建计划单：

```bash
gh issue create \
  --title "[TestPlan] <组名> <YYYY-MM-DD>" \
  --label testPlan \
  --body-file <临时文件>
```

计划单正文模板（**必须包含隐藏 items 标记**）：

```md
## 测试计划：<组名>

- 平台：<weapp / PC / curl / DB / 外部>
- 预计耗时：<n> 分钟
- 前置：<账号、密码、组织、数据状态、环境>
- 来源：<n> 个 status:readyForConfirm 单

<!-- testplan-items: 2803,2810,... -->

## 数据准备

- 账号/角色/组织：
- 夹具/种子数据（脚本或 SQL；须可重复执行）：
- 期望初始状态（可查询/可断言的字段）：
- 准备验证命令（执行前必须 PASS）：
- 测后还原（必须；禁止留下脏数据）：

## 配置准备

| 配置项 | 当前值 | 需要值 | 提供方 | 验证方式 |
|---|---|---|---|---|

## 阻塞分类

- 配置缺失（可补）→ 写出补齐步骤与责任人，**不作为 SKIP**
- 数据缺失 → 归入「数据准备」，**不作为 SKIP**
- 代码未部署 → 先部署再测，**不作为 SKIP**
- 外部依赖（本系统无法提供，如微信支付分商务准入）→ 可 `SKIP[external]`，须附外部单号/回执与 Owner 确认

## 清单

- [ ] #2803 <标题>
  - 期望：<从原单提取的验收口径>
  - 证据：<截图/日志/回执要求>
- [ ] #2810 ...

## 结果

测试完成后在本单评论 `## Test Results`，然后执行 `/testplan result <本单号> apply`。

## Refs

#2803 #2810 ...
```

全部创建成功后，逐条改原单：

```bash
gh issue edit <N> --add-label grouped --add-label status:readyForConfirm
gh issue comment <N> --body "已并入测试计划 #<plan>；结果由 /testplan result 处理。"
```

输出：`PLAN=<plan#> ISSUES=<N1,N2,...>`。

## 结果回评

### 评论格式

在计划单上发评论：

```md
## Test Results

#2803 PASS
#2810 FAIL: 点击「添加成员」后无反应，控制台 500
#2851 SKIP: 阻塞于 beaconiam#523
#2817 DEFER: blocked_by=#3369 retest_plan=#3382
#2819 BLOCKED: blocked_by=#3371
#2820 通过
```

也支持表格：

```md
| Issue | 结果 | 说明 |
|---|---|---|
| #2803 | PASS | |
| #2810 | FAIL | 点击无反应 |
| #2851 | SKIP | 阻塞于 beaconiam#523 |
| #2817 | DEFER | blocked_by=#3369 retest_plan=#3382 |
| #2819 | BLOCKED | blocked_by=#3371 |
```

- PASS：`PASS` / `通过` / `✅`
- FAIL：`FAIL` / `失败` / `不通过` / `有问题` / `❌`
- SKIP：`SKIP[external]: <原因>`（**唯一有效分类**）；`SKIP[config]` / `SKIP[data]` / `SKIP[deploy]` 与无分类的 `SKIP:` 一律判 `INVALID_SKIP`（见下）
- DEFER / BLOCKED：延期/阻塞，**不改 Issue 状态**；必须带
  `blocked_by=#N` 或 `retest_plan=#M`（至少一个），否则判
  `INVALID_DEFER`；计入 disposition，不算 `MISSING` / `INVALID_SKIP`。
- 同一 Issue 多次出现 → 以**最后一条**为准，输出 `OVERRIDDEN` 计数。

### 解析与完整性

1. 读取计划单正文，优先解析 `<!-- testplan-items: ... -->`；没有则用清单 `- [ ] #N`；再没有则用 `## Refs`。
2. 汇总该计划单所有 `## Test Results` 评论（按时间顺序），每个 item 取最后结果。
3. `MISSING` = 计划 items 中没有任何 disposition（PASS/FAIL/SKIP/DEFER/BLOCKED）的编号。
4. `INVALID_DEFER` = DEFER/BLOCKED 但缺 `blocked_by` / `retest_plan` 的项；不计入 disposition，计划保持 open。
5. **`MISSING>0` → 不执行任何写操作**，输出缺失列表，结束。
6. `--comment` 指定评论时，只解析该评论；仍要求覆盖全部 items。
7. `--no-issue-close`：只记录结果并关闭计划，**不关闭/不重开任何验收单/根因单**（DEFER/BLOCKED 本来就不改 Issue）。

### PASS

- 验收单仍 open → `gh issue close <N> --reason completed`；
- 已关闭 → `NOOP`。

### FAIL

1. 解析最初的根因 Issue（不是验收单）：
   - 优先 `<!-- ops-followup:v1 origin=#N -->` / `<!-- followup:v1 origin=#N -->`；
   - 其次标题 `[Ops-Followup of #N]` / `[Follow-up of #N]` / `[Sub-task of #N]` / `[External-Dep of #N]`；
   - `Parent: #N` 仅在标题命中上述前缀时跟随（避免普通正文误判）；
   - 支持 `beaconiam#490` / `owner/repo#N`；默认沿用当前仓库 owner；
   - 用 `(repo, number)` visited 集合防环，最多 5 层。
2. 重开根因：
   - 同仓且已关闭 → 在仓库根目录执行
     `bash ~/.config/opencode/scripts/opencode_gh.sh reopen <root> <评论临时文件>`
     （自动置 `status:todo`、清 agent 标签、hold 依赖）。
   - 同仓且已 open → 不改状态；若误带 `status:done` 则移除并加 `status:todo`；补评论（无同标记时）。
   - 跨仓 → `gh issue reopen -R <owner/repo> <N>`；若该仓有 `status:todo` 标签则加上，否则输出 `CROSS_REPO_MANUAL`（计划单保持 open）。
   - 评论必须含：`测试计划 #<plan>`、失败项 `#<item>`、现象、执行环境，以及
     `<!-- testplan-result:plan=<plan> item=<item> -->`。
3. 验收单：
   - 仍 open → `gh issue close <N> --reason "not planned"`，评论
     `测试未通过，根因 #<root> 已重开；本验收单关闭，后续以测试计划 #<plan> 为准。`
   - 已关闭 → 只补评论（无同标记时）。

### SKIP

- `SKIP[external]: <原因>`（附外部单号/回执）：
  - 验收单仍 open → `gh issue close <N> --reason "not planned"`；
  - 评论 `SKIP[external]: <原因>；测试计划 #<plan> 记录。`；
  - 不重开根因；计入「有结论」。
- `SKIP[config]` / `SKIP[data]` / `SKIP[deploy]` / 无分类：
  - 输出 `INVALID_SKIP: #<item> <分类>`，并给出补齐动作（补配置 / 补数据准备 / 先部署）；
  - **不关闭**验收单，不计入「有结论」；计划单保持 open。

### DEFER / BLOCKED

- 语法：`DEFER: blocked_by=#N` / `DEFER: retest_plan=#M`（两个可同时给）；
  `BLOCKED` 为同义别名，输出按 `DEFER` 统计。
- 计入 disposition；**不关闭、不重开**验收单/根因单，不改 `status:*`。
- 缺链接 → `INVALID_DEFER`：不写、不计数、计划保持 open。
- 计划关闭条件只看“每个 item 都有 disposition”，不要求全部 PASS；
  DEFER 是合法 disposition。
- 未来条件具备时新建 testplan 或重开对应 Issue，不复用已关闭计划。

### 计划单收尾

- `MISSING=0` 且 `INVALID_SKIP=0` 且 `INVALID_DEFER=0` 且 `REOPEN_FAILED=0` 且 `CROSS_REPO_MANUAL=0`：
  - 先处理完所有 PASS/FAIL/SKIP[external]（`--no-issue-close` 时只记录，不关闭/重开 Issue）；
  - DEFER/BLOCKED 不改 Issue；
  - 关闭计划单（`completed`），评论汇总
    `PASS=<n> FAIL=<n> SKIP=<n> DEFER=<n> REOPENED=<n>`，带
    `<!-- testplan-result-summary:plan=<plan> -->`；
- 否则保持 open，评论汇总 `PASS=<n> FAIL=<n> SKIP=<n> DEFER=<n> MISSING=<n> INVALID_SKIP=<n> INVALID_DEFER=<n> REOPEN_FAILED=<n> CROSS_REPO_MANUAL=<n>`。
- 计划单已关闭时执行 result → `PLAN_ALREADY_CLOSED`，不再处理。

## 一次性迁移（旧标签态 → 新语义）

旧口径 bare `readyForConfirm` 已废弃；剩余 open Issue 若仅带旧标签，迁移到正式 `status:readyForConfirm`（保留其余标签）：

```bash
# 1) 旧 bare readyForConfirm（缺 status:readyForConfirm）→ 补正式状态标签
gh issue list --state open --label readyForConfirm --limit 500 --json number,labels \
  -q '.[] | select([.labels[].name] | index("status:readyForConfirm") | not) | .number' | \
while read -r n; do
  gh issue edit "$n" --add-label status:readyForConfirm
done

# 2) 清理旧 bare 标签（可选，幂等）
gh issue list --state open --label readyForConfirm --limit 500 --json number \
  -q '.[].number' | while read -r n; do
  gh issue edit "$n" --remove-label readyForConfirm
done
```

## 幂等

- 关闭前查 `state=open`；重开前查 `state=closed`；
- 评论前查是否已有对应 `<!-- testplan-result:... -->` / `<!-- testplan-result-summary:... -->` 标记；
- 重复执行同一评论 → `NOOP`，不产生重复评论/重复 reopen；
- 部分结果评论不产生任何写操作（`MISSING>0`）。

## 输出

```text
PLAN=<plan#> PASS=<n> FAIL=<n> SKIP=<n> DEFER=<n> MISSING=<n> INVALID_SKIP=<n> INVALID_DEFER=<n> CLOSED=<n> REOPENED=<n> CROSS_REPO_MANUAL=<n> REOPEN_FAILED=<n> NOOP=<n>
```

## 边界

- 不做测试执行，只处理结论。
- 不改 `status:*`（除重开根因时按 reopen 规则置 `status:todo`）、不改父任务、不改业务代码。
- DEFER/BLOCKED 永不改 Issue 状态；`--no-issue-close` 下 PASS/FAIL/SKIP 也不改 Issue，只记录并收计划。
- 默认 dry-run；写 GitHub 前必须带 `apply`。

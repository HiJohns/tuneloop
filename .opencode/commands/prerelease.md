---
description: 预生产发布：同步 origin/develop 到 main、worktree 构建、部署预生产、上传小程序、更新 Release Dashboard、放行 readyForConfirm 并更新 TestPlan；含 result 子命令
agent: build
---

# `/prerelease` — 预生产发布 + 验收放行 + testplan 编组/结果回评

机械流程全部由 `scripts/prerelease.sh` 实现（与 cron `scripts/wait-confirm-daemon.sh` 共用同一套逻辑、同一把 release 锁和 host heavy-lock）：

- 以 `origin/develop` 的已推送代码为准（`git fetch` 后），在独立 detached worktree 中操作，不受当前工作树/未提交改动影响；
- 沿用现有发布策略：把 `origin/develop` 合入 `main`，patch bump `VERSION`，push `main`；
- 服务端比较**预生产 `/api/config` 的 build**；小程序比较 **Dashboard Issue 中记录的上次预生产 weapp commit**（miniprogram-ci 无法查询 miniProgram 体验版版本；缺失状态按全新上传处理）；
- 纯文档改动或已是最新时跳过构建/发布；服务端与小程序分别判断是否更新；
- 服务端执行 `make release`（预生产构建+Seafile 上传+cadenza 部署）；小程序执行 `make weapp-build-pre` + `make weapp-upload-dev`；
- 验证 `/api/config`、systemd、日志 FATAL/panic、API smoke（必要时渲染 smoke）；失败立即收集证据并回滚预生产，**不会**做 `waitForConfirm → readyForConfirm`；
- 成功后更新 Release Dashboard Issue（preprod 表 + weapp 状态）、执行 `waitForConfirm → readyForConfirm`、自动 `testplan_attach.py`；
- 全部为程序操作，脚本输出结构化结果；AI 只需报告结果、失败证据与微信后台手动设体验版的提醒。

## 用法

```bash
# 执行（等价于 /prerelease）
bash scripts/prerelease.sh --apply

# 只查看计划，不写任何东西
bash scripts/prerelease.sh --dry-run

# 强制重发/强制更新小程序（调试用）
bash scripts/prerelease.sh --apply --force-server
bash scripts/prerelease.sh --apply --force-weapp

# 旧 /testplan result 已迁入：
bash scripts/prerelease.sh result <plan#>                 # dry-run
bash scripts/prerelease.sh result <plan#> apply           # 写 GitHub
bash scripts/prerelease.sh result <plan#> apply --no-issue-close
bash scripts/prerelease.sh result <plan#> apply --comment <评论ID或URL>
```

## `/prerelease result`（原 `/testplan result`）

由 `scripts/testplan_result.py` 实现同一套标准：

- 默认 dry-run；`apply` 才写 GitHub。
- 解析计划单 `<!-- testplan-items: ... -->`（或清单 `- [ ] #N` / `## Refs`）与所有 `## Test Results` 评论（支持逐行 `#N PASS|FAIL|SKIP[external]|DEFER` 或表格），同一项以最后结果为准。
- `MISSING>0` / `INVALID_SKIP` / `INVALID_DEFER` 时不做任何关闭/重开写操作，计划保持 open。
- `PASS` → 关闭验收单（`--no-issue-close` 除外）；`FAIL` → 解析根因 Issue（`origin=` marker / Follow-up 标题链）并接手重开/置 `status:todo`，关闭验收单；`SKIP[external]` 关闭验收单；`DEFER/BLOCKED` 必须带 `blocked_by=` 或 `retest_plan=`，不改 Issue。
- 所有项有合法结论且无 reopen 失败时评论汇总并关闭测试计划单。

## 语义 AI 负责

- 读取脚本输出后向用户汇报本次发布版本、build、weapp 版本/commit、Dashboard 链接、放行与 testplan 结果；
- 失败时阅读 evidence 文件并向用户解释根因/回滚状态；
- 提醒：预生产小程序上传的是**开发版**，需在微信公众平台手动设为**体验版**。

其他规则见 `docs/ops/testplan-convention.md` 与 `docs/ops/release-automation.md`。

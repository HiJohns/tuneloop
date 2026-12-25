# 发布自动化（`/prerelease` 与 `/release`）

> 入口命令：`.opencode/commands/prerelease.md`、`.opencode/commands/release.md`
> 机械实现：`scripts/prerelease.sh`（`scripts/prerelease_core.py`）、`scripts/release.sh`（`scripts/release_prod.py`）、`scripts/release_lib.py`、`scripts/release_dashboard.py`、`scripts/testplan_result.py`
> 计划与处理规则：`docs/ops/testplan-convention.md`、`docs/ops/release-checklist.md`

## 职责边界：程序操作 vs 语义 AI

| 操作 | 归属 | 位置 |
|---|---|---|
| git fetch、基于 `origin/develop` 在独立 detached worktree 构建（不碰当前开发工作树） | 程序 | `prerelease_core.py` / `Worktree` |
| `main` 合入 `origin/develop` + patch bump `VERSION` + push `main`（沿用现有策略） | 程序 | `prerelease_core.py:create_release_commit` |
| 服务端状态比对（直接读取预生产 `/api/config` 的 build） | 程序 | `release_lib.py:remote_config/build_matches_commit` |
| 小程序状态比对（Dashboard 记录的上次 preprod weapp commit；缺失 → 全新上传） | 程序 | `Dashboard` + `determine_plan` |
| 纯文档/无变化跳过；服务端与小程序分开跳过 | 程序 | `determine_plan` |
| `make release` 预生产构建/Seafile/cadenza 部署；`make weapp-build-pre` + `weapp-upload-dev` | 程序 | `prerelease_core.py` |
| 部署后健康检查：`/api/config`、systemd active/NRestarts、FATAL/panic、API/渲染 smoke | 程序 | `release_lib.py:service_health_check` |
| 失败收集证据、回滚到上一预生产/生产快照 | 程序 | `release_lib.py:collect_service_evidence/rollback_environment` |
| Dashboard Issue 两张表 + weapp 状态维护 | 程序 | `release_dashboard.py` / `release_lib.py:Dashboard` |
| `waitForConfirm → readyForConfirm`、`testplan_attach.py` 编组 | 程序 | `prerelease_core.py` |
| `/prerelease result`（原 `/testplan result` 结果回评） | 程序 | `scripts/testplan_result.py` |
| 生产门禁（`release-data-gate.sh --env production`）、生产包选择（当前预生产活动包）、`release.sh` 提升 | 程序 | `release_prod.py` |
| 生产小程序从预生产最后 weapp commit 编译（prod apiBase/iam 配置）+ 上传 `APP_VERSION=VERSION` | 程序 | `release_prod.py` |
| 发布后日志/版本监控、失败回滚与证据 | 程序 | `release_lib.py` |
| 审阅 dry-run 结果、解释风险/迁移、生成 Release Notes 摘要 | 语义 AI / Owner | `/release` 命令 |
| 获取 Owner 生产发布确认（`--confirm-production`） | 语义 AI / Owner | `/release` 命令 |
| 微信公众平台手动把预生产开发版设为体验版；生产提交审核/发布 | 人工（AI 无后台权限） | `/prerelease` / `/release` 提示 |
| 汇报结果、失败根因说明、30 分钟监控提醒 | 语义 AI | 命令提示 |

## 单一实现、同一把锁

- cron `scripts/wait-confirm-daemon.sh` 不再自己实现发布流程：只保留触发阈值、高峰静默、冷却和自身防重入，触发后调用 `scripts/prerelease.sh --apply --source daemon`。
- 手动 `/prerelease` 与 `/release` 都通过 `scripts/prerelease.sh` / `scripts/release.sh` 进入：
  1. `$HOME/.local/state/opencode/releases/tuneloop.lock` 非阻塞互斥（并发时返回 75，不重复发布）；
  2. 共享 host `heavy-lock.sh --scope host`（与其他重操作同一把锁）。
- 当前 cron 每分钟执行一次 `wait-confirm-daemon.sh`；自动与手动共用实现与锁，不会各跑一套。

## 状态与跳过判定

- **服务端**：直接读取预生产/生产 `/api/config` 的 `version` + `build`（不依赖本地历史文件）；预生产不可达/无 build 视为“空”，按全新处理。
- **小程序**：`miniprogram-ci` 的 `getLatestVersion` 仅支持 plugin 类型，无法查询 miniProgram 体验版/开发版版本；因此由 Release Dashboard Issue 记录 `preprod_weapp` / `prod_weapp` 的 `version`（APP_VERSION）、`archive`、`commit`（完整 SHA）。记录缺失或 commit 无法解析时按全新上传。
- **纯文档**：`docs/**`、根 README/AGENTS、`.opencode/**/*.md` 变动不触发构建。
- **服务端路径**：除文档、`VERSION`、`frontend-mobile/src/pages-weapp/**` 之外的变更。
- **小程序路径**：`frontend-mobile/**` 变更。
- Dashboard：项目内唯一 Release Dashboard Issue（label `release-dashboard`，标题 `[Release Dashboard] tuneloop`），正文包含：
  - `Prerelease (since last production release)` 表：每次成功预生产发布的时间、target version、server action/version/build、weapp action/APP_VERSION/archive/commit、Changes（放行 Issue 列表/提交摘要）；
  - `Release Notes` 表：每次生产发布的版本、build、weapp 版本/commit、Summary；
  - 隐藏 `release-state:v1` JSON：仅保存 Dashboard 无法从服务端 API 获取的 weapp 状态。
  - 生产发布成功后把 prerelease 行汇总进 Release Notes 并清空 prerelease 表；失败/回滚不动这两张表，只在 Dashboard 发失败证据评论，且**不做** `waitForConfirm → readyForConfirm`。

## `make release` 本地路径

`Makefile` 中不再假设本机存在 `/opt/flow`：

- `RELEASE_DIR ?= $(CURDIR)/releases`（ignored）
- `RELEASE_BUILD ?= $(CURDIR)/tmp/release_build_$(TIMESTAMP)`（ignored）
- Seafile 上传仍使用固定远端文件名 `test.zip` 维持分享链接不变，但本地暂存改为 `$(RELEASE_DIR)/.upload/test.zip`，不再写 `~/test.zip`。
- `weapp-upload-*` 的 `--pp` 改用 `$(abspath ...)`，支持 worktree 通过 `WEAPP_RELEASE_DIR` 把归档写回主仓库 `releases/`。

## 构建隔离

`prerelease_core.py` / `release_prod.py` 通过 `git worktree add --detach` 在 `~/.cache/opencode-release/`（可用 `RELEASE_WORKTREE_BASE` 覆盖；不用小容量 `/tmp` tmpfs）创建临时 worktree，运行 `scripts/worktree-post-create.sh` 链接 `node_modules`，并软链 gitignored 的小程序私钥，结束后移除；当前开发分支/未提交改动不受影响。

## 测试与本地检查

```bash
python3 -m py_compile scripts/release_lib.py scripts/prerelease_core.py scripts/release_prod.py scripts/testplan_result.py scripts/release_dashboard.py
bash -n scripts/prerelease.sh scripts/release.sh scripts/wait-confirm-daemon.sh
# 只读预览：
bash scripts/prerelease.sh --dry-run
bash scripts/release.sh

# `make prerelease` 等价于 `bash scripts/prerelease.sh --apply`
# （内部仍调用 `make release` 完成构建/预生产部署）
```

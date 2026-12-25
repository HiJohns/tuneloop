---
description: 生产发布：把当前预生产包按 release.sh 提升生产、按预生产最后 weapp commit 编译并上传生产小程序、验证/回滚与更新 Release Notes
agent: build
---

# `/release` — 生产发布（提升当前预生产版本）

机械流程由 `scripts/release.sh`（`scripts/release_prod.py`）实现：

- 服务端严格使用**当前预生产服正在运行的版本/包**（`/api/config` + cadenza 上活动快照对应的 `tuneloop-pre_*.zip`），在 cadenza 执行 `/opt/flow/release.sh <pkg>`；不取最新/未验证的其他包；
- 生产数据迁移门禁：针对 prod → preprod 的迁移差异执行 `scripts/release-data-gate.sh --env production`（生产拒绝 `WARN_ONLY`）；
- 小程序从 Dashboard 记录的**预生产最后一次 weapp commit**（不是当前 main/develop 新提交）编译 `weapp-build-prod`，上传 `APP_VERSION = 该 commit 的 VERSION`（必须高于 Dashboard 记录的上一次生产 weapp 版本），apiBaseUrl 指向生产 `wx` / `/api/config` 的 `iam` 等生产配置；预生产推送后新增提交不会混入生产；
- 验证生产 `/api/config` 版本/build、systemd、FATAL/panic、API smoke；失败收集证据并回滚到上一个生产包，不改 Dashboard 的 prerelease 表；
- 成功后更新 Release Dashboard：把 prerelease 表汇总写入 Release Notes 表（release notes），清空 prerelease 表，并更新 prod weapp 状态；
- 生产部署/有迁移时需 Owner 明确确认。

## 标准操作流程

1. **先 dry-run**：
   ```bash
   bash scripts/release.sh
   ```
   展示待发布的预生产版本/build、目标生产版本、服务端是否需提升、weapp 源 commit/APP_VERSION、生产门禁结果、可回滚 zip。
2. **语义 AI 审阅并生成 release notes 摘要**：根据 dry-run 与 Dashboard 的 prerelease 表，总结本次生产发布解决的问题与推出的新功能（简明中文/英文均可）。把摘要写入文件或用 `--summary` 传入；若不传，脚本会按 prerelease 表自动生成结构化摘要。
3. **向用户确认生产发布**（明确展示上述计划与摘要），得到确认后执行：
   ```bash
   bash scripts/release.sh --apply --confirm-production --summary-file <摘要文件>
   # 或 --summary "……"
   ```
4. **汇报**：输出中的 `PROD_VERSION/PROD_BUILD/SERVER_DEPLOYED/WEAPP_UPLOADED/WEAPP_VERSION/WEAPP_COMMIT/ROLLBACK_ZIP/DASHBOARD/LOG`；并提示：
   - 生产日志与 `/api/config` 需观察 ≥30 分钟；
   - 生产小程序上传后仍需在微信公众平台手动「提交审核 → 发布」（AI 无后台权限）；
   - 如需回退使用 `ROLLBACK_ZIP`（或 Dashboard/日志中的上一包）。

## 语义 AI 负责

- dry-run 后向用户解释发布计划与风险（尤其迁移）；
- 生成清晰的 Release Notes 摘要；
- 获取 Owner 生产发布确认后才传 `--apply --confirm-production`；
- 失败时阅读 evidence（含 FATAL/panic 日志与回滚结果）并汇报；
- 提醒微信后台人工审核/发布与发布后监控。

机械门禁（预生产一致包、`make release-prod-preflight` 等价门禁、版本号检查、构建/上传/部署/验证/回滚/状态记录）全部在脚本内，不由 AI 手工绕过。

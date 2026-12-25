# 生产发布 Checklist（上生产前逐项勾选）

> 目标：**上生产一步成功**。原则：一切变更先在预生产完整验证 + 结构变化必须伴随迁移逻辑（教训：wx_user_bindings #483 新增表未迁移旧 `users.wx_openid` → 生产所有旧绑定用户微信登录 `wx_user_not_found`）。

---

## 0.0 IAM 产物能力探针（#2708，发布后立即执行）

```bash
# 预生产 IAM bundle 必须包含「授权码组织绑定」能力（select-org 回灌）
bundle=$(curl -s https://preiam.cadenzayueqi.com/ | grep -oE 'assets/[^"]+\.js' | head -1)
curl -s "https://preiam.cadenzayueqi.com/$bundle" | grep -c original_code   # 期望 >= 1；0 = 缺回灌能力
journalctl -u beaconiam-pre --since "10 min ago" --no-pager | grep -c 'SELECT_ORG'   # 多组织登录后应 >= 1
```

`original_code` 计数为 0 说明部署的 IAM 缺授权码组织绑定（历史上由 `origin/main` 重建导致），
多组织账号会在 PC 稳定收到 `50202`。处置：确认 `origin/main` 含该能力后重新构建部署。

## 0. 预生产就绪（发布前 ≤24h 内完成）

- [ ] 预生产已部署最新代码（tuneloop-pre / beaconiam-pre / weapp 体验版）
- [ ] 核心业务回归：登录（PC H5 / 微信）、下单支付、维修工单、退款结算
- [ ] 后端日志无 `panic` / `FATAL` / `Invalid issuer` / 静默吞错
- [ ] **结构变化专项**：本次涉及表结构/字段变化 → 迁移逻辑已在预生产执行且验证通过（含幂等重启验证），见 §3 专项卡

## 1. 构建（构建服务器 /home/coder）

```bash
# 微信小程序：先构建归档，再上传（上传不重新编译，保证发布内容=已验证内容）
cd frontend-mobile          # nvm use 22 必须！
nvm use 22
# 预生产体验版
make weapp-build-pre VERSION=YYYYMMDD-HHMMSS_COMMITID
make weapp-upload-dev VERSION=YYYYMMDD-HHMMSS_COMMITID APP_VERSION=1.0.0-dev DESC="pre release note"
# 生产正式版
make weapp-build-prod VERSION=YYYYMMDD-HHMMSS_COMMITID   # 生成 releases/weapp-prod/<VERSION>/dist-weapp
make weapp-upload-prod VERSION=YYYYMMDD-HHMMSS_COMMITID APP_VERSION=1.0.<x> DESC="release note"
# 注意：VERSION 必须命令行显式传（Makefile 的 $(origin VERSION) 判断，否则回退 1.0.0）

# tuneloop（后端 + PC + H5）——make release 默认产出到本地 releases/（ignored）并自动上传/部署到预生产；
# 推荐直接用 /prerelease（bash scripts/prerelease.sh --apply，包含 weapp/健康检查/Dashboard/ready/testplan）
make release
# 注意：make release 不含 weapp（见上方单独构建/上传）；后端 VERSION 用 VERSION 文件，前端版本自动取 git 短码。
# 注意：make release 已内置 release-preflight 静态门禁；失败即中止打包与部署
#       （非生产过渡期可 WARN_ONLY=1 make release 降级为 WARN，生产入口拒绝该降级）。

# beaconiam（build + ui + 自动 scp 到 cadenza:/opt/flow）
# #2708 前置校验：主线不得分叉（分叉时由 origin/main 构建会静默丢能力，如 select-org 回灌）
git -C ../beaconiam fetch origin
test -z "$(git -C ../beaconiam log --oneline origin/main..main)" || { echo "STOP: beaconiam 主线分叉，先归一再发布"; exit 1; }
cd ../beaconiam && make release
```

> **发布通道故障**：`make release` 的 Seafile 上传若认证失败（HTTP 400），可直接 `rsync` 上传 zip 到 `cadenza:/opt/flow/`，再执行
> `sudo TUNELOOP_APPS_BASE=/opt/tuneloop-pre/apps ./deploy.sh <pkg>.zip`。
> 正确凭据以日常 cloudus fetch 使用的 600 env 文件为准，不把密码写进仓库或 `.bashrc`。
> 若同时发布 weapp，先确认体验版已构建上传并在微信后台设为体验版；`make release` 不会带上小程序。

## 2. 部署（cadenza）

```bash
# 预生产：make release 已自动触发（Seafile 迂回 + download.sh）
# 生产：预发布包 promote 为正式包
ssh cadenza "cd /opt/flow && ./release.sh <tuneloop-pre_xxx.zip|beaconiam_xxx.zip>"
# 或直接生产构建包（若已单独出产生产版）：
ssh cadenza "cd /opt/flow && ./deploy.sh <pkg>"
```

**deploy.sh 规则（2026-08-13 修）**：
- systemd 单元跟随 `TUNELOOP_APPS_BASE`：pre 目录 → `beaconiam-pre`/`tuneloop-pre`，生产 → `beaconiam`/`tuneloop`（不再误停生产单元）
- 二进制名自动检测（tuneloop/beaconiam），不再写死
- 部署前先备份：`cp /opt/flow/deploy.sh /opt/flow/deploy.sh.bak`

## 3. 验证清单（部署后逐项）

### 3.1 服务与端口

```bash
ssh cadenza
systemctl is-active tuneloop tuneloop-pre beaconiam beaconiam-pre   # 全 active
ss -tlnp | grep -E '55[6][0-9]'
# 生产: 5558(web前端 outbound?) / 5560(iam) / 5566(wx)  ；预生产: 5562/5563/5564
```

### 3.2 IAM 密钥与 Token 链（混用必报 crypto/rsa verification error）

```bash
curl -s http://localhost:5560/api/v1/auth/public-key.pem | sha256sum   # 生产
curl -s http://localhost:5562/api/v1/auth/public-key.pem | sha256sum   # 预生产
journalctl -u tuneloop --since "30 min ago" --no-pager | grep -c "Invalid issuer"   # 必须 0
curl -s -o /dev/null -w "%{http_code}" "https://web.cadenzayueqi.com/callback..."  # OAuth 302 正常
```

### 3.3 前端版本（内容 hash 命名）

```bash
# 生产 index.html 引用的 JS 文件名 必须 = 本地构建产物
curl -s https://wx.cadenzayueqi.com/index.html | grep -oP 'index-[a-zA-Z0-9]+\.js'
grep -oP 'index-[a-zA-Z0-9]+\.js' frontend-mobile/dist/index.html
# hash 一致性（可选加强）：
curl -s https://wx.cadenzayueqi.com/assets/<name>.js | sha256sum   vs  sha256sum frontend-mobile/dist/assets/<name>.js
```

### 3.4 数据库迁移

```bash
# tuneloop：schema_migrations 最高版本 = 发版包内最新 migration 编号，dirty=false
docker exec <postgres> psql -U tuneloop_user -d tuneloop -c "SELECT version, dirty FROM schema_migrations ORDER BY version DESC LIMIT 3"
# beaconiam：启动日志确认迁移完成
journalctl -u beaconiam --since "5 min ago" --no-pager | grep MIGRATION
# 链外数据迁移必须通过独立 migrate-data/ops 入口执行；迁移完成后服务启动只做
# Required Set 校验，不得通过重启服务触发数据回填。

# 数据迁移静态门禁（有 DML 时必须有 YAML 合同 + Markdown 清单）
# 发布入口已强制：`make release` / `make release-preflight` 的第一个动作就是它；
# 下面两条命令是手工复核入口（规则见 #3305 / `docs/ops/release-data-migration.md` §9.5）。
make release-preflight                                            # 非生产（RELEASE_ENV 默认 prerelease）
make release-preflight RELEASE_ENV=production                     # 生产提升前（拒绝任何 warn-only）
# 直调门禁（排障 / CI 用）：
bash scripts/release-data-migration-check.sh --base origin/main --head HEAD \
  --contract docs/ops/releases/$(cat VERSION)/data-migrations.yaml
```

### 3.5 上传目录隔离（预生产/生产不得互指）

```bash
readlink /opt/tuneloop-pre/apps/tuneloop-pre/uploads   # → /opt/tuneloop-pre/uploads
readlink /opt/tuneloop/apps/tuneloop/uploads           # → /opt/uploads
```

### 3.6 微信小程序（上传≠可用）

- [ ] 微信公众平台「版本管理」将归档版本选为**体验版** → 真机回归
- [ ] **单 appid 策略**：预生产/生产共用 `wxcb44a1be70e356ed`（不再有独立预生产 appid）；预生产使用 `prewx` apiBaseUrl + `weapp-upload-dev`，生产使用 `wx` apiBaseUrl + `weapp-upload-prod`，域名与 apiBaseUrl 必须匹配
- [ ] 合法域名（request/uploadFile）已配好（prewx.cadenzayueqi.com / wx.cadenzayueqi.com）

## 4. 专项验证卡（本次涉及的结构/数据迁移）

### 4.0 数据迁移清单（强制）

- [ ] 本次 diff 含 `backend/database/migrations/*.up.sql` 的 DML（`INSERT/UPDATE/DELETE/TRUNCATE/MERGE`）或登记了 `data_changes` → 已填写
      `docs/ops/releases/<VERSION>/data-migration.md`（人工说明）与
      `data-migrations.yaml`（机器合同）（模板：`docs/ops/releases/_template/`，规则：`docs/ops/release-data-migration.md`）
- [ ] 静态门禁 PASS（**发布入口已强制**：`make release` / `make release-preflight` 的第一个前置，
      失败即中止打包与部署；手工复核用 `make release-preflight`，生产提升前用
      `make release-preflight RELEASE_ENV=production`）
      （`RESULT: PASS`；`WARN` 需在发布记录说明）
- [ ] 合同已登记 Required Set / `data_changes`（含 checksum、`data_version`、verification、recovery、`consistency_strategy`）
- [ ] 执行边界已声明：`backend/database/migrations` 内的 DML 必须 `legacy_schema_dml: true`（由 `m.Up()` 执行，不得再由 `migrate-data` 执行）；独立数据变更必须放在 `scripts/data-migrations/` 并走 `migrate-data`
- [ ] `single` 模式已声明 `max_expected_rows / max_duration_seconds / lock_timeout_seconds / statement_timeout_seconds`；超限必须停止
- [ ] `verification` 为结构化 assertion（id/severity/type/query/expected）；`recovery` 与 `disaster_recovery` 分离
- [ ] Applied Evidence 已核对：`schema_embedded` 走 `schema_migrations` + 工件身份；独立步骤走 `data_migration_runs(status=applied)`；Required Set 按两者并集校验
- [ ] 发布顺序已选：A（迁移先于新应用）或 B（兼容版本过渡）；fail-closed 表示不进入可服务状态（退出或 readiness 不通过）
- [ ] `status`/`verification_status` 分离：执行成功但验证失败时 `status=applied`、`verification_status=failed`，不得重跑已成功 SQL
- [ ] `--warn-only` 仅用于非生产试运行；**生产入口机器拒绝**（`WARN_ONLY=1` / `--warn-only` +
      `RELEASE_ENV=production` → `E_PRODUCTION_WARN_ONLY_REFUSED`，exit 2）
- [ ] 启用门禁前已处理 main 历史债（补清单优先；allowlist 必须限定具体 migration）
- [ ] 清单已填写「目标数据版本 / 当前数据版本 / 步进表」（每步 `data_version`、验证、回滚）
- [ ] 链外 backfill（`--migrate-*` / `scripts/migrate.sh` / `reconcile-user-cache.sh --apply` 等）已在合同/清单列出，
      并计划写 `data_migration_runs`（Phase 1）与 `data_migration_batches`（Phase 2）
- [ ] 迁移前已做 `pg_dump`/快照；生产快照副本预演已记录耗时/锁/行数；PITR/RPO/RTO 已确认
- [ ] 发布后核对 Required Set ⊆ Applied Set（checksum 一致）、`data_migration_runs` 与 `data_version` 水位；服务启动校验通过
- [ ] 即使无数据迁移，也已生成本次 inventory（`schema_changes/data_changes=0/recalc_changes=0`）

> 每次发版若含结构变化，复制本卡填入本次变更内容，预生产执行后粘贴结果到发布记录。

| 项 | 预生产实况 | 生产预期 | 验证命令 |
|----|-----------|---------|---------|
| 旧字段用户数 | 2 | = 生产 legacy 数 | `SELECT count(*) FROM users WHERE wx_openid != ''` |
| 回填后绑定数 | 2 | = legacy 数 | `SELECT count(*) FROM wx_user_bindings` |
| 迁移标记 | 20260813_wx_binding_backfill | 部署后出现 | `journalctl -u beaconiam \| grep wx_binding_backfill` |
| 幂等 | 重启后 Skip，无重复行 | 同样 Skip | 重启 + 计数不变 |
| 旧用户登录 | 林维训 (linwx1978@163.com) 微信登录直达 | 抽 1-2 个老用户真机登录 | 体验版/生产小程序 |

## 5. 回滚方案

| 组件 | 方式 |
|------|------|
| weapp | 上传更早归档：`make weapp-upload-prod VERSION=<旧归档>`（归档保留 ≥180 天） |
| tuneloop / beaconiam | `./deploy.sh` 更早的 zip 包（旧包仍留在 /opt/flow/）|
| DB 迁移 | 先确认回滚版本，需要 DDL 反向操作 → **必须先与用户确认**；数据迁移按 `docs/ops/releases/<VERSION>/data-migration.md` 的回滚/补偿执行，迁移前已留 `pg_dump`/快照 |

## 6. 发布后 24h 观察

- [ ] journalctl ERROR/FATAL 计数 0
- [ ] 支付/退款回调失败率无异常（微信支付日志）
- [ ] 旧绑定用户微信登录无 `wx_user_not_found` 上报
- [ ] 用户反馈渠道无新问题类型

---

*Last updated: 2026-08-13（wx binding 迁移专项 + deploy.sh 单元修复）*
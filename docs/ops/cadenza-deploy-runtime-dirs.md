# cadenza deploy.sh 运行期目录属主契约（#2105 / #3288 / #3635）

> 目标机：cadenza（生产 `/opt/tuneloop/apps`、预生产 `/opt/tuneloop-pre/apps`）。
> 代码权威：`scripts/cadenza/deploy.sh`（`ensure_runtime_dirs` + `--runtime-dirs-only`）。
> 相关：tuneloop #2105（`tmp/` 人脸视频静默丢失）、beaconiam#489（确认邮件自 9/4 静默丢失）、
> tuneloop #3635/#3427（协议模板/实例 PDF 私有存储 `uploads_private` 不可写 → 上传 500）。

## 1. 契约

部署脚本以 **root** 执行，服务以 **deploy** 运行（`systemd` 的 `User=deploy` / `Group=deploy`，
`WorkingDirectory=/opt/tuneloop(-pre)/apps/<service>`）。因此部署后必须保证服务侧可写的运行期目录
存在且属主为 `deploy:deploy`、模式 `755`：

| 目录 | 属主 | 模式 | 适用服务 | 谁来保障 |
|------|------|------|----------|----------|
| `$TARGET_DIR/tmp` | `deploy:deploy` | `755` | 全部服务（tuneloop / tuneloop-pre / beaconiam / beaconiam-pre） | `ensure_runtime_dirs`（#2105） |
| `$TARGET_DIR/uploads_private` | `deploy:deploy` | `755` | 仅 `tuneloop` / `tuneloop-pre` | `ensure_runtime_dirs`（#3635） |
| `$TARGET_DIR`（应用目录本体） | `deploy:deploy` | `755` | 仅 `beaconiam` / `beaconiam-pre` | `ensure_runtime_dirs`（#3288） |
| `$TARGET_DIR/debug` | `deploy:deploy` | `755` | 仅 `beaconiam` / `beaconiam-pre` | `ensure_runtime_dirs`（#3288） |

实现要点（`scripts/cadenza/deploy.sh` 的 `ensure_runtime_dirs`）：

- 全部用 `install -d -o deploy -g deploy -m 755 -- <dir>`：属主/组是**字面量**，不读环境变量，
  因此以 root 重新部署也不会把目录重置回 `root:root`。
- **禁止** `chown -R` 作用于 `$TARGET_DIR`：其下 `www` / `mobile` / `service` / `database` 是指向
  `/opt/flow/<snapshot>/` 的 symlink，递归会穿透到 release 快照（现为 `root:root 775`，必须零改动）。
- 目标必须是普通目录；缺失或本身是 symlink → `exit 1`（fail-closed，不静默创建、不跟随）。
- `uploads_private` 仅对 `tuneloop` / `tuneloop-pre` 创建（beaconiam 不建）；若
  `$TARGET_DIR/uploads_private` 已是 symlink → 在任何 `install` 之前 `exit 1`（不跟随、零写入）。
- `$TARGET_DIR` 本体只对 beaconiam 生效：tuneloop 的运行期写路径不使用 CWD，
  其目录属主不在本契约范围内。
- 后端私有存储缺省目录是相对 WorkingDirectory 的 `./uploads_private`（`backend/services/agreement_storage.go`）；
  如显式设置 `AGREEMENT_SIGNED_DIR`，其路径必须位于公开 `/uploads` 静态根之外（后端
  `assertOutsideStaticRoot` 会 fail-closed 拒绝静态根内的路径）。

## 2. 为什么

`os.MkdirAll` 以服务用户身份执行，父目录不可写时直接失败，而这类失败通常只写日志、不影响请求
返回，于是表现为**静默丢数据**：

| 事故 | 写入点 | 症状 | 根因 |
|------|--------|------|------|
| tuneloop #2105 | 人脸核验视频落 `$TARGET_DIR/tmp/` | 视频文件不生成，接口照常 200 | `tmp/` 由 root 部署创建为 `root:root` |
| beaconiam#489 | `internal/service/email_service.go` 的 `debug/`（相对 WorkingDirectory） | 确认邮件附件自 9/4 起不再落盘 | `/opt/tuneloop-pre/apps/beaconiam` 为 `root:root 755`，`MkdirAll("debug")` 被拒 |
| tuneloop #3635/#3427 | 协议模板 `agreements_template/`（后续实例 PDF `agreements_instance/`）私有存储 | 预生产上传模板 500：`mkdir uploads_private: permission denied` | `/opt/tuneloop-pre/apps/tuneloop-pre` 为 `root:root 755`，部署未创建 `uploads_private` |

两起事故同一形态：**目录属主取决于“谁执行的部署”，而部署永远以 root 执行**。生产环境之所以长期
正常，只是因为历史上目录被 deploy 用户创建过；这种“碰巧正确”不是契约。

## 3. 修复已有主机

`--runtime-dirs-only` 只做属主保障：不换版本、不动 symlink、不重启服务。用于纠正**已存在**的错误属主，
无需重新发布包：

```bash
# 预生产（beaconiam 事故现场）
sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop-pre/apps/beaconiam beaconiam
# 生产（保持与预生产一致）
sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop/apps/beaconiam beaconiam
# 预生产 tuneloop（#3635：uploads_private 纠偏）
sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop-pre/apps/tuneloop-pre tuneloop-pre
# 生产 tuneloop（#3635：与预生产保持一致）
sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop/apps/tuneloop tuneloop
```

期望输出：`OK: runtime dirs ensured under <dir> (service=<service>)`。

纠偏后核对（tuneloop 的 `tmp` 与 `uploads_private`、beaconiam 的三个目录都必须 `deploy:deploy 755`）：

```bash
stat -c "%U:%G %a %n" \
  /opt/tuneloop-pre/apps/beaconiam \
  /opt/tuneloop-pre/apps/beaconiam/debug \
  /opt/tuneloop-pre/apps/beaconiam/tmp \
  /opt/tuneloop/apps/beaconiam \
  /opt/tuneloop/apps/beaconiam/debug \
  /opt/tuneloop/apps/beaconiam/tmp \
  /opt/tuneloop-pre/apps/tuneloop-pre/tmp \
  /opt/tuneloop-pre/apps/tuneloop-pre/uploads_private \
  /opt/tuneloop/apps/tuneloop/tmp \
  /opt/tuneloop/apps/tuneloop/uploads_private
```

## 4. 主机副本同步

**`cadenza:/opt/flow/deploy.sh` 是主机本地副本，repo 的 `scripts/cadenza/deploy.sh` 改动不会自动生效。**
`download.sh`（预生产）与 `release.sh`（生产提升）都执行这一份副本（`scripts/cadenza/release.sh` 里是
`/opt/flow/deploy.sh`），所以**不同步 = 修复只停在仓库里**。#2105 的 `tmp` 属主块就是这样静默失效的：
#3288 排查时主机副本 176 行（2026-09-14），缺 #2105 属主块，也缺 #1929 的 StartLimit 警告块。

同步步骤（需要 cadenza root/scp 权限，属部署侧 Ops 动作，不是代码交付）：

```bash
scp scripts/cadenza/deploy.sh cadenza:/opt/flow/deploy.sh
ssh cadenza 'chmod 755 /opt/flow/deploy.sh && md5sum /opt/flow/deploy.sh && wc -l /opt/flow/deploy.sh'
```

校验：两侧 `md5sum` 与 `wc -l` 必须一致（本地：

```bash
md5sum scripts/cadenza/deploy.sh && wc -l scripts/cadenza/deploy.sh
```)。

同步后可先跑 `sudo /opt/flow/deploy.sh --runtime-dirs-only <dir> <service>` 验证入口存在，
再让下一次正常部署走完整路径。

## 5. 验证

仓库内（无需 root、无需 cadenza）行为回归：

```bash
bash scripts/tests/test_cadenza_deploy_runtime_dirs.sh   # 末行 RESULT: PASS
bash scripts/verify-3288.sh r1                          # 脚本结构/语法静态断言
bash scripts/verify-3288.sh r2                          # 生产入口沙箱行为
bash scripts/verify-3288.sh r3                          # 负例/幂等/含空格路径
bash scripts/verify-3288.sh r4                          # 本文档与 AGENTS.md 指针
bash scripts/verify-3635.sh r1                          # #3635 脚本结构/语法静态断言
bash scripts/verify-3635.sh r2                          # #3635 tuneloop/tuneloop-pre 沙箱行为
bash scripts/verify-3635.sh r3                          # #3635 uploads_private symlink 负例
bash scripts/verify-3635.sh r4                          # #3635 本文档契约与 AGENTS.md 指针
```

主机侧（cadenza，部署后核对）：

```bash
stat -c "%U:%G %a %n" /opt/tuneloop-pre/apps/beaconiam /opt/tuneloop-pre/apps/beaconiam/debug
stat -c "%U:%G %a %n" /opt/tuneloop-pre/apps/tuneloop-pre/tmp /opt/tuneloop-pre/apps/tuneloop-pre/uploads_private
readlink /opt/tuneloop-pre/apps/beaconiam/service          # 必须仍指向 /opt/flow/beaconiam_<snapshot>/beaconiam/service
stat -c "%U:%G %a %n" /opt/flow/beaconiam_<snapshot>/beaconiam   # 必须仍为 root:root 775（零改动）
systemctl is-active beaconiam-pre                          # active
```

判定标准：beaconiam 的 `$TARGET_DIR`、`tmp`、`debug` 与 tuneloop/tuneloop-pre 的 `tmp`、
`uploads_private` 均为 `deploy:deploy 755`；symlink 指向不变；release 快照属主或模式发生任何变化
即视为**破坏性回归**（递归 `chown` 穿透的典型症状）。

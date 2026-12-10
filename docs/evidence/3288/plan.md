## Accepted Plan (Rev 1)

Issue: #3288 — [Task] cadenza deploy.sh：beaconiam 应用目录/debug 属主统一 deploy:deploy（预生产与生产一致）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "golden-acceptance" --files "scripts/cadenza/deploy.sh,scripts/tests/test_cadenza_deploy_runtime_dirs.sh,scripts/verify-3288.sh,docs/ops/cadenza-deploy-runtime-dirs.md,AGENTS.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`。
> - selector 输出 `WARN:CHECK_UNKNOWN_TAG golden-acceptance`：`prompts/checks/index.tsv` 没有"shell / ops 脚本"这一类标签（`doc` / `code:go` / `code:js` / `api-contract` / `data-replay` / `golden-acceptance` 都不精确匹配本单）。本单按 **`golden-acceptance` 内容触发**手工执行并将其断言写入 `## G0 Golden Acceptance`；`contract-check` / `external-api-check` 由 selector 选中但**本单无 API 契约面**（仅改部署脚本 + 文档），按 `SKIP:CHECK_NOT_SELECTED` 之外的口径记为"已读、无适用行"，见 `## Input Truth & Tool Preflight`。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ls` / `awk` / `ssh <只读 stat>`；未运行 `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R2/R3）由 `/work` 的沙箱 runner 生成，**不需要 root、不需要真机部署**。

## 现状核对（只读，2026-12-10）

| 事实 | 位置 | 说明 |
|---|---|---|
| 运行期目录属主只覆盖 `tmp` | `scripts/cadenza/deploy.sh:151-152` | `install -d -o deploy -g deploy -m 755 "$TARGET_DIR/tmp"`（#2105），**无** `debug` 保障；`$TARGET_DIR` 本体属主也不保障 |
| beaconiam 的邮件调试落盘 = CWD 下 `debug/` | beaconiam `internal/service/email_service.go:460-468`（`debugDir := "debug"; os.MkdirAll(debugDir, 0755)`） | 服务 `User=deploy`、`WorkingDirectory=/opt/tuneloop(-pre)/apps/beaconiam` → 目录本体 root:root 时 `MkdirAll` 被拒（beaconiam#489：确认邮件自 9/4 静默丢失） |
| 预生产目录属主错误 | `ssh cadenza 'stat -c "%U:%G %a" /opt/tuneloop-pre/apps/beaconiam'` → `root:root 755` | `debug/` 目前是 `deploy:deploy 755`（人工补建，2026-12-10 14:02），脚本不会重建也不会纠偏 |
| 生产目录属主正确 | `ssh cadenza ... /opt/tuneloop/apps/beaconiam` → `deploy:deploy 755`，`debug/` = `deploy:deploy 755` | 生产历史由 deploy 用户创建，故一直正常 → 属主差异正是本单要消除的 |
| `$TARGET_DIR` 内 `www`/`service`/`uploads` 是 symlink | `ssh cadenza ls -la /opt/tuneloop-pre/apps/beaconiam` | `service -> /opt/flow/beaconiam_<ts>/beaconiam/service`；**禁止** `chown -R` 穿透（release 目录现为 `root:root 775`，必须零改动） |
| 部署脚本以 root 执行 | `cadenza:~/download.sh` → `sudo TUNELOOP_APPS_BASE=/opt/tuneloop-pre/apps ./deploy.sh $1`；`cadenza:~/…` 登录用户 = root | 不显式 `-o deploy -g deploy` 时目录会落 root:root（= 本单根因） |
| **cadenza 实际执行的是 `/opt/flow/deploy.sh` 主机副本** | `md5sum /opt/flow/deploy.sh` = `6ad1676…`（176 行，2026-09-14），repo 版本 187 行 | 主机副本比 repo **缺** #2105 的 `tmp` 属主块与 #1929 的 StartLimit WARN 块 → repo 改动不会自动生效（见 `## Ops Follow-up`） |
| 生产提升也走同一副本 | `scripts/cadenza/release.sh:57` `/opt/flow/deploy.sh "/opt/flow/$PROD_NAME"` | 单一副本，两条链路（预生产 download.sh / 生产 release.sh）共用 |
| 现有测试 | `ls scripts/tests` 无 `*deploy*`；`ls docs/evidence` 无 1912/1929/2105 | 本单是该脚本的**首条**行为证据；`docs/ops/release-checklist.md` 也未记录属主契约 |

## 变更设计

### D-1 运行期目录属主单点（`scripts/cadenza/deploy.sh` 新增函数）

在 `cleanup_old_releases` 之后新增（自包含、不 source 兄弟文件——`/opt/flow/deploy.sh` 是**单文件副本**，引入依赖会直接打断部署）：

```bash
# 运行期目录属主保障（#2105 tmp / #3288 debug）
# 部署以 root 执行、服务以 deploy 运行：不显式 -o/-g 时目录会落 root:root，
# 服务侧 MkdirAll / 写文件被拒并静默丢数据（#2105 人脸视频 / beaconiam#489 确认邮件）。
# 非递归：$TARGET_DIR 下 www/service/database 是指向 release 快照的 symlink，
# chown -R 会改到 release 目录属主（禁止）。
ensure_runtime_dirs() { # <target-dir> <service>
    local target="${1:-}" service="${2:-}"
    if [ -z "$target" ] || [ -z "$service" ]; then
        echo "ERROR: ensure_runtime_dirs requires <target-dir> <service>"
        return 1
    fi
    if [ ! -d "$target" ] || [ -L "$target" ]; then
        echo "ERROR: runtime dir target is not a plain directory: $target"
        return 1
    fi
    # 所有服务（既有 #2105 行为）
    install -d -o deploy -g deploy -m 755 -- "$target/tmp"
    case "$service" in
        beaconiam|beaconiam-pre)
            # #3288：应用目录本体 + 邮件调试落盘目录（beaconiam#489）
            install -d -o deploy -g deploy -m 755 -- "$target"
            install -d -o deploy -g deploy -m 755 -- "$target/debug"
            ;;
    esac
    return 0
}
```

要点（Review 期按此逐条核）：

1. 属主/组**字面量 `deploy`**（与 #2105 同口径，不引入 env 覆盖；root 重跑不会把目录重置成 root:root = 验收第 3 条）。
2. 全部 `install -d` 均带 `--` 且路径加引号（路径含空格安全）。
3. **零** `chown` / `chown -R`（`chown -R` 只允许既有的 `/opt/tuneloop-pre/uploads` 那一行，不得出现 `chown -R … $TARGET_DIR`）。
4. `$TARGET_DIR` 本体只在 beaconiam 分支应用（tuneloop 目录属主不在本单范围，见 `## Out of Scope`）。
5. 失败即 `return 1` → `set -e` 让部署中止（fail-fast，不静默继续）。

### D-2 `--runtime-dirs-only` 子命令（同文件，12 行内）

在用法检测（`if [ -n "${1:-}" ]` 之前）插入：

```bash
# 只做运行期目录属主保障（不换版本、不重启服务）：用于既有主机纠偏与本地测试。
if [ "${1:-}" = "--runtime-dirs-only" ]; then
    TARGET_DIR="${2:-}"
    SERVICE="${3:-}"
    if [ -z "$TARGET_DIR" ] || [ -z "$SERVICE" ]; then
        echo "Usage: $0 --runtime-dirs-only <target-dir> <service>"
        exit 1
    fi
    ensure_runtime_dirs "$TARGET_DIR" "$SERVICE"
    echo "OK: runtime dirs ensured under $TARGET_DIR (service=$SERVICE)"
    exit 0
fi
```

理由（Decision Lock D2）：① 让 R2/R3 能通过**真实生产入口**（同一脚本、同一函数）在无 root 沙箱内取证，避免"测一份复制实现"；② Ops 可在**不重新部署包**的前提下纠正预生产属主（本单最紧迫的现场需求）。

### D-3 主流程调用点（替换 `deploy.sh:151-152`）

```bash
# #2105/#3288: 运行期目录属主保障（tmp 全服务；beaconiam 另加应用目录本体 + debug）
ensure_runtime_dirs "$TARGET_DIR" "$SERVICE"
```

位置不变（symlink 更新之后、`systemctl start` 之前），保证服务启动前目录已就绪。

### D-4 行为回归脚本（新增 `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`）

fixture 用仓库 `tmp/`（gitignored）下的临时树，`PATH` 前置一个 `install` shim：

- shim 把 `-o deploy -g deploy` **记录**到日志（断言"以 root 部署时仍显式指定 deploy"，即验收第 3 条），再替换为当前用户/组后 `exec /usr/bin/install`（无 root 也能真实建目录）。
- 场景：
  - `s1` beaconiam 正常路径：`$TARGET_DIR` + `tmp` + `debug` 三目录存在、模式 755、属主 = 沙箱用户；`service` symlink `readlink` 不变、release 目录 `stat`（属主+模式）与调用前完全一致；`install` 调用恰 3 次且每次都含 `-o deploy -g deploy`。
  - `s2` `service=tuneloop`：`tmp` 建、`debug` **不建**（负例：本单不扩张到 tuneloop 目录契约）。
  - `s3` 目标目录缺失 → 退出码 1（负例：不静默创建不存在的 apps 目录）。
  - `s4` 目标是 symlink → 退出码 1（负例：不跟随 symlink 改到 release 目录）。
  - `s5` 连跑两次（幂等/root 重跑语义）→ 退出码 0、属主仍 deploy 参数、模式仍 755。
  - `s6` 目标路径含空格 → 退出码 0（`--` + 引号）。
- 输出 `#3288 TOKEN=<int>` 行供 runner 采集，任一断言失败时该 token 记 `-`（让合同行判红，而不是只靠退出码）。

### D-5 证据 runner（新增 `scripts/verify-3288.sh`）

按 #3046：`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3288`、末行 `verify_lib_finish 3288`；token 唯一源 = 本计划 `## Evidence Contract`，runner 不手写取值（R1/R4 由静态命令计算，R2/R3 从测试 `#3288 TOKEN=` 行采集）。每个 mode 只写自己的 artifact。

### D-6 文档与主机副本

- 新增 `docs/ops/cadenza-deploy-runtime-dirs.md`：5 节 = 契约（目录/属主/模式/作用域表）、为什么（#2105 / #3288+beaconiam#489）、`--runtime-dirs-only` 纠偏、**主机副本同步**（`/opt/flow/deploy.sh` 是 host-local 副本，repo 改动必须 `scp`+md5 校验，附本单实测证据）、验证（`stat` 期望输出）。
- `AGENTS.md`（核心文档）`### 发布策略` 增 1 条：deploy.sh 主机副本需同步 + 属主契约文档指针（见 `## Core Update`）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 脚本结构与语法：`ensure_runtime_dirs` 存在、在主流程调用且早于 `systemctl start`、`debug` 只在 beaconiam 分支、无递归 chown 到 TARGET_DIR、显式 `-o deploy` | `scripts/cadenza/deploy.sh` | `bash -n scripts/cadenza/deploy.sh` + 静态断言 | 干净 worktree / fix commit | linux（repo 内，无需 root） | 语法 exit 0；函数存在；调用行号 < `systemctl start` 行号；`debug` 的 `install` 行位于 `beaconiam|beaconiam-pre)` case 内；`chown -R` 命中 `TARGET_DIR` 计数 0；`-o deploy` 命中数 ≥1 | `bash scripts/verify-3288.sh r1` |
| R2 沙箱行为：beaconiam 三目录建成 755、属主来自 `-o deploy -g deploy`、symlink 与 release 快照零改动 | `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`、`scripts/cadenza/deploy.sh` | `bash scripts/cadenza/deploy.sh --runtime-dirs-only <tmp>/apps/beaconiam beaconiam` | 干净 apps 临时树 + `service` symlink → `release/beaconiam/service`；`install` shim 记录参数后替换为当前用户 | linux（沙箱，无 root） | 退出 0；`install` 恰 3 次且每次含 `-o deploy -g deploy`；三目录 755；`readlink` 不变；release 目录属主/模式与调用前一致 | `bash scripts/verify-3288.sh r2` |
| R3 负例与幂等：tuneloop 不建 debug、目标缺失/目标是 symlink 拒绝、缺参 usage、连跑幂等、含空格路径 | `scripts/tests/test_cadenza_deploy_runtime_dirs.sh` | 同 R2（不同 fixture/服务名/参数） | s2 tuneloop / s3 目标缺失 / s4 目标是 symlink / s5 二次运行 / s6 含空格路径 | linux（沙箱，无 root） | tuneloop 的 `debug` 目录数 0；缺失/symlink/缺参均退出 1；二次运行退出 0 且属主不变；含空格路径退出 0 | `bash scripts/verify-3288.sh r3` |
| R4 文档与主机副本契约：ops 文档 5 节（含 `--runtime-dirs-only`、`/opt/flow/deploy.sh` 同步、`deploy:deploy` 期望）+ AGENTS.md 指针 | `docs/ops/cadenza-deploy-runtime-dirs.md`、`AGENTS.md` | 静态 grep（当前 HEAD 文档） | 干净 worktree / fix commit | linux（静态） | 文档含 `--runtime-dirs-only`、`/opt/flow/deploy.sh`、`deploy:deploy` 与 5 个二级标题；`AGENTS.md` 含 `cadenza-deploy-runtime-dirs.md` 指针 | `bash scripts/verify-3288.sh r4` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 脚本结构 | `scripts/cadenza/deploy.sh` @ fix commit（185+ 行）+ `bash -n` | `bash -n scripts/cadenza/deploy.sh`；`grep`/`awk` 结构断言 | `docs/evidence/3288/R1-script-static.txt` |
| R2 沙箱行为 | `tmp/verify-3288-r2/…/apps/beaconiam`（755）+ `service` → `tmp/…/flow/rel/beaconiam/service`，release 目录预置 `root-ish 775`（沙箱内为当前用户，记录基线 `stat`）+ `PATH` 前置 `install` shim | `bash scripts/cadenza/deploy.sh --runtime-dirs-only <target> beaconiam` | `docs/evidence/3288/R2-sandbox-beaconiam.txt` |
| R3 负例/幂等 | s2 目标树同 R2 但 `service=tuneloop`；s3 不存在的 target；s4 target 为 symlink；s5 复用 s1 树连跑；s6 target 路径含空格 | 同上（不同参数） | `docs/evidence/3288/R3-negative-idempotent.txt` |
| R4 文档 | `docs/ops/cadenza-deploy-runtime-dirs.md` + `AGENTS.md` @ fix commit | 静态 `grep -c` / 标题计数 | `docs/evidence/3288/R4-docs-and-sync.txt` |

### Assertions

- headers：每个 artifact 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`（`verify_lib_provenance`），末行 `RESULT: PASS`；`dirty=true` → 该行判红（证据必须 post-fix 且工作区干净，或至少只留未跟踪的 evidence 文件）。
- title/section order：`docs/ops/cadenza-deploy-runtime-dirs.md` 二级标题顺序 = `## 1. 契约` → `## 2. 为什么` → `## 3. 修复已有主机` → `## 4. 主机副本同步` → `## 5. 验证`（顺序错 → R4 判红）。
- row/label counts：R2 的 `install` 调用**恰 3 次**（tmp / target / debug）；R3 中 tuneloop 的 `debug` 目录计数**恰 0**。
- ID set：R2/R3 的 `install` 参数序列里 `-o` 值只能是 `deploy`、`-g` 值只能是 `deploy`（shim 记录原文断言，替换后仍须断言原文）。
- derived values：R2 三目录 `stat -c %a` 均为 `755`；release 目录的 `%U:%G %a` 在调用前后**逐字相同**（基线由 fixture 写入 artifact）。
- provenance：artifact 的 `commit` 必须是本单 fix commit（`FIX_REF`），且是 HEAD 祖先。
- negative：R1 断言 `chown -R … "$TARGET_DIR"` 计数 0（若 dev 改用递归 chown 会穿透 release 目录 → 判红）；R3 断言缺失 target / symlink target / 缺参均 **exit 1**（不得静默创建或跟随）；R4 断言文档必须写主机副本同步（只写属主契约、不写副本同步 → 判红，因为 repo 改动在 cadenza 上根本不生效）。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 部署脚本（repo 权威） | `scripts/cadenza/deploy.sh`（187 行） | 属主保障仅 `tmp`（第 151-152 行），无 `debug`/本体保障 |
| cadenza 实际执行副本 | `cadenza:/opt/flow/deploy.sh`（176 行，md5 `6ad1676819a2248c96563120f385121f`） | `diff` 结果：仅缺 #2105 属主块与 #1929 StartLimit WARN 块 → 同步是 Ops 步骤 |
| 服务运行身份 | `systemctl cat beaconiam{,-pre}` → `User=deploy` / `Group=deploy` / `WorkingDirectory=/opt/tuneloop(-pre)/apps/beaconiam` | 与 Issue 描述一致 |
| `deploy` 账号 | `ssh cadenza 'id deploy; getent group deploy'` → `uid=108(deploy) uid gid=111(deploy)` | 账号/组存在，`-o deploy -g deploy` 可解析 |
| 目录现状 | `ssh cadenza 'stat -c "%U:%G %a %n" …'` | 预生产 `beaconiam` = `root:root 755`（`debug/` = `deploy:deploy 755`，人工补建）；生产 = `deploy:deploy 755` 且 `debug/` 存在 |
| symlink 语义 | `ssh cadenza 'ls -la /opt/tuneloop-pre/apps/beaconiam'` | `service`/`www` → `/opt/flow/<snapshot>/beaconiam/{service,www}`；`uploads` → `/opt/uploads`（生产） |
| release 快照基线 | `ssh cadenza 'stat -c "%U:%G %a" /opt/flow/beaconiam_20261206-225355_72b2452/beaconiam'` | `root:root 775`（**必须零改动** = R2 断言基线） |
| beaconiam 侧写路径 | beaconiam `internal/service/email_service.go:460-468` | `debug` 为相对 CWD 目录，`MkdirAll(0755)` 失败即静默跳过 → 部署目录属主是运行期前提 |

**工具与损坏输入**

- 工具能力：`install`（GNU coreutils 9.4，repo 机与 cadenza 同版本）、`bash 5.2`；无 `shellcheck`（**不**作为验收依赖）。
- `scripts/verify-3288.sh`：新 runner，首行 provenance、末行 `RESULT:`，token 唯一源 = 本计划合同；不跑全量套件（P20），无 `go test` 行。
- 沙箱隔离：所有 fixture 建在 `tmp/`（gitignored），结束时清理；`install` shim 只改写 `-o/-g` 的取值，**不**改写路径/模式，因此无法掩盖"漏传 `--`/漏引号"这类缺陷（s6 含空格路径专门覆盖）。
- 损坏输入拒绝：`--runtime-dirs-only` 缺参数 → exit 1（不猜目标）；目标不是普通目录（缺失/symlink）→ exit 1（**不**跟随 symlink，防止改到 release 目录）。
- 只读约束：本轮未在 cadenza 上创建/修改任何目录或文件（只 `stat`/`ls`/`cat`/`md5sum`），符合红线。

## Decision Lock

| ID | 决策 | 锁定者 | 锁定条件 | 未锁定/违反时 |
|----|------|--------|----------|----------------|
| D1 | `tmp` 属主保障**全服务保留**（#2105 行为不变），`debug` + 目录本体只加在 `beaconiam`/`beaconiam-pre` | architect | 本计划锁定（Issue 明确 beaconiam 范围） | 给 tuneloop 也建 `debug` → R3 判红（越界）；删掉 tuneloop 的 `tmp` → #2105 回归 |
| D2 | 新增 `--runtime-dirs-only <target-dir> <service>` 子命令（只做属主保障、不换版本/不重启） | architect | 本计划锁定（可测性 + 现场纠偏） | 用"复制一份实现到测试里"取证 → G0 判红；子命令顺带重启服务 → REJECT |
| D3 | 属主/组字面量 `deploy:deploy`，**不**引入 env 覆盖；全部 `install -d` 带 `--` 与引号 | architect | 本计划锁定（与 #2105 同口径，root 重跑不重置） | 引入 env 覆盖 → R1/R2 判红（现场可被误配成 root） |
| D4 | 禁止 `chown -R` 应用于 `$TARGET_DIR`（symlink 穿透会改 release 快照属主 `root:root 775`） | architect | 本计划锁定 | 出现 `chown -R … $TARGET_DIR` → R1 判红 |
| D5 | 主机副本 `/opt/flow/deploy.sh` 的同步**不是**代码交付，属部署侧 Ops 待办（Developer 无 root 生产权限） | ops | 本单 `## Ops Follow-up` | 在代码/证据里写成"已同步" → Step 5.5 越界；不同步就宣告验收 → 验收第 2/3 条无法成立 |
| D6 | tuneloop 应用目录本体属主**不在**本单范围（现状 `deploy:deploy`/`root:root` 混合，且其运行期写路径不使用 CWD） | architect | 本计划 Out of Scope | 顺手 `chown` 到 tuneloop 目录 → 越界，且无验收行覆盖 |
| D7 | 不改 beaconiam 侧代码（`EMAIL_DEBUG_DIR` 等） | architect | beaconiam#489 自身范围 | 在本单仓库改 sibling repo → 越界 |

## Out of Scope

- beaconiam 侧代码改动（`EMAIL_DEBUG_DIR` 可配置 / 默认 `os.TempDir()/beaconiam-debug`）→ 归 beaconiam#489。
- tuneloop / tuneloop-pre 应用目录**本体**属主统一（Decision Lock D6）。
- `uploads` 目录属主（既有 `chown -R deploy:deploy /opt/tuneloop-pre/uploads` 保持不变；生产 `uploads -> /opt/uploads` 不动）。
- `.env` / `jwt_private.pem` 等文件属主与权限（root:`root` 644 / deploy 600 现状不变）。
- `/opt/flow/deploy.sh` 的**实际同步**与 cadenza 现场纠偏（部署侧，见 `## Ops Follow-up`）。
- 把 deploy.sh 纳入构建/发布产物的自动化同步机制（若需要，另立 Issue）。

## Core Update

> `[Core Update Required]`：本单修改核心文档 `AGENTS.md`（其自身 `## 核心文档` 列表包含 `AGENTS.md`）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `AGENTS.md` | `### 发布策略` 只写"构建服务器执行 make release / cadenza 上 deploy.sh"，未说明 `/opt/flow/deploy.sh` 是**主机本地副本**、repo 改动不自动生效 | 在 `### 发布策略` 列表末尾增 1 条：`cadenza:/opt/flow/deploy.sh` 是 host-local 副本，repo 的 `scripts/cadenza/deploy.sh` 改动必须 `scp` 覆盖并校验 `md5sum` 后才会生效（实证：#3288 时主机副本 176 行，缺 #2105 属主块）；运行期目录属主契约与纠偏命令见 `docs/ops/cadenza-deploy-runtime-dirs.md` | 属主契约写在 repo 里若无人同步副本就是"纸面修复"（#2105 已静默失效 2 个月）；发布/排障的人必须知道这条同步义务 |

## Dependencies

无

### 关联说明（非依赖）

- 父单 **beaconiam#489**（另一仓库）：其代码侧修复（`EMAIL_DEBUG_DIR`）与本单的部署属主保障互补且**互不阻塞**——本单不依赖其合入，也不改其代码。
- `#2105`（本仓，已合入）：提供 `tmp` 属主保障与本次抽取的 `ensure_runtime_dirs` 同层位置；本单保持其行为不变。
- 现场前提：cadenza 的 `beaconiam-pre` 服务当前可运行（`debug/` 已由人工补建），因此本单**不阻塞**任何其他 Issue。

## Ops Follow-up（部署侧，非代码交付）

> 以下 3 项需要 cadenza 的 root 权限，Developer 无法执行；按 Step 5.5/2b 在 `/review` PASS 时以 `[Ops-Followup of #3288]`（label 仅 `waitForConfirm`，无 `status:*`）登记，不阻塞本单 `ready`。

| # | 动作（目标机 = cadenza） | 验收证据（回评） |
|---|---|---|
| O1 | 同步副本：`scp scripts/cadenza/deploy.sh cadenza:/opt/flow/deploy.sh`（或在 cadenza 上替换后 `chmod 755`），`md5sum /opt/flow/deploy.sh` 与 repo 一致 | 回评：两侧 `md5sum` 相同 + `wc -l` 相同 |
| O2 | 纠偏现有主机（不换版本）：`sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop-pre/apps/beaconiam beaconiam` 与 `sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop/apps/beaconiam beaconiam` | 回评：`stat -c "%U:%G %a %n" /opt/tuneloop-pre/apps/beaconiam /opt/tuneloop-pre/apps/beaconiam/debug /opt/tuneloop-pre/apps/beaconiam/tmp /opt/tuneloop/apps/beaconiam /opt/tuneloop/apps/beaconiam/debug /opt/tuneloop/apps/beaconiam/tmp` 全部 `deploy:deploy 755` |
| O3 | 下一次 beaconiam 部署后回归（root 重部署不重置属主）+ 生产零改动：`readlink /opt/tuneloop-pre/apps/beaconiam/service`、`stat -c "%U:%G %a" /opt/flow/beaconiam_<snapshot>/beaconiam` | 回评：属主仍 `deploy:deploy`；symlink 指向的 snapshot 与 release 目录属主 `root:root 775` 不变；服务 `systemctl is-active beaconiam-pre` = `active` |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3288/R1-script-static.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3288/R2-sandbox-beaconiam.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3288/R3-negative-idempotent.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3288/R4-docs-and-sync.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 4 个 artifact 的 `commit` 必须是同一 fix commit（`FIX_REF`），跨行不一致 → 判红。
- `dirty=false`：证据须在提交代码/文档之后统一重跑（`bash scripts/verify-3288.sh r1 … r4` 顺序执行）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3288.sh r1` | `docs/evidence/3288/R1-script-static.txt` | runner exit 0；`bash -n` 退出码；函数/调用位置/分支归属/递归 chown 计数/属主字面量 | `R1_SYNTAX_RC=0`、`R1_FN_PRESENT=1`、`R1_CALL_BEFORE_START=1`、`R1_DEBUG_UNDER_BEACONIAM=1`、`R1_RECURSIVE_TARGET_CHOWN=0`、`R1_OWNER_LITERAL_DEPLOY=1` | 出现 `chown -R … $TARGET_DIR`、或 `debug` 的 install 跑到 beaconiam case 之外、或主流程未调用 `ensure_runtime_dirs` → 判红 | dev |
| R2 | `bash scripts/verify-3288.sh r2` | `docs/evidence/3288/R2-sandbox-beaconiam.txt` | 沙箱执行真实 `--runtime-dirs-only` 入口：install 调用次数与参数原文、三目录模式、symlink 与 release 快照不变 | `R2_RC=0`、`R2_INSTALL_CALLS=3`、`R2_INSTALL_OWNER_DEPLOY=1`、`R2_TARGET_DIR_OWNER_OK=1`、`R2_TMP_DIR_MODE=755`、`R2_DEBUG_DIR_MODE=755`、`R2_SYMLINK_INTACT=1`、`R2_RELEASE_OWNER_UNCHANGED=1` | `install` 参数里出现 `-o root`/缺 `-o`、release 快照属主或模式变化、symlink 被替换 → 判红 | dev |
| R3 | `bash scripts/verify-3288.sh r3` | `docs/evidence/3288/R3-negative-idempotent.txt` | 负例与幂等：tuneloop 无 debug、目标缺失/symlink/缺参均 exit 1、二次运行与含空格路径 exit 0 | `R3_TUNELOOP_DEBUG_DIRS=0`、`R3_MISSING_TARGET_RC=1`、`R3_SYMLINK_TARGET_RC=1`、`R3_USAGE_RC=1`、`R3_RERUN_RC=0`、`R3_SPACE_PATH_RC=0` | tuneloop 分支建出 `debug`、或 symlink 目标被跟随修改、或缺失 target 被静默创建 → 判红 | dev |
| R4 | `bash scripts/verify-3288.sh r4` | `docs/evidence/3288/R4-docs-and-sync.txt` | ops 文档含纠偏命令/主机副本同步/属主契约且 5 节齐备；AGENTS.md 有指针 | `R4_DOC_SECTIONS=5`、`R4_DOC_REPAIR_CMD=1`、`R4_DOC_HOST_SYNC=1`、`R4_DOC_OWNER_CONTRACT=1`、`R4_AGENTS_POINTER=1` | 文档缺 `/opt/flow/deploy.sh` 同步说明、或 `AGENTS.md` 无指针、或节数 ≠5 → 判红 | dev |

### Workload

- Size: M
- Basis: 5 个实现/文档文件（`scripts/cadenza/deploy.sh` 改动 + 1 个新测试脚本 + 1 个新证据 runner + 1 个新 ops 文档 + `AGENTS.md` 一条）+ 4 条证据行（R1–R4）+ 零 DDL/零迁移/零 API + 1 个部署侧 Ops 待办（O1–O3，非代码阻塞）。沙箱取证不需 root、不需真机。
- Confidence: high（`install -d` 语义已在 repo 机与 cadenza 双向实测：对既有目录幂等、不穿透 symlink、release 目录属主不变）

### Files（变更文件清单）

实现：

- `scripts/cadenza/deploy.sh`（新增 `ensure_runtime_dirs` + `--runtime-dirs-only` + 主流程调用点替换）
- `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`（新增：s1–s6 沙箱 fixture）
- `scripts/verify-3288.sh`（新增：R1–R4 证据 runner）

文档：

- `docs/ops/cadenza-deploy-runtime-dirs.md`（新增：契约 / 原因 / 纠偏 / 主机副本同步 / 验证）
- `AGENTS.md`（`### 发布策略` 增主机副本同步条目 + 文档指针）

证据：

- `docs/evidence/3288/plan.md`
- `docs/evidence/3288/evidence.json`
- `docs/evidence/3288/pre-ready-3288.json`
- `docs/evidence/3288/R1-script-static.txt`
- `docs/evidence/3288/R2-sandbox-beaconiam.txt`
- `docs/evidence/3288/R3-negative-idempotent.txt`
- `docs/evidence/3288/R4-docs-and-sync.txt`

*Model: deepseek/deepseek-flash*


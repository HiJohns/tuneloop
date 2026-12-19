## Accepted Plan (Rev 1)

Issue: #3635 — [Bug][ops] 预生产 #3427 协议模板上传 500：uploads_private 无写权限，deploy 未创建运行期私有目录
Checks-Index: v1

Tags: bug, ops, shell, docs

> selector（唯一权威）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "bug,status:todo,size:S" --files "scripts/cadenza/deploy.sh,scripts/tests/test_cadenza_deploy_runtime_dirs.sh,scripts/verify-3635.sh,docs/ops/cadenza-deploy-runtime-dirs.md,AGENTS.md,docs/evidence/3635/plan.md,docs/evidence/3635/evidence.json,docs/evidence/3635/pre-ready-3635.json,docs/evidence/3635/R1-script-static.txt,docs/evidence/3635/R2-sandbox-tuneloop.txt,docs/evidence/3635/R3-negative-symlink.txt,docs/evidence/3635/R4-docs-contract.txt" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`。
> `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:S`：流程/规模标签不派生检查模块，登记于 Decision Lock D7。
> `WARN:CHECK_CAP dropped=external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：按「未选中即不打开」执行内联最小步骤并登记：
>   - `SKIP:CHECK_NOT_SELECTED frontend-diag` → 本单不是前端 JS runtime 报错，根因是部署脚本未创建运行期目录（`journalctl` 的 `mkdir uploads_private: permission denied`）；无需浏览器 Console。
>   - `SKIP:CHECK_NOT_SELECTED contract-check` → 本单不改 API/DB/模型/`.rpt` 结构契约，仅改部署脚本、部署文档与测试/证据 runner。
>   - `SKIP:CHECK_NOT_SELECTED core-doc-check` → 已读 `AGENTS.md` 核心文档清单：本单只更新 `AGENTS.md` 中既有 `cadenza-deploy-runtime-dirs.md` 指针句（列出目录增加 `uploads_private`），已在 `## Core Update` 登记。
> - light 边界：本轮只读 `gh` / `git` / `grep` / `sed` / `ssh stat` / `select-checks.sh` / `plan-lint.sh`；**未运行** `go build/test`、`npm`、`make`、全量 pre-ready，未创建 worktree。行为证据（R2/R3）由 `/work` 的沙箱 runner 生成，不需要 root、不需要真机部署。

## 现状核对（只读，baseline `origin/develop`）

| 事实 | 位置 | 说明 |
|---|---|---|
| 运行期目录只保障 `tmp`（全服务）与 beaconiam 的 `$TARGET_DIR`/`debug`，**无 `uploads_private`** | `scripts/cadenza/deploy.sh:46-65`（`ensure_runtime_dirs`） | `tuneloop` / `tuneloop-pre` 分支当前仅 `install -d ... "$target/tmp"`，`uploads_private` 不被创建 |
| 私有存储缺省目录为相对 WorkingDirectory 的 `./uploads_private` | `backend/services/agreement_storage.go:32-34`（`defaultAgreementSignedDir = "./uploads_private"`）、`:69-82`（`AgreementSignedDir()`） | 服务 `User=deploy`、`WorkingDirectory=/opt/tuneloop-pre/apps/tuneloop-pre`；父目录 `root:root 755` 时 `os.MkdirAll` 失败 → 上传 500（#3427/#3635） |
| 私有存储构造有静态根守卫 | `backend/services/agreement_storage.go:91-96`（`assertOutsideStaticRoot`） | 落在 `./uploads` 内 → fail-closed；因此部署只需保证 `$TARGET_DIR/uploads_private` 可写，不改后端缺省 |
| 部署文档契约表只有 3 类目录 | `docs/ops/cadenza-deploy-runtime-dirs.md:14-17` | 无 `uploads_private` 行；#2105/#3288 契约未覆盖 #3427/#3635 |
| `AGENTS.md` 指针句列出 `$TARGET_DIR / tmp / debug` | `AGENTS.md:966` | 契约目录清单需补 `uploads_private`（tuneloop/tuneloop-pre） |
| 既有行为测试 | `scripts/tests/test_cadenza_deploy_runtime_dirs.sh` | s1 beaconiam 三目录；s2 断言 `tuneloop` 仅 1 次 `install` 且无 `debug`；无 `uploads_private` 用例、无 `tuneloop-pre` 用例、无 `uploads_private` symlink 负例 |
| 既有证据 runner | `scripts/verify-3288.sh`（r1–r4） | 本单保持文档 5 节与 beaconiam s1 行为不变，避免破坏 #3288 既有契约 |
| 现场只读观察（2026-12-18，`ssh cadenza stat`） | `/opt/tuneloop-pre/apps/tuneloop-pre` = `root:root 755`；`/opt/tuneloop-pre/apps/tuneloop-pre/uploads_private` = `deploy:deploy 755`（人工补建）；`/opt/tuneloop/apps/tuneloop` = `deploy:deploy 755`，`/opt/tuneloop/apps/tuneloop/uploads_private` = 不存在；两侧 `.env` 未设置 `AGREEMENT_SIGNED_DIR` | 预生产当前靠人工目录可用，但 root 重新部署/新主机仍缺目录；生产缺目录；脚本级修复 + Ops 同步副本/纠偏仍必需 |
| `cadenza:/opt/flow/deploy.sh` 是主机本地副本 | `docs/ops/cadenza-deploy-runtime-dirs.md` §4、`AGENTS.md:966` | repo 的 `scripts/cadenza/deploy.sh` 改动不会自动生效，必须 `scp` 后校验 md5/wc（Ops O1） |

## 任务真实性结论

当前 `origin/develop` 的 `ensure_runtime_dirs` 确实未创建 `uploads_private`，`docs/ops/cadenza-deploy-runtime-dirs.md` 契约表也未覆盖；Issue 描述的预生产 500 根因成立，需要代码 + 文档 + 测试修复（Branch B）。

## 变更设计（实现前锁定）

### D-1 `scripts/cadenza/deploy.sh`：`ensure_runtime_dirs` 增加 `uploads_private`

在 `ensure_runtime_dirs` 中把 `uploads_private` symlink 守卫前置到任何 `install` 之前（负例零写入），并要求所有服务 tmp 与 tuneloop/tuneloop-pre 的 `uploads_private`：

```bash
    # #3635：uploads_private 若已是 symlink，fail-closed（不跟随、不做任何写入）
    case "$service" in
        tuneloop|tuneloop-pre)
            if [ -L "$target/uploads_private" ]; then
                echo "ERROR: runtime dir is a symlink: $target/uploads_private"
                return 1
            fi
            ;;
    esac
    # 所有服务（既有 #2105 行为）
    install -d -o deploy -g deploy -m 755 -- "$target/tmp"
    case "$service" in
        tuneloop|tuneloop-pre)
            # #3635：协议模板/实例私有存储缺省目录（#3427），服务以 deploy 运行
            install -d -o deploy -g deploy -m 755 -- "$target/uploads_private"
            ;;
        beaconiam|beaconiam-pre)
            # #3288：应用目录本体 + 邮件调试落盘目录（beaconiam#489）
            install -d -o deploy -g deploy -m 755 -- "$target"
            install -d -o deploy -g deploy -m 755 -- "$target/debug"
            ;;
    esac
```

要点：
1. 只对 `tuneloop` / `tuneloop-pre` 创建 `$target/uploads_private`；beaconiam 分支不创建（负例断言 `S1_UPLOADS_PRIVATE_DIRS=0`）。
2. 属主/组字面量 `deploy:deploy`、模式 `755`、`--` + 引号（路径含空格安全）；**无** `chown -R`，不穿透 `www/mobile/service/database` symlink。
3. `uploads_private` 本身是 symlink → 在任何 install 前 `return 1`（`S9_INSTALL_CALLS=0`，不产生 tmp/uploads_private/secret 任何写入）。
4. 主流程调用点 `ensure_runtime_dirs "$TARGET_DIR" "$SERVICE"` 保持不变（symlink 更新之后、`systemctl start` 之前），`--runtime-dirs-only <target> <service>` 子命令因此直接可用于既有主机纠偏。
5. 不改 `backend/services/agreement_storage.go` 的缺省路径/守卫；不改 `uploads` 公开链接与 nginx。

### D-2 行为回归测试 `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`

保留 s1–s7 既有断言与 token（兼容 `verify-3288.sh`），并同步/新增：

- **s1（beaconiam）**：补充负例 `S1_UPLOADS_PRIVATE_DIRS=0`（beaconiam 不得建 tuneloop 私有目录）；原 `S1_INSTALL_CALLS=3` 不变。
- **s2（tuneloop）**：因新增 `uploads_private`，更新断言 `S2_INSTALL_CALLS=2`（原 1，属被翻转断言），新增 `S2_OWNER_ALL=1`、`S2_UPLOADS_PRIVATE_MODE=755`；保留 `S2_DEBUG_DIRS=0`、`S2_TMP_MODE=755`。
- **s8（tuneloop-pre）**：用 `apps/tuneloop-pre` 树执行 `--runtime-dirs-only <root>/apps/tuneloop-pre tuneloop-pre`，断言 `S8_RC=0`、`S8_INSTALL_CALLS=2`、`S8_OWNER_ALL=1`、`S8_UPLOADS_PRIVATE_MODE=755`、`S8_DEBUG_DIRS=0`。
- **s9（负例：`uploads_private` 是 symlink）**：在 `apps/tuneloop` 下预置 `uploads_private -> <root>/flow/secret`（secret 预置 `750` 且 `tmp` 不存在），执行 `--runtime-dirs-only ... tuneloop`，断言 `S9_RC=1`、`S9_INSTALL_CALLS=0`、`S9_SYMLINK_INTACT=1`、`S9_TARGET_UNCHANGED=1`、`S9_LINK_TARGET_UNCHANGED=1`（不跟随、不创建 tmp、不改 secret 属主/模式）。
- 每个断言输出 `#3288 TOKEN=<int>`（沿用既有前缀，runner 复用采集）；测试末行仍为 `RESULT: PASS|FAIL`。

### D-3 证据 runner `scripts/verify-3635.sh`

- 按 #3046：`source scripts/verify-lib.sh`，首行 `verify_lib_provenance 3635`，末行 `verify_lib_finish 3635`；token 唯一源 = 本计划 `## Evidence Contract`；支持 `r1` / `r2` / `r3` / `r4`；产物只写 `docs/evidence/3635/R*.txt`；无重命令、不需要 host 锁。
- **r1** 静态/语法：`bash -n scripts/cadenza/deploy.sh`；`ensure_runtime_dirs` 存在；主流程调用行号 < `systemctl start` 行号；`uploads_private` 的 `install` 位于 `tuneloop|tuneloop-pre)` 分支；函数含 `uploads_private` symlink 守卫；`chown -R` 命中 `TARGET_DIR` 计数 0；`install -d -o deploy -g deploy` 命中 ≥1。
- **r2** 沙箱行为：跑 `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`，采集 s2/s8/s1 的 token：`R2_TL_RC`、`R2_TL_INSTALL_CALLS`、`R2_TL_UPLOADS_PRIVATE_MODE`、`R2_TL_DEBUG_DIRS`、`R2_TL_OWNER_ALL`、`R2_TL_PRE_RC`、`R2_TL_PRE_UPLOADS_PRIVATE_MODE`、`R2_TL_PRE_DEBUG_DIRS`、`R2_BEACONIAM_UPLOADS_PRIVATE_DIRS`。
- **r3** 负例：同一次测试日志采集 s9/s3/s4：`R3_BAD_SYMLINK_RC`、`R3_BAD_SYMLINK_CALLS`、`R3_BAD_SYMLINK_LINK_INTACT`、`R3_BAD_SYMLINK_TARGET_UNCHANGED`、`R3_MISSING_TARGET_RC`、`R3_TARGET_IS_SYMLINK_RC`。
- **r4** 文档与契约：文档二级标题恰 5 节；含 `uploads_private`、`tuneloop-pre` 纠偏示例、`/opt/flow/deploy.sh` 主机副本同步、`deploy:deploy`、`AGREEMENT_SIGNED_DIR` 不在公开 `/uploads` 静态根内的说明；`AGENTS.md` 指针包含 `uploads_private` 与 `cadenza-deploy-runtime-dirs.md`。

### D-4 文档同步

- `docs/ops/cadenza-deploy-runtime-dirs.md`（保持 5 节结构与既有标题顺序，不破坏 #3288 R4）：
  - §1 契约表新增行：`$TARGET_DIR/uploads_private` | `deploy:deploy` | `755` | 仅 `tuneloop` / `tuneloop-pre` | `ensure_runtime_dirs`（#3635）。
  - §1 实现要点补：仅 tuneloop/tuneloop-pre；`uploads_private` 为 symlink → fail-closed；不递归/不穿透；`AGREEMENT_SIGNED_DIR` 若显式设置必须位于公开 `/uploads` 静态根之外（缺省 `./uploads_private`）。
  - §2 为什么表新增 #3635 事故行（`agreements_template/`/`agreements_instance/` 私有目录缺失 → 模板上传 500）。
  - §3 修复已有主机：增加 tuneloop-pre（预生产）与 tuneloop（生产）的 `--runtime-dirs-only` 纠偏命令及 `stat` 核对（含 `uploads_private`）。
  - §4 主机副本同步：保持并要求同步 `/opt/flow/deploy.sh`（md5/wc 校验）。
  - §5 验证：增加 `bash scripts/tests/test_cadenza_deploy_runtime_dirs.sh` 与 `bash scripts/verify-3635.sh r1..r4` 条目。
- `AGENTS.md` `### 发布策略` 的 `cadenza-deploy-runtime-dirs.md` 指针句补 `uploads_private`（tuneloop/tuneloop-pre），见 `## Core Update`。

### D-5 部署侧 Ops 待办（非代码交付，见 `## Ops Follow-up`）

主机副本同步、既有主机目录纠偏、预生产真机/真实上传复测与 `/uploads/<key>` 404 验证需 cadenza root/人工权限，不写成矩阵 PASS，按 Step 5.5/2b 在 `/review` PASS 时经 `ops-followup.sh` 挂验收清单。

## 被翻转的既有断言

- `scripts/tests/test_cadenza_deploy_runtime_dirs.sh` s2：`S2_INSTALL_CALLS` 旧期望 `1` → 新期望 `2`（tuneloop 现在同时创建 `tmp` 与 `uploads_private`；原因 #3635）。其余 s1/s3–s7 与 `scripts/verify-3288.sh` 既有断言保持不变（beaconiam 仍 3 次 install；文档仍 5 节且标题不变）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 预生产上传模板 500：`mkdir uploads_private: permission denied` | PC `/system/agreement-templates` 上传 docx，服务以 deploy 运行、CWD 父目录 root:root 755 | `ensure_runtime_dirs` 只建 `tmp`，未建 `uploads_private` | s2 仅断言 `tmp` 与无 `debug`，无 `uploads_private` 断言 | `agreements_signed/`、`agreements_template/`、`agreements_instance/` 共用同一私有目录根 | 部署层 `scripts/cadenza/deploy.sh` 增加 `uploads_private` 属主保障 | R2 s2 `S2_UPLOADS_PRIVATE_MODE=755`；修前无该目录（负例语义） | 部署契约文档 + 行为测试 + 证据 runner |
| root 重部署或新主机仍缺 `uploads_private` | 每次 `deploy.sh` 以 root 解包切 symlink 后启动服务 | 目录不由包提供，也不由服务用户创建成功 | 既有测试只跑 `--runtime-dirs-only beaconiam`，无 tuneloop/tuneloop-pre | `tmp`（#2105）同样由部署脚本保障 | 同一 `ensure_runtime_dirs` 主流程调用点（启动前） | R2 `R2_TL_RC=0`、`R2_TL_PRE_RC=0`，install 调用 2 次 | 主流程与 `--runtime-dirs-only` 共用同一函数 |
| 目录属主落成 root:root 导致 deploy 仍不可写 | 以 root 执行 `install -d` 未显式 `-o/-g deploy` | 隐式属主随部署者 | 既有 shim 仅断言字面量 deploy；新目录若漏参数不会被测出 | `tmp`/`debug` 历史事故 | `install -d -o deploy -g deploy -m 755` 字面量 | R2 `R2_TL_OWNER_ALL=1`、`R2_TL_PRE` 对应 owner all | 字面量 owner + shim 记录原文断言 |
| `uploads_private` 被替换为 symlink 时部署穿透写入 release 快照 | 主机误留 symlink 指向 `/opt/flow/<snapshot>` 或他处 | 无 symlink 守卫时 `install -d` 可能跟随 | 既有 s4 仅覆盖 `$TARGET_DIR` 是 symlink，不覆盖子目录 | `tmp`/`debug` 也有同类风险（本单只补 `uploads_private` 守卫） | 函数开头 `[ -L "$target/uploads_private" ]` → return 1 | R3 `R3_BAD_SYMLINK_RC=1`、`R3_BAD_SYMLINK_CALLS=0`、`R3_BAD_SYMLINK_TARGET_UNCHANGED=1` | 负例测试 + fail-closed 错误信息 |
| beaconiam 被误建 `uploads_private`（越界） | 在 `case` 外无条件建目录或复制到所有服务 | 分服务契约未区分 | 既有 s1 只断言三目录，未断言不存在私有目录 | beaconiam 只需 `tmp`/本体/`debug` | `uploads_private` 只在 `tuneloop|tuneloop-pre` 分支 | R2 `R2_BEACONIAM_UPLOADS_PRIVATE_DIRS=0` | 测试负例 + 文档契约表 |
| 部署文档契约表仍缺 `uploads_private`，Ops 无法纠偏 | 运维按旧文档只修 `tmp`/`debug` | 文档未同步 #3427/#3635 | 无文档静态断言覆盖 | `--runtime-dirs-only` 纠偏示例覆盖旧服务 | `docs/ops/cadenza-deploy-runtime-dirs.md` + `AGENTS.md` 指针 | R4 `R4_DOC_UPLOADS_PRIVATE=1`、`R4_DOC_REPAIR_TUNELOOP=1`、`R4_AGENTS_POINTER=1` | R4 静态 token + 保留 5 节 |
| 仓库修了但 cadenza 跑旧 `/opt/flow/deploy.sh`，修复静默失效 | 只提交 repo 未同步主机副本 | 主机副本是 host-local，download/release 共用 | 无自动化同步校验 | #2105/#3288 同类 | Ops 同步 + md5/wc 校验（Ops O1） | 不写成矩阵 PASS；R4 断言文档含 `/opt/flow/deploy.sh` 同步说明 | Ops Follow-up 显式登记 + 回评要求 |
| 显式设置 `AGREEMENT_SIGNED_DIR` 指向公开 `/uploads` 内导致私有协议可被直链 | 运维为绕过权限误配 env | 部署文档未提醒静态根边界 | 后端已有 `assertOutsideStaticRoot`，但部署侧无文档契约 | `uploads` 公开静态根 | 部署文档增加边界说明；不改后端守卫 | R4 `R4_DOC_AGREEMENT_DIR_GUARD=1`；后端既有测试保护 fail-closed | 文档 + 代码守卫双层 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 部署脚本结构与语法：`ensure_runtime_dirs` 存在、调用早于 `systemctl start`、`uploads_private` 位于 tuneloop/tuneloop-pre 分支且有 symlink 守卫、无递归 chown、显式 `-o deploy` | `scripts/cadenza/deploy.sh` | `bash -n scripts/cadenza/deploy.sh` + 静态断言 | 干净 worktree / fix commit | linux（repo 内，无需 root） | 语法 exit 0；函数存在；调用早于 systemctl start；uploads_private install 位于 tuneloop 分支；symlink 守卫存在；递归 chown 计数 0；`-o deploy` 命中 ≥1 | `bash scripts/verify-3635.sh r1` |
| R2 沙箱行为：tuneloop 与 tuneloop-pre 创建 `tmp` 与 `uploads_private`（755、deploy 字面量）、不建 debug；beaconiam 不建 uploads_private | `scripts/cadenza/deploy.sh`、`scripts/tests/test_cadenza_deploy_runtime_dirs.sh` | `bash scripts/cadenza/deploy.sh --runtime-dirs-only <tmp>/apps/<service> <service>` | 干净 apps 临时树 + service symlink + install shim 记录参数后替换为当前用户；s2/s8/s1 | linux（沙箱，无 root） | s2 rc0、install 2 次且 owner 全 deploy、uploads_private 755、debug 0；s8 tuneloop-pre 同类；s1 beaconiam uploads_private 目录数 0 | `bash scripts/verify-3635.sh r2` |
| R3 负例：`uploads_private` 为 symlink → exit 1 且 0 次 install、不跟随、target/release 不变；缺失 target 与 target 本身是 symlink 仍 exit 1 | `scripts/cadenza/deploy.sh`、`scripts/tests/test_cadenza_deploy_runtime_dirs.sh` | 同 R2（s9/s3/s4 不同 fixture/参数） | s9 uploads_private symlink；s3 目标缺失；s4 target 是 symlink | linux（沙箱，无 root） | s9 rc1、install 0 次、symlink 保持、secret/target 属主模式不变；s3/s4 rc1 | `bash scripts/verify-3635.sh r3` |
| R4 文档契约与 AGENTS 指针：ops 文档保持 5 节并含 uploads_private/纠偏示例/主机副本同步/属主契约/AGREEMENT_SIGNED_DIR 边界；AGENTS 指针更新 | `docs/ops/cadenza-deploy-runtime-dirs.md`、`AGENTS.md` | 静态 grep（当前 HEAD 文档） | 干净 worktree / fix commit | linux（静态） | 二级标题恰 5；含 uploads_private、tuneloop-pre 纠偏、`/opt/flow/deploy.sh`、`deploy:deploy`、`AGREEMENT_SIGNED_DIR`；AGENTS 含 uploads_private 与文档指针 | `bash scripts/verify-3635.sh r4` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 脚本结构 | `scripts/cadenza/deploy.sh` @ fix commit + `bash -n` | `bash -n scripts/cadenza/deploy.sh`；`grep`/`awk` 结构断言 | `docs/evidence/3635/R1-script-static.txt` |
| R2 沙箱行为 | `tmp/verify-3635/.../apps/tuneloop`、`apps/tuneloop-pre`、`apps/beaconiam`（755）+ `service` symlink + `PATH` 前置 install shim（记录 `-o deploy -g deploy` 后替换为当前用户） | `bash scripts/cadenza/deploy.sh --runtime-dirs-only <target> <service>`（s2/s8/s1） | `docs/evidence/3635/R2-sandbox-tuneloop.txt` |
| R3 负例 | s9 `apps/tuneloop/uploads_private -> flow/secret`（secret 预置 750）；s3 不存在 target；s4 target 为 symlink | 同 R2（负例参数） | `docs/evidence/3635/R3-negative-symlink.txt` |
| R4 文档 | `docs/ops/cadenza-deploy-runtime-dirs.md` + `AGENTS.md` @ fix commit | 静态 `grep -c` / 标题计数 | `docs/evidence/3635/R4-docs-contract.txt` |

### Assertions

- headers：每个 artifact 首行 `# build=1.0.<fix> # commit=<fix> # dirty=false`（`verify_lib_provenance`），末行 `RESULT: PASS`；`dirty=true` → 该行判红。
- title/section order：`docs/ops/cadenza-deploy-runtime-dirs.md` 二级标题保持 `## 1. 契约` → `## 2. 为什么` → `## 3. 修复已有主机` → `## 4. 主机副本同步` → `## 5. 验证`，总数恰 5。
- row/label counts：R2 中 tuneloop/tuneloop-pre 的 `install` 调用**恰 2 次**（tmp + uploads_private）；beaconiam 的 `uploads_private` 目录数**恰 0**；tuneloop/tuneloop-pre 的 `debug` 目录数**恰 0**。
- ID set：R2 的 install 参数原文必须含 `-o deploy -g deploy`；R3 中 symlink 负例的 `install` 调用数**恰 0**。
- derived values：R2 中 `uploads_private` 模式 `755`、`tmp` 模式 `755`；R3 中 `secret` 与 target 的属主/模式在调用前后逐字相同。
- provenance：artifact 的 commit 必须是本单 fix commit（`FIX_REF`），且是 HEAD 祖先。
- negative：R1 断言 `chown -R` 命中 `TARGET_DIR` 计数 0；R3 断言 `uploads_private` symlink / target 缺失 / target 自身 symlink 均 exit 1 且不静默创建或跟随。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 部署脚本（repo 权威） | `scripts/cadenza/deploy.sh` | `ensure_runtime_dirs` 目前仅建 `tmp` 与 beaconiam 的 `$TARGET_DIR`/`debug`，无 `uploads_private` |
| 私有存储缺省/守卫 | `backend/services/agreement_storage.go:17-34`、`:69-96` | 缺省 `./uploads_private`；`assertOutsideStaticRoot` 拒绝静态根内 |
| 部署文档契约 | `docs/ops/cadenza-deploy-runtime-dirs.md` | 3 类目录，无 `uploads_private` |
| 既有测试 | `scripts/tests/test_cadenza_deploy_runtime_dirs.sh` | s1–s7；s2 旧断言 install=1；无 tuneloop-pre / uploads_private |
| 既有 runner | `scripts/verify-3288.sh` | 读 `#3288 TOKEN=`；R4 要求文档 5 节与既有关键词；本单保持兼容 |
| 主机现场（只读 `ssh cadenza stat`） | `/opt/tuneloop-pre/apps/tuneloop-pre`、`/opt/tuneloop/apps/tuneloop`、两处 `uploads_private`、`.env` 的 `AGREEMENT_SIGNED_DIR` | 预生产 target root:root 755 且 uploads_private 已人工补建 deploy:deploy 755；生产 uploads_private 缺失；两侧 env 未设 AGREEMENT_SIGNED_DIR |
| 主机副本 | `cadenza:/opt/flow/deploy.sh`（文档 §4） | 需 Ops 同步；不在本单代码写入范围 |

**工具与损坏输入**

- 工具能力：`bash 5.x`、GNU `install`（repo 机与 cadenza 同版本）；无 shellcheck 依赖。沙箱 fixture 建在 `tmp/`（gitignored），结束时清理。
- `scripts/verify-3635.sh` 新 runner：首行 provenance、末行 `RESULT:`；token 唯一源 = 本计划合同；不跑全量套件（无 `go test` 行、无 `npm`、无 `make`）。
- 损坏输入拒绝：`--runtime-dirs-only` 缺参 → exit 1；目标缺失或为 symlink → exit 1；`uploads_private` 为 symlink → exit 1（不跟随、不创建 tmp、不改目标）。
- 只读约束：本轮未修改 cadenza 任何文件/目录（仅 `stat`/`grep`）；现场纠偏与同步留给 Ops Follow-up。

## Decision Lock

| ID | 决策 | 锁定者 | 锁定条件 | 未锁定/违反时 |
|----|------|--------|----------|----------------|
| D1 | `uploads_private` 仅对 `tuneloop` / `tuneloop-pre` 创建；beaconiam 分支不创建 | architect | 本计划锁定（Issue 明确 tuneloop/tuneloop-pre） | beaconiam 建出 uploads_private → R2 判红；漏建 tuneloop-pre → R2 判红 |
| D2 | 目录 `deploy:deploy 755` 字面量 `install -d ... --`；非递归、无 `chown -R`；`uploads_private` 为 symlink 时 fail-closed return 1 | architect | 本计划锁定（与 #2105/#3288 同口径） | 出现 `chown -R` 到 target 或跟随 symlink → R1/R3 判红 |
| D3 | 不改 `backend/services/agreement_storage.go` 缺省路径/守卫，不改 `uploads` 公开链接/nginx | architect | 本计划锁定（Issue 只要求部署侧可写目录） | 改后端缺省或放宽静态根守卫 → 越界，REJECT |
| D4 | 主机副本同步、cadenza 既有目录纠偏、预生产真实上传复测（200/草稿/下载/启停/实例 PDF/`/uploads/<key>` 404）属部署侧 Ops，不作为矩阵 PASS | ops | 本单 `## Ops Follow-up`；Developer 无 root/生产权限 | 写成已完成 → Step 5.5 越界 |
| D5 | `docs/ops/cadenza-deploy-runtime-dirs.md` 保持 5 节与既有标题顺序；`AGENTS.md` 仅更新指针句（Core Update） | architect | 本计划锁定（保持 #3288 R4 兼容） | 新增/重排二级标题致节数≠5 → R4 与 #3288 R4 判红 |
| D6 | 预生产现有 `uploads_private` 人工目录不替代脚本修复；root 重部署/新主机必须由脚本创建 | architect | 本计划锁定 | 只依赖人工目录 → R2 判红 |
| D7 | selector 的 `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:S` 为流程/规模标签，不派生检查模块；`frontend-diag` 与 `contract-check` 选中但无适用行 | architect | 本计划锁定 | 静默忽略 WARN → 审计判缺陷 |
| D8 | 若显式设置 `AGREEMENT_SIGNED_DIR` 必须位于公开 `/uploads` 静态根外；当前现场未设置，本单不写 `.env` | ops | 文档 §1 契约说明 + 后端守卫 | 在公开静态根内配置私有目录 → REJECT/事故 |

## Out of Scope

- 后端 `backend/services/agreement_storage.go` / 协议模板 API / DB / 前端任何改动（#3427 已完成）。
- 为 `beaconiam` / `beaconiam-pre` 创建 `uploads_private`。
- 公开上传目录 `/opt/tuneloop-pre/uploads`、`/opt/uploads` 与 nginx 配置变更。
- 自动化同步 `/opt/flow/deploy.sh`（如需要另立 Issue）。
- cadenza 现场目录修改、主机副本 scp、预生产/生产真实 UI 复测（部署侧，见 `## Ops Follow-up`）。
- 生产发布/提升流程本身。

## Core Update

> `[Core Update Required]`：本单修改核心文档 `AGENTS.md`（其自身 `## 核心文档` 列表包含 `AGENTS.md`）。

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `AGENTS.md` | `### 发布策略` 第 966 行的 `cadenza-deploy-runtime-dirs.md` 指针句列出 `$TARGET_DIR / tmp / debug` | 该句目录清单补上 `uploads_private`（仅 tuneloop/tuneloop-pre），并保持 `docs/ops/cadenza-deploy-runtime-dirs.md` 指针与 `/opt/flow/deploy.sh` 同步说明 | 运行期目录契约新增 `uploads_private`（#3635/#3427），核心文档指针不得遗漏，否则排查按旧契约只修 tmp/debug |

## Dependencies

无

### 关联说明（非依赖）

- #3427（私有存储代码与鉴权已完成，本单补部署侧目录保障）。
- #3288（同函数/同文档既有契约，本单保持兼容）。

## Ops Follow-up（部署侧，非代码交付）

> 以下项需要 cadenza root/人工权限，Developer 无法执行；按 Step 5.5/2b 在 `/review` PASS 时经 `ops-followup.sh` 挂验收清单，不阻塞本单 `ready`，也不得写成矩阵 PASS。

| # | 动作（目标机 = cadenza） | 验收证据（回评） |
|---|---|---|
| O1 | 同步主机副本：`scp scripts/cadenza/deploy.sh cadenza:/opt/flow/deploy.sh` 并 `chmod 755`，核对两侧 `md5sum` 与 `wc -l` | 回评：两侧 md5 与行数一致 |
| O2 | 既有主机纠偏：`sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop-pre/apps/tuneloop-pre tuneloop-pre` 与 `sudo /opt/flow/deploy.sh --runtime-dirs-only /opt/tuneloop/apps/tuneloop tuneloop` | 回评：`stat -c "%U:%G %a %n"` 显示两处 `uploads_private` 与 `tmp` 均为 `deploy:deploy 755`；生产/预生产 target 及 release 快照属主未被递归修改 |
| O3 | 确认 `.env` 未把 `AGREEMENT_SIGNED_DIR` 指向公开 `/uploads` 内（当前未设置；如设置必须在静态根外） | 回评：两侧 `grep AGREEMENT_SIGNED_DIR` 输出为空或指向静态根外路径 |
| O4 | 预生产复测 #3427 流程：PC `/system/agreement-templates` 上传合法 docx → 200/草稿创建成功；下载/启用/停用与订单实例 PDF 走鉴权端点可用；`/uploads/<private-key>` 仍 404；`journalctl -u tuneloop-pre | grep AgreementTemplate` 无 permission denied | 回评：上传返回与 UI toast、端点响应码、`/uploads` 404、日志片段；同时确认生产纠偏后目录一致 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3635/R1-script-static.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3635/R2-sandbox-tuneloop.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3635/R3-negative-symlink.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3635/R4-docs-contract.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 4 个 artifact 的 `commit` 必须是同一 fix commit（`FIX_REF`），跨行不一致 → 判红。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3635.sh r1` | `docs/evidence/3635/R1-script-static.txt` | runner exit 0；`R1_SYNTAX_RC=0 R1_FN_PRESENT=1 R1_CALL_BEFORE_START=1 R1_UPLOADS_PRIVATE_UNDER_TUNELOOP=1 R1_UPLOADS_PRIVATE_SYMLINK_GUARD=1 R1_RECURSIVE_TARGET_CHOWN=0 R1_OWNER_LITERAL_DEPLOY=1` | 语法 exit 0；函数存在；调用早于 systemctl start；uploads_private 在 tuneloop 分支且有 symlink 守卫；递归 chown 0；deploy 字面量存在 | 出现 `chown -R` 到 TARGET_DIR、uploads_private 落在 beaconiam 分支或无 symlink 守卫 → 判红 | dev |
| R2 | `bash scripts/verify-3635.sh r2` | `docs/evidence/3635/R2-sandbox-tuneloop.txt` | 沙箱真实 `--runtime-dirs-only`：`R2_TL_RC=0 R2_TL_INSTALL_CALLS=2 R2_TL_UPLOADS_PRIVATE_MODE=755 R2_TL_DEBUG_DIRS=0 R2_TL_OWNER_ALL=1 R2_TL_PRE_RC=0 R2_TL_PRE_UPLOADS_PRIVATE_MODE=755 R2_TL_PRE_DEBUG_DIRS=0 R2_BEACONIAM_UPLOADS_PRIVATE_DIRS=0` | tuneloop/tuneloop-pre 各 2 次 install 且 owner 全 deploy、uploads_private 755、无 debug；beaconiam 无 uploads_private | install 参数缺 `-o deploy`/`-g deploy`、beaconiam 建出 uploads_private、tuneloop-pre 未建 → 判红 | dev |
| R3 | `bash scripts/verify-3635.sh r3` | `docs/evidence/3635/R3-negative-symlink.txt` | 负例：`R3_BAD_SYMLINK_RC=1 R3_BAD_SYMLINK_CALLS=0 R3_BAD_SYMLINK_LINK_INTACT=1 R3_BAD_SYMLINK_TARGET_UNCHANGED=1 R3_MISSING_TARGET_RC=1 R3_TARGET_IS_SYMLINK_RC=1` | uploads_private 是 symlink → exit1 且 0 次 install、link 保持、link 目标属主模式不变；缺失/target 是 symlink → exit1 | 跟随 symlink 写入、静默创建目录或返回 0 → 判红 | dev |
| R4 | `bash scripts/verify-3635.sh r4` | `docs/evidence/3635/R4-docs-contract.txt` | 静态文档断言：`R4_DOC_SECTIONS=5 R4_DOC_UPLOADS_PRIVATE=1 R4_DOC_REPAIR_TUNELOOP=1 R4_DOC_HOST_SYNC=1 R4_DOC_OWNER_CONTRACT=1 R4_DOC_AGREEMENT_DIR_GUARD=1 R4_AGENTS_POINTER=1` | 文档 5 节；含 uploads_private、tuneloop-pre 纠偏、host 副本同步、deploy:deploy、AGREEMENT_SIGNED_DIR 边界；AGENTS 指针含 uploads_private | 缺主机副本同步、节数≠5、AGENTS 无 uploads_private 指针或文档缺 AGREEMENT_SIGNED_DIR 边界 → 判红 | dev |

### Workload

- Size: M
- Basis: 5 个实现/文档文件（`scripts/cadenza/deploy.sh`、`scripts/tests/test_cadenza_deploy_runtime_dirs.sh`、新 `scripts/verify-3635.sh`、`docs/ops/cadenza-deploy-runtime-dirs.md`、`AGENTS.md`）+ 4 条证据行（R1–R4）+ 零 DDL/零迁移/零 API + 4 条部署侧 Ops Follow-up（O1–O4，非代码阻塞）；沙箱取证不需 root、不需真机。
- Confidence: high（`install -d` 语义与 #3288 同款已在 repo 机与 cadenza 实测；本单只是增加目录与 symlink fail-closed 守卫）

### Files（变更文件清单）

实现：

- `scripts/cadenza/deploy.sh`
- `scripts/tests/test_cadenza_deploy_runtime_dirs.sh`
- `scripts/verify-3635.sh`
- `docs/ops/cadenza-deploy-runtime-dirs.md`
- `AGENTS.md`

证据：

- `docs/evidence/3635/plan.md`
- `docs/evidence/3635/evidence.json`
- `docs/evidence/3635/pre-ready-3635.json`
- `docs/evidence/3635/R1-script-static.txt`
- `docs/evidence/3635/R2-sandbox-tuneloop.txt`
- `docs/evidence/3635/R3-negative-symlink.txt`
- `docs/evidence/3635/R4-docs-contract.txt`

### 证据来源

本单证据由仓库内确定性命令生成（见 `## Evidence Contract`），无 session/`.rpt`/`.dat` 依赖。

## Replay Availability

R1–R4 均由仓库内脚本 + `tmp/` 沙箱 fixture 确定性生成，任意节点（无需 cadenza、无需 root）可重放：`bash scripts/verify-3635.sh r1` 至 `r4`。

*Model: deepseek/deepseek-v4.1-flash*


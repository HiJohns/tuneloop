## Work Summary — #3091（Rev 1）P2-B3 顾客可见英文 message：public 家族

- **fix commit**: `70300bb36bb03ce16af81084d71e60e48e8082fe`（`fix(issue-3091): 顾客可见英文 message 中文化（public 家族）`）
- **branch / worktree**: `issue-3091`（base = `origin/develop` @ `9bc62c133`，worktree 由 `scripts/worktree-create.sh --project tuneloop --issue 3091` 创建）
- **plan_sha256**: `c9fab1ef8568f4fb7cffe7b92c605bbcaa1d52fd7f73fa10d35c9648862e9675`；`scripts/plan-source.sh --issue 3091 --fresh` → `PLAN_SOURCE: FRESH`（执行前快照与最新 Accepted Plan 评论一致）
- **Accepted Plan**: `## Accepted Plan (Rev 1)`（HiJohns），与 `docs/evidence/3091/plan.md` 一致

### 修改内容

| 变更点 | 文件 | 改动 |
|---|---|---|
| 3.1 public 家族文案 | `backend/handlers/public.go` | 4 个唯一串 / 8 处中文化：`instrument id is required`→`缺少乐器编号`（pricing-v2 行 578、media 行 628、display-media 行 690）、`instrument not found`→`乐器不存在`（行 588 / 634 / 696）、`failed to query pricing config`→`价格配置读取失败，请稍后重试`（行 607）、`sn is required`→`请填写乐器序列号`（行 808，与两端 L1 译文逐字一致）。`code` / HTTP / 分支顺序零改动 |
| 3.2 上传块文案 | `backend/handlers/api.go`（`HandleUpload`） | 7 个唯一串 / 8 处中文化（无文件 / 格式不支持 / 文件过大 / 打开失败 / 读图失败 / 解析失败 / 编码失败）；两条 "Failed to save file: " + err.Error() → 固定中文 `文件保存失败，请稍后重试` + `log.Printf("[HandleUpload] save webp failed\|save upload failed: %v", err)`（D4：禁止中文前缀拼接 err.Error()，#2942） |
| 3.3 运行时契约测试 | `backend/handlers/public_messages_3091_test.go`（新增） | `TestPublicMessages3091` 8 个子用例：4 条 public 分支（lookup/ pricing-v2 / media / display-media）+ 3 条上传分支（无文件 / 错误类型 / 超大）+ 1 条负例（4 个 public 响应不得含旧 ASCII 串且必须含 CJK）；断言 HTTP 状态 + 业务 `code` + 完整中文 `message` 三元组 |
| 3.4 证据执行器 | `scripts/verify-3091.sh`（新增） | `r1`–`r5`；`source scripts/verify-lib.sh` + `verify_lib_finish` 对账；`source scripts/go-test-guard.sh` 并显式 `gtg_verify_log`（零用例守卫）；重命令经 `heavy-run.sh --scope host`；`r2` 额外用 `go test -overlay` 把修前的 backend/handlers/public.go、backend/handlers/api.go 换回工作树做红样本 |
| 3 基线同步 | `docs/ops/ascii-message-baseline.txt` | `scan-ascii-messages.sh --update-baseline` 重写：本批 11 键全部删除、**零新增键**（顺带清掉修前既有的历史残留行，`REMOVED=48` 中 37 条为修前既有） |

**意图外改动的边界**：`docs/ops/ascii-message-expr-baseline.txt` 曾被 `--update-baseline` 原子连带重写（同键计数修正 + 陈旧行），因该文件不在计划 `### Files` 内，已 `git checkout --` 还原；`--check` 在还原后仍为 exit 0（表达式基线只允许「删除/减少」，`EXPR_BASELINE_ROWS=25 ≥ EXPR_KEYS=24`），故本单改动文件严格等于计划 Files 的 5 个代码/证据源。

### 语义变更：保持 / 翻转

| 项 | 处理 |
|---|---|
| #2799 D1（4 串「保持英文」） | **只翻转后半句**：backend/handlers/public.go 的 4 个 emit 点改中文透传；**L1 映射键全部保留**（4 个键在本批之后仍有其它 handler 发射，实测剩余发射方文件数 9/7/1/2） |
| 既有断言翻转 | **无**。全仓 backend/handlers 下的既有测试文件（_test.go）没有任何用例断言本批 11 条文案（`grep` 仅命中 backend/handlers/instrument.go 系的 reason 字段断言）；新增测试断言的是新中文，属新增 |
| 前端映射 | 零改动（`FRONTEND_KEYS_REMOVED=0`）；键的删除归属「最后一个发射方被翻译」的批次（#3089/#3090/#3092） |
| `docs/spec/api/api.md` | 零改动（public 段 `SCOPE_EXAMPLES=0`，无逐字 message 示例 → 无 `## Core Update`） |

### 红绿实证（真实执行，非构造）

| 行 | 红（修前形态） | 绿（修后） |
|---|---|---|
| R1 | 修前快照 `git show <fix>^:` 命中 `BEFORE_UNIQUE=11` / `BEFORE_OCC=16`（清单见产物 `# 修前 … 命中键`） | `AFTER_NON_EXEMPT_UNIQUE=0` / `AFTER_NON_EXEMPT_OCC=0`，`EXEMPT_UNIQUE=0`（不设豁免） |
| R2 | `go test -overlay` 换回修前 backend/handlers/public.go、backend/handlers/api.go → `NEG_RED_EXIT=1`、`NEG_RED_FAILED_CASES=8`（8 个子用例全红） | 主运行 `CASES_PASSED=8` / `CASES_FAILED=0`；既有 public 回归 `REGRESSION_EXIT=0` |
| R4 | 修前基线含本批 11 键、admin 分支 17 行/18 次 | `BASELINE_REMOVED_ROWS=11`、`BASELINE_ADDED_ROWS=0`、`ADMIN_API_ROWS_UNCHANGED=17`、`ADMIN_API_OCC_UNCHANGED=18`、`L1_KEYS_KEPT=4`、`L1_KEYS_WITH_EMITTERS=4` |

fmt.Sprintf("文件过大，最大支持 %dMB", maxMB) 属扫描器盲区（表达式形态不进字面量基线），由 `UPLOAD_TOO_LARGE_CJK=1` 单独断言，并由 R2 `upload_too_large` 用例在响应里逐字核对 `文件过大，最大支持 1MB`。

### 检查模块（checks index）

- `bash scripts/select-checks.sh --tags "size:M" --files "<plan Files>" --list` 只返回 baseline 三个模块：`light-heavy` / `verification-matrix` / `plan-completeness`（实际读取并写入 docs/evidence/3091/evidence.json 的 `checks_applied`，条目带 .md 后缀）。
- `WARN:CHECK_UNKNOWN_TAG size:M`：`size:M` 是工作量标签，不是 check tag，本单不适用；已显式登记，不静默忽略。
- 未选中即未读取：无 `contract-check` / `external-api-check` / `db-migration-check` 等模块打开（本单无 DB 迁移、无外部 API 调用链）。

### 同类路径对称扫描

| 扫描 | 结果 |
|---|---|
| `grep -nE '"message": "[^"]*[A-Za-z][^"]*"' backend/handlers/public.go` | 0 命中（全域清零） |
| `HandleUpload` 块内 `"message"` 全量列出 | 10 处全部为中文（1 处既有登录提示 + 9 处本单 + 2 处日志） |
| `grep -c 'instrument not found\|instrument id is required\|sn is required\|failed to query pricing config'`（其余 handler） | 9 / 7 / 1 / 2 个文件仍在发射 → 保留 L1 键 |
| 同族其它顾客可直连文件（backend/handlers/settings.go、backend/handlers/site.go、backend/handlers/technician_profile.go） | 9 处 / 8 唯一串仍在，**不在本单**（计划 Out of Scope，已拆 #3092） |
| backend/handlers/api.go 的 admin/staff 分支 | 17 行 / 18 次，修前=修后（未顺手改） |

### 未执行（Out of Scope / 证据层级）

- 全量 `go test ./...` 与前端构建：由批次 Gate-Board #2450 承担（本单只做定向测试 + 编译冒烟，符合 #2651 吞吐规则）。
- 前端 / weapp 改动：本批零前端改动，无 UI 行，不需要 `build:weapp` 与渲染证据。
- `docs/spec/api/api.md`：public 段无逐字错误示例，R5 记录该事实（`SCOPE_EXAMPLES=0`）。

### 观察项（不在本单执行）

- 父单 #2778 的 `## Holdon dependencies` 仍写着已完成的 #2797/#2798/#2799，缺 #3089/#3090/#3091/#3092 → 属 `metadata_defect`，需要 Owner 执行 `bash scripts/holdon.sh hold 2778 --self-block --require-done --deps "3089,3090,3091,3092" --reason "P2 重启批次未完成"`，否则父单可能在子任务未完成时被自动恢复。本单不改父单标签。


### Build & Gate

- evidence: `docs/evidence/3091/evidence.json`
- build: 1.0.70300bb36bb0
- commit: 70300bb36bb03ce16af81084d71e60e48e8082fe
- dirty: false
- gate: PASS (pre-ready-3091.json @ 20261205-062711)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3091/R1-scan.txt |
| R2 | PASS | docs/evidence/3091/R2-tests.txt |
| R3 | PASS | docs/evidence/3091/R3-build.txt |
| R4 | PASS | docs/evidence/3091/R4-baseline.txt |
| R5 | PASS | docs/evidence/3091/R5-doc-parity.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 漏改任一条 → `AFTER_NON_EXEMPT_UNIQUE` 非 0；把未翻译项当豁免 → `EXEMPT_UNIQUE` 非 0；fmt.Sprintf 那条留英文 → `UPLOAD_TOO_LARGE_CJK` 变 0；中文前缀 + err.Error() → `EXPR_NEW_KEY` 非 0；扫描器自检恒绿 → `SELF_TEST_EXIT` 非 0; observed: 红样本来自修前真实源码而非构造样本：同一抽取函数在 `git show <fix>^:` 的 public.go / api.go 上命中 11 个唯一键 / 16 次（产物内 `# 修前 … 命中键` 段落逐条列出），因此漏改任一条都会让 AFTER_NON_EXEMPT_UNIQUE 从 0 变正；未额外做 overlay 注入。
- R2: PASS; negative: 文案仍英文 / 改码 → 对应用例 FAIL，`CASES_FAILED` 非 0；DB 不可用而 skip → `CASES_PASSED` 小于 8；既有 public 回归失败 → `REGRESSION_EXIT` 非 0; observed: 红样本真实执行：`go test -overlay` 把 `backend/handlers/public.go` 与 `backend/handlers/api.go` 换回 `git show <fix>^:` 的修前版本，跑同一选择器 → NEG_RED_EXIT=1、NEG_RED_FAILED_CASES=8（8 个子用例全部转红），证明断言对「英文文案」敏感；overlay 只作用于该次子进程，工作树零改动，随后主运行 8/8 绿。
- R3: PASS; negative: 编译失败 → 非 0；产物出现无 `-run` 的全量套件 → P20 判红; observed: 结构性负例（未注入）：语法/类型错误会让 `go build ./...` 返回非 0，BUILD_EXIT 随之非 0；若把编译冒烟写成无 `-run` 的全量套件，产物会出现无 `-run` 的 go test 行 → P20 判红。本产物不含任何全量套件行。
- R4: PASS; negative: 未跑 `--update-baseline` → `BASELINE_REMOVED_ROWS` 小于 11；顺手改 admin 分支 → `ADMIN_API_ROWS_UNCHANGED`/`ADMIN_API_OCC_UNCHANGED` 失配；删 L1 键 → `L1_KEYS_KEPT` 小于 4；改前端文件 → `FRONTEND_KEYS_REMOVED` 非 0；新增 ASCII 文案 → `BASELINE_ADDED_ROWS` 非 0; observed: 结构性负例（未注入）：不跑 `--update-baseline` → 11 键仍留在基线，BASELINE_REMOVED_ROWS<11；顺手翻译 admin 分支 → ADMIN_API_ROWS_UNCHANGED / ADMIN_API_OCC_UNCHANGED 与 17/18 失配（runner 输出 `-`）；删 L1 键 → L1_KEYS_KEPT<4 或 FRONTEND_KEYS_REMOVED 非 0；新增 ASCII 文案 → BASELINE_ADDED_ROWS 非 0。
- R5: PASS; negative: 文档示例写成实现不存在的英文串 → violation 非 0；把 api.md 公共段改成与实现不一致的中文示例 → violation 非 0; observed: 结构性负例（未注入）：把公共端点示例改成实现已不存在的英文串（或与实现不一致的中文）→ VIOLATION 非 0 → DOC_PUBLIC_VIOLATIONS>0、DOC_PARITY_EXIT 非 0。本单未改 `docs/spec/api/api.md`。

### Matrix n/n

- R1 文案中文化 + 基线冻结（public.go 全域 + api.go 的 HandleUpload 块） — PASS (docs/evidence/3091/R1-scan.txt)
- R2 定向运行时断言 + 既有 public 回归 — PASS (docs/evidence/3091/R2-tests.txt)
- R3 构建与编译冒烟 — PASS (docs/evidence/3091/R3-build.txt)
- R4 基线只删不增 + admin 分支不动 + L1 键保留 — PASS (docs/evidence/3091/R4-baseline.txt)
- R5 文档端点示例平价未回归（public 前缀族） — PASS (docs/evidence/3091/R5-doc-parity.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.70300bb36bb0
- commit: 70300bb36bb03ce16af81084d71e60e48e8082fe
- dirty: false
- plan_sha256: c9fab1ef8568f4fb7cffe7b92c605bbcaa1d52fd7f73fa10d35c9648862e9675
- head: 501aa8c418c0ef417f797ce99eb4a2bfe5aac788

### Conclusion

- **结论**：本批 11 条顾客可见英文 message（backend/handlers/public.go 4 串 / 8 处 + backend/handlers/api.go 的 HandleUpload 7 串 / 8 处）已全部中文化，`code`/HTTP 零改动；两条 5xx 由「泄漏 err.Error()」改为固定文案 + 日志；基线只删不增，admin/staff 分支 17 行/18 次未动，4 个 L1 前端映射键因仍有其它发射方而保留。
- **风险**：`--update-baseline` 是全局单文件操作，与 #3089/#3090/#3092 并发时需 rebase 后重跑 R4（计划 D7）；本单已还原被原子连带重写的表达式基线，避免越界改动。
- **未决项**：父单 #2778 的 holdon `deps` 仍缺 #3089/#3090/#3091/#3092（`metadata_defect`，需 Owner 执行 `holdon.sh hold 2778` 系列命令），否则父单可能被提前恢复。

### Pre-ready gate

`bash ~/.config/opencode/scripts/pre-ready-check.sh 3091 ...` → `RESULT: PASS`（P1–P4、P6、P11、P12、P13、P14、P17、P19–P21 全 PASS；P5 = N/A「子任务：全量归父/批次 gate #2450」，P18 = WARN「legacy bundle 无 tooling_commit」非阻塞）。报告：`docs/evidence/3091/pre-ready-3091.json`。

*Model: DeepSeek V4.1 Flash 1017*

## Accepted Plan (Rev 1)

Issue: #3128 — [Fix] scripts/verify-2771.sh:139 的 BATCH_MISSING_CODE 期望陈旧（#2878 起为 40002）
Checks-Index: v1

### 0. 结论与范围

`scripts/verify-2771.sh:139`（`row_r2`）把批量导入「缺 `session_id`」的期望码钉在 `40001`；而 `#2878`（`e1f2b93b9`）起 `ExecuteBatchImport` 的请求体绑定失败统一走 `bindmsg.MessageScoped`（`backend/handlers/instrument_batch_import.go:445`）→ `400` + `code=40002`（口径 `docs/spec/api/api.md:43`：「经 `backend/bindmsg` 统一出口的请求体绑定失败**一律** `400 + code=40002`，无例外」）。

本单做三件事：

1. `row_r2` 的 `BATCH_MISSING_CODE` 期望**不再硬编码字面量**，改为从**被测断言**派生（`backend/handlers/error_copy_2771_test.go` 中「`参数不合法：导入会话不能为空`」前一条 `resp.Code` 断言），并新增 `BATCH_MISSING_CODE_EXPECTED` / `BATCH_MISSING_CODE_MATCH` / `DERIVE_SELFTEST` / `DERIVE_SELFTEST_VALUE` 四个 token，使字段漂移时**派生值自动跟随**而不是再次静默失配；
2. 派生失败必须**显式判红**（`BATCH_MISSING_CODE_EXPECTED` 变为 `missing`，`R2_OK` 记为 0），不得静默回退到 `40001` / `40002` 任何字面量；
3. 让 #2771 的 r2 重放产物落到**本单**证据目录（新增 `EVIDENCE_ISSUE` 覆盖，默认行为不变），不覆盖 `#2771` 的冻结证据 `docs/evidence/2771/R2-batch-copy.txt`。

**不做**：翻转 `backend/handlers/error_copy_2771_test.go:211,220` 的 `40001` 陈旧断言。该翻转属 `#3126`（`develop` 主干红单），已在其分支 `0592696ff` 实现、尚未合并（`#3126` 当前 `accepted + needMore`）；本单以 `## Dependencies` 前置（见 D2）。因此 **r2 重放的 `R2_OK=1` 证据只能在 `#3126` 合并后采集**，`/work` 在前置未满足时必须 HOLD。

### 1. Input Truth & Tool Preflight

| 项 | 事实（analyze 阶段实测） | 复现命令 / 依据 |
|----|--------------------------|-----------------|
| 当前期望 | `scripts/verify-2771.sh:139` = `token_is "$artifact" BATCH_MISSING_CODE 40001` | `grep -n BATCH_MISSING_CODE scripts/verify-2771.sh` |
| 被测端点行为 | `ExecuteBatchImport` 的 `ShouldBindJSON` 失败分支返回 `{"code": 40002, "message": bindmsg.MessageScoped("instrument_batch_import", err)}` | `backend/handlers/instrument_batch_import.go:443-447` |
| 规范口径 | 绑定失败一律 `400 + code=40002`，无例外；`40001` 仅用于**非绑定**业务校验 | `docs/spec/api/api.md:43` |
| 被测断言（`develop`） | `error_copy_2771_test.go:211` = `require.Equal(t, 40001, resp.Code)`、`:220` = `40001`（**与 handler 不一致**，当前该用例红） | 读 `backend/handlers/error_copy_2771_test.go`；`#3126` R0 证据 `docs/evidence/3126/R0-baseline-red.txt` 记录「1 个陈旧断言用例失败」 |
| 被测断言（`#3126` 分支） | `origin/issue-3126` 的 `0592696ff` 已把 `:211`/`:220` 翻为 `40002` | `git show origin/issue-3126:backend/handlers/error_copy_2771_test.go` → 该行 `require.Equal(t, 40002, resp.Code)` |
| 派生锚点唯一性 | 文案 `参数不合法：导入会话不能为空` 全仓仅出现在测试断言一处（handler 侧由 `bindmsg` 作用域生成） | `grep -rn "参数不合法：导入会话不能为空" backend/` → 1 命中（`error_copy_2771_test.go:212`） |
| `row_r2` 其余 token 对账（Issue 期望 4） | `BATCH_UNKNOWN_CODE=40002` ↔ 测试 `:227` ✓；`BATCH_EXPIRED_CODE=40003` ↔ `:236` ✓；`BATCH_CSV_CODE=40003` ↔ `:249` ✓；`BATCH_ZIP_CODE=40003` ↔ `:278` ✓；`BATCH_EMPTY_CODE=40005` ↔ `:256` ✓；`BATCH_MISSING_MSG` ↔ `:212` ✓；`BATCH_ASCII_LEAK`/`BATCH_RAW_LEAK` 由测试机器求和（`:294-299`）✓ → **只有 `BATCH_MISSING_CODE` 失配** | `grep -n "40001\|40002\|40003\|40005" backend/handlers/error_copy_2771_test.go` |
| 历史证据 | `docs/evidence/2771/R2-batch-copy.txt` 含 `BATCH_MISSING_CODE` 取值为 40001（#2771 冻结产物），`docs/evidence/2771/plan.md`/`evidence.json` 同值 | `grep -n BATCH_MISSING_CODE docs/evidence/2771/*` |
| runner 冻结状态 | `scripts/verify-2771.sh` 在 `scripts/tests/verify-runners-allowlist.txt:199`（`#3046` 冻结，`baseline_count: 252`，只减不增） | `grep -n verify-2771 scripts/tests/verify-runners-allowlist.txt` |
| 守卫敏感性 | `scripts/tests/test_verify_runners_use_lib.sh` 只检查**未冻结** runner 是否 `source scripts/verify-lib.sh`；冻结项跳过，故修改 `verify-2771.sh` 不会让守卫转红 | 读该守卫 `scan_runners()` |
| 工具盲区（派生器） | 只按「锚点文案 + 前一条 `resp.Code` 断言」解析源码文本：**盲区** = 断言形态改写（换成表驱动/`assert.Equal`）、锚点文案改动、`resp` 变量重命名 → 必须显式 `missing` 判红，并由 `DERIVE_SELFTEST` 证明派生真的读源码而非换处写死 | 本计划 §2.2 + R2 负例 |
| 重命令边界 | r2 内部唯一重命令是 `go test ./handlers -run '^TestErrorCopy2771_BatchImport$'`（行级定向，非全量） | `scripts/verify-2771.sh:130` |

### 2. 变更点与实现

#### 2.1 `scripts/verify-2771.sh` — 证据归属覆盖（`EVIDENCE_ISSUE`）

现状：产物目录与 provenance 提交号都硬绑 #2771（`EDIR="docs/evidence/$ISSUE"`、`git log --grep="^fix(issue-$ISSUE)"`）。本单重放必须落到 `docs/evidence/3128/` 并带本单 fix 提交的 provenance，否则会篡改 `#2771` 冻结证据，也过不了 P14（artifact 首行与 `evidence.json` 的 build/commit 必须一致）。

改法（默认行为逐字不变）：

```bash
ISSUE=2771
EVIDENCE_ISSUE="${EVIDENCE_ISSUE:-$ISSUE}"           # #3128：他单重放落自己的证据目录
EDIR="docs/evidence/$EVIDENCE_ISSUE"
COMMIT="$(git log --format=%H --grep="^fix(issue-$EVIDENCE_ISSUE)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
```

- 同时把 4 处 `tmp/evidence-$ISSUE` 日志目录与 `mkdir -p "$EDIR"` 一并改用 `$EVIDENCE_ISSUE`；头部用法注释补一段环境变量说明。

#### 2.2 `scripts/verify-2771.sh` — `BATCH_MISSING_CODE` 改为从被测断言派生

```bash
# (#3128) 期望码单一来源 = 被测断言（api.md:43 是散文口径，无法机器解析）
DERIVE_SOURCE_FILE="${DERIVE_SOURCE_FILE:-backend/handlers/error_copy_2771_test.go}"
DERIVE_ANCHOR="${DERIVE_ANCHOR:-参数不合法：导入会话不能为空}"

# 输出 "<行号>\t<code>"；解析不到 → exit 1（禁止回退字面量）
derive_batch_missing_code() { # <file>
  awk -v anchor="$DERIVE_ANCHOR" '
    index($0, anchor) { found=1 }
    !found && /require\.Equal\(t, [0-9]+, resp\.Code\)/ { ln=NR; txt=$0 }
    found && !done {
      if (ln) { code=txt; sub(/.*require\.Equal\(t, /, "", code); sub(/,.*/, "", code); printf "%s\t%s\n", ln, code }
      done=1
    }
  ' "$1"
}
```

`row_r2` 内新增（在 `extract_tokens` 之后）：

```bash
local derived ln expected selftest=0 selftest_value=missing match=0 probe
derived="$(derive_batch_missing_code "$DERIVE_SOURCE_FILE")"
ln="$(printf '%s' "$derived" | cut -f1)"
expected="$(printf '%s' "$derived" | cut -f2)"
[ -n "$expected" ] || expected=missing
printf 'BATCH_MISSING_CODE_EXPECTED=%s\n' "$expected" >> "$artifact"

# 自证：把该行断言改成 expected+1，派生值必须跟着变（防止"换个地方写死"）
if [ "$expected" != "missing" ]; then
  probe="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/derive-probe.go"
  mkdir -p "$(dirname "$probe")"
  awk -v ln="$ln" -v mut="$((expected + 1))" 'NR==ln { sub(/require\.Equal\(t, [0-9]+, resp\.Code\)/, "require.Equal(t, " mut ", resp.Code)") } { print }' \
    "$DERIVE_SOURCE_FILE" > "$probe"
  selftest_value="$(derive_batch_missing_code "$probe" | cut -f2)"
  [ -n "$selftest_value" ] && [ "$selftest_value" != "$expected" ] && selftest=1
fi
printf 'DERIVE_SELFTEST=%d\n' "$selftest" >> "$artifact"
printf 'DERIVE_SELFTEST_VALUE=%s\n' "${selftest_value:-missing}" >> "$artifact"
grep -Fxq "BATCH_MISSING_CODE=$expected" "$artifact" && match=1
printf 'BATCH_MISSING_CODE_MATCH=%d\n' "$match" >> "$artifact"
```

`row_r2` 的 `ok` 判定：删掉 `token_is ... BATCH_MISSING_CODE 40001`，改为

```bash
if [ "$rc" = "0" ] \
   && [ "$expected" != "missing" ] \
   && token_is "$artifact" BATCH_MISSING_CODE_EXPECTED "$expected" \
   && token_is "$artifact" BATCH_MISSING_CODE_MATCH 1 \
   && token_is "$artifact" DERIVE_SELFTEST 1 \
   && token_is "$artifact" BATCH_MISSING_MSG "参数不合法：导入会话不能为空" \
   && token_is "$artifact" BATCH_UNKNOWN_CODE 40002 \
   && token_is "$artifact" BATCH_EXPIRED_CODE 40003 \
   && token_is "$artifact" BATCH_CSV_CODE 40003 \
   && token_is "$artifact" BATCH_ZIP_CODE 40003 \
   && token_is "$artifact" BATCH_EMPTY_CODE 40005 \
   && token_is "$artifact" BATCH_ASCII_LEAK 0 \
   && token_is "$artifact" BATCH_RAW_LEAK 0; then
  ok=1
fi
```

- 其余 5 个 code 与 2 个泄漏 token **保持原样**（Issue 期望 4：只改失配项）。
- 落盘文件仍为 `$EDIR/R2-batch-copy.txt`（runner 的 r2 行名），本单证据路径 = `docs/evidence/3128/R2-batch-copy.txt`。

#### 2.3 提交与证据口径

- fix 提交 subject 必须为 `fix(issue-3128): ...`（`EVIDENCE_ISSUE=3128` 的 provenance 用 `^fix(issue-3128)` 定位提交）。
- 产物首行：`# build=1.0.<fix 短码 7> # commit=<fix 全码> # dirty=false`；`docs/evidence/3128/evidence.json` 的 `build` 必须逐字等于该 `1.0.<7>`，`commit` 等于 fix 全码，`dirty=false`。
- `docs/evidence/2771/*` 一个字节都不改。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R2 批量导入 400 全分支重放：期望码从被测断言派生 | `scripts/verify-2771.sh`（`row_r2` + `EVIDENCE_ISSUE`）；被测断言文件仅作只读派生源（不修改，见 §1） | `EVIDENCE_ISSUE=3128 bash scripts/verify-2771.sh r2`（内部 `go test ./handlers -run '^TestErrorCopy2771_BatchImport$'`） | `#3126` 已合并（测试断言为 40002）后的干净 worktree | 后端 | `R2_OK=1`、`BATCH_MISSING_CODE=40002`、`BATCH_MISSING_CODE_EXPECTED=40002`、`BATCH_MISSING_CODE_MATCH=1`、`DERIVE_SELFTEST=1`、`DERIVE_SELFTEST_VALUE=40003`、其余 8 个既有 token 不变 | `docs/evidence/3128/R2-batch-copy.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R2 | 缺字段体 `{}`、语法错误体 `{"probe":"\x17"}`、未知 session、31 分钟前创建的过期 session、非 CSV 上传、非 ZIP 上传、空 CSV；派生源 = `backend/handlers/error_copy_2771_test.go`（`#3126` 合并后状态） | `ExecuteBatchImport` / `PreviewBatchImport` / `UploadBatchMedia`（真实 gin handler，经 `scripts/verify-2771.sh r2`） | `docs/evidence/3128/R2-batch-copy.txt` | 首行 provenance 形如 `# build=1.0.<fix7> # commit=<fix40> # dirty=false`；`BATCH_MISSING_CODE=40002` 与 `BATCH_MISSING_CODE_EXPECTED=40002` 相等且 `BATCH_MISSING_CODE_MATCH=1`；`DERIVE_SELFTEST=1` + `DERIVE_SELFTEST_VALUE=40003`（证明派生读源码）；`BATCH_MISSING_MSG` 逐字 `参数不合法：导入会话不能为空`；5 个既有 code token 为 40002/40003/40003/40003/40005；两个泄漏 token 为 0；`GO_TEST_EXIT=0`；末行 `# RESULT=PASS` | 把期望重新写死成 40001 → `BATCH_MISSING_CODE_MATCH` 为 0 → `R2_OK` 记为 0；派生源改成不含锚点的文件 → `BATCH_MISSING_CODE_EXPECTED` 变为 `missing` → `R2_OK` 记为 0；派生改为回读 token 自身（自证失效）→ `DERIVE_SELFTEST` 不为 1 → `R2_OK` 记为 0；测试断言仍为 40001（`#3126` 未合并）→ `GO_TEST_EXIT` 非 0 → `R2_OK` 记为 0 |

### Assertions（G0 通用口径）

- **headers**：artifact 首行 `# build=1.0.<fix 短码 7> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3128/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）。
- **section order**：`header` → go test 日志 → `extract_tokens`（9 个既有 token）→ 本单 4 个派生 token（`EXPECTED` → `SELFTEST` → `SELFTEST_VALUE` → `MATCH`）→ `R2_OK` → `# RESULT=`。
- **row count**：`row_r2` 断言 token 行 = 13（9 既有 + 4 派生）。
- **ID set**：`row_r2` 的 6 个 code 中**只有** `BATCH_MISSING_CODE` 从 40001 变为 40002；其余 5 个必须逐字不变（Issue 期望 4）。
- **derived values**：`BATCH_MISSING_CODE_EXPECTED` 由 `derive_batch_missing_code` 从源码解析得到，**不得**在 runner 中出现 `40001`/`40002` 字面量断言；`DERIVE_SELFTEST_VALUE` = `EXPECTED + 1`。
- **negative**：见上表 negative 列（四条）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R2 | `EVIDENCE_ISSUE=3128 bash scripts/verify-2771.sh r2` | `docs/evidence/3128/R2-batch-copy.txt` | exit 0 且含 `R2_OK=1`、`BATCH_MISSING_CODE=40002`、`BATCH_MISSING_CODE_EXPECTED=40002`、`BATCH_MISSING_CODE_MATCH=1`、`DERIVE_SELFTEST=1`、`DERIVE_SELFTEST_VALUE=40003`、`BATCH_MISSING_MSG=参数不合法：导入会话不能为空`、`BATCH_UNKNOWN_CODE=40002`、`BATCH_EXPIRED_CODE=40003`、`BATCH_CSV_CODE=40003`、`BATCH_ZIP_CODE=40003`、`BATCH_EMPTY_CODE=40005`、`BATCH_ASCII_LEAK=0`、`BATCH_RAW_LEAK=0`、`GO_TEST_EXIT=0` | 13 项断言 token 全为期望值且 `R2_OK=1` | 期望回写死成 40001 → `BATCH_MISSING_CODE_MATCH` 为 0；派生源缺锚点 → `BATCH_MISSING_CODE_EXPECTED` 变为 `missing`；派生回读自身 → `DERIVE_SELFTEST` 不为 1；`#3126` 未合并 → `GO_TEST_EXIT` 非 0；任一命中则 `R2_OK` 记为 0 判红 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R2 | runtime | 真实 gin handler + `go test ./handlers -run '^TestErrorCopy2771_BatchImport$'` 的六条 400 分支，token 由测试输出抽取（非静态 grep） |

### Files（变更文件清单）

- `scripts/verify-2771.sh`
- `docs/evidence/3128/plan.md`
- `docs/evidence/3128/R2-batch-copy.txt`
- `docs/evidence/3128/evidence.json`
- `docs/evidence/3128/pre-ready-3128.json`

### Workload

- Size: S
- Basis: 1 个 runner 脚本（3 处改动：`EVIDENCE_ISSUE` 归属、派生函数 + 自证、`row_r2` 断言）+ 1 条证据行 + `evidence.json` + gate 报告；无 migration、无 API 契约变更、无产品代码改动
- Confidence: high（期望码与派生锚点已逐行核验；`#3126` 分支上的派生结果已实测为 40002）

## Input Truth & Tool Preflight（摘要）

- **Source of truth**：`docs/spec/api/api.md:43`（绑定失败一律 `400 + 40002`）> `backend/handlers/instrument_batch_import.go:445`（实现）> `backend/handlers/error_copy_2771_test.go`（被测断言，派生来源）。
- **差异核对**：三源当前在 `develop` 上**不一致**（规范/实现 = 40002，测试/runner = 40001）；本单消除 runner 侧差异，测试侧差异由 `#3126` 消除（`## Dependencies`）。
- **冲突处理**：派生不可得（锚点/断言形态变化）时**拒绝**运行并显式判红，不允许回退到任何字面量，也不允许把 `BATCH_MISSING_CODE` 断言改成"恒真"。
- **工具预检**：派生器为纯文本 awk 解析，盲区已在 §1 表列出；`DERIVE_SELFTEST` 用 `EXPECTED+1` 的变异副本提供"派生真的读源码"的可执行自证（负例嵌入同一产物）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 期望码单一来源 = **被测断言**（`error_copy_2771_test.go` 锚点前一条 `resp.Code`），runner 内不再出现 `BATCH_MISSING_CODE` 的 `40001`/`40002` 字面量断言 | Architect | 本计划接受即锁定 | 回退字面量会让同类漂移再次发生（本单根因）；派生失败必须显式判红，不得静默 |
| D2 测试断言 `:211`/`:220` 的翻转归 `#3126`（其分支 `0592696ff` 已实现），本单**不改**该文件；本单以 `## Dependencies` 前置，前置未满足时 `/work` HOLD | Architect | 本计划接受即锁定 | 若在本单重复翻转：与 `#3126` 未合并分支冲突，并使 `#3126` R0「9 个红用例（8 门控 + 1 陈旧断言）」证据失真 → 计划层返工 |
| D3 **不** retrofit `verify-lib`（`scripts/verify-2771.sh` 仍是 allowlist 冻结项）：retrofit 后 `verify_lib_finish 2771` 会对账 `docs/evidence/2771/plan.md` 冻结合同（`BATCH_MISSING_CODE` 为 40001）而**永久判红**，使本单核心目标 `R2_OK=1` 不可达 | Architect | 本计划接受即锁定 | 守卫 `scripts/tests/test_verify_runners_use_lib.sh` 对冻结项跳过，仍为绿；若后续要求 retrofit，须同时解冻并改 `#2771` 合同（另立 Issue） |
| D4 `#2771` 冻结证据与计划（`docs/evidence/2771/*`）**零改动**；本单产物落 `docs/evidence/3128/`（靠 `EVIDENCE_ISSUE` 覆盖），默认（不带该变量）行为逐字不变 | Architect | 本计划接受即锁定 | 直接重放会覆盖 `#2771` 的 `R2-batch-copy.txt`，造成他单证据被篡改且与 `#2771` plan 冲突 |
| D5 语义权威：**`target_semantics`**（`api.md:43` 绑定失败 = `400 + 40002`）优先；`40001`（`docs/evidence/2771/R2-batch-copy.txt` 的取值）仅作 `historical_baseline` 快照保留，不回流为期望 | Architect | 本计划接受即锁定 | 若把历史基线当期望，等于要求 handler 回退到 `#2878` 前语义（红线：文案/码值不得借收敛回退） |
| D6 只改失配项：`BATCH_UNKNOWN_CODE` / `BATCH_EXPIRED_CODE` / `BATCH_CSV_CODE` / `BATCH_ZIP_CODE` / `BATCH_EMPTY_CODE` / `BATCH_MISSING_MSG` / 泄漏 token 逐字不动 | Architect | 本计划接受即锁定 | 顺带改码会让本单变成 `#2771` 合同变更（超出 Issue 期望 4） |

## Out of Scope

- **不翻转** `backend/handlers/error_copy_2771_test.go:211,220`（归 `#3126`，其分支已实现）；发现该行仍为 `40001` 时按依赖未满足 HOLD，不得在本单顺手改。
- **不改产品代码**（`instrument_batch_import.go` 的 `40002` 是规范值，不得回退到 `40001`）。
- **不改** `docs/evidence/2771/{plan.md,evidence.json,R*-*.txt}`（冻结历史证据）。
- **不 retrofit** `verify-lib`、**不改** `scripts/tests/verify-runners-allowlist.txt`（`baseline_count: 252` 不变）。
- **不改** `row_r1` / `row_r3` / `row_r4` / `row_r5` / `row_r6` 的断言与 token。
- 不为 `40001` 增加兼容别名，也不把 `BATCH_MISSING_CODE` 从合同里删除。
- 预生产/生产侧无待办（本单是仓库内验收工具，无部署面）。

## Dependencies

- #3126

## 前置层说明（非依赖声明节，仅供评审）

`#3126`（`develop` 主干红：`TestErrorCopy2771_BatchImport` 的 `40001` 陈旧断言）是本单的**前置层**：本单的 R2 重放需要该用例在 `40002` 下转绿，否则 `GO_TEST_EXIT` 非 0、`R2_OK` 记为 0。`#3126` 的修复提交 `0592696ff` 已在 `origin/issue-3126`，合并后 `/work` 可直接重放。若 `#3126` 在返工中放弃该翻转，应先把该翻转落到 `#3126`（或另立 Issue），本单不得在前置缺失时自行补丁。

## Replay Availability

本单全部证据由仓库内脚本在本地可重放，不依赖 session / `.rpt` / `.dat` / AI 审计报告：

- `EVIDENCE_ISSUE=3128 bash scripts/verify-2771.sh r2`（重放六条 400 分支 + 派生自证）
- `#3126` 的审计口径可在 GH 评论与 `docs/evidence/3126/R0-baseline-red.txt` 复核（只读引用，不作为本单证据）

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3128 --summary-file tmp/pre-ready-3128-summary.md --changed-files tmp/pre-ready-3128-changed.txt --evidence-file docs/evidence/3128/evidence.json --report docs/evidence/3128/pre-ready-3128.json`
- 受影响命令（P4）：`bash scripts/tests/test_verify_runners_use_lib.sh`（runner 形态守卫，冻结项跳过、`ALLOWLIST_SHRINK_OK=1`）与 `EVIDENCE_ISSUE=3128 bash scripts/verify-2771.sh r2`（本单合同行）。
- 全量 `go test ./...` 由 develop 波次看板 `#2450` 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| #2771 r2 重放恒红（`R2_OK` 记为 0） | 缺 `session_id` 的期望码写成 `40001` | runner 把绑定失败码手写字面量，`#2878` 改码后无人同步 | 无「runner 期望 ↔ 被测断言」一致性检查 | 其余 5 个 code token（本轮核对仍一致） | 证据 runner | 修前实际码 40002 而期望 40001 → `R2_OK` 记为 0；修后 `BATCH_MISSING_CODE_MATCH=1` → `R2_OK=1` | 改为从被测断言派生 + 合同 token 单源（本计划 §2.2） |
| 码值再次漂移时静默失配 | handler/测试改码 | 期望是第二份手抄副本 | 无派生一致性断言 | 任何手写 code 的 runner | runner | 派生源改 `40004` → `EXPECTED=40004` 与合同不符 → 对账判红 | `BATCH_MISSING_CODE_EXPECTED` + `MATCH` token |
| 「派生」实为换处写死 | 假派生（回读 token 自身） | 派生无自证 | 无变异自证 | 其它派生器 | runner | `DERIVE_SELFTEST=1` 才 `R2_OK=1` | `EXPECTED+1` 变异副本自证 |
| 他单证据被重放覆盖 | 直接跑 `verify-2771.sh r2` | 产物目录硬绑 #2771 | 无 | 所有跨单重放 | runner | 带 `EVIDENCE_ISSUE=3128` 时只写 `docs/evidence/3128/` | `EVIDENCE_ISSUE` 覆盖 + 默认不变 |
| provenance 提交号错单 | 重放落到他单目录但 provenance 仍取 #2771 fix | 提交号解析硬绑 `$ISSUE` | P14 只在 evidence 侧比对 | 所有跨单重放 | runner | 修后 `commit` = `#3128` fix，P14 一致 | 提交号随 `EVIDENCE_ISSUE` |
| 派生解析失败被当 0 | 锚点文案被改写 | 解析器无失败分支 | 无 | 其它文本解析器 | runner | `BATCH_MISSING_CODE_EXPECTED` 变为 `missing` → `R2_OK` 记为 0 | 显式 missing 判红 |
| 顺手把测试断言也改了 | 想"一次修完" | 单所有权边界不清 | 无 | `#3126` 分支未合并改动 | 计划 | 本单 Files 不含测试文件 | D2 + `## Dependencies` |
| 改冻结 runner 触发形态守卫红 | 修改 allowlisted runner | #3046 政策（修改即须 source lib） | 守卫对冻结项豁免 | 252 条冻结 runner | 计划 | `test_verify_runners_use_lib.sh` 仍绿（冻结项跳过） | D3 记录不 retrofit 的理由（`verify_lib_finish` 会对账 #2771 冻结合同） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3128/R2-batch-copy.txt` | `# build=1.0.<fix7> # commit=<fix40> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

*Model: DeepSeek V4.1 Flash 1017*


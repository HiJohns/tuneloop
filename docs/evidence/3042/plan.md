## Accepted Plan — #3042（Rev 2）`TestFieldLabel3030` 夹具层缺陷：类型错误面夹具不是生产形状（map 目标在波次工具链上 `Field` 为空）

> **Rev 2 变更摘要（承接 `fixture_mismatch` 升级：Rev 1 的「平台」前提被工具链实测否定）**
>
> 1. **事实纠正**：`encoding/json` 对 map 目标是否填 `UnmarshalTypeError.Field` **取决于工具链**——`go1.25.0` 为空（`json: cannot unmarshal string into Go value of type int`），`go1.27.4` 已填（`json: cannot unmarshal string into Go struct field .state of type int`，`Field="state"`）。波次与 `backend/go.mod` 的 `go 1.25.0` 一致 → Rev 1 的「map 目标恒空」只在 ≤1.25 成立。
> 2. **平台钉定（选项 A）**：4 行证据的「目标平台」改为 `linux + go1.25.0（GOTOOLCHAIN=go1.25.0）`；`scripts/verify-3042.sh` 的 r1–r4 全部显式钉该 toolchain，取不到即 `INFRA:TOOLCHAIN_UNAVAILABLE`（exit 2，fail-closed），禁止回退默认 toolchain 冒充红样。
> 3. **B3 负例改为工具链无关**：`MAP_SHAPED_FALLBACK` 不再依赖 map 解码行为，改为显式构造 `&json.UnmarshalTypeError{Field: ""}` 断言 `render` 仍走 `FallbackMessage`（锁定的是**渲染分支**，不是标准库行为）。token 名与期望值不变。
> 4. **token 集合与期望值一个字不改**（R1–R4 12+8+3+4 项），只改平台列、§1 事实行、B3/B5 实现口径与 Decision Lock。

**Tags**: bug, code:go
**依赖**: 无

> **Architect 裁定摘要（`origin/develop` @ `c1082193f`，只读核对）**
>
> 1. **本单不是产品缺陷，是夹具缺陷**。`backend/bindmsg/bindmsg.go` 的 72 条类型错误面称呼**已在表内**（`bindmsg.go:554` 起），`FieldLabel` 双写法 72/72 命中；波次日志也显示 `LABELS_3030=72`、`LABEL_ASCII_LEAK=0`、`DUAL_SPELLING_OK=72`。唯一红项是 `TYPE_MSGS=0`。
> 2. **根因**：`backend/bindmsg/bindmsg_3030_test.go:112-115` 的 `bind3030TypeErr` 把 JSON 解到 `map[string]int`。`encoding/json` 只在**结构体字段**上通过 `decodeState.addErrorContext` 填 `UnmarshalTypeError.Field`；map 元素类型错误不挂 `errorContext`，`Field` 恒为空串。`bindmsg.render`（`bindmsg.go:138-145`）对 `field == ""` 走 `FallbackMessage`（`参数不合法，请检查后重试`，`bindmsg.go:33`），于是 72 行全部拿到兜底文案 —— 与波次日志逐行为同一字符串。
> 3. **生产入口没坏**：`backend/handlers/bind_labels_3030_test.go` 走真实 gin 结构体绑定，波次未报 `handlers` 失败；同一波次的 `bindmsg` 只有 `TestFieldLabel3030` 一条红。修复**不改** `bindmsg.go`、**不改** handler 测试、**不收窄/不放松**回退政策（D3）。
> 4. **为何必须结构体形**：gin 的 `ShouldBindJSON` 解到 handler 结构体指针，`UnmarshalTypeError.Field` = json tag 名（即称呼表键）。夹具必须复刻该形状（与 #3028 的 `bind3028TypeErr` 同一手法，`backend/bindmsg/bindmsg_3028_test.go:73-83`），否则用例证明不了任何东西。
> 5. **#3030 的证据台账与提交树不一致**：`docs/evidence/3030/R1-label-table.txt:79` 写 `TYPE_MSGS=72`、`R3-red-green.txt:11` 写 `GREEN_BINDMSG_EXIT=0`，但提交树里同一 blob 的夹具在任何 Go 版本上都产不出 72。本单**不改** #3030 的台账文件，改为用 R4 在 `tmp/` 隔离目录下重跑 #3030 的 R1 契约，证明修好夹具后其台账断言重新可复现（D4）。

### 0. 现状核对（`origin/develop` @ `c1082193f`，只读）

| # | 位置 | 现状 | 处置 |
|---|---|---|---|
| 1 | `backend/bindmsg/bindmsg_3030_test.go:112-115` | `bind3030TypeErr` 解 `map[string]int` → `UnmarshalTypeError.Field==""` | 改为 `reflect.StructOf` 结构体形（生产形状），并回传 `Field` 供断言 |
| 2 | 同上 `:158-161` | 只断言渲染文案，未断言夹具产出的 `Field` | 追加 `FIELD_MATCH` 断言 + `FIELD_MATCH` token |
| 3 | 同上 `:110-111` 注释 | 声称「map 会把 offending key 写进 `UnmarshalTypeError.Field`」——**事实错误** | 注释改写为「结构体字段才有 Field；map 目标会静默变空」并说明为何必须结构体形 |
| 4 | `backend/bindmsg/bindmsg.go:554-632` | 72 条称呼全部在全局表内 | **不动**（D2） |
| 5 | `backend/bindmsg/bindmsg.go:138-145` | 空 `Field` → `FallbackMessage` | **不动**（政策保留，D3）；新增 `MAP_SHAPED_FALLBACK` 负例锁定该分支 |
| 6 | `docs/evidence/3030/R1-label-table.txt:79` / `R3-red-green.txt:11` | 与提交树不自洽 | 不改文件（D4）；R4 在 `tmp/` 重跑其契约证明修复后可复现 |
| 7 | 波次日志（本单正文） | `TYPE_MSGS=0 DUAL_SPELLING_OK=72`，逐行 `参数不合法，请检查后重试` | R2 在波次 commit 上逐字复现 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：**波次工具链**（`GOTOOLCHAIN=go1.25.0`，与 `backend/go.mod` 的 `go 1.25.0` 一致）下 `encoding/json` 的真实行为，以及**测试自身的机器输出**（`TYPE_MSGS` / `FIELD_MATCH` / `LABEL_ASCII_LEAK` / `DUAL_SPELLING_OK` / `MAP_SHAPED_FALLBACK` / `UNKNOWN_FALLBACK`）。本单正文、#3030 的台账文字、`evidence.json` 的 `actual` 字段都不是事实来源。
- **工具链事实（Rev 2，两种 toolchain 实测）**：同一份 map 目标探针 `json.Unmarshal(`{"state":"x"}`, &map[string]int)` → `go1.25.0` 的 `UnmarshalTypeError.Field` 为 `""`（波次因此 `TYPE_MSGS=0`）；`go1.27.4` 已填 `"state"`（旧夹具在该工具链上直接绿）。因此**计划平台必须显式钉定**，不得依赖宿主默认。
- **修前快照**：`git show origin/develop:backend/bindmsg/bindmsg_3030_test.go`（旧夹具 blob）+ 波次日志（本单正文 `<details>` 段）作为红样基线。
- **兼容性硬约束（修前记录、修后逐项相等）**：既有 token `LABELS_3030=72`、`LABEL_ASCII_LEAK=0`、`DUAL_SPELLING_OK=72`、`UNKNOWN_FALLBACK=1` 的**语义与取值不变**；`bindmsg` 包其余 18 个用例全绿（`PKG_TESTS_EXECUTED=19`）。
- **损坏输入拒绝**：`go test` 选择器零匹配（`[no tests to run]`）/ 全 skip → 由 `scripts/go-test-guard.sh` 的 `gtg_verify_log` 判红，不得以 exit 0 判绿（#2852/#2918）。夹具若再退回 map 形 → `FIELD_MATCH=0` 判红。
- **工具盲区**：
  1. `reflect.StructOf` 只建单字段探针结构体，无法覆盖 `dive`/嵌套字段（本 Issue 不涉及）；
  2. `Message()` 的 `validator.ValidationErrors` 分支不在本单红线上（由 #3028 覆盖）；
  3. JSON 解码行为依赖标准库，故 R1/R2 必须**真跑** `go test`，禁止用「注释说明」或「阅读源码」代替；
  4. 红样必须来自**真实波次 commit**（`c1082193f`）的同一份代码，只允许夹具文件不同（`ONLY_TEST_FILE_CHANGED=1` 断言）。
- **隔离**：R2 的红/绿两次运行都在 `tmp/wt-3042-red`（`git worktree add --detach`）内，**不写**仓库工作树；R4 用 `OUT_DIR=tmp/ledger-3042` 让 #3030 的生成器把产物写到 `tmp/`，仓库内 `docs/evidence/3030/*` sha256 必须不变。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | `bind3030TypeErr` 的夹具形状 | `map[string]int`（`Field==""`） | `reflect.StructOf` 单字段结构体（`Field==json tag`） | 本单；对照 `bind3028TypeErr` |
| F2 | 类型面计数 | `TYPE_MSGS=0`（波次实测） | `TYPE_MSGS=72` | 本单 |
| F3 | 夹具自证 | 无（夹具形状变了也发现不了） | 新增 `FIELD_MATCH=72`，`Field` 与行字段名逐字相等 | 本单（防同类回归） |
| F4 | 空 `Field` 的类型错误 | 无覆盖 | 新增 `MAP_SHAPED_FALLBACK=1`：仍渲染 `FallbackMessage`，不得点名 | 本单 D3（回退政策锁定） |
| F5 | `LABELS_3030` / `LABEL_ASCII_LEAK` / `DUAL_SPELLING_OK` / `UNKNOWN_FALLBACK` | 72 / 0 / 72 / 1 | **保持不变**（不重写历史断言） | 本单 D2 |
| F6 | `bindmsg.go` 称呼表与 `render` 分支 | — | **逐字不变** | 本单 D2/D3 |
| F7 | `docs/evidence/3030/*` 台账文件 | `TYPE_MSGS=72` / `GREEN_BINDMSG_EXIT=0` | **文件不改**；改由 R4 在 `tmp/` 重跑证明修复后可复现 | 本单 D4 |

### 3. 变更点（逐项，含验证方式）

- **B1 夹具改为结构体形**（`backend/bindmsg/bindmsg_3030_test.go`）：`bind3030TypeErr(field string) (error, string)` 用 `reflect.StructOf` 建 `{Name:"Probe", Type:string, Tag:`json:"<field>"`}`，`json.Unmarshal([]byte(`{"<field>":123}`), target)`，返回 `(err, UnmarshalTypeError.Field)`。验证：R1（`TYPE_MSGS=72`）、R2（同码换夹具 0→72）。
- **B2 夹具自证断言**：每次解出 `(typeErr, gotField)` 后断言 `gotField == row.field`，累计 `fieldMatch`，`t.Logf("FIELD_MATCH=%d", fieldMatch)`；`fieldMatch != 72` → `t.Fatalf`。验证：R1（`FIELD_MATCH=72`）；负例：把 B1 退回 map 形 → `FIELD_MATCH=0` 判红（G0 negative）。
- **B3 空 `Field` 负例（Rev 2：工具链无关）**：显式构造 `fieldless := &json.UnmarshalTypeError{Value: "string", Type: reflect.TypeOf(0), Field: ""}`（不依赖 map 解码是否填 `Field`），断言 `Message(fieldless) == FallbackMessage` 且不含「状态参数」，`t.Logf("MAP_SHAPED_FALLBACK=%d", ...)`。锁定的是 `render` 的**空 `Field` 兜底分支**（D3/D8），不是标准库行为。验证：R1（`MAP_SHAPED_FALLBACK=1`，两种 toolchain 都成立）。
- **B4 注释纠正（Rev 2 措辞）**：`bind3030TypeErr` 头注改写为「走生产形状（结构体字段）才能稳定拿到 `Field`；map 目标是否填 `Field` 随工具链变化（≤1.25 为空、≥1.27 已填），不能作为夹具依据」，并指向本 Issue。验证：R1 头注释存在性由审阅核对（不设机器断言，避免把注释当合同）。
- **B5 `scripts/verify-3042.sh`（本单证据执行器，4 模式；Rev 2：全部钉 `GOTOOLCHAIN=go1.25.0`）**：
  - 每个模式开头导出 `GOTOOLCHAIN=go1.25.0`；`go version` 复核失败 → 打印 `INFRA:TOOLCHAIN_UNAVAILABLE` 并 exit 2（fail-closed，**禁止**回退宿主默认 toolchain）；
  - `r1`：`cd backend && go test ./bindmsg -run '^TestFieldLabel3030$' -count=1 -v`（经 `go-test-guard.sh` 判定），抽取 token 并断言；
  - `r2`：`tmp/wt-3042-red` = `git worktree add --detach ... c1082193f`；先跑**仓库提交态旧夹具**（`-run '^TestFieldLabel3030$' -count=1 -v`，必红，`t.Logf` 计数需 `-v`）→ 再把本单新测试文件拷入该树跑同选择器（必绿），并用 `git -C <wt> diff --name-only` 断言只改了这一个测试文件；
  - `r3`：`go test ./bindmsg -run '^Test' -count=1 -v`（必须 `-v`，计数来自 `=== RUN`）包级回归（19 用例）；
  - `r4`：`OUT_DIR=tmp/ledger-3042 bash scripts/verify-3030.sh r1` → `LEGACY_R1_RC=0`，并断言 `docs/evidence/3030/` 下文件 sha256 未变。
  每个模式首行 provenance、末行 `RESULT: PASS|FAIL`，重命令一律经 `heavy-run.sh` 取锁。
- **B6 证据与总结**：`docs/evidence/3042/{plan.md,evidence.json,work-summary.md,changed-files.txt,pre-ready-3042.json,R1..R4}`。

### 4. Verification Matrix

> **平台注记**：红样（R2 旧夹具）与 #3030 台账复现都依赖 **go≤1.25** 的 map 目标 `Field` 行为；`go1.27.4` 上旧夹具本身已绿，不能作为红样。故 4 行平台统一钉 `GOTOOLCHAIN=go1.25.0`（D7）。

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| B1+B2+B3 类型错误面夹具结构体化并自证 | `backend/bindmsg/bindmsg_3030_test.go` | `bash scripts/verify-3042.sh r1` | 修后 HEAD，`-run '^TestFieldLabel3030$' -count=1` | linux + go1.25.0（`GOTOOLCHAIN=go1.25.0`） | `TEST_EXIT=0`、`LABELS_3030=72`、`TYPE_MSGS=72`、`FIELD_MATCH=72`、`DUAL_SPELLING_OK=72`、`LABEL_ASCII_LEAK=0`、`MAP_SHAPED_FALLBACK=1`、`UNKNOWN_FALLBACK=1`、守卫 `TESTS_PASSED=1` | R1（`docs/evidence/3042/R1-type-face.txt`） |
| B1 同码换夹具：波次 commit 上旧夹具红 / 新夹具绿 | `backend/bindmsg/bindmsg_3030_test.go` | `bash scripts/verify-3042.sh r2` | `tmp/wt-3042-red` @ `c1082193f`，同一 `-run` 选择器 | linux + go1.25.0（`GOTOOLCHAIN=go1.25.0`） | `OLD_FIXTURE_EXIT=1`、`OLD_TYPE_MSGS=0`、`OLD_FALLBACK_ROWS=72`、`NEW_FIXTURE_EXIT=0`、`NEW_TYPE_MSGS=72`、`NEW_FIELD_MATCH=72`、`ONLY_TEST_FILE_CHANGED=1` | R2（`docs/evidence/3042/R2-red-green.txt`） |
| B1+B2 包级不回归 | `backend/bindmsg/bindmsg_3030_test.go` | `bash scripts/verify-3042.sh r3` | 修后 HEAD，`-run '^Test' -count=1 -v` | linux + go1.25.0（`GOTOOLCHAIN=go1.25.0`） | `PKG_TESTS_EXECUTED=19`、`PKG_TESTS_PASSED=19`、`PKG_TESTS_FAILED=0` | R3（`docs/evidence/3042/R3-package-regression.txt`） |
| #3030 R1 契约在修后重新可复现（台账不写） | `scripts/verify-3042.sh` | `bash scripts/verify-3042.sh r4` | `OUT_DIR=tmp/ledger-3042` 重跑 #3030 R1 生成器 | bash + linux | `LEGACY_R1_RC=0`、`LEGACY_TYPE_MSGS=72`、`LEGACY_LABELS_3030=72`、`LEGACY_ARTIFACT_UNTOUCHED=1` | R4（`docs/evidence/3042/R4-legacy-contract.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3042.sh r1 > docs/evidence/3042/R1-type-face.txt` | `docs/evidence/3042/R1-type-face.txt` | exit 0；首行 provenance；含 `TEST_EXIT=0`、`LABELS_3030=72`、`TYPE_MSGS=72`、`FIELD_MATCH=72`、`DUAL_SPELLING_OK=72`、`LABEL_ASCII_LEAK=0`、`MAP_SHAPED_FALLBACK=1`、`UNKNOWN_FALLBACK=1`、`# bindmsg TESTS_PASSED=1`；末行 `RESULT: PASS` | 9 token 全为期望值 | 夹具退回 map 形 → `FIELD_MATCH=0` 且 `TYPE_MSGS=0` 判红；删掉 72 行中任一行 → `LABELS_3030<72` 判红；回退政策被改成点名 → `MAP_SHAPED_FALLBACK=0` 判红 | dev |
| R2 | `bash scripts/verify-3042.sh r2 > docs/evidence/3042/R2-red-green.txt` | `docs/evidence/3042/R2-red-green.txt` | exit 0；首行 provenance；含 `WAVE_COMMIT=c1082193`、`OLD_FIXTURE_EXIT=1`、`OLD_TYPE_MSGS=0`、`OLD_FALLBACK_ROWS=72`、`NEW_FIXTURE_EXIT=0`、`NEW_TYPE_MSGS=72`、`NEW_FIELD_MATCH=72`、`ONLY_TEST_FILE_CHANGED=1`；末行 `RESULT: PASS` | 8 token 全为期望值 | 旧夹具在新树上也绿 → `OLD_FIXTURE_EXIT=0` 判红（说明红因不在夹具）；红绿两次还改了别的文件 → `ONLY_TEST_FILE_CHANGED=0` 判红；新夹具在同码上仍红 → `NEW_FIXTURE_EXIT=1` 判红 | dev |
| R3 | `bash scripts/verify-3042.sh r3 > docs/evidence/3042/R3-package-regression.txt` | `docs/evidence/3042/R3-package-regression.txt` | exit 0；首行 provenance；含 `PKG_TESTS_EXECUTED=19`、`PKG_TESTS_PASSED=19`、`PKG_TESTS_FAILED=0`；末行 `RESULT: PASS` | 3 token 全为期望值 | 包内其他用例被改坏 → `PKG_TESTS_PASSED<19` 或 `PKG_TESTS_FAILED>0` 判红；选择器零匹配 → 守卫 `TESTS_EXECUTED=0` 判红 | dev |
| R4 | `bash scripts/verify-3042.sh r4 > docs/evidence/3042/R4-legacy-contract.txt` | `docs/evidence/3042/R4-legacy-contract.txt` | exit 0；首行 provenance；含 `LEGACY_R1_RC=0`、`LEGACY_TYPE_MSGS=72`、`LEGACY_LABELS_3030=72`、`LEGACY_ARTIFACT_UNTOUCHED=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | #3030 契约在修后仍红 → `LEGACY_R1_RC≠0` 判红；改了 #3030 台账文件 → `LEGACY_ARTIFACT_UNTOUCHED=0` 判红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 72 行 §2.1 表（`bind3030Rows`）+ 每行 `reflect.StructOf` 单字段探针 + `{"<field>":123}` 错误类型载荷（`GOTOOLCHAIN=go1.25.0`） | `bash scripts/verify-3042.sh r1`（真跑 `go test ./bindmsg`） | `docs/evidence/3042/R1-type-face.txt` | `LABELS_3030=72`、`TYPE_MSGS=72`、`FIELD_MATCH=72`、`DUAL_SPELLING_OK=72`、`LABEL_ASCII_LEAK=0`、`MAP_SHAPED_FALLBACK=1`、`UNKNOWN_FALLBACK=1`、守卫 `TESTS_EXECUTED=1`/`TESTS_PASSED=1`、`TEST_EXIT=0`、`RESULT: PASS` | map 形夹具 → `FIELD_MATCH=0`；删表行 → `LABELS_3030≠72`；`Message` 对空 `Field` 也点名 → `MAP_SHAPED_FALLBACK=0` |
| R2 | 波次 commit `c1082193f` 的提交态测试（旧夹具）与新夹具，二者仅差 `backend/bindmsg/bindmsg_3030_test.go` 一个文件（`GOTOOLCHAIN=go1.25.0`；1.27 上旧夹具已绿，不可作红样） | `bash scripts/verify-3042.sh r2`（`git worktree add --detach`） | `docs/evidence/3042/R2-red-green.txt` | `OLD_TYPE_MSGS=0`、`OLD_FALLBACK_ROWS=72`、`OLD_FIXTURE_EXIT=1`；`NEW_TYPE_MSGS=72`、`NEW_FIELD_MATCH=72`、`NEW_FIXTURE_EXIT=0`；`ONLY_TEST_FILE_CHANGED=1`；`RESULT: PASS` | 旧夹具在新树上也绿 → FAIL；红绿两次改动其它文件 → FAIL；新夹具仍红 → FAIL |
| R3 | `backend/bindmsg` 全包 19 个用例（含 #2603/#2604/#2605/#2608/#2883/#3028） | `bash scripts/verify-3042.sh r3` | `docs/evidence/3042/R3-package-regression.txt` | `PKG_TESTS_EXECUTED=19`、`PKG_TESTS_PASSED=19`、`PKG_TESTS_FAILED=0`、`RESULT: PASS` | 任一既有用例被改坏 → FAIL；死选择器 → 守卫 FAIL |
| R4 | #3030 R1 生成器（`scripts/verify-3030.sh r1`，断言一个字不改）+ `OUT_DIR=tmp/ledger-3042` + `GOTOOLCHAIN=go1.25.0` | `bash scripts/verify-3042.sh r4` | `docs/evidence/3042/R4-legacy-contract.txt` | `LEGACY_R1_RC=0`、`LEGACY_TYPE_MSGS=72`、`LEGACY_LABELS_3030=72`、`LEGACY_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS` | 修前树跑同一生成器 → `LEGACY_R1_RC=1`（红样）；改动 `docs/evidence/3030/*` → `LEGACY_ARTIFACT_UNTOUCHED=0` |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，第二行 `GENERATED_AT_HEAD=<sha>`。
- **title/section order**：provenance → 计数 token → `TEST_EXIT`/`*_EXIT` → `RESULT: PASS|FAIL`。
- **ID set**：R1 = 9 个 token（见合同）；R2 = 8；R3 = 3；R4 = 4；**不得增删**。
- **language**：token 名全大写英文；取值只允许整数或 `0|1`。
- **derived values**：`OLD_FALLBACK_ROWS` 由红样日志中 `type message = "参数不合法，请检查后重试"` 的行数实测（期望 72），不写死；`PKG_TESTS_*` 来自 `go-test-guard.sh` 的计数，不手填。
- **semantic rubric（R2，评审角色 = Auditor）**：红绿必须**指向夹具**——同一 commit、同一选择器，只换夹具文件；若红因来自代码差异（`ONLY_TEST_FILE_CHANGED=0`）则本条不成立。
- **negative**：见 G0 各行 negative 列；负例结果必须写进 `docs/evidence/3042/evidence.json` 的 `negative_result`。

## Artifact Provenance

- 每份 artifact 首行为 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，由 `scripts/verify-3042.sh` 计算（`FIX_REF` 可覆盖，`git merge-base --is-ancestor` 校验必须是 HEAD 祖先）。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$ （例：`1.0.347e8fd12`），并写 `commit` / `dirty:false` / `plan_sha256` / `tooling_commit`。
- **工具链记录（Rev 2）**：每份 artifact 的 provenance 注释行追加 `# toolchain=go1.25.0`（注释，不新增 token，保持 ID 集不变）。
- artifact 清单（逐项必须出现在 `### Files`）：
  - `docs/evidence/3042/R1-type-face.txt` — token：`TEST_EXIT=0`、`LABELS_3030=72`、`TYPE_MSGS=72`、`FIELD_MATCH=72`、`DUAL_SPELLING_OK=72`、`LABEL_ASCII_LEAK=0`、`MAP_SHAPED_FALLBACK=1`、`UNKNOWN_FALLBACK=1`、`RESULT: PASS`
  - `docs/evidence/3042/R2-red-green.txt` — token：`OLD_FIXTURE_EXIT=1`、`OLD_TYPE_MSGS=0`、`OLD_FALLBACK_ROWS=72`、`NEW_FIXTURE_EXIT=0`、`NEW_TYPE_MSGS=72`、`NEW_FIELD_MATCH=72`、`ONLY_TEST_FILE_CHANGED=1`、`RESULT: PASS`
  - `docs/evidence/3042/R3-package-regression.txt` — token：`PKG_TESTS_EXECUTED=19`、`PKG_TESTS_PASSED=19`、`PKG_TESTS_FAILED=0`、`RESULT: PASS`
  - `docs/evidence/3042/R4-legacy-contract.txt` — token：`LEGACY_R1_RC=0`、`LEGACY_TYPE_MSGS=72`、`LEGACY_LABELS_3030=72`、`LEGACY_ARTIFACT_UNTOUCHED=1`、`RESULT: PASS`

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 波次 `TestFieldLabel3030` 72 行类型面全红 | `go test ./bindmsg`（gate wave @ `c1082193f`，`GOTOOLCHAIN=go1.25.0`） | 夹具解到 `map[string]int`，在 ≤go1.25 上 `UnmarshalTypeError.Field` 为空（≥1.27 已填） | 用例只断言最终文案，不断言夹具产出的 `Field` | 其它「合成错误替代生产入口」的单测 | 测试夹具层（`bindmsg_3030_test.go`） | 旧夹具 `TYPE_MSGS=0` → 新夹具 `72`（R2 同码换夹具） | 新增 `FIELD_MATCH=72` 自证；夹具必须复刻生产形状 |
| 用户面并未出错却被判红 | 单测红、真实入口绿 | 缺陷在夹具不在产品（`bindmsg.go` 表已齐） | 无「单测/生产入口一致性」交叉校验 | handler 面单测 | 无需改产品层（D2） | R2 波次 commit 上 handler 面不受影响；R1 单测归绿 | 计划要求同码换夹具隔离红因 |
| #3030 的 `R1-label-table.txt:79` 声称 `TYPE_MSGS=72` | 事后重跑同一生成器 | 台账取自不可复现的运行（提交树产不出 72） | 证据生成后没有再跑一次自证 | 其它 Issue 的 `*_MSGS=` 计数 token | 台账口径（本单用 R4 复现，不改文件） | 修前 `LEGACY_R1_RC=1` → 修后 `=0`（R4） | 证据必须在 fix commit 之后重跑；R4 提供对照 |
| `R3-red-green.txt:11` 声称 `GREEN_BINDMSG_EXIT=0` | 同上 | 同上（旧夹具不可能绿） | 红绿产物的「绿」分支未被复跑 | 其它 red-green 证据 | 台账口径（不写文件，D4） | R2 的 `NEW_FIXTURE_EXIT=0` 是同一路径的可复现版本 | red-green 的绿分支必须能在提交树上重放 |
| 空 `Field` 的类型错误文案无覆盖 | 客户端发错 JSON 类型但解码目标是 map | `render` 对空 `Field` 走兜底（设计如此） | 无负例锁定该分支 | 其它 fallback 分支（syntax / unknown） | 单测负例（`MAP_SHAPED_FALLBACK`） | 新增负例：仍 `FallbackMessage`、不点名 | 政策类分支都要有负例 |
| 称呼表可能被误删/误改而无人发现 | 有人清理「未使用」键 | 72 行只在单测里被引用 | 全表 ASCII 扫描已有但无计数断言 | #3028 的 11 行 | 既有断言（保持不变） | `LABELS_3030=72` / `LABEL_ASCII_LEAK=0` | 计数 + ASCII 扫描双断言（F5） |
| 夹具退化后再次「绿而不证明」 | 未来有人把结构体探针改回 map/或换 target 类型 | 夹具形状未与被测分支绑定 | `FIELD_MATCH` 缺失 | #3028 同类夹具 | 夹具自证（B2） | 负例：退回 map → `FIELD_MATCH=0` | 每个「真实错误」夹具都回传被断言的关键字段 |
| 工具链升级后同一份夹具静默翻转（1.25 红 → 1.27 绿） | 宿主 `go` 版本变化 | 计划未钉 toolchain，把标准库行为差异当成产品断言 | 证据未记录 toolchain | `scripts/verify-*.sh` 全部 `go test` | 证据脚本层（`GOTOOLCHAIN=go1.25.0` + fail-closed） | 1.25 复现红样、1.27 反例登记 | 计划平台列显式钉定；平台变更 = 计划变更（D7） |
| 包内其它用例被本次改动带红 | 改共享 helper / 导入 | 夹具与包内共享符号耦合 | 包级回归未在合同里 | `snakeToCamel`/`hasASCIILetter` 共享 helper | 测试层 | R3 `PKG_TESTS_EXECUTED=19` / `PASSED=19` | 包级 `-run '^Test'` 回归行 |

## Core Update

无。本单不触碰 `AGENTS.md` §Core Documents 列出的 `docs/spec/features.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/permissions.md`、`docs/ops/account-lifecycle.md` 等文件：只改一个测试夹具与证据脚本，产品行为（称呼表、fallback 政策、错误码）零变化。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 只改 `backend/bindmsg/bindmsg_3030_test.go` + 本单证据脚本/产物 | Architect | 本计划接受即锁定 | 越界改 `bindmsg.go` / handler / 其它包 → P6 changed-files FAIL + 审计 REJECT |
| D2 称呼表（72 行）与 `render` 渲染逻辑**逐字不变** | Architect | 本计划接受即锁定 | 改产品代码 = 用实现迁就测试 → REJECT |
| D3 空 `Field` 的类型错误仍走 `FallbackMessage`（不点名） | Architect | 本计划接受即锁定 | 为让 map 夹具变绿而改 `render` → `MAP_SHAPED_FALLBACK=0` FAIL |
| D4 **不修改** `docs/evidence/3030/*` 台账文件；台账不一致由 R4 在 `tmp/` 复现并记录 | Architect | 本计划接受即锁定 | 改他人台账 → `LEGACY_ARTIFACT_UNTOUCHED=0` FAIL（避免「改证据迁就实现」） |
| D5 既有断言 `LABELS_3030` / `LABEL_ASCII_LEAK` / `DUAL_SPELLING_OK` / `UNKNOWN_FALLBACK` 语义与取值不变 | Architect | 本计划接受即锁定 | 重写历史断言 = 掩盖回归 → REJECT |
| D6 门禁范围 = local（定向 `go test ./bindmsg -run`），全量由 Gate-Board #2450 波次承担 | Architect | 本计划接受即锁定 | 本地跑全量 → P20 `E_LOCAL_FULL_SUITE` FAIL |
| D7（Rev 2）平台钉定 `GOTOOLCHAIN=go1.25.0`；取不到即 `INFRA:TOOLCHAIN_UNAVAILABLE` fail-closed | Architect | 本计划接受即锁定 | 回退宿主默认 toolchain 冒充红样 → R2 红腿可能假绿 → REJECT；**gate 主机升级到 ≥1.26 时必须先改本计划**（平台变更 = 计划变更） |
| D8（Rev 2）`MAP_SHAPED_FALLBACK` 改为显式构造空 `Field` 错误，工具链无关 | Architect | 本计划接受即锁定 | 继续依赖 map 解码行为 → 1.27 上 `MAP_SHAPED_FALLBACK=0` FAIL |

## Out of Scope

- 不改 `backend/bindmsg/bindmsg.go`（称呼表/render/fallback 政策）；不改任何 `backend/handlers/**`。
- 不改 #3030 的 `docs/evidence/3030/*`（含 `plan.md`、`evidence.json`、`R1`/`R3`）——台账不一致只做**机器复现**（R4），不做改写。
- 不新增称呼、不扩 72 行表、不动 `bindFieldLabelsScoped`。
- 其它包的「合成错误代替生产入口」审计不在本单展开（如后续需要，另立 Issue）。
- 全量 `go test ./...` / `npm build` / weapp 构建不在本地执行（Gate-Board #2450 波次）。

## Dependencies

无。本单不依赖其它 Issue；`origin/develop` @ `c1082193f` 即波次 commit，可直接作为红样基线。

### Files

- `backend/bindmsg/bindmsg_3030_test.go`
- `scripts/verify-3042.sh`
- `docs/evidence/3042/plan.md`
- `docs/evidence/3042/R1-type-face.txt`
- `docs/evidence/3042/R2-red-green.txt`
- `docs/evidence/3042/R3-package-regression.txt`
- `docs/evidence/3042/R4-legacy-contract.txt`
- `docs/evidence/3042/evidence.json`
- `docs/evidence/3042/work-summary.md`
- `docs/evidence/3042/changed-files.txt`
- `docs/evidence/3042/pre-ready-3042.json`

### Workload

- Size: M
- Basis: 1 个测试文件（夹具改写 + 2 条新断言）+ 1 个证据脚本 + 4 条证据行 + 11 个文件（含证据/计划快照）；无 migration、无 API/DB、无跨仓依赖
- Confidence: high

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3042.sh r1` / `r2` / `r3` / `r4`（均为分钟级：单包 `go test` + 一个 detached worktree）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3042 --summary-file docs/evidence/3042/work-summary.md --changed-files docs/evidence/3042/changed-files.txt --evidence-file docs/evidence/3042/evidence.json --report docs/evidence/3042/pre-ready-3042.json`
- 全量：由 Gate-Board #2450 波次重跑 `go test ./...` 承担（本单不本地跑全量）。

*Model: DeepSeek V4.1 Flash 1017*



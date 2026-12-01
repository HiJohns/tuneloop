## Accepted Plan — #2749 #2743 验证侧补强：R3 产物口径自解释 + `--iam-orphan-orgs` CLI 端到端（含退出码）

### 0. 结论与范围

本单**不改业务行为**，只做两件「验证侧」补强（来源 #2743 独立 review 的两条 NOTES）：

1. **证据可读性**：`scripts/verify-2743.sh` 的 `r3` 段当前把 `grep 'DeleteOrganizationWithToken('` 的原始命中
   直接打印在 `DIRECT_USER_TOKEN_DELETES:` 段头下（命中 1 行 = helper 自身
   `backend/handlers/iam_org_delete.go:53`），而计分 token `USER_TOKEN_DIRECT_DELETES=0` 只统计 helper **之外**
   的 handler（脚本内 `other_handlers` 过滤）。产物上「打印 1 行 + 计分 0」自相矛盾，读者/审计极易误判为缺陷。
   同一类歧义还有 `HELPER_USES:` 段（打印 3 行 = 定义行 + 2 个调用点，而 token `SITE_DELETE_HELPER_USES=2`）。
   **修法**：段头写明口径 + 把 helper 自身调用拆成独立段 `ALLOWED_HELPER_CALLS`（标注 `ALLOWED_HELPER=1`、
   不计分）+ `HELPER_USES` 段排除定义行；新增自解释 token（`ALLOWED_HELPER_DELETES=1`、
   `HELPER_USES_INCLUDES_DEF=0`），使「打印内容 ↔ 计分 token」逐行一致。
2. **CLI 端到端覆盖**：`--iam-orphan-orgs` 目前只有 `services.ComputeOrphanOrgs` 纯函数单测 +
   `main.go` 的**字符串**接线断言（`CLI_FLAG_WIRED`），从生产入口到 stdout 与退出码的全链路无动态覆盖
   （分页 / 空结果 / 上游 5xx / 传输失败到退出码的映射都只是间接）。**修法**：把 CLI 的退出码契约从
   `main.go` 内联分支抽成**单一被测函数** `services.RunIAMOrphanOrgCLI`（`main.go` 只做 `rc → os.Exit`），
   再补 4 个场景 / 5 条用例的 fake IAM（httptest，不连真实 IAM）端到端，断言 **stdout 逐字内容 + 退出码**。

**明确不做**：不改 `ComputeOrphanOrgs` 判据、不改 CLI 输出格式/文案、不改报告的数据来源（sites ∪ merchants）、
不改 `docs/spec/api/api.md`（无 API 契约变化）、不连真实 IAM/预生产库、不改 #2743 的冻结产物。

### 1. Input Truth & Tool Preflight

- **Source of truth（被测行为）**：仓库代码。`backend/services/iam_orphan_orgs.go`（判据与打印）、
  `backend/services/iam_client.go::listOrganizations`（`page_size=1000`、`page=1..100`、
  短页或累计 ≥ total 即停）、`backend/main.go:1051-1058`（`--iam-orphan-orgs` 分支与 `os.Exit(1)`）。
- **Issue 正文的路径偏差（已核对）**：正文提到 `backend/handlers/iam_orphan_orgs.go`，实际**不存在**；
  IAM 孤儿相关 handler 是 `backend/handlers/iam_orphan.go`（`/api/admin/iam-orphans`，与本单 CLI 无关）。
  本单不触碰该 handler，正文偏差不改计划范围。
- **输出契约（现有，不得改）**：每行 `ORPHAN_ORG: id=<id> name=<name>`，末行 `ORPHAN_ORG: <count>`；
  失败时 `main.go` 打印 `FATAL: IAM orphan organization report failed: <err>` 并 exit 1。本单把这条
  退出码契约平移进 `services.RunIAMOrphanOrgCLI`，**文案与退出码逐字不变**。
- **证据执行器（现状）**：`scripts/verify-2743.sh` 只接受单个 `$1` 行号，且 `ISSUE=2743` 硬编码
  （provenance 用 `git log --grep="^fix(issue-2743)"` 定位，`EDIR=docs/evidence/2743`）。
  本单必须让它支持 `--issue N` 与多行参数，否则 #2749 的产物 provenance 会指向 #2743 的 fix commit
  （P14 `evidence-artifacts.sh` 要求 artifact 的 commit 与 `docs/evidence/<N>/evidence.json` 的 commit 一致）。
- **差异核对（口径）**：`DIRECT_USER_TOKEN_DELETES` 的**计分口径不变**（helper 之外为 0），变的只是
  「打印分段 + 段头注释 + 新增自解释 token」；`NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、
  `SITE_DELETE_HELPER_USES=2`、`USER_TOKEN_DIRECT_DELETES=0` 四个既有 token **值不变**。
- **损坏输入拒绝规则**：fake IAM 的 `is_active` / `is_primary` 缺省为 false（Go bool 零值）→ 夹具必须显式写
  `"is_active": true`，否则「期望 2 行」会假红；scratch schema 建表失败、DB 不可达、fake server 未命中路径
  → 测试 `t.Fatalf`/`t.Skipf`（skip 会让 token 缺失，执行器 `token_is` 直接 FAIL，**不会**变成假绿）。
- **Tool Preflight（盲区登记）**：
  - 真实 IAM 的边角行为（例如 IAM 忽略 `page` 参数、`page_size` 被改写）无法在 stub 里复现 →
    stub 严格按 `iam_client.go` 的读取字段构造响应，并在用例里**记录请求过的 page 序列**作为断言；
  - 15s 客户端超时不做真实等待（会让证据跑 15s）：用「服务已关闭 → 连接不可达」代表**传输类失败**，
    与 5xx 分别断言；
  - scratch schema 需要本地 Postgres（`POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB`）；
    执行器显式导出 `TUNELOOP_TEST_DB=tuneloop_test_local`；
  - 证据执行器不打印任何裸 `go test` 命令行（只输出 `TOKEN=VALUE`），避免 P20 误判本地全量。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `backend/services/iam_orphan_orgs_2743_test.go:128` | `reportCalled := strings.Contains(src, "RunIAMOrphanOrgReport(db)")` | `reportCalled := strings.Contains(src, "services.RunIAMOrphanOrgCLI(db, os.Stdout)")` | CLI 退出码契约从 `main.go` 分支移入被测函数（本单 R4）；flag 仍必须接线，token `CLI_FLAG_WIRED=1` 保持不变 |
| `backend/services/iam_orphan_orgs_2743_test.go:135` | 失败文案 `…必须定义并接线到 RunIAMOrphanOrgReport` | 文案改为 `…必须定义并接线到 RunIAMOrphanOrgCLI`（断言值不变，仍要求 `wired=1`） | 同上，仅函数名 |
| `backend/services/iam_orphan_orgs.go:77-83` | `func RunIAMOrphanOrgReport(db *gorm.DB) error`（写 `os.Stdout`，无被测退出码） | 拆为 `RunIAMOrphanOrgReportTo(w io.Writer, db *gorm.DB) error`（报告体）+ `RunIAMOrphanOrgCLI(db *gorm.DB, w io.Writer) int`（退出码契约）；**不再保留** `RunIAMOrphanOrgReport`（仓库内唯一消费者是 `main.go`，删掉避免死代码） | 可测性：不重定向 `os.Stdout` 也能断言 stdout 与退出码 |
| `backend/main.go:1051-1058` | `if err := services.RunIAMOrphanOrgReport(db); err != nil { fmt.Printf("FATAL…"); os.Exit(1) }` | `if rc := services.RunIAMOrphanOrgCLI(db, os.Stdout); rc != 0 { os.Exit(rc) }`（成功路径仍 `return`） | 输出流、文案、退出码逐字不变；映射单点化后可被 R4 动态断言 |

**合计翻转既有断言：1 处**（`iam_orphan_orgs_2743_test.go` 的接线字符串 + 同处失败文案）；其余行为保持。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 `backend/services/iam_orphan_orgs.go` —— 输出写者 + 退出码契约单点

```go
// RunIAMOrphanOrgReportTo 打印 IAM 孤儿组织清单到 w（只读，无任何写路径）。
// 输出格式与 --site-name-drift 同构：
//
//	ORPHAN_ORG: id=<id> name=<name>
//	ORPHAN_ORG: <count>
func RunIAMOrphanOrgReportTo(w io.Writer, db *gorm.DB) error

// RunIAMOrphanOrgCLI 是 `--iam-orphan-orgs` 的退出码契约（main.go 唯一消费者）：
// 成功 → 0；失败 → 向 w 打印与 #2743 逐字一致的 FATAL 行并返回 1（禁止静默成功）。
func RunIAMOrphanOrgCLI(db *gorm.DB, w io.Writer) int
```

- 报告主体逻辑（sites/merchants 引用集合、`org_id::text <> ''` 过滤、`NewIAMClient().ListOrganizations()`、
  `ComputeOrphanOrgs`、逐行 `fmt.Fprintf(w, ...)`）**逐字迁移**，不改判据、不改排序、不改文案。
- 保留只读不变量：文件中不得出现 `DeleteOrganization` / `UpdateOrganization` / `Exec(` / `Save(` / `Create(`
  （既有 `TestOrphanOrgCLIFlagWired_2743` 会静态核验）。
- **验证**：R4 的 5 条 E2E 用例（正常/分页/空/5xx/传输失败）经 `RunIAMOrphanOrgCLI` 断言 stdout 与退出码。

#### 3.2 `backend/main.go` —— 只做 `rc → os.Exit`

```go
	if *iamOrphanOrgs {
		if rc := services.RunIAMOrphanOrgCLI(db, os.Stdout); rc != 0 {
			os.Exit(rc)
		}
		return
	}
```

- **验证**：`TestOrphanOrgCLIFlagWired_2743`（静态接线，`CLI_FLAG_WIRED=1`）+ R5 编译。

#### 3.3 `backend/services/iam_orphan_orgs_cli_2749_test.go` —— fake IAM 端到端（4 场景 / 5 用例）

公共夹具（同文件内，包 `services`）：

- `openOrphanScratch2749(t)`：按 `POSTGRES_HOST/PORT/USER/PASSWORD` + `TUNELOOP_TEST_DB`
  连接测试库 → `CREATE SCHEMA orphan2749_<8hex>` → 以 `search_path` 句柄 `AutoMigrate(&models.Site{}, &models.Merchant{})`
  → `t.Cleanup` 关连接池并 `DROP SCHEMA … CASCADE`（schema 唯一，包内/跨包均不互相污染；不用 `TRUNCATE` 共享表）。
  连接/建库不可用 → `t.Skipf`（skip ⇒ token 缺失 ⇒ 执行器 FAIL，不产生假绿）。
- `fakeIAM2749(t, opts)`：`httptest.NewServer` 提供 `/api/v1/auth/token`、`/api/v1/namespaces/<ns>`、
  `/api/v1/organizations`；`services.SetIAMInternalURLForTesting(srv.URL)` + `t.Cleanup` 复位；
  `t.Setenv("IAM_NAMESPACE", "test-ns-2749")`。记录每次 `/organizations` 的 `page` 与 `page_size`。

用例（全部经 `RunIAMOrphanOrgCLI(db, &buf)`，即生产入口）：

1. `TestOrphanOrgCLI2749_Normal`：IAM 侧 6 个组织（2 个 active 未引用、1 个被 `sites.org_id` 引用、
   1 个被 `merchants.org_id` 引用、1 个 `is_active=false`、1 个 `is_primary=true`）；本地 seed 1 网点 + 1 商户。
   期望 stdout **逐字**：2 行 `ORPHAN_ORG: id=… name=…`（按 `(name,id)` 升序）+ 末行 `ORPHAN_ORG: 2`；
   退出码 0。token：`E2E_NORMAL_EXIT=0`、`E2E_NORMAL_ROWS=2`、`E2E_NORMAL_ORDER=1`、`E2E_NORMAL_EXCLUDED=1`。
2. `TestOrphanOrgCLI2749_Pagination`：IAM 侧 `1000 + 1` 个 active 未引用组织（`page_size` 读自请求参数，
   首页满页、次页短页），断言请求页序列 `["1","2"]`、末行 `ORPHAN_ORG: 1001`、首/末行 id 正确、退出码 0。
   token：`E2E_PAGE_REQUESTS=2`、`E2E_PAGE_TOTAL=1001`、`E2E_PAGE_EXIT=0`。
3. `TestOrphanOrgCLI2749_Empty`：IAM 返回 `organizations: []`、`total: 0`；期望 stdout **恰好一行**
   `ORPHAN_ORG: 0`、退出码 0。token：`E2E_EMPTY_EXIT=0`、`E2E_EMPTY_COUNT_LINES=1`。
4. `TestOrphanOrgCLI2749_UpstreamFailure`（两条子场景，共记 5 个 case）：
   4a `/organizations` → 500：退出码 1、stdout 含 `FATAL: IAM orphan organization report failed:` 与
   `listOrganizations returned status 500`、**不含**任何 `ORPHAN_ORG:` 行；
   4b 服务在调用前 `Close()`（连接不可达 = 传输类失败，不做 15s 真实等待）：退出码 1、含
   `listOrganizations request failed`。
   token：`E2E_ERR_EXIT=1`、`E2E_ERR_5XX_EXPLICIT=1`、`E2E_ERR_TRANSPORT_EXPLICIT=1`、
   `E2E_ERR_NO_SILENT_SUCCESS=1`、`E2E_CASES=5`、`E2E_FAIL=0`。

#### 3.4 `backend/services/iam_orphan_orgs_2743_test.go` —— 接线断言随语义翻转

见 §2 第 1、2 行；token `CLI_FLAG_WIRED=1` 保留（反例：flag 定义或 `RunIAMOrphanOrgCLI` 接线缺失 → 0）。

#### 3.5 `scripts/verify-2743.sh` —— 参数化 + R3 自解释 + R4 扩面

- **参数化**：`ISSUE` 默认 2743，支持 `--issue N`（重算 `EDIR`/`COMMIT`/`SHORT`/`BUILD`，`COMMIT` 的
  `git log --grep` 用 `^fix(issue-$ISSUE)`，**移到参数解析之后计算**）；支持**多行**参数
  （`r3 r4` 依次执行，任一行失败 → 整体 exit 1，逐行打印 `r3: PASS`）；`export TUNNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_local}"`。
- **`row_r3` 自解释**：产物结构改为
  ```
  # R3 口径（自解释）：…
  SCANNED_FILES=<n>
  HELPER_DEFS:                                  ← 定义行（期望 1）
  HELPER_USES (excludes definition line):       ← 调用点（期望 2；不含定义行）
  ALLOWED_HELPER_CALLS (ALLOWED_HELPER=1；不计分): ← helper 自身唯一合法调用
  DIRECT_USER_TOKEN_DELETES (excludes backend/handlers/iam_org_delete.go): ← 计分段；空时打印 (none)
  NAMESPACED_DELETE_PATH / ORG_DELETE_HELPER_DEFS / SITE_DELETE_HELPER_USES /
  HELPER_USES_INCLUDES_DEF / ALLOWED_HELPER_DELETES / USER_TOKEN_DIRECT_DELETES / R3_OK
  ```
  既有四 token 值不变，新增 `HELPER_USES_INCLUDES_DEF=0`、`ALLOWED_HELPER_DELETES=1`（及段标签
  `ALLOWED_HELPER_CALLS`，避免与 token 同名行冲突）。
- **`row_r4` 扩面**：`-run` 正则加入 `TestOrphanOrgCLI2749_.*`，新增对 E2E token 的断言（见 §3.3）。
- **`row_r5`**：`gofmt -l` 文件清单加入 `backend/services/iam_orphan_orgs.go`、
  `backend/services/iam_orphan_orgs_cli_2749_test.go`、`backend/services/iam_orphan_orgs_2743_test.go`、`backend/main.go`。
- **验证**：R3/R4/R5 三行执行器产物（`docs/evidence/2749/`）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R3 删除入口唯一化的产物自解释（helper 自身 vs 计分） | `scripts/verify-2743.sh` | `bash scripts/verify-2743.sh --issue 2749 r3` | 干净工作树（HEAD 含 #2743 删除 helper） | 后端（静态结构扫描） | 四段各自注明口径：HELPER_DEFS 含定义行、HELPER_USES 排除定义行、ALLOWED_HELPER_CALLS 单列 helper 自身调用（ALLOWED_HELPER=1，不计分）、DIRECT_USER_TOKEN_DELETES 只列 helper 之外（空则 `(none)`）；token `NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、`SITE_DELETE_HELPER_USES=2`、`HELPER_USES_INCLUDES_DEF=0`、`ALLOWED_HELPER_DELETES=1`、`USER_TOKEN_DIRECT_DELETES=0` | R3 |
| R4 `--iam-orphan-orgs` CLI 端到端（正常/分页/空/上游失败） | `backend/services/iam_orphan_orgs.go`、`backend/services/iam_orphan_orgs_cli_2749_test.go`、`backend/services/iam_orphan_orgs_2743_test.go`、`backend/main.go` | `cd backend && go test ./services -run '^TestOrphanOrgCLI2749_' -count=1 -v` | fake IAM httptest（6 组织 / 1001 组织跨页 / 空 / 500 / 连接不可达）+ scratch PG schema（1 网点 + 1 商户引用行） | 后端 | `E2E_NORMAL_EXIT=0`、`E2E_NORMAL_ROWS=2`、`E2E_NORMAL_ORDER=1`、`E2E_NORMAL_EXCLUDED=1`、`E2E_PAGE_REQUESTS=2`、`E2E_PAGE_TOTAL=1001`、`E2E_PAGE_EXIT=0`、`E2E_EMPTY_EXIT=0`、`E2E_EMPTY_COUNT_LINES=1`、`E2E_ERR_EXIT=1`、`E2E_ERR_5XX_EXPLICIT=1`、`E2E_ERR_TRANSPORT_EXPLICIT=1`、`E2E_ERR_NO_SILENT_SUCCESS=1`、`E2E_CASES=5`、`E2E_FAIL=0`、`CLI_FLAG_WIRED=1` | R4 |
| R5 编译 / gofmt / 编译冒烟 | `backend/services/iam_orphan_orgs.go`、`backend/services/iam_orphan_orgs_cli_2749_test.go`、`backend/services/iam_orphan_orgs_2743_test.go`、`backend/main.go` | `bash scripts/verify-2743.sh --issue 2749 r5` | 修后干净工作树 | 后端 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R5_OK=1`（r5 同时复跑的 #2743 api.md 三项 token 为历史契约，仍为 1，非本单交付） | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R3 | 干净工作树；`backend/handlers/*.go` 142 个非测试文件；helper 定义 `iam_org_delete.go:39`、自身调用 `:53`、调用点 `site.go:226`/`site.go:922` | `scripts/verify-2743.sh --issue 2749 r3`（静态结构不变量扫描） | `docs/evidence/2749/R3-wiring.txt` | 首行 provenance `# build=1.0.<fix> # commit=<fix> # dirty=false`；段序固定 HELPER_DEFS → HELPER_USES → ALLOWED_HELPER_CALLS → DIRECT_USER_TOKEN_DELETES，四段各带口径注释；`HELPER_USES` 段行数 = 2（无 `func deleteIAMOrganization` 行）；`ALLOWED_HELPER_CALLS` 段恰 1 行含 `ALLOWED_HELPER=1`；`DIRECT_USER_TOKEN_DELETES` 段打印 `(none)` 且 token 为 0 | 删除 helper 自身调用的独立段（`ALLOWED_HELPER_DELETES` 不成立）、把 helper 调用混回计分段（`USER_TOKEN_DIRECT_DELETES` 非 0）、`HELPER_USES` 段仍含定义行（`HELPER_USES_INCLUDES_DEF` 不成立）→ FAIL |
| R4 | fake IAM：正常 6 组织（2 孤儿 + 2 已引用 + 1 inactive + 1 primary）/ 1001 组织两页 / 空 / 500 / 连接不可达；本地 scratch schema seed 1 `sites.org_id` + 1 `merchants.org_id` | `services.RunIAMOrphanOrgCLI`（`main.go --iam-orphan-orgs` 的唯一消费者） | `docs/evidence/2749/R4-orphan-report.txt` | 5 个 token 组全为期望值（见矩阵 R4）；stdout 逐字断言：正常 2 行按 `(name,id)` 升序 + `ORPHAN_ORG: 2`；分页请求页恰为 `1,2` 且末行 `ORPHAN_ORG: 1001`；空路径 stdout 恰 1 行；失败路径 exit 1 且含明确文案、无 `ORPHAN_ORG:` 行 | 上游 500 仍返回 0 或打印 `ORPHAN_ORG: 0`（静默成功，`E2E_ERR_EXIT` 不成立）；分页只请求 1 页（`E2E_PAGE_REQUESTS` 非 2、`E2E_PAGE_TOTAL` 非 1001）；inactive/primary 被列入（`E2E_NORMAL_ROWS` 非 2）；CLI 未接线（`CLI_FLAG_WIRED` 不成立）→ FAIL |
| R5 | 修后干净工作树（4 个改动 Go 文件 + 新测试文件） | `scripts/verify-2743.sh --issue 2749 r5`（`go build ./...` + `gofmt -l` + 编译冒烟 `go test ./... -run '^$'`） | `docs/evidence/2749/R5-build-docs.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R5_OK=1`；gofmt 清单覆盖 4 个改动文件 | `go build ./...` 非 0、任一文件 gofmt 有差异（`GOFMT_DIFF>0`）、编译冒烟非 0 → FAIL |

### Assertions（G0 通用口径）

- **headers**：三份 artifact 首行 `# build=1.0.<7 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须是本单
  `fix(issue-2749)` 提交；`evidence.json` 的 `build/commit/dirty` 与三份 artifact 完全一致（P14）。
- **title/section order**：`R3-wiring.txt` 段序固定（HELPER_DEFS → HELPER_USES → ALLOWED_HELPER_CALLS →
  DIRECT_USER_TOKEN_DELETES → token 块），段序错位即读者口径失效 → FAIL。
- **row count**：`R4-orphan-report.txt` 的 `E2E_*` token 行数 = 14（4+3+2+5）；`R3-wiring.txt` 的 token 行数 = 8。
- **ID set**：正常场景 stdout 的 id 集合精确等于夹具中 2 个未引用 active 组织；分页场景首/末 id 精确为 `org-0000` / `org-1000`。
- **language**：token 名全大写英文；断言值只允许 `0/1/<整数>`；stdout 文案固定为 `ORPHAN_ORG:` / `FATAL:` 前缀。
- **derived values**：`E2E_PAGE_TOTAL` 必须等于 `iamOrgListPageSize+1`（1001），`E2E_NORMAL_ROWS` 必须等于 2。
- **provenance**：artifact 的 `# commit` / `# build` / `# dirty=false` 与 `evidence.json` 逐字一致且可解析。
- **negative**：见 G0 各行 negative 列；每条都在计划中以 token 形式固定（不得只写在散文里）。

## Input Truth & Tool Preflight（执行前检查）

| 检查 | 命令 | 通过条件 |
|------|------|----------|
| 输出契约基线 | `sed -n '77,129p' backend/services/iam_orphan_orgs.go` | 打印格式/排序/判据在改造前记录，改造后逐字对比 |
| CLI 唯一消费者 | `grep -rn "RunIAMOrphanOrgReport" --include=*.go backend` | 命中仅 `main.go` + 2743 测试 + 定义处（删旧函数后为 0） |
| 分页契约 | `grep -n "iamOrgListPageSize\|iamOrgListMaxPages" backend/services/iam_client.go` | `1000` / `100`，用于分页夹具数值 |
| 测试库可用 | `PGPASSWORD=$POSTGRES_PASSWORD psql -h $POSTGRES_HOST -p $POSTGRES_PORT -U $POSTGRES_USER -d $TUNELOOP_TEST_DB -c 'select 1'` | 返回 1（不可用 → 执行器会因 token 缺失 FAIL，不假绿） |
| 执行器参数化 | `bash scripts/verify-2743.sh --issue 2749 r3` | 产物落到 `docs/evidence/2749/`，provenance commit 为 2749 fix |
| P20 预检 | `grep -nE '^[^#]*go[[:space:]]+test([^\\n]*-run)?' docs/evidence/2749/*.txt` | 无「裸 `go test` 且无 `-run`」行（证据只输出 token） |

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 证据归属：R3/R4 产物重新生成到 `docs/evidence/2749/`（`--issue 2749`），#2743 的 `docs/evidence/2743/*` 保持冻结不改 | Architect | 本计划接受即锁定 | 若强行覆盖 2743 产物，provenance commit 会与 2743 evidence.json 不一致（P14 FAIL） |
| D2 CLI 退出码契约下沉到 `services.RunIAMOrphanOrgCLI`（`main.go` 只做 `rc → os.Exit`），文案/退出码/输出流逐字不变 | Architect | 本计划接受即锁定 | 若保留 `main.go` 内联映射，则「非 0 退出」只能静态断言 → R4 覆盖不成立，需回 Architect |
| D3 删除 `RunIAMOrphanOrgReport`（唯一消费者是 `main.go`），不保留无调用方的旧签名 | Architect | 本计划接受即锁定 | 保留会产生死代码（review §7.2a/§3.5 判定） |
| D4 传输类失败用「服务已关闭」代表，不真实等待 15s 超时 | Architect | 本计划接受即锁定 | 若要真实超时，证据执行时间 +15s，且 CI 抖动风险上升 |
| D5 全量回归不在本单行级执行（#2651）：本单只跑 `go build ./...` + 定向 E2E + 编译冒烟；全量由 develop 波次看板承担 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若 #2450 关闭/换波，`/work` 必须重新绑定看板后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |
| D6 scratch schema 隔离（`AutoMigrate(Site, Merchant)` + `DROP SCHEMA … CASCADE`），不使用 `testfixtures.SetupTestDB` 的共享表 TRUNCATE | Architect | 本计划接受即锁定 | 用共享 TRUNCATE 会与 `handlers` 包并行测试互相清表（跨包 flake），不得采用 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2749 --summary-file tmp/pre-ready-2749-summary.md --changed-files tmp/pre-ready-2749-changed.txt --evidence-file docs/evidence/2749/evidence.json --report docs/evidence/2749/pre-ready-2749.json`
- 行级验证：`bash scripts/verify-2743.sh --issue 2749 r3 r4 r5`（三行一次跑完，逐行 PASS/FAIL）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向 E2E + 编译冒烟在本单，全量由
  develop 波次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧：无（本单不改生产行为、不连真实 IAM/预生产库，无 `Ops-Followup` 待办）。

## Out of Scope

- `backend/handlers/iam_orphan.go`（`/api/admin/iam-orphans` 的 List/Purge HTTP 端点）与 `computeIAMOrphans`
  服务：本单只覆盖 `--iam-orphan-orgs` **CLI**，HTTP 端点已有 #2364/#2733/#2470 覆盖。
- `ComputeOrphanOrgs` 判据（`is_active` / `is_primary` / 引用集合）与其排序规则：判据不变，仅补 CLI 全链路。
- CLI 输出格式（文本 `ORPHAN_ORG:` 行）改为 JSON：会破坏既有消费者与 2743 契约，另立 Issue 才可议。
- #2743 已冻结的证据产物（`docs/evidence/2743/*`）与 `evidence.json`：不重生成、不改写（见 D1）。
- `--site-name-drift` 同等补强（`RunSiteNameDriftReport` 的端到端/退出码）：同类但独立，在本单收口时按
  §7.2a 判为「验收缺口（未观察到错误）」，不静默扩张；如需覆盖另立 Follow-up。
- 前端（PC/H5/weapp）与 `docs/spec/api/api.md`：零改动（无 API 契约变化）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R3 | `bash scripts/verify-2743.sh --issue 2749 r3` | `docs/evidence/2749/R3-wiring.txt` | exit 0 且含 `NAMESPACED_DELETE_PATH=0`、`ORG_DELETE_HELPER_DEFS=1`、`SITE_DELETE_HELPER_USES=2`、`HELPER_USES_INCLUDES_DEF=0`、`ALLOWED_HELPER_DELETES=1`、`USER_TOKEN_DIRECT_DELETES=0`、`R3_OK=1`；段标签 `HELPER_DEFS`/`HELPER_USES (excludes definition line)`/`ALLOWED_HELPER_CALLS`/`DIRECT_USER_TOKEN_DELETES (excludes backend/handlers/iam_org_delete.go)` 齐全且计分段空时打印 `(none)` | PASS（7 项 token 全为期望值 + 四段齐全） | helper 自身调用仍混在计分段（`USER_TOKEN_DIRECT_DELETES` 非 0）、缺 `ALLOWED_HELPER_CALLS` 段（`ALLOWED_HELPER_DELETES` 不成立）、`HELPER_USES` 段仍含定义行（`HELPER_USES_INCLUDES_DEF` 不成立）→ FAIL | dev |
| R4 | `bash scripts/verify-2743.sh --issue 2749 r4` | `docs/evidence/2749/R4-orphan-report.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`CLI_FLAG_WIRED=1`、`E2E_NORMAL_EXIT=0`、`E2E_NORMAL_ROWS=2`、`E2E_NORMAL_ORDER=1`、`E2E_NORMAL_EXCLUDED=1`、`E2E_PAGE_REQUESTS=2`、`E2E_PAGE_TOTAL=1001`、`E2E_PAGE_EXIT=0`、`E2E_EMPTY_EXIT=0`、`E2E_EMPTY_COUNT_LINES=1`、`E2E_ERR_EXIT=1`、`E2E_ERR_5XX_EXPLICIT=1`、`E2E_ERR_TRANSPORT_EXPLICIT=1`、`E2E_ERR_NO_SILENT_SUCCESS=1`、`E2E_CASES=5`、`E2E_FAIL=0`、`R4_OK=1` | PASS（18 项 token 全为期望值） | 上游 500 静默成功（`E2E_ERR_EXIT` 与 `E2E_ERR_NO_SILENT_SUCCESS` 不成立）、分页只取首页（`E2E_PAGE_REQUESTS` 非 2、`E2E_PAGE_TOTAL` 非 1001）、inactive/primary 被列入（`E2E_NORMAL_ROWS` 非 2）、CLI 未接线（`CLI_FLAG_WIRED` 不成立）→ FAIL | dev |
| R5 | `bash scripts/verify-2743.sh --issue 2749 r5` | `docs/evidence/2749/R5-build-docs.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R5_OK=1` | PASS（4 项 token 全为期望值） | 编译失败（`BUILD_EXIT` 非 0）、`gofmt -l` 非空（`GOFMT_DIFF>0`）、编译冒烟非 0 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/iam_orphan_orgs.go`
- `backend/services/iam_orphan_orgs_cli_2749_test.go`
- `backend/services/iam_orphan_orgs_2743_test.go`
- `backend/main.go`
- `scripts/verify-2743.sh`
- `docs/evidence/2749/plan.md`
- `docs/evidence/2749/R3-wiring.txt`
- `docs/evidence/2749/R4-orphan-report.txt`
- `docs/evidence/2749/R5-build-docs.txt`
- `docs/evidence/2749/evidence.json`
- `docs/evidence/2749/pre-ready-2749.json`

### Workload

- Size: M
- Basis: 4 个 Go 文件（1 个服务文件改造 + 1 个新 E2E 测试 + 1 个既有测试断言翻转 + `main.go` 3 行接线）+ 1 个证据执行器改造 + 3 个证据产物 + 1 份 evidence.json；无 migration、无 API 契约、无前端、无跨仓依赖
- Confidence: high（cli/分页/失败路径均在仓库内可读，fixture 数值来自 `iam_client.go` 常量；唯一外部条件是本地测试库）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2749/R3-wiring.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2749/R4-orphan-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2749/R5-build-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*


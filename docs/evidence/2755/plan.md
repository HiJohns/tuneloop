## Accepted Plan — #2755 [Follow-up of #2749] `--site-name-drift` 只读 CLI：生产入口 → stdout + 退出码端到端

> 来源：#2755（`status:todo` + `followup:acceptance`，fingerprint=`050530891a50`；原单 #2749 已 `status:done`，
> 其合入提交在 `origin/develop`（merge `e285e08b6`）；冻结合同锚点
> `sha256=4181babbbd52ec35906adc085dfed3424569ace32cc1f1b6b9fc404bf0d07aac`）。
>
> 本单只做**验证侧补强 + 等价可测性下沉**：把 `--site-name-drift` 的退出码契约从 `main.go` 内联分支
> 抽成单一被测函数（`services.RunSiteNameDriftCLI`），再补 fake IAM 端到端（正常 / 分页 / 空 / 上游 5xx /
> 传输中断）。**判据、排序、文案、退出码、输出流零变更**——与 #2749 对 `--iam-orphan-orgs` 的补强同构。

Tags: code:go

### 0. 缺口核对（代码为据，`origin/develop` `95bd91ce6`）

| # | 事实 | 依据 |
|---|------|------|
| 1 | `--site-name-drift` 的「err → FATAL + `os.Exit(1)`」映射仍内联在 `main.go`，生产入口无法在不重定向 `os.Stdout` 的前提下断言 stdout 与退出码 | `backend/main.go:1041-1048` |
| 2 | 报告体直接写 `os.Stdout`（`fmt.Printf`），无 writer 注入点；签名只返回 `error` | `backend/services/site_name_drift.go:113`（`RunSiteNameDriftReport(db *gorm.DB) error`），`:150-160` 四类 `fmt.Printf` |
| 3 | 既有漂移测试只有纯函数用例（6 条：3 条网点 + 3 条商户），无「生产入口 → stdout + 退出码」动态覆盖；且**没有任何测试断言 main.go 的接线串** | `backend/services/site_name_drift_2457_test.go:12,39,49`、`backend/services/merchant_name_drift_2459_test.go:13,40,50`；`grep -rn "RunSiteNameDriftReport" backend --include='*_test.go'` → 0 命中 |
| 4 | 证据执行器无漂移 CLI token：`scripts/verify-2743.sh` 的 r1–r7 只覆盖删除路径 + 孤儿 CLI；`scripts/verify-2457.sh` 的 r10 只跑 `^TestComputeSiteNameDrift_` | `scripts/verify-2743.sh`（row_r4 的 `E2E_*` token 全为 `ORPHAN_ORG`）、`scripts/verify-2457.sh`（`r10` → `R10-drift.txt`，仅 2 token `DRIFT_ROWS` / `DRIFT_ROWS_EMPTY`） |
| 5 | 同型先例已合入：`--iam-orphan-orgs` 的 CLI 契约下沉 + 5 条 E2E（正常/分页/空/500/传输中断），可逐条对齐形态 | `backend/services/iam_orphan_orgs.go:137-152`、`backend/services/iam_orphan_orgs_cli_2749_test.go` |
| 6 | 输出契约（冻结，不得改）：网点段 `DRIFT: site=<id> org=<id> local=%q iam=%q` 逐行 + `DRIFT: <count>`；商户段 `MERCHANT_DRIFT: merchant=<id> org=<id> local=%q iam=%q` + `MERCHANT_DRIFT: <count>`；失败 `FATAL: site name drift report failed: <err>` + exit 1 | `backend/services/site_name_drift.go:150-160`、`backend/main.go:1044` |
| 7 | 分页契约：`page_size=1000`、`page=1..100`、短页或累计 ≥ total 即停——分页失效会让「第 2 页组织的漂移」被**静默漏报**（假阴性），当前无证据覆盖 | `backend/services/iam_client.go:519-572` |

**结论**：缺口是「可执行验证」而非实现错误（`RunSiteNameDriftReport` 逐行核对与 #2457/#2459 冻结计划一致）。
本单补 1 条可测性下沉 + 5 条端到端用例 + 2 条证据行；不重开 #2457/#2459/#2749 的冻结合同。

### 1. 变更点

1. **`backend/services/site_name_drift.go`（等价拆分，输出逐字不变）**

```go
// RunSiteNameDriftReportTo 打印「本地网点/商户名 vs IAM 组织名」漂移清单到 w（只读）。
func RunSiteNameDriftReportTo(w io.Writer, db *gorm.DB) error

// RunSiteNameDriftCLI 是 `--site-name-drift` 的退出码契约（main.go 唯一消费者）：
// 成功 → 0；失败 → 向 w 打印与 #2457 逐字一致的 FATAL 行并返回 1（禁止静默成功）。
func RunSiteNameDriftCLI(db *gorm.DB, w io.Writer) int
```

- 报告主体（sites 查询 `deleted_at IS NULL AND org_id IS NOT NULL AND org_id::text <> ''`、merchants 查询
  `org_id IS NOT NULL AND org_id::text <> ''`、`NewIAMClient().ListOrganizations()`、`ComputeSiteNameDrift` /
  `ComputeMerchantNameDrift`、四类打印）**逐字迁移**，只把 `fmt.Printf(...)` 改为 `fmt.Fprintf(w, ...)`；
- `w == nil` → `io.Discard`（与 `RunIAMOrphanOrgReportTo` 同口径，避免 nil 写 panic）；
- `db == nil` → 返回 `fmt.Errorf("site name drift report: database is nil")`（既有行为保留）；
- **删除** `RunSiteNameDriftReport`（唯一消费者是 `main.go`，删掉避免死代码，同 #2749 D3）；
- 保留只读不变量：文件内不得出现 `DeleteOrganization` / `UpdateOrganization` / `Update(` / `Save(` / `Create(`。

2. **`backend/main.go`（只做 `rc → os.Exit`，4 行）**

```go
	if *siteNameDrift {
		if rc := services.RunSiteNameDriftCLI(db, os.Stdout); rc != 0 {
			os.Exit(rc)
		}
		return
	}
```

3. **新增 `backend/services/site_name_drift_cli_2755_test.go`（5 条用例，全部经生产入口 `RunSiteNameDriftCLI`）**

- 复用同包既有夹具（不改、不复制）：`openOrphanScratch2749(t)`（独立 scratch schema + `sites`/`merchants` 建表，
  `t.Cleanup` DROP CASCADE）、`startFakeIAM2749(t, opts)`（`httptest`：`/auth/token` + `/namespaces/<ns>` +
  `/organizations` 分页、记录请求过的 `page`/`page_size`、可设 `failStatus` / `abortOrganizations`）。
  理由：同包同型夹具已在 #2749 落地并被证据行引用，复制第二份 fake IAM / scratch schema 会产生两套并行真相。
- 用例：
  1. `TestSiteNameDriftCLI2755_Normal`：IAM 6 组织；本地 seed 4 `sites`（1 漂移 / 1 一致 / 1 `org_id IS NULL` /
     1 org 在 IAM 缺失）+ 2 `merchants`（1 漂移 / 1 一致）→ 断言 stdout **逐字** 4 行（网点漂移行 + `DRIFT: 1` +
     商户漂移行 + `MERCHANT_DRIFT: 1`）、exit 0、一致/无 org/缺 org 三类不出现；
  2. `TestSiteNameDriftCLI2755_Pagination`：IAM 1001 个组织（`page_size=1000` 两页，组织 id 为合法 UUID）；本地
     seed 1 个 `sites`，其 `org_id` = **第 2 页**（下标 1000）组织、名称不同 → 断言请求页序列 `["1","2"]`、
     该行出现在 stdout、`DRIFT: 1`、exit 0（负例：只翻首页 → 行缺失 + `DRIFT: 0`）；
  3. `TestSiteNameDriftCLI2755_Empty`：本地无行、IAM 空清单 → stdout **恰好两行** `DRIFT: 0` / `MERCHANT_DRIFT: 0`、exit 0；
  4. `TestSiteNameDriftCLI2755_UpstreamFailure`：`/organizations` 返回 500 → exit 1、含
     `FATAL: site name drift report failed:` 与 `listOrganizations returned status 500`、**无**任何
     `DRIFT: ` / `MERCHANT_DRIFT: ` 行；
  5. `TestSiteNameDriftCLI2755_TransportFailure`：`/organizations` 处中断连接（`http.ErrAbortHandler`，不做 15s 真实等待）
     → exit 1、含 `listOrganizations request failed`、无漂移行。
- 另新增静态接线用例 `TestSiteNameDriftCLIFlagWired_2755`：`main.go` 必须含 `flag.Bool("site-name-drift"` 与
  `services.RunSiteNameDriftCLI(db, os.Stdout)`；`site_name_drift.go` 不得含写路径关键字（token `DRIFT_CLI_FLAG_WIRED=1`）。

4. **新增 `scripts/verify-2755.sh`（r1 / r2，provenance 锚定 `fix(issue-2755)`）**

- 与 `scripts/verify-2743.sh` 同构：`--issue`（默认 2755）→ `EDIR`/`COMMIT`/`BUILD`；导出
  `POSTGRES_HOST=127.0.0.1`、`POSTGRES_PORT=15433`、`POSTGRES_USER=tuneloop_user`、`POSTGRES_PASSWORD=trust`、
  `TUNELOOP_TEST_DB=tuneloop_test_local`；重命令经 `~/.config/opencode/scripts/heavy-run.sh` 取 host 锁；
  每行打印 `<row>: PASS|FAIL`，任一失败整体 exit 1。
- `r1` → `docs/evidence/2755/R1-drift-cli-e2e.txt`（`go test ./services -run '^(TestSiteNameDriftCLI2755_.*|TestSiteNameDriftCLIFlagWired_2755)$'` + 20 项 token 断言）
- `r2` → `docs/evidence/2755/R2-build.txt`（`go build ./...` + `gofmt -l` 三文件 + 编译冒烟 `go test ./... -run '^$'`）

5. **证据产物**：`docs/evidence/2755/` 下 `R1-drift-cli-e2e.txt`、`R2-build.txt`、`evidence.json`、
   `plan.md`、`pre-ready-2755.json`。

### 2. 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|------|--------|--------|------|
| `backend/main.go:1041-1048` | `if err := services.RunSiteNameDriftReport(db); err != nil { fmt.Printf("FATAL: …"); os.Exit(1) }` | `if rc := services.RunSiteNameDriftCLI(db, os.Stdout); rc != 0 { os.Exit(rc) }`（成功仍 `return`） | 退出码契约下沉后可由 R1 动态断言；stdout 文案、退出码、输出流逐字不变 |
| `backend/services/site_name_drift.go:113` | `func RunSiteNameDriftReport(db *gorm.DB) error`（写 `os.Stdout`） | 拆为 `RunSiteNameDriftReportTo(w io.Writer, db *gorm.DB) error` + `RunSiteNameDriftCLI(db *gorm.DB, w io.Writer) int`；**删除**旧签名 | 可测性：不重定向 `os.Stdout` 也能断言 stdout 与退出码（同 #2749 D2/D3） |

**合计翻转既有断言：0 处**。依据：`grep -rn "RunSiteNameDriftReport" backend --include='*_test.go'` → 0 命中
（既有 6 条漂移用例只调 `ComputeSiteNameDrift` / `ComputeMerchantNameDrift`），无测试断言 `main.go` 的旧调用串；
`RunSiteNameDriftReport` 的全仓消费者仅 `backend/main.go:1043`。因此本单**不存在需要翻转的相反断言**，
但 R1 仍必须含「旧行为不再发生」的反向断言（见 G0 negative 列：静默成功 / 只翻首页 / 无 org 行泄漏）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| `--site-name-drift` CLI 生产入口端到端（正常 / 分页 / 空 / 上游 5xx / 传输中断）+ 只读接线不变量 | `backend/services/site_name_drift.go`、`backend/services/site_name_drift_cli_2755_test.go`、`backend/main.go` | `cd backend && go test ./services -run '^(TestSiteNameDriftCLI2755_.*\|TestSiteNameDriftCLIFlagWired_2755)$' -count=1 -v` | fake IAM httptest（6 组织常态 / 1001 组织跨两页 / 空清单 / 500 / 连接中断）+ scratch PG schema（4 sites：1 漂移 + 1 一致 + 1 `org_id IS NULL` + 1 IAM 缺失 org；2 merchants：1 漂移 + 1 一致） | backend | `E2E_DRIFT_NORMAL_EXIT=0`、`E2E_DRIFT_NORMAL_SITE_ROWS=1`、`E2E_DRIFT_NORMAL_MERCHANT_ROWS=1`、`E2E_DRIFT_NORMAL_VERBATIM=1`、`E2E_DRIFT_NORMAL_EXCLUDED=1`、`E2E_DRIFT_PAGE_REQUESTS=2`、`E2E_DRIFT_PAGE_HIT=1`、`E2E_DRIFT_PAGE_EXIT=0`、`E2E_DRIFT_EMPTY_EXIT=0`、`E2E_DRIFT_EMPTY_LINES=2`、`E2E_DRIFT_ERR_EXIT=1`、`E2E_DRIFT_ERR_5XX_EXPLICIT=1`、`E2E_DRIFT_ERR_TRANSPORT_EXPLICIT=1`、`E2E_DRIFT_ERR_NO_SILENT_SUCCESS=1`、`E2E_DRIFT_CASES=5`、`E2E_DRIFT_FAIL=0`、`DRIFT_CLI_FLAG_WIRED=1`、`GO_TEST_EXIT=0`、`R1_OK=1` | R1 |
| 编译 / gofmt / 编译冒烟（等价拆分未破坏任何包） | `backend/services/site_name_drift.go`、`backend/services/site_name_drift_cli_2755_test.go`、`backend/main.go`、`scripts/verify-2755.sh` | `bash scripts/verify-2755.sh r2` | 修后干净工作树（fix commit 之后） | backend | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R2_OK=1` | R2 |

### Input Truth & Tool Preflight

| 检查 | 命令/依据 | 通过条件 |
|------|-----------|----------|
| 输出契约基线（改造前取证，改造后逐字比对） | `sed -n '108,161p' backend/services/site_name_drift.go` | 四类打印格式与 #2457/#2459 冻结一致；改后 stdout 逐字相同（R1 `E2E_DRIFT_NORMAL_VERBATIM=1`） |
| 退出码契约基线 | `sed -n '1041,1048p' backend/main.go` | 失败 → `FATAL: site name drift report failed: <err>` + exit 1；成功 → exit 0 |
| 旧签名唯一消费者 | `grep -rn "RunSiteNameDriftReport" --include='*.go' backend` | 命中仅 `main.go:1043` + 定义处 + 注释（删除后为 0） |
| 分页契约 | `grep -n "iamOrgListPageSize\|iamOrgListMaxPages" backend/services/iam_client.go` | `1000` / `100`（分页夹具数值来源） |
| 夹具可复用性 | `grep -n "func openOrphanScratch2749\|func startFakeIAM2749" backend/services/iam_orphan_orgs_cli_2749_test.go` | 同包可见，满足需求（scratch schema 建 `sites`+`merchants`；fake 记录 page/page_size 且可 500 / 中断） |
| 测试库可用 | `PGPASSWORD=trust psql -h 127.0.0.1 -p 15433 -U tuneloop_user -d tuneloop_test_local -c 'select 1'` | 返回 1（analyze 阶段已实测通过） |
| 证据执行器不打印裸命令 | `grep -nE '^[^#]*go[[:space:]]+test' docs/evidence/2755/*.txt` | 无「无 `-run` 的 `go test`」行（P20 反向校验） |

- **Source of truth**：仓库代码（`origin/develop` `95bd91ce6`）——`backend/services/site_name_drift.go`、
  `backend/services/iam_client.go:519-572`、`backend/main.go:1041-1048`。
- **Issue 正文路径偏差核对**：正文 `backend/main.go:1043`、`backend/services/site_name_drift.go:113` 与实际一致；
  正文所指 `scripts/verify-2743.sh r1-r7 无对应 E2E token` 已核实（r4 的 `E2E_*` 全为 `ORPHAN_ORG`）。
- **损坏输入拒绝规则**：`sites.org_id` / `merchants.org_id` 是 `uuid` 列（`backend/models/models.go:476,1057`）——
  夹具必须写合法 UUID 字符串，否则 `INSERT` 报错 → 测试 `t.Fatalf`（不得改成断言放宽）；`merchants.org_id NOT NULL`；
  `sites.tenant_id NOT NULL`；`org_id IS NULL` 的 negative 只用于 `sites`（可空）；测试库不可达 → `t.Skipf`
  （skip ⇒ token 缺失 ⇒ 执行器 `token_is` FAIL，不产生假绿）；fake IAM 未命中路径回 404 → 调用方报
  `listOrganizations returned status 404`（同样红）。
- **Tool Preflight（盲区显式登记）**：
  1. 真实 IAM 忽略/改写 `page`、`page_size` 的边角行为无法在 stub 复现 → stub 严格按 `iam_client.go` 读取字段构造
     响应，并把**请求过的 page 序列**作为断言；
  2. 15s 客户端超时不真实等待 → 用「连接中断」代表传输类失败，并与 5xx 分别断言；
  3. 漂移报告无 `ORDER BY`（`site_name_drift.go:118-131`）→ 多行漂移时数据库返回顺序不确定；**Normal 夹具刻意只留
     1 条网点漂移 + 1 条商户漂移**，使逐字断言与行顺序无关（这是本单的确定性边界，不得靠猜测顺序）；
  4. scratch schema 需本地 Postgres（`127.0.0.1:15433` + `TUNELOOP_TEST_DB=tuneloop_test_local`），执行器显式导出；
  5. 本单无前端改动，故无渲染级证据行。

### Decision Lock

| ID | 项 | 裁定 |
|----|----|------|
| D1 | 本单边界 | 只补验证 + 等价可测性下沉；`ComputeSiteNameDrift` / `ComputeMerchantNameDrift` 判据、SQL 过滤、排序、四类打印文案**一行不改** |
| D2 | 缺陷出口 | 若新用例暴露实现缺陷 → **禁止**改断言/放宽期望适配；按 `root_cause: scope_change` 走 `scripts/escalation_router.sh` 另立修复单（责任人 Owner），本单不得就地改实现 |
| D3 | 旧签名处置 | **删除** `RunSiteNameDriftReport`（唯一消费者是 `main.go`），保留会形成无调用方死代码 |
| D4 | 传输类失败表示 | 用「连接中断」代表，不做 15s 真实超时等待（证据执行时间可控） |
| D5 | Gate Scope | 行级只跑 `go build ./...` + 定向 E2E + 编译冒烟（#2651）；全量 `go test ./...` 由 develop 波次看板 #2450 承担 |
| D6 | 夹具来源 | 复用同包 `openOrphanScratch2749` / `startFakeIAM2749`（不复制第二份 fake IAM / scratch schema）；不复用其测试用例 |
| D7 | 输出契约冻结 | 任何 stdout 文案/格式/退出码变化即缺陷（R1 逐字断言）；不得把输出改成 JSON 或增列 |
| D8 | 未决项 | 无未决产品/运营/合规项；若审计要求覆盖「多行漂移的顺序稳定性」，属新增验收面 → 另立 Follow-up，不在本单扩面 |

### Out of Scope

- `--iam-orphan-orgs` 及其 CLI 契约（#2749 已覆盖）；HTTP 端点 `/api/admin/iam-orphans`（#2364/#2733/#2470 覆盖）。
- `ComputeSiteNameDrift` / `ComputeMerchantNameDrift` 的判据（`org_id` 空跳过、IAM 缺组织跳过、大小写敏感）。
- 输出格式（`DRIFT:` / `MERCHANT_DRIFT:` 文本行）改 JSON 或增字段：会破坏既有运维消费者，另立 Issue 才可议。
- #2457 / #2459 / #2749 已冻结的证据产物（`docs/evidence/2457/*`、`docs/evidence/2459/*`、`docs/evidence/2749/*`）：不重生成、不改写。
- `docs/spec/api/api.md`：无 API 契约变化（第 1422 行对 `--site-name-drift` 的描述与输出格式仍准确）。
- 真实 IAM / 预生产库 / 真实 15s 超时验证。
- 前端（PC / H5 / weapp）。
- 全量 `go test ./...`（批次 gate 职责，见 D5）。

### G0 Golden Acceptance

| 行 | fixture（精确输入/seed） | entry（生产入口） | artifact | assertions（可执行断言） | negative（必须失败的反例） |
|----|--------------------------|-------------------|----------|--------------------------|----------------------------|
| R1 | ① Normal：IAM 6 组织（1 个漂移名 `Kadanza IAM` vs 本地 `Kadanza Main`、1 个一致名、4 个无关）+ 本地 4 sites（漂移 / 一致 / `org_id IS NULL` / IAM 缺失 org）+ 2 merchants（漂移 `Merchant Old`→`Merchant New` / 一致）② Pagination：IAM 1001 个合法 UUID 组织，`sites` 1 行指向下标 1000 的组织 ③ Empty：无本地行 + IAM `organizations: []` ④ `/organizations` → 500 ⑤ `/organizations` 中断连接 | `services.RunSiteNameDriftCLI`（`main.go --site-name-drift` 的唯一消费者） | `docs/evidence/2755/R1-drift-cli-e2e.txt` | 首行 provenance `# build=1.0.<fix> # commit=<fix> # dirty=false`；20 项 token 全为期望值：`E2E_DRIFT_NORMAL_EXIT=0`、`E2E_DRIFT_NORMAL_SITE_ROWS=1`、`E2E_DRIFT_NORMAL_MERCHANT_ROWS=1`、`E2E_DRIFT_NORMAL_VERBATIM=1`、`E2E_DRIFT_NORMAL_EXCLUDED=1`、`E2E_DRIFT_PAGE_REQUESTS=2`、`E2E_DRIFT_PAGE_HIT=1`、`E2E_DRIFT_PAGE_EXIT=0`、`E2E_DRIFT_EMPTY_EXIT=0`、`E2E_DRIFT_EMPTY_LINES=2`、`E2E_DRIFT_ERR_EXIT=1`、`E2E_DRIFT_ERR_5XX_EXPLICIT=1`、`E2E_DRIFT_ERR_TRANSPORT_EXPLICIT=1`、`E2E_DRIFT_ERR_NO_SILENT_SUCCESS=1`、`E2E_DRIFT_CASES=5`、`E2E_DRIFT_FAIL=0`、`DRIFT_CLI_FLAG_WIRED=1`、`GO_TEST_EXIT=0`、`R1_OK=1`；Normal stdout 逐字 = 4 行（网点漂移行 + `DRIFT: 1` + 商户漂移行 + `MERCHANT_DRIFT: 1`）；Pagination 请求页恰为 `1,2` 且该行 id 命中；Empty stdout 恰 2 行 | 上游 500 仍返回 0 或打印 `DRIFT: 0`（静默成功 → `E2E_DRIFT_ERR_EXIT` / `..._NO_SILENT_SUCCESS` 不成立）；分页只翻首页（`E2E_DRIFT_PAGE_REQUESTS` 非 2、`E2E_DRIFT_PAGE_HIT` 为 0）；`org_id IS NULL` 或 IAM 缺失 org 被列入（`E2E_DRIFT_NORMAL_EXCLUDED` 为 0）；`main.go` 未接线 `RunSiteNameDriftCLI`（`DRIFT_CLI_FLAG_WIRED` 为 0）→ FAIL |
| R2 | 修后干净工作树（2 个改动生产文件 + 1 个新测试文件 + 1 个执行器） | `bash scripts/verify-2755.sh r2`（`go build ./...` + `gofmt -l` + 编译冒烟 `go test ./... -run '^$'`） | `docs/evidence/2755/R2-build.txt` | 首行 provenance 同上；`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R2_OK=1`；gofmt 清单覆盖 3 个改动 Go 文件 | `go build ./...` 非 0（如 `int` 与 `error` 混用）、任一文件 gofmt 有差异（`GOFMT_DIFF>0`）、编译冒烟非 0（旧签名删除后仍有调用方）→ FAIL |

### Evidence Types

| 行 | 类型 | 说明 |
|----|------|------|
| R1 | integration | `RunSiteNameDriftCLI` + fake IAM（httptest，记录 page / 可 500 / 可中断）+ scratch PG schema |
| R2 | build | `go build ./...` + `gofmt -l` + 编译冒烟 `go test ./... -run '^$'`（不跑全量） |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2755.sh r1` | `docs/evidence/2755/R1-drift-cli-e2e.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`DRIFT_CLI_FLAG_WIRED=1`、`E2E_DRIFT_NORMAL_EXIT=0`、`E2E_DRIFT_NORMAL_SITE_ROWS=1`、`E2E_DRIFT_NORMAL_MERCHANT_ROWS=1`、`E2E_DRIFT_NORMAL_VERBATIM=1`、`E2E_DRIFT_NORMAL_EXCLUDED=1`、`E2E_DRIFT_PAGE_REQUESTS=2`、`E2E_DRIFT_PAGE_HIT=1`、`E2E_DRIFT_PAGE_EXIT=0`、`E2E_DRIFT_EMPTY_EXIT=0`、`E2E_DRIFT_EMPTY_LINES=2`、`E2E_DRIFT_ERR_EXIT=1`、`E2E_DRIFT_ERR_5XX_EXPLICIT=1`、`E2E_DRIFT_ERR_TRANSPORT_EXPLICIT=1`、`E2E_DRIFT_ERR_NO_SILENT_SUCCESS=1`、`E2E_DRIFT_CASES=5`、`E2E_DRIFT_FAIL=0`、`R1_OK=1` | PASS（20 项 token 全为期望值 + Normal stdout 逐字 4 行） | 上游 500 静默成功（`E2E_DRIFT_ERR_EXIT` 与 `..._NO_SILENT_SUCCESS` 不成立）、分页只取首页（`E2E_DRIFT_PAGE_REQUESTS` 非 2、`E2E_DRIFT_PAGE_HIT` 为 0）、`org_id IS NULL` / IAM 缺失 org 被列入（`..._NORMAL_EXCLUDED` 为 0）、CLI 未接线（`DRIFT_CLI_FLAG_WIRED` 为 0）→ FAIL | dev |
| R2 | `bash scripts/verify-2755.sh r2` | `docs/evidence/2755/R2-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0`、`R2_OK=1` | PASS（4 项 token 全为期望值） | 编译失败（`BUILD_EXIT` 非 0）、`gofmt -l` 非空（`GOFMT_DIFF>0`）、编译冒烟非 0 → FAIL | dev |

### Files（变更文件清单）

- `backend/services/site_name_drift.go`
- `backend/services/site_name_drift_cli_2755_test.go`
- `backend/main.go`
- `scripts/verify-2755.sh`
- `docs/evidence/2755/plan.md`
- `docs/evidence/2755/R1-drift-cli-e2e.txt`
- `docs/evidence/2755/R2-build.txt`
- `docs/evidence/2755/evidence.json`
- `docs/evidence/2755/pre-ready-2755.json`

### Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2755/R1-drift-cli-e2e.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2755/R2-build.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

- `commit` 由 `scripts/verify-2755.sh` 取本单最新 `fix(issue-2755)` 提交（证据提交后重跑仍指向同一源码）；
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- `evidence.json` 的 `build` / `commit` / `dirty` 与两份 artifact 逐字一致（P12/P14）；`build` 形如 `1.0.<7 位短码>`；
- `dirty=false` 要求除 `docs/evidence` 与 `tmp` 外工作区无改动。

### Workload

- Size: M
- Basis: 2 个生产文件（1 个服务文件等价拆分 + `main.go` 4 行接线）+ 1 个新 E2E 测试文件（5 条用例 + 1 条静态接线）+ 1 个证据执行器（2 行）+ 2 份证据产物 + `evidence.json`；无 migration、无 API 契约、无前端、无跨仓依赖
- Confidence: high（分页/失败路径均在仓库内可读，夹具数值来自 `iam_client.go` 常量；唯一外部条件是本地测试库，analyze 阶段已实测连通）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

- 行级验证：`bash scripts/verify-2755.sh r1 r2`（两行一次跑完，逐行 PASS/FAIL）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + 定向 E2E + 编译冒烟在本单，全量由 develop 波次看板
  #2450（OPEN + `type:batch`）承担，P5 按 Gate Scope 采信。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2755 --summary-file tmp/pre-ready-2755-summary.md --changed-files tmp/pre-ready-2755-changed.txt --evidence-file docs/evidence/2755/evidence.json --report docs/evidence/2755/pre-ready-2755.json`
- 部署侧：无（本单不改生产行为、不连真实 IAM/预生产库，无 `Ops-Followup` 待办）。

### Dependencies

- #2749

说明：复验对象即前置单合入 `origin/develop` 的 `--iam-orphan-orgs` 同型补强（已 `status:done`），本单沿用其夹具与
token 口径；除该前置外无其他依赖，无跨仓（`external:`）依赖。

*Model: DeepSeek V4.1 Flash 1017*


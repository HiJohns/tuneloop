# Work Summary — #2477 网点名称归一化（Create/Update 同一入口，重名权威仍为 IAM）

## 1. 计划口径与本轮修订

- Accepted Plan：**v4**（plan_sha256=45d8b443f5f7b1f14d9a768ef9455834cd2d8cbcbc241019c485ca63a86717c9）。
- v4 是**元数据修订**：只在 `### Files（变更文件清单）` 追加三行（evidence bundle、gate 报告、本 summary）。Verification Matrix R1–R6 / Evidence Contract / Decision Lock D1–D5 / Out of Scope / Artifact Provenance 与 v3 **逐字一致**，未扩大验收面。
- AUTO_OWNER_HOLD 的计数阻塞由 Owner 督办指令解除（`check_rounds.py --reset 2477`，Issue 评论含 `OWNER_OVERRIDE: 2026-11-29T13:31:23Z`）。本单无第 4 版之外的实现改动。

## 2. 修改内容（v2/v3 收缩口径：不预检、不加本地唯一索引）

- **唯一归一化入口** NormalizeSiteName（`backend/handlers/site_name_2477.go`）：把 Unicode 空白区（含全角空格 U+3000、TAB、换行）折叠为单个半角空格并去掉首尾空白；**不折叠大小写**（大小写语义属 IAM）。实现用「延迟写入空格」累积法：连续空白只在前一个非空白 rune 之后写一个空格，尾随空白自然被丢弃。
- **CreateSite**（`backend/handlers/site.go`，绑定之后、IAM 调用之前）：归一化后为空 → 400/40002「网点名称不能为空」并直接返回；IAM CreateOrganization 的 Name 与本地 sites.name 写入**同一个归一化串**（Decision Lock D3 防漂移）；IAM name conflict 的 409 文案改用归一化名。
- **UpdateSite**（`backend/handlers/site.go`）：把 #2457 的 TrimSpace 升级为 NormalizeSiteName，rawChanged/nameChanged 判定语义不翻转（Decision Lock D6）；空名/锚点/org 绑定/同租户重名守卫顺序不变。
- **删除被取代的重复空名守卫**（`backend/handlers/site.go`，收口提交 1f1513e50）：`CreateSite` 归一化守卫（「网点名称不能为空」）落位后，#2455 在锚点解析处新增的 `newName := strings.TrimSpace(req.Name)` + 「网点名不能为空」+ `req.Name = newName` 已成**不可达的重复判定**，且会让后续新增代码读到「仅去首尾空白」的旧口径值。按 Decision Lock D2（归一化只有一个入口）与 D4（空名唯一文案）删除该块；`grep -n "TrimSpace(req.Name)" backend/handlers/*.go` 现已 0 命中（同类路径扫描见 site.go 全文，`UpdateSite` 侧仅剩 `rawChanged/nameChanged` 两处请求名比较，语义按 D6 不动）。
- **只读清单** `scripts/site-name-similar-2477.sh`：按归一化键分组列出存量近似重名（仅 SELECT，READONLY=1），不参与运行时判定。
- **文档** `docs/spec/api/api.md` §4.5.1：登记「入库前归一化 + 重名权威 = IAM + 不折叠大小写 + 空名 400/40002 + 存量清单只读」。
- **证据 harness** `scripts/verify-2477.sh`：R1–R6 六行，输出首行带 provenance（build / commit / dirty 三 token）。

## 3. 涉及文件与提交

- fix commit（主体）：cd705d4b88df61bcc9547c69ae0a190889718d9f（title 为 fix(issue-2477): normalize site names before writing IAM and local mirror）
- fix commit（收口）：1f1513e5073bc59360f1fddc181efa8290fc97e0（title 为 fix(issue-2477): drop the #2455 trim guard superseded by NormalizeSiteName；删除被 D2/D4 取代的重复空名守卫，仅删 6 增 14 删，行为不变）
- 分支：`origin/issue-2477`（rebase 到 origin/develop ad87e2073；R1–R6 证据已在收口提交 1f1513e50 上重生成，首行 provenance commit=1f1513e50…）
- 实现：`backend/handlers/site_name_2477.go`、`backend/handlers/site.go`
- 测试：`backend/handlers/site_name_2477_test.go`
- 脚本：`scripts/site-name-similar-2477.sh`、`scripts/verify-2477.sh`
- 文档与证据：`docs/spec/api/api.md`、`docs/evidence/2477/plan.md`、`docs/evidence/2477/evidence.json`、`docs/evidence/2477/R1-normalize.txt`、`docs/evidence/2477/R2-create.txt`、`docs/evidence/2477/R3-empty.txt`、`docs/evidence/2477/R4-update.txt`、`docs/evidence/2477/R5-similar.txt`、`docs/evidence/2477/R6-build.txt`

## 4. Verification Matrix 结果

| 变更点 | 状态 | 证据 |
|---|---|---|
| 归一化纯函数 | PASS | R1 |
| CreateSite 归一化写两处 | PASS | R2 |
| 空名拒绝 | PASS | R3 |
| UpdateSite 共用归一化 | PASS | R4 |
| 只读近似清单 | PASS | R5 |
| 构建 + gofmt | PASS | R6 |

## 5. 证据来源（Evidence Contract R1–R6）

| 行 | 命令 | 产物 | 关键断言 | 结果 |
|---|---|---|---|---|
| R1 | `scripts/verify-2477.sh r1` | `docs/evidence/2477/R1-normalize.txt` | NORM_TRIM=1 NORM_FULLWIDTH=1 NORM_TAB=1 NORM_EMPTY=1 NORM_CASE_KEPT=1（另含红绿 RED_OLD_TRIMSPACE_DISTINCT=1 / GREEN_NORMALIZED_SAME=1） | PASS |
| R2 | `scripts/verify-2477.sh r2` | `docs/evidence/2477/R2-create.txt` | IAM_NAME_TRIMMED=1 LOCAL_NAME_TRIMMED=1 NAMES_EQUAL=1 IAM_CALLS=1 | PASS |
| R3 | `scripts/verify-2477.sh r3` | `docs/evidence/2477/R3-empty.txt` | HTTP=400 CODE=40002 MSG_ZH=1 IAM_CALLS=0 | PASS |
| R4 | `scripts/verify-2477.sh r4` | `docs/evidence/2477/R4-update.txt` | IAM_CALLS=0、两处同名 NAMES_EQUAL=1（另含真实改名 RENAME_IAM_CALLS=1） | PASS |
| R5 | `scripts/verify-2477.sh r5` | `docs/evidence/2477/R5-similar.txt` | READONLY=1，正例 1 组 3 行 / 负例 NEGATIVE_NO_COLLISION=1 | PASS |
| R6 | `scripts/verify-2477.sh r6` | `docs/evidence/2477/R6-build.txt` | GO_BUILD_OK=1 GOFMT_DIFF=0 | PASS |

六行产物均在收口 fix commit 1f1513e50 上**重新生成**（`bash scripts/verify-2477.sh r1..r6`，六行 rc=0），首行形如 build=1.0.1f1513e50 / commit=1f1513e50… / dirty=false；`docs/evidence/2477/evidence.json` 六行 pass=true、exit=0、build/commit 与产物首行一致、plan_sha256 与 v4 一致。

### 契约三向核对（第 6 节：Plan / API 文档 / Handler）

| 契约点 | Accepted Plan | `docs/spec/api/api.md` §4.5.1 | Handler 实现 |
|---|---|---|---|
| 归一化规则 | D2：trim + 空白折叠（含全角/TAB/换行），不折叠大小写 | 「连续空白折叠为单个半角空格；全角 U+3000 同等对待；不折叠大小写」 | site_name_2477.go 单函数实现，Create/Update 共用 |
| 写库一致性 | D3：IAM 与本地同串 | 「IAM 与本地同串」 | CreateSite 用同一 siteName 赋给 IAM 请求与 sites.name |
| 空名 | D4：400/40002 且不调 IAM | 「归一化后为空 → 400/40002，且不调用 IAM」 | 归一化后立即判空返回，先于锚点解析与 IAM 调用 |
| 判重权威 | D1：IAM，不预检、不加索引 | 「重名判定唯一权威 = IAM；不新增本地唯一索引」 | CreateSite 无本地预检；UpdateSite 保留 #2457 既有本地预检 |
| 存量清单 | D5：只读 | 「site-name-similar-2477.sh 只读列出」 | 脚本仅 SELECT + 内存分组 |

差异：0 项（文档、计划、实现三处口径一致）。

## 7. 验证层级

- **定向**：`cd backend && go test ./handlers -run '2477' -count=1`（R1–R4 由该包内测试承载；一次性 PG 127.0.0.1:15433 / tuneloop_test_local + httptest fake IAM）。
- **构建/格式**：`cd backend && go build ./...`（GO_BUILD_OK=1）、gofmt 对三个改动文件 0 命中（GOFMT_DIFF=0）。
- **全量 gate**：pre-ready-check.sh 的 P5 实跑 `cd backend && go build ./... && go test ./... -count=1`（基线 origin/develop），结果见第 9 节。

## 8. 部署侧回验（归 Ops-Followup，不在本机执行）

- 预生产以空白变体建网点（「测试网点 A」与「测试网点A」）确认 IAM 侧判重行为符合 #2455 Rev.6 口径；若 IAM 仍放行视觉近似名，按计划 D2 边界归 beaconiam#517（IAM 唯一性比较忽略空白），不在本单扩面。
- 存量「仅空白差异」清单：运行只读脚本 `scripts/site-name-similar-2477.sh`，改名须 Owner 逐条授权。
- 上述两项由关单时创建的 `[Ops-Followup of #2477]`（标签仅 waitForConfirm）承载；本机无预生产写权限。

## 9. Pre-ready gate

- 命令（重命令经 heavy-run host 锁，构建临时目录指向非 tmpfs 目录以规避 `/tmp` 配额）：
  `pre-ready-check.sh 2477 --summary-file tmp/work-summary-2477.md --changed-files tmp/changed-2477.txt --affected-cmd "cd backend && go test ./handlers -run 2477 -count=1 -timeout 15m" --full-gate-cmd "cd backend && go build ./... && go test ./... -count=1" --baseline origin/develop --fix-commit 1f1513e50 --plan-hash 45d8b44… --evidence-file docs/evidence/2477/evidence.json --allow-file docs/evidence/2477/pre-ready-2477.json --report docs/evidence/2477/pre-ready-2477.json`
- 报告：`docs/evidence/2477/pre-ready-2477.json`（plan_sha256=45d8b443f5f7b1f14d9a768ef9455834cd2d8cbcbc241019c485ca63a86717c9）

```text
ID   STATUS DETAIL
P1   PASS   plan has Verification Matrix / Input Truth & Tool Preflight / Decision Lock / Out of Scope
P2   PASS   Work Summary covers all 6 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P4   PASS   all 1 affected command(s) passed
P12  PASS   Evidence Contract complete: 6 row(s) match the plan and have durable artifacts
P14  PASS   artifact provenance matches evidence (6 artifacts)
P18  PASS   tooling_commit matches the running scripts (1e36c84694ebc1cde44b21618c8a25b8f618899c)
P15  N/A    no batch gate reference in the plan
P16  N/A    no UI render rows in the plan
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P19  PASS   claim-time base 62af39f is an ancestor of HEAD
P5   PASS   full gate clean worktree; HEAD failures are a subset of baseline (origin/develop); source head=cache baseline=run
P6   PASS   all changed files are declared in the Accepted Plan
P7   PASS   contract three-way section present
P8   N/A    no panel/clarify files changed
P9   N/A    no session/build_version/aiaudit/.rpt/.dat evidence referenced
P10  N/A    no aiaudit reference
P11  PASS   fix commit(s) are ancestors of HEAD; canonical worktree /home/coder/worktrees/tuneloop/wt-2477; worktree guard: PASS isolated worktree=/home/coder/worktrees/tuneloop/wt-2477
P13  PASS   fix commit and evidence artifacts are on origin/issue-2477
REPORT: docs/evidence/2477/pre-ready-2477.json
RESULT: PASS
```

### 9.1 gate 基线与「新增失败」判定

- 默认基线是 `git merge-base HEAD origin/main`（= `90f20f4d5`，落后 develop 多个提交），会把 **develop 上已存在的陈旧测试失败**误判为本轮 NEW → 本单显式用 `--baseline origin/develop`（`6748c475d`）。
- HEAD 侧全量失败集是基线失败集的**子集**（`P5 PASS ... HEAD failures are a subset of baseline`）。已知基线失败：
  - `TestParseHeaderRow`（`backend/service`）：用例期望 `brand`，而当前 `headerMap` 只有 `sn`/`category_name`…；**在 develop HEAD 上同样失败**（本机直接复跑 `go test ./service -run TestParseHeaderRow` 复现），由已关闭的 #2452 / #2579 提交遗留，与本单改动无关；
  - `TestTenantIDP4Batch1*`（`backend/database`）：在 `go test ./...` 并行时与其它包争用同一测试库偶发失败，孤立运行 `go test ./database -run TestTenantIDP4Batch1` = `ok`（4.9s）。
- 上一轮 gate 的 P4/P5 FAIL 另一根因是本机 `/tmp` tmpfs 配额耗尽（link 阶段报 `mapping output file failed: disk quota exceeded`），与本次改动无关；本轮已把构建临时目录指向宿主磁盘上的缓存目录（非 tmpfs）并使用一次性 PG（127.0.0.1:15433）重跑。

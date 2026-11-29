# Work Summary — #2455 同商户网点名唯一约束 + 员工上下文显示商户/组织名

## 修改内容（Rev.5/Rev.6 口径：重名判定权威 = IAM，CreateSite 不做本地预检）

- **迁移**：`backend/database/migrations/20261123002_site_name_unique_2455.up.sql` 建唯一索引 `uq_sites_tenant_name ON sites (tenant_id, lower(name)) WHERE deleted_at IS NULL`；down 对称删除（R1 断言 `INDEX_FOUND=1`、`UP_IDEMPOTENT=1`、`DOWN_DROPS=1`）。
- **CreateSite（`backend/handlers/site.go`）**：删除本地预检，改由 IAM `CreateOrganization` 判定重名（Owner 2026-11-27 裁定 B）；IAM 冲突 → HTTP 409 + code 40900，本地不落半态（`LOCAL_ROWS_ADDED=0`，R2）。
- **UpdateSite**：沿用 #2457 已落地的「先本地同名预检、后 IAM 改名」（`IAM_CALLS=0`，R4 Rev.6 口径），本单只做回归。
- **跨租户**：不同 tenant 同名允许（`CROSS_TENANT_HTTP=200`），同 tenant 重复在唯一索引兜底下映射为 409/40900（`RACE_MAPPED=409`，R3）。
- **员工上下文标签（`backend/handlers/auth.go`）**：登录上下文按「商户 · 网点」组合标签，重名网点可区分（R6 `DISTINCT=1`）。
- **前端**：`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` 与 `frontend-pc/src/pages/UserProfile.jsx` 改用服务端下发的组合标签（R7/R8：`MOBILE_USES_SERVER_LABEL=1`、`PC_SHOWS_MERCHANT_SITE=1`，不再仅拼 `site_name`）。
- **存量扫描工具**：`scripts/site-name-duplicates.sh` 只读扫描重复组（`READONLY=1`、`DB_WRITES=0`、`DUP_GROUPS=0`），配套 `scripts/tests/test_site_name_duplicates.sh`。
- **文档**：`docs/spec/api/api.md`、`docs/spec/ui/ui.md` 同步 409/40900 与组合标签口径。

## 涉及文件与提交

- 实现：`backend/database/migrations/20261123002_site_name_unique_2455.up.sql`、`backend/database/migrations/20261123002_site_name_unique_2455.down.sql`、`backend/handlers/site.go`、`backend/handlers/auth.go`
- 测试：`backend/handlers/site_name_unique_2455_test.go`、`backend/handlers/wx_accounts_context_label_2455_test.go`
- 前端：`frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx`、`frontend-pc/src/pages/UserProfile.jsx`
- 脚本：`scripts/site-name-duplicates.sh`、`scripts/tests/test_site_name_duplicates.sh`、`scripts/verify-2455.sh`
- 文档/证据：`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/evidence/2455/plan.md`、`docs/evidence/2455/R1-index.txt`、`docs/evidence/2455/R2-create-conflict.txt`、`docs/evidence/2455/R3-cross-tenant.txt`、`docs/evidence/2455/R4-update-conflict.txt`、`docs/evidence/2455/R5-duplicates.txt`、`docs/evidence/2455/R6-context-label.txt`、`docs/evidence/2455/R7-mobile-label.txt`、`docs/evidence/2455/R8-pc-profile.txt`、`docs/evidence/2455/R9-build.txt`、`docs/evidence/2455/R10-gate.txt`、`docs/evidence/2455/evidence.json`
- fix commit：704c59e2da83920818b7be986521af168bdb3517；evidence/plan 提交：6b2ec2882、38bedc822、e899030ff
- 分支：issue-2455

## 验证层级

- **定向**：`go test ./handlers -run 'TestSiteNameUnique|TestCreateSite_DuplicateNameRejectedByIAM_2455|TestCreateSite_CrossTenantSameNameAllowed_2455|TestUpdateSite_DuplicateNameRejectedBeforeIAM_2455|TestWxAccounts_ContextLabelDisambiguatesSameNamedSites_2455'`（一次性 PG 127.0.0.1:15433）。
- **全量**：R10 以 `--full-gate-cmd` 跑 `go test ./handlers` + 一次性克隆库上的 `go test ./services`，并要求 P5 为 PASS（不是 N/A）；R9 另跑 `go build ./...` + `npm run build`（PC）。

## 语义变更：被翻转的既有断言（计划 v3 表格 → 实际无需改动）

计划 v3 的「语义变更」小节要求翻转 `backend/handlers/iam_proxy_test.go`（
`TestSyncOrganizations_SiteTenantID/update_existing_site_with_wrong_tenant_id`，约 475-500 行）的 fixture，
理由是「旧 fixture 在同一 tenant 造两条同名 site」。**实测前提不成立**：

- 第一个子用例建的网点 `tenant_id = merchantOrgID`（`test-site`，`org_id = siteOrgID`）；
- 第二个子用例建的网点 `tenant_id = 00000000-0000-0000-0000-000000000000`（同一 `test-site`/`org_id`）；
- 两者 `tenant_id` 不同 → `uq_sites_tenant_name (tenant_id, lower(name)) WHERE deleted_at IS NULL`
  永远不会拒绝任何一条，旧 fixture 从一开始就不是「同租户同名」。

`ecac6275f` 曾按计划改写成「先软删 + 按 ID 断言」，反而删掉了 sync 用例依赖的行，使
`update_existing_site_with_wrong_tenant_id` 变红（`parent org ... not found`）。`d48425e32`
已回退该改写：**旧断言保持原样（0 条被翻转）**，全量 `go test ./handlers` 0 FAIL（见 R10）。
因此计划 Files 中的 `backend/handlers/iam_proxy_test.go` 本轮无 diff，`语义变更` 表按
「前提不成立 → 无需翻转」处理，未修改任何验收/断言。

## 本轮基线与计划版本

- 计划版本：Rev.6（`plan_sha256=9c1573553ff748eb8bf289cb6cd91d6e4f60f4166f0a51ef3f0ca8acf5567550`）；
  「代码不改」，仅统一 `IAM_CALLS` 口径（Create=1 / Update=0）。
- 分支已合入 `origin/develop`（docs-only 提交 4e368f692、083a32c9c），证据在合并后基线重跑。
- 证据锚定 fix commit `704c59e2d`；`docs/evidence/2455/R10-gate.txt` 本轮由 `scripts/verify-2455.sh r10` 重新生成。

## Remote

remote: origin/issue-2455@d0675cf09; fix=704c59e2da83920818b7be986521af168bdb3517 pushed=yes; evidence=2a7317d42（R10-gate.txt + pre-ready-2455.json）pushed=yes

## Pre-ready gate

- **RESULT: PASS**（Rev.6 计划快照 `plan_sha256=9c1573553ff748eb8bf289cb6cd91d6e4f60f4166f0a51ef3f0ca8acf5567550`，Accepted Plan 评论 `2026-11-28T04:51:12Z`）。
- 全量 gate（P5 真跑，非 N/A）：`bash scripts/verify-2455.sh r10` → `docs/evidence/2455/R10-gate.txt` + `docs/evidence/2455/pre-ready-2455.json`
  - `FULL_SUITE_CMD=cd backend && go test ./handlers -count=1 -timeout 20m && TUNELOOP_DB='tuneloop_services_2455_run' go test ./services -count=1 -timeout 15m`
  - `FULL_SUITE_EXIT=0`、`SERVICES_EXIT=0`、`FAIL_COUNT=0`、`PANIC_COUNT=0`
  - `GATE_RESULT=PASS`、`P5=PASS`、`GATE_PLAN_SHA_MATCH=1`、`PLAN_SOURCE=PASS`
  - provenance：`# build=1.0.704c59e # commit=704c59e2d # dirty=false`
- R10 可重跑性修复：上一次 run 中断残留一次性 scratch 库导致 `CREATE DATABASE ... 42P04`（R10 无法再生成），`da26c4611` 在 `row_r10` 先 drop 该脚本自有 scratch 库（不触碰业务库）再 clone。

## 红绿实证（R2 / R4 负例，已持久化在 evidence.json negative_result）

- R2：去掉 IAM 判定改回本地无校验 → 同商户重名落库成功（`LOCAL_ROWS_ADDED>0`、HTTP≠409）；修复后 `HTTP=409 CODE=40900 LOCAL_ROWS_ADDED=0`。
- R4：去掉 #2457 本地预检 → 请求走到 IAM，`IAM_CALLS=1`（Rev.6 判定 FAIL）；修复后 `IAM_CALLS=0` 且 `DB_NAME` 不变。
- R3：唯一索引缺失时并发/重复写入不报错（`SAME_TENANT_DUP_REJECTED=0`）；修复后 `RACE_MAPPED=409`。

## Accepted Plan 对照（Rev.6）

1. 迁移唯一索引（up/down 幂等）→ 完成（R1）
2. CreateSite 交由 IAM 判定、失败 409/40900、不落半态 → 完成（R2）
3. 跨租户同名允许 + 同租户重复兜底 → 完成（R3）
4. UpdateSite 本地预检回归（IAM_CALLS=0）→ 完成（R4，Rev.6 口径）
5. 存量重复扫描只读工具 → 完成（R5）
6. 员工上下文组合标签（后端）→ 完成（R6）
7. 移动端使用服务端标签 → 完成（R7）
8. PC 个人资料显示商户+网点 → 完成（R8）
9. 构建（后端 + PC）→ 完成（R9）
10. gate 四源一致 + 全量套件 → 完成（R10）

**本轮计划差异处理（Rev.6）**：最新 Accepted Plan 为 Rev.6（口径统一：Create `IAM_CALLS=1` / Update `IAM_CALLS=0`），其说明为「代码不改」。本轮按 /work 规则刷新 plan 快照（E_PLAN_STALE → `docs/evidence/2455/plan.md`），把 evidence.json 的 `plan_sha256` 与 R4 合同文本对齐 Rev.6，并重跑 R4 与 R10；**未修改任何业务代码**。

## Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | docs/evidence/2455/R1-index.txt |
| R2 | PASS | docs/evidence/2455/R2-create-conflict.txt |
| R3 | PASS | docs/evidence/2455/R3-cross-tenant.txt |
| R4 | PASS | docs/evidence/2455/R4-update-conflict.txt |
| R5 | PASS | docs/evidence/2455/R5-duplicates.txt |
| R6 | PASS | docs/evidence/2455/R6-context-label.txt |
| R7 | PASS | docs/evidence/2455/R7-mobile-label.txt |
| R8 | PASS | docs/evidence/2455/R8-pc-profile.txt |
| R9 | PASS | docs/evidence/2455/R9-build.txt |
| R10 | PASS | docs/evidence/2455/R10-gate.txt |

逐行记录见 `docs/evidence/2455/evidence.json`（schema 1，dirty=false，commit=704c59e2d，plan_sha256=9c1573553ff748eb8bf289cb6cd91d6e4f60f4166f0a51ef3f0ca8acf5567550）。

## 矩阵 n/n

| 矩阵行（与 Accepted Plan Verification Matrix 同文） | 状态 | 证据 |
|---|---|---|
| R1 同商户网点名唯一索引 | PASS | docs/evidence/2455/R1-index.txt |
| R2 创建网点重名由 IAM 判定（Owner 裁 B） | PASS | docs/evidence/2455/R2-create-conflict.txt |
| R3 跨商户同名允许 + DB 层兜底 | PASS | docs/evidence/2455/R3-cross-tenant.txt |
| R4 编辑网点同商户重名拦截（先于 IAM） | PASS | docs/evidence/2455/R4-update-conflict.txt |
| R5 存量重复清单报告（只读） | PASS | docs/evidence/2455/R5-duplicates.txt |
| R6 身份上下文标签含商户名 + 网点名 | PASS | docs/evidence/2455/R6-context-label.txt |
| R7 小程序身份切换改用服务端 label | PASS | docs/evidence/2455/R7-mobile-label.txt |
| R8 PC 员工身份显示「商户 · 网点」 | PASS | docs/evidence/2455/R8-pc-profile.txt |
| R9 构建与定向回归 | PASS | docs/evidence/2455/R9-build.txt |
| R10 gate 四源一致 + 全量套件（读校验） | PASS | docs/evidence/2455/R10-gate.txt |

### 契约三向核对

`docs/spec/api/api.md`（API 契约）、`backend/handlers/site.go`（handler 实现）、
`frontend-pc` / `frontend-mobile`（调用方）三向一致：

| 方向 | 内容 | 落点 |
|---|---|---|
| Plan / API | 同商户重名 = 409 + `40900` + 中文 message；判定权威 = IAM，本地不预检；`23505` 为存储层兜底 | plan R2/R3/D2/D7/D7b；`docs/spec/api/api.md` 网点创建/编辑段落 |
| Docs | `docs/spec/api/api.md` 改写「重名判定在 IAM 之前完成」→「判定权威 = IAM，本地不预检，请求先发 IAM；`23505` 兜底」；`docs/spec/ui/ui.md` 补「商户名 · 网点名」组合标签 | 同一提交 38bedc822 之后的 docs 变更 |
| Handler | `CreateSite` 去本地预检 + IAM conflict → 409/40900 + `isUniqueViolation` → 409/40900；`UpdateSite` 沿用 #2457 本地预检；`WxAccounts` 下发 `label`/`merchant_name`/`site_name`/`org_name` | `backend/handlers/site.go`、`backend/handlers/auth.go`（R2/R3/R4/R6） |
| Frontend | 小程序 `frontend-mobile/src/pages-weapp/account-select/AccountSelect.jsx` 与 PC `frontend-pc/src/pages/UserProfile.jsx` 直接渲染服务端组合标签/商户+网点，不再单用 `site_name` | R7/R8 静态结构断言 |

## Dependency Order / 验收规则

- 依赖 #2457：`status:ready` 视为已实现（Owner O4），本单 `UpdateSite` 预检来自 #2457；未在本单重复实现、未改动验收工具/规则。
- 未修改 sessionaudit / golden checklist / scanner / plan-lint / pre-ready 等验收规则。

## 人工 / 部署侧

- 存量重复数据对齐的执行与回执由 `[Ops-Followup of #2455]`（waitForConfirm，无 status:*）承载，关闭本单时创建；Developer 无生产权限，此处不声称已完成。

*Model: DeepSeek V4.1 Flash 1017*

## 本轮续跑动作（/work，Rev.6 收尾）

1. 修复 R10 不可重跑：`da26c4611` 在 `row_r10` 先 drop 本脚本自有的一次性 scratch 库再 clone（上一次中断残留导致 `42P04`，R10 产物无法再生成；不触碰任何业务库）。
2. 重跑 `bash scripts/verify-2455.sh r10` → **PASS**（`GATE_RESULT=PASS`、`P5=PASS`、`FULL_SUITE_EXIT=0`、`FAIL_COUNT=0`、`PANIC_COUNT=0`、`GATE_PLAN_SHA_MATCH=1`、`PLAN_SOURCE=PASS`），重新生成 `docs/evidence/2455/R10-gate.txt` 与 `docs/evidence/2455/pre-ready-2455.json`。
3. `docs(evidence)` 提交 `2a7317d42`；合并 `origin/develop`（docs-only）→ `d0675cf09`；已推送 `origin/issue-2455`。
4. push 后复验（`--dry-run`，`docs/evidence/2455/pre-ready-2455.json`（已入库；原 tmp 路径不入库））：`RESULT: PASS`，其中 `P13` 确认 fix commit 与证据产物位于 `origin/issue-2455@d0675cf09`，`P6/P12/P14/P17` 全 PASS；`P4/P5` 因 dry-run 跳过，真实全量 P5 结果见上节 R10。

*Model: DeepSeek V4.1 Flash 1017*


## 复核补记（Owner 督办，2026-11-29）

- 基线对齐：`git merge origin/develop` → **behind=0**（并入 develop 62+ 提交，含 29 个回填单）；
- 证据重新生成：r1–r9、r11 在合并后的树上重跑 **全 PASS**；r10 全量套件 **FULL_SUITE_EXIT=0 / FAIL_COUNT=0 / PANIC_COUNT=0**（handlers 827.884s、services 13.765s，均经 heavy-run host 锁）；
- 证据 provenance 统一锚定 `fix f66d3beaf`；`plan_source` 四源同 sha `329fc526b46172e5…`；
- 本轮 review 由 Owner 承担（见 `## Review Audit`）。

## Verification Matrix 状态（11 行）

| 变更点 | 状态 |
|---|---|
| R1 同商户网点名唯一索引 | PASS |
| R2 创建网点重名由 IAM 判定（Owner 裁 B） | PASS |
| R3 跨商户同名允许 + DB 层兜底 | PASS |
| R4 编辑网点同商户重名拦截（先于 IAM） | PASS |
| R5 存量重复清单报告（只读） | PASS |
| R6 身份上下文标签含商户名 + 网点名 | PASS |
| R7 小程序身份切换改用服务端 label | PASS |
| R8 PC 员工身份显示「商户 · 网点」 | PASS |
| R9 构建与定向回归 | PASS |
| R10 gate 四源一致 + 全量套件（读校验） | PASS |
| R11 SyncOrganizations 在唯一索引下的 tenant 纠正语义 | PASS |

## Work Summary — #2674 [Follow-up of #2477] 中转网点名称归一化 + IAM-first 改名

- commit: `16e982ec7`（fix）+ `093d89b09`（evidence）；分支 `issue-2674`，base `origin/develop@fbebac39`
- Remote: `remote: origin/issue-2674@093d89b09; fix=16e982ec7 pushed=yes; evidence=093d89b09 pushed=yes`
- Plan: `docs/evidence/2674/plan.md`（sha256=`bc0fd81de0cc7f1d3d41041be7c1f148142c46580f6be87b8214c8a5b6d3ad70`，最新 Accepted Plan 评论快照）

### 修改内容

| 文件 | 变更 |
|---|---|
| `backend/handlers/transit_site_admin.go` | 创建：`siteName := NormalizeSiteName(req.Name)`，归一化后为空 → `400/40002` 且在任何 IAM 调用之前返回；IAM 组织名与 `sites.name` 同写 `siteName`；删除「空则回落『中转网点』」兜底。改名：先 `First` 载入（不存在 → `404/40400`）；`rawChanged/nameChanged` 均以现值为基准；守卫（空名 / `org_id` 空 / `org_id == tenant_id`）全在 IAM 之前 → `400/40002`；`nameChanged` 才先写 IAM（有调用者令牌用 `UpdateOrganizationNameWithToken`，403 且持 `SysPermOrganizationUpdate` 位按 #2457 D3 降级服务凭据重试 + 审计日志），失败映射 `403/40301`、`404/40400`、`409/40900`、其余 `502/50000` 且不写本地；本地写失败且已改名 → `500/50000`「IAM 已改名，本地同步失败，请重试」 |
| `backend/handlers/transit_site_name_2674_test.go`（新） | 6 组定向用例（归一化口径 + 创建/改名/守卫/IAM 失败），自建 IAM recorder（记录建组织 body.name 与 `PUT /organizations/{id}` body.name，可注入 409/403） |
| `frontend-pc/src/pages/admin/transit/TransitCenter.jsx` | `handleSiteSubmit` 合并创建/编辑：非 `20000` → 错误提示且不关弹窗、不 `fetchAll`；`catch` 走 `userFacingErrorMessage` |
| `frontend-pc/tests/transitSiteSubmitWiring.test.mjs`（新） | 接线守卫（`node --test`），按 `handleSiteSubmit` 函数体切片断言，不整文件 grep |
| `docs/spec/api/api.md` | 网点创建章节追加 `注（#2674）`：中转网点共用归一化 + IAM-first 改名口径，含新增 `400/40002`、`409/40900` 分支 |
| `scripts/verify-2674.sh`（新） | Evidence Contract 执行器（r1–r9） |

### 验证层级（#70 / #2651）

- Go：`go build ./...`（backend 全包）+ handlers **定向回归**（`TestNormalize|TestCreateTransitName|TestUpdateTransitName|TestTransit*|TestCreateAdminTransitSiteValidation|TestUpdateAdminTransitSiteContactName|TestNormalizeSiteName2477|TestListControlledSitesExcludesTransit`，27.976s，全绿）。
- PC：`eslint src/pages/admin/transit/TransitCenter.jsx` + `vite build`（本轮 ✅，1m 2s）；`node --test` 接线守卫 4/4。
- 未跑全量 `go test ./...`：本单为 follow-up 子任务形态（Parent #2477 已合入 develop），按 #2651 定向测试 + 编译冒烟口径；全量批次 gate 由集成分支统一执行。

### 红绿实证

- 归一化（R1）：旧口径负例 `RED_OLD_TRIMSPACE_DISTINCT=1` — `strings.TrimSpace("中转\u3000\u3000网点")` = `"中转\u3000\u3000网点"`（全角空白保留）≠ `NormalizeSiteName(...)` = `"中转 网点"`；新口径 `GREEN_NORMALIZED_SAME=1` — `"中转\u3000\u3000网点"` 与 `" 中转\t网点 "` 归一后同串。→ 修复前空白变体在 IAM 侧是不同名字（视觉重名），修复后同串。
- 改名（R4/R6）：修复前 `UpdateAdminTransitSite` 只写本地（`IAM_PUT_CALLS=0`）；修复后 `IAM_PUT_CALLS=1` 且 IAM/本地同串；IAM 409/403 时本地不改（`*_LOCAL_UNCHANGED=1`）——修复前 IAM 失败路径不存在（压根不调 IAM）。
- PC 接线（R8）：修复前编辑分支 `await api.put(...)` 后无条件 `message.success('已更新')`（409 在传输层是**返回对象**，被当成成功）；修复后 `EDIT_CHECKS_CODE=1`、`SUCCESS_ONLY_ON_20000=1`。

### Accepted Plan 对照（4/4 变更点）

1. 创建归一化 + 空名先拒 + 两处同串 + 删除兜底 → 完成（R2/R3）。
2. 改名 IAM-first（载入/守卫/映射/本地失败重试口径）→ 完成（R4/R5/R6）。
3. PC 反馈合并 + `userFacingErrorMessage` + 接线守卫 → 完成（R8），并随 R9 构建验证。
4. `api.md` 追加 `注（#2674）` → 完成（见 diff）。

### 矩阵 n/n

- R1 归一化口径 → PASS → `docs/evidence/2674/R1-normalize.txt`
- R2 创建两处同串 → PASS → `docs/evidence/2674/R2-create.txt`
- R3 创建空名先拒 → PASS → `docs/evidence/2674/R3-create-empty.txt`
- R4 改名 IAM-first → PASS → `docs/evidence/2674/R4-rename.txt`
- R5 守卫与幂等 → PASS → `docs/evidence/2674/R5-guards.txt`
- R6 IAM 失败不落笔 → PASS → `docs/evidence/2674/R6-iam-failure.txt`
- R7 构建 + 定向回归 → PASS → `docs/evidence/2674/R7-go-gate.txt`
- R8 PC 接线守卫（`evidence_type: static`，D9 豁免）→ PASS → `docs/evidence/2674/R8-pc-wiring.txt`
- R9 PC lint + build → PASS → `docs/evidence/2674/R9-pc-build.txt`

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（7 token） | `docs/evidence/2674/R1-normalize.txt` |
| R2 | PASS（5 token） | `docs/evidence/2674/R2-create.txt` |
| R3 | PASS（5 token） | `docs/evidence/2674/R3-create-empty.txt` |
| R4 | PASS（5 token） | `docs/evidence/2674/R4-rename.txt` |
| R5 | PASS（7 token） | `docs/evidence/2674/R5-guards.txt` |
| R6 | PASS（6 token） | `docs/evidence/2674/R6-iam-failure.txt` |
| R7 | PASS（3 token） | `docs/evidence/2674/R7-go-gate.txt` |
| R8 | PASS（4 token） | `docs/evidence/2674/R8-pc-wiring.txt` |
| R9 | PASS（2 token） | `docs/evidence/2674/R9-pc-build.txt` |

`docs/evidence/2674/evidence.json`：9 行全部 `pass=true`、`dirty=false`、artifact 路径真实存在（P12）。

### G0 Golden Acceptance

| 行 | artifact | assertions |
|---|---|---|
| R1 | `R1-normalize.txt` | 7 token；负例 `RED_OLD_TRIMSPACE_DISTINCT=1` + `SPACE_SIGNIFICANT=1` |
| R2 | `R2-create.txt` | `HTTP=200` `IAM_CREATE_CALLS=1` `IAM_NAME=中转 网点` `LOCAL_NAME=中转 网点` `NAMES_EQUAL=1` |
| R3 | `R3-create-empty.txt` | `HTTP=400` `CODE=40002` `MSG_ZH=1` `IAM_CREATE_CALLS=0` `SITES=0` |
| R4 | `R4-rename.txt` | `HTTP=200` `IAM_PUT_CALLS=1` `RENAME_IAM_NAME=新 站` `RENAME_LOCAL_NAME=新 站` `NAMES_EQUAL=1` |
| R5 | `R5-guards.txt` | 空白变体 `VARIANT_IAM_PUT_CALLS=0` + `VARIANT_LOCAL_UNCHANGED=1`；未绑组织 `NOORG_*` |
| R6 | `R6-iam-failure.txt` | 409/40900 与 403/40301 且 `*_LOCAL_UNCHANGED=1` |
| R7 | `R7-go-gate.txt` | `GO_BUILD_OK=1` `GOFMT_DIFF=0` `GO_TEST_HANDLERS_OK=1` |
| R8 | `R8-pc-wiring.txt` | 4 token（函数体切片断言，非整文件 grep） |
| R9 | `R9-pc-build.txt` | `PC_LINT_OK=1` `PC_BUILD_OK=1` |

### 证据来源

| artifact | repo | build_version | fix commit | 生成方式 |
|---|---|---|---|---|
| R1–R6 | tuneloop | `1.0.16e982ec7` | `16e982ec744a70a0dfabfcd5eba1ba04f2e18d24` | `go test ./handlers -run ^<Test>$ -count=1 -v`（test DB `tuneloop_test_2674`） |
| R7 | tuneloop | `1.0.16e982ec7` | 同上 | `go build ./...` + `gofmt -l` + handlers 定向回归 |
| R8 | tuneloop | `1.0.16e982ec7` | 同上 | `node --test frontend-pc/tests/transitSiteSubmitWiring.test.mjs` |
| R9 | tuneloop | `1.0.16e982ec7` | 同上 | `npx eslint` + `vite build` |

所有产物首行 `# build=1.0.16e982ec7 # commit=16e982ec744a70a0dfabfcd5eba1ba04f2e18d24 # dirty=false`，在 fix commit 之后的干净树上生成（未含 `-dirty`）。

### Dependency Order / 验收规则

- `## Dependencies`：无（base 已含 #2477 的 `NormalizeSiteName`、#2457 的 IAM-first 改名、#2552 的中转组织域；开工前 `git grep -n NormalizeSiteName origin/develop` 已确认只有 `site.go` 2 处调用，本单新增 2 处 → 共 4 处，无第三套归一化实现）。
- 本单**未修改**任何验收工具/规则（`pre-ready-check.sh`、`sessionaudit`、golden checklist、scanner 规则均未动）。

### 同类路径对称扫描

- `NormalizeSiteName` 调用点：`git grep -n "NormalizeSiteName" backend` → `site.go`（CreateSite/UpdateSite）+ `transit_site_admin.go`（Create/UpdateAdminTransitSite，本单新增），**无第三套实现**。
- 中转网点其余写入点：`sites.name` 仅在 Create/Update 两个 handler 写入（`ListAdminTransitSites`/`DeleteAdminTransitSite` 与成员端点不写 name）→ 无遗漏入口。
- 「本地写了却不调 IAM」的同文件审计：`UpdateAdminTransitSite` 外，`DeleteAdminTransitSite` 只改 `status`（不属于组织名真值），`contact_name/address/phone` 无 IAM 对应字段 → 无需扩面。

### 证据真实性 / 持久化

全部证据落 `docs/evidence/2674/`（非 `tmp/`），并已随 evidence commit 推送到 `origin/issue-2674`；`tmp/` 仅存原始日志（`tmp/verify-2674-*.log`）。

*Model: DeepSeek V4.1 Flash 1017*

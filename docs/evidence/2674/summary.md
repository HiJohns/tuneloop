## Work Summary — #2674 [Follow-up of #2477] 中转网点名称归一化 + IAM-first 改名

- fix commit: 16e982ec7（`fix(issue-2674)`）；evidence commits: 093d89b09（产物 + evidence.json）、517eb14cb（本 Summary）
- Remote: remote: origin/issue-2674@517eb14cb; fix=16e982ec7 pushed=yes; evidence=517eb14cb pushed=yes
- Plan 快照：docs/evidence/2674/plan.md，sha256=bc0fd81de0cc7f1d3d41041be7c1f148142c46580f6be87b8214c8a5b6d3ad70（= 最新 Accepted Plan 评论）
- 分支 issue-2674，base origin/develop@fbebac39（含 #2477 的 NormalizeSiteName、#2457 的 IAM-first 改名、#2552 的中转组织域）

### 修改内容

| 文件 | 变更 |
|---|---|
| backend/handlers/transit_site_admin.go | 创建：siteName := NormalizeSiteName(req.Name)，归一化后为空 → 400/40002 且在任何 IAM 调用之前返回；IAM 组织名与本地 sites.name 同写 siteName；删除「空则回落『中转网点』」兜底。改名：先 First 载入（不存在 → 404/40400）；rawChanged/nameChanged 均以现值为基准；守卫（空名 / org_id 空 / org_id == tenant_id）全在 IAM 之前 → 400/40002；nameChanged 才先写 IAM（有调用者令牌用 UpdateOrganizationNameWithToken，403 且持 SysPermOrganizationUpdate 位按 #2457 D3 降级服务凭据重试 + 审计日志），失败映射 403/40301、404/40400、409/40900、其余 502/50000 且不写本地；本地写失败且已改名 → 500/50000「IAM 已改名，本地同步失败，请重试」 |
| backend/handlers/transit_site_name_2674_test.go（新） | 6 组定向用例（归一化口径 + 创建/改名/守卫/IAM 失败），自建 IAM recorder（记录建组织 body.name 与 PUT /organizations/{id} 的 body.name，可注入 409/403） |
| frontend-pc/src/pages/admin/transit/TransitCenter.jsx | handleSiteSubmit 合并创建/编辑：非 20000 → 错误提示且不关弹窗、不 fetchAll；catch 走 userFacingErrorMessage |
| frontend-pc/tests/transitSiteSubmitWiring.test.mjs（新） | 接线守卫（node --test），按 handleSiteSubmit 函数体切片断言，不整文件 grep |
| docs/spec/api/api.md | 网点创建章节追加「注（#2674）」：中转网点共用归一化 + IAM-first 改名口径，含新增 400/40002、409/40900 分支 |
| scripts/verify-2674.sh（新） | Evidence Contract 执行器（r1–r9） |

### 契约三向核对（P7）

| 维度 | Plan（Accepted Plan 变更点） | docs/spec/api/api.md | handler / 前端实现 |
|---|---|---|---|
| 创建：空名拒绝 | 归一化后为空 → 400/40002 且在 IAM 之前 | 「注（#2674）」创建段：400/40002「中转网点名称不能为空」，在租户校验与 IAM 之前 | CreateAdminTransitSite：siteName == "" → 400/40002（先于租户校验与 ResolveNamespacePrimaryOrg） |
| 创建：两处同串 | 同一归一化串写 IAM 组织名与 sites.name | 同上：同一归一化串写 IAM 组织名与该网点 sites.name | CreateOrganizationRequest.Name = siteName；models.Site{Name: siteName} |
| 改名：IAM-first | nameChanged 才调 IAM，失败不写本地 | 改名段：仅归一化后与现值不同才调 IAM；IAM 失败不落本地（40301/40400/40900/50000） | UpdateAdminTransitSite：UpdateOrganizationName(WithToken) 失败即 return，未写 updates["name"] |
| 改名：错误码 | 403/40301、404/40400、409/40900、502/50000、本地失败 500/50000 | 同上逐条列出 | switch on ErrIAMForbidden/ErrIAMOrgNotFound/ErrIAMOrgNameConflict/default；本地失败分支 message「IAM 已改名，本地同步失败，请重试」 |
| PC 反馈 | 非 20000 → 错误提示且不关弹窗；异常文案唯一出口 userFacingErrorMessage | §1.3（apiError 契约，409 返回对象 / 400 抛错）未改动，本单不新增 PC 契约字段 | TransitCenter.handleSiteSubmit：r.code !== 20000 → message.error + return；catch → userFacingErrorMessage |

### 验证层级（#70 / #2651）

- Go：backend `go build ./...`（全包）+ handlers 定向回归（R7，27.976s，全绿，含 #2477/#2552 既有用例）。
- PC：eslint（TransitCenter.jsx）+ vite build（R9）；node --test 接线守卫 4/4（R8）。
- 未跑全量 go test ./...：本单为 follow-up 子任务形态（Parent #2477 已合入 develop），按 #2651 口径执行「go build ./... + 定向测试 + 编译冒烟」；全量批次 gate 由集成分支统一执行。

### 红绿实证

- 归一化（R1）：负例 RED_OLD_TRIMSPACE_DISTINCT=1 —— strings.TrimSpace("中转\u3000\u3000网点") 保留全角空白，与 NormalizeSiteName 结果（"中转 网点"）不同串；正例 GREEN_NORMALIZED_SAME=1 —— "中转\u3000\u3000网点" 与 " 中转\t网点 " 归一后同串。即修复前「同一名称的不同空白变体」在 IAM 侧是不同组织名。
- 改名（R4/R6）：修复前 UpdateAdminTransitSite 只写本地（IAM_PUT_CALLS=0，单边改名）；修复后 IAM_PUT_CALLS=1 且两侧同串；IAM 409/403 时本地不改（*_LOCAL_UNCHANGED=1）——修复前根本不存在 IAM 失败分支。
- PC 接线（R8）：修复前编辑分支 await api.put(...) 后无条件 message.success('已更新')（409 在传输层是返回对象，被当成成功）；修复后 EDIT_CHECKS_CODE=1、SUCCESS_ONLY_ON_20000=1。

### Accepted Plan 对照（4/4 变更点）

1. 创建归一化 + 空名先拒 + 两处同串 + 删除兜底 → 完成（证据 R2/R3）。
2. 改名 IAM-first（载入 / 守卫 / 错误映射 / 本地失败可重试口径）→ 完成（证据 R4/R5/R6）。
3. PC 反馈合并 + userFacingErrorMessage + 接线守卫 → 完成（证据 R8、R9）。
4. docs/spec/api/api.md 追加「注（#2674）」→ 完成（见本单 diff）。

### 矩阵 n/n

- 归一化在中转样本上的口径（复用既有函数，不改实现） → PASS → docs/evidence/2674/R1-normalize.txt
- 创建：归一化名同时写 IAM 组织名与本地 sites.name → PASS → docs/evidence/2674/R2-create.txt
- 创建：归一化后为空在 IAM 之前拒绝 → PASS → docs/evidence/2674/R3-create-empty.txt
- 改名：IAM 先写、本地后写，两处同串 → PASS → docs/evidence/2674/R4-rename.txt
- 改名守卫与幂等（空名 / 空白变体 / 未绑组织） → PASS → docs/evidence/2674/R5-guards.txt
- 改名失败门禁：IAM 冲突/权限失败时本地不得落笔 → PASS → docs/evidence/2674/R6-iam-failure.txt
- 后端构建 + 定向回归（handlers 包 2674 用例 + #2477/#2552 既有用例） → PASS → docs/evidence/2674/R7-go-gate.txt
- PC 编辑/创建提交的失败分支接线（非 20000 → 错误提示且不关弹窗） → PASS → docs/evidence/2674/R8-pc-wiring.txt
- PC 构建（改动页可编译挂载） → PASS → docs/evidence/2674/R9-pc-build.txt

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS（7 token） | docs/evidence/2674/R1-normalize.txt |
| R2 | PASS（5 token） | docs/evidence/2674/R2-create.txt |
| R3 | PASS（5 token） | docs/evidence/2674/R3-create-empty.txt |
| R4 | PASS（5 token） | docs/evidence/2674/R4-rename.txt |
| R5 | PASS（7 token） | docs/evidence/2674/R5-guards.txt |
| R6 | PASS（6 token） | docs/evidence/2674/R6-iam-failure.txt |
| R7 | PASS（3 token） | docs/evidence/2674/R7-go-gate.txt |
| R8 | PASS（4 token） | docs/evidence/2674/R8-pc-wiring.txt |
| R9 | PASS（2 token） | docs/evidence/2674/R9-pc-build.txt |

docs/evidence/2674/evidence.json：9 行全部 pass=true、exit=0、dirty=false，artifact 路径真实存在（P12/P14）。

### G0 Golden Acceptance

| 行 | artifact | assertions |
|---|---|---|
| R1 | docs/evidence/2674/R1-normalize.txt | 7 token；负例 RED_OLD_TRIMSPACE_DISTINCT=1 + SPACE_SIGNIFICANT=1 |
| R2 | docs/evidence/2674/R2-create.txt | HTTP=200、IAM_CREATE_CALLS=1、IAM_NAME=中转 网点、LOCAL_NAME=中转 网点、NAMES_EQUAL=1 |
| R3 | docs/evidence/2674/R3-create-empty.txt | HTTP=400、CODE=40002、MSG_ZH=1、IAM_CREATE_CALLS=0、SITES=0 |
| R4 | docs/evidence/2674/R4-rename.txt | HTTP=200、IAM_PUT_CALLS=1、RENAME_IAM_NAME=新 站、RENAME_LOCAL_NAME=新 站、NAMES_EQUAL=1 |
| R5 | docs/evidence/2674/R5-guards.txt | 空白变体 VARIANT_IAM_PUT_CALLS=0 + VARIANT_LOCAL_UNCHANGED=1；未绑组织 NOORG_HTTP=400 + NOORG_CODE=40002 + NOORG_IAM_PUT_CALLS=0 |
| R6 | docs/evidence/2674/R6-iam-failure.txt | 409/40900 与 403/40301，且两条分支 *_LOCAL_UNCHANGED=1 |
| R7 | docs/evidence/2674/R7-go-gate.txt | GO_BUILD_OK=1、GOFMT_DIFF=0、GO_TEST_HANDLERS_OK=1 |
| R8 | docs/evidence/2674/R8-pc-wiring.txt | EDIT_CHECKS_CODE=1、CREATE_CHECKS_CODE=1、CATCH_USES_USER_FACING=1、SUCCESS_ONLY_ON_20000=1 |
| R9 | docs/evidence/2674/R9-pc-build.txt | PC_LINT_OK=1、PC_BUILD_OK=1 |

### 证据来源

| artifact | build_version | 生成方式 |
|---|---|---|
| docs/evidence/2674/R1-normalize.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestNormalizeTransitName2674$ -count=1 -v（测试库 tuneloop_test_2674） |
| docs/evidence/2674/R2-create.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestCreateTransitName2674_NormalizedBothSides$ -count=1 -v |
| docs/evidence/2674/R3-create-empty.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestCreateTransitName2674_EmptyRejected$ -count=1 -v |
| docs/evidence/2674/R4-rename.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestUpdateTransitName2674_IAMFirst$ -count=1 -v |
| docs/evidence/2674/R5-guards.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestUpdateTransitName2674_Guards$ -count=1 -v |
| docs/evidence/2674/R6-iam-failure.txt | 1.0.16e982ec7 | go test ./handlers -run ^TestUpdateTransitName2674_IAMFailureNoLocalWrite$ -count=1 -v |
| docs/evidence/2674/R7-go-gate.txt | 1.0.16e982ec7 | go build ./... + gofmt -l + handlers 定向回归 |
| docs/evidence/2674/R8-pc-wiring.txt | 1.0.16e982ec7 | node --test frontend-pc/tests/transitSiteSubmitWiring.test.mjs |
| docs/evidence/2674/R9-pc-build.txt | 1.0.16e982ec7 | npx eslint + vite build（frontend-pc） |

所有产物首行为 build=1.0.16e982ec7 / commit=16e982ec744a70a0dfabfcd5eba1ba04f2e18d24 / dirty=false，均在 fix commit 之后的干净树（排除 docs/evidence 与 tmp）上重新构建或运行后生成，无 -dirty 构建。

### Dependency Order / 验收规则

- Dependencies：无。开工前已核 git grep -n NormalizeSiteName origin/develop = 仅 backend/handlers/site.go 2 处调用；本单新增 2 处（共 4 处），无第三套归一化实现。
- 本单未修改任何验收工具或规则（pre-ready-check.sh、sessionaudit、golden checklist、scanner 规则均未动）。

### 同类路径对称扫描

- NormalizeSiteName 调用点：backend/handlers/site.go（CreateSite/UpdateSite）+ backend/handlers/transit_site_admin.go（Create/UpdateAdminTransitSite，本单新增），无第三套实现。
- 中转网点 sites.name 写入点：仅 Create/UpdateAdminTransitSite（List/Delete/成员端点不写 name）→ 无遗漏入口。
- 「只写本地不调 IAM」同文件审计：DeleteAdminTransitSite 只改 status（非组织名真值），contact_name/address/phone 无 IAM 对应字段 → 无需扩面。

### 证据真实性 / 持久化

全部证据落 docs/evidence/2674/（非 tmp/），并已随 evidence commit 推送到 origin/issue-2674；tmp/ 仅存原始日志（tmp/verify-2674-*.log）。

### Pre-ready Gate

- 命令：bash ~/.config/opencode/scripts/pre-ready-check.sh 2674 --summary-file docs/evidence/2674/summary.md --changed-files tmp/changed-2674.txt --affected-cmd "cd backend && go build ./..." --affected-cmd "cd backend && go test ./handlers -run ^(TestNormalizeTransitName2674|TestCreateTransitName2674_.*|TestUpdateTransitName2674_.*)$ -count=1" --fix-commit 16e982ec744a70a0dfabfcd5eba1ba04f2e18d24 --evidence-file docs/evidence/2674/evidence.json --gate-adapter go --gate-lock-scope host --allow-file docs/evidence/2674/claim-base.json --plan-hash bc0fd81de0cc7f1d3d41041be7c1f148142c46580f6be87b8214c8a5b6d3ad70 --report docs/evidence/2674/pre-ready-2674.json
- RESULT: PASS —— P1/P2/P3/P4/P6/P7/P9/P11/P12/P13/P14/P17/P18/P19 全部 PASS；P5 N/A（仓库根无 go.mod / package.json，后端全包构建由 P4 的 go build ./... 覆盖）；P8/P10/P15/P16 N/A（无 panel/clarify、无 aiaudit、计划无 Batch Gate Reference、无 UI render 行）。
- 报告：docs/evidence/2674/pre-ready-2674.json（overall=PASS，plan_sha256=bc0fd81d…，config_sha=1e36c846…，provenance commit=16e982ec7…，dirty=false）。

*Model: DeepSeek V4.1 Flash 1017*

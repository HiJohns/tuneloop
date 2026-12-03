## Accepted Plan (Rev 1) — #2939 网点成员管理「添加成员」40311 引导可达（403 抛错 → 申请加入确认框）

Tags: bug, code:frontend, doc

> **Architect 裁定摘要**
>
> 1. **根因已在 #2934 Round 1 审计中定案**（Bug 2）：`40311` 由后端以 **HTTP 403** 返回
>    （`backend/handlers/site_member_common.go:222-231`、`:365-375`），PC 传输层
>    `services/apiError.js:57-64` 对 403 返回 `kind: 'throw'`，于是
>    `SiteMemberManagement.jsx:233/297` 的 `response.code === 40311` 分支**永不可达**，
>    最终被 `:312` 的 `catch { message.error('操作失败') }` 吞成通用 toast。
>    `40911` 是 **HTTP 409**（`site_member.go:96-112`）→ `kind: 'result'`，响应分支**可达**，
>    本单只保证它不回归。
> 2. **修复位置在 catch 侧**，不在传输层：`apiError.js` 的 403 → throw 契约是 #2563 的
>    全站不变量，不得为单页回退（回退会让 256 个无 else 分支的调用点静默成功，违红线）。
> 3. **判定与 payload 派生抽成纯函数** `frontend-pc/src/utils/siteMemberApply.js`
>    （`isNeedApplyError` + `buildSiteApplyPayload`），可 `node --test` 断言；
>    组件只做接线。这是 Owner 在本单正文第 2 条给出的可接受证据形态。
> 4. **既有响应分支保持**（`response.code === 40311 || response.code === 40911`）：
>    它是 409/结果型路径的唯一入口，本单**不删除、不翻转**（见 §3 F1）。
> 5. **文档**：`docs/spec/ui/ui.md` §3.28.4 补运行时路径（403 抛错 → catch 判定；409 走响应对象），
>    §3.30 补一条与运行时一致的入口说明。`docs/spec/api/api.md` 的表格结构破损属 #2934 范围，本单不动。
> 6. **回归**：修前（`response.code` only）在 403 抛错 fixture 上必失败 → 红绿可证（§3 F2）。

### 0. 现状判定（develop @ `07d6be1f6`，逐行实测）

| # | 位置 | 现状 | 可达性 |
|---|---|---|---|
| 1 | `frontend-pc/src/services/api.js:330-337` | 非 2xx → `resolveHttpFailure(status, payload)`；`result` 返回、`throw` 抛出 | 403/400/5xx 走 throw；404/409 走 result |
| 2 | `frontend-pc/src/services/apiError.js:39-46` | 404 → `{code:40400}` 对象 | result |
| 3 | `frontend-pc/src/services/apiError.js:49-60` | 409 → `{code: body.code \|\| 40900}` 对象 | result（40911 可达） |
| 4 | `frontend-pc/src/services/apiError.js:62-70` | 其余（400/403/429/5xx）→ `Error(name='ApiError')` + `code/status/data` | throw |
| 5 | `backend/handlers/site_member_common.go:222-231` | `new_users` + 非 adminLevel → **403** + `code=40311` + `data.need_apply` | 403 → throw |
| 6 | `backend/handlers/site_member_common.go:365-375` | `user_ids`（existing）+ 非本商户成员 → **403** + `code=40311` | 403 → throw |
| 7 | `backend/handlers/site_member.go:96-112` | 跨租户 direct bind → **409** + `code=40911` + `data.need_invite` | 409 → result |
| 8 | `frontend-pc/src/components/SiteMemberManagement.jsx:233` | existing 分支 `response.code === 40311 \|\| 40911` | **40311 不可达**（缺陷） |
| 9 | `frontend-pc/src/components/SiteMemberManagement.jsx:297` | new_users 分支同上 | **40311 不可达**（缺陷） |
| 10 | `frontend-pc/src/components/SiteMemberManagement.jsx:312` | `catch { message.error('操作失败') }` | 40311 落此处（静默化：丢后端原因） |
| 11 | `docs/spec/ui/ui.md:3974-3977`（§3.28.4） | 宣称 40311 → 确认框 → `POST /api/sites/:id/members/apply` | 与运行时不一致（本单修正） |
| 12 | `docs/spec/ui/ui.md:4019-4033`（§3.30） | 人员入口/dialog 口径 | 补运行时路径说明 |

### 1. Input Truth & Tool Preflight

- **Source of truth**：后端错误码与 HTTP status 以 `backend/handlers/site_member_common.go`、
  `site_member.go` 的实际 `c.JSON(status, …)` 为准；传输层形态以 `services/apiError.js` 的
  `resolveHttpFailure` 为准；文档以 `docs/spec/ui/ui.md` §3.28.4/§3.30 为准。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，不猜、不扩围）：
  1. `grep -n "code\":    40311" backend/handlers/site_member_common.go` 命中 2 处（P2/P3）；
  2. `sed -n '62,70p' frontend-pc/src/services/apiError.js` 仍为 `kind: 'throw'` 且带 `code`；
  3. `grep -n "response.code === 40311" frontend-pc/src/components/SiteMemberManagement.jsx`
     仍为 2 处（本单只加 catch 判定，不删响应分支）；
  4. `docs/spec/ui/ui.md` §3.28.4 仍含「`40311`（`data.need_apply=true`」句子。
- **损坏输入拒绝**：`apiError.js` 若已被改成 403 返回对象（与 #2563 契约相反）→ 本单前提失效，
  停止并回 Architect（不在本单改传输层）；`SiteMemberManagement.jsx` 若已删除 `promptApply` →
  计划前提失效，回 Architect 重写计划。
- **工具盲区（显式登记）**：
  1. 组件无 React 测试运行器（`frontend-pc/package.json` 无 test script、无 `@testing-library`），
     因此「点击 → 确认框」的真实渲染**不在本单证据内**，以纯函数 + 源码结构断言 + 部署侧回评覆盖
     （Decision Lock D6）。
  2. 源码结构断言（R2）只证明「接线存在且顺序正确」，不证明浏览器实际弹窗；真实弹窗由 Owner
     回评（§14）。
  3. 反引号/正则无法证明 `promptApply` 内部 `Modal.confirm` 的文案渲染；该文案未改动。
- **禁止**：正则批量改码；改 `apiError.js` 的 403 契约；改 `promptApply` 文案；新增第三方依赖。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `frontend-pc/src/utils/siteMemberApply.js`（新增） | 导出 `NEED_APPLY_CODES = [40311, 40911]`、`isNeedApplyError(error)`（仅 `name==='ApiError'` 且 code ∈ 集合 → true；null/非对象/无 code/非数字 → false，不抛错）、`buildSiteApplyPayload({formMode, phone, email, username, role})`（existing 取 `phone → email → username`，new 取 `phone → email`，全部 `trim`，返回 `{identifier, role}`） |
| C2 | `frontend-pc/src/components/SiteMemberManagement.jsx` | ① 引入上述两函数 + `userFacingErrorMessage`；② `handleSubmit` 的 `catch (error)` 改为：`isNeedApplyError(error)` → `promptApply(buildSiteApplyPayload{…})`（selectedRole，formMode/phone/email/username 取当前 state）；否则 `message.error(userFacingErrorMessage(error, '操作失败'))`；③ 既有 233/297 响应分支改用 `buildSiteApplyPayload`（同一口径，不删分支） |
| C3 | `frontend-pc/tests/siteMemberApply-2939.test.mjs`（新增） | R1 运行时 fixture（见 §4/§5），末尾打印 token 行 |
| C4 | `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`（新增） | R2 源码结构断言 + import 解析检查，末尾打印 token 行 |
| C5 | `docs/spec/ui/ui.md` | §3.28.4 增补运行时路径与 payload 口径；§3.30 增补一条网点成员管理 40311/40911 入口说明 |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `SiteMemberManagement.jsx:233/297` 的 `response.code === 40311 \|\| 40911` | 40911 可达、40311 不可达 | **保持**（不删、不改判定）；另在 catch 增加 throw 路径判定 | 409 仍走 result（`apiError.js:49-60`）；删掉会造成 40911 回归 |
| F2 | `apiError.js` 403 → `kind:'throw'`（#2563 契约） | `status === 404/409` 才 result | **保持**（本单不改传输层） | 改它会令 256 个无 else 分支调用点静默成功（红线） |
| F3 | 修前 catch `message.error('操作失败')` 无差别吞错 | 40311 也显示「操作失败」 | **翻转**：40311 → 确认框；其它 → `userFacingErrorMessage` 透出 | 本单正文第 1 条（禁止静默） |
| F4 | `frontend-pc/tests/catchGuardWiring-2700.test.mjs` 的 RAW_RE 口径（catch 内不得直出 `e.message`） | 既有守卫只覆盖 3 个站点 | **扩展**：本单新增 catch 也用 `userFacingErrorMessage`，R2 对同站点做同口径断言 | #2700 / `docs/spec/api/api.md` §1.3 |
| F5 | `frontend-pc/tests/siteFormConflictWiring.test.mjs` 的 `SiteManagement.jsx` 断言 | 不涉及 SiteMemberManagement | **保持**（不改） | 无交叉 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 传输层判定 + payload 派生纯函数 | `frontend-pc/src/utils/siteMemberApply.js` | `cd frontend-pc && node --test tests/siteMemberApply-2939.test.mjs` | 修后工作树；fixture：403+40311（throw）、403+40301、400+40002、409+40911（result）、TypeError 断网、null、非 ApiError 对象、existing/new 三种 identifier 来源 | Node 运行时（纯函数，无 DOM/无网络） | 全部 fixture 匹配；token 见 §5 R1 断言列；修前实现（只看 `response.code`）在 403 fixture 上返回 false → 红绿可证 | R1 |
| R2 handleSubmit catch 接线（确认框引导 + 错误透出） | `frontend-pc/src/components/SiteMemberManagement.jsx` | `cd frontend-pc && node --test tests/siteMemberApplyWiring-2939.test.mjs` | 修后工作树；catch 段源码 | PC 页面源码（静态结构断言，沿用 #2609/#2700 口径） | `WIRING_CATCH_GUARD=1`、`WIRING_CATCH_PROMPTAPPLY=1`、`WIRING_CATCH_SURFACE_MESSAGE=1`、`WIRING_CATCH_RAW_MESSAGE=0`、`WIRING_RESPONSE_BRANCH_KEPT=1`、`WIRING_IMPORT_RESOLVES=1` | R2 |
| R3 lint（改动文件 0 error） | `frontend-pc/src/components/SiteMemberManagement.jsx`、`frontend-pc/src/utils/siteMemberApply.js` | `cd frontend-pc && npx eslint <两个改动文件>` | 修后工作树 | PC（Node 侧 eslint） | `ESLINT_EXIT=0`、无 `error` 行（`no-undef` 为 0） | R3 |
| R4 文档口径与运行时一致 | `docs/spec/ui/ui.md` | `grep -n 'isNeedApplyError' docs/spec/ui/ui.md` | 修后工作树 | 文档 | §3.28.4 含 403 抛错 → catch 判定 + 409 结果对象两条路径与 `POST /api/sites/:id/members/apply`；§3.30 含同一入口说明；**不再出现**「当前 UI 显示错误提示」这类临时表述 | R4 |
| R5 pre-ready 门禁（P12 合同完整、P13 push、P14 provenance） | `docs/evidence/2939/pre-ready-2939.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2939 --summary-file docs/evidence/2939/work-summary.md --changed-files docs/evidence/2939/changed-files.txt --evidence-file docs/evidence/2939/evidence.json --report docs/evidence/2939/pre-ready-2939.json` | 修后 HEAD（干净树，分支已 push `origin/issue-2939`） | 仓库 + 门禁 | `RESULT: PASS`、`fail=0`、P12/P13/P14 为 PASS、P5 为 `na`（子任务，全量 gate 归父/批次） | R5 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `cd frontend-pc && node --test tests/siteMemberApply-2939.test.mjs > ../docs/evidence/2939/R1-site-member-apply.txt 2>&1` | `docs/evidence/2939/R1-site-member-apply.txt` | 命令 exit 0；产物含 `NEEDAPPLY_40311_THROW_TRUE=1`、`NEEDAPPLY_40311_TRANSPORT_KIND=throw`、`NEEDAPPLY_40301_FALSE=1`、`NEEDAPPLY_40002_FALSE=1`、`NEEDAPPLY_409_RESULT_FALSE=1`、`NEEDAPPLY_NETWORK_FALSE=1`、`NEEDAPPLY_NULL_FALSE=1`、`NEEDAPPLY_PLAIN_OBJ_FALSE=1`、`IDENT_EXISTING_PHONE=1`、`IDENT_EXISTING_USERNAME=1`、`IDENT_NEW_EMAIL=1`、`IDENT_NEW_IGNORES_USERNAME=1`、`ROLE_PASSTHROUGH=1`、`NAIVE_IMPL_BLIND=1` | 14 个 token 全部为期望值，`node --test` 0 fail | 任一 token 不符合期望；判定未覆盖 throw 路径；`node --test` 非 0；fixture 无法区分旧实现（红绿失效） | dev |
| R2 | `cd frontend-pc && node --test tests/siteMemberApplyWiring-2939.test.mjs > ../docs/evidence/2939/R2-wiring.txt 2>&1` | `docs/evidence/2939/R2-wiring.txt` | 命令 exit 0；产物含 `WIRING_IMPORT_RESOLVES=1`、`WIRING_CATCH_GUARD=1`、`WIRING_CATCH_PROMPTAPPLY=1`、`WIRING_CATCH_SURFACE_MESSAGE=1`、`WIRING_CATCH_RAW_MESSAGE=0`、`WIRING_RESPONSE_BRANCH_KEPT=1`、`WIRING_GUARD_BEFORE_FALLBACK=1` | 7 个 token 全部为期望值 | 任一 token 与期望相反（catch 内裸 `.message`、响应分支被删）、或 `node --test` 非 0、或 import 路径不可解析 | dev |
| R3 | `cd frontend-pc && npx eslint src/components/SiteMemberManagement.jsx src/utils/siteMemberApply.js > ../docs/evidence/2939/R3-eslint.txt 2>&1 && echo "ESLINT_EXIT=0" >> ../docs/evidence/2939/R3-eslint.txt` | `docs/evidence/2939/R3-eslint.txt` | 命令 exit 0；产物含 `ESLINT_EXIT=0`；产物不含 ` error ` 行 | `ESLINT_EXIT=0` 且 0 error（`no-undef` 0） | 出现任何 error 行、或 eslint 非 0（`&&` 短路时无 `ESLINT_EXIT=0`）、或 `no-undef` 命中 | dev |
| R4 | `grep -n 'isNeedApplyError' docs/spec/ui/ui.md > docs/evidence/2939/R4-ui-spec.txt 2>&1 && grep -n '40911' docs/spec/ui/ui.md >> docs/evidence/2939/R4-ui-spec.txt 2>&1 && grep -n 'members/apply' docs/spec/ui/ui.md >> docs/evidence/2939/R4-ui-spec.txt 2>&1` | `docs/evidence/2939/R4-ui-spec.txt` | 命令 exit 0；产物含 `isNeedApplyError`、`40311`、`ApiError`、`40911`、`members/apply`；产物不含 `当前 UI 显示错误提示` | 5 条正向 marker 成立 | 任一 marker 缺失、或出现 `当前 UI 显示错误提示`（临时表述未清理）、或 grep 非 0 | dev |
| R5 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2939 --summary-file docs/evidence/2939/work-summary.md --changed-files docs/evidence/2939/changed-files.txt --evidence-file docs/evidence/2939/evidence.json --report docs/evidence/2939/pre-ready-2939.json` | `docs/evidence/2939/pre-ready-2939.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 为 NA | gate 0 FAIL | 任一 P FAIL（P12 缺行/多行、P13 未 push、P14 provenance 失配）→ FAIL | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 8 类异常输入（403+40311、403+40301、400+40002、409+40911-result、TypeError、null、非 ApiError 对象、plain 40311）+ 4 类 payload 输入（existing 手机号/回退 username、new 邮箱、new 忽略 username） | `frontend-pc/src/utils/siteMemberApply.js` 的 `isNeedApplyError` / `buildSiteApplyPayload` | `docs/evidence/2939/R1-site-member-apply.txt` | 14 token 逐条相等；`node --test` 0 fail | 任一 false-positive（40301/40002/网络错误被判 need-apply）或红绿无法区分旧实现 |
| R2 | 提交态 `SiteMemberManagement.jsx` 源码（catch 段 + import 段） | `handleSubmit` 的 `catch (error) { … }` | `docs/evidence/2939/R2-wiring.txt` | 7 token 逐条相等；catch 内先 `isNeedApplyError` 后 `userFacingErrorMessage`（顺序由 `WIRING_GUARD_BEFORE_FALLBACK` 钉死） | token 与期望相反（catch 内裸 `.message`、或删掉 40911 响应分支） |
| R3 | 修后两个改动源文件 | `npx eslint`（PC 项目根） | `docs/evidence/2939/R3-eslint.txt` | `ESLINT_EXIT=0` 且 0 error | 任一 error 行，含 `no-undef` |
| R4 | 修后 `docs/spec/ui/ui.md` | `grep -nE` 文本口径提取 | `docs/evidence/2939/R4-ui-spec.txt` | 正向 5 token + 负向 1 token | 出现「当前 UI 显示错误提示」或缺失 403 抛错路径 |
| R5 | 修后 HEAD 干净树 + 已 push `origin/issue-2939` | `pre-ready-check.sh`（P12/P13/P14） | `docs/evidence/2939/pre-ready-2939.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2939/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/2939/R1-site-member-apply.txt`
  - `docs/evidence/2939/R2-wiring.txt`
  - `docs/evidence/2939/R3-eslint.txt`
  - `docs/evidence/2939/R4-ui-spec.txt`
  - `docs/evidence/2939/pre-ready-2939.json`
- 自由产物（非合同产物，供人读）：`docs/evidence/2939/evidence.json`、`docs/evidence/2939/plan.md`、
  `docs/evidence/2939/work-summary.md`、`docs/evidence/2939/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | `node --test` 纯函数运行时语义（无 DOM、无网络） |
| R2 | static | 源码结构断言（catch 接线/顺序/响应分支保留）；UI 真实弹窗不在本单证据内（D6） |
| R3 | static | eslint 解析 + 规则（含 JSX 语法） |
| R4 | doc | 文档文本口径断言 |
| R5 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | **不在传输层**把 403 改成返回对象；判定放 catch | #2563 契约为全站不变量；回退会造成 256 个调用点静默成功（红线）。Owner 在 #2934 Round 1 Bug 2 的 Expected ② 已锁定该方向 |
| D2 | `40911` 双语义（用户名冲突 / 跨租户 direct bind）在本页按 need-apply 处理，与现状一致 | `utils/formConflict.js:10-19` 已注明该页在 rubric 之前专用分支拦截；本单不改 rubric 白名单 |
| D3 | `identifier` 口径沿用现状（existing: 手机号→邮箱→username；new: 手机号→邮箱）。**不新增** `existingUser.*` 回退（避免把 name 当 identifier 传给 apply 端点） | 现状一致优先；若 existing 用户无手机号/邮箱属数据缺陷，另立 Issue，不在本单扩围 |
| D4 | 文档口径：`historical_baseline` = 现存 §3.28.4 宣称「40311 直接弹框」；`target_semantics` = 403 抛错 → catch 判定后弹框。本单以 target_semantics 收口，并保留 409 result 路径说明 | 本计划锁定 |
| D5 | 全量 `npm run build` 与父/批次 gate 归父单 #2934 的 audit/batch 门禁；本单为子任务，只跑定向 eslint + `node --test`（#2651 吞吐规则） | 本计划锁定 |
| D6 | **UI 证据形态 Owner 豁免（UI static exemption）**：Owner 在本单正文「验收要求」明确接受 `node --test` 纯函数断言 + `npx eslint`，真实弹窗由预生产回评覆盖。故 R2 以 `evidence_type: static` + Architect 批准通过 E_UI_EVIDENCE | Owner（#2939 正文）/ Architect |
| D7 | 文档行争用：#2934 的 fixreview 会先改同一 §3.30 行（可能写入「引导申请见 #2939」）。**合并顺序建议 #2934 先**；若冲突，以本单修后运行时为准（保留本单措辞），并在 Work Summary 记录 | Architect；不设为硬依赖（代码修复互不依赖） |
| D8 | `promptApply` 文案、`applySiteMembership` 端点、`pending_approval` 流程均不改 | 无需求变更 |

### 10. Out of Scope

- `backend/**` 任何改动（40311/40911 的 status 与 code 保持不变）。
- `frontend-pc/src/services/apiError.js` 的 403 → throw 契约（#2563）。
- `MerchantMemberManagement.jsx` / `StaffManagement.jsx` 的 40301/40911 分支（#2934 范围）。
- 中转中心（`TransitCenter.jsx`，`membersBase=/admin/transit-sites`）：后端对 `site.Type == "transit"`
  不做 #2114 门控，40311 **构造上不可达**；该页复用本组件即自动获得 catch 保护，但不为其新增证据行。
- `docs/spec/api/api.md` §10.18.1 的表格结构破损、`StaffManagement.jsx` 死分支与过期注释、基线红测试清单 → 均由 #2934 收口，**排除**在本单之外。
- `identifier` 为空的既有数据缺陷（D3）不新增回退；如观察到真实故障另立 Issue。

### 11. Bug Reflection Matrix

| # | 维度 | 结论 |
|---|---|---|
| B1 | 缺陷现象 | 网点管理员为「未注册/非本商户成员」添加成员 → 只看到「操作失败」，无「是否提出加入申请？」确认框 |
| B2 | 直接原因 | `handleSubmit` 的 catch 无差别 `message.error('操作失败')`；40311 以 403 抛出后在此被吞 |
| B3 | 根因（层次） | 「响应码分支」与「传输层异常分支」两套错误形态（result vs throw，#2563）在组件内只覆盖了前者 |
| B4 | 为何测试没抓到 | 该组件无测试运行器；既有测试只覆盖纯函数与页面级结构，未覆盖本组件 catch |
| B5 | 同类站点扫描 | `grep -rn "40311" frontend-pc/src frontend-mobile/src` → 仅 `SiteMemberManagement.jsx:233/297` 两处（本单全部覆盖）；无其他消费者 |
| B6 | 修复口径 | catch 侧 `isNeedApplyError(error)`（仅 ApiError + 40311/40911）→ `promptApply`；其余透出 `userFacingErrorMessage` |
| B7 | 回归防线 | R1 以「旧实现 + 403 fixture」为负例（`NAIVE_IMPL_BLIND`）；R2 钉死 catch 内顺序与无裸 `.message` |
| B8 | 残留风险 | 真实弹窗渲染与 `pending_approval` 落库未在自动化内 → 预生产回评（§14）；`identifier` 为空的数据缺陷见 D3 |

### 12. 验收要点（开发自检 4 项）

1. 40311（403）→ 确认框；40002/50000/断网 → 后端可读文案或「操作失败」（不得再一律「操作失败」）。
2. 40911（409）仍走原响应分支（回归不变）。
3. `npx eslint` 两个改动文件 0 error。
4. `docs/spec/ui/ui.md` 与运行时一致（403 抛错路径写清）。

### 12.5 Core Update [Core Update Required]

核心文档（`AGENTS.md` → `## Core Documents` 中的 `docs/spec/ui/ui.md`）变更：

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md`（§3.28.4 网点成员管理 P2/P3 申请弹窗） | 宣称「后端返回 `40311` → 弹出确认框」，未写传输层形态，运行时曾不可达 | 补写：`40311` 由 HTTP **403** 返回 → `services/apiError.js` 抛 `ApiError(code=40311)` → `siteMemberApply.js::isNeedApplyError` 在 catch 侧判定 → 确认框；`40911`（**409** 结果对象）走响应分支同样弹框；其它错误经 `userFacingErrorMessage` 透出后端可读 `message`；确认后 `POST /api/sites/:id/members/apply {identifier, role}` | 文档承诺必须与运行时一致（#2934 Round 1 审计 Bug 2）；本单把运行时装到文档承诺上，并写清两条错误形态 |
| `docs/spec/ui/ui.md`（§3.30 人员创建/邀请与重置入口） | 只有「403 文案」一条 | 增补一条：网点成员管理「添加成员」遇 `40311`/`40911` 弹出「是否提出加入申请？」确认框（403 抛错 + 409 结果对象两条路径，详见 §3.28.4） | 使 §3.30 的入口口径可被运维/测试按图索骥，避免再次出现「文档说得到、页面点不到」 |

### 13. Files（变更文件清单）

- `frontend-pc/src/utils/siteMemberApply.js`
- `frontend-pc/src/components/SiteMemberManagement.jsx`
- `frontend-pc/tests/siteMemberApply-2939.test.mjs`
- `frontend-pc/tests/siteMemberApplyWiring-2939.test.mjs`
- `docs/spec/ui/ui.md`
- `docs/evidence/2939/R1-site-member-apply.txt`
- `docs/evidence/2939/R2-wiring.txt`
- `docs/evidence/2939/R3-eslint.txt`
- `docs/evidence/2939/R4-ui-spec.txt`
- `docs/evidence/2939/pre-ready-2939.json`
- `docs/evidence/2939/evidence.json`
- `docs/evidence/2939/plan.md`
- `docs/evidence/2939/work-summary.md`
- `docs/evidence/2939/changed-files.txt`

### Workload

- Size: M
- Basis: 5 个实现/文档文件（2 源码 + 2 测试 + 1 文档）+ 5 条证据行；无 migration、无契约变更、无外部依赖
- Confidence: high

### 14. 部署侧回评（不作为本单代码完成条件，按 #2810/新跟踪单处理）

- 预生产 `preweb` 用 `haidian_admin`（或等权网点管理员）走
  「/staff → 网点成员管理 → 添加成员（未注册手机号）」，确认弹出「需要商户管理员同意…是否提出加入申请？」，
  确认后 `pending_approval` 落库、商户管理员「邀请管理」可见。
- 该项属部署侧回评（Developer 无预生产账号操作权限），按 `prompts/instructions.md` §7.2 Step 5.5 / 2b
  由 audit 收口时建 `[Ops-Followup of #2939]` 跟踪单，不在本单伪造证据。

*Model: DeepSeek V4.1 Flash 1017*


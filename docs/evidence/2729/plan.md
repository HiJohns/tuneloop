## Accepted Plan — #2729 [Bug] 40911 未纳入可纠正冲突 + 重复关联文案误导｜Rev.1

Tags: bug, code:go, code:js

### 现状核对（`origin/develop` 2026-11-30，`ee36c746b`）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 业务可纠正冲突白名单唯一 owner 为 `BUSINESS_CORRECTABLE_CODES = [40002, 40004, 40005, 40900]`，**不含** `40911/40913/40914` | `frontend-pc/src/utils/formConflict.js:8` |
| 2 | `POST /api/users` 先做**租户内**本地唯一校验（命中 → `409/40900` + `data[]` 冲突成员），本地通过后 IAM 再按 **namespace 级**唯一性拒绝 → `respondIAMCreateConflict` 返回 `409/40911`（用户名）/`40913`（手机号）/`40914`（邮箱）+ 中文具体原因 | `backend/handlers/user_staff.go:255-300`（本地校验）、`:430-445`（IAM 分支）、`:2666-2700`（映射） |
| 3 | 传输层 409 一律返回对象并经 `resolveErrorMessage` 中文化：ASCII-only 的 message 被 L2 丢弃 → L3 `ERROR_CODE_MAP[40900] = '数据冲突，请刷新后重试'` | `frontend-pc/src/services/apiError.js:39-50`、`frontend-pc/src/services/errorMessages.js:32` |
| 4 | 维修师档案重复关联返回 **英文** message `technician profile already exists` + `409/40900` → 事实 3 的链路把真实原因换成通用「请刷新后重试」 | `backend/handlers/technician_profile.go:171` |
| 5 | 平台员工创建/禁用失败把 IAM 原始错误 `err.Error()` 直接作为 `409/40900` 的 message（同类 ASCII 泄漏形态，落在同一用户面「平台管理 → 人员类新建」） | `backend/handlers/platform_staff.go:186`、`:201`、`:271` |
| 6 | 三个消费页已具备 rubric + 共享 `FormConflictAlert`（无需新增页面逻辑，只差码集合与后端文案）：人员管理 `POST /users`、平台员工管理 `POST /admin/platform-staff`、维修师档案 `POST /technician-profiles` | `frontend-pc/src/pages/StaffManagement.jsx:361-374`、`frontend-pc/src/pages/admin/platform-staff/index.jsx:75-80`、`frontend-pc/src/pages/System/TechnicianProfiles.jsx:118-131` |
| 7 | `40911` 语义**双载**：`respondIAMCreateConflict`（用户名冲突，可改输入）与 `site_member.go`/`merchant_member.go` 的「跨租户禁止 direct bind」（`data.need_invite`，需邀请而非改输入）；后者两页已有专用分支先拦截 | `backend/handlers/site_member.go:110`、`backend/handlers/merchant_member.go:373`、`frontend-pc/src/components/SiteMemberManagement.jsx:230`、`:294`、`frontend-pc/src/components/MerchantMemberManagement.jsx:236-247` |
| 8 | `40910`（未细分 IAM 冲突）/`40901`/`40902` 均要求「本人登录自助加入/既有账户 Modal」，**不是**改输入即可重试 → 保持排除 | `backend/handlers/user_staff.go:2696`、`frontend-pc/src/utils/formConflict.js:6-8` 注释 |
| 9 | 现有 40911 后端断言已是中文（`用户名`），红样只在**前端判定**：`isBusinessCorrectableConflict({code:40911}) === false` | `backend/handlers/staff_create_iam_conflict_2243_test.go:163-167`、`frontend-pc/tests/formConflict.test.mjs` |
| 10 | 文档口径现状：白名单句只列 4 码；码表已有 40911/40913/40914 行但未写「双语义」；ui.md 冲突提示行只写 `40900` | `docs/spec/api/api.md:52`、`:8085-8088`、`:8200`、`docs/spec/ui/ui.md:2690` |

**结论**：① 的修复点在前端**码集合**（白名单唯一 owner）；② 与事实 5 的修复点在后端**文案**（保持 HTTP/code 基线，只换固定中文，诊断只进日志）。

### 变更点

1. **共享 rubric（唯一 owner）** `frontend-pc/src/utils/formConflict.js`
   - `BUSINESS_CORRECTABLE_CODES` 追加 `40911`（用户名/登录名冲突）、`40913`（手机号冲突）、`40914`（邮箱冲突）；注释写明 40911 双语义由调用页先拦截 `need_invite`、`40910/40901/40902` 仍排除的理由。
   - `conflictText(result, fallback)` 增加「必须含 CJK」守卫：ASCII-only message（英文/上游诊断串）一律回落调用点中文兜底（同 `#2504` ASCII 不外溢口径），CJK 具体原因仍逐字优先。

2. **维修师档案重复关联文案** `backend/handlers/technician_profile.go:171`
   - `409/40900` + 固定中文 `该员工已是本商户的维修师，请选择其他人`（与前端兜底逐字一致）；不含「请刷新后重试」、不含 ASCII、不拼接 `err.Error()`。

3. **平台员工 IAM 失败文案** `backend/handlers/platform_staff.go:186`、`:201`、`:271`
   - 三处 `err.Error()` 改为固定中文（创建 ×2 统一一句 `该用户名、手机号或邮箱已被使用，请修改后重试`；禁用 `禁用平台员工失败：身份服务解绑未成功，请稍后重试`），HTTP/code 基线不变（`409/40900`），原始错误仍 `log.Printf` 保留诊断。
   - `result.Conflict` 分支（`:189-195`）文案与创建失败分支统一为同一句，避免同一表单出现两种措辞。

4. **测试**
   - `frontend-pc/tests/formConflict.test.mjs`：新增 40911/40913/40914 → true、40910 → false、ASCII message → 回落兜底、CJK 保留、`409 + 中文具体原因` 经 `resolveHttpFailure` 后 `conflictText` 逐字命中（维修师重复关联文案）用例；断言行首 token 供证据脚本 grep。
   - `backend/handlers/conflict_copy_2729_test.go`（新增）：生产入口夹具——
     - `POST /technician-profiles` 同用户二次创建 → `409/40900`、message 逐字、`already exists`/`请刷新后重试` 均不出现、`technician_profiles` 行数不增；
     - `POST /admin/platform-staff`（actor `NAMESPACE_ADMIN` → system_admin，fake IAM 回 `409 {"error":"username already exists"}`）→ `409/40900`、固定中文、`users` 行数不增、响应无 ASCII 泄漏；
     - `DELETE /admin/platform-staff/:id`（fake IAM 解绑失败）→ `409/40900`、中文可行动文案、无 ASCII 泄漏。

5. **证据执行器** `scripts/verify-2729.sh`（`r1`–`r5`，provenance 首行 + `TOKEN=VALUE` 抽取 + `heavy-run.sh` 包重命令），见 Evidence Contract。

6. **文档**（`## Core Update` 见后）：`docs/spec/api/api.md` 白名单句与 40911 双语义、ASCII 文案禁令；`docs/spec/ui/ui.md:2690` 冲突提示行补新码与「禁建议刷新」。

### 语义变更：被翻转的既有断言

| 位置 | 旧断言 | 新预期 | 理由 |
|---|---|---|---|
| `frontend-pc/tests/formConflict.test.mjs:78` | `conflictText(plain, '请修改后重新提交') === 'boom'`（ASCII 透传） | `=== '请修改后重新提交'`（ASCII 不外溢） | 与 #2504「ASCII 机器串不得成为用户可见文案」一致；`plain` Error 本就不属 rubric 命中项，仅钉住 helper 的红线 |
| `frontend-pc/tests/formConflict.test.mjs:74` | token `TEXT_ERROR_MESSAGE=boom` | token 改为 `TEXT_PLAIN_FALLBACK=请修改后重新提交`（enriched Error 的 `TEXT_ERROR_MESSAGE` 保留） | 同一语义翻转的 token 形态，避免证据脚本读到旧值 |
| `frontend-pc/tests/formConflict.test.mjs` 其余用例（`TRUE_40900/40002/40004/40005`、`FALSE_50000/20000/NULL/40901/40902`、`TEXT_MESSAGE`、`TEXT_FALLBACK`） | — | **保持**（`verify-2480.sh r7` 依赖这些 token） | 仅追加码与守卫，不删既有覆盖 |
| `frontend-pc/tests/siteConflict2581.test.mjs` 三条链路用例 | 409+中文透传 / 409+ASCII 落通用 / catch 命中 rubric | **保持** | 本单不改传输层与 `resolveErrorMessage` 层序 |
| `backend/handlers/staff_create_iam_conflict_2243_test.go:163-167` | 40911/40913/40914/40910 + 中文断言 | **保持** | 后端 40911 文案本已是中文，本单不改该分支 |
| `backend/handlers/create_technician_2679_test.go:103` | 同租户同名 → `409/40900` | **保持** | 该用例走**本地**唯一校验分支（事实 2），非 IAM 40911 分支 |
| **合计翻转既有断言：1 处（+1 处 token 改名）** | — | — | 其余全部保持，由 R5 回归证明 |

### Reachability

- 入口 1（① 的人员管理新建）：`/staff` → `staffApi.createUser` → `POST /api/users` → 本地唯一校验通过（用户名仅存在于 IAM/其它租户）→ IAM 409 → `respondIAMCreateConflict` → `409/40911` → `resolveHttpFailure`（对象态，中文透传）→ `StaffManagement.jsx:361` rubric。
  - 前置 A：`users.username` 本地唯一性按 `tenant_id` 过滤（`user_staff.go:255`），而 IAM 登录名 namespace 级唯一（`docs/spec/api/api.md:6895`）→ 两者范围不同 ⇒ 本地通过 + IAM 拒绝的窗口真实存在（预生产 `zhaojiu` 实测即此形态）。
  - 前置 B：`409` 不抛异常（`apiError.js:39`）→ 走 `else if` rubric 分支而非 catch ⇒ 白名单命中即持久提示。
  - 结论：**REACHABLE**（R1 用 `git show fix^` 的旧实现做红样，R2/R3 用生产入口夹具）。
- 入口 2（② 的维修师档案重复关联）：`/technician-profiles` 新建 → `POST /technician-profiles` → 同用户二次 → `409/40900` → 中文具体原因经 L2 透传 → `TechnicianProfiles.jsx:118` rubric → `FormConflictAlert` 显示具体原因。
  - 前置 C：`resolveErrorMessage` L2 = 含 CJK 且非内部诊断形态才透传（`errorMessages.js:160-185`），固定中文满足 ⇒ 不再被 `ERROR_CODE_MAP[40900]` 遮蔽。
  - 结论：**REACHABLE**（R2 夹具实测二次创建，断言 message 与数据库行数）。
- 入口 3（平台员工管理）：`POST /admin/platform-staff` → `requireSystemAdmin` → IAM 失败 → `409/40900` + 固定中文 → `platform-staff/index.jsx:75` rubric。
  - 结论：**REACHABLE**（R2 夹具，actor `NAMESPACE_ADMIN`）。
- 前端守卫：`conflictText` 只被 rubric 命中分支调用，409 对象态 message 已中文化 ⇒ CJK 守卫对既有页面零行为变化（R5 回归 `siteConflict2581`）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 rubric 红绿：40911/40913/40914 纳入 + ASCII 不外溢 | `frontend-pc/src/utils/formConflict.js` `frontend-pc/tests/formConflict.test.mjs` | `node --test`（纯函数）+ `git show fix^` 红样 | 修前实现 vs 修后实现同一组 fixture | frontend-pc（纯函数运行时单测） | 修前 `RED_40911_RUBRIC=0`、`RED_ASCII_LEAK=1`；修后 40911/40913/40914 判 true、40910/40901/40902 判 false、ASCII message 回落兜底、CJK 具体原因逐字保留、`NODE_TEST_EXIT=0` | R1 |
| R2 后端文案（维修师重复 / 平台员工 IAM 失败） | `backend/handlers/technician_profile.go` `backend/handlers/platform_staff.go` `backend/handlers/conflict_copy_2729_test.go` | `POST /technician-profiles`、`POST /admin/platform-staff`、`DELETE /admin/platform-staff/:id`（`bash scripts/verify-2729.sh r2`） | 二次创建同用户；fake IAM 回 409；fake IAM 解绑失败 | backend（handler 集成 + 一次性 PG 夹具） | 三处均 `409/40900` + 固定中文；`already exists`/`请刷新后重试`/ASCII 尾串 0 命中；`technician_profiles` 行数不增、`users` 行数不增；`GO_TEST_EXIT=0` | R2 |
| R3 前端接线（三页 rubric 先于 toast，无页面自写码表） | `scripts/verify-2729.sh`（对人员管理、平台员工管理、维修师档案三页做只读结构断言） | 三页的创建/提交失败分支（`evidence_type: static`，见 D6） | 后端返回 40911/40913/40914/40900 | frontend-pc（静态结构断言 + 共享件复用计数） | `STAFF_RUBRIC_BEFORE_TOAST=1`、`PLATFORM_STAFF_PERSIST=1`、`TECH_PERSIST_RUBRIC=1`、`SHARED_ALERT_REUSE=3`、`PAGE_LOCAL_CODE_LIST=0`、`CONFLICT_REFRESH_ADVICE=0` | R3 |
| R4 文档口径同步（码表/白名单/UI 提示） | `docs/spec/api/api.md` `docs/spec/ui/ui.md`（`bash scripts/verify-2729.sh r4`） | 静态文档断言 | — | docs（Markdown 口径） | 白名单句列 40911/40913/40914；码表 40911 行写明双语义 + `need_invite`；ui.md 冲突提示行含三新码且禁「请刷新后重试」；ASCII 文案禁令成文 | R4 |
| R5 回归 + 构建 + 格式化 | `backend/handlers/conflict_copy_2729_test.go` `frontend-pc/tests/formConflict.test.mjs` `scripts/verify-2729.sh` | `bash scripts/verify-2729.sh r5` | 修后干净树（fix commit 之上） | backend + frontend-pc | `ESLINT_ERRORS=0`、`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、既有 `siteConflict2581`/`technician_2247`/`create_technician_2679`/`staff_create_iam_conflict_2243` 四套用例 `=0` | R5 |

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | runtime（纯函数） | `node --test` 运行时断言，非 UI 渲染行 |
| R2 | handler-integration | 生产 router + fake IAM + 一次性 PG |
| R3 | static | 源码结构断言 + 共享件复用计数；PC 无浏览器测试运行器，**Owner 豁免**（D6） |
| R4 | static | Markdown 口径断言 |
| R5 | build | 定向回归 + 构建/格式化（不含全量回归套件，见 Input Truth 盲区 ③） |

### G0 Golden Acceptance

| 行 | fixture（精确输入） | entry（生产入口） | artifact | 断言（首行 provenance + token） | 负例 |
|---|---|---|---|---|---|
| R1 | 修前实现 = `git show <fix>^:frontend-pc/src/utils/formConflict.js`；修后实现 = 工作树文件；输入 `{code:40911}` / `{code:40913}` / `{code:40914}` / `{code:40910}` / `{code:40901}` / `{message:'technician profile already exists'}` / `{message:'该员工已是本商户的维修师，请选择其他人'}` | `bash scripts/verify-2729.sh r1` | `docs/evidence/2729/R1-rubric-redgreen.txt` | 首行 `# build=1.0.<fix短码> # commit=<40位> # dirty=false`；`RED_40911_RUBRIC=0`、`RED_ASCII_LEAK=1`、`GREEN_40911_RUBRIC=1`、`GREEN_40913_RUBRIC=1`、`GREEN_40914_RUBRIC=1`、`GREEN_40910_EXCLUDED=1`、`GREEN_40901_EXCLUDED=1`、`GREEN_ASCII_GUARD=1`、`GREEN_CJK_KEPT=1`、`NODE_TEST_EXIT=0`、`R1_OK=1` | 把 40910/40901/40902 也纳入白名单（`GREEN_*_EXCLUDED=0`）；ASCII message 原样外溢（`GREEN_ASCII_GUARD=0`）；红样取不到（`RED_*` 缺失）→ FAIL |
| R2 | 一次性 PG + `TestConflictCopy2729_*`：同商户 active 用户，二次 `POST /technician-profiles`；`NAMESPACE_ADMIN` actor + fake IAM 对 `POST /api/v1/users` 回 `409 {"error":"username already exists"}`；同 actor + fake IAM 对解绑回 409 | `bash scripts/verify-2729.sh r2` | `docs/evidence/2729/R2-go-conflict-copy.txt` | 首行同上 provenance；`TECH_DUP_HTTP=409`、`TECH_DUP_CODE=40900`、`TECH_DUP_MSG_MATCH=1`、`TECH_DUP_ASCII_LEAK=0`、`TECH_DUP_REFRESH_ADVICE=0`、`TECH_DUP_ROWS_AFTER=1`、`PLAT_DUP_HTTP=409`、`PLAT_DUP_CODE=40900`、`PLAT_DUP_MSG_MATCH=1`、`PLAT_DUP_ASCII_LEAK=0`、`PLAT_DUP_ROWS_AFTER=0`、`PLAT_DISABLE_HTTP=409`、`PLAT_DISABLE_MSG_CJK=1`、`PLAT_DISABLE_ASCII_LEAK=0`、`GO_TEST_EXIT=0`、`R2_OK=1` | 任一响应含 `already exists` / ASCII 尾串 / 「请刷新后重试」；维修师二次创建多插一行（`TECH_DUP_ROWS_AFTER≠1`）；平台员工冲突建出 users 行（`PLAT_DUP_ROWS_AFTER≠0`）；把 HTTP/code 改掉 → FAIL |
| R3 | 修后源码树三页 + 共享件（`grep`/行序断言，fixture = 文件内容） | `bash scripts/verify-2729.sh r3` | `docs/evidence/2729/R3-wiring-static.txt` | 首行同上 provenance；`STAFF_RUBRIC_BEFORE_TOAST=1`、`PLATFORM_STAFF_PERSIST=1`、`TECH_PERSIST_RUBRIC=1`、`SHARED_ALERT_REUSE=3`、`PAGE_LOCAL_CODE_LIST=0`、`CONFLICT_REFRESH_ADVICE=0`、`R3_OK=1` | 页面自写码数组（`PAGE_LOCAL_CODE_LIST>0`）；rubric 分支退回 toast（`*_BEFORE_TOAST=0`）；冲突文案含「请刷新后重试」→ FAIL |
| R4 | `docs/spec/api/api.md` + `docs/spec/ui/ui.md` 修后文本 | `bash scripts/verify-2729.sh r4` | `docs/evidence/2729/R4-docs.txt` | 首行同上 provenance；`API_DOC_WHITELIST_2729=1`、`API_DOC_40911_DUAL=1`、`API_DOC_ASCII_POLICY=1`、`UI_DOC_CODES_2729=1`、`R4_OK=1` | 白名单句仍只有 4 码；40911 双语义未写；ui.md 未含新码 → FAIL |
| R5 | 修后干净树；定向套件 + 构建/格式化/编译冒烟 | `bash scripts/verify-2729.sh r5` | `docs/evidence/2729/R5-regression-build.txt` | 首行同上 provenance；`ESLINT_ERRORS=0`、`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`CHAIN_2581_EXIT=0`、`TECH_2247_EXIT=0`、`CREATE_2679_EXIT=0`、`IAM_CONFLICT_2290_EXIT=0`、`R5_OK=1` | 任一既有套件失败（说明翻转面超出 1 处）；build/gofmt/编译冒烟任一 `≠0` → FAIL |

### Input Truth & Tool Preflight

- **Source of truth**：`frontend-pc/src/utils/formConflict.js`（rubric 唯一 owner）、`frontend-pc/src/services/apiError.js`（409 对象态唯一 owner）、`frontend-pc/src/services/errorMessages.js`（层序唯一 owner）、`docs/spec/api/api.md`（码表/文案口径唯一 owner）。开工前 `bash ~/.config/opencode/scripts/plan-source.sh --issue 2729 --fresh` 自检计划快照。
- **差异核对（禁止凭记忆）**：`grep -n "BUSINESS_CORRECTABLE_CODES" frontend-pc/src/utils/formConflict.js`（期望 1 处定义、4 码）、`grep -n "technician profile already exists" backend/handlers/technician_profile.go`（期望 1 处）、`grep -n "err.Error()" backend/handlers/platform_staff.go`（期望 3 处 409 分支 + 1 处 400 分支不属本单）。
- **损坏输入拒绝**：`isBusinessCorrectableConflict` 对 `null/undefined/非对象/非数字 code` 仍返回 false（既有用例）；`conflictText` 对空串/非字符串/纯空白/ASCII-only 一律回落兜底，禁止抛错。
- **工具盲区（披露）**：① `frontend-pc` 无浏览器/组件测试运行器（`package.json` 仅 `dev/build/lint/preview`），UI 断言的最终形态是**源码结构断言 + 纯函数运行时单测**（`evidence_type: static` + Owner 豁免，D6），真机/浏览器截图由部署侧 Ops-Followup 回评；② R2 的平台员工用例依赖 fake IAM 表达「IAM 409」形态，不模拟真实 beaconiam namespace 唯一性；③ 全量 `go test ./...` 不在本单 gate 内（按 #2651 单 Issue 口径 = 定向 + 编译冒烟），全量回归由批次 gate 承担。
- **重命令前置**：`go test` / `go build` / `npm run build` / `npx eslint` 一律经 `scripts/heavy-run.sh`；测试库按 `docs/ops/test-db-lifecycle.md`（一次性 run 库，`POSTGRES_PORT=15433`），**不使用** dev 的 `jobmaster-postgres`。
- **light/heavy**：analyze 阶段只读代码/文档/Issue；全部重命令由 `/work` 在 heavy 结点执行。

### Decision Lock

| ID | 决策项 | 责任人 | 锁定值 | 偏离处理 |
|---|---|---|---|---|
| D1 | 白名单集合 | Architect（Owner 验收①要求 `{code:40911}` → true） | 追加 `40911/40913/40914`；**保持排除** `40910/40901/40902`（非改输入可纠正，已有 Modal/自助加入引导） | 若要求把 40910 也纳入 → 与本单理由冲突，回 Architect |
| D2 | 40911 双语义 | Architect | 不引入 `need_invite` 特判：跨租户两页已在 rubric 之前用专用分支拦截（`SiteMemberManagement.jsx:230`/`:294`、`MerchantMemberManagement.jsx:236-247`），2026-11-30 复核对 rubric 不可达 ⇒ 不做过早抽象；双语义写入 api.md 码表行 | 若审计要求 `need_invite` 伪造 → 需先证明 rubric 可达，否则回 Architect |
| D3 | 后端文案改动边界 | Architect | **只换文案**，HTTP 状态与 code 保持修前基线（`409/40900`、`409/40911`）；诊断串只进 `log.Printf`（同 #2603/#2639 先例） | 借文案收敛改码 → REJECT |
| D4 | ASCII 守卫口径 | Architect | `conflictText` 的 message 必须含 CJK（`\u4e00-\u9fff`）才透传，否则回落调用点兜底；enriched `ApiError`（已中文化）不受影响 | 若审计要求保留 ASCII 透传 → 与 #2504 冲突，回 Architect |
| D5 | platform_staff.go 纳入范围 | Architect | 三处 `err.Error()`（创建 ×2 + 禁用 ×1）一并收敛：Issue 复现步骤指向「平台员工管理」页，其 IAM 失败分支正是同型「通用请刷新」症状 | 排除该文件 → 该页用户可见症状仍在，须另立 Issue |
| D6 | UI 证据形态 | Architect（**Owner 豁免**） | R3 = 源码结构断言 + `node --test` 纯函数；`frontend-pc` 无渲染运行器（先例 #2674/#2700/#2708/#2710/#2711） | 若审计坚持 render 级证据 → 另立 `frontend-pc` 测试基建 Issue，本单不扩面 |
| D7 | 契约变更 | Architect | 无 API 契约变更（码值/状态不变，仅文案与白名单）；文档同步仅为口径成文 | 若需新增码 → 另立 Issue |

### Bug Reflection Matrix

| 维度 | 反思 | 本单落实 |
|---|---|---|
| 只修被点名的一个码 | 同一 handler 还导出 40913/40914，用户改手机号/邮箱仍落 toast | D1 三码同批 + R1 三码断言 |
| 只修显式缺陷不看同型文案 | 维修师档案英文 message 与平台员工 `err.Error()` 是同一「ASCII 落到通用请刷新」形态 | 变更点 2/3 一并收敛 + R2 双夹具 |
| 判据分散 | 若各页自写码数组，下一次又会漏 | 白名单仍唯一 owner；R3 断言 `PAGE_LOCAL_CODE_LIST=0` |
| 借修文案改状态码 | 把 409 改成 500 会让阻塞队列/重试语义漂移 | D3 锁定 HTTP/code 基线，R2 逐项断言 |
| 只测 happy path | 只断言「有提示」不能证明「提示的是具体原因」 | R2 断言 message 逐字 + ASCII 泄漏为 0 + 不出现「请刷新后重试」 |
| 断言与实现同步漂移 | 改语义却留旧断言 → 绿灯掩盖缺陷 | 语义变更表列出唯一翻转断言，R5 跑既有套件证明翻转面 = 1 |
| 静态断言当行为证据 | `grep` 到文案不等于链路可达 | R1 用修前实现做红样；R2 用生产入口 + PG 夹具 |
| 证据只留 tmp | `tmp/` 不可重放，审计无法复核 | 五份 artifact 落 `docs/evidence/2729/`，首行 provenance + 末行 `# RESULT=` |

### Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §1.3 白名单句只列 `40002/40004/40005/40900`（`:52`）；码表 `40911` 行只写「IAM 用户名冲突」（`:8086`）；无「ASCII-only 冲突文案不得透传」条款 | §1.3 句改为 7 码并注明 40910/40901/40902 排除理由；`40911` 行补「亦用于跨租户 direct bind（`data.need_invite`），消费页须在 rubric 前拦截」；新增一条「409 冲突文案必须是含 CJK 的具体原因，禁止英文机器串/`err.Error()`（否则被 L3 通用文案遮蔽）」 | 事实 7/8/9 的口径成文，否则下一次仍会漏码或继续直出英文 |
| `docs/spec/ui/ui.md` | 冲突/错误提示行只写 `code 40900`（`:2690`） | 补 `40911/40913/40914`（用户名/手机号/邮箱重复）与「重名文案必须给出具体冲突对象，禁止建议刷新后重试」 | 与 api.md 白名单同步，UI 口径不落后于实现 |

### Out of Scope

- 移动端（`frontend-mobile`）rubric/文案：本单只收口 PC 后台三页；移动端同类另立。
- `user_staff.go` 本地唯一校验分支的 `40900 + data[]` 文案（已是具体原因，非缺陷）。
- `platform_staff.go:163` 的 `validatePassword` `err.Error()`（40001 → 前端 L3 已给中文通用文案，无 ASCII 外溢）。
- 其它 handler 的英文 `40900` 文案全量收敛（`repair_service.go` / `instrument_loss.go` 等属另一族，按 `#2497/#2612` 口径另行收口）。
- API 码值/HTTP 状态变更、migration、部署（ops）。
- 全量 `go test ./...` 回归（由批次 gate 承担，见 Input Truth 盲区 ③）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2729.sh r1` | `docs/evidence/2729/R1-rubric-redgreen.txt` | exit 0；grep `RED_40911_RUBRIC=0`、`RED_ASCII_LEAK=1`、`GREEN_40911_RUBRIC=1`、`GREEN_40913_RUBRIC=1`、`GREEN_40914_RUBRIC=1`、`GREEN_40910_EXCLUDED=1`、`GREEN_40901_EXCLUDED=1`、`GREEN_ASCII_GUARD=1`、`GREEN_CJK_KEPT=1`、`NODE_TEST_EXIT=0`、`R1_OK=1` | PASS | 40910/40901/40902 被纳入白名单、ASCII message 外溢、红样缺失 → FAIL | dev |
| R2 | `bash scripts/verify-2729.sh r2` | `docs/evidence/2729/R2-go-conflict-copy.txt` | exit 0；grep `TECH_DUP_HTTP=409`、`TECH_DUP_CODE=40900`、`TECH_DUP_MSG_MATCH=1`、`TECH_DUP_ASCII_LEAK=0`、`TECH_DUP_REFRESH_ADVICE=0`、`TECH_DUP_ROWS_AFTER=1`、`PLAT_DUP_HTTP=409`、`PLAT_DUP_CODE=40900`、`PLAT_DUP_MSG_MATCH=1`、`PLAT_DUP_ASCII_LEAK=0`、`PLAT_DUP_ROWS_AFTER=0`、`PLAT_DISABLE_HTTP=409`、`PLAT_DISABLE_MSG_CJK=1`、`PLAT_DISABLE_ASCII_LEAK=0`、`GO_TEST_EXIT=0`、`R2_OK=1` | PASS | 响应含 `already exists`/ASCII 尾串/「请刷新后重试」、二次创建多插行、冲突建出 users 行、状态码被改 → FAIL | dev |
| R3 | `bash scripts/verify-2729.sh r3` | `docs/evidence/2729/R3-wiring-static.txt` | exit 0；grep `STAFF_RUBRIC_BEFORE_TOAST=1`、`PLATFORM_STAFF_PERSIST=1`、`TECH_PERSIST_RUBRIC=1`、`SHARED_ALERT_REUSE=3`、`PAGE_LOCAL_CODE_LIST=0`、`CONFLICT_REFRESH_ADVICE=0`、`R3_OK=1` | PASS | 页面自写码数组、rubric 分支退回 toast、冲突文案含「请刷新后重试」 → FAIL | dev |
| R4 | `bash scripts/verify-2729.sh r4` | `docs/evidence/2729/R4-docs.txt` | exit 0；grep `API_DOC_WHITELIST_2729=1`、`API_DOC_40911_DUAL=1`、`API_DOC_ASCII_POLICY=1`、`UI_DOC_CODES_2729=1`、`R4_OK=1` | PASS | 白名单句缺新码、40911 双语义未写、ui.md 未同步 → FAIL | dev |
| R5 | `bash scripts/verify-2729.sh r5` | `docs/evidence/2729/R5-regression-build.txt` | exit 0；grep `ESLINT_ERRORS=0`、`BUILD_EXIT=0`、`GOFMT_DIFF=0`、`GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`CHAIN_2581_EXIT=0`、`TECH_2247_EXIT=0`、`CREATE_2679_EXIT=0`、`IAM_CONFLICT_2290_EXIT=0`、`R5_OK=1` | PASS | 任一既有套件失败、build/gofmt/编译冒烟非 0 → FAIL | dev |

### Artifact Provenance

| artifact | first_line |
|---|---|
| `docs/evidence/2729/R1-rubric-redgreen.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2729/R2-go-conflict-copy.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2729/R3-wiring-static.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2729/R4-docs.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |
| `docs/evidence/2729/R5-regression-build.txt` | `# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Files（变更文件清单）

- `frontend-pc/src/utils/formConflict.js`
- `frontend-pc/tests/formConflict.test.mjs`
- `backend/handlers/technician_profile.go`
- `backend/handlers/platform_staff.go`
- `backend/handlers/conflict_copy_2729_test.go`
- `scripts/verify-2729.sh`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/evidence/2729/plan.md`
- `docs/evidence/2729/claim-base.json`
- `docs/evidence/2729/R1-rubric-redgreen.txt`
- `docs/evidence/2729/R2-go-conflict-copy.txt`
- `docs/evidence/2729/R3-wiring-static.txt`
- `docs/evidence/2729/R4-docs.txt`
- `docs/evidence/2729/R5-regression-build.txt`
- `docs/evidence/2729/evidence.json`
- `docs/evidence/2729/pre-ready-2729.json`

### Workload

- Size: M
- Basis: 3 个生产文件（1 前端 rubric + 2 后端文案）+ 2 个测试文件 + 1 个证据脚本 + 2 个文档；5 条证据行；无 migration、无 DB 结构、无跨仓依赖；1 个契约文档（api.md）口径同步
- Confidence: high（缺陷根因与可达路径均已在源码/预生产实测中钉住，修复面为码集合 + 固定文案）

*Model: DeepSeek V4.1 Flash 1017*


## Accepted Plan — #2679 人员管理页直接创建维修师（最小切口；Rev.2 补齐强制章节与可复现证据）

Tags: code:js code:go

Parent: #2384（本单只做「人员管理页入口 + 内联创建」，**不做** #2391/#2392 的 Tab/字段统一）

**Revision 说明（2026-11-29）**：实现已在 `origin/issue-2679` 完成（fix `5c472061e`），
Rev.1 因 Accepted Plan 自身缺 `Input Truth & Tool Preflight` / `Decision Lock` / `### Files` /
`### Evidence Contract` / `## G0 Golden Acceptance` / `## Artifact Provenance`，且证据包不是
canonical 形态（`evidence.json.build` 不含 fix 短码、缺 `exit`、命令不可复现）→ 以
`root_cause: plan_gap` 回到 `accepted + needMore`。**本 revision 不新增产品行为**，只做五件事：
① 补齐计划强制章节（P1/P16）；② 把证据改成**一个命令 + 一个产物 + 机器可判定 token**（G0/P12/P14）；
③ 显式记录 #2247 平台管理员 40310 语义；④ 声明 UI 行的静态证据 Owner 豁免；
⑤ 按核心文档治理补 `[Core Update Required]`：同步 `docs/spec/ui/ui.md` §3.10.2（页面入口变更 + #2390 遗留漂移校正）。

### 背景与当前状态（代码为据，2026-11-29 于 origin/issue-2679 核对）

| 事实 | 证据 |
|---|---|
| 「人员管理」= `/staff`（`StaffManagement.jsx`），Rev.1 前只有「创建员工/邀请」，无维修师入口 | `frontend-pc/src/pages/StaffManagement.jsx:717-720`（Rev.2 后有内联入口） |
| 入口门控 = `(merchant_admin 或 system_admin) 且（平台级旁路 或 cus_perm instrument:update）` | `frontend-pc/src/pages/StaffManagement.jsx:661-664` |
| 「创建维修师」对话框为**唯一实现**，两页复用 | `frontend-pc/src/components/CreateTechnicianModal.jsx`；`StaffManagement.jsx:939-944`；`DirectMemberManagement.jsx:224-229` |
| `/staff/direct` 原内联实现（`handleCreateTech`）已删除，改挂共享件 | `frontend-pc/src/pages/DirectMemberManagement.jsx:152-156`（按钮保留，仅 merchant_admin） |
| 创建载荷只出现 1 处（共享件内） | `frontend-pc/src/components/CreateTechnicianModal.jsx:55` |
| 提交只调 `staffApi.createUser`，后者是 `POST /users` | `frontend-pc/src/services/api.js:502` |
| 服务端一次建用户 + 技师档案、冲突 409/40900 无半态（#2068/#2122，本单不改 handler） | `backend/handlers/user_staff.go`；`backend/handlers/create_technician_2679_test.go` |
| #2247：平台组织操作者创建维修师 → 40310（入口可见但服务端拒绝） | `backend/handlers/user_staff.go`；本单不改 |
| 核心文档漂移：`docs/spec/ui/ui.md` §3.10.2（约 2645 行）仍称「表单首项 = 用户类型（Radio）：网点员工 / 维修师傅 / 商户直属员工」，但 #2390 后创建表单只保留商户直属员工，且本单把维修师创建放到独立入口 | `docs/spec/ui/ui.md`；`frontend-pc/src/pages/StaffManagement.jsx`（`userType` 默认值注释 #2390 + 「网点员工请到网点管理创建」提示） |

### 本 revision 的变更点（不新增产品能力）

1. **产品实现不动**：`CreateTechnicianModal.jsx` / `StaffManagement.jsx` / `DirectMemberManagement.jsx`
   保持 fix `5c472061e` 行为（R1–R6 变更点与产物集合不变，0 处断言翻转）。
2. **可复现证据脚本**（新增）：`scripts/verify-2679.sh`，模式 `r1..r7`，沿用本仓
   `scripts/verify-2680.sh` 的约定：首行输出 provenance、逐行 `KEY=VALUE` token、断言失败 `exit 1`、
   重命令（go test / npm build）经 `~/.config/opencode/scripts/heavy-run.sh`、一次性 PG
   （`127.0.0.1:15433` + `TUNELOOP_TEST_DB=tuneloop_test_2679`）。
3. **R4 用例补 token**：`create_technician_2679_test.go` 在既有断言点追加 `R4_*` token 打印
   （**断言不变**，只让证据可机械判定）。
4. **证据包重采集为 canonical 形态**：`docs/evidence/2679/*.txt` 首行
   `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`；`evidence.json` 每行
   `pass=true` / `exit=0` / `assert`/`expected`/`negative` 与本文合同**逐字一致**，
   并带 `plan_sha256`（= `docs/evidence/2679/plan.md` 的 sha256）。
5. **核心文档同步**（`[Core Update Required]`）：更新 `docs/spec/ui/ui.md` §3.10.2，记录新的
   「创建维修师」入口口径并校正 #2390 遗留的类型 Radio 描述（详见 `## Core Update`）。
6. 重跑 pre-ready gate → `docs/evidence/2679/pre-ready-2679.json` → `status:ready`。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 人员管理页出现「维修师」创建入口且门控正确 | `frontend-pc/src/pages/StaffManagement.jsx` `frontend-pc/src/components/CreateTechnicianModal.jsx` | `/staff`（人员管理创建区） | 业务角色 = merchant_admin 或 system_admin，且具备 instrument:update（system_admin 走平台级旁路） | PC（frontend-pc） | 在 `StaffManagement.jsx` 内「创建维修师」标签只出现 1 次且位于 `canCreateTechnician` 门控内；共享对话框在页面挂载；无未门控按钮（`/staff/direct` 的按钮属另一页，不计入本行） | R1 |
| R2 两处复用同一共享件，无第二套实现 | `frontend-pc/src/components/CreateTechnicianModal.jsx` `frontend-pc/src/pages/StaffManagement.jsx` `frontend-pc/src/pages/DirectMemberManagement.jsx` | `/staff` 与 `/staff/direct` | 静态（两页同时存在） | PC（frontend-pc） | 两页均 import + mount 共享件；`user_type: 'repair_technician'` 创建载荷全仓仅 1 个文件；`handleCreateTech` 不存在 | R2 |
| R3 提交只调一个端点，不要求先建用户再绑档案 | `frontend-pc/src/components/CreateTechnicianModal.jsx`（`staffApi.createUser` 的单点调用；端点映射在未改动的 api client `createUser`） | 创建维修师对话框提交 | 操作者点击「创建」 | PC（frontend-pc） | 共享件内 `staffApi.createUser` 恰好 1 处且指向 `POST /users`；创建流程无 `technicianApi.create(`、无 `user_id` 表单字段 | R3 |
| R4 后端一次创建用户 + 技师档案；用户名冲突 409/40900 且无半态 | `backend/handlers/create_technician_2679_test.go`（被调的 CreateUser handler 未改动） | `POST /users`（`user_type=repair_technician`） | 一次性 PG 测试库，先成功创建、再重复用户名 | backend（集成，一次性 PG） | users + technician_profiles 各 1 行并返回 `technician_profile_id`；冲突 HTTP 409 / code 40900 且两表计数不变、同名仅 1 行 | R4 |
| R5 业务冲突为表单内持久提示，非 toast，无裸常量兜底 | `frontend-pc/src/components/CreateTechnicianModal.jsx` | 创建维修师对话框（40900 分支） | 服务端返回业务可纠正冲突（40900） | PC（frontend-pc） | `FormConflictAlert` 在表单内渲染；冲突文本存 state 且提交开始清空；冲突不走 toast；其余错误走 `userFacingErrorMessage`/`resolveErrorMessage` | R5 |
| R6 构建与 lint 通过 | `frontend-pc`（vite + eslint） | `npm run build` + `npx eslint` 三文件 | 修后树（fix commit） | PC（frontend-pc） | build exit 0；eslint 0 error（既有 warning 允许）；无 no-undef | R6 |
| R7 核心文档 §3.10.2 口径同步（入口 + #2390 校正） | `docs/spec/ui/ui.md` | 文档小节「人员管理·创建用户（#2068）」 | 静态（文档与实现同时存在） | docs（core document） | 文档记录「创建维修师」入口（门控 + 共享对话框 + 单端点 + 冲突提示）；不再声称创建表单含「维修师傅」类型 Radio；#2247 40310 语义有记录 | R7 |

## G0 Golden Acceptance

| 行 | fixture | entry（生产入口） | artifact | 断言 | 负例 |
|---|---|---|---|---|---|
| R1 | 修后树 + `origin/issue-2679`（fix 含 `canCreateTechnician` 门控与内联入口） | `bash scripts/verify-2679.sh r1 > docs/evidence/2679/R1-staff-entry.txt` | `docs/evidence/2679/R1-staff-entry.txt` | `R1_MERCHANT_BRANCH=1` `R1_SYSTEM_ADMIN_BRANCH=1` `R1_PERM_GATE=1` `R1_SYSTEM_BYPASS=1` `R1_GATED_BUTTON=1` `R1_MODAL_MOUNT=1` | 入口无角色门控、无 instrument:update 门控、出现未门控的「创建维修师」按钮、或页面未挂载共享对话框 → FAIL |
| R2 | 修后树（两页 + 共享件） | `bash scripts/verify-2679.sh r2 > docs/evidence/2679/R2-single-implementation.txt` | `docs/evidence/2679/R2-single-implementation.txt` | `R2_PAYLOAD_FILE_COUNT=1` `R2_STAFF_IMPORT=1` `R2_DIRECT_IMPORT=1` `R2_STAFF_MOUNT=1` `R2_DIRECT_MOUNT=1` `R2_NO_SECOND_HANDLER=1` | 任一页未复用共享件、载荷文件数大于 1、或 `handleCreateTech` 回流 → FAIL |
| R3 | 修后树（共享件 + api client） | `bash scripts/verify-2679.sh r3 > docs/evidence/2679/R3-single-endpoint.txt` | `docs/evidence/2679/R3-single-endpoint.txt` | `R3_CREATE_USER_CALLS=1` `R3_CREATE_USER_POST_USERS=1` `R3_NO_TECHNICIAN_CREATE=1` `R3_NO_USER_ID_FIELD=1` | 出现 `technicianApi.create(`、出现 `user_id` 表单字段、或 createUser 不再指向 `POST /users` → FAIL |
| R4 | 一次性 PG（`127.0.0.1:15433`，`TUNELOOP_TEST_DB=tuneloop_test_2679`）+ 新建 tenant/operator | `bash scripts/verify-2679.sh r4 > docs/evidence/2679/R4-go-integration.txt` | `docs/evidence/2679/R4-go-integration.txt` | `R4_HTTP=200` `R4_TECH_PROFILE_ID=1` `R4_USER_ROWS=1` `R4_PROFILE_ROWS=1` `R4_CONFLICT_HTTP=409` `R4_CONFLICT_CODE=40900` `R4_USERS_UNCHANGED=1` `R4_PROFILES_UNCHANGED=1` `R4_DUP_USERNAME_ROWS=1` `GO_TEST_EXIT=0` | 冲突路径先写用户/档案（半态）、返回非 40900、或档案未在同一次提交内创建 → FAIL |
| R5 | 修后树（共享件 40900 分支） | `bash scripts/verify-2679.sh r5 > docs/evidence/2679/R5-form-conflict.txt` | `docs/evidence/2679/R5-form-conflict.txt` | `R5_FORM_CONFLICT_ALERT=1` `R5_CONFLICT_IN_STATE=1` `R5_CLEAR_ON_SUBMIT=1` `R5_NO_CONFLICT_TOAST=1` `R5_NO_RAW_FALLBACK=1` | 冲突退化成 3 秒 toast、或其余错误退化为裸常量兜底 → FAIL |
| R6 | 修后树（frontend-pc 依赖已安装） | `bash scripts/verify-2679.sh r6 > docs/evidence/2679/R6-build-lint.txt` | `docs/evidence/2679/R6-build-lint.txt` | `BUILD_EXIT=0` `ESLINT_EXIT=0` `ESLINT_ERRORS=0` `NO_UNDEF=0` | build 失败、eslint 出现 error、或出现 no-undef → FAIL |
| R7 | 修后树（`docs/spec/ui/ui.md` §3.10.2 已同步） | `bash scripts/verify-2679.sh r7 > docs/evidence/2679/R7-uidoc-sync.txt` | `docs/evidence/2679/R7-uidoc-sync.txt` | `R7_UIDOC_ENTRY=1` `R7_UIDOC_GATE=1` `R7_UIDOC_SINGLE_MODAL=1` `R7_UIDOC_SINGLE_ENDPOINT=1` `R7_UIDOC_CONFLICT_ALERT=1` `R7_UIDOC_NO_STALE_RADIO=1` `R7_UIDOC_40310_NOTE=1` | 文档未记录入口/门控/共享件/单端点/冲突提示、仍称创建表单含「维修师傅」类型 Radio、或缺少 40310 语义记录 → FAIL |

## Input Truth & Tool Preflight

| 项 | 真实输入（2026-11-29 核对） | 来源 |
|---|---|---|
| 源码基线 | 实现已在 `origin/issue-2679`（fix `5c472061e`，evidence `87b22b765`）；worktree `/tmp/opencode/tuneloop/wt-2679` HEAD 等于该分支且工作树干净 | `git ls-tree -r origin/issue-2679`、`git worktree list` |
| 入口事实 | `StaffManagement.jsx` 存在 `techRoleAllowed` / `techPermAllowed` / `canCreateTechnician` 三行门控与门控内的「创建维修师」按钮 | `git show origin/issue-2679:frontend-pc/src/pages/StaffManagement.jsx`（661-664、717-720） |
| 共享件事实 | 两页均 `import CreateTechnicianModal` 并 mount；`handleCreateTech` 已从 `/staff/direct` 删除 | 同左 + `DirectMemberManagement.jsx`（9、224-229） |
| 载荷事实 | `user_type: 'repair_technician'` 创建载荷全仓仅 `CreateTechnicianModal.jsx` 1 处 | 全仓 grep（R2 脚本内固化） |
| 端点事实 | `staffApi.createUser: (data) => api.post('/users', data)`；共享件内仅 1 次调用 | `frontend-pc/src/services/api.js:502`；共享件 65 行 |
| 服务端事实 | `POST /users` 的 `user_type=repair_technician` 一次写 users + technician_profiles，冲突 409/40900 无半态（#2068/#2122，本单不改 handler） | `backend/handlers/user_staff.go`、`backend/handlers/create_technician_2679_test.go` |
| #2247 语义 | 平台组织操作者（system_admin）创建维修师服务端返回 40310「平台管理员仅可创建商户管理员」；本单不改该归属规则，前端经 `userFacingErrorMessage` 原样透出（不静默） | `backend/handlers/user_staff.go`；Decision Lock D7 |
| 测试库前置 | 一次性 PostgreSQL `127.0.0.1:15433`（`scripts/lib-2341-env.sh` 口径，`require_pg` 先探活），`TUNELOOP_TEST_DB=tuneloop_test_2679`，**禁止**指向 dev 的 `jobmaster-postgres`；若探活失败 → R4 不可采集，按 `root_cause: input_gap` 回 Architect（不得改用 dev 库、不得跳过 R4） | `scripts/lib-2341-env.sh`、`scripts/verify-2680.sh`（同族约定） |
| 重命令前置 | `go test` / `npm run build` / `npx eslint` 经 `~/.config/opencode/scripts/heavy-run.sh` 的 host 锁；脚本自身不持锁 | `AGENTS.md`（#2651 吞吐规则） |
| 工具盲区（必须披露） | ① 静态 grep 不能证明运行期渲染 → R1/R2/R5 以「源码结构断言 + 构建产物」为证据并声明 Owner 豁免（D6）；② 服务端 40310 无法在本地集成测试覆盖（IAM 归属规则）→ 只记录语义，不改；③ `npm run build` 约 6-6.5 分钟，属重命令；④ 文档口径只能静态断言（R7），不证明读者理解 | 本表 + Decision Lock |
| 核心文档前置 | `docs/spec/ui/ui.md` §3.10.2 当前 2645 行含「网点员工 / 维修师傅 / 商户直属员工」三选项，与 #2390 后的实现不一致；本单按 `[Core Update Required]` 同批校正（见 `## Core Update`），文档改动先于代码验收 | `docs/spec/ui/ui.md`；`AGENTS.md`（Core Documents） |
| 损坏输入拒绝规则 | 若 `origin/issue-2679` 不再包含上述门控/共享件行（例如被 force-push 覆盖），或 R1–R7 token 任一缺失 → 证据脚本 `exit 1`，**不得**改断言迁就现状，按 `root_cause: plan_gap` 回 Architect | 本文 + 脚本实现 |

## Decision Lock

- **D1 入口门控口径（唯一权威）**：`techRoleAllowed = (business_role == merchant_admin or business_role == system_admin)`；
  `techPermAllowed = isSystemLevelRole({businessRole}) or hasCusPerm('instrument:update')`；
  `canCreateTechnician = techRoleAllowed and techPermAllowed`。Rev.1 措辞中的「member:invite」**不采用**，
  以本行为准（与 `ProtectedRoute`/`isSystemLevelRole` 同口径）。
- **D2 单一实现**：`user_type: 'repair_technician'` 创建载荷只允许存在于
  `frontend-pc/src/components/CreateTechnicianModal.jsx`；`/staff` 与 `/staff/direct` 均只消费该组件，
  禁止任何第二套提交逻辑或 `handleCreateTech` 回流。
- **D3 单端点提交**：创建流程只调 `staffApi.createUser`（`POST /users`），**不引入** `technicianApi`
  建档步骤，也不要求管理员填写 `user_id`（服务端一次成型，前端不做二次绑定）。
- **D4 冲突/错误口径**：业务可纠正冲突（40900 等）→ `FormConflictAlert` 表单内持久提示（提交开始/输入变更清空）；
  其余错误 → `userFacingErrorMessage` / `resolveErrorMessage` 映射；禁止裸常量兜底、禁止把冲突降级为 toast。
- **D5 证据形态（canonical，P12/P14 消费）**：每个产物首行 provenance
  `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`；`evidence.json` 每行
  `pass=true`、`exit=0`，`command`/`assert`/`expected`/`negative` 与本文 Evidence Contract **逐字一致**，
  `negative_result` 非空，并带 `plan_sha256` = `docs/evidence/2679/plan.md` 的 sha256；
  fix 锚定 `git log --grep '^fix(issue-2679)' -1`（本次追加的 fix 提交会取代 `5c472061e` 成为锚点）。
- **D6 UI 行静态证据 Owner 豁免（UI static exemption）**：R1/R2/R5 为 UI 行，采用**源码结构断言**
  （静态证据：grep 结构断言 + 构建产物），责任角色 architect（Owner），本单**不引入** DOM 渲染测试；
  入口可达性由「按钮位于 `canCreateTechnician` 门控的渲染路径内 + R6 构建产物」共同保证。
- **D7 #2247 平台管理员 40310 语义本单不改**：system_admin 入口可见，服务端拒绝时前端原样透出错误
  （不静默、不伪造成功）。若需要 system_admin 真能创建维修师，另立 Issue 调整服务端归属规则。
- **D8 范围冻结**：#2391/#2392 的「直属/全体 Tab + 三种身份字段统一（富文本简介 / 照片 / 专长）」不在本单；
  维修师档案 bio/照片/专长创建时可留空，后续在「技师档案」页补。
- **D9 既有断言翻转 = 0 处**：R1–R6 的变更点与期望行为与 Rev.1 一致，本 revision 只改证据命令形态、
  R4 用例的 token 打印与新增 R7 文档行；**唯一口径修正**是 R1 的门控措辞——Rev.1 写的
  「instrument:update 或 member:invite」中 `member:invite` 分支从未实现，按 D1 锁定为
  `instrument:update` + 平台级旁路（`system_admin`）；该修正不改变已实现行为，只消除计划歧义。
- **D10 核心文档同步（核心文档治理）**：`docs/spec/ui/ui.md` §3.10.2 必须在本单同批更新（入口/控件/端点/冲突口径 +
  #2390 遗留的「用户类型 Radio」校正 + #2247 40310 语义）；文档改动**先于**代码验收记录，且不得借机改写与
  「创建维修师」无关的其它小节（见 Out of Scope）。

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 源码结构断言（门控表达式 + 门控内标签计数 + 组件挂载）；Owner 静态豁免见 D6 |
| R2 | static | 源码结构断言（import/mount + 载荷文件计数 + 旧 handler 缺失） |
| R3 | static | 源码结构断言（调用点计数 + 端点字符串 + 字段缺失） |
| R4 | integration | Go handler + 一次性 PostgreSQL，真写库与冲突无半态 |
| R5 | static | 源码结构断言（FormConflictAlert 渲染 + state 清空 + 反模式缺失） |
| R6 | build | `npm run build` + `npx eslint`（三文件） |
| R7 | static | 文档口径断言（`grep` 关键句 + 反例：不得残留「维修师傅」类型 Radio 描述） |

### Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2679.sh r1 > docs/evidence/2679/R1-staff-entry.txt` | `docs/evidence/2679/R1-staff-entry.txt` | exit 0 且含 R1_MERCHANT_BRANCH=1 R1_SYSTEM_ADMIN_BRANCH=1 R1_PERM_GATE=1 R1_SYSTEM_BYPASS=1 R1_GATED_BUTTON=1 R1_MODAL_MOUNT=1 | PASS | 入口缺角色门控或 instrument:update 门控、出现未门控按钮、或页面未挂载共享对话框 → FAIL | dev |
| R2 | `bash scripts/verify-2679.sh r2 > docs/evidence/2679/R2-single-implementation.txt` | `docs/evidence/2679/R2-single-implementation.txt` | exit 0 且含 R2_PAYLOAD_FILE_COUNT=1 R2_STAFF_IMPORT=1 R2_DIRECT_IMPORT=1 R2_STAFF_MOUNT=1 R2_DIRECT_MOUNT=1 R2_NO_SECOND_HANDLER=1 | PASS | 任一页未复用共享件、载荷文件数大于 1、或 handleCreateTech 回流 → FAIL | dev |
| R3 | `bash scripts/verify-2679.sh r3 > docs/evidence/2679/R3-single-endpoint.txt` | `docs/evidence/2679/R3-single-endpoint.txt` | exit 0 且含 R3_CREATE_USER_CALLS=1 R3_CREATE_USER_POST_USERS=1 R3_NO_TECHNICIAN_CREATE=1 R3_NO_USER_ID_FIELD=1 | PASS | 出现 technicianApi.create( 或 user_id 表单字段、或 createUser 不再指向 POST /users → FAIL | dev |
| R4 | `bash scripts/verify-2679.sh r4 > docs/evidence/2679/R4-go-integration.txt` | `docs/evidence/2679/R4-go-integration.txt` | exit 0 且含 R4_HTTP=200 R4_TECH_PROFILE_ID=1 R4_USER_ROWS=1 R4_PROFILE_ROWS=1 R4_CONFLICT_HTTP=409 R4_CONFLICT_CODE=40900 R4_USERS_UNCHANGED=1 R4_PROFILES_UNCHANGED=1 R4_DUP_USERNAME_ROWS=1 GO_TEST_EXIT=0 | PASS | 冲突先写用户或档案（半态）、返回非 40900、或同一次提交未建技师档案 → FAIL | dev |
| R5 | `bash scripts/verify-2679.sh r5 > docs/evidence/2679/R5-form-conflict.txt` | `docs/evidence/2679/R5-form-conflict.txt` | exit 0 且含 R5_FORM_CONFLICT_ALERT=1 R5_CONFLICT_IN_STATE=1 R5_CLEAR_ON_SUBMIT=1 R5_NO_CONFLICT_TOAST=1 R5_NO_RAW_FALLBACK=1 | PASS | 冲突退化为 toast、或其余错误退化为裸常量兜底 → FAIL | dev |
| R6 | `bash scripts/verify-2679.sh r6 > docs/evidence/2679/R6-build-lint.txt` | `docs/evidence/2679/R6-build-lint.txt` | exit 0 且含 BUILD_EXIT=0 ESLINT_EXIT=0 ESLINT_ERRORS=0 NO_UNDEF=0 | PASS | build 失败、eslint 出现 error、或出现 no-undef → FAIL | dev |
| R7 | `bash scripts/verify-2679.sh r7 > docs/evidence/2679/R7-uidoc-sync.txt` | `docs/evidence/2679/R7-uidoc-sync.txt` | exit 0 且含 R7_UIDOC_ENTRY=1 R7_UIDOC_GATE=1 R7_UIDOC_SINGLE_MODAL=1 R7_UIDOC_SINGLE_ENDPOINT=1 R7_UIDOC_CONFLICT_ALERT=1 R7_UIDOC_NO_STALE_RADIO=1 R7_UIDOC_40310_NOTE=1 | PASS | 文档未记录入口/门控/共享件/单端点/冲突提示、仍称创建表单含「维修师傅」类型 Radio、或缺少 40310 语义记录 → FAIL | dev |

## Artifact Provenance

- 全部产物首行：`# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`
  （三个 token 必须逐字出现：`# build=1.0.` / `# commit=` / `# dirty=false`）
- `evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$`（`build` 必须含 fix 提交短码；`commit` = 最新 `fix(issue-2679)` 提交；`dirty=false`）
- 产物清单（与 Evidence Contract 一一对应）：
  - `docs/evidence/2679/R1-staff-entry.txt`
  - `docs/evidence/2679/R2-single-implementation.txt`
  - `docs/evidence/2679/R3-single-endpoint.txt`
  - `docs/evidence/2679/R4-go-integration.txt`
  - `docs/evidence/2679/R5-form-conflict.txt`
  - `docs/evidence/2679/R6-build-lint.txt`
  - `docs/evidence/2679/R7-uidoc-sync.txt`
- `docs/evidence/2679/evidence.json`：`schema_version=1`、`issue=2679`、每行 `pass=true`/`exit=0`、
  `plan_sha256` = `docs/evidence/2679/plan.md` 的 sha256（与 Accepted Plan 评论同 hash）
- 证据必须在**新的 fix 提交之后**重新生成（禁止只改 `evidence.json` 元数据而产物未重跑）

## Out of Scope

- #2391 / #2392 的「直属 / 全体 Tab」与三种身份字段统一（富文本简介、照片、专长）——保持 holdon，另单推进。
- 维修师档案 bio / 照片 / 专长在创建时的录入与媒体管线（创建可留空，后续在「技师档案」页补）。
- #2247 服务端归属规则改造（system_admin 真能创建维修师）——另立 Issue。
- 后端 `CreateUser` handler 与 `POST /users` 契约（既有实现，本单不改）。
- H5 / 微信小程序端与 i18n 文案扩展（本单只涉及 PC 管理后台）。
- 预生产/生产部署与真机复核（ops/发布侧）。
- `docs/spec/ui/ui.md` 中与「创建维修师」无关的其它历史漂移（如 §3.10.1 等）不在本单；本单只同步 §3.10.2 创建用户小节。

## Core Update

`[Core Update Required]`

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §3.10.2「人员管理·创建用户（#2068）」 | 2645 行仍写「表单首项 = 用户类型（Radio）：网点员工 / 维修师傅 / 商户直属员工」；未记录 `/staff` 创建区的「创建维修师」入口、共享对话框、单端点提交与冲突提示 | ① 把「用户类型 Radio」句改为实况：创建表单只创建商户直属员工（#2390 起网点员工走「网点管理 → 成员」）；② 新增「创建维修师」条目：入口门控 `(merchant_admin or system_admin) and (isSystemLevelRole or cus_perm instrument:update)`、共享组件 `CreateTechnicianModal`（`/staff` 与 `/staff/direct` 复用同一实现）、提交 `POST /users`（`user_type=repair_technician`）一次建用户 + 技师档案、40900 冲突走 `FormConflictAlert` 表单内持久提示；③ 记录 #2247：平台管理员（system_admin）在该入口会被服务端以 40310 拒绝，需另立 Issue 才改归属规则 | ui.md 是核心文档，页面入口与控件变更必须同步；且该段自 #2390 起已与实现漂移，本单是唯一还会触碰该小节的交付，顺带校正避免二次返工 |

R7 断言为**字面量**检查，同步后的文档必须出现这些字面串：`创建维修师`、`instrument:update`、`CreateTechnicianModal`、
`POST /users`、`FormConflictAlert`、`40310`；并删除「网点员工 / 维修师傅 / 商户直属员工」这一 Radio 列表（`R7_UIDOC_NO_STALE_RADIO` 的反例来源）。

## Dependencies

无
（说明：`origin/develop` 已包含后端「一次建用户 + 建技师档案」的既有实现；本单前置仅为 `origin/issue-2679` 上的 fix 提交，已在分支上。）

### Workload

- Size: M
- Basis: 4 个实现/测试文件（3 前端 + 1 Go 测试）+ 1 个证据脚本 + 1 个核心文档（ui.md §3.10.2）+ 7 个证据产物 + evidence.json + gate 报告；跨前后端与文档；无 migration、无跨仓依赖；重命令为 1 条 Go 定向测试 + 1 次 vite 构建
- Confidence: high

### Files

- `frontend-pc/src/components/CreateTechnicianModal.jsx`
- `frontend-pc/src/pages/StaffManagement.jsx`
- `frontend-pc/src/pages/DirectMemberManagement.jsx`
- `backend/handlers/create_technician_2679_test.go`
- `scripts/verify-2679.sh`
- `docs/spec/ui/ui.md`
- `docs/evidence/2679/plan.md`
- `docs/evidence/2679/claim-base.json`
- `docs/evidence/2679/R1-staff-entry.txt`
- `docs/evidence/2679/R2-single-implementation.txt`
- `docs/evidence/2679/R3-single-endpoint.txt`
- `docs/evidence/2679/R4-go-integration.txt`
- `docs/evidence/2679/R5-form-conflict.txt`
- `docs/evidence/2679/R6-build-lint.txt`
- `docs/evidence/2679/R7-uidoc-sync.txt`
- `docs/evidence/2679/evidence.json`
- `docs/evidence/2679/pre-ready-2679.json`

---
*Model: DeepSeek V4.1 Flash 1017*


## Work Summary — #3061（Rev 1）邀请角色标签单一出口：`role_label` 按 kind+role 归一，禁止回显英文业务码

- **fix commit**: 770d0a1cd0e1bcbfade921fee85762e73463cb33（`fix(issue-3061): invite role label resolved by kind+role, never echo business codes`）
- **branch / worktree**: `issue-3061`（base origin/develop = d6ed9d915）
- **Remote**: `remote: origin/issue-3061@770d0a1c; fix=770d0a1c pushed=yes; evidence pushed=yes`
- **plan_sha256**: 54a372518df6696633a6b6fcb118ecc8e40a386ad0ddb6db4e03df5e3bd824d5
- **Accepted Plan**: 唯一 `## Accepted Plan — #3061（Rev 1）` 评论（HiJohns，2026-12-04T19:26:21Z），与 `docs/evidence/3061/plan.md` 字节一致（`bash ~/.config/opencode/scripts/plan-source.sh --issue 3061 --fresh` → `PLAN_SOURCE: FRESH`）

### 修改内容

| 变更点 | 文件 | 改动 |
|---|---|---|
| B1 标签唯一出口 | `backend/handlers/staff_invite.go` | 删除 `ListMyPendingInvitations` 内的局部 roleLabel 映射（4 键）与「未命中即回显原值」兜底；新增包级 inviteRoleLabels / inviteKindLabels 码表与 inviteRoleLabel(kind, role) 唯一出口（platform_staff 的 kind 优先 → role 业务码 → kind 兜底 → 中文兜底「成员」）；`SendStaffInvite` 通知正文改用中文标签 |
| B2 同类路径收口 | `backend/handlers/member_invite_2114.go` | `ApplySiteMembership` 的 invite_application 通知正文由原始 role 改为 inviteRoleLabel(inv.Kind, inv.Role)（申请人／网点名／去重／状态机零改动） |
| B3 Go 契约测试 | `backend/handlers/invite_role_label_3061_test.go`（新增） | `TestInviteRoleLabel3061`（14 行 kind×role 表 + 空值 + 未知码）、`TestListMyPendingInvitations3061`（5 条可见 + 2 条不可见邀请，真实 GET /api/user/invitations/pending）、`TestInviteNotificationLabels3061`（`POST /api/sites/:id/members/apply` 与 `POST /api/sites/:id/invites/send` 后直接读 notifications 表断言正文） |
| B4 渲染层证据 | `frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx`（新增） | jsdom 真实 render（testing-library）`JoinSiteModal`，组件源码**零改动**；含一条修前形态红证用例 |
| B5 证据 runner | `scripts/verify-3061.sh`（新增） | r1（一次性 PG + 生产 handler + go test -overlay 缺陷注入）/ r2（vitest 渲染）/ r3（单一出口静态守卫）；source `scripts/verify-lib.sh` + `verify_lib_finish`；source `scripts/go-test-guard.sh` + 显式 `gtg_verify_log`（零用例守卫）；重命令经工作流仓库的 heavy-run.sh；不跑全量 |

零改动的引用文件（计划明确只读）：`frontend-mobile/src/components/JoinSiteModal.jsx`（工作树 diff 为空，D1/D5 保持）。

### 契约三向核对

| 方向 | 现状 | 本单处理 |
|---|---|---|
| **Plan / API 契约** | `docs/spec/api/api.md` 第 539 行已声明 `GET /api/user/invitations/pending` 下发 `merchant_name` 与角色标签供「商户名（网点名）· 角色」展示；字段集合未变 | 只修正 `role_label` 的**取值**，不新增/不删除字段，端点与方法未变（`bash scripts/api-endpoint-check.sh --extract` 仍只有既有 `GET /api/user/invitations/pending`） |
| **docs** | `docs/spec/ui/ui.md` §2.6.4 已约定「加入商户」条目展示结构（商户级＝商户名＋角色；网点级＝商户名 · 网点名 · 角色） | 展示结构零变更（D5）；按 Out of Scope 不修改 api.md / ui.md（词表文档化另立 Issue） |
| **handler / frontend** | 生产者：`backend/handlers/staff_invite.go` 的 ListMyPendingInvitations（唯一 `role_label` 出口）；消费者：`frontend-mobile/src/components/JoinSiteModal.jsx` 的 `role_label \|\| role` | 生产者改走单一出口，取值恒为中文；消费者零改动。R3 守卫证明前端不存在第二份「业务码 → 中文」映射（FRONTEND_INLINE_ROLEMAP=0） |

### 验证层级（Issue #70）

- **定向（Go）**：`cd backend && go test ./handlers -run '^(TestInviteRoleLabel3061\|TestListMyPendingInvitations3061\|TestInviteNotificationLabels3061)$' -count=1 -v` → 3/3 PASS，10 token 全绿；零用例守卫 `TESTS_EXECUTED=3 / TESTS_PASSED=3 / ZERO_CASE_GUARD=PASS`。
- **定向（前端）**：frontend-mobile 下 Node v22.22.3 + `vitest run --config vitest.config.js scripts/page-smoke/join-invite-role-label-3061.test.jsx` → 2/2 PASS；`npx eslint --no-ignore` 该文件 → 0 error 0 warning（注：`frontend-mobile/eslint.config.mjs` 默认忽略 scripts 目录，既有 page-smoke 文件同样被忽略，故用 --no-ignore 显式核对）。
- **编译**：`cd backend && go build ./...`、`go vet ./handlers/`、`gofmt -l`（三个改动/新增 Go 文件）全部干净。
- **未执行（Out of Scope / D8）**：全量 go test ./... 与页面冒烟、weapp 构建归批次 gate #2450；本单零 migration、零响应字段集变更、零 UI 结构变更。

### 红绿实证（go test -overlay 缺陷注入，真实执行）

| 注入 | 判红结果 | 还原后 |
|---|---|---|
| N1 把 inviteRoleLabel 退化为「只按 role 解析」（函数入口插入 `kind = ""`，等价修前 role-only 码表） | 用例退出码 1；日志 LABEL_MISMATCH=3、PENDING_LABELS_OK=0 → NEG_OLD_MAP_RED=1 | 主运行 LABEL_CASES=14、LABEL_MISMATCH=0、PENDING_LABELS_OK=1 |

前端侧判别位：`TestJoinSiteModalRawLabelRed_3061` 用修前形态桩（role_label 取值为 member）渲染同一组件 → RENDER_OLD_LABEL_RED=1（正文匹配到 ASCII member，且 testing-library 的 getByText('商户成员') 找不到节点），证明「无英文码」断言对旧形态敏感；修后桩 → RENDER_MERCHANT_OK=1 / RENDER_SITE_OK=1 / RENDER_NO_RAW_CODE=1。

修前基线（静态可复现）：`git show d6ed9d915:backend/handlers/staff_invite.go` 里同时存在局部 roleLabel 映射（4 键，无 member）与「未命中即回显原值」兜底 → R3 守卫在修前给出 LOCAL_ROLELABEL_MAP=2（GUARD_OK=0），修后为 0。

### Accepted Plan 对照（n/n）

| 计划项 | 状态 |
|---|---|
| B1 `backend/handlers/staff_invite.go` 标签唯一出口 + 消费点替换 + 通知正文 | 完成 |
| B2 `backend/handlers/member_invite_2114.go` 申请通知正文收口 | 完成 |
| B3 `backend/handlers/invite_role_label_3061_test.go`（三组生产入口断言 + token 输出） | 完成 |
| B4 `frontend-mobile/scripts/page-smoke/join-invite-role-label-3061.test.jsx`（真实 render） | 完成 |
| B5 `scripts/verify-3061.sh`（r1/r2/r3） | 完成 |

5/5 完成。F1–F10 逐条：F1 商户级 merchant_member+member 翻转为「商户成员」✅｜F2 平台邀请翻转为「平台员工」（D2 kind 优先）✅｜F3 site_admin 翻转为「网点管理员」✅｜F4 repair_technician 翻转为「维修师傅」✅｜F5 未知码翻转为「成员」兜底 ✅｜F6 网点级「网点员工」保持 ✅｜F7 merchant_staff 文案「商户员工」保持（D4，未顺手改字）✅｜F8 JoinSiteModal 消费形态与排版零改动 ✅｜F9 既有 TestListMyPendingInvitations 断言（条数/商户名/邀请码/过期过滤）零修改且仍全绿 ✅｜F10 ListMerchantInvites 不加 role_label（Out of Scope 保持）✅

### Evidence Contract（逐行）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/3061/R1-role-label.txt` |
| R2 | PASS | `docs/evidence/3061/R2-join-modal-render.txt` |
| R3 | PASS | `docs/evidence/3061/R3-guard.txt` |

`docs/evidence/3061/evidence.json`：3 行全部 pass=true、dirty=false、build=1.0.770d0a1cd0e1、commit=770d0a1cd0e1bcbfade921fee85762e73463cb33、plan_sha256=54a372518df6696633a6b6fcb118ecc8e40a386ad0ddb6db4e03df5e3bd824d5。对账：`bash scripts/contract-tokens.sh --plan docs/evidence/3061/plan.md --issue 3061 --verify` → VERIFY_HIT=19、MISS=0、MISMATCH=0、VERIFY_MANUAL=0、`VERIFY: PASS`。

### G0 Golden Acceptance

| 变更点 | fixture | 入口 | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 标签归一 | 14 行 kind×role 表 + 5 条可见邀请（merchant_member+member、merchant_staff、repair_technician、platform_staff+site_member、site_member）+ 2 条不可见 + 2 条通知 | GET /api/user/invitations/pending、POST /api/sites/:id/invites/send、POST /api/sites/:id/members/apply（httptest 生产 handler） | `docs/evidence/3061/R1-role-label.txt` | 标签逐字等于期望中文；5 条邀请条数与 role_label 逐条匹配；role_label 与 role 不相等；两处通知正文含中文且无 ASCII 业务码；注入后转红 | role-only 解析 → NEG_OLD_MAP_RED=0；回显业务码 → PENDING_RAW_LEAK>0 / RAW_CODE_LEAK>0；漏改通知 → NOTIF_*_OK=0 |
| R2 渲染 | 两条邀请桩（商户级 role_label=商户成员 / 网点级 role_label=网点员工）+ 一条修前形态桩 | jsdom 真实 render `JoinSiteModal` | `docs/evidence/3061/R2-join-modal-render.txt` | 商户级副标题渲染「商户成员」；网点级正文含「西铁营店 · 网点员工」；正文无 ASCII 业务码；0 failed | 英文标签桩 → RENDER_NO_RAW_CODE=0；副标题缺失 → RENDER_MERCHANT_OK=0 |
| R3 单一出口 | 修后源码树（backend 码表 + 前端消费点） | `bash scripts/verify-3061.sh r3` | `docs/evidence/3061/R3-guard.txt` | 码表 owner 恰好 1；无局部 roleLabel 映射；无回显原值兜底；前端无角色业务码 | 第二份码表 → LABEL_TABLE_OWNERS=2；恢复英文兜底 → LOCAL_ROLELABEL_MAP>0；前端自写映射 → FRONTEND_INLINE_ROLEMAP>0 |

### 矩阵 n/n（逐行）

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| R1 标签归一（kind+role）与两处通知文案收口 | PASS | `docs/evidence/3061/R1-role-label.txt`（10 token 全绿，含 NEG_OLD_MAP_RED=1） |
| R2 「加入商户」弹窗渲染中文角色标签（商户级 / 网点级） | PASS | `docs/evidence/3061/R2-join-modal-render.txt`（5 token 全绿，真实 render） |
| R3 标签单一出口守卫（无第二份映射、无英文码兜底） | PASS | `docs/evidence/3061/R3-guard.txt`（4 token 全绿，evidence_type: static，D7 Owner 豁免） |

3/3 PASS，无高风险行，无豁免行。三条证据各自对应不同入口（handler / 渲染 / 源码结构），未复用同一份证据；runner 内的临时目录只存原始 go/vitest 日志并在退出时删除，不作为证据。

### Dependency Order / 验收规则

- 计划 `## Dependencies`：none（无前置层）。
- 本单**未**修改任何验收工具或规则：`scripts/verify-lib.sh`、`scripts/contract-tokens.sh`、`scripts/go-test-guard.sh` 与本单计划合同均为只读消费。
- 无 out-of-scope 用户可见缺陷延期：`frontend-pc/src/pages/InviteManagement.jsx` 的 KIND_LABEL / ROLE_LABEL 是计划明确排除的既有 pin（Out of Scope），不在本单范围。
- 同类路径对称扫描：生产 `role_label` 处仅 `backend/handlers/staff_invite.go` 一处（第 172 行），消费处仅 `frontend-mobile/src/components/JoinSiteModal.jsx` 第 72 行；用户可见角色文案扫描（`grep -rn '（角色：' backend --include='*.go'`）只剩两条代码路径，均已改走 inviteRoleLabel。

### 人工 / 部署侧

无需人工或部署侧动作：role_label 字段既有，本单只修正取值；预生产复验（「加入商户」弹窗显示商户成员）随下一次发布自然生效，不构成本单验收前置。

### Pre-ready gate

`pre-ready-check.sh 3061` → `RESULT: PASS`（报告：`docs/evidence/3061/pre-ready-3061.json`）。

*Model: DeepSeek V4.1 Flash 1017*

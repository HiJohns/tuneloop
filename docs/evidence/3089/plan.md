## Accepted Plan (Rev 2)

Issue: #3089 — [Sub-task of #2778] P2-B1 顾客可见英文 message：user 家族
Checks-Index: v1

> **Rev 2 变更摘要（`fixture_mismatch` 收口，2026-12-05；只读核对 `origin/develop` @ `4e34076b2`）**
>
> 1. **采纳 Work Packet 的 Option B**：`user_settlement.go → user sync failed`（唯一站点 `user_settlement.go:147`，`ConfirmSettlement`，**顾客可达**，B1 已中文化）在修后树上不再发射 → 本单**同批删除该基线行**。§0.D 表原本就把它列为「删行」，但 §0.D 汇总行、§3 B3 与 R4 合同只算 3 删（漏算此行为 4 删）→ Rev 2 以表为准统一为 **4 删 / 2 改计数**。
>    - **不采纳 Option A**：D5 约束的是**他人** stale 行（把本单自己的行留在基线里会让「基线 = 当前发射集合」不成立，扫描器长期报 `REMOVED=1`）；「只删自身行」是 #2797/#3090/#3091 的统一先例。Option A 的派生式 token（`PRE_BASELINE_ROWS - 3`）也不采用——R4 的期望值必须是可判定的确定值，锚点由 D10 显式钉死。
>    - 该行删除**不是**扩围：仍在 §0.D 表内、仍在 4 个本单文件内，`BASELINE_UNRELATED_ROWS_CHANGED=0` 继续作为「未碰他人行」的反向钉子。
> 2. **R4 合同 token 更新**：`BASELINE_REMOVED_ROWS` `3` → `4`；`BASELINE_ROWS_AFTER` `757` → `707`；**新增** `BASELINE_ROWS_BEFORE=711`（父提交 `4e34076b2` 实测基线行数）与 `SCAN_REMOVED=0`（扫描器 `--report` 的 `REMOVED`，钉死「基线 = 当前发射集合」）。R4 token 集 10 → **12**。`AFTER = BEFORE − REMOVED_ROWS`（711 − 4 = 707）与 `SCAN_REMOVED=0` 共同钉死本单自身 stale 行确实被删除、且未误删他人行。
> 3. **原 R4 期望值 757 的根因不是实现缺陷**：757 来自计划快照 `9bc62c133`（基线 760 行）；兄弟批次 #3090/#3091 已合入 `4e34076b2` 并删除共享基线行（760 → 711），因此「父提交基线 − 本单删除行」才是唯一正确的期望口径。Rev 2 把该口径写死为 `BEFORE − 4`；修后实测 `BASELINE_ROWS_AFTER=707`、扫描器 `REMOVED=0`、`NEW=0`、`NEW_EXPR=0`。
> 4. **口径修订范围**：仅 §0.D 汇总、§1 Input Truth 的基线/既有证据行、§3 B3、`## Verification Matrix` R4、`## G0 Golden Acceptance` R4、`### Evidence Contract` R4、`### Assertions` 的 R4 token 数、D4/D5 与新增 D10。**产品代码、13 个文案站点、R1/R2/R3/R5 的 token 与期望值零改动**（Developer 实测这 4 行逐字全绿）。
> 5. **证据必须 post-fix 重生成**：在新增/修订单一 `fix(issue-3089)` 提交（含基线第 4 行删除 + r4 两个新 token）**之后**重跑 `bash scripts/verify-3089.sh r1 r2 r3 r4 r5`，5 份 artifact 与 `evidence.json` 一并重写；禁止只改 `evidence.json` 的 `build/commit` 或手改 artifact 冒充新证据。

> **Architect 裁定摘要（Rev 1 只读核对：`origin/develop` @ `9bc62c133`；Rev 2 增量核对 @ `4e34076b2`）**
>
> 1. **Issue 正文的候选计数已过期，必须先重算再定范围**：正文写 `user_rental.go`（24）、`user_onboarding.go`（8）、`user_settlement.go`（4）、`user_points.go`（2）、`repair_service.go`（2）。用权威扫描器（`scripts/scan-ascii-messages.sh`）实测当前 `develop`：`user_rental.go` **2 unique / 5 occ**、`user_onboarding.go` **2 / 8**、`user_settlement.go` **2 / 4**、`user_points.go` **1 / 2**、`repair_service.go` **0 / 0**。正文数值是 #2798/#2827 收口前的快照；本单是**残留收尾**，不是重做前序批次。
> 2. **范围口径 = 路由级顾客可达性**（正文步骤 1）：只有注册在 `userOptionalAuth`（`backend/main.go:779-782`，`OptionalIAMInterceptor`）的用户族 handler 属本单。`authRequired` 组（`IAMInterceptor`，顾客 `tid=""` 即 40104，见 `AGENTS.md` §数据隔离）与 `userRequired`（= `authRequired.Group("")`，`main.go:619`）分支一律不改。
> 3. **批内 6 个 staff/admin 站点保持英文**（负例钉死）：`user_onboarding.go` 的 `GetUserIdPhotos`（1）、`AdminUploadIDPhoto`（2）、`AdminDeleteIdPhoto`（2），以及 `user_settlement.go` 的 `StaffRefundOrder`（1）。
> 4. **`repair_service.go` 已 0 命中，不动**：`grep -c "invalid request" backend/handlers/repair_service.go` = 0，且 `docs/ops/ascii-message-baseline.txt` 中已无 `repair_service.go` 行（Rev 1 引用的 `REMOVED=37` 历史 stale 族已由兄弟批次清理；Rev 2 实测父提交 `REMOVED=0`、`NEW=0`），本单不涉及。
> 5. **L1 映射键的处理（核心决策）**：4 个目标键（`user not found` / `user sync failed` / `failed to query pricing config` / `order not found`）都是两端 `errorMessages.js` 的 L1 键，且仍被**批外** emitter 使用。本单**只把顾客可达 emitter 的文案改成中文，两端映射表一字不改**（D1），新中文文案**逐字等于对应 L1 中文值**，因此顾客可见文本**零变化**（中文走 L2 `human_message` 直通，且不含 `isInternalDiagnosticMessage` marker）。
> 6. **被翻转的既有断言 = 0**：全仓 `grep -rn '"user not found"\|"user sync failed"\|"failed to query pricing config"' backend --include='*_test.go'` 对这 4 条文案**没有任何断言**（命中的 `iam_proxy_test.go` / `points_grant_test.go` 等断言的是 IAM 上游 mock 串与 `GrantPoints` 分支，不在本单函数内）。因此本单**新增 2 条断言**（新测试文件），而不是翻转旧行。
> 7. **基线同步采用 scoped 编辑，不跑全仓 `--update-baseline`**：全仓刷新会把**他人**文件的行一并改写，违反 R4 的 `BASELINE_UNRELATED_ROWS_CHANGED=0`；同族先例 #2797/#3090/#3091 亦选择「只删自身行」。本单自身中文化造成的 stale 行（`user_settlement.go → user sync failed`）**随本单删除**，使「基线 = 当前发射集合」在修后成立（`REMOVED=0`）。
> 8. **`--prefix user` 文档平价闸当前为红（3 处存量漂移），本单同批收口**：`bash scripts/check-api-doc-messages.sh --prefix user` 在 `develop` 上 `VIOLATION=3`（`POST /api/user/orders`、`POST /api/user/orders/batch` 示例仍写 `"success"`；`POST /api/user/idcard-ocr` 示例仍写 `"OCR service not configured"`）。这 3 行属本单前缀族、其中 2 处正是本单文件里 `CreateOrder`/`BatchCreateOrder` 的 200 文案；按 `docs/spec/api/api.md` §1.3「端点示例平价闸（#2902）」对齐后闸转 PASS（不改平价闸脚本与其语义，D8）。

### 0. 现状判定（逐条，只读核对 `origin/develop` @ `9bc62c133`；Rev 2 增量核对 @ `4e34076b2`）

**A. 路由归属（唯一权威 = `backend/main.go` 注册行）**

| handler | 注册（方法 路径） | 组 / 中间件 | 顾客可达 | 判定 |
|---|---|---|---|---|
| `CreateOrder` | `POST /api/user/orders`（`main.go:791`） | `userOptionalAuth` | 是 | 本单改 |
| `BatchCreateOrder` | `POST /api/user/orders/batch`（`main.go:803`） | `userOptionalAuth` | 是 | 本单改 |
| `CalculateRental` | `POST /api/rental/calculate`（`main.go:804`） | `userOptionalAuth` | 是 | 本单改 |
| `GetOnboardingStatus` | `GET /api/user/onboarding`（`main.go:849`） | `userOptionalAuth` | 是 | 本单改 |
| `GetIdPhotos` | `GET /api/user/id-photos`（`main.go:852`） | `userOptionalAuth` | 是 | 本单改 |
| `DeleteIdPhoto` | `DELETE /api/user/id-photo`（`main.go:853`） | `userOptionalAuth` | 是 | 本单改 |
| `GetBalance` | `GET /api/user/points/balance`（`main.go:860`） | `userOptionalAuth` | 是 | 本单改 |
| `ListTransactions` | `GET /api/user/points/transactions`（`main.go:861`） | `userOptionalAuth` | 是 | 本单改 |
| `CalculateSettlement` | `GET /api/user/settlements/:id/calculate`（`main.go:888`） | `userOptionalAuth` | 是 | 本单改 |
| `ConfirmSettlement` | `POST /api/user/settlements/:id`（`main.go:889`） | `userOptionalAuth` | 是 | 本单改 |
| `GetUserIdPhotos` | `GET /api/user/:userId/id-photos`（`main.go:625`） | `userRequired`（`main.go:619`） | 否（staff） | 不动 |
| `AdminUploadIDPhoto` | `POST /api/admin/user-management/:id/id-photo`（`main.go:549`） | `authRequired` + `RequireSysPerm(TenantUpdate)` | 否（admin） | 不动 |
| `AdminDeleteIdPhoto` | `DELETE /api/admin/user-management/:id/id-photo`（`main.go:550`） | 同上 | 否（admin） | 不动 |
| `StaffRefundOrder` | `POST /api/orders/:id/refund`（`main.go:626`） | `userRequired`（`main.go:619`） | 否（staff） | 不动 |

**B. ASCII 站点清单（扫描口径 = `scripts/scan-ascii-messages.sh`：`"message": "<literal>"` 且整串不含 CJK）**

| 文件 | unique | occ | 其中顾客可达 | 其中 staff/非顾客 |
|---|---:|---:|---:|---:|
| `backend/handlers/user_rental.go` | 2 | 5 | **5**（本单改） | 0 |
| `backend/handlers/user_onboarding.go` | 2 | 8 | **3**（本单改） | 5（保持） |
| `backend/handlers/user_settlement.go` | 2 | 4 | **3**（本单改） | 1（保持） |
| `backend/handlers/user_points.go` | 1 | 2 | **2**（本单改） | 0 |
| `backend/handlers/repair_service.go` | 0 | 0 | 0 | 0（#2827 已收口） |
| **合计** | **7** | **19** | **13** | **6** |

顾客可达的 13 个站点（文件:行 ↔ 函数 ↔ 文案）：`user_rental.go:443`/`:1060`（`CreateOrder`/`BatchCreateOrder` `user sync failed`）、`:572`/`:1157`/`:1631`（`CreateOrder`/`BatchCreateOrder`/`CalculateRental` `failed to query pricing config`）、`user_onboarding.go:41`/`:302`/`:357`（`GetOnboardingStatus`/`GetIdPhotos`/`DeleteIdPhoto` `user not found`）、`user_settlement.go:66`（`CalculateSettlement` `order not found`）、`:147`（`ConfirmSettlement` `user sync failed`）、`:168`（`ConfirmSettlement` `order not found`）、`user_points.go:30`/`:71`（`GetBalance`/`ListTransactions` `user not found`）。

保持不变的 6 个站点：`user_onboarding.go:428`（`GetUserIdPhotos`）、`:462`/`:468`（`AdminUploadIDPhoto`）、`:566`/`:585`（`AdminDeleteIdPhoto`）、`user_settlement.go:1826`（`StaffRefundOrder`）。

**C. 目标文案（逐字等于两端 L1 中文值，保证顾客可见文本零变化）**

| 旧（ASCII） | 新（中文） | L1 值来源 |
|---|---|---|
| `user not found` | `未找到用户` | `frontend-pc/src/services/errorMessages.js:59`、`frontend-mobile/src/services/errorMessages.js:56` |
| `user sync failed` | `用户信息同步失败，请重试` | `frontend-pc/src/services/errorMessages.js:91`、`frontend-mobile/src/services/errorMessages.js:88` |
| `failed to query pricing config` | `价格配置读取失败，请重试` | `frontend-pc/src/services/errorMessages.js:90`、`frontend-mobile/src/services/errorMessages.js:87` |
| `order not found` | `未找到订单` | `frontend-pc/src/services/errorMessages.js:60`、`frontend-mobile/src/services/errorMessages.js:57` |

**D. 基线现状（`docs/ops/ascii-message-baseline.txt`，行 = file→message→count）**

| 行 | 现值 | 修后 | 动作 |
|---|---:|---:|---|
| `user_rental.go → failed to query pricing config` | 3 | 0 | 删行 |
| `user_rental.go → user sync failed` | 2 | 0 | 删行 |
| `user_onboarding.go → user not found` | 7 | 4 | 改计数 |
| `user_onboarding.go → invalid side, must be front or back` | 1 | 1 | 不动 |
| `user_points.go → user not found` | 2 | 0 | 删行 |
| `user_settlement.go → order not found` | 3 | 1 | 改计数 |
| `user_settlement.go → user sync failed` | 1 | 0 | 删行 |

基线总量（Rev 2 实测，锚点 = 首个 fix 提交的父提交 `4e34076b2`）：`BASELINE_ROWS=711` → **707**（**删 4 行**：`user_rental.go` 2 行 + `user_points.go` 1 行 + `user_settlement.go → user sync failed` 1 行；**改计数 2 行**；`BASELINE_ADDED_ROWS=0`、`BASELINE_UNRELATED_ROWS_CHANGED=0`）。扫描器在父提交 `4e34076b2` 实测 `CURRENT_TOTAL=986`、`CURRENT_ROWS=711`、`BASELINE_ROWS=711`、`NEW=0`、`REMOVED=0`、`NEW_EXPR=0`；修后目标 = `BASELINE_ROWS=707`、`CURRENT_ROWS=707`、`REMOVED=0`（基线 = 当前发射集合）。

> Rev 1 记录的 `BASELINE_ROWS=760 → 757` / `REMOVED=37` 是**计划快照 `9bc62c133` 的数值**，已被兄弟批次 #3090/#3091 合入 `4e34076b2` 改写（`git log --oneline 9bc62c133..4e34076b2 -- docs/ops/ascii-message-baseline.txt` → `1f2150951` / `70300bb36`）。Rev 2 起 R4 一律以「**父提交基线行数 − 本单删除行数**」为唯一口径，不再引用历史绝对值。

**E. 既有断言 / 平价闸现状**

- 这 4 条文案**没有任何既有测试断言**（命中 `user not found` 的测试文件都是 IAM 上游 mock 或 `GrantPoints` 分支）：本单 `FLIPPED_E2E_ROWS=0`，改为**新增** 2 条 HTTP 级断言（§3 B2）。
- `bash scripts/check-api-doc-messages.sh --prefix user` 当前 `SCOPE_ENDPOINTS=52 SCOPE_EXAMPLES=13 MATCH=7 VIOLATION=3 RESULT: FAIL`；3 处 VIOLATION 为存量漂移（§3 B4 修后 `MATCH=10 VIOLATION=0 RESULT: PASS`，已在临时副本上实测：`--doc <临时副本> --prefix user` → `MATCH=10`）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对） |
|----|----------------|
| 路由唯一权威 | `backend/main.go`；组构造 `userOptionalAuth`（`:779-782`）/`authRequired`（`:300-304`）/`userRequired`（`:619`）逐行核对，见 §0.A |
| 文案扫描唯一权威 | `scripts/scan-ascii-messages.sh`（`--report` / `--check` / `--update-baseline`），根 = `backend/handlers` + `backend/middleware`（排除 `*_test.go`），CJK 判定 `U+4E00..U+9FFF`；Rev 2 实测：父提交 `4e34076b2` → `CURRENT_TOTAL=986`/`CURRENT_ROWS=711`/`BASELINE_ROWS=711`/`NEW=0`/`REMOVED=0`；当前 fix 树（3 删版）→ `CURRENT_TOTAL=973`/`CURRENT_ROWS=707`/`BASELINE_ROWS=708`/`REMOVED=1`（唯一 stale = 本单的 `user_settlement.go → user sync failed`，Rev 2 删除后 `REMOVED=0`）；`NEW=0`、`NEW_EXPR=0` 全程 |
| 表达式形态 | 本单 13 个站点**全部**是字面量形态；表达式基线（`ascii-message-expr-baseline.txt`）`EXPR_TOTAL=47` / `NEW_EXPR=0` 零改动 |
| 差异核对（Input Truth vs Issue 正文） | 正文计数（24/8/4/2/2）与实测（5/8/4/2/0）不一致 → 以实测为准（§0.B），漂移原因登记为「正文取 #2798/#2827 收口前快照」 |
| 端点真值 | 本单涉及的全部端点经 `bash scripts/api-endpoint-check.sh --check <15 条>` → `OK=15 UNKNOWN=0 TOTAL=15`（含 4 条 Out of Scope 端点与 2 条文档示例端点） |
| L1 映射真值 | 两端 `ERROR_MESSAGE_MAP` 的 4 个键值逐字读取（§0.C）；本单不改映射表（D1） |
| 前端层序 | 新中文串不含 `isInternalDiagnosticMessage` 的 marker（`pq:` / `sqlstate` / `dial tcp` / `rpc error` 等），L2 `human_message` 直通 → 用户可见文本与今日一致 |
| 文档平价闸 | `bash scripts/check-api-doc-messages.sh --prefix user` 现状 `VIOLATION=3`（3 处存量示例漂移）；修后 `VIOLATION=0`（临时副本实测 `MATCH=10`） |
| 不重跑的既有证据 | 本单前已合入的兄弟批次 `verify-2797.sh r4`（`EXEMPT_ROWS_PRESENT=13`）与 `verify-2798.sh r4`（`EXEMPT_ROWS_PRESENT=8`）读**活动基线**，已在父提交 `4e34076b2` 上分别漂移到 **10** / **7**（由 #3090/#3091 删 orders/public 行导致，**与本单无关**；实测：`awk` 按两脚本的 BATCH/EXEMPT_KEYS 口径统计父提交基线）；本单只会再减本族行，`user_rental.go` 2 行属 2797 的批文件但该断言已红，不构成新失败类别。`verify-2827.sh r4/r5` 已 pin 到 `427b66f09`（`FROZEN_PIN_COMMIT`）→ 与活动基线无关，不受本单影响。两处冻结期望的修复属独立动作（改已关闭批次的验收脚本），不在本单（见 Out of Scope）。 |
| 损坏输入拒绝 | ① `--check` 出现 `NEW_ASCII>0` → 本单把英文"搬"到了别处，R1 判 FAIL；② 基线出现本单 4 文件以外的变更 → R4 的 `BASELINE_UNRELATED_ROWS_CHANGED` 非 0 判 FAIL；③ 新中文文案与 L1 值不一致 → R4 的 `L1_VALUES_MATCH_LITERALS` 非 0 判 FAIL；④ `--prefix user` 平价闸新增其它 VIOLATION → R5 判 FAIL |
| 工具盲区 | ① 扫描器只匹配字面量（表达式形态归表达式基线，本单不触碰）；② 扫描器不做「函数 → 路由」归属，故 §0.A 由人工逐行核对 `main.go`，并在 R1 用 `OUT_OF_SCOPE_SITES=6` 反向钉死；③ 扫描器不区分「本单自身 stale 行」与「他人 stale 行」，故 R4 用 `BASELINE_UNRELATED_ROWS_CHANGED=0`（非本单 4 文件零改动）与 `BASELINE_REMOVED_ROWS=4`（自身行删除数）双向钉死；④ 基线行数随兄弟批次合入漂移，R4 以「父提交基线」为唯一锚点，绝对值只在该锚点下成立（D10） |
| 轻/重边界 | analyze/review 只读（`gh`/`git`/`grep`/扫描器/平价闸/`plan-lint`）；`go build`/`go test` 属 work 阶段，经 `scripts/heavy-run.sh`（host 锁）执行 |
| checks 选择器输出 | `bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,debt,backend" --files "<本单 Files>" --list` → `prompts/checks/light-heavy.md`、`prompts/checks/verification-matrix.md`、`prompts/checks/plan-completeness.md` + `WARN:CHECK_UNKNOWN_TAG status:todo` / `debt` / `backend`（状态与领域标签非任务特征标签）；`evidence.json` 的 `checks_applied` 必须恰好记录这三个模块 basename（P21 校验非空且含 baseline 三件） |

### 2. 语义变更：被翻转 / 保持的既有断言

**翻转（0 行）**：全仓 `grep -rn '"user not found"\|"user sync failed"\|"failed to query pricing config"' backend --include='*_test.go'` 无一命中本单 4 个 handler 的响应文案；`order not found` 的既有断言全部在 `backend/handlers/bind_migration_2881_test.go:451/456/461`（属 `order.go`/`warehouse` 分支，#3090 范围），`user_settlement.go` 的 3 处站点无断言。→ `FLIPPED_E2E_ROWS=0`。

**新增断言（2 条，新文件 `backend/handlers/user_messages_3089_test.go`）**

| # | 用例 | 入口 | 断言 |
|---|---|---|---|
| N1 | `TestUserMessages3089_BalanceUserNotFound` | `GET /api/user/points/balance`（`GetBalance`，actor = 无本地 `users` 行的顾客） | HTTP 404 + `code=40400` + `message == "未找到用户"` |
| N2 | `TestUserMessages3089_SettlementOrderNotFound` | `GET /api/user/settlements/:id/calculate`（`CalculateSettlement`，随机订单号） | HTTP 404 + `code=40400` + `message == "未找到订单"` |

其余 2 条文案（`user sync failed` / `failed to query pricing config`）位于 `EnsureLocalUser` 失败与 DB 查询失败的 500 分支，无注入点 → 由 R1 的扫描器计数（顾客可达站点归零）静态钉死，`evidence_type: static`。

**保持（必须在 evidence 中反向证明未变）**

| # | 断言 | 保持值 | 理由 |
|---|---|---|---|
| K1 | staff/admin 6 个 ASCII 站点 | 原样英文 | 路由不在 `userOptionalAuth`（§0.A），正文「staff-only 路由不动」（D2） |
| K2 | 全部 HTTP 状态与业务 `code` | 原值（40400/50000） | 只改 `message` 字面量（D3） |
| K3 | 两端 `ERROR_MESSAGE_MAP` 的 4 个键及中文值 | 原值 | 键仍被批外 emitter 使用；删键会让那些端点英文外溢（D1） |
| K4 | `docs/ops/ascii-message-baseline.txt` 中本单 4 文件以外的行 | 原值 | scoped 编辑（D4） |
| K5 | `docs/spec/api/api.md` 其余示例与接口描述 | 原值 | 只对齐 §3 B4 的 3 行（D8） |

### 3. 变更点（逐项，含验证方式）

- **B1 顾客可达分支文案中文化（4 个 handler 文件）**：把 §0.B 的 13 个站点按 §0.C 映射改为中文；`code` / HTTP 状态 / 分支顺序 / 判定条件 / `data` 字段 / 日志零改动。验证：R1（`AFTER_CUSTOMER_SITES=0` + `NEW_ASCII=0`）、R2（`NON_MESSAGE_LINES_CHANGED=0`）。
- **B2 新增 2 条 HTTP 级断言（`backend/handlers/user_messages_3089_test.go`）**：复用 `testfixtures.SetupTestDB` + `testutil.MakeCustomer`，断言 §2 N1/N2 的 `message` 与新中文串逐字相等，并同时断言 `code`/HTTP 未变（K2）。验证：R3（`GO_TEST_EXIT=0`、`MESSAGE_SUBTESTS=2`）。
- **B3 基线 scoped 编辑（`docs/ops/ascii-message-baseline.txt`）**：删 4 行 —— `user_rental.go` 2 行（`failed to query pricing config` / `user sync failed`）、`user_points.go` 1 行（`user not found`）、**`user_settlement.go → user sync failed` 1 行**（`ConfirmSettlement` 唯一站点已中文化 → 本单自身 stale 行）；把 `user_onboarding.go → user not found` 7 → 4、`user_settlement.go → order not found` 3 → 1；其余行零改动（含 staff 分支与其它文件）。验证：R4（`BASELINE_ROWS_BEFORE=711`、`BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=4`、`BASELINE_DECREMENTED_ROWS=2`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_ROWS_AFTER=707`、`SCAN_REMOVED=0`）。
- **B4 端点示例对齐（`docs/spec/api/api.md` 3 行）**：`POST /api/user/orders` 与 `POST /api/user/orders/batch` 的 200 示例 `"success"` → `"下单成功"`（实现唯一 200 文案，`user_rental.go:1009` / `:1435`）；`POST /api/user/idcard-ocr` 的未配置示例 `"OCR service not configured"` → `"证件识别服务未配置"`（`guarantor.go:175`）。不改平价闸脚本与其语义（D8）。验证：R5（`DOC_PARITY_USER_EXIT=0`、`VIOLATION=0`）。
- **B5 范围文档登记（`docs/ops/ascii-message-scope.md` §1.1 末尾追加一段）**：登记 B1（本单）已把 user 族顾客可达 emitter 的 4 个 L1 键改为中文、L1 键保留；§1.1/§2 的既有计数表与冻结数字**零改动**（防「静默扩围」）。验证：R4（`SCOPE_DOC_NOTE_ADDED=1`、`SCOPE_DOC_FROZEN_ROWS_CHANGED=0`）。
- **B6 证据执行器（`scripts/verify-3089.sh`）**：`source scripts/verify-lib.sh`，`r1..r5` 子命令各产出一份 artifact（首行 `verify_lib_provenance 3089`、末行由 `verify_lib_finish 3089` 对账输出；修前快照取首个 `fix(issue-3089)` 提交的父提交）；**r4 需新增输出 `BASELINE_ROWS_BEFORE`（锚点基线行数，`grep -vc '^#' <pre-baseline>`）与 `SCAN_REMOVED`（`scan-ascii-messages.sh --report` 的 `REMOVED`），并把删除行注释更新为「应为 4」**；重命令（`go build` / `go test`）经 `scripts/heavy-run.sh`。验证：R1–R5 的 command 列。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 顾客可达 ASCII 站点归零、staff/admin 站点原样保留 | `backend/handlers/user_rental.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_settlement.go`、`backend/handlers/user_points.go`、`scripts/verify-3089.sh` | `bash scripts/verify-3089.sh r1` | 修前快照（首个 fix 提交的父提交的 4 文件）vs 修后 HEAD + 已提交基线 | 后端 | 批内 4 文件：修前 7 unique / 19 occ、其中顾客可达 13 → 修后 3 unique / 6 occ、顾客可达 0；`user_rental.go` 与 `user_points.go` 归零；`user_onboarding.go` 余 2 unique / 5 occ、`user_settlement.go` 余 1 / 1；`OUT_OF_SCOPE_SITES=6`；扫描器 `--check` 的 `NEW_ASCII=0` 且退出码 0 | R1 |
| R2 契约不变：只改 `message` 字面量 | `backend/handlers/user_rental.go`、`backend/handlers/user_onboarding.go`、`backend/handlers/user_settlement.go`、`backend/handlers/user_points.go`、`scripts/verify-3089.sh` | `bash scripts/verify-3089.sh r2` | 修后 fix commit 的 union diff（仅 4 个 Go 产品文件） | 后端 | 产品 Go 文件变更数 = 4；变更行全部含 `"message":`（26 行 = 13 删 + 13 增）；非 message 变更行 = 0（`code`/HTTP/分支/日志零改动） | R2 |
| R3 编译 + 定向回归 + 2 条新断言 | `backend/handlers/user_messages_3089_test.go`、4 个 handler 文件、`scripts/verify-3089.sh` | `bash scripts/verify-3089.sh r3` | 修后干净工作树 + 真实测试库 | 后端（handlers） | 构建退出 0；全包编译冒烟退出 0；定向用例全部 PASS、0 FAIL；新增 2 条 `message` 断言全过（404 分支文案 = `未找到用户` / `未找到订单`） | R3 |
| R4 基线 scoped 变更 + L1 映射不动点 + 范围文档不扩围 | `docs/ops/ascii-message-baseline.txt`、`docs/ops/ascii-message-scope.md`、`scripts/verify-3089.sh` | `bash scripts/verify-3089.sh r4` | 修后基线 vs 修前基线（首个 fix 提交的父提交 `4e34076b2`，711 行）+ 两端 `ERROR_MESSAGE_MAP` + 扫描器 `--report` | 仓库 | 修前基线 711 行 → 修后 707 行；新增行 0、删 4 行（rental 2 + points 1 + settlement `user sync failed` 1）、改计数 2 行；本单 4 文件以外的行零改动；扫描器 `--check` 的 `REMOVED=0`（基线 = 当前发射集合）；两端 L1 的 4 个键仍在且中文值与新字面量逐字相等；范围文档只新增 1 段（冻结表数字零改动） | R4 |
| R5 `--prefix user` 端点示例平价闸由红转绿 | `docs/spec/api/api.md`、`scripts/verify-3089.sh` | `bash scripts/verify-3089.sh r5` | 修后文档 vs 修后实现 | 仓库 | 平价闸退出 0、`VIOLATION=0`、`MATCH=10`；doc diff 只改 3 行示例文案，其余示例与接口描述零改动 | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修前树 = 首个 `fix(issue-3089)` 提交的父提交（4 个 handler 文件快照）；修后 = 工作树同名文件 | `bash scripts/verify-3089.sh r1` | `docs/evidence/3089/R1-scan.txt` | provenance 首行；`BEFORE_BATCH_UNIQUE=7`、`BEFORE_BATCH_OCC=19`、`BEFORE_CUSTOMER_SITES=13`、`AFTER_BATCH_UNIQUE=3`、`AFTER_BATCH_OCC=6`、`AFTER_CUSTOMER_SITES=0`、`OUT_OF_SCOPE_SITES=6`、`NEW_ASCII=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | 仍有顾客可达 ASCII 站点 → `AFTER_CUSTOMER_SITES` 大于 0；顺手改 staff/admin 分支 → `OUT_OF_SCOPE_SITES` 小于 6；把英文挪到 `data`/变量形态 → `NEW_ASCII` 大于 0；未跑扫描闸 → `SCAN_CHECK_EXIT` 非 0 |
| R2 | 本单全部 `(feat|fix)(issue-3089)` 非 merge commit 对 §0.B 4 个 Go 文件的 union diff | `bash scripts/verify-3089.sh r2` | `docs/evidence/3089/R2-diff.txt` | `PRODUCT_GO_FILES_CHANGED=4`、`MESSAGE_LINES_CHANGED=26`、`NON_MESSAGE_LINES_CHANGED=0`；末行 `RESULT: PASS` | 改 `code`/HTTP/分支/日志 → `NON_MESSAGE_LINES_CHANGED` 大于 0；误改第 5 个 Go 产品文件 → `PRODUCT_GO_FILES_CHANGED` 为 5；只改一半站点 → `MESSAGE_LINES_CHANGED` 不等于 26 |
| R3 | 真实测试库（`POSTGRES_*` / `TUNELOOP_TEST_DB` 可覆盖；不可达硬失败，禁 skip）+ §2 N1/N2 | `bash scripts/verify-3089.sh r3` | `docs/evidence/3089/R3-tests-build.txt` | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`TEST_FAIL_LINES=0`、`MESSAGE_SUBTESTS=2`；末行 `RESULT: PASS` | 仍未中文化（用例期望中文）→ `GO_TEST_EXIT` 非 0 / `TEST_FAIL_LINES` 大于 0；编译失败 → `BUILD_EXIT` 非 0；零用例执行 → `MESSAGE_SUBTESTS` 小于 2 |
| R4 | 修前基线 = 首个 fix 提交的父提交（`4e34076b2`，实测 711 行）的 `docs/ops/ascii-message-baseline.txt`；两端 `ERROR_MESSAGE_MAP`；修前范围文档 | `bash scripts/verify-3089.sh r4` | `docs/evidence/3089/R4-baseline-map.txt` | `BASELINE_ROWS_BEFORE=711`、`BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=4`、`BASELINE_DECREMENTED_ROWS=2`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_ROWS_AFTER=707`、`SCAN_REMOVED=0`、`L1_KEYS_PC=4`、`L1_KEYS_MOBILE=4`、`L1_VALUES_MATCH_LITERALS=4`、`SCOPE_DOC_NOTE_ADDED=1`、`SCOPE_DOC_FROZEN_ROWS_CHANGED=0`；末行 `RESULT: PASS` | 只删 3 行（留下本单自身 stale 行 `user_settlement.go → user sync failed`）→ `BASELINE_REMOVED_ROWS=3` / `BASELINE_ROWS_AFTER=708` / `SCAN_REMOVED=1`；全仓刷新基线 / 顺带删他人行 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删掉 L1 键 → `L1_KEYS_*` 小于 4；中文文案与 L1 值不一致（如写「用户不存在」）→ `L1_VALUES_MATCH_LITERALS` 小于 4；改范围文档冻结数字 → `SCOPE_DOC_FROZEN_ROWS_CHANGED` 大于 0 |
| R5 | 修后 `docs/spec/api/api.md` vs 修后实现（`CreateOrder` / `BatchCreateOrder` / `OCRIDCard`） | `bash scripts/verify-3089.sh r5` | `docs/evidence/3089/R5-doc-parity.txt` | `DOC_PARITY_USER_EXIT=0`、`DOC_PARITY_USER_VIOLATION=0`、`DOC_PARITY_USER_MATCH=10`、`DOC_EXAMPLE_LINES_CHANGED=3`；末行 `RESULT: PASS` | 示例仍写英文（`success` / `OCR service not configured`）→ `DOC_PARITY_USER_VIOLATION` 大于 0、退出码非 0；顺手改其它示例/描述 → `DOC_EXAMPLE_LINES_CHANGED` 不等于 3；改平价闸脚本适配实现 → 违反 D8，审计 REJECT |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance`）。
- **title/section order**：provenance → 本合同 token 行 → `RESULT: PASS|FAIL`（`verify_lib_finish` 对账）。
- **ID set**：R1 = 9 token；R2 = 3；R3 = 5；R4 = 12；R5 = 4；不得增删。
- **language**：token 名全大写英文，取值整数（`0`/`1`/计数）。
- **derived values**：`BEFORE_*` 由首个 fix 提交的父提交单文件计数派生；`AFTER_*` 由权威扫描器在当前树上的 per-(file,message) 行派生；`OUT_OF_SCOPE_SITES` 由「文件内 ASCII 站点 − §0.B 顾客可达站点」派生；`BASELINE_*` 由基线的行级 diff 派生；`L1_*` 由两端映射表逐行派生；禁止手填。
- **negative**：见 G0 各行 negative 列；`negative_result` 必须写入 `docs/evidence/3089/evidence.json`。
- **evidence_type**：R1/R2/R4/R5 = `static`（扫描器/差异/基线/平价闸的确定性判定）；R3 = `runtime`（HTTP 级 handler 断言）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3089.sh r1` | `docs/evidence/3089/R1-scan.txt` | exit 0；首行 provenance；含 `BEFORE_BATCH_UNIQUE=7`、`BEFORE_BATCH_OCC=19`、`BEFORE_CUSTOMER_SITES=13`、`AFTER_BATCH_UNIQUE=3`、`AFTER_BATCH_OCC=6`、`AFTER_CUSTOMER_SITES=0`、`OUT_OF_SCOPE_SITES=6`、`NEW_ASCII=0`、`SCAN_CHECK_EXIT=0`；末行 `RESULT: PASS` | PASS（9 token 全为期望值） | 任一顾客可达站点未译 → `AFTER_CUSTOMER_SITES` 大于 0；改到 staff/admin 分支 → `OUT_OF_SCOPE_SITES` 小于 6；新增英文或其他形态泄漏 → `NEW_ASCII` 大于 0 | dev |
| R2 | `bash scripts/verify-3089.sh r2` | `docs/evidence/3089/R2-diff.txt` | exit 0；首行 provenance；含 `PRODUCT_GO_FILES_CHANGED=4`、`MESSAGE_LINES_CHANGED=26`、`NON_MESSAGE_LINES_CHANGED=0`；末行 `RESULT: PASS` | PASS（3 token 全为期望值） | 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 0；多改一个 Go 产品文件 → `PRODUCT_GO_FILES_CHANGED` 为 5；漏改站点 → `MESSAGE_LINES_CHANGED` 不等于 26 | dev |
| R3 | `bash scripts/verify-3089.sh r3` | `docs/evidence/3089/R3-tests-build.txt` | exit 0；首行 provenance；含 `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`GO_TEST_EXIT=0`、`TEST_FAIL_LINES=0`、`MESSAGE_SUBTESTS=2`；末行 `RESULT: PASS` | PASS（5 token 全为期望值） | 未中文化（断言期望中文）→ `GO_TEST_EXIT` 非 0 且 `TEST_FAIL_LINES` 大于 0；编译失败 → `BUILD_EXIT` 非 0；零用例执行 → `MESSAGE_SUBTESTS` 小于 2 | dev |
| R4 | `bash scripts/verify-3089.sh r4` | `docs/evidence/3089/R4-baseline-map.txt` | exit 0；首行 provenance；含 `BASELINE_ROWS_BEFORE=711`、`BASELINE_ADDED_ROWS=0`、`BASELINE_REMOVED_ROWS=4`、`BASELINE_DECREMENTED_ROWS=2`、`BASELINE_UNRELATED_ROWS_CHANGED=0`、`BASELINE_ROWS_AFTER=707`、`SCAN_REMOVED=0`、`L1_KEYS_PC=4`、`L1_KEYS_MOBILE=4`、`L1_VALUES_MATCH_LITERALS=4`、`SCOPE_DOC_NOTE_ADDED=1`、`SCOPE_DOC_FROZEN_ROWS_CHANGED=0`；末行 `RESULT: PASS` | PASS（12 token 全为期望值；`AFTER = BEFORE − REMOVED_ROWS` = 711 − 4 = 707） | 只删 3 行（保留本单自身 stale 行）→ `BASELINE_REMOVED_ROWS=3`、`BASELINE_ROWS_AFTER=708`、`SCAN_REMOVED=1`；全仓刷新基线 / 删他人行 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_*` 小于 4；文案与 L1 值不一致 → `L1_VALUES_MATCH_LITERALS` 小于 4；改冻结数字 → `SCOPE_DOC_FROZEN_ROWS_CHANGED` 大于 0 | dev |
| R5 | `bash scripts/verify-3089.sh r5` | `docs/evidence/3089/R5-doc-parity.txt` | exit 0；首行 provenance；含 `DOC_PARITY_USER_EXIT=0`、`DOC_PARITY_USER_VIOLATION=0`、`DOC_PARITY_USER_MATCH=10`、`DOC_EXAMPLE_LINES_CHANGED=3`；末行 `RESULT: PASS` | PASS（4 token 全为期望值） | 示例仍是英文 → `DOC_PARITY_USER_VIOLATION` 大于 0；多改示例行 → `DOC_EXAMPLE_LINES_CHANGED` 不等于 3；改平价闸脚本适配实现 → 违反 D8 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3089/R1-scan.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3089/R2-diff.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3089/R3-tests-build.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3089/R4-baseline-map.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3089/R5-doc-parity.txt` | `# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|---------------------------|
| D1 顾客可达 emitter 中文化、两端 `ERROR_MESSAGE_MAP` 一字不改；新中文文案逐字等于 L1 中文值（顾客可见文本零变化） | Architect | 本计划接受即锁定 | 删/改映射键会让批外 emitter（`warehouse.go`、`appeal.go`、`instrument.go`、`repair.go` 等）的英文重新外溢；改文案措辞会让 `L1_VALUES_MATCH_LITERALS` 非 4 → R4 判红 |
| D2 范围 = `userOptionalAuth` 顾客分支；`authRequired`/`userRequired`（staff/admin）分支不动（§0.A 的 6 个站点） | Architect | 本计划接受即锁定 | 扩围会让 `OUT_OF_SCOPE_SITES` 非 6，并违反正文「staff-only 路由不动」 |
| D3 只改 `"message"` 字符串字面量：`code`、HTTP 状态、分支顺序、判定条件、`data` 字段、日志零改动 | Architect | 本计划接受即锁定 | 改码会让 R2 `NON_MESSAGE_LINES_CHANGED` 大于 0，前端 `code_map` 与用例漂移 |
| D4 基线按本单 6 行 scoped 编辑（**删 4 行** + 改 2 行计数），不跑全仓 `--update-baseline`；删行集合 = 本单 4 文件中因 B1 中文化而消失的行（`user_rental.go` ×2、`user_points.go` ×1、`user_settlement.go → user sync failed` ×1） | Architect | 本计划接受即锁定 | 全仓刷新会把他人文件的行走势一并改写 → R4 `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；少删本单自身 stale 行 → `BASELINE_REMOVED_ROWS=3` / `BASELINE_ROWS_AFTER=708` / 扫描器 `REMOVED=1`（Rev 2 明确该情形为**红**） |
| D5 **他人** stale 行与 `repair_service.go` 不动：本单只处理存量**代码内**ASCII 站点与本单自身产生的 stale 行 | Architect | 本计划接受即锁定 | Rev 2 实测父提交 `REMOVED=0`（Rev 1 引用的 `REMOVED=37` 历史族已不存在），故本单不存在「顺手清历史 stale 行」的合法空间；若审计要求清理他人行，必须另立 Issue（改他人行会让 `BASELINE_UNRELATED_ROWS_CHANGED` 非 0） |
| D6 不统一 `user sync failed` 与 `user_onboarding.go` 既有「同步用户资料失败，请稍后重试」的措辞 | Architect | 本计划接受即锁定 | 统一措辞会改动已中文化的 5 处（越界扩围）且改变用户可见文本；本单以「与 L1 逐字一致 + 零可见变化」为准则。措辞统一如需要，另立 Issue |
| D7 全量 `go test ./...` 不在本单行级执行（#2651）：行级只跑定向用例 + 编译冒烟，全量由 Gate-Board #2450 波次承担 | Architect + Owner | Gate-Board #2450 必须 OPEN 且含 `type:batch` | 看板关闭/换波时 `/work` 需重新绑定（否则 `E_GATE_SCOPE_UNBOUND`） |
| D8 `docs/spec/api/api.md` 只对齐 3 行存量示例；不改 `scripts/check-api-doc-messages.sh` 的规则/语义，不改其它示例与接口描述 | Architect | 本计划接受即锁定 | 改平价闸脚本以适配实现构成「改规则适配实现」，审计 REJECT；扩行会让 `DOC_EXAMPLE_LINES_CHANGED` 不等于 3 |
| D9 本单不新增 i18n 键、不改 `resolveErrorMessage` 层序、不改扫描器/基线语义（验收工具不动） | Architect | 本计划接受即锁定 | 同批改验收工具（`scan-ascii-messages.sh`、基线语义）会构成「改规则适配实现」，审计 REJECT |
| D10 R4 的基线锚点 = **首个 `fix(issue-3089)` 提交的父提交**（当前 `4e34076b2`，基线 711 行）；`BASELINE_ROWS_BEFORE/AFTER` 的绝对值只在该锚点下成立，唯一不变量 = `AFTER = BEFORE − REMOVED_ROWS`（711 − 4 = 707）。**分支若被 rebase**（改变首个 fix 提交的父提交）或锚点行数被他人改写 → 按 `plan_gap` 升级重出计划，不得静默改期望值 | Architect | 本计划接受即锁定 | 静默改 R4 期望值以「适配」漂移基线 = 改验收断面适配输入，审计 REJECT；Rev 1 的 757 正是「计划快照数值 ≠ 执行锚点数值」导致的返工，Rev 2 用 `BASELINE_ROWS_BEFORE` 把锚点显式化 |

## Out of Scope

- **staff/admin 用户族分支**（D2）：`GetUserIdPhotos`（`user_onboarding.go:428`）、`AdminUploadIDPhoto`（`:462`/`:468`）、`AdminDeleteIdPhoto`（`:566`/`:585`）、`StaffRefundOrder`（`user_settlement.go:1826`）——6 个 ASCII 站点保持英文。
- **`repair_service.go` 与**他人** stale 行**（D5）：`repair_service.go` 0 命中且基线无行；父提交实测 `REMOVED=0`，无历史 stale 行待清。已合入批次的 `verify-2797.sh r4`（`EXEMPT_ROWS_PRESENT=13`，实测已 10）与 `verify-2798.sh r4`（`8`，实测已 7）的**冻结期望修复**属独立动作（改已关闭批次的验收脚本 = 改验收断面），不在本单；如 Owner 需要，另立 Issue。
- **其余 handler 文件**：`warehouse.go`、`appeal.go`、`instrument.go`、`repair.go`、`instrument_media.go`、`api.go`、`guarantor.go` 等仍在发射同名 ASCII 键——属其它批次/冻结清单，本单不改，也不删 L1 键（D1）。
- **表达式形态上游原文直出**：`docs/ops/ascii-message-expr-baseline.txt` 冻结族（#2866）本单零改动。
- **前端 `ERROR_MESSAGE_MAP` / `resolveErrorMessage` / 层序**：零改动（D1/D9）。
- **全仓基线刷新**（`--update-baseline`）与 `repair_service.go` stale 行清理：不做（D4/D5）。
- **全量 `go test ./...` 与 `npm` 构建**：由 Gate-Board #2450 波次承担（D7）。
- **兄弟批次边界**：orders 族订单文件、public 族文件与内联 URL/文案不在本单（各自批次）；共享的 `docs/ops/ascii-message-baseline.txt` 按行 scoped 编辑，若并行合入需按 `origin/develop` 重新对齐后重跑 R4。

## Dependencies

- 无阻塞前置（前序同族批次均已合入；父任务为批次登记单，非本单前置）。

## Core Update

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | §1.3 已规定「403/404 业务分支 `message` 必须中文」「5xx 必须是固定字面量」；但 `POST /api/user/orders`、`POST /api/user/orders/batch` 的 200 示例仍写 `"success"`，`POST /api/user/idcard-ocr` 的未配置示例仍写 `"OCR service not configured"` | 上述 3 行示例文案分别改为 `"下单成功"` / `"下单成功"` / `"证件识别服务未配置"`（与实现现存字面量逐字一致，见 §3 B4） | 端点示例平价闸（#2902）要求示例 = 实现现存 `message`；3 处存量漂移使 `--prefix user` 判红，且其中 2 处正是本单文件的 200 文案 |
| `docs/ops/ascii-message-scope.md` | §1.1 的 L1 映射豁免清单把 `user not found` / `user sync failed` / `order not found` 记为「保持英文」 | §1.1 末尾追加一段：B1（本单）已把 user 族**顾客可达** emitter 的 4 个键改为中文，L1 键保留供批外 emitter；§1.1/§2 既有计数表零改动 | 该文档自称「P2 范围的唯一权威文档」；不登记会使文档口径与实现静默漂移（防「静默扩围」） |

### Files

- `backend/handlers/user_rental.go`
- `backend/handlers/user_onboarding.go`
- `backend/handlers/user_settlement.go`
- `backend/handlers/user_points.go`
- `backend/handlers/user_messages_3089_test.go`
- `docs/spec/api/api.md`
- `docs/ops/ascii-message-baseline.txt`
- `docs/ops/ascii-message-scope.md`
- `scripts/verify-3089.sh`
- `docs/evidence/3089/plan.md`
- `docs/evidence/3089/R1-scan.txt`
- `docs/evidence/3089/R2-diff.txt`
- `docs/evidence/3089/R3-tests-build.txt`
- `docs/evidence/3089/R4-baseline-map.txt`
- `docs/evidence/3089/R5-doc-parity.txt`
- `docs/evidence/3089/evidence.json`
- `docs/evidence/3089/work-summary.md`
- `docs/evidence/3089/changed-files.txt`
- `docs/evidence/3089/pre-ready-3089.json`

### Workload

- Size: M
- Basis: 4 个 Go 产品文件（13 个 `message` 站点）+ 1 个新测试文件（2 条断言）+ 3 行核心文档示例 + 1 段范围文档登记 + 1 份基线（**删 4 行**、改 2 行）+ 1 个证据执行器（含 R4 新增 `BASELINE_ROWS_BEFORE` token）+ 5 条证据行；无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（扫描器计数可逐条复现；路由归属已逐行核对 `backend/main.go`；4 条文案的 L1 值已逐字读取；`--prefix user` 平价闸已在临时副本上验证转绿）
- 备注：`select-checks.sh` 输出 `WARN:CHECK_UNKNOWN_TAG status:todo` / `debt` / `backend`（状态与领域标签非任务特征标签，未映射 checks 模块，已按内联最小步骤执行）

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3089.sh r1 r2 r3 r4 r5`（一次产出 5 份 artifact，并由 `verify_lib_finish 3089` 逐行对账）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3089 --summary-file docs/evidence/3089/work-summary.md --changed-files docs/evidence/3089/changed-files.txt --evidence-file docs/evidence/3089/evidence.json --report docs/evidence/3089/pre-ready-3089.json`
- 全量：`go test ./...` 由 Gate-Board #2450 波次承担（本单不改前端、不改 DB/API 契约）。
- 部署侧：无（只改后端文案字面量、测试、基线与仓库文档/证据；不触碰预生产/生产数据）。

*Model: DeepSeek V4.1 Flash 1017*



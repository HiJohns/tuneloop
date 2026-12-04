## Accepted Plan — #3028 bindmsg 称呼缺口收尾（Rev 2）：11 个带 `binding:"required"` 的字段登记中文称呼

**Tags**: code:go, api-contract
**依赖**: none

> **Rev 2 变更（相对 Rev 1，`accepted + needMore` 补计划）**
>
> Rev 1 按 `docs/evidence/2883/R5-build-audit.txt` 的 `AUDIT_FALLBACK_VALIDATION=7` 锁定 7 个字段。
> 复核发现该盘点**把 4 个字段判成了「仅类型错误面」**（`BINDING=no`），原因是盘点的行去重口径：
> `scripts/verify-2883.sh` 生成行时按 `(field, scope)` 去重，而站点桶按 `(field, has_binding)` 拆分，
> 同一 JSON 名同时存在 `required` 与非 `required` 站点时，`sorted()` 先产出 `has_binding=False` 的那桶，
> 随后 `covered.add((field, scope))` 把 `True` 行**丢弃** → 该字段被记成 `FALLBACK_UNREGISTERED|no`。
> 实测 4 例均如此（§0 #5 给出逐条对照）。Rev 2 按仓库实态把收口面扩为 **11 个字段**，
> 其余口径（全局表、不改调用方、不改作用域表）不变。

> **Architect 裁定摘要（`origin/develop` @ `574cdc641`）**
>
> 1. **缺陷成立且可复现**：11 个字段带 `binding:"required"`、绑定失败已走 `bindmsg.Message(err)`，
>    但 `backend/bindmsg/bindFieldLabels` 无对应条目 → `fieldLabel` 回落 JSON snake 名 →
>    用户看到 `参数不合法：leg不能为空`、`参数不合法：category_id不能为空` 等 ASCII 文案。
> 2. **称呼定稿（Issue 正文把最终称呼留给 Architect）**：见 §2 定稿表 11 行，全部纯中文、无 `[A-Za-z]`。
> 3. **不新增端点作用域**：11 个 JSON 名的用户面绑定位点都不存在「同名异义」冲突
>    （`technician_id` 两处同义；`category_id` 只用于乐器分类；`iv`/`encrypted_data` 只用于微信手机号解密）
>    → 进全局表即可，`bindFieldLabelsScoped` 不动（#2883 D6：作用域只用于同名异义）。
> 4. **不改调用方 handler**：#2881 已把这些位点统一到 `bindmsg.Message(err)`（`CreateInstrument` 走
>    `MessageScoped("instrument")`），本单只补表；R2 的证据是「handler 生产入口」，不是新增调用点。
> 5. **「仅类型错误面」剩余面移交 Follow-up**：Rev 1 的 80 条清单中 `category_id` / `technician_id` /
>    `encrypted_data` / `iv` 属 required 面（并入本单），实际类型错误面余 **76 条** → #3030（已按新口径更正）。
> 6. **与 #2882 的次序**：#2882（`api.md` §5.5.1 示例改 `40002` + 中文文案）需要本单登记的
>    `category_id`→分类 才能写出「示例文案 = `bindmsg` 派生值」；#2882 已把 #3028 写入依赖并前置校验本表条目。
> 7. **不碰核心文档**：`docs/spec/api/api.md` 的绑定失败文案统一写成 `<字段称呼>不能为空` 占位（`:4741`、`:4806`），
>    未逐字段 pin（`category_id` 的示例由 #2882 负责）；`AGENTS.md` / `README.md` 与本单无冲突 → 不需要 `## Core Update`。

### 0. 现状判定（逐条实测，`origin/develop` @ `574cdc641`）

| # | 事实 | 证据（可复现） |
|---|------|----------------|
| 1 | 11 个 required 面字段未登记称呼 | `python3` 扫 `backend/handlers/*.go`（排除 `_test.go`）中同含 `json:"<name>"` 与 `binding:"required"` 的行，再对 `bindFieldLabels` 求差：`REQUIRED_TAGGED=102`、`UNREGISTERED_REQUIRED=11`（逐条见 §0.2）。单点抽验：`grep -c '"leg":' backend/bindmsg/bindmsg.go` = 0，`'"category_id":'` = 0 |
| 2 | 11 个字段的绑定失败均走 bindmsg（不是裸 `err.Error()`） | `backend/handlers/instrument.go:283`（`MessageScoped("instrument")`）、`auth.go:1120-1122`（`Message`）、`repair_service.go:809`/`:897`/`:1364`/`:1419`/`:1816`、`user_rental.go:1595`、`auth.go:1235`、`wechat_bind.go:306` 全部为 `bindmsg.Message*(err)` + `code: 40002` |
| 3 | 位点与字段对应（12 个 required 站点 / 11 个字段） | §0.2 表；`technician_id` 有 2 个 required 站点（`repair_service.go:807` SelectTechnician、`:895` Reassign） |
| 4 | 生产路由已注册（复现入口） | §0.1 表 10 条（`bash scripts/api-endpoint-check.sh --check` 对本计划 `OK=10 UNKNOWN=0`） |
| 5 | 盘点的 4 个漏判来自分桶去重 | `scripts/verify-2883.sh` 的 `site_counts` 键为 `(file, scope, field, has_binding)`，行循环 `for (name, scope, field, has_binding), count in sorted(site_counts.items())` + `covered.add((field, scope))`：`False` 桶先入 → `True` 桶被跳过。实测 4 例：`category_id`（`instrument.go:53` required + `:75` 可选 + `api.go:652` 可选）、`technician_id`（`repair_service.go:449` 可选 + `:807`/`:895` required）、`encrypted_data`（`auth.go:632` 可选 + `:1115` required）、`iv`（`auth.go:633` 可选 + `:1116` required）；盘点文件对应行为 `FALLBACK_UNREGISTERED\|no` |
| 6 | 同族契约期望由 `FieldLabel` 派生，补表不会破坏它们 | `backend/handlers/bind_migration_2881_test.go:204`（`want()` = `bindmsg.FieldLabel(field)` + suffix）+ 文件头注释「label table is owned by #2883」 |
| 7 | 无任何测试/前端硬编码这 11 个 ASCII 文案 | `grep -rn '参数不合法：\(…11 名…\)' backend --include=*.go` → 0 命中；全仓 `*.{go,js,jsx,ts,tsx,md}` 搜 `X不能为空`（X∈11 名）→ 0 命中 |
| 8 | `docs/spec/api/api.md` 未逐字段 pin 文案 | `grep -c 参数不合法 docs/spec/api/api.md` → 3 处，均为 `<字段称呼>` 占位（`:1621`、`:4741`、`:4806`） |
| 9 | 类型错误面剩余 76 条（`80 − 4`） | Rev 1 的 80 条清单剔除 `category_id`/`technician_id`/`encrypted_data`/`iv`（#5，实为 required 面）→ 76；另 `userId` 经 `camelToSnake` 早已解析（Rev 1 §0 #9）→ 列表移交 #3030 |

### 0.1 本单涉及的端点（唯一权威 = `backend/main.go` 注册表）

> 来源：`bash scripts/api-endpoint-check.sh --extract`；R2 的 23 个用例全部命中下表 10 条真实路由，不使用臆造路径。

| # | 端点（METHOD + 完整路径） | 注册位置 | 绑定位点 | 触发字段 |
|---|---|---|---|---|
| E1 | `POST /api/instruments` | `backend/main.go:452` | `handlers.CreateInstrument` | `category_id` |
| E2 | `POST /api/user/repair-services/:id/select-technician` | `backend/main.go:875` | `RepairServiceHandler.SelectTechnician` | `technician_id` |
| E3 | `POST /api/repair-services/:id/reassign` | `backend/main.go:736` | `RepairServiceHandler.Reassign` | `technician_id` |
| E4 | `POST /api/wx/phone` | `backend/main.go:259` | `AuthHandler.WxPhone` | `encrypted_data`、`iv` |
| E5 | `POST /api/repair-services/:id/legs` | `backend/main.go:728` | `RepairServiceHandler.AddLegFee` | `leg` |
| E6 | `POST /api/repair-services/:id/adjust` | `backend/main.go:729` | `RepairServiceHandler.Adjust` | `new_quote_cents`、`incurred_cents` |
| E7 | `POST /api/user/repair-services/:id/review` | `backend/main.go:881` | `RepairServiceHandler.Review` | `rating` |
| E8 | `POST /api/rental/calculate` | `backend/main.go:804` | `UserRentalHandler.CalculateRental` | `days` |
| E9 | `POST /api/auth/refresh` | `backend/main.go:251` | `AuthHandler.Refresh` | `refresh_token` |
| E10 | `POST /api/wechat-bind/merge` | `backend/main.go:294` | `WechatBindHandler.MergeBind` | `merge_ticket` |

### 0.2 11 个字段 × 位置（required 站点，实测）

| 字段 | required 站点 | 同名字段的非 required 站点（→ 盘点误判根源） |
|---|---|---|
| `category_id` | `instrument.go:53` | `instrument.go:75`、`api.go:652` |
| `technician_id` | `repair_service.go:807`、`repair_service.go:895` | `repair_service.go:449` |
| `encrypted_data` | `auth.go:1115` | `auth.go:632` |
| `iv` | `auth.go:1116` | `auth.go:633` |
| `leg` | `repair_service.go:1361` | —（`models.go:719` 内部结构，不经绑定） |
| `new_quote_cents` | `repair_service.go:1416` | — |
| `incurred_cents` | `repair_service.go:1417` | — |
| `rating` | `repair_service.go:1812` | —（`models.go:730` 内部结构） |
| `days` | `user_rental.go:1593` | —（`models.go:1516`、`services/rent_calculator.go:22` 内部） |
| `refresh_token` | `auth.go:1232` | `auth.go:33`、`services/iam.go:78`/`:508`（内部 DTO） |
| `merge_ticket` | `wechat_bind.go:304` | `services/iam.go:626`（内部 DTO） |

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. **称呼表的唯一 owner** = `backend/bindmsg/bindmsg.go`（`bindFieldLabels` / `bindFieldLabelsScoped`）；
  2. **绑定位点清单** = handler 结构体的 `json` + `binding:` tag 与 `bindmsg.Message*(err)` 分支（逐行 `grep`/静态扫描，§0.2）；
  3. **历史盘点** = `docs/evidence/2883/R5-build-audit.txt`（快照 `commit=2f0aa72f8024a873bc3f795ed48df973835547aa`）——**只读**，本单不重写 #2883 证据，只登记其漏判（§0 #5）；
  4. **基线** = `origin/develop` @ `574cdc641`（HEAD 与之一致）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect，不自行扩围）：
  1. 11 个 JSON 名在 `bindmsg.go` 命中数仍为 **0**（若已被他人登记 → 停下，核对称呼是否与本表一致）；
  2. 12 个 required 站点仍为 `bindmsg.Message*(err)` + `code: 40002`（若被改签名/换出口 → 本单 R2 入口失效）；
  3. `grep -c 'AUDIT_FALLBACK_VALIDATION=7' docs/evidence/2883/R5-build-audit.txt` = 1（对照快照仍可读）；
  4. `git merge-base --is-ancestor origin/develop HEAD`。
- **损坏输入拒绝规则**：
  1. 若 11 名之外仍存在**第 12 个** required 面未登记字段 → 停下，写 `root_cause: plan_gap` + `plan_delta:`
     走 `scripts/escalation_router.sh`（禁止静默把新字段塞进矩阵）；
  2. 若某名存在**同名异义**的第二用户面站点（语义不同）→ 同样 `plan_gap`（作用域决策属 Architect）；
  3. 红绿实证若 `BASE` 树选择器**不红** → `root_cause: fixture_mismatch`，禁止放宽/删除 R3；
  4. 红树因环境（无一次性 PG / Go 缺失）失败 → `tool_gap`，不得把环境错误记成 `RED_*=1`。
- **工具盲区（显式登记）**：
  1. 本单**不重跑** `scripts/verify-2883.sh r5`（内嵌 `go build` + 全族点名，且产物落 `docs/evidence/2883/`，
     重跑会污染已完成单的证据）；替代口径 = 「11 名静态差集 + 23 例 handler 实驱动 + 红绿」；
  2. 本单的静态差集**只认 `binding:"…"` 中带 `required` 的行**，不含 `required_if`/`dive` 等复合标签
     （那些字段要么已登记，要么属 #3030 的类型错误面）；
  3. 「未登记」≠「一定泄漏 ASCII」：`fieldLabel` 有 `camelToSnake` 二次解析；本单 11 名两种写法都解析失败（已核）；
  4. 红绿实证的 base 树需要一次性 PostgreSQL（`127.0.0.1:15433`），本机若无则 R3 判 `tool_gap`（不静默跳过）。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `backend/bindmsg/bindmsg.go` | `bindFieldLabels` 追加 11 条（§2.1 定稿表），附 `// ---- #3028 扩面 ----` 注释说明来源（乐器创建/维修指派/微信手机号/分段物流/加价/评价/续租计算/会话续期/扫码合并）；**不动** `bindFieldLabelsScoped` |
| C2 | `backend/bindmsg/bindmsg_3028_test.go`（新增） | 表驱动单测：11 行逐字段等值（JSON 名 + Go 字段名双写法）+ 全表无 ASCII；`required` 面 11 条 + 类型错误面 11 条渲染；未登记探针仍回落（负例机制保持） |
| C3 | `backend/handlers/bind_labels_3028_test.go`（新增） | 生产入口契约：12 个 required 站点 + 11 个类型错误面 = 23 例，断言 400 + 40002 + 精确中文 + 无 ASCII + ASCII 旧形态**不出现**；复用 #2881 的 fixture helper（`bind2881Fixture`/`bind2881Call`），不复制 DB seed |
| C4 | `scripts/verify-3028.sh`（新增，可执行） | 证据执行器 `r1`/`r2`/`r3`（红绿），stdout 即产物（首行 provenance），重命令经 `heavy-run.sh` 取锁，一次性 PG `127.0.0.1:15433` |
| C5 | `docs/evidence/3028/*` | `R1-label-table.txt`、`R2-handler-msgs.txt`、`R3-red-green.txt`、`evidence.json`、`plan.md`、`work-summary.md`、`changed-files.txt`、`pre-ready-3028.json` |

#### 2.1 称呼定稿表（R1/R2 断言词表，逐行）

| JSON 名 | Go 字段 | 称呼 | required 面文案 | 类型错误面文案 |
|---|---|---|---|---|
| `category_id` | `CategoryID` | 分类 | 参数不合法：分类不能为空 | 参数不合法：分类类型不正确 |
| `technician_id` | `TechnicianID` | 维修师傅 | 参数不合法：维修师傅不能为空 | 参数不合法：维修师傅类型不正确 |
| `encrypted_data` | `EncryptedData` | 手机号密文 | 参数不合法：手机号密文不能为空 | 参数不合法：手机号密文类型不正确 |
| `iv` | `IV` | 加密向量 | 参数不合法：加密向量不能为空 | 参数不合法：加密向量类型不正确 |
| `leg` | `Leg` | 物流段数 | 参数不合法：物流段数不能为空 | 参数不合法：物流段数类型不正确 |
| `new_quote_cents` | `NewQuoteCents` | 新报价金额 | 参数不合法：新报价金额不能为空 | 参数不合法：新报价金额类型不正确 |
| `incurred_cents` | `IncurredCents` | 已发生金额 | 参数不合法：已发生金额不能为空 | 参数不合法：已发生金额类型不正确 |
| `rating` | `Rating` | 评分 | 参数不合法：评分不能为空 | 参数不合法：评分类型不正确 |
| `days` | `Days` | 租赁天数 | 参数不合法：租赁天数不能为空 | 参数不合法：租赁天数类型不正确 |
| `refresh_token` | `RefreshToken` | 刷新令牌 | 参数不合法：刷新令牌不能为空 | 参数不合法：刷新令牌类型不正确 |
| `merge_ticket` | `MergeTicket` | 合并凭证 | 参数不合法：合并凭证不能为空 | 参数不合法：合并凭证类型不正确 |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 结论 | 依据 |
|---|---|---|---|
| S1 | `bind_migration_2881_test.go` 的 `REPAIR_SELECT_TECHNICIAN` / `REPAIR_REASSIGN` / `AUTH_WX_PHONE` / `AUTH_REFRESH` / `REPAIR_ADD_LEG_FEE` / `REPAIR_ADJUST` / `REPAIR_REVIEW` / `RENTAL_CALCULATE` 期望文案 | **翻转（随表变化）**：`technician_id不能为空` → `维修师傅不能为空`、`encrypted_data不能为空` → `手机号密文不能为空`、`refresh_token不能为空` → `刷新令牌不能为空`、`leg不能为空` → `物流段数不能为空`、`new_quote_cents不能为空` → `新报价金额不能为空`、`rating不能为空` → `评分不能为空`。断言代码不改（`want()` 由 `FieldLabel` 派生），期望值自动跟随 | §0 #6 |
| S2 | `TestUnknownFieldStillFallsBack`（未登记字段回落 JSON 名） | **保持**（机制不变，作为负例证明「表外字段仍回落」） | `bindmsg_2883_test.go` |
| S3 | 28 行 R1 计数（`LABELS_CHECKED=28`）与 5 条作用域覆盖 | **保持**（本单只加全局条目；`bindmsg_2883_test.go` 的 28 行 fixture 不动） | §0 #3 |
| S4 | 业务分支文案（`level_id is required`、`新报价与实际发生费用不能为空`、`评分必须在 1 到 5 之间` 等） | **保持**（只改绑定失败面） | `CreateInstrument` 的 `40001` 分支 + `bind_migration_2881_test.go` `BusinessBranch` 8 例 |
| S5 | `docs/evidence/2883/*` 历史证据（含 `AUDIT_FALLBACK_VALIDATION=7`） | **保持**（只读快照；漏判已在 §0 #5 与本单证据中登记，不回写） | §1 Source of truth #3 |
| S6 | `rating=0` 的响应文案 | **保持**（`required` 对 int 零值生效 → `评分不能为空`；范围文案只由业务分支在 1-5 之外给出） | D3 |
| S7 | #2882 §5.5.1 期望的示例文案「参数不合法：分类不能为空」 | **新增依赖（不翻转）**：本单登记 `category_id`→分类 后该示例才成立；#2882 依赖本单 | D8 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 称呼表 + 两个渲染面（单测） | `backend/bindmsg/bindmsg.go`、`backend/bindmsg/bindmsg_3028_test.go` | `bash scripts/verify-3028.sh r1`（内部 `go test ./bindmsg -run '^TestFieldLabel3028$'`） | 修后 HEAD | Linux + Go（heavy 节点） | `LABELS_3028=11`、`LABEL_ASCII_LEAK=0`、11 行 `ROW_3028 <name>=<称呼>`、`REQUIRED_MSGS=11`、`TYPE_MSGS=11`、`UNKNOWN_FALLBACK=1`、`RESULT: PASS` | R1 |
| R2 生产入口 23 例（12 required 站点 + 11 错类型面） | `backend/bindmsg/bindmsg.go`、`backend/handlers/bind_labels_3028_test.go` | `bash scripts/verify-3028.sh r2`（内部 `go test ./handlers -run '^TestBindLabels3028$'`） | 修后 HEAD + 一次性 PG 15433 | Linux + Go + PostgreSQL（heavy 节点） | `HANDLER_CASES=23`、`HANDLER_400=23`、`HANDLER_40002=23`、`HANDLER_EXACT=23`、`HANDLER_ASCII_LEAK=0`、`HANDLER_ASCII_NEGATIVE=0`、`RESULT: PASS` | R2 |
| R3 红绿实证（base 树必红 / 修后必绿） | `scripts/verify-3028.sh`、两个新测试文件 | `bash scripts/verify-3028.sh r3`（内部同一组 `-run` 选择器，base 与 fix 各一次） | `BASE_REF`（`origin/develop` 合并基）worktree + 修后 HEAD | Linux + Go + PostgreSQL（heavy 节点） | `RED_BINDMSG_FAIL=1`、`RED_HANDLER_FAIL=1`、`RED_ASCII_SHOWN=1`、`GREEN_BINDMSG_EXIT=0`、`GREEN_HANDLER_EXIT=0`、`RESULT: PASS` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/3028/pre-ready-3028.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3028 --summary-file docs/evidence/3028/work-summary.md --changed-files docs/evidence/3028/changed-files.txt --evidence-file docs/evidence/3028/evidence.json --report docs/evidence/3028/pre-ready-3028.json --affected-cmd "bash scripts/verify-3028.sh r1"` | 修后 HEAD 干净树 + 已 push `origin/issue-3028` | 仓库 + 门禁 | `.summary.result="PASS"`、`.summary.fail=0`、P4/P6/P12/P13/P14/P17 非 FAIL | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3028.sh r1 > docs/evidence/3028/R1-label-table.txt` | `docs/evidence/3028/R1-label-table.txt` | exit 0；首行 provenance；含 `LABELS_3028=11`、`LABEL_ASCII_LEAK=0`、`ROW_3028 category_id=分类`、`ROW_3028 technician_id=维修师傅`、`ROW_3028 encrypted_data=手机号密文`、`ROW_3028 iv=加密向量`、`ROW_3028 leg=物流段数`、`ROW_3028 new_quote_cents=新报价金额`、`ROW_3028 incurred_cents=已发生金额`、`ROW_3028 rating=评分`、`ROW_3028 days=租赁天数`、`ROW_3028 refresh_token=刷新令牌`、`ROW_3028 merge_ticket=合并凭证`、`REQUIRED_MSGS=11`、`TYPE_MSGS=11`、`UNKNOWN_FALLBACK=1`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 18 个 token 全为期望值 | 去掉表里任一新增条目后重跑 → 该 `ROW_3028` 变回落 JSON 名且 `LABEL_ASCII_LEAK>0` → 行红；把称呼写成含 ASCII 的 `leg段` → `LABEL_ASCII_LEAK>0` → 行红 | dev |
| R2 | `bash scripts/verify-3028.sh r2 > docs/evidence/3028/R2-handler-msgs.txt` | `docs/evidence/3028/R2-handler-msgs.txt` | exit 0；首行 provenance；含 `HANDLER_CASES=23`、`HANDLER_400=23`、`HANDLER_40002=23`、`HANDLER_EXACT=23`、`HANDLER_ASCII_LEAK=0`、`HANDLER_ASCII_NEGATIVE=0`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | 把 `category_id` 称呼改回 ASCII → `HANDLER_EXACT<23` 且 `HANDLER_ASCII_NEGATIVE>0` → 行红；把任一 handler 绑定失败分支改回裸 `err.Error()` → `HANDLER_EXACT` 下降且出现 `json:` 字样 → 行红 | dev |
| R3 | `bash scripts/verify-3028.sh r3 > docs/evidence/3028/R3-red-green.txt` | `docs/evidence/3028/R3-red-green.txt` | exit 0；首行 provenance；含 `RED_TREE_HEAD=`、`RED_BINDMSG_FAIL=1`、`RED_HANDLER_FAIL=1`、`RED_ASCII_SHOWN=1`、`GREEN_BINDMSG_EXIT=0`、`GREEN_HANDLER_EXIT=0`、`R3_OK=1`；末行 `RESULT: PASS` | 7 个 token 全为期望值 | base 树已被上游修好（选择器不红）→ `RED_BINDMSG_FAIL=0` 或 `RED_HANDLER_FAIL=0` → 行红（且按 §1 拒绝规则走 `escalation_router.sh`，禁止放宽）；修后树仍红 → `GREEN_*_EXIT` ≠ 0 → 行红 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3028 --summary-file docs/evidence/3028/work-summary.md --changed-files docs/evidence/3028/changed-files.txt --evidence-file docs/evidence/3028/evidence.json --report docs/evidence/3028/pre-ready-3028.json --affected-cmd "bash scripts/verify-3028.sh r1"` | `docs/evidence/3028/pre-ready-3028.json` | `jq -r .summary.result` = `PASS` 且 `jq -r .summary.fail` = `0`；P4/P6/P12/P13/P14/P17 为 PASS | gate 0 FAIL | P12 缺合同行 / P13 未 push `origin/issue-3028` / P14 provenance 与 evidence.json 失配 / P6 改动超出 `### Files` → 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 11 行称呼 fixture（§2.1，JSON 名 + Go 字段名双写法；类型错误面用真实 `json.Unmarshal` 产生的 `*json.UnmarshalTypeError`） | `go test ./bindmsg -run '^TestFieldLabel3028$'`（经 `scripts/verify-3028.sh r1`） | `docs/evidence/3028/R1-label-table.txt`（文本：11 行 `ROW_3028 …` + 汇总 token） |
| R2 | #2881 一次性 DB fixture（tenant/org/site/customer/instrument/order）+ 23 个请求体：12 个缺字段体（含 `technician_id` 两站点）+ 11 个错类型体，路由见 §0.1 E1–E10 | 真实 gin handler（`CreateInstrument`/`SelectTechnician`/`Reassign`/`WxPhone`/`AddLegFee`/`Adjust`/`Review`/`CalculateRental`/`AuthHandler.Refresh`/`WechatBindHandler.MergeBind`），经 `bind2881Call` 注入 actor | `docs/evidence/3028/R2-handler-msgs.txt` |
| R3 | base 树 = `git merge-base origin/develop HEAD` worktree（拷入两个新测试文件后运行，不放宽断言）+ 修后 HEAD | 同一组 `-run` 选择器，base 与 fix 各一次 | `docs/evidence/3028/R3-red-green.txt` |
| R4 | 修后 HEAD 干净树 + `origin/issue-3028` 已 push + `evidence.json` 已生成 | `pre-ready-check.sh 3028` | `docs/evidence/3028/pre-ready-3028.json`（gate JSON） |

### Assertions

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P14）；产物必须在 fix commit **之后**生成。
- **R1（逐条可复核）**：11 行 `ROW_3028 <json 名>=<称呼>` 与 §2.1 逐字一致；两种写法同值（如 `FieldLabel("CategoryID")` == `FieldLabel("category_id")` == `分类`）；`required` 面与类型错误面文案命中 §2.1 两列；全表（含 2604/2605/2883 族）任何称呼 `[A-Za-z]` 计数 0；未登记探针仍回落（`UNKNOWN_FALLBACK=1`）。
- **R2（生产入口）**：23 例全部 `HTTP 400` + `code 40002` + 文案逐字等于 §2.1；`HANDLER_ASCII_LEAK=0`；`HANDLER_ASCII_NEGATIVE=0`（旧 ASCII 形态 `参数不合法：category_id不能为空` 等字面量在响应中**不出现**）。
- **R3（红绿）**：`BASE` 树 `RED_BINDMSG_EXIT≠0` 且 `RED_HANDLER_EXIT≠0`，红树日志出现 `参数不合法：category_id不能为空`（`RED_ASCII_SHOWN=1`，缺陷确实复现）；修后树同一选择器 `exit=0`。
- **R4**：`jq -r .summary.result` = `PASS`、`.summary.fail` = `0`。
- **negative（全局）**：任何产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行 → 判红（行级只跑定向选择器，全量回归由 pre-ready P5 承担）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3028/R1-label-table.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3028/R2-handler-msgs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3028/R3-red-green.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3028/pre-ready-3028.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3028/evidence.json`：`schema_version=1`、`issue=3028`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致，且带 `exit=0`、`pass=true`、`negative_result`。
- 自由产物（非合同产物）：`docs/evidence/3028/plan.md`、`docs/evidence/3028/work-summary.md`、`docs/evidence/3028/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `go test ./bindmsg` 定向选择器；产物为 token 化文本 |
| R2 | integration | 真实 handler + 一次性 PG（`127.0.0.1:15433`），23 例 |
| R3 | red-green | base 树 vs fix 树，同选择器双向断言 |
| R4 | gate | `pre-ready-check.sh` JSON 报告 |

### Workload

- Size: M
- Basis: 4 个实现/测试/脚本文件（1 个表改动 + 2 个新测试 + 1 个证据执行器）、1 个契约面（`bindmsg` 称呼表）、4 条证据行、23 个 handler 用例、无 migration / 无 API 形状变更 / 无外部依赖
- Confidence: high

### 10. Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 11 个称呼定稿为 §2.1 表 | Architect | 已锁定（Rev 2 扩到 11）；Owner 若要改名须在 `/work` 之前提出，`/work` 期间不得自改称呼 |
| D2 | 11 条进**全局表**，不新增端点作用域 | Architect | 已锁定（§0 #3：无同名异义）。若 `/work` 发现同名异义 → `plan_gap` 回 Architect |
| D3 | `rating=0` 仍回「评分不能为空」（`required` 对 int 零值生效），不改为范围文案 | Architect | 已锁定；业务范围文案（1-5）保持既有分支 |
| D4 | 复用 `bind_migration_2881_test.go` 的 fixture helper（`bind2881Fixture`/`bind2881Call`/`bind2881FixtureData`），不复制 DB seed | Architect | 已锁定（单一 owner）。若 helper 在下游被改名 → `plan_gap` 回 Architect，禁止复制一份 |
| D5 | 「仅类型错误面」剩余 **76 条**移交 Follow-up **#3030**（已按 Rev 2 口径更正：剔除 4 个 required 面） | Architect | 已锁定；#3030 正文已更新为 76 条清单 |
| D6 | 不改 `docs/spec/api/api.md`（绑定失败文案是 `<字段称呼>` 占位；`category_id` 示例归 #2882） | Architect | 已锁定（§0 #8） |
| D7 | 盘点纠偏：R5 的 `FALLBACK_UNREGISTERED\|no` 不等于「仅类型错误面」；required 面未登记字段实测 **11**（非 7） | Architect | 已锁定（§0 #5 给出分桶去重根因 + 4 例对照）。后续任何以 R5 行数为唯一依据的扩围提议必须先做本单 §0 #1 的差集 |
| D8 | #2882 的 §5.5.1 示例依赖本单登记的 `category_id`→分类 | Architect + #2882 | 已锁定：#2882 计划已把 #3028 写入依赖，并在其 R2 前置校验 `bindmsg.go` 中该条目存在 |

### 11. Out of Scope

- **76 条「仅类型错误面」未登记字段**（`images`/`level`/`video`/`note`/`category`/`photo` 等，含同名异义需端点作用域）：另立 Follow-up **#3030**（D5），本单不登记、不改作用域表。
- 绑定失败之外的**业务分支文案**（`level_id is required`、`新报价与实际发生费用不能为空`、`评分必须在 1 到 5 之间` 等）：保持既有（S4）。
- `rating` 的 `required` 语义调整（零值视为「未填」而非「越界」）：另议（D3）。
- 前端展示层（PC/H5/weapp 直接展示服务端 `message`）：不改。
- `docs/evidence/2883/*` 历史证据：只读，不重写（其漏判已登记在 §0 #5）。
- 核心文档（`docs/spec/**` 中的 `category_id` 示例归 #2882；`AGENTS.md`、`README.md`）：本单不改（D6）。

### 12. Files（变更文件清单）

- `backend/bindmsg/bindmsg.go`
- `backend/bindmsg/bindmsg_3028_test.go`
- `backend/handlers/bind_labels_3028_test.go`
- `scripts/verify-3028.sh`
- `docs/evidence/3028/R1-label-table.txt`
- `docs/evidence/3028/R2-handler-msgs.txt`
- `docs/evidence/3028/R3-red-green.txt`
- `docs/evidence/3028/evidence.json`
- `docs/evidence/3028/plan.md`
- `docs/evidence/3028/work-summary.md`
- `docs/evidence/3028/changed-files.txt`
- `docs/evidence/3028/pre-ready-3028.json`

*Model: DeepSeek V4.1 Flash 1017*


## Accepted Plan — #3030 bindmsg 类型错误面称呼收口（Rev 1）：72 个字段登记中文称呼

**Tags**: code:go, api-contract
**依赖**: none

> **Architect 裁定摘要（`origin/develop` @ `574cdc641`）**
>
> 1. **缺陷成立**：72 个请求体字段（76 条盘点行，`images`/`level`/`note`/`video` 各覆盖 2 个 handler）未登记中文称呼，
>    客户端发送**错误 JSON 类型**时 `bindmsg.render` 走 `*json.UnmarshalTypeError` 分支，
>    `fieldLabel` 回落 JSON snake 名 → 用户看到 `参数不合法：images类型不正确`。复现：`POST /api/client-error` 送 `{"message":123}`。
> 2. **一次收口，不做「通用兜底」改政策**：#2603 D4 明确规定「未登记字段回落 JSON 名」是**有意的**（新字段至少读作 API 名而非 Go 标识符）；
>    本单不改该政策，只把**已知的 72 个字段**登记进唯一 owner 表（`bindFieldLabels`）→ 已知面 ASCII 归零。
> 3. **不新增端点作用域**：`images`（乐器/申诉）、`level`（乐器/预警）、`video`（乐器/维修）、`note`（邀请/维修）等同名异义字段
>    在**类型错误面**只需中性称呼（图片 / 级别 / 视频 / 备注）即可对两端同时成立 →
>    走全局表，**不改**任何 handler 调用点、**不动** `bindFieldLabelsScoped`（#2883 D6）。
> 4. **不加挂 handler 改动**：所有位点已在 #2881 走 `bindmsg.Message*(err)`；本单只改表 → R2 用真实 handler 覆盖 28 个字段，
>    余下 44 个字段由 R1（public 出口逐字段）+ P6（本单不改 `backend/handlers/**`）共同担保。
> 5. **来源口径**：清单来自 #3028 Rev 2 §0 #9 更正后的 76 条（剔除 4 个已并入 #3028 的 required 面字段；
>    `userId` 经 `camelToSnake` 早已解析为 `user_id`）。
> 6. **不碰核心文档**：`docs/spec/api/api.md` 的绑定失败文案是 `<字段称呼>` 占位（`:1621`、`:4741`、`:4806`），不逐字段 pin → 不需要 `## Core Update`。

### 0. 现状判定（逐条实测，`origin/develop` @ `574cdc641`）

| # | 事实 | 证据（可复现） |
|---|------|----------------|
| 1 | 72 个 JSON 名（76 条盘点行）未登记称呼 | 以 `docs/evidence/2883/label-audit.txt` 的 `FALLBACK_UNREGISTERED\|no` 行为输入，按 `fieldLabel` 真实解析顺序（`field` → `camelToSnake(field)`）剔除已登记项与 #3028 的 4 个 required 面字段：`TYPEONLY_REMAINING=76` 行 / `DISTINCT_NAMES=72`（4 个名字各覆盖 2 个 handler：`images`/`level`/`note`/`video`） |
| 2 | 全部命中点在 #2881 已走 `bindmsg` 出口 | `bash scripts/scan-bind-code.sh --check` → `TOTAL_BIND_SITES=180`、`VIOLATION=0`、`SCAN_EXIT=0`（180 个绑定支全部 `code=40002` + `bindmsg.Message*`） |
| 3 | 类型错误面确实回落 ASCII | 复现：`POST /api/client-error` 送 `{"message":123}` → `40002` + `参数不合法：message类型不正确`（`message` 未登记）；`grep -c '"message":' backend/bindmsg/bindmsg.go` = 0 |
| 4 | 生产路由已注册（§0.1，6 条采样路由） | `bash scripts/api-endpoint-check.sh --check` 对本计划 → `UNKNOWN=0`（S1–S6 全部 `OK`） |
| 5 | `delivery_address` 不存在类型错误面 | `backend/handlers/user_rental.go:409` 声明为 `interface{}`（任何 JSON 值都可解码）→ 仍登记（防未来收紧类型），但 R2 无法覆盖，R1 用合成 `UnmarshalTypeError` 覆盖 |
| 6 | 现有族契约不受影响 | `bind_migration_2881_test.go:204` 的期望由 `FieldLabel` 派生；`bindmsg_2604/2605/2883` 的覆盖测试只断言「已登记项存在」与「探针名 `unknown_field_xyz` 回落」，不 pin 本单 72 名 |
| 7 | 表中不存在的写法差异 | `assessedAt`/`hasDamage` 为 camelCase JSON 名（`assessment.go:98-100`）→ 表内登记 `assessed_at`/`has_damage`，`camelToSnake` 双向解析（R1 双写法断言） |

### 0.1 本单 R2 覆盖的端点（唯一权威 = `backend/main.go` 注册表）

| # | 端点（METHOD + 完整路径） | 注册位置 | 绑定位点 | 覆盖字段数 |
|---|---|---|---|---|
| S1 | `POST /api/client-error` | `backend/main.go:790` | `handlers.ClientError` | 5（message/route/stack/user_agent/version） |
| S2 | `POST /api/orders/:id/assessment` | `backend/main.go:642` | `AssessmentHandler.SubmitAssessment` | 3（hasDamage/signature/assessedAt） |
| S3 | `POST /api/warnings` | `backend/main.go:670` | `handlers.CreateWarning` | 2（category/level） |
| S4 | `POST /api/instruments` | `backend/main.go:452` | `handlers.CreateInstrument` | 8（images/video/poster/pricing/specifications/properties/total_price/level） |
| S5 | `POST /api/user/orders` | `backend/main.go:791` | `UserRentalHandler.CreateOrder` | 6（rent_days/gift_points_used/discount_code/deposit_waived/deposit_credit_path/recommendation_letter） |
| S6 | `POST /api/admin/audit-logs/export` | `backend/main.go:962` | `handlers.ExportAuditLogs` | 4（resource_type/date_from/date_to/keyword） |

> S1–S6 合计 **28 个字段**；余下 44 个字段（`repair_request` / `repair_service` / `instrument_loss` / `order` / `quote` / `forwarding_session` / `transit_*` / `wechat_bind` 等）由 R1 逐字段覆盖，并由 P6 保证本单未改任何 handler（绑定出口不变）。

### 1. Input Truth & Tool Preflight

- **Source of truth**：
  1. **称呼表唯一 owner** = `backend/bindmsg/bindmsg.go`（`bindFieldLabels`）；
  2. **字段清单** = `docs/evidence/2883/label-audit.txt`（快照 `commit=2f0aa72f8024a873bc3f795ed48df973835547aa`）的 `TYPEONLY` 行，经 `fieldLabel` 真实解析顺序复算（§0 #1）——**只读**，不重写 #2883 证据；
  3. **排除集** = #3028 Rev 2 登记的 4 个 required 面字段（`category_id`/`technician_id`/`encrypted_data`/`iv`）；
  4. **基线** = `origin/develop` @ `574cdc641`。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL` 回 Architect）：
  1. 72 名在 `bindmsg.go` 命中数仍为 **0**；
  2. `bash scripts/scan-bind-code.sh --check` 仍 `SCAN_EXIT=0`（绑定出口未被改回手写）；
  3. `grep -c 'AUDIT_FALLBACK_TYPEONLY=81' docs/evidence/2883/R5-build-audit.txt` = 1（对照快照可读）。
- **损坏输入拒绝规则**：
  1. 若发现**第 73 个**未登记的类型面字段 → `root_cause: plan_gap` 回 Architect（禁止静默扩表）；
  2. 若某名字需要**端点作用域**（中性称呼对某端明显错误）→ 同样 `plan_gap`（作用域决策属 Architect）；
  3. 红绿实证 base 树若不红 → `fixture_mismatch`；环境（PG/Go）缺失 → `tool_gap`，不得记成 `RED_*=1`。
- **工具盲区**：
  1. 清单只覆盖「`ShouldBindJSON` 可达的 handler 请求体」（`backend/handlers/*.go`，排除 `_test.go`）；`models/**`、`services/**` 的内部 DTO 不在面内；
  2. 类型错误面依赖客户端「发错类型」才可见（正常客户端不会触发）；本单的价值是**不泄露内部字段名**，不是新增校验；
  3. 盘点脚本 `scripts/verify-2883.sh` 的分桶去重缺陷（#3028 Rev 2 §0 #5）已登记，本单不修该脚本（S1 owner）；
  4. `interface{}` 字段（`delivery_address`）不存在类型错误面，R1 用合成错误覆盖、R2 跳过（§0 #5）。

### 2. 变更点（逐文件）

| # | 文件 | 变更 |
|---|------|------|
| C1 | `backend/bindmsg/bindmsg.go` | `bindFieldLabels` 追加 72 条（§2.1 定稿表），注释分组说明来源（评估/审计/客户端上报/物流/乐器/维修/结算等）；**不动** `bindFieldLabelsScoped`、**不改** fallback 政策 |
| C2 | `backend/bindmsg/bindmsg_3030_test.go`（新增） | 表驱动单测：72 行双写法等值 + 全表无 ASCII + 每字段合成 `*json.UnmarshalTypeError`（`json.Unmarshal` 到 `map[string]int` 产生真实错误）断言 `参数不合法：<称呼>类型不正确` |
| C3 | `backend/handlers/bind_labels_3030_test.go`（新增） | 生产入口采样：§0.1 的 S1–S6 × 28 个字段（每字段一个错类型 body），断言 400 + 40002 + 精确中文 + 无 ASCII + ASCII 旧形态不出现；复用 #2881 fixture helper |
| C4 | `scripts/verify-3030.sh`（新增，可执行） | 证据执行器 `r1`/`r2`/`r3`（红绿），stdout 即产物（首行 provenance），重命令经 `heavy-run.sh` 取锁，一次性 PG `127.0.0.1:15433` |
| C5 | `docs/evidence/3030/*` | `R1-label-table.txt`、`R2-handler-sample.txt`、`R3-red-green.txt`、`evidence.json`、`plan.md`、`work-summary.md`、`changed-files.txt`、`pre-ready-3030.json` |

#### 2.1 称呼定稿表（72 行，R1 断言词表）

| JSON 名 | 称呼 | 出现文件 |
|---|---|---|
| `alias` | 别名 | label.go |
| `assessed_at` | 评估时间 | assessment.go |
| `batch_id` | 批次 | instrument_media.go |
| `category` | 类别 | repair_admin.go |
| `client_type` | 客户端类型 | auth.go |
| `compensation_cents` | 赔偿金额 | instrument_loss.go |
| `confirmed` | 确认状态 | outbound.go |
| `contact_name` | 联系人 | transit_site_admin.go |
| `context` | 上下文 | auth.go |
| `courier_company` | 快递公司 | order.go |
| `damaged` | 是否损坏 | instrument_loss.go |
| `date_from` | 起始时间 | audit_log.go |
| `date_to` | 结束时间 | audit_log.go |
| `delivery_address` | 收货地址 | order.go |
| `deposit_credit_path` | 押金抵扣方式 | user_rental.go |
| `deposit_waived` | 免押金标记 | user_rental.go |
| `discount_code` | 优惠码 | user_rental.go |
| `duration` | 工期 | quote.go |
| `gift_points_used` | 乐币抵扣数量 | user_rental.go |
| `has_damage` | 是否损坏 | assessment.go |
| `images` | 图片 | instrument.go, repair_admin.go |
| `invoice_file` | 发票文件 | merchant_invoice.go |
| `keyword` | 关键词 | audit_log.go |
| `kind` | 类型 | member_invite_2114.go |
| `level` | 级别 | instrument.go, warning.go |
| `logistics_fee` | 物流费 | forwarding_session.go |
| `logistics_fee_cents` | 物流费 | repair_service.go |
| `material_fee` | 材料费 | quote.go |
| `message` | 错误信息 | client_error.go |
| `note` | 备注 | member_invite_2114.go, repair_request.go |
| `number` | 单号 | transit_order.go |
| `payload` | 订单内容 | pending_order.go |
| `payment_method` | 支付方式 | order.go |
| `photo` | 照片 | technician_profile.go |
| `photo_keys` | 照片列表 | forwarding_session.go |
| `poster` | 海报 | instrument.go |
| `pricing` | 价格配置 | instrument.go |
| `priority` | 优先级 | transit_route.go |
| `properties` | 属性列表 | instrument.go |
| `quote_logistics_cents` | 报价物流费 | repair_service.go |
| `quote_material_cents` | 报价材料费 | repair_service.go |
| `quote_repair_cents` | 报价维修费 | repair_service.go |
| `recommendation_letter` | 推荐信 | user_rental.go |
| `redirect_url` | 跳转地址 | user_staff.go |
| `refund_method` | 退款方式 | user_settlement.go |
| `rent_days` | 租赁天数 | user_rental.go |
| `repack_company` | 重新包装物流公司 | repair_request.go |
| `repack_tracking_number` | 重新包装物流单号 | repair_request.go |
| `reply` | 回复内容 | merchant_invoice.go |
| `resource_type` | 资源类型 | audit_log.go |
| `return_company` | 发回物流公司 | repair_request.go |
| `return_tracking_number` | 发回物流单号 | repair_request.go |
| `returned_at` | 归还时间 | order.go |
| `route` | 页面路径 | client_error.go |
| `second_doc_type` | 第二证件类型 | face_review.go |
| `service_fee` | 服务费 | quote.go |
| `signature` | 签名 | assessment.go |
| `specifications` | 规格 | instrument.go |
| `stack` | 错误堆栈 | client_error.go |
| `state` | 状态参数 | auth.go |
| `total_price` | 总价 | instrument.go |
| `transit_logistics_fee` | 中转物流费 | repair_request.go |
| `transit_order_number` | 中转单号 | repair_request.go |
| `transit_service_fee` | 中转服务费 | repair_request.go |
| `unpack_photos` | 拆包照片 | repair_request.go |
| `user_agent` | 客户端标识 | client_error.go |
| `user_burden_cents` | 用户承担金额 | instrument_loss.go |
| `user_instrument_id` | 用户乐器 | repair_service.go |
| `user_ratio` | 用户承担比例 | instrument_loss.go |
| `version` | 版本号 | client_error.go |
| `video` | 视频 | instrument.go, repair_service.go |
| `wx_openid` | 微信身份标识 | wechat_bind.go |

### 3. 语义变更：保持 / 翻转

| # | 既有断言 / 行为 | 结论 | 依据 |
|---|---|---|---|
| S1 | 「未登记字段回落 JSON snake 名」（`bindmsg_test.go:230` 的 `unknown_field_xyz` 负例） | **保持**（政策不变；本单只登记已知 72 名，探针名仍回落） | #2603 D4 |
| S2 | `bindmsg_2604/2605` 的覆盖计数（`LABEL_COVERAGE_TOTAL=71` / 2605 族计数） | **保持**（只加条目，不减；覆盖测试按集合断言存在性） | 现有测试 |
| S3 | `bindmsg_2883` 的 28 行 R1 计数与 5 条作用域 | **保持** | #2883 |
| S4 | `bind_migration_2878/2879/2880/2881` 由 `FieldLabel` 派生的期望 | **保持**（其中 `field: "StartDate"` 等已登记字段不属本单清单；本单 72 名均未出现在这些用例的字段列） | `grep 'field: "' handlers/bind_migration_*.go` 实测 |
| S5 | `docs/evidence/2883/*` 历史证据 | **保持**（只读） | §1 |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 72 行称呼表 + 类型错误面渲染（单测） | `backend/bindmsg/bindmsg.go`、`backend/bindmsg/bindmsg_3030_test.go` | `bash scripts/verify-3030.sh r1`（内部 `go test ./bindmsg -run '^TestFieldLabel3030$'`） | 修后 HEAD | Linux + Go（heavy 节点） | `LABELS_3030=72`、`LABEL_ASCII_LEAK=0`、`TYPE_MSGS=72`、`DUAL_SPELLING_OK=72`、`UNKNOWN_FALLBACK=1`、`RESULT: PASS` | R1 |
| R2 生产入口采样 28 例（S1–S6） | `backend/bindmsg/bindmsg.go`、`backend/handlers/bind_labels_3030_test.go` | `bash scripts/verify-3030.sh r2`（内部 `go test ./handlers -run '^TestBindLabels3030$'`） | 修后 HEAD + 一次性 PG 15433 | Linux + Go + PostgreSQL（heavy 节点） | `HANDLER_CASES=28`、`SITES_COVERED=6`、`HANDLER_400=28`、`HANDLER_40002=28`、`HANDLER_EXACT=28`、`HANDLER_ASCII_LEAK=0`、`RESULT: PASS` | R2 |
| R3 红绿实证（base 必红 / 修后必绿） | `scripts/verify-3030.sh`、两个新测试文件 | `bash scripts/verify-3030.sh r3`（内部同一组 `-run` 选择器） | `BASE_REF` worktree + 修后 HEAD | Linux + Go + PostgreSQL（heavy 节点） | `RED_BINDMSG_FAIL=1`、`RED_HANDLER_FAIL=1`、`RED_ASCII_SHOWN=1`、`GREEN_BINDMSG_EXIT=0`、`GREEN_HANDLER_EXIT=0`、`RESULT: PASS` | R3 |
| R4 pre-ready 门禁 | `docs/evidence/3030/pre-ready-3030.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3030 --summary-file docs/evidence/3030/work-summary.md --changed-files docs/evidence/3030/changed-files.txt --evidence-file docs/evidence/3030/evidence.json --report docs/evidence/3030/pre-ready-3030.json --affected-cmd "bash scripts/verify-3030.sh r1"` | 修后 HEAD 干净树 + 已 push `origin/issue-3030` | 仓库 + 门禁 | `.summary.result="PASS"`、`.summary.fail=0`、P4/P6/P12/P13/P14/P17 非 FAIL、P6 证明未改 `backend/handlers/**` 实现文件 | R4 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3030.sh r1 > docs/evidence/3030/R1-label-table.txt` | `docs/evidence/3030/R1-label-table.txt` | exit 0；首行 provenance；含 `LABELS_3030=72`、`LABEL_ASCII_LEAK=0`、`TYPE_MSGS=72`、`DUAL_SPELLING_OK=72`、`UNKNOWN_FALLBACK=1`、`TEST_EXIT=0`；逐字段 `ROW_3030 <name>=<称呼>` 72 行；末行 `RESULT: PASS` | 6 汇总 token + 72 行 | 删掉任一表条目 → 该 `ROW_3030` 变回落 JSON 名且 `LABEL_ASCII_LEAK>0` → 行红；称呼含 ASCII（如 `照片photo`）→ `LABEL_ASCII_LEAK>0` → 行红；`FieldLabel` 只解析 snake 不解析 camel → `DUAL_SPELLING_OK<72` → 行红 | dev |
| R2 | `bash scripts/verify-3030.sh r2 > docs/evidence/3030/R2-handler-sample.txt` | `docs/evidence/3030/R2-handler-sample.txt` | exit 0；首行 provenance；含 `HANDLER_CASES=28`、`SITES_COVERED=6`、`HANDLER_400=28`、`HANDLER_40002=28`、`HANDLER_EXACT=28`、`HANDLER_ASCII_LEAK=0`、`TEST_EXIT=0`；末行 `RESULT: PASS` | 7 token 全为期望值 | 某字段称呼改回 ASCII → `HANDLER_EXACT<28` 且 `HANDLER_ASCII_LEAK>0` → 行红；某站点未走 bindmsg（改回 `err.Error()`）→ 出现 `json:` 字样且 `HANDLER_EXACT` 下降 → 行红 | dev |
| R3 | `bash scripts/verify-3030.sh r3 > docs/evidence/3030/R3-red-green.txt` | `docs/evidence/3030/R3-red-green.txt` | exit 0；首行 provenance；含 `RED_TREE_HEAD=`、`RED_BINDMSG_FAIL=1`、`RED_HANDLER_FAIL=1`、`RED_ASCII_SHOWN=1`、`GREEN_BINDMSG_EXIT=0`、`GREEN_HANDLER_EXIT=0`、`R3_OK=1`；末行 `RESULT: PASS` | 7 token 全为期望值 | base 树不红（上游已修）→ `RED_*_FAIL=0` → 行红（按 §1 走 `escalation_router.sh`）；修后树仍红 → `GREEN_*_EXIT≠0` → 行红 | dev |
| R4 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3030 --summary-file docs/evidence/3030/work-summary.md --changed-files docs/evidence/3030/changed-files.txt --evidence-file docs/evidence/3030/evidence.json --report docs/evidence/3030/pre-ready-3030.json --affected-cmd "bash scripts/verify-3030.sh r1"` | `docs/evidence/3030/pre-ready-3030.json` | `jq -r .summary.result` = `PASS` 且 `jq -r .summary.fail` = `0`；P4/P6/P12/P13/P14/P17 为 PASS | gate 0 FAIL | P12 缺合同行 / P13 未 push `origin/issue-3030` / P14 provenance 失配 / P6 改动超出 `### Files` → 行红 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | 72 行称呼 fixture（§2.1；双写法 + 每字段一条合成的 `*json.UnmarshalTypeError`：`json.Unmarshal` 到 `map[string]int` 产生真实错误） | `go test ./bindmsg -run '^TestFieldLabel3030$'`（经 `scripts/verify-3030.sh r1`） | `docs/evidence/3030/R1-label-table.txt` |
| R2 | #2881 一次性 DB fixture（tenant/org/site/customer/instrument/order）+ 28 个错类型 body（§0.1 S1–S6） | 真实 gin handler（`ClientError`/`SubmitAssessment`/`CreateWarning`/`CreateInstrument`/`CreateOrder`/`ExportAuditLogs`） | `docs/evidence/3030/R2-handler-sample.txt` |
| R3 | base 树 = `git merge-base origin/develop HEAD` worktree（拷入两个新测试文件）+ 修后 HEAD | 同一组 `-run` 选择器各一次 | `docs/evidence/3030/R3-red-green.txt` |
| R4 | 修后 HEAD 干净树 + `origin/issue-3030` 已 push + `evidence.json` | `pre-ready-check.sh 3030` | `docs/evidence/3030/pre-ready-3030.json` |

### Assertions

- **provenance**：三份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，与 `evidence.json` 逐字一致（P14）；产物在 fix commit 之后生成。
- **R1**：72 行 `ROW_3030 <json 名>=<称呼>` 与 §2.1 逐字一致；`FieldLabel(snake) == FieldLabel(camel)` == 称呼（`DUAL_SPELLING_OK=72`）；`Message(<合成 typeErr>)` == `参数不合法：<称呼>类型不正确`（`TYPE_MSGS=72`）；全表 `[A-Za-z]` = 0；`FieldLabel("unknown_field_xyz")` 仍回落（`UNKNOWN_FALLBACK=1`）。
- **R2**：28 例 `HTTP 400` + `code 40002` + 文案逐字等于 §2.1 派生句；`HANDLER_ASCII_LEAK=0`（响应内 `[A-Za-z]` = 0）。
- **R3**：base 树两个选择器均非 0，红树日志出现 `参数不合法：message类型不正确`（`RED_ASCII_SHOWN=1`）；修后树均 0。
- **R4**：`.summary.result=PASS`、`.summary.fail=0`。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或无 `-run` 的 `go test` 行 → 判红（行级只跑定向选择器；全量回归由 pre-ready P5 承担）。

### 7. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3030/R1-label-table.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3030/R2-handler-sample.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3030/R3-red-green.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3030/pre-ready-3030.json` | gate JSON（`provenance.build/commit/dirty` 字段） |

- `docs/evidence/3030/evidence.json`：`schema_version=1`、`issue=3030`、`build=1.0.<fix 短码>`、`commit=<fix 40 位 sha>`、`dirty=false`、`plan_sha256=<plan.md sha256>`；每行 `command`/`assert`/`expected`/`negative` 与本合同逐字一致。
- 自由产物：`docs/evidence/3030/plan.md`、`docs/evidence/3030/work-summary.md`、`docs/evidence/3030/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | unit | `go test ./bindmsg` 定向选择器，72 行逐字段 |
| R2 | integration | 真实 handler + 一次性 PG，28 例 / 6 站点 |
| R3 | red-green | base 树 vs fix 树 |
| R4 | gate | `pre-ready-check.sh` JSON |

### Workload

- Size: M
- Basis: 4 个实现/测试/脚本文件（1 个表改动 + 2 个新测试 + 1 个证据执行器）、1 个契约面（`bindmsg` 称呼表）、4 条证据行、72 条称呼 + 28 个 handler 用例；无 migration、无 API 形状变更、无外部依赖
- Confidence: medium（72 条称呼为 Architect 定稿，语义中性但条目多；清单可达性由静态差集 + 红绿双重把关）

### Decision Lock

| # | 决策 | 责任人 | 锁定条件 / 未锁定处理 |
|---|------|--------|------------------------|
| D1 | 72 个称呼按 §2.1 定稿（中性词：图片/级别/视频/备注/照片/类别…） | Architect | 已锁定；Owner 要改名须在 `/work` 前提出，`/work` 期间不得自改 |
| D2 | 全部进**全局表**，不新增端点作用域，不改任何 handler 调用点 | Architect | 已锁定（中性称呼对同名异义两端都成立）；若 `/work` 发现某端明显歧义 → `plan_gap` |
| D3 | 保持 #2603 D4 的 fallback 政策（未登记字段仍回落 JSON 名） | Architect | 已锁定：本单是「补齐已知面」，不是「改兜底策略」；改政策需另立 Issue |
| D4 | R2 采样 6 站点 / 28 字段，余 44 字段由 R1 + P6（未改 handler）担保 | Architect | 已锁定；若 P6 显示 handler 被改 → 审计 REJECT |
| D5 | 复用 #2881 fixture helper（`bind2881Fixture`/`bind2881Call`） | Architect | 已锁定（单一 owner）；helper 改名 → `plan_gap` |
| D6 | 清单以 #3028 Rev 2 更正后的 76 条为源（剔除 4 个 required 面字段）；不重跑 `verify-2883.sh` | Architect | 已锁定（§1 Source of truth）；`verify-2883.sh` 的分桶缺陷属 S1 owner，另议 |

### Out of Scope

- **不为未登记的新字段改 fallback 政策**（#2603 D4，D3）。
- **不改 `scripts/verify-2883.sh`** 的分桶去重缺陷（S1 owner；已在 #3028 Rev 2 §0 #5 登记）。
- **不改任何 `backend/handlers/*.go` 实现**（本单只加表；R2 测试文件除外）。
- **不做「类型错误面的通用中文兜底」**（会牺牲「哪个字段」信息，需另立设计 Issue）。
- **不改前端**展示层与错误码映射。
- **不重写 `docs/evidence/2883/**`** 历史证据。
- **不改核心文档**（`docs/spec/**` 用 `<字段称呼>` 占位，不逐字段 pin）。

### Files（变更文件清单）

- `backend/bindmsg/bindmsg.go`
- `backend/bindmsg/bindmsg_3030_test.go`
- `backend/handlers/bind_labels_3030_test.go`
- `scripts/verify-3030.sh`
- `docs/evidence/3030/R1-label-table.txt`
- `docs/evidence/3030/R2-handler-sample.txt`
- `docs/evidence/3030/R3-red-green.txt`
- `docs/evidence/3030/evidence.json`
- `docs/evidence/3030/plan.md`
- `docs/evidence/3030/work-summary.md`
- `docs/evidence/3030/changed-files.txt`
- `docs/evidence/3030/pre-ready-3030.json`

*Model: DeepSeek V4.1 Flash 1017*


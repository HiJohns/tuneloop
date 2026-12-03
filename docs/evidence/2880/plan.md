## Accepted Plan — #2880 S4 订单/在途/资产杂项族迁移：15 文件 21 处手写绑定分支 → `bindmsg` + `40002`（rev 3）

Tags: code:go, code:test

> **Architect 裁定摘要**
>
> 1. 本单是 #2863 的 **S4**，覆盖 15 个文件 21 处站点：**17 纯绑定 + 2 混合 + 2「`_ =` 可选 body」**。判定口径沿用父单：绑定失败 → `400`+`40002`+`bindmsg`；纯业务 → 保持修前码 + 中文；混合 → 拆两支。
> 2. **正文与代码的两处偏差已核实**：① `audit_log.go:148` 现文案是 `invalid request body`（**没有** `err.Error()` 拼接），仍按「绑定失败 → `bindmsg`」处理，码 `40001→40002`；② `forwarding_session.go:166/207` 的 `40400`（会话不存在）是**绑定之后的业务分支**，与 `err` 不在同一 `if` 内，只需处理 `_ =` 吞错本身，`40400` 原样保留。
> 3. `forwarding_session.go:166/207` 是 `_ = c.ShouldBindJSON(&req)`（可选 body：在途发货/收货可只带部分字段）。统一改为显式分支：`io.EOF`（未传）保持默认语义，其它错误 `40002`+`bindmsg`。这两处改造前闸门会判 `UNRESOLVED`，必须先改后判。
> 4. `face_review.go:267` 的 `action must be approve or reject` 属**绑定失败**（`Action` 带 `binding:"required,oneof=approve reject"`），目标 `40002`+`bindmsg`；其后的「reject 必须带 reason」是业务分支，保持 `40002` + 中文。
> 5. `transit_site_admin.go:80/211/494`、`transit_route.go:29`、`outbound.go:74`、`quote.go:32`、`label.go:66/147`、`audit_log.go:148`、`confirmation_session.go:274` 共 10 处由 `40001` 翻转为 `40002`；`pending_order.go:46`、`warning.go:69` 是混合分支，业务侧保持修前码；`instrument_loss.go:160` 经 rev 2 复核改判为**纯绑定**（`ResponsibleParty` 带 `binding:"required"`，业务子句恒假，见 §0 #14 / F4 / D7）。
> 6. **rev 2 补充（needMore / `root_cause: fixture_mismatch`）**：`instrument_loss.go:160` 的 `|| body.ResponsibleParty == ""` 是**死子句**——该字段 `binding:"required"`，空值必先被 validator 判绑定失败，业务支永不可达，原计划的「业务支 `40002` + `请填写说明与责任方`」无法产出。改判后实现侧**必须删除该死子句**（条件收敛为 `err != nil`）：闸门 `classify_pure` 对「`err != nil` + 业务字段引用」的条件**一律判 `VIOLATION_MIXED`**（即使分支已用 `bindmsg` + `40002`），保留死子句会让 R4 的 `SCOPE_VIOLATION=0`/`SCOPE_OK>=21` 无法达成。R2 由 6 例调整为 5 例（2 混合业务侧 + 3 纯业务分支）；R1 仍 19 例（16 纯绑定 + 3 混合的绑定支）。
> 7. **rev 3 补充（needMore / `root_cause: plan_gap`，见 §2 F7）**：§0 #1（`CreateAdminTransitSite`）按 F1 翻转后文案由 `name/address/phone 为必填` 变为 `参数不合法：地址不能为空`，**既有用例 `backend/handlers/transit_site_admin_test.go:209` 的 `assert.Contains(resp["message"], "必填")` 必须随之翻转**（原文已进 `### Files` 与 R6 回归集合）。rev 2 的「本单无需翻转既有断言」结论**作废**——那句 grep 用的是完整旧文案 `name/address/phone 为必填`，漏掉了只断言子串 `必填` 的用例，属工具盲区而非代码无冲突。
> 8. **rev 3 追加锁定（F3，防二次返工）**：`warning.go:69` 业务支文案**逐字保持**修前 `请求参数有误，请填写预警原因`（不得删掉 `请求参数有误，` 前缀）。`backend/handlers/error_message_2639_test.go:211`（`TestErrorMessages2639` 的 `WARNING_REASON` 行）以 `message != wantMsg` **精确相等**断言该串，删前缀即红；该文件是 #2639 的验收面，本单不改它（跨单验收规则不得同单改写）。R2 为此新增 `BIZ_EXACT_MSG=5`（每子例断言逐字文案）。

### 0. 站点判定表（21 处 / 15 文件，`develop` @ `1163deae9` 代码为据）

| # | 站点 | 函数 | 现状分支形态 | 现状码 / message | 判定 | 目标形态 |
|---|---|---|---|---|---|---|
| 1 | `transit_site_admin.go:80` | `CreateAdminTransitSite` | 纯 `err != nil` | `40001` / `name/address/phone 为必填` | 纯绑定 | `40002` + `bindmsg`（**码翻转**）；文案变 `参数不合法：地址不能为空`（缺 `address` 时）→ **既有用例 `transit_site_admin_test.go:209` 需翻转（F7）** |
| 2 | `transit_site_admin.go:211` | `UpdateAdminTransitSite` | 纯 `err != nil` | `40001` / `invalid request` | 纯绑定 | `40002` + `bindmsg`（**码翻转**）；其后 `address/phone 不可为空` 业务支保持 `40001` + 中文 |
| 3 | `transit_site_admin.go:494` | `UpdateTransitSiteMemberRole` | 纯 `err != nil` | `40001` / `role 为必填（site_admin\|site_member）` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 4 | `transit_route.go:29` | `CreateTransitRoute` | 纯 `err != nil` | `40001` / `invalid request` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 5 | `outbound.go:74` | `ConfirmOutbound` | 纯 `err != nil` | `40001` / `无效的请求数据` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 6 | `pending_order.go:46` | `CreatePendingOrder` | 混合（`\|\| len(Payload)==0`） | `40002` / `缺少 payload` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请提供待处理订单数据` |
| 7 | `forwarding_session.go:166` | `ShipForwardingSession` | `_ = ShouldBindJSON`（吞错） | —（可选 body） | 可选 body | `err != nil && !errors.Is(err, io.EOF)` → `40002`+`bindmsg`；EOF 保持默认；其后的 `40400` 业务支不变 |
| 8 | `forwarding_session.go:207` | `ReceiveForwardingSession` | `_ = ShouldBindJSON`（吞错） | —（可选 body） | 可选 body | 同 #7；`40400` 业务支不变 |
| 9 | `forwarding_session.go:270` | `LastMileForwardingSession` | 纯 `err != nil` | `40002` / `missing tracking_company, tracking_number or logistics_fee` | 纯绑定 | `40002` + `bindmsg`；其后 `logistics_fee 为必填` 业务支保持 `40002` + `请填写物流费（0 表示免运费）` |
| 10 | `invoice.go:201` | `Submit` | 纯 `err != nil`（已有 `log.Printf`） | `40002` / `请求参数有误，请检查后重试` | 纯绑定 | `40002` + `bindmsg`；保留日志 |
| 11 | `merchant_invoice.go:117` | `Reply` | 纯 `err != nil`（已有 `log.Printf`） | `40002` / `请求参数有误，请检查后重试` | 纯绑定 | `40002` + `bindmsg`；保留日志 |
| 12 | `quote.go:32` | `SubmitQuote` | 纯 `err != nil` | `40001` / `invalid request` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 13 | `warning.go:69` | `CreateWarning` | 混合（`\|\| Reason==""`） | `40001` / `请求参数有误，请填写预警原因` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 **保持 `40001`** + `请填写预警原因` |
| 14 | `instrument_loss.go:160` | `Register` | 混合（`\|\| ResponsibleParty==""`，业务子句恒假） | `40002` / `description and responsible_party are required` | **纯绑定（rev 2 改判）** | `40002` + `bindmsg`；**删除死子句**，条件收敛为 `err != nil`（无业务侧断言） |
| 15 | `instrument_loss.go:355` | `Restore` | 纯 `err != nil` | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg` |
| 16 | `instrument_media.go:291` | `SetMediaDisplay` | 纯 `err != nil` | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg`；其后 `batch_id` 缺失业务支保持 `40003` + 中文 |
| 17 | `label.go:66` | `CreateLabel` | 纯 `err != nil` | `40001` / `Invalid request data` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 18 | `label.go:147` | `MergeLabels` | 纯 `err != nil` | `40001` / `Invalid request data` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 19 | `audit_log.go:148` | `ExportAuditLogs` | 纯 `err != nil` | `40001` / `invalid request body` | 纯绑定 | `40002` + `bindmsg`（**码翻转**；正文所述 `err.Error()` 已不存在） |
| 20 | `confirmation_session.go:274` | `Reject` | 纯 `err != nil` | `40001` / `token is required` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 21 | `face_review.go:267` | `Review` | 纯 `err != nil` | `40002` / `action must be approve or reject` | 纯绑定 | `40002` + `bindmsg`（`oneof`）；其后「reject 必须带 reason」业务支保持 `40002` + 中文 |

合计：**纯绑定 17**（#1–#5、#9–#12、#14–#21）+ **混合 2**（#6、#13）+ **可选 body 2**（#7、#8）= **21**，与父单范围一致（rev 2 把 #14 由「混合」改判为「纯绑定」，总数不变）。

### 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers` 真实代码 + `docs/spec/api/api.md` §1.3/§14.4 + 父单判定表。21 处由 `grep -n ShouldBind` 实测，函数名由 `func` 边界推导。
- **开工基线复核**：`bash scripts/scan-bind-code.sh --report` 必须含 `HANDWRITTEN_*`（S1 产物）；本单 15 文件的站点计数与 §0 不一致 → 逐条登记并以实测为准。
- **损坏输入拒绝**：`--report` 缺指标、`UNRESOLVED>0`（说明可选 body 未改造干净）→ `PRECONDITION_FAIL` 非 0 + FAIL。
- **工具盲区**：① 闸门按 `if err != nil` 块判定，`_ =` 形态（#7/#8）改造前判 `UNRESOLVED`；② `face_review.go:267` 的 `oneof` 校验靠 `bindmsg` 映射为「取值不在允许范围内」，闸门只验码；③ 字段称呼缺口（见 Out of Scope → #2883；`responsible_party` 等 S4 未登记字段已并入 #2883 追补）；④ `classify_pure` 对「`err != nil` + 业务字段引用」的条件**一律判 `VIOLATION_MIXED`**——死子句也必须删除（rev 2，见 #14）。
- **禁止**：正则批量替换（2 混合 + 2 可选 body 手写）；新增 allowlist；改动非站点业务分支。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 站点 / 入口 | 旧 | 新 | 依据 |
|---|---|---|---|---|
| F1 | #1、#2、#3、#4、#5、#12、#17、#18、#19、#20（10 处）绑定失败 | `400` + `40001` | `400` + `40002` + `bindmsg` | §1.3 无例外 |
| F2 | #6 业务侧（`payload` 为空） | `40002` / `缺少 payload` | `40002` + `请提供待处理订单数据` | 业务支保码改文案 |
| F3 | #13 业务侧（`reason` 为空） | `40001` / `请求参数有误，请填写预警原因` | **码与文案都保持**（`40001` + `请求参数有误，请填写预警原因`，逐字不变） | 业务支保基线；`TestErrorMessages2639` 精确断言该串（rev 3，D9） |
| F4 | #14 业务侧（`responsible_party` 为空） | —（**不可达**：`binding:"required"` 先判绑定失败） | **撤销**：本单不断言该分支；空值走绑定失败 `40002` + `bindmsg`，实现删除死子句 | rev 2（D7） |
| F5 | #7、#8 坏 JSON | 静默当未传 | `400` + `40002` + `bindmsg`（`io.EOF` 仍当未传） | 红线：禁止静默吞错 |
| F6 | #2 业务侧（`address/phone` 置空）、#16 业务侧（`batch_id` 缺失）、#9 业务侧（`logistics_fee` 缺失）、#21 业务侧（reject 无 reason） | `40001` / `40003` / `40002` + 修前文案 | **码与文案都保持修前逐字文本**（`address/phone 不可为空`、`batch_id is required`、`reason is required for reject`；`logistics_fee` 业务支同理） | 父单判定表 + Out of Scope「不改非站点业务分支文案/码」（rev 3 明确：**不再要求这些分支中文化**，避免与 Out of Scope 冲突） |
| F7 | #1 绑定失败的**既有用例**：`backend/handlers/transit_site_admin_test.go:209`（`TestCreateAdminTransitSiteValidation`，输入缺 `address`） | `400` + `40001` + `assert.Contains(resp["message"], "必填")` | `400` + `40002` + `参数不合法：地址不能为空`；断言改为 `assert.Contains(resp["message"], "地址不能为空")` **且** 断言 `code==40002`（不再匹配 `必填`） | F1 的直接后果；rev 3 补登（`plan_gap`） |

**既有断言核对（rev 3 实测，修正 rev 2 的漏判）**：

- 本单 15 个 handler 的既有用例（15 族 `*_test.go`）+ 所有其它引用这 21 个端点的用例（`face_second_doc_1924`、`instrument_export_scope_2578`、`member_role_change_pending_2815`、`repair_owner_1880`、`repair_request_auth_1881`、`self_query_tenant_scope_2621`、`transit_rename_endpoint_missing_2720`、`user_management_idcard`、`error_message_2639` 等）逐一核对，**捕获两处**必须处理的既有断言：
  - **F7** `transit_site_admin_test.go:209` `assert.Contains(..., "必填")` → 必须翻转（缺 `address` 时新文案为 `参数不合法：地址不能为空`）。
  - **F3 约束** `error_message_2639_test.go:211` `wantMsg: "请求参数有误，请填写预警原因"`（`message != wantMsg` 精确比较）→ **不翻转该文件**，改为把 `warning` 业务支文案锁成逐字不变（D9）。
- **rev 2 的漏判根因**：核对用的是完整旧文案（`name/address/phone 为必填`）做 `grep`，而用例只断言子串 `必填`；**旧断言核对必须按「断言表达式」而非「旧文案整串」检索**（`grep -rn 'resp\["message"\]' backend/handlers/*_test.go` 后再看边界）。
- `label`/`audit_log`/`quote`/`instrument_loss`/`pending_order` 族既有用例只断言 HTTP 状态或成功路径；`bind_error_2604/2605` 的站点集合不含本单 21 处；`transit_site_admin_test.go:257`（`site_admin`）命中的是 `AddTransitSiteMember`（`transit_site_admin.go:429`，**不在本单**）。
- 因此本轮共有 **1 处翻转（F7）+ 1 处锁定（F3）**，其余 F1–F6 由新增用例钉住。

### 3. 变更点（逐文件，含验证方式）

**B1 `transit_site_admin.go`（3 处）**：补 `bindmsg` 导入；#1/#2/#3 改 `40002` + `bindmsg.Message(err)`；#2 的 `address/phone 不可为空` 业务支**码与文案逐字保持**（`40001`）。验证：R1 + R2。

**B2 `transit_route.go`（1 处）**：#4 改 `40002` + `bindmsg`。验证：R1。

**B3 `outbound.go`（1 处）**：#5 改 `40002` + `bindmsg`。验证：R1。

**B4 `pending_order.go`（1 处）**：#6 拆两支（业务支 `请提供待处理订单数据`）。验证：R1 + R2。

**B5 `forwarding_session.go`（3 处）**：补 `errors`/`io`/`bindmsg`；#7/#8 改显式 `err != nil && !errors.Is(err, io.EOF)` 分支（`40400` 业务支原样保留）；#9 改 `bindmsg`（`logistics_fee` 业务支文案中文化）。验证：R1 + R3。

**B6 `invoice.go` / `merchant_invoice.go`（2 处）**：#10/#11 改 `bindmsg`（保留 `log.Printf` 诊断）。验证：R1。

**B7 `quote.go`（1 处）**：#12 改 `40002` + `bindmsg`。验证：R1。

**B8 `warning.go`（1 处）**：#13 拆两支（业务支码与文案**逐字保持** `40001` + `请求参数有误，请填写预警原因`；不得删前缀，见 D9）。验证：R1 + R2。

**B9 `instrument_loss.go`（2 处）**：#14 **删除死子句** `|| body.ResponsibleParty == ""`，条件收敛为 `err != nil` 并改 `40002` + `bindmsg`（保留死子句会被闸门判 `VIOLATION_MIXED`）；#15 改 `bindmsg`。验证：R1 + R4。

**B10 `instrument_media.go`（1 处）**：#16 改 `bindmsg`；`batch_id` 业务支**码与文案逐字保持** `40003` + `batch_id is required`。验证：R1 + R2。

**B11 `label.go`（2 处）**：#17/#18 改 `40002` + `bindmsg`。验证：R1。

**B12 `audit_log.go`（1 处）**：#19 改 `40002` + `bindmsg`。验证：R1。

**B13 `confirmation_session.go`（1 处）**：#20 改 `40002` + `bindmsg`。验证：R1。

**B14 `face_review.go`（1 处）**：#21 改 `bindmsg`；「reject 必须带 reason」业务支**码与文案逐字保持** `40002` + `reason is required for reject`。验证：R1 + R2。

**B15 `backend/handlers/bind_migration_2880_test.go`（新增）**：
- `TestBindMigration2880_BindFailure`（19 子例 = 16 纯绑定 + 3 混合绑定支）：`status=400`、`code=40002`、`message == "参数不合法：" + bindmsg.FieldLabel(<Go 字段名>) + <tag 后缀>`（派生期望），无 `err.Error()` 特征串。
- `TestBindMigration2880_BusinessBranch`（5 子例：2 混合业务侧 + 3 纯业务保留），每子例同时断言 `code` 与 **message 逐字相等**：`pending_order` → `40002` + `请提供待处理订单数据`；`warning` → `40001` + `请求参数有误，请填写预警原因`；`transit_site_admin`（PUT `address=""`）→ `40001` + `address/phone 不可为空`；`instrument_media`（缺 `batch_id`）→ `40003` + `batch_id is required`；`face_review`（reject 无 reason）→ `40002` + `reason is required for reject`。五个 message 均不得以 `参数不合法：` 开头。
- `TestBindMigration2880_OptionalBody`（2 子例 × 2 侧）：空 body 保持默认（继续 `40400` 业务查询），坏 JSON → `40002` + `bindmsg`。

**B16 `scripts/verify-2880.sh`（新增）**：`r1`..`r6`；首行 provenance、末行 `RESULT: PASS`；`r4` 缺 `HANDWRITTEN_BIND_SITES=` → `PRECONDITION_FAIL` 非 0 并 FAIL。

**B17 `backend/handlers/transit_site_admin_test.go`（既有用例翻转，rev 3 新增）**：把 `TestCreateAdminTransitSiteValidation`（第 201–209 行）里对缺 `address` 请求的断言从 `assert.Contains(t, resp["message"], "必填")` 改为 `assert.Contains(t, resp["message"], "地址不能为空")`，并新增 `code` 断言（`40002`）。**只改这一处断言**，同文件的其它用例（`:234` 路由引用、`:257` `site_admin`）不改。验证：R6。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 19 处绑定支 → `400`+`40002`+`bindmsg`（含 10 处码翻转） | 15 个 handler 文件 + `bind_migration_2880_test.go` | `POST /api/admin/transit-sites`、`PUT /api/admin/transit-sites/:id`、`PUT /api/admin/transit-sites/:id/members/:user_id`、`POST /api/transit-routes`、`POST /api/orders/:id/outbound-confirm`、`POST /api/user/pending-orders`、`PUT /api/forwarding/sessions/:id/last-mile`、`POST /api/user/invoices`、`POST /api/merchant/invoices/:id/reply`、`POST /api/repair-requests/:id/quotes`、`POST /api/warnings`、`POST /api/instruments/:id/lost`、`POST /api/instruments/:id/restore`、`PUT /api/instruments/:id/media/display`、`POST /api/labels`、`POST /api/labels/merge`、`POST /api/admin/audit-logs/export`、`POST /api/confirmation-sessions/:id/reject`、`POST /api/admin/face-review/:batchId` | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIND_CASES=19`、`BIND_400=19`、`BIND_40002=19`、`BIND_MSG_FROM_BINDMSG=19`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=19` | R1 |
| R2 2 处混合业务侧 + 3 处纯业务分支保持修前码与修前文案（`pending_order` 业务侧文案按 F2 改写） | `pending_order.go`、`warning.go`、`transit_site_admin.go`、`instrument_media.go`、`face_review.go` | 同 R1 对应入口（业务非法入参） | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIZ_CASES=5`、`BIZ_BASELINE_CODE=5`、`BIZ_40001_KEPT=2`、`BIZ_40003_KEPT=1`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_EXACT_MSG=5` | R2 |
| R3 2 处可选 body：EOF 保持默认、坏 JSON 被拒 | `forwarding_session.go` | `PUT /api/forwarding/sessions/:id/ship`、`PUT /api/forwarding/sessions/:id/receive` | 修后 HEAD + 隔离 PG | Go handler（gin） | `OPT_CASES=2`、`OPT_EOF_DEFAULT=2`、`OPT_BAD_JSON_40002=2`、`OPT_40400_KEPT=2` | R3 |
| R4 闸门：本单 15 文件站点全 `OK`，无 allowlist / 违规 | S1 闸门产物 + 15 个 handler 文件 | `bash scripts/scan-bind-code.sh --report` | 修后 HEAD | 仓库脚本 | `SCOPE_OK>=21`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK>=21`、`PRECONDITION_FAIL=0` | R4 |
| R5 红绿实证：修前树必红、修后必绿 | 修前 base 树 + 新增测试文件 + S1 self-test | `bash scripts/verify-2880.sh r5` | 修前 base 树 / 修后 HEAD | Go test + 仓库脚本 | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | R5 |
| R6 编译冒烟 + ASCII 闸 + 同族既有用例回归（含 F7 翻转用例与 #2639 文案闸） | 后端全包编译 + ASCII 闸 + 既有 handlers 用例（含 `TestCreateAdminTransitSiteValidation`、`TestErrorMessages2639`） | `bash scripts/verify-2880.sh r6` | 修后 HEAD | Go 工具链 + 仓库脚本 | `BUILD_EXIT=0`、`ASCII_NEW=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=22`、`REGRESSION_PINNED=2`、`REGRESSION_FAILS=0` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `testfixtures.SetupTestDB` + 每子例：坏 JSON / 缺必填；`testutil.TestActor`（admin 族 `SysPerm=-1`；顾客族 `Role=USER`；商户族 `Role=OWNER`） | `go test ./handlers -run '^TestBindMigration2880_BindFailure$' -count=1 -v` | `docs/evidence/2880/R1-bind-failures.txt` | `BIND_CASES=19`、`BIND_400=19`、`BIND_40002=19`、`BIND_MSG_FROM_BINDMSG=19`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=19`、`BIND_SUBTESTS_FAIL=0`、`RESULT: PASS` | 任一站仍 `40001`（`BIND_40002<19`）→ FAIL；message 与 `FieldLabel` 派生值不符 → FAIL；err 原文泄漏 → FAIL |
| R2 | 同 R1 的 seed；合法 JSON + 业务非法（空 `payload`、空 `reason`、`address=""`、缺 `batch_id`、reject 无 reason）；期望文案逐字：`请提供待处理订单数据` / `请求参数有误，请填写预警原因` / `address/phone 不可为空` / `batch_id is required` / `reason is required for reject` | `go test ./handlers -run '^TestBindMigration2880_BusinessBranch$' -count=1 -v` | `docs/evidence/2880/R2-business-branches.txt` | `BIZ_CASES=5`、`BIZ_BASELINE_CODE=5`、`BIZ_40001_KEPT=2`、`BIZ_40003_KEPT=1`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_EXACT_MSG=5`、`RESULT: PASS` | 业务支被改成 `40002`+bindmsg → FAIL；`warning`/`transit_site` 业务支改码或改文案（`BIZ_40001_KEPT<2` / `BIZ_EXACT_MSG<5`）→ FAIL；`batch_id` 业务支改码（`BIZ_40003_KEPT<1`）→ FAIL |
| R3 | 同 R1 的 seed + 已存在 `forwarding_session` 行；每站点两发：空 body / 坏 JSON | `go test ./handlers -run '^TestBindMigration2880_OptionalBody$' -count=1 -v` | `docs/evidence/2880/R3-optional-body.txt` | `OPT_CASES=2`、`OPT_EOF_DEFAULT=2`、`OPT_BAD_JSON_40002=2`、`OPT_40400_KEPT=2`、`RESULT: PASS` | 空 body 被拒（`OPT_EOF_DEFAULT<2`）→ FAIL；坏 JSON 静默通过 → FAIL；`40400` 业务码被改（`OPT_40400_KEPT<2`）→ FAIL |
| R4 | 修后 HEAD 的 15 个 handler 文件 + S1 anchors/baseline | `bash scripts/scan-bind-code.sh --report` | `docs/evidence/2880/R4-gate-report.txt` | `SCOPE_OK>=21`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK>=21`、`PRECONDITION_FAIL=0`、`RESULT: PASS` | 站点未全 OK → FAIL；`UNRESOLVED>0`（可选 body 未改造）→ FAIL；新增 allowlist → FAIL |
| R5 | base 树 = 修前 `origin/develop` commit 的 `git archive` + 仅拷入新测试文件；另跑 S1 `--self-test` | `bash scripts/verify-2880.sh r5` | `docs/evidence/2880/R5-red-green.txt` | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | base 树也绿 → FAIL；修后树红 → FAIL；夹具判绿 → FAIL |
| R6 | 修后 HEAD + 隔离 PG + 既有同族用例集合（必须含 `^TestCreateAdminTransitSiteValidation$` 与 `^TestErrorMessages2639$`） | `bash scripts/verify-2880.sh r6` | `docs/evidence/2880/R6-regression-build.txt` | `BUILD_EXIT=0`、`ASCII_NEW=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=22`、`REGRESSION_PINNED=2`、`REGRESSION_FAILS=0`、`RESULT: PASS` | 编译失败 → FAIL；ASCII 新增 → FAIL；既有用例回归红（含 F7 未翻转）→ FAIL；两个 pinned 用例缺跑（`REGRESSION_PINNED<2`）→ FAIL；集合匹配 0 例 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 为本单 `fix(issue-2880)` 提交。
- **title/section order**：以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` 在计数 token 之后。
- **ID set**：R1 的 19 个 `CASE_*`、R2 的 5 个 `BIZ_*`、R3 的 2 个 `OPT_*` 与 §0 行一一对应，不得合并/省略。
- **language**：token 全大写英文；用户面按 R1（bindmsg 中文）与 R2（逐字文案，其中 `batch_id is required` / `reason is required for reject` 为既有英文，不在本单改）断言。
- **derived values**：`BIND_MSG_FROM_BINDMSG` 由 `FieldLabel` 派生；`DELTA_HANDWRITTEN_OK` 由 `--report` 与 baseline 实测差得出。
- **negative**：见各行 negative 列。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 判定表（§0）为唯一口径；`forwarding_session.go:166/207` 的 `40400` 属业务分支不动 | Architect | 本计划接受即锁定 | 把 `40400` 改成 `40002` 会让「会话不存在」与「请求体非法」不可区分 → 审计 REJECT |
| D2 #7/#8 可选 body 统一语义：`io.EOF` = 未传（保持默认），其它错误 = `40002`+`bindmsg` | Architect | 本计划接受即锁定 | 空 body 也拒 → 在途发货/收货的最小请求被打断（R3 判红） |
| D3 `face_review.go:267`（`oneof`）判为绑定失败；`transit_site_admin`/`instrument_media`/`warning` 的业务分支保基线码 | Architect | 本计划接受即锁定 | 业务分支改码（`BIZ_40001_KEPT`/`BIZ_40003_KEPT` 下降）→ 判红 |
| D4 不修改 `backend/bindmsg/bindmsg.go`；称呼缺口归 Follow-up #2883 | Architect + Owner | 本计划接受即锁定 | 顺手改共享称呼表 → 与其它族冲突 → REJECT |
| D5 `audit_log.go:148` 按现状（无 `err.Error()`）处理，仍翻转 `40001→40002` | Architect | 本计划接受即锁定 | 保留 `40001` → 闸门判 `HANDWRITTEN` 不过 |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | `#2450` OPEN 且含 `type:batch`（实测满足） | 看板关闭/换波时 `/work` 需重新绑定（`E_GATE_SCOPE_UNBOUND`） |
| D7 `instrument_loss.go:160`（rev 2）改判**纯绑定**：删除 `\|\| ResponsibleParty == ""` 死子句（`binding:"required"` 已覆盖空值），业务侧不再断言，R2 由 6 例改 5 例 | Architect | 本计划 rev 2 接受即锁定 | 保留死子句 → 闸门 `VIOLATION_MIXED` → R4 判红；仍按业务支断言 → R2 判红 |
| D8 字段称呼（`responsible_party`/`action`/`token`/`org_id` 等 S4 未登记项）不在本单修（`bindmsg` 表单一 owner） | Architect + Owner | 已并入 Follow-up #2883 追补范围 | 在 handler 内自建称呼表或改 `bindmsg` 共享表 → 与其它族冲突 → REJECT |
| D9 `warning.go:69` 业务支文案**逐字保持** `请求参数有误，请填写预警原因`；同理 `address/phone 不可为空`、`batch_id is required`、`reason is required for reject` 不改文案（与 Out of Scope 一致） | Architect | 本计划 rev 3 接受即锁定 | 删前缀/改文案 → `TestErrorMessages2639`（`message != wantMsg`）判红，且属同单改写他单验收面 → REJECT |
| D10 F7（`transit_site_admin_test.go:209`）是本单**唯一**允许翻转的既有断言；本单不得修改 `error_message_2639_test.go` 等其它 Issue 的验收文件 | Architect | 本计划 rev 3 接受即锁定 | 顺手改 #2639 闸门期望值 → 验收规则被同单改写 → REJECT |
| D11 实现须从 `origin/develop` 重建：`git ls-remote origin` 无 `issue-2880` 分支（上次实现的 worktree 未推送），`scripts/verify-2880.sh` 与 `docs/evidence/2880/R*.txt` 必须重新生成，不得引用任何未推送提交 | Architect | 本计划 rev 3 接受即锁定 | 以「已有提交」为由跳过 R1–R6 或复用旧证据 → 证据无法在 origin 上复核 → REJECT |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2880 --summary-file tmp/pre-ready-2880-summary.md --changed-files tmp/pre-ready-2880-changed.txt --evidence-file docs/evidence/2880/evidence.json --report docs/evidence/2880/pre-ready-2880.json`
- 行级验证：`bash scripts/verify-2880.sh r1 r2 r3 r4 r5 r6`
- 编译冒烟：`go build ./...`
- 部署侧：无（后端 handler 分支 + 测试/脚本；不改 DB、不改契约文档）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2880.sh r1` | `docs/evidence/2880/R1-bind-failures.txt` | exit 0 且含 `BIND_CASES=19`、`BIND_400=19`、`BIND_40002=19`、`BIND_MSG_FROM_BINDMSG=19`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=19`、`BIND_SUBTESTS_FAIL=0` | PASS（7 token） | 任一站仍 40001 / err 原文 / 自建文案 → FAIL | dev |
| R2 | `bash scripts/verify-2880.sh r2` | `docs/evidence/2880/R2-business-branches.txt` | exit 0 且含 `BIZ_CASES=5`、`BIZ_BASELINE_CODE=5`、`BIZ_40001_KEPT=2`、`BIZ_40003_KEPT=1`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_EXACT_MSG=5` | PASS（6 token） | 业务支改码/走 bindmsg / 改文案（含给 `warning` 删 `请求参数有误，` 前缀）→ FAIL | dev |
| R3 | `bash scripts/verify-2880.sh r3` | `docs/evidence/2880/R3-optional-body.txt` | exit 0 且含 `OPT_CASES=2`、`OPT_EOF_DEFAULT=2`、`OPT_BAD_JSON_40002=2`、`OPT_40400_KEPT=2` | PASS（4 token） | 空 body 被拒 / 坏 JSON 静默 / 40400 被改 → FAIL | dev |
| R4 | `bash scripts/verify-2880.sh r4` | `docs/evidence/2880/R4-gate-report.txt` | exit 0 且含 `SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK>=21`、`PRECONDITION_FAIL=0` 且 `SCOPE_OK>=21` | PASS（7 token） | 站点未全 OK / 新增 allowlist / UNRESOLVED>0 → FAIL | dev |
| R5 | `bash scripts/verify-2880.sh r5` | `docs/evidence/2880/R5-red-green.txt` | exit 0 且含 `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | PASS（5 token） | base 树也绿 / 修后树红 / 夹具判绿 → FAIL | dev |
| R6 | `bash scripts/verify-2880.sh r6` | `docs/evidence/2880/R6-regression-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`ASCII_NEW=0`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=22`、`REGRESSION_PINNED=2`、`REGRESSION_FAILS=0` | PASS（6 token） | 编译失败 / ASCII 新增 / 回归红（含 F7 未翻转）/ pinned 用例缺跑 / 集合 0 例 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/transit_site_admin.go`
- `backend/handlers/transit_route.go`
- `backend/handlers/outbound.go`
- `backend/handlers/pending_order.go`
- `backend/handlers/forwarding_session.go`
- `backend/handlers/invoice.go`
- `backend/handlers/merchant_invoice.go`
- `backend/handlers/quote.go`
- `backend/handlers/warning.go`
- `backend/handlers/instrument_loss.go`
- `backend/handlers/instrument_media.go`
- `backend/handlers/label.go`
- `backend/handlers/audit_log.go`
- `backend/handlers/confirmation_session.go`
- `backend/handlers/face_review.go`
- `backend/handlers/bind_migration_2880_test.go`
- `backend/handlers/transit_site_admin_test.go`
- `scripts/verify-2880.sh`
- `docs/evidence/2880/plan.md`
- `docs/evidence/2880/R1-bind-failures.txt`
- `docs/evidence/2880/R2-business-branches.txt`
- `docs/evidence/2880/R3-optional-body.txt`
- `docs/evidence/2880/R4-gate-report.txt`
- `docs/evidence/2880/R5-red-green.txt`
- `docs/evidence/2880/R6-regression-build.txt`
- `docs/evidence/2880/evidence.json`
- `docs/evidence/2880/pre-ready-2880.json`

### Workload

- Size: L
- Basis: 15 个 handler 文件 / 21 处站点（17 纯绑定 + 2 混合 + 2 可选 body）+ 2 个测试文件（新增 `bind_migration_2880_test.go` 26 子例：19 + 5 + 2；翻转既有 `transit_site_admin_test.go` 1 处断言）+ 1 个证据执行器 + 7 份证据产物；无 migration、无契约文档改动
- Confidence: high（21 处已逐条读代码；10 处码翻转与 2 处混合已实测定位；#14 死子句经 rev 2 复核；rev 3 已按「断言表达式」重扫既有用例，定位 F7/F3 两处）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2880/R1-bind-failures.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2880/R2-business-branches.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2880/R3-optional-body.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2880/R4-gate-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2880/R5-red-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2880/R6-regression-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 前置条件（开工自检）

S1（`#2877`）必须已在分支基线落地：`bash scripts/scan-bind-code.sh --report` 输出含 `HANDWRITTEN_BIND_SITES=`。缺失 → `/work` 以 `root_cause: dependency_blocked` 停放，禁止自造指标。

**实现基线（rev 3 补充）**：`git ls-remote origin` 无 `issue-2880` 分支——上次实现（fix commit 未推送）与 worktree 已不可用。`/work` 必须从 `origin/develop` 重新实现 21 处站点与 2 个测试文件、重新生成 `scripts/verify-2880.sh` 与全部 `docs/evidence/2880/R*.txt`；**不得**引用任何未推送的提交或旧证据（D11）。

## Dependencies

- #2877

## Out of Scope

- **不改 `backend/bindmsg/bindmsg.go`**（称呼表唯一 owner；缺口见 Follow-up #2883）。
- **不做 S2/S3/S5 的文件**（`instrument*.go`、`repair*`、`user*` 身份族、`member_invite*`、`staff_invite.go`、`order.go`、`user_rental.go`、`auth.go`、`wechat_bind.go`、`assessment.go`、`settings.go`、`user_settlement.go`、`public.go`、`repair_service.go`）。
- **不改 `docs/spec/api/api.md`**（例外段/§14.4/§5.5.1 归 #2882）。
- **不改非站点的独立业务分支文案/码**（如 `transit_site_admin` 的 `address/phone 不可为空`、`instrument_media` 的 `40003`、`forwarding_session` 的 `40400`、`face_review` 的 `reason is required for reject`）。
- **不改他单验收文件**：`backend/handlers/error_message_2639_test.go`、`bind_error_2604_test.go`、`bind_error_2605_test.go`（本单唯一允许翻转的既有断言是 `transit_site_admin_test.go:209`，见 F7 / D10）。
- **不新增 allowlist 豁免**；**不新增 CI/hook 挂载**。
- **不改前端** `errorMessages.js` / `ERROR_CODE_MAP` / `formConflict.js`。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担，见 Gate Scope）。


*Model: deepseek/deepseek-flash*



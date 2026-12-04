## Accepted Plan — #2881 S5 重叠文件收口：10 文件 33 处手写绑定分支 → `bindmsg` + `40002`（含 5 处「可选 body」与 8 处混合分支）

Tags: code:go, code:test

> **Architect 裁定摘要**
>
> 1. 本单是 #2863 的 **S5**（与 #2778 的 4 个「英文 message 中文化」子单**文件重叠**，故置于其后）。判定口径完全沿用父单：绑定失败 → `400`+`40002`+`bindmsg`；纯业务 → **保持修前码** + 中文可行动文案；混合 → 拆两支。
> 2. **本单的特殊性**：33 处里有 **5 处不是「绑定失败分支」而是「可选 body / 默认值」形态**——`order.go:770`（`_ =`）、`order.go:952`（裸调用，注释明写 weapp 可不带 body）、`order.go:1308`（`_ =`，`reason` 可选）、`auth.go:100`（`if err == nil` 才读 body，`code`/`state` 主要来自 query）、`user_settlement.go:153`（绑定失败即把 `refund_method` 默认成 `prepaid`）。这 5 处**没有 `err != nil` 分支**，S1 闸门会判 `UNRESOLVED`；同时它们是**静默吞错**（坏 JSON 当没传）。裁定：统一改为显式分支——`io.EOF`（无 body）保持原默认语义，其它错误 `40002` + `bindmsg`。这条是本单最大的行为变更面，测试必须逐处证明「EOF 仍默认、坏 JSON 被拒」。
> 3. `order.go:952` 的注释 `Body is optional for weapp (will fill logistics later)` 与 `auth.go:100` 的 `code`/`state` query 优先是**既有产品语义**，不得因迁码而收紧成「必须带 body」（见 D3）。
> 4. 上游 4 单（#2797/#2798/#2799/#2827）只改 `"message"` 字面量、不改绑定分支结构，因此本单的**判定表（结构）在它们落地前后不变**；但行号与「现状 message」会漂移 → 开工第一步必须重取基线（§1）。
> 5. `transit_order.go:22/71` 与 `assessment.go:101` 是**码翻转**点（`40001` → `40002`）：前者业务支保持 `40001`、绑定支改 `40002`；后者整支是绑定失败，属 §1.3「无例外」范围，翻转为 `40002`。

### 0. 站点判定表（33 处 / 10 文件，`develop` @ `1163deae9` 代码为据）

| # | 站点 | 函数 | 现状分支形态 | 现状码 / message | 判定 | 目标形态 |
|---|---|---|---|---|---|---|
| 1 | `repair_service.go:450` | `Create` | 纯 `err != nil` | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg` |
| 2 | `repair_service.go:807` | `SelectTechnician` | 同上 | `40002` / `technician_id is required` | 纯绑定 | 同上 |
| 3 | `repair_service.go:895` | `Reassign` | 同上 | `40002` / `technician_id is required` | 纯绑定 | 同上（其后的 `reason==""` 业务支保持 `40002` + `请填写改派原因`） |
| 4 | `repair_service.go:1019` | `Quote` | 混合（`\|\| QuoteRepairCents<0 \|\| QuoteMaterialCents<0`） | `40002` / `invalid quote` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`维修报价不能为负数` |
| 5 | `repair_service.go:1133` | `DeclineQuote` | 纯 `err != nil` | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg`（其后的拒单原因枚举支保持 `40002` + `请选择有效的拒单原因`） |
| 6 | `repair_service.go:1202` | `Ship` | 同上 | `40002` / `tracking_number is required` | 纯绑定 | 同上 |
| 7 | `repair_service.go:1252` | `Receive` | 混合（`\|\| len(Photos)==0`） | `40002` / `请先拍照留档` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请先拍照留档`（保持） |
| 8 | `repair_service.go:1347` | `AddLegFee` | 混合（`\|\| Leg<1 \|\| LogisticsFeeCents<0`） | `40002` / `invalid leg fee` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`物流段数必须大于 0`、`物流费不能为负数` |
| 9 | `repair_service.go:1397` | `Adjust` | 混合（`\|\| NewQuoteCents<0 \|\| IncurredCents<0`） | `40002` / `new_quote_cents and incurred_cents are required` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`调整金额不能为负数`（其后 `Incurred>New` 支保持 `追加金额不能超过新报价`） |
| 10 | `repair_service.go:1577` | `Dispatch` | 纯 `err != nil` | `40002` / `tracking_number is required` | 纯绑定 | `40002` + `bindmsg` |
| 11 | `repair_service.go:1788` | `Review` | 混合（`\|\| Rating<1 \|\| Rating>5`） | `40002` / `rating must be between 1 and 5` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`评分必须在 1 到 5 之间` |
| 12 | `order.go:770` | `PayOrder` | `_ = ShouldBindJSON`（吞错） | —（默认支付方式） | 可选 body | `if err := …; err != nil && !errors.Is(err, io.EOF)` → `40002`+`bindmsg`；EOF 保持默认 |
| 13 | `order.go:952` | `ReturnOrder` | 裸调用 `c.ShouldBindJSON(&req)`（吞错；注释「Body is optional for weapp」） | —（物流留空） | 可选 body | 同上；EOF 保持可选 |
| 14 | `order.go:1308` | `StaffCancelOrder` | `_ = ShouldBindJSON`（吞错） | —（`reason` 可空） | 可选 body | 同上 |
| 15 | `order.go:1727` | `AdminUpdateOrder` | 纯 `err != nil` | `40002` / `invalid request` | 纯绑定 | `40002` + `bindmsg` |
| 16 | `transit_order.go:22` | `TransitOrderReceive` | 混合（`\|\| len(Photos)==0`） | `40001` / `photos required` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 **保持 `40001`** + `请先上传收货照片` |
| 17 | `transit_order.go:71` | `TransitOrderRepack` | 混合（`\|\| Number==""`） | `40001` / `tracking number required` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 **保持 `40001`** + `请填写物流单号` |
| 18 | `user_rental.go:412` | `CreateOrder` | 纯 `err != nil` | `40002` / `请求参数不正确，请检查后重试` | 纯绑定 | `40002` + `bindmsg` |
| 19 | `user_rental.go:1020` | `BatchCreateOrder` | 同上 | 同上 | 纯绑定 | 同上 |
| 20 | `user_rental.go:1571` | `CalculateRental` | 混合（`\|\| Days<=0`） | `40002` / `请求参数不正确：需要乐器与正数天数` | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请选择乐器并填写大于 0 的续租天数` |
| 21 | `auth.go:100` | `Callback` | `if err := …; err == nil { 读 body }`（吞错） | —（`code`/`state` 主要来自 query） | 可选 body | `if err := …; err != nil && !errors.Is(err, io.EOF)` → `40002`+`bindmsg`；EOF/无 body 保持 query 语义 |
| 22 | `auth.go:626` | `WxLogin` | 纯 `err != nil` | `40002` / `missing required parameter: code` | 纯绑定 | `40002` + `bindmsg` |
| 23 | `auth.go:1042` | `WxLoginSelect` | 同上 | `40002` / `missing required parameter: exchange_token` | 纯绑定 | 同上 |
| 24 | `auth.go:1103` | `WxPhone` | 同上 | `40002` / `missing required parameters: encrypted_data, iv` | 纯绑定 | 同上 |
| 25 | `auth.go:1130` | `WxPhoneCode` | 同上 | `40002` / `code required` | 纯绑定 | 同上 |
| 26 | `auth.go:1211` | `Refresh` | 同上 | `40002` / `invalid request body` | 纯绑定 | 同上 |
| 27 | `wechat_bind.go:160` | `ConfirmBind` | 纯 `err != nil`（已 `log.Printf` err） | `40002` / `token and exchange_token required` | 纯绑定 | `40002` + `bindmsg`（**保留** `log.Printf` 诊断） |
| 28 | `wechat_bind.go:304` | `MergeBind` | 纯 `err != nil` | `40002` / `token and merge_ticket required` | 纯绑定 | `40002` + `bindmsg` |
| 29 | `assessment.go:101` | `SubmitAssessment` | 纯 `err != nil` | `40001` / `Invalid request data` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 30 | `settings.go:85` | `UpsertGlobalSetting` | 纯 `err != nil` | `40002` / `invalid request body` | 纯绑定 | `40002` + `bindmsg` |
| 31 | `settings.go:133` | `UpsertSetting` | 同上 | 同上 | 纯绑定 | 同上 |
| 32 | `user_settlement.go:153` | `ConfirmSettlement` | `err != nil` → **设默认**（吞错） | —（默认 `prepaid`） | 可选 body | `err != nil && !errors.Is(err, io.EOF)` → `40002`+`bindmsg`；EOF 保持默认 `prepaid` |
| 33 | `public.go:761` | `SetHomeMenuConfig` | 纯 `err != nil` | `40002` / `config required` | 纯绑定 | `40002` + `bindmsg` |

合计：**纯绑定 20**（#1–#3、#5、#6、#10、#15、#18、#19、#22–#31、#33）、**混合 8**（#4、#7–#9、#11、#16、#17、#20）、**可选 body 5**（#12–#14、#21、#32）= 33，与父单范围一致。

> 「现状 message」列以 `1163deae9` 为据；#2797/#2798/#2799/#2827 落地会改写这些字面量（结构不变）。开工第一步重取（§1），差异逐条登记，**不得**沿用本表字面量做断言。

### 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers/*.go` 真实代码 + `docs/spec/api/api.md` §1.3/§14.4 + 父单判定表。33 处均以 `grep -n ShouldBind` 实测，函数名由 `func` 边界推导（见 §0）。
- **基线重取（开工第一步，强制）**：
  - `bash scripts/scan-bind-code.sh --report`（S1 产物，须含 `HANDWRITTEN_*`）与 `docs/ops/bind-handwritten-baseline.txt` 对比；
  - `for f in <10 文件>; do git log -1 --format='%h %s' -- backend/handlers/$f; done` 确认 #2797/#2798/#2799/#2827 的改动已在下行基线内；
  - 行号/字面量与 §0 不一致 → 在证据里逐条登记并**以实测为准**，判定列（结构分类）不因字面量变化而改。
- **损坏输入拒绝**：`--report` 缺 `HANDWRITTEN_*`、`UNRESOLVED>0`、或 `git log` 显示上游未下行 → `PRECONDITION_FAIL` 非 0 + FAIL（不得判绿）。
- **工具盲区**：① 可选 body 的 5 处无 `err != nil` 分支，S1 闸门在改造前会报 `UNRESOLVED`——本单必须先改造再让闸门判定；② `auth.go:100` 的 `err == nil` 形态需重排为 `err != nil` 形态，闸门才可解析；③ 闸门不区分 `io.EOF` 容忍语义，靠测试（R3）钉住。
- **禁止**：正则批量替换（8 处混合 + 5 处可选 body 必须手写）；新增 allowlist 条目；把 401 鉴权族机器码（`account_inactive` / `token_revoked` / `invalid token …`）纳入本单（前端 `ERROR_MESSAGE_MAP` L1 依赖，见 Out of Scope）。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 站点 / 入口 | 旧行为 | 新行为 | 依据 |
|---|---|---|---|---|
| F1 | `POST /api/orders/:id/assessment`（`assessment.go:101`） | `400` + `40001` + `Invalid request data` | `400` + `40002` + `bindmsg` | §1.3 无例外（绑定失败不得用 `40001`） |
| F2 | `POST /api/transit-orders/:id/receive`（`transit_order.go:22`）绑定失败 | `400` + `40001` + `photos required` | `400` + `40002` + `bindmsg` | 同上（业务支仍 `40001`） |
| F3 | `POST /api/transit-orders/:id/repack`（`transit_order.go:71`）绑定失败 | `400` + `40001` + `tracking number required` | `400` + `40002` + `bindmsg` | 同上 |
| F4 | `POST /api/orders/:id/pay` 等 3 处（`order.go:770/952/1308`）坏 JSON | 静默当「未传 body」继续 | `400` + `40002` + `bindmsg`（`io.EOF` 仍当未传） | 红线：禁止静默吞错；产品语义「body 可选」保留 |
| F5 | `POST /api/auth/callback`（`auth.go:100`）POST 坏 JSON | 静默忽略 body，继续用 query 参数 | `400` + `40002` + `bindmsg`（无 body 仍走 query） | 同上 |
| F6 | `POST /api/user/settlements/:id`（`user_settlement.go:153`）坏 JSON | 静默默认 `refund_method=prepaid` | `400` + `40002` + `bindmsg`（无 body 仍默认 `prepaid`） | 同上 |
| F7 | 20 处纯绑定站点 message | 英文字面量（或含糊中文「请求参数不正确」） | `bindmsg.Message(err)` 中文点名 | §1.3 |

**既有断言核对**：33 处站点上无既有测试断言修前 `code`/`message`（`grep -rn "Invalid request data\|photos required\|tracking number required\|invalid request body\|config required" backend/handlers/*_test.go` 无命中；`auth_test` 系列只断言 token 流），因此**无需翻转既有断言**，但 F1–F7 必须由新增用例钉住。

### 3. 变更点（逐文件，含验证方式）

**B1 `backend/handlers/repair_service.go`**（11 处）：补 `bindmsg` 导入；#1/#2/#3/#5/#6/#10 纯绑定改 `bindmsg.Message(err)`（码保持 `40002`）；#4/#7/#8/#9/#11 拆两支（绑定支 `bindmsg`，业务支保持 `40002` + §0 中文）。验证：R1 + R2。

**B2 `backend/handlers/order.go`**（4 处）：补 `errors`、`io`、`bindmsg` 导入；#12/#13/#14 改 `if err := c.ShouldBindJSON(&req); err != nil && !errors.Is(err, io.EOF) { 40002 + bindmsg; return }`（保留「body 可选」注释并更新为说明 EOF 容忍）；#15 改 `bindmsg`。验证：R1 + R3。

**B3 `backend/handlers/transit_order.go`**（2 处）：拆两支——绑定支 `40002`+`bindmsg`；业务支保持 `40001` + 中文（`请先上传收货照片` / `请填写物流单号`）。验证：R1 + R2。

**B4 `backend/handlers/user_rental.go`**（3 处）：#18/#19 纯绑定改 `bindmsg`；#20 拆两支（业务支 `40002` + `请选择乐器并填写大于 0 的续租天数`）。验证：R1 + R2。

**B5 `backend/handlers/auth.go`**（6 处）：#21 重排为
`if err := c.ShouldBindJSON(&postBody); err != nil { if !errors.Is(err, io.EOF) { 40002 + bindmsg; return } } else { …读 body… }`；
#22–#26 纯绑定改 `bindmsg.Message(err)`（码保持 `40002`）。**不得**改 401 鉴权族机器码与 `ERROR_MESSAGE_MAP` 依赖。验证：R1 + R3。

**B6 `backend/handlers/wechat_bind.go`**（2 处）：改 `bindmsg.Message(err)`；`ConfirmBind` 保留 `log.Printf("[ConfirmBind] body parse error: %v", err)`（诊断只进日志）。验证：R1。

**B7 `backend/handlers/assessment.go`**（1 处）：`40001` → `40002` + `bindmsg`（码翻转，F1）。验证：R1。

**B8 `backend/handlers/settings.go`**（2 处）：改 `bindmsg.Message(err)`（码保持 `40002`）。验证：R1。

**B9 `backend/handlers/user_settlement.go`**（1 处）：改为
`if err := c.ShouldBindJSON(&req); err != nil { if !errors.Is(err, io.EOF) { 40002 + bindmsg; return }; req.RefundMethod = "prepaid" }`。验证：R3。

**B10 `backend/handlers/public.go`**（1 处）：改 `bindmsg.Message(err)`。验证：R1。

**B11 `backend/handlers/bind_migration_2881_test.go`（新增）**：表驱动三组——
- `TestBindMigration2881_BindFailure`（20 纯绑定 + 8 混合绑定支 = 28 子例）：`status=400`、`code=40002`、`message == "参数不合法：" + bindmsg.FieldLabel(<Go 字段名>) + <tag 后缀>`（派生期望，不写死），断言无 `err.Error()` 特征串。
- `TestBindMigration2881_BusinessBranch`（8 子例）：修前基线码 + 中文业务文案 + 非 bindmsg 前缀。
- `TestBindMigration2881_OptionalBody`（5 子例 × 2 侧）：空 body（`io.EOF`）→ 保持原默认语义（`PayOrder` 默认支付方式 / `ReturnOrder` 物流留空 / `StaffCancelOrder` `reason` 空 / `Callback` 走 query / `ConfirmSettlement` 默认 `prepaid`）；坏 JSON → `400`+`40002`+`bindmsg`。

**B12 `scripts/verify-2881.sh`（新增）**：`r1`..`r6`，每子命令只跑本行证据、断言 token、`exit 0/1`；首行 provenance，末行 `RESULT: PASS`；`r4` 前置自检缺 `HANDWRITTEN_BIND_SITES=` → `PRECONDITION_FAIL` 非 0 并 FAIL。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 28 处绑定支（20 纯 + 8 混合绑定侧）统一 `400`+`40002`+`bindmsg` | 10 个 handler 文件 + `bind_migration_2881_test.go` | `POST /api/user/repair-services`、`POST /api/user/repair-services/:id/select-technician`、`POST /api/repair-services/:id/reassign`、`POST /api/repair-services/:id/quote`、`POST /api/user/repair-services/:id/quote/decline`、`POST /api/user/repair-services/:id/ship`、`POST /api/repair-services/:id/receive`、`POST /api/repair-services/:id/legs`、`POST /api/repair-services/:id/adjust`、`POST /api/repair-services/:id/dispatch`、`POST /api/user/repair-services/:id/review`、`POST /api/orders/:id/pay`、`POST /api/orders/:id/return`、`POST /api/warehouse/orders/:id/staff-cancel`、`PUT /api/orders/:id/admin-update`、`POST /api/transit-orders/:id/receive`、`POST /api/transit-orders/:id/repack`、`POST /api/user/orders`、`POST /api/user/orders/batch`、`POST /api/orders/:id/renewal/calculate`、`GET /api/auth/callback`、`POST /api/auth/wx-login`、`POST /api/auth/wx-login-select`、`POST /api/wx/phone`、`POST /api/auth/wx-phone-code`、`POST /api/auth/refresh`、`POST /api/wechat-bind/confirm`、`POST /api/wechat-bind/merge`、`POST /api/orders/:id/assessment`、`PUT /api/admin/content/:key`、`PUT /api/settings/:key`、`POST /api/user/settlements/:id`、`PUT /api/config/home-menu` | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIND_CASES=28`、`BIND_400=28`、`BIND_40002=28`、`BIND_MSG_FROM_BINDMSG=28`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=28` | R1 |
| R2 8 处混合分支的业务侧保持修前码 + 中文文案 | `repair_service.go`、`transit_order.go`、`user_rental.go` | 同 R1 对应入口（业务非法入参） | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_40001_KEPT=2`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8` | R2 |
| R3 5 处可选 body：EOF 保持默认语义、坏 JSON 被拒 | `order.go`、`auth.go`、`user_settlement.go` | `POST /api/orders/:id/pay`、`POST /api/orders/:id/return`、`POST /api/warehouse/orders/:id/staff-cancel`、`POST /api/auth/callback`、`POST /api/user/settlements/:id` | 修后 HEAD + 隔离 PG | Go handler（gin） | `OPT_CASES=5`、`OPT_EOF_DEFAULT=5`、`OPT_BAD_JSON_40002=5`、`OPT_BINDMSG_CJK=5` | R3 |
| R4 闸门：本单 10 文件的站点全 `OK`，无 allowlist / 无违规 | S1 闸门产物 + 本单 10 个 handler 文件 | `bash scripts/scan-bind-code.sh --report` | 修后 HEAD | 仓库脚本 | `SCOPE_SITES>=33`、`SCOPE_OK>=33`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`DELTA_HANDWRITTEN_OK>=33`、`PRECONDITION_FAIL=0` | R4 |
| R5 红绿实证：修前树必红、修后必绿 | 修前 base 树 + 新增测试文件 + S1 self-test 夹具 | `bash scripts/verify-2881.sh r5` | 修前 base 树 / 修后 HEAD | Go test + 仓库脚本 | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | R5 |
| R6 编译冒烟 + ASCII 闸 + 上游 verify 脚本复核 | 后端全包编译 + ASCII 闸 + #2797/#2798/#2799/#2827 的 verify 脚本 | `bash scripts/verify-2881.sh r6` | 修后 HEAD | Go 工具链 + 仓库脚本 | `BUILD_EXIT=0`、`ASCII_NEW=0`、`UPSTREAM_VERIFY_OK=1`、`REGRESSION_EXIT=0` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `testfixtures.SetupTestDB` + 每子例：坏 JSON / 缺必填；`testutil.TestActor` 按角色注入（`repair_*` 用维修员工角色，`order/pay` 用顾客，`settings/public` 用系统管理员）；行级数据由 `testfixtures` seed | `go test ./handlers -run '^TestBindMigration2881_BindFailure$' -count=1 -v` | `docs/evidence/2881/R1-bind-failures.txt` | `BIND_CASES=28`、`BIND_400=28`、`BIND_40002=28`、`BIND_MSG_FROM_BINDMSG=28`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=28`、`BIND_SUBTESTS_FAIL=0`、`RESULT: PASS` | 任一站仍 `40001`（`BIND_40002<28`）→ FAIL；message 与 `bindmsg.FieldLabel` 派生值不符（自建文案表）→ FAIL；`err.Error()` 泄漏（`BIND_ERRTEXT_LEAK>0`）→ FAIL |
| R2 | 同 R1 的 seed；输入为**合法 JSON + 业务非法**（负金额、空照片、`leg=0`、`rating=9`、`days=0`、空 `number`、空 `photos`） | `go test ./handlers -run '^TestBindMigration2881_BusinessBranch$' -count=1 -v` | `docs/evidence/2881/R2-business-branches.txt` | `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_40001_KEPT=2`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8`、`RESULT: PASS` | `transit_order` 业务支被改成 `40002`（`BIZ_40001_KEPT<2`）→ FAIL；业务文案仍英文（`BIZ_CJK<8`）→ FAIL；业务侧走 bindmsg（`BIZ_BINDMSG_PREFIX>0`）→ FAIL |
| R3 | 同 R1 的 seed；每站点两发：①**空 body**（`http.NoBody`，binding 返回 `io.EOF`）②坏 JSON（`{"code":`） | `go test ./handlers -run '^TestBindMigration2881_OptionalBody$' -count=1 -v` | `docs/evidence/2881/R3-optional-body.txt` | `OPT_CASES=5`、`OPT_EOF_DEFAULT=5`、`OPT_BAD_JSON_40002=5`、`OPT_BINDMSG_CJK=5`、`RESULT: PASS` | 空 body 被拒（`OPT_EOF_DEFAULT<5`，weapp 不带 body 的下单/退货被打断）→ FAIL；坏 JSON 仍静默通过（`OPT_BAD_JSON_40002<5`）→ FAIL |
| R4 | 修后 HEAD 的 10 个 handler 文件 + S1 的 `docs/ops/bind-exit-anchors.txt` / `docs/ops/bind-handwritten-baseline.txt` | `bash scripts/scan-bind-code.sh --report` | `docs/evidence/2881/R4-gate-report.txt` | `SCOPE_SITES>=33`、`SCOPE_OK>=33`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK>=33`、`PRECONDITION_FAIL=0`、`RESULT: PASS` | 任一站点仍 `HANDWRITTEN:`/`VIOLATION:`（`SCOPE_OK<SCOPE_SITES`）→ FAIL；新增 allowlist（`SCOPE_ALLOWLISTED>0`）→ FAIL；`UNRESOLVED>0`（可选 body 未改造）→ FAIL |
| R5 | base 树 = 修前 `origin/develop` commit 的 `git archive` + 仅拷入新测试文件；另跑 S1 `--self-test` | `bash scripts/verify-2881.sh r5` | `docs/evidence/2881/R5-red-green.txt` | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | base 树也绿（用例未钉住旧行为）→ FAIL；修后树红 → FAIL；闸门手写夹具判绿 → FAIL |
| R6 | 修后 HEAD + `#2797/#2798/#2799/#2827` 的 `verify-*.sh`（若存在）+ 同族既有用例 | `bash scripts/verify-2881.sh r6` | `docs/evidence/2881/R6-regression-build.txt` | `BUILD_EXIT=0`、`ASCII_NEW=0`、`UPSTREAM_VERIFY_OK=1`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=20`、`RESULT: PASS` | 编译失败 → FAIL；ASCII 新增 → FAIL；上游 verify 因 `BEFORE_*` 漂移判红且未登记为历史快照 → FAIL；既有用例回归红 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 为本单 `fix(issue-2881)` 提交。
- **title/section order**：artifact 以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` 在计数 token 之后。
- **ID set**：R1 的 28 个 `CASE_*`、R2 的 8 个 `BIZ_*`、R3 的 5 个 `OPT_*` 与 §0 站点行一一对应，不得合并/省略。
- **language**：token 全大写英文，值只允许整数 / `0|1` / 固定枚举；用户面只断言中文文案。
- **derived values**：`BIND_MSG_FROM_BINDMSG` 由 `bindmsg.FieldLabel` 派生比较；`DELTA_HANDWRITTEN_OK` 由 `--report` 实测减 baseline 实测；`SCOPE_SITES` 由实测站点行数得出（行号漂移不得让计数下降）。
- **negative**：见各行 negative 列，均以 token 固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 判定表（§0）为唯一口径；33 处的结构分类不因上游 message 中文化而变 | Architect | 本计划接受即锁定 | `/work` 若发现结构变化（上游改动了分支而非字面量）→ `root_cause: plan_gap` 回 Architect，禁止就地改判 |
| D2 5 处「可选 body」统一语义：`io.EOF` = 未传（保持原默认），其它错误 = `40002` + `bindmsg` | Architect | 本计划接受即锁定 | 若改成「空 body 也拒」→ 打断 weapp 不带 body 的下单/退货/取消（`order.go:952` 注释即为此）→ R3 判红，属行为回归 |
| D3 `order.go:952`「Body is optional for weapp」与 `auth.go:100` query 优先语义保持不变 | Architect | 本计划接受即锁定 | 收紧成「必须带 body」= 跨端回归（weapp 与 H5 不一致），必须回 Architect 走产品决策 |
| D4 不修改 `backend/bindmsg/bindmsg.go`；本单站点的称呼缺口沿用 Follow-up #2883 收口 | Architect + Owner | 本计划接受即锁定（#2883 已开） | 顺手改共享称呼表会与其它族冲突 → 审计 REJECT |
| D5 `transit_order.go:22/71` 业务支保持 `40001`；`assessment.go:101` 整支翻转为 `40002` | Architect | 本计划接受即锁定 | 业务支被改码（`BIZ_40001_KEPT<2`）或绑定失败留 `40001` → 判红 |
| D6 401 鉴权族机器码（`account_inactive` / `token_revoked` / `invalid token …`）不动 | Architect | 本计划接受即锁定 | 改动会让前端 `ERROR_MESSAGE_MAP` L1 失配（登录态误判）→ 审计 REJECT |
| D7 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | `#2450` OPEN 且含 `type:batch`（实测满足） | 看板关闭/换波时 `/work` 需重新绑定（`E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2881 --summary-file tmp/pre-ready-2881-summary.md --changed-files tmp/pre-ready-2881-changed.txt --evidence-file docs/evidence/2881/evidence.json --report docs/evidence/2881/pre-ready-2881.json`
- 行级验证：`bash scripts/verify-2881.sh r1 r2 r3 r4 r5 r6`
- 编译冒烟：`go build ./...`
- 部署侧：无（后端 handler 分支 + 测试/脚本；不改 DB、不改契约文档）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2881.sh r1` | `docs/evidence/2881/R1-bind-failures.txt` | exit 0 且含 `BIND_CASES=28`、`BIND_400=28`、`BIND_40002=28`、`BIND_MSG_FROM_BINDMSG=28`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=28`、`BIND_SUBTESTS_FAIL=0` | PASS（7 token） | 任一站仍 40001 / 自建文案 / err 原文泄漏 → FAIL | dev |
| R2 | `bash scripts/verify-2881.sh r2` | `docs/evidence/2881/R2-business-branches.txt` | exit 0 且含 `BIZ_CASES=8`、`BIZ_BASELINE_CODE=8`、`BIZ_40001_KEPT=2`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=8` | PASS（5 token） | 业务支改码 / 仍英文 / 业务侧走 bindmsg → FAIL | dev |
| R3 | `bash scripts/verify-2881.sh r3` | `docs/evidence/2881/R3-optional-body.txt` | exit 0 且含 `OPT_CASES=5`、`OPT_EOF_DEFAULT=5`、`OPT_BAD_JSON_40002=5`、`OPT_BINDMSG_CJK=5` | PASS（4 token） | 空 body 被拒 / 坏 JSON 静默通过 → FAIL | dev |
| R4 | `bash scripts/verify-2881.sh r4` | `docs/evidence/2881/R4-gate-report.txt` | exit 0 且含 `SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK>=33`、`PRECONDITION_FAIL=0` 且 `SCOPE_OK=SCOPE_SITES` | PASS（7 token） | 站点未全 OK / 新增 allowlist / UNRESOLVED>0 / 指标缺失 → FAIL | dev |
| R5 | `bash scripts/verify-2881.sh r5` | `docs/evidence/2881/R5-red-green.txt` | exit 0 且含 `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | PASS（5 token） | base 树也绿 / 修后树红 / 夹具判绿 → FAIL | dev |
| R6 | `bash scripts/verify-2881.sh r6` | `docs/evidence/2881/R6-regression-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`ASCII_NEW=0`、`UPSTREAM_VERIFY_OK=1`、`REGRESSION_EXIT=0`、`REGRESSION_CASES>=20` | PASS（5 token） | 编译失败 / ASCII 新增 / 上游断言漂移未登记 / 回归红 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/repair_service.go`
- `backend/handlers/order.go`
- `backend/handlers/transit_order.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/auth.go`
- `backend/handlers/wechat_bind.go`
- `backend/handlers/assessment.go`
- `backend/handlers/settings.go`
- `backend/handlers/user_settlement.go`
- `backend/handlers/public.go`
- `backend/handlers/bind_migration_2881_test.go`
- `scripts/verify-2881.sh`
- `docs/evidence/2881/plan.md`
- `docs/evidence/2881/R1-bind-failures.txt`
- `docs/evidence/2881/R2-business-branches.txt`
- `docs/evidence/2881/R3-optional-body.txt`
- `docs/evidence/2881/R4-gate-report.txt`
- `docs/evidence/2881/R5-red-green.txt`
- `docs/evidence/2881/R6-regression-build.txt`
- `docs/evidence/2881/evidence.json`
- `docs/evidence/2881/pre-ready-2881.json`

### Workload

- Size: L
- Basis: 10 个 handler 文件 / 33 处站点（20 纯绑定 + 8 混合 + 5 可选 body）+ 1 个测试文件（41 子例）+ 1 个证据执行器 + 7 份证据产物；无 migration、无契约文档改动
- Confidence: medium（结构与现状已逐处读代码确认；但上游 #2797/#2798/#2799/#2827 落地会移动行号与字面量，需开工重取基线）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2881/R1-bind-failures.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2881/R2-business-branches.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2881/R3-optional-body.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2881/R4-gate-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2881/R5-red-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2881/R6-regression-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 前置条件（开工自检）

1. 分支基线必须已含 S1（闸门）与 #2797 / #2798 / #2799 / #2827（英文 message 中文化）的落地结果：`git log -1 --format='%h %s' -- <file>` 逐文件核对；
2. `bash scripts/scan-bind-code.sh --report` 必须输出 `HANDWRITTEN_*` 指标；
3. 任一不满足 → `/work` 以 `root_cause: dependency_blocked` 停放（deps 指向未完成的前置），**禁止**先做局部补丁或先改文档。

## Dependencies

- #2877
- #2797
- #2798
- #2799
- #2827

## Out of Scope

- **不改 `backend/bindmsg/bindmsg.go`**（称呼表唯一 owner；缺口见 Follow-up #2883）。
- **不做 S2/S3/S4 的文件**（`instrument.go`、`repair_request.go`、`repair.go`、`repair_admin.go`、`repair_config.go`、`user*.go` 身份族、`transit_site*`、`outbound.go`、`pending_order.go`、`forwarding_session.go`、`invoice.go`、`quote.go`、`warning.go`、`label.go`、`instrument_loss.go`、`instrument_media.go`、`audit_log.go`、`confirmation_session.go`、`face_review.go` 等归 #2878/#2879/#2880）。
- **不改 `docs/spec/api/api.md`**（例外段/§14.4/§5.5.1 归 #2882）。
- **不动 401 鉴权族机器码**（`account_inactive` / `token_revoked` / `invalid token …`；前端 `ERROR_MESSAGE_MAP` L1 依赖）。
- **不新增 allowlist 豁免**；**不新增 CI/hook 挂载**。
- **不改前端** `errorMessages.js` / `ERROR_CODE_MAP` / `formConflict.js`。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担，见 Gate Scope）。


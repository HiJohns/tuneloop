## Accepted Plan — #2878 S2 样板 + 维修族迁移：`instrument` / `repair_request` / `repair` / `repair_admin` / `repair_config`（20 处，含 `instrument_batch_import` 收口）（rev 2）

Tags: code:go, code:test

> **Architect 裁定摘要**
>
> 1. 本单是 #2863 的 **S2（样板单）**：`instrument.go` 的迁移形态（含 `err.Error()` 只进日志、断言核对）构成 S3/S4/S5 的样板。
> 2. **范围 +1（20 处而非正文的 19 处）**：S1（#2877）的 Accepted Plan **D3/F5** 已把 `backend/handlers/instrument_batch_import.go:444`（`code=40001` + 已用 `bindmsg.MessageScoped`）指派给本单收敛码 → 本单范围 = 正文 19 处 + 该 1 处。不是扩张：不修它，S1 的 `--check` 永远红，S6 无法收口。
> 3. **正文的一项判定需纠正**：`instrument_create_test.go:405` 断言 `40001` + `level_id is required`，但该用例的请求体是**合法 JSON**（只缺 `level_id` 字段）→ 走的是**业务校验分支**，不是绑定失败。因此该断言**保持不变**；本单不翻转它（详见 §2）。真正的码翻转发生在 4 处：`instrument.go:283/546/877`（`40001`→`40002`）、`instrument_batch_import.go:444`（`40001`→`40002`）、`repair_request.go:1061`（`40001`→`40002`）。
> 4. `instrument.go:1225`（`SortInstrument`）的条件只有 `err != nil`，`Direction` 带 `binding:"required,oneof=up down"` → 属**绑定失败**分支（现文案 `direction must be up or down` 是绑在错误类型上的业务口吻），目标 `40002` + `bindmsg`（`oneof` → 「取值不在允许范围内」）。正文的「若为业务枚举校验」假设不成立，已在 §0 注明。
> 5. 5 处混合分支（`repair_request.go:352/834`、`repair.go:182/303`、`repair_config.go:51`）必须拆两支：绑定支 `40002`+`bindmsg`，业务支保持 `40002` + 中文可行动文案。
> 6. **rev 2（本版本）只改验收口径，不改实现范围**：`/work` 的 Investigation Packet 指出旧 R2 行（要求 13 个业务支全部中文）与 **D4 / Out of Scope**（独立英文业务分支保持原码原文案、不得清理）互斥 —— 实测本单 6 文件中「业务支改中文」的只有 **6 处**（5 处混合分支业务侧 + `repair_request.go` 438 之后的全空记录支），其余 30+ 条独立业务支（`ids must not be empty`、`not in transit_processing status`、`value required` …）均属 D4 冻结面。因此 **R2 收敛为 6 个 `BIZ_CASE_*` + 1 个 `F1_*` 子例**，并新增 `BIZ_MSG_EXACT=6`（逐字断言 §3 登记的中文文案）。同时 §0 的函数名按 `scripts/scan-bind-code.sh --report` 实测校正（行号不变），`repair_config.go:51` 业务支文案按实际条件（仅 `Key == ""`）收敛为 `请填写配置项`。R1/R3/R4/R5/R6、§0 范围、B1–B8 实现要求、Files 清单均不变。

### 0. 站点判定表（20 处 / 6 文件；行号与函数名以 `develop` @ `21fd2f2` 的 `bash scripts/scan-bind-code.sh --report` 实测为准）

| # | 站点 | 函数 | 现状 | 判定 | 目标形态 |
|---|---|---|---|---|---|
| 1 | `instrument.go:283` | `CreateInstrument` | `40001` + `err.Error()`（有 `log.Printf`） | 纯绑定 | `40002` + `bindmsg.Message(err)`；保留日志 |
| 2 | `instrument.go:546` | `UpdateInstrument` | `40001` + `err.Error()` | 纯绑定 | `40002` + `bindmsg` |
| 3 | `instrument.go:877` | `BatchUpdateInstrumentStatus` | `40001` + `"invalid parameters: " + err.Error()` | 纯绑定 | `40002` + `bindmsg`（去掉拼接） |
| 4 | `instrument.go:957` | — | `40002` + `bindmsg`（#2769 已迁移） | 已在出口 | **不改**（R4 基线） |
| 5 | `instrument.go:1177` | — | `40002` + `bindmsg` | 已在出口 | **不改**（R4 基线） |
| 6 | `instrument.go:1225` | `SortInstrument` | `40002` + `direction must be up or down`（条件仅 `err != nil`） | 纯绑定 | `40002` + `bindmsg`（`oneof` → 取值不在允许范围内） |
| 7 | `instrument_batch_import.go:444` | `ExecuteBatchImport` | `40001` + `bindmsg.MessageScoped("instrument_batch_import", err)` | 纯绑定（码错） | `40002` + `MessageScoped` 保持（**码翻转**） |
| 8 | `repair_request.go:352` | `UpdateTracking`（上报/更新物流） | 混合（`\|\| TrackingNumber==""`） | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写物流单号` |
| 9 | `repair_request.go:438` | `AddRecord`（进度/记录） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg`（其后 `comment/photos/video_url` 全空业务支保持 `40002` + `中文`） |
| 10 | `repair_request.go:593` | `TransitProcess`（中转站处理） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 11 | `repair_request.go:709` | `TransitRelay`（中转二次转寄） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 12 | `repair_request.go:834` | `ReturnShipping`（回填发回物流） | 混合（`\|\| ReturnTrackingNumber==""`） | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写发回物流单号` |
| 13 | `repair_request.go:1061` | `Requote`（重新报价） | `40001` + `invalid request` | 纯绑定 | `40002` + `bindmsg`（**码翻转**） |
| 14 | `repair.go:182` | `RejectRepair`（退回维修） | 混合（`\|\| Comment==""`） | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写记录内容` |
| 15 | `repair.go:303` | `ReassignRepair`（指派师傅） | 混合（`\|\| WorkerID==""`） | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请选择维修师傅` |
| 16 | `repair.go:359` | `AddRecord`（维修记录） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 17 | `repair_admin.go:113` | `CreateAppeal`（提交申诉） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 18 | `repair_admin.go:226` | `ReviewAppeal`（申诉处理，含脱敏描述） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 19 | `repair_admin.go:261` | `ForwardAppeal`（转发申诉） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 20 | `repair_config.go:51` | `SetRepairSetting`（配置单条写，条件仅 `Key == ""`） | 混合（`\|\| Key==""`） | 混合 | 绑定支 `40002`+`bindmsg`；业务支 `40002`+`请填写配置项` |
| 21 | `repair_config.go:141` | `SetSiteShippingFee`（网点运费覆盖） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |
| 22 | `repair_config.go:184` | `SetCheckFee`（系统检测费） | 纯 `err != nil` | 纯绑定 | `40002` + `bindmsg` |

> 表内 22 行 = 本单**改动 20**（#1–#3、#6–#22）+ **基线 2**（#4、#5，`instrument.go:957/1177` 已是 bindmsg 出口，只作 R4 的 OK 计数，不改）。

合计：纯绑定 **15**（#1–#3、#6、#7、#9–#11、#13、#16–#19、#21、#22）+ 混合 **5**（#8、#12、#14、#15、#20）= 20。

### 1. Input Truth & Tool Preflight

- **Source of truth**：`backend/handlers` 真实代码 + `docs/spec/api/api.md` §1.3/§14.4 + 父单判定表。20 处均由 `grep -n ShouldBind` 实测，函数名由 `func` 边界推导。
- **开工基线复核**：`bash scripts/scan-bind-code.sh --report` 必须含 `HANDWRITTEN_*`（S1 产物）且与 `docs/ops/bind-handwritten-baseline.txt` 可对齐；本单 6 文件的站点计数与 §0 不一致 → 逐条登记并以实测为准（结构判定不变）。
- **损坏输入拒绝**：`--report` 缺指标、`UNRESOLVED>0`、或 `instrument.go` 站点数与表不符（被其他分支改动）→ `PRECONDITION_FAIL` 非 0 + FAIL。
- **工具盲区**：① 闸门按 `if err != nil` 块判定，`instrument.go:1225` 的 `oneof` 业务口吻文案不影响识别；② 字段称呼缺口（`sn`/`level_id`/`direction`/`worker_id`/`video_url`/`desensitized_description`/`forwarded_to`/`key`/`property_resolutions`）登记在 Follow-up #2883，本单**不改** `bindmsg.go`。
- **禁止**：正则批量替换；新增 allowlist；把非站点分支（如 `instrument.go` 的 `ids must not be empty` 独立业务分支）纳入本单。

### 2. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `instrument_create_test.go:405`（`assert.Equal(t, 40001, errResp.Code)` + `Contains("level_id is required")`） | `40001` + 英文 | **保持 `40001`、文案不改** | 该用例请求体是合法 JSON（`sn`/`category_id`/`properties` 均在，仅缺 `level_id`）→ 绑定成功，命中的是**业务校验**；本单只改绑定分支，不影响此断言 |
| F2 | `instrument.go:283/546/877` 绑定失败 | `400` + `40001` + `err.Error()` 原文 | `400` + `40002` + `bindmsg` | §1.3 无例外；原文只进日志 |
| F3 | `instrument.go:1225`（`SortInstrument`） | `40002` + `direction must be up or down` | `40002` + `bindmsg`（`oneof`） | 条件仅 `err != nil` → 绑定失败 |
| F4 | `instrument_batch_import.go:444` | `40001` + `MessageScoped` | `40002` + `MessageScoped` | S1 D3 + §1.3 |
| F5 | `repair_request.go:1061` | `40001` | `40002` + `bindmsg` | §1.3 |
| F6 | 6 处业务支（5 处混合分支业务侧 + `repair_request.go:438` 之后的全空记录支） | `40002` + 英文 | `40002` + 中文可行动（逐字见 §3 B3/B4/B6） | 父单判定表：业务支保码改文案 |
| F7 | `instrument.go:1177` 其后的 `ids must not be empty`（独立业务分支） | `40002` + 英文 | **保持**（不改、不翻） | 非站点分支；英文文案清理属 #2778 类（见 Out of Scope） |

**既有断言核对（实测）**：`grep -rn "40001" backend/handlers/instrument*_test.go backend/handlers/repair*_test.go` → 仅 `instrument_create_test.go:405`（业务分支，保持）与 `instrument_import_test.go:303`（`tenant id` 缺失的 multipart 业务分支，非本站点）。**本单无需翻转既有断言**；F2–F6 全部由新增用例钉住。

### 3. 变更点（逐文件，含验证方式）

**B1 `backend/handlers/instrument.go`**（4 处改动）：#1/#2/#3 改 `40002` + `bindmsg.Message(err)`（#1 保留 `log.Printf("[DEBUG] CreateInstrument - BindJSON error: %v", err)`，其余按需补同等诊断日志，#3 去掉 `"invalid parameters: "` 拼接）；#6 改 `bindmsg.Message(err)`（码不变）。**不改** `:957`、`:1177` 与 `ids must not be empty` 业务分支（F7 由 R4 闸门 + diff 核对确认未被改动）。验证：R1 + R3（回归 `instrument_create_test.go`）。

**B2 `backend/handlers/instrument_batch_import.go`**（1 处）：`40001` → `40002`，`MessageScoped("instrument_batch_import", err)` 保持。验证：R1 + R4。

**B3 `backend/handlers/repair_request.go`**（6 处）：#8/#12 拆两支（业务支 `请填写物流单号` / `请填写发回物流单号`）；#9/#10/#11 改 `bindmsg`；#13 改 `40002` + `bindmsg`；`438` 之后的全空业务支文案改中文（`请至少填写记录内容、照片或视频之一`）。验证：R1 + R2。

**B4 `backend/handlers/repair.go`**（3 处）：#14/#15 拆两支（`请填写记录内容` / `请选择维修师傅`）；#16 改 `bindmsg`。验证：R1 + R2。

**B5 `backend/handlers/repair_admin.go`**（3 处）：#17/#18/#19 改 `bindmsg.Message(err)`（码保持 `40002`）。验证：R1。

**B6 `backend/handlers/repair_config.go`**（3 处）：#20 拆两支（业务支 `请填写配置项`——实际条件只校验 `Key == ""`，`Value` 不受限，故文案不承诺 value）；#21/#22 改 `bindmsg`。验证：R1 + R2。

**B7 `backend/handlers/bind_migration_2878_test.go`（新增，样板测试）**：
- `TestBindMigration2878_BindFailure`（20 子例）：`status=400`、`code=40002`、`message == "参数不合法：" + bindmsg.FieldLabel(<Go 字段名>) + <tag 后缀>`（派生期望），断言不含 `err.Error()` 特征串；`instrument.go:283/546/877` 额外断言响应体不出现 Go 类型名/JSON 片段。
- `TestBindMigration2878_BusinessBranch`（6 子例 + 1 个 `F1_*` 子例）：6 子例的文案必须**逐字等于** §3 B3/B4/B6 登记的中文（`请填写物流单号`、`请填写发回物流单号`、`请填写记录内容`、`请选择维修师傅`、`请填写配置项`、`请至少填写记录内容、照片或视频之一`），码 `40002`，且不是 bindmsg 前缀；第 7 个子例驱动 `level_id` 缺失（合法 JSON）并断言 `40001` + `level_id is required` 保持（F1 不翻转）。D4 冻结的独立英文业务分支**不进本测试**（不在本单验收面）。
- `TestBindMigration2878_RegressionInstrumentCreate`：跑既有 `instrument_create_test.go` 的 `level_id` 用例（F1 保持）——用 `-run` 定向子集，不复制断言。

**B8 `scripts/verify-2878.sh`（新增）**：`r1`..`r6`，每子命令只跑本行证据、断言 token、`exit 0/1`；首行 provenance，末行 `RESULT: PASS`；`r4` 缺 `HANDWRITTEN_BIND_SITES=` → `PRECONDITION_FAIL` 非 0 并 FAIL。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 20 处站点绑定失败 → `400`+`40002`+`bindmsg`（含 4 处码翻转、3 处 `err.Error()` 去除） | 6 个 handler 文件 + `bind_migration_2878_test.go` | `POST /api/instruments`、`PUT /api/instruments/:id`、`PUT /api/instruments/batch/status`、`PUT /api/instruments/:id/sort`、`POST /api/instruments/batch-import`、`PUT /api/repair-requests/:id/tracking`、`POST /api/repair-requests/:id/records`、`POST /api/repair-requests/:id/transit-process`、`POST /api/repair-requests/:id/transit-relay`、`PUT /api/repair-requests/:id/return-shipping`、`POST /api/repair-requests/:id/requote`、`POST /api/repair/:id/reject`、`POST /api/repair/:id/reassign`、`POST /api/repair/:id/records`、`POST /api/repair-appeals`、`POST /api/repair-appeals/:id/review`、`POST /api/repair-appeals/:id/forward`、`PUT /api/config/repair/single`、`PUT /api/sites/:id/config/shipping-fee`、`PUT /api/config/repair/check-fee` | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIND_CASES=20`、`BIND_400=20`、`BIND_40002=20`、`BIND_MSG_FROM_BINDMSG=20`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=20` | R1 |
| R2 6 处登记的业务支返回 `40002` + 逐字中文可行动文案（5 处混合分支业务侧 + `repair_request.go` 438 之后的全空记录支）；`level_id` 业务断言保持 `40001`（F1）；D4 冻结的独立英文业务分支不在本单验收面 | `repair_request.go`、`repair.go`、`repair_config.go`、`instrument.go` + `bind_migration_2878_test.go` | `PUT /api/repair-requests/:id/tracking`、`PUT /api/repair-requests/:id/return-shipping`、`POST /api/repair-requests/:id/records`、`POST /api/repair/:id/reject`、`POST /api/repair/:id/reassign`、`PUT /api/config/repair/single`、`POST /api/instruments`（F1） | 修后 HEAD + 隔离 PG | Go handler（gin） | `BIZ_CASES=6`、`BIZ_40002=6`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=6`、`BIZ_MSG_EXACT=6`、`F1_LEVEL_ID_ASSERT_KEPT=1` | R2 |
| R3 既有 `instrument` 用例回归：`level_id` 业务断言保持 `40001` 不被翻转 | 既有乐器创建用例（文件不改）+ 修后 handler | `go test ./handlers -run '^TestCreateInstrument' -count=1` | 修后 HEAD + 隔离 PG | Go test | `REGRESSION_EXIT=0`、`F1_LEVEL_ID_ASSERT_KEPT=1`、`REGRESSION_FAILS=0` | R3 |
| R4 闸门：本单 6 文件 22 站点全 `OK`（含 2 基线），无 allowlist / 违规 | S1 闸门产物 + 6 个 handler 文件 | `bash scripts/scan-bind-code.sh --report` | 修后 HEAD | 仓库脚本 | `SCOPE_OK=22`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=20`、`PRECONDITION_FAIL=0` | R4 |
| R5 红绿实证：修前树必红、修后必绿 | 修前 base 树 + 新增测试文件 + S1 self-test | `bash scripts/verify-2878.sh r5` | 修前 base 树 / 修后 HEAD | Go test + 仓库脚本 | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | R5 |
| R6 编译冒烟 + ASCII 闸不回归 | 后端全包编译 + ASCII 闸 | `bash scripts/verify-2878.sh r6` | 修后 HEAD | Go 工具链 + 仓库脚本 | `BUILD_EXIT=0`、`ASCII_NEW=0`、`ASCII_SCAN_EXIT=0` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | `testfixtures.SetupTestDB` + 每子例：坏 JSON / 缺必填；`testutil.TestActor`（乐器族 `Role=ADMIN` + `instrument:create/update`；维修族 `repair_*` 角色；admin 族 `SysPerm=-1`） | `go test ./handlers -run '^TestBindMigration2878_BindFailure$' -count=1 -v` | `docs/evidence/2878/R1-bind-failures.txt` | `BIND_CASES=20`、`BIND_400=20`、`BIND_40002=20`、`BIND_MSG_FROM_BINDMSG=20`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=20`、`BIND_SUBTESTS_FAIL=0`、`RESULT: PASS` | 任一站仍 `40001`（`BIND_40002<20`）→ FAIL；message 含 `err.Error()` 原文（`invalid character` / `cannot unmarshal` / `Field validation`）→ FAIL；与 `FieldLabel` 派生值不符（自建文案表）→ FAIL |
| R2 | 同 R1 的 seed；输入为合法 JSON + 业务非法：①`PUT /api/repair-requests/:id/tracking` 缺 `tracking_number` ②`PUT /api/repair-requests/:id/return-shipping` 缺 `return_tracking_number` ③`POST /api/repair-requests/:id/records` 的 `comment`/`photos`/`video_url` 全空 ④`POST /api/repair/:id/reject` 缺 `comment` ⑤`POST /api/repair/:id/reassign` 缺 `worker_id` ⑥`PUT /api/config/repair/single` 缺 `key`；第 7 子例（F1）`POST /api/instruments` 合法 JSON 缺 `level_id`。`direction=xx` 归 R1/F3（绑定失败）、`ids=[]` 属 D4 冻结面，均不在此列 | `go test ./handlers -run '^TestBindMigration2878_BusinessBranch$' -count=1 -v` | `docs/evidence/2878/R2-business-branches.txt` | `BIZ_CASES=6`、`BIZ_40002=6`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=6`、`BIZ_MSG_EXACT=6`、`F1_LEVEL_ID_ASSERT_KEPT=1`、`RESULT: PASS` | 业务支被改成 bindmsg（`BIZ_BINDMSG_PREFIX>0`）→ FAIL；业务文案仍英文（`BIZ_CJK<6`）→ FAIL；文案与 §3 登记值不逐字相等（`BIZ_MSG_EXACT<6`）→ FAIL；`level_id` 业务断言被翻成 `40002`（`F1_LEVEL_ID_ASSERT_KEPT` 为 0）→ FAIL；把 D4 冻结的独立业务支文案改中文（说明越界）→ FAIL |
| R3 | 修后 HEAD + 既有 `instrument_create_test.go`（文件不改） | `go test ./handlers -run '^TestCreateInstrument' -count=1 -v` | `docs/evidence/2878/R3-instrument-regression.txt` | `REGRESSION_EXIT=0`、`F1_LEVEL_ID_ASSERT_KEPT=1`、`REGRESSION_FAILS=0`、`RESULT: PASS` | 既有 `level_id` 业务断言被判红（说明改了业务分支）→ FAIL；用例集合匹配 0 例 → FAIL（不得用 exit 0 冒充） |
| R4 | 修后 HEAD 的 6 个 handler 文件 + S1 的 anchors/baseline 文件 | `bash scripts/scan-bind-code.sh --report` | `docs/evidence/2878/R4-gate-report.txt` | `SCOPE_OK=22`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=20`、`PRECONDITION_FAIL=0`、`RESULT: PASS` | 站点未全 OK（`SCOPE_OK<22`）→ FAIL；`instrument_batch_import` 仍 `40001`（`SCOPE_VIOLATION>0`）→ FAIL；新增 allowlist → FAIL |
| R5 | base 树 = 修前 `origin/develop` commit 的 `git archive` + 仅拷入新测试文件；另跑 S1 `--self-test` | `bash scripts/verify-2878.sh r5` | `docs/evidence/2878/R5-red-green.txt` | `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0`、`RESULT: PASS` | base 树也绿 → FAIL；修后树红 → FAIL；闸门夹具判绿 → FAIL |
| R6 | 修后 HEAD + 隔离 PG | `bash scripts/verify-2878.sh r6` | `docs/evidence/2878/R6-build-ascii.txt` | `BUILD_EXIT=0`、`ASCII_NEW=0`、`ASCII_SCAN_EXIT=0`、`RESULT: PASS` | 编译失败 → FAIL；新增纯 ASCII 文案 → FAIL |

### Assertions（G0 通用口径）

- **headers**：每份 artifact 首行 `# build=<版本> # commit=<40 位 sha> # dirty=false`；`commit` 为本单 `fix(issue-2878)` 提交。
- **title/section order**：以 provenance 起、以 `RESULT: PASS|FAIL` 收；`*_EXIT` 在计数 token 之后。
- **ID set**：R1 的 20 个 `CASE_*`、R2 的 6 个 `BIZ_CASE_*` + 1 个 `F1_*` 与 §0 行 / §3 B1–B6 一一对应，不得合并/省略；`SCOPE_OK=22` 与 §0 的 22 行（20 改动 + 2 基线）一一对应。
- **language**：token 全大写英文；用户面只断言中文文案。
- **derived values**：`BIND_MSG_FROM_BINDMSG` 由 `FieldLabel` 派生；`DELTA_HANDWRITTEN_OK` 由 `--report` 与 baseline 实测差得出。
- **negative**：见各行 negative 列。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 `instrument_batch_import.go:444` 并入本单（范围 20 处） | Architect | 本计划接受即锁定 | 不并入则 S1 `--check` 永久红、S6 无法收口 → 阻塞全族 |
| D2 `instrument_create_test.go:405` 属业务分支，**保持 40001 + 原文案**，不翻转 | Architect | 本计划接受即锁定（F1 理由已附代码事实） | 若 `/work` 翻转该断言，等于把业务校验改成 `40002` → 审计 REJECT |
| D3 `instrument.go:1225` 判为绑定失败（`oneof`），目标 `40002`+`bindmsg` | Architect | 本计划接受即锁定 | 若按正文「业务枚举」假设保留英文文案 → 绑定失败留业务码/文案，闸门判 `HANDWRITTEN` 不过 |
| D4 5 处混合分支业务侧保留 `40002`、文案改中文；独立业务分支（如 `ids must not be empty`）不改 | Architect | 本计划接受即锁定 | 改独立业务分支=越界（属 #2778 类文案清理），会让 ASCII 基线与既有断言漂移 |
| D5 不修改 `backend/bindmsg/bindmsg.go`；称呼缺口归 Follow-up #2883 | Architect + Owner | 本计划接受即锁定（#2883 已扩充本族字段） | 顺手改共享称呼表 → 与 S3/S5 冲突 → REJECT |
| D6 全量 Go 回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | `#2450` OPEN 且含 `type:batch`（实测满足） | 看板关闭/换波时 `/work` 需重新绑定（`E_GATE_SCOPE_UNBOUND`） |
| D7（rev 2）R2 验收面收敛为 **6 个 `BIZ_CASE_*` + 1 个 `F1_*`**：只覆盖本单登记改中文的 6 处业务支（5 处混合分支业务侧 + `repair_request.go` 438 之后的全空记录支），并要求文案与 §3 逐字相等（`BIZ_MSG_EXACT=6`）；D4 冻结的独立英文业务分支**不进 R2**，也不得被改成中文 | Architect | 本计划接受即锁定（依据：`/work` Investigation Packet + 6 文件实测 CJK 业务支仅 6 处） | 若坚持旧口径（13 个业务支全部中文），与 D4/Out of Scope 互斥 → `/work` 必然 `plan_gap` 停放；若改为把冻结分支中文化（选项 2）则必须逐条写入 §3 并另立文案清理 Issue，本计划不授权 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2878 --summary-file tmp/pre-ready-2878-summary.md --changed-files tmp/pre-ready-2878-changed.txt --evidence-file docs/evidence/2878/evidence.json --report docs/evidence/2878/pre-ready-2878.json`
- 行级验证：`bash scripts/verify-2878.sh r1 r2 r3 r4 r5 r6`
- 编译冒烟：`go build ./...`
- 部署侧：无（后端 handler 分支 + 测试/脚本；不改 DB、不改契约文档）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2878.sh r1` | `docs/evidence/2878/R1-bind-failures.txt` | exit 0 且含 `BIND_CASES=20`、`BIND_400=20`、`BIND_40002=20`、`BIND_MSG_FROM_BINDMSG=20`、`BIND_ERRTEXT_LEAK=0`、`BIND_CJK=20`、`BIND_SUBTESTS_FAIL=0` | PASS（7 token） | 任一站仍 40001 / err 原文泄漏 / 自建文案 → FAIL | dev |
| R2 | `bash scripts/verify-2878.sh r2` | `docs/evidence/2878/R2-business-branches.txt` | exit 0 且含 `BIZ_CASES=6`、`BIZ_40002=6`、`BIZ_BINDMSG_PREFIX=0`、`BIZ_CJK=6`、`BIZ_MSG_EXACT=6`、`F1_LEVEL_ID_ASSERT_KEPT=1` | PASS（6 token） | 业务支改码或走 bindmsg / 文案非中文 / 文案与 §3 不逐字相等 / level_id 断言被翻 → FAIL | dev |
| R3 | `bash scripts/verify-2878.sh r3` | `docs/evidence/2878/R3-instrument-regression.txt` | exit 0 且含 `REGRESSION_EXIT=0`、`REGRESSION_FAILS=0`、`F1_LEVEL_ID_ASSERT_KEPT=1` | PASS（3 token） | 既有用例红 / 集合匹配 0 例 → FAIL | dev |
| R4 | `bash scripts/verify-2878.sh r4` | `docs/evidence/2878/R4-gate-report.txt` | exit 0 且含 `SCOPE_OK=22`、`SCOPE_VIOLATION=0`、`SCOPE_ALLOWLISTED=0`、`UNRESOLVED=0`、`ANCHOR_MISS=0`、`DELTA_HANDWRITTEN_OK=20`、`PRECONDITION_FAIL=0` | PASS（7 token） | 站点未全 OK / batch-import 仍 40001 / 新增 allowlist → FAIL | dev |
| R5 | `bash scripts/verify-2878.sh r5` | `docs/evidence/2878/R5-red-green.txt` | exit 0 且含 `RED_EXIT=1`、`RED_DECISIVE=1`、`GREEN_EXIT=0`、`SELF_TEST_HANDWRITTEN_RED=1`、`SELFTEST_EXIT=0` | PASS（5 token） | base 树也绿 / 修后树红 / 夹具判绿 → FAIL | dev |
| R6 | `bash scripts/verify-2878.sh r6` | `docs/evidence/2878/R6-build-ascii.txt` | exit 0 且含 `BUILD_EXIT=0`、`ASCII_NEW=0`、`ASCII_SCAN_EXIT=0` | PASS（3 token） | 编译失败 / ASCII 新增 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/instrument.go`
- `backend/handlers/instrument_batch_import.go`
- `backend/handlers/repair_request.go`
- `backend/handlers/repair.go`
- `backend/handlers/repair_admin.go`
- `backend/handlers/repair_config.go`
- `backend/handlers/bind_migration_2878_test.go`
- `scripts/verify-2878.sh`
- `docs/evidence/2878/plan.md`
- `docs/evidence/2878/R1-bind-failures.txt`
- `docs/evidence/2878/R2-business-branches.txt`
- `docs/evidence/2878/R3-instrument-regression.txt`
- `docs/evidence/2878/R4-gate-report.txt`
- `docs/evidence/2878/R5-red-green.txt`
- `docs/evidence/2878/R6-build-ascii.txt`
- `docs/evidence/2878/evidence.json`
- `docs/evidence/2878/pre-ready-2878.json`

### Workload

- Size: M
- Basis: 6 个 handler 文件 / 20 处站点（15 纯绑定 + 5 混合）+ 1 个样板测试文件（~27 子例：20 绑定失败 + 6 业务支 + 1 F1）+ 1 个证据执行器 + 6 份证据产物；含 1 处范围并入（batch-import 码翻转），无 migration、无契约文档改动
- Confidence: high（20 处已逐条读代码判定；既有断言核对已实测，无翻转需求）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2878/R1-bind-failures.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2878/R2-business-branches.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2878/R3-instrument-regression.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2878/R4-gate-report.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2878/R5-red-green.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2878/R6-build-ascii.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## 前置条件（开工自检）

S1（#2877）必须已在分支基线落地：`bash scripts/scan-bind-code.sh --report` 输出含 `HANDWRITTEN_BIND_SITES=`。缺失 → `/work` 以 `root_cause: dependency_blocked` 停放，禁止自造指标或改闸口。

## Dependencies

- #2877

## Out of Scope

- **不改 `backend/bindmsg/bindmsg.go`**（称呼表唯一 owner；缺口见 Follow-up #2883）。
- **不做 S3/S4/S5 的文件**（`user*.go` 身份族、`member_invite*`/`staff_invite`、`transit_*`/`order.go`/`user_rental.go`/`auth.go`/`wechat_bind.go`/`assessment.go`/`settings.go`/`public.go` 等）。
- **不改 `repair_service.go`**（属 S5 #2881）。
- **不清理本单文件内非站点的独立英文业务文案**（如 `instrument.go` 的 `ids must not be empty`、`already first / already last`）：属 #2778 类的存量文案清理，不在本单扩围；本单只保证 ASCII 闸 `NEW=0`。这些冻结分支**不进 R2 验收面**（D7），其「未被改动」由 R4 闸门（站点清单不变）+ diff 核对承担。
- **不改 `docs/spec/api/api.md`**（例外段/§14.4/§5.5.1 归 #2882）。
- **不新增 allowlist 豁免**；**不新增 CI/hook 挂载**。
- **不跑全量 `go test ./...`**（#2651 批次 gate 承担，见 Gate Scope）。



*Model: DeepSeek V4.1 Flash 1017*


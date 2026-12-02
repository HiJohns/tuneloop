## Accepted Plan — #2769 绑定失败业务码收敛为 40002（含契约判定结论 + 防漂移机器闸）

### 0. 契约判定结论（先回答 Issue 的「待确认口径」）

**属于缺陷（Issue 选项 2），不是设计。** 依据与反证：

| 证据 | 内容 |
|------|------|
| 既有书面契约 | `docs/spec/api/api.md` §1.3（#2603）：「绑定失败沿用原 `code`（`40002`，`instrument` 状态更新分支为 `40001`）与 HTTP 400」 |
| 错误码定义 | 同文件 §14.4：`40002` = 参数错误；`40001` = 通用错误；`40000` **未定义**（前端码表里却有它） |
| 现状分布（实测） | `bindmsg.Message*` 出口共 **92** 处：`40002` 59 处、`40001` 25 处、`40000` 8 处；非 40002 的 **33 处分布在 15 个文件**，且**无业务规律**——同域混用（`lease.go` 4×40000 / `user_staff.go` 5×40001 / `merchant_member.go` 3×40001 / `instrument.go` 1×40001 等），既不是「解析失败 vs 校验失败」也不是「商户域 vs 平台域」的划分 |
| 反证「属于设计」 | 若按业务域区分，则 `POST /categories`（40001）与 `PUT /admin/gift-policies`（40002，业务校验）同属「参数/校验」却不同码；且 §14.4 没有为 40000 定义任何语义 → 无法写成可执行口径 |

**结论**：把 92 个 `bindmsg` 出口统一为 `40002`（含 `UpdateInstrumentStatus` 例外），并新增机器闸防止再漂移；**不改文案**（文案归 #2771/#2778），**不改非 `bindmsg` 的绑定分支**（Out of Scope）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已实测，`develop`） |
|----|--------------------------|
| 绑定失败出口 | `backend/handlers/*.go`（非测试）中 `bindmsg.Message(`、`bindmsg.MessageScoped(` 共 **92** 处 |
| 码值分布 | `40002` 59 / `40001` 25 / `40000` 8 |
| 需收敛的 33 处（文件:行 函数 现值） | `api.go:867 CreateCategory 40001`、`api.go:934 UpdateCategory 40001`、`api.go:1066 UpdateCategorySort 40001`、`confirmation_session.go:70 Create 40001`、`face_verify.go:47 Token 40001`、`face_verify.go:106 Result 40001`、`iam_orphan.go:213 Purge 40001`、`instrument.go:960 UpdateInstrumentStatus 40001`、`lease.go:130 CreateLease 40000`、`lease.go:189 UpdateLease 40000`、`lease.go:345 CreateDeposit 40000`、`lease.go:401 UpdateDeposit 40000`、`merchant.go:201 CreateMerchant 40001`、`merchant.go:685 UpdateSelfMerchant 40001`、`merchant.go:765 UpdateMerchant 40001`、`merchant_member.go:148 AddMember 40001`、`merchant_member.go:484 UpdateMemberRole 40001`、`merchant_member.go:971 TransferOwnership 40001`、`permission_manage.go:120 SetUserPermissions 40000`、`permission_manage.go:169 SetUserRole 40000`、`pricing.go:122 UpdateMerchantPricingConfig 40001`、`pricing.go:257 BatchSetInstrumentPricing 40001`、`role_manage.go:126 CreateRole 40000`、`role_manage.go:177 UpdateRole 40000`、`setup.go:65 InitializeSystem 40001`、`site_member.go:91 AddMember 40001`、`site_member.go:181 UpdateMemberRole 40001`、`transit_site_admin.go:430 AddTransitSiteMember 40001`、`user_staff.go:208 CreateUser 40001`、`user_staff.go:1348 UpdateUser 40001`、`user_staff.go:1878 UpdateCurrentUser 40001`、`user_staff.go:2518 WxBindCurrentUser 40001`、`user_staff.go:2579 WxMergeCurrentUser 40001` |
| 既有断言固化点 | `bind_error_2603_test.go`（1 行非 40002）、`bind_error_2604_test.go`（9 行）、`bind_error_2605_test.go`（22 行）→ 共 **32 行**表的 `code` 字段需翻转；三张表同时断言 HTTP/文案/ASCII，翻转码不弱化其它断言 |
| 前端影响 | `frontend-pc/src/utils/formConflict.js` 的 `BUSINESS_CORRECTABLE_CODES` **已含 40002** → 这些表单失败从 toast 变为「表单内常驻提示」；`40000`/`40001` 在 PC/mobile `ERROR_CODE_MAP` 中映射同一中文「请求参数有误，请检查后重试」，不会出现空文案 |
| 非 bindmsg 绑定分支 | 如 `instrument.go:283-289`（`CreateInstrument`）仍返回 `err.Error()` + 40001，**不在本单**（#2778 存量文案/码收敛批次） |
| 文档同步面 | `docs/spec/api/api.md`：§1.3 例外句、§14.4 码表、以及**逐端点绑定失败码声明**（如 §1.5 附近 `40001` 示例 `:1795-1796`）；业务校验的 40001（如 `:987`、`:3923`）**保持不动** |
| 输入损坏拒绝 | 扫描器夹具（含一条 40001 的假绑定出口）必须被判红；扫描器无法定位码值 → exit 2（不静默通过） |
| 重命令 | `go test ./handlers` 与 `go build ./...` 经 `scripts/heavy-run.sh`（#2651） |

### 2. 语义变更：被翻转的既有断言（强制清单）

| 位置 | 旧期望 | 新期望 | 理由 |
|------|--------|--------|------|
| 33 处 `bindmsg` 出口（§1 清单） | `40000` 或 `40001` | `40002` | §1.3 + §14.4 唯一口径；失败分类 = 参数错误 |
| `bind_error_2603_test.go`（1 行，`UpdateInstrumentStatus`） | `code: 40001` | `code: 40002` | 例外取消（D2） |
| `bind_error_2604_test.go`（9 行：confirmation/faceverify/permission/role/pricing） | `40000`/`40001` | `40002` | 同上 |
| `bind_error_2605_test.go`（22 行） | `40000`/`40001` | `40002` | 同上 |
| `docs/spec/api/api.md` §1.3 | 「绑定失败沿用原 code（40002，instrument 状态更新分支为 40001）」 | 「绑定失败**一律** `400` + `40002`（无例外）；`40001` 仅用于非绑定业务校验」 | 例外取消后必须同步，否则文档与实现再冲突 |
| `docs/spec/api/api.md` §14.4 | `40001` 通用错误 / `40002` 参数错误；`40000` 缺失 | 增注：`40000` 为历史码（仅存量非绑定分支；新增代码禁用）；`40002` 明确覆盖「请求体绑定失败」 | 让码表可被验收直接引用 |
| 前端 `BUSINESS_CORRECTABLE_CODES` | 已含 40002 | **不变**（不需改动；行为变化只在展示形态） | 后端码收敛后自动落到既有 rubric |

**合计翻转：33 处生产码 + 32 行测试表 + 2 处文档段落**；除码值外不弱化任何断言（HTTP/文案/ASCII 断言保持）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §1.3「请求体绑定失败（#2603）」 | 写「绑定失败沿用原 code（40002，instrument 分支 40001）」 | 改为「绑定失败一律 `400 / 40002`（无例外）」；并写明 `40001` 只用于非绑定业务校验、`40000` 为历史码 | 例外取消 + 消除「同域多码」歧义，是本单判定的落地 |
| `docs/spec/api/api.md` §14.4 错误码定义 | `40000` 未登记；`40002` 未覆盖「绑定失败」语义 | `40000` 增行：请求参数/上下文不满足（**历史码**，仅存量非绑定分支，新增代码禁用）；`40002` 补充「含请求体绑定失败」 | 码表是验收引用源，缺行会让「哪个码对」再次分歧 |
| `docs/spec/api/api.md` 逐端点绑定失败声明（如 §1.5 `:1795-1796`） | 示例中直接写 `40001` + `err.Error()` | 仅把**绑定失败**的码改为 `40002`（文案部分不在本单，保留原样并标注归属 #2778） | 端点级声明与全局口径必须一致 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 生产码收敛（33 处，机械改动）

对 §1 清单的每一处，把同一 `c.JSON(...gin.H{...})` 里的 `"code": 40000|40001` 改为 `40002`；HTTP 状态（`400`）与 `message`（`bindmsg.Message*`）不动。

### 3.2 测试表翻转（32 行）

`bind_error_2603/2604/2605` 三张表的 `code` 字段：非 40002 → 40002；`wantMsg`/HTTP/ASCII 断言保持不变；汇总行若打印「码值分布」同步更新。

### 3.3 防漂移机器闸 `scripts/scan-bind-code.sh`

```
bash scripts/scan-bind-code.sh --check           # 全部 bindmsg 出口必须是 40002；违规 → exit 1
bash scripts/scan-bind-code.sh --report          # BIND_SITES / CODE_40002 / CODE_OTHER + 违规清单
bash scripts/scan-bind-code.sh --self-test       # 夹具：一条 40001 假出口必须判红；干净夹具放行
```

- 解析方式：以 `bindmsg.Message(` / `bindmsg.MessageScoped(` 为锚点，向上/向下 400 字符窗口内取最近 `"code": N`；取不到 → `UNRESOLVED` 并 exit 2。
- 输出示例：`VIOLATION: backend/handlers/lease.go:130 code=40000 CreateLease`。
- **验证**：R1 + R2（自测）。

### 3.4 文档

见 Core Update。逐端点扫描规则：`grep -n "40001" docs/spec/api/api.md` → 命中行若描述**请求体绑定失败**改 40002；若为业务校验/非绑定参数缺失保持 40001（并在交付说明中列出「保持」清单）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 92 个绑定出口全部 40002 | `backend/handlers/api.go` 等 15 个文件 | `bash scripts/verify-2769.sh r1` | 修后工作树 + 扫描器 | 后端 | `BIND_SITES=92`、`CODE_40002=92`、`CODE_OTHER=0`、`UNRESOLVED=0`、`SCAN_EXIT=0` | R1 |
| R2 三张绑定文案/码表全绿（32 行翻转） | `backend/handlers/bind_error_2603_test.go`、`bind_error_2604_test.go`、`bind_error_2605_test.go` | `bash scripts/verify-2769.sh r2`（内部 `go test ./handlers -run '^TestBindErrorMessages260[345]$'`） | 三张表全部用例 | 后端 | `GO_TEST_EXIT=0`、`TABLE_2603_PASS=1`、`TABLE_2604_PASS=1`、`TABLE_2605_PASS=1`、`ROWS_40002_ONLY=1`、`MSG_ASSERTS_KEPT=1` | R2 |
| R3 Issue 表 5 个端点端到端码值 | `backend/handlers/lease.go`、`api.go`、`merchant.go`、`gift_policies.go` | `bash scripts/verify-2769.sh r3` | 真实 handler 驱动（类型错误体 / 业务校验越界） | 后端 | `LEASE_CODE=40002`、`DEPOSIT_CODE=40002`、`CATEGORY_CODE=40002`、`MERCHANT_CODE=40002`、`GIFT_VALIDATION_CODE=40002`、`HTTP_ALL_400=1`、`MSG_UNCHANGED=1` | R3 |
| R4 编译 / gofmt / 编译冒烟 | 15 个生产文件 + 3 个测试文件 | `bash scripts/verify-2769.sh r4` | 修后工作树（重命令经 `scripts/heavy-run.sh`） | 后端 | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | R4 |
| R5 文档口径（无例外 + 码表补行） | `docs/spec/api/api.md` | `bash scripts/verify-2769.sh r5` | 修后文档 | 文档 | `API_BIND_RULE_NO_EXCEPTION=1`、`API_40002_DEF=1`、`API_40000_LEGACY=1`、`API_ENDPOINT_BIND_CODES=1` | R5 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 修后 `backend/handlers/*.go`（92 个 `bindmsg` 出口） | `scripts/scan-bind-code.sh --report` | `docs/evidence/2769/R1-bind-codes.txt` | 首行 provenance；`BIND_SITES=92`、`CODE_40002=92`、`CODE_OTHER=0`、`UNRESOLVED=0`、`SCAN_EXIT=0`；逐条打印 `OK: <file>:<line> <func> 40002` | 任一出口仍为 40000/40001（`CODE_OTHER>0`）、锚点解析失败（`UNRESOLVED>0`）、扫描器把 40002 判成违规 → FAIL |
| R2 | 三张表全部用例 | `go test ./handlers -run '^TestBindErrorMessages260[345]$'` | `docs/evidence/2769/R2-bind-tables.txt` | `GO_TEST_EXIT=0`；三表各自 PASS；`ROWS_40002_ONLY=1`（表中不再出现 40000/40001 绑定行）；`MSG_ASSERTS_KEPT=1`（`wantMsg` 行数未减少） | 任一表 FAIL、表内仍有 40000/40001 行、或为过关删除了文案断言 → FAIL |
| R3 | Issue 表五组请求：`monthly_rent:"abc"`、`deposit_amount:"abc"`、`name:123`（categories）、`name:123`（merchants）、`pay_ratio:1.1` | `lease.CreateLease` / `lease.CreateDeposit` / `api.CreateCategory` / `merchant.CreateMerchant` / `gift_policies.UpdateGiftPolicy` | `docs/evidence/2769/R3-endpoints.txt` | 5 个 `*_CODE` token 全为 `40002`；`HTTP_ALL_400=1`；`MSG_UNCHANGED=1`（message 与修前逐字一致） | 任一端点仍返回 40000/40001、HTTP 变化、或文案被改（越界到 #2771 范围）→ FAIL |
| R4 | 修后工作树（15 生产文件 + 3 测试文件） | `bash scripts/verify-2769.sh r4` | `docs/evidence/2769/R4-build.txt` | `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | 编译失败 / gofmt 差异 / 冒烟非 0 → FAIL |
| R5 | 修后 `docs/spec/api/api.md` | `bash scripts/verify-2769.sh r5` | `docs/evidence/2769/R5-docs.txt` | 4 个文档 token 为 1；§1.3 段落不再含「instrument 状态更新分支为 40001」 | 文档仍写例外、§14.4 未补 40000、端点示例仍 40001 → FAIL |

### Assertions（G0 通用口径）

- **headers**：5 份 artifact 首行 `# build=1.0.<短码> # commit=<40 位> # dirty=false`；`commit` = 本单 `fix(issue-2769)` 提交；`evidence.json` 三者一致（P14）。
- **title/section order**：R1 段序 `SUMMARY` → 逐条 `OK:`/`VIOLATION:`；R3 段序按 Issue 表顺序（lease/deposit/category/merchant/gift）。
- **row count**：R1 明细行 = 92；R2 `ROWS_40002_ONLY=1` 且表行总数不变（32 行翻转而非删除）。
- **ID set**：R1 的 92 条文件:行集合必须覆盖 §1 清单的 33 条（`CHECKLIST_COVERED=33`）。
- **language**：token 名全大写英文；本单**不改**任何 message 文案（`MSG_UNCHANGED=1`）。
- **derived values**：`CODE_OTHER` 由锚点解析统计，不由断言文本推断。
- **negative**：见 G0 各行 negative 列。

## Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 同一类绑定失败三种码 | 各 handler 手写 `"code"` | 没有「绑定出口码值」的单一约束 | 三张表只断言「当前值」，把漂移固化成契约 | 92 个出口 | handler 码值 + 闸 | 修前 `CODE_OTHER` 为 33 → 修后 0 | R1 常驻 |
| 测试表把漂移当契约 | #2605 明确「码不统一」 | 验收口径未与 §1.3 对齐 | 表内 `code` 字段逐端点硬编码 | 3 张表 32 行 | 测试表 | `ROWS_40002_ONLY=1` | R2 |
| 文档写「沿用原码」造成歧义 | 例外句（instrument） | 例外未说明边界 | 无 | §1.3 / 端点示例 | 文档 | `API_BIND_RULE_NO_EXCEPTION=1` | R5 |
| `40000` 未定义却被使用 | 历史码 | 码表缺行 | 无 | 8 处绑定 + 26 处非绑定 | 文档 | `API_40000_LEGACY=1` | R5 |
| 前端展示形态变化未评估 | 40002 命中 rubric | 未核对 `BUSINESS_CORRECTABLE_CODES` | 无 | 30+ 表单 | 前置核对（§1） | 前端零改动，行为变化写入 D4 | D4 |
| 非 bindmsg 绑定分支漏网 | `CreateInstrument` 手写 `err.Error()` | 未迁移到 bindmsg | 无 | 其它手写绑定分支 | Out of Scope（#2778） | 不适用 | 扫描器只覆盖 bindmsg 出口（已声明） |
| 码值改动破坏其它测试 | 40001 被多处断言 | 断言分散 | 无 | `error_message_2639`/`instrument_create` 等 | 只翻绑定分支 | R2/R4 全绿 | R4 编译冒烟 |
| 未来新增绑定出口用错码 | 新 handler | 无闸 | 无 | 全部 | 扫描器 | `SCAN_EXIT=0` | R1 |

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 判定：**属于缺陷**（统一 40002），依据 api.md §1.3 + §14.4；不采用「按域分包」口径 | Architect | 本计划接受即锁定 | 若 Owner 选择「按域分包」，必须给出可执行域表并改 §1.3/§14.4 → 回 Architect（本单实施内容作废） |
| D2 取消 `instrument` 状态更新例外（该分支也改 40002） | Architect | 本计划接受即锁定 | 保留例外会让「绑定失败 = 40002」不再是全局不变量，扫描器只能加白名单 |
| D3 只改 `bindmsg` 出口的码；**不改**文案、不改 HTTP 状态、不改非绑定业务校验码 | Architect | 本计划接受即锁定 | 文案属 #2771/#2778；混改会让本单变成两个验收面 |
| D4 前端零改动：40002 已在 `BUSINESS_CORRECTABLE_CODES`（展示从 toast → 表单内常驻提示），属期望的收敛结果 | Architect | 本计划接受即锁定 | 若某个页面不希望内联提示，需单页例外（另立），不在本单加特判 |
| D5 非 `bindmsg` 的绑定失败分支（如 `CreateInstrument` 直接返回 `err.Error()`）不在本单 | Architect | 本计划接受即锁定（归 #2778） | 纳入本单会把「文案迁移」与「码收敛」耦合，两个验收面互相阻塞 |
| D6 扫描器以 400 字符窗口锚定 `"code"`：取不到 → `UNRESOLVED` exit 2（不静默通过） | Architect | 本计划接受即锁定 | 静默跳过会让不变量形同虚设 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450；本单本地跑定向测试 + 编译冒烟 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`） | 若看板关闭/换波，`/work` 重新绑定后再跑 gate |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2769 --summary-file tmp/pre-ready-2769-summary.md --changed-files tmp/pre-ready-2769-changed.txt --evidence-file docs/evidence/2769/evidence.json --report docs/evidence/2769/pre-ready-2769.json`
- 行级验证：`bash scripts/verify-2769.sh r1 r2 r3 r4 r5`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单本地跑 `go build ./...` + 三张定向表 + 编译冒烟。
- 部署侧：合入后预生产用 Issue 表的 5 条 curl 复验码值（AI 无预生产账号，归部署侧回评）。

## Out of Scope

- **非 `bindmsg` 的绑定失败分支**（手写文案/`err.Error()`，如 `instrument.go:283` 的 `CreateInstrument`）：归 **#2778**（存量文案与码收敛批次）。
- **非绑定的 40000 / 40001 业务分支**（约 130 处，如「id 缺失」「guests get 40001」）：本单不动；`40000` 仅登记为历史码。
- 前端 `ERROR_CODE_MAP` / `BUSINESS_CORRECTABLE_CODES` 调整：不需要（D4）。
- #2636 / #2637 / #2638 / #2640 的验收脚本重跑：属部署侧/验收侧，按本单后的码值复验（不修改那些单据）。
- `wire` 之外的其它错误码体系（401/403/409/5xx）不涉及。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2769.sh r1` | `docs/evidence/2769/R1-bind-codes.txt` | exit 0 且含 `BIND_SITES=92`、`CODE_40002=92`、`CODE_OTHER=0`、`UNRESOLVED=0`、`SCAN_EXIT=0`、`CHECKLIST_COVERED=33` | PASS（6 项 token 全为期望值） | 任一出口非 40002、锚点解析失败、清单未覆盖 → FAIL | dev |
| R2 | `bash scripts/verify-2769.sh r2` | `docs/evidence/2769/R2-bind-tables.txt` | exit 0 且含 `GO_TEST_EXIT=0`、`TABLE_2603_PASS=1`、`TABLE_2604_PASS=1`、`TABLE_2605_PASS=1`、`ROWS_40002_ONLY=1`、`MSG_ASSERTS_KEPT=1` | PASS（6 项 token 全为期望值） | 任一表失败、表内仍有 40000/40001、删除文案断言 → FAIL | dev |
| R3 | `bash scripts/verify-2769.sh r3` | `docs/evidence/2769/R3-endpoints.txt` | exit 0 且含 `LEASE_CODE=40002`、`DEPOSIT_CODE=40002`、`CATEGORY_CODE=40002`、`MERCHANT_CODE=40002`、`GIFT_VALIDATION_CODE=40002`、`HTTP_ALL_400=1`、`MSG_UNCHANGED=1` | PASS（7 项 token 全为期望值） | 端点仍返回旧码、HTTP 变化、文案被改 → FAIL | dev |
| R4 | `bash scripts/verify-2769.sh r4` | `docs/evidence/2769/R4-build.txt` | exit 0 且含 `BUILD_EXIT=0`、`GOFMT_DIFF=0`、`COMPILE_SMOKE_EXIT=0` | PASS（3 项 token 全为期望值） | 编译失败 / gofmt 差异 / 冒烟非 0 → FAIL | dev |
| R5 | `bash scripts/verify-2769.sh r5` | `docs/evidence/2769/R5-docs.txt` | exit 0 且含 `API_BIND_RULE_NO_EXCEPTION=1`、`API_40002_DEF=1`、`API_40000_LEGACY=1`、`API_ENDPOINT_BIND_CODES=1` | PASS（4 项 token 全为期望值） | 文档仍写例外、码表缺 40000、端点示例仍 40001 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/api.go`
- `backend/handlers/confirmation_session.go`
- `backend/handlers/face_verify.go`
- `backend/handlers/iam_orphan.go`
- `backend/handlers/instrument.go`
- `backend/handlers/lease.go`
- `backend/handlers/merchant.go`
- `backend/handlers/merchant_member.go`
- `backend/handlers/permission_manage.go`
- `backend/handlers/pricing.go`
- `backend/handlers/role_manage.go`
- `backend/handlers/setup.go`
- `backend/handlers/site_member.go`
- `backend/handlers/transit_site_admin.go`
- `backend/handlers/user_staff.go`
- `backend/handlers/bind_error_2603_test.go`
- `backend/handlers/bind_error_2604_test.go`
- `backend/handlers/bind_error_2605_test.go`
- `backend/handlers/gift_policies.go`（只读：R3 业务校验码 40002 核对）
- `scripts/scan-bind-code.sh`
- `scripts/verify-2769.sh`
- `docs/spec/api/api.md`
- `docs/evidence/2769/plan.md`
- `docs/evidence/2769/R1-bind-codes.txt`
- `docs/evidence/2769/R2-bind-tables.txt`
- `docs/evidence/2769/R3-endpoints.txt`
- `docs/evidence/2769/R4-build.txt`
- `docs/evidence/2769/R5-docs.txt`
- `docs/evidence/2769/evidence.json`
- `docs/evidence/2769/pre-ready-2769.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 扫描器对 92 个出口的静态+锚点解析（exit code） |
| R2 | runtime | Go 定向测试（三张表，真实 handler） |
| R3 | runtime | Go 定向测试（5 个端点端到端码值） |
| R4 | runtime | `go build` / gofmt / 编译冒烟 |
| R5 | static | 文档 token |

### Workload

- Size: M
- Basis: 15 个生产文件（33 处码值，机械改动）+ 3 个测试文件（32 行表）+ 1 个扫描器 + 1 个证据执行器 + 1 份核心文档（§1.3/§14.4/端点示例）+ 5 份证据产物 + evidence.json；无 migration、无 API 结构变更、无前端改动
- Confidence: high（出口与码值已逐条枚举；前端 rubric 已含 40002；翻转点可被扫描器与三张表双重验证）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2769/R1-bind-codes.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2769/R2-bind-tables.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2769/R3-endpoints.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2769/R4-build.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2769/R5-docs.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1017*


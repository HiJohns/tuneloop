## Accepted Plan (Rev 2)

Issue: #3662 — [Enhancement][维修服务] 加价表单拆分「加工时费」与「物料费」（并核对 1.0.139 加价类型提交报错版本）
Checks-Index: v1

Tags: enhancement, code:go, code:js, doc, db-migration

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:M" --files "backend/handlers/repair_service.go,backend/models/models.go,database/migrations/,frontend-mobile/src/components/RepairServiceAdjustForm.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/pages/MyRepairs.jsx,docs/spec/api/api.md,docs/cases/repair-service.md" --list`
> → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` 为流程/规模标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=enum-validation.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `go build/test`、`npm`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> **Rev 2 来源（Round 1 审计回补）**：Issue #3662 当前为 `accepted + needMore`（Escalation Packet，comment #4，2026-12-19T13:24:57Z），审计 Round 1 REJECT 的阻断项为：① `frontend-mobile/src/pages/MyRepairs.jsx:207-210` 的顾客「我的维修服务」`adjust_pending` 待补差价仍用旧公式 `(adjusted_quote_cents || 0) - (quote_repair_cents || 0)`，拆分加价记录在 `quote_material_cents > 0` 时高估待补差价，与后端 `repairServicePaymentAmount` / `RepairServiceDetail.jsx` 不一致；② `backend/database/db_artifacts_3662_test.go:32-39` 的负例未驱动真实缺失检测路径、无红绿可证伪性。Rev 2 不改变 D1–D8 的业务口径，仅按 escalation 的 `plan_delta` 补充 MyRepairs 同源补差收敛、共享纯函数 helper、R2 可证伪负例与 R2/R3/R4/R6 证据断言；允许 `/work` 在同一修复轮修复两项并刷新证据。

> 核心文档一致性：已读 `AGENTS.md` `## Core Documents` 及 `docs/cases/repair-service.md`（RS-06/RS-08/RS-11/RS-12/RS-API）、`docs/spec/api/api.md` §7.15.3/§7.15.5/§7.15.9/§7.15.10、`docs/spec/ui/ui.md` §3.25。Rev 1 已在 `issue-3662` 分支完成三份核心文档的目标口径更新（`target_semantics`：拆分「新工时费」+「新物料费」、按新总价补差/结算）。Rev 2 仅补充 `docs/cases/repair-service.md` RS-12 顾客「我的维修服务」列表条目：明确列表待补差价与详情/后端同口径（拆分记录 = 新总价 −（原修理费+原物料费）；历史记录 = 新修理费总价 − 原修理费），不允许列表沿用旧公式；任务 body 未含 `## Core Update` / `## 核心修改` 章节，仍按 `[Core Update Required]` 处理；不改 `docs/topics/iam/iam.md`（symlink）与 `docs/cases/h5-weapp-differences.md`（两端共用同一 `.jsx`，无新增可接受差异）。

## 0. 现状与真值核对（只读，baseline `origin/develop`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 当前加价共享表单只有「加价类型 + 说明 + 新修理费总价」输入，无工时费/物料费拆分；提交 `{new_quote_cents, adjust_type, adjust_note, incurred_cents?}` | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:30-108` | Issue 第 2 点直接现象 |
| F2 | 后端 `Adjust` 请求体仅 `NewQuoteCents` + `IncurredCents` + `AdjustType` + `AdjustNote`；写库仅 `adjusted_quote_cents`（新总价）、`incurred_repair_cents`、`adjust_type`、`adjust_note` | `backend/handlers/repair_service.go:1429-1568`；`backend/models/models.go:708-718` | 无 `adjust_labor_cents` / `adjust_material_cents` 字段与列 |
| F3 | 当前补差 `repairServicePaymentAmount` 在 `adjust_pending` 时固定为 `adjusted_quote_cents − quote_repair_cents`（不含 `quote_material_cents`）；结算 `repairServiceActualCents = repairServiceRepairOnly + quote_material_cents + legsTotal`；`repairServiceRepairOnly` 四分支（optional declined→原修理费、mandatory/历史 declined→incurred、accepted→adjusted、兜底 quote_repair） | `backend/handlers/repair_service.go:59-128` | 拆分后必须避免「新总价含物料费」与「再加原物料费」双重计入 |
| F4 | 详情费用区展示 `修理费`/`物料费`/`物流费预估` 与 `加价后修理费`；加价响应卡展示 `新修理费总价` 与 `继续需补差价`（`adjustDiff = adjusted_quote_cents − quote_repair_cents`）；工作台 `TechRepairSections.jsx:311-331` 复用共享表单 | `frontend-mobile/src/pages/RepairServiceDetail.jsx:470-560,724-780`；`frontend-mobile/src/components/TechRepairSections.jsx:311-331` | 拆分后用户需看到工时费/物料费构成与新总价；历史单保留旧展示 |
| F5 | 模型已有 `QuoteRepairCents` / `QuoteMaterialCents` / `QuoteLogisticsCents`；加价字段只有 `AdjustedQuoteCents` / `IncurredRepairCents` / `AdjustType` / `AdjustNote` | `backend/models/models.go:706-717` | 需新增两列并对称迁移 |
| F6 | 最新迁移版本 `20261218002`；`defaultMigrationArtifacts` 已登记 `20261218001 repair_requests.adjust_type/adjust_note`；新列必须同步 up/down + 工件登记（否则 #1986 启动校验缺失 FATAL） | `backend/database/migrations/20261218001_repair_service_adjust_type_3622.up.sql`、`.down.sql`；`backend/database/db.go:520-521` | 新版本取 `20261219001`，先确认未被占用 |
| F7 | 1.0.139（commit `002ef21c3`）`VERSION=1.0.139`，其 `RepairServiceAdjustForm.jsx:62` 已发送 `adjust_type` / `adjust_note` / `new_quote_cents` | `git show 002ef21c3:VERSION`；`git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx` | Issue 第 1 点「旧版报错」核对：1.0.139 源码已带 `adjust_type`；若真机仍报缺类型，属旧客户端/缓存（部署侧人工复核，不改代码） |
| F8 | 既有后端测试 `repair_service_adjust_3622_test.go` 使用旧双字段 payload（无 split 字段）验证 #3622；既有前端 `repair-service-adjust-3622.test.jsx` 依赖旧表单输入 `如 300` 与 payload `new_quote_cents` | `backend/handlers/repair_service_adjust_3622_test.go:52-440`；`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`；`backend/handlers/repair_service_test.go:268-350` | 后端旧 payload 必须继续兼容；前端旧表单断言必须随拆分同步翻转 |
| F9 | 文档现状（Rev 1 已在 `origin/issue-3662` 更新）：`docs/cases/repair-service.md` 已写拆分加价补差/结算公式；`docs/spec/api/api.md` 已移除旧「不参与加价补差」并写入拆分字段；`docs/spec/ui/ui.md` 已写拆分表单/详情标签；但 RS-12 列表条目（约 L268）未显式写明「我的维修服务」列表待补差价与详情/后端同口径 | `git show origin/issue-3662:docs/cases/repair-service.md`（L161-171,240,257-268） | Rev 2 仅补列表同口径一句并由 R6 断言 |
| F10 | Round 1 审计 Bug 1：顾客「我的维修服务」`adjust_pending` 待补差价仍用旧公式 `(s.adjusted_quote_cents || 0) - (s.quote_repair_cents || 0)`；拆分夹具（quote_repair=20000, quote_material=5000, labor=25000, material=10000, adjusted=35000）显示 ¥150.00 而非正确 ¥100.00 | `git show origin/issue-3662:frontend-mobile/src/pages/MyRepairs.jsx` L203-216（`svcTodo` L207-210） | Rev 2 新增 `frontend-mobile/src/utils/repairService.js` 共享 `adjustPendingDiff(rr)` 并让 `MyRepairs.jsx` 与 `RepairServiceDetail.jsx` 同源消费；`MyRepairs.jsx` 加入 Files 与 R3/R4 断言 |
| F11 | Round 1 审计 Bug 2（测试保真）：`TestMigrationArtifacts3662DetectsMissing` 只遍历 `defaultMigrationArtifacts` 断言合成列不存在（未调用 `verifyArtifacts`，未驱动 SQL 缺失检测路径），去掉/改错 `db.go` 登记时负例仍绿 | `git show origin/issue-3662:backend/database/db_artifacts_3662_test.go` L31-38 | Rev 2 改为在独立 scratch schema 建 `repair_requests` 并真实调用 `verifyArtifacts`（正例 + 合成缺失列负例 + 登记集合精确断言），输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`，R2 校验 |

## 1. 实现设计（实现前锁定）

### 1.1 字段口径与数据库（先迁移后改代码）

采用**整体新值（绝对值）**口径，与初始报价的「修理费 + 料钱」一致，便于用户看清加价构成并统一补差/结算：

- `adjust_labor_cents`（bigint，可空）：加价后的**新工时费**（绝对新值，分）。新拆分请求必填且 `> 0`。
- `adjust_material_cents`（bigint，可空）：加价后的**新物料费**（绝对新值，分，可为 0）。新拆分请求必填（0 也视为已提供）。
- 保留 `adjusted_quote_cents`：
  - 新拆分请求：等于 `adjust_labor_cents + adjust_material_cents`（新总价 = 新工时费 + 新物料费，不含物流费）；
  - 旧版请求（无拆分字段）：保持 #3622 语义，`adjusted_quote_cents = new_quote_cents`（旧「新修理费总价」），此时 `adjust_labor_cents` / `adjust_material_cents` 落 NULL。
- 历史记录（两新列为 NULL）不迁移、不猜值：一律按旧口径计算与展示（兼容 Issue「兼容历史 `new_quote_cents` 记录」）。
- `backend/models/models.go` 的 `RepairRequest` 新增：
  - `AdjustLaborCents *Cents gorm:"type:bigint" json:"adjust_labor_cents"`
  - `AdjustMaterialCents *Cents gorm:"type:bigint" json:"adjust_material_cents"`
- 新迁移 `backend/database/migrations/20261219001_repair_service_adjust_split_3662.up.sql`：
  - `ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS adjust_labor_cents bigint;`
  - `ALTER TABLE repair_requests ADD COLUMN IF NOT EXISTS adjust_material_cents bigint;`
  - down 对称 `DROP COLUMN IF EXISTS`（先 material 后 labor）。
- `backend/database/db.go` 的 `defaultMigrationArtifacts` 增加两条 `{20261219001, "repair_requests", "adjust_labor_cents", "维修服务加价后新工时费列（#3662）"}` 与 `{20261219001, "repair_requests", "adjust_material_cents", "维修服务加价后新物料费列（#3662）"}`。
- 数据库测试 `backend/database/db_artifacts_3662_test.go`（Rev 2 修正可证伪性）：
  - `TestMigrationArtifacts3662Registered`：断言两条工件登记存在（版本 20261219001、表 `repair_requests`、列 `adjust_labor_cents`/`adjust_material_cents`）。
  - `TestMigrationFiles3662Paired`：断言 up/down 文件存在且 add/drop column 关键字对称。
  - `TestMigrationArtifacts3662DetectsMissing`（替换旧合成列遍历负例）：复用同包 scratch 辅助函数 `openScratch2360(t)` 创建独立 schema（或等价 scratch schema 辅助），在 scratch schema 建 `repair_requests(id bigint, adjust_labor_cents bigint, adjust_material_cents bigint)`；从 `defaultMigrationArtifacts` 过滤 `Version==20261219001 && Table=="repair_requests"` 得到 `arts`，**`require.Len(t, arts, 2)` 且列集合恰为 `{adjust_labor_cents, adjust_material_cents}`**（去掉/改错 `db.go` 登记即失败）；`require.NoError(t, verifyArtifacts(db, 20261219001, arts))` 验证正例；负例在 `arts` 上追加合成缺失列 `{20261219001, "repair_requests", "adjust_labor_cents_missing_3662", "synthetic"}` 调用 `verifyArtifacts(db, 20261219001, bad)` 必须返回错误且错误信息包含该缺失列名；测试不可静默跳过（DB 不可用或缺 token 时 R2 判 FAIL）；输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`。
  - 汇总 token：`MIGRATION_ARTIFACT_LABOR=1`、`MIGRATION_ARTIFACT_MATERIAL=1`、`MIGRATION_PAIRED=1`（由 `verify-3662.sh r2` 静态断言）+ `MIGRATION_NEGATIVE_MISSING_DETECTED=1`（取自测试输出）。

### 1.2 后端契约（`backend/handlers/repair_service.go`）

- `Adjust` 请求体（保持 `new_quote_cents` 为 `binding:"required"`，不翻转既有 bind 断言；新增两项可选指针以区分「未提供」与「0」）：
  ```go
  NewQuoteCents       int64  `json:"new_quote_cents" binding:"required"`
  AdjustLaborCents    *int64 `json:"adjust_labor_cents"`
  AdjustMaterialCents *int64 `json:"adjust_material_cents"`
  IncurredCents       *int64 `json:"incurred_cents"`
  AdjustType          string `json:"adjust_type" binding:"required"`
  AdjustNote          string `json:"adjust_note" binding:"required"`
  ```
- 校验顺序与文案（全部 40002，先保持既有负数检查/类型/说明/必选 incurred 行为以不翻转 #3622 断言）：
  1. 既有 `NewQuoteCents < 0 || IncurredCents != nil && *IncurredCents < 0` → `新报价与实际发生费用不能为空`（沿用）。
  2. `splitPresent := AdjustLaborCents != nil || AdjustMaterialCents != nil`：
     - `splitPresent` 且任一为 nil → `请同时填写工时费与物料费`；
     - 任一为负 → `工时费与物料费不能为负`；
     - `*AdjustLaborCents <= 0` → `请填写正确的工时费`；
     - `NewQuoteCents != *AdjustLaborCents + *AdjustMaterialCents` → `新总价与工时费、物料费之和不一致`。
  3. 既有 `AdjustType ∈ {mandatory, optional}`、`AdjustNote` trim 后非空且 ≤200 rune、必选 `IncurredCents > 0 && <= NewQuoteCents`（新总价）、可选 `IncurredCents` 省略或 0 校验顺序与文案保持不变。
- 落库 `updates`：
  - 公共：`adjust_type`、`adjust_note`、`adjusted_quote_cents = NewQuoteCents`、`quote_status = "pending"`、`status = adjust_pending`；
  - 必选：`incurred_repair_cents = *IncurredCents`；可选：`incurred_repair_cents = nil`；
  - 拆分请求：`adjust_labor_cents = *AdjustLaborCents`、`adjust_material_cents = *AdjustMaterialCents`；
  - 旧版请求：`adjust_labor_cents = nil`、`adjust_material_cents = nil`（旧记录形状）。
- 补差 `repairServicePaymentAmount`（`adjust_pending` 分支）：
  - 拆分请求（`AdjustLaborCents != nil && AdjustMaterialCents != nil`）：`diff = max(0, (adjust_labor + adjust_material) − (quote_repair + quote_material))`；两字段缺失但 `AdjustedQuoteCents` 为 nil 时仍返回既有错误 `缺少调整后的金额，请让维修师傅重新提交费用调整`；
  - 旧版请求：保持 `diff = max(0, adjusted_quote_cents − quote_repair_cents)`（不把原 `quote_material_cents` 再加回，兼容历史/旧客户端）。
- 结算 `repairServiceActualCents(rr, legsTotal)`：
  - 若 `QuoteStatus != "declined"` 且 `AdjustLaborCents != nil && AdjustMaterialCents != nil`：`return *AdjustLaborCents + *AdjustMaterialCents + legsTotal`（新总价已含物料费，避免重复加原 `quote_material_cents`）；
  - 其他情况保持 `repairServiceRepairOnly(rr) + repairServiceMaterialCents(rr) + legsTotal`：
    - 未加价 / 可选拒绝：`quote_repair + quote_material + legsTotal`（原报价口径）；
    - 必选拒绝（含历史空类型）：`incurred + quote_material + legsTotal`（不采用加价中的新物料费，符合「扣除已产生检测/前置工时费」）；
    - 旧版 accepted 加价：`adjusted_quote_cents + quote_material + legsTotal`（旧口径）；
  - `repairServiceRepairOnly` 现有四分支与导出保持不变（#3622 既有测试继续绿）。
- 响应与副作用：
  - `Adjust` 响应 `data` 增加 `new_quote_cents`、`adjust_labor_cents`、`adjust_material_cents`（仅拆分请求包含后两项真实值；旧版可为 null/省略）；`payable_cents` 为上述补差。
  - 时间线 `adjust_requested` 拆分请求含构成：必选 `发起必选加价：新工时费 X 元，新物料费 Y 元，新总价 Z 元，已产生检测/前置工时费 W 元，说明：<note>`；可选 `发起可选增项：新工时费 X 元，新物料费 Y 元，新总价 Z 元，说明：<note>`。旧版请求保留原字符串模板。
  - 通知顾客（`action_type=repair_svc_adjust`）拆分请求正文保留既有 `必选加价/可选增项`、说明与拒绝后果子串，并增加构成：`维修单（code）有新的必选加价申请：工时费 X 元、物料费 Y 元、新总价 Z 元，说明：<note>。...`（可选同理）。
  - `GET /api/user/repair-services/:id` 直接序列化模型，自动返回 `adjust_labor_cents` / `adjust_material_cents`（无需改 handler）。

### 1.3 后端测试（新增 `backend/handlers/repair_service_adjust_split_3662_test.go`）

复用 `setupRepairServiceFixture` / `svcPost` / `svcPay` / `svcReceive2116`，遵守测试夹具契约（统一 `testfixtures` / `ResetTestDB`，无自建连接/DDL）；工具函数 `setup3662RepairingOrder(t, f, quoteRepair, quoteMaterial, quoteLogistics, desc)` 建单到 `repairing` 并预付 `quoteRepair+quoteMaterial+quoteLogistics`。

- `TestRepairService3662_SplitAdjustValidation`：合法 repairing 上逐项断言 40002 且 DB 未改变（status 仍 repairing、`adjust_type` 空、`adjusted_quote_cents`/`adjust_labor_cents`/`adjust_material_cents` 未写入）：
  - 只传 `adjust_labor_cents` 缺 `adjust_material_cents` → `请同时填写工时费与物料费`（token `ADJ_SPLIT_PAIR_REQUIRED`）；
  - `adjust_labor_cents=0`、`adjust_material_cents=10000`、`new_quote_cents=10000` → `请填写正确的工时费`（`ADJ_SPLIT_LABOR_REQUIRED`）；
  - `adjust_material_cents=-1` → `工时费与物料费不能为负`；`labor=10000,material=5000,new_quote_cents=20000` → `新总价与工时费、物料费之和不一致`（`ADJ_SPLIT_NEGATIVE_REJECTED`、`ADJ_SPLIT_SUM_MISMATCH`）；
  - 拆分 + 必选缺 incurred / incurred > 新总价（如 labor 20000 + material 10000 = 30000，incurred 30001）/ 可选带非零 incurred → 既有中文错误文案仍生效；
  - 缺 `adjust_type` / 缺 `adjust_note` / 说明超 200 字仍 40002。
- `TestRepairService3662_SplitOptionalAcceptAndDecline`：
  - 报价 `quote_repair=20000, quote_material=5000, quote_logistics=5000`，预付 30000；提交 optional 拆分 `labor=25000, material=10000, new_quote_cents=35000` → 响应 `payable_cents=10000`（`35000 − (20000+5000)`），DB 存 `adjust_labor_cents=25000`、`adjust_material_cents=10000`、`adjusted_quote_cents=35000`、`incurred_repair_cents=NULL`、`status=adjust_pending`、`adjust_type=optional`；accept 返回 payable 10000 → `svcPay(10000)` 回调后 `status=repairing, quote_status=accepted` → `complete` → `dispatch {logistics_fee_cents:4000}` 断言 `actual_cents=39000`（35000 新总价 + 4000 回程，不含额外 quote_material 5000）、`prepaid_cents=40000`、`refund_cents=1000`；输出 `ADJ_SPLIT_OPTIONAL_ACCEPT_SETTLE=1`、`ADJ_SPLIT_DIFF_FROM_TOTAL=1`；
  - 另建同报价单提交 optional 拆分 `35000` 后 decline → 响应 `status=repairing, action=continue`，`quote_status=declined`；`complete` + `dispatch {logistics_fee_cents:4000}` 断言 `actual_cents=29000`（原报价 20000+5000 + 4000）、`refund_cents=1000`（不采用 35000 加价）；输出 `ADJ_SPLIT_OPTIONAL_DECLINE_ORIGINAL=1`。
- `TestRepairService3662_SplitMandatoryAcceptDeclineAndDisplay`：
  - 必选拆分 accept：同报价单，`labor=25000, material=10000, new_quote_cents=35000, incurred_cents=6000` → payable 10000；accept+pay 后 complete+dispatch(4000) → `actual=39000, prepaid=40000, refund=1000`（`ADJ_SPLIT_MANDATORY_ACCEPT_SETTLE=1`）；
  - 必选拆分 decline：同报价单提交必选拆分 `35000` / incurred 6000 → decline 后 `status=done_repair, action=stopped`；dispatch(4000) → `actual=15000`（incurred 6000 + 原物料 5000 + 回程 4000，不采用加价新物料 10000）、`prepaid=30000`、`refund=15000`（`ADJ_SPLIT_MANDATORY_DECLINE_BASE=1`）；
  - 详情/时间线/通知：`GET /api/user/repair-services/:id` 的 `repair` 含 `adjust_labor_cents=25000`、`adjust_material_cents=10000`、`adjusted_quote_cents=35000`；`adjust_requested` 时间线含 `工时费`、`物料费`、`新总价` 与说明；通知 content 含 `必选加价`、`工时费`、`物料费`、`新总价`、说明、`终止维修`、`已产生`；输出 `ADJ_SPLIT_DETAIL_FIELDS=1`、`ADJ_SPLIT_TIMELINE_NOTIFY=1`。
- `TestRepairService3662_LegacyCompatAndNegative`：
  - 旧版 payload（仅 `{new_quote_cents:30000, adjust_type:"mandatory", adjust_note:"主板损坏", incurred_cents:5000}`，无拆分字段）在 `quote_repair=20000, quote_material=5000, quote_logistics=5000` 的单上：payable 仍为 `10000`（旧口径 `30000−20000`），DB `adjust_labor_cents`/`adjust_material_cents` 为 NULL、`adjusted_quote_cents=30000`；accept+pay 10000 + complete + dispatch(4000) → `actual=39000`（30000 旧新修理费 + 原物料 5000 + 4000）、`prepaid=40000`、`refund=1000`；输出 `LEGACY_QUOTE_MATERIAL_COMPAT=1`；
  - 可证伪负例：对拆分 accepted 模型（quote_material=5000，labor=25000，material=10000，legs=4000），内联 `naiveActual`（忽略拆分总价、复用旧 `repairServiceRepairOnly(adjusted=35000)+quote_material+legs`）得到 44000，与正确 `repairServiceActualCents`=39000 不同 → 输出 `SPLIT_NEGATIVE_RED=1` 证明该断言可捕获双计物料回归。

### 1.4 前端（H5 + weapp 共用 `.jsx`，单一实现）

- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`：
  - 状态改为 `laborYuan`（新工时费）、`materialYuan`（新物料费，可空=0）、`incurredYuan`，保留 `adjustType` / `adjustNote`；
  - 表单字段与文案（精确字符串供测试）：
    - `工时费（元）` + Input placeholder `如 200`；
    - `物料费（元；材料/配件费，可空）` + Input placeholder `如 30`；
    - 只读计算行：`新总价（工时费+物料费）` 右侧 `¥{formatCents(laborCents + materialCents)}`（随输入实时更新）；
    - 必选时保留 `已产生检测/前置工时费（元，必填；用户拒绝时从退款扣除）` + Input placeholder `如 50`；
    - 实际负值/非法输入按 `yuanToCents` 校验：`laborCents <= 0` → alert `请填写正确的工时费`；`materialCents < 0` → alert `请填写正确的物料费`；必选 incurred >0 且 `<= laborCents + materialCents`（超过提示仍用 `已产生工时费不能超过新报价` 以免破坏既有文案断言）。
  - 提交 payload（拆分新契约）：
    ```js
    const totalCents = laborCents + materialCents
    const payload = {
      new_quote_cents: totalCents,
      adjust_labor_cents: laborCents,
      adjust_material_cents: materialCents,
      adjust_type: adjustType,
      adjust_note: note,
    }
    if (adjustType === 'mandatory') payload.incurred_cents = incurredCents
    ```
  - 其余成功/失败 alert、`onSubmitted`、`处理中...` 防重、Taro 组件（`View/Text/Input/Textarea/Button`）不变；无原生 HTML、无 weapp 副本。
- 新增共享纯函数 `frontend-mobile/src/utils/repairService.js`（唯一补差判定源，避免列表/详情再次分叉）：
  ```js
  export function adjustPendingDiff(rr) {
    if (rr.adjust_labor_cents != null && rr.adjust_material_cents != null) {
      return Math.max(0,
        (Number(rr.adjust_labor_cents || 0) + Number(rr.adjust_material_cents || 0)) -
        (Number(rr.quote_repair_cents || 0) + Number(rr.quote_material_cents || 0)))
    }
    if (rr.adjusted_quote_cents != null) {
      return Math.max(0, Number(rr.adjusted_quote_cents) - Number(rr.quote_repair_cents || 0))
    }
    return null
  }
  ```
  - 拆分记录（两拆分列均非空）走新公式 `max(0, 新总价 − (quote_repair + quote_material))`；历史/旧 payload 记录（拆分列为 NULL）保持旧公式 `max(0, adjusted_quote_cents − quote_repair_cents)`；两处调用方不再保留内联公式。
- `frontend-mobile/src/pages/MyRepairs.jsx`（Rev 2 Round 1 Bug 1 修复）：
  - `import { adjustPendingDiff } from '../utils/repairService'`；
  - `svcTodo` 的 `adjust_pending` 分支改为 `const diff = adjustPendingDiff(s)`（null 时 `formatCents` 自然按 0 展示，保持既有 `待决定：继续需补差价 ¥${formatCents(Math.max(0, diff))}` 文案，其中 null 用 `adjustPendingDiff(s) || 0`），拆分行显示 `¥100.00`（35000 − (20000+5000)），历史行显示 `¥100.00`（30000 − 20000）；不得再用 `(adjusted_quote_cents || 0) - (quote_repair_cents || 0)`；
  - 不改 MyRepairs 其它分组/排序/tab/维修工单逻辑；仅 Taro 组件；无原生 HTML、无 weapp 副本。
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`：
  - `import { adjustPendingDiff } from '../utils/repairService'`；保留 `const splitAdjust = rr.adjust_labor_cents != null && rr.adjust_material_cents != null` 用于展示分支；
  - `adjustDiff` 改为 `const adjustDiff = adjustPendingDiff(rr)`（与 MyRepairs 同源：拆分行 `max(0, (adjust_labor + adjust_material) - (quote_repair + quote_material))`；非拆分行 `max(0, adjusted_quote_cents − quote_repair_cents)`，无 adjusted 时为 null 并按既有 `yuan(null)=¥0.00` 展示）；不再内联补差公式；
  - 费用明细卡（RS-12）：当 `splitAdjust` 时展示 `加价后工时费` = `yuan(rr.adjust_labor_cents)`、`加价后物料费` = `yuan(rr.adjust_material_cents)`（取代旧 `加价后修理费` 行）；非拆分历史行继续展示 `加价后修理费` = `yuan(rr.adjusted_quote_cents)`；
  - 加价响应卡（`adjust_pending`）：
    - `splitAdjust` 时展示 `加价后工时费`、`加价后物料费`、`新总价`（`yuan(rr.adjusted_quote_cents)`）；非拆分历史行保持 `新修理费总价`；
    - `继续需补差价` 使用新 `adjustDiff`；加价类型/说明/必选已产生工时费/拒绝后果与 `!isStaffView` 门控保持不变（#3657 已合入）。
  - 不改 `TechRepairSections.jsx`（继续复用共享 `RepairServiceAdjustForm`；现有工作台展开/提交逻辑兼容新 payload）。
- 跨端硬规则：两页共享同一 `.jsx`；仅 Taro 组件；不新增页面/路由/薄壳；`lineHeight` 无新增数字倍数陷阱；`build:weapp` 产物 wxml 原生 HTML 探针必须 0。

### 1.5 文档（先文档后代码，`[Core Update Required]`）

见 `## Core Update`：Rev 1 已在 `issue-3662` 分支更新 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`（旧措辞「不参与加价补差」「单一新修理费总价」已移除/改写为拆分口径）；Rev 2 增量仅在 `docs/cases/repair-service.md` RS-12 列表条目补一句「列表待补差与详情/后端同口径（拆分记录 = 新总价 −（原修理费 + 原物料费）；历史记录 = 新修理费总价 − 原修理费），不允许列表沿用旧公式」，并同步 R6 断言 `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1`；其余文档复核不得回退。

### 1.6 1.0.139 版本核对（Issue 第 1 点）

- 只读核对已在 baseline 完成：`git show 002ef21c3:VERSION` → `1.0.139`；`git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx` 第 62 行已含 `adjust_type` 与 `adjust_note`。结论：1.0.139 源码不存在缺 `adjust_type` 的缺陷；真机报错应先核对实际运行版本是否 `v1.0.002ef21c3`（体验版设置/强刷 H5 缓存）。
- 计划中由 R6 静态复核 `VERSION=1.0.139` 与 `adjust_type` 存在（token `VERSION_139_HAS_ADJUST_TYPE=1`）；真实真机版本核对与若仍复现的后续追查作为部署侧人工验收项（Out of Scope，accept 后清单），不在代码改动范围。

### 1.7 测试与证据

- 前端渲染测试新增 `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(` + `fireEvent` + `waitFor` + `screen`；stub `dialog.alert` 与 `globalThis.fetch` 捕获 `/adjust` 请求）：
  - `TECH`：渲染 `RepairServiceAdjustForm`；断言标签 `工时费（元）`、`物料费（元；材料/配件费，可空）`、`新总价（工时费+物料费）` 可见；输入工时费 250、物料费 100 → 总价显示 `¥350.00`（`TECH_SPLIT_FIELDS_VISIBLE=1`、`TECH_SPLIT_TOTAL_DISPLAY=1`）；可选提交捕获 body 含 `adjust_labor_cents=25000`、`adjust_material_cents=10000`、`new_quote_cents=35000`、`adjust_type=optional`、说明正确、无 `incurred_cents`（`TECH_SPLIT_OPTIONAL_PAYLOAD=1`）；必选留空工时费或 0 被阻塞且无请求（`TECH_SPLIT_MANDATORY_VALIDATION=1`）；必选合法（含 incurred=5000）提交 body 含类型/两项金额/总价/incurred（`TECH_SPLIT_MANDATORY_PAYLOAD=1`）；
  - `USER`：渲染 `RepairServiceDetail`（`MemoryRouter` `/repair-service-detail?order_id=...`，顾客 token）夹具 `status=adjust_pending, adjust_type=mandatory, adjust_note=主板损坏, quote_repair_cents=20000, quote_material_cents=5000, adjust_labor_cents=25000, adjust_material_cents=10000, adjusted_quote_cents=35000, incurred_repair_cents=6000`：DOM 含 `加价后工时费`、`加价后物料费`、`新总价` 及 `¥250.00`、`¥100.00`、`¥350.00`（`USER_SPLIT_BREAKDOWN_VISIBLE=1`）；`继续需补差价` 显示 `¥100.00`（35000 − 25000；`USER_SPLIT_DIFF_FROM_TOTAL=1`）；历史夹具（无 split 字段、adjusted=30000、quote_repair=20000、material=0）保持旧 `新修理费总价` 与补差 `¥100.00`（`USER_SPLIT_LEGACY_COMPAT=1`）；
  - `MYREPAIRS`（Rev 2 Round 1 Bug 1 回归，新增于同一测试文件，vitest + jsdom + `@testing-library/react` 真实 `render(` + `waitFor` + `screen`；顾客 token；stub `fetch` 返回 `/user/repair-services` 列表与 `/repair-requests` 空列表）：渲染 `MyRepairs`（`MemoryRouter` `/my-repairs`，`<Route path="/my-repairs" element={<MyRepairs />} />`）：
    - 拆分夹具 `status=adjust_pending, quote_repair_cents=20000, quote_material_cents=5000, adjust_labor_cents=25000, adjust_material_cents=10000, adjusted_quote_cents=35000`：DOM 显示编码与 `待决定：继续需补差价 ¥100.00`，且不出现旧公式误算的 `¥150.00`（`MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1`）；
    - 历史夹具 `status=adjust_pending, quote_repair_cents=20000, quote_material_cents=5000, adjusted_quote_cents=30000`（无 `adjust_labor_cents`/`adjust_material_cents`）：DOM 显示 `待决定：继续需补差价 ¥100.00`（`MYREPAIRS_LEGACY_COMPAT=1`）；
    - 可证伪负例：内联旧公式 `naiveDiff = (adjusted_quote_cents || 0) - (quote_repair_cents || 0)` 对拆分夹具得 `¥150.00`，断言旧公式文本与渲染结果不一致且被 `¥100.00` 断言判红（`MYREPAIRS_SPLIT_NEGATIVE_RED=1`）；
  - 可证伪负例：内联 `NaiveSplitForm` 只提交旧 `{new_quote_cents, adjust_type, adjust_note}` 缺拆分字段，断言新 payload 断言下判红（`SPLIT_UI_NEGATIVE_RED=1`）。
- 更新既有 `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`：表单输入改为 `工时费`/`物料费` 并断言拆分 payload（见「被翻转的既有断言」）；用户响应卡用例沿用历史夹具（无 split 字段）应继续通过以验证兼容。
- 证据 runner `scripts/verify-3662.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3662`；末行 `verify_lib_finish 3662`；支持 `r1`..`r6` 与 `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3662/R*.txt`；基础设施缺失 exit 2 不得 PASS；`dirty` 排除 `docs/evidence/3662` 与 `tmp`）：
  - `r1`：Node/Go 定向测试 `cd backend && go test ./handlers -run '^TestRepairService3662_' -count=1 -v`，提取/校验 token 并写 `docs/evidence/3662/R1-backend-adjust-split.txt`；
  - `r2`：`cd backend && go test ./database -run '^TestMigrationArtifacts3662|^TestMigrationFiles3662' -count=1 -v`（必须提供与 R1 相同的 `POSTGRES_*` 测试库环境供 scratch schema；脚本从测试输出解析 `MIGRATION_NEGATIVE_MISSING_DETECTED=1` 并 emit/expect=1，缺失 token 或值为 0 即 FAIL），同时保留静态登记/迁移文件断言；提取 token 写 `R2-migration-artifacts.txt`；
  - `r3`：Node 22 `npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-adjust-split-3662.test.jsx scripts/page-smoke/repair-service-adjust-3622.test.jsx`（新测试文件新增 `MYREPAIRS` describe；脚本提取 `TECH_SPLIT_*`/`USER_SPLIT_*`/`MYREPAIRS_SPLIT_*`/`MYREPAIRS_LEGACY_COMPAT`/`SPLIT_UI_NEGATIVE_RED` token），写 `R3-adjust-split-ui.txt`；
  - `r4`：Node 22 变更源文件 `npx eslint src/components/RepairServiceAdjustForm.jsx src/pages/RepairServiceDetail.jsx src/pages/MyRepairs.jsx src/utils/repairService.js`（统计 `no-undef`；从 eslint JSON 结果确认包含 `MyRepairs.jsx` 与 `utils/repairService.js` 输出 `MYREPAIRS_ESLINT_INCLUDED=1`）；定向 vitest 回归（`repair-service-adjust-split-3662.test.jsx`（含 MyRepairs 新用例）+ `repair-service-adjust-3622.test.jsx` + `repair-service-detail-3657.test.jsx` + `repair-merchant-tech-3613.test.jsx`（MyRepairs 既有回归）；从 vitest 输出确认含 `MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1`/`MYREPAIRS_LEGACY_COMPAT=1` 输出 `MYREPAIRS_REGRESSION_INCLUDED=1`）；fresh `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml'` 排除 `base.wxml` 计数必须 0）；写 `R4-mobile-build-regression.txt`；
  - `r5`：`cd backend && go build ./...`；`cd backend && go test ./handlers -run '^(TestRepairService_|TestRepairService3622|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_|TestRepairService3662)' -count=1`；`cd backend && go test ./bindmsg -run '^(TestBindErrorMessage2603|TestFieldLabel3028|TestBindMessageScoped2608|TestFieldLabelCoverageForMigrationFamily)$' -count=1`；写 `R5-backend-regression.txt`；
  - `r6`：文档静态检查（`docs/cases/repair-service.md` 含 `adjust_labor_cents`/`adjust_material_cents`/`新工时费`/`新物料费` 且含 `列表待补差与详情/后端同口径` 输出 `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1`；`docs/spec/api/api.md` 含拆分字段且不含旧 `不参与加价补差`；`docs/spec/ui/ui.md` 含 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`加价后工时费`/`加价后物料费`）+ 1.0.139 源码核对（`git show 002ef21c3:VERSION` 等于 1.0.139；`git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx` 含 `adjust_type` / `new_quote_cents`）；写 `R6-docs-version-check.txt`。
  - `/work` 在**新的 fix commit** 后于干净 worktree 重跑 `bash scripts/verify-3662.sh all` 刷新 R1–R6（至少 R2/R3/R4/R6 因新增 token/负例/文档变化必须变化；R1/R5/R6 等全部产物 provenance 同步指向新 fix commit），再生成/刷新 `docs/evidence/3662/plan.md`（Rev 2 快照）、`docs/evidence/3662/evidence.json`（schema v1，`dirty=false`，`commit` 等于最新 fix commit，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`）与 `docs/evidence/3662/pre-ready-3662.json`；不得只改 `evidence.json` 的 build/commit 冒充新证据。

## 被翻转的既有断言

- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx` TECH describe：旧表单断言（placeholder `如 300`、payload 仅 `new_quote_cents`）翻转为拆分字段：可选路径填 `工时费` 300 / 物料费留空并断言 payload `{new_quote_cents:30000, adjust_labor_cents:30000, adjust_material_cents:0, adjust_type:'optional', adjust_note:'更换琴桥'}` 且无 `incurred_cents`；必选路径同样填工时费 300、可选留空、incurred 50 → 断言 `adjust_labor_cents=30000`、`adjust_material_cents=0`、`new_quote_cents=30000`、`incurred_cents=5000`；保留「必选缺 incurred 被阻塞」断言语义。
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx` USER describe：历史夹具（`adjusted_quote_cents=30000` 且无 `adjust_labor_cents`/`adjust_material_cents`）保持旧响应卡展示与拒绝流转断言；不翻转（作为兼容回归）。
- `frontend-mobile/src/pages/MyRepairs.jsx`（Rev 2）：`adjust_pending` 的待补差价对拆分记录改为 `max(0, 新总价 − (quote_repair + quote_material))`（与 `RepairServiceDetail.jsx`/后端共用 `adjustPendingDiff`），历史记录保持旧公式；既有 `repair-merchant-tech-3613.test.jsx` 仅断言 `pending_quote` 卡片与 tab，未断言 `adjust_pending` 补差，无既有断言需翻转；新增 MyRepairs 拆分/历史/负例断言由 R3 承担。
- 文档化契约翻转（Core Update）：`docs/spec/api/api.md` §7.15.5「料钱不参与加价补差」、§7.15.3 详情字段无 split 列、§7.15.9 仅 `new_quote_cents`、§7.15.10 补差公式仅 `− quote_repair`；`docs/cases/repair-service.md` RS-06 请求仅有 `new_quote_cents`、RS-08/RS-11/RS-12 单一总价口径；`docs/spec/ui/ui.md` §3.25 加价表单「新修理费总价」单一字段。语义权威标记：`target_semantics`（本计划与 Issue 2026-12-19 需求为目标口径；旧文档行为 `historical_baseline` 仅作对照）。
- 后端既有断言不翻转：`backend/handlers/repair_service_adjust_3622_test.go` 与 `backend/handlers/repair_service_test.go` 使用无拆分字段的旧 payload 路径必须继续通过（由 R5 回归验证）；不修改 `bindmsg` 绑定标签与既有 bind 断言。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/repair-service.md`（RS-06、RS-08、RS-11 第 7 行、RS-12、RS-API 表；约 L145-171, 240, 257-268, 302） | Rev 1 已在 `issue-3662` 分支按目标口径更新（拆分加价字段/补差/结算/详情/标签）；Rev 2 缺口：RS-12「我的维修服务」列表条目（约 L268）只写「待办提示（如『待补差价 ¥100』）」，未显式要求列表待补差价与详情/后端同口径，导致 `MyRepairs.jsx` 旧公式漏检 | 保留 Rev 1 全部口径（RS-06 拆分字段 `adjust_labor_cents`（新工时费，>0）/`adjust_material_cents`（新物料费，>=0）、`new_quote_cents=两者之和`、拆分补差 `max(0, 新总价 − (原修理费 + 原物料费))`、旧 payload/历史记录旧公式、RS-08 结算分支、RS-11/RS-12 详情展示拆分构成与历史保留旧标签、RS-API 表）；Rev 2 在 RS-12「我的维修服务」列表条目补：`列表待补差与详情/后端同口径（拆分记录 = 新总价 −（原修理费 + 原物料费）；历史记录 = 新修理费总价 − 原修理费），不允许列表沿用旧公式` | 核心用例文档必须与拆分后的加价请求、补差与结算口径一致，且明确顾客列表待补差价与详情/后端同源，防止旧公式回退 |
| `docs/spec/api/api.md` §7.15.3、§7.15.5、§7.15.9、§7.15.10（约 L5158-5213，含 L5170 旧句） | Rev 1 已在分支更新；Rev 2 复核不得回退 | §7.15.3 详情加价字段含 `adjust_labor_cents`、`adjust_material_cents`（新拆分记录，历史行 null）；§7.15.5 已把旧「不参与加价补差」改为「初始报价物料费计入原总价并参与拆分加价补差基数」；§7.15.9 请求含拆分字段（成对必填：工时费>0、物料费>=0、`new_quote_cents=工时费+物料费`；旧 payload 兼容），响应/40002 校验、时间线/通知构成；§7.15.10 拆分补差公式 `max(0, (adjust_labor_cents+adjust_material_cents) − (quote_repair_cents+quote_material_cents))`，旧记录保持旧公式；结算不重复加原物料费 | API 权威文档必须反映新字段、校验、补差与结算口径，旧「料钱不参与加价补差」与新契约矛盾 |
| `docs/spec/ui/ui.md` §3.25（约 L3610-3614） | Rev 1 已在分支更新；Rev 2 复核不得回退 | 加价表单「工时费（元）」「物料费（元；材料/配件费，可空）」+ 实时只读「新总价（工时费+物料费）」+ 必选保留「已产生检测/前置工时费」；响应卡与详情费用明细拆分显示「加价后工时费」「加价后物料费」「新总价」；历史行保留旧标签；补差按新总价 − 原总价（含原物料费）展示 | UI 规格需与 H5/weapp 共享表单及详情展示一致 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端拆分加价契约：校验/落库/补差/结算（可选+必选、接受+拒绝）、历史 payload 兼容、详情字段、时间线/通知含构成、可证伪负例 | `backend/handlers/repair_service.go`、`backend/models/models.go`、`backend/handlers/repair_service_adjust_split_3662_test.go` | `bash scripts/verify-3662.sh r1`（`go test ./handlers -run '^TestRepairService3662_' -count=1 -v`，覆盖 `POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`、`POST /api/repair-services/:id/dispatch`、`GET /api/user/repair-services/:id`） | `repairing` → `adjust_pending`（split payload 与 legacy payload；mandatory/optional；accept/decline → dispatch 结算） | backend Go（httptest 走真实路由） | split 请求校验 40002 中文可行动文案且 DB 不变；可选/必选 accept 补差=新总价−原修理费−原物料费，结算=新总价+物流且不重复计原物料；可选拒绝按原报价修理+物料结算；必选拒绝按 incurred+原物料+回程物流结算；legacy payload 保持旧补差/结算且拆分列 NULL；详情响应含 split 字段；时间线/通知含工时费/物料费/新总价；负例 `naiveActual` 双计物料被 `SPLIT_NEGATIVE_RED=1` 判红 | `bash scripts/verify-3662.sh r1` → `docs/evidence/3662/R1-backend-adjust-split.txt` |
| R2 迁移 `adjust_labor_cents` / `adjust_material_cents` up/down 与 `defaultMigrationArtifacts` 登记 + 可证伪缺失检测负例（Rev 2） | `backend/database/migrations/20261219001_repair_service_adjust_split_3662.up.sql`、`backend/database/migrations/20261219001_repair_service_adjust_split_3662.down.sql`、`backend/database/db.go`、`backend/database/db_artifacts_3662_test.go` | `bash scripts/verify-3662.sh r2`（`go test ./database -run '^TestMigrationArtifacts3662|^TestMigrationFiles3662' -count=1 -v`：scratch schema 建表 + `verifyArtifacts` 正例/合成缺失列负例；+ 迁移文件静态断言） | 新版本 20261219001；启动 schema 工件校验依赖登记；scratch schema 中存在 `repair_requests(adjust_labor_cents, adjust_material_cents)` | backend database（scratch PostgreSQL schema）+ 迁移文件静态 | 两条工件登记存在且版本/表/列正确、登记集合恰为两列（改错/去掉登记即测试失败）；`verifyArtifacts` 对 scratch 正例返回 nil、对追加 `adjust_labor_cents_missing_3662` 负例返回含列名的错误且测试输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`；up/down 文件成对、add/drop column 对称且两列齐全；缺失任一项、登记错版本、负例不报错或 token 缺失即 FAIL | `bash scripts/verify-3662.sh r2` → `docs/evidence/3662/R2-migration-artifacts.txt` |
| R3 前端拆分表单、详情与 MyRepairs 列表待补差价 render 断言（含 3622 既有断言同步翻转、历史兼容与可证伪负例；Rev 2） | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/utils/repairService.js`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx` | `bash scripts/verify-3662.sh r3`（Node 22 `npx vitest run --config vitest.config.js` 两个 page-smoke 测试；`render(` + `fireEvent` + `waitFor` + `screen` + `@testing-library/react` 断言 DOM 与 fetch 捕获；`MyRepairs` 顾客 token + `/my-repairs` 路由） | 技师可选/必选提交；顾客详情与「我的维修服务」列表 `adjust_pending` 拆分/历史夹具（`quote_repair=20000, quote_material=5000, adjust_labor=25000, adjust_material=10000, total=35000`；历史 `adjust_labor`/`adjust_material` 缺失、adjusted=30000） | mobile H5 + weapp 共享 JSX（jsdom 渲染） | 表单含 `工时费（元）`、`物料费（元；材料/配件费，可空）`、`新总价（工时费+物料费）` 且总价实时显示 `¥350.00`；可选/必选 payload 含 split 字段与正确值、必选缺 incurred 被阻塞；详情响应卡显示 `加价后工时费`/`加价后物料费`/`新总价` 与 `¥250.00`/`¥100.00`/`¥350.00`，补差 `¥100.00`；历史夹具保留旧标签/补差；MyRepairs 拆分夹具显示 `待决定：继续需补差价 ¥100.00` 且不出现 `¥150.00`（`MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1`）、历史夹具显示 `¥100.00`（`MYREPAIRS_LEGACY_COMPAT=1`）、旧公式负例判红（`MYREPAIRS_SPLIT_NEGATIVE_RED=1`）；NaiveSplitForm 旧 payload 负例判红；两测试 exit 0 | `bash scripts/verify-3662.sh r3` → `docs/evidence/3662/R3-adjust-split-ui.txt` |
| R4 前端变更源文件 ESLint（no-undef=0；含 MyRepairs.jsx/repairService.js）+ 定向 render 回归（含 MyRepairs 用例与既有 3613）+ fresh build:h5/build:weapp + wxml 原生 HTML 探针（Rev 2） | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/src/pages/MyRepairs.jsx`、`frontend-mobile/src/utils/repairService.js`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx` | `bash scripts/verify-3662.sh r4`（Node 22 `npx eslint` 四个源文件含 MyRepairs.jsx/repairService.js + `npx vitest run` 定向四测试含 `repair-merchant-tech-3613.test.jsx` + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 探针） | fix commit 后干净工作树；H5 与 weapp 双端构建产物；MyRepairs 拆分/历史/3613 回归 | mobile H5 + weapp | ESLint 四个源文件（含 `MyRepairs.jsx` / `utils/repairService.js`）exit 0 且 no-undef 计数 0、eslint JSON 含这两文件输出 `MYREPAIRS_ESLINT_INCLUDED=1`；定向 render 回归（split-3662 含 MyRepairs 新用例 + 3622 + 3657 + merchant-tech-3613）exit 0 且输出含 MyRepairs token 输出 `MYREPAIRS_REGRESSION_INCLUDED=1`；`build:h5`/`build:weapp` exit 0；`dist-weapp` 除 `base.wxml` 外无 `<div>/<span>/<img>/<button>/<input>/<textarea>/<p>/<select>/<a>` 原生标签（计数 0）；任一失败、eslint/回归未覆盖 MyRepairs 或出现原生 HTML 即 FAIL | `bash scripts/verify-3662.sh r4` → `docs/evidence/3662/R4-mobile-build-regression.txt` |
| R5 后端编译冒烟 + 既有维修服务/加价/绑定回归（验证旧 payload 不回归） | `backend/handlers/repair_service.go`、`backend/models/models.go`、`backend/handlers/repair_service_adjust_split_3662_test.go`、`scripts/verify-3662.sh` | `bash scripts/verify-3662.sh r5`（`cd backend && go build ./...`；`go test ./handlers -run TestRepairService -count=1` 等定向回归；`go test ./bindmsg -run TestBind -count=1`） | fix commit 后；既有 repair service 测试 + #3622 + 3662 + bind 标签/迁移测试 | backend Go | `go build ./...` exit 0；既有 #3622 旧 payload 测试、`TestRepairService_*` 调整/时间线/通知、2116 收货守卫、bind 标签/迁移测试与 3662 新测试全部 exit 0；任何编译或回归失败即 FAIL | `bash scripts/verify-3662.sh r5` → `docs/evidence/3662/R5-backend-regression.txt` |
| R6 核心文档 Core Update 静态断言（含 RS-12 列表同口径说明，Rev 2）+ 1.0.139 版本核对（VERSION 1.0.139 与源码含 adjust_type） | `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3662.sh` | `bash scripts/verify-3662.sh r6`（`grep` 三份文档新口径与旧措辞移除 + cases RS-12 列表同口径短语 `列表待补差与详情/后端同口径`；`git show 002ef21c3:VERSION`；`git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx` 含 `adjust_type` / `new_quote_cents`） | fix commit 后；文档已按 Core Update 修改；历史 commit 002ef21c3 可读 | docs + git 只读 | cases 含 `adjust_labor_cents`/`adjust_material_cents`/`新工时费`/`新物料费` 且含 `列表待补差与详情/后端同口径`（`DOCS_CASES_LIST_DIFF_SAME_SOURCE=1`）；api 含拆分字段且旧句 `不参与加价补差` 不存在；ui 含 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`加价后工时费`/`加价后物料费`；`VERSION` 等于 1.0.139 且该 commit 表单含 `adjust_type`；任一缺失或旧措辞仍在即 FAIL | `bash scripts/verify-3662.sh r6` → `docs/evidence/3662/R6-docs-version-check.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test+command | Go httptest 真实路由 + 结算数值断言 + 可证伪负例，输出合同 token |
| R2 | test+command | 工件登记/迁移文件成对静态检查 + scratch schema 真实 `verifyArtifacts` 缺失检测负例（输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`） |
| R3 | render | vitest jsdom 真实 `render(` + `fireEvent` + `@testing-library/react` 断言表单/详情/MyRepairs 列表 DOM 与 payload，含负例（`MYREPAIRS_SPLIT_DIFF_FROM_TOTAL` / `MYREPAIRS_LEGACY_COMPAT` / `MYREPAIRS_SPLIT_NEGATIVE_RED`） |
| R4 | render+command | 定向 vitest `render(` 回归（含 MyRepairs 新用例 + 3613 既有回归）+ ESLint 四源文件（含 MyRepairs.jsx/repairService.js）+ fresh build:h5/build:weapp + wxml 原生 HTML 探针 |
| R5 | command | `go build ./...` + 定向 `go test -run` 回归（全量 gate 由批次 gate 承担，不作行级命令） |
| R6 | static+command | 三份核心文档新口径/旧措辞移除/RS-12 列表同口径静态断言 + 1.0.139 源码核对 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | 夹具 `setup3662RepairingOrder`：quote_repair=20000、quote_material=5000、quote_logistics=5000（预付 30000），拆分请求 labor=25000/material=10000/new_quote=35000，mandatory incurred=6000/optional 无 incurred；legacy 请求仅 new_quote=30000/incurred=5000；dispatch logistics_fee=4000；内联 `naiveActual` 双计物料负例 | `bash scripts/verify-3662.sh r1`（经真实路由 POST adjust / accept / decline / complete / dispatch 与 GET 详情） | `docs/evidence/3662/R1-backend-adjust-split.txt`（文本：provenance + 合同 tokens + RESULT） | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_ADJ_SPLIT_TEST_EXIT=0` `ADJ_SPLIT_PAIR_REQUIRED=1` `ADJ_SPLIT_LABOR_REQUIRED=1` `ADJ_SPLIT_NEGATIVE_REJECTED=1` `ADJ_SPLIT_SUM_MISMATCH=1` `ADJ_SPLIT_DIFF_FROM_TOTAL=1` `ADJ_SPLIT_OPTIONAL_ACCEPT_SETTLE=1` `ADJ_SPLIT_OPTIONAL_DECLINE_ORIGINAL=1` `ADJ_SPLIT_MANDATORY_ACCEPT_SETTLE=1` `ADJ_SPLIT_MANDATORY_DECLINE_BASE=1` `ADJ_SPLIT_DETAIL_FIELDS=1` `ADJ_SPLIT_TIMELINE_NOTIFY=1` `LEGACY_QUOTE_MATERIAL_COMPAT=1` `SPLIT_NEGATIVE_RED=1`；derived values：optional accept payable=10000/actual=39000/prepaid=40000/refund=1000；optional decline actual=29000/refund=1000；mandatory decline actual=15000/refund=15000；legacy accept actual=39000/refund=1000 | 任一校验分支未返回 40002 或写入 DB；拆 split 补差按旧公式少 5000；accepted 结算重复加原物料（actual=44000）或漏计新物料；optional decline 误用 35000；mandatory decline 误用新物料 10000 或全额退款；legacy payload 被拒绝或拆分列非 NULL；详情/时间线/通知缺 `工时费`/`物料费`/`新总价`；`naiveActual` 负例未判红；任一 token 不满足期望 |
| R2 | 迁移版本 20261219001；`defaultMigrationArtifacts` 登记 `repair_requests.adjust_labor_cents` / `adjust_material_cents`；up/down 迁移文件；scratch schema `repair_requests(id, adjust_labor_cents, adjust_material_cents)`；真实 `verifyArtifacts` 正例 + 追加合成缺失列 `adjust_labor_cents_missing_3662` 负例 | `bash scripts/verify-3662.sh r2`（`go test ./database -run '^TestMigrationArtifacts3662|^TestMigrationFiles3662' -count=1 -v` + 静态断言；测试输出 token） | `docs/evidence/3662/R2-migration-artifacts.txt` | 首行 provenance；末行 `RESULT: PASS`；`MIGRATION_TEST_EXIT=0` `MIGRATION_ARTIFACT_LABOR=1` `MIGRATION_ARTIFACT_MATERIAL=1` `MIGRATION_PAIRED=1` `MIGRATION_NEGATIVE_MISSING_DETECTED=1`；derive：`arts` 过滤后恰 2 条且列集合精确 = `{adjust_labor_cents, adjust_material_cents}` | 任一列未登记/版本错/登记列名改错（`arts` 长度或集合断言失败）；合成缺失列未让 `verifyArtifacts` 报错；up/down 缺失或未对称 add/drop column；迁移测试非 0 或缺 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`；任一 token 不满足期望 |
| R3 | 渲染夹具：`RepairServiceAdjustForm`（可选/必选输入 labor=25000/material=10000 元 250/100；必选缺 incurred 负例；必选合法 incurred=50）；`RepairServiceDetail` adjust_pending 拆分夹具（quote_repair=20000, quote_material=5000, adjust_labor=25000, adjust_material=10000, adjusted=35000, incurred=6000, mandatory）与历史夹具（无 split 字段、adjusted=30000）；`MyRepairs` 顾客「我的维修服务」拆分夹具（同报价，status=adjust_pending, labor=25000, material=10000, adjusted=35000）与历史夹具（quote_repair=20000, quote_material=5000, adjusted=30000，无拆分列）；内联 `NaiveSplitForm` 旧 payload 负例与旧 `naiveDiff=(adjusted-quote_repair)` 负例 | `bash scripts/verify-3662.sh r3`（vitest jsdom 真实 `render(` `RepairServiceAdjustForm` / `RepairServiceDetail` / `MyRepairs` + `fireEvent`/`waitFor`/`screen` + fetch stub；MyRepairs 路由 `/my-repairs`） | `docs/evidence/3662/R3-adjust-split-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`SPLIT_UI_TEST_EXIT=0` `TECH_SPLIT_FIELDS_VISIBLE=1` `TECH_SPLIT_TOTAL_DISPLAY=1` `TECH_SPLIT_OPTIONAL_PAYLOAD=1` `TECH_SPLIT_MANDATORY_VALIDATION=1` `TECH_SPLIT_MANDATORY_PAYLOAD=1` `USER_SPLIT_BREAKDOWN_VISIBLE=1` `USER_SPLIT_DIFF_FROM_TOTAL=1` `USER_SPLIT_LEGACY_COMPAT=1` `MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1` `MYREPAIRS_LEGACY_COMPAT=1` `MYREPAIRS_SPLIT_NEGATIVE_RED=1` `SPLIT_UI_NEGATIVE_RED=1`；language 精确断言 `工时费（元）`、`物料费（元；材料/配件费，可空）`、`新总价（工时费+物料费）`、`加价后工时费`、`加价后物料费`、`新总价`、`¥250.00`、`¥100.00`、`¥350.00`、`¥100.00` 补差、`待决定：继续需补差价 ¥100.00`（MyRepairs 拆分与历史） | 表单仍只有 `新修理费总价` 单输入或缺 `物料费` 输入；总价显示错误；payload 缺 `adjust_labor_cents`/`adjust_material_cents` 或 `new_quote_cents != labor+material`；必选缺 incurred 仍发请求；详情/MyRepairs 列表缺拆分补差或拆分记录按旧公式（`¥150.00` 而非 `¥100.00`）；历史夹具被错误要求 split 字段或补差错误；Naive 负例/旧公式负例未判红；任一 token 不满足期望 |
| R4 | fix commit 后干净工作树；Node 22；变更源文件 `RepairServiceAdjustForm.jsx`、`RepairServiceDetail.jsx`、`MyRepairs.jsx`、`repairService.js`；定向四测试（split-3662 含 MyRepairs 新用例 + 3622 + 3657 + merchant-tech-3613）；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3662.sh r4`（`npx eslint` 四源文件 + `npx vitest run` 定向 render 回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针；从 eslint JSON/vitest 输出计算 MyRepairs 覆盖 token） | `docs/evidence/3662/R4-mobile-build-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MYREPAIRS_ESLINT_INCLUDED=1` `MYREPAIRS_REGRESSION_INCLUDED=1` | ESLint 任一源文件 exit 非 0 或 no-undef 非 0；eslint JSON 未含 `MyRepairs.jsx`/`utils/repairService.js`；定向 vitest 回归非 0 或未执行 MyRepairs 断言（缺 `MYREPAIRS_SPLIT_DIFF_FROM_TOTAL`/`MYREPAIRS_LEGACY_COMPAT`）；H5/weapp 构建非 0；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令（批次 gate 承担）；任一 token 不满足期望 |
| R5 | fix commit 后；backend 模块；既有 #3622/#2116/#2090/时间线/结算测试与 3662 新测试；bindmsg 标签测试 | `bash scripts/verify-3662.sh r5`（`go build ./...` + 定向 `go test -run` 回归 + bindmsg 定向测试） | `docs/evidence/3662/R5-backend-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `BINDMSG_REGRESSION_EXIT=0` | 任一编译失败；既有旧 payload 加价测试回归失败；2116 守卫/通知/时间线/bind 标签失败；3662 新测试失败；任一 token 不满足期望 |
| R6 | 修改后的三份核心文档（含 `docs/cases/repair-service.md` RS-12 `列表待补差与详情/后端同口径`）；历史 commit 002ef21c3（VERSION=1.0.139、RepairServiceAdjustForm.jsx 含 adjust_type） | `bash scripts/verify-3662.sh r6`（文档 `grep` 含 RS-12 列表同口径短语 + `git show 002ef21c3:...`） | `docs/evidence/3662/R6-docs-version-check.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOCS_VERSION_CHECK_EXIT=0` `DOCS_CASES_SPLIT_LABOR_MATERIAL=1` `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1` `DOCS_API_SPLIT_FIELDS=1` `DOCS_UI_SPLIT_FORM=1` `DOCS_OLD_MATERIAL_EXCLUDED_REMOVED=1` `VERSION_139_HAS_ADJUST_TYPE=1` | 任一文档仍含旧口径 `不参与加价补差` 或缺少新字段/标签文案；cases RS-12 缺 `列表待补差与详情/后端同口径`（列表同公式说明缺失）；002ef21c3 `VERSION` 非 1.0.139 或表单缺失 `adjust_type`；任一 token 不满足期望 |

### Assertions

- headers：每条合同产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3662`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 14 个；R2 5 个；R3 13 个；R4 8 个；R5 3 个；R6 7 个）。
- ID set：见各合同行 assertion 列；负例 token `SPLIT_NEGATIVE_RED=1`、`SPLIT_UI_NEGATIVE_RED=1`、`MYREPAIRS_SPLIT_NEGATIVE_RED=1` 与 `MIGRATION_NEGATIVE_MISSING_DETECTED=1` 必须为 1 才证明断言可捕获回退；R4 `MYREPAIRS_ESLINT_INCLUDED=1` 与 `MYREPAIRS_REGRESSION_INCLUDED=1` 必须为 1 证明 MyRepairs 纳入 ESLint/回归。
- language：用户文案中文逐字断言（R3 `工时费（元）`、`物料费（元；材料/配件费，可空）`、`新总价（工时费+物料费）`、`加价后工时费`、`加价后物料费`、`新总价`、`待决定：继续需补差价 ¥100.00`；R6 文档 `新工时费`/`新物料费`/`加价后工时费`/`加价后物料费`/`列表待补差与详情/后端同口径`）。
- derived values：R1 数值见 G0 R1 行；R2 列名/版本精确匹配且过滤后登记集合恰 2 条；R3 总额 `25000+10000=35000` 显示 `¥350.00`、补差 `35000-(20000+5000)=10000` 显示 `¥100.00`；MyRepairs 拆分 `待决定：继续需补差价 ¥100.00`（旧公式 `¥150.00` 必须不出现）、历史 `adjusted=30000`/`quote_repair=20000` 显示 `¥100.00`；布尔 token 为 1；退出码 token 为 0。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3662` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
- negative：见各 G0 行 negative 列；任一反例出现即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3662.sh r1` | `docs/evidence/3662/R1-backend-adjust-split.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_ADJ_SPLIT_TEST_EXIT=0` `ADJ_SPLIT_PAIR_REQUIRED=1` `ADJ_SPLIT_LABOR_REQUIRED=1` `ADJ_SPLIT_NEGATIVE_REJECTED=1` `ADJ_SPLIT_SUM_MISMATCH=1` `ADJ_SPLIT_DIFF_FROM_TOTAL=1` `ADJ_SPLIT_OPTIONAL_ACCEPT_SETTLE=1` `ADJ_SPLIT_OPTIONAL_DECLINE_ORIGINAL=1` `ADJ_SPLIT_MANDATORY_ACCEPT_SETTLE=1` `ADJ_SPLIT_MANDATORY_DECLINE_BASE=1` `ADJ_SPLIT_DETAIL_FIELDS=1` `ADJ_SPLIT_TIMELINE_NOTIFY=1` `LEGACY_QUOTE_MATERIAL_COMPAT=1` `SPLIT_NEGATIVE_RED=1` | 同左 | 任一校验未 40002/错误落库、补差误用旧公式、accepted 结算双计原物料、optional 拒绝误用加价、mandatory 拒绝误用新物料或全额退款、legacy payload 被拒或拆分列非 NULL、详情/时间线/通知缺构成、负例不判红、测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3662.sh r2` | `docs/evidence/3662/R2-migration-artifacts.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MIGRATION_TEST_EXIT=0` `MIGRATION_ARTIFACT_LABOR=1` `MIGRATION_ARTIFACT_MATERIAL=1` `MIGRATION_PAIRED=1` `MIGRATION_NEGATIVE_MISSING_DETECTED=1` | 同左 | 工件登记缺失/版本错/登记列名改错（arts 长度或列集合断言失败）、scratch schema 下 `verifyArtifacts` 未对真实缺失列报错、合成缺失列误通过、旧“仅遍历登记”负例不触发 `verifyArtifacts` 仍绿、up/down 不成对或列名不对称、迁移测试非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3662.sh r3` | `docs/evidence/3662/R3-adjust-split-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`SPLIT_UI_TEST_EXIT=0` `TECH_SPLIT_FIELDS_VISIBLE=1` `TECH_SPLIT_TOTAL_DISPLAY=1` `TECH_SPLIT_OPTIONAL_PAYLOAD=1` `TECH_SPLIT_MANDATORY_VALIDATION=1` `TECH_SPLIT_MANDATORY_PAYLOAD=1` `USER_SPLIT_BREAKDOWN_VISIBLE=1` `USER_SPLIT_DIFF_FROM_TOTAL=1` `USER_SPLIT_LEGACY_COMPAT=1` `MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1` `MYREPAIRS_LEGACY_COMPAT=1` `MYREPAIRS_SPLIT_NEGATIVE_RED=1` `SPLIT_UI_NEGATIVE_RED=1` | 同左 | 表单仍单输入/缺物料费、总价或 payload 错、必选缺 incurred 仍提交、详情缺拆分行或补差按旧公式、MyRepairs 拆分待补差仍按旧公式显示 `¥150.00` 而非 `¥100.00`、MyRepairs 历史夹具回归失败/被要求 split 字段、NaiveSplitForm 或旧公式负例不红、vitest 非 0 → 对应 token 反向 | dev |
| R4 | `bash scripts/verify-3662.sh r4` | `docs/evidence/3662/R4-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `MYREPAIRS_ESLINT_INCLUDED=1` `MYREPAIRS_REGRESSION_INCLUDED=1` | 同左 | 任一 ESLint/vitest/构建非 0；ESLint no-undef 非 0；ESLint 文件列表未包含 `MyRepairs.jsx`/`utils/repairService.js`；定向回归未执行 `repair-service-adjust-split-3662.test.jsx` 的 MyRepairs 用例或 `repair-merchant-tech-3613.test.jsx`；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令 → 不允许 | dev |
| R5 | `bash scripts/verify-3662.sh r5` | `docs/evidence/3662/R5-backend-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `BINDMSG_REGRESSION_EXIT=0` | 同左 | 编译失败、既有旧 payload 加价/2116/通知/时间线/bind 回归失败、3662 新测试失败 → 对应 token 反向 | dev |
| R6 | `bash scripts/verify-3662.sh r6` | `docs/evidence/3662/R6-docs-version-check.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOCS_VERSION_CHECK_EXIT=0` `DOCS_CASES_SPLIT_LABOR_MATERIAL=1` `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1` `DOCS_API_SPLIT_FIELDS=1` `DOCS_UI_SPLIT_FORM=1` `DOCS_OLD_MATERIAL_EXCLUDED_REMOVED=1` `VERSION_139_HAS_ADJUST_TYPE=1` | 同左 | 任一文档缺新字段/标签文案、cases RS-12 缺 `列表待补差与详情/后端同口径` 或仍含旧句 `不参与加价补差`；1.0.139 `VERSION` 不匹配或表单缺 `adjust_type` → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3662/R1-backend-adjust-split.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3662/R2-migration-artifacts.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3662/R3-adjust-split-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3662/R4-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3662/R5-backend-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3662/R6-docs-version-check.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

Rev 2 要求：6 个产物均须在**新的 fix commit** 之后于干净工作树重跑 `bash scripts/verify-3662.sh all` 重新生成（首行 provenance 的 commit 为新 fix commit，dirty=false）；`evidence.json` 的 `commit`/`build` 与 6 个产物首行一致，`plan_sha256` 对应 Rev 2 `docs/evidence/3662/plan.md`；不得沿用 Rev 1 旧 commit 产物。

## Input Truth & Tool Preflight

- **Source of truth（唯一权威，Rev 2 基线为 `origin/issue-3662`，Rev 1 fix `7b52d8765` / evidence `1f0817fd1`）**：① 表单实现 = `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`（当前 splits 已落）；② 后端加价/补差/结算 = `backend/handlers/repair_service.go:59-128,1429-1645`；③ 模型 = `backend/models/models.go`（`QuoteRepairCents`/`QuoteMaterialCents`/`AdjustedQuoteCents`/`IncurredRepairCents`/`AdjustType`/`AdjustNote`/`AdjustLaborCents`/`AdjustMaterialCents`）；④ 迁移体系 = `backend/database/migrations/20261219001_repair_service_adjust_split_3662.*` + `backend/database/db.go`（`defaultMigrationArtifacts` 已登记两列），最新版本 `20261219001`；⑤ 详情展示 = `frontend-mobile/src/pages/RepairServiceDetail.jsx:470-560,724-800`（已用内联 `splitAdjust`/`adjustDiff`，Rev 2 改消费共享 helper）；⑥ 顾客列表 = `frontend-mobile/src/pages/MyRepairs.jsx:203-289`（`svcTodo` L207-210 仍用旧补差公式，Rev 2 修复）；⑦ 共享工作台 = `frontend-mobile/src/components/TechRepairSections.jsx:311-337`（复用同一表单，无需改）；⑧ 迁移可证伪测试 = `backend/database/db_artifacts_3662_test.go:31-38`（旧负例仅遍历登记，Rev 2 改 scratch schema + `verifyArtifacts`）；⑨ 路由注册 = `backend/main.go`（`POST /api/repair-services/:id/adjust` 等，`scripts/api-endpoint-check.sh --extract` 可复现）；⑩ 文档权威 = `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`；⑪ 1.0.139 源码事实 = `git show 002ef21c3:VERSION` 与 `git show 002ef21c3:frontend-mobile/src/components/RepairServiceAdjustForm.jsx`。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认工作分支基于 `origin/issue-3662`（当前 tip `1f0817fd1`，含 Rev 1 产品/文档/证据提交），查看 `git log -8 --oneline origin/develop..origin/issue-3662`；复核 `MyRepairs.jsx:207-210` 仍为旧公式、`db_artifacts_3662_test.go:32-39` 仍为旧负例（若已被修复则按 `root_cause: plan_stale` 回报，不重复改动/不覆盖）；确认 `MyRepairs.jsx` 与 `utils/` 无并发冲突；若分支被他人推进或迁移文件被改，按 `root_cause: plan_stale` / `metadata_defect` 走 `scripts/escalation_router.sh` 进入 `accepted + needMore`，不覆盖、不擅自改号。
- **文档差异**：Rev 1 已把三份核心文档更新为目标拆分口径（`origin/issue-3662`），Rev 2 仅补 `docs/cases/repair-service.md` RS-12 列表条目「列表待补差与详情/后端同口径」并同步 R6；`docs/topics/iam/iam.md` 是外部 symlink 不改；`docs/cases/h5-weapp-differences.md` 不改（共享 `.jsx` 无新增差异）；`README.md` 无维修服务加价字段描述，无需同步。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/adjust` | `backend/main.go`；`RepairServiceHandler.Adjust` | 加价申请（新增 split 字段校验、落库、时间线/通知） |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go`；`RepairServiceHandler.AdjustAccept` | 顾客接受加价（补差金额用新公式） |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go`；`RepairServiceHandler.AdjustDecline` | 顾客拒绝（结算分支与拆分字段交互） |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go`；`RepairServiceHandler.Dispatch` | 发回结算（验证不双计物料/legacy 兼容） |
| `GET /api/user/repair-services/:id` | `backend/main.go`；`RepairServiceHandler.Get` | 详情响应含 `adjust_labor_cents`/`adjust_material_cents` |
| `POST /api/repair-services/:id/quote` | `backend/main.go`；`RepairServiceHandler.Quote` | 建单夹具初始报价含 material/logistics |
| `POST /api/repair-services/:id/complete` | `backend/main.go`；`RepairServiceHandler.Complete` | 测试流程从 repairing 到 done_repair 再 dispatch |

  `bash scripts/api-endpoint-check.sh --check tmp/plan-3662.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；实际 apply 时以 `docs/evidence/3662/plan.md` 为准复检。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部（文件列表已加入 `frontend-mobile/src/pages/MyRepairs.jsx`），`WARN:CHECK_CAP dropped=...` 未选模块不打开并按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机 WebView；R3 用真实 `render(`/`fireEvent`/`waitFor`/`screen` 验证共享 JSX 的 DOM 可见性与请求调用（含 `MyRepairs` 列表），R4 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；R2 的 scratch PostgreSQL 测试依赖 `POSTGRES_*` 测试库环境（与 R1 相同），环境缺失时 token 缺失即 FAIL；真实真机/H5 浏览器复测与 1.0.139 真机版本复核归 accept 后人工验收清单（部署侧/人工项，不在本单运行）。
- **数据初始化/执行顺序（Rev 2，继续 `issue-3662` 分支）**：① 先补 `docs/cases/repair-service.md` RS-12 列表同口径一句（Rev 1 其他文档已在分支，复核不回退）→ ② 新增 `frontend-mobile/src/utils/repairService.js`（`adjustPendingDiff`）→ ③ `RepairServiceDetail.jsx` 改用 `adjustPendingDiff`（保留 `splitAdjust` 展示分支）+ `MyRepairs.jsx` 的 `svcTodo` 改用 `adjustPendingDiff`（删除旧公式）→ ④ 扩展 `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx` 新增 MyRepairs 拆分/历史/负例用例与 token → ⑤ 重写 `backend/database/db_artifacts_3662_test.go` 的 `TestMigrationArtifacts3662DetectsMissing` 为 scratch schema + `verifyArtifacts` 可证伪负例并输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1` → ⑥ 更新 `scripts/verify-3662.sh`（r2 解析新 token；r3 提取 `MYREPAIRS_*`；r4 eslint 四文件 + 四测试 + 计算 `MYREPAIRS_ESLINT_INCLUDED`/`MYREPAIRS_REGRESSION_INCLUDED`；r6 检查 `列表待补差与详情/后端同口径` 输出 `DOCS_CASES_LIST_DIFF_SAME_SOURCE`）→ ⑦ 新 fix commit（产品+文档+测试+脚本）后在干净 worktree 运行 `bash scripts/verify-3662.sh all` 刷新 R1–R6 产物（provenance commit = 新 fix commit）→ ⑧ 刷新 `docs/evidence/3662/plan.md`（Rev 2 快照）、`docs/evidence/3662/evidence.json`（commit=新 fix commit，合同行 command/assert/expected/negative 逐字对齐本计划，`pass=true`）与 `docs/evidence/3662/pre-ready-3662.json`（`/work` 调用 `pre-ready-check.sh`，持久 gate 报告入库），提交证据并推送 `issue-3662`；不得只改 evidence.json build/commit 冒充新证据。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 字段口径（Architect 依 Issue「像初始报价一样拆分工时费与物料费」锁定）：`adjust_labor_cents` = 新工时费（绝对新值，拆分请求 `>0`）、`adjust_material_cents` = 新物料费（绝对新值，拆分请求 `>=0`）；`new_quote_cents` 保持 `binding:"required"` 且拆分请求必须等于两者之和；旧 payload（两字段均缺）保持 #3622 旧语义；字段命名采用 Issue 建议的 `adjust_labor_cents` / `adjust_material_cents` | Architect | 已锁定：R1 校验/落库/补差断言与 R3 表单 payload 断言 | 若 Owner 要求改为「增量/delta」口径或其它字段名 → 回 Architect 出 Rev 3，不在实现中自改 |
| D2 补差/结算口径：拆分补差 = `max(0, 新总价 − (quote_repair + quote_material))`；拆分 accepted 结算 = `adjust_labor + adjust_material + legs`（不重复加原 `quote_material`）；可选拒绝 = `quote_repair + quote_material + legs`；必选拒绝 = `incurred + quote_material + legs`；旧记录/旧 payload 保持原公式；**Rev 2：顾客「我的维修服务」列表待补差必须与详情/后端同源（共享 `adjustPendingDiff`），不得在 MyRepairs 内联旧公式** | Architect（依 RS-06/RS-08 与避免双计物料；Round 1 审计 Bug 1） | 已锁定：R1 数值 token（39000/40000/1000、29000/1000、15000/15000）、`SPLIT_NEGATIVE_RED=1`、R3 `MYREPAIRS_SPLIT_DIFF_FROM_TOTAL=1` / `MYREPAIRS_LEGACY_COMPAT=1` / `MYREPAIRS_SPLIT_NEGATIVE_RED=1` | 若发现公式与既有冻结合同冲突 → `root_cause: plan_gap` 升级，不擅自改断言 |
| D3 兼容策略：旧客户端（1.0.139 及更早）无拆分字段的 payload 必须继续被接受并落旧形状（拆分列 NULL）；历史行不回填、不数据迁移；详情/结算/展示/MyRepairs 列表对拆分与历史行分派 | Architect | 已锁定：R1 `LEGACY_QUOTE_MATERIAL_COMPAT=1`、R3 `USER_SPLIT_LEGACY_COMPAT=1` / `MYREPAIRS_LEGACY_COMPAT=1`、R5 旧 #3622/#2116 回归 | 严禁拒绝旧 payload 或强制历史行补字段 |
| D4 展示文案：表单精确标签 `工时费（元）` / `物料费（元；材料/配件费，可空）` / `新总价（工时费+物料费）`；详情拆分行 `加价后工时费` / `加价后物料费` / `新总价`，历史行保留 `加价后修理费` / `新修理费总价`；MyRepairs 列表待补差文案保持 `待决定：继续需补差价 ¥X`（拆分/历史均显示 `¥100.00`）；响应卡补差使用新公式 | Architect | 已锁定：R3 渲染断言与 R6 文档断言 | 文案变更需同步计划与测试，否则不得接受实现 |
| D5 文档先行与语义权威：本计划采用 `target_semantics`（Issue 2026-12-19 需求为目标口径；文档旧句为 `historical_baseline` 对照）；`[Core Update Required]`：Rev 1 已更新 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`；Rev 2 补齐 `docs/cases/repair-service.md` RS-12 `列表待补差与详情/后端同口径（拆分 vs 历史）`，不改 symlink/H5-weapp 差异文档 | Architect | 已锁定：R6 静态 token（含 `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1`） | 文档未先改 → `/work` 不进入代码实现（Core Update 为前置步骤） |
| D6 1.0.139 报错核对：commit 002ef21c3 已证 VERSION=1.0.139 且表单含 `adjust_type`；代码范围只做静态复核，真机版本复核/缓存强刷验证为部署侧人工项；若在 `v1.0.002ef21c3` 仍复现，按新缺陷另立 Issue（不阻塞本单） | Architect | 已锁定：R6 `VERSION_139_HAS_ADJUST_TYPE=1`；Out of Scope 记录人工项 | 真机复核失败不让本单静默掩盖，在 Work Summary/验收清单标注并另立缺陷单 |
| D7 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` 为宽泛/流程/规模标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已选并读取 `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `frontend-diag`；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D8 范围：不改 PC 后台/其它维修流程/初始报价端点语义；不新增页面/路由/weapp 薄壳；Rev 2 仅新增共享纯函数 `frontend-mobile/src/utils/repairService.js` 并修改 `MyRepairs.jsx` / `RepairServiceDetail.jsx` 消费、`db_artifacts_3662_test.go` 负例、R2/R3/R4/R6 断言与 `docs/cases/repair-service.md` RS-12 一句；不运行全量 `go test ./...`/`npm run smoke` 作为行级证据（由批次 gate 承担）；不执行预生产发布、真机/浏览器人工验收 | Architect（依 Issue、Round 1 审计与最小增强范围） | 已锁定：Out of Scope 逐项列出；R1–R6 行级证据 | 发现阻塞项回 Architect 扩展计划 |
| D9 Rev 2 审计回补范围：仅落实 Escalation Packet #3662（Bug 1 MyRepairs 同源补差公式收敛 + Bug 2 R2 负例可证伪性）及由此必需的共享 helper/R2/R3/R4/R6 证据刷新；D1–D8 业务口径与验收期望不变，允许同一修复轮完成并重跑全部行级证据（R1–R6 均刷新 provenance）；不修改既有 `backend/handlers/repair_service_adjust_3622_test.go` 旧 payload 断言、不修改 `repair-merchant-tech-3613.test.jsx` 既有断言 | Architect（依 Round 1 审计 comment #3 与 escalation comment #4） | 已锁定：R2 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`、R3 `MYREPAIRS_*` 三 token、R4 `MYREPAIRS_ESLINT_INCLUDED=1`/`MYREPAIRS_REGRESSION_INCLUDED=1`、R6 `DOCS_CASES_LIST_DIFF_SAME_SOURCE=1` | 若需改变 D1–D8 业务口径 → 回 Architect 出 Rev 3；若实现遗漏任一 Round 1 Bug → `/fixreview` 不进入 ready |

## Out of Scope

- 不修改 PC 后台维修服务列表/表单（`RepairServiceHandler` 摘要列、PC 前端 `MerchantRepairList.jsx` 的加价后修理费展示）与其它维修流程（v3 租赁乐器维修、保修维修）。
- 不修改初始报价表单/接口语义（`RepairServiceQuoteForm.jsx`、`Quote` 端点仅保留原行为；只更新文档中物料费参与加价补差的说明）；不修改 #3657 已完成的顾客/员工按钮门控与 `TechRepairSections.jsx`；不修改 `frontend-mobile/src/pages/MyRepairs.jsx` 除 `svcTodo` `adjust_pending` 补差公式外的分组/排序/tab/维修工单逻辑；不修改既有 `frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx`（Rev 2 仅将其作为 R4 回归测试运行）。
- 不新增/修改 API 路由、页面、weapp 薄壳、`app.config.ts`；不新增平台专属或本机专属文件；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增可接受差异）。
- 不做历史数据回填/数据迁移（`adjust_labor_cents`/`adjust_material_cents` 对历史行保持 NULL，按旧口径读取）；不修改生产/预生产数据库。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）；不执行预生产发布/部署、真实微信真机/H5 人工复测、以及 1.0.139 真机版本复核（部署侧人工验收另走 accept 后 `ops-followup.sh` 清单）。
- 不修改既有 `backend/handlers/repair_service_adjust_3622_test.go` 的旧 payload 断言（保持兼容回归）；不修改 `bindmsg` 绑定标签（无新增 binding required 字段）；不改 `repair_service.go` 中 `repair_service_test.go` 既有测试语义（仅新增 3662 测试）。

### Workload

- Size: L
- Basis: Rev 1 已落地后端模型+迁移+工件+handler 改动（3 文件 + 2 迁移 + 2 测试）、前端共享表单+详情页面（2 文件 + 2 page-smoke 测试）、三份核心文档 Core Update、1 个证据 runner（6 行合同、6 个证据产物）；Rev 2 追加共享纯函数 helper（1 新文件）+ MyRepairs.jsx 修复 + Detail 改用 helper + page-smoke 新增 MyRepairs 三 token 用例 + 数据库 scratch 可证伪负例 + R2/R3/R4/R6 脚本/令牌扩展 + cases 文档一句 + 全部证据在 fix commit 后刷新；含 1 个数据库迁移与兼容分支，文件数与证据面仍为 L
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/models/models.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_adjust_split_3662_test.go`
- `backend/database/migrations/20261219001_repair_service_adjust_split_3662.up.sql`
- `backend/database/migrations/20261219001_repair_service_adjust_split_3662.down.sql`
- `backend/database/db.go`
- `backend/database/db_artifacts_3662_test.go`
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/src/pages/MyRepairs.jsx`
- `frontend-mobile/src/utils/repairService.js`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`
- `scripts/verify-3662.sh`

文档（Core Update）：

- `docs/cases/repair-service.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3662/plan.md`
- `docs/evidence/3662/R1-backend-adjust-split.txt`
- `docs/evidence/3662/R2-migration-artifacts.txt`
- `docs/evidence/3662/R3-adjust-split-ui.txt`
- `docs/evidence/3662/R4-mobile-build-regression.txt`
- `docs/evidence/3662/R5-backend-regression.txt`
- `docs/evidence/3662/R6-docs-version-check.txt`
- `docs/evidence/3662/evidence.json`
- `docs/evidence/3662/pre-ready-3662.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*



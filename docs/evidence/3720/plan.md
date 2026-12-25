## Accepted Plan (Rev 3)

Issue: #3720 — [Follow-up of #3681][Enhancement][维修服务] 加价表单应支持修改物流费（当前仅工时费+物料费）
Checks-Index: v1
Tags: enhancement, code:go, code:js, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:M" --files "backend/models/models.go,backend/database/db.go,backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.up.sql,backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.down.sql,backend/database/db_artifacts_3720_test.go,backend/handlers/repair_service.go,backend/handlers/repair_service_adjust_logistics_3720_test.go,backend/handlers/repair_service_adjust_baseline_3681_test.go,frontend-mobile/src/utils/repairService.js,frontend-mobile/src/components/RepairServiceAdjustForm.jsx,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx,frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx,scripts/verify-3720.sh,docs/cases/repair-service.md,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/spec/database/database.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` 为流程/规模标签（登记于 Decision Lock D6）；`WARN:CHECK_CAP dropped=...` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`（含 `frontend-diag.md` 等；本单无 JS 运行时报错/白屏/Console 错误触发）。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `go build/test`、`npm`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成（light-heavy.md）。

> **核心文档一致性**：已读 `AGENTS.md` `## Core Documents`、`docs/spec/features.md`（无维修服务加价字段描述）、`docs/spec/api/api.md` §7.15.3/§7.15.5/§7.15.9/§7.15.10、`docs/spec/ui/ui.md` §3.25、`docs/cases/repair-service.md` RS-06/RS-08/RS-11/RS-12/RS-API。任务 body 未含 `## Core Update` / `## 核心修改` 章节，但本单新增「加价后物流费」字段/界面输入与全量总价口径，会改变上述核心文档记录的口径 → 按 `[Core Update Required]` 处理，先改文档再改代码（见 `## Core Update`）。不改 `docs/topics/iam/iam.md`（symlink）与 `docs/cases/h5-weapp-differences.md`（两端共用同一 `.jsx`，无新增可接受差异）；`README.md` 无维修服务加价字段描述，无需同步。

> Rev 2（plan_gap 修订，来自 Round 1 audit REJECT / FIXREVIEW_ESCALATION）：① 修正 R2 计划算术矛盾——详情拆分与 MyRepairs 补差由 `¥150.00` / `15000` 统一改为 `¥130.00` / `13000`（fixture `quote 20000/5000/5000` 原全量 30000 + `adjust 25000/10000/8000` + `adjusted_quote 35000` → 新全量 43000 − 原全量 30000 = 13000；回落仍 `¥100.00` / `10000`；**不改产品代码/测试中的 `¥130.00` 口径，不得改成 `¥150.00`**）。② 锁定 Bug 2 契约（选项 a，匹配当前 handler）：旧 payload（非拆分）**显式传入** `adjust_logistics_cents` 时落库非 NULL，未传时为 NULL 并回落 `quote_logistics_cents`；同步修正 API/cases 文档措辞、计划文案与 R1 显式覆盖断言（`ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1`）。③ 同步 `docs/evidence/3720/plan.md` 到本 Rev 2，刷新 `plan_sha256` / `docs/evidence/3720/evidence.json` / `pre-ready-3720.json`，重生成 R1–R5 并重跑 pre-ready gate。Issue 预置 `size:M`，本计划按 `docs/ops/workload-sizing.md` rubric 重估为 **L**（数据库迁移 + API/DB 契约 + 多文件），`accept` 时由脚本更新 `size:*` 标签（见 Workload）。
> Rev 3（merge 集成修复，Round 2 audit Merge Blocker）：合并 `origin/develop` 后重编号迁移 `20261224001` → `20261225001_repair_service_adjust_logistics_3720`（`20261224001` 已被 #3727 占用，避免 `golang-migrate` 版本冲突；#3727 最终为 `20261224001` + `20261224002_rename_service_address_to_return_address`）；同步 `db.go` / `db_artifacts_3720_test.go` / plan / evidence / gate。集成 #3719 表单预填与数字输入（labor/material 保持 `prefillYuanText`、物流费 `formatCents` 两位小数、三个金额输入均用 `amountInputProps`）、#3718 双合计标签（`新总价（不含物流费）` / `加价后合计（含物流费）`，后者按有效物流费 `adjust_logistics_cents ?? quote_logistics_cents` 计算）与 #3727 地址/术语，保留全部既有行为；无验收矩阵行/Evidence Contract token 变更；刷新证据与 pre-ready gate。

## 0. 现状与真值核对（只读，baseline `9e2466621` / `develop`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 共享加价表单只有「新工时费（全量，含原价）」「新物料费（全量，含原价，可空）」，无物流费输入；payload 只含 `new_quote_cents` / `adjust_labor_cents` / `adjust_material_cents` / `adjust_type` / `adjust_note` /（必选）`incurred_cents` | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:34-178`；`grep -n "物流" frontend-mobile/src/components/RepairServiceAdjustForm.jsx` 无命中 | Issue 背景现象；调用方 `TechRepairSections.jsx:369-377` 与 `RepairServiceDetail.jsx:1086-1094` 只传 `serviceId`/`baseLaborCents`/`baseMaterialCents` |
| F2 | 后端 `Adjust` 请求结构体无物流费字段；拆分校验 `new_quote_cents = labor + material`；下限 `baseTotal = quote_repair + quote_material`；落库 `adjusted_quote_cents = new_quote_cents`、`adjust_labor_cents`、`adjust_material_cents`；时间线/通知文案只含工时费/物料费/新总价 | `backend/handlers/repair_service.go:1540-1760`（结构体 1541-1548、下限 1641-1652、updates 1653-1676、diff 1684-1693、文案 1698-1746、响应 1747-1759） | Issue 期望 1/2/3；需新增物流费字段并同步文案 |
| F3 | 模型无加价后物流费列；`quote_logistics_cents` 仅初始报价物流预估（bigint，可空）；`RepairRequest` 已在 `modelsToValidate` 启动列校验清单内；迁移最新版本 `20261222001`（`instrument_org_backfill_3246`） | `backend/models/models.go:709-720`；`backend/database/db.go:523-527`（`defaultMigrationArtifacts` 已登记 #3622 的 `adjust_type`/`adjust_note`、#3662 的 `adjust_labor_cents`/`adjust_material_cents`）、`db.go:735`（`&models.RepairRequest{}`）、`backend/database/migrations/` 目录最大前缀 `20261222001` | 需新增列 `adjust_logistics_cents`（迁移 `20261225001`）+ `defaultMigrationArtifacts` 登记 + 迁移测试；`validateModelColumns` 自动校验新列存在 |
| F4 | 补差公式（adjust_pending）：拆分 = `max(0, (adjust_labor + adjust_material) − (quote_repair + quote_material))`；旧 payload/历史 = `max(0, adjusted_quote_cents − quote_repair)`；均不含物流费 | `backend/handlers/repair_service.go:123-154`（`repairServicePaymentAmount`），`wechatpay_prepay.go:296`、`payment_calculate.go:241` 复用同一权威函数 | Issue 期望 3「补差价计算…使用新物流费」；统一为全量公式，旧记录回落结果与旧公式等价 |
| F5 | 结算：`actual = repairServiceActualCents(rr, legsTotal) − couponDiscount`，拆分 accepted = `adjust_labor + adjust_material + legsTotal`（`legsTotal = Σrepair_logistics_fees.amount_cents + dispatch logistics_fee_cents`）；`prepaid = Σ paid records`（含初始 `quote_logistics_cents` 与加价补差）；可选拒绝继续 = 原报价 + 原物料 + legs；必选拒绝 = `incurred + 原物料 + legs` | `backend/handlers/repair_service.go:177-215,1938-1960,2014-2062`；`docs/cases/repair-service.md:185-198` | 物流调整只通过「新全量总价 − 原全量总价」补差进入 prepaid；发回结算仍以实际分段物流 `legsTotal` 对账（预估 vs 实填多退少补）；拒绝分支不收取调整后物流费 |
| F6 | 移动端详情：拆分费用明细展示 `加价后工时费`/`加价后物料费`，响应卡展示 `新总价` = `adjusted_quote_cents`；`MyRepairs` adjust_pending 提示「待决定：继续需补差价 ¥X」来自 `adjustPendingDiff`；工作台 `svcAmount` 用 `adjusted_quote_cents`（当前为死代码，未被引用） | `frontend-mobile/src/pages/RepairServiceDetail.jsx:587-603,820-855`；`frontend-mobile/src/pages/MyRepairs.jsx:363-368`；`frontend-mobile/src/utils/repairService.js:3-24`；`frontend-mobile/src/components/TechRepairSections.jsx:27-31`（`grep -n svcAmount` 仅定义行） | 详情「新总价」须改为全量含物流；列表补差须含物流调整；工作台 `svcAmount` 同步修正 |
| F7 | 既有测试夹具与断言：`setup3662RepairingOrder(20000,3000,5000)` 基准目前断言错误消息 `¥230.00`；前端 #3681 表单测试断言 base 行 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`；前端 #3662 详情拆分夹具断言 `新总价` `¥350.00`（`quote_logistics_cents=5000`）；`repair-service-adjust-3622.test.jsx`、`repair-service-detail-3657/3661`、`merchant-tech-3613` 等为回归 | `backend/handlers/repair_service_adjust_baseline_3681_test.go:55,69`；`frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx:47,61`；`frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx:153-163`；`backend/handlers/repair_service_adjust_split_3662_test.go:29-53`、`repair_service_adjust_3622_test.go` | 需列「被翻转的既有断言」并新增 #3720 测试；既有公式在未传 `adjust_logistics_cents` 时回落等价，除上述金额/文案外不翻转 |
| F8 | 文档现状：cases RS-06 基准写 `quote_repair_cents + quote_material_cents`、请求字段无 `adjust_logistics_cents`；api §7.15.9 同口径、§7.15.10 补差/结算公式无物流；ui §3.25 表单描述无物流费输入；database.md §2.32 `repair_requests` 列清单缺 `adjust_type`/`adjust_note`/`adjust_labor_cents`/`adjust_material_cents` | `docs/cases/repair-service.md:146-176,245-246,265,313`；`docs/spec/api/api.md:5293,5310-5345`；`docs/spec/ui/ui.md:3651`；`docs/spec/database/database.md:935-981` | Core Update 同步四份文档（见 `## Core Update`） |
| F9 | 路由已注册（不新增/不修改）：`POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`、`GET /api/user/repair-services/:id`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/complete`、`POST /api/repair-services/:id/dispatch` | `backend/main.go:700,698,703,704,856,861,862`；`bash scripts/api-endpoint-check.sh --extract` | 端点表核对见 Input Truth；本单不新增路由 |
| F10 | 既有历史加价记录（`adjust_labor_cents`/`adjust_material_cents` 为 NULL 的旧 payload 记录，以及将来 #3720 之前已存在的拆分记录）无 `adjust_logistics_cents` 值；兼容规则必须是 NULL 回落 `quote_logistics_cents`（nil→0），不回填数据 | `backend/models/models.go:715-720`；`docs/cases/repair-service.md:161`；`frontend-mobile/src/utils/repairService.js:3-13` | Issue 期望 4「兼容历史加价记录（无新物流费字段时沿用原 quote_logistics_cents）」 |
| F11 | 当前 handler（`origin/issue-3720` @ `a2c5fc454`）对旧 payload（非拆分）**显式传入** `adjust_logistics_cents` 时同样落库非 NULL（与 `splitPresent` 无关）；`docs/spec/api/api.md` §7.15.9 曾写「旧 payload 落库两拆分列与新物流列为 NULL」与实现不一致（Round 1 Audit Bug 2）；`docs/spec/api/api.md` §7.15.3 也写「历史/旧 payload 为 null」 | `backend/handlers/repair_service.go:1708-1713`；`docs/spec/api/api.md:5280,5326`；`docs/cases/repair-service.md:162` | Rev 2 锁定契约选项 (a)：旧 payload 显式传入即落库、未传为 NULL 回落；改 docs 措辞 + R1 显式覆盖测试（不改 handler 语义） |

## 1. 实现设计（实现前锁定）

### 1.1 业务口径与字段关系（Decision Lock D1–D5）

1. **新增字段**：`repair_requests.adjust_logistics_cents bigint NULL`（模型 `AdjustLogisticsCents *Cents`，json `adjust_logistics_cents`）——**加价后新物流费（全量绝对值，含原报价物流预估；分）**。与 `quote_logistics_cents` 的关系：
   - `quote_logistics_cents` = 初始报价的物流费预估，**保持不变**（初始支付金额仍 = 修理费 + 物料费 + 物流费预估）；
   - `adjust_logistics_cents` = 本次加价记录中的新物流费（全量，非增量）；NULL 表示「未调整/历史记录/旧 payload 未提交该字段」→ **有效加价后物流费回落 `quote_logistics_cents`（nil→0）**；旧 payload（非拆分）**显式传入** `adjust_logistics_cents` 时落库非 NULL 并参与补差/详情/列表有效物流费（Rev 2 契约选项 a，匹配当前 handler）。
2. **全量口径定义**（拆分加价）：
   - `new_quote_cents` 保持既有语义 = **新修理费总价** = `adjust_labor_cents + adjust_material_cents`（不含物流费）；
   - 有效加价后物流费 `effectiveLogistics` = `adjust_logistics_cents`（请求已提交时）否则 `quote_logistics_cents`（nil→0）；
   - **全量新总价** = `new_quote_cents + effectiveLogistics` = 新工时费 + 新物料费 + 新物流费；
   - **原报价全量合计** = `quote_repair_cents + quote_material_cents + quote_logistics_cents`（各项 nil→0）；
   - 旧 payload（无拆分字段）：`new_quote_cents` 仍是旧口径新修理费（不含原物料费），全量新总价 = `new_quote_cents + quote_material_cents + effectiveLogistics`。
3. **下限校验（前后端一致，#3681 语义扩展为全量含物流）**：
   - 全量新总价 `<` 原报价全量合计 → 拒绝（等于允许；允许内部结构调整：单项低于原报价/预估仅提示，不拦截）；
   - 后端 40002 文案：`新总价不能低于原报价合计（¥<原报价全量合计元>）`；前端红字同文；金额随原报价含物流费而增大（如 20000+3000+5000 → `¥280.00`）；
   - 旧 payload 未传 `adjust_logistics_cents`：`effectiveLogistics = quote_logistics_cents`，公式化简为 #3681 旧等价判定（拆分：`new_quote_cents >= quote_repair + quote_material`；旧 payload：`new_quote_cents >= quote_repair`）。
4. **补差（adjust_pending）**：统一 = `max(0, 全量新总价 − 原报价全量合计)`；拆分请求即 `(adjust_labor_cents + adjust_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents)`；旧 payload/历史记录即 `(adjusted_quote_cents + quote_material_cents + effectiveLogistics) − (quote_repair_cents + quote_material_cents + quote_logistics_cents)`；未传新字段时等价于 #3662/#3681 旧公式（物流项抵消）。
5. **发回结算**：
   - 接受（拆分 accepted）：用户补差已包含物流差额，`prepaid` 变为 `initial(quote_repair + quote_material + quote_logistics) + diff = adjust_labor + adjust_material + effectiveLogistics`；`actual` 仍 = `adjust_labor + adjust_material + legsTotal`（`legsTotal` = 各段实际物流实填 + 发回末段 `logistics_fee_cents`），因此结算按「新物流费预估 vs 实际分段物流」多退少补（例：新物流 8000、发回实填 8000 → `actual = prepaid` 无退补；旧公式会错算）。
   - 拒绝可选增项：不收取调整后物流费，`prepaid` 保持原报价全量（含原 `quote_logistics_cents`），`actual = quote_repair + quote_material + legsTotal`；拒绝必选加价：`actual = incurred_repair_cents + quote_material + legsTotal`，同样不使用调整后物流费（两份拒绝分支与 #3622/#3662 一致，仅验证不被新字段污染）。
6. **错误/校验**：新增 40002 `物流费不能为负`（`adjust_logistics_cents < 0`）；`incurred_cents` 上限仍比较 `new_quote_cents`（新修理费总价，不含物流费），不改既有语义；负 `adjust_logistics_cents` 在写库前拒绝且 DB 零写入。
7. **前端文案与展示口径**：
   - 表单新增输入：标签 `新物流费（全量，含原预估）`、placeholder `全量，如 50`，预填当前 `quote_logistics_cents`（元，两位小数），可编辑、`type="digit"`、必须为 ≥0 数字（空/非法/负数 → `dialog.alert('请填写正确的物流费')`，不发请求）；
   - 表单顶部基准行：`原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`（W = X+Y+Z）；
   - 表单实时 `新总价（全量）` = 新工时费 + 新物料费 + 新物流费；`本次增加` = 新总价 − 原报价全量合计；低于基准红字 `新总价不能低于原报价合计（¥W）` 并禁用提交；单项低于基准提示 `工时费低于原报价 ¥X` / `物料费低于原报价 ¥Y` / `物流费低于原报价 ¥Z`（不拦截）；
   - 表单 payload：`{new_quote_cents: labor + material, adjust_labor_cents, adjust_material_cents, adjust_logistics_cents: logistics, adjust_type, adjust_note, (mandatory) incurred_cents}`；提交成功提示仍读响应 `payable_cents`（已含物流差额）；
   - 详情页费用明细（拆分记录）：新增行 `加价后物流费`（值 = `adjust_logistics_cents`，NULL 回落 `quote_logistics_cents`）；响应卡拆分记录新增 `加价后物流费` 行，沿用 #3718 双合计标签：`新总价（不含物流费）` = `adjusted_quote_cents`，`加价后合计（含物流费）` = `adjusted_quote_cents + 有效物流费`；`继续需补差价` 使用新公式；旧 payload/历史记录保持 `新修理费总价`/`加价后修理费` 旧标签与原值（不加 `加价后物流费` 行）；
   - 列表 `MyRepairs` 待补差提示使用 `adjustPendingDiff`（新公式，含有效物流费）；工作台 `svcAmount`（死代码但保持一致）改用共享 `adjustDisplayTotalCents`（全量含有效物流费，旧 payload 加回原物料费）。

### 1.2 持久化（模型 / 迁移 / 启动校验）

- `backend/models/models.go` `RepairRequest` 在 `AdjustMaterialCents` 后新增：
  ```go
  AdjustLogisticsCents *Cents `gorm:"type:bigint" json:"adjust_logistics_cents"` // #3720 加价后新物流费（全量绝对值；历史/未传该字段的旧 payload 为 NULL）
  ```
- 新增迁移（版本 `20261225001`，晚于现有最大 `20261222001`；up/down 成对，幂等）：
  - `backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.up.sql`：
    ```sql
    -- #3720: 维修服务加价后新物流费（全量绝对值，分；历史/未传该字段的旧 payload 为 NULL）。
    ALTER TABLE repair_requests
        ADD COLUMN IF NOT EXISTS adjust_logistics_cents bigint;
    COMMENT ON COLUMN repair_requests.adjust_logistics_cents IS '维修服务加价后新物流费（全量绝对值，分；#3720；历史/未传该字段的旧 payload 为 NULL）';
    ```
  - `...down.sql`：`ALTER TABLE repair_requests DROP COLUMN IF EXISTS adjust_logistics_cents;`
- `backend/database/db.go` `defaultMigrationArtifacts` 追加：
  ```go
  // #3720：维修服务加价后新物流费列（缺登记会让快照库缺列却启动通过，见 #1986）。
  {20261225001, "repair_requests", "adjust_logistics_cents", "维修服务加价后新物流费列（#3720）"},
  ```
  `modelsToValidate` 已包含 `&models.RepairRequest{}`（`db.go:735`），`validateModelColumns` 自动要求该列存在（无需新增模型豁免）。
- 新增 `backend/database/db_artifacts_3720_test.go`（镜像 `db_artifacts_3662_test.go`）：① 登记断言（`TestMigrationArtifacts3720Registered`）；② scratch schema 正/负例（`TestMigrationArtifacts3720DetectsMissing`，缺列必被 `verifyArtifacts` 检出并输出 `MIGRATION_NEGATIVE_MISSING_DETECTED=1`）；③ 迁移文件成对且 up 含 `add column if not exists adjust_logistics_cents` / down 含 `drop column if exists adjust_logistics_cents`（`TestMigrationFiles3720Paired`）。

### 1.3 后端（`backend/handlers/repair_service.go`）

- 新增纯函数（放在 `repairServiceOriginalTotal` 旁，供 `Adjust`/`repairServicePaymentAmount` 复用）：
  ```go
  // #3720：原报价物流费预估（nil → 0）
  func repairServiceQuoteLogisticsCents(rr *models.RepairRequest) models.Cents {
      if rr.QuoteLogisticsCents == nil { return 0 }
      return *rr.QuoteLogisticsCents
  }
  // #3720：有效加价后物流费（未记录 adjust_logistics_cents 时沿用原 quote_logistics_cents）
  func repairServiceAdjustLogisticsCents(rr *models.RepairRequest) models.Cents {
      if rr.AdjustLogisticsCents != nil { return *rr.AdjustLogisticsCents }
      return repairServiceQuoteLogisticsCents(rr)
  }
  // #3720：原报价全量合计（工时费 + 物料费 + 物流费预估）
  func repairServiceOriginalFullTotal(rr *models.RepairRequest) int64 {
      return repairServiceOriginalTotal(rr) + int64(repairServiceQuoteLogisticsCents(rr))
  }
  // #3720：加价后全量总价（拆分：adjusted_quote_cents + 有效物流费；旧 payload/历史：+ 原物料费 + 有效物流费）
  func repairServiceAdjustedFullTotal(rr *models.RepairRequest) int64 {
      if rr.AdjustedQuoteCents == nil { return repairServiceOriginalFullTotal(rr) }
      total := int64(*rr.AdjustedQuoteCents) + int64(repairServiceAdjustLogisticsCents(rr))
      if rr.AdjustLaborCents == nil || rr.AdjustMaterialCents == nil {
          total += int64(repairServiceMaterialCents(rr))
      }
      return total
  }
  ```
- `repairServicePaymentAmount` 的 `adjust_pending` 分支改为 `diff := repairServiceAdjustedFullTotal(rr) - repairServiceOriginalFullTotal(rr)`（`diff < 0 → 0`）；其他状态（初始支付）公式不变。`repairServiceActualCents` 与 `repairServiceRepairOnly` 不变（结算实际以实填物流段对账；已在注释说明调整后物流费通过补差进入 prepaid）。
- `Adjust` 请求结构体新增 `AdjustLogisticsCents *int64 \`json:"adjust_logistics_cents"\``。
- `Adjust` 校验新增（顺序在既有绑定/负值/拆分/类型/说明/incurred 之后、角色/加载之后与既有下限同处）：
  1. 负值：`if body.AdjustLogisticsCents != nil && *body.AdjustLogisticsCents < 0 { 400 / 40002 / "物流费不能为负" }`（写库前，DB 零写入）。
  2. 全量下限（替换原 `baseTotal` 分支）：
     ```go
     originalFullTotal := repairServiceOriginalFullTotal(rr)
     effectiveLogistics := int64(repairServiceQuoteLogisticsCents(rr))
     if body.AdjustLogisticsCents != nil { effectiveLogistics = *body.AdjustLogisticsCents }
     var newFullTotal int64
     if splitPresent {
         newFullTotal = *body.AdjustLaborCents + *body.AdjustMaterialCents + effectiveLogistics
     } else {
         newFullTotal = body.NewQuoteCents + int64(repairServiceMaterialCents(rr)) + effectiveLogistics
     }
     if newFullTotal < originalFullTotal {
         c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": fmt.Sprintf("新总价不能低于原报价合计（¥%s）", yuanCents(originalFullTotal))})
         return
     }
     ```
  3. 落库 updates 追加：`if body.AdjustLogisticsCents != nil { updates["adjust_logistics_cents"] = models.Cents(*body.AdjustLogisticsCents) } else { updates["adjust_logistics_cents"] = nil }`（Rev 2 契约选项 a：旧 payload（非拆分）显式传入时同样落库；未传字段保持 NULL 回落 `quote_logistics_cents`）。
  4. 响应 diff 改为 `newFullTotal - originalFullTotal`（`<0 → 0`），替换原 split/legacy 两分支；响应 `data` 追加 `"adjust_logistics_cents": effectiveLogistics` 与 `"new_total_cents": newFullTotal`（既有字段不变）。
  5. 时间线/通知文案（拆分请求）：在「新物料费」后插入「新物流费」并将「新总价」设为 `newFullTotal`：
     - 必选时间线：`发起必选加价：新工时费 %s 元，新物料费 %s 元，新物流费 %s 元，新总价 %s 元，已产生检测/前置工时费 %s 元，说明：%s`
     - 可选时间线：`发起可选增项：新工时费 %s 元，新物料费 %s 元，新物流费 %s 元，新总价 %s 元，说明：%s`
     - 必选通知：`维修单（%s）有新的必选加价申请：工时费 %s 元、物料费 %s 元、物流费 %s 元、新总价 %s 元，说明：%s。同意需补差价，拒绝将终止维修并按已产生检测/前置工时费结算退款。`
     - 可选通知：`维修单（%s）有新的可选增项申请：工时费 %s 元、物料费 %s 元、物流费 %s 元、新总价 %s 元，说明：%s。同意需补差价，拒绝仍按原报价继续基础维修。`
     - 旧 payload（非拆分）：保留 #3622 旧模板不变（兼容既有测试与旧客户端）；若显式传入 `adjust_logistics_cents` 则落库并在补差/详情/列表按有效物流费计算（Rev 2 选项 a）。
- 顶部注释（`repair_service.go:34-42`）补充 #3720 物流费关系与全量总价/补差/结算说明；`Adjust` 注释补充请求字段 `adjust_logistics_cents?`。

### 1.4 后端测试

- 新增 `backend/handlers/repair_service_adjust_logistics_3720_test.go`（复用 `setupRepairServiceFixture` / `setup3662RepairingOrder` / `svcPost` / `svcPay` / `svcCompleteWithPhotos`，遵守测试夹具契约，无自建连接/DDL/清表；测试名 `TestRepairService3720_` 前缀；输出合同 token）：
  - `TestRepairService3720_AdditionalLogisticsPersistAcceptAndSettle`：夹具 `setup3662RepairingOrder(20000,3000,5000)`（原全量合计 28000，初始已付 28000）。提交拆分 optional：`new_quote_cents=35000, adjust_labor_cents=25000, adjust_material_cents=10000, adjust_logistics_cents=8000` → 20000/20000，`payable_cents=15000`（`(35000+8000)-28000`），DB `adjust_logistics_cents=8000`/`adjusted_quote_cents=35000`/`status=adjust_pending`，详情响应 `adjust_logistics_cents=8000` 且 `new_total_cents=43000` → `ADJ_LOGISTICS_PERSIST_PAYABLE=1`；时间线/通知含 `新物流费`/`物流费` 与 `新总价` 全新总价 → `ADJ_LOGISTICS_TIMELINE_NOTIFY=1`；customer accept → payable 15000 → `svcPay(t,f,id,15000)` → complete（photos）→ dispatch `logistics_fee_cents=8000` → `actual_cents=43000`、`prepaid_cents=43000`、无 `refund_cents`/`shortfall_cents` → `ADJ_LOGISTICS_ACCEPT_SETTLE_MATCH=1`。
  - `TestRepairService3720_LogisticsOnlyDiffAndBounds`（多夹具分别建单，避免已接受/重复加价守卫干扰）：
    - 仅调整物流费：`setup3662RepairingOrder(20000,3000,5000)`；拆分 optional `labor=20000, material=3000, logistics=9000, new_quote=23000` → `payable_cents=4000`、DB `adjust_logistics_cents=9000` → `ADJ_LOGISTICS_ONLY_DIFF=1`；
    - 低于基准：拆分 `labor=20000, material=3000, logistics=2000, new_quote=23000`（全量新总价 25000 < 28000）→ 40002 `新总价不能低于原报价合计（¥280.00）`、DB 未写入（status repairing、`adjust_type` 空、`adjusted_quote_cents`/`adjust_logistics_cents` 均 NULL）→ `ADJ_LOGISTICS_BELOW_BASELINE_REJECTED=1`；可证伪负例：只比修理费/物料费的 naive 校验（`23000+3000?` 用 `labor+material >= quote_repair+quote_material` = true）会放过 25000，而真实拒绝 → `ADJ_LOGISTICS_NEGATIVE_RED=1`；
    - 负物流费：`adjust_logistics_cents=-1` → 40002 `物流费不能为负`、DB 未写入 → `ADJ_LOGISTICS_NEGATIVE_VALUE_REJECTED=1`；
    - 等于基准：拆分 `labor=20000, material=3000, logistics=5000, new_quote=23000`（全量 28000 == 28000）→ 20000/20000、`payable_cents=0`、DB `adjust_logistics_cents=5000` → `ADJ_LOGISTICS_EQUAL_BASELINE_ALLOWED=1`。
  - `TestRepairService3720_LegacyFallbackAndDeclineSettlement`：
    - 拆分请求未传 `adjust_logistics_cents`（旧客户端/旧测试形状）：`labor=25000, material=10000, new_quote=35000`，夹具 `20000,3000,5000` → DB `adjust_logistics_cents` NULL，`payable_cents=12000`（`(35000+5000)-28000`，回落 `quote_logistics_cents`）→ `ADJ_LOGISTICS_LEGACY_FALLBACK=1`；
    - 旧 payload（非拆分：仅 `new_quote_cents`，无 `adjust_labor_cents`/`adjust_material_cents`）显式传入 `adjust_logistics_cents=9000`、`new_quote_cents=22000`（独立建夹具 `setup3662RepairingOrder(20000,3000,5000)`，原全量 28000；全量 = 22000+3000+9000=34000）：`payable_cents=6000`、DB `adjust_logistics_cents=9000`、`adjust_labor_cents`/`adjust_material_cents` NULL、`adjusted_quote_cents=22000`（Rev 2 选项 a 显式覆盖）→ `ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1`；
    - 可选拒绝（含新物流费）：`setup3662RepairingOrder(20000,5000,5000)`（原全量 30000）；adjust optional `labor=25000, material=10000, logistics=8000, new_quote=35000`（payable 13000）；customer decline → `status=repairing, action=continue`；complete + dispatch `logistics_fee_cents=4000` → `actual_cents=29000`（20000+5000+4000）、`prepaid_cents=30000`、`refund_cents=1000`（不收取 8000 物流调整）→ `ADJ_LOGISTICS_OPTIONAL_DECLINE_SETTLE=1`；
    - 必选拒绝（含新物流费）：同夹具；adjust mandatory `labor=25000, material=10000, logistics=8000, new_quote=35000, incurred_cents=6000`；decline → `status=done_repair, action=stopped`；dispatch `logistics_fee_cents=4000` → `actual_cents=15000`（6000+5000+4000）、`prepaid_cents=30000`、`refund_cents=15000` → `ADJ_LOGISTICS_MANDATORY_DECLINE_SETTLE=1`。
- **被翻转的既有断言（后端）**：`backend/handlers/repair_service_adjust_baseline_3681_test.go:55,69` 的期望消息 `新总价不能低于原报价合计（¥230.00）` → `（¥280.00）`（夹具 `quote_logistics_cents=5000` 进入全量基准；仅金额翻转，拒绝码/DB 零写入断言不变）。

### 1.5 前端（H5 + weapp 共享 `.jsx`，单一实现）

- `frontend-mobile/src/utils/repairService.js`：
  ```js
  // #3720：有效加价后物流费（未记录时沿用原报价物流预估）
  export function adjustLogisticsCents(rr) {
    if (rr?.adjust_logistics_cents != null) return Number(rr.adjust_logistics_cents)
    return Number(rr?.quote_logistics_cents || 0)
  }
  // #3720：加价后全量总价（拆分：adjusted_quote_cents + 有效物流；旧记录：+ 原物料费 + 有效物流）
  export function adjustDisplayTotalCents(rr) {
    if (!rr) return 0
    const eff = adjustLogisticsCents(rr)
    const split = rr.adjust_labor_cents != null && rr.adjust_material_cents != null
    if (rr.adjusted_quote_cents != null) {
      return Number(rr.adjusted_quote_cents) + (split ? 0 : Number(rr.quote_material_cents || 0)) + eff
    }
    return Number(rr.quote_repair_cents || 0) + Number(rr.quote_material_cents || 0) + eff
  }
  ```
  - `adjustBaseCents(rr)` 返回追加 `logisticsCents = Number(rr?.quote_logistics_cents || 0)`，`totalCents = laborCents + materialCents + logisticsCents`；
  - `adjustPendingDiff(rr)` 改为：拆分 `max(0, (adjust_labor + adjust_material + eff) − (quote_repair + quote_material + quote_logistics))`；旧记录 `max(0, (adjusted_quote_cents + eff) − (quote_repair + quote_logistics))`；未传新字段时结果与旧公式一致（回归保持）；保留 `adjustAlreadyAccepted` 不变。
  - `repairQuoteTotals(rr)`（#3718/#3720）保留 `repairCents`/`materialCents`/`logisticsCents`/`quoteSubtotalCents`/`quoteTotalCents`/`adjustedSubtotalCents`，新增 `effectiveLogisticsCents = adjustLogisticsCents(rr)`，`adjustedTotalCents = adjustedSubtotalCents + effectiveLogisticsCents`（拆分/历史均按有效物流费，未传回落 `quote_logistics_cents`）。
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`：
  - 合并 #3719：保留 `prefillYuanText` 预填 labor/material 与 `amountInputProps`（H5 `type=number` + `min=0` + `step=0.01`，weapp `type=digit`）用于三个金额输入；新增 prop `baseLogisticsCents = 0`（调用方均传 `quote_logistics_cents`；缺省 0 兼容直接渲染的既有测试）；新增 state `logisticsYuan` 初始化为 `formatCents(Number(baseLogisticsCents || 0))`（预填当前物流费，两位小数）；
  - 派生 `baseLogistics`、`baseTotal = baseLabor + baseMaterial + baseLogistics`、`logisticsCents`、`totalCents = laborCents + materialCents + logisticsCents`、`delta = totalCents - baseTotal`、`belowBase`、`logisticsBelowBase`；
  - 顶部基准行改为：`原报价：工时费 ¥{...} + 物料费 ¥{...} + 物流费 ¥{...} = ¥{...}`；
  - 在「新物料费」后新增：`<Text>新物流费（全量，含原预估）</Text>` + `<Input {...amountInputProps} value={logisticsYuan} placeholder="全量，如 50" .../>` + 低于原预估提示 `物流费低于原报价 ¥{baseLogistics}`；
  - 实时行 `新总价（全量）` 值改为 `¥{formatCents(totalCents)}`（含物流）；`本次增加` 用新 `delta`；
  - `submit()`：守卫 `totalCents < baseTotal` 弹 `新总价不能低于原报价合计（¥{baseTotal}）`；新增物流费校验 `const raw = String(logisticsYuan || '').trim(); const logistics = raw === '' ? NaN : yuanToCents(raw); if (!Number.isFinite(logistics) || logistics < 0) { dialog.alert('请填写正确的物流费'); return }`；`newQuoteCents = labor + material`；payload 追加 `adjust_logistics_cents: logistics`；
  - 按钮 `disabled={submitting || belowBase}` 保持。
- `frontend-mobile/src/components/TechRepairSections.jsx`：`svcAmount` 改用 `adjustDisplayTotalCents(rr)`（并引入该函数；`base` 传 `baseLogisticsCents={base.logisticsCents}` 给表单）。
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`：
  - 引入 `adjustLogisticsCents, repairQuoteTotals`（#3718 双合计口径）；两处 `RepairServiceAdjustForm` 调用传 `baseLogisticsCents={base.logisticsCents}`（当前 `RepairServiceDetail` 的 repairing 操作区已有 `const base = adjustBaseCents(rr)`）；
  - 费用明细拆分加价（`rr.adjusted_quote_cents != null && splitAdjust`）追加行 `加价后物流费` = `yuan(adjustLogisticsCents(rr))`（NULL 回落 `quote_logistics_cents`）；保留 #3718 `新总价（不含物流费）` / `加价后合计（含物流费）` 双行（后者取 `qt.adjustedTotalCents`，已含有效物流费）；
  - `adjust_pending` 响应卡拆分分支：新增 `加价后物流费` 行 + #3718 双合计行 `新总价（不含物流费）`（`qt.adjustedSubtotalCents`）与 `加价后合计（含物流费）`（`qt.adjustedTotalCents` = 新总价 + 有效物流费）；`继续需补差价` 仍用 `adjustPendingDiff(rr)`；旧 payload 记录保留 `新修理费总价`/`加价后修理费` 旧标签与值、不新增 `加价后物流费` 行（仍展示双合计行）。
- 跨端硬规则：两页共享同一 `.jsx`；只用 Taro 组件（无原生 HTML 交互/媒体标签）；不新增页面/路由/薄壳；不新增 `lineHeight` 数字倍数；不新增 `class` 禁区类；`build:weapp` wxml 原生 HTML 探针必须 0。

### 1.6 前端测试

- 新增 `frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(`/`fireEvent`/`waitFor`/`screen`，stub `fetch` + `dialog.alert`）：
  - `FORM`：`<RepairServiceAdjustForm serviceId="svc-3720" baseLaborCents={20000} baseMaterialCents={3000} baseLogisticsCents={5000} />`：
    - 基准行 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥50.00 = ¥280.00`、标签 `新物流费（全量，含原预估）`、placeholder `全量，如 50`、预填值 `50.00` 可见 → `UI_LOGISTICS_FIELD_PREFILL=1`；
    - 选 optional + 说明，工时 200、物料 30、物流 20（新总价 250 < 280）：红字 `新总价不能低于原报价合计（¥280.00）`、按钮 disabled、点击不发 fetch → `UI_LOGISTICS_BELOW_BLOCKED=1`；负例：naive 只比修理费+物料费（20000+3000 >= 20000+3000 为 true）会放过而真实被禁 → `UI_LOGISTICS_NEGATIVE_RED=1`；
    - 清空物流费或输入 `-1` 后提交 → alert 含 `请填写正确的物流费` 且无请求 → `UI_LOGISTICS_INVALID_BLOCKED=1`；
    - 改为工时 250、物料 60、物流 80：可见 `新总价（全量）`、`¥390.00`、`本次增加`、`+¥110.00` → `UI_LOGISTICS_TOTAL_DELTA=1`；提交捕获 body：`new_quote_cents=31000`、`adjust_labor_cents=25000`、`adjust_material_cents=6000`、`adjust_logistics_cents=8000`、`adjust_type=optional`、说明正确、无 `incurred_cents` → `UI_LOGISTICS_PAYLOAD_OK=1`；
    - 工时 180、物料 60、物流 80（总价 320 ≥ 280，工时低于原报价 200）→ `工时费低于原报价 ¥200.00` 可见且按钮未禁用；工时 300、物料 60、物流 20（总价 380 ≥ 280，物流低于原报价 50）→ `物流费低于原报价 ¥50.00` 可见且按钮未禁用 → `UI_LOGISTICS_ITEM_BELOW_HINT=1`。
  - `DETAIL`（顾客 token，`/repair-service-detail?order_id=...`）：
    - 拆分夹具 `quote_repair=20000, quote_material=5000, quote_logistics=5000, adjust_labor=25000, adjust_material=10000, adjust_logistics=8000, adjusted_quote_cents=35000, status=adjust_pending` → 费用明细含 `加价后物流费` 与 `¥80.00`；响应卡 `新总价` `¥430.00`、`继续需补差价` `¥130.00` → `UI_LOGISTICS_DETAIL_DIFF=1`；
    - 回落夹具（无 `adjust_logistics_cents`，`quote_logistics=5000`）→ 显示 `加价后物流费` `¥50.00`、`新总价` `¥400.00`、补差 `¥100.00` → `UI_LOGISTICS_FALLBACK=1`；
    - 历史非拆分夹具（`adjusted_quote_cents=30000, quote_logistics=5000, quote_material=0`）→ 仍含 `新修理费总价`/`加价后修理费`，不含 `加价后工时费`/`加价后物料费`/`加价后物流费`，补差 `¥100.00` → `UI_LOGISTICS_LEGACY_COMPAT=1`。
  - `MYREPAIRS`（顾客 token）：拆分夹具含 `adjust_logistics_cents=8000` → 列表显示 `待决定：继续需补差价 ¥130.00` 且不含 `¥100.00`；负例 naive 旧公式（`adjusted_quote_cents − quote_repair_cents − quote_material_cents` = ¥100.00）不在页面 → `UI_LOGISTICS_MYREPAIRS_DIFF=1`。
- **被翻转的既有断言（前端）**：
  - `frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx:52,147-148,192-193`（Rev 3 合并集成）：表单基准行增加 `+ 物流费 ¥0.00`（未传 `baseLogisticsCents` 缺省 0）；工作台/详情入口夹具含 `quote_logistics_cents=5000`，首屏基准与总额由 `¥230.00` 翻转为 `¥280.00`（预填值 `200`/`30`、数字输入约束、`+¥0.00` 与禁用逻辑断言保持）；
  - `frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx:47`：基准行 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00` → `原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥0.00 = ¥230.00`（表单基准行新增物流费段；该测试未传 `baseLogisticsCents` 缺省 0，红字 `¥230.00` 等其余断言保持）；
  - `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx:160-161`：详情拆分夹具 `新总价` 期望 `¥350.00` → `¥400.00`（全量含回落物流 `quote_logistics_cents=5000`），并补充断言 `加价后物流费` 与 `¥50.00`；`¥250.00`（工时费）与 `¥100.00`（补差）断言保持；
  - 其余 `repair-service-adjust-3622.test.jsx`、`repair-service-adjust-split-3662.test.jsx` 的 payload/文案/旧记录/负例断言保持通过（新字段为 additive；未传基准物流时缺省 0 不改变既有总价）。

### 1.7 文档（先文档后代码，`[Core Update Required]`）

见 `## Core Update`：按目标口径更新 cases/api/ui/database 四份文档（新增 `adjust_logistics_cents` 关系、全量总价含物流、下限 40002 文案金额含物流、补差/结算含物流、详情/列表/时间线/通知文案、兼容回落规则）；Rev 2 追加措辞修正——旧 payload（非拆分）显式传入 `adjust_logistics_cents` 时落库非 NULL、未传时为 NULL 回落（api §7.15.3/§7.15.9 与 cases RS-06 对齐 handler 选项 a）。

### 1.8 证据 runner 与产物

- 新增 `scripts/verify-3720.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3720`；末行 `verify_lib_finish 3720`；支持 `r1`..`r5` 与 `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3720/R*.txt`；`dirty` 排除 `docs/evidence/3720` 与 `tmp`；基础设施缺失 exit 2 不得 PASS）：
  - `r1`：`cd backend && go test ./handlers -run '^TestRepairService3720_' -count=1 -v`，提取/校验 token 写 `R1-backend-adjust-logistics.txt`；
  - `r2`：Node 22 `npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx scripts/page-smoke/repair-service-adjust-split-3662.test.jsx scripts/page-smoke/repair-service-adjust-3622.test.jsx`，提取/校验 token 写 `R2-adjust-logistics-ui.txt`；
  - `r3`：Node 22 `npx eslint src/components/RepairServiceAdjustForm.jsx src/components/TechRepairSections.jsx src/pages/RepairServiceDetail.jsx src/utils/repairService.js`（`MOBILE_ESLINT_UNDEF=0`）；定向 vitest 回归（3720 + baseline-3681 + split-3662 + 3622 + prefill-3719 + quote-total-3718 + 3727 + detail-3657 + detail-3661 + merchant-tech-3613，并从输出确认 `UI_LOGISTICS_FIELD_PREFILL=1`/`UI_LOGISTICS_FALLBACK=1` 输出 `LOGISTICS_REGRESSION_INCLUDED=1`）；fresh `npm run build:h5`、`npm run build:weapp`；dist-weapp 除 `base.wxml` 外原生 HTML 标签计数 0；写 `R3-mobile-build-regression.txt`；
  - `r4`：`cd backend && go build ./...`；`go test ./database -run '^TestMigration(Artifacts|Files)3720' -count=1`；`go test ./handlers -run '^(TestRepairService_|TestRepairService3622|TestRepairService3662|TestRepairService3681|TestRepairService3720|TestRepairServiceAddress3727|TestRepairServiceTermsAndAmounts3727|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)' -count=1`；写 `R4-backend-regression.txt`；
  - `r5`：文档静态检查（四份文档的新口径与旧口径移除，详见 Evidence Contract R5；Rev 2 追加 api 文档 `旧 payload 显式传入` 措辞断言）；写 `R5-docs-check.txt`。
  - `/work` 在新 fix commit 后于干净 worktree 运行 `bash scripts/verify-3720.sh all` 刷新 R1–R5，并生成 `docs/evidence/3720/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`）与 `docs/evidence/3720/pre-ready-3720.json`（`pre-ready-check.sh` 持久 gate 报告）；不得只改 `evidence.json` 的 build/commit 冒充新证据。

## 被翻转的既有断言

- `backend/handlers/repair_service_adjust_baseline_3681_test.go:55,69`：`新总价不能低于原报价合计（¥230.00）` → `新总价不能低于原报价合计（¥280.00）`（fixture `quote_logistics_cents=5000` 纳入全量基准；语义权威 `target_semantics`：#3720 原报价全量合计 = 工时费+物料费+物流费）。
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx:47`：基准行增加 `+ 物流费 ¥0.00`（表单基准行文案随 #3720 口径含物流费；该测试未传 `baseLogisticsCents`，缺省 0 使总计仍 `¥230.00`）。
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx:160-161`：拆分详情 `新总价` 期望由 `¥350.00` 翻转为 `¥400.00`（`adjusted_quote_cents=35000` + 回落物流 `quote_logistics_cents=5000`），并新增 `加价后物流费`/`¥50.00` 断言；补差 `¥100.00` 与工时/物料/旧记录-负例断言保持。
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx:52,147-148,192-193`：合并 #3719 后按 #3720 全量含物流口径翻转基准行与工作台/详情总额断言（`¥230.00` → `¥280.00`；预填/数字约束断言保持）；语义权威 `target_semantics`（表单基准含 `物流费`，不含物流的旧基准为 `historical_baseline` 对照）。
- 文档化契约翻转（Core Update）：`docs/cases/repair-service.md` RS-06/RS-08/RS-11/RS-12/RS-API、`docs/spec/api/api.md` §7.15.3/§7.15.5/§7.15.9/§7.15.10、`docs/spec/ui/ui.md` §3.25、`docs/spec/database/database.md` §2.32 的旧口径（加价仅工时费+物料费、基准不含物流、无 `adjust_logistics_cents`）翻转为全量含物流口径；语义权威 `target_semantics`（本计划与 Issue #3720 为目标口径，旧文档为 `historical_baseline` 对照）。
- 其余既有断言不翻转：`backend/handlers/repair_service_adjust_3622_test.go`、`backend/handlers/repair_service_adjust_split_3662_test.go`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-detail-3661.test.jsx`、`repair-merchant-tech-3613.test.jsx` 及新测试 #3720 之外的全部既有断言必须继续通过（由 R2/R3/R4 回归验证）；如出现未列出的既有断言失败，按 `root_cause: plan_gap` 回报 Architect，不静默修改无关断言。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/repair-service.md`（RS-06 L146-176、RS-08 L185-198、RS-11 L245-246、RS-12 L265、RS-API L313） | 加价拆分仅新工时费+新物料费，基准 `quote_repair_cents + quote_material_cents`，无加价后物流费字段、无物流输入、补差/结算公式不含物流调整 | RS-06：请求字段补 `adjust_logistics_cents`（新物流费全量，含原预估，≥0；缺省沿用原 `quote_logistics_cents`）；`new_quote_cents` 明确为新修理费总价（工时+物料，不含物流）；全量新总价 = `new_quote_cents + effectiveLogistics`；原报价全量合计 = `quote_repair_cents + quote_material_cents + quote_logistics_cents`；下限校验 40002 文案 `新总价不能低于原报价合计（¥Z）`（Z 含物流）、`物流费不能为负`；落库 `adjust_logistics_cents`（NULL 回落）；补差公式含有效物流费；历史拆分记录/未传字段旧 payload 回落规则、旧 payload（两拆分字段均省略）显式传入 `adjust_logistics_cents` 时落库并参与有效物流费计算（未传保持 NULL）；时间线/通知文案含「新物流费」。RS-08：说明物流调整通过补差进入预付，发回结算 actual 仍按实际分段物流对账，拒绝分支不收取调整后物流费。RS-11 行 7/8 同步请求字段/全量总价/补差公式。RS-12 详情费用明细/响应卡新增 `加价后物流费`、`新总价` 为全量含物流、列表补差同源；旧 payload 保留 `新修理费总价`。RS-API adjust 请求与详情字段同步 | 核心用例文档必须与 #3720 新物流费字段、全量总价口径、补差/结算与文案一致 |
| `docs/spec/api/api.md`（§7.15.3 L5204-5216、§7.15.5 L5290-5295、§7.15.9 L5315-5330、§7.15.10 L5331-5345） | 详情字段无 `adjust_logistics_cents`；adjust 请求无物流费字段、错误列表无 `物流费不能为负`；补差/结算公式不含物流调整 | §7.15.3 详情 `repair` 字段补 `adjust_logistics_cents`（NULL 回落 `quote_logistics_cents`；旧 payload 显式传入时落库非 NULL；`adjusted_quote_cents` 仍为新修理费总价不含物流）。§7.15.5 原总价/拆分补差基数括注补 `+ quote_logistics_cents`。§7.15.9 请求补 `adjust_logistics_cents?` 及语义/缺省回落；说明补全量新总价、原报价全量合计、下限判定与 40002 金额含物流、`物流费不能为负`、旧 payload 落库两拆分列为 NULL（`adjust_logistics_cents` 未传时为 NULL，显式传入时落库）且 `adjusted_quote_cents = new_quote_cents`、补差公式统一、响应追加 `adjust_logistics_cents`/`new_total_cents`、时间线/通知文案含物流费；旧 payload 旧模板兼容。§7.15.10 补差/结算公式按 effectiveLogistics 重写（拆分/旧记录/拒绝），说明发回 actual 用实际分段物流、拒绝不收取调整后物流费 | API 权威文档须反映新增字段/校验/错误码与补差结算口径，避免前后端漂移 |
| `docs/spec/ui/ui.md`（§3.25 L3651） | 维修师加价表单无物流费输入；基准行 `原报价：工时费 ¥X + 物料费 ¥Y = ¥Z`；新总价/本次增加不含物流；详情响应卡无 `加价后物流费` | §3.25 共享 `RepairServiceAdjustForm` 描述追加 `新物流费（全量，含原预估）`（placeholder `全量，如 50`，预填 `quote_logistics_cents`，≥0 数字校验 `请填写正确的物流费`）；基准行 `原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`；`新总价（全量）`/`本次增加` 含物流；单项低提示追加 `物流费低于原报价 ¥Z`；payload 含 `adjust_logistics_cents`；详情费用明细/响应卡新增 `加价后物流费` 行、`新总价` 为全量含物流；列表补差同源；旧记录回落 `quote_logistics_cents` 且保留旧标签 | UI 规格须与 H5/weapp 共享表单/详情/列表行为一致 |
| `docs/spec/database/database.md`（§2.32 `repair_requests` L935-981） | 表列清单缺 `adjust_type`/`adjust_note`/`adjust_labor_cents`/`adjust_material_cents`/`adjust_logistics_cents` | §2.32 `repair_requests` 表补登记 `adjust_type` varchar(20)（#3622）、`adjust_note` text（#3622）、`adjust_labor_cents` bigint（#3662）、`adjust_material_cents` bigint（#3662）、`adjust_logistics_cents` bigint（#3720，加价后新物流费全量绝对值，NULL 回落 `quote_logistics_cents`） | 数据库规格文档须与迁移/模型实际列一致（#1986 教训） |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端加价物流费持久化/补差/下限/兼容/拒绝结算（真路由 httptest + DB 断言，含可证伪负例） | `backend/models/models.go`、`backend/handlers/repair_service.go`、`backend/handlers/repair_service_adjust_logistics_3720_test.go`、`backend/handlers/repair_service_adjust_baseline_3681_test.go`、`backend/database/db.go`、`backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.up.sql`、`backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.down.sql`、`backend/database/db_artifacts_3720_test.go` | `bash scripts/verify-3720.sh r1`（`cd backend && go test ./handlers -run '^TestRepairService3720_' -count=1 -v`；覆盖 `POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`、`POST /api/repair-services/:id/dispatch`） | `repairing`（初始 `quote_status=accepted` 且 `adjusted_quote_cents=NULL`）；拆分请求带/不带 `adjust_logistics_cents`；可接受/可选拒绝/必选拒绝/下限拒绝/负值拒绝场景 | backend Go（httptest 走真实路由） | 拆分带物流 `labor=25000/material=10000/logistics=8000` → `payable_cents=15000`、DB `adjust_logistics_cents=8000`、详情含字段、时间线/通知含「新物流费」；仅物流 `20000/3000/9000` → `payable_cents=4000`；`logistics=2000` 全量 25000 < 28000 → 40002 `新总价不能低于原报价合计（¥280.00）` 且 DB 零写入；负物流费 → 40002 `物流费不能为负`；等于基准 28000 允许 payable 0；未传物流字段 → 落库 NULL、payable 12000（回落）；旧 payload 显式物流（`new_quote=22000, adjust_logistics=9000`）→ payable 6000、落库 `adjust_logistics_cents=9000` 且两拆分列 NULL；可选拒绝 → actual 29000/prepaid 30000/refund 1000；必选拒绝 → actual 15000/prepaid 30000/refund 15000；负例 naive 忽略物流校验判红 | `bash scripts/verify-3720.sh r1` → `docs/evidence/3720/R1-backend-adjust-logistics.txt` |
| R2 前端表单物流费输入/基准/全量总价/下限/校验/详情展示/列表补差 render 断言（含回落与负例；H5+weapp 共享 JSX） | `frontend-mobile/src/utils/repairService.js`、`frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx` | `bash scripts/verify-3720.sh r2`（Node 22 `npx vitest run --config vitest.config.js` 四个 page-smoke 测试；真实 `render(` + `fireEvent` + `waitFor` + `screen` + `@testing-library/react` 断言 DOM 与 payload） | 表单基线 `20000/3000/5000`（全量 28000）；输入 200/30/20 低基准、清空/-1 非法、250/60/80 合法、180/60/80 单项低、300/60/20 物流低；详情拆分夹具带 `adjust_logistics_cents=8000`、回落夹具无字段、历史非拆分夹具；MyRepairs 列表拆分夹具 | mobile H5 + weapp 共享 JSX（jsdom 渲染） | 表单含 `新物流费（全量，含原预估）`/placeholder `全量，如 50`/预填 `50.00` 与基准行 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥50.00 = ¥280.00`；低基准红字 `新总价不能低于原报价合计（¥280.00）` + 按钮 disabled + 无请求；非法物流 alert `请填写正确的物流费` 无请求；合法显示 `新总价（全量）`/`¥390.00`/`本次增加`/`+¥110.00` 并提交 `new_quote_cents=31000`/`adjust_labor_cents=25000`/`adjust_material_cents=6000`/`adjust_logistics_cents=8000`/`adjust_type=optional`/无 `incurred_cents`；单项提示 `工时费低于原报价 ¥200.00`/`物流费低于原报价 ¥50.00` 且不拦截；详情拆分显示 `加价后物流费`/`¥80.00`/`新总价`/`¥430.00`/补差 `¥130.00`；回落显示 `¥50.00`/`¥400.00`/`¥100.00`；历史非拆分保留 `新修理费总价`/`加价后修理费` 无新标签；MyRepairs 显示 `待决定：继续需补差价 ¥130.00` 且无 `¥100.00`；负例 naive 忽略物流判红 | `bash scripts/verify-3720.sh r2` → `docs/evidence/3720/R2-adjust-logistics-ui.txt` |
| R3 前端变更源文件 ESLint（no-undef=0）+ 定向 render 回归 + fresh build:h5/build:weapp + wxml 原生 HTML 探针 | `frontend-mobile/src/utils/repairService.js`、`frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx` | `bash scripts/verify-3720.sh r3`（Node 22 `npx eslint` 四源文件 + `npx vitest run` 定向十测试（3720/baseline-3681/split-3662/3622/prefill-3719/quote-total-3718/3727/detail-3657/detail-3661/merchant-tech-3613）+ `npm run build:h5` + `npm run build:weapp` + wxml `grep` 探针） | fix commit 后干净工作树；H5 与 weapp 双端构建产物；既有维修服务回归 | mobile H5 + weapp | ESLint 四源文件 exit 0 且 `no-undef` 计数 0；定向 vitest 回归 exit 0 且输出含 `UI_LOGISTICS_FIELD_PREFILL=1` 与 `UI_LOGISTICS_FALLBACK=1` → `LOGISTICS_REGRESSION_INCLUDED=1`；`build:h5`/`build:weapp` exit 0；`dist-weapp` 除 `base.wxml` 外无原生 HTML 交互/媒体标签（计数 0） | `bash scripts/verify-3720.sh r3` → `docs/evidence/3720/R3-mobile-build-regression.txt` |
| R4 后端编译冒烟 + 迁移工件测试 + 既有维修服务/加价/绑定定向回归 | `backend/handlers/repair_service.go`、`backend/handlers/repair_service_adjust_baseline_3681_test.go`、`backend/handlers/repair_service_adjust_logistics_3720_test.go`、`backend/database/db_artifacts_3720_test.go`、`backend/database/db.go` | `bash scripts/verify-3720.sh r4`（`cd backend && go build ./...`；`go test ./database -run '^TestMigration(Artifacts|Files)3720' -count=1`；`go test ./handlers -run '^(TestRepairService_|TestRepairService3622|TestRepairService3662|TestRepairService3681|TestRepairService3720|TestRepairServiceAddress3727|TestRepairServiceTermsAndAmounts3727|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)' -count=1`） | fix commit 后；既有 #3622/#3662/#3681 加价与结算、2116 守卫、bind 标签/迁移回归；迁移列工件登记与正负例 | backend Go + database Go | `go build ./...` exit 0；迁移工件测试 exit 0（含缺列负例检出）；既有 #3622 旧 payload/拒绝、#3662 拆分/历史/结算、#3681 下限/已接受守卫、#3720 新测试、2116/完整/收货守卫、bind 标签/迁移测试全部 exit 0 | `bash scripts/verify-3720.sh r4` → `docs/evidence/3720/R4-backend-regression.txt` |
| R5 核心文档 Core Update 静态断言（cases/api/ui/database 新口径与旧口径移除） | `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/database/database.md`、`scripts/verify-3720.sh` | `bash scripts/verify-3720.sh r5`（`grep` 四份文档新关键词并断言旧基准 `quote_repair_cents + quote_material_cents` 不再作为原报价合计口径单独出现） | fix commit 后；四份文档已按 Core Update 修改 | docs 静态 | cases 含 `adjust_logistics_cents`、`新物流费`、`新总价不能低于原报价合计`、`沿用`；api 含 `adjust_logistics_cents`、`物料费 + 有效物流费`、`新总价不能低于原报价合计`、`物流费不能为负`、`new_total_cents`、`旧 payload 显式传入`；ui 含 `新物流费（全量，含原预估）`、`原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`、`加价后物流费`；database 含 `adjust_logistics_cents`；旧口径检查通过 | `bash scripts/verify-3720.sh r5` → `docs/evidence/3720/R5-docs-check.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test+command | Go httptest 真实路由 + DB 断言 + 可证伪负例，输出合同 token |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` + `@testing-library/react` 断言表单/详情/列表 DOM 与 payload，含负例与回落 |
| R3 | render+command | 定向 vitest `render(` 回归 + ESLint 四源文件 + fresh build:h5/build:weapp + wxml 原生 HTML 探针 |
| R4 | command | `go build ./...` + 迁移工件测试 + 定向 `go test -run` 回归（全量 gate 由批次 gate 承担，不作行级命令） |
| R5 | static+command | 四份核心文档新口径与旧口径移除静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `setup3662RepairingOrder(20000,3000,5000)`（原全量 28000，初始已付 28000，`quote_status=accepted`/`adjusted_quote_cents=NULL`）：拆分 `25000/10000/8000`（new_quote 35000，payable 15000）→ accept → pay 15000 → complete → dispatch 8000（actual 43000=prepaid）；仅物流 `20000/3000/9000`（payable 4000）；低基准 `20000/3000/2000`（全量 25000<28000）；负物流 `-1`；等于基准 `20000/3000/5000`（全量 28000，payable 0）；未传物流字段 `25000/10000`（回落 payable 12000）；旧 payload 显式物流 `new_quote 22000 + adjust_logistics 9000`（全量 34000，payable 6000）；拒绝夹具 `setup3662RepairingOrder(20000,5000,5000)`（原全量 30000）optional/mandatory `25000/10000/8000` 拒绝后 dispatch 4000 | `bash scripts/verify-3720.sh r1`（真实路由 POST adjust / adjust accept / adjust decline / complete / dispatch） | `docs/evidence/3720/R1-backend-adjust-logistics.txt`（文本：provenance + 合同 tokens + RESULT） | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_LOGISTICS_TEST_EXIT=0` `ADJ_LOGISTICS_PERSIST_PAYABLE=1` `ADJ_LOGISTICS_ACCEPT_SETTLE_MATCH=1` `ADJ_LOGISTICS_ONLY_DIFF=1` `ADJ_LOGISTICS_BELOW_BASELINE_REJECTED=1` `ADJ_LOGISTICS_NEGATIVE_VALUE_REJECTED=1` `ADJ_LOGISTICS_EQUAL_BASELINE_ALLOWED=1` `ADJ_LOGISTICS_LEGACY_FALLBACK=1` `ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1` `ADJ_LOGISTICS_OPTIONAL_DECLINE_SETTLE=1` `ADJ_LOGISTICS_MANDATORY_DECLINE_SETTLE=1` `ADJ_LOGISTICS_TIMELINE_NOTIFY=1` `ADJ_LOGISTICS_NEGATIVE_RED=1`；derived：payable 15000/4000/0/12000/6000、DB adjust_logistics 8000/9000/5000/NULL/9000（旧 payload 显式）、40002 含 `¥280.00`/`物流费不能为负`、拒绝结算 actual 29000/15000、prepaid 30000、refund 1000/15000、accepted 结算 actual=prepaid=43000 | 低基准被放行/写入 DB；负物流费被接受；全量相等被拒；未传物流费不回落；旧 payload 显式物流未落库；拒绝分支误收物流调整；时间线/通知缺「新物流费」；负例未判红；任一 token 不满足期望 |
| R2 | 表单 `baseLaborCents=20000, baseMaterialCents=3000, baseLogisticsCents=5000`（全量 28000）；输入 200/30/20 低、清空与 `-1` 非法、250/60/80（39000，delta 11000）、180/60/80（单项工时低）、300/60/20（单项物流低）；详情拆分 `quote 20000/5000/5000` + `adjust 25000/10000/8000` + adjusted 35000（新总价 43000，补差 13000）；回落夹具无 `adjust_logistics_cents`（新总价 40000，补差 10000）；历史非拆分 `adjusted_quote_cents=30000, quote_logistics=5000, quote_material=0`；MyRepairs 拆分 `adjust_logistics_cents=8000`；负例 naive 忽略物流 | `bash scripts/verify-3720.sh r2`（vitest jsdom 真实 `render(` `RepairServiceAdjustForm` / `RepairServiceDetail` / `MyRepairs` + `fireEvent`/`waitFor`/`screen` + fetch stub） | `docs/evidence/3720/R2-adjust-logistics-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`LOGISTICS_UI_TEST_EXIT=0` `UI_LOGISTICS_FIELD_PREFILL=1` `UI_LOGISTICS_BELOW_BLOCKED=1` `UI_LOGISTICS_NEGATIVE_RED=1` `UI_LOGISTICS_TOTAL_DELTA=1` `UI_LOGISTICS_PAYLOAD_OK=1` `UI_LOGISTICS_ITEM_BELOW_HINT=1` `UI_LOGISTICS_INVALID_BLOCKED=1` `UI_LOGISTICS_DETAIL_DIFF=1` `UI_LOGISTICS_FALLBACK=1` `UI_LOGISTICS_LEGACY_COMPAT=1` `UI_LOGISTICS_MYREPAIRS_DIFF=1`；language 精确断言 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥50.00 = ¥280.00`、`新物流费（全量，含原预估）`、`全量，如 50`、`新总价（全量）`、`本次增加`、`新总价不能低于原报价合计（¥280.00）`、`请填写正确的物流费`、`工时费低于原报价 ¥200.00`、`物流费低于原报价 ¥50.00`、`加价后物流费`、`继续需补差价`、`待决定：继续需补差价 ¥130.00`；derived：payload `new_quote_cents=31000`/`adjust_labor_cents=25000`/`adjust_material_cents=6000`/`adjust_logistics_cents=8000`；详情/列表补差 13000/10000；既有 3622/split-3662/baseline-3681 测试经翻转后 exit 0 | 仍无物流输入或未预填；基准/总价/本次增加不含物流；低基准仍可提交或发请求；非法物流未拦截；payload 缺 `adjust_logistics_cents` 或金额错；单项低被拦截或无提示；详情无 `加价后物流费` 或新总价未含物流；回落夹具未沿用 `quote_logistics_cents`；历史非拆分误显示新标签；列表补差仍用旧公式 `¥100.00`；Naive 负例未判红；任一 token 不满足期望 |
| R3 | fix commit 后干净工作树；Node 22；四源文件 `repairService.js`、`RepairServiceAdjustForm.jsx`、`TechRepairSections.jsx`、`RepairServiceDetail.jsx`；定向十测试（3720 + baseline-3681 + split-3662 + 3622 + prefill-3719 + quote-total-3718 + 3727 + detail-3657 + detail-3661 + merchant-tech-3613）；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3720.sh r3`（`npx eslint` 四源文件 + `npx vitest run` 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3720/R3-mobile-build-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LOGISTICS_REGRESSION_INCLUDED=1` | 任一 ESLint/vitest/构建非 0；ESLint `no-undef` 非 0；定向回归未执行 3720 测试（缺 `UI_LOGISTICS_FIELD_PREFILL=1`/`UI_LOGISTICS_FALLBACK=1`）；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令；任一 token 不满足期望 |
| R4 | fix commit 后；backend 模块；迁移工件 3720 三测试；既有 repair service 测试（含 `TestRepairService_DetailSite` #3656 Rev3 对齐）+ #3622/#3662/#3681/#3720 + 2116 完整/收货/开始守卫 + bind 标签/迁移 | `bash scripts/verify-3720.sh r4`（`go build ./...` + `go test ./database -run '^TestMigration(Artifacts|Files)3720' -count=1` + `go test ./handlers -run '^(TestRepairService_|...)' -count=1`） | `docs/evidence/3720/R4-backend-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `MIGRATION_ARTIFACT_TEST_EXIT=0` | 任一编译失败；迁移工件登记缺列或负例未检出/迁移文件不成对；既有旧 payload/拆分加价/拒绝/结算/2116/bind 回归失败；#3681 期望金额未翻转或 #3720 新测试失败；任一 token 不满足期望 |
| R5 | 修改后的四份文档 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/database/database.md` | `bash scripts/verify-3720.sh r5`（文档 `grep` 新关键词与旧口径移除） | `docs/evidence/3720/R5-docs-check.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOCS_CHECK_EXIT=0` `DOCS_CASES_LOGISTICS=1` `DOCS_API_LOGISTICS=1` `DOCS_UI_LOGISTICS=1` `DOCS_DB_COLUMN=1` | 任一文档缺新关键词；cases/api 仍把原报价合计写成不含物流的旧口径；ui 仍无物流费输入/加价后物流费；database 缺 `adjust_logistics_cents`；api 未写明旧 payload 显式传入落库；任一 token 不满足期望 |

### Assertions

- headers：每条合同产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3720`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 13 个；R2 12 个；R3 7 个；R4 3 个；R5 5 个）。
- ID set：见各 Contract 行 assertion 列；负例 token `ADJ_LOGISTICS_NEGATIVE_RED=1`、`UI_LOGISTICS_NEGATIVE_RED=1` 必须为 1 证明断言可捕获回退；R3 `LOGISTICS_REGRESSION_INCLUDED=1` 证明新断言与既有维修回归均被运行。
- language：用户文案中文逐字断言（R2 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 + 物流费 ¥50.00 = ¥280.00`、`新物流费（全量，含原预估）`、`全量，如 50`、`新总价（全量）`、`本次增加`、`新总价不能低于原报价合计（¥280.00）`、`请填写正确的物流费`、`工时费低于原报价 ¥200.00`、`物流费低于原报价 ¥50.00`、`加价后物流费`、`继续需补差价`、`待决定：继续需补差价 ¥130.00`；R5 关键词 `adjust_logistics_cents`、`新物流费`、`新总价不能低于原报价合计`、`沿用`、`物料费 + 有效物流费`、`物流费不能为负`、`new_total_cents`、`旧 payload 显式传入`、`新物流费（全量，含原预估）`、`原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`、`加价后物流费`）。
- derived values：R1 payable/actual/prepaid/refund 数值见 G0 R1 行；R2 新总价 `25000+6000+8000=39000` 显示 `¥390.00`、delta `39000-28000=11000` 显示 `+¥110.00`、详情补差 `(35000+8000)-30000=13000` 显示 `¥130.00`、回落补差 `(35000+5000)-30000=10000` 显示 `¥100.00`；负例证明旧校验（不含物流）会放过低物流场景；布尔 token 为 1；退出码 token 为 0。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3720` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`。
- negative：见各 G0 行 negative 列；任一反例出现即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3720.sh r1` | `docs/evidence/3720/R1-backend-adjust-logistics.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_LOGISTICS_TEST_EXIT=0` `ADJ_LOGISTICS_PERSIST_PAYABLE=1` `ADJ_LOGISTICS_ACCEPT_SETTLE_MATCH=1` `ADJ_LOGISTICS_ONLY_DIFF=1` `ADJ_LOGISTICS_BELOW_BASELINE_REJECTED=1` `ADJ_LOGISTICS_NEGATIVE_VALUE_REJECTED=1` `ADJ_LOGISTICS_EQUAL_BASELINE_ALLOWED=1` `ADJ_LOGISTICS_LEGACY_FALLBACK=1` `ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1` `ADJ_LOGISTICS_OPTIONAL_DECLINE_SETTLE=1` `ADJ_LOGISTICS_MANDATORY_DECLINE_SETTLE=1` `ADJ_LOGISTICS_TIMELINE_NOTIFY=1` `ADJ_LOGISTICS_NEGATIVE_RED=1` | 同左 | 低基准被放行或写入 DB、负物流费被接受、等于基准被拒、未传物流字段不回落、旧 payload 显式物流未落库、拒绝分支误收物流调整、时间线/通知缺新物流费、负例不判红、测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3720.sh r2` | `docs/evidence/3720/R2-adjust-logistics-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LOGISTICS_UI_TEST_EXIT=0` `UI_LOGISTICS_FIELD_PREFILL=1` `UI_LOGISTICS_BELOW_BLOCKED=1` `UI_LOGISTICS_NEGATIVE_RED=1` `UI_LOGISTICS_TOTAL_DELTA=1` `UI_LOGISTICS_PAYLOAD_OK=1` `UI_LOGISTICS_ITEM_BELOW_HINT=1` `UI_LOGISTICS_INVALID_BLOCKED=1` `UI_LOGISTICS_DETAIL_DIFF=1` `UI_LOGISTICS_FALLBACK=1` `UI_LOGISTICS_LEGACY_COMPAT=1` `UI_LOGISTICS_MYREPAIRS_DIFF=1` | 同左 | 无物流输入/未预填、基准或总价不含物流、低基准仍可提交、非法物流未拦截、payload 缺 `adjust_logistics_cents`、详情无加价后物流费或新总价未含物流、回落失效、历史非拆分误加新标签、列表补差仍为 `¥100.00`、Naive 负例未判红、既有 3622/3662/3681 回归失败 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3720.sh r3` | `docs/evidence/3720/R3-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `LOGISTICS_REGRESSION_INCLUDED=1` | 同左 | 任一 ESLint/vitest/构建非 0、ESLint `no-undef` 非 0、定向回归未含 3720 测试、dist-weapp 非 base.wxml 含原生 HTML 标签、以全量 `npm run smoke` 作为行级命令 → 对应 token 反向 | dev |
| R4 | `bash scripts/verify-3720.sh r4` | `docs/evidence/3720/R4-backend-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` `MIGRATION_ARTIFACT_TEST_EXIT=0` | 同左 | 编译失败、迁移工件登记缺列/负例未检出/文件不成对、既有 #3622/#3662/#3681/2116/bind 回归失败、#3681 金额未翻转或 #3720 测试失败 → 对应 token 反向 | dev |
| R5 | `bash scripts/verify-3720.sh r5` | `docs/evidence/3720/R5-docs-check.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOCS_CHECK_EXIT=0` `DOCS_CASES_LOGISTICS=1` `DOCS_API_LOGISTICS=1` `DOCS_UI_LOGISTICS=1` `DOCS_DB_COLUMN=1` | 同左 | 任一文档缺新口径关键词、cases/api 仍写旧基准不含物流、ui 仍无物流费输入/加价后物流费、database 缺 `adjust_logistics_cents`、api 未写明旧 payload 显式传入落库 → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3720/R1-backend-adjust-logistics.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3720/R2-adjust-logistics-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3720/R3-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3720/R4-backend-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3720/R5-docs-check.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① 表单实现 = `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:34-178`；② 后端加价校验/落库/补差/文案 = `backend/handlers/repair_service.go:123-215,1540-1760`；③ 模型 = `backend/models/models.go:709-723`；④ 启动列校验/迁移工件 = `backend/database/db.go:523-527,735`、`backend/database/migrations/20261219001_repair_service_adjust_split_3662.{up,down}.sql`（镜像模板）；⑤ 前端共享工具/两入口/列表 = `frontend-mobile/src/utils/repairService.js`、`TechRepairSections.jsx:369-377`、`RepairServiceDetail.jsx:587-603,820-855,1086-1094`、`MyRepairs.jsx:363-368`；⑥ 文档权威 = `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/database/database.md`；⑦ 路由注册 = `backend/main.go:698,700,703,704,856,861,862`；⑧ 既有测试夹具/期望 = `repair_service_adjust_split_3662_test.go:29-53`、`repair_service_adjust_baseline_3681_test.go:55,69`、`page-smoke/repair-service-adjust-baseline-3681.test.jsx:47`、`page-smoke/repair-service-adjust-split-3662.test.jsx:153-163`；⑨ Rev 2 真值 = `origin/issue-3720` @ `a2c5fc454`（`backend/handlers/repair_service.go:1708-1713` 旧 payload 显式物流落库；`frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx:197-279` 实际断言补差 `¥130.00`、回落 `¥100.00`；`docs/evidence/3720/plan.md` 待同步 Rev 2）。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认基线包含 #3662/#3681/#3677 等（当前 `develop` HEAD `9e2466621`）；`git grep -n "adjust_logistics_cents\|新物流费" backend frontend-mobile docs` 预期无命中（若已被他单实现 → `root_cause: plan_stale` 回报，不覆盖）；核对 `max` 迁移版本为 `20261222001` 且 `20261225001` 未占用；核对 `docs/evidence/3720/` 无旧计划；确认本地预存未提交文件（`docs/evidence/3678/plan.md`、`docs/evidence/3722/`）与本单无关、不纳入本单改动。Rev 2 复核：`git show origin/issue-3720:backend/handlers/repair_service.go` 确认旧 payload 显式 `adjust_logistics_cents` 落库（选项 a 依据）；`docs/spec/api/api.md` §7.15.3/§7.15.9 与 `docs/cases/repair-service.md` RS-06 待改措辞；R2 计划金额以 fixture 推导 `43000−30000=13000`（`¥130.00`）为准，不得回改为 `¥150.00`。Rev 3 复核：合并 `origin/develop`（含 #3717/#3718/#3719/#3727/#3739 等），#3720 迁移因版本冲突顺延为 `20261225001`；#3719 预填/数字输入、#3718 双合计标签（含有效物流费）与 #3727 术语/地址均保留，`repair-service-adjust-prefill-3719.test.jsx` 期望按含物流全量口径翻转。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/adjust` | `backend/main.go:700`；`RepairServiceHandler.Adjust` | 新增 `adjust_logistics_cents` 校验/落库、全量下限、响应/文案 |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go:861`；`RepairServiceHandler.AdjustAccept` | 加价接受补差（测试验证 payable 含物流差额） |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go:862`；`RepairServiceHandler.AdjustDecline` | 可选/必选拒绝结算（验证不收取物流调整） |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 详情返回 `adjust_logistics_cents`（模型自动序列化） |
| `POST /api/repair-services/:id/quote` | `backend/main.go:698`；`RepairServiceHandler.Quote` | 夹具建单初始报价（含 `quote_material_cents`/`quote_logistics_cents`） |
| `POST /api/repair-services/:id/complete` | `backend/main.go:703`；`RepairServiceHandler.Complete` | 夹具完成修理（带照片）进入 dispatch |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go:704`；`RepairServiceHandler.Dispatch` | 发回实填物流 + 结算（验证 actual/prepaid/refund） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3720/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；accept 前复检。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机 WebView；R2 用真实 `render(`/`fireEvent`/`waitFor`/`screen` 验证共享 JSX DOM 可见性与请求调用，R3 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/H5 浏览器复测为部署侧人工验收（Out of Scope）。
- **数据初始化/执行顺序**：Rev 1 已由 `origin/issue-3720` @ `a2c5fc454` 实现（Round 1 audit 5/5 证据与 gate PASS）；**Rev 2 增量执行顺序**：① 按选项 (a) 修正 `docs/spec/api/api.md` §7.15.3/§7.15.9 与 `docs/cases/repair-service.md` RS-06 的旧 payload 措辞（显式传入落库、未传 NULL；API 文档含 `旧 payload 显式传入`）→ ② 模型/迁移注释与 `repair_service.go` 顶部注释同步措辞（无产品语义变更，D3 公式不变）→ ③ `backend/handlers/repair_service_adjust_logistics_3720_test.go` 旧 payload 测试新增显式物流覆盖并输出 `ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1` → ④ `scripts/verify-3720.sh` r1 校验新 token、r5 追加 api 关键词 `旧 payload 显式传入` → ⑤ 新 fix commit（文档+注释+测试+脚本）后在干净 worktree 运行 `bash scripts/verify-3720.sh all` 刷新 R1–R5 → ⑥ 同步 `docs/evidence/3720/plan.md`（逐字等于本 Accepted Plan Rev 2）、刷新 `docs/evidence/3720/evidence.json`（commit=最新 fix commit，`plan_sha256` 与 `plan.md` 一致，合同行 command/assert/expected/negative 逐字对齐本计划，5/5 `pass=true`，`checks_applied` 含 `light-heavy.md`/`verification-matrix.md`/`plan-completeness.md`/`api-path-check.md`/`contract-check.md`）与 `docs/evidence/3720/pre-ready-3720.json`（重跑 `pre-ready-check.sh` 持久 gate 报告），提交证据并推送 `issue-3720`；不得改 D3 公式或把测试期望改为 `¥150.00`。

### Contract Derivation（Contract A/B/C/S）

- **Contract C（前端提交 ≡ 后端入口）**：表单 JSON 键 `new_quote_cents`（int64 分，= labor+material）、`adjust_labor_cents`（*int64 分）、`adjust_material_cents`（*int64 分）、`adjust_logistics_cents`（*int64 分，≥0，失败文案 `请填写正确的物流费`）、`adjust_type`、`adjust_note`、必选 `incurred_cents` ↔ `Adjust` struct json tag 逐字一致；`apiFetch ${env.apiBaseUrl}/repair-services/:id/adjust`（`apiBaseUrl` 含 `/api`，不重复 `/api`，符合 api-path-check）。
- **Contract B（响应 ≡ 消费方）**：`Adjust` 响应新增 `adjust_logistics_cents`/`new_total_cents`（前端不依赖，alert 用 `payable_cents`）；详情 `repair` 模型 JSON 含 `adjust_logistics_cents`，前端 `rr = detail?.repair || {}` 读取（`adjustLogisticsCents` 对 null/undefined 防御回落 `quote_logistics_cents`）；列表模型同源。
- **Contract A（写格式 ≡ 所有读取方）**：写：`Adjust` 落库 `repair_requests.adjust_logistics_cents`（bigint NULL/值）；读：`repairServiceAdjustLogisticsCents`（后端补差/结算口径）、`adjustLogisticsCents`/`adjustDisplayTotalCents`/`adjustPendingDiff`（前端展示/列表）、详情/列表模型 JSON 序列化。全仓 `grep -rn "adjust_logistics_cents" backend frontend-mobile docs` 在实现后必须覆盖上述全部读取方；未传/历史 NULL 读取走回落 `quote_logistics_cents`，旧 payload 显式传入时同样落库并被上述读取方按有效物流费读取（选项 a）。
- **Contract S（结构兼容 / 新老形式推导）**：
  1. **新/旧形式判别规则**：`adjust_logistics_cents != NULL` = 显式调整后物流费（全量；含拆分请求或旧 payload 显式传入）；NULL = 未调整（#3662/#3681 历史拆分记录、#3622 旧 payload 未传该字段、新客户端未传该字段的兼容请求）→ 有效物流 = `quote_logistics_cents`；拆分/旧 payload 判别沿用 `adjust_labor_cents != nil && adjust_material_cents != nil`（旧 payload 显式传入新物流列时仍按记录为 NULL 走旧口径 `adjusted_quote_cents + 原物料费 + 有效物流费`）。
  2. **存量迁移性**：无需回填/数据迁移；新增列可空，历史记录保持 NULL 并由回落路径兼容读取；旧客户端不传新字段时行为与 #3681 完全一致（补差/结算数值等价）。
  3. **正负迁移推导**：正向（旧→新）：旧记录在详情显示回落 `quote_logistics_cents`、补差/结算公式化简回旧值；反向（新→旧）：新客户端提交的值落列并在新后端/新前端一致读取；若回滚到旧二进制，#3622/#3681 旧代码忽略 `adjust_logistics_cents` 列（列可空不阻断启动/校验），但**进行中的 `adjust_pending` 记录若 `adjust_logistics_cents != quote_logistics_cents` 会按旧公式漏算物流差额** → 发布/回滚注意：先确认无进行中的物流调整记录或由人工按本计划口径处理；该不可逆点已记录于 Decision Lock D4。
  4. **实现前确认**：结构性契约由 Issue #3720（Owner 反馈）提出，字段名/关系/兼容规则在 Decision Lock D1/D4/D8 锁定；Rev 2 按 Round 1 audit 锁定旧 payload 显式物流契约选项 (a)。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 字段命名与关系：新增 `repair_requests.adjust_logistics_cents bigint NULL`（模型 `AdjustLogisticsCents *Cents`，json `adjust_logistics_cents`）= 加价后新物流费（全量绝对值，含原预估）；`quote_logistics_cents` 保持初始报价物流预估不变；有效加价后物流费 = `adjust_logistics_cents` 非空取之，否则回落 `quote_logistics_cents`（nil→0）；迁移 `20261225001` up/down 成对 + `defaultMigrationArtifacts` 登记 + `db_artifacts_3720_test.go` | Architect（依 Issue「明确字段名及与 quote_logistics_cents 的关系，必要时加迁移/模型/启动校验」） | 已锁定：R1 `ADJ_LOGISTICS_PERSIST_PAYABLE=1`/`ADJ_LOGISTICS_LEGACY_FALLBACK=1`，R4 `MIGRATION_ARTIFACT_TEST_EXIT=0` | 若要求复用 `quote_logistics_cents` 覆盖写入或其它字段名 → 回 Architect 出 Rev 2（并处理新增/修改迁移） |
| D2 全量总价与下限：拆分 `new_quote_cents` 保持新修理费总价（工时+物料，不含物流）；全量新总价 = `new_quote_cents + effectiveLogistics`；原报价全量合计 = `quote_repair_cents + quote_material_cents + quote_logistics_cents`；低于 → 后端 40002 `新总价不能低于原报价合计（¥X）`（X 含物流）、前端红字同文并禁用提交；等于允许；允许内部结构调整（单项低仅提示不拦截）；`incurred_cents` 上限仍比 `new_quote_cents`；新增 40002 `物流费不能为负` | Architect（依 Issue #3681 回归 + 全量计入口径） | 已锁定：R1 `ADJ_LOGISTICS_BELOW_BASELINE_REJECTED=1`/`ADJ_LOGISTICS_EQUAL_BASELINE_ALLOWED=1`/`ADJ_LOGISTICS_NEGATIVE_VALUE_REJECTED=1`/`ADJ_LOGISTICS_ONLY_DIFF=1`/`ADJ_LOGISTICS_NEGATIVE_RED=1`；R2 `UI_LOGISTICS_BELOW_BLOCKED=1`/`UI_LOGISTICS_TOTAL_DELTA=1`/`UI_LOGISTICS_ITEM_BELOW_HINT=1`/`UI_LOGISTICS_NEGATIVE_RED=1` | 若发现期望值与 fixture 矛盾 → `root_cause: plan_gap` 升级，不擅自改断言 |
| D3 补差与结算口径：补差统一 = `max(0, 全量新总价 − 原报价全量合计)`；接受后补差使预付 = 新工时+新物料+有效新物流，发回 `actual` 仍 = 新工时+新物料+`legsTotal`（按实际分段物流对账）；可选拒绝/必选拒绝不收取调整后物流费（`prepaid` 保持原报价，`actual` 按原报价/已产生工时费+原物料+`legsTotal`） | Architect（依 RS-08 现有结算模型 + Issue 期望 3） | 已锁定：R1 `ADJ_LOGISTICS_ACCEPT_SETTLE_MATCH=1`/`ADJ_LOGISTICS_OPTIONAL_DECLINE_SETTLE=1`/`ADJ_LOGISTICS_MANDATORY_DECLINE_SETTLE=1` | 若 Owner 要求物流费直接替代实际分段物流结算 → 另立 Issue/Rev 2 |
| D4 兼容与文案：历史加价记录/旧 payload 无 `adjust_logistics_cents` → 回落 `quote_logistics_cents`，不回填；旧 payload（非拆分）保留 #3622 旧模板与 `新修理费总价`/`加价后修理费` 标签；拆分文案：表单 `新物流费（全量，含原预估）`/placeholder `全量，如 50`/基准行 `原报价：工时费 ¥X + 物料费 ¥Y + 物流费 ¥Z = ¥W`/`新总价（全量）`/`本次增加`/`物流费低于原报价 ¥Z`/`请填写正确的物流费`；时间线/通知含「新物流费」「物流费」与新全量总价；响应追加 `adjust_logistics_cents`/`new_total_cents`；回滚注意见 Contract S | Architect（依 Issue 期望 1/3/4 与既有 #3622/#3662/#3681 文案） | 已锁定：R1 `ADJ_LOGISTICS_TIMELINE_NOTIFY=1`，R2 `UI_LOGISTICS_FIELD_PREFILL=1`/`UI_LOGISTICS_PAYLOAD_OK=1`/`UI_LOGISTICS_DETAIL_DIFF=1`/`UI_LOGISTICS_FALLBACK=1`/`UI_LOGISTICS_LEGACY_COMPAT=1`/`UI_LOGISTICS_MYREPAIRS_DIFF=1`，R5 四份文档 token | 文案变更需同步计划与测试，否则不得接受实现 |
| D5 文档先行与语义权威：`target_semantics`（Issue #3720 为目标口径，旧文档/旧测试为 `historical_baseline`）；`[Core Update Required]`：先改 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/database/database.md`；不改 symlink/H5-weapp 差异文档 | Architect | 已锁定：R5 `DOCS_CASES_LOGISTICS=1`/`DOCS_API_LOGISTICS=1`/`DOCS_UI_LOGISTICS=1`/`DOCS_DB_COLUMN=1` | 文档未先改 → `/work` 不进入代码实现（Core Update 为前置步骤） |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` 为宽泛/流程/规模标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已读取 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `contract-check.md`；analyze 阶段遵守 light 边界；`size:M` 由本计划按 rubric 重估为 L（迁移+API/DB+多文件），`accept` 由 `workload-label.sh` 更新 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：不改 PC 后台（`MerchantRepairList.jsx` 只读展示）/其它维修流程/初始报价接口语义；不改 `/pay/calculate` 明细项构成（金额由 `repairServicePaymentAmount` 权威重算自动跟随）；不新增页面/路由/weapp 薄壳；不做数据回填；不修改既有 #3622/#3662/#3681 除列出的翻转断言外的其他断言；不运行全量 `go test ./...`/`npm run smoke` 作为行级证据（批次 gate 承担）；不执行预生产发布、真机/浏览器人工验收；已存在未提交文件（`docs/evidence/3678/plan.md`、`docs/evidence/3722/`）不触碰 | Architect（依 Issue 与最小增强范围） | 已锁定：Out of Scope 逐项列出；R1–R5 行级证据 | 发现阻塞项回 Architect 扩展计划 |
| D8 旧 payload 显式 `adjust_logistics_cents` 契约（Round 1 audit Bug 2 锁定）：选择**选项 (a)**——以当前 handler 行为为准，`adjust_logistics_cents != nil` 时无论是否拆分（`splitPresent`）均落库非 NULL；未传为 NULL 并回落 `quote_logistics_cents`。同步修正 `docs/spec/api/api.md` §7.15.3/§7.15.9 与 `docs/cases/repair-service.md` RS-06 措辞（“旧 payload 显式传入时落库、未传时 NULL”），并在 R1 增加旧 payload 显式物流断言 | Architect（Round 1 audit REJECT / FIXREVIEW_ESCALATION plan_delta） | 已锁定：R1 `ADJ_LOGISTICS_LEGACY_EXPLICIT_PERSIST=1`，R5 `DOCS_API_LOGISTICS=1`（含 `旧 payload 显式传入` 关键词） | 若后续要求强制 NULL → 另立 Rev 3 并改 handler + 测试，不得静默回退 |

## Out of Scope

- 不修改 PC 后台维修服务列表/详情（`MerchantRepairList.jsx` 只读 `报价修理费`/`物流费预估`/`加价后修理费` 展示）与其它维修流程（v3 租赁乐器维修、保修维修）。
- 不修改初始报价表单/接口语义（`RepairServiceQuoteForm.jsx`、`POST /api/repair-services/:id/quote` 保持原行为）；不修改标准支付页 `/pay/calculate` 的明细项构成（金额自动跟随 `repairServicePaymentAmount` 新口径）；不修改评价/分段物流/发回接口请求契约。
- 不新增/修改 API 路由、页面、weapp 薄壳、`app.config.ts`；不新增平台专属或本机专属文件；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增可接受差异）。
- 不做历史数据回填/数据迁移（`adjust_logistics_cents` 允许 NULL，读取回落 `quote_logistics_cents`）；不修改生产/预生产数据库；不执行预生产发布/部署、真实微信真机/H5 浏览器人工复测（部署侧人工验收另走 accept 后 `ops-followup.sh` 清单）。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）。
- 除「被翻转的既有断言」列明的 3 处测试期望（后端 #3681 消息金额、前端 #3681 基准行、前端 #3662 新总价）外，不修改其他既有测试断言（Rev 2 的旧 payload 显式物流断言为新增覆盖，不改变既有断言语义）；不改变 D3 补差/结算公式与产品代码语义（Rev 2 仅文档措辞、测试覆盖、注释与证据同步）；不触碰工作区预存的无关未提交文件（`docs/evidence/3678/plan.md` 修改、`docs/evidence/3722/` 未跟踪目录）。

### Workload

- Size: L
- Basis: 新增数据库迁移 up/down（`adjust_logistics_cents`）+ `db.go` 迁移工件登记 + 模型字段 + 数据库迁移工件测试；后端 handler 1 文件（helpers/校验/落库/补差/响应/文案）+ 1 个新 Go 测试 + 1 个既有 Go 测试金额翻转；前端 4 个共享源文件 + 1 个新 vitest render 测试 + 2 个既有测试断言翻转；4 份核心文档 Core Update；1 个证据 runner（5 行合同、5 个证据产物）；含 DB migration/API 契约扩展，按 `docs/ops/workload-sizing.md` 归为 L（Issue 预置 `size:M`，accept 重估更新）。Rev 2 增量：R2 计划算术修正（`¥130.00`/`13000`）+ 旧 payload 显式物流契约选项 (a) 的文档措辞/注释/测试覆盖/证据同步，不新增功能范围
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/models/models.go`
- `backend/database/db.go`
- `backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.up.sql`
- `backend/database/migrations/20261225001_repair_service_adjust_logistics_3720.down.sql`
- `backend/database/db_artifacts_3720_test.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_adjust_logistics_3720_test.go`
- `backend/handlers/repair_service_adjust_baseline_3681_test.go`
- `frontend-mobile/src/utils/repairService.js`
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-logistics-3720.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-prefill-3719.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`
- `scripts/verify-3720.sh`

文档（Core Update）：

- `docs/cases/repair-service.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/database/database.md`

证据产物：

- `docs/evidence/3720/plan.md`
- `docs/evidence/3720/R1-backend-adjust-logistics.txt`
- `docs/evidence/3720/R2-adjust-logistics-ui.txt`
- `docs/evidence/3720/R3-mobile-build-regression.txt`
- `docs/evidence/3720/R4-backend-regression.txt`
- `docs/evidence/3720/R5-docs-check.txt`
- `docs/evidence/3720/evidence.json`
- `docs/evidence/3720/pre-ready-3720.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*




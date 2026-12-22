## Accepted Plan (Rev 2)

Issue: #3681 — [Enhancement][维修服务] 加价表单明确「全量（含原价）」口径并校验新总价不低于当前有效基准
Checks-Index: v1

Tags: enhancement, code:go, code:js, doc

> **selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "enhancement,status:todo,size:M,agent:node-opencode-s16-p16-cab4e0" --files "backend/handlers/repair_service.go,backend/handlers/repair_service_test.go,frontend-mobile/src/components/RepairServiceAdjustForm.jsx,frontend-mobile/src/components/TechRepairSections.jsx,frontend-mobile/src/pages/RepairServiceDetail.jsx,frontend-mobile/src/utils/repairService.js,docs/spec/api/api.md,docs/spec/ui/ui.md,docs/cases/repair-service.md" --list`
> → `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
> `WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` / `agent:node-opencode-s16-p16-cab4e0` 为流程/规模/占用标签（登记于 Decision Lock D7）；`WARN:CHECK_CAP dropped=enum-validation.md,diag-feasibility.md,fn-contract-check.md,core-doc-check.md,core-update-audit.md,design-doc-coverage.md,db-migration-check.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md` 未选模块不打开，按内联最小步骤记录 `SKIP:CHECK_NOT_SELECTED`。本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `go build/test`、`npm`、`make`、全量 pre-ready、未创建 worktree；运行期证据由 `/work` 在 heavy 结点生成。

> 核心文档一致性：已读 `AGENTS.md` `## Core Documents`、`docs/cases/repair-service.md`（RS-06/RS-08/RS-12/RS-API）、`docs/spec/api/api.md` §7.15.3/§7.15.9/§7.15.10、`docs/spec/ui/ui.md` §3.25。任务 body 未含 `## Core Update` / `## 核心修改` 章节，但本单修改加价表单用户文案、新增后端下限校验与「已接受后禁止再次加价」契约，会改变上述核心文档记录的口径 → 按 `[Core Update Required]` 处理，先改文档再改代码（见 `## Core Update`）。不改 `docs/topics/iam/iam.md`（symlink）与 `docs/cases/h5-weapp-differences.md`（两端共用同一 `.jsx`，无新增可接受差异）。

> Rev 2（plan_gap 处置，见 comment #2）：采纳 work 的 Option 1 —— 将 `backend/handlers/repair_service_test.go` 纳入 Files/Scope，**仅**修正 `TestRepairService_DetailSite` 的陈旧期望以匹配已合并的 #3656 Rev3 可见性语义（`repair_visibility_3656_test.go` 的 `B3656_SITE_SERVICE_DENIED` / `B3656_SERVICE_DETAIL_PARITY` 已断言同语义），不修改 `Get`/可见性生产代码；R4 合同令牌不变（`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0`），基线对齐后 R4 可确定性 exit 0。详见 F10、§1.3.1 与「被翻转的既有断言」。

## 0. 现状与真值核对（只读，baseline `origin/develop`）

| # | 事实 | 位置（可复现） | 说明 |
|---|------|----------------|------|
| F1 | 共享加价表单当前标签为 `工时费（元）` / `物料费（元；材料/配件费，可空）`，placeholder `如 200` / `如 30`，只读行 `新总价（工时费+物料费）`；无当前基准展示、无「本次增加」、无下限提示/禁用 | `frontend-mobile/src/components/RepairServiceAdjustForm.jsx:107-146` | Issue 第 1、2 点直接现象；调用方 `TechRepairSections.jsx:354-362` 与 `RepairServiceDetail.jsx:1037-1050` 均只传 `serviceId` |
| F2 | 后端 `Adjust` 校验工时费/物料费成对非负、工时费>0、`new_quote_cents = labor + material`、类型/说明/必选 incurred；**未校验新总价下限**；`updated_at` 后直接更新落库 | `backend/handlers/repair_service.go:1468-1650` | 当前 `diff = max(0, new_total - (quote_repair + quote_material))` 会把低于原报价的新总价按更低金额结算（`repairServicePaymentAmount`/`repairServiceRepairOnly` 同源） |
| F3 | 后端 `Adjust` 只允许 `rr.Status == repairing`；**未禁止已接受加价后再次 adjust**。`quote_status=accepted` 既表示「初始报价已接受」也表示「加价已接受」；区分已接受过加价需用 `quote_status == "accepted" && adjusted_quote_cents != nil`（初始报价接受时 `adjusted_quote_cents` 为 NULL） | `backend/handlers/repair_service.go:1165-1171`（初始 accept 置 `quote_status=accepted`）、`:1695`（AdjustAccept 置 accepted）、`:1545-1580`（Adjust 无 accepted 守卫）、`:64-92`（补差公式） | Issue 第 3 点；若仅按 `quote_status=accepted` 拦截会误封所有正常首轮加价（初始报价 accept 后即为 accepted） |
| F4 | 模型已有 `quote_repair_cents` / `quote_material_cents` / `adjusted_quote_cents` / `adjust_labor_cents` / `adjust_material_cents` / `quote_status`，列表与详情响应直接序列化模型；既有 `repairServiceOriginalTotal` 可抽为下限基准 = `quote_repair_cents + quote_material_cents` | `backend/models/models.go:706-717`；`frontend-mobile/src/components/TechRepairSections.jsx:118-124`（列表返回 `repair_requests` 模型）；`RepairServiceDetail.jsx:233`（`detail.repair`） | 无需数据库迁移；前端两调用方均能取到基准字段 |
| F5 | 既有前端共享工具 `frontend-mobile/src/utils/repairService.js` 已有 `adjustPendingDiff(rr)`（#3662），可追加 `adjustBaseCents(rr)` / `adjustAlreadyAccepted(rr)` 供表单与两入口共用 | `frontend-mobile/src/utils/repairService.js:1-13` | 避免在 `TechRepairSections` / `RepairServiceDetail` 内联重复基准/已接受判断 |
| F6 | 既有测试渲染表单时使用旧 placeholder/标签：`repair-service-adjust-3622.test.jsx:63,85`（`如 200`）；`repair-service-adjust-split-3662.test.jsx:48-52,58-59,85,94`（`工时费（元）`、`物料费（元；材料/配件费，可空）`、`新总价（工时费+物料费）`、`如 200`、`如 30`） | `git grep -n "如 200\|工时费（元）" frontend-mobile/scripts` | 文案变更后必须同步翻转这两处既有断言（列入「被翻转的既有断言」），否则既有回归会红 |
| F7 | 既有后端测试夹具：`setup3662RepairingOrder(t, f, quoteRepair, quoteMaterial, quoteLogistics, desc)` 建单到 `repairing`（初始报价已接受、`quote_status=accepted`、`adjusted_quote_cents=NULL`）；既有 `TestRepairService_AdjustAcceptPaysDifference` / `TestRepairService3622_*` / `TestRepairService3662_*` 均在初始 accept 后正常发起首轮 adjust，且新总价均 ≥ 原报价 | `backend/handlers/repair_service_adjust_split_3662_test.go:29-53`；`backend/handlers/repair_service_test.go:277-300`；`repair_service_adjust_3622_test.go:54-120,330-340` | 新下限/已接受守卫必须不破坏这些既有首轮加价路径；需新增 `TestRepairService3681_*` 覆盖下限与重复加价 |
| F8 | 现有 API 文档 §7.15.9 的 40002/40900 错误列表未列下限错误与「已接受过加价」40900；cases RS-06 未写全量口径/下限/单次已接受；ui §3.25 仍写旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）` | `docs/spec/api/api.md:5217-5231`；`docs/cases/repair-service.md:155-171,260`；`docs/spec/ui/ui.md:3622-3625` | Core Update 必须同步三份文档（R5 静态断言） |
| F9 | 复核路由注册（`backend/main.go` 已注册，不新增/不修改路由）：`POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`、`GET /api/user/repair-services/:id`、`POST /api/repair-services/:id/dispatch`、`POST /api/repair-services/:id/quote`、`POST /api/repair-services/:id/complete` | `bash scripts/api-endpoint-check.sh --extract`（见 Input Truth 端点表） | 端点表规则遵守 |
| F10 | **基线既有失败（Rev 2 plan_gap 处置）**：`TestRepairService_DetailSite` 仍按旧语义断言网点员工读详情 200、跨租户员工 404；#3656 Rev3（合并 `aa8d5c46a`，Owner 2026-12-20 矩阵：网点级无服务单能力）之后 `Get` 对无能力服务单请求 fail-closed 返回 403/40300（商户上下文员工仍可读 200），#3656 自己的 `repair_visibility_3656_test.go`（`B3656_SITE_SERVICE_DENIED` / `B3656_SERVICE_DETAIL_PARITY`）已断言同语义，但 `rebuild` 时漏同步 `TestRepairService_DetailSite` | `backend/handlers/repair_service_test.go:493-549`；`backend/handlers/repair_service.go:699-705`（`Get`→`allowsServiceOrder`）；`backend/handlers/repair_visibility.go:497-517`；`backend/handlers/repair_visibility_3656_test.go`（`siteSvcDetailCode == 403`、`codeStaffSvc == 200`）；`git show aa8d5c46a -- backend/handlers/repair_service_test.go`（#3656 只改了 TaskListScopes） | 该陈旧断言在 `origin/develop`（`51394da55`）独立复现失败（`TestRepairService_DetailSite` 期望 200/404 实际 403/403）；R4 回归含 `TestRepairService_`，不修复则 `BACKEND_REGRESSION_EXIT=0` 不可达。Rev 2 选择**在当前单内对齐该陈旧测试**（仅改测试期望，不改 `Get`/可见性生产代码），不采用 baseline-aware 豁免以免掩盖该测试后续回归 |

## 1. 实现设计（实现前锁定）

### 1.1 业务口径（Decision Lock D1–D4 已锁定）

1. **保留全量绝对值口径**：`adjust_labor_cents` / `adjust_material_cents` 仍是「新的全量工时费 / 全量物料费（含原价）」，`new_quote_cents = adjust_labor_cents + adjust_material_cents`；不改后端字段、不改结算语义、不加数据库迁移。
2. **当前有效基准**：`quote_repair_cents + quote_material_cents`（原报价合计；当前有效基准即原报价，因为已接受加价后禁止再次加价，见第 4 点；可选增项被拒后未付款/未改结算，基准仍为原报价）。
3. **下限校验（前后端一致）**：新总价 `<` 原报价合计 → 拒绝；`>=` 允许（含相等）。允许内部结构调整（单项低于原报价但总价不低于基准）：前端给出该单项低于原报价的提示，但不拦截；后端只校验总价下限。
4. **连续加价（Issue 第 3 点选定方案：已接受后禁止再次 adjust）**：`repairServiceHasAcceptedAdjust(rr)` = `rr.QuoteStatus == "accepted" && rr.AdjustedQuoteCents != nil`（初始报价接受时 `adjusted_quote_cents` 为 NULL，不误封首轮加价）。满足该谓词时 `Adjust` 返回 `409 / 40900 / 该维修单已接受过加价，不能再次发起加价`；前端 `repairing` 入口在 `adjustAlreadyAccepted(rr)` 时隐藏「发起加价」并显示「已接受过加价，不能再次发起加价」。可选增项被拒（`quote_status=declined`，`adjusted_quote_cents` 非空但 `quote_status != accepted`）后仍可再次发起加价，基准仍为原报价（因为拒绝时用户未补差价，结算仍按原报价）。选择该方案避免新增「上次已接受基线」列/迁移，保持 Issue「保留现有全量口径，不改后端字段/结算语义」约束。
5. **错误形态**：后端下限 40002 文案固定 `新总价不能低于原报价合计（¥230.00）`（`fmt.Sprintf("新总价不能低于原报价合计（¥%s）", yuanCents(baseTotal))`）；前端红字同文（`新总价不能低于原报价合计（¥230.00）`）。

### 1.2 后端（`backend/handlers/repair_service.go`）

- 新增纯函数（同文件，供 `Adjust` 与后续复用；`repairServicePaymentAmount` 现有公式保持不变）：
  ```go
  // #3681：原报价合计（当前有效基准 = 工时费 + 物料费）
  func repairServiceOriginalTotal(rr *models.RepairRequest) int64 {
      if rr.QuoteRepairCents == nil {
          return 0
      }
      return int64(*rr.QuoteRepairCents) + int64(repairServiceMaterialCents(rr))
  }

  // #3681：是否已接受过加价（初始报价 accept 也会置 quote_status=accepted，但 adjusted_quote_cents 为空）
  func repairServiceHasAcceptedAdjust(rr *models.RepairRequest) bool {
      return rr.QuoteStatus == "accepted" && rr.AdjustedQuoteCents != nil
  }
  ```
- `Adjust` 在既有校验（binding、负数、split 成对/非负/工时费>0/总和一致、类型、说明、必选 incurred）以及角色/租户/状态/`QuoteRepairCents != nil` 检查**之后**、写库**之前**新增（保持既有 40002 校验与 403/404/409 语义顺序不翻转）：
  1. `if repairServiceHasAcceptedAdjust(rr) { c.JSON(http.StatusConflict, gin.H{"code": 40900, "message": "该维修单已接受过加价，不能再次发起加价"}); return }`
  2. 下限校验：
     ```go
     baseTotal := repairServiceOriginalTotal(rr)
     if splitPresent {
         if *body.AdjustLaborCents+*body.AdjustMaterialCents < baseTotal {
             c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": fmt.Sprintf("新总价不能低于原报价合计（¥%s）", yuanCents(baseTotal))})
             return
         }
     } else if body.NewQuoteCents+int64(repairServiceMaterialCents(rr)) < baseTotal {
         // 旧 payload：new_quote_cents 为新修理费（不含原物料费），结算仍加原物料费；等价于 new_quote_cents < quote_repair_cents。
         c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": fmt.Sprintf("新总价不能低于原报价合计（¥%s）", yuanCents(baseTotal))})
         return
     }
     ```
  3. 既有 `updates`、`diff`、时间线、通知与响应结构保持不变（下层校验拒绝时 DB 零写入）。
- 顶部注释 `repair_service.go:35-41` RS-06 说明补充「新总价为全量绝对值（含原价），不得低于原报价合计；已接受过加价后禁止再次 adjust」。

### 1.3 后端测试（新增 `backend/handlers/repair_service_adjust_baseline_3681_test.go`）

复用 `setupRepairServiceFixture` / `setup3662RepairingOrder` / `svcPost` / `svcPay`，遵守测试夹具契约（统一 `testutils`/夹具，无自建连接/DDL/清表），所有测试名以 `TestRepairService3681_` 开头，输出合同 token：

- `TestRepairService3681_LowerBoundValidation`（夹具：`quote_repair=20000, quote_material=3000, quote_logistics=5000`，基准 23000）：
  - 初始 accept 后 `quote_status=accepted` 但 `adjusted_quote_cents=NULL`，首次 adjust 必须被允许（`ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED=1`）；
  - 拆分低于基准 `labor=15000, material=6000, new_quote_cents=21000`（optional）→ `40002` 且 message 含 `新总价不能低于原报价合计（¥230.00）`，DB 未改变（status 仍 repairing，`adjust_type` 空，`adjust_labor_cents`/`adjust_material_cents`/`adjusted_quote_cents` 仍 NULL）→ `ADJ_BASELINE_BELOW_REJECTED=1`；
  - 旧 payload 低于基准 `new_quote_cents=19000, incurred_cents=1000, mandatory`（无 split 字段，effective total 19000+3000=22000 < 23000）→ `40002` 同文案且 DB 未改变 → `ADJ_LEGACY_BELOW_BASELINE_REJECTED=1`；
  - 可证伪负例：内联 `naiveOnlyCheckRepair := 21000 >= 20000` 为 true（只看原修理费会放过），而真实 `Adjust` 已拒绝 21000 → 两者不一致输出 `ADJ_BASELINE_NEGATIVE_RED=1`；
  - 等于基准 `labor=20000, material=3000, new_quote_cents=23000`（optional）→ `20000`、`payable_cents=0`、状态 `adjust_pending` → `ADJ_BASELINE_EQUAL_ALLOWED=1`；同时说明初始 accepted 首轮可提交（`ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED=1` 置 1）。
- `TestRepairService3681_ItemBelowBaseAllowedAndRetryAfterDecline`（新夹具同报价 20000/3000/5000）：
  - 单项低于基准但总价不低于：`labor=18000, material=6000, new_quote_cents=24000`（optional）→ `20000`、`payable_cents=1000`，DB 存 `adjust_labor_cents=18000`/`adjust_material_cents=6000`/`status=adjust_pending` → `ADJ_ITEM_BELOW_TOTAL_ALLOWED=1`；
  - 顾客 `POST /api/user/repair-services/:id/adjust/decline` → `{status:"repairing", action:"continue"}`、`quote_status=declined`；再次拆分 adjust `labor=20000, material=4000, new_quote_cents=24000`（optional）→ `20000`、`status=adjust_pending`、`quote_status=pending`（基准仍为原报价）→ `ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED=1`。
- `TestRepairService3681_SecondAdjustAfterAcceptedRejected`（新夹具同报价 20000/3000/5000，初始已付 28000）：
  - 首次 optional 拆分 `labor=25000, material=10000, new_quote_cents=35000` → `20000`、`payable_cents=12000`；customer accept → payable 12000 → `svcPay(t, f, id, 12000)` 回调后 `status=repairing`、`quote_status=accepted`、`adjust_labor_cents=25000`/`adjust_material_cents=10000`/`adjusted_quote_cents=35000`；
  - 再次 adjust（`labor=26000, material=10000, new_quote_cents=36000`, optional）→ `409 / 40900`、message 含 `已接受过加价`，DB 保持首次 accepted 值不变 → `ADJ_SECOND_AFTER_ACCEPT_REJECTED=1`。

### 1.3.1 基线陈旧断言对齐（`backend/handlers/repair_service_test.go`，仅 `TestRepairService_DetailSite`）

> Rev 2 处置 work `plan_gap`（comment #2）：R4 回归在干净基线已因 `TestRepairService_DetailSite` 失败，根因是 #3656 Rev3 语义（网点级无服务单能力 → 403/40300；商户上下文员工可读 → 200）合并时漏同步该旧测试，与 #3681 实现无关（本单不修改 `Get`/`allowsServiceOrder`/可见性生产代码）。

- 仅修改 `TestRepairService_DetailSite`（`backend/handlers/repair_service_test.go:493-549`）：
  1. 保留顾客读取 200、`site` 块缺省、`merchant` 地址块、无 site 单商户地址来源断言不变；
  2. 网点上下文员工 `staff := testutil.MakeSiteMember(f.tenantID, f.siteID, f.techID)` 读详情 → 由旧 `200` 翻转为 `403` 且响应 `code == 40300`（#3656 Rev3：网点级无服务单能力），注释同步为「网点上下文员工 → 403（#3656 Rev3：网点级无服务单能力）」；
  3. 新增商户上下文员工读详情正例（保持原「员工可读详情」覆盖）：`merchantStaff := testutil.TestActor{TenantID: f.tenantID, OrgID: f.orgID, UserID: f.techID, Role: "merchant_admin"}` → `getDetail(merchantStaff)` 返回 `200`（与 `repair_visibility_3656_test.go` 的 `codeStaffSvc == 200`、`TaskListScopes` 的 merchantActor 写法一致）；
  4. 跨租户员工 `otherStaff` → 由旧 `404` 翻转为 `403` 且响应 `code == 40300`（`Get` 对非本人且无能力调用者 fail-closed 403；与 `repair_visibility_3656_test.go` 跨商户服务单详情 403 一致）；注释同步为「跨租户员工 → 403/40300（#3656 Rev3 fail-closed，不按租户存在性返回 404）」。
- 不修改 `repair_service_test.go` 其他测试的任何断言；不修改 `repair_service_adjust_3622_test.go` / `repair_service_adjust_split_3662_test.go`。
- 对齐后 `go test ./handlers -count=1 -run '^TestRepairService_DetailSite$'` 与 R4 定向回归必须 exit 0。

### 1.4 前端（H5 + weapp 共用 `.jsx`，单一实现）

- `frontend-mobile/src/utils/repairService.js` 追加共享纯函数（保留 `adjustPendingDiff` 不变）：
  ```js
  // #3681：当前有效加价基准（原报价合计，全量口径）与是否已接受过加价
  export function adjustBaseCents(rr) {
    const laborCents = Number(rr?.quote_repair_cents || 0)
    const materialCents = Number(rr?.quote_material_cents || 0)
    return { laborCents, materialCents, totalCents: laborCents + materialCents }
  }
  export function adjustAlreadyAccepted(rr) {
    return rr?.quote_status === 'accepted' && rr?.adjusted_quote_cents != null
  }
  ```
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`：
  - 新增可选 props `baseLaborCents = 0`、`baseMaterialCents = 0`（缺省 0 兼容未传调用方/既有测试）；派生 `baseLabor`/`baseMaterial`/`baseTotal`、`delta = totalCents - baseTotal`、`belowBase = totalCents < baseTotal`、`laborBelowBase = laborCents < baseLabor`、`materialBelowBase = materialCents < baseMaterial`。
  - 表单顶部显示基准：`<Text>原报价：工时费 ¥{formatCents(baseLabor)} + 物料费 ¥{formatCents(baseMaterial)} = ¥{formatCents(baseTotal)}</Text>`；
  - 标签/placeholder 改为：`新工时费（全量，含原价）` / placeholder `全量，如 250`；`新物料费（全量，含原价，可空）` / placeholder `全量，如 30`；
  - 实时展示：`新总价（全量）` = `¥{formatCents(totalCents)}`；新增 `本次增加` = `+¥{formatCents(delta)}`（delta < 0 显示 `-¥{formatCents(-delta)}`）；
  - 低于基准：红字 `新总价不能低于原报价合计（¥{formatCents(baseTotal)}）`；提交按钮 `disabled={submitting || belowBase}`（样式 opacity 同提交中）；`submit()` 开头保留守卫 `if (totalCents < baseTotal) { dialog.alert('新总价不能低于原报价合计（¥' + formatCents(baseTotal) + '）'); return }`；
  - 单项低于基准提示（不拦截，仅提示内部结构调整）：`laborBelowBase` 时显示 `工时费低于原报价 ¥{formatCents(baseLabor)}`，`materialBelowBase` 时显示 `物料费低于原报价 ¥{formatCents(baseMaterial)}`；
  - payload 结构不变（仍是 `new_quote_cents`、`adjust_labor_cents`、`adjust_material_cents`、`adjust_type`、`adjust_note`、必选 `incurred_cents`）；`dialog.alert` 成功文案保持。
- `frontend-mobile/src/components/TechRepairSections.jsx`：
  - 引入 `adjustBaseCents, adjustAlreadyAccepted`；
  - `renderWorkCard` 的 `repairing` 面板：`adjustAlreadyAccepted(rr)` 为真时不渲染「发起加价」按钮，改为 `<Text>已接受过加价，不能再次发起加价</Text>`；否则保留原「发起加价/收起加价」切换与共享表单，表单传 `baseLaborCents={base.laborCents} baseMaterialCents={base.materialCents}`（`base = adjustBaseCents(rr)`，在 `renderWorkCard` 内计算）；不改其他分组/卡片/排序。
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`：
  - 引入 `adjustBaseCents, adjustAlreadyAccepted`；
  - 员工视角 `rr.status === 'repairing'` 操作区：`adjustAlreadyAccepted(rr)` 为真时隐藏「发起加价」入口并显示 `<Text style={labelStyle}>已接受过加价，不能再次发起加价</Text>`；否则保留现有折叠入口，给 `RepairServiceAdjustForm` 传 `baseLaborCents={base.laborCents} baseMaterialCents={base.materialCents}`；不改顾客响应卡/费用明细/其他状态。
- 跨端硬规则：两页共享同一 `.jsx`；只用 Taro 组件；不新增页面/路由/薄壳；不新增 `lineHeight` 数字倍数；`build:weapp` 产物 wxml 原生 HTML 探针必须 0。

### 1.5 前端测试（新增 + 更新既有）

- 新增 `frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx`（vitest + jsdom + `@testing-library/react` 真实 `render(`/`fireEvent`/`waitFor`/`screen`，stub `fetch` + `dialog.alert`）：
  - `FORM`：渲染 `<RepairServiceAdjustForm serviceId="svc-3681" baseLaborCents={20000} baseMaterialCents={3000} />`：
    - 顶部 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、标签 `新工时费（全量，含原价）` / `新物料费（全量，含原价，可空）`、placeholder `全量，如 250` / `全量，如 30` 可见 → `UI_FULL_VALUE_COPY_VISIBLE=1`；
    - 选 optional + 说明，输入工时费 `150`、物料费 `60`（总价 210 < 230）：出现红字 `新总价不能低于原报价合计（¥230.00）`，`提交加价申请` 按钮 disabled，点击不发 fetch → `UI_BASELINE_BELOW_BLOCKED=1`（内联负例 `naiveOnlyCheckRepair = 21000 >= 20000` 为 true，而真实表单被禁 → `UI_BASELINE_NEGATIVE_RED=1`）；
    - 改为工时费 `250`、物料费 `60`：显示 `新总价（全量）`、`¥310.00`、`本次增加`、`+¥80.00` → `UI_DELTA_DISPLAY=1`；点击 `提交加价申请` 捕获请求（URL 含 `/repair-services/svc-3681/adjust`）body `new_quote_cents=31000`、`adjust_labor_cents=25000`、`adjust_material_cents=6000`、`adjust_type=optional`、说明正确、无 `incurred_cents` → `UI_ADJUST_PAYLOAD_OK=1`；
    - 改为工时费 `180`、物料费 `60`（总价 240 ≥ 230，工时费低于原报价 200）：出现 `工时费低于原报价 ¥200.00`，提交按钮未 disabled → `UI_ITEM_BELOW_BASE_HINT=1`。
  - `WORKBENCH`：`TechRepairSections` fetch 返回 repairing 夹具：A) `quote_status=accepted, adjusted_quote_cents=35000, adjust_labor_cents=25000, adjust_material_cents=10000` → 不出现 `发起加价`，显示 `已接受过加价，不能再次发起加价`；B) `quote_status=declined`（可选增项被拒后可重试）→ `发起加价` 可见；两者同时满足输出 `UI_ACCEPTED_ENTRY_HIDDEN=1`。
  - `DETAIL`：员工 token（`makeToken()`，role=STAFF）渲染 `RepairServiceDetail`（`/repair-service-detail?order_id=...`）：A) `status=repairing, quote_status=accepted, adjusted_quote_cents=35000, adjust_labor_cents=25000, adjust_material_cents=10000` → 不出现 `发起加价`，显示 `已接受过加价，不能再次发起加价`；B) `status=repairing, quote_status=accepted, adjusted_quote_cents=null`（仅初始报价已接受）→ `发起加价` 仍可见；输出 `UI_DETAIL_ACCEPTED_ENTRY_HIDDEN=1`。
- 更新既有 `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`：`如 200` → `全量，如 250`；不改变其余断言语义（见「被翻转的既有断言」）。
- 更新既有 `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`：字段可见性/输入选择器改为新标签与 placeholder；其余 payload/总价断言保持（`¥350.00` 仍在）。

### 1.6 文档（先文档后代码，`[Core Update Required]`）

见 `## Core Update`：三份文档按目标口径更新加价全量文案、基准显示、下限校验与「已接受后禁止再次加价」。

### 1.7 证据 runner 与产物

- 新增 `scripts/verify-3681.sh`（`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3681`；末行 `verify_lib_finish 3681`；支持 `r1`..`r5` 与 `all`；重命令经 `heavy-run.sh --scope host` 单条持锁；产物只写 `docs/evidence/3681/R*.txt`；`dirty` 排除 `docs/evidence/3681` 与 `tmp`；基础设施缺失 exit 2 不得 PASS）：
  - `r1`：`cd backend && go test ./handlers -run '^TestRepairService3681_' -count=1 -v`，提取/校验 token（见 Evidence Contract R1）写 `R1-backend-adjust-baseline.txt`；
  - `r2`：Node 22 `npx vitest run --config vitest.config.js scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx scripts/page-smoke/repair-service-adjust-3622.test.jsx scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`，提取/校验 token 写 `R2-adjust-baseline-ui.txt`；
  - `r3`：Node 22 变更源文件 `npx eslint src/components/RepairServiceAdjustForm.jsx src/components/TechRepairSections.jsx src/pages/RepairServiceDetail.jsx src/utils/repairService.js`（统计 `no-undef`=0）；定向 vitest 回归（baseline-3681 + adjust-3622 + adjust-split-3662 + repair-service-detail-3657 + repair-service-detail-3661 + repair-merchant-tech-3613；从输出确认 `UI_FULL_VALUE_COPY_VISIBLE=1`/`UI_ACCEPTED_ENTRY_HIDDEN=1` 输出 `BASELINE_REGRESSION_INCLUDED=1`）；fresh `npm run build:h5`、`npm run build:weapp`；wxml 原生 HTML 探针计数 0；写 `R3-mobile-build-regression.txt`；
  - `r4`：`cd backend && go build ./...`；`go test ./handlers -count=1 -run '^(TestRepairService_|TestRepairService3622|TestRepairService3662|TestRepairService3681|TestAdjust2116_|TestReceive2116_|TestStart2116_|TestComplete2116_|TestBindLabels3028|TestBindMigration2881_)'`；写 `R4-backend-regression.txt`；
  - `r5`：文档静态检查（三份文档按 `## Core Update` 含新口径与旧标签移除，详见 Evidence Contract R5）；写 `R5-docs-check.txt`。
  - `/work` 在新 fix commit 后于干净 worktree 运行 `bash scripts/verify-3681.sh all` 刷新 R1–R5，并生成 `docs/evidence/3681/evidence.json`（schema v1，`dirty=false`，`commit`=最新 fix commit，每合同行恰好一条 `pass=true`，`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`）与 `docs/evidence/3681/pre-ready-3681.json`（`pre-ready-check.sh` 持久 gate 报告）；不得只改 `evidence.json` 的 build/commit 冒充新证据。

## 被翻转的既有断言

- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx:63,85`：placeholder 查询 `如 200` → `全量，如 250`（输入值仍 300，payload 断言不变）。理由：#3681 明确要求 placeholder 避免误导为增量（`全量，如 250`）。
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx:48-52,58-59,85,94`：旧标签 `工时费（元）` → `新工时费（全量，含原价）`；`物料费（元；材料/配件费，可空）` → `新物料费（全量，含原价，可空）`；`新总价（工时费+物料费）` → `新总价（全量）`；placeholder `如 200` → `全量，如 250`；`如 30` → `全量，如 30`。其余断言（`¥350.00`、payload 拆分字段、必选校验）保持。理由：#3681 第 1 点要求明确全量口径文案。
- 文档化契约翻转（Core Update）：`docs/cases/repair-service.md` RS-06/RS-12、`docs/spec/api/api.md` §7.15.9/§7.15.10、`docs/spec/ui/ui.md` §3.25 的旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）` 与无下限/无已接受守卫的口径翻转为全量文案 + 基准展示 + 下限 40002 + 已接受后 40900；语义权威 `target_semantics`（本计划与 Issue 2026-12-21 为目标口径，旧文档行为为 `historical_baseline` 对照）。
- 基线陈旧断言对齐（Rev 2，plan_gap 处置）：`backend/handlers/repair_service_test.go:493-549`（`TestRepairService_DetailSite`）——网点上下文员工读详情 `200` → `403/40300`（#3656 Rev3 网点级无服务单能力）；新增商户上下文员工（`OrgID=f.orgID, Role=merchant_admin`）读详情 `200`；跨租户员工 `404` → `403/40300`（`Get` fail-closed 403；与 `repair_visibility_3656_test.go` 的 `B3656_SITE_SERVICE_DENIED`/`B3656_SERVICE_DETAIL_PARITY` 一致）。理由：修复 #3656 Rev3 合并遗留的基线陈旧断言，使 R4 定向回归在干净基线可确定性 exit 0；不修改 `Get`/可见性生产代码，与 #3681 实现无关。
- 其余后端既有断言不翻转：`repair_service_adjust_3622_test.go`、`repair_service_adjust_split_3662_test.go` 及 `repair_service_test.go` 除 `TestRepairService_DetailSite` 外的全部断言必须继续通过（由 R4 回归验证）；不修改其他既有后端测试断言。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/cases/repair-service.md`（RS-06 约 L145-171、RS-12 约 L260） | 记录拆分加价字段/补差/结算与 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）`，未写全量文案/下限/已接受守卫 | RS-06 增加 #3681 条目：全量口径与标签 `新工时费（全量，含原价）`/`新物料费（全量，含原价，可空）`、顶部 `原报价：工时费 ¥X + 物料费 ¥Y = ¥Z`、实时 `新总价（全量）` 与 `本次增加`；下限校验「新总价不能低于原报价合计（¥Z）」（前端红字+禁用提交，后端 40002）；允许内部结构调整（单项低于原报价仅提示单项，总价不低于基准即可）；已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）后禁止再次 adjust（40900 `该维修单已接受过加价，不能再次发起加价`）；可选增项被拒后可再次发起且基准仍为原报价；校验列表加入下限 40002 与已接受 40900。RS-12 操作区更新维修师 repairing 表单标签/基准/本次增加/下限提示/已接受隐藏入口 | 核心用例文档必须与 #3681 的全量口径、下限校验和重复加价策略一致，防止旧标签/无守卫回退 |
| `docs/spec/api/api.md` §7.15.9、§7.15.10（约 L5217-5242） | 请求字段未注明全量（含原价）语义；错误列表无下限 40002 与已接受 40900 | §7.15.9 注明 `adjust_labor_cents`/`adjust_material_cents` 为全量绝对值（含原价）；`new_quote_cents` 不得低于原报价合计 `quote_repair_cents + quote_material_cents`（旧 payload 等价不得低于原修理费）；错误 40002 增加 `新总价不能低于原报价合计（¥X）`；40900 增加「已接受过加价（`quote_status=accepted` 且 `adjusted_quote_cents` 非空）不能再次发起加价」；可选增项被拒后可再次 adjust 且基准仍为原报价。§7.15.10 补一句已接受后禁止再次 adjust（40900） | API 权威文档必须反映新增校验与错误码契约，避免前端/后端口径漂移 |
| `docs/spec/ui/ui.md` §3.25（约 L3622-3625） | 维修师加价表单写旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）`，无基准/本次增加/下限/已接受隐藏 | 更新共享 `RepairServiceAdjustForm` 标签为 `新工时费（全量，含原价）`/`新物料费（全量，含原价，可空）`，顶部展示 `原报价：工时费 ¥X + 物料费 ¥Y = ¥Z`，实时展示 `新总价（全量）` 与 `本次增加`；新总价低于基准时红字提示并禁用提交、单项低于原报价提示但不拦截；`repairing` 卡片在已接受过加价后隐藏「发起加价」并显示 `已接受过加价，不能再次发起加价` | UI 规格需与 H5/weapp 共享表单及两入口行为一致 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 后端加价下限 40002、等于/单项低于基准放行、旧 payload 下限、已接受加价后再次 adjust 40900、可选拒绝后可重试、可证伪负例 | `backend/handlers/repair_service.go`、`backend/handlers/repair_service_adjust_baseline_3681_test.go` | `bash scripts/verify-3681.sh r1`（`go test ./handlers -run '^TestRepairService3681_' -count=1 -v`，覆盖 `POST /api/repair-services/:id/adjust`、`POST /api/user/repair-services/:id/adjust/accept`、`POST /api/user/repair-services/:id/adjust/decline`） | `repairing`（初始 `quote_status=accepted` 且 `adjusted_quote_cents=NULL`）→ 首轮 adjust 允许；低于基准拒绝；等于基准允许；可选拒绝后再次 adjust 允许；首次加价 accepted+pay 后再次 adjust 拒绝 | backend Go（httptest 走真实路由） | 拆分/legacy 低于原报价合计 → 40002 `新总价不能低于原报价合计（¥230.00）` 且 DB 不写入；等于基准允许（payable 0）；单项低于基准但总价不低于允许；初始 accepted 首轮加价不被误封；已接受加价后再次 adjust → 409/40900 `已接受过加价` 且 DB 保持不变；可选拒绝后可重试；可证伪负例 `naiveOnlyCheckRepair` 放过 21000 而真实拒绝 → `ADJ_BASELINE_NEGATIVE_RED=1` | `bash scripts/verify-3681.sh r1` → `docs/evidence/3681/R1-backend-adjust-baseline.txt` |
| R2 前端全量文案/基准/本次增加/下限禁用/单项提示/已接受入口隐藏 render 断言（含可证伪负例与两处既有断言翻转；H5+weapp 共享 JSX） | `frontend-mobile/src/utils/repairService.js`、`frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx` | `bash scripts/verify-3681.sh r2`（Node 22 `npx vitest run --config vitest.config.js` 三个 page-smoke 测试；真实 `render(` + `fireEvent` + `waitFor` + `screen` + `@testing-library/react`；捕获 `fetch` body 与 DOM） | 表单基线 `quote_repair=20000, quote_material=3000`（基准 23000, `¥230.00`）；输入 150/60（21000）低于基准；输入 250/60（31000）；输入 180/60（24000，单项低于基准）；工作台/员工详情 repairing 夹具 accepted+adjusted（已接受）与 declined / accepted+adjusted null（未接受） | mobile H5 + weapp 共享 JSX（jsdom 渲染） | 顶部 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、标签 `新工时费（全量，含原价）`/`新物料费（全量，含原价，可空）`、placeholder `全量，如 250`/`全量，如 30` 可见；低于基准红字 `新总价不能低于原报价合计（¥230.00）` + 按钮 disabled + 无请求；合法显示 `新总价（全量）`、`¥310.00`、`本次增加`、`+¥80.00` 并提交正确 payload；单项低 `工时费低于原报价 ¥200.00` 且不拦截；已接受加价工作台/员工详情隐藏 `发起加价` 并显示 `已接受过加价，不能再次发起加价`，未接受仍可见；可证伪负例 `naiveOnlyCheckRepair` 判红；既有 3622/split-3662 测试更新选择器后全绿 | `bash scripts/verify-3681.sh r2` → `docs/evidence/3681/R2-adjust-baseline-ui.txt` |
| R3 前端变更源文件 ESLint（no-undef=0）+ 定向 render 回归 + fresh build:h5/build:weapp + wxml 原生 HTML 探针 | `frontend-mobile/src/utils/repairService.js`、`frontend-mobile/src/components/RepairServiceAdjustForm.jsx`、`frontend-mobile/src/components/TechRepairSections.jsx`、`frontend-mobile/src/pages/RepairServiceDetail.jsx`、`frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx` | `bash scripts/verify-3681.sh r3`（Node 22 `npx eslint` 四源文件 + `npx vitest run` 定向六测试 + `npm run build:h5` + `npm run build:weapp` + wxml `grep` 探针） | fix commit 后干净工作树；H5 与 weapp 双端构建产物；既有维修服务回归 | mobile H5 + weapp | ESLint 四个源文件 exit 0 且 `no-undef=0`；定向 vitest 回归（baseline-3681 + 3622 + split-3662 + detail-3657 + detail-3661 + merchant-tech-3613）exit 0 且输出含 `UI_FULL_VALUE_COPY_VISIBLE=1` 与 `UI_ACCEPTED_ENTRY_HIDDEN=1` 输出 `BASELINE_REGRESSION_INCLUDED=1`；`build:h5`/`build:weapp` exit 0；`dist-weapp` 除 `base.wxml` 外无原生 HTML 交互/媒体标签（计数 0） | `bash scripts/verify-3681.sh r3` → `docs/evidence/3681/R3-mobile-build-regression.txt` |
| R4 后端编译冒烟 + 既有维修服务/加价/绑定回归（验证旧 payload 与首轮加价不回归；含 `TestRepairService_DetailSite` 对齐 #3656 Rev3 基线陈旧断言） | `backend/handlers/repair_service.go`、`backend/handlers/repair_service_test.go`、`backend/handlers/repair_service_adjust_baseline_3681_test.go` | `bash scripts/verify-3681.sh r4`（`cd backend && go build ./...`；`go test ./handlers -count=1 -run '...'` 定向回归） | fix commit 后；既有 repair service 测试（`TestRepairService_DetailSite` 网点员工 403/40300、商户上下文员工 200、跨租户员工 403/40300）+ #3622 + #3662 + #3681 新测试 + 2116 守卫 + bind 标签/迁移 | backend Go | `go build ./...` exit 0；既有 #3622 旧 payload 测试、`TestRepairService_*`、`TestRepairService3662_*`、`TestRepairService3681_*`、2116/完整/收货守卫、bind 标签/迁移测试全部 exit 0 | `bash scripts/verify-3681.sh r4` → `docs/evidence/3681/R4-backend-regression.txt` |
| R5 核心文档 Core Update 静态断言（全量文案/基准/下限/已接受守卫 + 旧标签移除） | `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`scripts/verify-3681.sh` | `bash scripts/verify-3681.sh r5`（`grep` 三份文档新口径与旧标签移除） | fix commit 后；三份文档已按 Core Update 修改 | docs 静态 | cases 含 `新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`新总价不能低于原报价合计`、`已接受过加价`（`DOCS_CASES_FULL_VALUE_BASELINE=1`）；api 含 `全量（含原价）`、`新总价不能低于原报价合计`、`已接受过加价`（`DOCS_API_BASELINE_ERROR=1`）；ui 含 `新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`原报价：工时费`、`本次增加`、`已接受过加价`（`DOCS_UI_FULL_VALUE_FORM=1`）且旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）` 不存在（`DOCS_OLD_LABELS_REMOVED=1`） | `bash scripts/verify-3681.sh r5` → `docs/evidence/3681/R5-docs-check.txt` |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | test+command | Go httptest 真实路由 + DB 断言 + 可证伪负例，输出合同 token |
| R2 | render | vitest jsdom 真实 `render(` + `fireEvent` + `waitFor` + `screen` + `@testing-library/react` 断言表单/工作台/员工详情 DOM 与 payload，含负例 |
| R3 | render+command | 定向 vitest `render(` 回归 + ESLint 四源文件 + fresh build:h5/build:weapp + wxml 原生 HTML 探针 |
| R4 | command | `go build ./...` + 定向 `go test -run` 回归（全量 gate 由批次 gate 承担，不作行级命令） |
| R5 | static+command | 三份核心文档新口径与旧标签移除静态断言 |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） | assertions | negative（必须失败的反例） |
|---|---|---|---|---|---|
| R1 | `setup3662RepairingOrder(20000, 3000, 5000)`：原报价 20000+3000=23000、初始已付 28000、初始 `quote_status=accepted`/`adjusted_quote_cents=NULL`；拆分低于基准劳动 15000+物料 6000=21000；legacy 19000；等于基准 20000/3000；单项低 18000/6000=24000；首次 optional 25000/10000=35000 accept+pay 12000 后再次 26000/10000=36000 | `bash scripts/verify-3681.sh r1`（真实路由 POST adjust / adjust accept / adjust decline / pay callback） | `docs/evidence/3681/R1-backend-adjust-baseline.txt`（文本：provenance + 合同 tokens + RESULT） | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_BASELINE_TEST_EXIT=0` `ADJ_BASELINE_BELOW_REJECTED=1` `ADJ_BASELINE_EQUAL_ALLOWED=1` `ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED=1` `ADJ_LEGACY_BELOW_BASELINE_REJECTED=1` `ADJ_ITEM_BELOW_TOTAL_ALLOWED=1` `ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED=1` `ADJ_SECOND_AFTER_ACCEPT_REJECTED=1` `ADJ_BASELINE_NEGATIVE_RED=1`；derived：低于基准返回 40002 且 message 含 `新总价不能低于原报价合计（¥230.00）`、DB 零写入；等于基准 payable=0；单项低 payable=1000；已接受后再次 adjust 返回 409/40900 且 DB 保持首次 25000/10000/35000 | 低于基准未返回 40002 或写入 DB；仅按 `quote_status=accepted` 拦截误封初始 accept 后的首轮加价；legacy 低于基准被放过；单项暂时低但总价合规被误拒；已接受后再次 adjust 被接受或覆盖首次加价值；可选拒绝后无法重试；`naiveOnlyCheckRepair` 负例未判红；任一 token 不满足期望 |
| R2 | 表单 `baseLaborCents=20000, baseMaterialCents=3000`（基准 23000）；输入 150/60（21000）低、250/60（31000）合法、180/60（24000）单项低；工作台 repairing 夹具 accepted+adjusted=35000 与 declined；员工详情 repairing 夹具 accepted+adjusted=35000 与 accepted+adjusted=null；内联 `naiveOnlyCheckRepair` 负例 | `bash scripts/verify-3681.sh r2`（vitest jsdom 真实 `render(` `RepairServiceAdjustForm` / `TechRepairSections` / `RepairServiceDetail` + `fireEvent`/`waitFor`/`screen` + fetch stub） | `docs/evidence/3681/R2-adjust-baseline-ui.txt` | 首行 provenance；末行 `RESULT: PASS`；`BASELINE_UI_TEST_EXIT=0` `UI_FULL_VALUE_COPY_VISIBLE=1` `UI_BASELINE_BELOW_BLOCKED=1` `UI_DELTA_DISPLAY=1` `UI_ADJUST_PAYLOAD_OK=1` `UI_ITEM_BELOW_BASE_HINT=1` `UI_ACCEPTED_ENTRY_HIDDEN=1` `UI_DETAIL_ACCEPTED_ENTRY_HIDDEN=1` `UI_BASELINE_NEGATIVE_RED=1`；language 精确断言 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、`新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`新总价（全量）`、`本次增加`、`+¥80.00`、`新总价不能低于原报价合计（¥230.00）`、`工时费低于原报价 ¥200.00`、`已接受过加价，不能再次发起加价`、placeholder `全量，如 250`/`全量，如 30`；derived：`new_quote_cents=31000`/`adjust_labor_cents=25000`/`adjust_material_cents=6000`；既有 3622/split-3662 测试经选择器翻转后 exit 0 | 仍显示旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）`；无基准/本次增加；低于基准仍可提交或发请求；合法 payload 缺拆分/总价错；单项低被误拦截或无提示；已接受加价后仍显示 `发起加价` 入口（工作台或详情任一）；误封仅初始 accept（adjusted null）的 repairing 卡片；Naive 负例未判红；任一 token 不满足期望 |
| R3 | fix commit 后干净工作树；Node 22；四源文件 `repairService.js`、`RepairServiceAdjustForm.jsx`、`TechRepairSections.jsx`、`RepairServiceDetail.jsx`；定向六测试（baseline-3681 + 3622 + split-3662 + detail-3657 + detail-3661 + merchant-tech-3613）；fresh `dist-h5`/`dist-weapp` | `bash scripts/verify-3681.sh r3`（`npx eslint` 四源文件 + `npx vitest run` 定向回归 + `npm run build:h5` + `npm run build:weapp` + wxml 探针） | `docs/evidence/3681/R3-mobile-build-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `BASELINE_REGRESSION_INCLUDED=1` | 任一 ESLint/vitest/构建非 0；ESLint no-undef 非 0；定向回归未执行 baseline-3681 或既有维修测试（缺 `UI_FULL_VALUE_COPY_VISIBLE`/`UI_ACCEPTED_ENTRY_HIDDEN`）；`dist-weapp` 非 `base.wxml` 含原生 HTML 交互/媒体标签；以全量 `npm run smoke` 作为行级命令（批次 gate 承担）；任一 token 不满足期望 |
| R4 | fix commit 后；backend 模块；既有 repair service 测试（含 `TestRepairService_DetailSite` 对齐 #3656 Rev3：网点员工 403/40300、商户上下文员工 200、跨租户员工 403/40300）+ #3622/#3662/#3681 + 2116 完整/收货/开始守卫 + bind 标签/迁移 | `bash scripts/verify-3681.sh r4`（`go build ./...` + 定向 `go test -run` 回归） | `docs/evidence/3681/R4-backend-regression.txt` | 首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` | 任一编译失败；既有旧 payload 加价/首轮加价/结算/2116/bind 回归失败；`TestRepairService_DetailSite` 仍为旧期望（网点员工 200/跨租户 404）或未对齐 #3656 Rev3；#3662/#3681 新测试失败；任一 token 不满足期望 |
| R5 | 修改后的三份核心文档 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-3681.sh r5`（文档 `grep` 新口径与旧标签移除） | `docs/evidence/3681/R5-docs-check.txt` | 首行 provenance；末行 `RESULT: PASS`；`DOCS_CHECK_EXIT=0` `DOCS_CASES_FULL_VALUE_BASELINE=1` `DOCS_API_BASELINE_ERROR=1` `DOCS_UI_FULL_VALUE_FORM=1` `DOCS_OLD_LABELS_REMOVED=1` | 任一文档缺新口径关键词；ui 仍含旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）`；任一 token 不满足期望 |

### Assertions

- headers：每条合同产物首行严格匹配 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3681`，`contract-tokens.sh --verify` 断言）。
- row count：每条产物恰好 1 条 `RESULT: PASS|FAIL` 尾行；每个合同 token 在对应产物内出现且值等于合同期望值（R1 9 个；R2 9 个；R3 7 个；R4 2 个；R5 5 个）。
- ID set：见各 Contract 行 assertion 列；负例 token `ADJ_BASELINE_NEGATIVE_RED=1`、`UI_BASELINE_NEGATIVE_RED=1` 必须为 1 证明断言可捕获回退；R3 `BASELINE_REGRESSION_INCLUDED=1` 证明新断言与既有维修回归均被运行。
- language：用户文案中文逐字断言（R2 `原报价：工时费 ¥200.00 + 物料费 ¥30.00 = ¥230.00`、`新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`新总价（全量）`、`本次增加`、`新总价不能低于原报价合计（¥230.00）`、`工时费低于原报价 ¥200.00`、`已接受过加价，不能再次发起加价`；R5 `新工时费（全量，含原价）`、`新物料费（全量，含原价，可空）`、`新总价不能低于原报价合计`、`已接受过加价`、`全量（含原价）`、`原报价：工时费`、`本次增加`）。
- derived values：R1 数值见 G0 R1 行；R2 总额 `25000+6000=31000` 显示 `¥310.00`、delta `31000-23000=8000` 显示 `+¥80.00`、有负例证明旧校验（只比原修理费）会放过 21000；布尔 token 为 1；退出码 token 为 0。
- provenance：全部产物由 fix commit 之后的干净工作树生成（`dirty=false` 只统计 tracked 产品文件，排除 `docs/evidence/3681` 与 `tmp`）；`evidence.json` 的 `commit` 等于本轮最新 fix commit；`checks_applied` 含 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`。
- negative：见各 G0 行 negative 列；任一反例出现即 FAIL。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3681.sh r1` | `docs/evidence/3681/R1-backend-adjust-baseline.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BASELINE_TEST_EXIT=0` `ADJ_BASELINE_BELOW_REJECTED=1` `ADJ_BASELINE_EQUAL_ALLOWED=1` `ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED=1` `ADJ_LEGACY_BELOW_BASELINE_REJECTED=1` `ADJ_ITEM_BELOW_TOTAL_ALLOWED=1` `ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED=1` `ADJ_SECOND_AFTER_ACCEPT_REJECTED=1` `ADJ_BASELINE_NEGATIVE_RED=1` | 同左 | 低于基准未 40002/写入 DB、仅按 quote_status=accepted 误封首轮加价、legacy 低于基准被放过、单项低但总价合规被误拒、已接受后再次 adjust 被接受或覆盖首次值、可选拒绝后不能重试、负例不判红、测试非 0 → 对应 token 反向 | dev |
| R2 | `bash scripts/verify-3681.sh r2` | `docs/evidence/3681/R2-adjust-baseline-ui.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BASELINE_UI_TEST_EXIT=0` `UI_FULL_VALUE_COPY_VISIBLE=1` `UI_BASELINE_BELOW_BLOCKED=1` `UI_DELTA_DISPLAY=1` `UI_ADJUST_PAYLOAD_OK=1` `UI_ITEM_BELOW_BASE_HINT=1` `UI_ACCEPTED_ENTRY_HIDDEN=1` `UI_DETAIL_ACCEPTED_ENTRY_HIDDEN=1` `UI_BASELINE_NEGATIVE_RED=1` | 同左 | 仍用旧标签/旧 placeholder、无基准/本次增加、低于基准仍可提交、payload 错、单项低被拦截或无提示、已接受加价后仍显示发起加价入口（工作台/详情）、误封仅初始 accept 的 repairing 入口、既有 3622/split-3662 回归失败、负例不判红、vitest 非 0 → 对应 token 反向 | dev |
| R3 | `bash scripts/verify-3681.sh r3` | `docs/evidence/3681/R3-mobile-build-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`MOBILE_ESLINT_EXIT=0` `MOBILE_ESLINT_UNDEF=0` `MOBILE_REGRESSION_EXIT=0` `MOBILE_H5_BUILD_EXIT=0` `MOBILE_WEAPP_BUILD_EXIT=0` `WEAPP_RAW_HTML_COUNT=0` `BASELINE_REGRESSION_INCLUDED=1` | 同左 | 任一 ESLint/vitest/构建非 0；ESLint no-undef 非 0；定向回归未包含 baseline-3681 或既有维修测试；`dist-weapp` 非 `base.wxml` 含原生 HTML 标签；以全量 `npm run smoke` 作为行级命令 → 不允许 | dev |
| R4 | `bash scripts/verify-3681.sh r4` | `docs/evidence/3681/R4-backend-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`BACKEND_BUILD_EXIT=0` `BACKEND_REGRESSION_EXIT=0` | 同左 | 编译失败、既有旧 payload/首轮加价/结算/2116/bind 回归失败、`TestRepairService_DetailSite` 仍为旧期望（网点员工 200/跨租户 404）或未对齐 #3656 Rev3、#3662/#3681 新测试失败 → 对应 token 反向 | dev |
| R5 | `bash scripts/verify-3681.sh r5` | `docs/evidence/3681/R5-docs-check.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`DOCS_CHECK_EXIT=0` `DOCS_CASES_FULL_VALUE_BASELINE=1` `DOCS_API_BASELINE_ERROR=1` `DOCS_UI_FULL_VALUE_FORM=1` `DOCS_OLD_LABELS_REMOVED=1` | 同左 | 任一文档缺新口径关键词、ui 仍含旧标签 `工时费（元）`/`物料费（元；材料/配件费，可空）`/`新总价（工时费+物料费）` → 对应 token 反向 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3681/R1-backend-adjust-baseline.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3681/R2-adjust-baseline-ui.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3681/R3-mobile-build-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3681/R4-backend-regression.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3681/R5-docs-check.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- **Source of truth**：① 表单实现 = `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`（当前标签/placeholder 见 F1）；② 后端加价校验/落库/补差 = `backend/handlers/repair_service.go:1468-1680`；③ 初始报价 accept 与加价 accept 的 `quote_status` 语义 = `repair_service.go:1165-1171,1695`；④ 模型字段 = `backend/models/models.go:706-717`；⑤ 前端共享工具 = `frontend-mobile/src/utils/repairService.js`；⑥ 两个入口 = `frontend-mobile/src/components/TechRepairSections.jsx:311-362` 与 `frontend-mobile/src/pages/RepairServiceDetail.jsx:1037-1050`（`rr = detail?.repair || {}` 在 L233）；⑦ 文档权威 = `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`；⑧ 路由注册 = `backend/main.go:700`（`POST /api/repair-services/:id/adjust` 等）；⑨ 维修服务详情可见性权威（Rev 2）= #3656 Rev3：`backend/handlers/repair_visibility.go:497-517`（`allowsServiceOrder`：商户上下文员工可读、网点上下文无服务单能力）、`backend/handlers/repair_service.go:699-705`（`Get` 失败返回 403/40300）、`backend/handlers/repair_visibility_3656_test.go`（`B3656_SITE_SERVICE_DENIED` 断言 site 详情 403、`B3656_SERVICE_DETAIL_PARITY` 断言商户员工详情 200）。
- **差异核对（开工即做）**：`git fetch origin --prune`；确认工作树基于当前 `origin/develop`（含 #3662/#3673/#3656 等）；`git grep -n "工时费（元）\|如 200\|如 30" frontend-mobile/scripts frontend-mobile/src` 复核待翻转断言仍在；确认 `backend/handlers/repair_service_test.go:526-527,547-548` 仍是旧期望（DetailSite 尚未被他单对齐，若已对齐则跳过该处改动并在 Work Summary 说明）；若代码/文档已被他单改动则按 `root_cause: plan_stale` 回报，不覆盖、不重复改动；`docs/evidence/3681/` 当前仅本计划（无已接受旧计划）。
- **文档差异**：三份核心文档当前仍为旧标签/无下限/无已接受守卫（F8），按 Core Update 先改后写代码；`docs/topics/iam/iam.md`（symlink）与 `docs/cases/h5-weapp-differences.md` 不改；`README.md` 无维修服务加价字段描述，无需同步。
- **端点表（Endpoint Table Rule，完整 `METHOD /api/...`，均来自 `backend/main.go` 注册，`bash scripts/api-endpoint-check.sh --extract` 可复现；本单不新增/不修改路由）**：

| METHOD /api/path | 来源 | 本单角色 |
|---|---|---|
| `POST /api/repair-services/:id/adjust` | `backend/main.go:700`；`RepairServiceHandler.Adjust` | 新增下限 40002 与已接受加价 40900 守卫、拆分/legacy 校验 |
| `POST /api/user/repair-services/:id/adjust/accept` | `backend/main.go:861`；`RepairServiceHandler.AdjustAccept` | 首次加价接受（测试用）；之后再次 adjust 应 40900 |
| `POST /api/user/repair-services/:id/adjust/decline` | `backend/main.go:862`；`RepairServiceHandler.AdjustDecline` | 可选拒绝后返回 repairing（可重试加价测试用） |
| `GET /api/user/repair-services/:id` | `backend/main.go:856`；`RepairServiceHandler.Get` | 详情夹具读取 `quote_repair_cents`/`quote_material_cents`/`quote_status`/`adjusted_quote_cents` |
| `POST /api/repair-services/:id/quote` | `backend/main.go:698`；`RepairServiceHandler.Quote` | 夹具建单初始报价（含 `quote_material_cents`） |
| `POST /api/repair-services/:id/complete` | `backend/main.go:703`；`RepairServiceHandler.Complete` | 回归流程使用（既有测试） |
| `POST /api/repair-services/:id/dispatch` | `backend/main.go:704`；`RepairServiceHandler.Dispatch` | 既有结算回归 |
| `POST /api/repair-services/:id/adjust` | `backend/main.go:700`；`RepairServiceHandler.Adjust` | 前端表单 POST 目标（既有路径不变） |

  `bash scripts/api-endpoint-check.sh --check docs/evidence/3681/plan.md` 必须 `UNKNOWN=0` 且 `TOTAL>0`；accept 前复检。
- **工具预检**：analyze 阶段只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `api-endpoint-check`），未运行 `npm`/`vitest`/`go`/`make`/全量 pre-ready、未创建 worktree；selector 输出见头部，`WARN:CHECK_CAP dropped=...` 未选模块不打开并记录 `SKIP:CHECK_NOT_SELECTED`。工具盲区：jsdom 渲染不执行真实微信原生渲染/真机 WebView；R2 用真实 `render(`/`fireEvent`/`waitFor`/`screen` 验证共享 JSX DOM 可见性与请求调用，R3 用 fresh `build:h5`/`build:weapp` + wxml 原生 HTML 探针兜底；真实真机/H5 浏览器复测为部署侧人工验收（Out of Scope）。
- **数据初始化/执行顺序**：① 先更新三份核心文档（Core Update）→ ② `backend/handlers/repair_service.go` 新增 `repairServiceOriginalTotal`/`repairServiceHasAcceptedAdjust`、在 `Adjust` 加已接受守卫与下限校验并补注释 → ③ 新增 `backend/handlers/repair_service_adjust_baseline_3681_test.go` → ③.5 对齐 `backend/handlers/repair_service_test.go` 的 `TestRepairService_DetailSite` 至 #3656 Rev3（网点员工 403/40300、新增商户上下文员工 200、跨租户员工 403/40300；§1.3.1）→ ④ `frontend-mobile/src/utils/repairService.js` 追加 `adjustBaseCents`/`adjustAlreadyAccepted` → ⑤ 改 `RepairServiceAdjustForm.jsx` 文案/基准/实时 delta/下限禁用/单项提示 → ⑥ 改 `TechRepairSections.jsx` 与 `RepairServiceDetail.jsx` 传基准、已接受隐藏入口 → ⑦ 新增 `repair-service-adjust-baseline-3681.test.jsx`、更新 `repair-service-adjust-3622.test.jsx` 与 `repair-service-adjust-split-3662.test.jsx` 选择器 → ⑧ 新增 `scripts/verify-3681.sh` → ⑨ 新 fix commit（产品+文档+测试+脚本）后在干净 worktree 运行 `bash scripts/verify-3681.sh all` 刷新 R1–R5 产物 → ⑩ 刷新 `docs/evidence/3681/plan.md`（保持与本计划一致）、`docs/evidence/3681/evidence.json`（commit=新 fix commit，合同行 command/assert/expected/negative 逐字对齐本计划，`pass=true`）与 `docs/evidence/3681/pre-ready-3681.json`（`/work` 调用 `pre-ready-check.sh`，持久 gate 报告入库），提交证据并推送 `issue-3681`。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 全量口径：`adjust_labor_cents` / `adjust_material_cents` 保持全量绝对值（含原价），`new_quote_cents = adjust_labor_cents + adjust_material_cents`；不改后端字段与结算语义、不加迁移 | Architect（依 Issue「保留现有全量口径，不改后端字段/结算语义」） | 已锁定：R1 校验与 R2 文案/payload 断言 | 若 Owner 要求改增量口径或加字段 → 回 Architect 出 Rev 2 |
| D2 下限校验（前后端一致）：新总价不得低于当前有效基准 = 原报价合计 `quote_repair_cents + quote_material_cents`；低于 → 后端 40002 `新总价不能低于原报价合计（¥X）`、前端红字同文并禁用提交；等于允许；旧 payload 等价 `new_quote_cents >= quote_repair_cents`（有效总价 = `new_quote_cents + quote_material_cents`）；允许内部结构调整（单项低于原报价仅提示不拦截） | Architect | 已锁定：R1 `ADJ_BASELINE_BELOW_REJECTED=1`/`ADJ_BASELINE_EQUAL_ALLOWED=1`/`ADJ_ITEM_BELOW_TOTAL_ALLOWED=1`/`ADJ_BASELINE_NEGATIVE_RED=1`；R2 `UI_BASELINE_BELOW_BLOCKED=1`/`UI_ITEM_BELOW_BASE_HINT=1`/`UI_BASELINE_NEGATIVE_RED=1` | 若发现期望值与 fixture 矛盾 → `root_cause: plan_gap` 升级，不擅自改断言 |
| D3 连续加价策略（Issue 第 3 点择一）：已接受过加价后禁止再次 adjust。判定 `repairServiceHasAcceptedAdjust(rr)` = `quote_status == "accepted" && adjusted_quote_cents != nil`（初始报价 accept 也置 accepted 但 `adjusted_quote_cents` 为 NULL，不误封首轮加价）。命中 → 409/40900 `该维修单已接受过加价，不能再次发起加价`，前端隐藏两入口「发起加价」并显示同提示。可选增项被拒（`quote_status=declined`）后可再次发起，基准仍为原报价 | Architect（依「不改后端字段/结算语义」选最小一致方案） | 已锁定：R1 `ADJ_INITIAL_ACCEPTED_QUOTE_ALLOWED=1`/`ADJ_SECOND_AFTER_ACCEPT_REJECTED=1`/`ADJ_RETRY_AFTER_OPTIONAL_DECLINE_ALLOWED=1`；R2 `UI_ACCEPTED_ENTRY_HIDDEN=1`/`UI_DETAIL_ACCEPTED_ENTRY_HIDDEN=1` | 若 Owner 选择「基线更新为上次已接受全量值」需新增字段/迁移 → 另立 Issue/Rev 2，本单不实现 |
| D4 用户文案：表单标签 `新工时费（全量，含原价）` / `新物料费（全量，含原价，可空）`、placeholder `全量，如 250` / `全量，如 30`、基准行 `原报价：工时费 ¥X + 物料费 ¥Y = ¥Z`、实时 `新总价（全量）` 与 `本次增加`（`+¥X` / `-¥X`）、下限红字 `新总价不能低于原报价合计（¥X）`、单项低提示 `工时费低于原报价 ¥X` / `物料费低于原报价 ¥X`、已接受提示 `已接受过加价，不能再次发起加价` | Architect | 已锁定：R2 渲染断言与 R5 文档断言 | 文案变更需同步计划与测试，否则不得接受实现 |
| D5 文档先行与语义权威：采用 `target_semantics`（Issue 2026-12-21 为目标口径；旧文档为 `historical_baseline` 对照）；`[Core Update Required]`：更新 `docs/cases/repair-service.md`、`docs/spec/api/api.md`、`docs/spec/ui/ui.md`；不改 symlink/H5-weapp 差异文档 | Architect | 已锁定：R5 静态 token（`DOCS_*`） | 文档未先改 → `/work` 不进入代码实现（Core Update 为前置步骤） |
| D6 标签与检查模块：`WARN:CHECK_UNKNOWN_TAG enhancement` / `status:todo` / `size:M` / `agent:node-opencode-s16-p16-cab4e0` 为宽泛/流程/规模/占用标签；`WARN:CHECK_CAP dropped=...` 未选模块执行内联最小步骤并记录 `SKIP:CHECK_NOT_SELECTED`；已读取 `light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `api-path-check.md` / `frontend-diag.md`；analyze 阶段 light 边界 | Architect | 已登记；无未知业务标签 | 无 |
| D7 范围：不改 PC 后台/其它维修流程/初始报价端点语义；不新增页面/路由/weapp 薄壳；不新增数据库迁移/不回填历史数据；除 `backend/handlers/repair_service_test.go` 的 `TestRepairService_DetailSite` 按 #3656 Rev3 对齐（Rev 2 plan_gap 处置）外，不修改其他既有后端测试断言；不运行全量 `go test ./...`/`npm run smoke` 作为行级证据（批次 gate 承担）；不执行预生产发布、真机/浏览器人工验收 | Architect（依 Issue 与最小增强范围；Rev 2 仅扩展基线陈旧断言对齐） | 已锁定：Out of Scope 逐项列出；R1–R5 行级证据 | 发现阻塞项回 Architect 扩展计划 |

## Out of Scope

- 不修改 PC 后台维修服务列表/详情（`MerchantRepairList.jsx` 旧 `加价后修理费` 展示）与其它维修流程（v3 租赁乐器维修、保修维修）。
- 不修改初始报价表单/接口语义（`RepairServiceQuoteForm.jsx`、`POST /api/repair-services/:id/quote` 仅保留原行为）；不修改顾客响应卡/费用明细展示（`RepairServiceDetail.jsx` 除加价入口基准/已接受隐藏外；`MyRepairs.jsx` 不改，仍用 `adjustPendingDiff`）；不修改既有 `frontend-mobile/scripts/page-smoke/repair-merchant-tech-3613.test.jsx`、`repair-service-detail-3657.test.jsx`、`repair-service-detail-3661.test.jsx` 断言（R3 仅作为回归运行）。
- 不新增/修改 API 路由、页面、weapp 薄壳、`app.config.ts`；不新增平台专属或本机专属文件；不改 `docs/topics/iam/iam.md`（symlink）；不改 `docs/cases/h5-weapp-differences.md`（同一共享 `.jsx`，无新增差异）。
- 不做历史数据回填/数据迁移；不修改生产/预生产数据库；不执行预生产发布/部署、真实微信真机/H5 人工复测（部署侧人工验收另走 accept 后 `ops-followup.sh` 清单）。
- 不运行全量 `go test ./...` / `npm run smoke` / 全量 pre-ready 作为行级证据（全量回归由批次 gate 承担）。
- 除 Rev 2 对齐 `backend/handlers/repair_service_test.go` 的 `TestRepairService_DetailSite` 至 #3656 Rev3（仅测试期望，不改 `Get`/可见性生产代码）外，不修改既有 `backend/handlers/repair_service_adjust_3622_test.go` / `backend/handlers/repair_service_adjust_split_3662_test.go` 的断言，也不修改 `repair_service_test.go` 其他测试断言（仅新增 3681 测试文件并作为回归运行）；不改 `bindmsg` 绑定标签（无新增 binding required 字段）。

### Workload

- Size: M
- Basis: 后端 2 文件（`repair_service.go` 两个纯函数 + Adjust 两处守卫/校验 + 注释；`repair_service_test.go` 仅 `TestRepairService_DetailSite` 基线陈旧断言按 #3656 Rev3 对齐）+ 1 个新 Go 测试文件；前端 4 个源文件（共享工具 + 表单 + 两入口）+ 1 个新 render 测试文件 + 2 个既有测试选择器翻转；3 份核心文档 Core Update；1 个证据 runner（5 行合同、5 个证据产物）；无数据库迁移/无外部依赖
- Confidence: high

### Files（变更文件清单）

实现与测试：

- `backend/handlers/repair_service.go`
- `backend/handlers/repair_service_test.go`（仅 `TestRepairService_DetailSite` 对齐 #3656 Rev3）
- `backend/handlers/repair_service_adjust_baseline_3681_test.go`
- `frontend-mobile/src/utils/repairService.js`
- `frontend-mobile/src/components/RepairServiceAdjustForm.jsx`
- `frontend-mobile/src/components/TechRepairSections.jsx`
- `frontend-mobile/src/pages/RepairServiceDetail.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-baseline-3681.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-3622.test.jsx`
- `frontend-mobile/scripts/page-smoke/repair-service-adjust-split-3662.test.jsx`
- `scripts/verify-3681.sh`

文档（Core Update）：

- `docs/cases/repair-service.md`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`

证据产物：

- `docs/evidence/3681/plan.md`
- `docs/evidence/3681/R1-backend-adjust-baseline.txt`
- `docs/evidence/3681/R2-adjust-baseline-ui.txt`
- `docs/evidence/3681/R3-mobile-build-regression.txt`
- `docs/evidence/3681/R4-backend-regression.txt`
- `docs/evidence/3681/R5-docs-check.txt`
- `docs/evidence/3681/evidence.json`
- `docs/evidence/3681/pre-ready-3681.json`

## Dependencies

none

*Model: DeepSeek V4.1 Flash 1214*


## Accepted Plan (Rev 1)

Issue: #3173 — [Sub-task of #3163] 文档：lease/features/ui/api 同步评测停用与双证门槛
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,doc" --files "docs/cases/lease.md,docs/spec/features.md,docs/spec/ui/ui.md,docs/spec/api/api.md,docs/cases/h5-weapp-differences.md,scripts/verify-3173.sh,docs/evidence/3173/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `core-doc-check` / `core-update-audit`。
> - `WARN:CHECK_UNKNOWN_TAG status:todo`：`status:todo` 不在 `prompts/checks/index.tsv`，按 #3259/#3263 先例在 Decision Lock 显式登记（不静默忽略）。
> - `WARN:CHECK_CAP dropped=design-doc-coverage.md,contract-check.md,external-api-check.md,import-removal.md,reachability.md,silent-error-check.md,test-and-audit-card.md,e2e-replay-assertion.md,replay-equivalence.md,migration-audit.md,evidence-provenance.md,multi-node-collaboration.md`：被 selector 截断的模块本单不读取；`silent-error-check` 不适用（无代码路径），`contract-check` 的意图内联到 R4/R5 的端点与错误码断言。
> - `[Core Update Required]`：`docs/spec/features.md` / `docs/spec/api/api.md` / `docs/spec/ui/ui.md` 属 AGENTS.md `## Core Documents`。Issue 正文「## 要求」1–4 已逐项给出目标文档、修改内容与业务原因（#3163 产品裁定：评测暂停 + 零押金双证），等价满足 Core Update 三要素；四份文档均需按本计划改写（R1–R5），文档改动先于任何代码（本单无业务代码改动）。
> - light 边界：只读 `gh issue view`、`git grep/show/log/status`、`grep/sed/awk/jq`、`select-checks.sh`、`plan-lint.sh`、`contract-tokens.sh`；**未**跑 `go build/test`、**未**跑全量 pre-ready、**未**建 worktree、**未**修改任何文档或代码。证据由 `/work` 在分支上生成。
> - 本单是 #3163 的文档子单（Issue body `Parent: #3163`）；子任务验证范围 = 文档静态断言 + 端点检查（R1–R7），无父/批次全量 gate 新增要求。

## 现状核对（只读扫描 origin/develop）

基线：`origin/develop` = `4c5303292`（本地 HEAD 一致）。行号以该基线为准。六个依赖都已是 `status:done` 且合入 `origin/develop`：
#3161、#3162、#3166、#3170、#3171、#3172（`git log --oneline --grep` 可见 `38b776350`、`966ca639f`、`9a9e2a7b3` 等合并提交）。

| 文档/事实 | 现状 | 位置 |
|---|---|---|
| `lease.md` 停用期流程 | 仍写「**所有订单进入评测页**（含全额押金顾客与全额押金为 0 的乐器）」；`PAYSCORE_ENFORCE=false` 仍写「保持旧行为（闸门放行）」，未区分停用期不跳评测页 | `docs/cases/lease.md:1055-1107`（核心 `:1066`、`:1099-1107`） |
| `lease.md` 零押金资格 | 「免押金申请资格（#1867）——新模型中退役」仍描述旧内部资格（学生/教师 + 内部信用分 + 推荐信），未写双证与 40301 新 reason | `docs/cases/lease.md:1109-1112`；另 `:300-309`（L-00C 只写 40301 未写双证） |
| `features.md` 流程/评测 | 流程仍写提交订单后进入独立评测页；「评测：**所有订单必经**」；§九 内部免押仍写「信用分 ≥ 门槛，与支付分并列」；评测端点路径写作 `/api/user/orders/:id/credit-assessment`（注册表不存在） | `docs/spec/features.md:34-38`、`:329-337` |
| `ui.md` §8 | §8.2 只写 `PAYSCORE_ENFORCE=true` 三档一致展示入口；无停用期（能力位 `credit_assessment.enabled=false`）隐藏入口/不拦截支付/不跳评测页口径；§8.1 零押金只写第二证件未审核提示；§8.3「无需评测」终态只写历史非 payscore 零押金单 | `docs/spec/ui/ui.md:4785-4815` |
| `api.md` §15.2/15.3 | 无停用期语义；`requires_assessment` 只写 `RequiresCreditApprovalForOrder`；`40002` 只列两种触发；§15.3 缺 `PAYSCORE_ENFORCE`；`credit_assessment.enabled` 未登记 | `docs/spec/api/api.md:10177-10192` |
| `api.md` §6.3b 免押资格 | 仍写「+ 内部信用分达标（`DEPOSIT_WAIVER_MIN_CREDIT`，默认 600）」，reasons 含 `credit_below_threshold`；响应示例含 `credit_score`/`min_credit_score` 且缺 `id_card_ready`；资格仍写 `face_verified + id_photo_other_verified + 信用分` | `docs/spec/api/api.md:3904-3927` |
| `api.md` 其它矛盾 | §6.1 响应示例 `deposit_info: "信用分达标，押金已免除"`；§6.2 零押金写「无需担保人/推荐信」未写双证 40301；§14.3「押金双轨制: 校验用户免押资格（信用分/会员等级）」 | `docs/spec/api/api.md:3770`、`:3807`、`:10064` |
| `api.md` 能力位与端点 | `GET /api/config` 只登记 `face_verify` 两字段；后端已下发 `credit_assessment.enabled` | `docs/spec/api/api.md:1727-1742`；实现 `backend/main.go:1022` |
| `h5-weapp-differences.md` A20 | 仍写「两端流程等价：确认页不含评测 → 提交订单后进入评测页」无启用/停用限定时；§6 入口展示行也仅写启用期差异 | `docs/cases/h5-weapp-differences.md:46`、`:113` |
| **实际实现（文档必须描述的事实）** | 停用期（`PAYSCORE_ENFORCE` 未设置/false，默认）：`CreditAssessmentEnabled()` 单一判定；下单不写 `credit_state=pending`（写 `''`），单品响应顶层/批量 `data.orders[i]` 下发 `requires_assessment=false`；`POST /api/orders/:id/credit-assessment` 在归属校验后短路返回 HTTP 400 + `40002` + 文案「信用评测已停用」（三档一致，不调 provider、不写库）；`GET /api/orders/:id/credit-status` 返回 `requires_assessment=false` 且不查 provider；支付闸门 `AssertOrderPayableIfEnforced` 放行（无 40320）；`GET /api/config` 下发 `credit_assessment: {"enabled": false}` | `backend/services/wechatpay/config.go:45-52`、`backend/services/payscore_gate.go:42-70`、`backend/handlers/user_rental.go:905-930`、`:1100-1108`、`backend/handlers/payscore_handler.go:95-105`、`:218-226`、`backend/main.go:1020-1023` |
| **实际实现：启用期** | `PAYSCORE_ENFORCE=true`：下单写 `credit_state=pending`、`requires_assessment=true`（full/reduced 恒 true；zero+payscore true；历史空路径零押金 false）；评测端点可建单；支付闸门三档一致未 approved → HTTP 403/`40320` | `backend/services/payscore_gate.go:31-70`、`backend/handlers/payscore_handler.go:45-60`、`:95-110` |
| **实际实现：零押金双证** | 资格：`id_card_ready`（#3827：`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`；`identity_type`（= `id_photo_other_type`）仅只读回显、不参与判定；不合格下单返回 HTTP 403 + `40301` + `data.reasons`；reasons：`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified` / `user_not_found` / `profile_not_ready`（前端降级 `load_failed`）；不再有 `credit_below_threshold` / `identity_not_student_or_teacher` | `backend/handlers/deposit_waiver.go:18-135`、`:150-180`、`backend/handlers/user_rental.go:758-770`、`:1372-1390` |
| **实际实现：差额档** | 第二证件未审核 → HTTP 403/`40313`（`data.reasons=["second_doc_not_verified"]`），先于担保人缺失 `40002`；仍要求 ≥2 本人担保人；担保协议模板/实例/签署审核链路属 #3427/#3428/#3429 | `backend/handlers/identity_gate.go:16-46`、`backend/handlers/user_rental.go:449-465` |
| **实际实现：前端** | `resolveAssessmentEnabled(appConfig)`：只有 `credit_assessment.enabled === false` 才停用，缺 key/旧后端按启用（fail-closed）；停用期 `creditGate` 短路 `canPay=true/showEntry=false`；下单后 `resolvePostOrderRoute` 严格 `requires_assessment === false` → 支付页，其余 → 评测页；确认页档位副标题停用期「需 2 位担保人」/启用期「需 2 位担保人 + 微信信用评测」；零押金提交前前端局部提示「零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核」，其余不合格由后端 `40301` 中文 `message` + `reasons` 透传 | `frontend-mobile/src/utils/creditFlow.mjs:112-160`、`:223-235`、`frontend-mobile/src/pages/Checkout.jsx:345-355`、`:385-400`、`:465-475`、`frontend-mobile/src/utils/waiverReasonCopy.mjs:1-12` |
| 端点检查基线 | `bash scripts/api-endpoint-check.sh --check docs/spec/api/api.md` → `OK=577 UNKNOWN=146 TOTAL=723`（exit 1）；146 条全为既有 `BAD_PREFIX` / 历史未知裸路径，本单改动区间内为 0（验收要求 `UNKNOWN=0` 需另立 Issue 修全文件，本单改为「改动区间 0 UNKNOWN + 全文件不超过基线」） | 本轮实测（只读） |

## 变更设计（文档口径，实现前锁定）

### D1 `docs/cases/lease.md`

- 「押金三态与信用评测导入流程」改为**双期口径**：
  - **停用期（默认，`PAYSCORE_ENFORCE=0` / 未设置）**：确认订单页提交 → 建单（`deposit_credit_path=payscore`，`credit_state=''`）→ **直接进入支付页**（H5 `/payment?type=rent&id=…`；weapp `/pages-weapp/payment/index?…`）；不进入评测页；三档（full/reduced/zero）均不要求评测、不跳评测页；确认页/支付页不展示评测相关文案/入口；`GET /api/config` 下发 `credit_assessment.enabled=false` → 评测页入口隐藏（停用期不可达）；`requires_assessment=false`；`POST /api/orders/:id/credit-assessment` → HTTP 400 + `40002`「信用评测已停用」；支付闸门放行（不返回 40320）。删去原「所有订单进入评测页」在停用期的适用性。
  - **启用期（`PAYSCORE_ENFORCE=true`）**：保留原口径但明确限定：提交后进入独立评测页（H5 `/credit-assessment?order_id=…`；weapp `pages-weapp/credit-assessment/index?order_id=…`），评测标的 = 乐器原价，三档一致要求 `approved`，未通过支付闸门返回 HTTP 403/`40320`；`credit_state=pending` 建单与服务单补建只在启用期。
- 「提交即建单（锁库存）与超时释放」：补充停用期 `credit_state=''`、无服务单；评测页倒计时/服务单补建仅启用期适用。
- 「免押金申请资格」改写为**零押金双证**：乐器全额押金 = 0 + 顾客双证（`id_photo_front` 与 `id_photo_back` 就绪（`id_card_ready`，`face_verified=true` 优先豁免已清理照片）+ `face_verified=true` + `id_photo_other` 已上传 + `id_photo_other_verified=true`）；不合格下单 403/`40301` + `data.reasons`（`id_card_photos_missing`/`face_not_verified`/`second_doc_missing`/`second_doc_not_verified`/`user_not_found`）；`id_photo_other_type` 仅展示类型不参与资格判定。删除信用分/推荐信/学生教师条件；`#1867` 旧内部免押说明显式标注「**历史口径，已停用**」（不再列旧条件英文 key）。
- L-00C 前置条件补充：零押金订单先过 40310 实名门禁，再过 40301 双证资格；差额档过 40313 第二证件门禁（两码并存）。

### D2 `docs/spec/features.md`

- §一「3. 订单与支付」押金/评测条目改为「**评测暂停（`PAYSCORE_ENFORCE=0`，默认）现行口径**」：
  - 提交订单后直接进支付页，不跳评测页、不展示评测入口/文案；三档均不要求评测；`GET /api/config` `credit_assessment.enabled=false`；`requires_assessment=false`；评测端点 400/`40002`「信用评测已停用」；支付闸门放行。
  - 写明**恢复条件**：Owner/ops 配置 `PAYSCORE_ENFORCE=true`（并完成 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 等支付分配置）后启用期流程恢复：提交后进入独立评测页 → 评测完成支付，三档一致 `approved`、闸门 403/`40320`。
  - 零押金资格改双证（5 个字段逐字列出）；差额档资格（实名 + 第二证件已审核 + ≥2 担保人 + 支付差额）保持现状，并注明差额档担保人/担保协议（模板/实例/签署审核）归属另一 Issue（#3427 / #3428 / #3429），本单不改其流程；`#1867` 内部资格（证件类型 + 内部信用分 + 推荐信）标注「历史口径，已停用」。
- §九「微信支付分押金与三档押金」：标题/首行标注「评测暂停（`PAYSCORE_ENFORCE=0`）」现行口径与恢复条件；修正评测端点路径为 `POST /api/orders/:id/credit-assessment`；零押金失败兜底仅启用期；删除「内部免押 D1 保留…信用分 ≥ 门槛与支付分并列」矛盾句，改为双证门槛 + 历史口径已停用；开关说明补 `PAYSCORE_ENFORCE`（默认 false = 停用期）与能力位 `credit_assessment.enabled`。

### D3 `docs/spec/ui/ui.md` §八

- §8.1：零押金条件文案/资格改双证（5 字段逐字列出）；记录实际前端行为：提交前对第二证件未审核给出局部提示「零押金租赁需先完成第二证件认证，请在「编辑资料」上传第二证件并等待审核」，其余不满足由后端 `40301` + `data.reasons` 按 `waiverReasonCopy.mjs` 展示（缺身份证正反面→「请先上传身份证正反面照片」/未实名→「需先完成实名认证」/缺第二证件→「请先上传第二证件照片」/审核未通过→「第二证件照尚未审核通过」）；删除任何信用分/学生教师资格文案。
- §8.2 拆为两段：
  - **停用期（`credit_assessment.enabled=false`，`PAYSCORE_ENFORCE=0`）**：确认页不展示评测相关文案/入口（差额档副标题为「需 2 位担保人」）；下单后直接进支付页；支付页不展示「微信信用评测」区块/入口且不拦截支付（`creditGate(..., {assessmentEnabled:false})` → `canPay=true/showEntry=false`）；评测页入口隐藏（停用期不可达）；即使收到 40320 也不复活入口；能力位缺失/旧后端按启用处理（`resolveAssessmentEnabled` fail-closed）。
  - **启用期（`PAYSCORE_ENFORCE=true` / 能力位 true 或缺失）**：保留原三档一致口径（`credit_state != approved` → 展示入口并禁用支付按钮，评测通过后回支付页）。
- §8.3：`requires_assessment=false` 覆盖「停用期三档」与「启用期历史非 payscore 零押金单」；停用期不自动补建评测，`POST /api/orders/:id/credit-assessment` 返回 400/`40002`「信用评测已停用」时展示错误文案与可点「返回订单」出口；`requires_assessment=false` 不显示支付截止倒计时。
- §8.4：补停用期两端均不进入评测页且不展示入口；启用期沿用既有 H5/weapp 差异（与 `h5-weapp-differences.md` 同步）。

### D4 `docs/spec/api/api.md` §3.0 / §6.2 / §6.3 / §14.3 / §15

- §3.0 客户端能力配置：新增字段行 `credit_assessment.enabled`（bool）：由 `wechatpay.CreditAssessmentEnabled()`（同 `PAYSCORE_ENFORCE`）取值，`false` = 评测停用期（前端隐藏入口、不跳评测页），`true` = 启用期；前端缺 key/旧后端按启用（fail-closed）。
- §6.1 `deposit_info` 示例改为双证口径（如「证件齐全，押金已免除」），移除「信用分达标」。
- §6.2 创建订单：
  - 押金说明补：`zero` = 乐器全额押金 = 0 **且**顾客双证资格通过（`id_photo_front`/`id_photo_back`/`face_verified`/`id_photo_other`/`id_photo_other_verified`，见 §6.3b），不合格 HTTP 403/`40301` + `data.reasons`；`reduced` 仍需第二证件已审核（`40313` 先于担保人 `40002`）。
  - 响应示例与说明补顶层 `requires_assessment`（停用期恒 `false`；启用期按 `RequiresCreditAssessment`）。
- §6.3 批量创建订单：说明 `data.orders[i].requires_assessment`（停用期 `false`；启用期同单件判定）；零押金条目同样走双证资格 403/`40301`。
- §6.3b 免押金资格查询：改写为双证口径：
  - 条件 = `id_card_ready`（`face_verified=true` 优先，或 `id_photo_front` 与 `id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`；`identity_type`（= `id_photo_other_type`）仅历史只读回显、不参与判定；`id_photo_other_type` 的 `student|teacher|work|other` 仅为第二证件类型标签。
  - 响应示例：`eligible` / `reasons` / `id_card_ready` / `identity_type` / `face_verified` / `id_photo_other_verified`；删除 `credit_score` / `min_credit_score`。
  - reasons 枚举：`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified` / `user_not_found` / `profile_not_ready` / `load_failed`（前端降级）；删除 `credit_below_threshold` 与旧 `identity_not_student_or_teacher` 说明；未登录 401/`40001`。
  - 补下单门禁：403/`40301` + `data.reasons`（全量），message 按固定优先级取首条；`40310` 实名门禁先于 `40301`。
- §14.3 技术实现要点「押金双轨制」改为零押金双证资格（40301）描述，删除「信用分/会员等级」。
- §15.2 接口：
  - `requires_assessment` 改述为 `services.RequiresCreditAssessment(tier, credit_path, deposit, CreditAssessmentEnabled())`：停用期一律 `false`；启用期与既有档位/押金规则一致（full/reduced true；zero+payscore true；历史非 payscore 零押金 false）；下单响应、`credit-status`、`credit-assessment` 三处共用。
  - **停用期语义（`PAYSCORE_ENFORCE` 未设置或 `false`）**：`requires_assessment=false`；`POST /api/orders/:id/credit-assessment` → HTTP 400/`40002` + 文案「信用评测已停用」（full/reduced/zero 三档一致，不建单/不调 provider/不写库）；`GET /api/orders/:id/credit-status` 返回同字段且不查询 provider、不推进状态；支付闸门放行（不返回 40320）；下单 `credit_state=''`。
  - **启用期（`PAYSCORE_ENFORCE=true`）**：保留既有口径（建单/复用、状态机推进、三档一致未 approved 支付 HTTP 403/`40320`）。
  - `40002` 触发条件改为三种：① 评测停用期调用发起评测（文案「信用评测已停用」）；② 历史非 payscore 零押金单调用发起评测（该订单无需信用评估）；③ 乐器原价 `<= 0`，无法确定评估标的。
- §15.3 配置：新增 `PAYSCORE_ENFORCE`（默认 false；false/未设置 = 评测停用期，true = 启用期；同时决定 `CreditAssessmentEnabled()` 与支付闸门）；说明能力位 `GET /api/config` 的 `credit_assessment.enabled` 由此取值；写明恢复启用条件（置 `PAYSCORE_ENFORCE=true` 并配置 `PAYSCORE_SERVICE_ID`/`PAYSCORE_RISK_MAX_CENTS` 等）。

### D5 `docs/cases/h5-weapp-differences.md`

- A20 判定列补限定：「**启用期（`PAYSCORE_ENFORCE=true`）**两端流程等价：确认页不含评测 → 提交订单后进入评测页（标的=乐器原价）→ 支付页；**停用期（`PAYSCORE_ENFORCE=0` / `credit_assessment.enabled=false`）**两端均不进入评测页，提交订单后直接进支付页，确认页/支付页不展示评测入口/文案（#3173）」；保留机制差异与「不得伪造拉起成功」不变。
- §6「入口展示」行补：启用期 weapp `reduced`/`zero` 未 approved 展示「微信信用评测」、H5 暂不展示（D6 既有差异）；停用期两端均隐藏入口。

### D6 端点引用与验收口径修正

- 所有新增/改写的端点引用必须写成 `METHOD /api/path` 且真实注册（仅使用：`GET /api/config`、`POST /api/user/orders`、`POST /api/user/orders/batch`、`GET /api/user/deposit-waiver/eligibility`、`POST /api/orders/:id/credit-assessment`、`GET /api/orders/:id/credit-status`）。
- 验收第 5 条「`api-endpoint-check.sh --check docs/spec/api/api.md` = `UNKNOWN=0`」全文件不可达（基线 146 条既有 `BAD_PREFIX`，见现状核对）；按上一轮 `/analyze` 结论修正为：**本单改动区间 0 UNKNOWN + 全文件 UNKNOWN ≤ 基线（动态取 `origin/develop` 同命令计数）**；清零全文件 146 条属另立 Issue（#2776 报告口径），不并入本单以免与既有冻结文档冲突。

## 语义变更：被翻转的既有文档断言

| 文档:行（基线） | 旧期望/表述 | 新期望 | 理由 |
|---|---|---|---|
| `docs/cases/lease.md:1066` | 所有订单进入评测页（含零押金） | 停用期三档都不进评测页（直接支付）；仅在启用期进入评测页 | #3163 产品裁定 + #3170/#3172 |
| `docs/cases/lease.md:1099-1107` | `PAYSCORE_ENFORCE=true` 三档一致；`false` 仅「闸门放行」 | 拆分为「停用期（不参与评测/闸门放行/端点 40002）」与「启用期（三档一致/40320）」 | #3170 |
| `docs/cases/lease.md:1109-1112` | 免押资格含信用分/学生教师/推荐信 | 零押金双证（5 字段）；#1867 旧口径标注「历史口径，已停用」 | #3171 + Issue 要求 1 |
| `docs/spec/features.md:34-35` | 提交后进入独立评测页；所有订单必经 | 停用期提交后直接进支付页；启用期恢复评测页；本节标注暂停与恢复条件 | #3163 + #3170/#3172 |
| `docs/spec/features.md:334-336` | 内部免押=实名+第二证件+信用分≥门槛与支付分并列；端点路径 `/api/user/orders/...` | 零押金 = 双证；内部免押旧口径「历史口径，已停用」；路径 `POST /api/orders/:id/credit-assessment` | #3171 + 端点注册表 |
| `docs/spec/ui/ui.md:4796-4800` | 仅写 `PAYSCORE_ENFORCE=true` 三档一致展示入口 | 拆停用期（隐藏入口/不拦截/不跳评测页/评测页不可达）与启用期（原口径） | #3172 |
| `docs/spec/ui/ui.md:4789-4791` | 零押金仅第二证件未审核提示 | 零押金双证资格 + 实际前端局部提示 + 后端 `40301` reasons 文案 | #3171/#3172 |
| `docs/spec/api/api.md:3908-3927` | 免押资格含信用分/`credit_below_threshold`/`credit_score` 字段 | 双证资格 + 新 reasons + `id_card_ready` 等响应字段 | #3171/#3827 |
| `docs/spec/api/api.md:10177-10192` | `requires_assessment` 与开关无关；`40002` 两种触发；无 `PAYSCORE_ENFORCE`/能力位 | 停用期 `requires_assessment=false`/端点 40002「信用评测已停用」/闸门放行；启用期原口径；三种 40002 触发；登记 `PAYSCORE_ENFORCE` 与 `credit_assessment.enabled` | #3170 |
| `docs/cases/h5-weapp-differences.md:46` | 两端流程等价：提交订单后进入评测页（无期别限定） | 启用期进入评测页；停用期两端直接支付页且入口隐藏 | #3172 + AGENTS 强制同步 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 lease.md 停用期流程 + 双证 + 历史标注 | `docs/cases/lease.md` | `bash scripts/verify-3173.sh r1` | 静态文本 | 文档 | `LEASE_PAUSED_DIRECT_PAY=1`、`LEASE_ENABLED_FLOW=1`、`LEASE_ZERO_DOUBLE_DOC=1`、`LEASE_LEGACY_MARKED=1`、`LEASE_OLD_PHRASE_ABSENT=1` | `docs/evidence/3173/R1-lease.txt` |
| R2 features.md 评测暂停口径 + 恢复条件 + 零押金双证 | `docs/spec/features.md` | `bash scripts/verify-3173.sh r2` | 静态文本 | 文档 | `FEAT_PAUSED_HEADER=1`、`FEAT_RESUME_CONDITION=1`、`FEAT_ZERO_DOUBLE_DOC=1`、`FEAT_REDUCED_OTHER_ISSUE=1`、`FEAT_OLD_PHRASE_ABSENT=1` | `docs/evidence/3173/R2-features.txt` |
| R3 ui.md §8 停用期/启用期入口与双证文案 | `docs/spec/ui/ui.md` | `bash scripts/verify-3173.sh r3` | 静态文本 | 文档 | `UI_PAUSED_HIDDEN=1`、`UI_PAUSED_ROUTE=1`、`UI_ENABLED_FLOW=1`、`UI_ZERO_DOUBLE_DOC=1`、`UI_CAPABILITY_FALLBACK=1` | `docs/evidence/3173/R3-ui.txt` |
| R4 api.md 能力位/停用期端点/闸门/配置 | `docs/spec/api/api.md` | `bash scripts/verify-3173.sh r4` | 静态文本 | 文档 | `API_CONFIG_CAPABILITY=1`、`API_PAUSED_40002=1`、`API_PAUSED_GATE=1`、`API_153_SWITCH=1`、`API_ORDER_REQUIRES_ASSESSMENT=1` | `docs/evidence/3173/R4-api-pause.txt` |
| R5 api.md 免押资格双证/reasons/40301 | `docs/spec/api/api.md` | `bash scripts/verify-3173.sh r5` | 静态文本 | 文档 | `API_ELIG_DOUBLE_DOC=1`、`API_ELIG_REASONS=1`、`API_ZERO_40301=1`、`API_ELIG_OLD_ABSENT=1` | `docs/evidence/3173/R5-api-eligibility.txt` |
| R6 h5-weapp-differences.md A20 期别限定 | `docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3173.sh r6` | 静态文本 | 文档 | `H5W_A20_PAUSED_SCOPED=1`、`H5W_ENTRY_SCOPED=1` | `docs/evidence/3173/R6-h5-weapp.txt` |
| R7 全局矛盾清零 + 字段一致 + 端点检查 | 4 份核心文档 + `docs/cases/h5-weapp-differences.md` + 端点检查工具 | `bash scripts/verify-3173.sh r7` | 静态扫描 + 端点检查 | 文档/脚本 | `GLOBAL_OLD_PHRASE_HITS=0`、`GLOBAL_OLD_TERM_HITS=0`、`GLOBAL_DOUBLE_DOC_CONSISTENT=1`、`GLOBAL_SYNONYM_HITS=0`、`ENDPOINT_CHANGED_UNKNOWN=0`、`ENDPOINT_BASELINE_OK=1` | `docs/evidence/3173/R7-global.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 修改后的 `docs/cases/lease.md` | `bash scripts/verify-3173.sh r1` | `docs/evidence/3173/R1-lease.txt` | `LEASE_PAUSED_DIRECT_PAY=1`、`LEASE_ENABLED_FLOW=1`、`LEASE_ZERO_DOUBLE_DOC=1`、`LEASE_LEGACY_MARKED=1`、`LEASE_OLD_PHRASE_ABSENT=1` | 仍保留「所有订单进入评测页」无条件句或零押金仍以信用分/推荐信为条件 → 对应 token 变 0 | `# build=` / `# commit=` / `# dirty=` |
| G0-R2 | 修改后的 `docs/spec/features.md` | `bash scripts/verify-3173.sh r2` | `docs/evidence/3173/R2-features.txt` | `FEAT_PAUSED_HEADER=1`、`FEAT_RESUME_CONDITION=1`、`FEAT_ZERO_DOUBLE_DOC=1`、`FEAT_REDUCED_OTHER_ISSUE=1`、`FEAT_OLD_PHRASE_ABSENT=1` | 缺恢复条件或缺 `#3427`/`#3428` 归属说明或保留「所有订单必经」→ 对应 token 变 0 | 同上 |
| G0-R3 | 修改后的 `docs/spec/ui/ui.md` §8 | `bash scripts/verify-3173.sh r3` | `docs/evidence/3173/R3-ui.txt` | `UI_PAUSED_HIDDEN=1`、`UI_PAUSED_ROUTE=1`、`UI_ENABLED_FLOW=1`、`UI_ZERO_DOUBLE_DOC=1`、`UI_CAPABILITY_FALLBACK=1` | 停用期仍写展示评测入口/未写直接跳支付页/零押金仍写单证 → 对应 token 变 0 | 同上 |
| G0-R4 | 修改后的 `docs/spec/api/api.md` §3.0/§6.2/§6.3/§15 | `bash scripts/verify-3173.sh r4` | `docs/evidence/3173/R4-api-pause.txt` | `API_CONFIG_CAPABILITY=1`、`API_PAUSED_40002=1`、`API_PAUSED_GATE=1`、`API_153_SWITCH=1`、`API_ORDER_REQUIRES_ASSESSMENT=1` | 缺 `credit_assessment.enabled`/`PAYSCORE_ENFORCE` 或停用期端点未写 400/`40002`「信用评测已停用」→ 对应 token 变 0 | 同上 |
| G0-R5 | 修改后的 `docs/spec/api/api.md` §6.3b/§14.3 | `bash scripts/verify-3173.sh r5` | `docs/evidence/3173/R5-api-eligibility.txt` | `API_ELIG_DOUBLE_DOC=1`、`API_ELIG_REASONS=1`、`API_ZERO_40301=1`、`API_ELIG_OLD_ABSENT=1` | 仍写 `credit_below_threshold`/`credit_score`/`DEPOSIT_WAIVER_MIN_CREDIT` 或漏 `id_card_photos_missing` → 对应 token 变 0 | 同上 |
| G0-R6 | 修改后的 `docs/cases/h5-weapp-differences.md` A20/§6 | `bash scripts/verify-3173.sh r6` | `docs/evidence/3173/R6-h5-weapp.txt` | `H5W_A20_PAUSED_SCOPED=1`、`H5W_ENTRY_SCOPED=1` | A20 仍写「提交订单后进入评测页」无限定或 §6 未写停用期隐藏 → 对应 token 变 0 | 同上 |
| G0-R7 | 5 份目标文档 + `origin/develop` 版 `docs/spec/api/api.md` 基线 + `scripts/api-endpoint-check.sh` | `bash scripts/verify-3173.sh r7` | `docs/evidence/3173/R7-global.txt` | `GLOBAL_OLD_PHRASE_HITS=0`、`GLOBAL_OLD_TERM_HITS=0`、`GLOBAL_DOUBLE_DOC_CONSISTENT=1`、`GLOBAL_SYNONYM_HITS=0`、`ENDPOINT_CHANGED_UNKNOWN=0`、`ENDPOINT_BASELINE_OK=1` | 任一目标文档仍含旧矛盾短语/旧 term/同义不同名字段，或改动区间出现 `BAD_PREFIX`/`UNKNOWN_ENDPOINT`，或全文件 UNKNOWN 高于基线 → 对应 token 变 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3173.sh r1 > docs/evidence/3173/R1-lease.txt 2>&1` | `docs/evidence/3173/R1-lease.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`LEASE_PAUSED_DIRECT_PAY=1`；`LEASE_ENABLED_FLOW=1`；`LEASE_ZERO_DOUBLE_DOC=1`；`LEASE_LEGACY_MARKED=1`；`LEASE_OLD_PHRASE_ABSENT=1` | 停用期三档直接进支付页、启用期保留评测页、零押金双证 5 字段、#1867 标注「历史口径，已停用」、旧无条件句清零 | 保留「所有订单进入评测页」或零押金仍写信用分/推荐信/学生教师条件 → 对应 token 变 0 | dev |
| R2 | `bash scripts/verify-3173.sh r2 > docs/evidence/3173/R2-features.txt 2>&1` | `docs/evidence/3173/R2-features.txt` | exit 0；`FEAT_PAUSED_HEADER=1`；`FEAT_RESUME_CONDITION=1`；`FEAT_ZERO_DOUBLE_DOC=1`；`FEAT_REDUCED_OTHER_ISSUE=1`；`FEAT_OLD_PHRASE_ABSENT=1` | 标注评测暂停（`PAYSCORE_ENFORCE=0`）与恢复条件；零押金双证；差额档注明归属 #3427/#3428；无「所有订单必经」 | 缺暂停标注/恢复条件或仍写「所有订单必经」→ 对应 token 变 0 | dev |
| R3 | `bash scripts/verify-3173.sh r3 > docs/evidence/3173/R3-ui.txt 2>&1` | `docs/evidence/3173/R3-ui.txt` | exit 0；`UI_PAUSED_HIDDEN=1`；`UI_PAUSED_ROUTE=1`；`UI_ENABLED_FLOW=1`；`UI_ZERO_DOUBLE_DOC=1`；`UI_CAPABILITY_FALLBACK=1` | 停用期不展示入口且评测页不可达；下单直接支付页；启用期原口径保留；零押金双证；能力位缺 key 按启用 | 停用期仍写展示入口或未写直接支付页 → 对应 token 变 0 | dev |
| R4 | `bash scripts/verify-3173.sh r4 > docs/evidence/3173/R4-api-pause.txt 2>&1` | `docs/evidence/3173/R4-api-pause.txt` | exit 0；`API_CONFIG_CAPABILITY=1`；`API_PAUSED_40002=1`；`API_PAUSED_GATE=1`；`API_153_SWITCH=1`；`API_ORDER_REQUIRES_ASSESSMENT=1` | §3.0 登记 `credit_assessment.enabled`；§15.2 停用期 `requires_assessment=false`/400/`40002`「信用评测已停用」/闸门放行；§15.3 登记 `PAYSCORE_ENFORCE`；下单响应含 `requires_assessment` | 缺能力位/配置行或 40002 文案不逐字一致 → 对应 token 变 0 | dev |
| R5 | `bash scripts/verify-3173.sh r5 > docs/evidence/3173/R5-api-eligibility.txt 2>&1` | `docs/evidence/3173/R5-api-eligibility.txt` | exit 0；`API_ELIG_DOUBLE_DOC=1`；`API_ELIG_REASONS=1`；`API_ZERO_40301=1`；`API_ELIG_OLD_ABSENT=1` | §6.3b 双证 5 字段 + 新 reasons + `id_card_ready` 响应；无 `credit_below_threshold`/`credit_score`/`DEPOSIT_WAIVER_MIN_CREDIT`；§6.2/§14.3 一致 | 仍写旧信用分条件/reason 或漏新 reason/40301 → 对应 token 变 0 | dev |
| R6 | `bash scripts/verify-3173.sh r6 > docs/evidence/3173/R6-h5-weapp.txt 2>&1` | `docs/evidence/3173/R6-h5-weapp.txt` | exit 0；`H5W_A20_PAUSED_SCOPED=1`；`H5W_ENTRY_SCOPED=1` | A20 与 §6 明确启用期/停用期差异，停用期两端均直接支付页且入口隐藏 | A20 无限定或 §6 未写停用期隐藏 → 对应 token 变 0 | dev |
| R7 | `bash scripts/verify-3173.sh r7 > docs/evidence/3173/R7-global.txt 2>&1` | `docs/evidence/3173/R7-global.txt` | exit 0；`GLOBAL_OLD_PHRASE_HITS=0`；`GLOBAL_OLD_TERM_HITS=0`；`GLOBAL_DOUBLE_DOC_CONSISTENT=1`；`GLOBAL_SYNONYM_HITS=0`；`ENDPOINT_CHANGED_UNKNOWN=0`；`ENDPOINT_BASELINE_OK=1` | 5 份文档旧矛盾短语/旧 term 清零；4 份核心文档双证字段逐字一致且无 `second_doc_verified`；改动区间端点 0 UNKNOWN；全文件 UNKNOWN 不超过 `origin/develop` 基线 | 任一旧短语/旧 term/同义字段残留，或改动区间端点 UNKNOWN>0，或全文件 UNKNOWN 超基线 → 对应 token 变 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 文档文本静态断言（grep/awk），无 UI/代码运行 |
| R2 | static | 同上 |
| R3 | static | 同上 |
| R4 | static | 同上 |
| R5 | static | 同上 |
| R6 | static | 同上 |
| R7 | static | 静态扫描 + `scripts/api-endpoint-check.sh --check`（只读脚本） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3173/R1-lease.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R2-features.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R3-ui.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R4-api-pause.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R5-api-eligibility.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R6-h5-weapp.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3173/R7-global.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 停用期开关与端点契约 | `backend/services/wechatpay/config.go:45-52`、`backend/services/payscore_gate.go:42-70`、`backend/handlers/payscore_handler.go:95-105`、`:218-226`、`backend/main.go:1020-1023` | `CreditAssessmentEnabled()` = `PayscoreEnforceEnabled()`；停用期端点 400/`40002`「信用评测已停用」；`/api/config` 下发 `credit_assessment.enabled` |
| 下单响应与支付闸门 | `backend/handlers/user_rental.go:905-930`、`:1100-1112`、`:1372-1390`、`backend/handlers/credit_gate.go:20-45`、`backend/handlers/payment_calculate.go:84`、`backend/handlers/wechatpay_prepay.go:203` | 停用期 `credit_state=''`、`requires_assessment=false`；支付闸门 `AssertOrderPayableIfEnforced(..., enforce)` 停用放行 |
| 零押金双证与 reasons | `backend/handlers/deposit_waiver.go:18-135`、`:150-180` | 5 字段条件 + `id_card_ready`（#3827 豁免）+ 新 reasons；无 `credit_score`/`min_credit_score` |
| 差额档门禁 | `backend/handlers/identity_gate.go:16-46`、`backend/handlers/user_rental.go:449-465` | `40313`（`second_doc_not_verified`）先于 `40002`；担保人/协议归 #3427/#3428/#3429 |
| 前端停用/启用行为 | `frontend-mobile/src/utils/creditFlow.mjs:112-160`、`:223-235`、`frontend-mobile/src/pages/Checkout.jsx:345-355`、`:385-400`、`:465-475`、`frontend-mobile/src/utils/waiverReasonCopy.mjs:1-12` | 能力位缺 key 按启用；停用 `creditGate` 放行且隐藏；`requires_assessment=false` → 支付页；零押金局部提示 + 后端 reason 文案 |
| 目标文档现状 | `docs/cases/lease.md:1055-1112`、`docs/spec/features.md:34-38`、`:329-337`、`docs/spec/ui/ui.md:4785-4815`、`docs/spec/api/api.md:1727-1742`、`:3807`、`:3904-3927`、`:10064`、`:10177-10192`、`docs/cases/h5-weapp-differences.md:46`、`:113` | 矛盾点见现状核对表 |
| 端点检查基线 | `bash scripts/api-endpoint-check.sh --check docs/spec/api/api.md` | `OK=577 UNKNOWN=146 TOTAL=723`；改动区间 0 UNKNOWN（全文件清零另立 Issue） |

**差异核对与损坏输入拒绝**

- 文档必须描述已实现行为：#3161/#3162/#3166/#3170/#3171/#3172 全部 `status:done` 且已合入 `origin/develop`；不得按 Issue 正文 2026-12-07 的早期行号或早期简化口径写（例如 `id_photo_other_type` 现由 #3562 恢复为必选类型标签，仅作展示不参与零押金资格；#3827 后 `face_verified=true` 优先派生 `id_card_ready`，审核完成后证件照已清理仍视为证件就绪）。
- 零押金「双证」字段名逐字统一：`id_photo_front`、`id_photo_back`、`face_verified`、`id_photo_other`、`id_photo_other_verified`；禁止 `second_doc_verified` 等同义不同名；`student/teacher/work/other` 仅可作为第二证件类型枚举出现，不得被写成资格条件。
- 零押金前端局部提示只覆盖第二证件，不得在文档里虚构「前端双证文案」；文档写清「后端 40301 + reasons 为权威资格校验，前端 `waiverReasonCopy` 按 reasons 展示双证缺失/审核文案」。
- 文档改动不改任何 `backend/` / `frontend-*` 代码与测试；`scripts/verify-3173.sh` 只做只读文档断言与只读端点检查，不写业务文件（只写 tmp 中间文件，运行结束后清理）。
- 端点引用只用真实注册的 `METHOD /api/path`（见 D6）；不得在新增文案里出现裸路径或注册表不存在的 `/api/user/orders/:id/credit-assessment`。
- 历史说明必须显式标注「历史口径，已停用」；旧 term（`credit_below_threshold`、`DEPOSIT_WAIVER_MIN_CREDIT`、`identity_not_student_or_teacher`、`信用分/会员等级`）在 4 份核心文档 + 差异清单中清零。

**工具预检（light 边界）**

- 只读工具：`gh issue view`、`git grep/show/log/status`、`grep`、`sed`、`awk`、`jq`、`select-checks.sh`、`plan-lint.sh`、`contract-tokens.sh`、`scripts/api-endpoint-check.sh`。
- `/work` 阶段 `scripts/verify-3173.sh r1..r7` 为纯 shell + `api-endpoint-check.sh`（本机即可，无需 Go/Node 构建）；`docs/spec/api/api.md` 基线由 `git show origin/develop:docs/spec/api/api.md` 写入 `tmp/` 后跑同一脚本取得，不依赖固定基线号。
- 工具盲区：静态 grep 断言只证明文档文本包含/不包含指定口径，不证明渲染效果；本单无 UI/代码行为变更，渲染面无独立证据需求（代码行为证据已在 #3170/#3171/#3172 验证）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 验收第 5 条改为「改动区间 0 UNKNOWN + 全文件 UNKNOWN ≤ 基线」，不在本单修 146 条既有裸路径 | Architect | 上一轮 `/analyze` 已实测全文件 `UNKNOWN=0` 不可达（基线 146，较上轮 130 增长属其他已合并文档）；全文件清零会触碰大量无关既有章节，另立 Issue | 若 Owner 要求在 #3173 内清零全文件 → 本计划重写为大规模端点文档修复（超本单范围） |
| D2 停用期只写「评测暂停（`PAYSCORE_ENFORCE=0`）」现行口径，启用期原文保留为「启用期」段落；不删除 #2327/#2418/#2980 历史裁定 | Architect | Issue 要求 1–4 均要求保留/拆分启用期口径；`#3173` 文档描述已实现行为 | 若 Owner 要求删除启用期口径 → 需先移除启用期实现（另立 Issue） |
| D3 零押金资格 = 5 字段双证（`id_photo_front`/`id_photo_back`/`face_verified`/`id_photo_other`/`id_photo_other_verified`），`id_card_ready` 含 #3827 `face_verified` 优先豁免；`id_photo_other_type` 只是类型标签不参与判定 | Architect + #3171/#3827 | 与 `backend/handlers/deposit_waiver.go` 现行代码逐行核对一致；`student/teacher` 仅作 #3562 证件类型枚举 | 若审计认为 `student/teacher` 字样出现即违反应收 → 属 #3562 规范冲突，按 plan_gap 回 Architect，不在文档中删类型枚举 |
| D4 前端零押金局部提示仍为「零押金租赁需先完成第二证件认证…」，文档如实记录并说明后端 40301 reasons 为权威双证校验 | Architect | Issue 要求 3 的「零押金条件文案改双证」按已实现行为落地：资格文案/原因表（`waiverReasonCopy`）覆盖双证；前端提交前局部提示只判第二证件（#3172 未改） | 若要求前端提示也改双证文案 → 属前端代码变更，另立 Issue，不在文档单内修改代码 |
| D5 `docs/cases/h5-weapp-differences.md` 纳入本单（尽管 Issue Files 未列） | Architect + AGENTS 强制同步 | AGENTS「H5 ↔ weapp 强制同步要求」：A20 旧断言会因停用期口径改变而不成立；上轮 `/analyze` 已列为下轮必须并入 | 若排除该文件 → 违反 AGENTS 强制同步要求，审计会判文档矛盾 |
| D6 不改 `docs/en/api.md`、`docs/ops/*`、`docs/topics/*` | Architect | Issue Out of Scope 明确排除 `docs/ops/*`、`docs/topics/*`；`docs/en/api.md` 为既有滞后英文镜像（仍含旧路径/信用分口径），非本单 4 份核心文档，另记入后续文档 Issue（不阻塞本单） | 若要求同步英文镜像 → 扩面到英文翻译文档，另立 Issue |
| D7 `WARN:CHECK_UNKNOWN_TAG status:todo` 与 `WARN:CHECK_CAP` 截断模块已登记（见计划头）；不改 selector | Architect | 沿用 #3259/#3263 先例 | — |
| D8 核心文档更新标记 `[Core Update Required]`：Issue 正文未单列 `## Core Update` 标题，但要求 1–4 已含目标文档/修改内容/业务原因；四份核心文档改动先于代码（本单无代码） | Architect | `core-doc-check.md` Case B 等价满足；`core-update-audit` 按 R1–R5 逐文档验收 | 若审计坚持必须原文含 `## Core Update` 标题 → 需 Owner 在 Issue body 补充标题后重跑 `/analyze` |

## Out of Scope

- 任何代码实现（`backend/`、`frontend-pc/`、`frontend-mobile/`、`scripts/verify-*.sh` 业务脚本）——评测停用与双证门槛实现归 #3161/#3162/#3166/#3170/#3171/#3172；
- 差额档担保人/担保协议/签署审核新流程（#3427/#3428/#3429，另立流程）；
- 全文件清理 `docs/spec/api/api.md` 既有 146 条 `BAD_PREFIX`/未知端点引用（属 #2776 报告口径，另立 Issue）；
- `docs/ops/*`、`docs/topics/*`、`docs/en/api.md` 的连带更新（D6 记录；发现硬矛盾另立文档 Issue）；
- 真实设备/预生产环境文档渲染验证（纯文档静态验收即可）；
- 修改验收工具/规则本身（`api-endpoint-check.sh` 不动）。

### Workload

- Size: M
- Basis: 5 份文档（4 份核心文档 + h5-weapp 差异清单）+ 1 个只读证据脚本（7 行静态断言/端点检查）+ 7 份证据产物；无代码、无迁移、无外部依赖
- Confidence: high

### Files（变更文件清单）

- `docs/cases/lease.md`
- `docs/spec/features.md`
- `docs/spec/ui/ui.md`
- `docs/spec/api/api.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3173.sh`
- `docs/evidence/3173/plan.md`
- `docs/evidence/3173/R1-lease.txt`
- `docs/evidence/3173/R2-features.txt`
- `docs/evidence/3173/R3-ui.txt`
- `docs/evidence/3173/R4-api-pause.txt`
- `docs/evidence/3173/R5-api-eligibility.txt`
- `docs/evidence/3173/R6-h5-weapp.txt`
- `docs/evidence/3173/R7-global.txt`
- `docs/evidence/3173/evidence.json`
- `docs/evidence/3173/pre-ready-3173.json`


*Model: DeepSeek V4.1 Flash 1214*


## Accepted Plan (Rev 2)

Issue: #3869 — [Follow-up] docs/en/api.md:215/524、docs/en/ui.md:533-534、docs/topics/wechat/wechat-payscore-deposit-waiver.md:135/186-187/213/215、docs/ops/i18n-inventory.md:4005-4008 与 docs/ops/i18n-inventory.csv:1647-1650 仍保留旧口径
Checks-Index: v1
Tags: documentation, status:todo, followup:acceptance

> **Selector（唯一权威）**：`bash ~/.config/opencode/scripts/select-checks.sh --tags "documentation,followup:acceptance" --files "docs/en/api.md,docs/en/ui.md,docs/topics/wechat/wechat-payscore-deposit-waiver.md,docs/ops/i18n-inventory.md,docs/ops/i18n-inventory.csv,scripts/verify-3869.sh,docs/evidence/3869/plan.md" --list`
> → `prompts/checks/light-heavy.md` / `verification-matrix.md` / `plan-completeness.md` / `core-doc-check.md` / `core-update-audit.md`。
> * `WARN:CHECK_UNKNOWN_TAG documentation`、`WARN:CHECK_UNKNOWN_TAG followup:acceptance`（领域/流程标签，不在 `prompts/checks/index.tsv`；登记于 Decision Lock D6，不静默忽略）。
> * `WARN:CHECK_CAP dropped=design-doc-coverage.md`：未选模块不打开，按内联最小步骤执行并记录 `SKIP:CHECK_NOT_SELECTED design-doc-coverage`（本单仅同步既有文档口径，无新设计文档覆盖要求）。
> * **light 边界**：本轮 `/analyze` 仅只读（`gh` / `git` / `grep` / `sed` / `cat` / selector / `plan-lint.sh`），未运行 `node` / `npm` / `go` / `make` / 全量 pre-ready，未创建 worktree、未修改任何文档或代码；文档改动与证据由 `/work` 在分支上生成。
> * **BLOG fallback**：`docs/blog.recent.md` 不存在 → `WARN:BLOG_RECENT_UNAVAILABLE`，已读取 `docs/blog.md` 近期上下文（无与本次文档口径同步相反的裁定；#3173 已合入 `origin/develop`）。
> * `[Core Update Required]`：否。目标文件均不在 `AGENTS.md ## Core Documents` 核心文档清单内；本单是 #3173 的 follow-up，只把已由 #3173 同步的核心文档口径（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`）镜像到英文版与主题/运维文档，不引入新的核心文档规则冲突。`core-doc-check` Case C（无冲突），`core-update-audit` 不触发。

## Rev 2 变更说明（D4 plan_gap 处置，2026-12-31）

针对评论 #2（`root_cause: plan_gap`）：按 Rev 1 D4 在 baseline `origin/develop@a3408d2d2` 执行 `node scripts/i18n-inventory-build.mjs --self-test` 后，`docs/ops/i18n-inventory.{csv,md}` 出现约 3530/3572 行的 report 行漂移（report 行 3466 → 3532：frontend-mobile 81/1636 → 83/1669，frontend-pc 84/1830 → 86/1863）。

**Architect 裁定（选择 B：接受确定性全量重建）**：

1. 基线产物已经过期：`docs/ops/i18n-inventory.csv` 仅含 3466 条 report 行，而当前源码的 `i18n-extract.mjs --report` 输出 3532 条（差 66 条；源文件自 #2323 生成后持续演进，如 #3727/#3728 新增中文残余）。因此 `i18n-inventory-verify.mjs --parity` 在 baseline 上**本已失败**（diff > 0），不是 D4 修改引入的。
2. 不采用方案 A（拆成独立 follow-up、本单只改 4 条 manual 行）：Issue 验收与 R4 要求生成器契约 PASS（`PARITY diff=0`、`SUPPLEMENTAL lost=0`、`MD` 一致），而 `docs/ops/i18n-inventory.md` 头注明「禁止手改，由脚本逐字节重建」；只手改 md/CSV 的 4 条 manual 行会让 parity 继续失败，且违反生成物契约。全量重建是唯一既满足「旧文案标注历史」又保持 parity 为绿的路径。
3. 本单 D4 修订为：修改 CSV 4 条 manual 行备注 → 运行生成器 `--self-test` 从当前源码确定性重建 report 行与 md → 运行 verify（parity/supplemental/md）全 PASS。全量 report 行漂移属机械重建，纳入本单验收（不再是 plan_gap 触发条件；预期 diff 约 3500+ 行/文件，由证据 R4 的 `IDEMPOTENT: yes` / `PARITY diff=0` / `SUPPLEMENTAL lost=0` 与 `INV_*` token 保证正确性）。
4. 其余 D1/D2/D3/D5 与 R1/R2/R3/R5、Files、端点基线口径不变；R4 的 4 个期望 token 不变，新增说明「允许并预期 report 行全量确定性重建」。

## 0. 现状核对（只读，baseline `origin/develop` @ a3408d2d2）

| # | 事实（可复现） | 位置 | 与期望的差距 |
|---|---|---|---|
| F1 | `docs/en/api.md` §5.2 仍写 #1867 旧免押口径：`deposit_waived=true` + 学生/教师身份 + 信用分门槛 `DEPOSIT_WAIVER_MIN_CREDIT` + ≥2 担保人 + 推荐信；裸 `/upload` 路径；`40301`/`40002` 原因按旧口径描述 | `docs/en/api.md:215` | 与现行「押金三态 + 零押金双证 5 字段 + 40301 reasons + 差额档 40313 先于 40002 + 推荐信退役」矛盾 |
| F2 | `docs/en/api.md` 文末 WeChat Pay Score 段仍使用旧端点路径（旧 `/api/user/orders/...` 的两条 credit 端点）；支付闸门只写 reduced/zero，缺 full 三档一致；缺停用期 `PAYSCORE_ENFORCE` 口径、`400/40002`「信用评测已停用」、`credit_assessment.enabled` 能力位与 `40002` 三种触发 | `docs/en/api.md:518-527` | 与 `docs/spec/api/api.md` §15.2/§15.3（#3173）及 `backend/services/wechatpay/config.go:40-52`、`backend/handlers/payscore_handler.go:95-135` 矛盾；`api-endpoint-check --check` 报 2 条 UNKNOWN（line 524） |
| F3 | `docs/en/ui.md` Pay Score & deposit 段仍只写 reduced 档与「reduced/zero 需 approved」，缺停用期隐藏入口/直接支付页、full 三档启用期一致闸门、零押金双证 5 字段与 40301 reasons 文案 | `docs/en/ui.md:530-536` | 与 `docs/spec/ui/ui.md` §八（#3173）及 `frontend-mobile/src/utils/creditFlow.mjs` / `waiverReasonCopy.mjs` 矛盾 |
| F4 | `docs/topics/wechat/wechat-payscore-deposit-waiver.md` §5.4 仍写 `deposit_waiver.go` 依赖内部信用分+担保人（并提到推荐信）；§8 B 方案写维持内部信用分 + `credit_score`；§10 仍写 D1「内部免押与支付分并列」与 `PAYSCORE_ENABLED` 单开关、未写停用期现行口径与恢复条件 | `docs/topics/wechat/wechat-payscore-deposit-waiver.md:135`、`:187`、`:213`、`:215`（另 `:136` 仍有 `deposit_waived=true` 直接置零旧句） | 与现行「零押金双证 + 差额档 ≥2 担保人 + 评测停用期默认 `PAYSCORE_ENFORCE=false`」矛盾；旧 term `内部信用分`/`推荐信`/`credit_score` 仍在 |
| F5 | `docs/ops/i18n-inventory.csv` 4 条人工需求行（1647-1650）与 `docs/ops/i18n-inventory.md:4005-4008` 仍把旧「学生/教职工申请 + 信用分达标」免押文案作为未实现需求；两份产物由 `scripts/i18n-inventory-build.mjs` 基于 CSV 人工行重建（md 头注禁止手改）。基线 report 行已过期：CSV 仅 3466 条 report 行（md 统计 mobile 1636 / pc 1830），而当前源码 `i18n-extract.mjs --report` 输出 3532 条（mobile 1669 / pc 1863），baseline `--parity` 本就失败 | `docs/ops/i18n-inventory.csv:1647-1650`、`docs/ops/i18n-inventory.md:4005-4008`、`scripts/i18n-inventory-build.mjs:268-270,455-475`、评论 #2 复现（`BUILD: rows=3546 mobile=1669 pc=1863 manual=14`） | 旧文案未标注历史；且不得直接手改 md（会被重建覆盖/破坏 parity）；重建必含 report 行全量确定性同步（见 Rev 2 裁定） |
| F6 | 现行实现与已更新的中文核心文档 | `backend/handlers/deposit_waiver.go:29-135`、`backend/services/wechatpay/config.go:40-52`、`backend/services/payscore_gate.go:41-70`、`backend/handlers/payscore_handler.go:95-135`、`docs/spec/api/api.md` §6.3b/§15.2/§15.3、`docs/spec/ui/ui.md` §八、`docs/evidence/3173/plan.md` | 本单按这些现行口径只改文档，不改任何业务代码 |
| F7 | `bash scripts/api-endpoint-check.sh --check docs/en/api.md` 基线：`OK=52 UNKNOWN=23 TOTAL=75`（含 line 215 `BAD_PREFIX`（裸 `/upload`） 与 line 524 两条 UNKNOWN） | 本轮实测（只读） | 重写 line 215/文末段后，改动区间必须 0 UNKNOWN，全文件 UNKNOWN 不超 23 |

## Issue 要求 → 计划处置（plan-completeness）

| Issue 要求 / proposed_acceptance | 具体处置步骤 |
|---|---|
| 同步 `docs/en/api.md`（§5.2 #1867 免押段与 :524 端点/配置） | D1：§5.2 改为押金三态 + 零押金双证 5 字段 + 40301/40313/40002 + 资格接口新响应/reasons；文末改为新端点、停用期/启用期双期语义、`PAYSCORE_ENFORCE`、`credit_assessment.enabled`、三档一致支付闸门与 `40002` 三种触发 |
| 同步 `docs/en/ui.md`（§8 停用期隐藏入口/直接支付页/双证文案） | D2：改写为 §8.1/8.2/8.3/8.4 英文镜像：零押金双证 + reasons 文案、停用期无入口且直接进支付页且不拦截（能力位缺 key fail-closed）、启用期 full/reduced/zero 三档一致、评测页无评测终态与 400/40002 出口、H5/weapp 停用期一致 |
| 同步 `docs/topics/wechat/wechat-payscore-deposit-waiver.md`（§5.4/:186-187/:213/:215 标注现行口径） | D3：§5.4 两行按现行双证/三档改写；§8 B 方案标注「历史方案，已废止」并去旧 term；§10 写入停用期默认 `PAYSCORE_ENFORCE=false`、`PAYSCORE_ENABLED` mock、`400/40002`「信用评测已停用」、闸门放行、`credit_assessment.enabled`、启用期恢复条件与零押金双证现行口径 |
| 同步 `docs/ops/i18n-inventory.*` 旧文案标注历史 | D4（Rev 2）：仅修改 CSV 4 条人工需求行备注（保留 `人工需求：未实现` 前缀，追加 `历史口径` 标注），再运行 `node scripts/i18n-inventory-build.mjs --self-test` 从当前源码确定性重建 md/csv（含过期 report 行全量同步，接受约 3500+ 行机械 diff），并以 `node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md` 校验；禁止手改 md 或手改 report 行 |
| 旧 term（`DEPOSIT_WAIVER_MIN_CREDIT`/推荐信/内部信用分/旧端点路径）在改动文件清零 | R1/R2/R3 各自断言旧 term 缺席；R5 对 3 份目标文档做全局旧 term 扫描 `GLOBAL_OLD_TERM_HITS=0`（i18n 清单为保留历史原文的标注，不纳入旧 term 清零扫描） |
| `api-endpoint-check.sh --check` 改动区间 UNKNOWN=0 且全文件不超基线 | R5：解析 `api-endpoint-check.sh --check docs/en/api.md` 输出与 `git diff -U0 origin/develop` 改动行号求交集 = 0；`git show origin/develop:docs/en/api.md` 动态基线对比 `UNKNOWN <= baseline` |
| 不修改业务代码 | D5/R5：仅改 5 份文档 + 新增 `scripts/verify-3869.sh` + `docs/evidence/3869/*`；R5 断言 `git diff --name-only origin/develop` 无 `backend/` / `frontend-pc/` / `frontend-mobile/` / `database/` 变更 |

## 变更设计（实现前锁定）

### D1 `docs/en/api.md`

1. §5.2 Create Order 段落（line 215）替换为现行押金三态 + 零押金双证（English，mirror `docs/spec/api/api.md` §6.2/§6.3b）：
   - `deposit_tier=full|reduced|zero`；`zero` 仅由乐器全额押金 = 0 触发，并要求 double-document eligibility：`id_card_ready` (`face_verified=true` wins, or `id_photo_front` and `id_photo_back` non-empty) + `face_verified=true` + `id_photo_other` non-empty + `id_photo_other_verified=true`；ineligible → HTTP 403 / `40301` + `data.reasons`；real-name gate `40310` precedes `40301`。
   - `reduced`: instrument `deposit_reduced` configured + verified real name + second document verified (`users.id_photo_other_verified=true`) + at least 2 guarantors owned by the user + pay the difference; `40313` (`second_doc_not_verified`) precedes `40002` (missing guarantors); `deposit_waived=true` is a legacy `reduced` alias and no longer zeroes the deposit; legacy recommendation-letter field is accepted but ignored and no longer stored (retired — do not spell the old field name).
   - Eligibility endpoint `GET /api/user/deposit-waiver/eligibility`: authoritative double-document decision; response fields `eligible`, `reasons`, `id_card_ready`, `identity_type`, `face_verified`, `id_photo_other_verified`; `identity_type` (`student`/`teacher`/`work`/`other`) is a display label only and does not participate in eligibility; reasons: `id_card_photos_missing`, `face_not_verified`, `second_doc_missing`, `second_doc_not_verified`, `profile_not_ready`, `user_not_found`, `load_failed` (frontend fallback); unauthenticated → HTTP 401 / `40001`; no credit score fields/reasons.
   - Top-level `requires_assessment`: paused period (`PAYSCORE_ENFORCE` unset/false) always `false`; enabled period per `services.RequiresCreditAssessment(...)`; mirrored in batch `data.orders[i].requires_assessment`.
2. 文末 `## WeChat Pay Score deposit contract (#2327 S1–S4)` 段替换/扩写：
   - Endpoints: `POST /api/orders/:id/credit-assessment` and `GET /api/orders/:id/credit-status`（替换旧 `/api/user/orders/...` 路径）。
   - Paused period (`PAYSCORE_ENFORCE` unset/false, default): `requires_assessment=false`; order `credit_state=''`; `POST /api/orders/:id/credit-assessment` → HTTP 400 / `40002` message `信用评测已停用` (all tiers); `GET .../credit-status` returns `requires_assessment=false` without querying provider; payment gate passes through (no `40320`); `GET /api/config` exposes `credit_assessment.enabled=false` (missing key / old backend treated as enabled, fail-closed).
   - Enabled period (`PAYSCORE_ENFORCE=true`): full/reduced/zero all require `credit_state == approved` before payment, otherwise HTTP 403 / `40320` (legacy non-payscore zero orders only are exempt); `40002` three triggers: paused assessment endpoint, legacy non-payscore zero order, instrument price `<= 0`.
   - Config: `PAYSCORE_ENFORCE` (default false = paused), `PAYSCORE_ENABLED` (default false = mock provider), `PAYSCORE_SERVICE_ID`, `PAYSCORE_RISK_MAX_CENTS` (must be >= waiver amount).
   - Keep risk amount semantics (`credit_risk_amount_cents` = waiver amount, not order total).
3. 全文件不得出现旧 term：`DEPOSIT_WAIVER_MIN_CREDIT`、`recommendation_letter`、`recommendation letter`、`credit_score`、`min_credit_score`、`credit_below_threshold`、`/api/user/orders/:id/credit-assessment`、`/api/user/orders/:id/credit-status`；不新增裸路径端点（`POST /api/upload` 为完整前缀）。

### D2 `docs/en/ui.md`

将 `## WeChat Pay Score & three deposit tiers (#2327 S3/S4)` 段扩写为英文镜像（对应 `docs/spec/ui/ui.md` §八 #3173 现行口径）：

- §8.1: checkout shows full deposit; reduced toggle only when configured and `id_photo_other_verified=true`, with saved guarantors (>=2) and add-guarantor form (ID front/back + guarantee contract slots); zero-deposit (full deposit = 0) requires double-document eligibility (`id_card_ready` + `face_verified=true` + `id_photo_other` non-empty + `id_photo_other_verified=true`); local pre-submit hint only for unverified second document; all other failures come from HTTP 403 / `40301` + `data.reasons` mapped by `waiverReasonCopy.mjs` (`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified`); no credit-score or legacy internal eligibility copy; `deposit_tier` + `guarantor_ids` + `deposit_credit_path=payscore`.
- §8.2 paused vs enabled assessment entry:
  - Paused (`credit_assessment.enabled=false` / `PAYSCORE_ENFORCE=0`, default): checkout shows no assessment copy/entry; after placing the order the user goes directly to the payment page; payment page shows no "WeChat credit assessment" block/entry and does not block payment (`creditGate(..., {assessmentEnabled:false})` → `canPay=true` / `showEntry=false`); assessment page entry hidden (unreachable during pause); a stray `40320` does not revive the entry; missing key / old backend treated as enabled (fail-closed).
  - Enabled (`PAYSCORE_ENFORCE=true` / capability true or missing): full, reduced and zero tiers all show the entry and disable payment until `credit_state == approved`; zero payscore new orders are not exempt.
- §8.3: no-assessment terminal state (`requires_assessment=false`) covers paused all tiers and enabled legacy non-payscore zero orders; no auto-create assessment in paused; HTTP 400 / `40002` `信用评测已停用` shows copy and a clickable back-to-order exit; payment deadline hint hidden when `requires_assessment=false` or approved; single rule in `frontend-mobile/src/utils/creditFlow.mjs::shouldShowPaymentDeadlineHint`.
- §8.4: paused both H5 and weapp skip the assessment page and hide the entry; enabled retains existing differences (weapp `wx.openBusinessView`; H5 pending v2/D6, outside WeChat falls back to normal payment with explanation).
- 不得出现旧 term（同 D1 列表，英文版无中文旧词；禁止 `credit_score`、旧端点路径）。

### D3 `docs/topics/wechat/wechat-payscore-deposit-waiver.md`

1. §5.4 表格 `backend/handlers/deposit_waiver.go` 行（line 135）：现状改为「零押金双证资格（#3163/#3171/#3827：`id_card_ready`（`face_verified=true` 优先或 `id_photo_front`/`id_photo_back` 非空）+ `face_verified=true` + `id_photo_other` 非空 + `id_photo_other_verified=true`；不合格 403/`40301` + `data.reasons`）；差额档仍需实名 + 第二证件已审核 + 2 位担保人；评测停用期（`PAYSCORE_ENFORCE=false`，默认）直接支付」；改造列改为「现行已落地：停用期隐藏评测入口/直接支付；启用期（`PAYSCORE_ENFORCE=true`）支付分通道恢复」。
2. §5.4 `backend/handlers/user_rental.go:274` 行（line 136）：现状改为「押金三态 `full/reduced/zero`；`deposit_waived` 仅兼容为 reduced、不再置 0；停用期下单 `credit_state=''` 直接支付；启用期可进两阶段评测」；改造列相应更新。
3. §5.4 `docs/spec/features.md` 行（line 139）：标注已由 #3173 同步（`PAYSCORE_ENFORCE` 停用期/启用期双期口径 + 零押金双证），不再写待补。
4. §8 方案对比表 B 行（line 187）：改为「B. 维持旧内部评估（历史方案，已废止） | 旧内部评估体系（不再使用；现行零押金采用双证资格） | 不采用；保留记录仅供追溯」；删除 `credit_score` 与 `内部信用分` 字样。
5. §10 实施状态（lines 211-215）：
   - 标题/状态标注「已落地（#3163/#3170/#3171/#3172/#3173）；现行默认评测停用期」；保留历史 D1–D9 并标注 D1 中「旧内部免押与支付分并列」已被 #3163 取代（现行 = 零押金双证 + 停用期直接支付）。
   - 新增现行开关口径行：`PAYSCORE_ENFORCE` 默认 false（未设置）= 停用期：`requires_assessment=false`、`POST /api/orders/:id/credit-assessment` 返回 HTTP 400 / `40002`「信用评测已停用」、支付闸门放行、`GET /api/config` 下发 `credit_assessment.enabled=false`；=true 启用期：full/reduced/zero 三档一致要求 `approved`（403/`40320`）；恢复启用条件：Owner/ops 置 `PAYSCORE_ENFORCE=true` 并完成 `PAYSCORE_SERVICE_ID` / `PAYSCORE_RISK_MAX_CENTS` 等配置。
   - `PAYSCORE_ENABLED` 默认 false（mock provider）保留；S0 商务前置行补「停用期下 `PAYSCORE_ENABLED=false` 不影响普通支付与零押金双证单」。
6. 全文件不得出现 `内部信用分`、`推荐信`、`credit_score`、`DEPOSIT_WAIVER_MIN_CREDIT`、`recommendation_letter`、旧端点路径 `/api/user/orders/...`。

### D4 `docs/ops/i18n-inventory.csv` + `docs/ops/i18n-inventory.md`

1. 仅修改 `docs/ops/i18n-inventory.csv` 4 条 manual 需求行（当前行 1647-1650，行号以基线为准）：在「备注」列保留 `人工需求：未实现` 前缀，追加 `；历史口径：#3163/#3173 现行（评测停用期直接支付 + 零押金双证）已废止原免押金/信用分文案，不再适用`。不修改「文案」列（保留历史原文），不手改任何 report 行。
2. 运行 `node scripts/i18n-inventory-build.mjs --self-test` 从当前源码确定性重建 `docs/ops/i18n-inventory.csv` 与 `docs/ops/i18n-inventory.md`（幂等、parity），预期输出 `BUILD: rows=3546 mobile=1669 pc=1863 manual=14`、`IDEMPOTENT: yes`、`RESULT: PASS`；禁止手改 md。
3. 运行 `node scripts/i18n-inventory-verify.mjs --parity --check-supplemental --check-md docs/ops/i18n-inventory.md`：`CHECK` / `PARITY diff=0` / `SUPPLEMENTAL lost=0` / `MD` 全 PASS、`RESULT: PASS`。
4. 预期 diff（Rev 2 已接受）：4 条 manual 行备注/描述变更 + report 行按当前源码机械重建（CSV 与 md 各约 3500+ 行变动，源于 baseline 生成物过期；report 行数 3466 → 3532，文件数 165 → 169）。不得手工编辑 report 行；若 build 非幂等、verify 任一检查 FAIL、或 manual/supplemental 行丢失 → 停止并按 `root_cause: plan_gap` 上报。仅当 diff 出现与生成器重建无关的手工改动（如 report 行被手改、生成器/校验器被改）时才判范围外。

### D5 `scripts/verify-3869.sh`

新增只读证据 runner（复用 `scripts/verify-lib.sh`），支持 `r1..r5`：
- 首行 `verify_lib_provenance 3869`，末行 `verify_lib_finish 3869`；`verify_lib_dirty` 排除 `docs/evidence/3869` 与 `tmp`；`node` 调用经 `heavy()`（`heavy-run.sh --scope host`）与 Node 22 探测（同 `scripts/verify-3553.sh` 模式）。
- `r1`：断言 `docs/en/api.md` 双证字段/40301 reasons/新端点/`PAYSCORE_ENFORCE`/`credit_assessment.enabled`/`40002`「信用评测已停用」/`40320`，旧 term 缺席。
- `r2`：断言 `docs/en/ui.md` 停用期隐藏入口+直接支付页、启用期三档一致、双证字段+reasons 文案、旧 term 缺席。
- `r3`：断言 topic 双证/停用期现行口径/历史标注、旧 term 缺席。
- `r4`：运行 build `--self-test` 与 verify（parity/supplemental/md），断言 CSV 4 行与 MD 4 行含 `历史口径` 与 `#3173`，`IDEMPOTENT: yes`、`PARITY diff=0`、`SUPPLEMENTAL lost=0`、`RESULT: PASS`；并断言 report 行已与当前源码同步（`report_rows` 等于 live 报告行数，即全量重建已发生，而非手改 manual-only）。
- `r5`：3 份文档全局旧 term 命中 0；3 份文档双证字段齐全；`docs/en/api.md` 端点检查：改动行号 ∩ UNKNOWN 行号 = 0，全文件 UNKNOWN ≤ `origin/develop` 基线（动态 `git show` 到 `tmp/` 后同脚本比较）；`git diff --name-only origin/develop` 无业务代码目录变更。
- 临时文件仅写 `tmp/`，结束 `trap` 清理。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|---|---|---|---|---|---|---|
| R1 `docs/en/api.md` 同步现行押金/评测口径 | `docs/en/api.md` | `bash scripts/verify-3869.sh r1` | 静态文本 | 文档 | `EN_API_DOUBLE_DOC=1`、`EN_API_CREDIT_FLOW=1`、`EN_API_OLD_TERM_ABSENT=1` | `docs/evidence/3869/R1-en-api.txt` |
| R2 `docs/en/ui.md` 停用期/启用期/双证文案 | `docs/en/ui.md` | `bash scripts/verify-3869.sh r2` | 静态文本 | 文档 | `EN_UI_PAUSED_HIDDEN=1`、`EN_UI_ENABLED_GATE=1`、`EN_UI_DOUBLE_DOC=1`、`EN_UI_OLD_TERM_ABSENT=1` | `docs/evidence/3869/R2-en-ui.txt` |
| R3 topic 现行口径标注与旧 term 清零 | `docs/topics/wechat/wechat-payscore-deposit-waiver.md` | `bash scripts/verify-3869.sh r3` | 静态文本 | 文档 | `TOPIC_DOUBLE_DOC=1`、`TOPIC_PAUSED_CURRENT=1`、`TOPIC_HISTORY_MARKED=1`、`TOPIC_OLD_TERM_ABSENT=1` | `docs/evidence/3869/R3-payscore-topic.txt` |
| R4 i18n 清单旧文案标注历史 + 全量确定性重建校验（Rev 2） | `docs/ops/i18n-inventory.csv`、`docs/ops/i18n-inventory.md` | `bash scripts/verify-3869.sh r4` | 静态文本 + 生成器校验 | 文档/脚本 | `INV_MANUAL_ROWS_MARKED=1`、`INV_MD_ROWS_MARKED=1`、`INV_PARITY_OK=1`、`INV_SUPPLEMENTAL_OK=1` | `docs/evidence/3869/R4-i18n-inventory.txt` |
| R5 全局旧 term 清零 + 端点检查 + 无业务代码改动 | 3 份文档 + `docs/en/api.md` 端点检查 + diff 路径 | `bash scripts/verify-3869.sh r5` | 静态扫描 + 端点检查 | 文档/脚本 | `GLOBAL_OLD_TERM_HITS=0`、`ENDPOINT_CHANGED_UNKNOWN=0`、`ENDPOINT_BASELINE_OK=1`、`BUSINESS_CODE_UNTOUCHED=1`、`DOUBLE_DOC_CONSISTENT=1` | `docs/evidence/3869/R5-global-endpoint.txt` |

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 修改后的 `docs/en/api.md` | `bash scripts/verify-3869.sh r1` | `docs/evidence/3869/R1-en-api.txt` | `EN_API_DOUBLE_DOC=1`、`EN_API_CREDIT_FLOW=1`、`EN_API_OLD_TERM_ABSENT=1` | 仍含 `DEPOSIT_WAIVER_MIN_CREDIT`/`recommendation_letter`/`credit_score`/旧端点路径，或缺双证字段/`credit_assessment.enabled`/`40002` 文案 → 对应 token 变 0 | `# build=` / `# commit=` / `# dirty=false` |
| G0-R2 | 修改后的 `docs/en/ui.md` | `bash scripts/verify-3869.sh r2` | `docs/evidence/3869/R2-en-ui.txt` | `EN_UI_PAUSED_HIDDEN=1`、`EN_UI_ENABLED_GATE=1`、`EN_UI_DOUBLE_DOC=1`、`EN_UI_OLD_TERM_ABSENT=1` | 停用期仍写展示入口或未写直接进支付页、启用期未写 full/reduced/zero 三档一致、缺双证字段或含旧 term → 对应 token 变 0 | 同上 |
| G0-R3 | 修改后的 `docs/topics/wechat/wechat-payscore-deposit-waiver.md` | `bash scripts/verify-3869.sh r3` | `docs/evidence/3869/R3-payscore-topic.txt` | `TOPIC_DOUBLE_DOC=1`、`TOPIC_PAUSED_CURRENT=1`、`TOPIC_HISTORY_MARKED=1`、`TOPIC_OLD_TERM_ABSENT=1` | 仍写 `内部信用分`/`推荐信`/`credit_score` 或未写 `PAYSCORE_ENFORCE=false` 停用期现行口径/历史标注 → 对应 token 变 0 | 同上 |
| G0-R4 | 修改后的 4 条 manual 行 + 重建产物 `docs/ops/i18n-inventory.{csv,md}`（Rev 2：允许并预期 report 行全量确定性重建） | `bash scripts/verify-3869.sh r4` | `docs/evidence/3869/R4-i18n-inventory.txt` | `INV_MANUAL_ROWS_MARKED=1`、`INV_MD_ROWS_MARKED=1`、`INV_PARITY_OK=1`、`INV_SUPPLEMENTAL_OK=1` | 4 条旧文案未加 `历史口径` 标注、md 被手改与 csv 不一致、report 行未与实时代码同步（parity diff>0）或 supplemental lost>0 → 对应 token 变 0 | 同上 |
| G0-R5 | 3 份目标文档 + `origin/develop` 版 `docs/en/api.md` 基线 + `scripts/api-endpoint-check.sh` + `git diff --name-only origin/develop` | `bash scripts/verify-3869.sh r5` | `docs/evidence/3869/R5-global-endpoint.txt` | `GLOBAL_OLD_TERM_HITS=0`、`ENDPOINT_CHANGED_UNKNOWN=0`、`ENDPOINT_BASELINE_OK=1`、`BUSINESS_CODE_UNTOUCHED=1`、`DOUBLE_DOC_CONSISTENT=1` | 任一目标文档残留旧 term、改动行出现 UNKNOWN/BAD_PREFIX、全文件 UNKNOWN 超基线或 diff 含 backend/frontend/database 路径 → 对应 token 变 0 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3869.sh r1 > docs/evidence/3869/R1-en-api.txt 2>&1` | `docs/evidence/3869/R1-en-api.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；`EN_API_DOUBLE_DOC=1`；`EN_API_CREDIT_FLOW=1`；`EN_API_OLD_TERM_ABSENT=1` | en/api 含双证 5 字段与 reasons、新端点与停用期/启用期口径、配置项，旧 term 清零 | 保留 `DEPOSIT_WAIVER_MIN_CREDIT` 或旧端点路径，或缺 `credit_assessment.enabled` → 对应 token 变 0 | dev |
| R2 | `bash scripts/verify-3869.sh r2 > docs/evidence/3869/R2-en-ui.txt 2>&1` | `docs/evidence/3869/R2-en-ui.txt` | exit 0；`EN_UI_PAUSED_HIDDEN=1`；`EN_UI_ENABLED_GATE=1`；`EN_UI_DOUBLE_DOC=1`；`EN_UI_OLD_TERM_ABSENT=1` | en/ui 写清停用期隐藏入口/直接支付页、启用期三档一致、零押金双证与 reasons 文案 | 停用期仍写展示入口或启用期仅写 reduced/zero → 对应 token 变 0 | dev |
| R3 | `bash scripts/verify-3869.sh r3 > docs/evidence/3869/R3-payscore-topic.txt 2>&1` | `docs/evidence/3869/R3-payscore-topic.txt` | exit 0；`TOPIC_DOUBLE_DOC=1`；`TOPIC_PAUSED_CURRENT=1`；`TOPIC_HISTORY_MARKED=1`；`TOPIC_OLD_TERM_ABSENT=1` | topic 的 §5.4/§8/§10 按现行口径与历史标注改写，旧 term 清零 | 仍含 `内部信用分`/`推荐信`/`credit_score` 或旧端点路径 → 对应 token 变 0 | dev |
| R4 | `bash scripts/verify-3869.sh r4 > docs/evidence/3869/R4-i18n-inventory.txt 2>&1` | `docs/evidence/3869/R4-i18n-inventory.txt` | exit 0；`INV_MANUAL_ROWS_MARKED=1`；`INV_MD_ROWS_MARKED=1`；`INV_PARITY_OK=1`；`INV_SUPPLEMENTAL_OK=1` | CSV 4 条 manual 行与 MD 4 行均含 `历史口径` 与 `#3173`；build `--self-test` `IDEMPOTENT: yes`（report 行全量确定性重建，`BUILD: rows=3546 mobile=1669 pc=1863 manual=14`）；verify `PARITY diff=0`、`SUPPLEMENTAL lost=0`、`RESULT: PASS` | 任一行缺历史标注、手改 md 或 report 行导致 parity diff>0 或 supplemental lost>0 → 对应 token 变 0 | dev |
| R5 | `bash scripts/verify-3869.sh r5 > docs/evidence/3869/R5-global-endpoint.txt 2>&1` | `docs/evidence/3869/R5-global-endpoint.txt` | exit 0；`GLOBAL_OLD_TERM_HITS=0`；`ENDPOINT_CHANGED_UNKNOWN=0`；`ENDPOINT_BASELINE_OK=1`；`BUSINESS_CODE_UNTOUCHED=1`；`DOUBLE_DOC_CONSISTENT=1` | 3 份文档旧 term 命中 0 且双证字段一致；en/api 改动区间 0 UNKNOWN 且全文件 UNKNOWN ≤ 基线；无业务代码路径变更 | 任一旧 term 残留或改动区间 UNKNOWN>0 或全文件 UNKNOWN 超基线或出现业务代码改动 → 对应 token 变 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | static | 文档文本静态断言（grep/awk），无 UI/代码运行 |
| R2 | static | 同上 |
| R3 | static | 同上 |
| R4 | static | 文档文本断言 + `scripts/i18n-inventory-build.mjs --self-test` / `verify.mjs --parity --check-supplemental --check-md`（只读/幂等重建生成物） |
| R5 | static | 静态扫描 + `scripts/api-endpoint-check.sh --check`（只读）+ `git diff --name-only` |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3869/R1-en-api.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3869/R2-en-ui.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3869/R3-payscore-topic.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3869/R4-i18n-inventory.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3869/R5-global-endpoint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对（只读） |
|---|---|---|
| 停用期/启用期与评测端点契约 | `backend/services/wechatpay/config.go:40-52`、`backend/services/payscore_gate.go:41-70`、`backend/handlers/payscore_handler.go:95-135`、`docs/spec/api/api.md` §15.2/§15.3 | `CreditAssessmentEnabled()` = `PayscoreEnforceEnabled()`；停用期 `400/40002`「信用评测已停用」；三档一致闸门 `40320`；`credit_assessment.enabled` |
| 零押金双证与 reasons | `backend/handlers/deposit_waiver.go:29-135`、`docs/spec/api/api.md` §6.3b | `id_card_ready` + `face_verified` + `id_photo_other` + `id_photo_other_verified`；reasons 6 项 + `load_failed`；40301/40310/40313/40002 |
| UI 双期口径 | `docs/spec/ui/ui.md` §八、`docs/evidence/3173/plan.md` D3 | 停用期无入口/直接支付/不拦截/fail-closed；启用期三档一致；零押金双证文案 |
| 目标文档现状 | `docs/en/api.md:215`、`:518-527`；`docs/en/ui.md:530-536`；`docs/topics/wechat/wechat-payscore-deposit-waiver.md:135-139`、`:187`、`:211-215`；`docs/ops/i18n-inventory.csv:1647-1650`；`docs/ops/i18n-inventory.md:4005-4008` | 见 §0 现状核对表 |
| i18n 清单为生成物 | `scripts/i18n-inventory-build.mjs:268-270,455-475`、`scripts/i18n-inventory-verify.mjs` | 人工行从 CSV 读取后重建 md/csv；md 禁止手改；必须通过 parity/supplemental/md 校验 |
| 端点检查基线 | `bash scripts/api-endpoint-check.sh --check docs/en/api.md` | `OK=52 UNKNOWN=23 TOTAL=75`（line 215 `BAD_PREFIX`、line 524 两条 UNKNOWN）；改动区间 0 UNKNOWN + 全文件 ≤ 基线 |

**差异核对与损坏输入拒绝**

- 文档必须描述已实现行为（#3163/#3170/#3171/#3172/#3173 已合入 `origin/develop`）；不得按 Issue 正文早期行号写入旧口径；不得修改业务代码。
- 零押金双证字段名逐字统一：`id_card_ready`、`id_photo_front`、`id_photo_back`、`face_verified`、`id_photo_other`、`id_photo_other_verified`；禁止旧 term（`DEPOSIT_WAIVER_MIN_CREDIT`、`recommendation_letter`、`credit_score`、`credit_below_threshold`、旧端点 `/api/user/orders/...`、`内部信用分`、`推荐信`）在 3 份目标文档出现；`student/teacher/work/other` 仅可作为第二证件类型标签。
- i18n 清单为生成物：必须修改 CSV 人工行后运行 build 重建，不得直接手改 md 或 report 行；Rev 2 已接受 report 行全量确定性重建（baseline 过期，3466 → 3532），仅当生成器非幂等、verify FAIL、manual/supplemental 丢失或出现手工改动时才停止并按 `root_cause: plan_gap` 上报。
- 端点引用只用真实注册的 `METHOD /api/path`（`POST /api/orders/:id/credit-assessment`、`GET /api/orders/:id/credit-status`、`GET /api/user/deposit-waiver/eligibility`、`GET /api/config`、`POST /api/upload`）。

**工具预检（light 边界）**

- `/analyze` 只读工具：`gh`、`git grep/show/log/status/diff`、`sed`、`awk`、`grep`、`select-checks.sh`、`plan-lint.sh`、`scripts/api-endpoint-check.sh --check`（只读）。
- `/work` 阶段：`scripts/verify-3869.sh r1..r5` 为 shell + `api-endpoint-check.sh` + 生成器 `node scripts/i18n-inventory-build.mjs --self-test` / `verify.mjs`（经 `heavy()`/Node 22，仅 `docs/ops/i18n-inventory.*` 幂等重建，不触碰业务代码）；证据由 `/work` 在 fix commit 后生成。
- 工具盲区：静态 grep 断言只证明文档文本包含/不包含指定口径，不证明渲染效果；本单无 UI/代码行为变更，无渲染证据需求（行为证据已在 #3170/#3171/#3172 验证）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 只同步英文镜像与主题/运维文档，不改中文核心文档（已由 #3173 完成） | Architect | Issue followup 明确范围为 `docs/en/api.md` / `docs/en/ui.md` / topic / `docs/ops/i18n-inventory.*`；`docs/spec/*` 已是现行口径 | 若发现中文核心文档残留旧口径 → 另立 follow-up，不在本单改 |
| D2 验收口径「改动区间 0 UNKNOWN + 全文件 UNKNOWN ≤ 基线」沿用 #3173 先例（全文件清零另立 Issue） | Architect | 基线实测 `UNKNOWN=23`，清零会触碰大量无关既有章节 | 若 Owner 要求全文件清零 → 计划重写为大规模端点文档修复（超本单范围） |
| D3 i18n 清单必须通过生成器重建（不手改 md 或 report 行），仅给 4 条 manual 旧文案行追加 `历史口径` 标注，不删除历史原文 | Architect | `scripts/i18n-inventory-build.mjs` 禁止手改 md，verify 校验 parity/supplemental/md；`人工需求：未实现` 前缀保留避免 supplemental 计数偏移 | 若必须删旧文案原文 → 属产品文案清理另立 Issue（会改变人工行语义） |
| D4 旧 term 清零扫描范围为 3 份目标文档（en/api、en/ui、topic）；i18n 清单保留历史原文+标注，不纳入旧 term 清零扫描 | Architect | i18n 清单是历史文案清单/人工备注，要求「旧文案标注历史」而非删除原文 | 若要求 i18n 清单也清零 → 与 Issue「标注历史」矛盾，按 plan_gap 回 Architect |
| D5 `docs/topics` §5.4 的 `user_rental.go:274` 行同步改写（虽 Issue evidence 未逐行列出） | Architect | 同一段落内 `deposit_waived=true 直接押金置 0` 与现行三档/双证矛盾，属「旧口径清零」必要配套 | 若排除该行 → 文档仍自相矛盾，审计会判旧口径残留 |
| D6 `WARN:CHECK_UNKNOWN_TAG documentation` / `followup:acceptance` 与 `WARN:CHECK_CAP` 截断模块已登记（见计划头）；不改 selector | Architect | 沿用 #3259/#3263 先例 | — |
| D7（Rev 2，D4 plan_gap 裁定）接受 `docs/ops/i18n-inventory.{csv,md}` 的 report 行全量确定性重建（方案 B），不拆独立 follow-up | Architect | baseline 生成物已过期（3466 vs live 3532，parity 本就失败）；Issue 验收/R4 要求 `PARITY diff=0` 且 md 禁止手改，方案 A（只改 4 条 manual 行）无法保持生成物契约。重建仅由 `scripts/i18n-inventory-build.mjs --self-test` 产生，受 `IDEMPOTENT: yes`、`PARITY diff=0`、`SUPPLEMENTAL lost=0`、`MD` 校验约束 | 若审计认为全量 report 行 diff 不应进入本单 → 需 abort 并另立「i18n inventory 重建」Issue + 修订 R4 去掉 parity 要求（与「禁止手改 md」冲突，需 Architect 重新设计） |

## Out of Scope

- 任何业务代码/测试改动（`backend/`、`frontend-pc/`、`frontend-mobile/`、`database/`）；
- 中文核心文档（`docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/spec/features.md`）——已由 #3173 同步；
- 全文件清理 `docs/en/api.md` 既有其余 21 条 UNKNOWN/裸路径（属 #2776 报告口径，另立 Issue）；
- 手工修改 `docs/ops/i18n-inventory.*` 的 report 行（report 行只允许由 `scripts/i18n-inventory-build.mjs` 从当前源码确定性重建，Rev 2 已接受重建结果）、删除历史人工原文（`文案` 列保留原文）；修改生成器/校验器本身；
- 真实设备/预生产环境文档渲染验证（纯文档静态验收）；
- 修改 `scripts/api-endpoint-check.sh` 或验收工具规则。

### Workload

- Size: M
- Basis: 5 份文档（4 个文件 + i18n md/csv 生成物；Rev 2 含生成器对过期 report 行的确定性全量重建，约 3500+ 行机械 diff）+ 1 个只读证据脚本（5 行断言/生成器校验）+ 5 份证据产物；无代码/迁移/外部依赖
- Confidence: high

### Files（变更文件清单）

- `docs/en/api.md`
- `docs/en/ui.md`
- `docs/topics/wechat/wechat-payscore-deposit-waiver.md`
- `docs/ops/i18n-inventory.csv`
- `docs/ops/i18n-inventory.md`
- `scripts/verify-3869.sh`
- `docs/evidence/3869/plan.md`
- `docs/evidence/3869/R1-en-api.txt`
- `docs/evidence/3869/R2-en-ui.txt`
- `docs/evidence/3869/R3-payscore-topic.txt`
- `docs/evidence/3869/R4-i18n-inventory.txt`
- `docs/evidence/3869/R5-global-endpoint.txt`
- `docs/evidence/3869/evidence.json`
- `docs/evidence/3869/pre-ready-3869.json`

*Model: DeepSeek V4.1 Flash 1214*



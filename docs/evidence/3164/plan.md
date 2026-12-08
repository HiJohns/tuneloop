## Accepted Plan (Rev 3)

Issue: #3164 — [Task] 协议能力基座：模板管理 + 订单下载 + 担保人签署件上传 + 审核 + 未签禁止支付/发货
Checks-Index: v1

Tags: feature, code:go, code:js, db-migration, api-contract, doc, role-multi

### Rev 3 变更（补计划，来源：Investigation Packet 2026-12-08T05:10Z，root_cause: plan_gap）

> Round 1 审计 REJECT（6 条 Bug：2 High / 2 Medium / 2 Low）逐条复核成立，最小正确解越过冻结的
> `## Verification Matrix` / `### Evidence Contract` / `### Files` 边界（新增第 11 个端点、R9 行、
> 4 条既有行的 token/负例、端点计数），故由 Architect 出 Rev 3。**本 Rev 不改设计口径，只补验收面与
> 修复口径**；实现主体已在 `origin/issue-3164`（fix commit `df2b39963a13aa0dd681dc915f88a8c88d2b2a8a`）。

| # | 变更 | 依据 |
|---|------|------|
| 1 | **Δ1 新增第 11 个端点**：`GET` + 路径 `/api/orders/:id/agreement/signed`（承租人本人 / 本租户员工，经 `MediaStorage.Read` 回字节），新增矩阵行 R9 与合同行 R9、产物 `docs/evidence/3164/R9-signed-download.txt`；同时**删除**顾客载荷与待审队列里的 `signed_file_url`（改 `has_signed_file` + `signed_file_name`，不下发任何存储路径） | 审计 Bug 1（High）：`agreementSignedURL` 直接拼 `/uploads/media/<storage_key>`，而 `backend/main.go:1384` / `:1412` 的 `Static("/uploads", ...)` 无鉴权中间件 → 合规材料可无鉴权裸读；同单模板/实例下载已走 `MediaStorage.Read`，唯签署件绕开 |
| 2 | **Δ2 既有行追加 token 与负例**（行 ID 不变，避免行 ID 非 ASCII 引起工具链歧义）：R5 加 `R5_SIGNED_VIA_API=1` / `R5_SIGNED_PUBLIC_URL=0`；R6 加 `R6_WEAPP_PICKER_ALBUM=1` / `R6_WEAPP_PICKER_CAMERA=1` / `R6_ESLINT_ERRORS=0`；R4 加 `R4_DB_ERROR_FAIL_CLOSED=1`；R2 加 `R2_MISSING_TRUTH_ERRORS=1`；R7 `R7_API_TOTAL=10` → `R7_API_TOTAL=11` | 审计 Bug 2（weapp 取图来源不可达）、Bug 3（渲染取真值静默吞错）、Bug 4（门禁 fail-open）、Bug 5（R5 断言不可证伪）、审计「下一轮必须补的矩阵行/证据」表 |
| 3 | **Δ3 修复项 Bug 1–6 在同批实现**：见下方「Rev 3 修复项清单」；Bug 6（Work Summary 残留占位与不准确陈述）属交付描述修正，在下一轮 Work Summary 中清理 | 审计 `### Bugs` 与 Packet `Δ3` |
| 4 | **Δ4 `### Files` 落点**：R9 与 Bug 1–5 的落点均在既有清单内，**唯一新增路径**是 R6 新增的 weapp 取图 spec `frontend-mobile/scripts/page-smoke/agreement-picker-3164.test.jsx`（理由：`env.isMiniProgram` 在 `src/platform/browser.js:255` 于模块加载时求值，weapp 分支必须在**独立 spec 文件**里先设 `window.__wxjs_environment` 再动态 import，同文件内已被 H5 用例污染） | Packet Δ4 + 实读 `frontend-mobile/src/platform/browser.js:255`、`frontend-mobile/vitest.config.js` 的 `include` |
| 5 | 端点计数与文档口径同步：B5 端点表、B8、`## Core Update`、`docs/spec/api/api.md`、`docs/evidence/3164/api-endpoints.txt` 的「10 个端点」→「11 个端点」 | 审计「独立重跑」段（`OK=10` / `UNKNOWN=0` / 总数 10）与 Packet Δ1 |
| 6 | 证据必须**全部重生成**（R1–R9）。Rev 3 计划 hash 变化 → `/work` 按 `plan-source.sh --fresh` 的 `REFRESH:` 刷新 `docs/evidence/3164/plan.md`，禁止沿用 Rev 2 证据 | 证据 post-fix 原则（`prompts/checks/verification-matrix.md` §2 硬规则 4） |

#### Rev 3 修复项清单（Bug → 落地改动 → 对应行）

| Bug | 根因（审计认定） | 落地改动 | 行 |
|-----|------------------|----------|----|
| 1 High 签署件无鉴权裸读 | 缺「签署件鉴权下载」端点，且载荷下发 `/uploads/media/<key>` | 新增端点 11（`loadAgreementOrder` 同款归属校验 + `MediaStorage.Read` + `writeAgreementDownload`）；`agreementStatePayload`（`agreement.go:553`）与待审队列（`:957`）删除 `signed_file_url`，改 `has_signed_file`；`agreementSignedURL` 删除（`agreementSignedDisplayName` 保留）；PC 预览改 `agreementApi.downloadSigned(orderId)` + `fetchBlob` | R9、R5 |
| 2 High weapp 取图来源不可达 | weapp 分支只用 `Taro.chooseMessageFile`（只列会话文件） | weapp 分支拆两入口：图像 → `Taro.chooseImage({count:1, sizeType:['compressed','original'], sourceType:['album','camera']})`；PDF → 保留 `Taro.chooseMessageFile`。H5 分支不变（`input[type=file]` 接受 pdf/jpeg/png） | R6 |
| 3 Medium 渲染取真值静默吞错 | `agreementValuesForOrder`（`agreement.go:809`）四段查询不检查 `Error`，恒返回 `nil` | 承租人 / 乐器 / 租户为**必需真值**：查询失败 → 返回 error（`ensureAgreementInstance` 映射 `500` + 可读文案），**不落库、不写 `instance_sha256`**；担保人查询失败 → `log.Printf` 后按空集合渲染 `（无）`（可选真值，显式记录） | R2 |
| 4 Medium 门禁 fail-open | `AgreementRequirementFor`（`agreement_gate.go:56-58`）把任何 DB 错误折叠成「无模板」 | 签名改为 `AgreementRequirementFor(db, order) (*models.AgreementTemplate, bool, error)`：`gorm.ErrRecordNotFound` → `(nil,false,nil)`；其它错误 → `(nil,false,err)`。`AgreementStatusFor` / `AgreementGateError` 同步返回 error；三个门禁入口（`order.go:835`、`wechatpay_prepay.go:159`、`warehouse.go:207`）在 error 时 `500` 且**不写任何状态**；`CalculatePayment`（`payment_calculate.go:114`）同样 `500`，不回显猜测态 | R4 |
| 5 Low R5 断言不可证伪 | `agreementAdminWiring-3164.test.mjs:44` 用 `signed_file_url` 命中 且 `fetchBlob` 或 `downloadInstance` 命中的组合，Bug 1 的实现同样为绿 | 断言拆两条独立可证伪项：`signedViaApi` = 页面出现 `agreementApi.downloadSigned(` 且 `api.js` 的 `downloadSigned` 用 `fetchBlob`；`signedNoPublicUrl` = 页面与 `api.js` 两文件对 `signed_file_url` 与 `/uploads/` 两个模式 的命中数必须为 0；并纳入 `R5_NAIVE_RED` 注入判红 | R5 |
| 6 Low Work Summary 残留占位 | 交付摘要含渲染器占位结论块，且声称「逐字一致」但反引号已被剥离 | 下一轮 Work Summary 清除占位块；`evidence.json` 与计划合同的差异如实描述（不再声称逐字一致） | 全部（交付描述） |

#### Rev 3 被翻转 / 需同步改写的既有断言（AGENTS.md §语义变更）

| 文件:行 | 旧断言 | 新断言 | 理由 |
|---------|--------|--------|------|
| `frontend-pc/tests/agreementAdminWiring-3164.test.mjs:44` | `preview` = `signed_file_url` 命中 且 `fetchBlob` 或 `downloadInstance` 命中 | `signedViaApi`（匹配 `agreementApi.downloadSigned(`）（页面）+ `downloadSigned` 用 `fetchBlob`（api.js）；`signedNoPublicUrl: 命中数=0` | 旧断言对 Bug 1 恒绿（不可证伪），必须替换而非叠加 |
| `backend/handlers/agreement_3164_test.go:634` | `required, _ := AgreementStatusFor(f.db, &cancelled)`（2 返回值） | `required, status, err := AgreementStatusFor(...)`（3 返回值，新增 error） | 门禁 fail-closed 需要 error 通道（Bug 4） |
| `backend/handlers/agreement.go:306` / `:362` / `:697` / `:756`（`AgreementRequirementFor` 调用点） | `if template, ok := ...; ok {...}`（2 返回值） | `template, ok, err := ...`；`err != nil` → 显式失败分支 | 同上 |
| `frontend-mobile/src/pages/AgreementSign.jsx:103` | weapp 分支仅 `chooseMessageFile`（相册/拍照不可达） | weapp 分支拆「拍照/相册」+「会话文件（PDF）」两入口；`data-testid="agreement-sign-choose"` 语义改为图像入口（**保留原 testid**，避免翻转 R6 既有断言），新增 `agreement-sign-choose-pdf` | Bug 2；保留原 testid 使 Rev 2 的 `R6_SIGN_PAGE` 断言继续有效 |
| `backend/handlers/agreement.go:553` / `:957`（载荷） | `signed_file_url`（公开静态路径） | `has_signed_file`（bool）+ 保留 `signed_file_name` / `signed_sha256` | Bug 1：不下发存储路径 |

### Rev 2 变更（历史记录，来源：Investigation Packet 2026-12-07T22:16Z，root_cause: plan_gap）

本 Rev 只补计划缺口，不改设计口径；实现主体已在 `origin/issue-3164`（fix commit `e6dc6e4d26235ee171220dde705e5a5108b53a34`）。

| # | 变更 | 依据 |
|---|------|------|
| 1 | `### Files` 补登 Packet 列出的 9 个路径（`backend/handlers/payment_calculate.go`、`backend/services/media_storage.go`、`oss_storage.go`、`dual_storage.go`、`dual_storage_test.go`、`backend/handlers/media_oss_backfill_test.go`、`frontend-pc/src/services/api.js`、`frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts`、`docs/evidence/3164/claim-base.json`），逐条给出「为何是验收必需 + 对应矩阵行」 | pre-ready P6 changed files not declared；本 Rev §2 逐条核对 |
| 2 | Packet D1 取 **方案 A（本单补齐 weapp 对等）**，并把对等面从「支付页」扩大到 **两个 weapp 独立副本**：`pages-weapp/order-detail/OrderDetail.jsx`（协议卡片/下载/上传入口）与 `pages-weapp/payment/Payment.jsx`（`40330` 页内对话框）；两者进 `### Files`，R6 增 weapp 用例与 token | 见新增现状事实 15/16：weapp 订单详情与支付页都是**独立副本**，`pages/OrderDetail.jsx` 的协议卡片与 `pages/Payment.jsx` 的 `40330` 对话框在 weapp 端**不可达**；`docs/cases/lease.md:1038` 要求 weapp 独立副本与共享版行为一致；AGENTS.md「核心流程可达性审计」：支付流程任一应做操作在目标端无可见可点控件 → REJECT |
| 3 | 方案 A 不产生新的 H5↔weapp 差异，故**不新增** `docs/cases/h5-weapp-differences.md` 条目（该文档登记的是「可接受差异」；本单走完全对等） | 见 Out of Scope 末条 |
| 4 | R6 合同 token 由 8 个扩为 10 个（新增 `R6_WEAPP_CUSTOMER_CARD`、`R6_WEAPP_40330_DIALOG`），并同步 G0 负例 | 合同 token 唯一源仍为本计划 `### Evidence Contract`（#3046） |
| 5 | Workload Basis 重算（新增 11 个路径：Packet 9 个 + weapp 双副本 2 个），Size 仍为 `L` | 见 `### Workload` |

> 本 Rev 变更会让 `docs/evidence/3164/plan.md` 快照 hash 变化 → `/work` 必须按 `plan-source.sh --fresh` 的 `REFRESH:` 提示刷新快照，并**重新生成全部证据**（R1–R8），禁止沿用旧证据。

#### Rev 2 补登文件逐条理由（为什么是验收必需 + 对应矩阵行）

| # | 文件 | 为什么是验收必需 | 对应行 |
|---|------|------------------|--------|
| 1 | `backend/handlers/payment_calculate.go` | B5 要求 `CalculatePayment` 响应回显 `agreement_required`/`agreement_status`/`agreement_can_pay`（`payment_calculate.go:118-120`）；不改则支付页引导字段不存在 | R4、R6 |
| 2 | `backend/services/media_storage.go` | `MediaStorage` 原无读取能力，新增 `Read`（接口 + `LocalStorage`），否则下载端点只能暴露存储 URL | R2、R6 |
| 3 | `backend/services/oss_storage.go` | `STORAGE_MODE=oss/dual` 下 `Read` 必须走 `GetObject`，否则该模式下载 500 | R2 |
| 4 | `backend/services/dual_storage.go` | `DualStorage.Read` 委托 primary（OSS），保持双写/双读语义一致 | R2 |
| 5 | `backend/services/dual_storage_test.go` | 接口新增方法后 `fakeBackend` 必须实现 `Read`，否则 `go vet ./...` / 包测试编译失败 | R2（编译） |
| 6 | `backend/handlers/media_oss_backfill_test.go` | 同上：`fakeMediaStorage` 必须实现 `Read` | R2、R4（编译） |
| 7 | `frontend-pc/src/services/api.js` | B6 两页通过 `agreementApi` 调用 9 个端点（`api.js:462-472`），仓库约定端点集中在 services 层（`fetchBlob` 自带鉴权） | R5 |
| 8 | `frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts` | Taro 页面标题必须在 `pages-weapp/<page>/index.config.ts` 声明（#1511），缺则继承全局标题「TuneLoop」 | R6 |
| 9 | `docs/evidence/3164/claim-base.json` | `scripts/claim-base.sh record` 产物，P22 取 `base_sha`；既有 Issue 均随证据入库 | R8 |
| 10 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` | **Rev 2 新增**：weapp 订单详情独立副本，协议卡片/下载/上传入口在此才可达（现状事实 15） | R6 |
| 11 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx` | **Rev 2 新增**：weapp 支付页独立副本，`40330` 页内对话框（现状事实 16）；否则 weapp 顾客被门禁拦住却无「去签署」入口 | R6 |

### 0. 范围裁定（Architect）

Issue 正文已把本单定义为**基座**（差额档整合另立 Issue 依赖本单），因此本计划交付**完整基座**（数据模型 + 模板管理 + 实例下载 + 签署件上传 + 审核 + 门禁 + 四份核心文档），不拆子 Issue，改为**四阶段顺序 gate**（#workflow-fix：「≥2 个独立工作流时拆分或设置分阶段 gate」）：

| 阶段 | 交付面 | 对应矩阵行 | 完成判据 |
|------|--------|-----------|----------|
| P1 后端基座 | 模型/迁移/渲染/接口/门禁 | R1–R4 | 一次性 PG 测试库上 4 条合同行 PASS |
| P2 PC 后台 | 模板管理 + 审核 | R5 | `node --test` 接线断言 + eslint + `vite build` |
| P3 移动端 | 订单下载 + 上传 + 40330 引导（H5 共享页 **+ 两个 weapp 独立副本对等**） | R6 | page-smoke（render）PASS（H5 与 weapp 各一组）+ weapp 原生标签探针 0 命中 |
| P4 文档 | api.md / ui.md / features.md / cases/lease.md | R7 | 端点登记核对 `UNKNOWN=0`、四份文档断言 |

**若 Owner 要求拆分**：按 P1 / P2+P3 / P4 拆三单时，本单降级为父任务并要求 `holdon.sh hold --self-block --require-done --deps <子单>`；本计划的矩阵行与合同行可整行下沉（不重写）。此为审批期可改判项（见 Decision Lock D9），默认按上表四阶段单 Issue 交付。

### 1. 现状核对（代码为据）

| # | 事实 | 依据 |
|---|------|------|
| 1 | 系统**没有**任何「协议模板/签署件」模型或表：`grep -rni "agreement" backend/models` 无业务命中 | `backend/models/` 目录（无 agreement 文件） |
| 2 | 现有 `ElectronicContract` 是**支付后生成的电子合同**（`contract_url` + `contract_number`），由 `user_rental.go` 写入/查询；与「模板 → 签字 → 扫描件 → 审核」不是同一业务 | `backend/models/models.go:955`、`backend/handlers/user_rental.go:950`、`:1394`、`:1443-1500`、`docs/spec/ui/ui.md:1480` §2.15 |
| 3 | 支付入口共 3 处：`PayOrder` / `PrepayOrder` / `CalculatePayment`；档位在支付页决定（`resolvePaymentDepositTier`），因此门禁必须放在**档位落定之后** | `backend/handlers/order.go:754`、`:1871`；`backend/handlers/wechatpay_prepay.go:55`；`backend/handlers/payment_calculate.go:40` |
| 4 | 发货入口 `UpdateShipping` 已有「买家核身」门禁（先例：门禁在写状态之前） | `backend/handlers/warehouse.go:168`、`:188-203` |
| 5 | 业务码占用：`40310`=下单身份（`identity_gate.go:14`）、`40320`=支付分档位（`credit_gate.go:45`）；Issue 建议的 `40320` **已被占用**，全仓无 `40330` → 本单用 `40330` | `backend/handlers/identity_gate.go:14`、`backend/handlers/credit_gate.go:45`、`grep -rn 40330 backend frontend-pc/src frontend-mobile/src` 无命中 |
| 6 | 存储与媒体登记链已具备：`MediaStorage`（本地/OSS 抽象）+ `MediaRegistry`（`media_assets`）；`/uploads` 由 PC/mobile 路由静态暴露 | `backend/services/media_storage.go:192`、`backend/services/media_registry.go:36`、`backend/main.go:1359`、`:1387` |
| 7 | 媒体 GC 只豁免 `face_capture`；**协议件属合规留存**，必须同列豁免，否则重复上传后的旧件 30 天后被删 | `backend/services/media_cleanup.go:140-146` |
| 8 | 仓内 PDF 生成走 core font（`SetFont("Arial")`），中文不可靠；`go.mod` 无 PDF 解析/填表库 → 模板填充**不走 PDF** | `backend/internal/service/pdf.go:21`、`backend/go.mod:12,17` |
| 9 | PC 无渲染测试运行器（`package.json` 仅 `dev`/`build`/`lint`），PC 测试以 `node --test frontend-pc/tests/*.test.mjs`（源码接线断言）运行；`fetchBlob` 已导出可复用 | `frontend-pc/package.json`、`frontend-pc/tests/staffOrderGateWiring-2998.test.mjs:4`、`frontend-pc/src/services/api.js:227` |
| 10 | 移动端已有 vitest + `@testing-library/react` 的 page-smoke（覆盖 H5 与 weapp 的 order-detail），可作 UI render 证据 | `frontend-mobile/vitest.config.js`、`docs/ops/page-smoke.md:16-27` |
| 11 | `40320` 的既有前端范式是**页内状态**（`creditBlocked`），不是全局跳转（#3004 口径） | `frontend-mobile/src/pages/Payment.jsx:70-71` |
| 12 | weapp 打开文件范式：`Taro.downloadFile` + `Taro.openDocument` | `frontend-mobile/src/pages/MessageDetail.jsx:211-223` |
| 13 | 新增模型/迁移必须同时登记：AutoMigrate 清单、`modelsToValidate`、`defaultMigrationArtifacts`、测试库 `allTables` | `backend/database/db.go:419`、`:675`、`:700-760`、`backend/handlers/testfixtures/db.go:20` |
| 14 | `cus_perm` 位 0–31 **已分配满**（新位需 IAM 侧扩位，跨仓）→ 模板管理复用平台配置位 `banner:manage`（仅 `namespace_admin`/`sys_admin` 持有） | `backend/services/permission_registry.go:92-124`、`backend/services/role_templates.go:19`、`:25` |
| 15 | **weapp 订单详情是独立副本**：`pages-weapp/order-detail/index.tsx` 引 `./OrderDetail`（1136 行），与共享 `pages/OrderDetail.jsx`（1216 行）并行分叉；协议卡片只落在共享版 → weapp 顾客看不到「下载协议/上传签字件」，员工看不到下载入口（Rev 1 计划缺口） | `frontend-mobile/src/pages-weapp/order-detail/index.tsx:2`、`docs/topics/h5-weapp-parity.md:68`、`docs/cases/lease.md:1038` |
| 16 | **weapp 支付页同为独立副本**（`pages-weapp/payment/Payment.jsx` 972 行，`pages/Payment.jsx` 653 行），且 `40320` 已有页内 gate 范式（`creditBlocked`）可对齐；`grep -n 40330 pages-weapp/payment/Payment.jsx` 无命中 → weapp 未签协议时只弹通用「支付失败」，无「去签署」入口 | `frontend-mobile/src/pages-weapp/payment/Payment.jsx:82`、`:139`、`:187`、`:221`、`:743` |
| 17 | `MediaStorage` 原接口只有 Upload/GetURL/Stat/List，**无读取能力**；实例/签署件下载必须经 `Read`（LocalStorage 读盘、OSS `GetObject`、Dual 委托 primary），否则只能暴露存储 URL | `backend/services/media_storage.go:32`、`:149`；`backend/services/oss_storage.go:231`；`backend/services/dual_storage.go:140` |
| 18 | 门禁回显字段落在 `payment_calculate.go` 的 `resp.Details`（`agreement_required`/`agreement_status`/`agreement_can_pay`），支付页引导读取它在 `pages/Payment.jsx` / `pages-weapp/payment/Payment.jsx` 两端 | `backend/handlers/payment_calculate.go:118-120` |
| 19 | 仓库既有约定：PC 端点集中在 `frontend-pc/src/services/api.js` 以模块暴露（`agreementApi` 现有 9 个方法；Rev 3 增第 10 个 `downloadSigned`，签署件上传仍在移动端）；页面内直写 `fetch` 会破坏 `fetchBlob` 鉴权与跨页复用 | `frontend-pc/src/services/api.js:462-472` |
| 20 | Taro 页面标题必须在 `pages-weapp/<page>/index.config.ts` 声明（`pages/` 下的配置不影响 weapp，#1511），缺它新页面继承全局标题「TuneLoop」 | `frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts` |
| 21 | `claim-base.json` 是 `scripts/claim-base.sh record` 的产物，P22 取 `base_sha` 用；本仓既有 Issue 均把 `docs/evidence/<N>/claim-base.json` 随证据入库 | `docs/evidence/*/claim-base.json`（既有大量存量） |
| 22 | **Rev 3**：签署件读取绕开鉴权——`agreementSignedURL` 返回 `/uploads/media/<key>`，而 `/uploads` 是**无鉴权静态路由**；顾客载荷与员工待审队列都下发该字段 | `backend/handlers/agreement.go:553`、`:957`、`:969-973`；`backend/main.go:1384`、`:1412`；`frontend-pc/src/pages/admin/agreement/AgreementReview.jsx:47-60`（`fetch(row.signed_file_url)`） |
| 23 | **Rev 3**：`MediaStorage` 已有可复用的鉴权读路径（`Read(ctx, key)`），模板/实例下载在用、签署件未用 | `backend/services/media_storage.go:32`、`:149`；`backend/handlers/agreement.go:268`、`:740`、`:763` |
| 24 | **Rev 3**：weapp 分支只用 `Taro.chooseMessageFile`（微信**会话文件**），相册/拍照不入列；仓内既有范式是 `chooseImage`/`chooseMedia` | `frontend-mobile/src/pages/AgreementSign.jsx:101-115`（`:103`）；`frontend-mobile/scripts/page-smoke/taro-stub.js:46-47`（stub 只有 `chooseImage`/`chooseMedia`） |
| 25 | **Rev 3**：实例渲染取真值四段查询均不检查 `Error`，函数恒返回 `nil`；门禁要求查询把一切 DB 错误折叠成「无模板」 | `backend/handlers/agreement.go:809-839`；`backend/handlers/agreement_gate.go:56-58`、`:63-75` |
| 26 | **Rev 3**：`env.isMiniProgram` 在模块加载时求值 → weapp 分支的 render 证据必须在**独立 spec 文件**里先设 `window.__wxjs_environment='miniprogram'` 再动态 import | `frontend-mobile/src/platform/browser.js:255-263`；`frontend-mobile/vitest.config.js`（`include: scripts/page-smoke/**/*.test.jsx`） |
| 27 | **Rev 3**：`AgreementRequirementFor` / `AgreementStatusFor` / `AgreementGateError` 的调用点共 6 处，改签名必须同批更新（否则编译失败——编译器兜底即验收） | `backend/handlers/agreement.go:288`、`:306`、`:362`、`:697`、`:756`；`backend/handlers/agreement_gate.go:64`、`:91`；`backend/handlers/order.go:835`、`wechatpay_prepay.go:159`、`warehouse.go:207`、`payment_calculate.go:114`；`backend/handlers/agreement_3164_test.go:634` |

### 2. 变更点

#### B1 模型 `backend/models/agreement.go`（新增）

```go
// 状态机（唯一常量源，前后端与门禁共用语义）
AgreementStatusNotRequired  = "not_required"   // 无适用启用模板（派生，不落库）
AgreementStatusNotUploaded  = "not_uploaded"
AgreementStatusPendingReview= "pending_review"
AgreementStatusApproved     = "approved"
AgreementStatusRejected     = "rejected"

type AgreementTemplate struct {
    ID, ScopeType, ScopeValue string   // scope_type='deposit_tier'；scope_value ∈ full|reduced|zero|all
    Version int                        // 同一 (scope_type,scope_value) 内自增
    Title string
    StorageKey, FileName string        // 原模板文件（uploads/media/agreement_template_*）
    FileSize int64; FileSHA256 string
    TokenSet string                    // jsonb：上传时求得的 token 命中清单
    IsEnabled bool; EnabledAt, DisabledAt *time.Time
    CreatedBy string; CreatedAt, UpdatedAt time.Time
}

type OrderAgreement struct {           // 每订单一行（order_id UNIQUE）
    ID, OrderID, TenantID string
    TemplateID string; TemplateVersion int
    TemplateSnapshot string            // jsonb：首次触达时冻结的模板快照（id/version/title/sha256）
    Status string
    InstanceStorageKey, InstanceSHA256 string; InstanceGeneratedAt *time.Time
    SignedStorageKey, SignedMIME string; SignedSize int64; SignedSHA256 string
    UploadedBy string; UploadedAt *time.Time; UploadCount int
    ReviewerID string; ReviewedAt *time.Time; RejectReason string
    CreatedAt, UpdatedAt time.Time
}

type AgreementReviewLog struct {       // append-only：upload / approve / reject
    ID, AgreementID, OrderID, Action, ActorID, Reason, SignedSHA256 string
    CreatedAt time.Time
}
```

#### B2 迁移 `backend/database/migrations/20261207001_lease_agreements.{up,down}.sql`（新增）+ 登记

- 三表 DDL；关键索引：
  - `CREATE UNIQUE INDEX uq_agreement_templates_scope_version ON agreement_templates(scope_type, scope_value, version)`；
  - `CREATE UNIQUE INDEX uq_agreement_templates_single_enabled ON agreement_templates(scope_type, scope_value) WHERE is_enabled`（**同一适用范围只允许一个启用版本**，DB 兜底）；
  - `CREATE UNIQUE INDEX uq_order_agreements_order ON order_agreements(order_id)`（**重复上传不产生第二条待审记录**，DB 兜底）；
  - `CREATE INDEX idx_agreement_review_logs_agreement ON agreement_review_logs(agreement_id, created_at DESC)`。
- down 迁移按依赖逆序 `DROP TABLE IF EXISTS`。
- `backend/database/db.go`：AutoMigrate 清单 + `modelsToValidate` + `defaultMigrationArtifacts` 三条（`agreement_templates` / `order_agreements` / `agreement_review_logs`，版本 `20261207001`）。
- `backend/handlers/testfixtures/db.go`：`allTables` 追加三模型（放 `Order` 之后，避免 FK 顺序问题）。

#### B3 渲染服务 `backend/services/agreement_docx.go`（新增）

- `RenderAgreementDocx(template []byte, values map[string]string) (out []byte, replaced map[string]int, unresolved []string, err error)`
  - 只处理 `word/document.xml` 与 `word/header*.xml` / `word/footer*.xml`；
  - **段落级文本映射**：以 `</w:p>` 为段落边界，把段落内全部 `<w:t>` 拼接后定位 token，再把替换值写回 token 首字符所在 `<w:t>`、并删除后续 `<w:t>` 中属于该 token 的字符 —— Word 把占位符拆到多个 run（`<w:r>`）时同样替换（**这是 Word 模板最常见的坑**）；
  - 未知 token 原样保留并计入 `unresolved`（不静默删除、不静默留空）；
  - 重打包 zip 时**沿用原 entry 的 `Name`/`Modified`/`Method` 与顺序** → 同一输入两次渲染字节一致（sha256 可复现）。
- `AgreementTokenKeys`（token 白名单常量）：`order_no, customer_name, customer_phone, instrument_sn, instrument_category, lease_term, start_date, end_date, monthly_rent, deposit_amount, deposit_tier_label, guarantor_names, guarantor_phones, tenant_name, generated_at`。
- `AgreementTokenValues(...)` 纯函数：金额 `¥1,234.56`（`Cents.ToYuan`）、日期 `YYYY-MM-DD`、无担保人时 `（无）`。
- 必需 token（上传时校验）：`{{order_no}}` 与 `{{customer_name}}`；缺失 → `400/40003` + 缺失清单。

#### B4 门禁 `backend/handlers/agreement_gate.go`（新增，唯一判定源）

- `AgreementRequirementFor(db *gorm.DB, order *models.Order) (*models.AgreementTemplate, bool)`：`order.status ∈ {reserved, paid, pending_shipment}` 且存在 `is_enabled` 且 `scope_type='deposit_tier'` 且 `scope_value ∈ {order.deposit_tier, 'all'}` 的模板 → `required=true`；**取消/关闭/超时订单（`cancelled`）恒 `required=false`**。
- `AgreementGateError(db, orderID string) (bizCode int, msg string, data gin.H)`：`required && status != approved` → `40330`；`data{reason: "agreement_not_approved", agreement_status, order_id, scene}`。`msg` 固定中文可行动文案（唯一 owner，前端不得另写）。
- `failAgreementGate(c, bizCode, msg, data)` → `403/40330`。
- 接线（**门禁先于任何状态写入**）：`PayOrder`（档位落定 + `creditGateError` **之后**）、`PrepayOrder`（同）、`UpdateShipping`（既有核身门禁之后、`Updates` 之前）。
- `CalculatePayment` **不拦截**（预览接口，拦了用户看不到金额），只在响应里带 `agreement_status`/`agreement_required` 供 UI 引导（见 B5）。

#### B5 接口 `backend/handlers/agreement.go`（新增）+ 路由 `backend/main.go`

| # | 方法与路径 | 权限/分组 | 说明 |
|---|-----------|-----------|------|
| 1 | `GET` `/api/admin/agreement-templates` | `authRequired` + `RequireCusPerm("banner:manage")` | 模板列表（含历史版本、启用态） |
| 2 | `POST` `/api/admin/agreement-templates` | 同上 | multipart（`file` + `scope_value` + `title`），落库为**未启用草稿**，版本自增 |
| 3 | `POST` `/api/admin/agreement-templates/:id/enable` | 同上 | 单事务：停同 scope 旧启用版本 → 启用本版本 |
| 4 | `POST` `/api/admin/agreement-templates/:id/disable` | 同上 | 停用（历史只读，不删） |
| 5 | `GET` `/api/admin/agreement-templates/:id/file` | 同上 | 下载原模板（留痕用） |
| 6 | `GET` `/api/orders/:id/agreement` | `userOptionalAuth` | 状态载荷（含 `required`/`status`/模板快照/审核信息/`can_pay`） |
| 7 | `GET` `/api/orders/:id/agreement/instance` | `userOptionalAuth` | 下载**服务端生成的实例 docx**（首次生成并持久化 + 记 sha256） |
| 8 | `POST` `/api/orders/:id/agreement/signed` | `userOptionalAuth` | 承租人上传签署件（multipart `file`），幂等回 `pending_review` |
| 9 | `GET` `/api/agreements/pending-review` | `authRequired` + `ExplicitTenantScope` + `RequireCusPerm("order:update")` | 员工待审队列（本租户） |
| 10 | `POST` `/api/orders/:id/agreement/review` | 同 9 | `{decision: approve|reject, reason}`，驳回必填原因 |
| 11 | `GET` `/api/orders/:id/agreement/signed` | `userOptionalAuth`（与 6/7/8 同款归属校验） | **Rev 3 新增**：经 `MediaStorage.Read` 回传签署件字节（`Content-Type` 取 `signed_mime`，`Content-Disposition` 用安全文件名）；无签署件 → `404`；与 #7 实例下载同一鉴权读路径 |

> 端点书写约定（#2772/#2946）：以上 **11 个**端点在本单交付前尚未注册（Rev 2 已交付 10 个，Rev 3 增补第 11 个），故方法/路径分开标注（避免计划期被认成"已存在端点"）。
> 交付后由 `docs/evidence/3164/api-endpoints.txt` 以 `METHOD /api/...` 形式逐条列出，并由
> `bash scripts/api-endpoint-check.sh --check docs/evidence/3164/api-endpoints.txt` 校验 `UNKNOWN=0`、`TOTAL=11`（R7 合同行）。

- 端点 11 的实现口径（Rev 3 新增）：复用 `loadAgreementOrder`（`agreement.go:863`，匿名 401 / 顾客仅本人 / 员工按 `tenant_id` 收口）→ 取 `order_agreements.order_id` 行 → `SignedStorageKey` 为空 → `404/40400`「尚未上传签字件」→ `services.NewMediaStorage().Read(ctx, a.SignedStorageKey)` 失败 → `500/50000` + `log.Printf`（**禁止静默**）→ `writeAgreementDownload(c, data, a.SignedMIME, agreementSignedDisplayName(a))`。路由登记在 `backend/main.go:777` 之后（`userOptionalAuth` 组内，`/orders/:id/agreement/signed` 的读取与上传共存：同路径不同方法）。
- 载荷口径（Rev 3 变更，Bug 1）：`agreementStatePayload`（`agreement.go:553`）与待审队列项（`:957`）**删除** `signed_file_url`，改为 `has_signed_file`（bool，= `SignedStorageKey != ""`）；保留 `signed_file_name` / `signed_sha256` / `signed_size` / `uploaded_at` / `upload_count`。全仓不得再出现 `/uploads/media/` 拼签署件的读取路径（`R5_SIGNED_PUBLIC_URL=0`、`R9_PAYLOAD_NO_PUBLIC_URL=1` 断言）。
- 归属校验（6/7/8/11）：按 `GET` `/api/orders/:id` 同款规则——匿名拒绝；顾客只能访问本人订单；员工按 `tenant_id` 收口。
- 上传校验（**显式报错，禁止静默**）：
  - 模板：扩展名 `.docx`（大小写不敏感）、`zip` 内必须含 `word/document.xml`、必含 `{{order_no}}`+`{{customer_name}}`、`≤20MB`；
  - 签署件：`http.DetectContentType` 必须为 PDF/JPEG/PNG（**magic 字节为准，不信扩展名**）、`≤10MB`；
  - 失败统一 `400` + `40003`（类型/大小/缺 token）或 `40002`（参数），中文可行动文案。
- 状态流转（唯一实现）：无行 = `not_uploaded`；上传 → `pending_review`（同一行、`upload_count++`、逐次写 `agreement_review_logs(action=upload)`）；`approve` → `approved`；`reject` → `rejected` + `reject_reason`；`approved` 后再上传 → 回 `pending_review`（原审核结论作废）。
- `CalculatePayment` 响应追加 `agreement_required` / `agreement_status`（只读字段，不改变金额口径）。
- 媒体登记：模板/实例/签署件分别以 `agreement_template` / `agreement_instance` / `agreement_signed` 注册；`backend/services/media_registry.go` 增加三个 `SourceType*` 常量；`backend/services/media_cleanup.go` 的 GC 豁免名单加入三者（合规留存）。

#### B6 PC 后台（P2）

- `frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`（新）：表格（版本/适用范围/启用态/上传人/时间）+ 上传 Modal（`api.uploadFile`）+ 启用/停用 + 下载（`fetchBlob`）。
- `frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`：待审队列（订单号/顾客/乐器/押金档/上传时间）+ 预览 + 通过/驳回（原因必填，`Modal` 内 `Input.TextArea`）。
  - **Rev 3（Bug 1/Bug 5）**：签字件预览改 `agreementApi.downloadSigned(row.order_id)` + `fetchBlob`（`AgreementReview.jsx:47-60` 的 `fetch(row.signed_file_url)` 删除）；页面不得引用 `signed_file_url`、不得出现 `/uploads/` 直链。
- `frontend-pc/src/services/api.js`：`agreementApi` 增加 `downloadSigned` 方法（Rev 3，第 10 个方法），实现为 `fetchBlob` + 路径串 `/orders/<orderId>/agreement/signed`（`fetchBlob` 已自带鉴权头）。
- `frontend-pc/src/App.jsx`：两条 `ProtectedRoute` 路由 + 菜单项；`frontend-pc/src/config/menuPermissions.js`：菜单权限键（`cusPermCodes: ['banner:manage']` / `['order:update']`）。
- 审核失败/门禁文案**只消费后端 message**（禁止页面自写 40330 中文串）。
- `frontend-pc/tests/agreementAdminWiring-3164.test.mjs`：**Rev 3** 把 `preview` 一条不可证伪断言拆为两条独立断言——`signedViaApi`（页面含 `agreementApi.downloadSigned(`，`api.js` 的 `downloadSigned` 用 `fetchBlob`）与 `signedNoPublicUrl`（页面 + `api.js` 对 `signed_file_url` 与 `/uploads/` 两个模式 命中数为 0），并把「把预览改回 `fetch(row.signed_file_url)`」纳入 `R5_NAIVE_RED` 注入判红。

#### B7 移动端（P3）——H5 共享页 + **两个 weapp 独立副本对等**（Rev 2）+ **weapp 取图来源对等**（Rev 3）

> 结构事实（现状 15/16）：`pages-weapp/order-detail/index.tsx` 引 `./OrderDetail`（weapp 独立副本），`pages-weapp/payment/index.tsx` 引 `./Payment`（weapp 独立副本）。**weapp 端不加载 `src/pages/OrderDetail.jsx` 与 `src/pages/Payment.jsx`**，因此 H5 侧的协议卡片与 `40330` 对话框在 weapp 端不可达，必须逐副本对等实现（`docs/cases/lease.md:1038`）。

**H5（共享页，已实现，Rev 2 保持）**

- `frontend-mobile/src/pages/OrderDetail.jsx`：新增「担保协议」卡片——顾客：状态标签 + `下载协议` + `上传签字件`（跳转）；员工：状态标签 + `下载协议`（无上传入口）。
- `frontend-mobile/src/pages/Payment.jsx`：`code === 40330` → 页内 `agreementBlocked` 对话框（testid `agreement-gate-dialog`，「去签署」跳 `/agreement-sign?order_id=…` / 「取消」），**禁止全局跳转**（#3004 口径）。
- `frontend-mobile/src/pages/ShippingInterface.jsx`（weapp 薄壳引用共享页，无副本）：`40330` → 对话框展示后端 message（顾客未签协议），不吞错。

**weapp 独立副本（Rev 2 新增交付）**

- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`：与共享版**同一卡片语义**（状态标签 + `下载协议` + 顾客 `上传签字件`；员工无上传入口）。差异只允许在平台能力层：
  - 下载：`Taro.downloadFile({ url, header: { Authorization } })` + `Taro.openDocument`（对齐 `pages/OrderDetail.jsx` 的 `env.isMiniProgram` 分支；该分支在 H5 页内是死代码，weapp 副本才是真正执行路径）；
  - 上传入口跳转：`Taro.navigateTo({ url: '/pages-weapp/agreement-sign/index?order_id=' + orderId })`（**不是** `navigate('/agreement-sign')`，避免 Taro 兼容层拼成 `pages/agreement-sign`，#1665）；
  - 只用 Taro 组件（`View/Text/Button/Image`），**禁止原生 HTML 交互/媒体标签**。
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`：`prepay` 返回 `40330` → 页内对话框（与 H5 同 testid `agreement-gate-dialog`，「去签署」→ `/pages-weapp/agreement-sign/index?order_id=<pId>`；「取消」关闭），**不得**落到既有通用 `dialog.alert(resolveErrorMessage(...), {title:'支付失败'})`，也不得 `redirectTo`/`reLaunch` 全局跳转；`40320` 的 `creditBlocked` 分支保持原样（两个码互不吞并）。
- `frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts`：`navigationBarTitleText: '签署担保协议'`（weapp 页面标题只认 `pages-weapp/<page>/index.config.ts`，#1511）。

**签署页（两端共用一套业务逻辑）**

- `frontend-mobile/src/pages/AgreementSign.jsx`（新）+ `frontend-mobile/src/pages/agreement-sign/index.tsx`（H5 薄壳）+ `frontend-mobile/src/pages-weapp/agreement-sign/index.tsx`（weapp 薄壳）+ `frontend-mobile/src/app.config.ts` 双端注册。
  - 全 Taro 组件（`View/Text/Button/Image`），**禁止原生 HTML 交互标签**；文件选择走 `platform.uploadFile`。
  - 下载：`env.isMiniProgram ? Taro.downloadFile({url, header:{Authorization}})+Taro.openDocument : fetch→blob→open`（对齐 `frontend-mobile/src/pages/MessageDetail.jsx:211-223`）。
  - **Rev 3（Bug 2）取图来源对等**：weapp 分支拆两个入口 ——
    - 图像入口（`data-testid="agreement-sign-choose"`，**保留原 testid**）：`Taro.chooseImage({ count: 1, sizeType: ['compressed','original'], sourceType: ['album','camera'] })`（对齐仓内既有范式；`chooseImage` 在 page-smoke 的 `taro-stub.js:46` 已存在，可被 spy）；
    - PDF 入口（`data-testid="agreement-sign-choose-pdf"`）：保留 `Taro.chooseMessageFile({ count: 1, type: 'file', extension: ['pdf'] })`；
    - 两个入口共用同一套大小校验（≤10MB）与上传路径（`uploadFile` → 端点 8），MIME 由服务端 magic 字节判定。
  - H5 分支保持单入口（运行期 `input[type=file]`，accept `application/pdf,image/jpeg,image/png`），不新增控件。
  - **R6 取图证据的 spec 形态**：`env.isMiniProgram` 在 `src/platform/browser.js:255` 于模块加载时求值，同文件内 H5 用例已把 `env` 固定为 false → weapp 分支必须用**独立 spec 文件** `frontend-mobile/scripts/page-smoke/agreement-picker-3164.test.jsx`：文件顶部设 `window.__wxjs_environment = 'miniprogram'` → `vi.resetModules()` → 动态 import `AgreementSign` → `vi.spyOn(Taro, 'chooseImage')` 返回 `{tempFiles:[{path:'wxfile://tmp.jpg', size:1024}]}` → `fireEvent.click(screen.getByTestId('agreement-sign-choose'))` → 断言 spy 被调用且 `sourceType` 同时含 `album` 与 `camera`。

#### B8 核心文档（P4，Core Update Required）

`## Core Update` 见专章。

| 文档 | 追加内容 |
|------|----------|
| `docs/spec/api/api.md` | 新增 §「担保协议」：11 个端点（方法/权限/请求/响应/错误码）、状态机、token 词表、大小与类型限制、`40330` 业务码（与 `40310`/`40320` 并列） |
| `docs/spec/ui/ui.md` | 顾客订单详情「担保协议」卡片（下载/上传/状态/驳回原因）、员工端审核页、40330 门禁文案与跳转；与既有 §2.15 电子合同**区分说明** |
| `docs/spec/features.md` | 差额档材料清单：协议模板 + 签署件 + 审核；「未 approved 禁止支付/发货」 |
| `docs/cases/lease.md` | 差额流程步骤：下载实例 → 担保人签字 → 上传 → 员工审核 → 支付 → 发货 |

#### B9 证据 runner `scripts/verify-3164.sh`（新增）+ `docs/evidence/3164/api-endpoints.txt`（新增）

- `source scripts/verify-lib.sh`，`verify_lib_provenance 3164` 首行、`verify_lib_finish 3164` 收尾（#3046 口径，token 只来自本合同）。
- `r1`–`r7` 子命令 + **Rev 3 新增 `r9`**；`case "$MODE"` 的允许集合同步加 `r9`（`scripts/verify-3164.sh:43-44`）。重命令（`go test` / `npm build`）经 `heavy-run.sh`；行级只跑定向测试（`-run`）。
- `docs/evidence/3164/api-endpoints.txt`：只列本单 **11 个**新端点（`METHOD /api/...`），供 `scripts/api-endpoint-check.sh --check` 机器核对（`TOTAL=11`）。
- **Rev 3 token 落点**（既有产物文件，不新建 R 产物）：
  - `r2` → `R2_MISSING_TRUTH_ERRORS`（删承租人/乐器真值后下载实例 → 非 200，且 `order_agreements.instance_storage_key` 仍为空）；
  - `r4` → `R4_DB_ERROR_FAIL_CLOSED`（关闭 `*sql.DB` 注入 DB 错误 → `PayOrder`/`PrepayOrder`/`UpdateShipping` 三入口均非 200，且订单状态与 `updated_at` 未变）；
  - `r5` → `R5_SIGNED_VIA_API` / `R5_SIGNED_PUBLIC_URL`（`node --test` 两条独立断言 + 回退注入判红）；
  - `r6` → `R6_WEAPP_PICKER_ALBUM` / `R6_WEAPP_PICKER_CAMERA`（新 spec 文件的 `chooseImage` spy 断言）+ `R6_ESLINT_ERRORS`（`cd frontend-mobile && npx eslint "src/**/*.{js,jsx,mjs}"` 的 error 计数，取 `no-undef` 与总 error 两者最大值）；
  - `r9`（新行）→ `docs/evidence/3164/R9-signed-download.txt`：承租人 200（`Content-Type` = `signed_mime`、`Content-Disposition` 含文件名）、他人顾客 404、他租户员工 404、匿名 401、无关签署件 404、载荷无公开直链。

## 3. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 模板生命周期与校验：草稿未启用 → 启用 → 同 scope 旧版自动停用；非 docx/超大/缺必需 token 全部显式 400 | `backend/handlers/agreement.go`、`backend/database/migrations/20261207001_lease_agreements.up.sql` | `bash scripts/verify-3164.sh r1` | 一次性 PG 测试库；同 scope 连续上传两版；PDF/`.exe`/超 20MB/无 `{{order_no}}` 四种坏输入 | 后端 | 上传后 `is_enabled=false`；启用 v2 后 v1 自动停用且 `ACTIVE_COUNT=1`；四种坏输入均 `400` 且无落库 | `bash scripts/verify-3164.sh r1` → `docs/evidence/3164/R1-template-lifecycle.txt` |
| R2 实例渲染确定性：占位符替换（含跨 run 拆分）、未知 token 保留、两次渲染 sha256 一致、首次生成即冻结模板版本与持久化；**Rev 3：必需真值缺失不得静默成空串** | `backend/services/agreement_docx.go`、`backend/handlers/agreement.go` | `bash scripts/verify-3164.sh r2` | 模板含 `{{order_no}}`/`{{customer_name}}`/`{{guarantor_names}}`/`{{future_token}}`，其中一个 token 在 `<w:t>` 间被拆开；订单 2 位担保人；渲染两次；随后启用 v2 再下载同一订单；**Rev 3：删除承租人 / 乐器行后再次下载实例** | 后端 | 三个已知 token 均替换为订单真值；拆分 token 也替换；`{{future_token}}` 原样保留且计入 unresolved；两次 sha256 相同；下载后再启用 v2，该订单仍拿到 v1；**Rev 3：必需真值缺失 → `R2_MISSING_TRUTH_ERRORS=1`（非 200 且 `order_agreements.instance_storage_key` 仍为空、无新 sha256）** | `bash scripts/verify-3164.sh r2` → `docs/evidence/3164/R2-instance-render.txt` |
| R3 上传/审核状态机与幂等：上传 → `pending_review`；重复上传只一行；审核通过/驳回；通过后再传回 `pending_review`；越权/坏文件被拒 | `backend/handlers/agreement.go`、`backend/models/agreement.go` | `bash scripts/verify-3164.sh r3` | 同一订单上传两次；审核驳回（带原因）再通过；他人上传；他租户员工审核；`.exe`/超大上传 | 后端 | `order_agreements` 恒 1 行、`UPLOAD_COUNT=2`、`agreement_review_logs` 3 行；驳回原因落库；通过后再传回 `pending_review`（`R3_REUPLOAD_REPENDING=1`）；坏输入 `400`；越权 `404`/`403` | `bash scripts/verify-3164.sh r3` → `docs/evidence/3164/R3-upload-review.txt` |
| R4 门禁：未 approved 禁止支付（`PayOrder`/`PrepayOrder`）与发货（`UpdateShipping`），均 `403/40330`；无适用模板/取消订单不拦；approved 后放行；**Rev 3：DB 错误 fail-closed（不得放行）** | `backend/handlers/agreement_gate.go`、`backend/handlers/order.go`、`backend/handlers/wechatpay_prepay.go`、`backend/handlers/warehouse.go` | `bash scripts/verify-3164.sh r4` | 同租户六张订单：无适用模板（full 单，无 full 模板）/ `not_uploaded` / `pending_review` / `rejected` / `approved`（均 reduced）/ `cancelled`；**Rev 3：关闭 `*sql.DB` 注入 DB 错误后重跑三入口** | 后端（一次性测试库 + handler 直调） | 未签三态 `R4_PAY_NOT_UPLOADED=40330`、`R4_PREPAY_PENDING=40330`、`R4_SHIP_REJECTED=40330` 且响应含机器码与中文原因；无模板订单 `R4_NO_TEMPLATE_PAY=200`、`cancelled` 订单 `R4_CANCELLED_REQUIRED=0`；`approved` 后 `R4_APPROVED_PAY=200`、`R4_APPROVED_SHIP=200`；**Rev 3：`R4_DB_ERROR_FAIL_CLOSED=1`（三入口均 500，订单 `status`/`updated_at` 未变）** | `bash scripts/verify-3164.sh r4` → `docs/evidence/3164/R4-gate.txt` |
| R5 PC 后台接线：模板管理页（上传/启用/停用/下载）、审核页（队列/通过/驳回原因）、路由与菜单权限；注入「无权限键」「未渲染驳回原因」朴素片段判红；eslint 零 error + `vite build` 通过；**Rev 3：签字件预览必须走鉴权下载端点（`fetchBlob`），不得出现 `/uploads/` 公开直链** | `frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`、`frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/App.jsx`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/tests/agreementAdminWiring-3164.test.mjs` | `bash scripts/verify-3164.sh r5` | Node 22 工作树；`node --test` 源码接线断言（PC 无渲染运行器，见 Decision Lock D6）；**Rev 3：两条独立断言 `signedViaApi` / `signedNoPublicUrl` + 「预览回退成 `fetch(row.signed_file_url)`」注入判红** | PC | `R5_TEST_EXIT=0`、模板页调用 5 个模板端点、审核页调用队列+审核端点且驳回原因必填、两条路由与菜单权限键齐全；两条注入片段判红；`R5_ESLINT_ERRORS=0`、`R5_BUILD_EXIT=0`；**Rev 3：`R5_SIGNED_VIA_API=1`（页面调 `agreementApi.downloadSigned(` + `api.js` 用 `fetchBlob`）、`R5_SIGNED_PUBLIC_URL=0`（两文件对 `signed_file_url` 与 `/uploads/` 两个模式的命中数均为 0）** | `bash scripts/verify-3164.sh r5` → `docs/evidence/3164/R5-pc-admin.txt` |
| R6 移动端 render（H5 + weapp 各一组）：顾客/员工订单详情「担保协议」卡片、上传页控件、40330 页内对话框（禁全局跳转）；weapp 两个独立副本对等；weapp 产物无原生 HTML 交互标签；**Rev 3：weapp 取图来源覆盖相册 + 拍照，移动端 ESLint 零 error** | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/pages/AgreementSign.jsx`、`frontend-mobile/src/pages/Payment.jsx`、`frontend-mobile/src/pages-weapp/payment/Payment.jsx`、`frontend-mobile/src/pages/ShippingInterface.jsx`、`frontend-mobile/src/app.config.ts`、`frontend-mobile/scripts/page-smoke/agreement-3164.test.jsx`、`frontend-mobile/scripts/page-smoke/agreement-picker-3164.test.jsx` | `bash scripts/verify-3164.sh r6` | vitest+jsdom per page-smoke（`render`/`screen`/`fireEvent`）：H5 `/order/order-1`、`/agreement-sign?order_id=order-1`、`/payment?type=rent&id=order-1`；weapp `pages-weapp/order-detail`（`?id=order-1`）与 `pages-weapp/payment`（`?type=rent&id=order-1`）；40330 响应注入；`build:weapp` 后跑原生标签探针；**Rev 3：独立 spec 以 `window.__wxjs_environment='miniprogram'` + `vi.resetModules()` 渲染 weapp 分支，spy `Taro.chooseImage` 后点击 `agreement-sign-choose`** | 移动端（H5 + weapp） | H5：顾客卡片出现「下载协议」「上传签字件」，员工卡片无上传入口，上传页 `Button` 可选文件并提交，40330 触发 `agreement-gate-dialog` 且路由未跳转；**weapp：订单详情副本同样出现卡片与两个入口（顾客）/仅下载（员工），支付页 40330 触发同一 testid 对话框且 `Taro.navigateTo` 未被自动调用**；注入「删掉状态标签」片段判红；探针输出为空；**Rev 3：`R6_WEAPP_PICKER_ALBUM=1`、`R6_WEAPP_PICKER_CAMERA=1`（`chooseImage` 被真实调用且 `sourceType` 同时含 album 与 camera）、`R6_ESLINT_ERRORS=0`** | `bash scripts/verify-3164.sh r6` → `docs/evidence/3164/R6-mobile.txt` |
| R7 文档与端点登记：api.md 记录 **11 个**新端点与 `40330`；ui.md 入口/状态/门禁文案；features.md 材料清单；cases/lease.md 步骤 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/spec/features.md`、`docs/cases/lease.md`、`docs/evidence/3164/api-endpoints.txt` | `bash scripts/verify-3164.sh r7` | 修后文档 + 端点清单；`scripts/api-endpoint-check.sh --check docs/evidence/3164/api-endpoints.txt` | 文档 | `UNKNOWN=0` 且 `TOTAL=11`；四份文档分别命中入口/状态机/门禁文案/材料清单/流程步骤断言 | `bash scripts/verify-3164.sh r7` → `docs/evidence/3164/R7-docs.txt` |
| R8 pre-ready 门禁（静态 + 证据 + P13 远端 + P20 无全量痕迹 + P5 批次绑定） | `docs/evidence/3164/pre-ready-3164.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3164 --summary-file tmp/pre-ready-3164-summary.md --changed-files tmp/pre-ready-3164-changed.txt --evidence-file docs/evidence/3164/evidence.json --report docs/evidence/3164/pre-ready-3164.json` | 修后 HEAD、干净树、已 push `origin/issue-3164`；全量归 #2450 波次 | 仓库 + 门禁 | `summary.result=PASS`、`fail=0`、P12/P13/P17/P20 PASS、P5 走批次看板 | `docs/evidence/3164/pre-ready-3164.json` |
| R9 签署件鉴权下载（第 11 个端点）：承租人 200 且 `Content-Type`/`Content-Disposition` 正确；他人顾客 / 他租户员工 / 无签署件 → 404；匿名 → 401；顾客载荷与待审队列不再下发任何存储路径 | `backend/handlers/agreement.go`、`backend/main.go` | `bash scripts/verify-3164.sh r9` | 一次性 PG：订单 A（承租人 U1、租户 T1，已上传 PDF 签署件）/ 订单 B（U2、T1，无签署件）；U1 取 A；U2 取 A；员工 S2（T2）取 A；匿名取 A；U1 取 B；再读顾客载荷与待审队列 JSON | 后端 | `R9_SIGNED_OWNER=200`、`R9_SIGNED_OTHER_USER=404`、`R9_SIGNED_CROSS_TENANT_STAFF=404`、`R9_SIGNED_ANON=401`、`R9_SIGNED_EMPTY=404`、`R9_SIGNED_CONTENT_TYPE=1`、`R9_PAYLOAD_NO_PUBLIC_URL=1`、`R9_OK=1` | `bash scripts/verify-3164.sh r9` → `docs/evidence/3164/R9-signed-download.txt` |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 一次性 PG：`agreement_templates` 空；上传 v1（`scope_value=reduced`，含两个必需 token）→ 启用；再上传 v2 同 scope → 启用；坏输入 4 例（`.pdf` / `.exe` / 21MB docx / 缺 `{{order_no}}` 的 docx） | `CreateAgreementTemplate` / `EnableAgreementTemplate` / `DisableAgreementTemplate`（handler 直调，生产同函数） | `docs/evidence/3164/R1-template-lifecycle.txt` | 首行 provenance；`R1_DRAFT_DISABLED=1`、`R1_ENABLE_VERSION=1`、`R1_ENABLE_DISABLES_PREV=1`、`R1_ACTIVE_COUNT=1`、`R1_REJECT_PDF=400`、`R1_REJECT_EXE=400`、`R1_REJECT_OVERSIZE=400`、`R1_REJECT_NO_TOKEN=400`、`R1_OK=1`；末行 `RESULT: PASS` | 允许两个启用版本 → `R1_ACTIVE_COUNT` 取 2；启用 v2 不自动停 v1 → `R1_ENABLE_DISABLES_PREV` 取 0；PDF 被接受 → `R1_REJECT_PDF` 取 200/201 |
| R2 | 一次性 PG + 内置 docx fixture（`{{order_no}}`、`{{customer_name}}`、跨两个 `<w:t>` 拆分的 `{{guarantor_names}}`、未知 `{{future_token}}`）；订单 `YL20261207-001`、乐器 SN、2 位担保人；先渲染两次，再启用 v2 后重新下载；**Rev 3：另建订单 C，删除其承租人 `users` 行后下载实例** | `RenderAgreementDocx` + `GetAgreementInstance`（生产入口） | `docs/evidence/3164/R2-instance-render.txt` | 首行 provenance；`R2_SUBST_ORDER_NO=1`、`R2_SUBST_CUSTOMER=1`、`R2_SUBST_GUARANTORS=1`、`R2_SPLIT_RUN_REPLACED=1`、`R2_UNKNOWN_TOKEN_KEPT=1`、`R2_SHA_STABLE=1`、`R2_INSTANCE_PERSISTED=1`、`R2_FROZEN_TEMPLATE=1`、`R2_MISSING_TRUTH_ERRORS=1`、`R2_OK=1`；末行 `RESULT: PASS` | 只替换同一 `<w:t>` 内的 token → `R2_SPLIT_RUN_REPLACED` 取 0；未知 token 被清空 → `R2_UNKNOWN_TOKEN_KEPT` 取 0；zip 重打包改写 `Modified` → `R2_SHA_STABLE` 取 0；启用 v2 后已冻结订单改拿 v2 → `R2_FROZEN_TEMPLATE` 取 0；**缺承租人真值仍 200 并落库（`instance_storage_key` 非空）→ `R2_MISSING_TRUTH_ERRORS` 取 0** |
| R3 | 一次性 PG：`approved` 模板 v1 + 订单 A（承租人 U1、租户 T1）；U1 上传 PDF 两次（第二次换文件）；员工 S1（T1，`order:update`）驳回→原因「签字不清」→再上传→通过→再上传；U2 上传 A；S2（T2）审核 A；`.exe` 与 11MB PDF 上传 | `UploadSignedAgreement` / `ReviewAgreement`（handler 直调） | `docs/evidence/3164/R3-upload-review.txt` | 首行 provenance；`R3_UPLOAD_PENDING_REVIEW=1`、`R3_ROW_COUNT=1`、`R3_UPLOAD_COUNT=2`、`R3_LOG_ROWS=3`、`R3_APPROVE_APPROVED=1`、`R3_REJECT_REASON_SAVED=1`、`R3_REUPLOAD_REPENDING=1`、`R3_REJECT_EXE=400`、`R3_REJECT_OVERSIZE=400`、`R3_OTHER_USER_UPLOAD=404`、`R3_CUSTOMER_REVIEW=403`、`R3_CROSS_TENANT_REVIEW=404`、`R3_OK=1`；末行 `RESULT: PASS` | 重复上传插第二行 → `R3_ROW_COUNT` 取 2；通过后再传仍 `approved` → `R3_REUPLOAD_REPENDING` 取 `approved`；驳回原因未落库 → `R3_REJECT_REASON_SAVED` 取 0；他租户员工能审核 → `R3_CROSS_TENANT_REVIEW` 取 200 |
| R4 | 一次性 PG：模板 `scope_value=reduced` 启用；5 张订单（无模板 full 单 / `not_uploaded` / `pending_review` / `rejected` / `approved`，均 `reduced`）+ 1 张 `cancelled`；`PAYSCORE_ENFORCE=false` 保持既有行为；**Rev 3：关闭底层 `*sql.DB`（`sqlDB.Close()`）复跑三入口** | `PayOrder` / `PrepayOrder` / `UpdateShipping`（handler 直调，生产同函数） | `docs/evidence/3164/R4-gate.txt` | 首行 provenance；`R4_NO_TEMPLATE_PAY=200`、`R4_PAY_NOT_UPLOADED=40330`、`R4_PREPAY_PENDING=40330`、`R4_SHIP_REJECTED=40330`、`R4_APPROVED_PAY=200`、`R4_APPROVED_SHIP=200`、`R4_CANCELLED_REQUIRED=0`、`R4_GATE_REASONS=1`、`R4_DB_ERROR_FAIL_CLOSED=1`、`R4_OK=1`；末行 `RESULT: PASS` | 只在 Pay 拦、Prepay 漏拦 → `R4_PREPAY_PENDING` 取 200；发货漏拦 → `R4_SHIP_REJECTED` 取 200；取消单仍要求协议 → `R4_CANCELLED_REQUIRED` 取 1；只返回中文无机器码 → `R4_GATE_REASONS` 取 0；**DB 错误被折叠成「无模板」而放行（任一入口 200）→ `R4_DB_ERROR_FAIL_CLOSED` 取 0** |
| R5 | Node 22 + `frontend-pc` 已装依赖；注入两条朴素片段（(a) 审核页删除驳回原因必填、(b) 模板页删除启用/停用调用）+ **Rev 3 (c) 签字件预览回退成 `fetch(row.signed_file_url)`**；`BASE_REF=origin/develop` 修前锚点 | `node --test`（源码接线断言）+ `npx eslint` + `npx vite build` | `docs/evidence/3164/R5-pc-admin.txt` | 首行 provenance；`R5_TEST_EXIT=0`、`R5_TEMPLATE_PAGE_WIRED=1`、`R5_REVIEW_PAGE_WIRED=1`、`R5_MENU_PERM_WIRED=1`、`R5_NAIVE_RED=1`、`R5_SIGNED_VIA_API=1`、`R5_SIGNED_PUBLIC_URL=0`、`R5_ESLINT_ERRORS=0`、`R5_BUILD_EXIT=0`、`R5_OK=1`；末行 `RESULT: PASS` | 审核页无原因必填 → `R5_REVIEW_PAGE_WIRED` 取 0；菜单权限键缺失 → `R5_MENU_PERM_WIRED` 取 0；注入片段未判红 → `R5_NAIVE_RED` 取 0；**签字件预览走 `fetch(row.signed_file_url)` → `R5_SIGNED_VIA_API` 取 0 且 `R5_SIGNED_PUBLIC_URL` 取 1**；build 失败 → `R5_BUILD_EXIT` 非 0 |
| R6 | page-smoke fixtures：H5 侧订单 A（顾客视角，`reduced`，`not_uploaded`）、同 A（员工视角）、上传页、支付页；weapp 侧 `pages-weapp/order-detail`（`?id=order-1`，顾客/员工两份）与 `pages-weapp/payment`（`?type=rent&id=order-1`）；支付/发货响应注入 `40330`；`npm run build:weapp` 产物；**Rev 3：独立 spec 设 `window.__wxjs_environment='miniprogram'` + `vi.resetModules()` + spy `Taro.chooseImage`** | `render()`（vitest+jsdom，H5 与 weapp 各一组）+ `npm run build:weapp` + wxml 探针 + `npx eslint "src/**/*.{js,jsx,mjs}"` | `docs/evidence/3164/R6-mobile.txt` | 首行 provenance；`R6_TEST_EXIT=0`、`R6_CUSTOMER_CARD=1`、`R6_STAFF_CARD=1`、`R6_UPLOAD_ENTRY=1`、`R6_40330_DIALOG=1`、`R6_WEAPP_CUSTOMER_CARD=1`、`R6_WEAPP_40330_DIALOG=1`、`R6_NAIVE_RED=1`、`R6_WEAPP_RAW_HTML=0`、`R6_WEAPP_PICKER_ALBUM=1`、`R6_WEAPP_PICKER_CAMERA=1`、`R6_ESLINT_ERRORS=0`、`R6_OK=1`；末行 `RESULT: PASS` | 员工也出现上传入口 → `R6_STAFF_CARD` 取 0；40330 走全局跳转 → `R6_40330_DIALOG` 取 0；漏改 weapp 订单详情副本（无卡片/无入口）→ `R6_WEAPP_CUSTOMER_CARD` 取 0；weapp 支付页 40330 仍落通用「支付失败」→ `R6_WEAPP_40330_DIALOG` 取 0；weapp 可达路径用原生 HTML 控件 → `R6_WEAPP_RAW_HTML` 非 0；**weapp 只用 `chooseMessageFile`（`sourceType` 无 album/camera 或 `chooseImage` 未被调用）→ `R6_WEAPP_PICKER_ALBUM`/`R6_WEAPP_PICKER_CAMERA` 取 0；移动端 eslint 有 error/no-undef → `R6_ESLINT_ERRORS` 非 0** |
| R7 | 修后工作树；`docs/evidence/3164/api-endpoints.txt` 内 **11** 行端点 | `scripts/api-endpoint-check.sh --check`（对端点清单）+ 文档断言 | `docs/evidence/3164/R7-docs.txt` | 首行 provenance；`R7_API_UNKNOWN=0`、`R7_API_TOTAL=11`、`R7_UI_ENTRY=1`、`R7_UI_STATES=1`、`R7_UI_GATE_COPY=1`、`R7_FEATURES_MATERIAL=1`、`R7_CASES_STEPS=1`、`R7_OK=1`；末行 `RESULT: PASS` | 端点未在 `main.go` 注册 → `R7_API_UNKNOWN` 非 0；文档未写 40330 门禁文案 → `R7_UI_GATE_COPY` 取 0；cases 缺流程步骤 → `R7_CASES_STEPS` 取 0；端点清单仍为 10 行 → `R7_API_TOTAL` 取 10 |
| R8 | 修后 HEAD、干净树、`origin/issue-3164` 已 push；`docs/evidence/3164/evidence.json` 完整 | `~/.config/opencode/scripts/pre-ready-check.sh` | `docs/evidence/3164/pre-ready-3164.json` | `summary.result=PASS`；`fail=0`；P12/P13/P17/P20 均 PASS；P5 指向批次看板 #2450 | 未 push 即 ready → P13 FAIL；证据期含全量套件痕迹 → P20 FAIL；矩阵行有 `RISK` → P2 FAIL |
| R9 | 一次性 PG：订单 A（承租人 U1、租户 T1，已上传 PDF 签署件，`signed_mime=application/pdf`）、订单 B（U2、T1，无签署件）；顾客 U1/U2、员工 S1（T1，`order:update`）、员工 S2（T2） | `GetSignedAgreement`（handler 直调，生产同函数）+ `GetOrderAgreement` / `ListPendingAgreementReviews`（载荷断言） | `docs/evidence/3164/R9-signed-download.txt` | 首行 provenance；`R9_SIGNED_OWNER=200`、`R9_SIGNED_OTHER_USER=404`、`R9_SIGNED_CROSS_TENANT_STAFF=404`、`R9_SIGNED_ANON=401`、`R9_SIGNED_EMPTY=404`、`R9_SIGNED_CONTENT_TYPE=1`（响应头 = `signed_mime` 且 `Content-Disposition` 含 `signed_file_name`）、`R9_PAYLOAD_NO_PUBLIC_URL=1`（顾客载荷与待审队列 JSON 对 `signed_file_url` 与 `/uploads/` 两个模式命中数为 0）、`R9_OK=1`；末行 `RESULT: PASS` | 他人顾客可下载 → `R9_SIGNED_OTHER_USER` 取 200；他租户员工可下载 → `R9_SIGNED_CROSS_TENANT_STAFF` 取 200；匿名可下载 → `R9_SIGNED_ANON` 取 200；载荷仍下发 `signed_file_url` 直链 → `R9_PAYLOAD_NO_PUBLIC_URL` 取 0；无签署件返回 200 空体 → `R9_SIGNED_EMPTY` 取 200 |

### Assertions（G0 通用口径）

- **headers**：R1–R7 与 R9 产物首行 `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false`，与 `docs/evidence/3164/evidence.json` 的 `build`/`commit`/`dirty` 逐字一致（P12/P14）。
- **section order**：provenance → 定向测试摘要 → 合同 token 行（按 R 行顺序）→ `<行>_OK=1` → `RESULT: PASS`。
- **ID set**：模板/协议行数、`is_enabled`、`upload_count`、`agreement_review_logs` 条数一律从一次性 PG 直接读（`SELECT`），不用 handler 返回值自证。
- **derived values**：`R2_SHA_STABLE`、`R3_ROW_COUNT`、`R4_*`、`R9_SIGNED_*` 均由「写后重读库/重调入口」得出，不得由返回值推断。
- **negative**：见上表 negative 列（R1 三条、R2 四条、R3 四条、R4 四条、R5 四条、R6 六条、R7 四条、R8 三条、R9 四条）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3164.sh r1` | `docs/evidence/3164/R1-template-lifecycle.txt` | exit 0；首行 provenance；含 `R1_DRAFT_DISABLED=1`、`R1_ENABLE_VERSION=1`、`R1_ENABLE_DISABLES_PREV=1`、`R1_ACTIVE_COUNT=1`、`R1_REJECT_PDF=400`、`R1_REJECT_EXE=400`、`R1_REJECT_OVERSIZE=400`、`R1_REJECT_NO_TOKEN=400`、`R1_OK=1`；末行 `RESULT: PASS` | 9 个 token 全为期望值且 `R1_OK` 为 1 | 两个启用版本并存 → `R1_ACTIVE_COUNT` 取 2；启用新版不停旧版 → `R1_ENABLE_DISABLES_PREV` 取 0；`.pdf` 被接受 → `R1_REJECT_PDF` 取 200 | dev |
| R2 | `bash scripts/verify-3164.sh r2` | `docs/evidence/3164/R2-instance-render.txt` | exit 0；首行 provenance；含 `R2_SUBST_ORDER_NO=1`、`R2_SUBST_CUSTOMER=1`、`R2_SUBST_GUARANTORS=1`、`R2_SPLIT_RUN_REPLACED=1`、`R2_UNKNOWN_TOKEN_KEPT=1`、`R2_SHA_STABLE=1`、`R2_INSTANCE_PERSISTED=1`、`R2_FROZEN_TEMPLATE=1`、`R2_MISSING_TRUTH_ERRORS=1`、`R2_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R2_OK` 为 1 | 跨 run 拆分 token 未替换 → `R2_SPLIT_RUN_REPLACED` 取 0；未知 token 被吞 → `R2_UNKNOWN_TOKEN_KEPT` 取 0；两次渲染 sha256 不同 → `R2_SHA_STABLE` 取 0；缺必需真值仍 200 并落库 → `R2_MISSING_TRUTH_ERRORS` 取 0 | dev |
| R3 | `bash scripts/verify-3164.sh r3` | `docs/evidence/3164/R3-upload-review.txt` | exit 0；首行 provenance；含 `R3_UPLOAD_PENDING_REVIEW=1`、`R3_ROW_COUNT=1`、`R3_UPLOAD_COUNT=2`、`R3_LOG_ROWS=3`、`R3_APPROVE_APPROVED=1`、`R3_REJECT_REASON_SAVED=1`、`R3_REUPLOAD_REPENDING=1`、`R3_REJECT_EXE=400`、`R3_REJECT_OVERSIZE=400`、`R3_OTHER_USER_UPLOAD=404`、`R3_CUSTOMER_REVIEW=403`、`R3_CROSS_TENANT_REVIEW=404`、`R3_OK=1`；末行 `RESULT: PASS` | 13 个 token 全为期望值且 `R3_OK` 为 1 | 重复上传插第二行 → `R3_ROW_COUNT` 取 2；通过后再传仍 approved → `R3_REUPLOAD_REPENDING` 取 approved；跨租户审核放行 → `R3_CROSS_TENANT_REVIEW` 取 200 | dev |
| R4 | `bash scripts/verify-3164.sh r4` | `docs/evidence/3164/R4-gate.txt` | exit 0；首行 provenance；含 `R4_NO_TEMPLATE_PAY=200`、`R4_PAY_NOT_UPLOADED=40330`、`R4_PREPAY_PENDING=40330`、`R4_SHIP_REJECTED=40330`、`R4_APPROVED_PAY=200`、`R4_APPROVED_SHIP=200`、`R4_CANCELLED_REQUIRED=0`、`R4_GATE_REASONS=1`、`R4_DB_ERROR_FAIL_CLOSED=1`、`R4_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R4_OK` 为 1 | 预支付漏拦 → `R4_PREPAY_PENDING` 取 200；发货漏拦 → `R4_SHIP_REJECTED` 取 200；无模板订单被拦 → `R4_NO_TEMPLATE_PAY` 取 40330；DB 错误放行 → `R4_DB_ERROR_FAIL_CLOSED` 取 0 | dev |
| R5 | `bash scripts/verify-3164.sh r5` | `docs/evidence/3164/R5-pc-admin.txt` | exit 0；首行 provenance；含 `R5_TEST_EXIT=0`、`R5_TEMPLATE_PAGE_WIRED=1`、`R5_REVIEW_PAGE_WIRED=1`、`R5_MENU_PERM_WIRED=1`、`R5_NAIVE_RED=1`、`R5_SIGNED_VIA_API=1`、`R5_SIGNED_PUBLIC_URL=0`、`R5_ESLINT_ERRORS=0`、`R5_BUILD_EXIT=0`、`R5_OK=1`；末行 `RESULT: PASS` | 10 个 token 全为期望值且 `R5_OK` 为 1 | 审核页无驳回原因必填 → `R5_REVIEW_PAGE_WIRED` 取 0；菜单权限键缺失 → `R5_MENU_PERM_WIRED` 取 0；签字件预览走 `fetch(row.signed_file_url)` → `R5_SIGNED_VIA_API` 取 0 且 `R5_SIGNED_PUBLIC_URL` 取 1；eslint 有 error → `R5_ESLINT_ERRORS` 非 0 | dev |
| R6 | `bash scripts/verify-3164.sh r6` | `docs/evidence/3164/R6-mobile.txt` | exit 0；首行 provenance；含 `R6_TEST_EXIT=0`、`R6_CUSTOMER_CARD=1`、`R6_STAFF_CARD=1`、`R6_UPLOAD_ENTRY=1`、`R6_40330_DIALOG=1`、`R6_WEAPP_CUSTOMER_CARD=1`、`R6_WEAPP_40330_DIALOG=1`、`R6_NAIVE_RED=1`、`R6_WEAPP_RAW_HTML=0`、`R6_WEAPP_PICKER_ALBUM=1`、`R6_WEAPP_PICKER_CAMERA=1`、`R6_ESLINT_ERRORS=0`、`R6_OK=1`；末行 `RESULT: PASS` | 13 个 token 全为期望值且 `R6_OK` 为 1 | 员工页出现上传入口 → `R6_STAFF_CARD` 取 0；40330 走全局跳转 → `R6_40330_DIALOG` 取 0；漏改 weapp 订单详情副本 → `R6_WEAPP_CUSTOMER_CARD` 取 0；weapp 支付页 40330 落通用失败提示 → `R6_WEAPP_40330_DIALOG` 取 0；weapp 产物含原生 HTML 控件 → `R6_WEAPP_RAW_HTML` 非 0；weapp 仅 `chooseMessageFile`（无 album/camera 来源）→ `R6_WEAPP_PICKER_ALBUM` 与 `R6_WEAPP_PICKER_CAMERA` 取 0；移动端 eslint 有 error → `R6_ESLINT_ERRORS` 非 0 | dev |
| R7 | `bash scripts/verify-3164.sh r7` | `docs/evidence/3164/R7-docs.txt` | exit 0；首行 provenance；含 `R7_API_UNKNOWN=0`、`R7_API_TOTAL=11`、`R7_UI_ENTRY=1`、`R7_UI_STATES=1`、`R7_UI_GATE_COPY=1`、`R7_FEATURES_MATERIAL=1`、`R7_CASES_STEPS=1`、`R7_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R7_OK` 为 1 | 端点未注册 → `R7_API_UNKNOWN` 非 0；ui.md 缺门禁文案 → `R7_UI_GATE_COPY` 取 0；cases 缺步骤 → `R7_CASES_STEPS` 取 0；端点清单仍 10 行 → `R7_API_TOTAL` 取 10 | dev |
| R8 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 3164 --summary-file tmp/pre-ready-3164-summary.md --changed-files tmp/pre-ready-3164-changed.txt --evidence-file docs/evidence/3164/evidence.json --report docs/evidence/3164/pre-ready-3164.json` | `docs/evidence/3164/pre-ready-3164.json` | assert_type: prose（gate 报告为 JSON，断言按 `jq` 字段语义判定，不产生行内 NAME=VALUE token）；exit 0；`summary.result` 为 `PASS` 且 `summary.fail` 为 `0`；`P12`、`P13`、`P17`、`P20` 均为 `PASS`；`P5` 绑定批次看板 #2450 | gate 报告 `summary.result` 为 PASS 且 0 FAIL | 未 push 远端 → P13 FAIL；证据含全量套件痕迹 → P20 FAIL；矩阵行含 `RISK` → P2 FAIL | dev |
| R9 | `bash scripts/verify-3164.sh r9` | `docs/evidence/3164/R9-signed-download.txt` | exit 0；首行 provenance；含 `R9_SIGNED_OWNER=200`、`R9_SIGNED_OTHER_USER=404`、`R9_SIGNED_CROSS_TENANT_STAFF=404`、`R9_SIGNED_ANON=401`、`R9_SIGNED_EMPTY=404`、`R9_SIGNED_CONTENT_TYPE=1`、`R9_PAYLOAD_NO_PUBLIC_URL=1`、`R9_OK=1`；末行 `RESULT: PASS` | 8 个 token 全为期望值且 `R9_OK` 为 1 | 他人顾客可下载 → `R9_SIGNED_OTHER_USER` 取 200；他租户员工可下载 → `R9_SIGNED_CROSS_TENANT_STAFF` 取 200；匿名可下载 → `R9_SIGNED_ANON` 取 200；载荷仍下发 `signed_file_url` 直链 → `R9_PAYLOAD_NO_PUBLIC_URL` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 一次性 PG + 生产 handler 直调（上传/启用/停用 + 坏输入） |
| R2 | runtime | 生产渲染入口 `RenderAgreementDocx` + 实例下载（sha256 与冻结版本断言） |
| R3 | runtime | 上传/审核状态机 + 库内行数与日志条数直读 |
| R4 | runtime | 支付/预支付/发货三入口门禁（`40330` 与放行两组） |
| R5 | static | PC 无渲染测试运行器：`node --test` 源码接线断言 + eslint + build（Decision Lock D6） |
| R6 | runtime+render | vitest+jsdom `render()`（H5 与 weapp 各一组，weapp 直接 import 独立副本）+ `build:weapp` 原生标签探针 |
| R7 | static | 文档与端点清单静态核验（`api-endpoint-check.sh --check`） |
| R8 | gate | `pre-ready-check.sh` 报告（P12/P13/P17/P20） |
| R9 | runtime | 签署件鉴权下载（生产 handler 直调）+ 载荷 JSON 断言（无公开直链） |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3164/R1-template-lifecycle.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R2-instance-render.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R3-upload-review.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R4-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R5-pc-admin.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R6-mobile.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R7-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/R9-signed-download.txt` | `# build=1.0.<fix 短码> # commit=<fix 全码> # dirty=false` |
| `docs/evidence/3164/pre-ready-3164.json` | 由 `pre-ready-check.sh` 写入（`summary.result` / `checks[]` 的 P12/P13/P17/P20 条目），无 provenance 首行 |

- 每份 R1–R7 产物首行由 `verify_lib_provenance 3164` 生成（`# build=1.0.<12 位短码> # commit=<40 位全码> # dirty=false`）。
- `docs/evidence/3164/evidence.json` 的 `build` 与首行 `# build=` 逐字一致；evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$
- 产物末行统一 `RESULT: PASS`（`verify_lib_finish` 对账失败时自动写 `RESULT: FAIL` 并 exit 1）。

### Files（变更文件清单）

**后端**

- `backend/models/agreement.go`
- `backend/database/migrations/20261207001_lease_agreements.up.sql`
- `backend/database/migrations/20261207001_lease_agreements.down.sql`
- `backend/database/db.go`
- `backend/services/agreement_docx.go`
- `backend/services/agreement_docx_test.go`
- `backend/services/media_registry.go`
- `backend/services/media_cleanup.go`
- `backend/services/media_storage.go`
- `backend/services/oss_storage.go`
- `backend/services/dual_storage.go`
- `backend/services/dual_storage_test.go`
- `backend/handlers/agreement.go`
- `backend/handlers/agreement_gate.go`
- `backend/handlers/agreement_3164_test.go`
- `backend/handlers/payment_calculate.go`
- `backend/handlers/media_oss_backfill_test.go`
- `backend/handlers/order.go`
- `backend/handlers/wechatpay_prepay.go`
- `backend/handlers/warehouse.go`
- `backend/main.go`
- `backend/handlers/testfixtures/db.go`

**PC 后台**

- `frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`
- `frontend-pc/src/pages/admin/agreement/AgreementReview.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/tests/agreementAdminWiring-3164.test.mjs`

**移动端（H5 共享页）**

- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages/AgreementSign.jsx`
- `frontend-mobile/src/pages/agreement-sign/index.tsx`
- `frontend-mobile/src/pages/Payment.jsx`
- `frontend-mobile/src/pages/ShippingInterface.jsx`
- `frontend-mobile/src/app.config.ts`

**移动端（weapp 独立副本，Rev 2 对等）**

- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/payment/Payment.jsx`
- `frontend-mobile/src/pages-weapp/agreement-sign/index.tsx`
- `frontend-mobile/src/pages-weapp/agreement-sign/index.config.ts`

**移动端测试**

- `frontend-mobile/scripts/page-smoke/agreement-3164.test.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-picker-3164.test.jsx`（**Rev 3 新增**：weapp 取图来源 spec；`env.isMiniProgram` 模块加载时求值，需独立文件先设 `window.__wxjs_environment` 再 `vi.resetModules()` + 动态 import）

**核心文档**

- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/spec/features.md`
- `docs/cases/lease.md`

**证据与工具**

- `scripts/verify-3164.sh`
- `docs/evidence/3164/plan.md`
- `docs/evidence/3164/evidence.json`
- `docs/evidence/3164/pre-ready-3164.json`
- `docs/evidence/3164/claim-base.json`
- `docs/evidence/3164/api-endpoints.txt`
- `docs/evidence/3164/R1-template-lifecycle.txt`
- `docs/evidence/3164/R2-instance-render.txt`
- `docs/evidence/3164/R3-upload-review.txt`
- `docs/evidence/3164/R4-gate.txt`
- `docs/evidence/3164/R5-pc-admin.txt`
- `docs/evidence/3164/R6-mobile.txt`
- `docs/evidence/3164/R7-docs.txt`
- `docs/evidence/3164/R9-signed-download.txt`

### Workload

- Size: L
- Basis: 22 个后端文件（3 新增模型/服务/handler + 2 迁移 + 1 存储读取链 4 文件 + 6 接线 + 2 测试类 + `payment_calculate.go` + `media_oss_backfill_test.go`）+ 6 个 PC 文件 + 6 个 H5 共享移动端文件 + 4 个 weapp 独立副本文件 + 2 个 page-smoke 测试（Rev 3 新增 weapp 取图 spec）+ 4 份核心文档 + 1 个证据 runner；1 个迁移（3 表）、**11 个新端点**（Rev 3 增补签署件鉴权下载）、3 个门禁接线点、**9 条证据行**（R9 新增；R6 覆盖 H5 + weapp 两组 render + 取图来源 spec）；无跨仓依赖（Rev 3 新增登记 1 个路径：`frontend-mobile/scripts/page-smoke/agreement-picker-3164.test.jsx`；实现落点全部在既有清单内）
- Confidence: medium（docx run 拆分替换、weapp 双副本对等 + 取图来源对等、门禁 fail-closed 的错误注入是主要实现风险；R2/R4/R6/R9 的 fixture 已把这些前移成可判红的断言）

## Input Truth & Tool Preflight

- **Source of truth**：端点唯一权威 = `backend/main.go` 路由注册（`scripts/api-endpoint-check.sh --extract`）；表结构唯一权威 = `backend/database/migrations/`；订单/乐器/担保人真值 = `orders` / `instruments` / `order_guarantors`+`guarantors`（渲染快照只读，不回写订单）。
- **差异核对**：Issue 建议「新增业务码如 `40320`」与实际冲突——`40320` 已是支付分档位码（`credit_gate.go:45`），本计划改用空闲的 `40330`（全仓 0 命中）。Issue 建议「服务端生成 PDF 或前端填模板」，本计划按 D2 选 **服务端生成 `.docx`**（理由见表内 D2），PDF 相关为 Out of Scope。
- **损坏输入拒绝规则**：模板非 `.docx` / 非 zip / 缺 `word/document.xml` / 缺必需 token / 超 20MB → `400+40003`（不落库）；签署件 magic 字节非 PDF/JPEG/PNG（改扩展名冒充）/ 超 10MB → `400+40003`；未知订单/越权 → `404/403`；审核缺 reason（驳回）→ `400+40002`。
- **工具预检（docx）**：只处理 `word/document.xml` 与 `word/header*.xml`/`word/footer*.xml`；**盲区**＝文本框（`w:txbxContent` 内仍是 `w:t`，可覆盖）、域代码 `w:instrText`、内容控件 `w:sdt` 嵌套（同样落在 `w:t`，按同一拼接算法覆盖）、图片内文字（不覆盖，需模板作者避免）。runner 的 R2 先输出 `replaced`/`unresolved` 清单再断言，保证「替换了什么」可读。
- **工具预检（weapp）**：`npm run build:weapp` 产物探针（`grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' dist-weapp --include='*.wxml'`，排除 `base.wxml`）必须为空；页面级 render 证据用 page-smoke，不用「构建通过 + 字符串存在」代替。
- **双副本识别（Rev 2）**：`pages-weapp/<page>/index.tsx` 若 `import X from './X'` 则存在 weapp 独立副本（本单涉及 `order-detail` 与 `payment`），只改 `src/pages/*.jsx` 不会进入 weapp 产物；验收必须逐副本核对，`scripts/h5-weapp-parity.sh` 的机械快照仅作差异观测，不作为行为等价证据。
- **工具预检（页面分工）**：page-smoke 已覆盖 `pages-weapp/order-detail` 与 `pages-weapp/payment`（`docs/ops/page-smoke.md:16-27`）；R6 的 weapp 用例直接 `import` 副本组件（参照 `scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx` 的 weapp 渲染方式），不用 H5 路由冒充 weapp。
- **读取路径真值（Rev 3）**：签署件/实例/模板三类下载的唯一合法读路径 = `MediaStorage.Read`（`media_storage.go:32`）+ `writeAgreementDownload`（`agreement.go:1027`）；静态 `/uploads`（`main.go:1384`/`:1412`）**只**用于非敏感的展示图，不得承载签署件。R9 以「响应头 = `signed_mime`」与「载荷无存储路径」两点交叉证明既有读路径。
- **错误注入可控性（Rev 3）**：`gorm.ErrRecordNotFound` 与真实 DB 错误必须可区分——R4 用 `sqlDB.Close()` 注入真实错误（不是删表、不是 mock），R2 用删除必需真值行注入业务缺失；两者都不依赖时间/并发，可重复执行。
- **weapp 分支可测性（Rev 3）**：`env.isMiniProgram` 在模块加载时求值（`browser.js:255`），故 R6 取图证据必须用独立 spec + `vi.resetModules()`（见 B7）；同一 spec 内先设 `window.__wxjs_environment` 再 import，避免静态断言冒充运行时。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 新建 `agreement` 抽象（`agreement_templates` / `order_agreements` / `agreement_review_logs`），**不复用** `ElectronicContract`（后者是支付后生成的电子合同，无版本/审核/签署件语义） | Architect | 本计划接受即锁定 | 若把签署件塞进 `ElectronicContract`，会与其既有写入点（`user_rental.go:950`/`:1394`）产生双语义字段 → 拒收，另立 Issue |
| D2 模板格式与实例产物 = **`.docx`（服务端占位符填充，输出 `.docx`）**；`.pdf`/`.doc` 上传显式拒绝并提示另存为 `.docx`；服务端 PDF 生成/PDF 模板填充不在本单 | Architect（Owner 可改判） | 本计划接受即锁定 | 仓内 PDF 生成走 core font（中文不可靠，`internal/service/pdf.go:21`）且无 PDF 解析/填表库；改走 PDF 需引入 pdfcpu/字体嵌入 → 文本提取与字体授权均为新决策，另立 Issue，不在本单追补 |
| D3 门禁唯一判定 = `backend/handlers/agreement_gate.go`（对齐 `credit_gate.go` 形态）；业务码 `40330`；`CalculatePayment` 只回显不拦截；取消/关闭订单 `required=false` | Architect | 本计划接受即锁定 | 若在 3 个支付/发货入口各写一份判定，或继续用 `40320`，会与支付分门禁混淆且前后端各写一套 → 拒收 |
| D4 适用范围 = `deposit_tier`（`scope_value ∈ full|reduced|zero|all`）；模板为**平台级**（无 tenant 维度）；同一 scope 同时只有一个启用版本（enable 自动停旧，DB 部分唯一索引兜底）；订单首次触达即冻结模板版本，启用新版不影响已冻结订单 | Architect | 本计划接受即锁定 | 若模板按租户隔离或允许并存多启用版本，「停用后新订单不引用旧版本」「留痕可追溯」不可判定 → 需产品决策另立 |
| D5 签署件大小 ≤10MB、**页数不设服务端上限**（无 PDF 解析库，不引入页数解析）；上传人 = 订单承租人（担保人无平台账号，线下签字后由承租人上传） | Architect（Owner 可改判） | 本计划接受即锁定 | 若要求服务端页数校验，需引入 PDF 解析依赖 → 另立；若要求担保人独立账号上传，属账户体系变更 → 另立 |
| D6 PC UI 证据形态 = `evidence_type: static` + **Owner 豁免**（`frontend-pc` 无渲染测试运行器，仅 `node --test` 源码接线断言；沿用 #2998 D6 / #2674 D9 / #2703 D6 先例） | Architect + Owner | 本计划接受即锁定（UI static exemption） | 若不豁免，PC 两页无合法 render 证据形态 → 本单无法收口；替代方案是给 `frontend-pc` 引入 vitest+jsdom（工具链变更，另立 Issue） |
| D7 模板管理权限复用平台位 `banner:manage`（`cus_perm` 位 0–31 已满，新增位需 IAM 侧扩位＝跨仓）；审核权限 = `order:update` + `ExplicitTenantScope` | Architect | 本计划接受即锁定 | 新增 `agreement:manage` 位需要 beaconiam 侧位图扩位与角色模板刷新 → 跨仓依赖，本单不引入；若 Owner 要求独立权限码，另立并 depend |
| D8 协议件合规留存：`agreement_template` / `agreement_instance` / `agreement_signed` 三个 `media_assets.source_type` **豁免媒体 GC**（对齐 `face_capture` 豁免） | Architect | 本计划接受即锁定 | 不豁免时，重复上传后的旧签署件与停用模板文件会在 grace 期后被删，违反「会计/合规保留」→ 拒收 |
| D9 交付形态 = 单 Issue 四阶段（P1 后端 → P2 PC → P3 移动端 → P4 文档），不拆子 Issue | Architect | 本计划接受即锁定 | 若 Owner 要求拆为子 Issue，按 `## 0. 范围裁定` 的 P1 / P2+P3 / P4 三单拆分并 `holdon.sh hold --self-block --require-done`；矩阵行与合同行整行下沉，不重写 |
| D10 存量订单不追溯：仅新触达（有适用启用模板且处于 `reserved`/`paid`/`pending_shipment`）的订单要求协议 | Architect | 本计划接受即锁定 | 若要求历史订单补签，需要独立回填任务（含通知与豁免口径）→ 另立 |
| D11 weapp **双独立副本对等**（`pages-weapp/order-detail/OrderDetail.jsx` 协议卡片、`pages-weapp/payment/Payment.jsx` `40330` 页内对话框）纳入本单，Packets D1 取方案 A；不新登记 `docs/cases/h5-weapp-differences.md` | Architect | 本计划接受即锁定 | 若不纳入：weapp（主客户端）顾客既看不到下载/上传入口，也未签协议被 `40330` 拦住且无「去签署」入口 → 支付核心流程在 weapp 端**走不通**（AGENTS.md 核心流程可达性 → REJECT）；若走方案 B（Out of Scope + 差异登记），必须在同一 Issue 内把 `docs/cases/h5-weapp-differences.md` 加进 Files 并建收敛 Follow-up，本 Rev 不采用 |
| D12 签署件读取 = **新增第 11 个鉴权端点**（`userOptionalAuth` + `loadAgreementOrder` 归属校验 + `MediaStorage.Read`），载荷只下发 `has_signed_file`/`signed_file_name`/`signed_sha256`，**不下发任何存储路径**（`signed_file_url` 与 `agreementSignedURL` 删除） | Architect | 本计划接受即锁定 | 保留下发 `/uploads/media/<key>` 等于把含签名/个人信息的合规材料置于无鉴权静态路由（`main.go:1384`/`:1412`）→ 审计 Bug 1，拒收；若 Owner 要求「公开可下载」，须另立并附合规评估 |
| D13 weapp 取图来源 = **图像入口 `Taro.chooseImage`（`sourceType: ['album','camera']`）+ PDF 入口 `Taro.chooseMessageFile`** 双入口；H5 维持单入口（`input[type=file]`）。保留原 testid `agreement-sign-choose` 语义为图像入口，新增 `agreement-sign-choose-pdf` | Architect | 本计划接受即锁定 | 仅 `chooseMessageFile` 时相册/拍照不可选（会话文件才算），weapp 主客户端「上传签字件」步骤实际不可达 → 审计 Bug 2，拒收 |
| D14 门禁 **fail-closed**：`AgreementRequirementFor` / `AgreementStatusFor` / `AgreementGateError` 增加 error 返回；`gorm.ErrRecordNotFound` = 无需协议，其它 DB 错误 = 显式失败（三入口与 `CalculatePayment` 均 `500`，不写状态、不回显猜测态） | Architect | 本计划接受即锁定 | 把 DB 错误折叠成「无模板」会静默放行支付/发货（fail-open），与 `identity_gate`/`credit_gate` 的拒绝口径相反 → 审计 Bug 4，拒收 |

## Out of Scope

- 第三方电子签接入（e签宝/法大大等）——产品已确认 MVP 用「下载 + 扫描件」。
- 差额档的资格判定与担保人数量口径（另立 Issue，依赖本单）。
- **PDF 模板与 PDF 实例输出**（D2）——如需，另立（含 pdfcpu/字体嵌入/文本提取决策）。
- 自提（`POST` `/api/orders/:id/pickup`）与中转段发运（`TransitOrderShip` / `ForwardingSession`）的协议门禁——本单只覆盖 `PayOrder` / `PrepayOrder` / `UpdateShipping` 三入口。
- 存量订单协议回填/补签（D10）。
- 担保人独立账号体系与担保人自助上传（D5）。
- `frontend-pc` 引入渲染测试运行器（D6 的工具链变更）。
- 预生产/生产的任何写操作与部署回执（由 Owner 授权的部署侧跟踪单承担）。
- **不新增** `docs/cases/h5-weapp-differences.md` 条目：本单 D11 取「完全对等」，weapp 与 H5 的协议能力无行为差异；若后续实现发现无法对等（例如 weapp 无法 `openDocument` 某 docx），必须先回 Architect 改判为方案 B（登记差异 + Follow-up），不得静默留差异。
- weapp 侧「协议」以外既有差异（支付 Native/JSAPI 等，见 `docs/cases/h5-weapp-differences.md` A2/C1）不在本单处理。

## Core Update

> Issue 正文含 `## 文档同步（Core Update）`，本单为 `[Core Update Required]`；核心文档变更**先于**代码变更合入（同一分支内按 P4 之前先落文档亦可，但证据 R7 必须在实现后重跑）。

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|----------|----------|----------|------|
| `docs/spec/api/api.md` | 无「担保协议」章节；`40310`/`40320` 只在 `§1`/`§六` 零散记录、无 `40330`；无模板/签署件接口 | 在「六、订单模块」内新增 §「担保协议（#3164）」：**11 个**端点（方法/权限/请求体/响应体/错误码，含 Rev 3 的签署件鉴权下载端点）、`agreement_status` 五态机、token 词表（`{{order_no}}` 等 15 项）、模板与签署件的类型/大小限制、`40330` 业务码与 `40310`/`40320` 的并列关系；并注明订单载荷只下发 `has_signed_file`（无存储路径） | 端点与业务码必须以 api.md 为唯一契约源，否则前端/审计各写一套（#2772 教训） |
| `docs/spec/ui/ui.md` | §2.11 顾客订单详情无协议区；员工端无协议审核页；无 40330 门禁文案 | §2.11 追加「担保协议」卡片（状态标签/下载协议/上传签字件/驳回原因）；新增员工端审核页小节（队列、预览、通过、驳回原因必填；**预览签字件经鉴权下载端点，不得使用公共静态 URL**）；新增「协议门禁交互」小节（40330 → 页内对话框，禁止全局跳转，对齐 #3004）；并与 §2.15 电子合同加一句区分说明 | 入口/状态/文案是可达性审计的第一判据（AGENTS.md 前端流程可达性） |
| `docs/spec/features.md` | 差额档（reduced）只写「需 ≥2 位担保人」，无协议材料清单 | 在差额档三场景说明处追加材料清单：启用中的协议模板 → 服务端生成的实例 → 担保人签字扫描件 → 员工审核通过；并写明「未 approved 禁止支付、禁止发货」 | 产品规则必须在功能规格里可查，否则后续差额档整合 Issue 无权威口径 |
| `docs/cases/lease.md` | 差额流程无协议步骤 | 追加步骤序列：订单详情下载实例 → 担保人签字 → 上传扫描件 → 状态 `pending_review` → 员工审核（通过/驳回）→ `approved` 后可支付/发货；含驳回后重传与取消订单不要求协议两个分支 | 用例文档是验收口径来源，缺步骤会让实现与验收漂移 |

## Checks（selector 结果，Checks-Index: v1）

- 选择器（Rev 3 重跑）：`bash scripts/select-checks.sh --tags "feature,code:go,code:js,db-migration,api-contract,doc,role-multi" --files "<本单 Files>" --list`
- 选中模块（必读）：`prompts/checks/light-heavy.md`、`prompts/checks/verification-matrix.md`、`prompts/checks/plan-completeness.md`、`prompts/checks/api-path-check.md`、`prompts/checks/contract-check.md`
- `WARN:CHECK_UNKNOWN_TAG feature` / `WARN:CHECK_UNKNOWN_TAG db-migration` / `WARN:CHECK_UNKNOWN_TAG role-multi` / `WARN:CHECK_UNKNOWN_TAG code:react`：选择器无这些标签映射 —— 本计划以 `code:js`（前端验收口径）、`code:go`（后端口径）与 `migration-audit` 的等价人工步骤（迁移 up/down 成对 + `schema_migrations` 版本 + `defaultMigrationArtifacts` 登记，见 B2）覆盖，**不静默忽略**。
- `WARN:CHECK_CAP dropped=...`：被裁剪模块中与本单相关的三项以计划内联步骤替代 —— `silent-error-check`（B5「上传失败显式报错」+ Rev 3 门禁 fail-closed + 渲染取真值失败显式 500）、`db-migration-check`（B2 三件套登记）、`reachability`（R6 取图来源 + R9 鉴权读路径的运行时断言）。

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3164 --summary-file tmp/pre-ready-3164-summary.md --changed-files tmp/pre-ready-3164-changed.txt --evidence-file docs/evidence/3164/evidence.json --report docs/evidence/3164/pre-ready-3164.json`
- 受影响命令（pre-ready 的 P4 affected-commands）：`bash scripts/verify-3164.sh r1`、`r2`、`r3`、`r4`、`r5`、`r6`、`r7`、`r9`。
- 行级 Go 只跑定向测试：`cd backend && go test ./handlers -run 'Agreement' -count=1` 与 `cd backend && go test ./services -run 'AgreementDocx' -count=1`；编译冒烟 `cd backend && go test ./... -run '^$' -count=1` + `go build ./...`。
- 全量 `go test ./...` 由 develop 波次看板 #2450 承担；本单不本地跑全量（P20：产物不得含全量痕迹）。
- **Work Summary 必含章节**（gate 直接读取 summary，不是 plan）：`### 契约三向核对`（P7：Plan/API ↔ docs ↔ handler/frontend）、矩阵逐行状态（`PASS`/`N/A`，禁 `RISK`）、`### Evidence Contract`（P12）、`### Checks Applied`（P21，本次实际读取的 checks 模块）、`### ASCII 基线归属`（P22，说明 `NEW_ASCII`/`NEW_EXPR` 是否本单引入）。Rev 3 摘要还需说明「第 11 个端点 + 签署件载荷去直链 + weapp 取图双入口 + 门禁 fail-closed」四项的落点，便于 P6 与矩阵行对齐；**并清除渲染器占位结论块**（审计 Bug 6）。
- **迁移复核（P17）**：`20261207001_lease_agreements.up/down` 成对 + `schema_migrations` 版本 + `defaultMigrationArtifacts` 三表登记（B2）。

## 既有断言影响

- 不修改 `backend/handlers/identity_gate.go` 与 `credit_gate.go` 的既有码值与文案；`40310`/`40320` 语义不变，新增 `40330` 与之并列。
- 不修改 `PayOrder` / `PrepayOrder` / `UpdateShipping` 的既有成功路径与既有 400/403 分支语义，只在既有门禁之后**追加**一次 `40330` 判定；`PAYSCORE_ENFORCE=false`（默认）行为不变。
- 不修改 `ElectronicContract` 相关既有用例与 `user_rental.go` 合同接口。
- 不修改媒体 GC 既有删除条件，只**追加**三个 `source_type` 豁免项。
- **Rev 3 翻转 / 改写的既有断言**（逐条清单见上节「Rev 3 被翻转 / 需同步改写的既有断言」）：
  - `frontend-pc/tests/agreementAdminWiring-3164.test.mjs:44`：`preview` 单条不可证伪断言 → `signedViaApi` + `signedNoPublicUrl` 两条独立断言（Bug 1/Bug 5）；
  - `backend/handlers/agreement_3164_test.go:634`：`AgreementStatusFor` 2 返回值 → 3 返回值（Bug 4）；
  - `backend/handlers/agreement.go` 的 `AgreementRequirementFor` 4 个调用点：2 返回值 → 3 返回值（Bug 4）；
  - `frontend-mobile/src/pages/AgreementSign.jsx` weapp 分支：`chooseMessageFile` 单入口 → 图像/PDF 双入口（**保留** `agreement-sign-choose` testid，Rev 2 的 `R6_SIGN_PAGE` 断言继续有效）；
  - 载荷字段 `signed_file_url` → `has_signed_file`（Bug 1；移动端未消费该字段，见现状事实 22）。
- 其余既有断言保持不变；新增测试文件独立命名（`agreement_3164_test.go`、`agreement_docx_test.go`、`agreementAdminWiring-3164.test.mjs`、`agreement-3164.test.jsx`、`agreement-picker-3164.test.jsx`）。

*Model: deepseek/deepseek-flash*




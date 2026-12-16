## Accepted Plan (Rev 4)

Issue: #3427 — [Task] [Split of #3164] 协议模板管理 + 订单实例 PDF 生成与鉴权下载
Checks-Index: v1
Tags: code:go, code:js, api-contract, doc

> **Analyze 上下文（light 节点只读；未运行 go/npm/make/pre-ready，未创建 worktree）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "feature,code:go,code:js,api-contract,doc" --files "backend/handlers/agreement_templates.go,backend/services/agreement_pdf.go,backend/services/agreement_docx.go,backend/main.go,frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx,frontend-mobile/src/pages/OrderDetail.jsx,docs/spec/api/api.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`（baseline 三项 + 2 个内容模块）。
> - `WARN:CHECK_UNKNOWN_TAG feature`：`prompts/checks/index.tsv` 无该标签映射，按 D13 登记，不静默忽略。
> - `WARN:CHECK_CAP dropped=core-doc-check.md,core-update-audit.md,db-migration-check.md,frontend-ui-interaction-check.md,silent-error-check.md,render-smoke-check.md,rich-content-check.md,i18n-scan.md,enum-validation.md,presentation-contract.md,reachability.md,ux-walkthrough.md,...`：未选中即禁止打开，按 §12 末行执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`。
> - 本轮只读：`gh` / `git show|ls-tree|grep` / `grep` / `sed` / `ls` / `file` / `python3`（字体表结构）与 `/usr/share/fonts`、`ssh cadenza|work` 的 `fc-list` 只读探测；未运行 `go build` / `go test` / `npm` / `make` / 全量 pre-ready，未提交任何代码。
> - Rev 4 只读复核（comment #13/#15）：`git show origin/develop:backend/handlers/agreement.go` 实测 `selectAgreementTemplate` 已是「存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`」；`git merge-base --is-ancestor af39ca57c origin/develop` → 0（#3481 合入在 `origin/develop` 与 `origin/issue-3427` 基底 `b72762700` 内）；`git show origin/issue-3427:docs/spec/api/api.md` 实测 §6.19 L4319 仍写旧口径、§6.18 末尾仍有「后续单…合入后由对应单补齐」过期备注；`scripts/verify-3427.sh:267-268` 仍固化 `无档位优先`/`#3481` 未来时表述。

---

### Rev 4 变更摘要（Plan Gap 响应：Round 1 Audit Bug 1/2/3；矩阵/合同仍 12 行，R8/R9/R11 增断言 token）

| 编号 | 触发证据 | 修订 | 影响面 |
|------|----------|------|--------|
| A8 | Round 1 Audit Bug 1 + Comment #15 Investigation Packet：分支基底 `b72762700` 已含 #3481（`af39ca57c`），`selectAgreementTemplate` 实际为「存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`」，但计划 D17/D19、api.md §6.19 L4319、`scripts/verify-3427.sh:267-268` 仍固化旧口径/未来时 | 修订 **D17/D19** 为当前真实共享口径（#3481 已合入，非 follow-up/未来时）；§1 事实 18 同步刷新；§5 api.md 要求登记实际口径并清理 §6.18 末尾过期「待补齐」备注；R11 契约行/负例与 runner `r11` 断言改为检查实际口径 + `#3481` 已合入，并新增 `R11_API_SECTION618_STALE_NOTE_CLEAN=1` 断言 §6.18 过期备注已清理；保留 6 端点 / `40900` / docx-only / 私有存储 / 拒绝口径既有断言 | D1 / D17 / D19 / §1 / §4 / §5 / R11 / §10 / §11 / §12 / Workload |
| A9 | Round 1 Audit Bug 2（PC 模板下载失败吞后端 `message`）与 Bug 3（weapp `downloadFile` catch 丢 `errMsg`） | D9/D16 明确错误可见性口径（PC 下载非 2xx 读取并展示后端 `message`；weapp catch 保留 `err?.errMsg \|\| err?.message` 可诊断信息）；R8/R9 契约行与负例新增失败路径断言 token（`R8_ERROR_DIAGNOSTIC=1`、`R9_DOWNLOAD_ERROR_MESSAGE=1`），修复轮需同步 runner/用例并重生成 R8/R9 证据；Low 项（模板上传事务失败留孤儿私有对象）纳入 §4 H 清理要求 | D9 / D16 / §4 H/M/N/P / R8 / R9 / §9 / §10 / §12 / Workload |

### Rev 3 变更摘要（历史：Plan Gap 响应，D17 对齐 #3428 合入实现；已被 Rev 4 的 A8 覆盖）

| 编号 | 触发证据 | 修订 | 影响面 |
|------|----------|------|--------|
| A7 | Comment #8 Plan Gap：`origin/develop:backend/handlers/agreement.go:92-118`（#3428 已合入 `158e6209b`）`AgreementRequirementFor` 实际为 `Order("version DESC").First(&template)`，**无档位优先、无 `enabled_at DESC` 次级排序**；#3428 已 `status:done` 关闭 | 修订 **D17**：实例模板选择**接受并只消费** #3428 现有口径（`scope_value ∈ {order.deposit_tier,'all'}` 且 `is_enabled`，按 `version DESC` 取一条，再按 #3428 D4 存量豁免判定）；删除「tier 优先 / 无顺序即 plan_gap」要求；不修改 #3428 文件、不复制第二套选择查询。§5 api.md 须登记该选择口径（R11 新增 token `R11_API_TEMPLATE_SELECTION=1`）。排序确定性改进（tier 优先 / `enabled_at DESC` / 豁免不遮蔽候选）另立 **follow-up #3481**（D19，非阻塞）；同步刷新 §1 事实 1/2/4/14/16/18（#3428 已合入） | D1 / D17 / D19 / §1 / §5 / R11 / §10 / §11 / §12 / Workload |

### Rev 2 变更摘要（历史：R1 已接受，本轮只补实测缺口，矩阵/合同仍 12 行）

| 编号 | 触发证据 | 修订 | 影响面 |
|------|----------|------|--------|
| A1 | `docs/topics/media/oss.md:46`「微信公众平台 downloadFile 合法域名 … **⏳ 待办**」；`docs/topics/wechat/weapp.md:192-198` 白名单表只列 request/uploadFile = `wx.cadenzayueqi.com`，downloadFile 只列 OSS 域/自定义域 | 新增 **D16 weapp 下载通道与域名白名单前置**；D12 追加第 ④ 项（人工在微信后台把 API 域加入 downloadFile 合法域名）；ui.md 章节须写明该前置；R8 行尾补「真机域名白名单属 D12」 | D12 / D16 / D9 / §5 / R8 |
| A2 | `#3428` 计划 §153：`AgreementRequirementFor` 返回 `(*AgreementTemplate, bool, error)`，`scope_value ∈ {tier,'all'}`，**未定义 tier 与 `all` 同时启用时的选择顺序**；本单 R3 的 seed 只说「启用 docx 模板」未指定 scope | 新增 **D17 模板选择唯一来源 + 平局决胜**（tier 优先于 `all`；不得自建第二套选择逻辑）；R3/G0 明确 seed 用订单档位 `scope_value=reduced`，R6 的换版场景固定在同一 `scope_value` 内 | D1 / D17 / R3 / R6 / G0 |
| A3 | Issue 正文验收原文「未登录 / 非本人 / 跨商户请求下载 → 401/403」；本计划 R5 断言 `401/404/404`（与 #3428 R4「他人 404 防枚举」同口径） | 新增 **D18 拒绝口径**：匿名 401，越权/跨租户/无本地用户一律 404（防枚举）；api.md 章节按此写「401 / 404」，避免审计按 Issue 字面（401/403）判偏差 | D18 / R5 / §5 api.md |
| A4 | `docs/spec/api/api.md` 400/403/404 族文案规则（#2639/#2771/#1675）与 `docs/ops/ascii-message-baseline.txt`「增量冻结（禁止新增）」；`40900` 已是既有冲突族（`backend/handlers/merchant.go:650`） | 明确 **`40900` 是复用既有码位，不是新增码位**；新增 handler 的 `message` 必须是中文业务文案（不新增 ASCII 基线条目、不改基线文件） | D8 / §4 H/I / §5 api.md |
| A5 | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx` 是**独立副本（1136 行）**，不是 H5 组件的薄壳（同目录 `pages/order-detail/` 才是薄壳） | 修正 R8 与 G0 的措辞：被测目标是 weapp 副本文件本身，避免「只测了 H5 组件却宣称覆盖 weapp」 | R8 / G0 |
| A6 | 仓库无任何受跟踪字体（`git ls-files | grep -cE '\.(ttf|otf|woff2?)$'` → 0），`.gitattributes` 仅一行 CSS 规则 | 字体属**源资产**（Apache-2.0 + sha256 pin，非构建产物）；新增 `.gitattributes` 规则 `backend/assets/fonts/*.ttf binary`，防止跨平台 EOL/换行转换破坏 sha256 断言 | D5 / §13 Files |


---

### 0. 目标（一句话）

在 **#3428 已落地的三表与私有存储之上**补齐本单唯一能力：后台模板库（上传 doc/docx/pdf、版本自增、适用范围、启停、并发启用冲突 409、历史只读、鉴权下载），以及**订单侧服务端生成的实例 PDF**（含订单号/乐器/租期/金额/承租人/担保人六类要素，首下载即冻结、后续同字节），全部经鉴权端点回字节，公共 `/uploads` 路径一律取不到文件本体。

---

### 1. 现状核对（只读实测，`origin/develop` + 只读探针）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | #3428 已合入 `origin/develop`（`158e6209b`，`status:done`）：`backend/models/agreement.go`、`backend/handlers/agreement.go`、`backend/services/agreement_storage.go`、迁移 `20261213001_order_agreements` 及测试夹具均在树内；本单模板管理/实例能力**仍未存在**：`backend/handlers/agreement_templates.go`、`agreement_instance.go`、`services/agreement_pdf.go`、`services/agreement_docx.go`、模板/实例路由均为空 | `git ls-tree -r --name-only origin/develop`；`git grep -n "agreement_templates\|agreement_instance" origin/develop -- backend frontend-pc/src frontend-mobile/src` → 0 命中 | 模板库/实例 PDF 需新建；**不是**已完成任务 |
| 2 | 本单依赖的结构由 **#3428 唯一 owner** 提供（三表 + `models/agreement.go` + 状态常量 + `AgreementRequirementFor`/`AgreementStatusFor`/`ensureAgreementRow`/`loadAgreementOrder` + 私有存储 `NewSignedAgreementStorage`/`MediaStorage.Read`）；#3428 已合入 `158e6209b` | `gh issue view 3428 --json status -q .status` → `CLOSED`（`status:done`）；`git show origin/develop:backend/handlers/agreement.go` 确认 4 个符号存在（`:92`/`:139`/`:597`/`:650`） | 本单**不得**重复 DDL/模型/常量（跨单契约评论 #3427#1、#3428 D1） |
| 3 | `/uploads` 静态路由**无鉴权**：Go 侧 `Static("/uploads", …)`；nginx 直接 root 服务 `/uploads/`，Go 层 403 拦不住 | `backend/main.go:1369`、`:1397` | 模板与实例文件**必须**写到静态根之外，只经鉴权端点回字节 |
| 4 | 私有存储机制现状（#3428 已扩展）：`privateKeyPrefixes = []string{faceCaptureKeyPrefix, agreementSignedPrefix}`（`agreements_signed/`）；本地私有目录 `AGREEMENT_SIGNED_DIR`（缺省 `./uploads_private`）+ `assertOutsideStaticRoot` 守卫；OSS `STORAGE_MODE=oss/dual` 强制 `OSS_PRIVATE_BUCKET` | `origin/develop:backend/services/oss_storage.go:30-31`；`origin/develop:backend/services/agreement_storage.go:63-96` | 本单把前缀集合再扩（新增 `agreements_template/`、`agreements_instance/`），并在同文件追加 `NewAgreementFileStorage()`（同款守卫） |
| 5 | PDF 生成能力：`github.com/go-pdf/fpdf v0.9.0` 已在 `backend/go.mod`，`backend/internal/service/pdf.go` 已用它产出 PDF；该库提供 `AddUTF8FontFromBytes`（CID 字体子集）、`SetCreationDate`/`SetModificationDate`/`SetProducer`（可确定性） | `backend/go.mod:12`；`$(go env GOMODCACHE)/github.com/go-pdf/fpdf@v0.9.0/fpdf.go:2046`、`:4078`、`:4084` | 无需新依赖；**字体**是唯一外部缺口（事实 6） |
| 6 | **所有目标主机都没有 CJK 字体**：本机 `fc-list \| grep -ciE 'cjk\|wqy\|droid'` → 本机 1（droid 目录可读但未注册）、heavy `ssh work` → `0`、预生产/生产 `ssh cadenza` → `0`（仅 `dejavu`/`font-awesome`）；三台均**无** LibreOffice | `fc-list`；`ls /usr/share/fonts/truetype/` | 中文 PDF 必须**自带字体**；运行时解析系统字体 + fail-closed 会让顾客侧下载在部署前 500（D5 决策） |
| 7 | 字体可复现获取：AOSP `data/fonts/DroidSansFallback.ttf` @ commit `2d8961d99f3aa559dbd4b78b716ab36c456b43e1`，`size=3451900`、`sha256=21b96a0377f067833a93af3082eb28d4ffab7a8cd46bfd513286f1d64b7b0949`、TrueType `glyf`、cmap 含 **format 4**（fpdf 解析器只接受 format 4，`ttfparser.go:216-218`）；许可证 Apache-2.0 | 下载后 `sha256sum` + `python3` 解析表目录；本机与 heavy 均 200 | 可内嵌（`go:embed`），无 ops 依赖（D5） |
| 8 | 订单要素数据齐备：`orders` 有 `order_no/lease_term/monthly_rent/deposit/deposit_tier/start_date/end_date`；担保人经 `guarantors` + `order_guarantors` | `backend/models/models.go:234-282`；`backend/models/guarantor.go:31` | 六类要素可从 DB 直接装配 |
| 9 | #3164 分支已有可复用蓝本：`origin/issue-3164` 的 `backend/services/agreement_docx.go`（531 行，段落/占位符解析，含 `agreementSegmentTexts`）、`backend/handlers/agreement.go`（模板 5 端点 + 实例 docx 生成 + `agreementValuesForOrder`）、`frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`（200 行） | `git show origin/issue-3164:...` | **按能力切割复用**，但需修正三处：实例改为 PDF（Issue 要求）、要素缺失改为显式 5xx（#3164 对担保人查询错误是「可选真值」静默降级）、存储改私有（事实 3） |
| 10 | 端点注册表基线：`bash scripts/api-endpoint-check.sh --extract` → `TOTAL=485`；本单 6 个端点**尚未注册** | `--extract` | 计划内新增端点按「方法 + 路径分写」书写（沿用 #3428 计划先例，避免 pre-accept lint 把未注册端点判未知）；实现后 R11 对抽取块 `--check` 断言未知 0 |
| 11 | 模板管理权限位：cus_perm 0–31 已满，`banner:manage` 为平台配置位，已用于 `/system/banners`；`middleware.RequireCusPerm("banner:manage")` 现成 | `backend/main.go:291-293`；`origin/issue-3164:frontend-pc/src/config/menuPermissions.js` | 模板管理沿用 `banner:manage`（D8），不新增权限位 |
| 12 | 移动端下载能力：`Taro.downloadFile`/`Taro.openDocument` 已在 `Invoice.jsx:54-55`、`MessageDetail.jsx:215-216` 使用，但**未传 Authorization**（鉴权端点直用会 401）；`platform` 层目前只有 `uploadFile` 注入 token，无下载封装 | `git grep -n "downloadFile" frontend-mobile/src`；`frontend-mobile/src/platform/index.weapp.js:85` | 新增 `platform.downloadFile`（weapp 带 header；H5 fetch+blob），共享 jsx 不直连 Taro（D9） |
| 13 | 前端测试基线：`frontend-mobile` 有 vitest + jsdom + `page-smoke`（OrderDetail 可 render：`scripts/page-smoke/verify-warning-bar-pending-3105.test.jsx`）；`frontend-pc` **无** vitest/testing-library，PC 测试惯例是 `node --test` 源码接线断言（`frontend-pc/tests/*.test.mjs`） | `ls frontend-mobile/scripts/page-smoke`、`frontend-pc/package.json` | 移动端行用 `render(` 证据；PC 行用接线断言 + 人工走查（D12），不新增测试依赖 |
| 14 | 文档插入点（#3428 已合入）：`docs/spec/api/api.md:4231` = `### 6.18 担保协议签署件与审核（#3428）`；`docs/spec/ui/ui.md:1545/:1573` = `§2.15a`/`§2.15b`；`docs/cases/lease.md:1099` = `### 差额档担保协议（签署件上传与审核，#3428）`；`docs/spec/features.md:36` = 协议材料链（#3428） | `git show origin/develop:<file> \| grep -n` 实测 | 本单顺延 `### 6.19 担保协议模板与订单实例（#3427）`、ui.md `### 2.15c` + PC `## 三` 模板管理条目、cases/lease.md 与 features.md 在 #3428 段后追加（D14） |
| 15 | `docs/spec/api/api.md` 存量漂移：#3428 实测整份 `--check` 为 OK 440 / 未知 136 | #3428 计划事实 16 | R11 只断言**本单新增章节抽取块**「未知 0 / 合计 6」，全局漂移属 Out of Scope |
| 16 | 兄弟单拓扑：#3429 `## Dependencies` = `#3427` + `#3428`；#3428 已合入并 `status:done`；#3429 当前 `status:holdon` 等待本单 | `gh issue view 3428/3429 --json labels,state` | 本单声明依赖 `#3428`（已满足，§Dependencies），链为 `#3428(done) → #3427 → #3429` |
| 17 | **weapp `downloadFile` 合法域名尚未配置**：`docs/topics/media/oss.md:46` 列为 P0 待办「⏳ 待办」；`docs/topics/wechat/weapp.md:192-198` 白名单表只给 request/uploadFile = `https://wx.cadenzayueqi.com`，downloadFile 一列是「OSS 域 / 自定义域（#1914 P5 起必配）」 | `grep -n "downloadFile" docs/topics/media/oss.md docs/topics/wechat/weapp.md` | 下载走 `Taro.downloadFile` 时，**API 域必须在 downloadFile 白名单**；缺配置时 jsdom 用例仍绿但真机 `url not in domain list` → 列为部署侧前置（D16 + D12 第 ④ 项），不得以 R8 绿代替真机结论 |
| 18 | 模板选择语义由 #3428 已合入实现唯一提供（#3481 已合入 `af39ca57c`，在 `origin/develop` 与 `origin/issue-3427` 基底 `b72762700` 内）：`AgreementRequirementFor(db, order) (*AgreementTemplate, bool, error)`（`origin/develop:backend/handlers/agreement.go:92-156`）取 `scope_type=deposit_tier` 且 `scope_value IN (order.deposit_tier,'all')` 且 `is_enabled=true` 的候选集，经 `selectAgreementTemplate` **先剔除存量豁免不适用候选**（不适用候选不得遮蔽仍适用候选），再按**档位优先（`scope_value = order.deposit_tier` 优先于 `all`）→ `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`** 确定性排序取第一条；同文件 §6.18 L4271 已写明该口径 | `git show origin/develop:backend/handlers/agreement.go`（`selectAgreementTemplate` / `agreementAppliesToOrder`）；`git merge-base --is-ancestor af39ca57c origin/develop` → 0 | 实例必须与「要求签哪份协议」用**同一模板**；本单不得自建选择逻辑，D17 消费该当前口径；#3481 已合入、不是 future follow-up |
| 19 | `40900` 是**既有**冲突码族（商户名/负责人冲突等处已用），不是空码位；新增 handler 的 `message` 受中文文案规则与 ASCII 基线冻结约束 | `grep -rn "40900" backend/handlers/*.go`；`docs/spec/api/api.md` 400/403/404 文案段（#2639/#2771/#1675）；`docs/ops/ascii-message-baseline.txt:3-5` | D8 的「新增 40900」改写为**复用 40900**；新增文案一律中文业务文案，`scripts/scan-ascii-messages.sh` 不得出现本单新文件条目 |

---

### 2. 拆分边界（谁写什么，避免双写）

| 能力 | 归属 | 本单动作 |
|------|------|----------|
| 三表 DDL、`models/agreement.go`（含状态/范围/动作常量）、`db.go` 工件与启动校验、`testfixtures.allTables`、`MediaStorage.Read`、私有存储构造、`AgreementRequirementFor`/`AgreementStatusFor`/`ensureAgreementRow`/`loadAgreementOrder` | **#3428** | **只消费**，不建表、不复制模型/常量/判定 |
| 模板库（上传/版本/适用范围/启停/历史/鉴权下载）、订单实例 PDF 生成与下载、PC 模板管理页、移动端「下载担保协议」入口 | **本单（#3427）** | 新建（消费 §Dependencies 的结构） |
| 签署件上传、审核状态机、待审队列 | #3428 | Out of Scope |
| 未签禁止支付/发货、`40330`–`40333` 门禁码与审计 | #3429 | Out of Scope（本单不占用这些码位） |

---

### 3. 设计（实现前锁定）

#### D1 结构消费（不重复 DDL）

启动即做**前置校验**（#3428 已合入 `158e6209b`，符号已实测存在）：`backend/models/agreement.go` 导出 `AgreementTemplate`/`OrderAgreement` 与常量 `AgreementScopeTypeDepositTier`/`AgreementScopeValueAll`；`backend/handlers/agreement.go` 导出 `AgreementRequirementFor`/`AgreementStatusFor`/`ensureAgreementRow`/`loadAgreementOrder`；`backend/services/agreement_storage.go` 导出 `NewSignedAgreementStorage`。任一缺失或签名不同 → **不就地改名/不补一份**，按 `root_cause: plan_gap` 回 Architect（#3428 D1 同款约束）。`AgreementRequirementFor` 的模板选择已按 Rev 4 D17 锁定为 #3481 合入后的实际共享口径（存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`），本单不修改该文件。

#### D2 模板与实例的私有存储

- key 统一：模板 `agreements_template/<template_id>.<ext>`；实例 `agreements_instance/<order_id>/instance.pdf`（1:1 于 `order_agreements.order_id` 唯一）。
- 私有前缀扩为集合：`privateKeyPrefixes = {"face_captures/", "agreements_signed/", "agreements_template/", "agreements_instance/"}`（改 `backend/services/oss_storage.go` 的 `isPrivate`，语义向后兼容）。
- 本地模式：复用 #3428 的私有目录根（`AGREEMENT_SIGNED_DIR` 族）新增 `NewAgreementFileStorage()`（与 `NewSignedAgreementStorage` 同款路径包含守卫：落在静态根内 → 返回 error，fail-closed）；OSS 模式：私有桶缺失 → error，**禁止**回落公共桶。
- 读取只经鉴权端点（`MediaStorage.Read`）；**任何响应载荷不含 `storage_key`**。

#### D3 模板上传校验（doc / docx / pdf）+ 只有 docx 可启用

| 项 | 规则 |
|----|------|
| 扩展名 | 仅 `.doc` / `.docx` / `.pdf`；其它 → `400` + `40003` |
| magic-byte（不信扩展名） | `.docx` = zip 且含 `word/document.xml`；`.doc` = OLE2 `D0CF11E0A1B11AE1`；`.pdf` = `%PDF-`；不符 → `400` + `40003` |
| 大小 | ≤ 20 MiB（`agreementTemplateMaxBytes`）；超限 → `400` + `40003` |
| 占位符（仅 docx） | 缺 `order_no`/`customer_name` → `400` + `40003` + `data.missing_tokens` |
| 版本 | 同 `(scope_type, scope_value)` 内 `MAX(version)+1`；上传为**未启用草稿** |
| 适用范围 | `full`/`reduced`/`zero`/`all`（默认 `all`）；非法 → `400` + `40002` |
| 可启用性 | **仅 `.docx` 可启用**；`.doc`/`.pdf` 可上传、可列表、可鉴权下载（归档/参考），启用返回 `400` + `40003`「该格式不支持实例生成」 |

> 决策理由：Issue 要求「服务端生成**含订单要素的 PDF**」，而 PDF/`.doc` 无确定性解析路径（仓库无 PDF 解析依赖、三台主机无 LibreOffice）。允许上传但只允许 docx 启用，避免「启用后顾客必然 500」的坏态（D14 记录）。

#### D4 启用唯一性与并发 409

- 端点语义：`replace=0`（默认）→ 同 `(scope_type, scope_value)` 已存在**其它**启用版本 → `409` + `40900`；`replace=1` → 同事务内先停用旧版本再启用目标（`enabled_at=now`、旧版本 `disabled_at=now`）。
- 并发：事务内 `SELECT pg_advisory_xact_lock(hashtext(scope), hashtext('agreement_templates'))` 串行化同适用范围；DB 部分唯一索引（#3428 建）为兜底，`23505` 映射 `409` + `40900`。
- 可判定：8 个并发 `replace=0` 启用 8 个不同草稿 → **恰 1 个 200、其余 409**（R2）。
- 停用：`is_enabled=false`、`disabled_at=now`，`enabled_at` 保留；历史版本不删除（只读可查）。

#### D5 实例 PDF 渲染管线（纯函数 + 绘制分离）

```
template bytes(docx) ──ParseAgreementParagraphs──▶ []string 段落文本（含 {{token}}）
values(六类要素)     ──FillAgreementValues──────▶ []string 已填文 + unresolved[]
                     ──PaintAgreementPDF───────▶ []byte PDF（fpdf + 内嵌 CJK TTF）
```

- `ParseAgreementParagraphs`：复用 `agreement_docx.go` 的段落/segment 解析（`word/document.xml` + `header*/footer*`，段落内多 run 拼接；表格内段落按行序展平）；纯函数、无 DB。
- `FillAgreementValues`：`{{token}}` 白名单替换（`AgreementTokenKeys`）；**未知 token 原样保留**并进 `unresolved`（写日志，不静默删除）。
- `PaintAgreementPDF(templateTitle string, version int, lines []string, meta)`：A4、20mm 页边距、CJK 字体、自动换行/分页；页脚含「订单号 / 模板版本 / 实例 sha256 / 生成时间」；`SetCreationDate/SetModificationDate` = 实例冻结时间、`SetProducer("TuneLoop", true)` → 同输入两次渲染**字节一致**。
- **字体内嵌**：`backend/assets/assets.go`（新包）`//go:embed fonts/DroidSansFallback.ttf` → `assets.AgreementCJKFont`；`backend/assets/fonts/{DroidSansFallback.ttf,README.md,LICENSE-APACHE-2.0.txt}`，README 记录上游 URL（pin 到 commit `2d8961d9`）、`size=3451900`、`sha256=21b96a03…b0949`、Apache-2.0。可选 `AGREEMENT_PDF_FONT` 覆盖（运维换品牌字体），缺省用内嵌。
- **字体属源资产、非构建产物**（A6）：仓库当前无任何受跟踪字体（`git ls-files | grep -cE '\.(ttf|otf|woff2?)$'` → 0），本单新增的是**带许可证与 sha256 pin 的输入资产**，不属于「二进制/构建物/本机文件」禁令所指对象；仍须在 `backend/assets/fonts/README.md` 记录来源与校验方式，并新增 `.gitattributes` 规则 `backend/assets/fonts/*.ttf binary`，避免换行/EOL 转换改变字节导致 sha256 断言与 `go:embed` 内容在不同平台不一致。
- **零依赖**：不引入新 library、不加 LibreOffice、不读系统字体。
- P0 预检（`/work` 第一步）：先落一个最小用例证明 fpdf + 内嵌字体能产出中文 PDF（`%PDF-` 且含 `/FontFile2`）；失败 → `plan_gap`，**不自行换库/换字体**。

#### D6 实例冻结与幂等

- 首次下载：装配要素 → 渲染 → 私有存储 `Upload` → `ensureAgreementRow`（#3428）+ 写 `instance_storage_key`/`instance_sha256`/`instance_generated_at`/`template_id`/`template_version`/`template_snapshot`。
- 再次下载：`instance_storage_key` 存在 → `MediaStorage.Read` 原字节返回（**不重渲染**）；读失败 → 重新渲染并覆盖（同字节，日志留痕）。
- 模板停用/换版**不影响**已冻结实例（`template_version` 不变）；新订单使用当前启用版本。

#### D7 要素完整性 fail-closed（相对 #3164 蓝本的**刻意收紧**）

| 失败形态 | 结果 |
|----------|------|
| `orders`/`users`/`instruments`/`tenants` 任一读取失败（含行不存在） | `500` + `50000`，不落盘 |
| 担保人查询失败（DB 错误） | `500` + `50000`（**不再**沿用 #3164 的「可选真值」静默降级） |
| 档位要求担保人（`reduced`）但实际 < 2 位 | `500` + `50000`（数据不完整，不出空字段文书） |
| 六类要素任一为空（订单号/乐器 SN/租期/月租/押金/承租人姓名） | `500` + `50000` |
| 无适用启用模板 | `404` + `40400`（业务上不可下载，非数据错误） |
| 渲染/存储失败 | `500` + `50000`（禁止空体 200） |

#### D8 端点（本单 6 个；方法 + 路径分写）

| # | 端点（路径） | 方法 | 组 / 权限 | 行为 |
|---|--------------|------|-----------|------|
| 1 | `/api/admin/agreement-templates` | GET | `authRequired` + `banner:manage` | 列表（含历史版本、`is_enabled`/`enabled_at`/`disabled_at`/`file_sha256`/`token_set`），分页 |
| 2 | `/api/admin/agreement-templates` | POST | 同上 | multipart `file`+`scope_value`+`title`；按 D3 校验；落草稿 |
| 3 | `/api/admin/agreement-templates/:id/enable` | POST | 同上 | `replace=0\|1`；按 D4（409 冲突） |
| 4 | `/api/admin/agreement-templates/:id/disable` | POST | 同上 | 停用（历史只读） |
| 5 | `/api/admin/agreement-templates/:id/file` | GET | 同上 | 鉴权回模板原件（doc/docx/pdf，`Content-Disposition` 原名） |
| 6 | `/api/orders/:id/agreement/instance` | GET | `userOptionalAuth`（顾客本人 / 本租户员工；复用 #3428 `loadAgreementOrder`） | 生成/取回实例 PDF（按 D5/D6/D7） |

业务码：复用 `40002`（参数/格式非法）、`40003`（文件类型/大小/占位符）、`40100`、`40300`、`40400`、`50000`；模板启用冲突**复用既有 `40900`**（现有冲突码族，不新占码位；配套 `message` 用中文业务文案，**不占用** #3429 的 `40330`–`40333`）。

#### D9 前端

- **PC 模板管理**（平台级）：`frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx` — 列表（范围/版本/标题/格式/大小/sha256 短值/启用态/时间）、上传（`accept=".doc,.docx,.pdf"`）、启用（409 → 二次确认弹窗 → `replace=1` 重发）、停用、鉴权下载（`fetchBlob`）；**错误一律展示后端 `message`**：下载失败时（非 2xx）必须读取响应体 JSON `message` 并转为页面可展示的错误（`agreementAdminApi.download`/`fetchBlob` 或页面 catch 统一解析，不得仅抛固定「导出失败/模板下载失败」吞掉后端 40003/40400/50000 文案）。
  - 接线：`api.js` 新增 `agreementAdminApi`（`list/upload(FormData)/enable(id,{replace})/disable/download`），`menuPermissions.js` 新增 `AGREEMENT_TEMPLATE_PERMISSION = { cusPermCodes: ['banner:manage'] }`，`App.jsx` 菜单项 + 路由 `/system/agreement-templates` + 面包屑，三处共用同一常量。
- **移动端下载入口**（顾客 + 员工共用同一订单详情）：在 #3428 已加的「担保协议」卡片内加「下载担保协议」按钮（`required && template` 才渲染）：
  - `platform` 新增 `downloadFile({ url, headers, fileName })`：weapp = `Taro.downloadFile({url, header})` → `Taro.openDocument({filePath, fileType:'pdf'})`；H5 = `fetch(url,{headers})` → `blob` → `<a download>`（不进 JSX 原生标签，遵守 weapp 探针规则）。
  - **weapp 域名前置（A1/D16）**：`Taro.downloadFile` 只允许 `downloadFile 合法域名`（`docs/topics/wechat/weapp.md:194`），而 API 域 `https://wx.cadenzayueqi.com` 目前**只在 request/uploadFile 白名单**里，downloadFile 白名单仍是 `docs/topics/media/oss.md:46` 的 P0 待办。故 weapp 真机可用性依赖人工配置（D12 第 ④ 项），R8 只证明「带 Authorization 调 downloadFile + openDocument」，**不证明域名放行**；失败文案沿用后端 `message` / 本地可诊断提示，不静默吞掉。
  - 鉴权：由 `services/api.js` 的 `downloadOrderAgreement(orderId)` 统一注入 `Authorization: Bearer <token>`（**禁止**裸 `Taro.downloadFile(url)`，那是现有 `Invoice.jsx` 的旧缺口，本单不复制）。
  - 失败展示后端 `message`；`required=false` 不渲染卡片/按钮。

#### D10 分阶段 gate（禁止压一次提交）

| 阶段 | 交付面 | 完成判据 |
|------|--------|----------|
| P0 | 字体/PDF 可行性最小用例 | `go test ./services -run '^TestAgreement3427PDFFont$'` 绿 |
| P1 后端 | 模板 5 端点 + 实例端点 + 存储/渲染/校验 + 定向测试 | R1–R6、R12 绿 |
| P2 移动端 | platform 下载封装 + 订单详情入口 + page-smoke | R7、R8、R10 绿 |
| P3 PC | 模板管理页 + 接线 + 接线测试 | R9 绿 |
| P4 文档 | api/ui/cases/features | R11 绿 |

#### D11 证据两遍

`verify_lib_finish` 每次对账全部 12 行，首遍必有未落盘行判 FAIL（预期）；以第二遍（产物齐备、树干净）为验收值；产物先落 `tmp/` 再 `cp`（避免 tracked 截断导致 `dirty=true`）。

#### D12 人工/部署侧项（不写成矩阵 PASS）

① weapp 真机「下载担保协议 → 微信内置预览打开 PDF」；② PC 模板管理页真实点击走查（上传→启用冲突→替换→停用→下载）；③ 预生产启用真实模板并下载一次真实订单实例；④ **（Rev 2 / A1）微信公众平台「开发管理 → 开发设置 → 服务器域名 → downloadFile 合法域名」加入 API 域**（生产 `https://wx.cadenzayueqi.com`，预生产 `https://prewx.cadenzayueqi.com`）——该配置当前是 `docs/topics/media/oss.md:46` 的 P0 待办，纯人工后台操作；未配置时 weapp 下载表现为 `downloadFile:fail url not in domain list`（不是代码缺陷，也不得回退成 `/uploads` 直链）。四项在 review PASS 时经 `scripts/ops-followup.sh --comment --origin 3427 ...` 挂到验收清单（#452），不创建裸跟踪单。

#### D13 检查模块与人工步骤

selector 输出见计划头；`WARN:CHECK_UNKNOWN_TAG feature` 在此登记；未选中模块的内联最小步骤见 §12 末行 `SKIP:CHECK_NOT_SELECTED`。

#### D14 结构/编号顺延与文档口径

- `docs/spec/api/api.md`：若 #3428 已写入 `### 6.18 担保协议签署件与审核`，本单新增章节编号顺延为 `### 6.19 担保协议模板与订单实例（#3427）`；抽取块断言以**实际章节标题**为正则（`verify-3427.sh r11` 用 `sed -n '/^### 6\.1[89] 担保协议模板/,/^## 七/p'`）。
- `docs/spec/ui/ui.md`：移动端小节顺延为 `### 2.15c`（若 2.15a/2.15b 已被 #3428 占用）；PC 端在 `## 三` 的「内容管理」邻近新增模板管理条目。
- `docs/cases/lease.md`、`docs/spec/features.md`：在 #3428 新增的材料链段落**之后**追加「模板启用 → 服务端生成实例 PDF → 顾客/员工下载」三步，不覆盖 #3428 的签署/审核步骤。

#### D16 weapp 下载通道与域名白名单前置（Rev 2 / A1）

| 项 | 锁定内容 |
|----|----------|
| 通道 | weapp 保持 `Taro.downloadFile` + `Taro.openDocument({fileType:'pdf'})`（与既有 `Invoice.jsx:54-55`、`MessageDetail.jsx:215-216` 同款），并由 `platform.downloadFile` 统一注入 `Authorization` 头 |
| 前置 | 人工在微信后台把 API 域加入 **downloadFile 合法域名**（D12 第 ④ 项）；当前仅 request/uploadFile 配置（`docs/topics/wechat/weapp.md:192-198`） |
| 不采用 | 不实现 `Taro.request({responseType:'arraybuffer'})` + 写临时文件 + `openDocument` 的替代通道（可绕开 downloadFile 白名单，但需第二套下载/错误语义与第二组断言）——若运维明确拒绝配置 downloadFile 白名单，回 Architect 另立替换通道，本单不就地改动 |
| 证据边界 | R8 只证明「click → `downloadFile({url, header.Authorization})` → `openDocument({fileType:'pdf'})`」；真机域名放行只能由 D12 人工回执证明，禁止用 R8 绿替代 |
| 错误可见性 | `downloadFile` 失败必须展示后端 `message`（或 `resolveErrorMessage` 结果）+ 本地可诊断提示，禁止静默无反馈（`Invoice.jsx` 的 `dialog.toast('打开失败')` 已是此形态，本单沿用并附后端 message）；catch 分支必须保留平台原始诊断信息（`err?.errMsg \|\| err?.message`，如 `downloadFile:fail url not in domain list`），不得固定改写为「下载失败，请重试」吞掉 `errMsg`；非 2xx 仍读取响应体 `message` |

#### D17 模板选择唯一来源与当前选择口径（Rev 4 / A8：对齐 #3481 已合入实现）

- **唯一来源**：实例模板一律取 #3428 的 `AgreementRequirementFor(db, order)` 返回值（`(*AgreementTemplate, required bool, err error)`），**禁止**本单另写「查 enabled 模板」的第二套查询（与 D1 同一条约束）。
- **当前口径（Rev 4 锁定，与 #3428 + #3481 已合入实现一致）**：`AgreementRequirementFor` 查询 `scope_type=deposit_tier`、`scope_value IN (order.deposit_tier, 'all')`、`is_enabled=true` 的**全部候选**，经 `selectAgreementTemplate`：
  1. **先过滤存量豁免**：剔除 `agreementAppliesToOrder` 为 false 的候选（最高版本不适用时不得遮蔽次高但适用的候选）；
  2. **再按确定性顺序取第一条**：档位模板优先于 `all`（`scope_value = order.deposit_tier` 优先）→ `enabled_at DESC`（nil 排最后）→ `version DESC` → `id ASC`（全序兜底）。
- **本单约束**：只消费上述共享判定，不修改 `backend/handlers/agreement.go`；`docs/spec/api/api.md` §6.19 必须登记「模板选择口径：唯一来源为 #3428 `AgreementRequirementFor`；`selectAgreementTemplate` 先剔除存量豁免不适用候选，再按档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` 选取；#3481 已合入（`af39ca57c`）」，并清理 §6.18 末尾过期「后续单…合入后由对应单补齐」备注；**禁止**再出现「无档位优先」或「改进见 #3481」未来时表述。
- **#3481 状态**：#3481（`af39ca57c`，Merge PR #3495）已合入 `origin/develop` 与 `origin/issue-3427` 基底 `b72762700`，不是 future follow-up；D19 仅记录该事实与「本单不修改共享判定」。
- **用例约束**：R3 seed 显式使用订单档位 `scope_value=reduced` 的启用 docx 模板（**不启用 `all`**），保持期望稳定；R6 的换版场景固定在同一 `scope_value` 内（v1→v2），不跨 scope 切换。

#### D18 拒绝口径：匿名 401 / 越权 404（Rev 2 / A3）

| 请求方 | HTTP / 业务码 | 理由 |
|--------|---------------|------|
| 未携带 token（匿名） | `401` + `40100` | 未认证 |
| 他人顾客（非承租人） | `404` + `40400` | 防资源枚举；与 #3428 R4 同口径（`loadAgreementOrder` 对他人一律 404） |
| 跨租户员工 | `404` + `40400` | 同上，不暴露「该订单存在」 |
| 顾客 token 无本地用户 / role claim 为空 | `404` + `40400` | 不按 role 字符串判定归属（#3428 R4 已锁定） |
| 员工无 `banner:manage` 访问模板端点 | `403` + `40300` | 认证通过但无权限 |

Issue 正文验收写作「401/403」，本表是其实施口径：**未认证=401，越权=404（防枚举）或 403（已认证但缺权限）**；`docs/spec/api/api.md` 新章节必须按本表登记（R5 的 `R5_ANON=401` / `R5_OTHER_CUSTOMER=404` / `R5_TEMPLATE_DOWNLOAD_FORBIDDEN=403` 与本表一一对应），避免审计按 Issue 字面判偏差。


---

### 4. 变更清单（逐项可执行）

**A. 结构消费前置校验**（不新增文件；在实现第一步执行）
`git ls-tree -r --name-only origin/develop | grep -E 'backend/(models/agreement.go|handlers/agreement.go|services/agreement_storage.go)'` 三个文件齐备且导出符号与 D1 一致（#3428 `158e6209b` 已满足）；否则 `plan_gap`。`AgreementRequirementFor` 直接复用其现有实现（D17 Rev 4 锁定：存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`，含 #3481 `af39ca57c`），**不得**在本单改写其排序或复制第二套查询；若发现签名/语义与 D17 记录不符 → `plan_gap`。

**A2. `.gitattributes`（追加一行）**：`backend/assets/fonts/*.ttf binary`（与既有 `frontend-mobile/src/*.css text eol=lf` 同文件），保证字体字节跨平台一致（A6）。

**B. `backend/assets/assets.go`（新增）+ `backend/assets/fonts/`**
- `//go:embed fonts/DroidSansFallback.ttf` → `var AgreementCJKFont []byte`；
- `fonts/DroidSansFallback.ttf`（3451900 bytes，sha256 pin）；
- `fonts/README.md`（上游 URL/commit/sha256/许可证）、`fonts/LICENSE-APACHE-2.0.txt`。
- 获取命令（可复现，含校验）：
  `curl -fsSL -o backend/assets/fonts/DroidSansFallback.ttf https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/2d8961d99f3aa559dbd4b78b716ab36c456b43e1/data/fonts/DroidSansFallback.ttf && sha256sum -c`（期望 `21b96a03…b0949`）。

**C. `backend/services/agreement_docx.go`（新增）**：`AgreementTokenKeys`/`RequiredAgreementTokens`、`ExtractAgreementTokens`、`ParseAgreementParagraphs`、`FillAgreementValues`、`AgreementTokenValues`/`AgreementDepositTierLabel`/`FormatAgreementMoney`（自 `origin/issue-3164` 蓝本裁剪，去掉 docx 重打包路径）。

**D. `backend/services/agreement_pdf.go`（新增）**：`RenderAgreementPDF(title string, version int, lines []string, meta AgreementPDFMeta) ([]byte, error)`（fpdf + `assets.AgreementCJKFont` + 可选 `AGREEMENT_PDF_FONT`）；确定性日期/Producer；页脚要素；字体加载失败 → error（fail-closed）。

**E. `backend/services/agreement_storage.go`（追加，#3428 同文件）**：`AgreementTemplateKey`/`AgreementInstanceKey`、`NewAgreementFileStorage()`（与 `NewSignedAgreementStorage` 同款守卫）。

**F. `backend/services/oss_storage.go`**：`privateKeyPrefix` → `privateKeyPrefixes`（集合，含 `agreements_template/`、`agreements_instance/`）。

**G. `backend/services/media_registry.go` / `media_cleanup.go`**：`SourceTypeAgreementTemplate`/`SourceTypeAgreementInstance` 注册（#3428 已预留常量名则复用，不重复定义）。

**H. `backend/handlers/agreement_templates.go`（新增）**：5 个模板端点（D3/D4/D8）+ `agreementTemplatePayload`（不含 `storage_key`）+ magic-byte 判定 + 版本自增 + advisory lock + 23505→409（复用 `40900`）。新增 `message` 一律中文业务文案（`docs/spec/api/api.md` #2639/#2771 段），**不得**新增 `docs/ops/ascii-message-baseline.txt` 条目、不得改基线文件。**孤儿对象清理**：模板创建把私有存储 `Upload` + `RegisterAsset` 放在 DB 事务成功之后，或事务失败时清理已上传私有对象/媒体注册，不得在失败时遗留孤儿私有文件/注册记录（Audit Low 项，随修）。

**I. `backend/handlers/agreement_instance.go`（新增）**：`GetAgreementInstance`（D5/D6/D7）+ 模板选择复用 #3428 `AgreementRequirementFor`（D17）+ `agreementValuesForOrderStrict`（严格装配，任一失败即 error）+ `requiredAgreementElements` 校验 + 拒绝口径按 D18（匿名 401 / 越权 404）。文案同样为中文业务文案。

**J. `backend/main.go`**：注册 6 个路由（模板 5 条与 `banner:manage` 组同址，实例 1 条挂 `userOptionalAuth` 的 `/orders/:id` 邻近位置）。

**K. `backend/handlers/agreement_3427_test.go`（新增）**：`TestAgreement3427PDFFont`（P0）、`Upload`、`EnableConflict`、`InstanceComplete`、`InstanceFrozen`、`InstanceIncomplete`、`AuthzStorage`、`Versioning`（token 用 `t.Logf("#3427 NAME=VALUE")` 输出）。

**L. `backend/services/agreement_pdf_test.go`（新增）**：段落装配纯函数 + PDF 确定性（两次渲染 sha256 相同）+ 字体缺失 fail-closed。

**M. 移动端**：
- `frontend-mobile/src/platform/index.weapp.js` / `frontend-mobile/src/platform/browser.js`：`downloadFile`（weapp 带 `header`，H5 fetch+blob+anchor）；**weapp catch 保留 `err?.errMsg \|\| err?.message` 可诊断信息**（A9 / Bug 3），不得固定改写为泛化文案吞掉平台 errMsg；非 2xx 仍读取响应体 `message`。
- `frontend-mobile/src/services/api.js`：`downloadOrderAgreement(orderId)`（注入 token 后调 `platform.downloadFile`）。
- `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`：在既有「担保协议」卡片内加下载按钮（`required && template`）。
- `frontend-mobile/scripts/page-smoke/agreement-download-3427.test.jsx`（H5 render）、`frontend-mobile/scripts/page-smoke/agreement-download-weapp-3427.test.jsx`（weapp 分支，`vi.resetModules` + `window.__wxjs_environment`）。

**N. PC**：
`frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`（新）、`frontend-pc/src/services/api.js`（`agreementAdminApi`）、`frontend-pc/src/config/menuPermissions.js`（`AGREEMENT_TEMPLATE_PERMISSION`）、`frontend-pc/src/App.jsx`（菜单/路由/面包屑）、`frontend-pc/tests/agreementTemplateWiring-3427.test.mjs`。下载失败（非 2xx）必须读取响应体 JSON `message` 并以页面可展示的错误抛出/展示（A9 / Bug 2），不得只抛固定「导出失败/模板下载失败」；R9 接线用例补「下载 500 + 后端 message 可见」断言（token `R9_DOWNLOAD_ERROR_MESSAGE`）。

**O. 文档**：见 §5 Core Update。

**P. `scripts/verify-3427.sh`（新增）**：`source scripts/verify-lib.sh`；首行 `verify_lib_provenance 3427`、末行 `verify_lib_finish 3427`；`r1`–`r12` 每模式只写自己的 artifact（先落 `tmp/` 再 `cp`）；重命令经 `scripts/heavy-run.sh`；后端行 `cd backend && go test ./handlers -run '^TestAgreement3427…$' -count=1 -v`（命令行含 `-run`）；移动端行 `npx vitest run --config vitest.config.js scripts/page-smoke/<file>`；构建行经 `scripts/build-slice`（Node 22：`ls -d "$HOME"/.nvm/versions/node/v22*/bin`），**禁止**在无 `node_modules` 的 worktree 重新 `npm ci`。**Rev 4 断言更新**：`r11` 的 `模板选择口径` 检查改为断言实际口径（存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` + `#3481` 已合入），移除「无档位优先」/未来时表述，并新增 `R11_API_SECTION618_STALE_NOTE_CLEAN` 检查（§6.18 末尾过期「待补齐」备注已清理/更新）；`r9` 的 ok 条件与接线用例加入 `R9_DOWNLOAD_ERROR_MESSAGE=1`；`r8` 用例输出 `R8_ERROR_DIAGNOSTIC=1`（失败路径 Error 含平台 `errMsg` 或后端 `message`），并在 `r8` 必需 token 集合中登记。

---

### 5. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` | #3428 已写入 `### 6.18 担保协议签署件与审核（#3428）`（`:4231`）；本单顺延 §6.19；§6.18 末尾尚有「后续单…合入后由对应单补齐」过期备注，§6.19 L4319 选择口径仍为过期旧口径 | 新增 `### 6.19 担保协议模板与订单实例（#3427）`：6 端点表（路径 + 方法 + 权限 + 行为）、上传校验（扩展名/magic-byte/20MiB/必需占位符）、「仅 docx 可启用」口径、启用唯一性与 `409/40900`（**复用既有冲突码族，不新占码位**）、私有存储与鉴权口径（不得经 `/uploads` 直取）、**拒绝口径表（D18：匿名 401 / 越权 404 / 已认证缺权限 403）**、**模板选择口径（D17 Rev 4：唯一来源 #3428 `AgreementRequirementFor`；`selectAgreementTemplate` 先剔除存量豁免不适用候选，再按档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` 选取；#3481 已合入 `af39ca57c`）**、实例要素清单（订单号/乐器/租期/金额/承租人/担保人）与「要素缺失→5xx」、错误码（40002/40003/40100/40300/40400/40900/50000）；显式注明签署件上传审核属 #3428、门禁属 #3429。**同时清理 §6.18 末尾过期备注**「后续单的端点在本节只登记路径…合入后由对应单补齐」——改为指向 §6.19 完整端点（或删除该备注），不得残留「待补齐」表述 | 新端点/新码属 API 契约（`api.md` 码表义务），不登记则前端与调用方按旧契约处理；拒绝口径不登记会被按 Issue 字面（401/403）判偏差（A3）；模板选择口径写错会与已合入实现及 §6.18 自相矛盾（A8 / Bug 1）；过期「待补齐」备注会误导调用方以为端点未登记（A8） |
| `docs/spec/ui/ui.md` | 移动端 §2.15 电子合同后无协议下载口径；PC §三「内容管理」无模板管理条目 | 移动端新增 `### 2.15c 担保协议下载（顾客/员工）`：入口位置（订单详情「担保协议」卡片）、显示条件（`required && template`）、控件（「下载担保协议」按钮；weapp 走系统预览/H5 走浏览器下载）、失败文案来源（后端 `message`）、**weapp 依赖 `downloadFile 合法域名`（引用 `docs/topics/wechat/weapp.md`，未配置时真机不可用属配置前置）**；PC 新增 `/system/agreement-templates` 条目：列表字段、上传控件（`.doc/.docx/.pdf`）、启用冲突弹窗（409 → 替换确认）、停用、鉴权下载、权限 `banner:manage` | 核心 UI 文档缺页会让审核无法判定「控件是否应存在」，也是 weapp 可达性验收的规格依据；域名前置不写会让「R8 绿但真机失败」无法归因（A1） |
| `docs/cases/lease.md` | 差额档段（`:1074-1097` 附近）只有「≥2 担保人」，无模板/实例步骤 | 在 #3428 新增的签署/审核步骤**之前**插入「① 平台启用协议模板（按押金档）→ ② 顾客/员工在订单详情下载实例 PDF（含订单要素）」，并注明签署件上传审核属 #3428、门禁属 #3429 | 用例是客服与验收口径权威；缺「模板从哪来、下载到的是什么」会让客服无据可查 |
| `docs/spec/features.md` | 押金三态条目只写「≥2 担保人」 | 在材料链一行补「协议模板（按押金档启用）→ 服务端生成订单实例 PDF → 签署件扫描上传/审核（#3428）→ 未签门禁（#3429）」，并注明实例 PDF 由服务端生成（两端一致、可留痕） | 功能需求文档是产品口径源头，缺该链会导致下单/支付页面再次漏入口 |

---

### 6. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 模板上传校验与版本/哈希/占位符 | `backend/handlers/agreement_templates.go`、`backend/services/agreement_docx.go`、`backend/handlers/agreement_3427_test.go` | 模板集合 `/api/admin/agreement-templates`（POST） | docx（含必需占位符）/pdf/doc 正常；`.exe`；docx 后缀但非 zip；>20MiB；`scope_value=bad`；docx 缺 `order_no` | 后端（PG 测试库 + handler 直调） | docx/pdf/doc=200 且 `version` = 同 scope `max+1`、`file_sha256` 落库；`.exe`/伪装/超限/缺占位符=400+40003；scope 非法=400+40002 | `bash scripts/verify-3427.sh r1` → `docs/evidence/3427/R1-upload.txt` |
| R2 启用唯一性（含并发 409、replace 原子、仅 docx 可启用） | `backend/handlers/agreement_templates.go`、`backend/handlers/agreement_3427_test.go` | 模板集合 `/api/admin/agreement-templates/:id/enable`（POST）与 `.../disable`（POST） | 已有启用版本 + `replace=0`；8 并发 `replace=0` 启用 8 个草稿；`replace=1`；启用 pdf 草稿；停用后再启用 | 后端（PG 测试库 + goroutine 并发） | 单次冲突=409+40900；8 并发**恰 1×200 其余 409**；`replace=1` 后旧版本 `is_enabled=false` 且 `disabled_at` 非空；pdf/doc=400+40003；停用后 `is_enabled=false` 且 `enabled_at` 保留 | `bash scripts/verify-3427.sh r2` → `docs/evidence/3427/R2-enable.txt` |
| R3 实例 PDF 要素完整 + 冻结幂等 | `backend/handlers/agreement_instance.go`、`backend/services/agreement_pdf.go`、`backend/services/agreement_docx.go`、`backend/handlers/agreement_3427_test.go` | 订单集合 `/api/orders/:id/agreement/instance`（GET） | `reserved` 订单 + `reduced` 档 + 2 位担保人 + 仅启用 `scope_value=reduced` 的 docx 模板（不启用 `all`，D17）；连续下载两次 | 后端（PG 测试库 + handler 直调） | 200 且 `Content-Type: application/pdf`、体首 `%PDF-1.`、体 ≥ 2KiB；段落装配产物含六类要素（订单号/乐器 SN/租期/月租+押金/承租人/担保人）各 ≥1 命中；DB `instance_sha256` = sha256(响应体)、`instance_generated_at` 非空；第二次下载 sha256 相同且 `instance_storage_key` 未变 | `bash scripts/verify-3427.sh r3` → `docs/evidence/3427/R3-instance.txt` |
| R4 要素缺失 / DB 读取失败 → 5xx（不出空字段文书） | `backend/handlers/agreement_instance.go`、`backend/handlers/agreement_3427_test.go` | 订单集合 `/api/orders/:id/agreement/instance`（GET） | 删乐器行；删租户行；删承租人行；`reduced` 档仅 1 位担保人 | 后端（PG 测试库 + handler 直调） | 四种形态均 500+50000；响应体不含 `%PDF`；`order_agreements.instance_storage_key` 仍为空（未落盘） | `bash scripts/verify-3427.sh r4` → `docs/evidence/3427/R4-missing.txt` |
| R5 鉴权与私有存储（匿名/越权/公开路径不可达/模板下载权限） | `backend/handlers/agreement_instance.go`、`backend/handlers/agreement_templates.go`、`backend/services/agreement_storage.go`、`backend/services/oss_storage.go`、`backend/handlers/agreement_3427_test.go` | 实例端点 + 模板文件端点 + `gin.Static("/uploads")` 探针 | 匿名；他人顾客；跨租户员工；role claim 为空的顾客读他人订单；用 `instance_storage_key`/`template` key 拼 `/uploads/<key>` 直取；无 `banner:manage` 的员工访问模板下载 | 后端（PG 测试库 + gin 静态路由探针） | 401/404/404/404；`/uploads/<key>` 直取=404；存储 key 前缀 `agreements_instance/`/`agreements_template/` 且落盘目录在 `./uploads` 之外；响应载荷无 `storage_key`；模板下载无权限=403 | `bash scripts/verify-3427.sh r5` → `docs/evidence/3427/R5-authz.txt` |
| R6 历史版本与停用语义 | `backend/handlers/agreement_templates.go`、`backend/handlers/agreement_instance.go`、`backend/handlers/agreement_3427_test.go` | 模板列表（GET）、停用（POST）、实例端点（GET） | 生成实例后停用模板；生成实例后再启用 v2；无启用模板的新订单 | 后端（PG 测试库） | 已冻结实例 sha256 不变、`template_version` 不变；新订单 404+40400；历史 v1 仍在列表且可鉴权下载 | `bash scripts/verify-3427.sh r6` → `docs/evidence/3427/R6-versioning.txt` |
| R7 移动端 H5 下载入口（render） | `frontend-mobile/src/pages/OrderDetail.jsx`、`frontend-mobile/scripts/page-smoke/agreement-download-3427.test.jsx` | H5 订单详情（`/order/:id`） | 顾客 `required=true` 且有 `template`；`required=false`；下载失败（后端 500 + message） | H5（vitest + jsdom：`render(`/`fireEvent`/`screen`） | 卡片与「下载担保协议」按钮可见（`screen.getByText`）；点击后 `fetch` 命中 `/orders/<id>/agreement/instance` 且 `Authorization: Bearer` 存在、URL 不含 `/uploads`；`required=false` 时按钮不存在；失败展示后端 `message` | `bash scripts/verify-3427.sh r7` → `docs/evidence/3427/R7-mobile-h5.txt` |
| R8 weapp 下载路径（render：带 Authorization + openDocument + 失败保留 errMsg） | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/platform/index.weapp.js`、`frontend-mobile/scripts/page-smoke/agreement-download-weapp-3427.test.jsx` | weapp 订单详情（`pages-weapp/order-detail/index`） | 顾客有模板订单，点击「下载担保协议」；`Taro.downloadFile` reject（含 `errMsg`）与非 2xx（含后端 `message`）失败路径 | weapp 渲染分支（vitest + jsdom，`window.__wxjs_environment` + spy） | `render(`/`fireEvent` 后 `Taro.downloadFile` 被调用且 `header.Authorization` 存在、`url` = apiBaseUrl + `/orders/<id>/agreement/instance`；随后 `Taro.openDocument` 以 `fileType:'pdf'` 调用；无公开路径拼接；失败路径抛出的 Error 消息保留可诊断信息（包含平台 `errMsg` 或后端 `message`，不固定吞掉 `errMsg`）；被测目标是 weapp **独立副本** `pages-weapp/order-detail/OrderDetail.jsx`（A5）；downloadFile 域名白名单属 D12 第 ④ 项人工回执，不由本行证明 | `bash scripts/verify-3427.sh r8` → `docs/evidence/3427/R8-mobile-weapp.txt` |
| R9 PC 模板管理接线（上传 FormData / 冲突替换 / 鉴权下载 / 下载失败展示后端 message / 菜单权限） | `frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`、`frontend-pc/src/services/api.js`、`frontend-pc/src/config/menuPermissions.js`、`frontend-pc/tests/agreementTemplateWiring-3427.test.mjs` | PC `/system/agreement-templates` | 上传（FormData 三字段）；启用返回 409 后替换重发；下载模板成功；下载 500 + JSON `message` 失败；权限常量 | PC（`node --test` 源码接线断言 + ESLint） | 上传用 `FormData`（`file`/`scope_value`/`title`）；409 后二次调用 `enable(id,{replace:1})`；下载走 `fetchBlob`（带 `Authorization`）且不含 `/uploads` 拼接；**下载失败（非 2xx）读取响应体 JSON `message` 并在页面错误提示中可见**（不吞成固定 fallback）；菜单项与路由权限同为 `banner:manage`；ESLint `no-undef`=0；负例：注入「公开路径拼接」→ 断言判红；注入「下载失败吞 message」→ 失败断言判红 | `bash scripts/verify-3427.sh r9` → `docs/evidence/3427/R9-pc-admin.txt` |
| R10 weapp 构建产物探针 + 移动端 ESLint（目标端控件不被原生标签替代） | `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`、`frontend-mobile/src/platform/index.weapp.js` | `npm run build:weapp` 产物 + ESLint | 修后源码 | weapp 构建（Linux host） | `dist-weapp` 全部 `*.wxml`（除 `base.wxml`）原生 HTML 交互/媒体标签命中数=0；产物含订单详情页与下载入口；改动文件 ESLint `no-undef`=0；构建 exit 0 | `bash scripts/verify-3427.sh r10` → `docs/evidence/3427/R10-weapp-build.txt` |
| R11 文档契约（6 端点 / 40900 / 模板选择实际口径 + #3481 已合入 / §6.18 过期备注清理 / 两处 UI / 用例 / 材料链 / 新章节零未知） | `docs/spec/api/api.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/spec/features.md` | 文档静态断言 + 端点注册表核对 | 修后文档 | 文档（Linux host） | `api.md` 新增章节含 6 端点 + `40900` + 仅 docx 可启用 + 私有存储口径 + 模板选择口径（存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`；#3481 已合入 `af39ca57c`；**不得**出现「无档位优先」或未来时「改进见 #3481」）；§6.18 末尾过期「待补齐」备注已清理/更新；`ui.md` 新增移动端下载节 + PC 模板管理条目；`cases/lease.md` 含「启用模板 → 下载实例」步骤；`features.md` 含材料链；对新章节抽取块 `scripts/api-endpoint-check.sh --check` → 未知 0 且合计 6 | `bash scripts/verify-3427.sh r11` → `docs/evidence/3427/R11-docs.txt` |
| R12 断言可证伪（要素校验与启用并发锁两处注错 → 必红；恢复必绿） | `backend/handlers/agreement_instance.go`、`backend/handlers/agreement_templates.go`、`scripts/verify-3427.sh` | 临时源码注错（`sed` 单点，替换数断言=1） | 备份 → 删要素校验 → 跑 R4 用例；恢复 → 备份 → 删并发锁/409 分支 → 跑 R2 用例；恢复 | 后端（PG 测试库） | 注错后对应用例 exit≠0；恢复后 `sha256sum` 与备份一致且用例通过 | `bash scripts/verify-3427.sh r12` → `docs/evidence/3427/R12-mutation.txt` |

---

### 7. G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 上传路径 | `SetupTestDB` 每例清库；平台管理员上下文；multipart `file` 依次为 docx（含 `{{order_no}}`/`{{customer_name}}`）、pdf、doc(OLE2)、`.exe`、docx 后缀的 zip 缺失 document.xml、21MiB blob、`scope_value=bad`、docx 缺必需占位符 | `CreateAgreementTemplate`（生产同函数，httptest 直调） | `docs/evidence/3427/R1-upload.txt` |
| R2 启用冲突 | 同 scope 8 个草稿模板 + 1 个已启用版本；`replace=0` 单发与 8 并发；`replace=1` 单发；pdf/doc 草稿各 1；停用后再启用 | `EnableAgreementTemplate` / `DisableAgreementTemplate` | `docs/evidence/3427/R2-enable.txt` |
| R3 实例生成 | tenant T + 承租人 U + 乐器 X（SN 唯一）+ `reduced` 档订单 O + 2 位担保人 + **仅** `scope_value=reduced` 的启用 docx 模板（D17 消歧）；同一订单连续两次 GET | `GetAgreementInstance` | `docs/evidence/3427/R3-instance.txt` |
| R4 要素缺失 | R3 的 O 上分别删除 instrument / tenant / user / 1 位担保人（每例独立 seed） | `GetAgreementInstance` | `docs/evidence/3427/R4-missing.txt` |
| R5 鉴权/存储 | R3 的 O + 第二顾客 + 第二租户员工 + **不设置 `ContextKeyRole` 的顾客 token** + `gin.New()` 挂 `Static("/uploads", <uploads 目录>)` + 仅 `order:update` 无 `banner:manage` 的 staff | 三端点 + 静态路由探针 | `docs/evidence/3427/R5-authz.txt` |
| R6 版本/停用 | R3 的 O 生成实例 → `disable` → 再 GET；另一订单在 v2 启用后 GET；无启用模板的新订单 GET | `DisableAgreementTemplate` + `ListAgreementTemplates` + `GetAgreementInstance` | `docs/evidence/3427/R6-versioning.txt` |
| R7 移动端 H5 | `installFetchMock`：订单详情返回 `required=true,template{id,version,title}`；下载端点返回 PDF bytes；另一例 `required=false`；一例下载 500 + `message` | `OrderDetail`（H5 共享版）+ `/agreement/instance` mock | `docs/evidence/3427/R7-mobile-h5.txt` |
| R8 weapp | `window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；`Taro.downloadFile`/`openDocument` 以 spy 替换；失败路径 spy reject 带 `errMsg`（如 `downloadFile:fail url not in domain list`）与非 2xx（含后端 `message`） | weapp 独立副本 `pages-weapp/order-detail/OrderDetail.jsx`（A5） | `docs/evidence/3427/R8-mobile-weapp.txt` |
| R9 PC | `node --test` 读源码接线（FormData 三字段、409 后 `replace:1`、`fetchBlob` 带 Authorization、权限常量、无 `/uploads` 拼接、下载 500 响应 JSON `message` 被读取并展示）+ 注入负例（改为公开路径拼接必须判红；吞 message 必须判红） | `AgreementTemplates.jsx` 源码接线 + `agreementAdminApi` | `docs/evidence/3427/R9-pc-admin.txt` |
| R10 weapp 产物 | `npm run build:weapp` 产物 `dist-weapp/**/*.wxml`；ESLint 仅改动文件 | 构建命令 + `grep -rlE` 探针 | `docs/evidence/3427/R10-weapp-build.txt` |
| R11 文档 | 修后四份文档 + `api-endpoint-check.sh` 对新章节抽取块（api.md §6.19 含 6 端点、`40900`、仅 docx 可启用、私有存储、模板选择实际口径「存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` + `#3481` 已合入」；§6.18 末尾「待补齐」备注已清理） | 静态断言 + 注册表核对 | `docs/evidence/3427/R11-docs.txt` |
| R12 可证伪 | 备份 `agreement_instance.go` → `sed` 删要素校验（替换数=1）→ 跑 R4 用例；备份 `agreement_templates.go` → `sed` 去掉 advisory lock/409 分支（替换数=1）→ 跑 R2 用例；两次均 `cp` 恢复并 `sha256sum` 比对 | 同一生产函数 + 定向用例 | `docs/evidence/3427/R12-mutation.txt` |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`，末行 `RESULT: PASS`
- title/section order：Verification Matrix → G0 Golden Acceptance → Evidence Contract → Artifact Provenance → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload
- row count：矩阵 12 行、合同 12 行（1:1，ID 恰为 `R1`..`R12`）
- derived values：`R1_OK`..`R12_OK` 均为 1；`R12_RED=1` 与 `R12_GREEN=1` 同时出现
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先落 `tmp/` 再 `cp`）
- negative：R1 必须出现 `R1_EXE=40003`、`R1_FAKEDOCX=40003`、`R1_TOO_LARGE=40003`、`R1_SCOPE_BAD=40002`；R2 必须出现 `R2_CONFLICT=409`、`R2_CONCURRENT_OK=1`、`R2_CONCURRENT_CONFLICT=7`；R4 必须出现四个 500 且 `R4_NOT_PERSISTED=1`；R5 必须出现 `R5_PUBLIC_UPLOADS=404`、`R5_TEMPLATE_DOWNLOAD_FORBIDDEN=403`；R8 必须出现 `R8_ERROR_DIAGNOSTIC=1`（失败 Error 含平台 errMsg 或后端 message）；R9 必须出现 `R9_DOWNLOAD_ERROR_MESSAGE=1`（下载 500 + 后端 message 可见）；R11 必须出现 `R11_ENDPOINT_UNKNOWN=0` 且 `R11_ENDPOINT_SECTION_TOTAL=6`（只对新增章节抽取块，不对整份 api.md）且 `R11_API_TEMPLATE_SELECTION=1`（api.md §6.19 登记实际口径：存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` + `#3481` 已合入，且不含「无档位优先」/未来时）且 `R11_API_SECTION618_STALE_NOTE_CLEAN=1`（§6.18 末尾过期「待补齐」备注已清理）
- 禁止出现：任何 `/uploads/<key>` 形式的公开直链可 200；`order_agreements.instance_storage_key` 出现在任何响应载荷

---

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3427/R1-upload.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R2-enable.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R3-instance.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R4-missing.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R5-authz.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R6-versioning.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R7-mobile-h5.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R8-mobile-weapp.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R9-pc-admin.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R10-weapp-build.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R11-docs.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |
| docs/evidence/3427/R12-mutation.txt | # build=1.0.<fix 短码> # commit=<fix sha> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

---

### 9. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3427.sh r1` | `docs/evidence/3427/R1-upload.txt` | exit 0 且含 `R1_DOCX=200` `R1_PDF=200` `R1_DOC=200` `R1_VERSION_NEXT=2` `R1_SHA_RECORDED=1` `R1_EXE=40003` `R1_FAKEDOCX=40003` `R1_TOO_LARGE=40003` `R1_SCOPE_BAD=40002` `R1_MISSING_TOKEN=40003` `R1_OK=1` | 11 个 token 全为期望值且末行 `RESULT: PASS` | 只看扩展名不看 magic-byte → `R1_FAKEDOCX` 取 200；去掉大小上限 → `R1_TOO_LARGE` 取 200；版本写死 1 → `R1_VERSION_NEXT` 取 1；去掉占位符校验 → `R1_MISSING_TOKEN` 取 200 | dev |
| R2 | `bash scripts/verify-3427.sh r2` | `docs/evidence/3427/R2-enable.txt` | exit 0 且含 `R2_ENABLE=200` `R2_CONFLICT=409` `R2_CONCURRENT_OK=1` `R2_CONCURRENT_CONFLICT=7` `R2_REPLACE_OLD_DISABLED=1` `R2_NON_DOCX=40003` `R2_DISABLE=200` `R2_OK=1` | 8 个 token 全为期望值且末行 `RESULT: PASS` | 去掉 advisory lock 与 409 分支 → 并发出现 >1 个 200（`R2_CONCURRENT_OK`>1）；`replace=1` 只启用新版本不停旧版本 → `R2_REPLACE_OLD_DISABLED` 取 0；允许 pdf 启用 → `R2_NON_DOCX` 取 200 | dev |
| R3 | `bash scripts/verify-3427.sh r3` | `docs/evidence/3427/R3-instance.txt` | exit 0 且含 `R3_INSTANCE=200` `R3_PDF_MAGIC=1` `R3_PDF_BYTES_MIN=1` `R3_ELEMENTS=6` `R3_SHA_MATCH=1` `R3_GENERATED_AT=1` `R3_SECOND_SHA_EQUAL=1` `R3_KEY_STABLE=1` `R3_OK=1` | 9 个 token 全为期望值且末行 `RESULT: PASS` | 不再装配担保人 → `R3_ELEMENTS` 取 5；每次下载重渲染且页脚时间不固定 → `R3_SECOND_SHA_EQUAL` 取 0；不写 `instance_sha256` → `R3_SHA_MATCH` 取 0 | dev |
| R4 | `bash scripts/verify-3427.sh r4` | `docs/evidence/3427/R4-missing.txt` | exit 0 且含 `R4_NO_INSTRUMENT=500` `R4_NO_TENANT=500` `R4_NO_CUSTOMER=500` `R4_NO_GUARANTOR=500` `R4_NOT_PERSISTED=1` `R4_NO_PDF_BODY=1` `R4_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 要素缺失时回填空串继续出 PDF → 四个 500 全部退化且 `R4_NO_PDF_BODY` 取 0；失败前先上传存储 → `R4_NOT_PERSISTED` 取 0 | dev |
| R5 | `bash scripts/verify-3427.sh r5` | `docs/evidence/3427/R5-authz.txt` | exit 0 且含 `R5_ANON=401` `R5_OTHER_CUSTOMER=404` `R5_OTHER_TENANT_STAFF=404` `R5_EMPTY_ROLE=404` `R5_PUBLIC_UPLOADS=404` `R5_STORAGE_PREFIX=1` `R5_FILE_OUTSIDE_STATIC=1` `R5_PAYLOAD_NO_PATH=1` `R5_TEMPLATE_DOWNLOAD_FORBIDDEN=403` `R5_OK=1` | 10 个 token 全为期望值且末行 `RESULT: PASS` | 实例写回 `uploads/` → `R5_PUBLIC_UPLOADS` 取 200；去掉归属校验 → `R5_OTHER_CUSTOMER` 取 200；按 role 字符串才加归属过滤 → `R5_EMPTY_ROLE` 取 200；载荷回填 `storage_key` → `R5_PAYLOAD_NO_PATH` 取 0；模板下载不校验权限 → `R5_TEMPLATE_DOWNLOAD_FORBIDDEN` 取 200 | dev |
| R6 | `bash scripts/verify-3427.sh r6` | `docs/evidence/3427/R6-versioning.txt` | exit 0 且含 `R6_DISABLED_FROZEN_SHA=1` `R6_NEW_VERSION_FROZEN_SHA=1` `R6_TEMPLATE_VERSION_STABLE=1` `R6_NO_TEMPLATE=404` `R6_HISTORY_LISTED=1` `R6_OK=1` | 6 个 token 全为期望值且末行 `RESULT: PASS` | 每次下载都用当前启用模板重渲染 → `R6_NEW_VERSION_FROZEN_SHA` 取 0；停用即删除行 → `R6_HISTORY_LISTED` 取 0；无模板返回 200 空 PDF → `R6_NO_TEMPLATE` 取 200 | dev |
| R7 | `bash scripts/verify-3427.sh r7` | `docs/evidence/3427/R7-mobile-h5.txt` | exit 0 且含 `R7_RENDER=1` `R7_BUTTON_VISIBLE=1` `R7_FETCH_AUTH=1` `R7_NO_PUBLIC_PATH=1` `R7_HIDDEN_WHEN_NOT_REQUIRED=1` `R7_ERROR_FROM_BACKEND=1` `R7_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 按钮在 `required=false` 仍渲染 → `R7_HIDDEN_WHEN_NOT_REQUIRED` 取 0；下载不带 Authorization → `R7_FETCH_AUTH` 取 0；错误改成固定文案 → `R7_ERROR_FROM_BACKEND` 取 0 | dev |
| R8 | `bash scripts/verify-3427.sh r8` | `docs/evidence/3427/R8-mobile-weapp.txt` | exit 0 且含 `R8_RENDER=1` `R8_DOWNLOAD_HEADER=1` `R8_OPEN_DOCUMENT=1` `R8_PDF_FILETYPE=1` `R8_NO_PUBLIC_PATH=1` `R8_ERROR_DIAGNOSTIC=1` `R8_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 直接 `Taro.downloadFile(url)` 不传 header → `R8_DOWNLOAD_HEADER` 取 0；不调 `openDocument` → `R8_OPEN_DOCUMENT` 取 0；改用 `/uploads` 直链 → `R8_NO_PUBLIC_PATH` 取 0；catch 固定文案吞掉 `errMsg` → `R8_ERROR_DIAGNOSTIC` 取 0 | dev |
| R9 | `bash scripts/verify-3427.sh r9` | `docs/evidence/3427/R9-pc-admin.txt` | exit 0 且含 `R9_UPLOAD_FORMDATA=1` `R9_CONFLICT_REPLACE=1` `R9_BLOB_AUTH=1` `R9_DOWNLOAD_ERROR_MESSAGE=1` `R9_MENU_PERMISSION=1` `R9_NEG_PUBLIC_PATH=1` `R9_ESLINT_ERRORS=0` `R9_OK=1` | 8 个 token 全为期望值且末行 `RESULT: PASS` | 409 后不重发 → `R9_CONFLICT_REPLACE` 取 0；下载改拼 `/uploads` → `R9_BLOB_AUTH` 取 0 且注入的负例转红；下载 500 失败吞掉后端 `message` → `R9_DOWNLOAD_ERROR_MESSAGE` 取 0 且注入的负例转红；菜单与路由权限常量不一致 → `R9_MENU_PERMISSION` 取 0 | dev |
| R10 | `bash scripts/verify-3427.sh r10` | `docs/evidence/3427/R10-weapp-build.txt` | exit 0 且含 `R10_BUILD_EXIT=0` `R10_NATIVE_TAGS=0` `R10_ROUTE_PRESENT=1` `R10_ESLINT_NOUNDEF=0` `R10_OK=1` | 5 个 token 全为期望值且末行 `RESULT: PASS` | 用原生 `<button>` 实现下载入口 → `R10_NATIVE_TAGS` >0；改动破坏 weapp 路由 → `R10_ROUTE_PRESENT` 取 0 | dev |
| R11 | `bash scripts/verify-3427.sh r11` | `docs/evidence/3427/R11-docs.txt` | exit 0 且含 `R11_API_ENDPOINTS=6` `R11_API_CONFLICT_CODE=1` `R11_API_DOCX_ONLY=1` `R11_API_TEMPLATE_SELECTION=1` `R11_API_SECTION618_STALE_NOTE_CLEAN=1` `R11_UI_DOWNLOAD_ENTRY=1` `R11_UI_TEMPLATE_ADMIN=1` `R11_CASES_FLOW=1` `R11_FEATURES_CHAIN=1` `R11_ENDPOINT_SECTION_TOTAL=6` `R11_ENDPOINT_UNKNOWN=0` `R11_OK=1` | 12 个 token 全为期望值且末行 `RESULT: PASS` | 少登记 1 个端点 → `R11_API_ENDPOINTS` 取 5；新章节引用未注册端点 → `R11_ENDPOINT_UNKNOWN` >0；漏写「仅 docx 可启用」→ `R11_API_DOCX_ONLY` 取 0；漏写模板选择口径或误写「无档位优先」/未来时「改进见 #3481」→ `R11_API_TEMPLATE_SELECTION` 取 0；§6.18 末尾仍残留「待补齐」过期备注 → `R11_API_SECTION618_STALE_NOTE_CLEAN` 取 0；把整份 api.md 当断言对象 → `R11_ENDPOINT_SECTION_TOTAL` 远离 6（口径错，判红） | dev |
| R12 | `bash scripts/verify-3427.sh r12` | `docs/evidence/3427/R12-mutation.txt` | exit 0 且含 `R12_M1_APPLIED=1` `R12_M1_RED=1` `R12_M2_APPLIED=1` `R12_M2_RED=1` `R12_RESTORED=1` `R12_GREEN=1` `R12_OK=1` | 7 个 token 全为期望值且末行 `RESULT: PASS` | 注错后仍绿 → 对应 `R12_M*_RED` 取 0（断言不可证伪）；恢复后 sha256 不一致 → `R12_RESTORED` 取 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R7 | render | vitest + jsdom：`render(`/`fireEvent`/`screen` 断言订单详情卡片、按钮可见与鉴权下载调用 |
| R8 | render | 同上，weapp 分支（`__wxjs_environment` + spy 断言 `downloadFile` header 与 `openDocument`） |
| R9 | static | PC 无 vitest/testing-library（事实 13），按仓内惯例 `node --test` 源码接线断言 + ESLint；PC 真实点击走查属 D12 人工回执，不替代 R9 |
| R10 | static | weapp 构建产物探针 + ESLint（非 UI 行为行；UI 行为由 R7/R8 的 render 证据覆盖） |

---

### 10. Input Truth & Tool Preflight

- **Source of truth**：Issue #3427 正文（模板管理 + 订单侧实例 PDF + 鉴权下载四段验收）+ #3428 Accepted Plan（三表结构、状态常量、私有存储、`AgreementRequirementFor`/`ensureAgreementRow`/`loadAgreementOrder` 契约）+ #3429 Accepted Plan §3/D4（只读消费 `order_agreements.status`）+ 跨单契约评论 #3427#1。
- **差异核对（相对 #3164 蓝本的三处刻意收紧）**：① 实例由 docx 改 **PDF**（Issue 明写「服务端生成 PDF」）；② 担保人查询错误与要素缺失 → **5xx**（#3164 是「可选真值」静默降级，违反本单验收「禁止静默产出空字段文书」）；③ 模板/实例文件写 **私有**存储（#3164 写 `uploads/media/`，公开可直取）。
- **端点核对**：既有端点用 `bash scripts/api-endpoint-check.sh --extract`（`TOTAL=485`）核对；本单新增端点按「方法 + 路径分写」书写（先例 #3428），实现后 R11 把新章节抽成独立文件再 `--check`，断言「未知 0 / 合计 6」。
- **字体/工具预检**：`curl` 取 AOSP pin commit 的 TTF 后 `sha256sum` 必须等于 `21b96a03…b0949`（不等 → 停止并升级 `tool_gap`，不得换字体）；fpdf 版本由 `backend/go.mod` 锁定 v0.9.0（不新增依赖、不改 go.sum）；Node 22（Taro v4 在 Node 24 下 `module is not defined`）；worktree 由 `worktree-post-create.sh` 软链 `node_modules`，不重复安装；后端测试库由环境提供，不可达即非 0（禁 skip）。
- **工具盲区**：① PDF 文本是 CID 编码（glyph id），**不能**用 `grep` 断言中文 —— 要素完整性在**装阶段纯函数**（`ParseAgreementParagraphs`+`FillAgreementValues`，即绘制输入）上断言，PDF 本体只断言 `%PDF-`/字节下限/`/FontFile2`/确定性 sha256，两者同一生产路径；② jsdom 不能证明真机 PDF 预览 → D12 人工回执；③ PC 接线断言不是运行时点击 → D12；④ `dist-weapp` 探针只证产物结构；⑤ **jsdom 里的 `Taro.downloadFile` 是 spy，无法证明微信 downloadFile 合法域名放行**（事实 17）→ 该判定只能由 D12 ④ 人工回执。
- **Rev 2 补充核对（历史，已过期项由 Rev 3 覆盖）**：Rev 2 时 #3428 未合入；Rev 3 实测 `#3428` 已合入 `origin/develop`（`158e6209b`，`status:done`）。`docs/topics/media/oss.md:46` 与 `docs/topics/wechat/weapp.md:192-198` 的 downloadFile 白名单现状不变；`grep -rn "40900" backend/handlers/*.go` 确认既有冲突码族不变。
- **Rev 3 补充核对（历史，被 Rev 4 A8 覆盖）**：Rev 3 曾记录 `AgreementRequirementFor` 为 `Order("version DESC").First(&template)`；该口径已过期，见下条 Rev 4 实测。
- **Rev 4 补充核对（只读）**：`git show origin/develop:backend/handlers/agreement.go` 确认 `AgreementRequirementFor` 调用 `selectAgreementTemplate`，后者为「先 `agreementAppliesToOrder` 过滤存量豁免不适用候选 → `sort.SliceStable`：档位优先（`scope_value = order.deposit_tier`）→ `EnabledAt` 降序（nil 最后）→ `Version` 降序 → `ID` 升序」；`git merge-base --is-ancestor af39ca57c origin/develop` → 0（#3481 已合入，`af39ca57c` = Merge PR #3495）；`git show origin/issue-3427:docs/spec/api/api.md` 确认 §6.18 L4271 已写正确口径，§6.18 L4278 仍残留「后续单…合入后由对应单补齐」过期备注、§6.19 L4319 仍写旧口径（「无档位优先」+「见 #3481」）；`git show origin/issue-3427:scripts/verify-3427.sh` 确认 `r11` 的 `selection` 断言仍要求 `无档位优先` 与 `#3481`（需按 A8 更新）；`origin/issue-3427` 的 `AgreementTemplates.jsx`/`fetchBlob`/`platform/index.weapp.js` 确认 Audit Bug 2（下载失败吞后端 message）与 Bug 3（catch 丢 `errMsg`）现状属实。
- **损坏输入拒绝规则**：非法扩展名/magic-byte/超限/缺必需占位符 → 400+40003；非法 scope → 400+40002；要素缺失/DB 失败 → 500+50000；无启用模板 → 404+40400；未知 `order_agreements.status` → 由 #3428 唯一写入口维护，本单只读不猜。

---

### 11. Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 只消费 #3428 的三表/模型/常量/共享判定/私有存储，不重复 DDL | architect | 已锁定：跨单契约评论 + #3428 D1；#3428 已合入 `158e6209b`，符号前置校验已通过（§1 事实 2） | 符号缺失/签名不同 → `root_cause: plan_gap` 回 Architect，不得就地重复实现 |
| D2 模板与实例文件落私有存储（`agreements_template/`、`agreements_instance/`），只经鉴权端点回字节 | architect | 已锁定：`/uploads` 无鉴权（事实 3），nginx 直连 Go 拦不住；私有前缀集合扩展 | 若运维未提供持久私有目录 → 部署侧待办（D12），不得回落 `uploads/` |
| D3 上传接受 doc/docx/pdf；**仅 docx 可启用**（pdf/doc 上传即归档，启用返回 400+40003） | architect | 已锁定：实例必须服务端生成 PDF，而 PDF/`.doc` 无确定性解析路径（无解析依赖、三台主机无 LibreOffice） | 若产品要求「启用 pdf 模板也能生成实例」→ 回 Architect 另立（涉及 PDF 表单/叠加能力），不得就地降级为「实例=裸模板」 |
| D4 启用唯一性：`replace=0` 冲突 409+40900，`replace=1` 原子替换；advisory lock 串行 + 部分唯一索引兜底 | architect | 已锁定：Issue 验收「同适用范围并发启用两个版本 → 409」需要确定性可测；8 并发恰 1×200 | 若评审要求「自动停旧、无 409」→ 回 Architect 改验收（不得删并发用例） |
| D5 实例 PDF：内置纯 Go 管线（段落解析 + 占位符填充 + fpdf 绘制），**内嵌** Apache-2.0 CJK TTF（pin commit + sha256），不依赖系统字体/LibreOffice/新依赖 | architect | 已锁定：三台目标主机 CJK 字体数为 0（事实 6）；运行时解析 + fail-closed 会让顾客侧下载在部署前 500 | 若评审禁止入库二进制 → 回 Architect 改方案（改为运维安装字体 + fail-closed），不得静默降级为「英文/空白文书」 |
| D6 实例冻结：首次生成即持久化并记录 sha256/generated_at；后续原字节返回 | architect | 已锁定：验收「可留痕」「两端一致」+ 模板换版不影响已签文书 | 若要求「每次下载重渲染」→ 回 Architect（会破坏 sha256 留痕） |
| D7 要素完整性 fail-closed（DB 失败/要素缺失 → 5xx，不落盘、不出空文书） | architect | 已锁定：Issue 验收原文；相对 #3164 蓝本的刻意收紧 | 若有人主张「缺字段留空继续出文书」→ REJECT（违反验收） |
| D8 模板管理复用平台配置位 `banner:manage`；不新增权限位；启用冲突**复用既有 `40900`** 码位 | architect | 已锁定：cus_perm 0–31 已满；与 #3164 蓝本一致；`40900` 已是仓库冲突族（事实 19） | 若产品要求独立权限位 → 另立（涉及 IAM 模板版本）；若要求专用冲突码 → 回 Architect（不得私自占 #3429 的 `40330`–`40333`） |
| D9 移动端下载经 `platform.downloadFile`（weapp 带 Authorization + `openDocument`；H5 fetch+blob），共享 jsx 不直连 Taro；PC/移动端失败提示必须展示后端 `message`（PC 下载非 2xx 读取 JSON `message`，不得固定吞掉；weapp catch 保留平台 `errMsg`） | architect | 已锁定（Rev 4 / A9）：AGENTS.md 跨端规则 + 现有 `Invoice.jsx` 直连且不带 token 的缺口不得复制；Round 1 Audit Bug 2/3 明确错误可见性 | 若发现第二处直连 Taro 的下载点 → 视为缺陷（REJECT）；下载失败只显示固定文案 → 视为缺陷（R9/R8 断言判红） |
| D10 分阶段 gate P0–P4（后端 / 移动端 / PC / 文档不可压一次提交） | architect | 已锁定：≥2 独立工作流 | 若评审要求拆单 → 回 Architect 按 P1 / P2+P3 / P4 拆 |
| D11 证据两遍（`verify_lib_finish` 每遍对账 12 行；第二遍为准；先 `tmp/` 再 `cp`） | architect | 已锁定：#3423 Rev 2 已证直接重定向会 `dirty=true` | 若仍 `dirty=true` → 清理工作树重生成，禁止接受 |
| D12 人工/部署侧项（Rev 2 起 4 项）：① weapp 真机 PDF 预览 ② PC 页真实点击走查 ③ 预生产真实模板启用 + 真实订单下载 ④ **微信后台 downloadFile 合法域名加入 API 域** → 验收清单（`ops-followup.sh`），不写成矩阵 PASS | architect | 已锁定：#452 验收阶段唯一人工闸门；④ 的现状证据见事实 17（P0 待办） | 不得把这些写成矩阵 PASS；也不得创建裸跟踪单；④ 未配置时不得改代码绕白名单（见 D16） |
| D13 selector 输出见计划头；`WARN:CHECK_UNKNOWN_TAG feature` 已登记；未选中模块执行内联最小步骤（§12 末行） | architect | 已锁定 | 已锁定，无阻塞 |
| D14 文档章节编号顺延（`§6.19` / `§2.15c`）与材料链插入位置以 #3428 合入后的实际章节为准 | architect | 已锁定：本单依赖 #3428，合入顺序确定 | 若编号冲突 → 顺延编号并同步 R11 正则，不得删断言 |
| D15 R10 采用 `evidence_type: static`（Owner 豁免：weapp 构建产物探针 + ESLint 属**构建产物**断言，不是控件行为断言；控件可见可点由 R7/R8 的 `render(`/`fireEvent`/`screen` 证据覆盖） | architect | 已锁定：该行无控件行为语义，只有产物结构断言；与 #3428 R9 同款口径 | 若评审要求 render 形态覆盖产物断言 → 回 Architect 改行（不得就地删断言） |
| D16 weapp 下载通道固定为 `Taro.downloadFile` + `openDocument`，**downloadFile 合法域名**由人工配置（D12 ④）；不实现 arraybuffer 替代通道；**catch 必须保留 `err?.errMsg \|\| err?.message` 可诊断信息**（Rev 4 / A9 / Bug 3） | architect | 已锁定：与 `Invoice.jsx`/`MessageDetail.jsx` 同款；替代通道需第二套错误语义与断言，且当前 `request/uploadFile` 白名单已含 API 域（事实 17）；D12 ④ 的已知诊断信号 `downloadFile:fail url not in domain list` 不得被抹掉 | 若运维拒绝配置 downloadFile 白名单 → 回 Architect 另立「request(arraybuffer)+writeFile」替换通道，本单不就地改造；R8 绿不得被当作真机可用的证据；吞 `errMsg` → R8_ERROR_DIAGNOSTIC 判红 |
| D17 实例模板选择唯一来源 = #3428 `AgreementRequirementFor`；**当前真实共享口径（Rev 4 / A8，与 #3481 已合入实现一致）**：候选 `scope_value ∈ {order.deposit_tier,'all'}` 且 `is_enabled`；`selectAgreementTemplate` 先剔除存量豁免不适用候选（`agreementAppliesToOrder` false），再按档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC` 取第一条 | architect | 已锁定（Rev 4 / A8）：#3481 已合入（`af39ca57c` = PR #3495，在 `origin/develop` 与 `origin/issue-3427` 基底 `b72762700` 内）；不修改 `agreement.go`、不复制第二套查询；api.md §6.19 按实际口径登记并清理 §6.18 过期备注；R3 seed 只启用 tier 模板保持稳定 | 若发现函数签名/语义与 Rev 4 D17 不符 → `plan_gap` 回 Architect（不得自建第二套查询）；若未来共享判定再变更 → 本单仍只消费同一函数，api.md 同步当前口径 |
| D18 拒绝口径：匿名 `401`；他人顾客/跨租户员工/无本地用户顾客一律 `404`；已认证缺 `banner:manage` = `403` | architect | 已锁定：防枚举（与 #3428 R4 同口径）+ Issue 验收「拒绝访问」语义；api.md 必须按本表登记 | 若审读坚持 Issue 字面 403 → 回 Architect 改验收（不得只改实现不动断言） |
| D19 `AgreementRequirementFor` 排序确定性改进（存量豁免先过滤 / 档位优先 / `enabled_at DESC` nil 最后 / `version DESC` / `id ASC`） | architect | 已锁定（Rev 4 / A8）：#3481 已合入（`af39ca57c`，Merge PR #3495，`origin/develop` + 分支基底 `b72762700`）；D17 直接登记该现实口径；本单只消费、不修改共享判定、不阻塞 | 本单不得写入「改进见 #3481」未来时或「无档位优先」错误口径；禁止在本单复制选择查询兜底 |

---

### 12. Out of Scope

- 签署件上传、审核状态机、待审队列（`#3428`）。
- 未 `approved` 禁止支付/发货、fail-closed 门禁、`40330`–`40333` 码位与拒绝审计（`#3429`）。
- PDF/`.doc` 模板的实例生成（只能启用 docx；PDF 表单/叠加能力另立）。
- 模板内容的结构化编辑（在线改协议正文）、富文本/图片资源的 PDF 还原（段落文本 + 分页；图片不入 PDF）。
- PDF 页数/解析上限、病毒扫描、OCR、真伪校验。
- 电子签（e签宝/法大大）接入；云端签署回执。
- 存量已下单订单的实例批量补生成任务（按需下载即时生成，无批量回填）。
- PC 端 OrderManagement 新增「下载担保协议」操作列（PC 无订单详情页；员工侧下载在移动端订单详情，PC 只承载模板管理）——若产品要求 PC 直下，另立 Issue。
- 模板/实例的 CDN 签名 URL 下发（本单一律服务端回字节）。
- 字体子集化/瘦身与多语言字体策略（当前只内嵌一份 CJK TTF，另立优化单）。
- `docs/spec/api/api.md` 的**存量端点漂移**（整份约 136 条未知）：本单只保证新增章节零未知。
- 全量 `go test ./...` 回归：由 pre-ready P5 的 Full Gate 承担（`#2651`），本单只做定向测试 + 编译冒烟。
- weapp 下载的「`request(arraybuffer)` + 写临时文件」替代通道（D16 明确不实现；仅在运维拒绝 downloadFile 白名单时另立）。
- 微信后台域名白名单配置本身（人工动作，归 D12 第 ④ 项验收回执）。
- `AgreementRequirementFor` 共享判定本身的修改（含选择排序）：#3481 已合入（`af39ca57c`）实现「存量豁免先过滤 → 档位优先 → `enabled_at DESC`（nil 最后）→ `version DESC` → `id ASC`」；本单只消费该现实口径，不修改 `backend/handlers/agreement.go`（D17/D19）。
- `SKIP:CHECK_NOT_SELECTED core-doc-check/core-update-audit`（内联：§5 Core Update 已逐文档列出修改点）·`SKIP:CHECK_NOT_SELECTED db-migration-check`（内联：本单**零迁移**，表由 #3428 建）·`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R7/R8 用 `render(`/`fireEvent` 断言，R10 用产物探针）·`SKIP:CHECK_NOT_SELECTED silent-error-check`（内联：R1/R4/R5 断言 400/401/403/404/409/500 显式返回，渲染/存储失败禁止空体 200）·`SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：page-smoke 即 render 冒烟，R7/R8 覆盖）·`SKIP:CHECK_NOT_SELECTED presentation-contract`（内联：本单不新增跨单文案/标签共享层，卡片沿用 #3428 的「担保协议」区块）·`SKIP:CHECK_NOT_SELECTED enum-validation`（内联：`scope_value` 白名单与 doc/docx/pdf 扩展名白名单在 R1/R2 逐值断言）·`SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：移动端新增文案均为中文常量，无 i18n key 变更）·`SKIP:CHECK_NOT_SELECTED reachability`（内联：实例端点由 R3/R4/R6 直接走生产 handler 入口，模板端点由 R1/R2 直接走生产 handler 入口）。

---

### 13. Files（变更文件清单）

- `.gitattributes`
- `backend/assets/assets.go`
- `backend/assets/fonts/DroidSansFallback.ttf`
- `backend/assets/fonts/README.md`
- `backend/assets/fonts/LICENSE-APACHE-2.0.txt`
- `backend/services/agreement_docx.go`
- `backend/services/agreement_pdf.go`
- `backend/services/agreement_pdf_test.go`
- `backend/services/agreement_storage.go`
- `backend/services/oss_storage.go`
- `backend/services/media_registry.go`
- `backend/services/media_cleanup.go`
- `backend/handlers/agreement_templates.go`
- `backend/handlers/agreement_instance.go`
- `backend/handlers/agreement_3427_test.go`
- `backend/main.go`
- `frontend-pc/src/pages/admin/agreement/AgreementTemplates.jsx`
- `frontend-pc/src/services/api.js`
- `frontend-pc/src/config/menuPermissions.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/agreementTemplateWiring-3427.test.mjs`
- `frontend-mobile/src/platform/index.weapp.js`
- `frontend-mobile/src/platform/browser.js`
- `frontend-mobile/src/services/api.js`
- `frontend-mobile/src/pages/OrderDetail.jsx`
- `frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-download-3427.test.jsx`
- `frontend-mobile/scripts/page-smoke/agreement-download-weapp-3427.test.jsx`
- `docs/spec/api/api.md`
- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`
- `docs/spec/features.md`
- `scripts/verify-3427.sh`
- `docs/evidence/3427/plan.md`
- `docs/evidence/3427/evidence.json`
- `docs/evidence/3427/pre-ready-3427.json`
- `docs/evidence/3427/R1-upload.txt`
- `docs/evidence/3427/R2-enable.txt`
- `docs/evidence/3427/R3-instance.txt`
- `docs/evidence/3427/R4-missing.txt`
- `docs/evidence/3427/R5-authz.txt`
- `docs/evidence/3427/R6-versioning.txt`
- `docs/evidence/3427/R7-mobile-h5.txt`
- `docs/evidence/3427/R8-mobile-weapp.txt`
- `docs/evidence/3427/R9-pc-admin.txt`
- `docs/evidence/3427/R10-weapp-build.txt`
- `docs/evidence/3427/R11-docs.txt`
- `docs/evidence/3427/R12-mutation.txt`

### Workload

- Size: L
- Basis: 2 个新后端 handler 文件 + 3 个新服务文件（docx 解析 / PDF 渲染 + 测试 / 存储扩展）+ 3 个既有后端文件（`oss_storage.go` 前缀集合、`media_registry.go`/`media_cleanup.go` 源类型、`main.go` 6 路由）+ 1 个字体资产包（3 文件）+ 1 个后端测试；前端 1 个 PC 页 + 3 个 PC 接线文件 + 1 个 PC 接线测试 + 2 个 platform 封装 + 移动端 api.js + 2 个订单详情副本 + 2 个 page-smoke；4 份文档；1 个证据 runner（12 模式）+ 12 条合同行；**零迁移、零新依赖**（fpdf 已在 go.mod）。
- Confidence: medium（主要风险：① fpdf 内嵌 CJK 字体的 CID 子集路径需在 P0 用例先证；② 与 #3428 同文件的存储/媒体源类型扩展需按合入后的实际符号对齐（`privateKeyPrefixes` 已是集合、`NewSignedAgreementStorage` 已存在），差异按 `plan_gap` 回 Architect；③ PC 端按仓内惯例只有接线断言，真实点击属人工回执；④ weapp `downloadFile` 合法域名是人工前置（D16/D12 ④），未配置时真机不可用但 jsdom 仍绿；⑤ Rev 4：模板选择口径已按 #3481 合入后的实际共享实现锁定（D17/D19），api.md §6.19 与 `r11` 断言同步更新；R8/R9 增失败路径诊断/后端 message 断言，需 fixreview 同步 runner 与用例并重生成 R8/R9/R11 + pre-ready 证据）
- 依赖说明：#3428 已合入 `158e6209b`（`status:done`，结构前置已满足）；#3481 已合入 `af39ca57c`（在 `origin/develop` 与分支基底 `b72762700` 内，D17/D19 只消费）；无未满足依赖。

## Dependencies

- #3428

*Model: DeepSeek V4.1 Flash 1214*





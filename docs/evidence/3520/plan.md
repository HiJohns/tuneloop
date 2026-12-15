## Accepted Plan (Rev 1)

Issue: #3520 — 顾客下单申请减免押金时，上传担保人信息，必须上传的其他证件应该变为：担保合同。并需要有担保合同模板下载处。
Checks-Index: v1
Tags: code:js, ui, doc

> **Analyze 上下文（light 节点只读；未运行 go/npm/make/pre-ready，未创建 worktree）**
>
> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:js,ui,doc" --files "frontend-mobile/src/pages/Checkout.jsx,frontend-mobile/src/pages-weapp/Checkout.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,frontend-mobile/src/utils/depositWaiver.js,frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf,frontend-mobile/scripts/page-smoke/guarantee-contract-h5-3520.test.jsx,frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx,frontend-mobile/src/i18n/locales/zh-CN.json,docs/spec/ui/ui.md,docs/cases/lease.md,docs/spec/features.md,docs/cases/h5-weapp-differences.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `diag-feasibility` / `fn-contract-check`。
> - `WARN:CHECK_CAP dropped=core-doc-check.md,core-update-audit.md,design-doc-coverage.md,frontend-ui-interaction-check.md,i18n-scan.md,presentation-contract.md,render-smoke-check.md,rich-content-check.md,ux-walkthrough.md,api-path-check.md,frontend-diag.md`：未选中模块按「不打开未选中模块」执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`（见 §10 末段）。
> - 本轮只读：`rg` / `sed` / `git show` / `gh issue view` / 只读 Python 检查本机字体（未运行任何 `go` / `npm` / `make` / `pre-ready`，未修改业务代码）。

---

### 0. 目标（一句话）

在确认订单页「差额押金」的担保人新增表单中，把必传的「其他证件*」改为「担保合同*」并提供可下载的担保合同模板（H5 + weapp 双端），且合同照片通过通用上传接口保存，不再误写入当前用户本人的第二证件/审核状态。

---

### 1. 现状核对（Analyze 只读扫描 `origin/develop`）

| # | 事实 | 位置 / 命令 | 结论 |
|---|------|-------------|------|
| 1 | 确认订单页 H5 与 weapp 为两份独立实现；差额押金仅 `SingleCheckout` 支持，批量结算只提交 `full/zero` | `frontend-mobile/src/pages/Checkout.jsx:533-605`、`1120-1130`；`frontend-mobile/src/pages-weapp/Checkout.jsx:540-660`、`1070-1080` | 改动点仅两处 `SingleCheckout` 担保人表单；批量无 reduced，不改 |
| 2 | 担保人新增表单第三项文案为「其他证件*」，内部 `IdPhotoUploader` 默认标签为「其他证件」；缺失校验文案为「请上传其他证件照（学生证/工作证）」 | `Checkout.jsx:323-324,589-590`；`pages-weapp/Checkout.jsx:434-435,643-644`；`components/IdPhotoUploader.jsx:280-281` | 需要改为「担保合同*」/「担保合同」与「请上传担保合同」 |
| 3 | 三个上传槽均复用 `IdPhotoUploader`，默认上传到 `POST /api/user/id-photo` 并带 `side=front|back|other`；`UploadIDPhoto` 对 `side=other` 会写 `users.id_photo_other`、重置 `id_photo_other_verified=false` 并创建 `second_doc` 审核批次 | `components/IdPhotoUploader.jsx:107-113,129-143`；`backend/handlers/user_onboarding.go:179-245` | 若第三槽继续走 `side=other`，上传担保合同照片会污染用户第二证件并触发人工审核；第三槽必须改用通用上传 `POST /api/upload`（返回 `data.url`，不改用户证件） |
| 4 | `POST /api/upload`（`HandleUpload`）已注册在 `userOptionalAuth`，接受图片并返回 `data.url`/`data.file_key` | `backend/main.go:742`；`backend/handlers/api.go:1158-1345`；`scripts/api-endpoint-check.sh --extract` → `POST /api/upload` 已存在 | 无需后端改动/新端点；`IdPhotoUploader` 增加可选 `uploadPath`/`label`，默认行为不变 |
| 5 | 担保人保存 `POST /api/user/guarantors` 仍要求 `other_cert_photo`（必填，文本 URL） | `backend/handlers/guarantor.go:68-82`；`backend/models/guarantor.go:18` | 后端字段保持兼容（历史字段名不改），前端传合同照片 URL 到 `other_cert_photo` |
| 6 | 仓库**没有**担保合同模板文件，也没有下载入口；先前推荐信模板由 `frontend-mobile/public/*.pdf` 静态资产 + `depositWaiver.js` 下载 helper 提供，已在 #3162 退役 | `git show ebe9850d1^:frontend-mobile/src/utils/depositWaiver.js`（旧 `waiverTemplateUrl` / `downloadLetterTemplate`）；`rg -n "担保合同|担保书" docs frontend-mobile/src` → 0 命中（除 `docs/evidence`/`tmp`） | 新增静态模板 PDF 与下载 helper；不依赖未合入的 #3427 模板管理端点 |
| 7 | `docs/spec/ui/ui.md:4361` 只写「勾选已保存担保人（>=2）并支持本页新增」，`docs/cases/lease.md:1044-1046` 只写新增担保人，无「担保合同」材料与模板下载步骤；`docs/cases/h5-weapp-differences.md` 无模板 PDF 下载路径差异条目 | `rg -n "担保人|其他证件" docs/spec/ui/ui.md docs/cases/lease.md docs/cases/h5-weapp-differences.md` | 需补核心文档与平台差异登记（`Core Update`） |
| 8 | 现有 page-smoke 无 Checkout 担保人表单文案/上传/模板下载断言 | `rg -n "担保人|其他证件|other_cert|gPhotoOther" frontend-mobile/scripts/page-smoke/*.jsx` → 0 命中 | 无既有断言翻转；新增 2 个定向 page-smoke 文件 |
| 9 | `POST /api/user/guarantors` 与 `POST /api/upload` 均在端点注册表；本单不新增端点/业务码/DB 迁移 | `bash scripts/api-endpoint-check.sh --check tmp/3520-endpoints.txt` → `OK=2 UNKNOWN=0 TOTAL=2` | 文档更新无需新增 API 章节；API 契约仅在实现说明中注明前端上传路径切换 |
| 10 | Node 22 为 weapp 构建前提（Taro v4 不支持 Node 24）；`frontend-mobile/node_modules` 已在主工作树；`taro-stub.js` 默认 `downloadFile` 返回 `{}`，测试需 spy | `AGENTS.md`「Node.js 版本要求」；`frontend-mobile/scripts/page-smoke/taro-stub.js` | `/work` 的 R4 必须用 Node 22，经 `heavy-run.sh` 跑单条构建；R2 weapp 测试需注入 `downloadFile/openDocument/setClipboardData` |

---

### 2. 口径设计（实现前锁定）

#### D1 文案与必传规则（双端一致）

- H5 `frontend-mobile/src/pages/Checkout.jsx` 与 weapp `frontend-mobile/src/pages-weapp/Checkout.jsx` 的担保人上传第三槽外标签：`t("其他证件*")` → `t("担保合同*")`。
- `IdPhotoUploader` 增加可选 `label` prop（默认仍走原 `labelMap`，不改变其它页面/注册页行为）；Checkout 第三槽传 `label={t("担保合同")}`，上传框内标签不再出现「其他证件」。
- 缺少第三槽时校验文案：`请上传担保合同`（删除「请上传其他证件照（学生证/工作证）」）。
- 其它两个槽（身份证正面/反面）文案与现有上传路径保持不变；不改批量结算（无 reduced 档）。

#### D2 担保合同模板静态资产

- 新增 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`（静态 PDF，公开模板非敏感材料；与旧推荐信模板同目录先例）。
- 模板内容要求（可打印/手写签署即可，含空白占位）：标题「担保合同（模板）」；承租人（姓名、身份证号、联系电话）；担保人（姓名、身份证号、联系电话、工作单位、联系地址）；被担保租赁事项（乐器名称/编号、租期、租金、押金）；基本担保条款与担保期间；承租人/担保人签字及日期栏；页面底部注明模板版本/使用说明。
- 模板由 `/work` 在重机器用本机可用工具（如 PyMuPDF/Pillow 排版并内嵌中文字体，或 Go `fpdf` + 现有 CJK 字体）生成后提交静态文件；R3 断言文件存在、`%PDF-` 魔数、非空且体积 > 2KB（不依赖运行时字体/网络）。
- 模板入口不依赖 #3427 的 `agreement_templates` 管理端点（未合入且订单前无 order_id）；后续替换为后台模板属 out-of-scope。

#### D3 模板下载 helper（H5 + weapp）

在 `frontend-mobile/src/utils/depositWaiver.js` 新增（复用已退役推荐信模板的跨端模式，改为担保合同）：

```js
export const GUARANTEE_CONTRACT_TEMPLATE_PATH = '/deposit-waiver-guarantee-contract-template.pdf'
export function guaranteeContractTemplateUrl(baseUrl = '') {
  const origin = (baseUrl || '').replace(/\/api\/?$/, '')
  return `${origin}${GUARANTEE_CONTRACT_TEMPLATE_PATH}`
}
export async function downloadGuaranteeContractTemplate(baseUrl) {
  const url = guaranteeContractTemplateUrl(baseUrl)
  if (!env.isMiniProgram) { window.open(url, '_blank'); return }
  try {
    const dl = await Taro.downloadFile({ url })
    if (dl.statusCode === 200 && dl.tempFilePath) {
      await Taro.openDocument({ filePath: dl.tempFilePath, fileType: 'pdf', showMenu: true })
      return
    }
    throw new Error('download failed')
  } catch {
    Taro.setClipboardData({
      data: url,
      success: () => dialog.toast(t('已复制模板链接，请在浏览器打开下载')),
    })
  }
}
```

- URL 唯一源：`GUARANTEE_CONTRACT_TEMPLATE_PATH` 常量；H5 点击「下载担保合同模板」→ `window.open` 新窗口打开/下载；weapp → `Taro.downloadFile` + `Taro.openDocument({fileType:'pdf'})`；失败（含 `downloadFile` 域名未白名单）**不得静默** → `setClipboardData` 复制 URL + toast 提示。
- 模板下载入口渲染在「担保人信息」区域（`depositWaived && canReduceDeposit` 时始终可见，`data-testid="guarantee-template-download"`），使用 Taro `View`/`Text`（禁止原生 HTML 交互标签）；点击事件绑定 `downloadGuaranteeContractTemplate(env.apiBaseUrl)`。
- weapp `downloadFile` 合法域名配置（`docs/topics/media/oss.md:46` 既有待办）仍属部署侧前置，不影响 R2 的失败降级路径；清单不写成已完成。

#### D4 合同上传路径（避免污染用户第二证件）

- `IdPhotoUploader` 增加可选 `uploadPath`（默认空字符串 = 保持现状 `/user/id-photo`）与 `label`；当 `uploadPath` 非空时：
  - 上传 URL 改为 `${base}${uploadPath}`（Checkout 第三槽传 `uploadPath="/upload"` → `POST /api/upload`），不发送 `side` 语义依赖；响应 `data.url` 仍走既有 `onChange`；
  - 删除（`handleRemove`）只清本地 `url`/`pendingFile` 并触发 `onChange('')`，**不得**调用 `DELETE /api/user/id-photo`（否则会清掉用户本人证件照）。
- 第三槽由 `IdPhotoUploader side="other" uploadPath="/upload" label={t("担保合同")} onChange={setGPhotoOther}` 承载；其余调用点不传新 prop，默认行为逐字不变。
- 保存担保人请求体沿用 `other_cert_photo: gPhotoOther`（后端必填字段兼容，不改 Go 模型/迁移/API 路径）；`id_photo_front/back` 仍沿用既有 `IdPhotoUploader` 行为（不由本单扩展）。
- 负面约束：第三槽上传不得命中 `/api/user/id-photo`（静态检查 + render 断言均覆盖）。

#### D5 范围边界

- 仅改 `SingleCheckout` 的担保人新增表单（差额押金展开后）；不改 `BatchCheckout`、不改后端、不改 #3427/#3428/#3429 协议能力。
- `other_cert_photo` 仍是 API 字段名；`users.id_photo_other` / 第二证件审核流程不受本单第三槽上传副作用影响。

---

### 3. Core Update

[Core Update Required]

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §8.1（`4361` 附近） | 只写「勾选已保存担保人（>=2）并支持本页新增」，无担保人材料槽位与模板下载口径 | 补担保人新增表单口径：身份证正/反面 + 第三槽「担保合同*」（不再出现「其他证件*」；缺失提示「请上传担保合同」）；担保合同通过 `POST /api/upload` 上传、不修改用户本人第二证件；「担保人信息」区提供「下载担保合同模板」入口（H5 新窗口打开；weapp `downloadFile`+`openDocument`，失败复制链接并 toast；模板静态路径 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`） | 核心 UI 文档是控件可达与文案验收依据；不登记会导致审核/后续改动回退为「其他证件」 |
| `docs/cases/lease.md` 差额押金确认订单流程段（`1044-1052` 附近） | 只写新增担保人并勾选 ≥2 位，无第三项材料与模板步骤 | 在确认订单页新增担保人步骤补：① 点击「下载担保合同模板」（H5/weapp 双端）；② 填写担保人信息并上传身份证正反面 + 必需「担保合同」照片；③ 保存并选中 ≥2 位担保人；明确模板为静态模板且上传走通用上传接口 | 用例文档是客服/验收权威口径，缺模板与材料名称会让验收无据可查 |
| `docs/spec/features.md` 押金三态/协议材料链（`31-36` 附近） | 只写差额需 ≥2 担保人及 #3428 协议签订链，未写确认页担保人第三项材料 | 在三场景/材料说明补一句：确认页差额担保人表单必传「担保合同」照片并提供模板下载（静态模板；#3427 订单协议实例下载仍属独立链路）；不改变既有推荐信退役口径 | 功能需求文档需记录产品材料变更（其他证件 → 担保合同） |
| `docs/cases/h5-weapp-differences.md` §2 | 无担保合同模板下载的跨端实现差异条目（A13 仅泛化文件落地） | 新增 A33 行：H5 `window.open` 新窗口打开/下载静态 PDF；weapp `Taro.downloadFile` → `Taro.openDocument({fileType:'pdf'})`，失败 `setClipboardData` + toast；判定为平台机制差异、**两端用户可见结果等价**（均可取得模板/可访问链接，失败不静默） | AGENTS.md 强制同步要求：实现前登记新出现的 H5↔weapp 平台差异 |

---

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 H5 确认订单页担保人表单：担保合同文案/模板下载/必传校验/上传与保存 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/scripts/page-smoke/guarantee-contract-h5-3520.test.jsx` | `bash scripts/verify-3520.sh r1` | 顾客 token + `pricingV2`（`deposit=10000`,`deposit_reduced=3000`）；打开「差额押金」并点「+ 新增担保人」；仅上传身份正/反面时点「保存」；再上传担保合同并点「保存」 | H5（vitest + jsdom：`render(`/`fireEvent`/`screen`） | 页面渲染「担保合同*」且无「其他证件*」；上传框内标签「担保合同」；「下载担保合同模板」可见，点击 `window.open('/deposit-waiver-guarantee-contract-template.pdf','_blank')`；缺合同时 `dialog.alert` 为「请上传担保合同」且无旧文案；第三槽上传命中 `/api/upload`、不命中 `/api/user/id-photo`（side=other）；保存 body `other_cert_photo` = 返回 URL | `bash scripts/verify-3520.sh r1` → `docs/evidence/3520/R1-checkout-h5.txt` |
| R2 weapp 确认订单页担保人表单：担保合同文案/模板下载成功与降级/上传路径 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx` | `bash scripts/verify-3520.sh r2` | weapp 环境标志（`window.__wxjs_environment='miniprogram'` + `vi.resetModules()`）+ 顾客 token + `pricingV2`；打开差额与新增担保人；模板点击成功路径与 `downloadFile` reject 失败路径；选图并上传担保合同槽 | weapp 渲染分支（vitest + jsdom：`render(`/`fireEvent`/`screen` + spy `Taro.chooseImage/downloadFile/openDocument/setClipboardData`） | 渲染「担保合同*」且无「其他证件*」；模板链接存在；点击成功 → `Taro.downloadFile` 入参 URL 以 `/deposit-waiver-guarantee-contract-template.pdf` 结尾，`Taro.openDocument` 入参 `{fileType:'pdf'}`；点击失败 → `Taro.setClipboardData({data:URL})` 且 `dialog.toast` 提示；担保合同选图上传命中 `/api/upload`、不命中 `/api/user/id-photo` | `bash scripts/verify-3520.sh r2` → `docs/evidence/3520/R2-checkout-weapp.txt` |
| R3 静态模板资产、文档同步与旧文案清零 | `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`、`frontend-mobile/src/utils/depositWaiver.js`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`、`docs/spec/features.md`、`docs/cases/h5-weapp-differences.md` | `bash scripts/verify-3520.sh r3` | 修后源码与文档 | 文档/静态资产（Linux host） | 模板 PDF 存在、首 5 字节 `%PDF-`、大小 > 2048；helper 常量路径与文件名一致；`ui.md`/`cases/lease.md`/`features.md` 含「担保合同」「下载担保合同模板」等口径，`h5-weapp-differences.md` 含 A33 与 `downloadFile`/`openDocument`；H5/weapp Checkout 源码不再含 `请上传其他证件照（学生证/工作证）` 与 `t("其他证件*")`；副本删掉关键文本的负例可判红 | `bash scripts/verify-3520.sh r3` → `docs/evidence/3520/R3-template-docs.txt` |
| R4 weapp 构建产物与移动端 lint/既有证件上传回归 | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/src/utils/depositWaiver.js`、`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx` | `bash scripts/verify-3520.sh r4` | 修后源码（Node 22） | weapp 构建 + ESLint + 既有 page-smoke（Linux host） | `npm run build:weapp` exit 0；`dist-weapp/**/*.wxml`（除 `base.wxml`）原生 HTML 交互/媒体标签命中数=0；产物含「下载担保合同模板」或「担保合同*」；改动文件 ESLint `no-undef`=0；既有 `id-photo-flow-3160.test.jsx` 全绿（默认 `IdPhotoUploader` 行为未回退） | `bash scripts/verify-3520.sh r4` → `docs/evidence/3520/R4-weapp-build.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | H5 jsdom：顾客 token + `fixtures.pricingV2`；`fetch` mock 拦截 `/user/guarantors`、`/user/id-photo`、`/api/upload`、`/user/idcard-ocr`；文件 `front.jpg`/`back.jpg`/`contract.jpg`；`dialog.alert` spy、`window.open` spy | H5 `/checkout?id=inst-1` → 点击「差额押金」→「+ 新增担保人」→ 点击「下载担保合同模板」→ 上传三个槽 → 保存担保人 | `docs/evidence/3520/R1-checkout-h5.txt` |
| R2 | weapp jsdom：`window.__wxjs_environment='miniprogram'` + `vi.resetModules()`；顾客 token + `fixtures.pricingV2`；spy `Taro.chooseImage`、`Taro.downloadFile`（一次成功一次 reject）、`Taro.openDocument`、`Taro.setClipboardData`；`fetch` mock | weapp `pages-weapp/Checkout` 单品差额 → 展开新增担保人 → 模板下载成功/失败两路径 → 担保合同选图上传 | `docs/evidence/3520/R2-checkout-weapp.txt` |
| R3 | 修后 `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`、`depositWaiver.js`、3 份核心文档 + `h5-weapp-differences.md`；负例：`tmp/` 复制一份删掉文档关键句/旧文案仍存在的模拟副本 | 静态文件检查 + 文档/源码 grep + 负例判定（不使用生产 UI 替代 R1/R2） | `docs/evidence/3520/R3-template-docs.txt` |
| R4 | 修后 `frontend-mobile` 源码（Node 22）；`dist-weapp` 构建产物；ESLint 改动文件；既有 `scripts/page-smoke/id-photo-flow-3160.test.jsx` | `npm run build:weapp` + wxml 原生标签探针 + `npx eslint` + `vitest id-photo-flow-3160` | `docs/evidence/3520/R4-weapp-build.txt` |

### Assertions

- headers：每份产物首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- title/section order：Verification Matrix → G0 Golden Acceptance → Artifact Provenance → Evidence Contract → Evidence Types → Input Truth & Tool Preflight → Decision Lock → Out of Scope → Files → Workload。
- row count：矩阵 4 行、合同 4 行（ID 恰为 `R1`..`R4`，1:1）。
- derived values：R1/R2 的 token 全为 1（除显式期望值 0 的 `R4_ESLINT_NOUNDEF=0`、`R4_NATIVE_WXML_HITS=0`、`R4_BUILD_EXIT=0`）；R3 的资产/文档 token 全为 1。
- provenance：`commit` = 本单 fix commit；`dirty=false`（产物先写 `tmp/` 再 `cp`）。
- negative：`R1_LABEL_CONTRACT=1` 时 `R1_OLD_LABEL_ABSENT=1` 且 `R1_CONTRACT_UPLOAD_ENDPOINT=1`；`R2_FAIL_FALLBACK_CLIPBOARD=1`；`R3_OLD_COPY_ABSENT=1` 且 `R3_NEG_MISSING_DOC_TEXT=1`；`R4_NATIVE_WXML_HITS=0` 且 `R4_IDPHOTO_REGRESSION=1`。
- 禁止出现：产物内 `RESULT: FAIL`、`MISMATCH`、`ERROR`（runner 自检异常必须使对应行 FAIL）。

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3520/R1-checkout-h5.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3520/R2-checkout-weapp.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3520/R3-template-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3520/R4-weapp-build.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3520.sh r1` | `docs/evidence/3520/R1-checkout-h5.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 断言全绿 | `R1_RENDER=1`、`R1_LABEL_CONTRACT=1`、`R1_OLD_LABEL_ABSENT=1`、`R1_TEMPLATE_LINK=1`、`R1_TEMPLATE_URL=1`、`R1_CONTRACT_REQUIRED_ALERT=1`、`R1_CONTRACT_UPLOAD_ENDPOINT=1`、`R1_SAVE_BODY_CONTRACT=1`、`R1_OK=1` | 仍显示「其他证件*」或提示「请上传其他证件照（学生证/工作证）」→ `R1_OLD_LABEL_ABSENT`/`R1_CONTRACT_REQUIRED_ALERT` 取 0；第三槽仍上传 `/api/user/id-photo` → `R1_CONTRACT_UPLOAD_ENDPOINT` 取 0；模板链接 URL 缺文件名/不是新窗口 → `R1_TEMPLATE_URL` 取 0 | dev |
| R2 | `bash scripts/verify-3520.sh r2` | `docs/evidence/3520/R2-checkout-weapp.txt` | exit 0 + `verify_lib_finish` 对账 + `@testing-library` render/fireEvent/screen 断言全绿（weapp 分支） | `R2_RENDER=1`、`R2_LABEL_CONTRACT=1`、`R2_OLD_LABEL_ABSENT=1`、`R2_TEMPLATE_LINK=1`、`R2_TEMPLATE_URL=1`、`R2_DOWNLOAD_FILE=1`、`R2_OPEN_DOCUMENT=1`、`R2_FAIL_FALLBACK_CLIPBOARD=1`、`R2_CONTRACT_UPLOAD_ENDPOINT=1`、`R2_OK=1` | weapp 点击模板未调用 `downloadFile` 或未 `openDocument(fileType:'pdf')` → `R2_DOWNLOAD_FILE`/`R2_OPEN_DOCUMENT` 取 0；下载失败静默吞错（无 clipboard/toast）→ `R2_FAIL_FALLBACK_CLIPBOARD` 取 0；第三槽仍走 `/api/user/id-photo` → `R2_CONTRACT_UPLOAD_ENDPOINT` 取 0 | dev |
| R3 | `bash scripts/verify-3520.sh r3` | `docs/evidence/3520/R3-template-docs.txt` | exit 0 + `verify_lib_finish` 对账 + 文件/文档静态断言 + 负例判定 | `R3_TEMPLATE_EXISTS=1`、`R3_TEMPLATE_PDF_MAGIC=1`、`R3_TEMPLATE_SIZE_OK=1`、`R3_HELPER_PATH_MATCH=1`、`R3_UI_DOC=1`、`R3_CASES_DOC=1`、`R3_FEATURES_DOC=1`、`R3_H5_WEAPP_DIFF_DOC=1`、`R3_OLD_COPY_ABSENT=1`、`R3_NEG_MISSING_DOC_TEXT=1`、`R3_OK=1` | 模板文件缺失/非 PDF/过小 → 对应 token 取 0；文档缺担保合同/模板下载口径 → 对应 token 取 0；Checkout 仍含旧文案 → `R3_OLD_COPY_ABSENT` 取 0；负例副本删关键文本后检测器未判红 → `R3_NEG_MISSING_DOC_TEXT` 取 0 | dev |
| R4 | `bash scripts/verify-3520.sh r4` | `docs/evidence/3520/R4-weapp-build.txt` | exit 0 + `verify_lib_finish` 对账 + Node 22 weapp 构建 exit 0 + wxml 原生标签探针 + ESLint + 既有 page-smoke 全绿 | `R4_BUILD_EXIT=0`、`R4_NATIVE_WXML_HITS=0`、`R4_BUNDLE_CONTRACT=1`、`R4_ESLINT_NOUNDEF=0`、`R4_IDPHOTO_REGRESSION=1`、`R4_OK=1` | 构建失败 → `R4_BUILD_EXIT` 非 0；用原生 `<button>/<input>` 渲染模板下载/上传区 → `R4_NATIVE_WXML_HITS` > 0；改坏默认 `IdPhotoUploader` 上传 → `R4_IDPHOTO_REGRESSION` 取 0；lint 出现 `no-undef` → `R4_ESLINT_NOUNDEF` > 0 | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | vitest + jsdom 真实渲染 H5 确认订单页，`render(`/`fireEvent`/`screen` 断言控件、弹窗文案、下载调用、上传 URL 与保存 body |
| R2 | render | vitest + jsdom 真实渲染 weapp 分支，断言标签/模板下载成功与降级/上传 URL |
| R3 | static | 静态资产魔数/大小 + 文档与源码静态断言 + 负例（不替代 R1/R2 的 render 证据；Decision Lock D7 豁免） |
| R4 | static | weapp 构建产物探针 + ESLint + 既有 page-smoke 回归（非 UI 行为行，UI 行为由 R1/R2 覆盖） |

### Input Truth & Tool Preflight

- Source of truth：Issue #3520 正文 + `origin/develop` 源码；`backend/handlers/guarantor.go` 的 `other_cert_photo` 必填口径与 `/api/upload` 路由注册为现状事实。
- 差异核对（只读）：
  - `rg -n "其他证件|请上传其他证件照|gPhotoOther|other_cert_photo" frontend-mobile/src/pages/Checkout.jsx frontend-mobile/src/pages-weapp/Checkout.jsx` → 仅两处 Checkout 的标签/校验/提交字段；`IdPhotoUploader.jsx:280` 默认标签 `other: '其他证件'`。
  - `backend/handlers/user_onboarding.go:179-245`：`POST /api/user/id-photo` 且 `side=other` 会写用户 `id_photo_other`、重置 verified 并建 second_doc 批次 → 本单第三槽必须绕开该端点（改用 `/api/upload`）。
  - `POST /api/upload`（`main.go:742`）与 `POST /api/user/guarantors`（`main.go` userOptionalAuth 组）均存在；`scripts/api-endpoint-check.sh --extract` 可复现。
  - `rg -n "downloadFile|openDocument|模板" docs/cases/h5-weapp-differences.md` → 无担保合同模板下载差异条目，需新增 A33。
- 工具前置：Node 22（`nvm` v22，Taro v4 不支持 Node 24）；`frontend-mobile/node_modules` 已安装；`vitest` 配置别名 `@tarojs/components`/`@tarojs/taro` 指向 shim/stub；重命令经 `scripts/heavy-run.sh --scope host` 单条执行；缺失依赖时 runner 输出 `MISSING_INFRA` 并 exit 2（不得判 PASS）。
- 工具盲区：① jsdom 不证明真机渲染；weapp 真机下载/`openDocument` 与 `downloadFile` 域名白名单属发布/人工回执（D6/D7），R2 只证分支调用与降级；② `window.open` 只证调用 URL，不证浏览器弹窗拦截；③ 模板 PDF 内容不做法律文本自动审核，R3 只证静态资产可用与文档口径；④ `npm run build:weapp` 在无 Node 22 的环境必须 fail 并记录，不得用 H5 构建替代。
- 损坏输入/失败出口：模板下载 `downloadFile` 非 200 或抛错 → clipboard 复制 URL + toast（不得静默）；`IdPhotoUploader` 自定义上传响应非 200/非 20000 → 走既有中文错误提示（不静默）；第三槽未上传 → 「请上传担保合同」。

### Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 第三槽文案固定为「担保合同*」/「担保合同」，缺失提示固定为「请上传担保合同」；删除 Checkout 旧「其他证件*」校验文案 | Architect（Issue 正文） | Issue 标题/正文逐字要求；两端一致 | 若产品要求保留「其他证件」补充说明 → 回 Architect 修订计划（不得同时保留旧必传文案） |
| D2 模板为静态 PDF `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`，含承租/担保/租赁物/金额/签字栏；不依赖未合入的 #3427 | Architect | Issue 要求「担保合同模板下载处」；订单创建前无 order_id，不能复用 #3427 订单实例端点；旧推荐信模板有静态 public 先例 | 若 Owner 要求改用后台模板库 → 需等 #3427 合入并另立公开模板端点，本单改 `blocked`（不就地等待） |
| D3 H5 `window.open(url,'_blank')`；weapp `Taro.downloadFile` → `openDocument({fileType:'pdf'})`，失败 `setClipboardData` + toast | Architect | 两端平台能力差异；失败必须显式可见（非静默） | 若 weapp 域名白名单未配置 → 现有降级仍可用且记录 ops 清单，不回退 `/uploads` 直链或静默 |
| D4 第三槽合同上传走 `POST /api/upload`（`IdPhotoUploader` 新增可选 `uploadPath`+`label`），不走 `POST /api/user/id-photo`；自定义上传删除仅清本地状态 | Architect | 现状 `side=other` 会污染用户第二证件并重置审核（事实 3）；`/api/upload` 已有且返回 URL（事实 4） | 若 `IdPhotoUploader` 默认行为改变 → R4 既有 `id-photo-flow-3160` 回归判红，必须保持默认路径不变 |
| D5 后端 `other_cert_photo` 字段/模型/接口保持不变，仅前端展示与上传路径调整；不改 `/api/user/guarantors` 契约 | Architect | 最小变更；旧数据与 API 兼容；无后端测试/迁移成本 | 若产品要求新增 `contract_photo` 字段 → 另立后端 Issue（本单不扩面） |
| D6 模板末尾/文档标注 weapp `downloadFile 合法域名` 为既有部署前置（`docs/topics/media/oss.md:46`）；不写成已完成 | Architect | 平台配置需人工后台操作；本单提供 clipboard 降级 | 发布后若真机仍失败 → 核查白名单配置并走验收清单，不归因代码 |
| D7 R3/R4 的 `evidence_type: static` 属非行为行（资产/文档/构建产物/ESLint/回归），Owner 静态豁免已由本计划声明；R1/R2 用 render 覆盖真实 UI 行为 | Architect | 遵循 verification-matrix §2.1/§2.2 与既有 static 豁免先例（#3172 D7） | 若评审拒绝豁免 → 回 Architect 将静态检查并入 render 行（不删断言） |
| D8 `BatchCheckout` 无 reduced 档、不新增担保人表单，保持不动；`docs/spec/ui/ui.md`/`cases/lease.md` 只更新确认页担保人口径 | Architect | 现状 `BatchCheckout` 仅 `full/zero`（事实 1） | 若批量差额需求到达 → 另立 Issue |
| D9 检查模块：selector 返回 baseline + `diag-feasibility`/`fn-contract-check`；未选中模块执行内联最小步骤并登记 `SKIP:CHECK_NOT_SELECTED`（见 Out of Scope 末行） | Architect | 已锁定 | 无阻塞 |

### Out of Scope

- 后端端点/模型/迁移/审核状态机改动（`POST /api/user/guarantors` 字段 `other_cert_photo` 保持；`backend/` 不改）。
- #3427 协议模板管理/后台启用/订单实例 PDF；#3428 签署件上传审核；#3429 支付/发货门禁；#3165 差额档整体整合（仍 holdon）。
- 担保人身份证正面/反面现有上传路径（`IdPhotoUploader` 默认 `/user/id-photo`）与 OCR 行为的重构（仅新增可选 props，不改其默认调用链）。
- `BatchCheckout` 批量结算的担保人表单（当前不支持 reduced 档）。
- 模板文本的法律审查、多语言模板、在线电子签（e签宝等）；
- 模板 PDF 的中文文本自动提取断言（R3 仅断言魔数/大小/文件名一致性；模板可读性由文档与人工查看保证）。
- 既有文档中与 #2357/#2352 相关的过时描述清理（非本单引入，另立）。
- `SKIP:CHECK_NOT_SELECTED core-doc-check`（内联：3 份核心文档 + 平台差异文档已在 Core Update 逐条列出修改点）、`SKIP:CHECK_NOT_SELECTED core-update-audit`（内联：Core Update 表逐项列目标/内容/原因）、`SKIP:CHECK_NOT_SELECTED frontend-ui-interaction-check`（内联：R1/R2 用 `render(`/`fireEvent`/`screen` 断言两端控件与文案，R4 检查 weapp 产物无原生标签）、`SKIP:CHECK_NOT_SELECTED i18n-scan`（内联：新增中文 key 加入 `zh-CN.json`，`t()` 恒等回退）、`SKIP:CHECK_NOT_SELECTED render-smoke-check`（内联：R1/R2 为真实 jsdom render 冒烟）。

### Files（变更文件清单）

- `frontend-mobile/src/pages/Checkout.jsx`
- `frontend-mobile/src/pages-weapp/Checkout.jsx`
- `frontend-mobile/src/components/IdPhotoUploader.jsx`
- `frontend-mobile/src/utils/depositWaiver.js`
- `frontend-mobile/public/deposit-waiver-guarantee-contract-template.pdf`
- `frontend-mobile/src/i18n/locales/zh-CN.json`
- `frontend-mobile/scripts/page-smoke/guarantee-contract-h5-3520.test.jsx`
- `frontend-mobile/scripts/page-smoke/guarantee-contract-weapp-3520.test.jsx`
- `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`
- `docs/spec/ui/ui.md`
- `docs/cases/lease.md`
- `docs/spec/features.md`
- `docs/cases/h5-weapp-differences.md`
- `scripts/verify-3520.sh`
- `docs/evidence/3520/plan.md`
- `docs/evidence/3520/evidence.json`
- `docs/evidence/3520/pre-ready-3520.json`
- `docs/evidence/3520/R1-checkout-h5.txt`
- `docs/evidence/3520/R2-checkout-weapp.txt`
- `docs/evidence/3520/R3-template-docs.txt`
- `docs/evidence/3520/R4-weapp-build.txt`

### Workload

- Size: M
- Basis: 4 个前端实现文件（H5/weapp Checkout 副本 + IdPhotoUploader + depositWaiver helper）+ 1 个静态 PDF 模板 + 1 个 i18n 字典 + 2 个 page-smoke 测试 + 4 份文档 + 1 个证据 runner + 4 条合同行；无后端/DB 改动
- Confidence: high（核心为既有双端页面的同构文案/入口 + 可选上传路径，风险集中在 weapp 下载分支与既有 IdPhotoUploader 默认行为回归，均已设 R4 回归与 R2 降级用例）

## Dependencies

无

*Model: DeepSeek V4.1 Flash 1214*


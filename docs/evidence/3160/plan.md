## Accepted Plan (Rev 2)

Issue: #3160 — [Task] Fix ID-photo upload error surfacing and preconditions

Checks-Index: v1

Tags: code:frontend

> 来源：Issue 正文（背景 4 条缺陷 / 目标 1–4 / 改动清单 / 验收建议 R1–R6）+ 本轮代码实测（行号见 `## 背景与缺口`）+ `scripts/select-checks.sh` 选中模块（`light-heavy`、`verification-matrix`、`plan-completeness`、`api-path-check`、`frontend-diag`）+ 预生产 2026-12-07 15:43–16:09 事件（第二证件上传 403/40902 但前端只显示通用失败）。
> `[Core Update Required]`：本单把 `docs/spec/ui/ui.md`（核心文档：删除二次确认文案、证件照上传失败文案来源、核身页新增「状态加载失败」出口类）写成硬规则，必须同单同步（见 `## Core Update`）。`docs/cases/id-photos.md` 同批同步（非核心文档）。
> `WARN:CHECK_UNKNOWN_TAG status:todo`：选择器把状态标签当未知 tag 报告；未选中模块按 `SKIP:CHECK_NOT_SELECTED <module>` 处理，不额外读取。
> 类型说明：Issue 以 `[Task]` 注册、无 `bug` 标签，故不套用 Bug Reflection Matrix；但本单仍有红绿实证行（R9），见 `## Decision Lock` D7。

> **Rev 2 增量（本版唯一变化）**：`/work` 在执行中报 `root_cause: plan_gap`（评论「计划未登记『被翻转的既有断言』」）——Rev 1 引入的 D2 语义（已知 ASCII message 走 L1/L3 码表）使既有用例 `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx:82` 的旧期望变红。本版按 AGENTS.md「语义变更：必须翻转旧断言」补齐三件事，**除下列增量外与 Rev 1 逐字一致**（唯一随动项：D9 的行范围由 `r1..r11` 更新为 `r1..r12`）：
> 1. `### Files` 登记该既有测试文件（否则 pre-ready P6 会以「changed files not declared in the plan」判红）；
> 2. 新增 `## 被翻转的既有断言（语义变更，强制）`，逐条给出「文件:行 / 旧期望 → 新期望 / 理由 / 红绿」，并记录**被否决的两个替代做法**（改夹具让它修前修后同绿；放宽正则让通用串重新判绿）；
> 3. 新增验收行 **R12**（该用例定向回放 + 修后新期望的 token 化证据），矩阵 / G0 / 合同 / Provenance / Files / Workload 同步。
> Rev 2 选择器复核（含新增的既有用例文件）：`bash ~/.config/opencode/scripts/select-checks.sh --tags "code:frontend,status:accepted,size:M" --files "frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx,frontend-mobile/src/components/IdPhotoUploader.jsx,scripts/verify-3160.sh,docs/spec/ui/ui.md" --list` → `light-heavy` / `verification-matrix` / `plan-completeness` / `api-path-check` / `contract-check`；本版新增行按 `verification-matrix.md` §2.1 硬规则（固定 7 列表头、单产物、可判定断言 + 负例）落地，未新增任何端点或合约面（`POST`/`DELETE /api/user/id-photo` 与 `GET /api/users/me` 均沿用 Rev 1 `## Input Truth` 的 `api-endpoint-check.sh --extract` 结论）。

## 背景与缺口（本轮实测，可复现）

1. **上传失败不解析响应体**：`IdPhotoUploader.jsx:86` 与 `:157` 在解析前先 `if (!resp.ok) throw new Error('upload failed')`，`:87`/`:158` 的 `JSON.parse`/`resp.json()` 与 `:88`/`:159` 的 `resolveUploadError` 都排在其后 → 403/40902 的 `message` 永不参与文案；`:20-24` 的 `describeUploadError` 把 `'upload failed'` 直接判为通用兜底，用户只看到「证件照上传失败，请检查网络后重试」（预生产复现：连续重试 10 分钟仍不知原因）。
2. **`resolveUploadError` 只认认证码**：`services/api.js:354-362` 的 `UPLOAD_AUTH_CODES` 仅 `[40100,40104,40105,40106,40107]` 且只覆盖 `status===401`；`40902`/`40002`/`40003`/`40004` 等业务拒绝一律返回 `null`。全仓 12 个上传调用点都走它（`ShippingInterface`、`FaceVerify`、`ReceiveConfirm`、`StaffReceiveConfirm`、`ReceivingInterface`、`RepairRequestDetail`、`InstrumentLossDetail`、`ReturnConfirm`、`TransitReceive`、`ReceivingRepairScan` 等），因此不改其既有语义（见 D2）。
3. **ASCII 网络错误外溢**：同一 `describeUploadError`（`:20-24`）对 `TypeError: Failed to fetch` 之类返回原文英文，与「必须展示中文原因」（`docs/cases/id-photos.md` §上传失败与重试口径）不一致。
4. **第二证件未做正反面前置拦截**：`EditProfile.jsx:251-255` 的 `gateSecondDoc` 只校验 `secondDocType` 与 student 介绍信；`idPhotoFront`/`idPhotoBack` 只在 `:339-341` 作为**提示文字**渲染，上传入口 `:332-337` 仍可点 → 必然打到后端 `UploadIDPhoto`（`backend/handlers/user_onboarding.go:114-127`，403 + 40902 + `reasons=["no_id_photo"]`）。
5. **删除无二次确认且吞错**：`IdPhotoUploader.jsx:202-219` 直接发 `DELETE`，`catch { /* ignore */ }` 后**无条件** `setUrl('')` + `onChange('')` + `onClear()` → 服务端 401/500 时本地与服务端分叉（下次进入又「回来了」），且 `reportUploadState` 从未被调用：删除成功后该槽的历史上传失败态（`EditProfile.jsx:131-144` 聚合，`:146-152` 保存门禁）不会被清除，用户会看到「证件照上传未成功（身份证正面）」而无法保存。
6. **核身页把取数失败当「没上传」**：`FaceVerify.jsx:25` `hasIdPhoto` 初值 `false`，`:86-107` 的 `fetchStatus` 失败只 toast 且 `finally setLoading(false)` → `:552` 命中 `!hasIdPhoto` 渲染「⚠️ 请先上传身份证或学生证照片」；weapp `:584` 因此永不渲染相机、H5 `:867` 因此永不渲染采集组件（核心流程走不通），且用户被引导去编辑资料页做与真实状态无关的操作。

## 变更点（实现步骤）

### 1. `frontend-mobile/src/services/api.js`：上传失败文案单一出口

- 新增导出 `resolveUploadFailureMessage(resp, data, fallback)`：
  1. `const authErr = resolveUploadError(resp, data)` → 命中则返回认证文案（保持 `api.js:350-362` 现有语义与 12 处调用点行为不变）；
  2. 否则返回 `resolveErrorMessage(data, fallback)` —— 服务端 CJK `message` 原样透传（`services/errorMessages.js` 的 L2/L4 层已是该语义），已知 ASCII message 走 L1/L3 码表；
  3. `data` 缺失/解析失败 → 返回 `fallback`。
- **不**修改 `resolveUploadError` 的签名、返回集与判定条件（避免一次性改变 12 个上传页的既有行为）。

### 2. `frontend-mobile/src/components/IdPhotoUploader.jsx`：解析顺序反转 + 中文兜底 + 删除确认/失败保护

- 新增内部 `readUploadJson(resp)`：weapp `JSON.parse(resp.data)`（字符串，解析失败 → `{}`），H5 `await resp.json()`（抛错 → `{}`）；**先解析，再判定**。
- `uploadToServer`（`:70-109`）与 `uploadPending`（`:139-176`）改为同一顺序：
  1. `const json = await readUploadJson(resp)`；
  2. `if (!resp.ok) throw new Error(resolveUploadFailureMessage(resp, json, t('证件照上传失败，请检查网络后重试')))`；
  3. 其余分支（`resolveUploadError` → `json.code === 20000` → `resolveErrorMessage`）保持现状语义。
- `describeUploadError`（`:20-24`）增加中文约束：非 CJK 的 `raw`（如 `Failed to fetch`、`NetworkError`）一律回落 `fallback`，只有 CJK 文案可直出（保留 `'upload failed'` 兜底判定）。
- `handleRemove`（`:202-219`）改为：
  1. `const ok = await dialog.confirm(t('删除后需重新上传并重新审核，确定删除该证件照？'))`；`if (!ok) return`（不发请求、不改状态）；
  2. 发 `DELETE /api/user/id-photo?side=<side>` 后归一化响应（weapp `{statusCode,data}` / H5 `Response`）→ `{ok, json}`；
  3. 失败（`!ok` 或 `code !== 20000`）→ `notifyFailure(resolveUploadFailureMessage(resp, json, t('删除失败，请重试')))` 且**不改任何本地状态**（照片保留、上传失败态保持不变）；
  4. 成功 → `setUrl('')`、`setPendingFile(null)`、`onChange('')`、`onClear()`，并 `reportUploadState('done')` 清除该槽的上传失败态。

### 3. `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`：`gateSecondDoc` 前置判据前移

- `gateSecondDoc`（`:251-255`）第一行插入：`if (!idPhotoFront || !idPhotoBack) return t('请先上传身份证正反面，再上传第二证件')`，**置于**类型/介绍信分支之前：
  - 门禁不依赖类型选择，`#3162` 删除类型/介绍信分支后本判据仍成立（见 `## 与同批 Issue 的文件级协调`）；
  - 返回文案在 `IdPhotoUploader.handleSelect`（`:112-122`）里经 `dialog` 展示并中断上传，**不发请求**（R3）。
- `:339-341` 的既有提示文字保留（提前可见，作为解释性提示）。

### 4. `frontend-mobile/src/pages/FaceVerify.jsx`：取数三态（unknown / yes / no）

- `:25` `hasIdPhoto` 改为 `idPhotoState`（`'unknown' | 'yes' | 'no'`，初值 `'unknown'`）；三处使用点同步：`:552`、`:584`、`:867`。
- `fetchStatus`（`:86-107`）：成功 → `setIdPhotoState(有任一证件照 ? 'yes' : 'no')`；`catch` → `setIdPhotoState('unknown')` 且保留既有 toast；`finally setLoading(false)` 不变。
- `renderStatusBar`：`verified` 之后新增 `idPhotoState === 'unknown'` 分支 —— 黄色条「加载失败，请重试」+ 「重试」入口（`onClick` 调 `retryFetchStatus`：`setLoading(true)` + `fetchStatus()`）；`!hasIdPhoto` 分支改为仅在 `idPhotoState === 'no'` 时渲染（**unknown 不得出现「请先上传身份证」**）。
- weapp 状态卡片分支（`:584`）：条件改为 `loading || status === 'verified' || idPhotoState !== 'yes' || status === 'pending_review'`（unknown 走静态卡片，**不渲染相机**），卡片内 `renderExitControls()`（`:146-163`）保持 —— 满足 `ui.md` §2.6.2a「任何状态都必须有可见出口」（#3006）。
- H5 分支（`:867`）：`hasIdPhoto` 改为 `idPhotoState === 'yes'`，避免 unknown 时渲染采集入口。

### 5. 测试与证据脚本

- `frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`（新增，`@testing-library/react` 真 `render(` + `fireEvent`）：
  - `IdPhotoUploader`：403+`code=40902` 上传 → 提示含服务端原文（R1）；`defer`+`sessionUpload` 的 `uploadPending()` 同一语义（R2）；删除确认取消（R4）；删除失败保留（R5）；删除成功清失败态 → 保存不再被误阻断（R6）；`Failed to fetch` 不泄漏英文（R1 负例 token）。
  - `EditProfile`：正反面缺失时点第二证件上传 → 零 `side=other` 请求 + 中文前置提示；正反面就绪后请求确实发出（R3 双向断言）。
  - `FaceVerify`：weapp 形态（`vi.mock('../../src/platform')` 取 `index.weapp` + `env.isMiniProgram` getter，沿用 `face-verify-exit-3006.test.jsx` 写法）/ H5 形态（真实 `browser.js`）各一组（R7/R8）。
- `frontend-mobile/scripts/page-smoke/id-photo-prefix-3160.spec.jsx`（新增，`.spec.jsx` 不进 `npm run smoke`，沿用 `checkout-defect.spec.jsx` 隔离约定）：import 由 `scripts/verify-3160.sh r9` 从 `git show <fix_commit>^:frontend-mobile/src/components/IdPhotoUploader.jsx` 生成的 `frontend-mobile/src/components/IdPhotoUploaderPrefix.jsx` 副本，断言「修前行为 = 只出现通用串」（R9 红）。
- `frontend-mobile/vitest.prefix3160.config.js`（新增）：仅 include 上述 `.spec.jsx`（与 `vitest.defect.config.js` 同构）。
- `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`（**既有用例，同单翻转一条断言**，明细见 `## 被翻转的既有断言` F1）：该文件首个用例的失败夹具 `jsonFailure()`（`500` + `code=50015` + `message='internal error'`）在新语义下命中 L3 码表 → 提示改为「身份服务配置异常，请联系平台管理员处理」。改动范围**仅限**该用例第 82 行的期望（改为断言码表文案 + 断言**不是**通用兜底串），并新增 `UPLOAD_MAPPED_MSG` / `UPLOAD_GENERIC_FALLBACK` 两个 token 供 R12 对账；同文件其余断言（`UPLOAD_CALLED`、`FAILURE_REASON_ZH`、`ONCHANGE_ON_FAIL`、FaceCapture 两例、EditProfile 两例）与夹具一律不动。
- `scripts/verify-3160.sh`（新增，r1–r12；`source scripts/verify-lib.sh`、首行 `verify_lib_provenance 3160`、末行 `verify_lib_finish 3160`）：vitest/ESLint 经 `~/.config/opencode/scripts/heavy-run.sh`（host 锁只覆盖单条命令）；`.spec.jsx` 的副本文件在 r9 结束时删除；`r12` 用 `vitest run --config vitest.config.js scripts/page-smoke/id-photo-upload-3007.test.jsx -t "never reports success on failure"` 定向回放被翻转的用例，token 正则 `^((UPLOAD_MAPPED_MSG|UPLOAD_GENERIC_FALLBACK|ONCHANGE_ON_FAIL)=[0-9]+)$`。

## 被翻转的既有断言（语义变更，强制）

> 依据：AGENTS.md「语义变更：必须翻转旧断言」+ 本轮 `/work` 的 `root_cause: plan_gap` 评论。Rev 1 的 D2 让上传失败文案统一走 `resolveErrorMessage`（L1 message → L2 CJK → L3 code 家族 → L5 fallback），`#3007` 的一条既有断言编码的是**修前缺陷行为**（一律通用兜底），必须同批翻转并留下红绿。

| # | 文件:行 | 旧期望（修前口径） | 新期望（修后口径，本单执行） | 理由 | 红绿实证 |
|---|---------|--------------------|------------------------------|------|----------|
| F1 | `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx:82` | `expect(reason).toMatch(/证件照\|上传\|网络\|重试/)`；夹具 `jsonFailure()` = `{ok:false,status:500,code:50015,message:'internal error'}`，修前提示「证件照上传失败，请检查网络后重试」 | 夹具不变；改为 `expect(reason).toContain('身份服务配置异常')` + `expect(reason).not.toBe('证件照上传失败，请检查网络后重试')`；并 emit `UPLOAD_MAPPED_MSG` / `UPLOAD_GENERIC_FALLBACK` | `50015` 在 `ERROR_CODE_MAP`（`services/errorMessages.js`）映射「身份服务配置异常，请联系平台管理员处理」。旧断言唯一能命中的就是**修前缺陷产物**（通用兜底串），保留它等于把「服务端原因到不了用户」写成期望；新期望同时钉住「码表文案出现」与「通用兜底不再出现」 | 修前源码：`reason` = 通用兜底串 → `toContain('身份服务配置异常')` **FAIL（红）**；修后：码表文案 → **PASS（绿）**。R12 断言 `UPLOAD_MAPPED_MSG=1` / `UPLOAD_GENERIC_FALLBACK=0` |

**夹具保留 ASCII `message` 的理由（预答 reviewer 疑问）**

- 真实后端 `50015` 的 message 固定为 `身份服务配置异常，请联系平台管理员处理`（`backend/handlers/iam_failure.go:33` 的 `iamConfigErrorMessage`，CJK）→ 真实响应走 L2 原样透传；此时用户看到的最终文案**同样是**「身份服务配置异常，请联系平台管理员处理」，F1 的断言目标与真实一致。
- 夹具保留 `message='internal error'`（ASCII）是为了让用例**实际穿过 L3 code 家族层**：网关/中间件拒绝、上游代理改写 body 时正是「已知码 + ASCII/空 message」的形态。若把夹具改成 CJK message，L3 层在这条链路上就再无覆盖，`resolveUploadFailureMessage` 的 L3 分支等于只靠 R1（CJK）与 R9（红绿）间接证明。
- 因此**不改夹具**（与 Rev 1 保持一致），只翻转期望。

**为什么必须翻转而不是绕开（被否决的替代做法，含负例）**

| 替代做法 | 否决理由 | 必须仍成立的负例 |
|----------|----------|------------------|
| A1 把夹具 `code` 改成码表未登记的值（如 `50999`），断言逐字保留 | 新期望仍是通用兜底串，该用例**修前修后都绿** → 无法证明语义已翻转，「旧行为不再发生」无证据（正是本单要防的绿灯缺陷） | 若回落到 A1：`UPLOAD_MAPPED_MSG` 变为 0 且 `UPLOAD_GENERIC_FALLBACK` 变为 1 → R12 FAIL |
| A2 保留 `50015`，把期望放宽为 `/证件照\|上传\|网络\|重试\|服务/` | 码表里 `50000`「服务器开小差了」等文案也含「服务」，鉴别力不足；更关键的是通用兜底串仍能命中 → 缺陷回归时保持绿灯 | 若回落到 A2：修前源码也判绿 → R9/R12 的红绿对照失效，R12 FAIL |
| B 改 D2（上传链路跳过 L3 码表，只用认证 → CJK → 兜底） | 与仓库「错误码表是唯一出口」口径分叉；`40303`「access denied」等已知码会退回「请检查网络后重试」，诱导用户无效重试——正是 #3160 事件（用户连试 10 分钟）的形态；且 `resolveUploadError` 之外的 12 个上传调用点语义会被间接改动 | 若实现成「任何非 2xx 一律兜底串」：R1 的 `UPLOAD_SERVER_MSG_PRESENT` 变 0 → R1 FAIL |

**不改变的断言（显式声明「保持」）**

- `id-photo-upload-3007.test.jsx` 其余断言：`UPLOAD_CALLED=1`、`FAILURE_REASON_ZH=1`、`ONCHANGE_ON_FAIL=0`、FaceCapture 两例（`FACE_CHOOSE_TOAST`/`FACE_SILENT_CATCH`/`FACE_PICK_PREVIEW`）、EditProfile 两例（`SAVE_BLOCKED_ON_UPLOAD_FAIL`/`FALSE_SUCCESS_TOAST`/`NORMAL_SAVE_OK`）——新语义不改变它们的期望，保持原样。
- 本单 R1–R11 的断言与期望值不变；R1（403+`40902` 中文原文透传）是本次翻转的**反向对照**（CJK 文案不得被码表覆盖），翻转 F1 未触碰其鉴别力。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/ui/ui.md` §2.6.2 身份证照片区（:831-848） | 「即时上传/替换/删除」，未规定失败文案来源与删除确认 | 「行为」列补三条硬规则：① 上传失败必须先解析响应体并展示服务端 `message` 原文，禁止只显示通用「证件照上传失败」；② 删除需二次确认（文案见 §2.25）；③ 删除失败不得清空本地预览；④ 第二证件入口在 `id_photo_front`/`id_photo_back` 任一为空时**阻止上传**（不止提示） | R1/R3/R4 的目标口径；现文档只覆盖 #2037 的「禁用/提示」宽口径 |
| `docs/spec/ui/ui.md` §2.25 删除/移除确认文案（:1822-1830） | 三行（网点成员/商户成员/系统管理员标记删除） | 新增一行「删除证件照 → 「删除后需重新上传并重新审核，确定删除该证件照？」」 | 确认文案在本文档单一 owner，避免散落组件 |
| `docs/spec/ui/ui.md` §2.6.2a 核身页出口（:940-950） | 五类状态（loading/status-only/自动核身/桌面微信/相机采集） | 新增第六类「状态加载失败（`/api/users/me` 失败）」：显示「加载失败，请重试」+ 重试入口，**不得**显示「请先上传身份证」，出口控件（返回 + 暂不实名认证）仍必须存在 | R5 的目标口径；保持 #3006「任何状态可退出」不变量 |
| `docs/cases/id-photos.md` §上传失败与重试口径（:288-296） | 「uploadFile 失败 → 显示中文原因（登录态失效 / 网络 / 服务端文案）」 | 明确优先级与硬约束：非 2xx 必须先读响应体；服务端 CJK `message` 原样展示；ASCII 原始错误不得外溢；解析失败才用通用兜底 | #3007 已要求「服务端文案」，本次把执行顺序与 ASCII 约束写成可判定条款 |
| `docs/cases/id-photos.md` §查看规则（:298 起） | 只写「删除自己的一面」 | 补「删除需二次确认；删除失败照片不得消失；删除成功清除该槽上传失败态」 | R3/R4/R6 的用例口径 |
| `docs/cases/id-photos.md` §上传规则-前置规则（:279-283） | 已有「未提供身份证照时不得提交第二证件（后端拒绝 + 前端引导）」 | 把「前端引导」细化为「编辑资料页 `gateSecondDoc` 先行拦截，不发请求」 | R2 的目标口径 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮核对 |
|------|------|----------|
| 上传/删除契约 | `backend/handlers/user_onboarding.go:97-127`（`POST /api/user/id-photo`：side 白名单 → `side=other` 需正反面 → 40902 `no_id_photo`）、`:331-375`（`DELETE /api/user/id-photo?side=`：40004 / 40400 / 50000） | 路由经 `bash scripts/api-endpoint-check.sh --extract` 核对：`POST /api/user/id-photo`、`DELETE /api/user/id-photo`、`GET /api/users/me`、`GET /api/config`、`POST /api/auth/registration-sessions/:id/id-photo` 均在册 |
| 上传响应形状 | `frontend-mobile/src/platform/browser.js:97-113`（返回 `Response`）、`index.weapp.js:90-124`（返回 `{ok,status,data}`，`data` 为字符串） | 两侧归一化由 `readUploadJson` 承担（weapp 需 `JSON.parse`） |
| 错误文案解析层序 | `frontend-mobile/src/services/errorMessages.js:1-125`、`services/errorMessageResolution.mjs` | 服务端 CJK `message` 走 L2/L4 原样透传；`resolveErrorMessage` 是唯一出口，不新写码表 |
| 门禁与保存门禁 | `EditProfile.jsx:131-144`（上传态聚合）、`:146-152`（保存阻断）、`:251-255`（`gateSecondDoc`）、`:332-341`（第二证件上传入口与提示） | 门禁为纯前端前置，后端 40902 仍是权威（本单不改后端） |
| 核身页现状 | `FaceVerify.jsx:25-26`、`:86-107`（`fetchStatus`）、`:146-163`（出口控件）、`:552`/`:584`/`:867` | 三处使用点全部定位；`loading` 初值 `true`，失败也在 `finally` 置 `false` |
| 渲染基线 | `frontend-mobile/vitest.config.js`（jsdom + `@testing-library/react`，include `scripts/page-smoke/**/*.test.jsx`）、`scripts/page-smoke/setup.js`、`face-verify-exit-3006.test.jsx`（weapp platform mock 写法）、`id-photo-upload-3007.test.jsx`（`IdPhotoUploader` H5 渲染 + `alertSpy` 写法） | 三条渲染路径（上传组件 / 编辑资料页 / 核身页）均已有可复用夹具 |
| 文档权威 | `docs/spec/ui/ui.md`（§2.6.2 / §2.25 / §2.6.2a）、`docs/cases/id-photos.md`（§上传规则 / §上传失败与重试口径 / §查看规则） | 旧口径行号见 `## Core Update` |

**差异核对与损坏输入拒绝**

- 服务端 message 是**唯一**可展示原因；前端码表只做已知映射（`errorMessages.js`）。不得把 40002 之类的「码 → 固定文案」白名单硬编码进上传链路（同一 40002 在后端承载数十条不同语义）。
- 响应体非 JSON（网关 502 HTML、空 body）→ 必须走中文兜底，不得把 HTML/英文原文塞给用户。
- `40902` 有 `no_id_photo` 与 `no_intro_letter` 两种原因，文案一律取 `message` 原文，不按码猜测。
- 删除路径失败**不得**改动 `url`/`pendingFile`/`onChange`/`onClear`/上传态任何一项（照片与服务端保持一致）；只有 `code === 20000` 才允许清空。
- 核身页 `unknown` 是独立状态，不得折叠为 `no`（否则重现「请先上传身份证」假提示与不可达核心流程）。
- 证据产物只写 `docs/evidence/3160/`；`tmp/` 仅作运行期中转，不作证据。

**Tool preflight（盲区）**

- 盲区 1：`plan-lint` 只校验 token 文本，不校验业务语义；每条期望由 jsdom `render(` 用例承担。
- 盲区 2：jsdom 渲染**等价于**生产入口的组件树（同一 `.jsx` 源码），但不覆盖微信原生渲染层（真机观感、`<camera>` 权限）；weapp 真机与 `npm run build:weapp` 由 Gate-Board #2450 波次与 `waitForConfirm` 跟进项承担（见 Out of Scope）。
- 盲区 3：`IdPhotoUploader` 的 weapp 分支用 `Taro.chooseImage`（`taro-stub.js` 打桩）；本单改动的路径是**选图之后**的上传/删除，与 `chooseImage` 无关。
- 盲区 4：`resolveUploadFailureMessage` 依赖 `errorMessages.js` 的层序；若上游层序变更，R1/R2 的原文断言会先红，属预期。
- 盲区 5：r9 的修前副本来自 `git show <fix_commit>^`，若 fix commit 的父提交不含 `IdPhotoUploader.jsx`（浅克隆）→ 显式 FAIL，不得 skip。
- 盲区 6：`scripts/select-checks.sh` 报 `WARN:CHECK_UNKNOWN_TAG status:todo`，已记入计划头；未选中模块按 `SKIP:CHECK_NOT_SELECTED` 处理。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 立即上传失败展示服务端原文 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/services/api.js` | `bash scripts/verify-3160.sh r1` | 修后；fixture：`POST /api/user/id-photo` 返回 403 + `code=40902` + `message=请先上传身份证正反面，再提交第二证件` | H5（jsdom `@testing-library` `render(`） | 弹层文案含「请先上传身份证正反面」；不等于仅通用「证件照上传失败…」；不出现 ASCII 原文；失败不调用 `onChange` | `bash scripts/verify-3160.sh r1` 产出 `docs/evidence/3160/R1-upload-error.txt` |
| R2 延迟上传（defer/会话）失败同一语义 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/services/api.js` | `bash scripts/verify-3160.sh r2` | 修后；fixture：`defer` + `sessionUpload.sessionId` 调 `uploadPending()`，会话端点返回 403 + 40902 | H5（jsdom `render(`） | 同样展示服务端原文；`uploadPending()` 返回 `null`（父组件可感知失败）；不出现纯通用串 | `bash scripts/verify-3160.sh r2` 产出 `docs/evidence/3160/R2-defer-upload-error.txt` |
| R3 第二证件正反面前置拦截 | `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3160.sh r3` | 修后；fixture A：`GET /api/users/me` 无 `id_photo_front/back`；fixture B：两图俱在 | H5 + weapp 共享 `.jsx`（jsdom `render(`） | A：选择第二证件文件后**零** `side=other` POST，且提示含「请先上传身份证正反面」；B：同样操作**发出** 1 次 POST（防永久拦截） | `bash scripts/verify-3160.sh r3` 产出 `docs/evidence/3160/R3-second-doc-gate.txt` |
| R4 删除确认取消 | `frontend-mobile/src/components/IdPhotoUploader.jsx` | `bash scripts/verify-3160.sh r4` | 修后；fixture：已上传 `initialUrl`，`dialog.confirm` 返回 false | H5（jsdom `render(` + `fireEvent`） | 出现确认框；**零** `DELETE /api/user/id-photo` 请求；预览仍在（`onChange` 未被调用） | `bash scripts/verify-3160.sh r4` 产出 `docs/evidence/3160/R4-delete-confirm-cancel.txt` |
| R5 删除失败不清本地状态 | `frontend-mobile/src/components/IdPhotoUploader.jsx` | `bash scripts/verify-3160.sh r5` | 修后；fixture：确认后 `DELETE` 返回 500 + `message=同步用户资料失败，请稍后重试` | H5（jsdom `render(`） | 预览仍在；提示为中文（服务端原文或「删除失败，请重试」）；`onChange`/`onClear` 均未调用；上传失败态不变 | `bash scripts/verify-3160.sh r5` 产出 `docs/evidence/3160/R5-delete-failure.txt` |
| R6 删除成功清除该槽失败态 | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `bash scripts/verify-3160.sh r6` | 修后；fixture：先上传失败（记录失败态）→ 确认删除成功（20000）→ 点「保存」 | H5（jsdom `render(`） | 删除请求发出 1 次；该槽失败态被清除；保存不再提示「证件照上传未成功」 | `bash scripts/verify-3160.sh r6` 产出 `docs/evidence/3160/R6-delete-success-state.txt` |
| R7 核身页取数失败（weapp） | `frontend-mobile/src/pages/FaceVerify.jsx` | `bash scripts/verify-3160.sh r7` | 修后；fixture：`GET /api/users/me` 返回 500；`GET /api/config` 正常（`auto_enabled=false`） | weapp（platform mock 取 `index.weapp`，jsdom `render(`） | 出现「加载失败，请重试」；**不出现**「请先上传身份证」；有重试入口；两个出口控件均在；不渲染相机 | `bash scripts/verify-3160.sh r7` 产出 `docs/evidence/3160/R7-faceverify-weapp-error.txt` |
| R8 核身页取数失败（H5）与恢复 | `frontend-mobile/src/pages/FaceVerify.jsx` | `bash scripts/verify-3160.sh r8` | 修后；fixture：首次 `/api/users/me` 500，点「重试」后返回 20000 + 有证件照 | H5（真实 `browser.js`，jsdom `render(`） | 失败态同 R7 且不渲染采集组件；重试成功后采集组件出现（核心流程可继续） | `bash scripts/verify-3160.sh r8` 产出 `docs/evidence/3160/R8-faceverify-h5-error.txt` |
| R9 红绿负例：修前「只显示通用串」不得复现 | `frontend-mobile/scripts/page-smoke/id-photo-prefix-3160.spec.jsx`、`frontend-mobile/src/components/IdPhotoUploader.jsx` | `bash scripts/verify-3160.sh r9` | 修后；fixture：同一 403+40902 响应分别打给 `git show <fix_commit>^` 的副本与修后源码 | H5（jsdom `render(`） | 修前副本：只出现通用串（=1）；修后源码：含服务端原文（=1）；两者结论不同（=1）；副本测试确实执行（=1） | `bash scripts/verify-3160.sh r9` 产出 `docs/evidence/3160/R9-redgreen.txt` |
| R10 文档口径同步（static） | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3160.sh r10` | 修后 | 文档 | ui.md 含删除二次确认文案、「加载失败，请重试」第六类状态、上传失败服务端原文规则、第二证件阻止上传规则；cases 含解析顺序与删除成功/失败口径 | `bash scripts/verify-3160.sh r10` 产出 `docs/evidence/3160/R10-docs.txt` |
| R11 变更文件 ESLint `no-undef` 归零（static） | `frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/services/api.js`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx` | `bash scripts/verify-3160.sh r11` | 修后（Node 22） | 源码 | 定向 ESLint `no-undef` 错误数 0 且 exit 0（warning 不阻塞） | `bash scripts/verify-3160.sh r11` 产出 `docs/evidence/3160/R11-eslint.txt` |
| R12 既有断言翻转（`#3007` 定向回放，F1） | `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` | `bash scripts/verify-3160.sh r12` | 修后；fixture：`jsonFailure()` = `500` + `code=50015` + `message='internal error'`（ASCII 非 CJK，命中 L3 码表） | H5（jsdom `@testing-library` `render(` 真 `IdPhotoUploader`） | 弹层文案含「身份服务配置异常」（码表文案）；**不等于**通用兜底「证件照上传失败，请检查网络后重试」；失败不调用 `onChange` | `bash scripts/verify-3160.sh r12` 产出 `docs/evidence/3160/R12-flip-3007.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact（路径/类型） |
|--------|----------------------|-------------------|-----------------------|
| R1 | `stubGlobal('fetch')` → `/user/id-photo` 返 `{ok:false,status:403,json:async()=>({code:40902,message:'请先上传身份证正反面，再提交第二证件',data:{reasons:['no_id_photo']}})}`；`<IdPhotoUploader side="front" onChange={spy}/>` + `fireEvent.change(input[type=file])` | `IdPhotoUploader.uploadToServer`（组件真渲染，生产上传路径） | `docs/evidence/3160/R1-upload-error.txt`（逐行 `NAME=VALUE`） |
| R2 | `defer` + `sessionUpload={{sessionId:'s-3160'}}`，`ref.current.uploadPending()`；会话端点同上返回 403/40902 | `IdPhotoUploader.uploadPending`（注册期会话上传路径） | `docs/evidence/3160/R2-defer-upload-error.txt` |
| R3 | A：`/users/me` 返回 `{id_photo_front:null,id_photo_back:null}`；B：返回两图 URL；两次都在第二证件 `input[type=file]` 触发 `change` | `EditProfile` 的第二证件 `IdPhotoUploader.beforeUpload=gateSecondDoc` | `docs/evidence/3160/R3-second-doc-gate.txt` |
| R4 | `initialUrl='/uploads/media/front.jpg'`，`vi.spyOn(dialog,'confirm').mockResolvedValue(false)`，点击预览右上角删除 | `IdPhotoUploader.handleRemove` | `docs/evidence/3160/R4-delete-confirm-cancel.txt` |
| R5 | 同 R4 但 `confirm→true`，`DELETE` 返 500 `{code:50000,message:'同步用户资料失败，请稍后重试'}` | `IdPhotoUploader.handleRemove` | `docs/evidence/3160/R5-delete-failure.txt` |
| R6 | 先让 POST 失败（403/40902）记录失败态 → 再 `confirm→true` + `DELETE` 20000 → 点「保存」 | `EditProfile.handleSave` + `IdPhotoUploader.handleRemove` 联动 | `docs/evidence/3160/R6-delete-success-state.txt` |
| R7 | `vi.mock('../../src/platform')`→`index.weapp` + `isMiniProgram=true`；`/users/me` 500，`/config` `{auto_enabled:false}` | `FaceVerify`（weapp 分支） | `docs/evidence/3160/R7-faceverify-weapp-error.txt` |
| R8 | 真实 `src/platform/browser.js`；`/users/me` 首次 500，点「重试」后 20000+`id_photo_front` | `FaceVerify`（H5 分支） | `docs/evidence/3160/R8-faceverify-h5-error.txt` |
| R9 | `git show <fix_commit>^:frontend-mobile/src/components/IdPhotoUploader.jsx` → `src/components/IdPhotoUploaderPrefix.jsx`；同一 403/40902 夹具分别打给副本与现源码 | 两份组件的 `uploadToServer` | `docs/evidence/3160/R9-redgreen.txt` |
| R10 | 两份文档当前文本 | `grep -n` 契约断言（`scripts/verify-3160.sh r10`） | `docs/evidence/3160/R10-docs.txt` |
| R11 | 5 个变更文件 | `node_modules/.bin/eslint`（Node 22） | `docs/evidence/3160/R11-eslint.txt` |
| R12 | `jsonFailure()`（`{ok:false,status:500,code:50015,message:'internal error'}`）+ `<IdPhotoUploader side="front" onChange={spy}/>` + `fireEvent.change(input[type=file])` | `IdPhotoUploader.uploadToServer` → `resolveUploadFailureMessage` → `resolveErrorMessage` 的 L3 码表（`ERROR_CODE_MAP[50015]`） | `docs/evidence/3160/R12-flip-3007.txt`（逐行 `NAME=VALUE`） |

### Assertions

- headers：每个产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；末行 `RESULT: PASS`。
- row count：R1=4 tokens、R2=3、R3=3、R4=3、R5=3、R6=3、R7=6、R8=5、R9=4、R10=6、R11=2、R12=3（逐行 `NAME=VALUE`，取值见合同「期望值」列）。
- ID set：`UPLOAD_SERVER_MSG_PRESENT`、`UPLOAD_GENERIC_ONLY`、`UPLOAD_ASCII_LEAK`、`UPLOAD_ONCHANGE_CALLS`；`DEFER_SERVER_MSG_PRESENT`、`DEFER_GENERIC_ONLY`、`DEFER_RETURN_NULL`；`GATE_OTHER_REQUESTS`、`GATE_HINT_PRESENT`、`GATE_READY_REQUESTS`；`CONFIRM_SHOWN`、`CANCEL_DELETE_REQUESTS`、`CANCEL_PHOTO_KEPT`；`FAIL_DELETE_PHOTO_KEPT`、`FAIL_DELETE_MSG_ZH`、`FAIL_DELETE_STATE_UNCHANGED`；`OK_DELETE_REQUESTS`、`OK_DELETE_CLEARS_FAILURE`、`OK_DELETE_SAVE_NOT_BLOCKED`；`WEAPP_FAIL_MSG_PRESENT`、`WEAPP_FAKE_HINT`、`WEAPP_RETRY_ENTRY`、`WEAPP_EXIT_CONTROLS`、`WEAPP_CAMERA_RENDERED`、`WEAPP_RENDER_FATAL`；`H5_FAIL_MSG_PRESENT`、`H5_FAKE_HINT`、`H5_RETRY_RECOVERS`、`H5_CAPTURE_RENDERED`、`H5_RENDER_FATAL`；`PREFIX_GENERIC_ONLY`、`PREFIX_SPEC_RAN`、`POSTFIX_SERVER_MSG`、`REDGREEN_DIFFERS`；`DOC_UI_PHOTO_DELETE_CONFIRM`、`DOC_UI_KERNEL_ERROR_STATE`、`DOC_UI_UPLOAD_ERROR_SOURCE`、`DOC_UI_SECOND_DOC_GATE`、`DOC_CASES_UPLOAD_ERROR_SOURCE`、`DOC_CASES_DELETE_RULES`；`ESLINT_NO_UNDEF`、`ESLINT_EXIT`；`UPLOAD_MAPPED_MSG`、`UPLOAD_GENERIC_FALLBACK`、`ONCHANGE_ON_FAIL`。
- language：代码/注释英文；用户可见文案中文（新增文案经 `t()` 或经 `dialog` 出口，与既有页面一致）。
- derived values：`UPLOAD_GENERIC_ONLY = 弹层文案是否仅为通用兜底串（1/0）`；`GATE_OTHER_REQUESTS = 带 side=other 的 POST 次数`；`WEAPP_EXIT_CONTROLS = 同时存在的出口控件数（期望 2）`；`ESLINT_NO_UNDEF = no-undef 错误行数`；`DOC_*` = 目标表述命中数。
- provenance：`# commit=` 取本单 `fix(issue-3160)` 提交；`dirty=false`（未跟踪的 evidence 产物不计）。
- negative（必须出现的「不该发生」证据）：
  - `UPLOAD_GENERIC_ONLY=0`、`UPLOAD_ASCII_LEAK=0`、`UPLOAD_ONCHANGE_CALLS=0` —— 通用串/英文/假成功都不得出现；
  - `DEFER_GENERIC_ONLY=0`、`DEFER_RETURN_NULL=1` —— 延迟上传不得静默当成功；
  - `GATE_OTHER_REQUESTS=0`（A）与 `GATE_READY_REQUESTS=1`（B）—— 门禁既不得放行也不得永久拦截；
  - `CANCEL_DELETE_REQUESTS=0`、`CANCEL_PHOTO_KEPT=1` —— 取消即零副作用；
  - `FAIL_DELETE_PHOTO_KEPT=1`、`FAIL_DELETE_STATE_UNCHANGED=1` —— 删除失败不得清空；
  - `OK_DELETE_SAVE_NOT_BLOCKED=1` —— 删除后不得残留失败态阻塞保存；
  - `WEAPP_FAKE_HINT=0`、`WEAPP_CAMERA_RENDERED=0`、`WEAPP_RENDER_FATAL=0`、`WEAPP_EXIT_CONTROLS=2` —— 假提示/相机/渲染崩溃/出口缺失四类回归都不得出现；
  - `H5_FAKE_HINT=0`、`H5_CAPTURE_RENDERED=0`、`H5_RENDER_FATAL=0`；
  - `PREFIX_GENERIC_ONLY=1` 与 `POSTFIX_SERVER_MSG=1` 同时成立（`REDGREEN_DIFFERS=1`）—— 修前行为必须可复现为红，修后为绿；
  - `UPLOAD_MAPPED_MSG=1` 且 `UPLOAD_GENERIC_FALLBACK=0` —— 既有用例 F1 翻转后，已知 ASCII 码必须给码表文案，通用兜底串不得复现（修前源码打同一夹具时这两值必然相反 → R12 FAIL）；
  - `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0`。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3160.sh r1` | `docs/evidence/3160/R1-upload-error.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等）+ jsdom `@testing-library render(` 断言 | `UPLOAD_SERVER_MSG_PRESENT=1`、`UPLOAD_GENERIC_ONLY=0`、`UPLOAD_ASCII_LEAK=0`、`UPLOAD_ONCHANGE_CALLS=0` | 仍先 `throw 'upload failed'` 再解析：`UPLOAD_SERVER_MSG_PRESENT` 变 0、`UPLOAD_GENERIC_ONLY` 变 1 → 本行 FAIL | dev |
| R2 | `bash scripts/verify-3160.sh r2` | `docs/evidence/3160/R2-defer-upload-error.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言 | `DEFER_SERVER_MSG_PRESENT=1`、`DEFER_GENERIC_ONLY=0`、`DEFER_RETURN_NULL=1` | 只修立即上传分支：`DEFER_SERVER_MSG_PRESENT` 变 0 → 本行 FAIL | dev |
| R3 | `bash scripts/verify-3160.sh r3` | `docs/evidence/3160/R3-second-doc-gate.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言 | `GATE_OTHER_REQUESTS=0`、`GATE_HINT_PRESENT=1`、`GATE_READY_REQUESTS=1` | 门禁写成永久拦截：`GATE_READY_REQUESTS` 变 0 → 本行 FAIL；门禁缺失：`GATE_OTHER_REQUESTS` 变 1 → 本行 FAIL | dev |
| R4 | `bash scripts/verify-3160.sh r4` | `docs/evidence/3160/R4-delete-confirm-cancel.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` + `fireEvent` 断言 | `CONFIRM_SHOWN=1`、`CANCEL_DELETE_REQUESTS=0`、`CANCEL_PHOTO_KEPT=1` | 无确认直接删除：`CONFIRM_SHOWN` 变 0、`CANCEL_DELETE_REQUESTS` 变 1 → 本行 FAIL | dev |
| R5 | `bash scripts/verify-3160.sh r5` | `docs/evidence/3160/R5-delete-failure.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言 | `FAIL_DELETE_PHOTO_KEPT=1`、`FAIL_DELETE_MSG_ZH=1`、`FAIL_DELETE_STATE_UNCHANGED=1` | 沿用 `catch {}` 后无条件清空：`FAIL_DELETE_PHOTO_KEPT` 变 0 → 本行 FAIL | dev |
| R6 | `bash scripts/verify-3160.sh r6` | `docs/evidence/3160/R6-delete-success-state.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言 | `OK_DELETE_REQUESTS=1`、`OK_DELETE_CLEARS_FAILURE=1`、`OK_DELETE_SAVE_NOT_BLOCKED=1` | 删除成功不 `reportUploadState('done')`：`OK_DELETE_CLEARS_FAILURE` 变 0、`OK_DELETE_SAVE_NOT_BLOCKED` 变 0 → 本行 FAIL | dev |
| R7 | `bash scripts/verify-3160.sh r7` | `docs/evidence/3160/R7-faceverify-weapp-error.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言（platform mock） | `WEAPP_FAIL_MSG_PRESENT=1`、`WEAPP_FAKE_HINT=0`、`WEAPP_RETRY_ENTRY=1`、`WEAPP_EXIT_CONTROLS=2`、`WEAPP_CAMERA_RENDERED=0`、`WEAPP_RENDER_FATAL=0` | `hasIdPhoto` 仍是布尔：`WEAPP_FAKE_HINT` 变 1、`WEAPP_FAIL_MSG_PRESENT` 变 0 → 本行 FAIL | dev |
| R8 | `bash scripts/verify-3160.sh r8` | `docs/evidence/3160/R8-faceverify-h5-error.txt` | exit 0 + token 值相等 + jsdom `@testing-library render(` 断言（真实 browser 平台层） | `H5_FAIL_MSG_PRESENT=1`、`H5_FAKE_HINT=0`、`H5_RETRY_RECOVERS=1`、`H5_CAPTURE_RENDERED=0`、`H5_RENDER_FATAL=0` | 重试按钮只 toast 不重取：`H5_RETRY_RECOVERS` 变 0 → 本行 FAIL | dev |
| R9 | `bash scripts/verify-3160.sh r9` | `docs/evidence/3160/R9-redgreen.txt` | exit 0 + token 值相等 + 修前副本 `@testing-library render(` 红 / 修后绿 | `PREFIX_GENERIC_ONLY=1`、`PREFIX_SPEC_RAN=1`、`POSTFIX_SERVER_MSG=1`、`REDGREEN_DIFFERS=1` | 修前副本也变绿（副本没真正加载旧码）：`PREFIX_GENERIC_ONLY` 变 0 → 本行 FAIL；实例化失败仍判绿：`PREFIX_SPEC_RAN` 变 0 → 本行 FAIL | dev |
| R10 | `bash scripts/verify-3160.sh r10` | `docs/evidence/3160/R10-docs.txt` | exit 0 + token 值相等（文档 `grep` 命中数） | `DOC_UI_PHOTO_DELETE_CONFIRM=1`、`DOC_UI_KERNEL_ERROR_STATE=1`、`DOC_UI_UPLOAD_ERROR_SOURCE=1`、`DOC_UI_SECOND_DOC_GATE=1`、`DOC_CASES_UPLOAD_ERROR_SOURCE=1`、`DOC_CASES_DELETE_RULES=1` | 只改代码不改文档：任一 `DOC_*` 变 0 → 本行 FAIL | dev |
| R11 | `bash scripts/verify-3160.sh r11` | `docs/evidence/3160/R11-eslint.txt` | exit 0 + token 值相等（`no-undef` 计数） | `ESLINT_NO_UNDEF=0`、`ESLINT_EXIT=0` | 新增未定义标识符：`ESLINT_NO_UNDEF` 大于 0 → 本行 FAIL | dev |
| R12 | `bash scripts/verify-3160.sh r12` | `docs/evidence/3160/R12-flip-3007.txt` | exit 0 + token 值相等 + 既有用例 `@testing-library render(` 断言（生产组件树，夹具不变） | `UPLOAD_MAPPED_MSG=1`、`UPLOAD_GENERIC_FALLBACK=0`、`ONCHANGE_ON_FAIL=0` | 保留 `50015` 夹具却跳过 L3 码表（退回上传兜底串，等价 Option B）：`UPLOAD_MAPPED_MSG` 变 0、`UPLOAD_GENERIC_FALLBACK` 变 1 → 本行 FAIL；改成让修前修后同绿的夹具（Option A1）：`UPLOAD_MAPPED_MSG` 变 0 → 本行 FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | render | jsdom + `@testing-library/react` `render(` + `fireEvent`，生产组件树 |
| R2 | render | 同上，覆盖 `uploadPending()` 延迟上传分支 |
| R3 | render | `EditProfile` 真渲染（H5 与 weapp 共用 `.jsx`），双向断言 |
| R4 | render | 同上 + `dialog.confirm` 打桩 |
| R5 | render | 同上 + 失败响应 |
| R6 | render | 上传失败态 → 删除成功 → 保存门禁联动 |
| R7 | render | weapp 形态（`vi.mock` 取 `index.weapp` + `isMiniProgram` getter） |
| R8 | render | H5 形态（真实 `browser.js`）含重试恢复 |
| R9 | render | 修前源码副本 vs 修后源码的同夹具对比（红绿隔离） |
| R10 | static | 文档契约 `grep` 断言（无交互行为）；Owner 已在本计划 `## Core Update` 授权文档口径 |
| R11 | static | 定向 ESLint（`no-undef` 计数，无交互行为） |
| R12 | render | 既有用例 F1：jsdom + `@testing-library/react` `render(` `IdPhotoUploader` 真组件树（H5 分支），夹具不变、期望翻转为 L3 码表文案 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3160/R1-upload-error.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R2-defer-upload-error.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R3-second-doc-gate.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R4-delete-confirm-cancel.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R5-delete-failure.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R6-delete-success-state.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R7-faceverify-weapp-error.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R8-faceverify-h5-error.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R9-redgreen.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R10-docs.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R11-eslint.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3160/R12-flip-3007.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |

- 首行由 `verify_lib_provenance 3160` 写入（模板 `# build=1.0.<short> # commit=<sha> # dirty=false`），末行 `RESULT: PASS|FAIL` 由 `verify_lib_finish 3160` 写出；对账失败即 `RESULT: FAIL`，不得手改产物冒充 PASS。
- 产物清单与 `## Evidence Contract` 一一对应，全部落在 `docs/evidence/3160/`；`tmp/` 仅作运行期中转。
- 证据在 fix commit 之后生成（`FIX_REF` 取 `fix(issue-3160)` 提交）；`dirty=true` 的产物不作 PASS 依据。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 语义权威 | Architect | 本单为 `target_semantics`（服务端 message 透传、删除二次确认、核身页三态）；`historical_baseline`（修前行为）只用于 R9 红绿对照，不作验收权威 | 已锁定（矩阵行不混用两套口径） |
| D2 上传错误文案来源 | Architect | 只走 `resolveUploadFailureMessage`（认证 → `resolveErrorMessage`）；**禁止**按码白名单（40902/40002/40003/40004）硬映射固定文案；**不改** `resolveUploadError` 既有语义与 12 处调用点 | 已锁定（按码映射会把「仅支持 JPEG/PNG/WebP」「文件过大」等原文覆盖为通用串；40902 有两类原因） |
| D3 删除确认文案 | Owner（`ui.md` §2.25 单一 owner） | 固定文案「删除后需重新上传并重新审核，确定删除该证件照？」；组件内不得自造第二份 | 已锁定 |
| D4 删除失败语义 | Architect | 删除失败零状态变更（照片/`onChange`/`onClear`/上传态都不动）；仅 `code===20000` 才清空并 `reportUploadState('done')` | 已锁定（否则 UI 与服务端分叉） |
| D5 核身页三态 | Architect | `unknown` 独立于 `no`；`unknown` 必须有重试入口、必须保留出口控件、必须不渲染相机/采集；`verified` 优先级最高 | 已锁定（`ui.md` §2.6.2a 第六类状态同批写入） |
| D6 门禁判据顺序 | Architect | `gateSecondDoc` 正反面前置**先于**类型/介绍信分支，且不依赖 `secondDocType` | 已锁定（`#3162` 退役类型后判据仍成立） |
| D7 红绿实证 | Architect | 即使 Issue 未标 `bug`，本单仍以 R9（修前副本 vs 修后源码同夹具）提供红绿；不套 Bug Reflection Matrix | 已锁定 |
| D8 与同批 Issue 的文件边界 | Architect | 本单**不**删除类型 Picker / 介绍信控件（归 `#3162`）、**不**改后端与资格门禁（归 `#3161`）；重叠文件只改本计划列出的 hunk | 若发现必须改对方范围 → `root_cause: plan_gap` 走 escalation，不自行扩张 |
| D9 不跑全量 | Architect | 行级只跑 `scripts/verify-3160.sh r1..r12` + 定向 ESLint；全量 `npm run smoke` 与 `npm run build:weapp` 由 Gate-Board #2450 波次承担（`Gate Scope: local` + `Gate-Board: #2450`，已核对 OPEN + `type:batch`） | 看板关闭/换波时 `/work` 需重新绑定，否则 `E_GATE_SCOPE_UNBOUND` |
| D10 i18n | Architect | 不新增 `zh-CN.json` 键：新文案经 `t()` 以中文源串为 key（沿用 #2214），或经 `dialog` 出口统一 `t()` | 已锁定 |
| D11 证据形态 | Architect | 交互行必须 jsdom `render(`；禁止用源码 `grep` 代替渲染（R10/R11 为 `static` 行，仅文档与 lint） | 已锁定 |
| D12 既有断言翻转（Rev 2） | Architect | 只翻转 `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx:82`（F1）：夹具 `50015` 不变，期望改为 `toContain('身份服务配置异常')` + `not.toBe(通用兜底串)`，并补 `UPLOAD_MAPPED_MSG`/`UPLOAD_GENERIC_FALLBACK` token；该文件其余断言与夹具一律保持 | 未锁定时实现阶段会以「changed files not declared / 未登记翻转」判红；**禁止**用 Option A1（改夹具致修前修后同绿）或 A2（放宽正则致通用串重新判绿）代替 |

## Out of Scope

- 第二证件类型 Picker、介绍信控件、`gateSecondDoc` 的类型/介绍信分支、后端 `no_intro_letter` 40902：归 `#3162`；本单只**新增**正反面前置判据。
- 证件变更作废实名/免押资格、档位门禁矩阵、信用分短路、系统消息：归 `#3161`；本单不改任何后端文件。
- 后端 40902/40002/40003/40004 的错误码语义与文案：只消费不修改。
- 全量 `npm run smoke`、`npm run build:weapp`、weapp 真机（体验版）观感复核：由 Gate-Board #2450 波次与 `[Ops-Followup]` 跟进项承担，本单不重复执行、不写成「已验证」。
- 「同一张图」判定、图片压缩/裁剪、上传进度条改造：不做。
- `IdPhotoUploader` 之外的 11 个上传调用点行为变化：不做（`resolveUploadError` 语义保持）。
- `frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx` 中**F1 以外**的断言与夹具（FaceCapture 两例、EditProfile 两例、`UPLOAD_CALLED`/`FAILURE_REASON_ZH`/`ONCHANGE_ON_FAIL`）：不放宽、不改写。
- `frontend-mobile/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` / `ERROR_MESSAGE_MAP` 条目：不改（码表 owner 是跨包统一码表，新增/改文案需另立 Issue）。
- `docs/ops/i18n-inventory.md` 等生成型巡检快照：不手改。

### Gate Scope

Gate Scope: local

Gate-Board: #2450

## Dependencies

无

## 与同批 Issue 的文件级协调（无硬依赖，本单不 HOLD）

| 文件 | 本单改动 | `#3162` / `#3161` 的改动 | 协调规则 |
|------|----------|--------------------------|----------|
| `frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx` | `gateSecondDoc` 插入正反面前置（置于类型分支之前） | `#3162` 删类型 Picker / 介绍信 / 类型展示段，并把 `gateSecondDoc` 收缩为只剩正反面前置 | 两者语义一致；后合并方必须保留正反面前置，不得恢复类型分支 |
| `frontend-mobile/src/components/IdPhotoUploader.jsx` | 解析顺序反转、中文兜底、删除确认与失败保护 | `#3162` 不改该文件；`#3161` 不改该文件 | 无重叠 |
| `frontend-mobile/src/pages/FaceVerify.jsx` | `hasIdPhoto` → `idPhotoState` 三态 + 失败分支 | `#3161` 计划在该页展示「证件已变更需重新核身」 | hunk 不重叠：本单只改取数/状态与分支条件，新增提示条归 `#3161`；合并时两边都保留 |
| `frontend-mobile/src/pages-weapp/Checkout.jsx` | 不改 | `#3162` 删推荐信死代码、`#3161` 加资格展示 | 本单不触碰 |

### Workload

- Size: M
- Basis: 4 个实现文件（2 个组件逻辑 + 1 个服务出口 + 1 个页面三态）+ 2 个新增测试文件 + 1 个**既有测试文件**（仅翻转 F1 一条断言 + 2 个 token）+ 1 个测试配置 + 1 个证据 runner（r1–r12）+ 2 份文档；验收 12 行（10 行 jsdom 渲染 / 2 行 static）；无后端改动、无迁移、无新端点。
- Confidence: high（缺陷与行号已逐条实测；三条渲染路径均有既有 page-smoke 夹具可复用；Rev 2 的唯一增量是被翻转断言的登记与 R12 回放，Rev 1 实现已在 `issue-3160` 跑通 R1–R11）

### Files（变更文件清单）

- 实现：`frontend-mobile/src/components/IdPhotoUploader.jsx`、`frontend-mobile/src/services/api.js`、`frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx`、`frontend-mobile/src/pages/FaceVerify.jsx`
- 测试：`frontend-mobile/scripts/page-smoke/id-photo-flow-3160.test.jsx`、`frontend-mobile/scripts/page-smoke/id-photo-prefix-3160.spec.jsx`、`frontend-mobile/vitest.prefix3160.config.js`、`frontend-mobile/scripts/page-smoke/id-photo-upload-3007.test.jsx`（既有用例，仅翻转 F1 + 2 个 token）
- 证据脚本：`scripts/verify-3160.sh`
- 文档：`docs/spec/ui/ui.md`、`docs/cases/id-photos.md`
- 证据产物：`docs/evidence/3160/plan.md`、`docs/evidence/3160/R1-upload-error.txt`、`docs/evidence/3160/R2-defer-upload-error.txt`、`docs/evidence/3160/R3-second-doc-gate.txt`、`docs/evidence/3160/R4-delete-confirm-cancel.txt`、`docs/evidence/3160/R5-delete-failure.txt`、`docs/evidence/3160/R6-delete-success-state.txt`、`docs/evidence/3160/R7-faceverify-weapp-error.txt`、`docs/evidence/3160/R8-faceverify-h5-error.txt`、`docs/evidence/3160/R9-redgreen.txt`、`docs/evidence/3160/R10-docs.txt`、`docs/evidence/3160/R11-eslint.txt`、`docs/evidence/3160/R12-flip-3007.txt`、`docs/evidence/3160/evidence.json`、`docs/evidence/3160/pre-ready-3160.json`

*Model: DeepSeek V4.1 Flash 1017*



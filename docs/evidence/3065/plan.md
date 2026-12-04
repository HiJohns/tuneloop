## Accepted Plan — #3065（Rev 1）[Core Update Required] 自动核身被微信平台拦截：失败原因不再伪装成「取消」，并给出人工通道兜底

Tags: bug, code:frontend, code:cross-platform, doc, ops

> **Architect 裁定摘要（只读核对 `origin/develop` @ `ab12be525`）**
>
> 1. **Issue 的根因判断成立，且「平台拦截」本身不在本仓库可修范围**：服务端 `POST /api/user/face-verify/token` 已返回 200 + `biz_token`（商户号问题已由 #3064 修复），失败点在微信客户端 `wx.navigateToMiniProgram`。`由于小程序违规，该功能暂时无法使用` 属微信平台侧能力限制（调用方 `wxcb44a1be70e356ed` 的认证/备案/违规记录，或目标 `wx0e2cb0b052a91c92` 被限制），核对入口在小程序管理后台 → **需要人工**（由 `[Ops-Followup of #3065]` 承接，D9；不进合同行）。
> 2. **但本仓库存在两处可修的用户可见缺陷（本单范围）**：
>    - **失败原因被伪装成「取消」**：`frontend-mobile/src/pages/FaceVerify.jsx:336` 的 `cancelCallback: () => dialog.toast('已取消核身')` 把 `navigateToMiniProgram` 的**全部**失败（平台拦截 / 目标不可用 / 参数错误）与「用户主动取消」合并成同一句「已取消核身」。SDK 的 fail 分支本就把原始 fail 对象交回页面（`mp_ecard_sdk/utils/index.js` 的 `fail(e){… wx.handleEidCancel(e)}`），信息在页面层被丢弃。
>    - **自动通道失败后无路可走**：`FaceVerify.jsx:597` 的 `if (autoAvailable)` 直接返回自动核身表单，**不渲染**相机/上传入口；`docs/spec/ui/ui.md:892` 亦写死「仅显示自动核身……隐藏手动相机/上传」。于是 `FACE_VERIFY_PROVIDER=eid` 的环境里，跳转被平台拦截 = 该用户在 weapp 上**完全无法完成实名认证**，只能退出（#2978 场景）。而服务端人工通道 `POST /api/user/face-capture` 不受 provider 影响（`backend/main.go:840` 无 provider 门控，`face_verify_capability.go` 只决定下发 `auto_enabled`），兜底通道本可用，缺的只是入口。
> 3. **修法边界（单一出口）**：新增纯函数模块 `frontend-mobile/src/utils/eidJumpFailure.js` 作为**唯一**失败分类与用户文案出口（`cancel` / `blocked` / `failed`），页面只消费；**不修改** vendored 的 `mp_ecard_sdk`；主口径保持「默认仅自动通道」，仅在**真的失败**后出现「改走人工通道」，且 `cancel` 分类的用户可见文案与现状逐字一致。
> 4. **不纳入本单的两条**：① `startEid({ enableEmbedded: true })` 半屏通道——需目标小程序支持 + 真机证据，且平台违规限制通常同样覆盖该能力，静默切换会把「平台状态」藏起来（Out of Scope，需 Owner + 真机证据另立 Issue）；② 跨会话记忆「曾被拦截」——属产品策略（Out of Scope）。
> 5. **证据形态**：R1 = 纯函数表驱动单测（vitest，脱离 DB/AI）；R2/R3 = jsdom 真实 `render(` FaceVerify + 捕获 `startEid` 回调注入失败（正向 + 负向，证明分类有鉴别力）；R4 = weapp 产物探针（`npm run build:weapp` + 该页 wxml 无原生 HTML 标签，`evidence_type: static`，Owner 豁免见 D8）；R5 = 文档口径断言。平台侧核对与真机复验 = `[Ops-Followup of #3065]`（`waitForConfirm`，无 `status:*`）。

### 0. 现状判定（逐条，`origin/develop` @ `ab12be525`）

| # | 位置 | 现状 | 判定 |
|---|------|------|------|
| 1 | `frontend-mobile/src/pages/FaceVerify.jsx:336` | `cancelCallback: () => dialog.toast('已取消核身')`；不接收也不区分 fail 对象 | 本单主缺陷（失败原因丢失，用户被误导为「自己取消了」） |
| 2 | `frontend-mobile/src/pages/FaceVerify.jsx:597` | `if (autoAvailable) { … return }`：自动通道可用时**不渲染**相机/上传入口 | 本单主缺陷（平台拦截后实名认证无法完成） |
| 3 | `frontend-mobile/src/pages/FaceVerify.jsx:620-626` | 「发起微信核身」按钮 → `handleAutoVerify`（`:293`）→ `POST /api/user/face-verify/token` → `startEid` | 保持（成功路径不动） |
| 4 | `frontend-mobile/src/mp_ecard_sdk/utils/index.js`（单行压缩产物） | `fail(e){ … "function"==typeof wx.handleEidCancel && wx.handleEidCancel(e) }` | **不改**（vendored SDK，D6）；本单只消费它已交回的 fail 对象 |
| 5 | `frontend-mobile/src/mp_ecard_sdk/main.js` | `startEid` 读 `enableEmbedded`（默认 `false`）；页面未传该字段 → 半屏分支在 App 侧不可达 | 保持（是否启用见 D6/D7 + Out of Scope） |
| 6 | `backend/main.go:840` | `userOptionalAuth.POST("/user/face-capture", …)` 无 provider 门控 | 人工通道在 `eid` 下仍可用 → 兜底真实可行 |
| 7 | `backend/handlers/face_verify_capability.go:11-24` | `provider` + `auto_enabled` 由 env 计算；`eid` 缺密钥/商户号时降级 `manual/false` | 保持（不新增后端字段） |
| 8 | `docs/spec/ui/ui.md:892` | 「`auto_enabled=true`（weapp）→ **仅显示自动核身**……隐藏手动相机/上传」 | **翻转**为「默认仅自动 + 失败后人工兜底」（Core Update） |
| 9 | `docs/cases/id-photos.md:265-275` | 自动核身流程只写成功链路，无失败兜底 | 同批补一行失败分支（非核心文档，口径同步） |
| 10 | `frontend-mobile/src/pages/FaceVerify.jsx:140` | `renderExitControls()`（#3006）为本页统一出口 | 保持，新增分支必须沿用（回归 R2 的 `FY_EXIT_KEPT`） |
| 11 | `frontend-mobile/scripts/page-smoke/face-verify-exit-3006.test.jsx:87` | 已有 `auto_available` fixture（`localStorage.app_config.face_verify.auto_enabled=true`） | 复用其夹具手法，不新建平台桩 |

**结论**：本单 = 失败分类单一出口 + 失败后人工通道兜底 + 规格口径同步；不改后端、不改 SDK、不改成功链路、不改默认通道判定。

### 1. Input Truth & Tool Preflight

- **Source of truth**
  1. 失败对象形状：`mp_ecard_sdk` 的 `navigateToEid` fail 回调（`utils/index.js`）→ `wx.handleEidCancel(e)` → `startEid` 内的 `wx.handleEidCancel = e => cancelCallback(e)`（`main.js`），即页面拿到的是 `wx.navigateToMiniProgram` 的原始 `{ errMsg }`；
  2. 观测到的真实串（Issue 正文，两次真机）：「由于小程序违规，该功能暂时无法使用」；用户取消的微信标准串为 `navigateToMiniProgram:fail cancel`；
  3. 通道可用性：`backend/main.go:840`（人工通道无门控）+ `face_verify_capability.go`（`auto_enabled` 只影响前端通道选择）；
  4. 规格权威：`docs/spec/ui/ui.md:888-894`（通道说明，#2272）；
  5. 页面出口口径：`docs/spec/ui/ui.md` §2.6.2a-1（#3006，任何状态必须有可见出口）。
- **开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect）**
  1. `grep -c "cancelCallback: () => dialog.toast('已取消核身')" frontend-mobile/src/pages/FaceVerify.jsx` = 1（修前：单句吞掉全部失败原因）；
  2. `grep -c 'if (autoAvailable) {' frontend-mobile/src/pages/FaceVerify.jsx` = 1（修前：自动通道独占分支仍在）；
  3. `grep -c 'face-verify-manual-channel' frontend-mobile/src/pages/FaceVerify.jsx` = 0（修前：人工通道无测试锚点）；
  4. `test -f frontend-mobile/src/utils/eidJumpFailure.js` = 不存在（修前：无分类出口）；
  5. `grep -c '仅显示自动核身' docs/spec/ui/ui.md` = 1（修前：规格仍是「只显示自动」）。
- **损坏输入拒绝规则**
  1. `cancelCallback(undefined)` / `{}` / `errMsg:''` → 分类为 `failed`（不是 `cancel`），不得抛错、不得把 `undefined` 拼进用户文案；
  2. `errMsg` 含 appid / 内部错误码 → **不得**原样进用户可见文案（只在 `console.log` 留痕），否则把机器标识泄漏给用户；
  3. 平台拦截串与取消串同现（理论构造）→ 以 `blocked` 优先（顺序固定，表驱动断言钉死）；
  4. 未改 `cancel` 分类的原文案「已取消核身」——改写它视为未请求的文案变更（R3 断言逐字）；
  5. 不得为「让兜底可达」而把默认通道改成「同时显示自动 + 手动」：那会推翻 #2272 的通道口径（D3）。
- **工具盲区（登记）**
  1. jsdom 无真实 `wx`：必须 `vi.mock('../../src/mp_ecard_sdk/main')` 捕获 `startEid` 入参，再手工调用 `verifyDoneCallback` / `cancelCallback` 注入失败——这不是端到端真机证据，真机能力限制复现归 Ops-Followup（D9）；
  2. `mp_ecard_sdk/main.js` 顶层只在被调用时访问 `wx.*`，jsdom 导入安全（#3006 已验证）；
  3. `dialog.toast` 在 weapp 平台层走 `preferAppDialog()`（宿主未挂载 → `Taro.showToast`），断言用 `vi.spyOn(Taro,'showToast')`；
  4. `npm run build:weapp` 需要 Node 22（Taro v4 在 Node 24 下 ESM 报错），runner 内 `nvm use 22`；`node_modules` 缺失属基础设施缺失，必须显式判红（不是 skip）；
  5. 平台拦截是否真实解除、`openEmbeddedMiniProgram` 是否可用，jsdom 与构建产物都无法证明 → 只由人工真机回执给出，不进合同行。

### 2. 语义变更：保持 / 翻转

| # | 既有行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | 自动通道跳转失败的用户可见文案 | 一律「已取消核身」 | **翻转**为三分类：`cancel`→「已取消核身」（逐字保留）/ `blocked`→平台限制提示 / `failed`→通用失败提示 | §0 第 1 条、Issue 正文观测串 |
| F2 | `auto_enabled=true` 时的通道渲染 | 仅自动，无人工入口 | **翻转**为「默认仅自动；失败后出现『改走人工通道』，点击后进入人工采集」 | §0 第 2、6 条 |
| F3 | 自动通道主口径（默认不展示手动采集） | 仅自动 | **保持**（只有真的失败才放开，不预先同时展示） | #2272 口径、D3 |
| F4 | 成功路径（token → 跳转 → 回调 → result 落库） | 现状 | **保持**（零改动） | §0 第 3 条 |
| F5 | `renderExitControls()` 出口（#3006） | 每状态两出口 | **保持**（新分支必须渲染它） | §0 第 10 条 |
| F6 | vendored `mp_ecard_sdk` 与 `enableEmbedded` 默认值 | `false` | **保持**（不改 SDK、不默认启用半屏） | D6 |
| F7 | 人工通道接口与审核链路 | 现状 | **保持**（后端零改动） | §0 第 6、7 条 |
| F8 | 服务端 provider / capability 计算 | 现状 | **保持** | §0 第 7 条 |

### 3. 变更点（逐文件，含验证方式）

**B1. `frontend-mobile/src/utils/eidJumpFailure.js`（新增，纯函数单一出口）**

```js
// #3065: EID 自动核身跳转失败的唯一分类与用户文案出口。
export const EID_JUMP_CANCEL = 'cancel'
export const EID_JUMP_BLOCKED = 'blocked'
export const EID_JUMP_FAILED = 'failed'

const BLOCKED_MARKERS = ['违规', 'not allowed', 'not permitted', '封禁', '限制使用']

export function eidJumpFailReason(fail) {
  if (fail == null) return ''
  const raw = typeof fail === 'string' ? fail : (fail.errMsg ?? fail.errmsg ?? fail.message ?? '')
  return typeof raw === 'string' ? raw.trim() : ''
}

export function classifyEidJumpFailure(fail) {
  const msg = eidJumpFailReason(fail)
  if (!msg) return EID_JUMP_FAILED
  const lower = msg.toLowerCase()
  if (BLOCKED_MARKERS.some((m) => lower.includes(m.toLowerCase()))) return EID_JUMP_BLOCKED
  if (lower.includes('cancel')) return EID_JUMP_CANCEL
  return EID_JUMP_FAILED
}

// 用户可见文案：中文源串即 i18n key（src/i18n/index.js 恒等回退），调用方 t() 包裹。
export const EID_JUMP_TOAST = {
  cancel: '已取消核身',
  blocked: '微信提示该功能暂不可用，可改用人工通道完成实名认证',
  failed: '核身跳转失败，可重试或改用人工通道',
}
```

- 分类顺序固定（blocked 先于 cancel），表驱动断言钉死（R1）；
- **禁止**把 `errMsg` 原文拼进 `EID_JUMP_TOAST`（appid 泄漏，R1 的 `CLASSIFY_RAW_LEAK`）。

**B2. `frontend-mobile/src/pages/FaceVerify.jsx` —— 失败分流 + 人工兜底**

1. import 与状态（`autoSubmitting` 附近，`:34`）：

```jsx
import { classifyEidJumpFailure, EID_JUMP_CANCEL, EID_JUMP_BLOCKED, EID_JUMP_TOAST } from '../utils/eidJumpFailure'
const [eidFailKind, setEidFailKind] = useState('')   // '' | blocked | failed
const [manualFallback, setManualFallback] = useState(false)
```

2. `cancelCallback`（`:336`）：

```jsx
cancelCallback: (fail) => {
  const kind = classifyEidJumpFailure(fail)
  if (kind === EID_JUMP_CANCEL) { dialog.toast(t(EID_JUMP_TOAST.cancel)); return }
  setEidFailKind(kind)
  dialog.toast(t(EID_JUMP_TOAST[kind] || EID_JUMP_TOAST.failed))
},
```

3. 自动通道分支（`:597`）改为 `if (autoAvailable && !manualFallback) {`，并在自动表单按钮（`:626` `</Button>` 之后、绿色框 `</View>` 之前）插入失败卡片：

```jsx
{eidFailKind ? (
  <View data-testid="face-verify-eid-blocked" style={{ marginTop: 10, padding: 12, backgroundColor: '#fef2f2', borderRadius: 8, borderWidth: 1, borderStyle: 'solid', borderColor: '#fecaca' }}>
    <Text style={{ fontSize: 12, color: '#b91c1c', display: 'block', lineHeight: '18px' }}>
      {eidFailKind === EID_JUMP_BLOCKED
        ? t('微信提示该功能暂不可用，可改用人工通道完成实名认证')
        : t('核身跳转失败，可重试或改用人工通道')}
    </Text>
    <Button data-testid="face-verify-eid-manual-cta" onClick={() => setManualFallback(true)} style={{ width: '100%', margin: 0, marginTop: 8, height: 40, display: 'flex', alignItems: 'center', justifyContent: 'center', backgroundColor: '#915F38', color: '#fff', borderRadius: 8, fontSize: 13, fontWeight: '700', boxSizing: 'border-box' }}>
      {t('改走人工通道')}
    </Button>
  </View>
) : null}
```

4. 相机通道根节点（`:645` 起的正常采集态最外层 `View`）加测试锚点 `data-testid="face-verify-manual-channel"`；**不改**其样式、不改 `isDesktopWeapp` 分支（`:642`）。

5. `renderExitControls()` 在两个分支都保留（`：628` 已有；新卡片加在它之前，不吞掉出口）。

- 验证：R2（正向：blocked → 卡片 + CTA → 人工采集 + 自动表单收起 + 出口仍在）；R3（负向：cancel 不出现卡片/CTA，unknown 出现通用提示 + CTA）。

**B3. `docs/spec/ui/ui.md` §2.6.2a 通道说明（`:888-894`）—— Core Update**

在「`auto_enabled=true`（weapp）→ 仅显示自动核身……」一条后追加兜底口径：

> **自动通道失败兜底（#3065）**：自动核身跳转失败（微信平台限制 / 目标小程序不可用 / 其他 fail）时，页面必须
> ①把失败原因与「用户主动取消」区分开（取消仍提示「已取消核身」，其余不得表述为取消）；
> ②展示失败卡片并提供「改走人工通道」按钮，点击后渲染既有手动采集通道（相机 + 自拍/视频 →
> `POST /api/user/face-capture` → 人工审核）；③两种状态都必须保留「返回」与「暂不实名认证？前往退出登录」出口（§2.6.2a-1）。
> 默认（未失败）仍**仅显示自动核身**，不预先同时展示手动通道。

**B4. `docs/cases/id-photos.md` §自动核身（`:265-275`）—— 用例口径同步**

在「流程」后补一条「失败分支」：平台拦截/跳转失败 → 文案区分取消与失败 → 「改走人工通道」→ 手动采集 + 人工审核（1–2 个工作日）。

**B5. 测试与证据 runner（新增 3 个文件）**

1. `frontend-mobile/scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx`（R1，纯函数表驱动，7 条 fixture）：

| # | 输入 | 期望分类 |
|---|---|---|
| 1 | `{ errMsg: 'navigateToMiniProgram:fail 由于小程序违规，该功能暂时无法使用' }` | `blocked` |
| 2 | `{ errMsg: 'navigateToMiniProgram:fail not allowed' }` | `blocked` |
| 3 | `{ errMsg: 'navigateToMiniProgram:fail cancel' }` | `cancel` |
| 4 | `{ errMsg: 'navigateToMiniProgram:fail 系统错误' }` | `failed` |
| 5 | `{ errMsg: 'navigateToMiniProgram:fail wx0e2cb0b052a91c92 invalid' }` | `failed`（且文案不含 `wx0`） |
| 6 | `undefined` | `failed` |
| 7 | `{ errMsg: '' }` | `failed` |

   断言：`CLASSIFY_CASES=7`、`CLASSIFY_CANCEL_OK=1`、`CLASSIFY_BLOCKED_OK=1`、`CLASSIFY_FAILED_OK=1`、`CLASSIFY_EMPTY_OK=1`、`CLASSIFY_RAW_LEAK=0`（三条文案均不含 `wx0`/`navigateToMiniProgram`）。
2. `frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx`（R2/R3，jsdom 真实 `render(`）：
   - 夹具复用 #3006 手法：`platformMock.__envState.miniProgram=true`、`localStorage.app_config={"face_verify":{"auto_enabled":true}}`、`/api/users/me` = `{id_verify_status:'uploaded', id_photo_front/back}`、`/api/config` = `{face_verify:{auto_enabled:true}}`；
   - `vi.mock('../../src/mp_ecard_sdk/main')` 捕获 `startEid` 入参，点「发起微信核身」后调用 `cancelCallback({errMsg:'navigateToMiniProgram:fail 由于小程序违规，该功能暂时无法使用'})`（R2）或 `…fail cancel`（R3）；
   - R2 断言：`[data-testid=face-verify-eid-blocked]` 存在、文案含「暂不可用」、`[data-testid=face-verify-eid-manual-cta]` 存在；点击 CTA 后 `[data-testid=face-verify-manual-channel]` 存在、`发起微信核身` 消失、`[data-testid=face-verify-exit-back]` 与 `[data-testid=face-verify-exit-profile]` 仍在；
   - R3 断言（有鉴别力）：cancel → `Taro.showToast` 收到 `已取消核身`，且**无**失败卡片、**无** CTA、仍停在自动表单；unknown 串 → 通用提示 + CTA 存在；
   - 全程零真实网络（fetch 桩）、零相机调用（不点快门）。
3. `scripts/verify-3065.sh`（`r1`–`r5` 证据生成器）：`source scripts/verify-lib.sh`，每条 artifact 首行 `verify_lib_provenance 3065`、末行由 `verify_lib_finish 3065` 对账输出；重命令（vitest / `build:weapp`）经 `scripts/heavy-run.sh --scope host`；`r4` 若 `node_modules` 或 Node 22 缺失 → 显式判红（`BUILD_WEAPP_EXIT` 记为非 0），不得 skip。

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 失败分类表（cancel / blocked / failed）与用户文案映射的唯一出口 | `frontend-mobile/src/utils/eidJumpFailure.js`、`frontend-mobile/scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx` | `bash scripts/verify-3065.sh r1` | 修后 HEAD；7 条 fixture（2 条平台限制串、1 条取消串、1 条系统错误串、1 条含 appid 串、`undefined`、空串） | 仓库（vitest jsdom 环境，纯函数） | `CLASSIFY_CASES=7`、`CLASSIFY_CANCEL_OK=1`、`CLASSIFY_BLOCKED_OK=1`、`CLASSIFY_FAILED_OK=1`、`CLASSIFY_EMPTY_OK=1`、`CLASSIFY_RAW_LEAK=0`、`CLASSIFY_VITEST_EXIT=0` | R1（`docs/evidence/3065/R1-classify.txt`） |
| R2 平台拦截失败后出现可操作兜底入口，点击后进入人工采集通道且自动表单收起 | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx` | `bash scripts/verify-3065.sh r2` | `auto_enabled=true` + `id_verify_status=uploaded` + 有证件照；`startEid` 被桩接后以平台限制串回调 | weapp（jsdom 真实 `render(`） | `FY_BLOCKED_CARD=1`、`FY_BLOCKED_REASON=1`、`FY_MANUAL_CTA=1`、`FY_MANUAL_CHANNEL=1`、`FY_AUTO_FORM_HIDDEN=1`、`FY_EXIT_KEPT=1`、`RENDER_VITEST_EXIT=0` | R2（`docs/evidence/3065/R2-render-blocked.txt`） |
| R3 用户取消与未知失败不得混为一谈（取消保留原文案；未知走通用提示并同样给出兜底） | `frontend-mobile/src/pages/FaceVerify.jsx`、`frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx` | `bash scripts/verify-3065.sh r3` | 同一夹具；分别注入 `…:fail cancel` 与 `…:fail 系统错误` | weapp（jsdom 真实 `render(`） | `FY_CANCEL_TOAST=1`、`FY_CANCEL_NO_CARD=1`、`FY_CANCEL_NO_CTA=1`、`FY_UNKNOWN_TOAST=1`、`FY_UNKNOWN_CTA=1`、`CANCEL_VITEST_EXIT=0` | R3（`docs/evidence/3065/R3-render-cancel.txt`） |
| R4 weapp 产物里该页节点存在且不含原生 HTML 标签（新控件在目标端真实渲染，不只是 jsdom） | weapp 构建产物 dist-weapp 的 pages-weapp/face-verify/index.wxml（由 R4 生成，不入库） | `bash scripts/verify-3065.sh r4` | 修后 HEAD；`npm run build:weapp`（Node 22）成功 | weapp（Taro 构建产物） | `BUILD_WEAPP_EXIT=0`、`WEAPP_WXML_RAW_HTML=0`、`WEAPP_WXML_CTA=1`、`WEAPP_WXML_BLOCKED=1` | R4（`docs/evidence/3065/R4-weapp-artifact.txt`） |
| R5 规格口径：默认仍仅自动通道；自动通道失败后的人工兜底与按钮文案写入规格与用例 | `docs/spec/ui/ui.md`、`docs/cases/id-photos.md` | `bash scripts/verify-3065.sh r5` | 修后文档 | 文档 | `DOC_UI_AUTO_DEFAULT=1`、`DOC_UI_FALLBACK=1`、`DOC_UI_COPY=1`、`DOC_CASES_FALLBACK=1` | R5（`docs/evidence/3065/R5-docs.txt`） |

### 5. Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3065.sh r1 > docs/evidence/3065/R1-classify.txt` | `docs/evidence/3065/R1-classify.txt` | exit 0；首行 provenance；含 `CLASSIFY_CASES=7`、`CLASSIFY_CANCEL_OK=1`、`CLASSIFY_BLOCKED_OK=1`、`CLASSIFY_FAILED_OK=1`、`CLASSIFY_EMPTY_OK=1`、`CLASSIFY_RAW_LEAK=0`、`CLASSIFY_VITEST_EXIT=0`；末行 `RESULT: PASS` | 7 token 全为期望值 | 把平台限制串判成 `cancel` → `CLASSIFY_BLOCKED_OK` 为 0；把 `undefined` 判成 `cancel` → `CLASSIFY_EMPTY_OK` 为 0；把 `errMsg` 原文拼进用户文案 → `CLASSIFY_RAW_LEAK` 为 1；用例被删/skip → `CLASSIFY_VITEST_EXIT` 非 0 | dev |
| R2 | `bash scripts/verify-3065.sh r2 > docs/evidence/3065/R2-render-blocked.txt` | `docs/evidence/3065/R2-render-blocked.txt` | exit 0；首行 provenance；含 `FY_BLOCKED_CARD=1`、`FY_BLOCKED_REASON=1`、`FY_MANUAL_CTA=1`、`FY_MANUAL_CHANNEL=1`、`FY_AUTO_FORM_HIDDEN=1`、`FY_EXIT_KEPT=1`、`RENDER_VITEST_EXIT=0`；末行 `RESULT: PASS` | 7 token 全为期望值 | 沿用修前 `cancelCallback`（统一 toast、无卡片）→ `FY_BLOCKED_CARD` 为 0；CTA 不切通道 → `FY_MANUAL_CHANNEL` 为 0；切通道后自动表单仍在 → `FY_AUTO_FORM_HIDDEN` 为 0；删 `renderExitControls()` → `FY_EXIT_KEPT` 为 0 | dev |
| R3 | `bash scripts/verify-3065.sh r3 > docs/evidence/3065/R3-render-cancel.txt` | `docs/evidence/3065/R3-render-cancel.txt` | exit 0；首行 provenance；含 `FY_CANCEL_TOAST=1`、`FY_CANCEL_NO_CARD=1`、`FY_CANCEL_NO_CTA=1`、`FY_UNKNOWN_TOAST=1`、`FY_UNKNOWN_CTA=1`、`CANCEL_VITEST_EXIT=0`；末行 `RESULT: PASS` | 6 token 全为期望值 | 取消也弹失败卡片 → `FY_CANCEL_NO_CARD` 为 0；取消文案被改写 → `FY_CANCEL_TOAST` 为 0；未知失败不给兜底 → `FY_UNKNOWN_CTA` 为 0 | dev |
| R4 | `bash scripts/verify-3065.sh r4 > docs/evidence/3065/R4-weapp-artifact.txt` | `docs/evidence/3065/R4-weapp-artifact.txt` | exit 0；首行 provenance；含 `BUILD_WEAPP_EXIT=0`、`WEAPP_WXML_RAW_HTML=0`、`WEAPP_WXML_CTA=1`、`WEAPP_WXML_BLOCKED=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 用原生 `<button>` 做 CTA → wxml 命中原生标签 → `WEAPP_WXML_RAW_HTML>0`；构建失败/Node 版本不符 → `BUILD_WEAPP_EXIT` 非 0；CTA 文案未进产物 → `WEAPP_WXML_CTA` 为 0 | dev |
| R5 | `bash scripts/verify-3065.sh r5 > docs/evidence/3065/R5-docs.txt` | `docs/evidence/3065/R5-docs.txt` | exit 0；首行 provenance；含 `DOC_UI_AUTO_DEFAULT=1`、`DOC_UI_FALLBACK=1`、`DOC_UI_COPY=1`、`DOC_CASES_FALLBACK=1`；末行 `RESULT: PASS` | 4 token 全为期望值 | 文档仍写「仅显示自动核身」而删掉兜底段 → `DOC_UI_FALLBACK` 为 0；把默认口径改成「同时展示两通道」→ `DOC_UI_AUTO_DEFAULT` 为 0；按钮文案与实现不一致 → `DOC_UI_COPY` 为 0 | dev |

### 6. G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|----------------------------|
| R1 | 7 条 fail 对象（见 §3 B5.1 表） | `npx vitest run --config vitest.config.js scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx`（包装于 `scripts/verify-3065.sh r1`） | `docs/evidence/3065/R1-classify.txt` | 逐条分类等于期望；用户文案不含 `wx0`/`navigateToMiniProgram`；7 条 fixture 全计数 | 任一分类错位或文案泄漏内部串 → 对应用例转红、`CLASSIFY_RAW_LEAK` 为 1 |
| R2 | `app_config.face_verify.auto_enabled=true`；`/users/me` = `uploaded` + 证件照；`startEid` 桩接；注入 `由于小程序违规，该功能暂时无法使用` | `render(` FaceVerify（weapp 垫片）→ 填姓名/证号 → 点「发起微信核身」→ 注入 fail → 点「改走人工通道」（`scripts/verify-3065.sh r2`） | `docs/evidence/3065/R2-render-blocked.txt` | 失败卡片与原因文案存在；CTA 存在且可点；点击后人工采集锚点出现、自动表单消失；两个出口锚点仍在 | 修前实现（无卡片/无 CTA）→ `FY_BLOCKED_CARD` 为 0；出口被删 → `FY_EXIT_KEPT` 为 0 |
| R3 | 同一夹具；分别注入 `…:fail cancel` 与 `…:fail 系统错误` | 同上（`scripts/verify-3065.sh r3`） | `docs/evidence/3065/R3-render-cancel.txt` | 取消：`Taro.showToast` 收到「已取消核身」且无卡片/无 CTA；未知：通用提示 + CTA | 取消也进兜底分支 → `FY_CANCEL_NO_CARD` 为 0；未知失败无兜底 → `FY_UNKNOWN_CTA` 为 0 |
| R4 | 修后源码树 + Node 22 + `frontend-mobile/node_modules` | `npm run build:weapp` → 探针读 `dist-weapp/pages-weapp/face-verify/index.wxml`（`scripts/verify-3065.sh r4`） | `docs/evidence/3065/R4-weapp-artifact.txt` | 构建 exit 0；该 wxml 内原生 HTML 标签行数 0；CTA 与失败提示文案出现在产物中 | 原生 `<button>/<div>` 做 CTA → `WEAPP_WXML_RAW_HTML>0` |
| R5 | 修后 `docs/spec/ui/ui.md` 通道说明 + `docs/cases/id-photos.md` 自动核身段 | `bash scripts/verify-3065.sh r5` | `docs/evidence/3065/R5-docs.txt` | 默认口径仍是「仅显示自动核身」；兜底段含失败分流 + 人工通道 + 出口要求；按钮文案与实现一致；用例文档含失败分支 | 文档删兜底段 → `DOC_UI_FALLBACK` 为 0；默认口径被改成双通道 → `DOC_UI_AUTO_DEFAULT` 为 0 |

### 7. Assertions（G0 通用口径）

- **provenance**：每份文本产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（`verify_lib_provenance 3065`）；`dirty=true` 视为证据无效（须在 fix commit 后重跑）。
- **对账**：token 的唯一来源是本计划 `## Evidence Contract`；runner 由 `verify_lib_finish` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **行为断言归属**：UI 行为（卡片/CTA/通道切换/出口保留/取消文案）只由 R2/R3 的 jsdom `render(` 承担；R4 只证明 weapp 产物存在且无原生标签；R5 只证明文档口径。禁止用「构建通过 + 文案在产物里」替代 R2/R3。
- **用户面语义**：R2 的断言对象是用户可见中文文案与可控按钮，不是 `data-testid` 本身存在；`data-testid` 仅作选择器。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` → P20 判红（本单不跑全量套件；`go test ./...` 由 Gate-Board #2450 承担）。

### 8. Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3065/R1-classify.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3065/R2-render-blocked.txt` | 同上 |
| `docs/evidence/3065/R3-render-cancel.txt` | 同上 |
| `docs/evidence/3065/R4-weapp-artifact.txt` | 同上 |
| `docs/evidence/3065/R5-docs.txt` | 同上 |
| `docs/evidence/3065/pre-ready-3065.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

- `docs/evidence/3065/evidence.json`：`schema_version=1`、`issue=3065`、`build`/`commit`/`dirty=false`/`plan_sha256`；每行 `command`/`assert`/`expected`/`negative` 与合同逐字一致，带 `exit=0`、`pass=true`、`negative_result`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 9. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | unit | 纯函数表驱动（vitest jsdom 环境但零渲染），脱离 DB/AI |
| R2 | render | jsdom 真实 `render(` FaceVerify + `fireEvent` + 注入 `startEid` 失败回调 |
| R3 | render | 同上，取消与未知失败两个负向/边界夹具 |
| R4 | static | weapp 构建产物探针（`npm run build:weapp` + wxml 原生标签检查）；**UI static exemption（Owner 豁免，见 D8）** |
| R5 | static | 文档口径静态断言（`ui.md` / `id-photos.md`）；**UI static exemption（Owner 豁免，见 D8）** |

### 10. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 失败分类与用户文案的**唯一 owner** = `frontend-mobile/src/utils/eidJumpFailure.js`；`FaceVerify.jsx` 只消费，禁止内联第二份关键词表 | Architect：单一判定原则（AGENTS.md §1 唯一判定优先） |
| D2 | 分类顺序固定：空/无 `errMsg` → `failed`；命中平台标记 → `blocked`；含 `cancel` → `cancel`；其余 → `failed`；顺序由 R1 表驱动钉死 | Architect |
| D3 | 默认通道口径**不变**（`auto_enabled=true` 仍仅展示自动核身）；人工通道只在**真的失败后**出现，不预先双通道并列 | #2272 口径 + 本计划 §2 F3 |
| D4 | `cancel` 分类的用户可见文案保持「已取消核身」逐字不变（不发明新文案，避免未请求的文案变更） | Architect |
| D5 | 失败文案**不得**包含 `errMsg` 原文、appid、内部错误码；原始串只进 `console.log` 供排查 | i18n/语言契约 §3（可见文本不得泄漏机器名） |
| D6 | **不改** vendored `mp_ecard_sdk`（含默认 `enableEmbedded=false`）；半屏通道需 Owner 决策 + 真机证据，另立 Issue | §0 第 4、5 条 |
| D7 | 「平台拦截是否解除」不是本单收口条件；本单收口 = 失败可解释 + 人工通道可达（R1–R5） | Architect + Owner 口径（本 Issue 根因为平台侧） |
| D8 | R4/R5 为 `evidence_type: static`，**UI static exemption（Owner 豁免）**，沿用 #3006 D6 / #3031 D5；行为断言必须由 R2/R3 的 `render(` 承担 | Architect / Owner |
| D9 | 平台侧核对（小程序认证/备案/违规记录/接口权限）、目标小程序 `wx0e2cb0b052a91c92` 可用性、腾讯云确认、真机复验 → 收口时经 `scripts/ops-followup.sh` 建 `[Ops-Followup of #3065]`（`waitForConfirm`，无 `status:*`），**不进合同行** | Architect / ops（开发者无小程序后台权限） |
| D10 | 字段/接口零变更：不新增后端字段、不改 `POST /api/user/face-verify/token`、`POST /api/user/face-verify/result`、`POST /api/user/face-capture` 契约 | §2 F7/F8 |
| D11 | 全量 `npm run smoke` / `go test ./...` 由 Gate-Board #2450 承担；行级只跑 R1–R3 两个定向用例文件 + R4 一次 `build:weapp` + R5 文档断言 | #2651 吞吐规则 |
| D12 | `historical_baseline` = 修前「失败统一提示已取消核身」+「自动通道独占、失败即无路可走」；`target_semantics` = 三分类 + 失败后人工兜底（默认仍仅自动） | 本计划锁定（避免两套口径混用） |

### 11. Out of Scope

- 不改平台侧能力：小程序认证/备案/违规申诉、跳转白名单、目标小程序可用性——由 Ops-Followup 跟踪（D9）。
- 不启用/不评估 `startEid({ enableEmbedded: true })` 半屏通道（需真机证据 + Owner 决策，另立 Issue）。
- 不做「跨会话记忆曾被平台拦截」的产品策略（本单失败后当页生效即可）。
- 不提供「从人工通道切回自动通道」的反向开关（重新进入核身页即回到默认口径；如需常驻切换器另立 Issue）。
- 不摘除 Issue 上的 `needs-env` 标签：平台侧核对仍需要环境/人工回执，由 Ops-Followup（D9）消费。
- 不改 vendored `mp_ecard_sdk`（含埋点 `NavigateToEid/cancel` 的语义）。
- 不改后端（`backend/handlers/face_verify*.go`、`face_capture.go`、`face_review.go`）与 `GET /api/config` 的 `face_verify` 能力字段。
- 不改 H5 分支（H5 `auto_enabled` 恒 false，无自动通道）。
- 不改 `.tsx` 薄壳、`app.config.ts`、`index.config.ts`。
- 不本地跑全量 `npm run smoke` / `go test ./...`（Gate-Board #2450 承担）。

### 12. Bug Reflection Matrix

| symptom | trigger | root cause | test blind spot | same-class paths | fix layer | red-green | prevention |
|---|---|---|---|---|---|---|---|
| 用户看到「已取消核身」，但其实是微信拦截 | `navigateToMiniProgram` fail（违规/不可用） | 页面 `cancelCallback` 不读 fail 对象，统一 toast | 无「失败分类」断言；#3006 只覆盖出口 | 无（仅此一处 cancelCallback） | 页面层 + 纯函数出口 | 修前 R2 `FY_BLOCKED_CARD` 为 0 → 修后 1 | R1 七条 fixture + R3 负向 |
| 自动通道被拦截后实名认证完全无法完成 | `auto_enabled=true` 独占分支 | 失败后无人可用的通道（手动采集被隐藏） | 无「失败后可继续」的 render 断言 | 无 | 页面层 | 修前 `FY_MANUAL_CHANNEL` 为 0 → 修后 1 | R2 + D3 |
| 未知失败被当成取消（用户以为是自己点错了） | `errMsg` 未匹配任何关键词 | 分类缺失兜底分支 | 只测 happy path | 平台串/系统错误串 | 纯函数出口 | 修前 `FY_UNKNOWN_CTA` 为 0 → 修后 1 | R3 unknown 夹具 |
| 取消也被弹「平台限制」造成误panic | 分类顺序把 cancel 放前面/正则过宽 | 关键词顺序未定 | 无顺序断言 | 未来新增标记 | 纯函数出口 | R3 `FY_CANCEL_NO_CARD` / `FY_CANCEL_TOAST` | D2 + R1 表驱动 |
| 用户可见文案泄漏 appid/内部串 | 直接把 `errMsg` 拼进 toast | 缺语言契约约束 | 无泄漏断言 | 其他 fail 文案 | 纯函数出口 | `CLASSIFY_RAW_LEAK` 为 1 判红 | R1 第 5 条 + D5 |
| 修好兜底但丢了页面出口（#3006 回归） | 新卡片挤掉 `renderExitControls()` | 分支内布局改动 | 无跨状态出口回归 | 其余静态分支 | 页面层 | `FY_EXIT_KEPT` 为 0 判红 | R2 出口断言 |
| weapp 端控件静默不渲染（原生 HTML 陷阱） | 用 `<button>`/`<div>` 写 CTA | 跨端可用性未核对 | 只跑 jsdom 会漏 | 其它新 UI | 页面层（Taro 组件） | R4 `WEAPP_WXML_RAW_HTML>0` 判红 | R4 产物探针 + D8 |
| 规格继续写「只显示自动」→ 下次又实现成死路 | 文档未同步 | 规格与实现脱节 | 无文档断言 | `id-photos.md` | 文档层 | R5 `DOC_UI_FALLBACK` 为 0 判红 | R5 + Core Update |
| 把「兜底」误实现成「双通道常显」→ #2272 口径被推翻 | 直接渲染两种通道 | 误读需求 | 无默认口径断言 | 无 | 页面层 + 文档 | R5 `DOC_UI_AUTO_DEFAULT` 为 0 判红；R3 取消态仍停在自动表单 | D3 + F3 |
| 真机是否恢复无法自证 | 平台合规状态 | 外部依赖 | jsdom 不覆盖真实 wx | — | 部署/运营侧 | D9 Ops-Followup 回执 | 收口时建 `waitForConfirm` 跟踪单 |

### 13. Files（变更文件清单）

- `frontend-mobile/src/utils/eidJumpFailure.js`（新增：失败分类 + 用户文案唯一出口）
- `frontend-mobile/src/pages/FaceVerify.jsx`（`cancelCallback` 分流 + 失败卡片 + 「改走人工通道」+ `manualFallback` + 人工通道锚点）
- `frontend-mobile/scripts/page-smoke/eid-jump-failure-classify-3065.test.jsx`（新增：R1 表驱动 7 条）
- `frontend-mobile/scripts/page-smoke/face-verify-eid-fallback-3065.test.jsx`（新增：R2 正向 / R3 取消与未知）
- `scripts/verify-3065.sh`（新增：`r1`–`r5` 证据生成器，source `scripts/verify-lib.sh`）
- `docs/spec/ui/ui.md`（§2.6.2a 通道说明：自动通道失败兜底口径）
- `docs/cases/id-photos.md`（§自动核身：失败分支用例口径）
- `docs/evidence/3065/plan.md`（本计划存档）
- `docs/evidence/3065/R1-classify.txt`
- `docs/evidence/3065/R2-render-blocked.txt`
- `docs/evidence/3065/R3-render-cancel.txt`
- `docs/evidence/3065/R4-weapp-artifact.txt`
- `docs/evidence/3065/R5-docs.txt`
- `docs/evidence/3065/evidence.json`
- `docs/evidence/3065/changed-files.txt`
- `docs/evidence/3065/work-summary.md`
- `docs/evidence/3065/pre-ready-3065.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3065.sh r1`（纯函数表）/ `r2`、`r3`（jsdom `render(` 正负向）/ `r4`（weapp 产物探针）/ `r5`（文档口径）
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3065 --summary-file docs/evidence/3065/work-summary.md --changed-files docs/evidence/3065/changed-files.txt --evidence-file docs/evidence/3065/evidence.json --report docs/evidence/3065/pre-ready-3065.json`
- 全量：`npm run build:weapp` 本地执行（R4 承载）；`go build ./...` 编译冒烟本地执行；`go test ./...` 与 `npm run smoke` 由 Gate-Board #2450 波次承担。

### Workload

- Size: M
- Basis: 2 个产品文件（新增纯函数出口 + 页面失败分流/兜底）+ 2 个测试文件（1 表驱动 + 1 jsdom 正负向）+ 1 个证据 runner + 2 份文档（1 份核心文档 Core Update）+ 5 条证据行；无后端、无 migration、无 API 契约变更、无跨仓依赖
- Confidence: high（两处缺陷均可静态定位到具体行；人工通道无 provider 门控已确证；失败对象形状可由 SDK 源码静态证明）

### Core Update（[Core Update Required]）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/ui/ui.md` §2.6.2a 通道说明（`:888-894`） | 「`auto_enabled=true`（weapp）→ **仅显示自动核身**（姓名/证号/发起核身），隐藏手动相机/上传」；无失败分支口径 | 追加「自动通道失败兜底（#3065）」段：①失败原因须与「用户取消」区分（取消仍提示「已取消核身」）；②展示失败卡片 + 「改走人工通道」按钮，点击后渲染既有手动采集（`POST /api/user/face-capture` → 人工审核）；③两状态均保留「返回」+「暂不实名认证？前往退出登录」出口；④默认（未失败）仍仅显示自动核身 | 规格把「只显示自动通道」写死，导致平台拦截时核身在 weapp 上无路可走；兜底必须成为规格的一部分，否则下次实现仍会复现 |
| `docs/cases/id-photos.md` §自动核身（`:265-275`） | 只描述成功链路（取 token → 跳转 → 回调 → 落库） | 补「失败分支」：平台拦截/跳转失败 → 文案区分取消与失败 → 「改走人工通道」→ 手动采集 + 人工审核（1–2 个工作日） | 用例文档是该流程的行为契约，缺失败分支会让验收只盯 happy path |

*Model: DeepSeek V4.1 Flash 1017*


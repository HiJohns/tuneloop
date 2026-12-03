## Accepted Plan — #2979 重复地址：专属结构 + 自动选中 + 弹窗必须 await (Rev 1)

**Tags**: code:go, code:js, api-contract, ui, doc

### 0. 结论与范围

**事实核对（逐条可复现）**：

| # | 现场说法 | 当前代码（develop） | 判定 |
|---|----------|---------------------|------|
| 1 | 后端 message 为英文 `address already exists` | `backend/handlers/user_address.go:176` 已返回中文「该收货地址已存在」（由 `#2798` / `#2896` 收口，`git log -S` 可查） | **已在 develop 修复**；本次复测构建 `20acba9cc`（v1.0.109）**不含** `81f704b13`（`git merge-base --is-ancestor 81f704b13 20acba9cc` → 否）→ 当时英文串被 L3 `40900 → 数据冲突，请刷新后重试` 兜成通用文案 |
| 2 | 后端不返回已存在地址 id | 同处只 `Count` 后返回 `409/40900`，`data` 为空 | **仍是缺陷**（前端无法自动选中） |
| 3 | `addressFlow.mjs` 把 40900 视为「提示后继续下单」 | `saveCheckoutAddress`：`blocked = err.code === 40002` → 40900 时 `blocked:false` | **仍是缺陷**（与期望「重复地址先选中、不重复建单」冲突） |
| 4 | `dialog.alert` 未 await → 弹窗未关就建单/跳评测页 | 4 个调用点均为 `if (savedAddress.message) dialog.alert(...)`（无 await）：`pages/Checkout.jsx:369,1006`、`pages-weapp/Checkout.jsx:308,986` | **仍是缺陷**（本单主诉） |
| 5 | 前端请求错误层不带 `data` | `services/api.js:507` 只复制 `error.code` 到 `requestError` | **仍需补**（否则前端拿不到 `address_id`） |

**结论**：正文第 1 条期望（中文文案）**已在 develop 达成**，本单不重复修改，只保留回归断言（`R1` 断言 message 为 CJK 且不含「数据冲突」）；
剩余 4 条需编码实现 → 走分支 B（`status:accepted`）。

**上游语义依据（仅引用，非阻塞依赖；均已 closed）**：`#2774`（地址必填 + 保存失败分流，D2「40002 阻断 / 其它继续」）、
`#2790`（该轮预生产复测回执）、`#2798` / `#2896`（后端英文 message 中文收口——本单现场文案已由它们修复）。

**唯一判定（本单要建立的三条不变量）**：

```
# I1 重复识别靠结构，不靠文案
duplicate(err) = err.code == 40900 && err.data.address_id 非空
# I2 重复地址绝不与「本次提交建单」并发：必须先提示（await）、再选中、再中止本次提交
# I3 「提示后继续」只适用于非重复类保存失败（网络/5xx）；40002 仍阻断（#2774 D2 不变）
```

**为什么单 Issue、不拆分**：后端结构（`data.address_id`）→ 请求层透出 → 共享分流 → 两个页面副本的 4 个调用点，
是一条**单向数据链**；拆开会出现「后端已给 id、前端拿不到」或「前端等 id、后端不给」的半修状态。
改动集中在 2 个后端口径文件 + 4 个前端文件（含 2 个页面副本）+ 3 个测试文件，见 `### Workload`（L）。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已核对，可在仓库内复现） |
|----|--------------------------------|
| 端点注册权威（唯一） | `backend/main.go:845` `userOptionalAuth.POST("/user/addresses", userAddressHandler.CreateAddress)`（`userOptionalAuth = api.Group("")`，`main.go:779`）→ `POST /api/user/addresses`；下单为 `POST /api/user/orders`（`frontend-mobile/src/services/api.js:601`） |
| 端点清单（Method 完整路径，已校验） | `POST /api/user/addresses`、`POST /api/user/orders`；`bash scripts/api-endpoint-check.sh --check tmp/ep-2979b.txt` → `OK=2 UNKNOWN=0 TOTAL=2` |
| 后端重复判定 | `user_address.go:165-177`：`user_id + recipient_name + phone + detail` 计数 > 0 → `409/40900`（**该四元组即本单的重复语义权威**，前端不得自造第二套判据） |
| 请求层错误契约 | `services/api.js:493-509`：非 2xx → `resolveErrorMessage({code,message})` → `new Error(msg)`，只挂 `code`；`api.post` 走 `request`（`api.js:585-590`），故 `addressesApi.create` 的 reject 对象缺 `data` |
| 文案层 | `errorMessageResolution.mjs`：L1 message_map → **L2 CJK 原样透传** → L3 code_map。后端已是 CJK → 用户看到「该收货地址已存在」；L3 的「数据冲突，请刷新后重试」只在 ASCII/未知码时出现 |
| 前端唯一判定 | `frontend-mobile/src/utils/addressFlow.mjs::saveCheckoutAddress`（H5 与 weapp 两副本共用，`node --test` 可覆盖） |
| 调用点（4 处，必须同批） | 单件下单 `pages/Checkout.jsx:368-372`、批量下单 `pages/Checkout.jsx:1005-1009`、weapp 单件 `pages-weapp/Checkout.jsx:307-311`、weapp 批量 `pages-weapp/Checkout.jsx:985-989` |
| 既有测试影响 | ① `frontend-mobile/src/utils/addressFlow.test.mjs:105-115`「40900 重复地址：不阻断，提示后继续下单」→ **必须翻转**；② `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx:161-181` 场景 3「提示后继续下单」（`H5_409_CONTINUE_ORDER`）→ **必须翻转**；③ 同文件场景 2（40002 阻断）、场景 4（不勾选直接下单）**保持** |
| 测试基建 | 后端：`testfixtures.SetupTestDB(t)` + `testutil.MakeCustomer`（范式见 `backend/handlers/payscore_flow_2332_test.go:24-57`）；前端：`frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx` 已具备「渲染 H5 结算页 + 填表 + 打桩 fetch + 观察 POST 计数」全套，weapp 副本渲染范式见 `checkout-batch-total-2436.test.jsx:39`（`import('../../src/pages-weapp/Checkout')`） |
| `dialog.alert` 可 await | `platform/browser.js:126-133` 与 `platform/index.weapp.js:160-167` 均返回 Promise；仓库已有 4 处 `await dialog.alert(...)` 先例 |
| 损坏输入拒绝 | 一次性 PG 不可用 → `SetupTestDB` `t.Fatalf`（不静默 skip）；后端 `data` 缺失时前端 `duplicate` 判定为假 → 退回「阻断 + 中文提示」（fail-closed，不建单）；`verify-2979.sh` 任一 token 缺失 → `# RESULT=FAIL` |
| 重命令 | `go build` / `go test` / `npm run build:weapp` 经 `scripts/heavy-run.sh`（host 锁，#2651）；`node --test` / `vitest` 单文件为轻命令 |
| 盲区登记 | ① 不改订单 API（订单仅存 `delivery_address` 字符串，无 `address_id`），期望 4「用已存在 id 下单」以「选中该地址并用其字段拼 delivery_address」等价实现（D5）；② 并发双击造成两条重复地址不受本单保护（需 DB 唯一索引，另立单，D6）；③ 预生产真机验收归部署侧 |
| 文档现状 | `docs/spec/api/api.md` §8.10.2（`:4716-4768`）只写成功响应与 40002，**未登记重复地址 409 结构**；`docs/spec/ui/ui.md`「收货地址提交与保存（#2774）」（`:1581`）未写重复地址交互 |

### 2. 语义变更：被翻转 / 保持的既有断言

| 位置 | 旧行为/断言 | 新行为/断言 | 理由 |
|------|-------------|-------------|------|
| `frontend-mobile/src/utils/addressFlow.mjs:44-56`（生产行为 + 注释） | 注释与实现：「`40900` 重复地址 → `blocked:false` —— 提示后继续下单」 | `40900` 且 `err.data.address_id` 非空 → `{blocked:true, duplicate:true, addressId, message:'该地址已存在，已为您选中'}`；`blocked:false` 只保留给网络/5xx | 重复地址继续建单会让「弹窗未关就跳评测页」重现（本单主诉）；且用户无法得知已选中 |
| `frontend-mobile/src/utils/addressFlow.test.mjs:105-115`（既有） | `40900` → `blocked === false`、`message === '该地址已存在'`，`SAVE_409_CONTINUE=1` | **翻转**：`blocked === true`、`duplicate === true`、`addressId === 'addr-1'`、`message === '该地址已存在，已为您选中'`；token 改为 `SAVE_409_SELECT=1` / `SAVE_409_NO_ORDER=1` | 同上一行；旧断言固化的正是本单要消除的行为（「绿灯里的缺陷」） |
| `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx:161-181`（既有） | 场景 3：重复地址 → `POST /api/user/orders` 计 1、`H5_409_CONTINUE_ORDER=1` | **翻转**：`POST /api/user/orders` 计 **0**、`H5_409_NO_ORDER=1`、`H5_409_SELECTED=1`、`H5_409_ALERT_AWAITED=1`；仍断言 `POST /api/user/addresses` 计 1 | 同上一行；不翻转则审计会拿旧断言为「已通过」 |
| `frontend-mobile/src/pages/Checkout.jsx:370,1007` / `pages-weapp/Checkout.jsx:309,987`（生产行为） | `dialog.alert(message)` 未 await → 立即 `ordersApi.create` → `navigate(/credit-assessment)` | **所有分支** `await dialog.alert(message)`；重复地址分支再 `await` 拉取地址列表 + 选中 + `setSubmitting(false); return` | 弹窗未关即建单/跳页（本单主诉 ②③） |
| `services/api.js:507` | `requestError.code = error.code`（`data` 丢弃） | 追加 `requestError.data = error.data`（additive） | 前端需要 `address_id` 才能自动选中；用文案匹配代替结构会导致下次改文案再坏 |
| 场景「40002 → 阻断」/「网络错误 → 提示后继续」/「不勾选保存 → 直接下单」（`#2774` D2） | 现状 | **保持不变**（只把「继续」前的 alert 改为 await） | `#2774` 的核心承诺不变，本单只收紧「并发」与「重复地址」 |
| 后端 409 文案（`user_address.go:176`） | 「该收货地址已存在」（中文） | **保持不变**（仅新增 `data`） | 中文已在 `#2798`/`#2896` 收口；本单只补结构，不顺带改文案（避免跨端 parity 波动） |

**结论**：本单**翻转 2 条既有断言**（`addressFlow.test.mjs:105-115`、`checkout-address-save-2774.test.jsx` 场景 3），
**保持 3 条**（40002 阻断 / 网络继续 / 不勾选直接下单），并新增负例：`H5_409_NO_ORDER=1`（旧行为「弹窗期间建单」不再发生）、
`H5_409_ALERT_AWAITED=1`（`dialog.alert` 的 Promise 未 resolve 前 `POST /api/user/orders` 计数仍为 0）。

### 3. 实现要点（逐项，含验证方式）

#### 3.1 后端：重复地址返回已存在地址（`backend/handlers/user_address.go`）

`CreateAddress` 的重复分支由 `Count` 改为取回既有行（`gorm.ErrRecordNotFound` 视为不重复），响应：

```go
c.JSON(http.StatusConflict, gin.H{
    "code":    40900,
    "message": "该收货地址已存在",
    "data": gin.H{
        "address_id": existing.ID,
        "address":    existing,   // 含 is_default 现值，前端据此原样选中，不写库
    },
})
```

- 不新增业务码（D1）；`40900` 的「数据冲突」家族文案保持为 L3 兜底，不参与用户可见路径。
- 验证：R1（首次建 → 200；同四元组再建 → 409 + `data.address_id` == 首条 id，库里仍 1 行；
  负例：`detail` 不同 → 200 且新增第二行）。

#### 3.2 请求层：透出结构化 data（`frontend-mobile/src/services/api.js`）

`request()` 非 2xx 分支在 `requestError.code = error.code` 后追加 `if (error.data !== undefined) requestError.data = error.data`。
只加字段，不改文案解析层序（L1/L2/L3 原样）。

- 验证：R1 的响应结构 + R3/R4 的页面行为（页面能读到 `addressId` 即证明链路通）。

#### 3.3 共享分流：重复地址即阻断本次提交（`frontend-mobile/src/utils/addressFlow.mjs`）

```js
export const ADDRESS_DUPLICATE_MESSAGE = '该地址已存在，已为您选中'

// duplicate: true  → 调用方必须先提示（await）、选中 addressId、中止本次提交
// blocked:   true  → 中止本次提交（40002 地址不合法；40900 重复地址）
// created:   true  → 已新建地址，调用方可继续下单
```

- `addressId` 取 `err.data.address_id`（缺省回落 `err.data.address.id`）；两者皆空 → `duplicate:false, blocked:true`，
  `message` 用后端中文（缺失则 `ADDRESS_IS_EXISTS_FALLBACK='该地址已存在，请选择已有地址'`）。
- 网络/5xx：`blocked:false` + 中文兜底 `ADDRESS_SAVE_FALLBACK_MESSAGE`（不变）。
- 验证：R2（5 分支真值表，`node --test`）。

#### 3.4 结算页：await 提示 + 自动选中 + 中止（4 个调用点，H5 与 weapp 两副本）

统一片段（两文件同形，避免第三套写法）：

```js
const saved = await saveCheckoutAddress({ address: newAddress, createAddress: addressesApi.create })
if (saved.message) await dialog.alert(saved.message)          // ← 必须 await（#2979）
if (saved.blocked) {
  if (saved.duplicate && saved.addressId) await selectExistingAddress(saved.addressId)
  setSubmitting(false)
  return                                                     // 不建单、不跳评测页
}
```

`selectExistingAddress(id)`：`const res = await addressesApi.list()` → `setAddresses(res.data?.list || [])`
→ 若列表含 `id` 则 `setSelectedAddressId(id)` + `setUseNewAddress(false)`（`is_default` 不改写）。

- 验证：R3（H5 渲染）/ R4（weapp 渲染）：弹窗文案、订单 POST 计数 0、选中态可见、按钮恢复。

#### 3.5 文档

- `docs/spec/api/api.md` §8.10.2：新增「重复地址」响应段（`409` + `40900` + `data.address_id` / `data.address`，含 `is_default` 现值），
  并声明前端应据此自动选中而不是重试创建。
- `docs/spec/ui/ui.md`「收货地址提交与保存（#2774）」（`:1581`）追加 #2979 三条：重复地址提示「该地址已存在，已为您选中」
  → 自动选中 → **中止本次提交**（不建单/不跳评测页）；任何保存失败提示必须 `await` 后再继续。

- 验证：R6（只读 token 断言）。

### 4. 前端可达性沙盘（角色 × 状态 × 控件）

角色固定为**顾客**（`userOptionalAuth`）。控件全部沿用 Taro `View/Text/Button/Input/Picker`；本单不新增原生 HTML 标签。

| # | 状态 | 应看到 | 应能做什么 | 承载控件 | weapp 可见可点 |
|---|------|--------|------------|----------|----------------|
| S1 | 勾选保存 + 地址重复 | 弹窗「该地址已存在，已为您选中」 | 确认（唯一按钮） | `dialog.alert`（等待用户点击） | 是（`Taro.showModal`/自绘 DialogHost） |
| S2 | S1 确认后 | 结算页保持打开；地址区单选态=该地址；不使用新地址表单 | 重新点「提交订单」 | 地址单选 + `提交订单`（恢复可点） | 是 |
| S3 | 勾选保存 + 40002（缺字段） | 弹窗中文提示 | 确认后回到表单修改 | `dialog.alert` + 表单 | 是（`#2774` 现状，仅改为 await） |
| S4 | 勾选保存 + 网络错误 | 弹窗兜底文案 | 确认后继续下单（沿 `#2774` D2）；**未点确认前不得建单** | `dialog.alert`（`await`）→ `提交订单` 流程继续 | 是 |
| S5 | 不勾选保存 | 无弹窗 | 直接下单 | `提交订单` | 是 |

**判定**：S1/S2 是本单新增行为；R3/R4 的 `H5_409_*` / `WEAPP_409_*` token 逐条覆盖（含 `*_NO_ORDER=1` 不得建单）。

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md` §8.10.2「新增地址」（`:4716-4768`） | 只有成功响应与 `40002` 校验失败；**未登记重复地址** | 新增「重复地址」响应段：`409` + `{"code":40900,"message":"该收货地址已存在","data":{"address_id":"…","address":{…含 is_default 现值}}}`；并写明客户端应据 `data.address_id` 自动选中、不得重复创建 | 结构化契约未登记 → 前端只能猜（按文案匹配）或重复建单，下次改文案即坏 |
| `docs/spec/ui/ui.md`「收货地址提交与保存（#2774）」（`:1581`） | 只写「先校验、再保存、失败可见」，未写重复地址与弹窗时序 | 追加 #2979 三条：① 重复地址提示「该地址已存在，已为您选中」并自动选中该地址（`is_default` 不改写）；② **中止本次提交**（不建单、不跳评测页），用户确认后停在结算页；③ 任何保存失败提示必须 `await` 后再继续，禁止弹窗与跳转并发 | 本单现场（弹窗未关已跳到评测页）在规格层无判据，审计只能靠人肉判断 |

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 后端重复地址契约：409 + `data.address_id` + 中文文案 + 不新增行；`detail` 不同则正常新增 | `backend/handlers/user_address.go`、`backend/handlers/user_address_dup_2979_test.go` | `POST /api/user/addresses`（`bash scripts/verify-2979.sh r1`） | 一次性 PG；同一用户先建地址 A，再提交四元组完全相同的 A'；负例提交 `detail` 不同的 B | 后端 | `CASE_DUP_HTTP=409`、`CASE_DUP_CODE=40900`、`CASE_DUP_ADDRESS_ID_MATCH=1`、`CASE_DUP_ROWS=1`、`CASE_DUP_MSG_CJK=1`、`CASE_DUP_MSG_NO_CONFLICT=1`、`CASE_DUP_IS_DEFAULT=0`、`CASE_DIFF_HTTP=200`、`CASE_DIFF_ROWS=2`、`R1_OK=1` | R1 |
| R2 共享分流真值表：重复→阻断+选中；缺 id→阻断；40002→阻断；网络→继续；成功→created | `frontend-mobile/src/utils/addressFlow.mjs`、`frontend-mobile/src/utils/addressFlow.test.mjs` | `bash scripts/verify-2979.sh r2` | 5 分支 fixture（40900+address_id / 40900 无 id / 40002 / TypeError / 成功） | H5 + weapp（同一 .mjs） | `SAVE_409_SELECT=1`、`SAVE_409_NO_ORDER=1`、`SAVE_409_NOID_BLOCK=1`、`SAVE_40002_BLOCK=1`、`SAVE_NETWORK_CONTINUE=1`、`SAVE_OK=1`、`R2_OK=1` | R2 |
| R3 H5 结算页渲染：重复地址 → 弹窗、0 建单、自动选中、按钮恢复；非重复失败 → 弹窗未确认前不建单 | `frontend-mobile/src/pages/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx` | `render(<Checkout />, { wrapper: MemoryRouter })` + `fireEvent` + `screen`（`bash scripts/verify-2979.sh r3`） | A：地址 POST 返回 `409 {code:40900, data:{address_id:'addr-1'}}`，GET 列表含该地址；B：地址 POST 返回网络错误，`DialogHost` 已挂载（弹窗未点「确定」） | H5（jsdom 渲染） | `H5_409_ALERT_CJK=1`、`H5_409_ALERT_TEXT=1`、`H5_409_NO_ORDER=1`、`H5_409_SELECTED=1`、`H5_409_BUTTON_RESTORED=1`、`H5_NET_ALERT_AWAITED=1`、`H5_40002_NO_ORDER=1`、`H5_CASES=4`、`R3_OK=1` | R3 |
| R4 weapp 结算页渲染：同场景（两副本同口径） | `frontend-mobile/src/pages-weapp/Checkout.jsx`、`frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx` | `render(<WeappCheckout />, { wrapper: MemoryRouter })` + `fireEvent` + `screen`（`bash scripts/verify-2979.sh r4`） | 同 R3 fixture（weapp 副本） | weapp（同一 jsdom + taro stub） | `WEAPP_409_ALERT_TEXT=1`、`WEAPP_409_ALERT_AWAITED=1`、`WEAPP_409_NO_ORDER=1`、`WEAPP_409_SELECTED=1`、`WEAPP_409_BUTTON_RESTORED=1`、`R4_OK=1` | R4 |
| R5 构建与静态门禁：编译、定向测试、编译冒烟、格式、lint、组件冒烟、weapp 构建探针、端点 | `scripts/verify-2979.sh`、上述全部实现文件 | `bash scripts/verify-2979.sh r5` | 修后工作树（重命令经 `scripts/heavy-run.sh`，Node 22） | 后端 + H5/weapp | `GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`TARGETED_TEST_EXIT=0`、`GOFMT_DIFF=0`、`ESLINT_EXIT=0`、`VITEST_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`WXML_RAW_HTML_FILES=0`、`ENDPOINT_TOTAL=2`、`ENDPOINT_UNKNOWN=0`、`R5_OK=1` | R5 |
| R6 文档口径：重复地址响应结构 + 结算页交互与时序 | `docs/spec/api/api.md`、`docs/spec/ui/ui.md` | `bash scripts/verify-2979.sh r6` | 修后文档只读 token 断言 | 文档 | `DOC_API_DUP_PRESENT=1`、`DOC_API_DUP_ADDRESS_ID=1`、`DOC_API_DUP_CODE=40900`、`DOC_UI_DUP_SELECT=1`、`DOC_UI_DUP_NO_ORDER=1`、`DOC_UI_ALERT_AWAIT=1`、`R6_OK=1` | R6 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 一次性 PG：`User{id:u2979, tenant_id:t2979, org_id:t2979}`；先建 `UserAddress{id:addr-1, recipient_name:"张三", phone:"13800000000", detail:"某路1号", is_default:false}`；再 POST 同四元组（`is_default:true` 也照传，验证不写库）；负例 POST `detail:"某路2号"` | `POST /api/user/addresses`（`UserAddressHandler.CreateAddress`，生产注册 `backend/main.go:845`） | `docs/evidence/2979/R1-duplicate-contract.txt` | 首行 provenance；`CASE_DUP_HTTP=409`、`CASE_DUP_CODE=40900`、`CASE_DUP_ADDRESS_ID_MATCH=1`（等于 `addr-1`）、`CASE_DUP_ROWS=1`、`CASE_DUP_MSG_CJK=1`、`CASE_DUP_MSG_NO_CONFLICT=1`（不含「数据冲突」）、`CASE_DUP_IS_DEFAULT=0`（既有行未被改写）、`CASE_DIFF_HTTP=200`、`CASE_DIFF_ROWS=2`、`R1_OK=1`；末行 `# RESULT=PASS` | 409 无 `data.address_id`（前端无法选中）；message 为 ASCII 或含「数据冲突」；重复提交后 `CASE_DUP_ROWS=2`（重复建行）；`CASE_DUP_IS_DEFAULT=1`（误改既有行）→ FAIL |
| R2 | 5 分支：① `{code:40900, data:{address_id:'addr-1'}}` ② `{code:40900}`（无 data） ③ `{code:40002, message:'参数不合法：省份不能为空'}` ④ `TypeError('Failed to fetch')` ⑤ 成功 | `addressFlow.mjs::saveCheckoutAddress`（`node --test`，`bash scripts/verify-2979.sh r2` 包装） | `docs/evidence/2979/R2-address-flow.txt` | `SAVE_409_SELECT=1`（`blocked/duplicate/addressId` 三真值 + message 逐字「该地址已存在，已为您选中」）、`SAVE_409_NO_ORDER=1`（`blocked===true` ⇒ 调用方不建单的前置条件）、`SAVE_409_NOID_BLOCK=1`、`SAVE_40002_BLOCK=1`、`SAVE_NETWORK_CONTINUE=1`、`SAVE_FALLBACK_MESSAGE=1`、`SAVE_OK=1`、`R2_OK=1` | ① 返回 `blocked:false`（旧语义复活）；② 缺 id 时 `blocked:false`（会用重复地址继续建单）；③ 40002 变成不阻断；④ 网络错误变阻断 → FAIL |
| R3 | H5 结算页 + 地址列表 `[{id:'addr-1', recipient_name:'张三', phone:'13800000000', detail:'某路1号', is_default:false}]`。A（重复）：`POST /api/user/addresses` → `409 {code:40900, message:'该收货地址已存在', data:{address_id:'addr-1'}}`；B（并发证明）：地址 POST → `TypeError('Failed to fetch')`，同时挂载 `DialogHost` 并让弹窗**保持未确认**（`screen.getByText('确定')` 存在但未点），随后再点「确定」 | `render(<Checkout />, { wrapper: MemoryRouter })`（`@testing-library/react`，`bash scripts/verify-2979.sh r3` 包装） | `docs/evidence/2979/R3-h5-checkout.txt` | `H5_409_ALERT_CJK=1`、`H5_409_ALERT_TEXT=1`（逐字「该地址已存在，已为您选中」）、`H5_409_NO_ORDER=1`（A 分支 `POST /api/user/orders` = 0）、`H5_409_SELECTED=1`（该地址单选态可见）、`H5_409_BUTTON_RESTORED=1`、`H5_NET_ALERT_AWAITED=1`（B 分支：弹窗未确认时订单 POST = 0，点「确定」后才 = 1）、`H5_40002_NO_ORDER=1`、`H5_CASES=4`、`R3_OK=1` | 弹窗期间 `POST /api/user/orders` ≥1（本单主诉，`H5_NET_ALERT_AWAITED=0`）；未自动选中；按钮卡在「处理中...」；40002 场景仍建单 → FAIL |
| R4 | 同 R3 fixture，但渲染 `pages-weapp/Checkout`（`taro-stub`） | `render(<WeappCheckout />, { wrapper: MemoryRouter })`（`bash scripts/verify-2979.sh r4` 包装） | `docs/evidence/2979/R4-weapp-checkout.txt` | `WEAPP_409_ALERT_TEXT=1`、`WEAPP_409_ALERT_AWAITED=1`、`WEAPP_409_NO_ORDER=1`、`WEAPP_409_SELECTED=1`、`WEAPP_409_BUTTON_RESTORED=1`、`R4_OK=1` | weapp 副本漏改（仍无 await / 仍建单 / 未选中）→ FAIL |
| R5 | 修后工作树（后端 2 + 前端 4 + 测试 3 + 文档 2 + 证据脚本 1）；端点 2 条；Node 22 | `bash scripts/verify-2979.sh r5` | `docs/evidence/2979/R5-build.txt` | `GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`TARGETED_TEST_EXIT=0`、`GOFMT_DIFF=0`、`ESLINT_EXIT=0`、`VITEST_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`WXML_RAW_HTML_FILES=0`、`ENDPOINT_TOTAL=2`、`ENDPOINT_UNKNOWN=0`、`R5_OK=1` | 任一 EXIT 非 0 / wxml 探针命中原生 HTML / 端点未登记 → FAIL |
| R6 | 修后 `docs/spec/api/api.md` §8.10.2、`docs/spec/ui/ui.md`（`#2774` 段） | `bash scripts/verify-2979.sh r6` | `docs/evidence/2979/R6-docs.txt` | `DOC_API_DUP_PRESENT=1`、`DOC_API_DUP_ADDRESS_ID=1`、`DOC_API_DUP_CODE=40900`、`DOC_UI_DUP_SELECT=1`、`DOC_UI_DUP_NO_ORDER=1`、`DOC_UI_ALERT_AWAIT=1`、`R6_OK=1` | api.md 无重复地址响应；ui.md 未写「自动选中 + 中止提交 + await」→ FAIL |

### Assertions（G0 通用口径）

- **headers**：6 份 artifact 首行 `# build=1.0.<7+ 位短码> # commit=<40 位 sha> # dirty=false`，`commit` 必须是本单
  `fix(issue-2979)` 提交；`docs/evidence/2979/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- **row count**：R1 = 10 行 token + provenance；R2 = 8；R3 = 9；R4 = 6；R5 = 11；R6 = 7。
- **ID set**：token 名全大写英文；值只允许 `0/1/整数/固定枚举`；中文断言逐字比较（「该地址已存在，已为您选中」）。
- **derived values**：`CASE_DUP_ROWS` / `CASE_DIFF_ROWS` 取自 PG `count(*)`；`H5_409_NO_ORDER` 取自 fetch 打桩的 POST 计数；
  `H5_409_ALERT_AWAITED` 由「alert Promise 未 resolve 时的 POST 计数」派生，不得由断言文本推断。
- **negative**：见 G0 各行 negative 列，每条以 token 形式固定。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 **保留业务码 40900**，用结构化 `data.address_id` 区分重复地址（不新增 40909） | Architect（Issue 原文「如 `40909`」为举例，非强制） | 本计划接受即锁定 | 新增 40909 需同步：后端、mobile `ERROR_CODE_MAP`、PC map、`scripts/check-error-message-parity-2480.mjs`、api.md；收益低且扩大爆炸半径。若 Owner 坚持独立码 → 另立 Issue，本单不回退结构字段 |
| D2 重复地址 = **中止本次提交**（不建单、不跳评测页）+ 自动选中既有地址；用户再次点「提交订单」才下单 | Architect（依据 Issue 期望 2/3/4） | 本计划接受即锁定 | 若改成「提示后继续建单」，弹窗与建单仍并发，本单主诉不消除；若改成「静默选中并自动继续」，用户看不到「已为您选中」 |
| D3 4 个调用点（H5 单/批、weapp 单/批）同批修改，且**所有**提示改 `await`（含非重复分支） | Architect | 本计划接受即锁定 | 只改单件流 → 批量下单仍复现；只改重复分支 → 40002/网络分支仍并发跳页 |
| D4 `request()` 透出 `error.data`（additive）；不改 `apiFetch`（其返回原始 response，调用方自行解析） | Architect | 本计划接受即锁定 | 让前端重拉列表按四元组匹配可绕过，但会引入第二份重复判据（与后端 `user_id+recipient_name+phone+detail` 漂移） |
| D5 订单不扩展 `address_id`（订单仅存 `delivery_address` 字符串）；「用已存在地址下单」= 选中该地址并用其字段拼串 | Architect | 本计划接受即锁定 | 若要求订单落 `address_id` → 触碰订单契约 + 迁移，属独立 Issue（本单 Out of Scope） |
| D6 并发双击导致两条重复地址：本单不引入 DB 唯一索引（需迁移 + 存量去重） | Architect | 本单不开工；另立 Issue（含去重脚本与索引方案） | 若并入本单 → 需要迁移审计与存量数据清理（红线：DB 改动须 Owner 授权） |
| D7 不改 `AddressManager`（地址簿）与 PC 端重复提示；不改后端文案 | Architect | 本计划接受即锁定 | 地址簿重复仍显示后端中文（可接受）；PC 走 `#2487` 表单内提示，不在本单口径 |
| D8 全量 `go test ./...` 不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate Scope 绑定 #2450（已核验：OPEN + `type:batch`） | 若 #2450 关闭/换波 → `/work` 必须重新绑定后再跑 gate（否则 `E_GATE_SCOPE_UNBOUND`） |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2979 --summary-file docs/evidence/2979/work-summary.md --changed-files docs/evidence/2979/changed-files.txt --evidence-file docs/evidence/2979/evidence.json --report docs/evidence/2979/pre-ready-2979.json`
- 行级验证：`bash scripts/verify-2979.sh r1` … `r6`（逐条 PASS/FAIL，产物落 `docs/evidence/2979/`）。
- 全量 `go test ./...` 不在本单行级执行（#2651）：`go build ./...` + `./handlers` 定向 + `go test ./... -run '^$'` 编译冒烟 +
  `npm run smoke`（vitest 单文件）+ `npm run lint` 在本单；全量由 develop 批次看板 #2450 承担（P5 按 Gate Scope 采信）。
- 部署侧（不阻塞本单 ready）：预生产真机（H5 + 小程序）各走一次「重复地址提交」——期望中文提示、
  弹窗期间不跳转、确认后停在结算页且已选中该地址、再点提交成功下单；回执写入 `docs/evidence/2979/R7-manual.md`。

## Out of Scope

- 新增业务码 `40909`（D1）：需要跨端错误码 map + parity 脚本 + 文档同步，另立 Issue。
- 订单契约扩展 `address_id`（D5）：涉及下单接口、`orders` 表与迁移，另立 Issue。
- 并发重复（同四元组两条行）的 DB 唯一索引与存量去重（D6）：需迁移与数据清理，另立 Issue。
- `frontend-mobile/src/components/AddressManager.jsx` 的重复地址交互（地址簿页）：本单只收口结算页；地址簿仍显示后端中文文案。
- PC 端地址表单（`frontend-pc`）：走 `#2487` 既有表单内提示口径，不改。
- 后端文案改写（「该收货地址已存在」→「该地址已存在」）：中文已由 `#2798`/`#2896` 收口，本单不回改，只断言「不含『数据冲突』」。
- `#2980`（零押金评测死路）：独立单，本单不改评测页与支付闸门。
- 真机/预生产验收：部署侧执行（见 `## Gate Scope`），不阻塞 `status:ready`。
- H5 ↔ weapp 差异登记：两副本本单同口径修改，不产生新的可接受差异；若实现中发现新差异，必须先补
  `docs/cases/h5-weapp-differences.md` 再继续（`AGENTS.md` 强制要求）。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2979.sh r1` | docs/evidence/2979/R1-duplicate-contract.txt | exit 0；含 `CASE_DUP_HTTP=409`、`CASE_DUP_ADDRESS_ID_MATCH=1`、`CASE_DUP_ROWS=1`、`CASE_DUP_MSG_NO_CONFLICT=1`、`CASE_DIFF_ROWS=2`、`R1_OK=1` | PASS | `CASE_DUP_ADDRESS_ID_MATCH=0` 或 `CASE_DUP_ROWS=2` → FAIL | dev |
| R2 | `bash scripts/verify-2979.sh r2` | docs/evidence/2979/R2-address-flow.txt | exit 0；含 `SAVE_409_SELECT=1`、`SAVE_409_NOID_BLOCK=1`、`SAVE_40002_BLOCK=1`、`SAVE_NETWORK_CONTINUE=1`、`R2_OK=1` | PASS | `SAVE_409_SELECT=0`（旧「继续下单」语义复活）→ FAIL | dev |
| R3 | `bash scripts/verify-2979.sh r3` | docs/evidence/2979/R3-h5-checkout.txt | exit 0；含 `H5_409_ALERT_TEXT=1`、`H5_409_NO_ORDER=1`、`H5_409_SELECTED=1`、`H5_NET_ALERT_AWAITED=1`、`H5_CASES=4`、`R3_OK=1` | PASS | `H5_409_NO_ORDER=0` 或 `H5_NET_ALERT_AWAITED=0`（弹窗期间建单）→ FAIL | dev |
| R4 | `bash scripts/verify-2979.sh r4` | docs/evidence/2979/R4-weapp-checkout.txt | exit 0；含 `WEAPP_409_ALERT_AWAITED=1`、`WEAPP_409_NO_ORDER=1`、`WEAPP_409_SELECTED=1`、`R4_OK=1` | PASS | `WEAPP_409_NO_ORDER=0`（weapp 副本漏改）→ FAIL | dev |
| R5 | `bash scripts/verify-2979.sh r5` | docs/evidence/2979/R5-build.txt | exit 0；含 `GO_BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`TARGETED_TEST_EXIT=0`、`GOFMT_DIFF=0`、`ESLINT_EXIT=0`、`VITEST_EXIT=0`、`WEAPP_BUILD_EXIT=0`、`WXML_RAW_HTML_FILES=0`、`ENDPOINT_TOTAL=2`、`R5_OK=1` | PASS | 任一 EXIT 非 0 或 `ENDPOINT_TOTAL!=2` → FAIL | dev |
| R6 | `bash scripts/verify-2979.sh r6` | docs/evidence/2979/R6-docs.txt | exit 0；含 `DOC_API_DUP_PRESENT=1`、`DOC_API_DUP_ADDRESS_ID=1`、`DOC_UI_DUP_NO_ORDER=1`、`DOC_UI_ALERT_AWAIT=1`、`R6_OK=1` | PASS | api.md 无重复地址响应段 / ui.md 未写中止提交 → FAIL | dev |

### Files（变更文件清单）

- `backend/handlers/user_address.go`（重复分支改为取回既有行 + 下发 `data.address_id`/`data.address`）
- `backend/handlers/user_address_dup_2979_test.go`（新增：重复契约 + `detail` 不同负例）
- `frontend-mobile/src/services/api.js`（非 2xx 错误对象透出 `data`）
- `frontend-mobile/src/utils/addressFlow.mjs`（重复地址分流 + `ADDRESS_DUPLICATE_MESSAGE`）
- `frontend-mobile/src/utils/addressFlow.test.mjs`（翻转 409 断言 + 无 id 负例）
- `frontend-mobile/src/pages/Checkout.jsx`（单件 + 批量 2 处：await 提示 + 选中 + 中止）
- `frontend-mobile/src/pages-weapp/Checkout.jsx`（同上 2 处）
- `frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx`（翻转载荷场景 3 断言）
- `frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx`（新增：weapp 副本渲染证据）
- `docs/spec/api/api.md`、`docs/spec/ui/ui.md`（`## Core Update` 两处）
- `scripts/verify-2979.sh`（r1–r6 证据生成器）
- `docs/evidence/2979/plan.md`、`docs/evidence/2979/evidence.json`、`docs/evidence/2979/R1-duplicate-contract.txt`、`docs/evidence/2979/R2-address-flow.txt`、`docs/evidence/2979/R3-h5-checkout.txt`、`docs/evidence/2979/R4-weapp-checkout.txt`、`docs/evidence/2979/R5-build.txt`、`docs/evidence/2979/R6-docs.txt`、`docs/evidence/2979/pre-ready-2979.json`、`docs/evidence/2979/work-summary.md`、`docs/evidence/2979/changed-files.txt`

### Workload

- Size: L
- Basis: 2 个后端文件（1 产品 + 1 新测试）+ 5 个前端文件（请求层/共享判定/H5 页面/weapp 页面/1 个现有测试适配）+
  1 个新增页面测试 + 2 个文档 + 1 个证据脚本；触碰 1 处 API 契约（重复地址响应结构）；6 条证据行
- Confidence: medium（`#2798` 已把文案改成中文，剩下的是结构与时序；残余不确定项 = 自动选中后的视觉态，
  由 R3/R4 的「单选态可见」断言兜底，不影响行级判据）

## Artifact Provenance

产物清单（首行含 provenance 头）：

- `docs/evidence/2979/R1-duplicate-contract.txt`
- `docs/evidence/2979/R2-address-flow.txt`
- `docs/evidence/2979/R3-h5-checkout.txt`
- `docs/evidence/2979/R4-weapp-checkout.txt`
- `docs/evidence/2979/R5-build.txt`
- `docs/evidence/2979/R6-docs.txt`

首行格式：`# build=1.0.<git 短码>`、`# commit=<40 位 sha>`、`# dirty=false`。

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- 依赖: 无

*Model: DeepSeek V4.1 Flash 1017 (deepseek/deepseek-flash)*


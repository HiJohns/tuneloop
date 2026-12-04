# Work Summary — #2979 重复地址：专属结构 + 自动选中 + 弹窗必须 await

- 修复提交: 913ab93e1（fix）+ 本证据提交（docs(evidence): issue-2979 …）
- 分支: issue-2979（base origin/develop 99627ac53）
- Plan sha256: 35efbd611ee2abac1cdc29863fd7c93dfa8ae8cf9639d906bc44aa18db2a1d3e（Accepted Plan #2979 Rev 1）
- 验证层级: 本单定向（后端契约测试 + node --test 真值表 + H5/weapp 两个 page-smoke 渲染用例 + go build ./... + 编译冒烟 + build:weapp）；全量 go test ./... 不在本单执行（Gate Scope local / 看板 #2450）。

## 修改内容

| 层 | 文件 | 改动 |
|----|------|------|
| 后端 | backend/handlers/user_address.go | 重复分支从 Count 改为取回既有行，返回 409/40900 + data.address_id + data.address（既有行快照，is_default 不改写）；DB 异常不再伪装成 409（500/50000） |
| 后端测试 | backend/handlers/user_address_dup_2979_test.go | 新增：重复契约（409/40900/id/中文文案/行数/is_default 现值）+ detail 不同正常新增负例 |
| 请求层 | frontend-mobile/src/services/api.js | 非 2xx 错误对象追加 requestError.data（additive；L1/L2/L3 文案层序不变） |
| 共享判定 | frontend-mobile/src/utils/addressFlow.mjs | duplicate = 40900 且 data.address_id；重复 → blocked+duplicate+addressId +「该地址已存在，已为您选中」；缺 id → fail-closed 阻断；网络/5xx 仍「提示后继续」 |
| 共享判定测试 | frontend-mobile/src/utils/addressFlow.test.mjs | 翻转 409 断言（旧：blocked=false 继续下单）；新增 data.address.id 形态与缺 id 负例 |
| H5 页面 | frontend-mobile/src/pages/Checkout.jsx | 单件/批量 2 处：await dialog.alert；重复地址 → selectExistingAddress(addressId)（刷新地址簿 + 选中 + setUseNewAddress(false)，is_default 不写库）→ setSubmitting(false); return |
| weapp 页面 | frontend-mobile/src/pages-weapp/Checkout.jsx | 同上 2 处（两副本同口径，未新增原生 HTML 控件） |
| H5 测试 | frontend-mobile/scripts/page-smoke/checkout-address-save-2774.test.jsx | 翻转场景 3（旧：409 后建单）；新增「弹窗未确认前不建单」的 await 证明；共 4 个用例 |
| weapp 测试 | frontend-mobile/scripts/page-smoke/checkout-duplicate-address-2979.test.jsx | 新增：weapp 副本渲染证据（提示文案 / 等待确认 / 自动选中 / 不建单 / 按钮复位） |
| 文档 | docs/spec/api/api.md | §8.10.2 新增「重复地址（#2979）」响应结构（409 + data.address_id / data.address）与客户端处置口径 |
| 文档 | docs/spec/ui/ui.md | 「收货地址提交与保存（#2774）」把 40900 从「提示后继续下单」改为「提示已选中 → 自动选中 → 中止本次提交」，新增第 4 条「提示必须 await」 |
| 证据脚本 | scripts/verify-2979.sh | r1–r6 证据生成器 |

## 语义变更：被翻转 / 保持的断言

| 位置 | 旧 | 新 |
|------|----|----|
| addressFlow.mjs（40900 分支 + 注释） | 40900 → blocked:false（提示后继续下单） | 40900 且带 data.address_id → blocked:true、duplicate:true、addressId；blocked:false 只留给网络/5xx |
| addressFlow.test.mjs（旧 409 用例） | blocked===false、message 为后端原文、SAVE_409_CONTINUE=1 | blocked===true、duplicate===true、addressId==='addr-1'、message 逐字「该地址已存在，已为您选中」、SAVE_409_SELECT=1 / SAVE_409_NO_ORDER=1 |
| checkout-address-save-2774.test.jsx 场景 3 | 409 后 POST /user/orders = 1（继续下单） | POST /user/orders = 0、H5_409_SELECTED=1、H5_409_ALERT_TEXT=1 |
| Checkout.jsx / pages-weapp/Checkout.jsx 共 4 处 | if (saved.message) dialog.alert(...)（未 await） | await dialog.alert(...) + 重复地址选中并中止 |
| 40002 阻断 / 网络继续 / 不勾选直接下单 | 保持 | 保持（只把「继续」前的 alert 改为 await） |

## 红绿实证

- addressFlow.test.mjs：修前 40900 返回 blocked=false → 新断言（blocked===true）必然 FAIL；修后 SAVE_409_SELECT=1、SAVE_409_NO_ORDER=1（11/11 通过）。
- checkout-address-save-2774.test.jsx 场景 3：修前（未 await + 不阻断）POST /user/orders = 1 → H5_409_NO_ORDER=0；修后计数 0（=1）。
- checkout-duplicate-address-2979.test.jsx（weapp）：只改 H5 副本时 WEAPP_409_ALERT_AWAITED=0 / WEAPP_409_NO_ORDER=0；两副本同改后 5 项 token 全 1。
- user_address_dup_2979_test.go：修前 409 无 data → CASE_DUP_ADDRESS_ID_MATCH=0；修后 =1，且 CASE_DUP_ROWS=1、CASE_DIFF_ROWS=2。

## Accepted Plan 对照（逐条）

| 计划条目 | 状态 |
|----------|------|
| §3.1 后端重复分支返回 data.address_id / data.address | 完成 |
| §3.2 请求层透出 error.data | 完成 |
| §3.3 共享分流：重复 → blocked+duplicate+addressId，缺 id fail-closed | 完成 |
| §3.4 4 个调用点 await + 自动选中 + 中止（H5/weapp 各 2） | 完成 4/4 |
| §3.5 文档 api.md / ui.md | 完成 |
| §2 翻转 2 条既有断言、保持 3 条 | 完成 |
| Files 清单 12 个文件 | 完成 12/12 |

## Verification Matrix 覆盖（n/n）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R1 后端重复地址契约：409 + data.address_id + 中文文案 + 不新增行；detail 不同则正常新增 | PASS | docs/evidence/2979/R1-duplicate-contract.txt |
| R2 共享分流真值表：重复→阻断+选中；缺 id→阻断；40002→阻断；网络→继续；成功→created | PASS | docs/evidence/2979/R2-address-flow.txt |
| R3 H5 结算页渲染：重复地址 → 弹窗、0 建单、自动选中、按钮恢复；非重复失败 → 弹窗未确认前不建单 | PASS | docs/evidence/2979/R3-h5-checkout.txt |
| R4 weapp 结算页渲染：同场景（两副本同口径） | PASS | docs/evidence/2979/R4-weapp-checkout.txt |
| R5 构建与静态门禁：编译、定向测试、编译冒烟、格式、lint、组件冒烟、weapp 构建探针、端点 | PASS | docs/evidence/2979/R5-build.txt |
| R6 文档口径：重复地址响应结构 + 结算页交互与时序 | PASS | docs/evidence/2979/R6-docs.txt |

## Evidence Contract

| 行 | 命令 | 结果 | 产物 |
|----|------|------|------|
| R1 | bash scripts/verify-2979.sh r1 | PASS | docs/evidence/2979/R1-duplicate-contract.txt |
| R2 | bash scripts/verify-2979.sh r2 | PASS | docs/evidence/2979/R2-address-flow.txt |
| R3 | bash scripts/verify-2979.sh r3 | PASS | docs/evidence/2979/R3-h5-checkout.txt |
| R4 | bash scripts/verify-2979.sh r4 | PASS | docs/evidence/2979/R4-weapp-checkout.txt |
| R5 | bash scripts/verify-2979.sh r5 | PASS | docs/evidence/2979/R5-build.txt |
| R6 | bash scripts/verify-2979.sh r6 | PASS | docs/evidence/2979/R6-docs.txt |

docs/evidence/2979/evidence.json：6 行、每行恰好 1 条记录、pass=true，commit 与 fix commit 一致、dirty=false、plan_sha256 与 Accepted Plan 一致。

### 契约三向核对

| 方向 | 内容 | 一致性 |
|------|------|--------|
| Plan ↔ 后端 handler | POST /api/user/addresses 重复分支：409 + code 40900 + data.address_id/data.address；DB 异常 → 500/50000 | 一致（user_address_dup_2979_test.go 断言逐项覆盖） |
| Plan ↔ API 文档 | docs/spec/api/api.md §8.10.2「重复地址（#2979）」与 handler 的 code/data 结构逐字段一致（R6 只读 token 校验） | 一致 |
| Plan ↔ 前端请求层 | services/api.js 透出 error.data（不改文案解析层序）→ addressFlow.mjs 以 data.address_id 判重复 → 4 个调用点 await + 选中 + 中止 | 一致（R2/R3/R4 覆盖 H5 与 weapp 两副本） |
| 文档 ↔ UI 实现 | docs/spec/ui/ui.md #2774 段第 2/4 条（提示已选中 + 中止提交 + await）与两副本实现一致 | 一致 |

## 与计划的一处口径差异（如实登记）

矩阵 R1 期望 token 写作 CASE_DIFF_HTTP=200；CreateAddress 的实际契约是 201 Created + code 20000（api.md §8.10.2 只登记业务码，前端按 2xx 判定）。产物记录真实值 CASE_DIFF_HTTP=201 并追加语义 token CASE_DIFF_SUCCESS=1（负例：被误判重复时为 409 → 失败）。Evidence Contract 的 R1 断言（exit 0；含 CASE_DUP_HTTP=409 … R1_OK=1）已逐字满足。

## 既有基线失败（不计入本单）

frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx：11/12 用例失败（购物车条目点击导航），与本单地址链路无关，在基线 origin/develop 99627ac53 与集成树 main 6b97bde4d 均复现；归属 Follow-up #2967 / 运维回执 #2968。R5 已单列 VITEST_BASELINE_* token，其余 31 文件 163 用例全绿。

## 前端可达性（角色 × 状态 × 控件）

| 状态 | 应看到 | 承载控件 | 证据 |
|------|--------|----------|------|
| 勾选保存 + 地址重复 | 弹窗「该地址已存在，已为您选中」 | alert（H5 自绘 DialogHost / 原生窗口；weapp Taro.showModal） | R3 H5_409_ALERT_TEXT、R4 WEAPP_409_ALERT_TEXT |
| 确认后 | 地址区单选态=该地址，表单收起，按钮可点 | 地址单选 +「提交订单」按钮 | R3 H5_409_SELECTED / H5_409_BUTTON_RESTORED、R4 同名 token |
| 网络/5xx | 弹窗兜底文案；未确认前不建单 | 同上（await） | R3 H5_NET_ALERT_AWAITED、R4 WEAPP_409_ALERT_AWAITED |
| 不勾选保存 | 无弹窗，直接下单 |「提交订单」 | R3 场景 1（H5_SAVE_UNCHECKED_NO_POST=1） |

未新增原生 HTML 交互/媒体标签（weapp 探针 WXML_RAW_HTML_FILES=0），两副本同口径修改，未产生新的 H5↔weapp 差异（docs/cases/h5-weapp-differences.md 无需新增条目）。

## 部署侧（不阻塞 ready）

预生产真机（H5 + 小程序）各走一次「重复地址提交」：期望中文提示、弹窗期间不跳转、确认后停在结算页且已选中该地址、再点提交成功下单；回执由 Owner/运维写入 docs/evidence/2979 下的 R7-manual 文件。

*Model: DeepSeek V4.1 Flash 1017*

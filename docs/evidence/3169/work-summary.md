## Work Summary

### Build & Gate

- evidence: `docs/evidence/3169/evidence.json`
- build: 1.0.befff614fa1a
- commit: befff614fa1afed4a65f4c02415553df1300057c
- dirty: false
- gate: PASS (pre-ready-3169.json @ 20261214-213109)
- evidence rows: 10/10 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3169/R1-setting-entry.txt |
| R2 | PASS | docs/evidence/3169/R2-page-render.txt |
| R3 | PASS | docs/evidence/3169/R3-confirm-guard.txt |
| R4 | PASS | docs/evidence/3169/R4-blockers.txt |
| R5 | PASS | docs/evidence/3169/R5-error-branches.txt |
| R6 | PASS | docs/evidence/3169/R6-success.txt |
| R7 | PASS | docs/evidence/3169/R7-weapp-probe.txt |
| R8 | PASS | docs/evidence/3169/R8-h5-build.txt |
| R9 | PASS | docs/evidence/3169/R9-eslint.txt |
| R10 | PASS | docs/evidence/3169/R10-ui-doc.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 入口未渲染或点击无跳转 → `R1_ENTRY_PRESENT` 或 `R1_ENTRY_NAV` 变 0；误删协议行 → `R1_AGREEMENT_ROWS` 非 8；渲染崩溃 → `R1_RENDER_ERRORS` 非 0; observed: 正向验收行；负例由 token 直接承担（入口未渲染 → R1_ENTRY_PRESENT=0、点击不跳转 → R1_ENTRY_NAV=0、协议行被误删 → R1_AGREEMENT_ROWS≠8、渲染抛错 → R1_RENDER_ERRORS≠0），本轮未单独注入变异体。
- R2: PASS; negative: 漏影响说明条目 → `R2_NOTICE_ITEMS` 非 4；用原生 input 代替 Taro Input（weapp 不渲染）→ `R2_CONFIRM_INPUT` 变 0；按钮未复用 48px 共享契约 → `R2_SUBMIT_HEIGHT` 非 48; observed: 正向验收行；负例由 token 直接承担（漏说明条目 → R2_NOTICE_ITEMS≠4、用原生 input 代替 Taro Input → R2_CONFIRM_INPUT/R2_PASSWORD_INPUT=0、未复用 48px 共享契约 → R2_SUBMIT_HEIGHT≠48），本轮未单独注入变异体。
- R3: PASS; negative: 错字仍发请求 → `R3_NO_REQUEST_ON_MISMATCH` 变 0；不显示行内错误 → `R3_CONFIRM_INLINE_ERROR` 变 0；正确词不发请求 → `R3_REQUEST_ON_MATCH` 变 0; observed: 负例已在本行用例内实测：错字「注销」提交后 request 调用数=0 且出现行内错误（R3_NO_REQUEST_ON_MISMATCH=1、R3_CONFIRM_INLINE_ERROR=1），改为逐字匹配后调用数恰好 1（R3_REQUEST_ON_MATCH=1）。
- R4: PASS; negative: 只弹通用 toast 不展示明细 → `R4_ORDERS_RENDERED` 或 `R4_BILLS_RENDERED` 变 0；金额按分显示（1200 而非 ¥12.00）→ `R4_BILL_AMOUNT_YUAN` 变 0；阻断后按钮仍禁用 → `R4_SUBMIT_ENABLED` 变 0；H5 写 `/order?id=`（未注册路由）或点击后未渲染订单详情桩 → `R4_BILL_JUMP` 变 0; observed: 本轮修复的红绿对象：Rev 2 将 H5 跳转改为已注册路由 `/order/:id`，新增 `R4_BILL_JUMP=1` 断言点击「去处理账单」后必须渲染 ORDER_DETAIL_STUB；旧 URL `/order?id=` 无匹配路由，该断言必红。另：40921 若直接渲染枚举值 → R4_ORDER_STATUS_CN=0；amount 未走 formatCents（1200 而非 ¥12.00）→ R4_BILL_AMOUNT_YUAN=0。
- R5: PASS; negative: 把 42900 当密码错误并清空输入框 → `R5_PASSWORD_RETAINED` 变 0；不展示剩余秒数 → `R5_THROTTLE_SECONDS` 非 60；40924 仍可重试 → `R5_FORBIDDEN_NO_RETRY` 变 0; observed: 修复轮（审计 #3169 Bug 1）：用例以 fake setInterval 推进时钟，断言 42900 显示 60→59→到期清除等待文案且按钮恢复，42300 显示 30→29→到期清除；R5 产物记录 time_advance 摘要。旧实现文案冻结且过期不清会触发断言失败。
- R6: PASS; negative: 只清 token 不清权限缓存 → `R6_PERMS_CLEARED` 变 0；未 toast → `R6_TOAST_CALLS` 非 1；未回首页 → `R6_HOME_RESET_CALLS` 变 0; observed: 修复轮（审计 #3169 Bug 2）：先等待 toast 调用 1 次并断言 resetToHome 尚未调用（页面/toast 可见窗口），再等待 800ms 后断言 resetToHome 调用 1 次；R6 产物记录 ordering 摘要。旧实现同 tick 整页跳转会触发断言失败。
- R7: PASS; negative: 引入原生 `div/img/button/input` 做可达控件 → `R7_WEAPP_NATIVE_TAGS` 非 0；漏 `weappPages` 登记 → `R7_WEAPP_PAGE_BUNDLE` 变 0；Node 24 构建 → 失败; observed: 负例由 token 直接承担（引入原生 div/img/button/input 做可达控件 → R7_WEAPP_NATIVE_TAGS≠0、漏 weappPages 登记 → R7_WEAPP_PAGE_BUNDLE=0、Node 24 构建 → 构建非 0）；本轮以实际构建产物探针判定。
- R8: PASS; negative: 漏 H5 薄壳或 `h5Pages` 登记 → 构建失败；Node 24 构建 → 失败; observed: 负例由 token 直接承担（漏 H5 薄壳或 h5Pages 登记 → 薄壳解析失败、R8_H5_BUILD_EXIT≠0；Node 24 构建 → 失败）；本轮以实际构建退出码判定。
- R9: PASS; negative: 漏 import（如 `getInputValue`）→ `R9_ESLINT_NO_UNDEF` 非 0；只 lint 3 文件 → `R9_ESLINT_FILES` 非 4; observed: 修复轮（审计 #3169 Bug 3）：R9_ESLINT_FILES 按实际被 lint 的文件数计算（文件数 - ignored 行数），4 个改动 JS/JSX 文件（3 产品 + 测试，--no-ignore）全部真实 lint；app.config.ts 等 .ts 由 R7/R8 构建解析覆盖、不再计为已 lint。
- R10: PASS; negative: 未新增 `### 2.26` → `R10_UI_DOC_SECTION` 变 0；缺字段说明 → `R10_UI_DOC_FIELDS` 非 2；缺阻断口径 → `R10_UI_DOC_BLOCKERS` 非 6; observed: 负例由 token 直接承担（未新增 `### 2.26` → R10_UI_DOC_SECTION=0、缺字段说明 → R10_UI_DOC_FIELDS≠2、缺阻断码口径 → R10_UI_DOC_BLOCKERS≠6、缺成功跳转 → R10_UI_DOC_SUCCESS=0）。

### Matrix n/n

- R1 设置页危险入口（frontend-mobile/src/pages/Setting.jsx） — PASS (docs/evidence/3169/R1-setting-entry.txt)
- R2 确认页渲染（frontend-mobile/src/pages/AccountCancel.jsx） — PASS (docs/evidence/3169/R2-page-render.txt)
- R3 逐字确认客户端拦截 — PASS (docs/evidence/3169/R3-confirm-guard.txt)
- R4 阻断态 40921 / 40922 — PASS (docs/evidence/3169/R4-blockers.txt)
- R5 错误分支 40923 / 42900 / 42300 / 40924 / 50000 — PASS (docs/evidence/3169/R5-error-branches.txt)
- R6 成功态（清会话 + toast + 回首页） — PASS (docs/evidence/3169/R6-success.txt)
- R7 weapp 产物（页面注册 + 原生标签探针） — PASS (docs/evidence/3169/R7-weapp-probe.txt)
- R8 H5 构建（薄壳 + h5Pages 登记） — PASS (docs/evidence/3169/R8-h5-build.txt)
- R9 ESLint 零 no-undef — PASS (docs/evidence/3169/R9-eslint.txt)
- R10 ui.md 章节（evidence_type: static） — PASS (docs/evidence/3169/R10-ui-doc.txt)
- total: 10/10 rows PASS

### Provenance

- build: 1.0.befff614fa1a
- commit: befff614fa1afed4a65f4c02415553df1300057c
- dirty: false
- plan_sha256: 6001b51cfb400cb954b5809edc66303a4db710ef9a2049140f6483aa4f7ab2e1
- head: befff614fa1afed4a65f4c02415553df1300057c

### Conclusion

- 结论：审计 #3169 三项缺陷修复完成（倒计时文案实时递减并到期清除、H5 toast 先可见再延迟 800ms 回首页、R9 按实际 lint 文件计数）；R1–R10 证据全部 PASS。
- Rev 2 补正：H5「去处理账单」改用已注册路由 `/order/:id`，并新增 `R4_BILL_JUMP=1` 断言；plan 快照与 evidence bundle 已按 Rev 2 重新生成。
- pre-ready gate RESULT: PASS（14 pass / 1 warn / 0 fail；P18 tooling_commit WARN）。
- 风险：jsdom 不做布局像素计算，weapp 真机视觉/点击不在本单范围（Out of Scope，由 R7 产物探针兜底）；未决项：无。

*Model: DeepSeek V4.1 Flash 1214*

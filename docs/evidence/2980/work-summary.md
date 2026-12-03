# Work Summary — #2980 零押金订单「评测死路」：评测发起判据与支付闸门判据分离（Rev 2）

## 结论

Owner 2026-12-04 裁定（HiJohns 2026-12-03T19:39:58Z）已落地：**零押金 payscore 新单必须评测，标的 = 乐器原价**；
豁免只留给**历史非 payscore（credit_path=""）零押金单**。发起评测闸门、支付闸门、页面载荷三处共用
services.RequiresCreditApprovalForOrder 唯一判定，未新增第二谓词 / payment_requires_approved 字段（Decision Lock D2）。

## 修改内容

- backend/handlers/payscore_handler.go：40002 文案改为「该订单无需信用评估（历史零押金订单）」——豁免由路径+押金决定，不是档位属性。
- backend/services/payscore_gate_test.go：新增 TestCreditPredicates2980 真值表（发起闸门 + 支付闸门同源），输出 R1 token；覆盖 vip 未知档位。
- backend/handlers/payscore_gate_2332_test.go：翻转 TestPayGate 的 zero(payscore) 零押金放行 → 403/40320（并断言订单仍 reserved）；freeOrder 注释改为「历史空路径」语义。
- backend/handlers/payscore_zero_assessment_2980_test.go（新增）：生产路由 POST /api/orders/:id/credit-assessment 下 4 个用例（零押金成功 / 历史空路径 40002 / 乐器原价 0 → 40002 / 支付闸门同向）。
- frontend-mobile/src/pages/CreditAssessment.jsx：金额无「—」（改「待微信返回」）；requires_assessment=false 不再自动补建评测；新增「本单无需信用评测，可直接支付」终态；错误态给「返回订单」出口；pending 不给「返回继续支付」。
- frontend-mobile/scripts/page-smoke/credit-assessment-zero-deposit-2980.test.jsx（新增）：jsdom render + screen + fireEvent.click 四 fixture（R4）。
- frontend-mobile/src/utils/creditFlow.test.mjs：notRequired.canPay 断言消息改为「历史空路径订单」，断言值不变。
- docs/spec/api/api.md §15.2：路径纠正为 /api/orders/... + 登记 requires_assessment + 三档一致闸门 + 40002 两种触发。
- docs/spec/ui/ui.md §8.2/§8.3：三档一致；金额「待微信返回」；「无需评测」终态与失败出口；pending 禁止「返回继续支付」。
- docs/cases/lease.md：删除「唯一例外是乐器本身零押金」，改为「payscore 新单（含 zero）不豁免 + 豁免仅限历史非 payscore 零押金单」。
- scripts/verify-2980.sh（新增）：R1–R6 证据生成器（重命令经 heavy-run.sh）。

## 验证层级

- 单 Issue 定向：go build ./...、`go test ./... -run '^$'`（编译冒烟）、go test ./services ./handlers -run 'TestCreditPredicates2980|TestPayGate|TestCreditPayloadPackage|TestZeroDeposit'、评测页/闸门组件冒烟 5 文件 20 测试、npm run build:weapp + wxml 原生标签探针。
- 全量 go test ./... / npm run smoke：本单不执行，由 develop 批次看板 **#2450**（type:batch, OPEN）承担（### Gate Scope: local）。说明：全量 npm run smoke 当前基线已有与本单无关的失败文件 frontend-mobile/scripts/page-smoke/cart-item-nav-2963.test.jsx（origin/develop 同源同测同样 11 failed，已在 /tmp/base2980 基线树复现）。

## 涉及文件

见 docs/evidence/2980/changed-files.txt（11 个生产/文档/脚本文件 + 证据产物）。

## Commit

- fix: 13d53926f（fix(issue-2980): zero-deposit assessment dead end — page exits, contract, evidence）
- evidence: 见下方 Remote 行的 evidence=

## Remote

remote: origin/issue-2980@13d53926f; fix=13d53926f pushed=yes; evidence=f11962069 pushed=yes

## 红绿实证

- TestCreditPredicates2980（R1）：缺陷版判据（zero → depositCents > 0）下 zero+payscore+deposit=0 输出 R1_ZERO_PAYSCORE_REQUIRE=0 → 本行 FAIL；修复版输出 R1_ZERO_PAYSCORE_REQUIRE=1、R1_ZERO_PAYSCORE_PENDING_REJECT=1、R1_ZERO_PAYSCORE_APPROVED_PASS=1 → PASS。
- TestZeroDepositAssessment2980（R2）：修前同 fixture POST 得 400/40002（R2_ZERO_HTTP=400）；修复版 200/20000、DB credit_risk_amount_cents=100000、服务单号非空。
- TestPayGate zero 行（R2 同源）：200/20000 → 403/40320（订单保持 reserved）。
- 评测页（R4）：修前 risk=0 → 「—」且底部只有 disabled「评测进行中」；修复版金额 ¥1000.00、legacy 单显示「本单无需信用评测」+「返回继续支付」（点击后路由 /payment?type=rent&id=o2980）、POST 502 时给「返回订单」。

## Accepted Plan 对照

1. §3.1 zero 判据改按信用路径 → 已完成（payscore_gate.go 于 d0511f1de 落地，本单补验与消费面）。
2. §3.2 40002 文案 → 已完成。
3. §3.3 后端测试（翻转 2 处 + 新测试文件 4 用例 + freeOrder 注释/对照）→ 已完成。
4. §3.4 评测页金额/跳过补建/无需评测终态/错误出口/顺序 → 已完成。
5. §3.5 前端测试（新增 jsdom 4 fixture + creditFlow 断言消息）→ 已完成。
6. §3.6 三份核心文档同步 → 已完成。
7. scripts/verify-2980.sh r1–r6 → 已完成。

## 矩阵 n/n

- R1 谓词真值表：zero 按信用路径判定，历史非 payscore 零押金单仍豁免，押金>0 历史单不放宽 → PASS → docs/evidence/2980/R1-predicates.txt
- R2 零押金订单发起评测：生产入口 200 + 落库 + 载荷；历史空路径与零价乐器仍拒绝 → PASS → docs/evidence/2980/R2-zero-assessment.txt
- R3 前端闸门回归：服务端新载荷下 zero pending 不可支付、legacy 可支付 → PASS → docs/evidence/2980/R3-gate.txt
- R4 评测页渲染：金额无「—」、pending 不给返回支付、历史单与错误态有可点出口 → PASS → docs/evidence/2980/R4-page.txt
- R5 构建与静态门禁：编译、定向测试、编译冒烟、格式、lint/组件冒烟、weapp 产物探针、端点登记 → PASS → docs/evidence/2980/R5-build.txt
- R6 文档口径：路径纠正 + 判据登记 + 客户端出口契约 + 闸门例外收敛 → PASS → docs/evidence/2980/R6-docs.txt

## Evidence Contract

- R1 → PASS → docs/evidence/2980/R1-predicates.txt
- R2 → PASS → docs/evidence/2980/R2-zero-assessment.txt
- R3 → PASS → docs/evidence/2980/R3-gate.txt
- R4 → PASS → docs/evidence/2980/R4-page.txt
- R5 → PASS → docs/evidence/2980/R5-build.txt
- R6 → PASS → docs/evidence/2980/R6-docs.txt

合同文件：docs/evidence/2980/evidence.json（schema_version=1，build=1.0.13d5392，commit=13d53926f，dirty=false）。

## G0 Golden Acceptance

| 矩阵行 | artifact | assertions（headers / 行数 / derived / negative） |
|--------|----------|---------------------------------------------------|
| R1 | docs/evidence/2980/R1-predicates.txt | 首行 build=1.0.13d5392 / commit=13d53926f… / dirty=false；10 条 token（9 断言 + R1_OK=1）；R1_ZERO_LEGACY_DEPOSIT0_REQUIRE=0（#2418 兼容）、R1_ZERO_LEGACY_DEPOSIT_POS_REQUIRE=1（不放宽）；负例见 evidence.json |
| R2 | docs/evidence/2980/R2-zero-assessment.txt | 11 条 token + R2_OK=1；风险金额 token（100000）取自 DB 列、服务单号 token（1）取自 DB 非空；负例：R2_PRICE0_HTTP=200 或 R2_LEGACY_HTTP=200 → FAIL |
| R3 | docs/evidence/2980/R3-gate.txt | 7 条 token + R3_OK=1；R3_ZERO_PENDING_CANPAY=0、R3_LEGACY_NOTREQ_CANPAY=1；负例：R3_ZERO_PENDING_CANPAY=1 → FAIL |
| R4 | docs/evidence/2980/R4-page.txt | 10 条 token + R4_OK=1；R4_AMOUNT 取自 DOM 文本 ¥1000.00、R4_LEGACY_RETURN_CLICK=1 断言点击后路由；负例：R4_DASH=1 / R4_ZERO_PENDING_RETURNPAY=1 → FAIL |
| R5 | docs/evidence/2980/R5-build.txt | 10 条 token + R5_OK=1；R5_WXML_RAW_HTML_FILES=0、R5_ENDPOINT_TOTAL=2/UNKNOWN=0；NOTE 行说明定向 vitest 口径；负例：任一 EXIT≠0 → FAIL |
| R6 | docs/evidence/2980/R6-docs.txt | 10 条 token + R6_OK=1；文档只读 token（路径/字段/闸门/出口/lease 口径）；负例：仍含 /api/user/orders/:id/credit-* 或缺历史豁免 → FAIL |

### 契约三向核对

| 方向 | 事实 |
|------|------|
| 路由注册 | backend/main.go：userOptionalAuth.POST("/orders/:id/credit-assessment")、GET("/orders/:id/credit-status")（/api 前缀由 group 提供）→ 计划端点清单 api-endpoint-check.sh = OK=2 UNKNOWN=0（R5 token） |
| 后端 handler | PayscoreHandler.CreateAssessment / GetCreditStatus；creditPayload 输出 requires_assessment 由 services.RequiresCreditApprovalForOrder 计算；40002 两种触发（历史豁免单 / 乐器原价 0） |
| 前端消费 | CreditAssessment.jsx 只读 requires_assessment（跳过补建 + 终态文案）、risk_amount_cents（展示）、creditGate(...)（出口）；creditFlow.mjs 判定逻辑未改 |

### 证据来源

| session | repo | build_version | fix commit | artifact |
|---------|------|---------------|------------|----------|
| n/a（本仓库脚本直采） | /tmp/opencode/tuneloop/wt-2980 | 1.0.13d5392 | 13d53926f | docs/evidence/2980/R1-predicates.txt |
| n/a（本仓库脚本直采） | /tmp/opencode/tuneloop/wt-2980 | 1.0.13d5392 | 13d53926f | docs/evidence/2980/R5-build.txt |

- 所有 6 份 artifact 首行均为 build=1.0.13d5392 / commit=13d53926f28c9d1c9d80f2337522e70ea61b822b / dirty=false（与 evidence.json 一致，P14）。
- 一次性测试库：127.0.0.1:15433 / tuneloop_test_local（testfixtures.SetupTestDB，不连 dev/prod 库）。
- 未引用外部会话记录、抓包或第三方审计报告；全部证据由 scripts/verify-2980.sh 在本仓库内生成。

## 人工 / 部署侧（不阻塞 ready）

- R7（部署侧）：预生产用零押金乐器（deposit=0）下单复测——期望评测页金额 = 乐器原价、可拉起评测、pending 只显示「去微信完成评测」；通过后可支付。责任人：Owner；回执要求：把截图/日志写入 docs/evidence/2980/R7-manual.md。现场遗留单 YL20261204-001 可直接复测。
- D7 附带数据问题（空名称测试乐器 1cf19d13…、零押金乐器在可租列表）：需 DB 写授权与语义裁定，按 Decision Lock D7 不在本单。

## Pre-ready gate

`pre-ready-check.sh 2980 …` → `RESULT: PASS`（报告：docs/evidence/2980/pre-ready-2980.json；`overall=PASS`，`plan_sha256=c8dc3d64f57ed97829f78059e9d150662638ca72c0b8ac1f4683475bef42b8e2`）。

关键输出：

```
P1 PASS / P2 PASS (6 rows) / P3 PASS / P4 PASS (1 affected cmd) / P12 PASS (6 rows) / P14 PASS (6 artifacts)
P5 PASS (gate wave board #2450, local scope) / P6 PASS / P7 PASS / P9 PASS / P11 PASS / P13 PASS / P19 PASS
P15 N/A / P16 N/A / P8 N/A / P10 N/A
RESULT: PASS
```

说明：首次 gate 运行的 P4 曾因宿主机 `/tmp`（3.8G tmpfs）写满导致 Go 链接失败（`No space left on device`）与测试库变量缺失而 FAIL；本轮在调用侧导出 `TMPDIR/GOTMPDIR`（指向 `~/.cache/ocbuild-2980/tmp`，根分区）与 `POSTGRES_*`/`TUNELOOP_DB=tuneloop_test_local` 后重跑，P4 通过。

*Model: DeepSeek V4.1 Flash 1017*

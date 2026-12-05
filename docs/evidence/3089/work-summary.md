## Work Summary

### Build & Gate

- evidence: `docs/evidence/3089/evidence.json`
- build: 1.0.2cc2e03b2ced
- commit: 2cc2e03b2ced36f14c429ff6f9856ddfe765de60
- dirty: false
- gate: PASS (pre-ready-3089.json @ 20261205-080800)
- evidence rows: 5/5 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3089/R1-scan.txt |
| R2 | PASS | docs/evidence/3089/R2-diff.txt |
| R3 | PASS | docs/evidence/3089/R3-tests-build.txt |
| R4 | PASS | docs/evidence/3089/R4-baseline-map.txt |
| R5 | PASS | docs/evidence/3089/R5-doc-parity.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一顾客可达站点未译 → `AFTER_CUSTOMER_SITES` 大于 0；改到 staff/admin 分支 → `OUT_OF_SCOPE_SITES` 小于 6；新增英文或其他形态泄漏 → `NEW_ASCII` 大于 0; observed: 红样本取自真实修前源码而非构造样本：同一抽取口径在 `<first-fix>^` 上命中 7 unique / 19 occ、13 个顾客可达站点（产物 `# 修前 ...` 段逐条列出 `backend/handlers/user_rental.go` 2/5、`backend/handlers/user_onboarding.go` 2/8、`backend/handlers/user_settlement.go` 2/4、`backend/handlers/user_points.go` 1/2），即漏改任一站点 `AFTER_CUSTOMER_SITES` 必 > 0；若顺手中文化 staff 分支，`OUT_OF_SCOPE_SITES` 会从 6 递减（四个 staff 函数逐行计数已打印）。
- R2: PASS; negative: 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 0；多改一个 Go 产品文件 → `PRODUCT_GO_FILES_CHANGED` 为 5；漏改站点 → `MESSAGE_LINES_CHANGED` 不等于 26; observed: 无注入式红样本，改用同一计数器的敏感度实测：把同一口径套到本单 `backend/handlers/user_messages_3089_test.go` 的 diff 上（90 个内容行，均不含 `"message":`）→ 非 message 行计数 = 90（非 0），证明该判据对「非 message 行变更」敏感；若误改第 5 个 Go 产品文件，`PRODUCT_GO_FILES_CHANGED` 会变 5。
- R3: PASS; negative: 未中文化（断言期望中文）→ `GO_TEST_EXIT` 非 0 且 `TEST_FAIL_LINES` 大于 0；编译失败 → `BUILD_EXIT` 非 0；零用例执行 → `MESSAGE_SUBTESTS` 小于 2; observed: 红样本真实执行：`go test -overlay` 把 `backend/handlers/user_settlement.go` 与 `backend/handlers/user_points.go` 换回 `<first-fix>^` 版本后跑同一组断言 → exit=1，两条用例均 FAIL（产物 `# neg-red:` 段逐条列出），证明断言对「仍是英文」敏感、非恒真；overlay 只作用于该子进程，工作树零改动。
- R4: PASS; negative: 只删 3 行（保留本单自身 stale 行）→ `BASELINE_REMOVED_ROWS=3`、`BASELINE_ROWS_AFTER=708`、`SCAN_REMOVED=1`；全仓刷新基线 / 删他人行 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_*` 小于 4；文案与 L1 值不一致 → `L1_VALUES_MATCH_LITERALS` 小于 4；改冻结数字 → `SCOPE_DOC_FROZEN_ROWS_CHANGED` 大于 0; observed: 红→绿实测（计划 Rev 2 的负例被真实复现）：先按 Rev 1「只删 3 行」（保留本单自身 stale 行 `user_settlement.go → user sync failed`）时，r4 实测 `BASELINE_REMOVED_ROWS=3`、`BASELINE_ROWS_AFTER=708`、扫描器 `SCAN_REMOVED=1` → RESULT: FAIL；删除该行后转 `4` / `707` / `0`。此外非本单 4 文件行两侧 `sort` 后 `comm -3` 为空（`BASELINE_UNRELATED_ROWS_CHANGED=0`），若误跑全仓 `--update-baseline` 必 > 0；L1 三键缺失或文案与 L1 值不一致会分别压低 `L1_KEYS_*` / `L1_VALUES_MATCH_LITERALS`。
- R5: PASS; negative: 示例仍是英文 → `DOC_PARITY_USER_VIOLATION` 大于 0；多改示例行 → `DOC_EXAMPLE_LINES_CHANGED` 不等于 3；改平价闸脚本适配实现 → 违反 D8; observed: 红样本真实执行：对修前 `docs/spec/api/api.md` 副本跑同一平价闸（`check-api-doc-messages.sh --doc <修前副本> --prefix user`）→ `MATCH=7 VIOLATION=3 RESULT: FAIL`（即 §0.E 记录的 3 处存量漂移），说明闸门对英文示例敏感；若为适配实现而改平价闸脚本，则违反 D8（审计 REJECT）。

### Matrix n/n

- R1 顾客可达 ASCII 站点归零、staff/admin 站点原样保留 — PASS (docs/evidence/3089/R1-scan.txt)
- R2 契约不变：只改 message 字面量 — PASS (docs/evidence/3089/R2-diff.txt)
- R3 编译 + 定向回归 + 2 条新断言 — PASS (docs/evidence/3089/R3-tests-build.txt)
- R4 基线 scoped 变更 + L1 映射不动点 + 范围文档不扩围 — PASS (docs/evidence/3089/R4-baseline-map.txt)
- R5 --prefix user 端点示例平价闸由红转绿 — PASS (docs/evidence/3089/R5-doc-parity.txt)
- total: 5/5 rows PASS

### Provenance

- build: 1.0.2cc2e03b2ced
- commit: 2cc2e03b2ced36f14c429ff6f9856ddfe765de60
- dirty: false
- plan_sha256: 43252242c53fddcdd23e7f9d755103aa1286c9a3e15dc79ec1f740538ebceee0
- head: d428813353b2bed7877e05c7ec6b1cedf971a665

### 契约三向核对

- Plan/API：计划 §0.A 的路由归属逐行核对 `backend/main.go`（`userOptionalAuth` 10 个端点 + staff/admin 4 个端点）；`bash scripts/api-endpoint-check.sh --check` 对 15 条端点 → `OK=15 UNKNOWN=0 TOTAL=15`。
- docs：`docs/spec/api/api.md` 只对齐 3 行端点示例（`POST /api/user/orders`、`POST /api/user/orders/batch` → `下单成功`；`POST /api/user/idcard-ocr` → `证件识别服务未配置`），与实现现存字面量逐字一致；`--prefix user` 平价闸 `MATCH=10 VIOLATION=0`（R5）。
- handler/frontend：4 个 handler 的 13 个顾客可达 `message` 站点改为中文，`code` / HTTP 状态 / 分支零改动（R2 `NON_MESSAGE_LINES_CHANGED=0`）；两端映射表（`frontend-pc/src/services/errorMessages.js`、`frontend-mobile/src/services/errorMessages.js`）的 L1 键与中文值一字未改（R4 `L1_VALUES_MATCH_LITERALS=4`），顾客可见文本零变化。
- 结论：前端映射 ↔ 文档示例 ↔ handler 文案逐字一致，无契约漂移。

### Conclusion

- 结论：user 族 13 个顾客可达 `message` 站点已按计划 §0.C 中文化（新文案逐字等于两端 L1 中文值，顾客可见文本零变化），6 个 staff/admin 站点保持英文；基线删 4 行 / 改 2 行后扫描器 `SCAN_REMOVED=0`，`--prefix user` 平价闸由 `VIOLATION=3` 转 `0`。
- 证据：5 行合同全 PASS —— R1/R2/R4/R5 为确定性静态口径（扫描器 / diff / 基线 / 平价闸），R3 为真实测试库上的 HTTP 级断言，并附 `go test -overlay` 红样本（换回修前 handler → 两条断言均 FAIL）。
- 风险：`BASELINE_ROWS_BEFORE=711` 只在锚点 `4e34076b2` 下成立；若分支被 rebase 或他人改写基线，按 Decision Lock D10 走 `plan_gap` 重出计划，不静默改期望值。
- 范围边界：`verify-2797.sh r4` / `verify-2798.sh r4` 的冻结期望漂移已由计划 `## Out of Scope` 明确排除（修改已关闭批次的验收脚本属独立动作，需 Owner 单独决定）。
- 全量 `go test ./...` 与 npm/weapp 构建不在本单行级执行（D7），由 Gate-Board #2450 波次承担。

*Model: DeepSeek V4.1 Flash 1017*


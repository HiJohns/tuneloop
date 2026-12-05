## Work Summary

### Build & Gate

- evidence: `docs/evidence/3090/evidence.json`
- build: 1.0.1f2150951fad
- commit: 1f2150951fadee96e8e08c8887c463d47d9ecb25
- dirty: false
- gate: not recorded (docs/evidence/3090/pre-ready-3090.json absent)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3090/R1-scan.txt |
| R2 | PASS | docs/evidence/3090/R2-diff.txt |
| R3 | PASS | docs/evidence/3090/R3-tests-build.txt |
| R4 | PASS | docs/evidence/3090/R4-baseline-map.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 仍有顾客可达 ASCII 站点 → `AFTER_ORDER_OCC` 大于 7；顺手改 staff 分支 → `OUT_OF_SCOPE_SITES` 小于 7 或 `AFTER_ORDER_NOT_FOUND` 小于 4；把英文挪到 `data`/变量形态 → `NEW_ASCII` 大于 0；未跑扫描 → `SCAN_CHECK_EXIT` 非 0; observed: 红样本来自修前真实源码而非构造样本：同一抽取口径在 `git show <first-fix>^:backend/handlers/order.go` 上命中 3 unique / 22 occ（产物 `# 修前 order.go 命中键` 段逐条列出），即若漏改任一顾客可达站点，`AFTER_ORDER_OCC` 会 > 7、`AFTER_ORDER_UNIQUE` 会 > 2；staff 分支若被中文化，`OUT_OF_SCOPE_SITES` 会从 7 递减（四个函数各自计数已逐行打印在产物中）。
- R2: PASS; negative: 改 `code`/HTTP/分支 → `NON_MESSAGE_LINES_CHANGED` 大于 0；多改一个产品文件 → `PRODUCT_FILES_CHANGED` 为 2；漏改站点 → `MESSAGE_LINES_CHANGED` 不等于 30; observed: 无注入式红样本，改用同口径反例实测：把同一计数器套到本单 `backend/handlers/bind_migration_2881_test.go` 的 diff 上（4 个内容行，均不含 `"message":`）→ `NON_MESSAGE_LINES_CHANGED=4`（非 0），可见该判据对「非 message 行变更」敏感；产品文件若误加 `order_terminate.go`，`PRODUCT_FILES_CHANGED` 会变 2。
- R3: PASS; negative: 翻转断言未同步 → `GO_TEST_EXIT` 非 0 且 `TEST_FAIL_LINES` 大于 0；把 staff 行也翻成中文 → `STAFF_ROW_ENGLISH` 归零；编译失败 → `BUILD_EXIT` 非 0；零用例执行 → `OPTIONAL_BODY_SUBTESTS` 小于 5; observed: 红样本真实执行：`go test -overlay` 把 `backend/handlers/order.go` 换回 `<first-fix>^` 修前版本，跑同一可选 body 用例 → exit=1，`ORDER_PAY` / `ORDER_RETURN` 两例 FAIL（产物 `# neg-red: exit=1 flipped_rows_failed=2`），`ORDER_STAFF_CANCEL` 仍 PASS，证明翻转后的断言对「英文文案」敏感且 staff 行未被误翻；overlay 只作用于该次子进程，工作树零改动。
- R4: PASS; negative: 全仓刷新基线 → `BASELINE_UNRELATED_ROWS_CHANGED` 大于 0；删 L1 键 → `L1_KEYS_*` 小于 3；文案与 L1 值不一致 → `L1_VALUES_MATCH_LITERALS` 小于 3; observed: 结构性反例已由产物内可见口径钉死：① 非 order.go 行两侧 `sort` 后 `comm -3` 为空（=0），若误跑 `--update-baseline` 会带入本单无关的历史 stale 键删除 → 该 token 必 > 0；② L1 三键若被删，`L1_KEYS_PC` / `L1_KEYS_MOBILE` 会 < 3（脚本按两端映射逐键存在性计数）；③ 若把文案写成「订单不存在」等非 L1 值，`L1_VALUES_MATCH_LITERALS` 会 < 3（脚本要求 `pc[k] == mobile[k]` 且该值以 `"message": "<值>"` 出现于 order.go）。

### Matrix n/n

- R1 顾客可达分支 ASCII 清零、staff 分支保持 — PASS (docs/evidence/3090/R1-scan.txt)
- R2 契约不变：只改 message 字面量 — PASS (docs/evidence/3090/R2-diff.txt)
- R3 编译 + 定向回归（含 2 条翻转断言） — PASS (docs/evidence/3090/R3-tests-build.txt)
- R4 基线 scoped 变更 + L1 映射不动点 — PASS (docs/evidence/3090/R4-baseline-map.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.1f2150951fad
- commit: 1f2150951fadee96e8e08c8887c463d47d9ecb25
- dirty: false
- plan_sha256: 0548d62570a54a6994d791815c52dd33aa97c16aae99b96a79864218587a5217
- head: 1f2150951fadee96e8e08c8887c463d47d9ecb25

### Conclusion


- **结论**：`userOptionalAuth` 顾客可达的 15 个 `"message"` 站点已改为中文，且逐字等于两端 L1 中文值（`未找到订单` / `缺少订单信息` / `未找到乐器`），顾客可见文本零变化；staff-only 的 7 个站点与 `order_terminate.go` / `transit_order.go` 原样冻结（D2/D5/D6），`code` / HTTP 状态 / 分支与 `data` 字段零改动（D3）。
- **测试保真**：可选 body 契约 5 个子用例（含 2 条翻转断言 `ORDER_PAY` / `ORDER_RETURN`）与 4 个订单链回归全部 PASS；`-overlay` 换回修前 `order.go` 的红样本使两例 FAIL、staff 行仍 PASS，证明断言对「英文文案」敏感且未误翻 staff 分支。
- **风险/边界**：基线只做本单 3 行 scoped 编辑（D4）。修后 `scan-ascii-messages.sh --check` 为 `NEW=0`/`REMOVED=0`（基线已与工作树逐键一致），故本单未跑全仓 `--update-baseline`；若日后要全仓刷新，须另立 Issue 并按 D4 同步已关闭 #2827 的 `EXEMPT_ROWS_PRESENT` 合同。
- **未决项**：无（表达式形态 `verr.Error()` / `err.Error()` 属 #2866 冻结族，非本单范围；全量 `go test ./...` 由 Gate-Board #2450 波次承担）。

*Model: DeepSeek V4.1 Flash 1017*

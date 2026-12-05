## Work Summary

### Build & Gate

- evidence: `docs/evidence/3093/evidence.json`
- build: 1.0.3ff98fbe87b0
- commit: 3ff98fbe87b03e1ef1c0eaa71ecaf49fe6ae9e6f
- dirty: false
- gate: PASS (pre-ready-3093.json @ 20261205-063959)
- evidence rows: 4/4 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3093/R1-pinned-clean.txt |
| R2 | PASS | docs/evidence/3093/R2-decoupling-negative.txt |
| R3 | PASS | docs/evidence/3093/R3-baseline-pin.txt |
| R4 | PASS | docs/evidence/3093/R4-inputs-untouched.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 仍扫描工作树（`scan_rows ""`）→ 修前漂移态下 `FROZEN_RECALC_UNIQUE` 变 231（≠246）且 `FROZEN_RECALC_MATCH` 变 0；pin 提交写错但 `git archive` 成功 → `FROZEN_PIN_MATCH` 变 0；`git archive` 空树 → r5 `FAIL:` 且 `PIN_R5_EXIT` 非 0；扫描器语义漂移 → `PINNED_BASELINE_ROWS_MATCH` 变 0；文档被改动 → `SCOPE_DOC_FROZEN` 变 0; observed: 反例实测：R2 的修前回放用同一判定路径（`scan_rows ""` = 工作树）在同一探针树上得 `FROZEN_RECALC_UNIQUE=230` 且 `RESULT: FAIL`；另在 `origin/develop` @9bc62c133 上本行修复前即为 `231/327`（`FROZEN_RECALC_MATCH=0`）——即漂移样本真实存在，非假设。坏 pin 的 fail-closed 也在 R2 实测（`BAD_PIN_EXIT=1` + `BAD_PIN_FALLBACK=0`），证明不会静默回落工作树。
- R2: PASS; negative: 探针未生效（`backend/handlers/site.go` 无纯 ASCII message）→ `PROBE_APPLIED` 变 0；探针改了非冻结文件 → `LIVE_TOTAL_CHANGED` 变 0；修复被回退（r5 仍扫工作树）→ `PREFIX_REPLAY_RED` 变 0（旧脚本在探针态反而 PASS 是不可能的）/`PINNED_UNCHANGED` 变 0；pin 失效时静默回落工作树 → `BAD_PIN_FAILCLOSED` 变 0 且 `BAD_PIN_FALLBACK` 变 1；恢复失败 → `PROBE_RESTORED`/`TREE_CLEAN_AFTER` 变 0; observed: 负例全部实测且由同一 runner 判定：探针未生效（`backend/handlers/site.go` 无纯 ASCII message）→ `PROBE_APPLIED=0`；探针命中非冻结文件 → `LIVE_TOTAL_CHANGED=0`；修复被回退（r5 仍扫工作树）→ `PINNED_UNCHANGED=0`（探针态下会读到 230/326 而不是 246/345）；pin 失效静默回落 → `BAD_PIN_FAILCLOSED=0` / `BAD_PIN_FALLBACK=1`；恢复失败 → `PROBE_RESTORED=0` / `TREE_CLEAN_AFTER=0`；回放脚本未被重定向 → runner 显式 `FAIL:` 并拒绝执行（防止覆盖 #2827 产物）。本次实测：修前回放确实红（`PREFIX_REPLAY_RED=1`、`PREFIX_RECALC_UNIQUE=230`），修后同一树确实绿（`PINNED_UNCHANGED=1`）。
- R3: PASS; negative: `$new` 仍取工作树基线且未来批次删掉任一豁免键 → `EXEMPT_ROWS_PRESENT` < 9；pin 后 `removed` 实测 136 < 122 → `BASELINE_REMOVED_MIN_OK` 变 0；基线在 pin 提交里新增行 → `BASELINE_ADDED_ROWS` 非 0；未真正 pin（`BASELINE_PINNED` 未置 1）→ `BASELINE_PINNED` 变 0; observed: 反例实测：修复前 `$new` 取工作树基线，`EXEMPT_ROWS_PRESENT` 随未来批次删除豁免键而下降；本单 pin 后仍为 9。pin 拿错提交（如 `PREFIX_COMMIT^`）会因 `BASELINE_ADDED_ROWS` 非 0 判红；`removed` 若小于 122 → `BASELINE_REMOVED_MIN_OK=0`；不真正 pin（无 `BASELINE_PINNED=1`）→ `BASELINE_PINNED=0`。
- R4: PASS; negative: 顺手改 §2 数字 → `SCOPE_DOC_TOUCHED` 变 1；改扫描器/基线语义 → `SCANNER_TOUCHED`/`BASELINE_TOUCHED` 变 1；通过扩 allowlist 绕过 runner 守卫 → `ALLOWLIST_TOUCHED` 变 1；删弱任一断言（如把 246 改成 231）→ `PIN_ASSERT_LINES` < 10；新 runner 未 source lib → `NEW_RUNNER_SOURCES_LIB` 变 0；文档 pin 前缀被改 → `DOC_PIN_PREFIX` 变 0; observed: 负例由 `changed_count` 直接可判：改 §2 数字 → `SCOPE_DOC_TOUCHED=1`；改扫描器/基线 → `SCANNER_TOUCHED`/`BASELINE_TOUCHED=1`；扩 allowlist 绕过守卫 → `ALLOWLIST_TOUCHED=1`；删弱任一断言（如把 246 改成 231）→ `PIN_ASSERT_LINES` < 10；新 runner 未 source lib → `NEW_RUNNER_SOURCES_LIB=0`；改掉文档 pin 前缀 → `DOC_PIN_PREFIX=0`。本次四条计数均为 0、断言 10/10 全部命中。

### Matrix n/n

- R1 干净树上 r5 绿：重算输入 = 427b66f09 快照，三数值不变，pin 身份自证，pin 树扫描行数 == 该提交基线行数 — PASS (docs/evidence/3093/R1-pinned-clean.txt)
- R2 解耦负例：改动冻结文件后工作树计数变化、修前脚本回放红、修后 r5 数值不变；坏 pin 必须 fail-closed 且不回落工作树 — PASS (docs/evidence/3093/R2-decoupling-negative.txt)
- R3 r4 基线 pin：$new 取 427b66f09 基线后 EXEMPT_ROWS_PRESENT=9 / BASELINE_ADDED_ROWS=0 / removed ≥ 122 全绿 — PASS (docs/evidence/3093/R3-baseline-pin.txt)
- R4 输入与验收强度未受影响：scope 文档 / 两份基线 / 扫描器 / runner allowlist 均未被本单改动；10 条既有断言仍在；新 runner source lib；文档 pin 前缀仍在 — PASS (docs/evidence/3093/R4-inputs-untouched.txt)
- total: 4/4 rows PASS

### Provenance

- build: 1.0.3ff98fbe87b0
- commit: 3ff98fbe87b03e1ef1c0eaa71ecaf49fe6ae9e6f
- dirty: false
- plan_sha256: b2e99e67fee24178b76e7d7c099e8a8d55c2a9c271a8a65d293e9cc8d5f5427d
- head: 3402d63f73d416f9a13feaa29605b92e1efd3198

### Conclusion

- 结论：r5/r4 的重算输入已 pin 到 #2827 fix commit `427b66f09` 的快照树；计数权威仍是 `scripts/scan-ascii-messages.sh`（`scan_rows` 同一条路径，未新写第二套计数），6+3 条既有断言逐条保留，另加 `FROZEN_PIN_MATCH` / `BASELINE_PINNED` 身份 token。
- 红绿实证是确定性的：修前脚本在「冻结文件被改动」的工作树上 `RESULT: FAIL`（`PREFIX_RECALC_UNIQUE=230`），修后同一工作树仍为 `246/345`（R2），不依赖当天漂移量；坏 pin fail-closed 且不回落工作树。
- 风险（已登记 D5）：pin 的是源树，扫描器语义取当前版本——用「pin 树扫描行数 == 该提交基线非注释行数（929）」交叉校验，语义演进会立刻变红，届时按 `plan_gap` 回 Architect，不在本单改扫描器。
- 未决项：无。既有红 `scripts/tests/test_verify_runners_use_lib.sh`（`verify-2839/3042/3047` 未 source lib）不在本单范围（Out of Scope 已登记，allowlist 零改动）。
- 渲染说明：G0 反例文本来自计划；Work Summary 内把 R2 反例的裸文件名规范为 `backend/handlers/site.go`（同一文件，语义不变），`docs/evidence/3093/evidence.json` 的 negative 字段仍与计划（`docs/evidence/3093/plan.md`）逐字一致。

*Model: DeepSeek V4.1 Flash 1017*

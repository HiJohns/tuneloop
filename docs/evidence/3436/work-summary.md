## Work Summary

### Build & Gate

- evidence: `docs/evidence/3436/evidence.json`
- build: 1.0.79e834afdb74
- commit: 79e834afdb746de969b5663874b6b6786ecaa569
- dirty: false
- gate: PASS (pre-ready-3436.json @ 20261216-044343)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3436/R1-guard-zero.txt |
| R2 | PASS | docs/evidence/3436/R2-pin-baseline.txt |
| R3 | PASS | docs/evidence/3436/R3-pin-wiring.txt |
| R4 | PASS | docs/evidence/3436/R4-tool-selftest.txt |
| R5 | PASS | docs/evidence/3436/R5-bash-n.txt |
| R6 | PASS | docs/evidence/3436/R6-token-invariance.txt |
| R7 | PASS | docs/evidence/3436/R7-drift-manual.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` 大于 0；allowlist 留 runner 行 → `ALLOWLIST_RUNNER_LINES` 大于 0；追加 allowlist → `ALLOWLIST_GROWTH` 大于 0；误改 marker 或新增反推文件 → `DERIVE_EXEMPT_FILES` 或 `DERIVE_FILES_WORKTREE` 失配; observed: 负例由 r1 谓词覆盖：任一 runner 恢复 git log 反推/allowlist 残留/增长/marker 误改均使对应 token 偏离期望；本次均未触发
- R2: PASS; negative: pin 与基线不符 → `BASELINE_MATCH` 小于 198；pin 不可解析 → `PIN_RESOLVABLE` 小于 198；pin 非祖先 → `PIN_ANCESTOR` 小于 198；漏 `FIX_COMMIT_PIN` → `PIN_CONST_DEFINED` 小于 198；2552 依据缺失/错误 → `MANUAL_PIN_BASIS_RECORDED` 变 0; observed: 负例由 r2 谓词覆盖：pin 改为基线外 sha、改为不存在 sha、非祖先、漏写 FIX_COMMIT_PIN、2552 证据不符均使对应 token 偏离期望；本次均未触发
- R3: PASS; negative: 反推未删净 → `RESIDUAL_DERIVE_LINES_IN_SCOPE` 大于 0；pin 常量未被消费 → `SEMANTIC_PIN_CONSUMED` 小于 198；缺自检 → `VERIFY_SELF_CHECK` 小于 198；allowlist 头注非 0 → `ALLOWLIST_BASELINE_COUNT` 非 0; observed: 负例由 r3 谓词覆盖：只定义不消费、漏删反推行、漏写自检、allowlist 头注非 0、跨单覆盖解析缺失或指向错误 commit（含 EVIDENCE_ISSUE=3128 断言）均使对应 token 偏离期望；本次未触发
- R4: PASS; negative: 工具对并列/无 provenance 猜 pin 或改写 → `FIXTURE_TIE_AMBIGUOUS` / `FIXTURE_NO_PROV_MANUAL` 变 0；first-fix 语义被覆盖 → `FIXTURE_PRESERVES_FIRST` 变 0；dry-run 写文件 → `FIXTURE_DRY_RUN_NO_WRITE` 变 0；非幂等 → `FIXTURE_IDEMPOTENT` 变 0; observed: 负例由 fixture 断言覆盖：并列/无 provenance 被猜或改写、first-fix 被主 pin 覆盖、--list 写文件、非幂等、未知形状被改写、path selector 忽略 --ref 均使对应 FIXTURE token=0 或自测 exit 非 0；本次全 1
- R5: PASS; negative: 任一脚本语法残缺 → `BASH_N_FAIL` 大于 0；漏跑改动文件 → `BASH_N_TOTAL` 小于 201; observed: 负例由 r5 谓词覆盖：任一脚本语法残缺 BASH_N_FAIL>0、漏跑文件 BASH_N_TOTAL<201；本次未触发
- R6: PASS; negative: 改 scope 外既有 runner → `OUT_OF_SCOPE_EXISTING_RUNNERS_CHANGED` 大于 0；改动断言/期望值行 → `ASSERTION_LINES_CHANGED` 大于 0；夹带产品改动 → `PRODUCT_DIFF_FILES` 大于 0；少改 scope runner → `SCOPE_RUNNERS_CHANGED` 小于 198; observed: 负例由 r6 谓词覆盖：scope 外既有 runner 改动/断言行改动/产品改动/少改 scope runner 均使对应 token 偏离期望；本次未触发
- R7: PASS; negative: #3361/#3389 pin 改为 legacy 值 → 对应 `SUBJECT_OWN`/`LEGACY_NOT_OWN` 失配；2552 pin 与 evidence.json 不一致 → `MANUAL_2552_PIN_MATCH` / `MANUAL_2552_EVIDENCE_MATCH` 变 0；存在 ambiguous 项 → `AMBIGUOUS_RUNNERS` 非 0; observed: 负例由 r7 谓词覆盖：pin 改为 legacy 值使 SUBJECT_OWN 与 LEGACY_NOT_OWN 变 0；2552 pin 与证据不一致使两项 MATCH 变 0；ambig >0 触发失败；本次未触发

### Matrix n/n

- R1 守卫五项全零 + allowlist 清空 + 反推命中降至 1 文件：ALLOWLISTED=0、ALLOWLIST_BASELINE=0、DERIVE_VIOLATIONS=0、ALLOWLIST_STALE=0、ALLOWLIST_GROWTH=0、BASELINE_MISMATCH=0、PIN_UNRESOLVED=0、GUARD_PASS=1、ALLOWLIST_RUNNER_LINES=0、DERIVE_FILES_WORKTREE=1（仅 verify-3433）、DERIVE_EXEMPT_FILES=1 — PASS (docs/evidence/3436/R1-guard-zero.txt)
- R2 198 个 runner 的 FIX_COMMIT_PIN 与自身证据基线/人工依据一致、可解析、为 HEAD 祖先；197 provenance + 1 manual(2552) + 8 multi-mode unique + 0 tied ambiguous；额外语义 pin 常量全部可解析（含 verify-3492 的 FIX_FIRST_PIN） — PASS (docs/evidence/3436/R2-pin-baseline.txt)
- R3 反推接线清零：198 个文件均声明 FIX_COMMIT_PIN、主/语义 pin 被实际消费、有 git rev-parse --verify 自检；scope 内残余反推行 0；allowlist 头注 count=0 且无 runner 行 — PASS (docs/evidence/3436/R3-pin-wiring.txt)
- R4 pin 工具可证伪自测：并列众数/无 provenance 进人工清单且不改写；标准 pin 写入；first-fix 语义保留；dry-run 不写；幂等；未知形状人工；allowlist 剪枝归零 — PASS (docs/evidence/3436/R4-tool-selftest.txt)
- R5 语法自检：198 个 runner + 工具 + 自测 + verify-3436.sh = 201 个 shell 文件 bash -n 全通过 — PASS (docs/evidence/3436/R5-bash-n.txt)
- R6 范围与 token 守恒：仅改 198 个 scope runner + 新增 verify-3436.sh；scope 外既有 runner 改动 0；既有断言/token 行改动 0；零产品改动（backend/frontend-pc/frontend-mobile/docs/spec） — PASS (docs/evidence/3436/R6-token-invariance.txt)
- R7 漂移与人工清单确认：两例漂移 #3361/#3389 pin 正确且 subject 指向本单、legacy 反推值指向别单；人工清单 1 项 2552 的 pin 与文档化依据一致；并列 ambiguous=0 — PASS (docs/evidence/3436/R7-drift-manual.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.79e834afdb74
- commit: 79e834afdb746de969b5663874b6b6786ecaa569
- dirty: false
- plan_sha256: aa6e20071f1d5bd3bfee10e7eb665ea67b22f8cc8853b9fc1802fb973afcfef4
- head: 92ec70fa049314371debf26503c3e71af988a13b

### Conclusion

- 结论：按 Accepted Plan Rev 5 刷新 `docs/evidence/3436/plan.md` 快照并重跑 r1..r7 与 pre-ready；实现保持行为正确的 `verify-3255.sh LEGACY_COMMIT_PIN=b3c04472…`、`verify-3339.sh FIXTURE_ADD_PIN=fe6ab86b…`（未改断言/token/产品代码），7/7 矩阵行 PASS、gate PASS、`plan_sha256=aa6e2007…`。
- 检查模块：`checks_applied` = light-heavy / verification-matrix / plan-completeness / contract-check / external-api-check；`WARN:CHECK_UNKNOWN_TAG status:todo,followup:acceptance,scripts,evidence` 已登记；contract-check / external-api-check 无对应改动面，内联最小步骤（零 API、零跨端契约、零数据流）。
- 风险：本单零产品代码；历史 runner 的业务断言未重跑（DL-7 由 Gate-Board #2450 承担），`scripts/check-evidence-pins.sh` 维持独立守卫、未接入 pre-ready/Makefile（DL-4）。
- 未决项：无（Round 2 Bug 3 计划表矛盾已由 Rev 5 更正并同步快照/证据）。

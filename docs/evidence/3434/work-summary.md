## Work Summary

### Build & Gate

- evidence: `docs/evidence/3434/evidence.json`
- build: 1.0.b6af05476cce
- commit: b6af05476cce3b504476ae9c2dc87d53be5a35b9
- dirty: false
- gate: not recorded (docs/evidence/3434/pre-ready-3434.json absent)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3434/R1-guard-scan.txt |
| R2 | PASS | docs/evidence/3434/R2-pin-baseline.txt |
| R3 | PASS | docs/evidence/3434/R3-drift-red-green.txt |
| R4 | PASS | docs/evidence/3434/R4-guard-selftest.txt |
| R5 | PASS | docs/evidence/3434/R5-bash-n.txt |
| R6 | PASS | docs/evidence/3434/R6-no-product-diff.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` > 0；清单留 stale 条目 → `ALLOWLIST_STALE` > 0；往 allowlist 追加 → `ALLOWLIST_GROWTH` 大于 0; observed: 把任一 runner 的 pin 改回 git log 反推 → PIN_WITH_DERIVE 计入 DERIVE_VIOLATIONS > 0；allowlist 残留已 pin 文件 → ALLOWLIST_STALE > 0；追加 allowlist 行 → ALLOWLIST_GROWTH > 0；R4 自测 F1/F3/F4 分别实测对应 VIOLATION 并以 exit 1 判红
- R2: PASS; negative: pin 与 `docs/evidence/<N>` 众数基线不符 → `BASELINE_MATCH` < 50；pin 不可解析 → `PIN_RESOLVABLE` < 50；pin 非 HEAD 祖先 → `PIN_ANCESTOR` < 50; observed: pin 与基线不符 → BASELINE_MATCH < 50（守卫 F5 夹具实测 BASELINE_MISMATCH 判红）；pin 不可解析 → PIN_RESOLVABLE < 50；pin 非 HEAD 祖先 → PIN_ANCESTOR < 50
- R3: PASS; negative: pin 取回漂移值 → `DRIFT_FOUND` < 2 且 `PIN_SUBJECT_ISSUE` < 2；断言退化为「sha 非空即通过」→ `LEGACY_SUBJECT_ISSUE` > 0；切片比较改成同一提交 → `PINNED_SLICE_FILES_3361` 变 7; observed: PIN_3361 设成 LEGACY_3361 → 该对 pin 标题不指本单，PIN_SUBJECT_ISSUE 与 DRIFT_FOUND 各减 1；3389 同理；断言退化为 sha 非空 → LEGACY_SUBJECT_ISSUE 变 2；切片比较改成同一提交 → PINNED_SLICE_FILES_3361 变 7
- R4: PASS; negative: 守卫不判未 pin 反推 → `FIXTURE_UNPINNED_RED` 不为 1；marker 失效 → `FIXTURE_MARKER_EXEMPT` 不为 1；不判 pin 与反推共存 → `FIXTURE_PIN_AND_DERIVE_RED` 不为 1；不判 stale → `FIXTURE_STALE_RED` 不为 1；不比对基线 → `FIXTURE_BASELINE_RED` 不为 1; observed: 守卫退化为恒绿（不判 UNPINNED_DERIVE / PIN_WITH_DERIVE / ALLOWLIST_STALE / BASELINE_MISMATCH）或忽略 marker → 对应 FIXTURE_* token 变 0 且 selftest exit 1 判红；F5 基线不一致时实测输出 VIOLATION:BASELINE_MISMATCH 并 exit 1
- R5: PASS; negative: 任一脚本语法残缺 → `BASH_N_FAIL` > 0；漏跑某个改动文件 → `BASH_N_TOTAL` < 54; observed: 任一被替换 runner 语法残缺或漏跑文件 → BASH_N_FAIL > 0 或 BASH_N_TOTAL < 54，runner 断言 fail 并把末行改判 RESULT: FAIL
- R6: PASS; negative: 本单夹带产品改动 → `PRODUCT_DIFF_FILES` > 0; observed: 在 backend/、frontend-pc/、frontend-mobile/、docs/spec/ 下留下任何改动 → PRODUCT_DIFF_FILES > 0 且 token 失配

### Matrix n/n

- R1 仓库级守卫：51 个 pinned runner 内零历史反推、208 条存量冻结、清单无 stale/增长 — PASS (docs/evidence/3434/R1-guard-scan.txt)
- R2 50 个 pin 与各自证据基线逐一相等，且可解析、是 HEAD 祖先 — PASS (docs/evidence/3434/R2-pin-baseline.txt)
- R3 漂移红绿算术：#3361 / #3389 的旧反推值指向别 Issue，pin 指向本 Issue；3361 修前切片文件数 7→5 — PASS (docs/evidence/3434/R3-drift-red-green.txt)
- R4 守卫可证伪：未 pin 反推 / marker 豁免 / pin+反推共存 / 清单 stale / 基线不符 五种夹具各自判红或判绿 — PASS (docs/evidence/3434/R4-guard-selftest.txt)
- R5 改动面语法自检：54 个 shell 脚本 bash -n 全通过 — PASS (docs/evidence/3434/R5-bash-n.txt)
- R6 零产品改动：本单不碰 backend / frontend-pc / frontend-mobile / docs/spec — PASS (docs/evidence/3434/R6-no-product-diff.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.b6af05476cce
- commit: b6af05476cce3b504476ae9c2dc87d53be5a35b9
- dirty: false
- plan_sha256: 204d608ef213e7a87e8292fcee05306bbe535f00b1d9a870c15eb537593e65c7
- head: b6af05476cce3b504476ae9c2dc87d53be5a35b9

### Conclusion

- 结论：50 个 evidence runner 把 fix commit 从 git 历史反推改为不可变 `FIX_COMMIT_PIN`（值取自各自 `docs/evidence/<N>/` provenance 众数；#3361 / #3389 顺带修红），并新增仓库级守卫 `scripts/check-evidence-pins.sh`、208 条 ratchet allowlist `scripts/evidence-pins-allowlist.txt`、5 个可证伪夹具自测与 `scripts/verify-3434.sh`；`scripts/verify-3433.sh` 两处历史反推仅加 `hist-derive:allow` marker 豁免。
- 证据：R1–R6 全 PASS（守卫实测 `PINNED=51` / `ALLOWLISTED=208` / `DERIVE_VIOLATIONS=0` / `ALLOWLIST_STALE=0` / `ALLOWLIST_GROWTH=0`；50/50 pin 与基线一致且可解析/为祖先；2 例漂移红绿可证；5 夹具均判红/判绿；54 个 shell 脚本 `bash -n` 全通过；零产品改动）。
- checks：applied = light-heavy.md、verification-matrix.md、plan-completeness.md、contract-check.md、external-api-check.md；WARN:CHECK_UNKNOWN_TAG status:accepted / needMore / followup:acceptance / scripts / evidence；WARN:CHECK_CAP dropped=8（import-removal.md, reachability.md, silent-error-check.md, test-and-audit-card.md, e2e-replay-assertion.md, replay-equivalence.md, migration-audit.md, multi-node-collaboration.md，均未读取）。
- 同类路径对称扫描：`git grep -lE 'git log.*(--grep=|--format=%H -- )' origin/develop -- 'scripts/verify-*.sh'` 由 259 文件降为 209（余 208 allowlist + verify-3433.sh 两处 marker 豁免，共 226 行）；新增 `scripts/verify-3434.sh` 无历史反推；未被 pin 的新 runner 由守卫 `UNPINNED_DERIVE` 拦截。
- 风险 / 未决项：剩余 208 条按计划冻结入 allowlist，清账交 #3436（单批 ≤ 15）；守卫不接入 pre-ready / Makefile（DL-12，另立单）；本单零产品改动，无产品面风险；无人工/部署侧待办。

*Model: DeepSeek V4.1 Flash 1017*

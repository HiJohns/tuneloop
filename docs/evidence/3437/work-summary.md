## Work Summary

### Build & Gate

- evidence: `docs/evidence/3437/evidence.json`
- build: 1.0.cd78c005c6cf
- commit: cd78c005c6cffbadabe54a607ec337ee0a7adfb6
- dirty: false
- gate: not recorded (docs/evidence/3437/pre-ready-3437.json absent)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3437/R1-guard-scan.txt |
| R2 | PASS | docs/evidence/3437/R2-pin-baseline.txt |
| R3 | PASS | docs/evidence/3437/R3-pin-wiring.txt |
| R4 | PASS | docs/evidence/3437/R4-bash-n.txt |
| R5 | PASS | docs/evidence/3437/R5-scope-diff.txt |
| R6 | PASS | docs/evidence/3437/R6-no-product-diff.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一 runner 恢复 `git log` 反推 → `DERIVE_VIOLATIONS` 大于 0；pin 后 allowlist 留 stale 条目 → `ALLOWLIST_STALE` 大于 0；往 allowlist 追加 → `ALLOWLIST_GROWTH` 大于 0；漏删本批路径 → `SCOPE_PATHS_ALLOWLISTED` 大于 0; observed: 负例由 r1 谓词覆盖：任一 runner 恢复 git log 反推→DERIVE_VIOLATIONS>0（实测 0 未触发）；pin 后 allowlist 留 stale 条目→ALLOWLIST_STALE>0（实测 0 未触发）；往 allowlist 追加→ALLOWLIST_GROWTH>0（实测 0 未触发）；漏删本批路径→SCOPE_PATHS_ALLOWLISTED>0（实测 0 未触发）
- R2: PASS; negative: pin 与基线不符 → `BASELINE_MATCH` 小于 16；pin 不可解析 → `PIN_RESOLVABLE` 小于 16；pin 非 HEAD 祖先 → `PIN_ANCESTOR` 小于 16；pin subject 指向别的 issue → `PIN_SUBJECT_OWN_ISSUE` 小于 16；两个 runner 同 pin → `PIN_UNIQUE` 小于 16; observed: 负例由 r2 谓词覆盖：pin 与基线不符→BASELINE_MATCH<16；pin 不可解析/非 40-hex→PIN_RESOLVABLE<16；非 HEAD 祖先→PIN_ANCESTOR<16；subject 指向别 Issue→PIN_SUBJECT_OWN_ISSUE<16；两个 runner 同 pin→PIN_UNIQUE<16；本次均未触发（全 16）
- R3: PASS; negative: 常量未消费 → `PIN_CONSUMED` 小于 16；反推未删净 → `DERIVE_LINES_IN_SCOPE` 大于 0；缺 `git rev-parse --verify` 自检 → `VERIFY_SELF_CHECK` 小于 16; observed: 负例由 r3 谓词覆盖：只加常量不消费→PIN_CONSUMED<16；漏删反推行→DERIVE_LINES_IN_SCOPE>0；漏写 rev-parse --verify 自检→VERIFY_SELF_CHECK<16；本次均未触发
- R4: PASS; negative: 任一脚本语法残缺 → `BASH_N_FAIL` 大于 0；漏跑改动文件 → `BASH_N_TOTAL` 小于 17; observed: 负例由 r4 谓词覆盖：任一脚本语法残缺→BASH_N_FAIL>0；漏跑改动文件→BASH_N_TOTAL<17；本次均未触发（0）
- R5: PASS; negative: 改了清单外第 17 个 runner → `OUT_OF_SCOPE_RUNNERS_CHANGED` 大于 0；allowlist 未改 → `ALLOWLIST_CHANGED` 等于 0；少改本批某个 runner → `SCOPE_RUNNERS_CHANGED` 小于 16; observed: 负例由 r5 谓词覆盖：清单外第 17 个 runner 被改→OUT_OF_SCOPE_RUNNERS_CHANGED>0；未改 allowlist→ALLOWLIST_CHANGED=0；少改本批 runner→SCOPE_RUNNERS_CHANGED<16；本次均未触发
- R6: PASS; negative: 本单夹带产品改动 → `PRODUCT_DIFF_FILES` 大于 0; observed: 负例由 r6 谓词覆盖：产品路径（backend/frontend-pc/frontend-mobile/docs/spec）有任何改动→PRODUCT_DIFF_FILES>0；本次未触发（0）

### Matrix n/n

- R1 原批 15 条路径已退出 ratchet 清单、verify-3481.sh 已 pin、守卫整体绿：ALLOWLISTED 由 208 降为 193、头注同步、无 stale/增长/未 pin 反推 — PASS (docs/evidence/3437/R1-guard-scan.txt)
- R2 16 个 pin 各自等于其证据基线（14 provenance 众数 + 2 证据显式行），可解析、是 HEAD 祖先、subject 指向各自 issue、互不相同 — PASS (docs/evidence/3437/R2-pin-baseline.txt)
- R3 16 个文件的反推已删除、pin 常量被实际消费、四段式自检存在（反推行清零） — PASS (docs/evidence/3437/R3-pin-wiring.txt)
- R4 改动面语法自检：16 个 runner + 本单新 runner bash -n 全通过 — PASS (docs/evidence/3437/R4-bash-n.txt)
- R5 范围守恒：只改本批 16 个 runner（+ 本单新 runner），不改其它 runner；allowlist 改 1 个文件 — PASS (docs/evidence/3437/R5-scope-diff.txt)
- R6 零产品改动：本单不碰 backend / frontend-pc / frontend-mobile / docs/spec — PASS (docs/evidence/3437/R6-no-product-diff.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.cd78c005c6cf
- commit: cd78c005c6cffbadabe54a607ec337ee0a7adfb6
- dirty: false
- plan_sha256: 0a193be62d9e10df8e3ceaa6006861e583f7cc5441a2ea10c7a67f0982b242a9
- head: cd78c005c6cffbadabe54a607ec337ee0a7adfb6

### Conclusion

- 结论：本批 16 个 evidence runner 已全部替换为不可变 pin 常量，allowlist 由 208 降至 193，`check-evidence-pins.sh` 返回 `RESULT: PASS`；6/6 矩阵行 PASS。
- 风险：本批零产品代码改动；历史 runner 的业务 token 未重跑（DL-4，由 Gate-Board #2450 与各 Issue 原有证据承担）。
- 未决项：无。

## Work Summary

### Build & Gate

- evidence: `docs/evidence/3481/evidence.json`
- build: 1.0.d7a55d3b8473
- commit: d7a55d3b84731c41c2467b385eb5d65fe31b7052
- dirty: false
- gate: PASS (pre-ready-3481.json @ 20261214-191348)
- evidence rows: 6/6 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3481/R1-tier-priority.txt |
| R2 | PASS | docs/evidence/3481/R2-tie-determinism.txt |
| R3 | PASS | docs/evidence/3481/R3-shadowing-failclosed.txt |
| R4 | PASS | docs/evidence/3481/R4-regression.txt |
| R5 | PASS | docs/evidence/3481/R5-docs.txt |
| R6 | PASS | docs/evidence/3481/R6-mutation.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 按 `version DESC` 选 `all` v2 → 档位模板不被选中（两 token 失配）; observed: negative did not occur (version DESC mutation is exercised by R6)
- R2: PASS; negative: 平局按 DB 返回顺序 → 反序插入或重复调用返回 `all`（对应 token 失配）; observed: negative did not occur (both insertion orders and 10 repeats chose tier v1)
- R3: PASS; negative: 最高版本不适用时不回退 → 仍返回 `not_required`（回退 token 失配）；DB 错误被吞 → fail-closed token 失配; observed: negative did not occur (fallback returned, all-inapplicable returned not_required, DB error returned non-nil)
- R4: PASS; negative: 编译失败或 #3428 既有定向用例失败 → 编译/回归 token 失配且末行 `RESULT: FAIL`; observed: negative did not occur (go build ./... and TestAgreement3428 all passed)
- R5: PASS; negative: 文档缺新选择顺序或缺不遮蔽规则 → 对应文档 token 失配; observed: negative did not occur (api.md contains selection order and shadow rule)
- R6: PASS; negative: 注错后 R1 用例仍绿（红侧 token 失配）；恢复 sha256 不一致（恢复 token 失配）; observed: mutation made R1 fail (R6_RED=1); restore sha256 matched and R1 passed (R6_GREEN=1)

### Matrix n/n

- R1 档位优先：tier v1 + all v2 同时启用时选档位模板 — PASS (docs/evidence/3481/R1-tier-priority.txt)
- R2 同版本平局确定：tier v1 与 all v1 并存，双向插入 + 重复调用恒选 tier — PASS (docs/evidence/3481/R2-tie-determinism.txt)
- R3 不适用候选不遮蔽 + 无适用返回 not_required + DB 错误 fail-closed — PASS (docs/evidence/3481/R3-shadowing-failclosed.txt)
- R4 编译与 #3428 既有定向用例回归 — PASS (docs/evidence/3481/R4-regression.txt)
- R5 文档契约：api.md §6.18 登记确定性选择顺序与不遮蔽规则 — PASS (docs/evidence/3481/R5-docs.txt)
- R6 断言可证伪：单点翻转档位优先比较器 → R1 用例必红；恢复必绿 — PASS (docs/evidence/3481/R6-mutation.txt)
- total: 6/6 rows PASS

### Provenance

- build: 1.0.d7a55d3b8473
- commit: d7a55d3b84731c41c2467b385eb5d65fe31b7052
- dirty: false
- plan_sha256: 33e1b126bc0f77582c8e10b0e6763e1acb11ed71a0a85365e2e2059a366efe17
- head: c7a30ca9987fdd6e7c58afbe072a6b5b7bc658e7

### 契约三向核对

- Plan/API：Accepted Plan D1/D5 的确定性选择顺序与 `docs/spec/api/api.md` §6.18 共享判定 bullet 一致；无 HTTP 端点、请求/响应字段或业务码变化。
- docs：`docs/spec/api/api.md` §6.18 已登记「档位模板优先于 `all`」「`enabled_at DESC（NULL 最后）`」「`version DESC`」「不遮蔽仍适用的候选」，R5 静态断言通过。
- handler/frontend：`backend/handlers/agreement.go` 的 `AgreementRequirementFor` / `selectAgreementTemplate` 按 D1 实现，`#3427`/`#3429` 继续复用共享判定；前端无改动（Out of Scope）。

### Conclusion

结论：AgreementRequirementFor 已改为候选集一次取回 → 按 agreementAppliesToOrder 过滤不适用候选 → Go 侧确定性排序（档位优先 → enabled_at DESC NULL 最后 → version DESC → id ASC），签名与 fail-closed 错误语义不变；docs/spec/api/api.md §6.18 同步登记口径；R1–R6 证据 6/6 PASS，pre-ready gate RESULT: PASS。

风险：R1–R3 为 PG 测试库直调生产函数的定向用例；R6 为档位优先比较器的单点注错红绿，其余分支由正向断言覆盖；无 API/migration/前端改动。完整 gate 需在本机一次性测试库（POSTGRES_PORT=15433）下运行，并因 trunk 既有 panic 导致的分片执行集差异使用 GATE_HANDLERS_SHARDS=1 以保证 HEAD 与 origin/develop 基线失败集可比。

未决项：无（#3427/#3429 继续复用共享判定，不在本单修改）。

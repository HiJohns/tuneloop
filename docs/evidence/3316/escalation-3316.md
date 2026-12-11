## Plan Gap：R4 的 negative 写法让 P3 与 P12 无法同时通过

root_cause: plan_gap
plan_delta: 把 R4 负例里的裸文件后缀 token 改成可解析的路径形式（保留语义），共 **2 处**：①`## G0 Golden Acceptance` 的 R4 行（`docs/evidence/3316/plan.md:85`）「误改任一 `.go`（哪怕只加注释）」→「误改任一 `backend/**/*.go`（哪怕只加注释）」；②`## Evidence Contract` 的 R4 行（`docs/evidence/3316/plan.md:115`）「误改 `.go` → `R4_GO_FILES_CHANGED` 非 `0`」→「误改 `backend/**/*.go` → `R4_GO_FILES_CHANGED` 非 `0`」。其余行、断言、期望值（`R4_GO_FILES_CHANGED=0`）均不变。

### 现象（同一棵树、同一份 evidence，两次 gate 结果互斥）

`pre-ready-check.sh` 的 P3 与 P12 对同一条 token 给出相反要求：

| 轮次 | evidence.json 的 R4 `negative` 文本 | P3 | P12 |
|---|---|---|---|
| A | 计划原文「误改 `.go` → …」 | **FAIL** `evidence paths do not exist: .go` | PASS |
| B | 「误改 `backend/**/*.go` → …」 | PASS | **FAIL** `R4: negative does not match the plan contract` |

- P3（`pre-ready-check.sh:606-655`）把 Work Summary 里所有反引号 token 当作**仓库路径**做存在性校验；`.go` 命中 `*.*` 分支后 `[ -e .go ]` 必然失败。
- P12 要求 evidence.json 的 `negative` 与 Accepted Plan 合同**逐字一致**。
- 结论：计划里出现「裸 `.go`」这种反引号 token 时，两检查互锁；必须改计划文本（Developer 无权改），故按计划缺口升级。

### 已完成的实现与证据（分支 `issue-3316`，已 push）

- `aa0fb3f18` feat(issue-3316)：`AGENTS.md` 测试夹具契约段 + `scripts/check-test-fixtures.sh`（三条判据 + `--root`/`--list` + 7 条 grandfather）+ `scripts/verify-3316.sh`。
- `9e8323d62` / `ec0093fee` docs(evidence)：4 行证据在 fix commit 上重新生成（逐行 `RESULT: PASS`）、`evidence.json`、claim-base 移出索引（运行时产物，其它 Issue 亦不入库）。
- 证据行实测：R1 红态 exit 1 / `VIOLATIONS=3`（CONN/DDL/TRUNCATE 各 1）、allow 标记放行、改写后绿态 exit 0；R2 真实树 418 个测试文件、`GRANDFATHER=7`、`VIOLATIONS=0`；R3 契约 6 项特征全中；R4 `R4_GO_FILES_CHANGED=0`、`R4_COMPILE_EXIT=0`。

### 本轮 gate 结果（供对照）

最新一轮（evidence 回填计划原文后）：

```
P1 PASS  P2 PASS  P3 FAIL (evidence paths do not exist: .go)  P4 PASS
P12 PASS P14 PASS P17 PASS P19 PASS P21 PASS P6 PASS  P11 PASS  P13 PASS
P5 N/A   skipped: static checks failed (static checks run first)
RESULT: FAIL
```

### 建议的 Rev 2 变更（最小）

1. `## G0 Golden Acceptance` R4 行：`误改任一 \`.go\`` → `误改任一 \`backend/**/*.go\``；
2. `## Evidence Contract` R4 行 negative：`误改 \`.go\`` → `误改 \`backend/**/*.go\``；
3. 无需改动其它矩阵行/断言/期望值，也无需改 Files。

Rev 2 发布后 `/work` 只需：把 evidence.json 的 R4 `negative` 回填为新文本 → 重渲染 Work Summary → 重跑 pre-ready（P3 与 P12 同时满足）。

*Model: opencode-go/deepseek-v4.1-flash*

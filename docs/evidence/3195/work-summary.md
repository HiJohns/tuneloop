## Work Summary

### Build & Gate

- evidence: `docs/evidence/3195/evidence.json`
- build: 1.0.00a79cc126a7
- commit: 00a79cc126a79ca90b81dfb550931c47d610f0e1
- dirty: false
- gate: not recorded (docs/evidence/3195/pre-ready-3195.json absent)
- evidence rows: 7/7 PASS

### Evidence Contract

| ID | Status | Artifacts |
|----|--------|-----------|
| R1 | PASS | docs/evidence/3195/R1-fresh-clone-prepare.txt |
| R2 | PASS | docs/evidence/3195/R2-fresh-clone-pristine.txt |
| R3 | PASS | docs/evidence/3195/R3-worktree-status.txt |
| R4 | PASS | docs/evidence/3195/R4-readd-resistance.txt |
| R5 | PASS | docs/evidence/3195/R5-symlink-drift.txt |
| R6 | PASS | docs/evidence/3195/R6-multitodo-removed.txt |
| R7 | PASS | docs/evidence/3195/R7-docs.txt |

### G0 Golden Acceptance

- R1: PASS; negative: 任一目标软链缺失或指向非 $HOME/.config/opencode/，或 clone 内出现 M/?? → FAIL; observed: negative did not occur (see tokens)
- R2: PASS; negative: 未跑 prepare 的 clone 出现 ?? 噪声，或脚本仍在索引中 → FAIL; observed: negative did not occur (see tokens)
- R3: PASS; negative: HEAD 仍跟踪 12 个 prepare 软链，或 allowlist 之外多出 tracked 软链 → FAIL; observed: negative did not occur (see tokens)
- R4: PASS; negative: git add -A 输出中列出目标路径，或任一显式 git add 返回 0 → FAIL; observed: negative did not occur (see tokens)
- R5: PASS; negative: 出现未跟踪且未忽略的软链，或负例夹具未被检出（判据失效）→ FAIL; observed: negative did not occur (see tokens)
- R6: PASS; negative: 索引仍含 scripts/multitodo.py，仓库内仍有引用，或合成夹具未被检出 → FAIL; observed: negative did not occur (see tokens)
- R7: PASS; negative: 新克隆引导只给仓库相对路径，AGENTS 未登记运行时软链规则，或引导命令模式无法命中合成样例 → FAIL; observed: negative did not occur (see tokens)

### Matrix n/n

- R1 全新 clone + prepare.sh 重建全部 11 项软链 — PASS (docs/evidence/3195/R1-fresh-clone-prepare.txt)
- R2 全新 clone（**未跑** prepare）状态干净，且相对路径脚本确实缺失 — PASS (docs/evidence/3195/R2-fresh-clone-pristine.txt)
- R3 修复后主工作树：目标路径零噪声、索引只剩 2 个软链 — PASS (docs/evidence/3195/R3-worktree-status.txt)
- R4 忽略生效：git add -A / 显式 git add 都不能把软链重新入索引（**计数只针对 29 条目标路径**） — PASS (docs/evidence/3195/R4-readd-resistance.txt)
- R5 漂移不变量 + 负例夹具 — PASS (docs/evidence/3195/R5-symlink-drift.txt)
- R6 scripts/multitodo.py 彻底移除且无残留引用 / 不由 prepare 重建（**grep 排除 runner 自身**） — PASS (docs/evidence/3195/R6-multitodo-removed.txt)
- R7 文档引导与提交纪律（README + AGENTS 核心文档同步；**引导命令模式**判定） — PASS (docs/evidence/3195/R7-docs.txt)
- total: 7/7 rows PASS

### Provenance

- build: 1.0.00a79cc126a7
- commit: 00a79cc126a79ca90b81dfb550931c47d610f0e1
- dirty: false
- plan_sha256: f53a51a7ccfbe68f7a84eca3b76654c2b94cb0302b40985ec185d43379f3de77
- head: 00a79cc126a79ca90b81dfb550931c47d610f0e1

### Conclusion

- **审计修复（Round 1 / D3）**：`scripts/verify-3195.sh` 新增 fail-closed 前置守卫 `precondition_symlinks`，每个子命令（r1–r7）执行前先校验 D1 的 12 项（11 条 untrack + `scripts/multitodo.py`）在「首个 `fix(issue-3195)` 提交的父提交」处均为模式 `120000`；任一不满足即打印 `PRECONDITION_NOT_SYMLINK:<path> (ref=… mode=…)`、写入 `RESULT: FAIL` 并 `exit 1`，不再产出 PASS 外观的 artifact。ref 可由 `VERIFY_PRECONDITION_REF` 覆盖（仅用于红绿夹具），默认自动推导、不硬编码 commit。
- **D3 红绿实证**：夹具 clone @ `34bcf066e`，把 `prompts/instructions.md` 换成普通文件并提交 → `VERIFY_PRECONDITION_REF=HEAD bash scripts/verify-3195.sh r3` → `PRECONDITION_NOT_SYMLINK:prompts/instructions.md (ref=HEAD mode=100644)`，artifact 末行 `RESULT: FAIL`，exit 1；回到默认 ref（`8520d6d79`，12 项全 `120000`）→ r1–r7 全部 `RESULT: PASS`。
- **证据按本轮 HEAD 重生成**：`build=1.0.00a79cc126a7`、`commit=00a79cc126a7`、`dirty=false`（HEAD 为分支上已有的 `develop` 合并提交 `00a79cc12`，不影响本单改动面）；矩阵/合同/期望值（7 行 / 26 token）与冻结合同逐字一致，未新增行、文件或改口径。
- **风险与未决项不变**：跨仓 `opencode#402` 未修复前矩阵行键保持 plain；`ken-localize` 钩子退役（B 阶段）待合并后由本机处理；`backend/uploads_prerelease` 与 `docs/topics/iam/iam.md` 按 D8 保持原状。

*Model: opencode-go/deepseek-v4.1-flash*

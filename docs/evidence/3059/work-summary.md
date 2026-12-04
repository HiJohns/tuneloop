## Work Summary — #3059（`backend/handlers/public.go` 两处排序注释回到 #3056 D1/D2 口径，注释-only）

**Accepted Plan**: Rev 2（comment id `IC_kwDORm6ATM8AAAABuhVMbg`，`plan_sha256=63a748e33d6252e4462379ac01d24e0f0f6415c5a92d2b410d053d2d0254100d`）
**Branch**: `issue-3059`（base `origin/develop` `13a2fb3`）

### 修改内容

| 变更点 | 文件 | 内容 |
|---|---|---|
| B1 | `backend/handlers/public.go`（第 101 行） | 展示价/排序价注释改为「十进制 half-up 保留 2 位（PG `ROUND(numeric, 2)` 语义），与前端 `frontend-mobile/src/utils/pricing.js` 的 roundYuanHalfUpTwo 同口径；禁止按双精度缩放/舍入」——删去「对齐前端 Number(raw.toFixed(2))」这一把双精度 `toFixed` 当权威的旧依据 |
| B2 | `backend/handlers/public.go`（第 126 行） | 稳定序注释改为「`(sn, id)` 两列元组，`sn` 为 NULL/空串时按**空字符串**参与比较，与 `frontend-mobile/src/utils/homeSort.js` 的 stableTuple 一致；禁止「sn+id」拼接」——删去已删除的 `stableKey` 拼接键与历史弯引号 `”` |
| B3 | `scripts/verify-3059.sh`（新增） | 单一入口 `all`；`source scripts/verify-lib.sh`，首行 provenance、token 经 `verify_lib_emit`、末行 `verify_lib_finish 3059` 自动对账；按 Rev 2 扩到 14 token（新增 `CURLY_QUOTE_REFS` / `BASE_CURLY_QUOTE_REFS` 守卫 gofmt 归一化残留）；`BASE="${BASE_REF:-$(git merge-base origin/develop HEAD)}"`（D7） |
| B4 | `docs/evidence/3059/` | plan.md（Rev 2 快照）、R1-verification.txt、evidence.json、work-summary.md、changed-files.txt、pre-ready-3059.json |

**非注释行零改动**：两侧非注释行 sha256 均为 `9223bc636efe1a06de7a483ec42841dc1235a9786a79aad08f8307c7dd54ba09`（`NONCOMMENT_IDENTICAL=1`），SQL 表达式（`ROUND(..., 2)`）与排序表达式（`COALESCE(sn, '') ASC, id ASC`）逐字未动。

### Commits

- fix commit: `dc4a0bb991424b55b26567904e4dcee33e7d6a7d`（`dc4a0bb`）
- evidence commit: 见同批次 `docs(evidence): issue-3059` 提交

### 验证层级

- **行级**：`bash scripts/verify-3059.sh all`（静态段 + 结构段 + 编译段），14 token 全绿、`RESULT: PASS`。
- **受影响的编译级检查**：`cd backend && go build ./...`（`BUILD_EXIT=0`）与 `cd backend && go test ./handlers -run '^$' -count=1`（`HANDLERS_COMPILE_EXIT=0`，包编译冒烟，`ok tuneloop-backend/handlers [no tests to run]`）；`gofmt -l backend/handlers/public.go` 无输出（`GOFMT_CLEAN=1`）。
- **Gate Scope: local**（D6）——本单不跑全量 `go test ./...`，由 Gate-Board #2450 波次承担；本次未运行前端 / weapp 构建（D6 / Out of Scope）。

### 红绿实证（注释缺陷可判别）

| 检测式 | 修前（`13a2fb3` blob） | 修后（`dc4a0bb`） |
|---|---|---|
| `grep -cE 'toFixed'` | 1 | 0（`TOFIX_REFS=0`） |
| `grep -cE 'stableKey'` | 1 | 0（`STABLEKEY_REFS=0`） |
| `grep -cP '[\x{201C}\x{201D}]'`（弯引号行数） | 1 | 0（`CURLY_QUOTE_REFS=0`） |
| 同一行含 `roundYuanHalfUpTwo` 且含 `ROUND(numeric, 2)` | 0 | 1（`HALFUP_AUTHORITY=1`） |
| 同一行含 `(sn, id)` 且含 `stableTuple` | 0 | 1（`TUPLE_AUTHORITY=1`） |
| 新增注释行数 `git diff -U0` | — | 2（`COMMENT_LINES_CHANGED=2`） |

`BASE_TOFIX_REFS=1` / `BASE_STABLEKEY_REFS=1` / `BASE_CURLY_QUOTE_REFS=1` / `BASE_AUTHORITY_HITS=0` 由脚本用同一检测式对修前 blob 计算，自证断言能区分修前/修后。

**负例实测**（工作树逐条注入后还原，还原后 `git status --porcelain --untracked-files=no` 为空）：

1. 未改注释（修前 blob）→ `toFixed`/`stableKey`/弯引号各 1 命中、权威名 0 命中 → 五条静态断言全红。
2. 动 SQL（`END, 2)` → `END, 3)`）→ 非注释行 sha256 变为 `cf935b3f…` → `NONCOMMENT_IDENTICAL=0` 判红。
3. 注释里追加 `toFixed`/`stableKey` 字面 → `TOFIX_REFS=1`、`STABLEKEY_REFS=1` 判红。
4. B2 措辞改回 ASCII 空串字面 → `gofmt -l` 命中该文件（`GOFMT_CLEAN=0`），且 `gofmt` 输出把 `''` 归一化为弯引号 `”`（`CURLY_QUOTE_REFS=1`）——正是 Rev 2 记录的历史缺陷形态。
5. 只回退 B1 一行 → `git diff -U0` 新增注释行数 = 1 → `COMMENT_LINES_CHANGED≠2` 判红。

### Accepted Plan 对照（4/4 完成）

1. B1 单行替换（`backend/handlers/public.go` 第 101 行）→ 完成，`TOFIX_REFS=0` + `HALFUP_AUTHORITY=1` + `BASE_TOFIX_REFS=1`。
2. B2 单行替换（`backend/handlers/public.go` 第 126 行，Rev 2 措辞，无 ASCII 引号）→ 完成，`STABLEKEY_REFS=0` + `TUPLE_AUTHORITY=1` + `CURLY_QUOTE_REFS=0` + `BASE_STABLEKEY_REFS=1` + `BASE_CURLY_QUOTE_REFS=1`。
3. B3 `scripts/verify-3059.sh`（14 token、`verify-lib` 约定、`BASE_REF` 可覆盖、重命令经 host 锁 wrapper scripts/heavy-run.sh、无本地全量痕迹）→ 完成。
4. B4 证据与总结（plan/R1/evidence.json/work-summary/changed-files/pre-ready 报告）→ 完成。

### 矩阵 n/n

| 矩阵行 | 状态 | 证据 |
|---|---|---|
| B1+B2 两处注释回到 D1/D2 口径（旧标识符 0 命中、权威名 1 命中、弯引号 0 命中） | PASS | `docs/evidence/3059/R1-verification.txt` 静态段（`TOFIX_REFS=0`、`STABLEKEY_REFS=0`、`CURLY_QUOTE_REFS=0`、`HALFUP_AUTHORITY=1`、`TUPLE_AUTHORITY=1`、`COMMENT_LINES_CHANGED=2`、`BASE_*` 四项） |
| B3 非注释行逐字不变 + 编译/包编译冒烟 + gofmt 干净（注释-only 的运行时侧证据） | PASS | `docs/evidence/3059/R1-verification.txt` 编译段（`NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1`） |

### G0 Golden Acceptance

| 矩阵行 | artifact | assertions（可重放） | 负例（已实测） |
|---|---|---|---|
| R1 静态段 | `docs/evidence/3059/R1-verification.txt` | 首行 provenance（`# build=1.0.dc4a0bb99142 # commit=dc4a0bb991424b55b26567904e4dcee33e7d6a7d # dirty=false`）；14 token 全为期望值；`VERIFY_HIT=14`/`VERIFY_MISS=0`/`VERIFY_MISMATCH=0`；末行 `RESULT: PASS` | 修前 blob → 五项静态断言判红；注释写 `toFixed`/`stableKey` → `*_REFS=1`；写回 ASCII `''` → `CURLY_QUOTE_REFS=1` + `GOFMT_CLEAN=0`；只改一处 → `COMMENT_LINES_CHANGED=1` |
| R1 编译段 | 同上 | `NONCOMMENT_IDENTICAL=1`、`BUILD_EXIT=0`、`HANDLERS_COMPILE_EXIT=0`、`GOFMT_CLEAN=1` | 动 SQL → `NONCOMMENT_IDENTICAL=0`；包被改坏 → `HANDLERS_COMPILE_EXIT≠0`；注释破坏格式 → `GOFMT_CLEAN=0` |

### Evidence Contract

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | `docs/evidence/3059/R1-verification.txt`（明细见 `docs/evidence/3059/evidence.json`，`pass=true`、`exit=0`、`dirty=false`、`commit` = fix commit `dc4a0bb…`） |

### 依赖顺序 / 验收规则

- `## Dependencies` = 无；计划 §0 的基线前提（#3056 已合入 `origin/develop` `6ed541451`）已满足：本分支 base 为 `13a2fb3`（#3056 之后）。
- 本单未修改任何验收工具/规则（未改 pre-ready-check.sh、`scripts/contract-tokens.sh`、`scripts/verify-lib.sh` 等；新增的 `scripts/verify-3059.sh` 只消费已锁定规则）。
- 计划偏差一次已按流程处理：Rev 1 的 B2 措辞与 `GOFMT_CLEAN=1` 互斥，按 `root_cause: plan_gap` 走 `scripts/escalation_router.sh` 转 `accepted + needMore`，Architect 出 Rev 2（D9）后本单按 Rev 2 落地，未自行扩面。

### 证据真实性 / 持久化

- Artifact 由 fix commit `dc4a0bb` 的干净工作树直接生成（`dirty=false`），非手工编辑；token 取值全部由脚本实测（`grep`/`git diff`/`sha256sum`/`go build`/`go test`/`gofmt`），未手填。
- 原始日志只写 tmp/（tmp/neg3059/ 负例注入与还原），关键输出已内联到本 Summary 与 artifact；tmp/ 不作为唯一证据。
- 环境说明：handlers 包 `TestMain` 需要 host-local（已 gitignore）的 `backend/.env`（`POSTGRES_USER=tuneloop_user`，与共享测试模板库属主一致），这是本机 dev 环境既有状态，未入库、未改动共享测试库结构。

### 人工 / 部署侧

无。本单为注释-only 改动，无迁移、无端点、无部署动作。

### Pre-ready gate

RESULT: PASS（pre-ready-check.sh，报告：docs/evidence/3059/pre-ready-3059.json，plan_sha256=63a748e33d6252e4462379ac01d24e0f0f6415c5a92d2b410d053d2d0254100d）

```
P1 PASS | P2 PASS (2/2 matrix rows) | P3 PASS | P4 PASS (1 affected command: bash scripts/verify-3059.sh all)
P6 PASS | P11 PASS (isolated worktree) | P12 PASS (1 contract row, durable artifact)
P13 PASS (fix + evidence on origin/issue-3059) | P14 PASS | P17 PASS | P18 PASS | P19 PASS | P20 PASS
P5 PASS (covered by gate wave board #2450, local scope)
REPORT: docs/evidence/3059/pre-ready-3059.json
RESULT: PASS
```

### Remote

remote: origin/issue-3059@40cc9861bfa11c6a3b7919ab5012eed72022a081; fix=dc4a0bb991424b55b26567904e4dcee33e7d6a7d pushed=yes; evidence=40cc9861bfa11c6a3b7919ab5012eed72022a081 pushed=yes

*Model: DeepSeek V4.1 Flash 1017*

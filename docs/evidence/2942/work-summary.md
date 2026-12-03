## Work Summary — #2942 类级闸补第三形态："message": "<CJK 前缀>" + err.Error() 拼接

### 修改内容与涉及文件

| 层 | 文件 | 变更 |
|----|------|------|
| 闸门 | `scripts/scan-ascii-messages.sh` | extract_value 新增「首段字面量」分支：字面量含 CJK 且紧跟 `+` → 以字面量起点继续既有分隔符感知状态机（风险判定复用既有风险判定正则）；CONCAT_EXEMPT_RE 豁免 `"<中文前缀>" + iamErrorMessage(err)`（#2243 决议）；--self-test 追加 7 个夹具/断言（既有 10 token 语义不变）；头注释登记第三形态口径、豁免与盲区 1–5 |
| 文案 | `backend/handlers/banner.go`、`backend/handlers/mall_image.go`、`backend/handlers/appeal.go`、`backend/handlers/guarantor.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go` | 17 行中的 13 行：message 换 D5 锁定中文 + 补 D10 锁定前缀的 log.Printf（ownership.go / guarantor.go 新增 log import） |
| 文案 | `backend/handlers/face_verify.go`、`backend/handlers/repair_service.go`、`backend/handlers/user_settlement.go` | 4 行：日志已存在，仅换文案（不重复加日志） |
| 文档 | `docs/spec/api/api.md` §1.3 | 表达式形态枚举补 "message": "<CJK 前缀>" + err.Error()（#2942），注明 ASCII 前缀拼接仍由字面量基线冻结、不重复计入表达式基线 |

**Commit**：fix `b819ee466f45909eeb05b9c61d9ba050e17f9631`（短码 b819ee466）。

### 开工基线复核（Rev 3 §1，全部符合）

| 复核项 | 期望 | 实测 |
|--------|------|------|
| 拼接行总数（handlers + middleware，排除 _test.go） | 26 | 26 |
| 逐文件分布 | appeal 3 / banner 2 / face_verify 2 / gift_policies 1 / guarantor 4 / mall_image 2 / ownership 1 / renewal 1 / repair_service 1 / user_rental 6 / user_settlement 1 / user_staff 2 | 逐字一致 |
| .Error() 风险行 | 17 行 / 15 键 / 9 文件 | 一致（R3 回放 `NEW_EXPR=15`） |
| 表达式基线行数 | 25 | 25 |
| 基线文件改动 | 无 | `git diff --stat docs/ops/` 为空 |

### 验证层级（Issue #70 / #2651）

- 本单层（已执行）：--self-test（18 token 全绿）、--check（`NEW=0 NEW_ASCII=0 NEW_EXPR=0 PARSE_ERROR=0`，exit 0）、修前树回放（`NEW_EXPR=15`，覆盖 9 文件）、`go build ./...`、编译冒烟 `go test ./handlers -run '^$'`、9 文件 `gofmt -l` 空。
- 批次层（不在本单执行）：后端全量测试由门禁波次看板 #2450 承担（Gate Scope: local）。

### Remote

remote: origin/issue-2942@<evidence-sha>; fix=b819ee466f45909eeb05b9c61d9ba050e17f9631 pushed=yes; evidence=<evidence-sha> pushed=yes

### 红绿实证

- 修前树回放（`ASCII_SCAN_ROOT=tmp/2942-prefix`，base 3a06c5c34）：`NEW_EXPR=15`，明细覆盖 banner / mall_image / appeal / face_verify / guarantor / ownership / renewal / repair_service / user_settlement 共 9 个文件，`NEW_ASCII=0`、`PARSE_ERROR=0`。
- 修后（HEAD）：--check 三项计数归零、exit 0；--self-test 的 `SELF_TEST_CONCAT_REAL_RED=1`（真实历史样本逐字取自 banner.go 修复前）与 `SELF_TEST_CONCAT_*_CLEAN=0` 构成第三形态的红/绿对照。
- 产物：`docs/evidence/2942/R1-self-test.txt`、`docs/evidence/2942/R3-real-sample-red.txt`、`docs/evidence/2942/R2-check.txt`。

### Accepted Plan 对照（逐条）

| 计划项 | 状态 |
|--------|------|
| C1 extract_value 第三形态 + CONCAT_EXEMPT_RE + 头注释 | 完成 |
| C2 / C2a–C2i 17 行文案 + 13 处新日志（9 文件，D5/D10 逐字） | 完成 |
| C4 --self-test 7 个新夹具/断言（既有 10 token 不变） | 完成 |
| C5 api.md §1.3 口径 | 完成 |
| §3 语义变更 F1–F10（F5 翻转，其余保持；F9 不改码、F10 保留 fail_reason） | 完成 |
| Files 清单 | 全部落地（11 个实现/文档 + 8 份证据 + plan.md + work-summary.md + changed-files.txt） |

### Evidence Contract

| 行 | 结论 | 产物 |
|----|------|------|
| R1 | PASS（18 token 全为期望值，`SELFTEST_EXIT=0`） | `docs/evidence/2942/R1-self-test.txt` |
| R2 | PASS（`NEW=0` / `NEW_ASCII=0` / `NEW_EXPR=0` / `PARSE_ERROR=0`，exit 0） | `docs/evidence/2942/R2-check.txt` |
| R3 | PASS（`NEW_EXPR=15`，覆盖 9 文件，`NEW_ASCII=0`、`PARSE_ERROR=0`） | `docs/evidence/2942/R3-real-sample-red.txt` |
| R4 | PASS（命中 1 行，含 `#2942` / 拼接 / + err.Error() / 原始错误只进日志） | `docs/evidence/2942/R4-doc.txt` |
| R5 | PASS（`2/2/3/4/1/1` = 13，gofmt 段为空） | `docs/evidence/2942/R5-log.txt` |
| R6 | PASS（`2/2/3/2/4/1/1/1/1` = 17，措辞与 D5 逐字一致） | `docs/evidence/2942/R6-copy.txt` |
| R7 | PASS（`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`） | `docs/evidence/2942/R7-build.txt` |
| R8 | PASS（`RESULT: PASS`，fail=0） | `docs/evidence/2942/pre-ready-2942.json` |

汇总：`docs/evidence/2942/evidence.json`（build 含 fix 短码 b819ee466、commit 为 fix 提交、dirty=false）。

### G0 Golden Acceptance

| 行 | artifact | 可执行断言 | 负例（必须失败） |
|----|----------|-----------|------------------|
| R1 | `docs/evidence/2942/R1-self-test.txt` | 首行 provenance；18 token 逐条相等 | 真实历史样本未判红 / 既有 token 被放宽 |
| R2 | `docs/evidence/2942/R2-check.txt` | 首行 provenance；四项计数为 0 且 exit 0 | 任一计数非 0（靠刷基线变绿） |
| R3 | `docs/evidence/2942/R3-real-sample-red.txt` | 首行 provenance；`NEW_EXPR=15` + 9 文件明细 | `NEW_EXPR=0` 或明细缺文件 |
| R4 | `docs/evidence/2942/R4-doc.txt` | 首行 provenance；四要素齐全 | 缺拼接形态或丢失「原始错误只进日志」 |
| R5 | `docs/evidence/2942/R5-log.txt` | 首行 provenance；`2/2/3/4/1/1`；gofmt 空 | 漏日志 / 前缀漂移 / 图案未转义（计数全 0） |
| R6 | `docs/evidence/2942/R6-copy.txt` | 首行 provenance；`2/2/3/2/4/1/1/1/1` | 措辞漂移、漏改、保留冒号拼接 |
| R7 | `docs/evidence/2942/R7-build.txt` | 首行 provenance；两个 EXIT token 为 0 | 编译失败（尤其漏 log import） |
| R8 | `docs/evidence/2942/pre-ready-2942.json` | summary.result=PASS、fail=0 | 任一 P FAIL |

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | 本单不改任何端点/字段契约；`docs/spec/api/api.md` §1.3 只补「表达式形态」枚举（拼接 + #2942 + ASCII 前缀不双计），与计划 §12 Core Update 逐字一致 | 一致（R4 文档 token） |
| docs ↔ handler | 9 个 handler 的 `message` 改为 D5 锁定中文、原始错误只进 D10 前缀日志；HTTP 状态与业务 `code` 零改动（500/50000、500/50001、500/50003、502/50200、200/20000 全部保持） | 一致（R5/R6 计数 + F9） |
| handler ↔ 前端 | 前端零改动；PC/mobile 的 L2 `human_message` 直接透传新中文（含 CJK），不再触发「中文前缀 + ASCII 尾串」降级 | 契约不变（零前端 diff） |

### Dependency Order / 验收规则

- Dependencies：无前置层缺位；未修改任何验收工具语义（风险判定正则 / EXEMPT_RE / --update-baseline 均未改动）。
- 基线文件 `docs/ops/ascii-message-baseline.txt` 与 `docs/ops/ascii-message-expr-baseline.txt` 零改动（17 行真实命中修掉而非入基线）。
- 前端零改动、HTTP 状态与业务 code 零改动（F9）。

### Verification Matrix（逐行）

| 变更点 | 状态 | 证据 |
|--------|------|------|
| R1 夹具自检：新增「CJK 前缀 + 上游原文」红样本与 4 类放行样本 | PASS | `docs/evidence/2942/R1-self-test.txt` |
| R2 修后仓库闸门绿（无基线增长） | PASS | `docs/evidence/2942/R2-check.txt` |
| R3 真实历史样本修前红（17 行 / 15 键 / 9 文件） | PASS | `docs/evidence/2942/R3-real-sample-red.txt` |
| R4 API 文档口径（Core Update） | PASS | `docs/evidence/2942/R4-doc.txt` |
| R5 13 处新增日志 + gofmt | PASS | `docs/evidence/2942/R5-log.txt` |
| R6 15 条锁定文案逐文件计数（17 行） | PASS | `docs/evidence/2942/R6-copy.txt` |
| R7 编译 + 编译冒烟 | PASS | `docs/evidence/2942/R7-build.txt` |
| R8 pre-ready 门禁 | PASS | `docs/evidence/2942/pre-ready-2942.json` |

### 证据真实性 / 持久化

- 七份文本产物均落 `docs/evidence/2942/`，首行 `dirty=false`（生成于 fix 提交 b819ee466，tracked-clean）。
- 合同命令按 Rev 3 逐字执行（R5 的 11 个日志图案已按 D12 转义方括号）；首行 provenance 由执行时统一注入，正文为命令原始输出。
- 不同矩阵行不复用同一份证据；R3 的回放树来自 `git merge-base origin/develop HEAD`（= 3a06c5c34），与 §0 逐行表同源。

### 人工 / 部署侧（不阻塞本单 ready）

- 无。文案变化随下一次发布生效（`banner/mall_image/appeal/face_verify/guarantor/ownership/renewal/repair_service/user_settlement` 的失败提示改为固定中文），属预期；真机走查随预生产验证窗口覆盖。

*Model: deepseek/deepseek-flash*

### Pre-ready gate

命令（工作树 /home/coder/worktrees/tuneloop/wt-2942，隔离 PG 127.0.0.1:15433）：

```
~/.config/opencode/scripts/pre-ready-check.sh 2942 \
  --summary-file docs/evidence/2942/work-summary.md \
  --changed-files docs/evidence/2942/changed-files.txt \
  --affected-cmd "cd backend && go test ./handlers -run '^$' -count=1" \
  --evidence-file docs/evidence/2942/evidence.json \
  --fix-commit b819ee466f45909eeb05b9c61d9ba050e17f9631 \
  --gate-lock-scope host \
  --report docs/evidence/2942/pre-ready-2942.json
```

结果：

```
P1 PASS  P2 PASS  P3 PASS  P4 PASS  P5 PASS (covered by gate wave board #2450, local scope)
P6 PASS  P7 PASS  P8 N/A   P9 N/A   P10 N/A
P11 PASS P12 PASS P13 PASS P14 PASS P15 N/A
P16 N/A  P17 PASS P18 PASS P19 PASS P20 PASS
RESULT: PASS
```

报告：`docs/evidence/2942/pre-ready-2942.json`（已推送，HEAD=f9740aee1）。

# Work Summary — #3008 收敛 docs/spec/ui/ui.md 的重复 `### 3.30`

**Issue**: #3008（Follow-up of #2998）
**Branch**: issue-3008（worktree /tmp/opencode/tuneloop/wt-3008，base origin/develop b97118ab4）
**Fix commit**: 0518ba1deaf6745b427e16dedb6853926a8996bf（短 0518ba1de）
**Plan**: Accepted Plan Rev 1，plan_sha256=5c7d0f3a4faee920f53ece3549d42ee17384ad957ce6f0cac4b3b7fe5dd8affa

## 修改内容

| # | 文件 | 变更 |
|---|---|---|
| 1 | docs/spec/ui/ui.md | 人员节「人员创建/邀请与重置入口」整块从文件末尾（章八之后）上移到「### 3.30 PC 顾客域下单身份门控」之后、「## 八、」之前，标题重编号为「### 3.31」；正文 18 行逐字不变（仅标题行改动，已用脚本比对 body identical: True） |
| 2 | docs/spec/ui/ui.md §3.10 | 两处入站引用「见 §3.30」→「见 §3.31」（L2696、L2700） |
| 3 | backend/handlers/user_role_2934.go | 注释 §3.30 → §3.31（403 文案常量未动） |
| 4 | backend/handlers/create_user_2934_test.go | 注释 §3.30 → §3.31（断言未动） |
| 5 | frontend-pc/src/components/SiteMemberApplyModal.jsx | 注释 §3.30 → §3.31 两处（L10、L22，零行为改动） |
| 6 | scripts/verify-2934.sh | 注释 §3.30 → §3.31；r5 分片锚点 `ui.split('### 3.30', 1)` → `ui.split('### 3.31', 1)`（L385-386） |

未改：scripts/verify-2998.sh（门控节编号保持 3.30，r4 断言继续有效）、docs/evidence/{2934,2939,2958,2998} 冻结历史证据、§3.31 正文任何语义与文案、前端行为/样式。

## Remote

remote: origin/issue-3008；fix=0518ba1de pushed=yes；evidence=<evidence commit> pushed=yes

## 红绿实证

本单为文档编号收敛 + 注释同步，零运行时逻辑，故无「缺陷版 FAIL → 修复版 PASS」红绿样本；每条验收行为修前/修后取值可区分的静态断言，负例方向见 evidence.json 的 negative_result（修前取值已实测：R1=3 行、R3/R4 全 §3.30、R5=split('### 3.30'、R2 章八早于人员节）。

## D4 附加核对（verify-2934 r5 token 取值不变）

按 scripts/verify-2934.sh L386-396 的同款表达式，在新锚点（### 3.31）下复算：UI_APPLY_MODAL_FIELDS=1、UI_40311_GUIDANCE_HONEST=0；对 origin/develop 旧锚点（### 3.30）复算同为 1 / 0 —— 换锚点未改变 token 集合与取值（未运行 r5，避免覆写 docs/evidence/2934 的冻结产物）。

## Accepted Plan 对照（6/6 步骤）

| 计划步骤 | 状态 |
|---|---|
| 1 人员节整块上移 + 标题改 §3.31 | ✅ |
| 2 §3.10 两处引用改指 §3.31 | ✅ |
| 3 user_role_2934.go 注释 | ✅ |
| 4 create_user_2934_test.go 注释 | ✅ |
| 5 SiteMemberApplyModal.jsx 两处注释 | ✅ |
| 6 verify-2934.sh 注释 + 分片锚点 | ✅ |

## Evidence Contract（8/8 PASS）

| 行 | 结果 | 产物 |
|---|---|---|
| R1 | PASS | docs/evidence/3008/R1-headings.txt |
| R2 | PASS | docs/evidence/3008/R2-order.txt |
| R3 | PASS | docs/evidence/3008/R3-ui-refs.txt |
| R4 | PASS | docs/evidence/3008/R4-code-refs.txt |
| R5 | PASS | docs/evidence/3008/R5-anchor-2934.txt |
| R6 | PASS | docs/evidence/3008/R6-gate-anchor.txt |
| R7 | PASS | docs/evidence/3008/R7-go-build.txt |
| R8 | PASS | docs/evidence/3008/R8-eslint.txt |

汇总 docs/evidence/3008/evidence.json（schema v1；build=1.0.0518ba1dea、dirty=false、plan_sha256 同上、tooling_commit=ddd308ed，8 行各一条 pass=true）。

## 矩阵 n/n（8/8 PASS）

| 变更点 | 状态 | 证据 |
|---|---|---|
| R1 标题编号唯一化 | PASS | docs/evidence/3008/R1-headings.txt |
| R2 人员节回位第八章之前 | PASS | docs/evidence/3008/R2-order.txt |
| R3 入站引用改指 §3.31 | PASS | docs/evidence/3008/R3-ui-refs.txt |
| R4 代码/脚本注释同步 | PASS | docs/evidence/3008/R4-code-refs.txt |
| R5 verify-2934 分片锚点指向人员节 | PASS | docs/evidence/3008/R5-anchor-2934.txt |
| R6 verify-2998 门控锚点保持 3.30 | PASS | docs/evidence/3008/R6-gate-anchor.txt |
| R7 Go 注释改动可编译 | PASS | docs/evidence/3008/R7-go-build.txt |
| R8 JSX 注释改动 lint 干净 | PASS | docs/evidence/3008/R8-eslint.txt |

## 验证层级 / 全量 gate 说明

- no-full-gate：本单只改 1 份规格文档的编号与位置 + 4 处注释 + 1 处脚本分片锚点，零运行时分支变更；已执行 R7 `go build ./...`（exit 0）与 R8 定向 eslint（exit 0）。全量 `go test ./...` 对本单无新增覆盖（无逻辑变更），按 #2651 吞吐规则由批次波次承担。
- R7 环境说明：首次执行时 /tmp（tmpfs 3.8G）被并发 worktree 占满，linker 报 `mapping output file failed: disk quota exceeded`（exit 1，属环境而非代码）；改用根盘 TMPDIR=/home/coder/tmp/gobuild-3008 后同一条合同命令 exit 0。合同命令文本未改，仅外部环境变量不同，已写入 evidence.json 的 environment 字段。

### 契约三向核对

| 方向 | 内容 | 结论 |
|---|---|---|
| Plan / API | 本单不改任何 API 契约：docs/spec/api/api.md 未动，端点、请求/响应字段、错误码（含 40301/40311）零变更；backend 两处改动仅为注释行 | 一致 |
| 文档 | docs/spec/ui/ui.md 人员节由 §3.30 改为 §3.31 并上移至章八之前；正文 18 行逐字不变（脚本比对 body identical=True），§3.10 两处入站引用同步改指 §3.31 | 一致 |
| handler / frontend | user_role_2934.go:29、create_user_2934_test.go:29、SiteMemberApplyModal.jsx:10/:22 的 §3.30 注释同步为 §3.31；常量 roleGuardMessage2934 与组件行为零变更 | 一致 |

## 依赖顺序 / 验收规则

- 无 shared materializer / presentation contract 前置依赖（本单未声明 Dependencies）。
- 未修改任何验收工具或规则（只在 verify-2934.sh 内同步分片锚点字符串与注释；断言逻辑一字未动，D4 已复算 token 取值保持）。
- 未新增/改动 UI 行为与渲染，S4/R8 属静态结构断言（plan Evidence Types 已登记 static）。

## 人工 / 部署侧

无（纯文档/注释收敛，无部署动作、无真机验收）。

## Pre-ready gate

```
（见下方 gate 运行结果）
```

*Model: DeepSeek V4.1 Flash 1017*

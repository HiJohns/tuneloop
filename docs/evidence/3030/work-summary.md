## Work Summary — #3030 bindmsg 类型错误面称呼收口（72 个字段）

### 修改内容

| 文件 | 改动 |
|------|------|
| `backend/bindmsg/bindmsg.go` | bindFieldLabels 追加 72 条（§2.1 定稿的中性称呼：错误信息 / 是否损坏 / 评估时间 / 类别 / 级别 / 图片 / 视频 / 备注 / 租赁天数 …），附 #3030 扩面注释说明「类型错误面」来源；bindFieldLabelsScoped 与 fallback 政策（#2603 D4）零改动（D2/D3） |
| `backend/bindmsg/bindmsg_3030_test.go` | 新增 TestFieldLabel3030：72 行 × JSON snake 名/camelCase 双写法（DUAL_SPELLING_OK=72，含 assessedAt/hasDamage）+ 每字段用真实 json.Unmarshal（`map[string]int` 解 `{"<field>":"x"}`）产生的 UnmarshalTypeError 渲染断言；全表 ASCII 扫描；未登记探针 unknown_field_xyz 仍回落 |
| `backend/handlers/bind_labels_3030_test.go` | 新增 TestBindLabels3030：S1–S6 六端点 28 字段采样（client-error 5 / assessment 3 / warnings 2 / instruments 8 / user-orders 6 / audit-logs export 4），断言 400 + 40002 + §2.1 文案 + 无 ASCII + 旧 ASCII 形态不出现；复用 bind2881Fixture / bind2881Call（D5） |
| `scripts/verify-3030.sh` | 新增证据执行器 r1/r2/r3；重命令经 heavy-run.sh 持 host 锁；handler 测试用一次性 PG 127.0.0.1:15433；R3 在独立 worktree 跑 base 树；接 go-test-guard 零用例守卫 |

未改任何 `backend/handlers/*.go` 实现（D2/D4）：所有位点在 #2881 已走 bindmsg.Message*(err) + 40002，本单只补表。P6 已校验 changed-files 未包含 handler 实现文件。

### Commit / Remote

- fix commit：`347e8fd12`（fix(issue-3030): bindmsg 补 72 个类型错误面称呼，错误类型不再露出 ASCII 字段名）
- evidence commit：docs(evidence): issue-3030 …（R1–R3 产物 + evidence.json + summary）
- remote：origin/issue-3030（fix 与证据均已 push，见 P13）

### 开工基线复核（计划 §1，逐条实测）

| # | 复核项 | 期望 | 实测 |
|---|--------|------|------|
| 1 | 72 个 JSON 名在 bindmsg.go 命中数 | 全为 0 | 0（EXISTING_CONFLICT=[]，与现有表无重名） |
| 2 | scan-bind-code.sh --check | SCAN_EXIT=0 | TOTAL_BIND_SITES=180、CODE_40002=180、VIOLATION=0、SCAN_EXIT=0 |
| 3 | R5 快照可读 | AUDIT_FALLBACK_TYPEONLY=81 计数 = 1 | 1 |
| 4 | 是否存在第 73 个未登记类型面字段 | 无 | 无：TYPEONLY 77 distinct − #3028 的 4 个 required 面 = 73，其中 userId 经 camelToSnake 早已解析为已登记的 user_id → 实际未登记 72，与 §2.1 表逐名相等（NOT_IN_TABLE 只剩 assessedAt/hasDamage 的 camelCase 写法，由 DUAL_SPELLING 覆盖） |

→ 无 PRECONDITION_FAIL，无需 plan_gap 升级。

### 验证层级（Gate Scope: local）

- 本单定向：go test ./bindmsg -run '^TestFieldLabel3030$'（R1）+ go test ./handlers -run '^TestBindLabels3030$'（R2，一次性 PG）+ R3 红绿。
- 编译冒烟：go build ./...（backend，heavy 锁）→ exit 0（BUILD_RC=0）。注意 P5 在本单为 N/A（仓库根无 go.mod / package.json），全包编译由本行显式承担。
- 同族回归：go test ./bindmsg ./handlers -run 'TestBind|TestFieldLabel|TestUnknownField|TestScoped|TestLabelCoverage' → ok bindmsg / ok handlers（#2604/#2605 覆盖计数、#2878/#2879/#2880/#2881/#2883 契约套件全绿 → §3 S1–S4 保持成立）。
- 全量 go test ./...：不在本单（单 Issue 定向回收，批次/父任务承担）。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

- 用例级（R3，红树 = merge-base(origin/develop, HEAD) = a5e0174e6 的独立 worktree，拷入同一份新测试文件，同一组 -run 选择器）：
  - RED_BINDMSG_EXIT=1（72 行称呼在 base 树全部回落 JSON 名）
  - RED_HANDLER_EXIT=1 且 RED_ASCII_SHOWN=1（红日志确实是「参数不合法：message类型不正确」——缺陷可复现）
  - 修后 HEAD：GREEN_BINDMSG_EXIT=0、GREEN_HANDLER_EXIT=0；R3_OK=1
- 负例实测（逐条见 evidence.json 的 negative_result）：删 message 条目 → ROW_3030 message=message + LABEL_ASCII_LEAK=2；称呼写 images图 → LABEL_ASCII_LEAK=3；ExportAuditLogs 改回 bindmsg 兜底文案 → HANDLER_EXACT=24（<28）且 4 个子用例失败。
- 静态差集：修后 72 名全部命中表，无第 73 个未登记字段（见上表第 4 条）。

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | C1 bindFieldLabels 追加 72 条 + 来源注释 | 完成 |
| 2 | C1 不动 bindFieldLabelsScoped、不改 fallback 政策 | 完成（0 diff） |
| 3 | C2 72 行双写法等值 | 完成（DUAL_SPELLING_OK=72） |
| 4 | C2 每字段合成 UnmarshalTypeError 渲染 | 完成（TYPE_MSGS=72，真实 json.Unmarshal） |
| 5 | C2 全表无 ASCII | 完成（LABEL_ASCII_LEAK=0） |
| 6 | C2 未登记探针仍回落 | 完成（UNKNOWN_FALLBACK=1） |
| 7 | C3 S1–S6 × 28 字段采样 | 完成（HANDLER_CASES=28 / SITES_COVERED=6） |
| 8 | C3 断言 400 + 40002 + 精确中文 + 无 ASCII + 旧形态不出现 | 完成（HANDLER_EXACT=28 / HANDLER_ASCII_LEAK=0 / HANDLER_ASCII_NEGATIVE=0） |
| 9 | C3 复用 #2881 fixture helper（D5） | 完成 |
| 10 | C4 verify-3030.sh r1/r2/r3 + heavy 锁 + 一次性 PG | 完成 |
| 11 | C5 docs/evidence/3030/* 全套 | 完成 |
| 12 | §3 S1–S5 保持（探针回落 / 2604/2605 计数 / 2883 的 28 行 / 派生期望 / 2883 证据只读） | 完成（同族套件全绿） |

### Verification Matrix（计划 4 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 72 行称呼表 + 类型错误面渲染（单测） | PASS | `docs/evidence/3030/R1-label-table.txt` |
| R2 生产入口采样 28 例（S1–S6） | PASS | `docs/evidence/3030/R2-handler-sample.txt` |
| R3 红绿实证（base 必红 / 修后必绿） | PASS | `docs/evidence/3030/R3-red-green.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/3030/pre-ready-3030.json` |

### Evidence Contract（计划 4 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/verify-3030.sh r1 | PASS（6 汇总 token + 72 行 ROW_3030） | `docs/evidence/3030/R1-label-table.txt` |
| R2 | bash scripts/verify-3030.sh r2 | PASS（7 token） | `docs/evidence/3030/R2-handler-sample.txt` |
| R3 | bash scripts/verify-3030.sh r3 | PASS（7 token） | `docs/evidence/3030/R3-red-green.txt` |
| R4 | pre-ready-check.sh 3030（见 Pre-ready gate 段） | PASS（gate 0 FAIL） | `docs/evidence/3030/pre-ready-3030.json` |

`docs/evidence/3030/evidence.json`：schema v1，4 行全部 pass=true、exit=0，build=1.0.347e8fd12、commit=347e8fd12…、dirty=false、plan_sha256=1b4f5624…（与 `docs/evidence/3030/plan.md` 一致）；三份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（fixture / entry / artifact / 断言 / 负例）

| 行 | fixture（输入/seed） | entry（生产入口） | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | 72 行称呼 fixture；每字段一条真实 json.Unmarshal 产生的 UnmarshalTypeError | go test ./bindmsg -run '^TestFieldLabel3030$'（经 verify-3030.sh r1） | `docs/evidence/3030/R1-label-table.txt` | LABELS_3030=72、TYPE_MSGS=72、DUAL_SPELLING_OK=72、LABEL_ASCII_LEAK=0、UNKNOWN_FALLBACK=1、TEST_EXIT=0 | 删条目 → ROW 回落 + leak=2；ASCII 称呼 → leak=3（均 FAIL） |
| R2 | #2881 一次性 DB fixture + 28 个错类型 body（S1–S6） | 真实 gin handler（ClientError / SubmitAssessment / CreateWarning / CreateInstrument / CreateOrder / ExportAuditLogs） | `docs/evidence/3030/R2-handler-sample.txt` | HANDLER_CASES=28、SITES_COVERED=6、HANDLER_400=28、HANDLER_40002=28、HANDLER_EXACT=28、HANDLER_ASCII_LEAK=0 | 兜底文案 → EXACT=24；ASCII 称呼 → leak>0 |
| R3 | base 树（a5e0174e6 worktree + 两个新测试文件副本）+ 修后 HEAD | 同一组 -run 选择器双向各一次 | `docs/evidence/3030/R3-red-green.txt` | RED_BINDMSG_FAIL=1、RED_HANDLER_FAIL=1、RED_ASCII_SHOWN=1、GREEN_*_EXIT=0、R3_OK=1 | base 被上游修好 → R3_OK=0；修后仍红 → GREEN_*≠0 |
| R4 | 修后 HEAD 干净树 + origin/issue-3030 已 push + evidence.json | pre-ready-check.sh 3030 | `docs/evidence/3030/pre-ready-3030.json` | summary.result=PASS、summary.fail=0、P4/P6/P12/P13/P14/P17 PASS | 未 push / 缺产物 → P13/P12 判红 |

### 同类路径对称扫描

- 修后按 binding:"required" 与类型错误面重新盘点：72 名全部登记；`scripts/scan-bind-code.sh --check` 三连（TOTAL_BIND_SITES=180 / VIOLATION=0 / SCAN_EXIT=0）证明绑定出口未被本单改变。
- 旧 ASCII 文案扫描（backend + 前端 + docs）：无测试/前端/文档把 `参数不合法：<json 名>类型不正确` 当期望值（既有契约期望均由 bindmsg.FieldLabel 派生）。
- bindFieldLabelsScoped / scopeLabels 未改（diff 只动全局表块）。

### 死代码 / 调用方检查

- 72 条全部由既有生产路径消费：有 required 的位点不在此列，类型错误面由 6 个端点抽样实驱动（28/28）+ 全字段单测渲染（72/72）。
- 未新增环境变量 / 配置 / 路由 / 迁移；bindmsg 对外签名未变。

### 测试保真

- R1 的类型错误来自真实 json.Unmarshal（`map[string]int` 解码 `{"<field>":"x"}` → UnmarshalTypeError.Field = 该 map key，已单独验证 MAP_FIELD="message"），没有手搓错误值。
- R2 走真实 gin handler + 真实 c.ShouldBindJSON；CreateOrder 用顾客令牌（无 tid/oid）绕过 #2964 员工门控，确保走到绑定分支。
- R3 用红树证明断言在修前必红，并接 go-test-guard 零用例守卫。

### 计划偏差 / 口径澄清（须审计确认）

| # | 计划文本 | 实测 | 判定 |
|---|---------|------|------|
| 1 | §0 #1 写「TYPEONLY_REMAINING=76 行 / DISTINCT_NAMES=72」 | R5 盘点文件里 `FALLBACK_UNREGISTERED\|no` 共 81 行 / 77 distinct；剔除 #3028 的 4 个 required 面字段后为 73，其中 userId 经 camelToSnake 解析为已登记 user_id → 真正未登记 = 72（与 §2.1 逐名一致） | 口径自洽：76 与 73/72 的差异来自「行 vs 名」与 userId 的二次解析，§2.1 的 72 名实测无遗漏、无多余；无需扩表 |
| 2 | §2.1 表中另有 assessed_at/has_damage，而盘点文件里写作 assessedAt/hasDamage | 表内登记 snake 名，FieldLabel("assessedAt"/"hasDamage") 经 camelToSnake 解析到同一条目（DUAL_SPELLING_OK=72 覆盖） | 与 §0 #7 一致，无冲突 |

### 人工 / 部署侧（不由 Developer 完成）

- 无。纯后端文案表 + 契约测试，无迁移/部署待办；前端直接展示服务端 message（Out of Scope）。

### plan 快照

- plan_sha256=1b4f562467523606b500aec6c33a694a8e32e27abb004a9fd793c3131066cc53（`docs/evidence/3030/plan.md`，取自最新一条 Accepted Plan（Rev 1）评论）
- plan-source.sh --issue 3030 --fresh → PLAN_SOURCE: FRESH


### Pre-ready gate（实测）

```
P2   PASS   Work Summary covers all 4 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P4   PASS   all 1 affected command(s) passed
P12  PASS   Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
P13  PASS   fix commit and evidence artifacts are on origin/issue-3030
P14  PASS   artifact provenance matches evidence (4 artifacts)
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P6   PASS   all changed files are declared in the Accepted Plan
P5   N/A    no go.mod/package.json and no --full-gate-cmd: full gate not applicable
RESULT: PASS
```

报告：`docs/evidence/3030/pre-ready-3030.json`（overall=PASS，0 FAIL）。

### Remote

remote: origin/issue-3030; fix=347e8fd12 pushed=yes; evidence commits pushed=yes

*Model: DeepSeek V4.1 Flash 1017*

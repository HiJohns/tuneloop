## Work Summary — #3028 bindmsg 称呼缺口收尾（11 个 required 面字段登记中文称呼）

### 修改内容

| 文件 | 改动 |
|------|------|
| `backend/bindmsg/bindmsg.go` | bindFieldLabels 追加 11 条（§2.1 定稿：category_id→分类、technician_id→维修师傅、encrypted_data→手机号密文、iv→加密向量、leg→物流段数、new_quote_cents→新报价金额、incurred_cents→已发生金额、rating→评分、days→租赁天数、refresh_token→刷新令牌、merge_ticket→合并凭证），附 #3028 扩面注释说明来源；bindFieldLabelsScoped / scopeLabels 零改动（D2：11 名语义唯一，无同名异义） |
| `backend/bindmsg/bindmsg_3028_test.go` | 新增 TestFieldLabel3028：11 行 × JSON 名/Go 字段名双写法 × required/类型错误两面；错误由真实 validator.Struct（reflect.StructOf 动态构造同 tag 结构）与真实 json.Unmarshal 产生，不手搓错误值；全表 ASCII 扫描（全局 + 作用域 + 枚举）；未登记字段回落负例；ROW_3028 打印**解析后**称呼（删条目即变 ROW_3028 leg=leg） |
| `backend/handlers/bind_labels_3028_test.go` | 新增 TestBindLabels3028：12 个 required 站点（technician_id 2 处）+ 11 个类型错误面 = 23 例生产入口（真实 gin handler，复用 bind2881Fixture / bind2881Call / bind2881FixtureData，D4 不复制 DB seed）；断言 400 + 40002 + §2.1 文案 + 无 ASCII + 旧「JSON 名不能为空」形态不出现 |
| `scripts/verify-3028.sh` | 新增证据执行器 r1/r2/r3；重命令经 heavy-run.sh 持 host 锁；handler 测试用一次性 PG（127.0.0.1:15433）；R3 在 tmp 下的独立 worktree 跑 base 树；接 go-test-guard.sh 零用例守卫 |

未改调用方 handler：11 个字段的 12 个 required 站点在 #2881 已统一到 bindmsg.Message*(err) + code 40002，本单只补表（R2 的证据是「handler 生产入口」，不是新增调用点）。

### Commit / Remote

- fix commit：`46153e27f`（fix(issue-3028): bindmsg 补 11 个 required 面称呼，绑定失败不再露出 ASCII 字段名）
- evidence commit：docs(evidence): issue-3028 …（R1–R3 产物 + evidence.json）
- remote：origin/issue-3028（fix 与证据均已 push，见 P13）

### 验证层级（Gate Scope: local）

- 本单定向：go test ./bindmsg -run '^TestFieldLabel3028$'（R1）+ go test ./handlers -run '^TestBindLabels3028$'（R2，一次性 PG）+ R3 红绿。
- 编译冒烟：go build ./...（backend，重命令经 heavy-run 持锁）→ exit 0（BUILD_RC=0）。P5 在本单为 N/A（仓库根无 go.mod / package.json，计划也未给 --full-gate-cmd），因此全包编译由本行显式承担。
- 同族回归：go test ./bindmsg ./handlers -run 'TestBind|TestFieldLabel|TestUnknownField|TestScoped' → ok bindmsg / ok handlers（#2878/#2879/#2880/#2881/#2883 契约套件全绿；这些套件的期望由 bindmsg.FieldLabel 派生，补表后自动跟随，见 §3 S1）。
- 全量 go test ./...：不在本单（单 Issue 定向回收由批次/父任务承担）；本单只触及 bindmsg 表与两个新测试文件。

### 红绿实证（缺陷版 FAIL → 修复版 PASS）

- 用例级（R3，红树 = merge-base(origin/develop, HEAD) = 574cdc641 的独立 worktree，**拷入同一份新测试文件**，同一组 -run 选择器）：
  - RED_BINDMSG_EXIT=1（R1 断言在 base 树必红：11 行称呼全部回落 JSON 名）
  - RED_HANDLER_EXIT=1 且 RED_ASCII_SHOWN=1（红日志里确实是「参数不合法：category_id不能为空」——缺陷在 base 树可复现，不是「测试写死必红」）
  - 修后 HEAD：GREEN_BINDMSG_EXIT=0、GREEN_HANDLER_EXIT=0
  - R3_OK=1
- 静态差集（R1 的机器口径，§0 #1）：base 574cdc641 → BASE_REQUIRED_TAGGED=102、BASE_UNREGISTERED_REQUIRED=11（12 个站点 / 11 个字段，逐条与 §0.2 一致）；修后 HEAD → REQUIRED_TAGGED_FIELDS=102、UNREGISTERED_REQUIRED=0。**不存在第 12 个 required 面未登记字段**，因此无需 plan_gap 升级。
- 负例实测（逐条见 evidence.json 的 negative_result）：删 leg 条目 → ROW_3028 leg=leg + LABEL_ASCII_LEAK=2；称呼改 leg段 → LABEL_ASCII_LEAK=3；category_id 称呼改回 ASCII → HANDLER_ASCII_LEAK=2 / HANDLER_ASCII_NEGATIVE=2；AddLegFee 改回裸 err.Error() → HANDLER_EXACT=21（<23）。

### Accepted Plan 对照（12/12）

| # | 计划项 | 状态 |
|---|--------|:---:|
| 1 | C1 bindFieldLabels 追加 11 条 + 来源注释；不动 scoped | 完成 |
| 2 | C1 称呼逐字 = §2.1 定稿 | 完成（R1 11 行逐字） |
| 3 | C2 表驱动单测：双写法等值 | 完成 |
| 4 | C2 全表无 ASCII | 完成（LABEL_ASCII_LEAK=0，232 条） |
| 5 | C2 required 11 + 类型错误 11 渲染 | 完成（REQUIRED_MSGS=11 / TYPE_MSGS=11） |
| 6 | C2 未登记探针仍回落 | 完成（UNKNOWN_FALLBACK=1） |
| 7 | C3 12 required 站点 + 11 类型面 = 23 例 | 完成（HANDLER_CASES=23 / HANDLER_EXACT=23） |
| 8 | C3 断言 400 + 40002 + 精确中文 + 无 ASCII + ASCII 旧形态不出现 | 完成（HANDLER_ASCII_LEAK=0 / HANDLER_ASCII_NEGATIVE=0） |
| 9 | C3 复用 #2881 fixture helper（D4） | 完成（未新增 DB seed / 未复制 call harness） |
| 10 | C4 verify-3028.sh r1/r2/r3 + heavy 锁 + 一次性 PG | 完成 |
| 11 | C5 证据产物全套 | 完成（`docs/evidence/3028/R1-label-table.txt`、`docs/evidence/3028/R2-handler-msgs.txt`、`docs/evidence/3028/R3-red-green.txt`、`docs/evidence/3028/evidence.json`） |
| 12 | §3 语义保持/翻转：只翻转由 FieldLabel 派生的期望（S1），S2–S7 保持 | 完成（同族套件全绿；TestUnknownFieldStillFallsBack、28 行 R1 计数、业务分支文案、rating=0 语义均未动） |

### Verification Matrix（计划 4 行全覆盖）

| 变更点 | 状态 | 证据 |
|--------|:---:|------|
| R1 称呼表 + 两个渲染面（单测） | PASS | `docs/evidence/3028/R1-label-table.txt` |
| R2 生产入口 23 例（12 required 站点 + 11 错类型面） | PASS | `docs/evidence/3028/R2-handler-msgs.txt` |
| R3 红绿实证（base 树必红 / 修后必绿） | PASS | `docs/evidence/3028/R3-red-green.txt` |
| R4 pre-ready 门禁 | PASS | `docs/evidence/3028/pre-ready-3028.json` |

### Evidence Contract（计划 4 行全覆盖）

| 行 | 命令 | 结果 | 产物 |
|----|------|:---:|------|
| R1 | bash scripts/verify-3028.sh r1 | PASS（17 token + 末行 RESULT: PASS） | `docs/evidence/3028/R1-label-table.txt` |
| R2 | bash scripts/verify-3028.sh r2 | PASS（7 token） | `docs/evidence/3028/R2-handler-msgs.txt` |
| R3 | bash scripts/verify-3028.sh r3 | PASS（7 token） | `docs/evidence/3028/R3-red-green.txt` |
| R4 | pre-ready-check.sh 3028（见 Pre-ready gate 段） | PASS（gate 0 FAIL） | `docs/evidence/3028/pre-ready-3028.json` |

`docs/evidence/3028/evidence.json`：schema v1，4 行全部 pass=true、exit=0，build=1.0.46153e27f、commit=46153e27f…、dirty=false、plan_sha256=eb7bf7cc…（与 `docs/evidence/3028/plan.md` 一致）；三份文本产物首行 provenance 与之一致（P14）。

### G0 Golden Acceptance（fixture / entry / artifact / 断言 / 负例）

| 行 | fixture（输入/seed） | entry（生产入口） | artifact | 断言（实测） | 负例（实测） |
|----|---------|-------|----------|--------------|--------------|
| R1 | 11 行称呼 fixture（JSON 名 + Go 字段名双写法；required 由 reflect.StructOf + 真实 validator 产生，类型错误由真实 json.Unmarshal 产生） | go test ./bindmsg -run '^TestFieldLabel3028$'（经 `docs/evidence/3028/R1-label-table.txt` 对应命令） | `docs/evidence/3028/R1-label-table.txt` | LABELS_3028=11、LABEL_ASCII_LEAK=0、11 行 ROW_3028、REQUIRED_MSGS=11、TYPE_MSGS=11、UNKNOWN_FALLBACK=1、TEST_EXIT=0 | 删条目 → ROW_3028 leg=leg + leak=2；leg段 → leak=3（均 FAIL） |
| R2 | #2881 一次性 DB fixture + 23 个请求体（12 缺字段体 / 11 错类型体），路由 E1–E10 | 真实 gin handler（CreateInstrument / SelectTechnician / Reassign / WxPhone / AddLegFee / Adjust / Review / CalculateRental / Refresh / MergeBind） | `docs/evidence/3028/R2-handler-msgs.txt` | HANDLER_CASES=23、HANDLER_400=23、HANDLER_40002=23、HANDLER_EXACT=23、HANDLER_ASCII_LEAK=0、HANDLER_ASCII_NEGATIVE=0、TEST_EXIT=0 | 称呼改 ASCII → leak=2 / negative=2；裸 err.Error() → EXACT=21（均 FAIL） |
| R3 | base 树（574cdc641 worktree + 两个新测试文件副本）+ 修后 HEAD | 同一组 -run 选择器，双向各一次 | `docs/evidence/3028/R3-red-green.txt` | RED_BINDMSG_FAIL=1、RED_HANDLER_FAIL=1、RED_ASCII_SHOWN=1、GREEN_*_EXIT=0、R3_OK=1 | base 被上游修好 → RED_*=0 → R3_OK=0 判红；修后仍红 → GREEN_*≠0 判红 |
| R4 | 修后 HEAD 干净树 + origin/issue-3028 已 push + evidence.json 已生成 | pre-ready-check.sh 3028 | `docs/evidence/3028/pre-ready-3028.json` | summary.result=PASS、summary.fail=0、P4/P6/P12/P13/P14/P17 PASS | 未 push / 缺产物 → P13/P12 判红（首跑实测） |

### 同类路径对称扫描

- binding:"required" 差集扫描（backend/handlers，排除测试文件）：修后 UNREGISTERED_REQUIRED=0（base 为 11），与 §0 #1 的 REQUIRED_TAGGED=102 一致；不存在第 12 个 required 面字段。
- 旧 ASCII 文案扫描（backend + 前端 + docs，11 个 JSON 名）：仅 2 处命中，均为本单新增的**注释**（引用旧形态作说明）；**没有任何测试/前端/文档把旧 ASCII 文案当期望值**（§0 #7 成立）。
- bindFieldLabelsScoped / scopeLabels 未改（diff 只动全局表块）。

### 死代码 / 调用方检查

- 11 个新增条目全部由既有生产路径消费：12 个 handler required 站点 + 同字段类型错误面（R2 逐个驱动，非静态推断）。
- 未新增环境变量 / 配置 / 路由 / 迁移；bindmsg 对外签名未变，无孤儿导出。

### 测试保真

- R1 的 required 错误来自真实 validator.Struct（临时 struct 带与 handler 完全相同的 required tag），类型错误来自真实 json.Unmarshal（数字进 string 字段 → json.UnmarshalTypeError）；测试内没有手搓 ValidationErrors / UnmarshalTypeError。
- R2 走真实 gin handler + 真实 c.ShouldBindJSON（bind2881Call 只注入 actor context 与 Content-Type），断言取响应 code 与 message，不做源码 grep。
- R3 用红树证明「断言在修前必红」，并接 go-test-guard.sh 零用例守卫（选择器零匹配 / 全 skip 判红），排除「选择器失效的空跑绿」。

### 计划偏差 / 口径澄清（须审计确认）

| # | 计划文本 | 实测 | 判定 |
|---|---------|------|------|
| 1 | §5 R1「期望值」列写「18 个 token 全为期望值」 | 该列 assert 实际枚举 17 个 token（LABELS_3028、LABEL_ASCII_LEAK、11×ROW_3028、REQUIRED_MSGS、TYPE_MSGS、UNKNOWN_FALLBACK、TEST_EXIT），另加末行 RESULT: PASS | 计数笔误，非合同冲突：assert 的 17 个 token 全部命中，末行 RESULT: PASS 亦满足。未改计划、未放宽断言 |
| 2 | §5 R2 负例写「把 category_id 称呼改回 ASCII → HANDLER_EXACT<23 且 HANDLER_ASCII_NEGATIVE>0」 | 实测该改法下 HANDLER_EXACT 仍 23（期望由 bindmsg.FieldLabel 派生，这是 #2881 明示口径：expected 派生、不 pin ASCII），但 HANDLER_ASCII_LEAK=2 / HANDLER_ASCII_NEGATIVE=2 → 行红；HANDLER_EXACT<23 由「改回裸 err.Error()」那条负例命中（EXACT=21） | 两种负例都能让 R2 判红；称呼表被改坏由 R1 捕获（单一 owner），本行专职判「是否露出 ASCII」。已在 negative_result 如实记录 |

### 人工 / 部署侧（不由 Developer 完成）

- 无。本单是纯后端文案表 + 契约测试，无迁移、无部署侧待办；前端直接展示服务端 message（Out of Scope）。

### plan 快照

- plan_sha256=eb7bf7cc20de591a04c31a954111029afd482c6c7cbc1e06890b54218080c0a9（`docs/evidence/3028/plan.md`，取自最新一条 Accepted Plan（Rev 2）评论）
- plan-source.sh --issue 3028 --fresh → PLAN_SOURCE: FRESH（开工前校验通过）


### Pre-ready gate（实测）

```
P2   PASS   Work Summary covers all 4 matrix rows with PASS/N/A
P3   PASS   all referenced evidence paths exist and are durable
P4   PASS   all 1 affected command(s) passed
P12  PASS   Evidence Contract complete: 4 row(s) match the plan and have durable artifacts
P13  PASS   fix commit and evidence artifacts are on origin/issue-3028
P14  PASS   artifact provenance matches evidence (4 artifacts)
P17  PASS   plan snapshot and Accepted Plan comment match the gated plan
P5   N/A    no go.mod/package.json and no --full-gate-cmd: full gate not applicable
RESULT: PASS
```

报告：`docs/evidence/3028/pre-ready-3028.json`（overall=PASS，0 FAIL）。

### Remote

remote: origin/issue-3028@68a8ffac; fix=46153e27f pushed=yes; evidence=68a8ffac pushed=yes

*Model: DeepSeek V4.1 Flash 1017*

## Accepted Plan (Rev 3)

Issue: #3171 — [Sub-task of #3163] 后端：零押金门槛改为身份证+第二证件双证
Checks-Index: v1
Tags: code:go, api-contract, sub-task
Parent: #3163

> 覆盖范围：Issue 正文「## 要求」1–6 与「## 验收」全部条目（含语义翻转表）。
> selector 输出（`select-checks.sh --tags "code:go,api-contract,bug"`）：`light-heavy`、`verification-matrix`、
> `plan-completeness`、`api-path-check`、`contract-check`；`WARN:CHECK_CAP dropped=external-api-check,frontend-diag,
> enum-validation,import-removal,reachability,silent-error-check,test-and-audit-card,db-migration-check` →
> 内联最小步骤：端点注册核对（§Input Truth 已逐个 `grep backend/main.go`）、枚举/词表核对（§Input Truth reason 表）、
> 静默吞错核对（新增分支全部 `return`，无 `log.Printf` 后继续）、可达性核对（D3 明确 40310 先于 40301）。
> `SKIP:CHECK_NOT_SELECTED presentation-contract`（不新增 section/label/locale/export）、
> `SKIP:CHECK_NOT_SELECTED frontend-ui-interaction`（本单不改前端）、
> `SKIP:CHECK_NOT_SELECTED migration-audit`（不动表结构，`users` 列全部已存在）。

> **Rev 2 变更（2026-12-08，`accepted + needMore` 回流，来源：#3171 comment #3 `root_cause: plan_gap`）**
> 本 revision 只补「计划内部不一致 + 夹具口径」，**不改** 语义目标、Decision Lock D1–D8、Out of Scope 与 Dependencies：
>
> 1. **登记 `backend/handlers/deposit_tiers_2321_test.go`**（Rev 1 的 `## 语义翻转` 表要求改写它，却没进
>    `### Files` / 矩阵 → `pre-ready` P6 scope guard 必然判红）：`### Files` 追加该文件，并新增独立
>    **R7** 行（`## Verification Matrix` / `## G0 Golden Acceptance` / `### Evidence Contract` /
>    `### Evidence Types` / `## Artifact Provenance` 同步），不再把它的断言塞进 R4 混合车行，
>    以便 artifact 单独承载「子测试改名 + 第二证件未审核反例」两类证据。
> 2. **新增 D9 夹具口径**：`seed1867User` 只写身份证正面/反面、**不写 `id_photo_other`**（实测
>    `deposit_waiver_1867_test.go:36-48` vs `models.User.IdPhotoOther` `models/models.go:40`），
>    在新四条口径下该夹具即 `second_doc_missing`。因此 Rev 1 「现有 2321 子测试仍会 PASS」的假设不成立，
>    本 revision 把「`seed1867User` 默认双证齐 + `seed1867UserNoSecondDoc` 表示缺第二证件」写进计划，
>    并据此修正 `deposit_waiver_1867_test.go` 段 4a 的翻转落点。
> 3. R1–R6 的 token 与期望值**不变**；新增 R7 的 7 个 token（见 `### Assertions` R7）。
> 4. 顺带同步 `## Cross-Issue Coordination` 的**实时**协作状态：#3162 由 `status:wip` 更新为 `rejected`（待 fixreview）、
>    #3166 的「40310 扩面需 Owner 复核」由本 Issue comment #2 标记为已闭环。只改协作注记，不改任何验收口径。

> **Rev 3 变更（2026-12-13，`accepted + needMore` 回流，来源：#3171 comment #8 `root_cause: plan_gap`）**
> 本 revision 只补「签名改动的既有调用方登记 + R6 扫描口径」，**不改** 语义目标、D1–D9 的判定与码值、Out of Scope 与 Dependencies：
>
> 1. **登记 `backend/handlers/second_doc_retire_3162_test.go`**：D2 把 `checkDepositWaiverEligibility` 改成三返回值后，
>    该文件 `:421` 仍是双返回值调用（对 `origin/develop` 全仓 `grep` 实测：生产侧只有 `user_rental.go` 一个调用方，
>    测试侧只有这一处），不改无法编译（`-run '^$'` 编译冒烟与 R6 `FLIPPED_TESTS_EXIT` 必红），改一行又落在
>    `### Files` 之外使 `pre-ready` P6（scope guard）必红。Rev 3 把它加入 `### Files` 与 R6 的「文件/组件」列，
>    并新增 **D10** 锁定「只改返回元数、断言一字不动」，避免被误读为扩面。
> 2. **锁定 R6 `STALE_*` 扫描口径 = 生产代码（`backend/**/*.go` 排除 `*_test.go`）+ `.env.example`**：
>    `second_doc_retire_3162_test.go:388` / `:419` 与 `deposit_waiver_1867_test.go:167` 里的
>    `identity_not_student_or_teacher` 是「旧词表**不得出现**」的负例断言，不是残留；按字面全仓 grep 会恒得 2 ≠ 0 → R6 恒红。
>    Rev 3 在矩阵「触发状态」、`### Assertions`、`### Evidence Contract` 同步写明排除 `*_test.go`，
>    使 `STALE_ENV_REF` / `STALE_CREDIT_REASON` / `STALE_TYPE_REASON` / `STALE_MIN_CREDIT_FIELD` 四个 token 口径一致。
> 3. **R6 新增 token `SECOND_DOC_3162_EXIT=0`**：把被改签名的邻居用例 `TestSecondDocRetire3162Waiver` 纳入定向执行，
>    避免「编译通过但用例没跑」（`-run` 未命中时 `go test` 仍 exit 0）。R1–R5、R7 的**其余** token 与期望值不变
>    （R3/R7 各有一个 tier token 因不可对账改名，见第 4 条）。
> 4. **修正两个不可对账的字符串 token**：Rev 2 的 `ZERO_OK_TIER=zero` / `TIER2321_ZERO_ELIGIBLE_TIER=zero` 取值不是数字，
>    而 `scripts/contract-tokens.sh` 的 token 提取正则是 `[A-Z][A-Z0-9_]*=[0-9]+`，这两个 token 因此**不会被对账**
>    （`--checklist` 已实测把它们丢弃 → 「tier=zero」这一核心断言等于没验）。Rev 3 改名为数值型
>    `ZERO_OK_TIER_IS_ZERO=1` / `TIER2321_ZERO_ELIGIBLE_TIER_IS_ZERO=1`，语义不变、可被机器对账；
>    实现侧（`deposit_waiver_3171_test.go` / `deposit_tiers_2321_test.go` 的 `t.Logf`）同步改名。
> 5. 顺带把 `## 现状核对` 刷新到当前 `origin/develop` 124837a39（#3162 已合入：类型条件已从生产代码移除，
>    仅剩「实名 + 第二证件已审核 + 信用分」三条），并同步 `## Cross-Issue Coordination` 的实时状态
>    （#3162 done、#3161/#3166 holdon、#3170 done）。行号按当前基线与 `### Files` 内的文件重新标注。

## 现状核对（Analyze 只读扫描 origin/develop 124837a39）

| 能力 | 现状 | 位置 |
|---|---|---|
| 免押资格判定 | `face_verified` + `id_photo_other_verified` + `credit_score ≥ DEPOSIT_WAIVER_MIN_CREDIT(600)`；`id_photo_other_type` 条件已由 #3162 合入移除，生产代码不再产生 `identity_not_student_or_teacher` | `backend/handlers/deposit_waiver.go:56-92` |
| 资格对外结构 | `eligible/reasons/identity_type/face_verified/id_photo_other_verified/credit_score/min_credit_score` | `backend/handlers/deposit_waiver.go:43-51` |
| 资格接口 | `GET /api/user/deposit-waiver/eligibility`；本地档案缺失返回 `profile_not_ready` + `min_credit_score` | `backend/handlers/deposit_waiver.go:113-141`；注册于 `backend/main.go:820` |
| 下单闸门（资格） | 仅 `validateReducedDepositRequest`（internal 路径）调用 `checkDepositWaiverEligibility` → 403/`40301`；旧签名为**双返回值**，测试侧唯一旧调用方是 `second_doc_retire_3162_test.go:421` | `backend/handlers/deposit_waiver.go:94-108`、`backend/handlers/user_rental.go:399-406` |
| 单件下单信用路径 | **强制** `creditPath = payscore`（internal 路径不可达） | `backend/handlers/user_rental.go:707` |
| 单件 zero 档 | 仅把 `deposit=0`，**无任何用户资料门槛** | `backend/handlers/user_rental.go:709-711` |
| 批量信用路径 | 使用客户端 `deposit_credit_path` 归一化值（与单件不一致） | `backend/handlers/user_rental.go:1134` |
| 批量 zero 档 | 仅 `deposit=0`，无资格校验；`guarantorChecked` 已存在（`:1278` 初始化、`:1353-1361` 只缓存通过）但只服务 reduced | `backend/handlers/user_rental.go:1348-1352` |
| zero 档判据 | `resolveDepositTier`：`full ≤ 0` → tier=`zero`（与请求字符串无关） | `backend/handlers/user_rental.go:469-480` |
| 实名门禁（先于档位） | `requireIdentityForOrder` → 403/`40310` + `data.reasons`（`no_id_photo` / `not_verified`） | `backend/handlers/identity_gate.go:20-70`；调用点 `user_rental.go:602`、`:1207` |
| 用户列 | `id_photo_front/back/other`、`id_photo_other_verified`、`face_verified`、`credit_score` 均已存在 | `backend/models/models.go:20,38-51` |
| 环境变量 | `DEPOSIT_WAIVER_MIN_CREDIT=600` + 注释（「学生/教职工 + 2 担保人 + 推荐信」） | `.env.example:58` |
| 签名改动波及面 | `checkDepositWaiverEligibility` 生产调用方 1 处（`user_rental.go:400`）+ 测试调用方 1 处（`second_doc_retire_3162_test.go:421`，双返回值）；`MinCreditScore` 测试消费点 1 处（`deposit_waiver_1867_test.go:137`） | 全仓 `grep`（生产代码与 `*_test.go` 分开统计） |

## 变更设计（实现前锁定）

### D1 `EvaluateDepositWaiverEligibility` 四条判定（唯一判定）

```go
// 四条全部满足才合格（顺序即 reason 顺序）
if user.IdPhotoFront == nil || *user.IdPhotoFront == "" → id_card_photos_missing
if user.IdPhotoBack  == nil || *user.IdPhotoBack  == "" → id_card_photos_missing（同一 reason，不重复 append）
if !user.FaceVerified                                → face_not_verified
if user.IdPhotoOther == nil || *user.IdPhotoOther == "" → second_doc_missing
if !user.IdPhotoOtherVerified                        → second_doc_not_verified
user 行不存在                                        → user_not_found（短路返回，不再叠加其它 reason）
```

- `SELECT` 列改为 `id_photo_front, id_photo_back, face_verified, id_photo_other, id_photo_other_verified`（删除 `id_photo_other_type`、`credit_score`）。
- 删除 `defaultDepositWaiverMinCredit`、`depositWaiverMinCredit()`、`DEPOSIT_WAIVER_MIN_CREDIT` 读取、`student/teacher` 判定、`credit_below_threshold` 分支。
- 结构体（对外契约）改为：
  `eligible` / `reasons[]` / `id_card_ready` / `face_verified` / `identity_type`（只读历史展示，不参与判定）/
  `id_photo_other_verified`；**删除** `credit_score`、`min_credit_score`（前端 `frontend-mobile/src` 无消费点，
  见 §Input Truth）。不新增同义字段 `second_doc_verified`（与 `id_photo_other_verified` 重复）。

### D2 `checkDepositWaiverEligibility` → 403/`40301` + `data.reasons`

签名改为 `(bizCode int, message string, reasons []string)`；消息按**固定优先级**取第一条原因（`user_not_found` →
`id_card_photos_missing` → `face_not_verified` → `second_doc_missing` → `second_doc_not_verified`），并把**全量**
`reasons` 放进响应 `data.reasons`（与 40310 形态一致）。文案（中文，`#3172` 走 `resolveErrorCore` L2 透传）：

| reason | message |
|---|---|
| `user_not_found` | 免押资格校验失败：未找到您的用户资料，请先完善账户信息 |
| `id_card_photos_missing` | 零押金租赁需先上传身份证正反面照片 |
| `face_not_verified` | 零押金租赁需先完成实名认证 |
| `second_doc_missing` | 零押金租赁需先上传第二证件照片 |
| `second_doc_not_verified` | 零押金租赁需先完成第二证件审核 |

调用方适配（Rev 3 登记）：生产侧仅 `backend/handlers/user_rental.go:400`（按 D3 扩展为 3 处：单品 + 批量），
测试侧仅 `backend/handlers/second_doc_retire_3162_test.go:421`（由双返回值改为 `_, msg, _ :=`，见 D10）。

### D3 zero 档下单闸门（单件 + 批量，`waiverChecked` 缓存）

- 单件：`depositTier` 解析后、写库前插入

  ```go
  if depositTier == models.DepositTierZero {
      if bizCode, msg, reasons := checkDepositWaiverEligibility(db, userID); bizCode != 0 {
          tx.Rollback()
          c.JSON(http.StatusForbidden, gin.H{"code": bizCode, "message": msg, "data": gin.H{"reasons": reasons}})
          return
      }
  }
  ```

- 批量：`guarantorChecked` 同款 `waiverChecked bool`（**只缓存通过**结果，与 #3161 对 `secondDocChecked` 的口径一致），
  在循环内按**逐件解析出的** `depositTier == zero` 触发（不收请求字符串）。

### D4 门禁顺序（不后移实名门禁）

`requireIdentityForOrder`（40310）保持在档位解析之前：缺身份证/未实名在 zero 单上仍先返回 **40310**（已有语义、
`data.reasons` 已机器可读），`40301` 覆盖第二证件与资格接口。理由：后移实名门禁会改变 full/reduced 档的错误优先级
（例如非法档位 40002 抢先于 40310），属跨档位行为变更，不在本单（见 Decision Lock D3 / `## Out of Scope`）。

### D9 既有夹具口径补全（Rev 2：`seed1867User` 必须以「双证齐」为基线）

- **实测现状**：`backend/handlers/deposit_waiver_1867_test.go:36-48` 的 `seed1867User` 只写
  `IdPhotoFront` / `IdPhotoBack` / `IdPhotoOtherType` / `IdPhotoOtherVerified` / `CreditScore`，**不写
  `IdPhotoOther`**（列见 `backend/models/models.go:40`）。在新四条口径（D1）下该夹具恒为 `second_doc_missing`，
  于是 `deposit_tiers_2321_test.go:112`（单品零押档）与 `:155`（批量混合车）会因**错误的原因**变成 `40301`，
  `deposit_waiver_1867_test.go` 的成功用例同样会红。
- **修法（不改函数签名，避免波及 `### Files` 之外的 `payscore_path_2332_test.go:24` 等 12 处调用点）**：
  `seed1867User` 默认写 `IdPhotoOther = "/uploads/media/second-doc.jpg"`（双证齐基线）；`faceVerified` /
  `idType` / `otherVerified` / `credit` 参数语义不变。
- **「缺第二证件」的显式表达**：新增 `seed1867UserNoSecondDoc(t, db, tenantID, orgID, iamSub, faceVerified, idType, otherVerified, credit)`
  （同参数；建行后 `UPDATE users SET id_photo_other = NULL`），**只**在「未上传第二证件」负例中使用。
- **口径对照**：`otherVerified=false` + 有 `id_photo_other` = 已上传未审核 → `second_doc_not_verified`；
  `seed1867UserNoSecondDoc` = 未上传 → `second_doc_missing`。两者在 R1 / R3 / R4 / R7 都必须出现（不得合并成一个 reason）。
- **连带修正**：`TestBatchCreateOrder_DepositWaiverGate` 段 4a（用户 `other` 类型 + 已审核 + `credit=900`）在新口径下
  **资格通过**，因此该段不再断言 `40301`，改为断言「资格通过后由非法担保人返回 `40002`」；「不合格 → `40301`」改由
  新段 4a'（`otherVerified=false`）承担，避免用例恒假（Rev 1 `## 语义翻转` 尾注的口径在此落地）。

### D10 被改签名函数的既有测试调用方（Rev 3：只改返回元数，不改断言）

- **范围**：`backend/handlers/second_doc_retire_3162_test.go:421`
  `_, msg := checkDepositWaiverEligibility(db, docUser)` → `_, msg, _ := checkDepositWaiverEligibility(db, docUser)`。
- **不改断言**：该用例的 `WAIVER_*` token（`WAIVER_ENDPOINT_CODE=20000`、`WAIVER_MSG_NO_STUDENT_TEACHER=1`、
  `WAIVER_FACE_REQUIRED=1`、`WAIVER_SECOND_DOC_REQUIRED=1`、`WAIVER_WORK_TYPE_ELIGIBLE=1`、`WAIVER_NIL_TYPE_ELIGIBLE=1`、
  `WAIVER_STUDENT_REASON_COUNT=0`）在新口径下逐条仍成立，**本单不修改其期望值**：
  - `docUser` 由 D9 的 `seed1867User` 建行（默认写 `IdPhotoOther`）+ `otherVerified=false` → `second_doc_not_verified`；
  - `WAIVER_MSG_NO_STUDENT_TEACHER`：D2 新文案表全部不含「学生」「教师」；
  - `WAIVER_STUDENT_REASON_COUNT=0`：新 reason 集合不含 `identity_not_student_or_teacher`。
- **为何必须登记而不只是「改一行」**：`pre-ready` P6 只认 `### Files` + 矩阵「文件/组件」列；仅改代码不登记 → P6 判红，
  只登记不进 R6 → 改动没有任何证据行承载。Rev 3 同时把它写进 R6（定向用例 `TestSecondDocRetire3162Waiver` +
  token `SECOND_DOC_3162_EXIT=0`）。
- **不扩面**：不新增断言、不改夹具语义、不改变该用例覆盖的 #3162 行为；若将来需要新增第二证件负例，
  一律落在 `deposit_waiver_3171_test.go`（R1–R5）或 `deposit_tiers_2321_test.go`（R7）。

## Cross-Issue Coordination（同批 Issue 的 hunk 归属，Architect 裁定）

| Issue | 同批重叠 | 裁定 |
|---|---|---|
| #3170（status:done，已关闭） | 同一文件 `backend/handlers/user_rental.go`（`credit_state` / `requires_assessment`） | **硬前置已满足**（`gh issue view 3170` → `CLOSED`/`status:done`），串行执行（`## Dependencies`） |
| #3161（holdon） | `deposit_waiver.go` 信用分「短路保留字段」；zero/reduced 第二证件门禁 `40313` | `deposit_waiver.go` 以**本条最终定稿**（删除而非短路）；zero 档码固定 `40301`（替代 `40313`）；reduced 档门禁归 #3161 保留，本条只让 internal 路径继承新资格（代码路径不变，自动继承） |
| #3166（holdon） | 把 `no_second_doc` / `second_doc_not_verified` 加进 **40310（全档位）**；「租赁下单要求两者均审核」 | 与父任务 #3163「全额：不变」及本条验收反例（full 档无第二证件仍可下单）相反；本条按最新 Owner 裁定（19:37）执行：full 不受影响、zero 用 `40301`。**#3166 已在 Rev 2 放弃 40310 扩面（本 Issue comment #2 已闭环，无需 Owner 再介入）**，其审核态/失效链路与本条无代码交叉 |
| #3162（status:done，已合入 `origin/develop`） | 类型条件删除 + 同一测试文件翻转 | 已合入：生产代码不再产生 `identity_not_student_or_teacher`，`seed1867User` 仍是旧签名使用者。本条对应 hunk 为 no-op（**不得回退**），并新增 D10 处理 `second_doc_retire_3162_test.go:421` 的返回值元数 |

> 本条只登记裁定，不改动其它 Issue 的标签/计划；冲突通知以评论形式追加到 #3161 / #3166（不写状态标签）。

## 语义翻转（AGENTS「语义变更：必须翻转旧断言」强制登记）

| 位置 | 旧断言 | 新断言 | 理由 |
|---|---|---|---|
| `backend/handlers/deposit_waiver_1867_test.go:103-124`（`work identity` / `nil identity` 两行） | 类型非 `student/teacher` → 不合格 | **#3162 已合入并完成翻转**：`work` / `nil` 类型 + 双证齐 + 实名 + 第二证件已审核 → 合格（类型无关）；本条对应 hunk 为 no-op，断言**不得回退** | 要求 2 删除类型限制 |
| 同上（`low credit rejected` `:122`） | `credit=500` → 不合格 `credit_below_threshold` | `credit=599`（或 0）+ 双证齐 → **合格**，`reasons` 不含 `credit_below_threshold` | 要求 2 删除信用分门槛 |
| 同上（`assert.Equal(t, 600, got.MinCreditScore)` `:137`） | 响应含 `min_credit_score` | 响应**无** `min_credit_score` / `credit_score` 字段 | 要求 3 字段口径（D1） |
| 同上（`unverified rejected` / `unverified second doc*` `:120,123,124`） | 不合格 | **保持**（仍拦截；`otherVerified=false` 现由 `second_doc_not_verified` 承担） | 保留项 |
| `deposit_waiver_1867_test.go:167`（端点原因） | `reasons` 含 `identity_not_student_or_teacher`（`NotContains` 负例） | 负例**保留**（新口径下旧 key 仍零命中）；R6 扫描排除 `*_test.go`，不得把该负例当残留 | 要求 3 reason 词表 |
| `backend/handlers/deposit_tiers_2321_test.go:113-124`（`zero deposit instrument ignores requirements`） | 零押金乐器「忽略所有要求」 | 子测试改名为 `zero deposit instrument requires waiver eligibility`：夹具用户（D9 双证齐基线）→ 仍 `201`/20000、`tier=zero`、`deposit=0`；**新增**反例子测试（同用户维度、第二证件已上传未审核）→ `403`/`40301` + 订单 0 行；批量混合车（`:149-179`）保持 `201` 且零押档 `deposit=0` → **落点 R7** | 要求 4 新增 zero 门槛 |
| `backend/handlers/deposit_waiver_1867_test.go:36-48`（`seed1867User` 夹具） | 只写身份证正/反面，无 `IdPhotoOther`；成功用例靠「类型 + 信用分 + 已审核」过判 | 默认写 `IdPhotoOther`（双证齐基线，见 D9）；「缺第二证件」改用新增 `seed1867UserNoSecondDoc` | D9 夹具口径（新四条要求 `id_photo_other` 非空） |
| `DEPOSIT_WAIVER_MIN_CREDIT` 环境变量用例（`setup1867Fixture` `:28`） | 设置阈值改变判定 | 该变量不再存在：删除 `t.Setenv`，并在 R6 断言生产代码 + `.env.example` 零引用 | 要求 2 删除环境变量 |
| `backend/handlers/second_doc_retire_3162_test.go:421`（被改签名函数的测试调用方） | `_, msg := checkDepositWaiverEligibility(db, docUser)`（双返回值） | `_, msg, _ := checkDepositWaiverEligibility(db, docUser)`（三返回值）；该用例 `WAIVER_*` 断言**一字不改** | D2 签名变更的编译适配（D10），非语义变更 |

> `TestCreateOrder_DepositWaiverGate` / `TestBatchCreateOrder_DepositWaiverGate` 的 reduced 档断言**不改期望**：
> 单件 forced payscore 仍只校验担保人（3a/3b 保持 40002）；批量 internal 段（4a）用户为 `other` 类型 + 已审核 +
> `credit=900` → 新口径下**资格通过**（D9 双证齐基线），该段改为断言「通过资格后由非法担保人返回 `40002`」；
> 「不合格 → `40301`」由**新增段 4a'**（`otherVerified=false` → `second_doc_not_verified`）承担，避免用例恒假。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 资格判定四条规则（含旧口径放行） | `backend/handlers/deposit_waiver.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3171.sh r1` | 9 组用户夹具：双证齐+实名+第二证件已审核、缺 front、缺 back、未实名、无第二证件、第二证件未审核、`credit=599`+学生证已审核、`other` 类型+已审核、用户不存在 | Backend（纯函数 + 测试库） | 合格组 `eligible=true` 且 `reasons=[]`；逐条负例返回对应 reason；`credit=599` 与 `other` 类型均**合格**；用户不存在 → 仅 `user_not_found` | `docs/evidence/3171/R1-eligibility-rules.txt` |
| R2 资格接口响应契约（新词表 + 删信用分字段） | `backend/handlers/deposit_waiver.go` | `bash scripts/verify-3171.sh r2` | 合格用户 / 缺第二证件用户 / 无本地档案（`profile_not_ready`）/ 未登录 | Backend HTTP | 合格 → 20000 + `eligible=true`；不合格 → `data.reasons` 为新集合；响应**不含** `credit_score`/`min_credit_score`，含 `id_card_ready`；无档案 → `profile_not_ready`；未登录 → 401/`40001` | `docs/evidence/3171/R2-eligibility-endpoint.txt` |
| R3 zero 档单品下单闸门（新门槛 + 零落库） | `backend/handlers/user_rental.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3171.sh r3` | 乐器全额押金 0；用户：全齐 / 无第二证件 / 第二证件未审核 / 缺身份证反面 / 未实名 | Backend HTTP | 全齐 → 201/20000、`deposit_tier=zero`、`deposit=0`；无第二证件与未审核 → 403/`40301` + `data.reasons` 对应 + 订单 0 行 + 文案含「第二证件」；缺反面/未实名 → 403/`40310`（实名门禁先拦，D4）+ 订单 0 行 | `docs/evidence/3171/R3-zero-gate-single.txt` |
| R4 zero 档批量下单闸门 + `waiverChecked` 缓存 | `backend/handlers/user_rental.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3171.sh r4` | 批量 2 件零押金乐器（不合格用户 / 合格用户 / 混合车：1 件零押金 + 1 件全押金） | Backend HTTP | 不合格 → 403/`40301`、0 单落库；合格 → 201 + 2 单 `deposit=0`；混合车全押金件不被零押金门槛影响；`user_rental.go` 内 `waiverChecked` 只缓存通过结果 | `docs/evidence/3171/R4-zero-gate-batch.txt` |
| R5 回归：full 档不受影响 + reduced internal 继承新资格 + 信用分不再参与 | `backend/handlers/user_rental.go`、`backend/handlers/deposit_waiver_3171_test.go` | `bash scripts/verify-3171.sh r5` | ①全押金 500 乐器 + 无第二证件用户（`deposit_tier` 缺省）②批量 `deposit_credit_path=internal` + 差额乐器 500/200 + 无第二证件用户 + 2 有效担保人 ③`credit_score=599` + 双证齐用户 + 零押金乐器 | Backend HTTP | ①20000 且 `deposit=500`、`tier=full`；②403/`40301`（internal 资格继承新规则，先于担保人）且 0 单；③20000、`tier=zero`、`deposit=0` | `docs/evidence/3171/R5-full-tier-regression.txt` |
| R6 旧词表/常量清零（生产代码口径）、编译冒烟、翻转与邻居用例全绿 | `backend/handlers/deposit_waiver.go`、`backend/handlers/deposit_waiver_1867_test.go`、`backend/handlers/second_doc_retire_3162_test.go`、`.env.example` | `bash scripts/verify-3171.sh r6` | ①零残留扫描范围 = 生产代码 `backend/**/*.go`（排除 `*_test.go`）与 `.env.example`（测试文件中的负例断言不计入）；②编译 `go build ./...`；③编译冒烟（全包 `-run '^$'`）；④定向执行翻转用例（`TestDepositWaiverEligibilityRules`、`TestDepositWaiverEligibilityEndpoint`、`TestCreateOrder_DepositWaiverGate`、`TestBatchCreateOrder_DepositWaiverGate`）与被改签名的邻居用例（`TestSecondDocRetire3162Waiver`） | Backend | ①`DEPOSIT_WAIVER_MIN_CREDIT`、`credit_below_threshold`、`identity_not_student_or_teacher`、`min_credit_score` 在生产代码与 `.env.example` 命中数 = 0（测试文件负例不计）；②`go build ./...` exit 0；③编译冒烟 exit 0；④翻转用例 exit 0 且 `SECOND_DOC_3162_EXIT=0` | `docs/evidence/3171/R6-cleanup-and-build.txt` |
| R7 既有零押档用例语义翻转（改名 + 第二证件未审核反例） | `backend/handlers/deposit_tiers_2321_test.go` | `bash scripts/verify-3171.sh r7` | ①改名后的单品零押档子测试（夹具用户双证齐 + 实名 + 第二证件已审核）②同文件新增反例（第二证件已上传未审核）③批量混合车（1 件差额 + 1 件零押金）④源码 `grep` 旧子测试名 | Backend | ①`201`/20000、`tier=zero`、`deposit=0`；②`403`/`40301` + 订单 0 行；③`201` 且零押档 `deposit=0`；④旧子测试名 `zero deposit instrument ignores requirements` 命中数 = 0 | `docs/evidence/3171/R7-legacy-tier-flip.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（输入/seed） | entry（生产入口） | artifact |
|--------|----------------------|-------------------|----------|
| R1 | `models.User{IdPhotoFront,IdPhotoBack,FaceVerified,IdPhotoOther,IdPhotoOtherVerified,CreditScore}` 9 组组合；含 `CreditScore=599` + `IdPhotoOtherType="student"` 与 `IdPhotoOtherType="work"` | `EvaluateDepositWaiverEligibility`（资格唯一判定） | `docs/evidence/3171/R1-eligibility-rules.txt` |
| R2 | 同上合格/不合格用户 + IAM sub 无本地行 + 空 sub | `GET /api/user/deposit-waiver/eligibility` | `docs/evidence/3171/R2-eligibility-endpoint.txt` |
| R3 | 乐器 `instruments.deposit=0`；5 个用户（全齐 / 无第二证件 / 第二证件未审核 / 缺反面 / 未实名） | `POST /api/user/orders`（`CreateOrder`） | `docs/evidence/3171/R3-zero-gate-single.txt` |
| R4 | 2 件 `deposit=0` 乐器 + 1 件 `deposit=500` 乐器；不合格/合格用户 | `POST /api/user/orders/batch`（`BatchCreateOrder`） | `docs/evidence/3171/R4-zero-gate-batch.txt` |
| R5 | 乐器 F `deposit=500`；乐器 R `deposit=500`/`deposit_reduced=200`；用户：无第二证件（+2 有效担保人）、`credit=599`+双证齐 | `CreateOrder` + `BatchCreateOrder`（`deposit_credit_path=internal`） | `docs/evidence/3171/R5-full-tier-regression.txt` |
| R6 | 生产代码（`backend/**/*.go`，排除 `*_test.go`）与 `.env.example`、定向用例集合（`TestDepositWaiverEligibilityRules`、`TestDepositWaiverEligibilityEndpoint`、`TestCreateOrder_DepositWaiverGate`、`TestBatchCreateOrder_DepositWaiverGate`、`TestSecondDocRetire3162Waiver`） | `scripts/verify-3171.sh` 内的 grep（生产代码口径）、`go build ./...`、编译冒烟、定向用例 | `docs/evidence/3171/R6-cleanup-and-build.txt` |
| R7 | `seedTierInstrument(deposit=0)` ×2（单品、批量混合车 reduced+zero）+ `seed1867User`（双证齐、`otherVerified=true`）与同维度 `otherVerified=false` 用户 | `POST /api/user/orders`、`POST /api/user/orders/batch`（`TestDepositTiers_2321_*` 经生产 handler） | `docs/evidence/3171/R7-legacy-tier-flip.txt` |

### Assertions

- R1：`ELIG_BASELINE=1`、`ELIG_FRONT_MISSING=1`、`ELIG_BACK_MISSING=1`、`ELIG_FACE_MISSING=1`、`ELIG_SECOND_MISSING=1`、
  `ELIG_SECOND_UNVERIFIED=1`、`ELIG_CREDIT_599_ELIGIBLE=1`、`ELIG_TYPE_WORK_ELIGIBLE=1`、`ELIG_USER_NOT_FOUND=1`。
  负例：`ELIG_CREDIT_599_ELIGIBLE` 变 0（信用分仍参与）→ 本行 FAIL；`work` 类型被判不合格 → FAIL；
  缺 front 时 reasons 不含 `id_card_photos_missing` → FAIL。
- R2：`EP_OK_CODE=20000`、`EP_OK_ELIGIBLE=1`、`EP_REASON_SET=1`、`EP_NO_CREDIT_SCORE=1`、`EP_NO_MIN_CREDIT=1`、
  `EP_ID_CARD_READY=1`、`EP_PROFILE_NOT_READY=1`、`EP_GUEST_CODE=40001`。
  负例：响应仍下发 `credit_score` / `min_credit_score` → 本行 FAIL；`profile_not_ready` 分支仍带 `min_credit_score` → FAIL。
- R3：`ZERO_OK_HTTP=201`、`ZERO_OK_TIER_IS_ZERO=1`、`ZERO_OK_DEPOSIT_YUAN=0`、`ZERO_SECOND_MISSING_CODE=40301`、
  `ZERO_SECOND_MISSING_REASON=1`、`ZERO_SECOND_UNVERIFIED_CODE=40301`、`ZERO_BLOCKED_ORDER_ROWS=0`、
  `ZERO_IDENTITY_GATE_CODE=40310`、`ZERO_MSG_HAS_SECOND_DOC=1`、`ZERO_MSG_NO_CREDIT_WORD=1`。
  负例：第二证件未审核仍放行（该 token 取值不是 40301）→ 本行 FAIL；文案出现「信用分」/「学生」→ FAIL；
  拦截后仍落库（`ZERO_BLOCKED_ORDER_ROWS>0`）→ FAIL。
- R4：`BATCH_ZERO_BLOCKED_CODE=40301`、`BATCH_ZERO_BLOCKED_ORDERS=0`、`BATCH_ZERO_OK_HTTP=201`、
  `BATCH_ZERO_OK_ORDERS=2`、`BATCH_MIXED_FULL_UNBLOCKED=1`、`WAIVER_CACHE_WIRED=1`。
  负例：批量某件不合规仍落库 → FAIL；混合车全押金件被门槛误拦 → FAIL；`waiverChecked` 缓存「失败」导致后续件不再校验 → FAIL。
- R5：`FULL_NO_SECOND_DOC_CODE=20000`、`FULL_NO_SECOND_DOC_DEPOSIT_YUAN=500`、
  `REDUCED_INTERNAL_NO_SECOND_CODE=40301`、`REDUCED_INTERNAL_NO_SECOND_ORDERS=0`、`CREDIT_599_ZERO_CODE=20000`。
  负例：full 档被零押金门槛误拦（该 token 取值不是 20000）→ FAIL；internal 路径绕过新资格 → FAIL。
- R6：`STALE_ENV_REF=0`、`STALE_CREDIT_REASON=0`、`STALE_TYPE_REASON=0`、`STALE_MIN_CREDIT_FIELD=0`、
  `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`FLIPPED_TESTS_EXIT=0`、`SECOND_DOC_3162_EXIT=0`。
  扫描口径：四个 `STALE_*` 只统计**生产代码**（`backend/**/*.go` 排除 `*_test.go`）与 `.env.example`；
  测试文件里的旧词表负例断言（`second_doc_retire_3162_test.go:388,419`、`deposit_waiver_1867_test.go:167`）不计入，
  也不得被删除（它们是「旧 key 零命中」的反证）。
  负例：任一 `STALE_*` 变 1 → FAIL；`go build` 非 0 → FAIL；`SECOND_DOC_3162_EXIT` 非 0（被改签名的邻居用例仍红）→ FAIL。
- R7：`TIER2321_ZERO_ELIGIBLE_HTTP=201`、`TIER2321_ZERO_ELIGIBLE_TIER_IS_ZERO=1`、
  `TIER2321_ZERO_ELIGIBLE_DEPOSIT_YUAN=0`、`TIER2321_ZERO_UNVERIFIED_CODE=40301`、
  `TIER2321_ZERO_UNVERIFIED_ORDERS=0`、`TIER2321_BATCH_MIXED_HTTP=201`、`TIER2321_LEGACY_NAME_GONE=1`。
  负例：第二证件未审核仍放行（`TIER2321_ZERO_UNVERIFIED_CODE` 取 201 或 20000）→ FAIL；拦截后仍落库
  （`TIER2321_ZERO_UNVERIFIED_ORDERS` > 0）→ FAIL；旧子测试名未改（`TIER2321_LEGACY_NAME_GONE` 变 0）→ FAIL；
  批量混合车被误拦（`TIER2321_BATCH_MIXED_HTTP` 取 403）→ FAIL。
- provenance：每条 artifact 首行 `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false`，末行 `RESULT: PASS`。
- negative：artifact 内不得出现 `RESULT: FAIL`、`FULL_SUITE_EXIT=`、`MISMATCH`。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3171.sh r1` | `docs/evidence/3171/R1-eligibility-rules.txt` | exit 0 + `verify_lib_finish` 对账（token 值相等） | `ELIG_BASELINE=1`、`ELIG_FRONT_MISSING=1`、`ELIG_BACK_MISSING=1`、`ELIG_FACE_MISSING=1`、`ELIG_SECOND_MISSING=1`、`ELIG_SECOND_UNVERIFIED=1`、`ELIG_CREDIT_599_ELIGIBLE=1`、`ELIG_TYPE_WORK_ELIGIBLE=1`、`ELIG_USER_NOT_FOUND=1` | 信用分或类型仍参与判定（`ELIG_CREDIT_599_ELIGIBLE` / `ELIG_TYPE_WORK_ELIGIBLE` 变 0）→ 本行 FAIL | dev |
| R2 | `bash scripts/verify-3171.sh r2` | `docs/evidence/3171/R2-eligibility-endpoint.txt` | exit 0 + `verify_lib_finish` 对账 | `EP_OK_CODE=20000`、`EP_OK_ELIGIBLE=1`、`EP_REASON_SET=1`、`EP_NO_CREDIT_SCORE=1`、`EP_NO_MIN_CREDIT=1`、`EP_ID_CARD_READY=1`、`EP_PROFILE_NOT_READY=1`、`EP_GUEST_CODE=40001` | 响应仍下发 `credit_score` / `min_credit_score`，或 `profile_not_ready` 分支带信用分字段 → FAIL | dev |
| R3 | `bash scripts/verify-3171.sh r3` | `docs/evidence/3171/R3-zero-gate-single.txt` | exit 0 + `verify_lib_finish` 对账 | `ZERO_OK_HTTP=201`、`ZERO_OK_TIER_IS_ZERO=1`、`ZERO_OK_DEPOSIT_YUAN=0`、`ZERO_SECOND_MISSING_CODE=40301`、`ZERO_SECOND_MISSING_REASON=1`、`ZERO_SECOND_UNVERIFIED_CODE=40301`、`ZERO_BLOCKED_ORDER_ROWS=0`、`ZERO_IDENTITY_GATE_CODE=40310`、`ZERO_MSG_HAS_SECOND_DOC=1`、`ZERO_MSG_NO_CREDIT_WORD=1` | 第二证件未审核仍放行，或拦截后落库，或文案含「信用分」「学生」→ FAIL | dev |
| R4 | `bash scripts/verify-3171.sh r4` | `docs/evidence/3171/R4-zero-gate-batch.txt` | exit 0 + `verify_lib_finish` 对账 | `BATCH_ZERO_BLOCKED_CODE=40301`、`BATCH_ZERO_BLOCKED_ORDERS=0`、`BATCH_ZERO_OK_HTTP=201`、`BATCH_ZERO_OK_ORDERS=2`、`BATCH_MIXED_FULL_UNBLOCKED=1`、`WAIVER_CACHE_WIRED=1` | 批量任一零押金件不合规仍落库，或全押金件被误拦，或缓存了失败结果 → FAIL | dev |
| R5 | `bash scripts/verify-3171.sh r5` | `docs/evidence/3171/R5-full-tier-regression.txt` | exit 0 + `verify_lib_finish` 对账 | `FULL_NO_SECOND_DOC_CODE=20000`、`FULL_NO_SECOND_DOC_DEPOSIT_YUAN=500`、`REDUCED_INTERNAL_NO_SECOND_CODE=40301`、`REDUCED_INTERNAL_NO_SECOND_ORDERS=0`、`CREDIT_599_ZERO_CODE=20000` | full 档被门槛误拦，或 internal 路径绕过新资格 → FAIL | dev |
| R6 | `bash scripts/verify-3171.sh r6` | `docs/evidence/3171/R6-cleanup-and-build.txt` | exit 0 + `verify_lib_finish` 对账（扫描范围 = 生产代码 `backend/**/*.go` 排除 `*_test.go`，加 `.env.example`） | `STALE_ENV_REF=0`、`STALE_CREDIT_REASON=0`、`STALE_TYPE_REASON=0`、`STALE_MIN_CREDIT_FIELD=0`、`BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0`、`FLIPPED_TESTS_EXIT=0`、`SECOND_DOC_3162_EXIT=0` | 旧词表/常量仍残留在生产代码或 `.env.example`，或编译失败，或翻转用例仍红，或被改签名的邻居用例未跑通 → FAIL | dev |
| R7 | `bash scripts/verify-3171.sh r7` | `docs/evidence/3171/R7-legacy-tier-flip.txt` | exit 0 + `verify_lib_finish` 对账 | `TIER2321_ZERO_ELIGIBLE_HTTP=201`、`TIER2321_ZERO_ELIGIBLE_TIER_IS_ZERO=1`、`TIER2321_ZERO_ELIGIBLE_DEPOSIT_YUAN=0`、`TIER2321_ZERO_UNVERIFIED_CODE=40301`、`TIER2321_ZERO_UNVERIFIED_ORDERS=0`、`TIER2321_BATCH_MIXED_HTTP=201`、`TIER2321_LEGACY_NAME_GONE=1` | 第二证件未审核仍放行，或拦截后落库，或旧子测试名仍在，或批量混合车被误拦 → FAIL | dev |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 测试库 + 真实 `EvaluateDepositWaiverEligibility`（`-run` 定向用例，token 由用例输出） |
| R2 | runtime | httptest 生产路由 + 生产 handler |
| R3 | runtime | httptest 生产路由 + 生产 handler + DB 落库断言 |
| R4 | runtime | 同 R3（批量入口）+ 源码结构断言 `waiverChecked` |
| R5 | runtime | 同 R3（full / internal / credit 三组） |
| R6 | static | 生产代码零命中扫描（排除 `*_test.go`）与 `.env.example` 扫描、`go build ./...`、编译冒烟（`-run '^$'`）、定向用例执行（含被改签名函数的邻居用例 `TestSecondDocRetire3162Waiver`） |
| R7 | runtime | httptest 生产路由 + 生产 handler（`-run 'TestDepositTiers_2321'`）+ 源码旧子测试名零命中扫描 |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3171/R1-eligibility-rules.txt` | `# build=1.0.<fix 短码> # commit=<fix sha> # dirty=false` |
| `docs/evidence/3171/R2-eligibility-endpoint.txt` | 同上 |
| `docs/evidence/3171/R3-zero-gate-single.txt` | 同上 |
| `docs/evidence/3171/R4-zero-gate-batch.txt` | 同上 |
| `docs/evidence/3171/R5-full-tier-regression.txt` | 同上 |
| `docs/evidence/3171/R6-cleanup-and-build.txt` | 同上 |
| `docs/evidence/3171/R7-legacy-tier-flip.txt` | 同上 |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Input Truth & Tool Preflight

- Source of truth：`origin/develop`（124837a39，含 #3162 合入）+ Issue #3171 正文要求 1–6/验收/语义翻转表 + 父任务 #3163 要求 2/3；
  依赖契约的唯一来源是 #3170（`requires_assessment` 等，已 `CLOSED`/`status:done`），本单不重新定义。
- 端点注册核对（只读 `backend/main.go`）：
  - `backend/main.go:741` → `userOptionalAuth.POST("/user/orders", userRentalHandler.CreateOrder)`
  - `backend/main.go:755` → `userOptionalAuth.POST("/user/orders/batch", userRentalHandler.BatchCreateOrder)`
  - `backend/main.go:820` → `userOptionalAuth.GET("/user/deposit-waiver/eligibility", handlers.GetDepositWaiverEligibility)`
  → 三条目标端点均为完整 `/api/...` 路径已注册，本单不新增端点。
- 签名波及面核对（`grep -rn "checkDepositWaiverEligibility" --include=*.go backend/`）：
  生产代码 = 定义 `deposit_waiver.go:97` + 调用 `user_rental.go:400`；测试代码 = `second_doc_retire_3162_test.go:421`
  一处双返回值调用（D10）。`MinCreditScore` 的测试消费点只有 `deposit_waiver_1867_test.go:137`（已登记）。
  `seed1867User` 的 5 个调用文件均在既有 `### Files` 或不受影响（D9 只改夹具默认值，不改签名）。
- 零残留扫描口径（Rev 3 锁定）：`STALE_*` 只统计生产代码（`backend/**/*.go` 排除 `*_test.go`）与 `.env.example`；
  当前测试侧命中 `identity_not_student_or_teacher` 的 3 处（`second_doc_retire_3162_test.go:388,419`、
  `deposit_waiver_1867_test.go:167`）全部是「旧 key 不得出现」的负例断言，保持不动。
- 字段/枚举核对：`backend/models/models.go:38-51` 的 `id_photo_front/back/other`、`id_photo_other_verified`、
  `face_verified` 均为既有列（`varchar(500)` / `bool`），本单**不新增列、不改表**；`users.credit_score` 列保留
  （`iam_proxy.go:626`、用户管理仍在写），只删除资格判据与对外下发。
- reason 词表核对：`id_card_photos_missing` / `face_not_verified` / `second_doc_missing` / `second_doc_not_verified` /
  `profile_not_ready` / `user_not_found` 与 #3172 已 accept 的前端词表（`docs/evidence/3172/plan.md` D5）逐字一致。
- 消费点核对：`grep -rn "min_credit_score\|credit_score" frontend-mobile/src frontend-pc/src` → 前端**不消费**资格接口的
  两个信用分字段（`frontend-pc/src/pages/admin/face-review/index.jsx` 用的是审核记录里的 `id_photo_other_verified`），
  删除对外字段不产生前端回归。
- 工具前置：PostgreSQL 测试库由环境提供（`POSTGRES_HOST/PORT/USER/PASSWORD`、`TUNELOOP_TEST_DB`），不可达时
  runner 以非 0 退出（禁止 skip）；重命令（`go build ./...` / `-run` 定向用例）经
  `~/.config/opencode/scripts/heavy-run.sh --scope host`（#2651，锁只覆盖单条命令）。
- 工具盲区：`grep` 零命中扫描不区分注释与代码，且 Rev 3 起**只覆盖生产代码 + `.env.example`**（测试文件负例断言不计入，
  见 §现状核对「签名波及面」）；该扫描只证明「仓库级零残留」，语义正确性由 R1–R5 的运行时断言承担；
  `go build ./...` 不覆盖测试文件编译，故 R6 另跑 `-run '^$'` 编译冒烟；`go test -run` 未命中时仍 exit 0，
  故 D10 的邻居用例单独输出 `SECOND_DOC_3162_EXIT`，不以 `FLIPPED_TESTS_EXIT` 笼统代替。
- 拒绝损坏输入：`instruments.deposit` 为 NULL 时沿用既有解析（回落定价），不因本单改变；`id_photo_*` 为空串与 NULL
  等价处理（`== nil || *v == ""`），不得因空串放行。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的处理 |
|--------|--------|----------|----------------|
| D1 资格四条 = 身份证正反 + 实名 + 第二证件已上传且已审核 | Owner（Issue 要求 1）+ Architect | Issue 要求 1 明文四条；`#3172` 已按同一词表 accept | 已锁定（R1 全矩阵）；如需增加/减少条件须新计划 |
| D2 zero 档拦截码 = `40301`（HTTP 403 + `data.reasons`） | Owner（Issue 要求 4）+ Architect | Issue 要求 4 明文 `40301`，与既有 `checkDepositWaiverEligibility` 一致；`40302` 已被 middleware 占用 | 已锁定（R3/R4）；若 Owner 改要 `40313`/`40310`，需同步改 `#3172` 词表与 `#3166` 计划，另立新 revision |
| D3 实名门禁 `40310` 保持先于档位解析，不回退为 `40301` | Architect | 后移会改变 full/reduced 的错误优先级（跨档位行为变更）；`40310` 已带机器可读 `reasons` | 已锁定（R3 断言 `ZERO_IDENTITY_GATE_CODE=40310`）；若要求 zero 一律 `40301`，另立刻意变更单 |
| D4 对外删除 `credit_score` / `min_credit_score`，保留 `identity_type`（只读）与 `id_photo_other_verified`，新增 `id_card_ready` | Architect | Issue 要求 3「二选一」；前端零消费（§Input Truth） | 已锁定（R2）；若要求保留只读信用分，改 R2 期望值需先修订计划 |
| D5 zero 档判据 = `resolveDepositTier` 结果（`full ≤ 0`），不看请求 `deposit_tier` 字符串 | Architect（沿用 #3161 D3 / #2357） | 批量混合车不得绕过；请求字符串可伪造 | 已锁定（R4 混合车用例） |
| D6 `waiverChecked` 只缓存「通过」结果 | Architect（沿用 #3161 对 `secondDocChecked` 的口径） | 缓存失败结果会让后续件跳过校验 | 已锁定（R4 负例） |
| D7 与 #3161/#3166 的 hunk 归属与码值差异按 `## Cross-Issue Coordination` 执行；`deposit_waiver.go` 以本条最终定稿 | Architect（裁定），Owner 可复核 | 本条与父任务 #3163 为最新（19:37）Owner 裁定；full 档不受影响由本条验收反例锁定 | 若 Owner 判定 #3166 的「全档位双证」优先，本条 R5 首行改为 40310/`40301` 拦截 → 需新 revision（会与父任务「全额：不变」冲突） |
| D8 文档同步由 `#3173` 执行，本单只在 `## Core Update` 登记口径 | Architect + Owner（父任务要求 5） | 父任务把文档拆为独立子任务，避免核心文档在实现单内漂移 | 若 Owner 要求实现单内同步，则本单 Files 追加四份核心文档并重跑 plan-lint |

## Core Update（`[Core Update Required]`，执行单 #3173）

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | `:3277` 免押资格 = 实名 + `student/teacher` + 信用分；`:3285/3294` reasons 含 `identity_not_student_or_teacher` / `credit_below_threshold` | 改为四项双证判定 + 新 reason 集合（6 个）+ 响应字段（删 `credit_score`/`min_credit_score`，加 `id_card_ready`）+ 下单 `40301` 拦截语义 | 要求 1–4 |
| `docs/spec/features.md` | 押金/信用模型仍写「内部信用分 600 为硬门槛」 | 注明「内部信用分不参与免押判定」「零押金 = 身份证+第二证件」 | 要求 2 |
| `docs/spec/ui/ui.md` | 资格条件文案含学生/教师/信用分 | 改为身份证 + 第二证件口径 | 要求 2 |
| `docs/cases/lease.md` | 三联流程按旧资格描述 | 零押金门槛与拦截原因更新 | 要求 1–4 |

> 上述四份由 `#3173` 执行；本单不修改核心文档，避免与 `#3173` 同文件并发。

## Out of Scope

- 前端跳转/入口/文案（`#3172`）；本单不改 `frontend-mobile/**`、`frontend-pc/**`。
- 文档同步（`#3173`）：`docs/spec/api/api.md`、`docs/spec/features.md`、`docs/spec/ui/ui.md`、`docs/cases/lease.md`。
- 评测停用开关与能力位（`#3170`）：`credit_assessment.enabled`、`requires_assessment`、评测端点 `40002`。
- 差额（reduced）档的担保人/担保书/推荐信规则本身（另立 Issue）；本单只让 internal 路径继承新资格函数。
- 第二证件类型退役的完整链路（上传契约、注册/资料页、审核端只读、介绍信/推荐信退役）——由 #3162 负责；
  本单只在资格判定中不再读 `id_photo_other_type`。
- 证件变更导致的实名/资格失效链路与系统消息——由 #3161 / #3166 负责；本单不动 `user_onboarding.go`。
- `users.credit_score` 列的删除或数据迁移、`backend/internal/service/lease.go` 的独立信用阈值（不属免押判定）。
- 把实名门禁（40310）后移或与 40301 合并的刻意变更（见 D3）。

## Dependencies

- #3170

## Files（变更文件清单）

- `backend/handlers/deposit_waiver.go`
- `backend/handlers/user_rental.go`
- `backend/handlers/deposit_waiver_1867_test.go`
- `backend/handlers/deposit_waiver_3171_test.go`
- `backend/handlers/deposit_tiers_2321_test.go`
- `backend/handlers/second_doc_retire_3162_test.go`
- `.env.example`
- `scripts/verify-3171.sh`
- `docs/evidence/3171/plan.md`
- `docs/evidence/3171/evidence.json`
- `docs/evidence/3171/pre-ready-3171.json`
- `docs/evidence/3171/R1-eligibility-rules.txt`
- `docs/evidence/3171/R2-eligibility-endpoint.txt`
- `docs/evidence/3171/R3-zero-gate-single.txt`
- `docs/evidence/3171/R4-zero-gate-batch.txt`
- `docs/evidence/3171/R5-full-tier-regression.txt`
- `docs/evidence/3171/R6-cleanup-and-build.txt`
- `docs/evidence/3171/R7-legacy-tier-flip.txt`

### Workload

- Size: M
- Basis: 2 个实现文件（1 个函数改写、2 处下单闸门）、2 个既有测试改写（`deposit_waiver_1867_test.go` 含 D9 夹具口径、`deposit_tiers_2321_test.go` 含改名与反例）、1 个既有测试的编译适配（`second_doc_retire_3162_test.go` 一行返回值元数，D10）、1 个新测试文件、`.env.example` 与 runner 各 1、7 条证据行（全部为测试库 httptest，无 migration、无前端、无新端点）
- Confidence: high

Model: DeepSeek V4.1 Flash 1017




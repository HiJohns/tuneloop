## Accepted Plan (Rev 3) — #2942 类级闸补第三形态：`"message": "<CJK 前缀>" + err.Error()` 拼接

Tags: bug, code:shell, doc

> **Rev 3 修订原因（escalation `plan_gap`，#2942 comment 2026-12-03T04:37:24Z）**
>
> Rev 2 §5 的 `R5` 命令把日志前缀 `[Banner]` / `[MallImage]` / `[Appeal]` / `[Guarantor]` /
> `[Ownership]` / `[Renewal]` 直接写进 `grep -e`，在 BRE 下 `[...]` 是**字符类**而非字面方括号，
> 因此永远匹配不到代码里逐字存在的 `log.Printf("[Banner] create failed: %v", err)`，契约期望
> `2/2/3/4/1/1` 与命令自洽性为 0（不可满足的合同）。Rev 3 **只修这一行命令**：11 个 `-e` 图案改为
> 转义方括号（Option A），其余 R1–R4 / R6–R8 的行、断言、期望值、D5/D10 锁定文案与日志前缀
> **逐字不变**，代码与 Files 清单不变，Size 维持 L。
>
> **本地自洽性实证（Architect 侧，轻命令）**：以合成样本回放同一命令
> `grep -Hc -e '[Banner] create failed' …` → `banner.go:0 / guarantor.go:0`（exit 1，缺陷复现）；
> 改为转义 `grep -Hc -e '\[Banner\] create failed' …` → `banner.go:2 / guarantor.go:4`（exit 0，
> 与契约一致）；`grep -F -Hc` 等价。因此选择 Option A（转义），不引入 `-F` 的新语义差异。
>
> **实现侧状态提示（供 `/work`）**：上一轮 `wt-2942` 的未提交改动已随 worktree 一起丢失
> （`git worktree list` 无 `wt-2942`、无 `issue-2942` 本地/远端分支、无 `docs/evidence/2942/`）。
> 本计划**不假设任何既有未提交改动**，`/work` 从 `origin/develop` 重新落地 C1/C2/C4/C5 与全部证据行。
>
> **Rev 2 修订原因（escalation `fixture_mismatch`，#2942 comment 2026-12-03T04:21:52Z）**
>
> Rev 1 的开工基线复核建立在 `07d6be1f6`（13 行）上；本单 claim base 已推进到 `3a06c5c34`，
> 期间 #2827 的三个提交（`427b66f09` / `c50378aad` / `158b2f2ce`）把 13 条英文 message
> 翻成「中文前缀 + `err.Error()`」，正是本闸的盲区形态。因此 Rev 1 的 §0/§1/C2/C3/Files
> 与 R2/R3 期望值全部失配。Rev 2 按 base 实测重定账。
>
> **Reconciliation（与 Escalation Packet 的数字对齐）**：Packet 报「22 行 / `NEW_EXPR` 记 11」，
> 其测量点在 `banner.go`/`mall_image.go` 的 4 处**已改好之后**（26−4=22）；base 原树实抓
> 为 **26 行 / 17 行风险 / 15 个唯一键 / 9 个文件**（本文件 §0 逐行列出）。Rev 2 按 **base 原树**
> 记账（R3 修前红 = 15 键），修后归零（R2）不受影响。结构判定（Option A）不变。

> **Architect 裁定摘要**
>
> 1. **盲区确认（实测）**：`scripts/scan-ascii-messages.sh` 的两条路径都放过「CJK 前缀 + 上游原文」拼接：
>    ① 字面量扫描 `collect()` 用 `"message": *"[^"]*"` 取到前缀，`has_cjk` 为真 → `continue`；
>    ② 表达式扫描 `collect_expr()` 的 `extract_value()` 见到首字符是 `"` 直接返回 `'literal'` → 主循环
>    `continue`。因此 `"创建横幅失败：" + err.Error()` 既不入字面量基线，也不入表达式基线。
> 2. **口径（新增仅一种形态，不放宽既有语义）**：仅当值**以含 CJK 的字符串字面量开头、紧跟 `+`** 时，
>    才把整段视为表达式并按 `RISK_RE`（`\.Error\b` / `string(` / 整词 `err`/`errs`）判定。
>    - ASCII 前缀拼接（`"failed to x: " + err.Error()`）**维持现状**：仍只由字面量基线计数，
>      **不**重复计入表达式基线（否则一次改动会把上百条既有行变成 `NEW_EXPR`，属于制造噪音）。
>    - 纯字面量、以及「CJK 字面量 + 非风险变量」（`"乐器 " + item.InstrumentID + " 暂不可租"`）仍放行。
> 3. **豁免一处已裁定的透传**：`"创建用户失败（IAM）：" + iamErrorMessage(err)`（`user_staff.go:454/769`）
>    是 #2243 的显式决议（IAM 4xx 保留可读 message，不再一律 500）。`iamErrorMessage` 是 mapper 而不是
>    `err` 转换，按 `EXEMPT_RE` 同族显式豁免（`CONCAT_EXEMPT_RE`），并在闸门头注释登记（若 Owner 要收敛
>    该文案，另立 Issue）。
> 4. **真实存量按「修掉」而非「入基线」处理（Option A）**：新判定在 base `3a06c5c34` 上命中
>    **17 行 / 15 键 / 9 个文件**（§0 #6–#22）。这 17 行是本单新增判定暴露出来的真实缺陷，
>    **随本单一并收敛**（改中文可行动文案 + `log.Printf` 原始错误），**不写进基线**；
>    本单**不改动任何基线文件**（零债务增长，`NEW/NEW_EXPR/NEW_ASCII` 语义不变）。
> 5. **不拆分（D9）**：闸门新增判定与「修干净」必须**同一提交落地**——只落闸门 → develop 的
>    `--check` 立即变红阻塞后续批次；只落文案 → 盲区仍在。9 个文件的改动是**机械同形收敛**
>    （每处 = 1 行文案 + 1 行日志），不构成新工作流，故不拆 Follow-up。
> 6. **证据形态**：`--self-test` 夹具（含**逐字取自** `banner.go:93` 的真实历史样本）+ 修前树
>    `--check` 红（`NEW_EXPR=15`）+ 修后 `--check` 绿（`0/0/0`），构成「真实历史样本红/绿对照」。

### 0. 现状判定（base `3a06c5c34` = `origin/develop`，逐行实测）

`grep -rnP '"message":\s*"[^"]*[\x{4e00}-\x{9fff}][^"]*"\s*\+' backend/handlers backend/middleware`
（排除 `_test.go`）= **26 行**：17 行风险（15 键，本单修掉）+ 2 行 mapper 豁免 + 7 行非风险变量。

| # | 位置 | 现状（逐字） | HTTP/code | 新判定下的结果 |
|---|---|---|---|---|
| 1 | `scripts/scan-ascii-messages.sh:70` | `PATTERN='"message": *"[^"]*"'` | — | 只匹配字面量前缀，值后若接 `+` 不再参与判定 |
| 2 | `scripts/scan-ascii-messages.sh:83-88` | `has_cjk "$message"` → `continue` | — | CJK 前缀被跳过 |
| 3 | `scripts/scan-ascii-messages.sh:139-160` | `extract_value()`：首字符 `"` → `return None, 'literal'` | — | 拼接整段被丢弃（**盲区根因**） |
| 4 | `scripts/scan-ascii-messages.sh:178-186` | 主循环 `if err == 'literal': continue` | — | 同上 |
| 5 | `scripts/scan-ascii-messages.sh:169` | `RISK_RE = \.Error\b|string(|\berrs?\b`；`EXEMPT_RE = ^bindmsg\.(Message|MessageScoped)\(` | — | 判定规则复用点 |
| 6 | `backend/handlers/banner.go:93` | `"message": "创建横幅失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 7 | `backend/handlers/banner.go:166` | `"message": "更新横幅失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 8 | `backend/handlers/mall_image.go:77` | `"message": "创建商城图片失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 9 | `backend/handlers/mall_image.go:137` | `"message": "更新商城图片失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 10 | `backend/handlers/appeal.go:344` | `"message": "处理申诉失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 11 | `backend/handlers/appeal.go:557` | `"message": "创建申诉失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 12 | `backend/handlers/appeal.go:684` | `"message": "更新定损单失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 13 | `backend/handlers/face_verify.go:62` | `"message": "获取人脸核身凭证失败：" + err.Error()`（L59 已 `log.Printf`） | 500/50001 | 红 → 修（日志保留） |
| 14 | `backend/handlers/face_verify.go:117` | `"message": "获取人脸核身结果失败：" + err.Error()`（L114 已 `log.Printf`） | 500/50003 | 红 → 修（日志保留） |
| 15 | `backend/handlers/guarantor.go:36` | `"message": "同步用户信息失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 16 | `backend/handlers/guarantor.go:62` | 同上（`CreateGuarantor`） | 500/50000 | 红 → 修 |
| 17 | `backend/handlers/guarantor.go:121` | 同上（`DeleteGuarantor`） | 500/50000 | 红 → 修 |
| 18 | `backend/handlers/guarantor.go:180` | `"message": "证件识别失败：" + err.Error()`（无日志；**HTTP 200 / code 20000**，靠 `data.available=false` 降级） | 200/20000 | 红 → 修 |
| 19 | `backend/handlers/ownership.go:104` | `"message": "过户失败：" + err.Error()`（无日志） | 500/50000 | 红 → 修 |
| 20 | `backend/handlers/renewal.go:401` | `"message": "创建支付记录失败：" + err.Error()`（无日志；`fail_reason` 已落库） | 500/50000 | 红 → 修 |
| 21 | `backend/handlers/repair_service.go:1664` | `"message": "退款失败，维修单仍保持开启可重试：" + err.Error()`（已 `log.Printf`） | 502/50200 | 红 → 修（日志保留） |
| 22 | `backend/handlers/user_settlement.go:1882` | `"message": "退款失败：" + err.Error()`（已 `log.Printf`） | 500/50000 | 红 → 修（日志保留） |
| 23 | `backend/handlers/user_staff.go:454/769` | `"message": "创建用户失败（IAM）：" + iamErrorMessage(err)` | 400/40010 | 命中但**豁免**（#2243，D3） |
| 24 | `backend/handlers/user_rental.go:1056/1072/1166/1180/1185/1196` | `"乐器 " + item.InstrumentID + " …"` | 400/40900 | 不含风险表达式 → 放行 |
| 25 | `backend/handlers/gift_policies.go:159` | `"乐币抵扣比例必须在 0~" + strconv.FormatFloat(...)` | 400 族 | 放行 |
| 26 | `docs/spec/api/api.md` §1.3 | 表达式形态只写 `<expr>.Error()` / `string(...)` | — | 需补拼接形态（Core Update） |

> 统计口径提醒：Escalation Packet 的「22 行」是 `banner/mall` 4 处已改后的行数（26−4）；
> Packet 的 11 是同样条件下剩下的**唯一键**数（15−4=11，`guarantor.go` 的 3 行同名文案
> 合并为 1 键）。base 原树 = 26 行 / 17 风险行 / 15 键，与本表一致。

### 1. Input Truth & Tool Preflight

- **Source of truth**：闸门 = `scripts/scan-ascii-messages.sh`（`--check/--report/--update-baseline/--self-test`）；
  基线 = `docs/ops/ascii-message-baseline.txt` + `docs/ops/ascii-message-expr-baseline.txt`；
  文案政策 = `docs/spec/api/api.md` §1.3（「5xx 固定文案，禁拼接 `err.Error()`，诊断只进日志」+ #2771 段）。
- **开工基线复核**（任一不符 → `PRECONDITION_FAIL`，写 `root_cause: fixture_mismatch` 的 escalation packet，先回 Architect）：
  1. `bash scripts/scan-ascii-messages.sh --check` 在 claim base 上 **exit 0**（`NEW=0 NEW_EXPR=0`）；
  2. `bash scripts/scan-ascii-messages.sh --report` 的 `EXPR_BASELINE_ROWS` = 基线文件数据行数（当前 **25**）；
  3. `grep -rnP '"message":\s*"[^"]*[\x{4e00}-\x{9fff}][^"]*"\s*\+' backend/handlers backend/middleware`
     （排除 `_test.go`）= **26 行**，且按文件为 `appeal 3 / banner 2 / face_verify 2 / gift_policies 1 /
     guarantor 4 / mall_image 2 / ownership 1 / renewal 1 / repair_service 1 / user_rental 6 /
     user_settlement 1 / user_staff 2`；
  4. 其中 `.Error()` 拼接 = **17 行 / 15 键 / 9 文件**（§0 #6–#22）；
  5. 基线文件内容未被本单改动（`git diff --stat docs/ops/` 为空）。
- **损坏输入拒绝**：`--check` 在 base 上非 0（其他批次已把新行推入）→ 先同步 `origin/develop` 并重跑；
  26 行或 17 行计数变化 → 写 escalation packet（`fixture_mismatch`）+ 逐条登记，**不得自行改期望值**。
- **工具盲区（显式登记，写入闸门头注释）**：
  1. 拼接形态只在**首段是含 CJK 的字面量**时判定；`x + "中文：" + err.Error()`（首段为变量）本来就走表达式路径，不受影响；
  2. `iamErrorMessage(err)` 一类「mapper 透传」按 D3 豁免，属于**已知英文外溢点**（#2243 决议）；
  3. 纯 ASCII 前缀拼接不重复计入表达式基线（D2），其冻结仍由字面量基线承担；
  4. 首段字面量之后的下一个非空白字符不是 `+`（如 `,` / `}`）时仍按 `literal` 处理（纯字面量语义不变）；
  5. 不新增解析器/不引入 AST：仍用同一 `extract_value` 状态机。
- **重命令**：`go build ./...`、`go test ./handlers -run '^$'` 经 `scripts/heavy-run.sh`（host 锁）；
  `bash -n`、`grep`、`gofmt -l`、`scan-ascii-messages.sh` 为秒级轻命令，直跑。

### 2. 变更点

| # | 文件 | 变更 |
|---|---|---|
| C1 | `scripts/scan-ascii-messages.sh` | ① `extract_value()` 增加「首段字面量」分支：解析完该字面量后跳过空白，若下一个非空白字符是 `+` **且该字面量含 CJK** → 以字面量起点作为表达式起点继续原有状态机（返回 kind=`concat`）；否则维持原语义（返回 `'literal'`）。② 风险判定：`concat` 形态用同一 `RISK_RE`；`iamErrorMessage(` 加入 `CONCAT_EXEMPT_RE`，`bindmsg.Message*` 豁免不变。③ 头注释补第 3 形态口径、豁免登记、盲区 1–5（§1）。 |
| C2 | 17 处文案 + 13 处新日志（9 文件） | 按 §0 #6–#22 与 D5/D10 的**锁定文案**逐行替换：`message` 改为固定中文（不含 `err.Error()`），同一失败分支补 `log.Printf` 输出原始错误；HTTP 状态与 `code` **一律不变**。已带日志的 4 处（`face_verify.go:62/117`、`repair_service.go:1664`、`user_settlement.go:1882`）只改文案，日志行保留。 |
| C2a | `backend/handlers/banner.go` | `:93` / `:166`（D5 文案 1–2 + D10 日志 1–2） |
| C2b | `backend/handlers/mall_image.go` | `:77` / `:137`（D5 文案 3–4 + D10 日志 3–4） |
| C2c | `backend/handlers/appeal.go` | `:344` / `:557` / `:684`（D5 文案 5–7 + D10 日志 5–7） |
| C2d | `backend/handlers/face_verify.go` | `:62` / `:117`（D5 文案 8–9；日志已存在，不改日志） |
| C2e | `backend/handlers/guarantor.go` | `:36` / `:62` / `:121` / `:180`（D5 文案 10–11 + D10 日志 8–9；**新增 `"log"` import**） |
| C2f | `backend/handlers/ownership.go` | `:104`（D5 文案 12 + D10 日志 10；**新增 `"log"` import**） |
| C2g | `backend/handlers/renewal.go` | `:401`（D5 文案 13 + D10 日志 11；`fail_reason` 落库逻辑不动） |
| C2h | `backend/handlers/repair_service.go` | `:1664`（D5 文案 14；日志已存在） |
| C2i | `backend/handlers/user_settlement.go` | `:1882`（D5 文案 15；日志已存在） |
| C4 | `scripts/scan-ascii-messages.sh`（self-test 段） | 新增 7 个夹具目录与 token（§6 R1），并把新 token 纳入最终 `SELFTEST_EXIT` 判定；既有 10 token 语义不变。 |
| C5 | `docs/spec/api/api.md` | §1.3 的表达式形态枚举补 `"message": "<CJK 前缀>" + err.Error()` 拼接（`#2942`），并注明「ASCII 前缀拼接仍由字面量基线冻结，不重复计入表达式基线」。 |

### 3. 语义变更：被翻转 / 保持的既有断言

| # | 断言 / 行为 | 现状 | 结论 | 依据 |
|---|---|---|---|---|
| F1 | `"message": <expr>` 判定（`RISK_RE`/`EXEMPT_RE`/`PARSE_ERROR`） | 已定义 | **保持**（逐字不改正则） | #2866/#2887 冻结口径 |
| F2 | 字面量路径 `collect()`（含 CJK 跳过） | 已定义 | **保持**（不动 `PATTERN`/`has_cjk`） | 避免字面量基线抖动 |
| F3 | ASCII 前缀拼接（全仓 ~200 处）计入**字面量**基线 | 计入 | **保持**（不双计） | D2：避免一次改动产生上百 `NEW_EXPR` |
| F4 | `--self-test` 既有 10 个 token 与最终条件 | 全绿 | **保持**并追加 7 个新 token | 不放松自检 |
| F5 | §0 #6–#22 的 17 行 `message`（中文前缀 + `err.Error()`） | 现网直出上游英文 | **翻转**为固定中文文案 + 原始错误仅进日志 | api.md §1.3（5xx 固定文案）/ #2771 段 |
| F6 | `iamErrorMessage(err)` 透传（`user_staff.go:454/769`） | 命中但不豁免 | **保持并显式豁免**（闸门 + D3） | #2243 决议 |
| F7 | `--update-baseline` / 两份基线文件 | 存量冻结 | **不改基线**（零债务增长） | D4 |
| F8 | 既有测试对 §0 #6–#22 文案的断言 | **无**（`grep -rn` 覆盖 `backend/**_test.go`：仅命中 `rental_settlement_matrix_2268_test.go:595` 的「退款失败必须显式返回错误」——那是 `require.Error` 的断言消息，不是响应文案） | **无需翻转断言**；新增文案由 R2/R6 覆盖 | 本单不产生「旧断言写死旧文案」的红绿风险 |
| F9 | §0 #6–#22 的 HTTP 状态与业务 `code` | 500/50000、500/50001、500/50003、502/50200、200/20000 | **保持**（只改 `message`） | api.md「不得借文案收敛改码」 |
| F10 | `renewal.go:401` 的 `record.FailReason`（落库原始错误） | 写入 `err.Error()` | **保持**（非用户可见 `message`，是运维诊断字段） | D4 只约束 `message` |

### 4. Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 夹具自检：新增「CJK 前缀 + 上游原文」红样本与 4 类放行样本 | `scripts/scan-ascii-messages.sh` | `bash scripts/scan-ascii-messages.sh --self-test` | 修后工作树；7 个新夹具目录（真实历史样本、`string(...)`、ASCII 前缀表达式、ASCII 前缀字面量、非风险变量、豁免 mapper、纯字面量拼接） | bash + python3（仓库内工具） | 18 个 token 全为期望值、`SELFTEST_EXIT=0`（§5 R1 逐条列出） | R1 |
| R2 修后仓库闸门绿（无基线增长） | `scripts/scan-ascii-messages.sh` | `bash scripts/scan-ascii-messages.sh --check` | 修后 HEAD（干净树） | 仓库 | exit 0；`NEW=0`、`NEW_ASCII=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`；两份基线文件 `git diff` 为空 | R2 |
| R3 真实历史样本修前红（17 行 / 15 键 / 9 文件） | `backend/handlers/banner.go`、`backend/handlers/mall_image.go`、`backend/handlers/appeal.go`、`backend/handlers/face_verify.go`、`backend/handlers/guarantor.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go`、`backend/handlers/repair_service.go`、`backend/handlers/user_settlement.go` | 用 `git merge-base origin/develop HEAD` 导出修前 `backend/handlers` 到 `tmp/2942-prefix`，再以 `ASCII_SCAN_ROOT` 跑 `--check` | 修前树（分支基线）+ 修后闸门 | 仓库 | `NEW_EXPR=15`（base 3a06c5c34 实测；漂移按 §1/D11 回 Architect），明细含全部 9 个文件；`PARSE_ERROR=0`；`NEW_ASCII=0` | R3 |
| R4 API 文档口径（Core Update） | `docs/spec/api/api.md` | `grep -n '2942' docs/spec/api/api.md` | 修后工作树 | 文档 | 命中 1 行，含 `#2942`、`拼接`、`+ err.Error()`、`原始错误只进日志` | R4 |
| R5 13 处新增日志 + gofmt | `backend/handlers/banner.go`、`backend/handlers/mall_image.go`、`backend/handlers/appeal.go`、`backend/handlers/guarantor.go`、`backend/handlers/ownership.go`、`backend/handlers/renewal.go` | 按 D10 锁定前缀 `grep -Hc`（BRE 方括号按 `\[...\]` 转义，见 D12）+ `gofmt -l`（9 文件） | 修后工作树 | 后端源码 | 逐文件 `2/2/3/4/1/1`（合计 13）；`gofmt` 段为空 | R5 |
| R6 15 条锁定文案逐文件计数（17 行） | D5 的 9 个 handler 文件 | 15 个 `-e` 精确字面量 `grep -Hc` | 修后工作树 | 后端源码 | `banner 2 / mall_image 2 / appeal 3 / face_verify 2 / guarantor 4 / ownership 1 / renewal 1 / repair_service 1 / user_settlement 1`（合计 17） | R6 |
| R7 编译 + 编译冒烟 | `backend/handlers/`（9 文件） | `cd backend && go build ./...` + `go test ./handlers -run '^$' -count=1` | 修后工作树（经 heavy-run） | 后端 | `BUILD_EXIT=0`、`COMPILE_SMOKE_EXIT=0` | R7 |
| R8 pre-ready 门禁 | `docs/evidence/2942/pre-ready-2942.json` | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2942 …` | 修后 HEAD（干净树，已 push `origin/issue-2942`） | 仓库 + 门禁 | `RESULT: PASS`、`fail=0`、P12/P13/P14 PASS、P5 为 PASS（Gate Scope local → 批次看板 #2450） | R8 |

### 5. Evidence Contract

| 行 ID | 命令 | 产物 | 断言 | 期望 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/scan-ascii-messages.sh --self-test > docs/evidence/2942/R1-self-test.txt 2>&1` | `docs/evidence/2942/R1-self-test.txt` | 命令 exit 0；产物含 `SELF_TEST_CONCAT_REAL_RED=1`、`SELF_TEST_CONCAT_STRING_RED=1`、`SELF_TEST_CONCAT_ASCII_EXPR_CLEAN=0`、`SELF_TEST_CONCAT_ASCII_LITERAL=1`、`SELF_TEST_CONCAT_VAR_CLEAN=0`、`SELF_TEST_CONCAT_EXEMPT_CLEAN=0`、`SELF_TEST_CONCAT_NOOP_CLEAN=0`、`SELFTEST_EXIT=0`；且既有 `SELF_TEST_DETECTED=1`、`SELF_TEST_CLEAN=0`、`SELF_TEST_EXPR_DETECTED=1`、`SELF_TEST_EXPR_CLEAN=0`、`SELF_TEST_EXPR_SPRINTF_RED=1`、`SELF_TEST_EXPR_ERR_ARG_RED=1`、`SELF_TEST_EXPR_COMMA_IN_STRING_RED=1`、`SELF_TEST_EXPR_FMT_CLEAN=0`、`SELF_TEST_EXPR_TYPEDMSG_CLEAN=0`、`SELF_TEST_EXPR_PARSE_ERROR_RED=1` 逐字不变 | 18 个 token 全部为期望值，自检退出 0 | 任一 token 与期望不符（尤其真实历史样本未判红）、或自检失败、或既有 token 语义被改动 | dev |
| R2 | `bash scripts/scan-ascii-messages.sh --check > docs/evidence/2942/R2-check.txt 2>&1` | `docs/evidence/2942/R2-check.txt` | 命令 exit 0；产物含 `NEW=0`、`NEW_ASCII=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`；`git status --porcelain docs/ops/ascii-message-baseline.txt docs/ops/ascii-message-expr-baseline.txt` 为空 | 4 个统计为 0，基线未改 | `--check` 非 0；任一计数非 0；或基线文件被改动（用新增检测行刷基线） | dev |
| R3 | `mkdir -p tmp/2942-prefix && git archive --output=tmp/2942-prefix.tar "$(git merge-base origin/develop HEAD)" backend/handlers && tar -xf tmp/2942-prefix.tar -C tmp/2942-prefix && ASCII_SCAN_ROOT=tmp/2942-prefix bash scripts/scan-ascii-messages.sh --check > docs/evidence/2942/R3-real-sample-red.txt 2>&1 ; test -s docs/evidence/2942/R3-real-sample-red.txt` | `docs/evidence/2942/R3-real-sample-red.txt` | 产物含 `NEW_EXPR=15`（base 3a06c5c34 实测值；base 漂移按 §1/D11 回 Architect，不得自行改期望）；含 `NEW_EXPR: backend/handlers/` 前缀的明细覆盖 banner.go、mall_image.go、appeal.go、face_verify.go、guarantor.go、ownership.go、renewal.go、repair_service.go、user_settlement.go 共 9 个文件；含 `NEW_ASCII=0`、`PARSE_ERROR=0` | 修前树命中 17 行（15 键）且覆盖全部 9 个文件 | 产物缺失；`NEW_EXPR=0`（新判定无效）；明细缺少上述任一文件；或 `PARSE_ERROR` 非 0 | dev |
| R4 | `grep -n '2942' docs/spec/api/api.md > docs/evidence/2942/R4-doc.txt 2>&1` | `docs/evidence/2942/R4-doc.txt` | 命令 exit 0；产物含 `#2942`、`拼接`、`+ err.Error()`、`原始错误只进日志` | 文档口径 4 个要素齐全 | 任一要素缺失、或 grep 非 0（文档未改） | dev |
| R5 | `cd backend && grep -Hc -e '\[Banner\] create failed' -e '\[Banner\] update failed' -e '\[MallImage\] create failed' -e '\[MallImage\] update failed' -e '\[Appeal\] resolve save failed' -e '\[Appeal\] create failed' -e '\[Appeal\] damage report save failed' -e '\[Guarantor\] ensure local user failed' -e '\[Guarantor\] OCR recognize failed' -e '\[Ownership\] transfer failed' -e '\[Renewal\] create jsapi order failed' handlers/banner.go handlers/mall_image.go handlers/appeal.go handlers/guarantor.go handlers/ownership.go handlers/renewal.go > ../docs/evidence/2942/R5-log.txt 2>&1 && gofmt -l handlers/banner.go handlers/mall_image.go handlers/appeal.go handlers/face_verify.go handlers/guarantor.go handlers/ownership.go handlers/renewal.go handlers/repair_service.go handlers/user_settlement.go >> ../docs/evidence/2942/R5-log.txt 2>&1` | `docs/evidence/2942/R5-log.txt` | 命令 exit 0；产物前 6 行逐字为 `handlers/banner.go:2`、`handlers/mall_image.go:2`、`handlers/appeal.go:3`、`handlers/guarantor.go:4`、`handlers/ownership.go:1`、`handlers/renewal.go:1`（合计 13 条新日志）；`gofmt -l` 段为空 | 13 处新日志按 D10 前缀落地，9 文件 gofmt 干净 | 任一文件计数不符（漏日志/前缀漂移/多余命中）；`gofmt -l` 列出文件；**或把图案改回未转义的 `[Banner]` 形式**（BRE 字符类 → 全部计数为 0、exit 1，Rev 2 缺陷复现） | dev |
| R6 | `cd backend && for f in banner.go mall_image.go appeal.go face_verify.go guarantor.go ownership.go renewal.go repair_service.go user_settlement.go; do grep -Hc -e '"创建横幅失败，请稍后重试"' -e '"更新横幅失败，请稍后重试"' -e '"创建商城图片失败，请稍后重试"' -e '"更新商城图片失败，请稍后重试"' -e '"处理申诉失败，请稍后重试"' -e '"创建申诉失败，请稍后重试"' -e '"更新定损单失败，请稍后重试"' -e '"人脸核身凭证获取失败，请稍后重试"' -e '"人脸核身结果查询失败，请稍后重试"' -e '"同步用户信息失败，请稍后重试"' -e '"证件识别失败，请手动填写信息"' -e '"过户失败，请稍后重试"' -e '"创建支付记录失败，请稍后重试"' -e '"退款失败，维修单仍保持开启，可稍后重试"' -e '"退款失败，请稍后重试"' handlers/$f; done > ../docs/evidence/2942/R6-copy.txt 2>&1` | `docs/evidence/2942/R6-copy.txt` | 命令 exit 0；产物 9 行逐字为 `handlers/banner.go:2`、`handlers/mall_image.go:2`、`handlers/appeal.go:3`、`handlers/face_verify.go:2`、`handlers/guarantor.go:4`、`handlers/ownership.go:1`、`handlers/renewal.go:1`、`handlers/repair_service.go:1`、`handlers/user_settlement.go:1`（合计 17） | 15 条锁定文案逐文件命中 17 行，措辞与 D5 逐字一致 | 任一行计数不符（措辞漂移、漏改、仍保留冒号+拼接）；出现计划外文案 | dev |
| R7 | `cd backend && go build ./... > ../docs/evidence/2942/R7-build.txt 2>&1 && go test ./handlers -run '^$' -count=1 >> ../docs/evidence/2942/R7-build.txt 2>&1 && echo "BUILD_EXIT=0" >> ../docs/evidence/2942/R7-build.txt && echo "COMPILE_SMOKE_EXIT=0" >> ../docs/evidence/2942/R7-build.txt` | `docs/evidence/2942/R7-build.txt` | 命令 exit 0；产物含 `BUILD_EXIT=0` 与 `COMPILE_SMOKE_EXIT=0` | 编译与 handlers 编译冒烟均通过（9 文件改动 + 2 处新 import） | build 或编译冒烟非 0（则 `&&` 短路、token 缺失） | dev |
| R8 | `bash ~/.config/opencode/scripts/pre-ready-check.sh 2942 --summary-file docs/evidence/2942/work-summary.md --changed-files docs/evidence/2942/changed-files.txt --evidence-file docs/evidence/2942/evidence.json --report docs/evidence/2942/pre-ready-2942.json` | `docs/evidence/2942/pre-ready-2942.json` | `jq` 断言 `summary.result=="PASS"`、`summary.fail==0`、P12/P13/P14 为 PASS、P5 非 FAIL | gate 0 FAIL | 任一 P FAIL（P12 缺行、P13 未 push、P14 provenance 失配、P5 `E_GATE_SCOPE_UNBOUND`） | dev |

### 6. G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | 7 个新夹具目录（真实历史样本逐字取自 `banner.go:93`、`string(body)`、ASCII 前缀表达式、ASCII 前缀字面量、非变量、`iamErrorMessage` 豁免、纯字面量拼接）+ 既有 10 夹具 | `scripts/scan-ascii-messages.sh --self-test` 的 `collect` / `collect_expr` | `docs/evidence/2942/R1-self-test.txt` | 18 token 逐条相等；`SELFTEST_EXIT=0` | 任一夹具红绿颠倒或既有 token 被放宽 |
| R2 | 修后仓库（17 行已收敛） + 未改动的两份基线 | `--check` 增量冻结 | `docs/evidence/2942/R2-check.txt` | `NEW=0`、`NEW_ASCII=0`、`NEW_EXPR=0`、`PARSE_ERROR=0`、退出码 0 | 任一计数非 0（含「靠刷基线变绿」——由基线 diff 为空反证） |
| R3 | `merge-base origin/develop HEAD` 的 `backend/handlers`（含 17 行缺陷 / 15 键） | 以 `ASCII_SCAN_ROOT` 回放修前树 | `docs/evidence/2942/R3-real-sample-red.txt` | `NEW_EXPR=15` 且明细覆盖 9 个文件 | `NEW_EXPR` 为 0（新判定无效）或明细缺少任一登记文件 |
| R4 | 修后 `docs/spec/api/api.md` §1.3 | `grep -n '2942'` | `docs/evidence/2942/R4-doc.txt` | 4 个要素齐全 | 缺拼接形态或丢失「原始错误只进日志」 |
| R5 | 修后 6 个新增日志文件 | `grep -Hc`（D10 前缀，BRE 方括号转义 `\[...\]`，D12）+ `gofmt -l` | `docs/evidence/2942/R5-log.txt` | 逐文件 2/2/3/4/1/1 = 13；gofmt 空 | 漏日志 / 前缀漂移 / 图案未转义（计数全 0） / gofmt 列出文件 |
| R6 | 修后 9 个 handler 文件 | 15 条精确字面量 `grep -Hc` | `docs/evidence/2942/R6-copy.txt` | 逐文件 2/2/3/2/4/1/1/1/1 = 17 | 措辞漂移或漏改（计数不足 / 出现 `：` 拼接形态） |
| R7 | 修后 `backend` 模块 | `go build ./...` + `go test ./handlers -run '^$'` | `docs/evidence/2942/R7-build.txt` | 两个 token 均 0 退出 | 编译失败（尤其漏 `log` import） |
| R8 | 修后 HEAD 干净树 + 已 push `origin/issue-2942` | `pre-ready-check.sh` | `docs/evidence/2942/pre-ready-2942.json` | `summary.result=PASS`、`fail=0` | 任一 P FAIL |

### 7. Artifact Provenance

- 文本产物首行统一为 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`；
  `docs/evidence/2942/evidence.json` 的 `build/commit/dirty` 与之逐字一致（P14）。
- 逐份产物：
  - `docs/evidence/2942/R1-self-test.txt`
  - `docs/evidence/2942/R2-check.txt`
  - `docs/evidence/2942/R3-real-sample-red.txt`
  - `docs/evidence/2942/R4-doc.txt`
  - `docs/evidence/2942/R5-log.txt`
  - `docs/evidence/2942/R6-copy.txt`
  - `docs/evidence/2942/R7-build.txt`
  - `docs/evidence/2942/pre-ready-2942.json`
- 自由产物（非合同产物，供人读）：`docs/evidence/2942/evidence.json`、`docs/evidence/2942/plan.md`、
  `docs/evidence/2942/work-summary.md`、`docs/evidence/2942/changed-files.txt`。
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### 8. Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | runtime | `--self-test` 夹具运行时语义（bash + python3） |
| R2 | gate | 仓库级增量冻结闸 `--check` |
| R3 | runtime | 修前树回放（`ASCII_SCAN_ROOT`）真实样本红 |
| R4 | doc | 文档口径断言 |
| R5 | static | 日志前缀 + gofmt 断言 |
| R6 | static | 锁定文案逐文件计数断言 |
| R7 | build | 编译 + 编译冒烟 |
| R8 | gate | pre-ready 门禁 JSON |

### 9. Decision Lock

| # | 决策 | 依据 / 责任 |
|---|---|---|
| D1 | 新增形态的触发条件 = **首段为含 CJK 的字面量且紧跟 `+`**；风险判定复用既有 `RISK_RE` | 最小侵入，不改其余解析路径（F1/F2） |
| D2 | ASCII 前缀拼接**不**进入表达式基线（继续由字面量基线冻结） | 避免一次改动产生 ~200 条 `NEW_EXPR` 噪音；语义不变 |
| D3 | `iamErrorMessage(` 显式豁免（已知 mapper 透传） | #2243 决议（IAM 4xx 保留可读 message）；收敛需 Owner 另立 Issue，本单不改 |
| D4 | §0 #6–#22 的 17 行真实命中**全部修掉**而非入基线；本单 `docs/ops/*-baseline.txt` **零改动** | 零债务增长；`--check` 绿由 R2 + 基线 diff 为空双重证明 |
| D5 | 文案措辞锁定（逐字，不得改写）：1 `创建横幅失败，请稍后重试`；2 `更新横幅失败，请稍后重试`；3 `创建商城图片失败，请稍后重试`；4 `更新商城图片失败，请稍后重试`；5 `处理申诉失败，请稍后重试`；6 `创建申诉失败，请稍后重试`；7 `更新定损单失败，请稍后重试`；8 `人脸核身凭证获取失败，请稍后重试`；9 `人脸核身结果查询失败，请稍后重试`；10 `同步用户信息失败，请稍后重试`；11 `证件识别失败，请手动填写信息`；12 `过户失败，请稍后重试`；13 `创建支付记录失败，请稍后重试`；14 `退款失败，维修单仍保持开启，可稍后重试`；15 `退款失败，请稍后重试` | 中文可行动、不含技术细节；前端 L2 `human_message` 直出（PC/mobile 同源） |
| D6 | 全量 `go test ./...` 由批次波次承担：`Gate Scope: local` + `Gate-Board: #2450` | #2651 吞吐规则；本单只改 15 条文案 + 闸门脚本 |
| D7 | 若 #2450 在 `/work` 前关闭 → 改走 `--no-full-gate` + Work Summary 记录理由，或本地跑全量 gate；不得静默跳过 | 显式失败优先 |
| D8 | `historical_baseline` = 修前「CJK 前缀 + `err.Error()` 不被检测」；`target_semantics` = 该形态判红且 17 行存量已修掉 | 本计划锁定 |
| D9 | **不拆分**：闸门新增判定与其零债收敛必须同一提交落地（拆开会让 develop 的 `--check` 变红或产生基线债）；9 文件为机械同形收敛，Size 维持 L | 见 Revision 摘要 5 |
| D10 | 日志前缀锁定（13 条新 `log.Printf`）：`[Banner] create failed`/`[Banner] update failed`、`[MallImage] create failed`/`[MallImage] update failed`、`[Appeal] resolve save failed`/`[Appeal] create failed`/`[Appeal] damage report save failed`、`[Guarantor] ensure local user failed`（3 处同名）/`[Guarantor] OCR recognize failed`、`[Ownership] transfer failed`、`[Renewal] create jsapi order failed`；`guarantor.go` / `ownership.go` 需新增 `"log"` import | 原始错误只进日志（api.md §1.3）；R5 以此断言 |
| D11 | R3 的 `NEW_EXPR=15` 以 base `3a06c5c34` 为账；base 漂移时按 §1 拒绝规则回 Architect，不得自行改期望 | 本单 Rev 1 教训（13→26 未复核） |
| D12 | 合同里的 `grep` 图案若含 `[` / `]` / `.` 等 BRE 元字符，必须自行转义（本单 11 个日志前缀统一 `\[...\]`）或显式 `-F`；**禁止**直接写未转义的 `[Banner]` 形式 | Rev 3 缺陷根因（Rev 2 R5 不可满足）；Architect 已用合成样本红/绿实证（未转义 0/0 exit 1 vs 转义 2/4 exit 0） |

### 10. Out of Scope

- 不清洗 `docs/ops/ascii-message-baseline.txt` 里的既有 ASCII 文案债（归 #2778）；本单**不含**任何消息批量翻译。
- 不改 `iamErrorMessage` / #2243 的 IAM 4xx 透传语义（D3）。
- 不改前端 `errorMessages.js` 映射表、不改 HTTP 状态与业务 `code`（F9）。
- 不引入 AST 解析器、不新增 Python 依赖；仍用现有状态机。
- 不处理 `backend/handlers` 以外目录（`services/`、`models/`）的同形文案，扫描根维持 `handlers` + `middleware`。
- 不修 #2934/#2940 等其他在途 Issue 的问题。

### 11. Bug Reflection Matrix

| # | 维度 | 结论 |
|---|---|---|
| B1 | 缺陷现象 | 「CJK 前缀 + 上游原文」拼接既不被字面量扫描（含 CJK 跳过）也不被表达式扫描（首字符 `"` 即判 literal）捕获 → 类级闸静默放过 |
| B2 | 直接原因 | `extract_value()` 对「以字面量开头的值」一刀切返回 `'literal'` |
| B3 | 根因 | 三种形态（纯字面量 / 表达式 / 字面量拼接表达式）只实现了两种分类，第三形态没有归属 |
| B4 | 为何没被测试抓到 | `--self-test` 夹具只有纯字面量与纯表达式，没有拼接夹具 |
| B5 | 同类站点扫描 | base `3a06c5c34` 实测 26 行 CJK 前缀拼接（§0 #6–#26）：17 行风险（9 文件，本单修）、2 行 mapper 豁免（D3）、7 行非风险变量（放行） |
| B6 | 修复口径 | 首段含 CJK 且紧跟 `+` → 走表达式判定；ASCII 前缀维持字面量基线（D2） |
| B7 | 回归防线 | 真实历史样本逐字夹具（R1）+ 修前树回放红 15 键覆盖 9 文件（R3）+ 修后 `--check` 绿（R2）+ 锁定文案计数（R6） |
| B8 | 残留风险 | mapper 透传（`iamErrorMessage`）仍不判定（D3）；纯 Go 变量拼接的上游文本（如 `resp.Body`）仍属既有盲区 #2；`services/`/`models/` 不在扫描根 |
| B9 | 为何 Rev 1 失配 | 计划撰写基线 `07d6be1f6` 与 claim base `3a06c5c34` 之间 #2827 三提交新增 13 行同形文案；Rev 1 未把「基线行数」写成开工复核的硬前置（仅写了 13 行期望）→ Rev 2 §1 把行数与分布写成逐文件硬前置，并规定不符即 escalation |
| B10 | 为何 Rev 2 合同不可满足 | 契约命令用 `grep -e '[Banner] create failed'`——BRE 下 `[...]` 是字符类，永远匹配不到字面 `[Banner]` 前缀；写计划时只核对了「代码里日志前缀」与「期望计数」，未核对**图案 ↔ 样本**的可满足性（缺一条合成样本自检）→ Rev 3 修转义（D12），并在 R5 增「未转义即复现缺陷」的负例 |

### 12. Core Update [Core Update Required]

核心文档 `docs/spec/api/api.md`（`AGENTS.md` → `## Core Documents`）：

| 文档路径 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md`（§1.3「用户可见文案」段） | 只列 `"message": <expr>.Error()`、`"message": string(...)` 两种表达式形态，并写「存量 49 处只冻结、清理另计」 | 在枚举中补 `"message": "<CJK 前缀>" + err.Error()` 拼接形态，标注（#2942）；补一句「ASCII 前缀拼接仍由字面量基线冻结，不重复计入表达式基线」；保留「原始错误只进日志」不变 | 类级闸新增判定形态必须同步权威口径，否则下一位开发者按文档写拼接仍会以为合法 |

### 13. Files（变更文件清单）

- `scripts/scan-ascii-messages.sh`
- `backend/handlers/banner.go`
- `backend/handlers/mall_image.go`
- `backend/handlers/appeal.go`
- `backend/handlers/face_verify.go`
- `backend/handlers/guarantor.go`
- `backend/handlers/ownership.go`
- `backend/handlers/renewal.go`
- `backend/handlers/repair_service.go`
- `backend/handlers/user_settlement.go`
- `docs/spec/api/api.md`
- `docs/evidence/2942/R1-self-test.txt`
- `docs/evidence/2942/R2-check.txt`
- `docs/evidence/2942/R3-real-sample-red.txt`
- `docs/evidence/2942/R4-doc.txt`
- `docs/evidence/2942/R5-log.txt`
- `docs/evidence/2942/R6-copy.txt`
- `docs/evidence/2942/R7-build.txt`
- `docs/evidence/2942/pre-ready-2942.json`
- `docs/evidence/2942/evidence.json`
- `docs/evidence/2942/plan.md`
- `docs/evidence/2942/work-summary.md`
- `docs/evidence/2942/changed-files.txt`

### Gate Scope

Gate Scope: local
Gate-Board: #2450

> 全量 `go test ./...` 由批次波次（#2450，`type:batch`，当前 OPEN）承担；本单只跑 `go build ./...` +
> `go test ./handlers -run '^$'`（编译冒烟）+ 闸门三步证据（#2651）。
> 若 #2450 在 `/work` 前关闭 → 按 D7 显式失败/记录理由，不静默跳过。

### Workload

- Size: L
- Basis: 11 个实现/文档文件（闸门脚本 1 + handler 9 + api.md 1）+ 8 条证据行 + 17 处文案/13 处新日志；无 migration、无 API 契约变更；外部依赖仅 `python3`（仓库既有）。Rev 3 仅修 R5 契约命令的 BRE 转义（范围/文件/证据行无变化，不重估）
- Confidence: high（库存由 §1 前置 3–4 的逐文件硬前置钉死；不符即回 Architect。R5 图案可满足性已由合成样本红/绿实证）

### 14. 部署侧与后续

- 本单为工具链 + 文案收敛，无部署侧回评需求（改动随下一次发布生效；`banner/mall_image/appeal/face_verify/guarantor/ownership/renewal/repair_service/user_settlement` 的失败文案变化属预期）。
- 存量 ASCII 文案债（字面量基线）仍归 #2778；`iamErrorMessage` 透传（D3）如需收敛，由 Owner 另立 Issue。

*Model: DeepSeek V4.1 Flash 1017*



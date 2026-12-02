## Accepted Plan — #2902 api.md P2 示例 message 中文化 + 文档↔实现平价闸（Rev.2）

### 0. 结论与范围

**Rev.2 修订（回应 `root_cause: fixture_mismatch` 的 Escalation Packet，只改计数与归并口径，交付范围/目标行不变）**

| # | 项 | Rev.1 | Rev.2（本版） | 依据 |
|---|----|-------|--------------|------|
| 1 | `SCOPE_EXAMPLES` | 15 | **14** | 按计划自己写的「最近前一条端点引用」规则实测只能得 13，加上「`/api/v1/*` 不计端点引用」后为 14 |
| 2 | 归并口径 | 未说明上游端点如何处理 | 明确：形如 `METHOD /api/...` 的引用才归并；**`/api/v1/*` 是 beaconiam 上游引用，不计为端点引用** | `api.md:7191` 的示例语义属 `POST /api/user/reset-password`（`api.md:7177`），其最近引用是散文句里的上游 `/api/v1/users/reset-password`（`api.md:7179`） |
| 3 | `api.md:460` | 计入「含 CJK」清单（7） | **出界**（不计入 14）：最近引用为 `api.md:441` 的 `/api/users/me/wechat-unbind`（复数 `/api/users/`，非 P2 族） | 该 40902 属成员创建一族（#2863 线），不是 P2 端点示例 |
| 4 | `MATCH` 判定 | 「示例 ≠ 字面量 且 纯 ASCII → VIOLATION」，未说明与 CJK 分类的先后 | **先判等、再判形态**：`MATCH` 优先于 `VIOLATION`/`SKIP_CJK` | 收敛后 5 条目标示例（中文且等于实现字面量）应计 `MATCH`，`MATCH` 下界 = 5 + 3 条未翻译 ASCII = 8 |
| 5 | 端点计数 | 71 | 74（**描述性，不作断言**；`SCOPE_ENDPOINTS` 由脚本实测输出） | 去重命令见 §1「端点计数」代码块 |

除上述 5 处数字/口径外，**§3.1 的目标行（6 改 + 1 增）、R2/R3/R4 的合同行、Gate Scope、Dependencies 均不变**。

**Rev.2 生效说明**：上一轮 worktree（`wt-2902`）已随资源清理回收，仓库内不存在 `docs/evidence/2902/plan.md`；`/work` 按本 Rev.2 新建 worktree 后，须把本评论写入 `docs/evidence/2902/plan.md` 并用 `scripts/plan-source.sh --issue 2902 --fresh` 自检一致（`E_PLAN_STALE` 不得出现）。

Follow-up of #2798（P2-2 用户自助/注册登录 英文 message 中文收口，已 `status:done` 并合入 develop `d3ea6bb94`）。#2798 只改实现、未同步 `docs/spec/api/api.md`（核心文档）的响应示例，导致**文档与实现相反**：读者按文档断言「message 应为 `onboarding completed`」，而实现已返回「实名认证已完成」。本单把 P2 三前缀族（`/api/user/*`、`/api/orders/*`、`/api/public/*`）连同 #2798 同批翻译的 `/api/auth/*`、`/api/wx/*` 中**已翻译端点**的示例/同族引用同步为中文，并加一道可复跑的平价闸，防止后续 P2 批次（#2797 / #2827）重复同一漂移。

**实测基线**（`origin/develop` = `63b9d3bb7`，api.md 自 `d3ea6bb94` 起无变化）

| 口径 | 值 | 命令/依据 |
|------|----|-----------|
| 平价闸范围端点（api.md 去重） | 74 | 去重命令见 §1「端点计数」代码块（**描述性，不参与断言**；`SCOPE_ENDPOINTS` 由脚本实测输出，不在合同行期望值内） |
| 范围内 `"message": "<m>"` 示例 | 14 | 按「最近前一条 `METHOD /api/...` 端点引用」归并文档行；**`/api/v1/*`（beaconiam 上游）不计为端点引用**（Rev.2 口径，见 §1） |
| 其中纯 ASCII | 8 | 3021 / 3074 / 4660 / 4694 / 4708 / 4722 / 4912 / 4981 |
| 其中含 CJK（示例形态，非 `SKIP_CJK` token） | 6 | 4431（`data.message`，数据字段）/ 4652（模板占位）/ 7169 / 7191（模板占位）/ 644 / 5053（auth 族，已中文）；`api.md:460` 出界，不计入 |
| 归并盲区（已知，不掩盖） | 1 条出界示例 | `api.md:460` 的 40902 示例：最近引用 `api.md:441` `/api/users/me/wechat-unbind`（非 P2 族）→ 不归并；语义归成员创建一族（#2863 线） |
| 已翻译端点（P2-2 落地） | 5 示例漂移 | 地址族 ×4（`user_address.go` 现为「操作成功」）+ onboarding（`user_onboarding.go` 现为「实名认证已完成」） |
| 未翻译端点（ASCII 仍为现状） | 3 示例 | `POST /api/user/orders`、`POST /api/user/orders/batch`（`user_rental.go`，归 **#2797**）、`POST /api/user/idcard-ocr`（`guarantor.go`，归 **#2827**） |
| 同族引用漂移 | 1 处 | api.md:417 引「invalid or expired merge ticket」；`wechat_bind.go:339` 已为「合并凭证无效或已过期，请重新发起绑定」 |

**本单交付三块**

1. **api.md 示例同步（6 行改动 + 1 行护栏说明）**：

| # | 位置（develop `63b9d3bb7`） | 端点 | 现状 | 改为 | 实现依据 |
|---|---|---|---|---|---|
| 1 | `docs/spec/api/api.md:4660` | `POST /api/user/addresses` | `"message": "success"` | `"message": "操作成功"` | `backend/handlers/user_address.go:211` |
| 2 | `docs/spec/api/api.md:4694` | `PUT /api/user/addresses/:id` | `"message": "success"` | `"message": "操作成功"` | `user_address.go:276` |
| 3 | `docs/spec/api/api.md:4708` | `PUT /api/user/addresses/:id/default` | `"message": "success"` | `"message": "操作成功"` | `user_address.go:314` |
| 4 | `docs/spec/api/api.md:4722` | `DELETE /api/user/addresses/:id` | `"message": "success"` | `"message": "操作成功"` | `user_address.go:337` |
| 5 | `docs/spec/api/api.md:4912` | `PUT /api/user/onboarding` | `"message": "onboarding completed"` | `"message": "实名认证已完成"` | `user_onboarding.go:93` |
| 6 | `docs/spec/api/api.md:417` | wx-bind 状态前置段（IAM 内部端点，非本仓注册路由） | 引「invalid or expired merge ticket」 | 引「合并凭证无效或已过期，请重新发起绑定」 | `wechat_bind.go:339` |
| 7 | `docs/spec/api/api.md` §1.3（#2771 段末，新增 1 行） | — | 无护栏说明 | 指向 `scripts/check-api-doc-messages.sh` | 本单新增脚本 |

2. **`scripts/check-api-doc-messages.sh`（新，只读平价闸）**：范围内（`user`/`orders`/`public`/`auth`/`wx`）文档示例 vs 所属 handler 函数的现存 `"message"` 字面量。**判定（顺序固定）**：① 端点/函数解析不出 → `SKIP_UNRESOLVED`（端点存在性归 #2776 `api-endpoint-check.sh`，不重复造第二套）；② 示例 `msg` ∈ 所属函数体现存 `"message"` 字面量集合 → `MATCH`（**先判等，ASCII 与 CJK 同样适用**）；③ 否则纯 ASCII → `VIOLATION`（=「已翻译端点不得留英文示例」的自维持等价式，无需人工豁免表）；④ 否则（含 CJK）→ `SKIP_CJK`（模板/数据字段盲区，见 §1；**CJK 永不判红**）。自带 `--self-test` 红绿夹具。

3. **`scripts/verify-2902.sh`（新，证据执行器）+ 4 份证据**：r1 平价闸、r2 示例值/变更面、r3 同族引用、r4 自检红绿。

**明确不做**：不改 `backend/**`（含 `wechat_bind.go:332` 那句引用旧英文串的开发者注释）；不翻译 #2797 / #2827 的待办文案；不动 api.md 其他章节的英文示例（`/api/instruments/*`、`/api/users/*` 等非 P2 族）；不扩围到 `errorMessages.js` 映射表。

### 1. Input Truth & Tool Preflight

| 项 | 事实（已实测，2026-12-02，基线 `origin/develop` `63b9d3bb7`） |
|----|------------------------------------------------------------|
| 文档权威 | `docs/spec/api/api.md`（AGENTS.md `## Core Documents`）是响应契约的唯一文档权威；端点路径权威是 `backend/main.go`（AGENTS.md「Endpoint Table Rule」） |
| 实现权威 | `backend/handlers/*.go` 的 `"message"` 字面量；本单 5 条目标值的证据行：`user_address.go:211/276/314/337` = `操作成功`，`user_onboarding.go:93` = `实名认证已完成`，`wechat_bind.go:339` = `合并凭证无效或已过期，请重新发起绑定` |
| 端点→文件映射 | `backend/main.go` 注册行 → handler 表达式（`userOnboardingHandler.CompleteOnboarding` / `handlers.ChangePasswordSelf`）→ **两段解析**：① `func (h *<Ucfirst(var)>)<Method>(`；② 主路径不唯一时回退「方法名唯一」`func (<recv>) <Method>(` / `func <Name>(`。实测 **14** 条范围内示例：**10** 条按变量名唯一解析（`authHandler.Refresh` / `userRentalHandler.*` / `userAddressHandler.*` / `userOnboardingHandler.CompleteOnboarding` / `guarantorHandler.OCRIDCard`），**2** 条 `handlers.` 包级函数（`ChangePasswordSelf` / `ResetPasswordSelf`），**1** 条需回退（`regSessionHandler.CreateRegistrationSession`：变量名缩写 ≠ 类型名 `RegistrationSessionHandler`），**1** 条端点未注册（api.md:4431 的 `leases/:id/progress` 进度示例，属端点漂移 #2776 线；其示例含 CJK，只计 `SKIP_UNRESOLVED`） |
| 归并口径（Rev.2 修正） | 端点引用 = 文档中形如 `METHOD /api/...` 的引用；**`/api/v1/*` 属 beaconiam 上游端点，不作为端点引用**（散文里提及上游不算本仓契约章节的归属）。实测该例外的唯一受影响示例：`api.md:7191`（语义属 `api.md:7177` 的 `POST /api/user/reset-password`，其最近引用是 `api.md:7179` 散文句中的上游 `reset-password`）→ 计入 14；若不做该例外则为 13（该单 R1 目标 14） |
| 端点计数 | 见下方「端点计数」代码块；74（描述性，不作断言） |
| 已翻译 vs 未翻译判定 | 不引入人工豁免表：**纯 ASCII 示例必须等于所属函数现存字面量**。`user_address.go` 已无 `"message": "success"`（4 个函数均 `操作成功`）→ 文档保留 `success` 即判红；`user_rental.go:998/1412` 与 `guarantor.go:168` 仍有 `success` / `OCR service not configured` → 3 条未翻译示例按现状通过，待 #2797 / #2827 翻译后自动转为违规 |
| 同族引用口径 | api.md:417 的引文描述的是 #2601 分支与相邻分支「同族」；`wechat_bind.go:332` 注释仍写旧英文串（开发者注释，非 `message`，不在本单范围） |
| 扫描器 | 新增 `scripts/check-api-doc-messages.sh`（bash + grep/sed/awk，无外部依赖）；不复用 `scan-ascii-messages.sh`（它只扫 `backend/handlers` + `middleware` 的 Go 源码，不扫文档） |
| 损坏输入拒绝 | 文档不存在 / `backend/main.go` 不可读 → `exit 2`（不静默当 PASS）；断言 token 缺失 → 执行器 `exit 1` |
| 重命令 | 无：本单零 Go / 零前端构建，全部为秒级 grep/awk；`pre-ready-check.sh` 是本单唯一门禁 |

**端点计数**（描述性，不参与断言；用于核对 `SCOPE_ENDPOINTS` 的合理量级）

```bash
grep -oE '(GET|POST|PUT|DELETE|PATCH) /api/(user|orders|public|auth|wx)/[A-Za-z0-9._:{}<>/-]*' \
  docs/spec/api/api.md \
  | awk '{print $2}' | sed 's:[/.:{},<>-]*$::' | sort -u | wc -l   # → 74
```

**已登记盲区（不掩盖）**

1. 含 CJK 的示例**永不判红**（`4652` 为 `bindmsg` 模板、`7191` 为 `%s` 遮罩邮箱、`4431` 为 `data.message` 数据字段）：命中字面量时计 `MATCH`、未命中计 `SKIP_CJK`，两种情形都不产生 `VIOLATION`；因此中文措辞若再漂移，本闸不判红（判等只服务于 `MATCH` 统计）。
2. 端点/函数无法解析的示例只 `SKIP_UNRESOLVED`（端点存在性由 #2776 的 `api-endpoint-check.sh --check` 承担；现状 `UNKNOWN=87` 属该单管辖，不在本单扩围）。
3. `wechat_bind.go:332` 注释保留旧英文串 → 断言只针对 `"message": "<literal>"`，不针对注释文本。
4. `api.md:460` 出界（最近引用是复数 `/api/users/...`，非 P2 族）——本闸不覆盖该示例；其语义归成员创建一族（#2863 线）。**不做**为该示例放宽归并规则（否则会把非 P2 族示例误纳入闸的范围）。

### 2. 语义变更：被翻转的既有文档断言

| 位置 | 旧口径（文档） | 新口径（实现，本次对齐） | 理由 |
|------|----------------|--------------------------|------|
| api.md:4660 / 4694 / 4708 / 4722 | 地址四端点响应 `message = "success"` | `"操作成功"` | #2798 已翻译；文档按旧值验证会误判实现未收口 |
| api.md:4912 | onboarding `message = "onboarding completed"` | `"实名认证已完成"` | 同上 |
| api.md:417 | 引用「invalid or expired merge ticket」 | 引用「合并凭证无效或已过期，请重新发起绑定」 | 同族引用必须指向现存 `message`，否则读者检索不到该文案 |
| api.md §1.3 | 只写「类级闸 `scan-ascii-messages.sh`」 | 追加一句：端点示例 ↔ 实现的平价由 `check-api-doc-messages.sh` 校验 | 护栏需在契约章可发现，否则后续 P2 批次仍会漂移 |

## Core Update

| 文档 | 当前状态 | 修改内容 | 原因 |
|------|----------|----------|------|
| `docs/spec/api/api.md`（核心文档）§8.10（地址 4 条响应示例）、§9/onboarding 响应示例、§wx-bind 状态前置引用、§1.3 文案口径 | P2-2 已翻译端点的示例仍为英文（5 条示例 + 1 处同族引用），与实现相反 | 按 §0 表格 1–6 逐行替换为中文值；§1.3 追加 1 行护栏说明 | api.md 是核心文档；示例即读者/验收脚本的断言基准，滞后会把「已收口」误判为「未收口」 |

## 3. 实现要点（逐项，含验证方式）

### 3.1 api.md：示例与同族引用同步（6 行改 + 1 行加）

- 仅替换 `"message"` 的值与 §417 的引号内文案；**不得**改 HTTP 状态、`code`、字段名、示例结构、章节顺序、端点路径。
- `POST /api/user/addresses` 的响应示例含完整 `data` 对象，只改 `message` 一行。
- §1.3 追加行文案（放在 #2771 403/404 段之后，单独一行）：
  「端点响应示例与实现的平价由 `scripts/check-api-doc-messages.sh` 校验（P2 三前缀族：示例应为实现现存的 `message`；纯 ASCII 示例若已不是现存字面量即判红）。」
- **验证**：R1（平价闸）、R2（示例值与变更面）、R3（同族引用）。

### 3.2 `scripts/check-api-doc-messages.sh`（新，只读）

```
用法：check-api-doc-messages.sh [--doc FILE] [--repo-root DIR] [--prefix user,orders,public,auth,wx]
                                [--report|--self-test]
输出：DOC=<path> SCOPE_ENDPOINTS=<n> SCOPE_EXAMPLES=<n> MATCH=<n> SKIP_CJK=<n>
      SKIP_UNRESOLVED=<n> ASCII_EXAMPLES=<n> ASCII_UNMATCHED=<n> VIOLATION=<n>
      DETAIL：OK|VIOLATION|SKIP <line> <METHOD> <path> "<msg>" <file:func>
      RESULT: PASS|FAIL
退出：0 PASS / 1 VIOLATION>0 / 2 用法或输入不可读
```

- 归并：文档行按「最近前一条 `METHOD /api/...` 引用」归属端点；**若该引用以 `/api/v1/` 开头则视为 beaconiam 上游引用、不更新归属端点**（Rev.2，依据见 §1）；只保留 `--prefix` 前缀族（默认 `user,orders,public,auth,wx`：P2 三前缀族 + #2798 同批翻译的 auth/wx 族）。
- 解析：`backend/main.go` 注册行取最后一个逗号后的 handler 表达式 → ① `recv.Method` 用 `^func \([a-z_]+ \*<Ucfirst(recv)>\) <Method>\(` 定位，`handlers.X` 用 `^func X\(`；② 主路径 0 或多命中时回退「方法名唯一」（`^func \([a-z_]+ \*?[A-Za-z0-9_]+\) <Method>\(` / `^func <Method>\(`），仍不唯一 → `SKIP_UNRESOLVED`；函数体到下一个 `^func ` 为止。
- 判定（顺序固定，`MATCH` 优先）：端点/函数定位不唯一 → `SKIP_UNRESOLVED`；否则 `msg` ∈ 函数体现存 `"message": "<msg>"` 集合 → `MATCH`（ASCII 与 CJK 同规则）；否则纯 ASCII → `VIOLATION`；否则 → `SKIP_CJK`。
- `--self-test`：在 `tmp/check-api-doc-messages/<pid>/` 造最小假仓库（`backend/main.go` + `backend/handlers/fake.go` + 三份文档），断言 `SELFTEST_CLEAN_EXIT=0`、`SELFTEST_DIRTY_EXIT=1`、`SELFTEST_UNRESOLVED_EXIT=0`、`SELFTEST_UNRESOLVED_SKIP=1`、`SELFTEST_RESULT=PASS`。
- **验证**：R1（真实文档）、R4（自检红绿）。

### 3.3 `scripts/verify-2902.sh`（新，证据执行器）

- `r1` 平价闸：`check-api-doc-messages.sh` → `VIOLATION=0`、`ASCII_UNMATCHED=0`、`MATCH>=8`（= 5 条目标示例 + 3 条未翻译 ASCII 示例）、`SCOPE_EXAMPLES=14`、`ASCII_EXAMPLES<=3`、`RESULT: PASS`；`SKIP_CJK` / `SCOPE_ENDPOINTS` 只报告、不参与断言。
- `r2` 示例值与变更面：4 条地址示例 = `操作成功` 且 = `user_address.go` 现存字面量；onboarding 示例 = `实名认证已完成` 且 = `user_onboarding.go` 字面量；地址段内 `success` 示例 = 0、`onboarding completed` = 0；`git diff -U0` 变更面 = 6 改 + 1 增，`NON_ALLOWED_LINES=0`，`ADDED_EQ_REMOVED` 仅在允许集合内。
- `r3` 同族引用：api.md 含「合并凭证无效或已过期，请重新发起绑定」= 1、含「invalid or expired merge ticket」= 0；`backend/handlers` 非测试文件的 `"message": "invalid or expired merge ticket"` = 0。
- `r4` 自检红绿：转发 `--self-test` 的 5 个 token。
- 首行 provenance：`# build=1.0.<fix-short> # commit=<40 sha> # dirty=false`（`dirty` 只统计已跟踪文件，与 #2798 执行器同口径）。

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 P2 示例平价闸（ASCII 漂移判红） | `docs/spec/api/api.md`、`scripts/check-api-doc-messages.sh` | `bash scripts/verify-2902.sh r1` | 同步后的 api.md（14 条范围内示例，含 `/api/v1/*` 归并例外；ASCII 8→3） | 文档 ↔ `backend/handlers` 实现 | `VIOLATION=0`、`ASCII_UNMATCHED=0`、`SCOPE_EXAMPLES=14`、`ASCII_EXAMPLES<=3`、`MATCH>=8`、`RESULT: PASS` | R1 |
| R2 5 条示例值 = 实现值 + 变更面收敛 | `docs/spec/api/api.md`、`backend/handlers/user_address.go`、`backend/handlers/user_onboarding.go` | `bash scripts/verify-2902.sh r2` | 同步后工作树 vs `origin/develop` 合并基 | 文档 ↔ 实现 | `ADDR_EXAMPLES_OK=4`、`ONBOARDING_EXAMPLE_OK=1`、`OLD_ASCII_IN_SCOPE=0`、`DOC_MODIFIED_LINES=6`、`DOC_ADDED_LINES=1`、`NON_ALLOWED_LINES=0` | R2 |
| R3 同族引用指向现存 message | `docs/spec/api/api.md`、`backend/handlers/wechat_bind.go` | `bash scripts/verify-2902.sh r3` | 同步后的 §wx-bind 状态前置 | 文档 ↔ 实现 | `QUOTE_CN=1`、`QUOTE_EN=0`、`IMPL_EN_MESSAGE_LITERAL=0`、`IMPL_CN_MESSAGE_LITERAL=1` | R3 |
| R4 平价闸自检红绿 | `scripts/check-api-doc-messages.sh` | `bash scripts/verify-2902.sh r4` | `tmp/check-api-doc-messages/<pid>/` 假仓库夹具（clean / dirty / unresolved 三份文档） | bash（无外部依赖） | `SELFTEST_CLEAN_EXIT=0`、`SELFTEST_DIRTY_EXIT=1`、`SELFTEST_UNRESOLVED_EXIT=0`、`SELFTEST_UNRESOLVED_SKIP=1`、`SELFTEST_RESULT=PASS` | R4 |

## G0 Golden Acceptance

| 行 ID | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions（可执行断言） | negative（必须失败的反例） |
|-------|--------------------------|-------------------|--------------------------|--------------------------|----------------------------|
| R1 | 同步后的 `docs/spec/api/api.md` + `backend/main.go` 注册表 + `backend/handlers/*.go`（当前 develop 实现） | `scripts/check-api-doc-messages.sh`（本单交付；经 `verify-2902.sh r1` 调用） | `docs/evidence/2902/R1-check.txt` | 首行 provenance；`SCOPE_EXAMPLES=14`（`/api/v1/*` 不计端点引用）、`ASCII_EXAMPLES<=3`、`VIOLATION=0`、`MATCH>=8`；DETAIL 中 4 条地址示例、onboarding 示例、`change-password`(7169) 示例均 `OK`（= `MATCH`），3 条未翻译示例（orders/orders-batch/idcard-ocr）仍 `OK`（实现现存英文字面量）；`7191` 为 `%s` 模板形态 → `SKIP`（盲区 §1.1） | 把地址示例改回 `"message": "success"`（`user_address.go` 已无该字面量）→ `VIOLATION>0` 且 `RESULT: FAIL`、exit 1 → 判红 |
| R2 | 同步后工作树 + `origin/develop` 合并基（`git merge-base HEAD origin/develop`） | `bash scripts/verify-2902.sh r2` | `docs/evidence/2902/R2-diff.txt` | `ADDR_EXAMPLES_OK=4`（每段 `操作成功` 且等于 `user_address.go` 现存字面量）、`ONBOARDING_EXAMPLE_OK=1`（等于 `user_onboarding.go:93`）、`OLD_ASCII_IN_SCOPE=0`、`DOC_MODIFIED_LINES=6`、`DOC_ADDED_LINES=1`、`NON_ALLOWED_LINES=0` | 示例值与实现不一致（如写「操作完成」）；或顺手改了示例结构/端点路径/code → `NON_ALLOWED_LINES>0` → 判红 |
| R3 | 同步后 api.md §wx-bind 状态前置段 + `backend/handlers/wechat_bind.go`（非测试） | `bash scripts/verify-2902.sh r3` | `docs/evidence/2902/R3-quote.txt` | `QUOTE_CN=1`、`QUOTE_EN=0`、`IMPL_CN_MESSAGE_LITERAL=1`、`IMPL_EN_MESSAGE_LITERAL=0` | 引文仍为旧英文串（`QUOTE_EN>0`）或实现里已无对应中文 `message` 字面量 → 判红 |
| R4 | 假仓库夹具：`backend/main.go`（2 条 `/api/user/*` 路由）+ `backend/handlers/fake.go`（`success` / `操作成功` 两个字面量）+ clean/dirty/unresolved 三份文档 | `bash scripts/check-api-doc-messages.sh --self-test`（经 `verify-2902.sh r4` 调用） | `docs/evidence/2902/R4-selftest.txt` | `SELFTEST_CLEAN_EXIT=0`、`SELFTEST_DIRTY_EXIT=1`、`SELFTEST_UNRESOLVED_EXIT=0`、`SELFTEST_UNRESOLVED_SKIP=1`、`SELFTEST_RESULT=PASS` | 脏样本（示例 `old english` 而函数只有 `操作成功`）仍 exit 0 → `SELFTEST_DIRTY_EXIT` 不为 1；或未解析端点被当作违规 → `SELFTEST_UNRESOLVED_EXIT` 不为 0 → 判红 |

### Assertions（G0 通用口径）

- **headers**：4 份 artifact 首行 `# build=1.0.<fix-short> # commit=<40 位 sha> # dirty=false`；`evidence.json` 的 build/commit/dirty 三者一致（P14）。
- **section/language**：artifact token 名全大写英文；文档正文中文；DETAIL 行的 `METHOD /api/...` 与 api.md 逐字一致（不允许省略 `/api`）。
- **row count**：R1 的 `SCOPE_EXAMPLES=14` / `ASCII_EXAMPLES<=3` 由实际解析得出，不由断言文本推断；R2 的 `DOC_MODIFIED_LINES=6`、`DOC_ADDED_LINES=1` 由 `git diff -U0` 实测。
- **归并口径**：`/api/v1/*` 是上游引用、不作端点引用；关闭该例外会得到 13 条（R1 断言随即失败），因此 R1 的数字同时是归并规则的回归护栏。
- **derived values**：R2 的「等于实现现存字面量」用 `grep -F '"message": "<值>"' <handler 文件>` 实测，不读计划文本。
- **negative**：见 G0 各行 negative 列（R4 的红样本是本闸「不会永远 PASS」的证明）。

## Decision Lock

| 决策项 | 责任人 | 锁定条件 | 未锁定时的阻塞或 RISK 处理 |
|--------|--------|----------|----------------------------|
| D1 只同步**已翻译端点**（5 条示例 + 1 处同族引用）；#2797 / #2827 未翻译的 3 条 ASCII 示例保持现状 | Architect | 本计划接受即锁定 | 强行把 3 条未翻译示例「先写中文」会造出**文档与实现相反**的新缺陷；待对应批次翻译后由平价闸强制同步 |
| D2 平价判据 = 「纯 ASCII 示例必须是所属函数现存字面量」，不建人工豁免表 | Architect | 本计划接受即锁定 | 人工豁免表会腐化（翻译后忘删）；等价式在翻译落地时**自动**把旧英文示例判红 |
| D3 含 CJK 示例**不因「不等于字面量」判红**（模板 / 遮罩 / `data.message` 盲区），已登记于 §1 | Architect | 本计划接受即锁定 | 若把 CJK 未命中字面量判为违规，会把 `bindmsg` 模板与 `%s` 遮罩示例误判；中文措辞漂移另计 |
| D4 端点/函数解析不唯一只 `SKIP_UNRESOLVED`，端点存在性仍由 #2776 `api-endpoint-check.sh` 单一所有 | Architect | 本计划接受即锁定 | 重复实现路径校验会造成「检查器说对、文档说错」的分裂（#2776 D2 已裁决单一权威） |
| D5 不改 `backend/**`（含 `wechat_bind.go:332` 旧英文串注释） | Architect | 本计划接受即锁定 | 改注释会引入代码 diff 与 Go 构建证据，超出 follow-up 的文档范围；该注释为开发者可见、非 `message`，不影响用户文案 |
| D6 §1.3 追加 1 行护栏说明（使闸可在契约章被找到） | Architect | 本计划接受即锁定 | 不加则 `check-api-doc-messages.sh` 无人调用，闸形同虚设 |
| D7 全量回归不在本单行级执行（#2651）：Gate Scope local + 看板 #2450 | Architect + Owner | Gate Scope 绑定 #2450（OPEN + `type:batch`，已核实） | 若看板关闭或换波，`/work` 重新绑定后再跑 gate |
| D8 归并口径 = 「`METHOD /api/...` 引用」且 **`/api/v1/*`（beaconiam 上游）不计引用**；范围内示例 14 条 | Architect | 本计划接受即锁定（Rev.2 采纳 Escalation Packet 的 D-a） | 不设该例外 → 7191 的 `reset-password` 示例被判出界（范围内示例只剩 13 条，R1 断言失败）；同时**不为 `api.md:460` 放宽**（它是复数 `/api/users/`，属成员创建一族 #2863），否则会把非 P2 族误纳入闸 |
| D9 `MATCH` 优先于形态分类（先判等，再判 ASCII/CJK） | Architect | 本计划接受即锁定 | 若先按 CJK 分类，5 条目标示例只会落 `SKIP_CJK`，`MATCH` 只剩 3 条未翻译 ASCII → `MATCH>=8` 数学上不可达，契约无法同时成立 |

## Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2902 --summary-file tmp/pre-ready-2902-summary.md --changed-files tmp/pre-ready-2902-changed.txt --evidence-file docs/evidence/2902/evidence.json --report docs/evidence/2902/pre-ready-2902.json`
- 行级验证：`bash scripts/verify-2902.sh r1 r2 r3 r4`。
- 后端全量 `go test ./...` 由 develop 波次看板 #2450 承担（本单零 Go 代码改动）。
- 部署侧：无（纯文档 + 两个 bash 脚本 + 证据）。

### 契约三向核对

| 方向 | 核对内容 | 结论 |
|------|----------|------|
| Plan/API ↔ docs | 计划 §0 表格 6 条 vs api.md 实际行（4660/4694/4708/4722/4912/417） | 逐行一致，均只改 `message` 值或引文（R2 断言） |
| docs ↔ handler | 5 条示例值 = 所属 handler 汉字面量；同族引用 = `wechat_bind.go:339` | 一致（R1/R2/R3 断言） |
| handler ↔ frontend | 本单不改前端、不改 code/HTTP；前端 L1/L2 映射与示例无耦合 | 不适用（零前端 diff） |

## Out of Scope

- `#2797`（P2-1 订单/支付/租赁）与 `#2827`（P2-4 顾客主流程残留）的**实现侧**翻译与其示例同步：本单只保证「已翻译端点不再留英文示例」，未翻译端点保持现状（D1）。
- `#2896`（变量/返回值形态英文 message 盲区）：属实现侧表达式形态，与本单文档示例无关。
- `backend/**` 任何改动（含 `wechat_bind.go:332` 开发者注释里的旧英文串）→ 由实现类 Issue 处理（D5）。
- 非 P2 族的 api.md 英文示例（`/api/instruments/*`、`/api/users/*`、`/api/iam/*` 等 40 余处）→ 归各业务族批次，不在本单扩围。
- `api-endpoint-check.sh` 现有 `UNKNOWN=87` 的端点漂移清理 → 归 #2776 / #2777 线，本单不触碰。
- 前端 `errorMessages.js` L1/L2 映射表 → 零改动。

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-2902.sh r1` | `docs/evidence/2902/R1-check.txt` | exit 0 且含 `SCOPE_EXAMPLES=14`、`ASCII_EXAMPLES<=3`、`VIOLATION=0`、`ASCII_UNMATCHED=0`、`MATCH>=8`、`RESULT: PASS`；DETAIL 中 5 条目标示例为 `OK` | PASS（6 项 token 全为期望值） | 地址示例回退 `"message": "success"`（`user_address.go` 已无该字面量）→ `VIOLATION>0`、`RESULT: FAIL`、exit 1；或 `/api/v1/*` 例外被移除 → `SCOPE_EXAMPLES` 落在 13 | dev |
| R2 | `bash scripts/verify-2902.sh r2` | `docs/evidence/2902/R2-diff.txt` | exit 0 且含 `ADDR_EXAMPLES_OK=4`、`ONBOARDING_EXAMPLE_OK=1`、`OLD_ASCII_IN_SCOPE=0`、`DOC_MODIFIED_LINES=6`、`DOC_ADDED_LINES=1`、`NON_ALLOWED_LINES=0` | PASS（6 项 token 全为期望值） | 示例值与实现不一致、或改动越界（改示例结构/code/端点路径）→ `NON_ALLOWED_LINES>0` → FAIL | dev |
| R3 | `bash scripts/verify-2902.sh r3` | `docs/evidence/2902/R3-quote.txt` | exit 0 且含 `QUOTE_CN=1`、`QUOTE_EN=0`、`IMPL_CN_MESSAGE_LITERAL=1`、`IMPL_EN_MESSAGE_LITERAL=0` | PASS（4 项 token 全为期望值） | 引文仍为英文串，或实现已无对应中文 `message` 字面量 → FAIL | dev |
| R4 | `bash scripts/verify-2902.sh r4` | `docs/evidence/2902/R4-selftest.txt` | exit 0 且含 `SELFTEST_CLEAN_EXIT=0`、`SELFTEST_DIRTY_EXIT=1`、`SELFTEST_UNRESOLVED_EXIT=0`、`SELFTEST_UNRESOLVED_SKIP=1`、`SELFTEST_RESULT=PASS` | PASS（5 项 token 全为期望值） | 脏样本未判红（`SELFTEST_DIRTY_EXIT` 不为 1）、未解析端点被误判违规 → FAIL | dev |

### Files（变更文件清单）

- `docs/spec/api/api.md`
- `scripts/check-api-doc-messages.sh`
- `scripts/verify-2902.sh`
- `backend/handlers/user_address.go`（只读：实现字面量来源）
- `backend/handlers/user_onboarding.go`（只读）
- `backend/handlers/wechat_bind.go`（只读）
- `backend/handlers/user_rental.go`（只读：未翻译端点现状）
- `backend/handlers/guarantor.go`（只读：未翻译端点现状）
- `backend/main.go`（只读：端点→handler 映射权威）
- `docs/evidence/2902/plan.md`
- `docs/evidence/2902/R1-check.txt`
- `docs/evidence/2902/R2-diff.txt`
- `docs/evidence/2902/R3-quote.txt`
- `docs/evidence/2902/R4-selftest.txt`
- `docs/evidence/2902/evidence.json`
- `docs/evidence/2902/pre-ready-2902.json`

### Evidence Types

evidence_type 取值：`runtime` | `static`。

| 行 ID | evidence_type | 说明 |
|-------|---------------|------|
| R1 | runtime | 平价闸对真实 api.md + 实现的解析比对（exit code + 逐条 DETAIL） |
| R2 | runtime | `git diff -U0` 变更面实测 + 示例值与 handler 字面量 `grep -F` 比对 |
| R3 | static | 文档引文与实现 `message` 字面量的静态平价 |
| R4 | runtime | 假仓库夹具的红/绿/未解析三态自检 |

### Workload

- Size: M
- Basis: 3 个非证据文件（1 份核心文档 7 行变更 + 2 个 bash 脚本）+ 4 份证据产物 + evidence.json；零 Go、零前端、零 migration、无外部依赖
- Confidence: high（5 条目标值与同族引用的实现行号均已实测；平价闸的判定只依赖 grep/awk，自检夹具覆盖红绿）

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/2902/R1-check.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2902/R2-diff.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2902/R3-quote.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |
| `docs/evidence/2902/R4-selftest.txt` | `# build=1.0.<fix> # commit=<fix> # dirty=false` |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Dependencies

- #2798

*Model: DeepSeek V4.1 Flash 1017*



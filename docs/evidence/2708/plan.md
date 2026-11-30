## Accepted Plan — #2708 [Bug] 多组织账号 PC 登录失败：beaconiam 主线分叉丢 select-org 回灌（50202）+ PC 回调吞诊断 [Core Update Required]

Tags: bug, code:frontend, code:test, code:iam

> **Rev R2（2026-11-30）— plan_gap 补丁：Phase A 环境钉定 + 提交对象远端发布**
> 针对 escalation（`node-beaconwork-w2702`，在**非 canonical 主机**的 fresh clone 上执行）：该节点实测 `origin/main...main` = `6 0`、5 个 SHA 对象缺失、工作树在 `fix/500-code-org`、`git log --all -S original_code` = 0，据此判定「Phase A 前提失效、#514/#515/#516 提交从未存在」。
> **Architect 复核：该结论不成立。** 在 canonical checkout（主机 `opencode`，`$HOME/beaconiam`，分支 `main`，tip `8ca2c0b`）上同一组命令全部复现计划值：`rev-list --left-right --count origin/main...main` = `7	5`、5 个对象均为 `main` 祖先、`git log --all -S original_code` = 2、工作树 dirty 且恰为 #493/#494 两文件、`git merge-tree` 冲突恰为计划列出的 4 个文件 —— 这是**执行环境错配**，不是计划缺口。
> 故：**否决 Option A**（在 beaconiam 重新实现 #514/#515/#516 —— 功能已存在，重写=重复实现 + 回归风险）**与 Option B**（拆单 —— 对象就在 canonical checkout，拆单只会把可执行任务推迟）；**采纳 Option C**（提交对象存在于 canonical checkout），并新增：**A0 环境钉定**、**A1 提交对象远端发布**（防 GC + 让非 canonical 节点也能执行）、**R1 能力存在性断言**、**R1 错目录负例**（`NEG_WRONG_DIR_*`，锁死「远端 422 ⇒ 对象不存在」的方向性误判）。

> **Architect 裁定摘要（与 Issue 正文的差异）**：Issue 正文判断「IAM 已有能力、tuneloop 没接 select-org」**不成立**——
> IAM 的组织选择本就在 OAuth 流程内完成（`/oauth/authorize` 恒转 `/login`，多组织选完后回跳带**新 code**），
> tuneloop 侧没有也不应新增 select-org 接线（沿用 #2454 D1「不在 tuneloop 侧伪造上下文」）。
> 实测根因是**发布回归**：预生产 IAM 由 `origin/main` 重建，而 `origin/main` 从未收到 beaconiam 本地 main 上的
> #514/#515/#516 提交；同时 11-27 验证过的旧构建又不含 #508，**两侧构建各缺一半能力**。
> 因此本单交付两件事：**A. beaconiam 主线归一（让 origin/main 同时含两侧能力）**；**B. tuneloop 侧把 50202 诊断从「被吞成认证失败」改为可执行提示 + 文档口径校正**。发布与真机 E2E 属部署侧（见 D11）。

### 背景与现状核对（代码/产物为据）

| # | 事实 | 依据 |
|---|---|---|
| 1 | 预生产 IAM 产物**不含** select-org 回灌能力 | `curl -s https://preiam.cadenzayueqi.com/ \| grep -oE 'assets/[^\"]+\.js'` → `assets/index-CgYFoD0h.js`；`grep -c original_code` → **0** |
| 2 | 预生产当时部署的就是 `origin/main` 构建 | #2589 回执：`beaconiam_20261130-022716_5395903`；`git -C ~/beaconiam log -1 origin/main` → `5395903` |
| 3 | `origin/main` 缺 #514（select-org 回灌 code） | `git -C ~/beaconiam merge-base --is-ancestor f5a6488 origin/main` → 非 0（NO）；`git log --oneline origin/main..main` 含 `f5a6488`、`7bb6e31` |
| 4 | 本地 `main` 与 `origin/main` **分叉**（非快进） | `git -C ~/beaconiam rev-list --left-right --count origin/main...HEAD` → `7	5`；merge-base = `3e53d92` |
| 5 | 两侧各有对方缺失的能力（互为回退） | origin 独有：`runUniqueOwnerMigration`、`OrgHandler.TransferOwnership`、#511（停写 `user_org_relations.sys_perm`）；本地独有：`HandleSelectOrg`/`issueOrgBoundCode`、`runAuthorizationCodeOrgContextMigration`、`runWxMergeTicketMigration` |
| 6 | 11-27 验证通过的构建反而缺 #508 | `beaconiam_20261127-032858_7bb6e31` 早于 `61f8a8f`（#508 合入 `origin/main`）→ 回退到该包会丢掉转让所有权 |
| 7 | 冲突区（merge-tree 实测） | `cmd/api/main.go`、`internal/auth/handler.go`、`internal/handler/org_handler.go`、`internal/handler/org_handler_create_test.go` |
| 8 | tuneloop 不需要 select-org 接线 | `backend/handlers/auth.go:Callback` 只做 code→token 交换与上下文校验，不参与组织选择；IAM `HandleAuthorize` 恒 `Redirect(302, "/login?"+query)` |
| 9 | **tuneloop 侧真实缺陷：回调失败把后端 message 吞成「认证失败」** | `frontend-pc/src/App.jsx:916-919` 对非 2xx 读 `response.text()` 并抛通用 `Error`；catch 走 `userFacingErrorMessage(error, '认证失败')`（`apiError.js` 只透传 `name==='ApiError'`）→ 恒为「认证失败」，50202 的 message 与处置指引从未展示 |
| 10 | 文档已宣称「展示后端 message」，实现却相反 | `docs/topics/iam/iam-notes.md:194`、`docs/spec/api/api.md:228` 均写「PC 前端展示后端 message」；实际 `/callback` 是 `App.jsx:OAuthCallback`（`App.jsx:1032`） |
| 11 | `frontend-pc/src/pages/AuthCallback/index.tsx` 是**死代码** | 全仓无 import（`grep -rn "AuthCallback" frontend-pc/src` 仅自身定义）；`/callback` 路由指向 `App.jsx:OAuthCallback` |
| 12 | select-org 请求体文档已过时 | `docs/topics/iam/iam-notes.md:190` 写 `{org_id, code}`；实现为 `{org_id, client_id, redirect_uri, state, original_code}`（beaconiam `internal/auth/handler.go:1467-1478`） |
| 13 | 本地 beaconiam 主 checkout 有**他人未提交修改** | `git -C ~/beaconiam status --short` → `M internal/handler/permission_handler.go`、`M internal/handler/user_handler.go`（#493/#494 现场工作）→ 本单必须绕开主 checkout |
| 14 | 计划 Phase A 的 5 个提交**从未推送**，只存在于 canonical checkout | `git -C ~/beaconiam log --oneline origin/main..main` → 5 条（`8ca2c0b`/`6bda540`/`c6cc52a`/`7bb6e31`/`f5a6488`）；`git log --all -S original_code --oneline` → 2 条。因此 `gh api repos/HiJohns/beaconiam/commits/<sha>` 返回 **422 是预期的**，不能作为「提交不存在」的证据 |
| 15 | canonical checkout 身份（Phase A 必须先钉定） | 主机 `opencode`（`hostname`），路径 `$HOME/beaconiam`，分支 `main`，tip `8ca2c0b`，merge-base `3e53d92d…`，`rev-list --left-right --count origin/main...main` = `7	5`，8 个待断言 SHA（`f5a6488`/`7bb6e31`/`c6cc52a`/`6bda540`/`8ca2c0b`/`c300f5e`/`4a0cb5c`/`8fa5eb9`）全部 `git cat-file -t` = `commit` |
| 16 | 「环境错配」的失败模式（escalation 来源） | 非 canonical 节点实测：`rev-list` = `6	0`、5 个 SHA `cat-file` fatal、`git log --all -S original_code` = 0、工作树干净且在 `fix/500-code-org` → 与 canonical checkout 完全相反的读数。判定规则见 A0：**读数不符 = INFRA-BLOCKED，不得改写计划前提** |

**结论**：用户可见缺陷 = 「多组织账号 PC 登不进」；其成因是 **IAM 发布物缺 select-org 回灌**（分叉 + 重建），而不是 tuneloop 缺功能。tuneloop 可交付且必须交付的是：把 50202 从「认证失败」变成**可诊断、可执行**的提示，并把「IAM 构建必须来自 origin/main、且主线不得分叉」写成可校验的发布口径。

### 变更点

#### Phase A — beaconiam 主线归一（保留两侧能力，不动主 checkout）

A0. **环境钉定（canonical checkout）** —— Phase A 的全部对象只存在于 canonical checkout（当前 = 主机 `opencode`，`$HOME/beaconiam`，分支 `main`，tip `8ca2c0b`）。开跑前必须逐项断言；任一不符 → `INFRA-BLOCKED`（exit 2），在 Work Summary 写实测值并**停止**：

| # | 命令（`BEACONIAM_DIR` 默认 `$HOME/beaconiam`） | 期望 |
|---|---|---|
| A0.1 | `git -C "$BEACONIAM_DIR" rev-parse --git-dir` | 成功（目录是 git 仓库） |
| A0.2 | `git -C "$BEACONIAM_DIR" branch --show-current` | `main` |
| A0.3 | `git -C "$BEACONIAM_DIR" rev-list --left-right --count origin/main...main` | `7	5` |
| A0.4 | `git -C "$BEACONIAM_DIR" merge-base origin/main main` | `3e53d92d…` |
| A0.5 | 逐个 `git -C "$BEACONIAM_DIR" cat-file -t` + `merge-base --is-ancestor <sha> main` | 8 个 SHA 全部 `commit` 且均为 `main` 祖先 |
| A0.6 | `git -C "$BEACONIAM_DIR" status --short` | 基线应为 `M internal/handler/permission_handler.go`、`M internal/handler/user_handler.go`（#493/#494 的他人 WIP）；**只记录基线，不动它们**。若他人已提交这两处，记录当前基线后继续（不得回滚、不得 stash、不得 commit） |
| A0.7 | `git -C "$BEACONIAM_DIR" merge-tree --write-tree origin/main main`（冲突文件名） | 恰为 `cmd/api/main.go`、`internal/auth/handler.go`、`internal/handler/org_handler.go`、`internal/handler/org_handler_create_test.go` |

**禁止的环境「修复」**（A0 不符时）：`git clone` 重建 checkout、`git gc`/`git prune`、`git reset --hard`、切换分支、`git remote prune`。**也禁止**据此判定 Phase A 不可执行：读数与 A0 不符只说明**这台机不是 canonical checkout**。

**远端断言不是存在性证据**：这 5 个提交从未推送，`gh api repos/HiJohns/beaconiam/commits/<sha>` → 422、`gh pr list --search 514` → 空，都是**预期**（把它们送进 `origin/main` 正是 Phase A 的目的）。把「远端 422」当作「对象不存在」是方向性误判，R1 的 `NEG_WRONG_DIR_*` 负例专门锁死该误判。

> 若执行节点不是 canonical checkout（A0.3/A0.5 不符）：**不要**继续 A1；改为在 canonical 主机（`opencode`）执行 A1 发布远端临时分支，然后在任意节点从 `origin/fix/2708-local-main-514-516` 继续 A2–A6。两步都由本单承载，不另立 Issue。

A1. **先把本地线发布到远端临时分支**（防对象被 GC，并让非 canonical 节点也能继续执行 A2）：

```bash
git -C "$BEACONIAM_DIR" push origin main:refs/heads/fix/2708-local-main-514-516
git ls-remote --heads origin fix/2708-local-main-514-516    # 期望 tip = 8ca2c0b…
```

幂等：远端已存在且 tip 与本地 `main` 相同 → 跳过；已存在但 tip 不同 → **停止**并报 `INFRA-BLOCKED`（禁止 force-push，见 D4）。

A2. 用**独立 worktree** 合入，避开 `$HOME/beaconiam` 里 #493/#494 的未提交修改：

```bash
git -C "$BEACONIAM_DIR" fetch origin
git -C "$BEACONIAM_DIR" worktree add -b fix/2708-reconcile-origin-main /tmp/opencode/beaconiam-2708 origin/main
cd /tmp/opencode/beaconiam-2708 && git merge --no-ff origin/fix/2708-local-main-514-516
```

> 合并源用 **A1 发布的远端分支**（不是本地 `main`）：这样合并可在任意节点复现，且合并内容有远端可核验锚点。A0.5 的本地对象断言只由**执行 A1 的那台机**负责。

A3. 冲突（实测恰 4 个文件，见 A0.7）按「**两侧语义全保留**」解，禁止用一侧覆盖另一侧：

| 文件 | 必须保留（origin 侧） | 必须保留（本地 main 侧） |
|---|---|---|
| `internal/auth/handler.go` | #508/#511 语义、`resolveUserOrg` 既有签名 | `SelectOrgRequest{OrgID, ClientID, RedirectURI, State, OriginalCode}`、`HandleSelectOrg` 的 `issueOrgBoundCode`、`resolveGrantContext` |
| `internal/handler/org_handler.go` | `TransferOwnership`、`activeOwner`、#506 父组织职能角色 | `CreateOrg` 的 `PermissionAdmin` + 父组织范围校验（#515） |
| `cmd/api/main.go` | `runUniqueOwnerMigration` 等 origin 迁移、`/organizations/:id/transfer-ownership` 路由 | `runAuthorizationCodeOrgContextMigration`、`runWxMergeTicketMigration`、`/auth/select-org` 路由 |
| `internal/handler/org_handler_create_test.go` | #511/#515 两侧断言 | 同左（两侧用例都保留） |

A4. 归一后必须自证「没丢能力」：beaconiam 构建 + 两侧定向单测 + UI 类型检查（R2）。若 `beaconiam/ui/node_modules` 缺失，先 `npm ci`（经 `heavy-run.sh` 取锁），不得跳过 UI 类型检查。

A5. 推送并合入主线（走 PR，不 force-push、不 rebase 掉 origin 侧提交）。R1 断言的提交集合（逐条 `merge-base --is-ancestor <sha> origin/main`）：`f5a6488`、`7bb6e31`（#514 回灌 + 诊断日志）、`c6cc52a`、`6bda540`（#515 CreateOrg 授权）、`8ca2c0b`（#516 合并凭证）、`c300f5e`（#506 父组织职能角色）、`4a0cb5c`（#508 唯一 OWNER/转让）、`8fa5eb9`（#511 停写 sys_perm）。

```bash
git push -u origin fix/2708-reconcile-origin-main
gh pr create --repo HiJohns/beaconiam --base main --head fix/2708-reconcile-origin-main --title "fix(2708): reconcile origin/main with #514/#515/#516" --body-file tmp/beaconiam-pr-2708.md
gh pr merge --repo HiJohns/beaconiam --merge fix/2708-reconcile-origin-main   # 或 Owner 在网页合并
git -C "$BEACONIAM_DIR" fetch origin   # R1 断言以 fetch 后的 origin/main 为准
```

A6. 合入后复核（A5 的收尾）：`git -C "$BEACONIAM_DIR" rev-list --count origin/main..main` = 0；`git -C "$BEACONIAM_DIR" grep -c issueOrgBoundCode origin/main -- '*.go'` ≥ 1；临时分支 `fix/2708-local-main-514-516` **保留到 R1 证据生成完毕**（R1 断言 `IAM_REMOTE_TEMP_BRANCH=1`），此后可删。

#### Phase B — tuneloop：回调失败可诊断（不再吞 50202）

B1. 新增纯函数模块 `frontend-pc/src/services/authCallbackFailure.js`（唯一出口，便于 `node --test`）：

```js
import { resolveErrorMessage } from './errorMessages.js'

export const ORG_CONTEXT_MISSING_CODE = 50202

// 回调非 2xx 的用户可见描述。契约：
//   - payload 非对象（null / HTML 串 / 数组）一律安全降级，不抛二次异常；
//   - 50202 → 后端 message + 「多个可登录组织，需在身份中心选择组织」的可执行提示；
//   - 其余 → resolveErrorMessage（中文 message 透传、ASCII 技术串落中文兜底）。
export function describeCallbackFailure(status, payload) { ... }
// 返回 { code, message, hint }
```

B2. `frontend-pc/src/services/errorMessages.js` 的 `ERROR_CODE_MAP` 增加 `50202: '登录上下文缺失（未选择组织），请重新登录'`（后端 message 缺失时的兜底；不改变既有 5xx 形态判定）。

B3. `frontend-pc/src/App.jsx` 的 `OAuthCallback` 失败分支改为**解析 JSON 失败体**并渲染 `message` + `hint`：

- 非 2xx：`const payload = await response.json().catch(() => null)` → `describeCallbackFailure(response.status, payload)` → `setErrorMsg(failure.message)` + `setErrorHint(failure.hint)` + `return`（**先于**任何 `storeToken`/`localStorage.setItem`）；
- 20000 成功路径、`relogin` 分支、`original requested URL` 重定向、重试按钮**全部保持不变**；
- 不再出现 `throw new Error('Token exchange failed: ...')` 的裸文本路径（该路径正是吞掉 50202 的原因）。

B4. 新增单测 `frontend-pc/tests/authCallbackFailure.test.mjs`（`node --test` 纯函数）覆盖：50202（中/英 payload）、其他 5xx 中文 message 透传、4xx ASCII message 落兜底、`payload=null`/`'<html>502</html>'`/`[]` 降级、`code` 缺失、重复调用幂等；并内置**朴素实现对照**（`(s,p) => '认证失败'`）证明 fixture 能区分缺陷实现。

B5. `scripts/verify-2708.sh r3` 的静态探针必须**可证伪**：从 `App.jsx` 截取 `if (!response.ok)` 到该分支 `return` 之间的区块做判定（不是全文件 grep），并在 `tmp/verify-2708-inject/app-raw.jsx` 放一份「改造前写法」（`errorText` + 裸 `throw new Error`）复跑 → 期望 `INJ_APP_RAW_TEXT_LEAK=1`、`INJ_APP_USES_DESCRIBER=0`、`INJ_APP_PARSES_JSON_BODY=0`，据此输出 `STATIC_INJECT_RED=1`；真实实现上三项必须分别为 0／1／1。

#### Phase C — 口径文档与发布校验

C1. `docs/spec/api/api.md`（回调章节）：
- 补 select-org 请求体字段（`org_id`/`client_id`/`redirect_uri`/`state`/`original_code`）与「必须用 select-org 返回的新 code 换 token」；
- 修正 50202 处置口径：PC 前端展示后端 message + 「多个可登录组织」指引，**失败分支不落 token**；
- 写明 IAM 构建来源要求：预生产 IAM 必须由 `origin/main` 构建，且 `origin/main` 必须包含授权码组织绑定能力。

C2. `docs/topics/iam/iam-notes.md`：
- 修正第 190 行过时请求体；
- 新增「2026-11-30 多组织登录回归」小节：现象、根因（本地 main 与 origin/main 分叉、由 origin/main 重建丢 #514）、判定命令（`merge-base --is-ancestor` / 产物 `grep original_code`）、解除条件。

C3. `docs/ops/release-checklist.md`：发布前新增「beaconiam 主线无分叉」校验（`git -C ../beaconiam fetch && test -z "$(git -C ../beaconiam log --oneline origin/main..main)"`），发布后新增「产物含 `original_code`」探针。

#### Phase D — 发布与真机 E2E（部署侧，非合同行，见 D11）

- 用 `origin/main` 重新构建并部署预生产 beaconiam；校验 `preiam/assets/*.js` 含 `original_code`、日志出现 `[SELECT_ORG] issued org-bound code`；
- 多组织账号（`haidian_staff@tuneloop.com` 或 `linwx1978@163.com`）在 `preweb` 选择任一组织后进入后台，顶部身份/网点正确；单组织账号回归；
- 收口时创建 `[Ops-Followup of #2708]` 跟踪 Issue（`waitForConfirm`，无 `status:*`）。

### Files（变更文件清单）

- `beaconiam/cmd/api/main.go`
- `beaconiam/internal/auth/handler.go`
- `beaconiam/internal/handler/org_handler.go`
- `beaconiam/internal/handler/org_handler_create_test.go`
- `beaconiam/internal/auth/handler_select_org_code_test.go`
- `beaconiam/internal/handler/org_create_authz_515_test.go`
- `beaconiam/ui/src/pages/SelectOrg.tsx`
- `beaconiam/ui/src/pages/Login.tsx`
- `beaconiam/ui/src/services/api.ts`
- `frontend-pc/src/services/authCallbackFailure.js`
- `frontend-pc/src/services/errorMessages.js`
- `frontend-pc/src/App.jsx`
- `frontend-pc/tests/authCallbackFailure.test.mjs`
- `scripts/verify-2708.sh`
- `docs/spec/api/api.md`
- `docs/topics/iam/iam-notes.md`
- `docs/ops/release-checklist.md`
- `docs/evidence/2708/plan.md`
- `docs/evidence/2708/R1-iam-main.txt`
- `docs/evidence/2708/R2-iam-build.txt`
- `docs/evidence/2708/R3-callback-runtime.txt`
- `docs/evidence/2708/R4-docs.txt`
- `docs/evidence/2708/R5-build-lint.txt`
- `docs/evidence/2708/evidence.json`
- `docs/evidence/2708/pre-ready-2708.json`

### Core Update

<!-- plan-lint 不需要此段，但 P7 契约三向核对需要可读说明 -->

| 文档 | 当前状态 | 修改内容 | 原因 |
|---|---|---|---|
| `docs/spec/api/api.md` | 回调章节已写 50202 契约，但 select-org 请求体与「前端展示后端 message」与实际实现不一致（前端吞诊） | 补 select-org 5 字段请求体与「必须用返回的新 code 换 token」；修正 50202 前端处置（展示 backend message + 组织选择指引、失败不落 token）；写明 IAM 构建必须来自 `origin/main` 且含组织绑定能力 | 文档宣称的行为在实现中不存在（事实 10），且 IAM 构建来源无约束（事实 2/3/4） |
| `docs/topics/iam/iam-notes.md` | 第 190 行请求体写 `{org_id, code}`；部署顺序只写「beaconiam 先发布」 | 修正请求体为 5 字段；新增 2026-11-30 回归留痕（分叉 + 由 origin/main 重建丢 #514）与判定/解除命令 | 过时字段会误导排障（事实 12）；没有留痕，同类分叉回退会再次发生（事实 3/4/5） |

### Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据 |
|---|---|---|---|---|---|---|
| R1 IAM 主线归一：`origin/main` 同时含本地与远端两侧能力 | `beaconiam/cmd/api/main.go`、`beaconiam/internal/auth/handler.go`、`beaconiam/internal/handler/org_handler.go`、`beaconiam/ui/src/pages/SelectOrg.tsx` | `bash scripts/verify-2708.sh r1` | canonical checkout（A0.1–A0.7 全通过）已合并并推送、`origin/main` 已 fetch、远端临时分支已在 | IAM | 8 个已验收提交均为 `origin/main` 祖先；`git rev-list --count origin/main..main` = 0；`origin/main` 含 `issueOrgBoundCode`（能力存在性，非仅「无分叉」）；迁移三件套（unique-owner / authorization-code-org / wx-merge-ticket）与两条路由（`/auth/select-org`、`transfer-ownership`）并存；`SelectOrg.tsx` 仍回灌 `original_code`；`origin/fix/2708-local-main-514-516` 存在且 tip=`8ca2c0b` | R1 |
| R2 归一后不丢功能：构建 + 两侧定向单测 + UI 类型检查 | `beaconiam/internal/auth/handler.go`、`beaconiam/internal/handler/org_handler.go` | `bash scripts/verify-2708.sh r2` | 归一后的 beaconiam 分支工作树 | IAM | 构建 0 退出；select-org 回灌用例与组织所有者/创建授权用例均 0 FAIL；UI 类型检查 0 | R2 |
| R3 PC 回调失败可诊断：50202 不再显示「认证失败」 | `frontend-pc/src/services/authCallbackFailure.js`、`frontend-pc/src/services/errorMessages.js`、`frontend-pc/src/App.jsx`、`frontend-pc/tests/authCallbackFailure.test.mjs` | `bash scripts/verify-2708.sh r3` | 回调返回 502/50202、其他 5xx、4xx ASCII、损坏体（HTML/数组/null）、20000 成功 | PC | 50202 显示后端 message + 「多个可登录组织，需在身份中心选择组织」提示；失败分支不写任何 token；其他 5xx 中文 message 透传；损坏体回落中文兜底且不抛二次异常；成功路径行为不变 | R3 |
| R4 口径文档与发布校验同步 | `docs/spec/api/api.md`、`docs/topics/iam/iam-notes.md`、`docs/ops/release-checklist.md` | `bash scripts/verify-2708.sh r4` | 修后文档 | 文档 | select-org 请求体 5 字段；50202 前端处置；IAM 构建来源=origin/main；2026-11-30 回归留痕；发布前分叉校验 + 发布后 `original_code` 探针 | R4 |
| R5 tuneloop 构建/静态门 | `frontend-pc/src/App.jsx`、`frontend-pc/src/services/authCallbackFailure.js`、`frontend-pc/src/services/errorMessages.js`、backend（未改动，仅编译冒烟） | `bash scripts/verify-2708.sh r5` | 修后工作树 | PC + 后端 | PC 构建 0；改动文件 ESLint 0 error；后端编译 0；回调单测 0 | R5 |

### G0 Golden Acceptance

| 行 | fixture | entry | artifact | assertions | negative |
|---|---|---|---|---|---|
| R1 | canonical checkout（A0 全项通过）已合并并推送；`origin/main` 已 fetch；远端临时分支已在 | `bash scripts/verify-2708.sh r1` | `docs/evidence/2708/R1-iam-main.txt` | `IAM_DIR_OK=1`、`IAM_MAIN_HAS_514=1`、`IAM_MAIN_HAS_515=1`、`IAM_MAIN_HAS_516=1`、`IAM_MAIN_HAS_506=1`、`IAM_MAIN_HAS_508=1`、`IAM_MAIN_HAS_511=1`、`IAM_MAIN_HAS_SELECT_ORG_CODE=1`、`IAM_MAIN_DIVERGED=0`、`IAM_MIGRATIONS_BOTH=1`、`IAM_ROUTES_BOTH=1`、`IAM_UI_OAUTH_WIRING=1`、`IAM_REMOTE_TEMP_BRANCH=1`、`WORKTREE_DIRTY_UNTOUCHED=1`、`NEG_WRONG_DIR_EXIT=2`、`NEG_WRONG_DIR_NO_GAP_CLAIM=1` | 任一提交不是 `origin/main` 祖先、分叉计数非 0、三迁移或两路由缺失、`origin/main` 无 `issueOrgBoundCode`、`SelectOrg.tsx` 不含 `original_code`、远端临时分支缺失/ tip 不符、`$HOME/beaconiam` 的 #493/#494 未提交修改被提交/覆盖 → FAIL；**A0 读数不符的目录必须 exit 2 且不得产出「提交不存在/计划失效」结论** → FAIL |
| R2 | 归一后的 beaconiam 分支（依赖已就绪） | `bash scripts/verify-2708.sh r2` | `docs/evidence/2708/R2-iam-build.txt` | `IAM_BUILD=0`、`IAM_AUTH_TEST=0`、`IAM_HANDLER_TEST=0`、`IAM_UI_TSC=0`、`IAM_508_TEST_CASE=1`、`IAM_514_TEST_CASE=1` | 任一非 0、或两侧用例任一被删/被 skip（计数不为 1）→ FAIL |
| R3 | 纯函数 fixture：50202（中文/英文 payload）、50015 中文、40400 ASCII、`null`、HTML 串、数组、缺 code；朴素实现对照 | `bash scripts/verify-2708.sh r3` | `docs/evidence/2708/R3-callback-runtime.txt` | `CALLBACK_TEST_EXIT=0`、`CODE_50202_MESSAGE=1`、`CODE_50202_HINT=1`、`ORG_HINT=1`、`OTHER_5XX_PASSTHROUGH=1`、`DAMAGED_BODY_FALLBACK=1`、`NAIVE_LEAK=1`、`APP_USES_DESCRIBER=1`、`APP_PARSES_JSON_BODY=1`、`APP_RAW_TEXT_LEAK=0`、`NO_TOKEN_ON_FAILURE=1` | 50202 仍返回「认证失败」或裸 JSON、失败分支写了 token、损坏体抛异常、朴素实现与真实实现不可区分 → FAIL |
| R4 | 修后三份文档 | `bash scripts/verify-2708.sh r4` | `docs/evidence/2708/R4-docs.txt` | `API_SELECT_ORG_BODY=1`、`API_50202_HANDLING=1`、`API_IAM_BUILD_REQ=1`、`IAM_NOTES_BODY_FIX=1`、`IAM_NOTES_REGRESSION=1`、`RELEASE_CHECK_GUARD=1` | 仍有 `{org_id, code}` 过时字段、未写 50202 处置、未写 origin/main 构建要求、无回归留痕、无发布前分叉校验 → FAIL |
| R5 | 修后 tuneloop 工作树（依赖已装） | `bash scripts/verify-2708.sh r5` | `docs/evidence/2708/R5-build-lint.txt` | `PC_BUILD=0`、`LINT_EXIT=0`、`GO_BUILD=0`、`CALLBACK_TEST_EXIT=0` | 任一非 0 → FAIL |

### Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|---|---|---|---|---|---|---|
| R1 | `bash scripts/verify-2708.sh r1 > docs/evidence/2708/R1-iam-main.txt` | `docs/evidence/2708/R1-iam-main.txt` | exit 0 且含 `IAM_DIR_OK=1` `IAM_MAIN_HAS_514=1` `IAM_MAIN_HAS_515=1` `IAM_MAIN_HAS_516=1` `IAM_MAIN_HAS_506=1` `IAM_MAIN_HAS_508=1` `IAM_MAIN_HAS_511=1` `IAM_MAIN_HAS_SELECT_ORG_CODE=1` `IAM_MAIN_DIVERGED=0` `IAM_MIGRATIONS_BOTH=1` `IAM_ROUTES_BOTH=1` `IAM_UI_OAUTH_WIRING=1` `IAM_REMOTE_TEMP_BRANCH=1` `WORKTREE_DIRTY_UNTOUCHED=1` `NEG_WRONG_DIR_EXIT=2` `NEG_WRONG_DIR_NO_GAP_CLAIM=1` | PASS（16 项 token 全为期望值） | 任一提交不在 `origin/main`、分叉计数非 0、迁移/路由缺一、`origin/main` 缺 `issueOrgBoundCode`、UI 无 `original_code`、远端临时分支缺失、`$HOME/beaconiam` 未提交修改被改动 → FAIL；A0 读数不符的目录必须 `exit 2` 且不得输出「提交不存在/Phase A 失效」结论 → 否则 FAIL | dev |
| R2 | `bash scripts/verify-2708.sh r2 > docs/evidence/2708/R2-iam-build.txt` | `docs/evidence/2708/R2-iam-build.txt` | exit 0 且含 `IAM_BUILD=0` `IAM_AUTH_TEST=0` `IAM_HANDLER_TEST=0` `IAM_UI_TSC=0` `IAM_508_TEST_CASE=1` `IAM_514_TEST_CASE=1` | PASS（6 项 token 全为期望值） | 任一构建/测试非 0、或两侧用例被删/被 skip → FAIL | dev |
| R3 | `bash scripts/verify-2708.sh r3 > docs/evidence/2708/R3-callback-runtime.txt` | `docs/evidence/2708/R3-callback-runtime.txt` | exit 0 且含 `CALLBACK_TEST_EXIT=0` `CODE_50202_MESSAGE=1` `CODE_50202_HINT=1` `ORG_HINT=1` `OTHER_5XX_PASSTHROUGH=1` `DAMAGED_BODY_FALLBACK=1` `NAIVE_LEAK=1` `APP_USES_DESCRIBER=1` `APP_PARSES_JSON_BODY=1` `APP_RAW_TEXT_LEAK=0` `NO_TOKEN_ON_FAILURE=1` | PASS（11 项 token 全为期望值） | 50202 落「认证失败」/裸 JSON、失败分支写 token、损坏体抛异常、朴素对照不可区分 → FAIL | dev |
| R4 | `bash scripts/verify-2708.sh r4 > docs/evidence/2708/R4-docs.txt` | `docs/evidence/2708/R4-docs.txt` | exit 0 且含 `API_SELECT_ORG_BODY=1` `API_50202_HANDLING=1` `API_IAM_BUILD_REQ=1` `IAM_NOTES_BODY_FIX=1` `IAM_NOTES_REGRESSION=1` `RELEASE_CHECK_GUARD=1` | PASS（6 项 token 全为期望值） | 任一文档口径缺失或仍为过时字段 → FAIL | dev |
| R5 | `bash scripts/verify-2708.sh r5 > docs/evidence/2708/R5-build-lint.txt` | `docs/evidence/2708/R5-build-lint.txt` | exit 0 且含 `PC_BUILD=0` `LINT_EXIT=0` `GO_BUILD=0` `CALLBACK_TEST_EXIT=0` | PASS（4 项 token 全为期望值） | 任一非 0 → FAIL | dev |

### Artifact Provenance

- 生成器：新增 `scripts/verify-2708.sh`（`r1`–`r5`；沿用 `scripts/verify-2609.sh` 结构：首行 provenance、重命令经 `~/.config/opencode/scripts/heavy-run.sh` 取锁、`FIX_REF` 可覆盖锚点、`BEACONIAM_DIR` 缺失即 `INFRA-BLOCKED` 退出 2）。
- 每个文本 artifact 首行：`# build=1.0.<fix短码> # commit=<40 位 sha> # dirty=false`，随后 `# tree=<HEAD sha>`；证据必须在 fix commit **之后**生成（默认锚点 `git log --grep="^fix(issue-2708)"`）。
- R1/R2 的 beaconiam 侧事实以 `# beaconiam_commit=<sha>`、`# beaconiam_origin_main=<sha>`、`# beaconiam_pr=<n>` 三行记录；跨仓操作在 `/tmp/opencode/beaconiam-2708` 独立 worktree 完成，`$HOME/beaconiam` 的 #493/#494 未提交修改保持原样。
- 重命令（beaconiam 构建/定向单测/UI 类型检查、PC 构建、后端编译）一律经 `~/.config/opencode/scripts/heavy-run.sh -- <cmd>` 取锁。
- R1 的错目录负例：用 `BEACONIAM_DIR=tmp/verify-2708-fixtures/empty-checkout`（空 git 仓库，不含 5 个对象）跑 `bash scripts/verify-2708.sh r1` → 期望 `exit 2`、`NEG_WRONG_DIR_DIR_OK=0`、`NEG_WRONG_DIR_EXIT=2`、`NEG_WRONG_DIR_NO_GAP_CLAIM=1`（即脚本拒绝下结论）；两次运行的 token 都写入同一个 artifact `docs/evidence/2708/R1-iam-main.txt`，`tmp/` fixture 不作为证据。
- 逐条清单（全部位于 `docs/evidence/2708/`）：
  - `docs/evidence/2708/R1-iam-main.txt`
  - `docs/evidence/2708/R2-iam-build.txt`
  - `docs/evidence/2708/R3-callback-runtime.txt`
  - `docs/evidence/2708/R4-docs.txt`
  - `docs/evidence/2708/R5-build-lint.txt`
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 2708 --summary-file tmp/pre-ready-2708-summary.md --changed-files tmp/pre-ready-2708-changed.txt --evidence-file docs/evidence/2708/evidence.json --report docs/evidence/2708/pre-ready-2708.json`
- evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

### Input Truth & Tool Preflight

- **Source of truth**：
  - 「IAM 是否具备组织回灌」= 预生产产物（`preiam/assets/index-*.js` 的 `original_code`）+ `beaconiam/internal/auth/handler.go`（`issueOrgBoundCode` / `resolveGrantContext`）；
  - 「发布物从哪来」= `git -C $HOME/beaconiam ls-remote origin main` 与部署包名（`beaconiam_<ts>_<sha>`）；
  - 「tuneloop 回调契约」= `backend/handlers/auth.go:Callback`（50202 生成条件）+ `docs/spec/api/api.md` 回调章节；
  - 「PC 回调实现」= `frontend-pc/src/App.jsx:OAuthCallback`（唯一生效路由 `/callback`）。
- **实施前差异核对（先跑，结果入 Work Summary）**：
  - **环境钉定（A0，第一优先）**：`git -C $HOME/beaconiam rev-parse --show-toplevel`、`branch --show-current`、`rev-list --left-right --count origin/main...main`、`merge-base origin/main main`、8 个 SHA 的 `cat-file -t` + `merge-base --is-ancestor`、`status --short`、`merge-tree --write-tree` 冲突名单 → 必须逐项等于 A0 表期望值；不符 → INFRA-BLOCKED（exit 2），**不得**改写计划前提、不得 clone/gc/reset 修环境；
  - `git -C $HOME/beaconiam rev-list --left-right --count origin/main...main` → 期望修前 `7	5`，修后 `0	0`；
  - `git -C $HOME/beaconiam merge-base --is-ancestor f5a6488 origin/main` → 修前非 0、修后 0；
  - `curl -s https://preiam.cadenzayueqi.com/` 取 bundle 后 `grep -c original_code` → 修前 **0**（本单不改这一项；发布后由 Ops-Followup 复验为 ≥1）；
  - `grep -n "Token exchange failed" frontend-pc/src/App.jsx` → 修前存在（吞诊路径），修后消失。
- **损坏输入拒绝规则（R3 fixture 必须覆盖）**：
  - `payload` 为 `null` / 字符串（如 `<html>502 Bad Gateway</html>`）/ 数组 → 必须回落中文兜底，**不得**抛异常；
  - `code` 缺失或非数字 → 视为无 code，按 message 层解析；
  - `message` 含内部诊断（`dial tcp`、`panic:`、`x509:` 等）→ 由 `resolveErrorMessage` 屏蔽为兜底，不得外溢；
  - 50202 即便 message 为空，也必须给出「未选择组织」语义（来自 `ERROR_CODE_MAP[50202]`）。
- **工具盲区（必须由 Work Summary 记录）**：
  - `frontend-pc` 无浏览器/组件测试运行器 → R3 的 UI 证据是**源码结构断言 + 纯函数运行时单测**（`evidence_type: static` + Owner 豁免，见 D10）；真实浏览器登录表现归部署侧 Ops-Followup；
  - 本机无法在 CI 中验证 GitHub 分支保护是否允许直接 push → 一律走 PR；`gh pr merge` 失败（保护策略/权限）即视为 INFRA-BLOCKED，**不得** force-push；
  - R1/R2 依赖 `$HOME/beaconiam`（可用 `BEACONIAM_DIR` 覆盖）；缺失 → exit 2，不得伪造；
  - **主机错配盲区（Rev R2 新增）**：非 canonical checkout 上执行 Phase A 会得到「对象缺失 / 无分叉」的**相反读数**（实测见事实 16）。该读数**不是**计划缺口证据：A0 不符即 INFRA-BLOCKED，须改在 canonical 主机（`opencode`）执行 A1 发布远端临时分支后再继续；
  - 预生产真机/E2E 与 IAM 重新发布不在本单合同内（需要 Owner 显式授权发布命令）。

### Decision Lock

| ID | 项 | 裁定 |
|---|---|---|
| D1 | **根因以实测为准**：本缺陷 = beaconiam 主线分叉 + 预生产由 `origin/main` 重建导致 #514 丢失；**不是** tuneloop 缺 select-org 接线 | 本计划锁定（证据见「背景与现状核对」1–6） |
| D2 | **拒绝**在 tuneloop 自建组织选择页 / 代理 select-org：IAM 组织列表接口不向空上下文 token 暴露（`/api/v1/auth/me` 无组织列表，`/organizations` 需权限），自建需新增 IAM 端点且与 `SelectOrg` 双写展示契约；沿用 #2454 D1 | 本计划锁定 |
| D3 | Phase A 在 `$HOME/beaconiam` **独立 worktree** 完成，禁止触碰主 checkout 的 #493/#494 未提交修改；冲突按「两侧语义全保留」解，禁止用一侧覆盖另一侧 | 本计划锁定 |
| D4 | 合入主线只走 PR（`fix/2708-reconcile-origin-main` → `main`），禁止 force-push / 禁止 rebase 掉 origin 侧提交 | 本计划锁定 |
| D5 | tuneloop 侧唯一交付 = 回调失败可诊断（`describeCallbackFailure` 纯函数 + `App.jsx` 接线 + `ERROR_CODE_MAP[50202]`）+ 文档口径；不改变成功路径、不改变 50202 后端语义、不落任何失败 token | 本计划锁定 |
| D6 | `ERROR_CODE_MAP[50202]` 只作 message 缺失时的兜底；后端有 message 时以 `resolveErrorMessage` L2（中文透传）为唯一出口，不覆盖后端文案 | 本计划锁定 |
| D7 | 死代码 `frontend-pc/src/pages/AuthCallback/index.tsx` **不在本单删除**（属独立清理，避免扩大 diff）；本单只改生效路由 | 本计划锁定 |
| D8 | 证据行 R1–R5 全部由 `scripts/verify-2708.sh` 生成；重命令经 `heavy-run.sh` 取锁；`tmp/` 不作为唯一证据 | 本计划锁定 |
| D9 | R1/R2 依赖 beaconiam 检查目录（`$HOME/beaconiam`，`BEACONIAM_DIR` 可覆盖）；缺失/无 push 权限 → INFRA-BLOCKED（exit 2），不得伪造证据 | 本计划锁定 |
| D10 | R3 的 UI 证据 = 源码结构断言 + 纯函数运行时单测（`evidence_type: static`，**Owner 豁免**沿用 #2609/#2454 前端静态证据惯例）；真实浏览器表现由部署侧回评 | Architect |
| D11 | 预生产 IAM 重新发布 + 多组织真机 E2E = 部署侧，收口时创建 `[Ops-Followup of #2708]`（`waitForConfirm`，无 `status:*`），**不作为合同行**；发布命令需 Owner 显式授权 | Architect / ops |
| D12 | 不在本单改 beaconiam 的功能语义（只做分叉归一）；若合并暴露两侧语义冲突（同一行为两种实现），回 Architect 另立 Issue，不得就地取舍 | 本计划锁定 |
| D13 | **Phase A 的对象只存在于 canonical checkout**（主机 `opencode` / `$HOME/beaconiam` / `main` / tip `8ca2c0b`）。远端 422、`gh pr list` 空、非 canonical 节点的 `6	0` 读数**都不是**「提交不存在」的证据；**禁止**在 beaconiam 重新实现 #514/#515/#516（Option A 已否决：重复实现 + 回归风险 + 与 D12 冲突），也**禁止**以「对象缺失」为由拆单（Option B 已否决） | 本计划锁定（Rev R2） |
| D14 | **环境钉定优先于任何实现动作**：A0 任一读数不符 → `INFRA-BLOCKED`（exit 2）+ Work Summary 记录实测值；禁止 `clone`/`gc`/`prune`/`reset --hard`/切换分支/`remote prune` 等「修环境」动作，禁止据此改写计划或发 `plan_gap` escalation | 本计划锁定（Rev R2） |
| D15 | **A1 提交对象远端发布**（`push origin main:refs/heads/fix/2708-local-main-514-516`）是本单的正式步骤，用于防对象 GC 并让非 canonical 节点可从远端继续 A2–A6；该分支**不得** force-push，保留到 R1 证据生成后再删 | 本计划锁定（Rev R2） |

### Evidence Types

| 行 ID | evidence_type | 说明 |
|---|---|---|
| R1 | static | git 祖先/分叉计数/迁移与路由符号/UI 字段/能力存在性（`issueOrgBoundCode`）/远端临时分支的静态判定 + 错目录负例（Owner 豁免见 D10） |
| R2 | build | beaconiam 构建 + 定向单测 + UI 类型检查（重命令经 heavy-run） |
| R3 | static | 纯函数运行时单测 + `App.jsx` 源码结构断言（Owner 豁免见 D10） |
| R4 | doc | 三份文档的结构断言 |
| R5 | build | PC 构建 + ESLint + 后端编译 + 回调单测 |

### Out of Scope

- 在 tuneloop 侧新增组织选择页或 select-org 代理端点（D2 已裁定拒绝；如需此形态须回 Architect 另立 Issue）。
- H5 / 小程序登录链路（`client_type ∈ {wx,wechat,mobile}`，本缺陷 D4 豁免，不受影响）。
- 删除死代码 `frontend-pc/src/pages/AuthCallback/index.tsx`（D7）。
- beaconiam 功能语义变更（例如改变 `resolveUserOrg` 的多组织策略、给空上下文 token 授默认组织）。
- `$HOME/beaconiam` 主 checkout 里 #493/#494 的未提交修改（保持原样）。
- 在 beaconiam **重新实现** #514/#515/#516（D13：提交已存在，重写属重复实现）；以「提交对象只存在于 canonical checkout」为由把 Phase A 拆出本单（D13）。
- 对 canonical checkout 做 `clone`/`gc`/`prune`/`reset --hard`/切换分支等「环境修复」（D14）。
- 预生产 IAM 重新构建/部署、多组织真机 E2E（D11，Ops-Followup）。
- 全量回归套件（由 pre-ready P5 baseline 差分与批次 gate 承担）。

### Dependencies

- 无仓库内前置 Issue（跨仓前置与关联证据见「背景与现状核对」，不构成硬依赖；Phase A 由本单自行交付）。

### Workload

- Size: L
- Basis: 跨仓（beaconiam 主线归一：A0 环境钉定 7 项 + A1 远端发布 + 4 个冲突文件 + UI 3 文件 + 2 个既有用例）+ tuneloop 4 个实现文件（新增纯函数/单测 + App.jsx + errorMessages）+ 1 个证据脚本 + 3 份文档 + 5 条证据行 + 部署侧 Ops-Followup
- Confidence: medium（beaconiam 两侧分叉的冲突解需人工判断语义，且合入主线依赖 PR 权限）

### Bug Reflection Matrix

| # | 维度 | 结论 | 证据 |
|---|---|---|---|
| 1 | 症状（symptom） | 多组织账号选完组织仍进不了 PC，页面只显示 `Authentication Error / 认证失败` | Issue 现象段；`frontend-pc/src/App.jsx:996` |
| 2 | 触发条件（trigger） | 账号在 IAM 有 ≥2 条非 `member` 的 active 关系（晋升 OWNER、双网点），且预生产 IAM 构建缺 #514 | beaconiam `resolveUserOrg`（`len(loginableRels) >= 2` → 空上下文）；预生产 bundle `original_code`=0 |
| 3 | 根因（root cause） | beaconiam 本地 main 与 `origin/main` **分叉**，11-30 由 `origin/main` 重建部署 → #514 的 org-bound code 回灌消失，多组织 code 换出空上下文 → tuneloop 50202 | 事实 1–5；`git rev-list --left-right --count` = `7	5` |
| 4 | 测试盲点 | 两侧各自的用例都绿（#514 用例只在本地 main，#508 用例只在 origin），**没有跨分支组合用例**；发布验证只看「服务 active」 | 事实 5/6；#2589 回执的部署核验项 |
| 5 | 同类路径（same class） | #515（CreateOrg 授权）、#516（wx 合并凭证）同样只在本地 main，下一次由 origin/main 重建会一并丢失 | `git log origin/main..main` 的 5 个提交 |
| 6 | 修复层（fix layer） | 跨仓：beaconiam 主线归一（A）+ tuneloop 回调诊断（B）；**不在** tuneloop 伪造组织上下文 | D1/D2；#2454 D1 |
| 7 | 红绿实证（red-green） | R1 修前 `origin/main` 不含 #514（`git grep -c issueOrgBoundCode origin/main` = 0）且分叉计数非 0，修后 `IAM_MAIN_HAS_SELECT_ORG_CODE=1`、分叉 0；**R1 错目录负例**：在 A0 读数不符的目录（`6	0` + 对象缺失）上跑 r1 → 必须 `exit 2`、`NEG_WRONG_DIR_DIR_OK=0`、不产出「Phase A 失效」结论（`NEG_WRONG_DIR_NO_GAP_CLAIM=1`）；R3 修前 50202 落「认证失败」（朴素实现对照不可区分），修后显示后端 message + 组织指引；静态探针须用改造前 `App.jsx` 片段注入复跑（`APP_RAW_TEXT_LEAK` 变 1、`APP_USES_DESCRIBER` 变 0）证明可证伪 | R1/R3 负例列 |
| 8 | 防复发（prevention） | 发布口径新增「origin/main 无分叉」前置校验 + 发布后 `original_code` 产物探针；文档留痕 2026-11-30 回归 | R4；`docs/ops/release-checklist.md` |
| 9 | 诊断可见性 | 即便再次出现同类空上下文，PC 也必须给出「未选择组织 / 多个组织」的可执行提示，而不是通用「认证失败」 | R3 断言 `CODE_50202_HINT=1`、`ORG_HINT=1` |
| 10 | 部署顺序 | IAM 必须先从 `origin/main` 发布（含 #514/#508 两侧），tuneloop 后发；否则 PC 稳定 50202（可诊断但不可登录） | R4 `API_IAM_BUILD_REQ`；D11 |

Model: DeepSeek V4.1 Flash 1017



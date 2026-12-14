## Accepted Plan (Rev 2)

Issue: #3431 — [Task] scripts/verify-3359.sh 把工作目录当 heavy 锁目录（host 锁退化 + 产品目录残留锁文件）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:accepted,size:M,needMore" --files "scripts/verify-3359.sh,scripts/verify-3431.sh,scripts/tests/test_verify_heavy_lock_dir.sh,docs/evidence/3431/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `contract-check` / `external-api-check`（只读这 5 个）。
> - `WARN:CHECK_UNKNOWN_TAG status:accepted` / `size:M` / `needMore`：三者都不在 `prompts/checks/index.tsv`，按 #3259/#3263/#3426 先例在 DL-6 显式登记，不静默忽略（Rev 1 用的是 `status:todo`，本轮改为实际标签）。
> - `WARN:CHECK_CAP dropped=…`：被截断模块本单不读取；`silent-error-check` 的意图（失败必须显式、禁止按 0 放行）内联为「守卫违规必须 exit 1」「证据对账失败必须 `RESULT: FAIL`」，由 R1 与 DL-3 固定。
> - `contract-check`：无 API / 模型 / 枚举 / 迁移变更（只改 evidence runner + 新增守卫测试与 runner），按内联最小步骤核对（DL-7）。
> - `external-api-check`：不新增外部 API；新增调用全部是本仓脚本（`scripts/verify-3431.sh`、`scripts/tests/test_verify_heavy_lock_dir.sh`），宿主 `heavy-run.sh` 调用形态不变。
> - light 边界：只读 `gh issue view`、`git show/ls-tree/log/status`、`grep/sed/awk`、`select-checks.sh`、`lock-dir.sh`；**未**跑 `go build/test`、`npm build/test`、`make`、全量 pre-ready；**未**建 worktree；**未**改代码。重命令与证据由 `/work` 在 heavy 侧生成。
> - 基线：`origin/develop` @ `1c74a98e5`（Rev 1 写的是 `0b9478e591da`，本轮按最新基线重新核对；行号与事实以此为准）。

## 计划修订说明（Rev 1 → Rev 2）

Rev 1 的实现方向（删 `heavy()` 的 `--dir` + 静态守卫 + `verify-3431.sh`）经实施证明正确，**本修订不改缺陷修法，只改被他单历史漂移打碎的验收期望**。依据 `/work` 提交的 `## Investigation Packet`（comment #2）与本轮独立复核（见「现状核对」#6）：

| # | Rev 1 写法 | Rev 2 修订 | 依据 |
|---|---|---|---|
| M1 | R3 期望 `R3359_R2_EXIT=0`、R4 期望 `R3359_R3_EXIT=0` / `R3359_DOCS_EXIT=0` / `R3359_R4_EXIT=0` | **删除**这四个聚合退出码断言；改为断言 3359 **重命令/产物层面**的 token（`*_WEAPP_BUILD_EXIT=0`、`*_PRODUCT_*=1`、`*_NATIVE_HTML_TAGS=0`、`*_CART_REGRESSION_*=…`）与 `*_HEAVY_TOKENS_FAIL=0` | 3359 的 r2/r3/r4 在**计划自己的基线**上就返回 1（#3373/#3361 后续合入，见现状 #6）；把「他单历史相对断言」当本单期望不可满足 |
| M2 | R4 同时复跑 `3359 r3`（docs 规格行）与 `3359 r4` | **不再复跑 `3359 r3`**：该 mode 只有 `grep`，**没有任何 heavy 调用**，对本单（锁目录）零信息量；其 `26×28` 断言已由 #3361 删除 | 现状 #6 实测 `grep -c '26×28' docs/spec/ui/ui.md` = 0 |
| M3 | R1 用 `V3359_HEAVY_ARITY_2`（靠 `heavy() {` 行内注释文本判定） | 改为三个与注释无关的结构断言：`V3359_HEAVY_NO_DIR_PARAM`（函数体无 `dir=`）、`V3359_HEAVY_TIMEOUT_ONLY`（函数体有 `local tmo="$1"`）、`V3359_HEAVY_SHIFT1`（`shift` 不带参数，**禁止 `shift 2`**） | 现状 #8 实测：被 Rev 1 当作模板的 `scripts/verify-3361.sh:88-92` 仍写着 `shift 2` 且调用点仍传第二实参（被丢弃）——照抄会把命令行第一个 token 一起 shift 掉 |
| M4 | 现状表 #10 断言「3359 既有证据行复跑不变」 | 改为「3359 r1 仍全绿；r2/r3/r4 的**历史相对断言**在基线已红，归 #3433」 | 现状 #6 |
| M5 | `R4` 产物名 `R4-rerun-r3-r4.txt` | 改为 `R4-rerun-r4-regression.txt`（内容只剩 r4） | M2 |

> Issue 正文的验收标准第 2 条写「`bash scripts/verify-3359.sh <each mode>` 重跑通过」。按上述实测该条**在基线不可满足**（4 个 mode 中 3 个红），Rev 2 把它收窄为「复跑 3359 的**重命令路径**（r1 / r2 / r4）并断言其重命令与产物 token 全绿；3359 的历史相对断言由 #3433 负责」。这是**缩减验收面**，必须在计划里显式记录（本表 + DL-9），不得静默执行。

## 现状核对（只读）

| # | 事实 | 位置（`origin/develop` @ `1c74a98e5`） | 判定 |
|---|------|------|------|
| 1 | `heavy()` 把第 2 个形参当锁目录转发给 `heavy-run.sh` | `scripts/verify-3359.sh:83-87`（`:86` 实参 `--dir "$dir"`） | **根因点** |
| 2 | 三个调用点都传 `"$REPO/frontend-mobile"` | `scripts/verify-3359.sh:96`（vitest）、`:134`（`npm run build:weapp`）、`:260`（7 个 cart 冒烟） | 每次重命令都把锁目录改成产品目录 |
| 3 | `--dir` 的语义是**锁目录**，`heavy-run.sh` 本地路径不做 chdir | `heavy-run.sh:8-12`（`--dir overrides it`，指 lock-dir）、`:19`（`DIR="${HEAVY_LOCK_DIR:-}"`）、`:29`；全文仅 `:16`（定位脚本目录）与 `:66`（远端转发 `$PWD`）两处 `cd` | 语义权威：cwd 必须在调用方子 shell 切 |
| 4 | 默认锁目录解析唯一 | `lock-dir.sh:36-52`：`OPENCODE_LOCK_DIR` → `HEAVY_LOCK_DIR` → `$HOME/.local/state/opencode/locks`；`env -u OPENCODE_LOCK_DIR -u HEAVY_LOCK_DIR bash ~/.config/opencode/scripts/lock-dir.sh` → `$HOME/.local/state/opencode/locks` | 修后锁回到 host 单槽 |
| 5 | 现场复现（Rev 1 已做，本轮不重复执行） | `heavy-run.sh --timeout 10 --dir "$PWD/tmp/lockdir-probe" -- sh -c 'echo CWD=$(pwd)'` → `CWD=<仓库根>`，且 `tmp/lockdir-probe/` 出现 `host.0.lock` / `host.seq` / `host.seq.lock` / `host.queue/` / `events.jsonl` | 根因成立：`--dir` 只决定锁文件落点 |
| 6 | **3359 的 r2/r3/r4 在基线已红**（本单未引入） | `git log -1 --format=%H -- frontend-mobile/src/pages/Cart.jsx` → `85b29616…`（#3373）<br>`git show 85b29616^:frontend-mobile/src/pages/Cart.jsx \| grep -c cart-item-remove` → `1`（⇒ `PRE_FIX_HAS_REMOVE_ANCHOR=1`，期望 0）<br>`grep -c '26×28' docs/spec/ui/ui.md` → `0`（⇒ r3 `doc missing: 26×28`）<br>`git diff --name-only 85b29616^ 85b29616 -- frontend-mobile/scripts/page-smoke` → 1 个文件（`cart-profile-scroll-3373.test.jsx`）⇒ `CART_UNCHANGED_FILES=7`，期望 6 | 计划输入真值漂移（`/work` 已在 comment #2 记录实测），归 **#3433** |
| 7 | #3433 承接 3359 runner 的 base-robust 化 | `gh issue view 3433` → `status:accepted`，标题「scripts/verify-3359.sh 的 r2/r3/r4 断言依赖历史切片，后续提交后恒红（base-robust 化）」 | 本单不夹带（DL-9） |
| 8 | 被 Rev 1 当作模板的 `verify-3361.sh` 有坑 | `scripts/verify-3361.sh:88-92`：`heavy() { # heavy <timeout> <dir> <cmd...>; local tmo="$1"; shift 2; … }`，调用点 `:103/:141/:279/:298` 仍传 `"$REPO/frontend-mobile"`（**被 `shift 2` 丢弃，不转发 `--dir`**） | 只能作为「不转发 `--dir`」的证据；**`shift 2` 与残留第二实参不可照抄**（M3） |
| 9 | 同类扫描（heavy 行上的 `--dir` 取值） | `git ls-files 'scripts/verify-*.sh'` = 378（含 `verify-lib.sh`）；heavy 行 `--dir` 取值：`$LOCK_DIR` 47、`$HEAVY_LOCK_DIR` 3、`$dir` 1（= 本单 `verify-3359.sh:86`），另有 2 行是 `verify-3299.sh` 的**注释** | 工作目录形态**只剩本单这一处**；其余为显式锁目录变量（DL-2）；守卫必须跳过注释行 |
| 10 | 3359 的 r1 仍全绿 | `docs/evidence/3359/R1-render-layout.txt` 首行 `# build=1.0.7c7de7bd4260 … # dirty=false`，末行 `RESULT: PASS`；`/work` 在 fix commit 上实测 `verify-3359.sh r1` → `RESULT: PASS`（`VITEST_EXIT=0`、`CART_REMOVE_TOP_RIGHT=1`、`CART_DAYS_BELOW_COVER=1` 均为期望值） | R2 断言 r1 仍成立（DL-9 之外的唯一整体绿 mode） |
| 11 | `verify-3359.sh` 的 r2 重命令与产物 token 本身是绿的 | comment #2 实测：`WEAPP_BUILD_EXIT=0`、`PRODUCT_REMOVE_ANCHOR=1`、`PRODUCT_DAYS_ANCHOR=1`、`PRODUCT_REMOVE_GLYPH=1`、`NATIVE_HTML_TAGS=0`、`FORBIDDEN_CLASS_ADDED=0`；唯一 FAIL 是 `PRE_FIX_HAS_REMOVE_ANCHOR` | R3 只断言这一层（M1） |
| 12 | 3359 r4 的重命令 token 本身是绿的 | comment #2 实测：`CART_REGRESSION_FILES=7`、`CART_REGRESSION_EXIT=0`、`CART_FLIPPED_DELETE_ASSERT=1`；唯一 FAIL 是 `CART_UNCHANGED_FILES`（7≠6） | R4 只断言这一层（M1） |
| 13 | runner 契约（必须 source 共享库） | `scripts/tests/test_verify_runners_use_lib.sh:44-72` 扫 `git ls-files 'scripts/verify-*.sh'`（`verify-lib.sh` 显式排除），未在白名单者必须 source `verify-lib.sh` | 新 runner 必须 `. scripts/verify-lib.sh` + `verify_lib_finish 3431` |
| 14 | 守卫与 runner 在基线不存在 | `git ls-tree -r --name-only origin/develop \| grep -E 'test_verify_heavy_lock_dir|verify-3431\\.sh'` 无输出；`docs/evidence/3431/` 目录也不存在 | 本单新增 2 个脚本 + 4 份产物 |
| 15 | 业务代码零改动 | `git diff --stat origin/develop -- frontend-mobile backend docs/spec` 为空 | 本单不动产品面（只改 runner 与测试） |

## 根因与修法（一句话）

`heavy-run.sh --dir` 是**锁目录**而非工作目录；`verify-3359.sh` 把 `$REPO/frontend-mobile` 当第二实参转发过去，于是 (a) host 单槽被按包分裂到产品目录、(b) 产品目录被写入 `host.*` / `events.jsonl` / `host.queue/`。修法 = 删掉 `heavy()` 的 `dir` 形参与 `--dir` 实参（锁目录交 `heavy-run.sh` → `lock-dir.sh` 解析），cwd 仍由调用方 `( cd frontend-mobile && … )` 保证；并新增一个**静态守卫测试**把这类「工作目录当锁目录」的写法永久钉死（同类缺陷已在 #3229 → #3359 复发过一次，本单不再只做单点修补）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 锁目录实参清除 + 函数体结构守卫 | `scripts/verify-3359.sh`、`scripts/tests/test_verify_heavy_lock_dir.sh` | `bash scripts/verify-3431.sh r1`（静态：`bash -n` + `grep`/`awk` + 守卫自测 + `lock-dir.sh`） | 干净 worktree；`OPENCODE_LOCK_DIR` / `HEAVY_LOCK_DIR` 未设置 | 宿主 shell（无 UI） | `verify-3359.sh` 内 `--dir` 字面 0 处、调用点无工作目录实参；`heavy()` 无 `dir` 变量、只取 `$1` 为 timeout、`shift` 不带参数（**拒绝 `shift 2`**）；守卫对全部 runner 报 0 违规，两个坏形态夹具各报 1 条（合计 2），两个合法形态夹具 0 条；`env -u` 下锁目录解析为 `$HOME/.local/state/opencode/locks` | `docs/evidence/3431/R1-script-static.txt` |
| R2 复跑 3359 r1（jsdom `render(` + `fireEvent`）+ 残留与锁位证据 | `scripts/verify-3431.sh`（内部调用 `scripts/verify-3359.sh r1`） | `bash scripts/verify-3431.sh r2` | 干净 worktree；`frontend-mobile/node_modules` 可用（worktree post-create 钩子） | 宿主 shell + jsdom（非真机） | 3359 r1 退出 0 且 `VITEST_EXIT=0`；`CART_REMOVE_TOP_RIGHT` / `CART_DAYS_BELOW_COVER` 仍为 1；`frontend-mobile/` 与仓库根无 `host.*` / `events.jsonl` / `host.queue`，`git status -uall` 也无该类未跟踪项；host 锁目录 `events.jsonl` 行数增长 | `docs/evidence/3431/R2-rerun-r1-residue.txt` |
| R3 复跑 3359 r2（weapp 构建重命令层）+ 残留与锁位证据 | `scripts/verify-3431.sh`（内部调用 `scripts/verify-3359.sh r2`） | `bash scripts/verify-3431.sh r3` | Node 22；`dist-weapp` 先删后建 | weapp 构建产物（静态探针，非真机） | `build:weapp` 退出 0；`cart-item-remove` 锚点唯一命中且 `×` 在窗口内；无原生 HTML 交互标签；重命令 token 无 FAIL；锁位与残留同 R2 | `docs/evidence/3431/R3-rerun-r2-weapp.txt` |
| R4 复跑 3359 r4（7 个既有 cart 冒烟） | `scripts/verify-3431.sh`（内部调用 `scripts/verify-3359.sh r4`） | `bash scripts/verify-3431.sh r4` | 同上 | 宿主 shell + jsdom | `r4` 退出 0；7 个既有 cart 冒烟全绿；重命令 token 无 FAIL；锁位与残留同 R2 | `docs/evidence/3431/R4-rerun-r4-regression.txt` |

> 3359 的**历史相对断言**（`PRE_FIX_HAS_REMOVE_ANCHOR`、doc `26×28`、`CART_UNCHANGED_FILES`）是 `historical_baseline`（当前实现/历史切片口径），**不进入本单矩阵**；本单矩阵只断言重命令与产物层的 `target_semantics`（锁落 host、产物锚点在、回归绿）。两者在同一矩阵内以 DL-9 明确划界。

## G0 Golden Acceptance

| 记录 | fixture（输入/seed） | entry（生产入口） | artifact | assertions | negative | provenance |
|---|---|---|---|---|---|---|
| G0-R1 | 真实仓库 runner 集合（`git ls-files 'scripts/verify-*.sh'` 剔除 `verify-lib.sh`）+ 四个内联夹具（坏形态 2 个、好形态 2 个）写在 `tmp/selftest-3431-heavydir/` | `bash scripts/verify-3431.sh r1` | `docs/evidence/3431/R1-script-static.txt` | `V3359_DIR_ARG=0`、`V3359_CALLSITE_DIR_ARG=0`、`V3359_HEAVY_NO_DIR_PARAM=1`、`V3359_HEAVY_TIMEOUT_ONLY=1`、`V3359_HEAVY_SHIFT1=1`、`V3359_BASH_N=0`、`GUARD_EXIT=0`、`GUARD_VIOLATIONS=0`、`GUARD_NEGATIVE=2`、`GUARD_POSITIVE=0`、`GUARD_SCOPE_NONEMPTY=1`、`HOST_LOCK_DIR_DEFAULT=1` | 守卫把 `--dir` 取值放宽到任意变量 → `GUARD_NEGATIVE` 不再是 2；调用点保留工作目录实参 → `V3359_CALLSITE_DIR_ARG` 非 0；`heavy()` 保留 `dir` 形参 → `V3359_HEAVY_NO_DIR_PARAM` 不再是 1；照抄 `verify-3361.sh` 的 `shift 2` → `V3359_HEAVY_SHIFT1` 不再是 1；脚本语法错误 → `V3359_BASH_N` 非 0 | `# build=` / `# commit=` / `# dirty=false` |
| G0-R2 | 干净 worktree + 可用 `frontend-mobile/node_modules`；跑前记录 host 锁目录 `events.jsonl` 行数 | `bash scripts/verify-3431.sh r2`（内含 `scripts/verify-3359.sh r1`） | `docs/evidence/3431/R2-rerun-r1-residue.txt` | `R3359_R1_EXIT=0`、`R3359_R1_VITEST_EXIT=0`、`R3359_R1_CART_REMOVE_TOP_RIGHT=1`、`R3359_R1_CART_DAYS_BELOW_COVER=1`、`RESIDUE_PRODUCT_FILES=0`、`RESIDUE_GIT_UNTRACKED=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 把 `--dir "$REPO/frontend-mobile"` 放回 → `RESIDUE_PRODUCT_FILES` 非 0 且 `RESIDUE_GIT_UNTRACKED` 非 0；锁跑到别处 → `HOST_LOCK_EVENTS_GROWTH` 不再是 1；3359 vitest 失败 → `R3359_R1_EXIT` 非 0 | 同上 |
| G0-R3 | 同上 + Node 22（Taro v4 在 Node 24 下报 `module is not defined`）；`dist-weapp` 先删后建 | `bash scripts/verify-3431.sh r3`（内含 `scripts/verify-3359.sh r2`） | `docs/evidence/3431/R3-rerun-r2-weapp.txt` | `R3359_R2_WEAPP_BUILD_EXIT=0`、`R3359_R2_PRODUCT_REMOVE_ANCHOR=1`、`R3359_R2_PRODUCT_DAYS_ANCHOR=1`、`R3359_R2_PRODUCT_REMOVE_GLYPH=1`、`R3359_R2_NATIVE_HTML_TAGS=0`、`R3359_R2_HEAVY_TOKENS_FAIL=0`、`RESIDUE_PRODUCT_FILES=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 构建失败 → `R3359_R2_WEAPP_BUILD_EXIT` 非 0；锚点丢失 → `R3359_R2_PRODUCT_REMOVE_ANCHOR` 不再是 1；产物里出现原生交互标签 → `R3359_R2_NATIVE_HTML_TAGS` 非 0；把 `--dir` 放回 → 重命令仍绿但 `RESIDUE_PRODUCT_FILES` 非 0（残留断言兜底） | 同上 |
| G0-R4 | 同上（`docs/spec/ui/ui.md` + 7 个既有 cart 冒烟文件逐字不变） | `bash scripts/verify-3431.sh r4`（内含 `scripts/verify-3359.sh r4`） | `docs/evidence/3431/R4-rerun-r4-regression.txt` | `R3359_R4_CART_REGRESSION_FILES=7`、`R3359_R4_CART_REGRESSION_EXIT=0`、`R3359_R4_HEAVY_TOKENS_FAIL=0`、`RESIDUE_PRODUCT_FILES=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 用例文件缺失 → `R3359_R4_CART_REGRESSION_FILES` 不再是 7；任一 cart 冒烟失败 → `R3359_R4_CART_REGRESSION_EXIT` 非 0；锁位错误 → `HOST_LOCK_EVENTS_GROWTH` 不再是 1 | 同上 |

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3431.sh r1 > docs/evidence/3431/R1-script-static.txt 2>&1` | `docs/evidence/3431/R1-script-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `V3359_DIR_ARG=0`、`V3359_CALLSITE_DIR_ARG=0`、`V3359_HEAVY_NO_DIR_PARAM=1`、`V3359_HEAVY_TIMEOUT_ONLY=1`、`V3359_HEAVY_SHIFT1=1`、`V3359_BASH_N=0`、`GUARD_EXIT=0`、`GUARD_VIOLATIONS=0`、`GUARD_NEGATIVE=2`、`GUARD_POSITIVE=0`、`GUARD_SCOPE_NONEMPTY=1`、`HOST_LOCK_DIR_DEFAULT=1` | 12 个 token 全为期望值 | 守卫放宽为恒绿 → `GUARD_NEGATIVE` 不再是 2 且 `GUARD_VIOLATIONS` 仍为 0（自证失效）；调用点保留工作目录实参 → `V3359_CALLSITE_DIR_ARG` 非 0；`heavy()` 保留 `dir` 形参 → `V3359_HEAVY_NO_DIR_PARAM` 不再是 1；`shift 2` 残留 → `V3359_HEAVY_SHIFT1` 不再是 1 | dev |
| R2 | `bash scripts/verify-3431.sh r2 > docs/evidence/3431/R2-rerun-r1-residue.txt 2>&1` | `docs/evidence/3431/R2-rerun-r1-residue.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R1_EXIT=0`、`R3359_R1_VITEST_EXIT=0`、`R3359_R1_CART_REMOVE_TOP_RIGHT=1`、`R3359_R1_CART_DAYS_BELOW_COVER=1`、`RESIDUE_PRODUCT_FILES=0`、`RESIDUE_GIT_UNTRACKED=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 7 个 token 全为期望值 | 残留锁文件被忽略（`find` 写错根目录）→ `RESIDUE_PRODUCT_FILES` 与 `RESIDUE_GIT_UNTRACKED` 无法同时为 0；锁目录回退到工作目录 → `HOST_LOCK_EVENTS_GROWTH` 不再是 1；3359 vitest 失败 → `R3359_R1_VITEST_EXIT` 非 0 | dev |
| R3 | `bash scripts/verify-3431.sh r3 > docs/evidence/3431/R3-rerun-r2-weapp.txt 2>&1` | `docs/evidence/3431/R3-rerun-r2-weapp.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R2_WEAPP_BUILD_EXIT=0`、`R3359_R2_PRODUCT_REMOVE_ANCHOR=1`、`R3359_R2_PRODUCT_DAYS_ANCHOR=1`、`R3359_R2_PRODUCT_REMOVE_GLYPH=1`、`R3359_R2_NATIVE_HTML_TAGS=0`、`R3359_R2_HEAVY_TOKENS_FAIL=0`、`RESIDUE_PRODUCT_FILES=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 8 个 token 全为期望值 | 产物探针不重建 `dist-weapp`（吃旧产物）→ `R3359_R2_PRODUCT_REMOVE_ANCHOR` 无法证明本次构建；构建失败被吞 → `R3359_R2_WEAPP_BUILD_EXIT` 非 0；把 3359 聚合退出码当期望（Rev 1 写法）→ 基线恒红，`RESIDUE_PRODUCT_FILES` 无法单独证明锁位 | dev |
| R4 | `bash scripts/verify-3431.sh r4 > docs/evidence/3431/R4-rerun-r4-regression.txt 2>&1` | `docs/evidence/3431/R4-rerun-r4-regression.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R4_CART_REGRESSION_FILES=7`、`R3359_R4_CART_REGRESSION_EXIT=0`、`R3359_R4_HEAVY_TOKENS_FAIL=0`、`RESIDUE_PRODUCT_FILES=0`、`HOST_LOCK_EVENTS_GROWTH=1` | 5 个 token 全为期望值 | 只跑 r3（docs）不跑 r4 → `R3359_R4_CART_REGRESSION_*` 缺失（`MISS:`）；cart 冒烟失败 → `R3359_R4_CART_REGRESSION_EXIT` 非 0；用例文件缺失 → `R3359_R4_CART_REGRESSION_FILES` 不再是 7 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| docs/evidence/3431/R1-script-static.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3431/R2-rerun-r1-residue.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3431/R3-rerun-r2-weapp.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |
| docs/evidence/3431/R4-rerun-r4-regression.txt | # build=1.0.<fix> # commit=<fix> # dirty=false |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

- 四份产物首行由 `verify_lib_provenance 3431` 打印，必须与 `docs/evidence/3431/evidence.json` 的 `build` / `commit` 一致（`dirty=false` 只允许在 fix 提交后重跑得到）。
- `docs/evidence/3359/*` 历史产物 **不重写**：本单只在 `docs/evidence/3431/` 下留复跑证据。

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 锁目录语义（唯一权威） | 宿主 `heavy-run.sh:8-12,19,29`；`heavy-lock.sh:69-70,85,111`；`lock-dir.sh:36-52` | `--dir` = 锁目录；缺省走 `lock-dir.sh`；`HEAVY_LOCK_DIR` / `OPENCODE_LOCK_DIR` 由 `heavy-run.sh:19` 自行读取，调用方无需透传（现状 #3/#4） |
| 缺陷面 | `scripts/verify-3359.sh:83-87`（`heavy()`）、`:96` / `:134` / `:260`（三处调用点，实参 `"$REPO/frontend-mobile"`） | 唯一工作目录形态（现状 #9） |
| 3359 各 mode 现状 | `scripts/verify-3359.sh` 的 `run_r2` / `run_r3` / `run_r4`；comment #2 实测 | r1 绿；r2/r3/r4 只在他单历史相对断言上红（现状 #6/#10/#11/#12） |
| 修法先例 | `scripts/verify-3361.sh:88-92`（不转发 `--dir`，但 `shift 2` + 残留第二实参**不可照抄**）、`scripts/verify-3299.sh:65-74`（cwd 在子 shell 切） | 现状 #8 |
| runner 契约 | `scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`）、`scripts/tests/test_verify_runners_use_lib.sh:44-72` | 新 runner 必须 source 共享库并用 `verify_lib_finish 3431` 收尾（现状 #13） |
| token 契约 | `scripts/contract-tokens.sh:15-32`（token 形态 `[A-Z][A-Z0-9_]*=<整数>`）、`mode_verify`（292-360：缺 token → `MISS:`，取值不一致 → `VALUE_MISMATCH:`，首行不匹配 → `PROVENANCE_MISSING:`，聚合/分端混用 → `INCONSISTENT_GRANULARITY:`） | token 值一律整数；同一 token 在**同一产物**内只允许出现一次取值 |
| 3359 既有数值（只读对照） | `docs/evidence/3359/{R1,R2,R3,R4}*.txt` | 只作对照，不重写（DL-4） |

**开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**

1. `git show origin/develop:scripts/verify-3359.sh | grep -c -- '--dir'` = 1（`heavy()` 内那一行）；
2. `git show origin/develop:scripts/verify-3359.sh | grep -c '"\$REPO/frontend-mobile"'` = 3（三处调用点）；
3. `git show origin/develop:scripts/verify-3359.sh | grep -c 'heavy() { # heavy <timeout> <dir> <cmd...>'` = 1；
4. `git ls-files 'scripts/verify-*.sh' | wc -l` ≥ 378（本单新增 runner 后会变成 379）；
5. `test ! -f scripts/tests/test_verify_heavy_lock_dir.sh` 且 `test ! -f scripts/verify-3431.sh`；
6. `env -u OPENCODE_LOCK_DIR -u HEAVY_LOCK_DIR bash ~/.config/opencode/scripts/lock-dir.sh` 输出 `$HOME/.local/state/opencode/locks`；
7. `find frontend-mobile -maxdepth 1 \( -name 'host.*' -o -name 'events.jsonl' -o -name 'host.queue' \)` 无输出（开工前无存量残留）；
8. `grep -c '26×28' docs/spec/ui/ui.md` = 0 **且** `git log -1 --format=%H -- frontend-mobile/src/pages/Cart.jsx` 不是 3359 的 fix commit（= #3433 尚未落地）。若第 8 条在开工时已反转（#3433 先合入）→ 不变更计划：R3/R4 断言的是重命令 token，与 3359 聚合退出码无关，仍成立。

**损坏输入拒绝规则（负例设计依据）**

1. 守卫的 `--dir` 取值白名单只允许「锁目录变量」形态：`$LOCK_DIR` / `$HEAVY_LOCK_DIR` / `$OPENCODE_LOCK_DIR` 及其 `${VAR:-默认}` 变体；出现 `$REPO` / `$PWD` / `$dir` / 字面路径一律 `VIOLATION`，退出码非 0——禁止「先告警后放行」。
2. 守卫必须自证可证伪：坏形态夹具**必须**被报（2 条），好形态夹具**必须不**被报（0 条）；任一不成立 → `SELFTEST` 红。
3. 只扫描 heavy 调用行（含 `HEAVY_RUN` / `heavy-run.sh` / `heavy-lock.sh`）的 `--dir`，并跳过首个非空白字符为 `#` 的注释行（`scripts/verify-3299.sh:66-67` 的说明行就是这条边界）；其它工具的 `--dir`（`contract-tokens.sh --verify --dir`、`verify-lib.sh` 透传）不得被误报。
4. 残留判定按**路径**而非 `git status` 全量：`find` 指明 `frontend-mobile` 与仓库根，`git status --porcelain -uall` 只 grep `frontend-mobile/(host\.|events\.jsonl)` 前缀，避免把本单自己产出的 `docs/evidence/3431/*` 未跟踪文件误判为残留。
5. 锁位证据用**增量**而非存在性：跑前记录 host 锁目录 `events.jsonl` 行数，跑后必须增长；「文件存在」在本机恒真，不能作为证据。
6. 3359 的复跑必须走它自己的入口（`scripts/verify-3359.sh r1|r2|r4`），不得在 3431 的 runner 里重写 3359 的断言——复跑的意义是证明「同一条重命令在修复后仍绿」；同理**禁止**在 `verify-3431.sh` 里复制 3359 的 `heavy()`（那样根本没测到被修的那份代码）。
7. 3359 的聚合退出码非 0 **不得**被当作本单失败，也不得被吞掉不记录：`verify-3431.sh` 必须打印 `R3359_R2_EXIT_RAW` / `R3359_R4_EXIT_RAW`（非合同 token，仅可读性），并在产物里保留 3359 原始 `FAIL:` 行，同时用 `*_HEAVY_TOKENS_FAIL=0` 明确划界（DL-9）。

**工具盲区（登记）**

1. 静态守卫只看 shell 文本，看不到运行时拼接（如 `--dir "$(echo /x)"`）；本单只登记该盲区，不追求完全覆盖，运行时残留断言（R2/R3/R4）作为第二道防线。
2. 静态守卫也不检查「调用点还传着一个被丢弃的第二实参」这种**无害但误导**的形态（`scripts/verify-3361.sh` 现状）；本单只保证 `verify-3359.sh` 不再传（`V3359_CALLSITE_DIR_ARG=0`），全仓收敛另立单。
3. 本机若显式设置 `OPENCODE_LOCK_DIR` / `HEAVY_LOCK_DIR`，锁目录会跟随环境变量；`HOST_LOCK_EVENTS_GROWTH` 用 `lock-dir.sh` 的同优先解析，故两种情况都成立；`HOST_LOCK_DIR_DEFAULT` 用 `env -u` 固定默认解析。
4. `verify-3359.sh r2` 会删并重建 `frontend-mobile/dist-weapp`（gitignore），不影响 git 状态；但会占用一次 weapp 构建（Node 22）。
5. `/work` 首轮生成产物时，`verify_lib_finish` 会按计划合同对账**全部** R 行；先跑的产物末行可能为 `RESULT: FAIL`，必须按 DL-8 的生成顺序复跑至全绿。

## Bug Reflection Matrix

| # | 现象 | 根因（本单认定） | 为什么此前没被发现 | 本单防线 | 防线失效方式 | 归属 |
|---|------|------------------|--------------------|----------|--------------|------|
| B1 | 重命令并发时不互斥（另一节点用默认锁目录） | 把工作目录当锁目录，host 单槽按包分裂 | `heavy-run.sh` 调用成功、退出码 0，互斥只是「变弱」不报错 | 现状 #3/#5；`HOST_LOCK_EVENTS_GROWTH` 证明锁落 host 目录 | 若把锁目录透传回工作目录 → 该 token 不再是 1 | #3431 |
| B2 | 产品目录里出现 `host.0.lock` / `events.jsonl` / `host.queue` | `--dir` 指向 `frontend-mobile` | 运行输出刷屏，锁文件静默落盘 | `RESIDUE_PRODUCT_FILES` + `RESIDUE_GIT_UNTRACKED` 双断言 | 若 `find` 根目录写错 → 恒 0（R2/R3/R4 三处交叉） | #3431 |
| B3 | provenance 不报警 | `verify_lib_dirty` 只看 tracked 修改，未跟踪残留不算 dirty | 设计如此（证据产物本身是未跟踪文件） | 残留用路径断言而非 dirty 断言 | 若依赖 `dirty` → 永远看不到 | #3431 |
| B4 | 同类缺陷第二次复发 | #3229 只改了自己那份 runner，没有跨 runner 扫描 | 计划未包含「同类扫描」，单点修完即收口 | 新增静态守卫测试（R1） | 守卫无自动调用点（同 `test_verify_runners_use_lib.sh` 现状）→ 需人工/计划内步骤执行 | #3431 |
| B5 | 修好写法但下次又抄错 | `heavy()` 的 `# heavy <timeout> <dir> <cmd...>` 注释把错语义写进了签名 | 注释与实现一致地错 | B4 的守卫按**取值**判定，不看注释；R1 另加函数体结构断言（`V3359_HEAVY_*`） | 若守卫改成按注释判定 → 无效 | #3431 |
| B6 | 照抄「先例」把命令吃了一半 | `scripts/verify-3361.sh:88-92` 的 `shift 2` 依赖调用点仍传第二实参；删了实参却留着 `shift 2` 会吞掉命令首个 token | 两处写法「看起来都正确」 | `V3359_HEAVY_SHIFT1=1`（禁止 `shift 2`） | 若把 `shift 2` 判为合规 → 复跑时 vitest 参数错位、token 全 `MISS:` | #3431 |
| B7 | 计划拿他单历史断言当本单期望 → 计划恒红 | Rev 1 直接引用 3359 的聚合退出码，而 3359 用「fix commit 的第一父提交」切片，后续提交（#3373/#3361）改写后必然红 | 写计划时未复核他单 runner 的**历史依赖**（只核对了它的证据行首末行） | Rev 2 只断言重命令/产物层 token（`*_HEAVY_TOKENS_FAIL=0`），并把历史相对断言划归 #3433（DL-9） | 若再有人把 `R3359_R2_EXIT=0` 写回合同 → 基线恒红（本轮教训） | #3431 / #3433 |
| B8 | 证据留在他单目录里，归属混乱 | 复跑产物写回 `docs/evidence/3359/` 会改写他单历史 | 无成文约定 | DL-4：新产物落 `docs/evidence/3431/`，不覆盖 3359 | 若写回 3359 → 3359 的证据 commit 与实际不符 | #3431 |
| B9 | 误报导致守卫被关掉 | 其它工具也用 `--dir`（`contract-tokens.sh --verify --dir`），且 `verify-3299.sh` 的**注释**里含 `--dir` | 无边界说明 | 只扫 heavy 调用行 + 跳注释行 + 好形态夹具 0 违规 | 若扫描范围放大到全文 → 误报 `verify-lib.sh` / `verify-3299.sh:66` | #3431 |

## Decision Lock

| # | 决定 | 责任人 | 锁定条件 / 未锁定时的处理 |
|---|---|---|---|
| DL-1 | `heavy()` **完全删除** `--dir` 透传（不保留「显式 `HEAVY_LOCK_DIR` 才透传」分支）：`heavy-run.sh:19` 已自行读取 `HEAVY_LOCK_DIR`，再由 `lock-dir.sh` 兜底 `OPENCODE_LOCK_DIR`，调用方透传纯属冗余 | architect | 已锁定；理由是「唯一解析点」优于「双写」。若 `/work` 发现 `heavy-run.sh` 的 env 读取被改坏 → `plan_gap` 回退，不自行加分支 |
| DL-2 | 不改动其余 heavy 行上的 `--dir "$LOCK_DIR"`（47 处）/ `"$HEAVY_LOCK_DIR"`（3 处）及 legacy `/tmp/opencode/locks` 默认值：Issue body 的同类扫描已把该形态排除在本单之外 | architect | 已锁定；守卫**放行**锁目录变量形态，只禁工作目录/产品目录形态。若要统一 legacy 默认值 → 另立扫尾单（不在本单夹带） |
| DL-3 | 新增 `scripts/tests/test_verify_heavy_lock_dir.sh` 作为静态守卫，并把它接进 `scripts/verify-3431.sh r1`（这是它当前唯一的调用点） | architect | 已锁定；守卫自身必须有红绿自证（`GUARD_NEGATIVE=2` / `GUARD_POSITIVE=0`），否则 R1 判红 |
| DL-4 | 证据放 `docs/evidence/3431/`，**不覆盖** `docs/evidence/3359/*` | architect | 已锁定（现状 #10） |
| DL-5 | 保持 3359 的业务 token / 数值 / 合同一字不改（只改 `heavy()` 与三处调用点） | architect | 已锁定；改动 3359 的断言或数值 → 视为验收工具规则变更（另立 Issue），本单判红 |
| DL-6 | `WARN:CHECK_UNKNOWN_TAG status:accepted` / `size:M` / `needMore` 登记 | architect | 不改 `prompts/checks/index.tsv` |
| DL-7 | 不改宿主 `heavy-run.sh` / `heavy-lock.sh` / `lock-dir.sh`（host-local，不入本仓） | architect | 已锁定（Out of Scope） |
| DL-8 | 产物生成顺序：先 r1 → r2 → r4（末行可能 `RESULT: FAIL`，属对账集合未齐）→ r3（weapp，**唯一一次**构建）→ 再复跑 r1 → r2 → r4；四份产物末行必须全为 `RESULT: PASS` | dev | 已锁定；顺序不对会多花一次 weapp 构建，不得以此为由跳过 |
| DL-9 | **3359 的历史相对断言划出本单范围**：`PRE_FIX_HAS_REMOVE_ANCHOR`（依赖 `git log -1 -- Cart.jsx` 反推 fix commit 的第一父提交）、doc `26×28`（#3361 已删）、`CART_UNCHANGED_FILES`（依赖 fix commit 的 diff）属 `historical_baseline`，由 **#3433** 做 base-robust 化；本单只断言重命令与产物层的 `target_semantics`（锁落 host、锚点在、回归绿）。3359 的聚合退出码只打印 `R3359_R2_EXIT_RAW` / `R3359_R4_EXIT_RAW`，不参与合同 | architect | 已锁定；把 `R3359_R2_EXIT=0` 之类的聚合退出码写回合同 → 基线恒红，本单判红。若 /work 发现 #3433 已合入（基线复核 #8 反转）→ 断言不变，仍成立 |
| DL-10 | `3359 r3`（纯 `docs/spec/ui/ui.md` grep，**无 heavy 调用**）不再复跑 | architect | 已锁定；理由：对本单（锁目录）零信息量，且其 `26×28` 断言已由 #3361 删除（DL-9）。若有人把它加回 R4 → 需同时把该断言归 #3433，不得以「多跑一个 mode」代替锁位证据 |
| DL-11 | `heavy()` 函数体结构断言用 `V3359_HEAVY_NO_DIR_PARAM` / `V3359_HEAVY_TIMEOUT_ONLY` / `V3359_HEAVY_SHIFT1` 三个 token，**不看注释文本** | architect | 已锁定；若实现把注释与函数体写在一起导致 `awk` 块提取困难 → 允许改为等价正则，但 token 名称与期望值不变 |

## Out of Scope

- 其余 runner 的 `--dir "$LOCK_DIR"` / `--dir "$HEAVY_LOCK_DIR"` 形态、29 个 `/tmp/opencode/locks` legacy 默认值，以及「调用点仍传被丢弃的第二实参」的存量（如 `scripts/verify-3361.sh:103`）（DL-2、工具盲区 #2）。
- **3359 的历史相对断言与 runner base-robust 化**（`PRE_FIX_HAS_REMOVE_ANCHOR` / doc `26×28` / `CART_UNCHANGED_FILES` / `FIX_COMMIT` 反推）→ **#3433**（`status:accepted`）；本单不修改、不重跑其 r3。
- 宿主脚本 `heavy-run.sh` / `heavy-lock.sh` / `lock-dir.sh`（host-local，不属本仓，DL-7）。
- 业务代码：`frontend-mobile/**`、`backend/**`、`docs/spec/**` 零改动（现状 #15）；本单不重跑 3359 的业务验收，只复跑其重命令路径。
- 不重写 `docs/evidence/3359/*` 历史产物（DL-4）。
- 真机 / 预生产回执：本单无用户面变化，不涉及（无 UI 行为改动）。
- 不做「守卫接入 pre-ready / Makefile」（无自动调用点，与 `test_verify_runners_use_lib.sh` 现状一致；接入属另立单）。

### Workload

- Size: M
- Basis: 3 个改动文件（修 1 个 runner + 新增 1 个 runner + 新增 1 个守卫测试）+ 4 条证据行（含 1 次 weapp 构建、3 次 3359 复跑 mode、1 次复跑收敛）+ 无 migration、无外部依赖、无业务代码；Rev 2 相较 Rev 1 减少 1 个复跑 mode（r3），增加 2 个静态 token
- Confidence: high

### Files（变更文件清单）

- `scripts/verify-3359.sh`
- `scripts/verify-3431.sh`
- `scripts/tests/test_verify_heavy_lock_dir.sh`
- `docs/evidence/3431/plan.md`
- `docs/evidence/3431/R1-script-static.txt`
- `docs/evidence/3431/R2-rerun-r1-residue.txt`
- `docs/evidence/3431/R3-rerun-r2-weapp.txt`
- `docs/evidence/3431/R4-rerun-r4-regression.txt`
- `docs/evidence/3431/evidence.json`
- `docs/evidence/3431/pre-ready-3431.json`

## 实施顺序（`/work` 照此执行）

**步骤 0：把本计划落到合同唯一源**

```bash
bash scripts/plan-source.sh --issue 3431 --fresh   # 生成 docs/evidence/3431/plan.md（合同唯一源）
```

`verify_lib_finish 3431` 默认读 `docs/evidence/3431/plan.md`；`plan.md` 未落盘就对账 → `ERROR: contract plan not readable`。

**步骤 1：修 `scripts/verify-3359.sh`（数据面 ≠ 业务面）**

1. 头注释「约定（#3046）」末条改写为：「重命令经 `heavy-run.sh` 走 host 锁，锁只包单条命令；**锁目录由 `heavy-run.sh` → `lock-dir.sh` 解析，禁止把工作目录（或任何仓库路径）作为锁目录传入**」（正文不得出现 `--dir` 字面，见 R1 的 `V3359_DIR_ARG`）。
2. `heavy()` 改为两形参、`shift` 不带参数（**不要照抄 `scripts/verify-3361.sh:88-92` 的 `shift 2`**，现状 #8）：

```bash
# heavy <timeout> <cmd...> — 单条重命令过 host 锁；锁目录由 heavy-run.sh/lock-dir.sh 解析，
# cwd 由调用方子 shell 切换。
heavy() {
  local tmo="$1"
  shift
  bash "$HEAVY_RUN" --timeout "$tmo" -- "$@"
}
```

3. 三处调用点删掉第二个实参（`"$REPO/frontend-mobile"`），`cd frontend-mobile &&` 保持不变：

```bash
out="$(cd frontend-mobile && heavy 1800 \
  node_modules/.bin/vitest run --config vitest.config.js \
  scripts/page-smoke/cart-item-layout-3359.test.jsx --reporter=verbose 2>&1)"
# :134
build_out="$(cd frontend-mobile && heavy 1800 npm run build:weapp 2>&1)"
# :260
out="$(cd frontend-mobile && heavy 1800 \
  node_modules/.bin/vitest run --config vitest.config.js \
  "${files[@]#frontend-mobile/}" --reporter=verbose 2>&1)"
```

4. 其余断言（`want` / `tok` / token 集合 / `FIX_COMMIT` 反推 / 对账段）**一字不改**（DL-5；历史切片问题归 #3433）。

**步骤 2：新增守卫测试 `scripts/tests/test_verify_heavy_lock_dir.sh`**

要求（实现可自定，但必须满足断言）：

- 扫描范围：`git ls-files 'scripts/verify-*.sh'`，剔除 `scripts/verify-lib.sh`；
- 只判定「heavy 调用行」上的 `--dir`：行内出现 `HEAVY_RUN` / `heavy-run.sh` / `heavy-lock.sh`，且跳过首个非空白字符为 `#` 的注释行；
- 取值白名单：`$LOCK_DIR`、`$HEAVY_LOCK_DIR`、`$OPENCODE_LOCK_DIR` 及 `"…"` 包裹与 `${VAR:-…}` 变体；其余一律 `VIOLATION:HEAVY_DIR_NOT_LOCK:<file>:<line>`；
- 夹具（写在 `tmp/selftest-3431-heavydir/`）：坏形态 2 个（`--dir "$REPO/frontend-mobile"`、`--dir "$dir"`）必须各报 1 条；好形态 2 个（`--dir "$LOCK_DIR"`、完全不带 `--dir`）必须 0 条；
- 输出 token（整数）：`RUNNERS_SCANNED`、`HEAVY_DIR_VIOLATIONS`、`NEGATIVE_FLAGGED`、`POSITIVE_FLAGGED`、`SELFTEST_EXIT`；违规或自证失败 → `exit 1`；
- 不 source `verify-lib.sh`（它不是 evidence runner，与 `scripts/tests/test_verify_runners_use_lib.sh` 同类）。

**步骤 3：新增 `scripts/verify-3431.sh`（evidence runner，4 个 mode）**

- 头部：`set -uo pipefail`（**不加 `-e`**：3359 的已知红 mode 必须能被解析而不是中断）；`MODE` 只接受 `r1|r2|r3|r4`（`all` → `exit 2`，同 3359）；`REPO="$(git rev-parse --show-toplevel)"`；`. "$REPO/scripts/verify-lib.sh"`；`V3359="$REPO/scripts/verify-3359.sh"`；`FAILED=0` + `want` / `emit` 辅助（照抄 3359:60-71）。本脚本**不自己跑重命令**（否则测不到被修的那份 `heavy()`）。
- 公共辅助：
  - `lockdir_of()` → `bash "$HOME/.config/opencode/scripts/lock-dir.sh"`；
  - `events_lines()` → `wc -l < "$(lockdir_of)/events.jsonl" 2>/dev/null`（不存在记 0）；
  - `run_3359 <mode>` → `out="$(bash "$V3359" "$mode" 2>&1)"`，**捕获 rc 不中断**，把整段输出落到临时文件供解析；
  - `tok <name>` → 从该输出取最后一个 `NAME=<整数>`；
  - `heavy_fail_rows <regex>` → `grep -cE "^FAIL:($regex)"`（`^FAIL:` 是 3359 `fail()` 的固定前缀）；
  - `residue_files` → `find "$REPO" -maxdepth 1` 与 `find "$REPO/frontend-mobile" -maxdepth 1` 中命中 `host.*` / `events.jsonl` / `host.queue` 的条目数；
  - `residue_untracked` → `git status --porcelain -uall | grep -cE '(^| )frontend-mobile/(host\.|events\.jsonl)'`；
  - `lock_growth <before> <after>` → `after > before ? 1 : 0`。
- `r1`（静态）：
  - `V3359_BASH_N` = `bash -n "$V3359"` 退出码；
  - `V3359_DIR_ARG` = `grep -c -- '--dir' "$V3359"`；
  - `V3359_CALLSITE_DIR_ARG` = `grep -cE 'heavy [0-9]+ "\$(REPO|PWD)/' "$V3359"`；
  - 用 `awk '/^heavy\(\) *\{/{f=1} f{print} f&&/^\}/{exit}'` 提取函数体，得 `V3359_HEAVY_NO_DIR_PARAM`（函数体无 `dir=` 赋值 → 1）、`V3359_HEAVY_TIMEOUT_ONLY`（函数体含 `local tmo="\$1"` → 1）、`V3359_HEAVY_SHIFT1`（函数体含不带参数的 `shift` 且不含 `shift 2` → 1）；
  - 跑守卫：`GUARD_EXIT`（退出码）、`GUARD_VIOLATIONS`（`HEAVY_DIR_VIOLATIONS`）、`GUARD_NEGATIVE`（`NEGATIVE_FLAGGED`，期望 2）、`GUARD_POSITIVE`（`POSITIVE_FLAGGED`，期望 0）、`GUARD_SCOPE_NONEMPTY`（`RUNNERS_SCANNED > 0` → 1）；
  - `HOST_LOCK_DIR_DEFAULT` = `env -u OPENCODE_LOCK_DIR -u HEAVY_LOCK_DIR bash "$HOME/.config/opencode/scripts/lock-dir.sh"` 等于 `$HOME/.local/state/opencode/locks` → 1。
- `r2`：记录锁目录 `events.jsonl` 行数 → `run_3359 r1` → emit `R3359_R1_EXIT`（rc）、`R3359_R1_VITEST_EXIT`（`VITEST_EXIT`）、`R3359_R1_CART_REMOVE_TOP_RIGHT`、`R3359_R1_CART_DAYS_BELOW_COVER` → 算 `RESIDUE_PRODUCT_FILES` / `RESIDUE_GIT_UNTRACKED` / `HOST_LOCK_EVENTS_GROWTH`。
- `r3`：记录行数 → `run_3359 r2` → 打印 `R3359_R2_EXIT_RAW=<rc>`（非合同 token）→ emit `R3359_R2_WEAPP_BUILD_EXIT`、`R3359_R2_PRODUCT_REMOVE_ANCHOR`、`R3359_R2_PRODUCT_DAYS_ANCHOR`、`R3359_R2_PRODUCT_REMOVE_GLYPH`、`R3359_R2_NATIVE_HTML_TAGS`、`R3359_R2_HEAVY_TOKENS_FAIL`（= `^FAIL:(WEAPP_BUILD_EXIT|PRODUCT_ANCHOR_FILES|PRODUCT_REMOVE_ANCHOR|PRODUCT_DAYS_ANCHOR|PRODUCT_REMOVE_GLYPH|NATIVE_HTML_TAGS)` 的条数，期望 0）→ 算残留与锁位。
- `r4`：记录行数 → `run_3359 r4` → 打印 `R3359_R4_EXIT_RAW=<rc>` → emit `R3359_R4_CART_REGRESSION_FILES`、`R3359_R4_CART_REGRESSION_EXIT`、`R3359_R4_HEAVY_TOKENS_FAIL`（= `^FAIL:(CART_REGRESSION_FILES|CART_REGRESSION_EXIT)` 的条数，期望 0）→ 算残留与锁位。
- 收尾：每 mode 首行 `verify_lib_provenance 3431`，末行由 `verify_lib_finish 3431` 输出；`FAILED` 非 0 或对账失败 → `RESULT: FAIL`。
- 产物里必须保留 3359 的原始 `FAIL:` 行与 `RESULT: FAIL`（可读性 + 归属证据），由 `*_HEAVY_TOKENS_FAIL=0` 划界（DL-9）。

**步骤 4：生成证据（顺序见 DL-8）**

1. `bash scripts/verify-3431.sh r1 > docs/evidence/3431/R1-script-static.txt 2>&1`
2. `bash scripts/verify-3431.sh r2 > docs/evidence/3431/R2-rerun-r1-residue.txt 2>&1`
3. `bash scripts/verify-3431.sh r4 > docs/evidence/3431/R4-rerun-r4-regression.txt 2>&1`
4. `bash scripts/verify-3431.sh r3 > docs/evidence/3431/R3-rerun-r2-weapp.txt 2>&1`（唯一一次 weapp 构建）
5. 复跑 1–3 三条（此时四份产物齐全，末行全为 `RESULT: PASS`）
6. 写 `docs/evidence/3431/evidence.json`（`schema_version: 1`、`issue: 3431`、`dirty: false`、四行 `pass: true`），跑 `pre-ready-check.sh` 产出 `docs/evidence/3431/pre-ready-3431.json`

**步骤 5：终检**

- `grep -n -- '--dir' scripts/verify-3359.sh` 无输出；
- `bash scripts/tests/test_verify_heavy_lock_dir.sh` 退出 0（`HEAVY_DIR_VIOLATIONS=0`、`NEGATIVE_FLAGGED=2`、`POSITIVE_FLAGGED=0`）；
- `bash scripts/tests/test_verify_runners_use_lib.sh` 仍 `RESULT: PASS`（新 runner 已被它覆盖扫描）；
- `find frontend-mobile -maxdepth 1 \( -name 'host.*' -o -name 'events.jsonl' -o -name 'host.queue' \)` 无输出，`git status --porcelain -uall | grep -E 'frontend-mobile/(host\.|events\.jsonl)'` 为空。

*Model: DeepSeek V4.1 Flash 1017*


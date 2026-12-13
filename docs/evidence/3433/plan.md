## Accepted Plan (Rev 1)

Issue: #3433 — [Bug] scripts/verify-3359.sh 的 r2/r3/r4 断言依赖历史切片，后续提交后恒红（base-robust 化）
Checks-Index: v1

> - selector：`bash ~/.config/opencode/scripts/select-checks.sh --tags "status:todo,bug,size:M" --files "scripts/verify-3359.sh,scripts/verify-3433.sh,docs/evidence/3433/plan.md" --list`
>   → `light-heavy` / `verification-matrix` / `plan-completeness` / `frontend-diag` / `contract-check`（已读 5 个）。
> - `WARN:CHECK_UNKNOWN_TAG status:todo` / `WARN:CHECK_UNKNOWN_TAG size:M`：这两个是 GitHub 流程标签，不在 `prompts/checks/index.tsv`，不映射任何检查模块；在此显式登记，不静默忽略（DL-9）。
> - `WARN:CHECK_CAP dropped=...`：被截断模块本单不读取。`frontend-diag` / `contract-check` 虽被 selector 返回，本单**无前端产品改动、无 API/模型/枚举/迁移改动**（只改 evidence runner 与其证据），故只按内联最小步骤核对：`frontend-diag` 的意图（先看日志/复现再定位）落为「Input Truth 现状核对 + 复现命令」；`contract-check` 落为「3359 业务 token 与数值一字不改」（DL-5）。
> - light 边界：本单分析只用 `gh issue view`、`git show/log/diff/rev-parse`、`grep/sed/awk`、`select-checks.sh`、`contract-tokens.sh --checklist`；**未**跑 `go build/test`、`npm build/test`、`make`、`pre-ready-check.sh`、`verify-3359.sh` 任何 mode；**未**建 worktree；**未**改代码。重命令与证据由 `/work` 在 heavy 侧生成。
> - 基线：`origin/develop` @ `1c74a98e5`（行号与事实以此为准）。

## 现状核对（只读，本轮实测）

| # | 事实 | 命令与输出 | 判定 |
|---|------|------------|------|
| 1 | 失败点全是 runner 自己的「历史切片」断言 | 现状：`r2` → `FAIL:PRE_FIX_HAS_REMOVE_ANCHOR expected=0 actual=1`；`r3` → `FAIL:doc missing: 26×28`（`DOCS_EXIT=1`）；`r4` → `FAIL:CART_UNCHANGED_FILES expected=6 actual=7` | 根因成立（与 #3431 Investigation Packet 的实测一致） |
| 2 | `FIX_COMMIT` 由 `git log -1 -- <path>` 反推 | `scripts/verify-3359.sh:67`：`FIX_COMMIT="$(git log -1 --format=%H -- "$CART_SRC")"` | **根因点** |
| 3 | 反推结果已被 `#3373` 挪走 | `git log -1 --format=%H -- frontend-mobile/src/pages/Cart.jsx` → `85b29616bc48bcb139cfea9e4131675131546368`（`fix(mobile): 购物车/我的滚动容器补显式可滚动契约 (#3373)`） | 修前形态被替换 |
| 4 | 该提交的第一父提交**已含**新锚点 | `git show 85b29616^:frontend-mobile/src/pages/Cart.jsx \| grep -c cart-item-remove` → `1` | ⇒ `PRE_FIX_HAS_REMOVE_ANCHOR` 恒 1（期望 0） |
| 5 | 该提交的 smoke 目录 diff 不含 7 个 cart 用例中的任何一个 | `git diff --name-only 85b29616^ 85b29616 -- frontend-mobile/scripts/page-smoke` → `cart-profile-scroll-3373.test.jsx`（不在 7 个里） | ⇒ `CART_UNCHANGED_FILES` 恒 7（期望 6） |
| 6 | 3359 的真实 fix commit 仍在历史中且可解析 | `git rev-parse 7c7de7bd4` → `7c7de7bd42604b5671b7385c416715eaeb2696a8`；`git show -s --format=%s` → `feat(cart): rent-days stepper under cover, single-item delete as top-right x (#3359)`；`FIX_PARENT` = `ab7828c5b2e5d63921cf7cb8b39c6b313d2d5746` | pin 目标确定 |
| 7 | pin 后 r2/r4 的两条历史断言全部转绿 | `git show 7c7de7bd4^:frontend-mobile/src/pages/Cart.jsx \| grep -c cart-item-remove` → `0`；`git diff --name-only 7c7de7bd4^ 7c7de7bd4 -- frontend-mobile/scripts/page-smoke` → `cart-item-layout-3359.test.jsx` + `cart-item-nav-2963.test.jsx`（7 个里恰好命中 `cart-item-nav-2963`）⇒ `CART_UNCHANGED_FILES=6` | 修法可行（算术已证） |
| 8 | r3 的 `26×28` 已被 `#3361` 改口径 | `grep -c '26×28' docs/spec/ui/ui.md` → `0`；`grep -c '22×28' docs/spec/ui/ui.md` → `1`（`:1212`「左/右热区各 `22×28`」，与 `Cart.jsx:584,606` 的 `width: 22, height: 28` 一致） | r3 需对齐**当前**规格 |
| 9 | r3 其余断言全部仍然成立（改 `22×28` 即可转绿） | 逐条 `grep -cF`：`封面图正下方`=1、`右上角`=7、`` `×` ``=2、`32×32`=3、`border-box`=4、`（#3359`=1、`H5 与 weapp 同源`=6、`删除确认文案与副作用不变`=1、`确定要删除该乐器吗？`=1；旧句 `每个乐器项右侧有删除按钮`=0 | 无需改动其他断言 |
| 10 | 3359 的 token 集合与历史绿值可作对照基准 | `contract-tokens.sh --plan docs/evidence/3359/plan.md --issue 3359 --checklist` → 4 行 30 个 token；`docs/evidence/3359/{R2,R4,R3}.txt` 首行 `# commit=7c7de7bd4260…`，`VERIFY_HIT=30`，末行 `RESULT: PASS` | DL-5 的「一字不改」基线 |
| 11 | `want` 调用总数 = 30 | `grep -cE '^[[:space:]]+want [A-Z]' scripts/verify-3359.sh` → `30`（r1 13 + r2 8 + r3 5 + r4 4） | 可作静态「token 集合未增减」守卫 |
| 12 | runner 契约 | `scripts/tests/test_verify_runners_use_lib.sh:61-72` 扫 `git ls-files 'scripts/verify-*.sh'`，未加白名单者必须 source `scripts/verify-lib.sh`；`scripts/verify-lib.sh` 提供 `verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish` | 新 runner 必须 source 共享库并以 `verify_lib_finish 3433` 收尾 |
| 13 | `contract-tokens.sh --verify` 只校验「本行产物含期望 token 且取值一致」，不判多余 token | `scripts/contract-tokens.sh:316-357`（`PROVENANCE_MISSING` / `MISS` / `VALUE_MISMATCH`），无 EXTRA 判定 | 新增 token 只进 3433 的合同，不污染 3359 的合同 |
| 14 | 3359 的 fix 与后续提交都不在本单改动面 | `git diff --stat origin/develop -- frontend-mobile docs/spec backend` 为空（本单零产品改动） | 无业务回归面 |
| 15 | 同文件并行改动面（#3431） | `gh issue view 3431` → `status:accepted,needMore`；其 Rev 1 计划只改 `verify-3359.sh` 的 `heavy()`（`:83-87`）与三处调用点（`:96` / `:134` / `:260`），**不碰** `:67` 与 r3/r4 断言块 | 冲突面隔离见 DL-6 |

## 根因与修法（一句话）

`scripts/verify-3359.sh` 用 `git log -1 --format=%H -- frontend-mobile/src/pages/Cart.jsx` **反推**自己 3359 的 fix commit，再用「该提交的第一父提交」做修前形态断言；任何后续改动 `Cart.jsx` 的提交（这里是 `#3373` / `85b29616`）都会把这对引用挪走，于是 `r2` 的 `PRE_FIX_HAS_REMOVE_ANCHOR` 与 `r4` 的 `CART_UNCHANGED_FILES` 在**未回归的产品上**恒红；`r3` 另有一条指向已被 `#3361` 删除的文字（`26×28`）。修法 = 把 3359 的 fix commit **显式 pin 成不可变常量**（禁止再用历史反推）+ r3 断言对齐当前规格口径（`22×28`）+ 新增一个 evidence runner 把「修后四行全绿」与「历史切片写法必红」同时钉成机器可判定证据。

## 变更点（逐文件，含验证方式）

**B1 `scripts/verify-3359.sh:63-73`（fix commit pin，替换反推）**

- 删除 `FIX_COMMIT="$(git log -1 --format=%H -- "$CART_SRC")"`，改为显式 pin + 校验：

```bash
# 3359 的 fix commit 是**不可变历史对象**，必须显式记录（#3433）。
# 禁止再用 `git log -1 --format=%H -- "$CART_SRC"` 反推：后续任何改动该文件的提交
# 都会把 fix/parent 这对引用挪走，使 r2（PRE_FIX_HAS_REMOVE_ANCHOR）与
# r4（CART_UNCHANGED_FILES）在未回归的产品上恒红（#3373 实测）。
FIX_COMMIT_PIN="7c7de7bd42604b5671b7385c416715eaeb2696a8"
FIX_COMMIT="${FIX_COMMIT:-$FIX_COMMIT_PIN}"
git rev-parse --verify "${FIX_COMMIT}^{commit}" >/dev/null 2>&1 \
  || { echo "ERROR: fix commit not resolvable: $FIX_COMMIT" >&2; exit 2; }
git show -s --format=%s "$FIX_COMMIT" | grep -qF '(#3359)' \
  || { echo "ERROR: fix commit is not the #3359 fix: $FIX_COMMIT" >&2; exit 2; }
FIX_PARENT="$(git rev-parse "${FIX_COMMIT}^")" || { echo "ERROR: fix commit has no parent: $FIX_COMMIT" >&2; exit 2; }
```

- 头注释「约定（#3046）」末条补一句：修前形态取自**显式 pin 的 3359 fix commit**及其第一父提交，禁止用当前文件或历史反推（`#3433`）。
- `r2` / `r4` 的断言与 token **一字不改**（`PRE_FIX_HAS_REMOVE_ANCHOR` / `CART_UNCHANGED_FILES` 语义与期望值不变，只是引用点从「历史反推」换成「显式 pin」）。
- 验证：R1（静态：pin 存在、无历史反推、token 数 30 未变）+ R3（`PRE_FIX_HAS_REMOVE_ANCHOR=0`）+ R5（`CART_UNCHANGED_FILES=6`）。

**B2 `scripts/verify-3359.sh:196-233`（r3 规格口径对齐）**

- `has '26×28'` → `has '22×28'`（`docs/spec/ui/ui.md:1212` 现口径，与 `Cart.jsx:584,606` 的 `width: 22, height: 28` 一致；`26×28` 是 3359 当时的写法，已被 `#3361` 改为给 3 位数天数让出 34px 值区）。
- r3 其余 `has` 断言（`封面图正下方` / `右上角` / `` `×` `` / `32×32` / `border-box` / `（#3359` / `H5 与 weapp 同源` / `删除确认文案与副作用不变` / `确定要删除该乐器吗？` / 旧句已消失）与 5 个 token 全部不动。
- 验证：R4（`DOCS_EXIT=0`、`UI_CART_DAYS_UNDER_COVER=1`、`UI_CART_DELETE_BEHAVIOR_KEPT=1`）。

**B3 新增 `scripts/verify-3433.sh`（evidence runner，6 个 mode）**

- 头部：`set -uo pipefail`；`MODE` 只接受 `r1|r2|r3|r4|r5|r6`（`all` → `exit 2`，同 3359 的约定）；`REPO="$(git rev-parse --show-toplevel)"`；`. "$REPO/scripts/verify-lib.sh"`；`PLAN="$REPO/docs/evidence/3433/plan.md"`；`V3359="$REPO/scripts/verify-3359.sh"`；`PIN_SHA="7c7de7bd42604b5671b7385c416715eaeb2696a8"`；`CART_SRC="frontend-mobile/src/pages/Cart.jsx"`；`SMOKE_DIR="frontend-mobile/scripts/page-smoke"`；`CART_SMOKE_FILES=(7 个，与 3359 r4 的 `files` 数组逐字一致)`；`FAILED=0` + `want` / `emit` 辅助（照抄 `verify-3359.sh:56-71` 的 `want` 语义）；`WORK="$(mktemp -d "$WORK_BASE/verify-3433-XXXXXX")"` + `trap 'rm -rf "$WORK"' EXIT`。
- `static_scan <script>`（**唯一静态判定**，供 r1 与 r6 共用）：输出 `VIOLATION:...` 行，判定 5 条 ——
  1. `git log -1 --format=%H --` 出现在脚本中 → `VIOLATION:HIST_DERIVE`；
  2. 缺少 `FIX_COMMIT_PIN="7c7de7bd4260…"` 字面 → `VIOLATION:FIX_PIN_MISSING`；
  3. 仍断言 `has '26×28'` → `VIOLATION:LEGACY_SPEC_ANCHOR`；
  4. 缺少 `has '22×28'` → `VIOLATION:SPEC_ANCHOR_MISSING`；
  5. `grep -cE '^[[:space:]]+want [A-Z]'` ≠ 30 → `VIOLATION:WANT_COUNT`。
- `r1`（静态）：`bash -n "$V3359"` → `V3359_BASH_N`；`static_scan "$V3359"` 的行数 → `STATIC_VIOLATIONS`；`V3359_HIST_DERIVE` / `V3359_FIX_PIN` / `V3359_FIX_SUBJECT_3359`（`git show -s --format=%s "$PIN_SHA"` 含 `(#3359)`）/ `V3359_WANT_COUNT` / `V3359_LEGACY_SPEC_ANCHOR` / `V3359_SPEC_ANCHOR_ALIGNED`（`22×28` 同时出现在脚本与 `docs/spec/ui/ui.md`）。
- `r2` → 跑 `bash "$V3359" r1`：捕获退出码与输出，把 `VITEST_EXIT` / `CART_DAYS_BELOW_COVER` / `CART_REMOVE_TOP_RIGHT` / `CART_REMOVE_HIT_32` 以 `R3359_` 前缀重发（前缀避免与 3359 合同 token 同名重复）。
- `r3` → 跑 `bash "$V3359" r2`：`R3359_R2_EXIT`、`R3359_WEAPP_BUILD_EXIT`、`R3359_PRODUCT_REMOVE_ANCHOR`、`R3359_PRE_FIX_HAS_REMOVE_ANCHOR`、`R3359_NATIVE_HTML_TAGS`。
- `r4` → 跑 `bash "$V3359" r3`：`R3359_R3_EXIT`、`R3359_DOCS_EXIT`、`R3359_UI_CART_DAYS_UNDER_COVER`、`R3359_UI_CART_DELETE_BEHAVIOR_KEPT`。
- `r5` → 跑 `bash "$V3359" r4`：`R3359_R4_EXIT`、`R3359_CART_UNCHANGED_FILES`、`R3359_CART_REGRESSION_FILES`、`R3359_CART_REGRESSION_EXIT`。
- `r6`（负例 / 红绿对照，**不跑重命令**）：
  - pinned 切片：`PINNED_PRE_FIX_ANCHOR`（`git show "$PIN_SHA^:$CART_SRC" | grep -c cart-item-remove`）、`PINNED_UNCHANGED_FILES`（`7 −` 命中 7 个 cart 用例的条数，算法与 3359 r4 的 `changed` 循环逐字一致）；
  - 历史切片：`LEGACY="$(git log -1 --format=%H -- "$CART_SRC")"`；`LEGACY_FIX_COMMIT_DIFFERS`（`!= PIN_SHA`）、`LEGACY_PRE_FIX_ANCHOR`、`LEGACY_UNCHANGED_FILES`、`LEGACY_R2_RED`（`LEGACY_PRE_FIX_ANCHOR=1` ⇒ 3359 r2 的 `want PRE_FIX_HAS_REMOVE_ANCHOR 0` 必红）、`LEGACY_R4_RED`（`LEGACY_UNCHANGED_FILES != 6` ⇒ 3359 r4 的 `want CART_UNCHANGED_FILES 6` 必红）；
  - 守卫可证伪：把 pin 行 sed 成历史反推写法写入 `$WORK/verify-3359-legacy.sh`，对它跑 `static_scan`，违规数 > 0 → `LEGACY_GUARD_RED=1`（守卫不是恒绿）。
- 收尾：每 mode 首行 `verify_lib_provenance 3433`，末行 `verify_lib_finish 3433`；`FAILED` 非 0 或对账失败 → `RESULT: FAIL`。
- 产物内另打印内层 transcript（只保留 `[A-Z][A-Z0-9_]*=` / `fix_commit=` / `FAIL:` / `MISS:` / `VALUE_MISMATCH:` / `RESULT:` 行），便于审计复算，但不越过 `verify_lib_emit` 的形态校验。
- 验证：R1–R6 各自产物。

**B4 证据产物**：`docs/evidence/3433/{plan.md,R1-script-static.txt,R2-rerun-3359-r1.txt,R3-rerun-3359-r2-weapp.txt,R4-rerun-3359-r3-docs.txt,R5-rerun-3359-r4-cart.txt,R6-negative-legacy.txt,evidence.json,pre-ready-3433.json}`（`/work` 在 fix commit 之后生成并提交）。

## Verification Matrix

| 变更点 | 文件/组件 | 入口/路由 | 触发状态 | 目标平台 | 期望结果 | 证据（命令/日志/截图） |
|--------|-----------|-----------|----------|----------|----------|------------------------|
| R1 静态形状守卫：3359 的 fix commit 为显式 pin、脚本内无历史反推、r3 已对齐 `22×28` 且不再含 `26×28`、`want` 调用数仍 30（token 集合未增减）、`bash -n` 通过 | `scripts/verify-3359.sh`、`scripts/verify-3433.sh` | `bash scripts/verify-3433.sh r1` | 干净 worktree，`origin/develop` 基线 | 宿主 shell（无 UI） | `V3359_BASH_N=0`、`V3359_HIST_DERIVE=0`、`V3359_FIX_PIN=1`、`V3359_FIX_SUBJECT_3359=1`、`V3359_WANT_COUNT=30`、`V3359_LEGACY_SPEC_ANCHOR=0`、`V3359_SPEC_ANCHOR_ALIGNED=1`、`STATIC_VIOLATIONS=0` | `docs/evidence/3433/R1-script-static.txt` |
| R2 复跑 3359 r1（jsdom 真实 `render(` + `fireEvent`）：渲染证据不因 pin 改动而漂移 | `scripts/verify-3359.sh`、3359 的渲染用例 cart-item-layout-3359（只读复用，不改） | `bash scripts/verify-3433.sh r2` | Node 22；顾客 token + `cart_user-1` 单条夹具（沿用 3359 夹具） | H5/weapp 共用 `.jsx`（jsdom） | `R3359_R1_EXIT=0`、`R3359_VITEST_EXIT=0`、`R3359_CART_DAYS_BELOW_COVER=1`、`R3359_CART_REMOVE_TOP_RIGHT=1`、`R3359_CART_REMOVE_HIT_32=32` | `docs/evidence/3433/R2-rerun-3359-r1.txt` |
| R3 复跑 3359 r2（weapp 产物探针）：删除 `dist-weapp` 后重建，修前形态断言（`PRE_FIX_HAS_REMOVE_ANCHOR`）由 1 转 0 | `scripts/verify-3359.sh`、Cart.jsx 的 weapp 编译产物（只读复用，不改） | `bash scripts/verify-3433.sh r3` | Node 22；`rm -rf dist-weapp` 后 `npm run build:weapp`，经 host 锁 | weapp 构建产物（静态探针） | `R3359_R2_EXIT=0`、`R3359_WEAPP_BUILD_EXIT=0`、`R3359_PRODUCT_REMOVE_ANCHOR=1`、`R3359_PRE_FIX_HAS_REMOVE_ANCHOR=0`、`R3359_NATIVE_HTML_TAGS=0` | `docs/evidence/3433/R3-rerun-3359-r2-weapp.txt` |
| R4 复跑 3359 r3（规格口径）：`26×28` 换成当前 `22×28` 后文档口径断言全绿 | `scripts/verify-3359.sh`、docs/spec/ui/ui.md（只读复用，不改） | `bash scripts/verify-3433.sh r4` | 修后文档 §2.7 | 文档（`evidence_type: static`） | `R3359_R3_EXIT=0`、`R3359_DOCS_EXIT=0`、`R3359_UI_CART_DAYS_UNDER_COVER=1`、`R3359_UI_CART_DELETE_BEHAVIOR_KEPT=1` | `docs/evidence/3433/R4-rerun-3359-r3-docs.txt` |
| R5 复跑 3359 r4（7 个 cart 冒烟回归）：`CART_UNCHANGED_FILES` 由 7 转 6，回归用例仍全绿 | `scripts/verify-3359.sh`、page-smoke 下 7 个 cart 用例（只读复用，不改） | `bash scripts/verify-3433.sh r5` | Node 22；同一 vitest 配置 | H5（jsdom） | `R3359_R4_EXIT=0`、`R3359_CART_UNCHANGED_FILES=6`、`R3359_CART_REGRESSION_FILES=7`、`R3359_CART_REGRESSION_EXIT=0` | `docs/evidence/3433/R5-rerun-3359-r4-cart.txt` |
| R6 负例（红绿对照）：pinned 切片两条历史断言为绿；历史反推切片同一对断言必红；把 pin 改回反推写法后静态守卫必报违规 | `scripts/verify-3433.sh` | `bash scripts/verify-3433.sh r6` | 干净 worktree；不需要重命令 | 宿主 shell（无 UI） | `PINNED_PRE_FIX_ANCHOR=0`、`PINNED_UNCHANGED_FILES=6`、`LEGACY_FIX_COMMIT_DIFFERS=1`、`LEGACY_PRE_FIX_ANCHOR=1`、`LEGACY_UNCHANGED_FILES=7`、`LEGACY_R2_RED=1`、`LEGACY_R4_RED=1`、`LEGACY_GUARD_RED=1` | `docs/evidence/3433/R6-negative-legacy.txt` |

## G0 Golden Acceptance

| 变更点 | fixture（精确输入/seed） | entry（生产入口） | artifact（仓库可见路径） | assertions | negative（必须失败的反例） |
|--------|--------------------------|-------------------|--------------------------|------------|---------------------------|
| R1 | 真实 `scripts/verify-3359.sh`（fix commit pin 版）+ `docs/spec/ui/ui.md:1212` 当前口径 | `bash scripts/verify-3433.sh r1` | `docs/evidence/3433/R1-script-static.txt` | `bash -n` 退出 0；脚本内 `git log -1 --format=%H --` 命中 0；`FIX_COMMIT_PIN="7c7de7bd42604b5671b7385c416715eaeb2696a8"` 字面命中 1；pin 提交 subject 含 `(#3359)`；`want` 调用数 = 30；`22×28` 在脚本与 `ui.md` 均命中；`26×28` 在脚本命中 0 | 把 pin 改回 `git log -1 --format=%H -- "$CART_SRC"` → `V3359_HIST_DERIVE`/`FIX_PIN` 非期望且 `STATIC_VIOLATIONS` 非 0；把 r3 改回 `has '26×28'` → `V3359_LEGACY_SPEC_ANCHOR=1` 且 `STATIC_VIOLATIONS` 非 0；删掉一个 `want` 行 → `V3359_WANT_COUNT` ≠ 30 |
| R2 | `scripts/verify-3359.sh r1` 自带夹具（`customerToken()` + `seedCart([fixtures.cartItem])`，`rent_qty=30`、`stock_status=available`） | `bash scripts/verify-3433.sh r2` | `docs/evidence/3433/R2-rerun-3359-r1.txt` | 内层 `RESULT: PASS` 且退出 0；`VITEST_EXIT=0`；`CART_DAYS_BELOW_COVER=1`、`CART_REMOVE_TOP_RIGHT=1`、`CART_REMOVE_HIT_32=32` | 把步进器放回首行 → `CART_DAYS_BELOW_COVER` 变 0；把 `×` 放回封面下 → `CART_REMOVE_TOP_RIGHT` 变 0；vitest 失败 → `VITEST_EXIT` 非 0 |
| R3 | `Cart.jsx` @ 修后源码 + `rm -rf frontend-mobile/dist-weapp` 后重建产物 | `bash scripts/verify-3433.sh r3` | `docs/evidence/3433/R3-rerun-3359-r2-weapp.txt` | 内层退出 0；`WEAPP_BUILD_EXIT=0`；`PRODUCT_REMOVE_ANCHOR=1`；`PRE_FIX_HAS_REMOVE_ANCHOR=0`；`NATIVE_HTML_TAGS=0` | 把 `FIX_COMMIT` 换回 `85b29616`（历史反推结果）→ `PRE_FIX_HAS_REMOVE_ANCHOR` 变 1（r2 判红）；构建失败 → `WEAPP_BUILD_EXIT` 非 0；锚点丢失 → `PRODUCT_REMOVE_ANCHOR` 变 0 |
| R4 | 修后 `docs/spec/ui/ui.md` §2.7（`:1211-1217`） | `bash scripts/verify-3433.sh r4` | `docs/evidence/3433/R4-rerun-3359-r3-docs.txt` | 内层退出 0；`DOCS_EXIT=0`；`UI_CART_DAYS_UNDER_COVER=1`；`UI_CART_DELETE_BEHAVIOR_KEPT=1` | 把 r3 改回 `has '26×28'` → `DOCS_EXIT` 非 0；删掉「封面图正下方」→ `UI_CART_DAYS_UNDER_COVER` 变 0；删掉确认文案声明 → `UI_CART_DELETE_BEHAVIOR_KEPT` 变 0 |
| R5 | 修后 7 个 cart 冒烟文件（6 个逐字未改 + `cart-item-nav-2963.test.jsx` 仅改删除选择器） | `bash scripts/verify-3433.sh r5` | `docs/evidence/3433/R5-rerun-3359-r4-cart.txt` | 内层退出 0；`CART_REGRESSION_FILES=7`；`CART_REGRESSION_EXIT=0`；`CART_UNCHANGED_FILES=6` | 把 `FIX_COMMIT` 换回 `85b29616` → `CART_UNCHANGED_FILES` 变 7（r4 判红）；任一 cart 用例失败 → `CART_REGRESSION_EXIT` 非 0；删掉用例文件 → `CART_REGRESSION_FILES` < 7 |
| R6 | 同一仓库的两组切片：pinned `7c7de7bd4^..7c7de7bd4` 与 `git log -1 -- Cart.jsx`（当前 `85b29616`）的 `X^..X`；另加一份 sed 改回历史反推的脚本副本 `tmp/…/verify-3359-legacy.sh` | `bash scripts/verify-3433.sh r6` | `docs/evidence/3433/R6-negative-legacy.txt` | pinned 侧 `PINNED_PRE_FIX_ANCHOR=0`、`PINNED_UNCHANGED_FILES=6`；legacy 侧 `LEGACY_FIX_COMMIT_DIFFERS=1`、`LEGACY_PRE_FIX_ANCHOR=1`、`LEGACY_UNCHANGED_FILES=7`、`LEGACY_R2_RED=1`、`LEGACY_R4_RED=1`；守卫对脚本副本报违规 → `LEGACY_GUARD_RED=1` | 若 pinned 与 legacy 结果相同（负例不成立）→ `LEGACY_R2_RED` / `LEGACY_R4_RED` 变 0；若静态守卫改成恒绿（不判 HIST_DERIVE）→ `LEGACY_GUARD_RED=0`；若把 legacy 直接写成 pin → `LEGACY_FIX_COMMIT_DIFFERS=0` |

### Assertions（G0 通用口径）

- **provenance**：每份产物首行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false`（由 `verify_lib_provenance 3433` 打印）；`dirty=true` 视为证据无效（必须在 fix commit 之后、干净树上重跑），内层 `verify-3359.sh` 打印的 provenance 行只作参照，不替代首行。
- **对账**：token 唯一来源是本计划 `### Evidence Contract`；runner 由 `verify_lib_finish 3433` 调 `scripts/contract-tokens.sh --verify`，任一 `MISS` / `VALUE_MISMATCH` / `PROVENANCE_MISSING` → 末行必须 `RESULT: FAIL`。
- **归属**：静态形状只由 R1 承担；四个 3359 mode 各自由独立行承担（不复用同一份证据）；红绿对照只由 R6 承担。
- **negative（全局）**：产物出现 `FULL_SUITE_EXIT=`、`FULL_GATE_NEW_FAILURES=`、`PANIC_COUNT=` 或含无 `-run` 的 `go test` 行 → pre-ready P20 判红（本单不跑全量套件；全量由 Gate-Board #2450 承担）。

## Evidence Contract

| 行 ID | 命令 | 产物（仓库可见路径） | 断言（机器可判定） | 期望值 | 负例 | 责任人 |
|-------|------|----------------------|--------------------|--------|------|--------|
| R1 | `bash scripts/verify-3433.sh r1 > docs/evidence/3433/R1-script-static.txt` | `docs/evidence/3433/R1-script-static.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `V3359_BASH_N=0`、`V3359_HIST_DERIVE=0`、`V3359_FIX_PIN=1`、`V3359_FIX_SUBJECT_3359=1`、`V3359_WANT_COUNT=30`、`V3359_LEGACY_SPEC_ANCHOR=0`、`V3359_SPEC_ANCHOR_ALIGNED=1`、`STATIC_VIOLATIONS=0` | 8 个 token 全为期望值 | 把 pin 改回 `git log -1 --format=%H -- "$CART_SRC"` → `V3359_HIST_DERIVE=1`、`V3359_FIX_PIN=0`、`STATIC_VIOLATIONS` 大于 0；把 r3 改回 `has '26×28'` → `V3359_LEGACY_SPEC_ANCHOR=1` 且 `STATIC_VIOLATIONS` 大于 0；删掉一个 `want` 行 → `V3359_WANT_COUNT` 不等于 30；pin 指向非 3359 提交 → `V3359_FIX_SUBJECT_3359=0` | dev |
| R2 | `bash scripts/verify-3433.sh r2 > docs/evidence/3433/R2-rerun-3359-r1.txt` | `docs/evidence/3433/R2-rerun-3359-r1.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R1_EXIT=0`、`R3359_VITEST_EXIT=0`、`R3359_CART_DAYS_BELOW_COVER=1`、`R3359_CART_REMOVE_TOP_RIGHT=1`、`R3359_CART_REMOVE_HIT_32=32` | 5 个 token 全为期望值 | 内层 3359 r1 失败 → `R3359_R1_EXIT` 非 0 且 `R3359_VITEST_EXIT` 非 0；步进器回到首行 → `R3359_CART_DAYS_BELOW_COVER` 变 0；`×` 放回封面下 → `R3359_CART_REMOVE_TOP_RIGHT` 变 0；尺寸不是 32 → `R3359_CART_REMOVE_HIT_32` 失配 | dev |
| R3 | `bash scripts/verify-3433.sh r3 > docs/evidence/3433/R3-rerun-3359-r2-weapp.txt` | `docs/evidence/3433/R3-rerun-3359-r2-weapp.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R2_EXIT=0`、`R3359_WEAPP_BUILD_EXIT=0`、`R3359_PRODUCT_REMOVE_ANCHOR=1`、`R3359_PRE_FIX_HAS_REMOVE_ANCHOR=0`、`R3359_NATIVE_HTML_TAGS=0` | 5 个 token 全为期望值 | 内层取历史反推的 fix commit（`85b29616`）→ `R3359_PRE_FIX_HAS_REMOVE_ANCHOR` 变 1 且 `R3359_R2_EXIT` 非 0；`build:weapp` 失败 → `R3359_WEAPP_BUILD_EXIT` 非 0；锚点未进产物 → `R3359_PRODUCT_REMOVE_ANCHOR` 变 0；产物出现原生交互标签 → `R3359_NATIVE_HTML_TAGS` 大于 0 | dev |
| R4 | `bash scripts/verify-3433.sh r4 > docs/evidence/3433/R4-rerun-3359-r3-docs.txt` | `docs/evidence/3433/R4-rerun-3359-r3-docs.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R3_EXIT=0`、`R3359_DOCS_EXIT=0`、`R3359_UI_CART_DAYS_UNDER_COVER=1`、`R3359_UI_CART_DELETE_BEHAVIOR_KEPT=1` | 4 个 token 全为期望值 | r3 仍断言 `26×28`（当前规格已无此文字）→ `R3359_DOCS_EXIT` 非 0 且 `R3359_R3_EXIT` 非 0；规格删掉「封面图正下方」→ `R3359_UI_CART_DAYS_UNDER_COVER` 变 0；删掉确认文案声明 → `R3359_UI_CART_DELETE_BEHAVIOR_KEPT` 变 0 | dev |
| R5 | `bash scripts/verify-3433.sh r5 > docs/evidence/3433/R5-rerun-3359-r4-cart.txt` | `docs/evidence/3433/R5-rerun-3359-r4-cart.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `R3359_R4_EXIT=0`、`R3359_CART_UNCHANGED_FILES=6`、`R3359_CART_REGRESSION_FILES=7`、`R3359_CART_REGRESSION_EXIT=0` | 4 个 token 全为期望值 | 内层取历史反推的 fix commit → `R3359_CART_UNCHANGED_FILES` 变 7 且 `R3359_R4_EXIT` 非 0；任一 cart 用例失败 → `R3359_CART_REGRESSION_EXIT` 非 0；删掉某个用例文件 → `R3359_CART_REGRESSION_FILES` 小于 7 | dev |
| R6 | `bash scripts/verify-3433.sh r6 > docs/evidence/3433/R6-negative-legacy.txt` | `docs/evidence/3433/R6-negative-legacy.txt` | exit 0；首行 provenance；末行 `RESULT: PASS`；含 `PINNED_PRE_FIX_ANCHOR=0`、`PINNED_UNCHANGED_FILES=6`、`LEGACY_FIX_COMMIT_DIFFERS=1`、`LEGACY_PRE_FIX_ANCHOR=1`、`LEGACY_UNCHANGED_FILES=7`、`LEGACY_R2_RED=1`、`LEGACY_R4_RED=1`、`LEGACY_GUARD_RED=1` | 8 个 token 全为期望值 | 负例写成 pinned 的复制（不做 legacy 切片）→ `LEGACY_FIX_COMMIT_DIFFERS=0`、`LEGACY_R2_RED=0`、`LEGACY_R4_RED=0`；静态守卫退化为恒绿（不判 HIST_DERIVE）→ `LEGACY_GUARD_RED=0`；把 `FIX_COMMIT_PIN` 改成 legacy 结果 → `PINNED_PRE_FIX_ANCHOR` 变 1、`PINNED_UNCHANGED_FILES` 变 7 | dev |

## Artifact Provenance

| artifact | first_line |
|----------|------------|
| `docs/evidence/3433/R1-script-static.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/R2-rerun-3359-r1.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/R3-rerun-3359-r2-weapp.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/R4-rerun-3359-r3-docs.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/R5-rerun-3359-r4-cart.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/R6-negative-legacy.txt` | `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=false` |
| `docs/evidence/3433/pre-ready-3433.json` | gate JSON（`provenance.build` / `provenance.commit` / `provenance.dirty`） |

evidence.json build schema: ^1\.0\.[0-9a-f]{7,40}$

## Evidence Types

| 行 | evidence_type | 说明 |
|---|---|---|
| R1 | static | 脚本形状静态断言（`bash -n` + `grep` 计数），非 UI 行 |
| R2 | render | 内层 3359 r1 是 jsdom `render(` + `fireEvent`；本行只搬运其 token，不新增渲染断言 |
| R3 | static | weapp 构建产物锚点探针（非 `render(`），沿用 3359 计划 D6 的架构师豁免（本计划 DL-8 复述） |
| R4 | static | 文档口径静态断言，非 UI 行 |
| R5 | render | 内层 3359 r4 是 7 个 jsdom 渲染用例回归 |
| R6 | static | 红绿对照的历史切片算术断言，非 UI 行 |

## Input Truth & Tool Preflight

**Source of truth**

| 输入 | 位置 | 本轮只读核对 |
|---|---|---|
| 3359 的 fix commit（唯一权威） | `git rev-parse 7c7de7bd4` → `7c7de7bd42604b5671b7385c416715eaeb2696a8`；subject 含 `(#3359)`；`^` → `ab7828c5b2e5d63921cf7cb8b39c6b313d2d5746` | 已核（现状表 #6） |
| 修前形态断言的语义 | `scripts/verify-3359.sh:184-190`（r2 的 `PRE_FIX_HAS_REMOVE_ANCHOR`）、`:267-275`（r4 的 `CART_UNCHANGED_FILES`） | 已核；两者都只依赖 `FIX_PARENT` / `FIX_COMMIT` 这对引用 |
| 规格口径（唯一权威） | `docs/spec/ui/ui.md:1211-1217`（`22×28` / `32×32` / `22`+`28` 与 `Cart.jsx:584,606` 一致） | 已核（现状表 #8/#9） |
| 3359 合同 token 集合 | `contract-tokens.sh --plan docs/evidence/3359/plan.md --issue 3359 --checklist` → 30 个 token；`docs/evidence/3359/*.txt` 的 `VERIFY_HIT=30` | 已核（现状表 #10/#11） |
| runner 契约 | `scripts/verify-lib.sh`（`verify_lib_provenance` / `verify_lib_emit` / `verify_lib_finish`）、`scripts/tests/test_verify_runners_use_lib.sh` | 已核（现状表 #12） |

**开工基线复核（任一不符 → `PRECONDITION_FAIL`，回 Architect，不得自行改计划）**

1. `git rev-parse --verify '7c7de7bd42604b5671b7385c416715eaeb2696a8^{commit}'` 成功，且 `git show -s --format=%s 7c7de7bd4260…` 含 `(#3359)`；
2. `git show 7c7de7bd4260…^:frontend-mobile/src/pages/Cart.jsx | grep -c 'cart-item-remove'` = 0；
3. `git diff --name-only 7c7de7bd4260…^ 7c7de7bd4260… -- frontend-mobile/scripts/page-smoke | grep -c 'cart-item-nav-2963.test.jsx'` = 1；
4. `grep -cF 'has 26×28' scripts/verify-3359.sh` = 1 且 `grep -cF '26×28' docs/spec/ui/ui.md` = 0（即缺陷确实存在，等待本单修）；
5. `grep -cE '^[[:space:]]+want [A-Z]' scripts/verify-3359.sh` = 30；
6. `test ! -d docs/evidence/3433` 且 `test ! -f scripts/verify-3433.sh`（本单新增目录与 runner）；
7. `git status --porcelain -uall` 中不存在 `frontend-mobile/host.*` / `events.jsonl`（开工前无 #3431 类残留）。

**损坏输入拒绝规则（负例设计的依据）**

1. pin 的 commit 必须能解析且 subject 含 `(#3359)`，否则 `exit 2`（禁止把任意提交当 3359 的修前基线）。
2. `FIX_COMMIT` 若被环境变量覆盖成其它提交，同样因 subject 校验失败而 `exit 2` —— 「把 fix commit 指回历史切片」不再可能静默发生。
3. r3 的 `has` 锚点必须同时存在于脚本与 `docs/spec/ui/ui.md`；只改一侧 → R1 的 `V3359_SPEC_ANCHOR_ALIGNED` 判红。
4. `want` 调用数必须恰为 30；3359 的业务 token 被增/删/改名 → R1 判红（防止「顺手改断言让红灯变绿」）。
5. R6 的负例必须双侧成立：pinned 侧两条断言为绿、legacy 侧同一对断言必红；任一侧不成立 → `LEGACY_R2_RED` / `LEGACY_R4_RED` 变 0 判红。

**工具盲区（登记）**

1. R6 不执行「历史反推版脚本」的重命令（否则要再跑一次 weapp 构建与两次 vitest）；它用**同一组算术**（`grep -c` 与 `git diff --name-only` 计数）证明那两条 `want` 在 legacy 切片下必然失配，并用 sed 变体证明静态守卫不是恒绿。这条边界由 DL-3 固定。
2. 静态守卫只看 shell 文本，看不到运行时拼接（如 `FIX_COMMIT="$(printf ...)"`）；R3/R5 的实跑 token 是第二道防线。
3. `verify-3359.sh r2` 会删并重建 `frontend-mobile/dist-weapp`（gitignore），不影响 git 状态，但会占用一次 weapp 构建（Node 22，需 host 锁）。
4. `verify_lib_finish` 对账**全部 6 行**；首轮生成时先跑的行末行会是 `RESULT: FAIL`（对账集合未齐），必须按 DL-7 的顺序复跑到全绿。
5. 若未来某提交同时改 `Cart.jsx` 与恰好 1 个 cart 冒烟文件，`LEGACY_UNCHANGED_FILES` 会从 7 退化为 6、`LEGACY_R4_RED` 变 0 → R6 判红（fail-loud）；届时按 `plan_gap` 回 Architect 重设负例，**禁止**把断言放宽成恒真。

## Bug Reflection Matrix

| # | 现象 | 触发条件 | 根因（本单认定） | 测试盲区（为什么此前没被发现） | 同类路径 | 修复层 | 红绿实证 | 防复发 |
|---|------|----------|------------------|-------------------------------|----------|--------|----------|--------|
| B1 | 3359 的 r2 在后续提交后恒红（`PRE_FIX_HAS_REMOVE_ANCHOR=1`） | 任何新提交改动 `frontend-mobile/src/pages/Cart.jsx` | `FIX_COMMIT` 由 `git log -1 -- <path>` 反推，历史引用被新提交挪走 | 3359 自证时反推结果恰好正确，绿灯掩盖了「引用会漂移」的事实 | r4 的 `CART_UNCHANGED_FILES` 同一对引用 | evidence runner（`scripts/verify-3359.sh`） | 修前 `PRE_FIX_HAS_REMOVE_ANCHOR=1` → 修后 `0`（R3 证据） | 显式 pin + 静态禁止历史反推（R1/R6） |
| B2 | 3359 的 r4 恒红（`CART_UNCHANGED_FILES=7`） | 同上 | 同上（`changed` 计数基于漂移后的 `FIX_PARENT..FIX_COMMIT`） | 同上 | r2 | 同上 | 修前 `7` → 修后 `6`（R5 证据） | 同上 |
| B3 | 3359 的 r3 恒红（`doc missing: 26×28`，`DOCS_EXIT=1`） | `#3361` 改写 `docs/spec/ui/ui.md:1212` 的口径（26→22） | r3 把「当前规格口径」写成了历史字面量 | 规格是活文档，改规格的 Issue 不会去跑 3359 的 r3 | 其他把 spec 字面量当常量的 r 行 | evidence runner | 修前 `DOCS_EXIT=1` → 修后 `0`（R4 证据） | 脚本与 spec 双向对齐断言（R1 的 `V3359_SPEC_ANCHOR_ALIGNED`） |
| B4 | 假红被误判为产品回归 | 任何复跑 3359 证据的 Issue（如 #3431 的 R3/R4） | 断言层与产品层耦合在同一份 runner 里，失败信息不区分「断言过期」与「产品回归」 | 失败行只看 token 名，不看它依赖的历史对象 | #3431 的 R3/R4 期望值 | 计划层（本单把「历史切片」与「产品断言」分开表述） | R3 证据里 `WEAPP_BUILD_EXIT=0` 与 `PRE_FIX_HAS_REMOVE_ANCHOR=0` 并列可读 | 计划 DL-3 显式登记「历史切片」断言集合 |
| B5 | 同类缺陷第二次复发（#3229 → #3359） | 新 evidence runner 抄旧 runner 的取历史写法 | 无跨 runner 的写法守卫 | 每个 Issue 只审自己的 runner | `grep -rn 'git log -1 --format=%H --' scripts/verify-*.sh` | evidence runner + 静态守卫 | R6 的 `LEGACY_GUARD_RED=1`（sed 变体必被报） | R1 的 `V3359_HIST_DERIVE=0` + R6 可证伪 |
| B6 | 红灯被「顺手改断言」修掉 | 修 runner 时把 `want` 的期望值改小 | 缺少「token 集合/数量不变」的守卫 | 3359 的合同只在 3359 的 Issue 里审 | 3359 的 30 个 token | evidence runner | R1 的 `V3359_WANT_COUNT=30` | 合同对账 + 行数守卫双保险 |
| B7 | 证据产物 provenance 与 fix 脱节 | 在 fix commit 之前生成证据 | `verify_lib_dirty` 只看 tracked 修改 | 未跟踪产物不改变 dirty | 所有 runner | 计划层（DL-7 生成顺序 + `dirty=false` 要求） | 六份产物首行 `# commit=<fix> # dirty=false` | Artifact Provenance 表 + P14 |
| B8 | 负例恒绿（「反向证明」其实没证明） | 负例只写「另一种写法也应该红」但不计算 | 负例未与产品的绿值配对 | 审计只看断言文字 | 各 runner 的 negative 列 | evidence runner | R6 同时输出 pinned=绿 与 legacy=红 两侧取值 | DL-3 + 双侧断言 |

## Decision Lock

| # | 决策 | 依据 / 责任人 |
|---|---|---|
| DL-1 | **3359 的 fix commit 显式 pin**：`FIX_COMMIT_PIN="7c7de7bd42604b5671b7385c416715eaeb2696a8"`，并校验「可解析 + subject 含 `(#3359)`」；禁止再用 `git log -1 --format=%H -- <path>` 反推。环境变量 `FIX_COMMIT` 仍可覆盖，但必须指向同一个 3359 fix（subject 校验），否则 `exit 2` | Architect（Issue 主诉；pin 的语义是「不可变历史对象」，不是「最新改动该文件的提交」） |
| DL-2 | **token 与数值语义一字不改**：`CART_REMOVE_TOP_RIGHT` / `PRODUCT_REMOVE_ANCHOR` / `CART_REGRESSION_*` / `PRE_FIX_HAS_REMOVE_ANCHOR` / `CART_UNCHANGED_FILES` 的名字与期望值全部保持；`want` 调用数仍为 30，3359 的合同不新增/删除行 | Architect（本单只换引用点，不改验收面） |
| DL-3 | **负例的形态**：R6 用「pinned 切片与 legacy 切片在同一对算术上分别判绿/判红」+「sed 变体被静态守卫报违规」证明可证伪；**不**重跑 legacy 版脚本的重命令（成本与收益不成比例），该边界已在「工具盲区 1」登记 | Architect（负例必须可复算，且不引入第二次 weapp 构建） |
| DL-4 | **规格口径的唯一权威是 `target_semantics`**（`docs/spec/ui/ui.md:1211-1217` 当前口径，`22×28`）；`historical_baseline` 只允许出现在 R6 的 legacy 侧与 r2 的「修前无锚点」负例里，不得进入任何正向断言 | Architect（`E_SEMANTICS_AUTHORITY` 口径；避免两套口径混用） |
| DL-5 | 只改 `scripts/verify-3359.sh` 的 `FIX_COMMIT` 解析与 r3 的一个 `has` 字面量；`heavy()` / 锁目录 / 调用点**不在本单**（属 #3431） | Architect（#3431 comment #3 已声明不夹带；本单不重复其范围） |
| DL-6 | **与 #3431 的冲突面隔离**：本单改 `verify-3359.sh:63-73`（FIX_COMMIT 块）与 `:196-233`（r3 `has` 列表）；#3431 改 `:83-87`（`heavy()`）与 `:96` / `:134` / `:260`（调用点）。两段不重叠，`## Dependencies` 仍为 none（无语义前置）；若合并时出现文本冲突，解法是「两侧都保留」并在合并后重跑 R1 与 R2–R5 | Architect（`status:accepted + needMore` 的 #3431 尚未合入，本单不因它阻塞，也不复制它的修法） |
| DL-7 | **证据生成顺序**（对账要求全部 6 行产物齐备）：先跑轻行 `R1 → R6 → R4`，再跑重行 `R2`（vitest）→ `R5`（vitest）→ `R3`（weapp，唯一一次构建，最后生成故其末行直接 `RESULT: PASS`），最后复跑 `R1 → R6 → R4 → R2 → R5` 使六行末行全为 `RESULT: PASS` | dev（顺序不对会多花一次 weapp 构建，不得以此为由跳过复跑） |
| DL-8 | **UI static 豁免**：R3 的断言对象是 weapp 构建产物、R1/R4/R6 是脚本与文档（均为 `evidence_type: static`），不适用 `render(` 形状要求；R2/R5 复用 3359 r1/r4 的 jsdom `render(` 证据。沿用 3359 计划 D6 的架构师豁免口径 | Architect（Owner 复核于验收阶段） |
| DL-9 | `WARN:CHECK_UNKNOWN_TAG status:todo` / `size:M` 不映射任何检查模块，不改 `prompts/checks/index.tsv` | Architect |
| DL-10 | **不跑全量套件**：本单零产品代码改动；`go build ./...` 作编译冒烟，`go test ./...` 交 Gate-Board #2450 波次（`### Gate Scope`） | `#2651` 吞吐规则 |
| DL-11 | **不拆单**：虽然涉及 13 个文件，但产品面零改动——2 个脚本（1 改 1 增）+ 1 份计划 + 6 份证据 + evidence/gate/work-summary/changed-files 4 份簿记文件；拆开会产生「runner 已改、证据未生成」的中间红状态 | AGENTS.md 拆单原则（>3 文件）在本单的例外理由 + Workload |
| DL-12 | **不重写 `docs/evidence/3359/*`**：3359 的历史产物是它自己 fix commit 的证据；本单的复跑证据落在 `docs/evidence/3433/`，只在 R1/R6 里读取 3359 的合同作对照 | Architect（沿用 #3431 DL-4 的归属约定） |

## Out of Scope

- 不改 `scripts/verify-3359.sh` 的 `heavy()` 形态、锁目录实参或三处调用点（属 #3431，`status:accepted + needMore`）。
- 不改宿主 `heavy-run.sh` / `heavy-lock.sh` / `lock-dir.sh`（host-local，不入本仓）。
- 不改 3359 的 30 个业务 token、期望值与合同表；不改 3359 的渲染用例（`cart-item-layout-3359.test.jsx`）与 7 个 cart 冒烟用例的任何断言。
- 不重写 `docs/evidence/3359/*` 历史产物（DL-12）。
- 不改 `docs/spec/ui/ui.md`：该文档的 `22×28` 口径由 `#3361` 定稿，本单只让 r3 对齐它；若日后规格再改，改规格的 Issue 必须同步改 r3 的 `has` 字面量（否则 R1 的双向对齐断言会判红）。
- **不需要 `## Core Update`**：本单不修改任何核心文档（`docs/spec/ui/ui.md` 是权威源，runner 向它对齐；`AGENTS.md` / `README.md` / `docs/spec/**` 均不改），因此不涉及核心文档一致性冲突。
- 不改任何产品代码（`frontend-mobile/**`、`backend/**`）：本单零业务改动。
- 不跑 `go test ./...` / 全量 `npm run smoke`（Gate-Board #2450，DL-10）。
- 不做真机 / 预生产回执：本单无用户面变化。
- 不做「静态守卫接入 pre-ready / Makefile」：与 `test_verify_runners_use_lib.sh` 现状一致（无自动调用点），接入属另立单。

### Workload

- Size: M
- Basis: 2 个脚本（改 1 增 1）+ 6 条证据行（含 1 次 weapp 构建与 4 次 vitest 复跑）+ 1 份计划；零产品代码、零 migration、零 API 契约、零跨仓依赖
- Confidence: high（两条历史断言的漂移已用 `git show` / `git diff --name-only` 算术证实；pin 后的绿值可用 3359 的历史证据 `VERIFY_HIT=30` 与 `RESULT: PASS` 交叉对照）

### Files（变更文件清单）

- `scripts/verify-3359.sh`
- `scripts/verify-3433.sh`
- `docs/evidence/3433/plan.md`
- `docs/evidence/3433/R1-script-static.txt`
- `docs/evidence/3433/R2-rerun-3359-r1.txt`
- `docs/evidence/3433/R3-rerun-3359-r2-weapp.txt`
- `docs/evidence/3433/R4-rerun-3359-r3-docs.txt`
- `docs/evidence/3433/R5-rerun-3359-r4-cart.txt`
- `docs/evidence/3433/R6-negative-legacy.txt`
- `docs/evidence/3433/evidence.json`
- `docs/evidence/3433/work-summary.md`
- `docs/evidence/3433/changed-files.txt`
- `docs/evidence/3433/pre-ready-3433.json`

### Dependencies

- none

### Gate Scope

- Gate Scope: local
- Gate-Board: #2450

### Gate

- 行级：`bash scripts/verify-3433.sh r1`（静态）/ `r2`（3359 r1）/ `r3`（3359 r2 weapp）/ `r4`（3359 r3 docs）/ `r5`（3359 r4 cart）/ `r6`（负例）。
- gate：`~/.config/opencode/scripts/pre-ready-check.sh 3433 --summary-file docs/evidence/3433/work-summary.md --changed-files docs/evidence/3433/changed-files.txt --evidence-file docs/evidence/3433/evidence.json --report docs/evidence/3433/pre-ready-3433.json`
- 全量：`go build ./...` 编译冒烟本地执行；`go test ./...` 与全量 `npm run smoke` 由 Gate-Board #2450 波次承担（DL-10）；`npm run build:weapp` 与 4 次 vitest 是 R3/R2/R5 的必要证据命令，在本单执行。

*Model: DeepSeek V4.1 Flash 1017*


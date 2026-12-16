#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2837.sh — 证据生成器（#2837 内联 borderWidth 缺 borderStyle 的同类残留）
#
# 行定义（Accepted Plan #2837 / Decision Lock D1–D8）：
#   r1  全库静态守卫：残留清零 + 跨行/重置误报排除 + 旧写法 selftest 判红
#                                              → docs/evidence/2837/R1-static-guard.txt
#   r2  VerifyWarningBar 两态边框真实渲染 + 旧形态负例
#                                              → docs/evidence/2837/R2-render-warning-bar.txt
#   r3  weapp 产物探针（borderStyle 进产物 / app.wxss 无全局 reset / 无原生标签）
#                                              → docs/evidence/2837/R3-weapp-artifact.txt
#   r4  ui.md 内联边框硬规则断言              → docs/evidence/2837/R4-docs.txt
#
# 用法：bash scripts/verify-2837.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="f502a77f30b14bb23c022e38199391e13408f23b"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2837
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# node v22：Taro v4 在 v24 下报 module is not defined；本仓约定 v22。
NODE22_BIN=""
for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
  [ -x "$cand/node" ] && NODE22_BIN="$cand" && break
done
if [ -z "$NODE22_BIN" ]; then
  echo "RISK:no-node-v22"
  exit 3
fi
export PATH="$NODE22_BIN:$PATH"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

GUARD="scripts/check-inline-border-style.sh"
WARNING_TEST="scripts/page-smoke/verify-warning-bar-2837.test.jsx"
UI_DOC="docs/spec/ui/ui.md"
SRC_ROOT="frontend-mobile/src"
FIXTURE_ROOT="$REPO/tmp/verify-2837-fixtures"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  ( cd "$REPO/frontend-mobile" && heavy npm ci --prefer-offline --no-audit --no-fund )
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

token_value() { # file prefix
  sed -n "s/^$2\(.*\)$/\1/p" "$1" | tail -1
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT
: > "$LOG"

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  # 先写临时文件再 mv：即使调用方按计划命令带 `> $art` 重定向（shell 已按旧 inode
  # 打开该路径），mv 也会让 artifact 只含本次内容，不被 stdout 追加污染。
  local tmp="$art.tmp.$$"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$tmp"
  mv "$tmp" "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

run_vitest() { # test-file logfile
  local test_file=$1 out=$2
  ( cd frontend-mobile && heavy npx vitest run --config vitest.config.js "$test_file" --reporter=verbose ) > "$out" 2>&1
  echo $?
}

case "$MODE" in
r1)
  # 计划声明的 B1 范围（6 文件）：合同 token（SCANNED_FILES / INLINE_BORDER_VIOLATIONS / GUARD_EXIT）。
  B1_FILES="frontend-mobile/src/components/VerifyWarningBar.jsx,frontend-mobile/src/pages/FaceVerify.jsx,frontend-mobile/src/pages-weapp/profile/edit/EditProfile.jsx,frontend-mobile/src/pages/ReceivingInterface.jsx,frontend-mobile/src/pages/StaffReceiveConfirm.jsx,frontend-mobile/src/pages-weapp/order-detail/OrderDetail.jsx"
  bash "$GUARD" --files "$B1_FILES" >> "$LOG" 2>&1
  scope_rc=$?
  echo "SCOPE_GUARD_RC=$scope_rc" >> "$LOG"
  [ "$scope_rc" = "0" ] || RC=1

  # 全树扫描：残留清零的第二道口径（合同 SCANNED_FILES 是计划 6 文件范围的计数，
  # 全树另以 FULL_TREE_* 记录，避免把 9 个含 borderWidth 的合规文件算成「需修复 9 个」）。
  bash "$GUARD" --root "$SRC_ROOT" > "$REPO/tmp/verify-2837-full.log" 2>&1
  full_rc=$?
  echo "FULL_TREE_GUARD_RC=$full_rc" >> "$LOG"
  echo "FULL_TREE_ALL_SRC_FILES=$(token_value "$REPO/tmp/verify-2837-full.log" 'ALL_SRC_FILES=')" >> "$LOG"
  echo "FULL_TREE_FILES_WITH_BORDER=$(token_value "$REPO/tmp/verify-2837-full.log" 'SCANNED_FILES=')" >> "$LOG"
  echo "FULL_TREE_INLINE_BORDER_VIOLATIONS=$(token_value "$REPO/tmp/verify-2837-full.log" 'INLINE_BORDER_VIOLATIONS=')" >> "$LOG"
  [ "$full_rc" = "0" ] || RC=1

  # 跨行合规实例（AppDialog.jsx:151 的 borderStyle 在下一行）不得误报。
  if grep -Fq -- "AppDialog.jsx:" "$REPO/tmp/verify-2837-full.log"; then
    echo "MULTILINE_STYLE_OK=0" >> "$LOG"; RC=1
  else
    echo "MULTILINE_STYLE_OK=1" >> "$LOG"
  fi

  if [ "$(token_value "$REPO/tmp/verify-2837-full.log" 'BORDER_WIDTH_RESET_SKIPPED=')" -ge 1 ] 2>/dev/null; then
    echo "FALSE_POSITIVE_ZERO_WIDTH=0" >> "$LOG"
  else
    echo "FALSE_POSITIVE_ZERO_WIDTH=1" >> "$LOG"; RC=1
  fi

  # ---- 2) selftest 夹具（判红/判绿/重置/坏 root） ----
  rm -rf "$FIXTURE_ROOT"; mkdir -p "$FIXTURE_ROOT"/{old-form,multiline,zero}
  printf "%s\n" "const legacyStyle = { borderWidth: 2, borderColor: '#71717A' }" > "$FIXTURE_ROOT/old-form/legacy.js"
  cat > "$FIXTURE_ROOT/multiline/multi.js" <<'FIXTURE'
const okStyle = {
  padding: 12,
  borderWidth: 1,
  borderStyle: 'solid',
  borderColor: '#e4e4e7',
}
FIXTURE
  printf "%s\n" "const resetStyle = { borderWidth: 0, backgroundColor: '#ffffff' }" > "$FIXTURE_ROOT/zero/zero.js"

  bash "$GUARD" --root "$FIXTURE_ROOT/old-form" > "$REPO/tmp/verify-2837-selftest-old.log" 2>&1
  old_rc=$?
  bash "$GUARD" --root "$FIXTURE_ROOT/multiline" > "$REPO/tmp/verify-2837-selftest-multiline.log" 2>&1
  multi_rc=$?
  bash "$GUARD" --root "$FIXTURE_ROOT/zero" > "$REPO/tmp/verify-2837-selftest-zero.log" 2>&1
  zero_rc=$?
  bash "$GUARD" --root "$FIXTURE_ROOT/does-not-exist" > "$REPO/tmp/verify-2837-selftest-badroot.log" 2>&1
  badroot_rc=$?

  echo "SELFTEST_OLD_FORM_RC=$old_rc" >> "$LOG"
  echo "SELFTEST_MULTILINE_RC=$multi_rc" >> "$LOG"
  echo "SELFTEST_ZERO_RC=$zero_rc" >> "$LOG"
  echo "GUARD_BAD_ROOT_EXIT=$badroot_rc" >> "$LOG"

  if [ "$old_rc" = "1" ] && grep -Fq -- "INLINE_BORDER_VIOLATIONS=1" "$REPO/tmp/verify-2837-selftest-old.log"; then
    echo "GUARD_SELFTEST_RED=1" >> "$LOG"
  else
    echo "GUARD_SELFTEST_RED=0" >> "$LOG"; RC=1
  fi
  if [ "$multi_rc" = "0" ] && grep -Fq -- "INLINE_BORDER_VIOLATIONS=0" "$REPO/tmp/verify-2837-selftest-multiline.log"; then
    echo "GUARD_SELFTEST_MULTILINE_GREEN=1" >> "$LOG"
  else
    echo "GUARD_SELFTEST_MULTILINE_GREEN=0" >> "$LOG"; RC=1
  fi
  if [ "$zero_rc" = "0" ] && grep -Fq -- "INLINE_BORDER_VIOLATIONS=0" "$REPO/tmp/verify-2837-selftest-zero.log"; then
    echo "GUARD_SELFTEST_ZERO_GREEN=1" >> "$LOG"
  else
    echo "GUARD_SELFTEST_ZERO_GREEN=0" >> "$LOG"; RC=1
  fi
  [ "$badroot_rc" = "2" ] || RC=1

  # ---- 3) 修前红样（BASE_REF，仅作对照，不复制旧实现进证据） ----
  BASE_REF="${BASE_REF:-$(git merge-base "$FIX_SHA" origin/develop 2>/dev/null || true)}"
  if [ -n "$BASE_REF" ] && git rev-parse --verify "$BASE_REF^{commit}" >/dev/null 2>&1; then
    BASE_TREE="$REPO/tmp/verify-2837-base"
    rm -rf "$BASE_TREE"; mkdir -p "$BASE_TREE"
    base_files="$(git diff --name-only "$BASE_REF" "$FIX_SHA" -- "$SRC_ROOT" | grep -E '\.(jsx|js)$' || true)"
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      mkdir -p "$BASE_TREE/$(dirname "$f")"
      git show "$BASE_REF:$f" > "$BASE_TREE/$f"
    done <<< "$base_files"
    bash "$GUARD" --root "$BASE_TREE/$SRC_ROOT" > "$REPO/tmp/verify-2837-base.log" 2>&1
    base_rc=$?
    echo "BASE_GUARD_RC=$base_rc" >> "$LOG"
    echo "BASE_INLINE_BORDER_VIOLATIONS=$(token_value "$REPO/tmp/verify-2837-base.log" 'INLINE_BORDER_VIOLATIONS=')" >> "$LOG"
    sed -n 's/^VIOLATION=/BASE_VIOLATION=/p' "$REPO/tmp/verify-2837-base.log" >> "$LOG"
    if grep -Eq -- '^(BASE_VIOLATION=|BASE_INLINE_BORDER_VIOLATIONS=14$)' "$LOG" &&
       ! grep -qF -- "borderStyle" "$BASE_TREE/frontend-mobile/src/components/VerifyWarningBar.jsx"; then
      echo "BASE_NO_BORDER_STYLE=1" >> "$LOG"
    else
      echo "BASE_NO_BORDER_STYLE=0" >> "$LOG"; RC=1
    fi
    [ "$(token_value "$LOG" 'BASE_INLINE_BORDER_VIOLATIONS=')" = "14" ] || RC=1
  else
    echo "BASE_NO_BORDER_STYLE=0" >> "$LOG"; echo "SKIP:base-ref-unavailable" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "GUARD_EXIT=0" "INLINE_BORDER_VIOLATIONS=0" "SCANNED_FILES=6" \
    "MULTILINE_STYLE_OK=1" "FALSE_POSITIVE_ZERO_WIDTH=0" "GUARD_SELFTEST_RED=1" \
    "GUARD_SELFTEST_MULTILINE_GREEN=1" "GUARD_SELFTEST_ZERO_GREEN=1" "GUARD_BAD_ROOT_EXIT=2" \
    "FULL_TREE_INLINE_BORDER_VIOLATIONS=0" "BASE_INLINE_BORDER_VIOLATIONS=14" "BASE_NO_BORDER_STYLE=1"
  finish "R1-static-guard.txt"
  ;;
r2)
  ensure_frontend_deps || { echo "VITEST_EXIT=1" >> "$LOG"; RC=1; finish "R2-render-warning-bar.txt"; }
  vitest_rc="$(run_vitest "$WARNING_TEST" "$LOG")"
  echo "VITEST_EXIT=$vitest_rc" >> "$LOG"
  [ "$vitest_rc" = "0" ] || RC=1

  # 既有断言不得被本单改动（D1：只加 borderStyle）。
  if git diff --quiet "$FIX_SHA^" "$FIX_SHA" -- "frontend-mobile/scripts/page-smoke/cart-checkbox-2616.test.jsx"; then
    echo "CHECKBOX_TEST_UNCHANGED=1" >> "$LOG"
  else
    echo "CHECKBOX_TEST_UNCHANGED=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "VITEST_EXIT=0" "BORDER_STYLE=solid" "BORDER_WIDTH=1px" \
    "REJECTED_BORDER_COLOR=#fecaca" "DEFAULT_BORDER_COLOR=#fde68a" "BACKGROUND_KEPT=1" \
    "NAIVE_NO_BORDER_STYLE_RED=1" "CHECKBOX_TEST_UNCHANGED=1"
  finish "R2-render-warning-bar.txt"
  ;;
r3)
  ensure_frontend_deps || { echo "WEAPP_BUILD_EXIT=1" >> "$LOG"; RC=1; finish "R3-weapp-artifact.txt"; }
  # 先删旧产物：构建失败或页面 JS 缺失一律判红（不得复用旧产物）。
  rm -rf frontend-mobile/dist-weapp
  ( cd frontend-mobile && heavy npm run build:weapp ) > "$LOG" 2>&1
  build_rc=$?
  echo "WEAPP_BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || { RC=1; finish "R3-weapp-artifact.txt"; }

  DIST="frontend-mobile/dist-weapp"
  # 产物里必须真的带上 borderStyle: 'solid'（内联样式会进页面/组件 JS）。
  ARTIFACT_FILES="$(grep -rlE "borderStyle: *[\"']solid[\"']" "$DIST" --include='*.js' 2>/dev/null | wc -l | tr -d ' ')"
  echo "ARTIFACT_BORDER_STYLE_FILES=$ARTIFACT_FILES" >> "$LOG"
  ORDER_DETAIL_JS="$DIST/pages-weapp/order-detail/index.js"
  if [ -f "$ORDER_DETAIL_JS" ] && grep -qE "borderStyle: *[\"']solid[\"']" "$ORDER_DETAIL_JS"; then
    echo "ARTIFACT_ORDER_DETAIL_BORDER_STYLE=1" >> "$LOG"
  else
    echo "ARTIFACT_ORDER_DETAIL_BORDER_STYLE=0" >> "$LOG"
  fi
  if [ "${ARTIFACT_FILES:-0}" -ge 1 ] 2>/dev/null && grep -Fq -- "ARTIFACT_ORDER_DETAIL_BORDER_STYLE=1" "$LOG"; then
    echo "ARTIFACT_BORDER_STYLE=1" >> "$LOG"
  else
    echo "ARTIFACT_BORDER_STYLE=0" >> "$LOG"; RC=1
  fi

  # 平台机制记录：weapp 的 wxss 里没有全局 `border-style: solid` reset（#2834 根因）。
  APP_WXSS="$DIST/app.wxss"
  if [ -f "$APP_WXSS" ]; then
    GLOBAL_RESET="$(grep -oE 'border-style: *solid' "$APP_WXSS" | wc -l | tr -d ' ')"
    echo "APP_WXSS_BORDER_STYLE_SOLID=$GLOBAL_RESET" >> "$LOG"
    echo "APP_WXSS_BORDER_STYLE_ANY=$(grep -oE 'border-style: *[a-z]+' "$APP_WXSS" | sort -u | tr '\n' ',' | tr -d ' ')" >> "$LOG"
    if [ "$GLOBAL_RESET" = "0" ]; then
      echo "APP_WXSS_NO_GLOBAL_RESET=1" >> "$LOG"
    else
      echo "APP_WXSS_NO_GLOBAL_RESET=0" >> "$LOG"; RC=1
    fi
  else
    echo "APP_WXSS_MISSING=1" >> "$LOG"; echo "APP_WXSS_NO_GLOBAL_RESET=0" >> "$LOG"; RC=1
  fi

  # 原生 HTML 交互/媒体标签探针（AGENTS.md；weapp 不渲染即缺陷形态）。
  NATIVE_HITS="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$DIST" --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' || true)"
  if [ -z "$NATIVE_HITS" ]; then
    echo "WXML_NATIVE_TAG=0" >> "$LOG"
  else
    echo "WXML_NATIVE_TAG=$(printf '%s\n' "$NATIVE_HITS" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$NATIVE_HITS" >> "$LOG"
    RC=1
  fi

  require_tokens "$LOG" "WEAPP_BUILD_EXIT=0" "ARTIFACT_BORDER_STYLE=1" \
    "APP_WXSS_NO_GLOBAL_RESET=1" "WXML_NATIVE_TAG=0"
  finish "R3-weapp-artifact.txt"
  ;;
r4)
  # 只截取 weapp 样式禁区段（含新增的内联边框硬规则），不把整份 ui.md 当证据。
  awk '/weapp 样式禁区/{on=1} on{print; c++} c>=3{exit}' "$UI_DOC" > "$LOG"
  RC=0
  if grep -Fq -- "borderStyle" "$LOG" && grep -Fq -- "'solid'" "$LOG"; then
    echo "UI_INLINE_BORDER_RULE=1" >> "$LOG"
  else
    echo "UI_INLINE_BORDER_RULE=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- "weapp" "$LOG" && grep -Fq -- "静默不渲染" "$LOG" && grep -Fq -- "preflight" "$LOG"; then
    echo "UI_RULE_MENTIONS_WEAPP=1" >> "$LOG"
  else
    echo "UI_RULE_MENTIONS_WEAPP=0" >> "$LOG"; RC=1
  fi
  if grep -Fq -- "check-inline-border-style.sh" "$LOG"; then
    echo "UI_RULE_MENTIONS_GUARD=1" >> "$LOG"
  else
    echo "UI_RULE_MENTIONS_GUARD=0" >> "$LOG"; RC=1
  fi
  echo "DOCS_EXIT=$RC" >> "$LOG"
  require_tokens "$LOG" "DOCS_EXIT=0" "UI_INLINE_BORDER_RULE=1" "UI_RULE_MENTIONS_WEAPP=1"
  finish "R4-docs.txt"
  ;;
esac

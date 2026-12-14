#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3433.sh — evidence runner for #3433
#   scripts/verify-3359.sh 的 r2/r3/r4 断言依赖历史切片 → base-robust 化。
#
# 用法：
#   bash scripts/verify-3433.sh r1   # 静态：3359 的 fix commit 已 pin、无历史反推、r3 对齐 22×28、want 数 30
#   bash scripts/verify-3433.sh r2   # 复跑 3359 r1（jsdom render/fireEvent）并搬运 token
#   bash scripts/verify-3433.sh r3   # 复跑 3359 r2（weapp 产物探针，含一次 build:weapp）
#   bash scripts/verify-3433.sh r4   # 复跑 3359 r3（docs/spec/ui/ui.md 规格口径）
#   bash scripts/verify-3433.sh r5   # 复跑 3359 r4（7 个 cart 冒烟回归）
#   bash scripts/verify-3433.sh r6   # 负例：pinned 切片绿 / legacy 切片红 / 静态守卫可证伪
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按 3433 的计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 3359 的证据只**复跑**、不覆盖：产物一律落在 docs/evidence/3433/（DL-12）。
#   * 重命令（vitest / npm run build:weapp）由内层 3359 runner 经 heavy-run.sh 走 host 锁。
#   * 静态形状只由 r1 承担；四个 3359 mode 各自由独立行承担；红绿对照只由 r6 承担。
# =============================================================================
set -uo pipefail

usage() {
  cat >&2 <<'USAGE'
usage: bash scripts/verify-3433.sh r1|r2|r3|r4|r5|r6
  all is not supported: artifacts are written by the contract command's stdout redirect.
USAGE
}

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *) usage; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3433
PLAN="$REPO/docs/evidence/$ISSUE/plan.md"
V3359="$REPO/scripts/verify-3359.sh"
# 3359 的 fix commit 是**不可变历史对象**：唯一权威，禁止由当前仓库状态反推（#3433）。
PIN_SHA="7c7de7bd42604b5671b7385c416715eaeb2696a8"
CART_SRC="frontend-mobile/src/pages/Cart.jsx"
CART_SPEC="docs/spec/ui/ui.md"
SMOKE_DIR="frontend-mobile/scripts/page-smoke"
# 与 3359 r4 的 files 数组逐字一致（7 个 cart 冒烟用例）。
CART_SMOKE_FILES=(
  "$SMOKE_DIR/cart-checkbox-2616.test.jsx"
  "$SMOKE_DIR/cart-didshow-rented-3109.test.jsx"
  "$SMOKE_DIR/cart-empty-state-3073.test.jsx"
  "$SMOKE_DIR/cart-header-2616.test.jsx"
  "$SMOKE_DIR/cart-item-nav-2963.test.jsx"
  "$SMOKE_DIR/cart-rented-out-label-2735.test.jsx"
  "$SMOKE_DIR/cart-reshow-h5-3109.test.jsx"
)
WANT_TOTAL=30

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

FAILED=0
fail() { printf 'FAIL:%s\n' "$*"; FAILED=1; }
emit() { verify_lib_emit "$1" || FAILED=1; }

# want TOKEN EXPECTED ACTUAL — emit EXPECTED on match, else 0 + FAIL line.
want() {
  local token="$1" expected="$2" actual="${3:-0}"
  if [ "$actual" = "$expected" ]; then
    emit "$token=$expected"
  else
    emit "$token=0"
    fail "$token expected=$expected actual=${actual:-<empty>}"
  fi
}

# tok <output> <NAME> — last NAME=<int> value of an inner runner transcript.
tok() {
  printf '%s\n' "$1" | grep -oE "(^|[^A-Za-z0-9_])$2=[0-9]+" | tail -1 | sed -E "s/.*$2=//"
}

# transcript [--] — keep only machine-readable lines from an inner transcript.
transcript() {
  printf '%s\n' "$1" \
    | grep -E '^# build=|^[A-Z][A-Z0-9_]*=[0-9]+$|^fix_commit=|^FAIL:|^MISS:|^VALUE_MISMATCH:|^RESULT:' \
    || true
}

# static_scan <script> — the only static shape decision (shared by r1 and r6).
# Prints one VIOLATION:<reason> line per defect; must NOT print anything on a
# healthy script. A legacy copy must trip HIST_DERIVE + FIX_PIN_MISSING.
static_scan() {
  local script="$1" wants
  grep -qE 'git log -1 --format=%H --' "$script" \
    && printf 'VIOLATION:HIST_DERIVE\n'
  grep -qF "FIX_COMMIT_PIN=\"$PIN_SHA\"" "$script" \
    || printf 'VIOLATION:FIX_PIN_MISSING\n'
  grep -qF "has '26×28'" "$script" \
    && printf 'VIOLATION:LEGACY_SPEC_ANCHOR\n'
  grep -qF "has '22×28'" "$script" \
    || printf 'VIOLATION:SPEC_ANCHOR_MISSING\n'
  wants="$(grep -cE '^[[:space:]]+want [A-Z]' "$script" || true)"
  [ "${wants:-0}" = "$WANT_TOTAL" ] \
    || printf 'VIOLATION:WANT_COUNT actual=%s expected=%s\n' "${wants:-0}" "$WANT_TOTAL"
  return 0
}

# smoke_changed <base> <target> — how many of the 7 cart cases the range touches.
smoke_changed() {
  local base="$1" target="$2" rel n=0
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    case " ${CART_SMOKE_FILES[*]} " in
      *" $rel "*) n=$((n + 1)) ;;
    esac
  done <<< "$(git diff --name-only "$base" "$target" -- "$SMOKE_DIR" 2>/dev/null || true)"
  printf '%s\n' "$n"
}

# ---------------------------------------------------------------------------
# R1 — static shape: pin, no history derivation, spec anchor aligned, token count
# ---------------------------------------------------------------------------
run_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'v3359=%s\n' "${V3359#$REPO/}"
  printf 'pin=%s\n' "$PIN_SHA"

  local n_rc=0
  bash -n "$V3359"
  n_rc=$?
  want V3359_BASH_N 0 "$n_rc"

  local scan count
  scan="$(static_scan "$V3359")"
  printf '%s\n' "$scan" | grep '^VIOLATION:' || true
  count="$(printf '%s\n' "$scan" | grep -c '^VIOLATION:' || true)"
  want STATIC_VIOLATIONS 0 "${count:-0}"

  local hist=0
  if grep -qE 'git log -1 --format=%H --' "$V3359"; then hist=1; fi
  want V3359_HIST_DERIVE 0 "$hist"

  local pin=0
  if grep -qF "FIX_COMMIT_PIN=\"$PIN_SHA\"" "$V3359"; then pin=1; fi
  want V3359_FIX_PIN 1 "$pin"

  local subj=0
  if git show -s --format=%s "$PIN_SHA" 2>/dev/null | grep -qF '(#3359)'; then subj=1; fi
  want V3359_FIX_SUBJECT_3359 1 "$subj"

  local wants
  wants="$(grep -cE '^[[:space:]]+want [A-Z]' "$V3359" || true)"
  want V3359_WANT_COUNT "$WANT_TOTAL" "${wants:-0}"

  local legacy=0
  if grep -qF "has '26×28'" "$V3359"; then legacy=1; fi
  want V3359_LEGACY_SPEC_ANCHOR 0 "$legacy"

  local aligned=0
  if grep -qF "has '22×28'" "$V3359" && grep -qF '22×28' "$CART_SPEC"; then aligned=1; fi
  want V3359_SPEC_ANCHOR_ALIGNED 1 "$aligned"
  return 0
}

# run_inner <mode> — rerun 3359 and print its machine-readable transcript.
RUN_OUT=""
RUN_RC=0
run_inner() {
  local mode="$1"
  RUN_OUT="$(bash "$V3359" "$mode" 2>&1)"
  RUN_RC=$?
  printf 'rerun=%s\n' "verify-3359.sh $mode"
  transcript "$RUN_OUT"
}

# ---------------------------------------------------------------------------
# R2 — rerun 3359 r1 (jsdom render + fireEvent): render evidence must not drift
# ---------------------------------------------------------------------------
run_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  run_inner r1
  want R3359_R1_EXIT 0 "$RUN_RC"
  want R3359_VITEST_EXIT 0 "$(tok "$RUN_OUT" VITEST_EXIT)"
  want R3359_CART_DAYS_BELOW_COVER 1 "$(tok "$RUN_OUT" CART_DAYS_BELOW_COVER)"
  want R3359_CART_REMOVE_TOP_RIGHT 1 "$(tok "$RUN_OUT" CART_REMOVE_TOP_RIGHT)"
  want R3359_CART_REMOVE_HIT_32 32 "$(tok "$RUN_OUT" CART_REMOVE_HIT_32)"
  return 0
}

# ---------------------------------------------------------------------------
# R3 — rerun 3359 r2 (weapp product anchor): PRE_FIX_HAS_REMOVE_ANCHOR 1 -> 0
# ---------------------------------------------------------------------------
run_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  run_inner r2
  want R3359_R2_EXIT 0 "$RUN_RC"
  want R3359_WEAPP_BUILD_EXIT 0 "$(tok "$RUN_OUT" WEAPP_BUILD_EXIT)"
  want R3359_PRODUCT_REMOVE_ANCHOR 1 "$(tok "$RUN_OUT" PRODUCT_REMOVE_ANCHOR)"
  want R3359_PRE_FIX_HAS_REMOVE_ANCHOR 0 "$(tok "$RUN_OUT" PRE_FIX_HAS_REMOVE_ANCHOR)"
  want R3359_NATIVE_HTML_TAGS 0 "$(tok "$RUN_OUT" NATIVE_HTML_TAGS)"
  return 0
}

# ---------------------------------------------------------------------------
# R4 — rerun 3359 r3 (spec semantics): 26×28 -> current 22×28
# ---------------------------------------------------------------------------
run_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  run_inner r3
  want R3359_R3_EXIT 0 "$RUN_RC"
  want R3359_DOCS_EXIT 0 "$(tok "$RUN_OUT" DOCS_EXIT)"
  want R3359_UI_CART_DAYS_UNDER_COVER 1 "$(tok "$RUN_OUT" UI_CART_DAYS_UNDER_COVER)"
  want R3359_UI_CART_DELETE_BEHAVIOR_KEPT 1 "$(tok "$RUN_OUT" UI_CART_DELETE_BEHAVIOR_KEPT)"
  return 0
}

# ---------------------------------------------------------------------------
# R5 — rerun 3359 r4 (7 cart smoke cases): CART_UNCHANGED_FILES 7 -> 6
# ---------------------------------------------------------------------------
run_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  run_inner r4
  want R3359_R4_EXIT 0 "$RUN_RC"
  want R3359_CART_UNCHANGED_FILES 6 "$(tok "$RUN_OUT" CART_UNCHANGED_FILES)"
  want R3359_CART_REGRESSION_FILES 7 "$(tok "$RUN_OUT" CART_REGRESSION_FILES)"
  want R3359_CART_REGRESSION_EXIT 0 "$(tok "$RUN_OUT" CART_REGRESSION_EXIT)"
  return 0
}

# ---------------------------------------------------------------------------
# R6 — negative (red/green proof): pinned slice is green, legacy slice is red,
#      and the static guard is falsifiable (a legacy copy must be reported).
#      No heavy command runs here (DL-3).
# ---------------------------------------------------------------------------
run_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  printf 'pin=%s\n' "$PIN_SHA"

  local pinned_pre
  pinned_pre="$(git show "$PIN_SHA^:$CART_SRC" 2>/dev/null | grep -c 'cart-item-remove' || true)"
  want PINNED_PRE_FIX_ANCHOR 0 "${pinned_pre:-0}"

  local pinned_changed
  pinned_changed="$(smoke_changed "$PIN_SHA^" "$PIN_SHA")"
  want PINNED_UNCHANGED_FILES 6 "$((7 - pinned_changed))"

  local legacy_commit
  legacy_commit="$(git log -1 --format=%H -- "$CART_SRC" 2>/dev/null || true)" # hist-derive:allow reason=negative-proof
  printf 'legacy_commit=%s\n' "${legacy_commit:-<none>}"
  local differs=0
  if [ -n "$legacy_commit" ] && [ "$legacy_commit" != "$PIN_SHA" ]; then differs=1; fi
  want LEGACY_FIX_COMMIT_DIFFERS 1 "$differs"

  local legacy_pre=0
  if [ -n "$legacy_commit" ]; then
    legacy_pre="$(git show "$legacy_commit^:$CART_SRC" 2>/dev/null | grep -c 'cart-item-remove' || true)"
  fi
  want LEGACY_PRE_FIX_ANCHOR 1 "${legacy_pre:-0}"

  local legacy_changed=7 legacy_unchanged=0
  if [ -n "$legacy_commit" ]; then
    legacy_changed="$(smoke_changed "$legacy_commit^" "$legacy_commit")"
    legacy_unchanged="$((7 - legacy_changed))"
  fi
  want LEGACY_UNCHANGED_FILES 7 "$legacy_unchanged"

  # 3359 r2 wants PRE_FIX_HAS_REMOVE_ANCHOR=0 / r4 wants CART_UNCHANGED_FILES=6;
  # under the legacy slice both `want` lines必然失配 → 这两行必红。
  local r2_red=0
  if [ "${legacy_pre:-0}" != "0" ]; then r2_red=1; fi
  want LEGACY_R2_RED 1 "$r2_red"

  local r4_red=0
  if [ "$legacy_unchanged" != "6" ]; then r4_red=1; fi
  want LEGACY_R4_RED 1 "$r4_red"

  # 守卫可证伪：把 pin 段 sed/awk 改回历史反推写法，再跑同一个 static_scan。
  local legacy_script="$WORK/verify-3359-legacy.sh"
  awk '
    /^FIX_COMMIT_PIN=/ {
      # hist-derive:allow reason=guard-pattern
      print "FIX_COMMIT=\"$(git log -1 --format=%H -- \"$CART_SRC\")\" || exit 2"
      inblock=1; next
    }
    inblock && /^FIX_PARENT=/ {
      print "FIX_PARENT=\"$(git rev-parse \"${FIX_COMMIT}^\" 2>/dev/null)\" || exit 2"
      inblock=0; nextcont=1; next
    }
    inblock { next }
    nextcont { nextcont=0; if ($0 ~ /^[[:space:]]*\|\|/) next }
    { print }
  ' "$V3359" > "$legacy_script"
  [ -s "$legacy_script" ] || fail "legacy copy is empty: $legacy_script"

  local guard_hits guard=0
  guard_hits="$(static_scan "$legacy_script" | grep -c '^VIOLATION:' || true)"
  if [ "${guard_hits:-0}" -gt 0 ]; then guard=1; fi
  printf 'legacy_copy_violations=%s\n' "${guard_hits:-0}"
  want LEGACY_GUARD_RED 1 "$guard"
  return 0
}

# ---------------------------------------------------------------------------
# 收尾：对账 + RESULT 行（断言失败但合同仍绿时必须改判 FAIL）
# ---------------------------------------------------------------------------
finish() {
  local out rc
  out="$(verify_lib_finish "$ISSUE" --plan "$PLAN" 2>&1)"
  rc=$?
  if [ "$rc" = "2" ]; then
    printf '%s\n' "$out"
    exit 2
  fi
  printf '%s\n' "$out" | sed '$d'
  if [ "$rc" = "0" ] && [ "$FAILED" = "0" ]; then
    verify_lib_result pass
    exit 0
  fi
  verify_lib_result fail
  exit 1
}

case "$MODE" in
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
  r5) run_r5 ;;
  r6) run_r6 ;;
esac
finish

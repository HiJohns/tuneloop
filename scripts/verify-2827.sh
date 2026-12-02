#!/usr/bin/env bash
# verify-2827.sh — Evidence Contract executor for #2827 (P2-4 ASCII 文案收口).
#
# 用法：bash scripts/verify-2827.sh <r1|r2|r3|r4|r5> [<row> ...]
#
#   r1 → docs/evidence/2827/R1-scan.txt        改前/改后 ASCII 计数 + --check
#   r2 → docs/evidence/2827/R2-tests.txt       受影响用例回归（含 §2 翻转点）
#   r3 → docs/evidence/2827/R3-build.txt       go build ./... + 编译冒烟
#   r4 → docs/evidence/2827/R4-baseline.txt    基线只删不增 + 豁免键保留
#   r5 → docs/evidence/2827/R5-scope-doc.txt   P2 范围文档（全集/冻结/零命中）
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
# 重命令（go build/go test）经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，#2651）。
# 本机 /tmp 是 3.8G tmpfs：TMPDIR/GOCACHE 默认放 $HOME。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2827
EDIR="docs/evidence/$ISSUE"
TMP="$ROOT/tmp/evidence-$ISSUE"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r5> [<row> ...]" >&2
  exit 2
fi

mkdir -p "$EDIR" "$TMP" || exit 2
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

SCANNER="scripts/scan-ascii-messages.sh"
BASELINE="docs/ops/ascii-message-baseline.txt"
SCOPE_DOC="docs/ops/ascii-message-scope.md"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

BATCH_FILES=(
  repair_service.go user_settlement.go appeal.go guarantor.go face_capture.go
  face_verify.go settings.go ownership.go assessment.go renewal.go
  deposit_waiver.go payscore_handler.go
)
EXEMPT_MESSAGES=(
  "appeal not found" "failed to create payment record" "invalid request"
  "invalid request body" "order id is required" "order not found"
  "setting key is required" "user not found" "user sync failed"
)
ZERO_HIT_FILES=(
  customer_role.go invoice.go outbound.go pending_order.go staff_invite.go
  user_change_password.go user_reset_password.go
)
FROZEN_FILES=(
  user_staff.go repair_request.go instrument_media.go technician_profile.go api.go
  warehouse.go site.go quote.go repair_admin.go notification.go client_error.go
  coupon_pricing.go discount.go membership_benefits.go role.go
)

COMMIT="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2700}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence' ':(exclude)tmp' 2>/dev/null)"
  if [ -z "$d" ]; then printf 'false'; else printf 'true'; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

LAST_ARTIFACT=""
header() { LAST_ARTIFACT="$1"; provenance > "$1"; }
token_is() { grep -Eq "^$2=$3$" "$1"; }

# in_list <needle> <item...>
in_list() { local n="$1"; shift; local i; for i in "$@"; do [ "$i" = "$n" ] && return 0; done; return 1; }

# scan_rows <tree-root> <out-file> : 用权威扫描器落 <file>\t<message>\t<count>，不改仓库基线。
scan_rows() {
  ASCII_SCAN_ROOT="$1" ASCII_BASELINE="$2.raw" bash "$SCANNER" --update-baseline > /dev/null 2>&1 || return 1
  grep -v '^#' "$2.raw" > "$2"
}

# batch_totals <rows> : 打印 "unique occ"（仅 12 个批内文件）
batch_totals() {
  awk -F'\t' -v list="${BATCH_FILES[*]}" '
    BEGIN { n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1 }
    ($1 in want) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# non_exempt_totals <rows> : 打印 "unique occ"（批内文件去掉 9 个 L1 豁免键）
non_exempt_totals() {
  printf '%s\n' "${EXEMPT_MESSAGES[@]}" > "$TMP/exempt-messages.txt"
  awk -F'\t' -v list="${BATCH_FILES[*]}" -v exfile="$TMP/exempt-messages.txt" '
    BEGIN {
      n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1
      while ((getline line < exfile) > 0) exempt[line]=1
    }
    ($1 in want) && !($2 in exempt) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# has_message <rows> <message>
has_message() { awk -F'\t' -v m="$2" '$2==m {f=1} END {exit !f}' "$1"; }

# ---------------------------------------------------------------------------
# R1 文案收口：非豁免纯 ASCII 归零
# ---------------------------------------------------------------------------
row_r1() {
  local artifact="$EDIR/R1-scan.txt" before="$TMP/before-rows.txt" after="$TMP/after-rows.txt"
  local prefix="$TMP/prefix-tree" scan_exit=0
  local b_u b_o a_u a_o e_u

  header "$artifact"
  rm -rf "$prefix"; mkdir -p "$prefix"
  git archive "$COMMIT^" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$prefix" || {
    echo "FAIL: cannot materialise pre-fix tree from $COMMIT^" >> "$artifact"; return 1; }

  # 两次全仓扫描互不依赖，并行跑（各约 2-3 分钟，扫描器逐行 fork grep）。
  local rc_before=0 rc_after=0
  scan_rows "$prefix" "$before" & local scan_pid=$!
  scan_rows "" "$after" || rc_after=1
  wait "$scan_pid" || rc_before=1
  [ "$rc_before" -eq 0 ] || { echo "FAIL: pre-fix scan failed" >> "$artifact"; return 1; }
  [ "$rc_after" -eq 0 ] || { echo "FAIL: post-fix scan failed" >> "$artifact"; return 1; }

  bash "$SCANNER" --check > "$TMP/check.log" 2>&1
  scan_exit=$?

  read -r b_u b_o <<< "$(batch_totals "$before")"
  read -r a_u a_o <<< "$(non_exempt_totals "$after")"
  e_u=0
  for m in "${EXEMPT_MESSAGES[@]}"; do
    has_message "$before" "$m" && e_u=$((e_u + 1))
  done

  {
    echo "--- scan-ascii-messages.sh --check (post-fix)"
    sed -n '1,6p' "$TMP/check.log"
    echo "--- per-file (post-fix, batch files)"
    awk -F'\t' -v list="${BATCH_FILES[*]}" '
      BEGIN { n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1 }
      ($1 in want) { u[$1] += 1; o[$1] += $3 }
      END { for (f in u) printf "%s\tunique=%d\tocc=%d\n", f, u[f], o[f] }' "$after" | sort
    printf 'BATCH_FILES=%d\n' "${#BATCH_FILES[@]}"
    printf 'BEFORE_UNIQUE=%s\n' "${b_u:-0}"
    printf 'BEFORE_OCC=%s\n' "${b_o:-0}"
    printf 'AFTER_NON_EXEMPT_UNIQUE=%s\n' "${a_u:-0}"
    printf 'AFTER_NON_EXEMPT_OCC=%s\n' "${a_o:-0}"
    printf 'EXEMPT_UNIQUE=%s\n' "$e_u"
    printf 'SCAN_EXIT=%s\n' "$scan_exit"
  } >> "$artifact"

  token_is "$artifact" BATCH_FILES 12 || return 1
  token_is "$artifact" BEFORE_UNIQUE 131 || return 1
  token_is "$artifact" BEFORE_OCC 202 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_UNIQUE 0 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_OCC 0 || return 1
  token_is "$artifact" EXEMPT_UNIQUE 9 || return 1
  token_is "$artifact" SCAN_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R2 受影响用例回归（含 §2 翻转点 TestListAppeals）
# ---------------------------------------------------------------------------
row_r2() {
  local artifact="$EDIR/R2-tests.txt" log="$TMP/r2-tests.log"
  local rc=0 runs passes

  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^(TestListAppeals)$' -count=1 -v ) > "$log" 2>&1
  rc=$?
  runs="$(grep -cE '^=== RUN +(Test|Example)' "$log" || true)"
  passes="$(grep -cE '^ *--- PASS: ' "$log" || true)"
  { echo '--- go test ./handlers -run ^TestListAppeals$'; tail -20 "$log"; } >> "$artifact"
  printf 'TESTS_RUN=%s\n' "${runs:-0}" >> "$artifact"
  printf 'TESTS_PASS=%s\n' "$passes" >> "$artifact"
  printf 'GO_TEST_EXIT=%s\n' "$rc" >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${runs:-0}" -ge 1 ] || return 1
  [ "${passes:-0}" -ge 1 ] || return 1
  grep -q -- '--- PASS: TestListAppeals' "$log" || return 1
  token_is "$artifact" TESTS_PASS 1 || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R3 构建 / 编译冒烟
# ---------------------------------------------------------------------------
row_r3() {
  local artifact="$EDIR/R3-build.txt" build_rc=0 smoke_rc=0
  header "$artifact"
  ( cd backend && run_heavy go build ./... ) > "$TMP/r3-build.log" 2>&1; build_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$TMP/r3-smoke.log" 2>&1; smoke_rc=$?
  {
    echo '--- go build ./...'; tail -10 "$TMP/r3-build.log"
    echo '--- go test ./... -run ^$ (compile smoke)'; tail -10 "$TMP/r3-smoke.log"
    printf 'BUILD_EXIT=%s\n' "$build_rc"
    printf 'COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc"
  } >> "$artifact"
  [ "$build_rc" -eq 0 ] || return 1
  [ "$smoke_rc" -eq 0 ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R4 基线只删不增 + 豁免键保留
# ---------------------------------------------------------------------------
row_r4() {
  local artifact="$EDIR/R4-baseline.txt" old="$TMP/baseline-old.txt" new="$TMP/baseline-new.txt"
  local added removed present=0

  header "$artifact"
  # 只比数据行：基线的 # 头注释不是键（否则会被计成「删除行」，数字虚高）。
  git show "$COMMIT^:$BASELINE" 2>/dev/null | grep -v '^#' > "$old" \
    || { echo "FAIL: cannot read pre-fix baseline" >> "$artifact"; return 1; }
  [ -s "$old" ] || { echo "FAIL: pre-fix baseline has no data rows" >> "$artifact"; return 1; }
  grep -v '^#' "$BASELINE" > "$new"

  # 键 = file<TAB>message（count 列不参与），与扫描器的基线语义一致。
  cut -f1-2 "$old" | sort -u > "$old.keys"
  cut -f1-2 "$new" | sort -u > "$new.keys"
  added="$(comm -13 "$old.keys" "$new.keys" | grep -c . || true)"
  removed="$(comm -23 "$old.keys" "$new.keys" | grep -c . || true)"

  for m in "${EXEMPT_MESSAGES[@]}"; do
    has_message "$new" "$m" && present=$((present + 1))
  done

  {
    echo "--- git diff --stat $BASELINE"
    git diff --stat -- "$BASELINE" | tail -2
    printf 'BASELINE_ADDED_ROWS=%s\n' "${added:-0}"
    printf 'BASELINE_REMOVED_ROWS=%s\n' "${removed:-0}"
    printf 'EXEMPT_ROWS_PRESENT=%s\n' "$present"
  } >> "$artifact"

  token_is "$artifact" BASELINE_ADDED_ROWS 0 || return 1
  [ "${removed:-0}" -ge 122 ] || return 1
  token_is "$artifact" EXEMPT_ROWS_PRESENT 9 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R5 P2 范围文档（全集 / 冻结 / 零命中登记）
# ---------------------------------------------------------------------------
row_r5() {
  local artifact="$EDIR/R5-scope-doc.txt"
  local p2_lines frozen_lines zero_lines p2_all frozen zero opt_out

  header "$artifact"
  [ -f "$SCOPE_DOC" ] || { echo "FAIL: $SCOPE_DOC missing" >> "$artifact"; return 1; }

  p2_lines="$(grep -cE '^\| P2-[1-4] ' "$SCOPE_DOC" || true)"
  p2_all=0
  [ "${p2_lines:-0}" -ge 4 ] \
    && grep -q '#2797' "$SCOPE_DOC" && grep -q '#2798' "$SCOPE_DOC" \
    && grep -q '#2799' "$SCOPE_DOC" && grep -q '#2827' "$SCOPE_DOC" \
    && grep -qE '^\| \*\*合计\*\*' "$SCOPE_DOC" \
    && grep -qF '325' "$SCOPE_DOC" && grep -qF '499' "$SCOPE_DOC" \
    && p2_all=1

  frozen_lines=0
  for f in "${FROZEN_FILES[@]}"; do
    grep -qF "backend/handlers/$f" "$SCOPE_DOC" && frozen_lines=$((frozen_lines + 1))
  done
  frozen=0
  opt_out=0
  grep -qF '扩围需新 Owner 决策' "$SCOPE_DOC" && opt_out=1
  [ "$frozen_lines" -eq 15 ] && grep -qF '247' "$SCOPE_DOC" && grep -qF '347' "$SCOPE_DOC" && [ "$opt_out" -eq 1 ] && frozen=1

  zero_lines=0
  for f in "${ZERO_HIT_FILES[@]}"; do
    grep -qF "$f" "$SCOPE_DOC" && zero_lines=$((zero_lines + 1))
  done
  zero=0
  [ "$zero_lines" -eq 7 ] && grep -qF '0 unique / 0 occ' "$SCOPE_DOC" && zero=1

  {
    printf 'SCOPE_DOC_P2_ALL=%s\n' "$p2_all"
    printf 'P2_BATCH_ROWS=%s\n' "${p2_lines:-0}"
    printf 'SCOPE_DOC_FROZEN=%s\n' "$frozen"
    printf 'FROZEN_FILE_ROWS=%s\n' "$frozen_lines"
    printf 'SCOPE_DOC_ZERO_HITS=%s\n' "$zero"
    printf 'ZERO_HIT_FILE_ROWS=%s\n' "$zero_lines"
  } >> "$artifact"

  token_is "$artifact" SCOPE_DOC_P2_ALL 1 || return 1
  token_is "$artifact" SCOPE_DOC_FROZEN 1 || return 1
  token_is "$artifact" SCOPE_DOC_ZERO_HITS 1 || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  LAST_ARTIFACT=""
  if "row_$row"; then
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: PASS\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: PASS ($row)"
  else
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: FAIL\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"

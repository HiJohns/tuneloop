#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2799.sh — Evidence Contract executor for #2799 (P2-3 公开端点 ASCII 文案收口).
#
# 用法：bash scripts/verify-2799.sh <r1|r2|r3|r4> [<row> ...]
#
#   r1 → docs/evidence/2799/R1-scan.txt        改前/改后 ASCII 计数 + --check
#   r2 → docs/evidence/2799/R2-tests.txt       受影响用例定向回归
#   r3 → docs/evidence/2799/R3-build.txt       go build ./... + 编译冒烟
#   r4 → docs/evidence/2799/R4-baseline.txt    基线只删不增 + 豁免键保留
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
# 重命令（go build/go test）经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，#2651）。
# 本机 /tmp 是 3.8G tmpfs：TMPDIR/GOCACHE 默认放 $HOME。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="64099ade2779481a9e3a2f990e4d8564cf3d1c31"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2799
EDIR="docs/evidence/$ISSUE"
TMP="$ROOT/tmp/evidence-$ISSUE"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,16p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-4]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r4> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r4> [<row> ...]" >&2
  exit 2
fi

mkdir -p "$EDIR" "$TMP" || exit 2
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

SCANNER="scripts/scan-ascii-messages.sh"
BASELINE="docs/ops/ascii-message-baseline.txt"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

BATCH_FILES=(public.go banner.go mall_image.go)
EXEMPT_MESSAGES=(
  "failed to query pricing config" "instrument id is required"
  "instrument not found" "sn is required"
)
# 本批唯一 CRUD 回归用例（计划 §2 无翻转断言；R2 的 TESTS_PASS=1 要求恰好一个用例）。
TARGET_TEST='^(TestBanner_CRUD)$'

COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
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

# scan_rows <tree-root> <out-file> : 用权威扫描器落 <file>\t<message>\t<count>，不改仓库基线。
scan_rows() {
  ASCII_SCAN_ROOT="$1" ASCII_BASELINE="$2.raw" bash "$SCANNER" --update-baseline > /dev/null 2>&1 || return 1
  grep -v '^#' "$2.raw" > "$2"
}

# batch_totals <rows> : 打印 "unique occ"
batch_totals() {
  awk -F'\t' -v list="${BATCH_FILES[*]}" '
    BEGIN { n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1 }
    ($1 in want) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# non_exempt_totals <rows> : 打印 "unique occ"（去掉 4 个 L1 豁免键）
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

has_message() { awk -F'\t' -v m="$2" '$2==m {f=1} END {exit !f}' "$1"; }

# ---------------------------------------------------------------------------
# R1 文案收口：非豁免纯 ASCII 归零
# ---------------------------------------------------------------------------
row_r1() {
  local artifact="$EDIR/R1-scan.txt" before="$TMP/before-rows.txt" after="$TMP/after-rows.txt"
  local prefix="$TMP/prefix-tree" scan_exit=0
  local b_u b_o a_u a_o e_u rc_before=0 rc_after=0

  header "$artifact"
  rm -rf "$prefix"; mkdir -p "$prefix"
  git archive "$COMMIT^" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$prefix" || {
    echo "FAIL: cannot materialise pre-fix tree from $COMMIT^" >> "$artifact"; return 1; }

  # 两次全仓扫描互不依赖，并行跑（扫描器逐行 fork grep，单次约 2-3 分钟）。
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

  token_is "$artifact" BATCH_FILES 3 || return 1
  token_is "$artifact" BEFORE_UNIQUE 25 || return 1
  token_is "$artifact" BEFORE_OCC 45 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_UNIQUE 0 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_OCC 0 || return 1
  token_is "$artifact" EXEMPT_UNIQUE 4 || return 1
  token_is "$artifact" SCAN_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R2 受影响用例定向回归
# ---------------------------------------------------------------------------
row_r2() {
  local artifact="$EDIR/R2-tests.txt" log="$TMP/r2-tests.log"
  local rc=0 runs passes

  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run "$TARGET_TEST" -count=1 -v ) > "$log" 2>&1
  rc=$?
  runs="$(grep -cE '^=== RUN +(Test|Example)' "$log" || true)"
  passes="$(grep -cE '^ *--- PASS: ' "$log" || true)"
  { echo "--- go test ./handlers -run $TARGET_TEST"; tail -20 "$log"; } >> "$artifact"
  printf 'TESTS_RUN=%s\n' "${runs:-0}" >> "$artifact"
  printf 'TESTS_PASS=%s\n' "${passes:-0}" >> "$artifact"
  printf 'GO_TEST_EXIT=%s\n' "$rc" >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${runs:-0}" -ge 1 ] || return 1
  grep -q -- '--- PASS: TestBanner_CRUD' "$log" || return 1
  token_is "$artifact" TESTS_PASS 1 || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  [ "${runs:-0}" -ge 1 ] || return 1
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
  [ "${removed:-0}" -ge 21 ] || return 1
  token_is "$artifact" EXEMPT_ROWS_PRESENT 4 || return 1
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

#!/usr/bin/env bash
# verify-2657.sh — Evidence Contract 执行器（#2657，A 口径：no-mirror 登记）。
#
# 用法：bash scripts/verify-2657.sh <r3|r6|r7>
#
#   r3  docs/evidence/2657/R3-no-mirror-registry.txt  登记闭环（清洁树）+ 三组负例
#   r6  docs/evidence/2657/R6-go-build.txt            注释改动不破坏编译与格式
#   r7  docs/evidence/<ISSUE>/R1-nomirror-removal-negative.txt
#       删除既有 no-mirror 登记行 → 门禁 fail-loud（绿样 + 红样成对）。
#       **#2661 校正**：#2657 R1 的旧负例措辞「从 REGISTRY_ROLE 删掉 user_cache.go
#       行」不可执行——user_cache.go 从未进入 REGISTRY_ROLE（这正是 develop 变红
#       的原因），删不存在的行是 no-op。可执行负例 = 删 REGISTRY_ROLE_NO_MIRROR 行。
#       依赖提示：r7 用 python3 定位 `REGISTRY_ROLE_NO_MIRROR="$(cat <<'TSV'` 与
#       结束锚点 `TSV`；若 verify-2647.sh 改用 `read -r -d ''` 等写法，r7 必须同步。
#
# 设计约束（与 #2653 D7 同口径）：扫描/门禁判定的唯一来源是
# scripts/verify-2647.sh 的 scan_sites / gate_run。本脚本只做三件事：
#   1) ISSUE_OVERRIDE=2657 的 provenance（build/commit/dirty/tree）；
#   2) 用例编排（r3：清洁树 + 未登记注入树 + 两份登记漂移副本；r6：构建与格式）；
#   3) 按 Accepted Plan 的 Evidence Contract 逐 token 断言。
# 禁止在此复制任何形态识别或门禁判定逻辑（否则判定会分叉）。
#
# 每个 artifact 首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix 完整哈希> # dirty=<bool>
# 次行为 # tree=<HEAD>，随后是可 grep 的 TOKEN=VALUE 断言行。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="675470c1947ee8ecde0c7000592e40a3123e4349"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE="${ISSUE_OVERRIDE:-2657}"
EDIR="docs/evidence/$ISSUE"
WORK="$ROOT/tmp/evidence-$ISSUE"
BASE="$ROOT/scripts/verify-2647.sh"
HANDLERS_TREE="backend/handlers"
mkdir -p "$EDIR" "$WORK"

export PATH="/usr/local/go/bin:$PATH"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"

resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$ISSUE" "2657")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  printf '# build=%s # commit=%s # dirty=%s\n# tree=%s\n' \
    "$BUILD" "$COMMIT" "$(dirty_flag)" "$HEAD_SHA" > "$artifact"
}

token_of() { sed -n "s/^$2=//p" "$1" 2>/dev/null | tail -1; }

# gate <root> <out-tokens> [script]：跑唯一门禁实现，返回其 exit code。
# 明细（SITE/NO_MIRROR 段）写到 <out>.detail，便于 artifact 留痕。
gate() { # <root> <out> [script]
  local root="$1" out="$2" script="${3:-$BASE}"
  ISSUE_OVERRIDE="$ISSUE" bash "$script" _gate "$root" "$HANDLERS_TREE" "$out.detail" > "$out" 2>&1
}

# insert_nomirror_row <script> <row>：在 no-mirror 登记表首行前插入一行（漂移副本）。
insert_nomirror_row() {
  python3 - "$1" "$2" <<'PY'
import sys

path, row = sys.argv[1], sys.argv[2].replace('\\t', '\t')
src = open(path, encoding='utf-8').read()
marker = "REGISTRY_ROLE_NO_MIRROR=\"$(cat <<'TSV'\n"
idx = src.index(marker) + len(marker)
open(path, 'w', encoding='utf-8').write(src[:idx] + row + '\n' + src[idx:])
PY
}

# remove_nomirror_row <script> <path>：删除 no-mirror 登记表中 path 命中的行，打印删除行数。
# 锚点缺失（here-doc 结构被改写）→ python3 抛异常 → 非 0 退出；调用方必须判红，
# 禁止「删 0 行仍报 PASS」。
remove_nomirror_row() {
  python3 - "$1" "$2" <<'PY'
import sys

path, target = sys.argv[1], sys.argv[2]
src = open(path, encoding='utf-8').read()
marker = "REGISTRY_ROLE_NO_MIRROR=\"$(cat <<'TSV'\n"
end_marker = "\nTSV\n)\""
start = src.index(marker) + len(marker)
end = src.index(end_marker, start)
body = src[start:end + 1]
lines = body.split('\n')
if lines and lines[-1] == '':
    lines = lines[:-1]
kept = [line for line in lines if line.split('\t')[0] != target]
removed = len(lines) - len(kept)
out = src[:start] + '\n'.join(kept) + ('\n' if kept else '') + src[end + 1:]
open(path, 'w', encoding='utf-8').write(out)
print(removed)
PY
}

ROW="${1:-}"
case "$ROW" in
  r3|r6|r7) ;;
  *)
    echo "usage: $0 <r3|r6|r7>" >&2
    exit 2
    ;;
esac

rc=0
case "$ROW" in
  r3) ARTIFACT="$EDIR/R3-no-mirror-registry.txt" ;;
  r6) ARTIFACT="$EDIR/R6-go-build.txt" ;;
  r7) ARTIFACT="$EDIR/R1-nomirror-removal-negative.txt" ;;
esac

# ---------------------------------------------------------------------- R3
# 闭环：清洁树上登记生效（EXEMPT=1，其余闭环 token=0）；三组负例证明
# 「豁免按站点生效、登记腐烂判红」—— 不是全局静音，也不是空 reason 放行。
row_r3() {
  local artifact="$ARTIFACT" local_rc=0

  # --- 1) 清洁树基线 ---------------------------------------------------
  local base_tokens="$WORK/r3-baseline-tokens.txt"
  gate "$ROOT" "$base_tokens"
  local base_rc=$?
  local base_exempt base_unlinked base_stale base_noreason base_conflict
  base_exempt="$(token_of "$base_tokens" NO_MIRROR_REGISTRY_EXEMPT)"
  base_unlinked="$(token_of "$base_tokens" NO_MIRROR_REGISTRY_UNLINKED)"
  base_stale="$(token_of "$base_tokens" NO_MIRROR_REGISTRY_STALE)"
  base_noreason="$(token_of "$base_tokens" NO_MIRROR_REGISTRY_NO_REASON)"
  base_conflict="$(token_of "$base_tokens" NO_MIRROR_REGISTRY_CONFLICT)"
  {
    echo "NOMIRROR_BASELINE_EXIT=$base_rc"
    echo "NO_MIRROR_REGISTRY_EXEMPT=$base_exempt"
    echo "NO_MIRROR_REGISTRY_UNLINKED=$base_unlinked"
    echo "NO_MIRROR_REGISTRY_STALE=$base_stale"
    echo "NO_MIRROR_REGISTRY_NO_REASON=$base_noreason"
    echo "NO_MIRROR_REGISTRY_CONFLICT=$base_conflict"
    echo "NOMIRROR_REGISTRY_SITES=$(grep -c '^NO_MIRROR ' "$base_tokens.detail" 2>/dev/null || true)"
  } >> "$artifact"
  [ "$base_rc" = "0" ] || local_rc=1
  [ "$base_exempt" = "1" ] || local_rc=1
  if [ "$base_unlinked" != "0" ] || [ "$base_stale" != "0" ] \
     || [ "$base_noreason" != "0" ] || [ "$base_conflict" != "0" ]; then
    local_rc=1
  fi

  # --- 2) 负例 A：未登记的同形态写点（inline-map-literal，无镜像）-------
  # 证明豁免只按站点生效：已登记站点仍 EXEMPT=1，未登记站点照样判红。
  local injsrc="$WORK/inj-unregistered-nomirror"
  rm -rf "$injsrc"
  mkdir -p "$injsrc/$HANDLERS_TREE"
  cp backend/handlers/*.go "$injsrc/$HANDLERS_TREE/"
  cat > "$injsrc/$HANDLERS_TREE/zz_unregistered_nomirror_2657.go" <<'GO'
package handlers

import (
	"gorm.io/gorm"

	"tuneloop/backend/models"
)

// Synthetic negative control (#2657 R3): same shape as the registered
// no-mirror site but NOT registered, so the gate must stay red for it.
func zzUnregisteredNoMirror2657(db *gorm.DB, userID string, roleVar string) {
	_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{
		"role": roleVar,
	})
}
GO
  local inj_tokens="$WORK/r3-inj-tokens.txt"
  gate "$injsrc" "$inj_tokens"
  local inj_rc=$?
  local inj_ram inj_exempt
  inj_ram="$(token_of "$inj_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  inj_exempt="$(token_of "$inj_tokens" NO_MIRROR_REGISTRY_EXEMPT)"
  {
    echo "INJ_UNREGISTERED_EXIT=$inj_rc"
    echo "INJ_UNREGISTERED_RAM=$inj_ram"
    echo "INJ_UNREGISTERED_EXEMPT=$inj_exempt"
    echo "INJ_UNREGISTERED_UNREG=$(token_of "$inj_tokens" ROLE_SITES_UNREGISTERED)"
  } >> "$artifact"
  [ "$inj_rc" = "1" ] || local_rc=1
  [ "$inj_ram" = "1" ] || local_rc=1
  [ "$inj_exempt" = "1" ] || local_rc=1

  # --- 3) 负例 B：登记漂移（登记键在扫描面上不存在）→ _UNLINKED -------
  local drift_script="$WORK/drift-unlinked/scripts/verify-2647.sh"
  mkdir -p "$(dirname "$drift_script")"
  cp "$BASE" "$drift_script"
  insert_nomirror_row "$drift_script" \
    'backend/handlers/zz_ghost_2657.go\tinline-map-literal\t1\tdrift-unlinked-2657 (registered site does not exist)'
  local drift_unlinked_tokens="$WORK/r3-drift-unlinked-tokens.txt"
  gate "$ROOT" "$drift_unlinked_tokens" "$drift_script"
  local drift_unlinked_rc=$?
  local drift_unlinked
  drift_unlinked="$(token_of "$drift_unlinked_tokens" NO_MIRROR_REGISTRY_UNLINKED)"
  {
    echo "DRIFT_UNLINKED_EXIT=$drift_unlinked_rc"
    echo "DRIFT_UNLINKED=$drift_unlinked"
  } >> "$artifact"
  [ "$drift_unlinked_rc" = "1" ] || local_rc=1
  [ "$drift_unlinked" = "1" ] || local_rc=1

  # --- 4) 负例 C：空 reason 登记（无效登记）→ _NO_REASON --------------
  local no_reason_script="$WORK/drift-no-reason/scripts/verify-2647.sh"
  mkdir -p "$(dirname "$no_reason_script")"
  cp "$BASE" "$no_reason_script"
  insert_nomirror_row "$no_reason_script" \
    'backend/handlers/user_cache.go\tinline-map-literal\t1\t'
  local no_reason_tokens="$WORK/r3-no-reason-tokens.txt"
  gate "$ROOT" "$no_reason_tokens" "$no_reason_script"
  local no_reason_rc=$?
  local no_reason
  no_reason="$(token_of "$no_reason_tokens" NO_MIRROR_REGISTRY_NO_REASON)"
  {
    echo "DRIFT_NO_REASON_EXIT=$no_reason_rc"
    echo "DRIFT_NO_REASON=$no_reason"
  } >> "$artifact"
  [ "$no_reason_rc" = "1" ] || local_rc=1
  [ "$no_reason" = "1" ] || local_rc=1

  local cases_pass=0
  if [ "$inj_rc" = "1" ] && [ "$drift_unlinked_rc" = "1" ] && [ "$no_reason_rc" = "1" ]; then
    cases_pass=3
  fi
  echo "NOMIRROR_CASES_PASS=$cases_pass" >> "$artifact"
  [ "$cases_pass" = "3" ] || local_rc=1

  return "$local_rc"
}

# ---------------------------------------------------------------------- R6
# 只加注释，不得影响编译与格式；解析负例证明 gofmt 面不是恒 0。
row_r6() {
  local artifact="$ARTIFACT" local_rc=0 log="$WORK/r6-go-build.log"

  ( cd backend && run_heavy go build ./... ) > "$log" 2>&1
  local build_rc=$?
  {
    echo "GO_BUILD_CMD=cd backend && go build ./..."
    echo "GO_BUILD_EXIT=$build_rc"
  } >> "$artifact"
  cat "$log" >> "$artifact"
  [ "$build_rc" = "0" ] || local_rc=1

  local fmt_diff
  fmt_diff="$(gofmt -l backend/handlers/user_cache.go 2>/dev/null | wc -l | tr -d ' ')"
  echo "GOFMT_DIFF=$fmt_diff" >> "$artifact"
  [ "$fmt_diff" = "0" ] || local_rc=1

  local broken="$WORK/broken_user_cache_2657.go" parse_neg=0
  python3 - "$ROOT/backend/handlers/user_cache.go" "$broken" <<'PY'
import sys

src = open(sys.argv[1], encoding='utf-8').read()
idx = src.rstrip().rfind('}')
open(sys.argv[2], 'w', encoding='utf-8').write(src[:idx] + src[idx + 1:])
PY
  if ! gofmt -e "$broken" > /dev/null 2>&1; then parse_neg=1; fi
  echo "GO_PARSE_NEGATIVE=$parse_neg" >> "$artifact"
  [ "$parse_neg" = "1" ] || local_rc=1

  return "$local_rc"
}

# ---------------------------------------------------------------------- R7
# #2661：「删除既有 no-mirror 登记行 → 门禁 fail-loud」的可执行负例。
# 绿样与红样跑**同一份门禁、同一棵树**，唯一差异是副本脚本里
# `backend/handlers/user_cache.go` 的 no-mirror 登记行被删掉（1 → 0）。
# 判定逻辑零复制：两次都经 verify-2647.sh 的 gate_run。
row_r7() {
  local artifact="$ARTIFACT" local_rc=0

  # --- 1) 绿样：未改动的登记表 -----------------------------------------
  local green_tokens="$WORK/r7-green-tokens.txt"
  gate "$ROOT" "$green_tokens"
  local green_rc=$?
  local green_exempt
  green_exempt="$(token_of "$green_tokens" NO_MIRROR_REGISTRY_EXEMPT)"

  # --- 2) 红样：副本删除 user_cache.go 的 no-mirror 登记行 --------------
  local red_script="$WORK/r7-nomirror-removal/scripts/verify-2647.sh"
  rm -rf "$WORK/r7-nomirror-removal"
  mkdir -p "$(dirname "$red_script")"
  cp "$BASE" "$red_script"
  local removed
  removed="$(remove_nomirror_row "$red_script" 'backend/handlers/user_cache.go')"
  local rm_rc=$?
  if [ "$rm_rc" != "0" ]; then
    echo "R7_REMOVED_ROWS=ANCHOR_MISSING"
    echo "R7_REMOVED_ROWS=ANCHOR_MISSING" >> "$artifact"
    return 2
  fi

  local red_tokens="$WORK/r7-red-tokens.txt"
  gate "$ROOT" "$red_tokens" "$red_script"
  local red_rc=$?
  local red_enum red_unreg red_ram red_exempt
  red_enum="$(token_of "$red_tokens" ROLE_SITES_ENUM)"
  red_unreg="$(token_of "$red_tokens" ROLE_SITES_UNREGISTERED)"
  red_ram="$(token_of "$red_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  red_exempt="$(token_of "$red_tokens" NO_MIRROR_REGISTRY_EXEMPT)"

  # 归因：转红必须来自被删登记的站点，而不是无关 token。
  local red_detail="$red_tokens.detail" assert_unreg=0 assert_ram=0
  if grep -q '^ASSERT_FAIL: ROLE_SITES_UNREGISTERED=backend/handlers/user_cache.go ' "$red_detail" 2>/dev/null; then
    assert_unreg=1
  fi
  if grep -q '^ASSERT_FAIL: ROLE_ASSIGN_WITHOUT_MIRROR backend/handlers/user_cache.go:' "$red_detail" 2>/dev/null; then
    assert_ram=1
  fi

  # --- 3) 默认口径守卫：ISSUE 默认值仍为 2657 --------------------------
  local default_issue
  default_issue="$(grep -c '^ISSUE="${ISSUE_OVERRIDE:-2657}"$' "$ROOT/scripts/verify-2657.sh" 2>/dev/null || true)"
  default_issue="${default_issue:-0}"

  {
    echo "R7_GREEN_EXIT=$green_rc"
    echo "R7_GREEN_EXEMPT=$green_exempt"
    echo "R7_REMOVED_ROWS=$removed"
    echo "R7_RED_EXIT=$red_rc"
    echo "R7_RED_ROLE_SITES_ENUM=$red_enum"
    echo "R7_RED_UNREGISTERED=$red_unreg"
    echo "R7_RED_RAM=$red_ram"
    echo "R7_RED_EXEMPT=$red_exempt"
    echo "R7_RED_ASSERT_UNREGISTERED=$assert_unreg"
    echo "R7_RED_ASSERT_RAM=$assert_ram"
    echo "R7_DEFAULT_ISSUE_2657=$default_issue"
  } >> "$artifact"

  [ "$green_rc" = "0" ] || local_rc=1
  [ "$green_exempt" = "1" ] || local_rc=1
  [ "$removed" = "1" ] || local_rc=1
  [ "$red_rc" = "1" ] || local_rc=1
  [ "$red_enum" = "9" ] || local_rc=1
  [ "$red_unreg" = "1" ] || local_rc=1
  [ "$red_ram" = "1" ] || local_rc=1
  [ "$red_exempt" = "0" ] || local_rc=1
  [ "$assert_unreg" = "1" ] || local_rc=1
  [ "$assert_ram" = "1" ] || local_rc=1
  [ "$default_issue" = "1" ] || local_rc=1

  return "$local_rc"
}

header "$ARTIFACT"
"row_$ROW" || rc=$?
echo "EXIT=$rc" >> "$ARTIFACT"

if [ "$rc" = "0" ]; then echo "$ROW: PASS"; else echo "$ROW: FAIL"; fi
exit "$rc"

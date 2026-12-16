#!/usr/bin/env bash
# verify-3004.sh — Evidence Contract 执行器（#3004 浏览放行基础层）。
#
# 用法：bash scripts/verify-3004.sh <r1|r2|r3|r4>
#
#   r1 → docs/evidence/3004/R1-guard-no-redirect.txt （useIdentityGuard 五状态零导航 + 仍写缓存）
#   r2 → docs/evidence/3004/R2-api-40310.txt         （request() 抛码 / apiFetch() 原样返回，均不 redirect）
#   r3 → docs/evidence/3004/R3-h5-guard.txt          （App-H5 ProtectedRoute 源码守卫 + 两条注入负例）
#   r4 → docs/evidence/3004/R4-docs.txt              （features.md / api.md 口径）
#
# 每份产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`
# 其余行为可 grep 的 TOKEN=VALUE 断言行 + `# RESULT=PASS`；dirty=true 判失败。
# 重命令（vitest 定向跑）经 scripts/heavy-run.sh（host 锁，#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="1d7d71aa1cafcf276d49c2a2ac1d9686cb3fc493"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=3004
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-3004.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

FIX_REF="${FIX_REF:-}"
if [ -z "$FIX_REF" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
[ -n "$FIX_REF" ] || FIX_REF="$(git rev-parse HEAD)"
COMMIT="$(git rev-parse "$FIX_REF")"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
BASE_REF="${BASE_REF:-origin/develop}"
TEST_FILE="scripts/page-smoke/identity-browse-3004.test.jsx"

mkdir -p "$EDIR" "$SCRATCH"

NODE_BIN=""
for cand in "$HOME/.nvm/versions/node/v22.23.5/bin" "$HOME/.nvm/versions/node/v22.22.3/bin"; do
  if [ -x "$cand/node" ]; then NODE_BIN="$cand"; break; fi
done
if [ -z "$NODE_BIN" ]; then
  echo "RISK:no-node-v22" >&2
  exit 2
fi
export PATH="$NODE_BIN:$PATH"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-3600}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() {
  mkdir -p "$(dirname "$1")"
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$1"
}

token_is() { grep -Fxq "$2=$3" "$1"; }

finish() {
  local artifact="$1" row="$2" fails="$3"
  if [ "$fails" = "0" ] && [ "$(dirty_flag)" = "false" ]; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    echo "RESULT: PASS"
    return 0
  fi
  printf '# RESULT=FAIL (FAIL=%s dirty=%s)\n' "$fails" "$(dirty_flag)" >> "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  echo "RESULT: FAIL"
  return 1
}

collect_tokens() { # <artifact> <log> <prefix>
  grep -oE "${3}_[A-Z0-9_]+=[^[:space:]]+" "$2" 2>/dev/null | sort -u >> "$1" || true
}

assert_token() { # <artifact> <token> <expected> <fails>
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then echo "$fails"; else echo $((fails + 1)); fi
}

# ---------------------------------------------------------------- R3 guard
# ProtectedRoute 是 App-H5.jsx 内的私有组件 → 源码守卫（Decision Lock D6）。
idblocked_hits() { grep -c 'idBlocked' "$1" 2>/dev/null || true; }
face_verify_redirect_hits() {
  grep -cE "redirect\(\s*['\"\`](/face-verify|/pages-weapp/face-verify/index)" "$1" 2>/dev/null || true
}
token_check_kept() {
  if grep -q 'const token = getToken()' "$1" && grep -q 'if (!token && !publicRoutes.includes(location))' "$1"; then
    echo 1
  else
    echo 0
  fi
}
# guard_red <file> → 0（红：仍存在核身跳转） / 1（绿：无核身跳转）
guard_green() {
  local hits reds
  hits="$(idblocked_hits "$1")"
  reds="$(face_verify_redirect_hits "$1")"
  [ "${hits:-0}" = "0" ] && [ "${reds:-0}" = "0" ]
}

# ---------------------------------------------------------------- rows
row_r1() {
  local artifact="$EDIR/R1-guard-no-redirect.txt" log="$SCRATCH/r1.log"
  header "$artifact"
  ( cd frontend-mobile && run_heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'R1-' ) > "$log" 2>&1
  local rc=$? fails=0
  collect_tokens "$artifact" "$log" 'GUARD'
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" GUARD_STATUSES 5 "$fails")"
  fails="$(assert_token "$artifact" GUARD_REDIRECTS 0 "$fails")"
  fails="$(assert_token "$artifact" GUARD_CACHE_WRITTEN 5 "$fails")"
  fails="$(assert_token "$artifact" GUARD_NETWORK_SAFE 1 "$fails")"
  finish "$artifact" R1 "$fails"
}

row_r2() {
  local artifact="$EDIR/R2-api-40310.txt" log="$SCRATCH/r2.log"
  header "$artifact"
  ( cd frontend-mobile && run_heavy npx vitest run --config vitest.config.js "$TEST_FILE" -t 'R2-' ) > "$log" 2>&1
  local rc=$? fails=0
  collect_tokens "$artifact" "$log" 'API'
  collect_tokens "$artifact" "$log" 'REQ'
  collect_tokens "$artifact" "$log" 'FETCH'
  [ "$rc" = "0" ] || fails=$((fails + 1))
  fails="$(assert_token "$artifact" API_REDIRECTS 0 "$fails")"
  fails="$(assert_token "$artifact" REQ_THROWS_40310 1 "$fails")"
  fails="$(assert_token "$artifact" REQ_KEEPS_REASONS 1 "$fails")"
  fails="$(assert_token "$artifact" FETCH_RETURNS_40310 1 "$fails")"
  finish "$artifact" R2 "$fails"
}

row_r3() {
  local artifact="$EDIR/R3-h5-guard.txt" fails=0
  local apph5="$ROOT/frontend-mobile/src/App-H5.jsx"
  header "$artifact"

  local hits reds kept
  hits="$(idblocked_hits "$apph5")"
  reds="$(face_verify_redirect_hits "$apph5")"
  kept="$(token_check_kept "$apph5")"
  printf 'APPH5_IDBLOCKED_HITS=%s\n' "${hits:-0}" >> "$artifact"
  printf 'APPH5_FACE_VERIFY_REDIRECT=%s\n' "${reds:-0}" >> "$artifact"
  printf 'APPH5_TOKEN_CHECK_KEPT=%s\n' "$kept" >> "$artifact"
  [ "${hits:-0}" = "0" ] || fails=$((fails + 1))
  [ "${reds:-0}" = "0" ] || fails=$((fails + 1))
  [ "$kept" = "1" ] || fails=$((fails + 1))

  # 注入负例 1：BASE_REF 的修前文件（含 idBlocked + 核身 redirect）必须判红
  local naive="$SCRATCH/r3-naive.jsx" naive_red=0
  git show "${BASE_REF}:frontend-mobile/src/App-H5.jsx" > "$naive" 2>/dev/null || true
  if [ -s "$naive" ] && ! guard_green "$naive"; then naive_red=$((naive_red + 1)); fi

  # 注入负例 2：删掉 idBlocked 分支但保留核身 redirect 片段 → 必须判红
  local sneaky="$SCRATCH/r3-sneaky.jsx" sneaky_red=0
  cp "$apph5" "$sneaky"
  printf "\nfunction _leak() { navigation.redirect('/face-verify') }\n" >> "$sneaky"
  if ! guard_green "$sneaky"; then sneaky_red=$((sneaky_red + 1)); fi

  # 两条注入负例都必须判红（合并为合同里的单一 token，保持 5 行产物）
  local naive_all_red=0
  if [ "$naive_red" = "1" ] && [ "$sneaky_red" = "1" ]; then naive_all_red=1; fi
  printf 'APPH5_NAIVE_REDIRECT_RED=%s\n' "$naive_all_red" >> "$artifact"
  [ "$naive_all_red" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R3 "$fails"
}

row_r4() {
  local artifact="$EDIR/R4-docs.txt" fails=0
  local feats="$ROOT/docs/spec/features.md" apidoc="$ROOT/docs/spec/api/api.md"
  header "$artifact"

  local no_pull=0 browse=0 api_no_redirect=0
  if ! grep -q '全局拉回' "$feats"; then no_pull=1; fi
  if grep -q '浏览/加购全程放行' "$feats" && grep -q '不能下单，不是不能浏览' "$feats"; then browse=1; fi
  if grep -q '不得\*\*因 `40310` 触发全局跳转' "$apidoc" && grep -q 'pending_orders' "$apidoc"; then api_no_redirect=1; fi

  printf 'DOC_NO_GLOBAL_PULLBACK=%s\n' "$no_pull" >> "$artifact"
  printf 'DOC_BROWSE_ALLOWED=%s\n' "$browse" >> "$artifact"
  printf 'DOC_API_NO_GLOBAL_REDIRECT=%s\n' "$api_no_redirect" >> "$artifact"
  [ "$no_pull" = "1" ] || fails=$((fails + 1))
  [ "$browse" = "1" ] || fails=$((fails + 1))
  [ "$api_no_redirect" = "1" ] || fails=$((fails + 1))
  finish "$artifact" R4 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac

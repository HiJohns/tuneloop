#!/usr/bin/env bash
# verify-2998.sh — Evidence Contract 执行器（#2998 PC 顾客域下单身份门控可达性）。
#
# 用法：bash scripts/verify-2998.sh <r1|r2|r3|r4|r5>
#
#   r1 → docs/evidence/2998/R1-staff-role.txt   （PC 身份判据真值表，node --test 纯函数）
#   r2 → docs/evidence/2998/R2-wiring.txt       （页面接线守卫 + 两条注入负例 + BASE_REF 修前锚点）
#   r3 → docs/evidence/2998/R3-message.txt      （40312 文案可达 + PC/mobile 逐字一致）
#   r4 → docs/evidence/2998/R4-docs.txt         （ui.md §3.30 门控口径）
#   r5 → docs/evidence/2998/R5-lint-build.txt   （改动文件 eslint + PC 生产构建）
#
# 每份产物首行：`# build=1.0.<fix 短码> # commit=<fix 完整 sha> # dirty=<true|false>`
# 其余行为可 grep 的 TOKEN=VALUE 断言行 + `# RESULT=PASS`。
# 证据必须在 fix commit **之后**生成；dirty=true 判失败。
# 重命令（npm run build）经 scripts/heavy-run.sh（host 锁，#2651）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="86e63f0a315aeef97d658572a4ee81cd6af0b50f"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2998
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5) ;;
  *)
    echo "Usage: bash scripts/verify-2998.sh r1|r2|r3|r4|r5" >&2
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

mkdir -p "$EDIR" "$SCRATCH"

# ---- Node 22（PC 测试与构建链；缺失不假绿） --------------------------------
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

header() { # <artifact>
  mkdir -p "$(dirname "$1")"
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)" > "$1"
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Fxq "$2=$3" "$1"
}

finish() { # <artifact> <row-token> <fails>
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

# collect_tokens <artifact> <log> <prefix> — 提取 node --test 输出里的 TOKEN=VALUE
# （TAP reporter 会给 console.log 加 `# ` 前缀，故用 -o 抽取而非行首匹配）。
collect_tokens() {
  local artifact="$1" log="$2" prefix="$3"
  grep -oE "${prefix}_[A-Z0-9_]+=[^[:space:]]+" "$log" 2>/dev/null | sort -u >> "$artifact" || true
}

assert_row() { # <artifact> <token> <expected>  → echoes fail count
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then
    echo "$fails"
  else
    echo $((fails + 1))
  fi
}

# ---------------------------------------------------------------- r1
row_r1() {
  local artifact="$EDIR/R1-staff-role.txt" log="$SCRATCH/r1.log"
  header "$artifact"
  ( cd frontend-pc && node --test tests/staffRole-2998.test.mjs ) > "$log" 2>&1
  local rc=$?
  printf 'R1_TEST_EXIT=%s\n' "$rc" >> "$artifact"
  collect_tokens "$artifact" "$log" 'R1'
  local fails=0
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in R1_STAFF_OID=1 R1_STAFF_TID=1 R1_STAFF_ROLE=1 R1_STAFF_OWNER=1 \
              R1_CUSTOMER_USER=0 R1_NO_ROLE_NO_ORG=0 R1_GUEST=0 R1_MALFORMED=0 R1_NULL_TOKEN=0; do
    fails="$(assert_row "$artifact" "${pair%%=*}" "${pair##*=}" "$fails")"
  done
  finish "$artifact" R1 "$fails"
}

# ---------------------------------------------------------------- r2
row_r2() {
  local artifact="$EDIR/R2-wiring.txt" log="$SCRATCH/r2.log"
  header "$artifact"
  ( cd frontend-pc && BASE_REF="$BASE_REF" node --test tests/staffOrderGateWiring-2998.test.mjs ) > "$log" 2>&1
  local rc=$?
  printf 'R2_TEST_EXIT=%s\n' "$rc" >> "$artifact"
  printf 'R2_BASE_REF=%s\n' "$BASE_REF" >> "$artifact"
  collect_tokens "$artifact" "$log" 'R2'
  local fails=0
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in R2_BASE_LACKS_STAFF_GATE=1 R2_BASE_LACKS_RESOLVER=1 R2_IMPORT_ROLE_UTIL=1 \
              R2_TOKEN_SOURCE=1 R2_HINT_SOURCE_CODE_MAP=1 R2_BUTTON_DISABLED_BY_STAFF=1 \
              R2_HINT_ELEMENT=1 R2_HANDLER_GUARD_BEFORE_POST=1 R2_CATCH_USES_RESOLVER=1 \
              R2_BARE_GENERIC_GONE=1 R2_NAIVE_PREFIX_RED=1 R2_HINT_REMOVED_RED=1; do
    fails="$(assert_row "$artifact" "${pair%%=*}" "${pair##*=}" "$fails")"
  done
  finish "$artifact" R2 "$fails"
}

# ---------------------------------------------------------------- r3
row_r3() {
  local artifact="$EDIR/R3-message.txt" log="$SCRATCH/r3.log"
  header "$artifact"
  ( cd frontend-pc && node --test tests/staffOrderMessage-2998.test.mjs ) > "$log" 2>&1
  local rc=$?
  printf 'R3_TEST_EXIT=%s\n' "$rc" >> "$artifact"
  collect_tokens "$artifact" "$log" 'R3'
  local fails=0
  [ "$rc" = "0" ] || fails=$((fails + 1))
  for pair in R3_403_IS_APIERROR=1 R3_MESSAGE_EQUALS_CODE_MAP=1 R3_MESSAGE_NOT_GENERIC=1 \
              R3_PC_MOBILE_PARITY=1 R3_ASCII_NOT_LEAKED=1; do
    fails="$(assert_row "$artifact" "${pair%%=*}" "${pair##*=}" "$fails")"
  done
  finish "$artifact" R3 "$fails"
}

# ---------------------------------------------------------------- r4
row_r4() {
  local artifact="$EDIR/R4-docs.txt" ui="$ROOT/docs/spec/ui/ui.md" fails=0
  header "$artifact"
  local gate=0 hint=0 nogeneric=0
  if grep -q '^### 3\.30 PC 顾客域下单身份门控' "$ui" \
     && grep -q 'IsStaffContext' "$ui" \
     && grep -q 'GUEST' "$ui" \
     && grep -q 'oid' "$ui"; then gate=1; fi
  grep -q 'ERROR_CODE_MAP\[40312\]' "$ui" && hint=1
  if grep -q 'userFacingErrorMessage' "$ui" && grep -q '禁止' "$ui" && grep -q '固定串' "$ui"; then nogeneric=1; fi
  printf 'R4_UI_SPEC_STAFF_GATE=%s\n' "$gate" >> "$artifact"
  printf 'R4_UI_SPEC_HINT_CODE=%s\n' "$hint" >> "$artifact"
  printf 'R4_UI_SPEC_NO_BARE_GENERIC=%s\n' "$nogeneric" >> "$artifact"
  [ "$gate" = "1" ] || fails=$((fails + 1))
  [ "$hint" = "1" ] || fails=$((fails + 1))
  [ "$nogeneric" = "1" ] || fails=$((fails + 1))
  printf 'R4_DOC_EXIT=%s\n' "$fails" >> "$artifact"
  finish "$artifact" R4 "$fails"
}

# ---------------------------------------------------------------- r5
row_r5() {
  local artifact="$EDIR/R5-lint-build.txt" fails=0
  local esl_json="$SCRATCH/r5-eslint.json" build_log="$SCRATCH/r5-build.log"
  header "$artifact"

  ( cd frontend-pc && npx eslint --format json \
      src/utils/role.js src/services/api.js src/pages/InstrumentDetailUser.jsx ) > "$esl_json" 2> "$SCRATCH/r5-eslint.err"
  local esl_errors
  esl_errors="$(node -e 'const fs=require("fs");let n=0;try{const a=JSON.parse(fs.readFileSync(process.argv[1],"utf8"));for(const f of a)n+=f.errorCount||0}catch(e){n=-1}console.log(n)' "$esl_json" 2>/dev/null || echo -1)"
  printf 'R5_ESLINT_ERRORS=%s\n' "$esl_errors" >> "$artifact"
  [ "$esl_errors" = "0" ] || fails=$((fails + 1))

  ( cd frontend-pc && run_heavy npm run build ) > "$build_log" 2>&1
  local build_rc=$?
  printf 'R5_BUILD_EXIT=%s\n' "$build_rc" >> "$artifact"
  [ "$build_rc" = "0" ] || fails=$((fails + 1))

  local index=0
  [ -f "$ROOT/frontend-pc/dist/index.html" ] && index=1
  printf 'R5_BUILD_INDEX=%s\n' "$index" >> "$artifact"
  [ "$index" = "1" ] || fails=$((fails + 1))

  finish "$artifact" R5 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
  r5) row_r5 ;;
esac

#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3031.sh — 证据生成器（#3031 page-smoke 基线红）
#
# 口径（Accepted Plan Rev 1）：
#   - 根因 = 夹具令牌与页面角色域不符：setup.js 的全局令牌是员工（makeToken），
#     而下单页属顾客域（#2964 员工门控会渲染 checkout-staff-blocked）。
#   - 修法 = 只在目标文件显式声明顾客令牌（customerToken），断言零修改（D3）。
#   - 守卫 = setup.js 全局员工令牌与页面员工门控都不得弱化（D2/D3）。
#
# 用法：bash scripts/verify-3031.sh <r1|r2|r3>
#   r1 docs/evidence/3031/R1-target-green.txt  目标文件转绿（5 个 token）
#   r2 docs/evidence/3031/R2-neighbors.txt     相邻 4 个 page-smoke 文件不回归
#   r3 docs/evidence/3031/R3-guard.txt         夹具/门控源码守卫（static）
#
# 产物首行 provenance（P14）：`# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，
# 末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL。重命令经 heavy-run.sh 取锁。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="6bd1854e438df64a7e10573b152214a68b7ba021"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *)
    echo "usage: $0 <r1|r2|r3>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3031
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
TARGET="scripts/page-smoke/checkout-duplicate-address-2979.test.jsx"
NEIGHBORS=(
  "scripts/page-smoke/checkout-address-save-2774.test.jsx"
  "scripts/page-smoke/checkout-batch-total-2436.test.jsx"
  "scripts/page-smoke/address-buttons-2432.test.jsx"
  "scripts/page-smoke/staff-cart-2962.test.jsx"
)
SETUP_JS="frontend-mobile/scripts/page-smoke/setup.js"
GATE_JSX="frontend-mobile/src/pages-weapp/Checkout.jsx"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap '[ -n "${KEEP_WORK:-}" ] || rm -rf "$WORK"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    if [ -n "${HEAVY_LOCK_DIR:-}" ]; then
      bash "$HEAVY_RUN" --dir "$HEAVY_LOCK_DIR" -- "$@"
    else
      bash "$HEAVY_RUN" -- "$@"
    fi
  else
    "$@"
  fi
}

# run_vitest <log> <file...> — 同一入口（node 22 + vitest.config.js）跑 page-smoke
run_vitest() { # log file...
  local log="$1"; shift
  (
    cd "$REPO/frontend-mobile" || exit 2
    export NVM_DIR="$HOME/.nvm"
    [ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
    nvm use 22 >/dev/null 2>&1 || true
    heavy ./node_modules/.bin/vitest run --config vitest.config.js "$@"
  ) > "$log" 2>&1
  return $?
}

# strip ansi so token parsing is stable across CI/local terminals
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# count_tests <log> <passed|failed>
count_tests() {
  local log="$1" kind="$2"
  strip_ansi "$log" | sed -nE "s/^[[:space:]]*Tests[[:space:]]+([0-9]+) ${kind}.*/\\1/p" | tail -1
}

# count_files <log> <passed|failed>
count_files() {
  local log="$1" kind="$2"
  strip_ansi "$log" | sed -nE "s/^[[:space:]]*Test Files[[:space:]]+([0-9]+) ${kind}.*/\\1/p" | tail -1
}

num() { case "${1:-}" in ''|*[!0-9]*) printf '0' ;; *) printf '%s' "$1" ;; esac; }

RC=0
LOG="$WORK/$MODE.evidence.log"
VLOG="$WORK/$MODE.vitest.log"
: > "$LOG"

case "$MODE" in
  r1)
    NAME="R1-target-green.txt"
    run_vitest "$VLOG" "$TARGET"
    TEST_EXIT=$?
    PASSED="$(num "$(count_tests "$VLOG" passed)")"
    FAILED="$(num "$(count_tests "$VLOG" failed)")"
    TOKEN_IN_BEFORE_EACH=0
    grep -Fq "localStorage.setItem('token', customerToken())" "frontend-mobile/$TARGET" && TOKEN_IN_BEFORE_EACH=1
    R1_OK=0
    if [ "$TEST_EXIT" = "0" ] && [ "$FAILED" = "0" ] && [ "$PASSED" != "0" ] && [ "$TOKEN_IN_BEFORE_EACH" = "1" ]; then
      R1_OK=1
    fi
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 目标文件：$TARGET（顾客令牌下 weapp 下单页渲染，409/40900 重复地址用例全绿）"
      printf 'TARGET_FILE_EXIT=%s\n' "$TEST_EXIT"
      printf 'TARGET_FILE_PASSED=%s\n' "$PASSED"
      printf 'TARGET_FILE_FAILED=%s\n' "$FAILED"
      printf 'CUSTOMER_TOKEN_IN_BEFORE_EACH=%s\n' "$TOKEN_IN_BEFORE_EACH"
      strip_ansi "$VLOG" | grep -E 'WEAPP_409_[A-Z_]+=[01]' || true
      printf 'R1_OK=%s\n' "$R1_OK"
      if [ "$R1_OK" != "1" ]; then
        echo "--- vitest output (tail) ---"
        strip_ansi "$VLOG" | tail -40
      fi
    } > "$LOG" 2>&1
    [ "$R1_OK" = "1" ] || RC=1
    ;;

  r2)
    NAME="R2-neighbors.txt"
    run_vitest "$VLOG" "${NEIGHBORS[@]}"
    TEST_EXIT=$?
    NFILES="${#NEIGHBORS[@]}"
    NPASSED_FILES="$(num "$(count_files "$VLOG" passed)")"
    NFAILED_FILES="$(num "$(count_files "$VLOG" failed)")"
    R2_OK=0
    if [ "$TEST_EXIT" = "0" ] && [ "$NFAILED_FILES" = "0" ] && [ "$NPASSED_FILES" = "$NFILES" ]; then
      R2_OK=1
    fi
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 相邻下单/地址用例不回归（含 staff-cart-2962 员工阻断正向用例）："
      printf '# files: %s\n' "${NEIGHBORS[*]}"
      printf 'NEIGHBOR_EXIT=%s\n' "$TEST_EXIT"
      printf 'NEIGHBOR_FILES=%s\n' "$NFILES"
      printf 'NEIGHBOR_PASSED_FILES=%s\n' "$NPASSED_FILES"
      printf 'NEIGHBOR_FAILED=%s\n' "$NFAILED_FILES"
      printf 'R2_OK=%s\n' "$R2_OK"
      if [ "$R2_OK" != "1" ]; then
        echo "--- vitest output (tail) ---"
        strip_ansi "$VLOG" | tail -50
      fi
    } > "$LOG" 2>&1
    [ "$R2_OK" = "1" ] || RC=1
    ;;

  r3)
    NAME="R3-guard.txt"
    # 守卫 1：setup.js 的全局默认令牌仍是员工语义（makeToken），不得改成顾客令牌
    SETUP_STAFF_TOKEN=0
    # setup.js 的形状：模块级 `const token = makeToken()` + beforeEach 里
    # `localStorage.setItem('token', token)`（员工语义，staff-cart-2962 正向用例依赖）。
    if grep -Fq 'const token = makeToken()' "$SETUP_JS" && \
       grep -Fq "setItem('token', token)" "$SETUP_JS"; then
      SETUP_STAFF_TOKEN=1
    fi
    SETUP_CUSTOMER_TOKEN=0
    grep -Fq 'customerToken' "$SETUP_JS" && SETUP_CUSTOMER_TOKEN=1
    # 守卫 2：页面员工门控仍在（#2964），不得因本单放开
    WEAPP_STAFF_GATE=0
    grep -Fq 'checkout-staff-blocked' "$GATE_JSX" && WEAPP_STAFF_GATE=1
    # 守卫 3：目标文件确实用顾客令牌（与 R1 的 CUSTOMER_TOKEN_IN_BEFORE_EACH 交叉校验）
    CUSTOMER_FIXTURE_USED=0
    grep -Fq "localStorage.setItem('token', customerToken())" "frontend-mobile/$TARGET" && CUSTOMER_FIXTURE_USED=1
    # 守卫 4：既有断言零修改（5 个 WEAPP_409 token 全在 afterAll 中 emit）
    ASSERTIONS_KEPT=0
    if [ "$(grep -c 'emit(`WEAPP_409_' "frontend-mobile/$TARGET")" = "5" ]; then
      ASSERTIONS_KEPT=1
    fi
    R3_OK=0
    if [ "$SETUP_STAFF_TOKEN" = "1" ] && [ "$SETUP_CUSTOMER_TOKEN" = "0" ] && \
       [ "$WEAPP_STAFF_GATE" = "1" ] && [ "$CUSTOMER_FIXTURE_USED" = "1" ] && \
       [ "$ASSERTIONS_KEPT" = "1" ]; then
      R3_OK=1
    fi
    {
      printf '%s\n' "$PROV"
      echo "GENERATED_AT_HEAD=$HEAD_SHA"
      echo "# 只改夹具：全局员工令牌（setup.js）与页面员工门控（#2964）均未弱化，断言零修改"
      printf 'SETUP_STAFF_TOKEN=%s\n' "$SETUP_STAFF_TOKEN"
      printf 'SETUP_CUSTOMER_TOKEN=%s\n' "$SETUP_CUSTOMER_TOKEN"
      printf 'WEAPP_STAFF_GATE=%s\n' "$WEAPP_STAFF_GATE"
      printf 'CUSTOMER_FIXTURE_USED=%s\n' "$CUSTOMER_FIXTURE_USED"
      printf 'ASSERTIONS_KEPT=%s\n' "$ASSERTIONS_KEPT"
      printf 'R3_OK=%s\n' "$R3_OK"
    } > "$LOG" 2>&1
    [ "$R3_OK" = "1" ] || RC=1
    ;;
esac

ARTIFACT="$OUT_DIR/$NAME"
{
  cat "$LOG"
  if [ "$RC" = "0" ] && [ "$DIRTY" = "false" ]; then
    printf '# RESULT=PASS\n'
  else
    printf '# RESULT=FAIL (mode=%s dirty=%s)\n' "$MODE" "$DIRTY"
  fi
} > "$ARTIFACT"

echo "ARTIFACT:$ARTIFACT"
sed -n '2,$p' "$ARTIFACT" | sed 's/^/  /'
if [ "$RC" = "0" ] && [ "$DIRTY" = "false" ]; then
  echo "RESULT: PASS"
  exit 0
fi
echo "RESULT: FAIL (mode=$MODE dirty=$DIRTY)"
exit 1

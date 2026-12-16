#!/usr/bin/env bash
# verify-2841.sh — Evidence Contract 执行器（#2841）。
#
# 用法：bash scripts/verify-2841.sh <r1|r2|r3|r4|r5|r6>
#
#   产物由调用方重定向（见 Accepted Plan 的 Evidence Contract）：
#     bash scripts/verify-2841.sh r1 > docs/evidence/2841/R1-unit-predicate.txt
#   每行首行 provenance（`# build=… # commit=… # dirty=false`）+ `# tree=<HEAD sha>`，
#   末行 `# RESULT=PASS|FAIL`；任一行失败 → 该行 exit 1。
#
#   r1 → node --test responseCodes-2841（业务成功码纯函数 6 例）
#   r2 → node --test merchantCreateSuccess-2841（页面接线结构守卫 + 旧形态自证伪）
#   r3 → 既有 5 个 PC 用例原样复跑（不修改）
#   r4 → eslint（改动文件，0 error）+ vite 生产构建（经 heavy-run 取锁）
#   r5 → base 树（git archive）红 / 修后树 绿（红绿实证）
#   r6 → api.md §1.3/§12.3.1 + ui.md §5 契约 token
#
# 环境：node 22（`$HOME/.nvm/versions/node/v22.*`，缺失记 RISK:no-node-v22 并非 0 退出）；
#       重命令经 ~/.config/opencode/scripts/heavy-run.sh 取 host 锁。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="913ab692cec04c87b19aa4904d91103fe5951c1a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2841
ROW="${1:-}"
case "$ROW" in
  r1|r2|r3|r4|r5|r6) ;;
  -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}"; exit 0 ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2; exit 2 ;;
esac

# Provenance 锚定本单 fix commit（P12/P14 同口径）。
FIX="${FIX:-$FIX_COMMIT_PIN}"
[ -n "$FIX" ] || FIX="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$FIX")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

export PATH="/usr/local/go/bin:${PATH}"
NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
if [ -z "$NODE22_BIN" ]; then
  echo "RISK:no-node-v22"
  echo '# RESULT=FAIL'
  exit 1
fi
export PATH="$NODE22_BIN:$PATH"

export TMPDIR="${TMPDIR:-$HOME/.cache/ocbuild-$ISSUE/tmp}"
export GOCACHE="${GOCACHE:-$HOME/.cache/ocbuild-$ISSUE/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE" "$ROOT/tmp/evidence-$ISSUE"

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
  d="$(git status --porcelain -uall -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$FIX" "$(dirty_flag)"
  printf '# tree=%s\n\n' "$HEAD_SHA"
}

# extract_tokens <log> — pull `TOKEN=VALUE` lines (node --test prefixes them with "# ").
extract_tokens() {
  grep -E '[A-Z][A-Za-z0-9_]+=' "$1" \
    | sed -E 's/^[[:space:]#-]+//' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <token> <expected>
  grep -Eq "^$1=$2\$" "$ARTIFACT"
}

# handleSubmitUsesOldForm <file> — 1 when handleSubmit still judges `resp.code !== 20000`.
handleSubmitUsesOldForm() {
  local file="$1"
  awk '
    /const handleSubmit = async \(values\) => \{/ { in_fn = 1 }
    in_fn && /resp\.code !== 20000/ { found = 1 }
    in_fn && /^  \};/ { in_fn = 0 }
    END { print (found ? 1 : 0) }
  ' "$file"
}

ARTIFACT="$ROOT/tmp/evidence-$ISSUE/$ROW.out"
: > "$ARTIFACT"
provenance >> "$ARTIFACT"

OK=1

case "$ROW" in
  r1)
    LOG="$ROOT/tmp/evidence-$ISSUE/r1.log"
    ( cd "$ROOT/frontend-pc" && node --test tests/responseCodes-2841.test.mjs ) > "$LOG" 2>&1
    RC=$?
    cat "$LOG" >> "$ARTIFACT"
    extract_tokens "$LOG" >> "$ARTIFACT"
    PASS_N="$(sed -nE 's/^# pass ([0-9]+)$/\1/p' "$LOG" | tail -1)"
    FAIL_N="$(sed -nE 's/^# fail ([0-9]+)$/\1/p' "$LOG" | tail -1)"
    printf 'NODE_TEST_EXIT=%d\n' "$RC" >> "$ARTIFACT"
    printf 'UNIT_PASS=%s\n' "${PASS_N:-0}" >> "$ARTIFACT"
    printf 'UNIT_FAIL=%s\n' "${FAIL_N:-0}" >> "$ARTIFACT"
    [ "$RC" = "0" ] || OK=0
    token_is UNIT_CASES 6 || OK=0
    token_is UNIT_PASS 6 || OK=0
    token_is UNIT_FAIL 0 || OK=0
    token_is UNIT_NULL_SAFE 1 || OK=0
    token_is NODE_TEST_EXIT 0 || OK=0
    ;;

  r2)
    LOG="$ROOT/tmp/evidence-$ISSUE/r2.log"
    ( cd "$ROOT/frontend-pc" && node --test tests/merchantCreateSuccess-2841.test.mjs ) > "$LOG" 2>&1
    RC=$?
    cat "$LOG" >> "$ARTIFACT"
    extract_tokens "$LOG" >> "$ARTIFACT"
    printf 'NODE_TEST_EXIT=%d\n' "$RC" >> "$ARTIFACT"
    [ "$RC" = "0" ] || OK=0
    token_is NODE_TEST_EXIT 0 || OK=0
    for t in WIRING_SUCCESS_GUARD WIRING_INFO_NOTICE WIRING_CONFLICT_KEPT WIRING_SINGLE_SOURCE WIRING_NAIVE_OLD_FORM_RED; do
      token_is "$t" 1 || OK=0
    done
    ;;

  r3)
    LOG="$ROOT/tmp/evidence-$ISSUE/r3.log"
    EXISTING=( \
      tests/deferredRoles-2801.test.mjs \
      tests/deferredRolesWiring-2801.test.mjs \
      tests/siteConflict2581.test.mjs \
      tests/siteFormConflictWiring.test.mjs \
      tests/formConflict.test.mjs \
    )
    ( cd "$ROOT/frontend-pc" && node --test "${EXISTING[@]}" ) > "$LOG" 2>&1
    RC=$?
    cat "$LOG" >> "$ARTIFACT"
    PASS_N="$(sed -nE 's/^# pass ([0-9]+)$/\1/p' "$LOG" | tail -1)"
    FAIL_N="$(sed -nE 's/^# fail ([0-9]+)$/\1/p' "$LOG" | tail -1)"
    CHANGED="$(git diff --name-only "$FIX" -- "${EXISTING[@]/#/frontend-pc/}" | sed '/^$/d' | wc -l)"
    printf 'REGRESSION_EXIT=%d\n' "$RC" >> "$ARTIFACT"
    printf 'REGRESSION_PASS=%s\n' "${PASS_N:-0}" >> "$ARTIFACT"
    printf 'REGRESSION_FAILS=%s\n' "${FAIL_N:-1}" >> "$ARTIFACT"
    printf 'REGRESSION_CHANGED_FILES=%s\n' "$CHANGED" >> "$ARTIFACT"
    [ "$RC" = "0" ] && [ "${FAIL_N:-1}" = "0" ] && [ "$CHANGED" = "0" ] && printf 'REGRESSION_OK=1\n' >> "$ARTIFACT" || printf 'REGRESSION_OK=0\n' >> "$ARTIFACT"
    [ "$CHANGED" = "0" ] && printf 'EXISTING_TESTS_UNCHANGED=1\n' >> "$ARTIFACT" || printf 'EXISTING_TESTS_UNCHANGED=0\n' >> "$ARTIFACT"
    [ "$RC" = "0" ] || OK=0
    token_is REGRESSION_EXIT 0 || OK=0
    token_is REGRESSION_OK 1 || OK=0
    token_is REGRESSION_FAILS 0 || OK=0
    token_is EXISTING_TESTS_UNCHANGED 1 || OK=0
    ;;

  r4)
    LINT_LOG="$ROOT/tmp/evidence-$ISSUE/r4-eslint.log"
    BUILD_LOG="$ROOT/tmp/evidence-$ISSUE/r4-build.log"
    ( cd "$ROOT/frontend-pc" && run_heavy npx eslint src/pages/MerchantManagement.jsx src/utils/responseCodes.js ) > "$LINT_LOG" 2>&1
    LINT_RC=$?
    ERRORS="$(grep -cE '^[^ ]+.*: *[0-9]+:[0-9]+ +error' "$LINT_LOG" 2>/dev/null || true)"
    [ -n "$ERRORS" ] || ERRORS=0
    ( cd "$ROOT/frontend-pc" && run_heavy npm run build ) > "$BUILD_LOG" 2>&1
    BUILD_RC=$?
    printf -- '--- eslint ---\n' >> "$ARTIFACT"
    cat "$LINT_LOG" >> "$ARTIFACT"
    printf 'ESLINT_EXIT=%d\n' "$LINT_RC" >> "$ARTIFACT"
    printf 'ESLINT_ERRORS=%s\n' "$ERRORS" >> "$ARTIFACT"
    printf -- '--- npm run build (tail) ---\n' >> "$ARTIFACT"
    tail -15 "$BUILD_LOG" >> "$ARTIFACT"
    printf 'BUILD_EXIT=%d\n' "$BUILD_RC" >> "$ARTIFACT"
    [ "$LINT_RC" = "0" ] || OK=0
    [ "$ERRORS" = "0" ] || OK=0
    [ "$BUILD_RC" = "0" ] || OK=0
    token_is ESLINT_EXIT 0 || OK=0
    token_is ESLINT_ERRORS 0 || OK=0
    token_is BUILD_EXIT 0 || OK=0
    ;;

  r5)
    BASE_REF="${BASE_REF:-$(git merge-base "$FIX" origin/develop 2>/dev/null || git rev-parse "$FIX^")}"
    RED_DIR="${RED_DIR:-$HOME/.cache/red-$ISSUE}"
    RED_LOG="$ROOT/tmp/evidence-$ISSUE/r5-red.log"
    GREEN_LOG="$ROOT/tmp/evidence-$ISSUE/r5-green.log"
    rm -rf "$RED_DIR" && mkdir -p "$RED_DIR"
    git archive "$BASE_REF" | tar -x -C "$RED_DIR"
    cp "$ROOT/frontend-pc/tests/responseCodes-2841.test.mjs" "$RED_DIR/frontend-pc/tests/responseCodes-2841.test.mjs"
    cp "$ROOT/frontend-pc/tests/merchantCreateSuccess-2841.test.mjs" "$RED_DIR/frontend-pc/tests/merchantCreateSuccess-2841.test.mjs"

    ( cd "$RED_DIR/frontend-pc" && node --test tests/responseCodes-2841.test.mjs tests/merchantCreateSuccess-2841.test.mjs ) > "$RED_LOG" 2>&1
    RED_RC=$?
    ( cd "$ROOT/frontend-pc" && node --test tests/responseCodes-2841.test.mjs tests/merchantCreateSuccess-2841.test.mjs ) > "$GREEN_LOG" 2>&1
    GREEN_RC=$?

    BASE_OLD_FORM="$(handleSubmitUsesOldForm "$RED_DIR/frontend-pc/src/pages/MerchantManagement.jsx")"
    HEAD_OLD_FORM="$(handleSubmitUsesOldForm "$ROOT/frontend-pc/src/pages/MerchantManagement.jsx")"
    if grep -qE 'ERR_MODULE_NOT_FOUND|Cannot find module|Cannot find package|Failed to load' "$RED_LOG"; then
      IMPORT_FAILED=1
    else
      IMPORT_FAILED=0
    fi

    printf 'BASE_REF=%s\n' "$BASE_REF" >> "$ARTIFACT"
    printf -- '--- RED (%s, base tree) ---\n' "$BASE_REF" >> "$ARTIFACT"
    tail -25 "$RED_LOG" >> "$ARTIFACT"
    printf 'RED_EXIT=%d\n' "$RED_RC" >> "$ARTIFACT"
    printf 'RED_UNIT_IMPORT_FAILED=%d\n' "$IMPORT_FAILED" >> "$ARTIFACT"
    printf -- '--- GREEN (HEAD %s) ---\n' "$HEAD_SHA" >> "$ARTIFACT"
    tail -15 "$GREEN_LOG" >> "$ARTIFACT"
    printf 'GREEN_EXIT=%d\n' "$GREEN_RC" >> "$ARTIFACT"
    printf 'BASE_OLD_FORM=%s\n' "$BASE_OLD_FORM" >> "$ARTIFACT"
    printf 'HEAD_OLD_FORM=%s\n' "$HEAD_OLD_FORM" >> "$ARTIFACT"
    [ "$RED_RC" != "0" ] || OK=0
    [ "$IMPORT_FAILED" = "1" ] || OK=0
    [ "$GREEN_RC" = "0" ] || OK=0
    [ "$BASE_OLD_FORM" = "1" ] || OK=0
    [ "$HEAD_OLD_FORM" = "0" ] || OK=0
    ;;

  r6)
    API="docs/spec/api/api.md"
    UI="docs/spec/ui/ui.md"
    api_success=0 api_single=0 api_consume=0 ui_submit=0 ui_info=0 ui_conflict=0
    grep -q '业务成功码（#2841）' "$API" && grep -q '20100' "$API" && api_success=1
    grep -q 'isBusinessSuccess' "$API" && api_single=1
    grep -q '客户端消费（#2841）' "$API" && grep -q 'message.info' "$API" && api_consume=1
    grep -q '提交后续（#2841）' "$UI" && grep -q '20100' "$UI" && ui_submit=1
    grep -q '已添加，激活后自动分配权限' "$UI" && ui_info=1
    grep -q 'FormConflictAlert' "$UI" && ui_conflict=1
    {
      printf -- '--- api.md §1.3 ---\n'
      grep -n '业务成功码（#2841）' "$API" || true
      printf -- '--- api.md §12.3.1 ---\n'
      grep -n '客户端消费（#2841）' "$API" || true
      printf -- '--- ui.md 商户管理 ---\n'
      grep -n '提交后续（#2841）' "$UI" || true
      printf 'API_CLIENT_SUCCESS_CODE=%d\n' "$api_success"
      printf 'API_CLIENT_SINGLE_SOURCE=%d\n' "$api_single"
      printf 'API_SITE_CLIENT_CONSUME=%d\n' "$api_consume"
      printf 'UI_MERCHANT_SUBMIT_SUCCESS=%d\n' "$ui_submit"
      printf 'UI_MERCHANT_INFO_NOTICE=%d\n' "$ui_info"
      printf 'UI_MERCHANT_CONFLICT_KEPT=%d\n' "$ui_conflict"
      if [ "$api_success$api_single$api_consume$ui_submit$ui_info$ui_conflict" = "111111" ]; then
        printf 'DOCS_EXIT=0\n'
      else
        printf 'DOCS_EXIT=1\n'
      fi
    } >> "$ARTIFACT"
    [ "$api_success" = "1" ] || OK=0
    [ "$api_single" = "1" ] || OK=0
    [ "$api_consume" = "1" ] || OK=0
    [ "$ui_submit" = "1" ] || OK=0
    [ "$ui_info" = "1" ] || OK=0
    [ "$ui_conflict" = "1" ] || OK=0
    ;;
esac

cat "$ARTIFACT"
if [ "$OK" = "1" ]; then
  printf '# RESULT=PASS\n'
  exit 0
fi
printf '# RESULT=FAIL\n'
exit 1

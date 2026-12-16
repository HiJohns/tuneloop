#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3528.sh — evidence runner for #3528
#   H5 /register 密码/确认密码明文（taro-shim Input 未将 password 转为 type=password）
#
# 用法：bash scripts/verify-3528.sh <r1|r2|r3|r4|r5|all|finalize>
#   r1  docs/evidence/3528/R1-h5-register-password-mask.txt
#       jsdom render/fireEvent：shim Input password → type=password 且剥离属性 /
#       保留 type 与 ref / 旧形态负例；真实 H5 /register 两密码框掩码 + 提交链路
#   r2  docs/evidence/3528/R2-eslint.txt
#       改动源文件 ESLint no-undef=0（taro-shim.js + Register.jsx）
#   r3  docs/evidence/3528/R3-smoke.txt
#       全量 page-smoke 回归（npm run smoke）
#   r4  docs/evidence/3528/R4-h5-build.txt
#       H5 Vite 生产构建（npm run build）退出码 + 产物存在
#   r5  docs/evidence/3528/R5-weapp-non-regression.txt
#       weapp 配置无 taro-shim alias + weapp 构建（npm run build:weapp）退出码 + 产物
#   all     先按 r1..r5 采集，再对账并写入 RESULT 行
#   finalize 只对账现有产物并回写 RESULT 行
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="057f0f0304afb8188db77d67a80865f4d41cf25b"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|all|finalize) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3528
OUT_DIR="docs/evidence/$ISSUE"
FM="frontend-mobile"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
if [ -z "$NODE22_BIN" ] && command -v node >/dev/null 2>&1; then
  case "$(node -v 2>/dev/null)" in
    v22.*) NODE22_BIN="$(dirname "$(command -v node)")" ;;
  esac
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
export PATH="$NODE22_BIN:$PATH"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

# Capture provenance once from the tree as it is at invocation time, before the
# runner writes any tracked evidence artifact (writing outputs must not itself
# flip `dirty` for later rows or reruns after the evidence commit).
PROVENANCE_LINE="$(verify_lib_provenance "$ISSUE")" || exit 2

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1=$2" >&2; }
strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

token_value() { # <name> <file> [default]
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "^${name}=[0-9]+$" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/3528/R1-h5-register-password-mask.txt\n' ;;
    r2) printf 'docs/evidence/3528/R2-eslint.txt\n' ;;
    r3) printf 'docs/evidence/3528/R3-smoke.txt\n' ;;
    r4) printf 'docs/evidence/3528/R4-h5-build.txt\n' ;;
    r5) printf 'docs/evidence/3528/R5-weapp-non-regression.txt\n' ;;
  esac
}

row_r1() {
  printf '%s\n' "$PROVENANCE_LINE"
  local token_file="$WORK/tokens-r1.txt" log="$WORK/r1.log" rc=0 clean
  : > "$token_file"
  if [ ! -x "$REPO/$FM/node_modules/.bin/vitest" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found"
    for t in R1_SHIM_PASSWORD_TYPE R1_SHIM_PASSWORD_ATTR_STRIPPED R1_SHIM_TYPE_PRESERVED \
             R1_SHIM_REF_DOM R1_LEGACY_PASSWORD_PROP_UNMASKED R1_REGISTER_PASSWORD_TYPE \
             R1_REGISTER_CONFIRM_TYPE R1_REGISTER_TEXT_INPUT_UNMASKED R1_REGISTER_SUBMIT_OK; do
      emit "$t" 0
    done
    emit R1_VITEST_EXIT 2
    return 0
  fi
  (
    cd "$REPO/$FM" || exit 2
    VERIFY_TOKEN_FILE="$token_file" heavy ./node_modules/.bin/vitest run --config vitest.config.js \
      scripts/page-smoke/register-password-3528.test.jsx -t '^R1' --reporter=verbose
  ) > "$log" 2>&1
  rc=$?
  clean="$log.clean"
  strip_ansi "$log" > "$clean"
  grep -E '^R1_[A-Z0-9_]+=[0-9]+$' "$clean" >> "$token_file" 2>/dev/null || true
  for name in R1_SHIM_PASSWORD_TYPE R1_SHIM_PASSWORD_ATTR_STRIPPED R1_SHIM_TYPE_PRESERVED \
              R1_SHIM_REF_DOM R1_LEGACY_PASSWORD_PROP_UNMASKED R1_REGISTER_PASSWORD_TYPE \
              R1_REGISTER_CONFIRM_TYPE R1_REGISTER_TEXT_INPUT_UNMASKED R1_REGISTER_SUBMIT_OK; do
    emit "$name" "$(token_value "$name" "$token_file" 0)"
  done
  emit R1_VITEST_EXIT "$rc"
  if [ "$rc" != "0" ]; then
    echo "--- vitest failure tail ---"
    tail -n 40 "$clean" || true
  fi
  return 0
}

row_r2() {
  printf '%s\n' "$PROVENANCE_LINE"
  local files="$WORK/r2-files.txt" log="$WORK/r2.log" rc=0 files_count=0 no_undef=0
  : > "$files"
  for f in src/taro-shim.js src/pages/Register.jsx; do
    if [ -f "$REPO/$FM/$f" ]; then printf '%s\n' "$f" >> "$files"; fi
  done
  files_count="$(grep -c . "$files" || true)"
  if [ "$files_count" -gt 0 ]; then
    (
      cd "$REPO/$FM" || exit 2
      heavy npx eslint $(cat "$files")
    ) > "$log" 2>&1
    rc=$?
  else
    echo "MISSING_INFRA: eslint target files missing"
  fi
  no_undef="$(grep -c 'no-undef' "$log" 2>/dev/null || true)"
  [ -n "$no_undef" ] || no_undef=0
  emit P3528_ESLINT_EXIT "$rc"
  emit P3528_ESLINT_NO_UNDEF "$no_undef"
  emit P3528_ESLINT_FILES "$files_count"
  if [ "$rc" != "0" ]; then
    echo "--- eslint output ---"
    tail -n 40 "$log" || true
  fi
  return 0
}

row_r3() {
  printf '%s\n' "$PROVENANCE_LINE"
  local log="$WORK/r3.log" end="$WORK/r3.end" rc=0 passed=0 failed_tokens=0
  ( cd "$REPO/$FM" && heavy npm run smoke ) > "$log" 2>&1
  rc=$?
  strip_ansi "$log" > "$end"
  if [ "$rc" = "0" ] && grep -qE 'Test Files[[:space:]]+[0-9]+ passed' "$end" && grep -qE 'Tests[[:space:]]+[0-9]+ passed' "$end"; then
    passed=1
  fi
  failed_tokens="$(grep -cE '(^|[[:space:]])[0-9]+ failed|^FAIL ' "$end" 2>/dev/null || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  emit P3528_SMOKE_EXIT "$rc"
  emit P3528_SMOKE_PASSED_POSITIVE "$passed"
  emit P3528_SMOKE_FAILED_TOKENS "$failed_tokens"
  if [ "$rc" != "0" ]; then
    echo "--- smoke failure tail ---"
    tail -n 60 "$end" || true
  fi
  return 0
}

row_r4() {
  printf '%s\n' "$PROVENANCE_LINE"
  local log="$WORK/r4.log" rc=0 bundle=0
  ( cd "$REPO/$FM" && heavy npm run build ) > "$log" 2>&1
  rc=$?
  if [ -f "$REPO/$FM/dist/index.html" ] && find "$REPO/$FM/dist/assets" -maxdepth 1 -type f -name '*.js' 2>/dev/null | grep -q .; then
    bundle=1
  fi
  emit P3528_H5_BUILD_EXIT "$rc"
  emit P3528_H5_BUILD_BUNDLE "$bundle"
  if [ "$rc" != "0" ]; then
    echo "--- h5 build failure tail ---"
    tail -n 60 "$log" || true
  fi
  return 0
}

row_r5() {
  printf '%s\n' "$PROVENANCE_LINE"
  local log="$WORK/r5.log" rc=0 no_alias=1 dist=0
  if grep -q 'taro-shim' "$REPO/$FM/config/index.js" 2>/dev/null; then no_alias=0; fi
  ( cd "$REPO/$FM" && heavy npm run build:weapp ) > "$log" 2>&1
  rc=$?
  if [ -f "$REPO/$FM/dist-weapp/app.js" ]; then dist=1; fi
  emit P3528_WEAPP_NO_SHIM_ALIAS "$no_alias"
  emit P3528_WEAPP_BUILD_EXIT "$rc"
  emit P3528_WEAPP_DIST "$dist"
  if [ "$rc" != "0" ]; then
    echo "--- weapp build failure tail ---"
    tail -n 60 "$log" || true
  fi
  return 0
}

run_row() { # <row>
  local row="$1" artifact tmp_out rrc=0
  artifact="$(artifact_for "$row")"
  tmp_out="$WORK/row-$row.out"
  if [ "${DEFER_FINISH:-0}" = "1" ]; then
    { "row_$row"; } > "$tmp_out" 2>&1
    rrc=$?
  else
    {
      "row_$row"
      rrc=$?
      if [ "$rrc" != "2" ]; then
        verify_lib_finish "$ISSUE"
        rrc=$?
      fi
    } > "$tmp_out" 2>&1
  fi
  cat "$tmp_out" > "$artifact"
  return "$rrc"
}

finalize() {
  local out rc line f
  out="$(verify_lib_finish "$ISSUE")"
  rc=$?
  printf '%s\n' "$out"
  line="$(printf '%s\n' "$out" | tail -n 1)"
  for f in "$OUT_DIR/R1-h5-register-password-mask.txt" \
           "$OUT_DIR/R2-eslint.txt" \
           "$OUT_DIR/R3-smoke.txt" \
           "$OUT_DIR/R4-h5-build.txt" \
           "$OUT_DIR/R5-weapp-non-regression.txt"; do
    [ -f "$f" ] || continue
    awk '/^RESULT: / { next } { print }' "$f" > "$WORK/finalize.tmp"
    printf '%s\n' "$line" >> "$WORK/finalize.tmp"
    mv "$WORK/finalize.tmp" "$f"
  done
  return "$rc"
}

if [ "$MODE" = "finalize" ]; then
  finalize
  exit $?
fi

if [ "$MODE" = "all" ]; then
  DEFER_FINISH=1
  infra=0
  for row in r1 r2 r3 r4 r5; do
    run_row "$row"
    rc=$?
    [ "$rc" = "2" ] && infra=2
  done
  unset DEFER_FINISH
  finalize
  rc=$?
  [ "$infra" = "2" ] && exit 2
  exit "$rc"
fi

run_row "$MODE"
exit $?

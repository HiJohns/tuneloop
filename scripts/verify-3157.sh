#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3157.sh — evidence runner for #3157
#   PC 顶栏补「当前网点/商户」：多组织员工登录后仅显示姓名+角色
#
# 用法：bash scripts/verify-3157.sh <r1|r2|r3|r4>
#   r1  纯函数单测 identity.js             → docs/evidence/3157/R1-identity-unit.txt
#   r2  PC 接线结构断言 + ESLint no-undef  → docs/evidence/3157/R2-pc-wiring.txt
#   r3  PC 生产构建（npm run build）        → docs/evidence/3157/R3-pc-build.txt
#   r4  docs/spec/ui/ui.md §三 契约断言    → docs/evidence/3157/R4-docs.txt
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 按计划合同对账；token 唯一源是 `## Evidence Contract`）。
#   * 重命令（node --test / eslint / vite build）经 heavy-run.sh（host 锁只覆盖命令本身）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="cda76933dd08c1ad0c1c3460c82ee6d6b078f89c"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|all|finalize) ;;
  *)
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3157
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

artifact_for() {
  case "$1" in
    r1) printf 'docs/evidence/3157/R1-identity-unit.txt\n' ;;
    r2) printf 'docs/evidence/3157/R2-pc-wiring.txt\n' ;;
    r3) printf 'docs/evidence/3157/R3-pc-build.txt\n' ;;
    r4) printf 'docs/evidence/3157/R4-docs.txt\n' ;;
  esac
}
ARTIFACTS=(docs/evidence/3157/R1-identity-unit.txt docs/evidence/3157/R2-pc-wiring.txt docs/evidence/3157/R3-pc-build.txt docs/evidence/3157/R4-docs.txt)
OUT="$(artifact_for "$MODE" 2>/dev/null || true)"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-3600}"
heavy() { # heavy <cmd...> — 单条重命令持 host 锁（不包住整批）
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

pick_node() {
  local candidate version
  for candidate in "${NODE_BIN:-}" "$HOME/.nvm/versions/node/v22.23.5/bin/node" \
                   "$HOME/.nvm/versions/node/v22.22.3/bin/node" "$(command -v node 2>/dev/null || true)"; do
    [ -n "$candidate" ] && [ -x "$candidate" ] || continue
    version="$("$candidate" -v 2>/dev/null || true)"
    case "$version" in
      v22.*) printf '%s\n' "$candidate"; return 0 ;;
    esac
  done
  return 1
}

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

token_of() { # <file> <name> <default>
  local file="$1" name="$2" def="${3:--}" val
  val="$(grep -oE "(^|[^A-Za-z0-9_])${name}=[0-9]+" "$file" 2>/dev/null \
    | grep -oE "${name}=[0-9]+" | tail -n 1 | cut -d= -f2)"
  printf '%s' "${val:-$def}"
}

expect() { # <name> <actual> <expected>
  local name="$1" actual="$2" expected="$3"
  if [ "$actual" = "$expected" ]; then
    printf 'EXPECT:%s=%s OK\n' "$name" "$expected"
    return 0
  fi
  printf 'EXPECT:%s=%s MISMATCH actual=%s expected=%s\n' "$name" "$expected" "$actual" "$expected"
  return 1
}

run_r1() {
  local node_bin log token_file failed=0 rc tok
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  log="$WORK/r1.log"
  token_file="$WORK/r1-tokens.txt"
  : > "$token_file"

  VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test --test-reporter=tap \
    frontend-pc/src/utils/identity.test.js > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/src/utils/identity.test.js (exit=%s) ---\n' "$rc"
  grep -E '^(ID_[A-Z0-9_]+=[0-9]+|not ok|# (tests|pass|fail))' "$log" | tail -20 || true
  [ "$rc" = "0" ] || failed=1

  for tok in ID_FULL ID_NO_SITE ID_NO_ORG ID_EMAIL_FALLBACK ID_NO_LEAD_TRAIL ID_ORDER; do
    emit "$tok" "$(token_of "$log" "$tok" 0)"
    expect "$tok" "$(token_of "$log" "$tok" 0)" 1 || failed=1
  done
  return "$failed"
}

run_r2() {
  local node_bin log token_file failed=0 rc tok undef eslint_json
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  log="$WORK/r2.log"
  token_file="$WORK/r2-tokens.txt"
  : > "$token_file"

  VERIFY_TOKEN_FILE="$token_file" heavy "$node_bin" --test --test-reporter=tap \
    frontend-pc/tests/topbarIdentity-3157.test.mjs > "$log" 2>&1
  rc=$?
  printf '# --- node --test frontend-pc/tests/topbarIdentity-3157.test.mjs (exit=%s) ---\n' "$rc"
  grep -E '^(PC_[A-Z0-9_]+=[0-9]+|not ok|# (tests|pass|fail))' "$log" | tail -20 || true
  [ "$rc" = "0" ] || failed=1

  for tok in PC_ME_TENANT PC_ME_SITE PC_TOPBAR_USES_IDENTITY PC_WIRING_NEG_RED; do
    emit "$tok" "$(token_of "$log" "$tok" 0)"
    expect "$tok" "$(token_of "$log" "$tok" 0)" 1 || failed=1
  done

  eslint_json="$WORK/eslint.json"
  ( cd frontend-pc && heavy "$node_bin" node_modules/eslint/bin/eslint.js src/utils/identity.js src/App.jsx --format json ) \
    > "$eslint_json" 2> "$WORK/eslint.err"
  rc=$?
  undef="$(python3 - "$eslint_json" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], encoding='utf-8') as handle:
        data = json.load(handle)
except Exception:
    print('-')
    raise SystemExit(0)
print(sum(1 for entry in data for message in entry.get('messages', []) if message.get('ruleId') == 'no-undef'))
PY
)"
  printf '# eslint src/utils/identity.js src/App.jsx exit=%s no-undef=%s\n' "$rc" "$undef"
  if [ "$rc" != "0" ]; then
    grep -v '^\[heavy-lock\]' "$WORK/eslint.err" | tail -n 8 || true
  fi
  [ "$rc" = "0" ] || failed=1
  emit PC_ESLINT_NOUNDEF "$undef"
  expect PC_ESLINT_NOUNDEF "$undef" 0 || failed=1
  return "$failed"
}

run_r3() {
  local node_bin node_dir build_log failed=0 rc
  node_bin="$(pick_node)" || { echo "ERROR: node v22 not found (set NODE_BIN)" >&2; exit 2; }
  node_dir="$(dirname "$node_bin")"
  build_log="$WORK/build.log"

  ( cd frontend-pc && PATH="$node_dir:$PATH" heavy npm run build ) > "$build_log" 2>&1
  rc=$?
  printf '# --- cd frontend-pc && npm run build (exit=%s) ---\n' "$rc"
  if [ "$rc" != "0" ]; then
    grep -v '^\[heavy-lock\]' "$build_log" | tail -n 15 || true
  fi
  [ "$rc" = "0" ] || failed=1
  emit PC_BUILD_RC "$rc"
  expect PC_BUILD_RC "$rc" 0 || failed=1
  return "$failed"
}

run_r4() {
  local ui="docs/spec/ui/ui.md" failed=0
  local sec next section format origin stale
  sec="$(awk '/^#### 右上角用户信息[[:space:]]*$/{print NR; exit}' "$ui")"
  next="$(awk -v s="${sec:-0}" 'NR>s && /^#### /{print NR; exit}' "$ui")"
  section="$(sed -n "${sec:-1},$(( ${next:-99999} - 1 ))p" "$ui")"

  format=0
  if printf '%s\n' "$section" | grep -qF '👤 **{姓名} · {商户名} · {网点名} · {身份标签}**' && \
     ! printf '%s\n' "$section" | grep -qF '👤 **{name}** (**{role}**)' && \
     printf '%s\n' "$section" | grep -qF 'buildTopbarIdentity()' && \
     printf '%s\n' "$section" | grep -qF '§2.5a'; then
    format=1
  fi

  origin=0
  if printf '%s\n' "$section" | grep -qF 'GET /api/users/me' && \
     printf '%s\n' "$section" | grep -qF '`tenant_name`' && \
     printf '%s\n' "$section" | grep -qF '`site_name`' && \
     printf '%s\n' "$section" | grep -qF '`business_role`' && \
     printf '%s\n' "$section" | grep -qF 'businessRoleLabel()'; then
    origin=1
  fi

  stale=0
  if ! printf '%s\n' "$section" | grep -qF -- '- role: role, roles, authorities' && \
     printf '%s\n' "$section" | grep -qF -- 'JWT payload 不携带业务角色'; then
    stale=1
  fi

  printf '# ui.md section=%s next=%s\n' "${sec:--}" "${next:--}"
  emit DOC_UI_IDENTITY_FORMAT "$format"
  expect DOC_UI_IDENTITY_FORMAT "$format" 1 || failed=1
  emit DOC_UI_ORIGIN "$origin"
  expect DOC_UI_ORIGIN "$origin" 1 || failed=1
  emit DOC_UI_NO_STALE_JWT_ROLE "$stale"
  expect DOC_UI_NO_STALE_JWT_ROLE "$stale" 1 || failed=1
  return "$failed"
}

run_body() {
  if ! PROV="$(verify_lib_provenance "$ISSUE")"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    printf 'ERROR=provenance_failed\n'
    verify_lib_result fail
    return 2
  fi
  printf '%s\n' "$PROV"
  case "$MODE" in
    r1) run_r1 || return $? ;;
    r2) run_r2 || return $? ;;
    r3) run_r3 || return $? ;;
    r4) run_r4 || return $? ;;
  esac
}

run_row() {
  local row="$1" out body body_rc
  out="$(artifact_for "$row")"
  body="$WORK/artifact-$row.txt"
  MODE="$row" run_body > "$body" 2>&1
  body_rc=$?
  cat "$body" > "$out"
  if [ "$body_rc" = "0" ]; then
    verify_lib_finish "$ISSUE" >> "$out"
    return $?
  fi
  echo "MODE_FAILED=$row rc=$body_rc" >&2
  verify_lib_result fail >> "$out"
  return 1
}

finalize() {
  local out rc line f
  out="$(verify_lib_finish "$ISSUE")"
  rc=$?
  printf '%s\n' "$out"
  line="$(printf '%s\n' "$out" | tail -n 1)"
  for f in "${ARTIFACTS[@]}"; do
    [ -f "$f" ] || continue
    awk '/^RESULT: / { next } { print }' "$f" > "$WORK/finalize.tmp"
    printf '%s\n' "$line" >> "$WORK/finalize.tmp"
    mv "$WORK/finalize.tmp" "$f"
  done
  return "$rc"
}

case "$MODE" in
  finalize)
    finalize
    exit $?
    ;;
  all)
    rc_all=0
    for row in r1 r2 r3 r4; do
      run_row "$row" || rc_all=1
    done
    finalize || rc_all=1
    exit "$rc_all"
    ;;
esac

BODY="$WORK/artifact-body.txt"
run_body > "$BODY" 2>&1
BODY_RC=$?
cat "$BODY" > "$OUT"

if [ "$BODY_RC" != "0" ]; then
  echo "MODE_FAILED=$MODE rc=$BODY_RC" >&2
  verify_lib_result fail >> "$OUT"
  echo "ARTIFACT:$OUT" >&2
  exit 1
fi

verify_lib_finish "$ISSUE" >> "$OUT"
LIB_RC=$?
echo "ARTIFACT:$OUT" >&2
sed -n '1,4p' "$OUT" >&2
tail -n 1 "$OUT" >&2
exit "$LIB_RC"

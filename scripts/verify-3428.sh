#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3428.sh — evidence runner for #3428
#   [Task] [Split of #3164] 签署件上传与审核状态机（weapp 相册/拍照可用）
#
# 用法：bash scripts/verify-3428.sh <r1|..|r12> [r1 ...]
#   r1  docs/evidence/3428/R1-upload.txt
#       go test -run '^TestAgreement3428Upload$' → 上传成功/坏输入拒绝 token
#   r2  docs/evidence/3428/R2-idempotent.txt
#       go test -run '^TestAgreement3428Idempotent$' → 幂等 token
#   r3  docs/evidence/3428/R3-review.txt
#       go test -run '^TestAgreement3428Review$' → 审核状态机 token
#   r4  docs/evidence/3428/R4-authz-storage.txt
#       go test -run '^TestAgreement3428Authz$' → 鉴权/私有存储 token
#   r5  docs/evidence/3428/R5-queue.txt
#       go test -run '^TestAgreement3428Queue$' → 待审队列 token
#   r6  docs/evidence/3428/R6-mobile-h5.txt
#       vitest agreement-sign-3428.test.jsx → 签署页 H5 render token
#   r7  docs/evidence/3428/R7-mobile-weapp.txt
#       vitest agreement-picker-3428.test.jsx → weapp 相册/拍照/PDF token
#   r8  docs/evidence/3428/R8-order-entry.txt
#       vitest agreement-sign-3428.test.jsx → 订单详情入口 token（H5 + weapp 副本）
#   r9  docs/evidence/3428/R9-weapp-build.txt
#       npm run build:weapp（Node 22）+ wxml 原生标签探针 + ESLint no-undef
#   r10 docs/evidence/3428/R10-pc-review.txt
#       node --test agreementReviewWiring-3428.test.mjs + PC ESLint
#   r11 docs/evidence/3428/R11-docs.txt
#       api.md §6.18 / ui.md / cases/lease.md / features.md 静态契约断言
#   r12 docs/evidence/3428/R12-mutation.txt
#       注错（重传写状态改错）→ 用例必红；恢复 → 必绿
#
# 约定：
#   * 首行 provenance（verify_lib_provenance）、末行 RESULT（verify_lib_finish 对账）。
#   * 每个模式只写自己的 artifact（先落 tmp/ 再 cp，避免 tracked 截断造成 dirty）。
#   * 重命令经 heavy-run.sh 持 host 锁（单条命令粒度，不包住整批）。
#   * verify_lib_finish 每次对账全部 12 行：首遍必有部分行 FAIL（预期）；
#     以第二遍（产物齐备、树干净）为验收值（Decision Lock D10）。
# =============================================================================
set -uo pipefail

MODES=()
while [ $# -gt 0 ]; do
  case "$1" in
    r[1-9]|r1[0-2]) MODES+=("$1"); shift ;;
    -h|--help) sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "usage: $0 <r1|..|r12> [r1 ...]" >&2; exit 2 ;;
  esac
done
[ "${#MODES[@]}" -gt 0 ] || { sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3428
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_REF="${FIX_REF:-HEAD}"
export FIX_REF

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" -- "$@"
  else
    "$@"
  fi
}

# 测试库参数：优先 backend/.env（与后端同一份配置）；缺失时用环境变量兜底。
if [ -f backend/.env ]; then
  set -a
  # shellcheck disable=SC1091
  . backend/.env
  set +a
fi
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-5432}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-tune_secret_2026}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
RESTORE_PENDING=0
restore_tracked() {
  if [ "${RESTORE_PENDING:-0}" = "1" ]; then
    RESTORE_PENDING=0
    [ -f "$WORK/agreement.go.bak" ] && cp "$WORK/agreement.go.bak" "$REPO/backend/handlers/agreement.go"
  fi
  rm -rf "$WORK"
}
trap restore_tracked EXIT

# emit_bare <file> — 把 `#3428 NAME=VALUE` 行转成契约 token 行 `NAME=VALUE`。
emit_bare() {
  local file="$1" name value line
  while IFS= read -r line; do
    name="${line%% *}"
    value="${line#* }"
    [ -n "$name" ] && [ -n "$value" ] || continue
    printf '%s=%s\n' "$name" "$value"
  done < <(grep -oE '#3428 [A-Za-z0-9_]+=[A-Za-z0-9_]+' "$file" 2>/dev/null \
    | sed 's/^#3428 //' | awk -F= '!seen[$1]++ {print $1" "$2}')
}

go_test_run() { # go_test_run <label> <regex>
  local label="$1" regex="$2" out="$WORK/$1.log" rc=0
  ( cd backend && heavy go test ./handlers -run "$regex" -count=1 -v ) > "$out" 2>&1 || rc=$?
  printf '# --- cd backend && go test ./handlers -run %s -count=1 -v (exit=%s) ---\n' "$regex" "$rc"
  emit_bare "$out"
  return 0
}

write_artifact() { # write_artifact <mode> <body-file>
  local mode="$1" body="$2" target
  case "$mode" in
    r1) target="$OUT_DIR/R1-upload.txt" ;;
    r2) target="$OUT_DIR/R2-idempotent.txt" ;;
    r3) target="$OUT_DIR/R3-review.txt" ;;
    r4) target="$OUT_DIR/R4-authz-storage.txt" ;;
    r5) target="$OUT_DIR/R5-queue.txt" ;;
    r6) target="$OUT_DIR/R6-mobile-h5.txt" ;;
    r7) target="$OUT_DIR/R7-mobile-weapp.txt" ;;
    r8) target="$OUT_DIR/R8-order-entry.txt" ;;
    r9) target="$OUT_DIR/R9-weapp-build.txt" ;;
    r10) target="$OUT_DIR/R10-pc-review.txt" ;;
    r11) target="$OUT_DIR/R11-docs.txt" ;;
    r12) target="$OUT_DIR/R12-mutation.txt" ;;
  esac
  {
    verify_lib_provenance "$ISSUE"
    cat "$body"
  } > "$WORK/final-$mode.txt"
  cp "$WORK/final-$mode.txt" "$target"
  # 对本合同全部 12 行对账，并把 VERIFY_* / RESULT 行追加进 artifact（#3046）。
  verify_lib_finish "$ISSUE" >> "$target" || RC=1
}

run_r1() { go_test_run r1 '^TestAgreement3428Upload$'; }
run_r2() { go_test_run r2 '^TestAgreement3428Idempotent$'; }
run_r3() { go_test_run r3 '^TestAgreement3428Review$'; }
run_r4() { go_test_run r4 '^TestAgreement3428Authz$'; }
run_r5() { go_test_run r5 '^TestAgreement3428Queue$'; }

run_vitest() { # run_vitest <mode> <test-file> <token-regex>
  local mode="$1" file="$2" re="$3" out="$WORK/$1.log" rc=0
  ( cd frontend-mobile && heavy npx vitest run --config vitest.config.js "scripts/page-smoke/$file" ) > "$out" 2>&1 || rc=$?
  printf '# --- cd frontend-mobile && npx vitest run --config vitest.config.js scripts/page-smoke/%s (exit=%s) ---\n' "$file" "$rc"
  grep -E "^(${re})" "$out" || true
  return 0
}

run_r6() { run_vitest r6 'agreement-sign-3428.test.jsx' 'R6_[A-Z0-9_]+=[A-Za-z0-9_]+'; }
run_r7() { run_vitest r7 'agreement-picker-3428.test.jsx' 'R7_[A-Z0-9_]+=[A-Za-z0-9_]+'; }
run_r8() { run_vitest r8 'agreement-sign-3428.test.jsx' 'R8_[A-Z0-9_]+=[A-Za-z0-9_]+'; }

run_r9() {
  local n22 roottmp build_rc=0 native route eslint_err=0 rc=0
  n22="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | tail -n 1 || true)"
  printf '# --- node22: %s ---\n' "${n22:-MISSING}"
  printf '# --- cd frontend-mobile && npm run build:weapp ---\n'
  if [ -n "$n22" ]; then
    ( cd frontend-mobile && PATH="$n22:$PATH" heavy npm run build:weapp ) > "$WORK/r9-build.log" 2>&1 || build_rc=$?
  else
    ( cd frontend-mobile && heavy npm run build:weapp ) > "$WORK/r9-build.log" 2>&1 || build_rc=$?
  fi
  printf 'build.exit=%s\n' "$build_rc"
  native="$(grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' frontend-mobile/dist-weapp --include='*.wxml' 2>/dev/null | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  route=0
  if grep -q '"pages-weapp/agreement-sign/index"' frontend-mobile/dist-weapp/app.json 2>/dev/null; then route=1; fi
  printf 'probe.native_wxml_hits=%s\n' "$native"
  printf 'probe.sign_route_registered=%s\n' "$route"

  printf '# --- cd frontend-mobile && npx eslint <changed mobile files> -f json ---\n'
  ( cd frontend-mobile && npx eslint \
      src/pages/AgreementSign.jsx \
      src/pages/OrderDetail.jsx \
      src/pages-weapp/order-detail/OrderDetail.jsx \
      src/app.config.ts \
      -f json ) > "$WORK/r9-eslint.json" 2>/dev/null || rc=$?
  eslint_err="$(python3 - "$WORK/r9-eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(x.get("errorCount", 0)) for x in data))
except Exception:
    print("ERR")
PY
)"
  printf 'eslint.exit=%s errors=%s\n' "$rc" "$eslint_err"

  printf 'R9_BUILD_EXIT=%s\n' "$build_rc"
  printf 'R9_NATIVE_TAGS=%s\n' "$native"
  printf 'R9_SIGN_ROUTE_REGISTERED=%s\n' "$route"
  printf 'R9_ESLINT_NOUNDEF=%s\n' "$eslint_err"
  if [ "$build_rc" = "0" ] && [ "$native" = "0" ] && [ "$route" = "1" ] && [ "$eslint_err" = "0" ]; then
    printf 'R9_OK=1\n'
  else
    printf 'R9_OK=0\n'
  fi
}

run_r10() {
  local out="$WORK/r10.log" rc=0 eslint_err=0 erc=0
  printf '# --- cd frontend-pc && node --test tests/agreementReviewWiring-3428.test.mjs ---\n'
  ( cd frontend-pc && heavy node --test tests/agreementReviewWiring-3428.test.mjs ) > "$out" 2>&1 || rc=$?
  printf 'node_test.exit=%s\n' "$rc"
  grep -E '^# (\\#)?3428 R10_[A-Z0-9_]+=[A-Za-z0-9_]+' "$out" | sed -E 's/^# (\\#)?3428 //' || true
  printf '# --- cd frontend-pc && npx eslint <changed pc files> -f json ---\n'
  ( cd frontend-pc && npx eslint \
      src/pages/admin/agreement/AgreementReview.jsx \
      src/services/api.js \
      src/config/menuPermissions.js \
      src/App.jsx \
      -f json ) > "$WORK/r10-eslint.json" 2>/dev/null || erc=$?
  eslint_err="$(python3 - "$WORK/r10-eslint.json" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(sum(int(x.get("errorCount", 0)) for x in data))
except Exception:
    print("ERR")
PY
)"
  printf 'eslint.exit=%s errors=%s\n' "$erc" "$eslint_err"
  printf 'R10_ESLINT_ERRORS=%s\n' "$eslint_err"
}

run_r11() {
  local sec="$WORK/3428-api-section.md" out="$WORK/r11-endpoint.txt" total unknown hits
  sed -n '/^### 6.18 /,/^## 七/p' docs/spec/api/api.md > "$sec"
  printf '# --- sed -n /^### 6.18 /,/^## 七/p docs/spec/api/api.md | scripts/api-endpoint-check.sh --check ---\n'
  bash scripts/api-endpoint-check.sh --check "$sec" > "$out" 2>&1 || true
  cat "$out"
  total="$(grep -oE 'TOTAL=[0-9]+' "$out" | tail -n1 | cut -d= -f2)"
  unknown="$(grep -oE 'UNKNOWN=[0-9]+' "$out" | tail -n1 | cut -d= -f2)"

  # §6.18 端点表行数（`| \`METHOD /api/...\`` 形式）
  hits="$(grep -cE '^\| `(GET|POST|PUT|DELETE|PATCH) /api/' "$sec" || true)"
  # 业务码：§6.18 业务码行中出现的 4 个业务码（未登录沿用通用 40100）
  local codes=0 c
  for c in 40002 40003 40300 40400; do
    if grep -E '业务码' "$sec" | grep -q "$c"; then
      codes=$((codes + 1))
    fi
  done
  local sm=0 s
  if grep -q '状态机' "$sec"; then
    sm=1
    for s in not_required not_uploaded pending_review approved rejected; do
      grep -q "$s" "$sec" || sm=0
    done
  fi
  local ui_sign=0 ui_review=0 cases_flow=0 features_chain=0
  grep -q '^### 2.15a 担保协议签署（顾客）' docs/spec/ui/ui.md && ui_sign=1
  grep -q '^### 2.15b 担保协议审核（员工，PC）' docs/spec/ui/ui.md && ui_review=1
  if grep -q '差额档担保协议（签署件上传与审核，#3428）' docs/cases/lease.md \
    && grep -q 'pending_review' docs/cases/lease.md \
    && grep -q '重新上传' docs/cases/lease.md \
    && grep -q '驳回原因' docs/cases/lease.md; then
    cases_flow=1
  fi
  if grep -q '协议材料链（#3428）' docs/spec/features.md && grep -q '担保协议模板' docs/spec/features.md; then
    features_chain=1
  fi

  printf 'R11_API_ENDPOINTS=%s\n' "$hits"
  printf 'R11_API_CODES=%s\n' "$codes"
  printf 'R11_API_STATE_MACHINE=%s\n' "$sm"
  printf 'R11_UI_SIGN=%s\n' "$ui_sign"
  printf 'R11_UI_REVIEW=%s\n' "$ui_review"
  printf 'R11_CASES_FLOW=%s\n' "$cases_flow"
  printf 'R11_FEATURES_CHAIN=%s\n' "$features_chain"
  printf 'R11_ENDPOINT_SECTION_TOTAL=%s\n' "${total:-0}"
  printf 'R11_ENDPOINT_UNKNOWN=%s\n' "${unknown:-ERR}"
  if [ "$hits" = "5" ] && [ "$codes" = "4" ] && [ "$sm" = "1" ] && [ "$ui_sign" = "1" ] \
    && [ "$ui_review" = "1" ] && [ "$cases_flow" = "1" ] && [ "$features_chain" = "1" ] \
    && [ "${total:-0}" = "5" ] && [ "${unknown:-x}" = "0" ]; then
    printf 'R11_OK=1\n'
  else
    printf 'R11_OK=0\n'
  fi
}

run_r12() {
  local src="backend/handlers/agreement.go" bak="$WORK/agreement.go.bak"
  local target='			"status":             models.AgreementStatusPendingReview,'
  local replacement='			"status":             models.AgreementStatusRejected,'
  local before after count red_rc=0 green_rc=0 applied=0 restored=0
  cp "$src" "$bak"
  RESTORE_PENDING=1
  before="$(sha256sum "$src" | awk '{print $1}')"
  count="$(grep -cF -- "$target" "$src" || true)"
  printf '# --- mutation: 重传写状态 PendingReview -> Rejected（命中数=%s） ---\n' "$count"
  if [ "$count" = "1" ]; then
    sed -i "s/\"status\":             models.AgreementStatusPendingReview,/\"status\":             models.AgreementStatusRejected,/" "$src"
    applied=1
  fi
  printf 'mutation.applied=%s\n' "$applied"
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3428Review$' -count=1 -v ) > "$WORK/r12-red.log" 2>&1 || red_rc=$?
  printf '# --- cd backend && go test ./handlers -run ^TestAgreement3428Review$ -count=1 -v (mutated exit=%s) ---\n' "$red_rc"
  cp "$bak" "$src"
  RESTORE_PENDING=0
  after="$(sha256sum "$src" | awk '{print $1}')"
  [ "$before" = "$after" ] && restored=1
  ( cd backend && heavy go test ./handlers -run '^TestAgreement3428Review$' -count=1 -v ) > "$WORK/r12-green.log" 2>&1 || green_rc=$?
  printf '# --- cd backend && go test ./handlers -run ^TestAgreement3428Review$ -count=1 -v (restored exit=%s) ---\n' "$green_rc"
  emit_bare "$WORK/r12-green.log"

  printf 'R12_MUTATION_APPLIED=%s\n' "$applied"
  if [ "$red_rc" != "0" ]; then printf 'R12_RED=1\n'; else printf 'R12_RED=0\n'; fi
  printf 'R12_RESTORED=%s\n' "$restored"
  if [ "$green_rc" = "0" ]; then printf 'R12_GREEN=1\n'; else printf 'R12_GREEN=0\n'; fi
  if [ "$applied" = "1" ] && [ "$red_rc" != "0" ] && [ "$restored" = "1" ] && [ "$green_rc" = "0" ]; then
    printf 'R12_OK=1\n'
  else
    printf 'R12_OK=0\n'
  fi
}

RC=0
for mode in "${MODES[@]}"; do
  body="$WORK/body-$mode.txt"
  case "$mode" in
    r1|r2|r3|r4|r5|r6|r7|r8|r9|r10|r11|r12) "run_$mode" > "$body" ;;
  esac
  write_artifact "$mode" "$body"
done

verify_lib_finish "$ISSUE" || RC=1
exit "$RC"

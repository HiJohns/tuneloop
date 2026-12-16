#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3087.sh — evidence runner for #3087
#   S1 邀请展示合并、计数与「我的」tab 角标
#
# 用法：bash scripts/verify-3087.sh <r1|r2|r3|r4|r5|r6|r7>
#   r1  docs/evidence/3087/R1-merge.txt      同商户合并 + 计数（8 组 fixture，生产 handler 直测）
#   r2  docs/evidence/3087/R2-resolver.txt   商户解析单一实现（5 例，fail-closed）
#   r3  docs/evidence/3087/R3-label-flip.txt 翻转后的 #3061 端点语义（merchant_member 被抑制）
#   r4  docs/evidence/3087/R4-badge-unit.txt profileBadgeTotal 纯函数（node --test）
#   r5  docs/evidence/3087/R5-h5-render.txt  H5 渲染：合并条目 + 行角标 + 「我的」角标
#   r6  docs/evidence/3087/R6-weapp-render.txt weapp 渲染：同上（员工兼师傅）
#   r7  docs/evidence/3087/R7-contract-lint.txt 文档/契约字段集合 + 变更文件 ESLint
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账）。
#   * token 的唯一源是计划 `## Evidence Contract`；本脚本只计算取值。
#   * r1/r2/r3 只用一次性测试库（POSTGRES_PORT=15433 / TUNELOOP_TEST_DB），不碰开发库。
#   * 重命令（go build / go test / vitest / eslint / node --test）经 host 锁
#     （~/.config/opencode/scripts/heavy-run.sh），锁只覆盖单条命令。
#   * 不跑全量 `go test ./...` / `npm run smoke`（P20）：只跑本单定向用例。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="25a6797b77813379538253b04ecacd822f1823f9"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6|r7) ;;
  *)
    sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3087
OUT_DIR="docs/evidence/$ISSUE"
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

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

if ! verify_lib_provenance "$ISSUE"; then
  echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
  exit 2
fi
printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

# go_token NAME LOG [DEFAULT] — `<TOKEN_PREFIX> NAME=value` 的最后一次取值
# （默认 I3087_TOKEN；r3 跑的是 #3061 用例，前缀为 I3061_TOKEN）
go_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "${TOKEN_PREFIX:-I3087_TOKEN} ${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | sed 's/.*=//')"
  printf '%s\n' "${value:-$fallback}"
}

# out_token NAME LOG [DEFAULT] — node/vitest stdout 里的 `NAME=value`（可能有 `# ` 前缀）
out_token() {
  local name="$1" file="$2" fallback="${3:-0}" value
  value="$(grep -oE "${name}=[0-9]+" "$file" 2>/dev/null | tail -n 1 | cut -d= -f2)"
  printf '%s\n' "${value:-$fallback}"
}

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# 一次性测试库（与 #3061/#2979 同口径的 15433 实例），绝不连开发库。
export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_$ISSUE}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-$ISSUE}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export TMPDIR="${TMPDIR:-$HOME/.cache/tmp}"
mkdir -p "$GOCACHE" "$TMPDIR" 2>/dev/null || true

NODE_ENV_SETUP='
export NVM_DIR="$HOME/.nvm"
[ -s "$NVM_DIR/nvm.sh" ] && . "$NVM_DIR/nvm.sh" >/dev/null 2>&1
nvm use 22 >/dev/null 2>&1 || true
'

# run_go_test <label> <run-regex> <logfile> → echoes exit code
run_go_test() {
  local label="$1" pattern="$2" log="$3" rc
  ( cd backend && heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$log" 2>&1
  rc=$?
  echo "## $label (go test ./handlers -run '$pattern')"
  grep -E "I3087_TOKEN|^--- |^ok |^FAIL" "$log" | tail -40
  return "$rc"
}

case "$MODE" in
  r1)
    ( cd backend && heavy go build ./... ) > "$WORK/build.log" 2>&1
    BUILD_EXIT=$?
    echo "## go build ./..."
    tail -5 "$WORK/build.log"
    emit BUILD_EXIT "$BUILD_EXIT"

    run_go_test "merge cases" '^TestListMyPendingInvitationsMerge3087$' "$WORK/r1.log"
    GO_EXIT=$?
    emit GO_TEST_EXIT "$GO_EXIT"

    for token in \
      MERGE_CASES MERGE_FAIL \
      MERGE_ROWS_SITE_AND_MERCHANT MERGE_ROWS_MERCHANT_ONLY MERGE_ROWS_DUP_MERCHANT \
      MERGE_ROWS_SAME_NAME MERGE_ROWS_MERCHANT_STAFF MERGE_ROWS_AMBIGUOUS MERGE_ROWS_TWO_SITES \
      GROUP_COUNT_MATCH SUPPRESSED_IN_GROUP_IDS SUPPRESSED_NOT_IN_LIST MERCHANT_ID_PRESENT; do
      emit "$token" "$(go_token "$token" "$WORK/r1.log" 0)"
    done
    ;;

  r2)
    run_go_test "resolver cases" '^TestResolveMerchantForInvite3087$' "$WORK/r2.log"
    GO_EXIT=$?
    emit GO_TEST_EXIT "$GO_EXIT"
    for token in \
      RESOLVER_CASES RESOLVER_FAIL RESOLVER_ORG_WINS RESOLVER_TENANT_FALLBACK \
      RESOLVER_SITE_ORG_FALLBACK RESOLVER_AMBIGUOUS_EMPTY RESOLVER_UNKNOWN_EMPTY \
      RESOLVER_MERCHANT_LEVEL RESOLVER_NAME_SAME; do
      emit "$token" "$(go_token "$token" "$WORK/r2.log" 0)"
    done
    ;;

  r3)
    TOKEN_PREFIX=I3061_TOKEN
    run_go_test "flipped #3061 endpoint semantics" '^TestListMyPendingInvitations3061$' "$WORK/r3.log"
    GO_EXIT=$?
    emit GO_TEST_EXIT "$GO_EXIT"
    for token in \
      PENDING_ROWS PENDING_LABELS_OK PENDING_RAW_LEAK \
      PENDING_MERCHANT_MEMBER_SUPPRESSED PENDING_MERCHANT_ID_SET; do
      emit "$token" "$(go_token "$token" "$WORK/r3.log" 0)"
    done
    ;;

  r4)
    (
      cd "$REPO/frontend-mobile" || exit 2
      eval "$NODE_ENV_SETUP"
      heavy node --test src/utils/profileBadge.test.mjs
    ) > "$WORK/node.log" 2>&1
    NODE_EXIT=$?
    strip_ansi "$WORK/node.log" > "$WORK/node.clean.log"
    echo "## node --test src/utils/profileBadge.test.mjs"
    grep -E "BADGE_|^# (pass|fail)" "$WORK/node.clean.log" | tail -20
    emit NODE_TEST_EXIT "$NODE_EXIT"
    for token in \
      BADGE_CASES BADGE_FAIL BADGE_CUSTOMER BADGE_STAFF BADGE_PURE_TECH \
      BADGE_ZERO BADGE_INVALID_SAFE BADGE_ENTRY_COUNT; do
      emit "$token" "$(out_token "$token" "$WORK/node.clean.log" 0)"
    done
    ;;

  r5)
    VITEST_BIN="./node_modules/.bin/vitest"
    if [ ! -x "$REPO/frontend-mobile/$VITEST_BIN" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile"
      for token in H5_INVITE_ROWS H5_JOIN_ROW_BADGE H5_MODAL_MERCHANT H5_MODAL_SITE_ROLE H5_MODAL_RAW_CODE H5_PREFIX_RED; do
        emit "$token" 0
      done
      emit H5_NAV_BADGE 0
      emit H5_RENDER_ERRORS 1
      emit VITEST_EXIT 1
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    (
      cd "$REPO/frontend-mobile" || exit 2
      eval "$NODE_ENV_SETUP"
      heavy "$VITEST_BIN" run --config vitest.config.js scripts/page-smoke/invite-merge-badge-3087.test.jsx
    ) > "$WORK/vitest.log" 2>&1
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    echo "## vitest invite-merge-badge-3087"
    grep -E "^H5_|Test Files|^ *Tests " "$WORK/vitest.clean.log" | tail -20
    emit VITEST_EXIT "$VITEST_EXIT"
    for token in \
      H5_INVITE_ROWS H5_JOIN_ROW_BADGE H5_NAV_BADGE H5_MODAL_MERCHANT H5_MODAL_SITE_ROLE \
      H5_MODAL_RAW_CODE H5_RENDER_ERRORS H5_PREFIX_RED; do
      emit "$token" "$(out_token "$token" "$WORK/vitest.clean.log" 0)"
    done
    ;;

  r6)
    VITEST_BIN="./node_modules/.bin/vitest"
    if [ ! -x "$REPO/frontend-mobile/$VITEST_BIN" ]; then
      echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/vitest not found — run npm ci in frontend-mobile"
      for token in WEAPP_INVITE_ROWS WEAPP_JOIN_ROW_BADGE WEAPP_NAV_BADGE WEAPP_PREFIX_RED; do
        emit "$token" 0
      done
      emit WEAPP_RENDER_ERRORS 1
      emit VITEST_EXIT 1
      verify_lib_finish "$ISSUE"
      exit $?
    fi
    (
      cd "$REPO/frontend-mobile" || exit 2
      eval "$NODE_ENV_SETUP"
      heavy "$VITEST_BIN" run --config vitest.config.js scripts/page-smoke/weapp-profile-badge-3087.test.jsx
    ) > "$WORK/vitest.log" 2>&1
    VITEST_EXIT=$?
    strip_ansi "$WORK/vitest.log" > "$WORK/vitest.clean.log"
    echo "## vitest weapp-profile-badge-3087"
    grep -E "^WEAPP_|Test Files|^ *Tests " "$WORK/vitest.clean.log" | tail -20
    emit VITEST_EXIT "$VITEST_EXIT"
    for token in \
      WEAPP_INVITE_ROWS WEAPP_JOIN_ROW_BADGE WEAPP_NAV_BADGE WEAPP_RENDER_ERRORS WEAPP_PREFIX_RED; do
      emit "$token" "$(out_token "$token" "$WORK/vitest.clean.log" 0)"
    done
    ;;

  r7)
    API_DOC="docs/spec/api/api.md"
    UI_DOC="docs/spec/ui/ui.md"
    HANDLER="backend/handlers/staff_invite.go"
    NEW_KEYS="merchant_id group_key group_count group_invite_ids"

    echo "# 契约字段集合（handler ↔ api.md）"
    code_missing=0
    doc_missing=0
    for key in $NEW_KEYS; do
      if grep -q "\"$key\":" "$HANDLER"; then
        echo "CODE_HAS $key"
      else
        code_missing=$((code_missing + 1))
        echo "CODE_MISSING $key"
      fi
      if grep -q "\`$key\`" "$API_DOC"; then
        echo "DOC_HAS $key"
      else
        doc_missing=$((doc_missing + 1))
        echo "DOC_MISSING $key"
      fi
    done
    count_ok=0
    grep -q 'data.count' "$API_DOC" && count_ok=1
    unimplemented_doc=0
    grep -q 'group_role_ids' "$API_DOC" && unimplemented_doc=1

    api_doc_fields=0
    if [ "$code_missing" = "0" ] && [ "$doc_missing" = "0" ] && [ "$count_ok" = "1" ]; then
      api_doc_fields=1
    fi
    code_doc_fields_match=0
    if [ "$code_missing" = "0" ] && [ "$doc_missing" = "0" ] && [ "$unimplemented_doc" = "0" ]; then
      code_doc_fields_match=1
    fi

    # 合并规则句（歧义/悬空不合并 + 计数口径）
    api_doc_group_rules=0
    if grep -q '合并口径' "$API_DOC" && grep -q '合并后的条目数' "$API_DOC" && grep -q 'merchant_member' "$API_DOC"; then
      api_doc_group_rules=1
    fi

    # ui.md §2.20：tab 数字 = 徽标之和（同源纯函数）
    doc_badge_sum=0
    if grep -q '可见数字徽标之和' "$UI_DOC" && grep -q 'profileBadgeTotal' "$UI_DOC"; then
      doc_badge_sum=1
    fi
    # ui.md §2.6.4：「加入商户」行数量角标 + 合并条目
    doc_join_count=0
    if grep -q '数量角标' "$UI_DOC" && grep -q '合并后的条目数角标' "$UI_DOC"; then
      doc_join_count=1
    fi

    echo "# 文档口径"
    grep -n '合并口径' "$API_DOC" | head -2
    grep -n '可见数字徽标之和' "$UI_DOC" | head -2
    grep -n '合并后的条目数角标' "$UI_DOC" | head -2

    # 5 个变更前端文件的 ESLint（no-undef = 0；warning 不阻塞）
    ( cd frontend-mobile && eval "$NODE_ENV_SETUP" && \
      heavy ./node_modules/.bin/eslint --format json \
        src/pages/Profile.jsx \
        src/pages-weapp/Profile.jsx \
        src/components/JoinSiteModal.jsx \
        src/utils/profileBadge.mjs \
        src/utils/profileBadge.test.mjs \
        scripts/page-smoke/invite-merge-badge-3087.test.jsx \
        scripts/page-smoke/weapp-profile-badge-3087.test.jsx ) > "$WORK/eslint.json" 2> "$WORK/eslint.err"
    ESLINT_EXIT=$?
    LINT_NO_UNDEF=0
    LINT_ERRORS=0
    if command -v jq >/dev/null 2>&1 && jq -e . "$WORK/eslint.json" >/dev/null 2>&1; then
      LINT_NO_UNDEF="$(jq '[.[] | .messages[] | select(.ruleId == "no-undef")] | length' "$WORK/eslint.json" 2>/dev/null || echo 0)"
      LINT_ERRORS="$(jq '[.[] | .errorCount] | add // 0' "$WORK/eslint.json" 2>/dev/null || echo 0)"
    else
      LINT_NO_UNDEF="$(grep -c 'no-undef' "$WORK/eslint.err" 2>/dev/null || true)"
      LINT_ERRORS="$(grep -cE 'error' "$WORK/eslint.err" 2>/dev/null || true)"
    fi
    case "${LINT_NO_UNDEF:-}" in ''|*[!0-9]*) LINT_NO_UNDEF=1 ;; esac
    case "${LINT_ERRORS:-}" in ''|*[!0-9]*) LINT_ERRORS=1 ;; esac
    echo "# ESLint: exit=$ESLINT_EXIT errors=$LINT_ERRORS no-undef=$LINT_NO_UNDEF"

    emit API_DOC_FIELDS "$api_doc_fields"
    emit API_DOC_GROUP_RULES "$api_doc_group_rules"
    emit DOC_BADGE_SUM "$doc_badge_sum"
    emit DOC_JOIN_COUNT "$doc_join_count"
    emit CODE_DOC_FIELDS_MATCH "$code_doc_fields_match"
    emit ESLINT_EXIT "$ESLINT_EXIT"
    emit LINT_NO_UNDEF "$LINT_NO_UNDEF"
    ;;
esac

verify_lib_finish "$ISSUE"
exit $?

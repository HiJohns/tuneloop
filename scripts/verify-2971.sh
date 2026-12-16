#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2971.sh — 证据生成器（#2971 IAM 账户操作面收口）
#
# 行定义（Accepted Plan #2971 Rev 1 / Decision Lock D1–D8）：
#   r1  写面红绿：site_admin 持 bit15-17 仍被拒；去掉门控后必红；源码必须还原
#                                       → docs/evidence/2971/R1-redgreen.txt
#   r2  写面角色 × 位图矩阵（6 用例）    → docs/evidence/2971/R2-role-matrix.txt
#   r3  读面-搜索（角色门控 + 跨租户排除）→ docs/evidence/2971/R3-search-scope.txt
#   r4  读面-查询（拒绝时机 + 转义 + token 转发）→ docs/evidence/2971/R4-lookup-gate.txt
#   r5  文档口径（api.md §2.6.1/§2.6.6/§2.6.7/§10.18.1、permissions.md §4.3）
#                                       → docs/evidence/2971/R5-docs.txt
#   r6  编译 / 定向测试 / 编译冒烟 / gofmt / vet / 端点注册
#                                       → docs/evidence/2971/R6-build.txt
#
# 用法：bash scripts/verify-2971.sh r1|r2|r3|r4|r5|r6
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       次行 `GENERATED_AT_HEAD=<sha>`；末行 `# RESULT=PASS|FAIL`
# 只输出 TOKEN=VALUE 与 --- PASS/FAIL，不回显裸 go test 命令行（P20）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="ddc709d97e45ffd50533bf8838ffe940a338efc3"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r5|r6) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r5|r6>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2971
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

# ---- 固定测试环境（与 #2934/#2955/#2958 同口径的一次性 PG） ----
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2971}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2971}"
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
export TMPDIR="${TMPDIR:-$REPO/tmp}"
mkdir -p "$GOCACHE" "$TMPDIR" 2>/dev/null || true

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

PROXY_SRC="backend/handlers/iam_proxy.go"
TEST_SRC="backend/handlers/iam_account_ops_2971_test.go"
API_DOC="docs/spec/api/api.md"
PERM_DOC="docs/spec/permissions.md"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2

restore_src() { git checkout -- "$PROXY_SRC" 2>/dev/null || true; }
trap 'restore_src; rm -f "$LOG" "$RAW"' EXIT
: > "$LOG"

finish() {
  local art="$OUT_DIR/$1"
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n%s\n' "$PROV" "GENERATED_AT_HEAD=$HEAD_SHA"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

extract_tokens() { # raw-log
  grep -E '^(CASE_[A-Z0-9_]+|MATRIX_[A-Z0-9_]+|READ_MATRIX_[A-Z0-9_]+)=[0-9]+$' "$1" | sort -u || true
}

run_go_test() { # -run pattern raw-log
  local pattern=$1 out=$2
  ( cd backend && heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$out" 2>&1
  echo $?
}

case "$MODE" in
r1)
  rc_green="$(run_go_test '^TestIAMAccountOps2971_UpdateSiteAdminDenied$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc_green" >> "$LOG"
  [ "$rc_green" = "0" ] || RC=1
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMAccountOps2971_UpdateSiteAdminDenied' "$RAW" >> "$LOG" || true

  if ! grep -Fq -- 'if iamUpdateUserDenied(ctx) {' "$PROXY_SRC"; then
    echo "RED_PATCH_APPLIED=0" >> "$LOG"; RC=1
  else
    python3 - "$PROXY_SRC" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
block = re.compile(r'\n\tif iamUpdateUserDenied\(ctx\) \{\n\t\trespondIAMAccountOpDenied\(c\)\n\t\treturn\n\t\}\n', re.M)
new, n = block.subn('\n', s, count=1)
if n != 1:
    sys.stderr.write('RED_PATCH_FAILED\n')
    sys.exit(1)
open(p, 'w', encoding='utf-8').write(new)
PY
    if [ $? -ne 0 ]; then
      echo "RED_PATCH_APPLIED=0" >> "$LOG"; RC=1
    else
      echo "RED_PATCH_APPLIED=1" >> "$LOG"
      rc_red="$(run_go_test '^TestIAMAccountOps2971_UpdateSiteAdminDenied$' "$RAW")"
      echo "RED_TEST_EXIT=$rc_red" >> "$LOG"
      if [ "$rc_red" = "0" ]; then
        echo "RED_SAMPLE_STILL_GREEN=1" >> "$LOG"; RC=1
      else
        echo "RED_SAMPLE_STILL_GREEN=0" >> "$LOG"
      fi
      grep -E '^--- (PASS|FAIL): TestIAMAccountOps2971_UpdateSiteAdminDenied' "$RAW" >> "$LOG" || true
    fi
    restore_src
    if git diff --quiet -- "$PROXY_SRC"; then
      echo "GATE_RESTORED=1" >> "$LOG"
    else
      echo "GATE_RESTORED=0" >> "$LOG"; RC=1
    fi
  fi

  require_tokens "$LOG" "GREEN_TEST_EXIT=0" "CASE_SA_UPDATE_HTTP=403" "CASE_SA_UPDATE_CODE=40301" \
    "CASE_SA_UPDATE_NEED_APPLY=1" "CASE_SA_UPDATE_IAM_CALLS=0" "CASE_SA_UPDATE_MSG_ZH=1" \
    "RED_TEST_EXIT=1" "GATE_RESTORED=1"
  if [ "$RC" = "0" ]; then echo "R1_OK=1" >> "$LOG"; else echo "R1_OK=0" >> "$LOG"; fi
  finish "R1-redgreen.txt"
  ;;
r2)
  rc="$(run_go_test '^TestIAMAccountOps2971_UpdateRoleBitMatrix$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMAccountOps2971_UpdateRoleBitMatrix' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "MATRIX_CASES=6" "MATRIX_FAIL=0" \
    "CASE_UPDATE_SA_HTTP=403" "CASE_UPDATE_SA_CALLS=0" \
    "CASE_UPDATE_SM_LEGACY_HTTP=403" "CASE_UPDATE_SM_LEGACY_CALLS=0" \
    "CASE_UPDATE_SM_OTHERBIT_HTTP=403" \
    "CASE_UPDATE_MA_HTTP=200" "CASE_UPDATE_MA_CALLS=1" \
    "CASE_UPDATE_NSA_HTTP=200" "CASE_UPDATE_NOTENANT_HTTP=401"
  if [ "$RC" = "0" ]; then echo "R2_OK=1" >> "$LOG"; else echo "R2_OK=0" >> "$LOG"; fi
  finish "R2-role-matrix.txt"
  ;;
r3)
  rc="$(run_go_test '^TestIAMAccountOps2971_SearchIsolation$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMAccountOps2971_SearchIsolation' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "READ_MATRIX_CASES=5" "READ_MATRIX_FAIL=0" \
    "CASE_SEARCH_SA_HTTP=403" "CASE_SEARCH_SA_NEED_APPLY=1" \
    "CASE_SEARCH_SM_HTTP=403" "CASE_SEARCH_CUSTOMER_HTTP=403" \
    "CASE_SEARCH_MA_ROWS=1" "CASE_SEARCH_MA_CROSS_TENANT=0" "CASE_SEARCH_NSA_ROWS=2"
  if [ "$RC" = "0" ]; then echo "R3_OK=1" >> "$LOG"; else echo "R3_OK=0" >> "$LOG"; fi
  finish "R3-search-scope.txt"
  ;;
r4)
  rc="$(run_go_test '^TestIAMAccountOps2971_LookupGateAndEscape$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMAccountOps2971_LookupGateAndEscape' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" "CASE_LOOKUP_SA_HTTP=403" "CASE_LOOKUP_SA_IAM_CALLS=0" \
    "CASE_LOOKUP_MA_HTTP=200" "CASE_LOOKUP_MA_IAM_CALLS=1" \
    "CASE_LOOKUP_ESCAPE_OK=1" "CASE_LOOKUP_TOKEN_FORWARDED=1"
  if [ "$RC" = "0" ]; then echo "R4_OK=1" >> "$LOG"; else echo "R4_OK=0" >> "$LOG"; fi
  finish "R4-lookup-gate.txt"
  ;;
r5)
  # §2.6.1 lookup：角色门控 + 参数名纠正
  awk '/^#### 2\.6\.1/{on=1} on && /^#### 2\.6\.2/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- '权限与门控（#2971）' "$RAW" && grep -Fq -- 'merchant_admin' "$RAW" \
     && grep -Fq -- '40301' "$RAW" && grep -Fq -- '| identifier |' "$RAW"; then
    echo "DOC_API_LOOKUP_GATE=1" >> "$LOG"
  else
    echo "DOC_API_LOOKUP_GATE=0" >> "$LOG"; RC=1
  fi

  # §2.6.6 search：新增条目 + 范围隔离
  awk '/^#### 2\.6\.6/{on=1} on && /^#### 2\.6\.7/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'GET /api/iam/users/search' "$RAW" && grep -Fq -- '范围隔离' "$RAW" \
     && grep -Fq -- 'GetVisibleOrgIDs' "$RAW"; then
    echo "DOC_API_SEARCH_GATE=1" >> "$LOG"
  else
    echo "DOC_API_SEARCH_GATE=0" >> "$LOG"; RC=1
  fi

  # §2.6.7 update：新增条目 + bit18 + 系统级豁免
  awk '/^#### 2\.6\.7/{on=1} on && /^### 2\.7 /{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'PUT /api/iam/users/:id' "$RAW" && grep -Fq -- 'user:update' "$RAW" \
     && grep -Fq -- 'system_admin' "$RAW" && grep -Fq -- '仅商户管理员可操作用户账户，请提交申请' "$RAW"; then
    echo "DOC_API_UPDATE_GATE=1" >> "$LOG"
  else
    echo "DOC_API_UPDATE_GATE=0" >> "$LOG"; RC=1
  fi

  # §10.18.1 门控表：两个新行 + 操作面文案
  awk '/^#### 10\.18\.1/{on=1} on && /^#### 10\.18\.2/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'PUT /api/iam/users/:id' "$RAW" && grep -Fq -- 'GET /api/iam/users/search' "$RAW" \
     && grep -Fq -- '仅商户管理员可操作用户账户，请提交申请' "$RAW"; then
    echo "DOC_API_GATE_ROW=1" >> "$LOG"
  else
    echo "DOC_API_GATE_ROW=0" >> "$LOG"; RC=1
  fi

  # permissions §4.3：例外登记 + 全局语义不变
  awk '/^### 4\.3/{on=1} on && /^## /{exit} on{print}' "$PERM_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'PUT /api/iam/users/:id' "$RAW" && grep -Fq -- 'user:update' "$RAW" \
     && grep -Fq -- 'GetVisibleOrgIDs' "$RAW" && grep -Fq -- '不变' "$RAW"; then
    echo "DOC_PERM_EXCEPTION=1" >> "$LOG"
  else
    echo "DOC_PERM_EXCEPTION=0" >> "$LOG"; RC=1
  fi

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi
  require_tokens "$LOG" "DOC_API_LOOKUP_GATE=1" "DOC_API_SEARCH_GATE=1" "DOC_API_UPDATE_GATE=1" \
    "DOC_API_GATE_ROW=1" "DOC_PERM_EXCEPTION=1" "DOCS_EXIT=0"
  if [ "$RC" = "0" ]; then echo "R5_OK=1" >> "$LOG"; else echo "R5_OK=0" >> "$LOG"; fi
  finish "R5-docs.txt"
  ;;
r6)
  ( cd backend && heavy go build ./... ) > "$RAW" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  rc="$(run_go_test '^TestIAMAccountOps2971' "$RAW")"
  echo "TARGETED_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1

  ( cd backend && heavy go test ./handlers -run '^$' -count=1 ) > "$RAW" 2>&1
  smoke_rc=$?
  echo "COMPILE_SMOKE_EXIT=$smoke_rc" >> "$LOG"
  [ "$smoke_rc" = "0" ] || RC=1

  fmt_hits="$(gofmt -l "$PROXY_SRC" "$TEST_SRC" 2>/dev/null || true)"
  if [ -z "$fmt_hits" ]; then
    echo "GOFMT_DIFF=0" >> "$LOG"
  else
    echo "GOFMT_DIFF=$(printf '%s\n' "$fmt_hits" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$fmt_hits" >> "$LOG"
    RC=1
  fi

  ( cd backend && heavy go vet ./handlers ) > "$RAW" 2>&1
  vet_rc=$?
  echo "VET_EXIT=$vet_rc" >> "$LOG"
  [ "$vet_rc" = "0" ] || RC=1

  printf 'PUT /api/iam/users/:id\nGET /api/iam/users/search\nGET /api/iam/users/lookup\nPOST /api/iam/users\n' > "$TMPDIR/ep-$ISSUE.txt"
  ep_out="$(bash scripts/api-endpoint-check.sh --check "$TMPDIR/ep-$ISSUE.txt" 2>&1)"
  ep_rc=$?
  summary="$(printf '%s\n' "$ep_out" | tail -1)"
  printf '%s\n' "$summary" >> "$LOG"
  ep_unknown="$(printf '%s' "$summary" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p')"
  ep_total="$(printf '%s' "$summary" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
  echo "ENDPOINT_UNKNOWN=${ep_unknown:-missing}" >> "$LOG"
  echo "ENDPOINT_TOTAL=${ep_total:-missing}" >> "$LOG"
  if [ "$ep_rc" = "0" ] && [ "${ep_unknown:-x}" = "0" ] && [ "${ep_total:-0}" = "4" ]; then
    echo "ENDPOINT_OK=1" >> "$LOG"
  else
    echo "ENDPOINT_OK=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "BUILD_EXIT=0" "TARGETED_TEST_EXIT=0" "COMPILE_SMOKE_EXIT=0" \
    "GOFMT_DIFF=0" "VET_EXIT=0" "ENDPOINT_OK=1" "ENDPOINT_UNKNOWN=0" "ENDPOINT_TOTAL=4"
  if [ "$RC" = "0" ]; then echo "R6_OK=1" >> "$LOG"; else echo "R6_OK=0" >> "$LOG"; fi
  finish "R6-build.txt"
  ;;
esac

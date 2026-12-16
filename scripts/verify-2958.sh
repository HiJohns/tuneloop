#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2958.sh — 证据生成器（#2958 POST /api/iam/users 权限收口）
#
# 行定义（Accepted Plan #2958 Rev 1 / Decision Lock D1–D8）：
#   r1  红绿：site_admin 持 bit17 仍被拒；去掉门控后必红；源码必须还原
#                                       → docs/evidence/2958/R1-redgreen.txt
#   r2  角色 × 位图矩阵（6 用例，含 legacy 直通面与两个不误伤正向）
#                                       → docs/evidence/2958/R2-role-matrix.txt
#   r3  文档口径（api.md §2.6.2 权限行 / §10.18.1 表行 / permissions.md §4.3 例外）
#                                       → docs/evidence/2958/R3-docs.txt
#   r4  编译 / 编译冒烟 / gofmt / 端点注册 → docs/evidence/2958/R4-build.txt
#
# 用法：bash scripts/verify-2958.sh r1|r2|r3|r4
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       次行 `GENERATED_AT_HEAD=<sha>`；末行 `# RESULT=PASS|FAIL`
# 只输出 TOKEN=VALUE 与 --- PASS/FAIL，不回显裸 go test 命令行（P20）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="3e5c22a943b15faa5ac8998140084d8309e24e52"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2958
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

export PATH="/usr/local/go/bin:$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"

# ---- 固定测试环境（与 #2934/#2955 同口径的一次性 PG） ----
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2958}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-2958}"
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
TEST_SRC="backend/handlers/iam_create_user_2958_test.go"
API_DOC="docs/spec/api/api.md"
PERM_DOC="docs/spec/permissions.md"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2

# 红样期间必须无条件还原源码（任何退出路径）。
restore_src() {
  git checkout -- "$PROXY_SRC" 2>/dev/null || true
}
trap 'restore_src; rm -f "$LOG" "$RAW"' EXIT
: > "$LOG"

finish() {
  local name=$1 art="$OUT_DIR/$1"
  if [ "$RC" = "0" ]; then
    printf '# RESULT=PASS\n' >> "$LOG"
  else
    printf '# RESULT=FAIL\n' >> "$LOG"
  fi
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

run_go_test() { # -run pattern raw-log
  local pattern=$1 out=$2
  ( cd backend && heavy go test ./handlers -run "$pattern" -count=1 -v ) > "$out" 2>&1
  echo $?
}

# 仅抽取 TOKEN=VALUE / PASS|FAIL 行（避免把裸命令行写进证据）。
extract_tokens() { # raw-log
  grep -E '^(CASE_[A-Z0-9_]+|MATRIX_[A-Z0-9_]+)=[0-9]+$' "$1" | sort -u || true
}

case "$MODE" in
r1)
  # ---- 绿：HEAD 上门控生效 ----
  rc_green="$(run_go_test '^TestIAMCreateUser2958_SiteAdminDenied$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc_green" >> "$LOG"
  [ "$rc_green" = "0" ] || RC=1
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMCreateUser2958_SiteAdminDenied' "$RAW" >> "$LOG" || true

  # ---- 红：在干净工作树上临时删除门控调用，重跑必须 FAIL ----
  if ! grep -Fq -- 'if iamCreateUserDenied(ctx) {' "$PROXY_SRC"; then
    echo "RED_PATCH_APPLIED=0" >> "$LOG"; RC=1
  else
    python3 - "$PROXY_SRC" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
block = re.compile(r'\n\tif iamCreateUserDenied\(ctx\) \{\n\t\trespondSiteAdminDirectCreateDenied\(c\)\n\t\treturn\n\t\}\n', re.M)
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
      rc_red="$(run_go_test '^TestIAMCreateUser2958_SiteAdminDenied$' "$RAW")"
      echo "RED_TEST_EXIT=$rc_red" >> "$LOG"
      # 红样必须失败（1 = 断言被门控缺失捕获）
      if [ "$rc_red" = "0" ]; then
        echo "RED_SAMPLE_STILL_GREEN=1" >> "$LOG"; RC=1
      else
        echo "RED_SAMPLE_STILL_GREEN=0" >> "$LOG"
      fi
      grep -E '^--- (PASS|FAIL): TestIAMCreateUser2958_SiteAdminDenied' "$RAW" >> "$LOG" || true
    fi
    restore_src
    if git diff --quiet -- "$PROXY_SRC"; then
      echo "GATE_RESTORED=1" >> "$LOG"
    else
      echo "GATE_RESTORED=0" >> "$LOG"; RC=1
    fi
  fi

  require_tokens "$LOG" "GREEN_TEST_EXIT=0" "CASE_SA_HTTP=403" "CASE_SA_CODE=40301" \
    "CASE_SA_CREATES=0" "CASE_SA_NEED_APPLY=1" "RED_TEST_EXIT=1" "GATE_RESTORED=1"
  if [ "$RC" = "0" ]; then echo "R1_OK=1" >> "$LOG"; else echo "R1_OK=0" >> "$LOG"; fi
  finish "R1-redgreen.txt"
  ;;
r2)
  rc="$(run_go_test '^TestIAMCreateUser2958_RoleBitMatrix$' "$RAW")"
  echo "GREEN_TEST_EXIT=$rc" >> "$LOG"
  extract_tokens "$RAW" >> "$LOG"
  grep -E '^--- (PASS|FAIL): TestIAMCreateUser2958_RoleBitMatrix' "$RAW" >> "$LOG" || true
  [ "$rc" = "0" ] || RC=1

  require_tokens "$LOG" "MATRIX_CASES=6" "MATRIX_FAIL=0" \
    "CASE_SA_BIT17_HTTP=403" "CASE_SM_LEGACY_HTTP=403" "CASE_SM_LEGACY_CREATES=0" \
    "CASE_SM_OTHERBIT_HTTP=403" "CASE_MA_HTTP=200" "CASE_MA_CREATES=1" \
    "CASE_NSA_HTTP=200" "CASE_NOTENANT_HTTP=401"
  if [ "$RC" = "0" ]; then echo "R2_OK=1" >> "$LOG"; else echo "R2_OK=0" >> "$LOG"; fi
  finish "R2-role-matrix.txt"
  ;;
r3)
  # §2.6.2「创建 IAM 用户 (JIT)」一节：必须有权限与门控小节。
  awk '/^#### 2\.6\.2/{on=1} on && /^#### 2\.6\.3/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'user:create' "$RAW" && grep -Fq -- '严格' "$RAW" && grep -Fq -- '40301' "$RAW"; then
    echo "DOC_API_PERM_LINE=1" >> "$LOG"
  else
    echo "DOC_API_PERM_LINE=0" >> "$LOG"; RC=1
  fi

  # §10.18.1 业务角色门控表：必须含本端点行与固定文案。
  awk '/^#### 10\.18\.1/{on=1} on && /^#### 10\.18\.2/{exit} on{print}' "$API_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'POST /api/iam/users' "$RAW" && grep -Fq -- '仅商户管理员可创建/邀请，请提交申请' "$RAW"; then
    echo "DOC_API_GATE_ROW=1" >> "$LOG"
  else
    echo "DOC_API_GATE_ROW=0" >> "$LOG"; RC=1
  fi

  # permissions §4.3：必须登记本端点的严格判定例外，且显式声明全局语义不变。
  awk '/^### 4\.3/{on=1} on && /^## /{exit} on{print}' "$PERM_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'POST /api/iam/users' "$RAW" && grep -Fq -- '严格' "$RAW" && grep -Fq -- '不变' "$RAW"; then
    echo "DOC_PERM_EXCEPTION=1" >> "$LOG"
  else
    echo "DOC_PERM_EXCEPTION=0" >> "$LOG"; RC=1
  fi

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi
  require_tokens "$LOG" "DOC_API_PERM_LINE=1" "DOC_API_GATE_ROW=1" "DOC_PERM_EXCEPTION=1" "DOCS_EXIT=0"
  if [ "$RC" = "0" ]; then echo "R3_OK=1" >> "$LOG"; else echo "R3_OK=0" >> "$LOG"; fi
  finish "R3-docs.txt"
  ;;
r4)
  ( cd backend && heavy go build ./... ) > "$RAW" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || { RC=1; grep -E '^(#|[^ ]+\.go:[0-9]+)' "$RAW" | head -20 >> "$LOG" || true; }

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

  printf 'POST /api/iam/users\n' > "$TMPDIR/ep-$ISSUE.txt"
  ep_out="$(bash scripts/api-endpoint-check.sh --check "$TMPDIR/ep-$ISSUE.txt" 2>&1)"
  ep_rc=$?
  printf '%s\n' "$ep_out" | tail -1 >> "$LOG"
  summary="$(printf '%s\n' "$ep_out" | tail -1)"
  ep_unknown="$(printf '%s' "$summary" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p')"
  ep_total="$(printf '%s' "$summary" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
  echo "ENDPOINT_UNKNOWN=${ep_unknown:-missing}" >> "$LOG"
  echo "ENDPOINT_TOTAL=${ep_total:-missing}" >> "$LOG"
  if [ "$ep_rc" = "0" ] && [ "${ep_unknown:-x}" = "0" ] && [ "${ep_total:-0}" -ge 1 ]; then
    echo "ENDPOINT_OK=1" >> "$LOG"
  else
    echo "ENDPOINT_OK=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "BUILD_EXIT=0" "COMPILE_SMOKE_EXIT=0" "GOFMT_DIFF=0" \
    "ENDPOINT_OK=1" "ENDPOINT_UNKNOWN=0" "ENDPOINT_TOTAL=1"
  if [ "$RC" = "0" ]; then echo "R4_OK=1" >> "$LOG"; else echo "R4_OK=0" >> "$LOG"; fi
  finish "R4-build.txt"
  ;;
esac

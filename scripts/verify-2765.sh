#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# =============================================================================
# scripts/verify-2765.sh — 证据生成器（#2765 地址写入必填校验）
#
# 行定义（Accepted Plan #2765 §Evidence Contract / Decision Lock D1–D8）：
#   r1  创建路径必填拒绝（空 body / 缺字段 / 空白串 / 类型错误 / 被拒零写入 / 直辖市可空）
#                                                    → docs/evidence/2765/R1-create-required.txt
#   r2  更新路径必填拒绝且不清空既有行                → docs/evidence/2765/R2-update-required.txt
#   r3  既有地址/绑定文案 5 套件回归（夹具增补、断言不变）
#                                                    → docs/evidence/2765/R3-regression.txt
#   r4  编译 / gofmt / 编译冒烟 / api.md 契约补全     → docs/evidence/2765/R4-build-docs.txt
#
# 用法：bash scripts/verify-2765.sh <r1|r2|r3|r4>
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=<bool>`
# 重命令一律经 heavy-run.sh 取锁（锁只覆盖单条命令）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="8990d6f8c54abcaabf1e25f7e7367ca7d64a425a"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="8990d6f8c54abcaabf1e25f7e7367ca7d64a425a"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2765
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"

HANDLER="backend/handlers/user_address.go"
NEW_TEST="backend/handlers/user_address_required_2765_test.go"
OLD_TEST="backend/handlers/user_address_test.go"
API_DOC="docs/spec/api/api.md"

# 测试库：一次性 PostgreSQL（#2341 口径，不使用 jobmaster-postgres）。
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2765}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
# 宿主 /tmp 为小容量 tmpfs：构建临时目录放到仓库 tmp/ 下。
export TMPDIR="${TMPDIR:-$REPO/tmp/gotmp}"
export GOTMPDIR="${GOTMPDIR:-$REPO/tmp/gotmp}"
mkdir -p "$TMPDIR"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_FIRST_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-/tmp/opencode/locks}"
LOG="$(mktemp "$OUT_DIR/.verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
trap 'rm -f "$LOG"' EXIT

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 1800 -- "$@"; else "$@"; fi
}

# 产物只保留 token 与 `--- PASS:`/`--- FAIL:` 行；不写入裸命令行（避免把行级定向
# 测试误判为本地全量）。
require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

finish() {
  local name=$1
  local art="$OUT_DIR/$name"
  { printf '%s\n%s\n' "$PROV" "# tree=$HEAD_SHA generated_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

# run_go_handlers <-run 正则> <日志文件>：返回 go test 退出码。
run_go_handlers() {
  local run_re=$1 out=$2
  ( cd backend && heavy go test ./handlers -run "$run_re" -count=1 -v -timeout 600s ) > "$out" 2>&1
  echo $?
}

RC=0

case "$MODE" in
r1)
  rc="$(run_go_handlers '^TestUserAddressRequired2765(Create|DistrictOptional)$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" \
    "CREATE_EMPTY_BODY_STATUS=400" \
    "CREATE_EMPTY_BODY_CODE=40002" \
    "CREATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空" \
    "CREATE_MISSING_FIELD_CASES=5" \
    "CREATE_WHITESPACE_REJECTED=1" \
    "CREATE_TYPE_ERROR_MSG=参数不合法：省份类型不正确" \
    "CREATE_NO_BODY_MSG=参数不合法，请检查后重试" \
    "CREATE_ROWS_AFTER_REJECT=0" \
    "CREATE_DISTRICT_OPTIONAL=1" \
    "CREATE_VALID_STATUS=201" \
    "GO_TEST_EXIT=0"
  finish "R1-create-required.txt"
  ;;
r2)
  rc="$(run_go_handlers '^TestUserAddressRequired2765Update$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1
  require_tokens "$LOG" \
    "UPDATE_EMPTY_BODY_STATUS=400" \
    "UPDATE_EMPTY_BODY_CODE=40002" \
    "UPDATE_EMPTY_BODY_MSG=参数不合法：收件人不能为空" \
    "UPDATE_MISSING_FIELD_CASES=5" \
    "UPDATE_ROW_UNCHANGED=1" \
    "UPDATE_VALID_STATUS=200" \
    "UPDATE_VALID_PERSISTED=1" \
    "GO_TEST_EXIT=0"
  finish "R2-update-required.txt"
  ;;
r3)
  # 既有 5 个套件：匿名 401 / 登录 CRUD / shadow 建档 / 绑定文案 2604 / 自查询租户范围 2621
  rc="$(run_go_handlers '^(TestUserAddress_Anonymous401|TestUserAddress_LoggedIn_CRUD|TestUserAddress_ShadowUserAutoCreated|TestBindErrorMessages2604|TestSelfQueryTenantScope2621)$' "$LOG")"
  echo "GO_TEST_EXIT=$rc" >> "$LOG"
  [ "$rc" = "0" ] || RC=1

  passed="$(grep -cE '^--- PASS: ' "$LOG")"
  failed="$(grep -cE '^--- FAIL: ' "$LOG")"
  echo "REGRESSION_PASSED=$passed" >> "$LOG"
  echo "REGRESSION_FAILED=$failed" >> "$LOG"

  require_tokens "$LOG" "GO_TEST_EXIT=0" "REGRESSION_PASSED=5" "REGRESSION_FAILED=0" \
    "--- PASS: TestUserAddress_Anonymous401" "--- PASS: TestBindErrorMessages2604"
  finish "R3-regression.txt"
  ;;
r4)
  # 1) 全包编译
  ( cd backend && heavy go build ./... ) > "$LOG" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1

  # 2) gofmt（3 个实现/测试文件）
  fmt_out="$(gofmt -l "$HANDLER" "$NEW_TEST" "$OLD_TEST" 2>&1)"
  if [ -n "$fmt_out" ]; then
    echo "GOFMT_DIFF=$(printf '%s\n' "$fmt_out" | wc -l | tr -d ' ')" >> "$LOG"
    printf '%s\n' "$fmt_out" >> "$LOG"
    RC=1
  else
    echo "GOFMT_DIFF=0" >> "$LOG"
  fi

  # 3) 编译冒烟（-run '^$' 不执行用例）
  ( cd backend && heavy go test ./handlers -run '^$' -count=1 -timeout 600s ) >> "$LOG" 2>&1
  echo "COMPILE_SMOKE_EXIT=$?" >> "$LOG"
  grep -Fq -- "COMPILE_SMOKE_EXIT=0" "$LOG" || RC=1

  # 4) api.md §8.10.2 / §8.10.3 契约补全
  DOC_TMP="$(mktemp "$TMPDIR/api-doc-$ISSUE-XXXXXX")" || exit 2
  awk '/^#### 8\.10\.2 新增地址/{on=1} on && /^#### 8\.10\.4 /{exit} on{print}' "$API_DOC" > "$DOC_TMP"
  doc_required=1
  grep -Fq -- "必填字段" "$DOC_TMP" || doc_required=0
  for field in recipient_name phone province city detail; do
    grep -Fq -- "\`$field\`" "$DOC_TMP" || doc_required=0
  done
  grep -Fq -- "请求 Body**: 同新增地址" "$DOC_TMP" || doc_required=0
  grep -Fq -- "必填校验" "$DOC_TMP" || doc_required=0
  echo "API_DOC_REQUIRED_FIELDS=$doc_required" >> "$LOG"

  doc_district=1
  grep -Fq -- "district" "$DOC_TMP" || doc_district=0
  grep -Fq -- "可为空" "$DOC_TMP" || doc_district=0
  echo "API_DOC_DISTRICT_OPTIONAL=$doc_district" >> "$LOG"

  doc_40002=1
  grep -Fq -- "40002" "$DOC_TMP" || doc_40002=0
  grep -Fq -- "参数不合法" "$DOC_TMP" || doc_40002=0
  echo "API_DOC_40002=$doc_40002" >> "$LOG"
  rm -f "$DOC_TMP"

  require_tokens "$LOG" "BUILD_EXIT=0" "GOFMT_DIFF=0" "COMPILE_SMOKE_EXIT=0" \
    "API_DOC_REQUIRED_FIELDS=1" "API_DOC_DISTRICT_OPTIONAL=1" "API_DOC_40002=1"
  finish "R4-build-docs.txt"
  ;;
esac

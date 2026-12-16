#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3047.sh — evidence runner for #3047
#   `GET /api/public/instruments?sort=price_asc|price_desc` 服务端价格排序
#
# 用法：bash scripts/verify-3047.sh <r1|r2|r3|selfcheck>
#   r1  docs/evidence/3047/R1-sort-contract.txt
#       排序契约（真实 PG 播种共享夹具 → 生产 handler）：
#       FIXTURE_ROWS / FIXTURE_INTEGRITY / ASC_MATCH / DESC_MATCH / CLASS_SPLIT /
#       STABLE_ORDER / PRICE_MATCH / BAD_PRICING_OK / EXCLUDED_OK /
#       UNKNOWN_SORT_DEFAULT / TEST_EXIT
#       + 负例（`-overlay` 注入缺陷版 public.go，逐项证明断言会转红）。
#   r2  docs/evidence/3047/R2-default-nonregression.txt
#       缺省模式不回归：DEFAULT_ORDER_SAME / LEGACY_TESTS_PASS / NPLUS1_OK / TEST_EXIT
#   r3  docs/evidence/3047/R3-api-doc.txt
#       API 文档登记：API_DOC_SORT / API_DOC_SEMANTICS / API_DOC_DEFAULT /
#       ENDPOINT_REGISTRY_OK
#
# 约定：
#   * 首行 `# build=1.0.<fix短码> # commit=<sha> # dirty=<bool>`，次行 GENERATED_AT_HEAD，
#     末行 `RESULT: PASS|FAIL`；任一断言失败 → RESULT: FAIL 且 exit 1。
#   * 只用一次性测试库（127.0.0.1:15433 / tuneloop_test_3047），不碰开发库。
#   * 重命令（go test）经 scripts/heavy-run.sh（host 锁，只覆盖命令本身）。
#   * 不回显裸全量套件（P20）：这里只跑本单用例 + 3 条 #2451 既有用例。
#   * #3046/#3125：source scripts/verify-lib.sh；首行 verify_lib_provenance、末行
#     verify_lib_finish 对账；selfcheck 只做接线自检（不触发工具链/重命令，不写产物）。
#   * #3125 R1/R2（fixreview）：provenance 先算到变量再落盘（否则 tracked 产物被截断
#     那一刻 git status 已脏 → 恒 dirty=true）；断言失败时写 `RESULT: FAIL`，不得由
#     合同对账追加 `RESULT: PASS`。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="aadc007135490a18c88d9bc9be8ea0ee4861b49b"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|selfcheck) ;;
  *)
    sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

# shellcheck source=scripts/verify-lib.sh
. "$REPO/scripts/verify-lib.sh"

ISSUE=3047

# #3125：接线自检 —— 不执行重命令，只验证 verify-lib 接线（provenance + 合同对账）。
if [ "${MODE:-}" = "selfcheck" ]; then
  verify_lib_provenance "$ISSUE" || { echo "SELFCHECK: PROVENANCE_FAILED" >&2; exit 2; }
  verify_lib_finish "$ISSUE"
  exit $?
fi
OUT_DIR="$REPO/docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_3047}"
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-3047}"
export TMPDIR="${TMPDIR:-$REPO/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$REPO/tmp/gocache}"
export PATH="/usr/local/go/bin:$PATH"
mkdir -p "$TMPDIR" "$GOCACHE" "$REPO/tmp"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" 2>/dev/null || {
  echo "FATAL: FIX_REF=$FIX_SHA 不是 HEAD($HEAD_SHA) 的祖先" >&2
  exit 3
}
prov() { FIX_REF="$FIX_SHA" verify_lib_provenance "$ISSUE"; }

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

LOG="$WORK/artifact.log"
: > "$LOG"

RC=0
note() { printf '%s\n' "$*" >> "$LOG"; }
fail() { note "ASSERT_FAIL: $*"; echo "ASSERT_FAIL: $*" >&2; RC=1; }

expect_token() { # KEY EXPECTED
  local key=$1 want=$2 got
  got="$(grep -E "^${key}=" "$LOG" | tail -1 | cut -d= -f2-)"
  if [ "$got" != "$want" ]; then
    fail "${key}=${got:-<missing>} (want $want)"
  fi
}

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

# run_sort_test <log-file> [extra go test args...] — 本单契约测试（-v 以取 token）
run_sort_test() {
  local out=$1; shift
  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v "$@" ) > "$out" 2>&1
  return $?
}

# collect_tokens <raw-log> — 把 `SORT3047_TOKEN k=v` 转成 artifact 里的 `k=v`
collect_tokens() {
  sed -n 's/.*SORT3047_TOKEN \([A-Z0-9_]*=[^ ]*\).*/\1/p' "$1" | sort -u >> "$LOG"
}

# red_case <name> <expected>
# 用 -overlay 把缺陷版 public.go 注入编译，证明对应断言会真的转红。
# 变异内容由调用方通过 MUT_FROM / MUT_TO（精确子串替换）提供。
red_case() {
  local name=$1 expected=$2
  local mutated="$WORK/public_${name}.go"
  local overlay="$WORK/overlay_${name}.json"
  local out="$WORK/red_${name}.log"

  python3 - "$REPO/backend/handlers/public.go" "$mutated" "$MUT_FROM" "$MUT_TO" <<'PY'
import sys
src_path, dst_path, old, new = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
src = open(src_path, encoding='utf-8').read()
if old not in src:
    sys.stderr.write("MUTATION_ANCHOR_MISSING\n")
    sys.exit(4)
open(dst_path, 'w', encoding='utf-8').write(src.replace(old, new, 1))
PY
  local mut_rc=$?
  if [ "$mut_rc" != "0" ]; then
    fail "negative[$name]: 变异锚点缺失（脚本与实现漂移，需同步修 verify-3047.sh）"
    note "NEGATIVE_${name}=anchor_missing"
    return
  fi

  printf '{"Replace":{"%s":"%s"}}\n' "$REPO/backend/handlers/public.go" "$mutated" > "$overlay"

  ( cd "$REPO/backend" && heavy go test ./handlers -count=1 -v \
      -run '^TestPublicInstrumentsPriceSort3047$' -overlay "$overlay" ) > "$out" 2>&1
  local rc=$?

  local observed
  case "$expected" in
    FAIL)
      if [ "$rc" != "0" ]; then observed="reproduced"; else observed="not_reproduced"; fi
      ;;
    *)
      if grep -q "^ *public_instruments_sort_3047_test.go:.*SORT3047_TOKEN ${expected}=0$" "$out" 2>/dev/null; then
        observed="reproduced"
      else
        observed="not_reproduced"
      fi
      ;;
  esac
  note "NEGATIVE_${name}=${observed}"
  [ "$observed" = "reproduced" ] || fail "negative[$name] 未复现（期望 ${expected} 转红）"
}

finish() { # artifact-name
  local art="$OUT_DIR/$1" lib_rc=0 provline
  # #3125 R1（fixreview）：provenance 先算到变量，再截断 tracked 产物；直接把它重定向进
  # 产物会让 lib 的 dirty 判定看到刚被截断的已跟踪文件 → 恒 dirty=true。
  provline="$(prov)" || { echo "ERROR: provenance failed (FIX_REF=$FIX_SHA)" >&2; exit 2; }
  { printf '%s\n' "$provline"; printf 'GENERATED_AT_HEAD=%s\n' "$HEAD_SHA"; cat "$LOG"; } > "$art"
  # #3046/#3125：末行 RESULT 由 verify-lib 的合同对账产出（不再手写 PASS/FAIL）。
  # #3125 R2（fixreview）：断言失败时不得追加 `RESULT: PASS`（末行必须与退出码一致）。
  if [ "$RC" = "0" ]; then
    verify_lib_finish "$ISSUE" | tee -a "$art"
    lib_rc=${PIPESTATUS[0]}
  else
    printf 'LIB_CONTRACT=skipped(rc=%s)\n' "$RC" >> "$art"
    verify_lib_result fail | tee -a "$art"
    lib_rc=1
  fi
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ] || [ "$lib_rc" != "0" ]; then
    echo "RESULT: FAIL ($MODE rc=$RC lib=$lib_rc)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

case "$MODE" in

r1)
  RAW="$WORK/r1.log"
  run_sort_test "$RAW" -run '^TestPublicInstrumentsPriceSort3047$'
  TEST_RC=$?
  collect_tokens "$RAW"
  note "TEST_EXIT=$TEST_RC"
  [ "$TEST_RC" = "0" ] || fail "契约测试未通过（见 TEST_EXIT）"

  ROWS="$(grep -E '^FIXTURE_ROWS=' "$LOG" | tail -1 | cut -d= -f2-)"
  if [ -z "$ROWS" ] || [ "$ROWS" -lt 11 ] 2>/dev/null; then
    fail "FIXTURE_ROWS=${ROWS:-<missing>} < 11"
  fi
  expect_token FIXTURE_INTEGRITY 1
  expect_token ASC_MATCH 1
  expect_token DESC_MATCH 1
  expect_token CLASS_SPLIT 3
  expect_token STABLE_ORDER 1
  expect_token PRICE_MATCH 1
  expect_token BAD_PRICING_OK 1
  expect_token EXCLUDED_OK 1
  expect_token UNKNOWN_SORT_DEFAULT 1
  expect_token TEST_EXIT 0

  # ── 负例：每次注入一处缺陷，证明断言真的在把关 ──────────────────────────
  note "NEGATIVE_SECTION=begin"

  MUT_FROM='direction = "DESC"' MUT_TO='direction = "ASC"'
  red_case desc_not_reversed DESC_MATCH

  MUT_FROM="const publicInstrumentVisibleStatusSQL = \"COALESCE(stock_status, '') NOT IN ('archived','lost')\"" \
  MUT_TO='const publicInstrumentVisibleStatusSQL = "1 = 1"'
  red_case archived_not_filtered EXCLUDED_OK

  MUT_FROM='SELECT MIN((tier_entry->>'"'"'daily_rate'"'"')::numeric)' \
  MUT_TO='SELECT MAX((tier_entry->>'"'"'daily_rate'"'"')::numeric)'
  red_case tier_min_to_max PRICE_MATCH

  MUT_FROM='	default:
		return ""' MUT_TO='	default:
		return PublicInstrumentSortPriceAsc'
  red_case unknown_sort_hijacked UNKNOWN_SORT_DEFAULT

  MUT_FROM='jsonb_array_elements(` + publicInstrumentPricingTiersSQL + `)' \
  MUT_TO='jsonb_array_elements(` + publicInstrumentPricingRootSQL + `->'"'"'tiers'"'"')'
  red_case bad_pricing_unguarded FAIL

  note "NEGATIVE_SECTION=end"
  finish "R1-sort-contract.txt"
  ;;

r2)
  RAW="$WORK/r2.log"
  LEGACY_RE='^(TestPublicInstrumentsPriceSort3047|TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451)$'
  run_sort_test "$RAW" -run "$LEGACY_RE"
  TEST_RC=$?
  collect_tokens "$RAW"
  note "TEST_EXIT=$TEST_RC"
  [ "$TEST_RC" = "0" ] || fail "缺省不回归用例未通过（见 TEST_EXIT）"

  LEGACY_PASS="$(grep -cE '^--- PASS: (TestPublicInstruments_QueryCountInvariant_2451|TestPublicInstruments_ResponseContract_2451|TestPublicInstruments_MissingSiteAndTenantDefaults_2451) ' "$RAW" 2>/dev/null || echo 0)"
  note "LEGACY_TESTS_PASS=$LEGACY_PASS"
  [ "$LEGACY_PASS" = "3" ] || fail "LEGACY_TESTS_PASS=$LEGACY_PASS (want 3)"

  if grep -qE '^--- PASS: TestPublicInstruments_QueryCountInvariant_2451 ' "$RAW"; then
    note "NPLUS1_OK=1"
  else
    note "NPLUS1_OK=0"
  fi

  expect_token DEFAULT_ORDER_SAME 1
  expect_token NPLUS1_OK 1
  expect_token LEGACY_TESTS_PASS 3
  expect_token TEST_EXIT 0
  finish "R2-default-nonregression.txt"
  ;;

r3)
  API_DOC="docs/spec/api/api.md"
  SECTION="$WORK/section.md"
  # 抽取公共乐器列表段落（含新增的 5.1.1.1 小节），只对这一段的端点做注册表校验。
  awk '/^### 5\.1\.1 乐器列表/{f=1} f{print} /^### 5\.1\.2 乐器详情/{exit}' "$API_DOC" > "$SECTION"

  if [ -s "$SECTION" ] && grep -q 'sort=price_asc|price_desc' "$SECTION" &&
     grep -q '`price_asc` / `price_desc`' "$SECTION"; then
    note "API_DOC_SORT=1"
  else
    note "API_DOC_SORT=0"
  fi

  semantics=1
  for token in '类 0' '类 1' '类 2' 'sn ASC, id ASC' 'ROUND(x, 2)' 'stock_status IN (' ; do
    grep -qF -- "$token" "$SECTION" || semantics=0
  done
  note "API_DOC_SEMANTICS=$semantics"

  if grep -qF '缺省不回归' "$SECTION" && grep -qF 'created_at DESC' "$SECTION"; then
    note "API_DOC_DEFAULT=1"
  else
    note "API_DOC_DEFAULT=0"
  fi

  # 端点注册表：本次改动**新增**的行只允许登记既有的
  # `GET /api/public/instruments`（不得借机新增端点/改方法）→ UNKNOWN=0 且 TOTAL>0。
  git diff origin/develop HEAD -- "$API_DOC" > "$WORK/api.diff" 2>/dev/null || true
  grep -E '^\+' "$WORK/api.diff" | grep -vE '^\+\+\+' | sed 's/^+//' > "$WORK/added.md" || true
  if [ -s "$WORK/added.md" ] && bash "$REPO/scripts/api-endpoint-check.sh" --check "$WORK/added.md" > "$WORK/endpoint.log" 2>&1; then
    summary="$(tail -1 "$WORK/endpoint.log")"
    note "ENDPOINT_CHECK=$summary"
    unk="$(printf '%s' "$summary" | sed -n 's/.*UNKNOWN=\([0-9]*\).*/\1/p')"
    tot="$(printf '%s' "$summary" | sed -n 's/.*TOTAL=\([0-9]*\).*/\1/p')"
    if [ "${unk:-x}" = "0" ] && [ "${tot:-0}" -gt 0 ] 2>/dev/null &&
       grep -qE '^OK: GET /api/public/instruments$' "$WORK/endpoint.log" &&
       grep -q 'publicGroup.GET("/public/instruments", handlers.GetPublicInstruments)' backend/main.go; then
      note "ENDPOINT_REGISTRY_OK=1"
    else
      note "ENDPOINT_REGISTRY_OK=0"
    fi
  else
    tail -5 "$WORK/endpoint.log" >> "$LOG" 2>/dev/null || true
    note "ENDPOINT_REGISTRY_OK=0"
  fi

  expect_token API_DOC_SORT 1
  expect_token API_DOC_SEMANTICS 1
  expect_token API_DOC_DEFAULT 1
  expect_token ENDPOINT_REGISTRY_OK 1
  finish "R3-api-doc.txt"
  ;;
esac

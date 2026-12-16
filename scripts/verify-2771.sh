#!/usr/bin/env bash
# #2918: 零用例守卫 — go test 选择器零匹配/全 skip/无 test 文件时显式判红（共享判据 scripts/go-test-guard.sh）。
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/go-test-guard.sh"
# verify-2771.sh — Evidence Contract 执行器（#2771）。
#
# 用法：bash scripts/verify-2771.sh <r1|r2|r3|r4|r5|r6> [...]
#
#   r1 → docs/evidence/2771/R1-discount-copy.txt   优惠码端点（404 + 500）
#   r2 → docs/evidence/2771/R2-batch-copy.txt      批量导入端点族（400 全分支）
#   r3 → docs/evidence/2771/R3-perm-copy.txt       403 权限族（40303 / 40305）
#   r4 → docs/evidence/2771/R4-ascii-gate.txt      类级闸（基线 / 自检 / 幂等）
#   r5 → docs/evidence/2771/R5-build.txt           编译 / gofmt / 编译冒烟
#   r6 → docs/evidence/2771/R6-docs.txt            api.md §1.3 口径
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 其后为可 grep 的 TOKEN=VALUE 行（P20 同口径：行级命令一律带 -run）。
#
# 环境变量（#3128）：
#   EVIDENCE_ISSUE=<N>  证据归属 Issue，缺省为本脚本的 ISSUE（2771）。他单重放本脚本时
#                       设为该单号，产物与 tmp 日志落 docs/evidence/<N>/、provenance 取
#                       `fix(issue-<N>)` 提交，从而不覆盖 #2771 的冻结证据（D4）。
#   DERIVE_SOURCE_FILE / DERIVE_ANCHOR
#                       r2 派生 BATCH_MISSING_CODE 期望值的源文件与锚点文案（#3128）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="36df4bd4b21225bfcae9004a2145632541a5a6b5"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2771
EVIDENCE_ISSUE="${EVIDENCE_ISSUE:-$ISSUE}"           # #3128：他单重放落自己的证据目录
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^set -uo pipefail/{/^set -uo pipefail/d;p}' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-6]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
      exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1|r2|r3|r4|r5|r6> [<row> ...]" >&2
  exit 2
fi

EDIR="docs/evidence/$EVIDENCE_ISSUE"
resolve_pinned_commit() { # <pin> <issue> <default_issue>
  local pin="$1" issue="$2" default_issue="$3" json commit
  if [ "$issue" = "$default_issue" ]; then
    printf '%s\n' "$pin"
    return 0
  fi
  json="docs/evidence/$issue/evidence.json"
  commit="$(sed -n 's/^[[:space:]]*"commit":[[:space:]]*"\([0-9a-f]\{40\}\)".*/\1/p' "$json" 2>/dev/null | head -1)"
  if [ -z "$commit" ]; then
    echo "ERROR: issue $issue has no pinned commit in $json; set COMMIT=<40-hex>" >&2
    return 2
  fi
  printf '%s\n' "$commit"
}
if [ -z "${COMMIT:-}" ]; then
  COMMIT="$(resolve_pinned_commit "$FIX_COMMIT_PIN" "$EVIDENCE_ISSUE" "$ISSUE")" || exit 2
fi
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
git rev-parse --verify "${COMMIT}^{commit}" >/dev/null 2>&1 || { echo "ERROR: COMMIT not resolvable: $COMMIT" >&2; exit 2; }
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

export PATH="/usr/local/go/bin:${PATH}"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TUNELOOP_DB="${TUNELOOP_DB:-tuneloop_test_2771}"
export TUNELOOP_TEST_DB="${TUNELOOP_TEST_DB:-tuneloop_test_2771}"
export TUNELOOP_DB_SIMPLE_PROTOCOL=1
export IAM_NAMESPACE="${IAM_NAMESPACE:-test-ns}"
export IAM_SECRET="${IAM_SECRET:-test-secret-1489}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$EVIDENCE_ISSUE" "$TMPDIR"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2400}" -- "$@"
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
  printf '# build=%s # commit=%s # dirty=%s' "$BUILD" "$COMMIT" "$(dirty_flag)"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

extract_tokens() {
  local log="$1"
  sed -E 's/^#[[:space:]]+//' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Fxq "$2=$3" "$1"
}

json_escape_ok() { # token values may contain no spaces
  case "$1" in *' '*) return 1 ;; *) return 0 ;; esac
}

# (#3128) 批量导入「缺 session_id」期望码的单一来源 = 被测断言
# （backend/handlers/error_copy_2771_test.go，锚点文案前一条 `resp.Code` 断言）。
# 规范口径 docs/spec/api/api.md:43 是散文，无法机器解析；此处从源码派生，
# 码值再次漂移时派生值自动跟随。
# 输出 "<行号>\t<code>"；解析不到输出空串（调用方必须显式判红，禁止回退字面量）。
DERIVE_SOURCE_FILE="${DERIVE_SOURCE_FILE:-backend/handlers/error_copy_2771_test.go}"
DERIVE_ANCHOR="${DERIVE_ANCHOR:-参数不合法：导入会话不能为空}"

derive_batch_missing_code() { # <file>
  awk -v anchor="$DERIVE_ANCHOR" '
    index($0, anchor) { found=1 }
    !found && /require\.Equal\(t, [0-9]+, resp\.Code\)/ { ln=NR; txt=$0 }
    found && !done {
      if (ln) { code=txt; sub(/.*require\.Equal\(t, /, "", code); sub(/,.*/, "", code); printf "%s\t%s\n", ln, code }
      done=1
    }
  ' "$1"
}

# R1：优惠码端点文案（404 + 500）。
row_r1() {
  local artifact="$EDIR/R1-discount-copy.txt"
  local log="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r1.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestErrorCopy2771_Discount$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && token_is "$artifact" DISC_404_HTTP 404 \
     && token_is "$artifact" DISC_404_CODE 40400 \
     && token_is "$artifact" DISC_404_MSG "优惠码不存在，请检查后重新输入" \
     && token_is "$artifact" DISC_500_CODE 50000 \
     && token_is "$artifact" DISC_500_RAW_LEAK 0 \
     && token_is "$artifact" DISC_ASCII_LEAK 0; then
    ok=1
  fi
  printf 'R1_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R2：批量导入端点族（400 全分支）。
row_r2() {
  local artifact="$EDIR/R2-batch-copy.txt"
  local log="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r2.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^TestErrorCopy2771_BatchImport$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  # (#3128) 期望码从被测断言派生，并要求三条派生 token + 与实测 token 一致。
  local derived ln expected selftest=0 selftest_value=missing match=0 probe
  derived="$(derive_batch_missing_code "$DERIVE_SOURCE_FILE")"
  ln="$(printf '%s' "$derived" | cut -f1)"
  expected="$(printf '%s' "$derived" | cut -f2)"
  [ -n "$expected" ] || expected=missing
  printf 'BATCH_MISSING_CODE_EXPECTED=%s\n' "$expected" >> "$artifact"

  # 自证：把该行断言改成 expected+1，派生值必须跟着变（防止“换个地方写死”）。
  if [ "$expected" != "missing" ]; then
    probe="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/derive-probe.go"
    awk -v ln="$ln" -v mut="$((expected + 1))" 'NR==ln { sub(/require\.Equal\(t, [0-9]+, resp\.Code\)/, "require.Equal(t, " mut ", resp.Code)") } { print }' \
      "$DERIVE_SOURCE_FILE" > "$probe"
    selftest_value="$(derive_batch_missing_code "$probe" | cut -f2)"
    [ -n "$selftest_value" ] && [ "$selftest_value" != "$expected" ] && selftest=1
  fi
  printf 'DERIVE_SELFTEST=%d\n' "$selftest" >> "$artifact"
  printf 'DERIVE_SELFTEST_VALUE=%s\n' "${selftest_value:-missing}" >> "$artifact"
  # 实测 token（由 go test 输出抽取）必须等于派生期望值。
  grep -Fxq "BATCH_MISSING_CODE=$expected" "$artifact" && match=1
  printf 'BATCH_MISSING_CODE_MATCH=%d\n' "$match" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && [ "$expected" != "missing" ] \
     && token_is "$artifact" BATCH_MISSING_CODE_EXPECTED "$expected" \
     && token_is "$artifact" BATCH_MISSING_CODE_MATCH 1 \
     && token_is "$artifact" DERIVE_SELFTEST 1 \
     && token_is "$artifact" BATCH_MISSING_MSG "参数不合法：导入会话不能为空" \
     && token_is "$artifact" BATCH_UNKNOWN_CODE 40002 \
     && token_is "$artifact" BATCH_EXPIRED_CODE 40003 \
     && token_is "$artifact" BATCH_CSV_CODE 40003 \
     && token_is "$artifact" BATCH_ZIP_CODE 40003 \
     && token_is "$artifact" BATCH_EMPTY_CODE 40005 \
     && token_is "$artifact" BATCH_ASCII_LEAK 0 \
     && token_is "$artifact" BATCH_RAW_LEAK 0; then
    ok=1
  fi
  printf 'R2_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R3：403 权限族（40303 / 40305 + 兼容放行）。
row_r3() {
  local artifact="$EDIR/R3-perm-copy.txt"
  local log="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r3.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./middleware -run '^TestErrorCopy2771_Permission$' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'GO_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && token_is "$artifact" SYS_PERM_HTTP 403 \
     && token_is "$artifact" SYS_PERM_CODE 40303 \
     && token_is "$artifact" SYS_PERM_MSG "当前账号无权执行此操作" \
     && token_is "$artifact" CUS_PERM_CODE 40305 \
     && token_is "$artifact" CUS_PERM_MSG "当前账号无权执行此操作" \
     && token_is "$artifact" PERM_ASCII_LEAK 0 \
     && token_is "$artifact" COMPAT_PASS_THROUGH 1; then
    ok=1
  fi
  printf 'R3_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R4：类级闸 —— 修前基线、修后对比、自检、幂等。
row_r4() {
  local artifact="$EDIR/R4-ascii-gate.txt"
  local log="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r4.log"
  local prefix="$ROOT/tmp/prefix-$ISSUE"
  local b1="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/baseline-a.txt"
  local b2="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/baseline-b.txt"
  header "$artifact"

  rm -rf "$prefix"
  mkdir -p "$prefix"
  {
    echo "--- rebuild pre-fix source tree (<fix>^ = $(git rev-parse --short=7 "${COMMIT}^" 2>/dev/null || echo unknown))"
    git archive "${COMMIT}^" backend/handlers backend/middleware 2>&1 | tar -x -C "$prefix" && echo "PREFIX_TREE=ok"
  } >> "$log" 2>&1

  ASCII_SCAN_ROOT="$prefix" ASCII_BASELINE="$b1" bash scripts/scan-ascii-messages.sh --update-baseline >> "$log" 2>&1
  local up1=$?
  ASCII_SCAN_ROOT="$prefix" ASCII_BASELINE="$b2" bash scripts/scan-ascii-messages.sh --update-baseline >> "$log" 2>&1
  local up2=$?
  local idempotent=0
  if [ "$up1" = "0" ] && [ "$up2" = "0" ] && cmp -s "$b1" "$b2"; then idempotent=1; fi

  bash scripts/scan-ascii-messages.sh --check >> "$log" 2>&1
  local check_rc=$?

  bash scripts/scan-ascii-messages.sh --self-test >> "$log" 2>&1
  local self_rc=$?

  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"

  local baseline_rows new_ascii removed self_detected self_clean
  baseline_rows="$(grep -oE '^BASELINE_ROWS=[0-9]+$' "$log" | tail -1 | cut -d= -f2)"
  new_ascii="$(grep -oE '^NEW_ASCII=[0-9]+$' "$log" | tail -1 | cut -d= -f2)"
  removed="$(grep -oE '^REMOVED=[0-9]+$' "$log" | tail -1 | cut -d= -f2)"
  self_detected="$(grep -oE '^SELF_TEST_DETECTED=[0-9]+$' "$log" | tail -1 | cut -d= -f2)"
  self_clean="$(grep -oE '^SELF_TEST_CLEAN=[0-9]+$' "$log" | tail -1 | cut -d= -f2)"

  printf 'BASELINE_ROWS=%s\n' "${baseline_rows:-0}" >> "$artifact"
  printf 'NEW_ASCII=%s\n' "${new_ascii:-missing}" >> "$artifact"
  printf 'REMOVED=%s\n' "${removed:-0}" >> "$artifact"
  printf 'SELF_TEST_DETECTED=%s\n' "${self_detected:-0}" >> "$artifact"
  printf 'SELF_TEST_CLEAN=%s\n' "${self_clean:-missing}" >> "$artifact"
  printf 'UPDATE_IDEMPOTENT=%d\n' "$idempotent" >> "$artifact"
  printf 'SCANNER_EXIT=%d\n' "$check_rc" >> "$artifact"
  printf 'SELFTEST_EXIT=%d\n' "$self_rc" >> "$artifact"

  local ok=0
  if [ "$check_rc" = "0" ] && [ "$self_rc" = "0" ] && [ "$idempotent" = "1" ] \
     && [ "${baseline_rows:-0}" -gt 0 ] \
     && [ "${new_ascii:-x}" = "0" ] \
     && [ "${removed:-0}" -ge 15 ] \
     && [ "${self_detected:-0}" = "1" ] \
     && [ "${self_clean:-x}" = "0" ]; then
    ok=1
  fi
  printf 'R4_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R5：编译 / gofmt / 编译冒烟。
row_r5() {
  local artifact="$EDIR/R5-build.txt"
  local buildlog="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r5-build.log"
  local fmtlog="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r5-gofmt.log"
  local smokelog="$ROOT/tmp/evidence-$EVIDENCE_ISSUE/r5-smoke.log"
  header "$artifact"

  ( cd backend && run_heavy go build ./... ) > "$buildlog" 2>&1
  local build_rc=$?
  ( cd backend && gofmt -l handlers/discount.go handlers/instrument_batch_import.go \
      handlers/error_copy_2771_test.go middleware/permissions.go middleware/error_copy_2771_test.go \
      bindmsg/bindmsg.go ) > "$fmtlog" 2>&1
  local gofmt_diff=0
  [ -s "$fmtlog" ] && gofmt_diff="$(wc -l < "$fmtlog" | tr -d ' ')"
  ( cd backend && run_heavy go test ./handlers ./middleware -run '^$' -count=1 ) > "$smokelog" 2>&1
  local smoke_rc=$?

  {
    echo "--- go build ./..."
    cat "$buildlog"
    echo
    echo "--- gofmt -l (changed go files)"
    cat "$fmtlog"
    echo
    echo "--- go test ./handlers ./middleware -run '^\$' (compile smoke)"
    cat "$smokelog"
  } >> "$artifact"

  printf 'BUILD_EXIT=%d\n' "$build_rc" >> "$artifact"
  printf 'GOFMT_DIFF=%s\n' "$gofmt_diff" >> "$artifact"
  printf 'COMPILE_SMOKE_EXIT=%d\n' "$smoke_rc" >> "$artifact"

  local ok=0
  if [ "$build_rc" = "0" ] && [ "$gofmt_diff" = "0" ] && [ "$smoke_rc" = "0" ]; then ok=1; fi
  printf 'R5_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R6：api.md §1.3 口径。
row_r6() {
  local artifact="$EDIR/R6-docs.txt"
  local doc="docs/spec/api/api.md"
  header "$artifact"

  local section
  section="$(awk '/^### 1\.3 /{f=1} /^### 1\.4 /{f=0} f' "$doc")"
  local rule=0 auth=0 tech=0
  printf '%s' "$section" | grep -q '403/404 业务分支文案' \
    && printf '%s' "$section" | grep -q '40303' \
    && printf '%s' "$section" | grep -q '40400' \
    && rule=1
  printf '%s' "$section" | grep -q 'account_inactive' \
    && printf '%s' "$section" | grep -q 'token_revoked' \
    && auth=1
  printf '%s' "$section" | grep -q '\.csv' \
    && printf '%s' "$section" | grep -q '\.zip' \
    && printf '%s' "$section" | grep -q 'SN' \
    && tech=1

  {
    echo "--- api.md §1.3 excerpt (403/404 rule)"
    printf '%s\n' "$section"
  } >> "$artifact"

  printf 'API_403_404_RULE=%d\n' "$rule" >> "$artifact"
  printf 'API_AUTH_MACHINE_CODE_EXEMPT=%d\n' "$auth" >> "$artifact"
  printf 'API_TECH_TOKEN_EXEMPT=%d\n' "$tech" >> "$artifact"
  printf 'DOCS_EXIT=0\n' >> "$artifact"

  local ok=0
  if [ "$rule" = "1" ] && [ "$auth" = "1" ] && [ "$tech" = "1" ]; then ok=1; fi
  printf 'R6_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

overall=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 ;;
    r2) row_r2 ;;
    r3) row_r3 ;;
    r4) row_r4 ;;
    r5) row_r5 ;;
    r6) row_r6 ;;
  esac
  rc=$?
  if [ "$rc" = "0" ]; then
    echo "$row: PASS"
  else
    echo "$row: FAIL"
    overall=1
  fi
done

exit "$overall"

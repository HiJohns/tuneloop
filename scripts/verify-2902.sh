#!/usr/bin/env bash
# verify-2902.sh — #2902 证据执行器（api.md P2 示例中文化 + 文档↔实现平价闸）
#
# 用法：verify-2902.sh [r1|r2|r3|r4]...    # 缺省 = 全部
#   r1  平价闸：scripts/check-api-doc-messages.sh 对真实 api.md + 实现
#   r2  示例值与变更面：5 条目标示例 = handler 现存字面量；diff 面 = 6 改 + 1 增
#   r3  同族引用：api.md 引文 = wechat_bind.go 现存中文 message
#   r4  平价闸自检红绿：scripts/check-api-doc-messages.sh --self-test
#
# 输出：每个子命令首行 provenance（# build=1.0.<fix-short> # commit=<40 sha> # dirty=<bool>，
#        dirty 只统计已跟踪文件），随后为机器可判定的 token；全部通过 exit 0，否则 exit 1。

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$REPO_ROOT" || exit 2

DOC="docs/spec/api/api.md"
GATE="scripts/check-api-doc-messages.sh"
FAILED=0

provenance() {
  local commit short dirty
  commit="$(git rev-parse HEAD)"
  short="$(git rev-parse --short HEAD)"
  if [ -n "$(git status --porcelain --untracked-files=no)" ]; then dirty=true; else dirty=false; fi
  printf '# build=1.0.%s # commit=%s # dirty=%s\n' "$short" "$commit" "$dirty"
}

# token <file-output> <name> -> value (first match, empty when absent)
token() {
  printf '%s' "$1" | sed -n "s/^$2=//p" | head -1
}

is_uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }

# doc_message_after_ref <endpoint-ref-substring> -> first `"message": "<value>"` after that line
doc_message_after_ref() {
  awk -v needle="$1" '
    !armed && index($0, needle) { armed=1; next }
    armed && /"message"[[:space:]]*:[[:space:]]*"/ && $0 !~ /"code"[[:space:]]*:[[:space:]]*[45][0-9][0-9][0-9][0-9]/ {
      v=$0
      sub(/^.*"message"[[:space:]]*:[[:space:]]*"/, "", v)
      sub(/".*$/, "", v)
      print v
      exit
    }' "$DOC"
}

count_in_file() { # <file> <fixed-string>
  grep -oF -- "$2" "$1" 2>/dev/null | wc -l | tr -d ' '
}

count_in_dir() { # <dir> <fixed-string> [include-glob]
  grep -rF --include="${3:-*.go}" -- "$2" "$1" 2>/dev/null | grep -v '_test\.go:' | wc -l | tr -d ' '
}

# ---------------------------------------------------------------- r1 ---------
r1() {
  local out rc v ex m ascii vio unmatched result verdict
  provenance
  out="$(bash "$GATE" --doc "$DOC" --repo-root "$REPO_ROOT" 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  v="$(token "$out" VIOLATION)"
  ex="$(token "$out" SCOPE_EXAMPLES)"
  m="$(token "$out" MATCH)"
  ascii="$(token "$out" ASCII_EXAMPLES)"
  unmatched="$(token "$out" ASCII_UNMATCHED)"
  result="$(printf '%s' "$out" | grep -c '^RESULT: PASS$')"

  verdict="PASS"
  [ "$rc" = "0" ] || verdict="FAIL"
  [ "$v" = "0" ] || verdict="FAIL"
  [ "$unmatched" = "0" ] || verdict="FAIL"
  [ "$ex" = "14" ] || verdict="FAIL"
  is_uint "$ascii" && [ "$ascii" -le 3 ] || verdict="FAIL"
  is_uint "$m" && [ "$m" -ge 8 ] || verdict="FAIL"
  [ "$result" = "1" ] || verdict="FAIL"

  echo "R1_GATE_EXIT=$rc"
  echo "R1_VERDICT=$verdict"
  [ "$verdict" = "PASS" ] || FAILED=1
}

# ---------------------------------------------------------------- r2 ---------
r2() {
  local base addr_ok onboarding_ok old_ascii removed added non_allowed modified added_lines
  local msg
  provenance
  base="${BASE:-$(git merge-base HEAD origin/develop)}"

  addr_ok=0
  for ref in \
    '`POST /api/user/addresses`' \
    '`PUT /api/user/addresses/:id`' \
    '`PUT /api/user/addresses/:id/default`' \
    '`DELETE /api/user/addresses/:id`'
  do
    msg="$(doc_message_after_ref "$ref")"
    if [ "$msg" = "操作成功" ] && [ "$(count_in_file backend/handlers/user_address.go '"message": "操作成功"')" -ge 1 ]; then
      addr_ok=$((addr_ok + 1))
    fi
  done

  msg="$(doc_message_after_ref '`PUT /api/user/onboarding`')"
  onboarding_ok=0
  if [ "$msg" = "实名认证已完成" ] && [ "$(count_in_file backend/handlers/user_onboarding.go '"message": "实名认证已完成"')" -ge 1 ]; then
    onboarding_ok=1
  fi

  # 地址段（§8.10 → §8.11）内不得残留 ASCII 示例；onboarding 旧串全库必须为 0
  old_ascii=$(( $(sed -n '/^### 8\.10 地址管理/,/^### 8\.11 /p' "$DOC" | grep -cF '"message": "success"') + $(grep -cF 'onboarding completed' "$DOC") ))

  removed="$(git diff -U0 "$base" -- "$DOC" | awk '/^---|^\+\+\+/{next} /^-/{n++} END{print n+0}')"
  added="$(git diff -U0 "$base" -- "$DOC" | awk '/^---|^\+\+\+/{next} /^\+/{n++} END{print n+0}')"
  non_allowed="$(git diff -U0 "$base" -- "$DOC" | awk '
    /^---|^\+\+\+/{next}
    /^-/ {
      body=substr($0,2)
      if (body ~ /^  "message": "success",$/) next
      if (body ~ /^  "message": "success"$/) next
      if (body ~ /^\{ "code": 20000, "message": "onboarding completed" \}$/) next
      if (body ~ /^- \*\*状态前置（#2601）\*\*：.*invalid or expired merge ticket/) next
      bad++; next
    }
    /^\+/ {
      body=substr($0,2)
      if (body ~ /^  "message": "操作成功",$/) next
      if (body ~ /^  "message": "操作成功"$/) next
      if (body ~ /^\{ "code": 20000, "message": "实名认证已完成" \}$/) next
      if (body ~ /^- \*\*状态前置（#2601）\*\*：.*合并凭证无效或已过期，请重新发起绑定/) next
      if (body ~ /^> \*\*端点示例平价闸（#2902）\*\*：.*check-api-doc-messages\.sh/) next
      bad++; next
    }
    END { print bad+0 }')"

  modified=$(( removed < added ? removed : added ))
  added_lines=$(( added - modified ))

  local verdict="PASS"
  [ "$addr_ok" = "4" ] || verdict="FAIL"
  [ "$onboarding_ok" = "1" ] || verdict="FAIL"
  [ "$old_ascii" = "0" ] || verdict="FAIL"
  [ "$modified" = "6" ] || verdict="FAIL"
  [ "$added_lines" = "1" ] || verdict="FAIL"
  [ "$non_allowed" = "0" ] || verdict="FAIL"

  echo "BASE=$base"
  echo "ADDR_EXAMPLES_OK=$addr_ok"
  echo "ONBOARDING_EXAMPLE_OK=$onboarding_ok"
  echo "OLD_ASCII_IN_SCOPE=$old_ascii"
  echo "DOC_MODIFIED_LINES=$modified"
  echo "DOC_ADDED_LINES=$added_lines"
  echo "DOC_REMOVED_LINES=$removed"
  echo "DOC_INSERTED_LINES=$added"
  echo "NON_ALLOWED_LINES=$non_allowed"
  echo "R2_VERDICT=$verdict"
  [ "$verdict" = "PASS" ] || FAILED=1
}

# ---------------------------------------------------------------- r3 ---------
r3() {
  local quote_cn quote_en impl_cn impl_en verdict
  provenance
  quote_cn="$(count_in_file "$DOC" '合并凭证无效或已过期，请重新发起绑定')"
  quote_en="$(count_in_file "$DOC" 'invalid or expired merge ticket')"
  impl_cn="$(count_in_dir backend/handlers '"message": "合并凭证无效或已过期，请重新发起绑定"')"
  impl_en="$(count_in_dir backend/handlers '"message": "invalid or expired merge ticket"')"

  verdict="PASS"
  [ "$quote_cn" = "1" ] || verdict="FAIL"
  [ "$quote_en" = "0" ] || verdict="FAIL"
  [ "$impl_cn" = "1" ] || verdict="FAIL"
  [ "$impl_en" = "0" ] || verdict="FAIL"

  echo "QUOTE_CN=$quote_cn"
  echo "QUOTE_EN=$quote_en"
  echo "IMPL_CN_MESSAGE_LITERAL=$impl_cn"
  echo "IMPL_EN_MESSAGE_LITERAL=$impl_en"
  echo "R3_VERDICT=$verdict"
  [ "$verdict" = "PASS" ] || FAILED=1
}

# ---------------------------------------------------------------- r4 ---------
r4() {
  local out rc clean dirty unres skip result verdict
  provenance
  out="$(bash "$GATE" --self-test 2>&1)"
  rc=$?
  printf '%s\n' "$out"
  clean="$(token "$out" SELFTEST_CLEAN_EXIT)"
  dirty="$(token "$out" SELFTEST_DIRTY_EXIT)"
  unres="$(token "$out" SELFTEST_UNRESOLVED_EXIT)"
  skip="$(token "$out" SELFTEST_UNRESOLVED_SKIP)"
  result="$(token "$out" SELFTEST_RESULT)"

  verdict="PASS"
  [ "$rc" = "0" ] || verdict="FAIL"
  [ "$clean" = "0" ] || verdict="FAIL"
  [ "$dirty" = "1" ] || verdict="FAIL"
  [ "$unres" = "0" ] || verdict="FAIL"
  [ "$skip" = "1" ] || verdict="FAIL"
  [ "$result" = "PASS" ] || verdict="FAIL"

  echo "R4_SELFTEST_EXIT=$rc"
  echo "R4_VERDICT=$verdict"
  [ "$verdict" = "PASS" ] || FAILED=1
}

# ------------------------------------------------------------------ main ---- 
[ $# -gt 0 ] || set -- r1 r2 r3 r4
for target in "$@"; do
  case "$target" in
    r1|r2|r3|r4) "$target" ;;
    *) echo "ERROR:unknown-target:$target" >&2; exit 2 ;;
  esac
done

if [ "$FAILED" != "0" ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
exit 0

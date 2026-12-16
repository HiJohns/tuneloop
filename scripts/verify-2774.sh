#!/usr/bin/env bash
# verify-2774.sh — Evidence Contract 执行器（#2774）。
#
# 用法：bash scripts/verify-2774.sh <r1|r2|r3|r4|r5|r6> [...]
#
#   r1 → docs/evidence/2774/R1-address-flow.txt  共享模块运行时用例（必填 + 失败分流）
#   r2 → docs/evidence/2774/R2-h5-interaction.txt H5 下单页真实渲染与交互（4 场景）
#   r3 → docs/evidence/2774/R3-wiring.txt       两副本 + AddressManager 静态接线（无吞错）
#   r4 → docs/evidence/2774/R4-smoke-full.txt    全量 page-smoke 渲染
#   r5 → docs/evidence/2774/R5-build.txt         ESLint + build:h5 + build:weapp
#   r6 → docs/evidence/2774/R6-docs.txt          ui.md 口径
#
# 每份产物首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false
# 其后为可 grep 的 TOKEN=VALUE 行（不打印裸全量 go/npm 测试命令，P20 同口径）。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="196c65440aef74b5bd2876601fcedaec2ed461f4"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2774
ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,19p' "${BASH_SOURCE[0]}"; exit 0 ;;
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

EDIR="docs/evidence/$ISSUE"
COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

NODE_BIN="${NODE_BIN:-$HOME/.nvm/versions/node/v22.23.5/bin}"
export PATH="$NODE_BIN:/usr/local/go/bin:${PATH}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/npmtmp-$ISSUE}"
mkdir -p "$EDIR" "$ROOT/tmp/evidence-$ISSUE" "$TMPDIR"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2400}" -- "$@"
  else
    "$@"
  fi
}

FM="frontend-mobile"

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
    | grep -E '^[A-Z][A-Za-z0-9_]*=' \
    | awk '!seen[$0]++'
}

token_is() { # <artifact> <TOKEN> <expected>
  grep -Fxq "$2=$3" "$1"
}

# R1：共享模块运行时用例（必填集合 + 保存失败分流）。
row_r1() {
  local artifact="$EDIR/R1-address-flow.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r1.log"
  header "$artifact"
  ( cd "$FM" && run_heavy node --test --test-reporter=spec src/utils/addressFlow.test.mjs ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'NODE_TEST_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && token_is "$artifact" VALID_MISSING_RECIPIENT recipient_name \
     && token_is "$artifact" VALID_MISSING_PHONE phone \
     && token_is "$artifact" VALID_MISSING_PROVINCE province \
     && token_is "$artifact" VALID_MISSING_CITY city \
     && token_is "$artifact" VALID_MISSING_DETAIL detail \
     && token_is "$artifact" VALID_TRIM_WHITESPACE 1 \
     && token_is "$artifact" VALID_DISTRICT_OPTIONAL 1 \
     && token_is "$artifact" VALID_COMPLETE 1 \
     && token_is "$artifact" SAVE_OK 1 \
     && token_is "$artifact" SAVE_40002_BLOCK 1 \
     && token_is "$artifact" SAVE_409_CONTINUE 1 \
     && token_is "$artifact" SAVE_NETWORK_CONTINUE 1 \
     && token_is "$artifact" SAVE_FALLBACK_MESSAGE 1 \
     && token_is "$artifact" NODE_TEST_EXIT 0; then
    ok=1
  fi
  printf 'R1_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R2：H5 下单页真实渲染与交互（4 场景）。
row_r2() {
  local artifact="$EDIR/R2-h5-interaction.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r2.log"
  header "$artifact"
  ( cd "$FM" && run_heavy npx vitest run --config vitest.config.js \
      scripts/page-smoke/checkout-address-save-2774.test.jsx ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  printf 'SMOKE_TARGET_EXIT=%d\n' "$rc" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] \
     && token_is "$artifact" H5_PREVALIDATE_MSG 请填写省份 \
     && token_is "$artifact" H5_PREVALIDATE_NO_ORDER 1 \
     && token_is "$artifact" H5_40002_ALERT_CJK 1 \
     && token_is "$artifact" H5_40002_NO_ORDER 1 \
     && token_is "$artifact" H5_409_ALERT_CJK 1 \
     && token_is "$artifact" H5_409_CONTINUE_ORDER 1 \
     && token_is "$artifact" H5_SAVE_UNCHECKED_NO_POST 1 \
     && token_is "$artifact" H5_SUBMIT_RECOVERED 1 \
     && token_is "$artifact" H5_CASES 4 \
     && token_is "$artifact" SMOKE_TARGET_EXIT 0; then
    ok=1
  fi
  printf 'R2_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R3：两副本 + AddressManager 的静态接线断言（无吞错、单一实现）。
row_r3() {
  local artifact="$EDIR/R3-wiring.txt"
  local h5="$FM/src/pages/Checkout.jsx"
  local weapp="$FM/src/pages-weapp/Checkout.jsx"
  local am="$FM/src/components/AddressManager.jsx"
  header "$artifact"

  local h5_import=0 weapp_import=0 am_validates=0 weapp_sites swallowed am_dup
  grep -q "from '../utils/addressFlow.mjs'" "$h5" && h5_import=1
  grep -q "from '../utils/addressFlow.mjs'" "$weapp" && weapp_import=1
  grep -q "addressValidationMessage" "$am" && am_validates=1
  weapp_sites="$(grep -c "saveCheckoutAddress(" "$weapp" || true)"
  swallowed="$(grep -rc "console.error('save address failed'" \
      "$h5" "$weapp" "$am" 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
  am_dup="$(grep -cE "!form\.recipient_name|!form\.phone" "$am" || true)"

  {
    echo "--- H5 Checkout wiring"
    grep -n "addressFlow.mjs\|addressValidationMessage(\|saveCheckoutAddress(" "$h5" || true
    echo
    echo "--- weapp Checkout wiring"
    grep -n "addressFlow.mjs\|addressValidationMessage(\|saveCheckoutAddress(" "$weapp" || true
    echo
    echo "--- AddressManager wiring"
    grep -n "addressFlow.mjs\|addressValidationMessage(" "$am" || true
    echo
    echo "--- swallowed save branches (must be 0)"
    grep -rn "console.error('save address failed'" "$h5" "$weapp" "$am" || echo "(none)"
    echo
    echo "--- second required-field rule set in AddressManager (must be 0)"
    grep -nE "!form\.recipient_name|!form\.phone" "$am" || echo "(none)"
  } >> "$artifact"

  printf 'H5_WIRING_IMPORT=%d\n' "$h5_import" >> "$artifact"
  printf 'WEAPP_WIRING_IMPORT=%d\n' "$weapp_import" >> "$artifact"
  printf 'WEAPP_SITES=%s\n' "$weapp_sites" >> "$artifact"
  printf 'NO_SWALLOWED_SAVE=%s\n' "$swallowed" >> "$artifact"
  printf 'ADDR_MANAGER_VALIDATES=%d\n' "$am_validates" >> "$artifact"
  printf 'ADDR_MANAGER_DUP_RULES=%s\n' "$am_dup" >> "$artifact"

  local ok=0
  if [ "$h5_import" = "1" ] && [ "$weapp_import" = "1" ] && [ "$weapp_sites" = "2" ] \
     && [ "$swallowed" = "0" ] && [ "$am_validates" = "1" ] && [ "$am_dup" = "0" ]; then
    ok=1
  fi
  printf 'R3_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R4：全量 page-smoke 渲染（含本单新增用例）。
row_r4() {
  local artifact="$EDIR/R4-smoke-full.txt"
  local log="$ROOT/tmp/evidence-$ISSUE/r4.log"
  header "$artifact"
  ( cd "$FM" && run_heavy npm run smoke ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"

  local failed=0
  if grep -qE 'Tests[[:space:]]+[0-9]+ failed' "$log"; then
    failed="$(grep -oE 'Tests[[:space:]]+[0-9]+ failed' "$log" | grep -oE '[0-9]+' | head -1)"
  fi
  local h5_line=0 weapp_line=0
  grep -q 'H5 /checkout renders without fatal errors' "$log" && h5_line=1
  grep -q 'weapp checkout renders without fatal errors' "$log" && weapp_line=1

  printf 'SMOKE_FULL_EXIT=%d\n' "$rc" >> "$artifact"
  printf 'SMOKE_FAIL=%s\n' "$failed" >> "$artifact"
  printf 'SMOKE_H5_CHECKOUT=%d\n' "$h5_line" >> "$artifact"
  printf 'SMOKE_WEAPP_CHECKOUT=%d\n' "$weapp_line" >> "$artifact"

  local ok=0
  if [ "$rc" = "0" ] && [ "$failed" = "0" ] && [ "$h5_line" = "1" ] && [ "$weapp_line" = "1" ]; then
    ok=1
  fi
  printf 'R4_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R5：ESLint（4 个改动文件）+ 双端构建。
row_r5() {
  local artifact="$EDIR/R5-build.txt"
  local lintlog="$ROOT/tmp/evidence-$ISSUE/r5-lint.log"
  local h5log="$ROOT/tmp/evidence-$ISSUE/r5-h5.log"
  local weapplog="$ROOT/tmp/evidence-$ISSUE/r5-weapp.log"
  header "$artifact"

  ( cd "$FM" && npx eslint src/pages/Checkout.jsx src/pages-weapp/Checkout.jsx \
      src/components/AddressManager.jsx src/utils/addressFlow.mjs src/utils/addressFlow.test.mjs \
      scripts/page-smoke/checkout-address-save-2774.test.jsx ) > "$lintlog" 2>&1
  local lint_rc=$?
  ( cd "$FM" && run_heavy npm run build:h5 ) > "$h5log" 2>&1
  local h5_rc=$?
  ( cd "$FM" && run_heavy npm run build:weapp ) > "$weapplog" 2>&1
  local weapp_rc=$?

  {
    echo "--- npx eslint (changed files)"
    cat "$lintlog"
    echo
    echo "--- npm run build:h5 (tail)"
    tail -n 40 "$h5log"
    echo
    echo "--- npm run build:weapp (tail)"
    tail -n 40 "$weapplog"
  } >> "$artifact"

  printf 'ESLINT_EXIT=%d\n' "$lint_rc" >> "$artifact"
  printf 'H5_BUILD_EXIT=%d\n' "$h5_rc" >> "$artifact"
  printf 'WEAPP_BUILD_EXIT=%d\n' "$weapp_rc" >> "$artifact"

  local ok=0
  if [ "$lint_rc" = "0" ] && [ "$h5_rc" = "0" ] && [ "$weapp_rc" = "0" ]; then ok=1; fi
  printf 'R5_OK=%d\n' "$ok" >> "$artifact"
  [ "$ok" = "1" ] && printf '# RESULT=PASS\n' >> "$artifact" || printf '# RESULT=FAIL\n' >> "$artifact"
  [ "$ok" = "1" ]
}

# R6：核心文档口径（§2.22 / §2.23.1）。
row_r6() {
  local artifact="$EDIR/R6-docs.txt"
  local doc="docs/spec/ui/ui.md"
  header "$artifact"

  local sec222 sec2231
  sec222="$(awk '/^### 2\.22 /{f=1} /^### 2\.22\.2 /{f=0} f' "$doc")"
  sec2231="$(awk '/^### 2\.23\.1 /{f=1} /^### 2\.20\.1 /{f=0} f' "$doc")"

  local checkout_tok=0 am_tok=0 dual_tok=0
  # §2.22：必填 + 40002/其它分流 三段都在同一节
  printf '%s' "$sec222" | grep -q 'recipient_name' \
    && printf '%s' "$sec222" | grep -q 'district' \
    && printf '%s' "$sec222" | grep -q '40002' \
    && printf '%s' "$sec222" | grep -q '40900' \
    && checkout_tok=1
  # §2.23.1：保存前必填校验（区可选）
  printf '%s' "$sec2231" | grep -q '保存前必填校验' \
    && printf '%s' "$sec2231" | grep -q '区可选' \
    && am_tok=1
  # 两副本同口径 + 唯一实现
  printf '%s' "$sec222" | grep -q '两副本' \
    && printf '%s' "$sec222" | grep -q 'addressFlow.mjs' \
    && dual_tok=1

  {
    echo "--- §2.22 excerpt"
    printf '%s\n' "$sec222"
    echo
    echo "--- §2.23.1 excerpt"
    printf '%s\n' "$sec2231"
  } >> "$artifact"

  printf 'UI_CHECKOUT_ADDR_SAVE=%d\n' "$checkout_tok" >> "$artifact"
  printf 'UI_ADDR_MANAGER_VALIDATION=%d\n' "$am_tok" >> "$artifact"
  printf 'UI_DUAL_COPY_NOTE=%d\n' "$dual_tok" >> "$artifact"
  printf 'DOCS_EXIT=0\n' >> "$artifact"

  local ok=0
  if [ "$checkout_tok" = "1" ] && [ "$am_tok" = "1" ] && [ "$dual_tok" = "1" ]; then ok=1; fi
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

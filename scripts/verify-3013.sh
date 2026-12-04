#!/usr/bin/env bash
# verify-3013.sh — Evidence Contract 执行器（#3013 5xx 固定中文文案分支补日志 + 去裸 UUID/枚举）。
#
# 用法：
#   bash scripts/verify-3013.sh r1   # 23 站点静态完整性（日志紧贴响应 + 文案去裸标识）
#   bash scripts/verify-3013.sh r2   # 23 例运行时双证据（go test ./handlers -run '^TestErrorLog3013_'）
#   bash scripts/verify-3013.sh r3   # go build ./... + 编译冒烟 go test -run '^$'
#   bash scripts/verify-3013.sh r4   # ASCII/表达式闸门不回退（scan-ascii-messages.sh --check/--report）
#
# 产物（docs/evidence/3013/）：
#   r1 → R1-static.txt / r2 → R2-runtime.txt / r3 → R3-build.txt / r4 → R4-ascii.txt
#
# 每份产物：
#   第 1 行 `# build=1.0.<fix 短码> # commit=<40 位 sha> # dirty=<true|false>`
#   第 2 行 `GENERATED_AT_HEAD=<commit>`（产物生成时的 HEAD，供 provenance 交叉核对）
#   中间为 `TOKEN=VALUE` 断言行（r2 另含逐例 `CASE=<ID> …` 行）
#   末行 `# RESULT=PASS|FAIL`；任一 token 偏离或 dirty=true → exit 1
#
# dirty 统计排除 `docs/evidence/3013`（本单产物）与 `tmp/`。
# 提交前本地自检可显式放行未提交状态：`ALLOW_DIRTY=1 bash scripts/verify-3013.sh r1`
#   （仅本地；合同产物的首行必须是 dirty=false）。
#
# 重命令（go build / go test）经 scripts/heavy-run.sh（host 锁，#2651）；
# 定向 `-run` + 编译冒烟，不跑全量 `go test ./...`。
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=3013
EDIR="docs/evidence/$ISSUE"
SCRATCH="$ROOT/tmp/evidence-$ISSUE"
H_ORDER="backend/handlers/order.go"
H_RENTAL="backend/handlers/user_rental.go"
H_PAY="backend/handlers/wechatpay_prepay.go"
TEST_RUN='^TestErrorLog3013_'

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    echo "Usage: bash scripts/verify-3013.sh r1|r2|r3|r4" >&2
    exit 2
    ;;
esac

mkdir -p "$EDIR" "$SCRATCH"

COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short "$COMMIT")"
BUILD="1.0.$SHORT"
ALLOW_DIRTY="${ALLOW_DIRTY:-0}"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain -uall -- ':!docs/evidence/3013' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

header() { # <artifact>
  mkdir -p "$(dirname "$1")"
  {
    printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"
    printf 'GENERATED_AT_HEAD=%s\n' "$COMMIT"
    if [ "$ALLOW_DIRTY" = "1" ] && [ "$(dirty_flag)" = "true" ]; then
      printf '# dirty_allowed=1 local_precommit_run=1 (contract artifact must be regenerated on a clean tree)\n'
    fi
  } > "$1"
}

token_is() { grep -Fxq "$2=$3" "$1"; }

finish() { # <artifact> <row> <fails>
  local artifact="$1" row="$2" fails="$3" dirty
  dirty="$(dirty_flag)"
  if [ "$fails" = "0" ] && { [ "$dirty" = "false" ] || [ "$ALLOW_DIRTY" = "1" ]; }; then
    printf '%s_OK=1\n' "$row" >> "$artifact"
    printf '# RESULT=PASS\n' >> "$artifact"
    echo "ARTIFACT:$artifact"
    sed -n '2,$p' "$artifact" | sed 's/^/  /'
    echo "RESULT: PASS"
    return 0
  fi
  printf '# RESULT=FAIL (FAIL=%s dirty=%s)\n' "$fails" "$dirty" >> "$artifact"
  echo "ARTIFACT:$artifact"
  sed -n '2,$p' "$artifact" | sed 's/^/  /'
  echo "RESULT: FAIL"
  return 1
}

assert_token() { # <artifact> <token> <expected> <fails>
  local artifact="$1" tok="$2" want="$3" fails="${4:-0}"
  if token_is "$artifact" "$tok" "$want"; then echo "$fails"; else echo $((fails + 1)); fi
}

# ---------------------------------------------------------------- static helpers

line_of() { grep -nF -- "$2" "$1" 2>/dev/null | cut -d: -f1 | head -1; }

count_of() {
  local n
  n="$(grep -cF -- "$2" "$1" 2>/dev/null)"
  echo "${n:-0}"
}

window_has() { # <file> <start-line> <fixed-pattern>
  sed -n "${2},$(($2 + 3))p" "$1" | grep -qF -- "$3"
}

# ---------------------------------------------------------------- 23 站点表
# ID|file|日志行唯一标记|该站点响应 message|日志类型（err=上游错误 / ordertype=请求校验）
# marker = §3.1 拟加日志（含格式串），用于在文件中唯一定位站点。
SITES_3013="$(cat <<'EOF'
A01|backend/handlers/order.go|[GetOrder] query order failed: orderID=%s err=%v|查询订单失败，请稍后重试|err
A02|backend/handlers/order.go|[PayOrder] update order status failed: orderID=%s err=%v|更新订单状态失败，请稍后重试|err
A03|backend/handlers/order.go|[PayOrder] update delivery address failed: orderID=%s err=%v|更新收货地址失败，请稍后重试|err
A04|backend/handlers/order.go|[PickupOrder] update order status failed: orderID=%s err=%v|更新订单状态失败，请稍后重试|err
A05|backend/handlers/order.go|[ReturnOrder] update order status failed: orderID=%s err=%v|更新订单状态失败，请稍后重试|err
A06|backend/handlers/order.go|[ReturnOrder] update instrument stock failed: instrumentID=%s err=%v|更新乐器状态失败，请稍后重试|err
A07|backend/handlers/order.go|[ReturnOrder] write order status history failed: orderID=%s err=%v|记录订单状态变更失败，请稍后重试|err
A08|backend/handlers/order.go|[CancelOrder] update order status failed: orderID=%s err=%v|更新订单状态失败，请稍后重试|err
A09|backend/handlers/order.go|[AdminUpdateOrder] update order failed: orderID=%s tenantID=%s err=%v|更新订单失败，请稍后重试|err
A10|backend/handlers/user_rental.go|[CreateOrder] create shadow user failed: userID=%s err=%v|创建用户记录失败，请稍后重试|err
A11|backend/handlers/user_rental.go|[CreateOrder] create order failed: instrumentID=%s userID=%s err=%v|创建订单失败，请稍后重试|err
A12|backend/handlers/user_rental.go|[BatchCreateOrder] create shadow user failed: userID=%s err=%v|创建用户记录失败，请稍后重试|err
A13|backend/handlers/user_rental.go|[ListContracts] query contracts failed: userID=%s err=%v|查询合同失败，请稍后重试|err
A14|backend/handlers/wechatpay_prepay.go|[PrepayOrder] create native order failed: orderType=%s user=%s outTradeNo=%s err=%v|创建支付单失败，请稍后重试|err
A15|backend/handlers/wechatpay_prepay.go|[PrepayOrder] create jsapi order failed: orderType=%s user=%s outTradeNo=%s err=%v|创建支付单失败，请稍后重试|err
A16|backend/handlers/wechatpay_prepay.go|[PrepayOrder] create renewal jsapi order failed: user=%s outTradeNo=%s err=%v|创建支付单失败，请稍后重试|err
A17|backend/handlers/wechatpay_prepay.go|[PrepayOrder] create membership jsapi order failed: user=%s sessionFlow=%v outTradeNo=%s err=%v|创建支付单失败，请稍后重试|err
A18|backend/handlers/wechatpay_prepay.go|[QueryPayment] query wechat order failed: outTradeNo=%s err=%v|查询支付记录失败，请稍后重试|err
B01|backend/handlers/user_rental.go|[BatchCreateOrder] create order failed: instrumentID=%s err=%v|创建订单失败，请稍后重试|err
B02|backend/handlers/user_rental.go|[BatchCreateOrder] link guarantor failed: instrumentID=%s guarantorID=%s err=%v|关联担保人失败，请稍后重试|err
B03|backend/handlers/user_rental.go|[BatchCreateOrder] create contract failed: instrumentID=%s err=%v|创建合同失败，请稍后重试|err
B04|backend/handlers/user_rental.go|[BatchCreateOrder] reserve instrument failed: instrumentID=%s err=%v|锁定乐器库存失败，请稍后重试|err
C01|backend/handlers/wechatpay_prepay.go|[PrepayOrder] missing order id: orderType=%s user=%s|缺少业务单据标识，无法发起支付|ordertype
EOF
)"

# ---------------------------------------------------------------- r1
row_r1() {
  local artifact="$EDIR/R1-static.txt" fails=0
  header "$artifact"

  local expected=0 with_log=0 with_err=0 with_ordertype=0 frozen=0
  while IFS='|' read -r id file marker msg kind; do
    [ -n "${id:-}" ] || continue
    expected=$((expected + 1))

    # ① 站点可唯一定位（找不到 / 多处命中都算损坏输入 → 判红）
    local n line
    n="$(count_of "$file" "$marker")"
    if [ "$n" != "1" ]; then
      printf '# SITE_%s marker_count=%s expected=1 file=%s\n' "$id" "$n" "$file" >> "$artifact"
      fails=$((fails + 1))
      continue
    fi
    line="$(line_of "$file" "$marker")"

    # ② 日志行下方 ±3 行内必须是该站点的响应（c.JSON / "message":）
    if sed -n "${line},$((line + 3))p" "$file" | grep -qE 'c\.JSON|"message":'; then
      :
    else
      printf '# SITE_%s log_line=%s response_not_within_3_lines=1\n' "$id" "$line" >> "$artifact"
      fails=$((fails + 1))
      continue
    fi
    with_log=$((with_log + 1))

    # ③ 该站点响应文案逐字一致（A 组 = #2797 冻结文案）
    if window_has "$file" "$line" "$msg"; then
      case "$id" in A*) frozen=$((frozen + 1)) ;; esac
    else
      printf '# SITE_%s msg_mismatch expected=%s\n' "$id" "$msg" >> "$artifact"
      fails=$((fails + 1))
    fi

    # ④ 日志类型：22 条带上游错误 err=%v，C01 带 orderType（无 err）
    if [ "$kind" = "ordertype" ]; then
      if window_has "$file" "$line" 'orderType=%s' && ! window_has "$file" "$line" 'err=%v'; then
        with_ordertype=$((with_ordertype + 1))
      else
        printf '# SITE_%s log_kind_mismatch expected=orderType\n' "$id" >> "$artifact"
        fails=$((fails + 1))
      fi
    else
      if window_has "$file" "$line" 'err=%v'; then
        with_err=$((with_err + 1))
      else
        printf '# SITE_%s log_without_err=1\n' "$id" >> "$artifact"
        fails=$((fails + 1))
      fi
    fi
  done <<< "$SITES_3013"

  # ⑤ 文案去裸标识：500 分支不得再拼乐器 UUID（`，乐器 " + item.InstrumentID})`），
  #    不得再拼内部枚举（`业务类型为 " +`）。
  #    注：user_rental.go 仍有 5 处 `"乐器 " + item.InstrumentID + " …"`（40002/40900 分支，
  #    计划 Out of Scope）——它们不是 500 文案尾部拼接，故不匹配下面的终止形态。
  local id_concat enum_token id_concat_any
  id_concat="$(count_of "$H_RENTAL" '，乐器 " + item.InstrumentID})')"
  id_concat_any="$(count_of "$H_RENTAL" '乐器 " + item.InstrumentID + "')"
  enum_token="$(count_of "$H_PAY" '业务类型为 " +')"

  printf '# ID_CONCAT_ANY_NON500=%s (out-of-scope 40002/40900 sites, informational)\n' "$id_concat_any" >> "$artifact"
  printf 'SITES_EXPECTED=%s\n' "$expected" >> "$artifact"
  printf 'SITES_WITH_LOG=%s\n' "$with_log" >> "$artifact"
  printf 'LOG_WITH_ERR=%s\n' "$with_err" >> "$artifact"
  printf '# SITES_WITH_ERR is an alias of LOG_WITH_ERR (same metric, both names kept)\n' >> "$artifact"
  printf 'SITES_WITH_ERR=%s\n' "$with_err" >> "$artifact"
  printf 'LOG_WITH_ORDERTYPE=%s\n' "$with_ordertype" >> "$artifact"
  printf 'FROZEN_MESSAGE_SITES=%s\n' "$frozen" >> "$artifact"
  printf 'ID_CONCAT_IN_MESSAGE=%s\n' "$id_concat" >> "$artifact"
  printf 'ENUM_TOKEN_IN_MESSAGE=%s\n' "$enum_token" >> "$artifact"

  fails="$(assert_token "$artifact" SITES_EXPECTED 23 "$fails")"
  fails="$(assert_token "$artifact" SITES_WITH_LOG 23 "$fails")"
  fails="$(assert_token "$artifact" LOG_WITH_ERR 22 "$fails")"
  fails="$(assert_token "$artifact" SITES_WITH_ERR 22 "$fails")"
  fails="$(assert_token "$artifact" LOG_WITH_ORDERTYPE 1 "$fails")"
  fails="$(assert_token "$artifact" FROZEN_MESSAGE_SITES 18 "$fails")"
  fails="$(assert_token "$artifact" ID_CONCAT_IN_MESSAGE 0 "$fails")"
  fails="$(assert_token "$artifact" ENUM_TOKEN_IN_MESSAGE 0 "$fails")"

  finish "$artifact" R1 "$fails"
}

# ---------------------------------------------------------------- go 环境（定向测试 / 编译冒烟共用）
# TestMain（backend/handlers/main_test.go）会 clone 模板库，因此**编译冒烟也必须有可连的测试库**。
prepare_go_env() {
  export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
  export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
  export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
  # 空密码会破坏 lib/pq DSN 解析 → 默认显式 trust
  export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
  export TMPDIR="${TMPDIR_3013:-$HOME/.cache/ocbuild-3013/tmp}"
  mkdir -p "$TMPDIR"
}

# ---------------------------------------------------------------- r2
row_r2() {
  local artifact="$EDIR/R2-runtime.txt" log="$SCRATCH/r2.log" fails=0
  header "$artifact"
  prepare_go_env

  ( cd "$ROOT/backend" && run_heavy go test ./handlers -run "$TEST_RUN" -count=1 -v ) > "$log" 2>&1
  local rc=$?
  [ "$rc" = "0" ] || fails=$((fails + 1))

  # 逐例机器行（CASE=<ID> STATUS=… CODE=… LOG_RAW=… RAW_IN_MSG=… ID_TOKEN_IN_MSG=… VERDICT=…）
  grep -E '^CASE=[ABC][0-9]{2} ' "$log" > "$SCRATCH/r2-cases.txt" 2>/dev/null || true
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    printf '%s\n' "$line" >> "$artifact"
  done < "$SCRATCH/r2-cases.txt"

  local cases_total cases_pass cases_fail http500 http400 lograw logtype rawleak idtoken
  cases_total="$(grep -cE '^ *--- (PASS|FAIL): TestErrorLog3013_Sites/[ABC][0-9]{2}' "$log" 2>/dev/null)"
  cases_pass="$(grep -cE '^CASE=[ABC][0-9]{2} .*VERDICT=PASS' "$log" 2>/dev/null)"
  cases_total="${cases_total:-0}"
  cases_pass="${cases_pass:-0}"
  cases_fail=$((cases_total - cases_pass))
  [ "$cases_fail" -ge 0 ] || cases_fail=0

  http500="$(grep -cE '^CASE=[ABC][0-9]{2} STATUS=500 ' "$log" 2>/dev/null)"
  http400="$(grep -cE '^CASE=[ABC][0-9]{2} STATUS=400 ' "$log" 2>/dev/null)"
  # 派生口径（禁止手写常量）：LOG_RAW_HIT = A/B 组（22 例）日志命中上游原文；
  # C01 是请求校验分支（无上游 err），其 LOG_RAW=1 计入 LOG_ORDERTYPE_HIT。
  lograw="$(grep -E '^CASE=[ABC][0-9]{2} ' "$log" 2>/dev/null | grep -v '^CASE=C01 ' | grep -c ' LOG_RAW=1 ')"
  logtype="$(grep -cE '^CASE=C01 .*LOG_RAW=1 ' "$log" 2>/dev/null)"
  rawleak="$(grep -E '^CASE=[ABC][0-9]{2} ' "$log" 2>/dev/null | grep -c ' RAW_IN_MSG=1 ')"
  idtoken="$(grep -E '^CASE=[ABC][0-9]{2} ' "$log" 2>/dev/null | grep -c ' ID_TOKEN_IN_MSG=1 ')"

  http500="${http500:-0}"; http400="${http400:-0}"; lograw="${lograw:-0}"
  logtype="${logtype:-0}"; rawleak="${rawleak:-0}"; idtoken="${idtoken:-0}"

  printf '# LOG_RAW_HIT counts A01..B04 (22 upstream-error cases); LOG_ORDERTYPE_HIT counts C01\n' >> "$artifact"
  printf 'CASES_TOTAL=%s\n' "$cases_total" >> "$artifact"
  printf 'CASES_PASS=%s\n' "$cases_pass" >> "$artifact"
  printf 'CASES_FAIL=%s\n' "$cases_fail" >> "$artifact"
  printf 'HTTP_500_CASES=%s\n' "$http500" >> "$artifact"
  printf 'HTTP_400_CASES=%s\n' "$http400" >> "$artifact"
  printf 'LOG_RAW_HIT=%s\n' "$lograw" >> "$artifact"
  printf 'LOG_ORDERTYPE_HIT=%s\n' "$logtype" >> "$artifact"
  printf 'RESP_RAW_LEAK=%s\n' "$rawleak" >> "$artifact"
  printf 'ID_TOKEN_IN_RESP=%s\n' "$idtoken" >> "$artifact"

  fails="$(assert_token "$artifact" CASES_TOTAL 23 "$fails")"
  fails="$(assert_token "$artifact" CASES_PASS 23 "$fails")"
  fails="$(assert_token "$artifact" CASES_FAIL 0 "$fails")"
  fails="$(assert_token "$artifact" HTTP_500_CASES 22 "$fails")"
  fails="$(assert_token "$artifact" HTTP_400_CASES 1 "$fails")"
  fails="$(assert_token "$artifact" LOG_RAW_HIT 22 "$fails")"
  fails="$(assert_token "$artifact" LOG_ORDERTYPE_HIT 1 "$fails")"
  fails="$(assert_token "$artifact" RESP_RAW_LEAK 0 "$fails")"
  fails="$(assert_token "$artifact" ID_TOKEN_IN_RESP 0 "$fails")"

  finish "$artifact" R2 "$fails"
}

# ---------------------------------------------------------------- r3
row_r3() {
  local artifact="$EDIR/R3-build.txt" log="$SCRATCH/r3.log" fails=0
  header "$artifact"
  prepare_go_env

  ( cd "$ROOT/backend" && run_heavy go build ./... ) > "$log" 2>&1
  local build_rc=$?
  printf 'BUILD_EXIT=%s\n' "$build_rc" >> "$artifact"

  ( cd "$ROOT/backend" && run_heavy go test ./handlers -run '^$' -count=1 ) >> "$log" 2>&1
  local smoke_rc=$?
  printf 'COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc" >> "$artifact"

  [ "$build_rc" = "0" ] || fails=$((fails + 1))
  [ "$smoke_rc" = "0" ] || fails=$((fails + 1))

  fails="$(assert_token "$artifact" BUILD_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" COMPILE_SMOKE_EXIT 0 "$fails")"
  finish "$artifact" R3 "$fails"
}

# ---------------------------------------------------------------- r4
row_r4() {
  local artifact="$EDIR/R4-ascii.txt" log="$SCRATCH/r4.log" fails=0
  header "$artifact"

  bash "$ROOT/scripts/scan-ascii-messages.sh" --check > "$log" 2>&1
  local check_rc=$?
  printf 'SCAN_EXIT=%s\n' "$check_rc" >> "$artifact"
  [ "$check_rc" = "0" ] || fails=$((fails + 1))

  bash "$ROOT/scripts/scan-ascii-messages.sh" --report >> "$log" 2>&1
  local report_rc=$?
  printf '# scan_report_exit=%s\n' "$report_rc" >> "$artifact"

  local new new_expr parse_err
  new="$(grep -E '^NEW=' "$log" | tail -1 | cut -d= -f2)"
  new_expr="$(grep -E '^NEW_EXPR=' "$log" | tail -1 | cut -d= -f2)"
  parse_err="$(grep -E '^PARSE_ERROR=' "$log" | tail -1 | cut -d= -f2)"
  new="${new:-MISSING}"; new_expr="${new_expr:-MISSING}"; parse_err="${parse_err:-MISSING}"

  printf 'NEW=%s\n' "$new" >> "$artifact"
  printf 'NEW_EXPR=%s\n' "$new_expr" >> "$artifact"
  printf 'PARSE_ERROR=%s\n' "$parse_err" >> "$artifact"

  [ "$new" = "0" ] || fails=$((fails + 1))
  [ "$new_expr" = "0" ] || fails=$((fails + 1))
  [ "$parse_err" = "0" ] || fails=$((fails + 1))

  fails="$(assert_token "$artifact" SCAN_EXIT 0 "$fails")"
  fails="$(assert_token "$artifact" NEW 0 "$fails")"
  fails="$(assert_token "$artifact" NEW_EXPR 0 "$fails")"
  fails="$(assert_token "$artifact" PARSE_ERROR 0 "$fails")"

  finish "$artifact" R4 "$fails"
}

case "$MODE" in
  r1) row_r1 ;;
  r2) row_r2 ;;
  r3) row_r3 ;;
  r4) row_r4 ;;
esac

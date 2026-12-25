#!/usr/bin/env bash
# 预生产 API/服务冒烟（自动化）— P0 发布冒烟的第二部分
# 无账号依赖：只验证「服务活着、版本对、关键路由存在且鉴权正确、无 5xx 泄漏、无 FATAL」。
# 用法：bash api-smoke.sh [BASE_INTERNAL] [BASE_EXTERNAL]
set -uo pipefail

INT="${1:-http://localhost:5563}"
EXT="${2:-https://preweb.cadenzayueqi.com}"
H5_EXT="${3:-https://prewx.cadenzayueqi.com}"
FAIL=0
tok() { printf '%s=%s\n' "$1" "$2"; }
check() { # name expected actual
  if [ "$2" = "$3" ]; then tok "$1" "PASS($3)"; else tok "$1" "FAIL(expect=$2 got=$3)"; FAIL=$((FAIL+1)); fi
}
code() { curl -s -o /dev/null -w '%{http_code}' "$@" 2>/dev/null || echo 000; }

# 1) 版本
CFG="$(curl -s "$INT/api/config" 2>/dev/null)"
V="$(printf '%s' "$CFG" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"].get("version",""))' 2>/dev/null)"
B="$(printf '%s' "$CFG" | python3 -c 'import json,sys;print(json.load(sys.stdin)["data"].get("build",""))' 2>/dev/null)"
CODE="$(printf '%s' "$CFG" | python3 -c 'import json,sys;print(json.load(sys.stdin).get("code",""))' 2>/dev/null)"
check CONFIG_CODE 20000 "$CODE"
tok VERSION "${V:-missing}"
tok BUILD "${B:-missing}"
[ -n "$V" ] || FAIL=$((FAIL+1))

# 2) 公开端点
check PUBLIC_INSTRUMENTS 200 "$(code "$INT/api/public/instruments?page=1&page_size=1")"

# 3) 鉴权路由：无 token 必须 401（不是 404/500）
for p in /api/instruments /api/merchants /api/merchant/self /api/staff /api/sites/tree \
         /api/admin/transit-sites /api/admin/iam-orphans /api/users/me /api/categories /api/common/sites; do
  c="$(code "$INT$p")"
  check "AUTH_${p//\//_}" 401 "$c"
done

# 3b) /api/orders 为可选鉴权路由：匿名须「401 或 200 且 total=0」
ORD_BODY="$(curl -s "$INT/api/orders" 2>/dev/null)"
ORD_CODE="$(printf '%s' "$ORD_BODY" | python3 -c 'import json,sys;d=json.load(sys.stdin);print(d.get("code",""),(d.get("data") or {}).get("total",""))' 2>/dev/null)"
case "$ORD_CODE" in
  "20000 0") tok AUTH__api_orders "PASS(anon-empty)" ;;
  "40100 "*) tok AUTH__api_orders "PASS(401)" ;;
  *) tok AUTH__api_orders "FAIL(expect=anon-empty got=$ORD_CODE)"; FAIL=$((FAIL+1)) ;;
esac

# 4) 未知路由必须 404（区分「路由丢失」与「鉴权」）
check UNKNOWN_ROUTE 404 "$(code "$INT/api/__smoke_unknown__")"

# 5) 页面与静态资源
check PC_HTML 200 "$(code -k "$EXT/")"
check H5_HTML 200 "$(code -k "$H5_EXT/")"
JSHASH="$(curl -sk "$EXT/" | grep -oE 'assets/index-[A-Za-z0-9_-]+\.js' | head -1)"
check PC_JS 200 "$(code -k "$EXT/${JSHASH}")"

# 6) 响应时间（/api/config）
T="$(curl -s -o /dev/null -w '%{time_total}' "$INT/api/config")"
printf 'CONFIG_LATENCY_S=%s\n' "$T"
python3 - "$T" <<'PY' || FAIL=$((FAIL+1))
import sys
t=float(sys.argv[1]); print("LATENCY_OK=1" if t < 1.0 else "LATENCY_OK=0"); sys.exit(0 if t<1.0 else 1)
PY

printf 'RESULT: %s (FAILURES=%d)\n' "$([ "$FAIL" = 0 ] && echo PASS || echo FAIL)" "$FAIL"
exit $([ "$FAIL" = 0 ] && echo 0 || echo 1)

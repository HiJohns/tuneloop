#!/usr/bin/env bash
# check-api-doc-messages.sh — 端点响应示例 ↔ 实现 `message` 字面量平价闸（#2902）
#
# 口径（#2902 Accepted Plan Rev.2）：
#   - 端点引用 = 文档中形如 `METHOD /api/...` 的引用；**`/api/v1/*` 是 beaconiam 上游引用，
#     不更新归属端点**（否则 `api.md` 的 `POST /api/user/reset-password` 示例会被上游
#     `POST /api/v1/users/reset-password` 抢走归属）。
#   - 只保留 `--prefix` 前缀族（默认 `user,orders,public,auth,wx`：P2 三前缀族 +
#     #2798 同批翻译的 auth/wx 族）；非本族示例不归并（例如复数 `/api/users/...`）。
#   - 端点 → handler 函数：`backend/main.go` 注册行最后一个逗号后的表达式 →
#     ① `recv.Method` 用 `^func \([a-z_]+ \*?<Ucfirst(recv)>\) <Method>\(`；
#     ② `handlers.X` 用 `^func X\(`；③ 零/多命中时回退「方法名唯一」；仍不唯一 →
#     `SKIP_UNRESOLVED`。函数体到下一个 `^func ` 为止。
#   - 判定顺序（固定）：端点/函数解析不出 → SKIP_UNRESOLVED；`msg` ∈ 函数体现存
#     `"message": "<msg>"` → MATCH（ASCII 与 CJK 同规则）；否则纯 ASCII → VIOLATION；
#     否则 → SKIP_CJK（模板/数据字段盲区，永不判红）。
#
# 用法：
#   check-api-doc-messages.sh [--doc FILE] [--repo-root DIR] [--prefix user,orders,public,auth,wx]
#                             [--report|--self-test]
#
# 输出（机器可判定）：
#   DOC=<path> SCOPE_ENDPOINTS=<n> SCOPE_EXAMPLES=<n> MATCH=<n> SKIP_CJK=<n>
#   SKIP_UNRESOLVED=<n> ASCII_EXAMPLES=<n> ASCII_UNMATCHED=<n> VIOLATION=<n>
#   DETAIL：OK|VIOLATION|SKIP <line> <METHOD> <path> "<msg>" <file>:<func>
#   RESULT: PASS|FAIL
#
# 退出码：0 PASS（VIOLATION=0）/ 1 VIOLATION>0 / 2 用法或输入不可读（不静默当 PASS）

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DOC=""
PREFIX="user,orders,public,auth,wx"
MODE="check"

usage() {
  sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --doc)        [ $# -ge 2 ] || usage; DOC="$2"; shift 2 ;;
    --repo-root)  [ $# -ge 2 ] || usage; REPO_ROOT="$2"; shift 2 ;;
    --prefix)     [ $# -ge 2 ] || usage; PREFIX="$2"; shift 2 ;;
    --report)     MODE="report"; shift ;;
    --self-test)  MODE="self-test"; shift ;;
    -h|--help)    usage ;;
    *)            echo "ERROR:unknown-arg:$1" >&2; exit 2 ;;
  esac
done

# ---- scope regex -----------------------------------------------------------
scope_re=""
IFS=',' read -r -a _prefixes <<< "$PREFIX"
for _p in "${_prefixes[@]}"; do
  [ -n "$_p" ] || continue
  if [ -z "$scope_re" ]; then scope_re="$_p"; else scope_re="$scope_re|$_p"; fi
done
[ -n "$scope_re" ] || { echo "ERROR:empty-prefix" >&2; exit 2; }
SCOPE_RE="^/api/(${scope_re})/"

# ---- helpers ---------------------------------------------------------------
is_ascii() { # string -> 0 when the string is pure printable ASCII
  if printf '%s' "$1" | LC_ALL=C grep -q '[^ -~]'; then return 1; fi
  return 0
}

handler_expr_of() { # "expr(arg1, arg2, ...)" -> last comma segment
  printf '%s' "$1" | awk -F',' '{print $NF}' | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

ucfirst() { # handler variable -> receiver type name
  local s="$1"
  printf '%s%s' "$(printf '%s' "${s:0:1}" | tr '[:lower:]' '[:upper:]')" "${s:1}"
}

# resolve_handler <expr> -> sets RES_FILE / RES_FUNC (empty on failure)
resolve_handler() {
  local expr="$1" name var method type hits count fallback
  RES_FILE=""; RES_FUNC=""
  [ -n "$expr" ] || return 1
  if [[ "$expr" =~ ^handlers\.([A-Za-z0-9_]+)$ ]]; then
    name="${BASH_REMATCH[1]}"
    hits="$(cd "$REPO_ROOT" && grep -rnE "^func ${name}\(" backend/handlers --include='*.go' 2>/dev/null)"
  elif [[ "$expr" =~ ^([a-z][A-Za-z0-9_]*)\.([A-Za-z0-9_]+)$ ]]; then
    var="${BASH_REMATCH[1]}"; method="${BASH_REMATCH[2]}"
    type="$(ucfirst "$var")"
    name="$method"
    hits="$(cd "$REPO_ROOT" && grep -rnE "^func \([a-z_]+ \*?${type}\) ${method}\(" backend/handlers --include='*.go' 2>/dev/null)"
    if [ -z "$hits" ]; then
      # 主路径未命中：回退「方法名唯一」（接收者变量名缩写可能不等于类型名，如
      # regSessionHandler -> RegistrationSessionHandler）。
      hits="$(cd "$REPO_ROOT" && grep -rnE "^func (\([a-z_]+ \*?[A-Za-z0-9_]+\) )?${method}\(" backend/handlers --include='*.go' 2>/dev/null)"
    fi
  else
    return 1
  fi
  count="$(printf '%s' "$hits" | grep -c . )"
  [ "$count" = "1" ] || return 1
  RES_FILE="${hits%%:*}"
  # grep -rn 输出 "<file>:<line>:<text>"
  local rest="${hits#*:}"
  RES_LINE="${rest%%:*}"
  RES_FUNC="$name"
  return 0
}

func_literals() { # <file> <start-line> -> one literal per line
  awk -v s="$1" -v start="$2" 'NR>=start { if (NR>start && /^func /) exit; print }' "$1" 2>/dev/null \
    | grep -oE '"message"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | sed -E 's/^"message"[[:space:]]*:[[:space:]]*"(.*)"$/\1/'
}

# ---- self-test -------------------------------------------------------------
self_test() {
  local base dirty unresolved rc_clean rc_dirty rc_unresolved skip_unresolved
  base="$(mktemp -d "$REPO_ROOT/tmp/check-api-doc-messages.XXXXXX")" || exit 2
  mkdir -p "$base/repo/backend/handlers" "$base/repo/docs/spec/api"

  cat > "$base/repo/backend/main.go" <<'GO'
package main

func register(r *gin.Engine) {
	r.POST("/user/orders", fakeHandler.CreateOrder)
	r.GET("/user/orders/:id", handlers.GetOrder)
}
GO

  cat > "$base/repo/backend/handlers/fake.go" <<'GO'
package handlers

func (h *FakeHandler) CreateOrder(c *gin.Context) {
	c.JSON(200, gin.H{"code": 20000, "message": "操作成功"})
}

func GetOrder(c *gin.Context) {
	c.JSON(200, gin.H{"code": 20000, "message": "success"})
}
GO

  cat > "$base/repo/docs/spec/api/api.md" <<'MD'
### clean fixture

**接口**: `POST /api/user/orders`

```json
{ "code": 20000, "message": "操作成功" }
```

**接口**: `GET /api/user/orders/:id`

```json
{ "code": 20000, "message": "success" }
```
MD

  cat > "$base/repo/docs/spec/api/dirty.md" <<'MD'
### dirty fixture

**接口**: `POST /api/user/orders`

```json
{ "code": 20000, "message": "old english" }
```
MD

  cat > "$base/repo/docs/spec/api/unresolved.md" <<'MD'
### unresolved fixture

**接口**: `POST /api/user/not-registered`

```json
{ "code": 20000, "message": "whatever" }
```
MD

  bash "${BASH_SOURCE[0]}" --repo-root "$base/repo" --doc "$base/repo/docs/spec/api/api.md" >/dev/null 2>&1
  rc_clean=$?
  bash "${BASH_SOURCE[0]}" --repo-root "$base/repo" --doc "$base/repo/docs/spec/api/dirty.md" >/dev/null 2>&1
  rc_dirty=$?
  local unresolved_out
  unresolved_out="$(bash "${BASH_SOURCE[0]}" --repo-root "$base/repo" --doc "$base/repo/docs/spec/api/unresolved.md" 2>&1)"
  rc_unresolved=$?
  skip_unresolved="$(printf '%s' "$unresolved_out" | sed -n 's/^SKIP_UNRESOLVED=\([0-9]*\)$/\1/p' | head -1)"

  rm -rf "$base"

  echo "SELFTEST_CLEAN_EXIT=$rc_clean"
  echo "SELFTEST_DIRTY_EXIT=$rc_dirty"
  echo "SELFTEST_UNRESOLVED_EXIT=$rc_unresolved"
  echo "SELFTEST_UNRESOLVED_SKIP=${skip_unresolved:-0}"
  if [ "$rc_clean" = "0" ] && [ "$rc_dirty" = "1" ] && [ "$rc_unresolved" = "0" ] \
     && [ "${skip_unresolved:-0}" = "1" ]; then
    echo "SELFTEST_RESULT=PASS"
    return 0
  fi
  echo "SELFTEST_RESULT=FAIL"
  return 1
}

if [ "$MODE" = "self-test" ]; then
  self_test
  exit $?
fi

# ---- input validation ------------------------------------------------------
REPO_ROOT="$(cd "$REPO_ROOT" 2>/dev/null && pwd)" || { echo "ERROR:repo-root-unreadable:$REPO_ROOT" >&2; exit 2; }
MAIN_GO="$REPO_ROOT/backend/main.go"
if [ -z "$DOC" ]; then DOC="$REPO_ROOT/docs/spec/api/api.md"; fi
if [ ! -r "$DOC" ]; then echo "ERROR:doc-unreadable:$DOC" >&2; exit 2; fi
if [ ! -r "$MAIN_GO" ]; then echo "ERROR:main-go-unreadable:$MAIN_GO" >&2; exit 2; fi

# ---- route table: "METHOD<TAB>/api/path<TAB>handler-expr" ------------------
declare -A ROUTE_EXPR=()
while IFS=$'\t' read -r method path expr; do
  [ -n "$method" ] || continue
  full="/api${path}"
  ROUTE_EXPR["$method $full"]="$(handler_expr_of "$expr")"
done < <(sed -nE 's/^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*\.(GET|POST|PUT|DELETE|PATCH)\("([^"]+)",[[:space:]]*(.*)\)[[:space:]]*$/\1\t\2\t\3/p' "$MAIN_GO")

# ---- document scan: in-scope examples + in-scope endpoint refs -------------
examples="$(awk -v scope="$SCOPE_RE" '
  {
    line=$0
    s=line
    while (match(s, /(GET|POST|PUT|DELETE|PATCH) \/api\/[A-Za-z0-9._:{}<>\/-]+/)) {
      tok=substr(s, RSTART, RLENGTH)
      sp=index(tok, " ")
      method=substr(tok, 1, sp-1)
      path=substr(tok, sp+1)
      # /api/v1/* 是 beaconiam 上游引用：不更新归属端点（Rev.2 D8）
      if (path !~ /^\/api\/v1\//) { cur_method=method; cur_path=path }
      s=substr(s, RSTART+RLENGTH)
    }
    if (line ~ /"message"[[:space:]]*:[[:space:]]*"/ && cur_path != "" && cur_path ~ scope) {
      v=line
      sub(/^.*"message"[[:space:]]*:[[:space:]]*"/, "", v)
      sub(/".*$/, "", v)
      printf "%d|%s|%s|%s\n", NR, cur_method, cur_path, v
    }
  }' "$DOC")"

endpoints="$(awk -v scope="$SCOPE_RE" '
  {
    s=$0
    while (match(s, /(GET|POST|PUT|DELETE|PATCH) \/api\/[A-Za-z0-9._:{}<>\/-]+/)) {
      tok=substr(s, RSTART, RLENGTH)
      sp=index(tok, " ")
      method=substr(tok, 1, sp-1)
      path=substr(tok, sp+1)
      if (path !~ /^\/api\/v1\// && path ~ scope) print method " " path
      s=substr(s, RSTART+RLENGTH)
    }
  }' "$DOC" | sort -u | grep -c . )"

SCORE_ENDPOINTS="$endpoints"
SCOPE_EXAMPLES=0; MATCH=0; SKIP_CJK=0; SKIP_UNRESOLVED=0
ASCII_EXAMPLES=0; ASCII_UNMATCHED=0; VIOLATION=0
details=""

if [ -n "$examples" ]; then
  while IFS='|' read -r lineno method path msg; do
    [ -n "$lineno" ] || continue
    SCOPE_EXAMPLES=$((SCOPE_EXAMPLES + 1))
    key="$method $path"
    expr="${ROUTE_EXPR[$key]-}"
    verdict="SKIP"; where="-"
    if [ -n "$expr" ]; then
      RES_FILE=""; RES_FUNC=""; RES_LINE=""
      if resolve_handler "$expr"; then
        if func_literals "$REPO_ROOT/$RES_FILE" "$RES_LINE" | grep -Fxq -- "$msg"; then
          verdict="OK"; MATCH=$((MATCH + 1))
        elif is_ascii "$msg"; then
          verdict="VIOLATION"; VIOLATION=$((VIOLATION + 1))
        else
          verdict="SKIP"; SKIP_CJK=$((SKIP_CJK + 1))
        fi
        where="$RES_FILE:$RES_FUNC"
      else
        SKIP_UNRESOLVED=$((SKIP_UNRESOLVED + 1))
      fi
    else
      SKIP_UNRESOLVED=$((SKIP_UNRESOLVED + 1))
    fi
    if is_ascii "$msg"; then
      ASCII_EXAMPLES=$((ASCII_EXAMPLES + 1))
      [ "$verdict" = "OK" ] || ASCII_UNMATCHED=$((ASCII_UNMATCHED + 1))
    fi
    details="${details}${verdict} ${lineno} ${method} ${path} \"${msg}\" ${where}"$'\n'
  done <<< "$examples"
fi

echo "DOC=$DOC"
echo "SCOPE_ENDPOINTS=$SCORE_ENDPOINTS"
echo "SCOPE_EXAMPLES=$SCOPE_EXAMPLES"
echo "MATCH=$MATCH"
echo "SKIP_CJK=$SKIP_CJK"
echo "SKIP_UNRESOLVED=$SKIP_UNRESOLVED"
echo "ASCII_EXAMPLES=$ASCII_EXAMPLES"
echo "ASCII_UNMATCHED=$ASCII_UNMATCHED"
echo "VIOLATION=$VIOLATION"
printf '%s' "$details"
if [ "$VIOLATION" -gt 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
exit 0

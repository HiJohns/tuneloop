#!/usr/bin/env bash
# verify-2647.sh — Evidence Contract 执行器（#2647，Rev.3）。
#
# 用法：bash scripts/verify-2647.sh <r2|r7|r8|r9|r10|r11|r12|all>
#        bash scripts/verify-2647.sh _gate <root> <tree> [artifact]   # 内部：单树门禁
#
#   r2   docs/evidence/2647/R2-write-sites.txt        写点双登记集合等值 + 同源配对 + 形态负例
#   r7   docs/evidence/2647/R7-users-roles-jsonb.txt  users.roles jsonb 写形状（静态 + 运行期）
#   r8   docs/evidence/2647/R8-role-change-mirror.txt 改角色同步镜像（写 → 列事实）
#   r9   docs/evidence/2647/R9-mirror-source.txt      镜像来源可判定 + 同步不降级
#   r10  docs/evidence/2647/R10-r2-redgreen.txt       R2 红绿实证（红样：改角色只写 role）
#   r11  docs/evidence/2647/R11-token-provenance.txt  8 个写点的 token 来源可追溯
#   r12  docs/evidence/2647/R12-role-write-injection.txt 同函数第二处只写 role 注入回归
#
# 每个 artifact 首行为 provenance：
#   # build=1.0.<fix短码> # commit=<fix 完整哈希> # dirty=<bool>
# 随后是可 grep 的 TOKEN=VALUE 断言行。
#
# 环境（可用环境变量覆盖）：POSTGRES_HOST=127.0.0.1 POSTGRES_PORT=15433
# POSTGRES_USER=tuneloop_user POSTGRES_PASSWORD=trust
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2647
EDIR="docs/evidence/$ISSUE"
HANDLERS_TREE="backend/handlers"
WORK="$ROOT/tmp/evidence-$ISSUE"
mkdir -p "$EDIR" "$WORK"

export PATH="/usr/local/go/bin:$PATH"
export POSTGRES_HOST="${POSTGRES_HOST:-127.0.0.1}"
export POSTGRES_PORT="${POSTGRES_PORT:-15433}"
export POSTGRES_USER="${POSTGRES_USER:-tuneloop_user}"
export POSTGRES_PASSWORD="${POSTGRES_PASSWORD:-trust}"
export TMPDIR="${TMPDIR:-$ROOT/tmp/gobuild}"
export GOCACHE="${GOCACHE:-$ROOT/tmp/gocache}"
mkdir -p "$TMPDIR" "$GOCACHE"

HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"
run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-1800}" -- "$@"
  else
    "$@"
  fi
}

COMMIT="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"
HEAD_SHA="$(git rev-parse HEAD)"

# 写点登记（D8）：path<TAB>form<TAB>occurrence-index（同 path+form 内按行号升序，1-based）。
# 登记键不含行号 —— 行号随编辑漂移；artifact 打印实际 file:line 供人工核对。
REGISTRY="$(cat <<'TSV'
backend/handlers/iam_callback.go	map-assign	1
backend/handlers/iam_proxy.go	struct-literal	1
backend/handlers/iam_proxy.go	map-assign	1
backend/handlers/merchant.go	map-assign	1
backend/handlers/merchant_member.go	struct-literal	1
backend/handlers/merchant_member.go	struct-literal	2
backend/handlers/user_staff.go	field-assign	1
backend/handlers/user_staff.go	map-assign	1
TSV
)"

# allowlist（D1）：3 个建号初始化写点 —— 业务角色字面量、无镜像。
# 理由：建号初始化值确定（site_admin / site_member），读侧有回退链，镜像由后续
# sync / 改角色刷新。ref = #2626 D1/D7。
ALLOWLIST="$(cat <<'TSV'
backend/handlers/site.go	site_admin
backend/handlers/site.go	site_member
backend/handlers/site_member_common.go	site_member
TSV
)"

# 字面量 role 写点的**已知初始化点** allowlist（path<TAB>form<TAB>value）：
#   * 3 个建号业务角色写点（D1，见 ALLOWLIST）
#   * IAM 级 role 原文初始化（USER / STAFF）：plan Input Truth 的 9 个 struct-literal
#     点 + `platform_staff.go` 的 inline map 字面量（同函数内的本地缓存更新）
#     + `iam_callback.go` 的单行多字段字面量（`IAMSub: …, Role: "USER"`，Round 3 Bug 1
#     修复后首次可见）。按 path+form+value 匹配，故同键的重复初始化共用一条。
# 其余字面量 role 写点一律 registry_eligible=1 —— 不再有「既不在册、也不进 allowlist」
# 的静默桶（Round 3 Bug 2）；闭环断言 = INIT_IAM_ROLE_UNLINKED=0 + LITERAL_ROLE_UNACCOUNTED=0。
REGISTRY_LITERAL_IAM="$(cat <<'TSV'
backend/handlers/account_merge.go	struct-literal	USER
backend/handlers/auth.go	struct-literal	USER
backend/handlers/iam_callback.go	struct-literal	USER
backend/handlers/platform_staff.go	struct-literal	STAFF
backend/handlers/platform_staff.go	inline-map-literal	STAFF
backend/handlers/registration_helpers.go	struct-literal	USER
backend/handlers/registration_session.go	struct-literal	USER
TSV
)"

# role 写点登记（D8）：仅「非字面量 role 赋值」纳入登记（建号/IAM 初始化用字符串
# 字面量，属 D1 allowlist / #2626 IAM 术语口径，不计入 ROLE registry）。
# 登记键 = path + form + 同 path/form 内的 occurrence index。
REGISTRY_ROLE="$(cat <<'TSV'
backend/handlers/iam_callback.go	map-assign	1
backend/handlers/iam_proxy.go	struct-literal	1
backend/handlers/iam_proxy.go	map-assign	1
backend/handlers/merchant.go	map-literal-key	1
backend/handlers/merchant_member.go	struct-literal	1
backend/handlers/merchant_member.go	struct-literal	2
backend/handlers/user_staff.go	field-assign	1
backend/handlers/user_staff.go	map-assign	1
TSV
)"

dirty_flag() {
  local d
  d="$(git status --porcelain -- ':!docs/evidence' ':!tmp' 2>/dev/null)"
  if [ -n "$d" ]; then echo "true"; else echo "false"; fi
}

provenance() {
  printf '# build=%s # commit=%s # dirty=%s\n# tree=%s' \
    "$BUILD" "$COMMIT" "$(dirty_flag)" "$HEAD_SHA"
}

header() {
  local artifact="$1"
  mkdir -p "$(dirname "$artifact")"
  provenance > "$artifact"
  printf '\n' >> "$artifact"
}

# extract_tokens <log>：把 t.Logf 的 TOKEN=VALUE 行（go test 前缀 `.go:NNN:`）归一化。
extract_tokens() {
  local log="$1"
  grep -E '[A-Z][A-Z0-9_]+=' "$log" \
    | sed -E 's/^.*\.go:[0-9]+: //' \
    | grep -E '^[A-Z][A-Z0-9_]+=' \
    | awk '!seen[$0]++'
}

# token_of <file> <TOKEN>：取 token 值（同名多行取最后一行）。
token_of() {
  sed -n "s/^$2=//p" "$1" 2>/dev/null | tail -1
}

# ---------------------------------------------------------------------------
# scan_sites <root> <tree> <out-json>
#
# 按 D8 的 5 种形态穷举 users.roles / users.role 写点，并给出每个写点的
# 「写表达式 + 派生来源 + 镜像配对」：
#   ① field-assign      <v>.Roles = <expr> / <v>.Role = <expr>（<v> 声明为 models.User）
#   ② map-assign        setUserRolesMirror(<m>, <expr>) / <m>["roles"] = <expr>
#                       / <m>["role"] = <expr>（<m> 经 Updates 落到 models.User）
#   ③ map-literal-key   <m> := map[string]interface{}{... "roles"/"role": <expr> ...}
#   ④ inline-map-literal Updates(map[string]interface{}{... "role": <expr> ...})
#   ⑤ struct-literal-key models.User{... Role:/Roles: <expr> ...}（含**单行/同行多字段**，
#                       不依赖行首 —— Round 3 Bug 1）
#
# 非 users 目标的写点逐条进 EXCLUDED 段留痕，不静默丢弃。
scan_sites() { # <root> <tree> <out-json>
  python3 - "$1" "$2" "$3" <<'PY'
import json
import os
import re
import sys

root, tree, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
hdir = os.path.join(root, tree)


def strip_comments(line):
    """Drop // comments (strings kept, so `"roles"` keys stay matchable)."""
    buf, i, in_str = [], 0, False
    while i < len(line):
        ch = line[i]
        if in_str:
            if ch == '\\':
                buf.append(ch)
                i += 1
                if i < len(line):
                    buf.append(line[i])
                    i += 1
                continue
            if ch == '"':
                in_str = False
            buf.append(ch)
            i += 1
            continue
        if ch == '"':
            in_str = True
            buf.append(ch)
            i += 1
            continue
        if ch == '/' and i + 1 < len(line) and line[i + 1] == '/':
            break
        buf.append(ch)
        i += 1
    return ''.join(buf)


def strip_code(line):
    """Drop // comments and double-quoted strings so brace counting stays sane."""
    buf, i, in_str = [], 0, False
    while i < len(line):
        ch = line[i]
        if in_str:
            if ch == '\\':
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            i += 1
            continue
        if ch == '/' and i + 1 < len(line) and line[i + 1] == '/':
            break
        buf.append(ch)
        i += 1
    return ''.join(buf)


def bal(text):
    return text.count('{') - text.count('}')


def block_end(code, start_idx):
    depth, j = bal(code[start_idx]), start_idx
    while depth > 0 and j + 1 < len(code):
        j += 1
        depth += bal(code[j])
    return j


def func_ranges(code):
    out, i = [], 0
    while i < len(code):
        if re.match(r'^\s*func\s', code[i]):
            j = block_end(code, i)
            nm = re.search(r'func\s+(?:\([^)]*\)\s*)?(\w+)', code[i])
            out.append((i + 1, j + 1, nm.group(1) if nm else '?'))
            i = j + 1
        else:
            i += 1
    return out


def enclosing(lineno, ranges):
    for start, end, name in ranges:
        if start <= lineno <= end:
            return name, start, end
    return '?', 1, 10 ** 9


def ident_model(ident, upto, fs, raw):
    """Resolve <ident>'s declared model type inside the enclosing function."""
    pats = [
        re.compile(r'\b' + re.escape(ident) + r'\s*:?=\s*&?models\.(\w+)\{'),
        re.compile(r'\bvar\s+' + re.escape(ident) + r'\s+\*?models\.(\w+)'),
        re.compile(r'\b' + re.escape(ident) + r'\s+\*?models\.(\w+)\b'),
    ]
    for k in range(min(upto, fs + 5000) - 1, fs - 2, -1):
        for pat in pats:
            m = pat.search(raw[k])
            if m:
                return m.group(1)
    return 'unknown'


def model_of_expr(expr, upto, fs, raw):
    expr = expr.strip().lstrip('&')
    m = re.match(r'models\.(\w+)\{', expr)
    if m:
        return m.group(1)
    m = re.match(r'^([A-Za-z_]\w*)$', expr)
    if m:
        return ident_model(m.group(1), upto, fs, raw)
    return 'unknown'


def map_model(ident, fs, fe, raw):
    """Model targeted by Updates(<ident>) inside the enclosing function."""
    call = re.compile(r'Updates\(\s*' + re.escape(ident) + r'\s*[,)]')
    for k in range(fs - 1, min(fe, len(raw))):
        if call.search(raw[k]):
            for kk in range(k, fs - 2, -1):
                m = re.search(r'Model\(&([^)]+)\)', raw[kk])
                if m:
                    return model_of_expr(m.group(1), kk + 1, fs, raw)
            return 'unknown'
    return 'unknown'


def derive_source(expr, fs, fe, raw):
    """Which symbol the written roles expression comes from, and how it was produced."""
    expr = expr.strip().rstrip(',')
    m = re.match(r'^([A-Za-z_]\w*)\.(All|all)$', expr)
    if m:
        var = m.group(1)
        for k in range(fs - 1, min(fe, len(raw))):
            if re.search(r'\b' + re.escape(var) + r'\s*(=|\:=)\s*services\.DeriveRoles\(', raw[k]):
                return var, 'DeriveRoles'
        return var, 'unknown'
    if expr.startswith('[]string{') or re.match(r'^"', expr):
        return expr, 'literal'
    return expr, 'unknown'


def match_brace(text, open_pos):
    """Offset of the `}` matching the `{` at open_pos (strings/backticks skipped)."""
    depth, i, in_str = 0, open_pos, False
    n = len(text)
    while i < n:
        ch = text[i]
        if in_str:
            if ch == '\\':
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '`':
            j = text.find('`', i + 1)
            i = n if j < 0 else j + 1
            continue
        if ch == '"':
            in_str = True
            i += 1
            continue
        if ch == '{':
            depth += 1
        elif ch == '}':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return n - 1


def field_spans(text, base_line):
    """(line, field, expr) for Role:/Roles: keys at depth 1 of a composite literal.

    Position independent: works for `models.User{Role: x}` on one line as well as
    for multi-field lines (`models.User{ID: a, Roles: b}`) — Round 3 Bug 1.
    """
    spans = []
    i, n = 0, len(text)
    depth, paren, in_str = 0, 0, False
    while i < n:
        ch = text[i]
        if in_str:
            if ch == '\\':
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '`':
            j = text.find('`', i + 1)
            i = n if j < 0 else j + 1
            continue
        if ch == '"':
            in_str = True
            i += 1
            continue
        if ch == '{':
            depth += 1
            i += 1
            continue
        if ch == '}':
            depth -= 1
            i += 1
            continue
        if ch in '([':
            if depth == 1:
                paren += 1
            i += 1
            continue
        if ch in ')]':
            if depth == 1 and paren > 0:
                paren -= 1
            i += 1
            continue
        if depth == 1 and paren == 0:
            m = re.match(r'(Role|Roles)\s*:', text[i:])
            prev = text[i - 1] if i else ''
            if m and not (prev.isalnum() or prev in '_.'):
                start = i + m.end()
                k, inner, s = start, 0, False
                while k < n:
                    c = text[k]
                    if s:
                        if c == '\\':
                            k += 2
                            continue
                        if c == '"':
                            s = False
                        k += 1
                        continue
                    if c == '"':
                        s = True
                        k += 1
                        continue
                    if c == '`':
                        j = text.find('`', k + 1)
                        k = n if j < 0 else j + 1
                        continue
                    if c in '{([':
                        inner += 1
                        k += 1
                        continue
                    if c in '})]':
                        if inner == 0:
                            break
                        inner -= 1
                        k += 1
                        continue
                    if c == ',' and inner == 0:
                        break
                    k += 1
                expr = text[start:k].strip()
                spans.append((base_line + text.count('\n', 0, i), m.group(1), expr))
                i = k
                continue
        i += 1
    return spans


BUSINESS_ROLES = {'site_member', 'site_admin', 'repair_technician',
                  'merchant_staff', 'merchant_admin', 'namespace_admin'}

sites, excluded, role_sites = [], [], []
unresolved_derived = 0

for fname in sorted(os.listdir(hdir)):
    if not fname.endswith('.go') or fname.endswith('_test.go'):
        continue
    rel = os.path.join(tree, fname)
    with open(os.path.join(hdir, fname), encoding='utf-8') as fh:
        raw = fh.read().split('\n')
    code = [strip_code(line) for line in raw]
    nc = [strip_comments(line) for line in raw]
    ranges = func_ranges(code)

    # char offsets for the comment-stripped view (strings kept, brace matching is
    # string-aware) → composite literals can start anywhere on a line.
    joined = '\n'.join(nc)
    line_starts, pos = [], 0
    for ln in nc:
        line_starts.append(pos)
        pos += len(ln) + 1

    def line_of(offset):
        lo, hi = 0, len(line_starts) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if line_starts[mid] <= offset:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1

    def literals(model_filter=None):
        for m in re.finditer(r'models\.(\w+)\{', joined):
            model = m.group(1)
            if model_filter and model != model_filter:
                continue
            brace = m.end() - 1
            close = match_brace(joined, brace)
            start_line = line_of(brace)
            yield model, brace, close, start_line

    # ---- struct literals（D8 ⑤）------------------------------------------
    for model, brace, close, start_line in literals():
        for lineno, field, expr in field_spans(joined[brace:close + 1], start_line):
            if model != 'User':
                if field == 'Roles':
                    excluded.append({'path': rel, 'line': lineno, 'model': model,
                                     'reason': 'non-users struct literal'})
                continue
            fn, fs, fe = enclosing(lineno, ranges)
            if field == 'Roles':
                src, kind = derive_source(expr, fs, fe, raw)
                sites.append({'path': rel, 'line': lineno, 'form': 'struct-literal',
                              'model': model, 'expr': expr,
                              'func': fn, 'source': src, 'source_kind': kind,
                              'literal': start_line})
            else:
                role_sites.append({'path': rel, 'line': lineno, 'form': 'struct-literal',
                                   'target': 'lit@%d' % start_line, 'expr': expr,
                                   'func': fn, 'literal': start_line, 'model': model})

    # ---- field assigns ---------------------------------------------------
    for idx0, line in enumerate(nc):
        m = re.match(r'^\s*([A-Za-z_]\w*)\.Roles\s*=\s*(.+)$', line)
        if not m:
            continue
        lineno = idx0 + 1
        fn, fs, fe = enclosing(lineno, ranges)
        model = ident_model(m.group(1), lineno, fs, raw)
        if model == 'User':
            src, kind = derive_source(m.group(2), fs, fe, raw)
            sites.append({'path': rel, 'line': lineno, 'form': 'field-assign',
                          'model': model, 'expr': m.group(2).strip(),
                          'func': fn, 'source': src, 'source_kind': kind,
                          'ident': m.group(1)})
        else:
            excluded.append({'path': rel, 'line': lineno, 'model': model,
                             'reason': 'non-users field assignment'})

    # ---- setUserRolesMirror(<map>, <expr>) -------------------------------
    for idx0, line in enumerate(nc):
        if re.search(r'^func\s+setUserRolesMirror', line):
            continue
        m = re.search(r'setUserRolesMirror\(\s*([A-Za-z_]\w*)\s*,\s*([^)]+)\)', line)
        if not m:
            continue
        lineno = idx0 + 1
        fn, fs, fe = enclosing(lineno, ranges)
        src, kind = derive_source(m.group(2), fs, fe, raw)
        sites.append({'path': rel, 'line': lineno, 'form': 'map-assign',
                      'model': 'User', 'expr': m.group(2).strip(),
                      'func': fn, 'source': src, 'source_kind': kind,
                      'map': m.group(1)})

    # ---- <map>["roles"] = <expr> -----------------------------------------
    for idx0, line in enumerate(nc):
        m = re.search(r'([A-Za-z_]\w*)\["roles"\]\s*=\s*(.+)$', line)
        if not m:
            continue
        ident, expr = m.group(1), m.group(2)
        lineno = idx0 + 1
        fn, fs, fe = enclosing(lineno, ranges)
        model = map_model(ident, fs, fe, raw)
        if model == 'User':
            src, kind = derive_source(expr, fs, fe, raw)
            sites.append({'path': rel, 'line': lineno, 'form': 'map-assign',
                          'model': model, 'expr': expr.strip(),
                          'func': fn, 'source': src, 'source_kind': kind,
                          'map': ident})
        else:
            excluded.append({'path': rel, 'line': lineno, 'model': model,
                             'reason': 'non-users map assignment'})

    # ---- <map> := map[string]interface{}{ ... "roles": <expr> ... } ------
    for idx0, line in enumerate(nc):
        m = re.search(r'([A-Za-z_]\w*)\s*:=\s*map\[string\]interface\{\}\{', line)
        if not m:
            continue
        ident = m.group(1)
        end = block_end(code, idx0)
        for k in range(idx0, end + 1):
            if not re.search(r'"roles"\s*:', nc[k]):
                continue
            lineno = k + 1
            fn, fs, fe = enclosing(lineno, ranges)
            model = map_model(ident, fs, fe, raw)
            expr = re.split(r'"roles"\s*:\s*', raw[k], 1)[1].strip().rstrip(',')
            if model == 'User':
                src, kind = derive_source(expr, fs, fe, raw)
                sites.append({'path': rel, 'line': lineno, 'form': 'map-literal-key',
                              'model': model, 'expr': expr,
                              'func': fn, 'source': src, 'source_kind': kind,
                              'map': ident})
            else:
                excluded.append({'path': rel, 'line': lineno, 'model': model,
                                 'reason': 'non-users map literal key'})

    # ---- role writes（D8 ①②③④⑤，登记键 path+form+index） --------------------

    def add_role(line_no, form, target, expr, func, model):
        global unresolved_derived
        expr = expr.strip().rstrip(',')
        if model != 'User':
            # 已解析为非 users 目标（SiteMember 等）→ EXCLUDED 留痕即可；
            # UNRESOLVED_DERIVED 只统计「目标解析不到」却写派生表达式的点。
            # field-assign 目标解析不到 = 非 row 写入（如 `req.Role = "site_member"`
            # 的请求兜底），不是 DB 写点，不计入 UNRESOLVED_DERIVED。
            if model in ('unknown', '') and form != 'field-assign' and (
                    re.search(r'\.(Primary|All)$', expr)
                    or expr.strip('"') in BUSINESS_ROLES):
                unresolved_derived += 1
                excluded.append({'path': rel, 'line': line_no, 'model': model,
                                 'reason': 'unresolved target with derived expr'})
            else:
                excluded.append({'path': rel, 'line': line_no, 'model': model,
                                 'reason': 'non-users role write'})
            return
        role_sites.append({'path': rel, 'line': line_no, 'form': form,
                           'target': target, 'expr': expr, 'func': func,
                           'model': model})

    # ② field-assign：<ident>.Role = <expr>
    for idx0, line in enumerate(nc):
        m = re.match(r'^\s*([A-Za-z_]\w*)\.Role\s*=\s*(.+)$', line)
        if not m:
            continue
        fn, fs, fe = enclosing(idx0 + 1, ranges)
        add_role(idx0 + 1, 'field-assign', m.group(1), m.group(2), fn,
                 ident_model(m.group(1), idx0 + 1, fs, raw))

    # ② map-assign：<m>["role"] = <expr>
    for idx0, line in enumerate(nc):
        m = re.search(r'([A-Za-z_]\w*)\["role"\]\s*=\s*(.+)$', line)
        if not m:
            continue
        fn, fs, fe = enclosing(idx0 + 1, ranges)
        add_role(idx0 + 1, 'map-assign', m.group(1), m.group(2), fn,
                 map_model(m.group(1), fs, fe, raw))

    # ③ map-literal-key / ④ inline-map-literal："role": <expr> 在 map 字面量内
    for idx0, line in enumerate(nc):
        m = re.search(r'([A-Za-z_]\w*)\s*:=\s*map\[string\]interface\{\}\{', line)
        inline = re.search(r'Updates\(map\[string\]interface\{\}\{', line)
        if not m and not inline:
            continue
        form = 'map-literal-key' if m else 'inline-map-literal'
        target = m.group(1) if m else 'inline@%d' % idx0
        end = block_end(code, idx0)
        fn0, fs0, fe0 = enclosing(idx0 + 1, ranges)
        if m:
            inline_model = map_model(m.group(1), fs0, fe0, raw)
        else:
            inline_model = 'unknown'
            for k in range(idx0, max(-1, idx0 - 4), -1):
                mm = re.search(r'Model\(&models\.(\w+)\{\}\)', nc[k])
                if mm:
                    inline_model = mm.group(1)
                    break
                mm = re.search(r'Model\(&([A-Za-z_]\w*)\)', nc[k])
                if mm:
                    inline_model = ident_model(mm.group(1), k + 1, fs0, raw)
                    break
        for k in range(idx0, end + 1):
            mk = re.search(r'"role"\s*:\s*([^,}]+)', nc[k])
            if not mk:
                continue
            add_role(k + 1, form, target, mk.group(1), fn0, inline_model)


def role_sym(expr):
    m = re.match(r'^([A-Za-z_]\w*)\.Primary$', expr.strip())
    return m.group(1) if m else None


def roles_sym(expr):
    m = re.match(r'^([A-Za-z_]\w*)\.All$', expr.strip())
    return m.group(1) if m else None


def site_target(s):
    if s['form'] == 'struct-literal':
        return 'lit@%s' % s.get('literal')
    if s['form'] == 'field-assign':
        return s.get('ident') or ''
    return s.get('map') or ''


# D9：pairing = same file + same func + same write target + nearest roles write ≤15 lines.
role_assigns = []
for r in sorted(role_sites, key=lambda x: x['line']):
    cands = [s for s in sites
             if s['path'] == r['path'] and s['func'] == r['func']
             and site_target(s) == r['target']
             and abs(s['line'] - r['line']) <= 15]
    nearest = min(cands, key=lambda s: abs(s['line'] - r['line'])) if cands else None
    sym_p = role_sym(r['expr'])
    sym_all = roles_sym(nearest['expr']) if nearest else None
    same_source = 1 if (sym_p and sym_all and sym_p == sym_all) else 0
    is_delta = (r['form'] == 'map-assign'
                and r['path'].endswith('iam_proxy.go')
                and r['expr'] == 'mirror.Primary')
    role_assigns.append(dict(r, has_mirror=bool(nearest), same_source=same_source,
                             paired_with=(nearest['line'] if nearest else None),
                             literal_role=(1 if r['expr'].startswith('"') else 0),
                             delta_only=(1 if is_delta else 0)))

result = {
    'tree': tree,
    'sites': sites,
    'excluded': excluded,
    'role_assigns': role_assigns,
    'unresolved_derived': unresolved_derived,
}
with open(out_path, 'w', encoding='utf-8') as fh:
    json.dump(result, fh, ensure_ascii=False, indent=1)
print('SCANNED tree=%s sites=%d excluded=%d role_assigns=%d unresolved_derived=%d'
      % (tree, len(sites), len(excluded), len(role_assigns), unresolved_derived))
PY
}

# ---------------------------------------------------------------------------
# gate_run <root> <tree> [artifact]
#
# 唯一门禁判定（D8 登记集合等值 + D9 同源 + D1/literal allowlist）：
# R2 / R10 / R12 与所有注入自检共用同一函数，避免「红样判据」与「门禁判据」分叉。
# 输出可 grep 的 TOKEN=VALUE 行；artifact 给定时同时写入明细段。
gate_run() { # <root> <tree> [artifact]
  local root="$1" tree="$2" artifact="${3:-}"
  local tag sites_json
  tag="$(printf '%s' "$root" | md5sum | cut -c1-8)"
  sites_json="$WORK/sites-gate-$tag.json"

  if ! scan_sites "$root" "$tree" "$sites_json" > /dev/null 2>&1; then
    echo "ASSERT_FAIL: SCANNER_ERROR"
    [ -n "$artifact" ] && echo "ASSERT_FAIL: SCANNER_ERROR" >> "$artifact"
    return 2
  fi

  printf '%s\n' "$REGISTRY" > "$WORK/registry-2647.tsv"
  printf '%s\n' "$REGISTRY_ROLE" > "$WORK/registry-role-2647.tsv"
  printf '%s\n' "$ALLOWLIST" > "$WORK/allowlist-business-2647.tsv"
  printf '%s\n' "$REGISTRY_LITERAL_IAM" > "$WORK/allowlist-iam-2647.tsv"

  python3 - "$sites_json" "$WORK/registry-2647.tsv" "$WORK/registry-role-2647.tsv" \
    "$WORK/allowlist-business-2647.tsv" "$WORK/allowlist-iam-2647.tsv" \
    "$artifact" <<'PY'
import json
import re
import sys

sites_json, reg_roles_path, reg_role_path = sys.argv[1], sys.argv[2], sys.argv[3]
allow_biz_path, allow_iam_path, artifact = sys.argv[4], sys.argv[5], sys.argv[6]

data = json.load(open(sites_json, encoding='utf-8'))


def rows(path):
    out = []
    for line in open(path, encoding='utf-8'):
        line = line.rstrip('\n')
        if not line.strip():
            continue
        out.append(line.split('\t'))
    return out


def reg_keys(path):
    return {(p, f, int(i)) for p, f, i in rows(path)}


def index_by_form(items):
    buckets = {}
    for s in sorted(items, key=lambda x: (x['path'], x['line'])):
        buckets.setdefault((s['path'], s['form']), []).append(s)
    keyed = []
    for (p, f), group in buckets.items():
        for i, s in enumerate(group, 1):
            keyed.append((p, f, i, s))
    return keyed


LITERAL = re.compile(r'^"(.*)"$')

biz_allow = {(r[0], r[1]) for r in rows(allow_biz_path)}
iam_allow = {(r[0], r[1], r[2]) for r in rows(allow_iam_path)}
biz_hit_keys, iam_hit_keys = set(), set()
biz_hits, iam_hits = 0, 0

assigns = []
for r in data['role_assigns']:
    r = dict(r)
    m = LITERAL.match(r['expr'].strip())
    value = m.group(1) if m else None
    r['literal_value'] = value
    kind = None
    if value is not None:
        if (r['path'], value) in biz_allow:
            kind = 'business'
            biz_hit_keys.add((r['path'], value))
            biz_hits += 1
        elif (r['path'], r['form'], value) in iam_allow:
            kind = 'iam'
            iam_hit_keys.add((r['path'], r['form'], value))
            iam_hits += 1
    r['allow_kind'] = kind
    # D8 / Round 3 Bug 2：已知字面量初始化点 → allowlist（不计入 ROLE registry）；
    # 其余字面量 role 写点一律登记（不再有静默桶）。
    r['registry_eligible'] = 0 if kind else 1
    assigns.append(r)

eligible = [r for r in assigns if r['registry_eligible']]
literal_unaccounted = sum(1 for r in eligible if r['literal_value'] is not None)

keyed_roles = index_by_form(data['sites'])
det_roles = {(p, f, i) for p, f, i, _ in keyed_roles}
reg_roles = reg_keys(reg_roles_path)
unreg_roles = sorted(det_roles - reg_roles)
stale_roles = sorted(reg_roles - det_roles)

keyed_role = index_by_form(eligible)
det_role = {(p, f, i) for p, f, i, _ in keyed_role}
reg_role = reg_keys(reg_role_path)
unreg_role = sorted(det_role - reg_role)
stale_role = sorted(reg_role - det_role)

same_source = sum(1 for r in eligible if r['same_source'])
# Round 3 Bug 3：缺镜像 **或** 有镜像但不同源（D9）都算「写 role 不写镜像」。
without_mirror = sum(1 for r in eligible if (not r['has_mirror']) or (not r['same_source']))
delta_only = sum(1 for r in eligible if r.get('delta_only'))
biz_unlinked = len(biz_allow - biz_hit_keys)
iam_unlinked = len(iam_allow - iam_hit_keys)
inline = sum(1 for s in data['sites']
             if re.match(r'^(?:\[\]string\{[\s\S]*\}|"[^"]*")$', s['expr'].strip()))
unresolved = data.get('unresolved_derived', 0)

tokens = {
    'WRITE_SITES_ENUM': len(det_roles),
    'WRITE_SITES_UNREGISTERED': len(unreg_roles),
    'WRITE_SITES_STALE': len(stale_roles),
    'WRITE_INLINE_LITERAL': inline,
    'ROLE_SITES_ENUM': len(det_role),
    'ROLE_SITES_UNREGISTERED': len(unreg_role),
    'ROLE_SITES_STALE': len(stale_role),
    'ROLE_SITE_SAME_SOURCE': same_source,
    'ROLE_ASSIGN_WITHOUT_MIRROR': without_mirror,
    'DELTA_ONLY_REGISTERED': delta_only,
    'UNRESOLVED_DERIVED': unresolved,
    'ALLOWLIST_ENTRIES': biz_hits,
    'ALLOWLIST_UNLINKED': biz_unlinked,
    'INIT_IAM_ROLE_ENTRIES': iam_hits,
    'INIT_IAM_ROLE_UNLINKED': iam_unlinked,
    'LITERAL_ROLE_UNACCOUNTED': literal_unaccounted,
}

expected = {
    'WRITE_SITES_ENUM': 8,
    'WRITE_SITES_UNREGISTERED': 0,
    'WRITE_SITES_STALE': 0,
    'WRITE_INLINE_LITERAL': 0,
    'ROLE_SITES_ENUM': 8,
    'ROLE_SITES_UNREGISTERED': 0,
    'ROLE_SITES_STALE': 0,
    'ROLE_SITE_SAME_SOURCE': 8,
    'ROLE_ASSIGN_WITHOUT_MIRROR': 0,
    'DELTA_ONLY_REGISTERED': 1,
    'UNRESOLVED_DERIVED': 0,
    'ALLOWLIST_ENTRIES': 3,
    'ALLOWLIST_UNLINKED': 0,
    'INIT_IAM_ROLE_ENTRIES': 11,
    'INIT_IAM_ROLE_UNLINKED': 0,
    'LITERAL_ROLE_UNACCOUNTED': 0,
}
order = ['WRITE_SITES_ENUM', 'WRITE_SITES_UNREGISTERED', 'WRITE_SITES_STALE',
         'WRITE_INLINE_LITERAL', 'ROLE_SITES_ENUM', 'ROLE_SITES_UNREGISTERED',
         'ROLE_SITES_STALE', 'ROLE_SITE_SAME_SOURCE', 'ROLE_ASSIGN_WITHOUT_MIRROR',
         'DELTA_ONLY_REGISTERED', 'UNRESOLVED_DERIVED', 'ALLOWLIST_ENTRIES',
         'ALLOWLIST_UNLINKED', 'INIT_IAM_ROLE_ENTRIES', 'INIT_IAM_ROLE_UNLINKED',
         'LITERAL_ROLE_UNACCOUNTED']

fails = ['ASSERT_FAIL: %s=%s' % (k, tokens[k])
         for k in order if tokens[k] != expected[k]]

lines = []
if artifact:
    lines.append('## REGISTRY（D8：8 个语句级 roles 写点，等值断言）')
    for p, f, i, s in sorted(keyed_roles, key=lambda t: (t[0], t[1], t[2])):
        lines.append('SITE %s:%d form=%s idx=%d expr=%s source=%s(%s) func=%s registered=%s'
                     % (p, s['line'], f, i, s['expr'], s['source'], s['source_kind'],
                        s['func'], 'yes' if (p, f, i) in reg_roles else 'NO'))
    lines.append('## EXCLUDED（非 users.roles 写点，穷举留痕）')
    for e in sorted(data['excluded'], key=lambda x: (x['path'], x['line'])):
        lines.append('EXCLUDED %s:%d model=%s reason=%s'
                     % (e['path'], e['line'], e['model'], e['reason']))
    lines.append('## ALLOWLIST（D1：建号初始化业务角色写点，reason=建号初始化 ref=#2626 D1/D7）')
    for r in assigns:
        if r['allow_kind'] == 'business':
            lines.append('ALLOWLIST %s:%d form=%s role=%s'
                         % (r['path'], r['line'], r['form'], r['literal_value']))
    lines.append('## INIT_IAM_ROLE（IAM 级 role 原文初始化，D1 不计；#2626 术语口径）')
    for r in assigns:
        if r['allow_kind'] == 'iam':
            lines.append('INIT_IAM_ROLE %s:%d form=%s role=%s'
                         % (r['path'], r['line'], r['form'], r['literal_value']))
    lines.append('## ROLE REGISTRY（D8：8 个 role 写点 = path+form+index 等值）')
    for r in assigns:
        lines.append('ROLE_ASSIGN %s:%d form=%s target=%s mirror=%s expr=%s same_source=%d '
                     'paired_with=%s eligible=%d allow=%s'
                     % (r['path'], r['line'], r['form'], r['target'],
                        'yes' if r['has_mirror'] else 'NO', r['expr'], r['same_source'],
                        r.get('paired_with'), r['registry_eligible'],
                        r['allow_kind'] or '-'))
    for p, f, i in unreg_roles:
        lines.append('ASSERT_FAIL: WRITE_SITES_UNREGISTERED=%s form=%s idx=%d' % (p, f, i))
    for p, f, i in stale_roles:
        lines.append('ASSERT_FAIL: WRITE_SITES_STALE=%s form=%s idx=%d' % (p, f, i))
    for p, f, i in unreg_role:
        lines.append('ASSERT_FAIL: ROLE_SITES_UNREGISTERED=%s form=%s idx=%d' % (p, f, i))
    for p, f, i in stale_role:
        lines.append('ASSERT_FAIL: ROLE_SITES_STALE=%s form=%s idx=%d' % (p, f, i))
    for r in eligible:
        if (not r['has_mirror']) or (not r['same_source']):
            lines.append('ASSERT_FAIL: ROLE_ASSIGN_WITHOUT_MIRROR %s:%d form=%s expr=%s '
                         'mirror=%s same_source=%d'
                         % (r['path'], r['line'], r['form'], r['expr'],
                            'yes' if r['has_mirror'] else 'NO', r['same_source']))
    lines.append('REGISTRY_CHECK ENUM=%d UNREGISTERED=%d STALE=%d'
                 % (len(det_roles), len(unreg_roles), len(stale_roles)))
    lines.extend(fails)

block = '\n'.join(lines + ['%s=%s' % (k, tokens[k]) for k in order])
print(block)
if artifact:
    with open(artifact, 'a', encoding='utf-8') as fh:
        fh.write(block + '\n')
sys.exit(1 if fails else 0)
PY
}

# ---------------------------------------------------------------------- R2
row_r2() {
  local artifact="$EDIR/R2-write-sites.txt"
  header "$artifact"
  local rc=0 tokens="$WORK/r2-gate-tokens.txt"
  gate_run "$ROOT" "$HANDLERS_TREE" "$artifact" > "$tokens" 2>&1 || rc=$?

  local ram
  ram="$(token_of "$tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  [ "$ram" = "0" ] || rc=1

  # delta-only 登记豁免（D9）：SyncUsers 的 role 写是「与既有值不同才写」的增量写法，
  # 镜像写同源于同一 `mirror` 变量 —— 但豁免必须可核验：计划 D9 的守卫行
  # `if len(existingUser.Roles) == 0 {` 存在，且该站点在册。
  local delta_guard delta_registered delta_exempt=0
  delta_guard="$(grep -c 'if len(existingUser.Roles) == 0 {' backend/handlers/iam_proxy.go || true)"
  delta_registered="$(printf '%s\n' "$REGISTRY" | grep -c 'backend/handlers/iam_proxy.go	map-assign	1' || true)"
  if [ "$delta_guard" -ge 1 ] && [ "$delta_registered" = "1" ]; then
    delta_exempt=1
  fi
  {
    echo "DELTA_ONLY_SITE=backend/handlers/iam_proxy.go delta_guard=$delta_guard registered=$delta_registered"
    echo "DELTA_ONLY_EXEMPT=$delta_exempt"
  } >> "$artifact"
  [ "$delta_exempt" = "1" ] || rc=1

  # ---- 形态负例自检（Round 3 Bug 1/2）-------------------------------------
  # 四种注入形态必须在同一条门禁上转红：单行复合字面量（role / roles）、
  # 内联 map 字面量、字面量 map 赋值。每个自检在独立副本树上进行，不改工作树。
  local form inj_root inj_tokens inj_rc
  for form in injD injI injC injH; do
    inj_root="$WORK/inj-$form"
    rm -rf "$inj_root"
    mkdir -p "$inj_root/$HANDLERS_TREE"
    cp backend/handlers/*.go "$inj_root/$HANDLERS_TREE/"
    python3 - "$inj_root/$HANDLERS_TREE/user_staff.go" "$form" <<'PYINJ'
import sys

path, form = sys.argv[1], sys.argv[2]
src = open(path, encoding='utf-8').read()
needle = '\t\tif err := setUserRolesMirror(updates, mirror.All); err != nil {'
if needle not in src:
    raise SystemExit(2)
end = src.index(needle)
close = src.index('\t\t}\n', end) + len('\t\t}\n')
snippets = {
    # 单行复合字面量（D8 ⑤ 形态，Round 3 Bug 1）
    'injD': '\t\t_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(&models.User{Role: newRole})\n',
    'injI': '\t\t_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(&models.User{Roles: mirror.All})\n',
    # 内联 map 字面量 + 字面量 role 赋值（Round 3 Bug 2）
    'injC': '\t\t_ = db.Model(&models.User{}).Where("id = ?", userID).Updates(map[string]interface{}{"role": "site_admin"})\n',
    'injH': '\t\tupdates["role"] = "site_admin"\n',
}
if form not in snippets:
    raise SystemExit(3)
open(path, 'w', encoding='utf-8').write(src[:close] + snippets[form] + src[close:])
print('INJECTED ' + form)
PYINJ
    if [ "$?" != "0" ]; then
      echo "ASSERT_FAIL: R2_INJECT_${form}_PATCH=1" >> "$artifact"
      rc=1
      continue
    fi
    inj_tokens="$WORK/r2-$form-tokens.txt"
    gate_run "$inj_root" "$HANDLERS_TREE" > "$inj_tokens" 2>&1
    inj_rc=$?
    {
      echo "R2_INJECT_${form}_EXIT=$inj_rc"
      echo "R2_INJECT_${form}_ASSERT=WRITE_SITES_ENUM=$(token_of "$inj_tokens" WRITE_SITES_ENUM) ROLE_SITES_ENUM=$(token_of "$inj_tokens" ROLE_SITES_ENUM) ROLE_SITES_UNREGISTERED=$(token_of "$inj_tokens" ROLE_SITES_UNREGISTERED) ROLE_ASSIGN_WITHOUT_MIRROR=$(token_of "$inj_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
    } >> "$artifact"
    [ "$inj_rc" = "1" ] || rc=1
  done

  # 负例自检（变量形态）：合成 `updates["role"] = roleVar` 无镜像 → 必须被判缺镜像
  local negtree="$WORK/negtree" neg_json="$WORK/sites-negative-2647.json" neg_control
  rm -rf "$negtree"
  mkdir -p "$negtree/$HANDLERS_TREE"
  cat > "$negtree/$HANDLERS_TREE/zz_negative_2647.go" <<'GO'
package handlers

func syntheticVarNegative2647(db *gorm.DB, updates map[string]interface{}, roleVar string) {
	updates["role"] = roleVar
	db.Model(&models.User{}).Where("id = ?", roleVar).Updates(updates)
}
GO
  scan_sites "$negtree" "$HANDLERS_TREE" "$neg_json" > /dev/null 2>&1 || true
  neg_control="$(python3 - "$neg_json" <<'PY'
import json
import sys
try:
    data = json.load(open(sys.argv[1], encoding='utf-8'))
except Exception:
    print(0)
    raise SystemExit(0)
print(1 if [r for r in data['role_assigns'] if not r['has_mirror']] else 0)
PY
)"
  [ "$neg_control" = "1" ] || { echo "ASSERT_FAIL: R2_NEGATIVE_CONTROL_VAR=0" >> "$artifact"; rc=1; }
  echo "R2_NEGATIVE_CONTROL_VAR=$neg_control" >> "$artifact"

  [ "$rc" = "0" ] || return 1
  grep -Fq 'ROLE_SITES_ENUM=8' "$artifact" || return 1
  grep -Fq 'ROLE_SITES_UNREGISTERED=0' "$artifact" || return 1
  grep -Fq 'ROLE_SITES_STALE=0' "$artifact" || return 1
  grep -Fq 'ROLE_SITE_SAME_SOURCE=8' "$artifact" || return 1
  grep -Fq 'UNRESOLVED_DERIVED=0' "$artifact" || return 1
  grep -Fq 'LITERAL_ROLE_UNACCOUNTED=0' "$artifact" || return 1
  return 0
}

# ---------------------------------------------------------------------- R7
row_r7() {
  local artifact="$EDIR/R7-users-roles-jsonb.txt" log="$WORK/r7.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run 'TestUserRolesMirrorJSONB_2647' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"

  local sites_json="$WORK/sites-2647.json"
  if [ ! -s "$sites_json" ]; then
    scan_sites "$ROOT" "$HANDLERS_TREE" "$sites_json" > /dev/null 2>&1 || true
  fi

  local jsonb_sites raw_sites expr_ok=0
  jsonb_sites="$(python3 - "$sites_json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
print(sum(1 for s in data['sites'] if s['form'] == 'map-assign'))
PY
)"
  raw_sites="$(grep -rnE '\["roles"\]\s*=\s*[A-Za-z_][A-Za-z0-9_]*\.All' backend/handlers/*.go 2>/dev/null \
      | grep -v '_test.go' | wc -l | tr -d ' ')"
  [ "$jsonb_sites" -ge 4 ] 2>/dev/null && expr_ok=1
  if [ "$expr_ok" != "1" ]; then
    echo "ASSERT_FAIL: USERS_MIRROR_JSONB_EXPR=0 (map sites=$jsonb_sites)" >> "$artifact"
    rc=1
  fi
  if [ "$raw_sites" != "0" ]; then
    echo "ASSERT_FAIL: USERS_MIRROR_RAW_SLICE=$raw_sites" >> "$artifact"
    rc=1
  fi
  {
    echo "USERS_MIRROR_MAP_SITES=$jsonb_sites"
    # 契约 token = 4 个 map 写点全部经 ?::jsonb（helper 唯一出口）。
    echo "USERS_MIRROR_JSONB_EXPR=$jsonb_sites"
    echo "USERS_MIRROR_RAW_SLICE=$raw_sites"
  } >> "$artifact"

  [ "$rc" = "0" ] || return 1
  grep -Fq 'USERS_MIRROR_JSONB_EXPR=4' "$artifact" || return 1
  grep -Fq 'JSONB_TYPE_IS_ARRAY=1' "$artifact" || return 1
  grep -Fq 'JSONB_IS_NULL=0' "$artifact" || return 1
  grep -Fq 'RAW_SLICE_WRITE_ERROR=1' "$artifact" || return 1
  return 0
}

# ---------------------------------------------------------------------- R8
row_r8() {
  local artifact="$EDIR/R8-role-change-mirror.txt" log="$WORK/r8.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run 'TestUpdateUserRoleMirror_2647' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"
  [ "$rc" = "0" ] || return 1

  # D11：契约 token 由扫描计算（不从测试日志取常量）；与 R2 同函数同值
  # （gate_run，含 D9 同源语义）。
  local tokens="$WORK/r8-gate-tokens.txt"
  gate_run "$ROOT" "$HANDLERS_TREE" > "$tokens" 2>&1 || true
  {
    echo "ROLE_ASSIGN_WITHOUT_MIRROR=$(token_of "$tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
    echo "ROLE_SITE_SAME_SOURCE=$(token_of "$tokens" ROLE_SITE_SAME_SOURCE)"
    echo "TOKEN_SOURCE=scan"
    echo "TEST_EXIT=$rc"
  } >> "$artifact"

  grep -Fq 'HTTP=200' "$artifact" || return 1
  grep -Fq 'ROLE_ASSIGN_WITHOUT_MIRROR=0' "$artifact" || return 1
  grep -Fq 'ROLE_SITE_SAME_SOURCE=8' "$artifact" || return 1
  grep -Fq 'TOKEN_SOURCE=scan' "$artifact" || return 1
  grep -Fq 'TEST_EXIT=0' "$artifact" || return 1
  grep -Fq 'MIRROR_PRIMARY=site_admin' "$artifact" || return 1
  grep -Fq 'MIRROR_COLUMN_CONTAINS_SITE_ADMIN=1' "$artifact" || return 1
  grep -Fq 'MIRROR_COLUMN_CONTAINS_SITE_MEMBER=1' "$artifact" || return 1
  grep -Fq 'IAM_ASSIGN_CALLS=1' "$artifact" || return 1
  return 0
}

# ---------------------------------------------------------------------- R9
row_r9() {
  local artifact="$EDIR/R9-mirror-source.txt" log="$WORK/r9.log"
  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run 'TestSyncUsersMirrorNonDegrade_2647' -count=1 -v ) > "$log" 2>&1
  local rc=$?
  cat "$log" >> "$artifact"
  extract_tokens "$log" >> "$artifact"

  local sites_json="$WORK/sites-2647.json"
  if [ ! -s "$sites_json" ]; then
    scan_sites "$ROOT" "$HANDLERS_TREE" "$sites_json" > /dev/null 2>&1 || true
  fi

  local derive_ok derive_unreg second source_ok=0
  derive_ok="$(python3 - "$sites_json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
print(sum(1 for s in data['sites'] if s['source_kind'] == 'DeriveRoles'))
PY
)"
  derive_unreg="$(python3 - "$sites_json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
for s in data['sites']:
    if s['source_kind'] != 'DeriveRoles':
        print('SOURCE_UNAVAILABLE %s:%d expr=%s kind=%s'
              % (s['path'], s['line'], s['expr'], s['source_kind']))
print(sum(1 for s in data['sites'] if s['source_kind'] != 'DeriveRoles'))
PY
)"
  second="$(grep -rnE '\["roles"\]\s*=\s*[A-Za-z_][A-Za-z0-9_]*\.All' backend/handlers/*.go 2>/dev/null \
      | grep -v '_test.go' | wc -l | tr -d ' ')"
  echo "$derive_unreg" | sed '$d' >> "$artifact"
  local derive_missing
  derive_missing="$(printf '%s\n' "$derive_unreg" | tail -1)"
  if [ "$derive_missing" = "0" ] && [ "$derive_ok" -ge 8 ] 2>/dev/null; then
    source_ok=1
  fi
  if [ "$source_ok" != "1" ]; then
    echo "ASSERT_FAIL: MIRROR_SOURCE_DERIVE_ONLY=0 (ok=$derive_ok missing=$derive_missing)" >> "$artifact"
    rc=1
  fi
  if [ "$second" != "0" ]; then
    echo "ASSERT_FAIL: WRITE_SIDE_SECOND_ASSIGNMENT=$second" >> "$artifact"
    rc=1
  fi
  {
    echo "MIRROR_SOURCE_SITES=$derive_ok"
    echo "MIRROR_SOURCE_DERIVE_ONLY=$source_ok"
    echo "WRITE_SIDE_SECOND_ASSIGNMENT=$second"
  } >> "$artifact"

  [ "$rc" = "0" ] || return 1
  grep -Fq 'SYNC_SKIPS_NONEMPTY_MIRROR_OVERWRITE=1' "$artifact" || return 1
  grep -Fq 'SYNC_DEGRADES_NONEMPTY_MIRROR=0' "$artifact" || return 1
  # 测试保真：镜像没降级不能是因为写库失败被吞 —— 本次同步必须真的写成功。
  grep -Fq 'SYNC_CONFLICTS=0' "$artifact" || return 1
  if ! grep -Eq 'SYNC_WRITES_SUCCEEDED=[1-9]' "$artifact"; then
    echo "ASSERT_FAIL: SYNC_WRITE_NOT_EXERCISED（镜像未降级可能是写失败被掩盖）" >> "$artifact"
    return 1
  fi
  return 0
}

# --------------------------------------------------------------------- R10
# 红样：把 UpdateUser 的改角色分支还原成缺陷版（只写 updates["role"]，不派生镜像）。
# 绿样：真实树。同一个门禁函数（gate_run）跑两棵树 —— 红样不红即 FAIL。
row_r10() {
  local artifact="$EDIR/R10-r2-redgreen.txt"
  header "$artifact"
  local rc=0 redtree="$WORK/redtree"
  rm -rf "$redtree"
  mkdir -p "$redtree/$HANDLERS_TREE"
  cp backend/handlers/*.go "$redtree/$HANDLERS_TREE/"

  python3 - "$redtree/$HANDLERS_TREE/user_staff.go" "$artifact" <<'PY'
import sys

path, artifact = sys.argv[1], sys.argv[2]
src = open(path, encoding='utf-8').read()

before = src
src = src.replace(
    '\t\tunion := appendUniqueRoles(existingUser.Roles, newRole)\n'
    '\t\tmirror := services.DeriveRoles("", services.ToIAMRole(newRole), union)\n'
    '\t\tupdates["role"] = mirror.Primary\n',
    '\t\tupdates["role"] = newRole\n',
)
if src == before:
    print('RED_PATCH_FAIL: derive block not found', file=sys.stderr)
    sys.exit(1)

marker = '\t\tif err := setUserRolesMirror(updates, mirror.All); err != nil {'
start = src.find(marker)
if start < 0:
    print('RED_PATCH_FAIL: mirror block not found', file=sys.stderr)
    sys.exit(1)
line_start = src.rfind('\n', 0, start) + 1
i = src.index('{', start)
depth = 0
while i < len(src):
    if src[i] == '{':
        depth += 1
    elif src[i] == '}':
        depth -= 1
        if depth == 0:
            i += 1
            break
    i += 1
end = i
while end < len(src) and src[end] in ' \t':
    end += 1
if end < len(src) and src[end] == '\n':
    end += 1
src = src[:line_start] + src[end:]
open(path, 'w', encoding='utf-8').write(src)
print('RED_PATCH applied to UpdateUser (updates["role"] only, no mirror)')
PY
  [ "$?" = "0" ] || { echo "ASSERT_FAIL: RED_PATCH_FAILED" >> "$artifact"; return 1; }

  local red_tokens="$WORK/r10-red-tokens.txt" green_tokens="$WORK/r10-green-tokens.txt"
  local red_detail="$WORK/r10-red-detail.txt" green_detail="$WORK/r10-green-detail.txt"
  local red_rc green_rc red_count green_count ok=0
  gate_run "$redtree" "$HANDLERS_TREE" "$red_detail" > "$red_tokens" 2>&1; red_rc=$?
  gate_run "$ROOT" "$HANDLERS_TREE" "$green_detail" > "$green_tokens" 2>&1; green_rc=$?

  red_count="$(token_of "$red_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  green_count="$(token_of "$green_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  sed -n 's/^ROLE_ASSIGN /RED_SITE /p' "$red_detail" >> "$artifact"
  sed -n 's/^ROLE_ASSIGN /GREEN_SITE /p' "$green_detail" >> "$artifact"

  if [ "$red_count" -gt 0 ] 2>/dev/null && [ "$green_count" = "0" ] \
     && [ "$red_rc" = "1" ] && [ "$green_rc" = "0" ]; then
    ok=1
  fi
  {
    echo "RED_ROLE_WITHOUT_MIRROR=$red_count"
    echo "GREEN_ROLE_WITHOUT_MIRROR=$green_count"
    echo "RED_GATE_EXIT=$red_rc"
    echo "GREEN_GATE_EXIT=$green_rc"
    echo "REDGREEN_OK=$ok"
  } >> "$artifact"
  [ "$ok" = "1" ] || rc=1
  return "$rc"
}

# --------------------------------------------------------------------- R12
# 红样：在 UpdateUser 的 setUserRolesMirror 之后追加 `updates["role"] = newRole`
#（同函数同 map、无新增镜像写）→ 门禁必须 exit 1；移除后必须 exit 0。
# artifact 记录**触发断言**（Round 3 O2），不只 exit code。
row_r12() {
  local artifact="$EDIR/R12-role-write-injection.txt"
  local target="backend/handlers/user_staff.go" backup="$WORK/user_staff_backup_2647.go"
  header "$artifact"
  cp "$target" "$backup" || { echo "ASSERT_FAIL: BACKUP_FAILED" >> "$artifact"; return 1; }

  local inject_rc clean_rc=0 inject_ok=0
  local inj_tokens="$WORK/r12-injected-tokens.txt" clean_tokens="$WORK/r12-clean-tokens.txt"
  python3 - "$target" <<'PYINJ'
import sys
path = sys.argv[1]
src = open(path, encoding='utf-8').read()
needle = '\t\tif err := setUserRolesMirror(updates, mirror.All); err != nil {'
if needle not in src:
    raise SystemExit(2)
end = src.index(needle)
close = src.index('\t\t}\n', end) + len('\t\t}\n')
src = src[:close] + '\t\tupdates["role"] = newRole\n' + src[close:]
open(path, 'w', encoding='utf-8').write(src)
print('INJECTED')
PYINJ
  local inj_status=$?
  if [ "$inj_status" != "0" ]; then
    echo "ASSERT_FAIL: INJECT_PATCH_FAILED=$inj_status" >> "$artifact"
    cp "$backup" "$target"
    return 1
  fi

  gate_run "$ROOT" "$HANDLERS_TREE" > "$inj_tokens" 2>&1; inject_rc=$?
  local inj_enum inj_unreg inj_ram
  inj_enum="$(token_of "$inj_tokens" ROLE_SITES_ENUM)"
  inj_unreg="$(token_of "$inj_tokens" ROLE_SITES_UNREGISTERED)"
  inj_ram="$(token_of "$inj_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)"
  echo "R12_INJECT_EXIT=$inject_rc" >> "$artifact"
  echo "R12_INJECT_ASSERT=ROLE_SITES_ENUM=$inj_enum ROLE_SITES_UNREGISTERED=$inj_unreg ROLE_ASSIGN_WITHOUT_MIRROR=$inj_ram" >> "$artifact"
  [ "$inject_rc" = "1" ] && [ "$inj_enum" = "9" ] && [ "$inj_unreg" = "1" ] && inject_ok=1

  cp "$backup" "$target"
  gate_run "$ROOT" "$HANDLERS_TREE" > "$clean_tokens" 2>&1; clean_rc=$?
  echo "R12_CLEAN_EXIT=$clean_rc" >> "$artifact"
  echo "R12_CLEAN_ASSERT=ROLE_SITES_ENUM=$(token_of "$clean_tokens" ROLE_SITES_ENUM) ROLE_ASSIGN_WITHOUT_MIRROR=$(token_of "$clean_tokens" ROLE_ASSIGN_WITHOUT_MIRROR)" >> "$artifact"

  local cleaned=0
  if [ -z "$(git status --porcelain -- "$target")" ]; then cleaned=1; fi
  echo "INJECTION_CLEANED=$cleaned" >> "$artifact"

  [ "$inject_ok" = "1" ] || return 1
  [ "$clean_rc" = "0" ] || return 1
  [ "$cleaned" = "1" ] || return 1
  return 0
}

# --------------------------------------------------------------------- R11
# 每个登记写点的写表达式必须追溯到同一个派生来源（services.DeriveRoles）。
row_r11() {
  local artifact="$EDIR/R11-token-provenance.txt"
  header "$artifact"
  local rc=0 sites_json="$WORK/sites-2647.json"
  if [ ! -s "$sites_json" ]; then
    scan_sites "$ROOT" "$HANDLERS_TREE" "$sites_json" > /dev/null 2>&1 || true
  fi

  python3 - "$sites_json" "$artifact" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding='utf-8'))
artifact = sys.argv[2]
sites = sorted(data['sites'], key=lambda s: (s['path'], s['line']))
rows = ['TOKEN path=%s line=%d form=%s expr=%s source=%s source_kind=%s'
        % (s['path'], s['line'], s['form'], s['expr'], s['source'], s['source_kind'])
        for s in sites]
with open(artifact, 'a', encoding='utf-8') as fh:
    fh.write('## PROVENANCE（每行 = 一个写点的 token 来源）\n')
    fh.write('\n'.join(rows) + '\n')
PY

  local enum unreg provfile=0 role_enum
  local tokens="$WORK/r11-gate-tokens.txt"
  gate_run "$ROOT" "$HANDLERS_TREE" > "$tokens" 2>&1 || true
  role_enum="$(token_of "$tokens" ROLE_SITES_ENUM)"
  enum="$(grep -c '^TOKEN path=' "$artifact" || true)"
  unreg="$(grep '^TOKEN path=' "$artifact" | grep -v 'source_kind=DeriveRoles' | wc -l | tr -d ' ')"
  if [ "$enum" != "8" ]; then
    echo "ASSERT_FAIL: TOKEN_SOURCE_ENUM=$enum" >> "$artifact"
    rc=1
  fi
  if [ "$unreg" != "0" ]; then
    echo "ASSERT_FAIL: TOKEN_SOURCE_UNREGISTERED=$unreg" >> "$artifact"
    rc=1
  fi
  if [ -s "$artifact" ] && [ "$enum" = "8" ] && [ "$(grep -c '^TOKEN path=' "$artifact" || true)" = "8" ]; then
    provfile=1
  fi
  if [ "$provfile" != "1" ]; then
    echo "ASSERT_FAIL: PROVENANCE_FILE=0" >> "$artifact"
    rc=1
  fi
  # D11：`_test.go` 内不得再用常量 t.Logf 打印契约 token（负例：注入常量必须 >0）。
  local hardcoded
  hardcoded="$(grep -rEc 't\.Logf\("(ROLE_ASSIGN_WITHOUT_MIRROR|MIRROR_SOURCE_DERIVE_ONLY|WRITE_SIDE_SECOND_ASSIGNMENT)=' \
      backend/handlers/*_test.go 2>/dev/null | awk -F: '{s+=$2} END {print s+0}')"
  local inject_hits
  inject_hits="$(printf 'package handlers\n\nfunc syntheticToken() { t.Logf("ROLE_ASSIGN_WITHOUT_MIRROR=0") }\n' \
      > "$WORK/zz_token_negative_2647_test.go"; grep -E 't\.Logf\("ROLE_ASSIGN_WITHOUT_MIRROR=' \
      "$WORK/zz_token_negative_2647_test.go" | wc -l | tr -d ' ')"
  {
    echo "TOKEN_SOURCE_ENUM=$enum"
    echo "TOKEN_ROLE_SOURCE_ENUM=$role_enum"
    echo "TOKEN_SOURCE_UNREGISTERED=$unreg"
    echo "HARDCODED_TOKEN_HITS=$hardcoded"
    echo "HARDCODED_TOKEN_NEGATIVE=$inject_hits"
    echo "PROVENANCE_FILE=$provfile"
  } >> "$artifact"
  [ "$role_enum" = "8" ] || { echo "ASSERT_FAIL: TOKEN_ROLE_SOURCE_ENUM=$role_enum" >> "$artifact"; rc=1; }
  [ "$hardcoded" = "0" ] || { echo "ASSERT_FAIL: HARDCODED_TOKEN_HITS=$hardcoded" >> "$artifact"; rc=1; }
  [ "$inject_hits" -ge 1 ] || { echo "ASSERT_FAIL: HARDCODED_TOKEN_NEGATIVE=0" >> "$artifact"; rc=1; }
  return "$rc"
}

ROW="${1:-}"
case "$ROW" in
  all)
    FAIL=0
    for r in r2 r7 r8 r9 r10 r11 r12; do
      if "row_$r" > /dev/null 2>&1; then
        echo "$r: PASS"
      else
        echo "$r: FAIL"
        FAIL=1
      fi
    done
    exit "$FAIL"
    ;;
  _gate)
    # 内部：单树门禁（R2/R10/R12/注入自检共用同一判定）。
    gate_run "${2:?root}" "${3:-$HANDLERS_TREE}" "${4:-}"
    exit $?
    ;;
  r2|r7|r8|r9|r10|r11|r12) ;;
  *)
    echo "usage: $0 <r2|r7|r8|r9|r10|r11|r12|all|_gate <root> [tree] [artifact]>" >&2
    exit 2
    ;;
esac

rc=0
"row_$ROW" || rc=$?
if [ "$rc" = "0" ]; then echo "$ROW: PASS"; else echo "$ROW: FAIL"; fi
exit "$rc"

#!/usr/bin/env bash
# scan-bind-code.sh — 「bindmsg 出口业务码 + 手写绑定分支」防漂移闸（#2769 / #2877 S1）。
#
# 背景：同一类「请求体绑定失败」曾同时回 40000 / 40001 / 40002（33 处无业务规律）。
# #2769 收了「bindmsg 出口码必须 40002」的出口侧；本单（#2877 S1）把闸扩面到手写
# `c.ShouldBind*` 分支本身：任何未走 bindmsg 出口、或静默吞掉绑定错误的分支都判红。
#
# 用法：
#   bash scripts/scan-bind-code.sh --report        # 打印指标 + 逐条明细（不判红；缺失基线时自动落盘）
#   bash scripts/scan-bind-code.sh --check         # 判红（红因只允许 §3 列出的几类）
#   bash scripts/scan-bind-code.sh --write-baseline# 重新生成 docs/ops/bind-handwritten-baseline.txt
#                                                  #   首次冻结（尚无基线且 live_handwritten 非空）
#                                                  #   终态快照（基线存在且 live_handwritten 为空）：
#                                                  #   只改 class/code/line，行集合（锚点集）不变
#   bash scripts/scan-bind-code.sh --write-baseline --rebuild-anchors
#                                                  # 显式重建锚点集（仅在有漂移时生效：基线锚点消失
#                                                  # / 新锚点未登记）。不传该参数 → 不写盘
#                                                  # （BASELINE_WRITTEN=0），漂移保持可见（--check 判红）
#   bash scripts/scan-bind-code.sh --self-test     # 11 夹具自检（红绿 + 伪附回归 + 终态/漂移/重建）
#
# 环境变量（夹具/漂移测试用）：
#   BIND_SCAN_ROOT        扫描根（默认仓库根；只扫 <root>/backend/handlers/*.go）
#   BIND_ANCHORS_FILE     bindmsg 出口锚点文件（默认 docs/ops/bind-exit-anchors.txt）
#   BIND_BASELINE_FILE    手写基线文件（默认 docs/ops/bind-handwritten-baseline.txt）
#   BIND_BASELINE_BOOTSTRAP=0  禁止 --report 自动落盘基线（夹具使用）
#
# ── 判定口径（唯一权威；#2877 Rev.2 §3.1–§3.3）─────────────────────────────
# 分支定位（严格 locator，禁止伪附）：
#   1. 内联式   `if <err> := c.ShouldBind...; <cond> { ... }`      → 分支体 = 该 if 块
#   2. 相邻式   `<err> := c.ShouldBind...` + 紧邻 `if <err> != nil { ... }` → 该 if 块
#   3. 丢弃式   `_ = c.ShouldBind...` / 裸调用                      → 无分支 = UNHANDLED
#   4. 反向式   `if <err> := c.ShouldBind...; <err> == nil { ... }` → 无失败响应 = UNHANDLED
#   5. 其它形态（helper 抽走 / 赋值与判断之间插入其它语句 / 条件不闭合）→ UNRESOLVED（exit 2）
#   硬约束：定位失败时**禁止**把后续任意 `if err != nil { ... }` 当成本站点的分支。
#
# 分类：
#   COMPLIANT_BINDMSG   走 bindmsg.Message(Scoped)，code=40002，条件为纯 err != nil
#   VIOLATION_EXIT      走 bindmsg 但 code != 40002
#   VIOLATION_PURE      未走 bindmsg，条件为纯 err != nil，分支有响应
#   VIOLATION_MIXED     条件同时含 err != nil 与业务字段判断（必须拆两支）
#   VIOLATION_UNHANDLED 绑定错误被丢弃 / 只在成功时读取 / 失败后不响应
#   UNRESOLVED          分支体无法定位或条件不闭合（exit 2，不得当 0）
#   VIOLATION = HANDWRITTEN_VIOLATION = MIXED + PURE + UNHANDLED（手写未迁移站点数，单一含义）
#
# ── 工具盲区（本闸已知边界，改动前先读）─────────────────────────────────────
#   1. 伪附：丢弃式调用后紧跟的 `if err := db...; err != nil { code 40400 }` 不是绑定
#      分支，禁止归属（#2877 实测：原基线的 40400/40404 条目全是伪附）。
#   2. 绑定被抽到 helper（`bindOrFail(c,&req)`）时 `err` 分支不在 handler 本体 →
#      该锚点从基线消失 → BASELINE_MISS 判红；不猜、不自动迁移锚点。
#   3. 闸只看「是否走 bindmsg + 码是否 40002」；文案语义（字段称呼、scoped 同名异义）
#      不在本闸范围，Message 与 MessageScoped 都算合规。
#   4. 只扫 `backend/handlers`（BIND_SCAN_ROOT 可覆盖）；backend/internal 与
#      backend/services 不在本闸范围。
#   5. 多行 condition：mixed 判定基于 `{` 之前的**完整条件文本**（含换行），不得只看首行。
#
# 输出（机器可判定；指标块在前，SCAN_EXIT 在最后）：
#   TOTAL_BIND_SITES= BIND_SITES= CODE_40002= CODE_OTHER= VIOLATION_EXIT= KNOWN_VIOLATION=
#   HANDWRITTEN_BIND_SITES= HANDWRITTEN_OK= HANDWRITTEN_MIXED= HANDWRITTEN_PURE=
#   HANDWRITTEN_UNHANDLED= HANDWRITTEN_ALLOWLISTED= HANDWRITTEN_VIOLATION= VIOLATION=
#   UNRESOLVED= ANCHOR_COVERED= ANCHOR_MISS= ANCHOR_NEW= BASELINE_MISS= BASELINE_DIFF=
#   HANDWRITTEN_NEW= ALLOWLIST_UNKNOWN= SCAN_EXIT=0|1|2
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

SCAN_ROOT="${BIND_SCAN_ROOT:-$ROOT}"
ANCHORS_FILE="${BIND_ANCHORS_FILE:-$ROOT/docs/ops/bind-exit-anchors.txt}"
BASELINE_FILE="${BIND_BASELINE_FILE:-$ROOT/docs/ops/bind-handwritten-baseline.txt}"
BASELINE_BOOTSTRAP="${BIND_BASELINE_BOOTSTRAP:-1}"

# 业务分支豁免表：S1 冻结为空集（D2）。非空条目必须是基线锚点，否则 ALLOWLIST_UNKNOWN 判红；
# 新增任意条目须 Architect 另立合同变更。
BUSINESS_BRANCH_ALLOWLIST=()

MODE=""
REBUILD_ANCHORS=0
for arg in "$@"; do
  case "$arg" in
    --check|--report|--self-test|--write-baseline)
      if [ -n "$MODE" ] && [ "$MODE" != "$arg" ]; then
        echo "usage: $0 [--check|--report|--self-test|--write-baseline] [--rebuild-anchors]" >&2
        exit 2
      fi
      MODE="$arg"
      ;;
    --rebuild-anchors) REBUILD_ANCHORS=1 ;;
    -h|--help) sed -n '2,68p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *)
      echo "usage: $0 [--check|--report|--self-test|--write-baseline] [--rebuild-anchors]" >&2
      exit 2
      ;;
  esac
done
[ -n "$MODE" ] || MODE="--check"
if [ "$REBUILD_ANCHORS" = "1" ] && [ "$MODE" != "--write-baseline" ]; then
  echo "ERROR: --rebuild-anchors 只能与 --write-baseline 组合使用（不改变 --check/--report 的判红口径）" >&2
  exit 2
fi

scan() { # <mode: report|check> [bootstrap]
  local mode="$1" bootstrap="${2:-0}"
  BIND_SCAN_ROOT="$SCAN_ROOT" \
  BIND_ANCHORS_FILE="$ANCHORS_FILE" \
  BIND_BASELINE_FILE="$BASELINE_FILE" \
  BIND_MODE="$mode" \
  BIND_BASELINE_BOOTSTRAP="$bootstrap" \
  BIND_REBUILD_ANCHORS="$REBUILD_ANCHORS" \
  BIND_ALLOWLIST="$(IFS=,; echo "${BUSINESS_BRANCH_ALLOWLIST[*]:-}")" \
  BIND_BASELINE_REL="${BASELINE_FILE#"$ROOT"/}" \
  BIND_ANCHORS_REL="${ANCHORS_FILE#"$ROOT"/}" \
    python3 - <<'PY'
import os, pathlib, re, sys
from collections import Counter, OrderedDict

root = pathlib.Path(os.environ['BIND_SCAN_ROOT'])
mode = os.environ['BIND_MODE']
anchors_file = pathlib.Path(os.environ['BIND_ANCHORS_FILE'])
baseline_file = pathlib.Path(os.environ['BIND_BASELINE_FILE'])
bootstrap = os.environ.get('BIND_BASELINE_BOOTSTRAP', '0') == '1'
rebuild_anchors = os.environ.get('BIND_REBUILD_ANCHORS', '0') == '1'
baseline_rel = os.environ.get('BIND_BASELINE_REL') or str(baseline_file)
anchors_rel = os.environ.get('BIND_ANCHORS_REL') or str(anchors_file)
allowlist = set(x for x in os.environ.get('BIND_ALLOWLIST', '').split(',') if x)

KNOWN_EXIT_ANCHOR = 'instrument_batch_import.go:ExecuteBatchImport'
KNOWN_EXIT_TOKEN = 'INSTRUMENT_BATCH_IMPORT_445'

handlers_dir = root / 'backend' / 'handlers'
if not handlers_dir.is_dir():
    print(f'TOTAL_BIND_SITES=0')
    print(f'UNRESOLVED=1')
    print(f'UNRESOLVED: <scan-root>:{handlers_dir} reason=missing-handlers-dir')
    print('SCAN_EXIT=2')
    sys.exit(2)

CALL_RE = re.compile(r'\bc\.ShouldBind(?:JSON|Query|Uri|Header|TOML|YAML|XML|Form|FormPost|FormMultipart|ProtoBuf)?\(')
FUNC_RE = re.compile(r'^func\s+(?:\([^)]*\)\s*)?(\w+)\s*\(', re.M)
CODE_RE = re.compile(r'"code"\s*:\s*(\d+)')
RESP_RE = re.compile(r'\bc\.(?:JSON|Abort|AbortWithStatus|AbortWithStatusJSON|String|Data|Status|Redirect|HTML|File|Stream)\s*\(')
BUSINESS_RE = re.compile(r'\breq\.|\bbody\.|\bpayload\.|\bupdate\.|\blen\(|\bstrings\.')


def find_close_paren(text, open_idx):
    depth, i, n = 0, open_idx, len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    break
                i += 1
        elif ch == '`':
            i += 1
            while i < n and text[i] != '`':
                i += 1
        elif ch == '(':
            depth += 1
        elif ch == ')':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def find_header_brace(text, start):
    depth, i, n = 0, start, len(text)
    while i < n:
        ch = text[i]
        if ch == '/' and i + 1 < n and text[i + 1] == '/':
            j = text.find('\n', i)
            i = n if j < 0 else j
            continue
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    break
                i += 1
        elif ch == '`':
            i += 1
            while i < n and text[i] != '`':
                i += 1
        elif ch in '([{':
            if ch == '{' and depth == 0:
                return i
            depth += 1
        elif ch in ')]}':
            depth -= 1
        i += 1
    return -1


def find_block_end(text, brace_idx):
    depth, i, n = 0, brace_idx, len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            i += 1
            while i < n:
                if text[i] == '\\':
                    i += 2
                    continue
                if text[i] == '"':
                    break
                i += 1
        elif ch == '`':
            i += 1
            while i < n and text[i] != '`':
                i += 1
        elif ch == '{':
            depth += 1
        elif ch == '}':
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def func_at(text, pos):
    name = None
    for m in FUNC_RE.finditer(text, 0, pos):
        name = m.group(1)
    return name


def body_facts(body):
    has_bind = 'bindmsg.Message' in body
    m = CODE_RE.search(body)
    code = m.group(1) if m else None
    has_resp = bool(RESP_RE.search(body))
    return has_bind, code, has_resp


def classify_pure(var, cond, body):
    has_bind, code, has_resp = body_facts(body)
    if cond == f'{var} == nil':
        return 'VIOLATION_UNHANDLED', 'reverse-form', code
    if cond == f'{var} != nil':
        if has_bind:
            return ('COMPLIANT_BINDMSG', '', code) if code == '40002' else ('VIOLATION_EXIT', '', code)
        if not has_resp:
            return 'VIOLATION_UNHANDLED', 'no-response', code
        return 'VIOLATION_PURE', '', code
    if f'{var} != nil' in cond:
        if BUSINESS_RE.search(cond):
            return 'VIOLATION_MIXED', 'mixed-condition', code
        if has_bind and code == '40002':
            return 'COMPLIANT_BINDMSG', '', code
        if not has_resp:
            return 'VIOLATION_UNHANDLED', 'no-response', code
        return 'VIOLATION_PURE', 'non-canonical-cond', code
    return 'UNRESOLVED', 'unparsable-condition', code


sites = []
for path in sorted(handlers_dir.glob('*.go')):
    if path.name.endswith('_test.go'):
        continue
    text = path.read_text()
    base = path.name
    for m in CALL_RE.finditer(text):
        pos = m.start()
        call_open = text.index('(', pos)
        call_close = find_close_paren(text, call_open)
        line_start = text.rfind('\n', 0, pos) + 1
        before = text[line_start:pos]
        lineno = text[:pos].count('\n') + 1
        fn = func_at(text, pos) or '<unknown>'
        anchor = f'{base}:{fn}'
        inline = re.match(r'^\s*if\s+(\w+)\s*:=\s*$', before)
        assign = re.match(r'^\s*(\w+)\s*:=\s*$', before)
        if inline:
            var = inline.group(1)
            semi = text.find(';', call_close)
            if semi < 0:
                sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='no-semicolon'))
                continue
            brace = find_header_brace(text, semi + 1)
            if brace < 0:
                sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='no-header-brace'))
                continue
            cond = ' '.join(text[semi + 1:brace].split())
            end = find_block_end(text, brace)
            if end < 0:
                sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='unclosed-block'))
                continue
            body = text[brace + 1:end]
            cls, detail, code = classify_pure(var, cond, body)
            sites.append(dict(anchor=anchor, line=lineno, cls=cls, code=code, detail=detail or cond[:80]))
            continue
        if re.match(r'^\s*_\s*=\s*$', before):
            sites.append(dict(anchor=anchor, line=lineno, cls='VIOLATION_UNHANDLED', code=None, detail='discard-call'))
            continue
        if before.strip() == '':
            sites.append(dict(anchor=anchor, line=lineno, cls='VIOLATION_UNHANDLED', code=None, detail='bare-call'))
            continue
        if assign:
            var = assign.group(1)
            rest = text[call_close + 1:]
            m2 = re.match(r'\s*(?://[^\n]*\n\s*)*if\s+' + re.escape(var) + r'\s*(!=\s*nil|==\s*nil)\s*\{', rest)
            if m2:
                brace = call_close + 1 + m2.end() - 1
                end = find_block_end(text, brace)
                if end < 0:
                    sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='unclosed-block-adjacent'))
                    continue
                body = text[brace + 1:end]
                op = '== nil' if m2.group(1).startswith('==') else '!= nil'
                cls, detail, code = classify_pure(var, f'{var} {op}', body)
                sites.append(dict(anchor=anchor, line=lineno, cls=cls, code=code, detail='adjacent:' + (detail or '')))
                continue
            sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='adjacent-if-missing'))
            continue
        sites.append(dict(anchor=anchor, line=lineno, cls='UNRESOLVED', code=None, detail='unrecognised-call-form'))

# ── 存活检查：锚点唯一（否则锚点断言不可判定）──────────────────────────────
anchor_counts = Counter(s['anchor'] for s in sites)
dups = sorted(a for a, n in anchor_counts.items() if n > 1)

counts = Counter(s['cls'] for s in sites)
bind_sites = counts['COMPLIANT_BINDMSG'] + counts['VIOLATION_EXIT']
unresolved = counts['UNRESOLVED']
exit_violations = sorted(s['anchor'] for s in sites if s['cls'] == 'VIOLATION_EXIT')

# ── 锚点文件（bindmsg 出口）────────────────────────────────────────────────
def read_data_rows(path):
    if not path.exists():
        return []
    rows = []
    for line in path.read_text().splitlines():
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        rows.append(line.rstrip('\n'))
    return rows

anchor_rows = read_data_rows(anchors_file)
anchor_expected = OrderedDict()
for row in anchor_rows:
    parts = row.split()
    anchor_expected[parts[0]] = parts[1] if len(parts) > 1 else '40002'
anchor_missing = [a for a in anchor_expected if a not in anchor_counts]
anchor_covered = len(anchor_expected) - len(anchor_missing)
# ANCHOR_NEW 只报告（S2–S5 迁移会自然新增 bindmsg 出口），不参与判红。
# 口径：只对 bindmsg 出口站点取「文件内没有的锚点」，手写站点不计。
anchor_new = sorted(
    s['anchor'] for s in sites
    if s['cls'] in ('COMPLIANT_BINDMSG', 'VIOLATION_EXIT') and s['anchor'] not in anchor_expected
)

# ── 基线（手写站点）───────────────────────────────────────────────────────
baseline_rows = read_data_rows(baseline_file)
live_handwritten = [
    s for s in sites
    if s['cls'] in ('VIOLATION_MIXED', 'VIOLATION_PURE', 'VIOLATION_UNHANDLED')
]
if baseline_rows:
    baseline_order = [row.split('\t')[0] for row in baseline_rows]
    baseline_meta = {}
    for row in baseline_rows:
        parts = row.split('\t')
        baseline_meta[parts[0]] = parts[1] if len(parts) > 1 else ''
    by_anchor = {s['anchor']: s for s in sites}
    baseline_missing = [a for a in baseline_order if a not in by_anchor]
    hw_ok = hw_allow = hw_mixed = hw_pure = hw_unhandled = 0
    diff_rows = []
    for a in baseline_order:
        s = by_anchor.get(a)
        if s is None:
            continue
        cls = s['cls']
        if cls == 'COMPLIANT_BINDMSG':
            hw_ok += 1
        elif cls == 'VIOLATION_MIXED':
            hw_mixed += 1
        elif cls == 'VIOLATION_PURE':
            hw_pure += 1
        elif cls == 'VIOLATION_UNHANDLED':
            hw_unhandled += 1
        if cls != baseline_meta.get(a):
            diff_rows.append((a, baseline_meta.get(a), cls))
    hw_bind_sites = len(baseline_rows)
    handwritten_new = sorted(
        s['anchor'] for s in live_handwritten if s['anchor'] not in baseline_meta
    )
    allowlist_unknown = sorted(a for a in allowlist if a not in baseline_meta)
    hw_allow = sum(1 for a in baseline_order if a in allowlist)
else:
    baseline_missing = []
    diff_rows = []
    hw_bind_sites = len(live_handwritten)
    hw_ok = 0
    hw_allow = 0
    hw_mixed = counts['VIOLATION_MIXED']
    hw_pure = counts['VIOLATION_PURE']
    hw_unhandled = counts['VIOLATION_UNHANDLED']
    handwritten_new = []
    allowlist_unknown = sorted(allowlist)

hw_violation = hw_mixed + hw_pure + hw_unhandled
violation = hw_violation

# ── 恒等式自检（违反 → exit 2，不得静默）───────────────────────────────────
identity_errors = []
if dups:
    identity_errors.append('anchor-not-unique:' + ','.join(dups[:5]))
if violation != hw_violation:
    identity_errors.append('violation-alias-mismatch')
if not baseline_missing:
    # 无漂移时恒等式必须成立（§3.3）。
    if hw_ok + hw_allow + hw_mixed + hw_pure + hw_unhandled != hw_bind_sites:
        identity_errors.append('handwritten-partition-mismatch')
    if hw_ok + hw_allow + violation != hw_bind_sites:
        identity_errors.append('handwritten-identity-mismatch')
    if baseline_rows and hw_bind_sites != len(baseline_rows):
        identity_errors.append('baseline-row-count-mismatch')
else:
    # 有漂移时（BASELINE_MISS 判红，exit 1）：缺失锚点不得被重复归入其它分类，
    # 否则说明基线行集合本身被并发改写 → 才是解析/不变量错误（exit 2）。
    if hw_ok + hw_allow + hw_mixed + hw_pure + hw_unhandled + len(baseline_missing) != hw_bind_sites:
        identity_errors.append('handwritten-partition-mismatch-with-drift')
if anchor_expected and anchor_covered != len(anchor_expected):
    # 锚点缺失是红（ANCHOR_MISS），不是解析失败；只在 covered > total 时才是不变量错误。
    if anchor_covered > len(anchor_expected):
        identity_errors.append('anchor-coverage-overflow')

# ── 基线落盘（--write-baseline：首次冻结 / 终态快照 / 显式重建）──────────────
# 三种写盘模式（其余情形一律不写，BASELINE_WRITTEN=0）：
#   freeze   尚无基线且 live_handwritten 非空 —— 既有行为不变（--report 也允许自动落盘）
#   terminal 基线存在且 live_handwritten 为空、无锚点漂移 —— 只按 baseline_order 重写
#            class/code/line，行集合与顺序不变（#3037：终态再生成能力）
#   rebuild  显式 --rebuild-anchors 且有漂移 —— 行集合 = live_handwritten（排序同 freeze）
# 漂移（baseline_missing / handwritten_new）在未传 --rebuild-anchors 时绝不写盘，
# 由 --check 继续判红（禁止默认吸收锚点漂移）。
baseline_written = 0
baseline_rebuilt = 0
write_kind = ''
if mode != 'check' and bootstrap:
    if not baseline_rows and live_handwritten:
        write_kind = 'freeze'
    elif mode == 'write' and baseline_rows and not live_handwritten and not baseline_missing:
        write_kind = 'terminal'
    elif mode == 'write' and rebuild_anchors and (baseline_missing or handwritten_new):
        write_kind = 'rebuild'

write_rows = []
if write_kind == 'freeze':
    write_rows = sorted(live_handwritten, key=lambda s: (s['anchor'].split(':')[0], s['line']))
elif write_kind == 'terminal':
    write_rows = [by_anchor[a] for a in baseline_order if a in by_anchor]
elif write_kind == 'rebuild':
    write_rows = sorted(live_handwritten, key=lambda s: (s['anchor'].split(':')[0], s['line']))
    baseline_rebuilt = 1

if write_kind:
    # 头注数字一律由本次写入派生（禁止写死绝对值；#2951 的 88/87 漂移由此根治）。
    hdr_sites = len(write_rows)
    hdr_ok = sum(1 for s in write_rows if s['cls'] == 'COMPLIANT_BINDMSG')
    hdr_allow = sum(1 for s in write_rows if s['anchor'] in allowlist)
    lines = [
        '# bind-handwritten-baseline.txt — 手写绑定分支冻结基线（#2877 S1 / Rev.2）',
        '#',
        f'# 冻结基线（#2877 S1）；本次写入 HANDWRITTEN_BIND_SITES={hdr_sites} / HANDWRITTEN_OK={hdr_ok} / '
        f'HANDWRITTEN_ALLOWLISTED={hdr_allow}；',
        '# S2–S5 只允许把 class 迁移为 COMPLIANT_BINDMSG（并同步 code/line 参考列），禁止改行集合（锚点集）。',
        '#',
        '# 格式：<file:func>\t<class>\tcode=<n>\tline=<n>',
        '#   file  相对 backend/handlers 的文件名；func 为最近的前置 func 声明名',
        '#   class §3.2 分类（VIOLATION_MIXED/PURE/UNHANDLED；S2–S5 迁为 COMPLIANT_BINDMSG）',
        '#   code  该分支内的响应码，code=0 表示分支内无响应码（静默吞错）',
        '#   line  生成时行号，仅作参考，不参与断言',
        '#',
        '# 工具盲区（改闸门前必读）：',
        '#   1. 丢弃式调用（_ = c.ShouldBindJSON）后紧跟的 db 错误分支不是绑定分支（伪附）。',
        '#   2. 绑定抽到 helper 后 err 分支不在 handler 本体 → 锚点消失 → BASELINE_MISS 判红。',
        '#   3. 只看「是否走 bindmsg + 码是否 40002」，文案语义不在本闸范围。',
        '#   4. 只扫 backend/handlers（BIND_SCAN_ROOT 可覆盖）。',
        '#   5. 多行 condition 按 `{` 之前的完整条件文本判定 mixed。',
    ]
    for s in write_rows:
        lines.append(f"{s['anchor']}\t{s['cls']}\tcode={s['code'] or 0}\tline={s['line']}")
    baseline_file.parent.mkdir(parents=True, exist_ok=True)
    baseline_file.write_text('\n'.join(lines) + '\n')
    baseline_written = 1

# ── 判红 ─────────────────────────────────────────────────────────────────
red_classes = []
if violation > 0:
    red_classes.append('VIOLATION')
if counts['VIOLATION_EXIT'] > 0:
    red_classes.append('VIOLATION_EXIT')
if unresolved > 0:
    red_classes.append('UNRESOLVED')
if anchor_missing:
    red_classes.append('ANCHOR_MISS')
if baseline_missing:
    red_classes.append('BASELINE_MISS')
if handwritten_new:
    red_classes.append('HANDWRITTEN_NEW')
if allowlist_unknown:
    red_classes.append('ALLOWLIST_UNKNOWN')

if unresolved > 0 or identity_errors:
    exit_code = 2
elif red_classes:
    exit_code = 1
else:
    exit_code = 0

known_violation = KNOWN_EXIT_TOKEN if exit_violations == [KNOWN_EXIT_ANCHOR] else 'none'

print(f'TOTAL_BIND_SITES={len(sites)}')
print(f'BIND_SITES={bind_sites}')
print(f'CODE_40002={counts["COMPLIANT_BINDMSG"]}')
print(f'CODE_OTHER={counts["VIOLATION_EXIT"]}')
print(f'VIOLATION_EXIT={counts["VIOLATION_EXIT"]}')
print(f'KNOWN_VIOLATION={known_violation}')
print(f'HANDWRITTEN_BIND_SITES={hw_bind_sites}')
print(f'HANDWRITTEN_OK={hw_ok}')
print(f'HANDWRITTEN_MIXED={hw_mixed}')
print(f'HANDWRITTEN_PURE={hw_pure}')
print(f'HANDWRITTEN_UNHANDLED={hw_unhandled}')
print(f'HANDWRITTEN_ALLOWLISTED={hw_allow}')
print(f'HANDWRITTEN_VIOLATION={hw_violation}')
print(f'VIOLATION={violation}')
print(f'UNRESOLVED={unresolved}')
print(f'ANCHOR_COVERED={anchor_covered}')
print(f'ANCHOR_MISS={len(anchor_missing)}')
print(f'ANCHOR_NEW={len(anchor_new)}')
print(f'BASELINE_MISS={len(baseline_missing)}')
print(f'BASELINE_DIFF={len(diff_rows)}')
print(f'HANDWRITTEN_NEW={len(handwritten_new)}')
print(f'ALLOWLIST_UNKNOWN={len(allowlist_unknown)}')
print(f'BASELINE_WRITTEN={baseline_written}')
print(f'BASELINE_REBUILT={baseline_rebuilt}')
for err in identity_errors:
    print(f'IDENTITY_ERROR={err}')

for s in sites:
    if s['cls'] == 'COMPLIANT_BINDMSG':
        print(f"OK: {s['anchor']} line={s['line']} code={s['code']}")
    elif s['cls'] == 'UNRESOLVED':
        print(f"UNRESOLVED: {s['anchor']} line={s['line']} reason={s['detail']}")
    else:
        print(f"VIOLATION: {s['anchor']} line={s['line']} class={s['cls']} code={s['code']} {s['detail']}")
for a in anchor_missing:
    print(f'ANCHOR_MISS: {a}')
for a in baseline_missing:
    print(f'BASELINE_MISS: {a}')
for a in handwritten_new:
    print(f'HANDWRITTEN_NEW: {a}')
for a in allowlist_unknown:
    print(f'ALLOWLIST_UNKNOWN: {a}')
for a, old, new in diff_rows:
    print(f'BASELINE_DIFF: {a} baseline={old} current={new}')
if red_classes:
    print('RED: ' + ','.join(red_classes))
if write_kind == 'rebuild' and not write_rows:
    print('WARN:REBUILD_EMPTY')
if baseline_rows:
    print(f'BASELINE_SOURCE={baseline_rel}')
if anchor_rows:
    print(f'ANCHOR_SOURCE={anchors_rel}')
print(f'SCAN_EXIT={exit_code}')
sys.exit(exit_code)
PY
}

if [ "$MODE" = "--write-baseline" ]; then
  BIND_BASELINE_BOOTSTRAP=1 scan write 1
  exit $?
fi

if [ "$MODE" = "--report" ]; then
  scan report "$BASELINE_BOOTSTRAP" || true
  exit 0
fi

if [ "$MODE" = "--self-test" ]; then
  mkdir -p "$ROOT/tmp"
  fixture="$(mktemp -d "$ROOT/tmp/bind-selftest.XXXXXX")"
  trap 'rm -rf "$fixture"' EXIT

  mkdir -p "$fixture"/{pure,clean,mixed,discard,reversed,falseattach,exitcode,allclean,terminal,drift,rebuild}/backend/handlers

  # ① 纯手写 40001 + err.Error()（必须判 VIOLATION_PURE）
  cat > "$fixture/pure/backend/handlers/sample.go" <<'GO'
package handlers

func PureHandwritten(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": err.Error()})
		return
	}
}
GO
  # ② bindmsg + 40002（干净出口，单独检出能力）
  cat > "$fixture/clean/backend/handlers/sample.go" <<'GO'
package handlers

func CleanBindmsg(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
}
GO
  # ③ mixed 未拆（err != nil || 业务判断）
  cat > "$fixture/mixed/backend/handlers/sample.go" <<'GO'
package handlers

func MixedUnsplitted(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil || req.Name == "" {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": "name required"})
		return
	}
}
GO
  # ④ `_ =` 丢弃式
  cat > "$fixture/discard/backend/handlers/sample.go" <<'GO'
package handlers

func DiscardedBind(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	_ = c.ShouldBindJSON(&req)
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": req.Name})
}
GO
  # ⑤ err == nil 才读（反向式）
  cat > "$fixture/reversed/backend/handlers/sample.go" <<'GO'
package handlers

func ReversedBind(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err == nil {
		c.JSON(http.StatusOK, gin.H{"code": 20000, "message": req.Name})
	}
}
GO
  # ⑥ 丢弃式调用 + 后续 db 40400 分支（伪附回归：不得判 PURE）
  cat > "$fixture/falseattach/backend/handlers/sample.go" <<'GO'
package handlers

func FalseAttach(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	_ = c.ShouldBindJSON(&req)
	var row models.Instrument
	if err := db.Where("id = ?", c.Param("id")).First(&row).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"code": 40400, "message": "not found"})
		return
	}
}
GO
  # ⑦ bindmsg + 40001（既有假出口）
  cat > "$fixture/exitcode/backend/handlers/sample.go" <<'GO'
package handlers

func WrongExitCode(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": bindmsg.Message(err)})
		return
	}
}
GO
  # ⑧ 全干净（无任何绑定站点）
  cat > "$fixture/allclean/backend/handlers/sample.go" <<'GO'
package handlers

func NoBinding(c *gin.Context) {
	c.JSON(http.StatusOK, gin.H{"code": 20000, "message": "ok"})
}
GO

  # ⑨ 终态重写（#3037）：clean handler + 旧基线行（class=VIOLATION_PURE）
  #    --write-baseline 必须仍落盘（BASELINE_WRITTEN=1），只把 class/code/line 改成实测值
  cat > "$fixture/terminal/backend/handlers/sample.go" <<'GO'
package handlers

func TerminalBind(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40002, "message": bindmsg.Message(err)})
		return
	}
}
GO
  printf '# fixture baseline\nsample.go:TerminalBind\tVIOLATION_PURE\tcode=40001\tline=1\n' \
    > "$fixture/terminal/baseline.txt"

  # ⑩ 锚点漂移：基线含一个已消失锚点 + 一个未登记的新手写站点
  cat > "$fixture/drift/backend/handlers/sample.go" <<'GO'
package handlers

func DriftBind(c *gin.Context) {
	var req struct{ Name string `json:"name"` }
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"code": 40001, "message": err.Error()})
		return
	}
}
GO
  printf '# fixture baseline\nsample.go:GoneHandler\tVIOLATION_PURE\tcode=40001\tline=1\n' \
    > "$fixture/drift/baseline.txt"

  # ⑪ 显式重建：同一 drift 夹具的副本，--rebuild-anchors 才允许重建锚点集
  cp "$fixture/drift/backend/handlers/sample.go" "$fixture/rebuild/backend/handlers/sample.go"
  cp "$fixture/drift/baseline.txt" "$fixture/rebuild/baseline.txt"

  run_fixture() { # <dir>
    BIND_SCAN_ROOT="$fixture/$1" \
    BIND_ANCHORS_FILE="$fixture/no-anchors.txt" \
    BIND_BASELINE_FILE="$fixture/no-baseline.txt" \
    BIND_BASELINE_BOOTSTRAP=0 \
      bash "${BASH_SOURCE[0]}" --report 2>&1
  }
  run_fixture_check() { # <dir> — 返回退出码，输出丢弃
    local rc=0
    BIND_SCAN_ROOT="$fixture/$1" \
    BIND_ANCHORS_FILE="$fixture/no-anchors.txt" \
    BIND_BASELINE_FILE="$fixture/$1/baseline.txt" \
    BIND_BASELINE_BOOTSTRAP=0 \
      bash "${BASH_SOURCE[0]}" --check >/dev/null 2>&1 || rc=$?
    return "$rc"
  }
  run_fixture_write() { # <dir> [0|1 rebuild-anchors]
    BIND_SCAN_ROOT="$fixture/$1" \
    BIND_ANCHORS_FILE="$fixture/no-anchors.txt" \
    BIND_BASELINE_FILE="$fixture/$1/baseline.txt" \
    BIND_BASELINE_BOOTSTRAP=1 \
      bash "${BASH_SOURCE[0]}" --write-baseline ${2:+--rebuild-anchors} 2>&1 || true
  }
  metric() { printf '%s\n' "$1" | sed -n "s/^$2=//p" | head -1; }

  pure_out="$(run_fixture pure)"
  clean_out="$(run_fixture clean)"
  mixed_out="$(run_fixture mixed)"
  discard_out="$(run_fixture discard)"
  reversed_out="$(run_fixture reversed)"
  attach_out="$(run_fixture falseattach)"
  exit_out="$(run_fixture exitcode)"
  allclean_out="$(run_fixture allclean)"
  allclean_rc=0
  BIND_SCAN_ROOT="$fixture/allclean" BIND_ANCHORS_FILE="$fixture/no-anchors.txt" \
  BIND_BASELINE_FILE="$fixture/no-baseline.txt" BIND_BASELINE_BOOTSTRAP=0 \
    bash "${BASH_SOURCE[0]}" --check >/dev/null 2>&1 || allclean_rc=$?
  clean_rc=0
  BIND_SCAN_ROOT="$fixture/clean" BIND_ANCHORS_FILE="$fixture/no-anchors.txt" \
  BIND_BASELINE_FILE="$fixture/no-baseline.txt" BIND_BASELINE_BOOTSTRAP=0 \
    bash "${BASH_SOURCE[0]}" --check >/dev/null 2>&1 || clean_rc=$?

  detected=0
  [ "$(metric "$pure_out" HANDWRITTEN_PURE)" = "1" ] && detected=1
  handed_red=0
  [ "$(metric "$pure_out" HANDWRITTEN_PURE)" = "1" ] && handed_red=1
  mixed_red=0
  [ "$(metric "$mixed_out" HANDWRITTEN_MIXED)" = "1" ] && mixed_red=1
  unhandled_red=0
  [ "$(metric "$discard_out" HANDWRITTEN_UNHANDLED)" = "1" ] && unhandled_red=$((unhandled_red + 1))
  [ "$(metric "$reversed_out" HANDWRITTEN_UNHANDLED)" = "1" ] && unhandled_red=$((unhandled_red + 1))
  false_attach=0
  [ "$(metric "$attach_out" HANDWRITTEN_PURE)" = "0" ] || false_attach=$((false_attach + 1))
  [ "$(metric "$attach_out" HANDWRITTEN_UNHANDLED)" = "1" ] || false_attach=$((false_attach + 1))
  exit_ok=0
  [ "$(metric "$exit_out" VIOLATION_EXIT)" = "1" ] && exit_ok=1
  clean_ok=0
  [ "$(metric "$clean_out" VIOLATION)" = "0" ] && [ "$(metric "$clean_out" BIND_SITES)" = "1" ] && clean_ok=1

  # ⑨ 终态重写：BASELINE_WRITTEN=1 且写入行 class 迁移为实测 class
  terminal_out="$(run_fixture_write terminal)"
  terminal_write=0
  if [ "$(metric "$terminal_out" BASELINE_WRITTEN)" = "1" ]; then
    terminal_rows="$(awk -F'\t' '!/^#/ && NF {print $1"|"$2}' "$fixture/terminal/baseline.txt" 2>/dev/null | sort | paste -sd'|' -)"
    [ "$terminal_rows" = "sample.go:TerminalBind|COMPLIANT_BINDMSG" ] && terminal_write=1
  fi
  terminal_check_rc=0
  run_fixture_check terminal || terminal_check_rc=$?
  # ⑩ 漂移默认不写盘（BASELINE_WRITTEN=0）且 --check 仍判红
  drift_out="$(run_fixture_write drift)"
  drift_no_write=0
  [ "$(metric "$drift_out" BASELINE_WRITTEN)" = "0" ] && drift_no_write=1
  drift_rc=0
  run_fixture_check drift || drift_rc=$?
  drift_red=0
  [ "$drift_rc" = "1" ] && drift_red=1
  # ⑪ 显式 --rebuild-anchors：BASELINE_REBUILT=1，重建行集合 == 实时手写锚点
  rebuild_out="$(run_fixture_write rebuild 1)"
  rebuild_ok=0
  if [ "$(metric "$rebuild_out" BASELINE_REBUILT)" = "1" ] && \
     [ "$(metric "$rebuild_out" BASELINE_WRITTEN)" = "1" ]; then
    rebuild_rows="$(awk -F'\t' '!/^#/ && NF' "$fixture/rebuild/baseline.txt" 2>/dev/null | cut -f1 | sort | paste -sd'|' -)"
    [ "$rebuild_rows" = "sample.go:DriftBind" ] && rebuild_ok=1
  fi
  # 头注不得写死绝对值：由本次写入派生（BIND_SITES=1 / OK=1），且不含历史硬编码 88
  header_no_hardcode=0
  header_block="$(sed -n '1,6p' "$fixture/terminal/baseline.txt" 2>/dev/null)"
  if printf '%s\n' "$header_block" | grep -q 'HANDWRITTEN_BIND_SITES=1' && \
     printf '%s\n' "$header_block" | grep -q 'HANDWRITTEN_OK=1' && \
     ! printf '%s\n' "$header_block" | grep -q 'HANDWRITTEN_OK=88'; then
    header_no_hardcode=1
  fi
  usage_flag=0
  bash "${BASH_SOURCE[0]}" --help 2>/dev/null | grep -q -- '--rebuild-anchors' && usage_flag=1

  printf 'SELF_TEST_DETECTED=%d\n' "$detected"
  printf 'SELF_TEST_CLEAN=%d\n' "$allclean_rc"
  printf 'SELF_TEST_HANDWRITTEN_RED=%d\n' "$handed_red"
  printf 'SELF_TEST_MIXED_RED=%d\n' "$mixed_red"
  printf 'SELF_TEST_UNHANDLED_RED=%d\n' "$unhandled_red"
  printf 'SELF_TEST_FALSE_ATTACH=%d\n' "$false_attach"
  printf 'SELF_TEST_EXIT_VIOLATION=%d\n' "$exit_ok"
  printf 'SELF_TEST_BINDMSG_OK=%d\n' "$clean_ok"
  printf 'SELF_TEST_CLEAN_FIXTURE_EXIT=%d\n' "$clean_rc"
  printf 'SELF_TEST_TERMINAL_WRITE=%d\n' "$terminal_write"
  printf 'SELF_TEST_TERMINAL_CHECK=%d\n' "$terminal_check_rc"
  printf 'SELF_TEST_DRIFT_NO_WRITE=%d\n' "$drift_no_write"
  printf 'SELF_TEST_DRIFT_RED=%d\n' "$drift_red"
  printf 'SELF_TEST_REBUILD=%d\n' "$rebuild_ok"
  printf 'SELF_TEST_HEADER_NO_HARDCODE=%d\n' "$header_no_hardcode"
  printf 'USAGE_FLAG=%d\n' "$usage_flag"

  status=0
  [ "$detected" = "1" ] || status=1
  [ "$handed_red" = "1" ] || status=1
  [ "$mixed_red" = "1" ] || status=1
  [ "$unhandled_red" = "2" ] || status=1
  [ "$false_attach" = "0" ] || status=1
  [ "$exit_ok" = "1" ] || status=1
  [ "$clean_ok" = "1" ] || status=1
  [ "$allclean_rc" = "0" ] || status=1
  [ "$clean_rc" = "0" ] || status=1
  [ "$terminal_write" = "1" ] || status=1
  [ "$terminal_check_rc" = "0" ] || status=1
  [ "$drift_no_write" = "1" ] || status=1
  [ "$drift_red" = "1" ] || status=1
  [ "$rebuild_ok" = "1" ] || status=1
  [ "$header_no_hardcode" = "1" ] || status=1
  [ "$usage_flag" = "1" ] || status=1
  printf 'SELFTEST_EXIT=%d\n' "$status"
  exit "$status"
fi

scan check 0

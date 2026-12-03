#!/usr/bin/env bash
# =============================================================================
# scripts/check-inline-border-style.sh — weapp 内联边框静默失效守卫（#2837）
#
# 机制（#2834 根因）：React/Taro 的内联 style 只写 `borderWidth` + `borderColor`
# 时，`border-style` 仍是 CSS 初始值 `none` → 边框不渲染。H5 端靠 Tailwind
# preflight 的 `border-style: solid` reset 才「看起来正常」，weapp 的 wxss 没有
# 该 reset（frontend-mobile/postcss.config.mjs 不做 reset），因此边框在真机上
# 静默消失。
#
# 判定（Accepted Plan #2837 / Decision Lock D1、D3）：
#   - 扫描 root（默认 frontend-mobile/src）下的 *.jsx / *.js，或只扫描 --files 列出的文件；
#   - `borderWidth` 取值为正数（>0），且其 ±8 行窗口内没有 `borderStyle`
#     → 违规（打印 `VIOLATION=<file>:<line>`）；
#   - `borderWidth: 0` / '0' 视为重置，不报；
#   - 非数字字面量（变量/表达式）不在本守卫判定范围，单独计数供人工复核。
#
# 退出码：0 = 无违规；1 = 存在违规（已打印清单）；2 = 用法/路径错误。
# 用法：bash scripts/check-inline-border-style.sh [--root <dir>] [--files <f1,f2,...>]
#   --root   递归扫描目录（默认 frontend-mobile/src）
#   --files  只扫描显式列出的文件（逗号分隔）；用于按计划范围复核
# =============================================================================
set -uo pipefail

ROOT=""
FILES=""
usage() {
    echo "usage: $0 [--root <dir>] [--files <f1,f2,...>]" >&2
    exit 2
}

while [ $# -gt 0 ]; do
    case "$1" in
        --root) ROOT="${2:-}"; shift 2 ;;
        --files) FILES="${2:-}"; shift 2 ;;
        --help|-h) sed -n '2,26p' "$0"; exit 0 ;;
        *) usage ;;
    esac
done

REPO="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

if [ -n "$FILES" ]; then
    IFS=',' read -r -a FILE_LIST <<< "$FILES"
    for f in "${FILE_LIST[@]}"; do
        [ -f "$f" ] || { echo "ERROR: file not found: $f" >&2; exit 2; }
    done
    SCAN_ARGS=(files "$REPO" "$FILES")
else
    [ -n "$ROOT" ] || ROOT="$REPO/frontend-mobile/src"
    [ -d "$ROOT" ] || { echo "ERROR: scan root not found: $ROOT" >&2; exit 2; }
    SCAN_ARGS=(root "$REPO" "$ROOT")
fi

python3 - "${SCAN_ARGS[@]}" <<'PY'
import os
import re
import sys

WINDOW = 8
mode = sys.argv[1]
repo = sys.argv[2]

# `borderWidth: <value>`，value 截止到下一个 `,` 或 `}`（同一 style 对象的字段边界）。
DECL = re.compile(r'borderWidth\s*:\s*([^,}]+)')
NUM = re.compile(r'^-?\d+(?:\.\d+)?$')


def collect_files():
    if mode == 'files':
        return [p for p in sys.argv[3].split(',') if p]
    found = []
    for dirpath, dirnames, filenames in os.walk(sys.argv[3]):
        dirnames[:] = sorted(d for d in dirnames if d not in ('node_modules', 'dist', 'dist-weapp', '.git'))
        for name in sorted(filenames):
            if name.endswith(('.jsx', '.js')):
                found.append(os.path.join(dirpath, name))
    return found


def rel(path):
    try:
        return os.path.relpath(os.path.abspath(path), repo)
    except ValueError:
        return path


all_src = 0
with_border = 0
declarations = 0
resets = 0
non_numeric = 0
violations = []

for path in collect_files():
    all_src += 1
    try:
        with open(path, encoding='utf-8', errors='replace') as fh:
            lines = fh.read().splitlines()
    except OSError:
        continue
    has_border = False
    for idx, line in enumerate(lines):
        for match in DECL.finditer(line):
            raw = match.group(1).strip().strip('\'"')
            if not NUM.match(raw):
                non_numeric += 1
                continue
            has_border = True
            declarations += 1
            if float(raw) <= 0:
                resets += 1
                continue
            lo = max(0, idx - WINDOW)
            hi = min(len(lines), idx + WINDOW + 1)
            if 'borderStyle' not in '\n'.join(lines[lo:hi]):
                violations.append(f'{rel(path)}:{idx + 1}')
    if has_border:
        with_border += 1

print(f'ALL_SRC_FILES={all_src}')
print(f'SCANNED_FILES={with_border}')
print(f'BORDER_WIDTH_DECLARATIONS={declarations}')
print(f'BORDER_WIDTH_RESET_SKIPPED={resets}')
print(f'BORDER_WIDTH_NON_NUMERIC={non_numeric}')
print(f'INLINE_BORDER_VIOLATIONS={len(violations)}')
for item in violations:
    print(f'VIOLATION={item}')
sys.exit(1 if violations else 0)
PY
rc=$?

if [ "$rc" = "0" ]; then
    echo "GUARD_EXIT=0"
elif [ "$rc" = "1" ]; then
    echo "GUARD_EXIT=1"
else
    echo "GUARD_EXIT=$rc"
fi
exit "$rc"

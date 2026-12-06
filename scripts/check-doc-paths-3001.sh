#!/usr/bin/env bash
# =============================================================================
# scripts/check-doc-paths-3001.sh — 文档路径存在性机器判据（#3001）
#
# 判据（Accepted Plan #3001 Rev 1 / Decision Lock D1–D8）：
#   文档里被列出的每条路径必须在 fix commit 树中存在；不接受人工目视结论。
#
#   r1  README.md `## 📁 项目结构` 唯一 fenced 树逐条路径存在性
#                                       → docs/evidence/3001/R1-readme-paths.txt
#   r2  docs/spec/ui/ui.md §3.4 / §3.5 菜单小节 fence 首行路径注释存在性
#                                       → docs/evidence/3001/R2-ui-menu-fences.txt
#   r3  同一解析器对 BASE_REF（默认 origin/develop）文档判红 + 对 HEAD 判绿
#                                       → docs/evidence/3001/R3-baseline-redgreen.txt
#
# 用法：bash scripts/check-doc-paths-3001.sh r1|r2|r3
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL
#       只输出 NAME=VALUE token
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3) ;;
  *) echo "usage: $0 <r1|r2|r3>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=3001
EVIDENCE_DIR="docs/evidence/$ISSUE"
OUT_DIR="${OUT_DIR:-$REPO/$EVIDENCE_DIR}"; mkdir -p "$OUT_DIR"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
BASE_REF="${BASE_REF:-origin/develop}"
BASE_SHA="$(git rev-parse "$BASE_REF")"

DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

RC=0
LOG="$(mktemp "${TMPDIR:-/tmp}/check-doc-paths-$ISSUE-$MODE-XXXXXX.log")" || exit 2
WORK="$(mktemp -d "${TMPDIR:-/tmp}/check-doc-paths-$ISSUE-$MODE-XXXXXX")" || exit 2
trap 'rm -f "$LOG"; rm -rf "$WORK"' EXIT
: > "$LOG"

finish() {
  local art="$OUT_DIR/$1"
  if [ "$DIRTY" = "true" ]; then
    echo "EVIDENCE_DIRTY: uncommitted changes outside $EVIDENCE_DIR" >&2
    RC=1
  fi
  if [ "$RC" = "0" ]; then printf '# RESULT=PASS\n' >> "$LOG"; else printf '# RESULT=FAIL\n' >> "$LOG"; fi
  { printf '%s\n' "$PROV"; cat "$LOG"; } > "$art"
  echo "ARTIFACT=$art"
  if [ "$RC" != "0" ]; then
    echo "RESULT: FAIL ($MODE)" >&2
    exit 1
  fi
  echo "RESULT: PASS ($MODE)"
}

require_tokens() { # file tokens...
  local f=$1; shift
  local missing="" tok
  for tok in "$@"; do
    grep -Fxq -- "$tok" "$f" || missing="$missing [$tok]"
  done
  if [ -n "$missing" ]; then echo "ASSERT_FAIL: missing tokens:$missing" >&2; RC=1; fi
}

require_match() { # file regex
  local f=$1 pat=$2
  if ! grep -Eq -- "$pat" "$f"; then echo "ASSERT_FAIL: no line matching /$pat/" >&2; RC=1; fi
}

# README 树解析：规则 1–4（每 4 字符一层；根标记 `tuneloop/`；名字到 `#` 前、去尾部 `/`；跳过 `...`）。
# 输出：每行一个「仓库相对路径」（不含根 `tuneloop/`）。
parse_readme_tree() { # <readme-file>
  python3 - "$1" <<'PY'
import re, sys

path = sys.argv[1]
lines = open(path, encoding='utf-8').read().split('\n')

i = 0
while i < len(lines) and '项目结构' not in lines[i]:
    i += 1
while i < len(lines) and not lines[i].startswith('```'):
    i += 1
i += 1  # 越过 fence 起始行
if i >= len(lines):
    sys.exit(0)

stack = []
root_seen = False
while i < len(lines) and not lines[i].startswith('```'):
    line = lines[i]
    i += 1
    if not root_seen:
        if line.strip() == '':
            continue
        if line.rstrip() == 'tuneloop/':
            root_seen = True
            continue
    m = re.match(r'^((?:│   |    )*)(?:├── |└── )(.+)$', line)
    if not m:
        continue
    prefix, rest = m.group(1), m.group(2)
    depth = len(prefix) // 4
    name = rest.split('#')[0].strip()
    if name.endswith('/'):
        name = name[:-1]
    if not name or name == '...':
        continue
    stack = stack[:depth]
    full = '/'.join(stack + [name])
    stack.append(name)
    print(full)
PY
}

# 单个路径在指定 ref 是否作为文件或目录（任意后代）存在。
path_exists() { # <ref> <path>
  local ref=$1 p=$2
  [ -n "$(git ls-tree -r --name-only "$ref" -- "$p" 2>/dev/null)" ] && return 0
  git cat-file -e "$ref:$p" 2>/dev/null && return 0
  return 1
}

# 统计一版 README 树的缺失数（并回显缺失路径到 $2）。
readme_missing() { # <ref> <missing-out-file> ; echoes total entries
  local ref=$1 missout=$2 tmp entries=0 missing=0 p
  tmp="$WORK/readme-$(echo "$ref" | tr -c 'a-zA-Z0-9' '_').txt"
  git show "$ref:README.md" > "$tmp" 2>/dev/null || { echo 0; return; }
  : > "$missout"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    entries=$((entries + 1))
    if ! path_exists "$ref" "$p"; then
      missing=$((missing + 1))
      printf '%s\n' "$p" >> "$missout"
    fi
  done < <(parse_readme_tree "$tmp")
  echo "$entries"
}

# ui.md 菜单小节 fence 首行路径 token（§3.4 / §3.5）。
ui_fence_paths() { # <ui.md-file> ; 每行一个路径 token
  python3 - "$1" <<'PY'
import re, sys

lines = open(sys.argv[1], encoding='utf-8').read().split('\n')
tok_re = re.compile(r'([A-Za-z0-9_./-]+\.(?:jsx|tsx|js|ts|mjs))')


def section(start_pat):
    for idx, line in enumerate(lines):
        if re.match(start_pat, line):
            out = []
            for nxt in lines[idx + 1:]:
                if nxt.startswith('### '):
                    break
                out.append(nxt)
            return out
    return []


for pat in (r'^### 3\.4 ', r'^### 3\.5 '):
    body = section(pat)
    in_fence = False
    for line in body:
        if line.startswith('```'):
            in_fence = not in_fence
            continue
        if in_fence:
            for tok in tok_re.findall(line):
                print(tok)
            break  # 只取该小节第一个 fence 的首行
PY
}

# 统计一版 ui.md 的 fence 路径缺失数；echo "paths missing"
ui_fence_stats() { # <ui.md-file>
  local f=$1 paths=0 missing=0 tok
  while IFS= read -r tok; do
    [ -n "$tok" ] || continue
    paths=$((paths + 1))
    path_exists "$FIX_SHA" "$tok" || missing=$((missing + 1))
  done < <(ui_fence_paths "$f")
  echo "$paths $missing"
}

stale_layout_hits() { # <ui.md-file>  「layouts/**/menu.tsx」命中数
  grep -Ec 'layouts/.*menu\.tsx' "$1" 2>/dev/null || true
}

case "$MODE" in
r1)
  README_FIX="$WORK/README-fix.md"
  git show "$FIX_SHA:README.md" > "$README_FIX" 2>/dev/null || { echo "FATAL: cannot read README at FIX" >&2; exit 3; }

  MISS="$WORK/readme-missing-fix.txt"
  ENTRIES="$(readme_missing "$FIX_SHA" "$MISS")"
  MISSING="$(grep -c . "$MISS" 2>/dev/null || true)"; MISSING="${MISSING:-0}"
  echo "README_TREE_ENTRIES=$ENTRIES" >> "$LOG"
  echo "README_TREE_MISSING=$MISSING" >> "$LOG"
  echo "README_TREE_MISSING_PATHS=$(paste -sd, "$MISS" 2>/dev/null || true)" >> "$LOG"

  # D7 护栏：解析成功下限（防止把树改成散文后「0 缺失」假绿）。
  if [ "$ENTRIES" -lt 20 ]; then
    echo "README_TREE_PARSE_SUSPECT=1" >> "$LOG"
    RC=1
  else
    echo "README_TREE_PARSE_SUSPECT=0" >> "$LOG"
  fi

  BP="$(grep -c 'BrandProvider' "$README_FIX" 2>/dev/null || true)"; BP="${BP:-0}"
  echo "README_BRANDPROVIDER_HITS=$BP" >> "$LOG"
  [ "$BP" = "0" ] && echo "README_NO_BRANDPROVIDER=1" >> "$LOG" || echo "README_NO_BRANDPROVIDER=0" >> "$LOG"

  LAY="$(grep -cE '(^|[^A-Za-z0-9_.-])layouts/' "$README_FIX" 2>/dev/null || true)"; LAY="${LAY:-0}"
  echo "README_LAYOUTS_HITS=$LAY" >> "$LOG"
  [ "$LAY" = "0" ] && echo "README_NO_STALE_LAYOUTS=1" >> "$LOG" || echo "README_NO_STALE_LAYOUTS=0" >> "$LOG"

  ILL="$(grep -c 'doc-tree: illustrative' "$README_FIX" 2>/dev/null || true)"; ILL="${ILL:-0}"
  echo "README_ILLUSTRATIVE_ESCAPE=$ILL" >> "$LOG"

  if [ "$MISSING" = "0" ] && [ "$ENTRIES" -ge 20 ] && [ "$BP" = "0" ] && [ "$LAY" = "0" ] && [ "$ILL" = "0" ]; then
    echo "README_OK=1" >> "$LOG"
  else
    echo "README_OK=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "README_TREE_MISSING=0" "README_TREE_PARSE_SUSPECT=0" \
    "README_NO_BRANDPROVIDER=1" "README_NO_STALE_LAYOUTS=1" "README_ILLUSTRATIVE_ESCAPE=0" "README_OK=1"
  finish "R1-readme-paths.txt"
  ;;

r2)
  UI_FIX="$WORK/ui-fix.md"
  git show "$FIX_SHA:docs/spec/ui/ui.md" > "$UI_FIX" 2>/dev/null || { echo "FATAL: cannot read ui.md at FIX" >&2; exit 3; }

  read -r UI_PATHS UI_MISSING <<< "$(ui_fence_stats "$UI_FIX")"
  UI_MISSING="${UI_MISSING:-0}"; UI_PATHS="${UI_PATHS:-0}"
  echo "UI_FENCE_PATHS=$UI_PATHS" >> "$LOG"
  echo "UI_MENU_FENCE_MISSING=$UI_MISSING" >> "$LOG"

  STALE="$(stale_layout_hits "$UI_FIX")"; STALE="${STALE:-0}"
  echo "UI_STALE_LAYOUT_HITS=$STALE" >> "$LOG"
  [ "$STALE" = "0" ] && echo "UI_STALE_LAYOUT_PATHS=0" >> "$LOG" || echo "UI_STALE_LAYOUT_PATHS=$STALE" >> "$LOG"

  ui_fence_paths "$UI_FIX" | grep -Fq 'frontend-pc/src/App.jsx' && echo "UI_FENCE_APP_REF=1" >> "$LOG" || echo "UI_FENCE_APP_REF=0" >> "$LOG"
  ui_fence_paths "$UI_FIX" | grep -Fq 'frontend-pc/src/config/menuPermissions.js' && echo "UI_FENCE_PERM_REF=1" >> "$LOG" || echo "UI_FENCE_PERM_REF=0" >> "$LOG"

  if [ "$UI_PATHS" -ge 2 ] && [ "$UI_MISSING" = "0" ] && [ "$STALE" = "0" ]; then
    echo "UI_OK=1" >> "$LOG"
  else
    echo "UI_OK=0" >> "$LOG"; RC=1
  fi

  require_tokens "$LOG" "UI_MENU_FENCE_MISSING=0" "UI_STALE_LAYOUT_PATHS=0" \
    "UI_FENCE_APP_REF=1" "UI_FENCE_PERM_REF=1" "UI_OK=1"
  finish "R2-ui-menu-fences.txt"
  ;;

r3)
  BASE_MISS="$WORK/readme-missing-base.txt"
  BASE_ENTRIES="$(readme_missing "$BASE_SHA" "$BASE_MISS")"
  BASE_MISSING="$(grep -c . "$BASE_MISS" 2>/dev/null || true)"; BASE_MISSING="${BASE_MISSING:-0}"
  echo "BASE_README_TREE_ENTRIES=$BASE_ENTRIES" >> "$LOG"
  echo "BASE_README_MISSING=$BASE_MISSING" >> "$LOG"

  git show "$BASE_SHA:docs/spec/ui/ui.md" > "$WORK/ui-base.md" 2>/dev/null || : > "$WORK/ui-base.md"
  BASE_UI_STALE="$(stale_layout_hits "$WORK/ui-base.md")"; BASE_UI_STALE="${BASE_UI_STALE:-0}"
  echo "BASE_UI_STALE=$BASE_UI_STALE" >> "$LOG"

  BASE_BP="$(git show "$BASE_SHA:README.md" 2>/dev/null | grep -c 'BrandProvider' || true)"; BASE_BP="${BASE_BP:-0}"
  [ "$BASE_BP" -ge 1 ] && echo "BASE_HAS_BRANDPROVIDER=1" >> "$LOG" || echo "BASE_HAS_BRANDPROVIDER=0" >> "$LOG"

  # 修后（FIX 树）同口径
  POST_MISS="$WORK/readme-missing-post.txt"
  POST_ENTRIES="$(readme_missing "$FIX_SHA" "$POST_MISS")"
  POST_MISSING="$(grep -c . "$POST_MISS" 2>/dev/null || true)"; POST_MISSING="${POST_MISSING:-0}"
  echo "POST_README_TREE_ENTRIES=$POST_ENTRIES" >> "$LOG"
  echo "POST_README_MISSING=$POST_MISSING" >> "$LOG"

  git show "$FIX_SHA:docs/spec/ui/ui.md" > "$WORK/ui-post.md" 2>/dev/null || : > "$WORK/ui-post.md"
  POST_UI_STALE="$(stale_layout_hits "$WORK/ui-post.md")"; POST_UI_STALE="${POST_UI_STALE:-0}"
  echo "POST_UI_STALE=$POST_UI_STALE" >> "$LOG"

  # 判据可证伪：修前必须红（≥10 条缺失、2 处假路径），修后必须绿。
  if [ "$BASE_MISSING" -ge 10 ] && [ "$BASE_UI_STALE" = "2" ] && [ "$BASE_BP" -ge 1 ] \
     && [ "$POST_MISSING" = "0" ] && [ "$POST_UI_STALE" = "0" ]; then
    echo "REDGREEN_OK=1" >> "$LOG"
  else
    echo "REDGREEN_OK=0" >> "$LOG"; RC=1
  fi

  require_match "$LOG" '^BASE_README_MISSING=([1-9][0-9]+)$'
  require_tokens "$LOG" "BASE_UI_STALE=2" "BASE_HAS_BRANDPROVIDER=1" \
    "POST_README_MISSING=0" "POST_UI_STALE=0" "REDGREEN_OK=1"
  finish "R3-baseline-redgreen.txt"
  ;;
esac

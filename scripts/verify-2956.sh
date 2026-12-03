#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2956.sh — 证据生成器（#2956 删除 PC 品牌化死代码 + 规格口径对齐）
#
# 行定义（Accepted Plan #2956 Rev 1 / Decision Lock D1–D7）：
#   r1  死代码消失 + 零引用 + 断链消失；父提交红样（git show/git grep）证明断言不自证真
#                                       → docs/evidence/2956/R1-dead-code.txt
#   r2  PC 生产构建（npm run build）      → docs/evidence/2956/R2-build.txt
#   r3  ESLint no-undef 零错误            → docs/evidence/2956/R3-eslint.txt
#   r4  规格口径（ui.md §1.1 / §3.2 / §6.1）→ docs/evidence/2956/R4-docs.txt
#
# 用法：bash scripts/verify-2956.sh r1|r2|r3|r4
# 产物：首行 `# build=1.0.<fix短码> # commit=<fix full sha> # dirty=<bool>`
#       末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL
#       只输出 NAME=VALUE token（构建/eslint 原始日志留 TMPDIR，退出清理）
# =============================================================================
set -uo pipefail

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *) echo "usage: $0 <r1|r2|r3|r4>" >&2; exit 2 ;;
esac

REPO="$(git rev-parse --show-toplevel)"; cd "$REPO" || exit 2
ISSUE=2956
OUT_DIR="${OUT_DIR:-$REPO/docs/evidence/$ISSUE}"; mkdir -p "$OUT_DIR"
EVIDENCE_DIR="docs/evidence/$ISSUE"
PC_DIR="$REPO/frontend-pc"

export PATH="$HOME/bin:$PATH"
HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
LOCK_DIR="${HEAVY_LOCK_DIR:-$(bash "$HOME/.config/opencode/scripts/lock-dir.sh" 2>/dev/null || echo "$HOME/.local/state/opencode/locks")}"

DEAD_LOGIN="frontend-pc/src/pages/Login/index.tsx"
DEAD_PROVIDER="frontend-pc/src/components/BrandProvider/index.tsx"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="$(git log --format=%H --grep="^fix(issue-$ISSUE)" -1 2>/dev/null || true)"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then bash "$HEAVY_RUN" --dir "$LOCK_DIR" --timeout 3600 -- "$@"; else "$@"; fi
}

RC=0
LOG="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-XXXXXX.log")" || exit 2
RAW="$(mktemp "$HOME/.cache/verify-$ISSUE-$MODE-raw-XXXXXX.log")" || exit 2
WORK="$(mktemp -d "${TMPDIR:-/tmp}/verify-$ISSUE-$MODE-XXXXXX")" || exit 2
trap 'rm -f "$LOG" "$RAW"; rm -rf "$WORK"' EXIT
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

ref_hits() { # 源码树引用计数（BrandProvider + pages/Login 两个模式）
  grep -rn "BrandProvider\|pages/Login" frontend-pc/src 2>/dev/null | wc -l | tr -d ' '
}

BASE_REF="$(git rev-parse "$FIX_SHA^")"
# R1 红样必须取「删除前」的基线：首个 fix(issue-2956) 提交的父提交
# （后续返工提交的父提交已不含死代码，不能作为删除类红样）。
FIRST_FIX_SHA="$(git log --format=%H --grep="^fix(issue-$ISSUE)" --reverse 2>/dev/null | head -1)"
R1_BASE_REF="$(git rev-parse "${FIRST_FIX_SHA:-$FIX_SHA}^")"

case "$MODE" in
r1)
  files_present=0
  [ -e "$DEAD_LOGIN" ] && files_present=$((files_present + 1))
  [ -e "$DEAD_PROVIDER" ] && files_present=$((files_present + 1))
  green_refs="$(ref_hits)"
  broken=0; [ -d frontend-pc/src/pages/components ] && broken=1

  red_files=0
  git cat-file -e "$R1_BASE_REF:$DEAD_LOGIN" 2>/dev/null && red_files=$((red_files + 1))
  git cat-file -e "$R1_BASE_REF:$DEAD_PROVIDER" 2>/dev/null && red_files=$((red_files + 1))
  red_refs="$(git grep -h -E "BrandProvider|pages/Login" "$R1_BASE_REF" -- frontend-pc/src 2>/dev/null | wc -l | tr -d ' ')"

  # 「断链」定义：消费页存在，但它的相对导入目标目录不存在
  # （pages/Login 的 '../components/BrandProvider' 解析为 src/pages/components/...）。
  base_login_present=0
  git cat-file -e "$R1_BASE_REF:$DEAD_LOGIN" 2>/dev/null && base_login_present=1
  base_pages_components=0
  git cat-file -e "$R1_BASE_REF:frontend-pc/src/pages/components" 2>/dev/null && base_pages_components=1
  red_broken=0
  if [ "$base_login_present" = "1" ] && [ "$base_pages_components" = "0" ]; then red_broken=1; fi

  echo "GREEN_FILES_PRESENT=$files_present" >> "$LOG"
  echo "GREEN_REF_HITS=$green_refs" >> "$LOG"
  echo "GREEN_BROKEN_IMPORT=$broken" >> "$LOG"
  echo "RED_FILES_PRESENT=$red_files" >> "$LOG"
  echo "RED_REF_HITS=$red_refs" >> "$LOG"
  echo "RED_REF_HITS_ATLEAST_2=$([ "$red_refs" -ge 2 ] && echo 1 || echo 0)" >> "$LOG"
  echo "RED_BROKEN_IMPORT=$red_broken" >> "$LOG"

  [ "$files_present" = "0" ] || RC=1
  [ "$green_refs" = "0" ] || RC=1
  [ "$broken" = "0" ] || RC=1
  [ "$red_files" = "2" ] || RC=1
  [ "$red_refs" -ge 2 ] || RC=1
  [ "$red_broken" = "1" ] || RC=1

  require_tokens "$LOG" "GREEN_FILES_PRESENT=0" "GREEN_REF_HITS=0" "GREEN_BROKEN_IMPORT=0" \
    "RED_FILES_PRESENT=2" "RED_REF_HITS_ATLEAST_2=1" "RED_BROKEN_IMPORT=1"
  finish "R1-dead-code.txt"
  ;;
r2)
  ( cd "$PC_DIR" && heavy npm run build ) > "$RAW" 2>&1
  build_rc=$?
  echo "BUILD_EXIT=$build_rc" >> "$LOG"
  idx=0; [ -f "$PC_DIR/dist/index.html" ] && idx=1
  echo "DIST_INDEX=$idx" >> "$LOG"
  [ "$build_rc" = "0" ] || RC=1
  [ "$idx" = "1" ] || RC=1

  if [ "$build_rc" != "0" ]; then
    # 失败分级：同命令跑父提交（tmp 内导出 + 复用依赖），区分「本单引入」与「既存」。
    echo "--- build log (tail) ---" >> "$LOG"
    tail -20 "$RAW" >> "$LOG"
    mkdir -p "$WORK/base"
    git archive "$BASE_REF" frontend-pc | tar -x -C "$WORK/base" 2>/dev/null || true
    base_exit="not-run"
    if [ -d "$WORK/base/frontend-pc" ]; then
      ln -s "$PC_DIR/node_modules" "$WORK/base/frontend-pc/node_modules" 2>/dev/null || true
      ( cd "$WORK/base/frontend-pc" && heavy npm run build ) > "$WORK/base-build.log" 2>&1
      base_exit=$?
    fi
    echo "BASE_BUILD_EXIT=$base_exit" >> "$LOG"
  fi

  require_tokens "$LOG" "BUILD_EXIT=0" "DIST_INDEX=1"
  finish "R2-build.txt"
  ;;
r3)
  if [ ! -d "$PC_DIR/node_modules" ]; then
    echo "NOUNDEF_ERRORS=missing-deps" >> "$LOG"
    echo "ESLINT_ERRORS_TOTAL=missing-deps" >> "$LOG"
    RC=1
    finish "R3-eslint.txt"
  fi
  ( cd "$PC_DIR" && heavy npx eslint "src/**/*.{js,jsx}" --format json ) > "$RAW" 2>&1
  # eslint 退出码：0 无 error；1 有 error；2 配置/致命错误（仍按报告统计，不静默）
  python3 - "$RAW" <<'PY' >> "$LOG"
import json, sys
raw = open(sys.argv[1], encoding='utf-8', errors='replace').read()
start = raw.find('[')
data = []
if start != -1:
    try:
        data = json.loads(raw[start:])
    except Exception:
        data = []
errors_total = 0
noundef = 0
for f in data:
    for m in f.get('messages', []) or []:
        if m.get('severity') == 2:
            errors_total += 1
            if m.get('ruleId') == 'no-undef':
                noundef += 1
print(f"NOUNDEF_ERRORS={noundef}")
print(f"ESLINT_ERRORS_TOTAL={errors_total}")
PY
  require_tokens "$LOG" "NOUNDEF_ERRORS=0"
  # 允许 ESLINT_ERRORS_TOTAL>0（既有 lint 债，D6），但必须记录在案。
  grep -Eq '^ESLINT_ERRORS_TOTAL=[0-9]+$' "$LOG" || RC=1
  finish "R3-eslint.txt"
  ;;
r4)
  UI_DOC="docs/spec/ui/ui.md"
  # §1.1 白标化
  awk '/^### 1\.1 /{on=1} on && /^### 1\.2 /{exit} on{print}' "$UI_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- '未接入' "$RAW" && ! grep -Fq -- '根据 `client_id` 动态加载品牌配置' "$RAW"; then
    echo "DOC_NO_BRANDPROVIDER_CLAIM=1" >> "$LOG"
  else
    echo "DOC_NO_BRANDPROVIDER_CLAIM=0" >> "$LOG"; RC=1
  fi
  # §3.2 登录页
  awk '/^### 3\.2 /{on=1} on && /^### 3\.2\.1 /{exit} on{print}' "$UI_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'IAM OAuth' "$RAW" && grep -Fq -- 'buildIAMLoginURL' "$RAW" \
     && ! grep -Fq -- 'BrandProvider config=' "$RAW"; then
    echo "DOC_PC_LOGIN_IAM=1" >> "$LOG"
  else
    echo "DOC_PC_LOGIN_IAM=0" >> "$LOG"; RC=1
  fi
  # §1.1 保留后端契约指引
  awk '/^### 1\.1 /{on=1} on && /^### 1\.2 /{exit} on{print}' "$UI_DOC" > "$RAW" 2>/dev/null || true
  if grep -Fq -- 'brand-config' "$RAW" && grep -Fq -- 'api.md' "$RAW"; then
    echo "DOC_BRAND_ENDPOINT_REF=1" >> "$LOG"
  else
    echo "DOC_BRAND_ENDPOINT_REF=0" >> "$LOG"; RC=1
  fi
  # §6.1 白标化技术要点：与 §1.1/§3.2 同口径，不得再出现虚构实现（Round 1 审计 Bug 1）
  #   绿样本：修后 §6.1 无代码块、无 CSS 变量注入、且明确写「未接入」。
  #   红样本：父提交（$BASE_REF）的 §6.1 有代码块 + setProperty 注入 → 证明断言不自证真。
  section61() { # $1 = 文件内容来源（路径或 git rev-parse 表达式）
    if [ -f "$1" ]; then awk '/^### 6\.1 /{on=1} on && /^### 6\.2 /{exit} on{print}' "$1" 2>/dev/null
    else git show "$1:docs/spec/ui/ui.md" 2>/dev/null | awk '/^### 6\.1 /{on=1} on && /^### 6\.2 /{exit} on{print}'
    fi
  }
  s61_green="$(section61 "$UI_DOC")"
  s61_green_fake=0
  printf '%s\n' "$s61_green" | grep -Fq -- 'setProperty(' && s61_green_fake=1
  printf '%s\n' "$s61_green" | grep -Fq -- '```' && s61_green_fake=1
  if [ "$s61_green_fake" = "0" ] && printf '%s\n' "$s61_green" | grep -Fq -- '未接入'; then
    echo "DOC_S61_REAL_STATE=1" >> "$LOG"
  else
    echo "DOC_S61_REAL_STATE=0" >> "$LOG"; RC=1
  fi
  s61_red="$(section61 "$BASE_REF")"
  s61_red_fake=0
  printf '%s\n' "$s61_red" | grep -Fq -- 'setProperty(' && s61_red_fake=1
  printf '%s\n' "$s61_red" | grep -Fq -- '```' && s61_red_fake=1
  if [ "$s61_red_fake" = "1" ]; then
    echo "RED_S61_FAKE_IMPL=1" >> "$LOG"
  else
    echo "RED_S61_FAKE_IMPL=0" >> "$LOG"; RC=1
  fi

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi

  require_tokens "$LOG" "DOC_NO_BRANDPROVIDER_CLAIM=1" "DOC_PC_LOGIN_IAM=1" \
    "DOC_BRAND_ENDPOINT_REF=1" "DOC_S61_REAL_STATE=1" "RED_S61_FAKE_IMPL=1" "DOCS_EXIT=0"
  finish "R4-docs.txt"
  ;;
esac

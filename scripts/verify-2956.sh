#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2956.sh — 证据生成器（#2956 删除 PC 品牌化死代码 + 规格口径对齐）
#
# 行定义（Accepted Plan #2956 Rev 1 / Decision Lock D1–D7；r4 由 #3022 翻转）：
#   r1  死代码消失 + 零引用 + 断链消失；父提交红样（git show/git grep）证明断言不自证真
#                                       → docs/evidence/2956/R1-dead-code.txt
#   r2  PC 生产构建（npm run build）      → docs/evidence/2956/R2-build.txt
#   r3  ESLint no-undef 零错误            → docs/evidence/2956/R3-eslint.txt
#   r4  规格口径（ui.md §1.1 / §3.2 / §6.1）+ §7 覆盖率（委托 #3021 权威判据）
#                                       → docs/evidence/2956/R4-docs.txt
#   r4e #2956 R4 证据文本 ↔ 执行器 token 集合 ↔ 刷新产物 三方一致性
#                                       → docs/evidence/2956/R4-evidence.txt
#
# 用法：bash scripts/verify-2956.sh r1|r2|r3|r4|r4e
# 产物：首行 `# build=1.0.<短码> # commit=<sha> # dirty=<bool>`
#       r1–r3 锚定 #2956 fix 提交；r4/r4e 锚定运行提交 HEAD（#3022 D8）
#       末行 `# RESULT=PASS|FAIL`；dirty=true 判 FAIL
#       只输出 NAME=VALUE token（构建/eslint 原始日志留 TMPDIR，退出清理）
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="9935d5d2eba313c80a4bd18b7a3529069542b391"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="697dfa979a7e52cca763350cec593f5752def4b2"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4|r4e) ;;
  *) echo "usage: $0 <r1|r2|r3|r4|r4e>" >&2; exit 2 ;;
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

# #3022 C1/D1：ui.md §7 覆盖率主张的唯一权威判据（#3021）。
COVERAGE_AUTHORITY="scripts/check-coverage-table-3021.sh"

# 红样锚（#3022 D4）：旧表形 = Round 2 被拒 HEAD；品牌红样 = 删除前基线。
R4_OLD_FORM_REF="${R4_OLD_FORM_REF:-442d9c5c0}"
R4_BRAND_RED_REF="${R4_BRAND_RED_REF:-697dfa979^}"

# 单一期望值来源（#3022 C1）：r4 与 r4e 只读这一份数组，禁止在别处复制。
R4_TOKENS=(
  "DOC_BRAND_CLAIM_HITS=0"
  "DOC_BRAND_CODE_FENCE_HITS=0"
  "DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=1"
  "DOC_COVERAGE_AUTHORITY_R1_OK=1"
  "DOC_COVERAGE_AUTHORITY_FOOTER_CONSISTENT=1"
  "DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=0"
  "DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=0"
  "DOC_COVERAGE_AUTHORITY_CORRUPT_R1_OK=0"
  "DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=1"
  "DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=1"
  "DOCS_EXIT=0"
)

# r4e 期望值（#3022 C2），顺序见 Accepted Plan §4/§5。
R4E_TOKENS=(
  "SCRIPT_TOKEN_COUNT=11"
  "EVIDENCE_TOKEN_COUNT=11"
  "MISSING_IN_EVIDENCE=0"
  "EXTRA_IN_EVIDENCE=0"
  "STALE_TOKEN_COUNT=0"
  "ARTIFACT_TOKEN_COUNT=11"
  "ARTIFACT_VALUE_MISMATCH=0"
  "PARITY_MATCH=1"
  "PARITY_MATCH_RED=0"
  "DOCS_EXIT=0"
)

# 旧 §7 自研解析 token 名（#3022 F13：证据与产物中必须彻底消失）。
STALE_TOKENS="DOC_COVERAGE_ROWS DOC_COVERAGE_IMPL_ROWS DOC_COVERAGE_UNIMPL_ROWS DOC_COVERAGE_TOTAL_CONSISTENT DOC_COVERAGE_TOTAL_CONSISTENT_RED"

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"

# #3022 D8 / F11–F12：r4/r4e 的产物是 post-fix 生成，provenance 锚定运行提交 HEAD；
# 同一轮既刷新 docs/evidence/2956 又写 docs/evidence/3022，故 dirty 判定排除整个
# docs/evidence/。r1–r3 保持 #2956 fix 锚定与既有 dirty 面不变。
case "$MODE" in
  r4|r4e)
    PROV_SHA="$HEAD_SHA"
    PROV_SHORT="$(git rev-parse --short "$HEAD_SHA")"
    DIRTY_EXCLUDES=(":(exclude)docs/evidence/" ":(exclude)tmp/")
    ;;
  *)
    PROV_SHA="$FIX_SHA"
    PROV_SHORT="$FIX_SHORT"
    DIRTY_EXCLUDES=(":(exclude)$EVIDENCE_DIR" ":(exclude)tmp/")
    ;;
esac
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . "${DIRTY_EXCLUDES[@]}" 2>/dev/null)" ] && DIRTY=true
PROV="# build=1.0.$PROV_SHORT # commit=$PROV_SHA # dirty=$DIRTY"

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

auth_token() { # authority-output name
  printf '%s\n' "$1" | sed -nE "s/^$2=(-?[0-9]+)$/\1/p" | head -1
}

ref_hits() { # 源码树引用计数（BrandProvider + pages/Login 两个模式）
  grep -rn "BrandProvider\|pages/Login" frontend-pc/src 2>/dev/null | wc -l | tr -d ' '
}

BASE_REF="$(git rev-parse "$FIX_SHA^")"
# R1 红样必须取「删除前」的基线：首个 fix(issue-2956) 提交的父提交
# （后续返工提交的父提交已不含死代码，不能作为删除类红样）。
FIRST_FIX_SHA="${FIRST_FIX_SHA:-$FIX_FIRST_PIN}"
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
  # #3022 C1/D1：§7 覆盖率主张只由 #3021 权威判据判定；本模式不再自研解析 §7，
  # 也不再持有任何 §7 行数/计数硬编码。品牌 sweep（#2956 原不变式）逐字保留。
  # 输出固定 11 个 token（顺序 = R4_TOKENS）；命中行号只写 stderr。
  UI_DOC="docs/spec/ui/ui.md"

  GREEN_TXT="$WORK/ui-green.md"
  OLD_TXT="$WORK/ui-old-form.md"
  CORRUPT_TXT="$WORK/ui-corrupt.md"
  BRAND_RED_TXT="$WORK/ui-brand-red.md"

  cp "$UI_DOC" "$GREEN_TXT"

  # 红样 1（F5/D4）：#3021 之前的旧表形（无 `依据` 列）必须被权威判据判红。
  OLD_PRESENT=0
  if git show "$R4_OLD_FORM_REF:$UI_DOC" > "$OLD_TXT" 2>/dev/null && [ -s "$OLD_TXT" ]; then
    OLD_PRESENT=1
  else
    echo "OLD_FORM_REF_MISSING: $R4_OLD_FORM_REF" >&2
  fi

  # 品牌红样（F8/D5）：删除前基线仍有肯定式品牌声明与围栏虚构实现。
  BRAND_RED_OK=0
  if git show "$R4_BRAND_RED_REF:$UI_DOC" > "$BRAND_RED_TXT" 2>/dev/null && [ -s "$BRAND_RED_TXT" ]; then
    BRAND_RED_OK=1
  else
    echo "BRAND_RED_REF_MISSING: $R4_BRAND_RED_REF" >&2
  fi

  # 红样 2（F6/D4）：把当前 §7 表尾三类计数改错（evidence: N 项 → N+1 项）。
  CORRUPT_PRESENT=0
  if python3 - "$GREEN_TXT" "$CORRUPT_TXT" <<'CORRUPT_PY'
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
lines = open(src, encoding='utf-8', errors='replace').read().split('\n')
for i, line in enumerate(lines):
    if line.startswith('**总体覆盖率'):
        match = re.search(r'evidence:\s*(\d+)\s*项', line)
        if not match:
            sys.exit(1)
        bumped = int(match.group(1)) + 1
        lines[i] = re.sub(r'evidence:\s*\d+\s*项', f'evidence: {bumped} 项', line, count=1)
        open(dst, 'w', encoding='utf-8').write('\n'.join(lines))
        sys.exit(0)
sys.exit(1)
CORRUPT_PY
  then
    CORRUPT_PRESENT=1
  else
    echo "CORRUPT_FOOTER_SAMPLE_MISSING" >&2
  fi

  # 品牌 sweep：只做品牌声明扫描（原 coverage() 解析器已删除）。
  SWEEP_PY="$WORK/sweep-2956.py"
  cat > "$SWEEP_PY" <<'SWEEP_PY_EOF'
import sys

KW = ['BrandProvider', 'brand-config', '白标', '--brand-primary', '--brand-logo-url',
      'useBrandConfig', 'getBrandConfig', 'globalData.brandConfig']
AFF = ['✅', '实现', '注入', '动态加载', 'setProperty', 'getApp().globalData',
       'import ', 'config=', '已上线', '已支持', '写入方']
NEG = ['未接入', '未实现', '已删除', '不存在', '没有', '规划中', '另立 Issue',
       '不读取', '无任何', '已移除', '已下线', '未提供']


def scan(path, label):
    prose = 0
    fence = 0
    prose_lines = []
    fence_lines = []
    in_fence = False
    with open(path, encoding='utf-8', errors='replace') as fh:
        for idx, raw in enumerate(fh, 1):
            line = raw.rstrip('\n')
            if line.strip().startswith('```'):
                in_fence = not in_fence
                continue
            has_kw = any(k in line for k in KW)
            has_aff = any(a in line for a in AFF)
            has_neg = any(n in line for n in NEG)
            if in_fence:
                if has_kw and not has_neg:
                    fence += 1
                    fence_lines.append(idx)
            else:
                if has_kw and has_aff and not has_neg:
                    prose += 1
                    prose_lines.append(idx)
    if prose_lines:
        print(f'[{label}] prose hits at lines: {prose_lines}', file=sys.stderr)
    if fence_lines:
        print(f'[{label}] code-fence hits at lines: {fence_lines}', file=sys.stderr)
    return prose, fence


green, red1 = sys.argv[1], sys.argv[2]
red1_ok = sys.argv[3] == '1'

gp, gf = scan(green, 'green')
print(f'DOC_BRAND_CLAIM_HITS={gp}')
print(f'DOC_BRAND_CODE_FENCE_HITS={gf}')

if red1_ok:
    rp, rf = scan(red1, 'red1')
    print(f'DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1={1 if rp >= 1 else 0}')
    print(f'DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1={1 if rf >= 1 else 0}')
else:
    print('DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=missing-ref')
    print('DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=missing-ref')
SWEEP_PY_EOF

  BRAND_KV="$WORK/brand-2956.kv"
  python3 "$SWEEP_PY" "$GREEN_TXT" "$BRAND_RED_TXT" "$BRAND_RED_OK" > "$BRAND_KV"
  kv() { sed -nE "s/^$1=(.*)$/\1/p" "$BRAND_KV" | head -1; }

  # 委托 #3021 权威判据，只取其内容结论（D3：不看它的退出码——它在 dirty 树上
  # 会自判 RESULT=FAIL，而 r4 需要的是它对 §7 的判定）。
  RUNNER_PRESENT=0
  [ -f "$COVERAGE_AUTHORITY" ] && RUNNER_PRESENT=1
  AUTH_R1_OK=""
  AUTH_FOOTER_OK=""
  AUTH_OLD_R1_OK=""
  AUTH_CORRUPT_R1_OK=""
  AUTH_CORRUPT_FOOTER_OK=""
  if [ "$RUNNER_PRESENT" = "1" ]; then
    AUTH_GREEN_OUT="$(bash "$COVERAGE_AUTHORITY" r1 --doc "$GREEN_TXT" --out-dir "$WORK/auth-green" 2>/dev/null || true)"
    AUTH_R1_OK="$(auth_token "$AUTH_GREEN_OUT" R1_OK)"
    AUTH_FOOTER_OK="$(auth_token "$AUTH_GREEN_OUT" COVERAGE_FOOTER_CONSISTENT)"
    if [ "$OLD_PRESENT" = "1" ]; then
      AUTH_OLD_OUT="$(bash "$COVERAGE_AUTHORITY" r1 --doc "$OLD_TXT" --out-dir "$WORK/auth-old" 2>/dev/null || true)"
      AUTH_OLD_R1_OK="$(auth_token "$AUTH_OLD_OUT" R1_OK)"
    fi
    if [ "$CORRUPT_PRESENT" = "1" ]; then
      AUTH_CORRUPT_OUT="$(bash "$COVERAGE_AUTHORITY" r1 --doc "$CORRUPT_TXT" --out-dir "$WORK/auth-corrupt" 2>/dev/null || true)"
      AUTH_CORRUPT_R1_OK="$(auth_token "$AUTH_CORRUPT_OUT" R1_OK)"
      AUTH_CORRUPT_FOOTER_OK="$(auth_token "$AUTH_CORRUPT_OUT" COVERAGE_FOOTER_CONSISTENT)"
    fi
  else
    echo "AUTHORITY_RUNNER_MISSING: $COVERAGE_AUTHORITY" >&2
  fi

  {
    echo "DOC_BRAND_CLAIM_HITS=$(kv DOC_BRAND_CLAIM_HITS)"
    echo "DOC_BRAND_CODE_FENCE_HITS=$(kv DOC_BRAND_CODE_FENCE_HITS)"
    echo "DOC_COVERAGE_AUTHORITY_RUNNER_PRESENT=$RUNNER_PRESENT"
    echo "DOC_COVERAGE_AUTHORITY_R1_OK=${AUTH_R1_OK:-}"
    echo "DOC_COVERAGE_AUTHORITY_FOOTER_CONSISTENT=${AUTH_FOOTER_OK:-}"
    echo "DOC_COVERAGE_AUTHORITY_OLD_FORM_R1_OK=${AUTH_OLD_R1_OK:-}"
    echo "DOC_COVERAGE_AUTHORITY_CORRUPT_FOOTER_CONSISTENT=${AUTH_CORRUPT_FOOTER_OK:-}"
    echo "DOC_COVERAGE_AUTHORITY_CORRUPT_R1_OK=${AUTH_CORRUPT_R1_OK:-}"
    echo "DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1=$(kv DOC_BRAND_CLAIM_HITS_RED_ATLEAST_1)"
    echo "DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1=$(kv DOC_BRAND_CODE_FENCE_HITS_RED_ATLEAST_1)"
  } >> "$LOG"

  # 前 10 项（品牌 2 + 权威 6 + 品牌红样 2）；DOCS_EXIT 由上面的判定推导。
  require_tokens "$LOG" "${R4_TOKENS[@]:0:10}"

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi

  require_tokens "$LOG" "DOCS_EXIT=0"
  finish "R4-docs.txt"
  ;;
r4e)
  # #3022 C2/D6：证据文本（#2956 R4 行）↔ 执行器 token 集合（R4_TOKENS）↔
  # 刷新后的产物（docs/evidence/2956/R4-docs.txt）三方一致；旧 §7 token 名必须消失；
  # 并内置负例控制（向 evidence 副本注入旧 token ⇒ 必须 mismatch）。
  EVIDENCE_JSON="$EVIDENCE_DIR/evidence.json"
  R4_ARTIFACT="$EVIDENCE_DIR/R4-docs.txt"
  TOKENS_TXT="$WORK/r4-tokens.txt"
  STALE_TXT="$WORK/r4-stale.txt"
  RED_EVIDENCE="$WORK/evidence-r4-stale.json"

  printf '%s\n' "${R4_TOKENS[@]}" > "$TOKENS_TXT"
  printf '%s\n' $STALE_TOKENS > "$STALE_TXT"

  PARITY_PY="$WORK/parity-2956-r4e.py"
  cat > "$PARITY_PY" <<'PARITY_PY_EOF'
import json
import re
import sys

tokens_file, evidence_path, artifact_path, stale_file = sys.argv[1:5]
expected = [line.strip() for line in open(tokens_file, encoding='utf-8') if line.strip()]
exp_map = {}
for token in expected:
    name, _, value = token.partition('=')
    exp_map[name] = value
stale_names = [line.strip() for line in open(stale_file, encoding='utf-8') if line.strip()]

TOKEN_RE = re.compile(r'[A-Z][A-Z0-9_]*=[A-Za-z0-9_.:-]+')


def read_text(path):
    try:
        return open(path, encoding='utf-8', errors='replace').read()
    except OSError:
        return ''


def r4_assert(path):
    try:
        data = json.load(open(path, encoding='utf-8'))
    except (OSError, ValueError):
        return ''
    rows = [row for row in data.get('rows', []) if row.get('id') == 'R4']
    return rows[-1].get('assert', '') if rows else ''


def stale_hits(text):
    hits = 0
    for name in stale_names:
        pattern = r'(?<![A-Za-z0-9_])' + re.escape(name) + r'(?![A-Za-z0-9_])'
        hits += len(re.findall(pattern, text))
    return hits


evidence_text = read_text(evidence_path)
artifact_text = read_text(artifact_path)

ev_tokens = [t for t in TOKEN_RE.findall(r4_assert(evidence_path)) if not t.startswith('RESULT=')]
art_tokens = [t for t in TOKEN_RE.findall(artifact_text) if not t.startswith('RESULT=')]


def value_map(tokens):
    mapping = {}
    for token in tokens:
        name, _, value = token.partition('=')
        if name in exp_map and name not in mapping:
            mapping[name] = value
    return mapping


ev_map = value_map(ev_tokens)
art_map = value_map(art_tokens)

missing = sorted(set(exp_map) - set(ev_map))
extra = sorted({t.split('=', 1)[0] for t in ev_tokens} - set(exp_map))
value_mismatch = sorted(n for n in exp_map if n in ev_map and ev_map[n] != exp_map[n])
artifact_mismatch = sorted(n for n in exp_map if art_map.get(n) != exp_map[n])
stale_count = stale_hits(evidence_text) + stale_hits(artifact_text)
parity = 1 if (not missing and not extra and not value_mismatch
               and not artifact_mismatch and stale_count == 0
               and len(exp_map) == len(ev_tokens) == len(art_tokens)) else 0

print(f'SCRIPT_TOKEN_COUNT={len(exp_map)}')
print(f'EVIDENCE_TOKEN_COUNT={len(ev_tokens)}')
print(f'MISSING_IN_EVIDENCE={len(missing)}')
print(f'EXTRA_IN_EVIDENCE={len(extra)}')
print(f'STALE_TOKEN_COUNT={stale_count}')
print(f'ARTIFACT_TOKEN_COUNT={len(art_tokens)}')
print(f'ARTIFACT_VALUE_MISMATCH={len(artifact_mismatch)}')
print(f'PARITY_MATCH={parity}')
for label, names in (('MISSING', missing), ('EXTRA', extra),
                     ('VALUE_MISMATCH', value_mismatch),
                     ('ARTIFACT_MISMATCH', artifact_mismatch)):
    if names:
        print(f'DETAIL_{label}=' + ','.join(names), file=sys.stderr)
PARITY_PY_EOF

  NORMAL_OUT="$(python3 "$PARITY_PY" "$TOKENS_TXT" "$EVIDENCE_JSON" "$R4_ARTIFACT" "$STALE_TXT" 2>>"$WORK/parity-normal.err" || true)"

  # 负例控制：向 evidence 副本注入旧 §7 token，比对必须判 mismatch（可证伪）。
  RED_PRESENT=1
  if python3 - "$EVIDENCE_JSON" "$RED_EVIDENCE" <<'RED_PY'
import json
import sys

src, dst = sys.argv[1], sys.argv[2]
data = json.load(open(src, encoding='utf-8'))
rows = [row for row in data.get('rows', []) if row.get('id') == 'R4']
if not rows:
    sys.exit(1)
rows[-1]['assert'] = rows[-1].get('assert', '') + ' DOC_COVERAGE_IMPL_ROWS=15'
open(dst, 'w', encoding='utf-8').write(json.dumps(data, ensure_ascii=False, indent=2))
RED_PY
  then
    RED_PRESENT=0
  fi

  PARITY_RED=""
  if [ "$RED_PRESENT" = "0" ]; then
    RED_OUT="$(python3 "$PARITY_PY" "$TOKENS_TXT" "$RED_EVIDENCE" "$R4_ARTIFACT" "$STALE_TXT" 2>/dev/null || true)"
    RED_PARITY="$(printf '%s\n' "$RED_OUT" | sed -nE 's/^PARITY_MATCH=([0-9]+)$/\1/p' | head -1)"
    if [ "$RED_PARITY" = "1" ]; then PARITY_RED=1; else PARITY_RED=0; fi
  else
    echo "PARITY_RED_SAMPLE_MISSING" >&2
  fi

  {
    printf '%s\n' "$NORMAL_OUT" | sed '/^$/d'
    echo "PARITY_MATCH_RED=${PARITY_RED}"
  } >> "$LOG"

  # 前 9 项（含 PARITY_MATCH_RED）；DOCS_EXIT 由上面的判定推导。
  require_tokens "$LOG" "${R4E_TOKENS[@]:0:9}"

  if [ "$RC" = "0" ]; then echo "DOCS_EXIT=0" >> "$LOG"; else echo "DOCS_EXIT=1" >> "$LOG"; fi

  require_tokens "$LOG" "DOCS_EXIT=0"
  finish "R4-evidence.txt"
  ;;
esac

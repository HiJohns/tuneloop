#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3111.sh — evidence runner for #3111
#   [Follow-up] R5「5 个变更文件的 ESLint」实际只覆盖 4 个
#
# 用法：bash scripts/verify-3111.sh <r1|r2|r3|r4>
#   r1  docs/evidence/3111/R1-eslint-mjs.txt
#       配置 `files` 是否含 mjs + `.mjs` / `.jsx` 金丝雀 no-undef +
#       「去掉 mjs 的配置副本」盲区对照 + 全包 `eslint .` 结果统计
#       → CONFIG_FILES_INCLUDE_MJS / MJS_CANARY_NO_UNDEF / MJS_BLINDSPOT_NO_UNDEF
#         / JSX_CANARY_NO_UNDEF / PKG_LINT_EXIT / PKG_LINT_ERRORS
#         / PKG_LINT_MJS_FILES
#   r2  docs/evidence/3111/R2-postcss-regex.txt
#       `postcss.config.mjs` 转义修复（修后 error=0 / 修前=4 红灯对照）+
#       20 条 selector 语料的 old/new 等价性 + 突变体可判红
#       → POSTCSS_LINT_ERRORS / POSTCSS_PREFIX_LINT_ERRORS / POSTCSS_REGEX_CORPUS
#         / POSTCSS_REGEX_MISMATCH / POSTCSS_REGEX_DETECTOR_MISMATCH
#   r3  docs/evidence/3111/R3-verify3108-coverage.txt
#       重生 `docs/evidence/3108/R5-eslint.txt` 并从产物取覆盖 token +
#       「删掉一条 lint 结果 → 缺失=1」的可判红证明
#       → V3108_R5_EXIT / V3108_LINT_FILES_EXPECTED / V3108_LINT_FILES_COVERED
#         / V3108_LINT_FILES_MISSING / V3108_MJS_CANARY_NO_UNDEF
#         / V3108_LINT_NO_UNDEF / COVERAGE_DROP_DETECTED
#   r4  docs/evidence/3111/R4-docs.txt
#       `AGENTS.md` 强制验证表的 ESLint 命令口径（含 mjs / 无旧口径残留）
#       → AGENTS_LINT_CMD_MJS / AGENTS_STALE_JSJSX_ONLY
#
# 约定（#3046）：
#   * 首行 provenance（verify_lib_provenance），末行 `RESULT: PASS|FAIL`
#     （verify_lib_finish 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * 重命令（eslint）经 scripts/heavy-run.sh（host 锁只覆盖单条命令）。
#   * 每个模式自己写 `docs/evidence/3111/...txt`，调用方不需要重定向。
#   * 覆盖判定的唯一信号是「金丝雀 no-undef 条数」，不是「产物里出现了路径」：
#     flat config 下未被 `files` 匹配的文件照样进 `--format json`（msgs=0），
#     因此看到路径行**不能**证明规则对它生效。
#   * 负例（可执行）：把 `mjs` 从 `files` 移除 → MJS_CANARY_NO_UNDEF=0；
#     删掉任一条 lint 结果 → LINT_FILES_MISSING>0 → COVERAGE_ASSERT: FAIL；
#     命令列回退为 `{js,jsx}` → AGENTS_LINT_CMD_MJS=0 且 AGENTS_STALE_JSJSX_ONLY=1。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="acfbcda1d98a07bbb098252099cd0ec23925c39d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  r1|r2|r3|r4) ;;
  *)
    sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//' >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3111
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

case "$MODE" in
  r1) OUT="$OUT_DIR/R1-eslint-mjs.txt" ;;
  r2) OUT="$OUT_DIR/R2-postcss-regex.txt" ;;
  r3) OUT="$OUT_DIR/R3-verify3108-coverage.txt" ;;
  r4) OUT="$OUT_DIR/R4-docs.txt" ;;
esac

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
# 只在本进程内使用：不要 export，否则子 runner（如 verify-3108.sh）会继承本单的
# fix commit，把它自己的冻结合同 provenance 改成本单 commit。
FIX_REF="${FIX_REF:-HEAD}"

WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-${MODE}-XXXXXX")" || exit 2
trap 'rm -rf "$WORK" "$REPO/frontend-mobile/tmp/canary-blindspot-3111"' EXIT

emit() { verify_lib_emit "$1=$2" || echo "EMIT_FAILED:$1" >&2; }

strip_ansi() { sed -E $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$1"; }

# node22_env — Taro v4 在 Node 24 下报 `module is not defined`；本仓约定 v22。
node22_env() {
  local cand
  for cand in "$HOME"/.nvm/versions/node/v22.*/bin; do
    if [ -x "$cand/node" ]; then export PATH="$cand:$PATH"; break; fi
  done
  node -v 2>/dev/null || echo unknown
}

# 干净 worktree 没有 node_modules（被 gitignore）：复用主工作树已安装的依赖。
ensure_frontend_deps() {
  [ -e "$REPO/frontend-mobile/node_modules" ] && return 0
  local common main
  common="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  main="$(dirname "${common:-/nonexistent}")"
  if [ -d "$main/frontend-mobile/node_modules" ]; then
    ln -s "$main/frontend-mobile/node_modules" "$REPO/frontend-mobile/node_modules" 2>/dev/null && return 0
  fi
  return 1
}

# json_rule_count <json> <ruleId> — messages with the given ruleId.
json_rule_count() {
  local n
  n="$(jq --arg r "$2" '[.[] | .messages[] | select(.ruleId==$r)] | length' "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# json_error_count <json> — messages with severity==2.
json_error_count() {
  local n
  n="$(jq '[.[] | .messages[] | select(.severity==2)] | length' "$1" 2>/dev/null || true)"
  printf '%s\n' "${n:-0}"
}

# json_file_list <json> — one normalized path per record (`/src/...` or
# `/scripts/...`), so `--format json` entries compare with declared LINT_FILES
# regardless of the absolute repo root.
json_file_list() {
  jq -r '.[].filePath' "$1" 2>/dev/null \
    | sed -E 's#^.*/(src|scripts)/#/\1/#' \
    | sort -u
}

# coverage_missing <json...> — declared LINT_FILES absent from the union of the
# given result sets (same normalization as verify-3108.sh r5).
coverage_missing() {
  local expected=0 covered=0 f hit list j
  local -a jsons=("$@")
  list="$WORK/covered-union.txt"
  : > "$list"
  for j in "${jsons[@]}"; do
    [ -s "$j" ] && json_file_list "$j" >> "$list"
  done
  sort -u -o "$list" "$list"
  for f in "${LINT_FILES[@]}"; do
    expected=$((expected + 1))
    hit=0
    if grep -qxF -- "/$f" "$list"; then hit=1; fi
    covered=$((covered + hit))
  done
  printf '%s\n' "$((expected - covered))"
}

# ---------------------------------------------------------------------------
# r1: `.mjs` 是否真的进入规则集（唯一判定 = 金丝雀 no-undef）
# ---------------------------------------------------------------------------
run_r1() {
  local config="$REPO/frontend-mobile/eslint.config.mjs"
  local files_line include_mjs eslint_ver

  files_line="$(grep -nE '^[[:space:]]*files: *\[' "$config" | head -n 1)"
  printf 'CONFIG_FILES_LINE=%s\n' "$files_line"
  include_mjs=0
  case "$files_line" in
    *mjs*) include_mjs=1 ;;
  esac
  emit CONFIG_FILES_INCLUDE_MJS "$include_mjs"

  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit MJS_CANARY_NO_UNDEF 0
    emit MJS_BLINDSPOT_NO_UNDEF 0
    emit JSX_CANARY_NO_UNDEF 0
    emit PKG_LINT_EXIT 2
    emit PKG_LINT_ERRORS -
    emit PKG_LINT_MJS_FILES 0
    return 1
  fi
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
    emit MJS_CANARY_NO_UNDEF 0
    emit MJS_BLINDSPOT_NO_UNDEF 0
    emit JSX_CANARY_NO_UNDEF 0
    emit PKG_LINT_EXIT 2
    emit PKG_LINT_ERRORS -
    emit PKG_LINT_MJS_FILES 0
    return 1
  fi

  eslint_ver="$( cd "$REPO/frontend-mobile" && node22_env >/dev/null && ./node_modules/.bin/eslint --version 2>/dev/null )"
  printf 'ESLINT_VERSION=%s\n' "${eslint_ver:-unknown}"

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null

    CANARY='export const __canary3111 = __canary3111UndefinedIdent;'
    # 1) 修后配置下的 `.mjs` 金丝雀（必须 1）
    printf '%s\n' "$CANARY" | heavy ./node_modules/.bin/eslint --stdin \
      --stdin-filename src/utils/canary-3111.mjs --format json \
      > "$WORK/canary-mjs.json" 2> "$WORK/canary-mjs.err"
    # 2) `.jsx` 金丝雀（必须 1，证明探针本身有效）
    printf '%s\n' "$CANARY" | heavy ./node_modules/.bin/eslint --stdin \
      --stdin-filename src/utils/canary-3111.jsx --format json \
      > "$WORK/canary-jsx.json" 2> "$WORK/canary-jsx.err"

    # 3) 盲区对照：把 `mjs` 从 `files` 移除后同一金丝雀（必须 0）。
    #    临时配置副本只建在 frontend-mobile/ 内（Node 解析依赖时向上查
    #    node_modules），结束即删除（trap + 显式）；金丝雀一律用 `--stdin`，
    #    不在工作树里留下新的 `.mjs`（否则 PKG_LINT_MJS_FILES 会漂）。
    BLIND_DIR="tmp/canary-blindspot-3111"
    rm -rf "$BLIND_DIR"
    mkdir -p "$BLIND_DIR"
    sed 's/\*\.{js,jsx,mjs}/\*.{js,jsx}/' eslint.config.mjs > "$BLIND_DIR/eslint.config.mjs"
    if grep -q 'mjs' "$BLIND_DIR/eslint.config.mjs"; then
      echo "BLINDSPOT_CONFIG_NOT_REDUCED=1"
    else
      echo "BLINDSPOT_CONFIG_NOT_REDUCED=0"
    fi
    (
      cd "$BLIND_DIR" || exit 2
      printf '%s\n' "$CANARY" | heavy ../../node_modules/.bin/eslint --stdin \
        --stdin-filename src/utils/canary-3111.mjs --format json \
        > "$WORK/canary-blindspot.json" 2> "$WORK/canary-blindspot.err"
    )
    rm -rf "$BLIND_DIR"

    # 4) 全包 `eslint .`（= `npm run lint` 的等价命令）
    heavy ./node_modules/.bin/eslint . --format json > "$WORK/eslint-all.json" 2>"$WORK/eslint-all.err"
    printf 'PKG_LINT_EXIT_RAW=%s\n' "$?"
    if [ -s "$WORK/eslint-all.err" ]; then
      strip_ansi "$WORK/eslint-all.err" | tail -5
    fi
  )

  if [ -s "$WORK/canary-mjs.json" ] && jq -e . "$WORK/canary-mjs.json" >/dev/null 2>&1; then
    emit MJS_CANARY_NO_UNDEF "$(json_rule_count "$WORK/canary-mjs.json" no-undef)"
  else
    echo "MISSING_ARTIFACT: canary mjs json" >&2
    emit MJS_CANARY_NO_UNDEF 0
  fi
  if [ -s "$WORK/canary-blindspot.json" ] && jq -e . "$WORK/canary-blindspot.json" >/dev/null 2>&1; then
    emit MJS_BLINDSPOT_NO_UNDEF "$(json_rule_count "$WORK/canary-blindspot.json" no-undef)"
  else
    echo "MISSING_ARTIFACT: canary blindspot json" >&2
    emit MJS_BLINDSPOT_NO_UNDEF -
  fi
  if [ -s "$WORK/canary-jsx.json" ] && jq -e . "$WORK/canary-jsx.json" >/dev/null 2>&1; then
    emit JSX_CANARY_NO_UNDEF "$(json_rule_count "$WORK/canary-jsx.json" no-undef)"
  else
    echo "MISSING_ARTIFACT: canary jsx json" >&2
    emit JSX_CANARY_NO_UNDEF 0
  fi

  if [ -s "$WORK/eslint-all.json" ] && jq -e . "$WORK/eslint-all.json" >/dev/null 2>&1; then
    emit PKG_LINT_ERRORS "$(json_error_count "$WORK/eslint-all.json")"
    emit PKG_LINT_MJS_FILES "$(jq '[.[] | select(.filePath|endswith(".mjs"))] | length' "$WORK/eslint-all.json")"
  else
    echo "MISSING_ARTIFACT: eslint -f json . output" >&2
    emit PKG_LINT_ERRORS -
    emit PKG_LINT_MJS_FILES 0
    emit PKG_LINT_EXIT 2
    return 1
  fi

  # `eslint .` 的 exit 由 error 数决定（存在 severity=2 时 eslint 以 1 退出）。
  if [ "$(json_error_count "$WORK/eslint-all.json")" = "0" ]; then
    emit PKG_LINT_EXIT 0
  else
    emit PKG_LINT_EXIT 1
  fi
  return 0
}

# ---------------------------------------------------------------------------
# r2: postcss 转义修复的语义等价性（旧/新正则对同一语料逐条相等）
# ---------------------------------------------------------------------------
run_r2() {
  local prev_commit base_ref token

  prev_commit="$(git log --format=%H -1 -- frontend-mobile/postcss.config.mjs)"
  base_ref="$(git rev-parse "${prev_commit}^")"
  printf 'POSTCSS_FIX_COMMIT=%s\n' "$prev_commit"
  printf 'POSTCSS_PREFIX_REF=%s\n' "$base_ref"

  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit POSTCSS_LINT_ERRORS 2
    emit POSTCSS_PREFIX_LINT_ERRORS 0
    emit POSTCSS_REGEX_CORPUS 0
    emit POSTCSS_REGEX_MISMATCH -
    emit POSTCSS_REGEX_DETECTOR_MISMATCH -
    return 1
  fi
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
    emit POSTCSS_LINT_ERRORS 2
    emit POSTCSS_PREFIX_LINT_ERRORS 0
    emit POSTCSS_REGEX_CORPUS 0
    emit POSTCSS_REGEX_MISMATCH -
    emit POSTCSS_REGEX_DETECTOR_MISMATCH -
    return 1
  fi

  git show "$base_ref:frontend-mobile/postcss.config.mjs" > "$WORK/postcss.old.mjs"
  cp "$REPO/frontend-mobile/postcss.config.mjs" "$WORK/postcss.new.mjs"
  printf '# --- 提取到的 selector replace 正则 ---\n'
  grep -n 'rule.selector = rule.selector.replace' "$WORK/postcss.old.mjs" | sed 's/^/OLD /'
  grep -n 'rule.selector = rule.selector.replace' "$WORK/postcss.new.mjs" | sed 's/^/NEW /'

  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    # 修后：本文件 error 必须为 0。
    heavy ./node_modules/.bin/eslint postcss.config.mjs --format json \
      > "$WORK/postcss-now.json" 2> "$WORK/postcss-now.err"
    # 修前对照：同文件旧内容经 `--stdin` lint（必须 4 条 no-useless-escape）。
    heavy ./node_modules/.bin/eslint --stdin --stdin-filename postcss.config.mjs \
      --format json < "$WORK/postcss.old.mjs" \
      > "$WORK/postcss-prefix.json" 2> "$WORK/postcss-prefix.err"
  )

  if jq -e . "$WORK/postcss-now.json" >/dev/null 2>&1; then
    emit POSTCSS_LINT_ERRORS "$(json_error_count "$WORK/postcss-now.json")"
  else
    echo "MISSING_ARTIFACT: postcss current lint json" >&2
    emit POSTCSS_LINT_ERRORS -
  fi
  if jq -e . "$WORK/postcss-prefix.json" >/dev/null 2>&1; then
    emit POSTCSS_PREFIX_LINT_ERRORS "$(json_error_count "$WORK/postcss-prefix.json")"
  else
    echo "MISSING_ARTIFACT: postcss prefix lint json" >&2
    emit POSTCSS_PREFIX_LINT_ERRORS -
  fi

  node22_env >/dev/null
  OLD_SRC="$WORK/postcss.old.mjs" NEW_SRC="$WORK/postcss.new.mjs" \
    node "$WORK/regex-3111.mjs" > "$WORK/regex.log" 2>&1
  if [ "$?" -ne 0 ]; then
    cat "$WORK/regex.log"
    emit POSTCSS_REGEX_CORPUS 0
    emit POSTCSS_REGEX_MISMATCH -
    emit POSTCSS_REGEX_DETECTOR_MISMATCH -
    return 1
  fi
  # 只回显非 token 行：token 由 emit 统一输出（同一 token 不得在产物里出现两次）。
  grep -vE '^POSTCSS_REGEX_(CORPUS|MISMATCH|DETECTOR_MISMATCH)=' "$WORK/regex.log" || true
  for token in POSTCSS_REGEX_CORPUS POSTCSS_REGEX_MISMATCH POSTCSS_REGEX_DETECTOR_MISMATCH; do
    emit "$token" "$(grep -oE "^${token}=[0-9]+" "$WORK/regex.log" | tail -n 1 | cut -d= -f2)"
  done
  return 0
}

# ---------------------------------------------------------------------------
# r3: verify-3108.sh 的覆盖断言确实能判红（重生 #3108 的 R5 产物）
# ---------------------------------------------------------------------------
run_r3() {
  local r5_artifact="docs/evidence/3108/R5-eslint.txt" r5_exit token value
  local full_missing dropped_missing

  mkdir -p docs/evidence/3108
  # 先写到临时文件再落盘：直接 `> docs/evidence/3108/R5-eslint.txt` 会在
  # 生成 provenance 之前就把该 tracked 文件截断，`dirty` 会被记成 true（假脏）。
  bash scripts/verify-3108.sh r5 > "$WORK/R5-eslint.txt" 2> "$WORK/verify3108.err"
  r5_exit=$?
  cp "$WORK/R5-eslint.txt" "$r5_artifact"
  if [ -s "$WORK/verify3108.err" ]; then
    strip_ansi "$WORK/verify3108.err" | tail -5
  fi

  printf '# --- regenerated %s (tail) ---\n' "$r5_artifact"
  tail -20 "$r5_artifact"

  emit V3108_R5_EXIT "$r5_exit"
  for token in LINT_FILES_EXPECTED LINT_FILES_COVERED LINT_FILES_MISSING MJS_CANARY_NO_UNDEF LINT_NO_UNDEF; do
    value="$(grep -oE "^${token}=[0-9]+" "$r5_artifact" | tail -n 1 | cut -d= -f2)"
    emit "V3108_${token}" "${value:-0}"
  done

  # 「删掉一条 lint 结果 → 缺失数 > 0」：同一批文件再取一次 JSON 结果集，
  # 用与 verify-3108.sh 相同的覆盖判定分别求 full / dropped 的缺失数。
  if ! ensure_frontend_deps; then
    echo "MISSING_INFRA: frontend-mobile/node_modules missing" >&2
    emit COVERAGE_DROP_DETECTED 0
    return 1
  fi
  if [ ! -x "$REPO/frontend-mobile/node_modules/.bin/eslint" ]; then
    echo "MISSING_INFRA: frontend-mobile/node_modules/.bin/eslint not found" >&2
    emit COVERAGE_DROP_DETECTED 0
    return 1
  fi

  LINT_FILES=(
    src/utils/checkoutSelection.mjs
    src/pages/Cart.jsx
    src/pages/Checkout.jsx
    src/pages-weapp/Checkout.jsx
    scripts/page-smoke/checkout-selection-3108.test.jsx
  )
  (
    cd "$REPO/frontend-mobile" || exit 2
    node22_env >/dev/null
    heavy ./node_modules/.bin/eslint --format json "${LINT_FILES[@]}" \
      > "$WORK/r3-eslint.json" 2>/dev/null
    heavy ./node_modules/.bin/eslint --no-ignore --format json \
      scripts/page-smoke/checkout-selection-3108.test.jsx \
      > "$WORK/r3-eslint-noignore.json" 2>/dev/null
  )
  if ! jq -e . "$WORK/r3-eslint.json" >/dev/null 2>&1; then
    echo "MISSING_ARTIFACT: r3 eslint json" >&2
    emit COVERAGE_DROP_DETECTED 0
    return 1
  fi
  # 合并结果集（每个文件保留一条记录）后再 `del(.[0])`：删掉的正好是
  # 某个文件唯一的 lint 结果，因此「缺失数」必须从 0 变 1。
  jq -s 'add | sort_by(.filePath) | group_by(.filePath) | map(.[-1])' \
    "$WORK/r3-eslint.json" "$WORK/r3-eslint-noignore.json" > "$WORK/r3-union.json" 2>/dev/null
  jq 'del(.[0])' "$WORK/r3-union.json" > "$WORK/r3-union-dropped.json"

  full_missing="$(coverage_missing "$WORK/r3-union.json")"
  dropped_missing="$(coverage_missing "$WORK/r3-union-dropped.json")"
  printf 'COVERAGE_UNION_RECORDS=%s\n' "$(jq 'length' "$WORK/r3-union.json" 2>/dev/null || echo 0)"
  printf 'COVERAGE_FULL_MISSING=%s\n' "$full_missing"
  printf 'COVERAGE_DROPPED_MISSING=%s\n' "$dropped_missing"
  if [ "$full_missing" = "0" ] && [ "${dropped_missing:-0}" -gt 0 ] 2>/dev/null; then
    emit COVERAGE_DROP_DETECTED 1
  else
    emit COVERAGE_DROP_DETECTED 0
  fi
  return 0
}

# ---------------------------------------------------------------------------
# r4: 强制验证表的命令口径
# ---------------------------------------------------------------------------
run_r4() {
  local doc="AGENTS.md" cmd_hits stale_hits

  printf '# --- %s 强制验证表 ESLint 行 ---\n' "$doc"
  grep -nE 'eslint "src/\*\*/\*\.\{js,jsx' "$doc" || true

  cmd_hits="$(grep -oE 'npx eslint "src/\*\*/\*\.\{js,jsx,mjs\}"' "$doc" | grep -c . || true)"
  stale_hits="$(grep -oE 'src/\*\*/\*\.\{js,jsx\}' "$doc" | grep -c . || true)"

  emit AGENTS_LINT_CMD_MJS "${cmd_hits:-0}"
  emit AGENTS_STALE_JSJSX_ONLY "${stale_hits:-0}"
  return 0
}

# ---------------------------------------------------------------------------
# 正则等价性脚本（r2 用）：从旧/新源码各抓 selector replace 的两条正则，
# 对同一语料逐条比较；再把新模式的 `\]` 转义去掉作为突变体，证明检查能判红。
# ---------------------------------------------------------------------------
write_regex_helper() {
  cat > "$WORK/regex-3111.mjs" <<'REGEX_HELPER_EOF'
import fs from 'node:fs'

const RE_LINE = 'rule.selector = rule.selector.replace('

function selectorRegexes(src) {
  const out = []
  for (const line of src.split('\n')) {
    if (!line.includes(RE_LINE)) continue
    const m = line.match(/replace\(\/(.*?)\/([a-z]*),\s*'([^']*)'\)/)
    if (!m) continue
    out.push({ source: m[1], flags: m[2] || 'g', replacement: m[3] })
  }
  return out
}

function applyAll(chain, selector) {
  let out = selector
  for (const r of chain) {
    const re = new RegExp(r.source, r.flags)
    // 替换串只有两种形态：'' 或 '$1'（见 postcss.config.mjs）。
    // 用 split/join 会把 '$1' 当字面量插入，必须走 replace 的函数形式。
    if (r.replacement === '') out = out.replace(re, '')
    else out = out.replace(re, (_m, g1) => (g1 === undefined ? '' : g1))
  }
  return out
}

const corpus = [
  '.\\!w-full',
  '.w-1\\/2',
  '.p-\\[3px\\]',
  '.bg-\\[\\#FDFBF7\\]',
  '.a\\[b\\]\\(c\\)\\.d\\!',
  '.max-h-\\[90vh\\]',
  '.top-\\[calc\\(100\\%-12px\\)\\]',
  '.text-\\[10px\\]',
  '.w-\\[72px\\]',
  '.translate-y-\\[-50\\%\\]',
  '.leading-\\[1\\.4\\]',
  '.z-\\[9999\\]',
  '.h-1\\/3',
  '.top-\\!-1',
  '.bg-\\#FDFBF7',
  '.text-\\#333',
  '.m-1\\/4',
  '.hover\\:opacity-80',
  '.focus\\:outline-none',
  '.p-2\\!',
]

const oldSrc = fs.readFileSync(process.env.OLD_SRC, 'utf8')
const newSrc = fs.readFileSync(process.env.NEW_SRC, 'utf8')
const oldChain = selectorRegexes(oldSrc)
const newChain = selectorRegexes(newSrc)

if (oldChain.length !== 2 || newChain.length !== 2) {
  console.error(`REGEX_CHAIN_UNEXPECTED old=${oldChain.length} new=${newChain.length}`)
  process.exit(1)
}

console.log(`OLD_SELECTOR_REGEXES=${oldChain.map((r) => '/' + r.source + '/' + r.flags).join(' ')}`)
console.log(`NEW_SELECTOR_REGEXES=${newChain.map((r) => '/' + r.source + '/' + r.flags).join(' ')}`)

let mismatch = 0
for (const selector of corpus) {
  const before = applyAll(oldChain, selector)
  const after = applyAll(newChain, selector)
  if (before !== after) {
    mismatch += 1
    console.log(`REGEX_DIFF selector=${JSON.stringify(selector)} old=${JSON.stringify(before)} new=${JSON.stringify(after)}`)
  }
}

// 突变体：去掉新模式里 `\]` 的转义（字符类提前闭合），等价检查必须判红。
const mutantChain = newChain.map((r, i) => {
  if (i !== newChain.length - 1) return r
  return { source: r.source.replace('\\]', ']'), flags: r.flags, replacement: r.replacement }
})
let mutantMismatch = 0
for (const selector of corpus) {
  const before = applyAll(oldChain, selector)
  const mutant = applyAll(mutantChain, selector)
  if (before !== mutant) mutantMismatch += 1
}

console.log(`POSTCSS_REGEX_CORPUS=${corpus.length}`)
console.log(`POSTCSS_REGEX_MISMATCH=${mismatch}`)
console.log(`POSTCSS_REGEX_DETECTOR_MISMATCH=${mutantMismatch}`)
process.exit(0)
REGEX_HELPER_EOF
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------
run_mode() {
  local rc=0
  if ! verify_lib_provenance "$ISSUE"; then
    echo "ERROR: provenance failed (FIX_REF=$FIX_REF)" >&2
    verify_lib_result fail
    return 2
  fi
  printf 'GENERATED_AT_HEAD=%s\n' "$(git rev-parse HEAD)"
  case "$MODE" in
    r1) run_r1 || rc=$? ;;
    r2) run_r2 || rc=$? ;;
    r3) run_r3 || rc=$? ;;
    r4) run_r4 || rc=$? ;;
  esac
  if [ "$rc" -ne 0 ]; then
    echo "MODE_FAILED=$MODE rc=$rc" >&2
    verify_lib_result fail
    return 1
  fi
  verify_lib_finish "$ISSUE"
}

write_regex_helper

run_mode 2>&1 | tee "$OUT"
exit "${PIPESTATUS[0]}"

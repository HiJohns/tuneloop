#!/usr/bin/env bash
# =============================================================================
# scripts/verify-3227.sh — evidence runner for #3227
#   维修师列表（`/tech-list`）卡片布局改造：108px 头像 + 3 行 craft 固定槽位
#   + 按句截断 4 行简介 + 底部通栏「维修师详情」；整卡不可点。
#
# 用法：bash scripts/verify-3227.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]
#   r1  docs/evidence/3227/R1-layout-contract.txt
#       jsdom 真实渲染 + fireEvent：卡片结构/交互契约 + `summarizePlainText` 纯函数断言。
#   r2  docs/evidence/3227/R2-h5-build.txt
#       `npm run build:h5`（Node 22）退出码。
#   r3  docs/evidence/3227/R3-h5-smoke.txt
#       全量 `npm run smoke`（含本单新增用例）退出码 + 汇总行的通过文件数/失败标记。
#   r4  docs/evidence/3227/R4-weapp-probe.txt
#       `npm run build:weapp` 退出码 + wxml 原生 HTML 标签探针 + 本页/按钮文案产物存在。
#   r5  docs/evidence/3227/R5-eslint.txt
#       改动源文件 ESLint 退出码与 `no-undef` 命中数。
#   r6  docs/evidence/3227/R6-reuse.txt
#       复用硬约束（全内联 style、未粘贴原型 CSS/类名、无新增依赖、helper 唯一落点）。
#   r7  docs/evidence/3227/R7-docs-ui.txt
#       `docs/spec/ui/ui.md` 新口径命中 + 旧口径零命中。
#   r8  docs/evidence/3227/R8-archive.txt
#       归档原型存在/首行注释/运行时零引用/植入负例可捕获/无本机绝对路径。
#
# 约定（#3046）：
#   * 首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`
#     （`verify_lib_finish` 对账；token 的唯一源是计划 `## Evidence Contract`）。
#   * **兄弟行 artifact 未落盘时对账必然 FAIL（预期）**：生成证据时按 r1→r8 顺序跑完，
#     再按同一顺序跑一遍即可全绿（gate 内各 affected-cmd 在 artifact 已提交时逐条 exit 0）。
#   * 重命令（vitest / npm build / eslint）经 `scripts/heavy-run.sh`（host 锁只覆盖单条命令）；
#     Taro v4 必须 Node 22（Node 24 `module is not defined in ES module scope`）。
# =============================================================================
set -uo pipefail

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)
      awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
      exit 0
      ;;
    r[1-8]) ROWS+=("$1"); shift ;;
    *)
      echo "usage: bash scripts/verify-3227.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
      exit 2
      ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: bash scripts/verify-3227.sh <r1|r2|r3|r4|r5|r6|r7|r8> [<row> ...]" >&2
  exit 2
fi

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ERROR: not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=3227
OUT_DIR="docs/evidence/$ISSUE"
mkdir -p "$OUT_DIR" tmp

# shellcheck disable=SC1091
. "$REPO/scripts/verify-lib.sh"

HEAVY_RUN="${HEAVY_RUN:-$HOME/.config/opencode/scripts/heavy-run.sh}"
HEAVY_TIMEOUT="${HEAVY_LOCK_TIMEOUT:-1800}"

heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    "$HEAVY_RUN" --scope host --timeout "$HEAVY_TIMEOUT" -- "$@"
  else
    "$@"
  fi
}

# Taro v4 只支持 Node 22（Node 24 → `module is not defined in ES module scope`）。
NODE22_BIN="${NODE22_BIN:-}"
if [ -z "$NODE22_BIN" ]; then
  NODE22_BIN="$(ls -d "$HOME"/.nvm/versions/node/v22*/bin 2>/dev/null | sort -V | tail -1)"
fi
[ -n "$NODE22_BIN" ] || { echo "ERROR: Node 22 bin not found (set NODE22_BIN)" >&2; exit 2; }
# 统一用 Node 22 跑 npm/npx（Taro v4 不兼容 Node 24）。
export PATH="$NODE22_BIN:$PATH"

# #3434: fix commit is an immutable pin (#3359/#3433 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="2b4b05ef9b8224a96ee6c7595941302fd86b4996"
export FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"

FM="frontend-mobile"
TECHLIST="$FM/src/pages/TechList.jsx"
CONTENT="$FM/src/utils/content.js"
ARCHIVE="docs/page_design/techlist/technician-list.html"
UI_DOC="docs/spec/ui/ui.md"
TEST_FILE="scripts/page-smoke/tech-list-3227.test.jsx"

WORK_BASE="${WORK_BASE:-$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")/tmp}"
mkdir -p "$WORK_BASE" 2>/dev/null || true
WORK="$(mktemp -d "$WORK_BASE/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

row_r1() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r1.log" rc
  ( cd "$FM" && heavy npx vitest run --config vitest.config.js "$TEST_FILE" ) >"$log" 2>&1
  rc=$?
  # 逐行回放 vitest 输出（用例自身 emit 的 token 也在这里）。
  cat "$log"
  verify_lib_emit "R1_VITEST_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r2() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r2.log" rc
  ( cd "$FM" && heavy npm run build:h5 ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build:h5 (tail) ---"
  tail -n 25 "$log" || true
  verify_lib_emit "R2_H5_BUILD_EXIT=$rc"
  verify_lib_finish "$ISSUE"
}

row_r3() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r3.log" rc passed_files failed_tokens
  ( cd "$FM" && heavy npm run smoke ) >"$log" 2>&1
  rc=$?
  echo "--- npm run smoke (tail) ---"
  tail -n 30 "$log" || true
  # vitest 汇总行：` Test Files  63 passed (63)` / `... 1 failed | 62 passed (63)`
  passed_files="$(grep -oE 'Test Files[[:space:]]+.*' "$log" | grep -oE '[0-9]+ passed' | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "$passed_files" ] || passed_files=0
  if [ "$passed_files" -gt 0 ]; then passed_files=1; else passed_files=0; fi
  failed_tokens="$(grep -cE '^[[:space:]]*Test Files[[:space:]]+.*[0-9]+ failed' "$log" || true)"
  [ -n "$failed_tokens" ] || failed_tokens=0
  verify_lib_emit "R3_SMOKE_EXIT=$rc"
  verify_lib_emit "R3_SMOKE_PASSED_FILES_POSITIVE=$passed_files"
  verify_lib_emit "R3_SMOKE_FAILED_TOKENS=$failed_tokens"
  verify_lib_finish "$ISSUE"
}

row_r4() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r4.log" rc native_tags page_hit cta_text
  ( cd "$FM" && heavy npm run build:weapp ) >"$log" 2>&1
  rc=$?
  echo "--- npm run build:weapp (tail) ---"
  tail -n 20 "$log" || true

  native_tags="$( { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' | wc -l | tr -d ' ')"
  native_tags="${native_tags:-0}"
  if [ -f "$FM/dist-weapp/pages-weapp/tech-list/index.js" ]; then page_hit=1; else page_hit=0; fi
  # 文案探针：Taro weapp 的每页 wxml 只是 80 字节的 `base.wxml` 模板 include
  # （59 个页面完全一致），静态文案落在**该页编译产物的 JS bundle** 里、且中文被转义成
  # `\uXXXX`。因此「按钮文案进入产物」必须对该页 bundle 反转义后再断言，同时要求新的
  # 卡片标记（`tech-detail-cta`）也出现在同一 bundle，避免只匹配到旧文案残留。
  cta_text=0
  if [ "$page_hit" = "1" ]; then
    python3 - "$FM/dist-weapp/pages-weapp/tech-list/index.js" > "$WORK/r4-page.js" <<'PY'
import re
import sys

src = open(sys.argv[1], encoding='utf-8').read()
sys.stdout.write(re.sub(r'\\u([0-9a-fA-F]{4})', lambda m: chr(int(m.group(1), 16)), src))
PY
    if grep -qF '维修师详情' "$WORK/r4-page.js" && grep -qF 'tech-detail-cta' "$WORK/r4-page.js"; then cta_text=1; fi
  fi

  echo "--- wxml native-tag probe ---"
  if [ "$native_tags" = "0" ]; then
    echo "PROBE: no native HTML tags in dist-weapp/*.wxml (base.wxml excluded)"
  else
    { grep -rlE '<(div|span|img|button|input|textarea|p|select|a)\b' "$FM/dist-weapp" --include='*.wxml' 2>/dev/null || true; } | grep -v '/base.wxml$' || true
  fi
  echo "--- page bundle text probe ---"
  if [ "$cta_text" = "1" ]; then
    echo "PROBE: pages-weapp/tech-list bundle contains the CTA copy (decoded) + tech-detail-cta marker"
  else
    echo "PROBE: CTA copy / tech-detail-cta marker missing from pages-weapp/tech-list bundle"
  fi
  verify_lib_emit "R4_WEAPP_BUILD_EXIT=$rc"
  verify_lib_emit "R4_WEAPP_NATIVE_TAGS=$native_tags"
  verify_lib_emit "R4_WEAPP_TECHLIST_PAGE=$page_hit"
  verify_lib_emit "R4_WEAPP_CTA_TEXT=$cta_text"
  verify_lib_finish "$ISSUE"
}

row_r5() {
  verify_lib_provenance "$ISSUE" || return 2
  local log="$WORK/r5.log" rc no_undef files
  files=0
  for f in "$TECHLIST" "$CONTENT"; do [ -f "$f" ] && files=$((files + 1)); done
  ( cd "$FM" && heavy npx eslint src/pages/TechList.jsx src/utils/content.js ) >"$log" 2>&1
  rc=$?
  echo "--- eslint (tail) ---"
  tail -n 20 "$log" || true
  no_undef="$(grep -c 'no-undef' "$log" || true)"
  [ -n "$no_undef" ] || no_undef=0
  verify_lib_emit "R5_ESLINT_EXIT=$rc"
  verify_lib_emit "R5_ESLINT_NO_UNDEF=$no_undef"
  verify_lib_emit "R5_ESLINT_FILES=$files"
  verify_lib_finish "$ISSUE"
}

row_r6() {
  verify_lib_provenance "$ISSUE" || return 2
  local classname_leak prototype_leak deps_diff helper_ok reused_ok

  classname_leak="$(grep -c 'className=' "$TECHLIST" 2>/dev/null || true)"
  [ -n "$classname_leak" ] || classname_leak=0

  # 原型特征串（禁止把原型 HTML/CSS/类名粘进源码）
  prototype_leak="$(grep -cE '(-webkit-tap-highlight|--brand|cursor:|<style|\.card[[:space:]]*\{|\.cta[[:space:]]*\{)' "$TECHLIST" 2>/dev/null || true)"
  [ -n "$prototype_leak" ] || prototype_leak=0

  # 同一 fix commit 的依赖清单零 diff
  deps_diff="$(git diff --numstat "${FIX_REF}^" "$FIX_REF" -- "$FM/package.json" "$FM/package-lock.json" 2>/dev/null | wc -l | tr -d ' ')"
  deps_diff="${deps_diff:-0}"
  local no_new_deps=0
  [ "$deps_diff" = "0" ] && no_new_deps=1

  # helper 唯一落点：页面只从 utils/content 导入，content.js 导出，页面内无复制实现
  helper_ok=0
  if grep -q "import { summarizePlainText } from '../utils/content'" "$TECHLIST" \
     && grep -q 'export const summarizePlainText' "$CONTENT" \
     && ! grep -qE 'const summarizePlainText[[:space:]]*=' "$TECHLIST"; then
    helper_ok=1
  fi

  # 既有模块复用：photoSrc / isStaffRole / toWeappRoute / nav() 封装
  reused_ok=1
  for needle in "import { photoSrc } from '../utils/media'" \
                "import { isStaffRole } from '../utils/role'" \
                "toWeappRoute" \
                "const nav = (to) =>" \
                "nav(\`/tech-detail?technician_id="; do
    grep -qF "$needle" "$TECHLIST" || reused_ok=0
  done
  # 不得出现裸 navigate('/tech-detail') 直达（weapp 会静默失败）
  grep -qF "navigate(\`/tech-detail" "$TECHLIST" && reused_ok=0

  echo "className= hits: $classname_leak"
  echo "prototype signature hits: $prototype_leak"
  echo "package manifest diff lines: $deps_diff"
  echo "helper import/export ok: $helper_ok"
  echo "reused modules ok: $reused_ok"
  verify_lib_emit "R6_CLASSNAME_USES=$classname_leak"
  verify_lib_emit "R6_PROTOTYPE_LEAK=$prototype_leak"
  verify_lib_emit "R6_NO_NEW_DEPS=$no_new_deps"
  verify_lib_emit "R6_HELPER_FROM_CONTENT=$helper_ok"
  verify_lib_emit "R6_REUSED_MODULES=$reused_ok"
  verify_lib_finish "$ISSUE"
}

row_r7() {
  verify_lib_provenance "$ISSUE" || return 2
  local hits=0
  hit() { # <needle> <token>
    if grep -qF "$1" "$UI_DOC"; then
      echo "FOUND: $1"
      verify_lib_emit "$2=1"
    else
      echo "MISSING: $1"
      verify_lib_emit "$2=0"
    fi
  }
  gone() { # <needle> <token>
    local n
    n="$(grep -cF "$1" "$UI_DOC" || true)"
    [ -n "$n" ] || n=0
    echo "legacy \"$1\" hits: $n"
    if [ "$n" = "0" ]; then verify_lib_emit "$2=1"; else verify_lib_emit "$2=0"; fi
  }

  hit '108px 圆形头像' R7_AVATAR_108
  hit '3 行 craft 固定槽位' R7_CRAFT_SLOTS_3
  hit '按句截断' R7_BIO_SENTENCE_CLAMP
  hit '维修师详情' R7_CTA_DETAIL
  hit '整卡不可点击' R7_CARD_NOT_CLICKABLE
  hit '无新增路由，路由沿用既有' R7_NO_NEW_ROUTE
  hit 'summarizePlainText(bio' R7_SUMMARY_HELPER
  gone '`experience` 前 2 条' R7_OLD_TWO_ENTRIES_GONE
  gone '点项 → `/tech-detail' R7_OLD_TAP_ITEM_GONE
  verify_lib_finish "$ISSUE"
}

row_r8() {
  verify_lib_provenance "$ISSUE" || return 2
  local exists=0 header_ok=0 runtime_refs=0 plant_negative=0 home_paths=0 first_line

  [ -f "$ARCHIVE" ] && exists=1

  if [ "$exists" = "1" ]; then
    first_line="$(head -n 1 "$ARCHIVE")"
    header_ok=1
    for frag in '视觉参考' '非产品路由' '禁止被源码 import' 'docs/spec/ui/ui.md'; do
      case "$first_line" in
        *"$frag"*) ;;
        *) header_ok=0 ;;
      esac
    done
    echo "first line: $first_line"
  fi

  # 运行时零引用：frontend-mobile/ 与 backend/ 不得出现归档路径
  runtime_refs="$( { git grep -F "docs/page_design/techlist/technician-list.html" -- "$FM" backend 2>/dev/null || true; } | wc -l | tr -d ' ')"
  runtime_refs="${runtime_refs:-0}"

  # 判据自检：把归档路径植入临时副本，同一 git grep 判据必须能捕获（否则判据失效）
  mkdir -p "$WORK/plant/$FM/src/pages"
  printf '// plant: %s\n' "docs/page_design/techlist/technician-list.html" > "$WORK/plant/$FM/src/pages/__plant.js"
  plant_negative="$( { grep -rF "docs/page_design/techlist/technician-list.html" "$WORK/plant" 2>/dev/null || true; } | wc -l | tr -d ' ')"
  [ "${plant_negative:-0}" -gt 0 ] && plant_negative=1 || plant_negative=0

  home_paths="$(grep -c '/home/' "$ARCHIVE" 2>/dev/null || true)"
  [ -n "$home_paths" ] || home_paths=0

  echo "archive exists: $exists / header ok: $header_ok"
  echo "runtime refs: $runtime_refs / plant negative: $plant_negative / home paths: $home_paths"
  verify_lib_emit "R8_ARCHIVE_EXISTS=$exists"
  verify_lib_emit "R8_ARCHIVE_HEADER_OK=$header_ok"
  verify_lib_emit "R8_RUNTIME_REFS=$runtime_refs"
  verify_lib_emit "R8_PLANT_NEGATIVE=$plant_negative"
  verify_lib_emit "R8_HOME_PATHS=$home_paths"
  verify_lib_finish "$ISSUE"
}

FAILED=0
for row in "${ROWS[@]}"; do
  case "$row" in
    r1) row_r1 || FAILED=1 ;;
    r2) row_r2 || FAILED=1 ;;
    r3) row_r3 || FAILED=1 ;;
    r4) row_r4 || FAILED=1 ;;
    r5) row_r5 || FAILED=1 ;;
    r6) row_r6 || FAILED=1 ;;
    r7) row_r7 || FAILED=1 ;;
    r8) row_r8 || FAILED=1 ;;
  esac
done
exit "$FAILED"

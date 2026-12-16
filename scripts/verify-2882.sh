#!/usr/bin/env bash
# =============================================================================
# scripts/verify-2882.sh — 证据执行器（#2882 / #2863 S6 文档收口）
#
# 口径（Accepted Plan Rev 3）：
#   B1..B3  docs/spec/api/api.md 三处口径收窄（§1.3 / §5.5.1 / §14.4）
#   B4      docs/ops/bind-handwritten-baseline.txt 终态快照（派生式，不改闸门）
#
# 用法：bash scripts/verify-2882.sh <gen-baseline|r1|r2|r3|r4>
#   gen-baseline 读 origin/develop 冻结行集合 + `scan-bind-code.sh --report` 的 OK 行，
#                派生终态基线并写盘（幂等：同输入逐字节一致）
#   r1  docs/evidence/2882/R1-section-1.3.txt        §1.3 例外段删除 + 收口说明
#   r2  docs/evidence/2882/R2-section-5.5.1.txt      §5.5.1 示例改为 40002 + 称呼表派生文案
#   r3  docs/evidence/2882/R3-section-14.4.txt       §14.4 两行口径收窄
#   r4  docs/evidence/2882/R4-baseline-terminal.txt  基线终态 + 闸门绿 + 产品文档无残留 + 2 条闸门负例
#
# 产物首行 provenance（`# build=… # commit=… # dirty=…`），末行 `RESULT: PASS|FAIL`。
# 本脚本只做「读取 + 断言 + 数据派生」：判红口径仍由 grep / 闸门（scan-bind-code.sh）承担（D5）。
# =============================================================================
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="3061855d1b3a2f9f7025f90071be3604604529b0"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }

MODE="${1:-}"
case "$MODE" in
  gen-baseline|r1|r2|r3|r4) ;;
  *)
    echo "usage: $0 <gen-baseline|r1|r2|r3|r4>" >&2
    exit 2
    ;;
esac

REPO="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "not a git repository" >&2; exit 2; }
cd "$REPO" || exit 2

ISSUE=2882
DOC="docs/spec/api/api.md"
BASELINE="docs/ops/bind-handwritten-baseline.txt"
BINDMSG="backend/bindmsg/bindmsg.go"
SCANNER="scripts/scan-bind-code.sh"
BASE_REF="${BASE_REF:-origin/develop}"
EVIDENCE_DIR="docs/evidence/$ISSUE"
mkdir -p "$EVIDENCE_DIR" tmp || exit 2
WORK="$(mktemp -d "$REPO/tmp/verify-$ISSUE-XXXXXX")" || exit 2
trap 'rm -rf "$WORK"' EXIT

HEAD_SHA="$(git rev-parse HEAD)"
if [ -z "${FIX_REF:-}" ]; then
  FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"
fi
FIX_SHA="$(git rev-parse "${FIX_REF:-HEAD}")"
git merge-base --is-ancestor "$FIX_SHA" "$HEAD_SHA" || { echo "FATAL: FIX_REF not ancestor of HEAD" >&2; exit 3; }
FIX_SHORT="$(git rev-parse --short "$FIX_SHA")"
DIRTY=false
[ -n "$(git status --porcelain --untracked-files=no -- . ":(exclude)$EVIDENCE_DIR")" ] && DIRTY=true
PROV="# build=1.0.$FIX_SHORT # commit=$FIX_SHA # dirty=$DIRTY"

FAIL=0
tok() { printf '%s=%s\n' "$1" "$2"; }
fail() { printf 'FAIL: %s\n' "$1"; FAIL=1; }
expect() { # name actual expected
  if [ "$2" != "$3" ]; then fail "$1 expected=$3 actual=$2"; fi
}
finish() {
  if [ "$FAIL" = "0" ]; then
    echo "RESULT: PASS"
    exit 0
  fi
  echo "RESULT: FAIL"
  exit 1
}

count_lines() { # file -> count
  local n
  n="$(wc -l < "$1" 2>/dev/null | tr -d ' ')"
  echo "${n:-0}"
}

baseline_data_rows() { # path -> data rows (no comments/blank)
  awk '!/^#/ && NF' "$1" 2>/dev/null
}

# ── 终态基线派生（B4）────────────────────────────────────────────────────────
# 行集合 = $BASE_REF 冻结基线（锚点集与顺序不变，D9）；class/code/line 取 --report 的 OK 行。
derive_baseline() { # <target-path>
  local target="$1" report="$WORK/report.tsv" ok="$WORK/ok.tsv" frozen="$WORK/frozen.txt"
  local missing=0 hw_sites hw_ok hw_allow hw_mixed hw_pure hw_unhandled violation

  bash "$SCANNER" --report > "$report" 2>&1 || true
  sed -n -E 's/^OK: ([^ ]+) line=([0-9]+) code=([0-9]+)$/\1\t\2\t\3/p' "$report" > "$ok"
  git show "$BASE_REF:$BASELINE" | awk -F'\t' '!/^#/ && NF{print $1}' > "$frozen"

  local a
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    grep -qF "$a"$'\t' "$ok" || { echo "MISSING_OK: $a"; missing=$((missing + 1)); }
  done < "$frozen"
  [ "$missing" -eq 0 ] || return 1
  [ -s "$frozen" ] || return 1

  derive_metric() { grep -m1 "^$1=" "$report" | cut -d= -f2; }
  hw_sites="$(derive_metric HANDWRITTEN_BIND_SITES)"
  hw_ok="$(derive_metric HANDWRITTEN_OK)"
  hw_allow="$(derive_metric HANDWRITTEN_ALLOWLISTED)"
  hw_mixed="$(derive_metric HANDWRITTEN_MIXED)"
  hw_pure="$(derive_metric HANDWRITTEN_PURE)"
  hw_unhandled="$(derive_metric HANDWRITTEN_UNHANDLED)"
  violation="$(derive_metric VIOLATION)"

  {
    cat <<HEADER
# bind-handwritten-baseline.txt — 手写绑定分支冻结基线（#2877 S1 / Rev.2）
#
# 终态快照（#2863 S6 / #2882）：S2–S5 迁移完成后手写绑定分支全部走 \`bindmsg\` 出口，
# HANDWRITTEN_BIND_SITES=${hw_sites} / HANDWRITTEN_OK=${hw_ok} / HANDWRITTEN_ALLOWLISTED=${hw_allow} /
# HANDWRITTEN_MIXED=${hw_mixed} / HANDWRITTEN_PURE=${hw_pure} / HANDWRITTEN_UNHANDLED=${hw_unhandled} / VIOLATION=${violation}；
# 新增手写分支由 scripts/scan-bind-code.sh 的 HANDWRITTEN_NEW / VIOLATION 判红（本文件是终态参照）。
#
# 生成方式（#2882 B4，派生式）：行集合 = origin/develop 冻结基线（锚点集与顺序不变，D9）；
# class/code/line 由 \`bash scripts/scan-bind-code.sh --report\` 的 \`OK:\` 行派生
# （\`bash scripts/verify-2882.sh gen-baseline\`）。终态下 \`--write-baseline\` 为 no-op
# （写盘分支只在仍有未迁移站点时进入），闸门能力缺口见 #3037。
#
# 格式：<file:func>	<class>	code=<n>	line=<n>
#   file  相对 backend/handlers 的文件名；func 为最近的前置 func 声明名
#   class §3.2 分类（终态全为 COMPLIANT_BINDMSG）
#   code  该分支内的响应码，code=0 表示分支内无响应码（静默吞错）
#   line  生成时行号，仅作参考，不参与断言
#
# #2951：88 → 87 是「站点消失（backend/handlers/user.go 的未接线 mock SyncUser 被删除）」，
# 不是 S2–S5 的迁移；scripts/scan-bind-code.sh 的 bootstrap 模板仍写 S1 时点的 88，
# 日后重新生成基线须以本文件实测行数为准（#2882 D2）。
#
# 工具盲区（改闸门前必读）：
#   1. 丢弃式调用（_ = c.ShouldBindJSON）后紧跟的 db 错误分支不是绑定分支（伪附）。
#   2. 绑定抽到 helper 后 err 分支不在 handler 本体 → 锚点消失 → BASELINE_MISS 判红。
#   3. 只看「是否走 bindmsg + 码是否 40002」，文案语义不在本闸范围。
#   4. 只扫 backend/handlers（BIND_SCAN_ROOT 可覆盖）。
#   5. 多行 condition 按 \`{\` 之前的完整条件文本判定 mixed。
HEADER
    awk -F'\t' 'NR==FNR{line[$1]=$2; code[$1]=$3; next}
                NF{printf "%s\tCOMPLIANT_BINDMSG\tcode=%s\tline=%s\n", $1, code[$1], line[$1]}' \
      "$ok" "$frozen"
  } > "$target"

  [ -s "$target" ] || return 1
  return 0
}

# ── r1：§1.3 例外段删除 + 全量口径 + 收口说明 ─────────────────────────────────
run_r1() {
  echo "$PROV"
  [ -f "$DOC" ] || { fail "doc-missing:$DOC"; finish; }

  # 修前快照（artifact：api-md-before.txt）
  {
    echo "$PROV"
    git show "$BASE_REF:$DOC"
  } > "$EVIDENCE_DIR/api-md-before.txt"

  tok EXCEPTION_SENTENCES "$(grep -c '已知存量例外' "$DOC" || true)"

  local para
  para="$(grep -F '请求体绑定失败（#2603）' "$DOC" | head -1)"
  local no_exception=0 closure=0 metrics=0
  case "$para" in *无例外*) no_exception=1 ;; esac
  case "$para" in
    *'#2863'*)
      case "$para" in *收口*) closure=1 ;; esac
      ;;
  esac
  case "$para" in *HANDWRITTEN_OK*) metrics=1 ;; esac
  tok NO_EXCEPTION_CLAIM "$no_exception"
  tok CLOSURE_REF "$closure"
  tok GATE_METRICS_NAMED "$metrics"

  git diff -U0 "$BASE_REF" -- "$DOC" > "$WORK/doc.diff"
  sed -n 's/^-\([^-].*\)$/\1/p' "$WORK/doc.diff" > "$WORK/removed.txt"
  sed -n 's/^+\([^+].*\)$/\1/p' "$WORK/doc.diff" > "$WORK/added.txt"

  local removed outside=0 added added_ok=0 anchor
  removed="$(count_lines "$WORK/removed.txt")"
  while IFS= read -r line; do
    case "$line" in
      *'尚未迁移到 `bindmsg` 的手写绑定分支'*|\
      *"Field validation for 'CategoryID'"*|\
      *'未迁移到 `bindmsg` 的手写绑定分支现仍用本码'*|\
      *'手写绑定分支的例外与收敛见 #2863'*) ;;
      *) outside=$((outside + 1)) ;;
    esac
  done < "$WORK/removed.txt"
  added="$(count_lines "$WORK/added.txt")"
  if [ "$added" -ge 4 ] && [ "$added" -le 8 ]; then
    added_ok=1
    while IFS= read -r line; do
      case "$line" in
        *无例外*|*'#2863'*|*收口*|*HANDWRITTEN_OK*|*40001*|*40002*|*'分类不能为空'*|*非绑定*) ;;
        *) added_ok=0 ;;
      esac
    done < "$WORK/added.txt"
  fi
  tok DIFF_REMOVED_LINES "$removed"
  tok DIFF_REMOVED_OUTSIDE_SCOPE "$outside"
  tok DIFF_ADDED_LINES_OK "$added_ok"

  for anchor in '尚未迁移到 `bindmsg` 的手写绑定分支' \
                "Field validation for 'CategoryID'" \
                '未迁移到 `bindmsg` 的手写绑定分支现仍用本码' \
                '手写绑定分支的例外与收敛见 #2863'; do
    grep -qF "$anchor" "$WORK/removed.txt" || fail "anchor-not-removed:$anchor"
  done

  expect EXCEPTION_SENTENCES "$(grep -c '已知存量例外' "$DOC" || true)" 0
  expect NO_EXCEPTION_CLAIM "$no_exception" 1
  expect CLOSURE_REF "$closure" 1
  expect GATE_METRICS_NAMED "$metrics" 1
  expect DIFF_REMOVED_LINES "$removed" 4
  expect DIFF_REMOVED_OUTSIDE_SCOPE "$outside" 0
  expect DIFF_ADDED_LINES_OK "$added_ok" 1
  finish
}

# ── r2：§5.5.1 示例改为 40002 + 称呼表派生文案 ────────────────────────────────
run_r2() {
  echo "$PROV"
  local precondition=0 label block="$WORK/block-551.txt"
  [ -f "$DOC" ] || precondition=1
  [ -f "$BINDMSG" ] || precondition=1
  label="$(grep -oE '^[[:space:]]*"category_id":[[:space:]]*"[^"]+"' "$BINDMSG" 2>/dev/null \
           | head -1 | sed -E 's/.*":[[:space:]]*"([^"]+)"/\1/')"
  [ -n "$label" ] || precondition=1
  awk '/^### 5\.5\.1 /{f=1; next} f && /^### /{exit} f' "$DOC" > "$block" 2>/dev/null || true
  [ -s "$block" ] || precondition=1
  tok PRECONDITION_FAIL "$precondition"

  local old_example new_example pending equals=0 ascii=0 expected
  old_example="$(grep -cE '40001.*CategoryID|CategoryID.*40001' "$block" 2>/dev/null || true)"
  new_example="$(grep -c '"code": 40002' "$block" 2>/dev/null || true)"
  pending="$(grep -c '待 #2863 收敛' "$block" 2>/dev/null || true)"
  expected="参数不合法：${label}不能为空"
  grep -qF "\"message\": \"$expected\"" "$block" 2>/dev/null && equals=1
  [ -n "$label" ] && printf '%s' "$label" | grep -q '[A-Za-z]' && ascii=1

  tok CREATE_INSTRUMENT_40001_EXAMPLE "$old_example"
  tok CREATE_INSTRUMENT_EXAMPLE_40002 "$new_example"
  tok PENDING_2863_COMMENT "$pending"
  tok EXAMPLE_EQUALS_TABLE "$equals"
  tok CATEGORY_LABEL_ASCII "$ascii"

  expect PRECONDITION_FAIL "$precondition" 0
  expect CREATE_INSTRUMENT_40001_EXAMPLE "$old_example" 0
  expect CREATE_INSTRUMENT_EXAMPLE_40002 "$new_example" 1
  expect PENDING_2863_COMMENT "$pending" 0
  expect EXAMPLE_EQUALS_TABLE "$equals" 1
  expect CATEGORY_LABEL_ASCII "$ascii" 0
  finish
}

# ── r3：§14.4 错误码表两行口径收窄 ───────────────────────────────────────────
run_r3() {
  echo "$PROV"
  [ -f "$DOC" ] || { fail "doc-missing:$DOC"; finish; }
  local block="$WORK/block-144.txt" row1 row2
  awk '/^### 14\.4 /{f=1; next} f && /^### /{exit} f' "$DOC" > "$block" 2>/dev/null || true
  [ -s "$block" ] || fail "section-14.4-missing"
  row1="$(grep -E '^\| 40001 \|' "$block" | head -1)"
  row2="$(grep -E '^\| 40002 \|' "$block" | head -1)"

  local r1_bind=0 r1_nonbind=0 r2_exc=0 r2_no=0 rows
  r1_bind="$(printf '%s' "$row1" | grep -o '手写绑定' | wc -l | tr -d ' ')"
  case "$row1" in *非绑定*) r1_nonbind=1 ;; esac
  r2_exc="$(printf '%s' "$row2" | grep -oE '手写绑定|例外与收敛' | wc -l | tr -d ' ')"
  case "$row2" in *无例外*) r2_no=1 ;; esac
  rows="$(grep -cE '^\| 400(01|02) \|' "$block" 2>/dev/null || true)"

  tok ROW_40001_BINDING_MENTION "$r1_bind"
  tok ROW_40001_NONBINDING_CLAIM "$r1_nonbind"
  tok ROW_40002_EXCEPTION_MENTION "$r2_exc"
  tok ROW_40002_NO_EXCEPTION "$r2_no"
  tok ROW_COUNT_40001_40002 "$rows"

  expect ROW_40001_BINDING_MENTION "$r1_bind" 0
  expect ROW_40001_NONBINDING_CLAIM "$r1_nonbind" 1
  expect ROW_40002_EXCEPTION_MENTION "$r2_exc" 0
  expect ROW_40002_NO_EXCEPTION "$r2_no" 1
  expect ROW_COUNT_40001_40002 "$rows" 2
  finish
}

# ── r4：基线终态 + 闸门绿 + 产品文档无残留 + 2 条闸门负例 ─────────────────────
run_r4() {
  echo "$PROV"
  local precondition=0
  local report="$WORK/report.txt" check="$WORK/check.txt"
  local frozen="$WORK/frozen.txt" ok="$WORK/ok.tsv"

  [ -f "$DOC" ] || precondition=1
  [ -f "$BASELINE" ] || precondition=1
  bash "$SCANNER" --report > "$report" 2>&1 || true
  sed -n -E 's/^OK: ([^ ]+) line=([0-9]+) code=([0-9]+)$/\1\t\2\t\3/p' "$report" > "$ok"
  for k in HANDWRITTEN_BIND_SITES HANDWRITTEN_OK HANDWRITTEN_ALLOWLISTED; do
    grep -q "^$k=" "$report" || precondition=1
  done
  git show "$BASE_REF:$BASELINE" | awk -F'\t' '!/^#/ && NF{print $1}' > "$frozen"
  local frozen_rows
  frozen_rows="$(count_lines "$frozen")"
  [ "$frozen_rows" = "87" ] || precondition=1
  local a
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    grep -qF "$a"$'\t' "$ok" || precondition=1
  done < "$frozen"
  grep -qE '^[[:space:]]*"category_id":[[:space:]]*"[^"]+"' "$BINDMSG" 2>/dev/null || precondition=1

  bash "$SCANNER" --check > "$check" 2>&1
  local scan_rc=$?
  [ "$scan_rc" = "0" ] || precondition=1
  tok PRECONDITION_FAIL "$precondition"

  metric() { grep -m1 "^$1=" "$2" | cut -d= -f2; }
  local violation unresolved anchor_miss baseline_miss baseline_diff
  local hw_sites hw_ok hw_allow
  violation="$(metric VIOLATION "$check")"
  unresolved="$(metric UNRESOLVED "$check")"
  anchor_miss="$(metric ANCHOR_MISS "$check")"
  baseline_miss="$(metric BASELINE_MISS "$check")"
  baseline_diff="$(metric BASELINE_DIFF "$check")"
  hw_sites="$(metric HANDWRITTEN_BIND_SITES "$check")"
  hw_ok="$(metric HANDWRITTEN_OK "$check")"
  hw_allow="$(metric HANDWRITTEN_ALLOWLISTED "$check")"

  # 修前基线分布（artifact：baseline-before.txt）
  {
    echo "$PROV"
    git show "$BASE_REF:$BASELINE" | awk -F'\t' '!/^#/ && NF{c[$2]++} END{for (k in c) printf "BEFORE_CLASS %s=%d\n", k, c[k]}' | sort
    git show "$BASE_REF:$BASELINE" | awk -F'\t' '!/^#/ && NF' | wc -l | tr -d ' ' | sed 's/^/BEFORE_ROWS=/'
  } > "$EVIDENCE_DIR/baseline-before.txt"

  local baseline_rows class_terminal=1 header_terminal=0 anchors_frozen=1 identity=0
  local regen="$WORK/regen.txt" regen_diff no_paste residue neg_miss neg_class
  baseline_rows="$(baseline_data_rows "$BASELINE" | count_lines /dev/stdin)"

  baseline_data_rows "$BASELINE" | awk -F'\t' 'NF && $2 != "COMPLIANT_BINDMSG" {print "NON_TERMINAL_CLASS: "$1" "$2}' > "$WORK/non-terminal.txt"
  [ -s "$WORK/non-terminal.txt" ] && class_terminal=0
  grep -q '终态快照' "$BASELINE" && header_terminal=1

  baseline_data_rows "$BASELINE" | awk -F'\t' 'NF{print $1}' | sort > "$WORK/committed-anchors.txt"
  sort "$frozen" > "$WORK/frozen-anchors.txt"
  diff -q "$WORK/committed-anchors.txt" "$WORK/frozen-anchors.txt" >/dev/null 2>&1 || anchors_frozen=0
  [ "$baseline_rows" = "$frozen_rows" ] || anchors_frozen=0

  [ $((hw_ok + hw_allow)) = "$hw_sites" ] && identity=1

  derive_baseline "$regen" > "$WORK/regen.out" 2>&1 || true
  regen_diff="$(diff "$regen" "$BASELINE" 2>/dev/null | grep -c '^[<>]' || true)"
  [ -n "$regen_diff" ] || regen_diff=1

  no_paste=1
  baseline_data_rows "$BASELINE" | grep -q '^OK: ' && no_paste=0

  residue="$(grep -rn '已知存量例外' docs/spec docs/ops docs/topics docs/cases README.md 2>/dev/null | wc -l | tr -d ' ')"

  # 负例 1：删 1 行（扫描根副本里消失一个站点）→ 基线锚点失踪 → BASELINE_MISS 判红 exit 1
  mkdir -p "$WORK/neg/backend"
  cp -a backend/handlers "$WORK/neg/backend/handlers" 2>/dev/null || true
  local first_anchor first_file bind_line
  first_anchor="$(head -1 "$frozen")"
  first_file="$(printf '%s' "$first_anchor" | cut -d: -f1)"
  bind_line="$(grep -n 'c\.ShouldBind' "$WORK/neg/backend/handlers/$first_file" 2>/dev/null | head -1 | cut -d: -f1)"
  if [ -n "$bind_line" ]; then
    sed -i "${bind_line}d" "$WORK/neg/backend/handlers/$first_file"
    BIND_SCAN_ROOT="$WORK/neg" BIND_BASELINE_FILE="$BASELINE" bash "$SCANNER" --check > "$WORK/neg-miss.txt" 2>&1
    neg_miss=$?
  else
    neg_miss=99
  fi

  # 负例 2：改 1 行 class（基线副本）→ BASELINE_DIFF=1
  awk -F'\t' 'BEGIN{OFS="\t"} /^#/{print; next} NF && !done{$2="VIOLATION_PURE"; done=1; print; next} NF{print}' \
    "$BASELINE" > "$WORK/neg-class.txt"
  BIND_BASELINE_FILE="$WORK/neg-class.txt" bash "$SCANNER" --check > "$WORK/neg-class-out.txt" 2>&1 || true
  neg_class="$(metric BASELINE_DIFF "$WORK/neg-class-out.txt")"

  tok VIOLATION "$violation"
  tok UNRESOLVED "$unresolved"
  tok ANCHOR_MISS "$anchor_miss"
  tok BASELINE_MISS "$baseline_miss"
  tok BASELINE_DIFF "$baseline_diff"
  tok BASELINE_ROWS "$baseline_rows"
  tok HANDWRITTEN_BIND_SITES "$hw_sites"
  tok IDENTITY_OK "$identity"
  tok BASELINE_HEADER_TERMINAL "$header_terminal"
  tok BASELINE_CLASS_TERMINAL "$class_terminal"
  tok BASELINE_ANCHORS_FROZEN "$anchors_frozen"
  tok BASELINE_REGEN_DIFF "$regen_diff"
  tok NO_REPORT_PASTE "$no_paste"
  tok PRODUCT_DOC_RESIDUE "$residue"
  tok RESIDUE_SCOPE product-docs
  tok NEG_BASELINE_MISS_RC "$neg_miss"
  tok NEG_CLASS_DRIFT_DIFF "$neg_class"
  tok SCAN_EXIT "$scan_rc"

  expect VIOLATION "$violation" 0
  expect UNRESOLVED "$unresolved" 0
  expect ANCHOR_MISS "$anchor_miss" 0
  expect BASELINE_MISS "$baseline_miss" 0
  expect BASELINE_DIFF "$baseline_diff" 0
  expect BASELINE_ROWS "$baseline_rows" 87
  expect HANDWRITTEN_BIND_SITES "$hw_sites" 87
  expect IDENTITY_OK "$identity" 1
  expect BASELINE_HEADER_TERMINAL "$header_terminal" 1
  expect BASELINE_CLASS_TERMINAL "$class_terminal" 1
  expect BASELINE_ANCHORS_FROZEN "$anchors_frozen" 1
  expect BASELINE_REGEN_DIFF "$regen_diff" 0
  expect NO_REPORT_PASTE "$no_paste" 1
  expect PRODUCT_DOC_RESIDUE "$residue" 0
  expect NEG_BASELINE_MISS_RC "$neg_miss" 1
  expect NEG_CLASS_DRIFT_DIFF "$neg_class" 1
  expect SCAN_EXIT "$scan_rc" 0
  finish
}

case "$MODE" in
  gen-baseline)
    echo "$PROV"
    if derive_baseline "$BASELINE" > "$WORK/gen.out" 2>&1; then
      tok BASELINE_WRITTEN 1
      tok BASELINE_ROWS "$(baseline_data_rows "$BASELINE" | count_lines /dev/stdin)"
      finish
    fi
    cat "$WORK/gen.out"
    tok BASELINE_WRITTEN 0
    fail "derive-baseline"
    finish
    ;;
  r1) run_r1 ;;
  r2) run_r2 ;;
  r3) run_r3 ;;
  r4) run_r4 ;;
esac

#!/usr/bin/env bash
# verify-2827.sh — Evidence Contract executor for #2827 (P2-4 ASCII 文案收口).
#
# 用法：bash scripts/verify-2827.sh <r1|r2|r3|r4|r5> [<row> ...]
#
#   r1 → docs/evidence/2827/R1-scan.txt        改前/改后 ASCII 计数 + --check
#   r2 → docs/evidence/2827/R2-tests.txt       受影响用例回归（含 §2 翻转点）
#   r3 → docs/evidence/2827/R3-build.txt       go build ./... + 编译冒烟
#   r4 → docs/evidence/2827/R4-baseline.txt    基线只删不增 + 豁免键保留
#   r5 → docs/evidence/2827/R5-scope-doc.txt   P2 范围文档（全集/冻结/零命中）
#
# #3093：r4 的「当前基线」与 r5 的重算输入都 pin 到 #2827 fix commit 快照
# （FROZEN_PIN_COMMIT 可覆盖）；pin 不可解析即 FAIL，禁止回落工作树。
# EVIDENCE_DIR 可重定向产物目录（默认 docs/evidence/2827 不变）。
#
# 产物首行 provenance：`# build=1.0.<fix短码> # commit=<fix完整哈希> # dirty=false`
# 重命令（go build/go test）经 ~/.config/opencode/scripts/heavy-run.sh（host 锁，#2651）。
# 本机 /tmp 是 3.8G tmpfs：TMPDIR/GOCACHE 默认放 $HOME。
set -uo pipefail
# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。
FIX_COMMIT_PIN="158b2f2ce227c400eeaba26e5d501dff67ffe37d"
git rev-parse --verify "${FIX_COMMIT_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_COMMIT_PIN not resolvable: $FIX_COMMIT_PIN" >&2; exit 2; }
FIX_FIRST_PIN="427b66f09a6aeaed133529399da45719924f6ad0"
git rev-parse --verify "${FIX_FIRST_PIN}^{commit}" >/dev/null 2>&1 || { echo "ERROR: FIX_FIRST_PIN not resolvable: $FIX_FIRST_PIN" >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

ISSUE=2827
# #3093: let a caller redirect the evidence directory (default unchanged: docs/evidence/2827).
EDIR="${EVIDENCE_DIR:-docs/evidence/$ISSUE}"
TMP="$ROOT/tmp/evidence-$ISSUE"

ROWS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,18p' "${BASH_SOURCE[0]}"; exit 0 ;;
    r[1-5]) ROWS+=("$1"); shift ;;
    *) echo "usage: $0 <r1..r5> [<row> ...]" >&2; exit 2 ;;
  esac
done
if [ "${#ROWS[@]}" -eq 0 ]; then
  echo "usage: $0 <r1..r5> [<row> ...]" >&2
  exit 2
fi

mkdir -p "$EDIR" "$TMP" || exit 2
export TMPDIR="${TMPDIR:-$HOME/.cache/gobuild-$ISSUE}"
export GOTMPDIR="${GOTMPDIR:-$TMPDIR}"
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
mkdir -p "$TMPDIR" "$GOCACHE" || exit 2

SCANNER="scripts/scan-ascii-messages.sh"
BASELINE="docs/ops/ascii-message-baseline.txt"
SCOPE_DOC="docs/ops/ascii-message-scope.md"
HEAVY_RUN="$HOME/.config/opencode/scripts/heavy-run.sh"

BATCH_FILES=(
  repair_service.go user_settlement.go appeal.go guarantor.go face_capture.go
  face_verify.go settings.go ownership.go assessment.go renewal.go
  deposit_waiver.go payscore_handler.go
)
EXEMPT_MESSAGES=(
  "appeal not found" "failed to create payment record" "invalid request"
  "invalid request body" "order id is required" "order not found"
  "setting key is required" "user not found" "user sync failed"
)
ZERO_HIT_FILES=(
  customer_role.go invoice.go outbound.go pending_order.go staff_invite.go
  user_change_password.go user_reset_password.go
)
FROZEN_FILES=(
  user_staff.go repair_request.go instrument_media.go technician_profile.go api.go
  warehouse.go site.go quote.go repair_admin.go notification.go client_error.go
  coupon_pricing.go discount.go membership_benefits.go role.go
)

# Frozen snapshot point (#3093): r4/r5 recount against the #2827 fix commit instead of
# the live working tree, so later legitimate batches touching a frozen file cannot turn
# this row red. Doc authority: docs/ops/ascii-message-scope.md §2
# 「计数时点 = #2827 fix commit 427b66f09」.
FROZEN_PIN_PREFIX="427b66f09"
FROZEN_PIN_COMMIT="${FROZEN_PIN_COMMIT:-427b66f09a6aeaed133529399da45719924f6ad0}"

COMMIT="${COMMIT:-$FIX_COMMIT_PIN}"
[ -n "$COMMIT" ] || COMMIT="$(git rev-parse HEAD)"
# R1 的「修前」快照取**首个** fix commit 的父提交（pre-#2827 树），与 provenance 用的
# 最新 fix commit 无关；fixreview 追加 fix commit 后仍能复现 BEFORE_UNIQUE=131。
PREFIX_COMMIT="${PREFIX_COMMIT:-$FIX_FIRST_PIN}"
[ -n "$PREFIX_COMMIT" ] || PREFIX_COMMIT="$COMMIT"
SHORT="$(git rev-parse --short=7 "$COMMIT")"
BUILD="1.0.$SHORT"

run_heavy() {
  if [ -x "$HEAVY_RUN" ]; then
    bash "$HEAVY_RUN" --scope host --timeout "${HEAVY_LOCK_TIMEOUT:-2700}" -- "$@"
  else
    "$@"
  fi
}

dirty_flag() {
  local d
  d="$(git status --porcelain --untracked-files=no -- . ':(exclude)docs/evidence' ':(exclude)tmp' 2>/dev/null)"
  if [ -z "$d" ]; then printf 'false'; else printf 'true'; fi
}

provenance() { printf '# build=%s # commit=%s # dirty=%s\n' "$BUILD" "$COMMIT" "$(dirty_flag)"; }

LAST_ARTIFACT=""
header() { LAST_ARTIFACT="$1"; provenance > "$1"; }
token_is() { grep -Eq "^$2=$3$" "$1"; }

# in_list <needle> <item...>
in_list() { local n="$1"; shift; local i; for i in "$@"; do [ "$i" = "$n" ] && return 0; done; return 1; }

# scan_rows <tree-root> <out-file> : 用权威扫描器落 <file>\t<message>\t<count>，不改仓库基线。
scan_rows() {
  ASCII_SCAN_ROOT="$1" ASCII_BASELINE="$2.raw" bash "$SCANNER" --update-baseline > /dev/null 2>&1 || return 1
  grep -v '^#' "$2.raw" > "$2"
}

# frozen_tree <dir> — materialise the read-only backend snapshot at $FROZEN_PIN_COMMIT.
# fail-closed: any failure returns 1 so callers FAIL instead of silently scanning the
# working tree (that silent fallback was the #3093 defect).
frozen_tree() {
  local dir="$1" pin
  pin="$(git rev-parse --verify --quiet "${FROZEN_PIN_COMMIT}^{commit}" 2>/dev/null)" || return 1
  rm -rf "$dir" && mkdir -p "$dir" || return 1
  git archive "$pin" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$dir" || return 1
  [ -d "$dir/backend/handlers" ] || return 1
  [ "$(find "$dir/backend/handlers" -maxdepth 1 -name '*.go' | wc -l)" -ge 400 ] || return 1
}

# batch_totals <rows> : 打印 "unique occ"（仅 12 个批内文件）
batch_totals() {
  awk -F'\t' -v list="${BATCH_FILES[*]}" '
    BEGIN { n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1 }
    ($1 in want) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# non_exempt_totals <rows> : 打印 "unique occ"（批内文件去掉 9 个 L1 豁免键）
non_exempt_totals() {
  printf '%s\n' "${EXEMPT_MESSAGES[@]}" > "$TMP/exempt-messages.txt"
  awk -F'\t' -v list="${BATCH_FILES[*]}" -v exfile="$TMP/exempt-messages.txt" '
    BEGIN {
      n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1
      while ((getline line < exfile) > 0) exempt[line]=1
    }
    ($1 in want) && !($2 in exempt) { u += 1; o += $3 }
    END { printf "%d %d\n", u+0, o+0 }' "$1"
}

# has_message <rows> <message>
has_message() { awk -F'\t' -v m="$2" '$2==m {f=1} END {exit !f}' "$1"; }

# message_value_sweep <root> <out> — review Bug 1 / G1：
#   `"message": <ident>` / `"message": err.Error()` 这类「值经变量流出」的形态用 Go AST
#   做单层、同包数据流：ident 在本函数内赋值到的本地 helper → helper 的 return 字面量。
#   只认 12 个批内文件定义的 helper（批外既有债不在本单范围）。
#   helper 里 `return nil, err`（原样透传上游 error，如 gorm 的 "record not found"）
#   也算同类缺陷：值不受本单文案控制，故单列 MESSAGE_VALUE_PASSTHROUGH 并须为 0。
#   输出 `MESSAGE_VALUE_ASCII=<keys>` / `MESSAGE_VALUE_ASCII_SITES=<n>` /
#   `MESSAGE_VALUE_PASSTHROUGH=<n>` + 逐键逐站点明细。
message_value_sweep() {
  local root="$1" out="$2" src="$TMP/message-value-sweep.go" rc
  if ! command -v go > /dev/null 2>&1 && [ -x /usr/local/go/bin/go ]; then
    PATH="/usr/local/go/bin:$PATH"
  fi
  cat > "$src" <<'GO'
// message-value-sweep — #2827: message 值经变量/err.Error() 流出的纯 ASCII 检测（单层、同包）。
package main

import (
	"fmt"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

type funcInfo struct {
	decl *ast.FuncDecl
	file string
}

var funcs = map[string]funcInfo{}

var batchFiles = map[string]bool{
	"repair_service.go": true, "user_settlement.go": true, "appeal.go": true,
	"guarantor.go": true, "face_capture.go": true, "face_verify.go": true,
	"settings.go": true, "ownership.go": true, "assessment.go": true,
	"renewal.go": true, "deposit_waiver.go": true, "payscore_handler.go": true,
}

func asciiLetter(s string) bool {
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') {
			return true
		}
	}
	return false
}

func pureASCII(s string) bool {
	for _, r := range s {
		if r > 127 {
			return false
		}
	}
	return true
}

func returnedLiterals(fd *ast.FuncDecl) []string {
	out := []string{}
	ast.Inspect(fd.Body, func(n ast.Node) bool {
		ret, ok := n.(*ast.ReturnStmt)
		if !ok {
			return true
		}
		for _, res := range ret.Results {
			switch v := res.(type) {
			case *ast.BasicLit:
				if v.Kind == token.STRING {
					out = append(out, unquote(v.Value))
				}
			case *ast.CallExpr:
				if len(v.Args) > 0 {
					if bl, ok := v.Args[0].(*ast.BasicLit); ok && bl.Kind == token.STRING {
						out = append(out, unquote(bl.Value))
					}
				}
			}
		}
		return true
	})
	return out
}

// passthroughReturns 报告 helper 里「原样透传外部 error」的 return 分支
// （`return nil, err`）。这类值不受本单文案控制，上游（如
// gorm.ErrRecordNotFound = "record not found"）仍是英文。
// 只看**最后一个返回值**（message/error 的位置）：金额等前置返回值是裸标识符
// 但属于数值，不能误判。
func passthroughReturns(fd *ast.FuncDecl) int {
	n := 0
	ast.Inspect(fd.Body, func(node ast.Node) bool {
		ret, ok := node.(*ast.ReturnStmt)
		if !ok || len(ret.Results) == 0 {
			return true
		}
		id, ok := ret.Results[len(ret.Results)-1].(*ast.Ident)
		if !ok {
			return true
		}
		switch id.Name {
		case "nil", "true", "false":
			return true
		}
		n++
		return true
	})
	return n
}

func unquote(q string) string {
	if strings.HasPrefix(q, "`") && strings.HasSuffix(q, "`") {
		return strings.TrimSuffix(strings.TrimPrefix(q, "`"), "`")
	}
	if strings.HasPrefix(q, "\"") && strings.HasSuffix(q, "\"") {
		return strings.TrimSuffix(strings.TrimPrefix(q, "\""), "\"")
	}
	return q
}

func calleeName(e ast.Expr) string {
	if v, ok := e.(*ast.CallExpr); ok {
		if f, ok := v.Fun.(*ast.Ident); ok {
			return f.Name
		}
	}
	return ""
}

func main() {
	root := "."
	if len(os.Args) > 1 {
		root = os.Args[1]
	}
	dir := filepath.Join(root, "backend/handlers")
	fset := token.NewFileSet()
	pkgs, err := parser.ParseDir(fset, dir, func(fi os.FileInfo) bool {
		return !strings.HasSuffix(fi.Name(), "_test.go")
	}, 0)
	if err != nil {
		fmt.Printf("SWEEP_ERROR=%v\n", err)
		os.Exit(2)
	}
	for _, pkg := range pkgs {
		for name, file := range pkg.Files {
			for _, decl := range file.Decls {
				if fd, ok := decl.(*ast.FuncDecl); ok && fd.Recv == nil {
					funcs[fd.Name.Name] = funcInfo{decl: fd, file: filepath.Base(name)}
				}
			}
		}
	}
	keys := map[string]bool{}
	sites := []string{}
	passSites := []string{}
	for name, file := range flatten(pkgs) {
		for _, decl := range file.Decls {
			fd, ok := decl.(*ast.FuncDecl)
			if !ok || fd.Body == nil {
				continue
			}
			assigns := map[string][]string{}
			ast.Inspect(fd.Body, func(n ast.Node) bool {
				as, ok := n.(*ast.AssignStmt)
				if !ok {
					return true
				}
				if len(as.Rhs) == 1 {
					if fn := calleeName(as.Rhs[0]); fn != "" {
						for _, lhs := range as.Lhs {
							if id, ok := lhs.(*ast.Ident); ok {
								assigns[id.Name] = append(assigns[id.Name], fn)
							}
						}
					}
					return true
				}
				for i, lhs := range as.Lhs {
					id, ok := lhs.(*ast.Ident)
					if !ok || i >= len(as.Rhs) {
						continue
					}
					if fn := calleeName(as.Rhs[i]); fn != "" {
						assigns[id.Name] = append(assigns[id.Name], fn)
					}
				}
				return true
			})
			ast.Inspect(fd.Body, func(n ast.Node) bool {
				cl, ok := n.(*ast.CompositeLit)
				if !ok {
					return true
				}
				for _, elt := range cl.Elts {
					kv, ok := elt.(*ast.KeyValueExpr)
					if !ok {
						continue
					}
					key, ok := kv.Key.(*ast.BasicLit)
					if !ok || key.Kind != token.STRING || unquote(key.Value) != "message" {
						continue
					}
					var idents []string
					switch v := kv.Value.(type) {
					case *ast.Ident:
						idents = append(idents, v.Name)
					case *ast.SelectorExpr:
						if base, ok := v.X.(*ast.Ident); ok {
							idents = append(idents, base.Name)
						}
					case *ast.CallExpr:
						if sel, ok := v.Fun.(*ast.SelectorExpr); ok {
							if base, ok := sel.X.(*ast.Ident); ok && sel.Sel != nil && sel.Sel.Name == "Error" {
								idents = append(idents, base.Name)
							}
						}
					}
					for _, id := range idents {
						for _, fn := range assigns[id] {
							fi, ok := funcs[fn]
							if !ok || !batchFiles[fi.file] {
								continue
							}
							for _, lit := range returnedLiterals(fi.decl) {
								if pureASCII(lit) && asciiLetter(lit) {
									keys[lit] = true
									sites = append(sites, fmt.Sprintf("%s:%d:%s:%s",
										filepath.Base(name), fset.Position(kv.Value.Pos()).Line, fi.file, lit))
								}
							}
							if passthroughReturns(fi.decl) > 0 {
								passSites = append(passSites, fmt.Sprintf("%s:%d:%s",
									filepath.Base(name), fset.Position(kv.Value.Pos()).Line, fi.file))
							}
						}
					}
				}
				return true
			})
		}
	}
	sorted := make([]string, 0, len(keys))
	for k := range keys {
		sorted = append(sorted, k)
	}
	sort.Strings(sorted)
	sort.Strings(sites)
	sort.Strings(passSites)
	fmt.Printf("MESSAGE_VALUE_ASCII=%d\n", len(sorted))
	fmt.Printf("MESSAGE_VALUE_ASCII_SITES=%d\n", len(sites))
	fmt.Printf("MESSAGE_VALUE_PASSTHROUGH=%d\n", len(passSites))
	for _, k := range sorted {
		fmt.Printf("MESSAGE_VALUE_ASCII_KEY: %s\n", k)
	}
	for _, s := range sites {
		fmt.Printf("MESSAGE_VALUE_ASCII_SITE: %s\n", s)
	}
	for _, s := range passSites {
		fmt.Printf("MESSAGE_VALUE_PASSTHROUGH_SITE: %s\n", s)
	}
}

func flatten(pkgs map[string]*ast.Package) map[string]*ast.File {
	out := map[string]*ast.File{}
	for _, pkg := range pkgs {
		for name, f := range pkg.Files {
			out[name] = f
		}
	}
	return out
}
GO
  run_heavy go run "$src" "$root" > "$out" 2>&1
  rc=$?
  return $rc
}

# ---------------------------------------------------------------------------
# R1 文案收口：非豁免纯 ASCII 归零
# ---------------------------------------------------------------------------
row_r1() {
  local artifact="$EDIR/R1-scan.txt" before="$TMP/before-rows.txt" after="$TMP/after-rows.txt"
  local prefix="$TMP/prefix-tree" scan_exit=0
  local b_u b_o a_u a_o e_u

  header "$artifact"
  rm -rf "$prefix"; mkdir -p "$prefix"
  git archive "$PREFIX_COMMIT^" backend/handlers backend/middleware 2>/dev/null | tar -x -C "$prefix" || {
    echo "FAIL: cannot materialise pre-fix tree from $PREFIX_COMMIT^" >> "$artifact"; return 1; }

  # 两次全仓扫描互不依赖，并行跑（各约 2-3 分钟，扫描器逐行 fork grep）。
  local rc_before=0 rc_after=0
  scan_rows "$prefix" "$before" & local scan_pid=$!
  scan_rows "" "$after" || rc_after=1
  wait "$scan_pid" || rc_before=1
  [ "$rc_before" -eq 0 ] || { echo "FAIL: pre-fix scan failed" >> "$artifact"; return 1; }
  [ "$rc_after" -eq 0 ] || { echo "FAIL: post-fix scan failed" >> "$artifact"; return 1; }

  bash "$SCANNER" --check > "$TMP/check.log" 2>&1
  scan_exit=$?

  # review Bug 1 / G1：message 值经变量/err.Error() 流出的纯 ASCII（修前 5 / 修后 0）
  message_value_sweep "$prefix" "$TMP/mv-before.txt" || {
    echo "FAIL: pre-fix message-value sweep failed" >> "$artifact"; return 1; }
  message_value_sweep "" "$TMP/mv-after.txt" || {
    echo "FAIL: post-fix message-value sweep failed" >> "$artifact"; return 1; }
  local mv_before mv_after pt_before pt_after
  mv_before="$(sed -n 's/^MESSAGE_VALUE_ASCII=//p' "$TMP/mv-before.txt" | head -1)"
  mv_after="$(sed -n 's/^MESSAGE_VALUE_ASCII=//p' "$TMP/mv-after.txt" | head -1)"
  pt_before="$(sed -n 's/^MESSAGE_VALUE_PASSTHROUGH=//p' "$TMP/mv-before.txt" | head -1)"
  pt_after="$(sed -n 's/^MESSAGE_VALUE_PASSTHROUGH=//p' "$TMP/mv-after.txt" | head -1)"

  read -r b_u b_o <<< "$(batch_totals "$before")"
  read -r a_u a_o <<< "$(non_exempt_totals "$after")"
  e_u=0
  for m in "${EXEMPT_MESSAGES[@]}"; do
    has_message "$before" "$m" && e_u=$((e_u + 1))
  done

  {
    echo "--- scan-ascii-messages.sh --check (post-fix)"
    # 全 11 行指标（含 NEW_EXPR / NEW_ASCII / PARSE_ERROR），供 review 的 G1/G3 逐项复核。
    sed -n '1,12p' "$TMP/check.log"
    echo "--- per-file (post-fix, batch files)"
    awk -F'\t' -v list="${BATCH_FILES[*]}" '
      BEGIN { n=split(list, a, " "); for (i=1;i<=n;i++) want["backend/handlers/" a[i]]=1 }
      ($1 in want) { u[$1] += 1; o[$1] += $3 }
      END { for (f in u) printf "%s\tunique=%d\tocc=%d\n", f, u[f], o[f] }' "$after" | sort
    printf 'BATCH_FILES=%d\n' "${#BATCH_FILES[@]}"
    printf 'BEFORE_UNIQUE=%s\n' "${b_u:-0}"
    printf 'BEFORE_OCC=%s\n' "${b_o:-0}"
    printf 'AFTER_NON_EXEMPT_UNIQUE=%s\n' "${a_u:-0}"
    printf 'AFTER_NON_EXEMPT_OCC=%s\n' "${a_o:-0}"
    printf 'EXEMPT_UNIQUE=%s\n' "$e_u"
    printf 'SCAN_EXIT=%s\n' "$scan_exit"
    echo '--- message value sweep (message 值经变量/err.Error()，12 批内 helper)'
    printf 'BEFORE_MESSAGE_VALUE_ASCII=%s\n' "${mv_before:-<missing>}"
    printf 'MESSAGE_VALUE_ASCII=%s\n' "${mv_after:-<missing>}"
    printf 'BEFORE_MESSAGE_VALUE_PASSTHROUGH=%s\n' "${pt_before:-<missing>}"
    printf 'MESSAGE_VALUE_PASSTHROUGH=%s\n' "${pt_after:-<missing>}"
    grep -E '^MESSAGE_VALUE_ASCII_(KEY|SITE): ' "$TMP/mv-before.txt" 2>/dev/null | sed 's/^/BEFORE_/' || true
    grep -E '^MESSAGE_VALUE_ASCII_(KEY|SITE): ' "$TMP/mv-after.txt" 2>/dev/null || true
    grep -E '^MESSAGE_VALUE_PASSTHROUGH_SITE: ' "$TMP/mv-before.txt" 2>/dev/null | sed 's/^/BEFORE_/' || true
    grep -E '^MESSAGE_VALUE_PASSTHROUGH_SITE: ' "$TMP/mv-after.txt" 2>/dev/null || true
  } >> "$artifact"

  token_is "$artifact" BATCH_FILES 12 || return 1
  token_is "$artifact" BEFORE_UNIQUE 131 || return 1
  token_is "$artifact" BEFORE_OCC 202 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_UNIQUE 0 || return 1
  token_is "$artifact" AFTER_NON_EXEMPT_OCC 0 || return 1
  token_is "$artifact" EXEMPT_UNIQUE 9 || return 1
  token_is "$artifact" SCAN_EXIT 0 || return 1
  token_is "$artifact" BEFORE_MESSAGE_VALUE_ASCII 5 || return 1
  token_is "$artifact" MESSAGE_VALUE_ASCII 0 || return 1
  token_is "$artifact" BEFORE_MESSAGE_VALUE_PASSTHROUGH 2 || return 1
  token_is "$artifact" MESSAGE_VALUE_PASSTHROUGH 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R2 受影响用例回归（含 §2 翻转点 TestListAppeals）
# ---------------------------------------------------------------------------
row_r2() {
  local artifact="$EDIR/R2-tests.txt" log="$TMP/r2-tests.log"
  local rc=0 runs passes

  header "$artifact"
  ( cd backend && run_heavy go test ./handlers -run '^(TestListAppeals)$' -count=1 -v ) > "$log" 2>&1
  rc=$?
  runs="$(grep -cE '^=== RUN +(Test|Example)' "$log" || true)"
  passes="$(grep -cE '^ *--- PASS: ' "$log" || true)"
  { echo '--- go test ./handlers -run ^TestListAppeals$'; tail -20 "$log"; } >> "$artifact"
  printf 'TESTS_RUN=%s\n' "${runs:-0}" >> "$artifact"
  printf 'TESTS_PASS=%s\n' "$passes" >> "$artifact"
  printf 'GO_TEST_EXIT=%s\n' "$rc" >> "$artifact"

  [ "$rc" -eq 0 ] || return 1
  [ "${runs:-0}" -ge 1 ] || return 1
  [ "${passes:-0}" -ge 1 ] || return 1
  grep -q -- '--- PASS: TestListAppeals' "$log" || return 1
  token_is "$artifact" TESTS_PASS 1 || return 1
  token_is "$artifact" GO_TEST_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R3 构建 / 编译冒烟
# ---------------------------------------------------------------------------
row_r3() {
  local artifact="$EDIR/R3-build.txt" build_rc=0 smoke_rc=0
  header "$artifact"
  ( cd backend && run_heavy go build ./... ) > "$TMP/r3-build.log" 2>&1; build_rc=$?
  ( cd backend && run_heavy go test ./... -run '^$' -count=1 ) > "$TMP/r3-smoke.log" 2>&1; smoke_rc=$?
  {
    echo '--- go build ./...'; tail -10 "$TMP/r3-build.log"
    echo '--- go test ./... -run ^$ (compile smoke)'; tail -10 "$TMP/r3-smoke.log"
    printf 'BUILD_EXIT=%s\n' "$build_rc"
    printf 'COMPILE_SMOKE_EXIT=%s\n' "$smoke_rc"
  } >> "$artifact"
  [ "$build_rc" -eq 0 ] || return 1
  [ "$smoke_rc" -eq 0 ] || return 1
  token_is "$artifact" BUILD_EXIT 0 || return 1
  token_is "$artifact" COMPILE_SMOKE_EXIT 0 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R4 基线只删不增 + 豁免键保留
# ---------------------------------------------------------------------------
row_r4() {
  local artifact="$EDIR/R4-baseline.txt" old="$TMP/baseline-old.txt" new="$TMP/baseline-new.txt"
  local added removed present=0

  header "$artifact"
  # 只比数据行：基线的 # 头注释不是键（否则会被计成「删除行」，数字虚高）。
  git show "$PREFIX_COMMIT^:$BASELINE" 2>/dev/null | grep -v '^#' > "$old" \
    || { echo "FAIL: cannot read pre-fix baseline" >> "$artifact"; return 1; }
  [ -s "$old" ] || { echo "FAIL: pre-fix baseline has no data rows" >> "$artifact"; return 1; }
  # #3093: compare against the frozen snapshot baseline, not the live working tree, so a
  # later batch deleting an exempt key cannot turn this historical assertion red.
  # The live 「只删不增」 gate stays on `scan-ascii-messages.sh --check` (r1 SCAN_EXIT).
  git show "$FROZEN_PIN_COMMIT:$BASELINE" 2>/dev/null | grep -v '^#' > "$new" \
    || { echo "FAIL: cannot read baseline at FROZEN_PIN_COMMIT=$FROZEN_PIN_COMMIT" >> "$artifact"; return 1; }
  [ -s "$new" ] || { echo "FAIL: pinned baseline has no data rows" >> "$artifact"; return 1; }

  # 键 = file<TAB>message（count 列不参与），与扫描器的基线语义一致。
  cut -f1-2 "$old" | sort -u > "$old.keys"
  cut -f1-2 "$new" | sort -u > "$new.keys"
  added="$(comm -13 "$old.keys" "$new.keys" | grep -c . || true)"
  removed="$(comm -23 "$old.keys" "$new.keys" | grep -c . || true)"

  for m in "${EXEMPT_MESSAGES[@]}"; do
    has_message "$new" "$m" && present=$((present + 1))
  done

  {
    echo "--- git diff --stat $BASELINE"
    git diff --stat -- "$BASELINE" | tail -2
    # Round-2 audit G1：基线是在 merge-up 后的树上用扫描器重算的（非手写并集），并记录合并事实。
    printf 'TREE_COMMIT=%s\n' "$(git rev-parse HEAD)"
    printf 'MERGED_UPSTREAM=%s\n' "$(git rev-parse -q --verify origin/develop 2>/dev/null || echo unknown)"
    printf 'BASELINE_ADDED_ROWS=%s\n' "${added:-0}"
    printf 'BASELINE_REMOVED_ROWS=%s\n' "${removed:-0}"
    printf 'EXEMPT_ROWS_PRESENT=%s\n' "$present"
    printf 'BASELINE_PINNED=1\n'
  } >> "$artifact"

  token_is "$artifact" BASELINE_ADDED_ROWS 0 || return 1
  [ "${removed:-0}" -ge 122 ] || return 1
  token_is "$artifact" EXEMPT_ROWS_PRESENT 9 || return 1
  return 0
}

# ---------------------------------------------------------------------------
# R5 P2 范围文档（全集 / 冻结 / 零命中登记）
# ---------------------------------------------------------------------------
row_r5() {
  local artifact="$EDIR/R5-scope-doc.txt"
  local p2_lines frozen_lines zero_lines p2_all frozen zero opt_out

  header "$artifact"
  [ -f "$SCOPE_DOC" ] || { echo "FAIL: $SCOPE_DOC missing" >> "$artifact"; return 1; }

  p2_lines="$(grep -cE '^\| P2-[1-4] ' "$SCOPE_DOC" || true)"
  p2_all=0
  [ "${p2_lines:-0}" -ge 4 ] \
    && grep -q '#2797' "$SCOPE_DOC" && grep -q '#2798' "$SCOPE_DOC" \
    && grep -q '#2799' "$SCOPE_DOC" && grep -q '#2827' "$SCOPE_DOC" \
    && grep -qE '^\| \*\*合计\*\*' "$SCOPE_DOC" \
    && grep -qF '325' "$SCOPE_DOC" && grep -qF '499' "$SCOPE_DOC" \
    && p2_all=1

  frozen_lines=0
  for f in "${FROZEN_FILES[@]}"; do
    grep -qF "backend/handlers/$f" "$SCOPE_DOC" && frozen_lines=$((frozen_lines + 1))
  done
  frozen=0
  opt_out=0
  grep -qF '扩围需新 Owner 决策' "$SCOPE_DOC" && opt_out=1

  # Bug 2（review）：不再 grep 数字字符串，而是按 fix commit 重算 15 个冻结文件的
  # unique/occ 并与文档逐行比对（计数可复现，不靠「字符串存在」）。
  # #3093：重算输入 pin 到 #2827 fix commit 的只读快照 —— 若 pin 无法解析/物化则 FAIL，
  # 禁止回落工作树（那会让行随合法批次漂移变红）。
  local pin_resolved pin_match=0
  frozen_tree "$TMP/frozen-tree" || {
    echo "FAIL: cannot materialise #2827 fix commit tree (FROZEN_PIN_COMMIT=$FROZEN_PIN_COMMIT)" >> "$artifact"
    return 1; }
  scan_rows "$TMP/frozen-tree" "$TMP/r5-rows.txt" || {
    echo "FAIL: r5 pinned scan failed" >> "$artifact"; return 1; }
  pin_resolved="$(git rev-parse --verify --quiet "${FROZEN_PIN_COMMIT}^{commit}" 2>/dev/null || true)"
  case "$pin_resolved" in
    "$FROZEN_PIN_PREFIX"*) pin_match=1 ;;
  esac
  local recalc_ok=1 total_u=0 total_o=0 f doc_u doc_o cur_u cur_o mismatches=""
  for f in "${FROZEN_FILES[@]}"; do
    doc_u="$(awk -F'|' -v p="backend/handlers/$f" 'index($0,p){gsub(/[^0-9]/,"",$3); print $3; exit}' "$SCOPE_DOC")"
    doc_o="$(awk -F'|' -v p="backend/handlers/$f" 'index($0,p){gsub(/[^0-9]/,"",$4); print $4; exit}' "$SCOPE_DOC")"
    read -r cur_u cur_o <<< "$(awk -F'\t' -v p="backend/handlers/$f" '$1==p {u+=1; o+=$3} END {printf "%d %d", u+0, o+0}' "$TMP/r5-rows.txt")"
    total_u=$((total_u + cur_u)); total_o=$((total_o + cur_o))
    if [ "${doc_u:-x}" != "$cur_u" ] || [ "${doc_o:-x}" != "$cur_o" ]; then
      recalc_ok=0
      mismatches="$mismatches $f(doc=${doc_u:-?}/${doc_o:-?},actual=$cur_u/$cur_o)"
    fi
  done
  [ "$frozen_lines" -eq 15 ] && [ "$recalc_ok" -eq 1 ] && \
    grep -qF "合计 $total_u unique / $total_o occ" "$SCOPE_DOC" && [ "$opt_out" -eq 1 ] && frozen=1

  zero_lines=0
  for f in "${ZERO_HIT_FILES[@]}"; do
    grep -qF "$f" "$SCOPE_DOC" && zero_lines=$((zero_lines + 1))
  done
  zero=0
  [ "$zero_lines" -eq 7 ] && grep -qF '0 unique / 0 occ' "$SCOPE_DOC" && zero=1

  {
    printf 'SCOPE_DOC_P2_ALL=%s\n' "$p2_all"
    printf 'P2_BATCH_ROWS=%s\n' "${p2_lines:-0}"
    printf 'SCOPE_DOC_FROZEN=%s\n' "$frozen"
    printf 'FROZEN_FILE_ROWS=%s\n' "$frozen_lines"
    printf 'SCOPE_DOC_ZERO_HITS=%s\n' "$zero"
    printf 'ZERO_HIT_FILE_ROWS=%s\n' "$zero_lines"
    printf 'FROZEN_RECALC_MATCH=%s\n' "$recalc_ok"
    printf 'FROZEN_RECALC_UNIQUE=%s\n' "$total_u"
    printf 'FROZEN_RECALC_OCC=%s\n' "$total_o"
    printf 'FROZEN_PIN_COMMIT: %s\n' "${pin_resolved:-<unresolved>}"
    printf 'FROZEN_PIN_MATCH=%s\n' "$pin_match"
    [ -n "$mismatches" ] && printf 'FROZEN_RECALC_MISMATCH=%s\n' "$mismatches"
    echo '--- 逐文件重算（fix commit 扫描 vs 文档）'
    for f in "${FROZEN_FILES[@]}"; do
      read -r cur_u cur_o <<< "$(awk -F'\t' -v p="backend/handlers/$f" '$1==p {u+=1; o+=$3} END {printf "%d %d", u+0, o+0}' "$TMP/r5-rows.txt")"
      printf '%s\tunique=%s\tocc=%s\n' "$f" "$cur_u" "$cur_o"
    done
  } >> "$artifact"

  token_is "$artifact" SCOPE_DOC_P2_ALL 1 || return 1
  token_is "$artifact" SCOPE_DOC_FROZEN 1 || return 1
  token_is "$artifact" SCOPE_DOC_ZERO_HITS 1 || return 1
  token_is "$artifact" FROZEN_RECALC_MATCH 1 || return 1
  token_is "$artifact" FROZEN_RECALC_UNIQUE 246 || return 1
  token_is "$artifact" FROZEN_RECALC_OCC 345 || return 1
  token_is "$artifact" FROZEN_PIN_MATCH 1 || return 1
  return 0
}

RC=0
for row in "${ROWS[@]}"; do
  LAST_ARTIFACT=""
  if "row_$row"; then
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: PASS\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: PASS ($row)"
  else
    if [ -n "$LAST_ARTIFACT" ]; then
      printf 'RESULT: FAIL\nROW=%s\n' "$row" >> "$LAST_ARTIFACT"
    fi
    echo "RESULT: FAIL ($row)" >&2
    RC=1
  fi
done
exit "$RC"

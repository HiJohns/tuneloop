#!/usr/bin/env python3
"""audit-verify-guard.py — `scripts/verify-*.sh` 零用例守卫接入清点（#2918）。

一次性清点（report-only）：列出每个 `verify-*.sh` 的 `go test` 调用分类、是否已接
`scripts/go-test-guard.sh`、以及「字面选择器 → 后端用例符号」的存活报告。
按 #2852 D1 / #2918 D1，它**不作为常驻门禁**：常驻判据只有运行日志计数
（`scripts/go-test-guard.sh`）。这里只产出人工可读清单、冻结批清单与 strict 覆盖检查。

用法
  audit-verify-guard.py [--ref REF | --dir DIR] [--out TSV] [--strict]
                        [--selectors] [--allowlist FILE] [--freeze-batches DIR]
                        [--self-test] [--determinism-check]

  --ref REF             用 `git show REF:<path>` 读文件（默认 HEAD），基线可复现
  --dir DIR             改从工作目录读（自检用；默认用 --ref）
  --out TSV             写逐文件清单：
                        FILE<TAB>INVOCATIONS<TAB>LITERAL<TAB>VARIABLE<TAB>NO_SELECTOR
                        <TAB>COMPILE_SMOKE<TAB>GUARD<TAB>INDIRECT
  --strict              任一含 `go test` 的 verify-*.sh 未 source 守卫 / 未调用
                        scripts/run-go-test-verified.sh ⇒ exit 1
  --selectors           输出选择器存活报告（RESOLVED/DYNAMIC/DEAD/GATED）
  --allowlist FILE      gated 死选择器白名单（每行 `<file><TAB><selector>`，`#` 注释）
  --freeze-batches DIR  按主类别写出 batch-1-files.txt(S) / batch-2-files.txt(V) /
                        batch-3-files.txt(F)，内部按 LC_ALL=C 排序（D14）
  --self-test           在 tmp/ 生成合成夹具，断言检测器能识别未接线 / 死选择器 / 已接线
  --determinism-check   同一输入连续清点两次，断言逐字节一致（D13）

输出（stdout，一行一个 token，全部由工具计算，不写死）
  TOTAL_FILES / WITH_GO_TEST / GUARDED / UNGUARDED
  RAW_GO_TEST_OCCURRENCES / INVOCATIONS / LITERAL / VARIABLE / NO_SELECTOR /
  COMPILE_SMOKE / INDIRECT / CATEGORY_SUM
  UNGUARDED_FILES（`--strict` 时为未接线文件数）
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys

SEPARATORS = set(";|&({)")
REDIRECTS = set("<>")
WRAPPERS = {"run_heavy", "heavy", "env", "command", "exec", "nohup", "sudo", "timeout",
            "gtimeout", "xargs", "time", "eval", "builtin"}
ENV_ASSIGN = re.compile(
    r"""(?:^|\s)(?:[A-Za-z_][A-Za-z0-9_]*)=(?:"[^"]*"|'[^']*'|\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*|[^\s;|&)]*)\s*$"""
)
GO_TEST = re.compile(r"\bgo[ \t]+test\b")
CD_RE = re.compile(r"""\bcd\s+("[^"]*"|'[^']*'|\$\{[^}]*\}(?:/[^\s;|&)]*)*|\$[A-Za-z_][A-Za-z0-9_]*(?:/[^\s;|&)]*)*|[^\s;|&)]+)""")
ASSIGN_LITERAL = re.compile(
    r"""\b([A-Za-z_][A-Za-z0-9_]*)=('([^'$`]*)'|"([^"$`]*)")"""
)
FUNC_DEF = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{")
POSITIONAL = re.compile(
    r"""(?:^|\s)(?:local\s+)?([A-Za-z_][A-Za-z0-9_]*)="?\$\{?([0-9]+)\}?"?"""
)
TEST_SYMBOL = re.compile(r"^func (?:Test|Example|Benchmark)[A-Za-z0-9_]*")
GUARD_MARKERS = ("go-test-guard.sh", "run-go-test-verified.sh")


def repo_root() -> str:
    out = subprocess.run(
        ["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=False
    )
    if out.returncode != 0:
        return os.getcwd()
    return out.stdout.strip()


class Source:
    """File accessor: either `git show <ref>:<path>` or the plain working tree."""

    def __init__(self, ref: str | None, directory: str | None):
        self.ref = ref
        self.directory = directory

    def list_files(self, ref: str | None = None) -> list[str]:
        use_ref = self.ref if ref is None else ref
        if use_ref is None and self.directory:
            base = os.path.join(self.directory, "scripts")
            if not os.path.isdir(base):
                return []
            names = [n for n in os.listdir(base) if n.startswith("verify-") and n.endswith(".sh")]
            return sorted("scripts/" + n for n in names)
        tree = subprocess.run(
            ["git", "ls-tree", "-r", "--name-only", use_ref, "--", "scripts/"],
            capture_output=True,
            text=True,
            check=False,
        )
        if tree.returncode != 0:
            raise SystemExit(f"ERROR: git ls-tree failed for {use_ref}")
        return sorted(
            p for p in tree.stdout.splitlines() if re.match(r"^scripts/verify-.*\.sh$", p)
        )

    def read(self, path: str, ref: str | None = None) -> str:
        use_ref = self.ref if ref is None else ref
        if use_ref is None and self.directory:
            full = os.path.join(self.directory, path)
            if not os.path.exists(full):
                return ""
            with open(full, encoding="utf-8", errors="replace") as fh:
                return fh.read()
        show = subprocess.run(
            ["git", "show", f"{use_ref}:{path}"], capture_output=True, text=True, check=False
        )
        if show.returncode != 0:
            return ""
        return show.stdout

    def test_files(self, ref: str | None = None) -> list[str]:
        use_ref = self.ref if ref is None else ref
        if use_ref is None and self.directory:
            found = []
            for root, dirs, files in os.walk(os.path.join(self.directory, "backend")):
                dirs[:] = sorted(d for d in dirs if d not in {".git", "node_modules", "tmp"})
                for name in sorted(files):
                    if name.endswith("_test.go"):
                        found.append(os.path.relpath(os.path.join(root, name), self.directory))
            return sorted(found)
        tree = subprocess.run(
            ["git", "ls-tree", "-r", "--name-only", use_ref, "--", "backend/"],
            capture_output=True,
            text=True,
            check=False,
        )
        if tree.returncode != 0:
            return []
        return sorted(p for p in tree.stdout.splitlines() if p.endswith("_test.go"))


def split_quoted(text: str, terminators: str) -> str:
    """Return the prefix of `text` up to the first unquoted terminator."""
    out = []
    quote = ""
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            out.append(ch)
            if ch == quote:
                quote = ""
            i += 1
            continue
        if ch in "\"'":
            quote = ch
            out.append(ch)
            i += 1
            continue
        if ch in terminators:
            break
        out.append(ch)
        i += 1
    return "".join(out)


def tokenize(text: str) -> list[str]:
    """Quote-aware whitespace splitting; keeps `$VAR` / quotes stripped."""
    tokens: list[str] = []
    cur: list[str] = []
    quote = ""
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            if ch == quote:
                quote = ""
            else:
                cur.append(ch)
            i += 1
            continue
        if ch in "\"'":
            quote = ch
            i += 1
            continue
        if ch.isspace():
            if cur:
                tokens.append("".join(cur))
                cur = []
            i += 1
            continue
        cur.append(ch)
        i += 1
    if cur:
        tokens.append("".join(cur))
    return tokens


def quote_state_before(line: str, pos: int) -> str:
    quote = ""
    i = 0
    while i < pos:
        ch = line[i]
        if quote:
            if ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
        i += 1
    return quote


def is_command_position(line: str, start: int) -> bool:
    prefix = line[:start].rstrip()
    if not prefix:
        return True
    while True:
        stripped = ENV_ASSIGN.sub("", prefix)
        stripped = stripped.rstrip()
        if stripped == prefix:
            break
        prefix = stripped
        if not prefix:
            return True
    if not prefix:
        return True
    words = prefix.split()
    if words and words[-1] in WRAPPERS:
        prefix = prefix[: -len(words[-1])].rstrip()
        return is_command_position(prefix + " ", len(prefix) + 1)
    # `timeout 900 go test` / `timeout 15m go test`
    if len(words) >= 2 and words[-1].isdigit() and words[-2] in {"timeout", "gtimeout"}:
        return True
    if prefix[-1] in SEPARATORS:
        return True
    last = words[-1] if words else ""
    return last in {"then", "do", "else"}


def strip_trailing_comment(line: str) -> str:
    """Drop an unquoted `#` comment (start of line or preceded by whitespace)."""
    quote = ""
    i = 0
    while i < len(line):
        ch = line[i]
        if quote:
            if ch == quote:
                quote = ""
        elif ch in "\"'":
            quote = ch
        elif ch == "#" and (i == 0 or line[i - 1].isspace()):
            return line[:i]
        i += 1
    return line


DISPLAY_PREFIX = re.compile(r"^\s*(echo|printf|log|msg|warn|fail|note)\b")


def parse_sites(path: str, content: str) -> list[dict]:
    """Extract `go test` call sites with category, selector and target info."""
    sites: list[dict] = []
    lines = content.splitlines()
    for idx, line in enumerate(lines):
        if "go test" not in line:
            continue
        code = strip_trailing_comment(line)
        if "go test" not in code:
            continue
        if DISPLAY_PREFIX.match(code):
            # `echo "… go test …"` 只是展示文本，不是调用点。
            continue
        for match in GO_TEST.finditer(code):
            if not is_command_position(code, match.start()):
                continue
            tail = split_quoted(code[match.end():], ";|&)")
            tokens = tokenize(tail)
            category, selector = classify(tokens)
            if category is None:
                continue
            indirect = 1 if quote_state_before(code, match.start()) else 0
            pkg = first_package(tokens)
            target = resolve_target(lines, idx)
            sites.append(
                {
                    "file": path,
                    "line": idx + 1,
                    "category": category,
                    "selector": selector,
                    "pkg": pkg,
                    "target": target,
                    "indirect": indirect,
                }
            )
    return sites


def classify(tokens: list[str]) -> tuple[str | None, str | None]:
    compile_smoke = False
    selector: str | None = None
    kind: str | None = None
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if tok == "-c":
            compile_smoke = True
        elif tok == "-o" or tok.startswith("-o="):
            compile_smoke = True
        elif tok == "-run":
            value = tokens[i + 1] if i + 1 < len(tokens) else ""
            selector = value
            kind = "run"
            i += 1
        elif tok.startswith("-run="):
            selector = tok[len("-run="):]
            kind = "run"
        i += 1
    if compile_smoke:
        return "COMPILE_SMOKE", None
    if kind is None:
        return "NO_SELECTOR", None
    if selector in {"^$", "^^$"}:
        return "COMPILE_SMOKE", None
    if selector is None:
        return "VARIABLE", None
    if "$" in selector or "`" in selector:
        return "VARIABLE", selector
    return "LITERAL", selector


def first_package(tokens: list[str]) -> str:
    for tok in tokens:
        if tok.startswith("-"):
            continue
        return tok
    return "."


def resolve_target(lines: list[str], idx: int) -> str:
    """Nearest `cd <dir>` at or before the invocation line."""
    window = lines[max(0, idx - 3): idx + 1]
    for line in reversed(window):
        found = CD_RE.findall(line)
        if found:
            return found[-1]
    return ""


def package_dir(target: str, pkg: str) -> str | None:
    """Map (cd target, package arg) to a repository-relative directory."""
    tgt = target.strip().strip('"\'')
    pkg = pkg.strip().strip('"\'')
    if "$" in tgt or "beaconiam" in tgt.lower():
        return None
    if pkg.startswith("./"):
        pkg = pkg[2:]
    pkg = pkg.rstrip("/")
    if pkg in {"...", ""}:
        pkg = ""
    if tgt in {"backend", "$REPO_ROOT/backend", "$ROOT/backend", "${REPO_ROOT}/backend"}:
        return "backend/" + pkg if pkg else "backend"
    if tgt in {".", "", "$REPO_ROOT", "$ROOT", "${REPO_ROOT}"}:
        return pkg
    return None


def collect_symbols(source: Source, ref: str | None) -> dict[str, set[str]]:
    symbols: dict[str, set[str]] = {}
    for path in source.test_files(ref):
        content = source.read(path, ref)
        if not content:
            continue
        root = os.path.dirname(path)
        names = symbols.setdefault(root, set())
        for line in content.splitlines():
            if TEST_SYMBOL.match(line):
                names.add(line.split("(")[0].split()[-1])
    return symbols


def expand_variables(content: str) -> dict[str, list[str]]:
    table: dict[str, list[str]] = {}
    for match in ASSIGN_LITERAL.finditer(content):
        name = match.group(1)
        value = match.group(3) if match.group(3) is not None else match.group(4)
        if value is None or value == "":
            continue
        bucket = table.setdefault(name, [])
        if value not in bucket:
            bucket.append(value)
    return table


def function_arguments(content: str, line_no: int, var_name: str) -> list[str]:
    """Literal arguments passed to the enclosing function for `$N`-derived vars."""
    lines = content.splitlines()
    func_name = None
    for idx in range(min(line_no - 1, len(lines) - 1), -1, -1):
        match = FUNC_DEF.match(lines[idx])
        if match:
            func_name = match.group(1)
            break
    if not func_name:
        return []
    positional = None
    for line in lines:
        for pmatch in POSITIONAL.finditer(line):
            if pmatch.group(1) == var_name:
                positional = int(pmatch.group(2))
                break
        if positional is not None:
            break
    if positional is None:
        return []
    values: list[str] = []
    call_re = re.compile(r"(?:^|[\s;(&|])" + re.escape(func_name) + r"\s+(.*)$")
    for raw_line in lines:
        line = strip_trailing_comment(raw_line)
        if not line.strip() or DISPLAY_PREFIX.match(line):
            # 注释/展示行里的函数名不是调用点（如 `# run_case <test-name> <artifact>`）。
            continue
        for cmatch in call_re.finditer(line):
            args = tokenize(split_quoted(cmatch.group(1), ";|&)"))
            if len(args) >= positional and args[positional - 1]:
                value = args[positional - 1]
                # `$` 是正则锚点；只把 `$VAR` / `${VAR}` / 反引号当作未解析的取值。
                if not re.search(r"\$\{?[A-Za-z_]", value) and "`" not in value and value not in values:
                    values.append(value)
    return values


VAR_REF = re.compile(r"\$\{?([A-Za-z_][A-Za-z0-9_]*)\}?")


def selector_values(content: str, site: dict, vartable: dict[str, list[str]]) -> list[str]:
    """Expand `$VAR` / `${VAR}` inside a selector; unresolved ⇒ [] (DYNAMIC)."""
    selector = site.get("selector") or ""
    if not selector:
        return []
    names = VAR_REF.findall(selector)
    if not names:
        return [selector]
    values: list[str] = [selector]
    for name in names:
        replacements = list(vartable.get(name, []))
        if not replacements:
            replacements = function_arguments(content, site["line"], name)
        if not replacements:
            return []
        expanded: list[str] = []
        for base in values:
            for replacement in replacements:
                expanded.append(
                    base.replace("${" + name + "}", replacement).replace("$" + name, replacement)
                )
        values = expanded
    return values


def base_selector(value: str) -> str:
    """`-run 'TestX/sub|other'` 是子用例选择器：只看首个 `/` 段（#2918 D2 口径）。"""
    return value.split("/", 1)[0]


def inventory(source: Source, ref: str | None) -> dict:
    files = source.list_files(ref)
    rows = []
    totals = {
        "LITERAL": 0,
        "VARIABLE": 0,
        "NO_SELECTOR": 0,
        "COMPILE_SMOKE": 0,
        "INDIRECT": 0,
        "INVOCATIONS": 0,
        "RAW_GO_TEST_OCCURRENCES": 0,
        "WITH_GO_TEST": 0,
        "GUARDED": 0,
    }
    for path in files:
        content = source.read(path, ref)
        guarded = 1 if any(marker in content for marker in GUARD_MARKERS) else 0
        sites = parse_sites(path, content)
        counts = {"LITERAL": 0, "VARIABLE": 0, "NO_SELECTOR": 0, "COMPILE_SMOKE": 0}
        for site in sites:
            counts[site["category"]] += 1
        raw = len(GO_TEST.findall(content))
        indirect = sum(site["indirect"] for site in sites)
        if raw > 0:
            totals["WITH_GO_TEST"] += 1
        totals["RAW_GO_TEST_OCCURRENCES"] += raw
        totals["GUARDED"] += guarded
        for key in counts:
            totals[key] += counts[key]
        totals["INDIRECT"] += indirect
        totals["INVOCATIONS"] += len(sites)
        rows.append(
            {
                "file": path,
                "sites": len(sites),
                "counts": counts,
                "guard": guarded,
                "indirect": indirect,
                "raw": raw,
                "content": content,
            }
        )
    totals["UNGUARDED"] = totals["WITH_GO_TEST"] - totals["GUARDED"]
    totals["CATEGORY_SUM"] = (
        totals["LITERAL"] + totals["VARIABLE"] + totals["NO_SELECTOR"] + totals["COMPILE_SMOKE"]
    )
    return {"files": files, "rows": rows, "totals": totals}


def main_guard(rows: list[dict]) -> list[str]:
    """Guard source names, LC_ALL=C sorted."""
    return sorted(row["file"] for row in rows if row["guard"] and row["raw"] > 0)


def unguarded(rows: list[dict]) -> list[dict]:
    return [row for row in rows if row["raw"] > 0 and not row["guard"]]


def main_category(row: dict) -> str:
    counts = row["counts"]
    if counts["LITERAL"] > 0:
        return "S"
    if counts["VARIABLE"] > 0:
        return "V"
    return "F"


def freeze_batches(dirpath: str, rows: list[dict]) -> dict[str, int]:
    os.makedirs(dirpath, exist_ok=True)
    buckets = {"S": [], "V": [], "F": []}
    for row in unguarded(rows):
        buckets[main_category(row)].append(row["file"])
    names = {"S": "batch-1-files.txt", "V": "batch-2-files.txt", "F": "batch-3-files.txt"}
    result = {}
    for key, filename in names.items():
        entries = sorted(buckets[key])
        result[key] = len(entries)
        target = os.path.join(dirpath, filename)
        if entries:
            payload = "\n".join(entries) + "\n"
        else:
            payload = ""
        with open(target, "w", encoding="utf-8") as fh:
            fh.write(payload)
    return result


def read_batches(dirpath: str) -> dict[str, list[str]]:
    names = {"S": "batch-1-files.txt", "V": "batch-2-files.txt", "F": "batch-3-files.txt"}
    result: dict[str, list[str]] = {}
    for key, filename in names.items():
        path = os.path.join(dirpath, filename)
        entries: list[str] = []
        if os.path.exists(path):
            with open(path, encoding="utf-8") as fh:
                entries = [line.strip() for line in fh if line.strip()]
        result[key] = entries
    return result


def verify_batches(dirpath: str, rows: list[dict]) -> dict:
    """批量清单与 base 清点的一致性（R3）：互斥、非空、合计、主类别、可复现。"""
    lists = read_batches(dirpath)
    files = [item for entries in lists.values() for item in entries]
    stats = {}
    stats["BATCH_NONEMPTY"] = sum(1 for entries in lists.values() if entries)
    stats["BATCH_LISTS_DISJOINT"] = 1 if len(files) == len(set(files)) else 0
    stats["BATCH_TOTAL"] = len(files)
    base = {row["file"]: row for row in rows}
    ok = 1
    for key, entries in lists.items():
        for rel in entries:
            row = base.get(rel)
            if row is None or row["raw"] <= 0 or row["guard"]:
                ok = 0
                continue
            if main_category(row) != key:
                ok = 0
    stats["BATCH_INVENTORY_MATCH"] = ok
    recomputed = {"S": [], "V": [], "F": []}
    for row in unguarded(rows):
        recomputed[main_category(row)].append(row["file"])
    same = all(sorted(recomputed[key]) == sorted(lists[key]) for key in lists)
    stats["BATCH_LISTS_MATCH_BASELINE"] = 1 if same else 0
    return stats


def selector_report(source: Source, inventory_data: dict, ref: str | None,
                    allowlist_path: str | None) -> dict:
    symbols = collect_symbols(source, ref)
    allow: list[tuple[str, str]] = []
    if allowlist_path and os.path.exists(allowlist_path):
        with open(allowlist_path, encoding="utf-8") as fh:
            for line in fh:
                line = line.rstrip("\n")
                if not line.strip() or line.lstrip().startswith("#"):
                    continue
                parts = line.split("\t")
                if len(parts) >= 2:
                    allow.append((parts[0].strip(), parts[1].strip()))

    stats = {
        "LITERAL_SELECTORS": 0,
        "RESOLVED": 0,
        "DEAD": 0,
        "DYNAMIC": 0,
        "GATED": 0,
        "ALLOWLIST": len(allow),
        "ALLOWLIST_MATCHED": 0,
        "ALLOWLIST_STALE": 0,
        "GATED_DEAD": 0,
        "DEAD_UNEXEMPTED": 0,
    }
    dead: list[tuple[str, str, str]] = []
    gated_dead: list[tuple[str, str, str]] = []

    for row in inventory_data["rows"]:
        content = row["content"]
        vartable = expand_variables(content)
        for site in parse_sites(row["file"], content):
            values = selector_values(content, site, vartable)
            if site["category"] not in {"LITERAL", "VARIABLE"}:
                continue
            if not values:
                stats["DYNAMIC"] += 1
                continue
            target_dir = package_dir(site["target"], site["pkg"])
            for value in values:
                stats["LITERAL_SELECTORS"] += 1
                check = base_selector(value)
                if target_dir is None or "$" in site["target"]:
                    stats["GATED"] += 1
                    gated_dead.append((row["file"], value, site["pkg"]))
                    continue
                names = symbols.get(target_dir)
                if names is None:
                    stats["DYNAMIC"] += 1
                    continue
                try:
                    pattern = re.compile(check)
                except re.error:
                    stats["DYNAMIC"] += 1
                    continue
                if any(pattern.search(name) for name in names):
                    stats["RESOLVED"] += 1
                else:
                    stats["DEAD"] += 1
                    dead.append((row["file"], value, target_dir))

    matched: set[tuple[str, str]] = set()
    for entry_file, entry_selector in allow:
        hit = [item for item in gated_dead if item[0] == entry_file and item[1] == entry_selector]
        if hit:
            matched.add((entry_file, entry_selector))
            stats["ALLOWLIST_MATCHED"] += 1
        else:
            stats["ALLOWLIST_STALE"] += 1
    stats["GATED_DEAD"] = stats["ALLOWLIST_MATCHED"]
    stats["DEAD_UNEXEMPTED"] = len(
        [item for item in dead if (item[0], item[1]) not in matched]
    )
    stats["DEAD_DETAIL"] = dead
    stats["GATED_DEAD_DETAIL"] = [
        item for item in gated_dead if (item[0], item[1]) in matched
    ]
    return stats


def write_tsv(path: str, inventory_data: dict) -> None:
    parent = os.path.dirname(path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    lines = [
        "FILE\tINVOCATIONS\tLITERAL\tVARIABLE\tNO_SELECTOR\tCOMPILE_SMOKE\tGUARD\tINDIRECT"
    ]
    for row in inventory_data["rows"]:
        counts = row["counts"]
        lines.append(
            "\t".join(
                [
                    row["file"],
                    str(row["sites"]),
                    str(counts["LITERAL"]),
                    str(counts["VARIABLE"]),
                    str(counts["NO_SELECTOR"]),
                    str(counts["COMPILE_SMOKE"]),
                    str(row["guard"]),
                    str(row["indirect"]),
                ]
            )
        )
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")


def emit_tokens(inventory_data: dict) -> None:
    totals = inventory_data["totals"]
    print(f"TOTAL_FILES={len(inventory_data['files'])}")
    print(f"WITH_GO_TEST={totals['WITH_GO_TEST']}")
    print(f"GUARDED={totals['GUARDED']}")
    print(f"UNGUARDED={totals['UNGUARDED']}")
    print(f"RAW_GO_TEST_OCCURRENCES={totals['RAW_GO_TEST_OCCURRENCES']}")
    print(f"INVOCATIONS={totals['INVOCATIONS']}")
    print(f"LITERAL={totals['LITERAL']}")
    print(f"VARIABLE={totals['VARIABLE']}")
    print(f"NO_SELECTOR={totals['NO_SELECTOR']}")
    print(f"COMPILE_SMOKE={totals['COMPILE_SMOKE']}")
    print(f"INDIRECT={totals['INDIRECT']}")
    print(f"CATEGORY_SUM={totals['CATEGORY_SUM']}")


def self_test(source_cls) -> int:
    root = os.path.join(repo_root(), "tmp", "2918-audit-selftest")
    shutil.rmtree(root, ignore_errors=True)
    os.makedirs(os.path.join(root, "scripts"), exist_ok=True)
    os.makedirs(os.path.join(root, "backend", "handlers"), exist_ok=True)

    with open(os.path.join(root, "backend", "handlers", "fixture_test.go"), "w", encoding="utf-8") as fh:
        fh.write("package handlers\n\nfunc TestLiveFixture_2918(t *testing.T) {}\n")

    with open(os.path.join(root, "scripts", "verify-unguarded.sh"), "w", encoding="utf-8") as fh:
        fh.write(
            "#!/usr/bin/env bash\n"
            "set -uo pipefail\n"
            "( cd backend && go test ./handlers -run '^TestLiveFixture_2918$' -count=1 -v )\n"
        )
    with open(os.path.join(root, "scripts", "verify-dead.sh"), "w", encoding="utf-8") as fh:
        fh.write(
            "#!/usr/bin/env bash\n"
            "set -uo pipefail\n"
            ". \"$(cd \"$(dirname \"${BASH_SOURCE[0]}\")\" && pwd)/go-test-guard.sh\"\n"
            "( cd backend && go test ./handlers -run '^TestMissingFixture_2918$' -count=1 -v )\n"
        )
    with open(os.path.join(root, "scripts", "verify-guarded.sh"), "w", encoding="utf-8") as fh:
        fh.write(
            "#!/usr/bin/env bash\n"
            "set -uo pipefail\n"
            ". \"$(cd \"$(dirname \"${BASH_SOURCE[0]}\")\" && pwd)/go-test-guard.sh\"\n"
            "( cd backend && go test ./handlers -run '^TestLiveFixture_2918$' -count=1 -v )\n"
        )

    directory_source = source_cls(None, root)
    data = inventory(directory_source, None)
    rows = {row["file"]: row for row in data["rows"]}

    detects_unguarded = 1 if rows.get("scripts/verify-unguarded.sh", {}).get("guard") == 0 else 0
    guarded_not_flagged = 1 if rows.get("scripts/verify-guarded.sh", {}).get("guard") == 1 else 0

    reports = selector_report(directory_source, data, None, None)
    detects_dead_selector = 1 if reports["DEAD_UNEXEMPTED"] >= 1 else 0

    print(f"DETECTS_UNGUARDED={detects_unguarded}")
    print(f"DETECTS_DEAD_SELECTOR={detects_dead_selector}")
    print(f"GUARDED_NOT_FLAGGED={guarded_not_flagged}")
    print(f"SELFTEST_DEAD_UNEXEMPTED={reports['DEAD_UNEXEMPTED']}")

    shutil.rmtree(root, ignore_errors=True)
    if detects_unguarded and detects_dead_selector and guarded_not_flagged:
        print("AUDIT_SELFTEST=PASS")
        return 0
    print("AUDIT_SELFTEST=FAIL")
    return 1


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(add_help=True)
    parser.add_argument("--ref", default=None)
    parser.add_argument("--dir", default=None)
    parser.add_argument("--out", default=None)
    parser.add_argument("--strict", action="store_true")
    parser.add_argument("--selectors", action="store_true")
    parser.add_argument("--allowlist", default=None)
    parser.add_argument("--freeze-batches", default=None)
    parser.add_argument("--verify-batches", default=None)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--determinism-check", action="store_true")
    args = parser.parse_args(argv)

    if args.self_test:
        return self_test(Source)

    ref = None if args.dir else (args.ref or "HEAD")
    source = Source(ref, args.dir)

    if args.determinism_check:
        first = inventory(source, ref)
        second = inventory(source, ref)
        same = 1 if fingerprint(first) == fingerprint(second) else 0
        print(f"TOOL_DETERMINISTIC={same}")
        if not same:
            return 1

    data = inventory(source, ref)
    emit_tokens(data)

    if args.out:
        write_tsv(args.out, data)

    exit_code = 0
    if args.freeze_batches:
        sizes = freeze_batches(args.freeze_batches, data["rows"])
        print(f"BATCH1_FILES={sizes['S']}")
        print(f"BATCH2_FILES={sizes['V']}")
        print(f"BATCH3_FILES={sizes['F']}")
        print(f"BATCH_TOTAL={sizes['S'] + sizes['V'] + sizes['F']}")

    if args.verify_batches:
        stats = verify_batches(args.verify_batches, data["rows"])
        for key in ("BATCH_NONEMPTY", "BATCH_LISTS_DISJOINT", "BATCH_TOTAL"):
            print(f"{key}={stats[key]}")
        unguarded_total = len(unguarded(data["rows"]))
        print(f"BATCH_UNGUARDED_TOTAL={unguarded_total}")
        print(
            "BATCH_TOTAL_MATCH_UNGUARDED=%d"
            % (1 if stats["BATCH_TOTAL"] == unguarded_total else 0)
        )
        print(f"BATCH_INVENTORY_MATCH={stats['BATCH_INVENTORY_MATCH']}")
        print(f"BATCH_LISTS_MATCH_BASELINE={stats['BATCH_LISTS_MATCH_BASELINE']}")
        if not (stats["BATCH_LISTS_DISJOINT"] and stats["BATCH_INVENTORY_MATCH"]
                and stats["BATCH_LISTS_MATCH_BASELINE"]
                and stats["BATCH_TOTAL"] == unguarded_total):
            exit_code = 1

    if args.strict:
        pending = [row["file"] for row in unguarded(data["rows"])]
        print(f"UNGUARDED_FILES={len(pending)}")
        for path in pending:
            print(f"UNGUARDED_FILE={path}")
        if pending:
            exit_code = 1

    if args.selectors:
        stats = selector_report(source, data, ref, args.allowlist)
        for key in (
            "LITERAL_SELECTORS",
            "RESOLVED",
            "DEAD",
            "DYNAMIC",
            "GATED",
            "ALLOWLIST",
            "ALLOWLIST_MATCHED",
            "ALLOWLIST_STALE",
            "GATED_DEAD",
            "DEAD_UNEXEMPTED",
        ):
            print(f"{key}={stats[key]}")
        for path, selector, pkg in stats["DEAD_DETAIL"]:
            print(f"DEAD_SELECTOR={path}:{selector}:{pkg}")
        for path, selector, pkg in stats["GATED_DEAD_DETAIL"]:
            print(f"GATED_DEAD_SELECTOR={path}:{selector}:{pkg}")
        if stats["DEAD_UNEXEMPTED"] > 0 or stats["ALLOWLIST_STALE"] > 0:
            exit_code = 1
    return exit_code


def fingerprint(data: dict) -> str:
    rows = []
    for row in data["rows"]:
        counts = row["counts"]
        rows.append(
            (row["file"], row["sites"], counts["LITERAL"], counts["VARIABLE"],
             counts["NO_SELECTOR"], counts["COMPILE_SMOKE"], row["guard"], row["indirect"])
        )
    return repr(sorted(rows))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

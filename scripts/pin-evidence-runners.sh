#!/usr/bin/env bash
# =============================================================================
# scripts/pin-evidence-runners.sh — deterministic evidence-runner pin tool (#3436)
#
# Replaces historical `git log` fix-commit derivations in evidence runners with
# immutable pin constants. The main pin authority is the unique mode of
# `^# build=... # commit=<40-hex>` provenance lines under docs/evidence/<N>/.
# Runners with no provenance or a tied mode are reported as BASELINE_AMBIGUOUS
# and are NEVER guessed or rewritten.
#
# Usage:
#   bash scripts/pin-evidence-runners.sh [--root DIR] [--allowlist FILE]
#        [--ref REF] [--extra PATH]... [--list|--apply]
#
#   --root DIR        repository root (default: git top-level)
#   --allowlist FILE  ratchet allowlist (default: <root>/scripts/evidence-pins-allowlist.txt)
#   --ref REF         revision used ONCE to freeze first/path/doc selectors
#                     (default: origin/develop). The main pin is NEVER derived from it.
#   --extra PATH      additional runner path in scope (repeatable); extra paths
#                     are pinned but never written to the allowlist.
#   --list            dry run (default): report only, write nothing
#   --apply           rewrite pinable runners and prune resolved allowlist entries
#
# Exit codes: 0 ok, 1 usage/infrastructure, 2 bad input, 3 manual entries remain.
# =============================================================================
set -uo pipefail

exec python3 - "$@" <<'PY'
import collections
import os
import re
import subprocess
import sys

PIN_HEX_RE = re.compile(r'^[0-9a-f]{40}$')
DERIVE_PAT = re.compile(r'git log.*(--grep=|--format=%H -- )')
ALLOWED_MARKER = re.compile(r'# hist-derive:allow reason=[A-Za-z0-9._-]+')


def usage(code=2, msg=None):
    if msg:
        print(msg, file=sys.stderr)
    print(
        "usage: bash scripts/pin-evidence-runners.sh [--root DIR] [--allowlist FILE]\n"
        "        [--ref REF] [--extra PATH]... [--list|--apply]",
        file=sys.stderr,
    )
    sys.exit(code)


class Args:
    root = ""
    allowlist = ""
    ref = "origin/develop"
    extras = []
    apply = False
    list_flag = False


def parse_args(argv):
    a = Args()
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--root":
            i += 1
            if i >= len(argv):
                usage(msg="ERROR: --root requires a value")
            a.root = argv[i]
        elif arg == "--allowlist":
            i += 1
            if i >= len(argv):
                usage(msg="ERROR: --allowlist requires a value")
            a.allowlist = argv[i]
        elif arg == "--ref":
            i += 1
            if i >= len(argv):
                usage(msg="ERROR: --ref requires a value")
            a.ref = argv[i]
        elif arg == "--extra":
            i += 1
            if i >= len(argv):
                usage(msg="ERROR: --extra requires a value")
            a.extras.append(argv[i])
        elif arg == "--list":
            a.list_flag = True
        elif arg == "--apply":
            a.apply = True
        elif arg in ("-h", "--help"):
            usage(code=0)
        else:
            usage(msg="ERROR: unknown argument: %s" % arg)
        i += 1
    if a.list_flag and a.apply:
        usage(msg="ERROR: --list and --apply are mutually exclusive")
    return a


def run_git(root, *args):
    return subprocess.run(
        ["git", "-C", root] + list(args),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )


def is_derive_line(line, prev_line):
    t = line.strip()
    if t.startswith("#"):
        return False
    if not DERIVE_PAT.search(line):
        return False
    if ALLOWED_MARKER.search(line) or (prev_line is not None and ALLOWED_MARKER.search(prev_line)):
        return False
    return True


def find_derive_lines(lines):
    out = []
    prev = None
    for idx, line in enumerate(lines):
        if is_derive_line(line, prev):
            out.append(idx)
        prev = line
    return out


def read_allowlist(path):
    if not os.path.isfile(path):
        usage(msg="ERROR: allowlist not readable: %s" % path)
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    m = re.search(r'^#[ \t]*baseline_count:[ \t]*([0-9]+)', text, re.M)
    if not m:
        usage(msg="ERROR: allowlist has no '# baseline_count: <n>' header: %s" % path)
    baseline = int(m.group(1))
    entries = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        entries.append(line)
    return text, baseline, entries


def provenance_counts(root, issue):
    d = os.path.join(root, "docs", "evidence", issue)
    counts = collections.Counter()
    if not os.path.isdir(d):
        return counts
    for dirpath, _dirs, files in os.walk(d):
        for fn in files:
            p = os.path.join(dirpath, fn)
            try:
                with open(p, "r", encoding="utf-8", errors="ignore") as fh:
                    for line in fh:
                        m = re.match(r'^# build=\S+ # commit=([0-9a-f]{40})', line)
                        if m:
                            counts[m.group(1)] += 1
            except OSError:
                continue
    return counts


DIRECT_RE = re.compile(r'^(?P<indent>\s*)(?P<var>[A-Za-z_][A-Za-z0-9_]*)="\$\((?P<cmd>git log .*)\)"\s*$')
OVERRIDE_RE = re.compile(
    r'^(?P<indent>\s*)(?P<var>[A-Za-z_][A-Za-z0-9_]*)="\$\{(?P<override>[A-Za-z_][A-Za-z0-9_]*):-\$\((?P<cmd>git log .*)\)\}"\s*$'
)
PARENT_RE = re.compile(
    r'^(?P<indent>\s*)(?P<var>[A-Za-z_][A-Za-z0-9_]*)="\$\(git rev-parse "\$\((?P<cmd>git log .*)\)\^" 2>/dev/null \|\| true\)"\s*$'
)
PARENT_OVERRIDE_RE = re.compile(
    r'^(?P<indent>\s*)(?P<var>[A-Za-z_][A-Za-z0-9_]*)="\$\{(?P<override>[A-Za-z_][A-Za-z0-9_]*):-\$\(git rev-parse "\$\((?P<cmd>git log .*)\)\^" 2>/dev/null \|\| true\)\}"\s*$'
)


def classify_cmd(cmd):
    if "--format=%ct" in cmd:
        return "ct"
    if re.search(r'--format=%H -- ', cmd):
        return "path"
    if "--reverse" in cmd or re.search(r'\|\s*tail\b', cmd):
        return "first"
    return "latest"


def extract_grep(cmd):
    m = re.search(r"--grep=(?:'([^']*)'|\"([^\"]*)\")", cmd)
    if not m:
        return None
    pat = m.group(1) if m.group(1) is not None else m.group(2)
    return pat


def extract_path(cmd):
    m = re.search(r'--format=%H -- ([^\s|]+)', cmd)
    return m.group(1) if m else None


def normalize_pattern(pat, issue):
    pat = re.sub(r'\$\{?(ISSUE|EVIDENCE_ISSUE)\}?', str(issue), pat)
    return pat


def resolve_freeze(root, ref, kind, cmd, issue):
    """Return (sha, reason) for a first/path/doc selector evaluated on --ref."""
    if kind == "path":
        path = extract_path(cmd)
        if not path:
            return None, "no_path"
        args = ["log", "--format=%H"]
        if "--diff-filter=A" in cmd:
            args += ["--diff-filter=A"]
        args += [ref, "--", path]
        p = run_git(root, *args)
        commits = [x.strip() for x in p.stdout.splitlines() if x.strip()]
        if p.returncode != 0 or not commits:
            return None, "path_unresolved"
        sha = commits[-1]
    else:
        pat = extract_grep(cmd)
        if pat is None:
            return None, "no_grep"
        pat = normalize_pattern(pat, issue)
        p = run_git(root, "log", "--format=%H", "--grep=" + pat, ref)
        commits = [x.strip() for x in p.stdout.splitlines() if x.strip()]
        if p.returncode != 0 or not commits:
            return None, "grep_unresolved"
        # All frozen selectors in scope refer to the oldest matching commit
        # (--reverse | head -1 or | tail -1 on the newest-first log).
        sha = commits[-1]
    if not PIN_HEX_RE.match(sha):
        return None, "not_sha"
    if run_git(root, "rev-parse", "--verify", sha + "^{commit}").returncode != 0:
        return None, "unresolvable"
    if run_git(root, "merge-base", "--is-ancestor", sha, ref).returncode != 0:
        return None, "not_ancestor"
    return sha, None


def analyze_line(line, issue, root, ref):
    """Return descriptor dict, or None when the derive shape is unsupported."""
    m = DIRECT_RE.match(line)
    override = None
    parent = False
    if m:
        d = m.groupdict()
    else:
        m = OVERRIDE_RE.match(line)
        if m:
            d = m.groupdict()
            override = d["override"]
        else:
            m = PARENT_RE.match(line)
            if m:
                d = m.groupdict()
                parent = True
            else:
                m = PARENT_OVERRIDE_RE.match(line)
                if m:
                    d = m.groupdict()
                    parent = True
                    override = d["override"]
                else:
                    return None
    var = d["var"]
    cmd = d["cmd"]
    kind = "parent" if parent else classify_cmd(cmd)
    desc = {
        "var": var,
        "override": override,
        "cmd": cmd,
        "kind": kind,
        "indent": d["indent"],
    }
    if kind == "ct":
        # DOC_COMMIT freezes its own commit; CODE_COMMIT reuses the main pin.
        if var == "CODE_COMMIT" or "^fix(" in cmd:
            desc["code_pin"] = True
        else:
            sha, err = resolve_freeze(root, ref, "first", cmd, issue)
            if sha is None:
                desc["unsupported"] = err
            else:
                desc["pin_const"] = "DOC_COMMIT_PIN"
                desc["pin"] = sha
    elif kind == "path":
        sha, err = resolve_freeze(root, ref, "path", cmd, issue)
        if sha is None:
            desc["unsupported"] = err
        else:
            desc["pin_const"] = "FIXTURE_ADD_PIN" if "diff-filter=A" in cmd else "LEGACY_COMMIT_PIN"
            desc["pin"] = sha
    elif kind == "first":
        sha, err = resolve_freeze(root, ref, "first", cmd, issue)
        if sha is None:
            desc["unsupported"] = err
        else:
            desc["pin_const"] = "FIRST_ISSUE_PIN" if issue == "2964" else "FIX_FIRST_PIN"
            desc["pin"] = sha
    elif kind == "parent":
        sha, err = resolve_freeze(root, ref, "first", cmd, issue)
        if sha is None:
            desc["unsupported"] = err
        else:
            desc["pin_const"] = "FIX_FIRST_PIN"
            desc["pin"] = sha
    return desc


def replacement_line(desc, main_pin):
    indent = desc["indent"]
    var = desc["var"]
    kind = desc["kind"]
    if kind == "parent":
        pin_expr = '"${%s}^"' % (desc.get("pin_const") or "FIX_FIRST_PIN")
        if desc.get("override"):
            rhs = '"${%s:-$(git rev-parse %s 2>/dev/null || true)}"' % (desc["override"], pin_expr)
        else:
            rhs = '"$(git rev-parse %s 2>/dev/null || true)"' % pin_expr
        return indent + var + "=" + rhs
    if kind == "ct":
        if desc.get("code_pin"):
            return indent + var + '="$(git show -s --format=%ct "$FIX_COMMIT_PIN")"'
        return indent + var + '="$(git show -s --format=%ct "$' + desc["pin_const"] + '")"'
    if kind == "path":
        const = desc["pin_const"]
        if desc.get("override"):
            return indent + '%s="${%s:-$%s}"' % (var, desc["override"], const)
        return indent + '%s="${%s:-$%s}"' % (var, var, const)
    # latest / first commit selectors
    const = "FIX_COMMIT_PIN" if kind == "latest" else (desc.get("pin_const") or "FIX_FIRST_PIN")
    ov = desc.get("override") or var
    return indent + '%s="${%s:-$%s}"' % (var, ov, const)


def insert_pin_block(lines, pin_entries):
    """Insert pin constants + self-check after the first `set -` line."""
    block = ["# #3436: fix commit is an immutable pin (#3434 同口径)；禁止由历史反推。"]
    for name, sha in pin_entries:
        block.append('%s="%s"' % (name, sha))
        block.append(
            'git rev-parse --verify "${%s}^{commit}" >/dev/null 2>&1 || '
            '{ echo "ERROR: %s not resolvable: $%s" >&2; exit 2; }' % (name, name, name)
        )
    idx = None
    for i, line in enumerate(lines):
        if re.match(r'^set -', line):
            idx = i
            break
    if idx is None:
        idx = -1
    out = lines[: idx + 1] + block + lines[idx + 1 :]
    return out


def rewrite_file(root, rel, issue, main_pin, ref):
    path = os.path.join(root, rel)
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    lines = text.splitlines()
    derive_idxs = find_derive_lines(lines)
    descs = []
    for idx in derive_idxs:
        desc = analyze_line(lines[idx], issue, root, ref)
        if desc is None or desc.get("unsupported"):
            return None, desc.get("unsupported", "unsupported_shape") if desc else "unsupported_shape"
        descs.append((idx, desc))

    pin_entries = [("FIX_COMMIT_PIN", main_pin)]
    seen_consts = {"FIX_COMMIT_PIN"}
    for _idx, desc in descs:
        const = desc.get("pin_const")
        if const and const not in seen_consts:
            seen_consts.add(const)
            pin_entries.append((const, desc["pin"]))

    new_lines = list(lines)
    for idx, desc in descs:
        new_lines[idx] = replacement_line(desc, main_pin)

    # Replace the legacy `export VAR="${VAR:-HEAD}"` fallback with the pin,
    # so the exported reference can never drift back to HEAD.
    rewrite_vars = {d["var"] for _i, d in descs if d["kind"] in ("latest", "first")}
    for i, line in enumerate(new_lines):
        m = re.match(r'^(\s*export\s+)([A-Za-z_][A-Za-z0-9_]*)="\$\{\2:-HEAD\}"\s*$', line)
        if m and m.group(2) in rewrite_vars:
            new_lines[i] = '%s%s="${%s:-$FIX_COMMIT_PIN}"' % (m.group(1), m.group(2), m.group(2))

    # #3339: ANCHOR must default to the pin too (and expose FIX_REF for the lib).
    if issue == "3339":
        for i, line in enumerate(new_lines):
            if re.match(r'^ANCHOR="\$\{FIX_REF:-HEAD\}"\s*$', line):
                new_lines[i : i + 1] = [
                    'FIX_REF="${FIX_REF:-$FIX_COMMIT_PIN}"',
                    'ANCHOR="${FIX_REF:-$FIX_COMMIT_PIN}"',
                ]
                break

    new_lines = insert_pin_block(new_lines, pin_entries)
    new_text = "\n".join(new_lines)
    if text.endswith("\n"):
        new_text += "\n"
    changed = new_text != text
    if changed:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(new_text)
    return changed, None


def main():
    a = parse_args(sys.argv[1:])
    if not a.root:
        p = subprocess.run(["git", "rev-parse", "--show-toplevel"], stdout=subprocess.PIPE, text=True)
        if p.returncode != 0:
            usage(msg="ERROR: not a git repository (use --root DIR)")
        a.root = p.stdout.strip()
    if not os.path.isdir(a.root):
        usage(msg="ERROR: root is not a directory: %s" % a.root)
    root = os.path.realpath(a.root)
    allowlist_path = a.allowlist or os.path.join(root, "scripts", "evidence-pins-allowlist.txt")
    if not os.path.isabs(allowlist_path):
        allowlist_path = os.path.join(root, allowlist_path)
    text, baseline, entries = read_allowlist(allowlist_path)

    extra_rels = []
    for e in a.extras:
        ep = e if os.path.isabs(e) else os.path.join(root, e)
        if not os.path.isfile(ep):
            usage(msg="ERROR: --extra path not found: %s" % e)
        if os.path.isabs(e):
            # Store relative when inside root so allowlist never matches extras anyway.
            try:
                rel = os.path.relpath(ep, root)
            except ValueError:
                rel = e
        else:
            rel = e
        extra_rels.append(rel)
    allow_rel = list(entries)
    scope = []
    for rel in allow_rel + extra_rels:
        if rel not in scope:
            scope.append(rel)

    records = []
    manual = []
    pinable = 0
    total_derive = 0
    ambiguous_n = 0
    unsupported_n = 0

    for rel in scope:
        path = os.path.join(root, rel)
        if not os.path.isfile(path):
            unsupported_n += 1
            manual.append(("UNSUPPORTED_SHAPE", rel, "missing_file"))
            records.append({"rel": rel, "kind": "manual", "reason": "missing_file"})
            continue
        issue_m = re.match(r'^verify-([0-9]+)', os.path.basename(rel))
        issue = issue_m.group(1) if issue_m else None
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            file_lines = fh.read().splitlines()
        derive_idxs = find_derive_lines(file_lines)
        if not derive_idxs:
            records.append({"rel": rel, "kind": "clean", "derive": 0})
            continue
        total_derive += len(derive_idxs)
        if not issue:
            unsupported_n += 1
            manual.append(("UNSUPPORTED_SHAPE", rel, "no_issue_number"))
            records.append({"rel": rel, "kind": "manual", "derive": len(derive_idxs), "reason": "no_issue_number"})
            continue
        counts = provenance_counts(root, issue)
        if not counts:
            ambiguous_n += 1
            manual.append(("BASELINE_AMBIGUOUS", rel, "no_provenance"))
            records.append({"rel": rel, "kind": "manual", "derive": len(derive_idxs), "reason": "no_provenance"})
            continue
        ranked = counts.most_common()
        if len(ranked) > 1 and ranked[0][1] == ranked[1][1]:
            ambiguous_n += 1
            manual.append(("BASELINE_AMBIGUOUS", rel, "tied_mode"))
            records.append({"rel": rel, "kind": "manual", "derive": len(derive_idxs), "reason": "tied_mode"})
            continue
        main_pin = ranked[0][0]
        # Validate shapes before rewriting.
        bad = None
        for idx in derive_idxs:
            desc = analyze_line(file_lines[idx], issue, root, a.ref)
            if desc is None:
                bad = "unsupported_shape"
                break
            if desc.get("unsupported"):
                bad = desc["unsupported"]
                break
        if bad:
            unsupported_n += 1
            manual.append(("UNSUPPORTED_SHAPE", rel, bad))
            records.append({"rel": rel, "kind": "manual", "derive": len(derive_idxs), "reason": bad})
            continue
        pinable += 1
        records.append(
            {
                "rel": rel,
                "kind": "pinable",
                "issue": issue,
                "pin": main_pin,
                "derive": len(derive_idxs),
            }
        )

    print(
        "SCOPE=%d DERIVE_LINES=%d PINABLE=%d MANUAL=%d BASELINE_AMBIGUOUS=%d UNSUPPORTED=%d"
        % (len(scope), total_derive, pinable, len(manual), ambiguous_n, unsupported_n)
    )
    for kind, rel, reason in manual:
        print("%s %s reason=%s" % (kind, rel, reason))

    if not a.apply:
        sys.exit(0)

    applied = 0
    for rec in records:
        if rec["kind"] != "pinable":
            continue
        changed, err = rewrite_file(root, rec["rel"], rec["issue"], rec["pin"], a.ref)
        if err:
            print("UNSUPPORTED_SHAPE %s reason=%s" % (rec["rel"], err))
            manual.append(("UNSUPPORTED_SHAPE", rec["rel"], err))
            unsupported_n += 1
            continue
        if changed:
            applied += 1
    print("APPLIED=%d" % applied)

    # Prune allowlist entries that no longer carry a non-exempt derivation.
    remaining = []
    for rel in allow_rel:
        path = os.path.join(root, rel)
        still = False
        if os.path.isfile(path):
            with open(path, "r", encoding="utf-8", errors="replace") as fh:
                flines = fh.read().splitlines()
            still = len(find_derive_lines(flines)) > 0
        if still:
            remaining.append(rel)

    new_lines = []
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            new_lines.append(raw)
        else:
            if line in remaining:
                new_lines.append(raw)
    out_lines = []
    count_written = False
    for raw in new_lines:
        if re.match(r'^#[ \t]*baseline_count:', raw):
            out_lines.append("# baseline_count: %d" % len(remaining))
            count_written = True
        else:
            out_lines.append(raw)
    if not count_written:
        out_lines.insert(0, "# baseline_count: %d" % len(remaining))
    new_text = "\n".join(out_lines)
    if text.endswith("\n"):
        new_text += "\n"
    if new_text != text:
        with open(allowlist_path, "w", encoding="utf-8") as fh:
            fh.write(new_text)

    if manual:
        sys.exit(3)
    sys.exit(0)


if __name__ == "__main__":
    main()
PY

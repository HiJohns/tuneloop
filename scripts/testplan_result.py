#!/usr/bin/env python3
"""testplan_result.py — migrated `/testplan result` workflow.

Usage:
    scripts/testplan_result.py <plan#> [apply] [--apply] [--no-issue-close]
                               [--comment ID|URL] [--json]

Default is dry-run; pass `apply` (or `--apply`) to mutate GitHub. Missing or
invalid dispositions never cause close/reopen writes.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_lib import ReleaseError, command_output, default_repo, gh_bin, gh_issue_view  # noqa: E402

VALID_STATUSES = {"pass", "fail", "skip-external", "defer", "invalid-skip", "invalid-defer"}


def gh_repo_slug(repo: str) -> str:
    p = command_output([gh_bin(), "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"], cwd=repo, check=False)
    return (p.stdout or "").strip() or "HiJohns/tuneloop"


def plan_items(body: str) -> list[int]:
    m = re.search(r"<!--\s*testplan-items:\s*([0-9, ]*)\s*-->", body or "")
    if m:
        return [int(x) for x in re.findall(r"\d+", m.group(1))]
    items = [int(x) for x in re.findall(r"^\s*-\s*\[\s*\]\s*#(\d+)", body or "", re.M)]
    if items:
        return items
    m = re.search(r"##\s*Refs\s*\n+([^\n]+)", body or "")
    if m:
        return [int(x) for x in re.findall(r"#(\d+)", m.group(1))]
    return []


def parse_status_text(text: str) -> dict[str, Any]:
    s = text.strip()
    # Remove leading markdown bullets/quotes if any.
    s = re.sub(r"^[-*]\s+", "", s).strip()
    sk = re.match(r"^SKIP(?:\s*\[([^\]]*)\])?\s*[:：]?\s*(.*)$", s, re.I)
    if sk:
        tag = (sk.group(1) or "").strip().lower()
        reason = (sk.group(2) or "").strip()
        if tag == "external":
            return {"kind": "skip-external", "reason": reason, "raw": s}
        return {"kind": "invalid-skip", "reason": reason, "tag": tag or "none", "raw": s}
    m = re.match(r"^(PASS|FAIL|DEFER|BLOCKED|通过|失败|不通过|有问题|✅|❌)\s*[:：\-]?\s*(.*)$", s, re.I)
    if not m:
        return {"kind": "unknown", "reason": s, "raw": s}
    word = m.group(1).lower()
    reason = (m.group(2) or "").strip()
    if word in ("pass", "通过", "✅"):
        return {"kind": "pass", "reason": reason, "raw": s}
    if word in ("fail", "失败", "不通过", "有问题", "❌"):
        return {"kind": "fail", "reason": reason, "raw": s}
    # DEFER / BLOCKED
    refs = re.findall(r"(?:blocked_by|retest_plan)\s*[:=]\s*(#?[A-Za-z0-9_./-]*#?\d+)", reason, re.I)
    if not refs:
        return {"kind": "invalid-defer", "reason": reason, "raw": s}
    return {"kind": "defer", "reason": reason, "refs": refs, "raw": s}


def parse_results_comments(comments: list[dict[str, Any]], only_comment: str | None) -> list[dict[str, Any]]:
    """Extract status lines from `## Test Results` sections, in order."""
    entries: list[dict[str, Any]] = []
    if only_comment:
        # Match by URL suffix / database id if possible.
        target = str(only_comment).strip()
        chosen = None
        for c in comments:
            url = str(c.get("url", ""))
            cid = str(c.get("id", ""))
            if target == cid or url.endswith(target) or url.endswith("/" + target) or target in url:
                chosen = c
                break
        if chosen is None:
            return []
        comments_to_use = [chosen]
        force_parse = True
    else:
        comments_to_use = comments
        force_parse = False
    for c in comments_to_use:
        body = c.get("body") or ""
        if not isinstance(body, str):
            continue
        if force_parse or not only_comment:
            # Extract content after each `## Test Results` heading (at line start).
            sections = re.split(r"(?m)^##\s+Test Results\s*$", body)
            texts = sections[1:] if len(sections) > 1 else ([] if not force_parse else [body])
            for sec in texts:
                # Stop at next level-2 heading if the comment contains more sections.
                sec = re.split(r"(?m)^##\s+", sec, maxsplit=1)[0]
                for raw_line in sec.splitlines():
                    line = raw_line.strip()
                    if not line:
                        continue
                    if line.startswith("|"):
                        cells = [x.strip() for x in line.strip("|").split("|")]
                        if len(cells) < 2:
                            continue
                        mnum = re.search(r"#?(\d+)", cells[0])
                        if not mnum or set(cells[0].replace("#", "").strip()) <= set("-: "):
                            continue
                        if cells[1].lower().startswith("结果") or set(cells[1]) <= set("-: "):
                            continue
                        rest = "；".join(x for x in cells[2:] if x)
                        status_text = cells[1]
                        if rest:
                            status_text = status_text + ": " + rest
                        parsed = parse_status_text(status_text)
                        if parsed.get("kind") == "unknown":
                            continue
                        entries.append({"issue": int(mnum.group(1)), **parsed})
                        continue
                    m = re.match(r"^\s*(?:[-*]\s*)?#(\d+)\s*[:：-]?\s*(.*)$", line)
                    if m and m.group(2).strip():
                        parsed = parse_status_text(m.group(2))
                        if parsed.get("kind") == "unknown":
                            continue
                        entries.append({"issue": int(m.group(1)), **parsed})
    return entries


def origin_from_text(title: str, body: str, current_repo: str) -> tuple[str, int] | None:
    m = re.search(r"<!--\s*(?:ops-followup|followup):v1\s+origin=(?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|[A-Za-z0-9_.-]+)#)?" + r"#?(\d+)\s*-->", body or "", re.I)
    if m:
        ref = m.group(1)
        num = int(m.group(2))
        return normalize_repo_ref(ref, current_repo), num
    patterns = [
        r"^\[(?:Ops-)?Follow-?up of (?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|[A-Za-z0-9_.-]+)#)?#?(\d+)\]",
        r"^\[Sub-task of (?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|[A-Za-z0-9_.-]+)#)?#?(\d+)\]",
        r"^\[External-Dep of (?:([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+|[A-Za-z0-9_.-]+)#)?#?(\d+)\]",
    ]
    for pat in patterns:
        m = re.match(pat, title or "", re.I)
        if m:
            return normalize_repo_ref(m.group(1), current_repo), int(m.group(2))
    return None


def normalize_repo_ref(ref: str | None, current_repo: str) -> str:
    if not ref:
        return current_repo
    if "/" in ref:
        return ref
    owner = current_repo.split("/", 1)[0] if "/" in current_repo else "HiJohns"
    return f"{owner}/{ref}"


def issue_view_in_repo(repo_dir: str, issue_ref: tuple[str, int], current_repo: str) -> dict[str, Any]:
    r, n = issue_ref
    if r == current_repo:
        return gh_issue_view(repo_dir, n)
    p = command_output([
        gh_bin(), "issue", "view", str(n), "-R", r,
        "--json", "number,title,body,state,labels,comments",
    ], check=False)
    if p.returncode != 0:
        return {"number": n, "title": "", "body": "", "state": "UNKNOWN", "labels": [], "comments": []}
    try:
        return json.loads(p.stdout or "{}")
    except Exception:
        return {"number": n, "title": "", "body": "", "state": "UNKNOWN", "labels": [], "comments": []}




def resolve_root_issue(repo_dir: str, current_repo: str, issue_num: int, depth: int = 0) -> tuple[str, int]:
    if depth >= 5:
        return current_repo, issue_num
    view = issue_view_in_repo(repo_dir, (current_repo, issue_num), current_repo)
    origin = origin_from_text(view.get("title", ""), view.get("body", ""), current_repo)
    if not origin:
        return current_repo, issue_num
    if origin == (current_repo, issue_num):
        return origin
    return resolve_root_issue(repo_dir, origin[0], origin[1], depth + 1)


def labels_of_view(view: dict[str, Any]) -> set[str]:
    out = set()
    for l in view.get("labels") or []:
        if isinstance(l, dict):
            out.add(l.get("name", ""))
        elif isinstance(l, str):
            out.add(l)
    return out


def comment_exists(comments: list[dict[str, Any]], marker: str) -> bool:
    return any(marker in (c.get("body") or "") for c in comments)


def add_comment(repo_dir: str, repo_slug: str, num: int, body: str, current_repo: str) -> None:
    path = write_temp_body(body)
    try:
        args = [gh_bin(), "issue", "comment", str(num)]
        if repo_slug != current_repo:
            args += ["-R", repo_slug]
        args += ["--body-file", path]
        if repo_slug == current_repo:
            command_output(args, cwd=repo_dir, check=True)
        else:
            command_output(args, check=True)
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


def write_temp_body(body: str) -> str:
    fd, path = tempfile.mkstemp(prefix="testplan-result-", suffix=".md")
    with os.fdopen(fd, "w", encoding="utf-8") as fp:
        fp.write(body)
    return path


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("plan", type=int)
    ap.add_argument("apply_pos", nargs="?", default="")
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--no-issue-close", action="store_true")
    ap.add_argument("--comment", default="")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--repo", default="")
    args = ap.parse_args()
    apply = bool(args.apply or args.apply_pos == "apply")
    if args.apply_pos and args.apply_pos not in ("apply",):
        print(f"ERROR: unknown positional argument: {args.apply_pos}", file=sys.stderr)
        return 2
    repo_dir = str(Path(args.repo).resolve()) if args.repo else default_repo()
    current_repo = gh_repo_slug(repo_dir)
    try:
        plan = gh_issue_view(repo_dir, args.plan)
    except Exception as exc:  # noqa: BLE001
        print(f"ERROR: cannot read plan #{args.plan}: {exc}", file=sys.stderr)
        return 2
    if str(plan.get("state", "")).upper() != "OPEN":
        print("PLAN_ALREADY_CLOSED")
        return 0
    items = plan_items(plan.get("body", ""))
    if not items:
        print("ERROR: no testplan items found in plan body", file=sys.stderr)
        return 2
    comments = plan.get("comments", []) or []
    if args.comment:
        found = None
        for c in comments:
            target = str(args.comment)
            if target == str(c.get("id", "")) or target in str(c.get("url", "")):
                found = c
                break
        if found is None and str(args.comment).isdigit():
            p = command_output([
                gh_bin(), "api", f"repos/{current_repo}/issues/comments/{args.comment}",
            ], cwd=repo_dir, check=False)
            if p.returncode == 0 and p.stdout.strip():
                try:
                    found = json.loads(p.stdout)
                except Exception:
                    found = None
        if found is None:
            print(f"ERROR: comment not found: {args.comment}", file=sys.stderr)
            return 2
        comments = [found]

    entries = parse_results_comments(comments, args.comment or None)
    latest: dict[int, dict[str, Any]] = {}
    override_count = 0
    for e in entries:
        if e["issue"] in latest:
            override_count += 1
        latest[e["issue"]] = e

    missing = []
    invalid_skip = []
    invalid_defer = []
    for item in items:
        e = latest.get(item)
        if e is None:
            missing.append(item)
        elif e["kind"] == "invalid-skip":
            invalid_skip.append((item, e.get("tag", "none"), e.get("reason", "")))
        elif e["kind"] == "invalid-defer":
            invalid_defer.append((item, e.get("reason", "")))
    valid_items = [i for i in items if i in latest and latest[i]["kind"] in ("pass", "fail", "skip-external", "defer")]
    missing = sorted(set(missing))

    if args.json:
        preview = {
            "plan": args.plan,
            "items": items,
            "missing": missing,
            "invalid_skip": [{"issue": i, "tag": t, "reason": r} for i, t, r in invalid_skip],
            "invalid_defer": [{"issue": i, "reason": r} for i, r in invalid_defer],
            "overridden": override_count,
            "dispositions": {str(k): {"kind": v["kind"], "reason": v.get("reason", "")} for k, v in latest.items()},
            "apply": apply,
        }
        print(json.dumps(preview, ensure_ascii=False, indent=2))
        if not apply:
            return 0

    can_write = (not missing and not invalid_skip and not invalid_defer)
    if not can_write:
        print(f"PLAN={args.plan} MISSING={len(missing)} INVALID_SKIP={len(invalid_skip)} INVALID_DEFER={len(invalid_defer)} APPLY={int(apply)}")
        if missing:
            print("MISSING_ITEMS=" + ",".join(map(str, missing)))
        for i, t, r in invalid_skip:
            print(f"INVALID_SKIP: #{i} {t}")
        for i, r in invalid_defer:
            print(f"INVALID_DEFER: #{i} {r}")
        if apply:
            # leave plan open; no close/reopen writes happened
            print("PLAN_OPEN=1")
            return 1
        return 0

    # Non-apply: just report.
    if not apply:
        print(f"PLAN={args.plan} DRY_RUN=1 ITEMS={len(items)} DISPOSITIONS={len(valid_items)} OVERRIDDEN={override_count}")
        for item in items:
            e = latest[item]
            print(f"WOULD {e['kind'].upper()} #{item} {e.get('reason', '')}".rstrip())
        return 0

    # Apply dispositions.
    counts = {"pass": 0, "fail": 0, "skip": 0, "defer": 0}
    noop = 0
    reopened = 0
    reopen_failed = 0
    cross_repo_manual = 0
    closed_acceptance = 0
    root_actions: list[str] = []

    def issue_state(num: int, repo_slug: str | None = None) -> str:
        r = repo_slug or current_repo
        if r == current_repo:
            p = command_output([gh_bin(), "issue", "view", str(num), "--json", "state"], cwd=repo_dir, check=False)
        else:
            p = command_output([gh_bin(), "issue", "view", str(num), "-R", r, "--json", "state"], check=False)
        if p.returncode != 0:
            return "UNKNOWN"
        try:
            return str(json.loads(p.stdout or "{}").get("state", "UNKNOWN")).upper()
        except Exception:
            return "UNKNOWN"

    def issue_comments(num: int, repo_slug: str) -> list[dict[str, Any]]:
        if repo_slug == current_repo:
            v = gh_issue_view(repo_dir, num, "number,state,labels,comments")
        else:
            v = issue_view_in_repo(repo_dir, (repo_slug, num), current_repo)
        return v.get("comments", []) or []

    def post_comment_if_missing(num: int, repo_slug: str, body: str, marker: str) -> bool:
        if comment_exists(issue_comments(num, repo_slug), marker):
            return False
        add_comment(repo_dir, repo_slug, num, body, current_repo)
        return True

    def do_root_reopen(root_repo: str, root_num: int, item_num: int, reason: str) -> bool:
        nonlocal reopened, reopen_failed, cross_repo_manual
        marker = f"<!-- testplan-result:plan={args.plan} item={item_num} -->"
        body = (
            f"测试计划 #{args.plan} 失败项 #{item_num}：{reason or '测试未通过'}\n\n"
            f"验收环境：预生产/测试计划 #{args.plan}\n\n{marker}"
        )
        view = issue_view_in_repo(repo_dir, (root_repo, root_num), current_repo)
        state = str(view.get("state", "UNKNOWN")).upper()
        labels = labels_of_view(view)
        comments = view.get("comments", []) or []
        if root_repo == current_repo:
            if state == "CLOSED":
                fd, cpath = tempfile.mkstemp(prefix=f"testplan-root-{root_num}-", suffix=".md", dir=str(Path(repo_dir) / "tmp"))
                try:
                    with os.fdopen(fd, "w", encoding="utf-8") as fp:
                        fp.write(body)
                    gh_bin_open = os.environ.get("OPENCODE_GH_BIN", str(Path.home() / ".config/opencode/scripts/opencode_gh.sh"))
                    p = command_output(["bash", gh_bin_open, "reopen", str(root_num), cpath], cwd=repo_dir, check=False)
                    if p.returncode != 0:
                        reopen_failed += 1
                        root_actions.append(f"ROOT_REOPEN_FAILED:#{root_num}")
                        return False
                    reopened += 1
                    root_actions.append(f"ROOT_REOPENED:#{root_num}")
                    return True
                finally:
                    try:
                        os.unlink(cpath)
                    except OSError:
                        pass
            # open same repo
            changed = False
            if "status:done" in labels:
                command_output([
                    gh_bin(), "issue", "edit", str(root_num), "--remove-label", "status:done", "--add-label", "status:todo",
                ], cwd=repo_dir, check=True)
                labels.discard("status:done")
                labels.add("status:todo")
                changed = True
                reopened += 1
                root_actions.append(f"ROOT_RETODO:#{root_num}")
            posted = post_comment_if_missing(root_num, root_repo, body, marker)
            if not changed and not posted:
                noop += 1
            elif posted:
                root_actions.append(f"ROOT_COMMENTED:#{root_num}")
            return True
        # cross-repo
        if state == "CLOSED":
            p = command_output([gh_bin(), "issue", "reopen", str(root_num), "-R", root_repo], check=False)
            if p.returncode != 0:
                reopen_failed += 1
                root_actions.append(f"CROSS_REOPEN_FAILED:{root_repo}#{root_num}")
                return False
        lp = command_output([gh_bin(), "label", "list", "-R", root_repo, "--limit", "1000", "--json", "name"], check=False)
        label_names: set[str] = set()
        try:
            label_names = {x.get("name", "") for x in json.loads(lp.stdout or "[]")}
        except Exception:
            pass
        if "status:todo" in label_names:
            command_output([gh_bin(), "issue", "edit", str(root_num), "-R", root_repo, "--add-label", "status:todo"], check=False)
            reopened += 1
            root_actions.append(f"CROSS_REOPENED:{root_repo}#{root_num}")
            post_comment_if_missing(root_num, root_repo, body, marker)
            return True
        cross_repo_manual += 1
        root_actions.append(f"CROSS_REPO_MANUAL:{root_repo}#{root_num}")
        post_comment_if_missing(root_num, root_repo, body, marker)
        return False

    for item in items:
        e = latest[item]
        kind = e["kind"]
        reason = e.get("reason", "")
        marker = f"<!-- testplan-result:plan={args.plan} item={item} -->"
        if kind == "pass":
            counts["pass"] += 1
            if args.no_issue_close:
                noop += 1
                continue
            st = issue_state(item)
            if st == "CLOSED":
                noop += 1
            else:
                command_output([gh_bin(), "issue", "close", str(item), "--reason", "completed"], cwd=repo_dir, check=True)
                closed_acceptance += 1
        elif kind == "fail":
            counts["fail"] += 1
            root_repo, root_num = resolve_root_issue(repo_dir, current_repo, item)
            root_same = (root_repo == current_repo and root_num == item)
            if args.no_issue_close:
                noop += 1
                continue
            ok_root = do_root_reopen(root_repo, root_num, item, reason)
            if not ok_root:
                continue
            if root_same:
                # Failure belongs to the issue itself: keep it open in todo for rework.
                command_output([gh_bin(), "issue", "edit", str(item), "--remove-label", "status:readyForConfirm", "--add-label", "status:todo"], cwd=repo_dir, check=False)
                post_comment_if_missing(item, current_repo, f"测试计划 #{args.plan} 验收失败，已转 status:todo 返工。\n\n{marker}", marker)
                continue
            # close acceptance issue
            st = issue_state(item)
            body = f"测试未通过，根因 #{root_num} 已重开；本验收单关闭，后续以测试计划 #{args.plan} 为准。\n\n{marker}"
            if st == "CLOSED":
                post_comment_if_missing(item, current_repo, body, marker)
                noop += 1
            else:
                post_comment_if_missing(item, current_repo, body, marker)
                command_output([gh_bin(), "issue", "close", str(item), "--reason", "not planned"], cwd=repo_dir, check=True)
                closed_acceptance += 1
        elif kind == "skip-external":
            counts["skip"] += 1
            if args.no_issue_close:
                noop += 1
                continue
            body = f"SKIP[external]: {reason}；测试计划 #{args.plan} 记录。\n\n{marker}"
            st = issue_state(item)
            if st == "CLOSED":
                post_comment_if_missing(item, current_repo, body, marker)
                noop += 1
            else:
                post_comment_if_missing(item, current_repo, body, marker)
                command_output([gh_bin(), "issue", "close", str(item), "--reason", "not planned"], cwd=repo_dir, check=True)
                closed_acceptance += 1
        elif kind == "defer":
            counts["defer"] += 1
            # no issue mutation
            noop += 0

    can_close_plan = (
        not missing and not invalid_skip and not invalid_defer
        and reopen_failed == 0 and cross_repo_manual == 0
    )
    plan_closed = 0
    if can_close_plan:
        summary_body = (
            f"PASS={counts['pass']} FAIL={counts['fail']} SKIP={counts['skip']} DEFER={counts['defer']} "
            f"REOPENED={reopened}\n"
            f"<!-- testplan-result-summary:plan={args.plan} -->"
        )
        post_comment_if_missing(args.plan, current_repo, summary_body, f"<!-- testplan-result-summary:plan={args.plan} -->")
        command_output([gh_bin(), "issue", "close", str(args.plan), "--reason", "completed"], cwd=repo_dir, check=True)
        plan_closed = 1
    else:
        # keep open and explain why
        summary_body = (
            f"PASS={counts['pass']} FAIL={counts['fail']} SKIP={counts['skip']} DEFER={counts['defer']} "
            f"MISSING={len(missing)} INVALID_SKIP={len(invalid_skip)} INVALID_DEFER={len(invalid_defer)} "
            f"REOPEN_FAILED={reopen_failed} CROSS_REPO_MANUAL={cross_repo_manual}\n"
            f"<!-- testplan-result-progress:plan={args.plan} -->"
        )
        # Post progress note only if this exact body is not already present.
        existing_bodies = {(c.get("body") or "") for c in issue_comments(args.plan, current_repo)}
        if summary_body not in existing_bodies:
            add_comment(repo_dir, current_repo, args.plan, summary_body, current_repo)

    print(
        f"PLAN={args.plan} PASS={counts['pass']} FAIL={counts['fail']} SKIP={counts['skip']} "
        f"DEFER={counts['defer']} MISSING={len(missing)} INVALID_SKIP={len(invalid_skip)} "
        f"INVALID_DEFER={len(invalid_defer)} CLOSED={closed_acceptance} REOPENED={reopened} "
        f"CROSS_REPO_MANUAL={cross_repo_manual} REOPEN_FAILED={reopen_failed} NOOP={noop} "
        f"PLAN_CLOSED={plan_closed} OVERRIDDEN={override_count}"
    )
    for act in root_actions:
        print(act)
    return 0 if (can_close_plan or reopen_failed == 0) else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except ReleaseError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        raise SystemExit(1)

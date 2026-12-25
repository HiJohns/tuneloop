#!/usr/bin/env python3
"""Programmatic prerelease workflow for tuneloop.

This is the single implementation used by both `/prerelease` (manual) and
`scripts/wait-confirm-daemon.sh` (scheduled). It:
  * fetches origin, works from origin/develop (never local uncommitted edits)
  * builds in a detached git worktree so the active dev checkout is untouched
  * brings develop into main and bumps VERSION (existing release strategy)
  * skips docs-only / already-up-to-date builds; server vs weapp decided separately
  * compares server state from the live preprod /api/config build number
  * compares weapp state from the Dashboard Issue (miniprogram-ci cannot query
    the current miniProgram experience version; missing state => fresh upload)
  * builds/deploys server+H5 via make release (preprod) and weapp via
    make weapp-build-pre + weapp-upload-dev
  * verifies service health/logs/API smoke; rolls back and records evidence on failure
  * updates the Dashboard Issue, waitForConfirm -> readyForConfirm and testplan attach
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sys
import time
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_lib import (  # noqa: E402
    Dashboard, Logger, ReleaseError, Worktree, build_matches_commit, bump_patch_version,
    clean_env, collect_service_evidence, default_repo, diff_paths, docs_only, format_weapp_state,
    gh_bin, gh_issue_view, gh_list_open_issues, git, git_text, is_ancestor, make_bin, preprod_health_snapshot,
    remote_config, remote_snapshot, resolve_build_commit, resolve_commit, rollback_environment,
    poll_attempts, poll_interval,
    server_relevant_paths, service_health_check, utc_iso, utc_now, utc_stamp, weapp_relevant_paths,
)


def parse_args() -> argparse.Namespace:
    ap = argparse.ArgumentParser(description="tuneloop prerelease workflow")
    ap.add_argument("--repo", default="")
    ap.add_argument("--apply", action="store_true", help="execute (default: dry-run)")
    ap.add_argument("--dry-run", action="store_true", help="explicit dry-run")
    ap.add_argument("--force-server", action="store_true")
    ap.add_argument("--force-weapp", action="store_true")
    ap.add_argument("--force-all", action="store_true")
    ap.add_argument("--source", default="manual", help="manual|daemon")
    ap.add_argument("--reason", default="")
    ap.add_argument("--skip-ready", action="store_true")
    ap.add_argument("--skip-testplan", action="store_true")
    ap.add_argument("--skip-render-smoke", action="store_true")
    return ap.parse_args()


def run_render_smoke(environment: str, repo: str, logger: Logger) -> tuple[bool, str]:
    script = Path(repo) / "scripts" / "prerelease-smoke" / "smoke.mjs"
    if not script.is_file():
        return True, "SKIP:smoke.mjs-missing"
    base = "https://preweb.cadenzayueqi.com" if environment == "preprod" else "https://web.cadenzayueqi.com"
    env = clean_env()
    if Path("/tmp/opencode/pw-smoke").is_dir() and not env.get("PW_MODULE_DIR"):
        env["PW_MODULE_DIR"] = "/tmp/opencode/pw-smoke"
    p = logger.run(["node", str(script), "--base", base], cwd=repo, env=env, check=False, timeout=180)
    if p.returncode == 0:
        return True, "PASS"
    if p.returncode == 78:
        logger.warn("render smoke skipped (playwright/chromium missing; exit 78 is not PASS/FAIL)")
        return True, "SKIP:render-deps-missing"
    return False, f"render smoke failed (rc={p.returncode})"


def determine_plan(repo: str, *, origin_develop: str, origin_main: str, preprod_cfg: dict[str, Any],
                   pre_weapp: dict[str, Any] | None, force_server: bool, force_weapp: bool) -> dict[str, Any]:
    """Decide whether a new release commit is needed and which artifacts changed.

    The returned dict has mode:
      - skip_docs_only
      - create_release_commit
      - deploy_existing_main
      - skip_up_to_date
    and server_needed / weapp_needed booleans when known.
    """
    preprod_empty = not preprod_cfg.get("healthy") or not preprod_cfg.get("build")
    preprod_build = preprod_cfg.get("build") or ""
    base_commit = resolve_build_commit(repo, preprod_build)
    main_matches = build_matches_commit(preprod_build, origin_main)
    develop_ahead = not is_ancestor(repo, origin_develop, origin_main)
    pending_paths = diff_paths(repo, origin_main, origin_develop) if develop_ahead else []

    def evaluate(target_commit: str) -> dict[str, Any]:
        if force_server or preprod_empty:
            server_needed = True
        elif base_commit:
            server_needed = bool(server_relevant_paths(diff_paths(repo, base_commit, target_commit)))
        else:
            server_needed = True
        if force_weapp or preprod_empty or not pre_weapp or not pre_weapp.get("commit"):
            weapp_needed = True
        else:
            last_commit = resolve_commit(repo, str(pre_weapp.get("commit")))
            if not last_commit:
                weapp_needed = True
            else:
                weapp_needed = bool(weapp_relevant_paths(diff_paths(repo, last_commit, target_commit)))
        return {"server_needed": server_needed, "weapp_needed": weapp_needed, "target_commit": target_commit}

    # Evaluate what origin/main itself currently needs.
    main_eval = evaluate(origin_main)

    if develop_ahead:
        meaningful_pending = [p for p in pending_paths if p != "VERSION"]
        if meaningful_pending and docs_only(meaningful_pending):
            if main_eval["server_needed"] or main_eval["weapp_needed"]:
                return {
                    "mode": "deploy_existing_main",
                    "target_commit": origin_main,
                    "pending_paths": pending_paths,
                    **main_eval,
                }
            return {
                "mode": "skip_docs_only",
                "target_commit": origin_main,
                "pending_paths": pending_paths,
                "server_needed": False,
                "weapp_needed": False,
            }
        # Non-doc develop changes: a new merge+bump release commit will be created.
        # For plan display, estimate actions from pending paths + preprod state.
        est_server = force_server or preprod_empty
        if not est_server:
            if base_commit:
                est_server = bool(server_relevant_paths(diff_paths(repo, base_commit, origin_develop)))
            else:
                est_server = True
        if force_weapp or preprod_empty or not pre_weapp or not pre_weapp.get("commit"):
            est_weapp = True
        else:
            last_commit = resolve_commit(repo, str(pre_weapp.get("commit")))
            est_weapp = (not last_commit) or bool(weapp_relevant_paths(diff_paths(repo, last_commit, origin_develop)))
        return {
            "mode": "create_release_commit",
            "target_commit": origin_main,
            "pending_paths": pending_paths,
            "server_needed": est_server,
            "weapp_needed": est_weapp,
            "estimated": True,
        }

    if main_eval["server_needed"] or main_eval["weapp_needed"]:
        return {
            "mode": "deploy_existing_main",
            "target_commit": origin_main,
            "pending_paths": [],
            **main_eval,
        }
    return {
        "mode": "skip_up_to_date",
        "target_commit": origin_main,
        "pending_paths": [],
        "server_needed": False,
        "weapp_needed": False,
    }


def create_release_commit(repo: str, origin_main: str, origin_develop: str, logger: Logger) -> tuple[Worktree, str, str, str]:
    """Merge origin/develop into origin/main + bump patch VERSION, push main, return worktree/commit/version/old_main."""
    wt = Worktree(repo, origin_main, "commit")
    wt.create(logger)
    try:
        merge_msg = "Merge origin/develop into main (prerelease release)"
        logger.run(["git", "-C", wt.path, "merge", "--no-ff", origin_develop, "-m", merge_msg], check=True)
        version_path = Path(wt.path) / "VERSION"
        old_version = version_path.read_text(encoding="utf-8").strip()
        new_version = bump_patch_version(old_version)
        version_path.write_text(new_version + "\n", encoding="utf-8")
        logger.run(["git", "-C", wt.path, "add", "VERSION"], check=True)
        model = os.environ.get("OPENCODE_MODEL", "prerelease")
        logger.run([
            "git", "-C", wt.path, "commit", "-m", f"chore(release): bump VERSION to {new_version}",
            "-m", f"Model: {model}",
        ], check=True)
        target_commit = git_text(wt.path, "rev-parse", "HEAD")
        logger.run(["git", "-C", wt.path, "push", "origin", "HEAD:main"], check=True)
        logger.info(f"release commit pushed to main: {target_commit[:12]} (v{new_version})")
        return wt, target_commit, new_version, origin_main
    except Exception:
        wt.cleanup()
        raise


def summarize_changes(waiters: list[dict[str, Any]], target_commit: str, repo: str,
                      old_base: str | None = None) -> str:
    items = []
    for w in sorted(waiters, key=lambda x: int(x.get("number", 0))):
        num = w.get("number")
        title = str(w.get("title", "")).strip()
        if num:
            items.append(f"#{num} {title}".strip())
    if items:
        text = "; ".join(items)
        if len(text) > 900:
            text = text[:897] + "..."
        return text
    # Fallback: commit subjects in the released range.
    if old_base and old_base != target_commit:
        p = git(repo, "log", "--oneline", "--no-merges", f"{old_base}..{target_commit}", check=False)
        lines = [line.split(" ", 1)[1] if " " in line else line for line in p.stdout.splitlines() if line.strip()]
        if lines:
            text = "; ".join(lines[:8])
            if len(lines) > 8:
                text += f" (+{len(lines) - 8} commits)"
            return text[:900]
    return "-"


def build_and_upload_weapp(worktree: str, repo: str, logger: Logger, *,
                           mode: str, archive: str, app_version: str, desc: str) -> dict[str, Any]:
    env = clean_env()
    rel_dir = str(Path(repo) / "releases")
    if mode == "pre":
        build_target = "weapp-build-pre"
        upload_target = "weapp-upload-dev"
    else:
        build_target = "weapp-build-prod"
        upload_target = "weapp-upload-prod"
    logger.run(
        [make_bin(), build_target, f"VERSION={archive}", f"WEAPP_RELEASE_DIR={rel_dir}"],
        cwd=worktree, env=env, check=True,
    )
    archive_dir = Path(rel_dir) / ("weapp-pre" if mode == "pre" else "weapp-prod") / archive / "dist-weapp"
    if not archive_dir.is_dir():
        raise ReleaseError(f"weapp archive missing after build: {archive_dir}")
    logger.run(
        [
            make_bin(), upload_target, f"VERSION={archive}", f"APP_VERSION={app_version}",
            f"DESC={desc}", f"WEAPP_RELEASE_DIR={rel_dir}",
        ],
        cwd=worktree, env=env, check=True,
    )
    commit = git_text(worktree, "rev-parse", "HEAD")
    short = git_text(worktree, "rev-parse", "--short", "HEAD")
    return {
        "version": app_version,
        "archive": archive,
        "commit": commit,
        "frontend_version": f"1.0.{short}",
        "uploaded_at": utc_iso(),
    }


def main() -> int:
    args = parse_args()
    apply = bool(args.apply and not args.dry_run)
    force_server = bool(args.force_server or args.force_all)
    force_weapp = bool(args.force_weapp or args.force_all)
    repo = str(Path(args.repo).resolve()) if args.repo else default_repo()
    stamp = utc_stamp()
    log_dir = Path(repo) / "tmp" / "release" / f"prerelease-{stamp}"
    log_dir.mkdir(parents=True, exist_ok=True)
    logger = Logger(log_dir / "release.log")
    worktree: Worktree | None = None
    target_commit = ""
    server_deployed = False
    deploy_started = False
    rollback_info: dict[str, Any] = {}
    prev_nrestarts = "unknown"
    preprod_before_cfg: dict[str, Any] = {}

    def fail_prerelease(reason: str, problems: list[str], *, evidence_extra: str = "") -> int:
        nonlocal worktree
        logger.error(f"prerelease failed: {reason}")
        for item in problems:
            logger.error(f"  - {item}")
        evidence = collect_service_evidence(
            "preprod", log_dir, logger,
            extra="\n".join([f"reason: {reason}", *[f"- {p}" for p in problems], evidence_extra]).strip(),
        )
        logger.error(f"evidence saved: {evidence}")
        need_rollback = server_deployed or deploy_started
        if not need_rollback and rollback_info.get("zip"):
            # A failed make release may have partially deployed before returning
            # non-zero; inspect the live config before deciding whether to roll back.
            try:
                now_cfg = remote_config("preprod", logger=None)
                old_cfg = preprod_before_cfg or {}
                if (not now_cfg.get("healthy")
                        or now_cfg.get("build") != (old_cfg.get("build") or "")
                        or now_cfg.get("version") != (old_cfg.get("version") or "")):
                    need_rollback = True
            except Exception:  # noqa: BLE001
                need_rollback = True
        if need_rollback:
            rb = rollback_environment("preprod", rollback_info, logger)
            with evidence.open("a", encoding="utf-8") as fp:
                fp.write("\n## rollback\n")
                fp.write(f"- attempted: {rb.get('attempted')}\n- ok: {rb.get('ok')}\n")
                fp.write(f"- zip: {rb.get('zip')}\n")
                fp.write("```\n" + str(rb.get("detail", ""))[-4000:] + "\n```\n")
            # Refresh evidence after rollback as well (config/status now).
            try:
                post = collect_service_evidence("preprod", log_dir, logger, extra="post-rollback snapshot")
                if post != evidence:
                    logger.info(f"post-rollback evidence saved: {post}")
            except Exception as exc:  # noqa: BLE001
                logger.warn(f"could not collect post-rollback evidence: {exc}")
        try:
            dash = Dashboard.find(repo)
            if dash is not None:
                key = hashlib.sha256((reason + "\n" + "\n".join(problems)).encode()).hexdigest()[:12]
                marker = f"<!-- prerelease-failure:v1 key={key} -->"
                existing = gh_issue_view(repo, dash.number, "comments").get("comments", []) or []
                if any(marker in (c.get("body") or "") for c in existing):
                    logger.info(f"duplicate dashboard failure comment suppressed (key={key})")
                else:
                    msg = [
                        "## Prerelease FAILED",
                        "",
                        f"- time: {utc_iso()}",
                        f"- reason: {reason}",
                        f"- evidence: `{evidence.relative_to(repo) if str(evidence).startswith(repo) else evidence}`",
                    ]
                    if problems:
                        msg += ["", "### problems", *[f"- {x}" for x in problems]]
                    if server_deployed or deploy_started:
                        msg += [f"- rollback: attempted={rollback_info.get('zip', '')}"]
                    msg += ["", marker]
                    dash.comment("\n".join(msg), logger)
        except Exception as exc:  # noqa: BLE001
            logger.warn(f"could not post failure comment to dashboard: {exc}")
        if worktree is not None:
            worktree.cleanup()
            worktree = None
        print(f"PRERELEASE_RESULT=FAIL\nLOG={log_dir / 'release.log'}\nEVIDENCE={evidence}")
        return 1

    try:
        if worktree is None:
            logger.info(f"prerelease start source={args.source} repo={repo} apply={int(apply)}")
            logger.run(["git", "-C", repo, "fetch", "origin", "--prune", "-q"], check=True)
            origin_develop = resolve_commit(repo, "origin/develop")
            origin_main = resolve_commit(repo, "origin/main")
            if not origin_develop or not origin_main:
                raise ReleaseError("origin/develop or origin/main not available after fetch")

            dashboard = Dashboard.find(repo) if not apply else Dashboard.ensure(repo, logger=logger, create=True)
            if dashboard is None:
                logger.info("release dashboard issue does not exist yet (would be created on apply)")
            pre_weapp = dashboard.weapp_state("preprod_weapp") if dashboard else None

            snap_before = remote_snapshot("preprod", logger)
            preprod_before_cfg = remote_config("preprod", logger)
            preprod_empty = not preprod_before_cfg.get("healthy") or not preprod_before_cfg.get("build")
            health_before = preprod_health_snapshot(logger)
            prev_nrestarts = health_before.get("nrestarts_before", "unknown")
            rollback_info = dict(snap_before)
            rollback_info["config"] = preprod_before_cfg
            preprod_after: dict[str, Any] = preprod_before_cfg

            waiters = gh_list_open_issues(repo, "status:waitForConfirm")
            plan = determine_plan(
                repo, origin_develop=origin_develop, origin_main=origin_main,
                preprod_cfg=preprod_before_cfg, pre_weapp=pre_weapp,
                force_server=force_server, force_weapp=force_weapp,
            )
            logger.info(f"preprod before: version={preprod_before_cfg.get('version', '-')} build={preprod_before_cfg.get('build') or '<empty>'}")
            logger.info(f"origin/develop={origin_develop[:12]} origin/main={origin_main[:12]}")
            logger.info(f"plan mode={plan['mode']} server_needed={plan['server_needed']} weapp_needed={plan['weapp_needed']} waiters={len(waiters)}")
            if plan["mode"] == "create_release_commit":
                old_v = git_text(repo, "show", f"{origin_main}:VERSION").strip()
                logger.info(f"planned target: merge origin/develop into main, bump VERSION {old_v} -> {bump_patch_version(old_v)}")
            if pre_weapp:
                logger.info(f"preprod weapp (dashboard): {format_weapp_state(pre_weapp)}")
            elif not preprod_empty:
                logger.info("preprod weapp state missing in dashboard -> treated as fresh upload requirement")

            if not apply:
                print(f"PRERELEASE_DRY_RUN=1")
                print(f"MODE={plan['mode']}")
                print(f"PREPROD_VERSION={preprod_before_cfg.get('version', '-')}")
                print(f"PREPROD_BUILD={preprod_before_cfg.get('build') or '-'}")
                print(f"TARGET_BUILD={plan['target_commit'][:12]}")
                print(f"SERVER_NEEDED={int(plan['server_needed'])}")
                print(f"WEAPP_NEEDED={int(plan['weapp_needed'])}")
                print(f"WAITERS={len(waiters)}")
                print(f"DASHBOARD={('#' + str(dashboard.number)) if dashboard else 'missing(would create)'}")
                print(f"ROLLBACK_ZIP={rollback_info.get('zip') or '-'}")
                return 0

            # In apply mode the dashboard must exist for state/notes.
            assert dashboard is not None

            if plan["mode"] in ("skip_docs_only", "skip_up_to_date"):
                # No build/deploy needed; still verify preprod is reachable/healthy
                # and proceed to acceptance/testplan updates.
                logger.info(f"skipping build/deploy: mode={plan['mode']}")
                ok, problems, _info = service_health_check(
                    "preprod", logger, prev_nrestarts=prev_nrestarts, run_api_smoke=False, repo=repo,
                )
                if not ok:
                    return fail_prerelease(f"preprod unhealthy while planning skip ({plan['mode']})", problems)
                server_action = "skipped (unchanged)"
                weapp_action = "skipped (unchanged)"
                effective_weapp = pre_weapp or {}
                target_version = str(preprod_before_cfg.get("version") or "-")
                target_build = str(preprod_before_cfg.get("build") or "")
                waiters_before = len(waiters)
                result_mode = plan["mode"]
                # Do not add a dashboard prerelease row when nothing was published.
            else:
                # Materialize target commit.
                old_main_for_changes = origin_main
                if plan["mode"] == "create_release_commit":
                    worktree, target_commit, target_version, old_main_for_changes = create_release_commit(
                        repo, origin_main, origin_develop, logger,
                    )
                    # Re-evaluate after creating the commit; it also validates actual actions.
                    eval2 = determine_plan(
                        repo, origin_develop=origin_develop, origin_main=target_commit,
                        preprod_cfg=preprod_before_cfg, pre_weapp=pre_weapp,
                        force_server=force_server, force_weapp=force_weapp,
                    )
                    # determine_plan sees origin_main=target_commit and develop_ahead false
                    # (origin/develop is an ancestor of target_commit), so this is the real evaluation.
                    server_needed = eval2["server_needed"]
                    weapp_needed = eval2["weapp_needed"]
                    if not server_needed and not weapp_needed:
                        # Should be impossible for non-doc changes; fail safe instead of silently skipping.
                        raise ReleaseError("created release commit but neither server nor weapp needs update")
                else:
                    target_commit = origin_main
                    target_version = git_text(repo, "show", f"{target_commit}:VERSION").strip()
                    server_needed = bool(plan["server_needed"])
                    weapp_needed = bool(plan["weapp_needed"])
                    worktree = Worktree(repo, target_commit, "build")
                    worktree.create(logger)

                assert worktree is not None
                short = git_text(worktree.path, "rev-parse", "--short", "HEAD")
                target_version = (Path(worktree.path) / "VERSION").read_text(encoding="utf-8").strip()
                logger.info(f"target commit={target_commit[:12]} version={target_version} short={short}")

                if server_needed:
                    # Data-migration gate base: live preprod build commit if resolvable,
                    # otherwise previous main / target itself (existing Makefile gate).
                    gate_base = resolve_build_commit(repo, preprod_before_cfg.get("build", "")) or old_main_for_changes or target_commit
                    env = clean_env()
                    p = logger.run([
                        make_bin(), "release",
                        f"RELEASE_DIR={Path(repo) / 'releases'}",
                        f"RELEASE_BASE={gate_base}",
                        "RELEASE_HEAD=HEAD",
                    ], cwd=worktree.path, env=env, check=False)
                    if p.returncode != 0:
                        return fail_prerelease(
                            "make release failed", [f"make release exit={p.returncode}"],
                            evidence_extra=f"target={target_commit} version={target_version}",
                        )
                    deploy_started = True
                    # Find produced package path from output.
                    pkg_zip = ""
                    for line in (p.stdout or "").splitlines():
                        m = re.search(r"^Package:\s*(\S+\.zip)\s*$", line.strip())
                        if m:
                            pkg_zip = m.group(1)
                    if not pkg_zip:
                        candidates = sorted((Path(repo) / "releases").glob(f"tuneloop-pre_*_{short}.zip"), key=lambda x: x.stat().st_mtime)
                        if candidates:
                            pkg_zip = str(candidates[-1])
                    if not pkg_zip or not Path(pkg_zip).is_file():
                        return fail_prerelease("make release reported success but package zip was not found", [f"expected short={short}"])
                    logger.info(f"package: {pkg_zip}")

                    # Wait for preprod to serve the new build.
                    ok_cfg = False
                    last_cfg: dict[str, Any] = {}
                    for _ in range(poll_attempts(25)):
                        last_cfg = remote_config("preprod")
                        if last_cfg.get("healthy") and last_cfg.get("build") == short:
                            ok_cfg = True
                            break
                        time.sleep(poll_interval(2.0))
                    if not ok_cfg:
                        return fail_prerelease(
                            "preprod /api/config did not reach expected build",
                            [f"want build={short} version={target_version}, got build={last_cfg.get('build', '')!r} version={last_cfg.get('version', '')!r}"],
                        )
                    server_deployed = True
                    ok, problems, info = service_health_check(
                        "preprod", logger, expected_build=target_commit,
                        expected_version=target_version, prev_nrestarts=prev_nrestarts,
                        run_api_smoke=True, repo=repo,
                    )
                    if ok and not args.skip_render_smoke:
                        r_ok, r_detail = run_render_smoke("preprod", repo, logger)
                        if not r_ok:
                            problems.append(r_detail)
                            ok = False
                    if not ok:
                        return fail_prerelease("preprod post-deploy health check failed", problems)
                    preprod_after = last_cfg
                else:
                    logger.info("server unchanged vs live preprod build / path diff -> skip make release")
                    ok, problems, _info = service_health_check(
                        "preprod", logger, prev_nrestarts=prev_nrestarts, run_api_smoke=False, repo=repo,
                    )
                    if not ok:
                        return fail_prerelease("preprod health check failed (server skipped)", problems)
                    cfg_now = remote_config("preprod")
                    if cfg_now.get("healthy"):
                        preprod_after = cfg_now

                # Mini-program pre
                weapp_uploaded = False
                if weapp_needed:
                    archive = f"{utc_stamp()}_{short}"
                    app_version = "1.0.0-dev"
                    desc = f"preprod v{target_version} {short}"
                    try:
                        effective_weapp = build_and_upload_weapp(
                            worktree.path, repo, logger, mode="pre",
                            archive=archive, app_version=app_version, desc=desc,
                        )
                    except Exception as exc:  # noqa: BLE001
                        return fail_prerelease("weapp pre build/upload failed", [str(exc)])
                    weapp_uploaded = True
                    logger.info(f"weapp uploaded: version={app_version} archive={archive} commit={target_commit[:9]} (set as 体验版 manually in WeChat console)")
                else:
                    logger.info("weapp unchanged vs last preprod weapp commit in dashboard -> skip weapp build/upload")
                    effective_weapp = pre_weapp or {}
                    if not effective_weapp.get("commit"):
                        return fail_prerelease("weapp skipped but no recorded preprod weapp state exists", [])

                # Record success on dashboard
                changes_text = summarize_changes(waiters, target_commit, repo, old_base=old_main_for_changes)
                server_action = "deployed" if server_needed else "skipped (unchanged)"
                weapp_action = "uploaded" if weapp_uploaded else "skipped (unchanged)"
                row = [
                    utc_iso(), target_version, server_action,
                    preprod_after.get("version", "-"), preprod_after.get("build", "-"),
                    weapp_action, effective_weapp.get("version", "-"),
                    effective_weapp.get("archive", "-"), str(effective_weapp.get("commit", "-"))[:9],
                    changes_text,
                ]
                try:
                    dashboard.append_prerelease(row)
                    dashboard.set_weapp_state("preprod_weapp", effective_weapp)
                    dashboard.save(logger)
                except Exception as exc:  # noqa: BLE001
                    logger.warn(f"could not update release dashboard: {exc}")
                target_build = str(preprod_after.get("build") or short)
                waiters_before = len(waiters)
                result_mode = plan["mode"]

            # ---- Acceptance release + testplan (same standard as old daemon) ----
            ready_rc = 0
            testplan_rc = 0
            if not args.skip_ready:
                ready_bin = os.environ.get("READY_BIN", str(Path.home() / ".config/opencode/scripts/ready-for-confirm.sh"))
                reason = args.reason or f"prerelease: preprod version={target_version} build={target_build}"
                if effective_weapp.get("archive"):
                    reason += f"; weapp={effective_weapp.get('archive')} ({effective_weapp.get('version', '-')}; set 体验版 manually)"
                if Path(ready_bin).is_file():
                    logger.info(f"$ bash {ready_bin} --repo {repo} --apply --reason <prerelease>")
                    rp = logger.capture([
                        "bash", ready_bin, "--repo", repo, "--apply", "--reason", reason,
                    ], check=False)
                    ready_rc = rp.returncode
                    for line in (rp.stdout or "").splitlines():
                        logger.info(f"ready: {line}")
                    if rp.stderr and rp.stderr.strip():
                        logger.warn(f"ready stderr: {rp.stderr.strip()[:500]}")
                    if ready_rc != 0:
                        logger.error(f"ready-for-confirm failed rc={ready_rc}")
                else:
                    logger.warn(f"ready-for-confirm script missing: {ready_bin}")
                    ready_rc = 1
            else:
                logger.info("skip ready-for-confirm (--skip-ready)")

            if not args.skip_testplan:
                attach = Path(repo) / "scripts" / "testplan_attach.py"
                if attach.is_file():
                    tp = logger.capture(["python3", str(attach), "--repo", repo, "--apply"], check=False)
                    testplan_rc = tp.returncode
                    if testplan_rc != 0:
                        logger.warn(f"testplan attach failed rc={testplan_rc}")
                    else:
                        for line in (tp.stdout or "").splitlines():
                            if line.startswith(("RESULT", "CREATE", "APPEND", "NO_CANDIDATES")):
                                logger.info(f"testplan: {line}")
                else:
                    logger.warn("scripts/testplan_attach.py missing; skipped testplan grouping")
            else:
                logger.info("skip testplan attach (--skip-testplan)")

            if worktree is not None:
                worktree.cleanup()
                worktree = None

            logger.info("prerelease completed successfully")
            print("PRERELEASE_RESULT=PASS")
            print(f"MODE={result_mode}")
            print(f"TARGET_COMMIT={target_commit or origin_main}")
            print(f"TARGET_VERSION={target_version}")
            print(f"SERVER_ACTION={server_action}")
            print(f"SERVER_VERSION={preprod_after.get('version', '-')}")
            print(f"SERVER_BUILD={preprod_after.get('build', '-')}")
            print(f"WEAPP_ACTION={weapp_action}")
            print(f"WEAPP_VERSION={effective_weapp.get('version', '-')}")
            print(f"WEAPP_ARCHIVE={effective_weapp.get('archive', '-')}")
            print(f"WEAPP_COMMIT={effective_weapp.get('commit', '-')}")
            print(f"WAITERS_BEFORE={waiters_before}")
            print(f"READY_RC={ready_rc}")
            print(f"TESTPLAN_RC={testplan_rc}")
            print(f"DASHBOARD=#{dashboard.number if dashboard else '-'}")
            print(f"LOG={log_dir / 'release.log'}")
            print(f"ROLLBACK_ZIP={rollback_info.get('zip') or '-'}")
            print("MONITOR: observe preprod logs /api/config for >=30 minutes; rollback zip is printed above")
            return 0 if ready_rc == 0 else 1

    except ReleaseError as exc:
        return fail_prerelease(str(exc), [])
    except Exception as exc:  # noqa: BLE001
        return fail_prerelease(f"unexpected error: {exc}", [])
    finally:
        if worktree is not None:
            worktree.cleanup()
        logger.close()


if __name__ == "__main__":
    raise SystemExit(main())

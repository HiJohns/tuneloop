#!/usr/bin/env python3
"""Production release workflow (`/release`).

Promotes the exact package currently serving preprod (`release.sh <pkg>`), runs
the production data-migration gate, builds/uploads the production mini-program
from the recorded last-preprod weapp commit (never from newer commits), verifies
the live service and rolls back with evidence on failure, then updates the
Dashboard Issue release notes and clears the prerelease table.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shlex
import sys
import time
from pathlib import Path
from typing import Any

sys.path.insert(0, str(Path(__file__).resolve().parent))
from release_lib import (  # noqa: E402
    Dashboard, Logger, ReleaseError, Worktree, build_matches_commit, clean_env,
    collect_service_evidence, default_repo, format_weapp_state, gh_issue_view, git, git_text,
    make_bin, remote_capture, remote_config, remote_snapshot,
    resolve_build_commit, rollback_environment, semver_tuple, service_health_check,
    utc_iso, utc_stamp, poll_attempts, poll_interval,
)


def parse_args() -> argparse.Namespace:
    ap = argparse.ArgumentParser(description="tuneloop production release workflow")
    ap.add_argument("--repo", default="")
    ap.add_argument("--apply", action="store_true", help="execute (default: dry-run)")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--confirm-production", action="store_true",
                    help="required with --apply; confirms Owner authorization for production deploy")
    ap.add_argument("--summary", default="", help="release-notes summary (semantic AI may provide)")
    ap.add_argument("--summary-file", default="", help="file containing release-notes summary")
    ap.add_argument("--force-weapp", action="store_true")
    ap.add_argument("--skip-render-smoke", action="store_true")
    return ap.parse_args()


def run_render_smoke_prod(repo: str, logger: Logger) -> tuple[bool, str]:
    script = Path(repo) / "scripts" / "prerelease-smoke" / "smoke.mjs"
    if not script.is_file():
        return True, "SKIP:smoke.mjs-missing"
    env = clean_env()
    if Path("/tmp/opencode/pw-smoke").is_dir() and not env.get("PW_MODULE_DIR"):
        env["PW_MODULE_DIR"] = "/tmp/opencode/pw-smoke"
    p = logger.run(["node", str(script), "--base", "https://web.cadenzayueqi.com"],
                   cwd=repo, env=env, check=False, timeout=180)
    if p.returncode == 0:
        return True, "PASS"
    if p.returncode == 78:
        logger.warn("prod render smoke skipped (playwright/chromium missing; exit 78 is not PASS/FAIL)")
        return True, "SKIP:render-deps-missing"
    return False, f"prod render smoke failed (rc={p.returncode})"


def auto_release_summary(prerelease_rows: list[list[str]], fallback_version: str, fallback_build: str) -> str:
    if not prerelease_rows:
        return f"v{fallback_version} (build {fallback_build})"
    releases = []
    changes: list[str] = []
    for row in prerelease_rows:
        # columns: Time, Target version, Server, Server version, Server build, Weapp, Weapp version, Weapp archive, Weapp commit, Changes
        if len(row) >= 10:
            target = row[1] or "-"
            srv_ver = row[3] or "-"
            srv_build = row[4] or "-"
            weapp_act = row[5] or "-"
            weapp_arch = row[7] or "-"
            changes_text = row[9] or ""
        elif len(row) >= 5:
            target, srv_ver, srv_build, weapp_act, weapp_arch, changes_text = row[0], "-", "-", "-", "-", ""
        else:
            continue
        repl = f"v{target} (server v{srv_ver}/{srv_build}, weapp {weapp_act}:{weapp_arch})"
        if repl not in releases:
            releases.append(repl)
        for part in re.split(r";\s*", changes_text):
            part = part.strip()
            if part and part != "-" and part not in changes:
                changes.append(part)
    summary = "Prerelease: " + "; ".join(releases)
    if changes:
        summary += ". Changes: " + "; ".join(changes[:12])
        if len(changes) > 12:
            summary += f" (+{len(changes) - 12} more)"
    return summary[:1800]


def main() -> int:
    args = parse_args()
    apply = bool(args.apply and not args.dry_run)
    repo = str(Path(args.repo).resolve()) if args.repo else default_repo()
    stamp = utc_stamp()
    log_dir = Path(repo) / "tmp" / "release" / f"release-{stamp}"
    log_dir.mkdir(parents=True, exist_ok=True)
    logger = Logger(log_dir / "release.log")

    gate_wt: Worktree | None = None
    weapp_wt: Worktree | None = None
    server_deployed = False
    deploy_started = False
    prod_before_cfg: dict[str, Any] = {}
    rollback_info: dict[str, Any] = {}
    prev_nrestarts = "unknown"
    dashboard: Dashboard | None = None
    effective_weapp: dict[str, Any] | None = None

    def fail_prod(reason: str, problems: list[str], extra: str = "") -> int:
        logger.error(f"production release failed: {reason}")
        for item in problems:
            logger.error(f"  - {item}")
        evidence = collect_service_evidence(
            "prod", log_dir, logger,
            extra="\n".join([f"reason: {reason}", *[f"- {p}" for p in problems], extra]).strip(),
        )
        logger.error(f"evidence saved: {evidence}")
        need_rb = server_deployed or deploy_started
        if not need_rb and rollback_info.get("zip"):
            try:
                now_cfg = remote_config("prod", logger=None)
                old_cfg = prod_before_cfg or {}
                if (not now_cfg.get("healthy")
                        or now_cfg.get("build") != (old_cfg.get("build") or "")
                        or now_cfg.get("version") != (old_cfg.get("version") or "")):
                    need_rb = True
            except Exception:  # noqa: BLE001
                need_rb = True
        rollback_ok = False
        if need_rb:
            rb = rollback_environment("prod", rollback_info, logger)
            rollback_ok = bool(rb.get("ok"))
            with evidence.open("a", encoding="utf-8") as fp:
                fp.write("\n## rollback\n")
                fp.write(f"- attempted: {rb.get('attempted')}\n- ok: {rb.get('ok')}\n")
                fp.write(f"- zip: {rb.get('zip')}\n")
                fp.write("```\n" + str(rb.get("detail", ""))[-4000:] + "\n```\n")
            try:
                collect_service_evidence("prod", log_dir, logger, extra="post-rollback snapshot")
            except Exception as exc:  # noqa: BLE001
                logger.warn(f"could not collect post-rollback evidence: {exc}")
        try:
            d = dashboard or Dashboard.find(repo)
            if d is not None:
                key = hashlib.sha256((reason + "\n" + "\n".join(problems)).encode()).hexdigest()[:12]
                marker = f"<!-- production-failure:v1 key={key} -->"
                existing = gh_issue_view(repo, d.number, "comments").get("comments", []) or []
                if any(marker in (c.get("body") or "") for c in existing):
                    logger.info(f"duplicate dashboard failure comment suppressed (key={key})")
                else:
                    msg = [
                        "## Production Release FAILED",
                        "",
                        f"- time: {utc_iso()}",
                        f"- reason: {reason}",
                        f"- evidence: `{evidence.relative_to(repo) if str(evidence).startswith(repo) else evidence}`",
                    ]
                    if problems:
                        msg += ["", "### problems", *[f"- {x}" for x in problems]]
                    if need_rb:
                        msg += [f"- rollback_ok: {int(rollback_ok)}"]
                    msg += ["", marker]
                    d.comment("\n".join(msg), logger)
        except Exception as exc:  # noqa: BLE001
            logger.warn(f"could not post failure comment to dashboard: {exc}")
        for wt in (gate_wt, weapp_wt):
            if wt is not None:
                wt.cleanup()
        print(f"RELEASE_RESULT=FAIL\nROLLED_BACK={int(rollback_ok)}\nLOG={log_dir / 'release.log'}\nEVIDENCE={evidence}")
        return 1

    try:
        if apply and not args.confirm_production:
            print("ERROR: --apply requires --confirm-production (Owner authorization for production release)", file=sys.stderr)
            return 2
        logger.info(f"production release start repo={repo} apply={int(apply)}")
        logger.run(["git", "-C", repo, "fetch", "origin", "--prune", "-q"], check=True)

        preprod_cfg = remote_config("preprod", logger)
        if not preprod_cfg.get("healthy") or not preprod_cfg.get("build"):
            logger.error("E_PREPROD_EMPTY: preprod /api/config has no healthy build/version; run /prerelease first")
            return 1
        preprod_snap = remote_snapshot("preprod", logger)
        if not preprod_snap.get("zip"):
            logger.error("E_PREPROD_PACKAGE_MISSING: cannot resolve the active preprod release zip on cadenza")
            return 1
        title_commit = ""
        m = re.search(r"_([0-9A-Za-z]+)$", preprod_snap.get("title", ""))
        if m:
            title_commit = m.group(1)
        if title_commit and not build_matches_commit(preprod_cfg["build"], title_commit):
            logger.error(f"E_PREPROD_PACKAGE_MISMATCH: config build={preprod_cfg['build']} package title={preprod_snap.get('title')}")
            return 1
        preprod_commit = resolve_build_commit(repo, preprod_cfg["build"])
        if not preprod_commit:
            logger.error(f"E_PREPROD_BUILD_UNRESOLVED: cannot resolve preprod build {preprod_cfg['build']} in local git; run git fetch")
            return 1

        prod_before_cfg = remote_config("prod", logger)
        prod_snap = remote_snapshot("prod", logger)
        nrp = remote_capture("systemctl show tuneloop -p NRestarts --value 2>/dev/null || echo unknown", timeout=20)
        prev_nrestarts = (nrp.stdout or "").strip() or "unknown"
        rollback_info = dict(prod_snap)
        rollback_info["config"] = prod_before_cfg

        dashboard = Dashboard.find(repo) if not apply else Dashboard.ensure(repo, logger=logger, create=True)
        if dashboard is None:
            logger.warn("release dashboard issue missing (would be created on apply)")
        pre_weapp = dashboard.weapp_state("preprod_weapp") if dashboard else None
        prod_weapp_before = dashboard.weapp_state("prod_weapp") if dashboard else None
        if not pre_weapp or not pre_weapp.get("commit"):
            logger.error("E_NO_PREPROD_WEAPP_STATE: dashboard has no recorded preprod weapp commit; run /prerelease before /release")
            return 1
        weapp_commit = str(pre_weapp["commit"])
        weapp_short = weapp_commit[:12]
        vp = git(repo, "show", f"{weapp_commit}:VERSION", check=False)
        if vp.returncode != 0 or not vp.stdout.strip():
            logger.error(f"E_WEAPP_COMMIT_UNRESOLVED: cannot read VERSION from preprod weapp commit {weapp_commit}")
            return 1
        prod_app_version = vp.stdout.strip()
        try:
            semver_tuple(prod_app_version)
        except ReleaseError as exc:
            logger.error(f"E_BAD_APP_VERSION: {exc}")
            return 1

        server_needed = bool(
            not prod_before_cfg.get("healthy")
            or prod_before_cfg.get("version") != preprod_cfg.get("version")
            or prod_before_cfg.get("build") != preprod_cfg.get("build")
        )
        weapp_needed = bool(
            args.force_weapp
            or not prod_weapp_before
            or str(prod_weapp_before.get("commit", "")) != weapp_commit
        )
        if weapp_needed and prod_weapp_before and prod_weapp_before.get("version"):
            try:
                if semver_tuple(str(prod_weapp_before["version"])) >= semver_tuple(prod_app_version):
                    logger.error(
                        f"E_WEAPP_VERSION_NOT_GREATER: prod APP_VERSION {prod_weapp_before['version']} "
                        f"must be lower than new {prod_app_version}"
                    )
                    return 1
            except ReleaseError:
                pass

        logger.info(f"preprod active: version={preprod_cfg['version']} build={preprod_cfg['build']} package={preprod_snap['zip']}")
        logger.info(f"prod before: version={prod_before_cfg.get('version', '-')} build={prod_before_cfg.get('build') or '<empty>'}")
        logger.info(f"preprod weapp: {format_weapp_state(pre_weapp)}; prod weapp: {format_weapp_state(prod_weapp_before)}")
        logger.info(f"server_needed={server_needed} weapp_needed={weapp_needed} prod_app_version={prod_app_version}")

        if not server_needed and not weapp_needed:
            print("RELEASE_DRY_RUN=1" if not apply else "RELEASE_RESULT=SKIP")
            print("MODE=no_changes")
            print(f"PROD_VERSION={prod_before_cfg.get('version', '-')}")
            print(f"PROD_BUILD={prod_before_cfg.get('build', '-')}")
            return 0

        # Production data-migration gate against the actual prod -> preprod diff.
        prod_commit = resolve_build_commit(repo, prod_before_cfg.get("build", "")) if prod_before_cfg.get("healthy") else None
        if prod_before_cfg.get("healthy") and not prod_commit:
            logger.error(f"E_PROD_BUILD_UNRESOLVED: cannot resolve prod build {prod_before_cfg.get('build')} in local git")
            return 1
        gate_base = prod_commit or (git_text(repo, "rev-list", "--max-parents=0", preprod_commit).splitlines()[0])
        gate_wt = Worktree(repo, preprod_commit, "prod-gate")
        gate_wt.create(logger)
        gate_script = Path(repo) / "scripts" / "release-data-gate.sh"
        gp = logger.run([
            "bash", str(gate_script), "--env", "production", "--repo", gate_wt.path,
            "--base", gate_base, "--head", preprod_commit,
        ], cwd=repo, env=clean_env(), check=False)
        gate_result = ""
        for line in (gp.stdout or "").splitlines():
            if line.startswith("GATE_RESULT="):
                gate_result = line.split("=", 1)[1].strip()
        if gp.returncode != 0 or gate_result not in ("PASS", "WARN"):
            print(f"RELEASE_RESULT=FAIL\nGATE_RESULT={gate_result or 'UNKNOWN'}\nLOG={log_dir / 'release.log'}")
            return 1

        # Validate rollback zip exists on cadenza before mutating production.
        if not prod_snap.get("zip"):
            logger.warn("no previous production release zip recorded; rollback will not be possible on failure")
        else:
            chk = remote_capture(f"test -f {shlex.quote(prod_snap['zip'])} && echo OK", timeout=20)
            if (chk.stdout or "").strip() != "OK":
                logger.warn(f"previous production zip not found on cadenza: {prod_snap['zip']}")

        if not apply:
            print("RELEASE_DRY_RUN=1")
            print("MODE=would_release")
            print(f"PREPROD_VERSION={preprod_cfg['version']}")
            print(f"PREPROD_BUILD={preprod_cfg['build']}")
            print(f"SERVER_NEEDED={int(server_needed)}")
            print(f"WEAPP_NEEDED={int(weapp_needed)}")
            print(f"PROD_APP_VERSION={prod_app_version}")
            print(f"WEAPP_COMMIT={weapp_commit}")
            print(f"WEAPP_ARCHIVE={pre_weapp.get('archive', '-')}")
            print(f"GATE_RESULT={gate_result}")
            print(f"ROLLBACK_ZIP={prod_snap.get('zip') or '-'}")
            print(f"DASHBOARD={('#' + str(dashboard.number)) if dashboard else 'missing(would create)'}")
            gate_wt.cleanup()
            gate_wt = None
            return 0

        assert dashboard is not None

        prod_after = prod_before_cfg
        if server_needed:
            zip_arg = Path(str(preprod_snap["zip"])).name
            logger.warn(f"promoting preprod package to production: {zip_arg}")
            deploy_started = True
            cmd = f"cd /opt/flow && ./release.sh {shlex.quote(zip_arg)}"
            dp = remote_capture(cmd, logger=None, timeout=240)
            for line in ((dp.stdout or "") + "\n" + (dp.stderr or "")).splitlines():
                if line.strip():
                    logger.info(line)
            if dp.returncode != 0:
                return fail_prod("production release.sh failed", [f"remote release.sh exit={dp.returncode}"])
            ok_cfg = False
            last_cfg: dict[str, Any] = {}
            for _ in range(poll_attempts(25)):
                last_cfg = remote_config("prod")
                if (last_cfg.get("healthy") and last_cfg.get("build") == preprod_cfg["build"]
                        and last_cfg.get("version") == preprod_cfg["version"]):
                    ok_cfg = True
                    break
                time.sleep(poll_interval(2.0))
            if not ok_cfg:
                return fail_prod(
                    "production /api/config did not reach the promoted version",
                    [f"want version={preprod_cfg['version']} build={preprod_cfg['build']}, "
                     f"got version={last_cfg.get('version', '')!r} build={last_cfg.get('build', '')!r}"],
                )
            server_deployed = True
            ok, problems, _info = service_health_check(
                "prod", logger, expected_build=preprod_commit,
                expected_version=preprod_cfg["version"], prev_nrestarts=prev_nrestarts,
                run_api_smoke=True, repo=repo,
            )
            if ok and not args.skip_render_smoke:
                r_ok, r_detail = run_render_smoke_prod(repo, logger)
                if not r_ok:
                    problems.append(r_detail)
                    ok = False
            if not ok:
                return fail_prod("production post-deploy health check failed", problems)
            prod_after = last_cfg
        else:
            logger.info("production server unchanged vs current preprod build/version -> skip release.sh")
            ok, problems, _info = service_health_check("prod", logger, prev_nrestarts=prev_nrestarts, run_api_smoke=False, repo=repo)
            if not ok:
                return fail_prod("production health check failed (server skipped)", problems)
            cfg_now = remote_config("prod")
            if cfg_now.get("healthy"):
                prod_after = cfg_now

        if weapp_needed:
            # Build prod weapp from the exact recorded preprod weapp commit (may differ from preprod server commit).
            weapp_commit_full = str(pre_weapp["commit"])
            if gate_wt is not None and gate_wt.commit == weapp_commit_full:
                weapp_wt = gate_wt
                gate_wt = None
            else:
                weapp_wt = Worktree(repo, weapp_commit_full, "prod-weapp")
                weapp_wt.create(logger)
            archive = str(pre_weapp.get("archive") or f"{stamp}_{weapp_commit_full[:7]}")
            try:
                env = clean_env()
                rel_dir = str(Path(repo) / "releases")
                logger.run([
                    make_bin(), "weapp-build-prod", f"VERSION={archive}",
                    f"WEAPP_RELEASE_DIR={rel_dir}",
                ], cwd=weapp_wt.path, env=env, check=True)
                logger.run([
                    make_bin(), "weapp-upload-prod", f"VERSION={archive}",
                    f"APP_VERSION={prod_app_version}",
                    f"DESC=prod v{prod_app_version} {weapp_commit[:9]}",
                    f"WEAPP_RELEASE_DIR={rel_dir}",
                ], cwd=weapp_wt.path, env=env, check=True)
            except Exception as exc:  # noqa: BLE001
                return fail_prod("weapp prod build/upload failed", [str(exc)])
            effective_weapp = {
                "version": prod_app_version,
                "archive": archive,
                "commit": weapp_commit_full,
                "frontend_version": pre_weapp.get("frontend_version") or f"1.0.{weapp_commit_full[:7]}",
                "uploaded_at": utc_iso(),
            }
            logger.info(
                f"weapp prod uploaded from preprod commit {weapp_commit_full[:9]} "
                f"APP_VERSION={prod_app_version} archive={archive} (submit review/publish manually in WeChat console)"
            )
        else:
            logger.info("prod weapp unchanged vs preprod weapp commit -> skip weapp build/upload")
            effective_weapp = prod_weapp_before

        # Finalize Dashboard: release notes row + clear prerelease table.
        summary = args.summary.strip()
        if not summary and args.summary_file:
            summary = Path(args.summary_file).read_text(encoding="utf-8").strip()
        if not summary:
            summary = auto_release_summary(dashboard.prerelease_rows, prod_after.get("version", "-"), prod_after.get("build", "-"))
        release_row = [
            utc_iso(),
            str(prod_after.get("version", "-")),
            str(prod_after.get("build", "-")),
            str(effective_weapp.get("version", "-")) if effective_weapp else "-",
            str(effective_weapp.get("commit", "-"))[:9] if effective_weapp else "-",
            summary,
        ]
        try:
            dashboard.finalize_release(release_row)
            dashboard.set_weapp_state("prod_weapp", effective_weapp)
            dashboard.save(logger)
        except Exception as exc:  # noqa: BLE001
            logger.warn(f"could not update dashboard release notes: {exc}")

        for wt in (gate_wt, weapp_wt):
            if wt is not None:
                wt.cleanup()
        gate_wt = None
        weapp_wt = None

        print("RELEASE_RESULT=PASS")
        print(f"PROD_VERSION={prod_after.get('version', '-')}")
        print(f"PROD_BUILD={prod_after.get('build', '-')}")
        print(f"SERVER_DEPLOYED={int(server_needed)}")
        print(f"WEAPP_UPLOADED={int(weapp_needed)}")
        print(f"WEAPP_VERSION={effective_weapp.get('version', '-') if effective_weapp else '-'}")
        print(f"WEAPP_ARCHIVE={effective_weapp.get('archive', '-') if effective_weapp else '-'}")
        print(f"WEAPP_COMMIT={effective_weapp.get('commit', '-') if effective_weapp else '-'}")
        print(f"ROLLBACK_ZIP={prod_snap.get('zip') or '-'}")
        print(f"DASHBOARD=#{dashboard.number}")
        print(f"LOG={log_dir / 'release.log'}")
        print("MONITOR: observe production logs/API for >=30 minutes; rollback zip is printed above")
        print("WEAPP_NEXT: submit the uploaded version for WeChat review and publish manually in the WeChat console")
        return 0
    except ReleaseError as exc:
        return fail_prod(str(exc), [])
    except Exception as exc:  # noqa: BLE001
        return fail_prod(f"unexpected error: {exc}", [])
    finally:
        for wt in (gate_wt, weapp_wt):
            if wt is not None:
                wt.cleanup()
        logger.close()


if __name__ == "__main__":
    raise SystemExit(main())

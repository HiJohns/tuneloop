#!/usr/bin/env python3
"""Shared helpers for tuneloop release automation.

Used by scripts/prerelease_core.py, scripts/release_prod.py and
scripts/release_dashboard.py. Programmatic operations live here; semantic
judgement (release notes wording, production go/no-go, WeChat console steps)
stays in the command markdown files.
"""
from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable, Sequence

DASHBOARD_LABEL = "release-dashboard"
DASHBOARD_TITLE = "[Release Dashboard] tuneloop"
DASHBOARD_MARKER = "<!-- release-dashboard:v1 -->"
PRERELEASE_END = "<!-- prerelease-rows-end -->"
RELEASE_END = "<!-- release-rows-end -->"
STATE_RE = re.compile(r"<!--\s*release-state:v1\s*(.*?)\s*-->", re.S)

PRERELEASE_HEADERS = [
    "Time (UTC)",
    "Target version",
    "Server",
    "Server version",
    "Server build",
    "Weapp",
    "Weapp APP_VERSION",
    "Weapp archive",
    "Weapp commit",
    "Changes",
]
RELEASE_HEADERS = [
    "Time (UTC)",
    "Version",
    "Server build",
    "Weapp APP_VERSION",
    "Weapp commit",
    "Summary",
]

# Paths that do not affect either deployed runtime or the mini-program.
DOC_PREFIXES = ("docs/",)
DOC_FILES = {"README.md", "README_en.md", "AGENTS.md"}
WEAPP_ONLY_PREFIXES = ("frontend-mobile/src/pages-weapp/",)
WEAPP_PREFIXES = ("frontend-mobile/",)


class ReleaseError(RuntimeError):
    """A mechanical release failure (non-zero exit for the caller)."""


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def utc_stamp(dt: datetime | None = None) -> str:
    return (dt or utc_now()).strftime("%Y%m%d-%H%M%S")


def utc_iso(dt: datetime | None = None) -> str:
    return (dt or utc_now()).strftime("%Y-%m-%d %H:%M:%SZ")


def default_repo() -> str:
    env = os.environ.get("RELEASE_REPO", "").strip()
    if env:
        return str(Path(env).resolve())
    p = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    if p.returncode != 0 or not p.stdout.strip():
        raise ReleaseError("not inside a git repository (use --repo DIR)")
    return str(Path(p.stdout.strip()).resolve())


def command_output(cmd: Sequence[str], cwd: str | None = None, env: dict[str, str] | None = None,
                   check: bool = False, input_text: str | None = None,
                   timeout: int | None = None) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(
        list(cmd), cwd=cwd, env=env, input=input_text, text=True,
        capture_output=True, timeout=timeout,
    )
    if check and proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or "").strip()
        raise ReleaseError(f"command failed ({proc.returncode}): {' '.join(shlex.quote(x) for x in cmd)}\n{detail[:2000]}")
    return proc


def gh_bin() -> str:
    return os.environ.get("GH_BIN", "gh")


def ssh_bin() -> str:
    return os.environ.get("SSH_BIN", "ssh")


def make_bin() -> str:
    return os.environ.get("MAKE_BIN", "make")


def git_bin() -> str:
    return os.environ.get("GIT_BIN", "git")


def _load_seafile_env(env: dict[str, str]) -> None:
    """Fill SEAFILE_* from host-local user config when cron omitted them.

    `make release` uploads through ~/scripts/upload_to_seafile.sh, which needs
    SEAFILE_USERNAME / SEAFILE_PASSWORD / SEAFILE_SERVER_URL / SEAFILE_REPO_ID.
    Interactive shells get them from ~/.bashrc, but cron/non-interactive shells
    do not. Parse only these literal assignments (never execute the file) and
    never log the values.
    """
    keys = ("SEAFILE_USERNAME", "SEAFILE_PASSWORD", "SEAFILE_SERVER_URL", "SEAFILE_REPO_ID")
    if all(env.get(k) for k in keys):
        return
    candidates = [
        Path.home() / ".config" / "opencode" / "seafile.env",
        Path.home() / ".bashrc",
        Path.home() / ".profile",
    ]
    pat = re.compile(r"^\s*(?:export\s+)?(SEAFILE_(?:USERNAME|PASSWORD|SERVER_URL|REPO_ID))=(.*)$")
    for path in candidates:
        try:
            if not path.is_file():
                continue
            for line in path.read_text(encoding="utf-8", errors="ignore").splitlines():
                m = pat.match(line)
                if not m:
                    continue
                key, raw = m.group(1), m.group(2).strip()
                if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in ("'", '"'):
                    val = raw[1:-1]
                else:
                    val = raw.split(" #", 1)[0].strip()
                if val:
                    env[key] = val
        except OSError:
            continue
    missing = [k for k in keys if not env.get(k)]
    if missing:
        # Leave it to make/upload_to_seafile.sh to fail with its own message.
        return


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in ("WARN_ONLY", "RELEASE_ENV"):
        env.pop(key, None)
    # nvm.sh relies on NVM_DIR; cron jobs may not export it, which makes
    # `nvm use 22` exit 3 even when node 22 is installed under ~/.nvm.
    if not env.get("NVM_DIR"):
        env["NVM_DIR"] = str(Path.home() / ".nvm")
    _load_seafile_env(env)
    return env


class Logger:
    """Tee every command and output line to stdout and a persistent log file."""

    def __init__(self, path: str | Path | None = None):
        self.path = Path(path) if path else None
        self.lines: list[str] = []
        self._fp = None
        if self.path:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            self._fp = self.path.open("a", encoding="utf-8")

    def close(self) -> None:
        if self._fp:
            self._fp.close()
            self._fp = None

    def info(self, msg: str) -> None:
        self._emit(msg, err=False)

    def warn(self, msg: str) -> None:
        self._emit(f"WARN: {msg}", err=True)

    def error(self, msg: str) -> None:
        self._emit(f"ERROR: {msg}", err=True)

    def _emit(self, msg: str, *, err: bool) -> None:
        line = f"{utc_iso()} {msg}" if not msg.startswith(("=", "#")) else msg
        print(line, file=sys.stderr if err else sys.stdout, flush=True)
        self.lines.append(line)
        if self._fp:
            self._fp.write(line + "\n")
            self._fp.flush()

    def run(self, cmd: Sequence[str], *, cwd: str | None = None, env: dict[str, str] | None = None,
            check: bool = True, input_text: str | None = None, timeout: int | None = None,
            label: str | None = None) -> subprocess.CompletedProcess[str]:
        shown = label or " ".join(shlex.quote(str(x)) for x in cmd)
        self.info(f"$ {shown}")
        proc = subprocess.run(
            list(cmd), cwd=cwd, env=env, input=input_text, text=True,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout,
        )
        if proc.stdout:
            for line in proc.stdout.splitlines():
                self.info(line)
        if check and proc.returncode != 0:
            raise ReleaseError(f"command failed ({proc.returncode}): {shown}")
        return proc

    def capture(self, cmd: Sequence[str], *, cwd: str | None = None, env: dict[str, str] | None = None,
                check: bool = False, input_text: str | None = None, timeout: int | None = None,
                label: str | None = None) -> subprocess.CompletedProcess[str]:
        proc = command_output(cmd, cwd=cwd, env=env, check=check, input_text=input_text, timeout=timeout)
        if check and proc.returncode != 0:
            shown = label or " ".join(shlex.quote(str(x)) for x in cmd)
            self.error(f"command failed ({proc.returncode}): {shown}")
            if proc.stderr:
                self.error(proc.stderr.strip()[:1000])
        return proc


# ---------------------------------------------------------------------------
# Git helpers
# ---------------------------------------------------------------------------

def git(repo: str, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return command_output([git_bin(), "-C", repo, *args], check=check)


def git_text(repo: str, *args: str) -> str:
    return git(repo, *args).stdout.strip()


def resolve_commit(repo: str, ref: str) -> str | None:
    if not ref:
        return None
    p = git(repo, "rev-parse", "--verify", "-q", f"{ref}^{{commit}}", check=False)
    return p.stdout.strip() or None


def resolve_build_commit(repo: str, build: str) -> str | None:
    """Resolve the short build hash injected into /api/config."""
    if not build:
        return None
    p = git(repo, "rev-parse", "--verify", "-q", f"{build}^{{commit}}", check=False)
    if p.returncode == 0 and p.stdout.strip():
        return p.stdout.strip()
    return None


def build_matches_commit(build: str, commit: str | None) -> bool:
    if not build or not commit:
        return False
    return len(build) >= 7 and commit.startswith(build)


def is_ancestor(repo: str, ancestor: str, descendant: str) -> bool:
    return git(repo, "merge-base", "--is-ancestor", ancestor, descendant, check=False).returncode == 0


def diff_paths(repo: str, base: str, head: str) -> list[str]:
    p = git(repo, "diff", "--name-only", base, head, check=False)
    if p.returncode != 0:
        return []
    return [line.strip() for line in p.stdout.splitlines() if line.strip()]


def is_doc_path(path: str) -> bool:
    if path in DOC_FILES:
        return True
    if path.startswith(DOC_PREFIXES):
        return True
    if path.startswith(".opencode/") and path.endswith(".md"):
        return True
    return False


def is_weapp_path(path: str) -> bool:
    return path.startswith(WEAPP_PREFIXES)


def is_weapp_only_path(path: str) -> bool:
    return path.startswith(WEAPP_ONLY_PREFIXES)


def server_relevant_paths(paths: Iterable[str]) -> list[str]:
    out = []
    for p in paths:
        if is_doc_path(p) or p == "VERSION" or is_weapp_only_path(p):
            continue
        out.append(p)
    return out


def weapp_relevant_paths(paths: Iterable[str]) -> list[str]:
    return [p for p in paths if is_weapp_path(p)]


def docs_only(paths: Iterable[str]) -> bool:
    vals = list(paths)
    return bool(vals) and all(is_doc_path(p) for p in vals)


def bump_patch_version(version: str) -> str:
    parts = version.strip().split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        raise ReleaseError(f"VERSION must be major.minor.patch, got: {version!r}")
    return f"{parts[0]}.{parts[1]}.{int(parts[2]) + 1}"


def semver_tuple(version: str) -> tuple[int, int, int]:
    parts = version.strip().split(".")
    if len(parts) != 3 or not all(p.isdigit() for p in parts):
        raise ReleaseError(f"invalid semver: {version!r}")
    return int(parts[0]), int(parts[1]), int(parts[2])


# ---------------------------------------------------------------------------
# Git worktrees
# ---------------------------------------------------------------------------

class Worktree:
    def __init__(self, repo: str, commit: str, name: str):
        self.repo = repo
        self.commit = commit
        self.name = name
        # /tmp is a small tmpfs on the build host; keep release worktrees on
        # the root filesystem (configurable via RELEASE_WORKTREE_BASE).
        default_base = str(Path.home() / ".cache" / "opencode-release")
        base = os.environ.get("RELEASE_WORKTREE_BASE", default_base)
        Path(base).mkdir(parents=True, exist_ok=True)
        self.path = os.path.join(base, f"{name}-{utc_stamp()}-{os.getpid()}")
        self.created = False
        self.logger: Logger | None = None

    def create(self, logger: Logger | None = None) -> str:
        self.logger = logger
        logger = logger or Logger()
        if os.path.exists(self.path):
            raise ReleaseError(f"worktree path already exists: {self.path}")
        logger.info(f"creating build worktree at {self.path} ({self.commit[:12]})")
        try:
            git(self.repo, "worktree", "add", "--detach", self.path, self.commit)
        except Exception:
            git(self.repo, "worktree", "remove", "--force", self.path, check=False)
            git(self.repo, "worktree", "prune", check=False)
            raise
        self.created = True
        # Link node_modules (and other ignored dependency dirs) from the main checkout.
        hook = os.path.join(self.repo, "scripts", "worktree-post-create.sh")
        if os.path.isfile(hook):
            env = os.environ.copy()
            env["OPENCODE_REPO_ROOT"] = self.repo
            env["OPENCODE_WORKTREE_DIR"] = self.path
            p = command_output(["bash", hook], env=env, check=False)
            for line in (p.stdout or "").splitlines():
                if line.startswith(("WARN:", "HINT:")):
                    logger.warn(line)
        # Link the gitignored WeChat upload private key so weapp build/upload works
        # from the isolated worktree without copying secrets into a tracked path.
        for key_name in ("private.wxcb44a1be70e356ed.key",):
            src = Path(self.repo) / "frontend-mobile" / key_name
            dst = Path(self.path) / "frontend-mobile" / key_name
            if src.exists() and not dst.exists():
                dst.parent.mkdir(parents=True, exist_ok=True)
                try:
                    dst.symlink_to(src)
                except OSError as exc:
                    logger.warn(f"could not link {key_name}: {exc}")
        return self.path

    def cleanup(self) -> None:
        if not self.created:
            return
        if os.environ.get("RELEASE_KEEP_WORKTREE") == "1":
            if self.logger:
                self.logger.warn(f"keeping worktree (RELEASE_KEEP_WORKTREE=1): {self.path}")
            return
        p = git(self.repo, "worktree", "remove", "--force", self.path, check=False)
        if p.returncode != 0:
            # The directory may already be gone; prune stale metadata.
            git(self.repo, "worktree", "prune", check=False)
            if os.path.isdir(self.path):
                import shutil
                shutil.rmtree(self.path, ignore_errors=True)
                git(self.repo, "worktree", "prune", check=False)
        self.created = False


# ---------------------------------------------------------------------------
# Remote cadenza / server config helpers
# ---------------------------------------------------------------------------

def cadenza_host() -> str:
    return os.environ.get("RELEASE_CADENZA_HOST", "cadenza")


def preprod_port() -> str:
    return os.environ.get("RELEASE_PREPROD_PORT", "5563")


def prod_port() -> str:
    return os.environ.get("RELEASE_PROD_PORT", "5558")


def remote_capture(cmd: str, *, logger: Logger | None = None, check: bool = False,
                   timeout: int = 60, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    argv = [ssh_bin(), "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", cadenza_host(), cmd]
    proc = command_output(argv, check=check, timeout=timeout, input_text=input_text)
    if logger is not None:
        logger.info(f"$ ssh {cadenza_host()} {cmd[:140]}")
        if check and proc.returncode != 0:
            logger.error((proc.stderr or proc.stdout or "").strip()[:1000])
    return proc


def remote_config(environment: str, logger: Logger | None = None) -> dict[str, Any]:
    """Return /api/config data directly from the server.

    environment: "preprod" (port 5563) or "prod" (port 5558).
    Missing/unreachable/empty config is represented as healthy=False with an
    empty build so the caller can treat the environment as fresh.
    """
    port = preprod_port() if environment == "preprod" else prod_port()
    cmd = f"curl -s --max-time 10 http://localhost:{port}/api/config"
    p = remote_capture(cmd, logger=None, timeout=20)
    raw = (p.stdout or "").strip()
    parsed: Any = None
    try:
        parsed = json.loads(raw) if raw else None
    except Exception:
        parsed = None
    data = parsed.get("data") if isinstance(parsed, dict) else None
    code = parsed.get("code") if isinstance(parsed, dict) else None
    build = str((data or {}).get("build", "")).strip() if isinstance(data, dict) else ""
    version = str((data or {}).get("version", "")).strip() if isinstance(data, dict) else ""
    healthy = bool(p.returncode == 0 and code == 20000 and build)
    result = {
        "environment": environment,
        "healthy": healthy,
        "code": code,
        "build": build,
        "version": version,
        "raw": raw,
        "rc": p.returncode,
    }
    if logger is not None:
        if healthy:
            logger.info(f"{environment} /api/config: version={version} build={build}")
        else:
            logger.warn(f"{environment} /api/config unavailable/empty (rc={p.returncode}, code={code}, build={build!r})")
    return result


def remote_snapshot(environment: str, logger: Logger | None = None) -> dict[str, Any]:
    """Resolve the active snapshot directory and release zip on cadenza."""
    if environment == "preprod":
        apps = "/opt/tuneloop-pre/apps/tuneloop-pre"
        service = "tuneloop-pre"
    else:
        apps = "/opt/tuneloop/apps/tuneloop"
        service = "tuneloop"
    link = f"{apps}/service"
    cmd = (
        f"p=$(readlink -f {link} 2>/dev/null || true); "
        f"if [ -n \"$p\" ]; then echo \"SERVICE=$p\"; "
        f"snap=$(dirname $(dirname \"$p\")); echo \"SNAPSHOT=$snap\"; "
        f"title=$(basename \"$snap\"); echo \"TITLE=$title\"; "
        f"zip=/opt/flow/$title.zip; if [ -f \"$zip\" ]; then echo \"ZIP=$zip\"; else echo \"ZIP=\"; fi; "
        f"else echo SERVICE=; echo SNAPSHOT=; echo TITLE=; echo ZIP=; fi"
    )
    p = remote_capture(cmd, logger=None, timeout=20)
    info: dict[str, Any] = {
        "environment": environment,
        "service_unit": service,
        "service_target": "",
        "snapshot": "",
        "title": "",
        "zip": "",
        "zip_basename": "",
    }
    for line in (p.stdout or "").splitlines():
        if "=" not in line:
            continue
        k, v = line.split("=", 1)
        v = v.strip()
        if k == "SERVICE":
            info["service_target"] = v
        elif k == "SNAPSHOT":
            info["snapshot"] = v
        elif k == "TITLE":
            info["title"] = v
            info["zip_basename"] = f"{v}.zip" if v else ""
        elif k == "ZIP":
            info["zip"] = v
    if logger is not None:
        logger.info(f"{environment} active snapshot: {info['title'] or '<none>'} zip={info['zip'] or '<none>'}")
    return info


def preprod_package_from_preprod(logger: Logger | None = None) -> dict[str, Any]:
    snap = remote_snapshot("preprod", logger)
    cfg = remote_config("preprod", logger)
    title = snap.get("title", "")
    commit_part = ""
    m = re.search(r"_([0-9A-Za-z]+)$", title)
    if m:
        commit_part = m.group(1)
    result = dict(snap)
    result.update({
        "config": cfg,
        "zip_ok": bool(snap.get("zip")),
        "title_commit": commit_part,
    })
    return result


def poll_attempts(default: int = 25) -> int:
    try:
        v = int(os.environ.get("RELEASE_POLL_ATTEMPTS", str(default)))
        return max(1, v)
    except Exception:
        return default


def poll_interval(default: float = 2.0) -> float:
    try:
        v = float(os.environ.get("RELEASE_POLL_INTERVAL", str(default)))
        return max(0.0, v)
    except Exception:
        return default


def preprod_health_snapshot(logger: Logger | None = None) -> dict[str, Any]:
    cfg = remote_config("preprod", logger=None)
    restart = remote_capture("systemctl show tuneloop-pre -p NRestarts --value 2>/dev/null || echo unknown", timeout=20)
    active = remote_capture("systemctl is-active tuneloop-pre 2>/dev/null || true", timeout=20)
    return {
        "config": cfg,
        "nrestarts_before": (restart.stdout or "").strip(),
        "active": (active.stdout or "").strip(),
    }


def collect_service_evidence(environment: str, evidence_dir: Path, logger: Logger,
                             extra: str = "") -> Path:
    """Collect immediate failure evidence from the remote service and local log."""
    service = "tuneloop-pre" if environment == "preprod" else "tuneloop"
    port = preprod_port() if environment == "preprod" else prod_port()
    evidence_dir.mkdir(parents=True, exist_ok=True)
    target = evidence_dir / f"{environment}-failure.md"
    commands = [
        ("config", f"curl -s --max-time 10 http://localhost:{port}/api/config || true"),
        ("systemctl_active", f"systemctl is-active {service} || true"),
        ("systemctl_status", f"systemctl show {service} -p NRestarts -p ActiveState -p SubState || true"),
        ("recent_fatal", f"sudo journalctl -u {service} --since '10 min ago' --no-pager 2>/dev/null | grep -iE 'FATAL|panic' | tail -80 || true"),
        ("recent_log", f"sudo journalctl -u {service} --since '10 min ago' --no-pager -n 120 2>/dev/null | tail -120 || true"),
    ]
    parts = [f"# {environment} release failure evidence", f"time: {utc_iso()}", ""]
    if extra:
        parts += [extra, ""]
    for name, cmd in commands:
        p = remote_capture(cmd, timeout=30)
        out = (p.stdout or "").strip()
        parts += [f"## {name}", "```", out[:12000], "```", ""]
    if logger.path and logger.path.exists():
        tail = logger.path.read_text(encoding="utf-8", errors="replace")[-12000:]
        parts += ["## local release log tail", "```", tail, "```", ""]
    target.write_text("\n".join(parts) + "\n", encoding="utf-8")
    return target


def service_health_check(environment: str, logger: Logger, *,
                         expected_build: str | None = None,
                         expected_version: str | None = None,
                         prev_nrestarts: str | None = None,
                         run_api_smoke: bool = True,
                         repo: str | None = None) -> tuple[bool, list[str], dict[str, Any]]:
    """Verify live service health, version/build, logs and API smoke."""
    service = "tuneloop-pre" if environment == "preprod" else "tuneloop"
    problems: list[str] = []
    cfg = remote_config(environment)
    if not cfg["healthy"]:
        problems.append(f"{environment} /api/config unhealthy (code={cfg['code']} build={cfg['build']!r})")
    if expected_build and cfg["build"]:
        if not build_matches_commit(cfg["build"], expected_build) and cfg["build"] != expected_build[:len(cfg["build"])]:
            problems.append(f"build mismatch: want {expected_build}, got {cfg['build']}")
    elif expected_build and not cfg["build"]:
        problems.append(f"build missing: want {expected_build}")
    if expected_version and cfg["version"] and cfg["version"] != expected_version:
        problems.append(f"version mismatch: want {expected_version}, got {cfg['version']}")

    active_p = remote_capture(f"systemctl is-active {service} 2>/dev/null || true")
    active = (active_p.stdout or "").strip()
    if active != "active":
        problems.append(f"{service} is not active: {active!r}")
    nr_p = remote_capture(f"systemctl show {service} -p NRestarts --value 2>/dev/null || echo unknown")
    nrestarts = (nr_p.stdout or "").strip()
    if prev_nrestarts and nrestarts.isdigit() and prev_nrestarts.isdigit() and int(nrestarts) > int(prev_nrestarts):
        problems.append(f"{service} restarted: NRestarts {prev_nrestarts} -> {nrestarts}")
    fatal_p = remote_capture(
        f"sudo journalctl -u {service} --since '10 min ago' --no-pager 2>/dev/null | grep -iE 'FATAL|panic' | tail -20 || true",
        timeout=30,
    )
    fatal = (fatal_p.stdout or "").strip()
    if fatal:
        problems.append(f"{service} logged FATAL/panic entries")

    smoke_ok = True
    if run_api_smoke:
        base_repo = repo or default_repo()
        smoke_script = os.path.join(base_repo, "scripts", "prerelease-smoke", "api-smoke.sh")
        if os.path.isfile(smoke_script):
            script = Path(smoke_script).read_text(encoding="utf-8")
            if environment == "prod":
                # api-smoke.sh accepts [internal] [external] [h5_external].
                cmd = (
                    f"bash -s -- http://localhost:{prod_port()} "
                    f"https://web.cadenzayueqi.com https://wx.cadenzayueqi.com"
                )
            else:
                cmd = "bash -s"
            p = remote_capture(cmd, timeout=120, input_text=script)
            out = (p.stdout or "").strip()
            if p.returncode != 0 or "RESULT: PASS" not in out:
                smoke_ok = False
                problems.append(f"{environment} API smoke failed (rc={p.returncode})")
            if logger.path:
                with logger.path.open("a", encoding="utf-8") as fp:
                    fp.write("\n--- api-smoke ---\n" + out + "\n")
            for line in out.splitlines():
                if line.startswith(("RESULT:", "FAILURES", "CONFIG_CODE", "VERSION=", "BUILD=")):
                    logger.info(f"smoke[{environment}] {line}")
        else:
            logger.warn("scripts/prerelease-smoke/api-smoke.sh missing; skipped API smoke")
    return (len(problems) == 0), problems, {"config": cfg, "active": active, "nrestarts": nrestarts, "fatal": fatal}


def rollback_environment(environment: str, previous: dict[str, Any], logger: Logger) -> dict[str, Any]:
    """Roll one environment back to the previous active snapshot zip."""
    zip_path = previous.get("zip") or ""
    prev_cfg = previous.get("config") or {}
    result: dict[str, Any] = {"attempted": False, "ok": False, "zip": zip_path, "detail": ""}
    if not zip_path or not str(zip_path).startswith("/opt/flow/"):
        result["detail"] = "no previous release zip recorded; cannot rollback"
        logger.error(result["detail"])
        return result
    result["attempted"] = True
    cmd = f"cd /opt/flow && ./deploy.sh {shlex.quote(str(zip_path))}"
    logger.warn(f"rolling back {environment} to {zip_path}")
    p = remote_capture(cmd, timeout=180)
    result["detail"] = ((p.stdout or "") + (p.stderr or "")).strip()[-2000:]
    if p.returncode != 0:
        logger.error(f"rollback command failed for {environment} (rc={p.returncode})")
        return result
    # Wait briefly for the rollback build to come back.
    want_build = str(prev_cfg.get("build") or "")
    last_cfg = remote_config(environment)
    for _ in range(poll_attempts(20)):
        last_cfg = remote_config(environment)
        if last_cfg["healthy"] and (not want_build or last_cfg["build"] == want_build):
            break
        time.sleep(poll_interval(2.0))
    result["config_after"] = last_cfg
    result["ok"] = bool(last_cfg["healthy"] and (not want_build or last_cfg["build"] == want_build))
    if not result["ok"]:
        logger.error(f"rollback verification failed for {environment}: {last_cfg}")
    else:
        logger.info(f"rolled back {environment}: version={last_cfg['version']} build={last_cfg['build']}")
    return result


# ---------------------------------------------------------------------------
# TestPlan / issue helpers
# ---------------------------------------------------------------------------

def gh_list_open_issues(repo: str, label: str, limit: int = 500) -> list[dict[str, Any]]:
    p = command_output([
        gh_bin(), "issue", "list", "--state", "open", "--label", label,
        "--limit", str(limit), "--json", "number,title,state,labels,updatedAt,createdAt,body",
    ], cwd=repo, check=False)
    if p.returncode != 0:
        return []
    try:
        data = json.loads(p.stdout or "[]")
    except Exception:
        return []
    return data if isinstance(data, list) else []


def gh_issue_view(repo: str, number: int, fields: str = "number,title,state,labels,body,comments") -> dict[str, Any]:
    p = command_output([
        gh_bin(), "issue", "view", str(number), "--json", fields,
    ], cwd=repo, check=True)
    return json.loads(p.stdout or "{}")


def gh_issue_edit(repo: str, number: int, args: Sequence[str]) -> None:
    command_output([gh_bin(), "issue", "edit", str(number), *args], cwd=repo, check=True)


def gh_issue_comment(repo: str, number: int, body: str) -> None:
    fd, path = tempfile.mkstemp(prefix="release-comment-", suffix=".md")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fp:
            fp.write(body)
        command_output([gh_bin(), "issue", "comment", str(number), "--body-file", path], cwd=repo, check=True)
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass


# ---------------------------------------------------------------------------
# Release Dashboard Issue (state store + release notes tables)
# ---------------------------------------------------------------------------

def _md_escape(value: Any) -> str:
    text = str(value if value is not None else "")
    text = text.replace("\r", " ").replace("\n", " ")
    text = text.replace("|", "\\|")
    return text.strip()


def _md_row(cells: Sequence[Any]) -> str:
    return "| " + " | ".join(_md_escape(c) for c in cells) + " |"


def _split_md_row(line: str) -> list[str]:
    s = line.strip()
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    cells: list[str] = []
    cur = []
    escaped = False
    for ch in s:
        if escaped:
            cur.append(ch)
            escaped = False
        elif ch == "\\":
            escaped = True
        elif ch == "|":
            cells.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    cells.append("".join(cur).strip())
    return [c.replace("<br>", "\n") for c in cells]


class Dashboard:
    def __init__(self, repo: str, number: int | None = None, body: str = ""):
        self.repo = repo
        self.number = number
        self.body = body
        self.state: dict[str, Any] = {}
        self.prerelease_rows: list[list[str]] = []
        self.release_rows: list[list[str]] = []
        self.exists = number is not None

    @staticmethod
    def initial_body() -> str:
        return "\n".join([
            DASHBOARD_MARKER,
            "# Release Dashboard",
            "",
            "> 自动维护：`/prerelease` 与 `/release`（`scripts/prerelease.sh` / `scripts/release.sh`）。",
            "> 请勿手动移动下方标记；预生产表记录上次生产发布以来的每次预生产发布，生产发布成功后清理。",
            "",
            "## Prerelease (since last production release)",
            "",
            _md_row(PRERELEASE_HEADERS),
            "|" + "|".join(["---"] * len(PRERELEASE_HEADERS)) + "|",
            PRERELEASE_END,
            "",
            "## Release Notes",
            "",
            _md_row(RELEASE_HEADERS),
            "|" + "|".join(["---"] * len(RELEASE_HEADERS)) + "|",
            RELEASE_END,
            "",
            "<!-- release-state:v1",
            "{}",
            "-->",
            "",
        ])

    def parse(self) -> None:
        m = STATE_RE.search(self.body or "")
        if m:
            try:
                loaded = json.loads(m.group(1) or "{}")
                self.state = loaded if isinstance(loaded, dict) else {}
            except Exception:
                self.state = {}
        else:
            self.state = {}
        self.prerelease_rows = self._parse_rows(PRERELEASE_END, len(PRERELEASE_HEADERS))
        self.release_rows = self._parse_rows(RELEASE_END, len(RELEASE_HEADERS))

    def _parse_rows(self, end_marker: str, ncols: int) -> list[list[str]]:
        rows: list[list[str]] = []
        in_section = False
        for line in (self.body or "").splitlines():
            if line.startswith("## "):
                in_section = "Prerelease" in line if end_marker == PRERELEASE_END else "Release Notes" in line
                continue
            if line.strip() == end_marker:
                break
            if not in_section or not line.strip().startswith("|"):
                continue
            cells = _split_md_row(line)
            if len(cells) != ncols:
                continue
            if all(set(c) <= set("-: ") for c in cells) or cells[0] == (PRERELEASE_HEADERS if end_marker == PRERELEASE_END else RELEASE_HEADERS)[0]:
                continue
            rows.append(cells)
        return rows

    def render(self) -> str:
        def render_section(header: str, headers: list[str], rows: list[list[str]], end_marker: str) -> list[str]:
            out = [f"## {header}", "", _md_row(headers), "|" + "|".join(["---"] * len(headers)) + "|"]
            for row in rows:
                out.append(_md_row(row + [""] * (len(headers) - len(row))))
            out.append(end_marker)
            return out

        lines = [
            DASHBOARD_MARKER,
            "# Release Dashboard",
            "",
            "> 自动维护：`/prerelease` 与 `/release`（`scripts/prerelease.sh` / `scripts/release.sh`）。",
            "> 请勿手动移动下方标记；预生产表记录上次生产发布以来的每次预生产发布，生产发布成功后清理。",
            "",
        ]
        lines += render_section("Prerelease (since last production release)", PRERELEASE_HEADERS, self.prerelease_rows, PRERELEASE_END)
        lines += [""]
        lines += render_section("Release Notes", RELEASE_HEADERS, self.release_rows, RELEASE_END)
        lines += ["", "<!-- release-state:v1", json.dumps(self.state, ensure_ascii=False, indent=2, sort_keys=True), "-->", ""]
        self.body = "\n".join(lines)
        return self.body

    def weapp_state(self, kind: str) -> dict[str, Any] | None:
        st = self.state.get(kind)
        return st if isinstance(st, dict) and st.get("commit") else None

    def set_weapp_state(self, kind: str, value: dict[str, Any] | None) -> None:
        if value is None:
            self.state.pop(kind, None)
        else:
            self.state[kind] = value

    def append_prerelease(self, row: Sequence[Any]) -> None:
        self.prerelease_rows.append([str(x) for x in row])

    def finalize_release(self, row: Sequence[Any]) -> None:
        self.release_rows.append([str(x) for x in row])
        self.prerelease_rows = []

    @classmethod
    def find(cls, repo: str) -> "Dashboard | None":
        p = command_output([
            gh_bin(), "issue", "list", "--state", "open", "--label", DASHBOARD_LABEL,
            "--limit", "20", "--json", "number,title,body",
        ], cwd=repo, check=False)
        items: list[dict[str, Any]] = []
        if p.returncode == 0:
            try:
                items = json.loads(p.stdout or "[]") or []
            except Exception:
                items = []
        if not items:
            # Fallback: search by exact title in case the label was not applied yet.
            p2 = command_output([
                gh_bin(), "issue", "list", "--state", "open", "--search", f'"{DASHBOARD_TITLE}" in:title',
                "--limit", "20", "--json", "number,title,body",
            ], cwd=repo, check=False)
            if p2.returncode == 0:
                try:
                    items = [x for x in (json.loads(p2.stdout or "[]") or []) if x.get("title") == DASHBOARD_TITLE]
                except Exception:
                    items = []
        if not items:
            return None
        item = sorted(items, key=lambda x: int(x.get("number", 0)))[0]
        d = cls(repo, int(item["number"]), item.get("body") or cls.initial_body())
        d.parse()
        return d

    @classmethod
    def ensure(cls, repo: str, logger: Logger | None = None, create: bool = True) -> "Dashboard | None":
        d = cls.find(repo)
        if d is not None:
            return d
        if not create:
            return None
        # Ensure label exists (idempotent; ignore failure if it already exists).
        command_output([
            gh_bin(), "label", "create", DASHBOARD_LABEL, "--color", "1D76DB",
            "--description", "Release dashboard and state (auto-maintained by /prerelease and /release)",
        ], cwd=repo, check=False)
        body = cls.initial_body()
        tmp_dir = Path(repo) / "tmp"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        fd, path = tempfile.mkstemp(prefix="release-dashboard-", suffix=".md", dir=str(tmp_dir))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fp:
                fp.write(body)
            p = command_output([
                gh_bin(), "issue", "create", "--title", DASHBOARD_TITLE,
                "--label", DASHBOARD_LABEL, "--body-file", path,
            ], cwd=repo, check=True)
        finally:
            try:
                os.unlink(path)
            except OSError:
                pass
        m = re.search(r"/issues/(\d+)", p.stdout or "")
        if not m:
            raise ReleaseError(f"could not parse dashboard issue number from gh output: {(p.stdout or '').strip()}")
        num = int(m.group(1))
        if logger:
            logger.info(f"created release dashboard issue #{num}")
        d = cls(repo, num, body)
        d.parse()
        return d

    def save(self, logger: Logger | None = None) -> None:
        if not self.number:
            raise ReleaseError("dashboard issue not initialized")
        self.render()
        tmp_dir = Path(self.repo) / "tmp"
        tmp_dir.mkdir(parents=True, exist_ok=True)
        fd, path = tempfile.mkstemp(prefix=f"release-dashboard-{self.number}-", suffix=".md", dir=str(tmp_dir))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fp:
                fp.write(self.body)
            command_output([gh_bin(), "issue", "edit", str(self.number), "--body-file", path],
                           cwd=self.repo, check=True)
        finally:
            try:
                os.unlink(path)
            except OSError:
                pass
        if logger:
            logger.info(f"updated release dashboard #{self.number}")

    def comment(self, body: str, logger: Logger | None = None) -> None:
        if not self.number:
            return
        gh_issue_comment(self.repo, self.number, body)
        if logger:
            logger.info(f"commented on release dashboard #{self.number}")


def format_weapp_state(state: dict[str, Any] | None) -> str:
    if not state or not state.get("commit"):
        return "-"
    return f"{state.get('version', '-')}@{str(state.get('commit'))[:9]}"

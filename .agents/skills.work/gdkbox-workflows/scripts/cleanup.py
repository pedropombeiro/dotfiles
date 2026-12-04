#!/usr/bin/env python3
"""Safe, bounded cleanup helper for gdkbox-workflows host state directories."""

import argparse
import errno
import fcntl
import json
import os
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path


def default_state_dir():
    xdg_state = os.environ.get("XDG_STATE_HOME")
    base = Path(xdg_state) if xdg_state else Path.home() / ".local" / "state"
    return base / "gdkbox-workflows"


def ensure_safe_state_root(state_dir):
    resolved = state_dir.resolve()
    home = Path.home().resolve()
    if resolved == resolved.parent or resolved == home:
        raise ValueError(f"Refusing unsafe state directory: {resolved}")
    return resolved


def ensure_within(target, state_root):
    if target.is_symlink():
        raise ValueError(f"Refusing to follow symlink: {target}")
    resolved = target.resolve()
    if resolved == state_root or not resolved.is_relative_to(state_root):
        raise ValueError(f"Target escapes state directory: {target}")
    return resolved


def is_git_checkout(path):
    if path.is_symlink() or not path.is_dir():
        return False
    dot_git = path / ".git"
    return dot_git.is_file() or (dot_git.is_dir() and not dot_git.is_symlink())


def worktree_common_dir(checkout):
    dot_git = checkout / ".git"
    if not dot_git.is_file() or dot_git.is_symlink():
        return None
    try:
        first_line = dot_git.read_text(encoding="utf-8", errors="replace").splitlines()[0]
    except (OSError, IndexError):
        return None
    prefix = "gitdir:"
    if not first_line.startswith(prefix):
        return None
    raw_gitdir = first_line[len(prefix) :].strip()
    if not raw_gitdir:
        return None
    gitdir = Path(raw_gitdir)
    if not gitdir.is_absolute():
        gitdir = (checkout / gitdir).resolve()
    else:
        gitdir = gitdir.resolve()
    commondir_file = gitdir / "commondir"
    if commondir_file.is_file():
        try:
            rel = commondir_file.read_text(encoding="utf-8", errors="replace").strip()
            if rel:
                common = Path(rel)
                if not common.is_absolute():
                    common = (gitdir / common).resolve()
                return common
        except OSError:
            pass
    if gitdir.parent.name == "worktrees":
        return gitdir.parent.parent
    return None


def is_lock_held(lock_path):
    if not lock_path.is_file() or lock_path.is_symlink():
        return False
    fd = None
    try:
        try:
            fd = os.open(lock_path, os.O_RDONLY)
        except PermissionError:
            fd = os.open(lock_path, os.O_RDWR)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
        except OSError as exc:
            return exc.errno in (errno.EACCES, errno.EAGAIN)
        else:
            fcntl.flock(fd, fcntl.LOCK_UN)
            return False
    except FileNotFoundError:
        return False
    finally:
        if fd is not None:
            os.close(fd)


def checkout_lock_path(checkout):
    return checkout.with_name(checkout.name + ".gdk-job.lock")


def inspect_run(run_dir):
    """Walk run_dir without descending into Git checkouts.

    Returns (checkouts, lock_files, latest_mtime).
    """
    checkouts = []
    lock_files = []
    latest_mtime = run_dir.lstat().st_mtime

    sibling_lock = checkout_lock_path(run_dir)
    if sibling_lock.is_file() and not sibling_lock.is_symlink():
        lock_files.append(sibling_lock)

    for root_str, dirnames, filenames in os.walk(run_dir, followlinks=False):
        root = Path(root_str)
        try:
            latest_mtime = max(latest_mtime, root.lstat().st_mtime)
        except FileNotFoundError:
            continue

        for name in filenames:
            entry = root / name
            try:
                latest_mtime = max(latest_mtime, entry.lstat().st_mtime)
            except FileNotFoundError:
                continue
            if name.endswith(".gdk-job.lock") and not entry.is_symlink():
                lock_files.append(entry)

        kept = []
        for name in list(dirnames):
            sub = root / name
            if sub.is_symlink():
                try:
                    latest_mtime = max(latest_mtime, sub.lstat().st_mtime)
                except FileNotFoundError:
                    pass
                continue
            if is_git_checkout(sub):
                checkouts.append(sub)
                try:
                    latest_mtime = max(latest_mtime, sub.lstat().st_mtime)
                    latest_mtime = max(latest_mtime, (sub / ".git").lstat().st_mtime)
                except FileNotFoundError:
                    pass
                lock_path = checkout_lock_path(sub)
                if lock_path.is_file() and not lock_path.is_symlink():
                    lock_files.append(lock_path)
            else:
                kept.append(name)
        dirnames[:] = kept

    return checkouts, lock_files, latest_mtime


def _handle_remove_readonly(func, path, _exc):
    parent = os.path.dirname(path)
    if parent:
        os.chmod(parent, os.stat(parent).st_mode | stat.S_IWUSR | stat.S_IXUSR)
    if not os.path.islink(path):
        mode = os.stat(path).st_mode
        add = stat.S_IWUSR | (stat.S_IXUSR if stat.S_ISDIR(mode) else 0)
        os.chmod(path, mode | add)
    func(path)


def safe_rmtree(target, state_root):
    resolved = ensure_within(target, state_root)
    if sys.version_info >= (3, 12):
        shutil.rmtree(resolved, onexc=_handle_remove_readonly)
    else:
        shutil.rmtree(resolved, onerror=_handle_remove_readonly)


def remove_checkout(checkout, state_root, repos_to_prune, dry_run):
    resolved = ensure_within(checkout, state_root)
    common_dir = worktree_common_dir(resolved)
    if common_dir is not None and common_dir.is_dir():
        repos_to_prune.add(common_dir)

    if dry_run:
        return

    if common_dir is not None and common_dir.is_dir():
        subprocess.run(
            ["git", "--git-dir", str(common_dir), "worktree", "remove", "--force", str(resolved)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )

    if resolved.exists():
        safe_rmtree(resolved, state_root)

    lock_path = checkout_lock_path(resolved)
    if lock_path.is_file() and not lock_path.is_symlink() and not is_lock_held(lock_path):
        try:
            ensure_within(lock_path, state_root).unlink()
        except FileNotFoundError:
            pass


def remove_empty_parents(start_dir, stop_dir, state_root):
    current = start_dir
    stop_resolved = stop_dir.resolve()
    while current.resolve() != stop_resolved:
        ensure_within(current, state_root)
        try:
            current.rmdir()
        except OSError:
            break
        current = current.parent


def prune_repos(repos_to_prune, removed_paths, dry_run):
    pruned = []
    for common_dir in sorted(repos_to_prune):
        if any(common_dir.is_relative_to(removed) for removed in removed_paths):
            continue
        if not common_dir.is_dir():
            continue
        if not dry_run:
            subprocess.run(
                ["git", "--git-dir", str(common_dir), "worktree", "prune"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                check=False,
            )
        pruned.append(str(common_dir))
    return pruned


def validate_run_name(name):
    if not name or name in {".", ".."} or "/" in name or "\\" in name:
        raise ValueError(f"Invalid run name: {name!r}")
    return name


def run_cleanup(
    state_dir,
    *,
    clean_checkouts=False,
    run_names=None,
    prune_older_than=None,
    dry_run=False,
    now=None,
):
    if not clean_checkouts and prune_older_than is None:
        raise ValueError("Specify at least one action: --checkouts or --prune-older-than")
    if prune_older_than is not None and prune_older_than < 0:
        raise ValueError("--prune-older-than must be non-negative")

    result = {
        "state_dir": str(state_dir),
        "dry_run": dry_run,
        "removed_checkouts": [],
        "removed_runs": [],
        "pruned_repos": [],
        "skipped_locked": [],
    }

    if not state_dir.exists():
        if run_names:
            raise ValueError(f"State directory does not exist: {state_dir}")
        return result

    state_root = ensure_safe_state_root(state_dir)
    current_time = time.time() if now is None else now
    repos_to_prune = set()
    removed_run_set = set()

    if run_names:
        target_runs = []
        for raw_name in run_names:
            name = validate_run_name(raw_name)
            run_dir = state_root / name
            if not run_dir.exists() or run_dir.is_symlink() or not run_dir.is_dir():
                raise ValueError(f"Run directory not found: {name}")
            ensure_within(run_dir, state_root)
            target_runs.append(run_dir)
    else:
        target_runs = sorted(
            entry
            for entry in state_root.iterdir()
            if entry.is_dir() and not entry.is_symlink()
        )

    if prune_older_than is not None:
        cutoff = current_time - (prune_older_than * 86400)
        for run_dir in target_runs:
            checkouts, lock_files, latest_mtime = inspect_run(run_dir)
            if latest_mtime > cutoff:
                continue
            if any(is_lock_held(lock) for lock in lock_files):
                result["skipped_locked"].append(str(run_dir))
                continue
            for checkout in checkouts:
                remove_checkout(checkout, state_root, repos_to_prune, dry_run)
            if not dry_run:
                safe_rmtree(run_dir, state_root)
                sibling_lock = checkout_lock_path(run_dir)
                if (
                    sibling_lock.is_file()
                    and not sibling_lock.is_symlink()
                    and not is_lock_held(sibling_lock)
                ):
                    try:
                        ensure_within(sibling_lock, state_root).unlink()
                    except FileNotFoundError:
                        pass
            removed_run_set.add(run_dir)
            result["removed_runs"].append(str(run_dir))

    if clean_checkouts:
        for run_dir in target_runs:
            if run_dir in removed_run_set:
                continue
            checkouts, _lock_files, _latest_mtime = inspect_run(run_dir)
            for checkout in checkouts:
                if is_lock_held(checkout_lock_path(checkout)):
                    result["skipped_locked"].append(str(checkout))
                    continue
                remove_checkout(checkout, state_root, repos_to_prune, dry_run)
                if not dry_run:
                    remove_empty_parents(checkout.parent, run_dir, state_root)
                result["removed_checkouts"].append(str(checkout))

    removed_paths = [
        Path(p).resolve()
        for p in (*result["removed_runs"], *result["removed_checkouts"])
    ]
    result["pruned_repos"] = prune_repos(repos_to_prune, removed_paths, dry_run)
    return result


def format_summary(result):
    verb = "Would remove" if result["dry_run"] else "Removed"
    lines = []
    for path in result["removed_runs"]:
        lines.append(f"{verb} run: {path}")
    for path in result["removed_checkouts"]:
        lines.append(f"{verb} checkout: {path}")
    for path in result["skipped_locked"]:
        lines.append(f"Skipped locked: {path}")
    if result["pruned_repos"]:
        action = "Would prune worktrees in" if result["dry_run"] else "Pruned worktrees in"
        for repo in result["pruned_repos"]:
            lines.append(f"{action}: {repo}")
    if not lines:
        return "Nothing to clean."
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--state-dir",
        type=Path,
        default=default_state_dir(),
        help="Workflow state directory (default: $XDG_STATE_HOME/gdkbox-workflows).",
    )
    parser.add_argument(
        "--checkouts",
        action="store_true",
        help="Remove disposable Git checkouts inside run directories while keeping artifacts.",
    )
    parser.add_argument(
        "--run",
        action="append",
        dest="runs",
        help="Limit cleanup to a specific run directory name under --state-dir (repeatable).",
    )
    parser.add_argument(
        "--prune-older-than",
        type=float,
        metavar="DAYS",
        help="Remove entire run directories with no activity in the last DAYS days.",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Report what would be removed without deleting anything.",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="Emit machine-readable JSON output.",
    )
    args = parser.parse_args(argv)
    try:
        result = run_cleanup(
            args.state_dir,
            clean_checkouts=args.checkouts,
            run_names=args.runs,
            prune_older_than=args.prune_older_than,
            dry_run=args.dry_run,
        )
    except (ValueError, OSError) as exc:
        print(f"cleanup: {exc}", file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(format_summary(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Run with python3 -m unittest discover -s scripts -v from the skill directory."""

import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

CLEANUP = Path(__file__).with_name("cleanup.py").resolve()


class CleanupTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.state_dir = self.root / "gdkbox-workflows"
        self.state_dir.mkdir()
        self.repo = self.root / "gitlab"
        self.repo.mkdir()
        self.git("init", "-q")
        self.git("config", "user.name", "Fixture")
        self.git("config", "user.email", "fixture@example.com")
        (self.repo / "README.md").write_text("fixture\n")
        self.git("add", "README.md")
        self.git("commit", "-qm", "Initial commit")

    def git(self, *args, cwd=None):
        return subprocess.check_output(
            ["git", *args], cwd=cwd or self.repo, text=True
        )

    def run_cleanup(self, *args):
        return subprocess.run(
            [sys.executable, str(CLEANUP), "--state-dir", str(self.state_dir), *args],
            capture_output=True,
            text=True,
            check=False,
            timeout=30,
        )

    def add_worktree(self, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        self.git("worktree", "add", "-q", "--detach", str(target), "HEAD")

    def add_clone(self, target):
        target.parent.mkdir(parents=True, exist_ok=True)
        self.git("clone", "-q", str(self.repo), str(target))

    def set_tree_mtime(self, root, ts):
        for current, dirnames, filenames in os.walk(root, topdown=False, followlinks=False):
            cur = Path(current)
            for name in filenames:
                os.utime(cur / name, (ts, ts), follow_symlinks=False)
            for name in dirnames:
                os.utime(cur / name, (ts, ts), follow_symlinks=False)
        os.utime(root, (ts, ts), follow_symlinks=False)

    def hold_lock(self, lock_path):
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        code = (
            "import fcntl, sys\n"
            "f = open(sys.argv[1], 'a')\n"
            "fcntl.flock(f, fcntl.LOCK_EX)\n"
            "print('locked', flush=True)\n"
            "sys.stdin.read()\n"
        )
        proc = subprocess.Popen(
            [sys.executable, "-c", code, str(lock_path)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.addCleanup(self._stop_proc, proc)
        ready = proc.stdout.readline().strip()
        if ready != "locked":
            self._stop_proc(proc)
            self.fail(f"Lock helper failed: {proc.stderr.read()}")
        return proc

    def _stop_proc(self, proc):
        if proc.poll() is None:
            if proc.stdin:
                proc.stdin.close()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        for stream in (proc.stdin, proc.stdout, proc.stderr):
            if stream and not stream.closed:
                stream.close()

    def test_checkouts_removes_worktrees_and_clones_but_keeps_artifacts(self):
        run_a = self.state_dir / "run-a"
        run_b = self.state_dir / "run-b"
        wt = run_a / "host-restore.abc" / "checkout"
        clone = run_a / "IF2-30"
        other_wt = run_b / "checkout"
        self.add_worktree(wt)
        self.add_clone(clone)
        self.add_worktree(other_wt)

        artifact = run_a / "checkpoint.patch"
        artifact.write_text("diff --git a/a b/a\n")
        stale_lock = wt.with_name("checkout.gdk-job.lock")
        stale_lock.write_text("")
        readonly_file = clone / "readonly.pack"
        readonly_file.write_text("pack")
        readonly_file.chmod(stat.S_IRUSR)

        proc = self.run_cleanup("--checkouts", "--run", "run-a", "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)

        self.assertEqual(len(data["removed_checkouts"]), 2)
        self.assertFalse(wt.exists())
        self.assertFalse((run_a / "host-restore.abc").exists())
        self.assertFalse(clone.exists())
        self.assertTrue(artifact.is_file())
        self.assertTrue(other_wt.is_dir())

        worktrees = self.git("worktree", "list", "--porcelain")
        self.assertNotIn(str(wt), worktrees)
        self.assertIn(str(other_wt), worktrees)

    def test_prune_older_than_removes_expired_runs_and_prunes_worktrees(self):
        old_run = self.state_dir / "old-run"
        recent_artifact_run = self.state_dir / "touched-run"
        fresh_run = self.state_dir / "fresh-run"

        old_wt = old_run / "restore" / "checkout"
        self.add_worktree(old_wt)
        (old_run / "checkpoint.json").write_text("{}\n")

        recent_artifact_run.mkdir()
        (recent_artifact_run / "old.log").write_text("old\n")
        (recent_artifact_run / "recent.log").write_text("new\n")

        fresh_run.mkdir()
        (fresh_run / "checkpoint.json").write_text("{}\n")

        twenty_days_ago = time.time() - (20 * 86400)
        self.set_tree_mtime(old_run, twenty_days_ago)
        self.set_tree_mtime(recent_artifact_run, twenty_days_ago)
        os.utime(recent_artifact_run / "recent.log", None)

        proc = self.run_cleanup("--prune-older-than", "14", "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)

        self.assertEqual(data["removed_runs"], [str(old_run)])
        self.assertFalse(old_run.exists())
        self.assertTrue(recent_artifact_run.is_dir())
        self.assertTrue(fresh_run.is_dir())

        worktrees = self.git("worktree", "list", "--porcelain")
        self.assertNotIn(str(old_wt), worktrees)

    def test_active_lock_prevents_checkout_and_run_removal(self):
        run_dir = self.state_dir / "active-run"
        wt = run_dir / "checkout"
        self.add_worktree(wt)
        lock_path = wt.with_name("checkout.gdk-job.lock")
        twenty_days_ago = time.time() - (20 * 86400)
        self.set_tree_mtime(run_dir, twenty_days_ago)

        self.hold_lock(lock_path)
        os.utime(lock_path, (twenty_days_ago, twenty_days_ago))
        os.utime(run_dir, (twenty_days_ago, twenty_days_ago))

        proc = self.run_cleanup("--checkouts", "--prune-older-than", "14", "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)

        self.assertEqual(data["removed_runs"], [])
        self.assertEqual(data["removed_checkouts"], [])
        self.assertIn(str(run_dir), data["skipped_locked"])
        self.assertIn(str(wt), data["skipped_locked"])
        self.assertTrue(wt.is_dir())

    def test_dry_run_makes_no_changes(self):
        run_dir = self.state_dir / "old-run"
        wt = run_dir / "checkout"
        self.add_worktree(wt)
        twenty_days_ago = time.time() - (20 * 86400)
        self.set_tree_mtime(run_dir, twenty_days_ago)

        proc = self.run_cleanup("--prune-older-than", "14", "--dry-run", "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)

        self.assertTrue(data["dry_run"])
        self.assertEqual(data["removed_runs"], [str(run_dir)])
        self.assertTrue(wt.is_dir())
        self.assertIn(str(wt), self.git("worktree", "list", "--porcelain"))

    def test_ignores_symlinks_pointing_outside_state_dir(self):
        outside = self.root / "outside-repo"
        self.add_clone(outside)
        run_dir = self.state_dir / "symlink-run"
        run_dir.mkdir()
        link = run_dir / "checkout"
        link.symlink_to(outside)

        proc = self.run_cleanup("--checkouts", "--run", "symlink-run", "--json")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)

        self.assertEqual(data["removed_checkouts"], [])
        self.assertTrue(outside.is_dir())
        self.assertTrue(link.is_symlink())

    def test_rejects_unsafe_run_name_and_missing_action(self):
        bad_name = self.run_cleanup("--checkouts", "--run", "../gitlab")
        self.assertNotEqual(bad_name.returncode, 0)
        self.assertIn("Invalid run name", bad_name.stderr)

        no_action = self.run_cleanup()
        self.assertNotEqual(no_action.returncode, 0)
        self.assertIn("Specify at least one action", no_action.stderr)

    def test_missing_state_dir_succeeds_as_noop(self):
        missing = self.root / "does-not-exist"
        proc = subprocess.run(
            [
                sys.executable,
                str(CLEANUP),
                "--state-dir",
                str(missing),
                "--prune-older-than",
                "14",
                "--json",
            ],
            capture_output=True,
            text=True,
            check=False,
            timeout=30,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertEqual(data["removed_runs"], [])


if __name__ == "__main__":
    unittest.main()

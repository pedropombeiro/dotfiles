#!/usr/bin/env python3
"""Exercise the triage CLI against a fake gws process."""

import base64
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from gmail_triage import Gmail, GmailError

FAKE_GWS = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

path = Path(os.environ['FAKE_MAILBOX'])
state = json.loads(path.read_text())
command = ' '.join(sys.argv[3:sys.argv.index('--params')])
params = json.loads(sys.argv[sys.argv.index('--params') + 1])
body = json.loads(sys.argv[sys.argv.index('--json') + 1]) if '--json' in sys.argv else None
state.setdefault('calls', []).append([command, params, body])
messages = state['messages']
result = {}
error = ''
if command == 'getProfile':
    result = {'emailAddress': state.get('account', 'ppombeiro@gitlab.com'), 'historyId': '155'}
elif command == 'messages list':
    unread = [m for m in messages if 'UNREAD' in m['labelIds']]
    start = int(params.get('pageToken', '0'))
    result = {'messages': unread[start:start + 6], 'resultSizeEstimate': len(unread)}
    if start + 6 < len(unread):
        result['nextPageToken'] = str(start + 6)
elif command == 'threads get':
    result = {'id': params['id'], 'messages': [m for m in messages if m['threadId'] == params['id']]}
elif command == 'history list':
    result = {'historyId': '155', 'history': state.get('history', [])}
    if state.get('expired'):
        error = 'HTTP 404'
elif command == 'messages batchModify':
    for m in messages:
        if m['id'] in body['ids'] and m['id'] != state.get('leave_unread'):
            m['labelIds'].remove('UNREAD')
elif command in ('messages modify', 'messages trash'):
    result = next(m for m in messages if m['id'] == params['id'])
    if command == 'messages modify':
        if result['id'] == state.get('fail_on'):
            error = 'request failed'
        else:
            result['labelIds'].remove('UNREAD')
    else:
        result['labelIds'].append('TRASH')
else:
    error = 'Unexpected command: ' + command
path.write_text(json.dumps(state))
if error:
    sys.exit(error)
print(json.dumps(result))
"""

FAKE_GLAB = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path

state = json.loads(Path(os.environ['FAKE_MAILBOX']).read_text())
if 'projects/42/merge_requests/7' in sys.argv:
    print(json.dumps(state['mr']))
elif 'projects/42/merge_requests/7/discussions?per_page=100' in sys.argv:
    if state.get('discussions_unavailable'):
        sys.exit('Discussions unavailable')
    assert '--paginate' in sys.argv
    for discussion in state.get('discussions', []):
        print(json.dumps(discussion))
else:
    sys.exit('Unexpected GitLab request')
"""

MR_URL = "https://gitlab.com/example/project/-/merge_requests/7"


def notice(mid, date, status):
    text = (
        f"\r\nMerge request !7 was {status}\r\n\r\n"
        f"Merge request URL: {MR_URL}\r\n"
        "Branches: branch to main\r\nAuthor: Example\r\n\r\n-- \r\nFooter\r\n"
    )
    if status == "discussions resolved":
        text = f"\r\nAll discussions on merge request !7 were resolved by Example\r\n\r\n{MR_URL}\r\n\r\n-- \r\nFooter\r\n"
    return {
        "id": mid,
        "threadId": "t",
        "internalDate": str(date),
        "labelIds": ["UNREAD"],
        "payload": {
            "headers": [
                {"name": name, "value": value}
                for name, value in (
                    ("X-GitLab-Project-Id", "42"),
                    ("X-GitLab-Project-Path", "example/project"),
                    ("X-GitLab-MergeRequest-IID", "7"),
                    ("X-GitLab-MergeRequest-ID", "1234"),
                    ("Sender", "gitlab@mg.gitlab.com"),
                    ("Auto-Submitted", "auto-generated"),
                )
            ],
            "mimeType": "text/plain",
            "body": {
                "data": base64.urlsafe_b64encode(text.encode()).decode().rstrip("=")
            },
        },
    }


class GmailTriageTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)
        self.mailbox = self.directory / "mailbox.json"
        self.plan = self.directory / "plan.json"
        fake = self.directory / "gws"
        fake.write_text(FAKE_GWS)
        fake.chmod(0o700)
        fake_glab = self.directory / "glab"
        fake_glab.write_text(FAKE_GLAB)
        fake_glab.chmod(0o700)
        self.env = {
            **os.environ,
            "PATH": f"{self.directory}:{os.environ['PATH']}",
            "FAKE_MAILBOX": str(self.mailbox),
            "XDG_CACHE_HOME": str(self.directory),
        }
        self.update(
            messages=[
                {
                    "id": str(i),
                    "threadId": "t",
                    "internalDate": str(i),
                    "labelIds": ["UNREAD"],
                }
                for i in range(12)
            ]
        )

    def update(self, **changes):
        state = json.loads(self.mailbox.read_text()) if self.mailbox.exists() else {}
        self.mailbox.write_text(json.dumps({**state, **changes}))

    def calls(self):
        return json.loads(self.mailbox.read_text())["calls"]

    def run_cli(self, *args, success=True):
        result = subprocess.run(
            [sys.executable, str(Path(__file__).with_name("gmail_triage.py")), *args],
            env=self.env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        if success:
            self.assertEqual(result.returncode, 0, result.stderr)
            return json.loads(result.stdout)
        self.assertNotEqual(result.returncode, 0)
        return result.stderr

    def make_plan(self, selections):
        plan = self.run_cli("collect")
        plan["threads"]["t"]["decisions"] = selections
        self.plan.write_text(json.dumps(plan))
        return plan

    def test_collect_deduplicates_threads_and_reuses_history(self):
        self.make_plan(["keep"] * 12)
        commands = [call[0] for call in self.calls()]
        self.assertEqual(commands.count("messages list"), 2)
        self.assertEqual(commands.count("threads get"), 1)
        self.run_cli("collect", "--save-plan", str(self.plan))
        self.assertEqual(self.run_cli("collect")["reused"], ["t"])
        self.update(history=[{"labelsAdded": [{"message": {"threadId": "t"}}]}])
        self.assertEqual(self.run_cli("collect")["reused"], [])
        self.update(expired=True)
        self.assertIn("metadata", self.run_cli("collect")["threads"]["t"])

    def test_rejects_a_read_after_attention_and_requires_authorization(self):
        self.make_plan(["keep", "read"] + ["keep"] * 10)
        error = self.run_cli(
            "apply", "--authorized", "--plan", str(self.plan), success=False
        )
        self.assertIn("start of the unread thread", error)
        self.run_cli("apply", "--plan", str(self.plan), success=False)
        self.assertFalse(any(call[2] for call in self.calls()))

    def test_unread_trash_blocks_later_reads_in_preview(self):
        messages = json.loads(self.mailbox.read_text())["messages"][:3]
        messages[1]["labelIds"].append("TRASH")
        self.update(messages=messages)

        preview = self.make_plan(["read", "keep", "trash"])
        expected = {"0": ["read", "trash"], "1": [], "2": ["trash"]}
        self.assertEqual(preview["threads"]["t"]["writeOptions"], expected)
        self.run_cli("collect", "--save-plan", str(self.plan))
        cached = self.run_cli("collect")
        self.assertEqual(cached["reused"], ["t"])
        self.assertEqual(cached["threads"]["t"]["writeOptions"], expected)
        result = self.run_cli("apply", "--authorized", "--plan", str(self.plan))
        self.assertEqual(result["read"], ["0"])
        self.assertEqual(result["trash"], ["2"])

    def test_apply_skips_changed_threads(self):
        self.make_plan(["read"] + ["keep"] * 11)
        state = json.loads(self.mailbox.read_text())
        self.update(
            messages=state["messages"]
            + [{"id": "new", "threadId": "t", "labelIds": ["UNREAD"]}]
        )
        result = self.run_cli("apply", "--authorized", "--plan", str(self.plan))
        self.assertIn("t", result["skipped"])
        self.assertEqual(result["read"], [])

    def merged_mr_mail(self, *messages):
        self.update(
            messages=list(messages),
            mr={
                "id": 1234,
                "project_id": 42,
                "iid": 7,
                "web_url": MR_URL,
                "state": "merged",
                "author": {"username": "pedropombeiro"},
                "merged_at": "2026-12-18T18:24:48.626Z",
                "blocking_discussions_resolved": True,
            },
        )

    def test_apply_classifies_merge_notice_that_arrived_after_preview(self):
        approval = notice("approval", 1, "approved by Example")
        auto_merge = notice("auto-merge", 2, "set to auto-merge by Example")
        self.merged_mr_mail(approval, auto_merge)
        preview = self.run_cli("collect", "--classify-merged")
        self.assertEqual(preview["classification"]["t"]["decisions"], ["read", "read"])
        self.assertEqual(preview["coverage"]["eligible"], 2)
        self.assertFalse(any(call[0] == "messages modify" for call in self.calls()))
        preview["threads"]["t"]["decisions"] = ["read", "read"]
        self.plan.write_text(json.dumps(preview))
        self.update(messages=[notice("merge", 3, "merged"), auto_merge, approval])

        result = self.run_cli(
            "apply", "--authorized", "--classify-merged", "--plan", str(self.plan)
        )
        self.assertEqual(result["read"], ["approval", "auto-merge", "merge"])
        self.assertEqual(result["coverage"]["unclassified"], 0)

    def test_apply_stops_at_new_actionable_message(self):
        approval = notice("approval", 1, "approved by Example")
        merge = notice("merge", 3, "merged")
        self.merged_mr_mail(approval, merge)
        self.run_cli("collect", "--classify-merged")
        self.update(
            messages=[merge, notice("request", 2, "sent back for changes"), approval]
        )

        result = self.run_cli("apply", "--authorized", "--classify-merged")
        self.assertEqual(result["read"], ["approval"])
        self.assertEqual(result["coverage"]["unclassified"], 2)
        self.assertIn("t", result["coverage"]["reasons"])

    def test_merged_mr_with_obsolete_duo_status(self):
        self.merged_mr_mail(
            notice("resolved", 1, "discussions resolved"),
            notice("auto-merge", 2, "set to auto-merge by Example"),
            notice("merged", 3, "merged"),
        )
        body = (
            "@pedropombeiro `GitLabDuo` approved this merge request after 2 fix runs. "
            "The merge request is ready for the final review. "
            "[The pipeline](https://gitlab.com/example/project/-/pipelines/42) still runs. "
            "If it fails, a note here tells you whether Duo Developer starts a fix run for the failed jobs."
        )
        note = {
            "id": 23,
            "system": False,
            "resolvable": False,
            "created_at": "2026-12-18T18:00:00Z",
            "author": {"username": "duo-developer-gitlab-org"},
            "body": body,
        }
        for changed_note in (
            {**note, "body": body + " Please check the deployment."},
            {**note, "author": {"username": "example"}},
            {**note, "created_at": "2026-12-18T19:00:00Z"},
            {**note, "resolvable": True, "resolved": False},
        ):
            with self.subTest(changed_note=changed_note):
                self.update(discussions=[{"notes": [changed_note]}])
                preview = self.run_cli("collect", "--classify-merged")
                self.assertEqual(preview["coverage"]["eligible"], 0)
                if (
                    changed_note["created_at"] == note["created_at"]
                    and not changed_note["resolvable"]
                ):
                    self.assertIn(
                        f"{MR_URL}#note_23", preview["classification"]["t"]["reason"]
                    )

        self.update(discussions=[{"notes": [note]}])
        result = self.run_cli("apply", "--authorized", "--classify-merged")
        self.assertEqual(result["read"], ["resolved", "auto-merge", "merged"])

    def test_apply_preserves_notices_if_discussion_evidence_is_incomplete(self):
        self.merged_mr_mail(notice("merge", 1, "merged"))
        self.update(discussions_unavailable=True)
        result = self.run_cli("apply", "--authorized", "--classify-merged")
        self.assertEqual(result["read"], [])
        self.assertEqual(result["coverage"]["unclassified"], 1)
        self.assertIn("unavailable", result["coverage"]["reasons"]["t"])

    def test_apply_preserves_notices_if_gitlab_has_post_merge_feedback(self):
        self.merged_mr_mail(notice("merge", 1, "merged"))
        self.update(
            discussions=[
                {
                    "notes": [
                        {
                            "system": False,
                            "resolvable": False,
                            "created_at": "2026-12-18T18:25:00Z",
                        }
                    ]
                }
            ]
        )
        result = self.run_cli("apply", "--authorized", "--classify-merged")
        self.assertEqual(result["read"], [])
        self.assertIn("follow-up feedback", result["coverage"]["reasons"]["t"])

    def test_batch_verification_reports_partial_results(self):
        self.make_plan(["read"] * 11 + ["keep"])
        self.update(leave_unread="4")
        result = self.run_cli("apply", "--authorized", "--plan", str(self.plan))
        self.assertEqual(set(result["read"]), {str(i) for i in range(11)} - {"4"})
        self.assertEqual(set(result["unconfirmed"]), {"4"})
        batch = [
            body
            for command, _, body in self.calls()
            if command == "messages batchModify"
        ]
        self.assertEqual(
            batch, [{"ids": [str(i) for i in range(11)], "removeLabelIds": ["UNREAD"]}]
        )

    def test_individual_failure_stops_thread(self):
        self.make_plan(["read"] * 3 + ["keep"] * 9)
        self.update(fail_on="1")
        result = self.run_cli("apply", "--authorized", "--plan", str(self.plan))
        self.assertEqual(result["read"], ["0"])
        self.assertEqual(set(result["unconfirmed"]), {"1"})
        self.assertEqual(result["skipped"]["t"]["ids"], ["2"])
        self.assertEqual(
            [
                params["id"]
                for command, params, _ in self.calls()
                if command == "messages modify"
            ],
            ["0", "1"],
        )

    def test_trash_runs_separately_after_verified_batch(self):
        self.make_plan(["read"] * 11 + ["trash"])
        result = self.run_cli("apply", "--authorized", "--plan", str(self.plan))
        self.assertEqual(len(result["read"]), 11)
        self.assertEqual(result["trash"], ["11"])
        self.assertEqual(result["unconfirmed"], {})

    def test_rate_limits_retry_reads_but_not_writes(self):
        gmail = Gmail(self.directory, 4500)
        limited = subprocess.CompletedProcess([], 1, "", "Quota exceeded")
        success = subprocess.CompletedProcess([], 0, "{}", "")
        with (
            patch("gmail_triage.subprocess.run", side_effect=[limited, success]) as run,
            patch("gmail_triage.time.sleep"),
        ):
            gmail.request("getProfile", 1)
            self.assertEqual(run.call_count, 2)
        with patch("gmail_triage.subprocess.run", return_value=limited) as run:
            with self.assertRaisesRegex(GmailError, "rate limit"):
                gmail.request("messages batchModify", 50, write=True)
            self.assertEqual(run.call_count, 1)


if __name__ == "__main__":
    unittest.main()

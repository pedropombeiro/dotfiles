import unittest
from copy import deepcopy

from mr_triage import capture_approval, classify, collect, prior_diff, rank, render


def sample(iid=1, count=40):
    url = f"https://gitlab.com/example/project/-/merge_requests/{iid}"
    diffs = [
        {
            "old_path": f"data{i}.json",
            "new_path": f"data{i}.json",
            "a_mode": "100644",
            "b_mode": "100644",
            "new_file": False,
            "deleted_file": False,
            "renamed_file": False,
            "diff": "@@ -1 +1 @@\n-{}\n\\ No newline at end of file\n+{}\n",
        }
        for i in range(count)
    ]
    return {
        "url": url,
        "project_id": 7,
        "iid": iid,
        "reviewer_state": "unreviewed",
        "waiting_since": "2026-01-01T10:00:00Z",
        "request_check_sha": "head",
        "reviewers": [{"user": {"id": 1}, "state": "unreviewed"}],
        "mr": {
            "state": "opened",
            "sha": "head",
            "project_id": 7,
            "iid": iid,
            "web_url": url,
            "diff_refs": {"base_sha": "base", "start_sha": "start", "head_sha": "head"},
            "head_pipeline": {"sha": "head", "status": "success"},
            "labels": ["gitlab-bot::risk::low"],
            "source_project_id": 7,
            "target_branch": "main",
            "draft": False,
            "blocking_discussions_resolved": True,
            "detailed_merge_status": "not_approved",
        },
        "version": {
            "id": 5,
            "state": "collected",
            "real_size": str(count),
            "diffs": diffs,
            "head_commit_sha": "head",
            "start_commit_sha": "start",
            "base_commit_sha": "base",
        },
    }


class ReviewQueueTests(unittest.TestCase):
    def setUp(self):
        self.item = sample()
        self.policy = [
            {
                "project_id": 7,
                "target_branch": "main",
                "rule": "json_final_newline",
                "paths": [f"data{i}.json" for i in range(40)],
                "url": "https://example.org/policy",
                "reason": "Permit bot approval",
            }
        ]

    def test_exact_match_needs_policy(self):
        self.assertEqual(classify(self.item, self.policy, [])["status"], "candidate")
        self.assertEqual(classify(self.item, [], [])["status"], "quick_review")

    def test_extra_edit_points_to_file(self):
        self.item["version"]["diffs"][19]["diff"] = "@@ -1 +1 @@\n-{}\n+[]\n"
        row = classify(self.item, self.policy, [])
        self.assertEqual(row["status"], "quick_review")
        self.assertIn("data19.json", row["reason"])
        self.assertTrue(row["evidence_url"].endswith("/diffs?diff_id=5"))

    def test_older_pipeline_does_not_qualify(self):
        self.item["mr"]["head_pipeline"]["sha"] = "previous"
        row = classify(self.item, self.policy, [])
        self.assertEqual(row["status"], "quick_review")
        self.assertIn("CI success is not confirmed", row["reason"])

    def test_direct_request_survives_current_approval(self):
        self.item.update(reviewer_state="approved", current_approval=True)
        self.assertIsNone(classify(self.item, self.policy, []))
        self.item["request"] = {
            "reason": "Decide whether rollback is safe",
            "url": self.item["url"] + "#note_42",
        }
        row = classify(self.item, self.policy, [])
        self.assertEqual(row["status"], "review")
        self.assertEqual(row["reason"], self.item["request"]["reason"])

    def test_confirmed_release_blocker_leads_bluf(self):
        self.item["urgency"] = {
            "reason": "Today’s release is waiting",
            "url": "https://example.org/release",
        }
        high_risk = sample(iid=2)
        high_risk["mr"]["labels"] = ["gitlab-bot::risk::high"]
        rows = rank({"items": [high_risk, self.item], "gaps": []}, self.policy)
        self.assertEqual([r["iid"] for r in rows], [1, 2])
        self.assertIn("Today’s release is waiting", render(rows, []).splitlines()[0])

    def test_missing_source_is_visible_in_bluf(self):
        gaps = ["Direct requests"]
        rows = rank({"items": [self.item], "gaps": gaps}, self.policy)
        self.assertIn("Coverage incomplete", render(rows, gaps).splitlines()[0])
        self.assertNotEqual(rows[0]["status"], "candidate")

    def test_assignment_and_direct_request_become_one_entry(self):
        url, mr = self.item["url"], self.item["mr"]
        endpoint = "projects/7/merge_requests/1"
        payloads = {
            "user": {"id": 1, "username": "pedropombeiro"},
            "merge_requests?scope=reviews_for_me&state=opened&per_page=100": [mr, mr],
            endpoint: mr,
            endpoint + "/reviewers": self.item["reviewers"],
            endpoint + "/versions?per_page=1": [self.item["version"]],
            endpoint + "/versions/5": self.item["version"],
        }

        def get(path, *, pages=False):
            return deepcopy(payloads[path])

        context = {
            "requests_checked": True,
            "mrs": {
                url: {
                    "project_id": 7,
                    "request": {"reason": "Check rollback", "url": url + "#note_42"},
                }
            },
        }
        rows = rank(collect(context, get), self.policy)
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["reason"], "Check rollback")
        self.assertEqual(len(rank(collect({}, get), self.policy)), 1)

    def test_reapproval_checks_prior_patch_and_separate_policy(self):
        self.item["reapproval"] = {
            "reason": "Reapprove after rebase",
            "url": self.item["url"],
        }
        current = self.item["version"]
        current["created_at"] = "2026-01-03T00:00:00Z"
        previous = deepcopy(current)
        previous.update(
            id=4, head_commit_sha="previous", created_at="2026-01-01T00:00:00Z"
        )
        note = {
            "system": True,
            "author": {"id": 1},
            "id": 9,
            "body": "approved this merge request",
            "created_at": "2026-01-02T00:00:00Z",
        }
        endpoint = "projects/7/merge_requests/1"
        approved_mr = deepcopy(self.item["mr"])
        approved_mr["sha"] = "previous"
        approved_mr["diff_refs"]["head_sha"] = "previous"
        payloads = {
            "user": {"id": 1, "username": "pedropombeiro"},
            endpoint: approved_mr,
            f"{endpoint}/versions?per_page=1": [previous],
            f"{endpoint}/versions/4": previous,
            f"{endpoint}/approvals": {
                "approved_by": [{"user": {"id": 1}, "approved_at": note["created_at"]}]
            },
            "mr/notes?per_page=100": [note],
        }

        def get(path, *, pages=False):
            return deepcopy(payloads[path])

        self.assertIsNone(prior_diff(self.item, "mr", 1, get))
        self.item["approval_receipt"] = capture_approval(7, 1, get)[self.item["url"]]
        self.item["prior_diff_id"] = prior_diff(self.item, "mr", 1, get)
        self.assertEqual(self.item["prior_diff_id"], 4)
        self.assertEqual(classify(self.item, self.policy, [])["status"], "review")
        policy = [{**self.policy[0], "rule": "unchanged_diff_reapproval"}]
        self.assertEqual(
            classify(self.item, policy, [])["approval_action"],
            "unchanged_diff_reapproval",
        )
        self.item["mr"]["labels"].append("gitlab-bot::manual-approve")
        self.assertEqual(classify(self.item, policy, [])["status"], "review")
        current["diffs"][0]["diff"] += " "
        self.assertIsNone(prior_diff(self.item, "mr", 1, get))
        current["diffs"][0]["diff"] = previous["diffs"][0]["diff"]
        note["body"] = "unapproved this merge request"
        self.assertIsNone(prior_diff(self.item, "mr", 1, get))


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Collect GitLab review evidence and render a read-only queue."""

import argparse
import hashlib
import json
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

HOST = "gitlab.com"
POLICY_VERSION = 2
WAITING = {"unreviewed", "review_started", "unapproved"}
RESPONDED = {"reviewed", "approved", "requested_changes"}
RISK_ORDER = {"high": 0, "unknown": 1, "medium": 2, "low": 3}
RISK_PREFIX = "gitlab-bot::risk::"
MR_URL = re.compile(r"https://gitlab\.com/[\w./-]+/-/merge_requests/([1-9][0-9]*)\Z")
EVIDENCE_URL = re.compile(r"https://[A-Za-z0-9.-]+(?::[0-9]+)?(?:/[^\s<>()]*)?\Z")
HUNK = re.compile(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@[^\n]*\Z")


class EvidenceError(ValueError):
    pass


def api(endpoint, *, pages=False):
    args = ["glab", "api", "--hostname", HOST, "--method", "GET", endpoint]
    if pages:
        args.extend(["--paginate", "--output", "ndjson"])
    response = subprocess.run(
        args, capture_output=True, text=True, timeout=30, check=True
    )
    if pages:
        return [
            json.loads(line) for line in response.stdout.splitlines() if line.strip()
        ]
    return json.loads(response.stdout)


def stamp(value):
    if isinstance(value, str):
        try:
            parsed = datetime.fromisoformat(value)
            if parsed.tzinfo is not None:
                return parsed.timestamp()
        except ValueError:
            pass
    return float("inf")


def collect_one(listed, user_id, context, get):
    project, iid = listed["project_id"], listed["iid"]
    endpoint = f"projects/{project}/merge_requests/{iid}"
    item = {"project_id": project, "iid": iid, "url": listed["web_url"], **context}
    stage = "MR details"
    try:
        mr = get(endpoint)
        if (mr["project_id"], mr["iid"], mr["web_url"]) != (project, iid, item["url"]):
            raise EvidenceError("MR identity mismatch")
        item.update(mr=mr)
        if mr["state"] != "opened":
            return item

        stage = "reviewer state"
        reviewers = get(f"{endpoint}/reviewers")
        reviewer = next((r for r in reviewers if r["user"]["id"] == user_id), None)
        state = reviewer["state"] if reviewer else None
        if state not in WAITING | RESPONDED and (
            reviewer or listed.get("listed_assignment")
        ):
            raise EvidenceError("Reviewer state unavailable")
        item.update(reviewer_state=state, reviewers=reviewers)
        # GitLab returns the assignment date, which may precede a later re-review.
        item["waiting_since"] = context.get("requested_at") or (reviewer or {}).get(
            "created_at"
        )
        versions = None
        if state == "approved" and mr.get("sha"):
            stage = "approval revision"
            approvals = get(f"{endpoint}/approvals")["approved_by"]
            # Use the current diff version date, not the initial preparation time.
            versions = get(f"{endpoint}/versions?per_page=1")
            if not versions or versions[0]["head_commit_sha"] != mr["sha"]:
                raise EvidenceError("Approval revision unavailable")
            head_time = stamp(versions[0]["created_at"])
            matching = [
                stamp(a.get("approved_at"))
                for a in approvals
                if a["user"]["id"] == user_id
            ]
            item["current_approval"] = any(
                head_time <= t < float("inf") for t in matching
            )

        if needs_diff(item):
            stage = "current diff"
            versions = versions or get(f"{endpoint}/versions?per_page=1")
            if not versions or type(versions[0]["id"]) is not int:
                raise EvidenceError("Missing diff version")
            item["version"] = get(f"{endpoint}/versions/{versions[0]['id']}")
            if not complete_diff(item):
                raise EvidenceError("Incomplete current diff")

        if evidence(item.get("reapproval")) and state in WAITING:
            stage = "prior approval and diff"
            if not any(
                a["user"]["id"] == user_id
                for a in get(f"{endpoint}/approvals")["approved_by"]
            ):
                item["prior_diff_id"] = prior_diff(item, endpoint, user_id, get)

        stage = "final review state"
        current = get(endpoint)
        fields = (
            "sha",
            "diff_refs",
            "target_branch",
            "state",
        )
        if any(current.get(field) != mr.get(field) for field in fields):
            raise EvidenceError("MR changed during collection")
        if (
            item.get("prior_diff_id")
            and get(f"{endpoint}/versions?per_page=1")[0]["id"] != item["version"]["id"]
        ):
            raise EvidenceError("Diff version changed during collection")
        current_reviewers = get(f"{endpoint}/reviewers")
        before = {r["user"]["id"]: r["state"] for r in reviewers}
        after = {r["user"]["id"]: r["state"] for r in current_reviewers}
        if before != after:
            raise EvidenceError("Reviewers changed during collection")
        item.update(mr=current, reviewers=current_reviewers)
    except (
        OSError,
        subprocess.SubprocessError,
        ValueError,
        KeyError,
        TypeError,
        AttributeError,
    ):
        item["gap"] = stage
    return item


def collect(context, get=api, *, receipts=None):
    gaps = set(context.get("gaps", []))
    if context.get("requests_checked") is not True:
        gaps.add("Direct requests")
    notes = context.get("mrs", {})
    keys = {}
    for url, note in notes.items():
        match = MR_URL.fullmatch(url)
        if (
            not match
            or type(note.get("project_id")) is not int
            or note["project_id"] < 1
        ):
            raise EvidenceError(
                "Each context item needs a GitLab.com MR URL and numeric project_id"
            )
        keys[url] = {
            "project_id": note["project_id"],
            "iid": int(match[1]),
            "web_url": url,
        }

    user_id = None
    try:
        user = get("user")
        if user.get("username") != "pedropombeiro" or type(user.get("id")) is not int:
            raise EvidenceError("Unexpected GitLab account")
        user_id = user["id"]
        assignments = get(
            "merge_requests?scope=reviews_for_me&state=opened&per_page=100", pages=True
        )
        for mr in assignments:
            if not MR_URL.fullmatch(mr["web_url"]) or any(
                type(mr.get(field)) is not int or mr[field] < 1
                for field in ("project_id", "iid")
            ):
                raise EvidenceError("Invalid assignment URL")
            keys[mr["web_url"]] = {**mr, "listed_assignment": True}
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError):
        gaps.add("Reviewer assignments")
        if user_id is None:
            return {
                "policy_version": POLICY_VERSION,
                "gaps": sorted(gaps | {"GitLab account"}),
                "items": [],
            }

    # The context supplies judgment. GitLab supplies identity, assignment, and revision data.
    allowed = {"request", "urgency", "requested_at", "request_check_sha", "reapproval"}
    with ThreadPoolExecutor(max_workers=4) as pool:
        jobs = [
            pool.submit(
                collect_one,
                keys[url],
                user_id,
                {
                    **{k: v for k, v in notes.get(url, {}).items() if k in allowed},
                    "approval_receipt": (receipts or {}).get(url),
                },
                get,
            )
            for url in sorted(keys)
        ]
    return {
        "policy_version": POLICY_VERSION,
        "gaps": sorted(gaps),
        "items": [job.result() for job in jobs],
    }


def needs_diff(item):
    state = item.get("reviewer_state")
    return (
        item.get("request")
        or item.get("reapproval")
        or item.get("urgency")
        or state in WAITING
        or (state == "approved" and not item.get("current_approval"))
    )


def complete_diff(item):
    mr, version = item.get("mr", {}), item.get("version", {})
    refs = mr.get("diff_refs") or {}
    return bool(
        complete_patch(version)
        and mr.get("sha")
        and refs.get("head_sha") == mr["sha"]
        and all(
            refs.get(f"{name}_sha") == version.get(f"{name}_commit_sha")
            and refs.get(f"{name}_sha")
            for name in ("head", "base", "start")
        )
    )


def complete_patch(version):
    diffs = version.get("diffs")
    if not isinstance(diffs, list) or not diffs or version.get("state") != "collected":
        return False
    if str(len(diffs)) != str(version.get("real_size")):
        return False
    return all(
        d.get("diff") and not d.get("too_large") and not d.get("collapsed")
        for d in diffs
    )


def patch_entries(version):
    fields = (
        "old_path",
        "new_path",
        "a_mode",
        "b_mode",
        "new_file",
        "deleted_file",
        "renamed_file",
    )
    entries = {}
    for diff in version["diffs"]:
        key = (diff.get("old_path"), diff.get("new_path"))
        if key in entries or not all(diff.get(field) is not None for field in fields):
            return None
        patch = diff["diff"]
        if not patch.startswith("@@ ") or "\nGIT binary patch\n" in patch:
            return None
        entries[key] = tuple(diff[field] for field in fields) + (patch,)
    return entries


def prior_diff(item, endpoint, user_id, get):
    receipt = item.get("approval_receipt") or {}
    current = item["version"]
    version_id = receipt.get("diff_version_id")
    when = stamp(receipt.get("approved_at"))
    if (
        receipt.get("user_id") != user_id
        or receipt.get("mr_url") != item["url"]
        or receipt.get("target_branch") != item["mr"].get("target_branch")
        or type(version_id) is not int
        or version_id == current.get("id")
        or not when < stamp(current.get("created_at")) < float("inf")
        or not receipt.get("digest")
        or receipt["digest"] != patch_digest(current)
    ):
        return None
    notes = get(f"{endpoint}/notes?per_page=100", pages=True)
    if any(
        n.get("system") is True
        and (
            "target branch" in n.get("body", "").lower()
            or (
                n.get("author", {}).get("id") == user_id
                and n.get("body")
                in {"unapproved this merge request", "requested changes"}
            )
        )
        and stamp(n.get("created_at")) >= when
        for n in notes
    ):
        return None
    return version_id


def patch_digest(version):
    entries = patch_entries(version) if complete_patch(version) else None
    if entries:
        return hashlib.sha256(json.dumps(sorted(entries.values())).encode()).hexdigest()
    return None


def capture_approval(project, iid, get=api):
    if min(project, iid) < 1:
        raise EvidenceError("Project ID and MR IID must be positive")
    user = get("user")
    if user.get("username") != "pedropombeiro" or type(user.get("id")) is not int:
        raise EvidenceError("Unexpected GitLab account")
    endpoint = f"projects/{project}/merge_requests/{iid}"
    mr = get(endpoint)
    latest = get(f"{endpoint}/versions?per_page=1")
    if not latest or type(latest[0].get("id")) is not int:
        raise EvidenceError("Missing current diff version")
    version_id = latest[0]["id"]
    version = get(f"{endpoint}/versions/{version_id}")
    approvals = get(f"{endpoint}/approvals")["approved_by"]
    approval = next((a for a in approvals if a["user"]["id"] == user["id"]), {})
    approved_at = approval.get("approved_at")
    digest = patch_digest(version)
    if (
        mr["state"] != "opened"
        or not digest
        or version.get("id") != version_id
        or not complete_diff({"mr": mr, "version": version})
        or not stamp(version.get("created_at")) < stamp(approved_at) < float("inf")
    ):
        raise EvidenceError(
            "No active approval could be matched to the complete current diff"
        )
    current = get(endpoint)
    if any(
        current.get(key) != mr.get(key)
        for key in ("state", "sha", "diff_refs", "target_branch")
    ):
        raise EvidenceError("MR changed during receipt capture")
    if get(f"{endpoint}/versions?per_page=1")[0]["id"] != version_id:
        raise EvidenceError("Diff version changed during receipt capture")
    return {
        mr["web_url"]: {
            "mr_url": mr["web_url"],
            "user_id": user["id"],
            "approved_at": approved_at,
            "diff_version_id": version_id,
            "target_branch": mr["target_branch"],
            "digest": digest,
        }
    }


def json_final_newline(diff):
    """Match the entire patch for adding one missing final LF to an existing JSON file."""
    path = diff.get("new_path", "")
    if not path.endswith(".json") or path != diff.get("old_path"):
        return False
    if (diff.get("a_mode"), diff.get("b_mode")) != ("100644", "100644"):
        return False
    if any(
        diff.get(flag) is not False
        for flag in ("new_file", "deleted_file", "renamed_file")
    ):
        return False
    lines = diff["diff"].removesuffix("\n").split("\n")
    hunk = HUNK.fullmatch(lines[0])
    if not hunk or len(lines) < 4:
        return False
    old_start, old_count, new_start, new_count = hunk.groups()
    if old_start != new_start or int(old_count or 1) != len(lines) - 3:
        return False
    if int(new_count or 1) != len(lines) - 3 or any(
        not line.startswith(" ") for line in lines[1:-3]
    ):
        return False
    old, marker, new = lines[-3:]
    return (
        old.startswith("-")
        and new.startswith("+")
        and old[1:] == new[1:]
        and marker == r"\ No newline at end of file"
    )


def new_test_file(diff):
    path = diff.get("new_path", "")
    test_path = path.startswith(
        ("spec/", "ee/spec/", "test/", "tests/")
    ) and path.endswith(("_spec.rb", "_test.rb", "_test.py", ".test.js", ".spec.js"))
    return diff.get("new_file") is True and diff.get("b_mode") == "100644" and test_path


def evidence(note):
    return (
        isinstance(note, dict)
        and isinstance(note.get("reason"), str)
        and note["reason"].strip()
        and isinstance(note.get("url"), str)
        and EVIDENCE_URL.fullmatch(note["url"])
    )


def allowed_by_policy(item, policy, action):
    mr = item["mr"]
    paths = {d["new_path"] for d in item["version"]["diffs"]}
    return any(
        rule.get("project_id") == item["project_id"]
        and rule.get("target_branch") == mr.get("target_branch")
        and rule.get("rule") == action
        and paths <= set(rule.get("paths", []))
        and evidence(rule)
        for rule in policy
    )


def approval_blocker(item, policy, gaps, action="json_final_newline"):
    mr = item["mr"]
    if gaps:
        return "Review queue coverage is incomplete"
    if item.get("request_check_sha") != mr.get("sha"):
        return "Direct requests were not fully checked for this revision"
    if not allowed_by_policy(item, policy, action):
        return "No project approval policy covers these files"
    pipeline = mr.get("head_pipeline") or {}
    if pipeline.get("sha") != mr["sha"] or pipeline.get("status") != "success":
        return "CI success is not confirmed for this revision"
    if (
        mr.get("draft") is not False
        or mr.get("blocking_discussions_resolved") is not True
        or mr.get("source_project_id") != item["project_id"]
        or {"automation:prevent-risk-flow", "gitlab-bot::manual-approve"}.intersection(
            mr.get("labels", [])
        )
        or mr.get("detailed_merge_status") not in {"mergeable", "not_approved"}
        or any(
            r.get("state") not in (WAITING | RESPONDED) - {"requested_changes"}
            for r in item["reviewers"]
        )
    ):
        return "GitLab does not confirm that the MR is ready for approval"
    return None


def classify(item, policy, gaps):
    mr = item.get("mr", {})
    if mr.get("state") and mr["state"] != "opened":
        return None
    request, urgency = item.get("request"), item.get("urgency")
    if not (item.get("gap") or needs_diff(item)):
        return None
    labels = set(mr.get("labels", []))
    ratings = [
        tier for tier in ("high", "medium", "low") if RISK_PREFIX + tier in labels
    ]
    risk = ratings[0] if ratings else "unknown"
    status = "review"
    reason = {
        "high": "Review this change. The risk label is high",
        "medium": "Review this change. The risk label is medium",
    }.get(risk, "Review is still requested")
    if item.get("reviewer_state") == "approved":
        reason = "Your approval could not be confirmed for this revision"
    url = item["url"]
    reapproval = item.get("reapproval")
    action = None
    if item.get("gap"):
        status, reason = "unchecked", f"Check {item['gap']}"
    elif risk == "low":
        status, reason = (
            "quick_review",
            "GitLab labeled this low risk. No local rule covers the full diff",
        )

    if not item.get("gap") and complete_diff(item):
        diffs = item["version"]["diffs"]
        uncovered = [d["new_path"] for d in diffs if not json_final_newline(d)]
        if not uncovered:
            status, reason = (
                "quick_review",
                f"Only adds a final newline in {len(diffs)} JSON files",
            )
            blocker = approval_blocker(item, policy, gaps)
            if risk in {"high", "medium"}:
                status = "review"
                reason += f". The risk label is {risk}"
            elif blocker:
                reason += f". {blocker}"
            elif not request and not urgency:
                status = "candidate"
                action = "json_final_newline"
                reason += ". CI passed on this revision and project policy permits bot approval"
        elif all(new_test_file(d) for d in diffs) and risk not in {"high", "medium"}:
            status, reason = (
                "quick_review",
                "Only adds test files. Check for effects on shared test setup",
            )
        elif len(uncovered) < len(diffs):
            reason = f"Check {uncovered[0]}. The newline rule does not cover {len(uncovered)} of {len(diffs)} files"
            url += f"/diffs?diff_id={item['version']['id']}"

        if evidence(reapproval) and not request:
            status, reason, url = (
                "review",
                "Check the reapproval request. The prior approval and current full diff could not be matched",
                reapproval["url"],
            )
            action = None
            if item.get("prior_diff_id"):
                blocker = approval_blocker(
                    item, policy, gaps, "unchanged_diff_reapproval"
                )
                if blocker:
                    reason = f"The full diff matches your prior approval. {blocker}"
                elif not urgency:
                    status, action = "candidate", "unchanged_diff_reapproval"
                    reason = "Restore your approval. The full diff matches the version you approved"

    if evidence(request):
        reason, url = request["reason"], request["url"]
        if status != "unchecked":
            status = "review"
    if evidence(urgency):
        reason = (
            urgency["reason"] + ". " + reason if urgency["reason"] != reason else reason
        )
        if not evidence(request):
            url = urgency["url"]
        if status != "unchecked":
            status = "review"

    return {
        "project_id": item["project_id"],
        "iid": item["iid"],
        "mr_url": item["url"],
        "evidence_url": url,
        "reason": reason,
        "status": status,
        "approval_action": action if status == "candidate" else None,
        "prior_diff_id": item.get("prior_diff_id"),
        "risk": risk,
        "revision": mr.get("sha"),
        "diff_version_id": item.get("version", {}).get("id"),
        "urgent": bool(evidence(urgency)),
        "waiting_since": item.get("waiting_since"),
        "coverage_gap": item.get("gap"),
    }


def rank(snapshot, policy):
    gaps = snapshot["gaps"]
    rows = [
        row
        for item in snapshot["items"]
        if (row := classify(item, policy, gaps)) is not None
    ]
    rows.sort(
        key=lambda r: (
            not r["urgent"],
            RISK_ORDER[r["risk"]],
            stamp(r["waiting_since"]),
            r["mr_url"],
        )
    )
    return rows


def markdown_text(value):
    return re.sub(r"([\\`*_{}\[\]<>])", r"\\\1", " ".join(value.split()))


def reference(row):
    project = row["mr_url"].split("/-/", 1)[0].removeprefix(f"https://{HOST}/")
    return f"[{markdown_text(project)}!{row['iid']}](<{row['evidence_url']}>)"


def render(rows, gaps):
    reviews = [r for r in rows if r["status"] != "candidate"]
    candidates = [r for r in rows if r["status"] == "candidate"]
    start = f"**MR reviews needing you: {len(reviews)}. Approval candidates: {len(candidates)}.**"
    if reviews:
        start += f" Start with {reference(reviews[0])}: {markdown_text(reviews[0]['reason']).rstrip('.')}."
    unchecked = sum(bool(r["coverage_gap"]) for r in rows)
    if gaps or unchecked:
        missing = [*gaps, *([f"{unchecked} MR checks"] if unchecked else [])]
        start += f" **Coverage incomplete:** {', '.join(map(markdown_text, missing))}."
    elif not reviews:
        start = "**No MR review action needed.** " + start
    sections = [start]
    for title, entries in (
        ("MRs needing you", reviews),
        ("Approval candidates", candidates),
    ):
        if entries:
            sections.append(
                f"**{title}**\n\n"
                + "\n".join(
                    f"{index}. {reference(row)}: {markdown_text(row['reason']).rstrip('.')}."
                    for index, row in enumerate(entries, 1)
                )
            )
    return "\n\n".join(sections)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--context", type=argparse.FileType(), help="JSON with inbox review evidence"
    )
    parser.add_argument(
        "--policy",
        type=argparse.FileType(),
        help="Trusted local JSON rules for project approval",
    )
    parser.add_argument(
        "--snapshot",
        type=argparse.FileType(),
        help="Replay existing evidence without calling GitLab",
    )
    parser.add_argument(
        "--approval-receipts",
        type=argparse.FileType(),
        help="Trusted local approval receipts",
    )
    parser.add_argument(
        "--capture-approval", nargs=2, type=int, metavar=("PROJECT_ID", "MR_IID")
    )
    parser.add_argument(
        "--format", choices=("markdown", "json", "snapshot"), default="markdown"
    )
    args = parser.parse_args()
    if args.context and args.snapshot:
        parser.error("Use either --context or --snapshot")
    try:
        if args.capture_approval:
            print(json.dumps(capture_approval(*args.capture_approval)))
            return 0
        context = json.load(args.context) if args.context else {}
        receipts = json.load(args.approval_receipts) if args.approval_receipts else {}
        snapshot = (
            json.load(args.snapshot)
            if args.snapshot
            else collect(context, receipts=receipts)
        )
        if snapshot["policy_version"] != POLICY_VERSION:
            raise EvidenceError("Snapshot policy version does not match this script")
        policy = json.load(args.policy) if args.policy else []
        if args.format == "snapshot":
            print(json.dumps(snapshot))
        else:
            rows = rank(snapshot, policy)
            print(
                render(rows, snapshot["gaps"])
                if args.format == "markdown"
                else json.dumps(
                    {
                        "policy_version": POLICY_VERSION,
                        "gaps": snapshot["gaps"],
                        "rows": rows,
                        "bluf": render(rows, snapshot["gaps"]).split("\n\n", 1)[0],
                    }
                )
            )
    except (
        ValueError,
        TypeError,
        KeyError,
        OSError,
        subprocess.SubprocessError,
    ) as error:
        print(f"MR review coverage incomplete: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Collect Gmail evidence and apply explicit triage plans through gws."""

import argparse
import base64
import fcntl
import hashlib
import json
import os
import random
import re
import subprocess
import sys
import tempfile
import time
from collections import defaultdict
from contextlib import contextmanager
from pathlib import Path

from mr_triage import api as gitlab_api
from mr_triage import stamp

SKILL = Path(__file__).resolve().parents[1]
WORK_ACCOUNT = "ppombeiro@gitlab.com"
WORK_GITLAB_USER = "pedropombeiro"
TTL = 3600
KEEP = "keep"
READ = "read"
TRASH = "trash"


class GmailError(ValueError):
    pass


class ScopeError(GmailError):
    pass


def load(path):
    return json.loads(path.read_text())


def save(path, data):
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as stream:
        temp = Path(stream.name)
        try:
            json.dump(data, stream)
            stream.flush()
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)


@contextmanager
def locked_cache():
    base = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    directory = base / "work-inbox-triage"
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if directory.is_symlink() or directory.stat().st_uid != os.getuid():
        raise GmailError("Gmail cache directory must belong to the current user.")
    if directory.stat().st_mode & 0o077:
        raise GmailError("Gmail cache directory must have mode 0700.")
    fd = os.open(directory / "lock", os.O_CREAT | os.O_WRONLY | os.O_NOFOLLOW, 0o600)
    with os.fdopen(fd, "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield directory


class Gmail:
    def __init__(self, directory, budget):
        self.ledger = directory / "quota.json"
        self.budget = budget

    def charge(self, cost):
        while True:
            now = time.time()
            try:
                recent = [entry for entry in load(self.ledger) if entry[0] > now - 60]
            except FileNotFoundError:
                recent = []
            if sum(units for _, units in recent) + cost <= self.budget:
                save(self.ledger, recent + [[now, cost]])
                return
            time.sleep(max(0.05, min(stamp for stamp, _ in recent) + 60 - now))

    def request(self, command, cost, params=None, body=None, *, write=False):
        args = [
            "gws",
            "gmail",
            "users",
            *command.split(),
            "--params",
            json.dumps({"userId": "me", **(params or {})}),
        ]
        if body is not None:
            args += ["--json", json.dumps(body)]
        for retry in range(4):
            self.charge(cost)
            try:
                result = subprocess.run(
                    args,
                    stdin=subprocess.DEVNULL,
                    capture_output=True,
                    text=True,
                    timeout=60,
                )
            except subprocess.TimeoutExpired as exc:
                raise GmailError(f"{command}: request timed out") from exc
            if result.returncode == 0:
                payload = json.loads(result.stdout or "{}")
                if isinstance(payload, dict) and "error" not in payload:
                    return payload
            diagnostic = result.stderr + "\n" + result.stdout
            if re.search(
                r"ACCESS_TOKEN_SCOPE_INSUFFICIENT|insufficient.*(?:scope|permission)",
                diagnostic,
                re.I,
            ):
                raise ScopeError(
                    f"{command}: Gmail authorization scope is insufficient"
                )
            limited = re.search(
                r"\b429\b|rate.?limit|quota exceeded|RESOURCE_EXHAUSTED",
                diagnostic,
                re.I,
            )
            if write or not limited or retry == 3:
                reason = "rate limit" if limited else "request failed"
                raise GmailError(f"{command}: {reason}")
            delay = re.search(r"retry-after\s*:\s*(\d+)", diagnostic, re.I)
            time.sleep(int(delay[1]) if delay else 2**retry + random.random())

    def pages(self, command, cost, params):
        tokens = set()
        while True:
            page = self.request(command, cost, params)
            yield page
            token = page.get("nextPageToken")
            if not token:
                return
            if token in tokens:
                raise GmailError(f"{command}: repeated page token")
            tokens.add(token)
            params = {**params, "pageToken": token}

    def profile(self):
        profile = self.request("getProfile", 1)
        if profile.get("emailAddress", "").lower() != WORK_ACCOUNT:
            raise GmailError(f"Expected the Gmail account {WORK_ACCOUNT}.")
        if (
            not isinstance(profile.get("historyId"), str)
            or not profile["historyId"].isdigit()
        ):
            raise GmailError("Gmail profile did not return a valid history ID.")
        return profile

    def unread(self, scope="", *, verify=False):
        query = f"is:unread ({scope})" if scope else "is:unread"
        params = {
            "q": query,
            "maxResults": 500,
            "includeSpamTrash": verify or bool(scope),
            "labelIds": ["UNREAD"],
        }
        threads = defaultdict(set)
        for page in self.pages("messages list", 5, params):
            if "messages" not in page and page.get("resultSizeEstimate") != 0:
                raise GmailError("Gmail returned an incomplete message list.")
            for message in page.get("messages", []):
                threads[message["threadId"]].add(message["id"])
        return threads

    def thread(self, thread_id, fmt):
        cost = 120 if fmt == "full" else 40
        thread = self.request("threads get", cost, {"id": thread_id, "format": fmt})
        if thread.get("id") != thread_id or not thread.get("messages"):
            raise GmailError("Gmail returned no messages for the requested thread.")
        return thread

    def changed_threads(self, history_id):
        changed = set()
        for page in self.pages(
            "history list", 2, {"startHistoryId": history_id, "maxResults": 500}
        ):
            if (
                not isinstance(page.get("historyId"), str)
                or not page["historyId"].isdigit()
            ):
                raise GmailError("Gmail returned incomplete history.")
            for record in page.get("history", []):
                events = [
                    entry
                    for key in (
                        "messagesAdded",
                        "messagesDeleted",
                        "labelsAdded",
                        "labelsRemoved",
                    )
                    for entry in record.get(key, [])
                ]
                if not events:
                    raise GmailError(
                        "Gmail history did not identify the changed thread."
                    )
                for entry in events:
                    if not entry.get("message", {}).get("threadId"):
                        raise GmailError(
                            "Gmail history did not identify the changed thread."
                        )
                    changed.add(entry["message"]["threadId"])
        return changed


def version():
    digest = hashlib.sha256()
    for path in (
        SKILL / "SKILL.md",
        SKILL / "references/gmail-quota.md",
        Path(__file__),
        Path(__file__).with_name("mr_triage.py"),
    ):
        digest.update(path.read_bytes())
    return digest.hexdigest()


def snapshot(thread, in_scope):
    unread = []
    messages = sorted(thread["messages"], key=lambda m: int(m.get("internalDate", "0")))
    for message in messages:
        labels = set(message.get("labelIds", []))
        if "UNREAD" in labels:
            unread.append({"id": message["id"], "labels": sorted(labels)})
    if not in_scope <= {message["id"] for message in unread}:
        raise GmailError("Unread list and thread disagree. Collect this thread again.")
    return {"unread": unread, "inScope": sorted(in_scope)}


def plan_header(profile, scope):
    return {
        "account": profile["emailAddress"],
        "scope": scope,
        "version": version(),
        "historyId": profile["historyId"],
        "created": time.time(),
    }


def write_eligible(item, in_scope):
    return item["id"] in in_scope and "TRASH" not in item["labels"]


def write_options(entry):
    options = {}
    prefix = True
    for item in entry["unread"]:
        eligible = write_eligible(item, entry["inScope"])
        prefix = prefix and eligible
        options[item["id"]] = ([READ] if prefix else []) + ([TRASH] if eligible else [])
    return options


def validate(plan, header):
    if (
        any(plan[key] != header[key] for key in ("account", "scope", "version"))
        or not 0 <= time.time() - plan["created"] < TTL
        or not isinstance(plan["historyId"], str)
        or not plan["historyId"].isdigit()
    ):
        raise GmailError(
            "Gmail plan is expired or does not match the account, scope, or rules."
        )
    seen = set()
    for entry in plan["threads"].values():
        ids = [item["id"] for item in entry["unread"]]
        decisions = entry["decisions"]
        if (
            len(ids) != len(set(ids))
            or seen.intersection(ids)
            or len(ids) != len(decisions)
        ):
            raise GmailError(
                "Gmail plan must classify each unread message exactly once."
            )
        seen.update(ids)
        prefix = True
        for item, action in zip(entry["unread"], decisions):
            if action == READ and not prefix:
                raise GmailError(
                    "Mark-as-read IDs must form the start of the unread thread."
                )
            if action != KEEP and not write_eligible(item, entry["inScope"]):
                raise GmailError(
                    "Gmail plan includes a write outside its eligible scope."
                )
            if action not in (KEEP, READ, TRASH):
                raise GmailError("Unknown Gmail plan action.")
            prefix &= action == READ


def collect(gmail, cache, header, *, classify=False):
    unread = gmail.unread(header["scope"])
    reused = {}
    if not classify:
        try:
            old = load(cache)
            validate(old, header)
            changed = gmail.changed_threads(old["historyId"])
            reused = {
                tid: entry
                for tid, entry in old["threads"].items()
                if tid not in changed and unread.get(tid) == set(entry["inScope"])
            }
        except ScopeError:
            raise
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            pass
    threads, errors = {}, {}
    for tid, ids in unread.items():
        if tid in reused:
            threads[tid] = {**reused[tid], "writeOptions": write_options(reused[tid])}
            continue
        try:
            thread = gmail.thread(tid, "metadata")
            state = snapshot(thread, ids)
            metadata = {message["id"]: message for message in thread["messages"]}
            threads[tid] = {
                **state,
                "writeOptions": write_options(state),
                "metadata": [metadata[item["id"]] for item in state["unread"]],
            }
        except ScopeError:
            raise
        except (ValueError, KeyError, TypeError) as exc:
            errors[tid] = str(exc)
    result = {**header, "threads": threads, "reused": sorted(reused), "errors": errors}
    if classify:
        result["listed"] = {tid: sorted(ids) for tid, ids in unread.items()}
        result["classification"] = classify_merged_mail(gmail, threads)
        result["coverage"] = coverage(unread, {}, result["classification"], errors)
    return result


def mr_identity(message):
    headers = defaultdict(list)
    for header in message.get("payload", {}).get("headers", []):
        headers[header["name"].lower()].append(header["value"])
    fields = (
        "x-gitlab-project-id",
        "x-gitlab-mergerequest-iid",
        "x-gitlab-mergerequest-id",
        "x-gitlab-project-path",
    )
    if any(len(headers[key]) != 1 for key in fields):
        return None
    project, iid, mr_id, path = (headers[key][0] for key in fields)
    if not all(re.fullmatch(r"[1-9][0-9]*", value) for value in (project, iid, mr_id)):
        return None
    if not re.fullmatch(r"[\w.-]+(?:/[\w.-]+)+", path):
        return None
    if headers["auto-submitted"] != ["auto-generated"]:
        return None
    if headers["sender"] != ["gitlab@mg.gitlab.com"]:
        return None
    return (
        int(project),
        int(iid),
        int(mr_id),
        f"https://gitlab.com/{path}/-/merge_requests/{iid}",
    )


def obsolete_duo_status(note, mr_url):
    if note["author"]["username"] != "duo-developer-gitlab-org":
        return False
    project_url = mr_url.split("/-/merge_requests/", 1)[0]
    return (
        re.fullmatch(
            rf"@{WORK_GITLAB_USER} `GitLabDuo` approved this merge request "
            r"(?:without a fix run|after [1-9][0-9]* fix runs?)\. "
            r"The merge request is ready for the final review\. "
            rf"\[The pipeline\]\({re.escape(project_url)}/-/pipelines/[1-9][0-9]*\) still runs\. "
            r"If it fails, a note here tells you whether Duo Developer starts a fix run for the failed jobs\.",
            note["body"].strip(),
        )
        is not None
    )


def merged_mr_blocker(identity, get):
    project, iid, _, url = identity
    endpoint = f"projects/{project}/merge_requests/{iid}"
    try:
        mr = get(endpoint)
        if (mr["project_id"], mr["iid"], mr["id"], mr["web_url"]) != identity:
            return "GitLab MR identity does not match."
        if mr["state"] != "merged" or mr["author"]["username"] != WORK_GITLAB_USER:
            return "Not a merged MR you authored."
        merged = stamp(mr["merged_at"])
        if merged == float("inf") or mr["blocking_discussions_resolved"] is not True:
            return "Merge or discussion status is uncertain."
        for discussion in get(f"{endpoint}/discussions?per_page=100", pages=True):
            if not discussion["notes"]:
                return "GitLab returned a discussion without notes."
            for note in discussion["notes"]:
                if note["system"] is True:
                    continue
                if note["resolvable"] and note["resolved"] is not True:
                    return "GitLab reports an unresolved discussion."
                if stamp(note["created_at"]) >= merged:
                    return "GitLab has follow-up feedback or an unknown note date."
                if (
                    not note["resolvable"]
                    and note["author"]["username"] != WORK_GITLAB_USER
                    and re.search(
                        rf"(?<![\w-])@{WORK_GITLAB_USER}(?![\w-])",
                        note["body"],
                        re.IGNORECASE,
                    )
                    and not obsolete_duo_status(note, url)
                ):
                    note_url = f"{url}#note_{note['id']}"
                    return f"A standalone mention needs review: {note_url}"
    except (
        OSError,
        subprocess.SubprocessError,
        ValueError,
        KeyError,
        TypeError,
        AttributeError,
    ):
        return "GitLab MR or discussion evidence is unavailable."
    return None


def routine_merge_notice(message, identity):
    payload = message["payload"]
    parts = [payload]
    text = []
    while parts:
        part = parts.pop()
        parts.extend(part.get("parts", []))
        if part.get("mimeType") == "text/plain" and not part.get("filename"):
            text.append(part.get("body", {}).get("data", ""))
    if len(text) != 1 or not text[0]:
        return False
    data = text[0]
    body = base64.b64decode(
        data + "=" * (-len(data) % 4), altchars=b"-_", validate=True
    )
    lines = [line.strip() for line in body.decode("utf-8").splitlines() if line.strip()]
    _, iid, _, url = identity
    if len(lines) >= 2 and re.fullmatch(
        rf"All discussions on merge request !{iid} were resolved by .+", lines[0]
    ):
        return lines[1] == url and (len(lines) == 2 or lines[2] == "--")
    if len(lines) < 4 or not re.fullmatch(
        rf"Merge request !{iid} was (?:merged|(?:approved|set to auto-merge) by .+)",
        lines[0],
    ):
        return False
    if lines[1] not in (f"Merge request URL: {url}", f"Merge request url: {url}"):
        return False
    fields = lines[2 : lines.index("--", 2)] if "--" in lines[2:] else lines[2:]
    return bool(
        re.fullmatch(
            r"(?:Project:)?Branches: .+\nAuthor: .+(?:\nAssignees?: .+)?(?:\nReviewers?: .+)?",
            "\n".join(fields),
        )
    )


def classify_merged_mail(gmail, threads, get=gitlab_api):
    checked = {}
    results = {}
    for tid, entry in threads.items():
        identity = mr_identity(entry["metadata"][0]) if entry["metadata"] else None
        if not identity:
            continue
        if identity not in checked:
            checked[identity] = merged_mr_blocker(identity, get)
        reason = checked[identity]
        if reason:
            results[tid] = {"reason": reason}
            continue
        try:
            full = gmail.thread(tid, "full")
            if snapshot(full, set(entry["inScope"])) != {
                key: entry[key] for key in ("unread", "inScope")
            }:
                raise GmailError("Unread state changed during classification.")
            messages = {message["id"]: message for message in full["messages"]}
            prefix = True
            decisions = []
            for item in entry["unread"]:
                mid = item["id"]
                prefix = (
                    prefix
                    and READ in entry["writeOptions"][mid]
                    and mr_identity(messages[mid]) == identity
                    and routine_merge_notice(messages[mid], identity)
                )
                decisions.append(READ if prefix else KEEP)
            results[tid] = {
                "decisions": decisions,
                "reason": "Stopped at a message that needs classification."
                if not prefix
                else "Routine notices for a merged MR you authored.",
            }
        except ScopeError:
            raise
        except (ValueError, KeyError, TypeError, AttributeError) as exc:
            results[tid] = {"reason": str(exc)}
    return results


def coverage(unread, manual, automatic, errors):
    counts = {"eligible": 0, "kept": 0, "unclassified": 0, "reasons": {}}
    for tid, ids in unread.items():
        explicit = tid in manual
        entry = manual.get(tid) or automatic.get(tid, {})
        decisions = entry.get("decisions", [])
        selected = decisions.count(READ) + decisions.count(TRASH)
        kept = (
            sum(
                action == KEEP and item["id"] in ids
                for item, action in zip(entry["unread"], decisions)
            )
            if explicit
            else 0
        )
        unknown = len(ids) - selected - kept
        counts["eligible"] += selected
        counts["kept"] += kept
        counts["unclassified"] += unknown
        if unknown:
            counts["reasons"][tid] = (
                errors.get(tid) or entry.get("reason") or "Needs manual classification."
            )
    return counts


def refresh_plan(gmail, cache, header, manual_plan):
    current = collect(gmail, cache, header, classify=True)
    manual = {}
    automatic = {}
    skipped = {}
    for tid, entry in current["threads"].items():
        state = {key: entry[key] for key in ("unread", "inScope")}
        previous = manual_plan["threads"].get(tid)
        if previous and all(previous[key] == value for key, value in state.items()):
            manual[tid] = previous
            continue
        result = current["classification"].get(tid, {})
        if result.get("decisions") and READ in result["decisions"]:
            automatic[tid] = {**state, "decisions": result["decisions"]}
    for tid in manual_plan["threads"].keys() - manual.keys():
        skipped[tid] = "Prior manual decisions no longer match the live thread."
    plan = {**header, "threads": {**automatic, **manual}}
    counts = coverage(
        current["listed"], manual, current["classification"], current["errors"]
    )
    return plan, counts, skipped


def write_one(gmail, tid, mid, action):
    is_read = action == READ
    command = "messages modify" if is_read else "messages trash"
    body = {"removeLabelIds": ["UNREAD"]} if is_read else None
    result = gmail.request(command, 5 if is_read else 20, {"id": mid}, body, write=True)
    labels = result.get("labelIds", [])
    expected = "UNREAD" not in labels if is_read else "TRASH" in labels
    if result.get("id") != mid or result.get("threadId") != tid or not expected:
        raise GmailError(f"{command}: result did not confirm the change")


def apply(gmail, plan):
    report = {"read": [], "trash": [], "skipped": {}, "unconfirmed": {}}
    scope = gmail.unread(plan["scope"])
    pending = []
    action_count = sum(
        entry["decisions"].count(READ) for entry in plan["threads"].values()
    )

    def recheck(tid, entry):
        try:
            current = snapshot(gmail.thread(tid, "minimal"), scope.get(tid, set()))
            if any(current[key] != entry[key] for key in current):
                raise GmailError("Unread state or scope changed after classification.")
        except ScopeError:
            raise
        except (ValueError, KeyError, TypeError) as exc:
            report["skipped"][tid] = str(exc)
            return False
        return True

    def flush():
        batch = [
            (tid, read, trash)
            for tid, read, trash in pending
            if recheck(tid, plan["threads"][tid])
        ]
        ids = [mid for _, read, _ in batch for mid in read]
        if not ids:
            return
        try:
            gmail.request(
                "messages batchModify",
                50,
                body={"ids": ids, "removeLabelIds": ["UNREAD"]},
                write=True,
            )
            remaining = gmail.unread(verify=True)
        except ScopeError:
            raise
        except (ValueError, KeyError, TypeError) as exc:
            report["unconfirmed"].update(dict.fromkeys(ids, str(exc)))
            return
        remaining_ids = set().union(*remaining.values())
        for tid, read, trash in batch:
            for mid in read:
                if mid in remaining_ids:
                    report["unconfirmed"][mid] = "Message is still unread."
                else:
                    report["read"].append(mid)
            if (
                trash
                and not set(read).intersection(report["unconfirmed"])
                and recheck_after_read(tid, read)
            ):
                apply_thread(gmail, tid, [], trash, report)

    def recheck_after_read(tid, read):
        entry = plan["threads"][tid]
        completed = set(read)
        scope[tid] -= completed
        return recheck(
            tid,
            {
                "unread": [
                    item for item in entry["unread"] if item["id"] not in completed
                ],
                "inScope": sorted(set(entry["inScope"]) - completed),
            },
        )

    try:
        for tid, entry in plan["threads"].items():
            read = [
                item["id"]
                for item, action in zip(entry["unread"], entry["decisions"])
                if action == READ
            ]
            trash = [
                item["id"]
                for item, action in zip(entry["unread"], entry["decisions"])
                if action == TRASH
            ]
            if not read and not trash:
                continue
            if (
                len(pending) >= 30
                or sum(len(ids) for _, ids, _ in pending) + len(read) > 1000
            ):
                flush()
                pending.clear()
            if read and action_count > 10 and len(read) <= 1000:
                pending.append((tid, read, trash))
            elif recheck(tid, entry):
                apply_thread(gmail, tid, read, trash, report)
        flush()
    except ScopeError as exc:
        report["error"] = str(exc)
    return report


def apply_thread(gmail, tid, read, trash, report):
    for action, ids in ((READ, read), (TRASH, trash)):
        for index, mid in enumerate(ids):
            try:
                write_one(gmail, tid, mid, action)
            except ScopeError:
                raise
            except (ValueError, KeyError, TypeError) as exc:
                report["unconfirmed"][mid] = str(exc)
                remaining = ids[index + 1 :] + (trash if action == READ else [])
                if remaining:
                    report["skipped"][tid] = {
                        "ids": remaining,
                        "reason": "An earlier write failed.",
                    }
                return
            report[action].append(mid)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--budget", type=int, default=4500)
    modes = parser.add_subparsers(dest="mode", required=True)
    reader = modes.add_parser("collect")
    reader.add_argument(
        "--scope",
        default="",
        help="Optional Gmail search expression, without is:unread",
    )
    selection = reader.add_mutually_exclusive_group()
    selection.add_argument("--thread", help="Get one full thread")
    selection.add_argument("--message", help="Get one full message")
    selection.add_argument(
        "--classify-merged", action="store_true", help="Classify routine merged-MR mail"
    )
    selection.add_argument(
        "--save-plan", type=Path, help="Save a classified preview locally"
    )
    writer = modes.add_parser("apply")
    writer.add_argument("--scope", default="")
    writer.add_argument("--plan", type=Path)
    writer.add_argument(
        "--classify-merged",
        action="store_true",
        help="Classify routine merged-MR mail live",
    )
    writer.add_argument("--authorized", required=True, action="store_true")
    args = parser.parse_args()
    if args.mode == "apply" and not (args.plan or args.classify_merged):
        parser.error("Apply requires --plan or --classify-merged.")
    if not 120 <= args.budget <= 4500:
        parser.error("--budget must be between 120 and 4500")
    try:
        with locked_cache() as directory:
            gmail = Gmail(directory, args.budget)
            header = plan_header(gmail.profile(), args.scope)
            cache = directory / "preview.json"
            if args.mode == "apply":
                plan = load(args.plan) if args.plan else {**header, "threads": {}}
                validate(plan, header)
                if args.classify_merged:
                    plan, counts, skipped = refresh_plan(gmail, cache, header, plan)
                    validate(plan, header)
                result = apply(gmail, plan)
                if args.classify_merged:
                    result["coverage"] = counts
                    result["skipped_manual"] = skipped
                cache.unlink(missing_ok=True)
            elif args.thread:
                result = gmail.thread(args.thread, "full")
            elif args.message:
                result = gmail.request(
                    "messages get", 60, {"id": args.message, "format": "full"}
                )
            elif args.save_plan:
                plan = load(args.save_plan)
                validate(plan, header)
                saved = {key: plan[key] for key in header}
                saved["threads"] = {
                    tid: {key: entry[key] for key in ("unread", "inScope", "decisions")}
                    for tid, entry in plan["threads"].items()
                }
                save(cache, saved)
                result = {"saved": len(saved["threads"])}
            else:
                result = collect(gmail, cache, header, classify=args.classify_merged)
            print(json.dumps(result, ensure_ascii=False))
            return int(bool(result.get("error")))
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        print(f"Gmail triage: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

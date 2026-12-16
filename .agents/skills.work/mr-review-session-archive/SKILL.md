---
name: mr-review-session-archive
description: Find open OpenCode sessions to archive after GitLab merge request reviews. Use when asked which MR review tabs can be archived, whether a specific review session is ready, or why Forgekeeper did not flag an approved MR session for cleanup.
---

# MR review session archive candidates

## Scope and decision rule

Treat “open sessions” as unarchived sessions with open OpenCode Desktop tabs unless the user asks for all unarchived
history or a different client. For a named session, look up that session directly.

A GitLab MR qualifies when the authenticated user is listed as a reviewer and either the MR is merged or GitLab
currently records that user's approval. An approval by someone else, a closed MR without the user's approval, and a
user's approval without reviewer assignment do not qualify.

Report a session once if it has at least one qualifying MR. If it also tracks unfinished work, show which MRs qualify
and which reviews or other active targets remain. A partial match is not a recommendation to archive the entire
session.

## Find and verify candidates

1. Get the open tab inventory before searching session history. Keep the server identity and session ID together.
   Exclude drafts and archived sessions.
2. Use Forgekeeper's session targets, including retired targets, to find associated MR URLs. If targets are missing or
   incomplete, look for earlier tracked targets and corroborate them with the session's task or review activity. A
   passing mention is not an association. Title markers are hints: `+N` can hide targets, and a bare IID needs a
   project.
3. Resolve the authenticated GitLab username. Deduplicate by host, project, and IID. In Code Mode, discover
   `gitlab-mcp`'s `get_merge_request` and request `include: ["approvals"]`. Compare the username with `reviewers.nodes`
   and `approvedBy.nodes`; use `state` for merge status. Fetch only the metadata needed for the decision. If a lookup
   is blocked or fails, respect the access restriction and report the check as incomplete.
4. Give the session title and link, the qualifying MR links, and whether each MR merged or has the user's approval.
   Distinguish verified matches from unresolved checks. Keep the scan read-only. Archive only on explicit request,
   using a supported OpenCode action. Do not alter Forgekeeper targets to force eligibility.

## Forgekeeper cleanup flag

For sessions with tracked MRs, Forgekeeper's `/forge-cleanup` readiness requires all tracked MRs to merge. Approval
alone does not set the flag. If asked why a particular session was not flagged, check its current tracked targets and
their live states. Explain which targets still prevent Forgekeeper cleanup and separately state whether the user's
review rule is satisfied.

## Local macOS fallback

Prefer supported OpenCode tools or APIs. If they do not expose the Desktop tabs or Forgekeeper metadata, use the local
stores in read-only mode. Check the schema first; it can change between releases.

- Desktop tabs: `~/Library/Application Support/ai.opencode.desktop/drafts.sqlite`. In `state`, select `key = 'tabs'`
  and expand the JSON array in `value`. Use entries with `type = 'session'` and retain `server` and `sessionId`. The
  `sidecar` entries resolve against the local service. Report other servers as unchecked if their sessions cannot be
  resolved through a supported interface.
- Local sessions: `${XDG_DATA_HOME:-$HOME/.local/share}/opencode/opencode.db`. Match tab IDs to `session_v2.id` and
  filter on `time_archived IS NULL`. Do not use the legacy `session` table on OpenCode V2.
- Forgekeeper: in the same database's `kv` table, find the Forgekeeper plugin keys ending in `:sessions/<sessionId>`.
  Read the `targets` and `retired` arrays in `value`. If necessary, inspect per-session `status/` keys for earlier MR
  URLs as leads. The `status/cleanup-watch/<sessionId>` record can help explain the plugin's flag; it does not
  establish the user's approval.

Limit local queries to the selected sessions. If the local stores are unavailable, state the actual coverage rather
than substituting all unarchived history for the tab inventory.

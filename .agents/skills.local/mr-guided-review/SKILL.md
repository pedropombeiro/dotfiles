---
name: mr-guided-review
description: Explains a GitLab MR and reviews the code after the reviewer confirms. Use when asked to explain an MR, walk through its changes, or review it alongside the reviewer. Drafts or posts review feedback only on request.
version: 0.3.0
license: MIT
compatibility: opencode
category: Development Workflow
argument-hint: "[MR ID, URL, or blank to auto-detect from current branch]"
metadata:
  audience: developers
  workflow: gitlab
  keywords: merge request, code review, walkthrough, review companion
---

# MR Guided Review

A two-phase walkthrough for an MR. **Understand first, critique second.** The reviewer decides what feedback to send.

## Hard rules

- **Keep review and posting separate.** A request to review an MR or proceed to Phase 2 does not authorize a write.
  Use the feedback follow-up only when the reviewer asks. This skill does not approve the MR, resolve threads,
  or change its labels or status.
- **Be concise.** Lead with substance. No filler, no restating the diff line by line, no walls of text.
  The goal is to save review time, not to produce an essay.
- **Gate between phases.** Do not start the code review until the reviewer confirms. See below.

## Phase 1 — Understand the goal and purpose

Goal: build a solid mental model of *what this MR is for and why*, fast.

1. Load the MR (read-only):
   - Use the given ID or URL. If none is given, find the MR for the current branch.
   - Read its title, description, author, target branch, and linked issues.
   - Read the MR diff or compare the local source and target branches to see the scope of the change.
   - Skim the linked issue/description for the motivating problem, not just the "what".
2. Explain it back concisely:
   - **Problem** — what was broken/missing (1–2 sentences).
   - **Change** — what this MR does about it (1–2 sentences).
   - **How it works** — the mechanism, only as deep as needed to grasp it.
   - **Simple example** — a concrete before/after: a sample input→output, a user-visible scenario, or a tiny code
     walkthrough. Make the abstract tangible. This is required, not optional.
   - **Scope** — the main files/areas touched, grouped by concern (not a full file list).
3. Keep it tight. Prefer short paragraphs or a few bullets over long prose. If something is unclear from the MR
   itself, say so rather than guessing.

**Then stop and ask:** *"Ready to review the code changes thoroughly?"* Wait for the answer. Do not proceed to
Phase 2 until the reviewer says yes. If they have questions about the goal first, stay in Phase 1 and answer them.

## Phase 2 — Thorough code review

Only after the reviewer confirms.

Before reviewing, load and apply the project's `gitlab-coding-principles` skill or `.ai/code-review.md` if present.
Otherwise apply general GitLab review conventions.

Focus on **genuine issues that matter**, ranked most-serious first:

- **Correctness** — bugs, wrong logic, edge cases, nil/None handling, race conditions, off-by-one, incorrect queries.
- **Regressions & safety** — behavior changes, security holes, missing error handling, N+1s and performance cliffs,
  migration/data risks.
- **Coverage gaps** — untested branches or new behavior with no test.
- **Architecture fit** — does it follow established patterns? Does it add avoidable debt or scope creep?
  Flag unnecessary changes to other layers.

**Judge code as if it is about to be used.** Never downgrade a security or correctness finding because nothing calls
the code yet. Rate severity by what happens once the intended callers land. A gap in a security boundary is a blocker
even if no current call site triggers it.

**Do not nitpick.** Skip style, naming, formatting, and micro-optimizations unless they cause a bug or prevent
comprehension. If a minor point is worth mentioning, label it as a nit and keep it to one line.

For each real issue, give the **`file:line`**, explain why it matters, and describe the failure scenario or fix.
Check the surrounding code before reporting a finding.

Close with a short verdict: are there blockers, or is it safe to approve?

## Follow-up: draft or post feedback

1. If the reviewer asks you to draft a comment or reply, show the text in chat. Confirm the target MR and, as applicable,
   the diff line or discussion. Approval of the wording alone does not authorize a write.
2. If the reviewer explicitly asks you to post or save the approved text, create a pending comment or reply by default.
   Use a draft tool that supports the intended target. If none is available, show the text in chat and explain the
   limitation. Do not substitute a published comment.
3. Publish only on an explicit request to publish the approved text immediately or to publish a specific pending comment.
   Do not publish other pending notes. Report whether the feedback is pending or published.

## GitLab access

Use GitLab MCP tools when they support the operation. Use `glab` if MCP is unavailable, no tool supports the operation,
or the call fails. Load the `glab` skill or read it with `glab skills get glab`. State why you used the fallback.
Use the same confirmation steps for MCP and CLI writes.

Use the draft operation for pending feedback. An ordinary note or reply publishes immediately.

## Maintenance

This Work-only copy is maintained in YADM. It is based on the [upstream GitLab skill][upstream].
Keep local posting preferences when importing upstream improvements. See [LICENSE](LICENSE).

[upstream]: https://gitlab.com/gitlab-org/ai/skills/-/blob/40c34c816d3d242232308625ab29a8961c08d673/skills/mr-guided-review/SKILL.md

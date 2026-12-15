---
name: guided-review
description: Explain a pull request or merge request and review its code after the reviewer confirms. Use when asked to explain a PR or MR, walk through its changes, or review it alongside the reviewer. Draft or post review feedback only on request.
license: MIT
compatibility: opencode
metadata:
  audience: developers
  category: Development Workflow
  version: "0.4.0"
  workflow: github, gitlab
  keywords: pull request, merge request, code review, walkthrough, review companion
---

# Guided Review

A two-phase walkthrough for a pull request (PR) or merge request (MR).
**Understand first, critique second.** The reviewer decides what feedback to send.

## Hard rules

- **Keep review and posting separate.** A request to review a PR or MR or to proceed to Phase 2 does not authorize a write.
  Use the feedback follow-up only when the reviewer asks. This skill does not approve the PR or MR, resolve threads,
  or change its labels or status.
- **Be concise.** Lead with substance. Do not add filler, restate the diff line by line, or write long essays.
  Save review time.
- **Gate between phases.** Do not start the code review until the reviewer confirms.

## Phase 1: Understand the goal and purpose

Goal: build an accurate mental model of *what this PR or MR does and why*.

1. Load the PR or MR (read-only):
   - Use the given number or URL. If the reviewer omits it, find the PR or MR for the current branch.
   - Read its title, description, author, target or base branch, and linked issues.
   - Read the diff, or compare the local source and target branches to see the scope of the change.
   - Read the linked issue or description for the motivating problem, not only the change itself.
1. Explain it back concisely:
   - **Problem**: what was broken or missing (1 to 2 sentences).
   - **Change**: what this PR or MR does to fix it (1 to 2 sentences).
   - **How it works**: the mechanism, only as deep as needed to understand it.
   - **Simple example**: a concrete before-and-after case, such as sample input to output, a user-visible scenario,
     or a short code walkthrough. Make the abstract tangible. Always include this item.
   - **Scope**: the main files or areas changed, grouped by concern (not a full file list).
1. Keep it tight. Prefer short paragraphs or a few bullets over long prose. If something is not clear from the PR
   or MR itself, say so rather than guessing.

**Then stop and ask:** *"Ready to review the code changes thoroughly?"* Wait for the answer. Do not start Phase 2
until the reviewer says yes. If the reviewer has questions about the goal first, stay in Phase 1 and answer them.

## Phase 2: Thorough code review

Only after the reviewer confirms.

Before reviewing, inspect the repository for project review rules and apply them if present (for example, `AGENTS.md`,
`CLAUDE.md`, `.ai/code-review.md`, or a repo-specific review skill such as `gitlab-coding-principles`). Otherwise
apply general code review conventions for the stack.

Focus on **genuine issues that matter**, ordered from most serious to least serious:

- **Correctness**: bugs, wrong logic, edge cases, null or nil handling, race conditions, off-by-one errors, and
  incorrect queries.
- **Regressions and safety**: unintended behavior changes, security holes, missing error handling, N+1 queries and
  performance cliffs, and migration or data risks.
- **Coverage gaps**: untested branches or new behavior with no test.
- **Architecture fit**: deviations from established patterns, avoidable debt, scope creep, and unnecessary changes
  to other layers.

**Judge code as if it is about to be used.** Never downgrade a security or correctness finding because nothing calls
the code yet. Rate severity by what happens once the intended callers land. A gap in a security boundary is a blocker
even if no current call site triggers it.

**Do not nitpick.** Skip style, naming, formatting, and micro-optimizations unless they cause a bug or block
comprehension. If a minor point is worth mentioning, label it as a nit and keep it to one line.

For each real issue, give `file:line`, explain why it matters, and describe the failure scenario or fix. Inspect the
surrounding code before reporting a finding.

Close with a short verdict: list any blockers, or state whether the PR or MR is safe to approve.

## Follow-up: draft or post feedback

1. If the reviewer asks to draft a comment or reply, show the text in chat. Confirm the target PR or MR and, when
   applicable, the diff line or discussion. Approval of the wording alone does not authorize a write.
1. If the reviewer explicitly asks to post or save the approved text, create a pending (draft) comment or reply by
   default. Use a tool or API call that supports pending review feedback for the intended target. If none is
   available on the forge, show the text in chat and explain the limitation. Do not substitute a published comment.
1. Publish only on an explicit request to publish the approved text immediately or to submit a specific pending
   review or comment. Do not publish other pending notes. Report whether the feedback is pending or published.

## Forge access

Detect the forge from the PR or MR URL, or from the repository remote when the reviewer omits a URL. Use the same
confirmation steps for MCP and CLI writes.

- **GitLab**: Use GitLab MCP tools when they support the operation. Use `glab` if MCP is unavailable, no tool
  supports the operation, or the call fails. Load the `glab` skill or read it with `glab skills get glab`. State
  why you used the fallback. Use the draft operation for pending feedback, because an ordinary note or reply
  publishes immediately.
- **GitHub**: Use `gh` (or GitHub MCP tools if configured). For read-only inspection, use `gh pr view` and
  `gh pr diff`. Both `gh pr comment` and `gh pr review --comment` publish immediately. For pending feedback, create
  or add to a pending pull request review without an `event` field (for example via `gh api` or a pending-review
  MCP tool). Report the limitation if the target does not support pending comments.

## Attribution

Maintained in the YADM dotfiles repository as a global, forge-neutral skill. Adapted from the
[upstream GitLab `mr-guided-review` skill][upstream] (MIT License, see [LICENSE](LICENSE)). Keep local
pending-comment preferences when importing upstream improvements.

[upstream]: https://gitlab.com/gitlab-org/ai/skills/-/blob/40c34c816d3d242232308625ab29a8961c08d673/skills/mr-guided-review/SKILL.md

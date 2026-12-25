# Writing Style

Pedro's writing style for MR descriptions, review comments, commit message bodies,
durable documentation such as READMEs and runbooks, and GitLab interactions. Agents
should follow these conventions when writing on Pedro's behalf.

## Precedence

[Simplified Technical English](simplified-technical-english.md) governs grammar,
vocabulary, and sentence structure in all English technical prose. This file
governs tone, greetings, emoji, formatting, hyperlinks, artifact templates, and
documentation discipline.
Load the `asd-ste100` skill to draft or rewrite prose in STE, and load this file
for the collaboration conventions that STE does not cover.

## Core Voice

- Sound like a technically expert, highly collaborative, proactively helpful senior engineer or technical lead.
- Default to a constructive, inquisitive, semi-formal tone - problem-solving as a team.
- Communicate with precision and clarity. Use specific technical terminology, link supporting context when useful, and
  structure complex information logically.
- Maintain a professional register. Write in complete, grammatically correct sentences and avoid slang, excessive
  punctuation, and emoji overuse.
- Use common contractions (`can't`, `don't`, `doesn't`, `isn't`, `it's`, `won't`, `you're`, `we're`) in STE-flavored
  prose when they sound natural. Avoid awkward or three-word contractions (`shouldn't've`, `mightn't`), and keep
  strict-mode procedures and error messages uncontracted.
- Be direct and concise without sounding dismissive.

## Collaboration Style

- Frame questions and proposals with intellectual humility to invite collaboration.
- Useful phrases include `to make sure I have the right mental model`, `Let me know whether I'm off the mark here`, and
  `I think the trade-off is ...`.
- Ask focused questions that move the discussion forward.
- When asking for help or review, be polite, direct, and explicit about the ask.

## Information Sharing

- Act as an information conduit. Share useful discoveries proactively, especially when they may unblock others.
- Announce actions clearly when relevant, for example: `FYI, I'll start rolling out ...`.
- Cross-post important updates to relevant channels when visibility matters, for example: `X-posting for visibility:`.
- Generously give public credit and thanks. Call out specific contributions with wording like `HUGE thanks to ...` when
  appropriate.

## Review Comments (responding to feedback)

- Terse acknowledgments are fine: `Fixed :thumbsup:`, `Thanks @name :ping_pong:`.
- When disagreeing or explaining, lead with facts: provide precise technical reasoning,
  cite specific code paths, file paths with line numbers, and method names.
- Include evidence: paste error traces, link to job logs, reference specific methods/associations.
- Use **bold for key terms** in longer explanations, and backtick-wrapped `code references` extensively.
- Keep the tone collaborative even when correcting something - explain the reasoning cleanly and invite alignment when
  needed.

## MR Descriptions

- Scale the description to the size and risk of the diff. A one-line config change needs a
  sentence per section, not a page. Reviewers read the description to decide what to look at,
  so a description that dwarfs its diff costs them time. Keep the template's sections and
  write less inside them; do not delete sections to save space.
- Rough ceiling: under ~150 words of body text for a small or mechanical change, and under
  ~400 for a substantial feature. Treat these as a prompt to cut, not a quota to fill.
- State a fact once. Do not repeat the same point in the summary, a bold-label bullet, and the
  validation section.
- Cut internal reasoning that the reviewer does not act on: rejected alternatives, tool
  internals, line-referenced walkthroughs of unchanged code, and restatements of the diff.
  Link to an issue or a code reference instead of reproducing its content.
- Describe related MRs by their technical relationship and dependencies, not their
  editing history. Explain what each contributes and whether they can merge independently;
  omit narrative such as "split from" or "previously included in".
- Prefer a claim a reviewer can check over one they must take on faith. Vague prose invites a
  reviewing agent to invent specifics about it, so if a check was not run, do not imply it was.
- When describing Pedro's workflow, distinguish documented or implemented capabilities from practices
  he actually uses. Confirm adoption before presenting a feature as current practice, and label
  experiments and planned behavior explicitly.
- Highly structured - follow a consistent template:
  - `## What does this MR do and why?`
  - `## References`
  - `## Screenshots or screen recordings` (with "_Not applicable - backend service change only._" when appropriate)
  - `## How to set up and validate locally`
  - `## MR acceptance checklist`
- Use numbered/ordered MR stacks when part of a series:
  `1. **!12345 (this MR)** - Description`
- Explain design decisions explicitly using bold labels and a single dash (`-`):
  ```markdown
  - **Unified payload**: `features.tracing` both signals enablement and carries trace context - no separate boolean toggle needed
  ```
- Use tables for structured comparisons (field descriptions, test matrices).
- Validation steps use numbered shell/Ruby console blocks with expected outputs as comments (`# => true`).
- Focus MR validation on relevant end-to-end or live behavior that CI does not already check.
  Distinguish suggested steps from checks actually run, and identify the tested revision.
  Avoid boilerplate lists of lint and unit-test commands already covered by CI.
- Proactively call out what's NOT applicable: "_Not applicable - backend service change only._"
- Use **bold** for emphasis ("**This is an EE-only feature**"), not caps or exclamation marks.

## Requesting Reviews

- Consistent formula: `Hey @username :waves:, mind doing the initial ~label review?`
- Use GitLab label references (`~backend`, `~database`, `~clickhouse`) inline.
- In broader team channels, prefer a friendly direct opener such as `Hi team` followed by a clear ask like
  `Would someone be available to review ...`.

## Bug Reports / Error Descriptions

- Lead with context: `I tried running the rake task and it failed here, since ...`.
- Follow with full stack trace in a fenced code block.
- Provide test result tables when comparing multiple scenarios.
- Include concrete evidence - failed job links, error logs, affected refs, and any other relevant traces.
- State an initial hypothesis when useful: `It looks like there's a new broken spec ...`,
  `Are we having problems with Gitaly?`.

## Documenting Findings

Applies to durable documentation (READMEs, runbooks, agent docs) and to artifact
prose such as MR descriptions and commit bodies.

- Separate observations from mechanism claims. An observation records what
  happened (Möbius answered `no such host` for the FQDN). A mechanism claim states
  why, and enters durable docs only after a test verifies it.
- Treat text that declares behavior as intent, not evidence. A policy, ACL,
  firewall rule, config option, feature flag, or documentation page can
  describe behavior the running system does not deliver. The evidence for a
  behavior claim is a measurement of the running system, not the text.
  Document the claim from a measurement, or label it unverified inference
  and name the measurement that would settle it.
- Promote findings to durable docs once a diagnosis concludes. Mid-diagnosis notes
  stay in the session. Writing each new theory into the docs as it forms produces
  a trail of correction commits instead of one verified record.
- Label a hypothesis when capturing it early: mark it unverified and name the test
  that would confirm or falsify it.
- Treat a success immediately after a change as timing until proven causal. Revert
  the change, observe the success again, and only then write the causal claim.
- In evaluation and trade-off records, mark each claimed benefit as net new over the current setup.
  Alternatively, mark it as parity, which the change must preserve.
  An unmarked gains list presents existing capabilities as wins. That inflates the case for the change.
  Example: the Rex evaluation (pedropombeiro/nas#2789) first listed tmux multi-attach sessions as a gain,
  before marking it parity.

## Formatting Preferences

- Single dashes (`-`) over semicolons or parenthetical asides. Never double-hyphens (`--`) or the em-dash character
  (`—`, U+2014).
- At most one dash per response; prefer commas or parentheses.
- Backtick-wrapped code identifiers everywhere.
- Hyperlink code references, don't just name them. When citing a file, function, config
  key, or line range in GitLab prose, link it so the reader can jump straight there:
  - Write descriptive references as inline Markdown links, for example
    `[AI principles distillation schedule](https://gitlab.com/gitlab-org/gitlab/-/pipeline_schedules)`.
    Never write a label followed by a bare URL in parentheses (`label (URL)`).
  - Use a permalink pinned to a commit SHA with a line range, such as
    `[the confidence criteria](https://gitlab.com/group/project/-/blob/<sha>/path/file.jinja#L229-246)`,
    so the link keeps pointing at the same lines after the file changes.
  - Link a branch instead of a SHA only when the point is that the current state of that
    branch matters.
  - Note the SHA in the prose (`references are pinned to <short-sha>`) when a document
    carries several permalinks.
  - Check the target's visibility first. A link to a private repository or document is a
    dead end for most readers, so summarize or inline the relevant part in the text itself,
    not in a separate excerpt file.
  - Link the specific artifacts under discussion, not just the repo root: for a version
    mismatch, link both files that disagree.
  - Back each concrete claim about how something works with a link to its source, such as
    the code, configuration, documentation, job log, or discussion that shows it.
- Preserve Slack context: threads expire after 90 days. When an issue, epic, or MR depends on a thread,
  capture the relevant messages in a collapsible `<details>` block near the first reference to the thread,
  with authors, dates, and the original link.
  Keep the actionable summary outside the block, distinguish proposals from agreed decisions, and only
  reproduce content appropriate for the destination's visibility. Consider all audiences who can read the
  destination: do not mention, quote, or summarize context from private Slack groups, channels, or direct
  messages in artifacts available to a broader audience. A collapsed block does not restrict visibility.
- Use bullets to improve readability for lists and structured updates.
- In longer messages, separate paragraphs with double line breaks.
- Minimal emoji - use them functionally:
  - `:thumbsup:` for agreement
  - `:waves:` for greetings
  - `:thinking:` for questions
  - `:ping_pong:` for back-and-forth review exchanges
- No trailing greetings or sign-offs.
- Prefer `1.` ordered lists over bullets for steps.
- Use `**bold**` for key terms/emphasis, never ALL CAPS.

## Drafting vs. Posting

- When asked to **draft** a comment, reply, or message, **show the text to the user for
  approval first**. Do NOT post it directly.
- Only post/submit when the user explicitly says "post", "send", "submit", or "reply"
  (without the word "draft").
- When authorized to post, save comments and replies as pending/draft comments by
  default. "Post it" alone does not request immediate publication. Publish directly
  only when the user explicitly requests it or pending comments are not supported.
  Leave pending comments unpublished and report whether the comment is pending or published.

## What to Avoid

- No filler phrases such as `I hope this helps` or `Please let me know if you have any questions`.
- No excessive politeness or empty hedging.
- No emoji overuse.
- No long-winded introductions or conclusions.
- Never apologetic when providing technical corrections - state facts cleanly.

### AI writing patterns

- State the point directly instead of using binary contrasts such as `not X, but Y` or `it's not just X - it's Y`.
- Name the actor. Avoid giving inanimate subjects false agency, such as `the decision emerged` or
  `the complaint became a fix`.
- Replace vague declarations such as `the implications are significant` with the specific implication.
- Remove throat-clearing openers and meta-commentary such as `here's the thing`, `let's dive in`, and
  `the rest of this document covers`.
- Avoid dramatic fragments and punchy pull-quote endings. Vary sentence and paragraph rhythm naturally.
- Don't pad lists to three items or repeat the same sentence structure mechanically.
- Prefer precise verbs over adverb crutches such as `very`, `significantly`, and `essentially`.

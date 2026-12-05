# Simplified Technical English (ASD-STE100)

Pedro's agents write all English technical prose in Simplified Technical English
(STE), Issue 9. This file holds the Pedro-specific configuration. The vendored
`asd-ste100` skill holds the rule reference and the rewrite workflow, so this file
does not give the 53 rules again.

## Scope

Apply STE to each English output the agent writes: chat replies, commit message
bodies, MR descriptions, review comments, issue replies, and documentation.

Do not apply STE to:

- Code, identifiers, command syntax, and file paths.
- Quoted text that must stay verbatim: labels, log excerpts, UI strings, and GitLab
  template headings such as `What does this MR do and why?` (rule 1.5, category 10).
- Technical names: tool names, labels, and command names.

## Precedence

- STE governs grammar, vocabulary, and sentence structure.
- [Writing Style](writing-style.md) governs tone, greetings, emoji, layout,
  dash punctuation, hyperlinks, and artifact templates.
- The dash rule in [Writing Style](writing-style.md) (at most one single `-` per
  response, no em dashes or double hyphens) overrides STE's allowance for em
  dashes.
- Terse acknowledgments (`Fixed :thumbsup:`) stay as-is.

## Modes

Map the vendored skill's two modes to artifacts:

- **Strict**: procedures, error messages, tool descriptions, commit message bodies,
  and inter-agent text. Apply all rules, with the hard sentence length caps and
  no contractions.
- **STE-flavored**: MR descriptions, READMEs, changelogs, and explanatory prose.
  Apply the structural rules. Treat the lexical rules as advisory. Use common
  contractions (`can't`, `don't`, `won't`, `it's`, `you're`) when they sound
  natural.

Chat replies follow STE-flavored mode, but chat replies that explain a procedure
follow strict mode.

## Vocabulary

The `ste` linter checks words against the OpenSTE wordset. This is an
approximation of the official dictionary, because ASD holds the copyright. You can
request the official dictionary from [asd-ste100.org](https://www.asd-ste100.org/)
at no cost.

Approved technical terms by default:

- Software technical nouns (STE category 19, computer science and ICT):
  `commit`, `branch`, `cache`, `token`, `endpoint`, `container`, `pipeline`,
  `linter`, `webhook`, and other terms of the field.
- Software technical verbs (STE category 2): `install`, `debug`, `download`,
  `boot`, `deploy`, `lint`, and other terms of the field.
- Project terms: each project can approve more terms. A term has at most three
  words and no slang.

Standard substitutions for agent prose:

| Not approved | Approved |
| ------------ | -------- |
| commence, initiate | start |
| utilize | use |
| ensure, verify | make sure |
| prior to | before |
| in order to | to |
| demonstrate | show |
| numerous | many |
| facilitate | help |
| obtain | get |
| perform | do |
| sufficient | enough |
| erroneous | not correct |
| terminate | stop |
| leverage | use |

## Linters

The two linters examine the same text. Run `ste` when it exists. Use the Python
linter when `ste` is not installed yet.

- `ste` (Go binary from [stuffbucket/vale](https://github.com/stuffbucket/vale)
  releases, installed by mise as `ste`): checks the structural rules and
  the vocabulary. Run `ste lint --audit <files>`. In audit mode the linter always
  exits 0, so the result list does not block a workflow. `~/.config/vale-ste/config.yml`
  disables `STE.Contractions` so STE-flavored prose can use contractions without
  error noise. Check strict-mode text for uncontracted forms manually.
- Python linter (ships with the vendored skill):
  `python3 ~/.agents/skills/asd-ste100/scripts/ste-lint.py <files>`. It checks the
  structural rules only. It exits 1 when hard violations are more than
  `--baseline` (default 0).

The two linters are approximations. They do not prove compliance. A human must
check the rules about approved meanings and parts of speech. Run the linter on a
draft, fix the results with judgment, and then apply the skill's review step.

Keep a result that names a technical name or quoted example. The linter cannot
know that the text quotes a term on purpose. `ste` can also join Markdown table
rows without periods into one long sentence.

## Install and update

`[tools."github:stuffbucket/vale"]` in `~/.config/mise/conf.d/global.toml`
installs `ste` with `rename_exe = "ste"` so it doesn't collide with
`errata-ai/vale`. Standard `mise install` and `mise upgrade` manage downloads,
checksums, and updates. The binary is static (Go), so the old glibc on the NAS
is not a problem.

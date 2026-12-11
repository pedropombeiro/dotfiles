# Tool Usage

Tool discovery and recovery from failed file operations.

## Scope searches to tracked files

For code or config in tracked git files, use `git ls-files` and `git grep`
first, even when a dedicated search tool is one call away. This overrides the
harness default of preferring dedicated tools over shell commands: ripgrep
walks untracked and ignored-boundary paths that `git grep` cannot reach, and
repo trees often contain large application-data or dependency directories that
a recursive search walks needlessly. The local example is the Container repo's
`data/` directories, which hold service application data that recursive
searches should never walk. A direct read of a known file beats any search.

The same applies to the yadm-managed dotfiles worktree: use `yadm ls-files`,
`yadm grep`, and `yadm list`, since plain `git ls-files` in `$HOME` fails
without yadm's `GIT_DIR` setup, and the home directory holds large untracked
trees that only track-aware search avoids.

Never search the whole filesystem, such as `find /`: it is slow on hosts with
large storage trees, and it is almost never the right first move. When unsure
whether the target files are tracked, start with `git ls-files` and `git grep`
anyway; they are fast, and an empty result still narrows the search. Only fall
back to untracked-aware tools after that result comes up empty or the files are
known to be untracked. When a `find`-style walk is the right tool, prefer `fd`
(mise-managed, respects `.gitignore` by default) over `find`, and scope it to a
known directory.

## MCP tool discovery

- In Code Mode, use `search({ namespace })` or `search("<keyword>")` inside `execute`
  to find MCP tool signatures on demand instead of guessing tool names or parameters.
- Skip `search()` when a tool's signature is already documented in loaded instructions
  or skills, or already invoked in the current session.

## Web search

OpenCode's built-in `websearch` tool uses the provider set by `websearch.provider`.
With `"random"`, selection can pick the hosted search provider in the OpenCode
Console. That backend returns HTTP 402 when the workspace balance is too low or a
spending limit blocks the search. `opencode.json##template` pins
`"provider": "exa"`, which uses the `/connect` Exa credential. When a search
returns HTTP 402, check the Billing page at `console.opencode.ai` before you blame
provider API keys.

On non-Work machines (`Personal` and `NAS`), `opencode.json##template` also
configures Exa's keyless hosted MCP server under the `websearch` namespace (not
`exa`). Run `search({ namespace: "websearch" })` inside `execute` to inspect
`web_search_exa`, `web_fetch_exa`, and `web_search_advanced_exa`. Work machines
omit this MCP server, so use the built-in `websearch` tool there.

## Shell approval prompts

When using GitLab Duo models, batch independent checks into one turn. Use parallel
tool calls when possible, and separate checks only when a later check needs an
earlier result.

Shell commands that aren't pre-approved, such as multi-line scripts and heredocs,
each trigger a separate security prompt. Combine related steps, for example
build, upload, and commit, into one command chained with `&&`, rather than
running them as consecutive commands. Prefer the file tools for reads and edits,
since they don't prompt.

## Shell tool runs zsh

The OpenCode shell tool runs commands in `zsh`, not `bash`. Two differences break
common Bash patterns silently or abort chained commands:

- **No word splitting on unquoted variables.** `zsh` disables `SH_WORD_SPLIT` by
  default, so `set -- $r` puts the full value of `$r` into `$1` and leaves `$2`
  empty. Downstream commands then receive a malformed argument (such as a space
  inside an API path) and return misleading errors such as HTTP 404. Split words
  explicitly with `${=r}`, use parameter expansion (`repo="${r% *}"; num="${r#* }"`),
  or store items in a `zsh` array.
- **Read-only `status` parameter.** `zsh` reserves `status` as a read-only alias
  for `$?`. Running `status=$?` aborts the command with
  `read-only variable: status`, which stops the remaining steps in a chained
  command. Save exit codes in `rc=$?`, or use `$?` directly.

Run Bash-specific scripts explicitly with `bash script.sh` instead of relying on
the shell tool's default shell.

## PinchTab browser

PinchTab requires Google Chrome. The NAS has no local browser, so don't offer local
browser automation or an interactive sign-in there. Confirm that a browser is
available in the execution environment before proposing browser-based work. On the
NAS, prefer a supported API or ask the user to complete the UI step on their device.
Installing or configuring a browser requires separate approval. Don't substitute
another browser for Chrome.

## Truncated file-tool arguments

If a large file operation fails with a JSON parse error and visibly incomplete
arguments, inspect the file before retrying. Split the operation at section
boundaries using the available file-editing tool, then verify the complete result.
Keep harness-specific workarounds here rather than copying them into project docs.

## Formatter rewrites on edit

OpenCode's edit and write tools run the configured formatter on save. In the GitLab
repository, RuboCop autocorrect rewrites lines that `.rubocop_todo` exempts, so a
one-line factory edit can reformat unrelated code. `Developer/gitlab.com/opencode.jsonc##class.Work`
and `$GDK_ROOT/gitlab/opencode.jsonc` disable the `rubocop` and `standardrb`
formatters on save. In isolated checkouts without those configs, check
`git diff --stat` after editing Ruby files; if unrelated lines changed, restore the
file and apply the edit from the shell with an exact-match Ruby `sub!` that aborts
when nothing matches.

## Preserve non-ASCII characters

Use the available file-editing tool for replacements rather than `sed -i`.
Inspect the diff for unrelated changes. If glyphs render ambiguously, compare the
affected bytes with `hexdump -C` against the pre-edit content. Restore damaged
characters from that content rather than retyping lookalike glyphs.

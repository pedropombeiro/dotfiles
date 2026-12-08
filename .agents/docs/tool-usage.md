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

## MCP server names

- When a server name is unknown, discover it with
  `tools["lazy-mcp"].list_servers({ filter })` rather than guessing from the product
  name.
- When discovering an undocumented server's commands in Code Mode, chain
  `list_commands({ server })` and `describe_commands({ server, command_names })` in
  one `execute` call by filtering the returned command names before describing them.
- A `describe_commands` batch containing an invalid name can fail to return schemas
  for valid names too. Rediscover the command names before retrying.

## Web search

OpenCode's built-in websearch runs through the provider that `websearch.provider`
selects. With `"random"`, selection can pick the hosted search provider in the
OpenCode Console. That backend answers HTTP 402 when the workspace balance is too
low or a spending limit blocks the search. The `opencode.json` template pins
`"provider": "exa"`. This provider works through the `/connect` Exa credential
(verified 2026-12-08, see agent-friction#112). When a search returns 402, check
the Billing page at console.opencode.ai before you blame provider API keys.

In Code Mode, use the lazy-mcp server named `websearch` as an alternative (Exa
hosted MCP, keyless free tier):

```js
await tools["lazy-mcp"].invoke_command({
  server: "websearch",
  command_name: "web_search_exa",
  parameters: { query, objective, numResults },
});
```

Its server name is not `exa`. Discover it with
`tools["lazy-mcp"].list_servers({ filter: "exa" })`.

## Shell approval prompts

When using GitLab Duo models, batch independent checks into one turn. Use parallel
tool calls when possible, and separate checks only when a later check needs an
earlier result.

Shell commands that aren't pre-approved, such as multi-line scripts and heredocs,
each trigger a separate security prompt. Combine related steps, for example
build, upload, and commit, into one command chained with `&&`, rather than
running them as consecutive commands. Prefer the file tools for reads and edits,
since they don't prompt.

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

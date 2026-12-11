# Tool Usage

Search scoping to tracked files and recovery from file-tool failures.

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

## Truncated file-tool arguments

If a large file operation fails with a JSON parse error and visibly incomplete
arguments, inspect the file before retrying. Split the operation at section
boundaries using the available file-editing tool, then check the complete result.
Keep harness-specific workarounds here rather than copying them into project docs.

## Preserve non-ASCII characters

Use the available file-editing tool for replacements rather than `sed -i`.
Inspect the diff for unrelated changes. If glyphs render ambiguously, compare the
affected bytes with `hexdump -C` against the pre-edit content. Restore damaged
characters from that content rather than retyping lookalike glyphs.

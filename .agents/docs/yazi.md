# Yazi Configuration

YADM tracks Yazi configuration in `~/.config/yazi/`.

## Package URL resolution (`ya pkg`)

`ya pkg` reads `use` entries from `~/.config/yazi/package.toml` in two formats:

| `use` format | Cloned GitHub repository | Deployed directory |
| --- | --- | --- |
| `owner/repo` | `https://github.com/owner/repo.yazi.git` | `<repo>.yazi` |
| `owner/repo:child` | `https://github.com/owner/repo.git` | `<child>.yazi` |

When `use` has no `:child` suffix, `ya pkg` appends `.yazi` to the repository
name before it clones the repository. For example,
`shafayetejaman/relative-motions` resolves to
`shafayetejaman/relative-motions.yazi`. A bare `gh api repos/owner/repo` request
without `.yazi` returns HTTP 404 when the repository exists.

When `use` has a `:child` suffix, `ya pkg` keeps the repository name unchanged
and deploys the `<child>.yazi` subdirectory. For example, `yazi-rs/plugins:git`
clones `yazi-rs/plugins`.

## Auditing package sources

To audit pinned upstreams in `package.toml`:

1. Probe `gh api repos/<owner>/<repo>.yazi` for entries without `:child`.
2. Probe `gh api repos/<owner>/<repo>` for entries with `:child`.
3. Or read the `origin` remote directly from `ya pkg`'s local clone cache. Do
   not rebuild URLs from `package.toml`.

`ya pkg` caches Git clones in `${XDG_CACHE_HOME:-~/.cache}/yazi/packages/<hash>/`.
Older Yazi releases used `${XDG_STATE_HOME:-~/.local/state}/yazi/packages/<hash>/`,
so old clone directories can remain on disk.

List the cached remotes with:

```zsh
for dir in "${XDG_CACHE_HOME:-$HOME/.cache}"/yazi/packages/*(/N); do
  git --git-dir="$dir/.git" remote get-url origin
done
```

## Updating and health checks

- `ya pkg` rewrites `~/.config/yazi/package.toml` on `add`, `delete`, `install`,
  and `upgrade`, which strips comments. Keep notes about packages in this file
  or in `~/.config/yazi/init.lua`, not in `package.toml`.
- `~/.config/yadm/scripts/updates.d/160-yazi.zsh` clears untracked payloads in
  `plugins/` and `flavors/`, preserves tracked local plugins, runs
  `ya pkg upgrade`, and reapplies the theme with `dotfiles-theme apply`.
- `~/.config/yadm/scripts/checks.d/090-yazi-packages.zsh` checks that each entry
  in `package.toml` has a matching directory in `plugins/` or `flavors/`.

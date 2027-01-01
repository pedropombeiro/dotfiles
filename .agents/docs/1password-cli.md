# 1Password CLI

Rules for `op item create` that prevent the two traps in this command. The
`--template` flag reads a file path, and the `category` in a template JSON
must be an API slug. Verified with op 2.44.0 on 2027-01-01. See
[agent-friction#360](https://github.com/pedropombeiro/agent-friction/issues/360).

## Create an item with a JSON template

`op item create --template` reads a file path. Inline JSON fails with
`failed to open template file specified by --template: open {...}: ...` and exit
code 9. The error does not show the file-path requirement.

Recipe:

1. Get the template shape with the display name:
   `op item template get "API Credential" > item.json`.
1. Edit the fields. Keep `category` as the API slug, for example
   `API_CREDENTIAL`.
1. Create the item: `op item create --vault "$VAULT" --template item.json`.
1. Delete the template file when done.

`op item template get` rejects the slug with `"API_CREDENTIAL" isn't an
available template type`.

## Category naming rules

| Context | Display name `API Credential` | Slug `API_CREDENTIAL` |
| --- | --- | --- |
| `category` in template JSON | Fails: `is an unknown item type` | Works |
| `--category` flag | Works, normalizes to the slug | Works |
| `op item template get` | Works | Fails |

`op item template list` shows the display names and UUIDs.

## Sensitive values

Assignment statements (`field=value`) land in the shell history and stay
visible to other processes. Put sensitive values in the template JSON instead:

- Write the JSON to a temp file from `mktemp`, run `chmod 600` on it, and
  delete it with an EXIT trap.
- Pass the path with `--template`.

## Stdin alternative

Pipe the template to skip the temp file:

```sh
op item template get "API Credential" | op item create --vault personal -
```

The `-` argument reads the item JSON from stdin. You can't combine a pipe and
the `--template` flag in one command.

## Known CLI inconsistencies

The rules differ between commands. The CLI is closed source and the 1Password
organization on GitHub has no public issue tracker for it:

- The `--category` flag accepts display names, but the template JSON requires
  the slug.
- The file-open error for inline JSON does not show the file-path requirement.
- `op item template get` rejects the slug that the template JSON itself
  prints.

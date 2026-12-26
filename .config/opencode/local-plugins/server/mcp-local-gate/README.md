# mcp-local-gate

Restricts gated MCP servers to local models. Permission rules have no model
dimension, so a `permission.hook("evaluate")` reads the session model for each
gated call and denies it unless the model is on the local allowlist.

The gate covers the whole delegation chain: a gated call runs only when the
session **and every parent session** (the `parentID` chain) run local models.
A cloud session therefore cannot pull gated data through a local subagent.
The gate fails closed: an unreadable session or model denies the call.

Gated actions:

- `<server>_<tool>` for each gated server, including calls nested in Code
  Mode, which enforce their own permission rules.
- `opencode_list_mcp_resources` when the resource is a gated server.
- `opencode_read_mcp_resource` when the resource starts with `<server>:`.

The allowlist is per model, not per provider. `lumen/local-priority` is
hybrid (local first, cloud fallback), so it is not allowed.

## Options

Configured in `opencode.json##template`:

| Option | Default | Meaning |
| :--- | :--- | :--- |
| `servers` | personal and NAS servers | Gated MCP server names. Work servers are absent on purpose: `confidential-guard` manages them with the Duo lock. |
| `localModels` | `["lumen/local-only"]` | Allowed `providerID/modelID` references. |

## Limits

- Fork lineage is not walked, only the `parentID` chain. A fork inherits
  existing context but gets no new data flow from its source, so this keeps
  the check focused on delegation.
- Sessions created through the session API without a parent link are not
  gated; they have no chain to check.
- Forgekeeper owner linkage is not walked; `confidential-guard` covers those
  flows for GitLab.

## Tests

```sh
mise exec bun -- bun test
```

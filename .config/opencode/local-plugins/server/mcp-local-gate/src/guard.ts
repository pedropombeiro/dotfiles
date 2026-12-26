// Pure decision logic for mcp-local-gate; the plugin wiring lives in index.ts.

export interface ModelRef {
  readonly providerID: string
  readonly id: string
}

// What a session reports for its model; fields may be missing.
export type SessionModel = {
  readonly providerID?: string
  readonly id?: string
}

// MCP servers that hold personal or infrastructure data. Calls to these
// servers stay on local models. Work machines manage their own servers with
// confidential-guard, so those names are intentionally absent here.
export const DEFAULT_SERVERS: readonly string[] = [
  "memos",
  "garmin",
  "netbird",
  "galaxus",
  "grafana",
  "home-assistant",
  "unifi",
  "qnap",
  "healthchecks",
]

// Allowed model references as `providerID/modelID`. The list is per model,
// not per provider: lumen/local-priority is hybrid (local first, cloud
// fallback), so it is not allowed here.
export const DEFAULT_LOCAL_MODELS: readonly string[] = ["lumen/local-only"]

// True only for an exact allowed reference. A missing or incomplete model
// is not local; the gate fails closed.
export function isLocalModel(
  model: SessionModel | undefined,
  localModels: readonly string[],
): boolean {
  if (!model?.providerID || !model.id) return false
  return localModels.includes(`${model.providerID}/${model.id}`)
}

// The chain lists the session model first, then each parent session's model.
// True only when every entry is local; an unreadable session contributes
// `undefined`, which is never local.
export function chainIsLocal(
  models: readonly (SessionModel | undefined)[],
  localModels: readonly string[],
): boolean {
  return models.every((model) => isLocalModel(model, localModels))
}

// First model in the chain that is not local, for the denial message.
export function firstNonLocalModel(
  models: readonly (SessionModel | undefined)[],
  localModels: readonly string[],
): SessionModel | undefined {
  return models.find((model) => !isLocalModel(model, localModels))
}

// Returns the gated server name this permission check targets, or undefined.
// - `<server>_<tool>`: a direct MCP tool call, including calls nested in
//   Code Mode, which enforce their own permission rules.
// - `opencode_list_mcp_resources`: the resource is the server name.
// - `opencode_read_mcp_resource`: the resource is `<server>:<uri>`.
export function gatedServer(
  action: string,
  resources: readonly string[],
  servers: readonly string[],
): string | undefined {
  for (const server of servers) {
    if (action.startsWith(`${server}_`)) return server
  }
  if (action === "opencode_list_mcp_resources") {
    const resource = resources[0]
    if (resource !== undefined && servers.includes(resource)) return resource
  }
  if (action === "opencode_read_mcp_resource") {
    const resource = resources[0] ?? ""
    const separator = resource.indexOf(":")
    if (separator < 0) return undefined
    const server = resource.slice(0, separator)
    if (servers.includes(server)) return server
  }
  return undefined
}

// Denial reason shown with the permission result. The offending model may be
// the session's own or an ancestor's; both read the same way.
export function denyMessage(
  server: string,
  model: SessionModel | undefined,
  localModels: readonly string[],
): string {
  const nonLocal =
    model?.providerID && model.id
      ? `${model.providerID}/${model.id}`
      : "unknown"
  return `mcp-local-gate: "${server}" is only available when the session and its parent sessions run local models. Non-local model: ${nonLocal}. Allowed: ${localModels.join(", ")}. Run on an allowed model and retry.`
}

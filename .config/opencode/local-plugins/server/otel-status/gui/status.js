// Pure status helpers for the Desktop GUI part. Mirrors src/status.ts without
// importing files outside gui/ so OpenCode Desktop loads the folder directly.

const STALE_INTERVALS = 3;

const MISSING_HOST_WARNING =
  "The OpenCode service has no host.name in OPENCODE_RESOURCE_ATTRIBUTES, so its telemetry has no host. " +
  "Run `opencode service restart` from a new shell.";

function indicatorState(status, now) {
  if (!status) return "unknown";
  if (status.state !== "reachable" && status.state !== "unreachable") {
    return status.state;
  }
  if (status.checkedAt === undefined) return "unknown";
  return now - status.checkedAt > status.intervalMs * STALE_INTERVALS
    ? "unknown"
    : status.state;
}

function hostWarning(status) {
  if (!status || status.state === "disabled" || status.hostName) {
    return undefined;
  }
  return MISSING_HOST_WARNING;
}

function describeAge(ms) {
  const seconds = Math.max(0, Math.round(ms / 1000));
  if (seconds < 60) return `${seconds}s ago`;
  const minutes = Math.round(seconds / 60);
  if (minutes < 60) return `${minutes}m ago`;
  return `${Math.round(minutes / 60)}h ago`;
}

function describeStatus(status, now) {
  const state = indicatorState(status, now);
  if (!status) {
    return "Status unavailable. Is the otel-status server plugin loaded?";
  }
  if (state === "disabled") return "No OTEL endpoint is configured.";

  const grpc = status.protocol === "grpc";
  const lines = [
    `Endpoint: ${status.endpoint} (${status.protocol})`,
    `Status: ${state}`,
  ];
  if (status.checkedAt !== undefined) {
    lines.push(`Last check: ${describeAge(now - status.checkedAt)}`);
  }
  if (status.state === "reachable" && status.latencyMs !== undefined) {
    lines.push(`${grpc ? "Connect" : "Response"} time: ${status.latencyMs}ms`);
  }
  if (status.state === "unreachable" && status.error) {
    lines.push(`Error: ${status.error}`);
  }
  const warning = hostWarning(status);
  lines.push(warning ? `Warning: ${warning}` : `Host: ${status.hostName}`);
  lines.push(
    "",
    grpc
      ? "Checks TCP reachability only; it does not confirm that exports succeed."
      : "Sends an empty OTLP metrics request; it does not confirm that real exports succeed.",
  );
  return lines.join("\n");
}

function describeCheck(status) {
  if (status.state === "reachable") {
    return `Reachable (${status.latencyMs ?? "?"}ms)`;
  }
  if (status.state === "unreachable") {
    return `Unreachable: ${status.error ?? "unknown error"}`;
  }
  if (status.state === "disabled") return "No OTEL endpoint is configured";
  return "Check in progress";
}

function titlebarLabel(state, warning) {
  if (state === "unreachable") return "OTEL !";
  if (state === "reachable") return warning ? "OTEL !" : "OTEL";
  if (state === "checking") return "OTEL…";
  return "OTEL ?";
}

module.exports = {
  MISSING_HOST_WARNING,
  describeCheck,
  describeStatus,
  hostWarning,
  indicatorState,
  titlebarLabel,
};

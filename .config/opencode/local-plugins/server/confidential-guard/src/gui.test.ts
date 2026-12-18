import { describe, expect, test } from "bun:test";
import type { StatusFinding } from "./findings.ts";
// @ts-expect-error CommonJS desktop plugin module without .d.ts
import { setup } from "../gui/setup.js";

interface RpcCall {
  rpcId: string;
  method: string;
  input: Record<string, unknown>;
  options: Record<string, unknown> | undefined;
}

interface CommandSpec {
  id: string;
  title: string;
  description?: string;
  slash?: { name: string };
  requiresSession?: boolean;
  run: () => Promise<void>;
}

interface AlertCall {
  title: string;
  body?: string;
}

interface SelectCall {
  title: string;
  options: Array<{ label: string; description?: string; value: string }>;
}

interface ConfirmCall {
  title: string;
  body?: string;
  confirmLabel?: string;
  cancelLabel?: string;
}

function makeFinding(overrides: Partial<StatusFinding> = {}): StatusFinding {
  return {
    id: "f-1",
    source: "prompt",
    reason: "GitLab issue #123 is confidential",
    markedAt: 1700000000000,
    inherited: false,
    dismissed: false,
    canDismiss: true,
    canRecheck: true,
    ...overrides,
  };
}

function createHarness(
  opts: {
    session?: { id: string; directory?: string; serverId?: string } | null;
    rpcHandler?: (call: RpcCall) => Promise<{
      ok: boolean;
      status: number;
      json?: unknown;
      text?: string;
      error?: string;
    }>;
    selectResponses?: Array<string | null>;
    confirmResponses?: boolean[];
  } = {},
) {
  const rpcCalls: RpcCall[] = [];
  const alerts: AlertCall[] = [];
  const selects: SelectCall[] = [];
  const confirms: ConfirmCall[] = [];
  const toasts: Array<{ title: string; description?: string }> = [];
  let command: CommandSpec | undefined;

  const selectQueue = [...(opts.selectResponses ?? [])];
  const confirmQueue = [...(opts.confirmResponses ?? [])];
  const routedSession =
    opts.session === undefined
      ? { id: "ses_1", directory: "/tmp/repo", serverId: "local" }
      : opts.session;

  const ctx = {
    GetService(name: string) {
      switch (name) {
        case "Sessions":
          return { Routed: () => routedSession };
        case "Server":
          return {
            RpcAsync: async (
              rpcId: string,
              method: string,
              input: Record<string, unknown>,
              options?: Record<string, unknown>,
            ) => {
              const call: RpcCall = { rpcId, method, input, options };
              rpcCalls.push(call);
              if (opts.rpcHandler) return opts.rpcHandler(call);
              return {
                ok: true,
                status: 200,
                json: { output: { findings: [] } },
              };
            },
          };
        case "Dialog":
          return {
            AlertAsync: async (spec: AlertCall) => {
              alerts.push(spec);
            },
            SelectAsync: async (spec: SelectCall) => {
              selects.push(spec);
              return selectQueue.length > 0 ? selectQueue.shift()! : null;
            },
            ConfirmAsync: async (spec: ConfirmCall) => {
              confirms.push(spec);
              return confirmQueue.length > 0 ? confirmQueue.shift()! : false;
            },
          };
        case "Toast":
          return {
            Info: (title: string, description?: string) => {
              toasts.push({ title, description });
            },
          };
        default:
          throw new Error(`Unexpected service ${name}`);
      }
    },
    AddCommand(spec: CommandSpec) {
      command = spec;
    },
  };

  setup(ctx);
  if (!command) throw new Error("Command was not registered");

  return { command, rpcCalls, alerts, selects, confirms, toasts };
}

describe("confidential-guard desktop GUI", () => {
  test("registers /confidential-status slash command requiring a session", () => {
    const { command } = createHarness();
    expect(command.id).toBe("status");
    expect(command.title).toBe("Confidentiality status");
    expect(command.slash).toEqual({ name: "confidential-status" });
    expect(command.requiresSession).toBe(true);
  });

  test("shows a toast when no session is routed", async () => {
    const { command, toasts, rpcCalls } = createHarness({ session: null });
    await command.run();
    expect(toasts).toEqual([
      { title: "Open a session first.", description: undefined },
    ]);
    expect(rpcCalls).toHaveLength(0);
  });

  test("shows an alert when no findings are recorded and passes session directory/server", async () => {
    const { command, alerts, rpcCalls } = createHarness();
    await command.run();
    expect(rpcCalls).toEqual([
      {
        rpcId: "confidential-guard",
        method: "status",
        input: { sessionID: "ses_1" },
        options: { directory: "/tmp/repo", server: "local" },
      },
    ]);
    expect(alerts).toEqual([
      {
        title: "Confidentiality status",
        body: "No recorded lock. The guard still checks the next request.",
      },
    ]);
  });

  test("rechecks a finding via RPC and displays assessment", async () => {
    const finding = makeFinding();
    const { command, alerts, rpcCalls } = createHarness({
      selectResponses: ["0", "recheck"],
      rpcHandler: async (call) => {
        if (call.method === "status") {
          return {
            ok: true,
            status: 200,
            json: { output: { findings: [finding] } },
          };
        }
        return {
          ok: true,
          status: 200,
          json: {
            output: { status: "public", reason: "No confidential flag" },
          },
        };
      },
    });

    await command.run();
    expect(rpcCalls.map((c) => c.method)).toEqual(["status", "recheck"]);
    expect(rpcCalls[1].input).toEqual({ sessionID: "ses_1", findingID: "f-1" });
    expect(alerts).toEqual([
      {
        title: "Confidentiality status",
        body: "GitLab assessment: public. No confidential flag",
      },
    ]);
  });

  test("dismisses a prompt finding only after confirmation", async () => {
    const finding = makeFinding();
    const cancelled = createHarness({
      selectResponses: ["0", "dismiss"],
      confirmResponses: [false],
      rpcHandler: async () => ({
        ok: true,
        status: 200,
        json: { output: { findings: [finding] } },
      }),
    });
    await cancelled.command.run();
    expect(cancelled.rpcCalls.map((c) => c.method)).toEqual(["status"]);

    const confirmed = createHarness({
      selectResponses: ["0", "dismiss"],
      confirmResponses: [true],
      rpcHandler: async (call) => {
        if (call.method === "status") {
          return {
            ok: true,
            status: 200,
            json: { output: { findings: [finding] } },
          };
        }
        return { ok: true, status: 200, json: { output: { findings: [] } } };
      },
    });
    await confirmed.command.run();
    expect(confirmed.confirms[0].title).toBe(
      "Mark this finding as a false positive?",
    );
    expect(confirmed.rpcCalls.map((c) => c.method)).toEqual([
      "status",
      "dismissPromptFinding",
    ]);
  });

  test("uses legacy lock wording when dismissing a legacy finding", async () => {
    const legacy = makeFinding({
      id: "legacy:ses_1",
      source: "legacy",
      canRecheck: false,
      canDismiss: true,
    });
    const { command, selects, confirms } = createHarness({
      selectResponses: ["0", "dismiss"],
      confirmResponses: [true],
      rpcHandler: async () => ({
        ok: true,
        status: 200,
        json: { output: { findings: [legacy] } },
      }),
    });

    await command.run();
    expect(selects[1].options[0].label).toBe(
      "Clear legacy lock after reviewing session",
    );
    expect(confirms[0].title).toBe("Clear this legacy lock?");
  });

  test("supports bulk dismissal of multiple prompt findings and reports partial errors", async () => {
    const findings = [makeFinding({ id: "f-1" }), makeFinding({ id: "f-2" })];
    const { command, alerts, rpcCalls } = createHarness({
      selectResponses: ["0", "dismiss-group"],
      confirmResponses: [true],
      rpcHandler: async (call) => {
        if (call.method === "status") {
          return { ok: true, status: 200, json: { output: { findings } } };
        }
        if (call.input.findingID === "f-2") {
          return {
            ok: false,
            status: 500,
            json: { message: "GitLab must verify this item is public" },
          };
        }
        return { ok: true, status: 200, json: { output: { findings: [] } } };
      },
    });

    await command.run();
    expect(rpcCalls.map((c) => c.method)).toEqual([
      "status",
      "dismissPromptFinding",
      "dismissPromptFinding",
    ]);
    expect(alerts).toEqual([
      {
        title: "Group dismissal result",
        body: "Dismissed 1 of 2 selected findings.\n\nGitLab must verify this item is public",
      },
    ]);
  });

  test("shows read-only alert when a finding has no available actions", async () => {
    const finding = makeFinding({
      source: "checkout",
      reason: "security repository",
      canDismiss: false,
      canRecheck: false,
    });
    const { command, alerts } = createHarness({
      selectResponses: ["0"],
      rpcHandler: async () => ({
        ok: true,
        status: 200,
        json: { output: { findings: [finding] } },
      }),
    });

    await command.run();
    expect(alerts).toEqual([
      {
        title: "Active confidentiality finding",
        body: "security repository\n\nThis session · checkout. This finding contributes to the lock and cannot be changed here.",
      },
    ]);
  });

  test("shows error alert when status RPC fails", async () => {
    const { command, alerts } = createHarness({
      rpcHandler: async () => ({
        ok: false,
        status: 500,
        error: "Session is not available in this location",
      }),
    });

    await command.run();
    expect(alerts).toEqual([
      {
        title: "Confidentiality status",
        body: "Session is not available in this location",
      },
    ]);
  });
});

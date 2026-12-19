import { describe, expect, test } from "bun:test";
import type { OtelStatus } from "./status.ts";
// @ts-expect-error CommonJS desktop plugin module without .d.ts
import { setup } from "../gui/setup.js";

interface TitlebarSpec {
  id: string;
  alwaysInTitlebar?: boolean;
  show: () => { label: string; title?: string; busy?: boolean } | null;
  run?: () => void;
}

interface CommandSpec {
  id: string;
  title: string;
  slash?: { name: string };
  run: () => Promise<void>;
}

function makeStatus(overrides: Partial<OtelStatus> = {}): OtelStatus {
  return {
    state: "reachable",
    intervalMs: 60_000,
    protocol: "http/protobuf",
    endpoint: "http://127.0.0.1:4318",
    hostName: "macbook",
    checkedAt: Date.now(),
    latencyMs: 12,
    ...overrides,
  };
}

function createHarness(
  opts: {
    rpcHandler?: (method: string) => Promise<{
      ok: boolean;
      status: number;
      json?: unknown;
      error?: string;
    }>;
    confirmResult?: boolean;
  } = {},
) {
  const rpcCalls: string[] = [];
  const alerts: Array<{ title: string; body?: string }> = [];
  const confirms: Array<{
    title: string;
    body?: string;
    confirmLabel?: string;
    cancelLabel?: string;
  }> = [];
  const toasts: Array<Record<string, unknown>> = [];
  let warnedValue = false;
  let eventListener:
    ((event: { type: string; data: unknown }) => void) | undefined;
  let disposeListener: (() => void) | undefined;
  let titlebar: TitlebarSpec | undefined;
  let command: CommandSpec | undefined;

  const ctx = {
    CreateSignal: () => ({ Fire: () => {} }),
    GetService(name: string) {
      switch (name) {
        case "Server":
          return {
            RpcAsync: async (_rpcId: string, method: string) => {
              rpcCalls.push(method);
              if (opts.rpcHandler) return opts.rpcHandler(method);
              return { ok: true, status: 200, json: { output: makeStatus() } };
            },
            OnEvent: () => ({
              Connect: (
                fn: (event: { type: string; data: unknown }) => void,
              ) => {
                eventListener = fn;
              },
            }),
            Connected: { Connect: () => {} },
          };
        case "Dialog":
          return {
            AlertAsync: async (spec: { title: string; body?: string }) => {
              alerts.push(spec);
            },
            ConfirmAsync: async (spec: {
              title: string;
              body?: string;
              confirmLabel?: string;
              cancelLabel?: string;
            }) => {
              confirms.push(spec);
              return opts.confirmResult ?? false;
            },
          };
        case "Toast":
          return {
            Show: (spec: Record<string, unknown>) => {
              toasts.push(spec);
            },
            Error: (title: string, description?: string) => {
              toasts.push({ title, description, variant: "error" });
            },
          };
        case "Store":
          return {
            Memory: (_name: string, initial: boolean) => {
              warnedValue = initial;
              return {
                Get: () => warnedValue,
                Set: (next: boolean) => {
                  warnedValue = next;
                },
              };
            },
          };
        default:
          throw new Error(`Unexpected service ${name}`);
      }
    },
    AddTitlebarItem: (spec: TitlebarSpec) => {
      titlebar = spec;
    },
    AddCommand: (spec: CommandSpec) => {
      command = spec;
    },
    Disposing: {
      Connect: (fn: () => void) => {
        disposeListener = fn;
      },
    },
  };

  setup(ctx);
  if (!titlebar || !command)
    throw new Error("Expected titlebar item and command");

  return {
    titlebar,
    command,
    rpcCalls,
    alerts,
    confirms,
    toasts,
    emitChanged: (data: unknown) =>
      eventListener?.({ type: "rpc.otel-status.changed", data }),
    dispose: () => disposeListener?.(),
  };
}

describe("otel-status desktop GUI", () => {
  test("registers /otel slash command and shows details dialog with Check now", async () => {
    const h = createHarness({ confirmResult: true });
    expect(h.command.slash).toEqual({ name: "otel" });

    await h.command.run();
    expect(h.rpcCalls).toEqual(["status", "check"]);
    expect(h.confirms).toHaveLength(1);
    expect(h.confirms[0].confirmLabel).toBe("Check now");
    expect(h.confirms[0].body).toContain("Endpoint: http://127.0.0.1:4318");
    expect(h.toasts[0]).toMatchObject({
      title: "OTEL collector",
      description: "Reachable (12ms)",
      variant: "success",
    });
  });

  test("shows alert when collector is disabled and hides titlebar item", async () => {
    const disabled = makeStatus({ state: "disabled" });
    const h = createHarness({
      rpcHandler: async () => ({
        ok: true,
        status: 200,
        json: { output: disabled },
      }),
    });

    await h.command.run();
    expect(h.alerts).toEqual([
      { title: "OTEL collector", body: "No OTEL endpoint is configured." },
    ]);
    expect(h.titlebar.show()).toBeNull();
  });

  test("warns once when host.name is missing and flags titlebar label", () => {
    const h = createHarness();
    const missingHost = makeStatus({ hostName: undefined });

    h.emitChanged(missingHost);
    h.emitChanged(missingHost);

    expect(h.toasts).toHaveLength(1);
    expect(h.toasts[0].variant).toBe("warning");
    expect(h.titlebar.show()).toMatchObject({ label: "OTEL !" });
  });

  test("reports check RPC failures as an error toast", async () => {
    const h = createHarness({
      confirmResult: true,
      rpcHandler: async (method) => {
        if (method === "status") {
          return { ok: true, status: 200, json: { output: makeStatus() } };
        }
        return { ok: false, status: 500, error: "collector timeout" };
      },
    });

    await h.command.run();
    expect(h.toasts).toEqual([
      {
        title: "OTEL collector",
        description: "Status check failed: collector timeout",
        variant: "error",
      },
    ]);
  });
});

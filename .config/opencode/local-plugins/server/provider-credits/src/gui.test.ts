import { describe, expect, test } from "bun:test";
import type { CreditsSnapshot } from "./credits.ts";
// @ts-expect-error CommonJS desktop plugin module without .d.ts
import { setup } from "../gui/setup.js";

interface PillSpec {
  id: string;
  show: () => {
    label: string;
    title?: string;
    icon?: string;
    tone?: string;
    rows?: Array<{
      id: string;
      label: string;
      detail?: string;
      icon?: string;
      tone?: string;
      run?: () => void;
    }>;
  } | null;
}

interface CommandSpec {
  id: string;
  title: string;
  slash?: { name: string };
  run: () => Promise<void>;
}

function makeSnapshot(now = Date.now()): CreditsSnapshot {
  return {
    intervalMs: 300_000,
    providers: {
      openrouter: {
        credits: { balanceUSD: 1.05, ceilingUSD: 6, expiring: [] },
        lastGoodAt: now,
      },
      exa: {
        credits: { balanceUSD: 412.37, expiring: [] },
        lastGoodAt: now,
      },
    },
  };
}

function createHarness(
  opts: {
    options?: Record<string, unknown>;
    activeProviderId?: string;
    rpcHandler?: (method: string) => Promise<{
      ok: boolean;
      status: number;
      json?: unknown;
      error?: string;
    }>;
  } = {},
) {
  const rpcCalls: string[] = [];
  const openedUrls: string[] = [];
  const toasts: Array<Record<string, unknown>> = [];
  let eventListener:
    ((event: { type: string; data: unknown }) => void) | undefined;
  let disposeListener: (() => void) | undefined;
  let pill: PillSpec | undefined;
  let command: CommandSpec | undefined;
  let signalFires = 0;

  const ctx = {
    options: opts.options ?? {},
    CreateSignal: () => ({
      Fire: () => {
        signalFires++;
      },
    }),
    GetService(name: string) {
      switch (name) {
        case "Server":
          return {
            RpcAsync: async (_rpcId: string, method: string) => {
              rpcCalls.push(method);
              if (opts.rpcHandler) return opts.rpcHandler(method);
              return {
                ok: true,
                status: 200,
                json: { output: makeSnapshot() },
              };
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
        case "Composer":
          return {
            Model: () =>
              opts.activeProviderId
                ? { providerId: opts.activeProviderId }
                : null,
          };
        case "System":
          return {
            OpenExternal: (url: string) => {
              openedUrls.push(url);
            },
          };
        case "Toast":
          return {
            Show: (spec: Record<string, unknown>) => {
              toasts.push(spec);
            },
          };
        default:
          throw new Error(`Unexpected service ${name}`);
      }
    },
    AddComposerPill: (spec: PillSpec) => {
      pill = spec;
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
  if (!pill || !command) throw new Error("Expected pill and command");

  return {
    pill,
    command,
    rpcCalls,
    openedUrls,
    toasts,
    emitChanged: (data: unknown) =>
      eventListener?.({
        type: "rpc.pedropombeiro.provider-credits.changed",
        data,
      }),
    dispose: () => disposeListener?.(),
    signalFires: () => signalFires,
  };
}

describe("provider-credits desktop GUI", () => {
  test("registers /credits slash command and toasts refreshed balances", async () => {
    const h = createHarness();
    expect(h.command.slash).toEqual({ name: "credits" });

    await h.command.run();
    expect(h.rpcCalls).toEqual(["refresh"]);
    expect(h.toasts).toHaveLength(1);
    expect(h.toasts[0].title).toBe("Provider credits");
    expect(h.toasts[0].description).toBe(
      "OpenRouter $1.05 of $6.00 left · Exa $412.37 left",
    );
    expect(h.toasts[0].variant).toBe("default");
  });

  test("toasts an error when /credits refresh fails", async () => {
    const h = createHarness({
      rpcHandler: async () => ({ ok: false, status: 500, error: "offline" }),
    });
    await h.command.run();
    expect(h.toasts[0]).toMatchObject({
      title: "Provider credits",
      description: "Could not refresh provider balances",
      variant: "error",
    });
  });

  test("shows only flat-billing providers on non-matching models and both on openrouter", () => {
    const hLocal = createHarness({ activeProviderId: "gitlab" });
    expect(hLocal.pill.show()).toBeNull();

    hLocal.emitChanged(makeSnapshot());
    const localView = hLocal.pill.show()!;
    expect(localView.label).toBe("Exa $412.37 left");
    expect(localView.tone).toBeUndefined();

    const hOr = createHarness({ activeProviderId: "openrouter" });
    hOr.emitChanged(makeSnapshot());
    const orView = hOr.pill.show()!;
    expect(orView.label).toBe("OpenRouter $1.05 · Exa $412.37");
    expect(orView.tone).toBe("warning");

    orView.rows?.[0].run?.();
    expect(hOr.openedUrls).toEqual(["https://openrouter.ai/credits"]);
  });

  test("ignores changed events after disposal", () => {
    const h = createHarness({ activeProviderId: "openrouter" });
    h.dispose();
    const before = h.signalFires();
    h.emitChanged(makeSnapshot());
    expect(h.signalFires()).toBe(before);
    expect(h.pill.show()).toBeNull();
  });
});

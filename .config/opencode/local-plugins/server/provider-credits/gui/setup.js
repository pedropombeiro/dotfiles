const {
  PROVIDER_IDS,
  buildPillPresentation,
  formatRefreshToast,
  providerList,
  visibleForSession,
  warnBelowFromOptions,
} = require("./views.js");

const RPC_ID = "pedropombeiro.provider-credits";
const EVENT_PREFIX = `rpc.${RPC_ID}.`;
const CLOCK_SECONDS = 60;
const TOAST_DURATION_MS = 5000;

function unwrapRpc(res) {
  if (!res || !res.ok) {
    const msg =
      (res &&
        res.json &&
        typeof res.json.message === "string" &&
        res.json.message) ||
      (res && (res.error || res.text)) ||
      "RPC request failed";
    throw new Error(msg);
  }
  return res.json?.output ?? res.json;
}

function setup(ctx) {
  const Server = ctx.GetService("Server");
  const Composer = ctx.GetService("Composer");
  const System = ctx.GetService("System");
  const Toast = ctx.GetService("Toast");
  const changed = ctx.CreateSignal();

  const options = ctx.options || {};
  const warnBelow = warnBelowFromOptions(options);
  const visibleIds = () =>
    providerList(options.sidebar, PROVIDER_IDS, PROVIDER_IDS);

  let snapshot;
  let now = Date.now();
  let disposed = false;
  let pollHandle;

  function apply(next) {
    if (!next || disposed) return;
    snapshot = next;
    now = Date.now();
    changed.Fire();
  }

  async function loadSnapshot() {
    try {
      const res = await Server.RpcAsync(RPC_ID, "snapshot", {});
      apply(unwrapRpc(res));
    } catch {
      if (!disposed) {
        now = Date.now();
        changed.Fire();
      }
    }
  }

  async function refreshNow(showToast) {
    try {
      const res = await Server.RpcAsync(RPC_ID, "refresh", {});
      const next = unwrapRpc(res);
      apply(next);
      if (showToast) {
        Toast.Show({
          title: "Provider credits",
          description: formatRefreshToast(next, visibleIds(), now),
          variant: "default",
          duration: TOAST_DURATION_MS,
        });
      }
    } catch {
      if (showToast) {
        Toast.Show({
          title: "Provider credits",
          description: "Could not refresh provider balances",
          variant: "error",
          duration: TOAST_DURATION_MS,
        });
      }
    }
  }

  function schedulePoll() {
    if (disposed || typeof task === "undefined") return;
    pollHandle = task.delay(CLOCK_SECONDS, () => {
      if (disposed) return;
      task.spawn(async () => {
        await loadSnapshot();
        schedulePoll();
      });
    });
  }

  Server.OnEvent(EVENT_PREFIX).Connect((event) => {
    if (event.type.slice(EVENT_PREFIX.length) === "changed") {
      apply(event.data);
    }
  });

  Server.Connected.Connect((up) => {
    if (up && !disposed && typeof task !== "undefined") {
      task.spawn(() => loadSnapshot());
    }
  });

  if (typeof task !== "undefined") {
    task.spawn(() => loadSnapshot());
    schedulePoll();
  }

  ctx.AddComposerPill({
    id: "credits",
    show() {
      const active = Composer.Model()?.providerId;
      const presentation = buildPillPresentation(
        snapshot,
        visibleForSession(visibleIds(), active),
        warnBelow,
        now,
      );
      if (!presentation) return null;

      const rows = [
        ...presentation.rows.map((row) => ({
          id: row.id,
          label: row.label,
          detail: row.detail,
          ...(row.opensBilling === false
            ? {}
            : {
                icon: row.unavailable ? "circle-exclamation" : "credit-card",
                ...(row.tone ? { tone: row.tone } : {}),
                run: () => System.OpenExternal(row.billingURL),
              }),
        })),
        {
          id: "refresh",
          label: "Refresh balances",
          icon: "refresh",
          run: () => {
            if (typeof task !== "undefined") {
              task.spawn(() => refreshNow(false));
            } else {
              void refreshNow(false);
            }
          },
        },
      ];

      return {
        label: presentation.label,
        title: "Provider credits",
        icon: "credit-card",
        ...(presentation.tone ? { tone: presentation.tone } : {}),
        rows,
      };
    },
  });

  ctx.AddCommand({
    id: "refresh",
    title: "Refresh provider credits",
    description:
      "Fetch current prepaid credit balances for configured providers",
    keywords: "credits balance openrouter exa billing prepaid",
    group: "Credits",
    slash: { name: "credits" },
    run: () => refreshNow(true),
  });

  ctx.Disposing.Connect(() => {
    disposed = true;
    if (pollHandle && typeof task !== "undefined") {
      task.cancel(pollHandle);
      pollHandle = undefined;
    }
  });
}

module.exports = { setup };

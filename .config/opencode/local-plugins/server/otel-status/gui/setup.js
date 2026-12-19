const {
  describeCheck,
  describeStatus,
  hostWarning,
  indicatorState,
  titlebarLabel,
} = require("./status.js");

const RPC_ID = "otel-status";
const EVENT_PREFIX = `rpc.${RPC_ID}.`;
const REFRESH_SECONDS = 30;
const WARNING_TOAST_MS = 15000;
const TITLE = "OTEL collector";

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
  const Dialog = ctx.GetService("Dialog");
  const Toast = ctx.GetService("Toast");
  const Store = ctx.GetService("Store");
  const changed = ctx.CreateSignal();
  const warned = Store.Memory("warned", false);

  let loaded = false;
  let status;
  let now = Date.now();
  let disposed = false;
  let pollHandle;

  function apply(next) {
    if (disposed) return;
    loaded = true;
    status = next;
    now = Date.now();
    changed.Fire();

    const warning = hostWarning(next);
    if (warning && !warned.Get()) {
      warned.Set(true);
      Toast.Show({
        title: TITLE,
        description: warning,
        variant: "warning",
        duration: WARNING_TOAST_MS,
      });
    }
  }

  async function refresh() {
    try {
      const res = await Server.RpcAsync(RPC_ID, "status", {});
      apply(unwrapRpc(res));
    } catch {
      apply(undefined);
    }
  }

  async function checkNow() {
    try {
      const res = await Server.RpcAsync(RPC_ID, "check", {});
      const next = unwrapRpc(res);
      apply(next);
      Toast.Show({
        title: TITLE,
        description: describeCheck(next),
        variant:
          next.state !== "reachable"
            ? "error"
            : hostWarning(next)
              ? "warning"
              : "success",
      });
    } catch (error) {
      apply(undefined);
      const message = error instanceof Error ? error.message : String(error);
      Toast.Error(TITLE, `Status check failed: ${message}`);
    }
  }

  async function showDetails() {
    await refresh();
    const canCheck = !!status && status.state !== "disabled";
    const body = describeStatus(status, now);
    if (!canCheck) {
      await Dialog.AlertAsync({ title: TITLE, body });
      return;
    }
    const runCheck = await Dialog.ConfirmAsync({
      title: TITLE,
      body,
      confirmLabel: "Check now",
      cancelLabel: "Close",
    });
    if (runCheck) {
      await checkNow();
    }
  }

  function schedulePoll() {
    if (disposed || typeof task === "undefined") return;
    pollHandle = task.delay(REFRESH_SECONDS, () => {
      if (disposed) return;
      task.spawn(async () => {
        await refresh();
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
      task.spawn(() => refresh());
    }
  });

  if (typeof task !== "undefined") {
    task.spawn(() => refresh());
    schedulePoll();
  }

  ctx.AddTitlebarItem({
    id: "indicator",
    alwaysInTitlebar: true,
    show() {
      const state = loaded ? indicatorState(status, now) : "checking";
      if (state === "disabled") return null;
      const warning = hostWarning(status);
      return {
        label: titlebarLabel(state, warning),
        title: `${TITLE}: ${state}`,
        busy: state === "checking",
      };
    },
    run() {
      if (typeof task !== "undefined") {
        task.spawn(() => showDetails());
      } else {
        void showDetails();
      }
    },
  });

  ctx.AddCommand({
    id: "status",
    title: "Show OTEL collector status",
    description: "Inspect OpenTelemetry collector reachability or run a check",
    group: "OTEL",
    slash: { name: "otel" },
    run: showDetails,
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

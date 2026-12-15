// Throwaway workaround for anomalyco/opencode#67512.
//
// Since OpenCode 2.4.2, the session system prompt renders from a frozen
// epoch snapshot (instruction_state.initial_values). The snapshot only
// advances on compaction, so after a Plan -> Build switch the old Plan text
// stays at the top of the system prompt, and strict models keep refusing
// edits even though the session runs as Build.
//
// On every agent switch this plugin syncs initial_values to current_values.
// That is the same sync compaction performs through advanceEpoch. The
// workaround was verified on 2.5.1 in the issue thread
// (issue comment 7589094961).
//
// Delete this plugin once upstream fixes the issue.
//
// The regression exists only in 2.4.2 and later. 2.4.1 injected both Plan
// reminders as user-role messages, so no stale system text can exist there.
// The plugin stays idle below 2.4.2. An unparseable version counts as
// affected, because the sync is harmless and matches what compaction does.
import { Database } from "bun:sqlite";
import { homedir } from "node:os";
import { join } from "node:path";

const dbPath = join(
  process.env.XDG_DATA_HOME ?? join(homedir(), ".local", "share"),
  "opencode",
  "opencode.db",
);

const isAffectedVersion = (version) => {
  const match = /^(\d+)\.(\d+)\.(\d+)/.exec(String(version ?? ""));
  if (!match) return true;
  const major = Number(match[1]);
  const minor = Number(match[2]);
  const patch = Number(match[3]);
  if (major !== 2) return major > 2;
  return minor > 4 || (minor === 4 && patch >= 2);
};

export default {
  id: "plan-epoch-sync",
  async setup(ctx) {
    const version = ctx.app?.version;
    if (!isAffectedVersion(version)) {
      console.log(`[plan-epoch-sync] OpenCode ${version} is below 2.4.2, plugin idle`);
      return;
    }
    let db;
    try {
      db = new Database(dbPath);
    } catch (err) {
      console.error("[plan-epoch-sync] cannot open the OpenCode database:", err);
      return;
    }
    db.exec("PRAGMA busy_timeout = 5000");
    let sync;
    try {
      sync = db.prepare(
        "UPDATE instruction_state SET initial_values = current_values " +
          "WHERE session_id = ? AND initial_values <> current_values",
      );
    } catch (err) {
      console.error("[plan-epoch-sync] instruction_state table not found, plugin idle:", err);
      db.close();
      return;
    }
    const controller = new AbortController();
    if (ctx.event?.subscribe) {
      void (async () => {
        try {
          for await (const event of ctx.event.subscribe({
            types: ["session.agent.selected"],
            signal: controller.signal,
          })) {
            const sessionID =
              typeof event.data?.sessionID === "string" ? event.data.sessionID : undefined;
            if (!sessionID) continue;
            try {
              sync.run(sessionID);
            } catch (err) {
              console.error("[plan-epoch-sync] instruction sync failed:", err);
            }
          }
        } catch {
          // The stream ends on plugin unload.
        }
      })();
    } else {
      console.error("[plan-epoch-sync] ctx.event.subscribe is unavailable, plugin idle");
    }
    return () => {
      controller.abort();
      db.close();
    };
  },
};

const RPC_ID = "confidential-guard";
const TITLE = "Confidentiality status";

function findingOrigin(finding) {
  return `${finding.inherited ? "Inherited" : "This session"} · ${finding.source}`;
}

function errorMessage(res) {
  if (res && typeof res.json === "object" && res.json !== null) {
    if (typeof res.json.message === "string" && res.json.message) {
      return res.json.message;
    }
  }
  return res.error || res.text || `Request failed with status ${res.status}`;
}

function setup(ctx) {
  const Server = ctx.GetService("Server");
  const Sessions = ctx.GetService("Sessions");
  const Dialog = ctx.GetService("Dialog");
  const Toast = ctx.GetService("Toast");

  async function callRpc(method, input, session) {
    const options = {};
    if (session.directory) options.directory = session.directory;
    if (session.serverId) options.server = session.serverId;

    const res = await Server.RpcAsync(RPC_ID, method, input, options);
    if (!res.ok) {
      throw new Error(errorMessage(res));
    }
    return res.json?.output ?? res.json ?? {};
  }

  async function runStatus() {
    const session = Sessions.Routed();
    if (!session || !session.id) {
      Toast.Info("Open a session first.");
      return;
    }

    const sessionID = session.id;
    try {
      const result = await callRpc("status", { sessionID }, session);
      const findings = Array.isArray(result.findings) ? result.findings : [];

      if (findings.length === 0) {
        await Dialog.AlertAsync({
          title: TITLE,
          body: "No recorded lock. The guard still checks the next request.",
        });
        return;
      }

      const groups = new Map();
      const dismissed = [];
      for (const finding of findings) {
        if (finding.dismissed) {
          dismissed.push(finding);
          continue;
        }
        const group = groups.get(finding.reason);
        if (group) group.push(finding);
        else groups.set(finding.reason, [finding]);
      }

      const reasonGroups = [...groups.entries()];
      const selected = await Dialog.SelectAsync({
        title:
          groups.size > 0
            ? `GitLab Duo required · ${groups.size} active ${groups.size === 1 ? "reason" : "reasons"}`
            : "No active confidentiality lock",
        options: [
          ...reasonGroups.map(([reason, records], index) => ({
            label: reason,
            description: `${records.length} ${records.length === 1 ? "finding" : "findings"} · ${[...new Set(records.map(findingOrigin))].join(", ")}`,
            value: String(index),
          })),
          ...(dismissed.length > 0
            ? [
                {
                  label: `Dismissed findings (${dismissed.length})`,
                  description: "These findings do not require GitLab Duo.",
                  value: "dismissed",
                },
              ]
            : []),
        ],
      });
      if (selected == null) return;

      const records =
        selected === "dismissed"
          ? dismissed
          : reasonGroups[Number(selected)]?.[1];
      if (!records || records.length === 0) return;

      const groupTitle =
        selected === "dismissed" ? "Dismissed findings" : records[0].reason;

      const findingOption = (finding) => ({
        label: finding.dismissed ? finding.reason : findingOrigin(finding),
        description: [
          finding.canDismiss
            ? "Can request dismissal"
            : finding.canRecheck
              ? "Recheck only"
              : "Read-only",
          finding.markedAt > 0
            ? new Date(finding.markedAt).toLocaleString()
            : "Time not recorded",
        ].join(" · "),
        value: finding.id,
      });

      const dismissible = records.filter(({ canDismiss }) => canDismiss);
      const recheckOnly = records.filter(
        ({ canDismiss, canRecheck }) => !canDismiss && canRecheck,
      );
      const readOnly = records.length - dismissible.length - recheckOnly.length;
      const summary = `${dismissible.length} can request dismissal · ${recheckOnly.length} recheck only · ${readOnly} read-only`;
      const bulkCandidates = dismissible.filter(
        ({ source, canRecheck }) => source === "prompt" && canRecheck,
      );

      const dismissGroup = "dismiss-group";
      const showAll = "show-all-findings";
      let findingID =
        records.length === 1
          ? records[0].id
          : await Dialog.SelectAsync({
              title: groupTitle,
              options: [
                ...(bulkCandidates.length > 1
                  ? [
                      {
                        label: `Review ${bulkCandidates.length} prompt findings for dismissal`,
                        description:
                          "Confirm once. GitLab must verify each item is public.",
                        value: dismissGroup,
                      },
                    ]
                  : []),
                ...dismissible.map(findingOption),
                {
                  label: `View all ${records.length} findings`,
                  description: summary,
                  value: showAll,
                },
              ],
            });
      if (findingID == null) return;

      if (findingID === dismissGroup) {
        const confirmed = await Dialog.ConfirmAsync({
          title: `Request dismissal of ${bulkCandidates.length} prompt findings?`,
          body: `${groupTitle}\n\nOnly continue if you reviewed this group and the references were incidental. The conversation, including tool results, must be safe to send to another provider.`,
          confirmLabel: "Request dismissal",
          cancelLabel: "Keep findings",
        });
        if (!confirmed) return;

        let dismissedCount = 0;
        const errors = new Set();
        for (const { id } of bulkCandidates) {
          try {
            await callRpc(
              "dismissPromptFinding",
              { sessionID, findingID: id },
              session,
            );
            dismissedCount++;
          } catch (error) {
            errors.add(
              error instanceof Error ? error.message : "Dismissal failed.",
            );
          }
        }
        await Dialog.AlertAsync({
          title: "Group dismissal result",
          body: [
            `Dismissed ${dismissedCount} of ${bulkCandidates.length} selected findings.`,
            ...errors,
          ].join("\n\n"),
        });
        return;
      }

      if (findingID === showAll) {
        findingID = await Dialog.SelectAsync({
          title: groupTitle,
          options: records.map(findingOption),
        });
        if (findingID == null) return;
      }

      const finding = records.find(({ id }) => id === findingID);
      if (!finding) return;

      const request = { sessionID, findingID: finding.id };
      const actions = [
        ...(finding.canRecheck
          ? [{ label: "Recheck GitLab", value: "recheck" }]
          : []),
        ...(finding.canDismiss
          ? [
              {
                label:
                  finding.source === "legacy"
                    ? "Clear legacy lock after reviewing session"
                    : "Mark as false positive",
                value: "dismiss",
              },
            ]
          : []),
      ];

      if (actions.length === 0) {
        await Dialog.AlertAsync({
          title: finding.dismissed
            ? "Dismissed finding"
            : "Active confidentiality finding",
          body: `${finding.reason}\n\n${findingOrigin(finding)}. ${finding.dismissed ? "This finding no longer contributes to the lock." : "This finding contributes to the lock and cannot be changed here."}`,
        });
        return;
      }

      const action = await Dialog.SelectAsync({
        title: finding.reason,
        options: actions,
      });
      if (action === "recheck") {
        const assessment = await callRpc("recheck", request, session);
        await Dialog.AlertAsync({
          title: TITLE,
          body: `GitLab assessment: ${assessment.status}. ${assessment.reason ?? ""}`.trim(),
        });
      } else if (action === "dismiss") {
        const confirmed = await Dialog.ConfirmAsync({
          title:
            finding.source === "legacy"
              ? "Clear this legacy lock?"
              : "Mark this finding as a false positive?",
          body:
            finding.source === "legacy"
              ? "The old guard only saved one reason. Confirm that you reviewed the entire session, including tool results, and it is safe to share with another provider."
              : "Only continue if this reference was incidental and the conversation does not contain confidential material about it. Existing history can be sent to the next model.",
          confirmLabel: "Dismiss finding",
          cancelLabel: "Keep lock",
        });
        if (confirmed) {
          await callRpc("dismissPromptFinding", request, session);
        }
      }
    } catch (error) {
      await Dialog.AlertAsync({
        title: TITLE,
        body:
          error instanceof Error
            ? error.message
            : "Could not read confidentiality status.",
      });
    }
  }

  ctx.AddCommand({
    id: "status",
    title: TITLE,
    description:
      "Inspect or dismiss confidentiality lock findings for the current session",
    slash: { name: "confidential-status" },
    requiresSession: true,
    run: runStatus,
  });
}

module.exports = { setup };

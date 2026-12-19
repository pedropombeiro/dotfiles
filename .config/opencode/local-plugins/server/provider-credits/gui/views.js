// Pure view helpers for the Desktop GUI part. Mirrors src/credits.ts without
// importing files outside gui/ so OpenCode Desktop loads the folder directly.

const PROVIDER_META = [
  {
    id: "openrouter",
    label: "OpenRouter",
    billingURL: "https://openrouter.ai/credits",
    modelScoped: true,
  },
  {
    id: "exa",
    label: "Exa",
    billingURL: "https://dashboard.exa.ai/billing",
  },
];

const PROVIDER_IDS = PROVIDER_META.map((item) => item.id);
const DEFAULT_WARN_BELOW = 5;
const STALE_AFTER_POLLS = 3;
const EXPIRY_HORIZON_MS = 30 * 24 * 60 * 60 * 1000;

function providerMeta(id) {
  return PROVIDER_META.find((item) => item.id === id);
}

function visibleForSession(ids, activeProviderId) {
  return ids.filter((id) => {
    const meta = providerMeta(id);
    if (!meta || !meta.modelScoped) return true;
    return meta.id === activeProviderId;
  });
}

function warnBelowFromOptions(options) {
  const value =
    options && typeof options === "object" ? options.warnBelow : undefined;
  return typeof value === "number" && Number.isFinite(value)
    ? value
    : DEFAULT_WARN_BELOW;
}

function providerList(option, all, fallback = []) {
  const wanted = Array.isArray(option) ? option : fallback;
  if (wanted.includes("*")) return [...all];
  const chosen = wanted.filter(
    (id) => typeof id === "string" && all.includes(id),
  );
  return all.filter((id) => chosen.includes(id));
}

function creditsText(balance) {
  return balance < 0
    ? `-$${Math.abs(balance).toFixed(2)}`
    : `$${balance.toFixed(2)}`;
}

function creditsWithCeilingText(balance, ceiling) {
  if (ceiling === undefined || !Number.isFinite(ceiling) || ceiling <= 0) {
    return creditsText(balance);
  }
  return `${creditsText(balance)} of ${creditsText(ceiling)}`;
}

function resetText(resetsAt, now) {
  const date = new Date(resetsAt);
  const time = date.toLocaleTimeString("en-GB", {
    hour: "2-digit",
    minute: "2-digit",
  });
  if (resetsAt - now <= 24 * 60 * 60 * 1000) return `resets ${time}`;
  return `resets ${date.toLocaleDateString("en-GB", { day: "numeric", month: "short" })} ${time}`;
}

function fetchedAgoText(lastGoodAt, now) {
  if (lastGoodAt === undefined) return undefined;
  const seconds = Math.max(0, Math.floor((now - lastGoodAt) / 1000));
  if (seconds < 60) return "just now";
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return `${minutes}m ago`;
  const hours = Math.floor(minutes / 60);
  if (hours < 24) return `${hours}h ago`;
  return `${Math.floor(hours / 24)}d ago`;
}

function toPillTone(balance, warnBelow) {
  if (balance <= 0) return "danger";
  if (balance <= warnBelow) return "warning";
  return undefined;
}

function worstPillTone(tones) {
  let worst;
  for (const item of tones) {
    if (item === "danger") return "danger";
    if (item === "warning") worst = "warning";
  }
  return worst;
}

function isStale(lastGoodAt, now, intervalMs) {
  if (lastGoodAt === undefined) return false;
  return now - lastGoodAt > intervalMs * STALE_AFTER_POLLS;
}

function expiringSoon(credits, now, horizonMs = EXPIRY_HORIZON_MS) {
  if (!credits || !Array.isArray(credits.expiring)) return undefined;
  return credits.expiring.find(
    (item) => item.expiresAt > now && item.expiresAt - now <= horizonMs,
  );
}

function expiryText(item) {
  return `${creditsText(item.amountUSD)} expires ${new Date(item.expiresAt).toLocaleDateString("en-GB", { day: "numeric", month: "short" })}`;
}

function budgetLabel(budget) {
  let word = budget.scope;
  if (budget.scope === "key_limit") word = "key cap";
  else if (budget.scope === "api_key") word = "api key";
  else if (budget.scope === "member") word = "member";
  else if (budget.scope.startsWith("workspace_default")) word = "guardrail";
  else if (budget.scope === "workspace")
    word = budget.resetInterval || "workspace";
  if (word === "api key") return "API key";
  return word.charAt(0).toUpperCase() + word.slice(1);
}

function buildPillPresentation(snapshot, ids, warnBelow, now) {
  if (!snapshot || !snapshot.providers) return undefined;

  const rows = [];
  const capsuleSegments = [];

  for (const id of ids) {
    const meta = providerMeta(id);
    const state = snapshot.providers[id];
    if (!meta || !state || (!state.credits && !state.failed)) continue;

    if (state.credits) {
      const stale = isStale(state.lastGoodAt, now, snapshot.intervalMs);
      const soon = expiringSoon(state.credits, now);
      const ago = fetchedAgoText(state.lastGoodAt, now);
      const reset =
        state.credits.resetsAt !== undefined && state.credits.resetsAt > now
          ? resetText(state.credits.resetsAt, now)
          : undefined;
      const range = creditsWithCeilingText(
        state.credits.balanceUSD,
        state.credits.ceilingUSD,
      );
      const detailParts = [];
      if (soon) detailParts.push(expiryText(soon));
      if (reset) detailParts.push(reset);
      if (ago) detailParts.push(ago);

      rows.push({
        id,
        label: meta.label,
        detail: detailParts.join(" · "),
        billingURL: meta.billingURL,
        tone: toPillTone(state.credits.balanceUSD, warnBelow),
        unavailable: false,
      });

      if (
        Array.isArray(state.credits.budgets) &&
        state.credits.budgets.length > 1
      ) {
        state.credits.budgets.forEach((budget, index) => {
          rows.push({
            id: `${id}-budget-${index}`,
            label: budgetLabel(budget),
            detail: `${creditsText(budget.remainingUSD)} of ${creditsText(budget.limitUSD)}`,
            billingURL: meta.billingURL,
            unavailable: false,
            opensBilling: false,
          });
        });
      }

      capsuleSegments.push({
        label: meta.label,
        balance: creditsText(state.credits.balanceUSD),
        range,
        stale,
      });
    } else {
      rows.push({
        id,
        label: meta.label,
        detail: "unavailable",
        billingURL: meta.billingURL,
        unavailable: true,
      });
      capsuleSegments.push({
        label: meta.label,
        balance: "unavailable",
        range: "unavailable",
        stale: false,
      });
    }
  }

  if (rows.length === 0) return undefined;

  const single = capsuleSegments.length === 1 && !rows[0].unavailable;
  const anyStale = capsuleSegments.some((segment) => segment.stale);
  const label = single
    ? `${capsuleSegments[0].label} ${capsuleSegments[0].range} left${anyStale ? " · stale" : ""}`
    : `${capsuleSegments.map((segment) => `${segment.label} ${segment.balance}`).join(" · ")}${anyStale ? " · stale" : ""}`;

  return {
    label,
    tone: worstPillTone(rows.map((row) => row.tone)),
    rows,
  };
}

function formatRefreshToast(snapshot, ids, now) {
  if (!snapshot || !snapshot.providers)
    return "No provider credit keys configured";
  const parts = [];
  for (const id of ids) {
    const meta = providerMeta(id);
    const state = snapshot.providers[id];
    if (!meta || !state || !state.credits) continue;
    const segments = [
      `${creditsWithCeilingText(state.credits.balanceUSD, state.credits.ceilingUSD)} left`,
    ];
    const soon = expiringSoon(state.credits, now);
    if (soon) segments.push(expiryText(soon));
    if (isStale(state.lastGoodAt, now, snapshot.intervalMs)) {
      segments.push("stale");
    }
    parts.push(`${meta.label} ${segments.join(" · ")}`);
  }
  return parts.length > 0
    ? parts.join(" · ")
    : "No provider credit keys configured";
}

module.exports = {
  PROVIDER_IDS,
  buildPillPresentation,
  formatRefreshToast,
  providerList,
  visibleForSession,
  warnBelowFromOptions,
};

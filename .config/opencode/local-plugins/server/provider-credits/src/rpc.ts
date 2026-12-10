const emptySchema = { type: "object", additionalProperties: false } as const

const expiringSchema = {
  type: "object",
  properties: {
    amountUSD: { type: "number" },
    expiresAt: { type: "number" },
  },
  required: ["amountUSD", "expiresAt"],
  additionalProperties: false,
} as const

const budgetSchema = {
  type: "object",
  properties: {
    scope: { type: "string" },
    limitUSD: { type: "number" },
    remainingUSD: { type: "number" },
    resetInterval: { type: ["string", "null"], enum: ["daily", "weekly", "monthly", null] },
    resetsAt: { type: ["number", "null"] },
  },
  required: ["scope", "limitUSD", "remainingUSD", "resetInterval", "resetsAt"],
  additionalProperties: false,
} as const

const creditsSchema = {
  type: "object",
  properties: {
    balanceUSD: { type: "number" },
    expiring: { type: "array", items: expiringSchema },
    ceilingUSD: { type: "number" },
    resetsAt: { type: "number" },
    resetInterval: { type: ["string", "null"], enum: ["daily", "weekly", "monthly", null] },
    budgets: { type: "array", items: budgetSchema },
  },
  required: ["balanceUSD", "expiring"],
  additionalProperties: false,
} as const

const providerStateSchema = {
  type: "object",
  properties: {
    credits: creditsSchema,
    failed: { type: "boolean" },
    lastGoodAt: { type: "number" },
  },
  additionalProperties: false,
} as const

const snapshotSchema = {
  type: "object",
  properties: {
    intervalMs: { type: "number" },
    providers: { type: "object", additionalProperties: providerStateSchema },
  },
  required: ["intervalMs", "providers"],
  additionalProperties: false,
} as const

export const ProviderCreditsRpc = {
  id: "pedropombeiro.provider-credits",
  methods: {
    snapshot: { input: emptySchema, output: snapshotSchema },
    refresh: { input: emptySchema, output: snapshotSchema },
  },
  events: {
    changed: { schema: snapshotSchema },
  },
} as const

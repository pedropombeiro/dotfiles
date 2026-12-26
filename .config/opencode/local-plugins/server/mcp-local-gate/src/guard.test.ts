import { describe, expect, test } from "bun:test";
import {
  DEFAULT_LOCAL_MODELS,
  chainIsLocal,
  denyMessage,
  firstNonLocalModel,
  gatedServer,
  isLocalModel,
} from "./guard";

const LOCAL = { providerID: "lumen", id: "local-only" };
const CLOUD = { providerID: "openrouter", id: "z-ai/glm-5.3" };

describe("isLocalModel", () => {
  test("accepts the exact allowed reference", () => {
    expect(
      isLocalModel(
        { providerID: "lumen", id: "local-only" },
        DEFAULT_LOCAL_MODELS,
      ),
    ).toBe(true);
  });

  test("rejects the hybrid lumen model", () => {
    expect(
      isLocalModel(
        { providerID: "lumen", id: "local-priority" },
        DEFAULT_LOCAL_MODELS,
      ),
    ).toBe(false);
  });

  test("rejects cloud providers", () => {
    expect(
      isLocalModel(
        { providerID: "openrouter", id: "z-ai/glm-5.3" },
        DEFAULT_LOCAL_MODELS,
      ),
    ).toBe(false);
  });

  test("rejects a missing or incomplete model", () => {
    expect(isLocalModel(undefined, DEFAULT_LOCAL_MODELS)).toBe(false);
    expect(isLocalModel({ providerID: "lumen" }, DEFAULT_LOCAL_MODELS)).toBe(
      false,
    );
    expect(isLocalModel({ id: "local-only" }, DEFAULT_LOCAL_MODELS)).toBe(
      false,
    );
  });
});

describe("gatedServer", () => {
  test("matches a gated server tool", () => {
    expect(gatedServer("memos_search", ["*"], ["memos"])).toBe("memos");
  });

  test("keeps hyphenated server names", () => {
    expect(
      gatedServer("home-assistant_get_state", ["*"], ["home-assistant"]),
    ).toBe("home-assistant");
  });

  test("ignores ungated tools", () => {
    expect(
      gatedServer("context7_resolve_library_id", ["*"], ["memos"]),
    ).toBeUndefined();
  });

  test("matches list_mcp_resources on a gated server", () => {
    expect(
      gatedServer("opencode_list_mcp_resources", ["memos"], ["memos"]),
    ).toBe("memos");
    expect(
      gatedServer("opencode_list_mcp_resources", ["context7"], ["memos"]),
    ).toBeUndefined();
  });

  test("matches read_mcp_resource on a gated server", () => {
    expect(
      gatedServer("opencode_read_mcp_resource", ["memos:note/1"], ["memos"]),
    ).toBe("memos");
    expect(
      gatedServer("opencode_read_mcp_resource", ["context7:doc/1"], ["memos"]),
    ).toBeUndefined();
    expect(
      gatedServer("opencode_read_mcp_resource", ["memos"], ["memos"]),
    ).toBeUndefined();
  });
});

describe("chainIsLocal", () => {
  test("accepts an all-local chain", () => {
    expect(chainIsLocal([LOCAL, LOCAL], DEFAULT_LOCAL_MODELS)).toBe(true);
  });

  test("rejects a cloud ancestor", () => {
    expect(chainIsLocal([LOCAL, CLOUD], DEFAULT_LOCAL_MODELS)).toBe(false);
  });

  test("rejects an unreadable session in the chain", () => {
    expect(chainIsLocal([LOCAL, undefined], DEFAULT_LOCAL_MODELS)).toBe(false);
  });

  test("rejects the hybrid lumen model", () => {
    expect(
      chainIsLocal(
        [LOCAL, { providerID: "lumen", id: "local-priority" }],
        DEFAULT_LOCAL_MODELS,
      ),
    ).toBe(false);
  });
});

describe("firstNonLocalModel", () => {
  test("returns the first non-local model", () => {
    expect(firstNonLocalModel([LOCAL, CLOUD], DEFAULT_LOCAL_MODELS)).toEqual(
      CLOUD,
    );
  });

  test("returns undefined for an all-local chain", () => {
    expect(firstNonLocalModel([LOCAL, LOCAL], DEFAULT_LOCAL_MODELS)).toBe(
      undefined,
    );
  });

  test("returns undefined when the offender is unreadable", () => {
    expect(
      firstNonLocalModel([undefined], DEFAULT_LOCAL_MODELS),
    ).toBeUndefined();
  });
});

describe("denyMessage", () => {
  test("names the server, the current model, and the allowed models", () => {
    const message = denyMessage(
      "memos",
      { providerID: "openrouter", id: "z-ai/glm-5.3" },
      DEFAULT_LOCAL_MODELS,
    );
    expect(message).toContain("memos");
    expect(message).toContain("openrouter/z-ai/glm-5.3");
    expect(message).toContain("lumen/local-only");
  });

  test("reports an unknown model", () => {
    expect(
      denyMessage("memos", undefined, DEFAULT_LOCAL_MODELS),
    ).toContain("unknown");
  });
});

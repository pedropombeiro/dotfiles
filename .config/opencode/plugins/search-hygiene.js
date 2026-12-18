// Appends a one-line hint to grep/glob/shell results that ran inside a git
// worktree without using git grep / git ls-files: plain grep/find also matches
// untracked and ignored files, and the output truncates before tracked hits
// surface. The logic lives in ../lib/search-hygiene/hints.mjs, outside the
// plugin discovery path, so it can be tested on its own (see hints.test.mjs
// there).
import { createHints, textParts } from "../lib/search-hygiene/hints.mjs";

export default {
  id: "search-hygiene",
  async setup(ctx) {
    const hints = createHints({ directory: ctx.location.directory });

    await ctx.tool.hook("execute.after", (event) => {
      if (event.status !== "completed" || !event.result) return;
      try {
        const hint = hints.hintFor(event.tool, event.input || {});
        if (!hint) return;
        const parts = textParts(event.result);
        const last = parts[parts.length - 1];
        if (last) last.text += hint;
        else event.result.content = [{ type: "text", text: hint.trimStart() }, ...(event.result.content ?? [])];
      } catch {
        // A missing hint must never prevent the tool result from completing.
      }
    });
  },
};

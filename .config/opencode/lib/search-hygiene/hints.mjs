// Hint logic for the search-hygiene plugin. Plain grep/find inside a git
// worktree also matches untracked and ignored files (node_modules, .git), and
// the output can truncate before tracked hits surface. When a grep/glob/shell
// call runs inside a git worktree without using git grep / git ls-files, the
// plugin appends a one-line hint. Lives outside the plugin discovery path so
// it can be tested on its own (see hints.test.mjs here). Run with node --test.

import fs from "node:fs";
import path from "node:path";

export const HINT =
  "\n\n[hint] git worktree: use git grep / git ls-files for tracked files; plain grep/find also matches untracked and ignored files.";

// git grep / git ls-files invocations need no hint; strip them before looking
// for a bare search command so "git grep foo && find ." still hints for find.
const GIT_NATIVE = /\bgit\s+(?:grep|ls-files)\b/g;

// A bare grep/find invocation, optionally with an absolute path prefix. The
// leading class keeps rgrep and grepfoo out; the lookahead keeps grep-adjacent
// words like greppable out.
const BARE_SEARCH = /(^|[\s;&|(])(?:\S*\/)?(?:grep|find)(?![\w-])/;

export function hintForShell(command) {
  if (typeof command !== "string" || command.trim() === "") return null;
  const stripped = command.replace(GIT_NATIVE, "");
  return BARE_SEARCH.test(stripped) ? HINT : null;
}

// Walks up from dir looking for a .git entry (file or directory), the worktree
// marker. Results cache per starting directory; worktree membership is stable
// in practice, so the cache lives for the server's lifetime.
export function createWorktreeCheck(existsSync = (p) => fs.existsSync(p)) {
  const cache = new Map();
  return function inWorktree(dir) {
    if (typeof dir !== "string" || dir.trim() === "") return false;
    const cached = cache.get(dir);
    if (cached !== undefined) return cached;
    let result = false;
    let current = path.resolve(dir);
    for (;;) {
      if (existsSync(path.join(current, ".git"))) {
        result = true;
        break;
      }
      const parent = path.dirname(current);
      if (parent === current) break;
      current = parent;
    }
    cache.set(dir, result);
    return result;
  };
}

export function createHints({ directory, inWorktree }) {
  const check = inWorktree ?? createWorktreeCheck();
  return {
    hintFor(tool, args = {}) {
      if (tool === "shell") {
        const hint = hintForShell(args.command);
        if (!hint) return null;
        return check(typeof args.workdir === "string" && args.workdir !== "" ? args.workdir : directory)
          ? hint
          : null;
      }
      if (tool === "grep" || tool === "glob") {
        const target = typeof args.path === "string" && args.path !== "" ? args.path : directory;
        return check(target) ? HINT : null;
      }
      return null;
    },
  };
}

export function textParts(result) {
  const parts = [];
  if (Array.isArray(result?.content)) {
    for (const part of result.content) {
      if (part && part.type === "text" && typeof part.text === "string") parts.push(part);
    }
  }
  return parts;
}

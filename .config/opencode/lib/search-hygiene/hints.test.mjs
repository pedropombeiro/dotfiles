// Tests for the search-hygiene hint logic. Run from this directory:
//   node --test hints.test.mjs

import { describe, test } from "node:test";
import assert from "node:assert/strict";
import { HINT, createHints, createWorktreeCheck, hintForShell, textParts } from "./hints.mjs";

describe("hintForShell", () => {
  test("hints on bare grep and find", () => {
    assert.equal(hintForShell("grep -rn foo ."), HINT);
    assert.equal(hintForShell("find . -name '*.ts'"), HINT);
    assert.equal(hintForShell("/usr/bin/grep -rn foo ."), HINT);
  })

  test("no hint when only git-native search runs", () => {
    assert.equal(hintForShell("git grep foo"), null);
    assert.equal(hintForShell("git ls-files"), null);
    assert.equal(hintForShell("git grep foo | wc -l"), null);
  })

  test("hints when a bare search survives the git-native strip", () => {
    assert.equal(hintForShell("git grep foo && find . -name x"), HINT);
    assert.equal(hintForShell("git ls-files | xargs grep foo"), HINT);
  })

  test("no hint for other tools or empty input", () => {
    assert.equal(hintForShell("rg foo"), null);
    assert.equal(hintForShell("echo greppable"), null);
    assert.equal(hintForShell(""), null);
    assert.equal(hintForShell(undefined), null);
  })
})

describe("createWorktreeCheck", () => {
  const exists = (paths) => (p) => paths.has(p);

  test("finds .git walking up, for file and directory markers", () => {
    const inWorktree = createWorktreeCheck(exists(new Set(["/repo/.git"])));
    assert.equal(inWorktree("/repo"), true);
    assert.equal(inWorktree("/repo/src/deep"), true);

    const fileMarker = createWorktreeCheck(exists(new Set(["/wt/.git"])));
    assert.equal(fileMarker("/wt/sub"), true);
  })

  test("no marker anywhere means no worktree", () => {
    const inWorktree = createWorktreeCheck(exists(new Set()));
    assert.equal(inWorktree("/plain/dir"), false);
    assert.equal(inWorktree(""), false);
  })
})

describe("createHints", () => {
  const inWorktree = (dirs) => (dir) => dirs.has(dir);

  test("hints for shell only inside a worktree", () => {
    const hints = createHints({ directory: "/session", inWorktree: inWorktree(new Set(["/repo", "/session"])) });
    assert.equal(hints.hintFor("shell", { command: "grep foo .", workdir: "/repo" }), HINT);
    assert.equal(hints.hintFor("shell", { command: "grep foo ." }), HINT); // falls back to session dir
    assert.equal(hints.hintFor("shell", { command: "grep foo .", workdir: "/other" }), null);
    assert.equal(hints.hintFor("shell", { command: "git grep foo", workdir: "/repo" }), null);
  })

  test("hints for grep and glob tools inside a worktree", () => {
    // Simulates the real ancestor walk: /repo and everything under it.
    const hints = createHints({ directory: "/session", inWorktree: (dir) => dir === "/repo" || dir.startsWith("/repo/") });
    assert.equal(hints.hintFor("grep", { pattern: "foo", path: "/repo/src" }), HINT);
    assert.equal(hints.hintFor("glob", { pattern: "*.ts", path: "/repo" }), HINT);
    assert.equal(hints.hintFor("grep", { pattern: "foo", path: "/elsewhere" }), null);
    assert.equal(hints.hintFor("grep", { pattern: "foo" }), null); // session dir not a worktree
  })

  test("ignores other tools", () => {
    const hints = createHints({ directory: "/repo", inWorktree: inWorktree(new Set(["/repo"])) });
    assert.equal(hints.hintFor("read", { path: "/repo/x" }), null);
  })
})

describe("textParts", () => {
  test("collects text parts only", () => {
    const parts = textParts({ content: [{ type: "text", text: "a" }, { type: "image" }, null] });
    assert.deepEqual(parts.map((p) => p.text), ["a"]);
    assert.deepEqual(textParts(undefined), []);
  })
})

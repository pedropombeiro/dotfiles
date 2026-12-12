# Verification

## The rule

When you add or change a guard, make it fail for the right reason before the fix
ships. Then make it pass. A guard is anything that should detect a problem: a
health-check module, an hk or CI step, a linter rule, a test. A guard that has
never failed in front of you is unproven. It can always pass, or pass for the
wrong reason.

## How to show it

Use the strongest way to show it that the change offers:

- A test harness exists: write the test, run it against the guard before the
  change, and note the failure. Then run it against the changed guard, and note
  the pass. `git stash push <file>` and `git stash pop` make the old state
  cheap.
- Only live state shows it: run the guard against the broken state before you
  repair it, and keep its output. Repair, then run it again.
- A test that passes on its first run shows nothing about the negative path. Run
  it against the old behavior. If you never saw it red, it is not done.

## Scope

- This rule is for guards, not for every change. A config-only change with no
  testable surface, such as a mount, a label, or a dependency bump, gets live
  validation or a dry-run instead.
- A simulated failure is weaker than the live one. Do both when both are cheap.
  Keep both in the record: tests for CI, captured output for the commit message
  or incident notes.

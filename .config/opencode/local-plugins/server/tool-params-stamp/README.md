# tool-params-stamp

A server plugin that stamps tool results with the call parameters the model
did not send.

## Behavior

Each completed shell result ends with one line:

- `workdir: <path>` when the call sent the `workdir` parameter.
- `cwd: <session directory> (workdir not set)` when it did not.

`workdir` is a per-call parameter. A call that omits it runs in the session
directory, and the output does not otherwise say which directory a command
ran in, so the omission surfaces only as a confusing failure
(agent-friction#105, #125, #148). The stamp makes the directory visible
immediately, which turns a silent wrong-directory run into a self-corrected
re-send.

Each completed read result whose call sent no `offset` parameter ends with one
line:

- `offset not set`

A read without `offset` reports "lines 1-N" whether the call omitted the
offset or a tool ignored it. The stamp makes the omission visible, so a caller
that expected a range re-sends the call with `offset` set instead of
reporting the lost range as a tool bug (agent-friction#154, #132). Reads that
send an `offset` are not stamped.

The stamps are observations, not enforcement: OpenCode cannot make the model
send the parameter.

## Tests

Run `mise exec bun -- bun test` from this directory. `index.test.ts` drives
the `execute.after` hook with a fake context.

# shell-cwd-stamp

A server plugin that stamps every shell tool result with the directory the
command ran in.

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

The stamp is an observation, not an enforcement: OpenCode cannot make the
model send the parameter.

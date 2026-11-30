#!/usr/bin/env zsh

# Upgrade a git-checkout yadm to the latest release. Unconditional module:
# the run-time guard in the helper skips hosts whose yadm is package-managed.
# Runs before every 010-* module so relink-dotfiles.zsh uses the new yadm.

_update_watch_repos "${HOME}/.yadm-project"
source "${YADM_SCRIPTS}/lib/self-update-yadm.zsh"

_update_register "yadm" step_yadm

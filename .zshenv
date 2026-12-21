#!/usr/bin/env zsh

# Entware's global zprofile sets TERM=xterm, so ~/.zprofile restores this value.
typeset -g _zsh_inherited_term="$TERM"

[[ -r $HOME/.shellrc/rc.d/_xdg.sh ]] && source "$HOME/.shellrc/rc.d/_xdg.sh"
# Homebrew's PATH normally arrives in interactive login shells through
# login.d/brew.sh. Non-login shells, such as the OpenCode agent shell, never
# source it, so hk hooks that run through mise fail with "mise: command not
# found" (pedropombeiro/agent-friction#253). brew.sh is idempotent, so
# sourcing it here is safe on every zsh start. On Linux the file is not linked
# and the -r test skips it.
[[ -r $HOME/.shellrc/login.d/brew.sh ]] && source "$HOME/.shellrc/login.d/brew.sh"
# /opt/bin (Entware) goes last: the non-interactive zsh that sshd runs for the
# mosh bootstrap reads only this file and must find mosh-server
# (pedropombeiro/nas#2561). Appending avoids shadowing QTS and mise tools.
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH:/opt/bin"
typeset -U path

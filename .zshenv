#!/usr/bin/env zsh

# Entware's global zprofile sets TERM=xterm, so ~/.zprofile restores this value.
typeset -g _zsh_inherited_term="$TERM"

[[ -r $HOME/.shellrc/rc.d/_xdg.sh ]] && source "$HOME/.shellrc/rc.d/_xdg.sh"
# /opt/bin (Entware) goes last: the non-interactive zsh that sshd runs for the
# mosh bootstrap reads only this file and must find mosh-server
# (pedropombeiro/nas#2561). Appending avoids shadowing QTS and mise tools.
export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH:/opt/bin"
typeset -U path

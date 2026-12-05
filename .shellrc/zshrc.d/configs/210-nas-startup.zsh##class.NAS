#!/usr/bin/env zsh

export CONFIG_HOME=/share/Container

# Choose the startup directory before 410-mise.zsh resolves its environment.
# SHLVL=1: the initial login shell only. tmux panes never need this cd:
# 565-tmux-autostart.zsh passes -c for the auto-started session, sesh
# profiles pass -c, and new windows inherit #{pane_path}. The old fallback
# (cd when inside tmux and PWD is $HOME) collided with sessions that
# explicitly start in HOME, such as the sesh Dotfiles profile.
if [[ ${SHLVL} -le 1 ]]; then
  cd "${CONFIG_HOME}"
fi

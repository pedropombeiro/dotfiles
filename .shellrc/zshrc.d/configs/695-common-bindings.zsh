#!/usr/bin/env zsh

# Unset terminal special characters that conflict with app keybindings
# C-\: SIGQUIT (conflicts with Neovim file explorer toggle)
if [[ -t 0 ]] && (( $+commands[stty] )); then
  stty quit undef
fi

# Space: expand history references such as !! and !$ inline before running
for keymap in viins emacs; do
  bindkey -M $keymap ' ' magic-space
done

# Ctrl+Arrow: Word movement (in addition to Alt+Arrow)
# Escape sequences: ^[[1;5C (Ctrl+Right), ^[[1;5D (Ctrl+Left)
for keymap in viins vicmd emacs; do
  bindkey -M $keymap '^[[1;5C' forward-word
  bindkey -M $keymap '^[[1;5D' backward-word
done

# Alt+S: Sesh session picker
sesh-sessions() {
  {
    # ZLE widgets don't have a real tty; reclaim stdin from /dev/tty and
    # duplicate stdout to stdin so fzf can read interactive input
    exec </dev/tty
    exec <&1
    local session
    # sesh-list-waiting marks sessions with an OpenCode agent waiting for input
    session=$(~/.local/bin/sesh-list-waiting | ~/.local/bin/dotfiles-fzf --height 40% --reverse --ansi \
      --delimiter '\t' --with-nth -1 --accept-nth 1 \
      --bind 'change:first' \
      --header '^a all ^p projects' \
      --bind 'ctrl-a:change-prompt(sesh> )+reload(~/.local/bin/sesh-list-waiting)' \
      --bind 'ctrl-p:change-prompt(projects> )+reload(~/.local/bin/sesh-list-waiting --projects)' \
      --border-label ' sesh ' --border --prompt 'sesh> ')
    zle reset-prompt >/dev/null 2>&1 || true
    [[ -z "$session" ]] && return
    sesh connect "$session"
  }
}

zle -N sesh-sessions  # Register as a ZLE widget so bindkey can use it
for keymap in emacs vicmd viins; do
  bindkey -M $keymap '\es' sesh-sessions  # Alt+S
done

# Yank current command line to system clipboard (triggered by tmux prefix+u).
# \e[Y is a custom (non-standard) escape sequence sent by tmux send-keys, chosen
# to avoid conflicts with real terminal sequences.
# Prefer pbcopy: on macOS it is the system binary, and on QNAP it is the OSC 52
# function, which emits the empty-selection form tmux re-emits correctly inside
# panes (agent-friction#211). Fall back to clipcopy from the OMZ clipboard lib
# on machines without pbcopy.
yank-buffer-to-clipboard() {
  if [[ -n "$BUFFER" ]]; then
    if (( ${+functions[pbcopy]} || ${+commands[pbcopy]} )); then
      printf '%s' "$BUFFER" | pbcopy
    else
      printf '%s' "$BUFFER" | clipcopy
    fi
    zle -M "Copied command to clipboard"
  else
    zle -M "Nothing to copy"
  fi
}
zle -N yank-buffer-to-clipboard  # Register as a ZLE widget so bindkey can use it
for keymap in viins vicmd; do
  bindkey -M $keymap '\e[Y' yank-buffer-to-clipboard
done

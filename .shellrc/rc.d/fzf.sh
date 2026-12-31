#!/usr/bin/env bash

## FZF_DEFAULT_COLOR defined in ~/.shellrc/rc.d/_theme.sh
# Preview is hidden by default; Ctrl+/ (sends ctrl-_ / ASCII 31) toggles it, showing the file preview with a git log pane beside it in git repos.
export FZF_DEFAULT_OPTS="--height 40% --inline-info --border --ansi --bind ctrl-_:toggle-preview ${FZF_DEFAULT_COLOR} --preview 'case {} in *.md|*.markdown|*.MD|*.MARKDOWN) glow -w \"\${FZF_PREVIEW_COLUMNS:-80}\" {} ;; *) bat --color=always --style=header,grid --line-range :300 {} ;; esac' --preview-window hidden --preview2 'git rev-parse --git-dir >/dev/null 2>&1 && git log --oneline --graph --decorate -10 --color=always -- \"{}\"' --preview2-label 'git log'"

export FZF_DEFAULT_COMMAND='fd --type file --color=always --hidden --exclude .git --exclude=~/go/pkg'
if [[ "$(uname -s)" = "Darwin" ]]; then
  FZF_DEFAULT_COMMAND="${FZF_DEFAULT_COMMAND} --exclude=~/Library/Caches"
fi

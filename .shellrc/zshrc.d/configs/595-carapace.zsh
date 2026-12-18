#!/usr/bin/env zsh

# Carapace adds completions with descriptions and error messages. Use it only
# for commands that have no other completion, so native and generated
# completions keep precedence.
(( $+commands[carapace] )) || return

# grc and grc-rs wrap commands as `<wrapper> <cmd>` aliases. zsh expands the
# alias before completion, so words[1] is the wrapper path and the wrapped
# command never reaches its own completion entry. Strip the wrapper word and
# hand the rest to carapace, which completes the wrapped command (e.g.
# `docker restart <TAB>` lists containers). 593-grc-rs.zsh registers this for
# grc-rs; the gap fill below registers it for grc.
_grc_wrapper_complete() {
  local wrapper=${words[1]:t}
  if (( $#words > 2 )) && { [[ $wrapper == grc ]] || [[ $wrapper == grc-rs ]]; }; then
    words=("${(@)words[2,-1]}")
    (( CURRENT-- ))
  fi
  _carapace
}

# 320-generate-completions.zsh stores Carapace's command list in `_carapace`.
# Assigning `_comps` directly is what `compdef _carapace ...` does for plain
# commands, at a fraction of the cost for hundreds of names.
_carapace_fill_gaps() {
  setopt localoptions extendedglob
  local -a names covered fn=(_carapace)
  [[ -r $1 ]] || return
  names=(${=${(M)${(f)"$(<$1)"}:#\# carapace-commands: *}#\# carapace-commands: })
  covered=(${(k)_comps})
  names=(${names:|covered})
  # Fallback patterns such as `pip[0-9.]#` apply only without a `_comps` entry.
  (( $#_postpatcomps )) && names=(${names:#${~:-(${(kj:|:)_postpatcomps})}})
  _comps+=(${names:^^fn})
  # Homebrew's grc.zsh wraps commands the same way as grc-rs.
  (( $+commands[grc] )) && compdef _grc_wrapper_complete grc
  unfunction _carapace_fill_gaps
}

# Run after the other deferred tasks register their completions, including
# git-extras and Atuin at the same priority.
_defer_shell_init 0c carapace "_carapace_fill_gaps ${(q)HOME}/.config/zsh/site-functions/_carapace"

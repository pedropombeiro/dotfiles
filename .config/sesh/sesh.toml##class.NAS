#:schema https://github.com/joshmedeski/sesh/raw/main/sesh.schema.json

cache = true

import = [
    "~/.config/sesh/dotfiles.toml",
    "~/.config/sesh/qnap.toml",
]

[url]
history = 2000

[picker]
show_worktree_titles = true

[default_session]
startup_command = "yazi"
preview_command = "lez --all --git --icons --color=always {}"

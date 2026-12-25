# Neovim Configuration

## Configuration Location

**Primary config directory:** `~/.config/nvim/`

## Structure

- **`init.lua`** - Main entry point that bootstraps the configuration
- **`lua/core/`** - Core Neovim settings (options, keymaps, autocmds, etc.)
- **`lua/plugins/`** - Individual plugin configurations
- **`lua/plugins/lsp/`** - LSP-specific plugin configurations
- **`lua/config/`** - Additional configuration modules
- **`ftplugin/`** - Filetype-specific settings
- **`after/`** - Files loaded after default runtime files
- **`snippets/`** - Custom snippets

## Plugin Manager

**lazy.nvim** is used for plugin management.

- **Plugin specs:** `lua/plugins/*.lua` and `lua/plugins/lsp/*.lua`
- **Data directory:** `~/.local/share/nvim/lazy/` (where plugins are installed)

### Adding Plugins

Create or edit files in `lua/plugins/` or `lua/plugins/lsp/`. Each file should return a plugin spec table:

```lua
-- <plugin-name> (https://github.com/<author>/<plugin-name>)
--   <Repo description>

return {
  "author/plugin-name",
  opts = {},
}
```

### Managing Plugins

- `:Lazy` - Open lazy.nvim UI
- `:Lazy sync` - Install/update/clean plugins
- `:Lazy update` - Update plugins

## YADM Integration

The configuration includes special handling for YADM (dotfile manager) tracked files.
Three plugins coordinate to provide seamless YADM support:

### Components

1. **gitsigns-yadm.nvim** (`lua/plugins/gitsigns.lua`)
   - Detects when a buffer is tracked by YADM (not a regular git repo)
   - Sets `vim.b.yadm_tracked = true` on YADM-tracked buffers via `on_yadm_attach`
   - Passes YADM context to gitsigns so hunks/blame work correctly

2. **snacks.nvim** (`lua/plugins/snacks.lua`)
   - Helper functions detect YADM context:
     - `is_yadm_repo(dir)` - Returns true if in `~` or `~/.config`
     - `yadm_opts()` - Returns git args: `--git-dir ~/.local/share/yadm/repo.git --work-tree ~`
     - `git_opts()` - Returns YADM opts when appropriate, empty otherwise
   - Picker operations (git grep, git status, etc.) automatically use YADM when in home/config dirs
   - LazyGit opens with YADM args when appropriate
   - Explorer git actions (`<leader>ga`, `<leader>gr`) use `yadm` command in YADM repos

3. **lualine.nvim** (`lua/plugins/lualine.lua`)
   - Shows `⊛ YADM` indicator in statusline when `vim.b.yadm_tracked == true`
   - Appears in `lualine_b` section alongside git branch

### Keybindings

- `<leader>/` or `<leader>fgg` - Git/YADM grep (auto-detects context)
- `<leader>fgs` - Git/YADM status (auto-detects context)
- `<leader>fgc` - Git/YADM log (auto-detects context)
- `<leader>tg` - LazyGit (opens with YADM args when appropriate)

## LSP Schema Associations

The tombi LSP supports the inline `#:schema` directive as a top comment in a TOML file.
User-wide schema associations go in `~/.config/tombi/config.toml`, using the `[[schemas]]`
table. `include` takes glob patterns matched against file paths:

```toml
[[schemas]]
path = "https://github.com/joshmedeski/sesh/raw/main/sesh.schema.json"
include = ["**/sesh/**/*.toml"]
```

`after/lsp/tombi.lua` only excludes mise config files, which `mise lsp` owns. nvim-lspconfig
provides the base config: the `tombi lsp` command and the `toml` filetypes.

## Tree-sitter parsers on QTS

The real `tree-sitter` CLI fails on QTS, so `~/.local/bin/tree-sitter##distro.qts`
replaces it with a wrapper that only supports `build`. It compiles each parser's
generated `src/` files with `cc`, and doesn't depend on the grammar's Makefile.
If a parser fails to install on the NAS, check whether its repository ships
`src/parser.c`. The wrapper can't run `tree-sitter generate`.

## Guidelines

Python formatting defaults to Ruff. Respect project-specific formatter configuration rather than forcing Ruff.

- Follow existing code style and patterns in `lua/plugins/`
- Keep plugin configs modular (one file per plugin or feature)
- Prefer `opts = {}` over `config = function()` when possible
- Use lazy loading where appropriate
- Document keybindings in which-key
- Validate Lua syntax before committing

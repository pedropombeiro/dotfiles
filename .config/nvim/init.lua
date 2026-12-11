vim.loader.enable() -- Enable experimental |lua-loader| that byte-compiles and caches lua files.

vim.api.nvim_exec2("autocmd!", {})

vim.g.mapleader = " "
vim.g.maplocalleader = ","
vim.opt.timeoutlen = 0

-- Load plugins
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

-- Inspiration: https://github.com/skwp/dotfiles/blob/master/vim/settings.vim
local vimsettings = "~/.config/nvim/lua/core"
local settingsfiles = vim.fn.split(vim.fn.globpath(vimsettings, "*.lua"), "\n")

for _, fpath in ipairs(settingsfiles) do
  dofile(fpath)
end

-- Install plugins
-- https://github.com/folke/lazy.nvim
-- On 0.12, netrw must stay off so yazi owns directories and gx; 0.13 ships
-- the builtin dir handler (:help dir-disable) and needs netrwPlugin enabled.
local disabled_plugins = { "gzip", "tarPlugin", "tutor" }
if vim.fn.has("nvim-0.13") == 0 then
  -- 0.12 shipped zipPlugin; it is not needed.
  table.insert(disabled_plugins, "zipPlugin")
end
require("lazy").setup({
  spec = {
    { import = "plugins" },
    { import = "plugins.lsp" },
  },
  defaults = {
    lazy = false,
    -- It's recommended to leave version=false for now, since a lot the plugin that support versioning,
    -- have outdated releases, which may break your Neovim install.
    version = false, -- always use the latest git commit
    -- version = "*", -- try installing the latest stable version for plugins that support semver
  },
  install = { colorscheme = { require("config.theme").nvim } },
  checker = {
    enabled = true,
    notify = true,
    frequency = 86400, -- Check once per day instead of on every startup
  },
  change_detection = {
    notify = false,
  },
  rocks = {
    enabled = vim.g.distro ~= "qts", -- Disable luarocks on QTS (QNAP) due to missing hererocks
  },
  performance = {
    cache = {
      enabled = true,
    },
    reset_packpath = true,
    rtp = {
      -- disable some rtp plugins
      disabled_plugins = disabled_plugins,
    },
  },
  ui = {
    border = require("config").ui.border,
  },
})

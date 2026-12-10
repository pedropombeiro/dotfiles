-- yazi.nvim (https://github.com/mikavilpas/yazi.nvim)
--  A Neovim Plugin for the yazi terminal file manager

---@module "lazy"
---@type LazySpec
return {
  "mikavilpas/yazi.nvim",
  -- Load only when keys are pressed or directories are opened
  dependencies = { "folke/snacks.nvim" },
  keys = {
    {
      "<leader>F",
      mode = { "n", "v" },
      "<cmd>Yazi<cr>",
      desc = "Open yazi at the current file",
    },
  },
  ---@module "yazi"
  ---@type YaziConfig | {}
  opts = {
    -- if you want to open yazi instead of netrw, see below for more info
    open_for_directories = true,
    keymaps = {
      show_help = "<f1>",
    },
    integrations = {
      grep_in_directory = function(directory)
        Snacks.picker.grep({ cwd = directory })
      end,
    },
  },
  -- Disable built-in dir.lua so Yazi handles opening directories (:help dir-disable)
  init = function()
    vim.api.nvim_create_autocmd("VimEnter", {
      group = vim.api.nvim_create_augroup("yazi_disable_nvim_dir", { clear = true }),
      once = true,
      callback = function() pcall(vim.api.nvim_del_augroup_by_name, "nvim.dir") end,
    })
  end,
}

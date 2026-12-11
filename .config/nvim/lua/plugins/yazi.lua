-- yazi.nvim (https://github.com/mikavilpas/yazi.nvim)
--  A Neovim Plugin for the yazi terminal file manager

---@module "lazy"
---@type LazySpec
return {
  "mikavilpas/yazi.nvim",
  -- Load only when keys are pressed or directories are opened
  dependencies = { "folke/snacks.nvim" },
  keys = function()
    local keys = {
      {
        "<leader>F",
        mode = { "n", "v" },
        "<cmd>Yazi<cr>",
        desc = "Open yazi at the current file",
      },
    }
    -- 0.13 gets gx from netrw; 0.12 runs with netrw off so yazi owns directories.
    if vim.fn.has("nvim-0.13") == 0 then
      keys[#keys + 1] = {
        "gx",
        function() vim.ui.open(vim.fn.expand("<cfile>")) end,
        desc = "Open URL",
      }
    end
    return keys
  end,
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
  init = function()
    if vim.fn.has("nvim-0.13") == 1 then
      -- Disable built-in dir.lua so Yazi handles opening directories (:help dir-disable)
      vim.api.nvim_create_autocmd("VimEnter", {
        group = vim.api.nvim_create_augroup("yazi_disable_nvim_dir", { clear = true }),
        once = true,
        callback = function() pcall(vim.api.nvim_del_augroup_by_name, "nvim.dir") end,
      })
    else
      -- Pre-0.13 setup: netrwPlugin sources but exits at its guard.
      vim.g.loaded_netrwPlugin = 1
    end
  end,
}

return {
  --### Buffer decorations
  {
    "mtdl9/vim-log-highlighting", -- Provides syntax highlighting for generic log files in VIM.
    ft = "log",
  },
  {
    "grafana/vim-alloy", -- Provides syntax highlighting for alloy files
    ft = "alloy",
  },
  {
    "hat0uma/csvview.nvim",
    cmd = { "CsvViewEnable", "CsvViewDisable", "CsvViewToggle" },
    ft = {
      "csv",
      "tsv",
      "csv_semicolon",
      "csv_whitespace",
      "csv_pipe",
      "rfc_csv",
      "rfc_semicolon",
    },
    ---@module "csvview"
    ---@type CsvView.Options
    keys = {
      { "[oC", function() require("csvview").enable({ display_mode = "border", header_lnum = 1 }) end, desc = "Enable CsvView" },
      { "]oC", function() require("csvview").disable() end, desc = "Disable CsvView" },
    },
    opts = function()
      return {
        parser = { comments = { "#", "//" } },
        keymaps = {
          -- Text objects for selecting fields
          textobject_field_inner = { "if", mode = { "o", "x" } },
          textobject_field_outer = { "af", mode = { "o", "x" } },
          -- Excel-like navigation:
          -- Use <Tab> and <S-Tab> to move horizontally between fields.
          -- Use <Enter> and <S-Enter> to move vertically between rows and place the cursor at the end of the field.
          -- Note: In terminals, you may need to enable CSI-u mode to use <S-Tab> and <S-Enter>.
          jump_next_field_end = { "<Tab>", mode = { "n", "v" } },
          jump_prev_field_end = { "<S-Tab>", mode = { "n", "v" } },
          jump_next_row = { "<Enter>", mode = { "n", "v" } },
          jump_prev_row = { "<S-Enter>", mode = { "n", "v" } },
        },
      }
    end,
  },
  {
    "pedropombeiro/uncloak.nvim",
    ft = { "dotenv", "conf", "toml", "yaml" },
    event = { "BufReadPost .env", "BufReadPost .env.*" },
    opts = {},
  },
  {
    "meanderingprogrammer/render-markdown.nvim",
    cmd = { "RenderMarkdown" },
    ft = { "markdown", "norg", "rmd", "org", "codecompanion" },
    dependencies = { "nvim-treesitter/nvim-treesitter", "nvim-tree/nvim-web-devicons" }, -- if you prefer nvim-web-devicons
    opts = {
      code = {
        sign = false,
        width = "block",
        right_pad = 1,
      },
      heading = {
        sign = false,
        icons = {},
      },
      checkbox = {
        enabled = false,
      },
    },
    keys = {
      { "[oM", function() require("render-markdown").enable() end, desc = "Enable Render Markdown" },
      { "]oM", function() require("render-markdown").disable() end, desc = "Disable Render Markdown" },
    },
  },

  {
    "petertriho/nvim-scrollbar", -- Extensible Neovim Scrollbar
    branch = "refactor/v2", -- TODO: Remove after v2 replaces v1 on main on 2026-11-16
    event = { "BufNewFile", "BufReadPost" },
    dependencies = { "lewis6991/gitsigns.nvim" },
    opts = {
      exclude = {
        buftypes = { "nofile" },
      },
      providers = {
        gitsigns = true,
      },
    },
  },

  --### Search
  {
    "tpope/vim-abolish", -- abolish.vim: easily search for, substitute, and abbreviate multiple variants of a word
    event = "BufReadPost",
  },
  {
    "MagicDuck/grug-far.nvim", -- Find And Replace plugin for neovim
    cmd = { "GrugFar", "GrugFarWithin" },
    opts = { headerMaxWidth = 80 },
  },

  --### Navigation
  {
    "ruanyl/vim-gh-line", -- vim plugin that open the link of current line on github
    ---@module "lazy"
    ---@type LazyKeysSpec[]
    keys = {
      { "<leader>gb", "<Plug>(gh-line-blame)", desc = "Open blame view in browser" },
      { "<leader>gf", "<Plug>(gh-line)", desc = "Open blob view in browser" },
      { "<leader>go", "<Plug>(gh-repo)", desc = "Open in browser" },
      {
        "<leader>gY",
        function() require("utils.git-dir").switch_git_dir() end,
        desc = "Toggle YADM Git Dir",
      },
    },
  },

  --### Session management
  {
    "farmergreg/vim-lastplace", -- Intelligently reopen files at your last edit position in Vim.
    event = "BufReadPre",
  },
  {
    "folke/persistence.nvim",
    event = "BufReadPre",
    opts = { options = vim.opt.sessionoptions:get() },
    ---@module "lazy"
    ---@type LazyKeysSpec[]
    keys = {
      {
        "<leader>qs",
        function() require("persistence").load() end,
        desc = "Restore session",
      },
      {
        "<leader>ql",
        function() require("persistence").load({ last = true }) end,
        desc = "Restore last session",
      },
      {
        "<leader>qd",
        function() require("persistence").stop() end,
        desc = "Don't save current session",
      },
    },
  },

  --### Editor enhancements
  {
    "https://plugins.ejri.dev/mise.nvim",
    cond = function() return vim.g.neovide end, -- Only needed in Neovide
    event = { "BufReadPost", "BufNewFile" },
    opts = {},
  },
  {
    "sitiom/nvim-numbertoggle", -- Neovim plugin to automatically toggle between relative and absolute line numbers.
    event = "BufReadPost",
  },
  {
    "Wansmer/treesj", -- Neovim plugin for splitting/joining blocks of code
    ---@module "lazy"
    ---@type LazyKeysSpec[]
    keys = {
      { "gJ", ":TSJJoin<CR>", desc = "Join into single-line form" },
      { "gS", ":TSJSplit<CR>", desc = "Split into multi-line form" },
    },
    opts = {
      use_default_keymaps = false,
    },
  },
  {
    "tpope/vim-repeat", -- repeat.vim: enable repeating supported plugin maps with '.'
    keys = ".",
    cond = function() return vim.fn.has("nvim-0.13") == 0 end, -- 0.13 repeats via CmdAtom instead
  },
  {
    "nvim-mini/mini.surround",
    version = false,
    event = { "BufReadPre", "BufNewFile" },
    opts = {
      mappings = {
        add = "gsa",
        delete = "gsd",
        find = "gsf",
        find_left = "gsF",
        highlight = "gsh",
        replace = "gsr",
        update_n_lines = "gsn",
      },
    },
    specs = {
      {
        "folke/which-key.nvim",
        opts = {
          ---@module "which-key"
          ---@type wk.Spec
          spec = {
            { "gs", group = "Surround", icon = "" },
          },
        },
      },
    },
  },
  { "tummetott/unimpaired.nvim", event = { "BufReadPre", "BufNewFile" }, opts = {} }, -- LUA port of tpope's famous vim-unimpaired plugin
  { "RaafatTurki/hex.nvim", event = { "BufReadPre", "BufNewFile" }, opts = {} }, -- hex editing done right
  { "guns/xterm-color-table.vim", config = true, cmd = "XtermColorTable" }, -- All 256 xterm colors with their RGB equivalents, right in Vim!


  --### Other
  { "tmux-plugins/vim-tmux", ft = "tmux" }, -- Vim plugin for .tmux.conf
  {
    "tpope/vim-eunuch", -- eunuch.vim: Helpers for UNIX
    cmd = {
      "Remove",
      "Delete",
      "Move",
      "Chmod",
      "Mkdir",
      "Cfind",
      "Clocate",
      "Lfind",
      "Llocate",
      "Wall",
      "SudoWrite",
      "SudoEdit",
    },
  },
  {
    "tpope/vim-sleuth", -- sleuth.vim: Heuristically set buffer options
    event = "BufReadPre",
  },
  { "wakatime/vim-wakatime", lazy = false }, -- WakaTime time tracking for (Neo)Vim
  {
    "tpope/vim-bundler", -- bundler.vim: Lightweight support for Ruby's Bundler
    ft = "ruby",
    cmd = { "Bundle", "Bopen", "Bsplit", "Btabedit" },
  },
  { "tpope/vim-projectionist" },
  { "tpope/vim-rails", ft = "ruby" }, -- rails.vim: Ruby on Rails power tools
  { "bfontaine/Brewfile.vim", ft = "ruby" }, -- Brewfile syntax for Vim
  { "wsdjeg/vim-fetch", lazy = false }, -- Must load at startup to parse file:line arguments

  {
    "iamcco/markdown-preview.nvim", -- markdown preview plugin for (neo)vim
    cmd = { "MarkdownPreviewToggle", "MarkdownPreview", "MarkdownPreviewStop" },
    ft = "markdown",
    cond = function() return vim.env.SSH_CONNECTION == nil end,
    build = function(plugin)
      vim.opt.runtimepath:append(plugin.dir)
      vim.fn["mkdp#util#install"]()
    end,
    init = function()
      vim.g.mkdp_filetypes = { "markdown" }
    end,
  },

  {
    "ruifm/gitlinker.nvim",
    dependencies = "nvim-lua/plenary.nvim",
    ---@module "lazy"
    ---@type LazyKeysSpec[]
    keys = {
      {
        "<leader>gy",
        function()
          require("gitlinker").get_buf_range_url(
            "n",
            { action_callback = require("gitlinker.actions").open_in_browser }
          )
        end,
        mode = "n",
        desc = "Yank Git URL",
        silent = true,
      },
      {
        "<leader>gy",
        function()
          require("gitlinker").get_buf_range_url(
            "v",
            { action_callback = require("gitlinker.actions").open_in_browser }
          )
        end,
        mode = "v",
        desc = "Yank Git URL",
      },
    },
    opts = {
      mappings = nil,
    },
  },
}

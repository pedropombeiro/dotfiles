local function augroup(name) return vim.api.nvim_create_augroup("_" .. name, { clear = true }) end

-- close some filetypes with <q>
vim.api.nvim_create_autocmd("FileType", {
  group = augroup("close_with_q"),
  pattern = {
    "PlenaryTestPopup",
    "help",
    "startuptime",
    "neotest-output",
  },
  callback = function(event)
    vim.bo[event.buf].buflisted = false
    require("which-key").add( ---@type wk.Spec
      { "q", "<Cmd>close<CR>", buffer = event.buf, mode = { "n" }, silent = true, icon = "󰈆" }
    )
  end,
})

-- make it easier to close man-files when opened inline
vim.api.nvim_create_autocmd("FileType", {
  group = augroup("man_unlisted"),
  pattern = { "man" },
  callback = function(event) vim.bo[event.buf].buflisted = false end,
})

-- Set buffer-local CWD to the nearest project root (:bcd).
-- 0.12 has no :bcd; fall back to window-local :lcd.
local cd_cmd = vim.fn.has("nvim-0.13") == 1 and "bcd" or "lcd"
vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
  group = augroup("buffer_root_bcd"),
  callback = function(ev)
    if vim.g.SessionLoad == 1 or vim.bo[ev.buf].buftype ~= "" then return end
    local name = vim.api.nvim_buf_get_name(ev.buf)
    if name == "" or name:match("^%w+://") then return end
    local root = vim.fs.root(ev.buf, { ".git", ".hg", ".svn", "Makefile" })
    if not root then return end
    vim.api.nvim_buf_call(ev.buf, function() vim.cmd[cd_cmd](vim.fn.fnameescape(root)) end)
  end,
})

-- Repeat any edit (including multi-step mappings and plugin actions) via CmdAtom
-- See :help edit-repeat. 0.12 has no CmdAtom; plugins.lua enables vim-repeat there.
if vim.fn.has("nvim-0.13") == 1 then
  local last_edit ---@type vim.event.cmdatom.data?
  vim.api.nvim_create_autocmd("CmdAtom", {
    group = augroup("cmdatom_edit_repeat"),
    callback = function(ev)
      local is_redo_or_undo = ev.data.changed and (ev.data.undoseq or 0) <= (vim.b[ev.buf].maxseq or 0)
      vim.b[ev.buf].maxseq = math.max(vim.b[ev.buf].maxseq or 0, ev.data.undoseq or 0)
      if ev.data.changed and not is_redo_or_undo and ev.data.lhs ~= "." then last_edit = ev.data end
    end,
  })
  vim.keymap.set("n", ".", function()
    -- Multicursors: degrade to builtin "." so edits cascade across all cursors.
    local mc = vim.api.nvim_create_namespace("nvim.multicursor")
    if #vim.api.nvim_buf_get_extmarks(0, mc, 0, -1, { limit = 1 }) > 0 then
      vim.api.nvim_feedkeys(".", "n", false)
      return
    end
    -- CmdAtom is deferred; schedule the replay in case "." follows an edit.
    vim.schedule(function()
      if last_edit then vim.api.nvim_feedkeys(last_edit.keys or last_edit.lhs, last_edit.keys and "n" or "m", false) end
    end)
  end, { desc = "Repeat last edit (CmdAtom)" })
end

-- Validate YADM default template syntax ({% if/else/endif/include %}, {{ yadm.* }})
vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "InsertLeave", "TextChanged" }, {
  group = augroup("yadm_template_diagnostics"),
  pattern = "*##*",
  callback = function(ev) require("utils.yadm-template").check(ev.buf) end,
})

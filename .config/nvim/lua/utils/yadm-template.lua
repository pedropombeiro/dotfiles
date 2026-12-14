local M = {}

local SOURCE = "yadm-template"
local NAMESPACE = vim.api.nvim_create_namespace("yadm_template_diagnostics")

local DEFAULT_TEMPLATE_TOKENS = {
  template = true,
  t = true,
  ["template.default"] = true,
  ["t.default"] = true,
}

local VALID_YADM_VARS = {
  arch = true,
  class = true,
  classes = true,
  distro = true,
  distro_family = true,
  filename = true,
  hostname = true,
  os = true,
  source = true,
  user = true,
}

---@param path string?
---@return boolean
function M.is_default_template(path)
  if not path or path == "" then return false end
  local suffix = path:match("##(.*)$")
  if not suffix then return false end
  for token in suffix:gmatch("[^,]+") do
    if DEFAULT_TEMPLATE_TOKENS[token] then return true end
  end
  return false
end

---@param diags vim.Diagnostic[]
---@param lnum integer 0-indexed line number
---@param col integer 0-indexed start column
---@param end_col integer 0-indexed exclusive end column
---@param severity integer
---@param message string
local function add_diag(diags, lnum, col, end_col, severity, message)
  diags[#diags + 1] = {
    lnum = lnum,
    col = col,
    end_col = math.max(end_col, col + 1),
    severity = severity,
    source = SOURCE,
    message = message,
  }
end

---@param diags vim.Diagnostic[]
---@param lnum integer
---@param line string
local function check_variables(diags, lnum, line)
  local pos = 1
  while true do
    local s = line:find("{{", pos, true)
    if not s then break end

    local e = line:find("}}", s + 2, true)
    if not e then
      local after = line:sub(s + 2):match("^[ \t]*([a-zA-Z0-9_%.]*)") or ""
      if after:match("^yadm") or after:match("^env") then
        add_diag(diags, lnum, s - 1, #line, vim.diagnostic.severity.ERROR, "Unclosed variable tag '{{'")
      end
      break
    end

    local expr = line:sub(s + 2, e - 1):match("^[ \t]*(.-)[ \t]*$")
    local prefix, var = expr:match("^([a-zA-Z0-9_]+)%.([a-zA-Z0-9_]+)$")
    if prefix == "yadm" then
      if not VALID_YADM_VARS[var] then
        add_diag(
          diags,
          lnum,
          s - 1,
          e + 1,
          vim.diagnostic.severity.WARN,
          string.format("Unknown yadm variable 'yadm.%s'", var)
        )
      end
    elseif prefix ~= "env" and (expr:match("^yadm%.") or expr:match("^env%.")) then
      add_diag(
        diags,
        lnum,
        s - 1,
        e + 1,
        vim.diagnostic.severity.WARN,
        string.format("Invalid YADM variable expression '%s'", expr)
      )
    end

    pos = e + 2
  end
end

---@param line string
---@return string
local function diagnose_malformed_directive(line)
  local trimmed = line:gsub("[ \t]+$", "")
  if trimmed ~= line and trimmed:match("%%}$") then
    return "Trailing whitespace after '%}' prevents YADM from recognizing this directive"
  end

  local inner = line:match("{%%(.-)%%}")
  if inner then
    local keyword = inner:match("^[ \t]*([a-zA-Z0-9_]+)")
    if keyword == "elif" then return "YADM default templates do not support 'elif'; use nested 'else' and 'if'" end
    if keyword == "if" and inner:find("'", 1, true) then
      return "YADM 'if' conditions require double quotes around the value"
    end
  end

  local before = line:match("^(.-){%%")
  local after = line:match("%%}(.*)$")
  if (before and before:match("[^ \t]")) or (after and after:match("[^ \t]")) then
    return "YADM template directives must appear on their own line"
  end

  return "Invalid YADM template directive (expected if, else, endif, or include)"
end

---@param lines string[]
---@param filepath? string
---@return vim.Diagnostic[]
function M.diagnose(lines, filepath)
  local diags = {}
  local stack = {}
  local source_dir = filepath and filepath ~= "" and vim.fs.dirname(filepath) or nil

  for i, line in ipairs(lines) do
    local lnum = i - 1
    local open_pos = line:find("{%", 1, true)
    local close_pos = line:find("%}", 1, true)

    if close_pos and (not open_pos or close_pos < open_pos) then
      add_diag(diags, lnum, close_pos - 1, close_pos + 1, vim.diagnostic.severity.ERROR, "Unexpected closing tag '%}'")
    end

    if open_pos then
      local matching_close = line:find("%}", open_pos + 2, true)
      if not matching_close then
        add_diag(diags, lnum, open_pos - 1, #line, vim.diagnostic.severity.ERROR, "Unclosed template tag '{%'")
      else
        local prefix, var =
          line:match('^[ \t]*{%%[ \t]*if[ \t]+([a-z]+)%.([a-zA-Z0-9_]+)[ \t]*[!=]=[ \t]*".*"[ \t]*%%}$')
        if prefix == "yadm" or prefix == "env" then
          stack[#stack + 1] = { lnum = lnum, col = open_pos - 1, end_col = matching_close + 1, has_else = false }
          if prefix == "yadm" and not VALID_YADM_VARS[var] then
            add_diag(
              diags,
              lnum,
              open_pos - 1,
              matching_close + 1,
              vim.diagnostic.severity.WARN,
              string.format("Unknown yadm variable 'yadm.%s'", var)
            )
          end
        elseif line:match("^[ \t]*{%%[ \t]*else[ \t]*%%}$") then
          if #stack == 0 then
            add_diag(
              diags,
              lnum,
              open_pos - 1,
              matching_close + 1,
              vim.diagnostic.severity.ERROR,
              "else without matching if"
            )
          elseif stack[#stack].has_else then
            add_diag(
              diags,
              lnum,
              open_pos - 1,
              matching_close + 1,
              vim.diagnostic.severity.ERROR,
              string.format("Duplicate else for if on line %d", stack[#stack].lnum + 1)
            )
          else
            stack[#stack].has_else = true
          end
        elseif line:match("^[ \t]*{%%[ \t]*endif[ \t]*%%}$") then
          if #stack == 0 then
            add_diag(
              diags,
              lnum,
              open_pos - 1,
              matching_close + 1,
              vim.diagnostic.severity.ERROR,
              "endif without matching if"
            )
          else
            stack[#stack] = nil
          end
        else
          local inc = line:match('^[ \t]*{%%[ \t]*include[ \t]+"([^"]+)"[ \t]*%%}$')
            or line:match('^[ \t]*{%%[ \t]*include[ \t]+([^"]+)[ \t]*%%}$')
          if inc then
            inc = inc:gsub("[ \t]+$", "")
            if source_dir and not inc:find("{{", 1, true) then
              local target = inc:sub(1, 1) == "/" and inc or (source_dir .. "/" .. inc)
              if vim.uv.fs_stat(target) == nil then
                add_diag(
                  diags,
                  lnum,
                  open_pos - 1,
                  matching_close + 1,
                  vim.diagnostic.severity.WARN,
                  string.format("Included file not found: %s", inc)
                )
              end
            end
          else
            add_diag(
              diags,
              lnum,
              open_pos - 1,
              matching_close + 1,
              vim.diagnostic.severity.ERROR,
              diagnose_malformed_directive(line)
            )
          end
        end
      end
    end

    check_variables(diags, lnum, line)
  end

  for _, entry in ipairs(stack) do
    add_diag(
      diags,
      entry.lnum,
      entry.col,
      entry.end_col,
      vim.diagnostic.severity.ERROR,
      "Unterminated 'if' block (missing '{% endif %}')"
    )
  end

  return diags
end

---@param bufnr integer
function M.check(bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local filepath = vim.api.nvim_buf_get_name(bufnr)
  if not M.is_default_template(filepath) then
    vim.diagnostic.reset(NAMESPACE, bufnr)
    return
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  vim.diagnostic.set(NAMESPACE, bufnr, M.diagnose(lines, filepath))
end

return M

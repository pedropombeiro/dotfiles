local jinja_template_tokens = {
  template = true,
  t = true,
  ["template.default"] = true,
  ["t.default"] = true,
  ["template.j2"] = true,
  ["t.j2"] = true,
  ["template.j2cli"] = true,
  ["t.j2cli"] = true,
  ["template.jinja"] = true,
  ["t.jinja"] = true,
  ["template.envtpl"] = true,
  ["t.envtpl"] = true,
}

vim.filetype.add({
  pattern = {
    [".*##.*"] = function(path, bufnr)
      local base_path, suffix = path:match("^(.*)##(.*)$")
      if not base_path then return end

      local is_jinja_template = false
      local explicit_ext
      for token in suffix:gmatch("[^,]+") do
        if jinja_template_tokens[token] then
          is_jinja_template = true
        else
          local ext = token:match("^e%.(.+)$") or token:match("^extension%.(.+)$")
          if ext then explicit_ext = ext end
        end
      end

      local match_opts = { filename = base_path }
      if bufnr and bufnr > 0 and vim.api.nvim_buf_is_valid(bufnr) then match_opts.buf = bufnr end
      local host_ft = vim.filetype.match(match_opts)
      if not host_ft and explicit_ext then
        local fake_name = explicit_ext:sub(1, 1) == "." and explicit_ext or ("file." .. explicit_ext)
        host_ft = vim.filetype.match({ filename = fake_name }) or vim.filetype.match({ filename = explicit_ext })
      end

      if is_jinja_template then return host_ft and ("jinja." .. host_ft) or "jinja" end
      return host_ft
    end,
  },
})

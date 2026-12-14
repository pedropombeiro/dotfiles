-- Run from $HOME: nvim --headless -u NONE -l .config/nvim/tests/yadm-template.lua
dofile(vim.fn.expand("~/.config/nvim/ftdetect/yadm.lua"))
local yadm_template = dofile(vim.fn.expand("~/.config/nvim/lua/utils/yadm-template.lua"))

-- 1. Filetype detection
local ft_cases = {
  { ".config/opencode/AGENTS.md##template", "jinja.markdown" },
  { ".config/opencode/opencode.json##template", "jinja.json" },
  { ".config/opencode/env-protection.json##class.Personal,template", "jinja.json" },
  { ".config/nvim/lua/core/class.lua##template", "jinja.lua" },
  { "plain##template", "jinja" },
  { "script.sh##template.default", "jinja.sh" },
  { "script.sh##t", "jinja.sh" },
  { "script.sh##template.j2", "jinja.sh" },
  { "script.sh##template.esh", "sh" },
  { ".agents/docs/gdkbox-gcp.md##class.Work,extension.md", "markdown" },
  { ".config/git/config-specific##class.NAS,extension..gitconfig", "gitconfig" },
  { ".Brewfile##os.Darwin,class.Personal,extension.Brewfile", "ruby" },
  { ".config/tmux/tmux.platform.conf##os.Darwin", "tmux" },
  { ".config/opencode/plugins/remind-issue-state.js##class.Work", "javascript" },
}

for _, case in ipairs(ft_cases) do
  local got = vim.filetype.match({ filename = case[1] })
  assert(got == case[2], string.format("filetype(%s): expected %s, got %s", case[1], case[2], tostring(got)))
end

-- 2. Default-template filename matching
assert(yadm_template.is_default_template("AGENTS.md##template"))
assert(yadm_template.is_default_template("env-protection.json##class.Personal,template"))
assert(yadm_template.is_default_template("foo.conf##t"))
assert(yadm_template.is_default_template("foo.conf##os.Linux,template.default"))
assert(not yadm_template.is_default_template("foo.conf##template.j2"))
assert(not yadm_template.is_default_template("foo.conf##template.esh"))
assert(not yadm_template.is_default_template("foo.conf##os.Darwin"))
assert(not yadm_template.is_default_template("foo.conf"))

-- 3. Diagnostics
local function expect_diags(lines, expected, filepath)
  local diags = yadm_template.diagnose(lines, filepath)
  assert(
    #diags == #expected,
    string.format("expected %d diagnostics, got %d:\n%s", #expected, #diags, vim.inspect(diags))
  )
  for idx, exp in ipairs(expected) do
    local d = diags[idx]
    assert(d.lnum == exp.lnum, string.format("diag[%d] lnum: expected %d, got %d", idx, exp.lnum, d.lnum))
    assert(d.severity == exp.severity, string.format("diag[%d] severity mismatch", idx))
    assert(
      d.message:find(exp.pattern, 1, true) ~= nil,
      string.format("diag[%d] message %q did not contain %q", idx, d.message, exp.pattern)
    )
  end
end

local ERR = vim.diagnostic.severity.ERROR
local WARN = vim.diagnostic.severity.WARN

-- Valid nested blocks and variables
expect_diags({
  '{% if yadm.class == "Work" %}',
  '  {% if yadm.os != "Linux" %}',
  '    path = "{{ env.HOME }}/{{ yadm.os }}"',
  "  {% else %}",
  '    path = "{{ yadm.hostname }}"',
  "  {% endif %}",
  "{% endif %}",
}, {})

-- Unclosed if reports on exact opening line
expect_diags({
  "header",
  '{% if yadm.class == "Work" %}',
  "body",
}, {
  { lnum = 1, severity = ERR, pattern = "Unterminated 'if' block" },
})

-- Stray else, duplicate else, stray endif
expect_diags({
  "{% else %}",
  '{% if yadm.os == "Darwin" %}',
  "{% else %}",
  "{% else %}",
  "{% endif %}",
  "{% endif %}",
}, {
  { lnum = 0, severity = ERR, pattern = "else without matching if" },
  { lnum = 3, severity = ERR, pattern = "Duplicate else for if on line 2" },
  { lnum = 5, severity = ERR, pattern = "endif without matching if" },
})

-- Malformed directives (elif, single quotes, trailing space, inline, unclosed tag)
expect_diags({
  '{% elif yadm.os == "Linux" %}',
  "{% if yadm.os == 'Darwin' %}",
  "{% endif %} ",
  'prefix {% if yadm.os == "Darwin" %}',
  '{% if yadm.os == "Darwin"',
  "stray %}",
}, {
  { lnum = 0, severity = ERR, pattern = "do not support 'elif'" },
  { lnum = 1, severity = ERR, pattern = "double quotes" },
  { lnum = 2, severity = ERR, pattern = "Trailing whitespace" },
  { lnum = 3, severity = ERR, pattern = "on their own line" },
  { lnum = 4, severity = ERR, pattern = "Unclosed template tag" },
  { lnum = 5, severity = ERR, pattern = "Unexpected closing tag" },
})

-- Variables: unknown yadm var and unclosed {{; nested JSON }} does not false-positive
expect_diags({
  '{ "nested": { "ok": true }}',
  'val = "{{ yadm.bogus }}"',
  'val = "{{ yadm.os',
  '{% if yadm.nope == "x" %}',
  "{% endif %}",
}, {
  { lnum = 1, severity = WARN, pattern = "Unknown yadm variable 'yadm.bogus'" },
  { lnum = 2, severity = ERR, pattern = "Unclosed variable tag" },
  { lnum = 3, severity = WARN, pattern = "Unknown yadm variable 'yadm.nope'" },
})

-- Include file check (existing vs missing)
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
vim.fn.writefile({ "extra" }, root .. "/present.extra")
expect_diags({
  '{% include "present.extra" %}',
  '{% include "missing.extra" %}',
}, {
  { lnum = 1, severity = WARN, pattern = "Included file not found: missing.extra" },
}, root .. "/config##template")
vim.fn.delete(root, "rf")

-- 4. Smoke test all tracked ##template files in $HOME
local real_templates = {
  ".config/nvim/lua/core/class.lua##template",
  ".config/opencode/AGENTS.md##template",
  ".config/opencode/env-protection.json##class.Personal,template",
  ".config/opencode/opencode-notifier.json##os.Darwin,template",
  ".config/opencode/opencode.json##template",
}
for _, rel in ipairs(real_templates) do
  local full = vim.fn.expand("~/" .. rel)
  local lines = vim.fn.readfile(full)
  local diags = yadm_template.diagnose(lines, full)
  assert(#diags == 0, string.format("unexpected diagnostics in %s:\n%s", rel, vim.inspect(diags)))
end

print("YADM template tests passed")

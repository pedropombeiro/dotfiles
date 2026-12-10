-- Cmd+Shift+V: paste a clipboard URL as a rich link (HTML <a href> with the
-- page's <title> as the text) instead of the raw URL. The title fetch runs via
-- hs.http.asyncGet so Hammerspoon never blocks, and a 5s timer caps the wait
-- the way the previous blocking `curl --max-time 5` did.
local log = hs.logger.new("pastelink", "info")

hs.hotkey.bind({ "cmd", "shift" }, "v", function()
  local clipboard = hs.pasteboard.getContents()
  local url = clipboard and clipboard:match("^%s*(.-)%s*$")
  if not url or not url:match("^https?://") then
    log.i("clipboard is not a plain-text URL, passing Cmd+V through: " .. tostring(clipboard))
    hs.eventtap.keyStroke({ "cmd" }, "v")
    return
  end

  -- Snapshot before the fetch: the user may copy something else while the
  -- page loads, and the restore below must not discard that newer copy.
  local original = hs.pasteboard.readAllData()

  local function codepoint(text, base)
    local n = tonumber(text, base)
    -- Lua's utf8.char encodes anything up to 0x7FFFFFFF, including invalid
    -- UTF-8 (5-6 byte sequences, surrogates); only pass valid scalars on.
    if not n or n < 0 or n > 0x10FFFF or (n >= 0xD800 and n <= 0xDFFF) then return nil end
    return utf8.char(n)
  end

  local function extractTitle(body)
    if type(body) ~= "string" then return nil end
    return body:match("<title[^>]->([^<]*)</title>")
  end

  local done = false
  local function pasteRichLink(title)
    if done then return end
    done = true
    if not title or #title == 0 then title = url end
    title = title
      :gsub("&amp;", "&")
      :gsub("&lt;", "<")
      :gsub("&gt;", ">")
      :gsub("&quot;", '"')
      :gsub("&#(%d+);", function(n) return codepoint(n, 10) end)
      :gsub("&#x(%x+);", function(n) return codepoint(n, 16) end)

    local firstPart = title:match("^(.-)%s*·") or title
    firstPart = firstPart:gsub("^%s+", ""):gsub("%s+$", "")

    -- LibreOffice's HTML import rejects bare <a> fragments and falls back to
    -- the plain-text flavor, so wrap the anchor in a minimal document.
    -- WebKit-based apps accept either form.
    local html = string.format(
      "<!DOCTYPE html><html><head><meta charset='utf-8'></head><body><a href='%s'>%s</a></body></html>",
      url,
      firstPart
    )

    -- Abort if the clipboard changed while the page was loading: pasting now
    -- would clobber it, and the restore would then discard it.
    if hs.pasteboard.getContents() ~= clipboard then
      log.i("clipboard changed during fetch, aborting paste")
      return
    end

    hs.pasteboard.clearContents()
    hs.pasteboard.writeDataForUTI("public.html", html)
    hs.pasteboard.writeDataForUTI("public.utf8-plain-text", firstPart, true)

    -- Paste the rich link, then restore the original pasteboard
    hs.eventtap.keyStroke({ "cmd" }, "v")
    log.i("pasted rich link: " .. firstPart)
    hs.timer.doAfter(0.5, function()
      hs.pasteboard.writeAllData(original)
      log.i("pasteboard restored")
    end)
  end

  hs.http.asyncGet(url, nil, function(status, body)
    local title = extractTitle(body)
    if status < 0 then log.w("title fetch failed (status " .. tostring(status) .. "): " .. tostring(body)) end
    log.i("fetched " .. url .. " status=" .. tostring(status) .. " title=" .. tostring(title))
    pasteRichLink(title)
  end)

  hs.timer.doAfter(5, function()
    log.w("title fetch timed out, using the URL as the link text")
    pasteRichLink(nil)
  end)
end)

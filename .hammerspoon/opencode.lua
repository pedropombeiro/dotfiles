local M = {}

local log = hs.logger.new("opencode", "info")
local navigator = os.getenv("HOME") .. "/.local/bin/opencode-goto-waiting"
local tmux = "/opt/homebrew/bin/tmux"
local desktopBundleID = "ai.opencode.desktop"

M._tasks = {}
M._desktopCursor = nil

-- Runs a command asynchronously, retaining the task so it is not collected.
-- `arguments` defaults to an empty table: hs.task.new rejects a nil third argument.
local function run(launchPath, arguments, callback)
  local task
  task = hs.task.new(launchPath, function(exitCode, stdOut, stdErr)
    M._tasks[task] = nil
    if callback then callback(exitCode, stdOut, stdErr) end
  end, arguments or {})

  if not task then
    log.e("could not start " .. launchPath)
    return false
  end

  M._tasks[task] = true
  task:start()
  return true
end

local function playNoWaitingSound() run("/usr/bin/afplay", { "/System/Library/Sounds/Tink.aiff" }) end

local function shortenDirectory(dir)
  if not dir or dir == "" then return "" end
  local home = os.getenv("HOME")
  if home and home ~= "" then
    if dir == home then
      return "~"
    elseif dir:sub(1, #home + 1) == home .. "/" then
      return "~" .. dir:sub(#home + 1)
    end
  end
  return dir
end

local function isValidSessionID(sessionID) return type(sessionID) == "string" and sessionID:match("^ses[%w_-]+$") ~= nil end

local function desktopInstalled()
  -- pathForBundleID returns "" (not nil) when no app has this bundle ID.
  local path = hs.application.pathForBundleID(desktopBundleID)
  return type(path) == "string" and path ~= ""
end

local function parseOrphanedSessions(stdOut)
  local sessions = {}
  for line in (stdOut or ""):gmatch("[^\r\n]+") do
    local title, dir, sessionID = line:match("^([^|]*)|([^|]*)|([^|]*)$")
    if title then table.insert(sessions, { title = title, dir = dir, sessionID = sessionID }) end
  end
  return sessions
end

local function formatOrphanedSessions(sessions)
  local lines = {}
  for _, session in ipairs(sessions) do
    local label = session.title ~= "" and session.title or session.sessionID
    local shortDir = shortenDirectory(session.dir)
    if shortDir ~= "" then
      table.insert(lines, string.format("%s (%s)", label, shortDir))
    else
      table.insert(lines, label)
    end
  end
  return table.concat(lines, "\n")
end

local function pickDesktopSession(sessions)
  local valid = {}
  for _, session in ipairs(sessions) do
    if isValidSessionID(session.sessionID) then table.insert(valid, session) end
  end
  if #valid == 0 then return nil end

  local targetIndex = 1
  for i, session in ipairs(valid) do
    if session.sessionID == M._desktopCursor then
      targetIndex = (i % #valid) + 1
      break
    end
  end

  local target = valid[targetIndex]
  M._desktopCursor = target.sessionID
  return target
end

-- Opens a session in OpenCode Desktop via its opencode://session/<id> deep link,
-- launching the app automatically if it is installed but not running.
function M.openInDesktop(sessionID)
  if not isValidSessionID(sessionID) then return false end
  if not desktopInstalled() then return false end

  local url = "opencode://session/" .. sessionID
  log.i("opening in OpenCode Desktop: " .. url)
  local ok = hs.urlevent.openURLWithBundle(url, desktopBundleID)
  if not ok then
    log.e("failed to open OpenCode Desktop URL: " .. url)
    return false
  end

  local app = hs.application.get(desktopBundleID)
  if app then app:activate() end
  return true
end

local function focusTTY(tty)
  local script = string.format(
    [[
      tell application "iTerm2"
        repeat with w in windows
          repeat with t in tabs of w
            repeat with s in sessions of t
              if tty of s is %q then
                select w
                select t
                select s
                return "ok"
              end if
            end repeat
          end repeat
        end repeat
      end tell
      return "not found"
    ]],
    tty
  )
  local success, result = hs.osascript.applescript(script)
  if not success then log.e("failed to focus iTerm2 tab: " .. tostring(result)) end
  return success and result == "ok"
end

function M.activateTTY(tty)
  if tty and tty ~= "" then focusTTY(tty) end
  local app = hs.application.find("iTerm2")
  if app then app:activate() end
end

-- Selects a tmux pane and activates the iTerm2 tab whose client displays it.
-- `pane_tty` is the pane's own pty, not a terminal tab, so resolve `client_tty`
-- from the client attached to the pane's session instead.
function M.activatePane(pane)
  if not pane or pane == "" then
    M.activateTTY()
    return
  end

  run(tmux, { "select-window", "-t", pane }, function()
    run(tmux, { "select-pane", "-t", pane }, function()
      run(tmux, { "display-message", "-t", pane, "-p", "#{client_tty}" }, function(exitCode, stdOut)
        local tty = exitCode == 0 and stdOut:gsub("%s+$", "") or ""
        if tty == "" then log.i("no client_tty for pane " .. pane) end
        M.activateTTY(tty)
      end)
    end)
  end)
end

-- Brings a session's tab forward through its opencode-tmux-indicator socket, then
-- focuses the pane. Every TUI in a directory can host the same session as a tab, so
-- focusing the pane alone may leave a different session in front. When no tmux pane
-- or socket is provided, falls back to OpenCode Desktop via its deep link.
function M.activateSession(pane, socket, sessionID)
  local validSession = isValidSessionID(sessionID)
  local validSocket = type(socket) == "string" and hs.fs.attributes(socket, "mode") == "socket"
  if validSession and validSocket then
    local started = run("/usr/bin/curl", {
      "--silent",
      "--fail",
      "--max-time",
      "2",
      "--unix-socket",
      socket,
      "-X",
      "POST",
      "http://localhost/select/" .. sessionID,
    }, function(exitCode, stdOut)
      if exitCode ~= 0 or stdOut:gsub("%s+$", "") ~= "true" then
        log.i("could not select session " .. sessionID .. " (exit " .. exitCode .. ")")
      end
      M.activatePane(pane)
    end)

    if not started then M.activatePane(pane) end
    return
  end

  if pane and pane ~= "" then
    M.activatePane(pane)
    return
  end

  if validSession and M.openInDesktop(sessionID) then return end

  M.activateTTY()
end

function M.selectWaiting()
  local started = run(navigator, nil, function(exitCode, stdOut, stdErr)
    if exitCode == 0 then
      log.i("selected " .. stdOut:gsub("%s+$", ""))
      M.activateTTY(stdOut:match("^([^|]+)|"))
    elseif exitCode == 3 then
      hs.alert.show("No OpenCode session waiting", 1)
      playNoWaitingSound()
    elseif exitCode == 4 then
      hs.alert.show("tmux is not running", 1)
    elseif exitCode == 6 then
      local sessions = parseOrphanedSessions(stdOut)
      local target = pickDesktopSession(sessions)
      if target and M.openInDesktop(target.sessionID) then
        log.i("selected in OpenCode Desktop: " .. target.sessionID)
        return
      end

      local summary = formatOrphanedSessions(sessions)
      if summary == "" then summary = stdOut:gsub("%s+$", "") end
      log.i("orphaned waiting sessions:\n" .. summary)
      hs.alert.show("OpenCode waiting (no TUI open):\n" .. summary, 4)
      playNoWaitingSound()
    else
      log.e("navigator failed (" .. exitCode .. "): " .. stdErr)
      hs.alert.show("Unable to select OpenCode session", 1)
    end
  end)

  if not started then hs.alert.show("Unable to start OpenCode navigator", 1) end
end

return M

type Spawn = (cmd: string[], options?: { stdout?: "ignore"; stderr?: "ignore" }) => unknown

// Opens a URL in the desktop browser. False means there was no browser to
// send it to, such as a TUI over SSH, so the caller can show the URL instead.
export function openURL(url: string, spawn: Spawn = (cmd, options) => Bun.spawn(cmd, options)): boolean {
  const open = process.platform === "darwin" ? "open" : process.platform === "linux" ? "xdg-open" : undefined
  if (!url || !open) return false
  try {
    spawn([open, url], { stdout: "ignore", stderr: "ignore" })
    return true
  } catch {
    return false
  }
}

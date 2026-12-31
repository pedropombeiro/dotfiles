# Tool Usage

Search scoping to tracked files, the shell tool's `workdir` contract, recovery
from file-tool failures, base64 payloads in MCP tool calls, large-image read
failures and the OCR fallback, in-place edit verification, and Google Sheets
data imports.

## Scope searches to tracked files

For code or config in tracked git files, use `git ls-files` and `git grep`
first, even when a dedicated search tool is one call away. This overrides the
harness default of preferring dedicated tools over shell commands: ripgrep
walks untracked and ignored-boundary paths that `git grep` cannot reach, and
repo trees often contain large application-data or dependency directories that
a recursive search walks needlessly. The local example is the Container repo's
`data/` directories, which hold service application data that recursive
searches should never walk. A direct read of a known file beats any search.

The same applies to the yadm-managed dotfiles worktree: use `yadm ls-files`,
`yadm grep`, and `yadm list`, since plain `git ls-files` in `$HOME` fails
without yadm's `GIT_DIR` setup, and the home directory holds large untracked
trees that only track-aware search avoids.

Never search the whole filesystem, such as `find /`: it is slow on hosts with
large storage trees, and it is almost never the right first move. When unsure
whether the target files are tracked, start with `git ls-files` and `git grep`
anyway; they are fast, and an empty result still narrows the search. Only fall
back to untracked-aware tools after that result comes up empty or the files are
known to be untracked. When a `find`-style walk is the right tool, prefer `fd`
(mise-managed, respects `.gitignore` by default) over `find`, and scope it to a
known directory.

## Shell tool `workdir` is per-call

The shell tool applies `workdir` to the one call that sets it. It does not
persist to later calls. The tool output does not echo the directory the
command ran in, so a call that runs in the wrong directory stays invisible
until an error surfaces.

Four sessions in December 2026 (agent-friction#105, #125, #148, #158) lost
about 45 retries to commands that ran in the wrong directory. The recorded
tool calls in `~/.local/share/opencode/opencode.db` (`session_part`) show
one cause in all four: the failing calls did not send `workdir`, while the
model reported that they did. Calls that sent `workdir` always ran in the
requested directory, including `background: true` calls, on OpenCode 2.4.1.

- Set `workdir` on every call whose result depends on the directory:
  builds, module tests, and git operations. Retries need it again.
- When output suggests the wrong directory, re-send the call once with
  `workdir` set, and check the recorded call input in the database when in
  doubt. agent-friction#158 re-sent `workdir` six times in a row; the
  recorded inputs show the parameter was never present. After one failed
  retry, stop re-sending `workdir` and switch to the leading `cd` form.
- For commands where a wrong directory is costly, such as commits, start
  the command string with `cd <dir> &&`. That form does not depend on a
  separate parameter the model can omit.

## Truncated file-tool arguments

If a large file operation fails with a JSON parse error and visibly incomplete
arguments, inspect the file before retrying. Split the operation at section
boundaries using the available file-editing tool, then check the complete result.
Keep harness-specific workarounds here rather than copying them into project docs.

## Large images in the read tool

The read tool can reject a valid large image with "the image data is empty or
not valid base64". The message hides the real cause, which is image size.
Verified 2026-12-27 on OpenCode 2.6.7: a 16.4 MB PNG (2288x1370) fails and a
138 KB JPEG at 1400 px reads fine. Downscale first with
`sips -Z 1400 -s format jpeg -s formatOptions 80 <src> --out <dst>`, then read
the result. Do not conclude that the attachment is corrupt
([agent-friction#301](https://github.com/pedropombeiro/agent-friction/issues/301),
upstream [anomalyco/opencode#76623](https://github.com/anomalyco/opencode/issues/76623)).

Size is not the only trigger. On 2026-12-30 on macOS the read tool rejected a
240 KB PNG and two sips-reencoded JPEGs (209 KB and 63 KB) that `file`
confirmed valid ([agent-friction#343](https://github.com/pedropombeiro/agent-friction/issues/343)).
When the read tool rejects an image after one downscale attempt, stop retrying
and OCR the text: `tesseract <file> - --psm 6`. It extracted a UI screenshot
cleanly. tesseract is not installed on the NAS.

## Base64 payloads in MCP tool calls

MCP file-upload tools, such as the gdrive `create_file` and
`upload_file_revision` tools, accept binary content only as a base64 string
parameter. The model copies the base64 into the tool call. Splitting the
base64 into chunks and copying each chunk by hand corrupts the payload. The
server then returns an opaque 400 "Request contains an invalid argument" with
no encoding hint ([agent-friction#296](https://github.com/pedropombeiro/agent-friction/issues/296)).

Use this procedure for every binary upload:

1. Write the base64 as one line: `base64 -i <file> | tr -d '\n' > <file>.b64`.
2. Read the `.b64` file in a single `read` call.
3. Copy the base64 verbatim into one tool-call parameter. Never split it into
   chunks for hand transcription.
4. If the upload returns a 400, decode the sent base64. Compare `shasum -a 256`
   of the decoded bytes with the checksum of the source file. Re-copy the
   payload when the checksums differ. Change other parameters only after the
   checksums match.

## Preserve non-ASCII characters

Use the available file-editing tool for replacements rather than `sed -i`.
Inspect the diff for unrelated changes. If glyphs render ambiguously, compare the
affected bytes with `hexdump -C` against the pre-edit content. Restore damaged
characters from that content rather than retyping lookalike glyphs.

## Verify in-place edits by reading the file

On 2026-12-31 a session on this QNAP host reported that `sed -i` exited 0
without changing the file, and that `grep`, `diff`, and `cut` pipelines
returned empty output even when the files contained matches
([agent-friction#346](https://github.com/pedropombeiro/agent-friction/issues/346)).
GNU sed 4.10 (`/opt/bin/sed`) applied the same edits normally that day, so the
failure did not reproduce. The cause is unknown; treat the report as real,
because an edit believed to have landed may not have landed.

- Prefer the read/edit/write file tools for file changes.
- When shell text tools are needed, redirect stdout to a new file
  (`sed ... in > out`) instead of `sed -i`.
- Verify every edit by reading the result file directly. Do not verify a
  `sed -i` edit with a diff pipeline: both sides can fail the same way.

## JS-only sites need the in-app browser

`webfetch` returns a "browser with JavaScript required" notice on JS-rendered
sites such as fedlex.admin.ch; the body never contains the content. Fixes, in
order:

1. In-app browser: load the `browser` skill; open the tab, wait for the anchor
   text, then `evaluate` `document.body.innerText` and slice the article.
   Verified 2026-12-27 on LPP art. 13a/14/37. Caveats: footnote markers merge
   into article numbers in innerText ("Art. 13a37"), and `?version=<date>`
   appeared to be ignored (the 2023-12-31 page served post-2024 text).
2. RO amendment PDFs: fetch the filestore PDF (`/filestore/`
   `fedlex.data.admin.ch/eli/oc/<RO year>/<RO num>/<lang>/pdf-a/<slug>.pdf`)
   and extract with `pdftotext -layout` (verified on RAVS RO 2023 506). The
   consolidated-text routes (`/eli/cc/.../fr/pdf` and the filestore slug)
   return HTML, not a PDF - use the browser for those.
3. Mirrors (juriup.ch, legi-stat) truncate long tables (RAVS art. 56bis cut at
   the 2-year row); websearch snippets surface article text but not tables.

Reproduction and evidence: [agent-friction#304](https://github.com/pedropombeiro/agent-friction/issues/304).

## Google Sheets data imports

GOOGLEFINANCE and IMPORTXML do not behave like a local curl probe.

GOOGLEFINANCE ([agent-friction#341](https://github.com/pedropombeiro/agent-friction/issues/341)):

- The exchange prefix goes first: `AMS:IWDA` works. The `IWDA:AMS` suffix form
  returns #N/A.
- A bare ticker resolves to an arbitrary line: bare `IWDA` returned a different
  listing than `AMS:IWDA`, and bare `S600` returned an LSE GBX pence line.
  Probe the ticker, compare it with the Google Finance page price, and check the
  returned currency before you accept a line.
- Only AMS/LON pages are server-rendered, so title checks cannot validate
  SIX/GER tickers. Probe in the sheet instead.

IMPORTXML ([agent-friction#342](https://github.com/pedropombeiro/agent-friction/issues/342)):

- A curl 200 from this host does not prove that IMPORTXML can read the source.
  Google's fetcher uses a different user agent and gets bot-blocked pages
  (#REF!). jmbullion.com and tradingeconomics.com returned 200 to curl but
  failed in the sheet; apmex.com, goldprice.org, moneymetals.com, and
  bullionbypost.co.uk returned 403 to curl; businessinsider.com renders the
  price only in JS.
- Test every source in a scratch cell before you write the real formula.
- Kitco works for precious-metals prices:
  `=REGEXEXTRACT(IMPORTXML("https://www.kitco.com/market/", "//script[@id='__NEXT_DATA__']"), "(?s)""symbol"":""AG"".*?""bid"":([0-9.]+)")`.

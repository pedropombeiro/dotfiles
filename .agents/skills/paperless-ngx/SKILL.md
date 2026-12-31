---
name: paperless-ngx
description: "Search, read, upload, and organize documents in the user's self-hosted Paperless-ngx archive through the REST API with curl and an API token. Use when asked to find, read, file, tag, or bulk-edit documents in Paperless. Not for deleting documents or emptying the trash."
version: 1.1.0
license: MIT
compatibility: opencode
metadata:
  author: pedropombeiro
  audience: general
---

# Paperless-ngx

Talk to the self-hosted Paperless-ngx REST API with `curl`. One API token
authenticates every call. The skill never deletes documents.

## When to use

- The user asks to find, read, file, tag, or bulk-edit documents in Paperless.
- Another skill needs the OCR text of an archived document.

## When not to use

- The user asks to delete documents or empty the trash. Do that in the web UI.
- The base URL file or the token file is missing. See Setup.

## Setup

- Base URL: `~/.config/paperless-ngx/url`. One line, no secret.
- Token: `~/.config/opencode/secrets/paperless-ngx-token`, mode 600. The user
  creates it in the web UI under My Profile, then API Auth Token. Never read,
  create, or print this file.
- If either file is missing, ask the user to create it. Do not guess the URL.

## Call pattern

```sh
curl -s -H "Authorization: Token $(cat ~/.config/opencode/secrets/paperless-ngx-token)" \
  "$(cat ~/.config/paperless-ngx/url)/api/documents/?query=invoice"
```

The token enters only through command substitution. Never echo it, never run
`printenv`, and never put the value in command text.

## Endpoints

| Task | Call |
| --- | --- |
| Search | `GET /api/documents/?query=<text>`; also `text`, `title_search`, `page`, `page_size`. Field filters are Django-style (`correspondent__id=<id>`), see below |
| Read OCR text | `GET /api/documents/{id}/`; the `content` field holds the latest text |
| Upload | `POST /api/documents/post_document/`, multipart `document=@file`, plus optional `title`, `tags`, `correspondent`, `document_type` ids. The body is the consume-task UUID as a JSON-quoted string |
| Upload status | Best-effort only: `GET /api/tasks/{uuid}/`. Completed consume tasks are deleted from the task API soon after success, so a 404 `{"detail": ...}` or a null `.status` there does not mean failure. Verify completion in the document list: `GET /api/documents/?query=<title-stem>`, retrying briefly (consume can take a minute or two); the new document may miss `title_search` until consume ends |
| Taxonomy | `GET /api/tags/`, `GET /api/correspondents/`, `GET /api/document_types/` |
| Edit one document | `PATCH /api/documents/{id}/` with a JSON body; tags and correspondents take id lists |
| Bulk edit | The API has no bulk endpoint. Loop `PATCH` over a list the user approved |

Use `jq` to trim fields, and `page_size=1` for probes. Keep responses small.

## Filters and full sweeps

- Field filters are Django-style: `correspondent__id=1`, `tag__id=4`,
  `document_type__id=2`, `created__year=2026`. A bare `correspondent=1` is
  silently ignored and returns the whole archive without an error. `__isnull`
  on many-to-many fields (`tags__isnull=true`) is ignored the same way. Verify
  any filter with `page_size=1` and `.count` before paging through results; to
  find untagged documents, sweep the archive at `page_size=100` and filter
  locally.
- Trash state lives in `deleted_at` (timestamp; `null` = active). There is no
  `is_trashed` field in the document serializer, and `is_trashed=true/false`
  and `deleted_at__isnull=true/false` are silently ignored (count unchanged).
  To verify a trashing took effect, check `deleted_at` on the doc, or grep the
  raw list pages for `"deleted_at":"[^"]*"`; that works even when `jq` cannot
  parse the page.
- Every document edit enqueues one `update_document_in_llm_index` task (LLM
  search index). A few hundred edits in one session backlog a single-concurrency
  worker for hours and delay UI bulk operations (trash/delete) behind it. The
  broker is the `PAPERLESS_REDIS` instance (shared valkey, db0), queue list
  `celery`; `unacked`/`unacked_index` are the redelivery pool. To unblock:
  `LREM` the LLM entries (huge messages resist LREM; the worker processes them
  anyway), then let fetched bulk tasks run. Plan bulk sessions accordingly.
- To sweep everything one institution filed, filter by correspondent, not by
  keyword: `query=viac` misses docs that never spell the name and catches
  incidental mentions from other correspondents. Get the id and its
  `document_count` from `GET /api/correspondents/`, then page at `page_size=100`
  and check the row count matches `document_count`. Example, every document of
  one bank: `GET /api/documents/?correspondent__id=7&page_size=100`.
- Auto-generated titles can be opaque (e.g. `21V-L0I-3TB`); classify by a
  content probe, not the title.
- Broker and bank statements are titled by document type
  (`Monthly_Statement.<id>.<ym>`, `Activity Statement`), not by institution
  name; the institution name sits in the statement body, not the title. A
  search by institution name can return only legal disclosures and a false
  "no statements" result. Search by statement-type terms or account-number
  patterns (`U\d+`).
- Trim OCR text with `jq -r '.content[:600]'`. Do not pipe content through
  `head -c` in a command that names the token file: the env-protection guard
  refuses it as a possible secret dump.
- List rows include `content`: one paged sweep at `page_size=100` reads the
  archive-wide OCR text. Quality and length audits need one sweep, not
  thousands of per-document GETs. Reserve `GET /api/documents/{id}/` for
  reading a single document.
- A document's `content` can carry raw control characters from OCR (strictly
  invalid JSON), so `jq` may fail on some bodies, list pages included
  ("Invalid string: control characters..."). A parse failure is not a write
  failure: verify writes with the HTTP status
  (`-o /dev/null -w '%{http_code}'`), which works even when `jq` cannot parse
  the page. If `jq` fails on a document, record its id - it is evidence of a
  Paperless serialization bug.

## Tagging conventions

- Person tags mark the person the document *relates to*, not the name the
  document comes under. Example: a medical bill under Pedro's name that pays
  for Mariana's treatment is tagged `Mariana`.

## Re-run OCR

- The effective OCR mode is the `mode` field of `GET /api/config/`
  (`.results[0].mode`) when set, otherwise the server environment
  `PAPERLESS_OCR_MODE` (its name appears in `externally_configured_variables`
  when set). Modes: `auto` keeps an existing text layer untouched, `redo` and
  `force` re-OCR, `off` disables OCR.
- Under `auto`, reprocess does nothing to documents that already carry a text
  layer (scans with embedded text, e.g. CamScanner uploads). Re-OCR needs
  `redo`: set `mode` with `PATCH /api/config/` (admin permission), or change
  `PAPERLESS_OCR_MODE` in the service compose and recreate it. Restore the
  original mode afterwards. The reprocess request has no per-call mode field.
- `POST /api/documents/reprocess/` with `{"documents": [<id>, ...]}` returns
  `{"result": "OK", "task_id": ...}`: queued, not done. The parent task
  finishes in about a second; the per-document `reprocess_document` tasks run
  afterwards.
- Recreating the container (e.g. to flip `PAPERLESS_OCR_MODE`) can drop its
  Traefik registration: on 2026-12-30 the docker provider (via
  docker-socket-proxy) skipped the recreated container and a test container
  with the same labels, and the proxy's `/containers/json` intermittently
  returned one container. Restarting traefik and docker-socket-proxy restored
  the provider; the root cause stayed unknown, because the proxy logs rotate
  within minutes and are not shipped to Loki. The compose docker labels are
  the canonical route again (`paperless@docker`); the temporary file rule
  `compose/traefik/rules/docs.yml` is removed. After any recreate, probe the
  public URL and the Traefik router list (`:8080/api/http/routers` from
  inside the container) before reporting the service up; a 404 during the
  first minutes after a recreate is normal Traefik re-registration. If the
  router still does not appear, add a file-rule router to
  `http://docs_webserver:8000` as the fallback and tell the user.
- Check completion with
  `GET /api/tasks/?task_type=reprocess_document&is_complete=false` (poll until
  the count is 0), then confirm the `content` length changed in the document
  list. Never treat the bulk task result as proof of re-OCR.
- Re-OCR does not fix every scan: dithered JBIG2 scans can come out as noise
  even under `redo`. `content` is writable via `PATCH`, so for docs whose OCR
  stays garbage, render the pages (`pdftoppm -jpeg -r 150`, then downscale with
  `sips`, because the image reader rejects raw pdftoppm PNG/JPEG), transcribe them
  with vision, and `PATCH {"content": ..., "title": ...}`. The harness image
  reader accepts sips-reencoded JPEGs only.
- Scans can be stored rotated (content sideways) and orientation can be mixed
  page by page. Render every page and check orientation before upload; fix
  with `qpdf --rotate` (per page when mixed), then
  `magick -density 300 -fuzz 20% -trim +repage` to drop the white margins.
  Verify the fixed render before POSTing.
- For archive-wide orientation audits, tesseract OSD (`--psm 0`) on page-1
  previews works at 200 dpi, but its 180-degree reads on sparse pages are
  often false positives (confidence near 0). Visually confirm each flagged
  page before fixing; only act on confirmed rotations.
- After uploading or patching a fresh doc, re-check `created`,
  `correspondent`, and `tags` minutes later: the ingestion/LLM pipeline can
  rewrite them after the fact (observed: `created` reset from a misprinted
  period line, correspondent auto-set, Inbox tag dropped). Re-patch if wrong.

## Rules

- Never call DELETE and never empty the trash.
- Before a bulk edit: print the target document list, get the user OK, then
  loop the patches.
- Writes prompt through the harness permissions (`curl -X`, `-F`, `--json`
  ask). The skill adds no allow rules.
- After an upload, verify the document landed via the document list (title search)
  before you report the document as filed. Do not gate on `/api/tasks/{uuid}/`
  polling: completed tasks are deleted from the task API, so `.status` stays null
  and the poll loop burns its iterations.
- Upload one document per POST. Verify the previous document landed (title
  search) before you send the next POST. A batch loop can silently drop
  documents, and a retry consumed late creates a duplicate.
- After consume, verify the classifier fields against the document itself:
  compare `created_date` with the document's own effective date (title,
  footer, table rows) and `document_type` with its title and text. Consume
  picks dates from any text it finds (transitional notes, case citations)
  and can assign the wrong type. When a field is wrong, PATCH it
  (`{"created": "YYYY-MM-DD"}`, `{"document_type": <id>}`) and tell the user
  what you corrected.

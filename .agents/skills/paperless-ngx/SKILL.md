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
| Search | `GET /api/documents/?query=<text>`; also `text`, `title_search`, `page`, `page_size` |
| Read OCR text | `GET /api/documents/{id}/`; the `content` field holds the latest text |
| Upload | `POST /api/documents/post_document/`, multipart `document=@file`, plus optional `title`, `tags`, `correspondent`, `document_type` ids. The body is the consume-task UUID as a plain string |
| Upload status | `GET /api/tasks/{uuid}/`; poll until it reports success or failure. The new document may miss `title_search` until consume ends; check the document list instead |
| Taxonomy | `GET /api/tags/`, `GET /api/correspondents/`, `GET /api/document_types/` |
| Edit one document | `PATCH /api/documents/{id}/` with a JSON body; tags and correspondents take id lists |
| Bulk edit | The API has no bulk endpoint. Loop `PATCH` over a list the user approved |

Use `jq` to trim fields, and `page_size=1` for probes. Keep responses small.

## Rules

- Never call DELETE and never empty the trash.
- Before a bulk edit: print the target document list, get the user OK, then
  loop the patches.
- Writes prompt through the harness permissions (`curl -X`, `-F`, `--json`
  ask). The skill adds no allow rules.
- After an upload, poll the consume task before you report the document as
  filed.
- After consume, verify the classifier fields against the document itself:
  compare `created_date` with the document's own effective date (title,
  footer, table rows) and `document_type` with its title and text. Consume
  picks dates from any text it finds (transitional notes, case citations)
  and can assign the wrong type. When a field is wrong, PATCH it
  (`{"created": "YYYY-MM-DD"}`, `{"document_type": <id>}`) and tell the user
  what you corrected.

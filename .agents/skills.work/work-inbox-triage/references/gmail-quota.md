# Gmail quota workflow

Follow the `gws` skill for authentication and Discovery command syntax. This workflow does not authorize mail changes.

## Collect the minimum evidence

1. List mail with `gws gmail users messages list`. Set `maxResults` to 500 and follow every page token. Deduplicate
   thread IDs before fetching threads. A message list contains IDs, not enough evidence to classify a message.
2. Fetch each candidate with `gws gmail users threads get` and `format: "metadata"`. Check all its unread message IDs,
   labels, and order. A search filter limits which messages you can change, not which unread messages you must check.
   Do not mark a later message as read if an earlier unread message is outside the authorized write scope.
3. Use headers and snippets to classify messages only when they contain enough evidence. Fetch each missing body
   with `gws gmail users messages get` and `format: "full"`. If three or more missing bodies need inspection,
   use one `threads get` with `format: "full"` instead. If that read shows changed unread IDs, use the new state.
   Reuse results already fetched in this run. Report threads you could not fully inspect and leave them unchanged.

## Pace requests

- Use a single Gmail request queue. Track the last 60 seconds of estimated units, including failed attempts.
  Keep the queue below 4,500 units per 60 seconds to leave room under the documented 6,000-unit user limit.
  Use a lower budget if the project enforces a lower limit. See the
  [Gmail API quotas](https://developers.google.com/workspace/gmail/api/reference/quota).
- Budget 1 unit per `getProfile`, 5 per `messages.list` or `messages.modify`, 2 per `history.list`, 20 per minimal or metadata
  `messages.get` or per `messages.trash`, 40 per minimal or metadata `threads.get`, 60 per full `messages.get`,
  120 per full `threads.get`, and 50 per `messages.batchModify`.
- On a rate limit, pause the queue. Honor `Retry-After` if present. Otherwise use exponential backoff with jitter.
  Retry only requests that still need a result. Stop after three retries and report the affected threads.
  For a write with an uncertain result, check live labels before trying it again.

## Reuse a recent preview

- Before listing unread mail, get the authenticated account and its `historyId` with `gws gmail users getProfile`.
  Store the completed preview in `${XDG_CACHE_HOME:-$HOME/.cache}/work-inbox-triage/preview.json`.
  Use mode `0700` for the directory and `0600` for the file. Replace the file atomically. Store the creation time,
  account, scope, rule version, start `historyId` as a string, and ordered unread message IDs per inspected thread.
  Use a digest of this reference and `SKILL.md` as the rule version. Store candidate actions, short reason codes,
  and any GitLab IDs needed for rechecks. Do not store bodies, subjects, or credentials.
- On a later preview or authorized apply, return to the live unread list. Reuse evidence only within the same
  account, scope, and rule version. Discard cache entries after one hour or if invalid. Use `gws gmail users history list`
  with `startHistoryId` to identify touched threads. Follow all pages without filtering by event type or label.
  Read `threadId` from the messages in `messagesAdded`, `messagesDeleted`, `labelsAdded`, and `labelsRemoved`.
  Invalidate every touched thread. If history is incomplete, returns HTTP 404, or does not identify a changed
  thread, use a fresh scan instead. Do not advance the saved checkpoint past the start of a scan.
- Read a thread normally if the live unread list contains an in-scope ID the cache did not classify. Do not reuse
  cached decisions for a thread that the previous preview could not fully inspect.
- On apply, recheck the ordered unread IDs across each affected thread with `format: "minimal"` immediately
  before writing. Reclassify a thread if the IDs or relevant labels changed. Check dependent GitLab facts and
  time-sensitive decisions again. Apply can reuse evidence only for an action the current request authorizes.
  Remove the saved plan after apply.

## Apply and verify

- For up to 10 eligible messages, use `messages.modify` in oldest-first order within each thread. Check the returned
  ID and labels. For more than 10, use `batchModify` with exact eligible IDs and `removeLabelIds: ["UNREAD"]`.
  Keep a thread's entire eligible prefix in one batch. If a prefix exceeds the batch limit, use ordered individual
  writes for that thread. Do not include messages selected for Trash in a mark-as-read batch.

  ```sh
  gws gmail users messages batchModify --params '{"userId":"me"}' \
    --json '{"ids":["MESSAGE_ID_1","MESSAGE_ID_2"],"removeLabelIds":["UNREAD"]}'
  ```

- `batchModify` accepts up to 1,000 IDs and returns no per-message results. After a batch, paginate an unscoped
  live `is:unread` message list with `includeSpamTrash: true`. Verify the selected IDs are absent from that list.
  If a batch fails or verification is incomplete, stop writes in affected threads and report unconfirmed results.
  Do not count a message still in the unread list as read.
- Use `messages.trash` by message ID for eligible pipeline notifications. Check the returned ID and `TRASH` label.

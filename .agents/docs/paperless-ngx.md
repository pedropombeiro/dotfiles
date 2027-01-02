# Paperless-ngx

The Paperless archive holds **official PDFs only**: bank/broker statements, invoices, tax
documents. Screenshots, chat pastes, and other non-official captures do NOT belong in the
archive (user rule, 2027-01-02). When a source exists only as a screenshot (e.g. a bank portal
view before the formal statement issues), cite it as a user paste in the import/docs and
reconcile against the formal statement when it lands.

Access: REST API via the paperless-ngx skill (base URL `~/.config/paperless-ngx/url`, token
`~/.config/opencode/secrets/paperless-ngx-token`). The skill forbids API deletes; removals
happen in the web UI.

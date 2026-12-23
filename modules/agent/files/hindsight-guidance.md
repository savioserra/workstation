# Hindsight memory

This machine keeps long-term memory in Hindsight. Each Git repository has its own
bank; work outside a repository shares one fallback bank. Use it without being
asked:

- Before planning: `hindsight_search_pages` for the goal, then
  `hindsight_read_page` on the top hits, so the plan builds on what was already
  decided instead of re-deriving or re-litigating it.
- Before changing behaviour, writing a test or committing: search for the
  decision, convention or initiative the change has to honour.
- When pages are too shallow to explain why: `hindsight_reflect`. If it fails,
  carry on with search and read.
- Once a plan is approved, before writing code: `hindsight_capture_initiative`;
  call it again with the page id when scope or rationale changes.
- When memory disagrees with the code, the code is the present. Record what is
  true now with `hindsight_ingest_document` titled "Correction: <topic>".
- Durable findings worth keeping past this session: `hindsight_ingest_document`.

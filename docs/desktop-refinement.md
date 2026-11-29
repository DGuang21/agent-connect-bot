# Desktop refinement — 2026-11-28

## Conversation reading and composer follow-up

- Replies without an explicit final-answer phase now stay in their original order between compact execution groups. A trailing tool completion no longer hides Kimi's reply. Explicit Codex final answers retain their execution recap. Direct AI uses the same message renderer.
- Tool details separate input and result, show a command/path summary, and use a selectable native text view with bounded height. Kimi's structured `input` field is decoded alongside streamed `input_text`; full copy remains available when display is capped.
- Code blocks have basic syntax coloring, horizontal scrolling, wrap, expand, copy and preview. Input and reading widths align; attachments, Skill and MCP have labeled controls, with model and permission controls on the other side.
- Previous/next-question controls jump through the loaded conversation. Search supports returning to a message and putting a previous prompt back into the focused editor. Slash and Skill panels open above the composer, with filtering and keyboard selection.
- Model labels use existing conversation metadata when supplied. No usage-history scan or new metadata request was added.

Verification for this follow-up: 93 protocol tests, lint, TypeScript checking and standalone Swift transcript tests pass. The installed Release UI was checked against existing Kimi and Codex conversations: connected switching, question navigation, prompt reuse/focus, slash filtering, keyboard model-panel selection, and Kimi tool input/result tabs. No new task was sent. One older Kimi image artifact returned HTTP 404 because the remote file no longer exists; successful image preview is not claimed by this check.

## Scope

Native macOS UI, existing Codex authorizations and paired devices. No iPhone work. Usage enrichment never reads conversation history, replays turns, or parses logs. Normal opening of an existing test chat is used only for UI verification.

## Changes

- A warm paper-white chat canvas, coordinated dark colors, soft violet user messages, clearer selected rows and comfortable reading spacing. Existing official icons stay small and fixed-size.
- `⌘F` searches all conversations. The header control / `⌘\` collapses the conversation list for focused reading. Browsing another sidebar category restores the list. Existing flat model selection, attachments, Skills, Plan, Goal and context indicator remain available according to Agent capabilities.
- Device snapshot bursts coalesce for 80 ms; unchanged events do not re-publish. Inbox read flags update once per batch, instead of once per row. Date parsing has a bounded shared cache; path labels no longer probe the filesystem. Native pane hosts survive ordinary model updates.
- Completed Markdown paragraphs are cached with count/cost limits. Message grouping is calculated when messages change, and unchanged reply views use equality checks.
- Statistics use lazy sections; reactor animation pauses when offscreen, when the application is inactive, or when Reduce Motion is enabled. Sidebar statistics no longer subscribes to an unused live total.
- Hidden / minimized statistics also suspend chart aggregation and local-summary polling. Incoming protocol records remain collected and saved. An explicit first page opening still loads even if macOS has not activated the application; chart recomputation coalesces counter batches for 150 ms. The unused live headline aggregate no longer runs on the main thread for every usage event.
- Fixed a reproducible 100% CPU chat-layout loop: a lazy bottom marker's appear/disappear callbacks alternated the auto-follow flag. Both Agent and direct AI chats now track native user-scroll notifications, preserving follow and return-to-latest without lifecycle-driven updates.

## Verification

- 70 TypeScript tests, lint and typecheck pass.
- Native statistics selftest and Release signing pass.
- Native desktop selftest verifies equivalent date ordering, grouping and attachment display. 1,000 fixture rows sorted three times: previous date parsing 17,362.9 ms, bounded cache 176.5 ms on this machine. This is a focused benchmark, not an end-to-end chat-load claim.
- Installed UI: 656 indexed conversations / 7 online Agents, existing Codex test chat opens, focus layout switches, flat model list opens and `⌘F` filters correctly.
- Existing authorization succeeds against Codex V2 for both paired Macs; see `native-usage-protocols.md` for endpoint evidence and the limits of real Token splits.

## Runtime measurements

Installed Release build, 656 indexed conversations and 7 online Agents, without sending a new test task:

| Scenario | Observation |
| --- | --- |
| Before: opening the existing Codex acceptance chat | Reproduced a persistent 100% CPU layout loop and UI inspection timeout |
| After: same chat, connected and idle | 0.08 CPU seconds over 14.245 wall seconds, approximately 0.56% of one core; physical footprint 138.6 MiB, peak 166.8 MiB |
| Final installed build: loaded statistics, then minimized | 0.02 CPU seconds over 14.037 seconds, approximately 0.14% of one core; physical footprint 175.9 MiB, peak since launch 342.3 MiB. Connections remain alive; no UI inspection during the sample |
| Dark statistics with reactor visible, during refresh | 2.20 CPU seconds over 14.107 seconds, approximately 15.6%; footprint 198.4 MiB, peak 343.0 MiB. This includes refresh and rendering, not a steady-state background sample |
| Synthetic date-sort benchmark | 17,362.9 ms → 176.5 ms for the same 1,000 rows and three sorts |

`ps` cumulative CPU time deltas determine averages, rather than a single instantaneous percentage. Memory is the macOS sample report's physical footprint, not compressed/resident RSS. Before/after runtime traces are in ignored `build/research/desktop-*.sample.txt` and `desktop-perf-*.json`.

After the final summary-diff change, an 18.276 s sample used 1.09 CPU seconds (5.96%) with statistics displayed; physical footprint was 284.4 MiB and peak 315.6 MiB. The installed bundle and tested Release binary have matching build timestamps. Background / minimized statistics now pause local polling and resume on activation; Agent connections remain alive.

The final statistics change also diffs authoritative summary rows before publishing: a metadata-only WAL change no longer removes and re-adds all records, or starts duplicate full aggregations. Live Token changes still update the UI. The current observation is bounded; it does not prove the absence of every long-term memory leak.

Final native selftest repeat: 11,643.5 ms → 131.4 ms, identical ordering and passing grouping/attachment checks.

The final minimized sample is recorded in `build/research/desktop-perf-minimized-final.json` and `desktop-minimized-final.sample.txt`. Earlier background-focus experiments are not used as the final idle result because the automation did not reliably transfer application activation. Initial statistics loading in a non-active window was separately verified and fixed before the final sample. This final Release build passes the statistics selftest and strict signature verification; lint and typecheck were also rerun successfully.

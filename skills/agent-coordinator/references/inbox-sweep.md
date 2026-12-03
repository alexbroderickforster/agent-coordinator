# Never drop a message: open asks, a recurring sweep, a streaming watcher

A coordinator that misses a message is worse than a slow one: the asker waits, assumes a HOLD, or goes ahead without a GO. Three layers keep every message answered.

## 1. Open asks: read is not answered

`inbox-watch.sh` copies every delivered mailbox message to `mail/open/`. It stays there until it is answered:
- `coordinator-reply.sh <id> ...` removes it automatically;
- a message answered another way (SendMessage, `cmux-deliver.sh`, a PR comment), or one that needs no reply (an FYI), is closed by hand: `open-asks.sh close <id> "answered by SendMessage"`. The reason goes to `mail/open-closed.log`;
- `open-asks.sh close-acks` closes messages that are only `ACK GO-...` lines (the ledger already recorded them).

While any open ask is older than `COORD_OPEN_MIN` minutes (default 20), the watcher prints an `UNANSWERED` block and wakes you, then repeats every `COORD_OPEN_MIN` minutes. `open-asks.sh` (no arguments) lists them, oldest first, with ages.

Close or archive ONLY the exact id you just handled. A glob (`mv mail/inbox/2026*.md read/`) once archived two unread questions along with the ACK it was aimed at, and they stalled for hours.

Read the watcher's FULL output every time. One wake-up can carry many messages; `| tail -50` once hid four of them for an hour. Count `=== MAILBOX` lines first.

## 2. A recurring sweep: the backstop that doesn't depend on memory

`inbox-watch.sh` is one-shot: it exits on the first message (so you are woken) and must be re-armed by hand. During a long, busy stretch with the owner, a coordinator WILL forget to re-arm it. In one case 40 messages sat for about 90 minutes while the coordinator was deep in a conversation.

So don't rely on re-arming alone. Schedule a recurring sweep that runs whether or not you remember:
- In Claude Code, create a recurring scheduled prompt (`CronCreate`, or `/loop`) every ~10 minutes that says: "Sweep the coordinator inbox: run `open-asks.sh`, read any `mail/inbox/*.md`, answer or close each, and re-arm `inbox-watch.sh` (or the streaming monitor) if it isn't running."
- Session-scoped schedules die with the session. **First thing after any restart, resume or compaction: check the schedule exists** (`CronList`) and recreate it if not. Put that step in your takeover checklist.
- Elsewhere, any scheduler that can poke the coordinator's terminal (cron + `cmux-deliver.sh`, a tmux hook) does the same job.

## 3. A streaming watcher: immediacy

The sweep bounds the worst case at ~10 minutes; for immediacy, also stream. In Claude Code, the `Monitor` tool on the inbox directory (or on `inbox-watch.sh` run in a loop) delivers each new file as it lands, without exiting. If your harness has no streaming monitor, keep using the one-shot `inbox-watch.sh` with `run_in_background` and re-arm it every time it exits.

Rules that still apply:
- start a watcher only with the tool's own background mode, never with a trailing `&` (a shell-detached watcher's wake-ups never reach the session; the guard hook denies it);
- run it alone, with no pipe or redirect (a watcher whose output went to `/dev/null` woke the coordinator with nothing to read);
- give it a background timeout longer than its own loop.

## After any restart

1. Check the recurring sweep exists; recreate it if not.
2. Start (or re-arm) the streaming watcher.
3. Run `open-asks.sh` and answer everything older than a few minutes before taking new work.

#!/bin/bash
# Coordinator side: run in the BACKGROUND. Exits (so the coordinator is
# re-invoked) as soon as a new message arrives, printing it:
#   - local mailbox: $COORD_DIR/mail/inbox/*.md (from ask-coordinator.sh)
#   - optional GitHub issue: set COORD_GH_ISSUE="owner/repo#123" to also watch
#     new comments there (for agents on OTHER machines). Needs `gh`.
#   - GO ledger (if go-ledger.sh sits next to this script): a message saying
#     "ACK <go-id>" marks that GO received; a GO with no ACK after
#     COORD_STALE_MIN minutes (default 10) prints a STALE-GO line and wakes you
#     (repeated every COORD_RENAG_MIN minutes, default 30, until ACK or cancel).
#   - open asks: every delivered message is copied to mail/open/ and stays
#     there until coordinator-reply.sh answers it or `open-asks.sh close <id>`
#     closes it (FYIs, ACKs, replies sent another way). While any is older
#     than COORD_OPEN_MIN minutes (default 20) it prints an UNANSWERED block
#     and wakes you, repeating every COORD_OPEN_MIN minutes. Read is not
#     answered: this is what stops a message from being silently dropped.
# Exits quietly after ~100 minutes; re-arm it. A one-shot watcher re-armed by
# hand WILL be forgotten during long busy stretches: back it with a recurring
# sweep (see references/inbox-sweep.md).
# Usage: inbox-watch.sh [SINCE_ISO]   (SINCE applies to GitHub comments; default now)
HERE=$(cd "$(dirname "$0")" && pwd)
DIR=${COORD_DIR:-$HERE}
LEDGER_SH="$HERE/go-ledger.sh"
[ -x "$LEDGER_SH" ] || LEDGER_SH=""
SINCE=${1:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
mkdir -p "$DIR/mail/inbox/read" "$DIR/mail/open"
DEADLINE=$(( $(date +%s) + 6000 ))
while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  FOUND=0
  for f in "$DIR"/mail/inbox/*.md; do
    [ -e "$f" ] || continue
    echo "=== MAILBOX $(basename "$f" .md)"; cat "$f"; echo
    [ -n "$LEDGER_SH" ] && COORD_DIR="$DIR" "$LEDGER_SH" scan "$f"
    cp "$f" "$DIR/mail/open/" 2>/dev/null   # stays OPEN until coordinator-reply.sh or open-asks.sh close <id>
    mv "$f" "$DIR/mail/inbox/read/"
    FOUND=1
  done
  # Open asks: delivered but not yet replied to or closed. Re-wake every
  # COORD_OPEN_MIN minutes (default 20) while any is older than that.
  OPEN_MIN=${COORD_OPEN_MIN:-20}
  OPEN_DUE=""
  for o in "$DIR"/mail/open/*.md; do
    [ -e "$o" ] || continue
    nag="${o%.md}.nag"
    if [ -n "$(find "$o" -mmin +"$OPEN_MIN" 2>/dev/null)" ] && { [ ! -e "$nag" ] || [ -n "$(find "$nag" -mmin +"$OPEN_MIN" 2>/dev/null)" ]; }; then
      OPEN_DUE="$OPEN_DUE
OPEN-ASK $(basename "$o" .md) from: $(sed -n 's/^from: //p' "$o" | head -1) :: $(sed -n '5,$p' "$o" | tr '\n' ' ' | cut -c1-160)"
      touch "$nag"
    fi
  done
  if [ -n "$OPEN_DUE" ]; then
    echo "=== UNANSWERED (reply with coordinator-reply.sh, or close FYIs: ./open-asks.sh close <id> [why])$OPEN_DUE"
    FOUND=1
  fi
  if [ -n "${COORD_GH_ISSUE:-}" ]; then
    REPO=${COORD_GH_ISSUE%#*}; NUM=${COORD_GH_ISSUE#*#}
    NEW=$(gh api "repos/$REPO/issues/$NUM/comments?since=$SINCE&per_page=50" \
          -q ".[] | select(.created_at > \"$SINCE\") | \"=== GITHUB \(.html_url)\nfrom: \(.user.login)\nsent: \(.created_at)\n\n\(.body)\n\"" 2>/dev/null)
    if [ -n "$NEW" ]; then
      echo "$NEW"
      [ -n "$LEDGER_SH" ] && printf '%s\n' "$NEW" | COORD_DIR="$DIR" "$LEDGER_SH" scan -
      LAST=$(gh api "repos/$REPO/issues/$NUM/comments?since=$SINCE&per_page=50" -q '[.[].created_at] | max' 2>/dev/null)
      echo "RESUME_SINCE=$LAST"
      FOUND=1
    fi
  fi
  if [ -n "$LEDGER_SH" ]; then
    STALE=$(COORD_DIR="$DIR" "$LEDGER_SH" stale 2>/dev/null)
    if [ -n "$STALE" ]; then echo "$STALE"; FOUND=1; fi
  fi
  [ "$FOUND" = 1 ] && exit 0
  sleep 15
done
echo "QUIET: no messages (re-arm: inbox-watch.sh $SINCE)"

#!/bin/bash
# Open asks = mailbox messages delivered to the coordinator that have not been
# answered yet. inbox-watch.sh copies each delivered message to mail/open/;
# coordinator-reply.sh removes it when the coordinator replies. Messages
# answered another way (SendMessage, cmux-deliver, a PR comment) or that need
# no reply (FYI, ACK) are closed here, with a reason, so nothing is dropped
# silently.
#   open-asks.sh                     list open asks, oldest first, with age
#   open-asks.sh close <id> [why]    close one (logged to mail/open-closed.log)
#   open-asks.sh close-acks          close every open message that is only an
#                                    "ACK GO-..." line
# Archive or close ONLY the exact id you just handled; never glob-close.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
DIR=${COORD_DIR:-$HERE}
OPEN="$DIR/mail/open"
mkdir -p "$OPEN"
mtime() { stat -f %m "$1" 2>/dev/null || stat -c %Y "$1"; }   # BSD, then GNU
log_close() { printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2" >> "$DIR/mail/open-closed.log"; }
case "${1:-list}" in
  list)
    now=$(date +%s)
    for o in "$OPEN"/*.md; do
      [ -e "$o" ] || continue
      printf '%s\t%s\n' "$(mtime "$o")" "$o"
    done | sort -n | while IFS=$'\t' read -r t o; do
      printf '%4sm  %s  from: %s :: %s\n' "$(( (now - t) / 60 ))" "$(basename "$o" .md)" \
        "$(sed -n 's/^from: //p' "$o" | head -1)" "$(sed -n '5,$p' "$o" | tr '\n' ' ' | cut -c1-140)"
    done
    ;;
  close)
    id=${2:?id required}; why=${3:-closed}
    case "$id" in */*|*..*|"") echo "bad id: $id" >&2; exit 2;; esac
    if [ -e "$OPEN/$id.md" ]; then
      rm -f "$OPEN/$id.md" "$OPEN/$id.nag"
      log_close "$id" "$why"
      echo "closed $id"
    else
      echo "not open: $id" >&2; exit 1
    fi
    ;;
  close-acks)
    for o in "$OPEN"/*.md; do
      [ -e "$o" ] || continue
      body=$(sed -n '5,$p' "$o" | tr -s ' \n' ' ' | sed 's/^ //;s/ $//')
      if printf '%s' "$body" | grep -Eq '^(ACK|Ack|ack)[ :]+(GO|HOLD)-[A-Za-z0-9._#:/-]+\.?$'; then
        id=$(basename "$o" .md); rm -f "$o" "${o%.md}.nag"
        log_close "$id" "auto: bare ACK"
        echo "closed $id (bare ACK)"
      fi
    done
    ;;
  *) echo "usage: open-asks.sh [list | close <id> [why] | close-acks]" >&2; exit 2;;
esac

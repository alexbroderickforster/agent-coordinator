#!/bin/bash
# merge-guard.sh <PR> <exact-head-sha> [owner/repo]
# Run it right before EVERY merge, and merge only on exit 0. It never merges
# anything itself.
#
# Exit 0 ONLY when it is safe to merge PR at exactly that head:
#   - the PR head still equals <sha>; the PR is open and not a draft
#   - at least SETTLE seconds (default 45) have passed since the guard started:
#     runs triggered by "ready for review" take a few seconds to register, and
#     `gh pr checks --watch` can return before they exist
#   - every workflow run for that commit is completed with success / skipped /
#     neutral, and every check on the PR is pass / skipping
#   - every suite that a changed path REQUIRES (merge-guard.rules) actually ran
#     and passed on this head: "skipping" is not enough there, because a
#     force-push while the PR was a draft can leave path-filtered jobs skipped
#     on the head you are about to merge
# Waits (polling every 30 s, up to MAX_WAIT seconds, default 3600) while runs
# are pending. Exit 1 = a failure seen; 2 = still pending at timeout, or usage.
#
# Run it in the FOREGROUND (with a long enough tool timeout), or in the
# background WITHOUT a pipe, and read its whole output. A backgrounded
# `merge-guard.sh ... | tail` has produced an empty output file with exit 0.
#
# Required suites: optional file merge-guard.rules next to this script (or
# $MERGE_GUARD_RULES), one rule per line, TAB-separated:
#   <path ERE>  <exclude ERE or ->  <check name>[|<check name>...]
# e.g.
#   ^(app/|\.github/workflows/test-app\.yml)	^app/.*\.md$	app unit tests|app db suites
# A check also matches when it is reported through a reusable workflow as
# "<job> / <check name>". Lines starting with # are comments.
set -u
PR="${1:-}"; SHA="${2:-}"; REPO="${3:-}"
SETTLE="${SETTLE:-45}"; MAX_WAIT="${MAX_WAIT:-3600}"
HERE=$(cd "$(dirname "$0")" && pwd)
RULES="${MERGE_GUARD_RULES:-$HERE/merge-guard.rules}"
[ -n "$PR" ] && [ ${#SHA} -eq 40 ] || { echo "usage: merge-guard.sh <PR> <40-char-sha> [owner/repo]"; exit 2; }
if [ -z "$REPO" ]; then
  REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null) || { echo "GUARD: no repo given and \`gh repo view\` failed"; exit 2; }
fi
start=$(date +%s)
sleep "$SETTLE"
while :; do
  info=$(gh pr view "$PR" -R "$REPO" --json headRefOid,state,isDraft -q '[.headRefOid,.state,(.isDraft|tostring)]|@tsv') || { echo "GUARD: cannot read PR"; exit 2; }
  read -r head state draft <<<"$info"
  [ "$head" = "$SHA" ] || { echo "GUARD FAIL: head moved ($head != $SHA)"; exit 1; }
  [ "$state" = "OPEN" ] && [ "$draft" = "false" ] || { echo "GUARD FAIL: state=$state draft=$draft"; exit 1; }
  runs=$(gh run list -R "$REPO" --commit "$SHA" --limit 50 --json status,conclusion,name -q '.[]|[.name,.status,(.conclusion//"")]|@tsv') || { echo "GUARD: cannot list runs"; exit 2; }
  checks=$(gh pr checks "$PR" -R "$REPO" 2>/dev/null | awk -F'\t' '{print $1"\t"$2}')
  bad=$(printf '%s\n' "$runs" | awk -F'\t' 'NF && $2=="completed" && $3!="success" && $3!="skipped" && $3!="neutral"')
  badc=$(printf '%s\n' "$checks" | awk -F'\t' 'NF && $2!="pass" && $2!="skipping" && $2!="pending"')
  pend=$(printf '%s\n' "$runs" | awk -F'\t' 'NF && $2!="completed"'; printf '%s\n' "$checks" | awk -F'\t' 'NF && $2=="pending"')
  if [ -n "$bad$badc" ]; then echo "GUARD FAIL:"; printf '%s\n%s\n' "$bad" "$badc" | sed '/^$/d'; exit 1; fi
  if [ -z "$(printf '%s' "$pend" | tr -d '[:space:]')" ]; then
    if [ -r "$RULES" ]; then
      files=$(gh pr diff "$PR" -R "$REPO" --name-only) || { echo "GUARD: cannot read PR files"; exit 2; }
      need=""
      while IFS=$'\t' read -r pat excl names; do
        case "$pat" in ''|'#'*) continue;; esac
        [ -n "${names:-}" ] || { echo "GUARD: bad rule line in $RULES (want 3 TAB-separated fields)"; exit 2; }
        hit=$(printf '%s\n' "$files" | grep -E -- "$pat")
        [ "$excl" != "-" ] && [ -n "$excl" ] && hit=$(printf '%s\n' "$hit" | grep -v -E -- "$excl")
        [ -n "$hit" ] && need="$need$names|"
      done < "$RULES"
      req=()
      [ -n "$need" ] && IFS='|' read -ra req <<<"$need"
      for r in ${req[@]+"${req[@]}"}; do   # bash 3.2 + set -u safe on an empty array
        r="$(echo "$r" | sed 's/^ *//;s/ *$//')"; [ -z "$r" ] && continue
        st=$(printf '%s\n' "$checks" | awk -F'\t' -v n="$r" '$1==n || substr($1,length($1)-length(n)-2)==(" / " n) {print $2}' | sort -u | tr '\n' ' ')
        [ "$(echo "$st" | tr -d ' ')" = "pass" ] || { echo "GUARD FAIL: required suite '$r' did not pass on this head (state: ${st:-absent})"; exit 1; }
      done
    fi
    echo "GUARD OK: $PR @ $SHA: $(printf '%s\n' "$runs" | sed '/^$/d' | wc -l | tr -d ' ') run(s) completed, no pending checks"; exit 0
  fi
  [ $(( $(date +%s) - start )) -ge "$MAX_WAIT" ] && { echo "GUARD TIMEOUT: still pending:"; printf '%s\n' "$pend" | sed '/^$/d'; exit 2; }
  sleep 30
done

# Gate checklist

Read production yourself for each item. "The requester said so" is not verification. The commands are Google Cloud Run examples; use the same checks on any platform.

## Make it enforceable, not just agreed
The coordinator is a process; it only stops agents that ask. Agents that don't (a teammate's, a forgotten checkout, a CI job) are stopped only by guards in the deploy path itself. Recommend these to the owner for every service several people deploy:
- **Deploy only from CI on merged main.** Remove or restrict local deploy credentials, so the host refuses manual or CLI deploys where it can.
- **Freshness check in deploy scripts:** refuse to deploy when HEAD is behind origin/main or the tree is dirty, with an explicit override flag.
- **Build stamp:** each deploy publishes its commit, and whether CI built it, at a known URL (e.g. `/build.json`). Monitoring alerts when live isn't a CI build of main.
- **Smoke checks on the pages that matter** (pricing, checkout, key pages), so a rollback-by-stale-deploy pages someone within minutes.
A guard added to the repo doesn't protect checkouts that predate it. Server-side restrictions do.

## Every request must contain
1. What changes, which service/job/data, and why (issue/PR link).
2. What else ships: commits between the live revision's source and the build (`git log <live-sha>..<new-sha> -- <service path>`).
3. Current live state and the rollback (revision name, image digest or flag value).
4. Verification plan: smoke tests, counts, before/after diff.
5. For a merge: which agent wrote it (Claude or Codex), so the judge comes from the other vendor.
If any is missing, ask; don't guess.

## Before GO on a merge: independent judge
Agents grade their own work too kindly. For a PR that needs it, give no merge GO until a judge from the OTHER vendor has read it (Claude-authored PR -> Codex judge; Codex-authored PR -> Claude judge).
- [ ] `judge.sh scope <PR>`. REQUIRED when the PR touches money, auth/access/grants, email or Slack sends, privacy, DB migrations, or deploy config, changes more than 500 lines, or ADDS lock, cache, memoization or transaction code anywhere (a path-only rule never sees a lock added to an ordinary file). Docs-only PRs are exempt. Otherwise the judge is optional. Tune the patterns in `coordinator.conf` (`JUDGE_RISK_RE`, `JUDGE_CODE_RE`); auth, order and access match only as a word or path segment.
- [ ] Know the author's vendor: PRs all carry the owner's login, so ask the requester or look it up in `sessions.map`; never guess from the author field.
- [ ] The judge gets the spec (linked issues) and the diff, **never the author's PR description or summary**: `judge.sh packet <PR>`.
- [ ] If the project enables the preflight gate, use its reviewed checker/profile pins. Codex validation is automatic; for an in-session reviewer run `judge.sh preflight <PR>` and attach the exact-head summary first (`preflight-gate.md`). A packet preview alone is not validation.
- [ ] Codex judge: `judge.sh codex <PR>` (read-only sandbox on a throwaway worktree of the PR head; about 1-3 minutes). Claude judge: hand the packet to a review-model subagent inside the coordinator session. Don't use `claude -p` if an API key is in the environment: it bills the API.
- [ ] Check every verdict strictly: `judge.sh verdict <PR> <file>` (exit 0 PASS / PASS-WITH-NITS, 1 BLOCK, 2 HOLD). No single valid `VERDICT:` line, a failed Codex run, or a missing `PRIOR <n>: FIXED|UNFIXED` answer is a HOLD, not a pass. A PASS with a prior P1/P2 still UNFIXED is a HOLD.
- [ ] Round 2 and later: `judge.sh packet` / `codex` put every finding not yet answered FIXED at the top of the next packet, round after round, so nothing drops out because a later round didn't mention it. Rounds are ordered by file name (`pr<N>-<vendor>-r<k>.md`), never by mtime.
- [ ] Verdict BLOCK: no GO; send the findings to the author. PASS-WITH-NITS: the author fixes them or says why not. PASS: log it.
- [ ] The fix for each accepted P1/P2 carries a ratchet (a test that fails on the old behaviour) or a written why-not (`ratchets.md`). Otherwise HOLD the merge GO.
- [ ] Optional: `judge.sh status <PR> <file>` prints (never runs) the `gh api` command that posts the verdict as a commit status on the exact head SHA. Enforce it through your merge GO rather than branch protection, so the owner is never blocked.
- [ ] Log the verdict with the GO (`go-ledger.sh add ... "judge: PASS (codex)"`). Posting it on the PR is optional and outward-facing.
- [ ] A new head commit after the verdict needs a fresh judge if it changes non-test code.
- [ ] PRs that change process-wide caches, locks or other concurrency need a cold-start concurrency test before merge: a fresh process on production-like CPU limits, many concurrent requests at cold caches, every request answered. Review and single-instance probes miss carrier-pinning hangs (lesson: virtual threads plus `synchronized` around blocking work froze a 1-vCPU instance).
- [ ] Judges run one at a time, as ONE sequential chain; never several pgrep-based waiters.
- [ ] Right before the merge: `merge-guard.sh <PR> <exact-head-sha>` exits 0 (head unchanged, ready, all runs for that head green, path-required suites actually ran). A moved head in a merge-commit stack is approved only if its parents are exactly the previously approved heads.
- [ ] Known-failing test cells assert their exact failure; an "allowed" cell that fails differently, or passes unexpectedly, fails the suite.

## Before GO on a deploy / stage
- [ ] The PR is MERGED and its commit is on `origin/main` (`gh pr view N --json state,mergeCommit`; `git branch -r --contains <sha>`).
- [ ] Built from a **fresh worktree of merged origin/main**, never a shared checkout or a feature branch. Stale bases are the most common error.
- [ ] Re-read **serving** (traffic with percent) AND the **service template** (the config the next deploy inherits). If template ≠ serving, someone staged an unpromoted build, and any update without an explicit image will inherit it. Name that in the GO.
- [ ] Nothing else open on the same service in the slot log. One slot per service at a time.
- [ ] Deploy shape: no traffic plus a tag (`--no-traffic --tag <name>`), image passed explicitly by digest. Never a flag that REPLACES the whole env set (Cloud Run `--set-env-vars`). Env changes go only through additive flags (`--update-env-vars` / `--remove-env-vars`).
- [ ] The expected env/config diff against serving is EMPTY unless the change is intended. Ask for names and value hashes, never values.
- [ ] Rollback named and still valid. Watch for **rollback floors**: older revisions that hold revoked credentials, or can't read a newly introduced format (cookies, tokens, schema). Record the floor.

## Scheduled jobs
- [ ] Change between runs: right after an execution completes.
- [ ] Change the image or one env var only. Before/after diff: image, service account, timeout, args, secrets, env names (count), schedule.
- [ ] First run after the change: changed parts show the expected counts; everything else at baseline.
- [ ] Second run: updated ≈ 0, appended 0, which proves there's no churn. Any non-zero needs a real-world explanation.
- [ ] When counts don't add up (e.g. "wanted 126, wrote 80"), get the reason from the code before signing off.

## Before GO on promote
- [ ] The owner's OK if they reserved it (quote their words in the log).
- [ ] Fresh serving read immediately before (seconds, not minutes). Abort if it changed.
- [ ] Promote **by revision name** (`--to-revisions=<rev>=100`), never "latest". Remove only the requester's own tag.
- [ ] Prefer a guarded script that aborts unless serving is exactly the expected revision.

## On RELEASE (before you log RELEASED)
- [ ] Read back serving revision and percent, tag removed, other tags intact, template == serving (or noted), image digest.
- [ ] One independent probe: an unauthenticated request status, a count, or a log line from the run.
- [ ] Data-safety checks the change touches (e.g. excluded content returns 0 hits; no secrets printed).
- [ ] Log time, revision, what shipped, rollback and follow-ups. Close the slot.
- [ ] Tell the requester to remove its deploy worktree (`git worktree remove <path>`) unless a follow-up needs it.

## Data writes, sends and reads
- Prod data writes (databases, payments, CRM, sheets fed by jobs): same GO discipline, with dry-run counts first.
- Customer- or partner-facing sends (email, chat, partner channels): the owner's own words, every time. A peer's relay is not enough.
- Prod reads beyond simple counts, especially personal data: ask the owner first.
- Never print secrets, emails or names into transcripts. Counts and prefixes only.

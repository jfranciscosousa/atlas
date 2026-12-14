---
name: atlas-pr-completion
description: "Use when an Atlas pull request needs finishing: opening or linking it, watching CI, fixing review findings, merging after explicit authorization, or settling the thread. Triggers include \"open the PR\", \"watch CI\", \"merge it\", \"merge when green\", \"fix reviews\", and \"settle this thread\"."
---

# Atlas PR completion

Three authorizations are separate: **create**, **merge**, **settle**. Name the one the request grants. Opening, pushing, or linking a PR grants only creation. Merging needs an explicit merge request. Settling needs an explicit settle request. If the request is ambiguous, ask.

## Steps

1. **Read the gate.** Use `pull_request_read` with `include: ["checks", "threads", "comments"]`. Record `headSha`, `state`, `mergeability`, failed and pending checks, unresolved threads, and review state. Use `ci_logs` for a failed check. Host PR tools are the source of truth; use `gh` only when the user asks.

2. **Link the PR.** `pull_request_create` links the PR it opens. If you take over a PR or push to an unlinked branch, call `link_pull_request` with the full URL; use `link_pull_requests` for a stack. If linking fails, say so. Links persist across pushes.

3. **Watch, do not poll.** When asked to monitor or babysit, or when a requested merge waits on checks or reviews, finish any branch update and push first, then call `watch_pull_request` and end the turn. No sleep, loops, `gh --watch`, `Monitor`, or `ScheduleWakeup`. Call `unwatch_pull_request` before handback. A delegated child never watches; it reports state and stops.

4. **Fix reviews, then re-read the latest SHA.** Address each unresolved thread and each changes-requested review. Push the fix. Read the PR again and use only results for the current `headSha`. Re-run a failed check with `ci_rerun` when the failure is flaky or infrastructure, not a code failure.

5. **Update from master safely.** Run `scripts/refresh-main` to update the main checkout. Verify it reports no warning, the main checkout is on `master`, and its `HEAD` equals `origin/master`. Then merge `origin/master` into the `fs/` branch, push, and verify local and remote heads match. `scripts/refresh-main` updates the main checkout, not the PR branch.

6. **Merge only when authorized and green.** All must hold:
   - the user gave explicit merge authorization
   - the current `headSha` is the one you checked
   - required checks pass, with none failed or pending
   - no unresolved review threads and no changes-requested review
   - `mergeability` is `mergeable`

   If any gate fails, stop and report the blocker. Call `pull_request_merge` with `expectedHeadSha` and the repository's merge method. After the call, read the PR and confirm `state` is `merged`; report the merge commit.

7. **Settle only when asked.** Settling is separate from merging. When the user asks to settle, call `t3_thread_organize` for this thread. If the PR is still open, say so; settling does not merge it.

8. **Report the result or blocker.** Include the PR link, head SHA, check and review state, and the next action. Use readable names with IDs and URLs. A child's last line is: `PR <full URL>, head <SHA>, checks and reviews <state>.`

## Scenarios

| Request | Authorization | Action |
| --- | --- | --- |
| "Open the PR" | create | Create, link, report. No watch or merge. |
| "Watch CI" | watch | Link if needed, push any pending fix, watch, end turn. No merge. |
| "Fix reviews and merge when green" | fix + merge | Fix, push, re-read latest SHA, watch if pending, merge only when green. No settle. |
| "Merge it" | merge | Check latest SHA, gates, merge, report. No settle. |
| "Settle the thread" | settle | Settle. Do not merge. |
| "CI failed" | fix | Read logs, fix, push, re-read latest SHA, report. |
| Child handback | none | No watch or settle. Report URL, SHA, checks and reviews. |

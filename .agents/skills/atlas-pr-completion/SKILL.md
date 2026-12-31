---
name: atlas-pr-completion
description: Use when opening an Atlas PR, monitoring CI, addressing reviews, merging, refreshing local master after a merge, or settling a PR thread.
---

# Atlas PR completion

Do only the work the user authorized. Opening a PR does not authorize merging. Monitoring does not authorize edits or pushes. Merge and settle each require an explicit request. Ask only if the scope is unclear.

## Open or take over

- To open a PR, use the `pr` skill and `pull_request_create`. It links the PR automatically.
- When taking over or pushing to an existing PR, immediately call `link_pull_request` with its URL. Use `link_pull_requests` for a stack. Report link failures. Links persist across pushes.
- Use T3 PR tools, not `gh`, unless the user asks for the CLI. Read `pull_request_read` with checks, threads and comments. Inspect existing feedback before watching.

## Verify the current head

- Review the diff against the request and repository rules. Check every changed test against the `tdd` skill: a confirmed seam, a seen red failure, and none of its anti-patterns. Treat a violation as a blocker. Investigate failures with `ci_logs`. Use `ci_rerun` only for confirmed transient failures.
- For authorized fixes, address the cause, run focused checks and push. Update the branch from `origin/master` only if needed. After any push, read the new `headSha` and repeat verification. Never reuse earlier results.
- To monitor, or when requested work waits on checks or reviews, finish branch updates first. Call `watch_pull_request` and end the turn. Do not poll. On wake, inspect the new state without starting another watch. A notification does not authorize a merge.
- Delegated children never watch. Hand back to the parent with a final line: `PR <full URL>, head <SHA>, checks and reviews <state>.`

## Merge and finish

1. Confirm merge authorization. The PR must be open, ready, mergeable and at the reviewed SHA. CI must have run and passed, with no pending or failed checks. Required approvals must be present. Unresolved threads and changes requested block the merge. If evidence is missing, do not assume success.
2. Call `pull_request_merge` with `expectedHeadSha` set to the reviewed SHA. Confirm `state` is `merged` with `pull_request_read` before reporting success.
3. After merge, run `scripts/refresh-main`. Check for warnings and verify that the main checkout is on `master` at `origin/master`. If it skipped the update, report why. Never force it or discard local changes.
4. Before handback, stop any active watch with `unwatch_pull_request`. Report the named PR link, result and remaining blockers. Use `t3_thread_organize` only when asked to settle. Settling alone does not require a merge.

# F02 · Add Connect actions to personal profiles

Completed locally on 23 November 2026. No existing database was changed. No commit, push, deployment or feature activation was performed.

## Delivered

- The common personal profile used by search, user/check-in navigation and notification entry points now has a Connect header for the explicit B01 `mode: connect` contract. None → **Connect**, outgoing → **Requested** with confirmed cancellation, incoming → **Accept / Decline**, durable → **Connected**. An independently authorized **Message** action appears alongside it, including while Connect is pending.
- The header stays in the normal profile scroll above the biography/content. Moments, visit history and venue Follow were not redesigned. Light/Dark styles and narrow-screen/large-text layouts use the existing theme.
- `ConnectRepository` implements the prepared B03 read, send, cancel, accept and decline routes. Writes carry an operation UUID, expected pair revision and the exact request ID in the route. No actor or check-in identity is supplied by the client.
- Responses update the controls immediately without an extra friendship read. Double taps are disabled while sending; a timeout/5xx keeps the confirmed state and offers a retry of the **same** operation. Stale revisions cannot overwrite newer results. Conflict responses show the latest authorized state. Missing/malformed state and closed requests never silently become a fresh actionable request.
- A cancellation confirmation is bound to the request/revision originally displayed; it cannot cancel a replacement request received while the dialog was open. Accept/decline never submit a legacy Interested request ID to Connect endpoints.
- Self/venue/unavailable contexts do not expose the new personal controls. Session and account-context changes invalidate late responses. The only auth-layer change is a read-only getter for the existing context generation.
- Message visibility uses server evaluation time plus elapsed time, with a deadline timer for temporary access. Opening a conversation rechecks current permission; checkout removes Message without removing an independent pending Connect. Accepting Connect retains the returned conversation ID.

## Compatibility and scope

The screen does **not** probe/enable new endpoints for existing responses. Missing/legacy relationship payloads retain the current Interested and friendship behavior. An explicit unsupported/malformed new contract fails closed; it does not fall back to legacy writes.

B03 is still unregistered and default-off. No running environment currently gains Connect just from this UI code. Activation still requires the planned backend compatibility gate and coordinated response enrichment. This task does not ship a client-side feature flag that bypasses that gate.

New Connect-generation removal is not wired to the old `removeFriend` operation: B07 owns its version/lifecycle handling. Existing legacy friend removal remains unchanged. F03 still owns the shared-visit Interested panel, F04 the temporary-chat presentation, F05 new notification routing, and F06 the friends/story screens. Those tasks were not started. The header consumes a current profile snapshot rather than granting actions from a notification hint.

## Local verification

- **47 F02 automated tests passed:** 7 repository contract tests, 17 coordinator tests, and 23 widget/profile tests.
- **204 existing tests passed** alongside the initial F02 suite: F01 snapshots, profile actions and refresh, story ring, remove-friend, unavailable/age/report behavior, auth context/cache isolation, and chat block/loading regressions.
- Combined first pass: 249 tests passed. Two additional Message tests were then added; the final widget run passed all 23 tests. No production code changed between these passing runs.
- Targeted `flutter analyze --no-pub` passed for all nine F02 code/test files. `git diff --check` passed. This is not a claim that all historical project-wide analyzer findings were removed.
- All requests in these tests used synthetic fixtures/fakes. No local/staging/pre-prod DB, real user, notification delivery or live chat was used. Simulator/real-device end-to-end validation against an activated backend remains for the coordinated integration stage.

Test logs: `/private/tmp/kmstry-f02-tests.log` and `/private/tmp/kmstry-f02-widget-final.log`.

Next planned task: **B04 · Tie Interested, Pass and Undo to a shared visit**, only after user approval.

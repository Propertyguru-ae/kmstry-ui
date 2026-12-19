# F07 — Test profile states and notification routing

Approved and implemented locally on **24 November 2026**. The task is row 19 of the [Social Connections plan](https://docs.google.com/spreadsheets/d/1mGm1xQJxIUqP9_Z48XiFUH46XDls9CucuPrp7WQBLbg/edit?gid=2085912929#gid=2085912929): cover fast taps, stale pushes, Pass / Undo, app resume and profile refresh; show only currently available actions.

## Findings and fixes

- A checkout or relationship invalidation received during acceptance queued a fresh read, but the earlier acceptance response could briefly re-enable controls and Message before that read finished. The controller now keeps actions gated and starts queued revalidation before notifying the idle state. The same ordering covers Connect, Interested and the legacy adapter.
- On app resume, an independently fetched profile snapshot could arrive before the authoritative relationship read and clear the refresh gate. Adopting a newer profile snapshot now preserves an outstanding revalidation gate.
- The profile's local friendship-change listener previously started a background refresh without disabling stale controls. It now invalidates the confirmed state immediately, as the realtime listener already does.
- Normal confirmed actions retain their existing fast response path. A second read is required only where existing invalidation or lifecycle logic requires revalidation. The layout, labels, approved Undo-limit copy and relationship rules were not changed.

The three controller regression tests and the profile invalidation widget test reproduced failures before these fixes. No backend or schema change was needed.

## Local coverage

**128 new tests:**

- 120 widget cases: all 30 approved B01 relationship scenarios across iOS/Android theme settings and Light/Dark, at 320 × 568 with 1.8× text. They verify the exact visible/enabled Connect, Requested, Accept/Decline, Connected, Message, Interested, Pass and Undo controls, including legacy receipts and temporary versus permanent access.
- Three controller races: checkout during Interested acceptance, invalidation during Connect acceptance, and a late profile response during foreground revalidation.
- Three full-profile widget cases: local invalidation, failed pull refresh followed by explicit recovery, and app resume with out-of-order profile/relationship responses.
- Two rapid-tap widget cases: Requested cancellation and Connected removal open only one confirmation and do not write when dismissed.

The existing regression suites also cover version-bound stale notification entry, all four social notification kinds, duplicate/cold-start push routing, account/context changes, disposal during notification resolution, Pass then Undo, quota failures without flashing choices, timeout retry using the same operation, visit expiry, and preserving independent Connect state.

## Verification

- **2,181 tests passed** in the complete Flutter suite with concurrency 2, including all 128 new F07 cases and the existing notification, Pass/Undo, chat, story, legacy and profile regressions.
- The focused matrix/full-profile run passed **123 tests**; the preceding focused controller/legacy/fast-tap regression run passed **66 tests**. These overlap the full suite and are not additional unique test counts.
- Static analysis of the **six changed implementation/test files** reported **no issues**. Formatting and `git diff --check` passed. This does not assert that unrelated repository-wide lint debt has been resolved.
- The first matrix run exposed a test-harness disposal timing issue: visit expiry timers were disposed after Flutter's widget invariant check. The harness now owns and disposes the controller with its widget, matching the profile lifecycle. No application change was made for that harness issue.

Evidence: `/private/tmp/kmstry-f07-reproduction.log`, `/private/tmp/kmstry-f07-races.log`, `/private/tmp/kmstry-f07-refresh-reproduction.log`, `/private/tmp/kmstry-f07-matrix-final.log`, `/private/tmp/kmstry-f07-full.log`, `/private/tmp/kmstry-f07-analyze.log`.

These are local unit/widget tests using synthetic fixtures and mocked services. iOS/Android here refers to Flutter platform/theme rendering, not native-device execution or real APNs/FCM delivery. Device and activated-backend integration checks remain in the subsequent approved tasks.

## Scope boundary

No database was accessed or migrated, no backend activation or server configuration was changed, and no commit, push or deploy was performed. Existing development changes were preserved. No additional sheet task was needed for the F07 fixes. **B09 is next and requires separate user approval; it has not been started.**

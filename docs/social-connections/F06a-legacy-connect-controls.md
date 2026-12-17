# F06a — Adapt legacy requests to Connect controls

Approved and implemented locally on **24 November 2026**, after B08a. Flutter only; the backend receipt contract is in `kmstry-back/docs/social-connections/B08a-legacy-request-validation.md`.

## Delivered

- A profile explicitly advertising version 1 in legacy mode uses **Connect**, **Requested**, **Accept / Decline**, and **Connected / Message** controls. Incoming requests explain that acceptance keeps the connection after checkout. The temporary visit Interested panel remains hidden for legacy pairs. Public-profile and old-notification entry points use the same controller; biography, Moments and visit history stay in the existing profile layout.
- Accept and Decline use the original `/feed/actions` route with the exact legacy action ID and opaque version. A notification entry also preserves its original notification ID and timestamp. Outgoing cancellation sends the exact receipt in the existing DELETE route, retaining the backend Undo allowance and original expiry. Legacy IDs never go to new Connect mutation routes.
- Acceptance displays Message and Home-story eligibility only after an authoritative relationship read confirms the existing permanent friendship/chat IDs. It never infers temporary access from a successful legacy action response. Existing unversioned server responses retain their original UI/action path.
- Missing receipts, expired requests, old confirmation dialogs, unavailable profiles and stale notifications cannot authorize a new action. A replaced request with the same ID but a different version cannot be cancelled through an old dialog. A legacy notification cannot accept a newly activated Connect request.
- An uncertain legacy write is followed by a **read-only** retry. The adapter does not repeat an old intent with a refreshed receipt. Already activated Connect pairs cannot downgrade to legacy based on a later response. Logout/context changes discard stale completions; self and venue contexts cannot respond.
- Cancellation quota rejection keeps Requested visible and uses the approved daily-Undo text. Cancellation confirmation explains the existing allowance. Old notification/friendship invalidation events trigger revalidation, not an access grant.
- Existing legacy Connected profiles retain removal through the original version-bound friendship endpoint. The confirmation captures the exact friendship version, rechecks session/context, and does not route legacy removal to the new Connect endpoint.

## Verification

- **2,053 Flutter tests passed** in the complete suite with concurrency 2. The first default-concurrency run passed 2,052 and failed one existing camera-preview test with a 300 ms real-file-processing wait. That camera file passed all three tests alone; the complete lower-concurrency run then passed without changing camera implementation or tests.
- **51 new F06a tests** cover receipt parsing/HTTP shapes, acceptance/decline/cancellation, expiry, metered cancellation, stale same-ID receipts, original notification binding, unknown-result read-only recovery, legacy-to-Connect transition, context changes, permanent IDs and version-bound removal. Widget checks cover Light/Dark, narrow 320 px screens and 1.8× text scaling, plus full-profile entry/realtime behavior.
- After the full run, a small fallback-message correction kept **Refresh** available when an older backend still omits the receipt after rereading. The final focused run passed **331 tests** across the people/profile suites, including all 51 F06a tests and the existing legacy profile action regressions.
- Final static analysis of the **10 changed implementation/test files** found **no issues**. Formatting and `git diff --check` passed. This is targeted analysis, not a claim about unrelated repository lint debt.

Evidence: `/private/tmp/kmstry-f06a-focused.log`, `/private/tmp/kmstry-f06a-full-final.log`, `/private/tmp/kmstry-f06a-camera-recheck.log`, `/private/tmp/kmstry-f06a-people-final.log`, `/private/tmp/kmstry-f06a-analyze-final.log`.

Tests use synthetic relationship fixtures, mocked HTTP/socket adapters and Flutter widget tests. No native simulator, physical-device or activated-backend end-to-end test is claimed. Real mixed-build rollout/device testing remains in the later approved integration work.

## Scope boundary

No migration was created or applied in F06a. No existing local application DB, staging/pre-prod DB, server configuration, rollout/minimum-build threshold or login session was changed. No commit, push or deploy was performed. No additional sheet task was found necessary for this adapter. **F07 is next and requires separate user approval.**

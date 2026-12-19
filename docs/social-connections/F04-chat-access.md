# F04 — Durable, temporary and read-only chat UI

Implemented locally on **23 November 2026**. Flutter changes only. **No existing database, server, commit, push, deployment or Social Connections activation.**

## Delivered

- Chat detail and inbox models consume B05's explicit `chat_access`, `chat_expires_at` and `can_send_messages`. Existing payloads without new metadata retain the legacy path. Unknown, malformed or contradictory new metadata disables sending rather than granting legacy access. Once a conversation has new metadata, a later missing-field response cannot unlock it through the shared cache or on reopening.
- Temporary conversations show a compact **Visit chat · Ends by …** notice. Its explanation says chat lasts until either person checks out and an **accepted** Connect request allows continued messaging. The timestamp is formatted in the device's locale/timezone. It is an upper limit, not a promise that early checkout leaves the chat open.
- At the deadline the composer closes immediately, even while a refresh is pending. An expired deadline is latched so a stale response cannot reopen that same grant. Read-only conversations keep their history and offer **View profile** to inspect or change the connection using F02. Profile navigation does not label temporary Interested access as an existing friendship.
- When a confirmed response promotes the conversation to durable Connect, the same chat ID, history and unsent text remain. The composer reopens without sending the saved draft automatically. An initial read-only conversation has no text, attachment or send controls.
- Text/photo/document sends, retry, reply, edit, reactions and typing share the same effective write permission. Async picker, preview and upload returns recheck permission before sending. A typed server denial closes the composer, preserves history and provides an understandable message instead of offering a useless retry.
- Copy, Report, deletion and forwarding of retained history remain available as before. Forward destinations must currently allow sending. Access is checked again after selection and before delivery, including any added note; forwarding cannot use an expired or revoked destination snapshot. Delivery can survive source-page replacement but not an account/context change.
- Cached new-mode history is usable while fresh authorization is loading, but sending waits for that response. App resume, reconnect, returning from a profile and existing relationship/chat update events revalidate. Late responses from an old account/context and older overlapping access reads cannot restore sending.
- The access notice takes its own bounded, scrollable space rather than overlaying the message list. Light/Dark use existing app colors. A small screen with large text and an open keyboard retains a usable composer. The existing forwarding selection count now flexes to avoid horizontal overflow.

## Verification

**All 1,916 Flutter tests passed** in the final full run, including the new F04 cases and existing Social Connections, profile, auth/session, safety, media and chat regressions.

- Targeted static analysis of all **11 F04 code/test files** passed with **no issues**. `git diff --check` passed. This does not assert that unrelated historical whole-project analyzer debt is resolved.
- Tests cover exact expiry, stale permissions, malformed payloads, missing metadata on reopen, durable promotion, draft/history preservation, warm-cache gating, overlapping responses, background/resume, account change, failure/retry, HTTP 403, read-only message menus and forwarding to destinations revoked after selection.
- Widget checks use iOS and Android theme configurations, Light/Dark, 320px width, 1.8× text, and a 320×568 viewport with a simulated keyboard. Nine additional local layout/render checks passed; the new notice was visually inspected in Light/Dark. These are Flutter widget tests with synthetic data, **not native simulator/device or live-backend end-to-end tests**.
- No production user, notification delivery, email or database was used. The optional visual helper is in tests only; no QA screen or asset is added to the shipped app.

Evidence: `/private/tmp/kmstry-f04-final-full-tests.log`, `/private/tmp/kmstry-f04-final-analyze.log`, `/private/tmp/kmstry-f04-final-visuals.log`, and `/private/tmp/kmstry-f04-visuals/`.

## Integration boundary and next task

B05 remains default off and the Social Connections module is not activated. Existing users continue to receive their existing payload/UI. B08/B09 still own supported-build activation, migration and live integration/device rehearsal.

**B06** owns the new request/checkout/expiry notification and invalidation events. F04 uses existing signals and a **30-second refresh while the chat is visible** as a fallback. It does not claim an instantaneous peer-checkout UI event. B05 still reauthorizes every actual write, so an old visible composer cannot grant server permission after checkout. B05's flat response has no server evaluation timestamp; the display timer uses device time, while the database remains authoritative for actual access.

No additional sheet task was required during F04. **Do not start B06 without user approval.**

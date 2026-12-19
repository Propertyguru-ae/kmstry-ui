# F05 — Connect and Interested notification routing

Implemented locally on **23 November 2026**, following B06. Flutter only. Existing friendships remain durable **Connected** as agreed. No application/staging/pre-prod database, server, commit, push, deployment or Social Connections activation was changed.

## Delivered

- One authenticated resolver flow for the notification inbox, foreground local-banner taps, background taps and cold-start taps. A push or cached inbox item carries a reference only; it cannot grant relationship or chat access.
- `connect_requested` opens the profile with its current Connect Accept/Decline controls. `interest_requested` opens the profile with the Interested panel expanded while preserving the independent Connect header and scrollable profile content. Accepting Interested retains an unrelated pending Connect request.
- `connect_accepted` opens the confirmed durable chat; `temporary_chat_started` opens the confirmed visit chat. The existing F04 chat screen independently rechecks access. These new entry points explicitly require new access metadata, so legacy cached permissions or a missing-field chat response cannot enable sending.
- The resolver validates the notification ID, type, exact request/version, participant, destination/focus and current relationship. A profile opened from a request stays bound to that exact incoming request until a successful explicit command consumes the entry context. An older notification cannot turn into an action on a newer request.
- Cancelled, superseded, accepted, blocked, unavailable or ended sources receive a generic safe explanation. Network/invalid-response failures have a retry screen. Venue context explains that a personal account is required, without changing accounts automatically. Account/context changes, disposal and backgrounding discard late resolver results.
- Same-source duplicate push taps share the existing route; different notices can still open. Inbox rows deduplicate by notification ID. Cold-start messages arriving before **or after** the shell mounts are consumed once, with a requested frame so a late initial message cannot remain waiting indefinitely.
- Profile refresh handles B06 `social.relationship.changed`, reconnect and foreground resume. Invalidation disables stale actions while the authoritative read is pending. Inbox and unread counts refresh from the server instead of trusting a delayed social-notification event's old count. Invalidation during an in-flight list read discards the outdated result and rereads.
- Existing `liked_you` / `match_created` routing is preserved. No new notification permissions, automatic context switch, production notification or QA screen was introduced.

## Local verification

- Final complete Flutter suite: **1,980 tests passed, zero failed**. `git diff --check` passed.
- Focused notification, push, request-bound profile and chat regressions: **119 passed**.
- Targeted static analysis of **21 implementation/test files**: no issues. AppShell was checked separately in the broader pass: its three pre-existing findings in unused `_showAccountSwitcher` remain (one unused method warning, two async-context infos); the two F05 listener changes introduce no new finding.
- Widget tests cover iOS/Android theme configurations, Light/Dark, 320×568 layout and 1.8× text for retry/error states, plus Interested panel expansion and retained profile content. Existing F03/F04 layout and legacy behavior regressions are included in the full suite.
- Synthetic fixtures and mocked local API/socket/Firebase adapters only. These are **not native simulator/device tests or live APNs/FCM end-to-end delivery tests**. Those still require the agreed coordinated integration environment and activation.

Evidence: `/private/tmp/kmstry-f05-targeted-final.log`, `/private/tmp/kmstry-f05-analyze-final.log`, `/private/tmp/kmstry-f05-analyze-last.log` (final six-file follow-up, no issues), `/private/tmp/kmstry-f05-full-final.log`.

## Next boundary

B06 storage readiness and pair enablement remain off; the Social Connections module is not registered in AppModule. Existing deployed users are unaffected. B08/B09 retain old-build rollout, migration and live/device integration work.

No additional sheet task is required for F05. **B07 — removal/block/story lifecycle** is next; do not begin without user approval.

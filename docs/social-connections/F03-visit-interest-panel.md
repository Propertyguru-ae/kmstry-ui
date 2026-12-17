# F03 — Shared-visit Interested panel

Completed locally on 23 November 2026. **No existing database, server, commit, push, deployment or feature activation.** This task changes Flutter only and consumes the prepared B04 interface.

## Delivered

- Added a persistent bottom panel to the common personal profile, beside the existing scroll area. It reserves its own space instead of covering Moments or Visited Places. The handle can be swiped or tapped to expand/collapse the explanation. Height is capped and its content scrolls for small screens and large text.
- Preserved the existing blue Interested and neutral Pass appearance in Light/Dark. The independent Connect controls stay in the profile header. Venue Follow and existing legacy profile actions are unchanged.
- Eligible shared visit: **Interested / Pass**. Incoming request: **Interested in you**, same-venue context, and the same choices. Sent request: **Interest sent / Undo**. Passed: **Passed / Undo**. Mutual interest: **Visit chat is open**, with Message in the header when the confirmed response permits it. Durable Connect hides this panel.
- Expanded explanation: mutual interest allows chat until either person checks out; an accepted Connect request allows continuing afterward. Sending a Connect request alone is not described as a durable connection.
- New commands carry the exact expected pair revision, both server-confirmed visit IDs, an operation UUID and the pending request ID where needed. Incoming Interested uses acceptance, not a fresh send. Pass/Undo of Pass use the B04 null request-ID convention. No notification hint or legacy request is converted into a new visit command.
- Connect and Interested share one coordinator, so concurrent taps cannot submit conflicting commands. Success updates both controls directly from the response without another read. Timeouts/5xx retain the exact operation for retry; stale, missing, blocked or malformed state cannot turn into a fresh action.
- Undo quota rejection keeps the sent/passed controls stable and shows the approved daily-limit dialog, including if rejection arrives after a retry. It does not briefly display Interested/Pass or advertise a paid upgrade.
- The shared-visit deadline now covers pending requests and Pass, as well as temporary chat. Expiry immediately disables visit actions and refreshes state. A just-ended visible panel shows a dismissible notice; an initially expired/no-shared-visit profile has no panel. Foreground and existing relationship/reconnect events revalidate; refreshes arriving during a command are queued afterward. Late older responses cannot restore an ended visit.
- Account/context changes invalidate late replies. Background profiles cannot act until revalidation. New visit state is not written to the old pending-interest cache. Personal actions are suppressed for self, venue context and unavailable targets.

## Verification

- **330 automated tests passed**, including 65 F03 tests and existing F01/F02, legacy profile actions, friendship refresh/removal, story ring, profile safety/privacy/reporting, chat loading/blocking and auth/session regressions.
- Widget coverage includes iOS and Android theme configurations, Light/Dark, 320px width and 1.8× text, expansion by swipe/tap, exact incoming acceptance, retry, quota rejection without flashing, checkout/deadline refresh and usable real-profile Moments/Visited Places tabs.
- Two additional synthetic Light/Dark render checks passed and were visually inspected. These render the real panel with a test profile wrapper; they are not native-device or live-backend end-to-end tests. Output is under `/private/tmp/kmstry-f03-visuals/`, outside shipped assets.
- Targeted analysis of all ten F03 code/test files passed with **no issues**. `git diff --check` passed. No claim is made about historical whole-project analyzer debt.

Final logs: `/private/tmp/kmstry-f03-final-tests.log`, `/private/tmp/kmstry-f03-final-analyze.log`. Requests use test fakes and synthetic snapshots; no real user, DB, push or email service was used.

## Activation and next task

The running backend still does not register/enable Social Connections. The new panel is selected only by an explicit, supported `mode: connect` response; existing missing/legacy responses keep the existing UI. Native simulator/device end-to-end testing against an activated backend remains for the coordinated integration stage.

**B05** is next: actual temporary/durable message authorization and visit-ending lifecycle. **F04** owns the chat-screen presentation; **B06/F05** own new notification delivery/routing, including focusing this panel for an exact valid Interested notice. This task uses the existing reconnect/relationship refresh signal but does not claim that the future notification events have been implemented. **B08/B09** still gate old-build compatibility, migration and activation.

No subsequent task was started. Wait for user approval before B05.

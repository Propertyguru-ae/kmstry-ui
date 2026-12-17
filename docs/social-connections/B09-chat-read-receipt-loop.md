# B09 device test follow-up — read receipts and chat access

Date: 2026-11-25. Local backend, local staging DB copy and physical iPhone only.
No hosted DB, migration, deployment or push changes.

## Finding

A valid temporary Interested chat opened, then lost its composer with
“Could not confirm messaging access”. The phone's runtime logs showed repeated
chat loads followed by `ThrottlerException: Too Many Requests`.

`GET /chats/:id` was followed by the normal read receipt. The backend broadcasts
`chat.updated` to update the unread badge after that receipt. The new chat screen
treated every such event as an access change, fetched the chat again and sent
another receipt. Refresh restarted the same loop. The visit and temporary grant
were valid; this was not a missing mutual Interested decision.

## Fix

- Only `chat.updated` events carrying `accessChanged: true` trigger the social
  access refresh. Ordinary unread/list updates still reach list subscribers.
- A real access invalidation pauses composing until the server confirms access.
- Existing message events, read receipts, periodic access checks, reconnect,
  expiry and friendship-change handling remain in place.
- Added optional realtime service injection for an isolated widget regression
  test using the actual socket event delivery path.
- Backend rate limits and access checks were not relaxed.

## Validation

- Reproduced the old loop: one open produced six reads in a deliberately bounded
  five-event fixture; a retry produced seven reads instead of two.
- All 130 chat tests pass, including five new regressions: temporary and
  Connected read receipts, access invalidation while a response is pending,
  unrelated-chat events, and recovery through Refresh.
- Targeted Flutter analysis and `git diff --check` pass.
- Hot reload loaded the fix on the physical iPhone without changing its account
  or login. Runtime state confirmed access verified, no refresh error, active
  chat and permission to send. No message was sent as the tester.
- During a further 40-second physical-device observation, the open chat made
  only its one scheduled access refresh, with zero chat-load errors; access
  remained verified and the refresh-error state stayed false.

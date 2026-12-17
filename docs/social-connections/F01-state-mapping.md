# F01 · Map relationship states in Flutter

23 November 2026. Local implementation of the B01 response contract. No backend endpoint, migration, new screen, network request, rollout switch or deployment is included.

## Deliverable

- `social_relationship.dart` reads complete B01 v1 snapshots and relationship errors. Connect, visit interest and chat access are independent. Unknown schema versions, malformed responses, wrong profile/chat IDs and missing state do not default to an unrelated profile with enabled actions.
- `social_relationship_legacy.dart` adapts observed username-search, public/check-in profile, friendship/action response and chat shapes. Existing friendships remain durable. A legacy `friendship: null` alone does not establish that there are no pending requests. Legacy pass timestamps decide whether a newer incoming request supersedes a Pass.
- `profile_relationship_state.dart` maps those states to header controls, an Interested panel, Message eligibility and Home-story relationship eligibility. Temporary messaging stops at the shared visit deadline. Venue context and self profiles suppress personal actions. This is a pure mapper, not a widget or an authorization service.
- Existing public-profile, check-in-profile, username-search, friendship and chat DTOs now retain an additive `socialRelationship` value. Their existing fields and current screen/mutation behavior remain unchanged. Chat-detail copying preserves the snapshot for message updates, and invalidates it when local access/safety is revoked.
- Request/mutation results can use `SocialRelationshipRead.fromPayload(..., surface: RelationshipSurface.request)`. Existing `sendFeedAction` / `getFriendship` signatures stay unchanged; the future API integration task must carry the full response through the new workflow.

## Usage boundaries for later tasks

1. Server-confirmed snapshots are the input. Push notifications, navigation hints and cached action labels do not grant access. Read a request again before acting on it.
2. `legacyMode` / `usesLegacyFlow` selects the existing request adapter. A legacy request ID is not a new Connect request ID. Missing legacy IDs require refresh through the old endpoint; never manufacture IDs, visit grants or revisions.
3. `serverTime` must be estimated using the API clock and elapsed time, not an uncorrected device wall clock. The future coordinator must refresh on foreground/reconnect/checkout and at the deadline. Deadline mapping alone cannot detect early checkout while offline.
4. `isNewerThan` compares only versioned responses for the same target, then server evaluation time. A session/actor-scoped coordinator must discard requests from previous logins or context changes. Preserve confirmed UI while refreshing; unknown/error results are not proof of no relationship.
5. New widgets, request commands, notifications and chat-cache/realtime coordination will use these readers in their respective later tasks. Existing widgets still use legacy fields today. Do not enable new backend semantics before those consumers and compatibility gates are ready.
6. `homeStoriesEligible` is relationship eligibility only; actual story privacy, moderation, block and expiry rules still apply on the server.

## Verification

The checked-in fixture is a copy of backend `docs/social-connections/B01-relationship-examples.json` (30 snapshots and 5 errors). Keeping it in this repository makes tests independent of a sibling backend checkout. Update it deliberately when the B01 contract changes.

```sh
flutter test --no-pub test/features/people/social_relationship_test.dart
```

Tests cover all B01 examples, pending Connect plus temporary chat, either checkout, expiry boundaries, durable promotion/history IDs, return visits, old payload shapes, Pass ordering, stale revisions, invalid data, safety revocation and additive DTO parsing. Existing profile-action, friendship-refresh, friend-removal, public-profile and chat tests provide regression checks. Device/simulator UI verification belongs to the subsequent screen tasks; there is no newly enabled screen to test here.

Local results: 84 F01 tests plus 157 existing regression tests passed (241 total). Targeted Flutter analysis passed for all nine changed/added Dart files. The whole-project analysis also reported warnings/information in unchanged files; it is not a clean project-wide lint baseline. No production build or live API/database verification was performed for this data-mapping task.

# F06 — Friends, Home stories and connection removal

Completed locally on **23 November 2026**, following B07. Flutter only. Existing active friendships remain durable **Connected**. No application/staging/pre-prod database operation, commit, push, deployment or feature activation was performed.

## Delivered

- Friends lists accept only durable Connected relationships in the new protocol, with matching friendship IDs. Pending Connect and temporary Interested chats do not become friends. Existing legacy responses keep their original behavior; malformed or unsupported new responses cannot fall back to legacy removal.
- Connected profiles, their action menu and Friends rows share a confirmation dialog. It refreshes the relationship before removal and sends the exact friendship ID and pair revision to `POST /social/relationships/:targetUserId/connections/:friendshipId/remove`. Duplicate taps are disabled. A timeout retry reuses the original operation ID; a conflict or newer Connected generation never silently removes a newer connection.
- Removal applies the authoritative returned relationship, preserves conversation history and refreshes Friends/profile counts, Home stories and chat caches. Counts are reread rather than incremented/decremented from a delayed event. New Friends chat entry points require the new chat-access metadata; cached legacy permissions cannot authorize sending.
- B06 realtime relationship events invalidate affected UI state once after socket deduplication. Account/context changes and obsolete list reads discard stale results. In-flight relationship commands retain the existing queued-refresh and uncertain-result protections.
- Home personal stories are revalidated before opening cached content and when an open viewer returns to the foreground. Relationship invalidation immediately conceals affected personal content until the server confirms current access. Revoked content closes safely, including when another route overlays the viewer. Temporary Interested access alone does not grant Home story access.
- Friendship-only story invalidation is scoped to Home. Same-venue personal-story access and venue-owned stories retain their existing rules. Actual safety/block events still use the broader visibility invalidation. Existing Light/Dark styling and Friends layout are preserved.

Already downloaded media and previously issued signed URLs cannot be recalled by this UI change. B07's backend authorization and existing URL expiry remain the security boundary; F06 adds fresh reads and removes stale on-screen access.

## Verification

- **2,002 Flutter tests passed, zero failed** in the complete suite.
- **22 new tests** cover removal generations/retries/conflicts, account switching, durable-versus-temporary membership, Friends routing, Home refresh races and story-viewer revocation/resume. Existing legacy, notifications, chat, story-report and venue-follow regressions also pass in the full suite.
- Removal widgets passed with iOS/Android theme configurations, Light/Dark, 320×568 layout and 1.8× text scale.
- Static analysis of all **19 touched implementation/test files**: **no issues**. Dart formatting and `git diff --check` passed. This is a targeted analysis result, not a claim that unrelated existing repository findings were fixed.
- Tests use synthetic fixtures and mocked local API/socket adapters. **No native simulator, physical-device or activated-backend end-to-end test was performed in F06.** Coordinated integration/device testing remains a later task.

Evidence: `/private/tmp/kmstry-f06-full.log`, `/private/tmp/kmstry-f06-analyze-final.log`, `/private/tmp/kmstry-f06-story.log`.

## Next boundary

Backend storage readiness and pair enablement remain false, and SocialConnectionsModule remains absent from AppModule. No deployed user behavior changed.

No additional sheet task is required for F06. **B08 — old-build and legacy-request compatibility** is next and requires user approval. B09 coordinated migration/integration verification also remains separate.

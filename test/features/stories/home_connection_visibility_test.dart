import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kmstry_frontend/features/media/media_text_overlay.dart';
import 'package:kmstry_frontend/features/stories/data/story_model.dart';
import 'package:kmstry_frontend/features/stories/data/story_repository.dart';
import 'package:kmstry_frontend/features/stories/data/story_visibility.dart';
import 'package:kmstry_frontend/features/stories/presentation/story_viewer_page.dart';
import 'package:kmstry_frontend/features/people/data/friendship_changes.dart';

StoryGroup group({bool venue = false}) => StoryGroup(
  user: const StoryUser(id: 'person-b', fullName: 'Person B'),
  venueLabel: venue ? 'Cafe B' : null,
  stories: [
    StoryItem(
      id: 'story-b',
      mediaUrl: '',
      mediaType: 'photo',
      createdAt: DateTime(2026),
      expiresAt: DateTime(2030),
      isVenueStory: venue,
      textOverlay: const MediaTextOverlay(
        text: 'Story content',
        colorValue: 0xFFFFFFFF,
        fontSizeNorm: 0.07,
      ),
    ),
  ],
);

class _Stories extends StoryRepository {
  List<StoryGroup> fresh = [];
  Completer<List<StoryGroup>>? pending;
  int reads = 0;
  @override
  Future<List<StoryGroup>> getHomeStories() async {
    reads++;
    return pending == null ? fresh : pending!.future;
  }

  @override
  Future<void> recordView(String id) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    StoryVisibility.changes.value = null;
  });
  Future<void> open(
    WidgetTester tester,
    _Stories repo, {
    bool home = true,
    bool venue = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => StoryViewerPage(
                    groups: [group(venue: venue)],
                    homeFeed: home,
                    repository: repo,
                  ),
                ),
              ),
              child: const Text('Open stories'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open stories'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(StoryViewerPage), findsOneWidget);
  }

  testWidgets('Home viewer closes immediately on relationship invalidation', (
    tester,
  ) async {
    await open(tester, _Stories());
    FriendshipChanges.invalidated('person-b');
    await tester.pumpAndSettle();
    expect(find.byType(StoryViewerPage), findsNothing);
    expect(find.text('Story content'), findsNothing);
  });

  testWidgets(
    'same-venue personal story access is not revoked merely by Home relationship invalidation',
    (tester) async {
      await open(tester, _Stories(), home: false);
      FriendshipChanges.invalidated('person-b');
      await tester.pump();
      expect(find.byType(StoryViewerPage), findsOneWidget);
      StoryVisibility.changed('person-b', blocked: true);
      await tester.pumpAndSettle();
      expect(find.byType(StoryViewerPage), findsNothing);
    },
  );

  testWidgets(
    'venue-owned story with matching author ID is kept on connection removal',
    (tester) async {
      await open(tester, _Stories(), venue: true);
      FriendshipChanges.invalidated('person-b');
      await tester.pump();
      expect(find.byType(StoryViewerPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'foreground resume conceals cached personal media until access is revalidated',
    (tester) async {
      final repo = _Stories()..pending = Completer();
      await open(tester, repo);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(repo.reads, 1);
      expect(find.text('Story content'), findsNothing);
      repo.pending!.complete([]);
      await tester.pumpAndSettle();
      expect(find.byType(StoryViewerPage), findsNothing);
    },
  );

  testWidgets('valid Connected story resumes without discarding content', (
    tester,
  ) async {
    final repo = _Stories()..fresh = [group()];
    await open(tester, repo);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(repo.reads, 1);
    expect(find.byType(StoryViewerPage), findsOneWidget);
    expect(find.text('Story content'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

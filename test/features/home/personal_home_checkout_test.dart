import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/checkin/services/active_checkin_service.dart';
import 'package:kmstry_frontend/features/content_moderation/data/pending_public_media.dart';
import 'package:kmstry_frontend/features/home/presentation/personal_home_page.dart';
import 'package:kmstry_frontend/features/stories/data/story_model.dart';
import 'package:kmstry_frontend/features/stories/data/story_repository.dart';
import 'package:kmstry_frontend/features/venue/data/active_checkin_model.dart';
import 'package:kmstry_frontend/features/venue/data/venue_checkin_reporsitory.dart';
import 'package:kmstry_frontend/features/venue/data/venue_model.dart';
import 'package:kmstry_frontend/features/venue/data/venue_repository.dart';

class _Checks extends VenueCheckinRepository {
  final reads = <Completer<ActiveCheckin?>>[];
  @override
  Future<ActiveCheckin?> getActiveCheckin() {
    final read = Completer<ActiveCheckin?>();
    reads.add(read);
    return read.future;
  }
}

class _Venues extends VenueRepository {
  final reads = <Completer<List<Venue>>>[];
  @override
  Future<Venue> getVenueById(String venueId) async => _venue(2);
  @override
  Future<List<Venue>> getTrendingVenues({
    double? latitude,
    double? longitude,
    int limit = 10,
  }) {
    final read = Completer<List<Venue>>();
    reads.add(read);
    return read.future;
  }
}

class _Stories extends StoryRepository {
  @override
  Future<List<StoryGroup>> getHomeStories() async => [];
  @override
  Future<List<StoryItem>> getMyStories() async => [];
}

class _CheckoutApi extends ApiClient {
  @override
  Future<dynamic> delete(String path, {Map<String, String>? headers}) async => {
    'success': true,
  };
}

Venue _venue(int count) => Venue(
  id: 'alpha',
  name: 'Test Cafe Alpha',
  type: 'Cafe',
  status: '',
  address: '',
  city: '',
  photoUrl: '',
  latitude: 25,
  longitude: 55,
  tag: '',
  checkinCountActive: count,
);

ActiveCheckin _visit() => ActiveCheckin(
  id: 'old-visit',
  venueId: 'alpha',
  venueName: 'Test Cafe Alpha',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  late _Checks checks;
  late _Venues venues;
  late GlobalKey<NavigatorState> navigator;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    PendingPublicMediaService.instance.clear();
    ActiveCheckinService().clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, (_) async => 0);
    checks = _Checks();
    venues = _Venues();
    navigator = GlobalKey<NavigatorState>();
  });
  tearDown(() {
    ActiveCheckinService().clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(permissions, null);
  });

  Future<void> openHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: PersonalHomePage(
          checkinRepository: checks,
          venueRepository: venues,
          storyRepository: _Stories(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    checks.reads.single.complete(_visit());
    await tester.pumpAndSettle();
    venues.reads.single.complete([_venue(2)]);
    await tester.pumpAndSettle();
    expect(find.text('Active check-in'), findsOneWidget);
    expect(find.textContaining('2 here now'), findsOneWidget);
    // A page can load its own visit while the shared cache is still empty.
    expect(ActiveCheckinService().hasActiveCheckin, false);
  }

  Future<void> checkout(WidgetTester tester) async {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'test-user'});
    await CheckinRepository(apiClient: _CheckoutApi()).checkout('old-visit');
    await tester.pumpAndSettle();
  }

  testWidgets(
    'checkout under a pushed route refreshes retained Home without pull or login',
    (tester) async {
      await openHome(tester);
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Venue detail')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await checkout(tester);
      expect(checks.reads, hasLength(2));
      expect(venues.reads, hasLength(2));
      venues.reads.last.complete([_venue(1)]);
      // Keep /my-active pending: the confirmed exit already removes the banner.
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('Active check-in'), findsNothing);
      expect(find.text('Catch the vibe'), findsOneWidget);
      expect(find.textContaining('1 here now'), findsOneWidget);
      expect(find.textContaining('2 here now'), findsNothing);
      checks.reads.last.completeError(StateError('temporary network error'));
      await tester.pumpAndSettle();
      expect(find.text('Active check-in'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'reads started before checkout cannot restore the visit or old occupancy',
    (tester) async {
      await openHome(tester);
      ActiveCheckinService().setActiveCheckin('old-visit', venueId: 'alpha');
      await tester.pumpAndSettle();
      expect(checks.reads, hasLength(2));
      // Finish the visit read; leave its trending response in flight.
      checks.reads[1].complete(_visit());
      await tester.pumpAndSettle();
      expect(venues.reads, hasLength(2));
      ActiveCheckinService().notifyMediaUpdated();
      await tester.pumpAndSettle();
      expect(checks.reads, hasLength(3));
      await checkout(tester);
      expect(checks.reads, hasLength(4));
      expect(venues.reads, hasLength(3));
      checks.reads[3].complete(null);
      venues.reads[2].complete([_venue(1)]);
      await tester.pumpAndSettle();
      // Old responses arrive last, after the successful checkout refresh.
      checks.reads[2].complete(_visit());
      venues.reads[1].complete([_venue(2)]);
      await tester.pumpAndSettle();
      expect(find.text('Active check-in'), findsNothing);
      expect(find.textContaining('1 here now'), findsOneWidget);
      expect(find.textContaining('2 here now'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

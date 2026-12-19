import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart'
    as maps;
import 'package:kmstry_frontend/features/venue/data/venue_model.dart';
import 'package:kmstry_frontend/features/venue/data/venue_repository.dart';
import 'package:kmstry_frontend/features/venue/presentation/venue_map_view.dart';

class _Geo extends GeolocatorPlatform {
  @override
  Future<Position?> getLastKnownPosition({
    bool forceLocationManager = false,
  }) async => null;
  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async => Position.fromMap({
    'latitude': 51.4925,
    'longitude': -0.1566,
    'accuracy': 10.0,
    'timestamp': DateTime.now().millisecondsSinceEpoch,
  });
}

// Keep the real Flutter map, markers, list and tap handlers. Stub only the
// platform view and its native method channel.
class _Maps extends maps.MethodChannelGoogleMapsFlutter {
  final ids = <int>{};
  int animations = 0;
  @override
  Future<void> animateCamera(
    CameraUpdate cameraUpdate, {
    required int mapId,
  }) async {
    animations++;
  }

  @override
  Future<void> updateGroundOverlays(
    maps.GroundOverlayUpdates updates, {
    required int mapId,
  }) async {}
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    PlatformViewCreatedCallback onPlatformViewCreated, {
    required maps.MapWidgetConfiguration widgetConfiguration,
    maps.MapConfiguration mapConfiguration = const maps.MapConfiguration(),
    maps.MapObjects mapObjects = const maps.MapObjects(),
  }) {
    if (ids.add(creationId)) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('plugins.flutter.io/google_maps_$creationId'),
            (call) async => call.method == 'map#getVisibleRegion'
                ? {
                    'southwest': [51.48, -0.17],
                    'northeast': [animations == 0 ? 51.51 : 51.53, -0.14],
                  }
                : null,
          );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        onPlatformViewCreated(creationId);
      });
    }
    return const SizedBox.expand();
  }
}

class _Search extends VenueRepository {
  final inputs = <String>[];
  Completer<List<Venue>>? slow;
  @override
  Future<List<Venue>> searchVenues({
    required String query,
    double? latitude,
    double? longitude,
    int limit = 12,
  }) async {
    return slow == null ? <Venue>[] : await slow!.future;
  }

  @override
  Future<List<PlaceSuggestion>> searchPlaceSuggestions({
    required String input,
    String language = 'en',
    double? latitude,
    double? longitude,
  }) async {
    inputs.add(input);
    return [
      PlaceSuggestion(
        placeId: 'area',
        mainText: '$input Square',
        secondaryText: 'London',
      ),
    ];
  }

  @override
  Future<PlaceGeometry> getPlaceGeometry(String placeId) async =>
      const PlaceGeometry(placeId: 'area', latitude: 51.49, longitude: -0.15);
}

Venue _venue(String name, List<String> types) => Venue.fromJson({
  'placeId': name,
  'name': name,
  'types': types,
  'venueType': 'restaurant',
  'source': 'google',
  'latitude': 51.4925,
  'longitude': -0.1566,
});

Future<void> _start(WidgetTester t, VenueMapView view) async {
  final geo = GeolocatorPlatform.instance;
  final mapsPlatform = maps.GoogleMapsFlutterPlatform.instance;
  GeolocatorPlatform.instance = _Geo();
  maps.GoogleMapsFlutterPlatform.instance = _Maps();
  FlutterSecureStorage.setMockInitialValues({});
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    permissions,
    (_) async => 1,
  );
  await t.binding.setSurfaceSize(const Size(430, 920));
  addTearDown(() async {
    await t.binding.setSurfaceSize(null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      permissions,
      null,
    );
    GeolocatorPlatform.instance = geo;
    maps.GoogleMapsFlutterPlatform.instance = mapsPlatform;
  });
  await t.pumpWidget(MaterialApp(home: Scaffold(body: view)));
  await t.pumpAndSettle();
}

Future<void> _type(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.pump(const Duration(milliseconds: 310));
  await t.pump();
}

Future<void> _select(WidgetTester t, String label) async {
  for (
    int i = 0;
    i < 6 && find.text(label).hitTestable().evaluate().isEmpty;
    i++
  ) {
    await t.dragFrom(const Offset(340, 84), const Offset(-100, 0));
    await t.pumpAndSettle();
  }
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

void main() {
  for (final (label, key, type) in [
    ('Bars', 'bar', 'bar'),
    ('Restaurants', 'restaurant', 'restaurant'),
    ('Lounges', 'lounge', 'lounge'),
    ('Nightclubs', 'club', 'night_club'),
    ('Cafes', 'cafe', 'coffee_shop'),
  ]) {
    testWidgets(
      '$label keeps a mixed venue on the map and list beyond page one',
      (t) async {
        final row = _venue('Sloane', ['restaurant', type]);
        final marker = _venue('Sloane', []).mergeCheckinFieldsFrom(row);
        String? categorySent;
        await _start(
          t,
          VenueMapView(
            venues: [marker],
            listVenues: [
              _venue('Other', ['restaurant']),
            ],
            hasMoreVenues: true,
            onBrowseChanged: ({category, keyword, center}) {
              categorySent = category;
            },
          ),
        );
        await _select(t, label);
        expect(categorySent, key);
        expect(find.text('Sloane'), findsOneWidget);
        expect(
          t
              .widget<GoogleMap>(find.byType(GoogleMap))
              .markers
              .single
              .markerId
              .value,
          contains('Sloane'),
        );
      },
    );
  }

  testWidgets(
    'typing an exact category keeps suggestions until explicitly selected',
    (t) async {
      final repo = _Search();
      String? categorySent;
      await _start(
        t,
        VenueMapView(
          repository: repo,
          onBrowseChanged: ({category, keyword, center}) {
            categorySent = category;
          },
        ),
      );
      await _type(t, 'c');
      expect(repo.inputs, isEmpty);
      await _type(t, 'cafe');
      expect(find.text('cafe Square'), findsOneWidget);
      expect(categorySent, isNull);
      await t.tap(find.text('Cafes nearby'));
      await t.pumpAndSettle();
      expect(categorySent, 'cafe');
    },
  );

  testWidgets(
    'area stays visible after venue search fails and opens the sheet',
    (t) async {
      final repo = _Search()..slow = Completer<List<Venue>>();
      LatLng? chosen;
      await _start(
        t,
        VenueMapView(
          repository: repo,
          onBrowseChanged: ({category, keyword, center}) {
            chosen = center;
          },
        ),
      );
      await _type(t, 'Sloane');
      expect(find.text('Sloane Square'), findsOneWidget);
      repo.slow!.completeError(StateError('offline'));
      await t.pumpAndSettle();
      expect(find.text('Sloane Square'), findsOneWidget);
      await t.tap(find.text('Sloane Square'));
      await t.pumpAndSettle();
      expect(chosen, const LatLng(51.49, -0.15));
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    },
  );

  testWidgets(
    'a category outside the viewport fits the nearest match only once',
    (t) async {
      final club = Venue.fromJson({
        'placeId': 'club',
        'name': 'Club',
        'venueType': 'club',
        'distanceMeters': 2100,
        'latitude': 51.5118,
        'longitude': -0.1566,
      });
      await _start(t, VenueMapView(venues: [club]));
      final platform = maps.GoogleMapsFlutterPlatform.instance as _Maps;
      expect(platform.animations, 0);
      await _select(t, 'Nightclubs');
      await t.pumpAndSettle();
      expect(platform.animations, 1);
      final map = find.byType(GoogleMap);
      t.widget<GoogleMap>(map).onCameraIdle!();
      await t.pumpAndSettle();
      expect(t.widget<GoogleMap>(map).markers, hasLength(1));
      expect(platform.animations, 1);
    },
  );

  testWidgets('stale responses cannot replace a new query or category', (
    t,
  ) async {
    final repo = _Search()..slow = Completer<List<Venue>>();
    await _start(t, VenueMapView(repository: repo));
    await _type(t, 'Sloane');
    final lateResult = repo.slow!;
    repo.slow = null;
    await _type(t, 'Bars');
    await t.tap(find.text('Bars nearby'));
    await t.pumpAndSettle();
    lateResult.complete([
      _venue('Obsolete', ['restaurant']),
    ]);
    await t.pumpAndSettle();
    expect(find.text('Obsolete'), findsNothing);
    expect(find.text('Sloane Square'), findsNothing);
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
  });
}

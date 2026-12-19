import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kmstry_frontend/core/network/api_client.dart';
import 'package:kmstry_frontend/features/checkin/data/checkin_repository.dart';
import 'package:kmstry_frontend/features/checkin/services/active_checkin_service.dart';
import 'package:kmstry_frontend/features/content_moderation/data/pending_public_media.dart';

class _CheckoutApi extends ApiClient {
  final response = Completer<dynamic>();
  final started = Completer<void>();
  @override
  Future<dynamic> delete(String path, {Map<String, String>? headers}) {
    expect(path, '/checkins/old-visit');
    started.complete();
    return response.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final active = ActiveCheckinService();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'test-user'});
    PendingPublicMediaService.instance.clear();
    active.clear();
  });
  tearDown(active.clear);

  for (final cached in [false, true]) {
    test(
      'confirmed checkout notifies once with cached visit = $cached',
      () async {
        if (cached) active.setActiveCheckin('old-visit', venueId: 'alpha');
        final changes = ActiveCheckinService.changes.value;
        final api = _CheckoutApi();
        final result = CheckinRepository(apiClient: api).checkout('old-visit');
        await api.started.future;
        expect(ActiveCheckinService.changes.value, changes);
        api.response.complete({'success': true});
        await result;
        expect(active.hasActiveCheckin, false);
        expect(ActiveCheckinService.changes.value, changes + 1);
        // An authoritative empty /auth/me sync must not start a refresh loop.
        active.syncForUser(userId: 'user', checkinId: null);
        expect(ActiveCheckinService.changes.value, changes + 1);
      },
    );
  }

  test(
    'failed checkout preserves the active visit and emits no change',
    () async {
      active.setActiveCheckin('old-visit', venueId: 'alpha');
      final changes = ActiveCheckinService.changes.value;
      final api = _CheckoutApi();
      final result = CheckinRepository(apiClient: api).checkout('old-visit');
      final rejected = expectLater(result, throwsStateError);
      await api.started.future;
      api.response.completeError(StateError('offline'));
      await rejected;
      expect(active.activeCheckinId, 'old-visit');
      expect(ActiveCheckinService.changes.value, changes);
    },
  );

  for (final switchAccount in [false, true]) {
    test(
      'late checkout preserves a newer visit; account change = $switchAccount',
      () async {
        active.setActiveCheckin('old-visit', venueId: 'alpha');
        final api = _CheckoutApi();
        final result = CheckinRepository(apiClient: api).checkout('old-visit');
        await api.started.future;
        if (switchAccount) PendingPublicMediaService.instance.clear();
        active.setActiveCheckin('new-visit', venueId: 'beta');
        final changes = ActiveCheckinService.changes.value;
        api.response.complete({'success': true});
        await result;
        expect(active.activeCheckinId, 'new-visit');
        expect(ActiveCheckinService.changes.value, changes);
      },
    );
  }

  test(
    'checkout from a previous session cannot notify an empty new session',
    () async {
      final api = _CheckoutApi();
      final result = CheckinRepository(apiClient: api).checkout('old-visit');
      await api.started.future;
      PendingPublicMediaService.instance.clear();
      final changes = ActiveCheckinService.changes.value;
      api.response.complete({'success': true});
      await result;
      expect(ActiveCheckinService.changes.value, changes);
    },
  );
}

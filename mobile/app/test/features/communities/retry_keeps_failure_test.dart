import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/features/communities/communities.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Try Again on a failed list keeps the failure on screen until the answer:
/// the state never goes to "loading with nothing" (a skeleton) in between, so
/// the page cannot flicker content -> spinner -> error.
class _Adapter implements HttpClientAdapter {
  bool offline = true;
  Completer<void>? hold;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    await hold?.future;
    if (offline) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    return ResponseBody.fromString(
      jsonEncode([
        {'id': 'c1', 'name': 'Robotics', 'memberCount': 3, 'isJoined': true},
      ]),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _NoCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  late _Adapter adapter;
  late ProviderContainer container;

  setUp(() {
    adapter = _Adapter();
    container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(
          SessionState.signedIn(
            CurrentUser.fromJson({'id': 'u1', 'username': 'u1', 'displayName': 'u1', 'verificationStatus': 'VERIFIED'}),
          ),
        ),
        realtimeProvider.overrideWithValue(null),
        appIdleProvider.overrideWith((ref) => Future<void>.delayed(const Duration(milliseconds: 20))),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: _NoCredentials(),
              adapter: adapter,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  test('my communities: a retry keeps the error up, never a skeleton, then shows the list', () async {
    final states = <MyCommunitiesState>[];
    container.listen(myCommunitiesProvider, (_, next) => states.add(next), fireImmediately: true);
    await container.read(myCommunitiesProvider.notifier).refresh();
    await settle();
    expect(container.read(myCommunitiesProvider).error, isNotNull);

    states.clear();
    adapter.hold = Completer<void>();
    final retry = container.read(myCommunitiesProvider.notifier).refresh();
    await settle();
    final during = container.read(myCommunitiesProvider);
    expect(during.loading, isFalse, reason: 'no skeleton while retrying');
    expect(during.error, isNotNull, reason: 'the failure stays up while retrying');

    adapter.offline = false;
    adapter.hold!.complete();
    await retry;
    final after = container.read(myCommunitiesProvider);
    expect(after.error, isNull);
    expect([for (final c in after.communities) c.name], ['Robotics']);
    expect(states.every((s) => !s.loading), isTrue, reason: 'never a loading state in between');
  });

  test('my communities: a retry that fails again never shows a skeleton either', () async {
    final states = <MyCommunitiesState>[];
    container.listen(myCommunitiesProvider, (_, next) => states.add(next), fireImmediately: true);
    await container.read(myCommunitiesProvider.notifier).refresh();
    await settle();
    states.clear();
    await container.read(myCommunitiesProvider.notifier).refresh();
    await settle();
    expect(states.every((s) => !s.loading && s.error != null), isTrue);
  });

  test('explore communities: a retry keeps the error up too', () async {
    container.listen(exploreCommunitiesProvider, (_, _) {}, fireImmediately: true);
    await container.read(exploreCommunitiesProvider.notifier).refresh();
    await settle();
    expect(container.read(exploreCommunitiesProvider).error, isNotNull);

    adapter.hold = Completer<void>();
    final retry = container.read(exploreCommunitiesProvider.notifier).refresh();
    await settle();
    expect(container.read(exploreCommunitiesProvider).loading, isFalse);
    expect(container.read(exploreCommunitiesProvider).error, isNotNull);
    adapter.hold!.complete();
    await retry;
  });
}

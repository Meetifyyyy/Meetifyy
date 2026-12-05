import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/storage/response_vault.dart';
import 'package:meetifyy/features/communities/communities.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// My communities are painted from the last session's answer, at once; the
/// server's answer then replaces it; with no connection the kept one stands.
class _Adapter implements HttpClientAdapter {
  List<Map<String, Object?>> answer = [];
  bool offline = false;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls++;
    if (offline) throw DioException.connectionError(requestOptions: options, reason: 'offline');
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object?> _community(String id, String name) => {'id': id, 'name': name, 'memberCount': 3, 'isJoined': true};

CurrentUser _user(String id) => CurrentUser.fromJson({'id': id, 'username': id, 'displayName': id, 'verificationStatus': 'VERIFIED'});

void main() {
  late Directory root;
  late _Adapter adapter;

  setUp(() {
    root = Directory.systemTemp.createTempSync('kept_communities_');
    adapter = _Adapter();
  });
  tearDown(() => root.deleteSync(recursive: true));

  ProviderContainer open(String userId) {
    late final ProviderContainer container;
    final vault = FileResponseVault(
      directory: () async => root,
      ownerOf: () => container.read(sessionControllerProvider).user?.id,
    );
    container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(SessionState.signedIn(_user(userId))),
        responseVaultProvider.overrideWithValue(vault),
        realtimeProvider.overrideWithValue(null),
        appIdleProvider.overrideWith((ref) => Future<void>.delayed(const Duration(milliseconds: 20))),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: _NoCredentials(),
              adapter: adapter,
              vault: vault,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

  List<String> names(ProviderContainer c) => [for (final x in c.read(myCommunitiesProvider).communities) x.name];

  test('first launch: nothing kept, so the usual load; the answer is kept for next time', () async {
    adapter.answer = [_community('c1', 'Robotics')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    expect(first.read(myCommunitiesProvider).hasFetched, isFalse);
    await settle();
    expect(names(first), ['Robotics']);
    await first.read(responseVaultProvider).flush();
  });

  test('the next launch paints the kept list at once, then the server replaces it', () async {
    adapter.answer = [_community('c1', 'Robotics'), _community('c2', 'Football')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    await first.read(responseVaultProvider).flush();

    // A new run: the vault is read before the first frame (bootstrap).
    adapter.answer = [_community('c1', 'Robotics (renamed)')];
    adapter.calls = 0;
    final second = open('u1');
    await second.read(responseVaultProvider).preload('u1', [ResponseVault.keyFor('/api/communities/mine', null)]);
    second.listen(myCommunitiesProvider, (_, _) {});
    // Before any request has been made:
    expect(adapter.calls, 0);
    expect(names(second), ['Robotics', 'Football']);
    expect(second.read(myCommunitiesProvider).hasFetched, isTrue);
    expect(second.read(myCommunitiesProvider).loading, isFalse);
    await settle();
    expect(names(second), ['Robotics (renamed)']);
  });

  test('offline launch: the kept list stands and no error shows', () async {
    adapter.answer = [_community('c1', 'Robotics')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    await first.read(responseVaultProvider).flush();

    adapter.offline = true;
    final second = open('u1');
    await second.read(responseVaultProvider).preload('u1', [ResponseVault.keyFor('/api/communities/mine', null)]);
    second.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    expect(names(second), ['Robotics']);
    expect(second.read(myCommunitiesProvider).error, isNull);
  });

  test('a different account never sees the first account\'s communities', () async {
    adapter.answer = [_community('c1', 'Private to u1')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    await first.read(responseVaultProvider).flush();

    adapter.offline = true;
    final other = open('u2');
    await other.read(responseVaultProvider).preload('u2', [ResponseVault.keyFor('/api/communities/mine', null)]);
    other.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    expect(names(other), isEmpty);
  });

  test('after sign-out nothing is left to paint', () async {
    adapter.answer = [_community('c1', 'Robotics')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    final vault = first.read(responseVaultProvider);
    await vault.flush();
    await vault.clearAll();

    final second = open('u1');
    await second.read(responseVaultProvider).preload('u1', [ResponseVault.keyFor('/api/communities/mine', null)]);
    second.listen(myCommunitiesProvider, (_, _) {});
    expect(names(second), isEmpty);
  });

  test('leaving a community is kept too: the next launch does not bring it back', () async {
    adapter.answer = [_community('c1', 'Robotics'), _community('c2', 'Football')];
    final first = open('u1');
    first.listen(myCommunitiesProvider, (_, _) {});
    await settle();
    first.read(myCommunitiesProvider.notifier).applyJoinLeave('c2', joined: false);
    await first.read(responseVaultProvider).flush();

    adapter.offline = true;
    final second = open('u1');
    await second.read(responseVaultProvider).preload('u1', [ResponseVault.keyFor('/api/communities/mine', null)]);
    second.listen(myCommunitiesProvider, (_, _) {});
    expect(names(second), ['Robotics']);
  });
}

class _NoCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/session_vault.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// The native vault, as the channel sees it: slots in a map, every call logged.
class _NativeVault {
  final slots = <String, String>{};
  final calls = <String>[];
  PlatformException? launchError;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    final args = call.arguments is Map ? (call.arguments as Map).cast<String, Object?>() : const <String, Object?>{};
    switch (call.method) {
      case 'launch':
        if (launchError != null) throw launchError!;
        return {
          'theme': 'dark',
          'session': slots[SessionVault.session],
          'profile': slots[SessionVault.profile],
          'version': '2.0.0',
          'cacheDir': '/data/user/0/app.meetifyy/cache',
          'filesDir': '/data/user/0/app.meetifyy/files',
        };
      case 'read':
        return slots[args['slot']];
      case 'write':
        slots[args['slot']! as String] = args['value']! as String;
        return null;
      case 'delete':
        slots.remove(args['slot']);
        return null;
    }
    throw MissingPluginException();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.meetifyy/session');
  late _NativeVault native;

  setUp(() {
    native = _NativeVault();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, native.handle);
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  final tokens = SessionTokens(
    accessToken: 'a1',
    accessExpiresAt: DateTime.fromMillisecondsSinceEpoch(1_900_000_000_000),
    refreshToken: 'r1',
    sessionId: 's1',
  );

  test('the launch snapshot carries theme, session, profile, version and directories in one call', () async {
    native.slots[SessionVault.session] = '{"a":"a1","e":1900000000000,"r":"r1","s":"s1"}';
    final launch = await const SessionVault().launch();
    expect((launch.theme, launch.version), ('dark', '2.0.0'));
    expect(launch.cacheDir, '/data/user/0/app.meetifyy/cache');
    expect(launch.filesDir, '/data/user/0/app.meetifyy/files');
    expect(launch.session, isNotNull);
    expect(native.calls, ['launch']);
  });

  test('a store seeded from the snapshot answers without another platform call', () async {
    native.slots[SessionVault.session] = '{"a":"a1","e":1900000000000,"r":"r1","s":"s1"}';
    native.slots[SessionVault.profile] = jsonEncode({'id': 'u1', 'username': 'sam'});
    final launch = await const SessionVault().launch();
    final store = SecureSessionStore(preloaded: launch);
    final state = await readStoredSession(store);
    expect(state.status, SessionStatus.signedIn);
    expect((await store.read())!.refreshToken, 'r1');
    expect(native.calls, ['launch']);
  });

  test('writes reach the vault in the stored format and are read back', () async {
    final store = SecureSessionStore(preloaded: LaunchSnapshot.empty);
    await store.save(tokens);
    await store.saveProfile({'id': 'u1'});
    final stored = jsonDecode(native.slots[SessionVault.session]!) as Map<String, Object?>;
    expect(stored, {'a': 'a1', 'e': 1900000000000, 'r': 'r1', 's': 's1'});
    final fresh = SecureSessionStore();
    expect((await fresh.read())!.sessionId, 's1');
    expect(await fresh.readProfile(), {'id': 'u1'});
    await fresh.clear();
    await fresh.clearProfile();
    expect(native.slots, isEmpty);
  });

  test('an unreadable snapshot or a failing platform reads as signed out', () async {
    final corrupt = SecureSessionStore(preloaded: const LaunchSnapshot(session: '{not json', profile: '[]'));
    expect(await corrupt.read(), isNull);
    expect(await corrupt.readProfile(), isNull);
    native.launchError = PlatformException(code: 'vault');
    final launch = await const SessionVault().launch();
    expect(launch.session, isNull);
    expect(launch.theme, isNull);
  });

  test('a session with a token missing is no session', () async {
    final store = SecureSessionStore(preloaded: const LaunchSnapshot(session: '{"a":"a1","e":1}'));
    expect(await store.read(), isNull);
  });
}

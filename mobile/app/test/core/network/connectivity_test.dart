import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/connectivity.dart';

class _Connectivity implements Connectivity {
  _Connectivity(this.initial);

  final Future<List<ConnectivityResult>> Function() initial;
  final changes = StreamController<List<ConnectivityResult>>.broadcast();

  Future<void> dispose() => changes.close();

  @override
  Future<List<ConnectivityResult>> checkConnectivity() => initial();

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged => changes.stream;
}

void main() {
  ProviderContainer container(_Connectivity fake) {
    addTearDown(fake.dispose);
    final c = ProviderContainer.test(overrides: [connectivityProvider.overrideWithValue(fake)]);
    c.listen(onlineProvider, (_, _) {});
    c.listen(reconnectEpochProvider, (_, _) {});
    return c;
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('online until told otherwise, then the launch read', () async {
    final c = container(_Connectivity(() async => [ConnectivityResult.none]));
    expect(c.read(onlineProvider), isTrue);
    await settle();
    expect(c.read(onlineProvider), isFalse);
  });

  test('only "no connection of any kind" is offline', () async {
    final fake = _Connectivity(() async => [ConnectivityResult.wifi]);
    final c = container(fake);
    await settle();
    expect(c.read(onlineProvider), isTrue);
    fake.changes.add([ConnectivityResult.none]);
    await settle();
    expect(c.read(onlineProvider), isFalse);
    fake.changes.add([ConnectivityResult.mobile, ConnectivityResult.vpn]);
    await settle();
    expect(c.read(onlineProvider), isTrue);
    // An empty report says nothing.
    fake.changes.add([]);
    await settle();
    expect(c.read(onlineProvider), isTrue);
  });

  test('a change event beats a slower launch read', () async {
    final read = Completer<List<ConnectivityResult>>();
    final fake = _Connectivity(() => read.future);
    final c = container(fake);
    fake.changes.add([ConnectivityResult.none]);
    await settle();
    read.complete([ConnectivityResult.wifi]);
    await settle();
    expect(c.read(onlineProvider), isFalse);
  });

  test('a platform that cannot tell stays online', () async {
    final c = container(_Connectivity(() => Future.error(PlatformException(code: 'unavailable'))));
    await settle();
    expect(c.read(onlineProvider), isTrue);
  });

  test('the reconnect epoch moves only when the network comes back', () async {
    final fake = _Connectivity(() async => [ConnectivityResult.wifi]);
    final c = container(fake);
    await settle();
    expect(c.read(reconnectEpochProvider), 0);
    fake.changes.add([ConnectivityResult.none]);
    await settle();
    expect(c.read(reconnectEpochProvider), 0);
    fake.changes.add([ConnectivityResult.wifi]);
    await settle();
    expect(c.read(reconnectEpochProvider), 1);
    fake.changes.add([ConnectivityResult.mobile]);
    await settle();
    expect(c.read(reconnectEpochProvider), 1);
  });
}

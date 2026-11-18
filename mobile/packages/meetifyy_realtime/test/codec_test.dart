import 'dart:math' as math;

import 'package:meetifyy_realtime/meetifyy_realtime.dart';
import 'package:test/test.dart';

void main() {
  group('Engine.IO packets', () {
    test('encode and decode each type', () {
      expect(const EnginePacket(EnginePacketType.ping, 'probe').encode(), '2probe');
      expect(const EnginePacket(EnginePacketType.message, '40').encode(), '440');
      expect(const EnginePacket(EnginePacketType.upgrade).encode(), '5');
      expect(EnginePacket.decode('3probe'), const EnginePacket(EnginePacketType.pong, 'probe'));
      expect(EnginePacket.decode('6'), const EnginePacket(EnginePacketType.noop));
    });

    test('a polling payload is packets separated by the record separator', () {
      final packets = [
        const EnginePacket(EnginePacketType.message, '42["a",1]'),
        const EnginePacket(EnginePacketType.ping),
      ];
      final payload = encodePayload(packets);
      expect(payload, '442["a",1]\x1e2');
      expect(decodePayload(payload), packets);
      expect(decodePayload(''), isEmpty);
    });

    test('binary and unknown packets are refused', () {
      expect(() => EnginePacket.decode('bAAEC'), throwsFormatException);
      expect(() => EnginePacket.decode('9'), throwsFormatException);
      expect(() => EnginePacket.decode(''), throwsFormatException);
    });
  });

  group('Socket.IO packets', () {
    test('connect with auth, event, event with ack id, ack, disconnect', () {
      expect(const SocketPacket(SocketPacketType.connect, data: {'token': 't'}).encode(), '0{"token":"t"}');
      expect(const SocketPacket(SocketPacketType.event, data: ['hello', 1]).encode(), '2["hello",1]');
      expect(const SocketPacket(SocketPacketType.event, id: 12, data: ['hello']).encode(), '212["hello"]');
      expect(const SocketPacket(SocketPacketType.ack, id: 12, data: [true]).encode(), '312[true]');
      expect(const SocketPacket(SocketPacketType.disconnect).encode(), '1');
      expect(const SocketPacket(SocketPacketType.event, namespace: '/admin', id: 3, data: ['x']).encode(), '2/admin,3["x"]');
    });

    test('decodes what the server sends', () {
      final connect = SocketPacket.decode('0{"sid":"abc"}');
      expect(connect.type, SocketPacketType.connect);
      expect(connect.data, {'sid': 'abc'});
      final event = SocketPacket.decode('2["message:new",{"id":"m1"}]');
      expect(event.type, SocketPacketType.event);
      expect(event.data, [
        'message:new',
        {'id': 'm1'},
      ]);
      final ack = SocketPacket.decode('37[{"ok":true}]');
      expect((ack.type, ack.id), (SocketPacketType.ack, 7));
      expect(ack.data, [
        {'ok': true},
      ]);
      final other = SocketPacket.decode('2/admin,["x"]');
      expect(other.namespace, '/admin');
      expect(SocketPacket.decode('1').type, SocketPacketType.disconnect);
      expect(SocketPacket.decode('4{"message":"no"}').type, SocketPacketType.connectError);
    });

    test('malformed and binary packets are refused', () {
      for (final raw in ['', '9', '2', '2{"a":1}', '2[1]', '3[1]', '2["a"', '1"x"', '51-["a",{"_placeholder":true,"num":0}]']) {
        expect(() => SocketPacket.decode(raw), throwsFormatException, reason: raw);
      }
    });
  });

  group('Backoff (socket.io-client backo2)', () {
    test('doubles from the minimum up to the maximum', () {
      final backoff = Backoff(min: const Duration(seconds: 1), max: const Duration(seconds: 10), jitter: 0);
      expect([for (var i = 0; i < 6; i++) backoff.next().inMilliseconds], [1000, 2000, 4000, 8000, 10000, 10000]);
      expect(backoff.attempts, 6);
      backoff.reset();
      expect(backoff.next(), const Duration(seconds: 1));
    });

    test('jitter moves each delay by up to half, never past the maximum', () {
      final backoff = Backoff(min: const Duration(seconds: 1), max: const Duration(seconds: 10), random: math.Random(7));
      for (var i = 0; i < 200; i++) {
        backoff.reset();
        final first = backoff.next().inMilliseconds;
        expect(first, inInclusiveRange(500, 1500));
        final second = backoff.next().inMilliseconds;
        expect(second, inInclusiveRange(1000, 3000));
      }
      final capped = Backoff(min: const Duration(seconds: 1), max: const Duration(seconds: 10), random: math.Random(1))
        ..attempts = 10;
      expect(capped.next(), lessThanOrEqualTo(const Duration(seconds: 10)));
    });
  });
}

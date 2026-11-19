import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/query/serial_toggle.dart';

void main() {
  late SerialToggles toggles;
  late List<bool> sent;
  late List<Completer<String>> replies;
  late List<String> events;

  ToggleIo<String> io() => ToggleIo(
    send: (target) {
      sent.add(target);
      final reply = Completer<String>();
      replies.add(reply);
      return reply.future;
    },
    onConfirmed: (target, response, isFinal) => events.add('ok $target $response final=$isFinal'),
    onFailed: (error, s) => events.add('failed desired=${s.desired} confirmed=${s.confirmed} last=${s.lastResponse}'),
  );

  setUp(() {
    toggles = SerialToggles();
    sent = [];
    replies = [];
    events = [];
  });

  test('the first tap goes at once; taps meanwhile coalesce into one follow-up', () async {
    toggles.request('save:1', true, io());
    expect(sent, [true]);
    toggles
      ..request('save:1', false, io())
      ..request('save:1', true, io())
      ..request('save:1', false, io());
    expect(sent, [true], reason: 'one in flight, nothing aborted');
    replies[0].complete('r1');
    await pumpEventQueue();
    expect(sent, [true, false], reason: 'the latest intent differs from the server');
    replies[1].complete('r2');
    await pumpEventQueue();
    expect(events, ['ok true r1 final=false', 'ok false r2 final=true']);
    expect(toggles.isPending('save:1'), isFalse);
  });

  test('back to what the server holds: no follow-up at all', () async {
    toggles
      ..request('save:1', true, io())
      ..request('save:1', false, io())
      ..request('save:1', true, io());
    replies[0].complete('r1');
    await pumpEventQueue();
    expect(sent, [true]);
    expect(events, ['ok true r1 final=true']);
  });

  test('a failure reports what the server still holds; keys are independent', () async {
    toggles
      ..request('follow:a', true, io())
      ..request('follow:b', true, io());
    expect(sent, [true, true]);
    replies[0].completeError(StateError('down'));
    await pumpEventQueue();
    expect(events, ['failed desired=true confirmed=false last=null']);
    expect(toggles.isPending('follow:a'), isFalse);
    expect(toggles.isPending('follow:b'), isTrue);
  });
}

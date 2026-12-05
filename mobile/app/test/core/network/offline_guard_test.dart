import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/core/network/offline_guard.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late bool online;
  late ToastController toasts;
  late OfflineGuard guard;

  setUp(() {
    online = true;
    toasts = ToastController();
    guard = OfflineGuard(onlineNow: () => online, toasts: toasts);
  });
  tearDown(() => toasts.dispose());

  test('online: nothing is refused', () async {
    expect(guard.refuseOffline(), isFalse);
    expect(await guard.guard(() async => 7), 7);
    expect(toasts.current, isNull);
  });

  test('offline: every refusal is the one centred notice, whatever the action', () {
    online = false;
    expect(guard.refuseOffline(), isTrue);
    final toast = toasts.current!;
    expect(toast.message, "You're offline");
    expect(toast.position, ToastPosition.center);
    expect(toast.type, ToastType.normal);
  });

  test('offline: a guarded action is never called', () async {
    online = false;
    var called = false;
    await expectLater(guard.guard(() async => called = true), throwsA(isA<OfflineFailure>()));
    expect(called, isFalse);
    expect(toasts.current!.message, "You're offline");
  });

  test('submit errors: offline, no answer, the server\'s words, a fallback', () {
    expect(guard.submitErrorMessage(const OfflineFailure()), "You're offline");
    expect(guard.submitErrorMessage(const TimeoutFailure()), "Couldn't reach Meetifyy. What you wrote is kept; try again.");
    online = false;
    expect(guard.submitErrorMessage(const NetworkFailure('down')), "You're offline");
    expect(guard.submitErrorMessage(const HttpFailure(status: 400, message: 'Title is too long')), 'Title is too long');
    expect(guard.submitErrorMessage(StateError('?')), 'Something went wrong. Try again.');
  });

  test('a submit that got no answer says "You\'re offline" only when the device has no network', () {
    // Online: the server is slow or down. Blaming the connection would be wrong.
    expect(guard.refuseIfLost(const TimeoutFailure()), isTrue);
    expect(toasts.current!.message, "Couldn't reach Meetifyy. Try again.");
    expect(guard.refuseIfLost(const NetworkFailure('dns')), isTrue);
    expect(toasts.current!.message, "Couldn't reach Meetifyy. Try again.");
    online = false;
    expect(guard.refuseIfLost(const NetworkFailure('no route')), isTrue);
    expect(toasts.current!.message, "You're offline");
    expect(guard.refuseIfLost(const HttpFailure(status: 500, message: 'x')), isFalse);
  });

  group('AppToasts', () {
    late DateTime now;
    late AppToasts app;
    setUp(() {
      now = DateTime(2026, 12, 5, 12);
      app = AppToasts(clock: () => now);
    });
    tearDown(() => app.dispose());

    test('a failure toast right after a lost request, on a device with no network, is the centred offline notice', () {
      app.connectionFailed(deviceOffline: true);
      now = now.add(const Duration(seconds: 1));
      app.error("Couldn't delete it. Try again.");
      expect(app.current!.message, "You're offline");
      expect(app.current!.position, ToastPosition.center);
    });

    test('with a network, a lost request means the server failed: never "You\'re offline"', () {
      app.connectionFailed(deviceOffline: false);
      now = now.add(const Duration(seconds: 1));
      app.error("Couldn't delete it. Try again.");
      expect(app.current!.message, "Couldn't reach Meetifyy. Try again.");
      expect(app.current!.position, ToastPosition.center);
    });

    test('technical text never reaches a toast, whatever the caller passed', () {
      app.error("DioException [connection error]: Failed host lookup: 'dev-api.meetifyy.app'");
      expect(app.current!.message, 'Something went wrong. Try again.');
    });

    test('a failure toast with no lost request before it is shown as it is', () {
      app.error('Add a title.');
      expect(app.current!.message, 'Add a title.');
      expect(app.current!.type, ToastType.error);
    });

    test('an old lost request does not rewrite a later failure', () {
      app.connectionFailed(deviceOffline: true);
      now = now.add(AppToasts.lostRequestWindow + const Duration(seconds: 1));
      app.error('Title is too long');
      expect(app.current!.message, 'Title is too long');
    });
  });
}

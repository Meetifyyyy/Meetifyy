import 'package:flutter_test/flutter_test.dart';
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
    expect(guard.blockIfOffline(OfflineKind.post), isFalse);
    expect(guard.refuseOffline(), isFalse);
    expect(await guard.guard(OfflineKind.action, () async => 7), 7);
    expect(toasts.current, isNull);
  });

  test('offline: a create is refused with its own sentence, 4 s, as an error', () {
    online = false;
    expect(guard.blockIfOffline(OfflineKind.post), isTrue);
    final toast = toasts.current!;
    expect(toast.message, "You're offline. Your post is saved as a draft; post it when you're back online.");
    expect(toast.type, ToastType.error);
    expect(toast.duration, const Duration(seconds: 4));
  });

  test('offline: starting something gets the centred notice', () {
    online = false;
    expect(guard.refuseOffline(), isTrue);
    expect(toasts.current!.message, "You're offline");
    expect(toasts.current!.position, ToastPosition.center);
  });

  test('offline: a guarded action is never called', () async {
    online = false;
    var called = false;
    await expectLater(
      guard.guard(OfflineKind.comment, () async => called = true),
      throwsA(isA<OfflineFailure>().having((f) => f.kind, 'kind', OfflineKind.comment)),
    );
    expect(called, isFalse);
  });

  test('submit errors: offline, no answer, the server\'s words, a fallback', () {
    expect(guard.submitErrorMessage(const OfflineFailure(OfflineKind.event)), OfflineKind.event.message);
    expect(guard.submitErrorMessage(const TimeoutFailure()), "Couldn't reach Meetifyy. What you wrote is kept; try again.");
    online = false;
    expect(guard.submitErrorMessage(const NetworkFailure('down')), OfflineKind.action.message);
    expect(guard.submitErrorMessage(const HttpFailure(status: 400, message: 'Title is too long')), 'Title is too long');
    expect(guard.submitErrorMessage(StateError('?')), 'Something went wrong. Try again.');
  });
}

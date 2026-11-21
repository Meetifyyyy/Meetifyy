import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/router/route_guards.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/session/session_status.dart';

void main() {
  late List<String> remembered;
  String? guard(SessionStatus status, String location) =>
      guardRedirect(status, Uri.parse(location), rememberIntent: remembered.add);

  setUp(() => remembered = []);

  group('signed out', () {
    const s = SessionStatus.signedOut;

    test('public pages open', () {
      for (final path in ['/', '/login', '/signup', '/forgot-password']) {
        expect(guard(s, path), isNull, reason: path);
      }
    });

    test('app pages go to the opening screen and remember where they were going', () {
      expect(guard(s, '/messages/abc?highlight=9'), Routes.opening);
      expect(remembered, ['/messages/abc?highlight=9']);
      expect(guard(s, '/home'), Routes.opening);
    });

    test('a shared post has a public view', () {
      expect(guard(s, '/post/42'), isNull);
      expect(remembered, isEmpty);
    });

    test('unknown paths show not-found instead of bouncing', () {
      expect(guard(s, '/nowhere/at/all'), isNull);
      expect(remembered, isEmpty);
    });
  });

  group('signed in', () {
    const s = SessionStatus.signedIn;

    test('after signing in, the remembered destination wins over /home', () {
      final intent = ['/messages/abc'];
      String? take() => intent.isEmpty ? null : intent.removeLast();
      expect(guardRedirect(s, Uri.parse('/login'), rememberIntent: remembered.add, takeIntent: take), '/messages/abc');
      expect(guardRedirect(s, Uri.parse('/login'), rememberIntent: remembered.add, takeIntent: take), Routes.home);
    });

    test('public-only pages send you home', () {
      for (final path in ['/', '/login', '/signup', '/forgot-password']) {
        expect(guard(s, path), Routes.home, reason: path);
      }
    });

    test('app pages open', () {
      for (final path in ['/home', '/campus/directory', '/messages/a/b', '/profile/someone', '/settings/devices']) {
        expect(guard(s, path), isNull, reason: path);
      }
    });

    test('signupInProgress keeps a signed-in user on /signup only', () {
      expect(
        guardRedirect(s, Uri.parse('/signup'), rememberIntent: remembered.add, signupInProgress: true),
        isNull,
      );
      expect(
        guardRedirect(s, Uri.parse('/signup'), rememberIntent: remembered.add, signupInProgress: false),
        Routes.home,
      );
      expect(
        guardRedirect(s, Uri.parse('/login'), rememberIntent: remembered.add, signupInProgress: true),
        Routes.home,
      );
    });
  });

  test('static pages open for everyone', () {
    for (final status in SessionStatus.values) {
      expect(guard(status, '/about'), isNull);
      expect(guard(status, '/privacy-policy'), isNull);
    }
  });

  test('aliases redirect first, keeping the query', () {
    expect(guard(SessionStatus.signedOut, '/terms'), '/terms-and-conditions');
    expect(guard(SessionStatus.signedIn, '/contact'), '/help-and-support');
    expect(guard(SessionStatus.signedIn, '/inbox/a/b?x=1'), '/messages/a/b?x=1');
    expect(guard(SessionStatus.signedIn, '/inbox'), '/messages');
  });

  test('trailing slashes are normalised', () {
    expect(guard(SessionStatus.signedIn, '/home/'), '/home');
  });

  test('nothing is redirected while the session is undecided', () {
    expect(guard(SessionStatus.initializing, '/home'), isNull);
    expect(guard(SessionStatus.initializing, '/login'), isNull);
  });

  test('tab lighting follows the web (any profile lights Profile)', () {
    expect(Routes.tabIndexFor('/home'), 0);
    expect(Routes.tabIndexFor('/campus/events/3'), 1);
    expect(Routes.tabIndexFor('/messages/a'), 2);
    expect(Routes.tabIndexFor('/crew/create'), 3);
    expect(Routes.tabIndexFor('/profile/someone-else'), 4);
    expect(Routes.tabIndexFor('/post/1'), -1);
    expect(Routes.isChatOpen('/messages/a'), isTrue);
    expect(Routes.isChatOpen('/messages'), isFalse);
  });
}

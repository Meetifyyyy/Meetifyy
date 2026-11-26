import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/auth/widgets/auth_field.dart';
import 'package:meetifyy/features/auth/widgets/auth_button.dart';
import 'package:meetifyy/features/auth/widgets/auth_page.dart';
import 'package:meetifyy/features/auth/widgets/auth_palette.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';
import 'support/auth_harness.dart';

const _login = 'Login page';

Future<AuthHarness> _open(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  bool reduceMotion = true,
  bool settle = true,
}) =>
    AuthHarness.pump(
      tester,
      initial: '/forgot-password',
      brightness: brightness,
      reduceMotion: reduceMotion,
      settle: settle,
      routes: {
        '/login': () => const Center(child: Text(_login)),
        '/forgot-password': () => const ForgotPasswordScreen(),
      },
    );

/// Answers the reset request with [reply] and keeps the address sent.
void _answer(AuthHarness app, ResponseBody Function(Map<String, Object?> body) reply) {
  app.server.handler = (request) {
    expect(request.path, endsWith('/api/auth/request-password-reset'));
    return reply((request.data as Map).cast<String, Object?>());
  };
}

Future<void> _send(WidgetTester tester, String email) async {
  await tester.enterText(authField('Email Address'), email);
  await tester.pump();
  await tester.tap(find.byType(AuthButton));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadInter);

  group('against the shipped app (I2208, status 32, navigation 42.18)', () {
    testWidgets('the form: heading, field, button and footer where the capture has them', (tester) async {
      await _open(tester);
      expect(tester.getTopLeft(find.text('Reset your password')).dy, closeTo(275.59, 1.5));
      expect(tester.getTopLeft(find.text("Enter your email and we'll send you a secure reset link.")).dy, closeTo(307.09, 1.5));
      final field = tester.getRect(find.descendant(of: find.byType(AuthField), matching: find.byType(AnimatedContainer)).first);
      expect(field.top, closeTo(376.84, 1.5));
      expect(field.left, 16);
      expect(field.width, 361);
      expect(field.height, closeTo(54, 0.01));
      final button = tester.getRect(find.byType(AuthButton));
      expect(button.top, closeTo(469.23, 1.5));
      expect(button.height, closeTo(52, 0.01));
      expect(tester.getTopLeft(find.text('Remembered it?')).dy, closeTo(541.23, 1.5));
      expect(tester.getRect(find.bySemanticsLabel('Go back')), const Rect.fromLTWH(8, 45.6, 40, 40));
    });

    testWidgets('the sent screen: tile, title, description and Return to log in', (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': true}));
      await _send(tester, 'alex@example.com');
      final tile = tester.getRect(find.ancestor(of: find.byType(MeetifyyIcon), matching: find.byType(Container)).first);
      expect(tile.top, closeTo(311.78, 1));
      expect(tile.size, const Size(52, 52));
      expect(tile.center.dx, closeTo(196.5, 0.01));
      expect(tester.getTopLeft(find.text('Check your email')).dy, closeTo(373.36, 1));
      final ghost = tester.getRect(find.ancestor(of: find.text('Return to log in'), matching: find.byType(Container)).first);
      expect(ghost.top, closeTo(482.05, 1.5));
      expect(ghost.height, closeTo(52, 0.01));
    });
  });

  group('behaviour', () {
    testWidgets('Send stays disabled until something is typed', (tester) async {
      await _open(tester);
      expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNull);
      await tester.enterText(authField('Email Address'), '  ');
      await tester.pump();
      expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNull);
      await tester.enterText(authField('Email Address'), 'a');
      await tester.pump();
      expect(tester.widget<AuthButton>(find.byType(AuthButton)).onPressed, isNotNull);
    });

    testWidgets('a malformed address is caught here, and typing clears it', (tester) async {
      final app = await _open(tester);
      await _send(tester, 'alex@');
      expect(find.text(ForgotPasswordScreen.formatMessage), findsOneWidget);
      expect(app.server.requests, isEmpty);
      await tester.enterText(authField('Email Address'), 'alex@e');
      await tester.pump();
      expect(find.text(ForgotPasswordScreen.formatMessage), findsNothing);
    });

    testWidgets('the address goes trimmed and lower-cased; no account is said under the field', (tester) async {
      final app = await _open(tester);
      Map<String, Object?>? sent;
      _answer(app, (body) {
        sent = body;
        return jsonReply(200, {'exists': false});
      });
      await _send(tester, '  Nobody@Example.com ');
      expect(sent, {'email': 'nobody@example.com'});
      expect(find.text(ForgotPasswordScreen.missingMessage), findsOneWidget);
      expect(find.text('Check your email'), findsNothing);
    });

    testWidgets('sent: the screen names the address as typed', (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': true}));
      await _send(tester, 'Alex@Example.com');
      expect(find.text('Check your email'), findsOneWidget);
      final description = tester.widget<RichText>(
        find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('If an account exists')),
      );
      expect(description.text.toPlainText(), contains('Alex@Example.com, a reset link is on its way.'));
      expect(app.container.read(toastsProvider).current, isNull);
    });

    testWidgets('the mail failed: the sent screen, with a toast saying so', (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': false}));
      await _send(tester, 'unsent@example.com');
      expect(find.text('Check your email'), findsOneWidget);
      expect(app.container.read(toastsProvider).current?.message, ForgotPasswordScreen.unsentMessage);
    });

    testWidgets("rate limited: the server's sentence as a toast; the form stays", (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(429, {'statusCode': 429, 'message': 'Too many requests. Try again in 10 minutes.'}));
      await _send(tester, 'slow@example.com');
      expect(find.text('Check your email'), findsNothing);
      expect(app.container.read(toastsProvider).current?.message, 'Too many requests. Try again in 10 minutes.');
      expect(tester.widget<AuthButton>(find.byType(AuthButton)).loading, isFalse);
    });

    testWidgets('a failure that is not a refusal still shows the sent screen', (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(500, {'message': 'Internal server error'}));
      await _send(tester, 'alex@example.com');
      expect(find.text('Check your email'), findsOneWidget);
    });

    testWidgets('one request at a time while sending', (tester) async {
      final app = await _open(tester);
      _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': true}));
      await tester.enterText(authField('Email Address'), 'alex@example.com');
      await tester.pump();
      await tester.tap(find.byType(AuthButton));
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(app.server.requests, hasLength(1));
    });

    testWidgets('Back, Back to login and Return to log in all go to Log in', (tester) async {
      final app = await _open(tester);
      await tester.tap(find.text('Back to login'));
      await tester.pumpAndSettle();
      expect(find.text(_login), findsOneWidget);
      app.router.go('/forgot-password');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Go back'));
      await tester.pumpAndSettle();
      expect(find.text(_login), findsOneWidget);
      app.router.go('/forgot-password');
      await tester.pumpAndSettle();
      _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': true}));
      await _send(tester, 'alex@example.com');
      await tester.tap(find.text('Return to log in'));
      await tester.pumpAndSettle();
      expect(find.text(_login), findsOneWidget);
    });
  });

  group('motion, theme and text size', () {
    testWidgets('the content comes in 20 px from the right over 0.22 s; from the left when the page above closes',
        (tester) async {
      final app = await _open(tester, reduceMotion: false, settle: false);
      double x() => tester.getTopLeft(find.text('Reset your password')).dx;
      double opacity() => tester
          .widget<Opacity>(find.ancestor(of: find.text('Reset your password'), matching: find.byType(Opacity)).first)
          .opacity;
      expect(x(), closeTo(16 + 20, 0.01));
      expect(opacity(), 0);
      await tester.pump(const Duration(milliseconds: 110));
      expect(x(), inExclusiveRange(16, 36));
      await tester.pump(const Duration(milliseconds: 111));
      expect(x(), 16);
      expect(opacity(), 1);
      unawaited(app.router.push<void>('/login'));
      await tester.pumpAndSettle();
      app.router.pop();
      await tester.pump();
      expect(x(), closeTo(16 - 20, 0.01));
      // It starts on the first frame this page is on stage again (its ticker
      // is muted while the page above still covers it).
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 110));
      expect(x(), inExclusiveRange(-4, 16));
      await tester.pump(const Duration(milliseconds: 111));
      expect(x(), 16);
    });

    testWidgets('closing it brings Log in back in from the left', (tester) async {
      final app = await AuthHarness.pump(
        tester,
        initial: '/login',
        reduceMotion: false,
        routes: {'/login': () => const LoginScreen(), '/forgot-password': () => const ForgotPasswordScreen()},
      );
      double x() => tester.getTopLeft(find.text('Welcome back')).dx;
      expect(x(), 16);
      unawaited(app.router.push<void>('/forgot-password'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome back'), findsNothing);
      app.router.pop();
      await tester.pump();
      expect(x(), closeTo(16 - 20, 0.01));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 221));
      expect(x(), 16);
    });

    testWidgets('dark: the page surface, text and field follow the auth palette', (tester) async {
      await _open(tester, brightness: Brightness.dark);
      final page = tester.widget<ColoredBox>(find.descendant(of: find.byType(AuthPage), matching: find.byType(ColoredBox)).first);
      expect(page.color, const Color(0xFF1C1B22));
      expect(tester.widget<Text>(find.text('Reset your password')).style!.color, const Color(0xFFF4F3F8));
      expect(AuthPalette.of(MeetifyyColors.dark).field, const Color(0xFF35333F));
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('text scale $scale: the form and the sent screen fit', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = await _open(tester);
        expect(tester.takeException(), isNull);
        _answer(app, (body) => jsonReply(200, {'exists': true, 'sent': true}));
        await _send(tester, 'alex@example.com');
        expect(tester.takeException(), isNull);
        expect(find.text('Check your email'), findsOneWidget);
      });
    }
  });
}

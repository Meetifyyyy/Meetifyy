import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/shared/errors/load_failed_state.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _Online extends OnlineStatus {
  _Online(this.online);

  final bool online;

  @override
  bool build() => online;
}

Future<void> _show(
  WidgetTester tester,
  Object? error, {
  Future<void> Function()? onRetry,
  bool online = true,
  String? message,
}) async {
  usePhone(tester, top: 0, bottom: 0);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [onlineProvider.overrideWith(() => _Online(online))],
      child: WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, _) => MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: LoadFailed(
            error: error,
            offlineMessage: 'Activities will load when you are back online.',
            message: message,
            onRetry: onRetry ?? () async {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a device with no network is the offline state, with nothing to tap', (tester) async {
    for (final error in <Object>[const NetworkFailure('no route'), const TimeoutFailure()]) {
      await _show(tester, error, online: false);
      expect(find.text("You're offline"), findsOneWidget);
      expect(find.text('Activities will load when you are back online.'), findsOneWidget);
      expect(find.text('Something went wrong'), findsNothing);
      expect(find.text('Try Again'), findsNothing);
    }
  });

  testWidgets('a device WITH a network whose request got no answer is never called offline', (tester) async {
    // A slow or failing server (timeout, DNS failure, server down) must not
    // tell someone with working internet that they are offline.
    for (final error in <Object>[const NetworkFailure('no route'), const TimeoutFailure()]) {
      await _show(tester, error);
      expect(find.text("You're offline"), findsNothing);
      expect(find.text("Couldn't reach Meetifyy"), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
    }
  });

  testWidgets('a long technical message passed by a screen is never shown', (tester) async {
    const raw = "GET /api/messages/c1/media: type 'Null' is not a subtype of type 'String' in type cast";
    await _show(tester, const DecodeFailure(raw), message: raw);
    expect(find.textContaining('subtype'), findsNothing);
    expect(find.text('There was an error loading the data.'), findsOneWidget);
  });

  testWidgets('a server or decoding failure is still Something went wrong, with Try Again', (tester) async {
    for (final error in <Object>[const HttpFailure(status: 500, message: 'x'), const DecodeFailure('shape')]) {
      await _show(tester, error);
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.text("You're offline"), findsNothing);
      expect(find.text('Try Again'), findsOneWidget);
    }
  });

  testWidgets('Try Again keeps the view and its size, shows a spinner for at least the minimum, taps are ignored meanwhile',
      (tester) async {
    var retries = 0;
    final answer = Completer<void>();
    await _show(
      tester,
      const HttpFailure(status: 500, message: 'x'),
      onRetry: () {
        retries++;
        return answer.future;
      },
    );
    final before = tester.getSize(find.byType(ErrorState));

    await tester.tap(find.text('Try Again'));
    await tester.pump();
    expect(find.byType(MeetifyySpinner), findsOneWidget);
    expect(find.byType(ErrorState), findsOneWidget);
    expect(tester.getSize(find.byType(ErrorState)), before);

    await tester.tap(find.byType(MeetifyySpinner), warnIfMissed: false);
    await tester.pump();
    expect(retries, 1);

    // The load answers at once; the spinner still shows out its minimum.
    answer.complete();
    await tester.pump(LoadFailed.minimumSpin ~/ 2);
    expect(find.byType(MeetifyySpinner), findsOneWidget);
    await tester.pump(LoadFailed.minimumSpin);
    expect(find.byType(MeetifyySpinner), findsNothing);
    expect(find.text('Try Again'), findsOneWidget);
    expect(tester.getSize(find.byType(ErrorState)), before);
  });

  testWidgets('a retry that throws does not break the view', (tester) async {
    await _show(
      tester,
      const HttpFailure(status: 500, message: 'x'),
      onRetry: () async => throw StateError('boom'),
    );
    await tester.tap(find.text('Try Again'));
    await tester.pump(LoadFailed.minimumSpin * 2);
    expect(find.text('Try Again'), findsOneWidget);
  });
}

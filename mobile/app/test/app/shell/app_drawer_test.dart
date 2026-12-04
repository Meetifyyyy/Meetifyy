import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/shell/app_drawer.dart';
import 'package:meetifyy/core/lifecycle/app_idle.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/realtime/realtime_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

import '../../support/fonts.dart';

class _Adapter implements HttpClientAdapter {
  final paths = <String>[];
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add(options.path);
    return ResponseBody.fromString(jsonEncode(<Object?>[]), 200, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
  }

  @override
  void close({bool force = false}) {}
}

class _Credentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens value) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  setUpAll(loadInter);
  late AppDrawerController controller;
  late List<String> events;

  Future<void> pump(WidgetTester tester, {bool lab = false}) async {
    usePhone(tester, top: 30, bottom: 48);
    controller = AppDrawerController();
    addTearDown(controller.dispose);
    events = [];
    final adapter = _Adapter();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialSessionProvider.overrideWithValue(
            SessionState.signedIn(
              CurrentUser.fromJson({
                'id': 'u-me',
                'username': 'aarav.k',
                'displayName': 'Aarav Kapoor',
                'followersCount': 1248,
                'followingCount': 191,
              }),
            ),
          ),
          appIdleProvider.overrideWith((ref) async {}),
          // No socket in this test: the drawer's communities box listens for
          // community events, which need none here.
          realtimeProvider.overrideWithValue(null),
          apiProvider.overrideWith(
            (ref) => MeetifyyApi(
              ApiClient(
                config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
                credentials: _Credentials(),
                adapter: adapter,
              ),
            ),
          ),
        ],
        child: WidgetsApp(
          color: const Color(0xFF2563EB),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: AppDrawer(
              controller: controller,
              actions: AppDrawerActions(
                onProfile: (list) => events.add('profile:${list ?? ''}'),
                onSettings: () => events.add('settings'),
                onCommunity: (id) => events.add('community:$id'),
                onAllCommunities: (any) => events.add('all:$any'),
                onComponentLab: lab ? () => events.add('lab') : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('opens to the measured layout and closes from the scrim', (tester) async {
    await pump(tester);
    expect(find.text('Aarav Kapoor'), findsNothing, reason: 'closed draws nothing');
    controller.open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    final half = tester.getTopLeft(find.bySemanticsLabel('Close menu')).dx;
    expect(half, lessThan(247));
    expect(half, greaterThan(150), reason: 'the open curve is front-loaded');
    await tester.pumpAndSettle();

    // drawer-light.json (393 × 876, status 30, navigation 48).
    expect(tester.getRect(find.bySemanticsLabel('Close menu')), const Rect.fromLTWH(247, 36, 44, 44));
    expect(tester.getTopLeft(find.byType(Wordmark)), const Offset(20, 50));
    expect(tester.getSize(find.byType(Wordmark)).height, 16);
    expect(tester.getRect(find.bySemanticsLabel(RegExp('^View profile'))).top, 90);
    expect(tester.getTopLeft(find.byType(MeetifyyAvatar)), const Offset(25, 103));
    expect(tester.getTopLeft(find.text('Aarav Kapoor')).dy, closeTo(109.2, 0.5));
    expect(find.text('@aarav.k'), findsOneWidget);
    expect(find.text('1,248'), findsOneWidget, reason: 'grouped like toLocaleString');
    expect(tester.getTopLeft(find.text('1,248')), const Offset(33, 169));
    expect(tester.getTopLeft(find.text('COMMUNITIES')).dy, closeTo(256.39, 0.6));
    expect(tester.getRect(find.bySemanticsLabel(RegExp('^Settings'))), const Rect.fromLTWH(12, 764, 227, 52));
    expect(tester.getTopLeft(find.bySemanticsLabel('Switch to dark mode')), const Offset(247, 770));

    await tester.tapAt(const Offset(360, 400));
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.text('Aarav Kapoor'), findsNothing);
  });

  testWidgets('after its first open the panel slides as one texture both ways', (tester) async {
    // Owner, 2026-11-25: opening and closing must be smooth and light. Impeller
    // has no raster cache, so a live panel re-draws its shadow, glass card and
    // lists every frame of the slide; a snapshot draws one texture.
    bool snapping() => tester.widget<SnapshotWidget>(find.byType(SnapshotWidget)).controller.allowSnapshotting;
    await pump(tester);
    controller.open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(snapping(), isFalse, reason: 'the first open stays live while the content fills in');
    await tester.pumpAndSettle();
    expect(snapping(), isFalse, reason: 'open and at rest: live');
    controller.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(snapping(), isTrue, reason: 'closing slides a texture');
    await tester.pumpAndSettle();
    controller.open();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(snapping(), isTrue, reason: 'later opens slide a texture too');
    await tester.pumpAndSettle();
    expect(snapping(), isFalse, reason: 'live again once open');
  });

  testWidgets('slid left it closes; a short slide springs back open', (tester) async {
    await pump(tester);
    controller.open();
    await tester.pumpAndSettle();
    await tester.timedDrag(find.text('Aarav Kapoor'), const Offset(-40, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(controller.isOpen, isTrue, reason: 'a short slow slide is not a close');
    expect(tester.getTopLeft(find.bySemanticsLabel('Close menu')).dx, 247, reason: 'back at rest');

    await tester.timedDrag(find.text('Aarav Kapoor'), const Offset(-160, 0), const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.text('Aarav Kapoor'), findsNothing);

    controller.open();
    await tester.pumpAndSettle();
    await tester.fling(find.text('Aarav Kapoor'), const Offset(-60, 0), 1200);
    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse, reason: 'a quick flick closes it');
  });

  testWidgets('links report where to go; the communities box opens', (tester) async {
    await pump(tester);
    controller.open();
    await tester.pumpAndSettle();
    await tester.tap(find.text('1,248'));
    await tester.tap(find.bySemanticsLabel(RegExp('^View profile')));
    await tester.tap(find.bySemanticsLabel(RegExp('^Settings')));
    expect(events, ['profile:followers', 'profile:', 'settings']);

    await tester.tap(find.text('COMMUNITIES'));
    await tester.pumpAndSettle();
    expect(find.text('You haven’t joined any yet'), findsOneWidget);
    await tester.tap(find.text('Explore communities'));
    expect(events.last, 'all:false');
  });

  testWidgets('development builds: a Component Lab row above Settings', (tester) async {
    await pump(tester);
    controller.open();
    await tester.pumpAndSettle();
    expect(find.text('Component Lab'), findsNothing, reason: 'absent without the callback');
    await tester.pumpWidget(const SizedBox());

    await pump(tester, lab: true);
    controller.open();
    await tester.pumpAndSettle();
    // The footer grows by one 52 px row; Settings keeps its place at the bottom.
    expect(tester.getRect(find.bySemanticsLabel(RegExp('^Component Lab'))), const Rect.fromLTWH(12, 712, 275, 52));
    expect(tester.getRect(find.bySemanticsLabel(RegExp('^Settings'))), const Rect.fromLTWH(12, 764, 227, 52));
    await tester.tap(find.bySemanticsLabel(RegExp('^Component Lab')));
    expect(events, ['lab']);
  });

  testWidgets('warmUp stays hidden until open and close glides smoothly', (tester) async {
    await pump(tester);
    controller.warmUp();
    await tester.pump();
    expect(controller.isOpen, isFalse);
    expect(find.text('Aarav Kapoor'), findsNothing, reason: 'warmUp stays offstage until open');

    controller.open();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.bySemanticsLabel('Close menu')).dx, 247);

    controller.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final closingDx = tester.getTopLeft(find.bySemanticsLabel('Close menu')).dx;
    expect(closingDx, lessThan(180), reason: 'close curve is front-loaded and responsive, not sluggish');
    expect(closingDx, greaterThan(-150), reason: 'close glides smoothly across its 240 ms duration');

    await tester.pumpAndSettle();
    expect(controller.isOpen, isFalse);
    expect(find.text('Aarav Kapoor'), findsNothing);
  });
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/update_gate.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/theme/theme_controller.dart';
import 'package:meetifyy/core/version/version_gate.dart';
import 'package:meetifyy/core/version/version_policy.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

class _NoCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.answer);

  ResponseBody Function() answer;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    calls++;
    return answer();
  }

  @override
  void close({bool force = false}) {}
}

const _store = 'https://play.google.com/store/apps/details?id=app.meetifyy';

/// The mock API's version answers (tool/parity/web_reference/mock_api.mjs).
ResponseBody _policy({String minimum = '0.0.0', String latest = '0.0.0', String url = _store}) => ResponseBody.fromString(
      jsonEncode({
        'android': {'minimumVersion': minimum, 'latestVersion': latest, 'updateUrl': url},
      }),
      200,
      headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
    );

ResponseBody _down() => ResponseBody.fromString('{}', 503, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

/// Lets the client's real asynchrony (Dio's stream handling) finish, then
/// builds what it decided.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  late _Adapter adapter;
  late Duration now;

  setUp(() {
    adapter = _Adapter(_policy);
    now = const Duration(minutes: 1);
  });

  Future<void> pump(WidgetTester tester, {String? version = '99.0.0', Brightness brightness = Brightness.light}) async {
    await loadInter();
    tester.view.physicalSize = const Size(1080.75, 2409);
    tester.view.devicePixelRatio = 2.75;
    tester.view.padding = const FakeViewPadding(top: 30 * 2.75, bottom: 48 * 2.75);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appVersionProvider.overrideWithValue(version),
          monotonicClockProvider.overrideWithValue(() => now),
          apiProvider.overrideWith(
            (ref) => MeetifyyApi(
              ApiClient(
                config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
                credentials: _NoCredentials(),
                onSessionExpired: () {},
                adapter: adapter,
              ),
            ),
          ),
        ],
        child: WidgetsApp(
          color: const Color(0xFF2563EB),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.of(brightness),
            child: const UpdateGate(child: Center(child: Text('the app'))),
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  testWidgets('below the minimum: the wall, laid out as the shipped app (393 × 876)', (tester) async {
    adapter.answer = () => _policy(minimum: '100.0.0', latest: '100.0.0');
    await pump(tester);
    expect(find.text('the app'), findsNothing);
    expect(find.text('Time to update'), findsOneWidget);

    // Measured: tool/parity/web_reference, --scenario update-blocked.
    final logo = tester.getRect(find.byType(Image));
    expect(logo.left, closeTo(137.55, 0.05));
    expect(logo.top, closeTo(254.36, 0.6));
    expect(logo.width, closeTo(117.89, 0.05));
    final title = tester.getRect(find.text('Time to update'));
    expect(title.top, closeTo(388.25, 0.6));
    expect(title.height, closeTo(29, 0.01));
    final body = tester.getRect(find.textContaining('no longer supported'));
    expect(body.top, closeTo(433.25, 0.6));
    // Three lines at 1.5: 68.4 on the web. The text engine rounds each line to
    // a whole logical pixel (23, not 22.8), so 69 here (R-02).
    expect(body.height, closeTo(68.39, 0.65));
    final button = tester.getRect(find.ancestor(of: find.text('Update Meetifyy'), matching: find.byType(Container)).first);
    expect(button.top, closeTo(525.64, 0.6));
    expect(button.height, 48);
    expect(button.width, closeTo(175.64, 2));
  });

  testWidgets('the wall follows the dark theme (D-054)', (tester) async {
    adapter.answer = () => _policy(minimum: '100.0.0');
    await pump(tester, brightness: Brightness.dark);
    final box = tester.widget<ColoredBox>(
      find.descendant(of: find.byType(UpdateWall), matching: find.byType(ColoredBox)).first,
    );
    expect(box.color, MeetifyyColors.dark.surfaceScreenCompact);
  });

  testWidgets('without a store link the wall says where to update', (tester) async {
    adapter.answer = () => _policy(minimum: '100.0.0', url: '');
    await pump(tester);
    expect(find.text('Update Meetifyy'), findsNothing);
    expect(find.text('Please update Meetifyy from your app store.'), findsOneWidget);
  });

  testWidgets('below the latest: the banner over the app, until dismissed', (tester) async {
    adapter.answer = () => _policy(latest: '100.0.0');
    await pump(tester);
    expect(find.text('the app'), findsOneWidget);

    // Measured: --scenario update-outdated, navigation inset 48.
    final text = tester.getRect(find.text('A new version of Meetifyy is available.'));
    expect(text.left, closeTo(26.39, 0.02));
    expect(text.top, closeTo(709.41, 0.1));
    expect(text.width, closeTo(214.52, 0.1));
    final update = tester.getRect(find.ancestor(of: find.text('Update'), matching: find.byType(Container)).first);
    expect(update.left, closeTo(248.91, 0.1));
    expect(update.top, closeTo(708.41, 0.1));
    expect(update.height, 36);
    final dismiss = tester.getRect(find.bySemanticsLabel('Dismiss'));
    expect(dismiss.left, closeTo(333, 0.01));
    expect(dismiss.top, closeTo(706.41, 0.1));
    expect(dismiss.size, const Size(40, 40));

    await tester.tap(find.bySemanticsLabel('Dismiss'));
    await tester.pump();
    expect(find.text('A new version of Meetifyy is available.'), findsNothing);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('fails open: no answer, or no installed version, shows the app', (tester) async {
    adapter.answer = _down;
    await pump(tester);
    expect(find.text('the app'), findsOneWidget);
    expect(find.byType(UpdateWall), findsNothing);
  });

  testWidgets('an unknown installed version is never checked', (tester) async {
    adapter.answer = () => _policy(minimum: '100.0.0');
    await pump(tester, version: null);
    expect(adapter.calls, 0);
    expect(find.text('the app'), findsOneWidget);
  });

  testWidgets('a return to the foreground re-checks after five minutes, not before', (tester) async {
    await pump(tester);
    expect(adapter.calls, 1);
    final binding = tester.binding;

    Future<void> leaveAndReturn() async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        binding.handleAppLifecycleStateChanged(state);
      }
      await _settle(tester);
    }

    now += const Duration(minutes: 4);
    await leaveAndReturn();
    expect(adapter.calls, 1);

    // The server raised the minimum meanwhile.
    adapter.answer = () => _policy(minimum: '100.0.0');
    now += const Duration(minutes: 2);
    await leaveAndReturn();
    expect(adapter.calls, 2);
    expect(find.byType(UpdateWall), findsOneWidget);
  });

  test('the verdict the mock scenarios produce', () {
    expect(evaluateVersion(current: '99.0.0', minimum: '100.0.0', latest: '100.0.0'), VersionVerdict.blocked);
    expect(evaluateVersion(current: '99.0.0', minimum: '0.0.0', latest: '100.0.0'), VersionVerdict.outdated);
  });
}

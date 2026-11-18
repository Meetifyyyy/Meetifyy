import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/shared/widgets/app_pull_to_refresh.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

class _Online extends OnlineStatus {
  _Online(this.online);

  final bool online;

  @override
  bool build() => online;
}

Future<ProviderContainer> _pump(WidgetTester tester, {required bool online, bool quiet = false, required VoidCallback onRefresh}) async {
  usePhone(tester, top: 0, bottom: 0);
  final container = ProviderContainer.test(overrides: [onlineProvider.overrideWith(() => _Online(online))]);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, _) => MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: ToastHost(
            controller: container.read(toastsProvider),
            child: AppPullToRefresh(
              quietOffline: quiet,
              onRefresh: () async => onRefresh(),
              child: ListView(children: [for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('Row $i'))]),
            ),
          ),
        ),
      ),
    ),
  );
  return container;
}

Future<void> _pullAndRelease(WidgetTester tester) async {
  final gesture = await tester.startGesture(const Offset(200, 200));
  for (var i = 0; i < 15; i++) {
    await gesture.moveBy(const Offset(0, 10));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await gesture.up();
  await tester.pump();
}

void main() {
  testWidgets("offline: a pull shows the centred \"You're offline\" notice and does not reload", (tester) async {
    var reloads = 0;
    final container = await _pump(tester, online: false, onRefresh: () => reloads++);
    await _pullAndRelease(tester);
    final toast = container.read(toastsProvider).current;
    expect(toast?.message, "You're offline");
    expect(toast?.position, ToastPosition.center);
    expect(reloads, 0);
    await tester.pumpAndSettle();
  });

  testWidgets('a screen showing saved content only settles', (tester) async {
    var reloads = 0;
    final container = await _pump(tester, online: false, quiet: true, onRefresh: () => reloads++);
    await _pullAndRelease(tester);
    expect(container.read(toastsProvider).current, isNull);
    expect(reloads, 0);
    await tester.pumpAndSettle();
  });

  testWidgets('online: the pull reloads', (tester) async {
    var reloads = 0;
    await _pump(tester, online: true, onRefresh: () => reloads++);
    await _pullAndRelease(tester);
    expect(reloads, 1);
    await tester.pumpAndSettle();
  });
}

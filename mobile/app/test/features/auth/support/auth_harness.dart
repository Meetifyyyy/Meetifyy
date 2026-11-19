import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// A session store in memory.
class MemoryStore implements SessionStore {
  SessionTokens? tokens;
  Map<String, Object?>? profile;
  @override
  Future<SessionTokens?> read() async => tokens;
  @override
  Future<void> save(SessionTokens value) async => tokens = value;
  @override
  Future<void> clear() async => tokens = null;
  @override
  Future<Map<String, Object?>?> readProfile() async => profile;
  @override
  Future<void> saveProfile(Map<String, Object?> value) async => profile = value;
  @override
  Future<void> clearProfile() async => profile = null;
}

/// Answers every request with [handler] and records them.
class FakeServer implements HttpClientAdapter {
  ResponseBody Function(RequestOptions request) handler = (request) => ResponseBody.fromString('{}', 404);
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

/// A JSON answer.
ResponseBody jsonReply(int status, Object body) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});

/// The signed-out auth pages on the I2208 against [FakeServer]: the routes
/// given (as `path → page`), starting at [initial], under a real router.
class AuthHarness {
  AuthHarness._(this.container, this.server, this.store, this.router);

  final ProviderContainer container;
  final FakeServer server;
  final MemoryStore store;
  final GoRouter router;

  static Future<AuthHarness> pump(
    WidgetTester tester, {
    required Map<String, Widget Function()> routes,
    required String initial,
    Brightness brightness = Brightness.light,
    double top = I2208.statusBar,
    double bottom = I2208.navigationBar,
    bool reduceMotion = true,
    bool settle = true,
  }) async {
    usePhone(tester, top: top, bottom: bottom);
    if (reduceMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    final store = MemoryStore();
    final server = FakeServer();
    late ProviderContainer container;
    container = ProviderContainer(
      overrides: [
        sessionStoreProvider.overrideWithValue(store),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () => container.read(sessionControllerProvider.notifier).sessionRefused(),
              adapter: server,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: initial,
      routes: [
        for (final MapEntry(key: path, value: page) in routes.entries)
          GoRoute(path: path, pageBuilder: (context, state) => MeetifyyPage.of(state, page())),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: WidgetsApp.router(
          routerConfig: router,
          color: const Color(0xFF5C47FA),
          localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
          builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.of(brightness), child: child!),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
    return AuthHarness._(container, server, store, router);
  }
}

/// The text field labelled [label].
Finder authField(String label) => find.descendant(of: find.bySemanticsLabel(label), matching: find.byType(EditableText));

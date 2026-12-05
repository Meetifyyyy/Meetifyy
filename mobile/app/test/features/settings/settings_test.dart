import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/feedback/toasts.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/core/platform/url_launcher_service.dart';
import 'package:meetifyy/core/platform/verification_camera.dart';
import 'package:meetifyy/core/push/push_platform.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/storage/cache_maintenance.dart';
import 'package:meetifyy/core/storage/local_flags.dart';
import 'package:meetifyy/core/updates/patch_updater.dart';
import 'package:meetifyy/core/version/version_gate.dart';
import 'package:meetifyy/features/settings/domain/settings_tree.dart';
import 'package:meetifyy/features/settings/application/settings_controller.dart';
import 'package:meetifyy/features/settings/panels/contact_panel.dart';
import 'package:meetifyy/features/settings/settings.dart';
import 'package:meetifyy/shared/widgets/app_select.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../support/keyboard.dart';

class _FakeSessionStore implements SessionStore {
  Map<String, Object?>? savedProfile;

  @override
  Future<SessionTokens?> read() async => SessionTokens(
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
        sessionId: 'sess-1',
        accessExpiresAt: DateTime.utc(2099),
      );

  @override
  Future<void> save(SessionTokens tokens) async {}

  @override
  Future<void> clear() async {}

  @override
  Future<Map<String, Object?>?> readProfile() async => savedProfile;

  @override
  Future<void> saveProfile(Map<String, Object?> profile) async => savedProfile = profile;

  @override
  Future<void> clearProfile() async => savedProfile = null;
}

class _MemoryFlags implements LocalFlagsStore {
  final Map<String, String> data = {};

  @override
  Future<String?> readString(String key) async => data[key];

  @override
  Future<void> writeString(String key, String value) async => data[key] = value;

  @override
  Future<void> remove(String key) async => data.remove(key);
}

class _FixedOnlineStatus extends OnlineStatus {
  _FixedOnlineStatus(this._initial);

  final bool _initial;

  @override
  bool build() => _initial;
}

class _FakeCacheMaintenance implements CacheMaintenanceService {
  _FakeCacheMaintenance({this.bytes = 4 * 1024 * 1024});

  int? bytes;
  int clearCalls = 0;

  @override
  Future<int?> estimateUsageBytes() async => bytes;

  @override
  Future<bool> clearCachedData() async {
    clearCalls++;
    bytes = 0;
    return true;
  }
}

class _FakeVerificationCamera implements VerificationCameraService {
  _FakeVerificationCamera({this.result});

  Uint8List? result;
  int openSettingsCalls = 0;
  VerificationCaptureMode? lastMode;

  @override
  Future<Uint8List?> capture(VerificationCaptureMode mode) async {
    lastMode = mode;
    return result;
  }

  @override
  Future<bool> openAppSettings() async {
    openSettingsCalls++;
    return true;
  }
}

class _FakePushPlatform implements PushPlatform {
  _FakePushPlatform({
    this.configured = true,
    this.permission = PushPermissionStatus.granted,
  });

  bool configured;
  PushPermissionStatus permission;
  int openSettingsCalls = 0;

  @override
  Future<bool> isConfigured() async => configured;

  @override
  Future<PushPermissionStatus> getPermissionStatus() async => permission;

  @override
  Future<PushPermissionStatus> requestPermission() async => permission;

  @override
  Future<void> ensureChannels() async {}

  @override
  Future<String?> getToken() async => 'fcm-token-12345678901234567890';

  @override
  Future<void> deleteToken() async {}

  @override
  Future<void> clearDelivered() async {}

  @override
  Future<void> openSettings() async => openSettingsCalls++;

  @override
  Future<Map<String, Object?>?> takeInitialTap() async => null;

  @override
  Stream<Map<String, Object?>> get notificationTaps => const Stream.empty();

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  void dispose() {}
}

class _RouteAdapter implements HttpClientAdapter {
  _RouteAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final List<(String method, String path, Object? data)> log = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    log.add((options.method, options.path, options.data));
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, {int status = 200}) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );

CurrentUser _sampleUser({
  bool needsGender = false,
  bool needsPersonalEmail = false,
  String verificationStatus = 'UNVERIFIED',
}) =>
    CurrentUser.fromJson({
      'id': 'u-1',
      'username': 'priya',
      'displayName': 'Priya Sharma',
      'bio': 'CS student',
      'email': 'priya@gmail.com',
      'gender': needsGender ? null : 'FEMALE',
      'birthday': '2004-05-12',
      'course': 'btech',
      'branch': 'cse',
      'passingYear': 2027,
      'verificationStatus': verificationStatus,
      'profileCompletion': {
        'needsGender': needsGender,
        'needsPersonalEmail': needsPersonalEmail,
        'promptSnoozed': false,
      },
      'settings': {
        'emailNotifs': true,
        'privateProfile': false,
        'showOnlineStatus': true,
        'readReceipts': true,
      },
    });

Future<GoRouter> _pumpSettings(
  WidgetTester tester, {
  required String initialLocation,
  required _RouteAdapter adapter,
  CurrentUser? user,
  bool online = true,
  _FakeCacheMaintenance? cache,
  _FakeVerificationCamera? camera,
  _FakePushPlatform? pushPlatform,
  List<Uri>? launchedUrls,
  int? patch,
}) async {
  usePhone(tester, top: 32, bottom: 24);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

  final store = _FakeSessionStore();
  final signedInUser = user ?? _sampleUser();
  final flags = _MemoryFlags();
  final toasts = ToastController();
  addTearDown(toasts.dispose);

  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: Routes.home, builder: (_, _) => const Text('Home Screen')),
      GoRoute(path: Routes.opening, builder: (_, _) => const Text('Opening Screen')),
      GoRoute(path: Routes.about, builder: (_, _) => const Text('About Target')),
      GoRoute(
        path: '/privacy-policy',
        builder: (_, _) => const Text('Privacy Policy Target'),
      ),
      GoRoute(
        path: '/help-and-support',
        builder: (_, state) => Text('WebHelp ${state.uri.query}'),
      ),
      GoRoute(
        path: Routes.settings,
        builder: (_, _) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/settings/:panel',
        builder: (_, state) => SettingsScreen(
          panelSlug: state.pathParameters['panel'],
          helpView: state.uri.queryParameters['view'],
        ),
      ),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        initialSessionProvider.overrideWithValue(SessionState.signedIn(signedInUser)),
        sessionStoreProvider.overrideWithValue(store),
        localFlagsProvider.overrideWithValue(flags),
        toastsProvider.overrideWithValue(toasts),
        onlineProvider.overrideWith(() => _FixedOnlineStatus(online)),
        appVersionProvider.overrideWithValue('2.0.0+3'),
        currentPatchProvider.overrideWithValue(patch),
        timezoneProvider.overrideWithValue(() async => 'Asia/Kolkata'),
        cacheMaintenanceProvider.overrideWithValue(cache ?? _FakeCacheMaintenance()),
        verificationCameraProvider.overrideWithValue(camera ?? _FakeVerificationCamera()),
        pushPlatformProvider.overrideWithValue(pushPlatform ?? _FakePushPlatform()),
        externalUrlLauncherProvider.overrideWithValue((uri, {mode = LaunchMode.externalApplication}) async {
          launchedUrls?.add(uri);
          return true;
        }),
        appConfigProvider.overrideWithValue(
          AppConfig.parse(const {
            'MEETIFYY_ENV': 'development',
            'MEETIFYY_API_URL': 'https://api.example.test',
            'MEETIFYY_SITE_URL': 'https://dev.meetifyy.app',
            'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
            'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
          }),
        ),
        apiProvider.overrideWithValue(
          MeetifyyApi(
            ApiClient(
              config: ApiConfig(
                baseUrl: Uri.parse('https://api.example.test'),
                userAgent: 'MeetifyyTest/1.0',
              ),
              credentials: store,
              adapter: adapter,
            ),
          ),
        ),
      ],
      child: MeetifyyTheme(
        data: MeetifyyThemeData.light,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ToastHost(
            controller: toasts,
            child: WidgetsApp.router(
              color: const Color(0xFFFFFFFF),
              routerConfig: router,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

_RouteAdapter _defaultAdapter({
  ResponseBody? Function(RequestOptions)? override,
}) =>
    _RouteAdapter((opts) {
      final custom = override?.call(opts);
      if (custom != null) return custom;
      switch ('${opts.method} ${opts.path}') {
        case 'POST /api/auth/sync':
          return _json({'user': _sampleUser().json, 'meta': const <String, Object?>{}});
        case 'GET /api/users/me/settings':
          return _json({
            'id': 's1',
            'userId': 'u-1',
            'emailNotifs': true,
            'privateProfile': false,
            'showOnlineStatus': true,
            'readReceipts': true,
          });
        case 'PATCH /api/users/me/settings':
          final body = Map<String, Object?>.from(opts.data as Map);
          return _json({
            'id': 's1',
            'userId': 'u-1',
            'emailNotifs': body['emailNotifs'] ?? true,
            'privateProfile': body['privateProfile'] ?? false,
            'showOnlineStatus': body['showOnlineStatus'] ?? true,
            'readReceipts': body['readReceipts'] ?? true,
          });
        case 'PATCH /api/users/me':
          final patch = Map<String, Object?>.from(opts.data as Map);
          return _json({..._sampleUser().json, ...patch});
        case 'GET /health':
          return _json({'status': 'ok'});
        default:
          return _json({});
      }
    });

void main() {
  group('P11 domain helpers', () {
    test('formatCacheUsage matches Capacitor thresholds', () {
      expect(formatCacheUsage(null), isNull);
      expect(formatCacheUsage(512 * 1024), 'Uses less than 1 MB on this device');
      expect(formatCacheUsage((2.4 * 1024 * 1024).round()), 'Uses about 2.4 MB on this device');
      expect(formatCacheUsage(42 * 1024 * 1024), 'Uses about 42 MB on this device');
      expect(formatCacheUsage((1.5 * 1024 * 1024 * 1024).round()), 'Uses about 1.5 GB on this device');
    });

    test('validatePasswordChange enforces 8 chars, 72 UTF-8 bytes, difference, and match', () {
      expect(
        validatePasswordChange(currentPassword: '', newPassword: 'short', confirmPassword: 'x'),
        {
          'current': 'Current password is required',
          'new': 'Password must be at least 8 characters.',
          'confirm': 'Passwords do not match',
        },
      );
      expect(
        validatePasswordChange(
          currentPassword: 'same-password',
          newPassword: 'same-password',
          confirmPassword: 'same-password',
        )['new'],
        'Must differ from your current password',
      );
      // 20 4-byte emoji = 80 UTF-8 bytes > 72 bcrypt limit
      final emoji73 = '😀' * 20;
      expect(
        validatePasswordChange(
          currentPassword: 'old-password',
          newPassword: emoji73,
          confirmPassword: emoji73,
        )['new'],
        "Password can't exceed 72 characters.",
      );
    });

    test('canonicalSettingsSlug resolves aliases and rejects unknown slugs', () {
      expect(canonicalSettingsSlug('help-and-support'), 'help');
      expect(canonicalSettingsSlug('help-support'), 'help');
      expect(canonicalSettingsSlug('devices'), 'devices');
      expect(canonicalSettingsSlug('account'), 'account');
      expect(canonicalSettingsSlug('nonexistent'), isNull);
    });
  });

  group('The keyboard', () {
    testWidgets('leaves the blocked contacts search in view', (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) => switch ('${opts.method} ${opts.path}') {
          'GET /api/settings/blocked-contacts' => _json({
              'contacts': [
                for (var i = 0; i < 12; i++) {'id': 'b$i', 'displayName': 'Blocked $i', 'username': 'blocked$i'},
              ],
            }),
          _ => null,
        },
      );
      await _pumpSettings(tester, initialLocation: '/settings/blocked-contacts', adapter: adapter);
      await expectClearOfKeyboard(tester, find.byType(EditableText));
    });

    testWidgets('leaves the password prompt, then the new email, in view', (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) => switch ('${opts.method} ${opts.path}') {
          'GET /api/account/reauth' => _json(['password']),
          'POST /api/account/reauth/password' => _json({
              'reauthToken': 'grant-1',
              'expiresAt': DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
            }),
          _ => null,
        },
      );
      await _pumpSettings(tester, initialLocation: '/settings/email', adapter: adapter);
      await tester.tap(find.text('Change sign-in email'));
      await tester.pumpAndSettle();

      await expectClearOfKeyboard(tester, find.byType(EditableText).last);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      await expectClearOfKeyboard(tester, find.byType(EditableText));
    });

    testWidgets('leaves every field of a support request in view', (tester) async {
      await _pumpSettings(tester, initialLocation: '/settings/help', adapter: _defaultAdapter());
      await tester.ensureVisible(find.text('Report a problem'));
      await tester.tap(find.text('Report a problem'));
      await tester.pumpAndSettle();
      final sheet = find.descendant(
        of: find.byWidgetPredicate((w) => '${w.runtimeType}' == '_SupportRequestSheetBody'),
        matching: find.byType(EditableText),
      );
      final fields = sheet.evaluate().length;
      expect(fields, greaterThan(0));
      for (var i = 0; i < fields; i++) {
        await expectClearOfKeyboard(tester, sheet.at(i));
      }
    });
  });

  group('P11 Settings screens & panels', () {
    testWidgets('Settings root shows all categories when online and folds to Log Out when offline',
        (tester) async {
      await _pumpSettings(
        tester,
        initialLocation: Routes.settings,
        adapter: _defaultAdapter(),
        online: true,
      );
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Account'), findsOneWidget);
      expect(find.text('Interests & Topics'), findsNothing);
      expect(find.text('Privacy & Security'), findsOneWidget);
      expect(find.text('Visibility'), findsOneWidget);
      expect(find.text('Notifications'), findsOneWidget);
      expect(find.text('Help & Support'), findsAtLeastNWidgets(1));
      expect(find.text('Log Out'), findsOneWidget);
      expect(find.text('Cookie Policy'), findsNothing); // omitted on mobile

      await _pumpSettings(
        tester,
        initialLocation: Routes.settings,
        adapter: _defaultAdapter(),
        online: false,
      );
      expect(find.text('Log Out').hitTestable(), findsOneWidget);
      // Only Log Out (owner, 2026-12-05): the rest is not built at all, not
      // merely hidden, and no offline message is added.
      expect(find.text('Privacy Policy'), findsNothing);
      expect(find.text('Account'), findsNothing);
      expect(find.textContaining('back online'), findsNothing);
      // Nothing keeps animating (the phone's UI test tools hung on this page).
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('the About line shows the version, and the patch only when one is installed', (tester) async {
      await _pumpSettings(tester, initialLocation: Routes.settings, adapter: _defaultAdapter());
      expect(find.text('Meetifyy · v2.0.0'), findsOneWidget);
      expect(find.textContaining('patch'), findsNothing);

      await _pumpSettings(tester, initialLocation: Routes.settings, adapter: _defaultAdapter(), patch: 3);
      expect(find.text('Meetifyy · v2.0.0 · patch 3'), findsOneWidget);
    });

    testWidgets('Privacy & Security shows cache usage, Storage & Privacy sheet, and Clear cached data',
        (tester) async {
      final cache = _FakeCacheMaintenance(bytes: (3.2 * 1024 * 1024).round());
      await _pumpSettings(
        tester,
        initialLocation: '/settings/privacy-security',
        adapter: _defaultAdapter(),
        cache: cache,
      );

      expect(find.text('Privacy & Security'), findsOneWidget);
      expect(find.text('Storage & Privacy'), findsOneWidget);
      expect(find.text('Clear cached data'), findsOneWidget);
      expect(find.text('Uses about 3.2 MB on this device'), findsOneWidget);
      expect(find.text('Delete Account'), findsOneWidget);

      // Open Storage & Privacy sheet
      await tester.tap(find.text('Storage & Privacy'));
      await tester.pumpAndSettle();
      expect(find.text('How Meetifyy Uses Storage'), findsOneWidget);
      expect(find.text('Essential storage only. No advertising tracking.'), findsOneWidget);
      await tester.ensureVisible(find.text('Got it'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();

      // Clear cached data confirmation
      await tester.tap(find.text('Clear cached data'));
      await tester.pumpAndSettle();
      expect(find.text('Clear cached data?'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(cache.clearCalls, 1);
      expect(find.text('Uses less than 1 MB on this device'), findsOneWidget);
    });

    testWidgets('Edit Profile guards unsaved changes on Back and saves cleanly', (tester) async {
      final adapter = _defaultAdapter();
      await _pumpSettings(
        tester,
        initialLocation: '/settings/profile',
        adapter: adapter,
      );

      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('Save Changes'), findsOneWidget);

      // Modify Display Name
      final displayField = find.byType(EditableText).first;
      await tester.enterText(displayField, 'Priya S.');
      await tester.pump();

      // Back triggers Discard changes confirmation
      await tester.tap(find.bySemanticsLabel('Go back'));
      await tester.pumpAndSettle();
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();

      // Save posts PATCH /api/users/me
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      expect(
        adapter.log.any((e) => e.$1 == 'PATCH' && e.$2 == '/api/users/me'),
        isTrue,
      );
      expect(find.text('Profile updated'), findsOneWidget);
    });

    testWidgets('Visibility switches save optimistically and roll back on server failure',
        (tester) async {
      var failPatch = true;
      final adapter = _defaultAdapter(
        override: (opts) {
          if (opts.method == 'PATCH' && opts.path == '/api/users/me/settings' && failPatch) {
            return _json({'message': 'Server unavailable'}, status: 500);
          }
          return null;
        },
      );
      await _pumpSettings(
        tester,
        initialLocation: '/settings/privacy',
        adapter: adapter,
      );

      expect(find.text('Visibility Settings'), findsOneWidget);
      expect(find.text('Private Profile'), findsOneWidget);

      await tester.tap(find.text('Private Profile'));
      await tester.pump(const Duration(milliseconds: 100));
      // Rolled back on error and showed toast
      // A 5xx is never shown in the server's words (ApiFailure.message rule).
      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
      await tester.pumpAndSettle();

      failPatch = false;
      await tester.tap(find.text('Private Profile'));
      await tester.pumpAndSettle();
      expect(
        adapter.log.where((e) => e.$1 == 'PATCH' && e.$2 == '/api/users/me/settings').length,
        2,
      );
    });

    testWidgets('Who can contact me: quick taps end on the last choice, a failed save goes back',
        (tester) async {
      var failPatch = false;
      final adapter = _defaultAdapter(
        override: (opts) {
          if (opts.path != '/api/users/me/settings') return null;
          if (opts.method == 'GET') return _json({'whoCanAddToGroups': 'following'});
          return failPatch ? _json({'message': 'no'}, status: 500) : _json({});
        },
      );
      await _pumpSettings(tester, initialLocation: '/settings/contact', adapter: adapter);
      List<Object?> saves() => [
            for (final e in adapter.log)
              if (e.$1 == 'PATCH') e.$3,
          ];
      Finder field(String name) => find.byWidgetPredicate(
            (w) => w is AppSelect && w.semanticLabel == name,
          );
      String shown(String name) => tester.widget<AppSelect>(field(name)).value;
      Future<void> pick(String name, String option) async {
        await tester.tap(field(name));
        await tester.pumpAndSettle();
        await tester.tap(find.text(option).last);
        await tester.pumpAndSettle();
      }

      expect(shown('Add me to groups'), 'following');
      expect(shown('Invite me to activities'), 'everyone');

      final ctrl = ProviderScope.containerOf(tester.element(find.byType(ContactPanel)))
          .read(settingsControllerProvider.notifier);
      unawaited(ctrl.chooseContact('whoCanAddToGroups', 'everyone'));
      unawaited(ctrl.chooseContact('whoCanAddToGroups', 'following'));
      unawaited(ctrl.chooseContact('whoCanAddToGroups', 'nobody'));
      await tester.pumpAndSettle();
      expect(saves(), [
        {'whoCanAddToGroups': 'everyone'},
        {'whoCanAddToGroups': 'nobody'},
      ]);
      expect(shown('Add me to groups'), 'nobody');
      expect(find.text('No one'), findsOneWidget);

      failPatch = true;
      await pick('Add me to groups', 'Everyone');
      expect(shown('Add me to groups'), 'nobody');
      expect(find.text("Couldn't save your choice. Try again."), findsOneWidget);
    });

    testWidgets('Who can contact me works from a keyboard', (tester) async {
      final adapter = _defaultAdapter();
      await _pumpSettings(tester, initialLocation: '/settings/contact', adapter: adapter);
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.tab);
      await press(LogicalKeyboardKey.enter);
      expect(find.text('People I follow'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.enter);
      expect(
        [for (final e in adapter.log) if (e.$1 == 'PATCH') e.$3],
        [{'whoCanAddToGroups': 'following'}],
      );
      // Closed, with the focus back on the same field.
      await press(LogicalKeyboardKey.enter);
      expect(find.text('No one'), findsOneWidget);
      await press(LogicalKeyboardKey.escape);
      expect(find.text('No one'), findsNothing);
    });

    testWidgets('Who can contact me fits a narrow screen with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpSettings(
        tester,
        initialLocation: '/settings/contact',
        adapter: _defaultAdapter(),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopLeft(find.byType(AppSelect).first).dy,
        greaterThan(tester.getBottomLeft(find.text('Who can add or invite you')).dy),
      );
    });

    testWidgets('Devices panel lists active sessions and supports revoking one & all others',
        (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) {
          switch ('${opts.method} ${opts.path}') {
            case 'GET /api/auth/sessions':
              return _json([
                {
                  'id': 's-cur',
                  'deviceName': 'Pixel 8',
                  'client': 'app',
                  'current': true,
                  'lastActiveAt': DateTime.now().toIso8601String(),
                },
                {
                  'id': 's-web',
                  'deviceName': 'Chrome on Linux',
                  'client': 'web',
                  'current': false,
                  'lastActiveAt':
                      DateTime.now().subtract(const Duration(hours: 2)).toIso8601String(),
                },
              ]);
            case 'POST /api/auth/sessions/revoke-all':
              return _json({'success': true, 'revoked': 1, 'scope': 'others'});
            default:
              return null;
          }
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/devices',
        adapter: adapter,
      );

      expect(find.text('Pixel 8'), findsOneWidget);
      expect(find.text('Meetifyy app · Active now'), findsOneWidget);
      expect(find.text('Chrome on Linux'), findsOneWidget);
      expect(find.text('Sign out of all other devices'), findsOneWidget);

      await tester.tap(find.text('Sign out of all other devices'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sign out of 1 other device? This device stays signed in.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Sign them out'));
      await tester.pumpAndSettle();
      expect(find.text('Signed out of 1 other device'), findsOneWidget);
    });

    testWidgets('Blocked Contacts lists users and unblocks without showing a success toast',
        (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) {
          if (opts.path == '/api/settings/blocked-contacts') {
            return _json({
              'contacts': [
                {
                  'id': 'b-1',
                  'displayName': 'Rohan Verma',
                  'username': 'rohan',
                  'isDeleted': false,
                  'blockedAt': '2026-10-05T10:00:00.000Z',
                },
              ],
              'hasMore': false,
              'nextOffset': null,
            });
          }
          if (opts.method == 'DELETE' && opts.path == '/api/blocks/b-1') {
            return _json({'success': true, 'blocked': false});
          }
          return null;
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/blocked-contacts',
        adapter: adapter,
      );

      expect(find.text('Rohan Verma'), findsOneWidget);
      expect(find.text('@rohan'), findsOneWidget);

      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();
      expect(find.text('Unblock Rohan Verma?'), findsOneWidget);

      await tester.tap(find.text('Unblock').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text("You haven't blocked anyone."), findsOneWidget);
    });

    testWidgets('Verification panel captures live selfie via native camera and submits 2-step flow',
        (tester) async {
      // Valid minimal 1x1 PNG bytes for Image.memory preview in widget test
      final tinyPng = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      );
      final camera = _FakeVerificationCamera(result: tinyPng);
      var submitted = false;
      final adapter = _defaultAdapter(
        override: (opts) {
          switch ('${opts.method} ${opts.path}') {
            case 'GET /api/verification/status':
              return _json({
                'status': submitted ? 'PENDING' : 'UNVERIFIED',
                'hasPendingRequest': submitted,
                'request': null,
                'history': const <Object>[],
              });
            case 'POST /api/verification/capture':
              return _json({'mediaId': 'media-99'}, status: 201);
            case 'POST /api/verification/live-request':
              submitted = true;
              return _json({'id': 'req-1', 'attemptNumber': 1}, status: 201);
            default:
              return null;
          }
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/verification',
        adapter: adapter,
        camera: camera,
      );

      expect(find.text('Choose how to verify'), findsOneWidget);
      await tester.tap(find.text('Live selfie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Take a live selfie'));
      await tester.pumpAndSettle();

      expect(camera.lastMode, VerificationCaptureMode.selfie);
      expect(find.text('Selfie taken'), findsOneWidget);

      await tester.tap(find.text('Submit for Verification'));
      await tester.pumpAndSettle();

      expect(
        adapter.log.any((e) => e.$1 == 'POST' && e.$2 == '/api/verification/capture'),
        isTrue,
      );
      expect(
        adapter.log.any((e) => e.$1 == 'POST' && e.$2 == '/api/verification/live-request'),
        isTrue,
      );
      expect(find.text('Verification in review'), findsOneWidget);
    });

    testWidgets('Notifications panel shows Open settings when OS push permission is denied',
        (tester) async {
      final push = _FakePushPlatform(
        configured: true,
        permission: PushPermissionStatus.denied,
      );
      final adapter = _defaultAdapter(
        override: (opts) {
          if (opts.path == '/api/push/config') {
            return _json({'enabled': true, 'android': true, 'web': true});
          }
          if (opts.path == '/api/push/preferences') {
            return _json({'enabled': false, 'categories': const <String, Object?>{}});
          }
          return null;
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/notifications',
        adapter: adapter,
        pushPlatform: push,
      );

      expect(find.text('Email Notifications'), findsOneWidget);
      expect(find.text('Turned off for Meetifyy in your phone settings.'), findsOneWidget);
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(push.openSettingsCalls, 1);
    });

    testWidgets('Help & Support shows actions, curated FAQ accordion, Safety centre, and My requests',
        (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) {
          switch ('${opts.method} ${opts.path}') {
            case 'GET /api/support/help':
              return _json({
                'categories': [
                  {
                    'id': 'c1',
                    'slug': 'account',
                    'title': 'Your account',
                    'articles': [
                      {
                        'id': 'a1',
                        'slug': 'how-does-account-verification-work',
                        'question': 'How does account verification work?',
                        'summary': 'Take a selfie.',
                        'body': '<p>Take a live selfie in Settings.</p>',
                      },
                    ],
                  },
                ],
                'featured': const <Object>[],
              });
            case 'GET /api/support/requests/mine':
              return _json({
                'requests': [
                  {
                    'ticketNumber': 'MF-204',
                    'type': 'PROBLEM',
                    'subject': 'Chat image stuck',
                    'category': 'CHAT_MESSAGING',
                    'categoryLabel': 'Chat & Messaging',
                    'status': 'WAITING_FOR_USER',
                    'createdAt': '2026-11-20T10:00:00.000Z',
                  },
                ],
              });
            default:
              return null;
          }
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/help',
        adapter: adapter,
      );

      expect(find.text('Help & Support'), findsOneWidget);
      expect(find.text('Report a problem'), findsOneWidget);
      expect(find.text('Your requests'), findsOneWidget);
      expect(find.text('Safety centre'), findsOneWidget);
      expect(find.text('Share an idea'), findsOneWidget);
      expect(find.text('Browse all help'), findsOneWidget);
      expect(find.text('Opens in your browser'), findsOneWidget);

      // Expand FAQ accordion
      await tester.tap(find.text('How does account verification work?'));
      await tester.pumpAndSettle();
      expect(find.text('Take a live selfie in Settings.'), findsOneWidget);
      expect(find.text('Open Account Verification'), findsOneWidget);

      // Open Safety centre sub-view
      await _pumpSettings(
        tester,
        initialLocation: '/settings/help?view=safety',
        adapter: adapter,
      );
      expect(find.text('Safety centre'), findsOneWidget);
      expect(find.text('In immediate danger?'), findsOneWidget);
      expect(find.text('Tele-MANAS'), findsOneWidget);
      expect(find.text('Cyber Crime Helpline'), findsOneWidget);

      // Open Your requests sub-view
      await _pumpSettings(
        tester,
        initialLocation: '/settings/help?view=requests',
        adapter: adapter,
      );
      expect(find.text('Your requests'), findsOneWidget);
      expect(find.text('Chat image stuck'), findsOneWidget);
      expect(find.text('Waiting for you'), findsOneWidget);
    });

    testWidgets('Change Password maps 401 inline error and clears fields on success',
        (tester) async {
      var rejectCurrent = true;
      final adapter = _defaultAdapter(
        override: (opts) {
          if (opts.method == 'POST' && opts.path == '/api/auth/change-password') {
            if (rejectCurrent) {
              return _json(
                {'code': 'WRONG_CURRENT_PASSWORD', 'message': 'Current password is incorrect.'},
                status: 401,
              );
            }
            return _json({'success': true, 'otherSessionsRevoked': 1});
          }
          if (opts.method == 'POST' && opts.path == '/api/auth/events/password-changed') {
            return _json({'success': true}, status: 201);
          }
          return null;
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/security',
        adapter: adapter,
      );

      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'wrong-pass');
      await tester.enterText(fields.at(1), 'new-secure-pass');
      await tester.enterText(fields.at(2), 'new-secure-pass');
      await tester.tap(find.text('Change Password').last);
      await tester.pumpAndSettle();

      expect(find.text('Current password is incorrect'), findsOneWidget);

      rejectCurrent = false;
      await tester.enterText(fields.at(0), 'correct-pass');
      await tester.tap(find.text('Change Password').last);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Password changed'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('Delete Account runs 3-step warning -> OTP -> DeletionScheduledNotice',
        (tester) async {
      final adapter = _defaultAdapter(
        override: (opts) {
          switch ('${opts.method} ${opts.path}') {
            case 'POST /api/account/delete/request-otp':
              return _json({
                'otpRequired': true,
                'maskedEmail': 'p***@gmail.com',
                'expiresAt': DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
                'resendAvailableAt': DateTime.now().add(const Duration(seconds: 60)).toIso8601String(),
              });
            case 'POST /api/account/delete/confirm':
              return _json({
                'pendingDeletion': true,
                'scheduledPurgeAt': DateTime.now().add(const Duration(days: 30)).toIso8601String(),
                'daysRemaining': 30,
                'recoverable': true,
              });
            case 'POST /api/auth/session/logout':
              return _json({'success': true});
            default:
              return null;
          }
        },
      );

      await _pumpSettings(
        tester,
        initialLocation: '/settings/privacy-security',
        adapter: adapter,
      );

      await tester.tap(find.text('Delete Account'));
      await tester.pumpAndSettle();
      expect(find.text('Are you sure you want to delete your account?'), findsOneWidget);

      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm account deletion'), findsOneWidget);
      expect(find.textContaining('p***@gmail.com'), findsOneWidget);

      final otpFields = find.byType(EditableText);
      if (otpFields.evaluate().length >= 6) {
        for (var i = 0; i < 6; i++) {
          await tester.enterText(otpFields.at(i), '${i + 1}');
          await tester.pump();
        }
      } else {
        await tester.enterText(otpFields.first, '123456');
        await tester.pump();
      }
      await tester.tap(find.text('Delete my account'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Your account is scheduled for deletion'), findsOneWidget);
      expect(find.text('Sign out now'), findsOneWidget);
      // Tap sign out now so the 15s countdown timer is cleanly cancelled before test ends.
      await tester.tap(find.text('Sign out now'));
      await tester.pump();
      // The revocation starts once the "Logging out" cover is opaque
      // (SignOutFlow.begin: two frames plus the 160 ms fade), as on the web.
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        adapter.log.any((e) => e.$1 == 'POST' && e.$2 == '/api/auth/session/logout'),
        isTrue,
      );
    });
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/media/media_disk_cache.dart';
import 'package:meetifyy/core/media/media_image.dart';
import 'package:meetifyy/core/media/media_providers.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../support/fonts.dart';
import 'support/auth_harness.dart';

const _tinySvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64">'
    '<circle cx="32" cy="32" r="24" fill="#5C47FA"/></svg>';

class _StubExternalAdapter implements HttpClientAdapter {
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    return ResponseBody.fromBytes(Uint8List.fromList(utf8.encode(_tinySvg)), 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(loadInter);

  late Directory cacheDir;
  late _StubExternalAdapter externalAdapter;

  setUp(() => cacheDir = Directory.systemTemp.createTempSync('avatar_picker_test'));
  tearDown(() => cacheDir.deleteSync(recursive: true));

  Future<BuildContext> pumpHost(
    WidgetTester tester, {
    double width = I2208.width,
    double height = I2208.height,
    double textScale = 1.0,
  }) async {
    usePhone(
      tester,
      width: width,
      height: height,
      top: I2208.statusBar,
      bottom: I2208.navigationBar,
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    externalAdapter = _StubExternalAdapter();
    final store = MemoryStore();
    final server = FakeServer();
    final apiUri = Uri.parse('https://api.example.test');
    final client = ApiClient(
      config: ApiConfig(baseUrl: apiUri, userAgent: 'Meetifyy/test (Android)'),
      credentials: store,
      adapter: server,
    );
    final loader = MediaLoader(
      signer: MediaSigner(client, apiBase: apiUri),
      fetcher: MediaFetcher(client, external: Dio()..httpClientAdapter = externalAdapter),
      apiBase: apiUri,
      publicBase: null,
      cache: Future.value(MediaDiskCache(cacheDir)),
    );

    final container = ProviderContainer(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig.parse(const {
            'MEETIFYY_ENV': 'development',
            'MEETIFYY_API_URL': 'https://api.example.test',
            'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
            'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
            'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
          }),
        ),
        sessionStoreProvider.overrideWithValue(store),
        mediaLoaderProvider.overrideWithValue(loader),
      ],
    );
    addTearDown(container.dispose);

    late BuildContext capturedContext;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: WidgetsApp(
          color: const Color(0xFF5C47FA),
          localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
          pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (context, _, _) => builder(context),
          ),
          builder: (context, child) {
            final mq = MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale));
            return MediaQuery(
              data: mq,
              child: MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
            );
          },
          home: Builder(
            builder: (context) {
              capturedContext = context;
              return const ColoredBox(color: Color(0xFFFFFFFF));
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return capturedContext;
  }

  testWidgets('renders symmetric 4-column square grid with single bottom safe-area inset', (tester) async {
    final context = await pumpHost(tester);
    final future = showAvatarPickerSheet(context: context, onUpload: () {});
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();

    expect(find.text('Choose an Avatar'), findsOneWidget);
    expect(find.byType(GlassSurface), findsWidgets);
    for (final tab in ['All', 'Adventurer', 'Adventurer Neutral', 'Critters', 'Big Smile', 'Fun Emoji', 'Voxel Art']) {
      expect(find.bySemanticsLabel(tab), findsOneWidget);
    }

    final avatarItems = find.bySemanticsLabel(RegExp(r'^Select .+ avatar$'));
    final firstRow = [
      tester.getRect(avatarItems.at(0)),
      tester.getRect(avatarItems.at(1)),
      tester.getRect(avatarItems.at(2)),
      tester.getRect(avatarItems.at(3)),
    ];
    for (final rect in firstRow) {
      expect(rect.width, closeTo(rect.height, 0.5));
    }
    expect(firstRow[0].top, closeTo(firstRow[1].top, 0.5));
    final secondRowFirst = tester.getRect(avatarItems.at(4));
    final hGap = firstRow[1].left - firstRow[0].right;
    final vGap = secondRowFirst.top - firstRow[0].bottom;
    expect(hGap, closeTo(14.0, 0.5));
    expect(vGap, closeTo(14.0, 0.5));

    // Zero double bottom padding: the Select button sits just 14 dp above navigationBar inset.
    final selectBottom = tester.getRect(find.bySemanticsLabel('Select')).bottom;
    expect(I2208.height - I2208.navigationBar - selectBottom, closeTo(14.0, 1.0));
    expect(find.bySemanticsLabel('Close modal'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await future, isNull);
  });

  testWidgets('scoped selection, tab caching, refresh regeneration, and upload handoff work', (tester) async {
    var uploaded = false;
    final context = await pumpHost(tester);
    final future = showAvatarPickerSheet(
      context: context,
      onUpload: () => uploaded = true,
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();

    // Tapping Select when nothing is selected keeps sheet open.
    await tester.tap(find.bySemanticsLabel('Select'));
    await tester.pumpAndSettle();
    expect(find.text('Choose an Avatar'), findsOneWidget);

    // Switch to Critters, switch back to All (verify cached requests don't re-fetch), then back to Critters and refresh.
    await tester.tap(find.bySemanticsLabel('Critters'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Select Critters avatar'), findsWidgets);

    final requestsBeforeSwitchBack = externalAdapter.requests;
    await tester.tap(find.bySemanticsLabel('All'));
    await tester.pumpAndSettle();
    expect(externalAdapter.requests, requestsBeforeSwitchBack);

    await tester.tap(find.bySemanticsLabel('Critters'));
    await tester.pumpAndSettle();
    expect(externalAdapter.requests, requestsBeforeSwitchBack);

    await tester.tap(find.bySemanticsLabel('Generate new avatars'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();

    // Tap first Critters avatar and confirm Select returns a normalized Dicebear URL.
    await tester.tap(find.bySemanticsLabel('Select Critters avatar').first);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Select'));
    await tester.pumpAndSettle();

    final picked = await future;
    expect(picked, isNotNull);
    expect(picked, contains('api.dicebear.com'));
    expect(uploaded, isFalse);

    // Re-open and test Upload handoff closes with null and invokes onUpload.
    final future2 = showAvatarPickerSheet(
      context: context,
      onUpload: () => uploaded = true,
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Upload custom photo'));
    await tester.pumpAndSettle();
    expect(await future2, isNull);
    expect(uploaded, isTrue);
  });

  testWidgets('no overflow at 1.3x text scale or narrow 360x640 phone', (tester) async {
    final context = await pumpHost(tester, width: 360, height: 640, textScale: 1.3);
    final future = showAvatarPickerSheet(context: context, onUpload: () {});
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pumpAndSettle();

    expect(find.text('Choose an Avatar'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(await future, isNull);
  });
}
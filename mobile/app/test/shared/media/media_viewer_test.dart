import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/features/posts/widgets/media_grid.dart';
import 'package:meetifyy/shared/media/video/video_source_resolver.dart';
import 'package:meetifyy/shared/media/viewer/media_viewer_sheet.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:video_player/video_player.dart';

class _FakeVideoController extends ValueNotifier<VideoPlayerValue>
    implements VideoPlayerController {
  _FakeVideoController({required this.uri})
      : super(const VideoPlayerValue.uninitialized());

  final Uri uri;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    value = const VideoPlayerValue(
      duration: Duration(seconds: 30),
      size: Size(1280, 720),
      isInitialized: true,
    );
  }

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(position: position);
  }

  @override
  Future<void> setLooping(bool looping) async {
    value = value.copyWith(isLooping: looping);
  }

  @override
  Future<void> setVolume(double volume) async {
    value = value.copyWith(volume: volume);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    value = value.copyWith(playbackSpeed: speed);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    super.dispose();
  }

  @override
  int get playerId => VideoPlayerController.kUninitializedPlayerId;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppConfig _testConfig() => AppConfig(
      environment: AppEnvironment.development,
      apiUrl: Uri.parse('https://api.example.test'),
      siteUrl: Uri.parse('https://example.test'),
      storagePublicUrl: null,
      supabaseUrl: Uri.parse('https://supabase.example.test'),
      supabaseAnonKey: 'anon',
      sentryDsn: null,
      sentryEnvironment: '',
      facebookAppId: '',
    );

void main() {
  testWidgets(
    'MediaViewer drags smoothly from BOTH empty space and directly on image (including fast single-frame flicks), ignores small/horizontal accidental drags, and dismisses cleanly',
    (tester) async {
      usePhone(tester, top: 30, bottom: 48);

      const item = PostMediaItem(
        rawSrc:
            'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        type: 'image',
        width: 400,
        height: 400,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appConfigProvider.overrideWithValue(_testConfig())],
          child: MeetifyyTheme(
            data: MeetifyyThemeData.dark,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (context, _, _) {
                    rootContext = context;
                    return const ColoredBox(color: Color(0xFF000000));
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      unawaited(showMediaViewer(context: rootContext, items: const [item]));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsOneWidget);

      // 1. Small accidental nudge (< 10 px slop) must NOT round or dismiss.
      final nudge = await tester.startGesture(const Offset(180, 120));
      await nudge.moveBy(const Offset(0, 6));
      await tester.pump();
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).clipBehavior,
        Clip.none,
      );
      await nudge.up();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsOneWidget);

      // 2. Pure horizontal swipe must NOT trigger vertical dismiss rounding.
      final horiz = await tester.startGesture(const Offset(180, 400));
      await horiz.moveBy(const Offset(90, 8));
      await tester.pump();
      expect(
        tester.widget<ClipRRect>(find.byType(ClipRRect)).clipBehavior,
        Clip.none,
      );
      await horiz.up();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsOneWidget);

      // 3. Two-finger pinch must NOT leak pointers or block subsequent vertical drags.
      final p1 = await tester.startGesture(const Offset(150, 400));
      final p2 = await tester.startGesture(const Offset(230, 400));
      await p1.moveBy(const Offset(-15, 0));
      await p2.moveBy(const Offset(15, 0));
      await tester.pump();
      await p1.up();
      await p2.up();
      await tester.pumpAndSettle();

      // Pinch back to 1.0x via double-tap if zoomed
      const doubleTapTarget = Offset(195, 400);
      await tester.tapAt(doubleTapTarget);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(doubleTapTarget);
      await tester.pumpAndSettle();

      // 4. Fast single-frame flick (> 25 px in 1 event!) DIRECTLY on center of
      //    image MUST work reliably (regression test for InteractiveViewer
      //    stealing fast single-pointer vertical drags).
      final fastOnImage = await tester.startGesture(const Offset(195, 420));
      await fastOnImage.moveBy(const Offset(0, 42));
      await tester.pump();
      await fastOnImage.moveBy(const Offset(0, 70));
      await tester.pump();
      final fastClip = tester.widget<ClipRRect>(find.byType(ClipRRect));
      expect(fastClip.clipBehavior, Clip.antiAlias);
      expect((fastClip.borderRadius as BorderRadius).topLeft.x, greaterThan(8.0));
      // Release below dismiss threshold -> snaps back smoothly without closing
      await fastOnImage.up();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsOneWidget);

      // 5. Dragging vertically from empty space near top rounds and dismisses.
      final drag = await tester.startGesture(const Offset(180, 120));
      await drag.moveBy(const Offset(0, 20));
      await tester.pump();
      await drag.moveBy(const Offset(0, 80));
      await tester.pump();
      final clip = tester.widget<ClipRRect>(find.byType(ClipRRect));
      expect(clip.clipBehavior, Clip.antiAlias);
      expect((clip.borderRadius as BorderRadius).topLeft.x, greaterThan(10.0));

      await drag.moveBy(const Offset(0, 160));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsNothing);
    },
  );

  testWidgets('a single image is sized as the website sizes it (measured against the Capacitor app)', (tester) async {
    usePhone(tester);
    Future<Size> frameOf(int width, int height) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appConfigProvider.overrideWithValue(_testConfig())],
          child: MeetifyyTheme(
            data: MeetifyyThemeData.dark,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: 345,
                  child: MediaGrid(
                    postId: 'p-$width-$height',
                    items: [
                      PostMediaItem(
                        rawSrc:
                            'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
                        type: 'image',
                        width: width,
                        height: height,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return tester.getSize(find.descendant(of: find.byType(MediaGrid), matching: find.byType(ClipRRect)).first);
    }

    // A phone screenshot (0.46): narrower than the card, cropped to 0.6.
    // The Capacitor app drew it 265 x 446 on the I2208.
    final tall = await frameOf(1080, 2340);
    expect(tall.width, closeTo(580 * 1080 / 2340, 0.5));
    expect(tall.height, closeTo(580 * 1080 / 2340 / 0.6, 0.5));
    // A 3:4 photo shows whole at the card's width, as before.
    final photo = await frameOf(900, 1200);
    expect(photo.width, closeTo(345, 0.5));
    expect(photo.height, closeTo(460, 0.5));
  });

  testWidgets(
    'Post MediaGrid plays inline video, toggles mute/play, hands off position to fullscreen MediaViewer, and rounds/dismisses video on vertical drag',
    (tester) async {
      usePhone(tester, top: 30, bottom: 48);

      final createdControllers = <_FakeVideoController>[];
      const videoItem = PostMediaItem(
        rawSrc: 'https://cdn.example.test/posts/demo.mp4',
        type: 'video',
        width: 1280,
        height: 720,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appConfigProvider.overrideWithValue(_testConfig()),
            videoControllerFactoryProvider.overrideWithValue(
              (uri, {httpHeaders = const {}}) {
                final c = _FakeVideoController(uri: uri);
                createdControllers.add(c);
                return c;
              },
            ),
          ],
          child: MeetifyyTheme(
            data: MeetifyyThemeData.dark,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (context, _, _) => ListView(
                    children: const [
                      Padding(
                        padding: EdgeInsets.all(16),
                        child: MediaGrid(
                          postId: 'post-vid-1',
                          items: [videoItem],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      // Inline FeedVideoPlayer initialized and auto-played muted when fully visible
      expect(createdControllers, hasLength(1));
      final inlineCtrl = createdControllers.first;
      expect(inlineCtrl.value.isInitialized, isTrue);
      expect(inlineCtrl.value.isPlaying, isTrue);
      expect(inlineCtrl.value.volume, 0.0);

      // Unmute inline video via bottom-right mute badge
      await tester.tap(find.bySemanticsLabel('Unmute video'));
      await tester.pump();
      expect(inlineCtrl.value.volume, 1.0);

      // Advance inline position and tap the video box to open fullscreen viewer
      await inlineCtrl.seekTo(const Duration(seconds: 7));
      await tester.tapAt(const Offset(180, 120));
      await tester.pumpAndSettle();

      // Inline paused; fullscreen viewer initialized, unmuted, and resumed at 7s
      expect(inlineCtrl.value.isPlaying, isFalse);
      expect(createdControllers, hasLength(2));
      final viewerCtrl = createdControllers.last;
      expect(viewerCtrl.value.isInitialized, isTrue);
      expect(viewerCtrl.value.isPlaying, isTrue);
      expect(viewerCtrl.value.position, const Duration(seconds: 7));
      expect(viewerCtrl.value.volume, 1.0);

      // Controls auto-hide while playing so center play/pause does NOT stay stuck
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('video-controls-opacity')),
            )
            .opacity,
        0.0,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('viewer-top-chrome-opacity')),
            )
            .opacity,
        0.0,
      );

      // Single tap reveals controls again while playing (after double-tap window)
      await tester.tapAt(const Offset(195, 360));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(const ValueKey('video-controls-opacity')),
            )
            .opacity,
        1.0,
      );

      // Dragging vertically anywhere on the video rounds and dismisses viewer
      final drag = await tester.startGesture(const Offset(195, 360));
      await drag.moveBy(const Offset(0, 36));
      await tester.pump();
      await drag.moveBy(const Offset(0, 90));
      await tester.pump();
      final videoClip = tester.widget<ClipRRect>(find.byType(ClipRRect).last);
      expect(videoClip.clipBehavior, Clip.antiAlias);
      expect((videoClip.borderRadius as BorderRadius).topLeft.x, greaterThan(8.0));

      await drag.moveBy(const Offset(0, 150));
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Close viewer'), findsNothing);
    },
  );
}

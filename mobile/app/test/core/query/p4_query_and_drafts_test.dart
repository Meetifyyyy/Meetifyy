import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/image_upload.dart';
import 'package:meetifyy/core/media/video_pool.dart';
import 'package:meetifyy/core/query/guarded_mutation.dart';
import 'package:meetifyy/core/query/query_snapshots.dart';
import 'package:meetifyy/core/storage/drafts_store.dart';
import 'package:meetifyy/core/utils/body_text.dart';
import 'package:meetifyy/core/utils/hashtags.dart';
import 'package:meetifyy/core/utils/mentions.dart';
import 'package:meetifyy/core/utils/post_links.dart';
import 'package:meetifyy/core/utils/text_limit.dart';
import 'package:meetifyy/core/utils/time_format.dart';
import 'package:meetifyy/shared/share/share_sheet.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

Post _samplePost(String id, {String text = 'Hello campus', int likeCount = 0}) {
  return Post(
    id: id,
    authorId: 'u1',
    author: const PostAuthor(
      id: 'u1',
      username: 'aarav',
      displayName: 'Aarav',
    ),
    text: text,
    likeCount: likeCount,
    createdAt: '2026-11-22T02:00:00.000Z',
  );
}

void main() {
  group('MutationRegistry', () {
    test('tracks active intent, latest token, and stale expiration', () {
      var now = DateTime.utc(2026, 11, 22, 10, 0, 0);
      final registry = MutationRegistry(clock: () => now);

      expect(registry.isPending('save:p1'), isFalse);
      expect(registry.getNextToggleIntent('save:p1', false), isTrue);

      final id1 = registry.register('save:p1', true);
      expect(registry.isPending('save:p1'), isTrue);
      expect(registry.getLatestIntent('save:p1', false), isTrue);
      expect(registry.getNextToggleIntent('save:p1', false), isFalse);

      final id2 = registry.register('save:p1', false);
      expect(registry.isLatest('save:p1', id1), isFalse);
      expect(registry.clearIfLatest('save:p1', id1), isFalse);
      expect(registry.isPending('save:p1'), isTrue);

      now = now.add(const Duration(seconds: 20));
      expect(registry.isPending('save:p1'), isFalse);
      expect(registry.getLatestIntent('save:p1', true), isTrue);

      final id3 = registry.register('save:p2', true);
      expect(registry.clearIfLatest('save:p2', id3), isTrue);
      expect(registry.isPending('save:p2'), isFalse);
      expect(id2, isNotNull);
    });
  });

  group('LikeSync', () {
    test('coalesces rapid bursts into ordered requests and rolls back on failure', () async {
      final sync = LikeSync(settleGrace: const Duration(milliseconds: 50));
      final writes = <LikeSnapshot>[];
      final sent = <bool>[];
      final firstCompleter = Completer<LikeSyncResponse>();

      // Tap 1: like (0 -> 1)
      final s1 = sync.toggleLike(
        'post:p1',
        const LikeSnapshot(liked: false, count: 5),
        send: (desired) {
          sent.add(desired);
          if (sent.length == 1) return firstCompleter.future;
          return Future.value(LikeSyncResponse(liked: desired, likeCount: desired ? 6 : 5, version: sent.length));
        },
        write: writes.add,
      );
      expect(s1, const LikeSnapshot(liked: true, count: 6));
      expect(sent, [true]);

      // Tap 2 while first request is still in flight: unlike (1 -> 0)
      final s2 = sync.toggleLike(
        'post:p1',
        s1,
        send: (desired) {
          sent.add(desired);
          return Future.value(LikeSyncResponse(liked: desired, likeCount: desired ? 6 : 5, version: sent.length));
        },
        write: writes.add,
      );
      expect(s2, const LikeSnapshot(liked: false, count: 5));
      expect(sent, [true], reason: 'waits for first in-flight request before sending follow-up');

      firstCompleter.complete(const LikeSyncResponse(liked: true, likeCount: 6, version: 1));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(sent, [true, false]);
      expect(writes.last, const LikeSnapshot(liked: false, count: 5));

      // Remote event version gating
      expect(
        sync.applyRemoteLike('post:p1', count: 10, version: 1),
        isNull,
        reason: 'older version is rejected',
      );
      final accepted = sync.applyRemoteLike('post:p1', count: 12, version: 3);
      expect(accepted, (liked: false, count: 12));

      // Failure rollback
      Object? capturedErr;
      sync.toggleLike(
        'post:p2',
        const LikeSnapshot(liked: false, count: 3),
        send: (_) => Future<LikeSyncResponse>.error(Exception('boom')),
        write: writes.add,
        onError: (e) => capturedErr = e,
      );
      await Future<void>.delayed(Duration.zero);
      expect(capturedErr, isA<Exception>());
      expect(writes.last, const LikeSnapshot(liked: false, count: 3));

      sync.reset();
    });
  });

  group('FileFeedSnapshotStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('meetifyy_snap_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('viewed posts are saved once scrolling goes quiet, not once per post', () async {
      final store = FileFeedSnapshotStore(
        directory: () async => tempDir,
        viewedSaveDelay: const Duration(milliseconds: 150),
      );
      await store.recordFirstPage('u1', [_samplePost('p1', text: 'First')]);
      final file = tempDir.listSync().whereType<File>().single;
      final firstWrite = file.readAsStringSync();

      for (final id in ['v1', 'v2', 'v3']) {
        await store.notePostViewed('u1', _samplePost(id, text: id));
      }
      expect(file.readAsStringSync(), firstWrite, reason: 'nothing written while posts are still being viewed');

      await Future<void>.delayed(const Duration(milliseconds: 400));
      final saved = file.readAsStringSync();
      for (final id in ['v1', 'v2', 'v3']) {
        expect(saved, contains('"$id"'));
      }
      final restored = await FileFeedSnapshotStore(directory: () async => tempDir).restore('u1');
      expect(restored.map((p) => p.id), containsAll(['p1', 'v1', 'v2', 'v3']));
    });

    test('a pending viewed save does nothing after sign-out clears the store', () async {
      final store = FileFeedSnapshotStore(
        directory: () async => tempDir,
        viewedSaveDelay: const Duration(milliseconds: 100),
      );
      await store.recordFirstPage('u1', [_samplePost('p1', text: 'First')]);
      await store.notePostViewed('u1', _samplePost('v1', text: 'v1'));
      await store.clear();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await FileFeedSnapshotStore(directory: () async => tempDir).restore('u1'), isEmpty);
    });

    test('persists, restores by userId, updates/removes posts, and honors TTL', () async {
      var now = DateTime.utc(2026, 11, 22, 10, 0, 0);
      final store = FileFeedSnapshotStore(
        directory: () async => tempDir,
        clock: () => now,
      );

      final p1 = _samplePost('p1', text: 'First');
      final p2 = _samplePost('p2', text: 'Second');
      await store.recordFirstPage('u1', [p1, p2]);

      final freshStore = FileFeedSnapshotStore(
        directory: () async => tempDir,
        clock: () => now,
      );
      final restored = await freshStore.restore('u1');
      expect(restored.map((p) => p.id).toList(), ['p1', 'p2']);

      // User isolation: different user gets empty snapshot
      expect(await freshStore.restore('u2'), isEmpty);

      // Update kept post & remove post
      await store.updateKeptPost('u1', p1.copyWith(likeCount: 9));
      await store.removePost('u1', 'p2');
      final afterPatch = await FileFeedSnapshotStore(
        directory: () async => tempDir,
        clock: () => now,
      ).restore('u1');
      expect(afterPatch.length, 1);
      expect(afterPatch.first.likeCount, 9);

      // TTL expiration
      now = now.add(const Duration(days: 8));
      final expired = await FileFeedSnapshotStore(
        directory: () async => tempDir,
        clock: () => now,
      ).restore('u1');
      expect(expired, isEmpty);

      await store.clear();
    });
  });

  group('FileDraftsStore', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('meetifyy_drafts_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('saves, warms from disk, validates mentions, clears, and evicts oldest', () async {
      var now = DateTime.utc(2026, 11, 22, 10, 0, 0);
      final store = FileDraftsStore(
        directory: () async => tempDir,
        clock: () => now,
        maxDraftsPerUser: 2,
      );

      const text = 'Hey @rohan check this out';
      const validMention = PostMention(userId: 'u2', username: 'rohan', start: 4, end: 10);
      const staleMention = PostMention(userId: 'u3', username: 'ghost', start: 0, end: 6);

      await store.save('u1', 'post:home', text, mentions: const [validMention, staleMention]);
      final reloaded = FileDraftsStore(
        directory: () async => tempDir,
        clock: () => now,
        maxDraftsPerUser: 2,
      );
      await reloaded.warm();
      final draft = reloaded.readSync('u1', 'post:home');
      expect(draft, isNotNull);
      expect(draft!.text, text);
      expect(draft.mentions, [validMention]);

      // Max drafts per user eviction
      now = now.add(const Duration(seconds: 5));
      await store.save('u1', 'comment:p1', 'Draft 2');
      now = now.add(const Duration(seconds: 5));
      await store.save('u1', 'comment:p2', 'Draft 3');
      expect(store.readSync('u1', 'post:home'), isNull);
      expect(store.readSync('u1', 'comment:p2')?.text, 'Draft 3');

      await store.clearDraft('u1', 'comment:p2');
      expect(store.readSync('u1', 'comment:p2'), isNull);

      await store.clearAll();
      expect(store.readSync('u1', 'comment:p1'), isNull);
    });
  });

  group('FeedVideoRegistry (Spike S5)', () {
    test('enforces single active player and priority preemption', () {
      final registry = FeedVideoRegistry();
      var v1Playing = false;
      var v2Playing = false;
      var viewerPlaying = false;

      final off1 = registry.register(
        'v1',
        PlaybackHandle(
          isPlaying: () => v1Playing,
          pause: () => v1Playing = false,
          priority: PlaybackPriority.feed,
        ),
      );
      final off2 = registry.register(
        'v2',
        PlaybackHandle(
          isPlaying: () => v2Playing,
          pause: () => v2Playing = false,
          priority: PlaybackPriority.feed,
        ),
      );
      final offViewer = registry.register(
        'viewer',
        PlaybackHandle(
          isPlaying: () => viewerPlaying,
          pause: () => viewerPlaying = false,
          priority: PlaybackPriority.viewer,
        ),
      );

      expect(registry.requestPlay('v1'), isTrue);
      v1Playing = true;
      expect(registry.activeId, 'v1');

      expect(registry.requestPlay('v2'), isTrue);
      v2Playing = true;
      expect(v1Playing, isFalse);
      expect(registry.activeId, 'v2');

      expect(registry.requestPlay('viewer'), isTrue);
      viewerPlaying = true;
      expect(v2Playing, isFalse);

      // Lower priority feed player cannot steal playback from viewer
      expect(registry.requestPlay('v1'), isFalse);
      expect(registry.activeId, 'viewer');

      off1();
      off2();
      offViewer();
      registry.dispose();
    });
  });

  group('P4 pure utilities', () {
    test('timeAgo and formatExactPostDate', () {
      final ref = DateTime(2026, 11, 22, 12, 0, 0);
      expect(timeAgo(ref.subtract(const Duration(seconds: 30)).toIso8601String(), now: ref), '30s');
      expect(timeAgo(ref.subtract(const Duration(minutes: 14)).toIso8601String(), now: ref), '14m');
      expect(timeAgo(ref.subtract(const Duration(hours: 5)).toIso8601String(), now: ref), '5h');
      expect(timeAgo(ref.subtract(const Duration(days: 2)).toIso8601String(), now: ref), '2d');
      expect(timeAgo(DateTime(2026, 11, 10).toIso8601String(), now: ref), 'Nov 10');
      expect(timeAgo(DateTime(2025, 11, 10).toIso8601String(), now: ref), 'Nov 10, 2025');
      expect(formatExactPostDate(DateTime(2026, 11, 22, 14, 5).toIso8601String()), '2:05 PM · Nov 22, 2026');
    });

    test('bodyText normalization, truncation, and mention clipping', () {
      expect(normalizeBodyText('  hello\r\n\r\n\r\n\r\nworld  '), 'hello\n\nworld');
      final longText = 'a' * 350;
      final clipped = truncateBodyText(longText);
      expect(clipped.needsTruncation, isTrue);
      expect(clipped.text.endsWith('...'), isTrue);
      expect(clipped.text.length, 303);

      const m1 = PostMention(userId: '1', username: 'hi', start: 0, end: 3);
      const m2 = PostMention(userId: '2', username: 'far', start: 305, end: 309);
      expect(clipMentions(const [m1, m2], clipped.text), [m1]);
    });

    test('textLimit rune counting, clamping, and warning thresholds', () {
      expect(countChars('hi 👋'), 4);
      expect(clampChars('hi 👋 world', 4), 'hi 👋');
      expect(getCommentLimitState('a' * 400).status, LimitStatus.near);
      expect(getCommentLimitState('a' * 501).isOver, isTrue);
      expect(getPostLimitState('a' * 1800).isNearLimit, isTrue);
    });

    test('postLinks trailing punctuation, tracking params, display shortening, and internal post links', () {
      final split = splitTrailingPunctuation('https://example.com/a(b)).');
      expect(split.url, 'https://example.com/a(b)');
      expect(split.trailing, ').');
      expect(resolveHref('javascript:alert(1)'), isNull);
      expect(resolveHref('meetifyy.app/post/p-1'), 'https://meetifyy.app/post/p-1');
      expect(
        formatUrlForDisplay('https://www.example.com/path/?utm_source=ig&ref=1'),
        'example.com/path?ref=1',
      );
      expect(parseMeetifyyPostLink('https://meetifyy.app/post/p-42?utm_source=x'), 'p-42');
      expect(parseMeetifyyPostLink('https://other.org/post/p-42'), isNull);
    });

    test('hashtags splitting and search path', () {
      final parts = splitHashtags('Meet at #CampusFest2026 and #123 today');
      expect(parts.where((p) => p.tag != null).map((p) => p.tag).toList(), ['campusfest2026']);
      expect(hashtagSearchPath('CampusFest'), '/search?q=%23CampusFest&type=posts');
    });

    test('mentions regex and extraction support dotted usernames and strip trailing sentence dots', () {
      expect(activeMentionQueryRegex.firstMatch('Hi @john.doe')?.group(1), 'john.doe');
      const john = PostAuthor(id: 'u-john', username: 'john.doe', displayName: 'John Doe');
      final mentions = extractStructuredMentions(
        'Shoutout to @john.doe. Also email bob@john.doe.com',
        {'john.doe': john},
      );
      expect(mentions, hasLength(1));
      expect(mentions.single.userId, 'u-john');
      expect(mentions.single.username, 'john.doe');
      expect(mentions.single.start, 12);
      expect(mentions.single.end, 21);
    });

    test('share URL builders honor siteUrl and generate platform share links', () {
      final customSite = Uri.parse('https://dev.meetifyy.app/');
      expect(buildPostShareUrl('p-1', siteUrl: customSite), 'https://dev.meetifyy.app/post/p-1');
      expect(buildProfileShareUrl('john.doe', siteUrl: customSite), 'https://dev.meetifyy.app/profile/john.doe');
      expect(
        buildWhatsAppShareUri(url: 'https://dev.meetifyy.app/post/p-1', text: 'Check this').toString(),
        contains('https://api.whatsapp.com/send?text='),
      );
      expect(
        buildXShareUri(url: 'https://dev.meetifyy.app/post/p-1', text: 'Hello').toString(),
        contains('https://x.com/intent/post?'),
      );
      expect(
        buildLinkedInShareUri(url: 'https://dev.meetifyy.app/post/p-1').toString(),
        contains('https://www.linkedin.com/sharing/share-offsite/?url='),
      );
      expect(
        buildRedditShareUri(url: 'https://dev.meetifyy.app/post/p-1', title: 'Campus update').toString(),
        contains('https://www.reddit.com/submit?'),
      );
    });

    test('uploadProcessedImage preserves animated GIF bytes and enforces 5 MB post image cap', () async {
      // Minimal valid GIF89a 1x1 bytes
      final gifBytes = Uint8List.fromList(const [
        0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00,
        0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x21, 0xF9, 0x04, 0x01, 0x00, 0x00, 0x00,
        0x00, 0x2C, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02,
        0x44, 0x01, 0x00, 0x3B,
      ]);
      expect(isGifImage(gifBytes), isTrue);

      String? uploadedContentType;
      String? uploadedFilename;
      final adapter = _UploadCaptureAdapter(
        onRequest: (options) {
          if (options.path == '/api/media/presigned-url') {
            final map = options.data as Map;
            uploadedContentType = map['contentType']?.toString();
            uploadedFilename = map['filename']?.toString();
            return ResponseBody.fromString(
              jsonEncode({
                'uploadUrl': 'https://upload.example.test/put',
                'publicUrl': 'https://cdn.example.test/posts/anim.gif',
                'key': 'posts/anim.gif',
              }),
              200,
              headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
            );
          }
          return ResponseBody.fromString('', 200);
        },
      );
      final client = ApiClient(
        config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
        credentials: _StaticCredentials(),
        adapter: adapter,
      );
      final mediaApi = MediaApi(client, external: Dio()..httpClientAdapter = adapter);

      final result = await uploadProcessedImage(
        mediaApi: mediaApi,
        bytes: gifBytes,
        filename: 'party.gif',
        contentType: 'image/gif',
        folder: 'posts',
      );
      expect(uploadedContentType, 'image/gif');
      expect(uploadedFilename, 'party.gif');
      expect(result.media.key, 'posts/anim.gif');
      expect(result.thumbMedia, isNull);

      // > 5 MB post image rejected while <= 10 MB avatar limit still exists
      final oversizedPost = Uint8List(maxPostImageBytes + 1);
      await expectLater(
        uploadProcessedImage(
          mediaApi: mediaApi,
          bytes: oversizedPost,
          filename: 'big.png',
          folder: 'posts',
        ),
        throwsA(isA<ImageUploadException>().having((e) => e.message, 'message', postImageTooLargeMessage)),
      );
      expect(maxCoveredImageBytes, 10 * 1024 * 1024);
      expect(maxPostImageBytes, 5 * 1024 * 1024);
    });
  });
}

class _StaticCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => SessionTokens(
        accessToken: 'a1',
        refreshToken: 'r1',
        sessionId: 's1',
        accessExpiresAt: DateTime.now().add(const Duration(hours: 1)),
      );
  @override
  Future<void> save(SessionTokens value) async {}
  @override
  Future<void> clear() async {}
}

class _UploadCaptureAdapter implements HttpClientAdapter {
  _UploadCaptureAdapter({required this.onRequest});
  final ResponseBody Function(RequestOptions options) onRequest;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      onRequest(options);

  @override
  void close({bool force = false}) {}
}

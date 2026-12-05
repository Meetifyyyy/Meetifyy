import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/media/media_disk_cache.dart';
import 'package:meetifyy/core/media/media_image.dart';
import 'package:meetifyy/core/media/media_providers.dart';
import 'package:meetifyy/core/network/connectivity.dart';
import 'package:meetifyy/features/messages/widgets/chat_media_widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

class _Online extends OnlineStatus {
  _Online(this.start);

  final bool start;

  @override
  bool build() => start;

  void set(bool value) => state = value;
}

class _NoCredentials implements SessionCredentials {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens value) async {}
  @override
  Future<void> clear() async {}
}

/// A loader whose network is down: every load fails, and each is counted.
class _DeadLoader extends MediaLoader {
  _DeadLoader._(ApiClient client, Uri api)
      : super(
          signer: MediaSigner(client, apiBase: api),
          fetcher: MediaFetcher(client),
          apiBase: api,
          publicBase: null,
          cache: Future<MediaDiskCache>.error(StateError('no disk in this test'))..ignore(),
        );

  factory _DeadLoader() {
    final api = Uri.parse('https://api.example.test');
    return _DeadLoader._(
      ApiClient(config: ApiConfig(baseUrl: api, userAgent: 'Meetifyy/test (Android)'), credentials: _NoCredentials()),
      api,
    );
  }

  int loads = 0;

  @override
  Future<Uint8List> load(List<MediaSource> sources) async {
    loads++;
    throw const MediaUnavailable(null);
  }
}

void main() {
  testWidgets('a chat picture that cannot load offline is a quiet tile, then loads itself when the network is back', (tester) async {
    usePhone(tester, top: 0, bottom: 0);
    final loader = _DeadLoader();
    late _Online online;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mediaLoaderProvider.overrideWithValue(loader),
          onlineProvider.overrideWith(() => online = _Online(false)),
        ],
        child: WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: const SizedBox(
              width: 200,
              height: 200,
              child: SignedChatImage(primaryRef: 'chat/photo.webp'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.byType(ChatMediaOfflineTile), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(find.text("Photo couldn't load"), findsNothing);
    expect(find.byType(ChatMediaUnavailable), findsNothing);
    final firstLoads = loader.loads;

    // Back on the network: it asks again by itself, no tap.
    online.set(true);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(loader.loads, greaterThan(firstLoads));
    // Online and still failing is the ordinary failed tile, with its retry.
    expect(find.byType(ChatMediaUnavailable), findsOneWidget);
  });
}

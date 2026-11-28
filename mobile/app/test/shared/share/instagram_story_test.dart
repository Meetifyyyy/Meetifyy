import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/shared/covers/profile_covers.dart';
import 'package:meetifyy/shared/share/story/instagram_stories.dart';
import 'package:meetifyy/shared/share/story/instagram_story_panel.dart';
import 'package:meetifyy/shared/share/story/story_model.dart';
import 'package:meetifyy/shared/share/story/story_renderer.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The Instagram Story card and its sheet step (P12; the Capacitor app's
/// story/model.js, renderer.js and InstagramStoryPanel.jsx).
void main() {
  const author = PostAuthor(id: 'u1', username: 'ananya', displayName: 'Ananya');

  group('the model (the website\'s rules)', () {
    test('counts read 12, 1.2K, 12.4K, 3.1M', () {
      expect([compactCount(12), compactCount(1200), compactCount(12400), compactCount(3100000), compactCount(1000)],
          ['12', '1.2K', '12.4K', '3.1M', '1K']);
      expect(countLabel(1, 'like', 'likes'), '1 like');
      expect(countLabel(1500, 'like', 'likes'), '1.5K likes');
    });

    test('collage: single, pair, feature, then a 2x2 grid that counts the rest', () {
      List<StoryImage> n(int k) => [for (var i = 0; i < k; i++) StoryImage('posts/$i.webp', StoryImageKind.post)];
      expect(StoryCollage.of(n(0)).layout, isNull);
      expect(StoryCollage.of(n(1)).layout, CollageLayout.single);
      expect(StoryCollage.of(n(2)).layout, CollageLayout.pair);
      expect(StoryCollage.of(n(3)).layout, CollageLayout.feature);
      final six = StoryCollage.of(n(6));
      expect((six.layout, six.images.length, six.more), (CollageLayout.grid, 4, 2));
    });

    test('a post: videos kept as posters, text tidied, reactions as words', () {
      final story = PostStory.of(
        const Post(
          id: 'p1',
          authorId: 'u1',
          author: author,
          text: 'Football\n\n\n\nat 7',
          likeCount: 3,
          commentCount: 1,
          media: [
            PostMediaItem(rawSrc: 'posts/a.webp', type: 'image'),
            PostMediaItem(rawSrc: 'posts/b.mp4', type: 'video', poster: 'posts/b_poster.webp'),
          ],
        ),
        url: 'https://meetifyy.app/post/p1',
      );
      expect(story.text, 'Football\n\nat 7');
      expect(story.collage.images.map((i) => (i.ref, i.kind)), [
        ('posts/a.webp', StoryImageKind.post),
        ('posts/b.mp4', StoryImageKind.video),
      ]);
      expect(story.collage.images.last.poster, 'posts/b_poster.webp');
      expect(story.images.first, storyLogo, reason: 'the Meetifyy mark is drawn in the corner');
      expect(story.stats, '3 likes · 1 comment');
    });

    test('a poll shows results only once someone voted, and marks the leader', () {
      final none = StoryPoll.of(const PostPoll(question: 'Poll', options: [PollOption(id: 'a', text: '7 am')]));
      expect(none.question, '', reason: 'the placeholder question is not repeated');
      expect(none.options.single.pct, isNull);
      final voted = StoryPoll.of(const PostPoll(
        question: 'When?',
        totalVotes: 4,
        options: [
          PollOption(id: 'a', text: '7', votes: 3),
          PollOption(id: 'b', text: '8', votes: 1),
          PollOption(id: 'c', text: '9'),
          PollOption(id: 'd', text: '10'),
          PollOption(id: 'e', text: '11'),
        ],
      ));
      expect(voted.options.map((o) => o.pct), [75, 25, 0, 0]);
      expect(voted.options.map((o) => o.leading), [true, false, false, false]);
      expect(voted.hiddenOptions, 1);
      expect(voted.votesLabel, '4 votes');
    });

    test('covers: an upload, a preset or CSS cover, or empty (old platform defaults count as empty)', () {
      expect(StoryCover.describe('covers/x.webp', StoryImageKind.cover).image?.ref, 'covers/x.webp');
      expect(StoryCover.describe('linear-gradient(135deg, #f00, #00f)', StoryImageKind.cover).css, isNotNull);
      // A layered preset (Orbit starts with radial-gradient circles) is the
      // profile screen's design, not a flat gradient.
      final orbit = coverPatterns.first.css;
      expect(StoryCover.describe(orbit, StoryImageKind.cover).css, orbit);
      final legacy = StoryCover.describe('/api/media/defaults/cover.webp', StoryImageKind.cover);
      expect((legacy.image, legacy.css), (null, null));
    });

    test('a line that only repeats what the card shows is left out', () {
      // A composer poll: its question is the post text.
      final poll = PostStory.of(
        const Post(
          id: 'p',
          authorId: 'u1',
          author: author,
          text: 'have you watched this one?',
          poll: PostPoll(question: 'Have you watched this one', options: [PollOption(id: 'a', text: 'yup')]),
        ),
        url: 'u',
      );
      expect(poll.text, 'have you watched this one?');
      expect(poll.poll!.question, '');
      // A question the text does not say stays; so does one with no text.
      expect(StoryPoll.of(const PostPoll(question: 'When?', options: []), text: 'Football').question, 'When?');
      expect(StoryPoll.of(const PostPoll(question: 'When?', options: []), text: 'Plans\nWhen?').question, '');
      expect(StoryPoll.of(const PostPoll(question: 'When?', options: [])).question, 'When?');

      // A name that is the username: no "@sp1" under "sp1".
      final bare = IdentityStory.profile(const UserProfile(id: 'u', username: 'sp1'), url: 'u');
      expect((bare.name, bare.subtitle), ('sp1', ''));
      final named = IdentityStory.profile(const UserProfile(id: 'u', username: 'sp1', displayName: 'Somya'), url: 'u');
      expect(named.subtitle, '@sp1');

      final community = IdentityStory.community(
        CommunitySummary.fromJson(const {'id': 'c', 'name': 'Chess Club', 'description': 'chess club.'}),
        url: 'u',
      );
      expect(community.description, '');

      final activity = ActivityStory.of(url: 'u', id: 'a', title: 'Main ground', location: 'main ground');
      expect(activity.location, '');
    });

    test('an activity: "Mon D • time", the calendar tile, the default cover when it has none', () {
      final story = ActivityStory.of(
        url: 'https://meetifyy.app/crew/a1',
        id: 'a1',
        title: 'Football',
        startDateIso: '2026-03-14T10:00:00',
        timeLabel: '7:00 AM',
        location: 'Main ground',
      );
      expect(story.meta, 'Mar 14 • 7:00 AM');
      expect((story.month, story.day), ('MAR', '14'));
      expect(story.image.kind, StoryImageKind.preset);
      final noDate = ActivityStory.of(url: 'u', id: 'a2', title: 'T', today: DateTime(2026, 11, 26));
      expect((noDate.meta, noDate.month, noDate.day), ('TBD', 'NOV', '26'));
    });
  });

  group('the card', () {
    bool isPng(Uint8List b) => b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;

    testWidgets('every kind draws a 1200 px wide PNG, as tall as its content', (tester) async {
      final images = <StoryImage, ui.Image>{};
      final short = PostStory.of(const Post(id: 'p', authorId: 'u1', author: author, text: 'Hi'), url: 'https://meetifyy.app/post/p');
      final long = PostStory.of(
        Post(id: 'p', authorId: 'u1', author: author, text: List.filled(80, 'word').join(' ')),
        url: 'https://meetifyy.app/post/p',
      );
      final cards = await tester.runAsync(() async => [
            await renderStoryCard(short, images),
            await renderStoryCard(long, images),
            await renderStoryCard(
              IdentityStory.profile(
                const UserProfile(id: 'u1', username: 'ananya', displayName: 'Ananya', cover: 'linear-gradient(90deg, #ff0000, #0000ff)'),
                url: 'https://meetifyy.app/profile/ananya',
              ),
              images,
            ),
            await renderStoryCard(
              ActivityStory.of(url: 'https://meetifyy.app/crew/a1', id: 'a1', title: 'Football', location: 'Ground'),
              images,
            ),
            // A video whose poster did not load still gets its tile.
            await renderStoryCard(
              PostStory.of(
                const Post(
                  id: 'v',
                  authorId: 'u1',
                  author: author,
                  text: 'Hi',
                  media: [PostMediaItem(rawSrc: 'posts/v.mp4', type: 'video')],
                ),
                url: 'https://meetifyy.app/post/v',
              ),
              images,
            ),
            await renderStoryCard(
              IdentityStory.profile(
                UserProfile(id: 'u1', username: 'ananya', cover: coverPatterns.first.css),
                url: 'https://meetifyy.app/profile/ananya',
              ),
              images,
            ),
          ]);
      for (final card in cards!) {
        expect(isPng(card.png), isTrue);
        expect(card.width, 1200);
      }
      expect(cards[1].height, greaterThan(cards[0].height), reason: 'more text, a taller card');
      expect(cards[4].height, greaterThan(cards[0].height), reason: 'the video tile is drawn');
    });

    test('text wraps by width, keeps paragraphs and ends cut text with an ellipsis', () {
      final style = MeetifyyFonts.interStyle(size: 40);
      final lines = wrapStoryLines('one two three four five six seven eight nine ten', 200, 3, style);
      expect(lines.length, 3);
      expect(lines.last.endsWith('…'), isTrue);
      expect(wrapStoryLines('a\n\nb', 1000, 5, style), ['a', '', 'b']);
      expect(ellipsizeStory('short', 1000, style), 'short');
    });
  });

  group('the sheet step', () {
    Future<_FakeInstagram> pump(WidgetTester tester, {required bool available, String appId = '1234567890'}) async {
      usePhone(tester);
      final instagram = _FakeInstagram(available: available);
      var done = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instagramStoriesProvider.overrideWithValue(instagram),
            appConfigProvider.overrideWithValue(AppConfig(
              environment: AppEnvironment.development,
              apiUrl: Uri.parse('https://api.example.test'),
              siteUrl: Uri.parse('https://example.test'),
              storagePublicUrl: null,
              supabaseUrl: Uri.parse('https://supabase.example.test'),
              supabaseAnonKey: 'anon',
              sentryDsn: null,
              sentryEnvironment: '',
              facebookAppId: appId,
            )),
          ],
          child: MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SizedBox(
                height: 700,
                child: InstagramStoryPanel(
                  model: PostStory.of(const Post(id: 'p', authorId: 'u1', author: author, text: 'Hi'),
                      url: 'https://meetifyy.app/post/p'),
                  onBack: () {},
                  onDone: () => done++,
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Generating story…'), findsOneWidget);
      // Loading the mark, drawing and encoding are real work: let them finish.
      for (var i = 0; i < 40 && find.text('Generating story…').evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      instagram.done = () => done;
      return instagram;
    }

    testWidgets('previews the card, then hands Instagram that PNG with the app id and colours', (tester) async {
      final instagram = await pump(tester, available: true);
      expect(find.bySemanticsLabel('Story card preview'), findsOneWidget);
      expect(find.text('You can move and resize the card in Instagram.'), findsOneWidget);
      await tester.tap(find.text('Share to Instagram'));
      await tester.pump();
      expect(instagram.shared, hasLength(1));
      final call = instagram.shared.single;
      expect(call.$1, '1234567890');
      expect(call.$2.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect((call.$3, call.$4), ('#1D4ED8', '#0F172A'));
      expect(find.text('Sent to Instagram. Finish your story there.'), findsOneWidget);
      await tester.tap(find.text('Done'));
      expect(instagram.done!(), 1);
    });

    testWidgets('without Instagram: says so and offers to check again', (tester) async {
      await pump(tester, available: false);
      expect(find.text('Instagram isn’t installed on this phone. Install it, then try again.'), findsOneWidget);
      expect(find.text('Check again'), findsOneWidget);
    });
  });
}

class _FakeInstagram implements InstagramStories {
  _FakeInstagram({required this.available});

  final bool available;
  final List<(String, Uint8List, String, String)> shared = [];
  int Function()? done;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<void> share({required String appId, required Uint8List png, required String top, required String bottom}) async {
    shared.add((appId, png, top, bottom));
  }
}

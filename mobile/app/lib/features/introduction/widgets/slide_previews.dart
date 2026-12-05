import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_providers.dart';
import '../../campus_events/campus_events.dart';
import '../../communities/communities.dart';
import '../../instant_match/instant_match.dart';
import '../../messages/messages.dart';
import '../../posts/posts.dart';
import '../application/preview_content.dart';
import '../application/preview_media.dart';
import 'scenery.dart';

final _content = PreviewContent();

/// What the app's own widgets need around them here: their pictures from the
/// app's files, and the overlay their menus hang from. The previews are a
/// picture, so the person's text size is left to the words above them.
class PreviewScope extends ConsumerStatefulWidget {
  const PreviewScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PreviewScope> createState() => _PreviewScopeState();
}

class _PreviewScopeState extends ConsumerState<PreviewScope> {
  /// One loader for good: a new one would have every picture here drawn again.
  late final _loader = PreviewMediaLoader(ref.read(mediaLoaderProvider));

  @override
  Widget build(BuildContext context) => ProviderScope(
        overrides: [mediaLoaderProvider.overrideWithValue(_loader)],
        child: MediaQuery.withNoTextScaling(child: Overlay.wrap(clipBehavior: Clip.none, child: widget.child)),
      );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ColoredBox(color: color, child: child),
      );
}

Widget _message(int index, {required bool greeting}) {
  final message = (greeting ? _content.greetings : _content.chat)[index];
  return MessageBubble(
    message: message,
    isMe: message.senderId == PreviewContent.me,
    isGroup: false,
    showStatusLine: false,
    isRunContinuation: false,
    viewerId: PreviewContent.me,
    swipeEnabled: false,
    onReply: () {},
  );
}

class CampusPreview extends StatelessWidget {
  const CampusPreview({super.key});

  @override
  Widget build(BuildContext context) => PostCard(post: _content.lawnPost, watchEntity: false);
}

class ConversationPreview extends StatelessWidget {
  const ConversationPreview({super.key});

  @override
  Widget build(BuildContext context) => _Sheet(
        color: context.colors.bgWhite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 160,
              child: ImHeroBlock(
                padding: const EdgeInsets.all(10),
                child: FittedBox(child: MatchedPair(you: _content.matchedYou, them: _content.matchedThem)),
              ),
            ),
            const SizedBox(height: 12),
            _message(0, greeting: false),
            _message(1, greeting: false),
            const SizedBox(height: 12),
          ],
        ),
      );
}

class CommunitiesPreview extends StatelessWidget {
  const CommunitiesPreview({super.key});

  @override
  Widget build(BuildContext context) => _Sheet(
        color: context.colors.bgMain,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              CommunityRow(community: _content.communities.first),
              PostCard(post: _content.pollPost, watchEntity: false),
            ],
          ),
        ),
      );
}

/// One of the three posters; the second is the one in front.
class EventPoster extends StatelessWidget {
  const EventPoster({super.key, required this.index});

  static const double width = 232;
  static const double height = width / CampusEventCard.aspect;

  final int index;

  @override
  Widget build(BuildContext context) => CampusEventCard(event: _content.events[index], width: width, onTap: () {});
}

/// The friends who greet you. Everything here is placed from [width], the size
/// of the group, as is the sun behind it, so it is the same picture on every
/// screen.
class WelcomePreview extends StatelessWidget {
  const WelcomePreview({super.key, required this.current, required this.width});

  final bool current;
  final double width;

  /// The group's height, for a width of 1.
  static const double _tall = 877 / 1100;

  static final List<Widget> _messages = [for (var i = 0; i < 2; i++) IntrinsicWidth(child: _message(i, greeting: true))];

  /// One to each side, with its emoji on the outer corner.
  Widget _greeting(int i) => Align(
        alignment: i == 0 ? Alignment.centerLeft : Alignment.centerRight,
        child: Pop(
          shown: current,
          delay: 0.15 + i * 0.3,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              _messages[i],
              if (i == 0)
                Positioned(top: -18, left: -14, width: 38, child: Pop(shown: current, delay: 0.35, child: introImage('emoji-love')))
              else
                Positioned(
                  bottom: -14,
                  right: -32,
                  width: 44,
                  height: 44,
                  child: Pop(
                    shown: current,
                    delay: 0.7,
                    child: Stack(
                      clipBehavior: Clip.none,
                      fit: StackFit.expand,
                      children: [Streamers(shown: current, delay: 0.95), introImage('emoji-party')],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        height: width * _tall,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: width * -0.09,
              bottom: width * -0.074,
              width: width * 1.18,
              child: introImage('friends-shadow', fit: BoxFit.fitWidth),
            ),
            Positioned.fill(child: introImage('friends')),
            Positioned(
              left: 0,
              right: 22,
              bottom: width * _tall + 8,
              child: Column(mainAxisSize: MainAxisSize.min, children: [_greeting(0), _greeting(1)]),
            ),
          ],
        ),
      );
}

/// Pops up [delay] seconds after its slide becomes the one being looked at.
class Pop extends StatelessWidget {
  const Pop({super.key, required this.shown, required this.child, this.delay = 0});

  final bool shown;
  final double delay;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final seconds = delay + 0.45;
    return AnimatedScale(
      scale: shown ? 1 : 0,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : Duration(milliseconds: shown ? (seconds * 1000).round() : 180),
      curve: shown ? Interval(delay / seconds, 1, curve: Curves.easeOutBack) : Curves.easeIn,
      child: child,
    );
  }
}

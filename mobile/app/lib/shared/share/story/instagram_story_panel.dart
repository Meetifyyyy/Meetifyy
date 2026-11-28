import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/config/app_config.dart';
import '../../../core/media/media_providers.dart';
import 'instagram_stories.dart';
import 'story_images.dart';
import 'story_model.dart';
import 'story_renderer.dart';

/// The Instagram Story step of the share sheet (InstagramStoryPanel.jsx and
/// useInstagramStory.js): the story as Instagram will receive it (the card
/// over the same two background colours), one status line, then Back and
/// Share to Instagram.
///
///   preparing ──▶ ready ──share──▶ opening ──▶ shared
///       │           │                 │
///       ▼           ▼                 ▼
///     error     unavailable         error ──retry──▶ preparing
///
/// The preview is the exact PNG that is sent. A result arriving after the
/// panel closed is dropped; every await ends in a visible state.
class InstagramStoryPanel extends ConsumerStatefulWidget {
  const InstagramStoryPanel({super.key, required this.model, required this.onBack, required this.onDone});

  final StoryModel model;
  final VoidCallback onBack;
  final VoidCallback onDone;

  @override
  ConsumerState<InstagramStoryPanel> createState() => _InstagramStoryPanelState();
}

enum StoryPhase { preparing, ready, unavailable, opening, shared, error }

/// The words for each failure (useInstagramStory.js MESSAGES).
String storyMessage(String? code) => switch (code) {
      'not_installed' || 'INSTAGRAM_NOT_INSTALLED' => 'Instagram isn’t installed on this phone. Install it, then try again.',
      'MISSING_APP_ID' => 'Instagram Stories isn’t set up in this version of Meetifyy.',
      'RENDER_FAILED' || 'INVALID_ASSET' => 'We couldn’t create the story card.',
      'FILE_ERROR' => 'The story card couldn’t be handed to Instagram.',
      'LAUNCH_FAILED' || 'BRIDGE_FAILED' => 'Instagram couldn’t be opened.',
      _ => 'Something went wrong while preparing your story.',
    };

class _InstagramStoryPanelState extends ConsumerState<InstagramStoryPanel> {
  StoryPhase _phase = StoryPhase.preparing;
  String? _code;
  StoryCard? _card;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  void _set(StoryPhase phase, [String? code]) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _code = code;
    });
  }

  Future<void> _prepare() async {
    final run = ++_generation;
    _set(StoryPhase.preparing);
    try {
      final instagram = ref.read(instagramStoriesProvider);
      final wanted = widget.model.images;
      final (available, card) = await (
        instagram.isAvailable(),
        () async {
          final cached = _card;
          if (cached != null) return cached;
          final images = wanted.isEmpty
              ? <StoryImage, ui.Image>{}
              : await loadStoryImages(wanted, () => ref.read(mediaLoaderProvider));
          try {
            return await renderStoryCard(widget.model, images);
          } finally {
            for (final image in images.values) {
              image.dispose();
            }
          }
        }(),
      ).wait;
      if (!mounted || run != _generation) return;
      setState(() => _card = card);
      _set(available ? StoryPhase.ready : StoryPhase.unavailable, available ? null : 'not_installed');
    } on Object {
      if (!mounted || run != _generation) return;
      _set(StoryPhase.error, 'RENDER_FAILED');
    }
  }

  Future<void> _share() async {
    final card = _card;
    if (card == null) return;
    _set(StoryPhase.opening);
    try {
      await ref.read(instagramStoriesProvider).share(
            appId: ref.read(appConfigProvider).facebookAppId,
            png: card.png,
            top: storyBackgroundTop,
            bottom: storyBackgroundBottom,
          );
      _set(StoryPhase.shared);
    } on InstagramStoriesError catch (e) {
      _set(StoryPhase.error, e.code);
    } on Object {
      _set(StoryPhase.error, 'LAUNCH_FAILED');
    }
  }

  void _retry() {
    // A card that was drawn is kept; only the hand-off is tried again.
    if (_card != null && _phase == StoryPhase.error && _code != 'RENDER_FAILED') {
      unawaited(_share());
    } else {
      unawaited(_prepare());
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final card = _card;
    final problem = _phase == StoryPhase.error || _phase == StoryPhase.unavailable;
    final busy = _phase == StoryPhase.preparing || _phase == StoryPhase.opening;
    final status = problem
        ? storyMessage(_code)
        : switch (_phase) {
            StoryPhase.preparing => 'Generating story…',
            StoryPhase.opening => 'Opening Instagram…',
            StoryPhase.shared => 'Sent to Instagram. Finish your story there.',
            _ => 'You can move and resize the card in Instagram.',
          };
    final cannotRetry = _code == 'MISSING_APP_ID';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A 9:16 story, shrunk to fit whatever height the sheet leaves.
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF1D4ED8), Color(0xFF0F172A)],
                      ),
                    ),
                    child: Center(
                      child: card != null
                          ? FractionallySizedBox(
                              widthFactor: 0.78,
                              heightFactor: 0.88,
                              child: Image.memory(
                                card.png,
                                fit: BoxFit.contain,
                                filterQuality: FilterQuality.medium,
                                semanticLabel: 'Story card preview',
                                gaplessPlayback: true,
                              ),
                            )
                          : _phase == StoryPhase.preparing
                              ? const MeetifyySpinner(size: 32, color: Color(0xFFFFFFFF))
                              : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                color: problem ? const Color(0xFFDC2626) : colors.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: _phase == StoryPhase.shared
                ? [
                    Expanded(child: _StoryButton(label: 'Share again', onTap: () => unawaited(_share()))),
                    const SizedBox(width: 10),
                    Expanded(child: _StoryButton(label: 'Done', primary: true, onTap: widget.onDone)),
                  ]
                : [
                    Expanded(
                      child: _StoryButton(label: 'Back', onTap: _phase == StoryPhase.opening ? null : widget.onBack),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: problem && !cannotRetry
                          ? _StoryButton(
                              label: _phase == StoryPhase.unavailable ? 'Check again' : 'Try again',
                              primary: true,
                              onTap: _retry,
                            )
                          : _StoryButton(
                              label: 'Share to Instagram',
                              primary: true,
                              busy: busy,
                              onTap: _phase == StoryPhase.ready ? () => unawaited(_share()) : null,
                            ),
                    ),
                  ],
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

/// The panel's buttons: 44 tall, 12 px corners, 600 weight; disabled at 55 %.
class _StoryButton extends StatelessWidget {
  const _StoryButton({required this.label, required this.onTap, this.primary = false, this.busy = false});

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.55,
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: primary ? colors.primary : colors.bgWhite,
            borderRadius: BorderRadius.circular(12),
            border: primary ? null : Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                const MeetifyySpinner(size: 16, color: Color(0xFFFFFFFF)),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 15.2,
                    weight: FontWeight.w600,
                    color: primary ? const Color(0xFFFFFFFF) : colors.textMain,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

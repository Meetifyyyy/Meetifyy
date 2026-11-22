import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../core/session/session_controller.dart';
import '../../../../core/utils/text_limit.dart';
import '../../../../shared/richtext/mention_input.dart';
import '../../../../shared/widgets/user_avatar.dart';
import '../../application/composer_controller.dart';
import 'poll_editor.dart';

/// Home inline post composer (`features/posts/components/PostComposer.jsx` + `.module.css`).
///
/// Collapsed state matches the 0.97-scaled reference measurements in
/// `mobile/docs/reference/home-and-posts.md`:
/// - Card: `377 × 60.13`, `borderRadius: 24`, `bgWhite`, `border: 1 px borderLight`
/// - Trigger row: `38.8 × 38.8` `UserAvatar`, `"What's on your mind?"` (`14.55 px / w450`),
///   and two `32.98 × 32.98` icon buttons (Attach Media + Create Poll).
/// - Expanding opens the multiline [MentionInput], media attachment strip,
///   optional [PollEditor], character limit ring, and `"Post"` pill button.
class PostComposer extends ConsumerStatefulWidget {
  const PostComposer({
    super.key,
    this.communityId,
    this.onPostCreated,
  });

  final String? communityId;
  final VoidCallback? onPostCreated;

  @override
  ConsumerState<PostComposer> createState() => _PostComposerState();
}

class _PostComposerState extends ConsumerState<PostComposer> {
  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _expandAndFocus({bool withPoll = false}) {
    ref.read(postComposerProvider.notifier).expand(withPoll: withPoll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  Future<void> _submit() async {
    final created = await ref
        .read(postComposerProvider.notifier)
        .submitPost(communityId: widget.communityId);
    if (created != null && mounted) {
      _textController.clear();
      _focusNode.unfocus();
      widget.onPostCreated?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(postComposerProvider);
    final notifier = ref.read(postComposerProvider.notifier);
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final colors = context.colors;

    if (_textController.text != state.content) {
      _textController.value = TextEditingValue(
        text: state.content,
        selection: TextSelection.collapsed(offset: state.content.length),
      );
    }

    final limit = evaluateTextLimit(
      state.content,
      maxLength: postMaxLength,
      warnAt: postWarnAt,
    );
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final inner = !state.isExpanded
        ? _CollapsedTrigger(
            avatar: user?.avatar,
            name: user?.shownName,
            hasDraft: state.content.trim().isNotEmpty,
            draftPreview: state.content.trim(),
            onTapText: _expandAndFocus,
            onTapImage: () => unawaited(notifier.pickAndAttachImage()),
            onTapPoll: () => _expandAndFocus(withPoll: true),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(13.58, 12.6, 13.58, 12.6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UserAvatar(
                      avatar: user?.avatar,
                      size: 38.8,
                      name: user?.shownName,
                    ),
                    const SizedBox(width: 11.64),
                    Expanded(
                      child: MentionInput(
                        controller: _textController,
                        focusNode: _focusNode,
                        placeholder: "What's on your mind?",
                        minLines: 2,
                        maxLines: 8,
                        maxLength: postMaxLength,
                        enabled: !state.submitting,
                        contentPadding: const EdgeInsets.only(top: 6, bottom: 6),
                        style: MeetifyyFonts.interStyle(
                          size: 15.2,
                          height: 1.5,
                          color: colors.textMain,
                        ),
                        placeholderStyle: MeetifyyFonts.interStyle(
                          size: 15.2,
                          height: 1.5,
                          color: colors.textLight,
                        ),
                        onChanged: notifier.updateContent,
                      ),
                    ),
                  ],
                ),
                if (state.media.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _ComposerMediaStrip(
                    items: state.media,
                    onRemove: notifier.removeMedia,
                    onRetry: (id) => unawaited(notifier.retryMediaUpload(id)),
                  ),
                ],
                if (state.showPoll) ...[
                  const SizedBox(height: 10),
                  PollEditor(
                    options: state.pollOptions,
                    enabled: !state.submitting,
                    onOptionChanged: notifier.updatePollOption,
                    onAddOption: notifier.addPollOption,
                    onRemoveOption: notifier.removePollOption,
                    onClosePoll: notifier.togglePoll,
                  ),
                ],
                if (state.error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    state.error!,
                    style: MeetifyyFonts.interStyle(
                      size: 12.6,
                      weight: FontWeight.w500,
                      color: colors.danger,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  height: 1,
                  child: ColoredBox(color: colors.borderLight),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _ComposerToolButton(
                      icon: MeetifyyIcons.image,
                      semanticLabel: 'Attach image',
                      active: state.media.isNotEmpty,
                      enabled: !state.submitting &&
                          state.media.length < maxPostMediaItems,
                      onTap: () => unawaited(notifier.pickAndAttachImage()),
                    ),
                    const SizedBox(width: 6),
                    _ComposerToolButton(
                      icon: MeetifyyIcons.barChart2,
                      semanticLabel: 'Toggle poll',
                      active: state.showPoll,
                      enabled: !state.submitting,
                      onTap: notifier.togglePoll,
                    ),
                    const Spacer(),
                    if (state.content.isNotEmpty) ...[
                      _CharacterLimitRing(limit: limit),
                      const SizedBox(width: 10),
                    ],
                    if (state.content.trim().isEmpty &&
                        state.media.isEmpty &&
                        !state.showPoll)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Pressable(
                          onTap: () {
                            _focusNode.unfocus();
                            notifier.collapseIfEmpty();
                          },
                          child: Text(
                            'Cancel',
                            style: MeetifyyFonts.interStyle(
                              size: 13,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    Pressable(
                      enabled: state.canSubmit,
                      onTap: () => unawaited(_submit()),
                      semanticLabel: 'Publish post',
                      child: Opacity(
                        opacity: state.canSubmit ? 1.0 : 0.45,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(Radii.full),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 8.5,
                            ),
                            child: state.submitting
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: MeetifyySpinner.button(
                                      color: Color(0xFFFFFFFF),
                                    ),
                                  )
                                : Text(
                                    'Post',
                                    style: MeetifyyFonts.interStyle(
                                      size: 13.8,
                                      weight: FontWeight.w600,
                                      color: const Color(0xFFFFFFFF),
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: state.isExpanded
              ? colors.primary.withValues(alpha: colors.isDark ? 0.45 : 0.28)
              : colors.borderLight,
        ),
        boxShadow: Shadows.sm(colors),
      ),
      child: disableAnimations
          ? inner
          : AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: const Cubic(0.22, 1, 0.36, 1),
              alignment: Alignment.topCenter,
              child: inner,
            ),
    );
  }
}

class _CollapsedTrigger extends StatelessWidget {
  const _CollapsedTrigger({
    required this.avatar,
    required this.name,
    required this.hasDraft,
    required this.draftPreview,
    required this.onTapText,
    required this.onTapImage,
    required this.onTapPoll,
  });

  final String? avatar;
  final String? name;
  final bool hasDraft;
  final String draftPreview;
  final VoidCallback onTapText;
  final VoidCallback onTapImage;
  final VoidCallback onTapPoll;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTapText,
      child: SizedBox(
        height: 60.13,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13.58),
          child: Row(
            children: [
              UserAvatar(
                avatar: avatar,
                size: 38.8,
                name: name,
              ),
              const SizedBox(width: 11.64),
              Expanded(
                child: Text(
                  hasDraft ? draftPreview : "What's on your mind?",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 14.55,
                    weight: FontWeight.w400,
                    color: hasDraft ? colors.textMain : colors.textLight,
                  ),
                ),
              ),
              const SizedBox(width: 3.88),
              _ComposerToolButton(
                icon: MeetifyyIcons.image,
                semanticLabel: 'Attach media',
                onTap: onTapImage,
              ),
              const SizedBox(width: 3.88),
              _ComposerToolButton(
                icon: MeetifyyIcons.barChart2,
                semanticLabel: 'Create poll',
                onTap: onTapPoll,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ComposerToolButton extends StatelessWidget {
  const _ComposerToolButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
    this.enabled = true,
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      enabled: enabled,
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.4,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? colors.primary.withValues(alpha: colors.isDark ? 0.18 : 0.10)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(11.64),
          ),
          child: SizedBox(
            width: 32.98,
            height: 32.98,
            child: Center(
              child: MeetifyyIcon(
                icon,
                size: 17.46,
                strokeWidth: 2,
                color: active ? colors.primary : colors.textLight,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ComposerMediaStrip extends StatelessWidget {
  const _ComposerMediaStrip({
    required this.items,
    required this.onRemove,
    required this.onRetry,
  });

  final List<ComposerMediaAttachment> items;
  final ValueChanged<String> onRemove;
  final ValueChanged<String> onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 88,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          return SizedBox(
            width: 88,
            height: 88,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    item.previewBytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                  ),
                  if (item.uploading)
                    const ColoredBox(
                      color: Color.fromRGBO(0, 0, 0, 0.45),
                      child: Center(
                        child: MeetifyySpinner(size: 20, color: Color(0xFFFFFFFF)),
                      ),
                    ),
                  if (item.error != null)
                    GestureDetector(
                      onTap: () => onRetry(item.localId),
                      child: const ColoredBox(
                        color: Color.fromRGBO(220, 38, 38, 0.72),
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.refreshCw,
                            size: 20,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Pressable(
                      onTap: () => onRemove(item.localId),
                      semanticLabel: 'Remove attachment',
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(
                          color: Color.fromRGBO(15, 23, 42, 0.76),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const MeetifyyIcon(
                          MeetifyyIcons.x,
                          size: 13,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CharacterLimitRing extends StatelessWidget {
  const _CharacterLimitRing({required this.limit});

  final TextLimitStatus limit;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final ringColor = limit.isAtLimit
        ? colors.danger
        : (limit.isNearLimit ? const Color(0xFFF59E0B) : colors.primary);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (limit.isNearLimit) ...[
          Text(
            '${limit.remaining}',
            style: MeetifyyFonts.interStyle(
              size: 11.5,
              weight: FontWeight.w600,
              color: ringColor,
            ),
          ),
          const SizedBox(width: 6),
        ],
        SizedBox(
          width: 20,
          height: 20,
          child: CustomPaint(
            painter: _RingPainter(
              progress: limit.progress,
              trackColor: colors.border,
              fillColor: ringColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.fillColor,
  });

  final double progress;
  final Color trackColor;
  final Color fillColor;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 2.2;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - stroke) / 2;
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = fillColor;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.fillColor != fillColor;
}

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/utils/text_limit.dart';
import '../../../shared/richtext/mention_input.dart';
import '../../../shared/widgets/user_avatar.dart';

/// Floating bottom reply bar on `/post/:id`
/// (`features/feed/components/post/ReplyDock.jsx` + `ReplyDock.module.css`).
///
/// Matches the Capacitor app's floating half-strip geometry:
/// - The `48 px` rounded pill sits half on a solid `surfaceScreen` bottom strip
///   with a top `1 px borderLight` hairline so comments scroll beneath a crisp
///   edge while the pill's upper half floats cleanly over them.
/// - `38 px` user avatar + `"Post your reply..."` input.
/// - The `32 × 32` blue Send button smoothly slides/scales open (`0 → 32 px`)
///   ONLY when there is text to send (or while submitting).
/// - Lifts smoothly above the IME via [KeyboardLift].
class ReplyDock extends ConsumerStatefulWidget {
  const ReplyDock({
    super.key,
    required this.controller,
    required this.focusNode,
    this.replyTo,
    this.submitting = false,
    this.onMentionSelected,
    required this.onCancelReply,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Comment? replyTo;
  final bool submitting;
  final ValueChanged<PostAuthor>? onMentionSelected;
  final VoidCallback onCancelReply;
  final VoidCallback onSubmit;

  @override
  ConsumerState<ReplyDock> createState() => _ReplyDockState();
}

class _ReplyDockState extends ConsumerState<ReplyDock>
    with SingleTickerProviderStateMixin {
  static const double _dockGap = 8;
  static const double _barMinHeight = 48;

  late final AnimationController _sendCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final Animation<double> _sendAnim = CurvedAnimation(
    parent: _sendCtrl,
    curve: const Cubic(0.22, 0.9, 0.3, 1.0),
    reverseCurve: const Cubic(0.22, 0.9, 0.3, 1.0),
  );

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChange);
    if (_shouldShowSend) _sendCtrl.value = 1.0;
  }

  @override
  void didUpdateWidget(covariant ReplyDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onTextChange);
      widget.controller.addListener(_onTextChange);
    }
    _syncSend();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChange);
    _sendCtrl.dispose();
    super.dispose();
  }

  bool get _shouldShowSend =>
      widget.controller.text.trim().isNotEmpty || widget.submitting;

  void _syncSend() {
    final open = _shouldShowSend;
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced) {
      _sendCtrl.value = open ? 1.0 : 0.0;
    } else if (open) {
      unawaited(_sendCtrl.forward());
    } else {
      unawaited(_sendCtrl.reverse());
    }
  }

  void _onTextChange() {
    if (!mounted) return;
    _syncSend();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final text = widget.controller.text;
    final limit = evaluateTextLimit(
      text,
      maxLength: commentMaxLength,
      warnAt: commentWarnAt,
    );
    final canSend = !widget.submitting &&
        text.trim().isNotEmpty &&
        text.length <= commentMaxLength;
    final replyTo = widget.replyTo;
    final navInset = MediaQuery.viewPaddingOf(context).bottom;
    final surface = colors.surfaceScreen(MediaQuery.sizeOf(context).width);
    final stripHeight = _dockGap + navInset + (_barMinHeight / 2);

    return KeyboardLift(
      base: navInset,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          // Solid strip behind the lower half of the pill (or full height when
          // the "Replying to" tag is shown) so comments scroll cleanly under it.
          Positioned(
            left: 0,
            right: 0,
            top: replyTo != null ? 0 : null,
            bottom: 0,
            height: replyTo != null ? null : stripHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                border: Border(top: BorderSide(color: colors.borderLight)),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(8, 12, 8, _dockGap + navInset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (replyTo != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 4, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              style: MeetifyyFonts.interStyle(
                                size: 12.6,
                                color: colors.textMuted,
                              ),
                              children: [
                                const TextSpan(text: 'Replying to '),
                                TextSpan(
                                  text: '@${replyTo.author.username}',
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.6,
                                    weight: FontWeight.w600,
                                    color: colors.textMain,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Pressable(
                          onTap: widget.onCancelReply,
                          semanticLabel: 'Cancel reply',
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: Center(
                              child: MeetifyyIcon(
                                MeetifyyIcons.x,
                                size: 14,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (limit.isNearLimit)
                  Padding(
                    padding: const EdgeInsets.only(right: 14, bottom: 5),
                    child: Text(
                      limit.isAtLimit
                          ? '${limit.length} / $commentMaxLength'
                          : '${limit.length} / $commentMaxLength',
                      textAlign: TextAlign.right,
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        weight: limit.isAtLimit
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: limit.isAtLimit
                            ? colors.danger
                            : colors.textMuted,
                      ),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: colors.border, width: 0.75),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: _barMinHeight),
                    child: Padding(
                      padding: const EdgeInsets.all(4.5),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          UserAvatar(
                            avatar: user?.avatar,
                            size: 38,
                            name: user?.shownName,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: MentionInput(
                              controller: widget.controller,
                              focusNode: widget.focusNode,
                              placeholder: replyTo != null
                                  ? 'Reply to @${replyTo.author.username}…'
                                  : 'Post your reply...',
                              minLines: 1,
                              maxLines: 4,
                              maxLength: commentMaxLength,
                              enabled: !widget.submitting,
                              showSuggestionsAbove: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 8,
                              ),
                              style: MeetifyyFonts.interStyle(
                                size: 15.2,
                                height: 1.4,
                                color: colors.textMain,
                              ),
                              placeholderStyle: MeetifyyFonts.interStyle(
                                size: 15.2,
                                height: 1.4,
                                color: colors.textMuted,
                              ),
                              onMentionSelected: widget.onMentionSelected,
                            ),
                          ),
                          // Send slot smoothly grows from 0 → 36 px when typing.
                          SizeTransition(
                            axis: Axis.horizontal,
                            sizeFactor: _sendAnim,
                            alignment: Alignment.centerRight,
                            child: FadeTransition(
                              opacity: _sendAnim,
                              child: ScaleTransition(
                                scale: Tween<double>(begin: 0.5, end: 1.0)
                                    .animate(_sendAnim),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.only(left: 6, bottom: 3),
                                  child: Pressable(
                                    enabled: canSend,
                                    onTap: widget.onSubmit,
                                    semanticLabel: 'Send comment',
                                    child: Opacity(
                                      opacity: canSend ? 1.0 : 0.55,
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: colors.primary,
                                          shape: BoxShape.circle,
                                        ),
                                        alignment: Alignment.center,
                                        child: widget.submitting
                                            ? const MeetifyySpinner.button(
                                                color: Color(0xFFFFFFFF),
                                              )
                                            : const MeetifyyIcon(
                                                MeetifyyIcons.send,
                                                size: 16,
                                                color: Color(0xFFFFFFFF),
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

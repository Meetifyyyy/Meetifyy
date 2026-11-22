import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/utils/text_limit.dart';
import '../../../shared/richtext/mention_input.dart';
import '../../../shared/widgets/user_avatar.dart';

/// Fixed bottom comment composer dock on `/post/:id`
/// (`features/posts/components/ReplyDock.jsx` + `.module.css`).
///
/// Lifted smoothly with the IME via [KeyboardLift], matching the 0.97-scaled
/// measurements in `mobile/docs/reference/home-and-posts.md`:
/// - Dock sit above the bottom nav (`bottom: 56 + safeBottom`) and translates
///   with the keyboard (`KeyboardLift`).
/// - Pill container: `borderRadius: 24`, `bgSoft`, `1 px borderLight`,
///   `28 px` user avatar, `MentionInput`, character counter when ≥ 400 chars,
///   and `32 × 32` circular send button.
class ReplyDock extends ConsumerStatefulWidget {
  const ReplyDock({
    super.key,
    required this.controller,
    required this.focusNode,
    this.replyTo,
    this.submitting = false,
    required this.onCancelReply,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final Comment? replyTo;
  final bool submitting;
  final VoidCallback onCancelReply;
  final VoidCallback onSubmit;

  @override
  ConsumerState<ReplyDock> createState() => _ReplyDockState();
}

class _ReplyDockState extends ConsumerState<ReplyDock> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChange);
  }

  @override
  void didUpdateWidget(covariant ReplyDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onTextChange);
      widget.controller.addListener(_onTextChange);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChange);
    super.dispose();
  }

  void _onTextChange() {
    if (mounted) setState(() {});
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
    final navClearance = MediaQuery.paddingOf(context).bottom;

    return KeyboardLift(
      base: navClearance,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceScreen(MediaQuery.sizeOf(context).width),
          border: Border(top: BorderSide(color: colors.borderLight)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, 8 + navClearance),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (replyTo != null)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 4, bottom: 6),
                  child: Row(
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.cornerUpRight,
                        size: 13.5,
                        color: colors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Replying to @${replyTo.author.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 12.2,
                            weight: FontWeight.w500,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                      Pressable(
                        onTap: widget.onCancelReply,
                        semanticLabel: 'Cancel reply',
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: MeetifyyIcon(
                            MeetifyyIcons.x,
                            size: 14,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: colors.borderLight),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(9, 5, 6, 5),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: UserAvatar(
                          avatar: user?.avatar,
                          size: 28,
                          name: user?.shownName,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: MentionInput(
                          controller: widget.controller,
                          focusNode: widget.focusNode,
                          placeholder: replyTo != null
                              ? 'Reply to @${replyTo.author.username}…'
                              : 'Write a comment…',
                          minLines: 1,
                          maxLines: 4,
                          maxLength: commentMaxLength,
                          enabled: !widget.submitting,
                          showSuggestionsAbove: true,
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          style: MeetifyyFonts.interStyle(
                            size: 14.4,
                            height: 1.4,
                            color: colors.textMain,
                          ),
                          placeholderStyle: MeetifyyFonts.interStyle(
                            size: 14.4,
                            height: 1.4,
                            color: colors.textLight,
                          ),
                        ),
                      ),
                      if (limit.isNearLimit) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7, right: 6),
                          child: Text(
                            '${limit.length}/$commentMaxLength',
                            style: MeetifyyFonts.interStyle(
                              size: 11,
                              weight: FontWeight.w600,
                              color: limit.isAtLimit
                                  ? colors.danger
                                  : colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Pressable(
                        enabled: canSend,
                        onTap: widget.onSubmit,
                        semanticLabel: 'Send comment',
                        child: AnimatedScale(
                          scale: canSend ? 1.0 : 0.9,
                          duration: const Duration(milliseconds: 150),
                          child: Opacity(
                            opacity: canSend ? 1.0 : 0.4,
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
                                      size: 15,
                                      color: Color(0xFFFFFFFF),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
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

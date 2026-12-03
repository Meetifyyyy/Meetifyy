import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../domain/message_runs.dart';
import '../domain/send_failure.dart';
import 'chat_media_widgets.dart';
import 'message_context_menu.dart';
import 'reply_preview_content.dart';
import 'shared_entity_cards.dart';
import 'swipe_to_reply.dart';
import 'voice_message_player.dart';

const int _bubbleTextClipChars = 300;
const int _bubbleTextClipLines = 10;

/// Chat message bubble (`MessageBubble.jsx`):
/// - Uniform 4-corner `22 px` radius
/// - Own messages in gradient `#2563EB -> #4F46E5`, white text
/// - Incoming messages in `#E8E8EE` (light) / `#33343A` (dark)
/// - Always-visible `28 px` avatar & `12 px` muted sender name on incoming group messages
/// - Unsent state rendered inside standard bubble with italic text & timestamp
/// - Bottom-right timestamps inside bubbles & `.msgImageFooter` pill below standalone cards/media/voice
/// - Exact standalone (`max 230×240`, `16 px` radius) and inline (`max 210×240`, `12 px` radius) media sizing
/// - Static video preview tile with poster/frame thumbnail, `52×52` play overlay, `m:ss` badge & fullscreen viewer
/// - Upload progress ring overlay + Retry/Cancel controls
/// - `PostReplyPreviewCard` rendered above replies to shared posts
class MessageBubble extends ConsumerStatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.isMe,
    required this.isGroup,
    required this.showStatusLine,
    required this.isRunContinuation,
    this.viewerId,
    this.highlighted = false,
    this.highlightEpoch = 0,
    this.swipeEnabled = true,
    this.precomputedTimeLabel,
    required this.onReply,
    this.onUnsend,
    this.onDeleteForMe,
    this.onRetry,
    this.onCancelUpload,
    this.onJumpToMessage,
    this.onOpenMedia,
    this.onTapSender,
  });

  final ChatMessage message;
  final bool isMe;
  final bool isGroup;
  final bool showStatusLine;
  final bool isRunContinuation;
  final String? viewerId;
  final bool highlighted;
  final int highlightEpoch;
  final bool swipeEnabled;
  final String? precomputedTimeLabel;
  final VoidCallback onReply;
  final VoidCallback? onUnsend;
  final VoidCallback? onDeleteForMe;
  final VoidCallback? onRetry;
  final VoidCallback? onCancelUpload;
  final ValueChanged<String>? onJumpToMessage;
  final VoidCallback? onOpenMedia;
  final VoidCallback? onTapSender;

  @override
  ConsumerState<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends ConsumerState<MessageBubble>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  AnimationController? _highlightController;

  AnimationController _ensureHighlightController() {
    return _highlightController ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
  }

  @override
  void initState() {
    super.initState();
    if (widget.highlighted) {
      unawaited(_ensureHighlightController().forward(from: 0.0));
    }
  }

  @override
  void didUpdateWidget(MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.highlighted &&
        (!oldWidget.highlighted ||
            widget.highlightEpoch != oldWidget.highlightEpoch)) {
      unawaited(_ensureHighlightController().forward(from: 0.0));
    } else if (!widget.highlighted && oldWidget.highlighted) {
      _highlightController?.stop();
      _highlightController?.value = 0.0;
    }
  }

  @override
  void dispose() {
    _highlightController?.dispose();
    super.dispose();
  }

  static double _computeHighlightPulse(double t) {
    if (t <= 0.0 || t >= 1.0) return 0.0;
    if (t < 0.14) {
      return Curves.easeOut.transform(t / 0.14);
    }
    if (t < 0.58) {
      final holdT = (t - 0.14) / (0.58 - 0.14);
      return 1.0 - (0.28 * holdT);
    }
    final fadeT = (t - 0.58) / (1.0 - 0.58);
    return 0.72 * (1.0 - Curves.easeOutCubic.transform(fadeT));
  }

  void _openContextMenu(Offset globalPosition) {
    final msg = widget.message;
    unawaited(HapticFeedback.mediumImpact());
    unawaited(
      showMessageContextMenu(
        context: context,
        globalPoint: globalPosition,
        message: msg,
        isMe: widget.isMe,
        onReply: widget.onReply,
        onUnsend: widget.onUnsend ?? () {},
        onDeleteForMe: widget.onDeleteForMe ?? () {},
        toasts: ref.read(toastsProvider),
      ),
    );
  }

  static String _resolveTimeLabel(ChatMessage msg) {
    final ms = msg.timestamp > 0
        ? msg.timestamp
        : (DateTime.tryParse(msg.createdAt)?.millisecondsSinceEpoch ?? 0);
    if (ms > 0) {
      return formatMessageTime(DateTime.fromMillisecondsSinceEpoch(ms));
    }
    if (msg.time.trim().isNotEmpty) return msg.time.trim();
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final msg = widget.message;
    final isMe = widget.isMe;
    final isUnsent = msg.isUnsent || msg.text == 'This message was unsent';
    final showGroupIncomingHeader = widget.isGroup && !isMe && !isUnsent;
    final timeLabel = (widget.precomputedTimeLabel != null &&
            widget.precomputedTimeLabel!.isNotEmpty)
        ? widget.precomputedTimeLabel!
        : _resolveTimeLabel(msg);
    final isPostReply = !isUnsent && msg.replyTo != null && msg.replyTo!.isPostReply;

    final maxBubbleWidth =
        math.min(MediaQuery.sizeOf(context).width * 0.78, 326.0);

    final topGap = widget.isRunContinuation ? 2.4 : 8.0;
    final bottomStatusVisible = isMe &&
        (widget.showStatusLine || msg.isSending || msg.isFailed || msg.queued);

    Widget bubbleCore;
    if (isUnsent) {
      bubbleCore = _UnsentBubble(
        isMe: isMe,
        colors: colors,
        maxWidth: maxBubbleWidth,
        timeLabel: timeLabel,
      );
    } else {
      bubbleCore = _buildStandardContent(
        context,
        colors,
        maxBubbleWidth,
        timeLabel: timeLabel,
        hasPostReplyAbove: isPostReply,
      );
    }

    if (msg.isSending && !msg.isUploading) {
      bubbleCore = Opacity(opacity: 0.78, child: bubbleCore);
    }

    bubbleCore = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPressStart: (details) => _openContextMenu(details.globalPosition),
      child: bubbleCore,
    );

    final swipeable = SwipeToReply(
      isMe: isMe,
      enabled:
          widget.swipeEnabled && !isUnsent && !msg.isSending && !msg.isFailed,
      onReply: widget.onReply,
      child: Column(
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showGroupIncomingHeader)
            Padding(
              padding: const EdgeInsets.only(left: 36, bottom: 3),
              child: Pressable(
                onTap: widget.onTapSender,
                child: Text(
                  msg.senderName.trim().isNotEmpty
                      ? msg.senderName.trim()
                      : 'Member',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w500,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ),
          if (isPostReply)
            Padding(
              padding: EdgeInsets.only(
                left: (widget.isGroup && !isMe) ? 36 : 0,
              ),
              child: PostReplyPreviewCard(
                replyTo: msg.replyTo!,
                isMe: isMe,
                senderName: msg.senderName,
                viewerId: widget.viewerId,
                maxWidth: maxBubbleWidth,
                onTapFallbackMessage: msg.replyTo!.id.isNotEmpty &&
                        widget.onJumpToMessage != null
                    ? () => widget.onJumpToMessage!(msg.replyTo!.id)
                    : null,
              ),
            ),
          Row(
            mainAxisAlignment:
                isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (widget.isGroup && !isMe) ...[
                Pressable(
                  onTap: widget.onTapSender,
                  child: UserAvatar(
                    avatar: msg.senderAvatar,
                    size: 28,
                    name: msg.senderName,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(child: bubbleCore),
            ],
          ),
          if (bottomStatusVisible)
            Padding(
              padding: msg.isFailed
                  ? const EdgeInsets.only(top: 5, right: 4, bottom: 3)
                  : const EdgeInsets.only(top: 3, right: 6),
              child: _MessageStatusLine(
                message: msg,
                onRetry: widget.onRetry,
              ),
            ),
        ],
      ),
    );

    final controller = _highlightController;
    if (!widget.highlighted && (controller == null || controller.value <= 0.0)) {
      return Container(
        margin: EdgeInsets.only(top: topGap),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: swipeable,
      );
    }

    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final baseTint = colors.isDark
        ? const Color(0xFF818CF8)
        : const Color(0xFF6366F1);
    final peakAlpha = colors.isDark ? 0.42 : 0.26;
    final activeController = controller ?? _ensureHighlightController();

    return AnimatedBuilder(
      animation: activeController,
      builder: (context, child) {
        final pulse = disableAnimations
            ? (widget.highlighted ? 1.0 : 0.0)
            : (widget.highlighted
                ? _computeHighlightPulse(activeController.value)
                : 0.0);
        return Container(
          margin: EdgeInsets.only(top: topGap),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: pulse > 0.001
                ? baseTint.withValues(alpha: peakAlpha * pulse)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(16),
          ),
          child: child,
        );
      },
      child: swipeable,
    );
  }

  Widget _buildStandardContent(
    BuildContext context,
    MeetifyyColors colors,
    double maxBubbleWidth, {
    required String timeLabel,
    required bool hasPostReplyAbove,
  }) {
    final msg = widget.message;
    final isMe = widget.isMe;
    final hasText = msg.text.trim().isNotEmpty;
    final hasInlineReply = msg.replyTo != null && !hasPostReplyAbove;
    final hasInvite = msg.inviteData != null && msg.inviteData!.isNotEmpty;
    final hasMedia = msg.isVoiceNote ||
        (msg.mediaUrl != null && msg.mediaUrl!.isNotEmpty) ||
        (msg.thumbnailUrl != null && msg.thumbnailUrl!.isNotEmpty) ||
        (msg.localMediaPath != null && msg.localMediaPath!.isNotEmpty) ||
        msg.isUploading ||
        msg.isUploadFailed;

    if (hasInvite && !hasText && !hasInlineReply && !hasMedia) {
      return SharedEntityCard(
        message: msg,
        isMe: isMe,
        standaloneTimeLabel: timeLabel,
        maxWidth: maxBubbleWidth,
      );
    }

    if (msg.isVoiceNote && !hasText && !hasInlineReply) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            width: 275,
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 11),
            decoration: _bubbleDecoration(isMe: isMe, colors: colors),
            child: VoiceMessagePlayer(
              playbackId: msg.id.isNotEmpty ? msg.id : (msg.clientId ?? ''),
              sourceRef: msg.localMediaPath ?? msg.mediaUrl,
              durationSeconds: msg.duration ?? 0,
              isMe: isMe,
              width: 247,
            ),
          ),
          StandaloneTimeFooter(timeText: timeLabel, isMe: isMe),
        ],
      );
    }

    if (msg.isVoiceNote) {
      return _BubbleChrome(
        isMe: isMe,
        colors: colors,
        maxWidth: math.max(maxBubbleWidth, 298),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        child: _buildTextOrVoiceBubbleBody(
          context,
          colors: colors,
          replyWidget: hasInlineReply
              ? ReplyPreviewContent(
                  replyTo: msg.replyTo!,
                  isMe: isMe,
                  viewerId: widget.viewerId,
                  onTap: msg.replyTo!.id.isNotEmpty &&
                          widget.onJumpToMessage != null
                      ? () => widget.onJumpToMessage!(msg.replyTo!.id)
                      : null,
                )
              : null,
          attachmentWidgets: [
            VoiceMessagePlayer(
              playbackId: msg.id.isNotEmpty ? msg.id : (msg.clientId ?? ''),
              sourceRef: msg.localMediaPath ?? msg.mediaUrl,
              durationSeconds: msg.duration ?? 0,
              isMe: isMe,
              width: 275,
            ),
          ],
          hasText: hasText,
          text: msg.text,
          mentions: msg.mentions,
          isMe: isMe,
          timeLabel: timeLabel,
        ),
      );
    }

    if (hasMedia && !hasText && !hasInlineReply && !hasInvite) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          _BubbleMediaContent(
            message: msg,
            isMe: isMe,
            isInline: false,
            onOpenMedia: widget.onOpenMedia,
            onRetry: widget.onRetry,
            onCancelUpload: widget.onCancelUpload,
          ),
          StandaloneTimeFooter(timeText: timeLabel, isMe: isMe),
        ],
      );
    }

    return _BubbleChrome(
      isMe: isMe,
      colors: colors,
      maxWidth: maxBubbleWidth,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: _buildTextOrVoiceBubbleBody(
        context,
        colors: colors,
        replyWidget: hasInlineReply
            ? ReplyPreviewContent(
                replyTo: msg.replyTo!,
                isMe: isMe,
                viewerId: widget.viewerId,
                onTap: msg.replyTo!.id.isNotEmpty &&
                        widget.onJumpToMessage != null
                    ? () => widget.onJumpToMessage!(msg.replyTo!.id)
                    : null,
              )
            : null,
        attachmentWidgets: [
          if (hasInvite)
            SharedEntityCard(
              message: msg,
              isMe: isMe,
              maxWidth: math.max(180.0, maxBubbleWidth - 28.0),
            ),
          if (hasMedia)
            _BubbleMediaContent(
              message: msg,
              isMe: isMe,
              isInline: true,
              onOpenMedia: widget.onOpenMedia,
              onRetry: widget.onRetry,
              onCancelUpload: widget.onCancelUpload,
            ),
        ],
        hasText: hasText,
        text: msg.text,
        mentions: msg.mentions,
        isMe: isMe,
        timeLabel: timeLabel,
      ),
    );
  }

  Widget _buildTextOrVoiceBubbleBody(
    BuildContext context, {
    required MeetifyyColors colors,
    required Widget? replyWidget,
    required List<Widget> attachmentWidgets,
    required bool hasText,
    required String text,
    required List<PostMention> mentions,
    required bool isMe,
    required String timeLabel,
  }) {
    final Widget? attachmentBlock;
    if (attachmentWidgets.isEmpty) {
      attachmentBlock = null;
    } else if (attachmentWidgets.length == 1) {
      attachmentBlock = attachmentWidgets.first;
    } else {
      attachmentBlock = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < attachmentWidgets.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            attachmentWidgets[i],
          ],
        ],
      );
    }

    if (!hasText) {
      return _BubbleContentLayout(
        children: [
          if (replyWidget != null)
            _BubbleSlot(kind: _BubbleSlotKind.reply, child: replyWidget),
          if (attachmentBlock != null)
            _BubbleSlot(
              kind: _BubbleSlotKind.attachment,
              child: attachmentBlock,
            ),
          if (timeLabel.isNotEmpty)
            _BubbleSlot(
              kind: _BubbleSlotKind.time,
              child: BubbleTimeLabel(timeText: timeLabel, isMe: isMe),
            ),
        ],
      );
    }

    final lines = '\n'.allMatches(text).length + 1;
    final needsClip =
        text.length > _bubbleTextClipChars || lines > _bubbleTextClipLines;

    String visibleText = text;
    List<PostMention> visibleMentions = mentions;
    if (needsClip && !_expanded) {
      final lineList = text.split('\n');
      if (lineList.length > _bubbleTextClipLines) {
        visibleText = lineList.take(_bubbleTextClipLines).join('\n');
      }
      if (visibleText.length > _bubbleTextClipChars) {
        visibleText = visibleText.characters.take(_bubbleTextClipChars).string;
      }
      visibleText = '${visibleText.trimRight()}…';
      final maxLen = visibleText.length;
      visibleMentions =
          mentions.where((m) => m.end <= maxLen).toList(growable: false);
    }

    final textColor = isMe ? const Color(0xFFFFFFFF) : colors.textMain;
    final linkColor = isMe
        ? const Color(0xFFDBEAFE)
        : (colors.isDark ? const Color(0xFF93C5FD) : const Color(0xFF1D4ED8));
    final mentionPillBg = isMe
        ? const Color(0x38FFFFFF)
        : (colors.isDark ? const Color(0x2960A5FA) : const Color(0x1A1D4ED8));

    final rich = RichTextView(
      text: visibleText,
      mentions: visibleMentions,
      truncate: false,
      textWidthBasis: TextWidthBasis.longestLine,
      style: MeetifyyFonts.interStyle(
        size: 15,
        height: 1.38,
        color: textColor,
      ),
      linkStyle: MeetifyyFonts.interStyle(
        size: 15,
        height: 1.38,
        weight: FontWeight.w500,
        color: linkColor,
      ).copyWith(
        decoration: TextDecoration.underline,
        decorationColor: linkColor,
      ),
      mentionPillBackground: mentionPillBg,
      mentionPillStyle: MeetifyyFonts.interStyle(
        size: 14.5,
        height: 1.3,
        weight: FontWeight.w600,
        color: isMe ? const Color(0xFFFFFFFF) : linkColor,
      ),
    );

    if (needsClip) {
      final textWithClipBlock = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          rich,
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Pressable(
                onTap: () => setState(() => _expanded = !_expanded),
                child: Text(
                  _expanded ? 'Show less' : 'Show more',
                  style: MeetifyyFonts.interStyle(
                    size: 12.5,
                    weight: FontWeight.w700,
                    color: isMe
                        ? const Color(0xFFFFFFFF)
                        : colors.primaryInk,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              BubbleTimeLabel(timeText: timeLabel, isMe: isMe),
            ],
          ),
        ],
      );

      return _BubbleContentLayout(
        children: [
          if (replyWidget != null)
            _BubbleSlot(kind: _BubbleSlotKind.reply, child: replyWidget),
          if (attachmentBlock != null)
            _BubbleSlot(
              kind: _BubbleSlotKind.attachment,
              child: attachmentBlock,
            ),
          _BubbleSlot(kind: _BubbleSlotKind.text, child: textWithClipBlock),
        ],
      );
    }

    return _BubbleContentLayout(
      children: [
        if (replyWidget != null)
          _BubbleSlot(kind: _BubbleSlotKind.reply, child: replyWidget),
        if (attachmentBlock != null)
          _BubbleSlot(
            kind: _BubbleSlotKind.attachment,
            child: attachmentBlock,
          ),
        _BubbleSlot(kind: _BubbleSlotKind.text, child: rich),
        if (timeLabel.isNotEmpty)
          _BubbleSlot(
            kind: _BubbleSlotKind.time,
            child: BubbleTimeLabel(timeText: timeLabel, isMe: isMe),
          ),
      ],
    );
  }
}

BoxDecoration _bubbleDecoration({
  required bool isMe,
  required MeetifyyColors colors,
}) {
  final incomingBg =
      colors.isDark ? const Color(0xFF33343A) : const Color(0xFFE8E8EE);
  final incomingBorder = colors.isDark
      ? const Color.fromRGBO(255, 255, 255, 0.08)
      : const Color.fromRGBO(0, 0, 0, 0.07);

  return BoxDecoration(
    borderRadius: BorderRadius.circular(22),
    color: isMe ? null : incomingBg,
    border: isMe ? null : Border.all(color: incomingBorder),
    gradient: isMe
        ? const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2563EB), Color(0xFF4F46E5)],
          )
        : null,
  );
}

class _BubbleChrome extends StatelessWidget {
  const _BubbleChrome({
    required this.isMe,
    required this.colors,
    required this.maxWidth,
    required this.padding,
    required this.child,
  });

  final bool isMe;
  final MeetifyyColors colors;
  final double maxWidth;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Container(
        padding: padding,
        decoration: _bubbleDecoration(isMe: isMe, colors: colors),
        child: child,
      ),
    );
  }
}

class _UnsentBubble extends StatelessWidget {
  const _UnsentBubble({
    required this.isMe,
    required this.colors,
    required this.maxWidth,
    required this.timeLabel,
  });

  final bool isMe;
  final MeetifyyColors colors;
  final double maxWidth;
  final String timeLabel;

  @override
  Widget build(BuildContext context) {
    final textColor =
        (isMe ? const Color(0xFFFFFFFF) : colors.textMain).withValues(alpha: 0.70);

    return _BubbleChrome(
      isMe: isMe,
      colors: colors,
      maxWidth: maxWidth,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: _BubbleContentLayout(
        children: [
          _BubbleSlot(
            kind: _BubbleSlotKind.text,
            child: Text(
              'This message was unsent',
              textWidthBasis: TextWidthBasis.longestLine,
              textHeightBehavior: const TextHeightBehavior(
                applyHeightToFirstAscent: false,
                applyHeightToLastDescent: false,
              ),
              style: MeetifyyFonts.interStyle(
                size: 14.5,
                height: 1.38,
                style: FontStyle.italic,
                color: textColor,
              ),
            ),
          ),
          if (timeLabel.isNotEmpty)
            _BubbleSlot(
              kind: _BubbleSlotKind.time,
              child: BubbleTimeLabel(
                timeText: timeLabel,
                isMe: isMe,
                opacity: 0.60,
              ),
            ),
        ],
      ),
    );
  }
}

enum _BubbleSlotKind {
  reply,
  attachment,
  text,
  time,
}

class _BubbleParentData extends ContainerBoxParentData<RenderBox> {
  _BubbleSlotKind kind = _BubbleSlotKind.text;
}

class _BubbleSlot extends ParentDataWidget<_BubbleParentData> {
  const _BubbleSlot({
    required this.kind,
    required super.child,
  });

  final _BubbleSlotKind kind;

  @override
  void applyParentData(RenderObject renderObject) {
    final pd = renderObject.parentData! as _BubbleParentData;
    if (pd.kind != kind) {
      pd.kind = kind;
      renderObject.parent?.markNeedsLayout();
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => _BubbleContentLayout;
}

/// Implements CSS `.msgBubble` + `.msgTextTimeWrap` + `.msgBubbleReplyRef`:
/// - `reply` quote spans 100% of the bubble's content width.
/// - `text` and `time` share a single row (`gap: 10`) when both fit; otherwise
///   `time` wraps directly beneath `text` (`gap: 2`).
/// - `time` is ALWAYS right-aligned (`x = bubbleInnerWidth - time.width`), so
///   short replies inside wide quote bubbles keep their timestamp in the
///   bottom-right corner rather than floating next to the short word.
class _BubbleContentLayout extends MultiChildRenderObjectWidget {
  const _BubbleContentLayout({required super.children});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderBubbleContent();
}

class _RenderBubbleContent extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BubbleParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BubbleParentData> {
  static const double _inlineTimeGap = 10.0;
  static const double _inlineTimeDrop = 2.0;
  static const double _wrappedTimeGap = 2.0;
  static const double _attachBottomGap = 6.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BubbleParentData) {
      child.parentData = _BubbleParentData();
    }
  }

  ({RenderBox? reply, RenderBox? attachment, RenderBox? text, RenderBox? time})
      _findSlots() {
    RenderBox? reply;
    RenderBox? attachment;
    RenderBox? text;
    RenderBox? time;
    var child = firstChild;
    while (child != null) {
      final pd = child.parentData! as _BubbleParentData;
      switch (pd.kind) {
        case _BubbleSlotKind.reply:
          reply = child;
        case _BubbleSlotKind.attachment:
          attachment = child;
        case _BubbleSlotKind.text:
          text = child;
        case _BubbleSlotKind.time:
          time = child;
      }
      child = pd.nextSibling;
    }
    return (reply: reply, attachment: attachment, text: text, time: time);
  }

  RenderParagraph? _findParagraph(RenderBox? box) {
    var current = box;
    while (current != null) {
      if (current is RenderParagraph) return current;
      if (current is RenderProxyBox) {
        current = current.child;
      } else {
        return null;
      }
    }
    return null;
  }

  ({double maxLineW, double lastLineW}) _measureTextLines(RenderBox textBox) {
    final fallbackW = textBox.size.width;
    final paragraph = _findParagraph(textBox);
    if (paragraph == null) {
      return (maxLineW: fallbackW, lastLineW: fallbackW);
    }

    final plain = paragraph.text.toPlainText(includePlaceholders: true);
    if (plain.isEmpty) {
      return (maxLineW: 0.0, lastLineW: 0.0);
    }

    final caret = paragraph.getOffsetForCaret(
      TextPosition(offset: plain.length),
      Rect.zero,
    );
    if (plain.endsWith('\n') && caret.dx <= 0.5) {
      return (maxLineW: fallbackW, lastLineW: 0.0);
    }

    final probeStart = plain.length <= 128 ? 0 : plain.length - 128;
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: probeStart, extentOffset: plain.length),
    );
    if (boxes.isEmpty) {
      return (
        maxLineW: fallbackW,
        lastLineW: caret.dx.clamp(0.0, fallbackW),
      );
    }

    final lastBox = boxes.last;
    if (plain.endsWith('\n') && caret.dy >= lastBox.bottom - 1.0) {
      return (maxLineW: fallbackW, lastLineW: 0.0);
    }

    final lastMidY = (lastBox.top + lastBox.bottom) * 0.5;
    var lastLineRight = 0.0;
    for (final b in boxes) {
      if (b.top <= lastMidY && b.bottom >= lastMidY && b.right > lastLineRight) {
        lastLineRight = b.right;
      }
    }

    final lastLineEnd = math.max(lastLineRight, caret.dx).clamp(0.0, fallbackW);
    return (maxLineW: fallbackW, lastLineW: lastLineEnd);
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0.0;

  @override
  double computeMaxIntrinsicWidth(double height) {
    final slots = _findSlots();
    final replyW = slots.reply?.getMaxIntrinsicWidth(height) ?? 0.0;
    final attachW = slots.attachment?.getMaxIntrinsicWidth(height) ?? 0.0;
    final textW = slots.text?.getMaxIntrinsicWidth(height) ?? 0.0;
    final timeW = slots.time?.getMaxIntrinsicWidth(height) ?? 0.0;
    final textAndTime = (textW > 0 && timeW > 0)
        ? textW + _inlineTimeGap + timeW
        : math.max(textW, timeW);
    return math.max(math.max(replyW, attachW), textAndTime);
  }

  @override
  double computeMinIntrinsicHeight(double width) => _computeDryHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _computeDryHeight(width);

  double _computeDryHeight(double width) {
    final maxW = width.isFinite ? width : 326.0;
    final slots = _findSlots();
    var h = 0.0;
    if (slots.reply != null) {
      h += slots.reply!.getMaxIntrinsicHeight(maxW);
    }
    if (slots.attachment != null) {
      h += slots.attachment!.getMaxIntrinsicHeight(maxW);
      if (slots.text != null || slots.time != null) h += _attachBottomGap;
    }
    final textH = slots.text?.getMaxIntrinsicHeight(maxW) ?? 0.0;
    final timeH = slots.time?.getMaxIntrinsicHeight(maxW) ?? 0.0;
    if (slots.text != null && slots.time != null) {
      final textW = slots.text!.getMaxIntrinsicWidth(double.infinity);
      final timeW = slots.time!.getMaxIntrinsicWidth(double.infinity);
      if (textW + _inlineTimeGap + timeW <= maxW) {
        h += math.max(textH + _inlineTimeDrop, timeH);
      } else {
        h += textH + _wrappedTimeGap + timeH;
      }
    } else {
      h += textH + timeH;
    }
    return h;
  }

  @override
  void performLayout() {
    final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 326.0;
    final loose = BoxConstraints(maxWidth: maxW);
    final slots = _findSlots();

    if (slots.reply != null) slots.reply!.layout(loose, parentUsesSize: true);
    if (slots.attachment != null) {
      slots.attachment!.layout(loose, parentUsesSize: true);
    }
    if (slots.text != null) slots.text!.layout(loose, parentUsesSize: true);
    if (slots.time != null) slots.time!.layout(loose, parentUsesSize: true);

    final replyW = slots.reply?.size.width ?? 0.0;
    final attachW = slots.attachment?.size.width ?? 0.0;
    final textMetrics = slots.text != null
        ? _measureTextLines(slots.text!)
        : (maxLineW: 0.0, lastLineW: 0.0);
    final textW = textMetrics.maxLineW;
    final lastLineW = textMetrics.lastLineW;
    final timeW = slots.time?.size.width ?? 0.0;

    final hasText = slots.text != null;
    final hasTime = slots.time != null;
    final sameRow =
        hasText && hasTime && (lastLineW + _inlineTimeGap + timeW <= maxW);

    final textRowNaturalW = hasText && hasTime
        ? (sameRow
            ? math.max(textW, lastLineW + _inlineTimeGap + timeW)
            : math.max(textW, timeW))
        : (hasText ? textW : timeW);

    final bubbleInnerW = math
        .max(math.max(replyW, attachW), textRowNaturalW)
        .clamp(constraints.minWidth, maxW);

    // Stretch the reply quote across 100% of the bubble's content width.
    if (slots.reply != null && (replyW - bubbleInnerW).abs() > 0.5) {
      slots.reply!.layout(
        BoxConstraints(minWidth: bubbleInnerW, maxWidth: bubbleInnerW),
        parentUsesSize: true,
      );
    }

    // Stretch expanded/clipped block (without separate time slot) to fill bubble.
    if (slots.text != null && !hasTime && (textW - bubbleInnerW).abs() > 0.5) {
      slots.text!.layout(
        BoxConstraints(minWidth: bubbleInnerW, maxWidth: bubbleInnerW),
        parentUsesSize: true,
      );
    }

    var y = 0.0;
    if (slots.reply != null) {
      (slots.reply!.parentData! as _BubbleParentData).offset = Offset(0, y);
      y += slots.reply!.size.height;
    }
    if (slots.attachment != null) {
      (slots.attachment!.parentData! as _BubbleParentData).offset = Offset(0, y);
      y += slots.attachment!.size.height;
      if (hasText || hasTime) {
        y += _attachBottomGap;
      }
    }

    if (hasText && hasTime) {
      final textSize = slots.text!.size;
      final timeSize = slots.time!.size;
      if (sameRow) {
        final rowH = math.max(textSize.height + _inlineTimeDrop, timeSize.height);
        (slots.text!.parentData! as _BubbleParentData).offset = Offset(0, y);
        (slots.time!.parentData! as _BubbleParentData).offset = Offset(
          bubbleInnerW - timeSize.width,
          y + math.max(0.0, textSize.height - timeSize.height + _inlineTimeDrop),
        );
        y += rowH;
      } else {
        (slots.text!.parentData! as _BubbleParentData).offset = Offset(0, y);
        y += textSize.height + _wrappedTimeGap;
        (slots.time!.parentData! as _BubbleParentData).offset = Offset(
          bubbleInnerW - timeSize.width,
          y,
        );
        y += timeSize.height;
      }
    } else if (hasText) {
      (slots.text!.parentData! as _BubbleParentData).offset = Offset(0, y);
      y += slots.text!.size.height;
    } else if (hasTime) {
      final timeSize = slots.time!.size;
      (slots.time!.parentData! as _BubbleParentData).offset =
          Offset(bubbleInnerW - timeSize.width, y);
      y += timeSize.height;
    }

    size = constraints.constrain(Size(bubbleInnerW, y));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}

class _BubbleMediaContent extends ConsumerStatefulWidget {
  const _BubbleMediaContent({
    required this.message,
    required this.isMe,
    required this.isInline,
    this.onOpenMedia,
    this.onRetry,
    this.onCancelUpload,
  });

  final ChatMessage message;
  final bool isMe;
  final bool isInline;
  final VoidCallback? onOpenMedia;
  final VoidCallback? onRetry;
  final VoidCallback? onCancelUpload;

  @override
  ConsumerState<_BubbleMediaContent> createState() =>
      _BubbleMediaContentState();
}

class _BubbleMediaContentState extends ConsumerState<_BubbleMediaContent> {
  int? _resolvedWidth;
  int? _resolvedHeight;
  double? _resolvedDuration;

  @override
  void didUpdateWidget(_BubbleMediaContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.message.mediaUrl != widget.message.mediaUrl) {
      _resolvedWidth = null;
      _resolvedHeight = null;
      _resolvedDuration = null;
    }
  }

  ({double width, double height}) _computeBoxSize(double paneWidth) {
    final msg = widget.message;
    final w = msg.width ?? _resolvedWidth;
    final h = msg.height ?? _resolvedHeight;
    final rawAspect = (w != null && h != null && w > 0 && h > 0)
        ? (w / h)
        : (msg.isVideo ? 16.0 / 9.0 : 1.0);
    final aspect = rawAspect.clamp(0.42, 2.4);

    final maxCap = widget.isInline ? 210.0 : 230.0;
    final maxW = math.max(100.0, math.min(paneWidth * 0.65, maxCap));
    const maxH = 240.0;
    final width = math.max(100.0, math.min(maxW, maxH * aspect));
    final height = (width / aspect).clamp(100.0, maxH);
    return (width: width, height: height);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final msg = widget.message;
    final paneWidth = MediaQuery.sizeOf(context).width;
    final size = _computeBoxSize(paneWidth);
    final radius = widget.isInline ? 12.0 : 16.0;
    final borderColor = widget.isInline
        ? (widget.isMe
            ? const Color(0x33FFFFFF)
            : (colors.isDark
                ? const Color(0x24FFFFFF)
                : const Color(0x14000000)))
        : (colors.isDark
            ? const Color(0x1FFFFFFF)
            : const Color(0x14000000));

    final mediaRef = msg.mediaUrl ?? msg.localMediaPath;
    final safePoster =
        sanitizeVideoPosterUrl(msg.thumbnailUrl, msg.mediaUrl) ??
            msg.localPosterPath;
    final effectiveDuration =
        (msg.duration != null && msg.duration! > 0)
            ? msg.duration!
            : (_resolvedDuration ?? 0.0);

    Widget inner;
    if (msg.isVideo) {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: const Color(0xFF16181C),
            child: ChatVideoPosterImage(
              mediaUrl: mediaRef,
              thumbnailUrl: safePoster,
              localPosterPath: msg.localPosterPath,
              onMetadataResolved: (msg.width == null ||
                      msg.height == null ||
                      msg.duration == null ||
                      msg.duration! <= 0)
                  ? (meta) {
                      if (!mounted) return;
                      final needDims =
                          (msg.width == null || msg.height == null) &&
                              meta.width > 0 &&
                              meta.height > 0;
                      final needDur =
                          (msg.duration == null || msg.duration! <= 0) &&
                              meta.durationSeconds > 0;
                      if (needDims || needDur) {
                        setState(() {
                          if (needDims) {
                            _resolvedWidth = meta.width;
                            _resolvedHeight = meta.height;
                          }
                          if (needDur) {
                            _resolvedDuration = meta.durationSeconds;
                          }
                        });
                      }
                    }
                  : null,
            ),
          ),
          if (!msg.isUploading && !msg.isUploadFailed)
            Center(
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xA6000000),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0x59FFFFFF),
                    width: 1.5,
                  ),
                ),
                child: const Center(
                  child: Padding(
                    padding: EdgeInsets.only(left: 1.5),
                    child: MeetifyyIcon(
                      MeetifyyIcons.play,
                      size: 24,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          if (effectiveDuration > 0 && !msg.isUploading && !msg.isUploadFailed)
            Positioned(
              right: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xA6000000),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  formatMediaDurationSec(effectiveDuration),
                  style: MeetifyyFonts.interStyle(
                    size: 11.2,
                    weight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
        ],
      );
    } else {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          SignedChatImage(
            primaryRef: safePoster ?? msg.localMediaPath,
            fallbackRef: msg.mediaUrl ?? msg.localMediaPath,
            variant: msg.isGif ? 'chat-gif' : 'chat-image',
            onDimensionsResolved: (msg.width == null || msg.height == null)
                ? (dims) {
                    if (!mounted) return;
                    if (dims.width > 0 && dims.height > 0) {
                      setState(() {
                        _resolvedWidth = dims.width;
                        _resolvedHeight = dims.height;
                      });
                    }
                  }
                : null,
          ),
          if (msg.isGif)
            Positioned(
              left: 8,
              bottom: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color.fromRGBO(0, 0, 0, 0.65),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'GIF',
                  style: MeetifyyFonts.interStyle(
                    size: 10.5,
                    weight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    if (msg.isUploading || msg.isUploadFailed) {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          inner,
          _MediaUploadOverlay(
            isUploading: msg.isUploading,
            progress: msg.uploadProgress,
            onRetry: widget.onRetry,
            onCancel: widget.onCancelUpload,
          ),
        ],
      );
    } else if (widget.onOpenMedia != null) {
      inner = Pressable(
        onTap: widget.onOpenMedia,
        pressedScale: 0.99,
        semanticLabel: msg.isVideo ? 'Open video' : 'Open image',
        child: inner,
      );
    }

    return Container(
      width: size.width,
      height: size.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
      ),
      child: inner,
    );
  }
}

class _MediaUploadOverlay extends StatelessWidget {
  const _MediaUploadOverlay({
    required this.isUploading,
    required this.progress,
    this.onRetry,
    this.onCancel,
  });

  final bool isUploading;
  final double progress;
  final VoidCallback? onRetry;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final pct = (progress * 100).round().clamp(1, 99);

    return ColoredBox(
      color: const Color(0x6B000000),
      child: Center(
        child: isUploading
            ? SizedBox(
                width: 46,
                height: 46,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _UploadRingPainter(
                        progress: progress.clamp(0.05, 1.0),
                      ),
                    ),
                    Center(
                      child: Text(
                        '$pct%',
                        style: MeetifyyFonts.interStyle(
                          size: 11,
                          weight: FontWeight.w700,
                          color: const Color(0xFFFFFFFF),
                        ).copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Upload failed',
                    style: MeetifyyFonts.interStyle(
                      size: 12,
                      weight: FontWeight.w600,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Pressable(
                        onTap: onRetry,
                        semanticLabel: 'Retry upload',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primary,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Retry',
                            style: MeetifyyFonts.interStyle(
                              size: 11.5,
                              weight: FontWeight.w600,
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                      if (onCancel != null) ...[
                        const SizedBox(width: 6),
                        Pressable(
                          onTap: onCancel,
                          semanticLabel: 'Cancel failed upload',
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x2EFFFFFF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0x47FFFFFF),
                              ),
                            ),
                            child: Text(
                              'Cancel',
                              style: MeetifyyFonts.interStyle(
                                size: 11.5,
                                weight: FontWeight.w600,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _UploadRingPainter extends CustomPainter {
  const _UploadRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.5;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - stroke) / 2;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0x38FFFFFF);
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFFFFFFF);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      progress.clamp(0.0, 1.0) * math.pi * 2,
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_UploadRingPainter old) => old.progress != progress;
}

class _MessageStatusLine extends StatelessWidget {
  const _MessageStatusLine({
    required this.message,
    this.onRetry,
  });

  final ChatMessage message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    if (message.isFailed) {
      final reason = sendFailureReasonFromKey(message.failReason);
      // A failed upload has its own retry, on the media.
      final retry = reason.retryable && !message.isUploadFailed ? onRetry : null;
      return Pressable(
        onTap: () async {
          final confirmed = await showConfirmSheet(
            context: context,
            centered: true,
            title: 'Not sent',
            description: reason.explanation,
            cancelText: retry == null ? null : 'Cancel',
            confirmText: retry == null ? 'OK' : 'Try again',
          );
          if (confirmed) retry?.call();
        },
        semanticLabel: 'Not sent. Why?',
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MeetifyyIcon(
              MeetifyyIcons.alertCircle,
              size: 13,
              color: colors.danger,
            ),
            const SizedBox(width: 4),
            Text(
              'Not sent',
              style: MeetifyyFonts.interStyle(
                size: 11,
                weight: FontWeight.w600,
                color: colors.danger,
              ),
            ),
          ],
        ),
      );
    }

    final statusKey = (message.isSending || message.queued)
        ? 'sending'
        : message.status.toLowerCase();
    final label = switch (statusKey) {
      'sending' => 'Sending…',
      'read' || 'seen' => 'Seen',
      _ => 'Sent',
    };

    return Text(
      label,
      style: MeetifyyFonts.interStyle(
        size: 11,
        weight: FontWeight.w500,
        color: colors.textMuted,
      ),
    );
  }
}

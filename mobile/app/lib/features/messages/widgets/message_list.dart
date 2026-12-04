import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../domain/group_membership.dart';
import '../domain/message_runs.dart';
import 'message_bubble.dart';

/// Spike S4: Virtualized bottom-anchored reversed message timeline.
///
/// Renders chronological [messages] anchored at the bottom (`reverse: true`) so
/// opening at newest messages is `O(1)` and prepending older history pages via
/// [onLoadOlder] preserves the visual scroll position without viewport jumps.
/// Supports multi-hop `GlobalObjectKey` jump-to-message from quoted replies and
/// a floating scroll-to-bottom button when scrolled upward.
class MessageList extends StatefulWidget {
  const MessageList({
    super.key,
    required this.messages,
    required this.viewerId,
    required this.isGroup,
    required this.hasMoreOlder,
    required this.loading,
    required this.loadingOlder,
    required this.highlightedMessageId,
    this.highlightPulseEpoch = 0,
    required this.bottomClearance,
    required this.topClearance,
    this.swipeEnabled = true,
    this.online = true,
    this.typingFirstName,
    this.typingCount = 0,
    this.joinActivity = const <JoinRequestActivityItem>[],
    this.onReviewJoinRequests,
    this.matchingMessageIds = const <String>{},
    required this.onLoadOlder,
    required this.onNearBottomChanged,
    required this.onReply,
    required this.onUnsend,
    required this.onDeleteForMe,
    required this.onRetry,
    this.onCancelUpload,
    required this.onJumpToMessage,
    required this.onOpenMedia,
    this.onTapSender,
  });

  final List<ChatMessage> messages;
  final String? viewerId;
  final bool isGroup;
  final bool hasMoreOlder;
  final bool loading;
  final bool loadingOlder;
  final String? highlightedMessageId;
  final int highlightPulseEpoch;
  final double bottomClearance;
  final double topClearance;
  final bool swipeEnabled;
  final bool online;
  final String? typingFirstName;
  final int typingCount;
  final List<JoinRequestActivityItem> joinActivity;
  final VoidCallback? onReviewJoinRequests;
  final Set<String> matchingMessageIds;
  final Future<bool> Function() onLoadOlder;
  final ValueChanged<bool> onNearBottomChanged;
  final ValueChanged<ChatMessage> onReply;
  final ValueChanged<ChatMessage> onUnsend;
  final ValueChanged<ChatMessage> onDeleteForMe;
  final ValueChanged<String> onRetry;
  final ValueChanged<ChatMessage>? onCancelUpload;
  final ValueChanged<String> onJumpToMessage;
  final ValueChanged<ChatMessage> onOpenMedia;
  final ValueChanged<ChatMessage>? onTapSender;

  @override
  State<MessageList> createState() => MessageListState();
}

class _TimelineEntry {
  const _TimelineEntry.message({
    required this.message,
    required this.meta,
    required this.keyId,
  })  : joinItem = null,
        isMessage = true;

  const _TimelineEntry.joinActivity({
    required this.joinItem,
    required this.keyId,
  })  : message = null,
        meta = null,
        isMessage = false;

  final bool isMessage;
  final ChatMessage? message;
  final MessageDisplayMeta? meta;
  final JoinRequestActivityItem? joinItem;
  final String keyId;
}

class MessageListState extends State<MessageList> {
  final ScrollController _scroll = ScrollController();
  final Map<String, GlobalKey> _itemKeys = <String, GlobalKey>{};
  final Map<Key, int> _indexByGlobalKey = <Key, int>{};

  GlobalKey _keyForItem(String id) =>
      _itemKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'chat-msg-$id'));

  List<MessageDisplayMeta> _meta = const <MessageDisplayMeta>[];
  List<_TimelineEntry>? _mergedEntries;

  bool _isNearBottom = true;
  final ValueNotifier<bool> _showScrollDown = ValueNotifier<bool>(false);
  final ValueNotifier<int> _unreadWhileScrolledUp = ValueNotifier<int>(0);
  bool _olderTriggered = false;

  static int _effectiveMessageMs(ChatMessage m) {
    if (m.timestamp > 0) return m.timestamp;
    return DateTime.tryParse(m.createdAt)?.millisecondsSinceEpoch ?? 0;
  }

  static String _keyIdForMessage(ChatMessage msg, int idx) =>
      msg.id.isNotEmpty ? msg.id : (msg.clientId ?? 'idx_$idx');

  void _rebuildTimeline() {
    _meta = computeMessageDisplayMeta(
      widget.messages,
      viewerId: widget.viewerId,
      isGroup: widget.isGroup,
    );

    final activeKeyIds = <String>{};
    _indexByGlobalKey.clear();

    if (widget.joinActivity.isEmpty) {
      _mergedEntries = null;
      final count = widget.messages.length;
      for (var idx = 0; idx < count; idx++) {
        final keyId = _keyIdForMessage(widget.messages[idx], idx);
        activeKeyIds.add(keyId);
        _indexByGlobalKey[_keyForItem(keyId)] = count - 1 - idx;
      }
    } else {
      final raw = <({int sortMs, int order, _TimelineEntry entry})>[];
      for (var idx = 0; idx < widget.messages.length; idx++) {
        final msg = widget.messages[idx];
        final keyId = _keyIdForMessage(msg, idx);
        raw.add((
          sortMs: _effectiveMessageMs(msg),
          order: idx,
          entry: _TimelineEntry.message(
            message: msg,
            meta: _meta[idx],
            keyId: keyId,
          ),
        ));
      }
      for (var j = 0; j < widget.joinActivity.length; j++) {
        final item = widget.joinActivity[j];
        final parsed = DateTime.tryParse(item.createdAt)?.millisecondsSinceEpoch;
        final keyId = 'join_${item.id.isNotEmpty ? item.id : j}';
        raw.add((
          sortMs: parsed ?? 0x7FFFFFFFFFFFFFFF,
          order: widget.messages.length + j,
          entry: _TimelineEntry.joinActivity(joinItem: item, keyId: keyId),
        ));
      }
      raw.sort((a, b) {
        final cmp = a.sortMs.compareTo(b.sortMs);
        return cmp != 0 ? cmp : a.order.compareTo(b.order);
      });
      final entries = [for (final r in raw) r.entry];
      _mergedEntries = entries;
      final count = entries.length;
      for (var idx = 0; idx < count; idx++) {
        final keyId = entries[idx].keyId;
        activeKeyIds.add(keyId);
        _indexByGlobalKey[_keyForItem(keyId)] = count - 1 - idx;
      }
    }

    _itemKeys.removeWhere((id, _) => !activeKeyIds.contains(id));
  }

  @override
  void initState() {
    super.initState();
    _rebuildTimeline();
    _scroll.addListener(_handleScroll);
  }

  @override
  void didUpdateWidget(MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final messagesChanged = !identical(oldWidget.messages, widget.messages);
    final joinChanged = !identical(oldWidget.joinActivity, widget.joinActivity);
    if (messagesChanged ||
        joinChanged ||
        oldWidget.viewerId != widget.viewerId ||
        oldWidget.isGroup != widget.isGroup) {
      if (messagesChanged &&
          !_isNearBottom &&
          _scroll.hasClients &&
          _scroll.position.pixels > 240 &&
          widget.messages.length > oldWidget.messages.length) {
        final oldKeys = <String>{
          for (var i = 0; i < oldWidget.messages.length; i++)
            _keyIdForMessage(oldWidget.messages[i], i),
        };
        var incomingAdded = 0;
        for (var i = oldWidget.messages.length - 1;
            i < widget.messages.length;
            i++) {
          if (i < 0) continue;
          final msg = widget.messages[i];
          if (!oldKeys.contains(_keyIdForMessage(msg, i)) &&
              !msg.isSystem &&
              !msg.isMe(widget.viewerId)) {
            incomingAdded++;
          }
        }
        if (incomingAdded > 0) {
          _unreadWhileScrolledUp.value += incomingAdded;
        }
      }
      _rebuildTimeline();
      _olderTriggered = false;
    }
    if (!widget.loadingOlder && oldWidget.loadingOlder) {
      _olderTriggered = false;
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_handleScroll)
      ..dispose();
    _showScrollDown.dispose();
    _unreadWhileScrolledUp.dispose();
    _itemKeys.clear();
    _indexByGlobalKey.clear();
    super.dispose();
  }

  void _handleScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final nearBottom = pos.pixels <= 140;
    if (nearBottom != _isNearBottom) {
      _isNearBottom = nearBottom;
      widget.onNearBottomChanged(nearBottom);
    }
    if (nearBottom && _unreadWhileScrolledUp.value != 0) {
      _unreadWhileScrolledUp.value = 0;
    }

    final showDown = pos.pixels > 240;
    if (showDown != _showScrollDown.value) {
      _showScrollDown.value = showDown;
    }

    if (widget.online &&
        widget.hasMoreOlder &&
        !widget.loadingOlder &&
        !_olderTriggered &&
        pos.maxScrollExtent > 0 &&
        pos.pixels >= pos.maxScrollExtent - 320) {
      _olderTriggered = true;
      unawaited(widget.onLoadOlder());
    }
  }

  bool _isContextVisibleInViewport(BuildContext itemCtx) {
    if (!mounted || !itemCtx.mounted) return false;
    final listObj = context.findRenderObject();
    final itemObj = itemCtx.findRenderObject();
    if (listObj is! RenderBox ||
        itemObj is! RenderBox ||
        !listObj.hasSize ||
        !itemObj.hasSize) {
      return false;
    }
    final topLeft = itemObj.localToGlobal(Offset.zero, ancestor: listObj);
    final itemTop = topLeft.dy;
    final itemBottom = itemTop + itemObj.size.height;
    final visibleTop = widget.topClearance + 4.0;
    final visibleBottom = listObj.size.height - widget.bottomClearance - 4.0;
    if (visibleBottom <= visibleTop) return true;
    // Already fully inside the visible chat area, or taller than the area and covering it.
    return (itemTop >= visibleTop && itemBottom <= visibleBottom) ||
        (itemTop <= visibleTop && itemBottom >= visibleBottom);
  }

  /// Scrolls smoothly to [messageId] when it is outside the visible viewport.
  /// If the target message is already visible on screen, does not move the
  /// scroll offset so the thread never flickers or jolts.
  Future<void> scrollToMessage(String messageId) async {
    if (messageId.isEmpty || !mounted) return;
    final key = _itemKeys[messageId];
    final directCtx = key?.currentContext;
    if (directCtx != null && directCtx.mounted) {
      if (_isContextVisibleInViewport(directCtx)) {
        return;
      }
      await Scrollable.ensureVisible(
        directCtx,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        alignment: 0.45,
      );
      return;
    }

    if (!_scroll.hasClients) return;
    final merged = _mergedEntries;
    final count = merged?.length ?? widget.messages.length;
    final idx = merged != null
        ? merged.indexWhere((e) => e.isMessage && e.message!.id == messageId)
        : widget.messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;

    final revIdx = count - 1 - idx;
    var ratio = count <= 1 ? 0.0 : revIdx / (count - 1);

    for (var hop = 0; hop < 3; hop++) {
      if (!mounted || !_scroll.hasClients) return;
      final maxExt = _scroll.position.maxScrollExtent;
      final targetOffset = (ratio * maxExt).clamp(0.0, maxExt);
      _scroll.jumpTo(targetOffset);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final ctx = _itemKeys[messageId]?.currentContext;
      if (ctx != null && ctx.mounted) {
        if (!_isContextVisibleInViewport(ctx)) {
          await Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: 0.45,
          );
        }
        return;
      }
      // Step slightly further toward the end on fallback if variable heights shifted estimate.
      ratio = math.min(1.0, ratio + (revIdx > count / 2 ? 0.08 : -0.08));
    }
  }

  void scrollToBottom() {
    if (_unreadWhileScrolledUp.value != 0) {
      _unreadWhileScrolledUp.value = 0;
    }
    if (!_scroll.hasClients) return;
    unawaited(
      _scroll.animateTo(
        0.0,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    if (widget.loading && widget.messages.isEmpty) {
      return _MessageListSkeleton(
        topClearance: widget.topClearance,
        bottomClearance: widget.bottomClearance,
      );
    }

    if (widget.messages.isEmpty && widget.joinActivity.isEmpty) {
      return Padding(
        padding: EdgeInsets.fromLTRB(
          24,
          widget.topClearance,
          24,
          widget.bottomClearance,
        ),
        child: Center(
          child: Text(
            widget.online
                ? 'No messages yet. Say hello!'
                : 'You’re offline. Connect to the internet to load messages.',
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 14,
              color: colors.textMuted,
            ),
          ),
        ),
      );
    }

    final merged = _mergedEntries;
    final count = merged?.length ?? widget.messages.length;

    return Stack(
      children: [
        CustomScrollView(
          controller: _scroll,
          reverse: true,
          scrollCacheExtent: const ScrollCacheExtent.pixels(600),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(height: widget.bottomClearance + 10),
            ),
            if (widget.typingCount > 0)
              SliverToBoxAdapter(
                child: _InTimelineTypingRow(
                  firstName: widget.typingFirstName,
                  count: widget.typingCount,
                ),
              ),
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, reversedIndex) {
                  final idx = count - 1 - reversedIndex;
                  if (merged != null) {
                    final entry = merged[idx];
                    if (!entry.isMessage) {
                      return KeyedSubtree(
                        key: _keyForItem(entry.keyId),
                        child: _AdminJoinRequestLine(
                          item: entry.joinItem!,
                          onReview: widget.onReviewJoinRequests,
                        ),
                      );
                    }
                    final msg = entry.message!;
                    final meta = entry.meta!;
                    return _buildMessageRow(
                      keyId: entry.keyId,
                      msg: msg,
                      meta: meta,
                    );
                  }
                  final msg = widget.messages[idx];
                  final meta = _meta[idx];
                  return _buildMessageRow(
                    keyId: _keyIdForMessage(msg, idx),
                    msg: msg,
                    meta: meta,
                  );
                },
                childCount: count,
                addAutomaticKeepAlives: false,
                findChildIndexCallback: (Key key) => _indexByGlobalKey[key],
              ),
            ),
            if (widget.loadingOlder)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: Center(child: MeetifyySpinner(size: 20)),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: widget.topClearance + 12),
            ),
          ],
        ),
        Positioned(
          right: 14,
          bottom: widget.bottomClearance + 12,
          child: ValueListenableBuilder<bool>(
            valueListenable: _showScrollDown,
            builder: (context, showDown, _) {
              if (!showDown) return const SizedBox.shrink();
              return ValueListenableBuilder<int>(
                valueListenable: _unreadWhileScrolledUp,
                builder: (context, unreadCount, _) {
                  if (unreadCount <= 0) {
                    return Pressable(
                      onTap: scrollToBottom,
                      semanticLabel: 'Scroll to latest message',
                      pressedScale: 0.92,
                      child: SizedBox.square(
                        dimension: 40,
                        child: GlassSurface(
                          shape: GlassShape.circle,
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.chevronDown,
                              size: 20,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                  return Pressable(
                    onTap: scrollToBottom,
                    semanticLabel: 'Scroll to $unreadCount new messages',
                    pressedScale: 0.94,
                    child: GlassSurface(
                      shape: GlassShape.pill,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primary,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '$unreadCount new',
                                style: MeetifyyFonts.interStyle(
                                  size: 11,
                                  weight: FontWeight.w700,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            MeetifyyIcon(
                              MeetifyyIcons.chevronDown,
                              size: 16,
                              color: colors.textMain,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMessageRow({
    required String keyId,
    required ChatMessage msg,
    required MessageDisplayMeta meta,
  }) {
    final isHighlighted = widget.highlightedMessageId != null &&
        widget.highlightedMessageId == msg.id;
    final isFindMatch = !isHighlighted &&
        msg.id.isNotEmpty &&
        widget.matchingMessageIds.contains(msg.id);

    Widget rowChild = msg.isSystem
        ? _SystemMessagePill(
            text: formatSystemMessageText(msg, widget.viewerId),
          )
        : MessageBubble(
            message: msg,
            isMe: msg.isMe(widget.viewerId),
            isGroup: widget.isGroup,
            showStatusLine: meta.showStatusLine,
            isRunContinuation: meta.isRunContinuation,
            viewerId: widget.viewerId,
            highlighted: isHighlighted,
            highlightEpoch: widget.highlightPulseEpoch,
            swipeEnabled: widget.swipeEnabled,
            precomputedTimeLabel: meta.timeLabel,
            onReply: () => widget.onReply(msg),
            onUnsend: () => widget.onUnsend(msg),
            onDeleteForMe: () => widget.onDeleteForMe(msg),
            onRetry: () => widget.onRetry(
              msg.clientId ?? msg.tempId ?? msg.id,
            ),
            onCancelUpload: widget.onCancelUpload == null
                ? null
                : () => widget.onCancelUpload!(msg),
            onJumpToMessage: widget.onJumpToMessage,
            onOpenMedia: () => widget.onOpenMedia(msg),
            onTapSender: widget.onTapSender == null
                ? null
                : () => widget.onTapSender!(msg),
          );

    if (isFindMatch) {
      rowChild = DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
        ),
        child: rowChild,
      );
    }

    return KeyedSubtree(
      key: _keyForItem(keyId),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (meta.dateLabel != null) _DateSeparatorPill(label: meta.dateLabel!),
          rowChild,
        ],
      ),
    );
  }
}

class _DateSeparatorPill extends StatelessWidget {
  const _DateSeparatorPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(9999),
            border: Border.all(color: colors.borderLight),
          ),
          child: Text(
            label,
            style: MeetifyyFonts.interStyle(
              size: 11.5,
              weight: FontWeight.w600,
              color: colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SystemMessagePill extends StatefulWidget {
  const _SystemMessagePill({required this.text});

  final String text;

  @override
  State<_SystemMessagePill> createState() => _SystemMessagePillState();
}

class _SystemMessagePillState extends State<_SystemMessagePill> {
  static final RegExp _mentionPattern = RegExp(
    r'@\[([^\]]+)\]\([^)]+\)|@([A-Za-z0-9_.]{1,30})',
  );

  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];
  String? _cachedText;
  Color? _cachedMuted;
  Color? _cachedPrimary;
  TextSpan? _cachedSpan;

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TextSpan _buildOrReuseSpan(MeetifyyColors colors) {
    if (_cachedSpan != null &&
        _cachedText == widget.text &&
        _cachedMuted == colors.textMuted &&
        _cachedPrimary == colors.primaryInk) {
      return _cachedSpan!;
    }
    _disposeRecognizers();

    final baseStyle = MeetifyyFonts.interStyle(
      size: 12,
      weight: FontWeight.w500,
      color: colors.textMuted,
    );
    final mentionStyle = MeetifyyFonts.interStyle(
      size: 12,
      weight: FontWeight.w600,
      color: colors.primaryInk,
    );

    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _mentionPattern.allMatches(widget.text)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(
            text: widget.text.substring(cursor, match.start),
            style: baseStyle,
          ),
        );
      }
      final bracketName = match.group(1);
      final handle = match.group(2);
      final raw = match.group(0)!;
      final label = bracketName != null ? '@$bracketName' : raw;
      final navHandle = handle ?? bracketName ?? '';
      if (navHandle.isEmpty || navHandle.toLowerCase() == 'you') {
        spans.add(
          TextSpan(
            text: label,
            style: baseStyle.copyWith(fontWeight: FontWeight.w600),
          ),
        );
      } else {
        final rec = TapGestureRecognizer()
          ..onTap = () {
            unawaited(
              context.openPage<void>(
                Routes.userProfile(navHandle),
                effect: PageEffect.centre,
              ),
            );
          };
        _recognizers.add(rec);
        spans.add(
          TextSpan(
            text: label,
            style: mentionStyle,
            recognizer: rec,
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor), style: baseStyle));
    }

    _cachedText = widget.text;
    _cachedMuted = colors.textMuted;
    _cachedPrimary = colors.primaryInk;
    return _cachedSpan = TextSpan(style: baseStyle, children: spans);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final span = _buildOrReuseSpan(colors);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(9999),
          ),
          child: Text.rich(
            span,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

class _AdminJoinRequestLine extends StatelessWidget {
  const _AdminJoinRequestLine({
    required this.item,
    this.onReview,
  });

  final JoinRequestActivityItem item;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final username = item.user.username.trim();
    final actor =
        username.isNotEmpty ? '@$username' : item.user.shownName;
    final statusUpper = item.status.toUpperCase();
    final decidedLabel = switch (statusUpper) {
      'APPROVED' => 'Approved',
      'REJECTED' => 'Declined',
      _ => null,
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 2,
            children: [
              Pressable(
                onTap: username.isEmpty
                    ? null
                    : () => unawaited(
                          context.openPage<void>(
                            Routes.userProfile(username),
                            effect: PageEffect.centre,
                          ),
                        ),
                child: Text(
                  actor,
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w600,
                    color: username.isNotEmpty
                        ? colors.primaryInk
                        : colors.textMuted,
                  ),
                ),
              ),
              Text(
                'has requested to join the group',
                style: MeetifyyFonts.interStyle(
                  size: 12,
                  weight: FontWeight.w500,
                  color: colors.textMuted,
                ),
              ),
              if (decidedLabel != null)
                Text(
                  '· $decidedLabel',
                  style: MeetifyyFonts.interStyle(
                    size: 12,
                    weight: FontWeight.w600,
                    color: statusUpper == 'APPROVED'
                        ? const Color(0xFF16A34A)
                        : colors.textMuted,
                  ),
                )
              else if (onReview != null)
                Pressable(
                  onTap: onReview,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primarySoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      'Review',
                      style: MeetifyyFonts.interStyle(
                        size: 11.5,
                        weight: FontWeight.w700,
                        color: colors.primaryInk,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            'Only admins can see this',
            style: MeetifyyFonts.interStyle(
              size: 10.5,
              color: colors.textLight,
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageListSkeleton extends StatelessWidget {
  const _MessageListSkeleton({
    required this.topClearance,
    required this.bottomClearance,
  });

  final double topClearance;
  final double bottomClearance;

  static const _rows = <({bool isMe, double width})>[
    (isMe: false, width: 170),
    (isMe: false, width: 220),
    (isMe: true, width: 190),
    (isMe: false, width: 145),
    (isMe: true, width: 230),
    (isMe: true, width: 130),
    (isMe: false, width: 205),
    (isMe: true, width: 165),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        14,
        topClearance + 16,
        14,
        bottomClearance + 16,
      ),
      // Rows that do not fit above an open keyboard run off the top.
      child: SingleChildScrollView(
        reverse: true,
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < _rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Align(
                alignment:
                    _rows[i].isMe ? Alignment.centerRight : Alignment.centerLeft,
                child: Skeleton(
                  width: _rows[i].width,
                  height: i.isEven ? 38 : 48,
                  radius: 20,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InTimelineTypingRow extends StatefulWidget {
  const _InTimelineTypingRow({
    required this.firstName,
    required this.count,
  });

  final String? firstName;
  final int count;

  @override
  State<_InTimelineTypingRow> createState() => _InTimelineTypingRowState();
}

class _InTimelineTypingRowState extends State<_InTimelineTypingRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ctrl.stop();
      _ctrl.value = 0.5;
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bubbleBg =
        colors.isDark ? const Color(0xFF33343A) : const Color(0xFFE8E8EE);
    final dotColor = colors.textMuted;
    final label = widget.count > 1
        ? '${widget.firstName ?? 'Someone'} and ${widget.count - 1} more'
        : widget.firstName;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: bubbleBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: RepaintBoundary(child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      _TypingDot(
                        phase: (_ctrl.value - (i * 0.18)) % 1.0,
                        color: dotColor,
                      ),
                    ],
                  ],
                );
              },
            )),
          ),
          if (label != null && label.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(
              '$label typing…',
              style: MeetifyyFonts.interStyle(
                size: 11.5,
                color: colors.textMuted,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TypingDot extends StatelessWidget {
  const _TypingDot({required this.phase, required this.color});

  final double phase;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final wave = (math.sin(phase * math.pi * 2) + 1.0) * 0.5;
    final dy = -2.2 * wave;
    final alpha = 0.4 + 0.55 * wave;
    return Transform.translate(
      offset: Offset(0, dy),
      child: Container(
        width: 6.5,
        height: 6.5,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: alpha),
        ),
      ),
    );
  }
}

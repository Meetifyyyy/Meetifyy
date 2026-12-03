import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/audio_playback.dart';
import '../../../core/media/image_upload.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/drafts_store.dart';
import '../../../core/utils/mentions.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/conversations_controller.dart';
import '../application/typing_controller.dart';
import '../application/voice_note_controller.dart';
import 'live_waveform.dart';
import 'reply_preview_content.dart';
import 'voice_message_player.dart';

const int _maxMessageLength = 5000;
const int _messageLengthWarnThreshold = 4500;

class _MentionCandidate {
  const _MentionCandidate.everyone()
      : isEveryone = true,
        username = 'everyone',
        shownName = 'Everyone',
        member = null;

  _MentionCandidate.member(GroupMemberDetail m)
      : isEveryone = false,
        username = m.username,
        shownName = m.shownName,
        member = m;

  final bool isEveryone;
  final String username;
  final String shownName;
  final GroupMemberDetail? member;
}

/// Bottom transparent floating 3-piece chat composer (`ChatInputArea.jsx`):
/// - Left: `46×46` colored glass pill media button (`Photo` / `Video`)
/// - Center: separate floating rounded text box (`r = 23`, backed by [DraftsStore])
/// - Right: `46×46` blue glass pill Mic / Send button
/// Plus properly centered disabled/unavailable notices, floating reply & `@mention`
/// cards, and matching live/paused voice recording & kept-take review UIs.
class ChatInputBar extends ConsumerStatefulWidget {
  const ChatInputBar({
    super.key,
    required this.conversationKey,
    required this.resolvedConversationId,
    required this.isGroup,
    required this.canSend,
    this.disabledReason,
    this.isBlockedByMe = false,
    this.blockedUserId,
    this.blockedUserName,
    this.onAcceptRequest,
    this.onDeleteRequest,
    this.replyingTo,
    this.viewerId,
    this.groupMembers = const <GroupMemberDetail>[],
    required this.onDismissReply,
    required this.onSendText,
    required this.onSendMedia,
    required this.onSendVoice,
  });

  final String conversationKey;
  final String resolvedConversationId;
  final bool isGroup;
  final bool canSend;
  final String? disabledReason;
  final bool isBlockedByMe;
  final String? blockedUserId;
  final String? blockedUserName;

  /// Set for a message request: the composer's place offers these two.
  final VoidCallback? onAcceptRequest;
  final VoidCallback? onDeleteRequest;
  final MessageReplyTo? replyingTo;
  final String? viewerId;
  final List<GroupMemberDetail> groupMembers;
  final VoidCallback onDismissReply;
  final Future<bool> Function(String text, List<PostMention> mentions) onSendText;
  final Future<void> Function({
    required Uint8List bytes,
    required String filename,
    required String contentType,
    required bool isVideo,
    String? localPath,
  }) onSendMedia;
  final Future<void> Function() onSendVoice;

  @override
  ConsumerState<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends ConsumerState<ChatInputBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final Map<String, PostAuthor> _mentionedUsers = <String, PostAuthor>{};

  Timer? _draftSaveTimer;
  List<_MentionCandidate> _mentionSuggestions = const <_MentionCandidate>[];
  String? _mentionQuery;
  int _mentionStart = -1;
  bool _sending = false;
  bool _hasText = false;
  bool _isTextEmpty = true;
  int _textLength = 0;
  String? _draftScopeLoaded;
  DraftsStore? _cachedDraftsStore;
  String? _cachedUserId;
  /// Where a touch outside the composer went down (see the TapRegion).
  Offset? _outsideDown;

  /// When the composer last took focus on purpose (a reply).
  DateTime? _focusRequestedAt;

  double _lastKeyboardInset = 0.0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    unawaited(_restoreDraft());
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _flushDraftNow({String? overrideScope, String? overrideText}) {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    final store = _cachedDraftsStore;
    final userId = _cachedUserId;
    if (store == null || userId == null || userId.isEmpty) return;
    final text = overrideText ?? _controller.text;
    final scope = overrideScope ?? _draftScope;
    final mentions = extractStructuredMentions(text, _mentionedUsers);
    unawaited(
      store.save(
        userId,
        scope,
        text,
        mentions: mentions,
        maxLength: _maxMessageLength,
      ),
    );
  }

  @override
  void didUpdateWidget(ChatInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversationKey != widget.conversationKey ||
        oldWidget.resolvedConversationId != widget.resolvedConversationId) {
      if (oldWidget.conversationKey != widget.conversationKey &&
          (_draftSaveTimer?.isActive ?? false)) {
        _flushDraftNow(overrideScope: 'chat:${oldWidget.conversationKey}');
      }
      unawaited(_restoreDraft());
    }
    if (oldWidget.replyingTo == null && widget.replyingTo != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusRequestedAt = DateTime.now();
        _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    if (_draftSaveTimer?.isActive ?? false) {
      _flushDraftNow();
    } else {
      _draftSaveTimer?.cancel();
    }
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  String get _draftScope => 'chat:${widget.conversationKey}';

  Future<void> _restoreDraft() async {
    final userId = ref.read(sessionControllerProvider).user?.id;
    if (userId == null || userId.isEmpty) return;
    final store = ref.read(draftsStoreProvider);
    _cachedDraftsStore = store;
    _cachedUserId = userId;
    await store.warm();
    if (!mounted) return;
    final scope = _draftScope;
    if (_draftScopeLoaded == scope) return;
    _draftScopeLoaded = scope;
    final saved = store.readSync(userId, scope);
    if (saved != null && !saved.isEmpty && _controller.text.isEmpty) {
      for (final m in saved.mentions) {
        _mentionedUsers[m.username.toLowerCase()] = PostAuthor(
          id: m.userId,
          username: m.username,
          displayName: m.username,
        );
      }
      _controller.value = TextEditingValue(
        text: saved.text,
        selection: TextSelection.collapsed(offset: saved.text.length),
      );
      if (mounted) {
        setState(() {
          _hasText = saved.text.trim().isNotEmpty;
          _isTextEmpty = saved.text.isEmpty;
          _textLength = saved.text.length;
        });
      }
    }
  }

  void _onTextChanged() {
    final text = _controller.text;
    final sel = _controller.selection;
    final nextHasText = text.trim().isNotEmpty;
    final nextIsEmpty = text.isEmpty;
    final nextLen = text.length;

    if (widget.resolvedConversationId.isNotEmpty) {
      if (nextHasText) {
        ref
            .read(typingControllerProvider(widget.resolvedConversationId).notifier)
            .onKeystroke(widget.resolvedConversationId);
      } else {
        ref
            .read(typingControllerProvider(widget.resolvedConversationId).notifier)
            .stopNow(widget.resolvedConversationId);
      }
    }

    _cachedDraftsStore = ref.read(draftsStoreProvider);
    _cachedUserId = ref.read(sessionControllerProvider).user?.id;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 280), () {
      if (!mounted) return;
      final userId = ref.read(sessionControllerProvider).user?.id;
      if (userId == null || userId.isEmpty) return;
      final mentions = extractStructuredMentions(text, _mentionedUsers);
      unawaited(
        ref.read(draftsStoreProvider).save(
              userId,
              _draftScope,
              text,
              mentions: mentions,
              maxLength: _maxMessageLength,
            ),
      );
    });

    if (widget.isGroup && sel.isValid && sel.isCollapsed) {
      final beforeCaret = text.substring(0, sel.baseOffset);
      final match = activeMentionQueryRegex.firstMatch(beforeCaret);
      if (match != null) {
        final query = (match.group(1) ?? '').toLowerCase();
        final fullMatch = match.group(0)!;
        final atPos =
            beforeCaret.length - fullMatch.length + fullMatch.indexOf('@');
        final viewerId = widget.viewerId;
        final hits = <_MentionCandidate>[
          if ('everyone'.contains(query)) const _MentionCandidate.everyone(),
          for (final m in widget.groupMembers)
            if (m.userId != viewerId &&
                (m.username.toLowerCase().contains(query) ||
                    m.shownName.toLowerCase().contains(query)))
              _MentionCandidate.member(m),
        ].take(7).toList(growable: false);
        setState(() {
          _hasText = nextHasText;
          _isTextEmpty = nextIsEmpty;
          _textLength = nextLen;
          _mentionQuery = query;
          _mentionStart = atPos;
          _mentionSuggestions = hits;
        });
        return;
      }
    }

    final shouldRebuildCounter =
        _textLength >= _messageLengthWarnThreshold ||
            nextLen >= _messageLengthWarnThreshold;
    final mentionsCleared =
        _mentionQuery != null || _mentionSuggestions.isNotEmpty;
    final emptinessChanged =
        _hasText != nextHasText || _isTextEmpty != nextIsEmpty;

    _hasText = nextHasText;
    _isTextEmpty = nextIsEmpty;
    _textLength = nextLen;

    if (mentionsCleared) {
      setState(() {
        _mentionQuery = null;
        _mentionStart = -1;
        _mentionSuggestions = const <_MentionCandidate>[];
      });
    } else if (emptinessChanged || shouldRebuildCounter) {
      setState(() {});
    }
  }

  void _insertMention(_MentionCandidate candidate) {
    final text = _controller.text;
    final sel = _controller.selection;
    final caret = sel.isValid ? sel.baseOffset : text.length;
    final start = _mentionStart >= 0 && _mentionStart <= caret
        ? _mentionStart
        : caret;
    final inserted = '@${candidate.username} ';
    final nextText =
        '${text.substring(0, start)}$inserted${text.substring(caret)}';
    if (nextText.length > _maxMessageLength) {
      setState(() {
        _mentionQuery = null;
        _mentionStart = -1;
        _mentionSuggestions = const <_MentionCandidate>[];
      });
      return;
    }
    if (!candidate.isEveryone && candidate.member != null) {
      final member = candidate.member!;
      _mentionedUsers[member.username.toLowerCase()] = PostAuthor(
        id: member.userId,
        username: member.username,
        displayName: member.shownName,
      );
    }
    _controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + inserted.length),
    );
    setState(() {
      _hasText = nextText.trim().isNotEmpty;
      _isTextEmpty = nextText.isEmpty;
      _textLength = nextText.length;
      _mentionQuery = null;
      _mentionStart = -1;
      _mentionSuggestions = const <_MentionCandidate>[];
    });
  }

  Future<void> _submitText() async {
    if (_sending) return;
    final raw = _controller.text;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;

    setState(() => _sending = true);
    final mentions = extractStructuredMentions(trimmed, _mentionedUsers);
    _controller.clear();
    _hasText = false;
    _isTextEmpty = true;
    _textLength = 0;
    _draftSaveTimer?.cancel();
    final userId = ref.read(sessionControllerProvider).user?.id;
    if (userId != null && userId.isNotEmpty) {
      unawaited(ref.read(draftsStoreProvider).clearDraft(userId, _draftScope));
    }
    try {
      await widget.onSendText(trimmed, mentions);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickPhoto() async {
    final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
    if (picked == null || !mounted) return;
    await widget.onSendMedia(
      bytes: picked.bytes,
      filename: picked.filename,
      contentType: picked.contentType,
      isVideo: false,
    );
  }

  Future<void> _pickVideo() async {
    final picked = await ref.read(videoPickerProvider)(ImageSource.gallery);
    if (picked == null || !mounted) return;
    await widget.onSendMedia(
      bytes: picked.bytes,
      filename: picked.filename,
      contentType: picked.contentType,
      isVideo: true,
      localPath: picked.localPath,
    );
  }

  Future<void> _unblockUser() async {
    final targetId = widget.blockedUserId;
    if (targetId == null || targetId.isEmpty) return;
    try {
      await ref.read(apiProvider).users.unblockUser(targetId);
      unawaited(ref.read(conversationsProvider.notifier).refresh());
    } on ApiFailure {
      // Errors surfaced cleanly on refresh.
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final voiceUi = ref.watch(
      voiceNoteControllerProvider(widget.conversationKey).select(
        (s) => (isRecording: s.isRecording, keptTake: s.keptTake),
      ),
    );
    final voiceNotifier =
        ref.read(voiceNoteControllerProvider(widget.conversationKey).notifier);

    final pillFill = colors.isDark
        ? const Color(0xFF26262A)
        : const Color(0xFFF1F3F6);
    final pillBorder = colors.isDark
        ? const Color(0x22FFFFFF)
        : const Color(0x1C0F172A);

    final kbInset = KeyboardInset.of(context);
    // The keyboard was closed by the system (Back): drop focus. Not within a
    // moment of focusing on purpose (a reply), when an earlier close may
    // still be finishing and would close the keyboard straight away again.
    final justFocused = _focusRequestedAt != null &&
        DateTime.now().difference(_focusRequestedAt!) < const Duration(milliseconds: 800);
    if (kbInset <= 0 && _lastKeyboardInset > 0 && _focusNode.hasFocus && !justFocused) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focusNode.hasFocus) {
          _focusNode.unfocus();
        }
      });
    }
    _lastKeyboardInset = kbInset;

    final isRequest = widget.onDeleteRequest != null;
    if (isRequest || (!widget.canSend && widget.disabledReason != null)) {
      final reason = widget.disabledReason ?? 'Accept to reply';
      final isVerification = reason
          .toLowerCase()
          .contains('verify your account');
      final hasUnblock =
          widget.isBlockedByMe && widget.blockedUserId != null;

      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: -18,
            child: _ComposerFuzzyBackdrop(
              surfaceColor: colors.surfaceScreenCompact,
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              12 + padding.left,
              6,
              12 + padding.right,
              8 + padding.bottom,
            ),
            child: Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: isRequest
                  ? const EdgeInsets.fromLTRB(18, 4, 5, 4)
                  : const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              decoration: BoxDecoration(
                color: pillFill,
                borderRadius: BorderRadius.circular(23),
                border: Border.all(color: pillBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    fit: isRequest ? FlexFit.tight : FlexFit.loose,
                    child: Text(
                      reason,
                      textAlign: isRequest ? TextAlign.start : TextAlign.center,
                      style: MeetifyyFonts.interStyle(
                        size: 14,
                        weight: FontWeight.w500,
                        height: 1.3,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  if (isRequest) ...[
                    const SizedBox(width: 8),
                    _RequestAnswer(
                      label: 'Delete',
                      tone: GlassTone.neutral,
                      onTap: widget.onDeleteRequest!,
                    ),
                    if (widget.canSend) ...[
                      const SizedBox(width: 6),
                      _RequestAnswer(
                        label: 'Accept',
                        tone: GlassTone.primary,
                        onTap: widget.onAcceptRequest!,
                      ),
                    ],
                  ] else if (hasUnblock) ...[
                    const SizedBox(width: 10),
                    Pressable(
                      onTap: () => unawaited(_unblockUser()),
                      pressedScale: 0.95,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.danger.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Unblock',
                          style: MeetifyyFonts.interStyle(
                            size: 12.5,
                            weight: FontWeight.w600,
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ),
                  ] else if (isVerification) ...[
                    const SizedBox(width: 10),
                    Pressable(
                      onTap: () => unawaited(showVerificationSheet(context)),
                      pressedScale: 0.95,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Verify',
                          style: MeetifyyFonts.interStyle(
                            size: 12.5,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    }

    final hasText = _hasText;
    final keptTake = voiceUi.keptTake;
    final hasKeptVoice = keptTake != null;
    final showCharWarn = !voiceUi.isRecording &&
        !hasKeptVoice &&
        _textLength >= _messageLengthWarnThreshold;
    final atCharLimit = _textLength >= _maxMessageLength;

    // Only a real tap outside closes the keyboard: finger down and up with
    // little movement. Swiping a message to reply, or a scroll, keeps it
    // (the list closes it itself when dragged).
    return TapRegion(
      onTapOutside: (down) => _outsideDown = down.position,
      onTapUpOutside: (up) {
        final start = _outsideDown;
        _outsideDown = null;
        if (start == null || (up.position - start).distance > 12) return;
        if (_focusNode.hasFocus) {
          _focusNode.unfocus();
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
        if (_mentionSuggestions.isNotEmpty)
          Container(
            margin: EdgeInsets.fromLTRB(
              12 + padding.left,
              0,
              12 + padding.right,
              4,
            ),
            constraints: const BoxConstraints(maxHeight: 190),
            decoration: BoxDecoration(
              color: colors.isDark ? const Color(0xFF1D1D20) : colors.bgWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: pillBorder),
            ),
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _mentionSuggestions.length,
              itemBuilder: (context, index) {
                final m = _mentionSuggestions[index];
                return Pressable(
                  onTap: () => _insertMention(m),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Row(
                      children: [
                        if (m.isEveryone)
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.primarySoft,
                            ),
                            alignment: Alignment.center,
                            child: MeetifyyIcon(
                              MeetifyyIcons.users,
                              size: 15,
                              color: colors.primaryInk,
                            ),
                          )
                        else
                          UserAvatar(
                            avatar: m.member!.avatar,
                            size: 30,
                            name: m.shownName,
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            m.shownName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        Text(
                          '@${m.username}',
                          style: MeetifyyFonts.interStyle(
                            size: 12.5,
                            color: m.isEveryone
                                ? colors.primaryInk
                                : colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        // The reply dock slides up and fades in, and the composer grows to it
        // in one eased motion (the list above follows the measured height).
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.25),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.bottomCenter,
              children: [...previous, ?current],
            ),
            child: widget.replyingTo == null
                ? const SizedBox(
                    key: ValueKey('no-reply'),
                    width: double.infinity,
                  )
                : ComposerReplyBar(
                    key: ValueKey('reply-${widget.replyingTo!.id}'),
                    replyTo: widget.replyingTo!,
                    viewerId: widget.viewerId,
                    onDismiss: widget.onDismissReply,
                  ),
          ),
        ),
        if (showCharWarn)
          Padding(
            padding: EdgeInsets.fromLTRB(
              16 + padding.left,
              0,
              16 + padding.right,
              4,
            ),
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: (atCharLimit
                          ? colors.danger
                          : const Color(0xFFF59E0B))
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$_textLength/$_maxMessageLength',
                  style: MeetifyyFonts.interStyle(
                    size: 11,
                    weight: FontWeight.w600,
                    color: atCharLimit
                        ? colors.danger
                        : const Color(0xFFD97706),
                  ).copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              top: -18,
              child: _ComposerFuzzyBackdrop(
                surfaceColor: colors.surfaceScreenCompact,
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                12 + padding.left,
                6,
                12 + padding.right,
                8 + padding.bottom,
              ),
              child: voiceUi.isRecording
                  ? _RecordingVoiceBar(
                      conversationKey: widget.conversationKey,
                      onSendNow: widget.onSendVoice,
                    )
                  : hasKeptVoice
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Pressable(
                              onTap: () {
                                unawaited(ref.read(audioPlaybackProvider).pause());
                                unawaited(voiceNotifier.discardKeptTake());
                              },
                              semanticLabel: 'Discard voice recording',
                              pressedScale: 0.94,
                              child: SizedBox.square(
                                dimension: 46,
                                child: GlassSurface(
                                  tone: GlassTone.translucent,
                                  shape: GlassShape.circle,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: colors.danger.withValues(
                                        alpha: colors.isDark ? 0.16 : 0.10,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.trash2,
                                      size: 20,
                                      color: colors.danger,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 46),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: pillFill,
                                  borderRadius: BorderRadius.circular(23),
                                  border: Border.all(color: pillBorder),
                                ),
                                child: VoiceMessagePlayer(
                                  playbackId: 'draft_${keptTake.filePath}',
                                  sourceRef: keptTake.filePath,
                                  durationSeconds: keptTake.durationSec,
                                  compact: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Pressable(
                              onTap: () => unawaited(widget.onSendVoice()),
                              semanticLabel: 'Send voice message',
                              pressedScale: 0.94,
                              child: const _PrimaryGlassCircle(
                                icon: MeetifyyIcons.send,
                                iconSize: 20,
                              ),
                            ),
                          ],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            PopoverMenuAnchor(
                              align: PopoverMenuAlign.start,
                              size: PopoverMenuSize.sm,
                              semanticLabel: 'Attach media',
                              menuChildren: [
                                PopoverMenuItem(
                                  label: 'Photo',
                                  icon: MeetifyyIcons.imageIcon,
                                  onSelected: () => unawaited(_pickPhoto()),
                                ),
                                PopoverMenuItem(
                                  label: 'Video',
                                  icon: MeetifyyIcons.video,
                                  onSelected: () => unawaited(_pickVideo()),
                                ),
                              ],
                              builder: (context, menuController) => Pressable(
                                onTap: widget.canSend && !_sending
                                    ? menuController.toggle
                                    : null,
                                semanticLabel: 'Add attachment',
                                pressedScale: 0.94,
                                child: const _MediaGlassCircle(),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _focusNode.requestFocus,
                                child: Container(
                                  constraints:
                                      const BoxConstraints(minHeight: 46),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: pillFill,
                                    borderRadius: BorderRadius.circular(23),
                                    border: Border.all(
                                      color: pillBorder,
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      if (_isTextEmpty)
                                        IgnorePointer(
                                          child: Text(
                                            'Type a message...',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            strutStyle: const StrutStyle(
                                              fontSize: 15,
                                              height: 1.25,
                                              forceStrutHeight: true,
                                            ),
                                            style: MeetifyyFonts.interStyle(
                                              size: 15,
                                              height: 1.25,
                                              color: colors.textMuted,
                                            ),
                                          ),
                                        ),
                                      EditableText(
                                        controller: _controller,
                                        focusNode: _focusNode,
                                        minLines: 1,
                                        maxLines: 5,
                                        keyboardType: TextInputType.multiline,
                                        textInputAction:
                                            TextInputAction.newline,
                                        inputFormatters: [
                                          LengthLimitingTextInputFormatter(
                                            _maxMessageLength,
                                          ),
                                        ],
                                        strutStyle: const StrutStyle(
                                          fontSize: 15,
                                          height: 1.25,
                                          forceStrutHeight: true,
                                        ),
                                        style: MeetifyyFonts.interStyle(
                                          size: 15,
                                          height: 1.25,
                                          color: colors.textMain,
                                        ),
                                        cursorColor: colors.primaryInk,
                                        backgroundCursorColor: colors.primaryInk,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (hasText)
                              Pressable(
                                onTap: () => unawaited(_submitText()),
                                semanticLabel: 'Send message',
                                pressedScale: 0.94,
                                child: const _PrimaryGlassCircle(
                                  icon: MeetifyyIcons.send,
                                  iconSize: 20,
                                ),
                              )
                            else
                              Pressable(
                                onTap: () =>
                                    unawaited(voiceNotifier.startRecording()),
                                semanticLabel: 'Record voice message',
                                pressedScale: 0.94,
                                child: const _PrimaryGlassCircle(
                                  icon: MeetifyyIcons.mic,
                                  iconSize: 22,
                                ),
                              ),
                          ],
                        ),
            ),
          ],
        ),
      ],
    ),
  );
}
}

class _RecordingVoiceBar extends ConsumerWidget {
  const _RecordingVoiceBar({
    required this.conversationKey,
    required this.onSendNow,
  });

  final String conversationKey;
  final Future<void> Function() onSendNow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voiceState = ref.watch(voiceNoteControllerProvider(conversationKey));
    final voiceNotifier =
        ref.read(voiceNoteControllerProvider(conversationKey).notifier);

    return LiveWaveform(
      state: voiceState,
      samplesListenable: voiceNotifier.waveformListenable,
      onCancel: () => unawaited(voiceNotifier.cancelRecording()),
      onPause: () => unawaited(voiceNotifier.pauseRecording()),
      onResume: () => unawaited(voiceNotifier.resumeRecording()),
      onSendNow: () => unawaited(onSendNow()),
    );
  }
}

class _ComposerFuzzyBackdrop extends StatelessWidget {
  const _ComposerFuzzyBackdrop({required this.surfaceColor});

  final Color surfaceColor;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0x00000000),
            Color(0x88000000),
            Color(0xFF000000),
          ],
          stops: [0.0, 0.34, 0.72],
        ).createShader(bounds),
        child: ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    surfaceColor.withValues(alpha: 0.0),
                    surfaceColor.withValues(alpha: 0.42),
                    surfaceColor.withValues(alpha: 0.78),
                    surfaceColor.withValues(alpha: 0.94),
                  ],
                  stops: const [0.0, 0.28, 0.68, 1.0],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaGlassCircle extends StatelessWidget {
  const _MediaGlassCircle();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SizedBox.square(
      dimension: 46,
      child: GlassSurface(
        tone: GlassTone.neutral,
        shape: GlassShape.circle,
        child: Center(
          child: MeetifyyIcon(
            MeetifyyIcons.imageIcon,
            size: 21,
            color: colors.textMain,
          ),
        ),
      ),
    );
  }
}

class _PrimaryGlassCircle extends StatelessWidget {
  const _PrimaryGlassCircle({
    required this.icon,
    required this.iconSize,
  });

  final IconPathData icon;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 46,
      child: GlassSurface(
        tone: GlassTone.primary,
        shape: GlassShape.circle,
        child: Center(
          child: MeetifyyIcon(
            icon,
            size: iconSize,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }
}

/// One of the two answers to a message request, inside the composer's pill.
class _RequestAnswer extends StatelessWidget {
  const _RequestAnswer({
    required this.label,
    required this.tone,
    required this.onTap,
  });

  final String label;
  final GlassTone tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TouchTarget(
      child: Pressable(
        onTap: onTap,
        semanticLabel: label,
        child: GlassSurface(
          tone: tone,
          drop: const <BoxShadow>[],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
            child: Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                weight: FontWeight.w600,
                color: tone == GlassTone.neutral
                    ? context.colors.textMain
                    : const Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

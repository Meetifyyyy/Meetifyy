import 'dart:async';

import 'package:flutter/foundation.dart';
import 'dart:math' as math;
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../app/router/transitions/slide_transition.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/verification_state.dart';
import '../../../shared/media/viewer/media_viewer_sheet.dart';
import '../application/chat_controller.dart';
import '../application/conversations_controller.dart';
import '../application/group_details_controller.dart';
import '../application/typing_controller.dart';
import '../application/voice_note_controller.dart';
import '../domain/conversation_url.dart';
import '../domain/messaging_eligibility.dart';
import '../sheets/group_preview_sheet.dart';
import '../widgets/chat_header.dart';
import '../widgets/chat_input_bar.dart';
import '../widgets/chat_media_widgets.dart';
import '../widgets/message_list.dart';
import 'chat_details_screen.dart';
import 'chat_gallery_screen.dart';
import 'group_change_owner_screen.dart';
import 'group_edit_screen.dart';
import 'group_join_requests_screen.dart';
import 'group_settings_screen.dart';
import '../../../shared/errors/load_failed_state.dart';

enum _ChatSubView {
  thread,
  details,
  gallery,
  settings,
  requests,
  editGroup,
  changeOwner,
}

/// Active conversation route supporting `/messages/:first`, `/messages/:first/:second`,
/// `/messages/new?user=...`, and nested `?view=details`, `?page=gallery`,
/// `?page=settings`, and `?panel=requests` sub-views with native Capacitor
/// slide transitions ([SlideTop] + [SlideUnder]) and back-stack handling.
class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.firstParam,
    this.secondParam,
    this.queryParameters = const <String, String>{},
  });

  final String? firstParam;
  final String? secondParam;
  final Map<String, String> queryParameters;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with SingleTickerProviderStateMixin {
  /// The composer's measured height (reply dock and extra lines included).
  final ValueNotifier<double> _composerHeight = ValueNotifier<double>(0);

  final GlobalKey<MessageListState> _listKey = GlobalKey<MessageListState>();
  final List<_ChatSubView> _subStack = <_ChatSubView>[_ChatSubView.thread];
  final TextEditingController _findCtrl = TextEditingController();
  final FocusNode _findFocus = FocusNode();

  late final AnimationController _slideCtrl = AnimationController(
    vsync: this,
    duration: Motion.slideOpen,
    reverseDuration: Motion.slideClose,
  );
  late final CurvedAnimation _slideProgress = CurvedAnimation(
    parent: _slideCtrl,
    curve: Motion.slideCurve,
    reverseCurve: Motion.slideCurve.flipped,
  );

  _ChatSubView? _underView;
  _ChatSubView? _topView;
  bool _isPopping = false;
  int _transitionGen = 0;
  bool _findOpen = false;
  String _findQuery = '';
  int _findCursor = 0;

  @override
  void initState() {
    super.initState();
    _syncInitialSubView(widget.queryParameters);
  }

  @override
  void didUpdateWidget(ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.queryParameters, widget.queryParameters)) {
      _syncInitialSubView(widget.queryParameters);
    }
  }

  @override
  void dispose() {
    _composerHeight.dispose();
    _findCtrl.dispose();
    _findFocus.dispose();
    _slideProgress.dispose();
    _slideCtrl.dispose();
    super.dispose();
  }

  void _openFind(ChatTarget target) {
    setState(() {
      _findOpen = true;
      _findQuery = _findCtrl.text.trim();
      _findCursor = 0;
    });
    if (_findQuery.isNotEmpty) {
      unawaited(_jumpToFindMatch(target, delta: 0));
    }
  }

  void _closeFind() {
    _findFocus.unfocus();
    _findCtrl.clear();
    setState(() {
      _findOpen = false;
      _findQuery = '';
      _findCursor = 0;
    });
  }

  void _onFindQueryChanged(ChatTarget target, String raw) {
    setState(() {
      _findQuery = raw.trim();
      _findCursor = 0;
    });
    if (_findQuery.isNotEmpty) {
      unawaited(_jumpToFindMatch(target, delta: 0));
    }
  }

  List<String> _computeFindMatches(List<ChatMessage> messages, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const <String>[];
    final out = <String>[];
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i];
      if (!m.isSystem &&
          !m.isUnsent &&
          m.id.isNotEmpty &&
          m.text.toLowerCase().contains(q)) {
        out.add(m.id);
      }
    }
    return out;
  }

  Future<void> _jumpToFindMatch(ChatTarget target, {required int delta}) async {
    final messages = ref.read(chatControllerProvider(target)).messages;
    final matches = _computeFindMatches(messages, _findQuery);
    if (matches.isEmpty) return;
    final nextIdx =
        (_findCursor + delta).clamp(0, matches.length - 1);
    if (nextIdx != _findCursor && mounted) {
      setState(() => _findCursor = nextIdx);
    }
    final id = matches[nextIdx];
    final controller = ref.read(chatControllerProvider(target).notifier);
    await _listKey.currentState?.scrollToMessage(id);
    if (!mounted) return;
    await controller.jumpToMessage(id);
  }

  void _syncInitialSubView(Map<String, String> params) {
    final view = params['view']?.toLowerCase();
    final page = params['page']?.toLowerCase();
    final panel = params['panel']?.toLowerCase();
    _transitionGen++;
    _slideCtrl.stop();
    _underView = null;
    _topView = null;
    _isPopping = false;
    _subStack
      ..clear()
      ..add(_ChatSubView.thread);
    if (view == 'details') {
      _subStack.add(_ChatSubView.details);
    } else if (page == 'gallery') {
      _subStack
        ..add(_ChatSubView.details)
        ..add(_ChatSubView.gallery);
    } else if (page == 'settings') {
      _subStack
        ..add(_ChatSubView.details)
        ..add(_ChatSubView.settings);
    } else if (panel == 'requests') {
      _subStack
        ..add(_ChatSubView.details)
        ..add(_ChatSubView.requests);
    }
  }

  void _settlePendingPop() {
    if (_isPopping && _topView != null) {
      if (_subStack.length > 1 && _subStack.last == _topView) {
        _subStack.removeLast();
      }
      _isPopping = false;
      _underView = null;
      _topView = null;
    }
  }

  void _pushSubView(_ChatSubView view) {
    FocusManager.instance.primaryFocus?.unfocus();
    _settlePendingPop();
    if (_subStack.last == view) return;

    final prev = _subStack.last;
    _subStack.add(view);
    final gen = ++_transitionGen;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce) {
      _slideCtrl.value = 1.0;
      setState(() {
        _underView = null;
        _topView = null;
        _isPopping = false;
      });
      return;
    }

    setState(() {
      _underView = prev;
      _topView = view;
      _isPopping = false;
    });
    _slideCtrl.forward(from: 0.0).whenCompleteOrCancel(() {
      if (!mounted || gen != _transitionGen) return;
      setState(() {
        _underView = null;
        _topView = null;
        _isPopping = false;
      });
    });
  }

  void _popSubView() {
    FocusManager.instance.primaryFocus?.unfocus();
    _settlePendingPop();
    if (_subStack.length > 1) {
      final closing = _subStack.last;
      final revealing = _subStack[_subStack.length - 2];
      final gen = ++_transitionGen;
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduce) {
        _slideCtrl.value = 0.0;
        setState(() {
          _subStack.removeLast();
          _underView = null;
          _topView = null;
          _isPopping = false;
        });
        return;
      }

      setState(() {
        _underView = revealing;
        _topView = closing;
        _isPopping = true;
      });
      _slideCtrl.reverse(from: 1.0).whenCompleteOrCancel(() {
        if (!mounted || gen != _transitionGen) return;
        setState(() {
          if (_subStack.length > 1 && _subStack.last == closing) {
            _subStack.removeLast();
          }
          _underView = null;
          _topView = null;
          _isPopping = false;
        });
      });
      return;
    }

    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.messages);
    }
  }

  static String? _resolveViewerMediaSrc(ChatMessage m) {
    final url = m.mediaUrl?.trim();
    if (url != null && url.isNotEmpty) return url;
    final local = m.localMediaPath?.trim();
    if (local != null && local.isNotEmpty) return local;
    final thumb = sanitizeVideoPosterUrl(m.thumbnailUrl, m.mediaUrl);
    if (thumb != null && thumb.isNotEmpty) return thumb;
    return null;
  }

  void _openMediaViewerForMessage(List<ChatMessage> all, ChatMessage tapped) {
    final mediaMessages = [
      for (final m in all)
        if (!m.isUnsent &&
            !m.isVoiceNote &&
            !m.isUploading &&
            !m.isUploadFailed &&
            _resolveViewerMediaSrc(m) != null)
          m,
    ];
    if (mediaMessages.isEmpty) return;
    final foundIdx = mediaMessages.indexWhere(
      (m) =>
          (m.id.isNotEmpty && m.id == tapped.id) ||
          (m.clientId != null &&
              m.clientId!.isNotEmpty &&
              m.clientId == tapped.clientId),
    );
    final initialIndex =
        (foundIdx >= 0 ? foundIdx : 0).clamp(0, mediaMessages.length - 1);
    final items = [
      for (final m in mediaMessages)
        PostMediaItem(
          rawSrc: _resolveViewerMediaSrc(m)!,
          type: m.isVideo ? 'video' : 'image',
          poster: m.isVideo
              ? (sanitizeVideoPosterUrl(m.thumbnailUrl, m.mediaUrl) ??
                  m.localPosterPath)
              : (m.thumbnailUrl ?? m.localPosterPath),
          width: m.width,
          height: m.height,
          placeholder: m.placeholder,
        ),
    ];
    unawaited(
      showMediaViewer(
        context: context,
        items: items,
        initialIndex: initialIndex,
      ),
    );
  }

  Widget _buildNonThreadSubView({
    required _ChatSubView view,
    required String convId,
    required ConversationSummary? conv,
    required GroupDetails? groupDetails,
    required ChatController controller,
  }) {
    return switch (view) {
      _ChatSubView.details => ChatDetailsScreen(
          key: const ValueKey('chat-subview-details'),
          conversationKey: convId,
          conversation: conv,
          onBack: _popSubView,
          onOpenGallery: () => _pushSubView(_ChatSubView.gallery),
          onOpenSettings: () => _pushSubView(_ChatSubView.settings),
          onOpenRequests: () => _pushSubView(_ChatSubView.requests),
          onOpenEdit: () => _pushSubView(_ChatSubView.editGroup),
          onClearChat: controller.clearChat,
          onLeftOrEnded: () {
            if (!mounted) return;
            GoRouter.of(context).go(Routes.messages);
          },
        ),
      _ChatSubView.gallery => ChatGalleryScreen(
          key: const ValueKey('chat-subview-gallery'),
          conversationId: convId,
          chatTitle: conv?.displayTitle ?? 'Chat',
          onBack: _popSubView,
        ),
      _ChatSubView.settings => GroupSettingsScreen(
          key: const ValueKey('chat-subview-settings'),
          groupId: convId,
          conversation: conv,
          onBack: _popSubView,
          onOpenEdit: () => _pushSubView(_ChatSubView.editGroup),
          onOpenChangeOwner: () => _pushSubView(_ChatSubView.changeOwner),
        ),
      _ChatSubView.requests => GroupJoinRequestsScreen(
          key: const ValueKey('chat-subview-requests'),
          groupId: convId,
          onBack: _popSubView,
        ),
      _ChatSubView.editGroup => groupDetails != null
          ? GroupEditScreen(
              key: const ValueKey('chat-subview-edit'),
              groupId: convId,
              details: groupDetails,
              onBack: _popSubView,
            )
          : const SizedBox.shrink(),
      _ChatSubView.changeOwner => groupDetails != null
          ? GroupChangeOwnerScreen(
              key: const ValueKey('chat-subview-change-owner'),
              groupId: convId,
              details: groupDetails,
              onBack: _popSubView,
            )
          : const SizedBox.shrink(),
      _ChatSubView.thread => const SizedBox.shrink(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final parsed = parseConversationRoute(
      widget.firstParam,
      widget.secondParam,
      widget.queryParameters,
    );
    final routeKey = parsed.publicId ?? '';
    final target = ChatTarget(
      routeKey: routeKey,
      draftUserId: parsed.draftUserId,
    );

    final chatMeta = ref.watch(
      chatControllerProvider(target).select(
        (s) => (
          conversation: s.conversation,
          activeConversationId: s.activeConversationId,
          resolvedConversationId: s.resolvedConversationId,
          loading: s.loading,
          error: s.error,
          errorIsConnection: s.errorIsConnection,
          isEmpty: s.messages.isEmpty,
          dmEligibility: s.dmEligibility,
          historyCanSend: s.historyCanSend,
          historyIsMember: s.historyIsMember,
          historyTargetUnavailable: s.historyTargetUnavailable,
        ),
      ),
    );
    final controller = ref.read(chatControllerProvider(target).notifier);
    final currentUser = ref.watch(sessionControllerProvider).user;
    final verification = ref.watch(verificationStateProvider);
    final viewerId = currentUser?.id;
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);

    final conv = chatMeta.conversation;
    final convId = chatMeta.activeConversationId;
    final voiceKey =
        target.routeKey.isNotEmpty ? target.routeKey : convId;
    final isGroup = conv?.isGroup ?? false;

    final groupDetails = isGroup && convId.isNotEmpty
        ? ref.watch(
            groupDetailsControllerProvider(convId).select((s) => s.details),
          )
        : null;
    final groupMembers =
        groupDetails?.memberDetails ?? const <GroupMemberDetail>[];

    final isMember = chatMeta.historyIsMember ?? (conv?.isMember ?? true);
    final isClosed = isGroup &&
        ((groupDetails?.isClosed ?? false) ||
            (conv?.status.toLowerCase() == 'closed'));
    final isOwner = isGroup &&
        ((groupDetails?.isOwner ?? false) ||
            (viewerId != null &&
                viewerId.isNotEmpty &&
                conv?.ownerId == viewerId));
    final isReviewer = isGroup &&
        !isClosed &&
        isMember &&
        (isOwner ||
            (groupDetails?.isAdmin ?? false) ||
            (viewerId != null &&
                (groupDetails?.admins.contains(viewerId) ?? false)));
    final pendingRequestCount = isReviewer
        ? (groupDetails?.pendingRequests.length ??
            conv?.pendingRequestCount ??
            0)
        : 0;
    final showInvitePanel =
        isGroup && !isMember && !chatMeta.loading && chatMeta.isEmpty;

    final disabledReason = conv == null
        ? (chatMeta.dmEligibility?.canMessage == false
            ? 'Messaging is unavailable for this account.'
            : (verification.isKnownNotVerified
                ? 'Verify your account to send messages'
                : null))
        : resolveComposerDisabledReason(
            conversation: conv,
            dmEligibility: chatMeta.dmEligibility,
            historyCanSend: chatMeta.historyCanSend,
            historyIsMember: chatMeta.historyIsMember,
            historyTargetUnavailable: chatMeta.historyTargetUnavailable,
            selfVerified: !verification.isKnownNotVerified,
          );

    final canSend = disabledReason == null;
    final headerHeight = padding.top + 60;
    final findBarHeight = _findOpen ? 48.0 : 0.0;

    final currentActive =
        _isPopping ? (_underView ?? _subStack.first) : _subStack.last;
    final inTransition = _underView != null && _topView != null;
    final threadIsUnder = inTransition && _underView == _ChatSubView.thread;
    final threadIsTop = inTransition && _topView == _ChatSubView.thread;
    final threadIsActive = !inTransition && currentActive == _ChatSubView.thread;
    final showThread = threadIsActive || threadIsUnder || threadIsTop;

    final Widget threadLayer = ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showInvitePanel)
            Padding(
              padding: EdgeInsets.only(top: headerHeight),
              child: GroupInvitePanel(groupId: convId),
            )
          else if (chatMeta.error != null &&
              chatMeta.isEmpty &&
              !chatMeta.loading)
            Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                headerHeight + 24,
                24,
                padding.bottom + 90,
              ),
              child: LoadFailed(
                error: chatMeta.errorIsConnection ? const NetworkFailure('offline') : chatMeta.error,
                offlineMessage: 'This chat will load when you are back online.',
                title: 'Could not load chat',
                message: chatMeta.error!,
                onRetry: controller.refreshInitial,
              ),
            )
          else
            _ChatThreadMessageSlot(
              listKey: _listKey,
              target: target,
              convId: convId,
              conversation: conv,
              viewerId: viewerId,
              isGroup: isGroup,
              isReviewer: isReviewer,
              canSend: canSend,
              topClearance: headerHeight + findBarHeight,
              bottomInset: padding.bottom,
              composerHeight: _composerHeight,
              groupMembers: groupMembers,
              findQuery: _findOpen ? _findQuery : '',
              onReviewJoinRequests: () => _pushSubView(_ChatSubView.requests),
              onOpenMedia: _openMediaViewerForMessage,
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ChatHeader(
              conversationKey: convId,
              conversation: conv,
              pendingRequestCount: pendingRequestCount,
              onBack: _popSubView,
              onOpenDetails: () => _pushSubView(_ChatSubView.details),
              onOpenRequests: isReviewer
                  ? () => _pushSubView(_ChatSubView.requests)
                  : null,
              onFindInChat: !showInvitePanel ? () => _openFind(target) : null,
              onClearChat: controller.clearChat,
            ),
          ),
          if (_findOpen && !showInvitePanel)
            Positioned(
              top: headerHeight,
              left: 0,
              right: 0,
              child: _ChatFindBar(
                target: target,
                controller: _findCtrl,
                focusNode: _findFocus,
                query: _findQuery,
                cursor: _findCursor,
                computeMatches: _computeFindMatches,
                onChanged: (q) => _onFindQueryChanged(target, q),
                onPrev: () => unawaited(_jumpToFindMatch(target, delta: 1)),
                onNext: () => unawaited(_jumpToFindMatch(target, delta: -1)),
                onClose: _closeFind,
              ),
            ),
          if (!showInvitePanel)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: KeyboardLift(
                base: padding.bottom,
                child: _MeasureHeight(
                  onHeight: (h) => _composerHeight.value = h,
                  child: _ChatInputSlot(
                    target: target,
                    voiceKey: voiceKey,
                    resolvedConversationId:
                        chatMeta.resolvedConversationId ?? '',
                    isGroup: isGroup,
                    canSend: canSend,
                    disabledReason: disabledReason,
                    isBlockedByMe: conv?.isBlockedByMe ?? false,
                    blockedUserId: conv?.targetUser?.id,
                    blockedUserName: conv?.displayTitle,
                    // A block or a deleted account says so instead, as in any
                    // other chat.
                    request: conv != null &&
                            conv.isWaitingRequest &&
                            !conv.targetUserUnavailable
                        ? (
                            onAccept: () => unawaited(
                              ref.read(conversationsProvider.notifier).acceptRequest(conv.canonicalId),
                            ),
                            onDelete: () {
                              final list = ref.read(conversationsProvider.notifier);
                              _popSubView();
                              unawaited(list.deleteConversation(conv.canonicalId));
                            },
                          )
                        : null,
                    viewerId: viewerId,
                    groupMembers: groupMembers,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    final Widget body = ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: !showThread,
            child: TickerMode(
              enabled: showThread,
              child: ExcludeSemantics(
                excluding: !threadIsActive,
                child: IgnorePointer(
                  ignoring: !threadIsActive,
                  child: SlideUnder(
                    progress: threadIsUnder
                        ? _slideProgress
                        : kAlwaysDismissedAnimation,
                    child: threadLayer,
                  ),
                ),
              ),
            ),
          ),
          if (inTransition) ...[
            if (_underView != _ChatSubView.thread)
              IgnorePointer(
                child: ExcludeSemantics(
                  child: SlideUnder(
                    progress: _slideProgress,
                    child: _buildNonThreadSubView(
                      view: _underView!,
                      convId: convId,
                      conv: conv,
                      groupDetails: groupDetails,
                      controller: controller,
                    ),
                  ),
                ),
              ),
            if (_topView != _ChatSubView.thread)
              IgnorePointer(
                ignoring: _isPopping,
                child: ExcludeSemantics(
                  excluding: _isPopping,
                  child: SlideTop(
                    progress: _slideProgress,
                    child: _buildNonThreadSubView(
                      view: _topView!,
                      convId: convId,
                      conv: conv,
                      groupDetails: groupDetails,
                      controller: controller,
                    ),
                  ),
                ),
              ),
          ] else if (currentActive != _ChatSubView.thread)
            _buildNonThreadSubView(
              view: currentActive,
              convId: convId,
              conv: conv,
              groupDetails: groupDetails,
              controller: controller,
            ),
        ],
      ),
    );

    if (_subStack.length > 1 || inTransition) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _popSubView();
        },
        child: body,
      );
    }
    if (_findOpen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closeFind();
        },
        child: body,
      );
    }
    return body;
  }
}

class _ChatThreadMessageSlot extends ConsumerWidget {
  const _ChatThreadMessageSlot({
    required this.listKey,
    required this.target,
    required this.convId,
    required this.conversation,
    required this.viewerId,
    required this.isGroup,
    required this.isReviewer,
    required this.canSend,
    required this.topClearance,
    required this.bottomInset,
    required this.composerHeight,
    required this.groupMembers,
    required this.findQuery,
    required this.onReviewJoinRequests,
    required this.onOpenMedia,
  });

  final GlobalKey<MessageListState> listKey;
  final ChatTarget target;
  final String convId;
  final ConversationSummary? conversation;
  final String? viewerId;
  final bool isGroup;
  final bool isReviewer;
  final bool canSend;
  final double topClearance;

  /// The system inset under the composer, and the composer's measured height
  /// (reply dock and extra lines included): the list keeps its newest message
  /// and the jump-to-latest button above whatever the composer shows.
  final double bottomInset;
  final ValueListenable<double> composerHeight;
  final List<GroupMemberDetail> groupMembers;
  final String findQuery;
  final VoidCallback onReviewJoinRequests;
  final void Function(List<ChatMessage> all, ChatMessage tapped) onOpenMedia;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final msgState = ref.watch(
      chatControllerProvider(target).select(
        (s) => (
          messages: s.messages,
          loading: s.loading,
          loadingOlder: s.loadingOlder,
          hasMoreOlder: s.hasMoreOlder,
          highlightedMessageId: s.highlightedMessageId,
          highlightPulseEpoch: s.highlightPulseEpoch,
        ),
      ),
    );
    final controller = ref.read(chatControllerProvider(target).notifier);
    final online = ref.watch(onlineProvider);
    final typingKey = typingAliasKey(
      convId,
      conversation?.id ?? '',
      conversation?.publicId ?? '',
      conversation?.targetUser?.id ?? '',
    );
    final typing = ref.watch(conversationTypingProvider(typingKey));
    final joinActivity = isReviewer && isGroup && convId.isNotEmpty
        ? ref.watch(
            groupDetailsControllerProvider(convId).select((s) => s.joinActivity),
          )
        : const <JoinRequestActivityItem>[];

    final q = findQuery.trim().toLowerCase();
    final matchingIds = q.isEmpty
        ? const <String>{}
        : <String>{
            for (final m in msgState.messages)
              if (!m.isSystem &&
                  !m.isUnsent &&
                  m.id.isNotEmpty &&
                  m.text.toLowerCase().contains(q))
                m.id,
          };

    return ValueListenableBuilder<double>(
      valueListenable: composerHeight,
      builder: (context, composer, _) => KeyboardPadding.beyond(
        base: bottomInset,
        child: MessageList(
          key: listKey,
          messages: msgState.messages,
          viewerId: viewerId,
          isGroup: isGroup,
          hasMoreOlder: msgState.hasMoreOlder,
          loading: msgState.loading,
          loadingOlder: msgState.loadingOlder,
          highlightedMessageId: msgState.highlightedMessageId,
          highlightPulseEpoch: msgState.highlightPulseEpoch,
          // The composer sits on the keyboard or on the nav bar, whichever is
          // higher (KeyboardLift), never on both: adding them left a nav-bar
          // gap under the newest message while typing. 72 is the plain
          // composer's clearance; a taller one (reply dock, lines) pushes it.
          // The composer's measured height already includes its own bottom
          // padding (the nav bar when the keyboard is down): take that out
          // so the nav bar is not counted twice.
          bottomClearance: bottomInset + math.max(72.0, composer - bottomInset + 12),
          topClearance: topClearance,
          swipeEnabled: canSend,
          online: online,
          typingFirstName: typing.firstName,
          typingCount: typing.count,
          joinActivity: joinActivity,
          onReviewJoinRequests: isReviewer ? onReviewJoinRequests : null,
          matchingMessageIds: matchingIds,
          onLoadOlder: controller.loadOlder,
          onNearBottomChanged: (near) =>
              controller.markSeenIfEligible(isNearBottom: near),
          onReply: controller.setReplyingTo,
          onUnsend: controller.unsendMessage,
          onDeleteForMe: controller.deleteMessageForMe,
          onRetry: controller.retryMessage,
          onCancelUpload: controller.cancelUpload,
          onJumpToMessage: (id) => unawaited(() async {
            final alreadyLoaded = msgState.messages.any((m) => m.id == id);
            if (alreadyLoaded) {
              await listKey.currentState?.scrollToMessage(id);
            }
            final ok = await controller.jumpToMessage(id);
            if (ok && !alreadyLoaded) {
              await listKey.currentState?.scrollToMessage(id);
            }
          }()),
          onOpenMedia: (msg) => onOpenMedia(msgState.messages, msg),
          onTapSender: isGroup
              ? (msg) {
                  for (final m in groupMembers) {
                    if (m.userId == msg.senderId && m.username.isNotEmpty) {
                      unawaited(
                        context.openPage<void>(
                          Routes.userProfile(m.username),
                          effect: PageEffect.slide,
                        ),
                      );
                      return;
                    }
                  }
                }
              : null,
      ),),
    );
  }
}

class _ChatInputSlot extends ConsumerWidget {
  const _ChatInputSlot({
    required this.target,
    required this.voiceKey,
    required this.resolvedConversationId,
    required this.isGroup,
    required this.canSend,
    required this.disabledReason,
    required this.isBlockedByMe,
    required this.blockedUserId,
    required this.blockedUserName,
    required this.request,
    required this.viewerId,
    required this.groupMembers,
  });

  final ChatTarget target;
  final String voiceKey;
  final String resolvedConversationId;
  final bool isGroup;
  final bool canSend;
  final String? disabledReason;
  final bool isBlockedByMe;
  final String? blockedUserId;
  final String? blockedUserName;
  final ({VoidCallback onAccept, VoidCallback onDelete})? request;
  final String? viewerId;
  final List<GroupMemberDetail> groupMembers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final replyingTo = ref.watch(
      chatControllerProvider(target).select((s) => s.replyingTo),
    );
    final controller = ref.read(chatControllerProvider(target).notifier);

    return ChatInputBar(
      conversationKey: voiceKey,
      resolvedConversationId: resolvedConversationId,
      isGroup: isGroup,
      canSend: canSend,
      disabledReason: disabledReason,
      isBlockedByMe: isBlockedByMe,
      blockedUserId: blockedUserId,
      blockedUserName: blockedUserName,
      onAcceptRequest: request?.onAccept,
      onDeleteRequest: request?.onDelete,
      replyingTo: replyingTo,
      viewerId: viewerId,
      groupMembers: groupMembers,
      onDismissReply: controller.clearReplyingTo,
      onSendText: (text, mentions) => controller.sendText(
        text,
        mentions: mentions,
      ),
      onSendMedia: controller.sendMediaBytes,
      onSendVoice: () async {
        final take = await ref
            .read(voiceNoteControllerProvider(voiceKey).notifier)
            .finishForSend();
        if (take != null) {
          await controller.sendVoiceTake(take);
        }
      },
    );
  }
}

class _ChatFindBar extends ConsumerWidget {
  const _ChatFindBar({
    required this.target,
    required this.controller,
    required this.focusNode,
    required this.query,
    required this.cursor,
    required this.computeMatches,
    required this.onChanged,
    required this.onPrev,
    required this.onNext,
    required this.onClose,
  });

  final ChatTarget target;
  final TextEditingController controller;
  final FocusNode focusNode;
  final String query;
  final int cursor;
  final List<String> Function(List<ChatMessage> messages, String query)
      computeMatches;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final messages = ref.watch(
      chatControllerProvider(target).select((s) => s.messages),
    );
    final matches = computeMatches(messages, query);
    final total = matches.length;
    final displayNum = total == 0 ? 0 : cursor.clamp(0, total - 1) + 1;

    return Container(
      height: 48,
      padding: EdgeInsets.fromLTRB(
        12 + padding.left,
        6,
        10 + padding.right,
        6,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceScreenCompact,
        border: Border(bottom: BorderSide(color: colors.borderLight)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openKeyboard(focusNode),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: colors.borderLight),
                ),
                alignment: Alignment.centerLeft,
                child: Row(
                  children: [
                    MeetifyyIcon(
                      MeetifyyIcons.search,
                      size: 15,
                      color: colors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          if (query.isEmpty)
                            IgnorePointer(
                              child: Text(
                                'Find in chat…',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          EditableText(
                            controller: controller,
                            focusNode: focusNode,
                            maxLines: 1,
                            onChanged: onChanged,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              color: colors.textMain,
                            ),
                            cursorColor: colors.primaryInk,
                            backgroundCursorColor: colors.primaryInk,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$displayNum of $total',
            style: MeetifyyFonts.interStyle(
              size: 12,
              weight: FontWeight.w500,
              color: colors.textMuted,
            ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          const SizedBox(width: 4),
          Pressable(
            onTap: total > 0 && cursor + 1 < total ? onPrev : null,
            semanticLabel: 'Previous match',
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: MeetifyyIcon(
                MeetifyyIcons.chevronUp,
                size: 18,
                color: total > 0 && cursor + 1 < total
                    ? colors.textMain
                    : colors.textLight,
              ),
            ),
          ),
          Pressable(
            onTap: total > 0 && cursor > 0 ? onNext : null,
            semanticLabel: 'Next match',
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: MeetifyyIcon(
                MeetifyyIcons.chevronDown,
                size: 18,
                color: total > 0 && cursor > 0
                    ? colors.textMain
                    : colors.textLight,
              ),
            ),
          ),
          Pressable(
            onTap: onClose,
            semanticLabel: 'Close search',
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: MeetifyyIcon(
                MeetifyyIcons.x,
                size: 17,
                color: colors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Reports its child's height after layout (once per change).
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureHeight(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderMeasureHeight renderObject,
  ) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _lastHeight;

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if (_lastHeight == null || (_lastHeight! - h).abs() > 0.5) {
      _lastHeight = h;
      WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(h));
    }
  }
}

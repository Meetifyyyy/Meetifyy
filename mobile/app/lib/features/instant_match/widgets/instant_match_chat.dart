import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/instant_match_chat_controller.dart';
import '../application/instant_match_controller.dart';
import '../domain/conversation_starters.dart';
import '../domain/match_constants.dart';
import '../domain/unread_rules.dart';
import 'art/im_icons.dart';
import '../../../app/router/transitions/meetifyy_page.dart';

/// Full-screen Instant Match ephemeral chat overlay (`InstantMatchChat.jsx` +
/// `InstantMatchChatSurface.jsx`).
class InstantMatchChatOverlay extends ConsumerStatefulWidget {
  const InstantMatchChatOverlay({super.key, required this.router});

  final GoRouter router;

  @override
  ConsumerState<InstantMatchChatOverlay> createState() =>
      _InstantMatchChatOverlayState();
}

class _InstantMatchChatOverlayState
    extends ConsumerState<InstantMatchChatOverlay> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _countdownTimer;
  bool _countdownFired = false;
  int _lastMsgCount = 0;

  @override
  void initState() {
    super.initState();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final chat = ref.read(instantMatchProvider).chat;
      final exp = chat?.expiresAtMs;
      if (chat?.isActive == true && exp != null) {
        final left = exp - DateTime.now().millisecondsSinceEpoch;
        if (left <= 0 && !_countdownFired) {
          _countdownFired = true;
          unawaited(ref.read(instantMatchProvider.notifier).refreshChatState());
        }
      }
      // Only the open chat's countdown needs it: closed, this drew a frame a
      // second on every screen.
      if (ref.read(instantMatchProvider).chatOverlayOpen) setState(() {});
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _openPartnerProfile(String username) {
    if (username.isEmpty) return;
    // Push profile before closing overlay so Home never flashes between them.
    unawaited(widget.router.openPage(Routes.userProfile(username), effect: PageEffect.none));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(instantMatchProvider.notifier).closeMatchChat();
      }
    });
  }

  Future<void> _send(String convId, {String? overrideText}) async {
    final text = (overrideText ?? _input.text).trim();
    if (text.isEmpty) return;
    if (overrideText == null) {
      _input.clear();
      setState(() {});
    }
    final ctrl = ref.read(instantMatchChatViewProvider(convId).notifier);
    ctrl.emitTyping(false);
    final ok = await ctrl.send(text);
    if (!ok && overrideText == null && mounted && _input.text.isEmpty) {
      _input.text = text;
      _input.selection = TextSelection.collapsed(offset: text.length);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final im = ref.watch(instantMatchProvider);
    if (!im.chatOverlayOpen) return const SizedBox.shrink();

    final chat = im.chat;
    final convId = chat?.conversationId ?? im.recentMatch?.chatId ?? '';
    final viewState = ref.watch(instantMatchChatViewProvider(convId));
    final meId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final partner = im.matchedPartner;
    final colors = context.colors;

    if (viewState.messages.length > _lastMsgCount) {
      _lastMsgCount = viewState.messages.length;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }

    final isActive = chat?.isActive ?? true;
    final activityId = chat?.activity ?? im.recentMatch?.activity ?? 'chat';
    final actSpec = getMatchActivity(activityId);
    final exp = chat?.expiresAtMs ?? im.recentMatch?.expiresAtMs;
    final remaining = exp == null
        ? const Duration(hours: 24)
        : Duration(milliseconds: exp - DateTime.now().millisecondsSinceEpoch);

    final topInset = MediaQuery.viewPaddingOf(context).top;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final starters = getConversationStarters(activityId);

    // Outside the navigator there is no overlay for the text field's cursor
    // handles and paste menu.
    return Overlay.wrap(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            ref.read(instantMatchProvider.notifier).closeMatchChat();
          }
        },
        child: ColoredBox(
          color: colors.bgWhite,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header.
              Container(
                padding: EdgeInsets.fromLTRB(12, topInset + 8, 12, 10),
                decoration: BoxDecoration(
                  color: colors.bgWhite,
                  border: Border(bottom: BorderSide(color: colors.borderLight)),
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: () => ref
                          .read(instantMatchProvider.notifier)
                          .closeMatchChat(),
                      semanticLabel: 'Close Instant Match chat',
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 22,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Pressable(
                        onTap: (partner != null && partner.username.isNotEmpty)
                            ? () => _openPartnerProfile(partner.username)
                            : null,
                        semanticLabel:
                            'Open ${partner?.displayName ?? 'match'} profile',
                        child: Row(
                          children: [
                            UserAvatar(
                              avatar: partner?.avatar,
                              name: partner?.displayName ?? 'Match',
                              size: 40,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    partner?.displayName ?? 'Your match',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MeetifyyFonts.interStyle(
                                      size: 15.5,
                                      weight: FontWeight.w700,
                                      color: colors.textMain,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Row(
                                    children: [
                                      MatchMark(size: 12, color: colors.primaryInk),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          isActive
                                              ? 'Instant Match · ${formatMatchRemaining(remaining)} left'
                                              : 'Instant Match · Ended',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: MeetifyyFonts.interStyle(
                                            size: 12,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Reason strip: "You both wanted to {verb}".
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  border: Border(bottom: BorderSide(color: colors.borderLight)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: actSpec.wash(dark: colors.isDark),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: ImActivityIcon(
                        activityId: actSpec.id,
                        size: 14,
                        color: actSpec.ink(dark: colors.isDark),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'You both wanted to ${actSpec.verb}',
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          weight: FontWeight.w600,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Messages list.
              Expanded(
                child: viewState.loading && viewState.messages.isEmpty
                    ? const Center(child: MeetifyySpinner(size: 24))
                    : viewState.messages.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'Say hi to ${partner?.firstName ?? 'your match'}!',
                                style: MeetifyyFonts.interStyle(
                                  size: 14.5,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                            itemCount: viewState.messages.length +
                                (viewState.partnerTyping ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (viewState.partnerTyping &&
                                  index == viewState.messages.length) {
                                return Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      '${partner?.firstName ?? 'Match'} is typing…',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.2,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                );
                              }
                              final msg = viewState.messages[index];
                              final isSelf =
                                  meId != null && msg.senderId == meId;
                              return Align(
                                alignment: isSelf
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Opacity(
                                  opacity: msg.pending ? 0.6 : 1.0,
                                  child: Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 13,
                                      vertical: 9,
                                    ),
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.sizeOf(context).width * 0.74,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelf
                                          ? colors.primary
                                          : colors.bgSoft,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Text(
                                      msg.text,
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.5,
                                        height: 1.38,
                                        color: isSelf
                                            ? const Color(0xFFFFFFFF)
                                            : colors.textMain,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
              ),

              // Starters strip (when active & < 3 real messages).
              if (isActive && viewState.showStarters)
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  decoration: BoxDecoration(
                    color: colors.bgWhite,
                    border: Border(top: BorderSide(color: colors.borderLight)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Not sure how to start?',
                            style: MeetifyyFonts.interStyle(
                              size: 12.2,
                              weight: FontWeight.w600,
                              color: colors.textMuted,
                            ),
                          ),
                          const Spacer(),
                          Pressable(
                            onTap: () => ref
                                .read(
                                  instantMatchChatViewProvider(convId).notifier,
                                )
                                .dismissStarters(),
                            semanticLabel: 'Hide starters',
                            child: Text(
                              'Hide',
                              style: MeetifyyFonts.interStyle(
                                size: 12.2,
                                weight: FontWeight.w600,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: starters.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            final prompt = starters[index];
                            return Pressable(
                              onTap: () {
                                ref
                                    .read(
                                      instantMatchChatViewProvider(convId)
                                          .notifier,
                                    )
                                    .dismissStarters();
                                unawaited(_send(convId, overrideText: prompt));
                              },
                              semanticLabel: prompt,
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: colors.bgSoft,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: colors.borderLight),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  prompt,
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.5,
                                    weight: FontWeight.w600,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),

              // Bottom composer OR ended card (lifts smoothly with keyboard).
              KeyboardPadding(
                base: bottomInset,
                child: isActive
                    ? Container(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                        decoration: BoxDecoration(
                          color: colors.bgWhite,
                          border: Border(
                            top: BorderSide(color: colors.borderLight),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: FieldTapArea(focusNode: _focus, child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.bgSoft,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: colors.borderLight),
                                ),
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (_input.text.isEmpty)
                                      IgnorePointer(
                                        child: Text(
                                          'Message ${partner?.firstName ?? 'your match'}…',
                                          style: MeetifyyFonts.interStyle(
                                            size: 14.5,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ),
                                    EditableText(
                                      controller: _input,
                                      focusNode: _focus,
                                      minLines: 1,
                                      maxLines: 4,
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.5,
                                        color: colors.textMain,
                                      ),
                                      cursorColor: colors.primaryInk,
                                      backgroundCursorColor: colors.bgSoft,
                                      selectionControls:
                                          materialTextSelectionHandleControls,
                                      contextMenuBuilder: (ctx, editable) =>
                                          AdaptiveTextSelectionToolbar
                                              .editableText(
                                        editableTextState: editable,
                                      ),
                                      onChanged: (v) {
                                        setState(() {});
                                        ref
                                            .read(
                                              instantMatchChatViewProvider(convId)
                                                  .notifier,
                                            )
                                            .emitTyping(v.trim().isNotEmpty);
                                      },
                                      onSubmitted: (_) =>
                                          unawaited(_send(convId)),
                                    ),
                                  ],
                                ),
                              )),
                            ),
                            const SizedBox(width: 8),
                            Pressable(
                              onTap: _input.text.trim().isEmpty
                                  ? null
                                  : () => unawaited(_send(convId)),
                              semanticLabel: 'Send message',
                              child: Opacity(
                                opacity: _input.text.trim().isEmpty ? 0.45 : 1.0,
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: colors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: const MeetifyyIcon(
                                    MeetifyyIcons.send,
                                    size: 17,
                                    color: Color(0xFFFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          border: Border(
                            top: BorderSide(color: colors.borderLight),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              chat?.endReason == InstantMatchEndReason.theyLeft
                                  ? 'The other student left this match.'
                                  : 'This Instant Match has ended.',
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13.5,
                                color: colors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ActionButton(
                              label: 'Find someone new',
                              tone: ActionButtonTone.primary,
                              onPressed: () => unawaited(
                                ref
                                    .read(instantMatchProvider.notifier)
                                    .leaveMatch(alreadyEnded: true),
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

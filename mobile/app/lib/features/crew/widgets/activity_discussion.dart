import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/activity_discussion_controller.dart';

const int _maxDiscussionLength = 200;

/// Inline dark-glass discussion thread on `/crew/:id` (`ActivityDiscussion.jsx`).
class ActivityDiscussionCard extends ConsumerStatefulWidget {
  const ActivityDiscussionCard({
    super.key,
    required this.activityId,
    required this.canPost,
    required this.closedReason,
    required this.onUserTap,
  });

  final String activityId;
  final bool canPost;
  final String closedReason;
  final ValueChanged<String> onUserTap;

  @override
  ConsumerState<ActivityDiscussionCard> createState() =>
      _ActivityDiscussionCardState();
}

class _ActivityDiscussionCardState
    extends ConsumerState<ActivityDiscussionCard> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _scroll = ScrollController();
  int _lastCount = 0;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _maybeAutoScroll(int newCount) {
    if (newCount <= _lastCount) {
      _lastCount = newCount;
      return;
    }
    final wasEmpty = _lastCount == 0;
    _lastCount = newCount;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final nearBottom = pos.maxScrollExtent - pos.pixels <= 80;
      if (wasEmpty || nearBottom) {
        _scroll.jumpTo(pos.maxScrollExtent);
      }
    });
  }

  Future<void> _loadEarlierPreservingAnchor() async {
    final prevMax = _scroll.hasClients ? _scroll.position.maxScrollExtent : 0.0;
    final prevOffset = _scroll.hasClients ? _scroll.offset : 0.0;
    await ref
        .read(activityDiscussionProvider(widget.activityId).notifier)
        .loadEarlier();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final delta = _scroll.position.maxScrollExtent - prevMax;
      if (delta > 0) {
        _scroll.jumpTo(
          (prevOffset + delta).clamp(0.0, _scroll.position.maxScrollExtent),
        );
      }
    });
  }

  Future<void> _submit() async {
    final draft = _input.text.trim();
    if (draft.isEmpty) return;
    _input.clear();
    setState(() {});
    final ok = await ref
        .read(activityDiscussionProvider(widget.activityId).notifier)
        .send(draft);
    if (!ok && mounted && _input.text.isEmpty) {
      _input.text = draft;
      _input.selection = TextSelection.collapsed(offset: draft.length);
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(activityDiscussionProvider(widget.activityId));
    final meId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _maybeAutoScroll(state.messages.length);

    final atLimit = _input.text.length >= _maxDiscussionLength;

    return Container(
      height: 380,
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color.fromRGBO(255, 255, 255, 0.09),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                const MeetifyyIcon(
                  MeetifyyIcons.messageCircle,
                  size: 18,
                  color: Color(0xFF818CF8),
                ),
                const SizedBox(width: 8),
                Text(
                  'Discussion',
                  style: MeetifyyFonts.interStyle(
                    size: 15.5,
                    weight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ],
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Color.fromRGBO(255, 255, 255, 0.08)),
              ),
            ),
            child: SizedBox(height: 1),
          ),
          Expanded(
            child: state.loading && state.messages.isEmpty
                ? const Center(child: MeetifyySpinner(size: 22))
                : state.messages.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            'No messages yet. Say hello to the crew!',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              color: const Color.fromRGBO(255, 255, 255, 0.55),
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        itemCount:
                            state.messages.length + (state.hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (state.hasMore && index == 0) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Center(
                                child: Pressable(
                                  onTap: state.loadingEarlier
                                      ? null
                                      : _loadEarlierPreservingAnchor,
                                  semanticLabel: 'Load earlier messages',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.08,
                                      ),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Opacity(
                                          opacity:
                                              state.loadingEarlier ? 0.0 : 1.0,
                                          child: Text(
                                            'Load earlier messages',
                                            style: MeetifyyFonts.interStyle(
                                              size: 12.2,
                                              weight: FontWeight.w600,
                                              color: const Color.fromRGBO(
                                                255,
                                                255,
                                                255,
                                                0.82,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (state.loadingEarlier)
                                          const MeetifyySpinner(size: 14),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }
                          final msgIndex = state.hasMore ? index - 1 : index;
                          final msg = state.messages[msgIndex];
                          final isSelf = meId != null && msg.userId == meId;
                          return _DiscussionBubble(
                            message: msg,
                            isSelf: isSelf,
                            onUserTap: widget.onUserTap,
                          );
                        },
                      ),
          ),
          if (state.sendError != null)
            Pressable(
              onTap: () => unawaited(_submit()),
              semanticLabel: 'Retry sending discussion message',
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                color: const Color.fromRGBO(239, 68, 68, 0.14),
                child: Text(
                  state.sendError!,
                  style: MeetifyyFonts.interStyle(
                    size: 12.2,
                    weight: FontWeight.w500,
                    color: const Color(0xFFFCA5A5),
                  ),
                ),
              ),
            ),
          if (widget.canPost)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Color.fromRGBO(255, 255, 255, 0.08)),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (atLimit)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        'Text limit reached',
                        style: MeetifyyFonts.interStyle(
                          size: 11.5,
                          weight: FontWeight.w600,
                          color: const Color(0xFFFCD34D),
                        ),
                      ),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: FieldTapArea(focusNode: _focus, child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: const Color.fromRGBO(255, 255, 255, 0.07),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color.fromRGBO(255, 255, 255, 0.10),
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              if (_input.text.isEmpty)
                                IgnorePointer(
                                  child: Text(
                                    'Write a message…',
                                    style: MeetifyyFonts.interStyle(
                                      size: 14,
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.45,
                                      ),
                                    ),
                                  ),
                                ),
                              EditableText(
                                controller: _input,
                                focusNode: _focus,
                                style: MeetifyyFonts.interStyle(
                                  size: 14,
                                  color: const Color(0xFFFFFFFF),
                                ),
                                cursorColor: const Color(0xFF818CF8),
                                backgroundCursorColor: const Color(0xFF312E81),
                                maxLines: 3,
                                minLines: 1,
                                inputFormatters: [
                                  LengthLimitingTextInputFormatter(
                                    _maxDiscussionLength,
                                  ),
                                ],
                                selectionControls:
                                    materialTextSelectionHandleControls,
                                contextMenuBuilder: (ctx, state) =>
                                    AdaptiveTextSelectionToolbar.editableText(
                                  editableTextState: state,
                                ),
                                onChanged: (_) {
                                  ref
                                      .read(
                                        activityDiscussionProvider(
                                          widget.activityId,
                                        ).notifier,
                                      )
                                      .clearSendError();
                                  setState(() {});
                                },
                                onSubmitted: (_) => unawaited(_submit()),
                              ),
                            ],
                          ),
                        )),
                      ),
                      const SizedBox(width: 8),
                      Pressable(
                        onTap: _input.text.trim().isEmpty || state.sending
                            ? null
                            : _submit,
                        semanticLabel: 'Send discussion message',
                        child: Opacity(
                          opacity: _input.text.trim().isEmpty || state.sending
                              ? 0.45
                              : 1.0,
                          child: Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              gradient: cssLinearGradient(
                                135,
                                const [Color(0xFF6366F1), Color(0xFF4F46E5)],
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: const MeetifyyIcon(
                              MeetifyyIcons.send,
                              size: 16,
                              color: Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Color.fromRGBO(255, 255, 255, 0.08)),
                ),
              ),
              child: Text(
                widget.closedReason,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 12.8,
                  color: const Color.fromRGBO(255, 255, 255, 0.62),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DiscussionBubble extends StatelessWidget {
  const _DiscussionBubble({
    required this.message,
    required this.isSelf,
    required this.onUserTap,
  });

  final ActivityDiscussionMessage message;
  final bool isSelf;
  final ValueChanged<String> onUserTap;

  @override
  Widget build(BuildContext context) {
    final timeStr = formatTimeAgo(message.createdAt.toIso8601String());
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: isSelf ? null : const Color.fromRGBO(255, 255, 255, 0.09),
        gradient: isSelf
            ? cssLinearGradient(
                135,
                const [Color(0xFF6366F1), Color(0xFF4F46E5)],
              )
            : null,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        message.text,
        style: MeetifyyFonts.interStyle(
          size: 13.8,
          height: 1.4,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    );

    return Opacity(
      opacity: message.isPending ? 0.6 : 1.0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          mainAxisAlignment:
              isSelf ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!isSelf) ...[
              Pressable(
                onTap: message.user.profileAvailable &&
                        message.user.username.isNotEmpty
                    ? () => onUserTap(message.user.username)
                    : null,
                semanticLabel: message.user.shownName,
                child: UserAvatar(
                  avatar: message.user.avatar,
                  name: message.user.shownName,
                  size: 28,
                ),
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment:
                    isSelf ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          isSelf ? 'You' : message.user.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 11.5,
                            weight: FontWeight.w600,
                            color: const Color.fromRGBO(255, 255, 255, 0.72),
                          ),
                        ),
                      ),
                      if (!isSelf && message.user.isCampusRep) ...[
                        const SizedBox(width: 4),
                        const CollegeRepresentativeBadge(size: CollegeRepresentativeBadge.sm),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        timeStr,
                        style: MeetifyyFonts.interStyle(
                          size: 10.8,
                          color: const Color.fromRGBO(255, 255, 255, 0.45),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  bubble,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

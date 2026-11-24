import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/invitable_people_controller.dart';

/// Host invite modal (`InviteFriendsModal.jsx` + `ActivityCreatedModal`).
///
/// Works both for an existing [activityId] and during optimistic post-publish
/// creation (by awaiting [pendingActivityFuture] before calling `invite`).
Future<bool> showInviteFriendsSheet({
  required BuildContext context,
  String? activityId,
  Future<CrewActivity?>? pendingActivityFuture,
  String title = 'Invite Friends',
}) async {
  var sending = false;
  final result = await showDragSheet<bool>(
    context: context,
    semanticLabel: title,
    canDismiss: () => !sending,
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(18, 12, 18, 0),
      bottomPadding: 18,
    ),
    builder: (ctx) => _InviteFriendsBody(
      activityId: activityId,
      pendingActivityFuture: pendingActivityFuture,
      title: title,
      onSendingChanged: (v) => sending = v,
    ),
  );
  return result == true;
}

class _InviteFriendsBody extends ConsumerStatefulWidget {
  const _InviteFriendsBody({
    required this.activityId,
    required this.pendingActivityFuture,
    required this.title,
    required this.onSendingChanged,
  });

  final String? activityId;
  final Future<CrewActivity?>? pendingActivityFuture;
  final String title;
  final ValueChanged<bool> onSendingChanged;

  @override
  ConsumerState<_InviteFriendsBody> createState() => _InviteFriendsBodyState();
}

class _InviteFriendsBodyState extends ConsumerState<_InviteFriendsBody> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode();
  final Set<String> _selected = <String>{};
  Timer? _debounce;
  bool _sending = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      unawaited(
        ref
            .read(invitablePeopleProvider(widget.activityId).notifier)
            .load(query: value),
      );
    });
  }

  String? _statusLabel(ActivityInvitationStatusEntry? entry) {
    if (entry == null) return null;
    return switch (entry.status) {
      'MEMBER' || 'ACCEPTED' => 'Joined',
      'PENDING' => 'Invited',
      'COOLDOWN' => 'Declined',
      _ => null,
    };
  }

  Future<void> _sendInvites() async {
    if (_selected.isEmpty || _sending) return;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    setState(() => _sending = true);
    widget.onSendingChanged(true);
    try {
      var targetId = widget.activityId;
      if ((targetId == null || targetId.isEmpty) &&
          widget.pendingActivityFuture != null) {
        final created = await widget.pendingActivityFuture;
        targetId = created?.id;
      }
      if (targetId == null || targetId.isEmpty) {
        if (mounted) {
          ref.read(toastsProvider).error("Couldn't send invites.");
        }
        return;
      }
      await ref
          .read(apiProvider)
          .activities
          .invite(targetId, _selected.toList(growable: false));
      if (!mounted) return;
      if (widget.activityId != null) {
        ref.read(toastsProvider).success(
              _selected.length == 1
                  ? 'Invitation sent'
                  : '${_selected.length} invitations sent',
            );
      }
      DragSheet.of(context).close(true);
    } on HttpFailure catch (err) {
      if (mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : "Couldn't send invites.",
            );
      }
    } on Object {
      if (mounted) {
        ref.read(toastsProvider).error("Couldn't send invites.");
      }
    } finally {
      widget.onSendingChanged(false);
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final state = ref.watch(invitablePeopleProvider(widget.activityId));

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.64,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: MeetifyyFonts.interStyle(
                    size: 18,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ),
              Pressable(
                onTap: _sending ? null : () => DragSheet.of(context).close(false),
                semanticLabel: 'Close',
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.x,
                    size: 16,
                    color: colors.textMuted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.borderLight),
            ),
            child: Row(
              children: [
                MeetifyyIcon(
                  MeetifyyIcons.search,
                  size: 16,
                  color: colors.textMuted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      if (_search.text.isEmpty)
                        IgnorePointer(
                          child: Text(
                            'Search friends…',
                            style: MeetifyyFonts.interStyle(
                              size: 14,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      EditableText(
                        controller: _search,
                        focusNode: _focus,
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          color: colors.textMain,
                        ),
                        cursorColor: colors.primary,
                        backgroundCursorColor: colors.bgSoft,
                        selectionControls: materialTextSelectionHandleControls,
                        contextMenuBuilder: (ctx, editable) =>
                            AdaptiveTextSelectionToolbar.editableText(
                          editableTextState: editable,
                        ),
                        onChanged: (v) {
                          setState(() {});
                          _onQueryChanged(v);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: state.loading && state.people.isEmpty
                ? const Center(child: MeetifyySpinner(size: 24))
                : state.people.isEmpty
                    ? Center(
                        child: Text(
                          'No friends found to invite.',
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            color: colors.textMuted,
                          ),
                        ),
                      )
                    : GridView.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 14,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.85,
                        ),
                        itemCount: state.people.length,
                        itemBuilder: (context, index) {
                          final p = state.people[index];
                          final lockLabel = _statusLabel(state.statuses[p.id]);
                          final disabled = lockLabel != null || _sending;
                          final picked = _selected.contains(p.id);
                          return Opacity(
                            opacity: lockLabel != null ? 0.52 : 1.0,
                            child: Pressable(
                              onTap: disabled
                                  ? null
                                  : () => setState(() {
                                        if (picked) {
                                          _selected.remove(p.id);
                                        } else {
                                          _selected.add(p.id);
                                        }
                                      }),
                              semanticLabel: p.shownName,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: picked
                                                ? colors.primary
                                                : const Color(0x00000000),
                                            width: 2.5,
                                          ),
                                        ),
                                        child: UserAvatar(
                                          avatar: p.avatar,
                                          name: p.shownName,
                                          size: 56,
                                        ),
                                      ),
                                      if (picked)
                                        Positioned(
                                          right: 0,
                                          bottom: 0,
                                          child: Container(
                                            width: 22,
                                            height: 22,
                                            decoration: BoxDecoration(
                                              color: colors.primary,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: colors.bgWhite,
                                                width: 2,
                                              ),
                                            ),
                                            alignment: Alignment.center,
                                            child: const MeetifyyIcon(
                                              MeetifyyIcons.check,
                                              size: 12,
                                              color: Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    p.shownName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: MeetifyyFonts.interStyle(
                                      size: 12.5,
                                      weight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                  if (lockLabel != null)
                                    Text(
                                      lockLabel,
                                      maxLines: 1,
                                      style: MeetifyyFonts.interStyle(
                                        size: 11,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
          const SizedBox(height: 12),
          ActionButton(
            label: _sending
                ? 'Sending…'
                : (_selected.isEmpty ? 'Invite' : 'Invite ${_selected.length}'),
            tone: ActionButtonTone.primary,
            onPressed: _selected.isEmpty || _sending ? null : _sendInvites,
          ),
        ],
      ),
    );
  }
}

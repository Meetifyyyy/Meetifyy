import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/share/share_picker.dart';
import '../application/invitable_people_controller.dart';

/// Host invite modal (`InviteFriendsModal.jsx` + `ActivityCreatedModal`): the
/// share sheet's frame with a title, pick people, then one Invite button.
///
/// Works both for an existing [activityId] and during optimistic post-publish
/// creation (by awaiting [pendingActivityFuture] before calling `invite`).
Future<bool> showInviteFriendsSheet({
  required BuildContext context,
  String? activityId,
  Future<CrewActivity?>? pendingActivityFuture,
  String title = 'Invite friends',
}) async {
  var sending = false;
  final result = await showSharePickerSheet<bool>(
    context: context,
    semanticLabel: title,
    // Closing while the invitations go out would drop the result.
    canDismiss: () => !sending,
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
  bool _failed = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onQueryChanged(String value) {
    setState(() {});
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

  /// What shows under someone who cannot be picked, by invitation status.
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
    setState(() {
      _sending = true;
      _failed = false;
    });
    widget.onSendingChanged(true);
    try {
      var targetId = widget.activityId;
      if ((targetId == null || targetId.isEmpty) &&
          widget.pendingActivityFuture != null) {
        final created = await widget.pendingActivityFuture;
        targetId = created?.id;
      }
      if (targetId == null || targetId.isEmpty) {
        if (mounted) setState(() => _failed = true);
        return;
      }
      final results = await ref
          .read(apiProvider)
          .activities
          .invite(targetId, _selected.toList(growable: false));
      if (!mounted) return;
      if (widget.activityId != null) {
        // Refused since the list was loaded: say so instead of "sent".
        final skipped = [for (final r in results) if (r.status != 'INVITED') r];
        final sent = results.length - skipped.length;
        if (skipped.isNotEmpty && sent == 0) {
          ref.read(toastsProvider).notice(
                skipped.first.message ?? "Couldn't send the invitation",
              );
        } else if (skipped.isNotEmpty) {
          ref.read(toastsProvider).success(
                '$sent invite${sent == 1 ? '' : 's'} sent, ${skipped.length} skipped',
              );
        } else {
          ref.read(toastsProvider).success(
                sent == 1 ? 'Invitation sent' : '$sent invitations sent',
              );
        }
      }
      DragSheet.of(context).close(true);
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      widget.onSendingChanged(false);
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(invitablePeopleProvider(widget.activityId));
    final term = _search.text.trim();
    // A status can arrive after someone was picked; they drop out of the pick.
    final picked = {
      if (!state.statusesUnknown)
        for (final id in _selected)
          if (_statusLabel(state.statuses[id]) == null) id,
    };

    final people = [
      for (final p in state.people)
        SharePickerPerson(
          key: p.id,
          label: p.shownName,
          avatar: p.avatar,
          stateLabel: _statusLabel(state.statuses[p.id]) ?? p.closedLabel,
          // Unknown statuses block picking: someone already in could be
          // picked again (InviteFriendsModal.jsx `statusUnknown`).
          disabled: p.closedLabel != null || state.statusesUnknown || _statusLabel(state.statuses[p.id]) != null,
        ),
    ];

    final Widget message;
    if (state.loading && state.people.isEmpty) {
      message = const SharePickerMessage('Loading…');
    } else if (state.error != null && state.people.isEmpty) {
      message = SharePickerMessage(
        'Couldn’t load people.',
        action: SharePickerLink(
          label: 'Retry',
          onTap: () => unawaited(
            ref.read(invitablePeopleProvider(widget.activityId).notifier).load(query: term),
          ),
        ),
      );
    } else {
      message = SharePickerMessage(
        term.isNotEmpty ? 'No matching people.' : 'People you follow or chat with appear here.',
      );
    }

    return SharePickerFrame(
      title: widget.title,
      onClose: _sending ? null : () => DragSheet.of(context).close(false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SharePickerSearch(
            controller: _search,
            focusNode: _focus,
            semanticLabel: 'Search people',
            onChanged: _onQueryChanged,
          ),
          Expanded(
            child: SharePickerGrid(
              people: people,
              selected: picked,
              busy: _sending,
              message: message,
              onToggle: (p) => setState(() {
                _failed = false;
                if (!_selected.remove(p.key)) _selected.add(p.key);
              }),
            ),
          ),
          if (picked.isNotEmpty || _failed || state.statusesUnknown)
            SharePickerFooter(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (state.statusesUnknown)
                    SharePickerNotice(
                      'Couldn’t check who is already in.',
                      action: SharePickerLink(
                        label: 'Retry',
                        onTap: () => unawaited(
                          ref.read(invitablePeopleProvider(widget.activityId).notifier).retryStatuses(),
                        ),
                      ),
                    ),
                  if (_failed) const SharePickerNotice('Couldn’t send the invitations. Try again.'),
                  if (picked.isNotEmpty)
                    SharePickerSendButton(
                      label: _sending ? 'Inviting…' : (picked.length == 1 ? 'Invite' : 'Invite ${picked.length}'),
                      onTap: _sending ? null : () => unawaited(_sendInvites()),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

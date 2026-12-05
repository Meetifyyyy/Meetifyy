import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/share/share_picker.dart';
import '../application/conversations_controller.dart';
import '../application/open_direct_message.dart';

/// Opens the Forward sheet (`ShareSheet.jsx` with `forward`): the share
/// sheet's picker with no row of destinations outside the app, since a chat
/// attachment has no public link to hand to another app.
Future<void> showForwardSheet(
  BuildContext context, {
  required ChatMessage message,
}) {
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Forward message',
    builder: (context) => SharePickerFrame(
      onClose: () => DragSheet.maybeOf(context)?.close(),
      child: ShareSheetChatsSection(
        message: message,
        onSent: () => DragSheet.maybeOf(context)?.close(),
      ),
    ),
  );
}

/// How long "Sent" shows on the button before the sheet closes itself
/// (`SENT_CLOSE_MS`).
const Duration shareSentCloseDelay = Duration(milliseconds: 900);

/// The chat picker of the share and Forward sheets (`ShareSheet.jsx`): a
/// search, a 4-column grid of chats (and of the people one follows who have no
/// chat yet), and a footer that is the Send button once someone is picked, the
/// [idleFooter] (the share destinations) or [emptySelectionNote] otherwise.
class ShareSheetChatsSection extends ConsumerStatefulWidget {
  const ShareSheetChatsSection({
    super.key,
    this.message,
    this.customText,
    this.customInviteData,
    this.idleFooter,
    this.emptySelectionNote,
    this.onSent,
  });

  final ChatMessage? message;
  final String? customText;
  final Map<String, Object?>? customInviteData;
  final Widget? idleFooter;
  final String? emptySelectionNote;
  final VoidCallback? onSent;

  @override
  ConsumerState<ShareSheetChatsSection> createState() =>
      _ShareSheetChatsSectionState();
}

enum _Delivery { sending, sent, failed }

enum _Phase { idle, sending, sent, failed }

class _ShareSheetChatsSectionState
    extends ConsumerState<ShareSheetChatsSection> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// In the order they were picked.
  final Map<String, ForwardRecipient> _selected = <String, ForwardRecipient>{};
  final Map<String, _Delivery> _delivery = <String, _Delivery>{};

  /// People the viewer follows or chats with: the list before a search.
  List<ConnectionUser> _connections = const <ConnectionUser>[];

  /// Everyone the server found for [_term], unverified people included.
  List<ConnectionUser> _found = const <ConnectionUser>[];
  String _term = '';
  bool _finding = false;
  bool _findFailed = false;
  int _gen = 0;
  Timer? _debounce;
  _Phase _phase = _Phase.idle;
  Timer? _closeTimer;

  /// One id per opening: a retry of the same chat is recognised as a repeat.
  late final String _operationId = newForwardOperationId();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
    unawaited(_loadConnections());
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _debounce?.cancel();
    _focus.removeListener(_onFocus);
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  // While the search has focus the keyboard is up; the row of destinations
  // would ride up above it and take the room the results need.
  void _onFocus() {
    if (mounted) setState(() {});
  }

  Future<void> _loadConnections() async {
    try {
      final list = await ref
          .read(apiProvider)
          .users
          .getConnections(audience: 'message', limit: 100);
      if (mounted) setState(() => _connections = list);
    } on Object {
      // Conversations list alone still works.
    }
  }

  void _onQuery(String value) {
    _debounce?.cancel();
    final term = value.trim();
    if (term == _term) return;
    _gen++;
    setState(() {
      _term = term;
      _found = const <ConnectionUser>[];
      _finding = term.isNotEmpty;
      _findFailed = false;
    });
    if (term.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 250), () => unawaited(_find()));
  }

  Future<void> _find() async {
    final gen = ++_gen;
    setState(() {
      _finding = true;
      _findFailed = false;
    });
    try {
      final list = await ref
          .read(apiProvider)
          .users
          .getConnections(query: _term, audience: 'message', limit: 50);
      if (!mounted || gen != _gen) return;
      setState(() {
        _found = list;
        _finding = false;
      });
    } on Object {
      if (!mounted || gen != _gen) return;
      setState(() {
        _finding = false;
        _findFailed = true;
      });
    }
  }

  void _toggle(SharePickerPerson person, _ShareTarget target) {
    setState(() {
      _phase = _Phase.idle;
      if (_selected.containsKey(person.key)) {
        _selected.remove(person.key);
      } else {
        _selected[person.key] = ForwardRecipient(
          id: target.recipientId,
          isExistingConversation: target.isExistingConversation,
        );
      }
    });
  }

  Future<void> _send() async {
    if (_phase == _Phase.sending || _phase == _Phase.sent) return;
    final pending = [
      for (final e in _selected.entries)
        if (_delivery[e.key] != _Delivery.sent) e,
    ];
    if (pending.isEmpty) return;
    setState(() {
      _phase = _Phase.sending;
      for (final e in pending) {
        _delivery[e.key] = _Delivery.sending;
      }
    });
    final res = await forwardMessageToChats(
      ref,
      recipients: [for (final e in pending) e.value],
      message: widget.message,
      customText: widget.customText,
      customInviteData: widget.customInviteData,
      operationId: _operationId,
      toast: false,
    );
    if (!mounted) return;
    setState(() {
      for (final e in pending) {
        _delivery[e.key] = res.failedIds.contains(e.value.id) ? _Delivery.failed : _Delivery.sent;
      }
      _phase = res.failedIds.isEmpty ? _Phase.sent : _Phase.failed;
    });
    if (res.failedIds.isEmpty) {
      _closeTimer = Timer(shareSentCloseDelay, () => widget.onSent?.call());
    }
  }

  String get _sendLabel {
    switch (_phase) {
      case _Phase.sending:
        return 'Sending…';
      case _Phase.sent:
        return 'Sent';
      case _Phase.failed:
        final failed = _selected.keys.where((k) => _delivery[k] == _Delivery.failed).length;
        return 'Retry $failed ${failed == 1 ? 'chat' : 'chats'}';
      case _Phase.idle:
        return _selected.length == 1 ? 'Send' : 'Send to ${_selected.length}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final convs = ref.watch(conversationsProvider.select((s) => s.items));
    final q = _search.text.trim().toLowerCase();

    final seenPartnerIds = <String>{};
    final targets = <_ShareTarget>[];

    for (final c in convs) {
      if (c.isDraft || !c.canSendMessages || !c.isMember || c.blocked) continue;
      if (!c.isGroup && c.targetUser?.id != null) {
        seenPartnerIds.add(c.targetUser!.id);
      }
      final title = c.displayTitle;
      if (q.isNotEmpty && !title.toLowerCase().contains(q)) continue;
      targets.add(
        _ShareTarget(
          key: 'conv:${c.canonicalId}',
          recipientId: c.canonicalId,
          isExistingConversation: true,
          label: title,
          avatar: c.avatar,
          isGroup: c.isGroup,
        ),
      );
    }

    final me = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    for (final u in [..._connections, ..._found]) {
      if (u.id == me || !seenPartnerIds.add(u.id)) continue;
      // Only a search shows someone who cannot be messaged yet.
      if (q.isEmpty && !u.contactable) continue;
      if (q.isNotEmpty &&
          !u.shownName.toLowerCase().contains(q) &&
          !u.username.toLowerCase().contains(q)) {
        continue;
      }
      targets.add(
        _ShareTarget(
          key: 'user:${u.id}',
          recipientId: u.id,
          isExistingConversation: false,
          label: u.shownName,
          avatar: u.avatar,
          isGroup: false,
          contactable: u.contactable,
        ),
      );
    }

    final byKey = <String, _ShareTarget>{for (final t in targets) t.key: t};
    final people = [
      for (final t in targets)
        SharePickerPerson(
          key: t.key,
          label: t.label,
          avatar: t.avatar,
          group: t.isGroup,
          stateLabel: switch (_delivery[t.key]) {
            // Owner, 2026-12-05: nothing under an avatar once it was sent (the
            // button already says Sent); only a failure is named.
            _Delivery.sent => null,
            _Delivery.failed => 'Not sent',
            _ => t.contactable ? null : sharePickerNotVerified,
          },
          disabled: !t.contactable,
          stateFailed: _delivery[t.key] == _Delivery.failed,
        ),
    ];

    final searching = _focus.hasFocus;
    final note = widget.emptySelectionNote;
    Widget? footer;
    if (_selected.isNotEmpty) {
      footer = SharePickerSendButton(
        label: _sendLabel,
        onTap: _phase == _Phase.sending || _phase == _Phase.sent ? null : () => unawaited(_send()),
      );
    } else if (!searching) {
      if (note != null && note.isNotEmpty) {
        footer = SharePickerNote(note);
      } else {
        footer = widget.idleFooter;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SharePickerSearch(
          controller: _search,
          focusNode: _focus,
          semanticLabel: 'Search chats',
          onChanged: _onQuery,
        ),
        Expanded(
          child: SharePickerGrid(
            people: people,
            selected: _selected.keys.toSet(),
            busy: _phase == _Phase.sending,
            onToggle: (p) {
              final target = byKey[p.key];
              if (target != null) _toggle(p, target);
            },
            message: _findFailed
                ? SharePickerMessage(
                    'Couldn’t load people.',
                    action: SharePickerLink(label: 'Retry', onTap: () => unawaited(_find())),
                  )
                : SharePickerMessage(
                    _finding
                        ? 'Searching…'
                        : q.isNotEmpty
                            ? 'No matching people.'
                            : 'Search to find people to share with.',
                  ),
          ),
        ),
        if (footer != null) SharePickerFooter(child: footer),
      ],
    );
  }
}

class _ShareTarget {
  const _ShareTarget({
    required this.key,
    required this.recipientId,
    required this.isExistingConversation,
    required this.label,
    required this.avatar,
    required this.isGroup,
    this.contactable = true,
  });

  final String key;
  final String recipientId;
  final bool isExistingConversation;
  final String label;
  final String? avatar;
  final bool isGroup;

  /// False for someone who has not verified their account.
  final bool contactable;
}

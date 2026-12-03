import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/share/share_picker.dart';
import '../../../shared/share/share_sheet.dart';
import '../application/conversations_controller.dart';
import '../application/group_details_controller.dart';
import '../application/open_direct_message.dart';
import '../domain/group_membership.dart';
import 'forward_sheet.dart' show shareSentCloseDelay;

/// Opens the Group Invite sheet (`InviteModal.jsx`): the share sheet's frame
/// and look. Tap any number of people, then one button; with nobody picked the
/// footer offers the group's 7-day invite link (Copy link, WhatsApp, ...).
Future<void> showGroupInviteSheet(
  BuildContext context, {
  required String groupId,
  required GroupDetails details,
}) {
  return showSharePickerSheet<void>(
    context: context,
    semanticLabel: 'Invite to ${details.name}',
    builder: (context) => SharePickerFrame(
      onClose: () => DragSheet.maybeOf(context)?.close(),
      child: _InviteSheetBody(groupId: groupId, initialDetails: details),
    ),
  );
}

enum _Delivery { sending, sent, member, failed }

enum _Phase { idle, sending, sent, failed }

/// Refusals no retry can change: the sheet stops and says why.
String? _stopReason(Object error) {
  if (error is! HttpFailure) return null;
  switch ((error.code ?? '').toUpperCase()) {
    case 'NOT_A_MEMBER':
      return 'You’re no longer in this group.';
    case 'GROUP_CLOSED':
      return 'This group has ended.';
    case 'GROUP_NOT_FOUND':
      return 'This group no longer exists.';
    case 'GROUP_FULL':
      return groupFullMessage;
  }
  return null;
}

class _InviteSheetBody extends ConsumerStatefulWidget {
  const _InviteSheetBody({required this.groupId, required this.initialDetails});

  final String groupId;
  final GroupDetails initialDetails;

  @override
  ConsumerState<_InviteSheetBody> createState() => _InviteSheetBodyState();
}

class _InviteSheetBodyState extends ConsumerState<_InviteSheetBody> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode();
  final List<String> _selected = <String>[];
  final Map<String, _Delivery> _delivery = <String, _Delivery>{};
  late final String _operationId = newForwardOperationId();

  List<ConnectionUser> _people = const <ConnectionUser>[];
  bool _loading = true;
  bool _loadFailed = false;
  String _term = '';
  int _gen = 0;
  Timer? _debounce;
  Timer? _closeTimer;

  _Phase _phase = _Phase.idle;
  String? _stopped;

  String? _linkCode;
  bool _linkFailed = false;
  bool _linkLoading = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_rebuild);
    unawaited(_loadPeople());
    unawaited(_loadLink());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _closeTimer?.cancel();
    _focus.removeListener(_rebuild);
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _loadPeople() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final list = await ref.read(apiProvider).users.getConnections(query: _term, audience: 'message', limit: 50);
      if (!mounted || gen != _gen) return;
      setState(() {
        _people = list;
        _loading = false;
      });
    } on Object {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  // Fetched on opening: the server hands a member back their own link while it
  // has a day left, so asking each time makes no new link.
  Future<void> _loadLink() async {
    setState(() {
      _linkLoading = true;
      _linkFailed = false;
    });
    try {
      final link = await ref.read(apiProvider).messages.createGroupInviteLink(widget.groupId);
      if (!mounted) return;
      setState(() {
        _linkCode = link.code;
        _linkLoading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _linkLoading = false;
        _linkFailed = true;
      });
    }
  }

  void _onQuery(String value) {
    setState(() {});
    _debounce?.cancel();
    // One request per pause in typing (250 ms); the database matches the term
    // before its limit.
    _debounce = Timer(const Duration(milliseconds: 250), () {
      final term = value.trim();
      if (!mounted || term == _term) return;
      _term = term;
      unawaited(_loadPeople());
    });
  }

  Future<_Delivery> _sendOne(String userId) async {
    final clientId = 'inv_${_operationId}_$userId';
    try {
      await ref.read(apiProvider).messages.sendGroupInviteCard(
            targetUserId: userId,
            groupId: widget.groupId,
            clientId: clientId.length > 128 ? clientId.substring(0, 128) : clientId,
          );
      return _Delivery.sent;
    } on HttpFailure catch (err) {
      if (err.code == 'ALREADY_MEMBER') return _Delivery.member;
      rethrow;
    }
  }

  Future<void> _send() async {
    if (_stopped != null || _phase == _Phase.sending || _phase == _Phase.sent) return;
    final targets = [
      for (final id in _selected)
        if (_delivery[id] != _Delivery.sent && _delivery[id] != _Delivery.member) id,
    ];
    if (targets.isEmpty) return;
    setState(() {
      _phase = _Phase.sending;
      for (final id in targets) {
        _delivery[id] = _Delivery.sending;
      }
    });
    final results = await Future.wait([
      for (final id in targets)
        _sendOne(id).then<(_Delivery, Object?)>((d) => (d, null), onError: (Object e) => (_Delivery.failed, e)),
    ]);
    if (!mounted) return;
    String? stop;
    var anySent = false;
    var allOk = true;
    setState(() {
      for (var i = 0; i < targets.length; i++) {
        _delivery[targets[i]] = results[i].$1;
        if (results[i].$1 == _Delivery.sent) anySent = true;
        if (results[i].$1 == _Delivery.failed) {
          allOk = false;
          final err = results[i].$2;
          if (err != null) stop ??= _stopReason(err);
        }
      }
      _stopped = stop;
      _phase = stop != null || !allOk ? _Phase.failed : _Phase.sent;
    });
    // A chat may have been opened for someone: the list picks it up.
    if (anySent) unawaited(ref.read(conversationsProvider.notifier).refresh());
    if (stop == null && allOk) {
      _closeTimer = Timer(shareSentCloseDelay, () {
        if (mounted) DragSheet.maybeOf(context)?.close();
      });
    }
  }

  void _toggle(String id) {
    setState(() {
      _phase = _Phase.idle;
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  String _siteOrigin() {
    try {
      final raw = ref.read(appConfigProvider).siteUrl.toString();
      return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    } on StateError {
      return 'https://meetifyy.app';
    }
  }

  @override
  Widget build(BuildContext context) {
    final details = ref.watch(groupDetailsControllerProvider(widget.groupId).select((s) => s.details)) ??
        widget.initialDetails;
    final existing = <String>{
      for (final m in details.memberDetails) m.userId,
      ...details.members,
    };
    final me = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final recipients = [
      for (final u in _people)
        // Only a search shows someone who cannot be invited yet.
        if (u.id != me && !existing.contains(u.id) && (u.contactable || _term.isNotEmpty)) u,
    ];
    final busy = _phase == _Phase.sending;
    final pending = _selected.where((id) => _delivery[id] != _Delivery.sent && _delivery[id] != _Delivery.member).length;
    final failed = _selected.where((id) => _delivery[id] == _Delivery.failed).length;
    final label = switch (_phase) {
      _Phase.sending => 'Inviting…',
      _Phase.sent => 'Invited',
      _Phase.failed => 'Retry $failed ${failed == 1 ? 'invite' : 'invites'}',
      _Phase.idle => pending <= 1 ? 'Invite' : 'Invite $pending',
    };

    final people = [
      for (final u in recipients)
        SharePickerPerson(
          key: u.id,
          label: u.shownName,
          avatar: u.avatar,
          stateLabel: switch (_delivery[u.id]) {
            _Delivery.sent => 'Invited',
            _Delivery.member => 'In group',
            _Delivery.failed => 'Not sent',
            _ => u.contactable ? null : sharePickerNotVerified,
          },
          disabled: !u.contactable,
          stateFailed: _delivery[u.id] == _Delivery.failed,
        ),
    ];

    final Widget message;
    if (_loadFailed) {
      message = SharePickerMessage(
        'Couldn’t load people.',
        action: SharePickerLink(label: 'Retry', onTap: () => unawaited(_loadPeople())),
      );
    } else if (_loading) {
      message = const SharePickerMessage('Searching…');
    } else {
      message = SharePickerMessage(_term.isNotEmpty ? 'No matching people.' : 'Search to find people to invite.');
    }

    final stopped = _stopped;
    final showFooter = _selected.isNotEmpty || !_focus.hasFocus || stopped != null;
    Widget? footer;
    if (showFooter) {
      Widget action;
      if (stopped != null) {
        action = const SizedBox.shrink();
      } else if (_selected.isNotEmpty) {
        action = SharePickerSendButton(
          label: label,
          onTap: busy || _phase == _Phase.sent || pending == 0 ? null : () => unawaited(_send()),
        );
      } else if (_linkCode != null) {
        final name = details.name.trim().isEmpty ? 'this group' : details.name.trim();
        action = ShareDestinationsRow(
          destinations: buildShareDestinations(
            context,
            link: '${_siteOrigin()}/g/${Uri.encodeComponent(_linkCode!)}',
            title: '$name on Meetifyy',
            text: 'Join $name on Meetifyy.',
          ),
        );
      } else if (_linkFailed) {
        action = SharePickerLinkPending(
          text: 'Couldn’t get an invite link.',
          action: SharePickerLink(label: 'Retry', onTap: _linkLoading ? null : () => unawaited(_loadLink())),
        );
      } else {
        action = const SharePickerLinkPending(text: 'Getting the invite link…');
      }
      footer = SharePickerFooter(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [if (stopped != null) SharePickerNotice(stopped), action],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SharePickerSearch(
          controller: _search,
          focusNode: _focus,
          semanticLabel: 'Search people',
          onChanged: _onQuery,
        ),
        Expanded(
          child: SharePickerGrid(
            people: people,
            selected: _selected.toSet(),
            busy: busy || stopped != null,
            onToggle: (p) => _toggle(p.key),
            message: message,
          ),
        ),
        ?footer,
      ],
    );
  }
}

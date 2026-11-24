import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/config/app_config.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/group_details_controller.dart';
import '../domain/group_membership.dart';

/// Opens the Group Invite modal (`InviteModal.jsx`): copy/share 7-day invite link,
/// send group invite card via DM (`POST /api/dm/invite`), or add members directly.
Future<void> showGroupInviteSheet(
  BuildContext context, {
  required String groupId,
  required GroupDetails details,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Invite to ${details.name}',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
      bottomPadding: 20,
    ),
    builder: (ctx) => _InviteSheetBody(groupId: groupId, initialDetails: details),
  );
}

class _InviteSheetBody extends ConsumerStatefulWidget {
  const _InviteSheetBody({
    required this.groupId,
    required this.initialDetails,
  });

  final String groupId;
  final GroupDetails initialDetails;

  @override
  ConsumerState<_InviteSheetBody> createState() => _InviteSheetBodyState();
}

class _InviteSheetBodyState extends ConsumerState<_InviteSheetBody> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<ConnectionUser> _connections = const <ConnectionUser>[];
  final Set<String> _sentIds = <String>{};
  final Set<String> _busyIds = <String>{};
  bool _loadingUsers = true;
  bool _creatingLink = false;
  String? _inviteUrl;

  @override
  void initState() {
    super.initState();
    unawaited(_loadConnections());
  }

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadConnections() async {
    try {
      final list = await ref
          .read(apiProvider)
          .users
          .getConnections(audience: 'message', limit: 50);
      if (mounted) {
        setState(() {
          _connections = list;
          _loadingUsers = false;
        });
      }
    } on Object {
      if (mounted) setState(() => _loadingUsers = false);
    }
  }

  Future<void> _copyInviteLink() async {
    if (_creatingLink) return;
    final toasts = ref.read(toastsProvider);
    if (_inviteUrl != null) {
      await Clipboard.setData(ClipboardData(text: _inviteUrl!));
      if (!mounted) return;
      toasts.notice('Invite link copied');
      return;
    }
    setState(() => _creatingLink = true);
    final link = await ref
        .read(groupDetailsControllerProvider(widget.groupId).notifier)
        .createInviteLink();
    if (!mounted) return;
    setState(() => _creatingLink = false);
    if (link == null) return;

    String origin = 'https://meetifyy.app';
    try {
      final raw = ref.read(appConfigProvider).siteUrl.toString();
      origin = raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
    } on StateError {
      // Fallback origin in tests.
    }
    final url = '$origin/g/${Uri.encodeComponent(link.code)}';
    setState(() => _inviteUrl = url);
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    toasts.success('Invite link copied');
  }

  Future<void> _sendInviteCard(ConnectionUser user) async {
    if (_busyIds.contains(user.id)) return;
    setState(() => _busyIds.add(user.id));
    try {
      await ref.read(apiProvider).messages.sendGroupInviteCard(
            targetUserId: user.id,
            groupId: widget.groupId,
          );
      if (!mounted) return;
      setState(() {
        _busyIds.remove(user.id);
        _sentIds.add(user.id);
      });
      ref.read(toastsProvider).success('Invite sent to ${user.shownName}');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() => _busyIds.remove(user.id));
      ref.read(toastsProvider).error(
            err.message.isNotEmpty ? err.message : 'Could not send invite',
          );
    }
  }

  Future<void> _addDirectMember(ConnectionUser user) async {
    if (_busyIds.contains(user.id)) return;
    setState(() => _busyIds.add(user.id));
    final ok = await ref
        .read(groupDetailsControllerProvider(widget.groupId).notifier)
        .addMembers([user.id]);
    if (!mounted) return;
    setState(() {
      _busyIds.remove(user.id);
      if (ok) _sentIds.add(user.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final details = ref.watch(
          groupDetailsControllerProvider(widget.groupId)
              .select((s) => s.details),
        ) ??
        widget.initialDetails;
    final existingIds = <String>{
      for (final m in details.memberDetails) m.userId,
      ...details.members,
    };
    final q = _search.text.trim().toLowerCase();
    final filtered = [
      for (final u in _connections)
        if (!existingIds.contains(u.id) &&
            (q.isEmpty ||
                u.shownName.toLowerCase().contains(q) ||
                u.username.toLowerCase().contains(q)))
          u,
    ];
    final isFull = details.memberCount >= maxGroupMembers;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Invite to ${details.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MeetifyyFonts.interStyle(
              size: 18,
              weight: FontWeight.w700,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 12),
          Pressable(
            onTap: _creatingLink ? null : () => unawaited(_copyInviteLink()),
            semanticLabel: 'Copy invite link',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.borderLight),
              ),
              child: Row(
                children: [
                  MeetifyyIcon(
                    MeetifyyIcons.link2,
                    size: 18,
                    color: colors.primary,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _creatingLink
                              ? 'Generating link…'
                              : (_inviteUrl ?? 'Copy 7-day invite link'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            weight: FontWeight.w600,
                            color: colors.primary,
                          ),
                        ),
                        Text(
                          'Anyone with the link can view this group',
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  MeetifyyIcon(
                    MeetifyyIcons.copy,
                    size: 16,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(999),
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
                        Text(
                          'Search connections…',
                          style: MeetifyyFonts.interStyle(
                            size: 13.5,
                            color: colors.textMuted,
                          ),
                        ),
                      EditableText(
                        controller: _search,
                        focusNode: _focus,
                        maxLines: 1,
                        onChanged: (_) => setState(() {}),
                        style: MeetifyyFonts.interStyle(
                          size: 13.5,
                          color: colors.textMain,
                        ),
                        cursorColor: colors.primary,
                        backgroundCursorColor: colors.primary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: _loadingUsers
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: MeetifyySpinner(size: 24),
                    ),
                  )
                : filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            isFull
                                ? groupFullMessage
                                : 'No connections available to invite',
                            textAlign: TextAlign.center,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: filtered.length,
                        addAutomaticKeepAlives: false,
                        itemBuilder: (context, index) {
                          final u = filtered[index];
                          final sent = _sentIds.contains(u.id);
                          final busy = _busyIds.contains(u.id);
                          return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              children: [
                                UserAvatar(
                                  avatar: u.avatar,
                                  size: 40,
                                  name: u.shownName,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        u.shownName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 14,
                                          weight: FontWeight.w600,
                                          color: colors.textMain,
                                        ),
                                      ),
                                      Text(
                                        '@${u.username}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MeetifyyFonts.interStyle(
                                          size: 12,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (details.isAdmin && !isFull) ...[
                                  Pressable(
                                    onTap: (busy || sent)
                                        ? null
                                        : () => unawaited(_addDirectMember(u)),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 6,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.bgSoft,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: colors.borderLight,
                                        ),
                                      ),
                                      child: Text(
                                        sent ? 'Added' : 'Add',
                                        style: MeetifyyFonts.interStyle(
                                          size: 12,
                                          weight: FontWeight.w600,
                                          color: sent
                                              ? colors.textMuted
                                              : colors.textMain,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                Pressable(
                                  onTap: (busy || sent)
                                      ? null
                                      : () => unawaited(_sendInviteCard(u)),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: sent
                                          ? colors.bgSoft
                                          : colors.primary,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      busy
                                          ? '…'
                                          : (sent ? 'Sent' : 'Invite'),
                                      style: MeetifyyFonts.interStyle(
                                        size: 12,
                                        weight: FontWeight.w600,
                                        color: sent
                                            ? colors.textMuted
                                            : const Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

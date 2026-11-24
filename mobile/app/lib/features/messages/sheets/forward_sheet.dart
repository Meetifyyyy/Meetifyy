import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/api_provider.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/conversations_controller.dart';
import '../application/open_direct_message.dart';

/// Opens the standalone 4-column Forward / Send-to-chat sheet (`ForwardModal.jsx`).
Future<void> showForwardSheet(
  BuildContext context, {
  required ChatMessage message,
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Forward message',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
      bottomPadding: 16,
    ),
    builder: (_) => _ForwardSheetBody(message: message),
  );
}

class _ForwardSheetBody extends StatefulWidget {
  const _ForwardSheetBody({required this.message});

  final ChatMessage message;

  @override
  State<_ForwardSheetBody> createState() => _ForwardSheetBodyState();
}

class _ForwardSheetBodyState extends State<_ForwardSheetBody> {
  final Set<String> _selectedIds = <String>{};

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Forward to',
          style: MeetifyyFonts.interStyle(
            size: 18,
            weight: FontWeight.w700,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 12),
        ShareSheetChatsSection(
          message: widget.message,
          onSelectionChanged: (count) => setState(() {}),
          onSent: () => DragSheet.maybeOf(context)?.close(),
          selectedKeysSink: _selectedIds,
        ),
      ],
    );
  }
}

/// Reusable 4-column multi-select chat picker (`ShareSheet.jsx` & `ForwardModal.jsx`).
class ShareSheetChatsSection extends ConsumerStatefulWidget {
  const ShareSheetChatsSection({
    super.key,
    this.message,
    this.customText,
    this.customInviteData,
    this.emptySelectionNote,
    this.onSelectionChanged,
    this.onSent,
    this.selectedKeysSink,
  });

  final ChatMessage? message;
  final String? customText;
  final Map<String, Object?>? customInviteData;
  final String? emptySelectionNote;
  final ValueChanged<int>? onSelectionChanged;
  final VoidCallback? onSent;
  final Set<String>? selectedKeysSink;

  @override
  ConsumerState<ShareSheetChatsSection> createState() =>
      _ShareSheetChatsSectionState();
}

class _ShareSheetChatsSectionState
    extends ConsumerState<ShareSheetChatsSection> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _focus = FocusNode();
  final Map<String, ForwardRecipient> _selected = <String, ForwardRecipient>{};

  List<ConnectionUser> _connections = const <ConnectionUser>[];
  bool _sending = false;
  late String _operationId = newForwardOperationId();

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
          .getConnections(audience: 'share', limit: 30);
      if (mounted) setState(() => _connections = list);
    } on Object {
      // Conversations list alone still works.
    }
  }

  void _toggle(_ShareTarget target) {
    setState(() {
      if (_selected.containsKey(target.key)) {
        _selected.remove(target.key);
      } else {
        _selected[target.key] = ForwardRecipient(
          id: target.recipientId,
          isExistingConversation: target.isExistingConversation,
        );
      }
      widget.selectedKeysSink
        ?..clear()
        ..addAll(_selected.keys);
    });
    widget.onSelectionChanged?.call(_selected.length);
  }

  Future<void> _send() async {
    if (_selected.isEmpty || _sending) return;
    setState(() => _sending = true);
    final res = await forwardMessageToChats(
      ref,
      recipients: _selected.values.toList(),
      message: widget.message,
      customText: widget.customText,
      customInviteData: widget.customInviteData,
      operationId: _operationId,
    );
    if (!mounted) return;
    if (res.failedIds.isEmpty) {
      widget.onSent?.call();
      return;
    }
    setState(() {
      _sending = false;
      _selected.removeWhere((_, rec) => !res.failedIds.contains(rec.id));
    });
    widget.onSelectionChanged?.call(_selected.length);
    _operationId = _operationId;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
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

    for (final u in _connections) {
      if (seenPartnerIds.contains(u.id)) continue;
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
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
                        'Search chats or people…',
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
        const SizedBox(height: 12),
        if (targets.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                'No recipients found',
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  color: colors.textMuted,
                ),
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final tileWidth = math.max(1.0, (constraints.maxWidth - 24) / 4);
              final rowHeight = tileWidth / 0.78;
              final rows = (targets.length + 3) ~/ 4;
              final gridHeight = math.min(
                240.0,
                rows * rowHeight + math.max(0, rows - 1) * 12.0,
              );
              return SizedBox(
                height: gridHeight,
                child: GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 8,
                    childAspectRatio: 0.78,
                  ),
                  itemCount: targets.length,
                  addAutomaticKeepAlives: false,
                  itemBuilder: (context, index) {
                final t = targets[index];
                final isSelected = _selected.containsKey(t.key);
                return Pressable(
                  onTap: () => _toggle(t),
                  semanticLabel: t.label,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              shape: t.isGroup
                                  ? BoxShape.rectangle
                                  : BoxShape.circle,
                              borderRadius: t.isGroup
                                  ? BorderRadius.circular(58 * 0.24)
                                  : null,
                              border: Border.all(
                                color: isSelected
                                    ? colors.primary
                                    : const Color(0x00000000),
                                width: 2,
                              ),
                            ),
                            child: UserAvatar(
                              avatar: t.avatar,
                              size: 50,
                              name: t.label,
                              group: t.isGroup,
                            ),
                          ),
                          if (isSelected)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 20,
                                height: 20,
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.bgWhite,
                                    width: 2,
                                  ),
                                ),
                                child: const Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.check,
                                    size: 11,
                                    color: Color(0xFFFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        t.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          weight: isSelected ? FontWeight.w600 : FontWeight.w400,
                          color: isSelected ? colors.primary : colors.textMain,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
            },
          ),
        if (_selected.isNotEmpty) ...[
          const SizedBox(height: 12),
          ActionButton(
            label: _sending ? 'Sending…' : 'Send (${_selected.length})',
            onPressed: _sending ? null : () => unawaited(_send()),
          ),
        ] else if (widget.emptySelectionNote != null &&
            widget.emptySelectionNote!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            widget.emptySelectionNote!,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 12.2,
              color: colors.textMuted,
            ),
          ),
        ],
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
  });

  final String key;
  final String recipientId;
  final bool isExistingConversation;
  final String label;
  final String? avatar;
  final bool isGroup;
}

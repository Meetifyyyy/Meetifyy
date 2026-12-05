import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/image_upload.dart';
import '../../../shared/media/media_cropper.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/group_details_controller.dart';
import '../../../core/network/offline_guard.dart';

const int maxGroupNameLength = 120;
const int maxGroupDescriptionLength = 300;

/// Full-screen editor for group name, description, and avatar (`GroupEditPage.jsx`).
class GroupEditScreen extends ConsumerStatefulWidget {
  const GroupEditScreen({
    super.key,
    required this.groupId,
    required this.details,
    required this.onBack,
  });

  final String groupId;
  final GroupDetails details;
  final VoidCallback onBack;

  @override
  ConsumerState<GroupEditScreen> createState() => _GroupEditScreenState();
}

class _GroupEditScreenState extends ConsumerState<GroupEditScreen> {
  late final TextEditingController _name =
      TextEditingController(text: widget.details.name);
  late final TextEditingController _description =
      TextEditingController(text: widget.details.description ?? '');
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _descFocus = FocusNode();

  Uint8List? _pendingAvatarBytes;
  String? _pendingAvatarName;
  bool _removeAvatar = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _nameFocus.dispose();
    _descFocus.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar() async {
    if (ref.read(offlineGuardProvider).refuseOffline()) return;
    final picked = await ref.read(imagePickerProvider)(ImageSource.gallery);
    if (picked == null || !mounted) return;
    final cropped = await showMediaCropper(
      context: context,
      imageBytes: picked.bytes,
      aspect: 1.0,
      cropShape: CropShape.round,
      maxOutputEdge: 512,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _pendingAvatarBytes = cropped.bytes;
      _pendingAvatarName = cropped.filename;
      _removeAvatar = false;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    final ok = await ref
        .read(groupDetailsControllerProvider(widget.groupId).notifier)
        .updateInfo(
          name: name,
          description: _description.text.trim(),
          avatarBytes: _pendingAvatarBytes,
          avatarFilename: _pendingAvatarName,
          removeAvatar: _removeAvatar,
        );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) widget.onBack();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final details = ref.watch(
          groupDetailsControllerProvider(widget.groupId)
              .select((s) => s.details),
        ) ??
        widget.details;
    final canSave = _name.text.trim().isNotEmpty && !_saving;

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          Container(
            color: colors.surfaceScreenCompact,
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              14 + padding.right,
              10,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: widget.onBack,
                  semanticLabel: 'Cancel',
                  pressedScale: 0.94,
                  child: SizedBox.square(
                    dimension: 36,
                    child: GlassSurface(
                      shape: GlassShape.circle,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 20,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Edit group',
                    textAlign: TextAlign.center,
                    style: MeetifyyFonts.interStyle(
                      size: 18,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
                Pressable(
                  onTap: canSave ? () => unawaited(_save()) : null,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(
                      color: canSave ? colors.primary : colors.bgSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _saving ? 'Saving…' : 'Save',
                      style: MeetifyyFonts.interStyle(
                        size: 13.5,
                        weight: FontWeight.w600,
                        color: canSave
                            ? const Color(0xFFFFFFFF)
                            : colors.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: KeyboardPadding(base: padding.bottom, child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20 + padding.left,
                24,
                20 + padding.right,
                24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Column(
                      children: [
                        if (_pendingAvatarBytes != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(120 * 0.24),
                            child: Image.memory(
                              _pendingAvatarBytes!,
                              width: 120,
                              height: 120,
                              cacheWidth: 320,
                              gaplessPlayback: true,
                              fit: BoxFit.cover,
                            ),
                          )
                        else
                          UserAvatar(
                            avatar: _removeAvatar
                                ? null
                                : (details.avatar ?? details.avatarKey),
                            size: 120,
                            name: _name.text.trim(),
                            group: true,
                            thumbnail: false,
                          ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Pressable(
                              onTap: () => unawaited(_pickAvatar()),
                              child: Text(
                                'Change photo',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  weight: FontWeight.w600,
                                  color: colors.primaryInk,
                                ),
                              ),
                            ),
                            if ((details.avatar != null && !_removeAvatar) ||
                                _pendingAvatarBytes != null) ...[
                              const SizedBox(width: 16),
                              Pressable(
                                onTap: () {
                                  setState(() {
                                    _pendingAvatarBytes = null;
                                    _removeAvatar = true;
                                  });
                                },
                                child: Text(
                                  'Remove',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.5,
                                    weight: FontWeight.w600,
                                    color: colors.danger,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Group name',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  FieldTapArea(focusNode: _nameFocus, child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colors.borderLight),
                    ),
                    child: EditableText(
                      controller: _name,
                      focusNode: _nameFocus,
                      maxLines: 1,
                      onChanged: (v) {
                        if (v.length > maxGroupNameLength) {
                          _name.text = v.substring(0, maxGroupNameLength);
                          _name.selection = TextSelection.collapsed(
                            offset: _name.text.length,
                          );
                        }
                        setState(() {});
                      },
                      style: MeetifyyFonts.interStyle(
                        size: 15,
                        color: colors.textMain,
                      ),
                      cursorColor: colors.primaryInk,
                      backgroundCursorColor: colors.primaryInk,
                    ),
                  )),
                  const SizedBox(height: 18),
                  Text(
                    'Description',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      weight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  FieldTapArea(focusNode: _descFocus, child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: colors.bgSoft,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: colors.borderLight),
                    ),
                    child: Stack(
                      alignment: Alignment.topLeft,
                      children: [
                        if (_description.text.isEmpty)
                          Text(
                            'Add a group description…',
                            style: MeetifyyFonts.interStyle(
                              size: 14.5,
                              color: colors.textMuted,
                            ),
                          ),
                        EditableText(
                          controller: _description,
                          focusNode: _descFocus,
                          minLines: 3,
                          maxLines: 5,
                          onChanged: (v) {
                            if (v.length > maxGroupDescriptionLength) {
                              _description.text =
                                  v.substring(0, maxGroupDescriptionLength);
                              _description.selection = TextSelection.collapsed(
                                offset: _description.text.length,
                              );
                            }
                            setState(() {});
                          },
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            color: colors.textMain,
                          ),
                          cursorColor: colors.primaryInk,
                          backgroundCursorColor: colors.primaryInk,
                        ),
                      ],
                    ),
                  )),
                ],
              ),
            )),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/feedback/toasts.dart';
import '../../core/network/api_provider.dart';
import '../../core/network/offline_guard.dart';

/// Target categories accepted by `POST /api/reports` (`report-constants.js`).
enum ReportTargetType {
  post('POST', 'Post'),
  comment('COMMENT', 'Comment'),
  user('USER', 'Profile'),
  community('COMMUNITY', 'Community'),
  activity('ACTIVITY', 'Activity'),
  confession('CONFESSION', 'Confession'),
  message('MESSAGE', 'Message');

  const ReportTargetType(this.apiValue, this.displayLabel);

  final String apiValue;
  final String displayLabel;
}

/// One report reason (`shared/components/modals/report-constants.js`).
@immutable
class ReportReasonOption {
  const ReportReasonOption({
    required this.value,
    required this.label,
    required this.description,
  });

  final String value;
  final String label;
  final String description;
}

/// All 12 canonical report reasons matching the web `REPORT_REASONS`.
const List<ReportReasonOption> reportReasons = [
  ReportReasonOption(
    value: 'SPAM',
    label: 'Spam or misleading',
    description: 'Fake engagement, repetitive content, scams, or deceptive links',
  ),
  ReportReasonOption(
    value: 'HARASSMENT',
    label: 'Harassment or bullying',
    description: 'Targeting an individual with insults, threats, or intimidation',
  ),
  ReportReasonOption(
    value: 'HATE_SPEECH',
    label: 'Hate speech or discrimination',
    description: 'Attacks based on identity, religion, caste, gender, or background',
  ),
  ReportReasonOption(
    value: 'INAPPROPRIATE_CONTENT',
    label: 'Nudity or sexual content',
    description: 'Explicit or sexually suggestive imagery or text',
  ),
  ReportReasonOption(
    value: 'VIOLENCE',
    label: 'Violence or dangerous behavior',
    description: 'Threats of physical harm, graphic violence, or illegal acts',
  ),
  ReportReasonOption(
    value: 'IMPERSONATION',
    label: 'Impersonation',
    description: 'Pretending to be another student, faculty member, or organization',
  ),
  ReportReasonOption(
    value: 'FALSE_INFORMATION',
    label: 'False campus information',
    description: 'Fabricated announcements, fake events, or misleading notices',
  ),
  ReportReasonOption(
    value: 'SELF_HARM',
    label: 'Self-harm or suicide',
    description: 'Encouraging or expressing intent of self-harm',
  ),
  ReportReasonOption(
    value: 'COPYRIGHT',
    label: 'Intellectual property violation',
    description: 'Unauthorized sharing of copyrighted material',
  ),
  ReportReasonOption(
    value: 'PRIVACY_VIOLATION',
    label: 'Privacy violation (doxxing)',
    description: 'Sharing personal phone numbers, addresses, or private media',
  ),
  ReportReasonOption(
    value: 'UNDERAGE',
    label: 'Non-student or underage account',
    description: 'Account does not belong to an eligible college student',
  ),
  ReportReasonOption(
    value: 'OTHER',
    label: 'Something else',
    description: 'An issue not covered above (details required)',
  ),
];

/// Opens the Report bottom sheet (`shared/components/modals/ReportModal.jsx`).
Future<bool> showReportSheet({
  required BuildContext context,
  required ReportTargetType targetType,
  required String targetId,
  String? targetTitle,
  String? targetSubtitle,
  String? targetSnippet,
}) async {
  final submitted = await showDragSheet<bool>(
    context: context,
    scrollable: false,
    semanticLabel: 'Report ${targetType.displayLabel}',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 22, 20, 0),
      bottomPadding: 20,
    ),
    builder: (context) => _ReportSheetBody(
      targetType: targetType,
      targetId: targetId,
      targetTitle: targetTitle,
      targetSubtitle: targetSubtitle,
      targetSnippet: targetSnippet,
    ),
  );
  return submitted ?? false;
}

class _ReportSheetBody extends ConsumerStatefulWidget {
  const _ReportSheetBody({
    required this.targetType,
    required this.targetId,
    this.targetTitle,
    this.targetSubtitle,
    this.targetSnippet,
  });

  final ReportTargetType targetType;
  final String targetId;
  final String? targetTitle;
  final String? targetSubtitle;
  final String? targetSnippet;

  @override
  ConsumerState<_ReportSheetBody> createState() => _ReportSheetBodyState();
}

class _ReportSheetBodyState extends ConsumerState<_ReportSheetBody> {
  final ValueNotifier<String?> _selectedReason = ValueNotifier<String?>(null);
  final TextEditingController _details = TextEditingController();
  final FocusNode _detailsFocus = FocusNode();
  final GlobalKey<EditableTextState> _detailsKey = GlobalKey<EditableTextState>();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _selectedReason.dispose();
    _details.dispose();
    _detailsFocus.dispose();
    super.dispose();
  }

  bool get _needsDetails => _selectedReason.value == 'OTHER';

  bool get _canSubmit {
    if (_submitting || _selectedReason.value == null) return false;
    if (_needsDetails && _details.text.trim().isEmpty) return false;
    return true;
  }

  Future<void> _submit() async {
    final reason = _selectedReason.value;
    if (!_canSubmit || reason == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final details = _details.text.trim();
      await ref.read(apiProvider).reports.createReport(
            targetType: widget.targetType.apiValue,
            targetId: widget.targetId,
            reason: reason,
            description: details.isEmpty ? null : details,
          );
      if (!mounted) return;
      ref.read(toastsProvider).success(
            'Report submitted. Thank you for helping keep Meetifyy safe.',
          );
      DragSheet.of(context).close(true);
    } on ApiFailure catch (failure) {
      if (!mounted) return;
      if (ref.read(offlineGuardProvider).refuseIfLost(failure)) {
        // The sheet and the chosen reason stay; nothing is shown in red.
        setState(() => _submitting = false);
        return;
      }
      setState(() {
        _submitting = false;
        _error = failure.message.isNotEmpty
            ? failure.message
            : 'Could not submit report. Please try again.';
      });
    }
  }

  void _selectReason(String value) {
    _selectedReason.value = value;
    if (_error != null) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasPreview = (widget.targetTitle?.trim().isNotEmpty ?? false) ||
        (widget.targetSnippet?.trim().isNotEmpty ?? false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.confirmIconDangerBg,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                MeetifyyIcons.flag,
                size: 19,
                color: colors.confirmIconDanger,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Report ${widget.targetType.displayLabel}',
                    style: MeetifyyFonts.interStyle(
                      size: 18,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                  Text(
                    'Why are you reporting this ${widget.targetType.displayLabel.toLowerCase()}?',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (hasPreview) ...[
          const SizedBox(height: 14),
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.borderLight),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.targetTitle?.trim().isNotEmpty ?? false)
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.targetTitle!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        if (widget.targetSubtitle?.trim().isNotEmpty ?? false) ...[
                          const SizedBox(width: 6),
                          Text(
                            widget.targetSubtitle!.trim(),
                            style: MeetifyyFonts.interStyle(
                              size: 12.5,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (widget.targetSnippet?.trim().isNotEmpty ?? false) ...[
                    if (widget.targetTitle?.trim().isNotEmpty ?? false)
                      const SizedBox(height: 4),
                    Text(
                      widget.targetSnippet!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 13,
                        height: 1.4,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Flexible(
          child: RepaintBoundary(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final option in reportReasons) ...[
                    _ReasonOptionTile(
                      option: option,
                      selectedListenable: _selectedReason,
                      onTap: () => _selectReason(option.value),
                    ),
                    const SizedBox(height: 8),
                  ],
                  ValueListenableBuilder<String?>(
                    valueListenable: _selectedReason,
                    builder: (context, selected, _) {
                      if (selected == null) return const SizedBox.shrink();
                      final needsDetails = selected == 'OTHER';
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 6),
                          Text(
                            needsDetails
                                ? 'Additional details (required)'
                                : 'Additional details (optional)',
                            style: MeetifyyFonts.interStyle(
                              size: 13,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                          const SizedBox(height: 6),
                          _ReportDetailsBox(
                            controller: _details,
                            focusNode: _detailsFocus,
                            editableKey: _detailsKey,
                          ),
                          const SizedBox(height: 8),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: MeetifyyFonts.interStyle(
              size: 13,
              weight: FontWeight.w500,
              color: colors.danger,
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: ActionButton(
                label: 'Cancel',
                tone: ActionButtonTone.secondary,
                onPressed: _submitting ? null : () => DragSheet.of(context).close(false),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([_selectedReason, _details]),
                builder: (context, _) => ActionButton(
                  label: _submitting ? 'Submitting…' : 'Submit Report',
                  tone: ActionButtonTone.danger,
                  onPressed: _canSubmit ? _submit : null,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ReportDetailsBox extends StatelessWidget {
  const _ReportDetailsBox({
    required this.controller,
    required this.focusNode,
    required this.editableKey,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final GlobalKey<EditableTextState> editableKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerUp: (_) {
        if (!focusNode.hasFocus) focusNode.requestFocus();
        editableKey.currentState?.requestKeyboard();
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focusNode]),
        builder: (context, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focusNode.hasFocus ? colors.primaryInk : colors.border,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Stack(
              alignment: Alignment.topLeft,
              children: [
                if (controller.text.isEmpty)
                  IgnorePointer(
                    child: Text(
                      'Provide context to help our moderation team review this report…',
                      style: MeetifyyFonts.interStyle(
                        size: 13.5,
                        height: 1.45,
                        color: colors.textLight,
                      ),
                    ),
                  ),
                EditableText(
                  key: editableKey,
                  controller: controller,
                  focusNode: focusNode,
                  style: MeetifyyFonts.interStyle(
                    size: 13.5,
                    height: 1.45,
                    color: colors.textMain,
                  ),
                  cursorColor: colors.primaryInk,
                  backgroundCursorColor: colors.border,
                  minLines: 3,
                  maxLines: 5,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(500),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Only rebuilds when this specific tile's `selected` boolean flips (at most 2
/// tiles per tap instead of all 12 + header + details field).
class _ReasonOptionTile extends StatefulWidget {
  const _ReasonOptionTile({
    required this.option,
    required this.selectedListenable,
    required this.onTap,
  });

  final ReportReasonOption option;
  final ValueNotifier<String?> selectedListenable;
  final VoidCallback onTap;

  @override
  State<_ReasonOptionTile> createState() => _ReasonOptionTileState();
}

class _ReasonOptionTileState extends State<_ReasonOptionTile> {
  late bool _selected = widget.selectedListenable.value == widget.option.value;

  @override
  void initState() {
    super.initState();
    widget.selectedListenable.addListener(_sync);
  }

  @override
  void didUpdateWidget(_ReasonOptionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.selectedListenable, widget.selectedListenable)) {
      oldWidget.selectedListenable.removeListener(_sync);
      widget.selectedListenable.addListener(_sync);
    }
    _selected = widget.selectedListenable.value == widget.option.value;
  }

  void _sync() {
    final next = widget.selectedListenable.value == widget.option.value;
    if (next != _selected && mounted) {
      setState(() => _selected = next);
    }
  }

  @override
  void dispose() {
    widget.selectedListenable.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final selected = _selected;
    return Pressable(
      onTap: widget.onTap,
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? colors.danger.withValues(alpha: colors.isDark ? 0.14 : 0.07)
              : colors.bgSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? colors.danger : colors.borderLight,
            width: selected ? 1.4 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? colors.danger : colors.textLight,
                    width: selected ? 5 : 1.5,
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.option.label,
                      style: MeetifyyFonts.interStyle(
                        size: 13.8,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.option.description,
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        height: 1.35,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

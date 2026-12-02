import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart'
    show AdaptiveTextSelectionToolbar, materialTextSelectionHandleControls;
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/account/account_errors.dart';
import '../widgets/campus_3d_icon.dart';

const String _placeholderEmailDomain = '@meetifyy.user';
final RegExp _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// Opens the "Add your campus" bottom sheet (`RequestCollege.jsx`).
Future<void> showRequestCollegeSheet(
  BuildContext context, {
  String initialCollegeName = '',
}) {
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'Add your campus',
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
      bottomPadding: 20,
      dialogWidth: 520,
      dialogPadding: EdgeInsets.all(24),
    ),
    builder: (sheetCtx) => _RequestCollegeSheetBody(
      initialCollegeName: initialCollegeName,
    ),
  );
}

/// Bottom card shown on [CollegePicker] inviting users to request their school.
class RequestCollegeCard extends StatelessWidget {
  const RequestCollegeCard({
    super.key,
    this.initialCollegeName = '',
  });

  final String initialCollegeName;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 14, 14),
      decoration: BoxDecoration(
        color: colors.isDark
            ? const Color.fromRGBO(255, 255, 255, 0.12)
            : colors.bgSoft,
        borderRadius: BorderRadius.circular(28),
        border: colors.isDark
            ? null
            : Border.all(
                color: const Color.fromRGBO(15, 23, 42, 0.22),
                width: 0.5,
              ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Can't find your college?",
                  style: MeetifyyFonts.interStyle(
                    size: 14.7,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
                const SizedBox(height: 2.4),
                Text(
                  "We'll add it and let you know.",
                  style: MeetifyyFonts.interStyle(
                    size: 12.2,
                    height: 1.35,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Pressable(
            onTap: () => unawaited(
              showRequestCollegeSheet(
                context,
                initialCollegeName: initialCollegeName,
              ),
            ),
            semanticLabel: 'Add your campus',
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MeetifyyIcon(
                    MeetifyyIcons.plus,
                    size: 16,
                    color: Color(0xFFFFFFFF),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Add your campus',
                    style: MeetifyyFonts.interStyle(
                      size: 13.8,
                      weight: FontWeight.w700,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RequestCollegeSheetBody extends ConsumerStatefulWidget {
  const _RequestCollegeSheetBody({required this.initialCollegeName});

  final String initialCollegeName;

  @override
  ConsumerState<_RequestCollegeSheetBody> createState() =>
      _RequestCollegeSheetBodyState();
}

class _RequestCollegeSheetBodyState
    extends ConsumerState<_RequestCollegeSheetBody> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _collegeNameCtrl;
  late final TextEditingController _collegeEmailCtrl;
  late final TextEditingController _personalEmailCtrl;
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _collegeFocus = FocusNode();
  final FocusNode _collegeEmailFocus = FocusNode();
  final FocusNode _personalEmailFocus = FocusNode();

  bool _knownNameFixed = false;
  bool _knownEmailFixed = false;
  bool _submitting = false;
  bool _done = false;
  String? _error;
  Map<String, String> _fieldErrors = const <String, String>{};

  @override
  void initState() {
    super.initState();
    final user = ref.read(sessionControllerProvider).user;
    final knownName = (user?.displayName ?? '').trim();
    final rawEmail = (user?.email ?? '').trim();
    final knownEmail =
        rawEmail.isNotEmpty && !rawEmail.endsWith(_placeholderEmailDomain)
            ? rawEmail
            : '';
    _knownNameFixed = knownName.length >= 2;
    _knownEmailFixed = _emailPattern.hasMatch(knownEmail);
    _nameCtrl = TextEditingController(text: knownName);
    _collegeNameCtrl =
        TextEditingController(text: widget.initialCollegeName.trim());
    _collegeEmailCtrl = TextEditingController();
    _personalEmailCtrl = TextEditingController(text: knownEmail);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _collegeNameCtrl.dispose();
    _collegeEmailCtrl.dispose();
    _personalEmailCtrl.dispose();
    _nameFocus.dispose();
    _collegeFocus.dispose();
    _collegeEmailFocus.dispose();
    _personalEmailFocus.dispose();
    super.dispose();
  }

  Map<String, String> _validate() {
    final errors = <String, String>{};
    final n = _nameCtrl.text.trim();
    if (n.length < 2 || n.length > 80) {
      errors['name'] = 'Enter your full name (2 to 80 characters).';
    }
    final c = _collegeNameCtrl.text.trim();
    if (c.length < 3 || c.length > 120) {
      errors['collegeName'] = 'Enter the college name (3 to 120 characters).';
    }
    final ce = _collegeEmailCtrl.text.trim();
    if (!_emailPattern.hasMatch(ce) || ce.length > 100) {
      errors['collegeEmail'] = 'Enter the email address your college gave you.';
    }
    final pe = _personalEmailCtrl.text.trim();
    if (!_emailPattern.hasMatch(pe) || pe.length > 100) {
      errors['personalEmail'] = 'Enter an email we can reach you at.';
    }
    return errors;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _error = null);
    final errors = _validate();
    setState(() => _fieldErrors = errors);
    if (errors.isNotEmpty) return;

    setState(() => _submitting = true);
    try {
      await ref.read(apiProvider).campus.requestCollege(
            name: _nameCtrl.text.trim(),
            collegeName: _collegeNameCtrl.text.trim(),
            collegeEmail: _collegeEmailCtrl.text.trim().toLowerCase(),
            personalEmail: _personalEmailCtrl.text.trim().toLowerCase(),
          );
      if (!mounted) return;
      setState(() => _done = true);
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() => _error = requestCollegeErrorMessage(err));
    } on Object {
      if (!mounted) return;
      setState(() => _error = "Couldn't send your request. Please try again.");
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Campus3DIcon(size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _done ? 'Request sent' : 'Add your campus',
                    style: MeetifyyFonts.interStyle(
                      size: 20.8,
                      weight: FontWeight.w700,
                      height: 1.25,
                      color: colors.textMain,
                    ),
                  ),
                  if (!_done) ...[
                    const SizedBox(height: 3),
                    Text(
                      "We'll email you when it's added.",
                      style: MeetifyyFonts.interStyle(
                        size: 14.4,
                        height: 1.4,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_done) ...[
          Text(
            'Thanks! We received your request for ${_collegeNameCtrl.text.trim()} and will email ${_personalEmailCtrl.text.trim()} once it is added.',
            style: MeetifyyFonts.interStyle(
              size: 14.2,
              height: 1.5,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 20),
          ActionButton(
            label: 'Done',
            tone: ActionButtonTone.primary,
            onPressed: () => DragSheet.of(context).close(),
          ),
        ] else ...[
          if (!_knownNameFixed) ...[
            _RequestField(
              label: 'Your name',
              placeholder: 'Full name',
              controller: _nameCtrl,
              focusNode: _nameFocus,
              enabled: !_submitting,
              error: _fieldErrors['name'],
              onChanged: () => _clearFieldError('name'),
            ),
            const SizedBox(height: 12),
          ],
          _RequestField(
            label: 'College name',
            placeholder: 'e.g. Indian Institute of Technology Delhi',
            controller: _collegeNameCtrl,
            focusNode: _collegeFocus,
            enabled: !_submitting,
            error: _fieldErrors['collegeName'],
            onChanged: () => _clearFieldError('collegeName'),
          ),
          const SizedBox(height: 12),
          _RequestField(
            label: 'College email',
            placeholder: 'you@college.edu',
            controller: _collegeEmailCtrl,
            focusNode: _collegeEmailFocus,
            keyboardType: TextInputType.emailAddress,
            enabled: !_submitting,
            error: _fieldErrors['collegeEmail'],
            onChanged: () => _clearFieldError('collegeEmail'),
          ),
          if (!_knownEmailFixed) ...[
            const SizedBox(height: 12),
            _RequestField(
              label: 'Personal email',
              placeholder: 'you@example.com',
              controller: _personalEmailCtrl,
              focusNode: _personalEmailFocus,
              keyboardType: TextInputType.emailAddress,
              enabled: !_submitting,
              error: _fieldErrors['personalEmail'],
              onChanged: () => _clearFieldError('personalEmail'),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: MeetifyyIcon(
                    MeetifyyIcons.alertCircle,
                    size: 14,
                    color: colors.danger,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _error!,
                    style: MeetifyyFonts.interStyle(
                      size: 13.4,
                      height: 1.4,
                      color: colors.danger,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: ActionButton(
                  label: 'Cancel',
                  tone: ActionButtonTone.secondary,
                  onPressed:
                      _submitting ? null : () => DragSheet.of(context).close(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ActionButton(
                  label: _submitting ? 'Sending…' : 'Send request',
                  tone: ActionButtonTone.primary,
                  onPressed: _submitting ? null : () => unawaited(_submit()),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  void _clearFieldError(String key) {
    if (_fieldErrors.containsKey(key) || _error != null) {
      setState(() {
        _fieldErrors = Map<String, String>.of(_fieldErrors)..remove(key);
        _error = null;
      });
    }
  }
}

class _RequestField extends StatelessWidget {
  const _RequestField({
    required this.label,
    required this.placeholder,
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onChanged,
    this.keyboardType = TextInputType.text,
    this.error,
  });

  final String label;
  final String placeholder;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onChanged;
  final TextInputType keyboardType;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: 13.1,
            weight: FontWeight.w600,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 6),
        ListenableBuilder(
          listenable: focusNode,
          builder: (context, child) {
            final focused = focusNode.hasFocus;
            return Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 13.6),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: error != null
                      ? colors.danger
                      : (focused
                          ? colors.primaryInk
                          : (colors.isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.12)
                              : colors.border)),
                ),
              ),
              alignment: Alignment.centerLeft,
              child: child,
            );
          },
          child: Stack(
            alignment: Alignment.centerLeft,
            children: [
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) => controller.text.isEmpty
                    ? Text(
                        placeholder,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 15.2,
                          color: colors.textMuted,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              EditableText(
                controller: controller,
                focusNode: focusNode,
                keyboardType: keyboardType,
                maxLines: 1,
                readOnly: !enabled,
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  color: colors.textMain,
                ),
                cursorColor: colors.primaryInk,
                backgroundCursorColor: colors.textLight,
                selectionColor: colors.primaryInk.withValues(alpha: 0.25),
                selectionControls: materialTextSelectionHandleControls,
                contextMenuBuilder: (ctx, state) =>
                    AdaptiveTextSelectionToolbar.editableText(
                  editableTextState: state,
                ),
                onChanged: (_) => onChanged(),
              ),
            ],
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 4),
          Text(
            error!,
            style: MeetifyyFonts.interStyle(
              size: 12.2,
              color: colors.danger,
            ),
          ),
        ],
      ],
    );
  }
}

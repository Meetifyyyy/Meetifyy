import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/academics/academic_catalog.dart';
import '../../../shared/academics/academic_selection.dart';
import '../application/settings_controller.dart';
import '../widgets/settings_primitives.dart';

/// Academic Info panel (`SettingsRoute.jsx` `panel === 'academic'`).
class AcademicPanel extends ConsumerStatefulWidget {
  const AcademicPanel({
    super.key,
    required this.onDirtyChanged,
  });

  final ValueChanged<bool> onDirtyChanged;

  @override
  ConsumerState<AcademicPanel> createState() => _AcademicPanelState();
}

class _AcademicPanelState extends ConsumerState<AcademicPanel> {
  late AcademicChoice _value;
  late AcademicChoice _base;
  bool _attempted = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final user = ref.read(sessionControllerProvider).user;
    _base = (
      course: user?.course ?? '',
      branch: user?.branch ?? '',
      passingYear: user?.passingYear,
    );
    _value = _base;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _emitDirty();
    });
  }

  bool get _isDirty =>
      _value.course != _base.course ||
      _value.branch != _base.branch ||
      _value.passingYear != _base.passingYear;

  void _emitDirty() => widget.onDirtyChanged(_isDirty);

  Map<String, String> _fieldErrors(List<Course> courses) {
    final errors = <String, String>{};
    if (_value.course.isEmpty || findCourse(courses, _value.course) == null) {
      errors['course'] = AcademicErrors.courseRequired;
    } else {
      final course = findCourse(courses, _value.course)!;
      if (_value.branch.isEmpty) {
        errors['branch'] = AcademicErrors.branchRequired;
      } else if (!course.branches.any((b) => b.id == _value.branch)) {
        errors['branch'] = AcademicErrors.branchNotInCourse;
      }
    }
    final nowYear = DateTime.now().year;
    final yr = _value.passingYear;
    if (yr == null) {
      errors['passingYear'] = AcademicErrors.yearRequired;
    } else if (yr < nowYear || yr > nowYear + 10) {
      errors['passingYear'] = AcademicErrors.yearInvalid;
    }
    return errors;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _attempted = true);
    final courses = ref.read(academicCatalogProvider).asData?.value ?? const <Course>[];
    final errorMsg = validateAcademicChoice(courses, _value);
    final toasts = ref.read(toastsProvider);
    if (errorMsg != null) {
      toasts.error(errorMsg);
      return;
    }

    setState(() => _saving = true);
    try {
      await ref.read(settingsControllerProvider.notifier).saveAcademic(
            course: _value.course,
            branch: _value.branch,
            passingYear: _value.passingYear!,
          );
      if (!mounted) return;
      _base = _value;
      setState(() => _attempted = false);
      _emitDirty();
      toasts.success('Academic details updated');
    } on ApiFailure catch (err) {
      if (!mounted) return;
      toasts.error(
        err.message.trim().isNotEmpty
            ? err.message.trim()
            : "Couldn't save academic details",
      );
    } catch (_) {
      if (mounted) toasts.error("Couldn't save academic details");
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    ref.listen<CurrentUser?>(
      sessionControllerProvider.select((s) => s.user),
      (prev, next) {
        if (next != null && !_isDirty && !_saving) {
          setState(() {
            _base = (
              course: next.course ?? '',
              branch: next.branch ?? '',
              passingYear: next.passingYear,
            );
            _value = _base;
          });
        }
      },
    );
    final user = ref.watch(sessionControllerProvider).user;
    final campusActive = user?.hasActiveCampusAffiliation ?? false;
    final collegeName =
        (campusActive ? user?.collegeName : null) ?? 'Not verified';
    final collegeEmail =
        (campusActive ? user?.collegeEmail : null) ?? 'Not verified';

    final courses = ref.watch(academicCatalogProvider).asData?.value ?? const <Course>[];
    final errors = _attempted ? _fieldErrors(courses) : const <String, String>{};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(settingsGutter, 0, settingsGutter, 12),
          padding: const EdgeInsets.symmetric(horizontal: settingsGutter, vertical: 14),
          decoration: BoxDecoration(
            color: colors.isDark
                ? const Color.fromRGBO(255, 255, 255, 0.04)
                : colors.bgSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LockedField(label: 'College Name', value: collegeName),
              Container(
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 12),
                color: colors.borderLight,
              ),
              _LockedField(label: 'College Email', value: collegeEmail),
            ],
          ),
        ),
        SettingsCardGroup(
          padding: const EdgeInsets.fromLTRB(settingsGutter, 14, settingsGutter, 10),
          children: [
            AcademicSelection(
              value: _value,
              onChanged: (next) {
                setState(() => _value = next);
                _emitDirty();
              },
              errors: errors,
              showErrors: _attempted,
              enabled: !_saving,
              reserveMessages: false,
            ),
          ],
        ),
        SettingsPrimaryButton(
          label: _saving ? 'Saving…' : 'Save Academic Info',
          loading: _saving,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}

class _LockedField extends StatelessWidget {
  const _LockedField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: MeetifyyFonts.interStyle(
            size: TypeScale.sizeXs,
            weight: TypeScale.regular,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: MeetifyyFonts.interStyle(
            size: 14.5,
            weight: TypeScale.medium,
            color: colors.textMain,
          ),
        ),
      ],
    );
  }
}

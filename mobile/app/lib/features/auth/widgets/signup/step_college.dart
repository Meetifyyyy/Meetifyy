import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../shared/academics/academic_catalog.dart';
import '../../../../shared/academics/academic_selection.dart';
import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_parts.dart';
import '../auth_select.dart';

/// Step 3 — course, passing year, and branch (`Step3College.jsx`).
class StepCollege extends ConsumerStatefulWidget {
  const StepCollege({super.key, this.actionKey});

  final Key? actionKey;

  @override
  ConsumerState<StepCollege> createState() => _StepCollegeState();
}

class _StepCollegeState extends ConsumerState<StepCollege> {
  bool _attempted = false;

  Map<String, String> _computeErrors(List<Course> courses, AcademicChoice choice) {
    final problem = validateAcademicChoice(courses, choice);
    if (problem == null) return const <String, String>{};
    if (problem == AcademicErrors.courseRequired) {
      return <String, String>{'course': problem};
    }
    if (problem == AcademicErrors.branchRequired || problem == AcademicErrors.branchNotInCourse) {
      return <String, String>{'branch': problem};
    }
    if (problem == AcademicErrors.yearRequired || problem == AcademicErrors.yearInvalid) {
      return <String, String>{'passingYear': problem};
    }
    return const <String, String>{};
  }

  void _submit(List<Course> courses, AcademicChoice choice, bool loading) {
    if (loading) return;
    setState(() => _attempted = true);
    if (validateAcademicChoice(courses, choice) != null) return;
    ref.read(signupControllerProvider.notifier).nextStep();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(signupControllerProvider);
    final catalogAsync = ref.watch(academicCatalogProvider);
    final loading = catalogAsync.isLoading && !catalogAsync.hasValue;
    final courses = catalogAsync.asData?.value ?? const <Course>[];
    final choice = (
      course: state.draft.course,
      branch: state.draft.branch,
      passingYear: state.draft.passingYear,
    );
    final errors = _computeErrors(courses, choice);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AuthHeading(
          title: 'What are you studying?',
          subtitle: 'We use this to show you classmates and your batch.',
        ),
        AcademicSelection(
          value: choice,
          selectStyle: authSelectStyle(context),
          showErrors: _attempted,
          errors: errors,
          onChanged: (next) {
            ref.read(signupControllerProvider.notifier).updateDraft(
                  (d) => d.copyWith(
                    course: next.course,
                    branch: next.branch,
                    passingYear: next.passingYear,
                    clearPassingYear: next.passingYear == null,
                  ),
                );
          },
        ),
        const SizedBox(height: 6),
        AuthButton(
          key: widget.actionKey,
          label: 'Continue',
          icon: MeetifyyIcons.arrowRight,
          onPressed: loading ? null : () => _submit(courses, choice, loading),
        ),
      ],
    );
  }
}

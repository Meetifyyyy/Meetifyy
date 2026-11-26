import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../../shared/academics/academic_catalog.dart';
import '../../../../shared/academics/academic_selection.dart';
import '../../application/signup_controller.dart';
import '../auth_button.dart';
import '../auth_parts.dart';
import '../auth_select.dart';
import 'signup_mascot_companion.dart';

/// Step 3 — course, passing year, and branch (`Step3College.jsx`).
class StepCollege extends ConsumerStatefulWidget {
  const StepCollege({super.key, this.actionKey, this.onMascotCue});

  final Key? actionKey;
  final ValueChanged<SignupMascotCue>? onMascotCue;

  @override
  ConsumerState<StepCollege> createState() => _StepCollegeState();
}

class _StepCollegeState extends ConsumerState<StepCollege> {
  bool _attempted = false;

  SignupMascotCue _computeMascotCue(
    AcademicChoice choice,
    Map<String, String> errors,
  ) {
    if (_attempted && errors.isNotEmpty) {
      return const SignupMascotCue(
        id: 'step3_error',
        message: 'Pick the missing study details so we find your batch.',
        expression: MascotExpression.inviting,
        gaze: Offset(0.24, 0.38),
        bodyTiltDeg: -4.2,
        bodyYaw: 0.12,
      );
    }
    if (choice.course.isNotEmpty &&
        choice.branch.isNotEmpty &&
        choice.passingYear != null) {
      return SignupMascotCue(
        id: 'step3_ready_${choice.passingYear}',
        message: "Class of ${choice.passingYear}! You're gonna fit right in.",
        expression: MascotExpression.playful,
        gaze: const Offset(0.28, 0.36),
        bodyTiltDeg: 4.0,
        bodyYaw: 0.16,
        reaction: SignupMascotReaction.winkAndHop,
      );
    }
    if (choice.course.isNotEmpty && choice.passingYear == null) {
      return const SignupMascotCue(
        id: 'step3_need_year',
        message: 'Got your course! Which year do you graduate?',
        expression: MascotExpression.warm,
        gaze: Offset(0.40, 0.34),
        bodyTiltDeg: 3.0,
        bodyYaw: 0.18,
      );
    }
    if (choice.course.isNotEmpty && choice.branch.isEmpty) {
      return const SignupMascotCue(
        id: 'step3_need_branch',
        message: 'Nice! Now pick your branch or specialization.',
        expression: MascotExpression.inviting,
        gaze: Offset(0.24, 0.48),
        bodyTiltDeg: -2.8,
        bodyYaw: 0.12,
      );
    }
    if (choice.course.isEmpty && choice.passingYear != null) {
      return const SignupMascotCue(
        id: 'step3_need_course',
        message: 'Got your year! Pick your course to unlock branches.',
        expression: MascotExpression.inviting,
        gaze: Offset(0.18, 0.34),
        bodyTiltDeg: -2.6,
        bodyYaw: 0.10,
      );
    }
    return const SignupMascotCue(
      id: 'step3_intro',
      message: "Tell me your major - I'll help find your batch!",
      expression: MascotExpression.inviting,
      gaze: Offset(0.26, 0.34),
      bodyTiltDeg: -3.0,
      bodyYaw: 0.14,
    );
  }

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
    widget.onMascotCue?.call(_computeMascotCue(choice, errors));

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

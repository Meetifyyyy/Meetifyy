import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/api_provider.dart';
import '../widgets/app_select.dart';
import 'academic_catalog.dart';

/// Cached catalog of courses and their branches (`GET /api/academics/catalog`).
final academicCatalogProvider = FutureProvider<List<Course>>((ref) async {
  final raw = await ref.watch(apiProvider).academics.catalog();
  return Course.listFrom(raw);
});

/// Course, passing year, and branch pickers kept internally consistent via
/// [sanitizeAcademicChoice] (`shared/academics/AcademicSelection.jsx`).
class AcademicSelection extends ConsumerStatefulWidget {
  const AcademicSelection({
    super.key,
    required this.value,
    required this.onChanged,
    this.errors = const <String, String>{},
    this.showErrors = false,
    this.enabled = true,
    this.selectStyle,
    this.reserveMessages = true,
  });

  final AcademicChoice value;
  final ValueChanged<AcademicChoice> onChanged;
  final Map<String, String> errors;
  final bool showErrors;
  final bool enabled;
  final AppSelectStyle? selectStyle;
  final bool reserveMessages;

  @override
  ConsumerState<AcademicSelection> createState() => _AcademicSelectionState();
}

class _AcademicSelectionState extends ConsumerState<AcademicSelection> {
  String _lastSanitizedKey = '';

  void _syncSanitized(List<Course> courses) {
    final clean = sanitizeAcademicChoice(courses, widget.value);
    final changed = clean.course != widget.value.course ||
        clean.branch != widget.value.branch ||
        clean.passingYear != widget.value.passingYear;
    if (!changed) return;
    final key = '${clean.course}|${clean.branch}|${clean.passingYear}';
    if (_lastSanitizedKey == key) return;
    _lastSanitizedKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged(clean);
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalogAsync = ref.watch(academicCatalogProvider);
    final colors = context.colors;
    final courses = catalogAsync.asData?.value ?? const <Course>[];
    final loading = catalogAsync.isLoading && !catalogAsync.hasValue;
    final hasError = catalogAsync.hasError && !catalogAsync.hasValue;

    if (catalogAsync.hasValue) {
      _syncSanitized(courses);
    }

    final courseOptions = [
      for (final c in courses) AppSelectOption(value: c.id, label: c.name),
    ];
    final selectedCourse = findCourse(courses, widget.value.course);
    final branchOptions = [
      for (final b in selectedCourse?.branches ?? const <Branch>[])
        AppSelectOption(value: b.id, label: b.name),
    ];
    final yearOptions = [
      for (final y in validPassingYears())
        AppSelectOption(value: '$y', label: '$y'),
    ];

    final disabled = !widget.enabled || loading;
    final errors = widget.showErrors ? widget.errors : const <String, String>{};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppSelect(
                label: 'Course',
                value: widget.value.course,
                options: courseOptions,
                placeholder: loading ? 'Loading courses…' : 'Select Course',
                enabled: !disabled,
                searchable: true,
                placement: AppSelectPlacement.top,
                style: widget.selectStyle,
                error: errors['course'],
                reserveMessage: widget.reserveMessages,
                minMenuWidth: 220,
                onChanged: (nextCourse) {
                  final cleaned = sanitizeAcademicChoice(
                    courses,
                    (course: nextCourse, branch: widget.value.branch, passingYear: widget.value.passingYear),
                  );
                  widget.onChanged(cleaned);
                },
              ),
            ),
            const SizedBox(width: Space.x3),
            Expanded(
              child: AppSelect(
                label: 'Passing Year',
                value: widget.value.passingYear == null ? '' : '${widget.value.passingYear}',
                options: yearOptions,
                placeholder: 'Select Passing Year',
                enabled: !disabled,
                searchable: false,
                placement: AppSelectPlacement.top,
                style: widget.selectStyle,
                error: errors['passingYear'] ?? errors['currentYear'],
                reserveMessage: widget.reserveMessages,
                onChanged: (rawYear) {
                  widget.onChanged((
                    course: widget.value.course,
                    branch: widget.value.branch,
                    passingYear: int.tryParse(rawYear),
                  ));
                },
              ),
            ),
          ],
        ),
        AppSelect(
          label: 'Branch',
          value: widget.value.branch,
          options: branchOptions,
          placeholder: widget.value.course.isNotEmpty ? 'Select Branch' : 'Select a course first',
          enabled: !disabled && widget.value.course.isNotEmpty,
          searchable: true,
          placement: AppSelectPlacement.top,
          style: widget.selectStyle,
          error: errors['branch'],
          reserveMessage: widget.reserveMessages,
          onChanged: (nextBranch) {
            widget.onChanged((
              course: widget.value.course,
              branch: nextBranch,
              passingYear: widget.value.passingYear,
            ));
          },
        ),
        if (hasError) ...[
          const SizedBox(height: Space.x1),
          Row(
            children: [
              MeetifyyIcon(MeetifyyIcons.alertCircle, size: 14, color: colors.danger),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  "Academic options couldn't load.",
                  style: MeetifyyFonts.interStyle(size: 13, color: colors.danger),
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: () => ref.invalidate(academicCatalogProvider),
                child: Text(
                  'Retry',
                  style: MeetifyyFonts.interStyle(
                    size: 13,
                    weight: TypeScale.semibold,
                    color: colors.primaryInk,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

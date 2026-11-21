import 'package:flutter/foundation.dart';

/// A branch of a course (GET /api/academics/catalog).
@immutable
class Branch {
  const Branch(this.id, this.name);
  final String id;
  final String name;
}

/// A course and its branches.
@immutable
class Course {
  const Course(this.id, this.name, this.branches);
  final String id;
  final String name;
  final List<Branch> branches;

  static List<Course> listFrom(Object? body) {
    final courses = switch (body) {
      {'courses': final List<Object?> list} => list,
      _ => const <Object?>[],
    };
    return [
      for (final item in courses)
        if (item case {'id': final String id, 'name': final String name})
          Course(id, name, [
            if (item['branches'] case final List<Object?> branches)
              for (final branch in branches)
                if (branch case {'id': final String bid, 'name': final String bname}) Branch(bid, bname),
          ]),
    ];
  }
}

/// A course, branch and passing year chosen together.
typedef AcademicChoice = ({String course, String branch, int? passingYear});

/// The web's messages (shared/academics/academicCatalog.js `ACADEMIC_ERRORS`).
abstract final class AcademicErrors {
  static const courseRequired = 'Please select your course.';
  static const branchRequired = 'Please select your branch.';
  static const yearRequired = 'Please select your passing year.';
  static const branchNotInCourse = 'This branch is not available for the selected course.';
  static const yearInvalid = 'Please select a valid passing year.';
}

Course? findCourse(List<Course> courses, String id) {
  for (final course in courses) {
    if (course.id == id) return course;
  }
  return null;
}

/// This year and the next ten.
List<int> validPassingYears({int? nowYear}) {
  final year = nowYear ?? DateTime.now().year;
  return [for (var i = 0; i < 11; i++) year + i];
}

/// Drops what the catalog no longer has: an unknown course clears the course
/// and branch; a branch not in the course clears the branch; a year outside
/// the range clears the year.
AcademicChoice sanitizeAcademicChoice(List<Course> courses, AcademicChoice raw, {int? nowYear}) {
  final year = nowYear ?? DateTime.now().year;
  var passingYear = raw.passingYear;
  if (passingYear != null && (passingYear < year || passingYear > year + 10)) passingYear = null;
  final course = findCourse(courses, raw.course);
  if (raw.course.isNotEmpty && course == null) return (course: '', branch: '', passingYear: passingYear);
  var branch = raw.branch;
  if (branch.isNotEmpty && (course == null || !course.branches.any((b) => b.id == branch))) branch = '';
  return (course: course == null ? '' : raw.course, branch: branch, passingYear: passingYear);
}

/// The first problem with [value], or null.
String? validateAcademicChoice(List<Course> courses, AcademicChoice value, {int? nowYear}) {
  if (value.course.isEmpty) return AcademicErrors.courseRequired;
  final course = findCourse(courses, value.course);
  if (course == null) return AcademicErrors.courseRequired;
  if (value.branch.isEmpty) return AcademicErrors.branchRequired;
  if (!course.branches.any((b) => b.id == value.branch)) return AcademicErrors.branchNotInCourse;
  final passingYear = value.passingYear;
  if (passingYear == null) return AcademicErrors.yearRequired;
  final year = nowYear ?? DateTime.now().year;
  if (passingYear < year || passingYear > year + 10) return AcademicErrors.yearInvalid;
  return null;
}

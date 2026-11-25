import '../transport/json_reader.dart';

/// A user payload's college name, read as the web's `getCollegeName`
/// (shared/utils/user.js) reads it, in its order: `college.name`,
/// `collegeName`, `college_name`, `college` as a string (what
/// `GET /api/users/:username` sends), `universityName`, `university`,
/// `campus`. Null when none is set, or when it is the bare word "College"
/// the web uses as a placeholder.
String? collegeNameOf(Map<String, Object?> map) {
  String? text(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  final college = map['college'];
  final name = (college is Map ? text(JsonReader.mapOrNull(college)?['name']) : null) ??
      text(map['collegeName']) ??
      text(map['college_name']) ??
      text(college) ??
      text(map['universityName']) ??
      text(map['university']) ??
      text(map['campus']);
  return name == null || name.toLowerCase() == 'college' ? null : name;
}

/// Tolerant typed reads from decoded JSON: a missing or mistyped field reads
/// as null (or the given default) instead of throwing, so one odd field never
/// breaks a whole screen. Required fields are checked by the model, which
/// throws [JsonShapeError] naming the field.
abstract final class JsonReader {
  static Map<String, Object?>? mapOrNull(Object? value) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) return value.map((key, v) => MapEntry('$key', v));
    return null;
  }

  static Map<String, Object?> map(Object? value, String what) =>
      mapOrNull(value) ?? (throw JsonShapeError('$what is not an object'));

  static String? stringOrNull(Map<String, Object?> json, String key) {
    final value = json[key];
    return value is String ? value : null;
  }

  static String requireString(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is String && value.isNotEmpty) return value;
    if (value is num) return '$value';
    throw JsonShapeError('"$key" is missing');
  }

  static num? numOrNull(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value is num) return value;
    if (value is String) return num.tryParse(value);
    return null;
  }

  static int? intOrNull(Map<String, Object?> json, String key) => numOrNull(json, key)?.toInt();

  static int intOr(Map<String, Object?> json, String key, int fallback) => numOrNull(json, key)?.toInt() ?? fallback;

  static bool boolOr(Map<String, Object?> json, String key, bool fallback) {
    final value = json[key];
    return value is bool ? value : fallback;
  }

  static List<Object?> listOrEmpty(Object? value) =>
      value is List ? value : const <Object?>[];
}

/// A response that does not have the shape a model needs.
class JsonShapeError extends FormatException {
  JsonShapeError(super.message);
}

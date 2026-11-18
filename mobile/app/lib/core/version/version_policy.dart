/// The app version rules (core/version/compareVersions.js), ported exactly.
library;

/// `1.2.10` → `[1, 2, 10]`; anything that is not dot-separated digits is null.
List<int>? parseVersion(String? value) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty || !RegExp(r'^\d+(\.\d+)*$').hasMatch(trimmed)) return null;
  return [for (final part in trimmed.split('.')) int.parse(part)];
}

/// −1, 0 or 1; missing parts count as 0 (`1.2` = `1.2.0`); null if either
/// side does not parse.
int? compareVersions(String? a, String? b) {
  final left = parseVersion(a);
  final right = parseVersion(b);
  if (left == null || right == null) return null;
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l < r) return -1;
    if (l > r) return 1;
  }
  return 0;
}

/// What the installed version means against the server's rules.
enum VersionVerdict {
  ok,

  /// Below the latest: a dismissible banner.
  outdated,

  /// Below the minimum: the update wall.
  blocked,
}

VersionVerdict evaluateVersion({required String? current, String? minimum, String? latest}) {
  if (compareVersions(current, minimum) == -1) return VersionVerdict.blocked;
  if (compareVersions(current, latest) == -1) return VersionVerdict.outdated;
  return VersionVerdict.ok;
}

import 'dart:convert';
import 'dart:math';

/// A random UUID v4 for `Idempotency-Key` (shared/lib/idempotencyKey.js),
/// from a cryptographically secure source (CLAUDE.md §8: never Math.random
/// for a key).
String newIdempotencyKey([Random? random]) {
  final source = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => source.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  String hex(int from, int to) => bytes.sublist(from, to).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

/// One key per submission, kept across the user's retries of it
/// (`createSubmissionKey` in shared/lib/idempotencyKey.js).
///
/// [keyFor] returns the same key while the payload is unchanged, so "failed,
/// tap Post again" after a lost response is answered with the first result
/// instead of a second post. A changed payload is a different submission and
/// gets a new key: reusing the old one would make the server refuse it as a
/// mismatch (422). Call [done] after a success so the next submission, even
/// with identical content, is a new one.
class SubmissionKey {
  /// [random] is for tests; keys come from [Random.secure] otherwise.
  SubmissionKey([this._random]);

  final Random? _random;
  String? _key;
  String? _payload;

  /// The key for [payload] (anything `jsonEncode` accepts).
  String keyFor(Object? payload) {
    String? serialized;
    try {
      serialized = jsonEncode(payload);
    } on Object {
      serialized = null;
    }
    final current = _key;
    if (current == null || serialized == null || serialized != _payload) {
      _payload = serialized;
      return _key = newIdempotencyKey(_random);
    }
    return current;
  }

  /// Forgets the key once the submission succeeded.
  void done() {
    _key = null;
    _payload = null;
  }
}

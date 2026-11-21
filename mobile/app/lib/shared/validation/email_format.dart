/// Whether an address is complete enough to ask the server about
/// (shared/utils/emailValidation.js `checkEmailFormat`).
enum EmailFormat { valid, required, invalid }

const _maxEmail = 254; // RFC 5321 path limit
const _maxLocal = 64;
const _maxLabel = 63;
final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$');
final _local = RegExp(r"^[a-z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[a-z0-9!#$%&'*+/=?^_`{|}~-]+)*$");
final _tld = RegExp(r'^[a-z]+$');

/// The web's strict format check: one `@`, a dot-atom local part, a domain of
/// valid labels with an alphabetic top-level label of two letters or more.
EmailFormat checkEmailFormat(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return EmailFormat.required;
  if (value.length > _maxEmail) return EmailFormat.invalid;
  final lowered = value.toLowerCase();
  final at = lowered.indexOf('@');
  if (at < 1 || at != lowered.lastIndexOf('@') || at == lowered.length - 1) return EmailFormat.invalid;
  final local = lowered.substring(0, at);
  final domain = lowered.substring(at + 1);
  if (local.length > _maxLocal || !_local.hasMatch(local)) return EmailFormat.invalid;
  if (domain.startsWith('.') || domain.endsWith('.') || domain.contains('..')) return EmailFormat.invalid;
  if (domain.length > 253) return EmailFormat.invalid;
  final labels = domain.split('.');
  if (labels.length < 2) return EmailFormat.invalid;
  for (final label in labels) {
    if (label.isEmpty || label.length > _maxLabel || !_label.hasMatch(label)) return EmailFormat.invalid;
  }
  final tld = labels.last;
  if (tld.length < 2 || !_tld.hasMatch(tld)) return EmailFormat.invalid;
  return EmailFormat.valid;
}

/// Trimmed and lower-cased, as the server stores it.
String normalizeEmail(String raw) => raw.trim().toLowerCase();

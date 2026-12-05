/// The time part of an activity's "when" text, without a leading date.
///
/// A shared activity card already shows the date (calendar badge and the
/// "Wed, Dec 10" before the dot), but the app used to send the whole card
/// label ("Dec 10 • 5:00 PM – 6:00 PM") as the time, so the date appeared
/// twice. Sending strips it, and so does drawing (messages already sent keep
/// the old text). The website does the same (`ActivityPreviewCard.jsx`).
String activityTimeOnly(String raw) {
  final stripped = raw.replaceFirst(_leadingDate, '').trim();
  return _dateOnly.hasMatch(stripped) ? '' : stripped;
}

// "Dec 10 • ", "Wed, Dec 10 · ", "Dec 10, 2026 • ".
final _leadingDate = RegExp(r'^\s*(?:[A-Za-z]{3},\s*)?[A-Za-z]{3,9}\s+\d{1,2}(?:,\s*\d{4})?\s*[•·]\s*');
// Nothing but a date (or "Date TBD").
final _dateOnly = RegExp(r'^(?:(?:[A-Za-z]{3},\s*)?[A-Za-z]{3,9}\s+\d{1,2}(?:,\s*\d{4})?|Date(?: & Time)? TBD)$');

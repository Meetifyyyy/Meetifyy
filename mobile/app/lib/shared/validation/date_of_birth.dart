/// A birthday checked as the web checks it (shared/utils/dateValidation.js
/// `validateDOB`): the answer is an error to show, or the `YYYY-MM-DD` the
/// server takes.
typedef DobCheck = ({String? error, String? date});

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

bool _leap(int year) => (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

/// [year], [month] (1–12) and [day] as typed; [today] for tests.
DobCheck validateDob(String year, String month, String day, {DateTime? today}) {
  if (year.trim().isEmpty || month.trim().isEmpty || day.trim().isEmpty) {
    return (error: 'Date of birth is required.', date: null);
  }
  final y = int.tryParse(year.trim());
  final m = int.tryParse(month.trim());
  final d = int.tryParse(day.trim());
  if (y == null || m == null || d == null) return (error: 'Please enter a valid date.', date: null);
  if (m < 1 || m > 12) return (error: 'Please select a valid month.', date: null);
  if (d < 1 || d > 31) return (error: 'Day must be between 1 and 31.', date: null);
  if (y < 1950) return (error: 'Please enter a valid date of birth.', date: null);
  if (m == 2) {
    final leap = _leap(y);
    if (leap && d > 29) return (error: 'February has only 29 days.', date: null);
    if (!leap && d == 29) return (error: 'February has only 28 days in $y.', date: null);
    if (!leap && d > 28) return (error: 'February has only 28 days.', date: null);
  } else if (const [4, 6, 9, 11].contains(m) && d > 30) {
    return (error: '${_months[m - 1]} has only 30 days.', date: null);
  }
  final now = today ?? DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day);
  final born = DateTime(y, m, d);
  if (born.isAfter(midnight)) return (error: 'You must be at least 18 years old.', date: null);
  // JavaScript's Date rolls 29 February forward a day in a common year, as
  // DateTime does: an 18th birthday on 1 March.
  if (DateTime(y + 18, m, d).isAfter(midnight)) return (error: 'You must be at least 18 years old.', date: null);
  if (DateTime(y + 120, m, d).isBefore(midnight)) return (error: 'Please enter a valid date of birth.', date: null);
  String two(int n) => n.toString().padLeft(2, '0');
  return (error: null, date: '$y-${two(m)}-${two(d)}');
}

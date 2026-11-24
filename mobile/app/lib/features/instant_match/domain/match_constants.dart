import 'dart:ui';

const int optionalDetailMax = 60;
const int acceptTimerIndoorSecs = 30;
const int acceptTimerOutdoorSecs = 60;
const int acceptTimerTodaySecs = 90;

enum MatchActivityCategory { indoor, outdoor }

class MatchActivitySpec {
  const MatchActivitySpec({
    required this.id,
    required this.label,
    required this.category,
    required this.verb,
    required this.lightInk,
    required this.lightWash,
    required this.darkInk,
    required this.darkWash,
    this.detailPrompt,
    this.detailPlaceholder,
  });

  final String id;
  final String label;
  final MatchActivityCategory category;
  final String verb;
  final Color lightInk;
  final Color lightWash;
  final Color darkInk;
  final Color darkWash;
  final String? detailPrompt;
  final String? detailPlaceholder;

  bool get hasDetailStep => detailPrompt != null;
  Color ink({required bool dark}) => dark ? darkInk : lightInk;
  Color wash({required bool dark}) => dark ? darkWash : lightWash;
}

const List<MatchActivitySpec> matchActivities = <MatchActivitySpec>[
  MatchActivitySpec(
    id: 'study',
    label: 'Study',
    category: MatchActivityCategory.indoor,
    verb: 'study',
    lightInk: Color(0xFF2563EB),
    lightWash: Color(0xFFDBEAFE),
    darkInk: Color(0xFF7FB0FF),
    darkWash: Color(0xFF1B2A44),
    detailPrompt: 'Which subject?',
    detailPlaceholder: 'Physics, Calculus…',
  ),
  MatchActivitySpec(
    id: 'coding',
    label: 'Coding',
    category: MatchActivityCategory.indoor,
    verb: 'code',
    lightInk: Color(0xFF0F766E),
    lightWash: Color(0xFFCCFBF1),
    darkInk: Color(0xFF5FD5C4),
    darkWash: Color(0xFF10322F),
    detailPrompt: 'Stack or project?',
    detailPlaceholder: 'React, Python, hackathon…',
  ),
  MatchActivitySpec(
    id: 'sports',
    label: 'Sports',
    category: MatchActivityCategory.outdoor,
    verb: 'play sports',
    lightInk: Color(0xFFC2410C),
    lightWash: Color(0xFFFFEDD5),
    darkInk: Color(0xFFFF9A63),
    darkWash: Color(0xFF3B2113),
    detailPrompt: 'Which sport?',
    detailPlaceholder: 'Badminton, Football…',
  ),
  MatchActivitySpec(
    id: 'coffee',
    label: 'Coffee',
    category: MatchActivityCategory.indoor,
    verb: 'grab coffee',
    lightInk: Color(0xFF92400E),
    lightWash: Color(0xFFFEF3C7),
    darkInk: Color(0xFFE0A96D),
    darkWash: Color(0xFF33240F),
    detailPrompt: 'Which cafe?',
    detailPlaceholder: 'The one near the gate…',
  ),
  MatchActivitySpec(
    id: 'food',
    label: 'Food',
    category: MatchActivityCategory.indoor,
    verb: 'grab food',
    lightInk: Color(0xFFBE123C),
    lightWash: Color(0xFFFFE4E6),
    darkInk: Color(0xFFFF8FA8),
    darkWash: Color(0xFF3A1620),
    detailPrompt: 'Which spot?',
    detailPlaceholder: 'Central Food Court…',
  ),
  MatchActivitySpec(
    id: 'gaming',
    label: 'Gaming',
    category: MatchActivityCategory.indoor,
    verb: 'play games',
    lightInk: Color(0xFF7C3AED),
    lightWash: Color(0xFFEDE9FE),
    darkInk: Color(0xFFB79BFF),
    darkWash: Color(0xFF29204A),
  ),
  MatchActivitySpec(
    id: 'walk',
    label: 'Walk',
    category: MatchActivityCategory.outdoor,
    verb: 'go for a walk',
    lightInk: Color(0xFF15803D),
    lightWash: Color(0xFFDCFCE7),
    darkInk: Color(0xFF6BD68F),
    darkWash: Color(0xFF14301F),
  ),
  MatchActivitySpec(
    id: 'movie',
    label: 'Movie',
    category: MatchActivityCategory.indoor,
    verb: 'watch a movie',
    lightInk: Color(0xFF4338CA),
    lightWash: Color(0xFFE0E7FF),
    darkInk: Color(0xFF9AA3FF),
    darkWash: Color(0xFF22254D),
  ),
  MatchActivitySpec(
    id: 'event',
    label: 'Event',
    category: MatchActivityCategory.indoor,
    verb: 'hit an event',
    lightInk: Color(0xFFA21CAF),
    lightWash: Color(0xFFFAE8FF),
    darkInk: Color(0xFFEC8FF5),
    darkWash: Color(0xFF3A1741),
  ),
  MatchActivitySpec(
    id: 'chat',
    label: 'Chat',
    category: MatchActivityCategory.indoor,
    verb: 'just talk',
    lightInk: Color(0xFF0369A1),
    lightWash: Color(0xFFE0F2FE),
    darkInk: Color(0xFF6BC2F0),
    darkWash: Color(0xFF102C3D),
  ),
  MatchActivitySpec(
    id: 'library',
    label: 'Library',
    category: MatchActivityCategory.indoor,
    verb: 'hit the library',
    lightInk: Color(0xFF7C2D12),
    lightWash: Color(0xFFFEF0E7),
    darkInk: Color(0xFFD99A72),
    darkWash: Color(0xFF33200F),
    detailPrompt: 'Which floor?',
    detailPlaceholder: 'Central Library, 2nd floor…',
  ),
  MatchActivitySpec(
    id: 'other',
    label: 'Other',
    category: MatchActivityCategory.indoor,
    verb: 'meet up',
    lightInk: Color(0xFF475569),
    lightWash: Color(0xFFE2E8F0),
    darkInk: Color(0xFFA9B6C6),
    darkWash: Color(0xFF262C35),
  ),
];

MatchActivitySpec getMatchActivity(String? id) {
  final norm = (id ?? '').trim().toLowerCase();
  for (final spec in matchActivities) {
    if (spec.id == norm) return spec;
  }
  return matchActivities.last;
}

MatchActivityCategory classifyMatchActivity(String? id) =>
    getMatchActivity(id).category;

int getAcceptTimerSecs(String? activityId, String? timePreference) {
  if ((timePreference ?? '').trim().toLowerCase() == 'today') {
    return acceptTimerTodaySecs;
  }
  return classifyMatchActivity(activityId) == MatchActivityCategory.outdoor
      ? acceptTimerOutdoorSecs
      : acceptTimerIndoorSecs;
}

class MatchTimeSpec {
  const MatchTimeSpec({
    required this.id,
    required this.label,
    required this.subtitle,
  });

  final String id;
  final String label;
  final String subtitle;
}

const List<MatchTimeSpec> matchTimePreferences = <MatchTimeSpec>[
  MatchTimeSpec(
    id: 'now',
    label: 'Right now',
    subtitle: 'Someone free this minute',
  ),
  MatchTimeSpec(
    id: '30min',
    label: 'In 30 minutes',
    subtitle: 'Heading out shortly',
  ),
  MatchTimeSpec(
    id: 'today',
    label: 'Later today',
    subtitle: 'Anytime before tonight',
  ),
];

MatchTimeSpec getMatchTime(String? id) {
  final norm = (id ?? '').trim().toLowerCase();
  for (final t in matchTimePreferences) {
    if (t.id == norm) return t;
  }
  return matchTimePreferences.first;
}

class MatchAreaSpec {
  const MatchAreaSpec({required this.id, required this.label});

  final String id;
  final String label;
}

const List<MatchAreaSpec> matchCampusAreas = <MatchAreaSpec>[
  MatchAreaSpec(id: '', label: 'No preference'),
  MatchAreaSpec(id: 'library', label: 'Library'),
  MatchAreaSpec(id: 'cafeteria', label: 'Cafeteria'),
  MatchAreaSpec(id: 'hostel', label: 'Hostel'),
  MatchAreaSpec(id: 'academic_block', label: 'Academic block'),
  MatchAreaSpec(id: 'sports_complex', label: 'Sports complex'),
  MatchAreaSpec(id: 'main_gate', label: 'Main gate'),
  MatchAreaSpec(id: 'other', label: 'Somewhere else'),
];

String? getMatchAreaLabel(String? id) {
  final norm = (id ?? '').trim().toLowerCase();
  if (norm.isEmpty) return null;
  for (final a in matchCampusAreas) {
    if (a.id == norm) return a.label;
  }
  return null;
}

String sanitizeOptionalDetail(String raw) {
  final collapsed = raw.replaceFirst(RegExp(r'^\s+'), '').replaceAll(RegExp(r'\s{2,}'), ' ');
  return collapsed.length <= optionalDetailMax
      ? collapsed
      : collapsed.substring(0, optionalDetailMax);
}

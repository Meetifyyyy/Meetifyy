/// Instant Match icebreaker prompts (`conversationStarters.js`).
const int startersMessageThreshold = 3;

const List<String> _generalStarters = <String>[
  'What made you pick this?',
  'What are you into at the moment?',
  'What is one thing you both might enjoy?',
  'Anything you want to try this week?',
  'What should we actually do?',
];

const Map<String, List<String>> _activityStarters = <String, List<String>>{
  'study': [
    'What subject are you tackling today?',
    'Pomodoro sprints or chill study?',
    'Where on campus do you focus best?',
  ],
  'coding': [
    'What are you building right now?',
    'Debugging something or starting fresh?',
    'What stack are you working in?',
  ],
  'coffee': [
    'Hot coffee or iced today?',
    'Which campus cafe is your go-to?',
    'Quick break or long catch-up?',
  ],
  'food': [
    'Craving anything specific right now?',
    'Canteen run or somewhere off-campus?',
    'What is the most underrated dish here?',
  ],
  'sports': [
    'Which sport are you up for?',
    'Casual rally or keeping score?',
    'Do we need to grab gear first?',
  ],
  'gaming': [
    'What game are you playing right now?',
    'Co-op or 1v1?',
    'PC, console, or mobile?',
  ],
  'walk': [
    'Quick loop around campus or a long stroll?',
    'Where should we meet to start?',
    'Coffee in hand or just walking?',
  ],
  'movie': [
    'What genre are you in the mood for?',
    'Have a movie in mind already?',
    'New release or comfort rewatch?',
  ],
  'library': [
    'Which floor do you usually sit on?',
    'Silent zone or group study area?',
    'How long are you planning to stay?',
  ],
  'chat': [
    'How is your week going so far?',
    'Taking a break from classes or free for a bit?',
    'What is the highlight of your week?',
  ],
};

List<String> getConversationStarters(String? activity, {int count = 3}) {
  final specific = _activityStarters[(activity ?? '').trim().toLowerCase()] ??
      const <String>[];
  final merged = <String>[...specific];
  for (final g in _generalStarters) {
    if (merged.length >= count) break;
    if (!merged.contains(g)) merged.add(g);
  }
  return merged.take(count).toList(growable: false);
}

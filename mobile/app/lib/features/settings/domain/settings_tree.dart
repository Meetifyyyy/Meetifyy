import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Two-level Settings navigation tree, aliases, titles, validation rules,
/// cache formatting, and Help Hub catalog (`SettingsRoute.jsx`, `helpHub.js`,
/// `passwordRules.js`, `interestsData.js`).

const Set<String> settingsCategories = {'account', 'privacy-security'};

const Set<String> settingsPanels = {
  'profile',
  'email',
  'academic',
  'verification',
  'interests',
  'blocked-contacts',
  'security',
  'devices',
  'privacy',
  'notifications',
  'help',
};

const Map<String, String> settingsPanelParent = {
  'profile': 'account',
  'email': 'account',
  'academic': 'account',
  'verification': 'account',
  'blocked-contacts': 'privacy-security',
  'security': 'privacy-security',
  'devices': 'privacy-security',
};

const Map<String, String> settingsPanelAliases = {
  'help-and-support': 'help',
  'help-support': 'help',
};

const Map<String, String> settingsPanelTitles = {
  'profile': 'Edit Profile',
  'account': 'Edit Profile',
  'email': 'Email',
  'academic': 'Academic Info',
  'security': 'Change Password',
  'privacy': 'Visibility Settings',
  'notifications': 'Notifications',
  'interests': 'Interests & Topics',
  'blocked-contacts': 'Blocked Contacts',
  'devices': 'Devices',
  'verification': 'Account Verification',
  'help': 'Help & Support',
};

const Map<String, String> settingsCategoryTitles = {
  'account': 'Account',
  'privacy-security': 'Privacy & Security',
};

const Map<String, String> helpViewTitles = {
  'safety': 'Safety centre',
  'requests': 'Your requests',
};

/// Resolves a `:panel` route segment, handling aliases and returning `null`
/// for unknown slugs.
String? canonicalSettingsSlug(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final mapped = settingsPanelAliases[raw] ?? raw;
  if (settingsCategories.contains(mapped) || settingsPanels.contains(mapped)) {
    return mapped;
  }
  return null;
}

/// Parent route for the Settings header Back button (`useSettingsBack.js`).
String? settingsParentRoute({
  required String? activePanel,
  required String? activeCategory,
  String? helpSubView,
}) {
  if (activePanel != null && helpSubView != null) {
    return '/settings/$activePanel';
  }
  if (activePanel != null) {
    final parent = settingsPanelParent[activePanel];
    return parent != null ? '/settings/$parent' : '/settings';
  }
  if (activeCategory != null) {
    return '/settings';
  }
  return null;
}

/// Exact Capacitor cache usage description (`SettingsRoute.jsx` `formatCacheUsage`).
String? formatCacheUsage(int? bytes) {
  if (bytes == null || bytes < 0) return null;
  final mb = bytes / (1024 * 1024);
  if (mb < 1) return 'Uses less than 1 MB on this device';
  if (mb < 10) return 'Uses about ${mb.toStringAsFixed(1)} MB on this device';
  if (mb < 1024) return 'Uses about ${mb.round()} MB on this device';
  return 'Uses about ${(mb / 1024).toStringAsFixed(1)} GB on this device';
}

/// Validates password change inputs identically to `passwordRules.js`
/// (min 8 chars, max 72 UTF-8 bytes for bcrypt, must differ, must match).
Map<String, String> validatePasswordChange({
  required String currentPassword,
  required String newPassword,
  required String confirmPassword,
}) {
  final errors = <String, String>{};
  if (currentPassword.isEmpty) {
    errors['current'] = 'Current password is required';
  }
  if (newPassword.isEmpty) {
    errors['new'] = 'New password is required';
  } else if (newPassword == currentPassword) {
    errors['new'] = 'Must differ from your current password';
  } else if (newPassword.length < 8) {
    errors['new'] = 'Password must be at least 8 characters.';
  } else if (utf8.encode(newPassword).length > 72) {
    errors['new'] = "Password can't exceed 72 characters.";
  }
  if (confirmPassword != newPassword) {
    errors['confirm'] = 'Passwords do not match';
  }
  return errors;
}

/// Parses `'YYYY-MM-DD'` or ISO birthday string into unpadded `(year, month, day)`.
({String year, String month, String day}) parseDobParts(String? birthday) {
  if (birthday == null || birthday.trim().isEmpty) {
    return (year: '', month: '', day: '');
  }
  final datePart = birthday.trim().split('T').first;
  final parts = datePart.split('-');
  if (parts.length != 3) return (year: '', month: '', day: '');
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return (year: '', month: '', day: '');
  return (year: '$y', month: '$m', day: '$d');
}

/// Relative timestamp formatter matching `DevicesPanel.jsx`.
String formatDeviceLastActive(DateTime? timestamp, {DateTime? now}) {
  if (timestamp == null) return '';
  final diff = (now ?? DateTime.now()).difference(timestamp.toLocal());
  if (diff.isNegative || diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes;
    return '$m ${m == 1 ? 'minute' : 'minutes'} ago';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return '$h ${h == 1 ? 'hour' : 'hours'} ago';
  }
  if (diff.inDays < 30) {
    final d = diff.inDays;
    return '$d ${d == 1 ? 'day' : 'days'} ago';
  }
  final local = timestamp.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[local.month - 1]} ${local.day}, ${local.year}';
}

/// Medium date + short time stamp (`Jan 12, 2026, 3:45 PM`).
String formatMediumStamp(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h24 = local.hour;
  final period = h24 >= 12 ? 'PM' : 'AM';
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  return '${months[local.month - 1]} ${local.day}, ${local.year}, $h12:$min $period';
}

/// Short date (`12 Jan 2026`).
String formatShortDayMonthYear(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

/// Short date + time (`12 Jan, 3:45 PM`).
String formatShortDayTime(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h24 = local.hour;
  final period = h24 >= 12 ? 'PM' : 'AM';
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  return '${local.day} ${months[local.month - 1]}, $h12:$min $period';
}

/// Long date + short time (`January 12, 2026, 3:45 PM`).
String formatLongStamp(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  final h24 = local.hour;
  final period = h24 >= 12 ? 'PM' : 'AM';
  final h12 = h24 % 12 == 0 ? 12 : h24 % 12;
  final min = local.minute.toString().padLeft(2, '0');
  return '${months[local.month - 1]} ${local.day}, ${local.year}, $h12:$min $period';
}

/// Month date (`Jan 12, 2026`).
String formatBlockedDate(DateTime? value) {
  if (value == null) return '';
  final local = value.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[local.month - 1]} ${local.day}, ${local.year}';
}

/// Strips HTML tags cleanly into readable paragraphs for Help FAQ & Admin replies.
String stripHtmlToPlainText(String html) {
  if (html.trim().isEmpty) return '';
  var text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n\n')
      .replaceAll(RegExp(r'</li\s*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  text = text
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&rsquo;', '’')
      .replaceAll('&lsquo;', '‘')
      .replaceAll('&mdash;', '—')
      .replaceAll('&ndash;', '–');
  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// App version label shown in Help Footer & Support Diagnostics (`diagnostics.js`).
String formatAppVersionLabel(String? rawVersion) {
  final clean = (rawVersion ?? '').split('+').first.trim();
  if (clean.isEmpty) return 'Meetifyy for Android';
  return 'Meetifyy for Android $clean';
}

@immutable
class SettingsTreeNode {
  const SettingsTreeNode({
    required this.slug,
    required this.label,
    required this.icon,
    this.panel,
  });

  final String slug;
  final String label;
  final IconPathData icon;
  final String? panel;
}

const List<SettingsTreeNode> settingsRootNodes = [
  SettingsTreeNode(slug: 'account', label: 'Account', icon: MeetifyyIcons.user),
  SettingsTreeNode(
    slug: 'interests',
    label: 'Interests & Topics',
    icon: MeetifyyIcons.sparkles,
    panel: 'interests',
  ),
  SettingsTreeNode(
    slug: 'privacy-security',
    label: 'Privacy & Security',
    icon: MeetifyyIcons.lockKeyhole,
  ),
  SettingsTreeNode(
    slug: 'privacy',
    label: 'Visibility',
    icon: MeetifyyIcons.eye,
    panel: 'privacy',
  ),
  SettingsTreeNode(
    slug: 'notifications',
    label: 'Notifications',
    icon: MeetifyyIcons.bell,
    panel: 'notifications',
  ),
  SettingsTreeNode(
    slug: 'help',
    label: 'Help & Support',
    icon: MeetifyyIcons.helpCircle,
    panel: 'help',
  ),
];

@immutable
class InterestOption {
  const InterestOption(this.emoji, this.label);
  final String emoji;
  final String label;
}

@immutable
class InterestCategory {
  const InterestCategory(this.title, this.tags);
  final String title;
  final List<InterestOption> tags;
}

/// Complete 7 categories × 20 tags verbatim from `frontend/src/shared/constants/interestsData.js`.
const List<InterestCategory> interestsByCategory = [
  InterestCategory('❤️ hobbies', [
    InterestOption('📚', 'Reading'),
    InterestOption('✍️', 'Writing'),
    InterestOption('📸', 'Photography'),
    InterestOption('🎬', 'Content Creation'),
    InterestOption('✏️', 'Drawing & Sketching'),
    InterestOption('🎨', 'Graphic Design'),
    InterestOption('🍳', 'Cooking & Baking'),
    InterestOption('☕', 'Coffee Brewing'),
    InterestOption('✈️', 'Traveling'),
    InterestOption('🥾', 'Hiking & Trekking'),
    InterestOption('🏋️', 'Gym & Fitness'),
    InterestOption('🧘', 'Yoga & Meditation'),
    InterestOption('💃', 'Dancing'),
    InterestOption('🎸', 'Playing Instruments'),
    InterestOption('🎛️', 'Music Production'),
    InterestOption('💻', 'Coding & Tech'),
    InterestOption('👗', 'Fashion & Styling'),
    InterestOption('🖋️', 'Calligraphy'),
    InterestOption('♟️', 'Chess & Board Games'),
    InterestOption('🌱', 'Gardening'),
  ]),
  InterestCategory('🎵 music', [
    InterestOption('🎤', 'Arijit Singh'),
    InterestOption('🎧', 'AP Dhillon'),
    InterestOption('🔥', 'Diljit Dosanjh'),
    InterestOption('🎹', 'A.R. Rahman'),
    InterestOption('💖', 'Taylor Swift'),
    InterestOption('🌌', 'The Weeknd'),
    InterestOption('🪩', 'Coldplay'),
    InterestOption('🎙️', 'Shreya Ghoshal'),
    InterestOption('🎼', 'KK'),
    InterestOption('🎧', 'Atif Aslam'),
    InterestOption('💿', 'Karan Aujla'),
    InterestOption('🤍', 'Indie Pop'),
    InterestOption('🎶', 'Pop'),
    InterestOption('🎸', 'Rock'),
    InterestOption('🎵', 'Hip-Hop & Rap'),
    InterestOption('🌙', 'Lo-fi'),
    InterestOption('⚡', 'EDM'),
    InterestOption('🪘', 'Punjabi'),
    InterestOption('🎬', 'Bollywood'),
    InterestOption('💜', 'K-Pop'),
  ]),
  InterestCategory('😎 chill', [
    InterestOption('😌', 'Laid Back'),
    InterestOption('🎯', 'Locked In'),
    InterestOption('🌙', 'Introvert'),
    InterestOption('☀️', 'Extrovert'),
    InterestOption('⚖️', 'Ambivert'),
    InterestOption('🌊', 'Easygoing'),
    InterestOption('🌱', 'Lowkey'),
    InterestOption('💤', 'Homebody'),
    InterestOption('🥳', 'Social Butterfly'),
    InterestOption('🚀', 'Ambitious'),
    InterestOption('🌃', 'Night Owl'),
    InterestOption('🌅', 'Early Bird'),
    InterestOption('🎨', 'Creative'),
    InterestOption('✨', 'Dreamer'),
    InterestOption('😂', 'Witty & Sarcastic'),
    InterestOption('🫡', 'Good Listener'),
    InterestOption('🧃', 'Go With The Flow'),
    InterestOption('🤠', 'Chaotic Good'),
    InterestOption('🌟', 'Optimistic'),
    InterestOption('🛋️', 'Chill Vibes'),
  ]),
  InterestCategory('🎮 games', [
    InterestOption('🎯', 'BGMI / PUBG'),
    InterestOption('🔥', 'Valorant'),
    InterestOption('🟢', 'Minecraft'),
    InterestOption('👑', 'GTA V'),
    InterestOption('🎮', 'Call of Duty'),
    InterestOption('⚽', 'EA FC / FIFA'),
    InterestOption('🏆', 'Counter-Strike 2'),
    InterestOption('🕹️', 'Fortnite'),
    InterestOption('🌍', 'Genshin Impact'),
    InterestOption('🐉', 'Elden Ring'),
    InterestOption('⚡', 'Clash Royale'),
    InterestOption('🧱', 'Clash of Clans'),
    InterestOption('💎', 'Roblox'),
    InterestOption('🧙', 'Black Myth: Wukong'),
    InterestOption('🌆', 'Cyberpunk 2077'),
    InterestOption('🏕️', 'Red Dead Redemption 2'),
    InterestOption('🏎️', 'Rocket League'),
    InterestOption('🦸', 'Spider-Man'),
    InterestOption('⚔️', 'League of Legends'),
    InterestOption('🥊', 'Tekken & Fighting'),
  ]),
  InterestCategory('🏅 sports', [
    InterestOption('🏏', 'Cricket'),
    InterestOption('⚽', 'Football'),
    InterestOption('🏀', 'Basketball'),
    InterestOption('🏎️', 'Formula 1'),
    InterestOption('🏸', 'Badminton'),
    InterestOption('🎾', 'Tennis'),
    InterestOption('🏓', 'Table Tennis'),
    InterestOption('🏊', 'Swimming'),
    InterestOption('🥋', 'MMA & Boxing'),
    InterestOption('🏏', 'Virat Kohli'),
    InterestOption('🏏', 'MS Dhoni'),
    InterestOption('🏏', 'Rohit Sharma'),
    InterestOption('⚽', 'Cristiano Ronaldo'),
    InterestOption('⚽', 'Lionel Messi'),
    InterestOption('🥇', 'Neeraj Chopra'),
    InterestOption('🏎️', 'Max Verstappen'),
    InterestOption('🏎️', 'Lewis Hamilton'),
    InterestOption('💪', 'Calisthenics & Gym'),
    InterestOption('🏃', 'Running & Marathons'),
    InterestOption('🏐', 'Volleyball'),
  ]),
  InterestCategory('☕ miscellaneous', [
    InterestOption('☕', 'Coffee & Tea'),
    InterestOption('🍕', 'Foodie & Street Food'),
    InterestOption('🌇', 'Sunsets & Beaches'),
    InterestOption('⛰️', 'Mountains & Nature'),
    InterestOption('🌧️', 'Rainy Days'),
    InterestOption('👟', 'Sneakers & Streetwear'),
    InterestOption('💻', 'Tech & Gadgets'),
    InterestOption('🐾', 'Pets & Animals'),
    InterestOption('🎬', 'Marvel & DC'),
    InterestOption('⚡', 'Anime & Manga'),
    InterestOption('🍿', 'Movie Nights'),
    InterestOption('🎧', 'Podcasts'),
    InterestOption('🕯️', 'Cozy Vibes'),
    InterestOption('🖤', 'Minimalism'),
    InterestOption('🧩', 'LEGO & Collectibles'),
    InterestOption('🚀', 'Space & Astronomy'),
    InterestOption('📸', 'Pinterest Aesthetic'),
    InterestOption('⌨️', 'Mechanical Keyboards'),
    InterestOption('🚗', 'Road Trips'),
    InterestOption('🏛️', 'History & Trivia'),
  ]),
  InterestCategory('🎭 arts & entertainment', [
    InterestOption('🎬', 'Movies & Cinema'),
    InterestOption('📺', 'TV Shows & Series'),
    InterestOption('⚡', 'Anime'),
    InterestOption('🇰🇷', 'K-Dramas'),
    InterestOption('📖', 'Books & Literature'),
    InterestOption('🦸', 'Marvel Universe'),
    InterestOption('⚡', 'Harry Potter'),
    InterestOption('☕', 'Friends & Sitcoms'),
    InterestOption('🏴‍☠️', 'One Piece & Shonen'),
    InterestOption('🎤', 'Stand-Up Comedy'),
    InterestOption('🎨', 'Digital Art & Design'),
    InterestOption('🚀', 'Sci-Fi & Fantasy'),
    InterestOption('👻', 'Horror & Thrillers'),
    InterestOption('🎙️', 'Podcasts & Vlogs'),
    InterestOption('🎟️', 'Live Concerts'),
    InterestOption('🎭', 'Theatre & Arts'),
    InterestOption('📜', 'Documentaries'),
    InterestOption('🪄', 'Studio Ghibli'),
    InterestOption('👽', 'Stranger Things'),
    InterestOption('🧪', 'Breaking Bad & Dramas'),
  ]),
];

@immutable
class CuratedFaqEntry {
  const CuratedFaqEntry(this.slug, {this.actionRoute, this.actionLabel});

  final String slug;
  final String? actionRoute;
  final String? actionLabel;
}

@immutable
class CuratedFaqGroup {
  const CuratedFaqGroup(this.title, this.entries);

  final String title;
  final List<CuratedFaqEntry> entries;
}

/// Curated FAQ groups shown in `SettingsHelpPanel.jsx`.
const List<CuratedFaqGroup> curatedFaqGroups = [
  CuratedFaqGroup('Your account', [
    CuratedFaqEntry(
      'how-does-account-verification-work',
      actionRoute: '/settings/verification',
      actionLabel: 'Open Account Verification',
    ),
    CuratedFaqEntry(
      'how-do-i-change-my-profile-information',
      actionRoute: '/settings/profile',
      actionLabel: 'Edit Profile',
    ),
    CuratedFaqEntry(
      'how-do-i-sign-out-other-devices',
      actionRoute: '/settings/devices',
      actionLabel: 'Open Devices',
    ),
    CuratedFaqEntry(
      'how-do-i-delete-my-account',
      actionRoute: '/settings/privacy-security',
      actionLabel: 'Open Privacy & Security',
    ),
  ]),
  CuratedFaqGroup('Privacy & safety', [
    CuratedFaqEntry(
      'who-can-see-my-profile',
      actionRoute: '/settings/privacy',
      actionLabel: 'Open Visibility',
    ),
    CuratedFaqEntry(
      'how-does-blocking-work',
      actionRoute: '/settings/blocked-contacts',
      actionLabel: 'Open Blocked Contacts',
    ),
    CuratedFaqEntry(
      'how-do-i-report-a-user-or-content',
      actionRoute: '/settings/help?view=safety',
      actionLabel: 'Open Safety centre',
    ),
    CuratedFaqEntry('why-cant-i-find-some-students'),
  ]),
  CuratedFaqGroup('Using Meetifyy', [
    CuratedFaqEntry('how-do-i-create-a-post'),
    CuratedFaqEntry('why-are-my-messages-not-sending'),
    CuratedFaqEntry('how-do-i-join-or-leave-a-community'),
    CuratedFaqEntry('how-do-i-create-or-join-an-event'),
    CuratedFaqEntry('what-is-instant-match'),
    CuratedFaqEntry(
      'why-am-i-not-receiving-notifications',
      actionRoute: '/settings/notifications',
      actionLabel: 'Open Notifications',
    ),
  ]),
];

@immutable
class HelplineInfo {
  const HelplineInfo({
    required this.number,
    required this.name,
    required this.detail,
  });

  final String number;
  final String name;
  final String detail;
}

const List<HelplineInfo> safetyHelplines = [
  HelplineInfo(
    number: '14416',
    name: 'Tele-MANAS',
    detail: 'Free, confidential mental health support, 24/7, in many Indian languages',
  ),
  HelplineInfo(
    number: '1930',
    name: 'Cyber Crime Helpline',
    detail:
        'Online money fraud. Other cyber crime, such as harassment or misused photos, can be reported at cybercrime.gov.in',
  ),
  HelplineInfo(
    number: '181',
    name: "Women's Helpline",
    detail: 'Support for women facing harassment or violence, 24/7',
  ),
];

const Map<String, ({String label, String tone})> supportRequestStatusMeta = {
  'OPEN': (label: 'Received', tone: 'neutral'),
  'IN_PROGRESS': (label: 'In progress', tone: 'active'),
  'WAITING_FOR_USER': (label: 'Waiting for you', tone: 'attention'),
  'RESOLVED': (label: 'Resolved', tone: 'done'),
  'CLOSED': (label: 'Closed', tone: 'muted'),
};

/// Describes how many campus communities will be left when removing a college email.
String? describeCampusCommunityLeave(int? joinedCount) {
  if (joinedCount == null) return "You'll also leave your campus communities.";
  if (joinedCount <= 0) return null;
  if (joinedCount == 1) return "You'll also leave your campus community.";
  return "You'll also leave your $joinedCount campus communities.";
}

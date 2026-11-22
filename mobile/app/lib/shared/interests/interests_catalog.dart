import 'package:flutter/foundation.dart';

/// One profile chip (`🏫 College`, `🎓 Course`, or interest with emoji).
@immutable
class ProfileTag {
  const ProfileTag({required this.icon, required this.label});

  final String icon;
  final String label;
}

/// Rough width budget in characters for one centered row on a phone
/// (`ProfilePage.jsx` `ONE_ROW_CHAR_BUDGET`).
const int _oneRowCharBudget = 40;

int _tagWidth(ProfileTag tag) => tag.label.length + 6;

/// Splits [tags] into 1 or 2 balanced rows (`ProfilePage.jsx` `balanceTagsIntoTwoRows`).
(List<ProfileTag>, List<ProfileTag>) balanceTagsIntoTwoRows(List<ProfileTag> tags) {
  if (tags.isEmpty) return (const [], const []);
  final total = tags.fold<int>(0, (sum, tag) => sum + _tagWidth(tag));
  if (tags.length == 1 || total <= _oneRowCharBudget) return (tags, const []);

  final row1 = <ProfileTag>[];
  final row2 = <ProfileTag>[];
  var len1 = 0;
  var len2 = 0;
  for (final tag in tags) {
    final w = _tagWidth(tag);
    if (len1 <= len2) {
      row1.add(tag);
      len1 += w;
    } else {
      row2.add(tag);
      len2 += w;
    }
  }
  return (row1, row2);
}

/// Emoji lookup for every interest tag (`shared/constants/interestsData.js`).
String emojiForInterest(String label) => _interestEmojiMap[label] ?? '✨';

const Map<String, String> _interestEmojiMap = {
  // Hobbies
  'Reading': '📚',
  'Writing': '✍️',
  'Photography': '📸',
  'Content Creation': '🎬',
  'Drawing & Sketching': '✏️',
  'Graphic Design': '🎨',
  'Cooking & Baking': '🍳',
  'Coffee Brewing': '☕',
  'Traveling': '✈️',
  'Hiking & Trekking': '🥾',
  'Gym & Fitness': '🏋️',
  'Yoga & Meditation': '🧘',
  'Dancing': '💃',
  'Playing Instruments': '🎸',
  'Music Production': '🎛️',
  'Coding & Tech': '💻',
  'Fashion & Styling': '👗',
  'Calligraphy': '🖋️',
  'Chess & Board Games': '♟️',
  'Gardening': '🌱',
  // Music
  'Arijit Singh': '🎤',
  'AP Dhillon': '🎧',
  'Diljit Dosanjh': '🔥',
  'A.R. Rahman': '🎹',
  'Taylor Swift': '💖',
  'The Weeknd': '🌌',
  'Coldplay': '🪩',
  'Shreya Ghoshal': '🎙️',
  'KK': '🎼',
  'Atif Aslam': '🎧',
  'Karan Aujla': '💿',
  'Indie Pop': '🤍',
  'Pop': '🎶',
  'Rock': '🎸',
  'Hip-Hop & Rap': '🎵',
  'Lo-fi': '🌙',
  'EDM': '⚡',
  'Punjabi': '🪘',
  'Bollywood': '🎬',
  'K-Pop': '💜',
  // Chill
  'Laid Back': '😌',
  'Locked In': '🎯',
  'Introvert': '🌙',
  'Extrovert': '☀️',
  'Ambivert': '⚖️',
  'Easygoing': '🌊',
  'Lowkey': '🌱',
  'Homebody': '💤',
  'Social Butterfly': '🥳',
  'Ambitious': '🚀',
  'Night Owl': '🌃',
  'Early Bird': '🌅',
  'Creative': '🎨',
  'Dreamer': '✨',
  'Witty & Sarcastic': '😂',
  'Good Listener': '🫡',
  'Go With The Flow': '🧃',
  'Chaotic Good': '🤠',
  'Optimistic': '🌟',
  'Chill Vibes': '🛋️',
  // Games
  'BGMI / PUBG': '🎯',
  'Valorant': '🔥',
  'Minecraft': '🟢',
  'GTA V': '👑',
  'Call of Duty': '🎮',
  'EA FC / FIFA': '⚽',
  'Counter-Strike 2': '🏆',
  'Fortnite': '🕹️',
  'Genshin Impact': '🌍',
  'Elden Ring': '🐉',
  'Clash Royale': '⚡',
  'Clash of Clans': '🧱',
  'Roblox': '💎',
  'Black Myth: Wukong': '🧙',
  'Cyberpunk 2077': '🌆',
  'Red Dead Redemption 2': '🏕️',
  'Rocket League': '🏎️',
  'Spider-Man': '🦸',
  'League of Legends': '⚔️',
  'Tekken & Fighting': '🥊',
  // Sports
  'Cricket': '🏏',
  'Football': '⚽',
  'Basketball': '🏀',
  'Formula 1': '🏎️',
  'Badminton': '🏸',
  'Tennis': '🎾',
  'Table Tennis': '🏓',
  'Swimming': '🏊',
  'MMA & Boxing': '🥋',
  'Virat Kohli': '🏏',
  'MS Dhoni': '🏏',
  'Rohit Sharma': '🏏',
  'Cristiano Ronaldo': '⚽',
  'Lionel Messi': '⚽',
  'Neeraj Chopra': '🥇',
  'Max Verstappen': '🏎️',
  'Lewis Hamilton': '🏎️',
  'Calisthenics & Gym': '💪',
  'Running & Marathons': '🏃',
  'Volleyball': '🏐',
  // Misc
  'Coffee & Tea': '☕',
  'Foodie & Street Food': '🍕',
  'Sunsets & Beaches': '🌇',
  'Mountains & Nature': '⛰️',
  'Rainy Days': '🌧️',
  'Sneakers & Streetwear': '👟',
  'Tech & Gadgets': '💻',
  'Pets & Animals': '🐾',
  'Marvel & DC': '🎬',
  'Anime & Manga': '⚡',
  'Movie Nights': '🍿',
  'Podcasts': '🎧',
  'Cozy Vibes': '🕯️',
  'Minimalism': '🖤',
  'LEGO & Collectibles': '🧩',
  'Space & Astronomy': '🚀',
  'Pinterest Aesthetic': '📸',
  'Mechanical Keyboards': '⌨️',
  'Road Trips': '🚗',
  'History & Trivia': '🏛️',
  // Arts & Entertainment
  'Movies & Cinema': '🎬',
  'TV Shows & Series': '📺',
  'Anime': '⚡',
  'K-Dramas': '🇰🇷',
  'Books & Literature': '📖',
  'Marvel Universe': '🦸',
  'Harry Potter': '⚡',
  'Friends & Sitcoms': '☕',
  'One Piece & Shonen': '🏴‍☠️',
  'Stand-Up Comedy': '🎤',
  'Digital Art & Design': '🎨',
  'Sci-Fi & Fantasy': '🚀',
  'Horror & Thrillers': '👻',
  'Podcasts & Vlogs': '🎙️',
  'Live Concerts': '🎟️',
  'Theatre & Arts': '🎭',
  'Documentaries': '📜',
  'Studio Ghibli': '🪄',
  'Stranger Things': '👽',
  'Breaking Bad & Dramas': '🧪',
};
